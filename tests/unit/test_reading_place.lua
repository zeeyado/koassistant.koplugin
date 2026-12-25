-- Where the reader reads, and where they only look (B917).
--
-- A jump (the contents, a link, a search hit) may be a look ahead. A built X-Ray checkpoint, the
-- next automatic build and an imported guide's next chapter come along by themselves as the
-- reader reads: after a jump they stay with the page the reader jumped from until five pages
-- were turned in a row at the new place (XrayAuto.followPage). First the place itself, then the
-- page turn's check in main.lua, cut from the source and run on stand-ins. The install and its
-- notice in KOReader's own reader: tests/scenarios/s37_look_ahead.lua; the guide:
-- test_story_guide_follow.lua.
--
-- Run: lua tests/unit/test_reading_place.lua  (or lua tests/run_tests.lua --unit)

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
local XrayAuto = require("koassistant.xray.xray_auto")

-- A book of `total` pages. hidden = { [page] = true }: notes that reading order passes over.
local seq = 0
local function book(total, hidden)
    seq = seq + 1
    local doc = { file = "/books/look_" .. seq .. ".epub", info = { number_of_pages = total } }
    local function step(page, by)
        page = page + by
        while hidden and hidden[page] do page = page + by end
        return page
    end
    function doc:getNextPage(page) return step(page, 1) end
    function doc:getPrevPage(page) return step(page, -1) end
    return doc
end

-- the reader opens the book on `page`
local function open(page, total, hidden)
    local doc = book(total or 400, hidden)
    XrayAuto.followPage(doc, page, true)
    return doc, function(...)
        local arrived
        for _i, p in ipairs({ ... }) do arrived = XrayAuto.followPage(doc, p) end
        return arrived, XrayAuto.jumpedFrom(doc.file)
    end
end

print("")
print("  The place the reader reads at")

TestRunner:test("page turns are reading: never a look", function()
    local _doc, go = open(40)
    for page = 41, 60 do
        local arrived, from = go(page)
        TestRunner:assertTrue(not arrived and from == nil, "page " .. page)
    end
    local arrived, from = go(58)
    TestRunner:assertTrue(not arrived and from == nil, "two pages back are page turns too")
    arrived, from = go(63)
    TestRunner:assertTrue(not arrived and from == nil, "five pages at once (a spread, a small link)")
end)

TestRunner:test("a jump is a look, over as soon as the reader is back", function()
    local _doc, go = open(40)
    local arrived, from = go(98)
    TestRunner:assertEqual(from, 40, "the page they jumped from")
    TestRunner:assertTrue(not arrived)
    arrived, from = go(99, 100, 101, 102)
    TestRunner:assertEqual(from, 40, "four page turns there: still a look")
    TestRunner:assertTrue(not arrived)
    arrived, from = go(40)
    TestRunner:assertEqual(from, nil, "back: they read where they are")
    TestRunner:assertTrue(not arrived, "and nothing has moved")
    _doc, go = open(40)
    go(98)
    arrived, from = go(43)
    TestRunner:assertTrue(not arrived and from == nil, "a page or two beside it is back, too")
end)

TestRunner:test("five page turns in a row end the look: the reader reads there now", function()
    local _doc, go = open(40)
    go(98, 99, 100, 101, 102)
    local arrived, from = go(103)
    TestRunner:assertEqual(arrived, true, "the fifth page turn says so")
    TestRunner:assertEqual(from, nil)
    arrived, from = go(104)
    TestRunner:assertTrue(not arrived and from == nil, "once: the next one is a page turn like any other")
end)

TestRunner:test("in a row: a turn back, or another jump, starts the count again", function()
    local _doc, go = open(40)
    go(98, 99, 100, 99, 100, 101, 102)
    local arrived, from = go(103)
    TestRunner:assertTrue(not arrived and from == 40, "four since the turn back")
    arrived = go(104)
    TestRunner:assertEqual(arrived, true, "the fifth since then")
    -- to and fro on two pages is no reading
    _doc, go = open(40)
    go(98)
    for _i = 1, 10 do arrived, from = go(99, 98) end
    TestRunner:assertTrue(not arrived and from == 40, "to and fro ten times: still a look")
    -- a second jump from there keeps the page where they read
    _doc, go = open(40)
    go(98, 99, 100, 101, 102, 300)
    arrived, from = go(301, 302, 303, 304)
    TestRunner:assertTrue(not arrived and from == 40, "a jump further on: the page read is still the first one")
    arrived = go(305)
    TestRunner:assertEqual(arrived, true)
end)

