--[[
Unit tests: koassistant/storage/cloud_sync.lua (sync between devices, B506): one
sync over this device's books, with a folder in memory and simple stores.

- a sync with nothing new asks for the list of the books and nothing else
- the list is a hint: missing, damaged or behind, the next sync puts it right
- a stop, a connection that goes, one file that fails: what was done stays done,
  the rest comes the next time, and the reader is told in words
- how things stand, for the tile and the row Sync Now: synced, what is not, what is wrong
- what the kinds of servers answer: each has its words, and what every book would
  meet ends the sync at once

(KOReader's own Cloud storage, the windows and two whole devices: tests/scenarios/s75.)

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

local NAMES = { "ffi/sha2", "dump", "koassistant.storage.sync_join", "koassistant.storage.book_sync",
    "koassistant.storage.cloud_sync" }
local saved = {}
for _idx, name in ipairs(NAMES) do saved[name], package.loaded[name] = package.loaded[name], nil end
package.loaded["ffi/sha2"] = { md5 = function(s)
    local a, b = 7, 11
    for i = 1, #s do
        a = (a * 31 + s:byte(i)) % 4294967291
        b = (b * 131 + s:byte(i)) % 4294967279
    end
    return string.format("%08x%08x%016x", a, b, #s)
end }
local function dump(v)
    if type(v) == "table" then
        local out = {}
        for k, x in pairs(v) do out[#out + 1] = "[" .. dump(k) .. "]=" .. dump(x) end
        return "{" .. table.concat(out, ",") .. "}"
    end
    return type(v) == "string" and string.format("%q", v) or tostring(v)
end
package.loaded["dump"] = dump
local SyncJoin = require("koassistant.storage.sync_join")

-- A device's books: { [path] = { [id] = text } }, one part each
local here
local BookSync = { GENERAL = "__GENERAL_CHATS__", LIBRARY = "__LIBRARY_CHATS__" }
function BookSync.device() return here end
function BookSync.codeOf(path)
    local code = path == BookSync.GENERAL and "general" or path:match("([^/]+)$")
    here.codes[path] = path ~= BookSync.GENERAL and { code } or nil
    return code
end
function BookSync.nameOf(path) return path ~= BookSync.GENERAL and "Book " .. path:match("([^/]+)$") or nil end
function BookSync.memoryOf(path) here.memory[path] = here.memory[path] or { parts = {} }; return here.memory[path] end
function BookSync.saveMemory() end
function BookSync.thing() return "chat" end
function BookSync.pending(path, memory, marks)
    local known = memory.parts.chats or {}
    local changed = SyncJoin.fingerprint(here.books[path]) ~= known.stamp or (marks or {}).chats ~= known.mark
    return changed and { "chats" } or {}
end
function BookSync.isBehind(path, memory)
    return SyncJoin.fingerprint(here.books[path]) ~= (memory.parts.chats or {}).stamp
end
function BookSync.store(path, _part, memory)
    local known = memory.parts.chats
    return {
        memory = known and known.mark and known or nil,
        how = { print = function(_id, r) return SyncJoin.fingerprint(r) end, settle = function(_id, a) return a end },
        read = function()
            local out = {}
            for id, text in pairs(here.books[path]) do out[id] = { text = text } end
            return out
        end,
        apply = function(changes)
            for id, r in pairs(changes) do here.books[path][id] = r and r.text or nil end
            return true
        end,
        remember = function(mark, held)
            memory.parts.chats = { mark = mark, stamp = SyncJoin.fingerprint(here.books[path]), held = held }
        end,
    }
end
package.loaded["koassistant.storage.book_sync"] = BookSync
local CloudSync = require("koassistant.storage.cloud_sync")

local TestRunner = require("test_runner"):new()
print("")
print("  [sync between devices: one sync]")

local LIST = "koassistant_books.lua"
local function newCloud()
    local cloud = { files = {}, asked = {} }
    cloud.door = {
        get = function(name)
            cloud.asked[#cloud.asked + 1] = "get " .. name
            local why = cloud.fail and cloud.fail("get", name)
            if why then return nil, why end
            local file = cloud.files[name]
            if not file then return "absent" end
            return "there", file.text, file.tag
        end,
        put = function(name, text)
            cloud.asked[#cloud.asked + 1] = "put " .. name
            local why = cloud.fail and cloud.fail("put", name)
            if why then return nil, why end
            cloud.n = (cloud.n or 0) + 1
            cloud.files[name] = { text = text, tag = "t" .. cloud.n }
            return "done"
        end,
    }
    return cloud
end
local function newDevice(books) return { codes = {}, memory = {}, books = books } end
local function sync(device, cloud, pause)
    here = device
    cloud.asked = {}
    local paths = {}
    for path in pairs(device.books) do paths[#paths + 1] = path end
    table.sort(paths)
    return CloudSync.run({ door = cloud.door, paths = paths, epoch = "e", features = {}, pause = pause or function() return true end })
end
local function list(cloud) return assert(SyncJoin.decode(cloud.files[LIST].text)).books end
local function twoBooks() return { ["/a/one"] = { c1 = "x" }, ["/a/two"] = { c2 = "y" }, [BookSync.GENERAL] = { g = "z" } } end
-- What is still to be synced after one: "one two", "-" for a sync that did not look at every book
local function waits(report)
    local out = {}
    for path, does in pairs(report.waits or {}) do
        if does then out[#out + 1] = path:match("([^/]+)$") end
    end
    table.sort(out)
    return (report.looked and "" or "- ") .. table.concat(out, " ")
end

TestRunner:test("a first sync, another device's, and one with nothing new", function()
    local cloud, a = newCloud(), newDevice(twoBooks())
    local b = newDevice({ ["/b/one"] = {}, ["/b/three"] = { c3 = "w" } })
    local r = sync(a, cloud)
    TestRunner:assertEqual(r.went.chat, 3)
    TestRunner:assertEqual(r.books .. " " .. r.here, "2 2", "the chats that are no book's are no book")
    TestRunner:assertEqual(waits(r), "")
    TestRunner:assertEqual(list(cloud).one.title, "Book one")
    r = sync(b, cloud)
    TestRunner:assertEqual(r.came.chat .. " " .. r.went.chat, "1 1")
    TestRunner:assertEqual(b.books["/b/one"].c1, "x")
    TestRunner:assertEqual(r.books .. " " .. r.here, "3 2")
    TestRunner:assertTrue(r.changed["/b/one"] and not r.changed["/b/three"], "where something came")
    r = sync(b, cloud)
    TestRunner:assertEqual(table.concat(cloud.asked, ","), "get " .. LIST)
    TestRunner:assertEqual(CloudSync.words(r), "Nothing to sync: there are no changes on this device or in the cloud folder.")
end)

TestRunner:test("the list missing, damaged or behind: put right, nothing deleted", function()
    local cloud, a, b = newCloud(), newDevice(twoBooks()), newDevice({ ["/b/one"] = {}, ["/b/two"] = {} })
    sync(a, cloud); sync(b, cloud)
    local whole = SyncJoin.fingerprint(list(cloud))
    for _i, broken in ipairs({ "missing", "damaged", "behind" }) do
        if broken == "missing" then
            cloud.files[LIST] = nil
        elseif broken == "damaged" then
            cloud.files[LIST].text = cloud.files[LIST].text:sub(1, 40)
        else
            local books = list(cloud)
            books.one.parts.chats = "a mark from long ago"
            cloud.files[LIST].text = SyncJoin.encode({ books = books })
        end
        local r = sync(a, cloud)
        TestRunner:assertEqual(r.why, nil)
        TestRunner:assertEqual(next(r.gone) or next(r.removed), nil, broken)
        TestRunner:assertEqual(SyncJoin.fingerprint(list(cloud)), whole, broken)
    end
end)

TestRunner:test("stopped by the reader: what was done stays, the next sync does the rest", function()
    local cloud, a = newCloud(), newDevice(twoBooks())
    local r = sync(a, cloud, function(line) return line == nil or line:sub(1, 1) == "1" end)
    TestRunner:assertEqual(r.stopped, true)
    TestRunner:assertEqual(r.went.chat, 1)
    local n = 0
    for _code in pairs(list(cloud)) do n = n + 1 end
    TestRunner:assertEqual(n, 1, "the list says what is there")
    TestRunner:assertEqual(CloudSync.words(r), "Sync cancelled. The remaining items will be synced next time.\n\nUploaded to the cloud folder:\n• Chats: 1")
    TestRunner:assertEqual(waits(r), "__GENERAL_CHATS__ two")
    r = sync(a, cloud)
    TestRunner:assertEqual(r.went.chat, 2)
    TestRunner:assertEqual(waits(r), "")
    r = sync(a, cloud, function() return false end)
    TestRunner:assertEqual(waits(r), "- ", "stopped before it had looked at a book: nothing is known")
end)

TestRunner:test("a connection that goes ends the sync; the next one sends the rest", function()
    local cloud, a = newCloud(), newDevice(twoBooks())
    cloud.fail = function() return #cloud.asked > 3 and "unreached" or nil end
    local r = sync(a, cloud)
    TestRunner:assertEqual(r.why, "unreached")
    TestRunner:assertEqual(#r.failed, 0)
    TestRunner:assertTrue(waits(r):find("two", 1, true) ~= nil, "what did not go: " .. waits(r))
    TestRunner:assertTrue(CloudSync.words(r):find("could not be reached", 1, true))
    cloud.fail = nil
    r = sync(a, cloud)
    TestRunner:assertEqual(r.why, nil)
    TestRunner:assertTrue(cloud.files["koassistant_one_chats.lua"] and cloud.files["koassistant_two_chats.lua"], "both are there")
    TestRunner:assertTrue(list(cloud).one and list(cloud).two and list(cloud).general, "and in the list")
end)

TestRunner:test("one file the cloud does not take: the other books go on, and the reader is told which", function()
    local cloud, a = newCloud(), newDevice(twoBooks())
    cloud.fail = function(way, name) return way == "put" and name:find("_one_") and "too_large" or nil end
    local r = sync(a, cloud)
    TestRunner:assertEqual(r.why, nil)
    TestRunner:assertEqual(r.went.chat, 2)
    TestRunner:assertEqual(waits(r), "one")
    TestRunner:assertEqual(CloudSync.words(r),
        "Uploaded to the cloud folder:\n• Chats: 2\n\nNot synced:\n• Book one: The cloud server does not accept a file of this size.")
    -- a small answer that still comes tells a slow file from a lost connection
    cloud.fail = function(way, name) return way == "put" and name:find("_one_") and "unreached" or nil end
    r = sync(a, cloud)
    TestRunner:assertEqual(r.why, nil)
    TestRunner:assertEqual(r.failed[1] and r.failed[1].why, "broke_off")
end)

TestRunner:test("a server's answer has its words, an FTP server's too; what every book would meet ends the sync", function()
    -- (as Apache 2.4, SabreDAV 4.7 and vsftpd 3.0 answer; 429 is Koofr's after some wrong passwords)
    for _idx, c in ipairs({
        { 401, false, "refused" }, { 401, true, "refused" }, { 403, false, "refused" },
        { 530, false, "refused" }, { 530, true, "refused" },
        { 403, true, "no_folder" }, { 409, true, "no_folder" }, { 550, true, "no_folder" }, { 553, true, "no_folder" },
        { 507, true, "full" }, { 552, true, "full" }, { 452, true, "full" }, { 413, true, "too_large" },
        { 429, false, "pause" }, { 429, true, "pause" }, { 423, true, "busy" }, { 421, false, "busy" },
        { false, false, "unreached" }, { 500, true, "answered 500" },
    }) do
        local why = CloudSync._reasonOf(c[1] or nil, c[2])
        TestRunner:assertEqual(why, c[3], tostring(c[1]) .. (c[2] and " to an upload" or ""))
        TestRunner:assertFalse(CloudSync.reason(why):find("crash.log", 1, true) ~= nil, "has its words: " .. why)
    end
    for _idx, why in ipairs({ "refused", "no_folder", "full", "pause" }) do
        local cloud = newCloud()
        cloud.fail = function(way) return (why == "refused" or why == "pause" or way == "put") and why or nil end
        local r = sync(newDevice(twoBooks()), cloud)
        TestRunner:assertEqual(r.why, why)
        TestRunner:assertEqual(#r.failed, 0, why .. ": one word for all books")
        TestRunner:assertTrue(#cloud.asked <= 5, why .. ": the other books are not tried, " .. #cloud.asked)
    end
end)

TestRunner:test("deleted here: gone from the folder and from the other device, and said on both", function()
    local cloud, a, b = newCloud(), newDevice(twoBooks()), newDevice({ ["/b/one"] = {} })
    sync(a, cloud); sync(b, cloud)
    a.books["/a/one"].c1 = nil
    TestRunner:assertEqual(CloudSync.words(sync(a, cloud)), "Deleted in the cloud folder:\n• Chats: 1")
    TestRunner:assertEqual(CloudSync.words(sync(b, cloud)), "Deleted on this device (deleted on another one before):\n• Chats: 1")
    TestRunner:assertEqual(next(b.books["/b/one"]), nil)
end)

TestRunner:test("how things stand: a sign on Sync Now, and the same in words", function()
    local waiting = {}
    BookSync.waiting = function() return waiting end
    local kept = package.loaded["datetime"]
    package.loaded["datetime"] = { secondsToDateTime = function(time) return "at " .. time end }
    here = newDevice({})
    local function says(label, words)
        TestRunner:assertEqual(CloudSync.syncLabel(), label)
        TestRunner:assertEqual(CloudSync.stateWords(), words, label)
    end
    says("Sync Now", "No cloud folder has been chosen yet.")
    here.folder = { backups_only = true, last = { time = 5 } }
    says("Sync Now", "Used for backups only. This device does not sync.")
    here.folder = {}
    says("Sync Now", "This device has not been synced yet.")
    here.folder.last = { time = 5 }
    says("Sync Now", "Last sync: at 5")  -- (a book by itself, or one that was stopped early)
    here.folder.whole = true
    says("Sync Now ✓", "Last sync: at 5\nEverything on this device is synced.")
    waiting = { BookSync.GENERAL, "/a/one" }
    says("Sync Now (2)", "Last sync: at 5\nNot synced yet: General chats, Book one")
    waiting[3], waiting[4] = "/a/two", "/a/three"
    says("Sync Now (4)", "Last sync: at 5\nNot synced yet: General chats, Book one, 2 more")
    here.folder.trouble = "full"
    says("Sync Now ⚠", "Last sync: at 5\nThe last attempt failed: There is no free space left in the cloud.")
    package.loaded["datetime"] = kept
end)

TestRunner:test("a folder for the backups alone: nothing is synced through it, and turning the sync off leaves it for them", function()
    here = newDevice({})
    local writes = 0
    BookSync.saveDevice = function() writes = writes + 1 end
    TestRunner:assertEqual(tostring(CloudSync.removeFolder()) .. writes, "false0", "a device that never had one gets no file for it")
    package.loaded["util"] = package.loaded["util"] or {}
    local was = package.loaded["util"].urlDecode
    package.loaded["util"].urlDecode = function(s) return s end
    CloudSync.setFolder({ name = "My Cloud", type = "webdav", address = "https://a", username = "me", url = "/KOA/" }, true)
    TestRunner:assertEqual(CloudSync.folder(), nil)
    TestRunner:assertEqual(CloudSync.anyFolder().url, "/KOA")
    TestRunner:assertEqual(CloudSync.label(), "Cloud Folder: My Cloud /KOA (backups only)")
    TestRunner:assertEqual(CloudSync.deleteNote() .. CloudSync.clearNote(), "", "no other device loses anything")
    TestRunner:assertFalse(CloudSync.turnOff(), "there was no sync")
    CloudSync.setFolder({ name = "My Cloud", type = "webdav", address = "https://a", username = "me", url = "/KOA" })
    TestRunner:assertEqual(CloudSync.label(), "Cloud Folder: My Cloud /KOA")
    TestRunner:assertTrue(CloudSync.folder() == CloudSync.anyFolder())
    TestRunner:assertTrue(CloudSync.turnOff())
    TestRunner:assertEqual(CloudSync.folder(), nil)
    TestRunner:assertEqual(CloudSync.folderName(), "My Cloud /KOA")
    -- a backup that waits was meant for this folder: with API keys the reader agreed to it for no other one
    CloudSync.anyFolder().backups = { ["a.koa"] = 0 }
    CloudSync.setFolder({ name = "Renamed", type = "webdav", address = "https://a", username = "me", url = "/KOA" }, true)
    TestRunner:assertEqual(CloudSync.anyFolder().backups["a.koa"], 0, "the same folder chosen again")
    for _idx, server in ipairs({ { type = "webdav", address = "https://a", username = "me", url = "/Family" },
            { type = "webdav", address = "https://a", username = "you", url = "/Family" } }) do
        CloudSync.setFolder(server, true)
        TestRunner:assertEqual(CloudSync.anyFolder().backups, nil, server.username .. server.url)
        CloudSync.anyFolder().backups = { ["a.koa"] = 0 }
    end
    writes = 0
    TestRunner:assertFalse(CloudSync.removeFolder(), "it did not sync any more")
    TestRunner:assertEqual(tostring(CloudSync.anyFolder()) .. writes, "nil1")
    package.loaded["util"].urlDecode = was
end)

-- ── The way to the backups ───────────────────────────────────────────────────

local BACKUPS = "/KOA/koassistant_backups"

-- KOReader's functions for a cloud that is a table: files = { [path] = size }; `put`, `get`,
-- `list` = what goes wrong. `kind` = as another kind of cloud does it: "ftp" (no length is told;
-- the sizes are asked one by one, `sizes` = "refused" or "counted" as text, or "none"; a folder
-- that is not there is an empty one, or `empty` = the error for both), "dropbox" (one number for
-- all it does not take, its folders come by themselves)
local sizes = {}  -- the files on this device
local DIR = string.format("/tmp/koa_cloud_sync_%d_%d", os.time(), math.random(1, 1e9))
local network  -- { connected, online, asked = how often KOReader opened its window about Wi-Fi }
local places   -- the folders that were made
local function newServer(kind)
    local s = { type = kind or "webdav", files = {}, folders = { ["/KOA"] = true }, asked = {} }
    local function asks(way) s.asked[#s.asked + 1] = way end
    -- (as KOReader's three do it)
    function s.run(go)
        local NetworkMgr = require("ui/network/manager")
        if s.type ~= "dropbox" then
            if NetworkMgr:willRerunWhenConnected(function() s.run(go) end) then return end
            return go()
        end
        if NetworkMgr:willRerunWhenOnline(function() s.run(go) end) then return end
        asks("sign in")
        if s.on_sign_in then s.on_sign_in() end
        if not s.no_sign_in then go() end
    end
    local function filesIn(path)
        for file in pairs(s.files) do if file:match("^" .. path .. "/[^/]+$") then return true end end
        for folder in pairs(s.folders) do if folder:match("^" .. path .. "/[^/]+$") then return true end end
    end
    -- (KOReader's own way to ask an FTP server for a size: the answer is in what it calls an error)
    local function sizeOf(file, size)
        if s.type ~= "ftp" then return size end
        local _ok, said = require("socket.ftp").command({ command = "size", argument = file, check = 250, size = size, way = s.sizes })
        return tonumber(said:match("%d.* (%d.*)"))
    end
    function s.listFolder(path)
        asks("list")
        if s.type == "ftp" and s.empty and not filesIn(path) then
            require("socket.ftp").get({ error = s.empty })
            return nil
        end
        if s.type == "ftp" and s.list == nil and not s.folders[path] then return {} end
        if s.list == "none" or s.list == path or not s.folders[path] then
            if s.type == "ftp" then require("socket.ftp").get({ error = "timeout" }) end
            return nil
        end
        local out = {}
        for folder in pairs(s.folders) do
            local name = folder:match("^" .. path .. "/([^/]+)$")
            if name then out[#out + 1] = { is_folder = true, text = name .. "/", url = folder } end
        end
        for file, size in pairs(s.files) do
            local name = file:match("^" .. path .. "/([^/]+)$")
            size = name and sizeOf(file, size)
            if name and not size then
                out[#out + 1] = { is_folder = true, text = name .. "/", url = file }
            elseif name and G_reader_settings:readSetting("show_unsupported") then
                out[#out + 1] = { is_file = true, text = name, url = file, filesize = size }
            end
        end
        return out
    end
    function s.uploadFile(path, file, _etag, _over, moved)
        asks("put")
        if s.type == "ftp" then
            -- (it refuses before anything is sent)
            if not s.folders[path] then return 553 end
        else
            moved(4096)
            if not s.folders[path] and s.type ~= "dropbox" then return 409 end
        end
        if type(s.put) == "number" then return s.put end
        if s.put == "nobody" then return "connection refused" end
        moved(8192)
        local size = (s.put == "half" or s.put == "half, no list") and 2 or sizes[file]
        if s.type == "ftp" then
            -- (as text, without the word that it is none)
            local how = {}
            require("socket.ftp").put(how)
            size = how.type ~= "i" and size - 1 or size
        end
        s.files[path .. "/" .. file:match("[^/]+$")] = size
        if s.put == "half, no list" then s.list = "none" end
        if s.put then return "timeout" end
        return 200
    end
    function s.createFolder(path, name)
        asks("folder")
        if s.read_only then return nil end
        s.folders[path .. "/" .. name] = true
        return true
    end
    function s.deleteFile(path)
        asks("delete")
        if not s.files[path] then return nil end  -- (as all three of KOReader's)
        s.files[path] = nil
        return true
    end
    function s.downloadFile(path, file)
        asks("get")
        if s.get == "half" then sizes[file] = 1 return 200 end
        if s.get == "?" then return nil end  -- (an FTP server's reason that is no number is lost)
        if s.get then return s.get end
        if not s.files[path] then return 404 end
        sizes[file] = s.files[path]
        if path == "/KOA/" .. LIST then
            local f = assert(io.open(file, "w"))
            f:write("x")
            f:close()
        end
        return 200
    end
    return s
end

local function withDoor(run, kind)
    local was = {}
    local util = package.loaded["util"]
    for name, module in pairs({
        ["libs/libkoreader-lfs"] = { attributes = function(path) return sizes[path] end, rmdir = function() end },
        ["datastorage"] = { getDataDir = function() return DIR end },
        ["util"] = { urlDecode = function(s) return s end, makePath = function(path) places[#places + 1] = path:match("[^/]+/[^/]+$") end,
            tableDeepCopy = function(t) local out = {}; for k, v in pairs(t) do out[k] = v end; return out end },
        ["socket.ftp"] = {
            put = function() end,
            get = function(how) return nil, how.error end,
            -- (as luasocket does it: several commands in a table, the answer to the last one)
            command = function(how)
                local as_text = type(how.command) ~= "table" or how.argument[1] ~= "i"
                if type(how.command) == "table" then
                    assert(how.command[1] == "type" and how.command[2] == "size" and how.check[1] == 200 and how.check[2] == 250)
                    assert(type(how.argument[2]) == "string")
                end
                if how.way == "none" then return nil, "502 Command not implemented" end
                if how.way == "refused" and as_text then return nil, "550 SIZE not allowed in ASCII mode" end
                return nil, "213 " .. (how.way == "counted" and as_text and how.size + 2 or how.size)
            end,
        },
        ["ui/network/manager"] = {
            isConnected = function() return network.connected end, isOnline = function() return network.online end,
            willRerunWhenConnected = function(_s, again)
                if network.connected then return false end
                network.asked, network.again = network.asked + 1, again
                return true
            end,
            willRerunWhenOnline = function(_s, again)
                if network.online then return false end
                network.asked, network.again = network.asked + 1, again
                return true
            end,
        },
    }) do was[name], package.loaded[name] = package.loaded[name] or false, module end
    network = { connected = true, online = true, asked = 0 }
    local settings, stored = rawget(_G, "G_reader_settings"), {}
    _G.G_reader_settings = { readSetting = function(_s, key) return stored[key] end, saveSetting = function(_s, key, v) stored[key] = v end }
    here, sizes = newDevice({}), {}
    os.execute(string.format('mkdir -p "%s/koassistant_backups/.temp_look.read"', DIR))
    places = {}
    local account = { name = "My Cloud", type = kind or "webdav", address = "https://a", username = "me", url = "/KOA" }
    CloudSync.setFolder(account, true)
    local server = newServer(kind)
    local cloudstorage = { loadSettings = function() end, servers = { account }, providers = { [account.type] = server } }
    local ok, err = pcall(function()
        CloudSync.forBackups({ ui = { cloudstorage = cloudstorage } }, false,
            function(door) run(door, server, cloudstorage) end, function(why) error(why) end)
        TestRunner:assertEqual(stored.show_unsupported, nil, "KOReader's own setting is as it was")
    end)
    _G.G_reader_settings = settings
    os.execute(string.format('rm -rf "%s"', DIR))
    for name, module in pairs(was) do package.loaded[name] = module or nil end
    package.loaded["util"] = util
    if not ok then error(err, 0) end
end
local function told(answer, why) return tostring(answer) .. " " .. tostring(why) end
-- As cloud_backup.lua does it: first what is there, then the file
local function putOne(door, file, moved, not_ours)
    local list, why = door.list()
    if not list then return nil, why end
    local there
    for _idx, item in ipairs(list) do if item.name == file:match("[^/]+$") then there = item end end
    return door.put(file, there, not not_ours, moved)
end

TestRunner:test("the backups' folder: an empty list before there is one, made by the first upload, and in it only backups", function()
    withDoor(function(door, server)
        TestRunner:assertEqual(#door.list(), 0)
        sizes["/here/a.koa"], server.asked = 7, {}
        -- (it says when it begins, before anything of it can be there)
        local function moved(bytes) if bytes == 0 then server.asked[#server.asked + 1] = "begins" end end
        TestRunner:assertTrue(putOne(door, "/here/a.koa", moved))
        TestRunner:assertEqual(table.concat(server.asked, " ") .. " " .. server.files[BACKUPS .. "/a.koa"], "list list folder begins put 7",
            "and sent once")
        server.asked = {}
        TestRunner:assertEqual(told(putOne(door, "/here/a.koa", moved)) .. " " .. table.concat(server.asked, " "), "true nil list", "there already: not sent again")
        server.files[BACKUPS .. "/The Ferry.epub"], server.files[BACKUPS .. "/.temp_1.koa"], server.files["/KOA/b.koa"] = 1, 1, 1
        local list = door.list()
        TestRunner:assertEqual(#list .. " " .. list[1].name .. " " .. list[1].size .. " " .. list[1].url, "1 a.koa 7 " .. BACKUPS .. "/a.koa")
        TestRunner:assertTrue(door.delete(list[1]))
        TestRunner:assertEqual(server.files[BACKUPS .. "/a.koa"], nil)
    end)
end)

TestRunner:test("no list: why, though KOReader's says nothing of it", function()
    withDoor(function(door, server)
        server.list = "none"
        -- (what a small file in the folder answers says it)
        for _idx, c in ipairs({ { "timeout", "unreached" }, { 401, "refused" }, { 429, "pause" }, { 404, "no_folder" } }) do
            server.get = c[1]
            TestRunner:assertEqual(told(door.list()), "nil " .. c[2], tostring(c[1]))
        end
        TestRunner:assertEqual(#places .. places[1], "4koassistant_backups/.temp_look.read", "a sync that runs just then has its own")
        server.get, server.files["/KOA/" .. LIST] = nil, 1
        TestRunner:assertEqual(told(door.list()), "nil broke_off", "the folder is there")
        server.folders[BACKUPS], server.list = true, BACKUPS
        TestRunner:assertEqual(told(door.list()), "nil broke_off", "it is there, and does not say what is in it")
    end)
end)

TestRunner:test("an upload without an answer: there whole, or taken away again", function()
    withDoor(function(door, server)
        server.folders[BACKUPS] = true
        server.files[BACKUPS .. "/other.koa"] = 5
        sizes["/here/a.koa"] = 7
        local function files()
            local out = {}
            for path, size in pairs(server.files) do out[#out + 1] = path:match("[^/]+$") .. "=" .. size end
            table.sort(out)
            return table.concat(out, " ")
        end
        local function put(way)
            server.files[BACKUPS .. "/a.koa"], server.put, server.asked = nil, way, {}
            local ok, why, sent = putOne(door, "/here/a.koa")
            return tostring(ok) .. " " .. tostring(why) .. " " .. tostring(sent) .. " " .. files()
        end
        TestRunner:assertEqual(put("late"), "true nil nil a.koa=7 other.koa=5", "the answer was late")
        -- (the list answers: the connection is there, and this file was too much for it)
        TestRunner:assertEqual(put("half"), "nil broke_off true other.koa=5", "half of it")
        TestRunner:assertEqual(put("half, no list"), "nil unreached true a.koa=2 other.koa=5", "half of it, and then no connection: it is still there")
        server.list = nil
        for code, why in pairs({ [507] = "full", [413] = "too_large" }) do
            TestRunner:assertEqual(put(code), "nil " .. why .. " true other.koa=5")
        end
        -- What says no to a list is not sent a file at all
        for code, why in pairs({ [401] = "refused", [429] = "pause", timeout = "unreached", [404] = "no_folder" }) do
            server.list, server.get = "none", code
            TestRunner:assertEqual(put() .. " " .. table.concat(server.asked, " "), "nil " .. why .. " nil other.koa=5 list list get")
        end
        server.list, server.get = nil, nil
        TestRunner:assertEqual(told(putOne(door, "/here/gone.koa")), "nil unreadable_here", "deleted on this device meanwhile")
        server.folders[BACKUPS], server.read_only = nil, true
        TestRunner:assertEqual(put() .. " " .. table.concat(server.asked, " "), "nil no_folder nil other.koa=5 list list folder", "a folder that is read-only")
    end)
end)

TestRunner:test("an FTP server: a file goes there as it is, and what arrived is looked at", function()
    withDoor(function(door, server)
        sizes["/here/a.koa"] = 7
        TestRunner:assertEqual(#door.list(), 0)
        server.asked = {}
        -- (it lists a folder that is not there as an empty one)
        TestRunner:assertEqual(told(putOne(door, "/here/a.koa")) .. " " .. table.concat(server.asked, " ") .. " " .. server.files[BACKUPS .. "/a.koa"],
            "true nil list put folder put list 7")
        local ftp = package.loaded["socket.ftp"]
        local put, command, get = ftp.put, ftp.command, ftp.get
        server.files = {}
        TestRunner:assertEqual(told(putOne(door, "/here/a.koa")), "true nil")
        TestRunner:assertTrue(ftp.put == put and ftp.command == command and ftp.get == get, "KOReader's own functions are back")
        -- one that says no size as long as it takes everything for text, and one that counts the
        -- ends of lines twice then
        for _idx, way in ipairs({ "refused", "counted" }) do
            server.files, server.sizes, server.asked = {}, way, {}
            TestRunner:assertEqual(told(putOne(door, "/here/a.koa")), "true nil", way)
            TestRunner:assertEqual(door.list()[1].size, 7, way)
            TestRunner:assertEqual(told(putOne(door, "/here/a.koa")) .. " " .. table.concat(server.asked, " "), "true nil list put list list list",
                way .. ": there already")
        end
        server.sizes = nil
        -- one that takes it for text all the same
        server.files, ftp.put = {}, function(how) how.type = "a" end
        local ok, why, sent = putOne(door, "/here/a.koa")
        TestRunner:assertEqual(tostring(ok) .. " " .. why .. " " .. tostring(sent) .. " " .. tostring(server.files[BACKUPS .. "/a.koa"]), "nil damaged true nil")
        -- one that says no sizes: KOReader takes the files for folders
        ftp.put, server.sizes = put, "none"
        TestRunner:assertEqual(told(putOne(door, "/here/a.koa")), "true nil")
        server.folders[BACKUPS .. "/Books"] = true
        local list = door.list()
        TestRunner:assertEqual(#list .. " " .. list[1].name .. " " .. tostring(list[1].size) .. " " .. list[1].url, "1 a.koa nil " .. BACKUPS .. "/a.koa")
        TestRunner:assertEqual(told(door.get(list[1], "/here/1")), "true nil")
    end, "ftp")
end)

TestRunner:test("an FTP server that has an error for an empty folder: that is an empty folder", function()
    for _idx, says in ipairs({ "550 No files found", "450 No files found or invalid directory or permission problem" }) do
        withDoor(function(door, server)
            server.empty, sizes["/here/a.koa"] = says, 7
            -- nothing at all in the cloud folder, then the folder of the backups with nothing in it
            for _jdx, asked in ipairs({ "list list folder put list", "list list put list" }) do
                server.files, server.asked = {}, {}
                TestRunner:assertEqual(#door.list(), 0)
                server.asked = {}
                TestRunner:assertEqual(told(putOne(door, "/here/a.koa")) .. " " .. table.concat(server.asked, " "), "true nil " .. asked)
            end
            -- the cloud folder is gone
            server.files, server.folders, server.read_only = {}, {}, true
            TestRunner:assertEqual(told(putOne(door, "/here/a.koa")), "nil no_folder")
        end, "ftp")
    end
    -- (an error of another kind, or none at all, is no empty folder)
    for says, why in pairs({ ["425 Can't open data connection"] = "broke_off", timeout = "broke_off" }) do
        withDoor(function(door, server)
            server.folders[BACKUPS], server.empty = true, says
            TestRunner:assertEqual(told(door.list()), "nil " .. why, says)
        end, "ftp")
    end
end)

TestRunner:test("what has a backup's name there and is not this device's is not written over", function()
    withDoor(function(door, server)
        server.folders[BACKUPS], sizes["/here/a.koa"] = true, 7
        server.files[BACKUPS .. "/a.koa"] = 5
        TestRunner:assertEqual(told(putOne(door, "/here/a.koa", nil, true)) .. " " .. table.concat(server.asked, " "), "nil name_taken list")
        TestRunner:assertEqual(server.files[BACKUPS .. "/a.koa"], 5)
        sizes["/here/a.koa"] = 5
        TestRunner:assertEqual(told(putOne(door, "/here/a.koa", nil, true)), "true nil", "the same one: it is there")
        TestRunner:assertTrue(CloudSync.reason("name_taken"):find("with this name", 1, true) ~= nil)
    end)
end)

TestRunner:test("Dropbox: signs in when something is to be done, never opens a window about it, and always answers", function()
    withDoor(function(door, server, cloudstorage)
        sizes["/here/a.koa"] = 7
        TestRunner:assertEqual(#server.asked, 0, "nothing goes to the network before")
        TestRunner:assertEqual(tostring(door.open()) .. " " .. table.concat(server.asked, " "), "nil sign in")
        server.put = 409
        TestRunner:assertEqual(told(putOne(door, "/here/a.koa")), "nil not_taken", "it makes its folders itself: that is not the reason")
        server.no_sign_in = true
        TestRunner:assertEqual(door.open(), "refused")
        server.on_sign_in = function() network.online, network.connected = false, false end
        TestRunner:assertEqual(door.open(), "unreached", "the connection went away meanwhile")
        TestRunner:assertEqual(door.open() .. " " .. network.asked, "unreached 0")
        TestRunner:assertTrue(require("ui/network/manager"):willRerunWhenOnline(function() end), "KOReader's own function is back")
        -- asked for by the reader: KOReader's window about Wi-Fi, and then it goes on
        network.asked = 0
        local ways = {}
        local function ask(quiet)
            CloudSync.forBackups({ ui = { cloudstorage = cloudstorage } }, quiet, function() ways[#ways + 1] = "go" end,
                function(why) ways[#ways + 1] = why end)
        end
        ask(false)
        TestRunner:assertEqual(#ways .. " " .. network.asked, "0 1")
        network.online, network.connected = true, true
        network.again()
        network.online, network.connected = false, false
        ask(true)
        TestRunner:assertEqual(table.concat(ways, " ") .. " " .. network.asked, "go unreached 1", "and by itself without a word")
    end, "dropbox")
end)

TestRunner:test("a download counts at the size the list names", function()
    withDoor(function(door, server)
        server.files[BACKUPS .. "/a.koa"] = 7
        local item = { name = "a.koa", size = 7, url = BACKUPS .. "/a.koa" }
        TestRunner:assertEqual(told(door.get(item, "/here/1")), "true nil")
        TestRunner:assertEqual(told(door.get({ name = "a.koa", url = item.url }, "/here/2")), "true nil", "a server that names no size")
        server.get = "half"
        TestRunner:assertEqual(told(door.get(item, DIR .. "/3")), "nil broke_off")
        for code, why in pairs({ [404] = "gone", [401] = "refused", timeout = "unreached", ["?"] = "unreached" }) do
            server.get = code
            TestRunner:assertEqual(told(door.get(item, DIR .. "/4")), "nil " .. why)
        end
        TestRunner:assertEqual(io.open(DIR .. "/4"), nil, "nothing is left of it")
        -- (a folder that is not there: nothing can be written, as on a card that is full)
        for _idx, code in ipairs({ "No space left on device", "?", "half" }) do
            server.get = code
            TestRunner:assertEqual(told(door.get(item, DIR .. "/none/5")), "nil not_saved", code)
        end
    end)
end)

for _idx, name in ipairs(NAMES) do package.loaded[name] = saved[name] end

TestRunner:summary()
return TestRunner.failed == 0
