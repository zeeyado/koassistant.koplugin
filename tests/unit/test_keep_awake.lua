-- The device stays awake while a run is on its way (B1089). KOReader puts a
-- reader to sleep some time after the last touch, and the request on its way
-- stops there. This file runs koassistant/core/keep_awake.lua on stand-ins for
-- what it moves in KOReader (the switch its auto suspend reads, the count that
-- holds standby off, a Kindle's timer), and the two that hold it: a waiting
-- line that moves (koassistant/ui/waiting.lua) and a run behind the page
-- (koassistant/ui/background_tasks.lua).
--
-- Run: lua tests/unit/test_keep_awake.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
end
setupPaths()
require("mock_koreader")

local TestRunner = require("test_runner"):new()
local function suite(name) print(string.format("\n  [%s]", name)) end

-- What this file replaces is put back at its end (the suite is one process)
local STOOD_IN = { "device", "ui/uimanager", "pluginshare", "koassistant.core.logger" }
local UNDER_THEM = { "koassistant.core.keep_awake", "koassistant.ui.waiting", "koassistant.ui.background_tasks" }
local saved = {}
for _idx, k in ipairs(STOOD_IN) do saved[k] = package.loaded[k] end
for _idx, k in ipairs(UNDER_THEM) do
    saved[k] = package.loaded[k]
    package.loaded[k] = nil
end
local real_time = os.time

-- The clock and KOReader's scheduler: pass(seconds) runs what falls due
local now, queue, standby_held, warnings
os.time = function(t) return t and real_time(t) or now end -- luacheck: ignore 122

package.loaded["ui/uimanager"] = {
    scheduleIn = function(_self, sec, fn) queue[#queue + 1] = { at = now + sec, fn = fn } end,
    unschedule = function(_self, fn)
        for i = #queue, 1, -1 do if queue[i].fn == fn then table.remove(queue, i) end end
    end,
    -- (KOReader's own count: allowing more often than it was prevented ends the app)
    preventStandby = function() standby_held = standby_held + 1 end,
    allowStandby = function()
        assert(standby_held > 0, "allowing standby that isn't prevented")
        standby_held = standby_held - 1
    end,
    nextTick = function(_self, fn) queue[#queue + 1] = { at = now, fn = fn } end,
    show = function() end,
    close = function() end,
    setDirty = function() end,
}
local function pass(seconds)
    local till = now + seconds
    while true do
        local due
        for i, task in ipairs(queue) do
            if task.at <= till and (not due or task.at < queue[due].at) then due = i end
        end
        if not due then break end
        local task = table.remove(queue, due)
        now = math.max(now, task.at)
        task.fn()
    end
    now = till
end

local PluginShare = {}
package.loaded["pluginshare"] = PluginShare
package.loaded["koassistant.core.logger"] = {
    dbg = function() end, info = function() end, err = function() end,
    warn = function(...)
        local words = {}
        for i = 1, select("#", ...) do words[i] = tostring((select(i, ...))) end
        warnings[#warnings + 1] = table.concat(words, " ")
    end,
}

-- A device: what KOReader says of it, and a Kindle's timer
local function device(o)
    local d = {
        pushes = 0,
        canSuspend = function() return o.suspends end,
        isPocketBook = function() return o.pocketbook or false end,
        isKindle = function() return o.kindle or false end,
        isAndroid = function() return o.android or false end,
        hasWifiManager = function() return true end,
    }
    local power = {
        isCharging = function() return o.charging or false end,
        isCharged = function() return o.charged or false end,
        resetT1Timeout = o.kindle and function() d.pushes = d.pushes + 1 end or nil,
    }
    d.getPowerDevice = function() return power end
    package.loaded["device"] = d
    return d
end
local KOBO, KINDLE = { suspends = true }, { suspends = true, kindle = true }

local KeepAwake
-- A fresh start of the app on that device
local function start(o)
    now, queue, standby_held, warnings = 1000000, {}, 0, {}
    PluginShare.pause_auto_suspend, PluginShare.keepalive = nil, nil
    package.loaded["koassistant.core.keep_awake"] = nil
    local d = device(o)
    KeepAwake = require("koassistant.core.keep_awake")
    return d
end
-- Whether KOReader's auto suspend would let it be (its own reading of the switch)
local function heldAwake() return PluginShare.pause_auto_suspend and true or false end

suite("What it does in KOReader, and puts back")

TestRunner:test("held from the first run to the last one's end, and everything is as it was", function()
    start(KOBO)
    TestRunner:assertTrue(KeepAwake.works(), "a Kobo sleeps by KOReader's auto suspend")
    TestRunner:assertTrue(not heldAwake() and standby_held == 0, "nothing on its way: nothing held")
    local a = KeepAwake.hold()
    TestRunner:assertTrue(heldAwake() and standby_held == 1, "the first run holds the sleep and standby off")
    local b = KeepAwake.hold()
    TestRunner:assertEqual(standby_held, 1, "once, whoever else holds it")
    a()
    TestRunner:assertTrue(heldAwake(), "one run is still on its way")
    a()
    TestRunner:assertTrue(heldAwake(), "a second end of the same run counts for nothing")
    b()
    TestRunner:assertEqual(PluginShare.pause_auto_suspend, nil, "the switch is what it was")
    TestRunner:assertEqual(standby_held, 0, "standby too")
    TestRunner:assertEqual(#queue, 0, "and nothing is left to look at")
end)

TestRunner:test("another plugin's own use of the switch is kept", function()
    start(KOBO)
    PluginShare.pause_auto_suspend = true -- KOReader's page turner is on
    local release = KeepAwake.hold()
    TestRunner:assertTrue(heldAwake())
    release()
    TestRunner:assertEqual(PluginShare.pause_auto_suspend, true, "it turns pages on")

    -- it is switched off while a run holds: ours comes back at the next look,
    -- and what is put back is its last word
    release = KeepAwake.hold()
    PluginShare.pause_auto_suspend = false
    pass(KeepAwake.EVERY)
    TestRunner:assertTrue(heldAwake(), "held again at the next look")
    release()
    TestRunner:assertEqual(PluginShare.pause_auto_suspend, false, "and its last word is put back")

    -- it is switched on while a run holds, and the run ends before the next look
    release = KeepAwake.hold()
    PluginShare.pause_auto_suspend = true
    release()
    TestRunner:assertEqual(PluginShare.pause_auto_suspend, true, "a value set over ours is left alone")
end)

TestRunner:test("a Kindle's screensaver timer is pushed back at once and every four minutes", function()
    local d = start(KINDLE)
    local release = KeepAwake.hold()
    TestRunner:assertEqual(d.pushes, 1, "at the start: the reader may have touched nothing for nine minutes")
    pass(20 * 60)
    TestRunner:assertEqual(d.pushes, 6, "and every four minutes")
    release()
    pass(20 * 60)
    TestRunner:assertEqual(d.pushes, 6, "not after the end")

    -- KOReader's own exceptions: its KeepAlive plugin, and charging
    PluginShare.keepalive = true
    release = KeepAwake.hold()
    release()
    TestRunner:assertEqual(d.pushes, 6, "with KeepAlive on there is no timer to push")
    d = start({ suspends = true, kindle = true, charging = true })
    KeepAwake.hold()()
    TestRunner:assertEqual(d.pushes, 0, "nor while it charges")
    d = start({ suspends = true, kindle = true, charging = true, charged = true })
    KeepAwake.hold()()
    TestRunner:assertEqual(d.pushes, 1, "but when it is full on the charger it sleeps again")
    d = start(KOBO)
    KeepAwake.hold()()
    TestRunner:assertEqual(d.pushes, 0, "and a Kobo has no such timer")
end)

TestRunner:test("a PocketBook, whose firmware sleeps, is held too; a computer and an Android reader are left alone", function()
    start({ pocketbook = true })
    local release = KeepAwake.hold()
    TestRunner:assertEqual(standby_held, 1, "KOReader tells the firmware through its standby count")
    release()
    TestRunner:assertEqual(standby_held, 0)
    for _idx, o in ipairs({ {}, { android = true } }) do
        start(o)
        TestRunner:assertTrue(not KeepAwake.works(), "KOReader does not put it to sleep")
        release = KeepAwake.hold()
        TestRunner:assertTrue(not heldAwake() and standby_held == 0 and #queue == 0, "nothing is touched")
        release()
        KeepAwake.alive()
        TestRunner:assertTrue(not heldAwake() and standby_held == 0 and #queue == 0)
    end
end)

TestRunner:test("a run that hangs is let go after two hours; one that shows it is alive is not", function()
    start(KOBO)
    local release = KeepAwake.hold()
    pass(KeepAwake.LONGEST - 60)
    TestRunner:assertTrue(heldAwake(), "two hours are its own")
    pass(10 * 60)
    TestRunner:assertTrue(not heldAwake() and standby_held == 0, "then the device may sleep")
    TestRunner:assertEqual(#warnings, 1, "and the log says so")
    KeepAwake.alive()
    TestRunner:assertTrue(heldAwake() and standby_held == 1, "its next step holds it again")
    release()
    TestRunner:assertTrue(not heldAwake() and standby_held == 0, "and its end ends it")
    KeepAwake.alive()
    TestRunner:assertTrue(not heldAwake() and standby_held == 0, "with nothing on its way a sign of life is nothing")

    start(KOBO)
    release = KeepAwake.hold()
    for _i = 1, 10 do -- a build of five hours, a step each half hour
        pass(30 * 60)
        KeepAwake.alive()
    end
    TestRunner:assertTrue(heldAwake() and #warnings == 0, "a long build with its steps is held to its end")
    release()
end)

suite("Who holds it")

TestRunner:test("a waiting line that moves, to its end, whichever way it ends", function()
    start(KOBO)
    package.loaded["koassistant.ui.waiting"] = nil
    local Waiting = require("koassistant.ui.waiting")
    local stop = Waiting.tick(function() end)
    TestRunner:assertTrue(heldAwake(), "while it runs")
    pass(3)
    TestRunner:assertTrue(heldAwake())
    stop()
    TestRunner:assertTrue(not heldAwake(), "until it is stopped")
    stop()
    TestRunner:assertEqual(standby_held, 0, "stopped twice it counts once")

    local open = true
    Waiting.tick(function() if not open then return false end end)
    pass(2)
    TestRunner:assertTrue(heldAwake())
    open = false
    pass(2)
    TestRunner:assertTrue(not heldAwake() and standby_held == 0, "its window went: it ends by itself")

    Waiting.tick(function() error("broken") end)
    pass(2)
    TestRunner:assertTrue(not heldAwake() and standby_held == 0, "and so does one that fails")

    stop = Waiting.tick(function() end, { awake = false })
    TestRunner:assertTrue(not heldAwake() and standby_held == 0,
        "a window that may wait for hours does not hold it (the build's)")
    stop()
    TestRunner:assertEqual(standby_held, 0)
end)

TestRunner:test("a run behind the page while it is on its way, not while it waits for the connection or for the reader", function()
    start(KOBO)
    package.loaded["koassistant.ui.background_tasks"] = nil
    local BackgroundTasks = require("koassistant.ui.background_tasks")
    BackgroundTasks._reset()
    local build = BackgroundTasks.add({ kind = "xray", key = "/a.epub", title = "A", own_engine = true, quiet = true })
    TestRunner:assertTrue(heldAwake(), "a build that has begun")
    build:report("waiting")
    TestRunner:assertTrue(not heldAwake() and standby_held == 0, "waiting for the connection can last for hours")
    build:report("running")
    TestRunner:assertTrue(heldAwake(), "it goes on")
    local picture = BackgroundTasks.add({ kind = "picture", key = "p", title = "P", quiet = true })
    build:leave()
    TestRunner:assertTrue(heldAwake(), "a picture is still on its way")
    picture:leave()
    TestRunner:assertTrue(not heldAwake() and standby_held == 0, "nothing is")

    -- a build of many steps: each step's report is its sign of life
    build = BackgroundTasks.add({ kind = "xray", key = "/a.epub", title = "A", own_engine = true, quiet = true })
    for _i = 1, 10 do
        pass(30 * 60)
        build:report("running")
    end
    TestRunner:assertTrue(heldAwake() and #warnings == 0, "five hours of steps")
    BackgroundTasks._reset()
    TestRunner:assertTrue(not heldAwake() and standby_held == 0)
end)

-- Put back what stood here
os.time = real_time -- luacheck: ignore 122
for _idx, k in ipairs(UNDER_THEM) do package.loaded[k] = saved[k] end
for _idx, k in ipairs(STOOD_IN) do package.loaded[k] = saved[k] end

TestRunner:summary()
return TestRunner.failed == 0
