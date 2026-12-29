-- B758: the rows of a build that runs or waits come from ONE builder,
-- koassistant/xray/xray_rows.lua buildRows: the running build's cancel row and
-- the way back to its window, the single background update's cancel row, the
-- paused automatic build's way back, and Resume for a build stopped by hand.
-- The X-Ray popup spelled them twice (with and without an installed X-Ray) and
-- the X-Ray browser's ☰ menu had none of them: it offered Extend… ("Update to…" today) and
-- Rebuild… beside a running build, whose start then only answered "An X-Ray
-- task is already running."
--   * what each state of the engine gives (the engine's real state is driven)
--   * every row is the book's own: another book's build or update gives none
--   * a tap runs the surface's `pre` (close the chrome), then the plugin's
--     one function for it
--   * the popup (both copies) and the browser's menu call the builder and
--     spell none of its rows themselves
--
-- Run: lua tests/unit/test_xray_build_rows.lua  (or lua tests/run_tests.lua --unit)

local plugin_dir
local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end
setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

-- The builder reads the book's checkpoints and the book's settings: both are
-- stand-ins here, taken out again at the end (one Lua process runs every file)
local FILE, OTHER = "/b/orchard.epub", "/b/harbour.epub"
local ladders = {}
local saved_cache = package.loaded["koassistant.artifacts.action_cache"]
local saved_settings = package.loaded["koassistant.books.book_settings"]
package.loaded["koassistant.artifacts.action_cache"] = {
    getXrayLadder = function(file) return ladders[file] or {} end,
    -- (the store's own rule: an introduction is no resume point)
    highestXrayLadderProgress = function(ladder)
        local best
        for _idx, rung in ipairs(ladder or {}) do
            local p = tonumber(rung.progress_decimal)
            if p and not rung.intro and (not best or p > best) then best = p end
        end
        return best
    end,
}
package.loaded["koassistant.books.book_settings"] = {
    KEY_XRAY_GOAL = "goal",
    resolveXrayAuto = function(ds) return ds.auto == true, false end,
}
local XrayAuto = require("koassistant.xray.xray_auto")
local XrayRows = require("koassistant.xray.xray_rows")

-- The plugin as the builder sees it: the open book and the functions a row calls
local function plugin(o)
    o = o or {}
    local log = {}
    local p = { log = log, settings = { readSetting = function() return {} end } }
    if not o.closed then
        p.ui = {
            document = { file = o.open or FILE, info = { has_pages = o.pages or nil } },
            doc_settings = { auto = o.auto or false },
        }
    end
    function p:_cancelXrayLadderBuild() log[#log + 1] = "cancel build" end
    function p:_cancelXrayBackgroundUpdate() log[#log + 1] = "cancel update" end
    function p:_xrayBuildWindowRow(close)
        return {{ text = "Show build progress…", callback = function()
            close()
            log[#log + 1] = "window"
        end }}
    end
    function p:_xrayAutoPausedLabel() return "Resume automatic building (paused)…" end
    function p:_xrayStopReasonLabel(kind)
        return kind == "network" and "connection problem" or nil
    end
    function p:_fireXrayAutoCheckpoints(opts)
        log[#log + 1] = "automatic" .. (opts.explicit and " explicit" or "")
            .. (opts.notify and " notify" or "") .. (opts.rebuild and " rebuild" or "")
    end
    function p:_startXrayLadderBuild(opts)
        log[#log + 1] = "resume" .. (opts.rebuild and " rebuild" or "")
            .. (opts.target and (" to " .. opts.target) or "")
    end
    function p:_openBookDS()
        return { readSetting = function(_self, key) return key == "goal" and o.goal or nil end }
    end
    return p
end
local function rows(p, extra)
    local ctx = { plugin = p, file = FILE, pre = function() p.log[#p.log + 1] = "pre" end,
        retire = function() p.log[#p.log + 1] = "retire" end }
    for k, v in pairs(extra or {}) do ctx[k] = v end
    return XrayRows.buildRows(ctx)
end
local function text(row) return row and row[1].text or nil end
local function tap(row) row[1].callback() end
local function names(out)
    local found = {}
    for _idx, key in ipairs({ "running", "window", "updating", "paused", "resume" }) do
        if out[key] then found[#found + 1] = key end
    end
    return table.concat(found, " ")
end
-- The engine is left as it was found after every case
local function reset()
    XrayAuto.endLadderBuild()
    XrayAuto.endFlight()
    for _idx, file in ipairs({ FILE, OTHER }) do
        XrayAuto.clearAutoSuppression(file)
        -- (a start for the book forgets its last stop)
        XrayAuto.beginLadderBuild(file, { 0.5 })
        XrayAuto.endLadderBuild()
    end
    ladders = {}
end
local function case(name, fn)
    TestRunner:test(name, function()
        reset()
        local ok, err = pcall(fn)
        reset()
        if not ok then error(err, 0) end
    end)
end

print("")
print("  [a build that runs]")

case("nothing runs and nothing waits: no row, and no build to hide anything for", function()
    local out = rows(plugin(), { installed = true })
    TestRunner:assertEqual(names(out), "")
    TestRunner:assertEqual(out.building, false)
end)

case("a checkpoint build: the row names its step and its target, and a tap cancels it", function()
    XrayAuto.beginLadderBuild(FILE, { 0.2, 0.4, 0.6 })
    local p = plugin()
    local out = rows(p, { installed = true })
    TestRunner:assertEqual(out.building, true)
    TestRunner:assertEqual(names(out), "running window", "nothing else beside a running build")
    TestRunner:assertEqual(text(out.running), "Building checkpoints: 1 of 3, to 20%… (tap to cancel)")
    tap(out.running)
    TestRunner:assertEqual(table.concat(p.log, ", "), "pre, cancel build", "the surface closes, then the one cancel")
    -- the second step, and a surface that lists its rows left-aligned
    XrayAuto.advanceLadderBuild()
    out = rows(p, { align = "left" })
    TestRunner:assertEqual(text(out.running), "Building checkpoints: 2 of 3, to 40%… (tap to cancel)")
    TestRunner:assertEqual(out.running[1].align, "left")
    TestRunner:assertEqual(out.window[1].align, "left", "the window's row as well")
end)

case("the way back to the build's window is the plugin's own row", function()
    XrayAuto.beginLadderBuild(FILE, { 0.2, 0.4 })
    local p = plugin()
    local out = rows(p)
    TestRunner:assertEqual(text(out.window), "Show build progress…")
    tap(out.window)
    TestRunner:assertEqual(table.concat(p.log, ", "), "pre, window")
end)

case("one request behind the page is worded as a generation, never as checkpoints", function()
    XrayAuto.beginLadderBuild(FILE, { 0.5 })
    TestRunner:assertEqual(text(rows(plugin()).running), "Building X-Ray to 50% in the background… (tap to cancel)")
end)

case("a build parked by a sleep says what it waits for", function()
    XrayAuto.beginLadderBuild(FILE, { 0.2, 0.4 })
    XrayAuto.setAwaitingNetwork(true)
    TestRunner:assertEqual(text(rows(plugin()).running),
        "Waiting for Wi-Fi to continue the X-Ray build… (tap to cancel)")
end)

case("another book's build gives no row here, and still counts as a build that runs", function()
    XrayAuto.beginLadderBuild(OTHER, { 0.2, 0.4 })
    ladders[FILE] = { { progress_decimal = 0.3 } }
    local out = rows(plugin(), { installed = true })
    TestRunner:assertEqual(names(out), "", "neither its cancel row nor a Resume beside it")
    TestRunner:assertEqual(out.building, true, "the surface hides what cannot start now")
end)

case("no book: only whether a build runs", function()
    XrayAuto.beginLadderBuild(FILE, { 0.2, 0.4 })
    local out = XrayRows.buildRows({ plugin = plugin() })
    TestRunner:assertEqual(names(out), "")
    TestRunner:assertEqual(out.building, true)
    TestRunner:assertEqual(next(XrayRows.buildRows({})), nil, "and nothing at all without the plugin")
end)

print("")
print("  [the single update behind the page]")

case("an update on its way: the row says so, and a tap cancels it through the one function", function()
    XrayAuto.beginFlight(FILE)
    local p = plugin()
    local out = rows(p, { installed = true })
    TestRunner:assertEqual(text(out.updating), "Updating X-Ray in the background… (tap to cancel)")
    TestRunner:assertEqual(out.building, false, "an update is no build: the form rows stay")
    tap(out.updating)
    TestRunner:assertEqual(table.concat(p.log, ", "), "pre, cancel update")
end)

case("another book's update greys out nothing here", function()
    XrayAuto.beginFlight(OTHER)
    TestRunner:assertEqual(names(rows(plugin(), { installed = true })), "")
end)

print("")
print("  [a build that waits]")

case("a paused automatic build: its way back, which lifts the pause and starts the engine by hand", function()
    XrayAuto.suppressAuto(FILE)
    ladders[FILE] = { { progress_decimal = 0.2 }, { progress_decimal = 0.4 } }
    local p = plugin({ auto = true })
    local out = rows(p, { installed = true })
    TestRunner:assertEqual(names(out), "paused", "never a Resume beside it")
    TestRunner:assertEqual(text(out.paused), "Resume automatic building (paused)…")
    tap(out.paused)
    TestRunner:assertEqual(table.concat(p.log, ", "), "pre, retire, automatic explicit notify",
        "the surface closes, the view the build will write over goes, then the start")
    TestRunner:assertEqual(XrayAuto.isAutoSuppressed(FILE), false, "the pause is lifted")
end)

case("a paused rebuild that had replaced nothing yet goes on as a rebuild", function()
    XrayAuto.beginLadderBuild(FILE, { 0.2, 0.4 }, nil, { rebuild = true })
    XrayAuto.recordLadderStop(FILE, { step = 1, total = 2, kind = "cancelled", rebuild = true },
        XrayAuto.ladderBuild())
    XrayAuto.endLadderBuild()
    XrayAuto.suppressAuto(FILE)
    local p = plugin({ auto = true })
    tap(rows(p, { installed = true }).paused)
    TestRunner:assertEqual(p.log[#p.log], "automatic explicit notify rebuild")
end)

case("Resume by hand beside an installed X-Ray: how far the build got, and why it stopped", function()
    ladders[FILE] = { { progress_decimal = 0, intro = true }, { progress_decimal = 0.2 }, { progress_decimal = 0.4 } }
    local p = plugin()
    local out = rows(p, { installed = true })
    TestRunner:assertEqual(names(out), "resume")
    TestRunner:assertEqual(text(out.resume), "Resume building checkpoints (from 40%)…")
    -- a stop with a reason worth a clause, and a goal short of the book's end
    XrayAuto.beginLadderBuild(FILE, { 0.6, 0.7 })
    XrayAuto.recordLadderStop(FILE, { step = 1, total = 2, kind = "network" }, XrayAuto.ladderBuild())
    XrayAuto.endLadderBuild()
    out = rows(p, { installed = true })
    TestRunner:assertEqual(text(out.resume), "Resume building checkpoints (from 40%, stopped: connection problem)…")
    tap(out.resume)
    TestRunner:assertEqual(table.concat(p.log, ", "), "pre, retire, resume to 0.7",
        "the view goes, then the stopped build again, to its own goal")
    -- a surface that closed already (the popup) hands no retire
    local bare = plugin()
    tap(XrayRows.buildRows({ plugin = bare, file = FILE, installed = true }).resume)
    TestRunner:assertEqual(table.concat(bare.log, ", "), "resume to 0.7")
end)

case("Resume with no X-Ray installed yet: how many checkpoints wait", function()
    ladders[FILE] = { { progress_decimal = 0.2 }, { progress_decimal = 0.4 }, { progress_decimal = 0.6 } }
    TestRunner:assertEqual(text(rows(plugin()).resume), "Resume building checkpoints (3 so far)…")
    XrayAuto.beginLadderBuild(FILE, { 0.8 })
    XrayAuto.recordLadderStop(FILE, { step = 1, total = 1, kind = "network" }, XrayAuto.ladderBuild())
    XrayAuto.endLadderBuild()
    TestRunner:assertEqual(text(rows(plugin()).resume),
        "Resume building checkpoints (3 so far, stopped: connection problem)…")
end)

case("a cancel does not hide Resume (B896), and automatic building leaves none to offer (B361)", function()
    ladders[FILE] = { { progress_decimal = 0.2 }, { progress_decimal = 0.4 } }
    -- the reader cancelled: the engine pauses the book, and with automatic
    -- building off the row is there at once
    XrayAuto.suppressAuto(FILE)
    TestRunner:assertEqual(names(rows(plugin(), { installed = true })), "resume")
    -- automatic building on and not paused: it builds on as the reader reads
    XrayAuto.clearAutoSuppression(FILE)
    TestRunner:assertEqual(names(rows(plugin({ auto = true }), { installed = true })), "")
end)

case("what is no build to resume: a version a manual update left, a build at its goal, the book's end", function()
    ladders[FILE] = { { progress_decimal = 0.3, producer = "manual" } }
    TestRunner:assertEqual(names(rows(plugin(), { installed = true })), "", "a lone kept version")
    TestRunner:assertEqual(names(rows(plugin())), "resume", "(with no X-Ray installed every checkpoint counts)")
    ladders[FILE] = { { progress_decimal = 0.2 }, { progress_decimal = 0.5 } }
    TestRunner:assertEqual(names(rows(plugin({ goal = 0.5 }), { installed = true })), "", "the book's own goal is reached")
    TestRunner:assertEqual(names(rows(plugin({ goal = 0.8 }), { installed = true })), "resume")
    ladders[FILE] = { { progress_decimal = 0.5 }, { progress_decimal = 1.0 } }
    TestRunner:assertEqual(names(rows(plugin(), { installed = true })), "", "built to the end")
end)

case("a pause and a Resume are the open book's", function()
    ladders[FILE] = { { progress_decimal = 0.2 }, { progress_decimal = 0.4 } }
    XrayAuto.suppressAuto(FILE)
    TestRunner:assertEqual(names(rows(plugin({ closed = true }), { installed = true })), "", "no book open")
    TestRunner:assertEqual(names(rows(plugin({ open = OTHER, auto = true }), { installed = true })), "",
        "another book open")
end)

case("a PDF's checkpoints wait like any other's, and its automatic building pauses like any other's (B956)", function()
    ladders[FILE] = { { progress_decimal = 0.2 }, { progress_decimal = 0.4 } }
    XrayAuto.suppressAuto(FILE)
    local p = plugin({ pages = true })
    local out = rows(p, { installed = true })
    TestRunner:assertEqual(names(out), "resume")
    TestRunner:assertEqual(text(out.resume), "Resume building checkpoints (from 40%)…")
    tap(out.resume)
    TestRunner:assertEqual(table.concat(p.log, ", "), "pre, retire, resume")
    -- Automatic X-Ray on: the pause is its own row, and lifted it builds on as the reader reads
    TestRunner:assertEqual(names(rows(plugin({ pages = true, auto = true }), { installed = true })), "paused")
    XrayAuto.clearAutoSuppression(FILE)
    TestRunner:assertEqual(names(rows(plugin({ pages = true, auto = true }), { installed = true })), "")
    XrayAuto.beginLadderBuild(FILE, { 0.6 })
    TestRunner:assertEqual(names(rows(plugin({ pages = true }), { installed = true })), "running window")
end)

print("")
print("  [one builder, three places]")

local function source(name)
    local f = assert(io.open(plugin_dir .. "/" .. name, "r"))
    local s = f:read("*a")
    f:close()
    return s
end
local function count(hay, needle)
    local n, pos = 0, 1
    while true do
        local _s, e = hay:find(needle, pos, true)
        if not e then return n end
        n, pos = n + 1, e + 1
    end
end

TestRunner:test("the popup (with and without an X-Ray) and the browser's menu call it and spell none of its rows", function()
    local expected = { ["main.lua"] = 2, ["koassistant/xray/xray_browser.lua"] = 1 }
    for name, calls in pairs(expected) do
        local src = source(name)
        TestRunner:assertEqual(count(src, "buildRows({"), calls, name .. " builds the rows where it shows them")
        for _idx, label in ipairs({
            "Waiting for Wi-Fi to continue the X-Ray build… (tap to cancel)",
            "in the background… (tap to cancel)",
            "Building checkpoints: %1 of %2",
            "Resume building checkpoints (",
            "_xrayBuildWindowRow(function",
            "_xrayAutoPausedLabel(sx_file)",
        }) do
            TestRunner:assertEqual(count(src, label), 0, name .. " spells a row of the builder itself: " .. label)
        end
    end
end)

TestRunner:test("each place shows the running build first, and no form row beside it", function()
    local browser = source("koassistant/xray/xray_browser.lua")
    local body = browser:match("\nfunction XrayBrowser:showOptions%(%)\n(.-)\nend\n")
    TestRunner:assertTrue(body ~= nil, "the menu found")
    local running = body:find("if br.running then table.insert(buttons, br.running) end", 1, true)
    local update = body:find("if vr.update then table.insert(buttons, vr.update) end", 1, true)
    local waits = body:find("if br.paused then\n        table.insert(buttons, br.paused)\n    elseif br.resume then", 1, true)
    local form = body:find("if self.on_update and not br.building then", 1, true)
    TestRunner:assertTrue(running and update and waits and form, "the four places found")
    TestRunner:assertTrue(running < update and update < waits and waits < form,
        "what runs, the update, what waits, then the form: the popup's order")
    local main = source("main.lua")
    TestRunner:assertTrue(main:find("if doc and not ladder_building\n", 1, true) ~= nil,
        "the popup hides its form rows beside a build too")
end)

-- ------------------------------------------------------------------ cleanup
reset()
package.loaded["koassistant.artifacts.action_cache"] = saved_cache
package.loaded["koassistant.books.book_settings"] = saved_settings

return TestRunner:summary()
