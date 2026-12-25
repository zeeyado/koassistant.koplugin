-- Flow test (docs/test_automation_plan.md, layer 1): what an X-Ray shows after
-- the reader has put an older version in its place by hand (B1078).
--   * The older version stays: turning a page does not bring back the ones the
--     reader passed over, with spoiler protection on or off; the X-Ray moves on
--     when they reach a further checkpoint.
--   * A version they build after that is shown as soon as it is built where
--     nothing is protected, and so is the newest once nothing further is left.
--   * Their own pick, X-Ray updates: Follow my position, stands through both.
-- main.lua's own functions, cut from the source, on a stand-in plugin with the
-- dialogs recorded (tests/lib/ui_recorder.lua); the versions are real files in
-- a temp folder, written and read by ActionCache, the book's settings a table.
--
-- Run: lua tests/unit/test_flow_xray_hand_install.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
    return plugin_dir
end
local PLUGIN_DIR = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()
local Recorder = require("ui_recorder")

print("")
print(string.rep("=", 50))
print("  Flow Tests: an older X-Ray version installed by hand")
print(string.rep("=", 50))

local TMP = "/tmp/koassistant_hand_install_" .. tostring(os.time()) .. "_" .. tostring(math.random(100000))
os.execute(string.format("mkdir -p %q", TMP))

-- Fresh modules over this file's stand-ins (the suite shares one Lua process)
local STANDINS = { "docsettings", "util", "luasettings" }
local kept_loaded = {}
for name, module in pairs(package.loaded) do
    if name:find("^koassistant%.") then kept_loaded[name] = module end
