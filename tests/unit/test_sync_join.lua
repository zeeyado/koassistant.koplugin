--[[
Unit tests: koassistant/storage/sync_join.lua (sync between devices, B506)

- a record's fingerprint is the same whatever the order of its fields
- a file of the folder is read as values: nothing in it runs, a newer shape and
  a broken file are told apart
- the join: who changed a record since the last sync decides; both did = the
  kind's rule; gone from one side = deleted, unless changed since; nothing
  remembered = both together, nothing deleted; what is in use here waits, and a
  chat that is open in a window is sent all the same
- a file is opened and its records' fingerprints are taken where it arrives, and one
  that is at hand is not asked for again
- the exchange: work done offline on three devices reaches all of them, in any
  order; another device writing in between, a server that does not know its own
  tags, an upload that was written over, a folder that was emptied, a file that
  was cut off, a device that was away for hundreds of uploads
- a long random life of three devices on each kind of server: they end up with
  the same chats, and no message anybody wrote is missing

Run: lua tests/run_tests.lua --unit
]]

local plugin_dir
do
    local script_path = debug.getinfo(1, "S").source:match("@?(.*)")
    local tests_dir = (script_path:match("(.+)/[^/]+$") or "."):match("(.+)/[^/]+$") or "."
    plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({ plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua",
        package.path }, ";")
end
require("mock_koreader")

-- Stand-ins that tell one text from another, put back at the end
local saved = { sha2 = package.loaded["ffi/sha2"], dump = package.loaded["dump"] }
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
    elseif type(v) == "string" then
        return string.format("%q", v)
    end
    return tostring(v)
end
package.loaded["dump"] = dump
package.loaded["koassistant.storage.sync_join"] = nil
package.loaded["koassistant.storage.book_sync"] = nil
local SyncJoin = require("koassistant.storage.sync_join")
local chats = require("koassistant.storage.book_sync")._parts.chats

local TestRunner = require("test_runner"):new()
print("")
print("  [sync between devices: the join]")

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end
local function count(t) local n = 0; for _k in pairs(t) do n = n + 1 end; return n end

-- ── A folder in a cloud, and devices ─────────────────────────────────────────

-- how = "tags" (a server that keeps two devices apart), "blind" (the last one
-- wins), "confused" (it refuses every tag, its own too)
local function newCloud(how)
    local cloud = { files = {}, tag = 0, how = how, puts = 0, gets = 0 }
    function cloud:door()
        return {
            get = function(name, open)
                local file = cloud.files[name]
                cloud.gets = cloud.gets + 1
                if cloud.before_put then
                    local fn = cloud.before_put
                    cloud.before_put = nil
                    -- (another device's whole sync, between this one's get and its put)
                    cloud.then_run = fn
                end
                if not file then return "absent" end
                local tag, found = how ~= "blind" and file.tag or nil, nil
                -- (every second time it is opened where it arrives, as a child process does it)
                if cloud.gets % 2 == 0 then
                    cloud.opens = true
                    found = open(file.text)
                    cloud.opens = nil
                end
                return "there", not (found and found.file) and file.text or nil, tag, found
            end,
            put = function(name, text, etag)
                if type(text) == "function" then text = text() end
                if cloud.down then return nil, "connection" end
                if cloud.then_run then
                    local fn = cloud.then_run
                    cloud.then_run = nil
                    fn()
                end
                local file = cloud.files[name]
                if etag and (how == "confused" or not file or file.tag ~= etag) then return "changed" end
                cloud.tag, cloud.puts = cloud.tag + 1, cloud.puts + 1
                cloud.files[name] = { text = text, tag = "t" .. cloud.tag }
                return "done"
            end,
        }
    end
    return cloud
end

