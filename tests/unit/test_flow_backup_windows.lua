--[[
Flow tests: the windows of the backups (koassistant/ui/backup_windows.lua), tapped as a
reader taps them. The manager under them is a stand-in that notes what it is asked for
and keeps the real one's names and kinds, the cloud another one (their own work:
test_backup_roundtrip.lua, test_cloud_backup.lua; all together in KOReader:
tests/scenarios/s76_backups.lua and s79_backups_in_the_cloud.lua).

Run: lua tests/unit/test_flow_backup_windows.lua  (or lua tests/run_tests.lua --unit)
]]

do
    local script_path = debug.getinfo(1, "S").source:match("@?(.*)")
    local tests_dir = (script_path:match("(.+)/[^/]+$") or "."):match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({ plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua",
        package.path }, ";")
end
require("mock_koreader")
local TestRunner = require("test_runner"):new()
local Recorder = require("ui_recorder")

print("")
print("  [the windows of the backups]")

local BackupManager = require("koassistant.storage.backup_manager")
local BookSync = require("koassistant.storage.book_sync")
local Paths = require("koassistant.core.paths")
local BackupWindows = require("koassistant.ui.backup_windows")

local HERE, OTHER = { id = "device_here", name = "Reader One" }, { id = "device_there", name = "Reader Two" }
local ROWS = { "Settings", "Actions", "Domains & Behaviors", "Groups & Book Settings", "Chats",
    "X-Rays & Saved Results", "Notebooks", "API Keys" }

local function at(day, hour) return os.time({ year = 2026, month = 12, day = day, hour = hour, min = 5 }) end

-- A manifest as this version writes one
local function manifest(kinds, more)
    local held = { plugin_version = Paths.meta().version, device = HERE, contents = { kinds = {} },
        counts = { own_actions = 3, domains = 2, behaviors = 1, groups = 4, chats = 120, results = 14, notebooks = 9 } }
    for kind in kinds:gmatch("%S+") do held.contents.kinds[kind] = true end
    for key, value in pairs(more or {}) do held[key] = value end
    return held
end