end
for _idx, name in ipairs(STANDINS) do kept_loaded[name] = package.loaded[name] end
for name in pairs(kept_loaded) do package.loaded[name] = nil end
package.loaded["docsettings"] = {
    getSidecarDir = function(_self, path) return (path:gsub("%.epub$", "")) .. ".sdr" end,
    isHashLocationEnabled = function() return false end,
}
local kept_settings = _G.G_reader_settings
_G.G_reader_settings = {
    readSetting = function(_self, key, default) return key == "document_metadata_folder" and "doc" or default end,
    saveSetting = function() end, flush = function() end,
}
package.loaded["util"] = { makePath = function(dir) os.execute(string.format("mkdir -p %q", dir)) end }
package.loaded["luasettings"] = {
    open = function() return { readSetting = function() return nil end, close = function() end } end,
}
local ui = Recorder.install()
local UIManager = require("ui/uimanager")
-- What is put off (an install waits a few seconds after the page turn) runs
-- when the test lets time pass
local later, kept_schedule = {}, UIManager.scheduleIn
UIManager.scheduleIn = function(_self, _seconds, fn) later[#later + 1] = fn end
local function pass()
    while #later > 0 do table.remove(later, 1)() end
end
local ActionCache = require("koassistant.artifacts.action_cache")
local BookSettings = require("koassistant.books.book_settings")
local books = {}
require("koassistant.storage.doc_settings").resolve = function(file) return books[file] end
local XrayAuto = require("koassistant.xray.xray_auto")
local XrayRows = require("koassistant.xray.xray_rows")
local KEY = BookSettings.KEY_XRAY_PROMOTION

-- ---------------------------------------------------------------- the plugin
local main_src
do
    local f = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    main_src = f:read("*a")
    f:close()
end
local function cut(name)
    local s = main_src:find("\nfunction AskGPT:" .. name .. "(", 1, true)
    if not s then return "" end
    return main_src:sub(s + 1, assert(main_src:find("\nend\n", s, true)) + 4)
end
local pieces = {
    "local UIManager, InfoMessage, Notification, ButtonDialog, T, _, formatRelativeTime, logger, NetworkMgr = ...",
    "local AskGPT = {}",
}
for _idx, name in ipairs({ "_showXrayCheckpointList", "_showXrayLadderRungOptions", "_showXrayCheckpointOptions",
        "_xrayCheckpointLabel", "_findXrayCheckpointIndex", "_xrayPosture", "_readingPlace", "_refreshXrayAutoState",
        "_xrayAutoOnPageUpdate", "_scheduleXrayLadderPromotion", "_fireXrayLadderPromotion", "_setXrayPromotionHold",
        "_passedOverBy", "_settleXrayInstallHold", "_switchBackToPositionRung", "_openBookDS" }) do
    pieces[#pieces + 1] = cut(name)
end
pieces[#pieces + 1] = "return AskGPT"
local quiet = setmetatable({}, { __index = function() return function() end end })
local AskGPT = assert(load(table.concat(pieces, "\n"), "=main.lua (cut)"))(UIManager,
    require("ui/widget/infomessage"), require("ui/widget/notification"), require("ui/widget/buttondialog"),
    require("ffi/util").template, function(text) return text end, function() return "" end, quiet,
    { isWifiOn = function() return true end })
-- What a finished step of a build does with the version it has just saved
-- (_fireXrayLadderRung), as the source has it
local LANDED = assert(main_src:match("\n(      if not cur%.silent then self_ref:_settle.-mid_build = true }%)\n)"),
    "the step that installs what a build has made")

-- ---------------------------------------------------------------- the book
local seq = 0
-- `at` = the page of 100 the reader is on; `rungs` = how far the checkpoints
-- reach; the X-Ray they have = the last of them, or `o.live`
local function book(at, rungs, o)
    o = o or {}
    seq = seq + 1
    local h = { file = TMP .. "/book" .. seq .. ".epub", features = o.features or {}, clock = 1000 }
    local values = { [KEY] = o.pick }
    h.ds = {
        readSetting = function(_self, key) return values[key] end,
        saveSetting = function(_self, key, value) values[key] = value end,
        delSetting = function(_self, key) values[key] = nil end,
        flush = function() end,
    }
    books[h.file] = h.ds
    if o.finished then values.summary = { status = "complete" } end
    function h:hold() return values[KEY] end
    function h:build(reach)
        self.clock = self.clock + 1
        assert(ActionCache.pushXrayLadderRung(self.file, { result = string.format('{"characters":[{"name":"V%d"}]}', self.clock),
            progress_decimal = reach, progress_page = math.floor(reach * 100), timestamp = self.clock, model = "m",
            producer = "ladder" }))
    end
    for _idx, reach in ipairs(rungs) do h:build(reach) end
    local document = { file = h.file, info = { number_of_pages = 100, has_pages = true } }
    function document:getNextPage(page) return page + 1 end
    function document:getPrevPage(page) return page - 1 end
    function document:getPageCount() return 100 end
    XrayAuto.followPage(document, at, true)
    h.plugin = setmetatable({
        ui = { document = document, doc_settings = h.ds, view = { state = { page = at } } },
        settings = { readSetting = function(_self, key) return key == "features" and h.features or nil end },
        _scheduleDedupAsk = function() end, _reopenLiveXrayAfterInstall = function() end,
        _trackLiveWindow = function() end, _scheduleXrayAutoFire = function() end,
    }, { __index = AskGPT })
    ui.stack = {}
    for _idx, rung in ipairs(ActionCache.getXrayLadder(h.file)) do
        if math.abs(rung.progress_decimal - (o.live or rungs[#rungs])) < 1e-6 then
            assert(ActionCache.promoteXrayLadderRung(h.file, rung, 5, { manual = true }))
        end
    end
    h.plugin:_refreshXrayAutoState()
    -- how far the X-Ray the reader has reaches
    function h:shown() return math.floor(ActionCache.getXrayCache(self.file).progress_decimal * 100 + 0.5) end
    -- read on, page by page, to `page`
    function h:read(page)
        local view = self.plugin.ui.view.state
        while view.page ~= page do
            view.page = view.page + (page > view.page and 1 or -1)
            self.plugin:_xrayAutoOnPageUpdate(view.page, XrayAuto.followPage(document, view.page))
            pass()
        end
        return self:shown()
    end
    -- the version that reaches this far, installed from its card; the question's words
    function h:install(reach)
        for _idx, rung in ipairs(ActionCache.getXrayLadder(self.file)) do
            if math.abs(rung.progress_decimal - reach) < 1e-6 then
                self.plugin:_showXrayLadderRungOptions(rung, { file = self.file })
            end
        end
        ui:tap("Install as current X-Ray (free)")
        local top = ui:top()
        local words = type(top) == "table" and tostring(top.title or "") or ""
        if ui:has("Install") then ui:tap("Install") else words = "" end
        ui.stack = {}
        return words
    end
    function h:delete(reach, row)
        for _idx, rung in ipairs(ActionCache.getXrayLadder(self.file)) do
            if math.abs(rung.progress_decimal - reach) < 1e-6 then
                self.plugin:_showXrayLadderRungOptions(rung, { file = self.file })
            end
        end
        ui:tap("Delete this checkpoint")
        ui:tap(row or "Delete")
        ui.stack = {}
    end
    -- a step of a build lands: saved, then what the source does with it
    function h:lands(reach, silent)
        self.clock = os.time() + seq
        self:build(reach)
        assert(load("local self_ref, cur, file = ...\n" .. LANDED, "=landed"))(self.plugin, { silent = silent }, self.file)
        return self:shown()
    end
    return h
end
local function test(name, fn)
    TestRunner:test(name, function()
        local ok, err = pcall(fn)
        ui.stack = {}
        if not ok then error(err, 0) end
    end)
end
local OFF = { features = { spoiler_free_chat = false } }
local NOTE = XrayRows.olderInstallNote()

-- ---------------------------------------------------------------- the tests
print("")
print("  [An older version stays]")

test("protection off: read past, it stays through page turns, and moves on at the next checkpoint", function()
    local h = book(70, { 0.28, 0.5, 0.67, 1 }, OFF)
    TestRunner:assertEqual(h:shown(), 100, "the newest to begin with")
    local words = h:install(0.28)
    TestRunner:assertTrue(words:find(NOTE, 1, true) ~= nil, "the question says what follows: " .. words)
    TestRunner:assertEqual(h:shown(), 28)
    TestRunner:assertEqual(h:hold(), "installed", "the X-Ray follows the reader from here")
    TestRunner:assertEqual(h:read(75), 28, "page turns bring none of the passed ones back")
    TestRunner:assertEqual(h:read(60), 28, "nor does going back a little")
    TestRunner:assertEqual(h:read(100), 100, "the next checkpoint they reach is shown")
    TestRunner:assertEqual(h:hold(), nil, "nothing further is left: the newest is shown again from here on")
end)

test("protection on: the same, and one further on still comes when it is reached", function()
    local h = book(70, { 0.28, 0.5, 0.67, 0.8, 1 }, { live = 0.67 })
    TestRunner:assertEqual(h:install(0.28), "", "a version behind the reader asks nothing")
    TestRunner:assertEqual(h:read(75), 28)
    TestRunner:assertEqual(h:hold(), nil, "no hold: protection already goes by the place")
    TestRunner:assertEqual(h:read(80), 80)
    TestRunner:assertEqual(h:read(100), 100)
end)

test("a tap on the popup's row brings the passed one back", function()
    local h = book(70, { 0.28, 0.67, 1 }, { live = 0.67 })
    h:install(0.28)
    TestRunner:assertEqual(h.plugin:_fireXrayLadderPromotion({ manual = true }), true)
    TestRunner:assertEqual(h:shown(), 67)
end)

test("an archived version stays too, and says the same where nothing is protected", function()
    for _idx, o in ipairs({ OFF, { live = 0.67 } }) do
        local h = book(70, { 0.5, 0.67, 1 }, o)
        assert(ActionCache.pushXrayCheckpoint(h.file, { result = '{"characters":[{"name":"Old"}]}',
            progress_decimal = 0.4, timestamp = 500, model = "m" }, 5))
        h.plugin:_showXrayCheckpointOptions(ActionCache.getXrayCheckpoints(h.file)[1], { file = h.file })
        ui:tap("Install as current X-Ray (free)")
        TestRunner:assertEqual(tostring(ui:top().title):find(NOTE, 1, true) ~= nil, o == OFF, tostring(ui:top().title))
        ui:tap("Install")
        TestRunner:assertEqual(h:shown(), 40)
        TestRunner:assertEqual(h:hold(), o == OFF and "installed" or nil)
        TestRunner:assertEqual(h:read(76), 40, "through page turns")
        TestRunner:assertEqual(h:read(100), 100)
    end
end)

test("a checkpoint built since at the reader's place is no passed one", function()
    local h = book(70, { 0.28, 0.67 }, { live = 0.67 })
    h:install(0.28)
    TestRunner:assertEqual(h:lands(0.7, true), 70, "built by itself, at their place")
end)

print("")
print("  [A version built after that]")

test("nothing protected: what the reader builds is shown at once, whatever they installed before", function()
    -- the evening of B1078: a finished book, the one before the last by hand, the last deleted and built again
    local h = book(98, { 0.5, 0.9745, 1 }, { finished = true })
    TestRunner:assertEqual(h:shown(), 100)
    h:install(0.9745)
    TestRunner:assertEqual(h:shown(), 97)
    TestRunner:assertEqual(h:hold(), "installed")
    h:delete(1)
    TestRunner:assertEqual(h:hold(), nil, "nothing further is left")
    TestRunner:assertEqual(h:lands(1), 100, "built again: shown at once")
    -- and with nothing deleted
    h = book(40, { 0.28, 0.67 }, OFF)
    h:install(0.28)
    TestRunner:assertEqual(h:hold(), "installed")
    TestRunner:assertEqual(h:lands(1), 100, "a further one built by hand")
    TestRunner:assertEqual(h:hold(), nil)
end)

test("on the last page too: the one built again is not the one passed over", function()
    local h = book(100, { 0.5, 0.9, 1 }, OFF)
    h:install(0.9)
    h:delete(1)
    TestRunner:assertEqual(h:lands(1), 100)
end)

test("one built by itself waits for the reader, as the install asked", function()
    local h = book(40, { 0.28, 0.5 }, OFF)
    h:install(0.28)
    TestRunner:assertEqual(h:lands(0.67, true), 28)
    TestRunner:assertEqual(h:hold(), "installed")
    TestRunner:assertEqual(h:read(50), 50, "and comes when it is reached")
    TestRunner:assertEqual(h:hold(), "installed", "there is a further one")
    TestRunner:assertEqual(h:read(67), 67)
    TestRunner:assertEqual(h:hold(), nil)
end)

test("their own pick, Follow my position, stands: an install, a delete and a build leave it", function()
    local h = book(40, { 0.28, 0.67, 1 }, { features = OFF.features, pick = "position", live = 0.28 })
    h:install(0.67)
    TestRunner:assertEqual(h:hold(), "position", "an install below the newest changes nothing about it")
    h:delete(1)
    TestRunner:assertEqual(h:hold(), "position")
    TestRunner:assertEqual(h:lands(1), 67, "one built by hand waits for the reader")
    TestRunner:assertEqual(h:hold(), "position")
    -- Switch back to your position is that same pick, in its own words
    h = book(40, { 0.28, 0.67, 1 }, OFF)
    h.plugin:_switchBackToPositionRung({ file = h.file })
    TestRunner:assertEqual(h:shown(), 28)
    TestRunner:assertEqual(h:hold(), "position")
end)

test("all checkpoints deleted: nothing holds the X-Ray back", function()
    local h = book(40, { 0.28, 0.67, 1 }, OFF)
    h:install(0.28)
    h.plugin:_showXrayCheckpointList({ file = h.file })
    TestRunner:assertTrue(tostring(ui:top().title):find("You installed an older version", 1, true) ~= nil,
        "the list says why the X-Ray follows: " .. tostring(ui:top().title))
    ui:tap("Delete checkpoints (3)…")
    ui:tap("Delete all, including the complete version")
    TestRunner:assertEqual(h:hold(), nil)
    TestRunner:assertEqual(h:shown(), 28, "and the X-Ray they have is untouched")
end)

-- ---------------------------------------------------------------- put back
UIManager.scheduleIn = kept_schedule
ui:restore()
for name in pairs(package.loaded) do
    if name:find("^koassistant%.") then package.loaded[name] = nil end
end
for _idx, name in ipairs(STANDINS) do package.loaded[name] = nil end
for name, module in pairs(kept_loaded) do package.loaded[name] = module end
_G.G_reader_settings = kept_settings

TestRunner:summary()
return TestRunner.failed == 0
