-- Backup/restore round-trip harness (Track 33, Phase 4).
-- Runs the REAL BackupManager against a REAL temp filesystem (real lfs + the
-- backup code's own cp/tar via os.execute) so we can verify backup/restore work
-- end-to-end without manually exercising the on-device UI. Hermetic: everything
-- lives under a temp dir that's wiped before and after.
--
-- Run: lua tests/run_tests.lua --unit   (or: lua tests/unit/test_backup_roundtrip.lua)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        plugin_dir .. "/koassistant/api/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
    return plugin_dir, tests_dir
end

setupPaths()
require("mock_koreader")

-- The backup manager does real filesystem work via real lfs + os.execute(cp/tar).
-- Wire the real luafilesystem in under KOReader's module name, and stub the one
-- module it requires at load that the mock lacks (docsettings — unused on the
-- no-chats path, just needs to be requireable).
-- Save anything we override in package.loaded so we can restore it at the end
-- (otherwise we'd pollute later suite files — the lesson from test_storage_modes).
local _saved = {
    lfs = package.loaded["libs/libkoreader-lfs"],
    docsettings = package.loaded["docsettings"],
    luasettings = package.loaded["luasettings"],
}
-- Track 37: the per-book settings export walks the index rebuilder's
-- candidates, which reads G_reader_settings (the suite harness may or may
-- not have installed one; standalone runs have none)
local _saved_grs = rawget(_G, "G_reader_settings")
_G.G_reader_settings = _saved_grs or {
    readSetting = function(_, _key, default) return default end,
    saveSetting = function() end,
    flush = function() end,
}
local function restoreMocks()
    _G.G_reader_settings = _saved_grs
    package.loaded["libs/libkoreader-lfs"] = _saved.lfs
    package.loaded["docsettings"] = _saved.docsettings
    package.loaded["luasettings"] = _saved.luasettings
    package.loaded["koassistant.storage.backup_manager"] = nil  -- we mutated its path fields
end

local has_lfs, real_lfs = pcall(require, "lfs")
package.loaded["libs/libkoreader-lfs"] = real_lfs
package.loaded["docsettings"] = package.loaded["docsettings"] or {}

-- Compact file-backed LuaSettings stub: reads a `return {...}` Lua file and
-- serializes back on flush. Enough fidelity for the settings round-trip and the
-- strip-api-keys / restore-merge paths.
local function serialize(v, indent)
    indent = indent or ""
    local t = type(v)
    if t == "string" then return string.format("%q", v) end
    if t == "number" or t == "boolean" then return tostring(v) end
    if t == "table" then
        local parts = { "{\n" }
        for k, val in pairs(v) do
            local key = type(k) == "string" and string.format("[%q]", k) or "[" .. tostring(k) .. "]"
            parts[#parts + 1] = indent .. "  " .. key .. " = " .. serialize(val, indent .. "  ") .. ",\n"
        end
        parts[#parts + 1] = indent .. "}"
        return table.concat(parts)
    end
    return "nil"
end
local LuaSettingsStub = {}
function LuaSettingsStub:open(path)
    local data = {}
    local f = io.open(path, "r")
    if f then
        local content = f:read("*a"); f:close()
        local chunk = load(content)
        if chunk then
            local ok, t = pcall(chunk)
            if ok and type(t) == "table" then data = t end
        end
    end
    return {
        data = data,
        readSetting = function(s, key, default)
            local val = s.data[key]; if val == nil then return default end; return val
        end,
        saveSetting = function(s, key, value) s.data[key] = value end,
        delSetting = function(s, key) s.data[key] = nil end,
        has = function(s, key) return s.data[key] ~= nil end,
        flush = function(s)
            local out = io.open(path, "w")
            if out then out:write("return " .. serialize(s.data) .. "\n"); out:close() end
        end,
    }
end
package.loaded["luasettings"] = LuaSettingsStub

local TestRunner = { passed = 0, failed = 0 }
function TestRunner:suite(name) print(string.format("\n  [%s]", name)) end
function TestRunner:test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        self.passed = self.passed + 1
        print(string.format("    \226\156\147 %s", name))
    else
        self.failed = self.failed + 1
        print(string.format("    \226\156\151 %s", name))
        print(string.format("      Error: %s", tostring(err)))
    end
end
function TestRunner:assertTrue(v, msg) if not v then error(msg or "expected true", 2) end end
function TestRunner:summary()
    print("\n" .. string.rep("-", 50))
    if self.failed == 0 then print(string.format("  All %d tests passed!", self.passed))
    else print(string.format("  %d/%d tests passed, %d failed", self.passed, self.passed + self.failed, self.failed)) end
    return self.failed == 0
end

print("\n" .. string.rep("=", 50))
print("  Unit Tests: Backup/Restore Round-Trip (Track 33)")
print(string.rep("=", 50))

-- ── temp-FS helpers (real filesystem) ────────────────────────────────────────
-- A folder per run: several sessions run this suite at the same time, and with one
-- fixed folder a run wiped the backups another run was restoring from (B938).
local TMP = "/tmp/koa_backup_roundtrip_test_" .. tostring(os.time()) .. "_" .. tostring(math.random(100000))
local function sh(cmd) return os.execute(cmd) end
local function wipeTmp() sh(string.format('rm -rf "%s"', TMP)) end
local function mkdirs(path) sh(string.format('mkdir -p "%s"', path)) end
local function writeFile(path, content)
    mkdirs(path:match("(.+)/[^/]+$"))
    local f = assert(io.open(path, "w")); f:write(content); f:close()
end
local function readFile(path)
    local f = io.open(path, "r"); if not f then return nil end
    local c = f:read("*a"); f:close(); return c
end
local function exists(path) return real_lfs.attributes(path, "mode") ~= nil end

if not has_lfs then
    print("  SKIP: real luafilesystem not available in this Lua")
    restoreMocks()
    return true
end

local BackupManager = require("koassistant.storage.backup_manager")

-- Point every storage root at the temp dir BEFORE :new() (new() ensures dirs).
local function freshManager()
    BackupManager.BACKUP_DIR = TMP .. "/data/koassistant_backups"
    BackupManager.SETTINGS_DIR = TMP .. "/settings"
    BackupManager.PLUGIN_DIR = TMP .. "/plugin"
    BackupManager.CHAT_DIR = TMP .. "/data/koassistant_chats"
    BackupManager.LOCK_FILE = TMP .. "/data/koassistant_backups/.backup_lock"
    mkdirs(BackupManager.SETTINGS_DIR)
    mkdirs(BackupManager.PLUGIN_DIR)
    mkdirs(BackupManager.BACKUP_DIR)  -- lfs.mkdir in :new() is non-recursive
    return BackupManager:new()
end

-- Seed a realistic plugin state under the temp dir.
local SETTINGS_BODY = 'return {\n  ["features"] = { ["api_keys"] = { ["anthropic"] = "sk-secret" }, ["openai_codex_oauth"] = { ["access_token"] = "oauth-access", ["refresh_token"] = "oauth-refresh", ["chatgpt_account_id"] = "acct-test" } },\n  ["provider"] = "anthropic",\n}\n'
local CONFIG_BODY = '-- user config\nreturn { provider = "openai" }\n'
local DOMAIN_BODY = '# Academic\nA custom domain.\n'
local BEHAVIOR_BODY = '# Terse\nBe brief.\n'
local PINNED_BODY = 'return {\n  ["pinned"] = { { ["title"] = "p1" } },\n}\n'
local GROUPS_BODY = 'return {\n  ["groups"] = { { ["name"] = "g1", ["books"] = {} } },\n}\n'
local function seed()
    writeFile(TMP .. "/settings/koassistant_settings.lua", SETTINGS_BODY)
    -- settings-dir stores copied as-is (registry backupSettingsFiles)
    writeFile(TMP .. "/settings/koassistant_pinned_general.lua", PINNED_BODY)
    writeFile(TMP .. "/settings/koassistant_book_groups.lua", GROUPS_BODY)
    writeFile(TMP .. "/plugin/configuration.lua", CONFIG_BODY)
    writeFile(TMP .. "/plugin/domains/academic.md", DOMAIN_BODY)
    writeFile(TMP .. "/plugin/behaviors/terse.md", BEHAVIOR_BODY)
end

local BACKUP_OPTS = {
    include_settings = true,
    include_api_keys = true,   -- raw copy path (no LuaSettings needed)
    include_configs = true,
    include_content = true,
    include_chats = false,
}

--------------------------------------------------------------------------------
TestRunner:suite("createBackup produces a valid, complete archive")

wipeTmp()
seed()
local bm = freshManager()
local result = bm:createBackup(BACKUP_OPTS)

TestRunner:test("createBackup succeeds and writes a .koa archive", function()
    TestRunner:assertTrue(result and result.success, "createBackup failed: " .. tostring(result and result.error))
    TestRunner:assertTrue(result.backup_path and exists(result.backup_path),
        "archive file should exist at " .. tostring(result.backup_path))
    TestRunner:assertTrue(result.backup_name:match("%.koa$") ~= nil, "archive should be a .koa file")
end)

TestRunner:test("archive contains settings, configs, and content with original bytes", function()
    local check = TMP .. "/check"
    mkdirs(check)
    TestRunner:assertTrue(sh(string.format('tar -xzf "%s" -C "%s"', result.backup_path, check)),
        "archive should extract")
    TestRunner:assertTrue(readFile(check .. "/settings/koassistant_settings.lua") == SETTINGS_BODY,
        "settings file should round-trip byte-for-byte (incl. api keys)")
    TestRunner:assertTrue(readFile(check .. "/configs/configuration.lua") == CONFIG_BODY,
        "configuration.lua should be in the archive")
    TestRunner:assertTrue(readFile(check .. "/domains/academic.md") == DOMAIN_BODY,
        "custom domain should be in the archive")
    TestRunner:assertTrue(readFile(check .. "/behaviors/terse.md") == BEHAVIOR_BODY,
        "custom behavior should be in the archive")
    TestRunner:assertTrue(exists(check .. "/manifest.json"), "archive should include a manifest")
end)

TestRunner:test("validateBackup accepts the archive and reads its manifest", function()
    local v = bm:validateBackup(result.backup_path)
    TestRunner:assertTrue(v and v.valid, "validateBackup should accept our archive: "
        .. tostring(v and table.concat(v.errors or {}, ", ")))
    TestRunner:assertTrue(v.manifest ~= nil, "manifest should parse")
end)

TestRunner:test("listBackups sees the new backup", function()
    local backups = bm:listBackups()
    local found = false
    for _, b in ipairs(backups or {}) do
        if b.path == result.backup_path or b.name == result.backup_name then found = true end
    end
    TestRunner:assertTrue(found, "listBackups should include the created backup")
end)

TestRunner:test("the domain/behavior counts skip macOS '._' companions (#112)", function()
    writeFile(TMP .. "/plugin/domains/._academic.md", "\0\5\22\7binary")
    writeFile(TMP .. "/plugin/behaviors/._terse.md", "\0\5\22\7binary")
    local r = bm:createBackup(BACKUP_OPTS)
    os.remove(TMP .. "/plugin/domains/._academic.md")
    os.remove(TMP .. "/plugin/behaviors/._terse.md")
    TestRunner:assertTrue(r and r.success, "backup should succeed")
    TestRunner:assertTrue(r.counts.domains == 1 and r.counts.behaviors == 1,
        "counts should be 1 and 1, got " .. tostring(r.counts.domains) .. " and " .. tostring(r.counts.behaviors))
end)

TestRunner:test("the content copy leaves macOS '._' companions out (B474)", function()
    -- tar on macOS folds a "._name" entry back into its file's metadata, so the archive
    -- cannot show whether one was copied: the filter createBackup hands the directory
    -- copy is what gets checked
    local filters = {}
    local copy = bm._copyDirectory
    bm._copyDirectory = function(self, src, dest, filter)
        filters[#filters + 1] = filter
        return copy(self, src, dest, filter)
    end
    local r = bm:createBackup(BACKUP_OPTS)
    bm._copyDirectory = nil  -- back to the class method
    TestRunner:assertTrue(r and r.success, "backup should succeed")
    TestRunner:assertTrue(#filters >= 1, "the content folders are copied through a filter")
    for _idx, filter in ipairs(filters) do
        TestRunner:assertTrue(filter("academic.md"), ".md is content")
        TestRunner:assertTrue(filter("notes.txt"), ".txt is content")
        TestRunner:assertTrue(not filter("._academic.md"), "a macOS companion is not")
        TestRunner:assertTrue(not filter(".hidden.txt"), "no dotfile is")
        TestRunner:assertTrue(not filter("cover.png"), "only .md and .txt")
    end
end)

TestRunner:test("ordinary backup excludes API keys and subscription OAuth tokens", function()
    local sanitized = bm:createBackup({
        include_settings = true,
        include_api_keys = false,
        include_configs = false,
        include_content = false,
        include_chats = false,
    })
    TestRunner:assertTrue(sanitized and sanitized.success, "sanitized backup should succeed")
    local check = TMP .. "/check_sanitized"
    mkdirs(check)
    TestRunner:assertTrue(sh(string.format('tar -xzf "%s" -C "%s"', sanitized.backup_path, check)),
        "sanitized archive should extract")
    local settings = LuaSettingsStub:open(check .. "/settings/koassistant_settings.lua")
    local features = settings:readSetting("features") or {}
    TestRunner:assertTrue(features.api_keys == nil, "API keys excluded")
    TestRunner:assertTrue(features.openai_codex_oauth == nil, "OAuth tokens excluded")
end)

wipeTmp()

--------------------------------------------------------------------------------
TestRunner:suite("backup -> wipe -> restore recovers the data")

wipeTmp()
seed()
local bm2 = freshManager()
local backup2 = bm2:createBackup(BACKUP_OPTS)

-- Simulate data loss: delete the live settings + plugin files, keep the backup.
sh(string.format('rm -f "%s" "%s" "%s"', TMP .. "/settings/koassistant_settings.lua",
    TMP .. "/settings/koassistant_pinned_general.lua", TMP .. "/settings/koassistant_book_groups.lua"))
sh(string.format('rm -rf "%s" "%s" "%s"',
    TMP .. "/plugin/configuration.lua", TMP .. "/plugin/domains", TMP .. "/plugin/behaviors"))

local pre_restore_gone = not exists(TMP .. "/settings/koassistant_settings.lua")
    and not exists(TMP .. "/plugin/configuration.lua")
    and not exists(TMP .. "/plugin/domains/academic.md")

local restore = bm2:restoreBackup(backup2.backup_path, {
    restore_settings = true,
    restore_configs = true,
    restore_content = true,
    restore_api_keys = true,
    merge_mode = false,         -- replace
    skip_restore_point = true,  -- keep the test focused
})

TestRunner:test("the wipe actually removed the live files first", function()
    TestRunner:assertTrue(pre_restore_gone, "sanity: live files should be gone before restore")
end)

TestRunner:test("restoreBackup succeeds", function()
    TestRunner:assertTrue(restore and restore.success, "restore failed: " .. tostring(restore and restore.error))
end)

TestRunner:test("pinned store + groups come back byte-for-byte (registry-driven settings-dir list)", function()
    TestRunner:assertTrue(readFile(TMP .. "/settings/koassistant_pinned_general.lua") == PINNED_BODY, "pinned general restored")
    TestRunner:assertTrue(readFile(TMP .. "/settings/koassistant_book_groups.lua") == GROUPS_BODY, "groups restored (were never backed up before 2026-09-03)")
end)

TestRunner:test("configs + content come back byte-for-byte", function()
    TestRunner:assertTrue(readFile(TMP .. "/plugin/configuration.lua") == CONFIG_BODY,
        "configuration.lua should be restored")
    TestRunner:assertTrue(readFile(TMP .. "/plugin/domains/academic.md") == DOMAIN_BODY,
        "custom domain should be restored")
    TestRunner:assertTrue(readFile(TMP .. "/plugin/behaviors/terse.md") == BEHAVIOR_BODY,
        "custom behavior should be restored")
end)

TestRunner:test("settings (incl. API keys) come back semantically", function()
    TestRunner:assertTrue(exists(TMP .. "/settings/koassistant_settings.lua"),
        "settings file should be recreated")
    local s = LuaSettingsStub:open(TMP .. "/settings/koassistant_settings.lua")
    TestRunner:assertTrue(s:readSetting("provider") == "anthropic", "top-level provider should restore")
    local features = s:readSetting("features") or {}
    TestRunner:assertTrue(features.api_keys and features.api_keys.anthropic == "sk-secret",
        "API key should restore (include_api_keys was on)")
    TestRunner:assertTrue(features.openai_codex_oauth
        and features.openai_codex_oauth.refresh_token == "oauth-refresh",
        "subscription OAuth tokens should restore only with credentials")
end)

--------------------------------------------------------------------------------
TestRunner:suite("a v1-era backup (chats as hash folders) restores AND is flagged for import")

-- The importer lives in main.lua (AskGPT:migrateChatsToDocSettings) and runs
-- off the returned flag; without the flag the restored folders sit unread
-- forever (the pre-Track-37 gap, fixed 2026-09-03).
wipeTmp()
seed()
local bm3 = freshManager()
local v1_src = TMP .. "/v1_archive"
mkdirs(v1_src .. "/chats/abc123")
writeFile(v1_src .. "/chats/abc123/chat_1.lua", 'return { id = "chat_1", messages = {} }\n')
writeFile(v1_src .. "/manifest.json",
    '{"version":"' .. BackupManager.BACKUP_VERSION .. '","plugin_version":"0.9.0","timestamp":1,'
    .. '"created_date":"2026-01-01","contents":{"chats":true},"counts":{},"settings_schema_version":"2","notes":""}')
local v1_archive = BackupManager.BACKUP_DIR .. "/koassistant_backup_v1.koa"
sh(string.format('cd "%s" && tar -czf "%s" .', v1_src, v1_archive))
local restore_v1 = bm3:restoreBackup(v1_archive, {
    restore_chats = true,
    merge_mode = false,
    skip_restore_point = true,
})

TestRunner:test("restoreBackup succeeds on the v1 archive", function()
    TestRunner:assertTrue(restore_v1 and restore_v1.success, "restore failed: " .. tostring(restore_v1 and restore_v1.error))
end)

TestRunner:test("the hash folders land in CHAT_DIR", function()
    TestRunner:assertTrue(exists(BackupManager.CHAT_DIR .. "/abc123/chat_1.lua"), "v1 chat file should be restored")
end)

TestRunner:test("the result carries v1_chats_restored so the caller runs the importer", function()
    TestRunner:assertTrue(restore_v1.v1_chats_restored == true, "v1_chats_restored flag missing")
end)

TestRunner:test("a JSON (v2+) restore does not carry the flag", function()
    TestRunner:assertTrue(restore.v1_chats_restored == false, "flag must be false on a JSON-era restore")
end)

TestRunner:test("main.lua runs the importer off the flag (structural)", function()
    local here = debug.getinfo(1, "S").source:match("@?(.*)")
    local root = here:gsub("/?tests/unit/[^/]+$", "")
    if root == "" then root = "." end
    local main_path = root .. "/main.lua"
    local f = assert(io.open(main_path, "r"))
    local src = f:read("*all"); f:close()
    TestRunner:assertTrue(src:find("result%.v1_chats_restored", 1) ~= nil
        and src:find("self:migrateChatsToDocSettings%(%)", 1) ~= nil, "restore callback must call the importer")
end)

--------------------------------------------------------------------------------
TestRunner:suite("a restore inside a restore can run (rollback lock, audit HIGH)")

-- restoreBackup's own rollback calls restoreBackup again while the outer call
-- still holds the lock. The lock is seconds old and LOCK_TIMEOUT is 5 minutes,
-- so an unconditional acquire could never succeed and every failed restore ended
-- in "Restore failed AND rollback failed". The inner call passes skip_lock.
wipeTmp()
seed()
local bm_lock = freshManager()
local lock_backup = bm_lock:createBackup(BACKUP_OPTS)
local RESTORE_OPTS = {
    restore_settings = true,
    restore_api_keys = true,
    restore_configs = true,
    restore_content = true,
    merge_mode = false,
    skip_restore_point = true,
}

-- Stand in for the outer restore: hold the lock, then restore the way the
-- rollback does.
TestRunner:assertTrue(bm_lock:_acquireLock(), "test setup: lock should be free")
local held = {}
for k, v in pairs(RESTORE_OPTS) do held[k] = v end
held.skip_lock = true
local inner = bm_lock:restoreBackup(lock_backup.backup_path, held)
local lock_still_held = exists(BackupManager.LOCK_FILE)
bm_lock:_releaseLock()

TestRunner:test("a skip_lock restore runs while the caller holds the lock", function()
    TestRunner:assertTrue(inner and inner.success,
        "inner restore failed: " .. tostring(inner and inner.error))
end)

TestRunner:test("the inner restore does not release a lock it never took", function()
    TestRunner:assertTrue(lock_still_held,
        "the outer caller's lock must survive the inner restore")
end)

TestRunner:test("without skip_lock a held lock still blocks a second restore", function()
    TestRunner:assertTrue(bm_lock:_acquireLock(), "test setup: lock should be free again")
    local blocked = bm_lock:restoreBackup(lock_backup.backup_path, RESTORE_OPTS)
    bm_lock:_releaseLock()
    TestRunner:assertTrue(blocked and not blocked.success, "a concurrent restore must be refused")
end)

wipeTmp()

--------------------------------------------------------------------------------
TestRunner:suite("a restore that fails halfway is rolled back (audit HIGH)")

-- The lock fix only matters because of what it unblocks: the rollback itself.
-- Nothing inside the restore pcall raises on its own (the JSON decodes are
-- pcall-ed, LuaSettings swallows a corrupt file, the copies return false), so a
-- device cannot reach this path by hand -- inject the failure instead, at a step
-- that runs AFTER settings and configs were already written, and check the
-- pre-restore state comes back.
wipeTmp()
seed()
local bm_rb = freshManager()

-- The archive we are about to fail to restore: different values throughout, and
-- a chats JSON so the chat step (the last one) actually runs.
local rb_src = TMP .. "/rollback_src"
local ARCHIVE_CONFIG_BODY = '-- from the archive\nreturn { provider = "archived" }\n'
writeFile(rb_src .. "/settings/koassistant_settings.lua",
    'return {\n  ["features"] = {},\n  ["provider"] = "from_the_archive",\n}\n')
writeFile(rb_src .. "/configs/configuration.lua", ARCHIVE_CONFIG_BODY)
writeFile(rb_src .. "/koassistant_chats.json", '{"version":2,"chats":{}}\n')
writeFile(rb_src .. "/manifest.json",
    '{"version":"' .. BackupManager.BACKUP_VERSION .. '","plugin_version":"0.23.0","timestamp":1,'
    .. '"created_date":"2026-01-01","contents":{"settings":true,"api_keys":true,"config_files":true,'
    .. '"chats":true},"counts":{},"settings_schema_version":"2","notes":""}')
local rb_archive = BackupManager.BACKUP_DIR .. "/koassistant_backup_rollback.koa"
sh(string.format('tar -czf "%s" -C "%s" .', rb_archive, rb_src))

-- Fail once, on the last restore step, so settings and configs are already
-- overwritten when it happens. Once only, so the rollback's own run is clean.
local orig_restore_chats = BackupManager.restoreChatsFromJSON
local injected = false
BackupManager.restoreChatsFromJSON = function(selfx, path, merge)
    if not injected then
        injected = true
        error("injected failure after settings were written")
    end
    return orig_restore_chats(selfx, path, merge)
end
local rb_result = bm_rb:restoreBackup(rb_archive, {
    restore_settings = true,
    restore_api_keys = true,
    restore_configs = true,
    restore_content = true,
    restore_chats = true,
    merge_mode = false,
})
BackupManager.restoreChatsFromJSON = orig_restore_chats

TestRunner:test("the failure is reported as rolled back, not as a broken restore", function()
    TestRunner:assertTrue(injected, "test setup: the injected failure never fired")
    TestRunner:assertTrue(rb_result and not rb_result.success, "a failed restore must not report success")
    TestRunner:assertTrue(rb_result.rolled_back == true,
        "rollback did not run: " .. tostring(rb_result and rb_result.error))
end)

TestRunner:test("settings written by the failed restore are undone", function()
    local live = LuaSettingsStub:open(TMP .. "/settings/koassistant_settings.lua")
    TestRunner:assertTrue(live:readSetting("provider") == "anthropic",
        "provider should be back to the pre-restore value, got "
        .. tostring(live:readSetting("provider")))
end)

TestRunner:test("configs written by the failed restore are undone", function()
    TestRunner:assertTrue(readFile(TMP .. "/plugin/configuration.lua") == CONFIG_BODY,
        "configuration.lua should be the pre-restore file, not the archive's")
end)

TestRunner:test("the lock is released once the rollback is done", function()
    TestRunner:assertTrue(not exists(BackupManager.LOCK_FILE),
        "a rolled-back restore must leave no lock behind")
end)

wipeTmp()

--------------------------------------------------------------------------------
TestRunner:suite("relative storage roots (the on-device layout, issue #110)")

-- DataStorage:getDataDir() is the literal "." on every plain install (Kindle,
-- Kobo, PocketBook, plain Linux), so BACKUP_DIR and friends are RELATIVE to
-- KOReader's working directory. Every other suite here uses absolute /tmp paths,
-- which is exactly why the broken archive command shipped: `cd <source> && tar
-- -czf <relative archive>` resolved the archive inside the source directory and
-- tar could not create it. Re-run the backup with the device-shaped paths.
wipeTmp()
seed()
local prev_cwd = real_lfs.currentdir()
mkdirs(TMP .. "/data/koassistant_backups")
BackupManager.BACKUP_DIR = "./data/koassistant_backups"
BackupManager.SETTINGS_DIR = "./settings"
BackupManager.PLUGIN_DIR = "./plugin"
BackupManager.CHAT_DIR = "./data/koassistant_chats"
BackupManager.LOCK_FILE = "./data/koassistant_backups/.backup_lock"
real_lfs.chdir(TMP)
local bm_rel = BackupManager:new()
local rel_result = bm_rel:createBackup(BACKUP_OPTS)
local rel_archive_fails = bm_rel:_createArchive("./no_such_source_dir", "./data/koassistant_backups/never.koa")
real_lfs.chdir(prev_cwd)

TestRunner:test("createBackup writes a real archive when the roots are relative", function()
    TestRunner:assertTrue(rel_result and rel_result.success,
        "createBackup failed: " .. tostring(rel_result and rel_result.error))
    local abs = TMP .. "/data/koassistant_backups/" .. tostring(rel_result and rel_result.backup_name)
    TestRunner:assertTrue(exists(abs), "archive should exist at " .. abs)
    TestRunner:assertTrue((real_lfs.attributes(abs, "size") or 0) > 0, "archive should not be empty")
end)

TestRunner:test("the reported size is the real archive size, never 0 B", function()
    TestRunner:assertTrue((rel_result and rel_result.size or 0) > 0,
        "a 0 B success is the symptom users saw in issue #110")
end)

TestRunner:test("the relative archive holds the settings bytes", function()
    local check = TMP .. "/check_relative"
    mkdirs(check)
    sh(string.format('tar -xzf "%s" -C "%s"',
        TMP .. "/data/koassistant_backups/" .. rel_result.backup_name, check))
    TestRunner:assertTrue(readFile(check .. "/settings/koassistant_settings.lua") == SETTINGS_BODY,
        "settings should round-trip from a relative-root backup")
end)

TestRunner:test("a failing tar is reported as a failure (LuaJIT os.execute returns a number)", function()
    TestRunner:assertTrue(rel_archive_fails == false,
        "_createArchive must return false when tar cannot read the source directory")
end)

--------------------------------------------------------------------------------
TestRunner:suite("a Replace restore from a backup without keys keeps the keys you have (B471)")

wipeTmp()
seed()
local bm3 = freshManager()
local sanitized3 = bm3:createBackup({
    include_settings = true, include_api_keys = false,
    include_configs = false, include_content = false, include_chats = false,
})
-- the live settings hold the keys and the sign-in (seed), plus a key selection
do
    local live = LuaSettingsStub:open(TMP .. "/settings/koassistant_settings.lua")
    local f = live:readSetting("features") or {}
    f.api_key_selected = { anthropic = "fp-1" }
    live:saveSetting("features", f)
    live:flush()
end
local restore3 = bm3:restoreBackup(sanitized3.backup_path, {
    restore_settings = true, restore_configs = false, restore_content = false,
    restore_api_keys = false, merge_mode = false, skip_restore_point = true,
})

TestRunner:test("the restore without keys succeeds", function()
    TestRunner:assertTrue(restore3 and restore3.success, "restore failed: " .. tostring(restore3 and restore3.error))
end)

TestRunner:test("the keys, the sign-in and the key selection survive the Replace restore", function()
    local live = LuaSettingsStub:open(TMP .. "/settings/koassistant_settings.lua")
    local f = live:readSetting("features") or {}
    TestRunner:assertTrue(f.api_keys ~= nil and f.api_keys.anthropic == "sk-secret", "api key kept")
    TestRunner:assertTrue(f.openai_codex_oauth ~= nil and f.openai_codex_oauth.access_token == "oauth-access", "sign-in kept")
    TestRunner:assertTrue(f.api_key_selected ~= nil and f.api_key_selected.anthropic == "fp-1", "selection kept")
end)

--------------------------------------------------------------------------------
TestRunner:suite("a restore point is a full copy, API keys included (B475)")

wipeTmp()
seed()
local bm4 = freshManager()
-- The reader never chose to back keys up here. The restore point holds them anyway
-- (ruled: an undo has to bring back everything), and the restore confirmation says so.
local rp = bm4:createRestorePoint()

TestRunner:test("the restore point is written and named as one", function()
    TestRunner:assertTrue(rp and rp.success, "createRestorePoint failed: " .. tostring(rp and rp.error))
    TestRunner:assertTrue(rp.backup_name:match("^koassistant_restore_point_") ~= nil, "named as a restore point")
    TestRunner:assertTrue(exists(rp.backup_path), "the archive exists")
end)

TestRunner:test("it holds the API keys and the sign-in", function()
    local check = TMP .. "/check_restore_point"
    mkdirs(check)
    TestRunner:assertTrue(sh(string.format('tar -xzf "%s" -C "%s"', rp.backup_path, check)), "archive should extract")
    local body = readFile(check .. "/settings/koassistant_settings.lua") or ""
    TestRunner:assertTrue(body:find("sk-secret", 1, true) ~= nil, "the API key is in the restore point")
    TestRunner:assertTrue(body:find("oauth-access", 1, true) ~= nil, "the sign-in is in the restore point")
end)

TestRunner:test("the restore confirmation says it is a full copy with the keys (structural)", function()
    local here = debug.getinfo(1, "S").source:match("@?(.*)")
    local root = here:gsub("/?tests/unit/[^/]+$", "")
    if root == "" then root = "." end
    local f = assert(io.open(root .. "/main.lua", "r"))
    local src = f:read("*all"); f:close()
    TestRunner:assertTrue(src:find("A restore point will be created automatically. It is a full copy of what you have now, API keys and chats included", 1, true) ~= nil,
        "the confirmation names what a restore point holds")
end)

wipeTmp()
-- The sweep of 2026-11-06: a copy that fails is the restore failing (the
-- error reaches the rollback and the reader), never a silent partial restore
do
    local bm4 = freshManager()
    seed()
    local backup4 = bm4:createBackup(BACKUP_OPTS)
    local real_copy = bm4._copyFile
    bm4._copyFile = function(self, src, dest)
        if tostring(dest):find("/plugin/configuration.lua", 1, true) then
            return false, "No space left on device"
        end
        return real_copy(self, src, dest)
    end
    local failed = bm4:restoreBackup(backup4.backup_path, {
        restore_settings = true, restore_configs = true, restore_content = true,
        restore_api_keys = true, merge_mode = false, skip_restore_point = true,
    })
    bm4._copyFile = nil
    TestRunner:test("a copy that fails fails the restore, with the reason", function()
        TestRunner:assertTrue(failed and failed.success == false, "the restore reports failure")
        TestRunner:assertTrue(failed and tostring(failed.error):find("No space left", 1, true) ~= nil,
            "the reason is the copy's: " .. tostring(failed and failed.error))
    end)
end

-- Audit 2026-11-12: createBackup ignored the result of every copy and write,
-- so on a nearly full card a backup reported success with a file missing or
-- cut. A restore's restore point is made by the same function: a rollback
-- from a cut one said "rolled back" while what the reader had made since the
-- backup was gone. The first failed copy or short write fails the backup,
-- and a restore that cannot make its restore point stops before it starts.
wipeTmp()
do
    local bm5 = freshManager()
    seed()
    local real_copy = bm5._copyFile
    bm5._copyFile = function(self, src, dest)
        if tostring(src):find("koassistant_book_groups.lua", 1, true) then
            return false, "No space left on device"
        end
        return real_copy(self, src, dest)
    end
    local made = bm5:createBackup(BACKUP_OPTS)
    TestRunner:test("a copy that fails fails the backup, with the reason, and leaves no archive", function()
        TestRunner:assertTrue(made and made.success == false, "the backup reports failure")
        TestRunner:assertTrue(tostring(made.error):find("No space left", 1, true) ~= nil,
            "the reason is the copy's: " .. tostring(made.error))
        local left = false
        for entry in real_lfs.dir(TMP .. "/data/koassistant_backups") do
            if entry:match("%.koa$") then left = true end
        end
        TestRunner:assertTrue(not left, "no archive that lacks the groups")
    end)
    -- a restore whose restore point cannot be made whole never starts
    bm5._copyFile = nil
    local good = bm5:createBackup(BACKUP_OPTS)
    TestRunner:test("the backup succeeds again once copies work", function()
        TestRunner:assertTrue(good and good.success == true, tostring(good and good.error))
    end)
    writeFile(TMP .. "/settings/koassistant_book_groups.lua", 'return {\n  ["groups"] = { { ["name"] = "made after the backup", ["books"] = {} } },\n}\n')
    bm5._copyFile = function(self, src, dest)
        -- the restore point's copy of the groups fails (a full card)
        if tostring(src):find("/settings/koassistant_book_groups.lua", 1, true)
                and tostring(dest):find("/.temp_", 1, true) and not tostring(dest):find("/.temp_restore_", 1, true) then
            return false, "No space left on device"
        end
        return real_copy(self, src, dest)
    end
    local refused = bm5:restoreBackup(good.backup_path, {
        restore_settings = true, restore_configs = true, restore_content = true,
        restore_api_keys = true, merge_mode = false,
    })
    bm5._copyFile = nil
    TestRunner:test("a restore whose restore point cannot be made whole stops before it changes anything", function()
        TestRunner:assertTrue(refused and refused.success == false, "the restore is refused")
        TestRunner:assertTrue(tostring(refused.error):find("restore point", 1, true) ~= nil,
            "it says the restore point could not be made: " .. tostring(refused.error))
        TestRunner:assertTrue(readFile(TMP .. "/settings/koassistant_book_groups.lua"):find("made after the backup", 1, true) ~= nil,
            "the group made after the backup is still there")
    end)
end

-- Two archives within one second: the second never replaces the first (a
-- restore point made the second its backup was made was written over it)
do
    wipeTmp()
    local bm7 = freshManager()
    seed()
    local first = bm7:createBackup(BACKUP_OPTS)
    local second = bm7:createBackup(BACKUP_OPTS)
    TestRunner:test("a second backup in the same second takes its own name", function()
        TestRunner:assertTrue(first.success and second.success, "both are made")
        TestRunner:assertTrue(first.backup_path ~= second.backup_path, "under two names: " .. tostring(second.backup_name))
        TestRunner:assertTrue(exists(first.backup_path) and exists(second.backup_path), "and both exist")
    end)
    -- and a restore of a backup made this very second still finds it
    local same_second = bm7:restoreBackup(first.backup_path, {
        restore_settings = true, restore_configs = true, restore_content = true,
        restore_api_keys = true, merge_mode = false,
    })
    TestRunner:test("a restore started in the second its backup was made succeeds", function()
        TestRunner:assertTrue(same_second and same_second.success == true, tostring(same_second and same_second.error))
    end)
end

-- a write the card cuts short reports no error: the size on disk decides
do
    wipeTmp()
    local bm6 = freshManager()
    seed()
    local real_open = io.open
    io.open = function(path, mode) -- luacheck: ignore
        if mode == "w" and tostring(path):find("manifest.json", 1, true) then
            local f = real_open(path, mode)
            return setmetatable({}, { __index = function(_t, k)
                if k == "write" then return function(_self, data) return f:write(data:sub(1, 10)) end end
                if k == "close" then return function() return f:close() end end
            end })
        end
        return real_open(path, mode)
    end
    local cut = bm6:createBackup(BACKUP_OPTS)
    io.open = real_open -- luacheck: ignore
    TestRunner:test("a file written short fails the backup although no call reported an error", function()
        TestRunner:assertTrue(cut and cut.success == false, "the backup reports failure")
        TestRunner:assertTrue(tostring(cut.error):find("manifest", 1, true) ~= nil, "naming what was not written: " .. tostring(cut.error))
    end)
end

-- B660: a restore in Merge mode keeps what was made after the backup (the
-- backup's lists and files replaced the device's: the groups, custom domains,
-- behaviors, providers and general pins made since were gone), and no restore,
-- in either mode, lowers an id counter (a merged restore took the domain
-- counter from 5 to 4, so the next new domain got a dropped domain's id)
do
    wipeTmp()
    local bm8 = freshManager()
    seed()
    local PinnedManager = require("koassistant.artifacts.pinned_manager")
    local SETTINGS = TMP .. "/settings/koassistant_settings.lua"
    local GROUPS = TMP .. "/settings/koassistant_book_groups.lua"
    local PINS = TMP .. "/settings/koassistant_pinned_general.lua"
    local FolderSettings = require("koassistant.books.folder_settings")
    local FOLDERS = TMP .. "/settings/" .. FolderSettings.FILE
    local function writeSettings(features)
        writeFile(SETTINGS, "return " .. serialize({ features = features, provider = "anthropic" }) .. "\n")
    end
    local function writeGroups(data)
        writeFile(GROUPS, "return " .. serialize({ book_groups = data }) .. "\n")
    end
    local function byId(list)
        local out = {}
        for _i, item in ipairs(list or {}) do out[item.id] = item end
        return out
    end
    local function count(list) local n = 0 for _i in ipairs(list or {}) do n = n + 1 end return n end

    -- the device when the backup is made
    writeSettings({
        custom_domains = { { id = "custom_1", name = "History", context = "as backed up" }, { id = "custom_2", name = "Law", context = "x" } },
        custom_domain_next_id = 3,
        custom_behaviors = { { id = "custom_1", name = "Terse" } },
        custom_behavior_next_id = 2,
        custom_providers = { { id = "custom_local", name = "Local" } },
        a_toggle = "backup",
    })
    writeGroups({ version = 1, next_id = 3, groups = {
        { id = "g1", name = "Series", books = { "/b/1.epub" } }, { id = "g2", name = "Project", books = {} } } })
    PinnedManager.writeFile(PINS, { { id = "pin_1", action_text = "Chat", result = "first", timestamp = 1 } })
    FolderSettings.writeFile(FOLDERS, { folders = { ["/b/Papers"] = { a_key = "as backed up", a_never = false } } })
    local made = bm8:createBackup(BACKUP_OPTS)

    -- the device later: one more of each, and a change to an item the backup holds
    local function later()
        writeSettings({
            custom_domains = { { id = "custom_1", name = "History", context = "edited since" }, { id = "custom_2", name = "Law", context = "x" },
                { id = "custom_3", name = "Made after the backup", context = "z" } },
            custom_domain_next_id = 4,
            custom_behaviors = { { id = "custom_1", name = "Terse" }, { id = "custom_2", name = "Made after the backup" } },
            custom_behavior_next_id = 3,
            custom_providers = { { id = "custom_local", name = "Local" }, { id = "custom_after", name = "Made after the backup" } },
            a_toggle = "device",
        })
        writeGroups({ version = 1, next_id = 4, groups = {
            { id = "g1", name = "Series, renamed since", books = { "/b/1.epub" } }, { id = "g2", name = "Project", books = {} },
            { id = "g3", name = "Made after the backup", books = { "/b/9.epub" } } } })
        PinnedManager.writeFile(PINS, { { id = "pin_1", action_text = "Chat", result = "first", timestamp = 1 },
            { id = "pin_2", action_text = "Chat", result = "made after the backup", timestamp = 2 } })
        FolderSettings.writeFile(FOLDERS, { folders = { ["/b/Papers"] = { a_key = "changed since" },
            ["/b/Novels"] = { a_key = "set after the backup" } } })
    end
    local RESTORE = { restore_settings = true, restore_configs = true, restore_content = true,
        restore_api_keys = true, skip_restore_point = true }

    later()
    RESTORE.merge_mode = true
    local merged = bm8:restoreBackup(made.backup_path, RESTORE)
    TestRunner:test("a Merge restore succeeds", function()
        TestRunner:assertTrue(merged and merged.success == true, tostring(merged and merged.error))
    end)
    TestRunner:test("Merge keeps the custom domains, behaviors and providers made after the backup", function()
        local f = LuaSettingsStub:open(SETTINGS):readSetting("features")
        local domains = byId(f.custom_domains)
        TestRunner:assertTrue(domains.custom_3 ~= nil, "the domain made after the backup is still there")
        TestRunner:assertTrue(count(f.custom_domains) == 3, "three domains, none twice: " .. count(f.custom_domains))
        TestRunner:assertTrue(domains.custom_1.context == "as backed up", "a domain both hold takes the backup's version")
        TestRunner:assertTrue(byId(f.custom_behaviors).custom_2 ~= nil and count(f.custom_behaviors) == 2, "the behavior too")
        TestRunner:assertTrue(byId(f.custom_providers).custom_after ~= nil and count(f.custom_providers) == 2, "and the provider")
        TestRunner:assertTrue(f.a_toggle == "backup", "a plain setting takes the backup's value, as before")
    end)
    TestRunner:test("Merge does not lower the id counters", function()
        local f = LuaSettingsStub:open(SETTINGS):readSetting("features")
        TestRunner:assertTrue(f.custom_domain_next_id == 4, "the domain counter stays at 4: " .. tostring(f.custom_domain_next_id))
        TestRunner:assertTrue(f.custom_behavior_next_id == 3, "the behavior counter stays at 3: " .. tostring(f.custom_behavior_next_id))
    end)
    TestRunner:test("Merge keeps the group made after the backup", function()
        local g = LuaSettingsStub:open(GROUPS):readSetting("book_groups")
        local groups = byId(g.groups)
        TestRunner:assertTrue(groups.g3 ~= nil and groups.g3.books[1] == "/b/9.epub", "the group and its books")
        TestRunner:assertTrue(count(g.groups) == 3, "three groups: " .. count(g.groups))
        TestRunner:assertTrue(groups.g1.name == "Series", "a group both hold takes the backup's version")
        TestRunner:assertTrue(g.next_id == 4, "the groups' counter stays at 4: " .. tostring(g.next_id))
    end)
    TestRunner:test("Merge keeps the pin made after the backup", function()
        local pins = PinnedManager.readFile(PINS)
        TestRunner:assertTrue(type(pins) == "table" and #pins == 2, "two pins: " .. tostring(pins and #pins))
        local at = byId(pins)
        TestRunner:assertTrue(at.pin_1 and at.pin_1.result == "first" and at.pin_2
            and at.pin_2.result == "made after the backup", "both whole")
    end)

    TestRunner:test("Merge keeps the settings of a folder set after the backup (B108)", function()
        local at = FolderSettings.readFile(FOLDERS).folders
        TestRunner:assertTrue(at["/b/Novels"] and at["/b/Novels"].a_key == "set after the backup", "still there")
        TestRunner:assertTrue(at["/b/Papers"].a_key == "as backed up" and at["/b/Papers"].a_never == false,
            "a folder both hold takes the backup's settings")
    end)

    -- Replace is still "the backup's state", but the counters never go back
    later()
    RESTORE.merge_mode = false
    local replaced = bm8:restoreBackup(made.backup_path, RESTORE)
    TestRunner:test("a Replace restore takes the backup's lists and still does not lower a counter", function()
        TestRunner:assertTrue(replaced and replaced.success == true, tostring(replaced and replaced.error))
        local f = LuaSettingsStub:open(SETTINGS):readSetting("features")
        TestRunner:assertTrue(count(f.custom_domains) == 2 and byId(f.custom_domains).custom_3 == nil, "the backup's two domains")
        TestRunner:assertTrue(f.custom_domain_next_id == 4, "the next new domain gets id 4, never the dropped domain's 3: "
            .. tostring(f.custom_domain_next_id))
        local g = LuaSettingsStub:open(GROUPS):readSetting("book_groups")
        TestRunner:assertTrue(count(g.groups) == 2 and byId(g.groups).g3 == nil, "the backup's two groups")
        TestRunner:assertTrue(g.next_id == 4, "the next new group gets g4, never g3 (a book may still follow g3): " .. tostring(g.next_id))
        local pins = PinnedManager.readFile(PINS)
        TestRunner:assertTrue(type(pins) == "table" and #pins == 1, "the backup's one pin")
        local at = FolderSettings.readFile(FOLDERS).folders
        TestRunner:assertTrue(at["/b/Novels"] == nil and at["/b/Papers"].a_key == "as backed up", "the backup's one folder")
    end)
    TestRunner:test("the list merge: the device's order, the backup's version, the backup's own after", function()
        local out = BackupManager._mergeListById(
            { { id = "b", v = 1 }, { id = "a", v = 1 }, { id = "c", v = 1 } },
            { { id = "a", v = 2 }, { id = "d", v = 2 } })
        local ids = {}
        for _i, item in ipairs(out) do ids[#ids + 1] = item.id .. item.v end
        TestRunner:assertTrue(table.concat(ids, " ") == "b1 a2 c1 d2", table.concat(ids, " "))
        TestRunner:assertTrue(BackupManager._mergeListById(nil, { { id = "a" } })[1].id == "a", "nothing on the device")
        TestRunner:assertTrue(BackupManager._mergeListById({ { id = "a" } }, nil)[1].id == "a", "nothing in the backup")
    end)
end

-- ---------------------------------------------------------------------------
-- A backup from before each panel had one list (B501): this device moved its own
-- old lists long ago and never looks at them again, so a Merge makes them into
-- panels itself, or what the backup's panels held would be lost without a word
-- ---------------------------------------------------------------------------
do
    wipeTmp()
    local bm9 = freshManager()
    seed()
    local PanelStore = require("koassistant.ui.panel_store")
    local SETTINGS = TMP .. "/settings/koassistant_settings.lua"
    local function writeSettings(features, top)
        local data = { features = features, provider = "anthropic" }
        for key, value in pairs(top or {}) do data[key] = value end
        writeFile(SETTINGS, "return " .. serialize(data) .. "\n")
    end
    local function at(list, id)
        for _i, panel in ipairs(list or {}) do if panel.id == id then return panel end end
    end
    local function ids(panel)
        local out = {}
        for _i, tile in ipairs(panel and panel.tiles or {}) do out[#out + 1] = PanelStore.idOf(tile) end
        return " " .. table.concat(out, " ") .. " "
    end

    -- the old device: Reasoning taken off Quick Settings, Web Search first, and
    -- a Quick Actions panel nobody had touched
    writeSettings({ qs_show_extended_thinking = false }, { qs_items_order = { "web_search", "extended_thinking", "provider", "model" } })
    local made = bm9:createBackup(BACKUP_OPTS)

    -- this device: both panels arranged after its update
    writeSettings({ _panels_migrated = true, panels = {
        { id = "quick_settings", tiles = { "domain" } },
        { id = "quick_actions", tiles = { "general_chat" }, left = true },
    } })
    local merged = bm9:restoreBackup(made.backup_path, { restore_settings = true, restore_configs = true,
        restore_content = true, restore_api_keys = true, skip_restore_point = true, merge_mode = true })
    TestRunner:suite("a backup from before each panel had one list (B501)")
    TestRunner:test("Merge: the backup's arranged panel comes back, the one it left as shipped stays this device's", function()
        TestRunner:assertTrue(merged and merged.success == true, tostring(merged and merged.error))
        local f = LuaSettingsStub:open(SETTINGS):readSetting("features")
        local settings = ids(at(f.panels, "quick_settings"))
        TestRunner:assertTrue(settings:find("^ web_search ") ~= nil and settings:find(" provider model ", 1, true) ~= nil,
            "the backup's order: " .. settings)
        TestRunner:assertTrue(settings:find(" extended_thinking ", 1, true) == nil, "what was taken off stays off: " .. settings)
        TestRunner:assertTrue(settings:find(" domain ", 1, true) ~= nil, "and the rest of its tiles: " .. settings)
        local actions = at(f.panels, "quick_actions")
        TestRunner:assertTrue(ids(actions) == " general_chat " and actions.left == true, "this device's: " .. ids(actions))
        TestRunner:assertTrue(f._panels_migrated == true, "and nothing is moved a second time at the next start")
    end)

    -- a device from before a dictionary action had a mark of its own: an action of
    -- the reader's in the small dictionary window, and a built-in moved out of it
    writeSettings({ _panels_migrated = true }, {
        custom_actions = { { text = "Word", prompt = "a", context = "highlight", id = "ui_7", compact_view = true } },
        builtin_action_overrides = { ["highlight:quick_define"] = { compact_view = false } },
    })
    made = bm9:createBackup(BACKUP_OPTS)
    writeSettings({ _panels_migrated = true, _dictionary_action_migrated = true })
    merged = bm9:restoreBackup(made.backup_path, { restore_settings = true, restore_configs = true,
        restore_content = true, restore_api_keys = true, skip_restore_point = true, merge_mode = true })
    TestRunner:suite("a backup from before a dictionary action had a mark (B687)")
    TestRunner:test("Merge: its actions get the mark on the way in, since this device's own step is done", function()
        TestRunner:assertTrue(merged and merged.success == true, tostring(merged and merged.error))
        local settings = LuaSettingsStub:open(SETTINGS)
        local own = settings:readSetting("custom_actions")[1]
        TestRunner:assertTrue(own.text == "Word" and own.dictionary_action == true, tostring(own.dictionary_action))
        TestRunner:assertTrue(settings:readSetting("builtin_action_overrides")["highlight:quick_define"].dictionary_action == false,
            "the built-in counted as none there, and still does")
        TestRunner:assertTrue(settings:readSetting("features")._dictionary_action_migrated == true)
    end)

    -- a device whose old release kept a built-in's shipped values at every Save
    writeSettings({ _panels_migrated = true, _dictionary_action_migrated = true }, { builtin_action_overrides = {
        ["highlight:translate"] = { behavior_variant = "translator_direct", reasoning_config = "off", temperature = 0.3 },
        ["book:recap"] = { temperature = 1.1 },
    } })
    made = bm9:createBackup(BACKUP_OPTS)
    writeSettings({ _panels_migrated = true, _dictionary_action_migrated = true, _builtin_edits_tidied = true })
    merged = bm9:restoreBackup(made.backup_path, { restore_settings = true, restore_configs = true,
        restore_content = true, restore_api_keys = true, skip_restore_point = true, merge_mode = true })
    TestRunner:suite("a backup from before a built-in's edits held only the reader's own (B571)")
    TestRunner:test("Merge: what only repeats the shipped action does not come in, a change does", function()
        TestRunner:assertTrue(merged and merged.success == true, tostring(merged and merged.error))
        local edits = LuaSettingsStub:open(SETTINGS):readSetting("builtin_action_overrides") or {}
        TestRunner:assertTrue(edits["highlight:translate"] == nil, "Translate is as it ships")
        TestRunner:assertTrue(edits["book:recap"] and edits["book:recap"].temperature == 1.1, "Recap is the reader's")
    end)
end

-- ---------------------------------------------------------------------------
-- The reader's own actions in a backup keep the ids its lists name them by (B576)
-- ---------------------------------------------------------------------------
TestRunner:suite("a restored list of the reader's own actions (B576)")
TestRunner:test("a backup from before ids: each action gets its place's id BEFORE an invalid one is left out, and no gap stays", function()
    local out, warnings = BackupManager:_validateCustomActions({
        { text = "First", prompt = "a" },
        { text = "No prompt" },
        { text = "Third", prompt = "c" },
    })
    TestRunner:assertTrue(#out == 2, "two valid actions, in a list with no gap (a list is read up to its first gap)")
    TestRunner:assertTrue(out[1].id == "ui_1", tostring(out[1].id))
    TestRunner:assertTrue(out[2].text == "Third", tostring(out[2].text))
    TestRunner:assertTrue(out[2].id == "ui_3", "the id the backup's menu lists name the third by")
    TestRunner:assertTrue(#warnings == 1, "and the invalid one is reported")
end)
TestRunner:test("a backup that has ids keeps them as they are", function()
    local out = BackupManager:_validateCustomActions({
        { text = "Kept", prompt = "a", id = "ui_2" },
        { text = "Newer", prompt = "b", id = "ui_1766400000_123456" },
    })
    TestRunner:assertTrue(out[1].id == "ui_2", tostring(out[1].id))
    TestRunner:assertTrue(out[2].id == "ui_1766400000_123456", tostring(out[2].id))
end)
TestRunner:test("nothing stored: an empty list", function()
    local out, warnings = BackupManager:_validateCustomActions(nil)
    TestRunner:assertTrue(#out == 0, tostring(#out))
    TestRunner:assertTrue(#warnings == 0, tostring(#warnings))
end)

-- ---------------------------------------------------------------------------
-- The API keys alone, out of a full backup and as a backup of their own (B1122):
-- a second device gets the keys and keeps the settings it has
-- ---------------------------------------------------------------------------
TestRunner:suite("the API keys alone (B1122)")
do
    local SETTINGS = TMP .. "/settings/koassistant_settings.lua"
    local KEYS_FILE = "return { gemini = \"from the file\" }\n"
    local function backupOf(options)
        wipeTmp()
        seed()
        writeFile(TMP .. "/plugin/apikeys.lua", KEYS_FILE)
        return freshManager():createBackup(options)
    end
    -- The other device: its own settings, a key of its own for another provider
    local function onOtherDevice(backup, merge)
        writeFile(SETTINGS, 'return { ["provider"] = "gemini", ["features"] = { ["theme"] = "mine", '
            .. '["api_keys"] = { ["groq"] = "gsk-mine" }, ["api_key_selected"] = { ["groq"] = "fp-g" } } }\n')
        os.remove(TMP .. "/plugin/apikeys.lua")
        writeFile(TMP .. "/plugin/configuration.lua", "-- mine\nreturn {}\n")
        local result = freshManager():restoreBackup(backup.backup_path, { restore_settings = false,
            restore_api_keys = true, restore_configs = false, restore_content = false, merge_mode = merge })
        return result, LuaSettingsStub:open(SETTINGS)
    end
    for _idx, case in ipairs({
        { name = "out of a full backup", options = { include_settings = true, include_api_keys = true,
            include_configs = true, include_content = true } },
        { name = "a backup of the keys alone", options = { include_settings = false, include_api_keys = true } },
    }) do
        TestRunner:test(case.name .. ": the keys arrive, everything else stays as it was", function()
            local backup = backupOf(case.options)
            TestRunner:assertTrue(backup and backup.success, "no backup: " .. tostring(backup and backup.error))
            local result, live = onOtherDevice(backup, true)
            TestRunner:assertTrue(result and result.success, "restore failed: " .. tostring(result and result.error))
            local f = live:readSetting("features")
            TestRunner:assertTrue(f.api_keys and f.api_keys.anthropic == "sk-secret", "the key typed into Settings came")
            TestRunner:assertTrue(f.api_keys.groq == "gsk-mine", "merged: this device's own key stays")
            TestRunner:assertTrue(f.openai_codex_oauth and f.openai_codex_oauth.access_token == "oauth-access", "the sign-in came")
            TestRunner:assertTrue(f.theme == "mine" and live:readSetting("provider") == "gemini", "the settings are this device's")
            TestRunner:assertTrue(readFile(TMP .. "/plugin/apikeys.lua") == KEYS_FILE, "the keys file came")
            TestRunner:assertTrue((readFile(TMP .. "/plugin/configuration.lua") or ""):find("mine", 1, true) ~= nil,
                "the configuration file is this device's")
        end)
    end
    TestRunner:test("Merge with the settings too: a key only this device has stays, and so does which key is in use", function()
        local backup = backupOf({ include_settings = true, include_api_keys = true })
        writeFile(SETTINGS, 'return { ["features"] = { ["api_keys"] = { ["groq"] = "gsk-mine" }, '
            .. '["api_key_selected"] = { ["groq"] = "fp-g" } } }\n')
        local result = freshManager():restoreBackup(backup.backup_path, { restore_api_keys = true, merge_mode = true })
        TestRunner:assertTrue(result and result.success, tostring(result and result.error))
        local f = LuaSettingsStub:open(SETTINGS):readSetting("features")
        TestRunner:assertTrue(f.api_keys.anthropic == "sk-secret", "the backup's key came")
        TestRunner:assertTrue(f.api_keys.groq == "gsk-mine", "this device's own key stays")
        TestRunner:assertTrue(f.api_key_selected and f.api_key_selected.groq == "fp-g", "and its pick")
    end)
    TestRunner:test("Replace existing: the backup's keys are the keys, the settings still stay", function()
        local _result, live = onOtherDevice(backupOf({ include_settings = false, include_api_keys = true }), false)
        local f = live:readSetting("features")
        TestRunner:assertTrue(f.api_keys.anthropic == "sk-secret" and f.api_keys.groq == nil, "the backup's keys")
        TestRunner:assertTrue(f.theme == "mine", "the settings are this device's")
    end)
    TestRunner:test("a backup of the keys alone holds nothing else of the settings", function()
        local backup = backupOf({ include_settings = false, include_api_keys = true })
        local check = TMP .. "/check_keys"
        mkdirs(check)
        TestRunner:assertTrue(sh(string.format('tar -xzf "%s" -C "%s"', backup.backup_path, check)), "archive should extract")
        local held = LuaSettingsStub:open(check .. "/settings/koassistant_settings.lua")
        TestRunner:assertTrue(held:readSetting("provider") == nil, "no other setting")
        TestRunner:assertTrue(not exists(check .. "/settings/koassistant_book_groups.lua"), "no groups")
        TestRunner:assertTrue(not exists(check .. "/configs/configuration.lua"), "no configuration file")
        local manifest = readFile(check .. "/manifest.json") or ""
        TestRunner:assertTrue(manifest:find('"api_keys":%s*true') ~= nil and manifest:find('"settings":%s*false') ~= nil, manifest)
    end)
    TestRunner:test("nothing ticked is still no backup", function()
        TestRunner:assertTrue(freshManager():createBackup({}).success == false)
    end)
end

wipeTmp()  -- the folder is this run's alone: nothing is left behind
restoreMocks()
return TestRunner:summary()
