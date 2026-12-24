-- An imported story guide kept with its book and brought along as the book is read
-- (koassistant/xray/story_guide_import.lua, B840): which view a reader has, what is written as
-- the book's live X-Ray and as the one rung ahead of it, and what a page turn costs.
--
-- The book is the unit fixture's invented text behind a stand-in document (a text cut into
-- pages), the cache is the plugin's real one on a folder of its own, and nothing here asks a
-- model for anything: a guide's views are made from its file alone.
--
-- Run: lua tests/unit/test_story_guide_follow.lua  (or lua tests/run_tests.lua --unit)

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
local plugin_dir = setupPaths()
require("mock_koreader")

-- A folder of this file's own for the book's files, and the stand-ins the cache and the notice
-- need. The suite runs every file in one process: everything replaced here is put back at the end.
local ROOT = "/tmp/koassistant_story_guide_test_" .. tostring(os.time()) .. "_" .. tostring(math.random(100000))
local SIDECAR = ROOT .. "/book.sdr"
local BOOK = ROOT .. "/book.epub"
os.execute(string.format("mkdir -p %q", SIDECAR))

local REPLACED = { "docsettings", "util", "device", "ui/uimanager", "ui/widget/notification",
    "koassistant.artifacts.action_cache", "koassistant.xray.story_guide_import" }
local before = {}
for _i, name in ipairs(REPLACED) do before[name] = package.loaded[name] end
local settings_before = _G.G_reader_settings
-- a module of the plugin loaded for the first time below keeps this file's stand-ins for good
-- (a folder that is deleted at the end): those are unloaded again, for the files that follow
local loaded_before = {}
for name in pairs(package.loaded) do loaded_before[name] = true end

