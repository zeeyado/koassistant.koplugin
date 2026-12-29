-- Flow test (docs/test_automation_plan.md, layer 1): All versions of an X-Ray
-- and the card of one version (B592). A version that reaches past the reader's
-- place is marked, a prepared checkpoint and an archived version alike, and it
-- asks before it opens as it asks before it is installed. The rule is one
-- function (XrayRows.versionGate), shared with an entry's history.
--
-- main.lua's own functions, cut from the source and run on a stand-in plugin
-- with the dialogs recorded (tests/lib/ui_recorder.lua): the versions, the
-- reader's place and the book's settings are this file's.
--
-- Run: lua tests/unit/test_flow_xray_versions.lua  (or lua tests/run_tests.lua --unit)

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
print("  Flow Tests: All versions of an X-Ray")
print(string.rep("=", 50))

-- (what this file loads first goes again at its end: it was loaded beside the
-- stand-ins below)
local loaded_before = {}
for name in pairs(package.loaded) do loaded_before[name] = true end
if not package.loaded["docsettings"] then
    package.loaded["docsettings"] = {
        getSidecarDir = function() return "/tmp" end,
        isHashLocationEnabled = function() return false end,
    }
end
local ui = Recorder.install()
local UIManager = require("ui/uimanager")
local ActionCache = require("koassistant.artifacts.action_cache")
local SDS = require("koassistant.storage.doc_settings")
local XrayRows = require("koassistant.xray.xray_rows")

-- ---------------------------------------------------------------- the plugin
local main_src
do
    local f = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    main_src = f:read("*a")
    f:close()
end
-- A method of the plugin, from its first line to the "end" at the margin;
-- "" when a tree does not have it (this file then fails test by test)
local function cut(name)
    local s = main_src:find("\nfunction AskGPT:" .. name .. "(", 1, true)
    if not s then return "" end
    return main_src:sub(s + 1, assert(main_src:find("\nend\n", s, true)) + 4)
end
local AskGPT = assert(load(table.concat({
    "local UIManager, InfoMessage, Notification, ButtonDialog, T, _, formatRelativeTime = ...",
    "local AskGPT = {}",
    cut("_showXrayCheckpointList"), cut("_viewXrayVersion"), cut("_showXrayLadderRungOptions"),
    cut("_showXrayCheckpointOptions"), cut("_xrayCheckpointLabel"), cut("_findXrayCheckpointIndex"),
    cut("_passedOverBy"), cut("_readingPlace"),
    "return AskGPT",
}, "\n"), "=main.lua (cut)"))(UIManager, require("ui/widget/infomessage"), require("ui/widget/notification"),
    require("ui/widget/buttondialog"), require("ffi/util").template, function(text) return text end,
    function() return "" end)

-- ---------------------------------------------------------------- the fixture
local FILE = "/books/mock.epub"
local NAMES = { "getXrayCheckpoints", "getXrayLadder", "getXrayCache", "promoteXrayLadderRung", "restoreXrayCheckpoint" }
local kept = {}
for _idx, name in ipairs(NAMES) do kept[name] = ActionCache[name] end
local kept_resolve = SDS.resolve