TestRunner:test("a jump back works the same way", function()
    local _doc, go = open(98)
    local arrived, from = go(12, 13, 14)
    TestRunner:assertTrue(not arrived and from == 98, "an earlier scene looked up")
    arrived, from = go(98)
    TestRunner:assertTrue(not arrived and from == nil)
    arrived = go(12, 13, 14, 15, 16, 17)
    TestRunner:assertEqual(arrived, true, "read again from there")
end)

TestRunner:test("notes hidden between two chapters are no jump: the next page in reading order is a page turn", function()
    local hidden = {}
    for page = 51, 70 do hidden[page] = true end
    local _doc, go = open(48, 400, hidden)
    local arrived, from = go(49, 50, 71)
    TestRunner:assertTrue(not arrived and from == nil, "over twenty hidden pages")
    arrived, from = go(50)
    TestRunner:assertTrue(not arrived and from == nil, "and back")
end)

TestRunner:test("another layout of the pages is no move of the reader's", function()
    local doc, go = open(40, 144)
    doc.info.number_of_pages = 288
    local arrived, from = go(80)
    TestRunner:assertTrue(not arrived and from == nil, "the same text on another page number")
    -- in the middle of a look the page read is carried over
    go(200)
    doc.info.number_of_pages = 144
    arrived, from = go(100)
    TestRunner:assertEqual(from, 40, "the page jumped from, in the new layout")
    arrived = go(101, 102, 103, 104, 105)
    TestRunner:assertEqual(arrived, true, "the count goes on from there")
end)

TestRunner:test("a book closed in the middle of a look opens in it", function()
    local doc, go = open(40)
    go(98, 99)
    XrayAuto.followPage(doc, 99, true)
    TestRunner:assertEqual(XrayAuto.jumpedFrom(doc.file), 40, "still a look")
    -- opened at another place than it was left (a note picked in the file browser, a synced position)
    doc, go = open(40)
    XrayAuto.followPage(doc, 200, true)
    TestRunner:assertEqual(XrayAuto.jumpedFrom(doc.file), 40, "a look until pages are turned there")
    TestRunner:assertEqual((go(201, 202, 203, 204, 205)), true)
end)

TestRunner:test("page events on the way to the opened page say nothing, and books do not mix", function()
    local doc = book(400)
    XrayAuto.followPage(doc, 1)
    XrayAuto.followPage(doc, 98, true)
    TestRunner:assertEqual(XrayAuto.jumpedFrom(doc.file), nil, "opened on page 98, with a first event for page 1")
    local other = open(5)
    XrayAuto.followPage(doc, 300)
    TestRunner:assertEqual(XrayAuto.jumpedFrom(doc.file), 98)
    TestRunner:assertEqual(XrayAuto.jumpedFrom(other.file), nil)
    TestRunner:assertEqual(XrayAuto.followPage(nil, 4), false, "no document: nothing to follow")
    TestRunner:assertEqual(XrayAuto.jumpedFrom(nil), nil)
end)

TestRunner:test("a place far past the X-Ray counts as a look, and a build the reader starts ends one", function()
    local doc, go = open(300)
    XrayAuto.lookFrom(doc.file, 40)
    TestRunner:assertEqual(XrayAuto.jumpedFrom(doc.file), 40)
    TestRunner:assertEqual((go(301, 302, 303, 304, 305)), true, "until pages are turned there")
    -- started by the reader on a page they jumped to: the checkpoint made for that page is theirs
    go(98)
    TestRunner:assertEqual(XrayAuto.jumpedFrom(doc.file), 305)
    XrayAuto.beginLadderBuild(doc.file, { 0.25, 0.5 }, nil, { silent = true })
    TestRunner:assertEqual(XrayAuto.jumpedFrom(doc.file), 305, "the automatic one does not")
    XrayAuto.beginLadderBuild(doc.file, { 0.25, 0.5 })
    TestRunner:assertEqual(XrayAuto.jumpedFrom(doc.file), nil, "the reader's own does")
    XrayAuto.endLadderBuild()
end)

print("")
print("  The page turn's check (main.lua)")

local h = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
local main = h:read("*a")
h:close()

