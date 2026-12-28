--[[
Unit tests: what a restore must never do to a reader's data (B1136;
koassistant/storage/restore.lua, backup_manager.lua, book_sync.lua). Books with chats,
X-Rays and pictures on real files, a card that is full, a card that is gone, KOReader
closed halfway, a clock that was wrong.

(What goes into a backup and comes back: test_backup_roundtrip.lua. How two sides are
joined: test_settings_join.lua, test_book_sync.lua. In KOReader: tests/scenarios/s76.)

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
print("  [a restore: what it must never do to the reader's data]")

local D = require("backup_device").new("restore_safety")
if not D then
    print("  SKIP: real luafilesystem not available in this Lua")
    return true
end
local TMP, lfs = D.TMP, D.lfs
local sh, exists, read, write, dump, tableIn = D.sh, D.exists, D.read, D.write, D.dump, D.tableIn

local ActionCache = require("koassistant.artifacts.action_cache")
local BackupManager = require("koassistant.storage.backup_manager")
local BookGroups = require("koassistant.books.book_groups")
local BookStore = require("koassistant.storage.book_store")
local BookSync = require("koassistant.storage.book_sync")
local ChatPictures = require("koassistant.chat.chat_pictures")
local FolderSettings = require("koassistant.books.folder_settings")
local Manager = require("koassistant.chat.chat_history_manager")
local Migrations = require("koassistant.storage.migrations")
local Registry = require("koassistant.storage.storage_registry")

local SETTINGS = TMP .. "/settings/koassistant_settings.lua"
local GROUPS = TMP .. "/settings/koassistant_book_groups.lua"
local BACKUPS = TMP .. "/data/koassistant_backups"
local AUTO, PROMOTION = "koassistant_book_xray_auto", "koassistant_book_xray_promotion"

local ALL = {}
for _idx, kind in ipairs(Registry.KINDS) do ALL[kind] = true end

-- ── The device and its books ─────────────────────────────────────────────────

-- What the plugin holds in memory is gone, as after a restart
local function restarted()
    BookStore._resetForTests()
    BookStore._resetMigrationMemoForTests()
    BookGroups.reload()
    FolderSettings.reload()
    BookSync.forgetDevice()
    ChatPictures._forget()
end
local function fresh()
    sh('rm -rf "%s"', TMP)
    _G.G_reader_settings.data = {}
    BackupManager.PLUGIN_DIR = TMP .. "/plugin"
    sh('mkdir -p "%s/data" "%s/plugin" "%s"', TMP, TMP, D.BOOKS)
    -- (settings as the plugin's start leaves them)
    local settings = require("luasettings"):open(SETTINGS)
    settings:saveSetting("features", { a_switch = "here" })
    Migrations.runAll(settings, function() return false end)
    write(SETTINGS, "return " .. dump(settings.data) .. "\n")
    package.loaded["readhistory"].hist = {}
    restarted()
    return BackupManager:new()
end
-- (KOReader's History knows every book)
local function book(name)
    local path = write(D.BOOKS .. "/" .. name .. ".epub", "the text of " .. name)
    table.insert(package.loaded["readhistory"].hist, { file = path })
    return path
end
local function beside(path, file) return (path:gsub("%.%w+$", "")) .. ".sdr/" .. file end

local function chat(id, text, more)
    local out = { id = id, title = id, timestamp = 10, messages = { { role = "user", content = text } } }
    for key, value in pairs(more or {}) do out[key] = value end
    return out
end
local function saveChats(path, ...)
    local chats = {}
    for _idx, one in ipairs({ ... }) do chats[one.id] = one end
    assert(Manager:new():writeStore(path, chats))
end
local function chatsOf(path) return Manager:new():readStore(path) end

local function xray(text) return '{"type":"fiction","characters":[{"name":"Ada","description":"' .. text .. '"}]}' end
local function setXray(path, text, progress, time)
    local meta = { timestamp = time or 100, used_book_text = true }
    assert(ActionCache.setXrayCache(path, xray(text), progress, meta))
    assert(ActionCache.set(path, "xray", xray(text), progress, meta))
end
local function liveXray(path)
    local entry = ActionCache.getXrayCache(path)
    return entry and entry.result:match('description":"(.-)"') or nil
end
local function version(text, progress, time, more)
    local out = { result = xray(text), progress_decimal = progress, timestamp = time, archived_at = time + 1 }
    for key, value in pairs(more or {}) do out[key] = value end
    return out
end
local function told(versions)
    local out = {}
    for i, one in ipairs(versions) do out[i] = one.result:match('description":"(.-)"') end
    return table.concat(out, " ")
end
local function earlier(path) return told(ActionCache.getXrayCheckpoints(path)) end
local function ahead(path) return told(ActionCache.getXrayLadder(path)) end

local function good(result)
    TestRunner:assertTrue(result and result.success, "it failed: " .. tostring(result and result.error))
    return result
end
local function backup(manager, kinds) return good(manager:createBackup({ kinds = kinds or ALL })).backup_path end
local function restore(manager, path, opts)
    opts.kinds = opts.kinds or ALL
    if not opts.point then opts.skip_restore_point = true end
    return manager:restoreBackup(path, opts)
end
-- A backup with its parts changed
local function altered(path, change)
    local dir = TMP .. "/altered_" .. math.random(1, 1e9)
    sh('mkdir -p "%s" && tar -xzf "%s" -C "%s"', dir, path, dir)
    change(dir)
    sh('tar -czf "%s" -C "%s" .', path, dir)
end

-- Every file of the device, KOReader's lists of books with saved things among them
local function state()
    local out = D.files("settings", "plugin", "books", "data/koassistant_chats", "data/docsettings")
    out["settings/koassistant_sync.lua"] = nil  -- (this device's own, about its syncs and its books' codes)
    for _idx, key in ipairs({ "koassistant_chat_index", "koassistant_artifact_index", "koassistant_pinned_index" }) do
        for path in pairs(_G.G_reader_settings.data[key] or {}) do out[key .. " " .. path] = "listed" end
    end
    return out
end
local function sameState(a, b, what)
    for name, text in pairs(a) do
        TestRunner:assertTrue(b[name] ~= nil, (what or "") .. " gone: " .. name)
        TestRunner:assertTrue(b[name] == text, (what or "") .. " not as it was: " .. name)
    end
    for name in pairs(b) do TestRunner:assertTrue(a[name], (what or "") .. " was not there: " .. name) end
end
local function leftBehind()
    local out = {}
    for entry in lfs.dir(BACKUPS) do
        if entry:sub(1, 1) == "." and entry ~= "." and entry ~= ".." then out[#out + 1] = entry end
    end
    return table.concat(out, " ")
end

-- ── The books on a card of their own ─────────────────────────────────────────

local open, rename = io.open, os.rename
local function onCard(path) return path:sub(1, #D.BOOKS + 1) == D.BOOKS .. "/" end
local function used()
    local n = 0
    for _name, text in pairs(D.files("books")) do n = n + #text end
    return n
end
-- While `run` runs the card has `room` bytes left: what does not fit is cut off, and only
-- the close says so, which KOReader's writer does not ask. Nothing is moved between it and
-- the device. `room` false = it cannot be written at all
local function withCard(room, run)
    local most = room and used() + room
    io.open = function(path, mode) -- luacheck: ignore 122
        if not (mode and mode:find("[wa]") and onCard(path)) then return open(path, mode) end
        if not most then return nil, "Read-only file system", 30 end
        local file, why = open(path, mode)
        if not file then return nil, why end
        local cut, proxy = false, {}
        function proxy.write(_self, ...)
            for _idx, text in ipairs({ ... }) do
                file:flush()
                local fits = math.max(most - used(), 0)
                cut = cut or #text > fits
                file:write(text:sub(1, fits))
            end
            return proxy
        end
        function proxy.close()
            file:close()
            if cut then return nil, "No space left on device", 28 end
            return true
        end
        return proxy
    end
    os.rename = function(from, to) -- luacheck: ignore 122
        if onCard(from) ~= onCard(to) then return nil, "Invalid cross-device link", 18 end
        if onCard(to) and not most then return nil, "Read-only file system", 30 end
        return rename(from, to)
    end
    local ok, result = pcall(run, function(changed) most = changed and used() + changed end)
    io.open, os.rename = open, rename -- luacheck: ignore 122
    assert(ok, result)
    return result
end

-- ── A restore that fails ─────────────────────────────────────────────────────

TestRunner:test("a file that could not be set aside is still there", function()
    local manager = fresh()
    local ferry = book("Ferry")
    saveChats(ferry, chat("c1", "as backed up"))
    local path = backup(manager)
    saveChats(ferry, chat("c1", "since then"), chat("c2", "also since then"))
    local was, copy = state(), manager._copyFile
    -- (the device is nearly full: the copy that would be set aside is cut short)
    manager._copyFile = function(self, src, dest)
        if src == beside(ferry, "koassistant_chats.lua") then return false, "No space left on device" end
        return copy(self, src, dest)
    end
    local result = restore(manager, path, {})
    manager._copyFile = nil
    TestRunner:assertEqual(result.success, false)
    TestRunner:assertEqual(result.rolled_back, true)
    sameState(was, state())
end)

TestRunner:test("nor does it lose what still lies in KOReader's other folder for book metadata", function()
    local manager = fresh()
    local ferry = book("Ferry")
    saveChats(ferry, chat("c1", "as backed up"))
    setXray(ferry, "as backed up", 0.2)
    local path = backup(manager)
    -- the reader changed "Book metadata location" since, and has not opened the book
    _G.G_reader_settings.data.document_metadata_folder = "dir"
    restarted()
    saveChats(ferry, chat("c1", "since then"))
    setXray(ferry, "since then", 0.4)
    assert(ActionCache.saveXrayCheckpoints(ferry, { version("the version before", 0.3, 50) }))
    BookStore.settings(ferry):saveSetting("koassistant_book_background", "a note")
    _G.G_reader_settings.data.document_metadata_folder = "doc"
    restarted()
    os.remove(beside(ferry, "koassistant_chats.lua"))
    altered(path, function(dir) write(dir .. "/settings/koassistant_book_settings.json", "{ broken") end)
    local result = restore(manager, path, {})
    TestRunner:assertEqual(result.success, false)
    restarted()
    TestRunner:assertEqual(chatsOf(ferry).c1 and chatsOf(ferry).c1.messages[1].content, "since then")
    TestRunner:assertEqual(earlier(ferry), "the version before")
    TestRunner:assertEqual(BookStore.settings(ferry):readSetting("koassistant_book_background"), "a note")
end)

TestRunner:test("KOReader's other folder for book metadata is on another card: what lies there comes over, whole", function()
    local manager = fresh()
    local ferry = book("Ferry")
    _G.G_reader_settings.data.document_metadata_folder = "dir"
    restarted()
    saveChats(ferry, chat("c1", ("a long talk "):rep(200)))
    setXray(ferry, "of the ferry", 0.4)
    _G.G_reader_settings.data.document_metadata_folder = "doc"
    restarted()
    local there = D.files("data/docsettings")
    -- (no room for them: nothing is taken for moved)
    withCard(100, function() TestRunner:assertEqual(next(chatsOf(ferry)), nil) end)
    for name, text in pairs(there) do TestRunner:assertEqual(D.read(TMP .. "/" .. name) == text, true, name) end
    TestRunner:assertEqual(next(D.files("books/Ferry.sdr")), nil, "and nothing half is left on the card")
    restarted()
    withCard(100000, function()
        TestRunner:assertEqual(#chatsOf(ferry).c1.messages[1].content, 2400)
        TestRunner:assertEqual(liveXray(ferry), "of the ferry")
    end)
    TestRunner:assertEqual(next(D.files("data/docsettings")), nil)
    -- (a restore brings it over too)
    good(restore(manager, backup(manager), {}))
end)

TestRunner:test("nor the checkpoints built ahead, where only the X-Ray that showed one of them goes", function()
    local manager = fresh()
    local ferry = book("Ferry")
    -- (none of them was shown yet when the backup was made)
    assert(ActionCache.saveXrayLadder(ferry, { version("first", 0.2, 1), version("second", 0.4, 2) }))
    local path = backup(manager)
    setXray(ferry, "first", 0.2, 1)
    local was = state()
    altered(path, function(dir) sh('cp "%s/notebooks.lua" "%s/kept.lua"', dir, dir); write(dir .. "/notebooks.lua", "return { broken") end)
    TestRunner:assertEqual(restore(manager, path, {}).success, false)
    sameState(was, state(), "one that fails:")
    altered(path, function(dir) sh('mv "%s/kept.lua" "%s/notebooks.lua"', dir, dir) end)
    good(restore(manager, path, {}))
    TestRunner:assertEqual(tostring(liveXray(ferry)) .. " " .. ahead(ferry), "nil first second")
end)

TestRunner:test("the books' card fills up on the way: every file is whole again afterwards", function()
    local manager = fresh()
    local books = {}
    for i = 1, 9 do
        books[i] = book("Book " .. i)
        saveChats(books[i], chat("c1", ("as backed up "):rep(i == 1 and 400 or 100)))
    end
    local path = backup(manager)
    for i = 1, 9 do
        saveChats(books[i], chat("c1", ("since then "):rep(30)))
        -- (nothing wrote to them for a minute: KOReader keeps the file as ".old" at the next write)
        D.age(beside(books[i], "koassistant_chats.lua"))
    end
    local was = state()
    -- the first book's chats fit, and of the others a few
    local result = withCard(7000, function() return restore(manager, path, {}) end)
    TestRunner:assertEqual(result.success, false, "what was cut off is not taken for written")
    TestRunner:assertEqual(result.rolled_back, true)
    sameState(was, state())
    TestRunner:assertEqual(leftBehind(), "")
end)

TestRunner:test("the card can no longer be written: what was in the files is kept, and the reader is told where", function()
    local manager = fresh()
    local ferry, orchard = book("Ferry"), book("Orchard")
    saveChats(ferry, chat("c1", "as backed up"))
    saveChats(orchard, chat("c1", "as backed up"))
    local path = backup(manager)
    saveChats(ferry, chat("c1", "since then, in the ferry"))
    saveChats(orchard, chat("c1", "since then, in the orchard"))
    local steps = 0
    local result = withCard(100000, function(set)
        return restore(manager, path, { step = function()
            steps = steps + 1
            if steps == 1 then set(false) end
        end })
    end)
    TestRunner:assertEqual(result.success, false)
    TestRunner:assertEqual(result.rolled_back, false)
    TestRunner:assertEqual(table.concat(result.lost, " "), "Ferry.sdr/koassistant_chats.lua")
    local held = {}
    for _name, text in pairs(D.files(result.kept:sub(#TMP + 2))) do held[#held + 1] = text end
    TestRunner:assertTrue(table.concat(held, "\n"):find("since then, in the ferry", 1, true), "its content, in " .. result.kept)
    TestRunner:assertTrue(table.concat(held, "\n"):find(beside(ferry, "koassistant_chats.lua"), 1, true), "and where it belongs")
    TestRunner:assertEqual(chatsOf(orchard).c1.messages[1].content, "since then, in the orchard")
    TestRunner:assertEqual(leftBehind(), "")
    -- a later restore, or one that was stopped, does not touch it
    good(restore(manager, path, {}))
    TestRunner:assertTrue(exists(result.kept))
end)

-- KOReader is closed at the nth step of a restore, and started again the next day
local function closedAt(manager, path, nth)
    local steps = 0
    local running = coroutine.create(function()
        restore(manager, path, { step = function()
            steps = steps + 1
            if steps == nth then coroutine.yield() end
        end })
    end)
    assert(coroutine.resume(running))
    TestRunner:assertEqual(coroutine.status(running), "suspended", "it was stopped at step " .. nth)
    for entry in lfs.dir(BACKUPS) do
        if entry:find("^%.temp_") then assert(lfs.touch(BACKUPS .. "/" .. entry, os.time() - 86400, os.time() - 86400)) end
    end
end
-- (as main.lua does it, before anything is read)
local function nextStart()
    restarted()
    return BackupManager:new():finishRestore()
end

TestRunner:test("KOReader is closed in the middle of a restore: at the next start all is as it was", function()
    local manager = fresh()
    local ferry, orchard = book("Ferry"), book("Orchard")
    for _idx, path in ipairs({ ferry, orchard }) do
        saveChats(path, chat("c1", "as backed up"), chat("c2", "only in the backup"))
        setXray(path, "as backed up", 0.2)
        assert(ActionCache.saveXrayLadder(path, { version("built ahead", 0.4, 4) }))
    end
    write(TMP .. "/plugin/configuration.lua", "-- as backed up\n")
    local path = backup(manager)
    saveChats(ferry, chat("c1", "since then"))
    saveChats(orchard)
    write(SETTINGS, "return " .. dump({ features = { a_switch = "since then" } }))
    write(TMP .. "/plugin/configuration.lua", "-- since then\n")
    os.remove(beside(orchard, "koassistant_cache.lua"))
    setXray(ferry, "since then", 0.2)
    local lists = _G.G_reader_settings.data
    lists.koassistant_artifact_index[orchard] = nil
    -- (written while the clock was wrong: a date that is still to come says nothing)
    for entry in lfs.dir(beside(ferry, "")) do
        if entry:find("^koassistant_") then assert(lfs.touch(beside(ferry, entry), os.time() + 90000, os.time() + 90000)) end
    end
    local was = state()
    for stopped_at = 1, 6 do
        closedAt(manager, path, stopped_at)
        TestRunner:assertTrue(read(TMP .. "/plugin/configuration.lua") == "-- as backed up\n", "halfway")
        local after = nextStart()
        TestRunner:assertEqual(after and #after.lost, 0)
        sameState(was, state(), "stopped at step " .. stopped_at)
        TestRunner:assertEqual(leftBehind(), "")
        TestRunner:assertEqual(nextStart(), nil, "once")
    end
    good(restore(BackupManager:new(), path, {}))
    TestRunner:assertEqual(nextStart(), nil, "and never after one that ended")
    TestRunner:assertEqual(chatsOf(orchard).c2.id, "c2")
end)

TestRunner:test("KOReader is closed while it is undone: the next start goes on with it", function()
    local manager = fresh()
    local ferry = book("Ferry")
    saveChats(ferry, chat("c1", "as backed up"))
    write(TMP .. "/plugin/domains/History.md", "# as backed up\n")
    local path = backup(manager)
    saveChats(ferry, chat("c1", "since then"))
    os.remove(TMP .. "/plugin/domains/History.md")
    -- (on many cards the two are one name: what was put back is not the file that was new)
    write(TMP .. "/plugin/domains/history.md", "# since then\n")
    local was = state()
    for nth = 1, 3 do
        closedAt(manager, path, 2)
        local moved = 0
        local undoing = coroutine.create(function() nextStart() end)
        os.rename = function(from, to) -- luacheck: ignore 122
            moved = moved + 1
            if moved == nth then coroutine.yield() end
            return rename(from, to)
        end
        local ok = coroutine.resume(undoing)
        os.rename = rename -- luacheck: ignore 122
        TestRunner:assertEqual(tostring(ok) .. coroutine.status(undoing), "truesuspended", "file " .. nth)
        TestRunner:assertEqual(#nextStart().lost, 0)
        sameState(was, state(), "cut off at file " .. nth .. ":")
        TestRunner:assertEqual(leftBehind(), "")
    end
end)

TestRunner:test("the last line of the list was cut off, and so was the undo: no file gets what belongs to another", function()
    local manager = fresh()
    local ferry = book("Ferry")
    local file = beside(ferry, "koassistant_chats.lua")
    saveChats(ferry, chat("c1", "as backed up"))
    local path = backup(manager)
    saveChats(ferry, chat("c1", "since then"))
    local now, before = read(file), "return { chats = {} }\n"
    write(file .. ".old", before)
    closedAt(manager, path, 1)
    -- As it was when the end of the second name was still to be written: the list then has
    -- the name of the first file once more, and neither was touched
    local list = BACKUPS .. "/.restoring"
    local whole = read(list)
    write(list, whole:sub(1, select(2, whole:find(file .. ".old", 1, true)) - #".old") .. "\n=\n")
    write(file, now)
    write(file .. ".old", before)
    TestRunner:assertEqual(#nextStart().lost, 0)
    TestRunner:assertEqual(read(file), now)
    TestRunner:assertEqual(read(file .. ".old"), before)
    TestRunner:assertEqual(leftBehind(), "")
end)

TestRunner:test("until it is undone nothing else is begun; a book's name can have anything in it", function()
    local manager = fresh()
    local books = { book("Two\nlines"), book("A \\n and a tab\t"), book("50% (new)") }
    for _idx, path in ipairs(books) do saveChats(path, chat("c1", "as backed up")) end
    local path = backup(manager)
    for _idx, one in ipairs(books) do saveChats(one, chat("c1", "since then")) end
    local was = state()
    closedAt(manager, path, 3)
    local says = "A previous restore was interrupted. Restart KOReader to undo it first."
    TestRunner:assertEqual(restore(BackupManager:new(), path, {}).error, says)
    TestRunner:assertEqual(BackupManager:new():createBackup({ kinds = ALL }).error, says)
    TestRunner:assertEqual(#nextStart().lost, 0)
    sameState(was, state())
    good(restore(BackupManager:new(), path, {}))
    for _idx, one in ipairs(books) do TestRunner:assertEqual(chatsOf(one).c1.messages[1].content, "as backed up") end
end)

TestRunner:test("an older version of the plugin was used after it: its work is not undone, the files of before are kept", function()
    local manager = fresh()
    local ferry, orchard = book("Ferry"), book("Orchard")
    for _idx, path in ipairs({ ferry, orchard }) do saveChats(path, chat("c1", "as backed up")) end
    local path = backup(manager)
    saveChats(ferry, chat("c1", "before the restore"))
    closedAt(manager, path, 4)
    restarted()
    saveChats(ferry, chat("c1", "as backed up"), chat("c2", "since then"))
    lfs.touch(beside(ferry, "koassistant_chats.lua"), os.time() + 900, os.time() + 900)
    local was = state()
    local after = nextStart()
    TestRunner:assertEqual(after.unfinished, true)
    sameState(was, state())
    local held = {}
    for _name, text in pairs(D.files(after.kept:sub(#TMP + 2))) do held[#held + 1] = text end
    TestRunner:assertTrue(table.concat(held, "\n"):find("before the restore", 1, true), "in " .. after.kept)
    TestRunner:assertEqual(leftBehind(), "")
    TestRunner:assertEqual(nextStart(), nil, "said once")
    good(restore(BackupManager:new(), path, {}))
    TestRunner:assertTrue(exists(after.kept), "and it stays")
end)

TestRunner:test("a part the backup should have and has not: nothing is taken for deleted", function()
    local manager = fresh()
    local ferry = book("Ferry")
    saveChats(ferry, chat("c1", "a chat"))
    write(TMP .. "/plugin/domains/History.md", "# History\n")
    write(GROUPS, "return " .. dump({ book_groups = { version = 1, groups = { { id = "g1", name = "Series", books = { ferry } } } } }))
    restarted()
    for part, name in pairs({ ["koassistant_chats.json"] = "Chats", ["settings/koassistant_settings.lua"] = "Settings",
        ["results"] = "X-Rays & Saved Results", ["notebooks.lua"] = "Notebooks", ["domains"] = "Domains & Behaviors",
        ["settings/koassistant_book_settings.json"] = "Groups & Book Settings",
        ["settings/koassistant_book_groups.lua"] = "Groups & Book Settings" }) do
        local path = backup(manager)
        altered(path, function(dir) sh('rm -r "%s/%s"', dir, part) end)
        local was = state()
        local result = restore(manager, path, {})
        TestRunner:assertEqual(result.error, "“" .. name .. "” cannot be read from this backup. The other items can be restored without it.", part)
        sameState(was, state(), part)
        os.remove(path)
    end
end)

TestRunner:test("the folders chats were kept in before v0.10 go again when the restore fails", function()
    local manager = fresh()
    local path = backup(manager)
    altered(path, function(dir)
        write(dir .. "/chats/abc123/chat_1.lua", "return { id = \"chat_1\", messages = {} }\n")
        write(dir .. "/notebooks.lua", "return { broken")
    end)
    local was = state()
    TestRunner:assertEqual(restore(manager, path, {}).success, false)
    sameState(was, state())
end)

-- ── Replace: as it was ───────────────────────────────────────────────────────

local function picture(chat_id, data) return { mime = "image/png", when = 5, chats = { [chat_id] = true }, data = data } end
local function pictured(id, picture_id)
    return chat(id, "look", { messages = { { role = "user", content = "look",
        pictures = { { id = picture_id, kind = "part", kept = true } } } } })
end
local function pictures(path)
    local out = {}
    for id, one in pairs(tableIn(beside(path, ChatPictures.FILE))) do
        local ids = {}
        for chat_id in pairs(one.chats) do ids[#ids + 1] = chat_id end
        table.sort(ids)
        out[#out + 1] = id .. "=" .. one.data .. ":" .. table.concat(ids, ",")
    end
    table.sort(out)
    return table.concat(out, " ")
end

TestRunner:test("the pictures of chats are in a backup, and come back with them", function()
    local manager = fresh()
    local ferry = book("Ferry")
    saveChats(ferry, pictured("c1", "p1"))
    write(beside(ferry, ChatPictures.FILE), "return " .. dump({ p1 = picture("c1", "AAAA") }))
    local path = backup(manager)
    -- the chat is deleted, and its picture with it; another one was made since
    write(beside(ferry, ChatPictures.FILE), "return " .. dump({ p2 = picture("c2", "BBBB") }))
    saveChats(ferry, pictured("c2", "p2"))
    ChatPictures._forget()
    local point = good(restore(manager, path, { point = true })).restore_point
    TestRunner:assertEqual(pictures(ferry), "p1=AAAA:c1", "Replace")
    good(restore(manager, point, {}))
    TestRunner:assertEqual(pictures(ferry), "p2=BBBB:c2", "and the way back")
    good(restore(manager, path, { merge = true }))
    TestRunner:assertEqual(pictures(ferry), "p1=AAAA:c1 p2=BBBB:c2", "Merge")
    TestRunner:assertTrue(chatsOf(ferry).c1 and chatsOf(ferry).c2)
end)

TestRunner:test("an X-Ray's earlier versions are in a backup; no restore pushes one out", function()
    local manager = fresh()
    local ferry, lantern = book("Ferry"), book("Lantern")
    setXray(ferry, "at the backup", 0.5, 500)
    local five = {}
    for i = 1, 5 do five[i] = version("v" .. i, 0.1 * i, 100 - i) end
    assert(ActionCache.saveXrayCheckpoints(ferry, five))
    -- (a book with nothing but earlier versions)
    assert(ActionCache.saveXrayCheckpoints(lantern, { version("of the lantern", 0.3, 7) }))
    local made = good(manager:createBackup({ kinds = ALL }))
    TestRunner:assertEqual(made.counts.results, 2)
    local path = made.backup_path
    local was = state()
    setXray(ferry, "since then", 0.6, 600)
    assert(ActionCache.saveXrayCheckpoints(ferry, { version("later", 0.55, 550), five[1], five[2], five[3], five[4] }))
    assert(ActionCache.clearXrayCheckpoints(lantern))
    local since = state()
    local point = good(restore(manager, path, { point = true })).restore_point
    TestRunner:assertEqual(liveXray(ferry) .. " | " .. earlier(ferry), "at the backup | v1 v2 v3 v4 v5")
    TestRunner:assertEqual(earlier(lantern), "of the lantern")
    sameState(was, state(), "Replace:")
    good(restore(manager, point, {}))
    sameState(since, state(), "the restore point:")
    good(restore(manager, path, { merge = true }))
    TestRunner:assertEqual(liveXray(ferry) .. " | " .. earlier(ferry), "since then | later at the backup v1 v2 v3 v4 v5",
        "Merge: both sides', the X-Ray that does not go as far among them")
    local merged = state()
    good(restore(manager, path, { merge = true }))
    sameState(merged, state(), "the same backup once more:")
end)

TestRunner:test("Merge brings an X-Ray that goes further: the one it replaces is kept, and no earlier version goes for it", function()
    local manager = fresh()
    local ferry = book("Ferry")
    setXray(ferry, "of the backup", 0.8, 800)
    local path = backup(manager)
    setXray(ferry, "of this device", 0.6, 600)
    local five = {}
    for i = 1, 5 do five[i] = version("v" .. i, 0.1 * i, 100 - i) end
    assert(ActionCache.saveXrayCheckpoints(ferry, five))
    good(restore(manager, path, { merge = true }))
    TestRunner:assertEqual(liveXray(ferry) .. " | " .. earlier(ferry), "of the backup | of this device v1 v2 v3 v4 v5")
end)

TestRunner:test("a file KOReader reads instead of one that is gone goes with it", function()
    local manager = fresh()
    local ferry = book("Ferry")
    local path = backup(manager)  -- (there are no groups)
    write(GROUPS, "return " .. dump({ book_groups = { version = 1, groups = { { id = "g1", name = "Series", books = { ferry } } } } }))
    write(GROUPS .. ".old", read(GROUPS))
    restarted()
    TestRunner:assertEqual(#BookGroups.all(), 1)
    local was = state()
    altered(path, function(dir) sh('cp "%s/notebooks.lua" "%s/kept.lua"', dir, dir); write(dir .. "/notebooks.lua", "return { broken") end)
    TestRunner:assertEqual(restore(manager, path, {}).success, false)
    sameState(was, state(), "one that fails:")
    altered(path, function(dir) sh('mv "%s/kept.lua" "%s/notebooks.lua"', dir, dir) end)
    good(restore(manager, path, {}))
    restarted()
    TestRunner:assertEqual(#BookGroups.all(), 0, "after a restart too")
end)

TestRunner:test("a restore point of the results: built ahead, and what the book has set for its X-Ray, are as they were", function()
    local manager = fresh()
    local ferry, orchard = book("Ferry"), book("Orchard")
    local lantern = book("Lantern")
    -- one book with a backup of its own X-Ray, and two with nothing in the backup's time
    setXray(ferry, "as backed up", 0.2)
    local path = backup(manager, { results = true })
    altered(path, function(dir)
        write(dir .. "/results/2.lua", "return " .. dump({ v = 1, path = orchard, parts = {} }))
        write(dir .. "/results/3.lua", "return " .. dump({ v = 1, path = lantern, parts = {} }))
        write(dir .. "/books.json", '{"' .. ferry .. '":{},"' .. orchard .. '":{},"' .. lantern .. '":{}}')
    end)
    -- (checkpoints built ahead, none of them shown yet)
    assert(ActionCache.saveXrayLadder(orchard, { version("first", 0.2, 1), version("second", 0.4, 2) }))
    setXray(ferry, "since then", 0.4)
    BookStore.settings(orchard):saveSettings({ [AUTO] = "on", [PROMOTION] = "installed" })
    -- (and one whose X-Ray shows, and is updated by itself: with the X-Ray gone, that is off)
    setXray(lantern, "of the lantern", 0.3)
    BookStore.settings(lantern):saveSettings({ [AUTO] = "on" })
    local was = state()
    local point = good(restore(manager, path, { point = true, kinds = { results = true } })).restore_point
    TestRunner:assertEqual(ahead(orchard), "", "Replace took them away")
    TestRunner:assertEqual(tostring(liveXray(lantern)) .. " " .. tostring(BookStore.settings(lantern):readRaw(AUTO)), "nil off")
    good(restore(manager, point, { kinds = { results = true } }))
    TestRunner:assertEqual(tostring(liveXray(lantern)) .. " " .. tostring(BookStore.settings(lantern):readRaw(AUTO)), "of the lantern on")
    TestRunner:assertEqual(ahead(orchard), "first second")
    TestRunner:assertEqual(BookStore.settings(orchard):readRaw(AUTO), "on")
    TestRunner:assertEqual(BookStore.settings(orchard):readRaw(PROMOTION), "installed")
    sameState(was, state())
end)

TestRunner:test("that there was nothing of a book is said of that file alone, never of another copy of it", function()
    local manager = fresh()
    local ferry = book("Ferry")
    saveChats(ferry, chat("c1", "a chat"))
    local path = backup(manager)
    os.remove(beside(ferry, "koassistant_chats.lua"))
    _G.G_reader_settings.data.koassistant_chat_index = {}
    local point = good(restore(manager, path, { point = true })).restore_point
    -- the file is deleted, and another copy of the book has things of its own
    local copy = D.BOOKS .. "/Read twice.epub"
    write(copy, read(ferry))
    table.insert(package.loaded["readhistory"].hist, 1, { file = copy })
    os.remove(ferry)
    saveChats(copy, chat("mine", "of the copy"))
    local result = good(restore(manager, point, {}))
    TestRunner:assertTrue(chatsOf(copy).mine, "its chat")
    TestRunner:assertEqual(#result.missing, 0, "and nobody has to look for a book there was nothing of")
end)

TestRunner:test("a domain whose file has another spelling of its name comes back", function()
    local manager = fresh()
    write(TMP .. "/plugin/domains/History.md", "# History\n")
    local path = backup(manager)
    os.remove(TMP .. "/plugin/domains/History.md")
    write(TMP .. "/plugin/domains/history.md", "# since then\n")
    good(restore(manager, path, {}))
    TestRunner:assertEqual(read(TMP .. "/plugin/domains/History.md"), "# History\n")
end)

TestRunner:test("where another edition lies at the path now, the book itself is looked for", function()
    local manager = fresh()
    local ferry = book("Ferry")
    saveChats(ferry, chat("c1", "a chat"))
    local path = backup(manager)
    local moved = D.BOOKS .. "/Sorted/Ferry.epub"
    write(moved, read(ferry))
    table.insert(package.loaded["readhistory"].hist, { file = moved })
    write(ferry, "another edition")
    os.remove(beside(ferry, "koassistant_chats.lua"))
    _G.G_reader_settings.data.koassistant_chat_index = {}
    BookSync.forgetDevice()
    good(restore(manager, path, {}))
    TestRunner:assertTrue(chatsOf(moved).c1 and not chatsOf(ferry).c1)
    -- and where it is nowhere else, the file at the path is the book: it was converted anew
    os.remove(moved)
    os.remove(beside(moved, "koassistant_chats.lua"))
    good(restore(manager, path, {}))
    TestRunner:assertTrue(chatsOf(ferry).c1)
end)

-- ── Merge takes nothing away ─────────────────────────────────────────────────

TestRunner:test("Merge leaves the reader's own files as they are, and says where the backup has another one", function()
    local manager = fresh()
    for _idx, name in ipairs({ "configuration.lua", "custom_models.lua", "custom_actions.lua" }) do
        write(TMP .. "/plugin/" .. name, "-- of the backup\nreturn {}\n")
    end
    local path = backup(manager)
    write(TMP .. "/plugin/custom_actions.lua", "-- of this device\nreturn {}\n")
    os.remove(TMP .. "/plugin/custom_models.lua")
    local result = good(restore(manager, path, { merge = true }))
    TestRunner:assertEqual(read(TMP .. "/plugin/custom_actions.lua"), "-- of this device\nreturn {}\n")
    TestRunner:assertEqual(read(TMP .. "/plugin/custom_models.lua"), "-- of the backup\nreturn {}\n", "one that is not here comes")
    TestRunner:assertEqual(table.concat(result.notes, "|"),
        "custom_actions.lua was not changed. The backup contains a different version. To use it, restore with Replace.")
end)

TestRunner:test("Merge: both sides' Ollama servers and reasoning per model, and what each says of a folder", function()
    local manager = fresh()
    local function with(endpoints, folder, reasoning)
        write(SETTINGS, "return " .. dump({ features = { ollama_endpoints = endpoints, reasoning_prefs = reasoning } }))
        FolderSettings.writeFile(TMP .. "/settings/" .. FolderSettings.FILE, { folders = { ["/b/Papers"] = folder } })
        FolderSettings.reload()
    end
    with({ active = "http://desk:11434", list = { { url = "http://desk:11434", name = "Desk" } },
        models = { ["http://desk:11434"] = "small" } }, { a = "backup", b = "backup" },
        { stance = "maximum", models = { ["xai/one"] = { state = "off" }, ["xai/two"] = { state = "on" } } })
    local path = backup(manager)
    with({ active = "http://attic:11434", list = { { url = "http://attic:11434", name = "Attic" } },
        models = { ["http://attic:11434"] = "large" } }, { b = "here", c = "here" },
        { stance = "minimal", models = { ["xai/two"] = { state = "default" }, ["xai/three"] = { state = "off" } } })
    good(restore(manager, path, { merge = true }))
    local reasoning = tableIn(SETTINGS).features.reasoning_prefs
    TestRunner:assertEqual(reasoning.stance .. " " .. reasoning.models["xai/one"].state .. " " .. reasoning.models["xai/two"].state
        .. " " .. reasoning.models["xai/three"].state, "maximum off on off")
    local held = tableIn(SETTINGS).features.ollama_endpoints
    local urls = {}
    for i, server in ipairs(held.list) do urls[i] = server.name end
    table.sort(urls)
    TestRunner:assertEqual(table.concat(urls, " "), "Attic Desk")
    TestRunner:assertEqual(held.active, "http://desk:11434", "the one in use is a setting: the backup's")
    TestRunner:assertEqual(held.models["http://attic:11434"] .. held.models["http://desk:11434"], "largesmall")
    local folder = FolderSettings.readFile(TMP .. "/settings/" .. FolderSettings.FILE).folders["/b/Papers"]
    TestRunner:assertEqual(folder.a .. " " .. folder.b .. " " .. folder.c, "backup backup here")
end)

TestRunner:test("Merge: checkpoints built ahead on both sides, none is lost", function()
    local manager = fresh()
    local ferry = book("Ferry")
    assert(ActionCache.saveXrayLadder(ferry, { version("b1", 0.1, 1), version("b2", 0.2, 2), version("b3", 0.3, 3) }))
    local path = backup(manager)
    assert(ActionCache.saveXrayLadder(ferry, { version("m2", 0.2, 12), version("m5", 0.5, 15) }))
    good(restore(manager, path, { merge = true }))
    TestRunner:assertEqual(ahead(ferry), "b1 b2 b3 m5")
end)

-- ── A backup that does not have everything says so ───────────────────────────

TestRunner:test("a chat file that is torn: KOReader's last whole copy of it is what the backup has", function()
    local manager = fresh()
    local ferry, orchard = book("Ferry"), book("Orchard")
    saveChats(ferry, chat("c1", "whole"))
    os.rename(beside(ferry, "koassistant_chats.lua"), beside(ferry, "koassistant_chats.lua.old"))
    write(beside(ferry, "koassistant_chats.lua"), "return { [\"chats\"] = { cut")
    saveChats(orchard, chat("c1", "whole"))
    write(beside(orchard, "koassistant_chats.lua"), "return { [\"chats\"] = { cut")
    local made = good(manager:createBackup({ kinds = ALL }))
    TestRunner:assertEqual(table.concat(made.left_out, " "), "Orchard.epub")
    altered(made.backup_path, function(dir)
        TestRunner:assertTrue(read(dir .. "/koassistant_chats.json"):find("whole", 1, true))
    end)
    -- the sync is stricter: what it cannot read there it leaves alone
    TestRunner:assertEqual(BookSync.store(ferry, "chats", { parts = {} }, {}).read(), nil)
end)

TestRunner:test("the groups' file is torn: the last whole copy, or they are named; the other items are in the backup", function()
    local manager = fresh()
    local held = "return " .. dump({ book_groups = { version = 1, groups = { { id = "g1", name = "Series", books = {} } } } })
    write(GROUPS .. ".old", held)
    write(GROUPS, "return { cut")
    restarted()
    local made = good(manager:createBackup({ kinds = ALL }))
    TestRunner:assertEqual(#made.left_out .. " " .. made.counts.groups, "0 1")
    altered(made.backup_path, function(dir) TestRunner:assertEqual(read(dir .. "/settings/koassistant_book_groups.lua"), held) end)
    write(GROUPS .. ".old", "return { cut too")
    restarted()
    made = good(manager:createBackup({ kinds = ALL }))
    TestRunner:assertEqual(table.concat(made.left_out, " "), "koassistant_book_groups.lua")
    write(GROUPS, held)
    os.remove(GROUPS .. ".old")
    restarted()
    good(restore(manager, made.backup_path, {}))
    TestRunner:assertEqual(#BookGroups.all(), 1, "what a backup could not read is not taken for deleted")
end)

TestRunner:test("what could not go into the restore point is said with the restore", function()
    local manager = fresh()
    local ferry = book("Ferry")
    saveChats(ferry, chat("c1", "a chat"))
    local path = backup(manager)
    write(beside(ferry, "koassistant_chats.lua"), "return { [\"chats\"] = { cut")
    local result = good(restore(manager, path, { point = true }))
    TestRunner:assertEqual(chatsOf(ferry).c1.messages[1].content, "a chat")
    TestRunner:assertEqual(table.concat(result.notes, "|"),
        "The previous data of Ferry.epub could not be read and is not in the restore point.")
end)

TestRunner:test("a book whose file is away now, with things saved for it, is named", function()
    local manager = fresh()
    local ferry, orchard = book("Ferry"), book("Orchard")
    saveChats(ferry, chat("c1", "a chat"))
    setXray(orchard, "an X-Ray", 0.2)
    book("Never used here")
    os.rename(D.BOOKS, TMP .. "/taken out")
    local made = good(manager:createBackup({ kinds = ALL }))
    TestRunner:assertEqual(table.concat(made.left_out, " "), "Ferry.epub Orchard.epub")
    -- its name says so too (all that is known of one in a cloud), and it names them later as well
    TestRunner:assertTrue(manager:told(made.backup_name).incomplete, made.backup_name)
    TestRunner:assertEqual(table.concat(manager:validateBackup(made.backup_path).manifest.left_out, " "), "Ferry.epub Orchard.epub")
    local auto = good(manager:createBackup({ kinds = ALL, auto = true }))
    TestRunner:assertTrue(manager:told(auto.backup_name).incomplete and manager:told(auto.backup_name).auto, auto.backup_name)
    local without = good(manager:createBackup({ kinds = { settings = true, api_keys = true } }))
    TestRunner:assertEqual(#without.left_out .. tostring(manager:told(without.backup_name).incomplete), "0false",
        "a backup that has nothing of books does not speak of them")
    -- the card is in again, and the one book was deleted, what was beside it too
    os.rename(TMP .. "/taken out", D.BOOKS)
    os.remove(orchard)
    sh('rm -r "%s"', beside(orchard, ""))
    TestRunner:assertEqual(#good(manager:createBackup({ kinds = ALL })).left_out, 0, "nothing is left of that one")
    os.remove(ferry)
    TestRunner:assertEqual(table.concat(good(manager:createBackup({ kinds = ALL })).left_out, " "), "Ferry.epub", "of this one its chat")
end)

-- ── A clock that was wrong ───────────────────────────────────────────────────

TestRunner:test("a restore point made while the clock was wrong is not taken for an old one", function()
    local manager = fresh()
    local path = backup(manager)
    local point = good(restore(manager, path, { point = true })).restore_point
    local day = 86400
    local function points(...)
        for _idx, held in ipairs(manager:listBackups()) do
            if held.is_restore_point then os.remove(held.path) end
        end
        for _idx, date in ipairs({ ... }) do
            write(BACKUPS .. "/koassistant_restore_point_" .. date .. "_101010.koa", read(path))
        end
        manager:cleanupOldRestorePoints()
        local left = {}
        for _idx, held in ipairs(manager:listBackups()) do
            if held.is_restore_point then left[#left + 1] = held.name:match("_(%d%d%d%d%d%d%d%d)_") end
        end
        return table.concat(left, " ")
    end
    local function ago(days) return os.date("%Y%m%d", os.time() - days * day) end
    TestRunner:assertTrue(point and #points() == 0)
    TestRunner:assertEqual(points(ago(1), ago(9), ago(12)), ago(1), "the ones older than a week go")
    TestRunner:assertEqual(points(ago(9), ago(12)), ago(9), "not the last one there is")
    TestRunner:assertEqual(points(ago(1), "19700101", "20100101"), ago(1) .. " 20100101 19700101", "a date before there was a plugin")
end)

TestRunner:test("the clock was set back: neither the lock nor what a run left behind stays for that", function()
    local manager = fresh()
    TestRunner:assertTrue(manager:_acquireLock())
    TestRunner:assertEqual((manager:_acquireLock()), false)
    local ahead_of_time = os.time() + 90 * 86400
    lfs.touch(BACKUPS .. "/.backup_lock", ahead_of_time, ahead_of_time)
    write(BACKUPS .. "/.temp_1_1/file", "x")
    lfs.touch(BACKUPS .. "/.temp_1_1", ahead_of_time, ahead_of_time)
    good(BackupManager:new():createBackup({ kinds = ALL }))
    TestRunner:assertEqual(leftBehind(), "")
end)

D.leave()
TestRunner:summary()
return TestRunner.failed == 0
