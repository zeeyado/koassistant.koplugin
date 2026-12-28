--[[
Unit tests: koassistant/storage/cloud_backup.lua (the backups in the cloud folder, B1126,
and the automatic one, B1128) and what backup_manager.lua says of a backup by its name.
The folder on this device is a real one; the cloud is a table; a child process is a call.

- the name of a backup says when, on which device and whether by itself it was made, and
  whether something is missing in it
- a download never lands on another backup, and one that failed leaves nothing
- a backup that could not be uploaded waits, by its name, and goes as soon as it can: one at
  a time, three times at most, and one that is never taken does not hold up the others
- what this device deletes and writes over there is its own, by its own notes; a part of a
  backup goes, whenever it arrives, and all of one that was too late stays
- the automatic one: when it is due, what is in it, the last three of this device and the
  last with everything in it, and nothing while an answer arrives or a sync runs

(KOReader's own Cloud storage and the windows: tests/scenarios/s79.)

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
print("  [backups in the cloud folder, and the automatic one]")

local has_lfs, lfs = pcall(require, "lfs")
if not has_lfs then
    print("  SKIP: real luafilesystem not available in this Lua")
    return true
end

local DIR = string.format("/tmp/koa_cloud_backup_%d_%d", os.time(), math.random(1, 1e9))
local STAND_INS = { "ffi/sha2", "libs/libkoreader-lfs", "koassistant.storage.book_sync", "koassistant.storage.cloud_sync",
    "koassistant.storage.backup_manager", "koassistant.storage.cloud_backup", "koassistant.ui.waiting",
    "koassistant.ui.background_tasks", "koassistant.ui.backup_windows", "ui/trapper", "ui/uimanager",
    "ui/widget/infomessage" }
local before = { streaming = rawget(_G, "KOAssistantStreaming") }
for _idx, name in ipairs(STAND_INS) do before[name], package.loaded[name] = package.loaded[name] or false, nil end

-- ── The stand-ins ────────────────────────────────────────────────────────────

package.loaded["libs/libkoreader-lfs"] = lfs
package.loaded["ffi/sha2"] = { md5 = function(s)
    local sum = 7
    for i = 1, #s do sum = (sum * 31 + s:byte(i)) % 0xffffff end
    return string.format("%06x%026x", sum, 0)
end }
local device
local function copy(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for k, v in pairs(t) do out[k] = copy(v) end
    return out
end
local saved
local BookSync = {
    device = function() return device end, saveDevice = function() saved() end,
    thisDevice = function() return { id = device.id, name = device.name } end,
}
package.loaded["koassistant.storage.book_sync"] = BookSync

-- The cloud: { [name] = size }, what it was asked for, what it says no with, whose size its
-- list does not say
local cloud
local door = {
    open = function() return not cloud.no.open or nil, cloud.no.open end,
    list = function()
        if cloud.no.list then return nil, cloud.no.list end
        local out = {}
        for name, size in pairs(cloud.files) do
            out[#out + 1] = { name = name, size = not cloud.unsaid[name] and size or nil, url = "/b/" .. name }
        end
        return out
    end,
    get = function(item, file)
        local f = assert(io.open(file, "w"))
        f:write(("x"):rep(cloud.no.get and 1 or item.size))
        f:close()
        return not cloud.no.get or nil, cloud.no.get
    end,
    put = function(file, there, is_ours, moved)
        local name = file:match("[^/]+$")
        assert((there and there.name) == (cloud.files[name] and name), "it is told what lies there")
        if there and there.size == lfs.attributes(file, "size") then return true end
        if there and not is_ours then return nil, "name_taken" end
        cloud.puts[#cloud.puts + 1] = name
        if moved then moved(0); moved(1) end
        if cloud.meanwhile then
            local other = cloud.meanwhile
            cloud.meanwhile = nil
            other()
        end
        local why = cloud.no[name] or cloud.no.put
        if why then return nil, why, not cloud.nothing_went end
        cloud.files[name] = lfs.attributes(file, "size")
        return true
    end,
    -- (as KOReader's own: what is not there cannot be deleted)
    delete = function(item)
        local name = item.name or item.url:match("[^/]+$")
        if cloud.no.delete or not cloud.files[name] then return false end
        cloud.files[name] = nil
        return true
    end,
}
local CloudSync = {
    in_child = true,
    anyFolder = function() return cloud.folder end,
    isOnline = function() return cloud.folder ~= nil and cloud.online end,
    isRunning = function() return cloud.syncing end,
    reason = function(why) return "<" .. why .. ">" end,
    forBackups = function(_plugin, quiet, go, fail)
        cloud.asked = cloud.asked + 1
        if quiet and not cloud.online then return fail("unreached") end
        go(door)
    end,
}
package.loaded["koassistant.storage.cloud_sync"] = CloudSync

local screen, later
package.loaded["ui/uimanager"] = {
    show = function(_self, w) screen[#screen + 1] = w.text end, close = function() end, forceRePaint = function() end,
    scheduleIn = function(_self, seconds, fn) later[#later + 1] = { seconds, fn } end,
}
package.loaded["ui/widget/infomessage"] = { new = function(_self, o) return o end }
package.loaded["ui/trapper"] = { wrap = function(_self, fn) fn() end }
package.loaded["koassistant.ui.waiting"] = {
    -- (stops = the reader taps the message; none = no child process started)
    runInSubprocess = function(text, task)
        screen[#screen + 1] = text
        if cloud.stops then
            if cloud.stops ~= true then cloud.stops(task) end
            return false, nil, "stopped"
        end
        if cloud.none then return false, nil, "none" end
        return true, task(), "done"
    end,
    run = function(fn, opts) assert(opts.quiet, "nobody watches"); fn() end,
    beside = function(_text, task)
        if cloud.none then return false end
        return true, task()
    end,
    message = function(o) return { text = o.text, move = function() end } end,
}
local plugin
package.loaded["koassistant.ui.background_tasks"] = { pluginInstance = function() return plugin end }
package.loaded["koassistant.ui.backup_windows"] = {
    incomplete = function(names) screen[#screen + 1] = "without " .. table.concat(names, ", ") end }

local BackupManager = require("koassistant.storage.backup_manager")
BackupManager.BACKUP_DIR = DIR
local CloudBackup = require("koassistant.storage.cloud_backup")
local manager
-- KOReader is closed, whatever goes on, and started again: it has what was on the disk
local on_disk = {}
saved = function() on_disk = { device = copy(device), folder = copy(cloud.folder) } end
local function restart()
    device, cloud.folder, later = copy(on_disk.device), copy(on_disk.folder), {}
    package.loaded["koassistant.storage.cloud_backup"] = nil
    CloudBackup = require("koassistant.storage.cloud_backup")
end
local CLOSED = {}
local waits = package.loaded["koassistant.ui.waiting"]
local function closedOver(way)
    local beside, runInSubprocess = waits.beside, waits.runInSubprocess
    waits.beside = function(_text, task) task(); error(CLOSED) end
    waits.runInSubprocess = waits.beside
    local ok, err = pcall(way)
    waits.beside, waits.runInSubprocess = beside, runInSubprocess
    assert(not ok and err == CLOSED, tostring(err))
    restart()
end

device = { id = "device_1798413157_172874", name = "Kobo Libra" }
local MINE = BackupManager.deviceTag()
-- (another device of the same model, whose id ends the same)
device = { id = "device_1798413159_172874", name = "Kobo Libra" }
local TWIN = BackupManager.deviceTag()
local OTHER = "Kindle-0000af"
local function nameAt(time, tail) return "koassistant_backup_" .. os.date("%Y%m%d_%H%M%S", time) .. (tail or "_" .. MINE) .. ".koa" end
local function put(name, size)
    local f = assert(io.open(DIR .. "/" .. name, "w"))
    f:write(("y"):rep(size or 3))
    f:close()
    return name
end
local function here()
    local out = {}
    for entry in lfs.dir(DIR) do if entry ~= "." and entry ~= ".." then out[#out + 1] = entry end end
    table.sort(out)
    return table.concat(out, " ")
end
local function inCloud()
    local out = {}
    for name in pairs(cloud.files) do out[#out + 1] = name end
    table.sort(out)
    return table.concat(out, " ")
end

local made
local function fresh(features)
    os.execute(string.format('rm -rf "%s" && mkdir -p "%s"', DIR, DIR))
    device = { id = "device_1798413157_172874", name = "Kobo Libra" }
    cloud = { files = {}, no = {}, unsaid = {}, folder = { name = "My Cloud" }, online = true, asked = 0, puts = {} }
    screen, later, made = {}, {}, {}
    _G.KOAssistantStreaming = nil
    plugin = { settings = { readSetting = function() return features or {} end,
        flush = function() error("the settings file is the window's to write") end } }
    manager = BackupManager:new()
    saved()
    restart()
end
-- Making one is backup_manager's own test: here it is a file with the right name
local now = os.time({ year = 2026, month = 12, day = 28, hour = 8 })
BackupManager.createBackup = function(_self, opts)
    if made.gives then return made.gives end
    local done = opts.wait(function() return { success = true } end)
    if not done then return { success = false, cancelled = true } end
    if not done.success then return done end
    made[#made + 1] = opts
    if made.meanwhile then made.meanwhile() end
    local left_out = made.left_out or {}
    return { success = true, left_out = left_out,
        backup_name = put(nameAt(made.at or now, (#left_out > 0 and "_auto_incomplete_" or "_auto_") .. MINE), made.size) }
end
-- What is still to be done, by name: how often it was tried, or that what is there of it goes
local function open()
    local out = {}
    for name, note in pairs(cloud.folder.backups or {}) do
        if note.waits or note.part then
            out[#out + 1] = name .. "=" .. (note.waits or note.of and "part" or "cancelled")
        end
    end
    table.sort(out)
    return table.concat(out, " ")
end
-- These wait to be uploaded
local function waiting(...)
    cloud.folder.backups = {}
    for _idx, name in ipairs({ ... }) do cloud.folder.backups[name] = { waits = 0 } end
end
-- A look some hours later
local function lookLater(hours)
    local folder = cloud.folder
    if folder.failed_at then folder.failed_at = folder.failed_at - hours * 3600 end
    for _name, note in pairs(folder.backups or {}) do
        if note.part then note.part = note.part - hours * 3600 end
    end
    CloudBackup.look(plugin)
end

local function howMany(files) return select(2, files:gsub("%.koa", "")) end
local function lookAt(clock)
    local time = os.time
    now = clock
    os.time = function(...) return select("#", ...) > 0 and time(...) or now end -- luacheck: ignore 122
    CloudBackup.look(plugin)
    os.time = time -- luacheck: ignore 122
end


-- ── What a name says ─────────────────────────────────────────────────────────

TestRunner:test("a backup's name: when, on which device, whether by itself; an older one and a renamed one too", function()
    fresh()
    local function told(name)
        local t = manager:told(name)
        return table.concat({ t.time and os.date("%Y-%m-%d %H:%M:%S", t.time) or "-", tostring(t.device), t.ours and "ours" or "-",
            t.auto and "auto" or "-", t.is_restore_point and "point" or "-" }, " ") .. (t.incomplete and " incomplete" or "")
    end
    for name, says in pairs({
        ["koassistant_backup_20261227_231005_" .. MINE .. ".koa"] = "2026-12-27 23:10:05 Kobo Libra ours - -",
        ["koassistant_backup_20261227_231005_2_" .. MINE .. ".koa"] = "2026-12-27 23:10:05 Kobo Libra ours - -",
        ["koassistant_backup_20261227_231005_" .. TWIN .. ".koa"] = "2026-12-27 23:10:05 Kobo Libra - - -",
        -- (this device's KOReader folder, copied to another one)
        ["koassistant_backup_20261227_231005_Kindle" .. MINE:sub(-7) .. ".koa"] = "2026-12-27 23:10:05 Kindle - - -",
        ["koassistant_backup_20261227_231005_auto_" .. OTHER .. ".koa"] = "2026-12-27 23:10:05 Kindle - auto -",
        ["koassistant_backup_20261227_231005_3_auto_" .. MINE .. ".koa"] = "2026-12-27 23:10:05 Kobo Libra ours auto -",
        ["koassistant_restore_point_20261227_231005_" .. MINE .. ".koa"] = "2026-12-27 23:10:05 Kobo Libra ours - point",
        -- (v0.26.1 and before)
        ["koassistant_backup_20261227_231005.koa"] = "2026-12-27 23:10:05 nil - - -",
        ["koassistant_restore_point_20261227_231005.koa"] = "2026-12-27 23:10:05 nil - - point",
        ["before my holiday.koa"] = "- nil - - -",
        -- (something was not there)
        ["koassistant_backup_20261227_231005_auto_incomplete_" .. MINE .. ".koa"] = "2026-12-27 23:10:05 Kobo Libra ours auto - incomplete",
        ["koassistant_backup_20261227_231005_2_incomplete_" .. OTHER .. ".koa"] = "2026-12-27 23:10:05 Kindle - - - incomplete",
        -- (renamed by the reader: theirs, so never deleted by itself)
        ["my koassistant_backup_20261227_231005_auto_" .. MINE .. ".koa"] = "2026-12-27 23:10:05 Kobo Libra ours - -",
        ["koassistant_backup_20261227_231005_auto_" .. MINE .. " keep.koa"] = "2026-12-27 23:10:05 nil - auto -",
    }) do
        TestRunner:assertEqual(told(name), says, name)
    end
end)

TestRunner:test("several made in one second: the one with the highest number is the newest, with a device's name or without", function()
    fresh()
    for _idx, tail in ipairs({ "_" .. MINE, "" }) do
        local before = {}
        for _jdx, nth in ipairs({ "_2", "", "_10", "_3" }) do before[#before + 1] = put(nameAt(now, nth .. tail)) end
        put(nameAt(now - 1, "_9" .. tail)); put(nameAt(now + 1, tail))
        local names = {}
        for i, backup in ipairs(manager:listBackups()) do names[i] = backup.name end
        TestRunner:assertEqual(table.concat(names, " "), table.concat({ nameAt(now + 1, tail), before[3], before[4], before[1], before[2],
            nameAt(now - 1, "_9" .. tail) }, " "))
        fresh()
    end
end)

TestRunner:test("of a device's automatic backups the last three stay: not one made by hand, not another device's", function()
    fresh()
    for day = 1, 5 do put(nameAt(now - day * 86400, "_auto_" .. MINE)) end
    put(nameAt(now - 90 * 86400)); put(nameAt(now - 91 * 86400, "_auto_" .. OTHER)); put(nameAt(now - 92 * 86400, ""))
    put(nameAt(now - 93 * 86400, "_auto_" .. TWIN))
    local names = {}
    for i, old in ipairs(manager:tooMany(manager:listBackups(), {})) do names[i] = old.name end
    TestRunner:assertEqual(table.concat(names, " "), nameAt(now - 4 * 86400, "_auto_" .. MINE) .. " " .. nameAt(now - 5 * 86400, "_auto_" .. MINE))
end)

TestRunner:test("the card with the books is out for a week: the last backup that has them stays, one and no more", function()
    fresh()
    local function goes(...)
        local list, out = {}, {}
        -- ("300i" = one that is incomplete)
        for i, size in ipairs({ ... }) do
            list[i] = { auto = true, ours = true, size = tonumber((tostring(size):gsub("i", ""))), name = tostring(i),
                incomplete = tostring(size):find("i", 1, true) ~= nil }
        end
        for i, old in ipairs(manager:tooMany(list, {})) do out[i] = old.name end
        return table.concat(out, " ")
    end
    -- (the newest first)
    TestRunner:assertEqual(goes(10, 10, 10, 300), "", "the full one")
    TestRunner:assertEqual(goes(10, 10, 10, 10, 10, 300), "4 5", "a week later too")
    TestRunner:assertEqual(goes(10, 10, 10, 300, 310, 290), "4 6", "one of several: the largest")
    TestRunner:assertEqual(goes(300, 10, 10, 10, 305), "4 5", "the card is back: it is no longer needed")
    TestRunner:assertEqual(goes(100, 100, 100, 109), "4", "a little larger is not much more")
    -- a book or two are missing: no size tells that, the name does
    TestRunner:assertEqual(goes("98i", "98i", "98i", 100), "", "the last with everything in it")
    TestRunner:assertEqual(goes("98i", "98i", "98i", "98i", 100, 100), "4 6", "that one, and no older one")
    TestRunner:assertEqual(goes("10i", "10i", "10i", "50i", 300, 310), "4 6", "and not the one that is only larger than the last three")
    TestRunner:assertEqual(goes("98i", 100, "98i", 100), "4", "one of the last three has everything")
    TestRunner:assertEqual(goes("98i", "98i", "98i", "98i"), "4", "none has everything")
end)

-- ── The list, a download ─────────────────────────────────────────────────────

local function ask(way, ...)
    local got
    local args = { ... }
    args[#args + 1] = function(...) got = table.pack(...) end
    CloudBackup[way](plugin, table.unpack(args))
    return got[1], got[2]
end

TestRunner:test("the list: every device's, the newest first; what went wrong is handed on, a tap says nothing", function()
    fresh()
    cloud.files = { [nameAt(now - 3 * 86400, "_" .. OTHER)] = 5, [nameAt(now)] = 7, ["mine.koa"] = 2 }
    local list = ask("list")
    TestRunner:assertEqual(#list .. " " .. list[1].size .. " " .. list[2].device .. " " .. list[3].name .. " " .. list[3].time, "3 7 Kindle mine.koa 0")
    TestRunner:assertEqual(screen[1], "Retrieving the list of backups… (tap to cancel)")
    cloud.no.list = "refused"
    local none, why = ask("list")
    TestRunner:assertEqual(tostring(none) .. " " .. why, "nil refused")
    cloud.stops = true
    none, why = ask("list")
    TestRunner:assertEqual(tostring(none) .. " " .. tostring(why), "nil nil")
    -- (on a Mac no child process may ask: in the app, and nothing on the screen offers a tap)
    CloudSync.in_child, cloud.no, screen = false, {}, {}
    list = ask("list")
    CloudSync.in_child = true
    TestRunner:assertEqual(#list .. " " .. table.concat(screen, "|"), "3 Retrieving the list of backups…")
end)

TestRunner:test("a download: one of this device's backups, never over another; one that fails leaves nothing", function()
    fresh()
    local name = nameAt(now, "_" .. OTHER)
    local got = ask("fetch", { name = name, size = 9, url = "/b/" .. name })
    TestRunner:assertEqual(got.name .. " " .. got.size .. " " .. got.path, name .. " 9 " .. DIR .. "/" .. name)
    TestRunner:assertEqual(CloudBackup.here(name, 9).name, name)
    TestRunner:assertEqual(CloudBackup.here(name, 8), nil, "another size is another file")
    -- (a broken-off upload has the name of the whole one that is here)
    got = ask("fetch", { name = name, size = 4, url = "/b/" .. name })
    TestRunner:assertEqual(got.size .. " " .. got.name, "4 " .. nameAt(now, "_2_" .. OTHER))
    TestRunner:assertEqual(CloudBackup.here(name).size, 9)
    got = ask("fetch", { name = "mine.koa", size = 1 })
    got = ask("fetch", { name = "mine.koa", size = 2 })
    TestRunner:assertEqual(got.name, "mine_2.koa")
    local files = here()
    cloud.no.get = "broke_off"
    local none, why = ask("fetch", { name = "x.koa", size = 1 })
    TestRunner:assertEqual(tostring(none) .. " " .. why, "nil broke_off")
    TestRunner:assertEqual(here(), files)
    cloud.stops = function(task) task(); TestRunner:assertTrue(here() ~= files, "a part of it is there") end
    none, why = ask("fetch", { name = "x.koa", size = 1 })
    TestRunner:assertEqual(tostring(none) .. " " .. tostring(why), "nil nil", "a tap")
    TestRunner:assertEqual(here(), files)
end)

TestRunner:test("a backup that ends beside a download, or while another one is looked into, leaves these alone", function()
    fresh()
    local part, own = manager:_temp(".download"):match("[^/]+$"), manager:_temp(".koa"):match("[^/]+$")
    put(part); put(own)
    local looked_into
    manager._extractArchive = function(_self, _archive, dir)
        looked_into = dir:match("[^/]+$")
        lfs.mkdir(dir)
        manager:_removeTemps()
        local f = io.open(dir .. "/manifest.json", "w")
        if not f then return false end
        f:write('{"plugin_version":"0.27.0"}')
        f:close()
        return true
    end
    TestRunner:assertTrue(manager:validateBackup("a.koa").valid, "it is not called damaged")
    TestRunner:assertEqual(here(), part, "and nothing is left of it")
    lfs.mkdir(DIR .. "/" .. looked_into)
    manager:_removeTemps(0)
    TestRunner:assertEqual(here(), "", "what a run left that ended with the app goes later")
end)

-- ── An upload ────────────────────────────────────────────────────────────────

TestRunner:test("an upload: done, later, never, or stopped by the reader", function()
    fresh()
    local name = put(nameAt(now), 5)
    local why, waits = ask("send", name)
    TestRunner:assertEqual(tostring(why) .. " " .. tostring(waits), "nil false")
    TestRunner:assertEqual(inCloud() .. " " .. cloud.files[name] .. " " .. open(), name .. " 5 ")
    TestRunner:assertEqual(screen[1], "Uploading… (tap to cancel)")
    -- (what may be different the next time waits for it)
    for reason, stays in pairs({ refused = 1, no_folder = 1, full = 1, broke_off = 1, unreached = 1, not_taken = 1, too_large = 0 }) do
        cloud.files, cloud.no.put = {}, reason
        why, waits = ask("send", name)
        TestRunner:assertEqual(why .. " " .. tostring(waits) .. " " .. open(), reason .. " " .. tostring(stays == 1) .. " " .. name
            .. (stays == 1 and "=1" or "=part"))
    end
    -- (nothing of it was on its way: that is no try of this file)
    cloud.no.put, cloud.nothing_went = "refused", true
    ask("send", name)
    TestRunner:assertEqual(open(), name .. "=0")
    cloud.no.put, cloud.no.open = nil, "refused"
    why, waits = ask("send", name)
    TestRunner:assertEqual(why .. " " .. tostring(waits) .. " " .. open(), "refused true " .. name .. "=0", "nor is a sign-in that fails")
    cloud.no.open, cloud.none = nil, true
    why, waits = ask("send", name)
    TestRunner:assertEqual(why .. " " .. tostring(waits) .. " " .. open(), "not_started true " .. name .. "=0", "no child process: not the reader's tap")
    cloud.none, cloud.online, cloud.asked = nil, false, 0
    why, waits = ask("send", name)
    TestRunner:assertEqual(why .. " " .. tostring(waits) .. " " .. open() .. " " .. cloud.asked,
        "unreached true " .. name .. "=0 0", "without a connection nobody is asked")
    -- (whatever was turned off or chosen meanwhile: one that is not there is not called uploaded)
    for _idx, way in ipairs({ "uploading is turned off", "another folder" }) do
        fresh()
        put(name, 5)
        cloud.no.put = "broke_off"
        cloud.meanwhile = way == "another folder" and function() cloud.folder = { name = "Another" } end or CloudBackup.forgetWaiting
        TestRunner:assertEqual((ask("send", name)), "broke_off", way)
    end
end)

TestRunner:test("an upload stopped by the reader: it does not go later, and what arrives of it, after the tap too, goes again", function()
    fresh()
    local name = put(nameAt(now), 5)
    cloud.stops = function(task) task(); cloud.files = {} end
    local why, waits = ask("send", name)
    TestRunner:assertEqual(why .. " " .. tostring(waits) .. " " .. inCloud() .. "|" .. #later .. " " .. later[1][1], "stopped false |1 10")
    TestRunner:assertEqual(here(), name, "nothing else is left on this device")
    cloud.stops, cloud.files[name], cloud.files["another.koa"], cloud.puts = nil, 2, 2, {}
    -- (no connection just then, a cloud that gives no list, one that does not delete: it stays to be done)
    cloud.online = false
    later[1][2]()
    TestRunner:assertEqual(inCloud() .. " " .. open(), "another.koa " .. name .. " " .. name .. "=cancelled")
    cloud.online, cloud.no.list = true, "broke_off"
    CloudBackup.look(plugin)
    cloud.no.list, cloud.no.delete = nil, true
    lookLater(1)
    TestRunner:assertEqual(inCloud() .. " " .. open(), "another.koa " .. name .. " " .. name .. "=cancelled")
    -- (the next start, for example)
    cloud.no.delete = nil
    lookLater(1)
    TestRunner:assertEqual(inCloud() .. " " .. open() .. #cloud.puts .. #screen, "another.koa 01")
    -- the reader wants it after all, before that was done
    cloud.stops = function(task) task() end
    ask("send", name)
    cloud.stops = nil
    ask("send", name)
    later[#later][2]()
    TestRunner:assertEqual(inCloud(), "another.koa " .. name)
end)

TestRunner:test("stopped when the server had nearly all of it: it can arrive minutes later, whole, and goes then", function()
    fresh()
    local name = put(nameAt(now, "_auto_" .. MINE), 5)
    cloud.stops = function(task) task(); cloud.files = {} end
    ask("send", name)
    cloud.stops = nil
    later[1][2]()
    TestRunner:assertEqual(inCloud() .. open(), name .. "=cancelled", "nothing is there yet, and that is no reason to forget it")
    cloud.files[name] = 5
    lookLater(0.05)
    TestRunner:assertEqual(inCloud() .. open(), name .. "=cancelled", "it is gone; what else is on its way?")
    lookLater(0.2)
    TestRunner:assertEqual(open() .. #cloud.puts, "1", "nothing more")
    os.remove(DIR .. "/" .. name)
    cloud.asked = 0
    CloudBackup.look(plugin); CloudBackup.look(plugin)
    TestRunner:assertEqual(cloud.asked .. tostring(cloud.folder.backups[name]), "0nil")
end)

TestRunner:test("another device has a backup of that name there: never written over, never deleted", function()
    local ways = {
        ["goes through"] = function() end,
        ["is stopped"] = function() cloud.stops = function(task) task() end end,
        ["breaks off"] = function() cloud.no.put = "broke_off" end,
    }
    for way, prepare in pairs(ways) do
        fresh()
        local name = put("before the update.koa", 9)
        cloud.files[name] = 5
        prepare()
        local why, waits = ask("send", name)
        if way ~= "is stopped" then
            TestRunner:assertEqual(why .. " " .. tostring(waits), "name_taken false", way)
        end
        cloud.stops, cloud.no.put = nil, nil
        for _idx, look in ipairs(later) do look[2]() end
        lookLater(1); lookLater(1)
        TestRunner:assertEqual(cloud.files[name] .. " " .. #cloud.puts .. open(), "5 0", way)
        -- (a part of this device's own is written over, whatever its name: later than that it can be
        -- another device's)
        for _idx, hours in ipairs({ 0.1, 1 }) do
            cloud.files[name], cloud.no.put, cloud.folder.failed_at = nil, "broke_off", nil
            ask("send", name)
            cloud.files[name], cloud.no.put, screen = 3, nil, {}
            lookLater(hours)
            TestRunner:assertEqual(cloud.files[name] .. open() .. (screen[1] or ""):match("[^\n]*\n*(<?[%a_]*)"),
                hours == 1 and "3<name_taken" or "9", way)
        end
    end
end)

TestRunner:test("stopped before anything was on its way: the one that lies in the cloud already stays there", function()
    fresh({ auto_backup = "weekly", backup_to_cloud = true })
    now = os.time()
    local mine, auto = put(nameAt(now), 5), put(nameAt(now + 1, "_auto_" .. MINE), 5)
    cloud.files = { [mine] = 5, [auto] = 5 }
    cloud.stops = true
    for _idx, name in ipairs({ mine, auto }) do
        TestRunner:assertEqual((ask("send", name)), "stopped")
    end
    cloud.stops = nil
    lookLater(1)
    TestRunner:assertEqual(#later .. " " .. #cloud.puts .. " " .. #made .. " " .. open() .. " " .. inCloud(), "0 0 0  " .. mine .. " " .. auto,
        "nothing is deleted, and nothing goes after all")
end)

TestRunner:test("what waits goes with the next look, each name once; a backup that is gone is forgotten", function()
    fresh()
    local one, two, large = put(nameAt(now)), put(nameAt(now + 1)), put(nameAt(now + 2))
    waiting(one, "gone.koa", large, two)
    cloud.online = false
    CloudBackup.look(plugin)
    TestRunner:assertEqual(open() .. inCloud(), one .. "=0 " .. two .. "=0 " .. large .. "=0", "no connection: as it was")
    cloud.online, cloud.no[large] = true, "too_large"
    CloudBackup.look(plugin)
    TestRunner:assertEqual(inCloud() .. " | " .. open(), one .. " " .. two .. " | " .. large .. "=part", "one that never goes holds up nothing")
    TestRunner:assertEqual(table.concat(cloud.puts, " "), large .. " " .. two .. " " .. one, "the newest first")
    TestRunner:assertEqual(table.concat(screen, "|"), "A backup could not be uploaded to the cloud folder.\n\n<too_large>\n\n"
        .. "It will not be tried again automatically. You can upload it from its window in View Backups.")
    lookLater(1)
    TestRunner:assertEqual(open(), "")
    cloud.asked = 0
    CloudBackup.look(plugin)
    TestRunner:assertEqual(cloud.asked .. " " .. #cloud.puts, "0 3", "nothing waits: the cloud is not asked")
    -- a connection that goes is no news; a wrong password is, once
    waiting(one)
    cloud.files, cloud.no.put, cloud.nothing_went = {}, "unreached", true
    CloudBackup.look(plugin)
    TestRunner:assertEqual(#screen, 1)
    cloud.no.put = "refused"
    CloudBackup.look(plugin); lookLater(1)
    TestRunner:assertEqual(#screen .. " " .. screen[2] .. " " .. open(), "2 A backup could not be uploaded to the cloud folder.\n\n<refused> " .. one .. "=0")
end)

TestRunner:test("one that breaks off, or whose name another device has there, holds up nothing; a wrong password does", function()
    for why, goes in pairs({ broke_off = true, name_taken = true, refused = false }) do
        fresh()
        local first, second = put("before the update.koa", 9), put(nameAt(now - 90 * 86400))
        waiting(first, second)
        if why == "name_taken" then cloud.files[first] = 5 else cloud.no[first] = why end
        CloudBackup.look(plugin)
        TestRunner:assertEqual(cloud.files[second] ~= nil, goes, why)
    end
end)

TestRunner:test("after a failure an hour goes by; without a connection, or where the reader does it, no time at all", function()
    fresh()
    local name = put(nameAt(now), 5)
    local function tried(way)
        waiting(name)
        cloud.puts, cloud.folder.failed_at = {}, nil
        way()
        cloud.no, cloud.nothing_went, cloud.online = {}, nil, true
        local before_it = #cloud.puts
        CloudBackup.look(plugin)
        return #cloud.puts - before_it
    end
    for says, c in pairs({
        ["the connection goes in the middle"] = { 0, function() cloud.no.put = "unreached"; CloudBackup.look(plugin) end },
        ["it goes before anything is sent"] = { 1, function() cloud.no.put, cloud.nothing_went = "unreached", true; CloudBackup.look(plugin) end },
        ["it goes before the list"] = { 1, function() cloud.no.list = "unreached"; CloudBackup.look(plugin) end },
        ["the list is refused"] = { 0, function() cloud.no.list = "refused"; CloudBackup.look(plugin) end },
        ["the reader's own fails"] = { 1, function() cloud.no.put = "full"; ask("send", name) end },
        ["the reader's own, without a connection, in that hour"] = { 1, function()
            cloud.folder.failed_at, cloud.online = os.time(), false
            ask("send", name)
        end },
    }) do
        cloud.files = {}
        TestRunner:assertEqual(tried(c[2]), c[1], says)
    end
end)

TestRunner:test("a backup the cloud never takes: three times, an hour between them, then it is said and what is there of it goes", function()
    fresh()
    local name = put(nameAt(now))
    waiting(name)
    cloud.no.put = "broke_off"
    CloudBackup.look(plugin); CloudBackup.look(plugin); lookLater(0.9)
    TestRunner:assertEqual(#cloud.puts .. " " .. open() .. " " .. #screen, "1 " .. name .. "=1 0", "not at every start, and no word yet")
    lookLater(0.2)
    lookLater(1)
    TestRunner:assertEqual(#cloud.puts .. " " .. open(), "3 " .. name .. "=part")
    cloud.files[name] = 1
    lookLater(1)
    TestRunner:assertEqual(#cloud.puts .. " " .. open() .. inCloud(), "3 ")
    -- the reader's own try goes at once, and counts anew. So do the others that wait then
    cloud.no.put = nil
    cloud.folder.failed_at = os.time()
    local other = put(nameAt(now + 5))
    cloud.folder.backups[other] = { waits = 1 }
    TestRunner:assertEqual(tostring((ask("send", name))), "nil")
    CloudBackup.look(plugin)
    TestRunner:assertEqual(inCloud() .. open(), name .. " " .. other)
end)

TestRunner:test("given up, and then all of it is there after all: it stays, and counts", function()
    for _idx, tail in ipairs({ "_" .. MINE, "_auto_" .. MINE }) do
        fresh()
        local name = put(nameAt(now, tail), 5)
        waiting(name)
        cloud.no.put = "broke_off"
        for _jdx = 1, 3 do lookLater(1.1) end
        TestRunner:assertEqual(#cloud.puts .. " " .. open(), "3 " .. name .. "=part")
        cloud.files[name], cloud.no.put = 5, nil
        lookLater(1.1)
        TestRunner:assertEqual(inCloud() .. " " .. open() .. #cloud.puts, name .. " 3", tail)
        TestRunner:assertEqual((cloud.folder.backups[name] or {}).size, tail:find("auto") and 5 or nil)
    end
end)

TestRunner:test("a part goes also when its backup is deleted here, or uploading is turned off", function()
    for _idx, way in ipairs({ "deleted here", "turned off", "turned off, and the cloud says no sizes",
            "deleted here, and the cloud says no sizes" }) do
        fresh({ auto_backup = "off" })
        local name = put(nameAt(now), 5)
        waiting(name)
        cloud.no.put = "broke_off"
        CloudBackup.look(plugin)
        cloud.files[name], cloud.no.put, cloud.unsaid[name] = 2, nil, way:find("no sizes") ~= nil
        if way:find("turned off") then CloudBackup.forgetWaiting() else os.remove(DIR .. "/" .. name) end
        lookLater(1.1)
        -- (the last one: whether that is all of it nobody can tell, and it is not here any more)
        TestRunner:assertEqual(inCloud() .. open() .. #cloud.puts, (way:find("^deleted here, ") and name or "") .. "1", way)
    end
end)

TestRunner:test("deleted there by the reader: it does not come back, not by itself and not with what was on its way", function()
    now = os.time()
    local name = nameAt(now, "_auto_" .. MINE)
    -- a part of it, tried once or given up; more of it arrives, or all of it
    for _idx, c in ipairs({ { 1, 2 }, { 1, 5 }, { 3, 2 }, { 3, 5 } }) do
        fresh({ auto_backup = "daily", backup_to_cloud = true })
        put(name, 5)
        cloud.no.put = "broke_off"
        for _try = 1, c[1] do lookLater(1.1) end
        cloud.files[name], cloud.no.put = 2, nil
        TestRunner:assertEqual((ask("delete", { name = name })), true)
        lookLater(0.1)
        cloud.files[name] = c[2]
        lookLater(1.1); lookLater(1.1)
        TestRunner:assertEqual(inCloud() .. open() .. #cloud.puts, tostring(c[1]), table.concat(c, " "))
    end
    -- one that is there whole, and one that is just on its way (and gets there after all, much later)
    for _idx, way in ipairs({ "whole", "on its way", "on its way, and that fails" }) do
        fresh({ auto_backup = "daily", backup_to_cloud = true })
        put(name, 5)
        local gone
        if way == "whole" then
            CloudBackup.look(plugin)
            gone = ask("delete", { name = name })
        else
            cloud.meanwhile = function() gone = ask("delete", { name = name }) end
            cloud.no.put = way:find("fails") and "broke_off" or nil
            CloudBackup.look(plugin)
            if cloud.no.put then cloud.no.put, cloud.files[name] = nil, 5 end
        end
        lookLater(0.1); lookLater(1.1)
        TestRunner:assertEqual(tostring(gone) .. " " .. inCloud() .. open() .. #cloud.puts, "true 1", way)
    end
    -- (another device's, while this one uploads its own: that one may come again)
    fresh({ auto_backup = "daily", backup_to_cloud = true })
    put(name, 5)
    local theirs = nameAt(now - 60, "_auto_" .. OTHER)
    cloud.files[theirs] = 3
    cloud.meanwhile = function() ask("delete", { name = theirs }) end
    CloudBackup.look(plugin)
    TestRunner:assertEqual(inCloud(), name)
    cloud.files[theirs] = 3
    CloudBackup.look(plugin); lookLater(1.1)
    TestRunner:assertEqual(cloud.files[theirs], 3)
    -- (one that cannot be deleted is as it was)
    fresh({ auto_backup = "daily", backup_to_cloud = true })
    put(name, 5)
    CloudBackup.look(plugin)
    cloud.no.delete = true
    TestRunner:assertEqual(tostring((ask("delete", { name = name }))) .. " " .. inCloud() .. " " .. cloud.folder.backups[name].size,
        "false " .. name .. " 5")
end)

TestRunner:test("a cloud that deletes nothing: asked once an hour, and no more after a month", function()
    fresh()
    local name = put(nameAt(now), 5)
    cloud.folder.backups = { [name] = { part = os.time() - 3600, of = 5 } }
    cloud.files[name], cloud.no.delete = 2, true
    CloudBackup.look(plugin); CloudBackup.look(plugin); lookLater(1.1)
    TestRunner:assertEqual(cloud.asked .. " " .. open(), "2 " .. name .. "=part")
    lookLater(31 * 24)
    cloud.asked = 0
    lookLater(1.1)
    TestRunner:assertEqual(cloud.asked .. open() .. #screen, "00")
end)

TestRunner:test("only a clean-up is left to do, and the cloud lets nobody in: no word of an upload, and a month later it ends", function()
    fresh()
    local name = nameAt(now)
    cloud.folder.backups = { [name] = { part = os.time() } }
    cloud.no.list = "refused"
    for _day = 1, 20 do lookLater(24) end
    TestRunner:assertEqual(open() .. " " .. #screen, name .. "=cancelled 0")
    for _day = 1, 11 do lookLater(24) end
    TestRunner:assertEqual(open() .. " " .. #screen, " 0")
    -- (the connection went before the list was there: it is done as soon as there is one)
    fresh()
    cloud.folder.backups, cloud.files[name], cloud.no.list = { [name] = { part = os.time() } }, 2, "unreached"
    CloudBackup.look(plugin)
    cloud.no.list = nil
    CloudBackup.look(plugin)
    TestRunner:assertEqual(inCloud(), "")
end)

TestRunner:test("a name the reader gave: what this device sent of it goes once, and what lies there later is another device's", function()
    for _idx, way in ipairs({ "a part was there", "nothing was there" }) do
        fresh()
        local name = put("before the update.koa", 9)
        cloud.stops = function(task) task(); cloud.files[name] = way == "a part was there" and 4 or nil end
        ask("send", name)
        cloud.stops = nil
        later[1][2]()
        TestRunner:assertEqual(inCloud() .. open(), "", way)
        cloud.files[name] = 20
        for _hour = 1, 3 do lookLater(12) end
        TestRunner:assertEqual(cloud.files[name], 20, way)
    end
end)

TestRunner:test("KOReader is closed over an upload, day after day: three times, then it is said, and what is there of it goes", function()
    for _idx, by_hand in ipairs({ false, true }) do
        fresh()
        local name = put(nameAt(now), 5)
        waiting(name)
        saved()
        for try = 1, 3 do
            closedOver(function()
                if by_hand and try == 1 then ask("send", name) else lookLater(1.1) end
            end)
            cloud.files[name] = 2
            TestRunner:assertEqual(#cloud.puts .. " " .. #screen, try .. " 0", "nothing before the next start")
            CloudBackup.look(plugin); CloudBackup.look(plugin)
            TestRunner:assertEqual(#cloud.puts, try, "its child process can still be at it")
        end
        TestRunner:assertEqual(screen[#screen]:match("<.->") .. #screen, "<broke_off>1")
        for _hour = 1, 3 do lookLater(1.1) end
        TestRunner:assertEqual(inCloud() .. open() .. #cloud.puts, "3")
        TestRunner:assertEqual(here(), name, "nothing else is left on this device")
    end
end)

TestRunner:test("KOReader is closed over an upload, and then the reader uploads: the one before is not forgotten", function()
    fresh()
    local name, other = put(nameAt(now), 5), put(nameAt(now + 60), 5)
    waiting(name)
    saved()
    closedOver(function() CloudBackup.look(plugin) end)
    cloud.files[name], cloud.puts = 2, {}
    TestRunner:assertEqual(tostring((ask("send", other))) .. " " .. open(), "nil " .. name .. "=1")
    CloudBackup.look(plugin)
    TestRunner:assertEqual(inCloud() .. " " .. cloud.files[name], name .. " " .. other .. " 5")
end)

TestRunner:test("KOReader is closed over an upload under a name the reader gave: hours later that can be another device's", function()
    for _idx, by_hand in ipairs({ false, true }) do
        fresh()
        local name = put("before the update.koa", 5)
        waiting(name)
        saved()
        closedOver(function() CloudBackup.look(plugin) end)
        -- (it began two hours ago)
        local f = assert(io.open(DIR .. "/.backup_upload", "r+"))
        local text = f:read("*a"):gsub("\n(%d+)\n", function(time) return "\n" .. math.floor(time - 7200) .. "\n" end, 1)
        f:seek("set")
        f:write(text)
        f:close()
        cloud.files[name] = 20
        if by_hand then TestRunner:assertEqual((ask("send", name)), "name_taken") end
        lookLater(0); lookLater(1.1)
        if not by_hand then TestRunner:assertEqual(#screen .. screen[1]:match("<.->"), "1<name_taken>") end
        TestRunner:assertEqual(cloud.files[name] .. open(), "20")
    end
end)

TestRunner:test("stopped before it began, while one of the last run is still on its way: what lies there stays", function()
    fresh()
    local name, other = put(nameAt(now), 5), nameAt(now - 60)
    ask("send", name)
    cloud.unsaid[name] = true
    cloud.stops = function()
        local f = assert(io.open(DIR .. "/.backup_upload", "w"))
        f:write(table.concat({ tostring(cloud.folder.epoch), os.time(), 5, other }, "\n"))
        f:close()
    end
    TestRunner:assertEqual((ask("send", name)), "stopped")
    TestRunner:assertEqual(#later .. open() .. inCloud(), "0" .. name)
end)

TestRunner:test("a child process that ends without an answer: a try like every other", function()
    fresh()
    local name = put(nameAt(now), 5)
    waiting(name)
    local beside, runInSubprocess = waits.beside, waits.runInSubprocess
    local function ends(_text, task)
        local n, result = #cloud.puts, task()
        if #cloud.puts == n then return true, result end
        cloud.files[name] = 2
        return true
    end
    waits.beside, waits.runInSubprocess = ends, ends
    for _try = 1, 6 do lookLater(1.1) end
    local by_itself = #cloud.puts .. inCloud() .. open()
    local why, goes_later = ask("send", name)
    waits.beside, waits.runInSubprocess = beside, runInSubprocess
    TestRunner:assertEqual(by_itself, "3")
    TestRunner:assertEqual(why .. " " .. tostring(goes_later) .. " " .. open(), "broke_off true " .. name .. "=1")
end)

TestRunner:test("KOReader is closed over an upload, and then another folder is chosen: that one hears nothing of it", function()
    fresh()
    local name = put("before the update.koa", 5)
    cloud.folder.epoch = "first"
    waiting(name)
    saved()
    closedOver(function() CloudBackup.look(plugin) end)
    cloud.folder, cloud.files = { name = "Another", epoch = "second", backups = {} }, { [name] = 20 }
    cloud.folder.backups[nameAt(now)] = { part = os.time() - 3600 }
    for _hour = 1, 3 do lookLater(1) end
    TestRunner:assertEqual(inCloud() .. " " .. open() .. #cloud.puts, name .. " 1")
end)

TestRunner:test("KOReader is closed over an upload nobody waits for: the next start does not begin the same one beside it", function()
    fresh()
    local name = put(nameAt(now), 5)
    waiting(name)
    cloud.meanwhile = function()
        -- (the next start: the same notes, and nothing is known to be at work)
        package.loaded["koassistant.storage.cloud_backup"] = nil
        local Next = require("koassistant.storage.cloud_backup")
        package.loaded["koassistant.storage.cloud_backup"] = CloudBackup
        Next.look(plugin)
        TestRunner:assertEqual(#cloud.puts .. " " .. #later, "1 0")
        cloud.folder.failed_at = cloud.folder.failed_at - 3700
        Next.look(plugin)
        TestRunner:assertEqual(#cloud.puts, 2, "an hour later it does")
    end
    CloudBackup.look(plugin)
    TestRunner:assertEqual(tostring(cloud.folder.failed_at) .. open(), "nil", "and once it is through nothing is held back")
    -- (closed over a clean-up: that writes nothing there, so nothing waits for it)
    cloud.folder.backups[name], cloud.files[name] = { part = os.time() - 3600, of = 5 }, 1
    local delete, held = door.delete, "not asked"
    door.delete = function(item)
        held = cloud.folder.failed_at
        return delete(item)
    end
    CloudBackup.look(plugin)
    door.delete = delete
    TestRunner:assertEqual(tostring(held) .. inCloud() .. open(), "nil")
end)

TestRunner:test("another folder is chosen while a backup is on its way: what came of it is not noted for that one", function()
    fresh()
    local name = put(nameAt(now), 5)
    waiting(name)
    cloud.no.put = "broke_off"
    cloud.meanwhile = function() cloud.folder = { name = "Another" } end
    CloudBackup.look(plugin)
    TestRunner:assertEqual(open() .. tostring(cloud.folder.failed_at) .. #screen .. #cloud.puts, "nil01")
end)

TestRunner:test("one upload at a time: the reader's own waits for an unseen one, and an unseen one for the reader's", function()
    fresh()
    local one, two, mine = put(nameAt(now)), put(nameAt(now + 1)), put(nameAt(now + 2))
    waiting(one, two)
    local why, waits
    cloud.meanwhile = function() why, waits = ask("send", mine) end
    CloudBackup.look(plugin)
    TestRunner:assertEqual(why .. " " .. tostring(waits), "queued true")
    TestRunner:assertEqual(table.concat(cloud.puts, " ") .. open(), two .. " " .. one .. " " .. mine, "it follows by itself, once")
    -- the same backup, twice
    cloud.puts, cloud.files[mine] = {}, nil
    cloud.meanwhile = function() CloudBackup.look(plugin) end
    ask("send", mine)
    TestRunner:assertEqual(#cloud.puts .. " " .. #later .. " " .. later[1][1], "1 1 60")
    later[1][2]()
    TestRunner:assertEqual(#cloud.puts, 1, "a minute later there is nothing left to do")
end)

-- ── The automatic one ────────────────────────────────────────────────────────

local HOUR = 3600
TestRunner:test("when an automatic backup is due", function()
    fresh()
    local function due(how, hours, more)
        local list = hours and { { auto = true, ours = true, time = now - hours * HOUR } } or {}
        for i, one in ipairs(more or {}) do table.insert(list, i, one) end
        return CloudBackup.isDue(how, list, now)
    end
    for _idx, c in ipairs({
        { "daily", nil, true }, { "daily", 19, false }, { "daily", 21, true }, { "weekly", 6 * 24, false }, { "weekly", 7 * 24, true },
        { "monthly", 29 * 24, false }, { "monthly", 30 * 24, true }, { "off", nil, false }, { nil, nil, false }, { "off", 9999, false },
        -- (the clock of a reader that was empty)
        { "weekly", -40000, true }, { "weekly", -2, false },
    }) do
        TestRunner:assertEqual(due(c[1], c[2]), c[3], tostring(c[1]) .. " " .. tostring(c[2]))
    end
    TestRunner:assertTrue(due("daily", 30, { { time = now, ours = true }, { time = now, auto = true } }),
        "one made by hand and another device's do not count")
    TestRunner:assertFalse(due("weekly", 3, { { time = now + 9999 * HOUR, auto = true, ours = true } }),
        "one with the date of a wrong clock hides the last one, but not from here")
end)

TestRunner:test("the automatic backup: everything but the keys, in the background or not at all, and the extra ones go", function()
    fresh({ auto_backup = "daily", backup_to_cloud = true })
    now = os.time()
    for day = 1, 3 do
        local old = put(nameAt(now - day * 86400, "_auto_" .. MINE))
        cloud.files[old] = 3
    end
    cloud.files[nameAt(now - 9 * 86400, "_auto_" .. OTHER)] = 3
    -- no child process: not now, and no word
    cloud.none = true
    CloudBackup.look(plugin)
    TestRunner:assertEqual(#made .. " " .. #screen, "0 0")
    cloud.none = nil
    -- a restore is at work: the next look does it
    made.gives = { success = false, error = "in progress", busy = true }
    CloudBackup.look(plugin)
    TestRunner:assertEqual(#screen, 0)
    -- a failure is said, once
    made.gives = { success = false, error = "No room." }
    CloudBackup.look(plugin); CloudBackup.look(plugin)
    TestRunner:assertEqual(table.concat(screen, "|"), "The automatic backup could not be created.\n\nNo room.")
    made.gives = nil
    -- not beside an answer that arrives, nor beside a sync
    for _idx, way in ipairs({ "answer", "sync" }) do
        _G.KOAssistantStreaming, cloud.syncing = way == "answer" or nil, way == "sync"
        CloudBackup.look(plugin)
        TestRunner:assertEqual(#made .. " " .. #later .. " " .. later[#later][1], "0 " .. _idx .. " 60", way)
    end
    _G.KOAssistantStreaming, cloud.syncing = nil, false
    later[#later][2]()
    local kinds = {}
    for kind in pairs(made[1].kinds) do kinds[#kinds + 1] = kind end
    table.sort(kinds)
    TestRunner:assertEqual(table.concat(kinds, " ") .. " " .. tostring(made[1].auto), "actions books chats content notebooks results settings true")
    local three = {}
    for day = 2, 0, -1 do three[#three + 1] = nameAt(now - day * 86400, "_auto_" .. MINE) end
    TestRunner:assertEqual(here(), table.concat(three, " "))
    TestRunner:assertEqual(inCloud(), nameAt(now - 9 * 86400, "_auto_" .. OTHER) .. " " .. table.concat(three, " "), "in the cloud too, another device's stays")
    CloudBackup.look(plugin)
    TestRunner:assertEqual(#made .. " " .. #screen .. " " .. open(), "1 1 ", "once")
end)

-- A look while the clock says so
TestRunner:test("a clock that starts in 1970: what was just made is not the one that goes, here and there", function()
    fresh({ auto_backup = "weekly", backup_to_cloud = true })
    local old = {}
    for day = 11, 13 do
        old[#old + 1] = put(nameAt(os.time() - day * 86400, "_auto_" .. MINE))
        cloud.files[old[#old]] = 3
    end
    lookAt(3 * 86400)
    table.sort(old)
    local all = nameAt(now, "_auto_" .. MINE) .. " " .. table.concat(old, " ")
    TestRunner:assertEqual(here(), all)
    TestRunner:assertEqual(inCloud(), all)
    local another = put("before the update.koa", 9)
    ask("send", another)
    TestRunner:assertEqual(inCloud(), "before the update.koa " .. all, "nor with the next upload")
    -- (the clock is right again: it goes in its turn, here and there)
    lookAt(os.time() + 86400)
    TestRunner:assertEqual(here(), inCloud())
    TestRunner:assertEqual(howMany(here()), 4)
end)

TestRunner:test("uploading turned off: what waits is forgotten, what has to go still goes", function()
    fresh()
    local name = put(nameAt(now))
    local stopped = nameAt(now - 60)
    cloud.folder.backups = { [name] = { waits = 2 }, [stopped] = { part = os.time() - 3600 } }
    cloud.files[stopped] = 1
    CloudBackup.forgetWaiting()
    CloudBackup.look(plugin)
    TestRunner:assertEqual(open() .. inCloud() .. #cloud.puts, "0")
    -- (a reset where there is no cloud folder: nothing is written)
    cloud.folder, on_disk = nil, "as it was"
    CloudBackup.forgetWaiting()
    TestRunner:assertEqual(on_disk, "as it was")
end)

TestRunner:test("an automatic backup the reader uploads by hand goes later too, whether new ones are uploaded or not", function()
    fresh({ auto_backup = "off" })
    local older, auto = put(nameAt(now - 60, "_auto_" .. MINE)), put(nameAt(now, "_auto_" .. MINE))
    cloud.online = false
    local ways = {}
    CloudBackup.send(plugin, older, function(why, goes_later) ways[1] = why .. " " .. tostring(goes_later) end)
    TestRunner:assertEqual(ways[1] .. " " .. open(), "unreached true " .. older .. "=0")
    cloud.online = true
    CloudBackup.look(plugin)
    TestRunner:assertEqual(inCloud(), older, "that one alone, not " .. auto)
end)

TestRunner:test("KOReader was closed over an automatic backup: the newest one goes with the next look, once", function()
    fresh({ auto_backup = "daily", backup_to_cloud = true })
    now = os.time()
    put(nameAt(now - 86400, "_auto_" .. MINE))
    local newest = put(nameAt(now - 60, "_auto_" .. MINE))
    put(nameAt(now - 1, "_auto_" .. OTHER)); put(nameAt(now))
    CloudBackup.look(plugin); CloudBackup.look(plugin)
    TestRunner:assertEqual(inCloud() .. " " .. #cloud.puts .. " " .. #made, newest .. " 1 0")
    -- (deleted there by the reader: it does not come again)
    cloud.files = {}
    CloudBackup.look(plugin)
    TestRunner:assertEqual(inCloud() .. #cloud.puts, "1")
end)

TestRunner:test("a backup without some books: said when it is not the same as the last time, and the last whole one stays", function()
    fresh({ auto_backup = "daily", backup_to_cloud = true })
    local day = os.time() + 200 * 86400
    local whole = put(nameAt(day - 86400, "_auto_" .. MINE))
    for i, left_out in ipairs({ { "Ferry.epub" }, { "Ferry.epub" }, { "Ferry.epub", "Orchard.epub" }, { "Ferry.epub", "Orchard.epub" }, {},
            { "Ferry.epub" } }) do
        made.left_out = left_out
        lookAt(day + i * 86400)
        if i == 4 then
            TestRunner:assertTrue(here():find(whole, 1, true) and cloud.files[whole] == nil, "here it is, and there it never was")
            local names = select(2, here():gsub("%.koa", ""))
            TestRunner:assertEqual(names .. " " .. select(2, inCloud():gsub("%.koa", "")), "4 3")
        end
    end
    TestRunner:assertEqual(table.concat(screen, "|"), "without Ferry.epub|without Ferry.epub, Orchard.epub|without Ferry.epub")
    TestRunner:assertTrue(here():find(whole, 1, true) == nil, "one with everything in it is there again: the old one goes")
end)

-- One automatic backup a day, from `day` on; before(i) prepares each
local function everyDay(day, n, before_it)
    for i = 1, n do
        if before_it then before_it(i, day + i * 86400) end
        lookAt(day + i * 86400)
    end
end

TestRunner:test("its answer was lost, and here it has another name by then: whole it stays there, a part goes", function()
    for _idx, arrived in ipairs({ 5, 2 }) do
        for _jdx, tail in ipairs({ "_" .. MINE, "_auto_" .. MINE }) do
            fresh()
            local name = put(nameAt(os.time() + 850 * 86400, tail), 5)
            cloud.no.put = "broke_off"
            ask("send", name)
            cloud.no.put, cloud.files[name] = nil, arrived
            os.rename(DIR .. "/" .. name, DIR .. "/before the update.koa")
            lookLater(1.1)
            TestRunner:assertEqual(inCloud() .. open() .. #cloud.puts, (arrived == 5 and name or "") .. "1", tail)
        end
    end
end)

TestRunner:test("and one that goes by itself counts then as every other; one the reader uploaded stays", function()
    for _idx, by_hand in ipairs({ false, true }) do
        local features = { auto_backup = "daily", backup_to_cloud = true }
        fresh(features)
        local day = os.time() + 860 * 86400
        cloud.no.put, cloud.online = "broke_off", not by_hand
        everyDay(day, 1)
        local name = here()
        if by_hand then
            cloud.online = true
            ask("send", name)
        end
        os.remove(DIR .. "/" .. name)
        cloud.no.put, cloud.files[name] = nil, 3
        everyDay(day + 86400, 1)
        TestRunner:assertEqual(tostring(cloud.files[name]) .. " " .. howMany(inCloud()), "3 2")
        everyDay(day + 2 * 86400, 5)
        TestRunner:assertEqual(tostring(cloud.files[name]) .. " " .. howMany(inCloud()), by_hand and "3 4" or "nil 3")
    end
end)

TestRunner:test("an automatic backup the reader wants uploaded: no newer one deletes it before it is", function()
    fresh({ auto_backup = "daily", backup_to_cloud = true })
    local day = os.time() + 900 * 86400
    cloud.online = false
    everyDay(day, 1)
    local wanted = here()
    ask("send", wanted)
    everyDay(day + 86400, 5)
    local function isHere() return tostring(lfs.attributes(DIR .. "/" .. wanted, "size")) end
    TestRunner:assertEqual(howMany(here()) .. " " .. isHere(), "4 3")
    cloud.online = true
    everyDay(day + 6 * 86400, 2)
    TestRunner:assertEqual(howMany(here()) .. " " .. isHere() .. " " .. tostring(cloud.files[wanted]), "3 nil 3")
    -- (one that is gone here before that, and was never there, leaves no note)
    cloud.online = false
    everyDay(day + 9 * 86400, 1)
    local gone = nameAt(now, "_auto_" .. MINE)
    ask("send", gone)
    os.remove(DIR .. "/" .. gone)
    lookAt(now + 60)
    TestRunner:assertEqual(tostring(cloud.folder.backups[gone]), "nil")
end)

TestRunner:test("made without a connection, and KOReader is closed each time: they all go once there is one", function()
    fresh({ auto_backup = "daily", backup_to_cloud = true })
    local day = os.time() + 870 * 86400
    saved()
    cloud.online = false
    everyDay(day, 3, restart)
    restart()
    cloud.online = true
    lookAt(now + 60)
    TestRunner:assertEqual(#made .. " " .. inCloud(), "3 " .. here())
end)

TestRunner:test("the cloud folder is chosen again, or another one for a while: what the reader uploaded stays there all the same", function()
    local features = { auto_backup = "daily" }
    fresh(features)
    local day = os.time() + 880 * 86400
    everyDay(day, 1)
    local mine = here()
    ask("send", mine)
    features.backup_to_cloud = true
    cloud.folder, cloud.stops = { name = "Another" }, function(task) task() end
    ask("send", mine)
    cloud.folder, cloud.stops = { name = "My Cloud" }, nil
    everyDay(day + 86400, 5)
    TestRunner:assertEqual(tostring(cloud.files[mine]) .. " " .. howMany(inCloud()) .. " " .. tostring(here():find(mine, 1, true)), "3 4 nil")
end)

TestRunner:test("a part that came there late is no backup either, once the backup itself is deleted here", function()
    fresh({ auto_backup = "daily", backup_to_cloud = true })
    local day = os.time() + 895 * 86400
    everyDay(day, 1)
    local whole = inCloud()
    -- (given up; nothing was there of it for a while)
    local part = nameAt(day + 2 * 86400, "_auto_" .. MINE)
    cloud.no[part] = "too_large"
    everyDay(day + 86400, 1)
    lookAt(now + 3700)
    TestRunner:assertEqual(inCloud() .. open(), whole)
    cloud.files[part], cloud.online = 1, false
    everyDay(day + 2 * 86400, 3)
    TestRunner:assertEqual(tostring(here():find(part, 1, true)), "nil")
    cloud.online = true
    everyDay(day + 5 * 86400, 1)
    TestRunner:assertEqual(tostring(cloud.files[whole]) .. " " .. howMany(inCloud()), "nil 4", "three newer ones are there, and that part")
end)

TestRunner:test("each one that is given up is told, whatever was told before", function()
    fresh({ auto_backup = "daily", backup_to_cloud = true })
    local day = os.time() + 890 * 86400
    cloud.no.put, cloud.nothing_went = "too_large", true
    everyDay(day, 3)
    TestRunner:assertEqual(#made .. " " .. #screen .. " " .. open(), "3 3 ")
end)

TestRunner:test("the cloud does not say how large its files are: this device knows it, and the backup with the books stays", function()
    fresh({ auto_backup = "daily", backup_to_cloud = true })
    local day = os.time() + 400 * 86400
    made.size = 300
    everyDay(day, 1)
    local large = inCloud()
    made.size = 10
    everyDay(day + 86400, 6, function(i)
        for name in pairs(cloud.files) do cloud.unsaid[name] = i > 2 end
        os.remove(DIR .. "/" .. large)
    end)
    TestRunner:assertEqual(cloud.files[large] .. " " .. howMany(inCloud()), "300 4")
end)

TestRunner:test("the cloud folder was removed and chosen again: its notes are gone, and the old ones go there all the same", function()
    for i, connected in ipairs({ true, false }) do
        fresh({ auto_backup = "daily", backup_to_cloud = true })
        local day = os.time() + (430 + i * 10) * 86400
        everyDay(day, 4)
        cloud.folder, cloud.online = { name = "My Cloud" }, connected
        everyDay(day + 4 * 86400, 1)
        cloud.online = true
        everyDay(day + 5 * 86400, 1)
        TestRunner:assertEqual(inCloud(), here(), tostring(connected))
        TestRunner:assertEqual(howMany(here()), 3)
        local n = 0
        for _name in pairs(cloud.folder.backups) do n = n + 1 end
        TestRunner:assertEqual(n, 3, "no note of one that is gone")
    end
end)

TestRunner:test("KOReader's folder was copied to a second device of this model: neither deletes what the other put there", function()
    fresh({ auto_backup = "daily", backup_to_cloud = true })
    local day = os.time() + 500 * 86400
    local theirs = {}
    for i = 1, 3 do
        theirs[i] = nameAt(day - i * 86400 - 7200, "_auto_" .. MINE)
        cloud.files[theirs[i]] = 3
    end
    everyDay(day, 5)
    for i, name in ipairs(theirs) do TestRunner:assertEqual(cloud.files[name], 3, i) end
    TestRunner:assertEqual(howMany(inCloud()), 6)
end)

TestRunner:test("an automatic backup the reader uploaded: it stays there until they delete it", function()
    local features = { auto_backup = "daily" }
    fresh(features)
    local day = os.time() + 600 * 86400
    everyDay(day, 1)
    local mine = here()
    ask("send", mine)
    features.backup_to_cloud = true
    everyDay(day + 86400, 5)
    TestRunner:assertEqual(tostring(cloud.files[mine]) .. " " .. howMany(inCloud()) .. " " .. howMany(here()), "3 4 3")
    ask("delete", { name = mine })
    everyDay(day + 6 * 86400, 1)
    TestRunner:assertEqual(tostring(cloud.files[mine]) .. " " .. tostring(cloud.folder.backups[mine]), "nil nil")
end)

TestRunner:test("a part of a backup is no backup: the last one with everything in it stays beside it", function()
    fresh({ auto_backup = "daily", backup_to_cloud = true })
    local day = os.time() + 700 * 86400
    everyDay(day, 1)
    local whole = inCloud()
    local part = nameAt(day + 2 * 86400, "_auto_" .. MINE)
    cloud.no[part] = "broke_off"
    everyDay(day + 86400, 1)
    cloud.files[part], made.left_out = 1, { "Ferry.epub" }
    everyDay(day + 2 * 86400, 5, function() TestRunner:assertEqual(cloud.files[whole], 3) end)
    TestRunner:assertEqual(tostring(cloud.files[whole]) .. " " .. tostring(cloud.files[part]) .. " " .. howMany(inCloud()), "3 nil 4")
end)

TestRunner:test("an answer begins to arrive while the automatic backup is made: it is uploaded a minute later, not an hour", function()
    fresh({ auto_backup = "daily", backup_to_cloud = true })
    made.meanwhile = function() _G.KOAssistantStreaming = true end
    lookAt(os.time() + 800 * 86400)
    TestRunner:assertEqual(#made .. " " .. cloud.asked .. " " .. #later .. " " .. later[1][1] .. " " .. tostring(cloud.folder.failed_at), "1 0 1 60 nil")
    _G.KOAssistantStreaming = nil
    lookAt(now + 60)
    TestRunner:assertEqual(howMany(inCloud()) .. open() .. #screen .. #made, "101")
end)

TestRunner:test("a cloud folder alone uploads nothing: only where the reader turned that on", function()
    for i, on in ipairs({ false, true }) do
        fresh({ auto_backup = "monthly", backup_to_cloud = on or nil })
        for month = 1, 5 do lookAt(os.time() + (i * 200 + month * 40) * 86400) end
        TestRunner:assertEqual(#made .. " " .. open() .. " " .. howMany(inCloud()) .. " " .. #screen, on and "5  3 0" or "5  0 0")
        TestRunner:assertEqual(next(cloud.folder.backups or {}) ~= nil, on, "nor is anything noted")
    end
end)

TestRunner:test("off, and nothing waits: a look does nothing at all", function()
    fresh({})
    local new = BackupManager.new
    BackupManager.new = function() error("not even the folder") end
    CloudBackup.look(plugin)
    BackupManager.new = new
    TestRunner:assertEqual(cloud.asked + #made + #screen + #later, 0)
end)

os.execute(string.format('rm -rf "%s"', DIR))
_G.KOAssistantStreaming, before.streaming = before.streaming, nil
for name, module in pairs(before) do package.loaded[name] = module or nil end

TestRunner:summary()
return TestRunner.failed == 0
