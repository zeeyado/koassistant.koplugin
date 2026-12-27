--[[
Unit tests: backups and restores (koassistant/storage/backup_manager.lua, restore.lua)
against a real folder, with the archives made and read by tar.

A backup holds what was picked and no more, whole or not at all. A restore brings back
what was picked of it, by Replace or by Merge; the first thing that goes wrong puts every
file back as it was. Backups of older versions are read as before.

(How two sides' settings are joined: test_settings_join.lua. Books, X-Rays, chats and
notebooks on another device, in KOReader: tests/scenarios/s76.)

Run: lua tests/run_tests.lua --unit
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
print("")
print("  [backups: what goes in, what comes back]")

local has_lfs, lfs = pcall(require, "lfs")
if not has_lfs then
    print("  SKIP: real luafilesystem not available in this Lua")
    return true
end

-- ── A device: a folder with its settings, its data and the plugin's folder ───

-- A folder per run: several sessions run this suite at the same time (B938)
local TMP = string.format("/tmp/koa_backup_test_%d_%d", os.time(), math.random(1, 1e9))
local ROOT = TMP
local function sh(command, ...) return os.execute(string.format(command, ...)) end
local function exists(path) return lfs.attributes(path, "mode") ~= nil end
local function read(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    return text
end
local function write(path, text)
    sh('mkdir -p "%s"', path:match("^(.+)/"))
    local file = assert(io.open(path, "wb"))
    file:write(text)
    file:close()
end

-- Every module of ours is loaded anew under these, and what was there comes back at the end
local STAND_INS = { "datastorage", "luasettings", "docsettings", "dump", "ffi/sha2", "util", "libs/libkoreader-lfs", "readhistory" }
local before = { G = rawget(_G, "G_reader_settings") }
for name, module in pairs(package.loaded) do
    if name:find("^koassistant%.") then before[name], package.loaded[name] = module, nil end
end
for _idx, name in ipairs(STAND_INS) do before[name], package.loaded[name] = package.loaded[name], nil end
local function putBack()
    for name in pairs(package.loaded) do
        if name:find("^koassistant%.") then package.loaded[name] = nil end
    end
    for _idx, name in ipairs(STAND_INS) do package.loaded[name] = nil end
    _G.G_reader_settings, before.G = before.G, nil
    for name, module in pairs(before) do package.loaded[name] = module end
    sh('rm -rf "%s"', TMP)
end

local function dump(v)
    if type(v) ~= "table" then return type(v) == "string" and string.format("%q", v) or tostring(v) end
    local out = {}
    for k, x in pairs(v) do out[#out + 1] = "[" .. dump(k) .. "]=" .. dump(x) end
    return "{" .. table.concat(out, ",") .. "}"
end
local function tableIn(path)
    local ok, data = pcall(assert(load(read(path) or "return {}", "=file", "t", {})))
    return ok and data or {}
end
local function store(data, path)
    return {
        data = data,
        readSetting = function(self, key, default)
            if self.data[key] == nil then return default end
            return self.data[key]
        end,
        saveSetting = function(self, key, value) self.data[key] = value end,
        delSetting = function(self, key) self.data[key] = nil end,
        flush = function(self) if path then write(path, "return " .. dump(self.data) .. "\n") end end,
    }
end
package.loaded["libs/libkoreader-lfs"] = lfs
package.loaded["datastorage"] = { getDataDir = function() return ROOT .. "/data" end,
    getSettingsDir = function() return ROOT .. "/settings" end }
package.loaded["luasettings"] = { open = function(_self, path) return store(exists(path) and tableIn(path) or {}, path) end }
package.loaded["docsettings"] = { getSidecarDir = function(_self, path) return (path:gsub("%.%w+$", "")) .. ".sdr" end }
package.loaded["dump"] = dump
package.loaded["ffi/sha2"] = { md5 = function(s) return string.format("%016x", #s) end }
package.loaded["util"] = { makePath = function(path) sh('mkdir -p "%s"', path); return true end }
package.loaded["readhistory"] = { hist = {} }
_G.G_reader_settings = store({})

local BackupManager = require("koassistant.storage.backup_manager")
local ActionService = require("koassistant.prompts.action_service")
local FolderSettings = require("koassistant.books.folder_settings")
local PanelStore = require("koassistant.ui.panel_store")
local PinnedManager = require("koassistant.artifacts.pinned_manager")
local BookGroups = require("koassistant.books.book_groups")
local Registry = require("koassistant.storage.storage_registry")

local SETTINGS = TMP .. "/settings/koassistant_settings.lua"
local GROUPS = TMP .. "/settings/koassistant_book_groups.lua"
local PINS = TMP .. "/settings/koassistant_pinned_general.lua"
local FOLDERS = TMP .. "/settings/" .. FolderSettings.FILE
local CHATS = TMP .. "/settings/koassistant_general_chats.lua"
local BACKUPS = TMP .. "/data/koassistant_backups"

local ALL = {}
for _idx, kind in ipairs(Registry.KINDS) do ALL[kind] = true end

local function settings(features, top)
    local data = { features = features }
    for key, value in pairs(top or {}) do data[key] = value end
    write(SETTINGS, "return " .. dump(data) .. "\n")
end
local function features() return tableIn(SETTINGS).features end
local function byId(list)
    local out = {}
    for _idx, item in ipairs(list or {}) do out[item.id] = item end
    return out
end
local function groups() return byId(tableIn(GROUPS).book_groups.groups) end

-- The device as it is when a test begins
local CONFIGURATION, DOMAIN, KEYS = "-- user config\nreturn { provider = \"openai\" }\n", "# Academic\nA custom domain.\n",
    "return { gemini = \"from the file\" }\n"
local function fresh()
    sh('rm -rf "%s"', TMP)
    _G.G_reader_settings.data = {}
    BackupManager.PLUGIN_DIR = TMP .. "/plugin"
    sh('mkdir -p "%s/data"', TMP)
    settings({ a_switch = "as backed up", api_keys = { anthropic = "sk-secret" },
        openai_codex_oauth = { access_token = "oauth-access" } }, { provider = "anthropic" })
    write(GROUPS, "return " .. dump({ book_groups = { version = 1, next_id = 2, groups = {
        { id = "g1", name = "Series", books = { "/b/1.epub" } } } } }))
    write(PINS, "return {}")
    PinnedManager.writeFile(PINS, { { id = "pin_1", action_text = "Chat", result = "first", timestamp = 1 } })
    write(CHATS, "return " .. dump({ chats = { c1 = { id = "c1", title = "A chat", timestamp = 1, messages = {} } } }))
    write(TMP .. "/plugin/configuration.lua", CONFIGURATION)
    write(TMP .. "/plugin/apikeys.lua", KEYS)
    write(TMP .. "/plugin/domains/academic.md", DOMAIN)
    write(TMP .. "/plugin/behaviors/terse.md", "# Terse\nBe brief.\n")
    BookGroups.reload()
    FolderSettings.reload()
    require("koassistant.storage.book_sync").forgetDevice()
    return BackupManager:new()
end

local function good(result)
    TestRunner:assertTrue(result and result.success, "it failed: " .. tostring(result and result.error))
    return result
end
local function backup(manager, kinds) return good(manager:createBackup({ kinds = kinds or ALL })).backup_path end
local function restore(manager, path, kinds, merge, opts)
    opts = opts or { skip_restore_point = true }
    opts.kinds, opts.merge = kinds or ALL, merge
    return manager:restoreBackup(path, opts)
end
local function unpacked(path)
    local dir = TMP .. "/unpacked_" .. math.random(1, 1e9)
    sh('mkdir -p "%s" && tar -xzf "%s" -C "%s"', dir, path, dir)
    return dir
end
-- An archive as an older version made it, or a broken one
local function archive(name, files)
    local dir = TMP .. "/made_" .. name
    for file, text in pairs(files) do write(dir .. "/" .. file, text) end
    local path = BACKUPS .. "/koassistant_backup_" .. name .. ".koa"
    sh('tar -czf "%s" -C "%s" .', path, dir)
    return path
end
local function oldManifest(contents)
    return '{"version":"1.0","plugin_version":"0.23.0","timestamp":1,"created_date":"2026-01-01","contents":{'
        .. contents .. '},"counts":[],"settings_schema_version":"2","notes":""}'
end
-- From here on it is another device
local function otherDevice()
    os.remove(TMP .. "/settings/koassistant_sync.lua")
    require("koassistant.storage.book_sync").forgetDevice()
end
-- Every file of the device by its name, as one table
local function state()
    local out = {}
    local function walk(dir)
        for entry in lfs.dir(dir) do
            local path = dir .. "/" .. entry
            if entry ~= "." and entry ~= ".." then
                if lfs.attributes(path, "mode") == "directory" then walk(path) else out[path:sub(#TMP + 2)] = read(path) end
            end
        end
    end
    walk(TMP .. "/settings")
    walk(TMP .. "/plugin")
    -- (this device's own file about its syncs and its books' codes)
    out["settings/koassistant_sync.lua"] = nil
    return out
end
local function sameState(a, b)
    for name, text in pairs(a) do
        TestRunner:assertTrue(b[name] == text, name .. " is not as it was")
    end
    for name in pairs(b) do TestRunner:assertTrue(a[name], name .. " was not there") end
end
local function nothingLeft()
    for entry in lfs.dir(BACKUPS) do
        TestRunner:assertTrue(entry:sub(1, 1) ~= "." or entry == "." or entry == "..", "left behind: " .. entry)
    end
end

-- ── Making one ───────────────────────────────────────────────────────────────

TestRunner:test("a full backup: an archive with every part, and a manifest that says what is in it", function()
    local manager = fresh()
    write(TMP .. "/plugin/domains/._academic.md", "\0\5\22\7binary")  -- (macOS leaves one beside every copied file, #112)
    write(TMP .. "/plugin/domains/cover.png", "x")
    local made = good(manager:createBackup({ kinds = ALL }))
    TestRunner:assertEqual(made.size, lfs.attributes(made.backup_path, "size"))
    TestRunner:assertEqual(made.counts.domains .. " " .. made.counts.behaviors .. " " .. made.counts.chats .. " " .. made.counts.groups, "1 1 1 1")
    TestRunner:assertEqual(#made.left_out, 0)
    local dir = unpacked(made.backup_path)
    TestRunner:assertEqual(tableIn(dir .. "/settings/koassistant_settings.lua").features.api_keys.anthropic, "sk-secret")
    TestRunner:assertEqual(read(dir .. "/configs/configuration.lua"), CONFIGURATION)
    TestRunner:assertEqual(read(dir .. "/configs/apikeys.lua"), KEYS)
    TestRunner:assertEqual(read(dir .. "/domains/academic.md"), DOMAIN)
    TestRunner:assertTrue(not exists(dir .. "/domains/cover.png") and not exists(dir .. "/domains/._academic.md"), "what is no domain")
    TestRunner:assertTrue(exists(dir .. "/settings/koassistant_book_groups.lua") and exists(dir .. "/koassistant_chats.json"))
    local held = manager:validateBackup(made.backup_path)
    TestRunner:assertTrue(held.valid)
    TestRunner:assertEqual(held.manifest.contents.settings, true, "an older version is offered the settings too")
    for kind in pairs(ALL) do TestRunner:assertTrue(manager:kindsIn(held.manifest)[kind], kind) end
    TestRunner:assertEqual(manager:listBackups()[1].path, made.backup_path)
    nothingLeft()
end)

TestRunner:test("a backup holds what was picked and nothing else", function()
    local manager = fresh()
    local dir = unpacked(backup(manager, { settings = true }))
    local held = tableIn(dir .. "/settings/koassistant_settings.lua")
    TestRunner:assertEqual(held.features.a_switch, "as backed up")
    TestRunner:assertTrue(held.features.api_keys == nil and held.features.openai_codex_oauth == nil, "neither the keys nor the sign-in")
    for _idx, file in ipairs({ "configs/apikeys.lua", "settings/koassistant_book_groups.lua", "settings/koassistant_pinned_general.lua",
        "domains", "koassistant_chats.json", "notebooks.lua" }) do
        TestRunner:assertTrue(not exists(dir .. "/" .. file), file)
    end
    -- (an older version's Replace would take the rest of the settings for gone)
    local contents = manager:validateBackup(backup(manager, { settings = true })).manifest.contents
    TestRunner:assertTrue(contents.settings == false and contents.kinds.settings == true and contents.kinds.actions == nil)
    -- the keys alone (B1122)
    dir = unpacked(backup(manager, { api_keys = true }))
    held = tableIn(dir .. "/settings/koassistant_settings.lua")
    TestRunner:assertTrue(held.provider == nil and held.features.a_switch == nil, "no other setting")
    TestRunner:assertEqual(held.features.openai_codex_oauth.access_token, "oauth-access")
    TestRunner:assertTrue(not exists(dir .. "/configs/configuration.lua"), "and not the configuration file")
    TestRunner:assertFalse(manager:createBackup({ kinds = {} }).success, "nothing picked is no backup")
end)

TestRunner:test("a file that cannot be copied, or is cut short, fails the backup with its reason; no archive is left", function()
    local manager = fresh()
    local copy = manager._copyFile
    manager._copyFile = function(self, src, dest)
        if src:find("koassistant_book_groups.lua", 1, true) then return false, "No space left on device" end
        return copy(self, src, dest)
    end
    local failed = manager:createBackup({ kinds = ALL })
    TestRunner:assertEqual(failed.success, false)
    TestRunner:assertEqual(failed.error, "No space left on device")
    TestRunner:assertEqual(#manager:listBackups(), 0)
    nothingLeft()
    manager._copyFile = nil
    -- a card that is full can cut a file short and report nothing: its size says
    local open = io.open
    io.open = function(path, mode) -- luacheck: ignore
        local file = open(path, mode)
        if mode ~= "w" or not path:find("manifest.json", 1, true) then return file end
        return { write = function(_self, text) return file:write(text:sub(1, 10)) end, close = function() return file:close() end }
    end
    failed = manager:createBackup({ kinds = ALL })
    io.open = open -- luacheck: ignore
    TestRunner:assertEqual(failed.error, "manifest.json could not be written. The storage may be full.")
    TestRunner:assertEqual(#manager:listBackups(), 0)
    -- tar that cannot write (LuaJIT's os.execute returns a number, #110)
    TestRunner:assertFalse((manager:_createArchive(TMP .. "/no_such_folder", BACKUPS .. "/never.koa")))
end)

TestRunner:test("two backups in one second are two; the folders may be relative ones, as on an e-reader (#110)", function()
    local manager = fresh()
    local first, second = backup(manager), backup(manager)
    TestRunner:assertTrue(first ~= second and exists(first) and exists(second))
    local was, fields = lfs.currentdir(), { "BACKUP_DIR", "SETTINGS_DIR", "PLUGIN_DIR", "CHAT_DIR", "LOCK_FILE" }
    local absolute = {}
    for _idx, name in ipairs(fields) do
        absolute[name] = BackupManager[name]
        BackupManager[name] = "." .. BackupManager[name]:sub(#TMP + 1)
    end
    ROOT = "."
    lfs.chdir(TMP)
    local made = BackupManager:new():createBackup({ kinds = ALL })
    lfs.chdir(was)
    ROOT = TMP
    for name, path in pairs(absolute) do BackupManager[name] = path end
    good(made)
    TestRunner:assertTrue(made.size > 0)
    TestRunner:assertEqual(tableIn(unpacked(BACKUPS .. "/" .. made.backup_name) .. "/settings/koassistant_settings.lua").provider, "anthropic")
end)

-- ── Bringing one back ────────────────────────────────────────────────────────

TestRunner:test("all is lost: everything comes back as it was", function()
    local manager = fresh()
    local was, path = state(), backup(manager)
    sh('rm -rf "%s/settings" "%s/plugin" && mkdir -p "%s/settings" "%s/plugin"', TMP, TMP, TMP, TMP)
    BookGroups.reload()
    good(restore(manager, path))
    local now = state()
    for _idx, name in ipairs({ "plugin/configuration.lua", "plugin/apikeys.lua", "plugin/domains/academic.md", "plugin/behaviors/terse.md" }) do
        TestRunner:assertEqual(now[name], was[name], name)
    end
    TestRunner:assertEqual(tableIn(SETTINGS).provider, "anthropic")
    TestRunner:assertEqual(features().a_switch .. features().api_keys.anthropic .. features().openai_codex_oauth.access_token,
        "as backed upsk-secretoauth-access")
    TestRunner:assertEqual(groups().g1.name, "Series")
    TestRunner:assertEqual(PinnedManager.readFile(PINS)[1].result, "first")
    TestRunner:assertEqual(tableIn(CHATS).chats.c1.title, "A chat")
    nothingLeft()
end)

-- The device some time after the backup: one more of each, and a change to what it holds
local function later()
    settings({ a_switch = "changed since", custom_domains = { { id = "custom_1", name = "History", context = "edited since" },
            { id = "custom_2", name = "Made after the backup", context = "z" } },
        custom_providers = { { id = "custom_local", name = "Local" }, { id = "custom_after", name = "Made after the backup" } } }, { provider = "openai" })
    write(GROUPS, "return " .. dump({ book_groups = { version = 1, next_id = 4, groups = {
        { id = "g1", name = "Series, renamed since", books = { "/b/1.epub" } }, { id = "g3", name = "Made after the backup", books = { "/b/9.epub" } } } } }))
    PinnedManager.writeFile(PINS, { { id = "pin_1", action_text = "Chat", result = "changed since", timestamp = 1 },
        { id = "pin_2", action_text = "Chat", result = "made after the backup", timestamp = 2 } })
    FolderSettings.writeFile(FOLDERS, { folders = { ["/b/Papers"] = { a_key = "changed since" }, ["/b/Novels"] = { a_key = "set after the backup" } } })
    write(CHATS, "return " .. dump({ chats = { c2 = { id = "c2", title = "A later chat", timestamp = 2, messages = {} } } }))
    write(TMP .. "/plugin/domains/later.md", "# Later\nMade after the backup.\n")
    os.remove(TMP .. "/plugin/configuration.lua")
    write(TMP .. "/plugin/custom_actions.lua", "-- made after the backup\nreturn {}\n")
    BookGroups.reload()
    FolderSettings.reload()
end
local function withBackup()
    local manager = fresh()
    settings({ a_switch = "as backed up", custom_domains = { { id = "custom_1", name = "History", context = "as backed up" } },
        custom_providers = { { id = "custom_local", name = "Local" } } }, { provider = "anthropic" })
    FolderSettings.writeFile(FOLDERS, { folders = { ["/b/Papers"] = { a_key = "as backed up", a_never = false } } })
    local path = backup(manager)
    later()
    return manager, path
end

TestRunner:test("Merge keeps everything made after the backup (B660)", function()
    local manager, path = withBackup()
    good(restore(manager, path, ALL, true))
    local f = features()
    TestRunner:assertEqual(#f.custom_domains .. byId(f.custom_domains).custom_1.context, "2as backed up", "a domain both have is the backup's")
    TestRunner:assertTrue(byId(f.custom_providers).custom_after, "a provider")
    TestRunner:assertEqual(f.a_switch .. tableIn(SETTINGS).provider, "as backed upanthropic", "a plain setting is the backup's")
    TestRunner:assertTrue(groups().g1.name == "Series" and groups().g3.books[1] == "/b/9.epub", "a group")
    TestRunner:assertEqual(tableIn(GROUPS).book_groups.next_id, 4, "an older version counts its groups on from there")
    local pins = byId(PinnedManager.readFile(PINS))
    TestRunner:assertTrue(pins.pin_1.result == "first" and pins.pin_2, "a pinned answer")
    local folders = FolderSettings.readFile(FOLDERS).folders
    TestRunner:assertTrue(folders["/b/Novels"] and folders["/b/Papers"].a_key == "as backed up" and folders["/b/Papers"].a_never == false, "a folder's settings (B108)")
    TestRunner:assertTrue(tableIn(CHATS).chats.c1 and tableIn(CHATS).chats.c2, "a chat")
    TestRunner:assertTrue(exists(TMP .. "/plugin/domains/later.md") and exists(TMP .. "/plugin/domains/academic.md"), "a file")
    TestRunner:assertTrue(exists(TMP .. "/plugin/custom_actions.lua"))
end)

TestRunner:test("Replace: what was picked is as the backup has it; a file the backup has none of stays, and the reader is told", function()
    local manager, path = withBackup()
    local result = good(restore(manager, path))
    local f = features()
    TestRunner:assertEqual(#f.custom_domains .. #f.custom_providers .. f.a_switch, "11as backed up")
    TestRunner:assertTrue(groups().g3 == nil and groups().g1.name == "Series")
    TestRunner:assertEqual(#PinnedManager.readFile(PINS), 1)
    TestRunner:assertEqual(FolderSettings.readFile(FOLDERS).folders["/b/Novels"], nil)
    TestRunner:assertTrue(tableIn(CHATS).chats.c2 == nil and tableIn(CHATS).chats.c1)
    TestRunner:assertTrue(not exists(TMP .. "/plugin/domains/later.md"), "a domain's file")
    TestRunner:assertEqual(read(TMP .. "/plugin/configuration.lua"), CONFIGURATION)
    TestRunner:assertTrue(exists(TMP .. "/plugin/custom_actions.lua"), "the reader's own file")
    TestRunner:assertEqual(result.notes[1], "The backup does not contain custom_actions.lua. The existing file was kept.")
end)

TestRunner:test("what was not picked stays as it is", function()
    local manager, path = withBackup()
    local was = state()
    good(restore(manager, path, { chats = true }))
    local now = state()
    TestRunner:assertTrue(tableIn(CHATS).chats.c1 and not tableIn(CHATS).chats.c2)
    was["settings/koassistant_general_chats.lua"], now["settings/koassistant_general_chats.lua"] = nil, nil
    sameState(was, now)
    good(restore(manager, path, { content = true }))
    TestRunner:assertEqual(#features().custom_domains .. features().a_switch, "1changed since", "the domains made in the app go with their files")
end)

TestRunner:test("the keys: only when picked, alone or with the rest (B471, B1122)", function()
    local manager = fresh()
    local path = backup(manager)
    -- another device, with a key for another provider and settings of its own
    local function other()
        settings({ theme = "mine", api_keys = { groq = "gsk-mine" }, api_key_selected = { groq = "fp-g" } }, { provider = "gemini" })
        os.remove(TMP .. "/plugin/apikeys.lua")
        write(TMP .. "/plugin/configuration.lua", "-- mine\n")
    end
    other()
    good(restore(manager, path, { settings = true, actions = true }))
    TestRunner:assertEqual(features().api_keys.groq .. tostring(features().api_keys.anthropic) .. features().api_key_selected.groq, "gsk-minenilfp-g",
        "without them this device keeps its own, in Replace too")
    TestRunner:assertTrue(not exists(TMP .. "/plugin/apikeys.lua"))
    other()
    good(restore(manager, path, { api_keys = true }, true))
    TestRunner:assertEqual(features().api_keys.anthropic .. features().api_keys.groq .. features().openai_codex_oauth.access_token .. features().theme,
        "sk-secretgsk-mineoauth-accessmine")
    TestRunner:assertEqual(tableIn(SETTINGS).provider .. read(TMP .. "/plugin/configuration.lua"), "gemini-- mine\n", "the settings are this device's")
    TestRunner:assertEqual(read(TMP .. "/plugin/apikeys.lua"), KEYS)
    other()
    good(restore(manager, path, { api_keys = true }))
    TestRunner:assertTrue(features().api_keys.anthropic and not features().api_keys.groq and features().theme == "mine", "Replace: the backup's keys are the keys")
    -- both have a file of keys: Merge leaves this one's as it is, and what it lacks goes to the keys in Settings
    other()
    write(TMP .. "/plugin/apikeys.lua", "return { gemini = \"mine\", mistral = \"m\" }\n")
    good(restore(manager, path, { api_keys = true }, true))
    TestRunner:assertEqual(read(TMP .. "/plugin/apikeys.lua"), "return { gemini = \"mine\", mistral = \"m\" }\n")
    TestRunner:assertEqual(features().api_keys.gemini, "from the file")
end)

-- ── When something goes wrong ────────────────────────────────────────────────

TestRunner:test("a restore that fails halfway puts every file back as it was", function()
    for _idx, case in ipairs({
        { name = "a part that cannot be read", damage = function(dir) write(dir .. "/notebooks.lua", "return { broken") end,
            says = "“Notebooks” cannot be read from this backup. The other items can be restored without it." },
        { name = "the chats", damage = function(dir) write(dir .. "/koassistant_chats.json", '{"a secret line') end,
            says = "“Chats” cannot be read from this backup. The other items can be restored without it." },
        { name = "a file that cannot be written", copy = "plugin/configuration.lua", says = "No space left on device" },
        { name = "a fault of ours", merge = true, fault = true, says = "An unexpected error occurred. See KOReader's crash.log for details." },
    }) do
        local manager, path = withBackup()
        if case.damage then
            local dir = unpacked(path)
            case.damage(dir)
            sh('tar -czf "%s" -C "%s" .', path, dir)
        end
        local copy, writeFile = manager._copyFile, PinnedManager.writeFile
        if case.copy then
            manager._copyFile = function(self, src, dest)
                if dest:find(case.copy, 1, true) then return false, case.says end
                return copy(self, src, dest)
            end
        elseif case.fault then
            PinnedManager.writeFile = function() error("a fault") end
        end
        local was = state()
        local result = restore(manager, path, ALL, case.merge)
        manager._copyFile, PinnedManager.writeFile = nil, writeFile
        TestRunner:assertEqual(result.success, false, case.name)
        TestRunner:assertEqual(result.error, case.says, case.name)
        TestRunner:assertEqual(result.rolled_back, true, case.name)
        sameState(was, state())
        TestRunner:assertEqual(byId(BookGroups.all()).g3.name, "Made after the backup", "and what is held in memory is read again")
        nothingLeft()
    end
end)

TestRunner:test("before anything is changed: a restore point of what the restore changes, or no restore", function()
    local manager, path = withBackup()
    local result = good(restore(manager, path, { books = true }, false, {}))
    local point = byId({})
    for _idx, held in ipairs(manager:listBackups()) do
        if held.is_restore_point then point = held end
    end
    TestRunner:assertEqual(point.path, result.restore_point)
    local dir = unpacked(point.path)
    TestRunner:assertTrue(read(dir .. "/settings/koassistant_book_groups.lua"):find("Made after the backup", 1, true))
    TestRunner:assertTrue(not exists(dir .. "/settings/koassistant_settings.lua") and not exists(dir .. "/configs/apikeys.lua"), "nothing else, no keys")
    -- and the way back is a restore of it
    good(restore(manager, point.path, { books = true }))
    TestRunner:assertTrue(groups().g3)
    -- with the keys in the restore, they are in its restore point (B475)
    dir = unpacked(good(restore(manager, path, ALL, false, {})).restore_point)
    TestRunner:assertTrue(exists(dir .. "/configs/apikeys.lua"))

    later()
    local was, copy = state(), manager._copyFile
    manager._copyFile = function(self, src, dest)
        if src == GROUPS then return false, "No space left on device" end
        return copy(self, src, dest)
    end
    result = restore(manager, path, ALL, false, {})
    manager._copyFile = nil
    TestRunner:assertEqual(result.success, false)
    TestRunner:assertEqual(result.error, "No restore point could be created, so nothing was changed. No space left on device")
    sameState(was, state())
    -- restore points go after a week, backups stay; the name says when, whatever time the file has
    local day = os.date("%Y%m%d", os.time() - 8 * 86400)
    for _idx, held in ipairs(manager:listBackups()) do
        os.rename(held.path, BACKUPS .. "/" .. (held.name:gsub("_%d%d%d%d%d%d%d%d_", "_" .. day .. "_")))
    end
    manager:cleanupOldRestorePoints()
    local left = manager:listBackups()
    TestRunner:assertEqual(#left .. left[1].name:sub(1, 27), "1koassistant_backup_" .. day)
    TestRunner:assertEqual(os.date("%Y%m%d", left[1].time), day)
end)

TestRunner:test("a restore point restored: it is as it was, and what there was none of is gone again", function()
    local manager = fresh()
    write(TMP .. "/plugin/custom_actions.lua", "return {}\n")
    local path = backup(manager)
    -- another device: a setting and a file of its own, nothing else
    sh('rm -rf "%s/settings" "%s/plugin"', TMP, TMP)
    settings({ a_switch = "here first" })
    write(TMP .. "/plugin/configuration.lua", "-- here first\n")
    BookGroups.reload()
    local was = state()
    was["settings/koassistant_settings.lua"] = nil  -- (written anew: its keys in any order)
    for _idx, merge in ipairs({ false, true }) do
        local result = good(restore(manager, path, ALL, merge, {}))
        TestRunner:assertTrue(groups().g1 and tableIn(CHATS).chats.c1 and exists(PINS) and exists(TMP .. "/plugin/apikeys.lua")
            and exists(TMP .. "/plugin/domains/academic.md") and features().api_keys, "it all came")
        result = good(restore(manager, result.restore_point))
        TestRunner:assertEqual(#result.notes, 0, "nothing is said of files there were none of")
        local now = state()
        now["settings/koassistant_settings.lua"] = nil
        TestRunner:assertEqual(next(tableIn(CHATS).chats or {}), nil, "no chat")
        now["settings/koassistant_general_chats.lua"] = nil
        sameState(was, now)
        TestRunner:assertEqual(features().a_switch .. tostring(features().api_keys) .. tostring(tableIn(SETTINGS).provider), "here firstnilnil")
        TestRunner:assertEqual(#BookGroups.all(), 0)
    end
end)

TestRunner:test("a backup says so when there were no groups, pins or chats: Replace takes them away, not the reader's own file", function()
    local manager = fresh()
    local path = backup(manager)
    -- the device with none of them, some time before
    for _idx, file in ipairs({ GROUPS, PINS, CHATS, TMP .. "/plugin/apikeys.lua" }) do os.remove(file) end
    BookGroups.reload()
    local bare = backup(manager)
    local function some()
        good(restore(manager, path))
        FolderSettings.writeFile(FOLDERS, { folders = { ["/b/Papers"] = { a_key = "here" } } })
        FolderSettings.reload()
        TestRunner:assertTrue(groups().g1 and exists(PINS) and tableIn(CHATS).chats.c1)
    end
    some()
    good(restore(manager, bare, ALL, true))
    TestRunner:assertTrue(groups().g1 and exists(PINS) and tableIn(CHATS).chats.c1 and exists(FOLDERS), "Merge takes nothing away")
    good(restore(manager, bare, { settings = true }))
    TestRunner:assertTrue(groups().g1 and exists(PINS) and tableIn(CHATS).chats.c1 and exists(FOLDERS), "nor does what was not picked")
    local result = good(restore(manager, bare))
    TestRunner:assertTrue(not exists(GROUPS) and not exists(PINS) and not exists(FOLDERS))
    TestRunner:assertEqual(next(tableIn(CHATS).chats or {}), nil)
    TestRunner:assertTrue(exists(TMP .. "/plugin/apikeys.lua"))
    TestRunner:assertEqual(result.notes[1], "The backup does not contain apikeys.lua. The existing file was kept.")
    -- on another device: that there were no folders with settings there says nothing about the ones here
    some()
    otherDevice()
    good(restore(manager, bare))
    TestRunner:assertTrue(not exists(GROUPS) and FolderSettings.readFile(FOLDERS).folders["/b/Papers"])
end)

TestRunner:test("a part of a backup says what the numbers in it stand for: nothing takes another thing of that number", function()
    local manager = fresh()
    local function domains(...)
        local list = {}
        for i, name in ipairs({ ... }) do list[i] = { id = "custom_" .. i, name = name, context = "about " .. name } end
        return list
    end
    settings({ custom_domains = domains("History", "Law") })
    write(GROUPS, "return " .. dump({ book_groups = { version = 1, next_id = 4, groups = {
        { id = "g1", name = "First", books = {}, settings = { koassistant_book_domain = "custom_1" } },
        { id = "g2", name = "Second", books = {}, settings = { koassistant_book_domain = "custom_2" } } } } }))
    BookGroups.reload()
    local path = backup(manager, { books = true })
    TestRunner:assertTrue(not exists(unpacked(backup(manager, { api_keys = true })) .. "/names.json"), "the keys name nothing")
    otherDevice()
    settings({ custom_domains = domains("Botany", "Sea", "History") })
    os.remove(GROUPS)
    BookGroups.reload()
    good(restore(manager, path))
    TestRunner:assertEqual(groups().g1.settings.koassistant_book_domain, "custom_3", "History has another number here")
    local law = groups().g2.settings.koassistant_book_domain
    TestRunner:assertTrue(law ~= "custom_2" and not byId(features().custom_domains)[law], "there is no Law here, and Sea is not it: " .. tostring(law))
end)

TestRunner:test("one at a time; an archive that is none is said to be one", function()
    local manager, path = withBackup()
    TestRunner:assertTrue(manager:_acquireLock())
    TestRunner:assertEqual(restore(manager, path).error, "Another backup or restore is in progress.")
    TestRunner:assertEqual(manager:createBackup({ kinds = ALL }).success, false)
    manager:_releaseLock()
    local was = state()
    write(BACKUPS .. "/koassistant_backup_broken.koa", "no archive")
    TestRunner:assertEqual(manager:validateBackup(BACKUPS .. "/koassistant_backup_broken.koa").valid, false)
    TestRunner:assertEqual(restore(manager, BACKUPS .. "/koassistant_backup_broken.koa").error, "This backup cannot be read. The file may be damaged.")
    sameState(was, state())
end)

TestRunner:test("the slow part can run elsewhere, and a reader can stop it: nothing is changed then", function()
    local manager, path = withBackup()
    local was, ran = state(), 0
    local function stopped() ran = ran + 1 end
    TestRunner:assertEqual(manager:createBackup({ kinds = ALL, wait = stopped }).cancelled, true)
    local result = restore(manager, path, ALL, false, { wait = function(task) task(); ran = ran + 1 end })
    TestRunner:assertEqual(result.cancelled, true)
    TestRunner:assertEqual(ran, 2)
    sameState(was, state())
    nothingLeft()
    good(restore(manager, path, ALL, false, { wait = function(task) return task() end }))
end)

-- ── Backups of older versions ────────────────────────────────────────────────

TestRunner:test("the folders chats were kept in before v0.10 are put where the plugin's own step looks for them", function()
    local manager = fresh()
    local path = archive("v1", { ["manifest.json"] = oldManifest('"chats":true'), ["chats/abc123/chat_1.lua"] = "return { id = \"chat_1\", messages = {} }\n" })
    TestRunner:assertEqual(good(restore(manager, path, { chats = true })).v1_chats_restored, true)
    TestRunner:assertTrue(exists(BackupManager.CHAT_DIR .. "/abc123/chat_1.lua"))
    TestRunner:assertEqual(good(restore(manager, backup(manager))).v1_chats_restored, false, "not for one of today's")
end)

TestRunner:test("one from before v0.27: the parts it could be made of, its general pins with the settings", function()
    local manager = fresh()
    local kinds = manager:kindsIn({ contents = { settings = true, config_files = false, chats = true, api_keys = false } })
    TestRunner:assertTrue(kinds.settings and kinds.actions and kinds.content and kinds.books and kinds.chats)
    TestRunner:assertTrue(not kinds.api_keys and not kinds.results and not kinds.notebooks)
    kinds = manager:kindsIn({ contents = { api_keys = true, domains = true, behaviors = true } })
    TestRunner:assertTrue(kinds.api_keys and kinds.content and not kinds.settings)

    later()
    local path = archive("v023", { ["manifest.json"] = oldManifest('"settings":true,"book_settings":true'),
        ["settings/koassistant_settings.lua"] = "return " .. dump({ features = { a_switch = "old", highlight_dictionary_context = 1 } }),
        ["settings/koassistant_pinned_multi_book.lua"] = "return " .. dump({ pinned = {} }),
        ["settings/koassistant_book_settings.json"] = "{}" })
    PinnedManager.writeFile(TMP .. "/made_v023/settings/koassistant_pinned_multi_book.lua", { { id = "p", action_text = "Compare", result = "r", timestamp = 1 } })
    sh('tar -czf "%s" -C "%s/made_v023" .', path, TMP)
    good(restore(manager, path, { settings = true }))
    TestRunner:assertEqual(features().a_switch, "old")
    TestRunner:assertEqual(#features().custom_domains, 2, "what was not picked stays")
    TestRunner:assertEqual(PinnedManager.readFile(TMP .. "/settings/koassistant_pinned_library.lua")[1].action_text, "Compare",
        "the library's pins under their old name")
end)

TestRunner:test("its settings are brought up to this version first, since this device's own steps are done", function()
    local function ids(panel)
        local out = {}
        for _idx, tile in ipairs(panel and panel.tiles or {}) do out[#out + 1] = PanelStore.idOf(tile) end
        return " " .. table.concat(out, " ") .. " "
    end
    local manager = fresh()
    -- Reasoning taken off Quick Settings and Web Search first, in the lists panels had before (B501); an own action in the
    -- small dictionary window, and a built-in moved out of it (B687); the shipped values an old Save kept (B571)
    settings({ qs_show_extended_thinking = false }, { qs_items_order = { "web_search", "extended_thinking", "provider", "model" },
        custom_actions = { { text = "Word", prompt = "a", context = "highlight", id = "ui_7", compact_view = true } },
        builtin_action_overrides = { ["highlight:quick_define"] = { compact_view = false }, ["book:recap"] = { temperature = 1.1 },
            ["highlight:translate"] = { behavior_variant = "translator_direct", reasoning_config = "off", temperature = 0.3 },
            ["book:an_action_that_is_gone"] = { temperature = 1 } } })
    local path = backup(manager)
    settings({ _panels_migrated = true, _dictionary_action_migrated = true, _builtin_edits_tidied = true,
        panels = { { id = "quick_settings", tiles = { "domain" } }, { id = "quick_actions", tiles = { "general_chat" }, left = true } } })
    local result = good(restore(manager, path, ALL, true))
    local panels = byId(features().panels)
    local tiles = ids(panels.quick_settings)
    TestRunner:assertTrue(tiles:find("^ web_search ") and tiles:find(" provider model ", 1, true) and tiles:find(" domain ", 1, true)
        and not tiles:find(" extended_thinking ", 1, true), "the panel the backup arranged: " .. tiles)
    TestRunner:assertEqual(ids(panels.quick_actions) .. tostring(panels.quick_actions.left), " general_chat true", "the one it left as shipped")
    TestRunner:assertEqual(features()._panels_migrated, true)
    local held = tableIn(SETTINGS)
    TestRunner:assertTrue(held.custom_actions[1].dictionary_action == true)
    TestRunner:assertEqual(held.builtin_action_overrides["highlight:quick_define"].dictionary_action, false)
    TestRunner:assertEqual(held.builtin_action_overrides["highlight:translate"], nil, "Translate is as it ships")
    TestRunner:assertEqual(held.builtin_action_overrides["book:recap"].temperature, 1.1)
    TestRunner:assertEqual(result.notes[1], "Changes to an action that no longer exists were skipped: book:an_action_that_is_gone")
end)

TestRunner:test("own actions from before they kept their ids: each has its place's, given before an invalid one is left out (B576)", function()
    local out, told = BackupManager:_validateCustomActions({ { text = "First", prompt = "a" }, { text = "No prompt" }, { text = "Third", prompt = "c" } })
    TestRunner:assertEqual(#out .. out[1].id .. out[2].text .. out[2].id .. #told, "2ui_1Thirdui_31", "in a list with no gap")
    out = BackupManager:_validateCustomActions({ { text = "Kept", prompt = "a", id = "ui_2" }, { text = "Newer", prompt = "b", id = "ui_1766400000_123456" } })
    TestRunner:assertEqual(out[1].id .. out[2].id, "ui_2ui_1766400000_123456")
    TestRunner:assertTrue(ActionService.usableId("ui_2"))
    TestRunner:assertEqual((BackupManager:_validateCustomActions(nil)), nil, "none stays none")
end)

putBack()
TestRunner:summary()
return TestRunner.failed == 0