--- Run fn(ui, manager, plugin) with the stand-ins. manager.held = what lies on the
--- device, manager.asked = what it was asked for; manager.gives = what it answers.
local function with(fn)
    local kept, was_device = {}, BookSync.thisDevice
    local STAND_INS = { "koassistant.ui.waiting", "ui/trapper", "koassistant.storage.cloud_sync",
        "koassistant.storage.cloud_backup", "koassistant.storage.update_checker",
        "koassistant.storage.auto_sync", "koassistant.ui.background_tasks", "koassistant.xray.xray_auto" }
    for _idx, name in ipairs(STAND_INS) do kept[name] = package.loaded[name] or false end
    local ui = Recorder.install()
    local was_paint = rawget(ui.UIManager, "forceRePaint")
    ui.UIManager.forceRePaint = function() end
    local manager = setmetatable({ held = {}, asked = {}, gives = {}, BACKUP_DIR = "/koreader/koassistant_backups" },
        { __index = BackupManager })
    local waits = {}
    package.loaded["koassistant.ui.waiting"] = {
        runInSubprocess = function(text, task)
            waits[#waits + 1] = text
            if manager.tapped then return false end
            return true, task()
        end,
        message = function(o)
            local message = { text = o.text, moved = 0, dismissable = o.dismissable }
            message.move = function() message.moved = message.moved + 1 end
            manager.message = message
            return message
        end,
    }
    package.loaded["ui/trapper"] = { wrap = function(_self, run) run() end }
    -- (no cloud folder, and a KOReader without Cloud storage, until a test says otherwise)
    local sync = { folder = function() return nil end, makeWay = function() return true end }
    sync.anyFolder = function() return sync.set end
    sync.hasPlugin = function() return sync.plugin == true end
    sync.folderName = function() return sync.set and sync.set.name end
    sync.reason = function(why) return "<" .. why .. ">" end
    sync.pick = function(_plugin, done, backups_only)
        manager.asked[#manager.asked + 1] = backups_only and "a folder for backups" or "a folder"
        if sync.picks then
            sync.set = sync.picks
            done()
        end
    end
    package.loaded["koassistant.storage.cloud_sync"] = sync
    local cloud = { held = {}, asked = {} }
    cloud.list = function(_plugin, done) done(cloud.held, cloud.why) end
    cloud.here = function(name) return cloud.also and cloud.also[name] end
    cloud.fetch = function(_plugin, backup, done)
        cloud.asked[#cloud.asked + 1] = "fetch " .. backup.name
        done(cloud.brings, cloud.why)
    end
    cloud.delete = function(_plugin, backup, done)
        cloud.asked[#cloud.asked + 1] = "delete " .. backup.name
        done(not cloud.stuck)
    end
    cloud.send = function(_plugin, name, done)
        cloud.asked[#cloud.asked + 1] = "send " .. name
        done(cloud.why, cloud.later)
    end
    package.loaded["koassistant.storage.cloud_backup"] = cloud
    package.loaded["koassistant.storage.auto_sync"] = { hold = function() manager.held_sync = true end }
    local tasks = { any = function() return false end }
    local xray = { ladderBuild = function() return nil end, isInFlight = function() return false end }
    package.loaded["koassistant.ui.background_tasks"], package.loaded["koassistant.xray.xray_auto"] = tasks, xray
    package.loaded["koassistant.storage.update_checker"] = { compareVersions = function(a, b)
        return a == b and 0 or a == "99.0.0" and 1 or -1
    end }
    BookSync.thisDevice = function() return HERE end
    manager.listBackups = function(self) return self.held end
    manager.cleanupOldRestorePoints = function(self) self.asked[#self.asked + 1] = "clean" end
    manager.validateBackup = function(_self, path)
        for _idx, held in ipairs(manager.held) do
            if held.path == path then
                return held.manifest and { valid = true, manifest = held.manifest }
                    or { valid = false, errors = { "This backup cannot be read. The file may be damaged." } }
            end
        end
    end
    manager.deleteBackup = function(self, path)
        for i, held in ipairs(self.held) do
            if held.path == path and not self.stuck then
                table.remove(self.held, i)
                return true
            end
        end
        return false
    end
    local function run(name)
        return function(self, a, b)
            local opts = b or a
            self.asked[#self.asked + 1] = { name = name, path = b and a or nil, opts = opts }
            return opts.wait(function() return self.gives.ready or { success = true } end) == nil
                and { success = false, cancelled = true } or self.gives.result(opts)
        end
    end
    manager.createBackup, manager.restoreBackup = run("create"), run("restore")
    local was_new = BackupManager.new
    BackupManager.new = function() return manager end
    local calls = {}
    local plugin = { ui = { name = "the window in front" }, action_service = { actions_cache = {} },
        settings = { flush = function() calls[#calls + 1] = "flush" end,
            readSetting = function() return { enable_emoji_icons = false, backup_to_cloud = sync.switch } end },
        _reloadSettingsFromDisk = function() calls[#calls + 1] = "reload" end,
        migrateChatsToDocSettings = function() calls[#calls + 1] = "old chats" end,
        afterSync = function(_self, books) calls[#calls + 1] = books end, calls = calls }
    ui.waits, ui.sync, ui.tasks, ui.xray, ui.cloud = waits, sync, tasks, xray, cloud
    -- a long press on a row: what it says
    ui.hold = function(self, text)
        for _idx, row in ipairs(self:top().buttons) do
            for _idx2, button in ipairs(row) do
                if button.text == text then
                    button.hold_callback()
                    local said = self:top()
                    self.UIManager:close(said)
                    return said.text
                end
            end
        end
        error("no row " .. text)
    end
    local ok, err = pcall(fn, ui, manager, plugin)
    BackupManager.new, BookSync.thisDevice, ui.UIManager.forceRePaint = was_new, was_device, was_paint
    ui:restore()
    for name, module in pairs(kept) do package.loaded[name] = module or nil end
    if not ok then error(err, 0) end
end

local function texts(ui) return table.concat(ui:texts(), "|") end
local function ticked(names)
    local out = {}
    for i, name in ipairs(names) do out[i] = "☑ " .. name end
    return table.concat(out, "|")
end
local function kindsOf(opts)
    local out = {}
    for kind in pairs(opts.kinds) do out[#out + 1] = kind end
    table.sort(out)
    return table.concat(out, " ")
end

-- ── Create Backup ────────────────────────────────────────────────────────────

TestRunner:test("Create Backup: a tick for each kind, all but the keys; a long press says what each holds", function()
    with(function(ui, manager, plugin)
        BackupWindows.create(plugin)
        local rows = {}
        for i = 1, 7 do rows[i] = ROWS[i] end
        TestRunner:assertEqual(texts(ui), ticked(rows) .. "|☐ API Keys (as plain text)|Cancel|Create Backup")
        local said = {}
        for _idx, text in ipairs(ui:texts()) do
            if text:find("^☑") or text:find("^☐") then
                local words = ui:hold(text)
                TestRunner:assertTrue(type(words) == "string" and #words > 20 and not said[words], text .. " says what it holds")
                said[words] = true
            end
        end
        -- one off, the keys on; the tick is on the row at once, and stays there for a screen that turns
        ui:tap("☑ Chats")
        ui:tap("☐ API Keys (as plain text)")
        TestRunner:assertTrue(ui:has("☐ Chats") and ui:has("☑ API Keys (as plain text)"))
        manager.gives.result = function() return { success = true, size = 2 * 1024 * 1024, backup_name = "koassistant_backup_x.koa", left_out = {} } end
        ui:tap("Create Backup")
        local asked = manager.asked[1]
        TestRunner:assertEqual(asked.name .. ": " .. kindsOf(asked.opts), "create: actions api_keys books content notebooks results settings")
        TestRunner:assertEqual(plugin.calls[1], "flush", "what is set now is in the file it is made of")
        TestRunner:assertEqual(ui.waits[1], "Creating backup… (tap to cancel)")
        TestRunner:assertEqual(#ui.stack, 1, "the window is gone")
        TestRunner:assertEqual(ui:top().text,
            "Backup created (2.0 MB):\nkoassistant_backup_x.koa\n\nFolder:\n/koreader/koassistant_backups")
    end)
end)

TestRunner:test("Create Backup: nothing ticked, stopped, failed, books that could not be read", function()
    with(function(ui, manager, plugin)
        BackupWindows.create(plugin)
        for i = 1, 7 do ui:tap("☑ " .. ROWS[i]) end
        ui:tap("Create Backup")
        TestRunner:assertEqual(ui:top().text, "Nothing selected.")
        TestRunner:assertEqual(#ui.stack + #manager.asked, 2, "the window stays")
        ui.UIManager:close(ui:top())
        ui:tap("☐ Settings")
        manager.tapped = true
        ui:tap("Create Backup")
        TestRunner:assertEqual(#ui.stack, 0, "stopped by a tap: no word more")
        manager.tapped = false
        manager.gives.result = function() return { success = false, error = "No room." } end
        BackupWindows.create(plugin)
        ui:tap("Create Backup")
        TestRunner:assertEqual(ui:top().text, "Backup failed. No room.")
        manager.gives.result = function()
            return { success = true, size = 10, backup_name = "x.koa", left_out = { "1.epub", "2.epub", "3.epub", "4.epub", "5.epub", "6.epub", "7.epub" } }
        end
        BackupWindows.create(plugin)
        ui:tap("Create Backup")
        TestRunner:assertTrue(ui:top().text:find(
            "\n\nNot included, because the file was not found or could not be read:\n• 1.epub\n• 2.epub\n• 3.epub\n• 4.epub\n• 5.epub\n• 2 more", 1, true) ~= nil, ui:top().text)
        ui.stack = {}
        BackupWindows.create(plugin)
        ui:tap("Cancel")
        TestRunner:assertEqual(#ui.stack, 0)
    end)
end)

local UPLOAD = "Upload to the cloud folder"
TestRunner:test("Create Backup: uploaded too where the reader ticks that; the switch in the settings sets the tick", function()
    with(function(ui, manager, plugin)
        manager.gives.result = function() return { success = true, size = 10, backup_name = "x.koa", left_out = {} } end
        local function last(n)
            local all = ui:texts()
            return table.concat(all, "|", #all - n + 1)
        end
        -- no folder yet: KOReader's list comes first, and the tick stands once one was picked
        ui.sync.plugin, ui.sync.switch = true, true
        BackupWindows.create(plugin)
        TestRunner:assertEqual(last(3), "☐ " .. UPLOAD .. "|Cancel|Create Backup")
        ui:tap("☐ " .. UPLOAD)
        TestRunner:assertEqual(manager.asked[1] .. "|" .. last(3), "a folder for backups|☐ " .. UPLOAD .. "|Cancel|Create Backup")
        ui.sync.picks = { name = "My Cloud /KOA" }
        ui:tap("☐ " .. UPLOAD)
        TestRunner:assertEqual(last(3), "☑ " .. UPLOAD .. "|Cancel|Create Backup")
        TestRunner:assertTrue(ui:hold("☑ " .. UPLOAD):find("not encrypted.+Cloud folder: My Cloud /KOA$") ~= nil)
        ui:tap("Create Backup")
        TestRunner:assertEqual(ui.cloud.asked[1] .. "|" .. ui:top().text:match("[^\n]+$"), "send x.koa|Uploaded to the cloud folder.")
        -- a folder and the switch: ticked. Off for this once: the switch stays as it is
        ui.stack, ui.cloud.asked = {}, {}
        BackupWindows.create(plugin)
        ui:tap("☑ " .. UPLOAD)
        ui:tap("Create Backup")
        TestRunner:assertEqual(#ui.cloud.asked .. ui:top().text:match("[^\n]+$"), "0/koreader/koassistant_backups")
        ui.stack, ui.sync.switch = {}, nil
        BackupWindows.create(plugin)
        TestRunner:assertTrue(ui:has("☐ " .. UPLOAD))
        -- how else it can end
        ui.sync.switch = true
        for _idx, c in ipairs({
            { "stopped", false, "The upload was cancelled." },
            { "unreached", true, "Not uploaded: the cloud folder could not be reached. The backup will be uploaded automatically when there is a connection." },
            { "refused", true, "Not uploaded. <refused>\nThe upload will be tried again automatically." },
            -- (its reason says to choose another folder: nothing goes there by itself)
            { "no_folder", true, "Not uploaded. <no_folder>\nThen upload the backup again, from its window in View Backups." },
            { "name_taken", false, "Not uploaded. <name_taken>" },
            { "too_large", false, "Not uploaded. <too_large>" },
            { "queued", true, "Not uploaded yet: another backup is being created or uploaded in the background. This one follows automatically." },
        }) do
            ui.stack, ui.cloud.why, ui.cloud.later = {}, c[1], c[2]
            BackupWindows.create(plugin)
            ui:tap("Create Backup")
            local text = ui:top().text
            TestRunner:assertEqual(text:sub(-#c[3] - 2), "\n\n" .. c[3], text)
        end
    end)
end)

TestRunner:test("Create Backup: the keys go to a cloud only after a question", function()
    with(function(ui, manager, plugin)
        manager.gives.result = function() return { success = true, size = 10, backup_name = "x.koa", left_out = {} } end
        ui.sync.set, ui.sync.switch = { name = "My Cloud /KOA" }, true
        BackupWindows.create(plugin)
        ui:tap("☐ API Keys (as plain text)")
        ui:tap("Create Backup")
        TestRunner:assertTrue(ui:top().text:find("^This backup contains your API keys as plain text") ~= nil, ui:top().text)
        TestRunner:assertEqual(#manager.asked + #ui.cloud.asked, 0, "nothing is made before the answer")
        local question = ui:top()
        ui:tap("Upload")
        ui.UIManager:close(question)
        TestRunner:assertEqual(kindsOf(manager.asked[1].opts):match("^%S+ %S+") .. " " .. ui.cloud.asked[1], "actions api_keys send x.koa")
        -- not uploaded: no question
        ui.stack, manager.asked = {}, {}
        BackupWindows.create(plugin)
        ui:tap("☐ API Keys (as plain text)")
        ui:tap("☑ " .. UPLOAD)
        ui:tap("Create Backup")
        TestRunner:assertEqual(#manager.asked, 1)
    end)
end)

-- ── The list, and one backup ─────────────────────────────────────────────────

TestRunner:test("the list: when each was made and its size; none says where one from another device goes", function()
    with(function(ui, manager, plugin)
        BackupWindows.list(plugin)
        TestRunner:assertEqual(ui:top().title:match("^[^\n]+"), "No backups on this device")
        TestRunner:assertEqual(ui:top().text,
            "To restore a backup from another device, copy it to this folder:\n/koreader/koassistant_backups")
        TestRunner:assertEqual(texts(ui), "Close")
        ui.stack = {}
        BackupWindows.list(plugin, true)
        TestRunner:assertEqual(#ui.stack, 0, "after the last one was deleted")
        manager.held = { { path = "/b", time = at(27, 22), size = 1024, is_restore_point = true }, { path = "/a", time = at(26, 9), size = 3 * 1024 * 1024 } }
        BackupWindows.list(plugin)
        TestRunner:assertEqual(manager.asked[#manager.asked], "clean", "old restore points go first")
        TestRunner:assertEqual(texts(ui), "2026-12-27 22:05 (1.0 KB), restore point|2026-12-26 09:05 (3.0 MB)|Close")
        TestRunner:assertTrue(ui:top().title:find("^Backups: 2 %(3.0 MB%)") ~= nil, ui:top().title)
        TestRunner:assertTrue(ui:top().text:find("All but the latest are deleted after a week", 1, true) ~= nil)
        ui:tap("Close")
        TestRunner:assertEqual(#ui.stack, 0)
        -- whose it is where it is another device's, and that it was made by itself
        manager.held = { { path = "/c", time = at(27, 22), size = 1024, auto = true, ours = true, device = "Reader One" },
            { path = "/d", time = at(26, 9), size = 1024, auto = true, device = "Reader Two", incomplete = true } }
        BackupWindows.list(plugin)
        TestRunner:assertEqual(texts(ui),
            "2026-12-27 22:05 (1.0 KB), automatic|2026-12-26 09:05 (1.0 KB), Reader Two, automatic, incomplete|Close")
    end)
end)

local IN_CLOUD = "Backups in the cloud folder…"
TestRunner:test("the backups in the cloud folder: a list of their own, and what is downloaded gets a backup's window", function()
    with(function(ui, manager, plugin)
        ui.sync.plugin = true
        BackupWindows.list(plugin)
        TestRunner:assertEqual(texts(ui), IN_CLOUD .. "|Close", "with none on this device too")
        ui:tap(IN_CLOUD)
        TestRunner:assertEqual(#ui.stack .. " " .. manager.asked[#manager.asked], "1 a folder for backups", "the list stays under KOReader's")
        ui.sync.picks, ui.cloud.why, ui.cloud.held = { name = "My Cloud /KOA" }, "refused", nil
        ui:tap(IN_CLOUD)
        TestRunner:assertEqual(#ui.stack .. ui:top().text, "2<refused>", "and under what went wrong")
        ui.UIManager:close(ui:top())
        ui.cloud.why, ui.cloud.held = nil, {}
        ui:tap(IN_CLOUD)
        TestRunner:assertEqual(#ui.stack .. ui:top().title:match("^[^\n]+") .. texts(ui), "1No backups in the cloud folderClose")
        ui:tap("Close")
        -- two there: this device's own, which is here too, and another's
        local own = { name = "own.koa", path = "/own", time = at(27, 22), size = 1024, ours = true, device = "Reader One",
            manifest = manifest("chats", { counts = {} }) }
        local theirs = { name = "theirs.koa", time = at(26, 9), size = 2048, device = "Reader Two", auto = true }
        manager.held, ui.cloud.held, ui.cloud.also = { own }, { own, theirs }, { ["own.koa"] = own }
        BackupWindows.list(plugin)
        ui:tap(IN_CLOUD)
        local LIST = "2026-12-27 22:05 (1.0 KB)|2026-12-26 09:05 (2.0 KB), Reader Two, automatic|Close"
        TestRunner:assertEqual(#ui.stack .. texts(ui), "1" .. LIST, "this device's list is gone")
        TestRunner:assertTrue(ui:top().title:find("^Backups in the cloud folder: 2 %(3.0 KB%)") ~= nil, ui:top().title)
        TestRunner:assertTrue(ui:top().text:find("My Cloud /KOA", 1, true) ~= nil)
        ui:tap("2026-12-27 22:05 (1.0 KB)")
        TestRunner:assertEqual(texts(ui), "Delete|Close|Open")
        TestRunner:assertEqual(ui:top().text, "1.0 KB, in the cloud folder.\nCreated on this device.\nIt is also stored on this device.")
        ui:tap("Open")
        TestRunner:assertEqual(#ui.stack .. texts(ui) .. #ui.cloud.asked, "1● Replace|○ Merge|☑ Chats|Delete|Close|Restore0", "nothing is downloaded twice")
        ui:tap("Close")
        TestRunner:assertEqual(texts(ui), "2026-12-27 22:05 (1.0 KB)|" .. IN_CLOUD .. "|Close", "and from there to this device's list")
        ui:tap(IN_CLOUD)
        ui:tap("2026-12-26 09:05 (2.0 KB), Reader Two, automatic")
        TestRunner:assertEqual(ui:top().text .. texts(ui), "2.0 KB, in the cloud folder.\nCreated on Reader Two.Delete|Close|Download")
        -- stopped, failed, there
        ui:tap("Download")
        TestRunner:assertEqual(#ui.stack .. texts(ui), "1Delete|Close|Download", "stopped by a tap")
        ui.cloud.why = "broke_off"
        ui:tap("Download")
        TestRunner:assertEqual(#ui.stack .. ui:top().text, "2<broke_off>")
        ui.UIManager:close(ui:top())
        ui.cloud.why = nil
        ui.cloud.brings = { name = "theirs.koa", path = "/theirs", time = at(26, 9), size = 2048, device = "Reader Two",
            manifest = manifest("chats", { device = OTHER, counts = {} }) }
        manager.held[2] = ui.cloud.brings
        ui:tap("Download")
        TestRunner:assertEqual(#ui.stack .. texts(ui), "1○ Replace|● Merge|☑ Chats|Delete|Close|Restore")
    end)
end)

TestRunner:test("a backup is uploaded from its own window: a folder first where there is none, a question first with keys in it", function()
    with(function(ui, manager, plugin)
        manager.held = { { name = "a.koa", path = "/a", time = at(26, 9), size = 1, manifest = manifest("chats", { counts = {} }) },
            { name = "b.koa", path = "/b", time = at(25, 9), size = 1, manifest = manifest("chats api_keys") } }
        local function openOne(day)
            ui.stack = {}
            BackupWindows.list(plugin)
            ui:tap("2026-12-" .. day .. " 09:05 (1 B)")
        end
        openOne(26)
        TestRunner:assertFalse(ui:has(UPLOAD), "a KOReader without Cloud storage")
        ui.sync.plugin = true
        openOne(26)
        TestRunner:assertEqual(texts(ui), "● Replace|○ Merge|☑ Chats|" .. UPLOAD .. "|Delete|Close|Restore")
        ui:tap(UPLOAD)
        TestRunner:assertEqual(#ui.stack .. manager.asked[#manager.asked] .. #ui.cloud.asked, "1a folder for backups0", "none was picked: nothing goes")
        ui.sync.picks = { name = "My Cloud /KOA" }
        ui:tap(UPLOAD)
        TestRunner:assertEqual(#ui.stack .. ui.cloud.asked[1] .. " " .. ui:top().text, "2send a.koa Uploaded to the cloud folder.", "said over its window")
        ui.UIManager:close(ui:top())
        ui.cloud.why, ui.cloud.later = "full", true
        ui:tap(UPLOAD)
        TestRunner:assertEqual(ui:top().text, "Not uploaded. <full>\nThe upload will be tried again automatically.")
        -- the ticks are the restore's: it goes as it is, with its keys
        ui.cloud.why, ui.cloud.asked = nil, {}
        openOne(25)
        ui:tap("☑ API Keys")
        ui:tap(UPLOAD)
        TestRunner:assertTrue(ui:top().text:find("^This backup contains your API keys as plain text") ~= nil, ui:top().text)
        TestRunner:assertEqual(#ui.cloud.asked, 0, "not before the answer")
        ui:tap("Upload")
        TestRunner:assertEqual(ui.cloud.asked[1], "send b.koa")
    end)
end)

TestRunner:test("Delete in the cloud folder asks, and leads back to that list", function()
    with(function(ui, _manager, plugin)
        ui.sync.set = { name = "My Cloud /KOA" }
        local one, two = { name = "1.koa", time = at(27, 22), size = 1, ours = true }, { name = "2.koa", time = at(26, 9), size = 1 }
        ui.cloud.held, ui.cloud.also = { one, two }, { ["1.koa"] = one }
        BackupWindows.list(plugin)
        ui:tap(IN_CLOUD)
        ui:tap("2026-12-27 22:05 (1 B)")
        ui:tap("Delete")
        TestRunner:assertTrue(ui:top().text:find("from the cloud folder?\n\nBackup of 2026-12-27 22:05\n\nThis cannot be undone.\nThe copy on this device is kept.", 1, true) ~= nil, ui:top().text)
        TestRunner:assertEqual(#ui.cloud.asked, 0, "not before the answer")
        ui.cloud.stuck = true
        ui:tap("Delete")
        TestRunner:assertEqual(ui:top().text, "Failed to delete the backup.")
        ui.cloud.stuck, ui.stack = nil, { ui.stack[1] }
        ui:tap("Delete")
        local question = ui:top()
        ui:tap("Delete")
        ui.UIManager:close(question)
        TestRunner:assertEqual(#ui.stack .. texts(ui), "12026-12-26 09:05 (1 B)|Close")
        ui:tap("2026-12-26 09:05 (1 B)")
        ui:tapOutside()
        TestRunner:assertEqual(#ui.stack .. texts(ui), "12026-12-26 09:05 (1 B)|Close", "a tap outside leads there too")
        ui:tap("2026-12-26 09:05 (1 B)")
        ui:tap("Delete")
        TestRunner:assertFalse(ui:top().text:find("on this device", 1, true) ~= nil)
        question = ui:top()
        ui:tap("Delete")
        ui.UIManager:close(question)
        TestRunner:assertEqual(#ui.stack .. ui:top().title:match("^[^\n]+"), "1No backups in the cloud folder")
    end)
end)

TestRunner:test("a backup: what is in it and how many of each, one window at a time, and back to the list", function()
    with(function(ui, manager, plugin)
        manager.held = { { path = "/a", time = at(26, 9), size = 512, manifest = manifest("settings actions content books chats results notebooks") } }
        BackupWindows.list(plugin)
        ui:tap("2026-12-26 09:05 (512 B)")
        TestRunner:assertEqual(#ui.stack, 1, "the list has gone")
        TestRunner:assertEqual(texts(ui), "● Replace|○ Merge|" .. ticked({ "Settings", "Actions (own: 3)", "Domains & Behaviors (3)",
            "Groups & Book Settings (groups: 4)", "Chats (120)", "X-Rays & Saved Results (books: 14)", "Notebooks (9)" })
            .. "|Delete|Close|Restore")
        TestRunner:assertTrue(ui:top().title:find("Backup of 2026-12-26 09:05", 1, true) == 1, ui:top().title)
        TestRunner:assertTrue(ui:top().text:find("512 B, created on this device with KOAssistant " .. Paths.meta().version .. ".", 1, true) ~= nil, ui:top().text)
        TestRunner:assertEqual(#ui.waits, 0, "a small one is looked into at once")
        -- both ways out lead to the list
        ui:tap("Close")
        TestRunner:assertEqual(texts(ui), "2026-12-26 09:05 (512 B)|Close")
        ui:tap("2026-12-26 09:05 (512 B)")
        ui:tapOutside()
        TestRunner:assertEqual(#ui.stack .. texts(ui), "12026-12-26 09:05 (512 B)|Close")
        -- a large one behind a message, whose tap leads back too
        manager.held[1].size = 20 * 1024 * 1024
        manager.tapped = true
        ui:tap("2026-12-26 09:05 (512 B)")
        TestRunner:assertEqual(ui.waits[1] .. #ui.stack, "Reading backup… (tap to cancel)1")
        TestRunner:assertTrue(ui:has("2026-12-26 09:05 (20.0 MB)"))
        -- one that cannot be read can be deleted
        manager.held[1].manifest, manager.tapped = nil, false
        ui:tap("2026-12-26 09:05 (20.0 MB)")
        TestRunner:assertTrue(ui:top().text:find("cannot be read", 1, true) ~= nil)
        TestRunner:assertEqual(texts(ui), "Delete|Close")
    end)
end)

TestRunner:test("Replace or Merge: by whose backup it is, and the line under it says what each does", function()
    with(function(ui, manager, plugin)
        local function open(held)
            ui.stack = {}
            manager.held = { { path = "/a", time = at(26, 9), size = 512, manifest = held } }
            BackupWindows.list(plugin)
            ui:tap("2026-12-26 09:05 (512 B)")
        end
        open(manifest("chats notebooks", { device = OTHER, counts = {} }))
        TestRunner:assertEqual(texts(ui), "○ Replace|● Merge|☑ Chats|☑ Notebooks|Delete|Close|Restore",
            "another device's is added to what is here; only what it has is offered")
        TestRunner:assertTrue(ui:top().text:find("created on Reader Two with", 1, true) ~= nil, ui:top().text)
        TestRunner:assertTrue(ui:top().text:find("\nMerge: selected items are added", 1, true) ~= nil)
        -- the ticks stay when the way changes
        ui:tap("☑ Chats")
        ui:tap("○ Replace")
        TestRunner:assertEqual(#ui.stack .. texts(ui), "1● Replace|○ Merge|☐ Chats|☑ Notebooks|Delete|Close|Restore")
        TestRunner:assertTrue(ui:top().text:find("\nReplace: selected items are set back", 1, true) ~= nil)
        -- one from before v0.27 names no device and no kinds
        open({ plugin_version = "0.19.2", contents = { settings = true, chats = true, api_keys = false }, counts = { chats = 7 } })
        TestRunner:assertEqual(texts(ui), "● Replace|○ Merge|" .. ticked({ "Settings", "Actions", "Domains & Behaviors",
            "Groups & Book Settings", "Chats (7)" }) .. "|Delete|Close|Restore")
        TestRunner:assertTrue(ui:top().text:find("512 B, created with KOAssistant 0.19.2.", 1, true) == 1, ui:top().text)
        -- one of a newer version says so
        open(manifest("chats", { plugin_version = "99.0.0" }))
        TestRunner:assertTrue(ui:top().text:find("⚠ Created with a newer version.", 1, true) ~= nil)
    end)
end)

TestRunner:test("a backup that is without something says so: in its window, and once when it was made automatically", function()
    with(function(ui, manager, plugin)
        manager.held = { { path = "/a", time = at(26, 9), size = 1, incomplete = true,
            manifest = manifest("chats", { counts = {}, left_out = { "Ferry.epub", "Orchard.epub" } }) } }
        BackupWindows.list(plugin)
        ui:tap("2026-12-26 09:05 (1 B), incomplete")
        TestRunner:assertEqual(texts(ui), "● Replace|○ Merge|☑ Chats|⚠ Not included: 2…|Delete|Close|Restore")
        ui:tap("⚠ Not included: 2…")
        local NAMES = "Not included, because the file was not found or could not be read:\n• Ferry.epub\n• Orchard.epub"
        TestRunner:assertEqual(#ui.stack .. ui:top().text, "2" .. NAMES, "over its window")
        ui.stack = {}
        BackupWindows.incomplete({ "Ferry.epub", "Orchard.epub" })
        TestRunner:assertEqual(#ui.stack .. ui:top().text, "1The automatic backup is incomplete.\n\n" .. NAMES)
    end)
end)

TestRunner:test("Delete asks, and leads back to the list without it", function()
    with(function(ui, manager, plugin)
        manager.held = { { path = "/a", time = at(26, 9), size = 1, manifest = manifest("chats") },
            { path = "/b", time = at(25, 9), size = 1, manifest = manifest("chats") } }
        BackupWindows.list(plugin)
        ui:tap("2026-12-26 09:05 (1 B)")
        ui:tap("Delete")
        TestRunner:assertTrue(ui:top().text:find("Backup of 2026-12-26 09:05", 1, true) ~= nil)
        TestRunner:assertEqual(#manager.held, 2, "not before the answer")
        manager.stuck = true
        ui:tap("Delete")
        TestRunner:assertEqual(ui:top().text, "Failed to delete the backup.")
        manager.stuck = false
        ui.stack = { ui.stack[1] }
        ui:tap("Delete")
        local question = ui:top()
        ui:tap("Delete")
        ui.UIManager:close(question)
        TestRunner:assertEqual(#ui.stack .. texts(ui), "12026-12-25 09:05 (1 B)|Close")
        ui:tap("2026-12-25 09:05 (1 B)")
        ui:tap("Delete")
        question = ui:top()
        ui:tap("Delete")
        ui.UIManager:close(question)
        TestRunner:assertEqual(#ui.stack, 0, "that was the last")
    end)
end)

-- ── Restore ──────────────────────────────────────────────────────────────────

-- To the question before a restore, and its yes
local function restore(ui, manager, plugin, held, before)
    ui.stack = {}
    manager.held = { { path = "/a", time = at(26, 9), size = 1, manifest = held or manifest("settings chats") } }
    BackupWindows.list(plugin)
    ui:tap("2026-12-26 09:05 (1 B)")
    if before then before() end
    ui:tap("Restore")
    local question = ui:top()
    TestRunner:assertTrue(question.text:find("A restore point is created first", 1, true) ~= nil)
    ui.UIManager:close(question)
    question.ok_callback()
end

TestRunner:test("a restore: what is ticked, the way that is picked, and this instance holds nothing of before", function()
    with(function(ui, manager, plugin)
        local under
        manager.gives.result = function(opts)
            under = ui:top()
            opts.step()
            opts.reload()
            return { success = true, notes = {}, missing = {}, books = { ["/book.epub"] = true }, restore_point = "/p" }
        end
        restore(ui, manager, plugin, nil, function() ui:tap("○ Merge"); ui:tap("☑ Settings") end)
        local asked = manager.asked[#manager.asked]
        TestRunner:assertEqual(asked.path .. ": " .. kindsOf(asked.opts), "/a: chats")
        TestRunner:assertEqual(asked.opts.merge, true)
        TestRunner:assertTrue(asked.opts.ui == plugin.ui)
        TestRunner:assertEqual(ui.waits[1], "Preparing to restore… (tap to cancel)")
        TestRunner:assertTrue(under == manager.message and under.dismissable == false, "from there on nothing can stop it")
        TestRunner:assertEqual(under.moved, 1, "its message moves")
        TestRunner:assertEqual(plugin.calls[1] .. " " .. plugin.calls[2], "flush reload")
        TestRunner:assertEqual(plugin.action_service.actions_cache, nil, "the list of actions is read again")
        TestRunner:assertTrue(plugin.calls[3]["/book.epub"], "the open book's windows look again")
        TestRunner:assertEqual(#plugin.calls, 3)
        -- the end of it
        TestRunner:assertEqual(#ui.stack .. texts(ui), "1Later|Restart Now")
        TestRunner:assertEqual(ui:top().title:match("^[^\n]+"), "Backup restored")
        TestRunner:assertTrue(manager.held_sync, "no automatic sync before the restart")
        local restarts = 0
        ui.UIManager.restartKOReader = function() restarts = restarts + 1 end
        ui:tap("Restart Now")
        ui.UIManager.restartKOReader = nil
        TestRunner:assertEqual(restarts, 1)
        -- a backup from before v0.10 has its chats in folders
        manager.gives.result = function() return { success = true, notes = {}, missing = {}, books = {}, v1_chats_restored = true } end
        restore(ui, manager, plugin)
        TestRunner:assertEqual(plugin.calls[#plugin.calls - 1], "old chats", "before the windows look again")
    end)
end)

TestRunner:test("a restore's end: what was left out, the books that are not here, the sync that stays on", function()
    with(function(ui, manager, plugin)
        manager.gives.result = function()
            return { success = true, notes = { "The backup does not contain configuration.lua. The existing file was kept." }, books = {},
                missing = { "/there/a.epub", "/there/b.epub" } }
        end
        ui.sync.folder = function() return { name = "a cloud" } end
        restore(ui, manager, plugin)
        TestRunner:assertEqual(ui:top().text, "Please restart KOReader for all changes to take effect.\n"
            .. "• The backup does not contain configuration.lua. The existing file was kept.\n\n"
            .. "Books not found on this device: 2\n• a.epub\n• b.epub\n"
            .. "Copy these books to this device, open each of them once, then restore again with Merge.\n\n"
            .. "Sync between devices is still on. Data that is in the cloud folder but not in this backup returns with the next sync.")
        -- one from before v0.27 has the folders of its books alone
        restore(ui, manager, plugin, { plugin_version = "0.26.1", contents = { settings = true, chats = true } })
        TestRunner:assertTrue(ui:top().text:find("• b.epub\nBackups created before version 0.27 find books only in their original folder. "
            .. "Newer backups find them in any folder.\n\n", 1, true) ~= nil, ui:top().text)
    end)
end)

TestRunner:test("a restore that is stopped, or that fails", function()
    with(function(ui, manager, plugin)
        manager.tapped = true
        restore(ui, manager, plugin)
        TestRunner:assertEqual(#ui.stack, 0, "stopped by a tap")
        manager.tapped = false
        -- no restore point, no restore
        manager.gives.ready = { success = false, error = "No room." }
        manager.gives.result = function() return manager.gives.ready end
        manager.message = nil
        restore(ui, manager, plugin)
        TestRunner:assertEqual(ui:top().text, "Restore failed. No room.")
        TestRunner:assertEqual(manager.message, nil, "nothing says Restoring")
        -- halfway
        manager.gives.ready = nil
        manager.gives.result = function() return { success = false, error = "No room.", rolled_back = true, lost = {} } end
        restore(ui, manager, plugin)
        TestRunner:assertEqual(#ui.stack .. ui:top().text, "1Restore failed. No room.\n\nNo data was changed.")
        manager.gives.result = function()
            return { success = false, error = "No room.", rolled_back = false, lost = { "x.lua" }, kept = "/koreader/koassistant_backups/previous_files_1" }
        end
        restore(ui, manager, plugin)
        TestRunner:assertEqual(ui:top().text, "Restore failed. No room.\n\nThese files could not be returned to their previous state:\n• x.lua\n\n"
            .. "Their previous content is in this folder:\n/koreader/koassistant_backups/previous_files_1")
        TestRunner:assertEqual(#plugin.calls, 4, "the settings file, before each; nothing else")
    end)
end)

TestRunner:test("KOReader was closed in the middle of a restore: what the next start says", function()
    with(function(ui)
        local function says(result)
            ui.stack = {}
            BackupWindows.interrupted(result)
            TestRunner:assertEqual(#ui.stack, 1)
            return ui:top().text
        end
        local folder = "/koreader/koassistant_backups/previous_files_1"
        TestRunner:assertEqual(says({ lost = {} }), "KOReader was closed during a restore. The restore was undone.\n\n"
            .. "No data was changed. To restore the backup, start again.")
        TestRunner:assertEqual(says({ lost = { "a.sdr/x.lua" }, kept = folder }), "KOReader was closed during a restore. The restore was undone.\n\n"
            .. "These files could not be returned to their previous state:\n• a.sdr/x.lua\n\nTheir previous content is in this folder:\n" .. folder)
        TestRunner:assertEqual(says({ unfinished = true, lost = {}, kept = folder }), "A restore was interrupted, and KOAssistant was used after it. "
            .. "The restore was not undone and may be incomplete.\n\nThe files as they were before the restore are in this folder:\n" .. folder)
    end)
end)

TestRunner:test("nothing is restored while a sync, a background task or an X-Ray is at work: said before the question", function()
    with(function(ui, manager, plugin)
        local function tap()
            ui.stack = {}
            manager.held = { { path = "/a", time = at(26, 9), size = 1, manifest = manifest("chats") } }
            BackupWindows.list(plugin)
            ui:tap("2026-12-26 09:05 (1 B)")
            ui:tap("Restore")
            TestRunner:assertEqual(#ui.stack, 2, "over the backup's window")
            return ui:top().text
        end
        for _idx, case in ipairs({
            -- (one nobody asked for makes way; one the reader asked for does not)
            { ui.sync, "makeWay", "A sync is in progress.", false },
            { ui.tasks, "any", "There are unfinished or unopened background tasks." },
            { ui.xray, "ladderBuild", "An X-Ray is being updated in the background." },
            { ui.xray, "isInFlight", "An X-Ray is being updated in the background." },
        }) do
            local module, name, says = case[1], case[2], case[3]
            local was = module[name]
            module[name] = function() return case[4] == nil end
            TestRunner:assertEqual(tap():match("^[^.]+%."), says, name)
            module[name] = was
        end
        TestRunner:assertTrue(tap():find("A restore point is created first", 1, true) ~= nil)
        -- one that began behind the question: asked again at the reader's yes
        ui.sync.makeWay = function() return false end
        ui:tap("Restore")
        TestRunner:assertEqual(ui:top().text:match("^[^.]+%."), "A sync is in progress.")
        for _idx, asked in ipairs(manager.asked) do TestRunner:assertEqual(asked, "clean", "the lists alone") end
    end)
end)

return TestRunner:summary()
