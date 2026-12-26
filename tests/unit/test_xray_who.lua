-- Who of the entries that have one name is likelier meant at the reader's place
-- (koassistant/xray/xray_who.lua; B1049): who stands first on the card of a
-- shared name and in the question a lookup asks.
--
--   * the order: whom the book called by a name of their own on the last pages,
--     then whom it never calls so, then whom it named long ago; nobody left out
--   * what counts as a name of their own: not the shared one, not a part of a
--     longer name, not a word in small letters where the reader set capitals
--   * what is read for it: the book's name index, or the last pages alone while
--     the index lacks the names (in a PDF nothing: its pages take long to
--     read); nothing for another book, one thing listed twice
-- On a real page: tests/scenarios/s41_xray_shared_name.lua.
--
-- Run: lua tests/unit/test_xray_who.lua  (or lua tests/run_tests.lua --unit)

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
local XrayWho = require("koassistant.xray.xray_who")
local XrayIndex = require("koassistant.xray.xray_index")
local ContextExtractor = require("koassistant.request.context_extractor")

local function eq(got, want, what) TestRunner:assertEqual(got, want, what) end

print("")
print("  [the order]")

TestRunner:test("named on the last pages, the latest first; then never named; then named long ago", function()
    local function order(n, last, here) return table.concat(XrayWho.order(n, last, here), " ") end
    eq(order(3, {}, 50), "1 2 3", "nothing known: as they came")
    eq(order(3, { [2] = 50 }, 50), "2 1 3", "on this very page")
    eq(order(3, { [1] = 44, [3] = 48 }, 50), "3 1 2")
    eq(order(3, { 48, 48, 48 }, 50), "1 2 3", "all alike: as they came")
    eq(order(3, { [1] = 12, [2] = 40 }, 50), "2 3 1", "ten pages back is near; the one never named stands before the one named long ago")
    eq(order(3, { [1] = 39, [2] = 12 }, 50), "3 1 2", "eleven pages back is not; of two of those the later one first")
    eq(XrayWho.NEAR, 10)
end)

print("")
print("  [names of their own]")

local TOBIAS = { name = "Tobias Venn", aliases = { "the Keeper", "Venn" }, description = "Rows the ferry." }
local ILSE = { name = "Ilse Marrow", aliases = { "the Keeper" }, description = "Keeps the ledger." }
local NAN = { name = "The Keeper", description = "Called nothing else." }
local function xray(...) return { characters = { ... }, locations = {}, themes = {}, lexicon = {}, timeline = {} } end
local function sorted(list) table.sort(list) return table.concat(list, ", ") end

