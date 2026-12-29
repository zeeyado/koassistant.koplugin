--[[
Unit tests: koassistant/storage/cloud_sync.lua (sync between devices, B506): one
sync over this device's books, with a folder in memory and simple stores.

- a sync with nothing new asks for the list of the books and nothing else
- the list is a hint: missing, damaged or behind, the next sync puts it right
- a stop, a connection that goes, one file that fails: what was done stays done,
  the rest comes the next time, and the reader is told in words
- how things stand, for the tile and the row Sync Now: synced, what is not, what is wrong
- what is synced (sync_choice.lua, B1129): a book, a kind of data or all but the chosen
  books left out on one device are left out on all, leave the cloud folder and stay on
  the devices; no lost upload and no device that knows less turns one on again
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
    "koassistant.storage.sync_choice", "koassistant.storage.book_store", "koassistant.storage.cloud_sync" }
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
local BookSync = { GENERAL = "__GENERAL_CHATS__", LIBRARY = "__LIBRARY_CHATS__", CHOICE = "__WHAT_TO_SYNC__",
    STORE_CODES = { __GENERAL_CHATS__ = "general", __LIBRARY_CHATS__ = "library" }, PARTS = { "chats" } }
local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end
function BookSync.device() return here end
function BookSync.thisDevice() return { id = here.id } end
-- What is on the disk: a book's memory by itself, all else of the sync in the device's own file
local IN_DEVICE = { "choice", "choice_changed", "picked", "known_choice", "wrote" }
function BookSync.saveDevice()
    here.disk = here.disk or { memory = {} }
    for _idx, key in ipairs(IN_DEVICE) do here.disk[key] = copy(here[key]) end
    here.disk.memory[BookSync.GENERAL] = copy(here.memory[BookSync.GENERAL])
end
function BookSync.codeOf(path)
    local code = path == BookSync.GENERAL and "general" or path:match("([^/]+)$")
    here.codes[path] = path ~= BookSync.GENERAL and { code } or nil
    return code
end
function BookSync.withTwins(path) return { path } end
function BookSync.nameOf(path) return path ~= BookSync.GENERAL and "Book " .. path:match("([^/]+)$") or nil end
function BookSync.memoryOf(path) here.memory[path] = here.memory[path] or { parts = {} }; return here.memory[path] end
function BookSync.saveMemory(path, memory)
    if path ~= BookSync.GENERAL and here.disk then here.disk.memory[path] = copy(memory) end
end
function BookSync.thing() return "chat" end
function BookSync.pending(path, memory, marks, goes)
    local known = memory.parts.chats or {}
    local changed = SyncJoin.fingerprint(here.books[path]) ~= known.stamp or (marks or {}).chats ~= known.mark
    return changed and goes("chats") and { "chats" } or {}
end
function BookSync.isBehind(path, memory, goes)
    return goes("chats") and SyncJoin.fingerprint(here.books[path]) ~= (memory.parts.chats or {}).stamp
end
function BookSync.saveWaiting(waits)
    for path, does in pairs(waits) do here.waits[path] = does end
end
function BookSync.noteDone(path, marks)
    local known, said = here.codes[path], (marks or {}).chats or "-"
    if not known or known[4] == said then return false end
    known[4] = said
    return true
end
function BookSync.store(path, _part, memory)
    local known, store = memory.parts.chats, nil
    store = {
        memory = known and known.mark and known or nil,
        -- (here.in_use: the chats of this device are open in a window)
        how = { print = function(_id, r) return SyncJoin.fingerprint(r) end, settle = function(_id, a) return a end,
            keeps = function() return here.in_use end },
        read = function()
            local out = {}
            for id, text in pairs(here.books[path]) do out[id] = { text = text } end
            return out
        end,
        apply = function(changes)
            for id, r in pairs(changes) do here.books[path][id] = r and r.text or nil end
            return true
        end,
        remember = function(mark, held, left)
            store.in_use = next(left) ~= nil
            if store.take_only then return end
            memory.parts.chats = { mark = mark, held = held,
                stamp = store.in_use and "again" or SyncJoin.fingerprint(here.books[path]) }
        end,
    }
    return store
end
package.loaded["koassistant.storage.book_sync"] = BookSync
-- What a book says of the sync (`said`), and what its folder does (`folder_says`)
local AS_ALL_BOOKS = {}
local BookStore = {}
function BookStore.globalMarker() return AS_ALL_BOOKS end
function BookStore.isGlobalMarker(v) return v == AS_ALL_BOOKS end
function BookStore.settings(path)
    local store = {}
    function store:readRaw() return here.said[path] end
    function store:folderValue() return here.folder_says[path] end
    function store:lookup()
        local v = here.said[path]
        if v == AS_ALL_BOOKS then return nil end
        if v ~= nil then return v, "own" end
        return self:folderValue()
    end
    function store:saveSetting(_key, value) here.said[path] = value end
    function store:delSetting() here.said[path] = nil end
    return store
end
package.loaded["koassistant.storage.book_store"] = BookStore
local CloudSync = require("koassistant.storage.cloud_sync")
local SyncChoice = require("koassistant.storage.sync_choice")

local TestRunner = require("test_runner"):new()
print("")
print("  [sync between devices: one sync]")

local LIST = "koassistant_books.lua"
local function newCloud()
    local cloud = { files = {}, asked = {} }
    -- (several devices at once: before each request another one may go on, see atOnce)
    local function takeTurns() if cloud.at_once then coroutine.yield() end end
    cloud.door = {
        get = function(name, open)
            takeTurns()
            cloud.asked[#cloud.asked + 1] = "get " .. name
            local why = cloud.fail and cloud.fail("get", name)
            if why then return nil, why end
            local file = cloud.files[name]
            if not file then return "absent" end
            -- (every second time it is opened where it arrives, as a child process does it)
            cloud.gets = (cloud.gets or 0) + 1
            local found = open and cloud.gets % 2 == 0 and open(file.text) or nil
            return "there", not (found and found.file) and file.text or nil, not cloud.no_tags and file.tag or nil, found
        end,
        put = function(name, text, etag)
            if type(text) == "function" then text = text() end
            takeTurns()
            cloud.asked[#cloud.asked + 1] = "put " .. name
            local why = cloud.fail and cloud.fail("put", name)
            if why then return nil, why end
            local there = cloud.files[name]
            if etag and not (there and there.tag == etag) then return "changed" end
            cloud.n = (cloud.n or 0) + 1
            cloud.files[name] = { text = text, tag = "t" .. cloud.n }
            if cloud.no_answer == name then return nil, "unreached" end
            return "done"
        end,
        delete = function(name)
            takeTurns()
            cloud.asked[#cloud.asked + 1] = "delete " .. name
            local why = cloud.fail and cloud.fail("delete", name)
            if why then return nil, why end
            cloud.files[name] = nil
            return true
        end,
    }
    return cloud
end
local device_ids = 0
local function newDevice(books)
    device_ids = device_ids + 1
    return { id = "device" .. device_ids, codes = {}, memory = {}, books = books, said = {}, folder_says = {}, picked = {} }
end
-- `device.picked`: { [path] = true or { the answer } } what the reader picked something for there
-- since its last sync, `all` = something for all books
-- `device.stopped` = the reader stops the sync, in the middle of a request too; `device.begun` =
-- what was asked before the first file of a book was
-- @param pause function|nil as job.pause; it raises "killed" where the app ends in the middle
-- @param only string|nil one of the device's books, as when it is opened
-- @return table|nil the report
local function sync(device, cloud, pause, only)
    here = device
    device.waits = {}
    if not device.disk then BookSync.saveDevice() end
    if next(device.picked) then only = nil end
    cloud.asked = {}
    local paths = {}
    for path in pairs(device.books) do
        if not only or path == only then paths[#paths + 1] = path end
    end
    table.sort(paths)
    local change = device.choice_changed
    local ok, r = pcall(CloudSync.run, { door = cloud.door, paths = paths, epoch = "e", features = {},
        choice = device.known_choice, noteChoice = function(memory) device.known_choice = memory end,
        word = function(path)
            local pick = path == BookSync.GENERAL or device.picked[path]
            if type(pick) == "table" then return pick[1], true end
            return SyncChoice.saidOf(path), pick == true
        end,
        dropped = device.dropped, wrote = device.wrote, change = change,
        begins = function() device.begun = table.concat(cloud.asked, ",") end,
        isStopped = function() return device.stopped == true end,
        pause = function(...)
            if device.stopped then return false end
            return not pause or pause(...)
        end })
    if not ok then
        if not tostring(r):find("killed", 1, true) then error(r, 0) end
        for _idx, key in ipairs(IN_DEVICE) do device[key] = copy(device.disk[key]) end
        device.memory = copy(device.disk.memory)
        return nil
    end
    r.waits = device.waits
    local is_settled = not only and r.settled
    if r.looked and (is_settled or not r.has_lost) then device.wrote = r.wrote end
    if is_settled and device.choice_changed == change then device.picked, device.choice_changed = {}, nil end
    BookSync.saveDevice()
    return r
end
-- Several devices at the same time: one of them, whichever, goes on by one request, and so on
-- @param runs table { { device, function that syncs it } }; the first one's device is `here` after it
local function atOnce(cloud, runs)
    local first = runs[1][1]
    cloud.at_once = true
    while #runs > 0 do
        local n = math.random(#runs)
        local run = runs[n]
        run.going = run.going or coroutine.create(run[2])
        here = run[1]
        local ok, err = coroutine.resume(run.going)
        if not ok then error(err, 0) end
        if coroutine.status(run.going) == "dead" then table.remove(runs, n) end
    end
    cloud.at_once, here = nil, first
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
        TestRunner:assertEqual(cloud.files["koassistant_books_damaged.lua"], nil, "no copy of it, which would name books left out later")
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

TestRunner:test("before the first file of a book goes, the device notes that the list may lack something; with nothing to do it does not", function()
    local cloud, a = newCloud(), newDevice(twoBooks())
    sync(a, cloud)
    a.begun = nil
    sync(a, cloud)
    TestRunner:assertEqual(a.begun, nil)
    a.books["/a/one"].c3 = "new"
    sync(a, cloud)
    TestRunner:assertEqual(a.begun, "get " .. LIST)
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

-- A first sync whose connection goes after the first book went up
local function brokenOff()
    local cloud, a = newCloud(), newDevice(twoBooks())
    cloud.fail = function() return cloud.files["koassistant_one_chats.lua"] and "unreached" or nil end
    TestRunner:assertEqual(sync(a, cloud).why, "unreached")
    cloud.fail = nil
    return cloud, a
end
local function filesIn(cloud)
    local names = {}
    for name in pairs(cloud.files) do names[#names + 1] = name:match("^koassistant_(.*)%.lua$") end
    table.sort(names)
    return table.concat(names, " ")
end

TestRunner:test("a sync that broke off: the list names what went up, so whoever turns it off takes it out", function()
    for _idx, who in ipairs({ "this device", "this device, which remembers nothing of it", "another one" }) do
        local cloud, a = brokenOff()
        TestRunner:assertEqual(filesIn(cloud) .. " " .. tostring(list(cloud).one ~= nil), "books one_chats true")
        local device, path = a, "/a/one"
        if who == "another one" then device, path = newDevice({ ["/b/one"] = {} }), "/b/one" end
        if who:find("nothing") then a.memory = {} end
        device.choice, device.said[path], device.picked[path] = { chats = nil }, false, true
        TestRunner:assertEqual(tostring(sync(device, cloud).settled), "true")
        TestRunner:assertEqual(cloud.files["koassistant_one_chats.lua"], nil, who)
        TestRunner:assertEqual(list(cloud).one, nil, who)
        sync(a, cloud)
        TestRunner:assertEqual(filesIn(cloud), "books general_chats two_chats", who)
        TestRunner:assertEqual(a.books["/a/one"].c1, "x", "it stays on the device")
    end
    -- what the list names and is not there costs one look and no more
    local cloud, a = brokenOff()
    a.choice, a.picked.all = { mode = "chosen" }, true
    sync(a, cloud)
    TestRunner:assertEqual(filesIn(cloud) .. " " .. tostring(next(list(cloud))), "books nil")
    TestRunner:assertEqual(table.concat(cloud.asked, ","):find("delete koassistant_two", 1, true), nil)
end)

TestRunner:test("an upload whose answer never came: the list names it, and it can be taken out", function()
    local cloud, a = newCloud(), newDevice(twoBooks())
    cloud.no_answer = "koassistant_one_chats.lua"
    local r = sync(a, cloud)
    TestRunner:assertEqual(r.failed[1].why .. " " .. filesIn(cloud), "broke_off books general_chats one_chats two_chats")
    TestRunner:assertEqual(list(cloud).one.parts.chats, "begun " .. a.id)
    cloud.no_answer, a.said["/a/one"], a.picked["/a/one"] = nil, false, { false }
    sync(a, cloud)
    TestRunner:assertEqual(filesIn(cloud) .. " " .. tostring(list(cloud).one), "books general_chats two_chats nil")
end)

-- (the reader clears all chats, which turns the sync off first; or a backup is brought back)
TestRunner:test("stopped while a file is on its way: it is joined with nothing any more, and nothing goes", function()
    local FILE = "koassistant_one_chats.lua"
    local cases = { ["it comes"] = { "get", FILE }, ["the list comes"] = { "get", LIST },
        ["another device wrote it a moment before: a second round"] = { "put", FILE },
        ["another device wrote the list a moment before"] = { "put", LIST } }
    for name, case in pairs(cases) do
        local way, of = case[1], case[2]
        local cloud, a, b = newCloud(), newDevice(twoBooks()), newDevice({ ["/b/one"] = {}, ["/b/two"] = {} })
        sync(a, cloud); sync(b, cloud)
        TestRunner:assertEqual(b.books["/b/one"].c1, "x")
        a.books["/a/one"].c3 = "new"
        sync(a, cloud)
        if way == "put" and of == FILE then b.books["/b/one"].c4 = "mine" end
        if of == LIST then b.said["/b/two"], b.picked["/b/two"], b.choice_changed = false, { false }, "m" end
        local get, put = cloud.door.get, cloud.door.put
        local function stopped()
            b.stopped, b.books["/b/one"], b.books["/b/two"] = true, {}, {}
        end
        cloud.door.get = function(file, ...)
            local answer = table.pack(get(file, ...))
            if way == "get" and file == of then stopped() end
            return table.unpack(answer, 1, answer.n)
        end
        cloud.door.put = function(file, ...)
            if way == "put" and file == of and not b.stopped then
                stopped()
                return "changed"
            end
            return put(file, ...)
        end
        local function inThere(file) return SyncJoin.fingerprint(SyncJoin.decode(cloud.files[file].text)) end
        local there, listed = inThere(FILE), inThere(LIST)
        local r = sync(b, cloud)
        TestRunner:assertEqual(tostring(r.stopped) .. " " .. tostring(r.why), "true nil", name)
        TestRunner:assertEqual(next(b.books["/b/one"]) or next(b.books["/b/two"]), nil, name .. ": nothing comes")
        TestRunner:assertEqual(inThere(FILE), there, name .. ": nothing goes")
        TestRunner:assertEqual(inThere(LIST), listed, name .. ": nor into the list")
        TestRunner:assertEqual(filesIn(cloud), "books general_chats one_chats two_chats", name)
    end
end)

TestRunner:test("a file goes up and the connection is gone before the list hears of it: the next sync knows that the list may lack it", function()
    local cloud, a = newCloud(), newDevice(twoBooks())
    sync(a, cloud)
    -- one book's file is gone, and the list still names it
    cloud.files["koassistant_one_chats.lua"], a.books["/a/one"].c3, a.books["/a/two"].c4 = nil, "new", "new"
    cloud.fail = function() return cloud.files["koassistant_one_chats.lua"] and "unreached" or nil end
    TestRunner:assertEqual(sync(a, cloud).why, "unreached")
    cloud.fail = nil
    TestRunner:assertEqual(filesIn(cloud), "books general_chats one_chats two_chats")
    -- another device had looked a moment before: not there, so it took the book from the list
    local file = SyncJoin.decode(cloud.files[LIST].text)
    file.books.one = nil
    cloud.files[LIST].text = SyncJoin.encode(file)
    a.said["/a/one"], a.picked["/a/one"] = false, { false }
    sync(a, cloud)
    TestRunner:assertEqual(filesIn(cloud), "books general_chats two_chats")
end)

TestRunner:test("two devices begin with the same book: the one that is stopped takes only its own word back", function()
    local cloud, a = newCloud(), newDevice({ ["/a/one"] = { c1 = "x" }, ["/a/two"] = { c2 = "y" } })
    local b = newDevice({ ["/b/a"] = { c3 = "z" }, ["/b/one"] = { c4 = "w" } })
    sync(newDevice({ ["/c/three"] = { c5 = "v" } }), cloud)
    -- a comes in between b's look at the list and b's first word in it, and its app ends after one upload
    local put, is_done = cloud.door.put, false
    cloud.door.put = function(name, ...)
        if name == LIST and here == b and not is_done then
            is_done = true
            sync(a, cloud, function(line)
                if line and line:sub(1, 1) == "2" then error("killed") end
                return true
            end)
            here = b
        end
        return put(name, ...)
    end
    TestRunner:assertEqual(sync(b, cloud, function(line) return line == nil or line:sub(1, 1) == "1" end).stopped, true)
    TestRunner:assertEqual(is_done and filesIn(cloud), "a_chats books one_chats three_chats")
    TestRunner:assertEqual(list(cloud).one.parts.chats, "begun " .. a.id, "its file is there, and the list says so")
end)

TestRunner:test("what another device changed of what is synced: the list tells it, before any book is looked at", function()
    local cloud, a, b = newCloud(), newDevice(twoBooks()), newDevice({ ["/b/one"] = {}, ["/b/two"] = {} })
    sync(a, cloud); sync(b, cloud)
    local function newsFor(device)
        here = device
        local news = SyncChoice.newsIn(SyncJoin.decode(cloud.files[LIST].text).records or {}, device.known_choice)
        if news == true then return "all" end
        local codes = {}
        for code in pairs(news) do codes[#codes + 1] = code end
        table.sort(codes)
        return table.concat(codes, " ")
    end
    TestRunner:assertEqual(newsFor(b), "")
    a.said["/a/one"], a.picked["/a/one"], a.choice_changed = false, { false }, 1
    sync(a, cloud)
    TestRunner:assertEqual(newsFor(b) .. "|" .. newsFor(a), "one|")
    sync(b, cloud)
    TestRunner:assertEqual(newsFor(b), "")
    for i, choice in ipairs({ { chats = false }, {} }) do  -- (all chats off, and back on)
        a.choice, a.picked.all, a.choice_changed = choice, true, i + 1
        sync(a, cloud)
        TestRunner:assertEqual(newsFor(b) .. "|" .. newsFor(a), "all|", tostring(i))
        sync(b, cloud)
        TestRunner:assertEqual(newsFor(b), "")
    end
end)

TestRunner:test("somebody deletes the list, and a book is turned off while the next sync runs: the one after takes it out", function()
    local cloud, a = newCloud(), newDevice(twoBooks())
    sync(a, cloud)
    cloud.files[LIST] = nil
    sync(a, cloud, function(line)
        if line and line:sub(1, 1) == "2" and a.said["/a/two"] == nil then
            a.said["/a/two"], a.picked["/a/two"], a.choice_changed = false, { false }, "m"
        end
        return true
    end)
    TestRunner:assertEqual(filesIn(cloud) .. " " .. tostring(list(cloud).two ~= nil), "books general_chats one_chats two_chats true")
    sync(a, cloud)
    TestRunner:assertEqual(filesIn(cloud) .. " " .. tostring(list(cloud).two), "books general_chats one_chats nil")
end)

TestRunner:test("a sync that is stopped: another device's upload that broke off stays in the list, though this one did not look", function()
    local cloud = brokenOff()
    local b = newDevice({ ["/b/a"] = { c = "x" }, ["/b/one"] = {} })
    TestRunner:assertEqual(sync(b, cloud, function(line) return line == nil or line:sub(1, 1) == "1" end).stopped, true)
    TestRunner:assertEqual(tostring(list(cloud).a ~= nil) .. " " .. tostring(list(cloud).one ~= nil), "true true")
    -- many books: they are named as they come up, not all at once
    local books = {}
    for i = 1, 50 do books[("/c/%02d"):format(i)] = { c = "x" } end
    cloud = newCloud()
    cloud.fail = function(_way, name) return name:find("_23_") and "unreached" or cloud.files["koassistant_22_chats.lua"] and "unreached" or nil end
    sync(newDevice(books), cloud)
    local n = 0
    for _code in pairs(list(cloud)) do n = n + 1 end
    TestRunner:assertEqual(n, 40)
    local function hasBegun(name) return list(cloud)[name].parts.chats:find("^begun ") ~= nil end
    TestRunner:assertEqual(tostring(hasBegun("20")) .. " " .. tostring(hasBegun("21")), "false true")
end)

TestRunner:test("deleted here: gone from the folder and from the other device, and said on both", function()
    local cloud, a, b = newCloud(), newDevice(twoBooks()), newDevice({ ["/b/one"] = {} })
    sync(a, cloud); sync(b, cloud)
    a.books["/a/one"].c1 = nil
    TestRunner:assertEqual(CloudSync.words(sync(a, cloud)), "Deleted in the cloud folder:\n• Chats: 1")
    TestRunner:assertEqual(CloudSync.words(sync(b, cloud)), "Deleted on this device (deleted on another one before):\n• Chats: 1")
    TestRunner:assertEqual(next(b.books["/b/one"]), nil)
end)

-- ── What is synced ───────────────────────────────────────────────────────────

-- The chats in the cloud folder: "one:c1,c2 two:c3"
local function inCloud(cloud)
    local out = {}
    for name, file in pairs(cloud.files) do
        local code = name:match("^koassistant_(.*)_chats%.lua$")
        local ids = {}
        for id in pairs(code and assert(SyncJoin.decode(file.text)).records or {}) do ids[#ids + 1] = id end
        table.sort(ids)
        if code then out[#out + 1] = code .. ":" .. table.concat(ids, ",") end
    end
    table.sort(out)
    return table.concat(out, " ")
end
-- What the list says is synced: "b:one=false mode=chosen"
local function choices(cloud)
    local out = {}
    for id, record in pairs(assert(SyncJoin.decode(cloud.files[LIST].text)).records or {}) do
        out[#out + 1] = id .. "=" .. tostring(record.value)
    end
    table.sort(out)
    return table.concat(out, " ")
end
local function ids(chats)
    local out = {}
    for id in pairs(chats) do out[#out + 1] = id end
    table.sort(out)
    return table.concat(out, ",")
end
local function threeDevices()
    local cloud = newCloud()
    local a, b = newDevice(twoBooks()), newDevice({ ["/b/one"] = {}, ["/b/two"] = {}, [BookSync.GENERAL] = {} })
    sync(a, cloud); sync(b, cloud)
    TestRunner:assertEqual(inCloud(cloud), "general:g one:c1 two:c2")
    TestRunner:assertEqual(choices(cloud), "", "nothing was picked: nothing is written of it")
    TestRunner:assertEqual(assert(SyncJoin.decode(cloud.files[LIST].text)).v, 1, "an older version reads the list")
    return cloud, a, b, newDevice({ ["/c/four"] = {} })
end

TestRunner:test("a book left out on one device: out of the cloud folder, off on the other one, kept on both", function()
    local cloud, a, b, c = threeDevices()
    b.books["/b/one"].c9 = "new on b"
    sync(b, cloud)
    a.said["/a/one"], a.books["/a/one"].c8 = false, "since the last sync"
    local r = sync(a, cloud)
    TestRunner:assertEqual(ids(a.books["/a/one"]), "c1,c8,c9", "what was new there came first")
    TestRunner:assertFalse(table.concat(cloud.asked, ","):find("put koassistant_one", 1, true) ~= nil, "nothing of it is sent any more")
    TestRunner:assertEqual(inCloud(cloud), "general:g two:c2")
    TestRunner:assertEqual(list(cloud).one, nil, "nor is it named in the list")
    TestRunner:assertEqual(choices(cloud), "b:one=false")
    TestRunner:assertEqual(assert(SyncJoin.decode(cloud.files[LIST].text)).v, 2, "a version that knows nothing of it stops")
    TestRunner:assertEqual(CloudSync.words(r), "Received from your other devices:\n• Chats: 1\n\n"
        .. "Deleted in the cloud folder, because it is no longer synced (your devices keep it):\n• Chats: 2")
    TestRunner:assertEqual(waits(r), "")
    b.books["/b/one"].c10 = "private"
    r = sync(b, cloud)
    TestRunner:assertEqual(b.said["/b/one"], false)
    TestRunner:assertEqual(ids(b.books["/b/one"]), "c1,c10,c9")
    TestRunner:assertEqual(inCloud(cloud), "general:g two:c2")
    TestRunner:assertEqual(CloudSync.words(r), "What to Sync was changed on another device. The change counts on this one too.")
    TestRunner:assertEqual(table.concat(cloud.asked, ","), "get " .. LIST, "nothing else is asked for")
    r = sync(a, cloud)
    TestRunner:assertEqual(#cloud.asked .. " " .. tostring(r.chosen), "1 false")
    -- on again, on the other one: what both have comes together, nothing is deleted
    b.said["/b/one"], b.picked["/b/one"] = nil, true
    a.books["/a/one"].c1 = nil
    sync(b, cloud)
    TestRunner:assertEqual(inCloud(cloud), "general:g one:c1,c10,c9 two:c2")
    TestRunner:assertEqual(sync(a, cloud).chosen, true)
    TestRunner:assertEqual(tostring(a.said["/a/one"]) .. " " .. ids(a.books["/a/one"]), "nil c1,c10,c8,c9")
    TestRunner:assertEqual(choices(cloud), "b:one=none", "the list keeps that it was put back")
    TestRunner:assertEqual(sync(c, cloud).chosen, false, "a new device is told of no change where none counts on it")
    c.books["/c/one"] = { c5 = "x" }
    TestRunner:assertEqual(sync(c, cloud).chosen, false, "nor one that had never heard that it was off")
end)

TestRunner:test("off on one device and as for all books on another, before either has heard of the other: off", function()
    for _idx, first in ipairs({ "off", "back" }) do
        local cloud, a, b = threeDevices()
        a.said["/a/one"], a.picked["/a/one"] = true, { true }
        sync(a, cloud); sync(b, cloud)
        a.said["/a/one"], a.picked["/a/one"] = false, { false }
        b.said["/b/one"], b.picked["/b/one"] = nil, {}
        for _j, d in ipairs(first == "off" and { a, b, a } or { b, a, b }) do sync(d, cloud) end
        TestRunner:assertEqual(choices(cloud) .. " " .. inCloud(cloud), "b:one=false general:g two:c2", first)
        TestRunner:assertEqual(tostring(a.said["/a/one"]) .. " " .. tostring(b.said["/b/one"]), "false false", first)
    end
end)

TestRunner:test("an answer that is gone from the list, or one this version cannot read: nothing is turned on", function()
    local cloud, a, b = threeDevices()
    a.said["/a/one"], a.picked["/a/one"] = false, { false }
    sync(a, cloud); sync(b, cloud)
    local file = assert(SyncJoin.decode(cloud.files[LIST].text))
    file.records["b:one"] = nil
    cloud.files[LIST].text = SyncJoin.encode(file)
    a.books["/a/one"].c8 = "private"
    sync(a, cloud); sync(a, cloud); sync(b, cloud)
    TestRunner:assertEqual(choices(cloud) .. " " .. inCloud(cloud), "b:one=false general:g two:c2")
    file = assert(SyncJoin.decode(cloud.files[LIST].text))
    file.records["b:two"] = { value = "a word of a later version" }
    cloud.files[LIST].text = SyncJoin.encode(file)
    sync(b, cloud); sync(b, cloud)
    TestRunner:assertEqual(tostring(b.said["/b/two"]) .. " " .. choices(cloud), "false b:one=false b:two=a word of a later version")
end)

TestRunner:test("only the chosen books, no chats at all, a chat store left out: the same on every device", function()
    local cloud, a, b, c = threeDevices()
    a.choice = { mode = "chosen" }
    a.said["/a/two"] = true
    sync(a, cloud)
    TestRunner:assertEqual(inCloud(cloud), "two:c2")
    c.books["/c/four"].c4 = "never asked about"
    sync(c, cloud); sync(b, cloud)
    TestRunner:assertEqual(inCloud(cloud), "two:c2")
    TestRunner:assertEqual(c.choice.mode .. " " .. b.choice.mode .. " " .. tostring(b.said["/b/two"]), "chosen chosen true")
    TestRunner:assertEqual(choices(cloud), "b:two=true mode=chosen")
    c.said["/c/four"] = true
    b.choice.general = true
    sync(c, cloud); sync(b, cloud)
    TestRunner:assertEqual(inCloud(cloud), "four:c4 general:g two:c2")
    a.choice.chats = false
    TestRunner:assertTrue(CloudSync.words(sync(a, cloud)):find("no longer synced", 1, true) ~= nil)
    TestRunner:assertEqual(inCloud(cloud), "four:c4", "a book this device does not have is left to the one that has it")
    sync(c, cloud)
    TestRunner:assertEqual(inCloud(cloud) .. "|" .. ids(c.books["/c/four"]), "|c4")
    -- all books again, on another device
    c.choice.mode, c.choice.chats, c.picked.all = nil, nil, true
    sync(c, cloud); sync(a, cloud); sync(b, cloud)
    TestRunner:assertEqual(inCloud(cloud), "four:c4 general:g one:c1 two:c2")
end)

TestRunner:test("a list that lost it, or two devices that say different things: the answer that sends less", function()
    local cloud, a, b, c = threeDevices()
    a.said["/a/one"] = false
    sync(a, cloud)
    -- (a cloud where the last one to write wins: an upload of the list from before)
    cloud.files[LIST].text = SyncJoin.encode({ books = list(cloud) })
    sync(b, cloud)
    TestRunner:assertEqual(inCloud(cloud), "general:g one:c1 two:c2", "b had not heard of it yet")
    sync(a, cloud); sync(b, cloud)
    TestRunner:assertEqual(tostring(a.said["/a/one"]) .. " " .. tostring(b.said["/b/one"]), "false false")
    TestRunner:assertEqual(inCloud(cloud), "general:g two:c2")
    -- a new device says yes to it before its first sync
    c.books["/c/one"], c.said["/c/one"] = { c7 = "mine" }, true
    sync(c, cloud)
    TestRunner:assertEqual(c.said["/c/one"], false)
    TestRunner:assertEqual(inCloud(cloud), "general:g two:c2")
    -- ... and after it: now it is known to be the later word
    c.said["/c/one"], c.picked["/c/one"] = true, true
    sync(c, cloud); sync(a, cloud)
    TestRunner:assertEqual(a.said["/a/one"], true)
    TestRunner:assertEqual(inCloud(cloud), "general:g one:c1,c7 two:c2")
    -- the folder was emptied: what was picked is written again
    a.said["/a/two"] = false
    sync(a, cloud)
    cloud.files = {}
    sync(a, cloud)
    TestRunner:assertEqual(choices(cloud), "b:one=true b:two=false")
    TestRunner:assertEqual(inCloud(cloud), "general:g one:c1,c7")
end)

TestRunner:test("a book that comes later, or is gone: it hears the answer, and takes nothing back", function()
    local cloud, a, b, c = threeDevices()
    a.said["/a/one"] = false
    sync(a, cloud); sync(c, cloud)
    TestRunner:assertEqual(choices(cloud), "b:one=false", "a device without the book has no word in it")
    c.books["/c/one"] = { c5 = "x" }
    sync(c, cloud, nil, "/c/one")
    TestRunner:assertEqual(tostring(c.said["/c/one"]) .. " " .. inCloud(cloud), "false general:g two:c2")
    -- the book is deleted on that device and comes back without what it said
    c.books["/c/one"], c.said["/c/one"], c.codes["/c/one"] = nil, nil, nil
    sync(c, cloud)
    TestRunner:assertEqual(choices(cloud), "b:one=false")
    c.books["/c/one"] = { c5 = "x" }
    sync(c, cloud)
    TestRunner:assertEqual(tostring(c.said["/c/one"]) .. " " .. choices(cloud), "false b:one=false")
    -- ... or the reader turns it on as it comes back: the later word
    c.books["/c/one"], c.said["/c/one"] = nil, nil
    sync(c, cloud)
    c.books["/c/one"], c.said["/c/one"], c.picked["/c/one"] = { c5 = "x" }, true, true
    sync(c, cloud); sync(a, cloud)
    TestRunner:assertEqual(tostring(a.said["/a/one"]) .. " " .. choices(cloud), "true b:one=true")
    a.said["/a/one"], a.picked["/a/one"] = false, true
    sync(a, cloud)
    -- while another book is looked at alone, nothing of this one is taken back
    b.said["/b/two"] = nil
    sync(b, cloud, nil, "/b/two")
    TestRunner:assertEqual(choices(cloud), "b:one=false")
end)

TestRunner:test("a folder's word counts for its books; another device's answer passes it by", function()
    local cloud, a, b = threeDevices()
    a.folder_says["/a/one"] = false
    sync(a, cloud); sync(b, cloud)
    TestRunner:assertEqual(choices(cloud) .. " " .. tostring(b.said["/b/one"]) .. " " .. tostring(a.said["/a/one"]), "b:one=false false nil")
    b.said["/b/one"], b.picked["/b/one"] = nil, true
    sync(b, cloud); sync(a, cloud)
    TestRunner:assertTrue(a.said["/a/one"] == AS_ALL_BOOKS, "as for all books, whatever the folder says")
    TestRunner:assertEqual(choices(cloud) .. " " .. inCloud(cloud), "b:one=none general:g one:c1 two:c2")
end)

TestRunner:test("an answer that is not there any more, and nobody picked another: it stands", function()
    local cloud, a, b = threeDevices()
    a.folder_says["/a/one"], a.said["/a/two"] = false, false
    sync(a, cloud); sync(b, cloud)
    TestRunner:assertEqual(inCloud(cloud), "general:g")
    -- the folder is renamed on a computer; an older copy of the other book's settings comes back
    a.folder_says["/a/one"], a.said["/a/two"], a.books["/a/one"].c8 = nil, nil, "private"
    local r = sync(a, cloud)
    TestRunner:assertEqual(inCloud(cloud) .. " " .. choices(cloud), "general:g b:one=false b:two=false")
    TestRunner:assertEqual(tostring(a.said["/a/one"]) .. " " .. tostring(a.said["/a/two"]), "false false", "each has it as its own now")
    TestRunner:assertEqual(tostring(r.chosen) .. " " .. waits(r), "false ", "and nobody is told of a change on another device")
    -- ... though somebody emptied the cloud folder by then
    a.said["/a/one"], cloud.files = nil, {}
    sync(a, cloud)
    TestRunner:assertEqual(inCloud(cloud) .. " " .. choices(cloud), "general:g b:one=false b:two=false")
    -- one that is synced though not all books are, likewise; what is picked for others meanwhile
    -- says nothing of it
    a.said["/a/one"], a.choice.mode, a.picked = true, "chosen", { all = true, ["/a/one"] = true }
    sync(a, cloud)
    a.said["/a/one"], a.said["/a/two"], a.picked = nil, true, { all = true, ["/a/two"] = true }
    sync(a, cloud)
    TestRunner:assertEqual(inCloud(cloud) .. " " .. tostring(a.said["/a/one"]), "one:c1,c8 two:c2 true")
    a.said["/a/two"], a.picked["/a/two"] = false, true
    sync(a, cloud)
    TestRunner:assertEqual(inCloud(cloud) .. " " .. tostring(a.said["/a/one"]), "one:c1,c8 true")
    -- the reader takes it back
    a.said["/a/one"], a.picked["/a/one"] = nil, true
    TestRunner:assertEqual(sync(a, cloud).chosen, false)
    TestRunner:assertEqual(inCloud(cloud) .. "|" .. choices(cloud), "|b:one=none b:two=false mode=chosen")
    TestRunner:assertEqual(sync(b, cloud).chosen, true)
end)

TestRunner:test("another device's book taken out of the cloud folder here", function()
    local cloud, a, b, c = threeDevices()
    local r = sync(c, cloud)
    TestRunner:assertEqual(r.others.one[1] .. ", " .. r.others.two[1], "Book one, Book two")
    c.dropped = { one = true }
    cloud.fail = function(way) return way == "delete" and "refused" or nil end
    r = sync(c, cloud)
    TestRunner:assertEqual(tostring(r.why) .. " " .. tostring(r.wiped.one), "refused nil")
    TestRunner:assertEqual(inCloud(cloud), "general:g one:c1 two:c2")
    cloud.fail = nil
    r = sync(c, cloud)
    TestRunner:assertEqual(tostring(r.wiped.one) .. " " .. inCloud(cloud) .. " " .. choices(cloud), "true general:g two:c2 b:one=false")
    TestRunner:assertEqual(r.others.one, nil)
    TestRunner:assertEqual(CloudSync.words(r), "Deleted in the cloud folder, because it is no longer synced (your devices keep it):\n• Books from other devices: 1")
    c.dropped = {}
    TestRunner:assertTrue(CloudSync.words(sync(c, cloud)):find("^Nothing to sync") ~= nil, "said once")
    sync(a, cloud); sync(b, cloud)
    TestRunner:assertEqual(tostring(a.said["/a/one"]) .. " " .. ids(a.books["/a/one"]) .. " " .. inCloud(cloud), "false c1 general:g two:c2")
end)

TestRunner:test("the same file twice on one device: one book, one answer", function()
    local cloud, a = newCloud(), newDevice({ ["/a/one"] = { c1 = "x" }, ["/a/more/one"] = {}, ["/a/two"] = { c2 = "y" } })
    local function both() return tostring(a.said["/a/one"]) .. " " .. tostring(a.said["/a/more/one"]) end
    sync(a, cloud); sync(a, cloud)
    TestRunner:assertEqual(ids(a.books["/a/more/one"]) .. " " .. both(), "c1 nil nil")
    -- a folder that is off, and the other one is not in it: the answer that sends less, on both
    a.folder_says["/a/more/one"], a.picked["/a/more"] = false, true
    sync(a, cloud)
    TestRunner:assertEqual(both() .. " " .. choices(cloud) .. " " .. inCloud(cloud), "false nil b:one=false two:c2")
    -- what the reader picks for one of them counts for the other, over its folder too
    a.said["/a/one"], a.picked["/a/one"] = nil, true
    sync(a, cloud)
    TestRunner:assertEqual(tostring(a.said["/a/more/one"] == AS_ALL_BOOKS) .. " " .. choices(cloud) .. " " .. inCloud(cloud),
        "true b:one=none one:c1 two:c2")
    a.said["/a/more/one"], a.picked["/a/more/one"] = false, true
    sync(a, cloud)
    TestRunner:assertEqual(both() .. " " .. inCloud(cloud), "false false two:c2")
    a.said["/a/one"], a.picked["/a/one"] = true, true
    local r = sync(a, cloud)
    TestRunner:assertEqual(both() .. " " .. inCloud(cloud) .. " " .. tostring(r.settled), "true true one:c1 two:c2 true")
    -- (nobody picked, as when a backup or a file sync brings two answers)
    a.said["/a/one"] = false
    sync(a, cloud)
    TestRunner:assertEqual(both() .. " " .. inCloud(cloud), "false false two:c2")
end)

TestRunner:test("turned off while a sync runs: what had not gone yet stays here", function()
    local cloud, a = newCloud(), newDevice(twoBooks())
    here = a
    local function atTheSecond(run)
        return function(line)
            if line and line:sub(1, 1) == "2" then run() end
            return true
        end
    end
    local r = sync(a, cloud, atTheSecond(function() SyncChoice.say({ "/a/two" }, false) end))
    TestRunner:assertEqual(inCloud(cloud), "general:g one:c1")
    TestRunner:assertEqual(list(cloud).two, nil, "nor is it named there")
    TestRunner:assertEqual(waits(r) .. " " .. tostring(a.choice_changed ~= nil), "two true", "the next sync has to look")
    a.picked = { ["/a/two"] = true }
    r = sync(a, cloud)
    TestRunner:assertEqual(waits(r) .. inCloud(cloud) .. " " .. choices(cloud) .. " " .. tostring(a.choice_changed),
        "general:g one:c1 b:two=false nil")
    -- something else was picked meanwhile: the rest goes on
    a.picked = { ["/a/two"] = true }
    SyncChoice.say({ "/a/two" }, true)
    a.books["/a/one"].c3 = "v"
    r = sync(a, cloud, atTheSecond(function() SyncChoice.say({ "/a/one" }, false) end))
    TestRunner:assertEqual(waits(r) .. inCloud(cloud), "general:g one:c1,c3 two:c2")
end)

TestRunner:test("what another device took out is forgotten here; what the list has lost is looked for", function()
    local cloud, a, b = threeDevices()
    b.said["/b/one"], b.picked["/b/one"] = false, true
    sync(b, cloud); sync(a, cloud)
    TestRunner:assertEqual(table.concat(cloud.asked, ","), "get " .. LIST)
    TestRunner:assertEqual(a.memory["/a/one"].parts.chats, nil)
    -- a cloud where the last one to write wins: another device's list knows nothing of an upload,
    -- and there the book is turned off
    local before = cloud.files[LIST].text
    a.books["/a/three"] = { c3 = "v" }
    sync(a, cloud)
    TestRunner:assertEqual(inCloud(cloud), "general:g three:c3 two:c2")
    cloud.files[LIST].text = before
    b.books["/b/three"], b.said["/b/three"], b.picked["/b/three"] = {}, false, true
    TestRunner:assertEqual(sync(b, cloud).settled, true)
    TestRunner:assertEqual(inCloud(cloud), "general:g three:c3 two:c2", "it cannot know of it")
    -- (a look at another book alone heals nothing, and forgets nothing)
    a.books["/a/two"].c4 = "u"
    sync(a, cloud, nil, "/a/two")
    TestRunner:assertEqual(sync(a, cloud).has_lost, true)
    TestRunner:assertEqual(inCloud(cloud), "general:g two:c2,c4")
    TestRunner:assertEqual(sync(a, cloud).has_lost, false)
    TestRunner:assertEqual(table.concat(cloud.asked, ","), "get " .. LIST)
end)

TestRunner:test("the app ends in the middle of a sync: the next one goes on, and what is turned off then is taken out", function()
    for _idx, off in ipairs({ false, true }) do
        local cloud, a = newCloud(), newDevice(twoBooks())
        here = a
        BookSync.saveDevice()
        TestRunner:assertEqual(sync(a, cloud, function(line)
            if line and line:sub(1, 1) == "3" then error("killed") end
            return true
        end), nil)
        TestRunner:assertEqual(inCloud(cloud) .. " " .. tostring(a.wrote), "one:c1 two:c2 nil")
        if off then a.choice, a.picked.all = { mode = "chosen" }, true end
        sync(a, cloud)
        TestRunner:assertEqual(inCloud(cloud), off and "" or "general:g one:c1 two:c2")
        sync(a, cloud)
        TestRunner:assertEqual(table.concat(cloud.asked, ","), "get " .. LIST)
    end
end)

TestRunner:test("chosen no longer, though an older list comes back: the book stays out", function()
    local cloud, a, b = threeDevices()
    a.choice = { mode = "chosen" }
    a.said["/a/one"], a.picked = true, { all = true, ["/a/one"] = true }
    sync(a, cloud); sync(b, cloud)
    local older = cloud.files[LIST].text
    TestRunner:assertEqual(inCloud(cloud) .. " " .. choices(cloud), "one:c1 b:one=true mode=chosen")
    a.said["/a/one"], a.picked["/a/one"], a.books["/a/one"].c8 = nil, true, "private"
    sync(a, cloud)
    TestRunner:assertEqual(inCloud(cloud) .. "|" .. choices(cloud), "|b:one=none mode=chosen")
    cloud.files[LIST].text = older
    sync(a, cloud)
    TestRunner:assertEqual(inCloud(cloud) .. "|" .. choices(cloud) .. " " .. tostring(a.said["/a/one"]), "|b:one=none mode=chosen nil")
    sync(b, cloud)
    TestRunner:assertEqual(tostring(b.said["/b/one"]) .. inCloud(cloud), "nil")
    -- the chats without a book likewise
    a.choice.general, a.picked.all = true, true
    sync(a, cloud)
    older = cloud.files[LIST].text
    a.choice.general, a.picked.all = nil, true
    sync(a, cloud)
    cloud.files[LIST].text = older
    sync(a, cloud)
    TestRunner:assertEqual(inCloud(cloud) .. "|" .. choices(cloud), "|b:general=none b:one=none mode=chosen")
end)

TestRunner:test("an older On that comes back with a backup or a file sync turns nothing on; an older Off does turn it off", function()
    local cloud, a, b = threeDevices()
    a.said["/a/one"], a.picked["/a/one"] = false, true
    a.said["/a/two"], a.picked["/a/two"] = true, true
    sync(a, cloud); sync(b, cloud)
    a.said["/a/two"], a.picked["/a/two"] = nil, true
    sync(a, cloud); sync(b, cloud)
    TestRunner:assertEqual(choices(cloud) .. " " .. inCloud(cloud), "b:one=false b:two=none general:g two:c2")
    a.said["/a/one"], a.books["/a/one"].c8, b.said["/b/one"] = true, "private", true
    a.choice = { mode = "chosen" }
    a.picked.all, a.said["/a/two"] = true, true
    sync(a, cloud); sync(b, cloud)
    TestRunner:assertEqual(choices(cloud) .. "|" .. inCloud(cloud), "b:one=false b:two=none mode=chosen|")
    TestRunner:assertEqual(tostring(a.said["/a/one"]) .. " " .. tostring(a.said["/a/two"]) .. " " .. tostring(b.said["/b/one"]), "false nil false")
    a.choice.mode, a.picked.all = nil, true
    sync(a, cloud); sync(b, cloud)
    TestRunner:assertEqual(inCloud(cloud), "general:g two:c2")
    b.said["/b/two"] = false
    sync(b, cloud); sync(a, cloud)
    TestRunner:assertEqual(inCloud(cloud) .. " " .. tostring(a.said["/a/two"]), "general:g false")
end)

TestRunner:test("nothing went but what is synced: the end of the sync says so", function()
    local cloud, a, b = newCloud(), newDevice({ ["/a/one"] = { c1 = "x" } }), newDevice({ ["/b/one"] = {} })
    a.said["/a/one"] = false
    TestRunner:assertEqual(CloudSync.words(sync(a, cloud)),
        "Your choices under What to Sync were uploaded for your other devices. There was nothing else to sync.")
    TestRunner:assertTrue(CloudSync.words(sync(a, cloud)):find("^Nothing to sync") ~= nil)
    TestRunner:assertTrue(CloudSync.words(sync(b, cloud)):find("^What to Sync was changed on another device") ~= nil)
    a.said["/a/one"], a.picked["/a/one"] = true, true
    TestRunner:assertEqual(CloudSync.words(sync(a, cloud)), "Uploaded to the cloud folder:\n• Chats: 1")
end)

TestRunner:test("what is left out and cannot go yet: it waits, and the next sync does it", function()
    local cloud, a, b = threeDevices()
    -- new there for a chat that is open in a window here: it has to come first
    b.books["/b/one"].c1 = "went on"
    sync(b, cloud)
    a.said["/a/one"] = false
    a.in_use = true
    local r = sync(a, cloud)
    TestRunner:assertEqual(waits(r) .. " " .. #r.failed .. " " .. inCloud(cloud), "one 0 general:g one:c1 two:c2")
    TestRunner:assertEqual(tostring(r.settled) .. " " .. a.books["/a/one"].c1, "false x")
    a.in_use = nil
    cloud.fail = function(way) return way == "delete" and "not_deleted" or nil end
    r = sync(a, cloud)
    TestRunner:assertEqual(a.books["/a/one"].c1, "went on")
    TestRunner:assertEqual(waits(r) .. " " .. r.failed[1].why .. " " .. tostring(r.settled), "one not_deleted false")
    TestRunner:assertTrue(CloudSync.words(r):find("Book one: It could not be deleted in the cloud folder.", 1, true) ~= nil)
    -- a stop in the middle
    cloud.fail = nil
    r = sync(a, cloud, function(line) return line == nil end)
    TestRunner:assertEqual(waits(r) .. " " .. tostring(r.stopped) .. " " .. choices(cloud), "one true b:one=false")
    TestRunner:assertEqual(r.settled, false)
    -- what is left of a torn file goes with it
    cloud.files["koassistant_one_chats.lua"].text = "return { v = 1, rec"
    r = sync(a, cloud)
    TestRunner:assertEqual(waits(r) .. inCloud(cloud) .. " " .. tostring(r.settled), "general:g two:c2 true")
    TestRunner:assertEqual(cloud.files["koassistant_one_chats_damaged.lua"], nil)
    -- the connection goes at another book, before this one had its turn
    a.said["/a/two"], a.picked["/a/two"], a.books["/a/one"].c4 = false, { false }, "v"
    a.said["/a/one"], a.picked["/a/one"] = true, { true }
    cloud.fail = function(way, name) return way == "put" and name:find("_one_") and "refused" or nil end
    r = sync(a, cloud)
    TestRunner:assertEqual(tostring(r.why) .. " " .. tostring(r.settled) .. " " .. inCloud(cloud), "refused false general:g two:c2")
    cloud.fail = nil
    r = sync(a, cloud)
    TestRunner:assertEqual(tostring(r.settled) .. " " .. inCloud(cloud), "true general:g one:c1,c4")
    a.said["/a/one"], a.picked["/a/one"], a.said["/a/two"], a.picked["/a/two"] = false, { false }, nil, {}
    sync(a, cloud)
    -- one that never goes up holds no change of what is synced back
    cloud.fail = function(way, name) return way == "put" and name:find("_two_") and "too_large" or nil end
    a.books["/a/two"].c3, a.said["/a/one"], a.picked["/a/one"] = "large", true, true
    r = sync(a, cloud)
    TestRunner:assertEqual(#r.failed .. " " .. waits(r) .. " " .. tostring(r.settled), "1 two true")
end)

TestRunner:test("three devices, whatever they do: they end with one answer, the cloud folder holds what it says, no chat is lost", function()
    local function pick(list) return list[math.random(#list)] end
    math.randomseed(tonumber(os.getenv("KOA_SEED")) or 20261228)
    for life = 1, tonumber(os.getenv("KOA_LIVES")) or 200 do
        local cloud, devices, written = newCloud(), {}, 0
        cloud.no_tags = life % 3 == 0  -- (Dropbox and FTP: the last one to write wins, unseen)
        -- What goes wrong in this life: 0 = somebody deletes the list; 1 = connections break
        -- off, the app is ended in the middle; 2 = two or three at once; 3 = both but the
        -- app's end (what it forgets then the list alone knows)
        local trouble = life % 4
        for i = 1, 3 do
            devices[i] = newDevice({ ["/" .. i .. "/one"] = {}, ["/" .. i .. "/two"] = {}, [BookSync.GENERAL] = {} })
            devices[i].choice = {}
        end
        devices[1].books["/1/more/one"] = {}  -- (one of them has a file twice)
        local kept = {}  -- { device, path, id }: never deleted anywhere
        local function placeOf(i)
            return pick({ "/" .. i .. "/one", "/" .. i .. "/two", BookSync.GENERAL, i == 1 and "/1/more/one" or nil })
        end
        -- The reader picks something for a book, or for all of them
        local function choose(d, path)
            if path ~= BookSync.GENERAL then
                d.said[path] = nil
                -- (taken back, or merely not there any more: then nobody picked anything)
                if math.random(3) < 3 then d.said[path] = pick({ true, false, false }) end
                if d.said[path] == nil and math.random(2) == 1 then return end
                d.picked[path] = { d.said[path] }
            else
                d.picked.all = true
                local name = pick({ "mode", "chats", "general" })
                d.choice[name] = nil
                if math.random(2) == 1 then
                    if name == "mode" then d.choice.mode = "chosen" else d.choice[name] = false end
                end
            end
            d.choice_changed = (d.choice_changed or 0) + 1
            local was = here
            here = d
            BookSync.saveDevice()
            here = was
        end
        for _step = 1, 40 do
            local i = math.random(3)
            local d, path = devices[i], placeOf(i)
            local what = math.random(10)
            if what <= 3 then
                written = written + 1
                d.books[path]["c" .. written] = "by " .. i
                kept[#kept + 1] = { d, path, "c" .. written }
            elseif what <= 5 then
                choose(d, path)
            elseif what == 6 and trouble == 0 and math.random(4) == 1 then
                cloud.files[LIST] = nil  -- (somebody tidied up)
            elseif what == 6 and trouble > 1 and path ~= BookSync.GENERAL and math.random(2) == 1 then
                d.said[path] = pick({ true, false })  -- (a backup, a file sync: nobody picked it)
            else
                if trouble % 2 == 1 and math.random(4) == 1 then
                    local requests = math.random(12)
                    cloud.fail = function()
                        requests = requests - 1
                        return requests < 0 and "unreached" or nil
                    end
                end
                local ends = trouble == 1 and math.random(6) == 1
                -- (stopped after some steps, or for one book, or whole; and the reader picks
                -- something while it runs)
                local left, meanwhile = math.random(4) == 1 and math.random(12) or 99, math.random(4) == 1
                local only = math.random(3) == 1 and path or nil
                local runs = { { d, function()
                    sync(d, cloud, function()
                        if meanwhile and math.random(6) == 1 then choose(d, placeOf(i)) end
                        if ends and math.random(4) == 1 then error("killed") end
                        left = left - 1
                        return left > 0
                    end, only)
                end } }
                if trouble > 1 and math.random(3) == 1 then
                    for n = 1, math.random(2) do
                        local other = devices[(i + n - 1) % 3 + 1]
                        runs[#runs + 1] = { other, function() sync(other, cloud) end }
                    end
                end
                atOnce(cloud, runs)
                cloud.fail = nil
            end
        end
        for _round = 1, 3 do
            for _i, d in ipairs(devices) do sync(d, cloud) end
        end
        local here_first = devices[1]
        local expected = {}
        for _i, name in ipairs({ "general", "one", "two" }) do
            local path = name == "general" and BookSync.GENERAL or "/1/" .. name
            local said = here_first.said[path]
            if name == "general" then said = here_first.choice.general end
            local goes = here_first.choice.chats ~= false
                and (said == true or said == nil and here_first.choice.mode ~= "chosen")
            if goes and next(here_first.books[path]) then expected[#expected + 1] = name .. ":" .. ids(here_first.books[path]) end
            for i, d in ipairs(devices) do
                local there = name == "general" and BookSync.GENERAL or "/" .. i .. "/" .. name
                TestRunner:assertEqual(d.said[there], here_first.said[path], "life " .. life .. ": one answer for " .. name)
                TestRunner:assertEqual(tostring(d.choice.mode) .. tostring(d.choice.chats) .. tostring(d.choice.general),
                    tostring(here_first.choice.mode) .. tostring(here_first.choice.chats) .. tostring(here_first.choice.general),
                    "life " .. life)
                if goes then TestRunner:assertEqual(ids(d.books[there]), ids(here_first.books[path]), "life " .. life) end
            end
            if name == "one" then
                TestRunner:assertEqual(here_first.said["/1/more/one"], here_first.said[path], "life " .. life .. ": the copy")
                if goes then TestRunner:assertEqual(ids(here_first.books["/1/more/one"]), ids(here_first.books[path]), "life " .. life) end
            end
        end
        TestRunner:assertEqual((inCloud(cloud):gsub("%w+:%f[%s%z]%s?", ""):gsub("%s+$", "")), table.concat(expected, " "), "life " .. life)
        for _i, chat in ipairs(kept) do
            TestRunner:assertTrue(chat[1].books[chat[2]][chat[3]] ~= nil, "life " .. life .. ": " .. chat[3] .. " is still there")
        end
    end
    math.randomseed()  -- (chance again, for whoever comes after)
end)

TestRunner:test("what the reader takes out stays out, whatever comes back: a device that has heard of it uploads nothing of it", function()
    local function pick(list) return list[math.random(#list)] end
    math.randomseed(tonumber(os.getenv("KOA_SEED")) or 20261228)
    for life = 1, tonumber(os.getenv("KOA_LIVES")) or 200 do
        local cloud, devices, written, olds = newCloud(), {}, 0, {}
        cloud.no_tags = life % 2 == 0
        for i = 1, 3 do
            devices[i] = newDevice({ ["/" .. i .. "/one"] = { ["o" .. i] = "x" }, ["/" .. i .. "/two"] = { ["t" .. i] = "x" },
                [BookSync.GENERAL] = { ["g" .. i] = "x" } })
            devices[i].choice, devices[i].heard = {}, {}
        end
        local function whole(d, pause) return sync(d, cloud, pause) end
        for _round = 1, 2 do
            for _i, d in ipairs(devices) do whole(d) end
        end
        -- All books and then fewer, or only the chosen ones and then fewer of them
        local chosen = math.random(2) == 1
        if chosen then
            local d = devices[1]
            d.choice.mode, d.choice.general, d.picked = "chosen", true, { all = true, ["/1/one"] = true, ["/1/two"] = true }
            d.said["/1/one"], d.said["/1/two"] = true, true
            for _round = 1, 2 do
                for _i, other in ipairs(devices) do whole(other) end
            end
        end
        local out = {}  -- { [name] = true }: what the reader took out
        for step = 1, 30 do
            local i = math.random(3)
            local d, name = devices[i], pick({ "one", "two", "general" })
            local path = name == "general" and BookSync.GENERAL or "/" .. i .. "/" .. name
            local what = math.random(12)
            if what <= 2 then
                written = written + 1
                d.books[path]["c" .. written] = "private"
            elseif what == 3 and step > 5 then
                -- Off, or no longer chosen, on whichever device
                local value = false
                if chosen and math.random(2) == 1 then value = nil end
                if name == "general" then d.choice.general, d.picked.all = value, true else d.said[path], d.picked[path] = value, { value } end
                d.choice_changed, out[name], d.heard[name] = (d.choice_changed or 0) + 1, true, true
            elseif what == 4 and name ~= "general" then
                d.said[path] = math.random(4) > 1 or nil  -- (an older copy of the book's own settings)
            elseif what == 5 and #olds > 0 then
                -- an older list: another device's upload that began long before
                cloud.files[LIST].text = pick(olds)
            else
                olds[#olds + 1] = cloud.files[LIST].text
                local asked = {}
                local put = cloud.door.put
                cloud.door.put = function(file, text)
                    if here == d then asked[#asked + 1] = file end
                    return put(file, text)
                end
                local r
                local runs = { { d, function() r = whole(d) end } }
                if math.random(3) == 1 then
                    local other = devices[i % 3 + 1]
                    runs[2] = { other, function() whole(other) end }
                end
                atOnce(cloud, runs)
                cloud.door.put = put
                for known in pairs(d.heard) do
                    TestRunner:assertEqual(table.concat(asked, " "):find("koassistant_" .. known .. "_", 1, true), nil,
                        "life " .. life .. ", step " .. step .. ": " .. known .. " is out")
                end
                -- (by now it has heard of all that this list says)
                if r.looked then
                    for _idx, known in ipairs({ "one", "two", "general" }) do
                        local at = known == "general" and BookSync.GENERAL or "/" .. i .. "/" .. known
                        if not SyncChoice.goes(at, "chats") then d.heard[known] = true end
                    end
                end
            end
        end
        for _round = 1, 3 do
            for _i, d in ipairs(devices) do whole(d) end
        end
        for name in pairs(out) do
            TestRunner:assertEqual(cloud.files["koassistant_" .. name .. "_chats.lua"], nil, "life " .. life .. ": " .. name)
            for i, d in ipairs(devices) do
                here = d
                local at = name == "general" and BookSync.GENERAL or "/" .. i .. "/" .. name
                TestRunner:assertFalse(SyncChoice.goes(at, "chats"), "life " .. life .. ": " .. name .. " on device " .. i)
            end
        end
    end
    math.randomseed()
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
local DIR = os.tmpname()
os.remove(DIR)
DIR = DIR .. "_cloud_sync"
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
        -- (`no_sign_in` = what its request for a key is answered; KOReader says nothing of it)
        local _one, code = require("socket.http").request({ code = s.no_sign_in or 200 })
        if code == 200 and not s.no_sign_in then go() end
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
        if s.get == "a login page" then
            local f = assert(io.open(file, "w"))
            f:write("\r\n<!DOCTYPE html><html><body>Welcome to our Wi-Fi</body></html>")
            f:close()
            return 200
        end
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
        ["util"] = { urlDecode = function(s) return s end, makePath = function(path)
                places[#places + 1] = path:match("[^/]+/[^/]+$")
                os.execute(string.format('mkdir -p "%s"', path))
            end,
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
        ["socket.http"] = { request = function(how) return 1, how.code end },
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
    os.execute(string.format('mkdir -p "%s"', DIR))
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

TestRunner:test("the login page of a Wi-Fi is no empty folder: nothing is sent there and called uploaded", function()
    withDoor(function(door, server)
        server.folders[BACKUPS], sizes["/here/a.koa"], server.get = true, 7, "a login page"
        TestRunner:assertEqual(told(putOne(door, "/here/a.koa")) .. " " .. table.concat(server.asked, " "), "nil unreached list get")
        server.get, server.asked = nil, {}
        TestRunner:assertEqual(told(putOne(door, "/here/a.koa")) .. " " .. table.concat(server.asked, " "), "true nil list get put",
            "a folder that is empty")
        server.asked = {}
        TestRunner:assertEqual(#door.list() .. " " .. table.concat(server.asked, " "), "1 list", "one with a backup is known by it")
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
        TestRunner:assertEqual(tostring(door.open()) .. " " .. table.concat(server.asked, " "), "true sign in")
        server.put = 409
        TestRunner:assertEqual(told(putOne(door, "/here/a.koa")), "nil not_taken", "it makes its folders itself: that is not the reason")
        -- (a login that is not valid any more is the reader's to put right; the rest passes)
        local request = require("socket.http").request
        for _idx, case in ipairs({ { 400, "refused" }, { 401, "refused" }, { "timeout", "unreached" }, { 503, "answered 503" },
                { 429, "pause" } }) do
            server.no_sign_in = case[1]
            TestRunner:assertEqual(told(door.open()), "nil " .. case[2], tostring(case[1]))
        end
        TestRunner:assertTrue(require("socket.http").request == request, "KOReader's request is as it was")
        server.no_sign_in = "closed"
        server.on_sign_in = function() network.online, network.connected = false, false end
        TestRunner:assertEqual(told(door.open()), "nil unreached", "the connection went away meanwhile")
        TestRunner:assertEqual(network.asked, 0)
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