local clock = 1000
local function newDevice(name)
    -- windows = { [id] = the chat as an open window has it: its next answer is saved behind
    -- the messages it knows, whatever the store has by then }
    local d = { name = name, records = {}, memory = nil, windows = {} }
    function d:open(id) d.windows[id] = copy(d.records[id]) end
    function d:close(id) d.windows[id] = nil end
    function d:store()
        return {
            memory = d.memory,
            how = {
                print = chats.print, row = chats.row,
                settle = function(...) return chats.settle({}, ...) end,
                leave = function(id) return d.busy and d.busy[id] end,
                keeps = function(id) return d.windows[id] ~= nil end,
            },
            read = function()
                if d.unreadable then return nil, "unreadable_here" end
                return copy(d.records)
            end,
            apply = function(changes)
                for id, record in pairs(changes) do d.records[id] = record and copy(record) or nil end
                return true
            end,
            remember = function(mark, held) d.memory = { mark = mark, held = held } end,
        }
    end
    function d:sync(cloud) return SyncJoin.exchange(cloud:door(), "koassistant_x_chats.lua", d:store()) end
    function d:say(id, text)
        clock = clock + 1
        local chat = d.windows[id] or d.records[id] or { id = id, title = "Chat " .. id, messages = {}, tags = {} }
        d.records[id] = chat
        chat.messages[#chat.messages + 1] = { role = "user", content = text }
        chat.messages[#chat.messages + 1] = { role = "assistant", content = "To " .. text }
        chat.timestamp = clock
        if d.windows[id] then d.records[id] = copy(chat) end
    end
    function d:ids()
        local ids = {}
        for id in pairs(d.records) do ids[#ids + 1] = id end
        table.sort(ids)
        return table.concat(ids, " ")
    end
    return d
end
local function sameEverywhere(...)
    local first
    for _i, d in ipairs({ ... }) do
        local print = SyncJoin.fingerprint(d.records)
        first = first or print
        if print ~= first then return false end
    end
    return true
end

-- ── Fingerprints and files ───────────────────────────────────────────────────

TestRunner:test("a record's fingerprint: the order of its fields is nothing, everything else counts", function()
    local a = SyncJoin.fingerprint({ b = 1, a = { "x", "y" }, c = true })
    TestRunner:assertEqual(SyncJoin.fingerprint({ c = true, a = { "x", "y" }, b = 1.0 }), a)
    TestRunner:assertTrue(SyncJoin.fingerprint({ b = 1, a = { "y", "x" }, c = true }) ~= a, "order in a list")
    TestRunner:assertTrue(SyncJoin.fingerprint({ b = "1", a = { "x", "y" }, c = true }) ~= a, "a number is no text")
    TestRunner:assertTrue(SyncJoin.fingerprint({ "ab", "c" }) ~= SyncJoin.fingerprint({ "a", "bc" }), "where a text ends")
end)

TestRunner:test("a file is read as values, and nothing in it can run", function()
    local ran = false
    _G.koa_probe = function() ran = true end
    local data, why = SyncJoin.decode("koa_probe() return { v = 1 }")
    _G.koa_probe = nil
    TestRunner:assertEqual(ran, false)
    TestRunner:assertEqual(data, nil)
    TestRunner:assertEqual(why, "unreadable")
    TestRunner:assertEqual(select(2, SyncJoin.decode(string.dump(function() return { v = 1 } end))), "unreadable")
    TestRunner:assertEqual(select(2, SyncJoin.decode("<html>Log in to the hotel's network</html>")), "unreadable")
    TestRunner:assertEqual(select(2, SyncJoin.decode("return { v = 99 }")), "newer")
    TestRunner:assertEqual(SyncJoin.decode(SyncJoin.encode({ records = { a = { 1, "]]\n\"" } } })).records.a[2], "]]\n\"")
end)

-- ── Two and three devices ────────────────────────────────────────────────────

TestRunner:test("work done offline on three devices reaches all of them, whoever comes first", function()
    for _i, order in ipairs({ { 1, 2, 3 }, { 3, 1, 2 }, { 2, 3, 1 } }) do
        local cloud = newCloud("tags")
        local d = { newDevice("Kobo"), newDevice("phone"), newDevice("Boox") }
        d[1]:say("k", "from the Kobo")
        d[2]:say("p", "from the phone")
        d[3]:say("b", "from the Boox")
        for _round = 1, 2 do
            for _j, n in ipairs(order) do assert(d[n]:sync(cloud)) end
        end
        for n = 1, 3 do TestRunner:assertEqual(d[n]:ids(), "b k p", "device " .. n) end
        TestRunner:assertTrue(sameEverywhere(d[1], d[2], d[3]))
    end
end)

TestRunner:test("nothing changed: nothing is sent", function()
    local cloud, a, b = newCloud("tags"), newDevice("a"), newDevice("b")
    a:say("x", "one")
    a:sync(cloud); b:sync(cloud)
    local puts = cloud.puts
    local r = a:sync(cloud)
    TestRunner:assertEqual(cloud.puts, puts)
    TestRunner:assertEqual(#r.came + #r.went + #r.gone + #r.removed, 0)
end)

TestRunner:test("deleted on one device: gone from the others; changed since on another: it stays", function()
    local cloud, a, b, c = newCloud("tags"), newDevice("a"), newDevice("b"), newDevice("c")
    a:say("x", "one"); a:say("y", "two")
    a:sync(cloud); b:sync(cloud); c:sync(cloud)
    a.records.x = nil
    b.records.y = nil
    c:say("y", "and more")
    a:sync(cloud); b:sync(cloud); c:sync(cloud); a:sync(cloud); b:sync(cloud)
    TestRunner:assertEqual(a:ids(), "y")
    TestRunner:assertTrue(sameEverywhere(a, b, c))
    TestRunner:assertEqual(#a.records.y.messages, 4)
end)

TestRunner:test("a chat that went on in two places: two chats, nothing said is lost", function()
    local cloud, a, b = newCloud("tags"), newDevice("a"), newDevice("b")
    a:say("x", "one")
    a:sync(cloud); b:sync(cloud)
    a:say("x", "only on a")
    b:say("x", "only on b")
    a:sync(cloud); b:sync(cloud); a:sync(cloud)
    TestRunner:assertTrue(sameEverywhere(a, b))
    TestRunner:assertEqual(count(a.records), 2)
    TestRunner:assertEqual(a.records.x.messages[3].content, "only on b", "the newer one keeps its place")
    for id, chat in pairs(a.records) do
        if id ~= "x" then
            TestRunner:assertEqual(chat.messages[3].content, "only on a")
            TestRunner:assertEqual(chat.title, "Chat x (other version)")
            TestRunner:assertEqual(chat.id, id)
        end
    end
end)

TestRunner:test("renamed here, gone on with there: both", function()
    local cloud, a, b = newCloud("tags"), newDevice("a"), newDevice("b")
    a:say("x", "one")
    a:sync(cloud); b:sync(cloud)
    a.records.x.title, a.records.x.starred = "Who is she?", true
    b:say("x", "two")
    a:sync(cloud); b:sync(cloud); a:sync(cloud)
    TestRunner:assertTrue(sameEverywhere(a, b))
    TestRunner:assertEqual(count(a.records), 1)
    TestRunner:assertEqual(a.records.x.title, "Who is she?")
    TestRunner:assertEqual(a.records.x.starred, true)
    TestRunner:assertEqual(#a.records.x.messages, 4)
end)

TestRunner:test("a record in use here is left alone, and settled the next time", function()
    local cloud, a, b = newCloud("tags"), newDevice("a"), newDevice("b")
    a:say("x", "one")
    a:sync(cloud); b:sync(cloud)
    a:say("x", "two")
    a:sync(cloud)
    b.busy = { x = true }
    b:sync(cloud)
    TestRunner:assertEqual(#b.records.x.messages, 2)
    b.records.x = nil
    b:sync(cloud)
    TestRunner:assertTrue(SyncJoin.decode(cloud.files["koassistant_x_chats.lua"].text).records.x ~= nil, "not taken for deleted")
    b.busy = nil
    b:sync(cloud)
    TestRunner:assertEqual(#(b.records.x or { messages = {} }).messages, 4)
end)

TestRunner:test("a chat that is open in a window is sent, and what is new for it waits", function()
    local cloud, a, b = newCloud("tags"), newDevice("a"), newDevice("b")
    a:say("x", "one"); a:say("y", "two")
    a:sync(cloud); b:sync(cloud)
    b:open("x"); b:open("y")
    b:say("x", "said in the window")
    TestRunner:assertEqual(table.concat(b:sync(cloud).went, " "), "x", "it is not held back")
    a:sync(cloud)
    TestRunner:assertEqual(#a.records.x.messages, 4)
    -- What another device says in it comes once the window is closed
    a:say("x", "went on there")
    a:sync(cloud)
    local r = b:sync(cloud)
    TestRunner:assertEqual(next(r.apply), nil)
    TestRunner:assertTrue(r.left.x, "and is known to wait")
    TestRunner:assertEqual(#b.records.x.messages, 4)
    b:close("x")
    TestRunner:assertEqual(table.concat(b:sync(cloud).came, " "), "x")
    TestRunner:assertTrue(sameEverywhere(a, b))
end)

TestRunner:test("deleted elsewhere while it is open here: it does not come back, and goes when it is closed", function()
    local cloud, a, b = newCloud("tags"), newDevice("a"), newDevice("b")
    a:say("x", "one"); a:say("y", "two")
    a:sync(cloud); b:sync(cloud)
    a.records.x = nil
    a:sync(cloud)
    b:open("x")
    b:say("y", "something to send")
    for _round = 1, 2 do assert(b:sync(cloud)) end
    TestRunner:assertEqual(b:ids(), "x y")
    a:sync(cloud)
    TestRunner:assertEqual(a:ids(), "y", "not sent as a new one")
    b:close("x")
    TestRunner:assertEqual(table.concat(b:sync(cloud).gone, " "), "x")
    TestRunner:assertTrue(sameEverywhere(a, b))
    -- Went on in the window after it was deleted there: it stays, everywhere
    a.records.y = nil
    a:sync(cloud)
    b:open("y")
    b:sync(cloud)
    b:say("y", "still at it")
    b:sync(cloud); a:sync(cloud)
    TestRunner:assertEqual(#a.records.y.messages, 6)
end)

TestRunner:test("gone here while a window still has it, and gone on with elsewhere: it comes once that is closed", function()
    local cloud, a, b = newCloud("tags"), newDevice("a"), newDevice("b")
    a:say("x", "one")
    a:sync(cloud)
    b:sync(cloud)
    b:say("x", "two")
    b:sync(cloud)
    a:open("x")
    a.records.x = nil
    a:sync(cloud)
    TestRunner:assertEqual(a:ids(), "")
    a:close("x")
    a:sync(cloud)
    TestRunner:assertEqual(#a.records.x.messages, 4)
end)

TestRunner:test("went on in two places, one of them a window: two chats, once it is closed", function()
    local cloud, a, b = newCloud("tags"), newDevice("a"), newDevice("b")
    a:say("x", "one")
    a:sync(cloud); b:sync(cloud)
    b:open("x")
    b:say("x", "in the window")
    a:say("x", "later, there")
    a:sync(cloud); b:sync(cloud)
    TestRunner:assertEqual(count(b.records), 1)
    b:say("x", "and more in the window")
    b:close("x")
    b:sync(cloud); a:sync(cloud)
    TestRunner:assertTrue(sameEverywhere(a, b))
    TestRunner:assertEqual(count(a.records), 2)
end)

TestRunner:test("a file's records are read and their fingerprints taken where it arrives", function()
    local cloud, a = newCloud("tags"), newDevice("a")
    for i = 1, 20 do a:say("c" .. i, "text " .. i) end
    a:sync(cloud)
    local here, there, print = 0, 0, chats.print
    chats.print = function(...)
        if cloud.opens then there = there + 1 else here = here + 1 end
        return print(...)
    end
    cloud.gets = 1
    a:say("c1", "more")
    assert(a:sync(cloud))
    chats.print = print
    TestRunner:assertEqual(there, 20)
    TestRunner:assertEqual(here, 20, "this device's own, once each")
end)

TestRunner:test("a file that is at hand is not asked for again, unless another device wrote since", function()
    local name = "koassistant_x_chats.lua"
    local cloud, a, b = newCloud("tags"), newDevice("a"), newDevice("b")
    a:say("x", "one")
    a:sync(cloud); b:sync(cloud)
    local function syncWith(found)
        local store = a:store()
        store.found = found
        cloud.gets = 0
        assert(SyncJoin.exchange(cloud:door(), name, store))
        return cloud.gets
    end
    a:say("x", "two")
    local file, etag = SyncJoin.fetch(cloud:door(), name)
    TestRunner:assertEqual(syncWith({ file, etag }), 0)
    b:sync(cloud)
    TestRunner:assertTrue(sameEverywhere(a, b))
    file, etag = SyncJoin.fetch(cloud:door(), name)
    b:say("b", "in between")
    b:sync(cloud)
    a:say("a", "from a")
    TestRunner:assertEqual(syncWith({ file, etag }), 1)
    TestRunner:assertEqual(a:ids(), "a b x")
end)

-- ── When something goes wrong ────────────────────────────────────────────────

TestRunner:test("another device writes in between: this one starts over, and both end up in the folder", function()
    local cloud, a, b = newCloud("tags"), newDevice("a"), newDevice("b")
    a:say("x", "one")
    a:sync(cloud); b:sync(cloud)
    a:say("a", "from a"); b:say("b", "from b"); b:say("x", "went on")
    cloud.before_put = function() b:sync(cloud) end
    local r = assert(a:sync(cloud))
    TestRunner:assertEqual(a:ids(), "a b x")
    TestRunner:assertEqual(#a.records.x.messages, 4)
    TestRunner:assertEqual(table.concat(r.went, " "), "a")
    b:sync(cloud)
    TestRunner:assertTrue(sameEverywhere(a, b))
end)

TestRunner:test("what came in the first round is not taken for this device's own in the second", function()
    local cloud, a, b, c = newCloud("tags"), newDevice("a"), newDevice("b"), newDevice("c")
    a:say("x", "one")
    a:sync(cloud); b:sync(cloud); c:sync(cloud)
    b.records.x.title = "First name"
    b:sync(cloud)
    -- (while a syncs, c renames it again: a took the first name a moment ago)
    c:sync(cloud)
    c.records.x.title = "Second name"
    a:say("a", "something to send")
    cloud.before_put = function() c:sync(cloud) end
    a:sync(cloud)
    TestRunner:assertEqual(a.records.x.title, "Second name")
end)

TestRunner:test("what a refused round had done is told all the same: came here, deleted here", function()
    for _i, how in ipairs({ "tags", "confused" }) do
        local cloud, a, b = newCloud(how), newDevice("a"), newDevice("b")
        a:say("x", "one"); a:say("y", "two")
        a:sync(cloud); b:sync(cloud)
        b.records.x = nil
        b:say("b", "from b")
        b:sync(cloud)
        a:say("a", "from a")
        -- (one server where another device wrote in between, one that refuses its own tag)
        if how == "tags" then
            cloud.before_put = function() b:say("y", "went on"); b:sync(cloud) end
        end
        local r = assert(a:sync(cloud))
        TestRunner:assertEqual(a:ids(), "a b y", how)
        TestRunner:assertEqual(table.concat(r.gone, " "), "x", how .. ": deleted here")
        table.sort(r.came)
        TestRunner:assertEqual(table.concat(r.came, " "), how == "tags" and "b y" or "b", how .. ": came here")
        TestRunner:assertEqual(table.concat(r.went, " "), "a", how .. ": sent")
    end
end)

TestRunner:test("a server that refuses its own tags is written to without them", function()
    local cloud, a, b = newCloud("confused"), newDevice("a"), newDevice("b")
    a:say("x", "one")
    assert(a:sync(cloud)); assert(b:sync(cloud))
    b:say("x", "two")
    assert(b:sync(cloud)); assert(a:sync(cloud))
    TestRunner:assertEqual(#a.records.x.messages, 4)
end)

TestRunner:test("an upload that was written over is sent again, and nothing is taken for deleted", function()
    local cloud, a, b = newCloud("blind"), newDevice("a"), newDevice("b")
    a:say("x", "one"); b:say("y", "two")
    a:sync(cloud); b:sync(cloud); a:sync(cloud)
    a:say("a", "from a"); b:say("b", "from b")
    -- b writes while a is between its look and its upload: b's upload is gone
    cloud.before_put = function() b:sync(cloud) end
    a:sync(cloud)
    TestRunner:assertEqual(SyncJoin.decode(cloud.files["koassistant_x_chats.lua"].text).records.b, nil, "written over")
    b:sync(cloud); a:sync(cloud)
    TestRunner:assertEqual(b:ids(), "a b x y")
    TestRunner:assertTrue(sameEverywhere(a, b))
end)

TestRunner:test("an emptied folder is filled again, a cut-off file is kept beside and written anew", function()
    local name = "koassistant_x_chats.lua"
    local cloud, a, b = newCloud("tags"), newDevice("a"), newDevice("b")
    a:say("x", "one"); b:say("y", "two")
    a:sync(cloud); b:sync(cloud); a:sync(cloud)
    cloud.files = {}
    a:sync(cloud); b:sync(cloud)
    TestRunner:assertEqual(a:ids(), "x y")
    TestRunner:assertEqual(b:ids(), "x y")
    local whole = cloud.files[name].text
    cloud.files[name].text = whole:sub(1, 60)
    assert(b:sync(cloud))
    TestRunner:assertEqual(cloud.files["koassistant_x_chats_damaged.lua"].text, whole:sub(1, 60))
    assert(a:sync(cloud))
    TestRunner:assertEqual(a:ids(), "x y")
    TestRunner:assertTrue(sameEverywhere(a, b))
end)

TestRunner:test("no connection, a file of a newer version, a store that cannot be read: nothing changes", function()
    local cloud, a = newCloud("tags"), newDevice("a")
    a:say("x", "one")
    a:sync(cloud)
    local memory, text = a.memory, cloud.files["koassistant_x_chats.lua"].text
    a:say("y", "two")
    cloud.down = true
    TestRunner:assertEqual(select(2, a:sync(cloud)), "connection")
    cloud.down = false
    TestRunner:assertEqual(a.memory, memory)
    a.unreadable = true
    TestRunner:assertEqual(select(2, a:sync(cloud)), "unreadable_here")
    a.unreadable = nil
    cloud.files["koassistant_x_chats.lua"].text = "return { v = 99, records = {} }"
    TestRunner:assertEqual(select(2, a:sync(cloud)), "newer")
    TestRunner:assertEqual(cloud.files["koassistant_x_chats.lua"].text, "return { v = 99, records = {} }")
    TestRunner:assertEqual(a:ids(), "x y")
    cloud.files["koassistant_x_chats.lua"].text = text
    assert(a:sync(cloud))
end)

TestRunner:test("away for hundreds of uploads: its deletions are forgotten, nothing else", function()
    local cloud, a, b = newCloud("tags"), newDevice("a"), newDevice("b")
    a:say("x", "one"); a:say("y", "two")
    a:sync(cloud); b:sync(cloud)
    b.records.x = nil
    b:say("b", "written while away")
    for i = 1, 210 do
        a:say("y", "more " .. i)
        assert(a:sync(cloud))
    end
    b:sync(cloud); a:sync(cloud)
    TestRunner:assertEqual(a:ids(), "b x y")
    TestRunner:assertTrue(sameEverywhere(a, b))
end)

-- ── A long life ──────────────────────────────────────────────────────────────

-- Numbers that are the same at every run
local seed = 20261227
local function dice(n)
    seed = (seed * 1103515245 + 12345) % 2147483648
    return math.floor(seed / 65536) % n + 1
end

for _i, how in ipairs({ "tags", "blind", "confused" }) do
    TestRunner:test("three devices for a long time (" .. how .. "): the same in the end, no message missing", function()
        for _life = 1, 4 do
            local cloud = newCloud(how)
            local d = { newDevice("1"), newDevice("2"), newDevice("3") }
            local said, unsafe, next_id = {}, {}, 0
            local function pick(device)
                local ids = {}
                for id in pairs(device.records) do ids[#ids + 1] = id end
                if #ids == 0 then return nil end
                table.sort(ids)
                return ids[dice(#ids)]
            end
            for step = 1, 90 do
                local device = d[dice(3)]
                local what, id = dice(12), pick(device)
                if what <= 3 then
                    next_id = next_id + 1
                    local text = "new " .. step
                    device:say("c" .. next_id, text)
                    said[text] = true
                elseif what <= 6 and id then
                    local text = "on " .. step
                    device:say(id, text)
                    said[text] = true
                elseif what == 7 and id then
                    if device.windows[id] then
                        device:close(id)
                    elseif dice(2) == 1 then
                        device:open(id)
                    else
                        device.records[id].title = "Name " .. step
                        device.records[id].starred = not device.records[id].starred or nil
                    end
                elseif what == 8 and id and not device.windows[id] then
                    -- a reader deletes a chat: what was said in it may go
                    for _j, m in ipairs(device.records[id].messages) do unsafe[m.content] = true end
                    device.records[id] = nil
                elseif what >= 9 then
                    if dice(4) == 1 then
                        local other = d[dice(3)]
                        if other ~= device then cloud.before_put = function() other:sync(cloud) end end
                    end
                    device:sync(cloud)
                    cloud.before_put, cloud.then_run = nil, nil
                end
            end
            for n = 1, 3 do d[n].windows = {} end
            for _round = 1, 4 do
                for n = 1, 3 do assert(d[n]:sync(cloud)) end
            end
            assert(sameEverywhere(d[1], d[2], d[3]), "the devices differ")
            local kept = {}
            for _id, chat in pairs(d[1].records) do
                for _j, m in ipairs(chat.messages) do kept[m.content] = true end
            end
            for text in pairs(said) do
                assert(kept[text] or unsafe[text], "lost: " .. text)
            end
            local puts = cloud.puts
            for n = 1, 3 do assert(d[n]:sync(cloud)) end
            assert(cloud.puts == puts, "still sending")
        end
    end)
end

package.loaded["ffi/sha2"], package.loaded["dump"] = saved.sha2, saved.dump
package.loaded["koassistant.storage.sync_join"] = nil
package.loaded["koassistant.storage.book_sync"] = nil

TestRunner:summary()
return TestRunner.failed == 0