-- A book whose reader is on page `o.page` of 100 (or, with `o.closed`, closed
-- it at that share), with the X-Ray up to there installed from its checkpoint.
-- `o.live` = another reach of the installed X-Ray; `o.features`, `o.status`
local function book(o)
    local h = { opened = {}, installed = {}, features = o.features or {} }
    local function version(at, extra)
        local v = { progress_decimal = at, timestamp = 1000 + math.floor(at * 100), result = "{}" }
        for k, value in pairs(extra or {}) do v[k] = value end
        return v
    end
    h.ladder = { version(0, { intro = true }), version(0.28), version(0.67), version(1) }
    h.ring = { version(0.6, { timestamp = 500, archived_at = 700 }), version(0.2, { timestamp = 400, archived_at = 600 }) }
    h.live = o.live and version(o.live, { timestamp = 9000 }) or version(0.28)
    ActionCache.getXrayCheckpoints = function(file) return file == FILE and h.ring or {} end
    ActionCache.getXrayLadder = function(file) return file == FILE and h.ladder or {} end
    ActionCache.getXrayCache = function(file) return file == FILE and h.live or nil end
    ActionCache.promoteXrayLadderRung = function(_file, rung) h.installed[#h.installed + 1] = rung; return true end
    ActionCache.restoreXrayCheckpoint = function(_file, idx) h.installed[#h.installed + 1] = h.ring[idx]; return true end
    local ds = { readSetting = function(_self, key)
        if key == "percent_finished" then return o.page / 100 end
        if key == "summary" and o.status then return { status = o.status } end
        return nil
    end }
    SDS.resolve = function(file) return file == FILE and ds or nil end
    h.plugin = setmetatable({
        ui = { doc_settings = ds, document = not o.closed and { file = FILE, info = { number_of_pages = 100 } } or nil,
            view = not o.closed and { state = { page = o.page } } or nil },
        settings = { readSetting = function(_self, key) return key == "features" and h.features or nil end },
        showCacheViewer = function(_self, info) h.opened[#h.opened + 1] = info end,
        _xrayPosture = function() return h.features.spoiler_free_chat == false and "full" or "track" end,
        _setXrayPromotionHold = function() end, _settleXrayInstallHold = function() end,
        _refreshXrayAutoState = function() end,
        _reopenLiveXrayAfterInstall = function() end, _scheduleDedupAsk = function() end,
        _trackLiveWindow = function() end,
    }, { __index = AskGPT })
    ui.stack = {}
    return h
end
local OPTS = { file = FILE, book_title = "Mock", book_author = "A. Mock" }

-- The list's rows for versions, less the two headings and what follows them
local function rows(h)
    h.plugin:_showXrayCheckpointList(OPTS)
    local out = {}
    for _idx, text in ipairs(ui:texts()) do
        if text:find("%%") or text:find("^Introduction") or text:find("^Complete") then out[#out + 1] = text end
    end
    return out
end
-- The question on top, answered as KOReader runs it: the box goes, then the answer
local function answer(yes)
    local box = ui:top()
    UIManager:close(box)
    if yes then box.ok_callback() else box.cancel_callback() end
end
local function asks()
    local w = ui:top()
    return type(w) == "table" and w._widget == "ui/widget/confirmbox" and tostring(w.text) or nil
end
local function test(name, fn)
    TestRunner:test(name, function()
        local ok, err = pcall(fn)
        ui.stack = {}
        if not ok then error(err, 0) end
    end)
end

-- ---------------------------------------------------------------- the tests
print("")
print("  [How far a version may be shown]")

test("the reader's place or the X-Ray they have, whichever reaches further; nothing held back without protection", function()
    local function gate(o)
        local h = book(o)
        local g, place = XrayRows.versionGate(FILE, h.plugin.ui, h.features, o.none and false or nil)
        return (g and string.format("%.2f", g) or "none") .. " at " .. string.format("%.2f", place)
    end
    TestRunner:assertEqual(gate({ page = 28 }), "0.28 at 0.28", "on page 28 with the X-Ray up to there")
    TestRunner:assertEqual(gate({ page = 28, live = 0.5 }), "0.50 at 0.28", "an X-Ray that reaches further")
    TestRunner:assertEqual(gate({ page = 40 }), "0.40 at 0.40", "read on past the X-Ray")
    TestRunner:assertEqual(gate({ page = 40, none = true }), "0.40 at 0.40", "no X-Ray at all")
    TestRunner:assertEqual(gate({ page = 28, closed = true }), "0.28 at 0.28", "a closed book: what KOReader keeps")
    TestRunner:assertEqual(gate({ page = 28, live = 1 }), "none at 0.28", "an X-Ray of the whole book")
    TestRunner:assertEqual(gate({ page = 100 }), "none at 1.00", "read to the end")
    TestRunner:assertEqual(gate({ page = 28, features = { spoiler_free_chat = false } }), "none at 0.28", "protection off")
    TestRunner:assertEqual(gate({ page = 28, status = "complete" }), "none at 0.28", "a finished book")
end)

test("another open book's page says nothing about this one", function()
    local h = book({ page = 28, closed = true })
    local other = { document = { file = "/books/other.epub", info = { number_of_pages = 100 } }, view = { state = { page = 90 } } }
    local place = XrayRows.readerReach(FILE, other, h.features)
    TestRunner:assertEqual(string.format("%.2f", place), "0.28")
end)

print("")
print("  [The list]")

test("what reaches past the reader's place is marked, an archived version as well as a checkpoint", function()
    for _idx, closed in ipairs({ false, true }) do
        local list = rows(book({ page = 28, closed = closed }))
        local where = closed and " (closed book)" or ""
        TestRunner:assertEqual(#list, 7, table.concat(list, " / "))
        TestRunner:assertTrue(list[1]:find("^60%% .*%(ahead%)$") ~= nil, list[1] .. where)
        TestRunner:assertTrue(list[2]:find("^20%%") ~= nil and not list[2]:find("ahead", 1, true), list[2] .. where)
        TestRunner:assertTrue(list[3]:find("^100%% .*checkpoint %(ahead%)$") ~= nil, list[3] .. where)
        TestRunner:assertTrue(list[4]:find("^67%% .*checkpoint %(ahead%)$") ~= nil, list[4] .. where)
        TestRunner:assertTrue(list[5]:find("^28%% .*%(current%)$") ~= nil, list[5] .. where)
        TestRunner:assertTrue(list[6]:find("^Introduction") ~= nil and not list[6]:find("ahead", 1, true), list[6] .. where)
        TestRunner:assertTrue(list[7]:find("^Switch to complete version") ~= nil, list[7] .. where)
    end
end)

test("a version of the whole book from before a rebuild is ahead too", function()
    local h = book({ page = 28 })
    h.ring = { { full_document = true, progress_decimal = 1, timestamp = 300, archived_at = 700, result = "{}" } }
    TestRunner:assertTrue(rows(h)[1]:find("^Complete .*%(ahead%)$") ~= nil)
end)

print("")
print("  [A version's View]")

-- The two cards: a checkpoint's and an archived version's
local CARDS = {
    { what = "a checkpoint", title = "X-Ray version: ", ahead = function(h) return h.ladder[3] end,
        read = function(h) return h.ladder[2] end,
        card = function(h, v, opts) h.plugin:_showXrayLadderRungOptions(v, opts or OPTS) end },
    { what = "an archived version", title = "X-Ray version: ", ahead = function(h) return h.ring[1] end,
        read = function(h) return h.ring[2] end,
        card = function(h, v, opts) h.plugin:_showXrayCheckpointOptions(v, opts or OPTS) end },
}

test("one that reaches past the reader's place asks, names the place, and comes back to its card on Cancel", function()
    for _idx, c in ipairs(CARDS) do
        for _i, closed in ipairs({ false, true }) do
            local h = book({ page = 28, closed = closed })
            local what = c.what .. (closed and ", the book closed" or "")
            c.card(h, c.ahead(h))
            ui:tap("View")
            TestRunner:assertEqual(#h.opened, 0, what .. " does not open yet")
            TestRunner:assertTrue(asks() ~= nil, what .. " asks")
            TestRunner:assertTrue(asks():find("further than you have read (28%)", 1, true) ~= nil, asks())
            answer(false)
            TestRunner:assertEqual(#h.opened, 0, what .. ": Cancel opens nothing")
            TestRunner:assertTrue(tostring(ui:top().title):find(c.title, 1, true) == 1, what .. ": back on its card")
            ui:tap("View")
            answer(true)
            TestRunner:assertEqual(#h.opened, 1, what .. " opens after a yes")
            local info = h.opened[1]
            TestRunner:assertTrue(info.data == c.ahead(h) and info.checkpoint == true and info.file == FILE
                and info.book_title == "Mock", what .. ": the version asked for, read-only")
            TestRunner:assertEqual(#ui.stack, 0, what .. ": card and question are gone")
        end
    end
end)

test("nothing is asked where nothing is held back", function()
    local function opensAtOnce(o, pick, what)
        for _idx, c in ipairs(CARDS) do
            local h = book(o)
            c.card(h, c[pick](h))
            ui:tap("View")
            TestRunner:assertTrue(asks() == nil and #h.opened == 1, c.what .. ": " .. what)
        end
    end
    opensAtOnce({ page = 28 }, "read", "what the reader has read")
    opensAtOnce({ page = 80 }, "ahead", "read past it")
    opensAtOnce({ page = 28, live = 0.7 }, "ahead", "the reader's X-Ray reaches as far")
    opensAtOnce({ page = 28, features = { spoiler_free_chat = false } }, "ahead", "protection off")
    opensAtOnce({ page = 28, status = "complete" }, "ahead", "a finished book")
end)

test("a version whose own menu led to the card is not asked about again; another one is", function()
    for _idx, c in ipairs(CARDS) do
        local h = book({ page = 28 })
        local opts = { file = FILE, viewed = c.ahead(h) }
        c.card(h, c.ahead(h), opts)
        ui:tap("View")
        TestRunner:assertTrue(asks() == nil and #h.opened == 1, c.what .. " was being read")
        h.plugin:_showXrayLadderRungOptions(h.ladder[4], opts)
        ui:tap("View")
        TestRunner:assertTrue(asks() ~= nil and #h.opened == 1, "the whole book's was not")
    end
end)

test("the browser the list was opened from closes when a version opens, not at the question", function()
    local h = book({ page = 28 })
    local closed = 0
    h.plugin:_showXrayLadderRungOptions(h.ladder[3], { file = FILE, close_browser = function() closed = closed + 1 end })
    ui:tap("View")
    TestRunner:assertEqual(closed, 0, "the question")
    answer(true)
    TestRunner:assertEqual(closed, 1, "the version")
end)

print("")
print("  [Switching to a version]")

test("the switch says how far it reaches past the reader, for an archived version as for a checkpoint", function()
    for _idx, c in ipairs(CARDS) do
        for _i, closed in ipairs({ false, true }) do
            local h = book({ page = 28, closed = closed })
            c.card(h, c.ahead(h))
            ui:tap("Switch to this version (free)")
            local title = tostring(ui:top().title)
            TestRunner:assertTrue(title:find("further than you have read (28%)", 1, true) ~= nil, title)
            TestRunner:assertTrue(title:find("stays on this version until you have read that far", 1, true) ~= nil, title)
            ui:tap("Switch")
            TestRunner:assertTrue(#h.installed == 1 and h.installed[1] == c.ahead(h), c.what .. " is installed")
        end
    end
end)

test("one the reader has read, or any with protection off, keeps the plain words", function()
    for _idx, o in ipairs({ { page = 28 }, { page = 28, features = { spoiler_free_chat = false } } }) do
        local h = book(o)
        h.plugin:_showXrayCheckpointOptions(o.features and h.ring[1] or h.ring[2], OPTS)
        ui:tap("Switch to this version (free)")
        local title = tostring(ui:top().title)
        TestRunner:assertTrue(title:find("The version you have now stays in the list.", 1, true) ~= nil
            and not title:find("further than you have read", 1, true), title)
    end
    -- a checkpoint the reader has reached installs without a question in the
    -- open book, with one for a book that is closed
    local h = book({ page = 40 })
    h.live = { progress_decimal = 0.2, timestamp = 400, result = "{}" }
    h.plugin:_showXrayLadderRungOptions(h.ladder[2], OPTS)
    ui:tap("Switch to this version (free)")
    TestRunner:assertEqual(#h.installed, 1, "open: at once")
    h = book({ page = 40, closed = true })
    h.live = { progress_decimal = 0.2, timestamp = 400, result = "{}" }
    h.plugin:_showXrayLadderRungOptions(h.ladder[2], OPTS)
    ui:tap("Switch to this version (free)")
    TestRunner:assertEqual(#h.installed, 0, "closed: it asks")
    TestRunner:assertTrue(not tostring(ui:top().title):find("further than you have read", 1, true))
end)

-- ---------------------------------------------------------------- put back
for _idx, name in ipairs(NAMES) do ActionCache[name] = kept[name] end
SDS.resolve = kept_resolve
ui:restore()
for name in pairs(package.loaded) do
    if not loaded_before[name] and (name:find("^koassistant%.") or name == "docsettings") then package.loaded[name] = nil end
end

TestRunner:summary()
return TestRunner.failed == 0
