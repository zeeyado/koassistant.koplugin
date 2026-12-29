--[[
Unit tests: X-Ray background auto-update gate module (koassistant/xray/xray_auto.lua)
+ the checkpoint ring (trim logic pure; push/get as a real disk round-trip).

Gate matrix per docs/xray_background_plan.md §3: opt-in, eligibility, threshold,
cap, jump guard, rate limit (stamped at schedule time), in-flight exclusion.

Run: lua tests/unit/test_xray_auto.lua  (auto-discovered by run_tests.lua --unit)
]]

-- Setup test environment
local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."

    package.path = table.concat({
        plugin_dir .. "/?.lua",
        plugin_dir .. "/?/init.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end
setupPaths()

-- Stand-ins for KOReader's modules, which ActionCache requires at load (put back,
-- and TMP_ROOT removed, before the summary)
local STOOD_IN = { "koassistant.artifacts.action_cache", "koassistant.core.gettext", "docsettings", "util", "luasettings" }
local was_loaded, was_settings = {}, rawget(_G, "G_reader_settings")
for _i, name in ipairs(STOOD_IN) do was_loaded[name] = package.loaded[name] end
local TMP_ROOT = "/tmp/koassistant_xray_auto_test_" .. tostring(os.time()) .. "_" .. tostring(math.random(10000))
local SIDECAR_DIR = TMP_ROOT .. "/book.sdr"
os.execute(string.format("mkdir -p %q", SIDECAR_DIR))
package.loaded["koassistant.artifacts.action_cache"] = nil
package.loaded["koassistant.core.gettext"] = nil
package.loaded["docsettings"] = nil
package.loaded["util"] = nil
package.loaded["luasettings"] = nil
require("mock_koreader")
_G.G_reader_settings = {
    _store = {},
    readSetting = function(self, key, default)
        local v = self._store[key]
        if v == nil then return default end
        return v
    end,
    saveSetting = function(self, key, value) self._store[key] = value end,
    flush = function() end,
}
package.loaded["docsettings"] = {
    getSidecarDir = function(_self, _doc_path, _force) return SIDECAR_DIR end,
    isHashLocationEnabled = function() return false end,
}
-- (A folder is made once: every save asks for it, and 1,500 processes that made what
-- was there took most of this file's time, the more the larger the process that starts them.)
local made = {}
package.loaded["util"] = {
    makePath = function(dir)
        if not made[dir] then made[dir] = os.execute(string.format("mkdir -p %q", dir)) end
    end,
}
package.loaded["luasettings"] = {
    open = function() return { readSetting = function() return nil end, close = function() end } end,
}

-- Fresh module (module-level state must start clean)
package.loaded["koassistant.xray.xray_auto"] = nil
local XrayAuto = require("koassistant.xray.xray_auto")
local TestRunner = require("test_runner"):new()

print("Running: test_xray_auto")
print("")
print("  [round 21: unified-engine scheduler pieces]")
-- (The shouldFire threshold/cap gate matrix was retired with the to-position
-- auto-update path — the scheduler's rule is now the one-ahead invariant,
-- checked in main.lua against state; cooldown + truncation are the pure bits.)

local NOW = 1000000

TestRunner:test("cooldownElapsed: stamped at schedule time, binds and expires", function()
    TestRunner:assertEqual(XrayAuto.cooldownElapsed(60, NOW), true, "never scheduled: allowed")
    XrayAuto.markScheduled(NOW)
    TestRunner:assertEqual(XrayAuto.cooldownElapsed(60, NOW + 30), false, "inside the window")
    TestRunner:assertEqual(XrayAuto.cooldownElapsed(60, NOW + 60), true, "window elapsed")
    TestRunner:assertEqual(XrayAuto.cooldownElapsed(0, NOW + 1), true, "zero cooldown never limits")
    TestRunner:assertEqual(XrayAuto.cooldownElapsed(nil, NOW + XrayAuto.RATE_LIMIT_S), true,
        "nil cooldown falls back to the module default")
end)

TestRunner:test("truncateToOneAhead: grid prefix ending one past the reader", function()
    local rungs = { 0.15, 0.3, 0.45, 0.6, 1.0 }
    local labels = { nil, "Ch 2", nil, "Ch 4" }
    local out, out_labels = XrayAuto.truncateToOneAhead(rungs, 0.32, labels)
    TestRunner:assertEqual(#out, 3, "everything to position plus ONE ahead")
    TestRunner:assertEqual(out[3], 0.45, "the one-ahead target")
    TestRunner:assertEqual(out_labels[2], "Ch 2", "labels ride with their rungs")
    out = XrayAuto.truncateToOneAhead(rungs, 0.0)
    TestRunner:assertEqual(#out, 1, "at the start: just the first target")
    out = XrayAuto.truncateToOneAhead(rungs, 0.99)
    TestRunner:assertEqual(#out, 5, "deep position: the whole grid (1.0 is the one ahead)")
    TestRunner:assertEqual(#XrayAuto.truncateToOneAhead({}, 0.5), 0, "empty grid stays empty")
end)

print("")
print("  [user dials (§10; gap dials retired round 21 — stored values still parse)]")

TestRunner:test("dialsFromFeatures: defaults match module constants", function()
    local d = XrayAuto.dialsFromFeatures(nil)
    TestRunner:assertEqual(d.min_gap, XrayAuto.THRESHOLD, "default min gap")
    TestRunner:assertEqual(d.max_gap, XrayAuto.MAX_DELTA, "default max gap")
    TestRunner:assertEqual(d.cooldown_s, XrayAuto.RATE_LIMIT_S, "default cooldown")
end)

TestRunner:test("dialsFromFeatures: custom values convert; inverted window clamps", function()
    local d = XrayAuto.dialsFromFeatures({
        xray_auto_min_gap = 10, xray_auto_max_gap = 40, xray_auto_cooldown = 5 })
    TestRunner:assertEqual(d.min_gap, 0.10, "percent to decimal")
    TestRunner:assertEqual(d.max_gap, 0.40, "percent to decimal")
    TestRunner:assertEqual(d.cooldown_s, 300, "minutes to seconds")
    d = XrayAuto.dialsFromFeatures({ xray_auto_min_gap = 20, xray_auto_max_gap = 10 })
    TestRunner:assertEqual(d.max_gap, d.min_gap, "inverted window clamps to min")
end)

print("")
print("  [session state helpers]")

TestRunner:test("cancelInFlight calls the handle once and clears state", function()
    local calls = 0
    XrayAuto.beginFlight()
    XrayAuto.registerCancel(function() calls = calls + 1 end)
    XrayAuto.cancelInFlight()
    XrayAuto.cancelInFlight()
    TestRunner:assertEqual(calls, 1, "cancel handle fires once")
    TestRunner:assertEqual(XrayAuto.isInFlight(), false, "flight cleared")
end)

TestRunner:test("outcome flags: idle close doesn't poison; cancel/discard consumed once", function()
    XrayAuto.consumeOutcomeFlags()  -- drain state left by the previous test's cancel
    -- Idle close (no flight, no handle) must NOT mark cancelled
    XrayAuto.cancelInFlight()
    local c, d = XrayAuto.consumeOutcomeFlags()
    TestRunner:assertEqual(c, false, "idle close is not a cancellation")
    TestRunner:assertEqual(d, false, "nothing discarded")
    -- A real in-flight cancel marks cancelled, consumed exactly once
    XrayAuto.beginFlight()
    XrayAuto.cancelInFlight()
    c, d = XrayAuto.consumeOutcomeFlags()
    TestRunner:assertEqual(c, true, "in-flight cancel recorded")
    c, d = XrayAuto.consumeOutcomeFlags()
    TestRunner:assertEqual(c, false, "consumed once")
    -- Guard discard marks discarded, consumed exactly once
    XrayAuto.markDiscarded()
    c, d = XrayAuto.consumeOutcomeFlags()
    TestRunner:assertEqual(d, true, "discard recorded")
    c, d = XrayAuto.consumeOutcomeFlags()
    TestRunner:assertEqual(d, false, "consumed once")
end)

TestRunner:test("cancelForSleep: kills once, marks slept (not cancelled), idle is a no-op", function()
    XrayAuto.consumeOutcomeFlags()
    -- Idle: nothing to stop, no flag
    TestRunner:assertEqual(XrayAuto.cancelForSleep(), false, "idle returns false")
    local c, d, s = XrayAuto.consumeOutcomeFlags()
    TestRunner:assertEqual(s, false, "idle sleep marks nothing")
    -- In flight: the handle fires once, the flight clears, the outcome is a sleep
    local calls = 0
    XrayAuto.beginFlight("/books/a.epub")
    XrayAuto.registerCancel(function() calls = calls + 1 end)
    TestRunner:assertEqual(XrayAuto.cancelForSleep(), true, "in-flight returns true")
    TestRunner:assertEqual(XrayAuto.cancelForSleep(), false, "second call is idle")
    TestRunner:assertEqual(calls, 1, "handle fired once")
    TestRunner:assertEqual(XrayAuto.isInFlight(), false, "flight cleared")
    TestRunner:assertEqual(XrayAuto.inFlightFile(), nil, "flight file cleared")
    c, d, s = XrayAuto.consumeOutcomeFlags()
    TestRunner:assertEqual(c, false, "a sleep is not a user cancel")
    TestRunner:assertEqual(d, false, "nothing discarded")
    TestRunner:assertEqual(s, true, "sleep recorded")
    c, d, s = XrayAuto.consumeOutcomeFlags()
    TestRunner:assertEqual(s, false, "consumed once")
    -- A real cancel never reads as a sleep
    XrayAuto.beginFlight()
    XrayAuto.cancelInFlight()
    c, d, s = XrayAuto.consumeOutcomeFlags()
    TestRunner:assertEqual(c, true, "cancel recorded")
    TestRunner:assertEqual(s, false, "cancel is not a sleep")
    -- A step still being prepared (in flight, no handle yet: the large-request
    -- warning waiting for the reader) is left alone: nothing killed, no flag,
    -- the flight stays so the reader's answer after waking proceeds normally
    XrayAuto.beginFlight("/books/a.epub")
    TestRunner:assertEqual(XrayAuto.cancelForSleep(), false, "nothing sent = nothing killed")
    TestRunner:assertEqual(XrayAuto.isInFlight(), true, "preparing flight untouched")
    c, d, s = XrayAuto.consumeOutcomeFlags()
    TestRunner:assertEqual(s, false, "no stale sleep flag")
    XrayAuto.endFlight()
end)

TestRunner:test("chainBusy: a build parked for the network is not busy", function()
    TestRunner:assertEqual(XrayAuto.chainBusy(), false, "idle")
    XrayAuto.beginLadderBuild("/books/a.epub", { 0.2, 0.4 }, nil, { silent = true })
    TestRunner:assertEqual(XrayAuto.chainBusy(), true, "active chain is busy")
    XrayAuto.setAwaitingNetwork(true)
    TestRunner:assertEqual(XrayAuto.chainBusy(), false, "parked chain lets installs run")
    TestRunner:assertEqual(XrayAuto.ladderBuild() ~= nil, true, "still the active build")
    XrayAuto.endLadderBuild()
    TestRunner:assertEqual(XrayAuto.chainBusy(), false, "ended")
end)

TestRunner:test("flight file scopes the display (watchdog retired 2026-08-05)", function()
    XrayAuto.consumeOutcomeFlags()
    XrayAuto.beginFlight("/books/a.epub")
    TestRunner:assertEqual(XrayAuto.inFlightFile(), "/books/a.epub", "flight carries its file")
    XrayAuto.cancelInFlight()
    local c = XrayAuto.consumeOutcomeFlags()
    TestRunner:assertEqual(c, true, "in-flight cancel recorded")
    TestRunner:assertEqual(XrayAuto.inFlightFile(), nil, "flight file cleared on cancel")
    -- endFlight clears the file too
    XrayAuto.beginFlight("/books/c.epub")
    XrayAuto.endFlight()
    TestRunner:assertEqual(XrayAuto.inFlightFile(), nil, "flight file cleared on end")
end)

TestRunner:test("failure trace is per-file and cleared by success", function()
    XrayAuto.recordFailure("/books/a.epub", "boom")
    TestRunner:assertEqual(XrayAuto.lastFailure("/books/a.epub"), "boom", "recorded")
    TestRunner:assertEqual(XrayAuto.lastFailure("/books/b.epub"), nil, "other file unaffected")
    XrayAuto.recordSuccess("/books/a.epub")
    TestRunner:assertEqual(XrayAuto.lastFailure("/books/a.epub"), nil, "success clears failure")
end)

TestRunner:test("on_state_change: every transition a window shows calls the slot", function()
    local calls = 0
    XrayAuto.on_state_change = function() calls = calls + 1 end
    local function expect(label, fn)
        local before = calls
        fn()
        TestRunner:assertEqual(calls > before, true, label)
    end
    expect("beginFlight", function() XrayAuto.beginFlight("/books/a.epub") end)
    expect("endFlight", function() XrayAuto.endFlight() end)
    expect("beginLadderBuild", function()
        XrayAuto.beginLadderBuild("/books/a.epub", { 0.2, 0.4 }, nil, { intro = true })
    end)
    expect("completeIntro", function() XrayAuto.completeIntro() end)
    expect("advanceLadderBuild", function() XrayAuto.advanceLadderBuild() end)
    expect("setAwaitingNetwork", function() XrayAuto.setAwaitingNetwork(true) end)
    expect("requestLadderCancel", function() XrayAuto.requestLadderCancel() end)
    expect("recordLadderStop", function()
        XrayAuto.recordLadderStop("/books/a.epub", { step = 2, total = 3, kind = "network" })
    end)
    expect("endLadderBuild", function() XrayAuto.endLadderBuild() end)
    expect("recordFailure", function() XrayAuto.recordFailure("/books/a.epub", "boom") end)
    expect("recordSuccess", function() XrayAuto.recordSuccess("/books/a.epub") end)
    expect("clearFailure", function() XrayAuto.clearFailure() end)
    XrayAuto.beginFlight("/books/a.epub")
    expect("cancelInFlight", function() XrayAuto.cancelInFlight() end)
    XrayAuto.beginFlight("/books/a.epub")
    XrayAuto.registerCancel(function() end)
    expect("cancelForSleep", function() XrayAuto.cancelForSleep() end)
    XrayAuto.consumeOutcomeFlags()
    -- A throwing slot never breaks the transition it rides
    XrayAuto.on_state_change = function() error("boom") end
    XrayAuto.beginFlight("/books/a.epub")
    TestRunner:assertEqual(XrayAuto.isInFlight(), true, "transition applied despite the slot")
    XrayAuto.endFlight()
    XrayAuto.on_state_change = nil
    -- Leave no chain stop behind for the file (a restart clears it)
    XrayAuto.beginLadderBuild("/books/a.epub", { 0.5 })
    XrayAuto.endLadderBuild()
end)

TestRunner:test("stateStamp: changes with what the windows show, not with a step's flight", function()
    XrayAuto.clearFailure()
    local idle = XrayAuto.stateStamp()
    XrayAuto.beginFlight("/books/a.epub")
    TestRunner:assertEqual(XrayAuto.stateStamp() ~= idle, true, "an update in flight shows")
    XrayAuto.endFlight()
    TestRunner:assertEqual(XrayAuto.stateStamp(), idle, "and its end shows")
    XrayAuto.beginLadderBuild("/books/a.epub", { 0.2, 0.4, 0.6 })
    local step1 = XrayAuto.stateStamp()
    TestRunner:assertEqual(step1 ~= idle, true, "a build shows")
    XrayAuto.beginFlight("/books/a.epub")
    TestRunner:assertEqual(XrayAuto.stateStamp(), step1, "a step's flight does not (the build row stands in)")
    XrayAuto.endFlight()
    XrayAuto.advanceLadderBuild()
    local step2 = XrayAuto.stateStamp()
    TestRunner:assertEqual(step2 ~= step1, true, "the next step shows")
    XrayAuto.setAwaitingNetwork(true)
    TestRunner:assertEqual(XrayAuto.stateStamp() ~= step2, true, "parking for Wi-Fi shows")
    XrayAuto.setAwaitingNetwork(false)
    TestRunner:assertEqual(XrayAuto.stateStamp(), step2, "and so does the release")
    XrayAuto.endLadderBuild()
    TestRunner:assertEqual(XrayAuto.stateStamp(), idle, "the build's end shows")
    XrayAuto.recordFailure("/books/a.epub", "boom")
    TestRunner:assertEqual(XrayAuto.stateStamp() ~= idle, true, "a failure shows")
    XrayAuto.clearFailure()
end)

print("")
print("  [eligibilityFromEntry]")

local function isJSON(s) return s:sub(1, 1) == "{" end

TestRunner:test("eligible incremental JSON entry", function()
    local ok, p = XrayAuto.eligibilityFromEntry(
        { result = "{}", progress_decimal = 0.4 }, isJSON)
    TestRunner:assertEqual(ok, true, "eligible")
    TestRunner:assertEqual(p, 0.4, "cached progress returned")
end)

TestRunner:test("ineligible entries: missing, complete-track, ai_knowledge, legacy, done", function()
    TestRunner:assertEqual(XrayAuto.eligibilityFromEntry(nil, isJSON), false, "missing entry")
    TestRunner:assertEqual(XrayAuto.eligibilityFromEntry(
        { result = "{}", progress_decimal = 0.4, full_document = true }, isJSON), false, "complete track")
    TestRunner:assertEqual(XrayAuto.eligibilityFromEntry(
        { result = "{}", progress_decimal = 0.4, source_mode = "ai_knowledge" }, isJSON), false, "ai_knowledge")
    TestRunner:assertEqual(XrayAuto.eligibilityFromEntry(
        { result = "# markdown", progress_decimal = 0.4 }, isJSON), false, "legacy markdown")
    TestRunner:assertEqual(XrayAuto.eligibilityFromEntry(
        { result = "{}", progress_decimal = 1.0 }, isJSON), false, "already at 100%")
end)

print("")
print("  [checkpoint ring]")

local ActionCache = require("koassistant.artifacts.action_cache")
local DOC_PATH = TMP_ROOT .. "/book.epub"

TestRunner:test("trimCheckpoints evicts the least coverage, not the oldest", function()
    -- Newest first. The tail-truncating version dropped 0.95. The first is the
    -- one that was replaced just now: it stays whatever it covers (B1010).
    local list = {
        { progress_decimal = 0.10 }, { progress_decimal = 0.20 },
        { progress_decimal = 0.30 }, { progress_decimal = 0.40 },
        { progress_decimal = 0.50 }, { progress_decimal = 0.60 },
        { progress_decimal = 0.95 }, { progress_decimal = 0.05 },
    }
    ActionCache.trimCheckpoints(list, 5)
    TestRunner:assertEqual(#list, 5, "trimmed to limit")
    TestRunner:assertEqual(list[1].progress_decimal, 0.10, "the version just replaced stays")
    TestRunner:assertEqual(list[2].progress_decimal, 0.40, "0.20 and 0.30 evicted as the thinnest of the others")
    TestRunner:assertEqual(list[#list].progress_decimal, 0.95, "the near-complete version survives")

    -- Order among survivors is untouched (display + restore indexes rely on it)
    local prev = 0
    for i = 2, #list do
        TestRunner:assertEqual(list[i].progress_decimal > list[i - 1].progress_decimal, true,
            "survivors keep their original relative order")
        prev = i
    end
    TestRunner:assertEqual(prev, #list, "walked every survivor")

    -- A whole-document build counts as complete even without a 1.0 stamp
    local full = {
        { progress_decimal = 0.90 }, { progress_decimal = 0.90 },
        { progress_decimal = 0.90 }, { progress_decimal = 0.90 },
        { progress_decimal = 0.90 }, { progress_decimal = 0.40, full_document = true },
    }
    ActionCache.trimCheckpoints(full, 5)
    TestRunner:assertEqual(full[#full].full_document, true, "full_document outranks a higher stamp")

    -- Equal coverage falls back to age: the oldest goes
    local tied = {}
    for i = 1, 7 do tied[i] = { progress_decimal = 0.5, tag = i } end
    ActionCache.trimCheckpoints(tied, 5)
    TestRunner:assertEqual(tied[1].tag, 1, "newest of the tied kept")
    TestRunner:assertEqual(tied[#tied].tag, 5, "the two oldest tied entries evicted")

    -- Under the limit nothing moves
    local small = { { progress_decimal = 0.1 }, { progress_decimal = 0.9 } }
    ActionCache.trimCheckpoints(small, 5)
    TestRunner:assertEqual(#small, 2, "no eviction below the limit")
    TestRunner:assertEqual(small[1].progress_decimal, 0.1, "order untouched below the limit")

    -- Real push/get round-trip: ring order, cap, and tricky-result serialization
    for i = 1, 7 do
        local ok = ActionCache.pushXrayCheckpoint(DOC_PATH, {
            result = '{"n": ' .. i .. ', "s": "with \\"quotes\\" and ]] closer"}',
            progress_decimal = i / 10,
            progress_page = i * 10,
            timestamp = 1700000000 + i,
        })
        TestRunner:assertEqual(ok, true, "push " .. i .. " succeeds")
    end
    local ring = ActionCache.getXrayCheckpoints(DOC_PATH)
    TestRunner:assertEqual(#ring, ActionCache.XRAY_CHECKPOINT_LIMIT, "ring capped")
    TestRunner:assertEqual(ring[1].progress_decimal, 0.7, "newest first")
    TestRunner:assertEqual(ring[#ring].progress_decimal, 0.3, "oldest surviving = push 3")
    TestRunner:assertEqual(ring[1].result, '{"n": 7, "s": "with \\"quotes\\" and ]] closer"}',
        "result round-trips losslessly")
    TestRunner:assertEqual(ring[1].progress_page, 70, "progress_page kept")
    TestRunner:assertEqual(ring[1].timestamp, 1700000007, "original timestamp kept")
    assert(type(ring[1].archived_at) == "number", "archived_at stamped")

    ActionCache.clearXrayCheckpoints(DOC_PATH)
    TestRunner:assertEqual(#ActionCache.getXrayCheckpoints(DOC_PATH), 0, "clear removes the ring")
end)

-- B1010: a reader who had read the book through and started over had a list of
-- whole X-Rays, and the small one that a question had promised to archive was
-- dropped in the moment it was.
TestRunner:test("the version that was just replaced is always in the list", function()
    local function names()
        local out = {}
        for _idx, cp in ipairs(ActionCache.getXrayCheckpoints(DOC_PATH)) do out[#out + 1] = cp.result:match('"(%w+)"}') end
        return table.concat(out, " ")
    end
    local function push(name, coverage, limit)
        ActionCache.pushXrayCheckpoint(DOC_PATH, { result = '{"v": "' .. name .. '"}',
            progress_decimal = coverage, timestamp = 1700000000 }, limit)
    end
    ActionCache.clearXrayCheckpoints(DOC_PATH)
    for i = 1, 3 do push("whole" .. i, 1, 3) end
    TestRunner:assertEqual(names(), "whole3 whole2 whole1", "a full list of whole ones")
    push("small1", 0.1, 3)
    TestRunner:assertEqual(names(), "small1 whole3 whole2", "the small one is there; the oldest of equals went for it")
    -- a run of small ones takes turns in that one place
    push("small2", 0.2, 3)
    push("small3", 0.3, 3)
    TestRunner:assertEqual(names(), "small3 whole3 whole2", "the whole ones stay")
    push("whole4", 1, 3)
    TestRunner:assertEqual(names(), "whole4 whole3 whole2", "and a small one is the first to go again")
    push("small4", 0.4, 1)
    TestRunner:assertEqual(names(), "small4", "one version kept: the one replaced last")
    ActionCache.clearXrayCheckpoints(DOC_PATH)
end)

TestRunner:test("staysArchived says what a run of several steps leaves in the list", function()
    local cases = 0
    for limit = 1, 4 do
        for steps = 1, 5 do
            for longer = 0, 4 do
                for _idx, shorter in ipairs({ 0, 3 }) do
                    ActionCache.clearXrayCheckpoints(DOC_PATH)
                    for _i = 1, shorter do
                        ActionCache.pushXrayCheckpoint(DOC_PATH, { result = "{}", progress_decimal = 0.2 }, limit)
                    end
                    for _i = 1, longer do
                        ActionCache.pushXrayCheckpoint(DOC_PATH, { result = "{}", progress_decimal = 0.9 }, limit)
                    end
                    local live = { result = '{"v": "before"}', progress_decimal = 0.5, timestamp = 1 }
                    local said = ActionCache.staysArchived(DOC_PATH, live, limit, steps)
                    -- the run itself: each step archives what the step before wrote
                    ActionCache.pushXrayCheckpoint(DOC_PATH, live, limit)
                    for step = 2, steps do
                        ActionCache.pushXrayCheckpoint(DOC_PATH, { result = '{"v": "step' .. step .. '"}', progress_decimal = 0.5 }, limit)
                    end
                    local there = false
                    for _i, cp in ipairs(ActionCache.getXrayCheckpoints(DOC_PATH)) do
                        if cp.result == live.result then there = true end
                    end
                    TestRunner:assertEqual(said, there, string.format("%d kept, %d steps, %d longer and %d shorter in the list",
                        limit, steps, longer, shorter))
                    cases = cases + 1
                end
            end
        end
    end
    TestRunner:assertEqual(cases, 200, "every case was run")
    ActionCache.clearXrayCheckpoints(DOC_PATH)
    TestRunner:assertEqual(ActionCache.staysArchived(DOC_PATH, { result = "{}", progress_decimal = 0.5 }, 0, 1), false,
        "with archiving off nothing stays")

    -- An X-Ray that is one of the checkpoints is in their list, and no run touches it
    local saved = ActionCache.isXrayLadderRung
    ActionCache.isXrayLadderRung = function() return true end
    local ok, said = pcall(ActionCache.staysArchived, DOC_PATH, { result = "{}", progress_decimal = 0.5 }, 1, 9)
    ActionCache.isXrayLadderRung = saved
    TestRunner:assertEqual(ok and said, true, "a checkpoint stays however long the run")
end)

TestRunner:test("checkpoint metadata round-trips (incl. explicit false)", function()
    ActionCache.clearXrayCheckpoints(DOC_PATH)
    ActionCache.pushXrayCheckpoint(DOC_PATH, {
        result = '{"v": 1}',
        progress_decimal = 0.4,
        progress_page = 40,
        timestamp = 1700000001,
        used_highlights = true,
        used_annotations = false,
        used_book_text = false,
        model = "test-model",
        source_mode = "extract",
        flow_visible_pages = 123,
    })
    local ring = ActionCache.getXrayCheckpoints(DOC_PATH)
    TestRunner:assertEqual(ring[1].used_highlights, true, "used_highlights kept")
    TestRunner:assertEqual(ring[1].used_annotations, false, "explicit false kept")
    TestRunner:assertEqual(ring[1].used_book_text, false, "used_book_text false kept")
    TestRunner:assertEqual(ring[1].model, "test-model", "model kept")
    TestRunner:assertEqual(ring[1].source_mode, "extract", "source_mode kept")
    TestRunner:assertEqual(ring[1].flow_visible_pages, 123, "flow_visible_pages kept")
    ActionCache.clearXrayCheckpoints(DOC_PATH)
end)

TestRunner:test("checkpointLimitFromFeatures parity + clamps; push honors limit", function()
    TestRunner:assertEqual(ActionCache.checkpointLimitFromFeatures(nil), 5, "nil features -> schema default 5")
    TestRunner:assertEqual(ActionCache.checkpointLimitFromFeatures({}),
        ActionCache.XRAY_CHECKPOINT_LIMIT, "fallback equals module constant")
    TestRunner:assertEqual(ActionCache.checkpointLimitFromFeatures({ xray_versions_kept = 2 }), 2, "custom value")
    TestRunner:assertEqual(ActionCache.checkpointLimitFromFeatures({ xray_versions_kept = 0 }), 0, "zero allowed")
    TestRunner:assertEqual(ActionCache.checkpointLimitFromFeatures({ xray_versions_kept = -3 }), 0, "negative clamps to 0")
    TestRunner:assertEqual(ActionCache.checkpointLimitFromFeatures({ xray_versions_kept = 99 }), 20, "upper clamp")

    ActionCache.clearXrayCheckpoints(DOC_PATH)
    for i = 1, 4 do
        ActionCache.pushXrayCheckpoint(DOC_PATH, {
            result = '{"n": ' .. i .. '}', progress_decimal = i / 10, timestamp = 1700000000 + i,
        }, 2)
    end
    TestRunner:assertEqual(#ActionCache.getXrayCheckpoints(DOC_PATH), 2, "ring capped at custom limit")
    TestRunner:assertEqual(ActionCache.pushXrayCheckpoint(DOC_PATH, {
        result = '{"n": 5}', progress_decimal = 0.5, timestamp = 1700000005,
    }, 0), false, "limit 0 = no archiving")
    TestRunner:assertEqual(#ActionCache.getXrayCheckpoints(DOC_PATH), 2, "ring untouched at limit 0")
    ActionCache.clearXrayCheckpoints(DOC_PATH)
end)

TestRunner:test("getXrayCheckpointCount: header fast-path + pre-header fallback", function()
    ActionCache.clearXrayCheckpoints(DOC_PATH)
    for i = 1, 3 do
        ActionCache.pushXrayCheckpoint(DOC_PATH, {
            result = '{"n": ' .. i .. '}', progress_decimal = i / 10, timestamp = 1700000000 + i,
        })
    end
    TestRunner:assertEqual(ActionCache.getXrayCheckpointCount(DOC_PATH), 3, "header count")
    -- Simulate a v1 (pre-header) ring file: strip the first line
    local path = ActionCache.getXrayCheckpointsPath(DOC_PATH)
    local f = io.open(path, "r")
    local content = f:read("*a")
    f:close()
    content = content:gsub("^%-%- count: %d+\n", "")
    f = io.open(path, "w")
    f:write(content)
    f:close()
    TestRunner:assertEqual(ActionCache.getXrayCheckpointCount(DOC_PATH), 3, "pre-header fallback parses")
    ActionCache.clearXrayCheckpoints(DOC_PATH)
    TestRunner:assertEqual(ActionCache.getXrayCheckpointCount(DOC_PATH), 0, "cleared -> 0")
end)

TestRunner:test("nearestCheckpointIndex: at-or-below, tolerance, ties, complete excluded", function()
    local ring = {
        { progress_decimal = 0.60 },              -- newest
        { progress_decimal = 0.45 },
        { progress_decimal = 0.30 },
        { progress_decimal = 1.0, full_document = true },
        { progress_decimal = 0.10 },              -- oldest
    }
    TestRunner:assertEqual(ActionCache.nearestCheckpointIndex(ring, 0.50), 2, "0.45 nearest below 0.50")
    TestRunner:assertEqual(ActionCache.nearestCheckpointIndex(ring, 0.35), 3, "0.30 nearest below 0.35")
    TestRunner:assertEqual(ActionCache.nearestCheckpointIndex(ring, 0.05), nil, "all ahead -> nil")
    -- Half-percent tolerance: a 0.598 reader matches the 0.60 version
    TestRunner:assertEqual(ActionCache.nearestCheckpointIndex(ring, 0.598), 1, "tolerance catches near-equal")
    -- Complete versions never qualify (whole-book spoilers), even past everything else
    TestRunner:assertEqual(ActionCache.nearestCheckpointIndex(
        { { progress_decimal = 1.0, full_document = true } }, 0.99), nil, "complete excluded")
    -- Tie: two entries at the same progress -> newest (lowest index)
    TestRunner:assertEqual(ActionCache.nearestCheckpointIndex(
        { { progress_decimal = 0.30 }, { progress_decimal = 0.30 } }, 0.40), 1, "tie -> newest")
end)

TestRunner:test("removeXrayCheckpoint removes by index; bad index refused", function()
    ActionCache.clearXrayCheckpoints(DOC_PATH)
    for i = 1, 3 do
        ActionCache.pushXrayCheckpoint(DOC_PATH, {
            result = '{"n": ' .. i .. '}', progress_decimal = i / 10, timestamp = 1700000000 + i,
        })
    end
    -- ring is newest-first: [3, 2, 1]; remove the middle (n=2)
    TestRunner:assertEqual(ActionCache.removeXrayCheckpoint(DOC_PATH, 2), true, "remove succeeds")
    local ring = ActionCache.getXrayCheckpoints(DOC_PATH)
    TestRunner:assertEqual(#ring, 2, "one removed")
    TestRunner:assertEqual(ring[1].progress_decimal, 0.3, "head intact")
    TestRunner:assertEqual(ring[2].progress_decimal, 0.1, "tail intact")
    TestRunner:assertEqual(ActionCache.removeXrayCheckpoint(DOC_PATH, 9), false, "bad index refused")
    ActionCache.removeXrayCheckpoint(DOC_PATH, 1)
    ActionCache.removeXrayCheckpoint(DOC_PATH, 1)
    TestRunner:assertEqual(#ActionCache.getXrayCheckpoints(DOC_PATH), 0, "ring empty after removing all")
end)

TestRunner:test("restoreXrayCheckpoint swaps live and archived versions (move semantics)", function()
    ActionCache.clearXrayCheckpoints(DOC_PATH)
    -- Live cache = B (current, both keys); archived = A (older, own metadata)
    local b_meta = { model = "model-B", used_book_text = true, used_highlights = true, progress_page = 50 }
    ActionCache.setXrayCache(DOC_PATH, '{"live": "B"}', 0.5, b_meta)
    ActionCache.set(DOC_PATH, "xray", '{"live": "B"}', 0.5, b_meta)
    ActionCache.pushXrayCheckpoint(DOC_PATH, {
        result = '{"old": "A"}', progress_decimal = 0.3, progress_page = 30,
        timestamp = 1700000100, used_book_text = false, used_highlights = false, model = "model-A",
    })

    local ok = ActionCache.restoreXrayCheckpoint(DOC_PATH, 1)
    TestRunner:assertEqual(ok, true, "restore succeeds")

    local live = ActionCache.getXrayCache(DOC_PATH)
    TestRunner:assertEqual(live.result, '{"old": "A"}', "A is live")
    TestRunner:assertEqual(live.progress_decimal, 0.3, "progress restored")
    TestRunner:assertEqual(live.timestamp, 1700000100, "original generation time preserved")
    TestRunner:assertEqual(live.used_book_text, false, "archived flag wins over outgoing entry's")
    TestRunner:assertEqual(live.model, "model-A", "archived model wins")
    local per_action = ActionCache.get(DOC_PATH, "xray")
    TestRunner:assertEqual(per_action and per_action.result, '{"old": "A"}', "per-action key updated too")

    local ring = ActionCache.getXrayCheckpoints(DOC_PATH)
    TestRunner:assertEqual(#ring, 1, "ring did not grow")
    TestRunner:assertEqual(ring[1].result, '{"live": "B"}', "outgoing live took the slot")
    TestRunner:assertEqual(ring[1].progress_decimal, 0.5, "with its progress")
end)

TestRunner:test("restore: pre-metadata checkpoint inherits the outgoing entry's flags", function()
    ActionCache.clearXrayCheckpoints(DOC_PATH)
    ActionCache.setXrayCache(DOC_PATH, '{"live": "C"}', 0.6,
        { model = "model-C", used_book_text = true, used_highlights = true })
    -- Pre-metadata checkpoint: only the v1 archive fields
    ActionCache.pushXrayCheckpoint(DOC_PATH, {
        result = '{"old": "legacy"}', progress_decimal = 0.2, timestamp = 1700000200,
    })
    local ok = ActionCache.restoreXrayCheckpoint(DOC_PATH, 1)
    TestRunner:assertEqual(ok, true, "restore succeeds")
    local live = ActionCache.getXrayCache(DOC_PATH)
    TestRunner:assertEqual(live.used_book_text, true, "falls back to outgoing flags (sticky-true superset)")
    TestRunner:assertEqual(live.used_highlights, true, "fallback used_highlights")
    TestRunner:assertEqual(live.model, "model-C", "fallback model")
end)

-- B1005: the question before an install says "Your current version stays in the
-- version list", and the setting's help that versions already archived stay.
-- "X-Ray Versions to Keep" says how many an update or a redo leaves behind; an
-- install the reader makes by hand never costs a version.
do
    -- A book whose list holds versions of these reaches (newest first), whose
    -- X-Ray reaches `live` and is no checkpoint; `rungs` = its checkpoints
    local function versions(ring, live, rungs)
        ActionCache.clearXrayLadder(DOC_PATH)
        ActionCache.clearXrayCheckpoints(DOC_PATH)
        for i = #ring, 1, -1 do
            ActionCache.pushXrayCheckpoint(DOC_PATH, { result = '{"v": "' .. ring[i] .. '"}',
                progress_decimal = ring[i], timestamp = 1700000000 + i }, 20)
        end
        for i, at in ipairs(rungs or {}) do
            ActionCache.pushXrayLadderRung(DOC_PATH, { result = '{"rung": "' .. at .. '"}',
                progress_decimal = at, timestamp = 1700001000 + i, model = "m" })
        end
        ActionCache.clearXrayCache(DOC_PATH)
        ActionCache.clear(DOC_PATH, "xray")
        if live then
            ActionCache.setXrayCache(DOC_PATH, '{"live": "' .. live .. '"}', live, { model = "m" })
            ActionCache.set(DOC_PATH, "xray", '{"live": "' .. live .. '"}', live, { model = "m" })
        end
    end
    local function list()
        local out = {}
        for _idx, cp in ipairs(ActionCache.getXrayCheckpoints(DOC_PATH)) do
            out[#out + 1] = cp.result:match('^{"(%a+)') .. " " .. cp.progress_decimal
        end
        return table.concat(out, ", ")
    end
    local function installed() return ActionCache.getXrayCache(DOC_PATH).result end

    TestRunner:test("installing an earlier version never costs one, whatever the number to keep (B1005)", function()
        -- (the number is not asked: nothing hands it over)
        versions({ 0.6, 0.3, 0.9 }, 0.5)
        TestRunner:assertEqual(ActionCache.restoreXrayCheckpoint(DOC_PATH, 2), true, "the install")
        TestRunner:assertEqual(installed(), '{"v": "0.3"}', "the one asked for is installed")
        TestRunner:assertEqual(list(), "live 0.5, v 0.6, v 0.9",
            "the current one takes its place and the others stay")
        -- the current one covers the least of a full list
        versions({ 0.6, 0.7, 0.8, 0.9, 1 }, 0.1)
        ActionCache.restoreXrayCheckpoint(DOC_PATH, 5)
        TestRunner:assertEqual(list(), "live 0.1, v 0.6, v 0.7, v 0.8, v 0.9", "a full list")
        -- the archived versions of an X-Ray that was deleted
        versions({ 0.6, 0.3 })
        ActionCache.restoreXrayCheckpoint(DOC_PATH, 1)
        TestRunner:assertEqual(list(), "v 0.3", "with no X-Ray installed the others stay")
    end)

    TestRunner:test("installing a checkpoint by hand keeps the version it replaces, whatever the number to keep (B1005)", function()
        for _idx, kept in ipairs({ 0, 1, 5 }) do
            versions({ 0.6, 0.7, 0.8, 0.9, 1 }, 0.1, { 0.2, 0.4 })
            ActionCache.promoteXrayLadderRung(DOC_PATH, ActionCache.getXrayLadder(DOC_PATH)[2], kept, { manual = true })
            TestRunner:assertEqual(installed(), '{"rung": "0.4"}', "the checkpoint is installed")
            TestRunner:assertEqual(list(), "live 0.1, v 0.6, v 0.7, v 0.8, v 0.9, v 1", "Versions to Keep " .. kept)
            -- the one that goes out now is a checkpoint, and has its own list
            ActionCache.promoteXrayLadderRung(DOC_PATH, ActionCache.getXrayLadder(DOC_PATH)[1], kept, { manual = true })
            TestRunner:assertEqual(list(), "live 0.1, v 0.6, v 0.7, v 0.8, v 0.9, v 1", "a checkpoint is not doubled")
        end
    end)

    TestRunner:test("a checkpoint that installs by itself follows the number to keep", function()
        versions({ 0.6, 0.3 }, 0.1, { 0.2 })
        ActionCache.promoteXrayLadderRung(DOC_PATH, ActionCache.getXrayLadder(DOC_PATH)[1], 0)
        TestRunner:assertEqual(list(), "v 0.6, v 0.3", "0: nothing new is archived, what is there stays")
        versions({ 0.6, 0.3 }, 0.1, { 0.2 })
        ActionCache.promoteXrayLadderRung(DOC_PATH, ActionCache.getXrayLadder(DOC_PATH)[1], 2)
        TestRunner:assertEqual(list(), "live 0.1, v 0.6", "2: the one it replaces, and of the others the one that covers the most")
        versions({ 0.6, 0.3 }, 0.1, { 0.2 })
        ActionCache.promoteXrayLadderRung(DOC_PATH, ActionCache.getXrayLadder(DOC_PATH)[1], 5)
        TestRunner:assertEqual(list(), "live 0.1, v 0.6, v 0.3", "5: room for all three")
        ActionCache.clearXrayLadder(DOC_PATH)
        ActionCache.clearXrayCheckpoints(DOC_PATH)
        ActionCache.clearXrayCache(DOC_PATH)
        ActionCache.clear(DOC_PATH, "xray")
    end)
end

print("")
print("  [version ladder]")

TestRunner:test("planLadderRungs: spacing multiples above base, final 1.0, float-clean", function()
    local from_zero = XrayAuto.planLadderRungs(0)
    TestRunner:assertEqual(#from_zero, 10, "from nothing: 10 rungs")
    TestRunner:assertEqual(from_zero[1], 0.1, "first rung 10%")
    TestRunner:assertEqual(from_zero[3], 0.3, "no float drift (0.3 exact)")
    TestRunner:assertEqual(from_zero[10], 1.0, "final rung 100%")

    -- First rung must be at least HALF a step ahead of the base: a 48% X-Ray
    -- must NOT get a 50% rung (near-duplicate for a full call's price)
    local near = XrayAuto.planLadderRungs(0.48)
    TestRunner:assertEqual(near[1], 0.6, "48% base skips the 50% near-duplicate")
    TestRunner:assertEqual(#near, 5, "48% base: 5 rungs (60..90 + 100)")
    TestRunner:assertEqual(XrayAuto.planLadderRungs(0.45)[1], 0.5, "exactly half a step qualifies")

    local mid = XrayAuto.planLadderRungs(0.37)
    TestRunner:assertEqual(#mid, 6, "base 37%: 6 rungs (50..90 + 100 — 40% is under half a step)")
    TestRunner:assertEqual(mid[1], 0.5, "first rung at least half a step above base")
    TestRunner:assertEqual(mid[6], 1.0, "ends at 100%")

    -- Base ON a rung boundary starts at the NEXT one
    TestRunner:assertEqual(XrayAuto.planLadderRungs(0.4)[1], 0.5, "boundary base skips its own rung")
    -- Near-boundary float (0.4 stored as 0.39999...) treated as the boundary
    TestRunner:assertEqual(XrayAuto.planLadderRungs(0.399)[1], 0.5, "tolerance absorbs float drift")

    local tail = XrayAuto.planLadderRungs(0.95)
    TestRunner:assertEqual(#tail, 1, "near the end: just the final rung")
    TestRunner:assertEqual(tail[1], 1.0, "which is 100%")
    TestRunner:assertEqual(#XrayAuto.planLadderRungs(1.0), 0, "complete base: nothing to build")
    TestRunner:assertEqual(#XrayAuto.planLadderRungs(0.995), 0,
        "within 1% of the end: update path can't engage, nothing to build")
end)

TestRunner:test("ladderSpacingFor: 10% baseline, min-pages floor, tiny-book clamp", function()
    TestRunner:assertEqual(XrayAuto.ladderSpacingFor(nil), 0.1, "no page count: baseline")
    TestRunner:assertEqual(XrayAuto.ladderSpacingFor(0), 0.1, "zero pages: baseline")
    TestRunner:assertEqual(XrayAuto.ladderSpacingFor(600), 0.1, "long book: baseline 10%")
    TestRunner:assertEqual(XrayAuto.ladderSpacingFor(450), 0.1, "450 pages: floor lands exactly on baseline")
    TestRunner:assertEqual(XrayAuto.ladderSpacingFor(300), 0.15, "300 pages: 45-page floor -> 15%")
    TestRunner:assertEqual(XrayAuto.ladderSpacingFor(200), 0.23, "200 pages: 45-page floor -> 23%")
    TestRunner:assertEqual(XrayAuto.ladderSpacingFor(100), 0.45, "novella: 45%")
    TestRunner:assertEqual(XrayAuto.ladderSpacingFor(40), 0.5, "tiny book clamps at 50%")
    TestRunner:assertEqual(XrayAuto.ladderSpacingFor(220), 0.2,
        "whole-percent rounding (45/220 -> 20.45 -> 20%)")
    local novella = XrayAuto.planLadderRungs(0, XrayAuto.ladderSpacingFor(100))
    TestRunner:assertEqual(#novella, 2, "novella ladder normalizes 45% -> 50/100 (no 90+100 sliver)")
    TestRunner:assertEqual(novella[1], 0.5, "even grid: first rung at 50%")
end)

TestRunner:test("normalizedSpacing + even grids (device 2026-08-05: 12%/24% grids ended 96+100)", function()
    TestRunner:assertEqual(XrayAuto.normalizedSpacing(0.12, nil), 0.125, "12% -> 12.5% (8 even steps)")
    TestRunner:assertEqual(XrayAuto.normalizedSpacing(0.24, nil), 0.25, "24% -> 25% (4 even steps)")
    TestRunner:assertEqual(XrayAuto.normalizedSpacing(0.1, nil), 0.1, "even divisors unchanged")
    TestRunner:assertEqual(XrayAuto.normalizedSpacing(0.12, 0.6), 0.12, "target builds normalize over the goal span")
    local twelve = XrayAuto.planLadderRungs(0, 0.12)
    TestRunner:assertEqual(#twelve, 8, "12% grid: 8 rungs, one fewer than the sliver plan")
    TestRunner:assertEqual(twelve[7], 0.875, "last regular rung a full step below the end")
    TestRunner:assertEqual(twelve[8], 1.0, "lands exactly on 100%")
    local tf = XrayAuto.planLadderRungs(0, 0.24)
    TestRunner:assertEqual(#tf, 4, "24% -> 4 even steps")
    TestRunner:assertEqual(tf[1], 0.25, "25")
    TestRunner:assertEqual(tf[2], 0.5, "50")
    TestRunner:assertEqual(tf[3], 0.75, "75")
    TestRunner:assertEqual(tf[4], 1.0, "100")
    -- Extends keep the grid anchored at 0 with the same normalized step
    local ext = XrayAuto.planLadderRungs(0.5, 0.24)
    TestRunner:assertEqual(#ext, 2, "base 50% continues the 25% grid")
    TestRunner:assertEqual(ext[1], 0.75, "next grid point above the base")
    TestRunner:assertEqual(ext[2], 1.0, "ends at 100%")
    -- Seed rule follows the NORMALIZED step: reader between nominal (45%) and
    -- normalized (50%) first rung still gets a seed (D1: promotable point)
    TestRunner:assertEqual(XrayAuto.seedForBuild(0, 0.47, nil, 0.45), 0.47,
        "seed granted below the normalized first rung")
    TestRunner:assertEqual(XrayAuto.seedForBuild(0, 0.52, nil, 0.45), nil,
        "at/past the normalized first rung: the grid point serves")
end)

TestRunner:test("planLadderRungs: target_end bounds the build", function()
    local rungs = XrayAuto.planLadderRungs(0, 0.1, 0.6)
    TestRunner:assertEqual(#rungs, 6, "0->60% at 10%: 6 rungs")
    TestRunner:assertEqual(rungs[#rungs], 0.6, "final rung = the target, not 1.0")
    local mid = XrayAuto.planLadderRungs(0.3, 0.1, 0.6)
    TestRunner:assertEqual(#mid, 3, "30->60% at 10%: 3 rungs")
    TestRunner:assertEqual(mid[1], 0.4, "first rung past the base")
    TestRunner:assertEqual(#XrayAuto.planLadderRungs(0.59, 0.1, 0.6), 0,
        "base within 1% of target: nothing to build")
    TestRunner:assertEqual(XrayAuto.planLadderRungs(0, 0.1, nil)[10], 1.0,
        "nil target keeps the 1.0 behavior")
    TestRunner:assertEqual(XrayAuto.planLadderRungs(0, 0.1, 1.5)[10], 1.0,
        "invalid target clamps to 1.0")
end)

TestRunner:test("seedForBuild: from-nothing builds seed the reader's position (round 19)", function()
    TestRunner:assertEqual(XrayAuto.seedForBuild(0, 0.05, nil), 0.05,
        "reader below the first spacing rung gets a seed at the position")
    TestRunner:assertEqual(XrayAuto.seedForBuild(nil, 0.123, 1.0, 0.15), 0.123,
        "nil base is from-nothing; seed rounded to 3 decimals")
    TestRunner:assertEqual(XrayAuto.seedForBuild(0.3, 0.35, nil), nil,
        "an existing base means something is already promotable: no seed")
    TestRunner:assertEqual(XrayAuto.seedForBuild(0, 0.02, nil), nil,
        "below LADDER_SEED_MIN the seed is noise")
    TestRunner:assertEqual(XrayAuto.seedForBuild(0, nil, nil), nil,
        "no position, no seed")
    TestRunner:assertEqual(XrayAuto.seedForBuild(0, 0.595, 0.6, 0.7), nil,
        "position within 1% of the goal: the goal rung IS the seed")
    TestRunner:assertEqual(XrayAuto.seedForBuild(0, 0.995, nil), nil,
        "position at the end of the book: nothing to seed")
end)

TestRunner:test("seedForBuild: the round-22 CEILING (D1) — no seed at or past the first rung", function()
    -- The docstring always specified "below the first spacing rung"; only the
    -- floor was enforced. Without the ceiling, a from-nothing build at 71%
    -- planned a seed AT 71% — ONE request carrying ~710 pages of a 1000-page
    -- book (the device-round-3 field report).
    TestRunner:assertEqual(XrayAuto.seedForBuild(0, 0.71, nil, 0.10), nil,
        "the field case: reader deep in the book gets NO seed")
    TestRunner:assertEqual(XrayAuto.seedForBuild(0, 0.10, nil, 0.10), nil,
        "at the first rung exactly: the rung itself is promotable, no seed")
    TestRunner:assertEqual(XrayAuto.seedForBuild(0, 0.099, nil, 0.10), 0.099,
        "just below the first rung: seed applies")
    TestRunner:assertEqual(XrayAuto.seedForBuild(0, 0.12, nil), nil,
        "nil spacing falls back to LADDER_SPACING for the ceiling")
    TestRunner:assertEqual(XrayAuto.seedForBuild(0, 0.4, nil, 0.5), 0.4,
        "wide novella spacing: below the first rung, seed applies (bounded by spacing)")
end)

TestRunner:test("planBuildRungs: seed first, tail planned FROM the seed", function()
    -- 15% nominal normalizes to a 1/7 grid (0.143 steps). Position at the
    -- half-step floor — the lowest position that still seeds
    local rungs, seed = XrayAuto.planBuildRungs(0, 0.15, nil, 0.075)
    TestRunner:assertEqual(seed, 0.075, "seed reported (at the half-step floor)")
    TestRunner:assertEqual(rungs[1], 0.075, "seed is rung 1")
    TestRunner:assertEqual(rungs[2], 0.286, "first grid point within half a step of the seed is dropped")
    TestRunner:assertEqual(rungs[#rungs], 1.0, "final rung unchanged")
    -- Seed close under a grid boundary: the half-step rule drops the
    -- near-duplicate first grid rung — the tail continues one step later
    local near = XrayAuto.planBuildRungs(0, 0.15, nil, 0.12)
    TestRunner:assertEqual(near[1], 0.12, "seed at the position")
    TestRunner:assertEqual(near[2], 0.286, "near-duplicate grid rung dropped")
    -- Reader past the first rung (round 22, D1): NO seed — the plan is the
    -- plain spaced grid, every step bounded
    local past, no_seed = XrayAuto.planBuildRungs(0, 0.15, nil, 0.4)
    TestRunner:assertEqual(no_seed, nil, "reader past the first grid point: no seed")
    TestRunner:assertEqual(past[1], 0.143, "grid starts at the first normalized rung")
    TestRunner:assertEqual(past[2], 0.286, "spaced steps, nothing swallowed")
    -- Position-coverage build (goal == position): no seed, goal rung covers it
    local pos_cov, pos_seed = XrayAuto.planBuildRungs(0, 0.15, 0.4, 0.4)
    TestRunner:assertEqual(pos_seed, nil, "goal == position: no seed")
    TestRunner:assertEqual(pos_cov[#pos_cov], 0.4, "final rung = the position goal")
end)

TestRunner:test("E7 (item 38): the seed floor is formula-based — max(SEED_MIN, spacing/2)", function()
    -- The field case: 48-page book (spacing clamps to 50%), reader at 4%.
    -- The flat 3% floor seeded a two-page checkpoint next to the intro; the
    -- half-step floor (25% here) drops it — the plan is intro + 50 + 100.
    TestRunner:assertEqual(XrayAuto.seedForBuild(0, 0.04, nil, 0.5), nil,
        "novella at 4%: below half a step, no seed")
    local rungs, seed = XrayAuto.planBuildRungs(0, 0.5, nil, 0.04)
    TestRunner:assertEqual(seed, nil, "plan agrees: no seed")
    TestRunner:assertEqual(rungs[1], 0.5, "grid starts at the midpoint rung")
    TestRunner:assertEqual(rungs[2], 1.0, "then the whole book")
    -- The seed band on 50% spacing is [25%, 50%)
    TestRunner:assertEqual(XrayAuto.seedForBuild(0, 0.24, nil, 0.5), nil,
        "just under half a step: still no seed")
    TestRunner:assertEqual(XrayAuto.seedForBuild(0, 0.26, nil, 0.5), 0.26,
        "past half a step: seed applies")
    -- Normal 10% spacing: half-step (5%) beats the 3% absolute floor
    TestRunner:assertEqual(XrayAuto.seedForBuild(0, 0.04, nil, 0.10), nil,
        "10% spacing at 4%: below the 5% half-step floor")
    TestRunner:assertEqual(XrayAuto.seedForBuild(0, 0.05, nil, 0.10), 0.05,
        "10% spacing at 5%: at the floor, seed applies")
    -- Monster-book 5% spacing: the absolute 3% floor still binds (2.5% half-step)
    TestRunner:assertEqual(XrayAuto.seedForBuild(0, 0.028, nil, 0.05), nil,
        "5% spacing at 2.8%: under LADDER_SEED_MIN")
    TestRunner:assertEqual(XrayAuto.seedForBuild(0, 0.032, nil, 0.05), 0.032,
        "5% spacing at 3.2%: above both floors")
end)

TestRunner:test("tiny-book field case (item 38): seed just under the novella midpoint rung", function()
    -- 48-page book: spacing clamps to 50%; reader at 48%. The half-step rule
    -- (planned FROM the seed) must drop the 50% near-duplicate — the grid is
    -- seed + final ONLY. The session-2 device report read the confirm's
    -- "every 50%" phrasing as a third checkpoint; the copy now names the
    -- actual grid, and this pins the grid itself.
    local spacing = XrayAuto.ladderSpacingFor(48)
    TestRunner:assertEqual(spacing, 0.5, "novella clamp: 50% spacing")
    local rungs, seed = XrayAuto.planBuildRungs(0, spacing, nil, 0.48)
    TestRunner:assertEqual(seed, 0.48, "seed at the reader's position")
    TestRunner:assertEqual(#rungs, 2, "seed + final only, NO 50% near-duplicate")
    TestRunner:assertEqual(rungs[1], 0.48, "first = seed")
    TestRunner:assertEqual(rungs[2], 1.0, "second = whole book")
end)

TestRunner:test("T1 INVARIANT: no planned rung covers more than 1.5 spacings of new text", function()
    -- The property the whole checkpoint system exists to guarantee — each
    -- request's extraction delta is bounded by the spacing (×1.5 worst case:
    -- the half-step rule may skip one near-duplicate boundary). This is the
    -- test that would have caught D1. Scenarios: {pages, base, goal, position}.
    local scenarios = {
        { 1000, nil, nil, 0.71 },   -- the device-round-3 field report
        { 1000, nil, nil, 0.05 },
        { 1000, nil, nil, 0.98 },
        { 1000, 0.3, nil, 0.71 },
        { 1000, nil, 0.5, 0.45 },
        { 300,  nil, nil, 0.5 },
        { 90,   nil, nil, 0.6 },    -- novella: wide spacing
        { 2500, nil, nil, 0.33 },   -- monster book: min-spacing bound
        { 450,  0.48, nil, 0.52 },  -- half-step rule near the base
    }
    for _idx, s in ipairs(scenarios) do
        local pages, base, goal, pos = s[1], s[2], s[3], s[4]
        local spacing = XrayAuto.ladderSpacingFor(pages)
        local rungs = XrayAuto.planBuildRungs(base, spacing, goal, pos)
        local label = string.format("pages=%d base=%s goal=%s pos=%.2f",
            pages, tostring(base), tostring(goal), pos)
        local prev = base or 0
        for i, target in ipairs(rungs) do
            local delta = target - prev
            TestRunner:assertEqual(delta <= spacing * 1.5 + XrayAuto.LADDER_TOLERANCE, true,
                string.format("%s rung %d (%.3f): delta %.3f within 1.5×spacing %.2f",
                    label, i, target, delta, spacing))
            prev = target
        end
        -- The truncated (auto-establishment) prefix obeys the same bound by
        -- construction — assert it stays a prefix
        local trunc = XrayAuto.truncateToOneAhead(rungs, pos)
        for i, target in ipairs(trunc) do
            TestRunner:assertEqual(target, rungs[i], label .. ": truncation is a prefix")
        end
    end
    -- The field case exactly: 8 bounded requests, not 2 unbounded ones
    local spacing = XrayAuto.ladderSpacingFor(1000)
    local rungs = XrayAuto.planBuildRungs(nil, spacing, nil, 0.71)
    local trunc = XrayAuto.truncateToOneAhead(rungs, 0.71)
    TestRunner:assertEqual(#trunc, 8, "establishment at 71%: grid to position + one ahead")
    TestRunner:assertEqual(trunc[1], 0.1, "first checkpoint bounded at the first spacing rung")
    TestRunner:assertEqual(trunc[#trunc], 0.8, "one ahead of the reader")
end)

print("")
print("  [round 22: planAutoWork decision core (T2) + cancel suppression (D3)]")

local function isJSON(s) return s == "{}" end

TestRunner:test("planAutoWork: from-nothing establishment", function()
    local w = XrayAuto.planAutoWork{ entry = nil, ladder = {}, base_progress = nil,
        position = 0.2, goal = nil, is_json = isJSON }
    TestRunner:assertEqual(w.build, true, "builds")
    TestRunner:assertEqual(w.base, nil, "no base")
    TestRunner:assertEqual(w.has_any, false, "nothing built")
    TestRunner:assertEqual(w.plan_intro, true, "intro planned")
end)

TestRunner:test("planAutoWork: intro-only book is still a FIRST SPEND (D1 has_any hole)", function()
    -- The field case: build cancelled after the introduction — a live intro
    -- entry and an intro rung, nothing else. has_any must stay false so the
    -- create guard and the coverage ask still apply.
    local intro_entry = { result = "{}", intro = true, progress_decimal = 0 }
    local w = XrayAuto.planAutoWork{
        entry = intro_entry,
        ladder = { { intro = true, result = "{}", progress_decimal = 0 } },
        base_progress = nil,  -- highestXrayLadderProgress skips intro rungs
        position = 0.71, goal = nil, is_json = isJSON,
    }
    TestRunner:assertEqual(w.build, true, "builds (once past the guards)")
    TestRunner:assertEqual(w.has_any, false, "intro alone is not 'built'")
    TestRunner:assertEqual(w.has_intro, true, "the intro is seen")
    TestRunner:assertEqual(w.plan_intro, false, "no second intro planned")
    TestRunner:assertEqual(w.base, nil, "the intro is never a base")
end)

TestRunner:test("planAutoWork: lineage blocks + live base folding", function()
    local complete = { result = "{}", full_document = true }
    local w = XrayAuto.planAutoWork{ entry = complete, ladder = {}, base_progress = nil,
        position = 0.3, goal = nil, is_json = isJSON }
    TestRunner:assertEqual(w.lineage_blocked, true, "complete-track blocks")
    TestRunner:assertEqual(w.build, nil, "no build")
    -- A rung base beside a different-lineage live entry: rungs win, not blocked
    w = XrayAuto.planAutoWork{ entry = complete,
        ladder = { { result = "{}", progress_decimal = 0.2 } }, base_progress = 0.2,
        position = 0.35, goal = nil, is_json = isJSON }
    TestRunner:assertEqual(w.build, true, "rung lineage continues past a foreign live entry")
    TestRunner:assertEqual(w.base, 0.2, "rung base kept")
    -- Live incremental ahead of the rungs: live wins as base
    w = XrayAuto.planAutoWork{ entry = { result = "{}", progress_decimal = 0.4 },
        ladder = { { result = "{}", progress_decimal = 0.2 } }, base_progress = 0.2,
        position = 0.45, goal = nil, is_json = isJSON }
    TestRunner:assertEqual(w.base, 0.4, "live coverage folds into the base")
end)

TestRunner:test("planAutoWork: idle reasons — ahead, goal reached, no position", function()
    local w = XrayAuto.planAutoWork{ entry = nil,
        ladder = { { result = "{}", progress_decimal = 0.3 } }, base_progress = 0.3,
        position = 0.25, goal = nil, is_json = isJSON }
    TestRunner:assertEqual(w.reason, "ahead", "built rung ahead of the reader: idle")
    w = XrayAuto.planAutoWork{ entry = { result = "{}", progress_decimal = 0.5 },
        ladder = {}, base_progress = nil,
        position = 0.45, goal = nil, is_json = isJSON }
    TestRunner:assertEqual(w.reason, "ahead", "live coverage ahead: idle")
    -- Build lag: a just-installed rung stays "ahead" until the reader is
    -- BUILD_LAG past it (time to edit before the next build bases on live)
    w = XrayAuto.planAutoWork{ entry = { result = "{}", progress_decimal = 0.3 },
        ladder = { { result = "{}", progress_decimal = 0.3 } }, base_progress = 0.3,
        position = 0.302, goal = nil, is_json = isJSON }
    TestRunner:assertEqual(w.reason, "ahead", "within the build lag past the newest rung: idle")
    w = XrayAuto.planAutoWork{ entry = { result = "{}", progress_decimal = 0.3 },
        ladder = { { result = "{}", progress_decimal = 0.3 } }, base_progress = 0.3,
        position = 0.304, goal = nil, is_json = isJSON }
    TestRunner:assertEqual(w.build, true, "past the build lag: build the next rung")
    w = XrayAuto.planAutoWork{ entry = nil,
        ladder = { { result = "{}", progress_decimal = 0.5 } }, base_progress = 0.5,
        position = 0.55, goal = 0.5, is_json = isJSON }
    TestRunner:assertEqual(w.reason, "goal_reached", "goal-bounded scheduler idles at the goal")
    w = XrayAuto.planAutoWork{ entry = nil, ladder = {}, base_progress = nil,
        position = nil, goal = nil, is_json = isJSON }
    TestRunner:assertEqual(w.reason, "no_position", "no position: nothing to plan")
    -- Invalid goals are ignored, not treated as tiny targets
    w = XrayAuto.planAutoWork{ entry = nil, ladder = {}, base_progress = nil,
        position = 0.2, goal = 0.999, is_json = isJSON }
    TestRunner:assertEqual(w.goal, nil, "near-1.0 goal normalizes to whole book")
    TestRunner:assertEqual(w.build, true, "and still builds")
end)

TestRunner:test("planAutoWork: intro rung is never 'ahead'", function()
    -- An intro (progress 0) plus nothing else, reader anywhere: not ahead
    local w = XrayAuto.planAutoWork{ entry = nil,
        ladder = { { intro = true, result = "{}", progress_decimal = 0 } },
        base_progress = nil, position = 0.1, goal = nil, is_json = isJSON }
    TestRunner:assertEqual(w.build, true, "intro alone never satisfies the invariant")
end)

TestRunner:test("auto suppression (D3): per-file, clearable, session-scoped semantics", function()
    TestRunner:assertEqual(XrayAuto.isAutoSuppressed("/a"), false, "clean start")
    XrayAuto.suppressAuto("/a")
    TestRunner:assertEqual(XrayAuto.isAutoSuppressed("/a"), true, "suppressed after cancel")
    TestRunner:assertEqual(XrayAuto.isAutoSuppressed("/b"), false, "other books unaffected")
    XrayAuto.clearAutoSuppression("/a")
    TestRunner:assertEqual(XrayAuto.isAutoSuppressed("/a"), false, "explicit start clears")
    XrayAuto.suppressAuto(nil)
    TestRunner:assertEqual(XrayAuto.isAutoSuppressed(nil), false, "nil file never suppresses")
end)

TestRunner:test("ladder build chain: intro step (round 20)", function()
    XrayAuto.beginLadderBuild("/f", { 0.15, 0.3, 1.0 }, {}, { intro = true })
    local b = XrayAuto.ladderBuild()
    TestRunner:assertEqual(b.total, 4, "display total counts the intro step")
    TestRunner:assertEqual(b.step, 1, "display step starts at 1")
    local s = XrayAuto.currentLadderStep()
    TestRunner:assertEqual(s.intro, true, "intro fires first")
    TestRunner:assertEqual(s.target, 0.15, "intro reads rung 1's slice")
    XrayAuto.completeIntro()
    s = XrayAuto.currentLadderStep()
    TestRunner:assertEqual(s.intro, nil, "rung 1 follows the intro")
    TestRunner:assertEqual(s.target, 0.15, "rung index unchanged by the intro")
    TestRunner:assertEqual(XrayAuto.ladderBuild().step, 2, "display step advanced")
    TestRunner:assertEqual(XrayAuto.advanceLadderBuild(), 0.3, "advance to rung 2")
    TestRunner:assertEqual(XrayAuto.ladderBuild().step, 3, "step tracks the advance")
    XrayAuto.endLadderBuild()
    -- No-intro chain: unchanged behavior
    XrayAuto.beginLadderBuild("/f", { 0.5, 1.0 }, {})
    TestRunner:assertEqual(XrayAuto.ladderBuild().total, 2, "no intro: total = rung count")
    TestRunner:assertEqual(XrayAuto.currentLadderStep().target, 0.5, "rung 1 immediately")
    TestRunner:assertEqual(XrayAuto.currentLadderStep().intro, nil, "no intro step")
    XrayAuto.endLadderBuild()
end)

TestRunner:test("ladderSpacingFor v2: max-pages ceiling narrows spacing on long books", function()
    TestRunner:assertEqual(XrayAuto.ladderSpacingFor(1000), 0.1,
        "1000 pages: ceiling lands exactly on baseline (100-page rungs)")
    TestRunner:assertEqual(XrayAuto.ladderSpacingFor(1500), 0.07,
        "1500 pages: narrowed to 7% (~100-page rungs, not 150)")
    TestRunner:assertEqual(XrayAuto.ladderSpacingFor(2000), 0.05,
        "2000 pages: 5% (100-page rungs, 20 calls)")
    TestRunner:assertEqual(XrayAuto.ladderSpacingFor(3000), 0.05,
        "monster book: call-count floor wins over the size ceiling")
    TestRunner:assertEqual(#XrayAuto.planLadderRungs(0, XrayAuto.ladderSpacingFor(3000)), 20,
        "5% spacing from nothing = 19 partial rungs + 1.0")
end)

TestRunner:test("snapLadderRungs: narrow spacing shrinks the snap window", function()
    -- spacing 5%: window becomes 2% (0.4 * spacing), so a boundary 2.5% away
    -- must NOT capture the target (it would under the default 3% window)
    local t, l = XrayAuto.snapLadderRungs({ 0.50, 1.0 }, {
        { ratio = 0.475, title = "Near" }, { ratio = 0.2, title = "B" }, { ratio = 0.8, title = "C" },
    }, 0, 0.05)
    TestRunner:assertEqual(t[1], 0.5, "boundary 2.5% away ignored under the scaled 2% window")
    TestRunner:assertEqual(l[1], nil, "no label for the unsnapped target")
    -- inside the scaled window it still snaps
    local t2, l2 = XrayAuto.snapLadderRungs({ 0.50, 1.0 }, {
        { ratio = 0.49, title = "Close" }, { ratio = 0.2, title = "B" }, { ratio = 0.8, title = "C" },
    }, 0, 0.05)
    TestRunner:assertEqual(t2[1], 0.49, "1% away snaps under the scaled window")
    TestRunner:assertEqual(l2[1], "Close", "label rides")
    -- nil spacing keeps the legacy full window (back-compat)
    local t3 = XrayAuto.snapLadderRungs({ 0.50, 1.0 }, {
        { ratio = 0.475, title = "Near" }, { ratio = 0.2, title = "B" }, { ratio = 0.8, title = "C" },
    }, 0)
    TestRunner:assertEqual(t3[1], 0.475, "no spacing arg: 3% window still captures")
end)

TestRunner:test("snapLadderRungs: chapter-end snap, window, dedup, final rung survives", function()
    local rungs = XrayAuto.planLadderRungs(0)  -- 0.1..0.9 + 1.0
    local bounds = {
        { ratio = 0.12, title = "One" },
        { ratio = 0.28, title = "Two" },
        { ratio = 0.55, title = "Three" },
        { ratio = 0.71, title = "Four" },
    }
    local targets, labels = XrayAuto.snapLadderRungs(rungs, bounds, 0)
    TestRunner:assertEqual(targets[1], 0.12, "0.10 snaps to the chapter end at 0.12")
    TestRunner:assertEqual(labels[1], "One", "carries the chapter title")
    TestRunner:assertEqual(targets[2], 0.2, "no boundary within 3%: raw target kept")
    TestRunner:assertEqual(labels[2], nil, "raw targets carry no label")
    TestRunner:assertEqual(targets[3], 0.28, "0.30 snaps DOWN to 0.28")
    TestRunner:assertEqual(targets[5], 0.5, "0.55 is outside the 3% window of 0.50")
    TestRunner:assertEqual(targets[7], 0.71, "0.70 snaps up to 0.71")
    TestRunner:assertEqual(labels[7], "Four", "label rides")
    TestRunner:assertEqual(targets[#targets], 1.0, "final rung stays 1.0, never snapped")
    TestRunner:assertEqual(labels[#targets], nil, "final rung unlabeled")

    local t2, l2 = XrayAuto.snapLadderRungs(rungs, { { ratio = 0.5, title = "Only" } }, 0)
    TestRunner:assertEqual(t2, rungs, "fewer than 3 boundaries: passthrough (unusable TOC)")
    TestRunner:assertEqual(next(l2), nil, "and no labels")

    local t3 = XrayAuto.snapLadderRungs({ 0.9, 1.0 }, {
        { ratio = 0.3, title = "A" }, { ratio = 0.6, title = "B" }, { ratio = 0.99, title = "Z" },
    }, 0.85)
    TestRunner:assertEqual(t3[1], 0.9, "a boundary inside the final 3% is ignored")
    TestRunner:assertEqual(t3[2], 1.0, "so the final rung is never displaced")

    local t4 = XrayAuto.snapLadderRungs({ 0.30, 0.33, 1.0 }, {
        { ratio = 0.31, title = "A" }, { ratio = 0.05, title = "B" }, { ratio = 0.07, title = "C" },
    }, 0)
    TestRunner:assertEqual(#t4, 2, "two rungs collapsing onto one chapter build it once")
    TestRunner:assertEqual(t4[1], 0.31, "the snapped rung")
    TestRunner:assertEqual(t4[2], 1.0, "plus the final rung")

    -- Labels ride the build state per-index (skip-ahead advances idx, staying aligned)
    XrayAuto.beginLadderBuild("/x.epub", targets, labels)
    TestRunner:assertEqual(XrayAuto.ladderBuild().labels[1], "One", "labels stored on the build")
    XrayAuto.endLadderBuild()

    -- chapter_label survives the ladder sidecar serializer (field parity)
    ActionCache.clearXrayLadder(DOC_PATH)
    ActionCache.pushXrayLadderRung(DOC_PATH, {
        result = '{"x":1}', progress_decimal = 0.28, timestamp = 1700000000,
        chapter_label = "Two \"quoted\" title",
    })
    local disk = ActionCache.getXrayLadder(DOC_PATH)
    TestRunner:assertEqual(disk[1] and disk[1].chapter_label, "Two \"quoted\" title",
        "chapter_label round-trips through the ring serializer")
    ActionCache.clearXrayLadder(DOC_PATH)
end)

TestRunner:test("pickAheadRung (B269): the LOWEST built rung past live that reaches the position", function()
    local ladder = {
        { progress_decimal = 0.2, result = "{}", timestamp = 1 },
        { progress_decimal = 0.4, result = "{}", timestamp = 2 },
        { progress_decimal = 0.6, result = "{}", timestamp = 3 },
        { progress_decimal = 0.8, result = "{}", timestamp = 4 },
        { progress_decimal = 1.0, result = "{}", timestamp = 5, full_document = true },
    }
    -- installed 0.4, reader at 0.52 -> the 0.6 rung, never the 1.0 one
    TestRunner:assertEqual(XrayAuto.pickAheadRung(ladder, 0.4, 0.52).timestamp, 3, "covering rung")
    -- reader sitting exactly on a rung's coverage: that rung
    TestRunner:assertEqual(XrayAuto.pickAheadRung(ladder, 0.4, 0.6).timestamp, 3, "exact coverage")
    -- reader just past 0.6 -> 0.8
    TestRunner:assertEqual(XrayAuto.pickAheadRung(ladder, 0.4, 0.61).timestamp, 4, "next rung")
    -- rungs at or below live never qualify: live 0.6, reader 0.5 -> 0.8
    TestRunner:assertEqual(XrayAuto.pickAheadRung(ladder, 0.6, 0.5).timestamp, 4, "past live")
    -- the covering rung is not built yet (gap at 0.5..0.6) -> nothing; no position -> nothing
    TestRunner:assertEqual(XrayAuto.pickAheadRung({ ladder[1], ladder[2] }, 0.4, 0.52), nil, "unbuilt")
    TestRunner:assertEqual(XrayAuto.pickAheadRung(ladder, 0.4, nil), nil, "no position")
    -- intro rungs / result-less rungs are skipped
    TestRunner:assertEqual(XrayAuto.pickAheadRung({
        { progress_decimal = 0.6, result = "{}", intro = true, timestamp = 9 },
        { progress_decimal = 0.8, timestamp = 10 },
        ladder[5] }, 0.4, 0.52).timestamp, 5, "skips intro and empty")
end)

TestRunner:test("pickPromotableRung: at-or-below position, ahead of live, complete excluded", function()
    local ladder = {
        { progress_decimal = 0.2, result = "a" },
        { progress_decimal = 0.4, result = "b" },
        { progress_decimal = 0.6, result = "c" },
        { progress_decimal = 1.0, result = "d", full_document = true },
    }
    local pick = XrayAuto.pickPromotableRung(ladder, 0.2, 0.45)
    TestRunner:assertEqual(pick and pick.progress_decimal, 0.4, "highest rung <= position, ahead of live")
    TestRunner:assertEqual(XrayAuto.pickPromotableRung(ladder, 0.4, 0.45), nil,
        "live already at the covering rung -> nothing")
    TestRunner:assertEqual(XrayAuto.pickPromotableRung(ladder, 0.4, 0.599), nil,
        "a rung a tenth of a percent ahead of the reader does not install (ref #90)")
    pick = XrayAuto.pickPromotableRung(ladder, 0.4, 0.5996)
    TestRunner:assertEqual(pick and pick.progress_decimal, 0.6, "snap-unit tolerance at the boundary")
    TestRunner:assertEqual(XrayAuto.pickPromotableRung(ladder, 0.6, 1.0), nil,
        "full-document rungs never promote")
    pick = XrayAuto.pickPromotableRung(ladder, nil, 0.25)
    TestRunner:assertEqual(pick and pick.progress_decimal, 0.2, "nil live treated as 0 (install case)")
    TestRunner:assertEqual(XrayAuto.pickPromotableRung(ladder, 0.2, nil), nil, "no position -> nil")
    TestRunner:assertEqual(XrayAuto.pickPromotableRung(nil, 0.2, 0.5), nil, "no ladder -> nil")
end)

TestRunner:test("pickPromotableRung ahead_ok (50(f) FULL posture): newest rung, position ignored", function()
    local ladder = {
        { progress_decimal = 0.2, result = "a" },
        { progress_decimal = 0.6, result = "c" },
        { progress_decimal = 1.0, result = "d", full_document = true },
        { progress_decimal = 0, result = "i", intro = true },
    }
    local pick = XrayAuto.pickPromotableRung(ladder, 0.2, 0.25, { ahead_ok = true })
    TestRunner:assertEqual(pick and pick.progress_decimal, 0.6,
        "highest non-full rung wins regardless of the reading position")
    pick = XrayAuto.pickPromotableRung(ladder, nil, nil, { ahead_ok = true })
    TestRunner:assertEqual(pick and pick.progress_decimal, 0.6,
        "position not required under ahead_ok (nil live treated as 0)")
    TestRunner:assertEqual(XrayAuto.pickPromotableRung(ladder, 0.6, 0.25, { ahead_ok = true }), nil,
        "live already at the newest rung -> nothing (full_document still excluded)")
    -- The default (track) pick is unchanged by the opts param existing
    pick = XrayAuto.pickPromotableRung(ladder, 0.2, 0.25, nil)
    TestRunner:assertEqual(pick and pick.progress_decimal, nil,
        "track posture still position-gated (0.6 is ahead of 0.25)")
end)

TestRunner:test("ladder build state: begin/advance/cancel/end", function()
    TestRunner:assertEqual(XrayAuto.ladderBuild(), nil, "idle by default")
    XrayAuto.beginLadderBuild("/x.epub", { 0.4, 0.5, 1.0 })
    local b = XrayAuto.ladderBuild()
    TestRunner:assertEqual(b.idx, 1, "starts at rung 1")
    TestRunner:assertEqual(b.total, 3, "total stamped")
    TestRunner:assertEqual(XrayAuto.advanceLadderBuild(), 0.5, "advance returns next target")
    TestRunner:assertEqual(XrayAuto.advanceLadderBuild(), 1.0, "then the last")
    TestRunner:assertEqual(XrayAuto.advanceLadderBuild(), nil, "then nil (done)")
    XrayAuto.requestLadderCancel()
    TestRunner:assertEqual(XrayAuto.ladderBuild().cancel_requested, true, "cancel flag set")
    XrayAuto.endLadderBuild()
    TestRunner:assertEqual(XrayAuto.ladderBuild(), nil, "ended")
end)

TestRunner:test("ladder disk round-trip: ascending order, replace-within-tolerance, O(1) count", function()
    ActionCache.clearXrayLadder(DOC_PATH)
    -- Push out of order; expect ascending on read
    for _idx, p in ipairs({ 0.4, 0.2, 0.6 }) do
        local ok_push = ActionCache.pushXrayLadderRung(DOC_PATH, {
            result = '{"rung": ' .. tostring(p) .. '}', progress_decimal = p,
            progress_page = math.floor(p * 100), timestamp = 1700000000 + math.floor(p * 10),
            used_book_text = true, model = "m",
        })
        TestRunner:assertEqual(ok_push, true, "push " .. tostring(p) .. " succeeds")
    end
    local ladder = ActionCache.getXrayLadder(DOC_PATH)
    TestRunner:assertEqual(#ladder, 3, "three rungs")
    TestRunner:assertEqual(ladder[1].progress_decimal, 0.2, "ascending: lowest first")
    TestRunner:assertEqual(ladder[3].progress_decimal, 0.6, "highest last")
    TestRunner:assertEqual(ActionCache.getXrayLadderCount(DOC_PATH), 3, "header count")
    TestRunner:assertEqual(ActionCache.highestXrayLadderProgress(ladder), 0.6, "highest progress")

    -- Same-progress re-push replaces, never duplicates (resume overlap)
    ActionCache.pushXrayLadderRung(DOC_PATH, {
        result = '{"rung": "0.4 v2"}', progress_decimal = 0.402, timestamp = 1700009999,
    })
    ladder = ActionCache.getXrayLadder(DOC_PATH)
    TestRunner:assertEqual(#ladder, 3, "replaced within tolerance, not appended")
    TestRunner:assertEqual(ladder[2].result, '{"rung": "0.4 v2"}', "newer rung content wins")

    ActionCache.clearXrayLadder(DOC_PATH)
    TestRunner:assertEqual(ActionCache.getXrayLadderCount(DOC_PATH), 0, "cleared -> 0")
end)

TestRunner:test("intro rung: disk round-trip, resume-point exclusion (round 20)", function()
    ActionCache.clearXrayLadder(DOC_PATH)
    ActionCache.pushXrayLadderRung(DOC_PATH, {
        result = '{"intro": true}', progress_decimal = 0, progress_page = 0,
        timestamp = 1700000001, used_book_text = true, model = "m", intro = true,
    })
    local ladder = ActionCache.getXrayLadder(DOC_PATH)
    TestRunner:assertEqual(#ladder, 1, "intro rung stored")
    TestRunner:assertEqual(ladder[1].intro, true, "intro flag round-trips")
    TestRunner:assertEqual(ActionCache.highestXrayLadderProgress(ladder), nil,
        "intro-only ladder has no resume point (still a from-nothing build)")
    ActionCache.pushXrayLadderRung(DOC_PATH, {
        result = '{"rung": 1}', progress_decimal = 0.15, timestamp = 1700000002,
    })
    ladder = ActionCache.getXrayLadder(DOC_PATH)
    TestRunner:assertEqual(#ladder, 2, "real rung joins the intro")
    TestRunner:assertEqual(ActionCache.highestXrayLadderProgress(ladder), 0.15,
        "real rungs set the resume point")
    TestRunner:assertEqual(XrayAuto.pickPromotableRung(ladder, 0, 0.05), nil,
        "intro never promotes via the position picker (installed by the no-live fallback only)")
    ActionCache.clearXrayLadder(DOC_PATH)
end)

TestRunner:test("promoteXrayLadderRung: outgoing-only ledger stubs survive the install (F1, B278)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    ActionCache.clearXrayLadder(DOC_PATH)
    ActionCache.clearXrayCheckpoints(DOC_PATH)
    ActionCache.clearXrayCache(DOC_PATH)
    ActionCache.clear(DOC_PATH, "xray")

    -- Live: a manual state (a fold landed after the rung below was built) —
    -- the ledger holds Elias (only here) and Orrin (whom the rung names)
    local live_json = [[{
      "type": "fiction",
      "characters": [{"name": "Tamsin", "description": "live"}],
      "__dormant": [
        {"name": "Elias", "category": "characters", "source": "Vol 2",
         "description": "A ferryman.", "aliases": ["the ferryman"]},
        {"name": "Orrin", "category": "characters", "source": "Vol 2",
         "description": "A smuggler."}
      ]
    }]]
    ActionCache.setXrayCache(DOC_PATH, live_json, 0.4,
        { model = "m-live", used_book_text = true, progress_page = 40 })
    ActionCache.set(DOC_PATH, "xray", live_json, 0.4, { model = "m-live" })
    -- The built-ahead rung: a chain ledger without Elias, and Orrin arrives
    ActionCache.pushXrayLadderRung(DOC_PATH, {
        result = [[{
          "type": "fiction",
          "characters": [
            {"name": "Tamsin", "description": "rung"},
            {"name": "Orrin", "description": "Arrives in this stretch."}
          ]
        }]],
        progress_decimal = 0.7, progress_page = 70, timestamp = 1700000070,
        used_book_text = true, model = "m-70",
    })
    local ladder = ActionCache.getXrayLadder(DOC_PATH)
    local ok = ActionCache.promoteXrayLadderRung(DOC_PATH, ladder[1], 5)
    TestRunner:assertEqual(ok, true, "install succeeds")
    local live = ActionCache.getXrayCache(DOC_PATH)
    local data = XrayParser.parse(live.result)
    local ledger = data[XrayParser.DORMANT_KEY] or {}
    TestRunner:assertEqual(#ledger, 1, "the outgoing-only stub survived the install")
    TestRunner:assertEqual(ledger[1].name, "Elias", "and it is that stub")
    TestRunner:assertEqual(ledger[1].aliases and ledger[1].aliases[1], "the ferryman",
        "the alias on the stub survived too")
    local orrin
    for _i, c in ipairs(data.characters or {}) do if c.name == "Orrin" then orrin = c end end
    TestRunner:assertTrue(orrin ~= nil, "the arriving entity is live from the rung")
    TestRunner:assertEqual(orrin.description, "Arrives in this stretch.",
        "the rung's description owns the entry")
    TestRunner:assertEqual(orrin.background and orrin.background[1] and orrin.background[1].source,
        "Vol 2", "his carried history woke onto him at the doorway")
    TestRunner:assertEqual(live.timestamp, 1700000070, "rung identity kept (timestamp)")
    TestRunner:assertEqual(ActionCache.getXrayLadder(DOC_PATH)[1].result:find("__dormant", 1, true),
        nil, "the ladder still holds the pure rung")

    ActionCache.clearXrayLadder(DOC_PATH)
    ActionCache.clearXrayCheckpoints(DOC_PATH)
    ActionCache.clearXrayCache(DOC_PATH)
    ActionCache.clear(DOC_PATH, "xray")
end)

TestRunner:test("promoteXrayLadderRung: a hand-added entry stays an entry, a hand-linked one keeps its history (B400)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    ActionCache.clearXrayLadder(DOC_PATH)
    ActionCache.clearXrayCheckpoints(DOC_PATH)
    ActionCache.clearXrayCache(DOC_PATH)
    ActionCache.clear(DOC_PATH, "xray")
    ActionCache.setUserAliases(DOC_PATH, {})

    -- The checkpoint built ahead: its own copy of the carried list (Fenna,
    -- "the boy"), an entry for Tobias, nothing about Fenna in the text
    local rung_json = [[{
      "type": "fiction",
      "characters": [
        {"name": "Tamsin", "description": "rung"},
        {"name": "Tobias Renn", "description": "Named in this stretch."}
      ],
      "__dormant": [
        {"name": "Fenna", "category": "characters", "role": "Letter carrier", "source": "Vol 2",
         "description": "Rows the mail."},
        {"name": "the boy", "category": "characters", "source": "Vol 1",
         "description": "A stowaway nobody named."}
      ]
    }]]
    -- Live: the reader added Fenna as an entry and linked "the boy" onto Tobias
    local live = XrayParser.parse([[{
      "type": "fiction",
      "characters": [
        {"name": "Tamsin", "description": "live"},
        {"name": "Tobias Renn", "description": "Named early."}
      ],
      "__dormant": [
        {"name": "Fenna", "category": "characters", "role": "Letter carrier", "source": "Vol 2",
         "description": "Rows the mail."},
        {"name": "the boy", "category": "characters", "source": "Vol 1",
         "description": "A stowaway nobody named."}
      ]
    }]])
    TestRunner:assertTrue(XrayParser.promoteStub(live, 1, "Fenna"), "Add as a new entry")
    TestRunner:assertTrue(XrayParser.wakeStubInto(live, 1, "the boy", "characters", "Tobias Renn"),
        "Link to an entry of this book")
    local live_json = XrayParser.serialize(live)
    local function plant()
        ActionCache.clearXrayLadder(DOC_PATH)
        ActionCache.setXrayCache(DOC_PATH, live_json, 0.4,
            { model = "m-live", used_book_text = true, progress_page = 40 })
        ActionCache.set(DOC_PATH, "xray", live_json, 0.4, { model = "m-live" })
        ActionCache.pushXrayLadderRung(DOC_PATH, {
            result = rung_json, progress_decimal = 0.7, progress_page = 70,
            timestamp = 1700000070, used_book_text = true, model = "m-70",
        })
    end
    local function installed()
        TestRunner:assertEqual(ActionCache.promoteXrayLadderRung(
            DOC_PATH, ActionCache.getXrayLadder(DOC_PATH)[1], 5), true, "install succeeds")
        local data = XrayParser.parse(ActionCache.getXrayCache(DOC_PATH).result)
        local by_name = {}
        for _i, c in ipairs(data.characters or {}) do by_name[c.name] = c end
        return data, by_name
    end

    -- Without the record (X-Rays edited before this build): parked again, text kept
    plant()
    local data, by_name = installed()
    TestRunner:assertEqual(by_name["Fenna"], nil, "no record: the hand-added entry is carried again")
    local stub = XrayParser.findDormantByIdentity(data, { "Fenna" })
    TestRunner:assertEqual(stub and stub.description, "Rows the mail.", "with its text")
    -- The link holds either way: the history is back on the checkpoint's entry
    local tobias = by_name["Tobias Renn"]
    TestRunner:assertEqual(tobias and tobias.description, "Named in this stretch.", "the checkpoint's text")
    TestRunner:assertEqual(tobias and tobias.background and tobias.background[1].source, "Vol 1",
        "the linked history rides onto the checkpoint's entry")
    TestRunner:assertEqual(XrayParser.findDormantByIdentity(data, { "the boy" }), nil,
        "and the checkpoint's own copy of the row does not come back")

    -- With the record: the entry is an entry after the install
    plant()
    ActionCache.addPromotedStub(DOC_PATH, "Fenna")
    data, by_name = installed()
    TestRunner:assertTrue(by_name["Fenna"] ~= nil, "the hand-added entry is still an entry")
    TestRunner:assertEqual(by_name["Fenna"].description, "Rows the mail.", "as it was")
    TestRunner:assertEqual(by_name["Fenna"].role, "Letter carrier", "role kept")
    TestRunner:assertEqual(XrayParser.findDormantByIdentity(data, { "Fenna" }), nil, "not carried as well")
    TestRunner:assertEqual(ActionCache.getXrayLadder(DOC_PATH)[1].result, rung_json,
        "the ladder still holds the pure checkpoint")

    ActionCache.setUserAliases(DOC_PATH, {})
    ActionCache.clearXrayLadder(DOC_PATH)
    ActionCache.clearXrayCheckpoints(DOC_PATH)
    ActionCache.clearXrayCache(DOC_PATH)
    ActionCache.clear(DOC_PATH, "xray")
end)

TestRunner:test("promoteXrayLadderRung: a pair kept apart is not joined by a checkpoint built before the Never, a reader's rename included (B580)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    ActionCache.clearXrayLadder(DOC_PATH)
    ActionCache.clearXrayCheckpoints(DOC_PATH)
    ActionCache.clearXrayCache(DOC_PATH)
    ActionCache.clear(DOC_PATH, "xray")
    -- The reader renamed the boy, and keeps both men of his X-Ray apart from an
    -- earlier book's
    ActionCache.setUserAliases(DOC_PATH, { ["Jory Tallow"] = { add = {}, ignore = {}, ai_name = "Jory" } })
    ActionCache.addNeverMergePair(DOC_PATH, "Jory Tallow", "Jory Pell")
    ActionCache.addNeverMergePair(DOC_PATH, "Captain Voss", "Elias Marsh")
    local rows = [["__dormant": [
        {"name": "Captain Voss", "aliases": ["the Captain"], "category": "characters", "source": "Vol 1",
         "file": "/1", "description": "Drowned with the ferry."},
        {"name": "Jory Pell", "aliases": ["Jory"], "category": "characters", "source": "Vol 1", "file": "/1",
         "description": "Keeps the inn."}]
    }]]
    local live_json = [[{ "type": "fiction", "characters": [
        {"name": "Elias Marsh", "aliases": ["the Captain"], "description": "live"},
        {"name": "Jory Tallow", "aliases": ["Jory"], "description": "live"}], ]] .. rows
    ActionCache.setXrayCache(DOC_PATH, live_json, 0.4, { model = "m-live", used_book_text = true, progress_page = 40 })
    ActionCache.set(DOC_PATH, "xray", live_json, 0.4, { model = "m-live" })
    -- Built while the lieutenant was still taken for the captain; the boy as the AI names him
    ActionCache.pushXrayLadderRung(DOC_PATH, {
        result = [[{ "type": "fiction", "characters": [
            {"name": "Elias Marsh", "aliases": ["the Captain", "Captain Voss"], "description": "checkpoint",
             "background": [{"source": "Vol 1", "file": "/1", "text": "Drowned with the ferry."}]},
            {"name": "Jory", "description": "checkpoint"}] }]],
        progress_decimal = 0.7, progress_page = 70, timestamp = 1700000071, used_book_text = true, model = "m-70",
    })
    TestRunner:assertEqual(ActionCache.promoteXrayLadderRung(DOC_PATH, ActionCache.getXrayLadder(DOC_PATH)[1], 5), true)
    local data = XrayParser.parse(ActionCache.getXrayCache(DOC_PATH).result)
    local elias, jory = data.characters[1], data.characters[2]
    TestRunner:assertEqual(elias.description, "checkpoint", "installed")
    TestRunner:assertEqual(table.concat(elias.aliases, "|"), "the Captain", "the captain's name goes back")
    TestRunner:assertEqual(elias.background, nil, "and his history")
    TestRunner:assertEqual(jory.name, "Jory Tallow", "the reader's name")
    TestRunner:assertEqual(table.concat(jory.aliases, "|"), "Jory")
    TestRunner:assertEqual(jory.background, nil, "without the innkeeper's history")
    TestRunner:assertEqual(#data[XrayParser.DORMANT_KEY], 2, "both earlier men stay on the carried list")

    ActionCache.setUserAliases(DOC_PATH, {})
    ActionCache.clearXrayLadder(DOC_PATH)
    ActionCache.clearXrayCheckpoints(DOC_PATH)
    ActionCache.clearXrayCache(DOC_PATH)
    ActionCache.clear(DOC_PATH, "xray")
end)

TestRunner:test("promoteXrayLadderRung: copy semantics, conditional ring push, flag fallback", function()
    ActionCache.clearXrayLadder(DOC_PATH)
    ActionCache.clearXrayCheckpoints(DOC_PATH)
    ActionCache.clearXrayCache(DOC_PATH)
    ActionCache.clear(DOC_PATH, "xray")

    -- No live entry at all: promotion INSTALLS the rung (build-from-nothing case)
    ActionCache.pushXrayLadderRung(DOC_PATH, {
        result = '{"rung": "20"}', progress_decimal = 0.2, progress_page = 20,
        timestamp = 1700000020, used_book_text = true, used_highlights = false, model = "m-20",
    })
    local ladder = ActionCache.getXrayLadder(DOC_PATH)
    local ok_install = ActionCache.promoteXrayLadderRung(DOC_PATH, ladder[1], 5)
    TestRunner:assertEqual(ok_install, true, "install succeeds without a live entry")
    local live = ActionCache.getXrayCache(DOC_PATH)
    TestRunner:assertEqual(live.result, '{"rung": "20"}', "rung is live (doc key)")
    TestRunner:assertEqual(live.timestamp, 1700000020, "rung generation time preserved")
    local pa = ActionCache.get(DOC_PATH, "xray")
    TestRunner:assertEqual(pa and pa.result, '{"rung": "20"}', "per-action key updated too")
    TestRunner:assertEqual(#ActionCache.getXrayCheckpoints(DOC_PATH), 0,
        "no ring push when nothing was live")
    TestRunner:assertEqual(#ActionCache.getXrayLadder(DOC_PATH), 1, "rung STAYS in the ladder (copy)")

    -- Live == a ladder rung: promotion must NOT ring-archive it (dup guard)
    ActionCache.pushXrayLadderRung(DOC_PATH, {
        result = '{"rung": "40"}', progress_decimal = 0.4, progress_page = 40,
        timestamp = 1700000040, used_book_text = true, model = "m-40",
    })
    ladder = ActionCache.getXrayLadder(DOC_PATH)
    local ok_step = ActionCache.promoteXrayLadderRung(DOC_PATH, ladder[2], 5)
    TestRunner:assertEqual(ok_step, true, "promotion over a rung-identical live succeeds")
    TestRunner:assertEqual(#ActionCache.getXrayCheckpoints(DOC_PATH), 0,
        "no ring dup: outgoing live was itself a rung")
    TestRunner:assertEqual(ActionCache.getXrayCache(DOC_PATH).result, '{"rung": "40"}', "live moved forward")

    -- Live NOT a rung (manual update happened): promotion ring-archives it
    ActionCache.setXrayCache(DOC_PATH, '{"manual": "45"}', 0.45,
        { model = "m-manual", used_book_text = true, used_highlights = true, progress_page = 45 })
    ActionCache.set(DOC_PATH, "xray", '{"manual": "45"}', 0.45, { model = "m-manual" })
    ActionCache.pushXrayLadderRung(DOC_PATH, {
        result = '{"rung": "60"}', progress_decimal = 0.6, progress_page = 60,
        timestamp = 1700000060, model = "m-60",
        -- no used_* flags on this rung: promotion falls back to the live entry's
    })
    ladder = ActionCache.getXrayLadder(DOC_PATH)
    local ok_over = ActionCache.promoteXrayLadderRung(DOC_PATH, ladder[3], 5)
    TestRunner:assertEqual(ok_over, true, "promotion over a manual live succeeds")
    local ring = ActionCache.getXrayCheckpoints(DOC_PATH)
    TestRunner:assertEqual(#ring, 1, "manual live was ring-archived")
    TestRunner:assertEqual(ring[1].result, '{"manual": "45"}', "with its content")
    live = ActionCache.getXrayCache(DOC_PATH)
    TestRunner:assertEqual(live.result, '{"rung": "60"}', "rung is live")
    TestRunner:assertEqual(live.used_highlights, true, "missing rung flag falls back to live's (superset)")

    ActionCache.clearXrayLadder(DOC_PATH)
    ActionCache.clearXrayCheckpoints(DOC_PATH)
    ActionCache.clearXrayCache(DOC_PATH)
    ActionCache.clear(DOC_PATH, "xray")
end)

TestRunner:test("clearAll clears companion files (ladder resurrection guard)", function()
    ActionCache.pushXrayLadderRung(DOC_PATH, {
        result = '{"r": 1}', progress_decimal = 0.2, timestamp = 1700000001,
    })
    ActionCache.pushXrayCheckpoint(DOC_PATH, {
        result = '{"c": 1}', progress_decimal = 0.1, timestamp = 1700000002,
    })
    ActionCache.clearAll(DOC_PATH)
    TestRunner:assertEqual(ActionCache.getXrayLadderCount(DOC_PATH), 0,
        "delete-all clears the ladder (no promotion resurrection)")
    TestRunner:assertEqual(#ActionCache.getXrayCheckpoints(DOC_PATH), 0,
        "delete-all clears the ring (no orphan)")
end)

TestRunner:test("classifyStopReason: transient classes vs terminal ones (item 45)", function()
    local cases = {
        { "gemini/gemini-3.1-flash-lite: HTTP 503: This model is currently experiencing high demand. Spikes in demand are usually temporary.", "overloaded", true },
        { "HTTP 429: rate limit exceeded", "rate_limited", true },
        { "openai/gpt-5.5: quota exceeded for this billing period", "rate_limited", true },
        { "HTTP 502: bad gateway", "server_error", true },
        { "request timed out", "timeout", true },
        { "SSL handshake failed", "network", true },
        { "could not connect to server", "network", true },
        { "response is not a valid X-Ray JSON structure", "bad_json", false },
        { "rung not saved", "bad_json", false },
        -- #111: nothing came back at all. Transient by nature (a dropped
        -- connection, a child that died before writing, a proxy answering 200
        -- with no body), so the one retry is the thing most likely to heal it.
        -- Decorated and undecorated both, since the message reaches the ladder
        -- straight from the router today.
        { "Empty response from custom_test. Please try again.", "empty_response", true },
        { "openai/gpt-5.5: Empty response from openai. Please try again.", "empty_response", true },
        -- A body that arrived but could not be read is NOT this class: it stays
        -- terminal with the rest of the unusable-response family.
        { "Failed to parse response from custom_test", "other", false },
        { "some entirely novel failure", "other", false },
        { nil, "other", false },
    }
    for _idx, case in ipairs(cases) do
        local kind, transient = XrayAuto.classifyStopReason(case[1])
        TestRunner:assertEqual(kind, case[2], "kind for: " .. tostring(case[1]))
        TestRunner:assertEqual(transient, case[3], "transient for: " .. tostring(case[1]))
    end
end)

TestRunner:test("classifyStopReason: own abort sentinels and refusals that cannot succeed (audit B2b)", function()
    -- The classifier is handed the DECORATED string (provider prefix + the hints
    -- decorateRequestError appended), so build the provider cases that way: the
    -- old code graded them off the plugin's own advice paragraph and came out
    -- inverted (Cerebras retried, Groq's #106 refusal named no reason at all).
    local ModelConstraints = require("koassistant.request.model_constraints")
    local function decorated(text, provider, model)
        return ModelConstraints.decorateRequestError(text, provider, model, { features = {} })
    end
    local CEREBRAS = "Tokens per minute limit exceeded - too many tokens processed"
    local GROQ_413 = "Request too large for model `openai/gpt-oss-20b` in organization `org_x` "
        .. "service tier `on_demand` on tokens per minute (TPM): Limit 8000, Requested 32979, "
        .. "please reduce your message size and try again."
    -- "Used 0" and a request larger than the whole allowance: nothing to wait for
    local GROQ_USED0 = "Rate limit reached for model `llama3-70b-8192` in organization `org_x` on "
        .. "tokens per minute (TPM): Limit 7000, Used 0, Requested ~12903. Please try again in 50.597142857s."
    -- A real burst: the request would fit an empty bucket
    local GROQ_BURST = "Rate limit reached for model `gemma2-9b-it` in organization `...` service tier "
        .. "`on_demand` on tokens per minute (TPM): Limit 15000, Used 11972, Requested 4351. "
        .. "Please try again in 5.289s."
    -- Anthropic's per-minute 429 states no numbers after the signature and never
    -- counts max_tokens (re-audit 2026-09-04: it was graded too_large, which
    -- stopped the chain for good instead of retrying once after 60 s).
    local ANTHROPIC_ITPM = "This request would exceed your organization's rate limit of 80,000 input "
        .. "tokens per minute. For details, refer to: https://docs.anthropic.com/en/api/rate-limits; "
        .. "see the response headers for current usage. Please reduce the prompt length or the "
        .. "maximum tokens requested, or try again later."

    local cases = {
        -- The plugin's own pre-send aborts: never sent, so never a model failure
        -- ("delta truncated" used to match the bare "truncated" and be reported
        -- to the reader as an unusable response).
        { "background: incremental update not applicable", "aborted", false },
        { "background: the text would be truncated", "aborted", false },
        -- (one of the reader's limits would cut the step's text: named)
        { "background: over the limit: Only part of the text would be sent", "over_limit", false },
        -- Deterministic refusals: the one 60-second retry would fail identically
        { decorated(GROQ_413, "groq", "openai/gpt-oss-20b"), "too_large", false },
        { decorated(GROQ_USED0, "groq", "llama3-70b-8192"), "too_large", false },
        -- A burst is the opposite: the bucket refills with time, so retry. A
        -- per-minute wording that states no numbers proves nothing about the
        -- request's size, so it is a burst too (Cerebras, Anthropic, Gemini).
        { decorated(GROQ_BURST, "groq", "gemma2-9b-it"), "rate_limited", true },
        { decorated(CEREBRAS, "cerebras", "zai-glm-4.7"), "rate_limited", true },
        { decorated(ANTHROPIC_ITPM, "anthropic", "claude-sonnet-5"), "rate_limited", true },
        -- Account walls (2026-09-05): credits, balance, a spending cap. No wait
        -- heals them, so the chain stops and names the account. OpenAI's
        -- insufficient_quota also says "quota" and used to buy the retry.
        { decorated("You exceeded your current quota, please check your plan and billing details. "
            .. "(insufficient_quota)", "openai", "gpt-5.5"), "billing", false },
        { decorated("Insufficient Balance (invalid_request_error)", "deepseek", "deepseek-chat"), "billing", false },
        { decorated("This request requires more credits, or fewer max_tokens. You requested up to 32000 "
            .. "tokens, but can only afford 0. To increase, visit https://openrouter.ai/settings/keys",
            "openrouter", "moonshotai/kimi-k2.5:free"), "billing", false },
        { decorated("Your credit balance is too low to access the Anthropic API. Please go to Plans & Billing "
            .. "to upgrade or purchase credits. (invalid_request_error)", "anthropic", "claude-sonnet-5"), "billing", false },
    }
    for _idx, case in ipairs(cases) do
        local kind, transient = XrayAuto.classifyStopReason(case[1])
        TestRunner:assertEqual(kind, case[2], "kind for: " .. case[1]:sub(1, 60))
        TestRunner:assertEqual(transient, case[3], "transient for: " .. case[1]:sub(1, 60))
    end
end)

TestRunner:test("retryDelayFor: the provider's own wait times the one retry (2026-09-05)", function()
    local RL = require("koassistant.request.rate_limits")
    RL._reset()
    local GROQ_BURST = "Rate limit reached for model `gemma2-9b-it` on tokens per minute (TPM): "
        .. "Limit 15000, Used 11972, Requested 4351. Please try again in 5.289s."
    TestRunner:assertEqual(XrayAuto.retryDelayFor(GROQ_BURST, "groq", "gemma2-9b-it"), 7,
        "named 5.289 s: ceil plus a second of slack")
    TestRunner:assertEqual(XrayAuto.retryDelayFor("This request would exceed your organization's rate limit of "
        .. "80,000 input tokens per minute.", "anthropic", "claude-sonnet-5"), XrayAuto.RETRY_DELAY_S,
        "no wait named anywhere: the fixed delay")
    -- Anthropic names the wait only in its retry-after header, which the fetch
    -- child forwards through the marker into the wait memo.
    local real_now = RL._now
    RL._now = function() return 5000 end
    RL.record("anthropic", "claude-sonnet-5", { retry_after = "20" }, "header")
    TestRunner:assertEqual(XrayAuto.retryDelayFor("This request would exceed your organization's rate limit of "
        .. "80,000 input tokens per minute.", "anthropic", "claude-sonnet-5"), 21, "header wait plus slack")
    RL._now = real_now
    RL._reset()
    TestRunner:assertEqual(XrayAuto.retryDelayFor("Please try again in 20ms.", "openai", "m"), 2, "never under 2 s")
    TestRunner:assertEqual(XrayAuto.retryDelayFor("Please try again in 9m38.016s.", "groq", "m"), 580,
        "a long named wait is waited out")
    TestRunner:assertEqual(XrayAuto.retryDelayFor("Please try again in 2h.", "groq", "m"), nil,
        "past RETRY_MAX_WAIT_S: no retry (a guaranteed second refusal)")
    TestRunner:assertEqual(XrayAuto.retryDelayFor(nil, "groq", "m"), XrayAuto.RETRY_DELAY_S, "nil text")
end)

TestRunner:test("ladder stop record: per-file, superseded by a chain (re)start", function()
    XrayAuto.recordLadderStop("/a.epub", { step = 7, total = 11, kind = "overloaded" })
    local stop = XrayAuto.lastLadderStop("/a.epub")
    TestRunner:assertEqual(stop.step, 7, "step recorded")
    TestRunner:assertEqual(stop.kind, "overloaded", "kind recorded")
    TestRunner:assertEqual(XrayAuto.lastLadderStop("/b.epub"), nil, "other file: nil")
    XrayAuto.beginLadderBuild("/a.epub", { 0.5, 1.0 }, nil, nil)
    TestRunner:assertEqual(XrayAuto.lastLadderStop("/a.epub"), nil,
        "restart clears the pause reason")
    XrayAuto.endLadderBuild()
end)

TestRunner:test("matchAnyXrayExact: carried stubs route without the ahead peek (S1/Q8, ref #90)", function()
    local route_json = '{"characters":[{"name":"Live Guy"}],"__dormant":[{"name":"Carried Gal","aliases":["the walker"],"category":"characters","description":"d","source":"Vol 1","file":"/b/v1.epub"}]}'
    ActionCache.set(DOC_PATH, "xray", route_json, 0.4, { model = "m" })
    ActionCache.setXrayCache(DOC_PATH, route_json, 0.4, { model = "m" })
    TestRunner:assertEqual(ActionCache.matchAnyXrayExact(DOC_PATH, "Carried Gal"), true, "stub name routes")
    TestRunner:assertEqual(ActionCache.matchAnyXrayExact(DOC_PATH, "THE WALKER"), true, "stub alias routes")
    TestRunner:assertEqual(ActionCache.matchAnyXrayExact(DOC_PATH, "Live Guy"), true, "live still routes")
    TestRunner:assertEqual(ActionCache.matchAnyXrayExact(DOC_PATH, "Nobody Here"), false, "miss stays a miss")
    TestRunner:assertEqual(ActionCache.matchAnyXrayExact(DOC_PATH, "Carried Gal", { include_ahead = false }),
        true, "Names from Later Pages off keeps the carried route (Q8)")
    -- opts.also (the dictionary wrapper's cleaned word): the second spelling
    -- is tried against the same index and reported back
    local ok, form = ActionCache.matchAnyXrayExact(DOC_PATH, "Live Guy's", { also = "Live Guy" })
    TestRunner:assertEqual(ok, true, "cleaned spelling routes")
    TestRunner:assertEqual(form, "Live Guy", "the matching spelling is returned")
    ok, form = ActionCache.matchAnyXrayExact(DOC_PATH, "Live Guy", { also = "Guy" })
    TestRunner:assertEqual(form, "Live Guy", "the raw spelling wins when both could match")
    TestRunner:assertEqual(ActionCache.matchAnyXrayExact(DOC_PATH, "Nobody's", { also = "Nobody" }),
        false, "both spellings missing stays a miss")
end)

TestRunner:test("skippedBuiltRung (B282): the swing guard fires only past a skipped built rung", function()
    local function rung(p, ts) return { progress_decimal = p, result = "{}", timestamp = ts } end
    local ladder = { rung(0.5, 1), rung(0.6, 2), rung(0.7, 3) }
    TestRunner:assertEqual(XrayAuto.skippedBuiltRung(ladder, 0.4, 0.505), false, "crossing the next rung")
    TestRunner:assertEqual(XrayAuto.skippedBuiltRung(ladder, 0.4, 0.78), true, "two rungs skipped")
    TestRunner:assertEqual(XrayAuto.skippedBuiltRung(ladder, 0.6, 0.705), false, "next rung after a later live")
    TestRunner:assertEqual(XrayAuto.skippedBuiltRung({ rung(0.7, 1) }, 0.4, 0.72), false,
        "wide spacing: the next rung is still the next rung")
    TestRunner:assertEqual(XrayAuto.skippedBuiltRung(ladder, 0.4, 0.45), false, "nothing promotable: nothing to guard")
end)

TestRunner:test("nextRetryWait (B322): two retries per step, the second after twice the wait", function()
  TestRunner:assertEqual(XrayAuto.nextRetryWait(0, 60), 60, "first retry: the wait as named")
  TestRunner:assertEqual(XrayAuto.nextRetryWait(1, 60), 120, "second retry: twice the wait")
  TestRunner:assertEqual(XrayAuto.nextRetryWait(2, 60), nil, "the budget is spent: the chain stops")
  TestRunner:assertEqual(XrayAuto.nextRetryWait(1, 400), XrayAuto.RETRY_MAX_WAIT_S, "capped")
  TestRunner:assertEqual(XrayAuto.nextRetryWait(0, nil), nil, "no wait named or allowed: no retry")
end)

TestRunner:test("updateBaseFor (B336): a checkpoint step never falls back to the live X-Ray", function()
  local live = { result = "{}", intro = true }
  local asked = 0
  local function getLive() asked = asked + 1; return live end
  local base = { result = "{}", progress_decimal = 0.2 }
  TestRunner:assertEqual(XrayAuto.updateBaseFor({ _ladder_build = true, _ladder_base = base }, getLive),
    base, "the base the fire path chose")
  TestRunner:assertEqual(XrayAuto.updateBaseFor({ _ladder_build = true, _ladder_intro = true }, getLive),
    nil, "the introduction creates from scratch")
  TestRunner:assertEqual(XrayAuto.updateBaseFor({ _ladder_build = true }, getLive),
    nil, "rung 1 after an installed introduction creates from scratch")
  TestRunner:assertEqual(XrayAuto.updateBaseFor({ _ladder_fresh = true }, getLive), nil, "a pre-swap rebuild step")
  TestRunner:assertEqual(asked, 0, "the live X-Ray is never read for a checkpoint step")
  TestRunner:assertEqual(XrayAuto.updateBaseFor({}, getLive), live, "an ordinary update continues the live X-Ray")
end)

TestRunner:test("stepWritten (B354): only a checkpoint the step saved itself counts", function()
  local started = 1000
  -- A rebuild before its swap: the old lineage (to 90%, with an intro) is on disk
  local old = {
    { result = "{}", intro = true, progress_decimal = 0, timestamp = 900 },
    { result = "{}", progress_decimal = 0.5, timestamp = 900 },
    { result = "{}", progress_decimal = 0.9, timestamp = 950 },
  }
  TestRunner:assertEqual(XrayAuto.stepWritten(old, 0.1, false, started), false,
    "a refused step does not pass on the old lineage")
  TestRunner:assertEqual(XrayAuto.stepWritten(old, 0.1, true, started), false,
    "nor a refused introduction on the old one")
  local landed = { old[1], { result = "{}", progress_decimal = 0.1, timestamp = 1000 }, old[3] }
  TestRunner:assertEqual(XrayAuto.stepWritten(landed, 0.1, false, started), true, "its own rung, same second")
  TestRunner:assertEqual(XrayAuto.stepWritten(landed, 0.2, false, started), false, "a rung short of the target")
  local intro = { { result = "{}", intro = true, progress_decimal = 0, timestamp = 1003 } }
  TestRunner:assertEqual(XrayAuto.stepWritten(intro, 0.1, true, started), true, "its own introduction")
  TestRunner:assertEqual(XrayAuto.stepWritten(intro, 0.1, false, started), false,
    "an introduction is not a rung")
  TestRunner:assertEqual(XrayAuto.stepWritten({ { progress_decimal = 0.1, timestamp = 1001 } }, 0.1, false, started),
    false, "a rung without a result")
end)

TestRunner:test("skipFrontMatterStep (B353): the plan loses the step, the next reads further", function()
  -- A build to 30%: the 10% step was front matter only
  XrayAuto.beginLadderBuild("/books/a.epub", { 0.1, 0.2, 0.3 }, { [1] = "Intro", [3] = "III" })
  TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(), true, "skipped")
  local b = XrayAuto.ladderBuild()
  TestRunner:assertEqual(table.concat(b.rungs, ","), "0.2,0.3", "10% left the plan")
  TestRunner:assertEqual(b.total, 2, "one step fewer")
  TestRunner:assertEqual(b.labels[2], "III", "labels follow their rungs")
  TestRunner:assertEqual(b.labels[1], nil, "the dropped rung's label went with it")
  TestRunner:assertEqual(XrayAuto.currentLadderStep().target, 0.2, "the next step reads to 20%")
  -- The build's goal is still front matter: nothing to build
  XrayAuto.beginLadderBuild("/books/a.epub", { 0.3 })
  TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(), false, "no skip past the goal")
  TestRunner:assertEqual(XrayAuto.currentLadderStep().target, 0.3, "plan untouched")
  XrayAuto.endLadderBuild()
end)

TestRunner:test("skipFrontMatterStep (B353): a follow chain takes its next grid point; the intro reads it", function()
  XrayAuto.beginLadderBuild("/books/a.epub", { 0.1 }, nil,
    { intro = true, grid = { 0.1, 0.176, 0.3 }, grid_labels = { [2] = "Chapter 1" } })
  TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(), true, "the introduction's slice was front matter")
  local step = XrayAuto.currentLadderStep()
  TestRunner:assertEqual(step.intro, true, "the introduction still comes first")
  TestRunner:assertEqual(step.target, 0.176, "and reads the next grid point's slice")
  local b = XrayAuto.ladderBuild()
  TestRunner:assertEqual(b.total, 2, "introduction + one checkpoint, as before")
  TestRunner:assertEqual(b.labels[1], "Chapter 1", "the grid point keeps its chapter")
  XrayAuto.endLadderBuild()
end)

TestRunner:test("skipFrontMatterStep (B353): bounded (half the book, three skips)", function()
  XrayAuto.beginLadderBuild("/books/a.epub", { 0.5, 0.6 })
  TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(), false, "half the book is never front matter only")
  XrayAuto.beginLadderBuild("/books/a.epub", { 0.05, 0.1, 0.15, 0.2, 0.25 })
  for i = 1, XrayAuto.FRONT_MATTER_SKIPS do
    TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(), true, "skip " .. i)
  end
  TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(), false, "the budget is spent")
  TestRunner:assertEqual(XrayAuto.currentLadderStep().target, 0.2, "the chain keeps its place")
  XrayAuto.endLadderBuild()
  TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(), false, "no build, no skip")
  local kind, transient = XrayAuto.classifyStopReason("nothing to build from")
  TestRunner:assertEqual(kind, "nothing_built", "a stop that cannot skip is named")
  TestRunner:assertEqual(transient, false, "never retried")
end)

TestRunner:test("skipFrontMatterStep (B956): a stretch without text after a checkpoint is passed over to the end of the plan", function()
  -- Five steps go on from a checkpoint at 50%; the pages from there to 80% are plates
  XrayAuto.beginLadderBuild("/books/a.pdf", { 0.6, 0.7, 0.8, 0.9, 1.0 }, { [4] = "IX" }, { goes_on = true })
  for i, left in ipairs({ "0.7,0.8,0.9,1.0", "0.8,0.9,1.0", "0.9,1.0", "1.0" }) do
    TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(true), true, "skip " .. i .. ": past half the book, and as many as it takes")
    TestRunner:assertEqual(table.concat(XrayAuto.ladderBuild().rungs, ","), left)
  end
  TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(true), false, "nothing after the last step: the build stops there")
  TestRunner:assertEqual(XrayAuto.ladderBuild().total, 1, "the steps left are counted")
  -- An automatic build of one step takes the next point of its grid, as at a book's start
  XrayAuto.beginLadderBuild("/books/a.pdf", { 0.6 }, nil,
    { goes_on = true, silent = true, grid = { 0.6, 0.7, 0.8 }, grid_labels = { [3] = "VII" } })
  TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(true), true)
  TestRunner:assertEqual(XrayAuto.currentLadderStep().target, 0.7)
  TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(true), true)
  TestRunner:assertEqual(XrayAuto.currentLadderStep().target, 0.8)
  TestRunner:assertEqual(XrayAuto.ladderBuild().labels[1], "VII", "with its chapter")
  TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(true), false, "the grid's end")
  -- What the model refused at the start is counted by itself: those requests are paid for
  XrayAuto.beginLadderBuild("/books/a.pdf", { 0.05, 0.1, 0.15, 0.2, 0.25, 0.3 })
  XrayAuto.skipFrontMatterStep(true)
  for i = 1, XrayAuto.FRONT_MATTER_SKIPS do
    TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(), true, "paid skip " .. i)
  end
  TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(), false, "three")
  XrayAuto.endLadderBuild()
end)

TestRunner:test("skipFrontMatterStep (B353): a chain that shrinks to one step still reads as a chain", function()
  -- Rebuild as you read at 4%: a checkpoint at your position and one ahead;
  -- the first held only front matter
  XrayAuto.beginLadderBuild("/books/a.epub", { 0.038, 0.1 }, nil, { rebuild = true })
  TestRunner:assertEqual(XrayAuto.ladderBuild().single_step, nil, "planned as a chain")
  TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(), true, "skipped")
  TestRunner:assertEqual(XrayAuto.ladderBuild().total, 1, "one step left")
  TestRunner:assertEqual(XrayAuto.ladderBuild().single_step, nil,
    "still a chain (its end notice is not \"X-Ray ready.\" with nothing installed)")
  XrayAuto.beginLadderBuild("/books/a.epub", { 0.1 }, nil, { grid = { 0.1, 0.2 } })
  TestRunner:assertEqual(XrayAuto.ladderBuild().single_step, true, "planned as one request")
  TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(), true, "takes the next grid point")
  TestRunner:assertEqual(XrayAuto.ladderBuild().single_step, true, "and stays one request")
  XrayAuto.beginLadderBuild("/books/a.epub", { 0.1 }, nil, { intro = true })
  TestRunner:assertEqual(XrayAuto.ladderBuild().single_step, nil, "an introduction + one checkpoint is a chain")
  XrayAuto.endLadderBuild()
  -- Every surface words the build by its planned kind, never by the steps left
  local here = debug.getinfo(1, "S").source:match("@?(.*)")
  local plugin_dir = here:match("(.+)/tests/unit/[^/]+$") or "."
  for _idx, rel in ipairs({ "main.lua", "koassistant/ui/dialogs.lua" }) do
    local f = assert(io.open(plugin_dir .. "/" .. rel, "r"))
    local src = f:read("*a")
    f:close()
    TestRunner:assertEqual(src:find("%.total == 1"), nil, rel .. ": a build's kind read from its steps left")
  end
end)

TestRunner:test("B001: the dedup ask waits for a running checkpoint build (source guard)", function()
  local here = debug.getinfo(1, "S").source:match("@?(.*)")
  local plugin_dir = here:match("(.+)/tests/unit/[^/]+$") or "."
  local f = assert(io.open(plugin_dir .. "/main.lua", "r"))
  local main = f:read("*a")
  f:close()
  local body = main:match("function AskGPT:maybeOfferDedupAsk%(file, opts%)(.-)\nend\n")
  TestRunner:assertTrue(body, "the ask found")
  local gate = body:find("build.dedup_pending = true", 1, true)
  local stamp = body:find("ActionCache.addDedupOfferedPairs(file, fresh)", 1, true)
  TestRunner:assertTrue(gate and stamp and gate < stamp, "deferred before any pair is stamped")
  TestRunner:assertTrue(main:find("if cur.dedup_pending then", 1, true), "a finished build asks once")
end)

TestRunner:test("B359: a paused automatic build keeps Update to and Rebuild in the popup (source guard)", function()
  local here = debug.getinfo(1, "S").source:match("@?(.*)")
  local plugin_dir = here:match("(.+)/tests/unit/[^/]+$") or "."
  local f = assert(io.open(plugin_dir .. "/main.lua", "r"))
  local main = f:read("*a")
  f:close()
  -- (the paused row and Resume are the shared builder's, xray_rows.lua
  -- buildRows; the popup places them)
  local paused = main:find("      if br.paused then\n        table.insert(buttons, br.paused)\n"
    .. "      elseif br.resume then\n        table.insert(buttons, br.resume)\n      end\n", 1, true)
  -- The authoring rows sit at the paused branch's own level, after it closes
  local rows = main:find("\n      local a_mode, a_base = self:_xrayAuthoringMode(sx_file)\n", 1, true)
  TestRunner:assertTrue(paused and rows and paused < rows, "the authoring rows follow the paused branch, outside it")
end)

TestRunner:test("B361: a rebuild's introduction skips front matter like a create's", function()
  -- Rebuild as you read at 4%: introduction + a checkpoint at your position +
  -- one ahead; the first two slices hold only front matter
  XrayAuto.beginLadderBuild("/books/a.epub", { 0.038, 0.1 }, nil,
    { intro = true, rebuild = true, grid = { 0.038, 0.1, 0.2, 0.3 } })
  TestRunner:assertEqual(XrayAuto.ladderBuild().total, 3, "introduction + two checkpoints")
  TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(), true, "4% was front matter")
  TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(), true, "10% too")
  local step = XrayAuto.currentLadderStep()
  TestRunner:assertEqual(step.intro, true, "the introduction still comes first")
  TestRunner:assertEqual(step.target, 0.2, "reading the first slice with the story in it")
  TestRunner:assertEqual(XrayAuto.ladderBuild().single_step, nil, "still a chain")
  XrayAuto.endLadderBuild()
end)

TestRunner:test("wantsIntro (B664): an introduction only where there is nothing else to open", function()
  -- the first checkpoint ahead of the reader, whose X-Ray follows their place
  TestRunner:assertEqual(XrayAuto.wantsIntro(0.1, 0.02, true), true, "at the start of a book")
  TestRunner:assertEqual(XrayAuto.wantsIntro(0.1, 0, true), true, "on the first page")
  TestRunner:assertEqual(XrayAuto.wantsIntro(0.1, nil, true), true, "a place that is not known")
  -- the first checkpoint at the reader's place or before it: theirs at once
  TestRunner:assertEqual(XrayAuto.wantsIntro(0.28, 0.28, true), false, "a first checkpoint at the reader's page")
  TestRunner:assertEqual(XrayAuto.wantsIntro(0.1, 0.5, true), false, "half through the book")
  -- as near as an install takes for reached
  TestRunner:assertEqual(XrayAuto.wantsIntro(0.5 + XrayAuto.PROMOTE_TOLERANCE, 0.5, true), false, "a hair ahead")
  -- spoiler protection off: the first checkpoint shows at once wherever it ends
  TestRunner:assertEqual(XrayAuto.wantsIntro(0.1, 0.02, false), false, "newest first")
  TestRunner:assertEqual(XrayAuto.wantsIntro(nil, 0.02, true), false, "no plan, no introduction")
end)

TestRunner:test("introAfterSkip (B664): a skip that leaves the reader nothing to open brings the introduction back", function()
  -- Rebuild at 4%: a checkpoint at the reader's place and one ahead, no introduction planned.
  -- The first held only front matter, so the next would replace the old X-Ray and lie ahead (B361)
  XrayAuto.beginLadderBuild("/books/a.epub", { 0.038, 0.1 }, nil,
    { rebuild = true, grid = { 0.038, 0.1, 0.2, 0.3 } })
  local b = XrayAuto.ladderBuild()
  TestRunner:assertEqual(b.total, 2, "planned: two requests")
  TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(), true, "4% was front matter")
  XrayAuto.introAfterSkip(0.038, true)
  local step = XrayAuto.currentLadderStep()
  TestRunner:assertEqual(step.intro, true, "the introduction comes first now")
  TestRunner:assertEqual(step.target, 0.1, "read from the next slice")
  TestRunner:assertEqual(b.total, 2, "as many steps as were announced")
  TestRunner:assertEqual(b.single_step, nil, "a chain")
  -- a second skip adds no second one
  TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(), true, "10% was front matter too")
  XrayAuto.introAfterSkip(0.038, true)
  TestRunner:assertEqual(b.total, 2, "the introduction reads the next slice, and is one step")
  TestRunner:assertEqual(XrayAuto.currentLadderStep().intro, true, "still first")
  XrayAuto.completeIntro()
  TestRunner:assertEqual(XrayAuto.currentLadderStep().target, 0.2, "then the checkpoint")
  TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(), true, "the checkpoint built nothing")
  XrayAuto.introAfterSkip(0.038, true)
  TestRunner:assertEqual(XrayAuto.currentLadderStep().intro, nil, "one introduction a build")

  -- what is left still begins at the reader's place or before it: none
  XrayAuto.beginLadderBuild("/books/a.epub", { 0.1, 0.2, 0.3 })
  TestRunner:assertEqual(XrayAuto.skipFrontMatterStep(), true, "skipped")
  XrayAuto.introAfterSkip(0.28, true)
  TestRunner:assertEqual(XrayAuto.currentLadderStep().intro, nil, "20% is theirs at once")
  -- protection off: none
  XrayAuto.beginLadderBuild("/books/a.epub", { 0.038, 0.1 })
  XrayAuto.skipFrontMatterStep()
  XrayAuto.introAfterSkip(0.038, false)
  TestRunner:assertEqual(XrayAuto.currentLadderStep().intro, nil, "10% shows as soon as it is built")
  -- the book has one from an earlier try: none
  XrayAuto.beginLadderBuild("/books/a.epub", { 0.038, 0.1 }, nil, { has_intro = true })
  TestRunner:assertEqual(XrayAuto.ladderBuild().total, 2, "one that is there is no step")
  XrayAuto.skipFrontMatterStep()
  XrayAuto.introAfterSkip(0.038, true)
  TestRunner:assertEqual(XrayAuto.currentLadderStep().intro, nil, "it is there already")
  XrayAuto.endLadderBuild()
  XrayAuto.introAfterSkip(0.038, true)
  TestRunner:assertEqual(XrayAuto.ladderBuild(), nil, "no build, nothing")
end)

TestRunner:test("B361: a rebuild plans the introduction like a create, which swaps in first (source guard)", function()
  local here = debug.getinfo(1, "S").source:match("@?(.*)")
  local plugin_dir = here:match("(.+)/tests/unit/[^/]+$") or "."
  local function src(rel)
    local f = assert(io.open(plugin_dir .. "/" .. rel, "r"))
    local s = f:read("*a")
    f:close()
    return s
  end
  local main, dialogs = src("main.lua"), src("koassistant/ui/dialogs.lua")
  -- Every planner agrees, or a confirm's count and the build differ by one
  TestRunner:assertTrue(main:find("if chain_rebuild then\n    resume, has_intro = false, false\n  end", 1, true),
    "the checkpoint build: a rebuild's intro is its own")
  -- (that the counts agree is tapped through in tests/scenarios/s38_xray_introduction.lua)
  local _planners, planners = main:gsub("XrayAuto%.wantsIntro%(rungs%[1%]", "")
  TestRunner:assertEqual(planners, 3, "the build, the automatic engine and the as-I-read confirm ask the one rule")
  local form = main:match("local function planIntroStep%(%)(.-)\n  end\n")
  TestRunner:assertTrue(form, "the form's count found")
  local pos = form:find('if cr.coverage == "position" then return false end', 1, true)
  local reb = form:find('if not pickIsRebuild() and (mode == "extend" or has_intro_rung) then return false end', 1, true)
  local rule = form:find("XrayAuto.wantsIntro(rungsFor()[1], decimal,", 1, true)
  TestRunner:assertTrue(pos and reb and rule and pos < reb and reb < rule,
    "the form: a rebuild may plan one, except to your position")
  -- The step runs it over the old lineage, and its save is the swap
  TestRunner:assertTrue(main:find("if is_intro and not (build.rebuild and not build.rebuild_swapped) then", 1, true),
    "a rebuild's intro is not skipped for the old X-Ray")
  TestRunner:assertTrue(dialogs:find("if xa_build and xa_build.rebuild and not xa_build.rebuild_swapped\n%s*and cache_answer then"),
    "the first saved part swaps, the intro included")
  -- With automatic building on nothing is resumed by hand: it builds on as you read
  -- (the rule itself: XrayAuto.manualResumeOffered, tested below)
  -- (the row is the shared builder's since B758: koassistant/xray/xray_rows.lua buildRows)
  TestRunner:assertTrue(src("koassistant/xray/xray_rows.lua"):find(
    "if XrayAuto.manualResumeOffered({ auto_on = auto_on, rungs = rungs,", 1, true),
    "the Resume row waits for automatic building to be off")
end)

TestRunner:test("B897: a step that failed for the network waits for the connection, never the fixed minute", function()
  -- The request's own words for a server it never got to: a name that did not
  -- resolve (the connection still coming up) was read as "other" and stopped
  -- the build at once
  for _i, err in ipairs({
      "Cannot reach https://api.example.com/v1/messages: host or service not provided, or not known",
      "Cannot reach https://api.example.com/v1/messages: Temporary failure in name resolution",
      "Cannot reach http://192.168.1.20:11434/api/chat: No route to host",
      "Cannot reach https://api.example.com/v1/messages: closed",
      "custom_x/model: Cannot reach https://api.example.com/v1/messages: Network is unreachable",
      "Connection error: connection refused" }) do
    local kind, transient = XrayAuto.classifyStopReason(err)
    TestRunner:assertEqual(kind, "network", err)
    TestRunner:assertEqual(transient, true, "a wait heals it")
  end
  -- A connect that timed out stays a timeout, and a server's own refusal its own kind
  TestRunner:assertEqual((XrayAuto.classifyStopReason("Cannot reach https://api.example.com/v1/messages: timeout")),
    "timeout", "a timeout is named as one")
  TestRunner:assertEqual((XrayAuto.classifyStopReason("gemini/x: HTTP 503: The model is overloaded")), "overloaded",
    "the provider's own refusal is not the network")
  -- The waits: short, then a look for the connection; the tries per step are
  -- the budget every kind of failure shares
  TestRunner:assertEqual(XrayAuto.networkRetryWait(0), 10, "the first failure: ten seconds")
  TestRunner:assertEqual(XrayAuto.networkRetryWait(1), 30, "the second: thirty")
  TestRunner:assertEqual(XrayAuto.networkRetryWait(XrayAuto.STEP_RETRIES), nil, "then the step stops")
  TestRunner:assertTrue(XrayAuto.networkRetryWait(0) < XrayAuto.RETRY_DELAY_S, "shorter than the fixed minute")
  -- The looks: a minute of quick ones, then slow ones, ten minutes in all
  TestRunner:assertEqual(XrayAuto.nextNetworkPoll(0), 5, "at first every five seconds")
  TestRunner:assertEqual(XrayAuto.nextNetworkPoll(XrayAuto.NET_POLL_FAST_N - 1), 5, "for a minute")
  TestRunner:assertEqual(XrayAuto.nextNetworkPoll(XrayAuto.NET_POLL_FAST_N), 30, "then every thirty")
  TestRunner:assertEqual(XrayAuto.nextNetworkPoll(XrayAuto.NET_POLL_MAX_N), nil, "then the build stops")
  local total = 0
  for looks = 0, XrayAuto.NET_POLL_MAX_N - 1 do total = total + XrayAuto.nextNetworkPoll(looks) end
  TestRunner:assertEqual(total, 600, "ten minutes of looks")
end)

TestRunner:test("B897: the step runner's door and its failure path wait for the connection (source guard)", function()
  local here = debug.getinfo(1, "S").source:match("@?(.*)")
  local plugin_dir = here:match("(.+)/tests/unit/[^/]+$") or "."
  local f = assert(io.open(plugin_dir .. "/main.lua", "r"))
  local main = f:read("*a")
  f:close()
  local step = main:match("\nfunction AskGPT:_fireXrayLadderRung%(%)\n(.-)\nend\n")
  TestRunner:assertTrue(step, "the step runner found")
  -- Before anything is built or sent: Wi-Fi on without a connection waits
  local door = step:find("if not NetworkMgr:isConnected() then\n    self:_waitXrayBuildForNetwork(XrayAuto.NET_POLL_FAST_S)", 1, true)
  local sent = step:find("Dialogs.executeActionForResult(", 1, true)
  TestRunner:assertTrue(door and sent and door < sent, "the door stands before the request")
  -- A failure for the network takes the wait before "Model busy" can
  local net = step:find('local net_wait = kind == "network" and not cur.cancel_requested', 1, true)
  local busy = step:find('T(_("Model busy, retrying checkpoint %1 of %2 in %3 s…")', 1, true)
  TestRunner:assertTrue(net and busy and net < busy, "the network's wait is decided first")
  TestRunner:assertTrue(step:find("cur.retried = (cur.retried or 0) + 1\n          logger.dbg(\"KOAssistant: ladder step\", cur.step or cur.idx,\n"
    .. "            \"failed for the network", 1, true), "and counts as a try of the step")
  -- The wait parks the build, and a cancel, a sleep and a look that finds the
  -- connection all end the looking
  local wait = main:match("\nfunction AskGPT:_waitXrayBuildForNetwork%(wait%)\n(.-)\nend\n")
  TestRunner:assertTrue(wait, "the wait found")
  TestRunner:assertTrue(wait:find("XrayAuto.setAwaitingNetwork(true)", 1, true), "parked as a sleep parks it")
  TestRunner:assertTrue(wait:find("if NetworkMgr:isWifiOn() and NetworkMgr:isConnected() and not XrayAuto.isInFlight() then\n"
    .. "      XrayAuto.setAwaitingNetwork(false)", 1, true), "released when the connection is there")
  TestRunner:assertTrue(wait:find("local next_in = XrayAuto.nextNetworkPoll(live.net_looks)", 1, true), "the looks are counted")
  local _n, unscheduled = main:gsub("UIManager:unschedule%(self%._xray_net_watch%)", "")
  TestRunner:assertEqual(unscheduled, 4, "a new wait, a cancel, a sleep and the reader's Resume stop the looking")
  -- The reader's Resume (the build's row under Background tasks) releases the
  -- park only where the build's own looks would, and fires the same step
  local resume = main:match("\nfunction AskGPT:_resumeParkedXrayBuild%(%)\n(.-)\nend\n")
  TestRunner:assertTrue(resume, "the reader's Resume found")
  TestRunner:assertTrue(resume:find("if not (live and live.awaiting_network and not live.cancel_requested) then return end", 1, true),
    "only a parked build that was not cancelled")
  TestRunner:assertTrue(resume:find("if XrayAuto.isInFlight() then return end", 1, true), "never beside a request on its way")
  TestRunner:assertTrue(resume:find("XrayAuto.setAwaitingNetwork(false)", 1, true)
    and resume:find("self:_fireXrayLadderRung()", 1, true), "released, and the step sent")
  -- The reconnect's own send does not come on top: it sends only a build
  -- that is still parked, and nothing beside a request on its way. Its
  -- timer is left alone (it may also carry a single update's re-run).
  TestRunner:assertTrue(not resume:find("_xray_reconnect_fire", 1, true), "the reconnect's timer is left alone")
  local connected = main:match("\nfunction AskGPT:onNetworkConnected%(%)\n(.-)\nend\n")
  TestRunner:assertTrue(connected, "the reconnect found")
  local gate = connected:find("if not NetworkMgr:isWifiOn() or XrayAuto.isInFlight() then return end", 1, true)
  local parked = connected:find("if live and live.awaiting_network and live.file == file then", 1, true)
  TestRunner:assertTrue(gate and parked and gate < parked, "the reconnect sends only what still waits")
  TestRunner:assertTrue(connected:find("elseif self_ref._xray_update_after_sleep == file then\n      self_ref:_resumeSleptXrayUpdate()", 1, true),
    "and a single update's re-run goes through the one function its row's Resume calls")
end)

TestRunner:test("B898: a build has one place to say where it is, and its window is built on the shared parts (source guard)", function()
  local here = debug.getinfo(1, "S").source:match("@?(.*)")
  local plugin_dir = here:match("(.+)/tests/unit/[^/]+$") or "."
  local function src(rel)
    local f = assert(io.open(plugin_dir .. "/" .. rel, "r"))
    local s = f:read("*a")
    f:close()
    return s
  end
  local main, dialogs = src("main.lua"), src("koassistant/ui/dialogs.lua")
  -- Every line of a running build goes through the one function: the step's
  -- start, the retry, the wait for the connection, and the first request's
  -- line that rides to the send
  local step = main:match("\nfunction AskGPT:_fireXrayLadderRung%(%)\n(.-)\nend\n")
  TestRunner:assertTrue(step, "the step runner found")
  TestRunner:assertTrue(not step:find("Notification:new{ text = toast_text }", 1, true)
    and step:find("self:_sayXrayBuildStep(toast_text)", 1, true), "the step's own line")
  TestRunner:assertTrue(step:find('self_ref:_sayXrayBuildStep(cur.single_step and T(_("Model busy, trying again in %1 s…"), retry_in)', 1, true)
    and step:find('or T(_("Model busy, retrying checkpoint %1 of %2 in %3 s…")', 1, true), "the retry's line")
  local wait = main:match("\nfunction AskGPT:_waitXrayBuildForNetwork%(wait%)\n(.-)\nend\n")
  TestRunner:assertTrue(wait and wait:find("self:_sayXrayBuildStep(self:_xrayNoConnectionLine(build),", 1, true),
    "the wait's line")
  TestRunner:assertTrue(dialogs:find("plugin:_sayXrayBuildStep(toast)", 1, true), "the first request's line, at the send")
  -- (when the window opens, and what is said without it: the next test runs it)
  -- Built on the shared status window and the shared tick, never a ticker of its own
  local window = main:match("\nfunction AskGPT:_showXrayBuildWindow%(%)\n(.-)\nend\n")
  TestRunner:assertTrue(window, "the window found")
  TestRunner:assertTrue(window:find('require("koassistant.request.stream_handler").showToolStatusDialog({', 1, true),
    "the status window the picture's wait uses")
  TestRunner:assertTrue(window:find("stop_tick = Waiting.tick(function()", 1, true) and window:find("Waiting.line(", 1, true),
    "the shared tick and waiting line")
  TestRunner:assertTrue(window:find("if not XrayAuto.ladderBuild() then\n      close()\n      return false", 1, true),
    "it closes itself when the build ends")
  -- The window goes away by the one Background button (never a word of its
  -- own for it), and by the title bar's X and the Back key
  TestRunner:assertTrue(window:find("on_hide = close,", 1, true), "the title bar's X and the Back key only take the window away")
  TestRunner:assertTrue(window:find("on_background = function()\n      close()", 1, true), "and so does Background")
  TestRunner:assertTrue(window:find('background_kind = not build.silent and "xray" or nil,', 1, true),
    "whose long-press is the X-Ray's row, never for an automatic build")
  TestRunner:assertTrue(not window:find("hide_text", 1, true) and not main:find('_("Keep reading")', 1, true),
    "no second button for the same act")
  -- Both copies of the popup offer the way back to it: the shared builder
  -- takes the plugin's row (xray_rows.lua buildRows) and each copy places it
  TestRunner:assertTrue(src("koassistant/xray/xray_rows.lua"):find("out.window = plugin:_xrayBuildWindowRow(pre)", 1, true),
    "the builder's row is the plugin's own")
  TestRunner:assertTrue(main:find("if nc_br.window then table.insert(buttons, nc_br.window) end", 1, true)
    and main:find("if br.window then table.insert(buttons, br.window) end", 1, true), "both popups' rows")
  -- The status window: where the work goes on without it, Back and the title bar's X hide, and Stop keeps its own id
  local stream = src("koassistant/request/stream_handler.lua")
  TestRunner:assertTrue(stream:find('id = opts.on_hide and "stop" or "close",', 1, true), "Stop is not the Back key's button then")
  TestRunner:assertTrue(stream:find('end, window_height, "plain", opts.on_hide or stop)', 1, true), "nor the title bar's")
  TestRunner:assertTrue(stream:find("dialog.onCloseDialog = function()\n            opts.on_hide()", 1, true),
    "the Back key reaches the caller (no button is named close then)")
  TestRunner:assertTrue(not stream:find("hide_text", 1, true), "the status window builds no hide button of its own")
end)

TestRunner:test("B898, B1089: what a build says at its steps: its window, one line behind the page, or a notice", function()
  local here = debug.getinfo(1, "S").source:match("@?(.*)")
  local plugin_dir = here:match("(.+)/tests/unit/[^/]+$") or "."
  local f = assert(io.open(plugin_dir .. "/main.lua", "r"))
  local body = f:read("*a"):match("\nfunction AskGPT:_sayXrayBuildStep%(text, quiet%)\n(.-)\nend\n")
  f:close()
  TestRunner:assertTrue(body, "the one place found")
  local build, said
  local env = setmetatable({
    require = function(name)
      if name == "koassistant.xray.xray_auto" then return { ladderBuild = function() return build end } end
      return require(name)
    end,
    UIManager = { show = function(_self, w) said[#said + 1] = "notice: " .. w.text end },
    Notification = { new = function(_self, o) return o end },
  }, { __index = _G })
  local say = assert(load("return function(self, text, quiet)\n" .. body .. "\nend", "say", "t", env))()
  -- a build and the plugin around it; steps(...) = what is said of these lines
  local function steps(b, ...)
    build, said = b, {}
    local plugin = {
      _showXrayBuildWindow = function(self) said[#said + 1] = "window" self._xray_build_window = {} end,
      _syncXrayBuildTask = function()
        build.task = build.task or { sentAway = function() said[#said + 1] = "you will be told" end }
      end,
    }
    for _i, line in ipairs({ ... }) do
      if type(line) == "function" then line(plugin) else say(plugin, line) end
    end
    return table.concat(said, " | ")
  end
  local function away(plugin) plugin._xray_build_window = nil end
  local function offline(on) return function() build.awaiting_network = on or nil end end

  TestRunner:assertEqual(steps({}, "1 of 3", "2 of 3", "3 of 3"), "window", "Build: its window, and nothing over it")
  TestRunner:assertEqual(steps({}, "1 of 3", away, "2 of 3", "3 of 3"), "window",
    "sent behind the page it is quiet: 40 steps were 40 notices")
  TestRunner:assertEqual(steps({}, "1 of 3", away, "2 of 3", offline(true), "no connection", offline(false), "2 of 3"),
    "window | notice: no connection", "but for the wait for the connection")
  TestRunner:assertEqual(build.status_text, "2 of 3", "its line is kept for the window")
  TestRunner:assertEqual(steps({ behind = true }, "1 of 3", "2 of 3", "3 of 3"), "you will be told",
    "Build in background: no window, the one line every run sent behind the page has")
  TestRunner:assertEqual(steps({ behind = true }, offline(true), "no connection", offline(false), "1 of 3", "2 of 3"),
    "notice: no connection | you will be told", "started with no connection, it says so first")
  TestRunner:assertEqual(steps({ single_step = true }, "in the background"), "notice: in the background", "one request: a notice")
  TestRunner:assertEqual(steps({ silent = true }, "1 of 3", "2 of 3"), "notice: 1 of 3 | notice: 2 of 3",
    "an automatic build, once the reader turned its notices on")
  build, said = { silent = true }, {}
  say({}, "1 of 3", true)
  TestRunner:assertEqual(#said, 0, "and kept only, when they are off")
end)

TestRunner:test("B929: the version a book that follows its reader shows (rungAtPosition)", function()
  local ladder = {
    { progress_decimal = 0, result = "i", intro = true, timestamp = 1 },
    { progress_decimal = 0.28, result = "a", timestamp = 2 },
    { progress_decimal = 0.67, result = "b", timestamp = 3 },
    { progress_decimal = 1.0, result = "c", timestamp = 4 },
  }
  local function at(l, pos)
    local r = XrayAuto.rungAtPosition(l, pos)
    return r and r.timestamp
  end
  TestRunner:assertEqual(at(ladder, 0.36), 2, "between two checkpoints: the one behind the reader")
  TestRunner:assertEqual(at(ladder, 0.67), 3, "at a checkpoint: that one")
  TestRunner:assertEqual(at(ladder, 0.6699), 3, "a hair before it: still that one (the install's own tolerance)")
  TestRunner:assertEqual(at(ladder, 0.99), 3, "never one ahead of the reader")
  TestRunner:assertEqual(at(ladder, 1.0), 4, "at the end: the last")
  TestRunner:assertEqual(at(ladder, 0.05), 1, "before the first checkpoint: the introduction")
  TestRunner:assertEqual(at({ ladder[2], ladder[3] }, 0.05), nil, "no introduction built: nothing to go back to")
  TestRunner:assertEqual(at({ { progress_decimal = 0, intro = true, timestamp = 9 }, ladder[2] }, 0.05), nil,
    "an introduction with no text is no version")
  TestRunner:assertEqual(at({ { progress_decimal = 1.0, result = "w", full_document = true, timestamp = 7 } }, 1.0), nil,
    "a whole-book X-Ray is never a checkpoint to go back to")
  TestRunner:assertEqual(at(ladder, nil), nil, "no position: nothing")
  TestRunner:assertEqual(at(nil, 0.5), nil, "no ladder: nothing")
end)

TestRunner:test("B929: Follow my position brings an X-Ray installed ahead back; one installed by hand stays", function()
  local here = debug.getinfo(1, "S").source:match("@?(.*)")
  local plugin_dir = here:match("(.+)/tests/unit/[^/]+$") or "."
  local function src(rel)
    local f = assert(io.open(plugin_dir .. "/" .. rel, "r"))
    local s = f:read("*a")
    f:close()
    return s
  end
  local main = src("main.lua")
  local fire = main:match("\nfunction AskGPT:_fireXrayLadderPromotion%(opts%)\n(.-)\nend\n")
  TestRunner:assertTrue(fire, "the install rule found")
  -- The rule's own condition, cut from the source and asked each case
  local cond = fire:match("\n  if (%(posture == \"track\" or hold%) and live and live%.result and live%.posture_promoted.-) then\n")
  TestRunner:assertTrue(cond, "the condition that sends an X-Ray back found")
  local goes_back = assert(load("local posture, hold, live, live_p, decimal, XrayAuto = ...; return "
    .. cond:gsub("\n", " "), "goes_back"))
  local function case(posture, hold, live, decimal)
    return goes_back(posture, hold, live, live and live.progress_decimal or 0, decimal, XrayAuto) and true or false
  end
  local ahead = { result = "x", progress_decimal = 1.0, posture_promoted = true }
  local by_hand = { result = "x", progress_decimal = 1.0 }
  TestRunner:assertEqual(case("full", true, ahead, 0.36), true,
    "protection off, Follow my position picked, the newest was installed ahead: back")
  TestRunner:assertEqual(case("full", false, ahead, 0.36), false, "Newest first: the newest stays")
  TestRunner:assertEqual(case("full", true, by_hand, 0.36), false, "a version the reader installed by hand stays")
  TestRunner:assertEqual(case("track", false, ahead, 0.36), true, "spoiler protection back on: back, as before")
  TestRunner:assertEqual(case("track", false, by_hand, 0.36), false, "and a hand install stays there too")
  TestRunner:assertEqual(case("full", true, ahead, 1.0), false, "a reader who is there: nothing to do")
  TestRunner:assertEqual(case("full", true, nil, 0.36), false, "no X-Ray installed: nothing to do")
  -- It goes back to the version at the reader's place, with a notice of its own
  TestRunner:assertTrue(fire:find("local back = XrayAuto.rungAtPosition(ladder, decimal)", 1, true),
    "the checkpoint behind the reader, or the introduction")
  TestRunner:assertTrue(fire:find('hold and T(_("X-Ray back to your position (%1%). Newer versions are kept."), back_pct)', 1, true),
    "the pick's own notice")
  TestRunner:assertTrue(fire:find('back.intro and _("X-Ray back to its introduction. Newer versions are kept.")', 1, true),
    "and the introduction's")
  -- The hold is true only with spoiler protection off (the rule reads it so)
  TestRunner:assertTrue(fire:find('local hold = posture == "full"\n    and require("koassistant.books.book_settings").xrayPromotionHold(self.ui.doc_settings)', 1, true),
    "the hold is the pick under protection off")
  -- The pick itself asks the rule at once (the door), for the open book
  local book_settings = src("koassistant/books/book_settings.lua")
  local pick = book_settings:match("local function pickHold%(on%)\n(.-)\n            end\n")
  TestRunner:assertTrue(pick and pick:find("plugin:_scheduleXrayLadderPromotion()", 1, true),
    "the pick re-evaluates the installed version at once")
  -- One line on a 6 inch screen (KOReader cuts a notice at the screen's edge)
  TestRunner:assertTrue(#"X-Ray back to your position (99%). Newer versions are kept." <= 60, "the notice is one line")
  TestRunner:assertTrue(#"X-Ray back to its introduction. Newer versions are kept." <= 60, "the introduction's too")
  -- The X-Ray's other notices with a reason in them: each is in the code as written here, and one line
  for _idx, notice in ipairs({
    { 'T(_("X-Ray back to %1% (spoiler protection is on)"), back_pct)', "X-Ray back to 99% (spoiler protection is on)" },
    { 'T(_("X-Ray switched to %1% (spoiler protection is off)"), pct)', "X-Ray switched to 100% (spoiler protection is off)" },
    { 'T(_("X-Ray back to %1%, now following your position"),', "X-Ray back to 99%, now following your position" },
    { '_("Checkpoint spacing: recommended (every %1%)")', "Checkpoint spacing: recommended (every 2.5%)" },
    { 'T(_("X-Ray switched to the checkpoint at %1%"), pct)', "X-Ray switched to the checkpoint at 100%" },
    { 'T(_("Switched to the version at %1%"),', "Switched to the version at 100%" },
    { '_("Switched to this version")', "Switched to this version" },
    { '_("Version deleted, X-Ray switched back")', "Version deleted, X-Ray switched back" },
    { '_("Version deleted")', "Version deleted" },
    { '_("X-Ray build cancelled.")', "X-Ray build cancelled." },
    { '_("Remembered: they are not the same")', "Remembered: they are not the same", "koassistant/xray/xray_dedup.lua" },
    { '_("Remembered: they are not the same")', "Remembered: they are not the same", "koassistant/xray/xray_browser.lua" },
    { '_("Not saved: made from a version beyond your position.")', "Not saved: made from a version beyond your position.",
      "koassistant/xray/xray_browser.lua" },
    { '_("No mentions in this chapter.")', "No mentions in this chapter.", "koassistant/xray/xray_browser.lua" },
    { '_("Linked. The entry now has what other books say.")', "Linked. The entry now has what other books say.",
      "koassistant/xray/xray_browser.lua" },
    { '_("Linked. They are one entry now.")', "Linked. They are one entry now.", "koassistant/xray/xray_browser.lua" },
    { '_("Your position is outside the active hidden flow")', "Your position is outside the active hidden flow",
      "koassistant/xray/xray_browser.lua" },
  }) do
    TestRunner:assertTrue(src(notice[3] or "main.lua"):find(notice[1], 1, true), "the notice is there: " .. notice[2])
    TestRunner:assertTrue(#notice[2] <= 52, "and is one line: " .. notice[2])
  end
end)

TestRunner:test("B896: the Resume row is offered at once after a cancel, in both copies of the popup", function()
  local stop = { kind = "cancelled", goal = 1.0 }
  -- A chain with checkpoints built, short of the end: offered, whatever the
  -- session's pause says (a cancel used to hide it until the book was reopened)
  XrayAuto.suppressAuto("/books/c.epub")
  TestRunner:assertEqual(XrayAuto.manualResumeOffered({ rungs = 3, highest = 0.3, stop = stop }), true,
    "cancelled with checkpoints built: Resume at once")
  XrayAuto.clearAutoSuppression("/books/c.epub")
  TestRunner:assertEqual(XrayAuto.manualResumeOffered({ rungs = 3, highest = 0.3 }), true,
    "no stop on record (a new session): continue to the end")
  -- With automatic building on the paused row is the door, never a second one
  TestRunner:assertEqual(XrayAuto.manualResumeOffered({ auto_on = true, rungs = 3, highest = 0.3, stop = stop }),
    false, "automatic building on: no manual row")
  TestRunner:assertEqual(XrayAuto.manualResumeOffered({ rungs = 0, highest = nil, stop = stop }), false,
    "nothing built: nothing to resume")
  TestRunner:assertEqual(XrayAuto.manualResumeOffered({ rungs = 10, highest = 1.0, stop = stop }), false,
    "built to the end")
  TestRunner:assertEqual(XrayAuto.manualResumeOffered({ rungs = 5, highest = 0.5, goal = 0.5, stop = stop }),
    false, "built to the book's own goal")
  TestRunner:assertEqual(XrayAuto.manualResumeOffered({ rungs = 5, highest = 0.3, goal = 0.5, stop = stop }),
    true, "short of the goal")
  TestRunner:assertEqual(XrayAuto.manualResumeOffered({ rungs = 2, highest = 0.2,
    stop = { kind = "nothing_built" } }), false, "a stop the same plan cannot get past")
  -- Both copies of the popup ask the one function, and neither adds the pause to it
  local here = debug.getinfo(1, "S").source:match("@?(.*)")
  local plugin_dir = here:match("(.+)/tests/unit/[^/]+$") or "."
  local f = assert(io.open(plugin_dir .. "/main.lua", "r"))
  local main = f:read("*a")
  f:close()
  -- (since B758 both copies, and the browser's menu, place the row of ONE
  -- builder, koassistant/xray/xray_rows.lua buildRows)
  local fr = assert(io.open(plugin_dir .. "/koassistant/xray/xray_rows.lua", "r"))
  local rows_src = fr:read("*a")
  fr:close()
  local function asksIn(text)
    local n = 0
    for _at in text:gmatch("manualResumeOffered%(") do n = n + 1 end
    return n
  end
  TestRunner:assertEqual(asksIn(rows_src), 1, "the builder's row")
  TestRunner:assertEqual(asksIn(main), 1, "and the cancel's notice")
  TestRunner:assertTrue(not rows_src:find("not XrayAuto.isAutoSuppressed", 1, true)
    and not main:find("not XrayAuto.isAutoSuppressed(sx_file)", 1, true),
    "nothing hides the row behind the cancel's pause")
  -- The cancel's notice names the popup's Resume only where the popup will hold one
  local cancel = main:match("function AskGPT:_cancelXrayLadderBuild%(%)(.-)\nend\n")
  TestRunner:assertTrue(cancel, "the cancel found")
  TestRunner:assertTrue(cancel:find('text = way_back and _("Build cancelled. Resume from the X-Ray\'s menu.")', 1, true),
    "the way back is named only when there is one")
end)

TestRunner:test("a tap outside the spacing picker is Back: the form comes back (source guard)", function()
  local here = debug.getinfo(1, "S").source:match("@?(.*)")
  local plugin_dir = here:match("(.+)/tests/unit/[^/]+$") or "."
  local f = assert(io.open(plugin_dir .. "/main.lua", "r"))
  local main = f:read("*a")
  f:close()
  local body = main:match("function AskGPT:_showXraySpacingPicker%(opts%)(.-)\nend\n")
  TestRunner:assertTrue(body, "spacing picker found")
  TestRunner:assertTrue(body:find("tap_close_callback = function()\n      if opts.on_back then opts.on_back() end",
    1, true), "tap outside runs on_back")
end)

TestRunner:test("B362: a checkpoint cut off at its length limit stops with the reason named", function()
  local kind, transient = XrayAuto.classifyStopReason("answer cut off at the length limit")
  TestRunner:assertEqual(kind, "cut_off", "named")
  TestRunner:assertEqual(transient, false, "never retried: the same step cuts off again")
  local here = debug.getinfo(1, "S").source:match("@?(.*)")
  local plugin_dir = here:match("(.+)/tests/unit/[^/]+$") or "."
  local f = assert(io.open(plugin_dir .. "/main.lua", "r"))
  local main = f:read("*a")
  f:close()
  -- The step names it from the reply, which keeps the notice under the rendered part
  TestRunner:assertTrue(main:find('or (cut and "answer cut off at the length limit")', 1, true),
    "the step's stop text")
  TestRunner:assertTrue(main:find('if kind == "cut_off" then return _(', 1, true), "the label")
end)

TestRunner:test("B389: a stop keeps its build's goal, and Resume re-plans that build", function()
  -- A to-position build that stops at its only step
  XrayAuto.beginLadderBuild("/books/r.epub", { 0.048 }, nil, { to_position = true })
  local b = XrayAuto.ladderBuild()
  TestRunner:assertEqual(b.to_position, true, "the build knows it runs to the reader's position")
  XrayAuto.endLadderBuild()
  XrayAuto.recordLadderStop("/books/r.epub", { step = 1, total = 1, kind = "network" }, b)
  local stop = XrayAuto.lastLadderStop("/books/r.epub")
  TestRunner:assertEqual(stop.goal, 0.048, "the goal")
  local opts = XrayAuto.resumeOpts(stop)
  TestRunner:assertEqual(opts.target, 0.048, "Resume plans to the same goal, not the whole book")
  TestRunner:assertEqual(opts.to_position, true, "and the same way (no introduction step)")
  -- A bounded chain to a section's end, a pre-swap rebuild
  XrayAuto.beginLadderBuild("/books/r.epub", { 0.1, 0.2, 0.31 }, { [3] = "Part One" }, { rebuild = true })
  b = XrayAuto.ladderBuild()
  XrayAuto.endLadderBuild()
  XrayAuto.recordLadderStop("/books/r.epub", { step = 2, total = 3, kind = "cancelled", rebuild = true }, b)
  opts = XrayAuto.resumeOpts(XrayAuto.lastLadderStop("/books/r.epub"))
  TestRunner:assertEqual(opts.target, 0.31, "the section's end")
  TestRunner:assertEqual(opts.target_label, "Part One", "with its label")
  TestRunner:assertEqual(opts.rebuild, true, "a pre-swap rebuild stays a rebuild")
  -- A one-request build of the whole book
  XrayAuto.beginLadderBuild("/books/r.epub", { 1.0 }, nil, { one_shot = true })
  b = XrayAuto.ladderBuild()
  XrayAuto.endLadderBuild()
  XrayAuto.recordLadderStop("/books/r.epub", { step = 1, total = 1, kind = "timeout" }, b)
  opts = XrayAuto.resumeOpts(XrayAuto.lastLadderStop("/books/r.epub"))
  TestRunner:assertEqual(opts.one_shot, true, "one request again")
  TestRunner:assertEqual(opts.target, nil, "the whole book needs no target")
  TestRunner:assertEqual(opts.book_info, nil, "nothing said about the book's name: the book's own setting")
  -- A build started from a chat window with Send book information off (B1003): off is
  -- `false`, which must reach the steps and the Resume as false, never as nil
  XrayAuto.beginLadderBuild("/books/r.epub", { 0.1, 0.2 }, nil, { book_info = false })
  b = XrayAuto.ladderBuild()
  TestRunner:assertEqual(b.book_info, false, "the build keeps its window's switch")
  XrayAuto.endLadderBuild()
  XrayAuto.recordLadderStop("/books/r.epub", { step = 1, total = 2, kind = "cancelled" }, b)
  opts = XrayAuto.resumeOpts(XrayAuto.lastLadderStop("/books/r.epub"))
  TestRunner:assertEqual(opts.book_info, false, "and so does its Resume")
  -- No stop on record: continue to the end, as before
  TestRunner:assertEqual(next(XrayAuto.resumeOpts(nil)), nil, "no stop: plain continue")
end)

TestRunner:test("B389: no Resume after a stop the same plan cannot get past", function()
  for _i, kind in ipairs({ "nothing_built", "no_text" }) do
    TestRunner:assertEqual(XrayAuto.resumeOpts({ kind = kind, goal = 0.048 }), nil, kind .. ": no Resume")
  end
  for _i, kind in ipairs({ "cut_off", "billing", "network", "cancelled", "step_too_large", "over_limit" }) do
    TestRunner:assertTrue(XrayAuto.resumeOpts({ kind = kind }) ~= nil, kind .. ": Resume stays")
  end
  -- The classifier's kind for the step the model built nothing from is one of them
  TestRunner:assertEqual(XrayAuto.resumeOpts({ kind = (XrayAuto.classifyStopReason("nothing to build from")) }), nil,
    "the real stop kind")
end)

TestRunner:test("B389: every Resume goes through resumeOpts, and every stop records its build (source guard)", function()
  local here = debug.getinfo(1, "S").source:match("@?(.*)")
  local plugin_dir = here:match("(.+)/tests/unit/[^/]+$") or "."
  local f = assert(io.open(plugin_dir .. "/main.lua", "r"))
  local main = f:read("*a")
  f:close()
  -- The notice, and the ONE Resume row both popups and the browser's menu
  -- place (koassistant/xray/xray_rows.lua buildRows, B758)
  TestRunner:assertTrue(main:find("local stop = XrayAuto.lastLadderStop(file)\n  local resume = XrayAuto.resumeOpts(stop)", 1, true),
    "the stop notice")
  local fr = assert(io.open(plugin_dir .. "/koassistant/xray/xray_rows.lua", "r"))
  local rows_src = fr:read("*a")
  fr:close()
  TestRunner:assertTrue(rows_src:find("plugin:_startXrayLadderBuild(XrayAuto.resumeOpts(stop))", 1, true), "the Resume row")
  local _starts, starts = rows_src:gsub("_startXrayLadderBuild%(", "")
  TestRunner:assertEqual(starts, 1, "and no other start among the shared rows")
  TestRunner:assertFalse(main:find("_startXrayLadderBuild%([%w_%s%.]-and { rebuild = true } or nil%)"),
    "no Resume builds its own options")
  -- Every stop record passes the stopping build
  local records, with_build = 0, 0
  for call in main:gmatch("XrayAuto%.recordLadderStop%((.-)%)\n") do
    records = records + 1
    if call:find("}, [%w_]+$") then with_build = with_build + 1 end
  end
  TestRunner:assertTrue(records >= 4, "the stop records are found (" .. records .. ")")
  TestRunner:assertEqual(with_build, records, "each one passes its build")
end)

TestRunner:test("B362: a stop the same step would hit again pauses automatic building", function()
  for _i, err in ipairs({ "answer cut off at the length limit",
      "gemini/x: HTTP 400: insufficient_quota: your credit balance is too low" }) do
    local kind = XrayAuto.classifyStopReason(err)
    TestRunner:assertEqual(XrayAuto.stopPausesAuto(kind), true, kind .. " pauses")
  end
  -- (nothing_built and no_text: every step it could skip to was tried first, so a scan is not
  -- read, asked for and told about again after every cooldown; B956)
  for _i, kind in ipairs({ "cut_off", "too_large", "billing", "step_too_large", "over_limit",
      "nothing_built", "no_text" }) do
    TestRunner:assertEqual(XrayAuto.stopPausesAuto(kind), true, kind .. " pauses")
  end
  -- A wait can heal these, or the reader stopped it themselves
  for _i, kind in ipairs({ "network", "rate_limited", "overloaded", "timeout",
      "bad_json", "other", "cancelled", "interrupted" }) do
    TestRunner:assertEqual(XrayAuto.stopPausesAuto(kind), false, kind .. " does not")
  end
  TestRunner:assertEqual(XrayAuto.stopPausesAuto(nil), false, "no kind")
end)

TestRunner:test("B362: a stop's pause outlives a book close; a cancel's does not", function()
  XrayAuto.suppressAuto("/s", "stopped")
  XrayAuto.suppressAuto("/c")
  TestRunner:assertEqual(XrayAuto.isAutoSuppressed("/s"), true, "stopped: paused")
  TestRunner:assertEqual(XrayAuto.isAutoSuppressed("/c"), true, "cancelled: paused")
  XrayAuto.liftPauseOnClose("/s")
  XrayAuto.liftPauseOnClose("/c")
  TestRunner:assertEqual(XrayAuto.isAutoSuppressed("/s"), true, "the stop's pause stays past the close")
  TestRunner:assertEqual(XrayAuto.isAutoSuppressed("/c"), false, "reopening after a cancel starts fresh")
  XrayAuto.clearAutoSuppression("/s")
  TestRunner:assertEqual(XrayAuto.isAutoSuppressed("/s"), false, "an explicit start lifts either")
  XrayAuto.liftPauseOnClose(nil)
end)

-- The decision itself, cut from main.lua and run against a fake plugin
TestRunner:test("B362: the pause after a stop comes only with automatic building on, for the open book", function()
  local here = debug.getinfo(1, "S").source:match("@?(.*)")
  local plugin_dir = here:match("(.+)/tests/unit/[^/]+$") or "."
  local f = assert(io.open(plugin_dir .. "/main.lua", "r"))
  local main = f:read("*a")
  f:close()
  local body = main:match("\nfunction AskGPT:_pauseXrayAutoAfterStop%(file, kind%)\n(.-)\nend\n")
  TestRunner:assertTrue(body ~= nil, "the decision found")
  local auto_on = true
  local env = setmetatable({ logger = { dbg = function() end } }, { __index = _G })
  local pause = assert(load("return function(self, file, kind)\n" .. body .. "\nend", "pause", "t", env))()
  local function plugin(open_file, paged)
    return { ui = { document = { file = open_file, info = { has_pages = paged } },
        doc_settings = { readSetting = function(_self, key) return key == "koassistant_book_xray_auto" and auto_on and "on" or nil end } },
      settings = { readSetting = function() return {} end } }
  end
  pause(plugin("/p1"), "/p1", "cut_off")
  TestRunner:assertEqual(XrayAuto.isAutoSuppressed("/p1"), true, "automatic building on: paused")
  XrayAuto.liftPauseOnClose("/p1")
  TestRunner:assertEqual(XrayAuto.isAutoSuppressed("/p1"), true, "as a stop, past the close")
  XrayAuto.clearAutoSuppression("/p1")
  pause(plugin("/p1"), "/p1", "network")
  TestRunner:assertEqual(XrayAuto.isAutoSuppressed("/p1"), false, "a stop a wait can heal: no pause")
  pause(plugin("/other"), "/p1", "cut_off")
  TestRunner:assertEqual(XrayAuto.isAutoSuppressed("/p1"), false, "another book open: nothing to pause")
  pause(plugin("/p1", true), "/p1", "no_text")
  TestRunner:assertEqual(XrayAuto.isAutoSuppressed("/p1"), true, "a scan: tried once")
  XrayAuto.clearAutoSuppression("/p1")
  auto_on = false
  pause(plugin("/p1"), "/p1", "cut_off")
  TestRunner:assertEqual(XrayAuto.isAutoSuppressed("/p1"), false,
    "automatic building off: no pause, the manual Resume row stays")
end)

TestRunner:test("B362: both failure stops pause, a close keeps a stop's pause, the row says why (source guard)", function()
  local here = debug.getinfo(1, "S").source:match("@?(.*)")
  local plugin_dir = here:match("(.+)/tests/unit/[^/]+$") or "."
  local f = assert(io.open(plugin_dir .. "/main.lua", "r"))
  local main = f:read("*a")
  f:close()
  TestRunner:assertTrue(main:find('kind = "step_too_large",\n            rebuild = (cur.rebuild and not cur.rebuild_swapped) or nil }, cur)\n'
    .. '          self_ref:_pauseXrayAutoAfterStop(file, "step_too_large")', 1, true), "the large step held for review")
  TestRunner:assertTrue(main:find("          kind = kind,\n          rebuild = (cur.rebuild and not cur.rebuild_swapped) or nil }, cur)\n"
    .. "        self_ref:_pauseXrayAutoAfterStop(file, kind)", 1, true), "every classified stop")
  TestRunner:assertTrue(main:find("XrayAuto.liftPauseOnClose(self.ui.document.file)", 1, true), "the book close")
  -- (both popups' paused row is the shared builder's since B758)
  local fr = assert(io.open(plugin_dir .. "/koassistant/xray/xray_rows.lua", "r"))
  local rows_src = fr:read("*a")
  fr:close()
  TestRunner:assertTrue(rows_src:find("out.paused = row(plugin:_xrayAutoPausedLabel(file), function()", 1, true),
    "the paused row takes its words from the one label")
  TestRunner:assertTrue(main:find('T(_("Resume automatic building (paused: %1)…"), why)', 1, true), "the reason")
end)

TestRunner:test("B956: checkpoints are any open book's, by hand and by themselves", function()
  local epub, pdf = { info = { has_pages = false } }, { info = { has_pages = true } }
  TestRunner:assertEqual(XrayAuto.buildsCheckpoints(epub), true, "an EPUB")
  TestRunner:assertEqual(XrayAuto.buildsCheckpoints(pdf), true, "a PDF")
  TestRunner:assertEqual(XrayAuto.buildsCheckpoints({}), false, "a document that says nothing of itself")
  TestRunner:assertEqual(XrayAuto.buildsCheckpoints(nil), false, "no open book")
  -- the setting and the book together
  local function book(value)
    return { readSetting = function(_self, key) return key == "koassistant_book_xray_auto" and value or nil end }
  end
  local function on(...) local a, b = XrayAuto.automaticOn(...) return tostring(a) .. " " .. tostring(b) end
  TestRunner:assertEqual(on(epub, book("on"), {}), "true true", "on for this book, the first build included")
  TestRunner:assertEqual(on(epub, book(nil), { xray_auto_update = true }), "true false", "on for all books: it goes on with an X-Ray that is there")
  TestRunner:assertEqual(on(epub, book("off"), { xray_auto_update = true }), "false false")
  TestRunner:assertEqual(on(pdf, book("on"), {}), "true true", "a PDF is like an EPUB")
  TestRunner:assertEqual(on(pdf, book(nil), { xray_auto_update = true }), "true false")
  TestRunner:assertEqual(on(pdf, book("off"), { xray_auto_update = true }), "false false")
  TestRunner:assertEqual(on(epub, nil, { xray_auto_update = true }), "false false", "no settings to read")
  TestRunner:assertEqual(on(nil, book("on"), {}), "false false", "no open book")
end)

TestRunner:test("B956: every gate of the build asks the one answer, and none looks at the kind of book itself", function()
  local here = debug.getinfo(1, "S").source:match("@?(.*)")
  local plugin_dir = here:match("(.+)/tests/unit/[^/]+$") or "."
  local function src(name)
    local f = assert(io.open(plugin_dir .. "/" .. name, "r"))
    local s = f:read("*a")
    f:close()
    return s
  end
  local main = src("main.lua")
  local function body(name)
    return assert(main:match("\nfunction AskGPT:" .. name .. "%([^\n]*%)\n(.-)\nend\n"), name)
  end
  for name, asks in pairs({
    _startXrayLadderBuild = "XrayAuto.buildsCheckpoints(self.ui.document)",
    _xrayEstablishmentSteps = "XrayAuto.buildsCheckpoints(self.ui.document)",
    _fireXrayAutoCheckpoints = "XrayAuto.buildsCheckpoints(self.ui.document)",
    _onXrayAutoTurnedOn = ".buildsCheckpoints(self.ui.document)",
    _xrayPanelRows = "if open_here then",
    _showXrayCreationChooser = "XrayAuto.automaticOn(doc, self.ui.doc_settings, features)",
    _refreshXrayAutoState = ".automaticOn(",
    _pauseXrayAutoAfterStop = "XrayAuto.automaticOn(self.ui.document, self.ui.doc_settings, features)",
    _cancelXrayLadderBuild = "XrayAuto.automaticOn(self.ui.document, self.ui.doc_settings,",
    _xrayAutoOnPageUpdate = "state.auto_update ~= true",
    _fireXrayAutoUpdate = "opts.manual",
    _showXrayScopePopup = "",
    _fireXrayLadderRung = "",
    _fireXrayLadderPromotion = "",
  }) do
    local code = body(name)
    TestRunner:assertTrue(code:find(asks, 1, true) ~= nil, name .. " asks " .. asks)
    TestRunner:assertEqual(code:find("has_pages", 1, true), nil, name .. " looks at the kind of book itself")
  end
  local rows = src("koassistant/xray/xray_rows.lua")
  TestRunner:assertEqual(rows:find("has_pages", 1, true), nil, "nor do the rows of the popup and the browser's menu")
  TestRunner:assertTrue(rows:find("XrayAuto.automaticOn(doc, plugin.ui.doc_settings, features)", 1, true) ~= nil)
  -- Every offer of checkpoints beside a request: the size question in the window and behind the
  -- page, and the question about a cut text
  local dialogs = src("koassistant/ui/dialogs.lua")
  local _asks, asks = dialogs:gsub('require%("koassistant%.xray%.xray_auto"%)%.buildsCheckpoints%(ui and ui%.document%)', "")
  TestRunner:assertEqual(asks, 3, "the three offers ask it")
  local _offers, offers = dialogs:gsub("heckpoints instead…", "")
  TestRunner:assertEqual(offers, 3, "and there is no fourth (three buttons' words)")
end)

TestRunner:test("B956: a build of one request that stops says so without steps", function()
  local here = debug.getinfo(1, "S").source:match("@?(.*)")
  local plugin_dir = here:match("(.+)/tests/unit/[^/]+$") or "."
  local f = assert(io.open(plugin_dir .. "/main.lua", "r"))
  local main = f:read("*a")
  f:close()
  local body = assert(main:match("\nfunction AskGPT:_xrayStopText%(build, kind, err%)\n(.-)\nend\n"), "the function")
  local env = { _ = function(s) return s end,
    T = function(s, ...) local a = { ... } return (s:gsub("%%(%d)", function(n) return tostring(a[tonumber(n)]) end)) end }
  local text = assert(load("return function(self, build, kind, err)\n" .. body .. "\nend", "text", "t", env))()
  -- (the kinds that say more than a clause: test_no_xray_words.lua)
  local plugin = { _xrayStopReasonLabel = function(_self, kind) return kind == "timeout" and "request timed out" or nil end,
    _xrayStopDetails = function() end }
  TestRunner:assertEqual(text(plugin, { single_step = true, idx = 1, total = 1 }, "timeout"), "The X-Ray was not built (request timed out).")
  TestRunner:assertEqual(text(plugin, { single_step = true, idx = 1, total = 1 }, "other"), "The X-Ray was not built.")
  -- one that was to bring an X-Ray further: the next checkpoint an automatic build made, or an update in one request
  TestRunner:assertEqual(text(plugin, { single_step = true, goes_on = true, idx = 1, total = 1 }, "timeout"), "The X-Ray was not updated (request timed out).")
  TestRunner:assertEqual(text(plugin, { single_step = true, goes_on = true, idx = 1, total = 1 }, "other"), "The X-Ray was not updated.")
  TestRunner:assertEqual(text(plugin, { goes_on = true, idx = 3, total = 9 }, "other"), "Checkpoint build stopped at 3 of 9.")
  TestRunner:assertEqual(text(plugin, { idx = 3, total = 9 }, "timeout"), "Checkpoint build stopped at 3 of 9 (request timed out).")
  TestRunner:assertEqual(text(plugin, { step = 4, idx = 3, total = 10 }, "other"), "Checkpoint build stopped at 4 of 10.", "an introduction counts")
  -- Both stops take their words from it
  local _shown, shown = main:gsub("_showXrayLadderStop%(file, self_ref:_xrayStopText%(", "")
  TestRunner:assertEqual(shown, 2, "the failed step's notice and the one of a connection that does not come back")
  -- Both starts say whether there is an X-Ray the build goes on from (a rebuild has none)
  XrayAuto.beginLadderBuild("/books/a.epub", { 0.5 }, nil, { goes_on = true })
  TestRunner:assertEqual(XrayAuto.ladderBuild().goes_on, true)
  XrayAuto.beginLadderBuild("/books/a.epub", { 0.5 }, nil, { goes_on = false })
  TestRunner:assertEqual(XrayAuto.ladderBuild().goes_on, nil)
  XrayAuto.endLadderBuild()
  TestRunner:assertTrue(main:find("goes_on = base_progress ~= nil,", 1, true) and main:find("goes_on = plan_base ~= nil,", 1, true), "by hand and by itself")
end)

os.execute(string.format("rm -rf %q", TMP_ROOT))
for _i, name in ipairs(STOOD_IN) do package.loaded[name] = was_loaded[name] end
_G.G_reader_settings = was_settings

local ok = TestRunner:summary()
return ok