_G.G_reader_settings = {
    readSetting = function(_self, key, default)
        if key == "document_metadata_folder" then return "doc" end
        return default
    end,
    saveSetting = function() end,
    isTrue = function() return false end,
    nilOrTrue = function() return true end,
    flush = function() end,
}
package.loaded["docsettings"] = {
    getSidecarDir = function() return SIDECAR end,
    isHashLocationEnabled = function() return false end,
}
package.loaded["util"] = { makePath = function(dir) os.execute(string.format("mkdir -p %q", dir)) end }
package.loaded["device"] = { screen = { getWidth = function() return 600 end, getHeight = function() return 800 end } }
local scheduled, notices = {}, {}
package.loaded["ui/uimanager"] = {
    scheduleIn = function(_self, delay, fn) scheduled[#scheduled + 1] = { delay = delay, fn = fn } end,
    show = function(_self, widget) notices[#notices + 1] = widget and widget.text end,
    nextTick = function(_self, fn) scheduled[#scheduled + 1] = { delay = 0, fn = fn } end,
}
package.loaded["ui/widget/notification"] = { new = function(_self, o) return o end }
package.loaded["koassistant.artifacts.action_cache"] = nil
package.loaded["koassistant.xray.story_guide_import"] = nil

local TestRunner = require("test_runner"):new()
local StoryGuide = require("koassistant.xray.story_guide")
local ActionCache = require("koassistant.artifacts.action_cache")
local Import = require("koassistant.xray.story_guide_import")
local XrayParser = require("koassistant.xray.xray_parser")
local XrayAuto = require("koassistant.xray.xray_auto")
local Doc = require("paged_text_doc")

local function readFile(name)
    local f = assert(io.open(plugin_dir .. "/tests/fixtures/story_guide/" .. name, "rb"))
    local content = f:read("*a")
    f:close()
    return content
end
local function exists(path)
    local f = io.open(path, "rb")
    if f then f:close() end
    return f ~= nil
end

-- the book's parts: a "## " line opens one (the first is the edition's own pages)
local PARTS = {}
for line in readFile("book.txt"):gmatch("[^\n]*\n") do
    if line:sub(1, 3) == "## " then PARTS[#PARTS + 1] = "" end
    PARTS[#PARTS] = PARTS[#PARTS] .. line
end
local TEXT = table.concat(PARTS)
local GUIDE_BYTES = readFile("guide.json")
local function partStart(n)
    local bytes = 0
    for i = 1, n - 1 do bytes = bytes + #PARTS[i] end
    return bytes
end
local CUTS = Doc.cuts(TEXT, { 0, partStart(2), partStart(3), partStart(4), partStart(5) }, 150)
-- the first page of part n (part 2 is the guide's first chapter)
local function pageOfPart(n)
    for page, bytes in ipairs(CUTS) do
        if bytes == partStart(n) then return page end
    end
end

-- a book's own settings, in memory
local stores = {}
Import._settings = function(file)
    local store = stores[file]
    if not store then
        store = { data = {} }
        function store:readSetting(key) return self.data[key] end
        function store:saveSetting(key, value) self.data[key] = value end
        function store:delSetting(key) self.data[key] = nil end
        stores[file] = store
    end
    return store
end

-- a reader with the book open on a page
local function reader(page, opts)
    opts = opts or {}
    local doc = Doc.new(TEXT, opts.cuts or CUTS, { file = BOOK, paged = opts.paged })
    doc.page = page or 1
    local features = opts.features or {}
    local plugin = {
        posture = opts.posture or "track",
        ui = { document = doc, doc_settings = { readSetting = function() return nil end } },
        settings = { readSetting = function() return features end },
        refreshed = 0,
    }
    function plugin.ui:getCurrentPage() return doc.page end
    function plugin:_xrayPosture() return self.posture end
    function plugin:_refreshXrayAutoState() self.refreshed = self.refreshed + 1 end
    return plugin, doc
end

local function fresh()
    ActionCache.deleteXray(BOOK)
    stores[BOOK] = nil
    os.remove(SIDECAR .. "/" .. Import.GUIDE_FILE)
    Import._forget()
    scheduled, notices = {}, {}
end

-- a guide imported by a reader on `page`
local function import(page, opts)
    fresh()
    local plugin, doc = reader(page, opts)
    local guide = assert(StoryGuide.read(GUIDE_BYTES))
    local read = Import.readBook(doc, guide)
    local ok, why = Import.keep({ plugin = plugin, file = BOOK, bytes = GUIDE_BYTES, guide = guide,
        read = read, mode = opts and opts.mode or "follow", source = "guide.storyguide" })
    return plugin, doc, ok, why
end

local function people(entry)
    local data = XrayParser.parse(entry.result)
    local names = {}
    for i, person in ipairs(data.characters or {}) do names[i] = person.name end
    table.sort(names)
    return table.concat(names, " | "), data
end

-- ------------------------------------------------------------------ which view

TestRunner:test("wanted: the first view, a chapter at a time forward, never back by itself", function()
    local s = { mode = "follow", count = 4, shares = { 0.3, 0.55, 0.8, 1 }, max_gap = 0.25 }
    s.shown, s.passed = nil, 2
    TestRunner:assertEqual(Import.wanted(s), 2, "nothing shown yet: up to the reader's place")
    s.shown, s.passed = 2, 2
    TestRunner:assertEqual(Import.wanted(s), nil, "the same chapter: nothing to do")
    s.shown, s.passed = 2, 3
    TestRunner:assertEqual(Import.wanted(s), 3, "the next chapter's end passed")
    s.shown, s.passed = 3, 1
    TestRunner:assertEqual(Import.wanted(s), nil, "a reader who goes back keeps what was read")
    s.shown, s.passed = 0, 0
    TestRunner:assertEqual(Import.wanted(s), nil, "before the first end")
end)

TestRunner:test("wanted: a jump over chapters is not followed on a page turn, a small one is, the reader's word always", function()
    local s = { mode = "follow", count = 6, shares = { 0.1, 0.2, 0.3, 0.6, 0.8, 1 }, max_gap = 0.25, capped = true }
    s.shown, s.passed = 1, 5
    local want, why = Import.wanted(s)
    TestRunner:assertEqual(want, nil, "four chapters and 70% of the book at once")
    TestRunner:assertEqual(why, "jump", "and why")
    s.shown, s.passed = 1, 3
    TestRunner:assertEqual(Import.wanted(s), 3, "two short chapters crossed while turning pages")
    s.shown, s.passed = 3, 4
    TestRunner:assertEqual(Import.wanted(s), 4, "the very next chapter, however long")
    s.shown, s.passed, s.manual = 1, 5, true
    TestRunner:assertEqual(Import.wanted(s), 5, "asked for: to the page")
    s.shown, s.passed = 5, 2
    TestRunner:assertEqual(Import.wanted(s), 2, "asked for: back too")
    s.shown, s.passed, s.capped, s.manual = 1, 5, nil, nil
    TestRunner:assertEqual(Import.wanted(s), 5, "not a page turn (the import itself): followed")
end)

TestRunner:test("wanted: everything where protection is off, and back to the place when it returns", function()
    local s = { mode = "follow", count = 4, shares = { 0.3, 0.55, 0.8, 1 }, shown = 2, passed = 2, whole = true }
    TestRunner:assertEqual(Import.wanted(s), "all", "protection off: the whole guide")
    s.shown = "all"
    TestRunner:assertEqual(Import.wanted(s), nil, "already everything")
    s.whole = false
    TestRunner:assertEqual(Import.wanted(s), 2, "protection on again: the reader's place")
    TestRunner:assertEqual(Import.wanted({ mode = "all", count = 4, shown = nil, passed = 1 }), "all",
        "a guide the reader chose to see whole")
    TestRunner:assertEqual(Import.wanted({ mode = "all", count = 4, shown = "all", passed = 1 }), nil, "stays whole")
end)

TestRunner:test("wanted: a text that could not be lined up is followed a chapter behind", function()
    local s = { mode = "rough", count = 4, shares = { 0.3, 0.55, 0.8, 1 }, shown = nil, passed = 3 }
    TestRunner:assertEqual(Import.wanted(s), 2, "one chapter back")
    s.passed = 0
    TestRunner:assertEqual(Import.wanted(s), 0, "never below the start")
    s.shown, s.passed = 2, 3
    TestRunner:assertEqual(Import.wanted(s), nil, "still one behind: nothing new")
end)

-- ------------------------------------------------------------------ keeping, following, removing

TestRunner:test("keep: the guide's file and its record are stored, and the view of the reader's place is the live X-Ray", function()
    -- the reader is on the first page of the book's part 4: the guide's chapters 1 and 2 are finished
    local _plugin, _doc, ok, why = import(pageOfPart(4))
    TestRunner:assertTrue(ok, "kept (" .. tostring(why) .. ")")
    TestRunner:assertTrue(exists(SIDECAR .. "/" .. Import.GUIDE_FILE), "the file as it was, beside the book")
    TestRunner:assertEqual(readFile("guide.json"), (function()
        local f = io.open(SIDECAR .. "/" .. Import.GUIDE_FILE, "rb")
        local d = f:read("*a")
        f:close()
        return d
    end)(), "byte for byte")
    local record = Import.record(BOOK)
    TestRunner:assertEqual(record.mode, "follow", "it follows the reader")
    TestRunner:assertEqual(#record.chapters, 4, "the chapters' ends")
    TestRunner:assertEqual(record.shown, 2, "two chapters finished")
    TestRunner:assertEqual(record.ahead, 3, "the rung is the chapter being read")
    TestRunner:assertEqual(record.title, "The Lantern at Oslet", "the guide's own book")
    TestRunner:assertEqual(record.fit.fit, "fits", "how it fitted")

    local live = ActionCache.getXrayCache(BOOK)
    TestRunner:assertTrue(ActionCache.isStoryGuide(live), "the live X-Ray is a guide's view")
    TestRunner:assertEqual(live.used_book_text, false, "nothing of the reader's text is in it")
    TestRunner:assertEqual(live.xray_status, "off", "no current state")
    TestRunner:assertEqual(ActionCache.get(BOOK, "xray").result, live.result, "under both of the X-Ray's keys")
    local names, data = people(live)
    TestRunner:assertEqual(names, "Harbour Watch | Mara Venn | the ferryman", "the people of two chapters, the ferryman still unnamed")
    TestRunner:assertEqual(#data.timeline, 2, "two chapter summaries")
    TestRunner:assertTrue(live.progress_decimal > 0 and live.progress_decimal < 1, "it covers part of the book")

    -- the lists of a book's saved results (the Book Hub, View Artifacts) name it as what it is
    local listed
    for _i, row in ipairs(ActionCache.getAvailableArtifacts(BOOK)) do
        if row.key == ActionCache.XRAY_CACHE_KEY then listed = row end
    end
    TestRunner:assertEqual(listed and listed.name, "Story guide", "listed as Story guide among the book's saved results")
    TestRunner:assertEqual(listed and listed.type_name, "X-Ray", "under the X-Ray's kind")

    local ladder = ActionCache.getXrayLadder(BOOK)
    TestRunner:assertEqual(#ladder, 1, "one rung")
    TestRunner:assertTrue(ActionCache.isStoryGuide(ladder[1]), "the guide's own")
    TestRunner:assertTrue(ladder[1].progress_decimal > live.progress_decimal, "ahead of the live view")
    TestRunner:assertTrue(people(ladder[1]):find("Teodor Brask", 1, true) ~= nil, "it holds who the ferryman is")
    TestRunner:assertEqual(#notices, 0, "no notice: the import says it itself")
end)

TestRunner:test("follow: a chapter's end passed on a page turn shows the next view and moves the rung", function()
    local plugin, doc = import(pageOfPart(3))
    TestRunner:assertEqual(Import.record(BOOK).shown, 1, "one chapter finished at the import")
    doc.page = pageOfPart(4) - 1
    TestRunner:assertFalse(Import.follow(plugin, { capped = true }), "the last page of the chapter: nothing yet")
    TestRunner:assertEqual(Import.record(BOOK).shown, 1, "still the first chapter's view")
    doc.page = pageOfPart(4)
    TestRunner:assertTrue(Import.follow(plugin, { capped = true }), "the page the next chapter opens")
    local record = Import.record(BOOK)
    TestRunner:assertEqual(record.shown, 2, "the second chapter's view")
    TestRunner:assertEqual(record.ahead, 3, "the rung moved on")
    TestRunner:assertEqual(people(ActionCache.getXrayCache(BOOK)), "Harbour Watch | Mara Venn | the ferryman", "its people")
    TestRunner:assertEqual(plugin.refreshed, 2, "the engine's page-turn state was told (the import, this step)")
    TestRunner:assertEqual(#notices, 0, "silent unless the reader asked for notices")
    doc.page = pageOfPart(2)
    TestRunner:assertFalse(Import.follow(plugin, { capped = true }), "paging back changes nothing")
    TestRunner:assertEqual(Import.record(BOOK).shown, 2, "what was read stays shown")
end)

TestRunner:test("follow: the last chapter ends with the book; before the first end the X-Ray is there and empty", function()
    local plugin, doc = import(1)
    local record = Import.record(BOOK)
    TestRunner:assertEqual(record.shown, 0, "nothing finished yet")
    local live = ActionCache.getXrayCache(BOOK)
    TestRunner:assertTrue(ActionCache.isStoryGuide(live), "the book has its guide's X-Ray all the same")
    local data = XrayParser.parse(live.result)
    TestRunner:assertTrue(type(data) == "table" and not data.error, "which the X-Ray's own reader accepts")
    TestRunner:assertEqual(#(data.characters or {}), 0, "with nobody in it yet")
    TestRunner:assertEqual(data.timeline, nil, "and no summary")
    TestRunner:assertEqual(live.progress_decimal, 0, "it covers nothing")
    TestRunner:assertEqual(record.ahead, 1, "the first chapter's view waits as the rung")
    doc.page = #CUTS
    Import.follow(plugin, { manual = true })
    TestRunner:assertEqual(Import.record(BOOK).shown, 3, "on the last page three chapters are finished: the fourth ends with the book")
    TestRunner:assertEqual(Import.record(BOOK).ahead, 4, "and is the rung")
end)

TestRunner:test("follow: after a jump the guide waits for the reader's word, and says so when it comes", function()
    local plugin, doc = import(pageOfPart(2), { features = { xray_auto_max_gap = 10 } })
    TestRunner:assertEqual(Import.record(BOOK).shown, 0, "at the first chapter's first page")
    doc.page = pageOfPart(5)
    local changed, why = Import.follow(plugin, { capped = true })
    TestRunner:assertFalse(changed, "three chapters at once on a page turn: not followed")
    TestRunner:assertEqual(why, "jump", "and why")
    TestRunner:assertEqual(Import.record(BOOK).shown, 0, "the view stays")
    TestRunner:assertEqual(Import.record(BOOK).ahead, 4, "the rung is the chapter the reader is in")
    TestRunner:assertTrue(Import.follow(plugin, { manual = true }), "asked for")
    TestRunner:assertEqual(Import.record(BOOK).shown, 3, "up to the page")
    TestRunner:assertEqual(notices[#notices], "Story guide: now through Three: The Ferryman.", "and told")
end)

TestRunner:test("follow: protection off shows the whole guide and says so; back on, the reader's place again", function()
    local plugin, doc = import(pageOfPart(3))
    plugin.posture = "full"
    TestRunner:assertTrue(Import.follow(plugin, { capped = true }), "protection off")
    local record = Import.record(BOOK)
    TestRunner:assertEqual(record.shown, "all", "everything")
    TestRunner:assertEqual(record.ahead, nil, "no rung: nothing is ahead")
    TestRunner:assertEqual(#ActionCache.getXrayLadder(BOOK), 0, "the ladder is empty")
    local live = ActionCache.getXrayCache(BOOK)
    TestRunner:assertEqual(live.progress_decimal, 1, "it covers the book")
    TestRunner:assertTrue(live.posture_promoted, "and is marked as shown ahead of the reader")
    TestRunner:assertTrue(people(live):find("Teodor Brask", 1, true) ~= nil, "the whole cast")
    TestRunner:assertEqual(notices[#notices], "Story guide: showing everything (spoiler protection off).", "never silently")
    plugin.posture = "track"
    doc.page = pageOfPart(3)
    TestRunner:assertTrue(Import.follow(plugin, { capped = true }), "protection on again")
    TestRunner:assertEqual(Import.record(BOOK).shown, 1, "back at the reader's place")
    TestRunner:assertEqual(ActionCache.getXrayCache(BOOK).posture_promoted, nil, "the mark is gone")
    TestRunner:assertEqual(notices[#notices], "Story guide: back at your position (spoiler protection on).", "and told")
    -- a notice is one line, cut at the screen's edge: each fits an e-reader's
    for _i, text in ipairs(notices) do
        TestRunner:assertTrue(#text <= 60, "a notice of one line (" .. #text .. " characters: " .. text .. ")")
    end
end)

TestRunner:test("a guide the reader chose to see whole stays whole", function()
    local plugin, doc = import(pageOfPart(2), { mode = "all" })
    TestRunner:assertEqual(Import.record(BOOK).shown, "all", "everything from the start")
    TestRunner:assertEqual(ActionCache.getXrayCache(BOOK).posture_promoted, nil, "by the reader's choice, not by a setting")
    doc.page = pageOfPart(4)
    TestRunner:assertFalse(Import.follow(plugin, { capped = true }), "page turns change nothing")
end)

TestRunner:test("another layout: the kept places, not the import's page numbers, decide", function()
    local plugin = import(pageOfPart(3))
    TestRunner:assertEqual(Import.record(BOOK).shown, 1, "one chapter at the import")
    -- the same book at a larger font size: more pages, cut elsewhere
    local cuts = Doc.cuts(TEXT, { 0, partStart(2), partStart(3), partStart(4), partStart(5) }, 70)
    local big, doc = reader(1, { cuts = cuts })
    local function first(n)
        for page, bytes in ipairs(cuts) do
            if bytes == partStart(n) then return page end
        end
    end
    TestRunner:assertTrue(first(4) ~= pageOfPart(4), "the chapter opens on another page there")
    doc.page = first(4) - 1
    TestRunner:assertFalse(Import.follow(big, { capped = true }), "a page before the chapter's end")
    doc.page = first(4)
    TestRunner:assertTrue(Import.follow(big, { capped = true }), "the page the next chapter opens, in this layout")
    TestRunner:assertEqual(Import.record(BOOK).shown, 2, "the second chapter's view")
    local _unused = plugin
end)

TestRunner:test("a book with fixed pages: a chapter's end is its share of the pages", function()
    fresh()
    local plugin, doc = reader(1, { paged = true, cuts = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9 } })
    local guide = assert(StoryGuide.read(GUIDE_BYTES))
    TestRunner:assertEqual(Import.readBook(doc, guide), nil, "its text is not read")
    TestRunner:assertTrue(Import.keep({ plugin = plugin, file = BOOK, bytes = GUIDE_BYTES, guide = guide,
        mode = "rough", source = "guide.storyguide" }), "kept")
    local record = Import.record(BOOK)
    TestRunner:assertEqual(record.chapters[1].xp, nil, "no place in the text")
    TestRunner:assertEqual(record.shown, 0, "nothing shown at the start")
    doc.page = 10
    Import.follow(plugin, { manual = true })
    -- three of four ends are passed by a page (the last is the book's end); roughly = one behind
    TestRunner:assertEqual(Import.record(BOOK).shown, 2, "on the last page: one chapter behind the three finished")
end)

TestRunner:test("remove: the views, the record and the file go; an X-Ray of the reader's own is never the guide's", function()
    import(pageOfPart(3))
    TestRunner:assertTrue(Import.inUse(BOOK), "in use")
    Import.remove(BOOK)
    TestRunner:assertFalse(Import.inUse(BOOK), "the record is gone")
    TestRunner:assertEqual(ActionCache.getXrayCache(BOOK), nil, "the live view is gone")
    TestRunner:assertEqual(ActionCache.get(BOOK, "xray"), nil, "under both keys")
    TestRunner:assertEqual(#ActionCache.getXrayLadder(BOOK), 0, "the rung is gone")
    TestRunner:assertFalse(exists(SIDECAR .. "/" .. Import.GUIDE_FILE), "the file is gone")

    -- a book with an X-Ray of the reader's own takes no guide, and loses nothing
    ActionCache.setXrayCache(BOOK, '{"type":"fiction","characters":[{"name":"Own Entry","description":"Mine."}]}', 0.4,
        { model = "some-model", used_book_text = true })
    local plugin, doc = reader(pageOfPart(3))
    local guide = assert(StoryGuide.read(GUIDE_BYTES))
    local ok, why = Import.keep({ plugin = plugin, file = BOOK, bytes = GUIDE_BYTES, guide = guide,
        read = Import.readBook(doc, guide), mode = "follow" })
    TestRunner:assertFalse(ok, "not kept")
    TestRunner:assertEqual(why, "own", "the book has an X-Ray of its own")
    TestRunner:assertFalse(exists(SIDECAR .. "/" .. Import.GUIDE_FILE), "nothing was written")
    TestRunner:assertTrue(ActionCache.getXrayCache(BOOK).result:find("Own Entry", 1, true) ~= nil, "the reader's X-Ray is as it was")
    Import.remove(BOOK)
    TestRunner:assertTrue(ActionCache.getXrayCache(BOOK) ~= nil, "and Remove leaves it alone")
    ActionCache.deleteXray(BOOK)
end)

-- ------------------------------------------------------------------ nothing else writes a guide's view

TestRunner:test("nothing but the import is written over a guide's view: no update, rebuild, merge or restored version", function()
    import(pageOfPart(3))
    local before_text = ActionCache.getXrayCache(BOOK).result
    local own = '{"type":"fiction","characters":[{"name":"A Model\'s Entry","description":"Built by a request."}]}'
    TestRunner:assertFalse(ActionCache.setXrayCache(BOOK, own, 0.6, { model = "some-model", used_book_text = true }),
        "a model's X-Ray is refused")
    TestRunner:assertFalse(ActionCache.set(BOOK, "xray", own, 0.6, { model = "some-model", producer = "manual" }),
        "under the action's own key too")
    TestRunner:assertEqual(ActionCache.getXrayCache(BOOK).result, before_text, "the guide's view is as it was")
    TestRunner:assertTrue(ActionCache.set(BOOK, "recap", "A recap.", 0.3, { model = "some-model" }),
        "another result of the book is written as ever")
    Import.remove(BOOK)
    TestRunner:assertTrue(ActionCache.setXrayCache(BOOK, own, 0.6, { model = "some-model", used_book_text = true }),
        "once the guide is removed the book takes an X-Ray of its own")
    ActionCache.deleteXray(BOOK)
    ActionCache.clear(BOOK, "recap")
end)

TestRunner:test("a reader's edit and the free carry leave a guide's view alone, and nothing of it is archived", function()
    import(pageOfPart(3))
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local before_text = ActionCache.getXrayCache(BOOK).result
    local ran = false
    local ok, why = WriteBack.editLiveXray(BOOK, function(data)
        ran = true
        data.characters[1].name = "Renamed"
        return true
    end)
    TestRunner:assertFalse(ok, "not edited")
    TestRunner:assertEqual(why, "story_guide", "and why")
    TestRunner:assertFalse(ran, "the edit is not even tried")
    TestRunner:assertEqual(ActionCache.getXrayCache(BOOK).result, before_text, "the view is as it was")
    TestRunner:assertEqual(ActionCache.getXrayCheckpointCount(BOOK), 0, "no archived version was made of it")
end)

TestRunner:test("a guide's entries are carried into no other book's X-Ray", function()
    import(pageOfPart(3))
    local XrayMerge = require("koassistant.xray.xray_merge")
    TestRunner:assertFalse(XrayMerge.carryOk(ActionCache.getXrayCache(BOOK), {}, nil, BOOK, nil), "a guide's view is no source")
    TestRunner:assertTrue(XrayMerge.carryOk({ result = "{}", used_book_text = false }, {}, nil, BOOK, nil),
        "an X-Ray of the reader's own still is")
end)

TestRunner:test("the checkpoint engine plans no paid work for a book that shows a guide, with Automatic X-Ray on too", function()
    import(pageOfPart(3))
    local XrayAuto = require("koassistant.xray.xray_auto")
    local live = ActionCache.get(BOOK, "xray")
    local ladder = ActionCache.getXrayLadder(BOOK)
    TestRunner:assertFalse(XrayAuto.eligibilityFromEntry(live, XrayParser.isJSON), "a guide's view is never updated")
    -- the engine's own question, as its fire asks it: the reader is past the guide's coverage
    local work = XrayAuto.planAutoWork({
        entry = live, ladder = ladder, base_progress = ActionCache.highestXrayLadderProgress(ladder),
        position = 0.9, is_json = XrayParser.isJSON, spacing = 0.1,
    })
    TestRunner:assertTrue(work.lineage_blocked, "nothing is built over or beside it")
    TestRunner:assertTrue(not work.build, "and no build is planned")
    -- an X-Ray of the reader's own at the same place is planned for as ever
    local own = XrayAuto.planAutoWork({
        entry = { result = '{"type":"fiction","characters":[]}', progress_decimal = 0.3 }, ladder = {},
        position = 0.9, is_json = XrayParser.isJSON, spacing = 0.1,
    })
    TestRunner:assertFalse(own.lineage_blocked == true, "the reader's own X-Ray is not blocked by this")
end)

-- ------------------------------------------------------------------ the page turn itself

-- a page comes on screen, as main.lua hands it on: the reader's place first, then the guide
local function show(plugin, doc, page)
    doc.page = page
    Import.onPage(plugin, page, XrayAuto.followPage(doc, page))
end

TestRunner:test("a page turn does arithmetic alone, and defers the work when a chapter's end is passed", function()
    -- small pages, so that a chapter is many of them
    local cuts = Doc.cuts(TEXT, { 0, partStart(2), partStart(3), partStart(4), partStart(5) }, 30)
    local function first(n)
        for page, bytes in ipairs(cuts) do
            if bytes == partStart(n) then return page end
        end
    end
    local plugin, doc = import(first(2), { cuts = cuts })
    XrayAuto.followPage(doc, first(2), true)
    scheduled = {}
    local texts = doc.calls.texts
    for page = first(2) + 1, first(3) - 1 do show(plugin, doc, page) end
    TestRunner:assertEqual(#scheduled, 0, "the pages inside the chapter, its last one too: nothing")
    show(plugin, doc, first(3))
    TestRunner:assertEqual(#scheduled, 1, "the page the next chapter opens: the step is put off the page turn")
    show(plugin, doc, first(3) + 1)
    TestRunner:assertEqual(#scheduled, 1, "once: not again while it waits")
    TestRunner:assertEqual(doc.calls.texts, texts, "no text of the book was read meanwhile")
    scheduled[1].fn()
    TestRunner:assertEqual(Import.record(BOOK).shown, 1, "the deferred step showed the chapter's view")
end)

-- B917: a jump may be a look ahead. The guide stays with the page the reader jumped from until
-- five pages were turned in a row at the new place; then it follows, however far, and says so.
TestRunner:test("a look ahead leaves the guide where it is; five page turns in a row there bring it along, with a notice", function()
    local cuts = Doc.cuts(TEXT, { 0, partStart(2), partStart(3), partStart(4), partStart(5) }, 30)
    local function first(n)
        for page, bytes in ipairs(cuts) do
            if bytes == partStart(n) then return page end
        end
    end
    local plugin, doc = import(first(3), { cuts = cuts, features = { xray_auto_max_gap = 10 } })
    XrayAuto.followPage(doc, first(3), true)
    TestRunner:assertEqual(Import.record(BOOK).shown, 1, "the first chapter is finished")
    TestRunner:assertTrue(first(5) - first(3) > 5, "the next step is a jump of many pages (" .. (first(5) - first(3)) .. ")")
    scheduled, notices = {}, {}
    show(plugin, doc, first(5))
    for i = 1, 4 do show(plugin, doc, first(5) + i) end
    TestRunner:assertEqual(#scheduled, 0, "a jump over a chapter and four page turns there: nothing")
    Import.settle(plugin)
    TestRunner:assertEqual(Import.record(BOOK).shown, 1, "a tap on a name there: the guide stays with the page jumped from")
    TestRunner:assertEqual(Import.record(BOOK).ahead, 4, "and its rung is the chapter on screen, for who is met there")
    -- back, and on from there: the guide goes on as if nothing had been
    show(plugin, doc, first(3))
    for page = first(3) + 1, first(4) do show(plugin, doc, page) end
    TestRunner:assertEqual(#scheduled, 1, "back where they read, the chapter's end passed there is followed")
    scheduled[1].fn()
    TestRunner:assertEqual(Import.record(BOOK).shown, 2, "one chapter on")
    TestRunner:assertEqual(#notices, 0, "without a word, as on every page turn")
    -- the same jump from the first chapter, and read on there
    plugin, doc = import(first(2), { cuts = cuts, features = { xray_auto_max_gap = 10 } })
    XrayAuto.followPage(doc, first(2))
    XrayAuto.readsHere(BOOK)
    scheduled, notices = {}, {}
    show(plugin, doc, first(5))
    for i = 1, 4 do show(plugin, doc, first(5) + i) end
    TestRunner:assertEqual(#scheduled, 0, "four page turns: not yet")
    show(plugin, doc, first(5) + 5)
    TestRunner:assertEqual(#scheduled, 1, "the fifth in a row: they read here")
    scheduled[1].fn()
    TestRunner:assertEqual(Import.record(BOOK).shown, 3, "followed over three chapters, more than the dial's share of the book")
    TestRunner:assertEqual(notices[1], "Story guide: now through Three: The Ferryman.", "and told")
end)

TestRunner:test("a book's open brings its guide to the reader's place; a book without a guide costs one look", function()
    local plugin, doc = import(pageOfPart(2))
    doc.page = pageOfPart(3)
    scheduled = {}
    Import.onOpen(plugin)
    TestRunner:assertEqual(#scheduled, 1, "one deferred step")
    scheduled[1].fn()
    TestRunner:assertEqual(Import.record(BOOK).shown, 1, "the chapter finished meanwhile")
    fresh()
    local other = reader(3)
    Import.onOpen(other)
    TestRunner:assertEqual(#scheduled, 0, "no guide: nothing scheduled")
    Import.onPage(other, 4)
    Import.onPage(other, 5)
    TestRunner:assertEqual(#scheduled, 0, "and page turns do nothing")
end)

-- ------------------------------------------------------------------ a setting changed, a view deleted

-- The fault of the first try in the real app (2026-12-08): spoiler protection was turned on
-- for a book that showed its whole guide, and the guide went on showing everything, whatever
-- was opened. Nothing below calls the step that brings a guide along: a setting changes, and
-- a reader turns a page or looks.
TestRunner:test("a page turn notices that spoiler protection was turned off or on, with no chapter's end passed", function()
    local cuts = Doc.cuts(TEXT, { 0, partStart(2), partStart(3), partStart(4), partStart(5) }, 30)
    local function first(n)
        for page, bytes in ipairs(cuts) do
            if bytes == partStart(n) then return page end
        end
    end
    local plugin, doc = import(first(3), { cuts = cuts })
    TestRunner:assertEqual(Import.record(BOOK).shown, 1, "one chapter finished at the import")
    TestRunner:assertTrue(first(4) - first(3) > 6, "the chapter being read is many pages long")
    scheduled = {}
    doc.page = first(3) + 1
    Import.onPage(plugin, doc.page)
    TestRunner:assertEqual(#scheduled, 0, "a page turn inside the chapter: nothing")

    plugin.posture = "full" -- the reader turns protection off, on any screen
    doc.page = first(3) + 2
    Import.onPage(plugin, doc.page)
    TestRunner:assertEqual(#scheduled, 1, "the next page turn asks, inside the chapter")
    TestRunner:assertTrue(scheduled[1].delay < 1, "and soon (" .. tostring(scheduled[1].delay) .. " s)")
    scheduled[1].fn()
    TestRunner:assertEqual(Import.record(BOOK).shown, "all", "the whole guide")
    TestRunner:assertEqual(notices[#notices], "Story guide: showing everything (spoiler protection off).", "said")
    scheduled = {}
    doc.page = first(3) + 3
    Import.onPage(plugin, doc.page)
    TestRunner:assertEqual(#scheduled, 0, "while everything is shown and nothing changes: nothing")

    plugin.posture = "track" -- and on again
    doc.page = first(3) + 4
    Import.onPage(plugin, doc.page)
    TestRunner:assertEqual(#scheduled, 1, "the next page turn asks again")
    scheduled[1].fn()
    TestRunner:assertEqual(Import.record(BOOK).shown, 1, "back at the reader's place")
    TestRunner:assertTrue(notices[#notices]:find("back at your position", 1, true) ~= nil, "and said")
    TestRunner:assertEqual(Import.record(BOOK).ahead, 2, "with the chapter being read as the rung again")
end)

TestRunner:test("settle: a guide that is looked at follows a changed setting at once, and costs no read when nothing changed", function()
    local plugin = import(pageOfPart(3))
    TestRunner:assertFalse(Import.settle(plugin, BOOK), "nothing changed: nothing to do")
    plugin.posture = "full"
    TestRunner:assertTrue(Import.settle(plugin, BOOK), "protection off, no page turned: brought along when looked at")
    TestRunner:assertEqual(Import.record(BOOK).shown, "all", "the whole guide")
    plugin.posture = "track"
    TestRunner:assertTrue(Import.settle(plugin), "and back (the open book is meant when none is named)")
    TestRunner:assertEqual(Import.record(BOOK).shown, 1, "the reader's place")

    -- a look that changes nothing reads nothing of the book's files: a tapped name asks this
    local reads = 0
    local real_get, real_ladder = ActionCache.getXrayCache, ActionCache.getXrayLadder
    ActionCache.getXrayCache = function(...) reads = reads + 1; return real_get(...) end
    ActionCache.getXrayLadder = function(...) reads = reads + 1; return real_ladder(...) end
    local changed = Import.settle(plugin, BOOK)
    ActionCache.getXrayCache, ActionCache.getXrayLadder = real_get, real_ladder
    TestRunner:assertFalse(changed, "nothing to do")
    TestRunner:assertEqual(reads, 0, "and no file of the book was read for it")

    TestRunner:assertFalse(Import.settle(plugin, ROOT .. "/another.epub"), "another book than the open one: not this step's")
    TestRunner:assertEqual(Import.record(BOOK).shown, 1, "the open book's guide is as it was")
end)

TestRunner:test("the X-Ray page that is open on the book takes the new view", function()
    local plugin = import(pageOfPart(3))
    local reloaded = {}
    local before_browser = package.loaded["koassistant.xray.xray_browser"]
    package.loaded["koassistant.xray.xray_browser"] = {
        reloadLiveMain = function(_self, file) reloaded[#reloaded + 1] = file end,
    }
    plugin.posture = "full"
    Import.settle(plugin, BOOK)
    local after_change = #reloaded
    Import.settle(plugin, BOOK)
    package.loaded["koassistant.xray.xray_browser"] = before_browser
    TestRunner:assertEqual(after_change, 1, "told once when the view changed")
    TestRunner:assertEqual(reloaded[1], BOOK, "for this book")
    TestRunner:assertEqual(#reloaded, 1, "and not when nothing changed")
end)

TestRunner:test("a guide whose view was deleted from another screen is taken out with it, and stands in nobody's way", function()
    local plugin = import(pageOfPart(3))
    TestRunner:assertTrue(Import.active(plugin), "the book's X-Ray is its guide's")
    -- "Delete all" for the book, from the Book Hub or the list of saved results
    ActionCache.clearAll(BOOK)
    Import.changed(BOOK) -- the cache's own word (main.lua hands it on)
    TestRunner:assertFalse(Import.active(plugin), "no longer")
    TestRunner:assertFalse(Import.inUse(BOOK), "the record went with the view")
    TestRunner:assertFalse(exists(SIDECAR .. "/" .. Import.GUIDE_FILE), "and the file")
    local changed, why = Import.follow(plugin, { manual = true })
    TestRunner:assertFalse(changed, "nothing is written back")
    TestRunner:assertEqual(why, "none", "the book has no guide")
    TestRunner:assertEqual(ActionCache.getXrayCache(BOOK), nil, "the book has no X-Ray")

    -- the module's own writes are not such news: a view written by the guide's own step
    plugin = import(pageOfPart(3))
    local told = 0
    local hook_before = ActionCache.on_xray_edited
    ActionCache.on_xray_edited = function(file)
        told = told + 1
        Import.changed(file)
    end
    plugin.posture = "full"
    local ok_settle = Import.settle(plugin, BOOK)
    ActionCache.on_xray_edited = hook_before
    TestRunner:assertTrue(ok_settle and told > 0, "the cache told of the new view (" .. told .. " times)")
    TestRunner:assertTrue(Import.active(plugin), "and the guide is still the book's")
    TestRunner:assertEqual(Import.record(BOOK).shown, "all", "showing what its step wrote")
end)

TestRunner:test("a view is never written over an X-Ray of the reader's own", function()
    local plugin = import(pageOfPart(3))
    local record = Import.record(BOOK)
    local guide = assert(Import.guide(BOOK))
    -- the guide's view replaced behind its back (a sidecar from another device)
    ActionCache.deleteXray(BOOK)
    local own = '{"type":"fiction","characters":[{"name":"Own Entry","description":"Mine."}]}'
    ActionCache.setXrayCache(BOOK, own, 0.4, { model = "some-model", used_book_text = true })
    TestRunner:assertFalse(Import.show({ file = BOOK, ui = plugin.ui, document = plugin.ui.document,
        record = record, guide = guide, want = 2, pages = {} }), "refused")
    TestRunner:assertTrue(ActionCache.getXrayCache(BOOK).result:find("Own Entry", 1, true) ~= nil, "the reader's X-Ray is as it was")
    ActionCache.deleteXray(BOOK)
end)

-- ------------------------------------------------------------------ what the X-Ray's own code makes of a view

TestRunner:test("a view is an X-Ray the plugin's own parser reads: people with their ties, places, terms, summaries", function()
    import(pageOfPart(2), { mode = "all" })
    local data = XrayParser.parse(ActionCache.getXrayCache(BOOK).result)
    TestRunner:assertEqual(data.error, nil, "it parses")
    TestRunner:assertEqual(data.type, "fiction", "as fiction")
    local keys = {}
    for _i, category in ipairs(XrayParser.getCategories(data)) do
        if #category.items > 0 then keys[#keys + 1] = category.key end
    end
    table.sort(keys)
    TestRunner:assertEqual(table.concat(keys, " "), "characters lexicon locations timeline", "the categories that hold something")
    local mara
    for _i, person in ipairs(data.characters) do
        if person.name == "Mara Venn" then mara = person end
    end
    TestRunner:assertTrue(mara ~= nil, "a person")
    TestRunner:assertTrue(type(mara.connections) == "table" and #mara.connections >= 1, "with her ties")
    local detail = XrayParser.formatItemDetail(mara, "characters")
    TestRunner:assertTrue(detail:find("A river pilot", 1, true) ~= nil, "and an entry page that holds her line")
end)

os.execute(string.format("rm -rf %q", ROOT))
local first_loaded = {}
for name in pairs(package.loaded) do
    if not loaded_before[name] and name:sub(1, 12) == "koassistant." then first_loaded[#first_loaded + 1] = name end
end
for _i, name in ipairs(first_loaded) do package.loaded[name] = nil end
for _i, name in ipairs(REPLACED) do package.loaded[name] = before[name] end
_G.G_reader_settings = settings_before
return TestRunner:summary()
