-- #116 / B393: carried entries inside the X-Ray categories, and the carried
-- list opening by category. These run the browser's own page builders against
-- a recording menu (no KOReader widgets), so a page that would crash or list
-- the wrong rows fails here and not on the device:
--   * dial off: every page is what it was (counts, titles, rows)
--   * dial on: a category row counts both ("2 + 3"), a category with carried
--     entries only appears, a category page lists its own entries, the header,
--     then that kind's carried entries in name order with role and source
--   * the carried list opens on category rows; "All" is the old flat page
--   * after a carried-list edit the page on screen and the pages under it are
--     rebuilt, and an emptied page pops back
--   * project groups get their own wording
--   * the lists of entries: a line of description under each name (the role
--     beside the name, the source at the row's end, the line worded when the
--     row is drawn), or the names alone with the right column they had; a
--     described page's row count stays that page's own
--   * a part of events (B1158): its list has the chapter in bold and the event
--     in the two lines under it, in a look of its own that goes with the page;
--     its page to read has every event whole under its chapter; the part's row
--     on the first page and a jump open the page, never the list
--
-- Run: lua tests/unit/test_xray_browser_carried.lua  (or lua tests/run_tests.lua --unit)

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
local TestRunner = require("test_runner"):new()

-- ------------------------------------------------------------------ stubs
-- One Lua process runs every test file: everything replaced here is put back
-- at the end.
local saved = {}
local function stub(name, value)
    saved[#saved + 1] = { name = name, value = package.loaded[name] }
    package.loaded[name] = value
end
local function class()
    local C = {}
    function C:new(o) return setmetatable(o or {}, { __index = self }) end
    function C:extend(o) return setmetatable(o or {}, { __index = self }) end
    return C
end
for _idx, name in ipairs({ "ui/event", "ui/widget/menu", "ui/widget/textviewer",
        -- named by the row engine when it loads; nothing is drawn here
        "ui/widget/horizontalgroup", "ui/widget/overlapgroup", "ui/widget/verticalspan",
        "ui/widget/container/leftcontainer", "ui/widget/container/rightcontainer" }) do
    if not package.loaded[name] then stub(name, class()) end
end
-- The right-column fitter measures text: eight units a byte is enough here
stub("ui/widget/textwidget", {
    new = function(_self, o)
        return { getSize = function() return { w = #(o.text or "") * 8 } end, free = function() end }
    end,
})
local util = require("util")
local saved_split = rawget(util, "splitToChars")
rawset(util, "splitToChars", function(text)
    local chars = {}
    for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do chars[#chars + 1] = ch end
    return chars
end)
-- The browser keeps the screen it finds when it loads. An earlier test file
-- may have left another "device" in place, so this one brings its own.
stub("device", {
    screen = {
        getWidth = function() return 800 end,
        getHeight = function() return 600 end,
        scaleBySize = function(_self, n) return n end,
    },
    isTouchDevice = function() return false end,
    hasKeys = function() return false end,
})
stub("ui/font", { getFace = function() return {} end })
stub("ui/size", { padding = { default = 0, large = 0, fullscreen = 0 }, margin = { default = 0 },
    line = { thick = 1 }, border = { default = 1 }, span = { horizontal_default = 10 } })

-- The group the open book is in, and the dial's value, set per test
local group_kind = "series"
local GROUP_BOOKS = { "/b/vol1.epub", "/b/vol2.epub", "/b/vol3.epub" }
local second_kind -- a second group of the book's (B419)
local function stubGroups()
    local list = { { id = "g1", name = "The Saga", kind = group_kind, books = GROUP_BOOKS } }
    if second_kind then list[2] = { id = "g2", name = "Harbour Papers", kind = second_kind, books = GROUP_BOOKS } end
    return list
end
stub("koassistant.books.book_groups", {
    KIND_SERIES = "series", KIND_PROJECT = "project", KIND_PLAIN = "plain",
    groupsFor = stubGroups,
    kindOf = function(g) return g.kind end,
    -- the store's rule over these groups (test_book_groups checks the real one)
    carriedSourceLabeler = function()
        local pos = {}
        for _idx, g in ipairs(stubGroups()) do
            if g.kind == "series" then
                for i, p in ipairs(g.books or {}) do pos[p] = pos[p] or i end
            end
        end
        return function(s)
            if pos[s.file] then return "Book " .. pos[s.file], true end
            return s.source or "", false
        end
    end,
})
local dial
local SDS = require("koassistant.storage.doc_settings")
local saved_resolve = SDS.resolve
SDS.resolve = function()
    return { readSetting = function(_self, key)
        if key == "koassistant_book_xray_carried" then return dial end
        return nil
    end }
end
-- The artifact cache loads against the minimal mocks the other test files use
_G.G_reader_settings = _G.G_reader_settings or {
    _store = {},
    readSetting = function(self, key, default)
        local v = self._store[key]
        if v == nil then return default end
        return v
    end,
    saveSetting = function(self, key, value) self._store[key] = value end,
    flush = function() end,
}
package.loaded["docsettings"] = package.loaded["docsettings"] or {
    getSidecarDir = function(_self, _doc_path, _force) return "/tmp" end,
    isHashLocationEnabled = function() return false end,
}
local ActionCache = require("koassistant.artifacts.action_cache")
local saved_artifacts = ActionCache.getAvailableArtifactsWithPinned
ActionCache.getAvailableArtifactsWithPinned = function() return {} end
-- The book's never-merge list, in memory: the carried list reads it each time
-- it opens (the review of likely matches), and no test may read a real file
local never_pairs = {}
local saved_get_never, saved_add_never, saved_remove_never = ActionCache.getNeverMergePairs,
    ActionCache.addNeverMergePair, ActionCache.removeNeverMergePair
ActionCache.getNeverMergePairs = function() return never_pairs end
ActionCache.addNeverMergePair = function(_file, a, b) never_pairs[#never_pairs + 1] = { a, b } return true end
ActionCache.removeNeverMergePair = function(_file, a, b)
    for i = #never_pairs, 1, -1 do
        if never_pairs[i][1] == a and never_pairs[i][2] == b then table.remove(never_pairs, i) end
    end
    return true
end

local had_browser = package.loaded["koassistant.xray.xray_browser"]
package.loaded["koassistant.xray.xray_browser"] = nil
-- The row engine keeps the widgets it finds when it loads: the browser loads
-- it here, against this file's stand-ins, and it goes with them at the end
local had_list_rows = package.loaded["koassistant.ui.list_rows"]
package.loaded["koassistant.ui.list_rows"] = nil
local XrayBrowser = require("koassistant.xray.xray_browser")
local XrayParser = require("koassistant.xray.xray_parser")

-- ------------------------------------------------------------------ fixture
local function xray()
    local data = XrayParser.parse([[{ "type": "fiction",
        "characters": [
            {"name": "Zora", "role": "Lead", "description": "This book's lead."},
            {"name": "Abel", "role": "Rival", "description": "This book's rival."}
        ],
        "locations": [{"name": "The Ford", "description": "A crossing."}],
        "current_state": {"summary": "now"}
    }]])
    data[XrayParser.DORMANT_KEY] = {
        { name = "Tove", role = "Netmender", category = "characters", source = "Volume One", file = "/b/vol1.epub",
          description = "Mended the nets." },
        { name = "brandt", category = "characters", source = "Volume Two", file = "/b/vol2.epub" },
        { name = "Kell", role = "Harbormaster", category = "key_figures", source = "A Companion", file = "/x/companion.epub" },
        { name = "Saltrest", category = "locations", source = "Volume One", file = "/b/vol1.epub" },
        { name = "Runecraft", category = "lexicon", source = "Volume Two", file = "/b/vol2.epub" },
        { name = "Emergence", category = "core_concepts", source = "A Companion", file = "/x/companion.epub" },
    }
    return data
end

local function browser(data, features)
    local menu = { item_table = {}, paths = {} }
    function menu:switchItemTable(title, items)
        self.title = title
        self.item_table = items
    end
    return setmetatable({
        xray_data = data or xray(),
        metadata = { book_file = "/b/vol3.epub", plugin = {}, enable_emoji = false,
            configuration = { features = features or {} }, title = "Volume Three" },
        nav_stack = {},
        menu = menu,
        _ledger_gen = 0,
    }, { __index = XrayBrowser })
end

local function rowByText(items, text)
    for i, it in ipairs(items) do
        if it.text == text then return it, i end
    end
    return nil
end
local function texts(items)
    local out = {}
    for i, it in ipairs(items) do out[i] = it.text end
    return table.concat(out, "|")
end
-- The lists of entries as names alone (Settings: X-Ray, Entry Lists): the
-- role and the source share the row's right column
local function namesBrowser(data) return browser(data, { xray_entry_lists = "names" }) end
-- A carried row's right column is fitted when the Menu shows the row
local function right(item)
    if item.mandatory_func then return item.mandatory_func() end
    return item.mandatory
end
local function categoryOf(b, key)
    for _idx, cat in ipairs(XrayParser.getCategories(b.xray_data)) do
        if cat.key == key then return cat end
    end
end

-- ------------------------------------------------------------------ tests
print("")
print("  [" .. "dial off: the pages are what they were" .. "]")

TestRunner:test("root counts, no category for carried-only kinds, the carried row", function()
    dial, group_kind = "list", "series"
    local b = browser()
    local items = b:buildCategoryItems()
    TestRunner:assertEqual(rowByText(items, "Cast").mandatory, "2")
    TestRunner:assertEqual(rowByText(items, "World").mandatory, "1")
    TestRunner:assertEqual(rowByText(items, "Lexicon"), nil, "this book has no terms of its own")
    TestRunner:assertEqual(rowByText(items, "From earlier books").mandatory, "6")
end)

TestRunner:test("a category page lists this book's own entries only", function()
    dial = "list"
    local b = browser()
    b:showCategoryItems(categoryOf(b, "characters"))
    TestRunner:assertEqual(b.menu.title, "Cast (2)")
    TestRunner:assertEqual(texts(b.menu.item_table), "Zora|Abel", "the model's order, nothing else")
end)

print("")
print("  [" .. "dial on: carried entries inside the categories" .. "]")

TestRunner:test("root rows count both and a carried-only category appears", function()
    dial, group_kind = "categories", "series"
    local b = browser()
    local items = b:buildCategoryItems()
    TestRunner:assertEqual(rowByText(items, "Cast").mandatory, "2 + 3", "a nonfiction figure files under Cast")
    TestRunner:assertEqual(rowByText(items, "World").mandatory, "1 + 1")
    TestRunner:assertEqual(rowByText(items, "Lexicon").mandatory, "0 + 1", "carried terms show though this book has none yet")
    TestRunner:assertEqual(rowByText(items, "Current State").mandatory, "", "the status block is untouched")
    TestRunner:assertEqual(rowByText(items, "From earlier books").mandatory, "6", "the carried list stays")
end)

TestRunner:test("a category page: own entries, the header, then carried entries by name", function()
    dial = "categories"
    local b = browser()
    b:showCategoryItems(categoryOf(b, "characters"))
    TestRunner:assertEqual(b.menu.title, "Cast (2 + 3)")
    TestRunner:assertEqual(texts(b.menu.item_table), "Zora|Abel|From earlier books (3)|brandt|Kell|Tove",
        "own entries keep the model's order; carried ones are in name order, case ignored")
    local items = b.menu.item_table
    TestRunner:assertEqual(items[2].separator, true, "a line closes this book's own rows")
    TestRunner:assertEqual(items[3].bold, true, "the header")
    TestRunner:assertEqual(items[3].list_row.heading, true,
        "among bold names it is drawn as a heading: regular weight, low on its line")
    TestRunner:assertEqual(type(items[3].callback), "function", "a row that does nothing")
    -- The second line (the default): the role beside the name, where the
    -- entry comes from at the row's end, the start of its text underneath
    TestRunner:assertEqual(items[1].list_row.beside, "Lead")
    TestRunner:assertEqual(items[1].list_row.right, nil, "this book's own row names no source")
    TestRunner:assertEqual(items[1].list_row.detail(), "This book's lead.")
    TestRunner:assertEqual(right(items[1]), nil, "and has no right column")
    TestRunner:assertEqual(items[6].list_row.beside, "Netmender")
    TestRunner:assertEqual(items[6].list_row.right(), "Book 1", "the book's number in the series")
    TestRunner:assertEqual(items[6].list_row.detail(), "Mended the nets.")
    TestRunner:assertEqual(right(items[6]), nil)
    TestRunner:assertEqual(items[4].list_row.beside, nil, "no role")
    TestRunner:assertEqual(items[4].list_row.right(), "Book 2")
    TestRunner:assertEqual(items[4].list_row.detail(), "", "no text: the row keeps its name alone")
    TestRunner:assertEqual(items[5].list_row.beside, "Harbormaster")
    TestRunner:assertEqual(items[5].list_row.right(), "A Companion",
        "a source outside the series is named by its title")
    -- A carried row opens the carried entry's page, walking this page's carried rows
    local opened
    b.showDormantDetail = function(_self, idx, stub, nav) opened = { idx = idx, stub = stub, nav = nav } end
    items[6].callback()
    TestRunner:assertEqual(opened.stub.name, "Tove")
    TestRunner:assertEqual(opened.idx, 1, "its raw ledger index, for the edit actions")
    TestRunner:assertEqual(#opened.nav.rows, 3, "the arrows walk this category's carried rows")
    TestRunner:assertEqual(opened.nav.index, 3)
end)

TestRunner:test("names alone: the same rows, the role and the source in the right column", function()
    dial, group_kind = "categories", "series"
    local b = namesBrowser()
    b:showCategoryItems(categoryOf(b, "characters"))
    local items = b.menu.item_table
    TestRunner:assertEqual(texts(items), "Zora|Abel|From earlier books (3)|brandt|Kell|Tove")
    TestRunner:assertEqual(items[3].bold, true, "the header is the bold row it was")
    TestRunner:assertEqual(items[3].list_row, nil)
    TestRunner:assertEqual(items[1].list_row, nil, "no second line")
    TestRunner:assertEqual(right(items[1]), "Lead")
    TestRunner:assertEqual(right(items[6]), "Netmender · Book 1", "role, then the book's number in the series")
    TestRunner:assertEqual(items[6].list_row, nil)
    TestRunner:assertEqual(right(items[4]), "Book 2", "no role: the source alone")
    TestRunner:assertEqual(right(items[5]), "Harbormaster · A Companion",
        "a source outside the series is named by its title")
end)

TestRunner:test("names alone on a phone held sideways: no row's end fills the screen once it is upright", function()
    -- (a list keeps its rows when the screen turns, and KOReader ends the app
    -- where a row leaves its name no room; eight units a byte in this file)
    dial, group_kind = "categories", "project"
    local screen, long = package.loaded["device"].screen, ("a history of two towns "):rep(20)
    local getWidth, getHeight = screen.getWidth, screen.getHeight
    screen.getWidth, screen.getHeight = function() return 2400 end, function() return 1080 end
    local ok, err = pcall(function()
        local data = xray()
        for _idx, item in ipairs(data.characters) do item.role, item.aliases = long, { long } end
        data.timeline = { { event = "Zora leaves", chapter = long } }
        for _idx, stub in ipairs(data[XrayParser.DORMANT_KEY]) do
            stub.source = long
            if stub.role then stub.role = long end
        end
        local b = namesBrowser(data)
        local function check(what, items)
            local seen = 0
            for _idx, item in ipairs(items) do
                local words = right(item) or ""
                if #words > 40 then seen = seen + 1 end
                TestRunner:assertTrue(#words * 8 <= 1080 * 0.7, what .. ": " .. item.text .. " " .. #words * 8)
            end
            TestRunner:assertTrue(seen > 0, what .. " has long words to cut")
        end
        b:showCategoryItems(categoryOf(b, "characters"))
        check("characters", b.menu.item_table)
        b:showCategoryItems(categoryOf(b, "timeline"))
        TestRunner:assertEqual(right(b.menu.item_table[1]), nil, "a list of events: nothing at a row's end")
        check("the carried list", b:_buildDormantItems())
        b:showSearchResults("tove")
        check("the search", b.menu.item_table)
        b:showDormantLinkPicker(1, data[XrayParser.DORMANT_KEY][1])
        check("the picker", b.menu.item_table)
    end)
    screen.getWidth, screen.getHeight = getWidth, getHeight
    if not ok then error(err, 0) end
end)

TestRunner:test("nothing set is the dial on: in their categories, and the carried list stays", function()
    dial, group_kind = nil, "series"
    local b = browser()
    local items = b:buildCategoryItems()
    TestRunner:assertEqual(rowByText(items, "Cast").mandatory, "2 + 3", "the default counts both")
    TestRunner:assertEqual(rowByText(items, "From earlier books").mandatory, "6", "and keeps the list")
    b:showCategoryItems(categoryOf(b, "characters"))
    TestRunner:assertEqual(b.menu.title, "Cast (2 + 3)")
end)

-- A long series carries hundreds of rows into one category, and fitting a
-- right column lays text out three times or more: only the rows the Menu
-- shows are fitted, each once.
TestRunner:test("a carried row's right column is fitted when the row is shown, once", function()
    group_kind = "series"
    local TW = package.loaded["ui/widget/textwidget"]
    local saved_new, measured = TW.new, 0
    TW.new = function(self, o) measured = measured + 1; return saved_new(self, o) end
    local ok, err = pcall(function()
        dial = "list"
        local own = namesBrowser()
        own:showCategoryItems(categoryOf(own, "characters"))
        local own_only = measured
        TestRunner:assertTrue(own_only > 0, "this book's own rows are fitted as the page is built")
        measured = 0
        dial = "categories"
        local b = namesBrowser()
        b:showCategoryItems(categoryOf(b, "characters"))
        TestRunner:assertEqual(#b.menu.item_table, 6, "own rows, the header, three carried rows")
        TestRunner:assertEqual(measured, own_only, "the carried rows cost nothing until they are shown")
        local row = b.menu.item_table[6]
        TestRunner:assertEqual(row.mandatory, nil, "no text is stored on the row")
        TestRunner:assertEqual(right(row), "Netmender · Book 1")
        TestRunner:assertTrue(measured > own_only, "fitted on first show")
        local after_first = measured
        TestRunner:assertEqual(right(row), "Netmender · Book 1")
        TestRunner:assertEqual(measured, after_first, "and kept for the next repaint")
    end)
    TW.new = saved_new
    if not ok then error(err, 0) end
end)

-- With a line under each name nothing is measured or worded while the page
-- is built: the row engine asks for a row's words when it draws the row.
TestRunner:test("a described row is worded when it is drawn, not when its page is built", function()
    dial, group_kind = "categories", "series"
    local TW = package.loaded["ui/widget/textwidget"]
    local XrayCard = require("koassistant.xray.xray_card")
    local saved_new, saved_line, measured, worded = TW.new, XrayCard.listLine, 0, 0
    TW.new = function(self, o) measured = measured + 1; return saved_new(self, o) end
    XrayCard.listLine = function(...) worded = worded + 1; return saved_line(...) end
    local ok, err = pcall(function()
        local b = browser()
        b:showCategoryItems(categoryOf(b, "characters"))
        TestRunner:assertEqual(#b.menu.item_table, 6, "own rows, the header, three carried rows")
        TestRunner:assertEqual(measured, 0, "no text is measured while the page is built")
        TestRunner:assertEqual(worded, 0, "and no line is worded")
        TestRunner:assertEqual(b.menu.item_table[1].list_row.detail(), "This book's lead.")
        TestRunner:assertEqual(worded, 1, "one row drawn, one line worded")
    end)
    TW.new, XrayCard.listLine = saved_new, saved_line
    if not ok then error(err, 0) end
end)

TestRunner:test("an entry's own name at the start of its line is not said twice", function()
    dial = "list"
    local data = xray()
    data.characters[1].description = "Zora leads the crossing. She is tired."
    data.characters[2].description = "Abel, her rival, waits."
    local b = browser(data)
    b:showCategoryItems(categoryOf(b, "characters"))
    TestRunner:assertEqual(b.menu.item_table[1].list_row.detail(), "… leads the crossing. She is tired.",
        "the name stands right above: the line starts after it, the cut marked")
    TestRunner:assertEqual(b.menu.item_table[2].list_row.detail(), "Abel, her rival, waits.",
        "only before a space: nothing is guessed about a comma")
end)

-- A part of events (B1158): four of them, two in one chapter, one that names
-- no chapter, one with nothing said about what it means
local function events()
    return {
        { event = "Zora crosses the ford by night and is not believed.", chapter = "Chapter 2",
            significance = "Nobody else can cross. The town waits." },
        { event = "Abel cuts the nets.", chapter = "Chapter 2" },
        { event = "The ford floods.", significance = "The town is cut off." },
        { event = "Zora is asked to lead.", chapter = "Chapter 5", significance = "Her first command." },
    }
end

TestRunner:test("a list of events: the chapter in bold, the event under it, two lines whatever is picked", function()
    dial = "list"
    for _idx, picked in ipairs({ "roomy", "compact", "two_lines", "names" }) do
        local data = xray()
        data.timeline = events()
        local b = browser(data, { xray_entry_lists = picked })
        b:showCategoryItems(categoryOf(b, "timeline"))
        TestRunner:assertEqual(b.menu.title, "Story Arc (4)")
        TestRunner:assertEqual(b.menu.list_rows_look, "two_lines", picked)
        TestRunner:assertEqual(b._lines_page, true)
        local rows = b.menu.item_table
        TestRunner:assertEqual(texts(rows), "Chapter 2|Chapter 2|The ford floods.|Chapter 5", picked)
        TestRunner:assertEqual(rows[1].list_row.detail, "Zora crosses the ford by night and is not believed.",
            "the event itself, for the row to cut")
        TestRunner:assertEqual(rows[1].list_row.beside, nil)
        TestRunner:assertEqual(rows[1].list_row.right, nil, "nothing at the row's end")
        TestRunner:assertEqual(rows[1].mandatory, nil)
        -- one that names no chapter: the event in bold, what it means under it
        TestRunner:assertEqual(rows[3].list_row.detail(2), "The town is cut off.")
        TestRunner:assertEqual(rows[3].list_row.right, nil)
        -- a tap and a long press mean the event, not the chapter
        TestRunner:assertEqual(rows[2].entry_ref.title, "Abel cuts the nets.")
        TestRunner:assertTrue(rows[2].entry_ref.item == data.timeline[2])
        TestRunner:assertEqual(rows[2].entry_ref.nav_context.index, 2)
        -- nothing in the page's menu follows the lists' look here
        TestRunner:assertEqual(b:_onCategoryPage(), false)
        b:navigateBack()
        b:showCategoryItems(categoryOf(b, "characters"))
        TestRunner:assertTrue(b:_onCategoryPage(), "as it does on any other part's list")
        if picked ~= "names" then
            TestRunner:assertEqual(b.menu.list_rows_look, picked, "every other list keeps the reader's look")
        end
    end
end)

TestRunner:test("a list of events comes back in its own look from a page in another", function()
    dial = "list"
    local ListRows = require("koassistant.ui.list_rows")
    local saved_per_page = ListRows.perPage
    ListRows.perPage = function(_menu, _plain, look) return look == "two_lines" and 7 or 9 end
    local ok, err = pcall(function()
        local data = xray()
        data.timeline = events()
        local b = browser(data)
        b:showCategoryItems(categoryOf(b, "timeline"))
        TestRunner:assertEqual(b.menu.list_rows_look .. " " .. b.menu.items_per_page, "two_lines 7")
        b:showSearchResults("zora")
        TestRunner:assertEqual(b.menu.list_rows_look .. " " .. b.menu.items_per_page, "roomy 9", "the results: the reader's look")
        b:navigateBack()
        TestRunner:assertEqual(b.menu.list_rows_look .. " " .. b.menu.items_per_page, "two_lines 7", "and back")
    end)
    ListRows.perPage = saved_per_page
    if not ok then error(err, 0) end
end)

-- A page's blocks in a line: "H:" a heading, "T:" running text, "Q:" a quiet
-- line, with "^" where it belongs to the block over it
local function blocksLine(blocks)
    local out, letter = {}, { heading = "H", text = "T", quiet = "Q" }
    for i, block in ipairs(blocks) do
        out[i] = (letter[block.kind] or block.kind) .. (block.of_above and "^" or "") .. ":" .. block.text
    end
    return table.concat(out, " / ")
end

TestRunner:test("a part of events as a page to read: whole events under their chapters, what each means under it", function()
    local data = xray()
    data.timeline = events()
    local b = browser(data)
    TestRunner:assertEqual(blocksLine(b:_eventBlocks(categoryOf(b, "timeline"))),
        "H:Chapter 2 / T:Zora crosses the ford by night and is not believed. / Q^:Nobody else can cross. The town waits."
        .. " / T:Abel cuts the nets."
        .. " / T:The ford floods. / Q^:The town is cut off."
        .. " / H:Chapter 5 / T:Zora is asked to lead. / Q^:Her first command.",
        "a heading where the chapter changes alone; one that names none stands under the heading before it")
    -- as text (Plain Text, and what goes with a chat): what an event means close under it
    local XrayPage = require("koassistant.xray.xray_page")
    TestRunner:assertEqual(XrayPage.text(b:_eventBlocks(categoryOf(b, "timeline"))),
        "Chapter 2\n\nZora crosses the ford by night and is not believed.\nNobody else can cross. The town waits.\n\n"
        .. "Abel cuts the nets.\n\nThe ford floods.\nThe town is cut off.\n\nChapter 5\n\nZora is asked to lead.\nHer first command.")
    -- events that name no chapter at all: no heading
    data.timeline = { { event = "Zora leaves." }, { event = "Abel stays.", chapter = " " } }
    TestRunner:assertEqual(blocksLine(b:_eventBlocks(categoryOf(b, "timeline"))), "T:Zora leaves. / T:Abel stays.")
end)

TestRunner:test("a section's X-Ray: its own name is not said before every chapter, in the list and on the page", function()
    dial = "list"
    local data = xray()
    data.timeline = { { event = "Zora leaves.", chapter = "Part One, Chapter 3" }, { event = "Abel stays.", chapter = "Part One" } }
    data.characters[1].role = "Part One, lead"
    local b = browser(data)
    b.scope = { label = "Part One" }
    b:showCategoryItems(categoryOf(b, "timeline"))
    TestRunner:assertEqual(texts(b.menu.item_table), "Chapter 3|Part One", "but the name alone stays")
    TestRunner:assertEqual(blocksLine(b:_eventBlocks(categoryOf(b, "timeline"))),
        "H:Chapter 3 / T:Zora leaves. / H:Part One / T:Abel stays.")
    b:showCategoryItems(categoryOf(b, "characters"))
    TestRunner:assertEqual(b.menu.item_table[1].list_row.beside, "lead", "and as before beside a name")
end)

TestRunner:test("a part opened by itself: events as a page to read, where things stand as its page, any other a list", function()
    dial = "list"
    local data = xray()
    data.timeline = events()
    local b = browser(data)
    local opened = {}
    b.showEvents = function(_self, cat) opened[#opened + 1] = "page of " .. cat.key end
    b.showCategoryItems = function(_self, cat) opened[#opened + 1] = "list of " .. cat.key end
    b.showItemDetail = function(_self, item, key, title)
        opened[#opened + 1] = title .. (item == data.current_state and " (" .. key .. ")" or " (an entry)")
    end
    -- the rows of the first page
    for _idx, name in ipairs({ "Cast", "Story Arc", "Current State" }) do
        rowByText(b:buildCategoryItems(), name).callback()
    end
    -- a jump from another book's X-Ray, to a part and to an event of it
    b:_applyPendingLocation({ category_key = "timeline" })
    b:_applyPendingLocation({ category_key = "timeline", item_name = "The ford floods." })
    -- an imported story guide has a chapter's title and its whole summary there
    b._storyGuide = function() return {} end
    b:_openPart(categoryOf(b, "timeline"))
    TestRunner:assertEqual(table.concat(opened, " | "),
        "list of characters | page of timeline | Current State (current_state) | page of timeline"
        .. " | list of timeline | The ford floods. (an entry) | list of timeline")
end)

-- A page of described rows holds fewer, taller rows. The count is that
-- page's own: the page before it, a page opened from it that states no
-- display, and the first page after an edit all get the list's own count.
TestRunner:test("a described page's row count is that page's alone", function()
    dial, group_kind = "categories", "series"
    local ListRows = require("koassistant.ui.list_rows")
    local saved_per_page = ListRows.perPage
    local asked_with
    ListRows.perPage = function(_menu, plain) asked_with = plain return 11 end
    local ok, err = pcall(function()
        local b = browser()
        b._base_metrics = {}
        local recalculated = 0
        b.menu._recalculateDimen = function() recalculated = recalculated + 1 end
        TestRunner:assertEqual(b:_displayFor(b:buildCategoryItems()), nil, "a page of plain rows states nothing")
        b:showCategoryItems(categoryOf(b, "characters"))
        TestRunner:assertEqual(b.menu.items_per_page, 11, "as many rows as two lines allow")
        TestRunner:assertEqual(b.menu.list_rows_look, "roomy", "the list is told the look the setting names")
        TestRunner:assertEqual(asked_with, 14, "never more than the list's rows of one line")
        TestRunner:assertEqual(b.menu.single_line, true)
        TestRunner:assertEqual(b._lines_page, true)
        -- a page that states no display, opened from it
        b:navigateForward("Results", { { text = "x" } })
        TestRunner:assertEqual(b.menu.items_per_page, nil, "the list's own count again")
        TestRunner:assertEqual(b._lines_page, nil)
        -- and back
        b:navigateBack()
        TestRunner:assertEqual(b.menu.items_per_page, 11, "the described page comes back as it was")
        TestRunner:assertEqual(b._lines_page, true)
        b:navigateBack()
        TestRunner:assertEqual(b.menu.items_per_page, nil, "the first page")
        TestRunner:assertEqual(b._lines_page, nil)
        -- after an edit the browser is rebuilt from its first page
        b:showCategoryItems(categoryOf(b, "characters"))
        recalculated = 0
        b:_unwindToRoot()
        TestRunner:assertEqual(b.menu.items_per_page, nil, "the first page never keeps a described page's count")
        TestRunner:assertTrue(recalculated > 0, "and the list is laid out for it")
        TestRunner:assertEqual(#b.nav_stack, 0)
    end)
    ListRows.perPage = saved_per_page
    if not ok then error(err, 0) end
end)

TestRunner:test("names alone: a category page states no display", function()
    dial = "categories"
    local b = namesBrowser()
    b:showCategoryItems(categoryOf(b, "characters"))
    TestRunner:assertEqual(b:_displayFor(b.menu.item_table), nil)
    TestRunner:assertEqual(b.menu.items_per_page, nil)
    TestRunner:assertEqual(b._lines_page, nil)
end)

-- The lists of search results and the picker of the entry a carried name
-- belongs to are built from one row (XrayBrowser.resultRow): described, the
-- line under a name found by its text is the sentence that holds the match.
print("")
print("  [" .. "search results and the entry picker: one row" .. "]")

TestRunner:test("a result's row, described: the role beside, the label at the row's end, the matching sentence below", function()
    local item = { name = "Abel", role = "Smith", description = "Abel forges nails. He is Zora's rival at the fair." }
    local holds = XrayParser.searchMatcher("RIVAL")
    local row = XrayBrowser.resultRow({ name = "Abel", item = item, category_key = "characters",
        label = "Cast (desc.)", match_field = "description", holds = holds, indent = true }, true)
    TestRunner:assertEqual(row.text, "Abel", "no indent: the row has two lines of its own")
    TestRunner:assertEqual(row.mandatory, nil)
    TestRunner:assertEqual(row.list_row.beside, "Smith")
    TestRunner:assertEqual(row.list_row.right, "Cast (desc.)")
    TestRunner:assertEqual(row.list_row.detail(), "He is Zora's rival at the fair.", "the sentence that holds the match")
    local by_name = XrayBrowser.resultRow({ name = "Abel", item = item, category_key = "characters",
        label = "Cast", match_field = "name", holds = holds }, true)
    TestRunner:assertEqual(by_name.list_row.detail(), "… forges nails. He is Zora's rival at the fair.",
        "found by its name: the line every list shows")
    local event = XrayBrowser.resultRow({ name = "The ford floods", category_key = "timeline", label = "Story Arc",
        item = { event = "The ford floods", chapter = "Chapter 2", significance = "Nobody can cross." } }, true)
    TestRunner:assertEqual(event.list_row.beside, nil, "an event's chapter is no role")
    TestRunner:assertEqual(event.list_row.detail(), "Nobody can cross.")
    local bare = XrayBrowser.resultRow({ name = "Saltrest", item = { name = "Saltrest" }, category_key = "locations", label = "" }, true)
    TestRunner:assertEqual(bare.list_row.right, nil, "no label: nothing at the row's end")
    TestRunner:assertEqual(bare.list_row.detail(), "")
end)

TestRunner:test("a result's row, names alone: the row it was", function()
    local row = XrayBrowser.resultRow({ name = "Abel", item = { name = "Abel", role = "Smith" }, category_key = "characters",
        label = "Cast (alias)", indent = true }, false)
    TestRunner:assertEqual(row.text, "  Abel", "indented under its group's heading")
    TestRunner:assertEqual(row.mandatory, "Cast (alias)")
    TestRunner:assertEqual(row.mandatory_dim, true)
    TestRunner:assertEqual(row.list_row, nil)
    local fitted = XrayBrowser.resultRow({ name = "Tove", label = "Volume One (alias)", names_label = "Vol… (alias)" }, false)
    TestRunner:assertEqual(fitted.text, "Tove")
    TestRunner:assertEqual(fitted.mandatory, "Vol… (alias)", "the right column takes the fitted label")
end)

TestRunner:test("a group's heading: the bold row among names, a heading among described rows", function()
    local plain = XrayBrowser.headingRow("From Volume One", false)
    TestRunner:assertEqual(plain.text, "From Volume One")
    TestRunner:assertEqual(plain.bold, true)
    TestRunner:assertEqual(plain.list_row, nil, "KOReader's own row")
    TestRunner:assertEqual(type(plain.callback), "function", "KOReader's list needs one")
    local quiet = XrayBrowser.headingRow("From Volume One", true)
    TestRunner:assertEqual(quiet.text, "From Volume One")
    TestRunner:assertEqual(quiet.list_row.heading, true)
    TestRunner:assertEqual(quiet.bold, true, "the bold row stays underneath, should the heading not be drawn")
    TestRunner:assertTrue(quiet.list_row ~= XrayBrowser.headingRow("x", true).list_row, "a table of its own each time")
end)

TestRunner:test("the search's results: this book's entries and the carried ones, each with the sentence that holds the match", function()
    dial, group_kind = "categories", "series"
    local ListRows = require("koassistant.ui.list_rows")
    local saved_per_page = ListRows.perPage
    ListRows.perPage = function() return 11 end
    local ok, err = pcall(function()
        local data = xray()
        data.characters[2].description = "This book's rival. He mends nets badly."
        local b = browser(data)
        b._base_metrics = {}
        b:showSearchResults("nets")
        TestRunner:assertEqual(b.menu.title, "Results for \"nets\" (2)")
        local items = b.menu.item_table
        local abel = rowByText(items, "Abel")
        TestRunner:assertEqual(abel.mandatory, nil)
        TestRunner:assertEqual(abel.list_row.beside, "Rival")
        TestRunner:assertEqual(abel.list_row.right, "Cast (desc.)")
        TestRunner:assertEqual(abel.list_row.detail(), "He mends nets badly.")
        local tove = rowByText(items, "Tove")
        TestRunner:assertEqual(tove.list_row.beside, "Netmender")
        TestRunner:assertEqual(tove.list_row.right, "Book 1", "a carried entry's book, as the carried lists name it")
        TestRunner:assertEqual(tove.list_row.detail(), "Mended the nets.")
        TestRunner:assertEqual(rowByText(items, "Add \"nets\" as another name…").list_row, nil, "the page's other rows are plain")
        TestRunner:assertEqual(rowByText(items, "From earlier books").list_row.heading, true,
            "the carried group's heading is one among described rows")
        TestRunner:assertEqual(b.menu.items_per_page, 11, "a described page: as many rows as two lines allow")
        TestRunner:assertEqual(b._lines_page, true)
        TestRunner:assertEqual(type(abel.callback), "function")
        -- found by another name: the tag stays, the line is the start of the entry's text
        data[XrayParser.DORMANT_KEY][1].aliases = { "the Mender" }
        local b2 = browser(data)
        local _title, by_alias = b2:_searchResultsPage("mender")
        local tove2 = rowByText(by_alias, "Tove")
        TestRunner:assertEqual(tove2.list_row.right, "Book 1 (other name)")
        TestRunner:assertEqual(tove2.list_row.detail(), "Mended the nets.")
    end)
    ListRows.perPage = saved_per_page
    if not ok then error(err, 0) end
end)

TestRunner:test("the search's results, names alone: the rows and the page they were", function()
    dial, group_kind = "categories", "series"
    local data = xray()
    data.characters[2].description = "This book's rival. He mends nets badly."
    local b = namesBrowser(data)
    b:showSearchResults("nets")
    local items = b.menu.item_table
    local abel, tove = rowByText(items, "Abel"), rowByText(items, "Tove")
    TestRunner:assertEqual(abel.list_row, nil)
    TestRunner:assertEqual(abel.mandatory, "Cast (desc.)")
    TestRunner:assertEqual(tove.list_row, nil)
    TestRunner:assertEqual(tove.mandatory, "Volume One", "the source's title, fitted")
    local heading = rowByText(items, "From earlier books")
    TestRunner:assertEqual(heading.list_row, nil, "the group's heading is the bold row it was")
    TestRunner:assertEqual(heading.bold, true)
    TestRunner:assertEqual(b.menu.items_per_page, nil, "no display stated")
    TestRunner:assertEqual(b._lines_page, nil)
end)

TestRunner:test("the picker of the entry a carried name belongs to: each entry with its line, its first other name at the row's end", function()
    dial, group_kind = "categories", "series"
    local data = xray()
    data.characters[1].aliases = { "the Lead", "Z" }
    local b = browser(data)
    b:showDormantLinkPicker(1, data[XrayParser.DORMANT_KEY][1])
    TestRunner:assertEqual(b.menu.title, "Tove is which Cast entry?")
    TestRunner:assertEqual(texts(b.menu.item_table), "Zora|Abel")
    local zora, abel = b.menu.item_table[1], b.menu.item_table[2]
    TestRunner:assertEqual(zora.list_row.beside, "Lead")
    TestRunner:assertEqual(zora.list_row.right, "the Lead")
    TestRunner:assertEqual(zora.list_row.detail(), "This book's lead.")
    TestRunner:assertEqual(abel.list_row.right, nil, "no other name: nothing at the row's end")
    TestRunner:assertEqual(type(zora.callback), "function")
    TestRunner:assertEqual(b._lines_page, true, "the page is pushed as a described page")
    local n = namesBrowser(data)
    n:showDormantLinkPicker(1, data[XrayParser.DORMANT_KEY][1])
    TestRunner:assertEqual(n.menu.item_table[1].list_row, nil)
    TestRunner:assertEqual(n.menu.item_table[1].mandatory, "the Lead", "names alone: the other name in the right column, as it was")
    TestRunner:assertEqual(n.menu.item_table[2].mandatory, nil)
    TestRunner:assertEqual(n._lines_page, nil)
end)

TestRunner:test("a section or an archived version never lists carried entries", function()
    dial = "categories"
    local b = browser()
    b.metadata.checkpoint = true
    TestRunner:assertEqual(rowByText(b:buildCategoryItems(), "Cast").mandatory, "2")
    b.metadata.checkpoint = nil
    b.scope = { label = "Part One" }
    b:showCategoryItems(categoryOf(b, "characters"))
    TestRunner:assertEqual(b.menu.title, "Cast (2)")
end)

print("")
print("  [" .. "the carried list by category" .. "]")

TestRunner:test("it opens on category rows; All is the flat page", function()
    dial, group_kind = "list", "series"
    local b = browser()
    b:showDormantList()
    TestRunner:assertEqual(b.menu.title, "From earlier books (6)")
    TestRunner:assertEqual(texts(b.menu.item_table), "AI merge…|All|Cast|World|Lexicon|Other",
        "the list's own tool row, then the kinds")
    TestRunner:assertEqual(rowByText(b.menu.item_table, "Cast").mandatory, "3")
    TestRunner:assertEqual(rowByText(b.menu.item_table, "Other").mandatory, "1")
    rowByText(b.menu.item_table, "All").callback()
    TestRunner:assertEqual(#b.menu.item_table, 6, "every carried entry on one page")
    TestRunner:assertEqual(#b.nav_stack, 2, "under the category rows")
    TestRunner:assertEqual(texts(b.menu.item_table), "brandt|Kell|Tove|Saltrest|Runecraft|Emergence",
        "people, places, terms, concepts; name order inside each")
    local tove = rowByText(b.menu.item_table, "Tove")
    TestRunner:assertEqual(tove.list_row.right(), "Cast · Volume One",
        "the flat page keeps the category tag and the source title at the row's end")
    TestRunner:assertEqual(tove.list_row.beside, "Netmender", "and the role beside the name")
    TestRunner:assertEqual(rowByText(b.menu.item_table, "Saltrest").list_row.right(), "World · Volume One")
    -- names alone: the tag and the source in the right column
    local n = namesBrowser()
    n:showDormantList()
    rowByText(n.menu.item_table, "All").callback()
    TestRunner:assertEqual(right(rowByText(n.menu.item_table, "Tove")), "Cast · Volume One")
end)

TestRunner:test("a carried entry's page ends on the back button, then the arrows, like an entry page", function()
    dial, group_kind = "list", "series"
    local b = browser()
    b.metadata.plugin = nil -- no "Open in <book>'s X-Ray" row: nothing to read here
    local shown, closed = nil, 0
    stub("koassistant.ui.chatgptviewer", { new = function(_self, o)
        shown = o
        o.onClose = function() closed = closed + 1 end
        return o
    end })
    b:showDormantList({ flat = true })
    rowByText(b.menu.item_table, "Tove").callback()
    TestRunner:assertEqual(shown.title, "From earlier books · 3 of 6")
    TestRunner:assertEqual(shown.text:match("^Tove[^\n]*"), "Tove (Netmender)", "the name and role head the page")
    TestRunner:assertTrue(shown.text:find("Not seen in this book yet. It is linked on its own when an update names it.", 1, true) ~= nil,
        "and its place in this book closes it: " .. shown.text)
    TestRunner:assertTrue(shown.full_page.prev ~= nil and shown.full_page.next ~= nil, "a page key at the text's ends walks the list")
    local about = shown.describe_window()
    TestRunner:assertTrue(about.kind == "xray" and about.entry.name == "Tove" and about.entry.elsewhere == true and about.text == nil,
        "a chat about words selected here takes no text of it: another book's data")
    local last = shown.buttons_table[#shown.buttons_table]
    TestRunner:assertEqual(last[1].text .. last[2].text .. last[3].text, "←◀▶")
    last[1].callback()
    TestRunner:assertEqual(closed, 1, "back closes the page: the list it was opened from is underneath")
    TestRunner:assertEqual(#b.nav_stack, 1, "and that list is still the page on screen")
    -- A list of one row has nothing to walk: the back button alone
    local one = xray()
    one[XrayParser.DORMANT_KEY] = { one[XrayParser.DORMANT_KEY][1] }
    local b1 = browser(one)
    b1.metadata.plugin = nil
    b1:showDormantList()
    rowByText(b1.menu.item_table, "Tove").callback()
    last = shown.buttons_table[#shown.buttons_table]
    TestRunner:assertEqual(#last, 1)
    TestRunner:assertEqual(last[1].text, "←")
    TestRunner:assertEqual(shown.title, "From earlier books")
    TestRunner:assertTrue(shown.full_page.prev == nil and shown.full_page.next == nil)
end)

TestRunner:test("a single kind opens flat, as before", function()
    local data = xray()
    local ledger = data[XrayParser.DORMANT_KEY]
    data[XrayParser.DORMANT_KEY] = { ledger[1], ledger[2] }
    local b = browser(data)
    b:showDormantList()
    TestRunner:assertEqual(texts(b.menu.item_table), "AI merge…|brandt|Tove", "under the list's tool row")
    TestRunner:assertEqual(b.menu.title, "From earlier books (2)")
end)

TestRunner:test("after an edit the page on screen and the pages under it are rebuilt", function()
    dial = "list"
    local b = browser()
    b:showDormantList()
    rowByText(b.menu.item_table, "Cast").callback()
    TestRunner:assertEqual(b.menu.title, "Cast · From earlier books (3)")
    TestRunner:assertEqual(texts(b.menu.item_table), "brandt|Kell|Tove")
    -- What a committed remove does: new data, the generation moves
    table.remove(b.xray_data[XrayParser.DORMANT_KEY], 1)
    b._ledger_gen = b._ledger_gen + 1
    b:_refreshDormantPage()
    TestRunner:assertEqual(texts(b.menu.item_table), "brandt|Kell", "the page on screen")
    TestRunner:assertEqual(b.menu.title, "Cast · From earlier books (2)")
    b:navigateBack()
    TestRunner:assertEqual(rowByText(b.menu.item_table, "Cast").mandatory, "2", "the category rows under it")
    TestRunner:assertEqual(rowByText(b.menu.item_table, "All").mandatory, "5")
    TestRunner:assertEqual(b.menu.title, "From earlier books (5)")
end)

TestRunner:test("a page left with nothing pops back", function()
    dial = "list"
    local b = browser()
    b:showDormantList()
    rowByText(b.menu.item_table, "World").callback()
    TestRunner:assertEqual(#b.nav_stack, 2)
    local kept = {}
    for _idx, stub in ipairs(b.xray_data[XrayParser.DORMANT_KEY]) do
        if stub.category ~= "locations" then kept[#kept + 1] = stub end
    end
    b.xray_data[XrayParser.DORMANT_KEY] = kept
    b._ledger_gen = b._ledger_gen + 1
    b:_refreshDormantPage()
    TestRunner:assertEqual(#b.nav_stack, 1, "back on the category rows")
    TestRunner:assertEqual(rowByText(b.menu.item_table, "World"), nil, "which no longer list the emptied kind")
end)

TestRunner:test("an integrated category page follows an edit too", function()
    dial = "categories"
    local b = browser()
    b:showCategoryItems(categoryOf(b, "characters"))
    -- "Add as a new entry": the carried row becomes one of this book's own
    XrayParser.promoteStub(b.xray_data, 1, "Tove")
    b._ledger_gen = b._ledger_gen + 1
    b:_refreshDormantPage()
    TestRunner:assertEqual(b.menu.title, "Cast (3 + 2)")
    TestRunner:assertEqual(texts(b.menu.item_table), "Zora|Abel|Tove|From earlier books (2)|brandt|Kell")
    TestRunner:assertEqual(b.location.category_key, "characters", "the page keeps its place for the group jump")
end)

TestRunner:test("the dial flipped from the menu repaints the page on screen", function()
    dial = "list"
    local b = browser()
    b:showCategoryItems(categoryOf(b, "characters"))
    TestRunner:assertEqual(#b.menu.item_table, 2)
    dial = "categories"
    b:_repaintCarried()
    TestRunner:assertEqual(#b.menu.item_table, 6, "own rows, the header, the carried rows")
    b:navigateBack()
    TestRunner:assertEqual(rowByText(b.menu.item_table, "Cast").mandatory, "2 + 3", "and the root")
end)

print("")
print("  [" .. "the root lists what the X-Ray has" .. "]")

TestRunner:test("a category the X-Ray was built without gets no row (the B312 row is gone)", function()
    dial, group_kind = "list", "series"
    local b = browser()
    for _idx, stamp in ipairs({ "people,places,ideas,terms", "people" }) do
        b.metadata.xray_categories = stamp
        local items = b:buildCategoryItems()
        TestRunner:assertEqual(rowByText(items, "Story Arc"), nil, stamp)
        for _i, it in ipairs(items) do
            TestRunner:assertTrue(it.mandatory ~= "not tracked", "no 'not tracked' row: " .. stamp)
        end
    end
end)

print("")
print("  [" .. "the X-Ray popup's carried row (B401)" .. "]")

TestRunner:test("its label is the list's title with the count, and nothing carried means no row", function()
    local saved_parsed = ActionCache.parsedXrayFor
    local data = xray()
    ActionCache.parsedXrayFor = function() return { data = data } end
    local ok, err = pcall(function()
        group_kind = "series"
        TestRunner:assertEqual(XrayBrowser.carriedListLabel("/b/vol3.epub"), "From earlier books (6)")
        TestRunner:assertEqual(XrayBrowser.carriedListTitle("/b/vol3.epub", 4), "From earlier books (4)",
            "a count the caller holds")
        group_kind = "project"
        TestRunner:assertEqual(XrayBrowser.carriedListLabel("/b/vol3.epub"), "From the group (6)")
        TestRunner:assertEqual(XrayBrowser.carriedListTitle("/b/vol3.epub", 4), "From the group (4)")
        -- in a series and a project they are from both: neither "earlier" nor one group
        for _idx, kinds in ipairs({ { "series", "project" }, { "project", "series" } }) do
            group_kind, second_kind = kinds[1], kinds[2]
            TestRunner:assertEqual(XrayBrowser.carriedListLabel("/b/vol3.epub"), "From other books (6)", kinds[1] .. " first")
            TestRunner:assertEqual(XrayBrowser.carriedListTitle("/b/vol3.epub"), "From other books")
        end
        group_kind, second_kind = "series", "plain"
        TestRunner:assertEqual(XrayBrowser.carriedListTitle("/b/vol3.epub", 4), "From earlier books (4)",
            "a plain list beside the series says nothing")
        second_kind = nil
        data[XrayParser.DORMANT_KEY] = {}
        TestRunner:assertEqual(XrayBrowser.carriedListLabel("/b/vol3.epub"), nil, "nothing carried")
        ActionCache.parsedXrayFor = function() return nil end
        TestRunner:assertEqual(XrayBrowser.carriedListLabel("/b/vol3.epub"), nil, "no X-Ray")
        -- A text the caller holds that has no carried list is never parsed
        group_kind = "series"
        local parses = 0
        ActionCache.parsedXrayFor = function() parses = parses + 1; return { data = xray() } end
        TestRunner:assertEqual(XrayBrowser.carriedListLabel("/b/vol3.epub", '{"characters": []}'), nil)
        TestRunner:assertEqual(parses, 0, "no carried list in the text: no parse")
        TestRunner:assertEqual(XrayBrowser.carriedListLabel("/b/vol3.epub", '{"__dormant": [{"name": "x"}]}'),
            "From earlier books (6)", "a text with one is counted from the parsed X-Ray")
    end)
    ActionCache.parsedXrayFor = saved_parsed
    group_kind, second_kind = "series", nil
    if not ok then error(err, 0) end
end)

TestRunner:test("a browser opened from that row lands on the carried list; another book's row is dropped", function()
    dial, group_kind = "list", "series"
    local Menu = package.loaded["ui/widget/menu"]
    local saved_new = rawget(Menu, "new")
    local opened
    Menu.new = function(_self, o)
        o.paths = {}
        function o:switchItemTable(title, items) self.title = title; self.item_table = items end
        function o:updatePageInfo() end
        opened = o
        return o
    end
    local meta = { book_file = "/b/vol3.epub", plugin = {}, enable_emoji = false,
        configuration = { features = {} }, title = "Volume Three" }
    local ok, err = pcall(function()
        local b = setmetatable({}, { __index = XrayBrowser })
        XrayBrowser._pending_navigate_to = { book_file = "/b/vol3.epub", carried_list = true }
        b:show(xray(), meta, nil)
        TestRunner:assertEqual(opened.title, "From earlier books (6)", "the list is on screen")
        TestRunner:assertEqual(XrayBrowser._pending_navigate_to, nil, "the landing is used once")
        XrayBrowser._pending_navigate_to = { book_file = "/b/other.epub", carried_list = true }
        b = setmetatable({}, { __index = XrayBrowser })
        b:show(xray(), meta, nil)
        TestRunner:assertTrue(opened.title ~= "From earlier books (6)", "the root, not the list")
        TestRunner:assertEqual(#b.nav_stack, 0, "nothing was pushed")
    end)
    rawset(Menu, "new", saved_new)
    XrayBrowser._pending_navigate_to = nil
    if not ok then error(err, 0) end
end)

print("")
print("  [" .. "the carried list's tools: possible matches and AI merge (B314, B401)" .. "]")

-- A book whose names drifted: an entry the earlier book called by a longer
-- name, and two carried rows for one person
local function driftXray()
    local data = XrayParser.parse([[{ "type": "fiction",
        "characters": [
            {"name": "Jory", "role": "Carter", "description": "Drives the cart."},
            {"name": "Abel", "role": "Rival", "description": "This book's rival."}
        ],
        "locations": [{"name": "The Ford", "description": "A crossing."}],
        "current_state": {"summary": "now"}
    }]])
    data[XrayParser.DORMANT_KEY] = {
        { name = "Jory Pell", role = "Toll keeper", category = "characters", source = "Volume Two",
          file = "/b/vol2.epub", description = "Keeps the toll chain." },
        { name = "Dorrit", category = "characters", source = "Volume One", file = "/b/vol1.epub",
          description = "Kept the inn." },
        { name = "Dorrit Hale", role = "Innkeeper", category = "characters", source = "Volume Two",
          file = "/b/vol2.epub", description = "Keeps the ferry inn." },
        { name = "Saltrest", category = "locations", source = "Volume One", file = "/b/vol1.epub" },
    }
    return data
end
-- What a committed carried-list edit does: the change lands, the generation moves
local function committing(b)
    b._commitDormantOp = function(self, apply_fn, text)
        if not apply_fn(self.xray_data) then return false end
        self._ledger_gen = self._ledger_gen + 1
        self.committed = text
        return true
    end
    return b
end
local ButtonDialog = require("ui/widget/buttondialog")
local function withDialogs(fn)
    local saved_new, shown = ButtonDialog.new, {}
    ButtonDialog.new = function(_self, o) shown[#shown + 1] = o return o end
    local ok, err = pcall(fn, shown)
    ButtonDialog.new = saved_new
    if not ok then error(err, 0) end
end
local function button(dialog, text)
    for _idx, row in ipairs(dialog.buttons) do
        if row[1].text == text then return row[1] end
    end
    return nil
end
local function buttonTexts(dialog)
    local out = {}
    for i, row in ipairs(dialog.buttons) do out[i] = row[1].text end
    return table.concat(out, "|")
end

TestRunner:test("the list's top page: the review with its count when names look alike, then the AI merges", function()
    dial, group_kind, never_pairs = "list", "series", {}
    local b = browser(driftXray())
    b:showDormantList()
    TestRunner:assertEqual(texts(b.menu.item_table), "Possibly the same|AI merge…|All|Cast|World")
    TestRunner:assertEqual(rowByText(b.menu.item_table, "Possibly the same").mandatory, "2")
    TestRunner:assertTrue(rowByText(b.menu.item_table, "AI merge…").separator, "a line under the tools")
    b = browser(driftXray())
    b:showDormantList({ flat = true })
    TestRunner:assertEqual(rowByText(b.menu.item_table, "AI merge…"), nil, "the one-page list is entries only")
end)

TestRunner:test("the review lists each pair once: with this book's entries first, then between carried rows", function()
    never_pairs = {}
    local b = browser(driftXray())
    b:showDormantList()
    rowByText(b.menu.item_table, "Possibly the same").callback()
    TestRunner:assertEqual(b.menu.title, "Possibly the same (2)")
    TestRunner:assertEqual(texts(b.menu.item_table),
        "With this book's entries (1)|Jory Pell ↔ Jory|Between entries from other books (1)|Dorrit ↔ Dorrit Hale")
    TestRunner:assertEqual(b.menu.item_table[2].mandatory, "contained name")
    TestRunner:assertEqual(#b.nav_stack, 2, "a page under the carried list")
end)

TestRunner:test("a pair shows both sides and where each is from; Link joins a carried row to this book's entry", function()
    never_pairs = {}
    withDialogs(function(shown)
        local b = committing(browser(driftXray()))
        b:showDormantList()
        rowByText(b.menu.item_table, "Possibly the same").callback()
        rowByText(b.menu.item_table, "Jory Pell ↔ Jory").callback()
        local d = shown[#shown]
        TestRunner:assertEqual(d.title, "Cast: contained name\n\n"
            .. "Jory Pell (from Volume Two): Keeps the toll chain.\n\n"
            .. "Jory (this book): Drives the cart.")
        TestRunner:assertEqual(buttonTexts(d),
            "Full descriptions…|Link \"Jory Pell\" to \"Jory\"|Not the same")
        button(d, "Link \"Jory Pell\" to \"Jory\"").callback()
        TestRunner:assertEqual(b.committed, "Linked. The entry now has what other books say.")
        local jory = b.xray_data.characters[1]
        TestRunner:assertEqual(jory.aliases[1], "Jory Pell", "the earlier name is an alias now")
        TestRunner:assertEqual(jory.background[1].source .. ": " .. jory.background[1].text,
            "Volume Two: Keeps the toll chain.", "and that book's text is its line")
        TestRunner:assertEqual(#b.xray_data[XrayParser.DORMANT_KEY], 3, "the row left the carried list")
        TestRunner:assertEqual(b.menu.title, "Possibly the same (1)", "the review is redrawn")
        TestRunner:assertEqual(texts(b.menu.item_table), "Between entries from other books (1)|Dorrit ↔ Dorrit Hale")
    end)
end)

TestRunner:test("Link joins two carried rows into one; with nothing left the review closes onto the list", function()
    never_pairs = { { "Jory", "Jory Pell" } }
    withDialogs(function(shown)
        local b = committing(browser(driftXray()))
        b:showDormantList()
        TestRunner:assertEqual(rowByText(b.menu.item_table, "Possibly the same").mandatory, "1")
        rowByText(b.menu.item_table, "Possibly the same").callback()
        rowByText(b.menu.item_table, "Dorrit ↔ Dorrit Hale").callback()
        local d = shown[#shown]
        TestRunner:assertEqual(d.title, "Cast: contained name\n\n"
            .. "Dorrit (from Volume One): Kept the inn.\n\n"
            .. "Dorrit Hale (from Volume Two): Keeps the ferry inn.")
        button(d, "Link \"Dorrit\" and \"Dorrit Hale\"").callback()
        TestRunner:assertEqual(b.committed, "Linked. They are one entry now.")
        local ledger = b.xray_data[XrayParser.DORMANT_KEY]
        TestRunner:assertEqual(#ledger, 3, "one row for the two")
        TestRunner:assertEqual(b.menu.title, "From earlier books (3)", "back on the list, recounted")
        TestRunner:assertEqual(texts(b.menu.item_table), "AI merge…|All|Cast|World", "the review's row is gone")
        TestRunner:assertEqual(#b.nav_stack, 1)
    end)
end)

TestRunner:test("Never is asked once, remembered on the book's never-merge list, and the pair leaves the review", function()
    never_pairs = {}
    local confirm
    stub("ui/widget/confirmbox", { new = function(_self, o) confirm = o return o end })
    withDialogs(function(shown)
        local b = committing(browser(driftXray()))
        b:showDormantList()
        rowByText(b.menu.item_table, "Possibly the same").callback()
        rowByText(b.menu.item_table, "Jory Pell ↔ Jory").callback()
        button(shown[#shown], "Not the same").callback()
        TestRunner:assertEqual(confirm.text, "\"Jory Pell\" and \"Jory\" are not the same?\n\n"
            .. "They are not suggested again in this book. To undo it, open \"Find duplicates…\" and tap \"Pairs marked not the same\".")
        TestRunner:assertEqual(#never_pairs, 0, "nothing is stored before the answer")
        TestRunner:assertEqual(b.menu.title, "Possibly the same (2)")
        confirm.ok_callback()
        TestRunner:assertEqual(never_pairs[1][1] .. "|" .. never_pairs[1][2], "Jory Pell|Jory")
        TestRunner:assertEqual(b.menu.title, "Possibly the same (1)")
        TestRunner:assertEqual(#b.xray_data[XrayParser.DORMANT_KEY], 4, "the carried list itself is untouched")
        b:navigateBack()
        TestRunner:assertEqual(rowByText(b.menu.item_table, "Possibly the same").mandatory, "1", "the list's count follows")
    end)
end)

TestRunner:test("Never for an entry that took the row over in an update: the question says so, and it gives back what came with it (B580)", function()
    never_pairs = {}
    local confirm
    stub("ui/widget/confirmbox", { new = function(_self, o) confirm = o return o end })
    local data = driftXray()
    -- What the wake-pass left on him, his own line and name among it
    data.characters[1].aliases = { "the carter", "Jory Pell" }
    data.characters[1].background = {
        { source = "Volume Two", file = "/b/vol2.epub", text = "Keeps the toll chain." },
        { source = "Volume One", file = "/b/vol1.epub", text = "Swept the stable." } }
    data[XrayParser.DORMANT_KEY][1].aliases = { "Jory", "the toll man" }
    withDialogs(function(shown)
        local b = committing(browser(data))
        b:showDormantList()
        rowByText(b.menu.item_table, "Possibly the same").callback()
        rowByText(b.menu.item_table, "Jory Pell ↔ Jory").callback()
        TestRunner:assertEqual(#data.characters[1].background, 2, "opening the pair changes nothing")
        button(shown[#shown], "Not the same").callback()
        TestRunner:assertTrue(confirm.text:find("\n\n\"Jory\" already has names or lines from \"Jory Pell\". "
            .. "They are taken off again.", 1, true) ~= nil, confirm.text)
        confirm.ok_callback()
        local jory = b.xray_data.characters[1]
        TestRunner:assertEqual(table.concat(jory.aliases, "|"), "the carter")
        TestRunner:assertEqual(#jory.background, 1)
        TestRunner:assertEqual(jory.background[1].text, "Swept the stable.")
        TestRunner:assertEqual(b.committed, "Remembered: they are not the same")
        TestRunner:assertEqual(#b.xray_data[XrayParser.DORMANT_KEY], 4, "the row stays carried")
        TestRunner:assertEqual(b.menu.title, "Possibly the same (1)", "and the pair leaves the review")
    end)
end)

TestRunner:test("a carried entry linked by hand after a Never: the pair no longer holds (B580)", function()
    never_pairs = { { "Jory", "Jory Pell" }, { "Abel", "Jory Pell" } }
    local b = committing(browser(driftXray()))
    local row = b.xray_data[XrayParser.DORMANT_KEY][1]
    b:showDormantList({ flat = true })
    b:showDormantLinkPicker(1, row)
    TestRunner:assertEqual(#never_pairs, 2)
    rowByText(b.menu.item_table, "Jory").callback()
    TestRunner:assertEqual(b.xray_data.characters[1].background[1].text, "Keeps the toll chain.", "linked")
    TestRunner:assertEqual(#never_pairs, 1)
    TestRunner:assertEqual(never_pairs[1][1], "Abel", "what was said of another entry stays")
end)

TestRunner:test("Full descriptions shows both entries whole", function()
    never_pairs = {}
    local TextViewer = require("ui/widget/textviewer")
    local saved_new, viewer = TextViewer.new, nil
    TextViewer.new = function(_self, o) viewer = o return o end
    local ok, err = pcall(withDialogs, function(shown)
        local b = browser(driftXray())
        b:showDormantList()
        rowByText(b.menu.item_table, "Possibly the same").callback()
        rowByText(b.menu.item_table, "Dorrit ↔ Dorrit Hale").callback()
        button(shown[#shown], "Full descriptions…").callback()
        TestRunner:assertEqual(viewer.title, "Dorrit ↔ Dorrit Hale")
        TestRunner:assertEqual(viewer.text, "Dorrit\n\nFrom: Volume One\n\nKept the inn."
            .. "\n\n――――――――\n\n"
            .. "Dorrit Hale (Innkeeper)\n\nFrom: Volume Two\n\nKeeps the ferry inn.")
    end)
    TextViewer.new = saved_new
    if not ok then error(err, 0) end
end)

TestRunner:test("AI merge… offers the merges between books, from the one builder, and nothing else", function()
    never_pairs = {}
    withDialogs(function(shown)
        local b = browser(driftXray())
        b.metadata.plugin = { _groupXrayMergeKind = function() return "series" end }
        b:showDormantList()
        rowByText(b.menu.item_table, "AI merge…").callback()
        local d = shown[#shown]
        TestRunner:assertEqual(d.title, "AI merge")
        TestRunner:assertEqual(buttonTexts(d),
            "AI merge with another book (1 request)…|AI merge the series (1 request per book)…")
    end)
end)

TestRunner:test("a section or an archived version has no review", function()
    local b = browser(driftXray())
    b.scope = { label = "Part 1" }
    TestRunner:assertEqual(#b:_carriedMatches(), 0)
end)

print("")
print("  [" .. "project groups" .. "]")

TestRunner:test("a project has no earlier books: its own wording, titles as sources", function()
    dial, group_kind = "categories", "project"
    local b = browser()
    TestRunner:assertTrue(rowByText(b:buildCategoryItems(), "From the group") ~= nil)
    b:showCategoryItems(categoryOf(b, "characters"))
    TestRunner:assertEqual(b.menu.item_table[3].text, "From the group (3)")
    TestRunner:assertEqual(b.menu.item_table[6].list_row.right(), "Volume One", "no book numbers without an order")
    local n = namesBrowser()
    n:showCategoryItems(categoryOf(n, "characters"))
    TestRunner:assertEqual(right(n.menu.item_table[6]), "Netmender · Volume One")
end)

TestRunner:test("in a series and a project: other books, over a category's rows and over a row's lines (B419)", function()
    local shown
    stub("koassistant.ui.chatgptviewer", { new = function(_self, o) shown = o; o.onClose = function() end return o end })
    local function pageOf(kind, second)
        dial, group_kind, second_kind = "categories", kind, second
        local data = xray()
        data[XrayParser.DORMANT_KEY][1].background = { { source = "A Companion", text = "Knots." } }
        local b = browser(data)
        b.metadata.plugin = nil -- no "Open in <book>'s X-Ray" row: nothing to read here
        b:showDormantDetail(1, data[XrayParser.DORMANT_KEY][1])
        local text = shown.text
        b = browser()
        b:showCategoryItems(categoryOf(b, "characters"))
        return text, b.menu.item_table[3].text
    end
    local ok, err = pcall(function()
        local text, heading = pageOf("series", "project")
        TestRunner:assertEqual(heading, "From other books (3)")
        TestRunner:assertTrue(text:find("In other books:\nA Companion: Knots.", 1, true) ~= nil, text)
        text, heading = pageOf("series")
        TestRunner:assertEqual(heading, "From earlier books (3)")
        TestRunner:assertTrue(text:find("From earlier books:\nA Companion: Knots.", 1, true) ~= nil, text)
        text = pageOf("project")
        TestRunner:assertTrue(text:find("In other books:\nA Companion: Knots.", 1, true) ~= nil, "a project has no earlier books: " .. text)
    end)
    group_kind, second_kind = "series", nil
    if not ok then error(err, 0) end
end)

print("")
print("  [" .. "Move back to entries from other books: entries added by hand only (B534)" .. "]")

TestRunner:test("history from another book is not enough; the hand-added record is", function()
    local saved_promoted = ActionCache.getPromotedStubs
    local promoted = {}
    ActionCache.getPromotedStubs = function() return promoted end
    local ok, err = pcall(function()
        local b = browser()
        local woken = { name = "Zora", background = { { source = "Volume One", text = "Led the fleet." } } }
        TestRunner:assertFalse(b:_offersMoveBack(woken, "characters"),
            "an entry the wake-pass gave history was never carried here")
        promoted["zora"] = "Zora"
        TestRunner:assertTrue(b:_offersMoveBack(woken, "characters"), "added with Add as a new entry")
        TestRunner:assertFalse(b:_offersMoveBack({ name = "Zora" }, "characters"),
            "no history to file it under")
        b.metadata.checkpoint = true
        TestRunner:assertFalse(b:_offersMoveBack(woken, "characters"), "never on a checkpoint view")
    end)
    ActionCache.getPromotedStubs = saved_promoted
    if not ok then error(err, 0) end
end)

-- ------------------------------------------------------------------ Info: what it was built with (B568)
TestRunner:test("Info names the preset an X-Ray was built with, or Custom with its dials", function()
    local function lines(entry, academic)
        return table.concat(XrayBrowser.buildLines(entry, academic), " | ")
    end
    TestRunner:assertEqual(lines({ xray_categories = "people,places,ideas,terms" }), "Preset: Reference",
        "the default preset by its name, one line")
    TestRunner:assertEqual(lines({ xray_categories = "people", xray_status = "off" }), "Preset: Characters only",
        "a preset with the status block off")
    TestRunner:assertEqual(lines({ xray_depth = "deep" }), "Preset: Deep study", "all categories at Deep")
    TestRunner:assertEqual(lines({}), "Preset: Everything",
        "an entry from before the dials carries no stamp: all categories, standard, the status block on")
    TestRunner:assertEqual(lines({ xray_categories = "people,places,ideas,terms", xray_depth = "deep" }),
        "Preset: Custom | Categories: People, Places, Ideas, Terms | Depth: Deep | Current State: On",
        "dials that match no preset are listed themselves")
    TestRunner:assertEqual(lines({ xray_categories = "people,places", xray_status = "off" }),
        "Preset: Custom | Categories: People, Places | Depth: Standard | Current State: Off", "with Current State off")
    TestRunner:assertEqual(lines({ xray_categories = "people" }, true), "", "the research track takes no dials: no lines")
    -- the reader's own instructions, as its last build or update read them (B979): a paper's X-Ray too
    TestRunner:assertEqual(lines({ xray_instructions = "Leave out titles.\nNames in Arabic." }),
        "Preset: Everything | Instructions: Leave out titles. Names in Arabic.")
    TestRunner:assertEqual(lines({ xray_instructions = ("ш"):rep(200) }, true), "Instructions: " .. ("ш"):rep(200))
    TestRunner:assertEqual(lines({ xray_instructions = ("ш"):rep(201) }, true), "Instructions: " .. ("ш"):rep(200) .. "…",
        "a long one: its start")
    TestRunner:assertEqual(lines(nil), "", "no saved entry, no lines")
end)

TestRunner:test("the Info row reads the shown X-Ray's own saved entry", function()
    local info = debug.getinfo(1, "S").source:match("@?(.*)")
    local root = info:match("(.+)/tests/unit/[^/]+$") or "."
    local f = assert(io.open(root .. "/koassistant/xray/xray_browser.lua", "r"))
    local src = f:read("*a")
    f:close()
    local from = src:find("-- What it was built with (B568)", 1, true)
    TestRunner:assertTrue(from ~= nil, "the block is there")
    local block = src:sub(from, src:find("if self.metadata.source_label then", from, true))
    TestRunner:assertTrue(block:find("self.metadata.checkpoint and self.metadata.checkpoint_data", 1, true) ~= nil,
        "a version shown from the versions list brings its own entry")
    TestRunner:assertTrue(block:find('(self.scope and self.scope.cache_key) or "_xray_cache"', 1, true) ~= nil,
        "a section X-Ray reads its own entry, the main X-Ray the live one")
    TestRunner:assertTrue(block:find("XrayBrowser.buildLines(built_entry, XrayParser.isAcademic(self.xray_data))", 1, true) ~= nil,
        "and the lines are the helper's")
end)

-- ------------------------------------------- First appears / Last seen (B748)
print("\n  [" .. "First appears and Last seen on an entry page (B748)" .. "]")

TestRunner:test("the words: a chapter and a page, one statement for one page, 'seen' only while the reach is limited", function()
    local text = XrayBrowser.firstLastText
    TestRunner:assertEqual(text({ page = 12, chapter = "Chapter 1" }, { page = 240, chapter = "Chapter 14" }, true),
        "First appears: Chapter 1 (p. 12).\nLast seen: Chapter 14 (p. 240).")
    TestRunner:assertEqual(text({ page = 12, chapter = "Chapter 1" }, { page = 240, chapter = "Chapter 14" }, false),
        "First appears: Chapter 1 (p. 12).\nLast appears: Chapter 14 (p. 240).", "the whole book is in reach")
    TestRunner:assertEqual(text({ page = 12, chapter = "" }, { page = 240 }, true),
        "First appears: p. 12.\nLast seen: p. 240.", "a book without a table of contents")
    TestRunner:assertEqual(text({ page = 12, chapter = "Chapter 1" }, { page = 12, chapter = "Chapter 1" }, true),
        "First appears: Chapter 1 (p. 12).", "written on one page: no second statement")
    TestRunner:assertEqual(text({ page = 12, chapter = "Chapter 1" }, nil, false), "First appears: Chapter 1 (p. 12).")
end)

TestRunner:test("the line reads the STORED name index up to the reader's reach, and says nothing without it", function()
    local XrayIndex = require("koassistant.xray.xray_index")
    local saved_fn = { supported = XrayIndex.supported, layout = XrayIndex.layout, stamp = XrayIndex.stamp,
        firstLast = XrayIndex.firstLast, request = XrayIndex.request, ready = XrayIndex.ready, buildNow = XrayIndex.buildNow }
    local asked, built = {}, 0
    XrayIndex.supported = function() return true end
    XrayIndex.stamp = function() return "S" end
    XrayIndex.layout = function(file, stamp) asked.layout = { file, stamp } return { stamp = "S", forms = {} } end
    XrayIndex.firstLast = function(_layout, set, _handles, first, last)
        asked.range = { first, last }
        asked.forms = set and set.all
        return 12, 240, true
    end
    -- nothing on this path may start a pass over the book
    XrayIndex.request = function() built = built + 1 end
    XrayIndex.ready = function() built = built + 1 end
    XrayIndex.buildNow = function() built = built + 1 end
    local item = { name = "Anna Bell", aliases = { "Mrs Bell" } }
    local browser = {
        ui = { document = { file = "/books/a.epub" },
               toc = { getTocTitleByPage = function(_toc, page) return page < 100 and "Chapter 1" or "Chapter 14" end } },
        metadata = { book_file = "/books/a.epub" },
        xray_data = { characters = { item } },
        _spoilerGate = function() return 250 end,
    }
    local line = XrayBrowser._firstLastLine(browser, item, "characters", "Anna Bell")
    TestRunner:assertEqual(line, "First appears: Chapter 1 (p. 12).\nLast seen: Chapter 14 (p. 240).")
    TestRunner:assertEqual(asked.range[1], nil, "from the book's start")
    TestRunner:assertEqual(asked.range[2], 250, "to the gate Mentions clips at")
    TestRunner:assertTrue(type(asked.forms) == "table" and #asked.forms >= 2, "the entry's name and its alias are asked")
    -- protection off (no gate): the whole book, and the last page is the book's own
    browser._spoilerGate = function() return nil end
    line = XrayBrowser._firstLastLine(browser, item, "characters", "Anna Bell")
    TestRunner:assertEqual(asked.range[2], nil)
    TestRunner:assertTrue(line:find("Last appears:", 1, true) ~= nil, "no gate: 'Last appears'")
    -- a section browser: its own pages
    browser.scope, browser.scope_start, browser.scope_end = { cache_key = "k" }, 30, 60
    XrayBrowser._firstLastLine(browser, item, "characters", "Anna Bell")
    TestRunner:assertEqual(asked.range[1], 30)
    TestRunner:assertEqual(asked.range[2], 60)
    browser.scope, browser.scope_start, browser.scope_end = nil, nil, nil
    -- the index does not hold the names: no line, and no pass is started for one
    XrayIndex.firstLast = function() return nil, nil, false end
    TestRunner:assertEqual(XrayBrowser._firstLastLine(browser, item, "characters", "Anna Bell"), nil, "not indexed: nothing")
    XrayIndex.layout = function() return nil end
    TestRunner:assertEqual(XrayBrowser._firstLastLine(browser, item, "characters", "Anna Bell"), nil, "no stored index: nothing")
    TestRunner:assertEqual(built, 0, "the entry page never starts a pass over the book")
    -- a category that is not matched in the text, another book's X-Ray, a PDF
    XrayIndex.layout = function() return { stamp = "S", forms = {} } end
    XrayIndex.firstLast = function() return 12, 240, true end
    TestRunner:assertEqual(XrayBrowser._firstLastLine(browser, item, "timeline", "Anna Bell"), nil, "a timeline entry")
    browser.metadata.book_file = "/books/other.epub"
    TestRunner:assertEqual(XrayBrowser._firstLastLine(browser, item, "characters", "Anna Bell"), nil,
        "an X-Ray of a book that is not the open one")
    browser.metadata.book_file = "/books/a.epub"
    XrayIndex.supported = function() return false end
    TestRunner:assertEqual(XrayBrowser._firstLastLine(browser, item, "characters", "Anna Bell"), nil, "a PDF has no name index")
    for k, v in pairs(saved_fn) do XrayIndex[k] = v end
end)

TestRunner:test("the entry page shows it, over what other books say, and Chat about this does not send it", function()
    local b = browser()
    b._firstLastLine = function() return "First appears: The Inn (p. 3).\nLast seen: The Weir (p. 41)." end
    b._alsoSays = function() return { { file = "/b/vol1.epub", title = "Volume One", text = "Kept the light." } } end
    local item = { name = "Mira Fenn", role = "Ferryman", description = "Rows by night." }
    local blocks = b:_entryBlocks(item, "characters", "Mira Fenn")
    TestRunner:assertEqual(require("koassistant.xray.xray_page").text(blocks), "Mira Fenn (Ferryman)\n\nRows by night.\n\n"
        .. "First appears: The Inn (p. 3).\nLast seen: The Weir (p. 41).\n\n"
        .. "In other books of the group:\nVolume One: Kept the light.")
    local kinds = {}
    for i, block in ipairs(blocks) do kinds[i] = block.kind end
    TestRunner:assertEqual(table.concat(kinds, " "), "name text quiet quiet heading book")
    TestRunner:assertEqual(b:_entryChatText(item, "characters", nil).text, XrayParser.formatItemDetail(item, "characters"),
        "the entry alone")
    -- a page that cannot say it (a book with no index, a line that fails) is the page without it
    b._firstLastLine = function() error("no index") end
    b._alsoSays = function() return nil end
    TestRunner:assertEqual(#b:_entryBlocks(item, "characters", "Mira Fenn"), 2)
end)

print("")
print("  [" .. "going back: the list on the page it was left on (B026)" .. "]")

-- KOReader's Menu as far as going back needs it: switchItemTable picks the
-- page BEFORE the rows a page are recalculated; no item number means page 1,
-- a negative one keeps the page; the layout clamps a page past the end.
local function pagedMenu(b, plain_rows)
    local menu = b.menu
    menu.page = 1
    menu.perpage = plain_rows
    function menu:_recalculateDimen()
        self.perpage = self.items_per_page or plain_rows
        self.page_num = math.max(1, math.ceil(#self.item_table / self.perpage))
        if self.page > self.page_num then self.page = self.page_num end
    end
    function menu:switchItemTable(title, items, itemnumber)
        self.title = title
        self.item_table = items
        if itemnumber == nil then
            self.page = 1
        elseif itemnumber >= 0 then
            self.page = math.max(1, math.ceil(math.min(itemnumber, #items) / self.perpage))
        end
        self:_recalculateDimen()
    end
    return menu
end
local function castOf(n)
    local people = {}
    for i = 1, n do
        people[i] = string.format('{"name": "Hand %02d", "role": "Deckhand", "description": "Works the boats."}', i)
    end
    return XrayParser.parse('{ "type": "fiction", "characters": [' .. table.concat(people, ",")
        .. '], "current_state": {"summary": "now"} }')
end

TestRunner:test("a list of names comes back on its page, and the first page on its own", function()
    dial = "list"
    local b = namesBrowser(castOf(40))
    local menu = pagedMenu(b, 14)
    b:showCategoryItems(categoryOf(b, "characters"))
    TestRunner:assertEqual(menu.title, "Cast (40)")
    TestRunner:assertEqual(menu.page, 1)
    menu.page = 3 -- the reader turns to the list's last page
    b:navigateForward("Results", { { text = "x" } })
    TestRunner:assertEqual(menu.page, 1, "a page opened from it starts on its first page")
    b:navigateBack()
    TestRunner:assertEqual(menu.title, "Cast (40)")
    TestRunner:assertEqual(menu.page, 3, "the list as it was left")
    b:navigateBack()
    TestRunner:assertEqual(menu.page, 1, "the first page was left on its page 1, not on the list's 3")
end)

-- The lists' look (Settings: X-Ray, Entry Lists; B908): one reader for every
-- list of entries, and the row tells the wording how many lines it shows.
TestRunner:test("the lists' look: roomy unless the reader picked another; names alone have none", function()
    TestRunner:assertEqual(XrayBrowser.listLook(nil), "roomy")
    TestRunner:assertEqual(XrayBrowser.listLook({}), "roomy")
    TestRunner:assertEqual(XrayBrowser.listLook({ xray_entry_lists = "roomy" }), "roomy")
    TestRunner:assertEqual(XrayBrowser.listLook({ xray_entry_lists = "compact" }), "compact")
    TestRunner:assertEqual(XrayBrowser.listLook({ xray_entry_lists = "two_lines" }), "two_lines")
    TestRunner:assertEqual(XrayBrowser.listLook({ xray_entry_lists = "names" }), nil)
    TestRunner:assertEqual(XrayBrowser.listLook({ xray_entry_lists = "described" }), "roomy",
        "a value of before the looks is the default")
    -- every look but names alone shows descriptions
    for _i, look in ipairs({ "roomy", "compact", "two_lines", "described" }) do
        TestRunner:assertEqual(XrayBrowser.describedRows({ xray_entry_lists = look }), true, look)
    end
    TestRunner:assertEqual(XrayBrowser.describedRows({ xray_entry_lists = "names" }), false)
    -- the looks the setting names are looks the row engine has
    local ListRows = require("koassistant.ui.list_rows")
    for _i, look in ipairs({ "roomy", "compact", "two_lines" }) do
        TestRunner:assertEqual(type(ListRows.LOOKS[look]), "table", look)
    end
end)

TestRunner:test("a result's line is worded for the lines its row shows", function()
    local item = { name = "Zora", description = "Zora leads the crossing. She counts the boats twice." }
    local row = XrayBrowser.resultRow({ name = "Zora", item = item, category_key = "characters", label = "Cast" }, true)
    TestRunner:assertEqual(row.list_row.detail(), "… leads the crossing. She counts the boats twice.")
    TestRunner:assertEqual(row.list_row.detail(1), "… leads the crossing. She counts the boats twice.")
    TestRunner:assertEqual(row.list_row.detail(2), "… leads the crossing. She counts the boats twice.")
    local XrayParser = require("koassistant.xray.xray_parser")
    local found = XrayBrowser.resultRow({ name = "Zora", item = item, category_key = "characters", label = "Cast",
        match_field = "description", holds = XrayParser.searchMatcher("boats") }, true)
    TestRunner:assertEqual(found.list_row.detail(1), "She counts the boats twice.")
    TestRunner:assertEqual(found.list_row.detail(2), "She counts the boats twice.")
    -- a long text: each count is handed what no row of that many lines shows past
    local long = { name = "Zora", description = "Zora leads. " .. string.rep("She counts the boats twice. ", 30) }
    local long_row = XrayBrowser.resultRow({ name = "Zora", item = long, category_key = "characters", label = "Cast" }, true)
    TestRunner:assertEqual(#long_row.list_row.detail(1) <= 220 + #"… " + #"…", true, "one line: " .. #long_row.list_row.detail(1))
    TestRunner:assertEqual(#long_row.list_row.detail(2) > #long_row.list_row.detail(1) + 200, true,
        "two lines: " .. #long_row.list_row.detail(2))
    TestRunner:assertEqual(long_row.list_row.detail(1):sub(1, #"… leads. She counts"), "… leads. She counts",
        "and one line runs on past a first sentence of two words")
end)

TestRunner:test("a described list's page is counted in that list's own rows", function()
    dial = "list"
    local ListRows = require("koassistant.ui.list_rows")
    local saved_per_page = ListRows.perPage
    ListRows.perPage = function() return 11 end
    local ok, err = pcall(function()
        local b = browser(castOf(40))
        b._base_metrics = {}
        local menu = pagedMenu(b, 14)
        b:showCategoryItems(categoryOf(b, "characters"))
        TestRunner:assertEqual(menu.perpage, 11, "eleven described rows a page")
        menu.page = 4 -- rows 34 to 40: a page that a list of 14 rows a page does not have
        b:navigateForward("Results", { { text = "x" } })
        TestRunner:assertEqual(menu.perpage, 14, "the page opened from it holds a list's own rows")
        b:navigateBack()
        TestRunner:assertEqual(menu.perpage, 11)
        TestRunner:assertEqual(menu.page, 4, "page 4 of 4, not cut to the 3 pages of 14 rows")
    end)
    ListRows.perPage = saved_per_page
    if not ok then error(err, 0) end
end)

TestRunner:test("the screen turned while a page was open over it: its rows are counted for the new height", function()
    dial = "list"
    local ListRows = require("koassistant.ui.list_rows")
    local saved_per_page = ListRows.perPage
    local fits = 10
    ListRows.perPage = function() return fits end
    local ok, err = pcall(function()
        local b = browser(castOf(40))
        b._base_metrics = {}
        local menu = pagedMenu(b, 14)
        menu.screen_h = 1448
        b:showCategoryItems(categoryOf(b, "characters"))
        TestRunner:assertEqual(menu.perpage, 10)
        menu.page = 3 -- rows 21 to 30
        b:navigateForward("Results", { { text = "x" } })
        menu.screen_h, fits = 1072, 7
        b:navigateBack()
        TestRunner:assertEqual(menu.perpage, 7, "as many as the lower screen takes")
        TestRunner:assertEqual(menu.page, 3, "rows 15 to 21 hold the row that topped the page")
        -- turned back while on the list itself: FullPage asks the page
        fits = 10
        TestRunner:assertTrue(b._lines_page == true and b:_linesPerPage() == 10, "a page of described rows counts them")
    end)
    ListRows.perPage = saved_per_page
    if not ok then error(err, 0) end
end)

TestRunner:test("a list rebuilt shorter while a page was open over it ends on its last page", function()
    dial = "list"
    local b = namesBrowser(castOf(40))
    local menu = pagedMenu(b, 14)
    b:showCategoryItems(categoryOf(b, "characters"))
    menu.page = 3
    b:navigateForward("Results", { { text = "x" } })
    -- the page under it lists fewer rows by the time the reader comes back
    local under = b.nav_stack[#b.nav_stack]
    while #under.items > 20 do table.remove(under.items) end
    b:navigateBack()
    TestRunner:assertEqual(menu.page, 2, "20 rows are two pages: the last one")
end)

-- B907, the line above a list of mentions: a count of one reads "1 mention",
-- in every scope such a list has

TestRunner:test("one mention is '1 mention': in a chapter, up to a page, in the whole book", function()
    local line = XrayBrowser.mentionsLine
    TestRunner:assertEqual(line("The Grafter", nil, 1), "The Grafter: 1 mention")
    TestRunner:assertEqual(line("The Grafter", nil, 2), "The Grafter: 2 mentions")
    TestRunner:assertEqual(line("The Grafter", 4, 1), "The Grafter (up to p. 4): 1 mention")
    TestRunner:assertEqual(line("The Grafter", 4, 0), "The Grafter (up to p. 4): 0 mentions")
    TestRunner:assertEqual(line(nil, 4, 1), "Whole book (up to p. 4): 1 mention")
    TestRunner:assertEqual(line(nil, 4, 12), "Whole book (up to p. 4): 12 mentions")
    TestRunner:assertEqual(line(nil, nil, 1), "Whole book: 1 mention")
    TestRunner:assertEqual(line(nil, nil, 3), "Whole book: 3 mentions")
end)

TestRunner:test("no list of mentions words its count by hand", function()
    local f = assert(io.open("koassistant/xray/xray_browser.lua", "r"))
    local src = f:read("*a")
    f:close()
    -- the one builder, and the chapter list without a title (its own two strings)
    local _s, plural = src:gsub('_%("[^"\n]-%%%d mentions"%)', "")
    TestRunner:assertEqual(plural, 5, "four scopes in mentionsLine, and the untitled chapter's")
    local _t, singular = src:gsub('_%("[^"\n]-%%%d mention"%)', "")
    TestRunner:assertEqual(singular, 5, "each with its form for a count of one")
end)

-- ------------------------------------------------------------------ cleanup
SDS.resolve = saved_resolve
ActionCache.getAvailableArtifactsWithPinned = saved_artifacts
ActionCache.getNeverMergePairs, ActionCache.addNeverMergePair = saved_get_never, saved_add_never
ActionCache.removeNeverMergePair = saved_remove_never
rawset(util, "splitToChars", saved_split)
package.loaded["koassistant.xray.xray_browser"] = had_browser
package.loaded["koassistant.ui.list_rows"] = had_list_rows
for i = #saved, 1, -1 do package.loaded[saved[i].name] = saved[i].value end

return TestRunner:summary()