-- The plugin with the page turn's check out of main.lua: what it schedules, page by page.
-- state = what is known of the book's X-Ray; opts.full = spoiler protection off.
local function plugin(doc, state, opts)
    opts = opts or {}
    local did = {}
    local AskGPT = {
        ui = { document = doc, doc_settings = {} },
        settings = { readSetting = function() return {} end },
        _xray_auto_state = state,
        _scheduleXrayLadderPromotion = function(_self, after_jump)
            did[#did + 1] = after_jump and "install, told" or "install"
        end,
        _scheduleXrayAutoFire = function() did[#did + 1] = "build" end,
    }
    local modules = {
        ["koassistant.books.book_settings"] = {
            resolveXrayPosture = function() return opts.full and "full" or "track" end,
            xrayPromotionHold = function() return opts.hold end,
        },
    }
    local env = setmetatable({
        AskGPT = AskGPT, logger = { dbg = function() end },
        NetworkMgr = { isWifiOn = function() return true end },
        require = function(name) return modules[name] or require(name) end,
    }, { __index = _G })
    local src = main:match("\n(function AskGPT:_xrayAutoOnPageUpdate%(.-\nend)\n")
    assert(load(src, "=main.lua _xrayAutoOnPageUpdate", "t", env))()
    return function(...)
        did = {}
        for _i, page in ipairs({ ... }) do
            AskGPT:_xrayAutoOnPageUpdate(page, XrayAuto.followPage(doc, page))
        end
        return table.concat(did, ", ")
    end
end

-- checkpoints built at 28%, 67% and 100% of 144 pages, the first one installed
local function ladder(extra)
    local state = { rung_progress = { 0.28, 0.67, 1.0 }, live_progress = 0.28 }
    for k, v in pairs(extra or {}) do state[k] = v end
    return state
end

TestRunner:test("a look ahead installs nothing; reading on there does, and is told", function()
    local doc = open(41, 144)
    local go = plugin(doc, ladder())
    TestRunner:assertEqual(go(98), "", "the jump")
    TestRunner:assertEqual(go(99, 100, 101, 102), "", "four page turns there (one was enough before)")
    TestRunner:assertEqual(go(41, 42, 43), "", "and back")
    TestRunner:assertEqual(go(98, 99, 100, 101, 102), "")
    TestRunner:assertEqual(go(103), "install, told", "the fifth in a row")
end)

TestRunner:test("read to page by page, a checkpoint installs as it is passed, without a word", function()
    local doc = open(94, 144)
    local go = plugin(doc, ladder())
    TestRunner:assertEqual(go(95, 96), "", "before it (67% is page 97)")
    TestRunner:assertEqual(go(97), "install")
end)

TestRunner:test("the first page turn after the book's open counts as one", function()
    local doc = open(96, 144)
    local go = plugin(doc, ladder())
    TestRunner:assertEqual(go(97), "install")
end)

TestRunner:test("spoiler protection off: the newest installs wherever the reader looks", function()
    local doc = open(41, 144)
    TestRunner:assertEqual(plugin(doc, ladder(), { full = true })(98), "install")
    -- unless they picked Follow my reading position there: then a look is a look
    doc = open(41, 144)
    TestRunner:assertEqual(plugin(doc, ladder(), { full = true, hold = true })(98, 99, 100), "")
end)

TestRunner:test("a checkpoint the reader passed over by hand is not asked for again (B1078)", function()
    -- 28% installed by hand at 70%: the one at 67% was passed over, the last one is still to come
    local doc = open(100, 144)
    TestRunner:assertEqual(plugin(doc, ladder({ install_progress = { 1.0 } }))(101, 102), "")
    TestRunner:assertEqual(plugin(doc, ladder({ install_progress = { 1.0 } }), { full = true, hold = true })(103), "")
    doc = open(143, 144)
    TestRunner:assertEqual(plugin(doc, ladder({ install_progress = { 1.0 } }))(144), "install")
end)

TestRunner:test("an X-Ray installed ahead goes back to where the reader reads, not to where they look", function()
    -- protection came back on: the newest was installed ahead of a reader at 70%, who now looks at page 10
    local doc = open(101, 144)
    local state = ladder({ live_progress = 1.0, live_posture_promoted = true })
    TestRunner:assertEqual(plugin(doc, state)(10), "install", "asked for at once: the step reads the place they read at")
    TestRunner:assertEqual(XrayAuto.jumpedFrom(doc.file), 101)
end)

TestRunner:test("a look starts no automatic build; reading on there does", function()
    local doc = open(41, 144)
    -- one checkpoint built, at 28%: the reader's next one is due where they look
    local go = plugin(doc, { rung_progress = { 0.28 }, live_progress = 0.28, auto_update = true, create_allowed = true })
    TestRunner:assertEqual(go(98, 99, 100, 101, 102), "", "a jump and four page turns: nothing is built for that place")
    TestRunner:assertEqual(go(103), "build", "the fifth")
end)

return TestRunner:summary()
