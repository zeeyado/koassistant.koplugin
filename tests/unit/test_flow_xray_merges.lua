--[[
Flow test (docs/test_automation_plan.md, layer 1): a merge, or the review of
duplicates, started from an open X-Ray leaves that X-Ray open (B1032).

Each of them closed the X-Ray before it had sent or changed anything, and only
a merge that worked opened it again: after a Cancel or a refused request the
reader stood on the book's page, and the reason was gone after a few seconds.

The browser's own "Link and merge…" rows, the merges and the review of
duplicates are the plugin's real code, on real files in a scratch folder; what
the provider answers alone is given here, and the dialogs are recorded
(tests/lib/ui_recorder.lua):

- every Cancel, Back and tap outside comes back to the X-Ray
- a refused request, half an answer and one that cannot be used say why, on a
  message that stays, with the X-Ray under it
- a merge that worked shows the X-Ray as it is now where the reader is: its
  first page, a list or an entry's page; it is not opened a second time
- started with no X-Ray open: a merge that worked opens it, one that failed
  opens nothing; the list of saved results goes only when the X-Ray opens

Run: lua tests/unit/test_flow_xray_merges.lua  (or lua tests/run_tests.lua --unit)
]]

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        plugin_dir .. "/koassistant/api/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end
setupPaths()
require("mock_koreader")

-- One Lua process runs every test file: this one loads its own copies of the
-- plugin's modules around its stand-ins and puts the earlier ones back
local loaded_before = {}
for name, mod in pairs(package.loaded) do
    if name:match("^koassistant%.") then loaded_before[name] = mod end
