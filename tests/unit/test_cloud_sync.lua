--[[
Unit tests: koassistant/storage/cloud_sync.lua (sync between devices, B506): one
sync over this device's books, with a folder in memory and simple stores.

- a sync with nothing new asks for the list of the books and nothing else
- the list is a hint: missing, damaged or behind, the next sync puts it right
- a stop, a connection that goes, one file that fails: what was done stays done,
  the rest comes the next time, and the reader is told in words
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

TestRunner:test("a first sync, another device's, and one with nothing new", function()
    local cloud, a = newCloud(), newDevice(twoBooks())
    local b = newDevice({ ["/b/one"] = {}, ["/b/three"] = { c3 = "w" } })
    local r = sync(a, cloud)
    TestRunner:assertEqual(r.went.chat, 3)
    TestRunner:assertEqual(r.books .. " " .. r.here, "2 2", "the chats that are no book's are no book")
    TestRunner:assertEqual(list(cloud).one.title, "Book one")
    r = sync(b, cloud)
    TestRunner:assertEqual(r.came.chat .. " " .. r.went.chat, "1 1")
    TestRunner:assertEqual(b.books["/b/one"].c1, "x")
    TestRunner:assertEqual(r.books .. " " .. r.here, "3 2")
    TestRunner:assertTrue(r.changed["/b/one"] and not r.changed["/b/three"], "where something came")
    r = sync(b, cloud)
    TestRunner:assertEqual(table.concat(cloud.asked, ","), "get " .. LIST)
    TestRunner:assertEqual(CloudSync.words(r), "Nothing new, here or in the cloud folder.")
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
    TestRunner:assertEqual(CloudSync.words(r), "Stopped. What was synced until then stays, the rest follows next time.\n\nSent to the cloud folder:\n• Chats: 1")
    r = sync(a, cloud)
    TestRunner:assertEqual(r.went.chat, 2)
end)

TestRunner:test("a connection that goes ends the sync; the next one sends the rest", function()
    local cloud, a = newCloud(), newDevice(twoBooks())
    cloud.fail = function() return #cloud.asked > 3 and "unreached" or nil end
    local r = sync(a, cloud)
    TestRunner:assertEqual(r.why, "unreached")
    TestRunner:assertEqual(#r.failed, 0)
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
    TestRunner:assertEqual(CloudSync.words(r),
        "Sent to the cloud folder:\n• Chats: 2\n\nNot synced:\n• Book one: The cloud does not take a file that large.")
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
    TestRunner:assertEqual(CloudSync.words(sync(a, cloud)), "Deleted in the cloud folder, as here:\n• Chats: 1")
    TestRunner:assertEqual(CloudSync.words(sync(b, cloud)), "Deleted here, as on another device:\n• Chats: 1")
    TestRunner:assertEqual(next(b.books["/b/one"]), nil)
end)

for _idx, name in ipairs(NAMES) do package.loaded[name] = saved[name] end

TestRunner:summary()
return TestRunner.failed == 0
