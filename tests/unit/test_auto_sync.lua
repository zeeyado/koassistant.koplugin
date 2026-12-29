--[[
Unit tests: when the sync between devices comes by itself (koassistant/storage/auto_sync.lua,
B1165), and how a sync goes on beside the app (`start` in koassistant/storage/cloud_sync.lua),
with a clock and a loop of the test's own.

- off as shipped: nothing is scheduled, nothing is asked
- the moments: a start, a book, a wake-up, a connection, something saved, the sleep, Wi-Fi
  that is about to go; one sync for several of them, none that would find nothing
- it waits for a backup, for an answer that arrives and for another sync, after a restore for
  the next start; it rests after a refusal
- each request is made in a child process: a stop drops what comes from the cloud and waits
  for what is on its way there; the reader's own sync goes before one nobody asked for
- which books a sync nobody asked for looks at, and when it looks at all of them

(What one sync does with the books: test_cloud_sync.lua. The real child processes and the
real moments: tests/scenarios/s75 and s90.)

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

local saved = {}
local function stand(t, name, value)
    saved[#saved + 1] = { t, name, rawget(t, name) }
    t[name] = value
end
local LOADED = package.loaded

-- ── A clock, a loop, a screen ────────────────────────────────────────────────

local now = 1000000
stand(os, "time", function(t) return t and error("not used here") or math.floor(now) end)
stand(LOADED, "ui/time", { now = function() return now * 1000 end, to_ms = function(t) return t end })

local tasks, screen = {}, {}
local UIManager = {}
function UIManager:scheduleIn(seconds, run) tasks[#tasks + 1] = { at = now + seconds, run = run, n = #tasks } end
function UIManager:unschedule(run)
    for i = #tasks, 1, -1 do
        if tasks[i].run == run then table.remove(tasks, i) end
    end
end
function UIManager:show(widget) screen[#screen + 1] = widget end
function UIManager:close(widget) widget.closed = true end
function UIManager:forceRePaint() end
stand(LOADED, "ui/uimanager", UIManager)
-- KOReader's loop, for some seconds
local function pass(seconds)
    local ends = now + seconds
    while true do
        local first
        for i, task in ipairs(tasks) do
            if task.at <= ends + 1e-6 and (not first or task.at < tasks[first].at) then first = i end
        end
        if not first then break end
        local task = table.remove(tasks, first)
        now = math.max(now, task.at)
        task.run()
    end
    now = ends
end
local widget = { new = function(_self, o) return o end }
stand(LOADED, "ui/widget/infomessage", widget)
stand(LOADED, "ui/widget/notification", widget)
local screen_state = { screen_saver_mode = false }
stand(LOADED, "device", screen_state)

local network = { connected = true }
stand(LOADED, "ui/network/manager", {
    isConnected = function() return network.connected end, isOnline = function() return network.connected end,
    willRerunWhenConnected = function() return false end, willRerunWhenOnline = function() return false end,
})

local features, plugin
local function newPlugin(file)
    return { ui = { document = file and { file = file } or nil, cloudstorage = { loadSettings = function() end } },
        settings = { readSetting = function() return features end }, afterSync = function(self, changed) self.synced = changed end }
end
stand(LOADED, "koassistant.ui.background_tasks", { pluginInstance = function() return plugin end })

local device  -- what BookSync keeps of this device
local BookSync = { GENERAL = "general chats", LIBRARY = "library chats", STORE_CODES = {},
    device = function() return device end, thisDevice = function() return { id = "me" } end }
stand(LOADED, "koassistant.storage.book_sync", BookSync)

local TestRunner = require("test_runner"):new()
print("")
print("  [the sync between devices by itself]")

-- ── When it comes ────────────────────────────────────────────────────────────

-- The cloud's side: `cloud.syncs` = how often one was started, `cloud.ends` = how each ends
-- (nil = it runs until `finish`)
local cloud
local CloudSync = {
    folder = function() return device.folder end,
    isRunning = function() return cloud.runs ~= nil end,
    isWriting = function() return cloud.writes == true end,
    isShort = function(why) return why == "unreached" or why == "answered 503" end,
    hurry = function(seconds) cloud.hurried[#cloud.hurried + 1] = seconds .. (cloud.runs and " while it runs" or "") end,
}
local function finish(report)
    local run = cloud.runs
    cloud.runs = nil
    if not report.why and not report.stopped then device.folder.last = { time = os.time() } end
    run.done(report)
end
function CloudSync.sync(of, opts)
    TestRunner:assertTrue(of == plugin and opts.quiet == true, "nobody asked for it")
    cloud.syncs, cloud.runs = cloud.syncs + 1, opts
    if cloud.ends then finish(cloud.ends) end
end
local AutoSync
local function fresh(file)
    now = now + 100000
    tasks, screen, device = {}, {}, { codes = { ["/a.epub"] = { "a" } }, folder = {} }
    features, plugin, network.connected = { cloud_sync_auto = true }, newPlugin(file), true
    cloud = { syncs = 0, hurried = {}, ends = {} }
    LOADED["koassistant.storage.cloud_sync"], LOADED["koassistant.storage.auto_sync"] = CloudSync, nil
    LOADED["koassistant.storage.backup_manager"], _G.KOAssistantStreaming = nil, nil
    CloudSync.in_child = true
    AutoSync = require("koassistant.storage.auto_sync")
end
stand(LOADED, "koassistant.storage.cloud_sync", CloudSync)
stand(LOADED, "koassistant.storage.auto_sync", nil)
stand(LOADED, "koassistant.storage.backup_manager", nil)
stand(_G, "KOAssistantStreaming", nil)

TestRunner:test("off as shipped, without a cloud folder, or with one for backups alone: nothing at all", function()
    for _idx, case in ipairs({ "off", "no folder", "no plugin" }) do
        fresh()
        if case == "off" then features = {} elseif case == "no folder" then device.folder = nil else plugin = nil end
        AutoSync.soon(0); AutoSync.saved(); AutoSync.soon(5, { 10, 30 }); AutoSync.beforeOffline()
        TestRunner:assertEqual(#tasks .. " " .. cloud.syncs .. " " .. #cloud.hurried, "0 0 0", case)
        AutoSync.beforeSleep()
        pass(1000)
        TestRunner:assertEqual(cloud.syncs, 0, case)
    end
    -- turned off, or the folder gone, between the call and its time
    fresh()
    AutoSync.soon(5)
    features = {}
    pass(10)
    TestRunner:assertEqual(cloud.syncs, 0)
end)

TestRunner:test("several moments at once are one sync, at the earliest of them", function()
    fresh()
    AutoSync.soon(5); AutoSync.soon(0); AutoSync.soon(20)
    pass(0)
    TestRunner:assertEqual(cloud.syncs, 1)
    pass(1000)
    TestRunner:assertEqual(cloud.syncs, 1)
end)

TestRunner:test("something was saved: half a minute later, and what is saved until then goes with it", function()
    fresh()
    AutoSync.saved()
    pass(20)
    AutoSync.saved()
    pass(9)
    TestRunner:assertEqual(cloud.syncs, 0)
    pass(1)
    TestRunner:assertEqual(cloud.syncs, 1, "not put off again and again")
    pass(1000)
    TestRunner:assertEqual(cloud.syncs, 1)
    -- what a sync itself writes here calls for none
    cloud.writes = true
    AutoSync.saved()
    pass(1000)
    TestRunner:assertEqual(cloud.syncs, 1)
end)

TestRunner:test("within a minute of the last one: only for what was saved here, or for a book this device has not looked at", function()
    fresh()
    AutoSync.soon(0)
    pass(30)
    AutoSync.soon(0)
    pass(0)
    TestRunner:assertEqual(cloud.syncs, 1, "a book opened and closed again")
    plugin = newPlugin("/a.epub")
    AutoSync.soon(0)
    pass(0)
    TestRunner:assertEqual(cloud.syncs, 1, "one that was among the last one's")
    plugin = newPlugin("/new.epub")
    AutoSync.soon(0)
    pass(0)
    TestRunner:assertEqual(cloud.syncs, 2, "one it could not know")
    AutoSync.saved()
    pass(30)
    TestRunner:assertEqual(cloud.syncs, 3)
    pass(60)
    AutoSync.soon(0)
    pass(0)
    TestRunner:assertEqual(cloud.syncs, 4)
end)

TestRunner:test("no connection yet after a wake-up: looked for again twice, and it asks for none", function()
    fresh()
    network.connected = false
    AutoSync.soon(5, { 10, 30 })
    pass(16)
    TestRunner:assertEqual(cloud.syncs, 0)
    network.connected = true
    pass(30)
    TestRunner:assertEqual(cloud.syncs, 1)
    network.connected = false
    pass(100)
    AutoSync.soon(5, { 10, 30 })
    pass(1000)
    TestRunner:assertEqual(cloud.syncs .. " " .. #tasks, "1 0", "and then it lets go")
    AutoSync.soon(0)
    pass(1000)
    TestRunner:assertEqual(cloud.syncs .. " " .. #tasks, "1 0", "a book opened without a connection")
    -- one opened right after a wake-up takes nothing from it
    AutoSync.soon(5, { 10, 30 })
    AutoSync.soon(0)
    pass(5)
    network.connected = true
    pass(10)
    TestRunner:assertEqual(cloud.syncs, 2)
end)

TestRunner:test("it waits while another sync runs, a backup is made or brought back, or an answer arrives", function()
    fresh()
    cloud.runs = {}
    AutoSync.soon(0)
    pass(60)
    TestRunner:assertEqual(cloud.syncs, 0, "another sync")
    cloud.runs = nil
    pass(10)
    TestRunner:assertEqual(cloud.syncs, 1)
    fresh()
    local locked = true
    LOADED["koassistant.storage.backup_manager"] = { isLocked = function() return locked end }
    AutoSync.soon(0)
    pass(600)
    TestRunner:assertEqual(cloud.syncs, 0, "a backup")
    locked = false
    pass(10)
    TestRunner:assertEqual(cloud.syncs, 1)
    fresh()
    _G.KOAssistantStreaming = 1
    AutoSync.soon(0)
    pass(60)
    TestRunner:assertEqual(cloud.syncs, 0, "an answer")
    pass(70)
    TestRunner:assertEqual(cloud.syncs, 1, "but not longer than two minutes")
end)

TestRunner:test("after a restore: none before KOReader is started again", function()
    fresh()
    AutoSync.saved()
    AutoSync.hold()
    pass(100)
    AutoSync.saved()
    AutoSync.soon(0)
    pass(100)
    AutoSync.beforeSleep()
    AutoSync.beforeOffline()
    TestRunner:assertEqual(cloud.syncs .. " " .. #cloud.hurried, "0 0")
    LOADED["koassistant.storage.auto_sync"] = nil
    AutoSync = require("koassistant.storage.auto_sync")
    AutoSync.soon(0)
    pass(1)
    TestRunner:assertEqual(cloud.syncs, 1, "the next start")
end)

TestRunner:test("what a sync did not bring to its end is still to be synced", function()
    fresh()
    AutoSync.saved()
    cloud.ends = { why = "unreached" }
    pass(30)
    TestRunner:assertEqual(cloud.syncs, 1)
    AutoSync.beforeSleep()
    TestRunner:assertEqual(cloud.syncs, 2, "at the next moment, however soon")
    cloud.ends = { stopped = true }
    AutoSync.beforeSleep()
    cloud.ends = {}
    AutoSync.beforeSleep()
    TestRunner:assertEqual(cloud.syncs, 4)
    AutoSync.beforeSleep()
    TestRunner:assertEqual(cloud.syncs, 4, "and then no more")
end)

TestRunner:test("after a refusal an hour goes by, or until the reader's own sync got through", function()
    for _idx, why in ipairs({ "refused", "pause", "full", "no_account" }) do
        fresh()
        cloud.ends = { why = why }
        AutoSync.saved()
        pass(30)
        AutoSync.beforeSleep()
        AutoSync.saved()
        pass(1800)
        TestRunner:assertEqual(cloud.syncs, 1, why)
        pass(1900)
        AutoSync.soon(0)
        pass(0)
        TestRunner:assertEqual(cloud.syncs, 2, why .. ", an hour later")
        pass(60)
        device.folder.last = { time = os.time() }
        AutoSync.soon(0)
        pass(0)
        TestRunner:assertEqual(cloud.syncs, 3, why .. ", after the reader's own")
    end
    -- what passes by itself refuses nothing. Where KOReader stands still for each request the server
    -- is not asked every time
    for in_child, syncs in pairs({ [true] = 2, [false] = 1 }) do
        for _idx, why in ipairs({ "unreached", "answered 503" }) do
            fresh()
            CloudSync.in_child, cloud.ends = in_child, { why = why }
            AutoSync.saved()
            pass(30)
            AutoSync.beforeSleep()
            TestRunner:assertEqual(cloud.syncs, syncs, why .. " " .. tostring(in_child))
        end
    end
end)

TestRunner:test("before the sleep and before Wi-Fi goes: what was saved, at once; KOReader waits for it a few seconds", function()
    fresh()
    AutoSync.beforeSleep()
    TestRunner:assertEqual(cloud.syncs, 0, "nothing was saved")
    AutoSync.beforeOffline()
    TestRunner:assertEqual(cloud.syncs .. " " .. table.concat(cloud.hurried, ","), "0 5", "one under way goes on for a moment")
    AutoSync.saved()
    cloud.ends, cloud.hurried = nil, {}
    AutoSync.beforeOffline()
    TestRunner:assertEqual(cloud.syncs .. " " .. table.concat(cloud.hurried, ","), "1 5,5 while it runs")
    finish({})
    pass(1000)
    TestRunner:assertEqual(cloud.syncs, 1, "and the one that was due has been")
end)

-- ── How a sync goes on beside the app ────────────────────────────────────────

local ROOT = os.tmpname()
os.remove(ROOT)
ROOT = ROOT .. "_run"
os.execute("mkdir -p '" .. ROOT .. "'")
local function modeOf(path)
    local pipe = io.popen("test -d '" .. path .. "' && echo directory || (test -f '" .. path .. "' && echo file)")
    local mode = pipe:read("*l")
    pipe:close()
    return mode
end
stand(LOADED, "libs/libkoreader-lfs", {
    attributes = function(path) return modeOf(path) end, rmdir = function(path) os.remove(path) end,
    dir = function(path)
        local pipe = io.popen("ls -a '" .. path .. "'")
        return function() return pipe:read("*l") end
    end,
})
stand(LOADED, "koassistant.storage.update_checker", { purgeTree = function(path)
    assert(path:sub(1, #ROOT + 1) == ROOT .. "/", path)
    os.execute("rm -r '" .. path .. "'")
end })
stand(LOADED, "datastorage", { getDataDir = function() return ROOT end })
stand(LOADED, "util", { makePath = function(path) os.execute("mkdir -p '" .. path .. "'") end, urlDecode = function(s) return s end,
    tableDeepCopy = function(t) local out = {}; for k, v in pairs(t) do out[k] = v end; return out end })
stand(LOADED, "ffi/sha2", { md5 = function(s) return (("%x"):format(#s) .. s:gsub("[^%w]", "") .. ("0"):rep(16)) end })
stand(LOADED, "dump", function(v)
    local function dumped(x)
        if type(x) ~= "table" then return type(x) == "string" and string.format("%q", x) or tostring(x) end
        local out = {}
        for key, value in pairs(x) do out[#out + 1] = "[" .. dumped(key) .. "]=" .. dumped(value) end
        return "{" .. table.concat(out, ",") .. "}"
    end
    return dumped(v)
end)
stand(LOADED, "koassistant.books.book_groups", { groupsFor = function(path) return path == "/vol 2" and { { books = { "/vol 1", "/vol 2" } } } or {} end })
local told_of  -- what the reader's other devices are said to have changed (SyncChoice.newsIn)
stand(LOADED, "koassistant.storage.sync_choice", {
    newsIn = function() return told_of end, answered = function() return { "/answered" } end, wordOf = function() end,
    settled = function(mark) device.settled = mark or "nothing" end, goes = function() return true end,
})
stand(LOADED, "koassistant.storage.sync_join", nil)
for _idx, name in ipairs({ "saveDevice", "forgetGone", "books", "written", "isNews", "codeOf", "waiting" }) do BookSync[name] = false end
function BookSync.saveDevice() device.saved = (device.saved or 0) + 1 end
function BookSync.forgetGone() device.forgot = true end
function BookSync.books() return { "/a.epub", "/b.epub", "/c.epub" } end
function BookSync.written() return device.written or {} end
function BookSync.isNews(_path, parts) return parts ~= nil and parts.chats == "new" end
function BookSync.codeOf(path) device.asked_code = path end
function BookSync.waiting() return {} end

LOADED["koassistant.storage.cloud_sync"] = nil
local Real = require("koassistant.storage.cloud_sync")
TestRunner:test("what passes by itself is told to nobody and rests for nothing; a server that asks for a pause gets one", function()
    for why, is_short in pairs({ unreached = true, busy = true, ["answered 500"] = true, ["answered 503"] = true, broke_off = true,
            pause = false, refused = false, full = false, ["answered 418"] = false }) do
        TestRunner:assertEqual(Real.isShort(why) == true, is_short, why)
    end
    TestRunner:assertEqual(Real.isShort(nil) == true, false)
end)
local SyncJoin = require("koassistant.storage.sync_join")
local LIST = "koassistant_books.lua"

-- The server, and the child processes that ask it: each request takes `server.takes` seconds
local server, children
local provider = { type = "webdav", run = function(done) server.signed_in = true; done() end }
function provider.downloadFile(url, file)
    server.asked[#server.asked + 1], server.account = "get " .. url:match("[^/]+$"), provider.base
    local text = server.files[url:match("[^/]+$")]
    if not text then return 404 end
    local f = assert(io.open(file, "w"))
    f:write(text)
    f:close()
    return 200, "tag"
end
function provider.uploadFile(_url, file)
    server.asked[#server.asked + 1] = "put " .. file:match("[^/]+$")
    local f = assert(io.open(file))
    server.files[file:match("[^/]+$")] = f:read("*a")
    f:close()
    return 201
end
function provider.deleteFile(url) server.files[url:match("[^/]+$")] = nil; return true end
stand(LOADED["ffi/util"], "usleep", function(us) now = now + us / 1e6 end)
stand(LOADED, "koassistant.ui.waiting", {
    child = function(task)
        if server.no_child then return nil end
        local child = { ends = now + server.takes }
        children[#children + 1] = child
        function child.ended()
            if child.stopped or child.over then return true end
            if now < child.ends then return false end
            child.over = true
            if not server.dies then child.results = table.pack(task()) end
            return true
        end
        function child.stop() child.stopped = true end
        return child
    end,
    message = function(o) o.is_message = true; return o end,
})

local run  -- what the sync does with the books, in the test's words
local ran  -- what it was given: { paths, whole }
local function reportOf(fields)
    local report = { came = {}, went = {}, gone = {}, removed = {}, dropped = {}, failed = {}, changed = {}, wiped = {}, looked = true,
        settled = true, wrote = "w1" }
    for key, value in pairs(fields or {}) do report[key] = value end
    return report
end
local function begin(o)
    o = o or {}
    now = now + 100000
    tasks, screen, children = {}, {}, {}
    device = { codes = {}, folder = { name = "My Cloud", type = "webdav", account = nil, url = "/KOA", epoch = "e",
        whole = true, looked = os.time(), wrote = "w1" } }
    features, plugin, network.connected, screen_state.screen_saver_mode = {}, newPlugin(o.book), true, false
    server = { takes = 1, asked = {}, files = { [LIST] = SyncJoin.encode({ books = o.books or {}, writes = { me = "w1" } }) } }
    local account = { name = "My Cloud", type = "webdav", address = "https://a", username = "me", url = "/KOA" }
    plugin.ui.cloudstorage.servers, plugin.ui.cloudstorage.providers = { account }, { webdav = provider }
    device.folder.account = SyncJoin.fingerprint({ "webdav", "https://a", "me" })
    told_of, ran, Real.in_child = {}, nil, true
    run = function(job)
        local file = SyncJoin.fetch(job.door, LIST, {})
        ran = job.paths(file)
        return reportOf()
    end
end
local function runs(job) return run(job) end
Real.run = runs
local function sync(opts)
    local ended
    opts = opts or {}
    opts.done = function(report) ended = report end
    Real.sync(plugin, opts)
    return function() return ended end
end
local function quietly() return sync({ quiet = true }) end
local function words()
    local out = {}
    for _idx, shown in ipairs(screen) do out[#out + 1] = shown.is_message and "<message>" or tostring(shown.text):match("[^\n]*") end
    return table.concat(out, " | ")
end

TestRunner:test("a sync nobody asked for, with nothing new: one request beside the app, no word, nothing written down", function()
    begin()
    -- (KOReader was ended in the middle of a transfer, some time ago)
    os.execute("mkdir -p '" .. ROOT .. "/koassistant_sync/7'")
    local left = assert(io.open(ROOT .. "/koassistant_sync/7/koassistant_b_chats.lua", "w"))
    left:write("a reader's chats")
    left:close()
    local ended = quietly()
    pass(0.5)
    TestRunner:assertEqual(#server.asked .. " " .. #children .. " " .. tostring(Real.isRunning()), "0 1 true", "the app goes on")
    pass(5)
    TestRunner:assertTrue(ended() ~= nil)
    TestRunner:assertEqual(table.concat(server.asked, ",") .. " " .. #screen .. " " .. tostring(Real.isRunning()), "get " .. LIST .. " 0 false")
    TestRunner:assertEqual(modeOf(ROOT .. "/koassistant_sync"), nil, "nothing of the way there is left on the disk")
    -- (once in an hour the device's own file is written all the same: when it last synced)
    TestRunner:assertEqual(device.saved, 1)
    -- (a child process that was stopped a moment ago can still write there)
    os.execute("mkdir -p '" .. ROOT .. "/koassistant_sync/77/x'")
    quietly()
    pass(5)
    TestRunner:assertEqual(device.saved, 1)
    TestRunner:assertEqual(modeOf(ROOT .. "/koassistant_sync/77/x"), "directory", "only the first one clears up")
    os.execute("rm -r '" .. ROOT .. "/koassistant_sync'")
end)

TestRunner:test("what it looks at: the open book, the chats without a book, what was written here, what the list calls news", function()
    begin({ book = "/open", books = { b = { parts = { chats = "new" } }, c = { parts = { chats = "old" } } } })
    device.codes = { ["/b.epub"] = { "b" }, ["/c.epub"] = { "c" }, ["/d.epub"] = { "d" } }
    device.written, told_of = { ["/w.epub"] = true }, { d = true }
    quietly()
    pass(5)
    table.sort(ran)
    TestRunner:assertEqual(table.concat(ran, " "), "/b.epub /d.epub /open /w.epub general chats library chats")
    -- the other volumes of a book are asked for their codes: an X-Ray of a series names them
    begin({ book = "/vol 2" })
    quietly()
    pass(5)
    TestRunner:assertEqual(device.asked_code, "/vol 2")
    TestRunner:assertEqual(#ran, 3)
end)

TestRunner:test("it looks at every book the first time, after a change of what syncs, where the list was lost, once a week; and by hand", function()
    local cases = {
        first = function() device.folder.whole = nil end,
        ["what syncs was changed here"] = function() device.choice_changed = "m" .. now end,
        ["and on another device"] = function() told_of = true end,
        ["the list was lost"] = function() device.folder.wrote = "w0" end,
        ["a week"] = function() device.folder.looked = os.time() - 8 * 86400 end,
        ["by hand"] = function() end,
    }
    for name, change in pairs(cases) do
        begin()
        change()
        sync({ quiet = name ~= "by hand" or nil })
        pass(5)
        TestRunner:assertEqual(#ran .. " " .. tostring(device.forgot), "6 true", name)  -- (the two stores, three books, one answered)
        TestRunner:assertTrue(device.settled ~= nil and os.time() - device.folder.looked < 10, name)
        ran = nil
        quietly()
        pass(5)
        TestRunner:assertEqual(#ran, 2, name .. ": and then what is new alone")
    end
    -- one that did not get to its end comes again, but not at every turn
    begin()
    device.folder.whole = nil
    local whole = run
    run = function(job) whole(job); return reportOf({ looked = false, settled = false, why = "unreached" }) end
    quietly()
    pass(5)
    TestRunner:assertEqual(#ran .. " " .. tostring(device.folder.whole), "6 nil")
    quietly()
    pass(5)
    TestRunner:assertEqual(#ran, 2)
    pass(3600)
    quietly()
    pass(5)
    TestRunner:assertEqual(#ran, 6, "an hour later")
end)

TestRunner:test("a file that fails by itself: an hour without it, unless the reader asks", function()
    begin({ book = "/open" })
    local look = run
    run = function(job) look(job); return reportOf({ failed = { { path = "/open", why = "too_large" } } }) end
    quietly()
    pass(5)
    TestRunner:assertEqual(#ran, 3)
    run = look
    quietly()
    pass(5)
    TestRunner:assertEqual(#ran, 2)
    sync()
    pass(5)
    TestRunner:assertEqual(#ran, 7)
    quietly()
    pass(5)
    TestRunner:assertEqual(#ran, 3, "it went through")
end)

-- A sync that brings some files here and there, one after the other
local function files(...)
    local ways = { ... }
    return function(job)
        for i, way in ipairs(ways) do
            if not job.pause(tostring(i), true) then return reportOf({ stopped = true, looked = false }) end
            local ok, why
            if way == "get" then ok, why = job.door.get("x" .. i) else ok, why = job.door.put("x" .. i, "text") end
            if not ok then return reportOf({ looked = false, stopped = why == "stopped" or nil, why = why ~= "stopped" and why or nil }) end
        end
        return reportOf()
    end
end

TestRunner:test("Cancel: what comes from the cloud is dropped at once, what is on its way there arrives whole", function()
    for way, expected in pairs({ get = "true 0", put = "nil 1" }) do
        begin()
        run, server.takes = files(way, way, way), 60
        local ended = sync()
        TestRunner:assertEqual(words(), "<message>")
        pass(10)
        screen[1].dismiss_callback()
        pass(1)
        TestRunner:assertEqual(tostring(ended() ~= nil), tostring(way == "get"), way)
        pass(60)
        TestRunner:assertEqual(tostring(children[1].stopped) .. " " .. #server.asked, expected, way)
        TestRunner:assertEqual(ended().stopped, true)
        TestRunner:assertTrue(screen[1].closed and not Real.isRunning())
        TestRunner:assertEqual(device.folder.trouble, nil, "that is nothing wrong")
    end
end)

TestRunner:test("a sync that is stopped knows it in the middle of a file, before that file is joined", function()
    for name, stop in pairs({ ["turned off"] = Real.turnOff, ["a restore"] = Real.makeWay }) do
        begin()
        local said = {}
        server.takes = 5
        run = function(job)
            said[1] = tostring(job.isStopped())
            job.door.put("x1", "text")
            said[2] = tostring(job.isStopped())
            return reportOf({ stopped = true, looked = false })
        end
        quietly()
        pass(1)
        stop()
        pass(10)
        TestRunner:assertEqual(table.concat(said, " "), "false true", name)
    end
end)

TestRunner:test("KOReader is closed while a book's file goes up: the next sync looks at every book", function()
    begin()
    local look = run
    run, server.takes = function(job) job.begins(); job.door.put("x1", "text") end, 1000
    quietly()
    pass(5)
    TestRunner:assertEqual(device.saved .. " " .. tostring(device.folder.wrote ~= "w1"), "1 true", "noted before the file goes")
    -- the next start of KOReader
    tasks, run, server.takes, ran = {}, look, 1, nil
    LOADED["koassistant.storage.cloud_sync"] = nil
    Real = require("koassistant.storage.cloud_sync")
    Real.run, Real.in_child = runs, true
    quietly()
    pass(5)
    TestRunner:assertEqual(#ran, 6)
    -- one that came to its end: the list has its mark, and the next looks at what is new alone
    begin()
    run = look
    quietly()
    pass(5)
    TestRunner:assertEqual(device.saved, 1, "(once in an hour in any case)")
    run = function(job) look(job); job.begins(); return reportOf({ wrote = "w1" }) end
    quietly()
    pass(5)
    TestRunner:assertEqual(device.saved .. " " .. device.folder.wrote, "3 w1")
end)

TestRunner:test("a Wi-Fi with a login page answers with that page: it is no file of ours, and nothing is written over", function()
    for _idx, page in ipairs({ "<!DOCTYPE html><html><body>Please log in</body></html>", "\239\187\191\r\n <html></html>" }) do
        begin()
        server.files[LIST] = page
        run = function(job)
            local file, why = SyncJoin.fetch(job.door, LIST, {})
            return reportOf({ looked = file ~= nil, why = why })
        end
        local ended = quietly()
        pass(5)
        TestRunner:assertEqual(ended().why .. " " .. words() .. "|" .. tostring(device.folder.trouble), "unreached |nil")
        TestRunner:assertEqual(server.files[LIST], page)
    end
end)

TestRunner:test("KOReader's own Cloud storage, open meanwhile: it keeps its account, and the sync has ours", function()
    begin()
    local its_window = { address = "https://another" }
    provider.base, Real.in_child = its_window, false  -- (in a child process it is another KOReader's)
    quietly()
    pass(5)
    TestRunner:assertEqual(server.account.address, "https://a")
    TestRunner:assertTrue(provider.base == its_window)
    provider.base = nil
end)

TestRunner:test("the reader's Sync Now goes before one nobody asked for, and waits for its upload", function()
    begin()
    run, server.takes = files("put", "put", "put"), 20
    local first = quietly()
    pass(5)
    TestRunner:assertEqual(#children .. " " .. #screen, "1 0")
    local second = sync()
    TestRunner:assertEqual(words(), "<message>")
    pass(10)
    TestRunner:assertEqual(#children .. " " .. #server.asked, "1 0", "the file on its way first")
    pass(10)
    TestRunner:assertEqual(tostring(first().stopped) .. " " .. tostring(second()), "true nil")
    pass(70)
    TestRunner:assertEqual(table.concat(server.asked, ","), "put x1,put x1,put x2,put x3")
    TestRunner:assertEqual(second().stopped, nil)
    -- a second tap, and one nobody asked for, leave it alone
    begin()
    run, server.takes = files("put"), 20
    sync()
    pass(5)
    TestRunner:assertEqual(quietly()(), nil)
    TestRunner:assertEqual(words(), "<message>")
    sync()
    TestRunner:assertEqual(words(), "<message> | A sync is already in progress.")
    pass(30)
    TestRunner:assertEqual(#server.asked, 1)
end)

TestRunner:test("before Wi-Fi goes KOReader waits for it, some seconds and no longer; a restore can have it end", function()
    begin()
    run, server.takes = files("put", "put"), 1
    local ended = quietly()
    local since = now
    TestRunner:assertEqual(Real.hurry(5), true)
    TestRunner:assertTrue(ended() ~= nil and now - since < 3, "it does not wait for KOReader's loop")
    TestRunner:assertEqual(#server.asked, 2)
    begin()
    run, server.takes = files("put"), 60
    quietly()
    since = now
    TestRunner:assertEqual(Real.hurry(5), false)
    TestRunner:assertTrue(now - since < 7, "a slow server")
    TestRunner:assertEqual(Real.makeWay(), false, "an upload that does not come to its end")
    pass(60)
    TestRunner:assertEqual(Real.isRunning(), false, "(it was told to stop)")
    TestRunner:assertEqual(Real.makeWay(), true, "none runs")
    begin()
    run, server.takes = files("get", "get"), 60
    ended = quietly()
    pass(1)
    TestRunner:assertEqual(Real.makeWay(), true)
    TestRunner:assertEqual(ended().stopped, true)
    begin()
    run, server.takes = files("get"), 60
    ended = sync()
    pass(1)
    TestRunner:assertEqual(Real.makeWay(), false, "the reader's own sync is not ended for them")
    TestRunner:assertEqual(ended(), nil)
    pass(100)
end)

TestRunner:test("no child process: the reader's sync goes on in the app, one nobody asked for waits; on macOS both are made there", function()
    begin()
    run, server.no_child = files("put"), true
    TestRunner:assertEqual(#server.asked, 0)
    local ended = quietly()
    pass(5)
    TestRunner:assertEqual(ended().why .. " " .. #server.asked .. " " .. #screen, "busy 0 0")
    sync()
    pass(5)
    TestRunner:assertEqual(#server.asked, 1)
    begin()
    run, Real.in_child = files("put"), false
    quietly()
    pass(5)
    TestRunner:assertEqual(#server.asked .. " " .. #children, "1 0")
    -- one that ends without an answer: as if the server had not answered
    begin()
    run, server.dies = files("get"), true
    ended = quietly()
    pass(5)
    TestRunner:assertEqual(ended().why, "unreached")
end)

TestRunner:test("what the reader is told of one nobody asked for: what came, and once what needs them", function()
    local function quiet(fields)
        begin()
        run = function() return reportOf(fields) end
        quietly()
        pass(5)
        return words()
    end
    TestRunner:assertEqual(quiet({}), "")
    TestRunner:assertTrue(quiet({ came = { chat = 1 }, changed = { ["/a.epub"] = true } }):find("1", 1, true) ~= nil, words())
    TestRunner:assertEqual(plugin.synced["/a.epub"], true)
    TestRunner:assertEqual(quiet({ why = "unreached", looked = false }), "")
    TestRunner:assertEqual(quiet({ why = "full", looked = false }), "Sync between devices")
    TestRunner:assertEqual(device.folder.trouble, "full", "and the tile has its sign")
    TestRunner:assertEqual(quiet({ why = "full", looked = false }), "", "not at every sync")
    -- over the sleep screen goes nothing
    begin()
    screen_state.screen_saver_mode = true
    run = function() return reportOf({ came = { chat = 1 } }) end
    quietly()
    pass(5)
    TestRunner:assertEqual(words(), "")
    -- (what the reader's own Sync Now has to say waits for them)
    sync()
    pass(60)
    TestRunner:assertEqual(words(), "<message>")
    screen_state.screen_saver_mode = false
    pass(6)
    TestRunner:assertEqual(#screen, 2)
    pass(60)
    TestRunner:assertEqual(#screen, 2, "said once")
end)

TestRunner:test("turned off, or another folder picked, while it runs: it ends, and what it saw counts for nothing", function()
    for name, change in pairs({
        off = Real.turnOff, removed = Real.removeFolder, ["another folder"] = function()
            Real.setFolder({ name = "Other", type = "webdav", address = "https://b", username = "me", url = "/Else" })
        end, ["a backup brought back"] = Real.startOver,
    }) do
        begin()
        server.takes = 5
        run = function(job)
            job.door.put("x1", "text")
            return job.pause(nil, true) and reportOf() or reportOf({ stopped = true, wrote = "w2" })
        end
        local folder = device.folder
        folder.whole, folder.wrote = nil, "w1"
        local ended = quietly()
        pass(1)
        change()
        pass(10)
        TestRunner:assertEqual(ended().stopped, true, name)
        TestRunner:assertEqual(Real.isRunning(), false, name)
        if name == "a backup brought back" then
            TestRunner:assertEqual(tostring(folder.whole) .. " " .. folder.wrote, "nil w1", name)
        end
        TestRunner:assertTrue(name ~= "another folder" or device.folder.wrote == nil, name)
    end
end)

os.execute("rm -rf '" .. ROOT .. "'")
LOADED["koassistant.storage.sync_join"] = nil
for i = #saved, 1, -1 do saved[i][1][saved[i][2]] = saved[i][3] end

TestRunner:summary()
return TestRunner.failed == 0