end
for name in pairs(loaded_before) do package.loaded[name] = nil end
local stood_in = {}
local function standIn(name, value)
    stood_in[#stood_in + 1] = { name = name, value = package.loaded[name] }
    package.loaded[name] = value
end
local function class()
    local C = {}
    function C:new(o) return setmetatable(o or {}, { __index = self }) end
    function C:extend(o) return setmetatable(o or {}, { __index = self }) end
    return C
end
local TMP_ROOT = "/tmp/koassistant_xray_merges_" .. tostring(os.time()) .. "_" .. tostring(math.random(100000))
local DOC, FIRST, SECOND = "/mock/The Lock.epub", "/mock/The Two Banks.epub", "/mock/The Old Toll.epub"
local function sidecar(path) return TMP_ROOT .. "/" .. path:match("([^/]+)%.epub$") .. ".sdr" end
for _idx, path in ipairs({ DOC, FIRST, SECOND }) do os.execute(string.format("mkdir -p %q", sidecar(path))) end
standIn("ui/event", class())
standIn("ui/widget/menu", class())
standIn("ui/widget/textwidget", {
    new = function(_self, o)
        return { getSize = function() return { w = #(o.text or "") * 8 } end, free = function() end }
    end,
})
standIn("device", {
    screen = {
        getWidth = function() return 800 end, getHeight = function() return 600 end,
        scaleBySize = function(_self, n) return n end, isColorEnabled = function() return false end,
        getSize = function() return { w = 800, h = 600 } end,
    },
    isTouchDevice = function() return false end, hasKeys = function() return false end,
})
standIn("ui/font", { getFace = function(_self, _name, size) return { size = size } end })
standIn("ui/size", { padding = { default = 0, large = 0, fullscreen = 0, button = 0 }, margin = { default = 0 },
    line = { thick = 1, medium = 1 }, border = { default = 1 } })
standIn("ui/network/manager", { runWhenConnected = function(_self, fn) fn() end, isOnline = function() return true end })
standIn("docsettings", {
    open = function() return { readSetting = function() end } end,
    getSidecarDir = function(_self, path) return sidecar(path) end,
    isHashLocationEnabled = function() return false end,
})
standIn("util", { makePath = function(dir) os.execute(string.format("mkdir -p %q", dir)) end })
standIn("luasettings", { open = function() return { readSetting = function() end, close = function() end } end })
standIn("mime", { b64 = function(s) return s end, unb64 = function(s) return s end })
standIn("apikeys", {})
-- (how a row with a second line is drawn is test_list_rows' matter)
standIn("koassistant.ui.list_rows", { fit = function() end, perPage = function() end })
local saved_reader_settings = rawget(_G, "G_reader_settings")
_G.G_reader_settings = {
    readSetting = function(_s, key, default)
        if key == "koassistant_artifact_index" then return { [DOC] = {}, [FIRST] = {}, [SECOND] = {} } end
        return default
    end,
    saveSetting = function() end, flush = function() end, isTrue = function() return false end,
    nilOrTrue = function() return true end,
}

local CHAT_WINDOW = "koassistant.ui.chatgptviewer"
require(CHAT_WINDOW)
local Recorder = require("ui_recorder")
local rec = Recorder.install({ CHAT_WINDOW })
local UIManager = require("ui/uimanager")
local TestRunner = require("test_runner"):new()

local RP = require("koassistant.api.response_parser")
local SDS = require("koassistant.storage.doc_settings")
local BTR = require("koassistant.tools.book_tool_runner")
local BookGroups = require("koassistant.books.book_groups")
local ActionCache = require("koassistant.artifacts.action_cache")
local XrayParser = require("koassistant.xray.xray_parser")
local XrayMerge = require("koassistant.xray.xray_merge")
local XrayBrowser = require("koassistant.xray.xray_browser")
local XRAY_BROWSER = "koassistant.xray.xray_browser"
SDS.resolve = function() return { readSetting = function() end } end
require("koassistant.chat.chat_history_manager").getChatsUnified = function() return {} end
-- (kept here, not printed: a merge that comes to nothing logs "FAILED", which a
-- look through the suite's output would take for a failed test; this logger is
-- this file's own)
local log = {}
for _idx, level in ipairs({ "info", "warn", "err" }) do
    require("koassistant.core.logger")[level] = function(...)
        local line = {}
        for i = 1, select("#", ...) do line[i] = tostring((select(i, ...))) end
        log[#log + 1] = table.concat(line, " ")
    end
end

print("")
print(string.rep("=", 50))
print("  Flow Tests: merges started from an open X-Ray")
print(string.rep("=", 50))

-- ---------------------------------------------------------------- the books
local MAIN = {
    { name = "Elias Marsh", aliases = { "the Keeper" }, role = "Toll keeper", description = "Keeps the toll box." },
    { name = "Old Marsh", aliases = { "the Keeper" }, role = "Keeper", description = "Sat with the lamp that winter." },
    { name = "Mira Tolland", role = "Clerk", description = "Counts the tolls." },
}
local EARLIER = { { name = "Mira Tolland", role = "Child", description = "Ran messages as a child." } }
local SECTIONS = { ["Part 1"] = { { name = "Odalys Quill", description = "Keeps the ledgers." } },
    ["Part 2"] = { { name = "Wren Sallow", description = "Ties the ropes." } } }
local function xray(list) return XrayParser.serialize({ type = "fiction", characters = list }) end
local function names(json_text)
    local out = {}
    for _idx, e in ipairs((XrayParser.parse(json_text) or {}).characters or {}) do out[#out + 1] = e.name end
    return table.concat(out, " | ")
end
local function inBook() return names(ActionCache.getXrayCache(DOC).result) end

-- What a request's answer is worth here: the text, or why there is none
local WHY = "HTTP 503: The model is overloaded. Please try again later."
local CANCELLED = "Request cancelled by user."
local answers, asked
local saved_query = BTR.queryWith
BTR.queryWith = function(_query_fn, _messages, _config, callback)
    asked = asked + 1
    local a = answers[asked] or answers[#answers]
    if a.text then callback(true, a.text) else callback(false, nil, a.err) end
end
local MERGED_SECTIONS = '{"type": "fiction", "characters": ['
    .. '{"name": "Odalys Quill", "description": "Keeps the ledgers."}, '
    .. '{"name": "Wren Sallow", "description": "Ties the ropes."}]}'
local BACKGROUND = '{"background_updates": [{"name": "Mira Tolland", "background": "As a child she ran messages."}]}'

local groups
BookGroups._setStoreForTests({
    readSetting = function() return groups end,
    saveSetting = function(_s, _key, v) groups = v end, flush = function() end,
})

local features
local opened  -- the X-Rays opened by the plugin (a second window over the first)
local plugin = {
    settings = { readSetting = function(_self, key) return key == "features" and features or nil end },
    updateConfigFromSettings = function() end,
    _groupXrayMergeKind = function(_self, file)
        local g = BookGroups.groupsFor(file)[1]
        return g and (BookGroups.kindOf(g) == BookGroups.KIND_PROJECT and "project" or "series") or nil
    end,
    _showLiveXray = function(_self, file) opened[#opened + 1] = file end,
    _refreshXrayAutoState = function() end,
}
local function config()
    return { provider = "anthropic", model = "claude-sonnet-5-6", provider_settings = {}, features = features }
end

-- The book as it stands before a run: its X-Ray, two section X-Rays, and its
-- place in a group of three whose other two have an X-Ray each
local function plant(kind)
    os.execute(string.format("rm -rf %q/*", sidecar(DOC)))
    groups = { version = 1, next_id = 2, groups = { { id = 1, name = "The Toll Road",
        ordered = kind ~= "project", kind = kind or "series", books = { FIRST, SECOND, DOC } } } }
    features = { provider = "anthropic", spoiler_free_chat = false, enable_book_text_extraction = true }
    answers, asked, opened = { { err = WHY } }, 0, {}
    -- (of the whole book: its sections may then go in with the book closed, and
    -- no page of an open book has to be stood in for)
    ActionCache.setXrayCache(DOC, xray(MAIN), 1.0, { model = "m", used_book_text = true })
    for _idx, path in ipairs({ FIRST, SECOND }) do
        ActionCache.setXrayCache(path, xray(EARLIER), 1.0, { model = "m", used_book_text = true })
    end
    for i, label in ipairs({ "Part 1", "Part 2" }) do
        assert(ActionCache.set(DOC, XrayMerge.sectionKeyFor(label), xray(SECTIONS[label]), 1.0,
            { model = "m", used_book_text = true, scope_label = label, scope_start_page = i * 10,
                scope_end_page = i * 10 + 9, scope_page_summary = "pp " .. i * 10 }), "the fixture: a section")
    end
end

-- The X-Ray open in its browser: the module's real functions on this view,
-- its list a stand-in that keeps what it was told to show
local view
local function open()
    local menu = { _widget = "xray list", item_table = {}, paths = {}, page = 1 }
    function menu:switchItemTable(title, items) self.title, self.item_table = title, items end
    view = setmetatable({
        xray_data = XrayParser.parse(ActionCache.getXrayCache(DOC).result),
        metadata = { book_file = DOC, title = "The Lock", book_author = "", plugin = plugin,
            configuration = config(), enable_emoji = false },
        nav_stack = {}, menu = menu, _ledger_gen = 0,
    }, { __index = XrayBrowser })
    package.loaded[XRAY_BROWSER] = view
    rec.stack = {}
    UIManager:show(menu)
    menu:switchItemTable(view:buildMainTitle(), view:buildCategoryItems())
    view.current_title = menu.title
    return view
end
-- One of the rows behind the open X-Ray's ☰, "Link and merge…"
local function start(row)
    local dialog
    local rows = view:_mergeGroupRows(function() UIManager:close(dialog) end)
    dialog = require("ui/widget/buttondialog"):new{ title = "Link and merge", buttons = rows }
    UIManager:show(dialog)
    for _idx, text in ipairs(rec:texts(dialog)) do
        if text:find(row, 1, true) == 1 then rec:tap(text, dialog) return end
    end
    error("no row " .. row .. " in: " .. table.concat(rec:texts(dialog), " | "), 2)
end
local function rowTexts()
    local out = {}
    for _idx, item in ipairs(view.menu.item_table) do out[#out + 1] = tostring(item.text) end
    return table.concat(out, " | ")
end
-- What stands on the screen from the bottom up, in a word each
local function onScreen()
    local out = {}
    for _idx, w in ipairs(rec.stack) do
        out[#out + 1] = view and w == view.menu and "X-Ray" or view and w == view._detail_viewer and "entry"
            or tostring(w.text or w.title):gsub("\n.*", "")
    end
    return table.concat(out, " > ")
end
local function onXray(what)
    TestRunner:assertTrue(rec:top() == view.menu and #rec.stack == 1, what .. ": the X-Ray is what the reader sees ("
        .. onScreen() .. ")")
    TestRunner:assertEqual(#opened, 0, what .. ": and it was not opened a second time")
end
-- The message on top says this, and stays until it is tapped
local function says(text, what)
    local w = rec:top()
    TestRunner:assertEqual(w and w.text, text, what)
    TestRunner:assertTrue(w and w.timeout == nil, (what or "") .. ": the message stays until it is tapped, not "
        .. tostring(w and w.timeout) .. " s")
    if w then UIManager:close(w) end
end
local function test(name, fn)
    TestRunner:test(name, function()
        local ok, err = pcall(fn)
        rec.stack = {}
        view = nil
        package.loaded[XRAY_BROWSER] = XrayBrowser
        if not ok then error(err, 0) end
    end)
end

-- ---------------------------------------------------------------- the tests
print("")
print("  [section X-Rays into the main one]")

local SECTION_ROW = "AI merge section X-Rays"
local function toMain()
    start(SECTION_ROW)
    rec:tap("AI merge 2 selected…")
    rec:tap("Merge into main X-Ray")
    if rec:has("AI merge anyway") then rec:tap("AI merge anyway") end
end

test("Cancel and a tap outside, at every step, come back to the X-Ray", function()
    plant()
    open()
    for _idx, leave in ipairs({ function() rec:tap("Cancel") end, function() rec:tapOutside() end }) do
        start(SECTION_ROW)
        leave()
        onXray("the sections to pick")
        start(SECTION_ROW)
        rec:tap("AI merge 2 selected…")
        leave()
        onXray("where they go")
    end
    TestRunner:assertEqual(asked, 0, "nothing was asked for")
end)

test("refused, half an answer, or no X-Ray at all: the reason stays, the X-Ray under it", function()
    plant()
    open()
    for _idx, case in ipairs({
        { { err = WHY }, "X-Ray merge failed: " .. WHY },
        { { text = MERGED_SECTIONS:sub(1, 120) .. RP.TRUNCATION_NOTICE },
            "X-Ray merge failed: the answer was cut off at its length limit" },
    }) do
        answers, asked = { case[1] }, 0
        toMain()
        TestRunner:assertEqual(asked, 1)
        says(case[2])
        onXray(case[2])
        TestRunner:assertEqual(inBook(), "Elias Marsh | Old Marsh | Mira Tolland", "nothing is changed")
    end
    -- an answer that is no X-Ray: the parser's own words behind the same head
    answers = { { text = "I cannot merge these." } }
    toMain()
    local said = rec:top()
    TestRunner:assertTrue(tostring(said.text):find("X-Ray merge failed: ", 1, true) == 1, tostring(said.text))
    says(said.text)
    onXray("an answer that is no X-Ray")
end)

test("the reader's own cancel is a short notice, the X-Ray under it", function()
    plant()
    open()
    answers = { { err = CANCELLED } }
    toMain()
    TestRunner:assertEqual(rec:top().text, "X-Ray merge failed: " .. CANCELLED)
    TestRunner:assertEqual(rec:top().timeout, 3, "it passes by itself")
    UIManager:close(rec:top())
    onXray("cancelled")
end)

test("merged: the open X-Ray shows what came, once, and the sections deleted leave it too", function()
    plant()
    open()
    answers = { { text = MERGED_SECTIONS } }
    toMain()
    TestRunner:assertEqual(inBook(), "Elias Marsh | Old Marsh | Mira Tolland | Odalys Quill | Wren Sallow")
    TestRunner:assertTrue(rec:has("Keep sections"), "the question about the sections: " .. onScreen())
    TestRunner:assertEqual(#opened, 0, "no second X-Ray under it")
    TestRunner:assertTrue(view.menu.item_table[1].mandatory == "5", "its first page counts them: " .. tostring(view.menu.item_table[1].mandatory))
    TestRunner:assertTrue(rowTexts():find("Section X-Rays", 1, true) ~= nil, "the fixture: a row for the sections (" .. rowTexts() .. ")")
    rec:tap("Delete the 2 merged sections")
    UIManager:close(rec:top())  -- (the notice that says so)
    onXray("merged")
    TestRunner:assertTrue(rowTexts():find("Section X-Rays", 1, true) == nil, "their row is gone: " .. rowTexts())
end)

test("a combined section X-Ray, or a merge begun in a list: the page the reader is on follows", function()
    plant()
    open()
    -- in the list of people
    for _idx, cat in ipairs(XrayParser.getCategories(view.xray_data)) do
        if cat.key == "characters" then view:showCategoryItems(cat) end
    end
    TestRunner:assertEqual(rowTexts(), "Elias Marsh | Old Marsh | Mira Tolland")
    answers = { { text = MERGED_SECTIONS } }
    toMain()
    rec:tap("Keep sections")
    TestRunner:assertEqual(rowTexts(), "Elias Marsh | Old Marsh | Mira Tolland | Odalys Quill | Wren Sallow", "the list")
    UIManager:close(rec:top())
    TestRunner:assertEqual(#opened, 0)
    view:navigateBack()
    TestRunner:assertTrue(view.menu.item_table[1].mandatory == "5", "and the first page behind it")
    -- a third section from the two: the X-Ray stays, its row counts three
    plant()
    open()
    answers = { { text = MERGED_SECTIONS } }
    start(SECTION_ROW)
    rec:tap("AI merge 2 selected…")
    rec:tap("Create combined section X-Ray (\"Part 1 – Part 2\")")
    if rec:has("AI merge anyway") then rec:tap("AI merge anyway") end
    UIManager:close(rec:top())
    onXray("a combined section")
    TestRunner:assertTrue(rowTexts():find("Section X-Rays (3", 1, true) ~= nil, rowTexts())
end)

print("")
print("  [another book, the series, the project]")

local BOOK_ROW = "AI merge with another book"
local function withFirst()
    start(BOOK_ROW)
    rec:tap("The Two Banks · The Toll Road, book 1")
    rec:tap("AI merge (1 request)")
end

test("with another book: Cancel, Back and every failure leave the X-Ray open", function()
    plant()
    open()
    start(BOOK_ROW)
    rec:tapOutside()
    onXray("a tap outside the list of books")
    for _idx, case in ipairs({
        { { err = WHY }, "AI merge failed: " .. WHY },
        { { text = BACKGROUND:sub(1, 60) .. RP.TRUNCATION_NOTICE }, "AI merge failed: the answer was cut off at its length limit" },
        { { text = "{}" }, "Nothing to merge: \"The Two Banks\" and this book share no people, places or concepts. Nothing was changed." },
    }) do
        answers, asked = { case[1] }, 0
        withFirst()
        says(case[2])
        onXray(case[2])
    end
    answers = { { text = "These are two fine books." } }
    withFirst()
    local said = rec:top()
    TestRunner:assertTrue(tostring(said.text):find("X-Ray merge failed: the model did not return a usable result.", 1, true) == 1,
        tostring(said.text))
    says(said.text)
    onXray("an answer that cannot be used")
end)

test("with another book, from an entry's page: it is drawn again with what came", function()
    plant()
    open()
    local mira = view.xray_data.characters[3]
    for _idx, cat in ipairs(XrayParser.getCategories(view.xray_data)) do
        if cat.key == "characters" then view:showCategoryItems(cat) end
    end
    view:showItemDetail(mira, "characters", "Mira Tolland")
    local page = view._detail_viewer
    TestRunner:assertTrue(page ~= nil and rec:top() == page, "the fixture: her page (" .. onScreen() .. ")")
    answers = { { text = BACKGROUND } }
    -- as the page's → Group popup starts it
    XrayMerge.startCrossBookFlow({ file = DOC, plugin = plugin, configuration = config(), title = "The Lock",
        author = "", reopen_live = true })
    rec:tap("The Two Banks · The Toll Road, book 1")
    rec:tap("AI merge (1 request)")
    TestRunner:assertTrue(not UIManager:isWidgetShown(page), "the page from before is gone")
    TestRunner:assertTrue(view._detail_viewer ~= page and UIManager:isWidgetShown(view._detail_viewer), "a new one stands in its place")
    TestRunner:assertTrue(tostring(view._detail_viewer.title):find("Mira Tolland", 1, true) ~= nil
        or tostring(view.location.item_name) == "Mira Tolland", "hers")
    TestRunner:assertEqual(#opened, 0)
end)

test("the series and the project: Cancel, and a request that is refused on the way", function()
    for _idx, kind in ipairs({ "series", "project" }) do
        plant(kind)
        open()
        local row = kind == "series" and "AI merge the series" or "AI merge the group into this book"
        local go = kind == "series" and "AI merge the series: 2 request(s)" or "AI merge all: 2 request(s)"
        start(row)
        rec:tap("Cancel")
        onXray(kind .. ", Cancel")
        start(row)
        rec:tap(go)
        while rec:top()._widget == "ui/widget/notification" do UIManager:close(rec:top()) end
        says(kind == "series" and "Stopped at \"The Two Banks\" into \"The Old Toll\": " .. WHY
            or "Stopped at \"The Two Banks\": " .. WHY, kind)
        for i = #rec.stack, 1, -1 do
            if rec.stack[i]._widget == "ui/widget/notification" then table.remove(rec.stack, i) end
        end
        onXray(kind .. ", refused")
        -- the second of the two is refused: what the first brought is there
        answers, asked = { { text = BACKGROUND }, { err = WHY } }, 0
        start(row)
        rec:tap(go)
        says(kind == "series" and "Stopped at \"The Old Toll\" into \"The Lock\": " .. WHY
            or "Stopped at \"The Old Toll\": " .. WHY, kind .. ", the second")
        TestRunner:assertEqual(#opened, 0, kind)
        TestRunner:assertTrue(UIManager:isWidgetShown(view.menu), kind .. ": the X-Ray is there")
        local mira = view.xray_data.characters[3]
        TestRunner:assertEqual(mira.background and #mira.background or 0, kind == "project" and 1 or 0,
            kind .. ": what is open is what the book holds")
        -- and both
        answers, asked = { { text = BACKGROUND } }, 0
        start(row)
        rec:tap(kind == "series" and "Re-run all: 2 request(s)" or go)
        TestRunner:assertEqual(#opened, 0, kind .. ", done")
        TestRunner:assertTrue(UIManager:isWidgetShown(view.menu) and #(view.xray_data.characters[3].background or {}) >= 1,
            kind .. ", done: the open X-Ray shows it")
    end
end)

print("")
print("  [duplicates]")

local DEDUP_ROW = "Find duplicate entities"
local PAIR = "Elias Marsh ↔ Old Marsh (shared alias)"

test("Close and every way back leave the X-Ray open", function()
    plant()
    open()
    start(DEDUP_ROW)
    rec:tap("Close")
    onXray("Close")
    start(DEDUP_ROW)
    rec:tapOutside()
    onXray("a tap outside")
    start(DEDUP_ROW)
    rec:tap("Merge two entities manually…")
    rec:tap("Cancel")
    onXray("Cancel in the picker")
end)

test("a refused AI merge: the reason stays, the list and the X-Ray under it", function()
    plant()
    open()
    start(DEDUP_ROW)
    rec:tap(PAIR)
    rec:tap("AI merge: combined description, keep \"Elias Marsh\"")
    -- (KOReader keeps a message over a list opened after it; here the order is
    -- the order of the calls)
    local message
    for _idx, w in ipairs(rec.stack) do
        if w.text == "AI merge failed: " .. WHY then message = w end
    end
    TestRunner:assertTrue(message ~= nil and message.timeout == nil, "the reason, until it is tapped: " .. onScreen())
    UIManager:close(message)
    for i = #rec.stack, 1, -1 do
        if rec.stack[i]._widget == "ui/widget/notification" then table.remove(rec.stack, i) end
    end
    TestRunner:assertTrue(rec:has(PAIR), "the list, to try again or merge without the AI: " .. onScreen())
    rec:tap("Close")
    onXray("Close")
end)

test("the question before an AI merge, cancelled: the pair again", function()
    plant()
    features.enable_book_text_extraction = nil
    open()
    start(DEDUP_ROW)
    rec:tap(PAIR)
    rec:tap("AI merge: combined description, keep \"Elias Marsh\"")
    TestRunner:assertTrue(rec:has("Allow once"), "the fixture: a question (" .. onScreen() .. ")")
    rec:tap("Cancel")
    TestRunner:assertTrue(rec:has("Merge: keep \"Elias Marsh\""), "the pair's own window: " .. onScreen())
    TestRunner:assertEqual(asked, 0)
end)

test("two entries merged: the open X-Ray shows it, and the review goes on", function()
    plant()
    open()
    for _idx, cat in ipairs(XrayParser.getCategories(view.xray_data)) do
        if cat.key == "characters" then view:showCategoryItems(cat) end
    end
    start(DEDUP_ROW)
    rec:tap(PAIR)
    rec:tap("Merge: keep \"Elias Marsh\"")
    TestRunner:assertEqual(inBook(), "Elias Marsh | Mira Tolland")
    TestRunner:assertTrue(rec:has("Close"), "the review goes on: " .. onScreen())
    rec:tap("Close")
    TestRunner:assertEqual(rowTexts(), "Elias Marsh | Mira Tolland", "the list the reader is in")
    TestRunner:assertTrue(UIManager:isWidgetShown(view.menu) and #opened == 0)
end)

print("")
print("  [started with no X-Ray open]")

test("merged: the X-Ray opens, the surface it was started from closed first; failed: nothing opens or closes", function()
    plant()
    local closed, changed = 0, 0
    local function run(into)
        XrayMerge.startFlow({ file = DOC, plugin = plugin, configuration = config(), title = "The Lock", author = "",
            reopen_live = true, close_browser = function() closed = closed + 1 end,
            list_changed = function() changed = changed + 1 end })
        rec:tap("AI merge 2 selected…")
        rec:tap(into)
        if rec:has("AI merge anyway") then rec:tap("AI merge anyway") end
        return closed .. " closed, " .. #opened .. " opened, " .. changed .. " changed"
    end
    local INTO_MAIN, COMBINED = "Merge into main X-Ray", "Create combined section X-Ray (\"Part 1 – Part 2\")"
    for _idx, into in ipairs({ INTO_MAIN, COMBINED }) do
        rec.stack = {}
        TestRunner:assertEqual(run(into), "0 closed, 0 opened, 0 changed", "refused: " .. into)
        TestRunner:assertEqual(rec:top().text, "X-Ray merge failed: " .. WHY)
    end
    -- a combined section: no X-Ray to open, the list has one more
    rec.stack = {}
    answers = { { text = MERGED_SECTIONS } }
    TestRunner:assertEqual(run(COMBINED), "0 closed, 0 opened, 1 changed", "a combined section")
    plant()
    rec.stack = {}
    answers = { { text = MERGED_SECTIONS } }
    TestRunner:assertEqual(run(INTO_MAIN), "1 closed, 1 opened, 1 changed", "merged")
    TestRunner:assertEqual(opened[1], DOC)
    -- a project that stops at its first book leaves the reader where they were as well
    plant("project")
    rec.stack = {}
    XrayMerge.startFanInFlow({ file = DOC, plugin = plugin, configuration = config(), title = "The Lock", author = "",
        reopen_live = true })
    rec:tap("AI merge all: 2 request(s)")
    TestRunner:assertEqual(#opened, 0, "a project stopped at its first book")
end)

-- Every step of such a run archives this same X-Ray, so a list that is full of
-- longer versions can lose the one from before it (B1010)
test("a project's question promises an undo only when the X-Ray from before the run stays in the list", function()
    local function said()
        rec.stack = {}
        XrayMerge.startFanInFlow({ file = DOC, plugin = plugin, configuration = config(), title = "The Lock", author = "" })
        local title = rec:top().title
        rec:tap("Cancel")
        return title:find("so the run can be undone from All versions.", 1, true) and "an undo"
            or title:find("the version from before it may no longer be in the list.", 1, true) and "perhaps none" or title
    end
    plant("project")
    ActionCache.setXrayCache(DOC, xray(MAIN), 0.5, { model = "m", used_book_text = true })
    features.xray_versions_kept = 3
    TestRunner:assertEqual(said(), "an undo", "two steps, an empty list")
    for _i = 1, 2 do
        ActionCache.pushXrayCheckpoint(DOC, { result = xray(EARLIER), progress_decimal = 1.0 }, 3)
    end
    TestRunner:assertEqual(said(), "perhaps none", "two steps, and two versions in the list that cover more")
    features.xray_versions_kept = 4
    TestRunner:assertEqual(said(), "an undo", "the same with room for one more")
end)

print("")
print("  [what all of these wrote into the log]")

test("books by their files, never a title or the name of an entry (B381)", function()
    local lines = table.concat(log, "\n"):gsub("/mock/[^/\n]+%.epub", "<file>")
    for _idx, own in ipairs({ "Marsh", "Tolland", "Quill", "Sallow", "Keeper", "The Two Banks", "The Old Toll", "The Lock" }) do
        TestRunner:assertTrue(lines:find(own, 1, true) == nil, own .. " in: " .. (lines:match("[^\n]*" .. own .. "[^\n]*") or ""))
    end
    for _idx, said in ipairs({ "merged two entries of characters", "found NO OVERLAP with <file>", "committed X-Ray", "FAILED" }) do
        TestRunner:assertTrue(lines:find(said, 1, true) ~= nil, "the runs above wrote of it: " .. said)
    end
end)

BTR.queryWith = saved_query
rec:restore()
_G.G_reader_settings = saved_reader_settings
for name in pairs(package.loaded) do
    if name:match("^koassistant%.") then package.loaded[name] = nil end
end
for name, mod in pairs(loaded_before) do package.loaded[name] = mod end
for i = #stood_in, 1, -1 do package.loaded[stood_in[i].name] = stood_in[i].value end
os.execute(string.format("rm -rf %q", TMP_ROOT))

TestRunner:summary()
return TestRunner.failed == 0