TestRunner:test("the name they share is nobody's own; somebody with no other has none; a longer name that holds one is left alone", function()
    local own = XrayWho.ownNames(xray(TOBIAS, ILSE, NAN), { TOBIAS, ILSE, NAN })
    eq(sorted(own[1].set.all), "tobias venn, venn")
    eq(sorted(own[2].set.all), "ilse marrow")
    eq(own[3], false, "called by the shared name alone")
    eq(#own[1].handles + #own[2].handles, 0)
    -- another entry's name with his in it, and a shared name with hers in it
    own = XrayWho.ownNames(xray(TOBIAS, ILSE, { name = "Old Venn's mill" }), { TOBIAS, ILSE })
    eq(sorted(own[1].handles), "old venn's mill")
    local a = { name = "Marrow", aliases = { "Widow Marrow" } }
    local b = { name = "Oona Pike", aliases = { "Widow Marrow" } }
    own = XrayWho.ownNames(xray(a, b), { a, b })
    eq(sorted(own[1].set.all) .. " / " .. sorted(own[1].handles), "marrow / widow marrow", "\"Widow Marrow\" says nothing of which")
end)

TestRunner:test("one thing listed twice: the same main name, each time in another category", function()
    local function row(item, key) return { item = item, category_key = key } end
    local road, term = { name = "Salt Road" }, { term = "salt road" }
    eq(XrayWho.oneThing({ row(road, "locations"), row(term, "lexicon") }), true)
    eq(XrayWho.oneThing({ row(TOBIAS, "characters"), row(ILSE, "characters") }), false)
    eq(XrayWho.oneThing({ row({ name = "Gil" }, "characters"), row({ name = "Gil" }, "characters") }), false, "two of one name in one list are two")
    eq(XrayWho.oneThing({ row(road, "locations"), row({ name = "Toll Road", aliases = { "Salt Road" } }, "lexicon") }), false)
    eq(XrayWho.oneThing({ row(road, "locations") }), false, "one alone is not a question")
    eq(XrayWho.oneThing({ row(road, "locations"), { stub = { name = "Salt Road" }, category_key = "lexicon" } }), true, "a carried listing too")
    eq(XrayWho.oneThing({ { name = "Salt Road", item = {}, category_key = "locations" }, { name = "Salt road", item = {}, category_key = "lexicon" } }), true, "hits")
end)

print("")
print("  [at the reader's place]")

-- A book of forty pages, `on` = what stands on which; the pages read are noted
local FILE = "/books/keepers.epub"
local function book(on)
    local read = {}
    local doc = { file = FILE, info = { number_of_pages = 40 }, read = read }
    function doc:getPageXPointer(p) return p <= 40 and "p" .. p or nil end
    function doc:getTextFromXPointers(from)
        local p = tonumber(from:match("%d+"))
        read[#read + 1] = p
        return on[p] or "Nothing is said here."
    end
    return doc
end
-- Who stands first with the reader on a page: the names in order, and what
-- was read. o = { layout = the index's, two_pages, file, data, rows }
local saved = { XrayIndex.stamp, XrayIndex.layout, ContextExtractor.currentPage, ContextExtractor.documentEndXPointer }
local function at(page, on, o)
    o = o or {}
    local doc = book(on)
    if o.pdf then doc.info.has_pages = true end
    if o.two_pages then doc.getVisiblePageCount = function() return 2 end end
    XrayIndex.stamp = function() return "stamp" end
    XrayIndex.layout = function(file, stamp) return file == FILE and stamp == "stamp" and o.layout or nil end
    ContextExtractor.currentPage = function() return page end
    ContextExtractor.documentEndXPointer = function() return "end" end
    local rows = o.rows or { { item = TOBIAS, category_key = "characters" }, { item = ILSE, category_key = "characters" },
        { item = NAN, category_key = "characters" } }
    local ok, out = pcall(XrayWho.sorted, o.no_reader ~= true and { document = doc } or nil, o.file or FILE,
        o.data or xray(TOBIAS, ILSE, NAN), rows)
    XrayIndex.stamp, XrayIndex.layout = saved[1], saved[2]
    ContextExtractor.currentPage, ContextExtractor.documentEndXPointer = saved[3], saved[4]
    if not ok then error(out, 0) end
    local names = {}
    for i, r in ipairs(out) do names[i] = ((r.stub or r.item).name:match("%S+$")) end
    local span = #doc.read == 0 and "nothing" or doc.read[1] .. " to " .. doc.read[#doc.read]
    return table.concat(names, " ") .. " / " .. span, out == rows
end
local TEXT = { [4] = "Ilse Marrow counts.", [18] = "Tobias Venn rows. The Keeper sleeps.", [21] = "Ilse Marrow counts. The Keeper sleeps.",
    [22] = "Venn rows.", [23] = "The Keeper sleeps." }

TestRunner:test("without the index the last pages alone are read, up to the one on the screen", function()
    eq((at(23, TEXT)), "Venn Marrow Keeper / 13 to 23")
    eq((at(21, TEXT)), "Marrow Venn Keeper / 11 to 21", "what comes later says nothing yet")
    eq((at(4, TEXT)), "Marrow Venn Keeper / 1 to 4", "near the book's start")
    eq((at(21, TEXT, { two_pages = true })), "Venn Marrow Keeper / 12 to 22", "two pages side by side: both are on the screen")
    eq((at(38, TEXT)), "Venn Marrow Keeper / 28 to 38", "nobody named there: as they came")
end)

TestRunner:test("the index says it for the whole book, and nothing is read", function()
    local forms = { "tobias venn", "venn", "ilse marrow" }
    ContextExtractor.documentEndXPointer = function() return "end" end
    local layout = { forms = XrayIndex.scan(book(TEXT), forms, 1, 40) }
    ContextExtractor.documentEndXPointer = saved[4]
    eq((at(23, TEXT, { layout = layout })), "Venn Marrow Keeper / nothing")
    eq((at(38, TEXT, { layout = layout })), "Keeper Venn Marrow / nothing", "both last named long ago: whom it never names stands first")
    -- an index of a time before an entry was there
    layout.forms["ilse marrow"] = nil
    eq((at(23, TEXT, { layout = layout })), "Venn Marrow Keeper / 13 to 23", "a name it lacks: the last pages after all")
end)

TestRunner:test("a name inside a longer one, and one in small letters that the reader set to capitals, name nobody", function()
    local mill = { name = "Old Venn's mill" }
    eq((at(9, { [6] = "Ilse Marrow counts.", [8] = "At Old Venn's mill." }, { data = xray(TOBIAS, ILSE, NAN, mill) })), "Marrow Venn Keeper / 1 to 9")
    local rose = { name = "Rose", aliases = { "the Keeper" }, _caps = { ["rose"] = true } }
    local rows = { { item = ILSE, category_key = "characters" }, { item = rose, category_key = "characters" } }
    eq((at(9, { [6] = "Ilse Marrow counts.", [8] = "A rose stood there." }, { data = xray(ILSE, rose), rows = rows })), "Marrow Rose / 1 to 9")
    eq((at(9, { [6] = "Ilse Marrow counts.", [8] = "Then Rose stood there." }, { data = xray(ILSE, rose), rows = rows })), "Rose Marrow / 1 to 9")
end)

TestRunner:test("somebody carried from an earlier book stands where the page has them", function()
    local rows = { { item = TOBIAS, category_key = "characters" }, { stub = { name = "Vex", aliases = { "the Keeper" }, category = "characters" },
        stub_idx = 1, category_key = "characters" } }
    eq((at(9, { [6] = "Tobias Venn rows.", [8] = "Vex barks." }, { data = xray(TOBIAS), rows = rows })), "Vex Venn / 1 to 9")
end)

TestRunner:test("a PDF: by its index, and as they came until it is there", function()
    local forms = { "tobias venn", "venn", "ilse marrow" }
    ContextExtractor.documentEndXPointer = function() return "end" end
    local layout = { forms = XrayIndex.scan(book(TEXT), forms, 1, 40) }
    ContextExtractor.documentEndXPointer = saved[4]
    eq((at(21, TEXT, { pdf = true, layout = layout })), "Marrow Venn Keeper / nothing")
    local told, same = at(21, TEXT, { pdf = true })
    eq(told, "Venn Marrow Keeper / nothing")
    TestRunner:assertTrue(same, "the rows as they were handed over")
end)

TestRunner:test("as they came, and nothing read: a book that is not the open one, no book open, one thing listed twice, one alone", function()
    for what, o in pairs({ other = { file = "/books/other.epub" }, closed = { no_reader = true },
        thing = { rows = { { item = { name = "Salt Road" }, category_key = "locations" }, { item = { name = "Salt Road" }, category_key = "lexicon" } } },
        alone = { rows = { { item = TOBIAS, category_key = "characters" } } } }) do
        local told, same = at(23, TEXT, o)
        TestRunner:assertTrue(told:find("/ nothing$") ~= nil and same, what .. ": " .. told)
    end
end)

return TestRunner:summary()
