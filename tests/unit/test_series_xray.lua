--[[
Unit tests: the X-Ray of a series or a project (koassistant/xray/series_xray.lua,
B1056, ref #90): which books it shows from where the reader is, the later ones
held back and one more for each confirm, a volume whose file is gone from what the
others keep of it, how the entries of several books are joined, what a page says,
the search; and the results index's word on how far a
book's X-Ray goes (ActionCache.xrayReach), which the Group Hub's rows read.

Real ActionCache and BookGroups on per-book sidecar folders (test_xray_predecessor's
harness).

Run: lua tests/unit/test_series_xray.lua  (auto-discovered by run_tests.lua --unit)
]]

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
require("mock_koreader")

local TestRunner = require("test_runner"):new()
function TestRunner:suite(name) print(string.format("\n  [%s]", name)) end
function TestRunner:eq(a, b, msg) self:assertEqual(a, b, msg) end
function TestRunner:ok(v, msg) self:assertTrue(not not v, msg) end
print("Running: test_series_xray")
print("")

-- ---------------------------------------------------------------- harness
local TMP_ROOT = "/tmp/koassistant_series_xray_test_" .. tostring(os.time())
    .. "_" .. tostring(math.random(100000))
local function book(name)
    local path = TMP_ROOT .. "/" .. name .. ".epub"
    os.execute(string.format("mkdir -p %q", path .. ".sdr"))
    return path
end
local ONE, TWO, THREE, FOUR = book("one"), book("two"), book("three"), book("four")
local STUDY, OTHER = book("study"), book("other")

local STANDINS = { "luasettings", "docsettings", "util" }
local UNLOADED = { "koassistant.artifacts.action_cache", "koassistant.books.book_groups",
    "koassistant.xray.series_xray" }
local prior = {}
for _idx, name in ipairs(STANDINS) do prior[name] = package.loaded[name] end
for _idx, name in ipairs(UNLOADED) do package.loaded[name] = nil end
local prior_settings = rawget(_G, "G_reader_settings")

package.loaded["luasettings"] = {
    open = function()
        local store = {}
        local inst
        inst = {
            readSetting = function(_self, key, default)
                if store[key] == nil then return default end
                return store[key]
            end,
            saveSetting = function(_self, key, value) store[key] = value return inst end,
            delSetting = function(_self, key) store[key] = nil return inst end,
            flush = function() end,
            close = function() end,
        }
        return inst
    end,
}
_G.G_reader_settings = {
    _store = {}, flushed = 0,
    readSetting = function(self, key, default)
        if self._store[key] == nil then return default end
        return self._store[key]
    end,
    saveSetting = function(self, key, value) self._store[key] = value end,
    flush = function(self) self.flushed = self.flushed + 1 end,
}
package.loaded["docsettings"] = {
    getSidecarDir = function(_self, doc_path) return doc_path .. ".sdr" end,
    isHashLocationEnabled = function() return false end,
    open = function() return { readSetting = function() end, close = function() end } end,
}
package.loaded["util"] = {
    makePath = function(dir) os.execute(string.format("mkdir -p %q", dir)) end,
}

local ActionCache = require("koassistant.artifacts.action_cache")
local BookGroups = require("koassistant.books.book_groups")
local XrayParser = require("koassistant.xray.xray_parser")
local SeriesXray = require("koassistant.xray.series_xray")
local json = require("json")

local function saveXray(path, data, reach)
    local text = type(data) == "string" and data or json.encode(data)
    assert(ActionCache.setXrayCache(path, text, reach or 1, { model = "m", used_book_text = true,
        full_document = (reach or 1) >= 1 or nil }))
end

local cleared = {}
ActionCache.setLookupChainResolver(function(file) return cleared[file] == true end)

local series = BookGroups.create("The Low Road")
for _idx, path in ipairs({ ONE, TWO, THREE, FOUR }) do BookGroups.addBook(series.id, path) end
local project = BookGroups.create("Harbour Papers")
BookGroups.setKind(project.id, BookGroups.KIND_PROJECT)
for _idx, path in ipairs({ TWO, STUDY, OTHER }) do BookGroups.addBook(project.id, path) end

local function group(id) return BookGroups.byId(id) end

local function kindOf(kinds, key)
    for _idx, kind in ipairs(kinds) do if kind.key == key then return kind end end
end
local function rowOf(kind, name)
    for _idx, row in ipairs(kind and kind.rows or {}) do if row.name == name then return row end end
end
local function names(kind)
    local out = {}
    for i, row in ipairs(kind.rows) do out[i] = row.name end
    return table.concat(out, "|")
end
-- (books put together by hand: what join and the texts read of a view)
local function view(datas, ordered)
    local v = { books = {}, bare = {}, total = #datas, ordered = ordered ~= false }
    for i, data in ipairs(datas) do
        data.type = data.type or data.key_figures and "nonfiction" or "fiction"
        v.books[i] = { file = "/b" .. i, title = "Volume " .. i, number = i, data = data,
            entry = { progress_decimal = 1 } }
    end
    return v
end

-- ---------------------------------------------------------------- the anchor
TestRunner:suite("where the reader is in the group")

TestRunner:test("the open book, else the last one begun, else the first", function()
    local read = { [ONE] = 1, [TWO] = 0.4, [THREE] = 0.02 }
    local function readTo(file) return read[file] end
    TestRunner:eq(SeriesXray.anchorOf(group(series.id), THREE, readTo), THREE, "the open book is a member")
    TestRunner:eq(SeriesXray.anchorOf(group(series.id), OTHER, readTo), TWO,
        "another book is open: the last one begun, and a look into the next is not a beginning")
    TestRunner:eq(SeriesXray.anchorOf(group(series.id), nil, function() end), ONE, "none begun")
    TestRunner:eq(SeriesXray.anchorOf(group(project.id), nil, function() return 0.9 end), TWO,
        "a project has no order: its first book")
    TestRunner:eq(SeriesXray.anchorOf({ books = {} }, ONE, readTo), nil, "a group without books")
end)

TestRunner:test("in a project with volumes of a series in it: the last of those begun (B419)", function()
    local mixed = BookGroups.create("All About The Road")
    BookGroups.setKind(mixed.id, BookGroups.KIND_PROJECT)
    for _idx, path in ipairs({ THREE, STUDY, ONE }) do BookGroups.addBook(mixed.id, path) end
    local read = { [STUDY] = 1, [ONE] = 1, [THREE] = 0.4 }
    local function readTo(file) return read[file] end
    local at = SeriesXray.anchorOf(group(mixed.id), nil, readTo)
    read[THREE] = 0.02
    local before = SeriesXray.anchorOf(group(mixed.id), nil, readTo)
    local open = SeriesXray.anchorOf(group(mixed.id), STUDY, readTo)
    BookGroups.remove(mixed.id)
    TestRunner:eq(at, THREE, "by the series' order, not the project's: what comes later there is held back here too")
    TestRunner:eq(before, ONE, "a look into the next volume is not a beginning")
    TestRunner:eq(open, STUDY, "an open book of the project is where the reader is")
end)

TestRunner:test("none begun and the first books gone: the first one that is there", function()
    local saved = BookGroups.fileExists
    BookGroups.fileExists = function(file) return file == THREE or file == FOUR end
    local at = SeriesXray.anchorOf(group(series.id), nil, function() end)
    BookGroups.fileExists = function() return false end
    local nowhere = SeriesXray.anchorOf(group(series.id), nil, function() end)
    BookGroups.fileExists = saved
    TestRunner:eq(at, THREE, "read and deleted: the reader is past them")
    TestRunner:eq(nowhere, ONE, "a card that is out: the first")
end)

-- ---------------------------------------------------------------- the books in view
TestRunner:suite("which books are in it")

TestRunner:test("the books before the reader, in the group's order; one without an X-Ray is named", function()
    saveXray(ONE, { characters = { { name = "Ada Reed", description = "Keeps the gate." } } })
    saveXray(THREE, { characters = { { name = "Ada Reed", description = "Leaves the gate." } } }, 0.4)
    saveXray(FOUR, { characters = { { name = "Sefa Quill", description = "Comes at the end." } } })
    local v = SeriesXray.booksInView(group(series.id), THREE)
    TestRunner:eq(#v.books, 2, "one and three")
    TestRunner:eq(v.books[1].file .. v.books[1].number, ONE .. "1", "the first book first, with its number")
    TestRunner:eq(v.books[2].file .. v.books[2].number, THREE .. "3", "the reader's own book is in")
    TestRunner:eq(table.concat(v.bare, "|"), TWO, "the one that has no X-Ray")
    TestRunner:eq(v.total, 4, "of four")
    TestRunner:ok(v.ordered, "a series")
end)

TestRunner:test("a later book is held back, comes with one confirm each, and with a book read to its end", function()
    local v = SeriesXray.booksInView(group(series.id), ONE)
    TestRunner:eq(#v.books, 1, "from the first book: itself")
    TestRunner:eq(#v.bare, 0, "nothing is said of a book that is held back, not that it has no X-Ray either")
    TestRunner:eq(v.next.file .. v.next.number, THREE .. "3",
        "the next one that has an X-Ray is offered, by its place in the group")
    local before = v.stamp

    v = SeriesXray.booksInView(group(series.id), ONE, 1)
    TestRunner:eq(#v.books, 2, "one confirm, one book")
    TestRunner:eq(v.books[2].revealed, true, "marked as confirmed")
    TestRunner:eq(v.next.file, FOUR, "the next confirm is the one after it")
    TestRunner:ok(v.stamp ~= before, "the stamp follows")

    v = SeriesXray.booksInView(group(series.id), ONE, 2)
    TestRunner:eq(#v.books .. tostring(v.next), "3nil", "all of them, nothing left to offer")

    cleared = { [ONE] = true, [TWO] = true }
    v = SeriesXray.booksInView(group(series.id), ONE)
    TestRunner:eq(#v.books, 2, "the first two are read: the third is in reach")
    TestRunner:eq(v.books[2].revealed, nil, "and needed no confirm")
    TestRunner:eq(table.concat(v.bare, "|"), TWO, "the second has no X-Ray, and is in reach")
    TestRunner:eq(v.next.file, FOUR, "the fourth waits for the third")
    cleared = {}
end)

TestRunner:test("a project shows every book, whichever is open", function()
    saveXray(STUDY, { key_figures = { { name = "Ada Reed", description = "Her letters." } } })
    local v = SeriesXray.booksInView(group(project.id), OTHER)
    TestRunner:eq(#v.books, 1, "the one that has an X-Ray")
    TestRunner:eq(table.concat(v.bare, "|"), TWO .. "|" .. OTHER, "the two that have none, in the group's order")
    TestRunner:eq(v.next, nil, "nothing is held back")
    TestRunner:ok(not v.ordered, "no order")
end)

TestRunner:test("a project holds a later volume of a series back too, and offers it (B419)", function()
    local mixed = BookGroups.create("All About The Road")
    BookGroups.setKind(mixed.id, BookGroups.KIND_PROJECT)
    for _idx, path in ipairs({ THREE, STUDY, ONE }) do BookGroups.addBook(mixed.id, path) end
    local v = SeriesXray.booksInView(group(mixed.id), ONE)
    local more = SeriesXray.booksInView(group(mixed.id), ONE, 1)
    local from_study = SeriesXray.booksInView(group(mixed.id), STUDY)
    BookGroups.remove(mixed.id)
    TestRunner:eq(#v.books .. v.books[1].file .. v.books[2].file, "2" .. STUDY .. ONE, "from the first volume: it and the study")
    TestRunner:eq(v.next and v.next.file, THREE, "the later volume is offered")
    TestRunner:ok(not v.ordered, "it stays a project")
    TestRunner:eq(#more.books .. tostring(more.next), "3nil", "one confirm brings it")
    TestRunner:eq(#from_study.books, 3, "a book that is in no series holds nothing back")
end)

TestRunner:test("a book of a series and a project: a lookup reads both, a page the group it is of (B419)", function()
    local list = ActionCache.groupXrays(TWO)
    TestRunner:eq(#list, 2)
    TestRunner:eq(list[1].file .. list[2].file, ONE .. STUDY, "the volume before it, then the project's other book")
    local v = SeriesXray.booksInView(group(project.id), TWO)
    TestRunner:eq(#v.books .. v.books[1].file, "1" .. STUDY, "the project's page")
    v = SeriesXray.booksInView(group(series.id), TWO)
    TestRunner:eq(#v.books .. v.books[1].file, "1" .. ONE, "the series' page")
end)

-- ---------------------------------------------------------------- read and deleted
TestRunner:suite("a volume whose file is gone, from what the others keep of it (B1096)")

local GONE, NEXT, LAST = book("gone"), book("next"), book("last")
local tales = BookGroups.create("Tales")
for _idx, path in ipairs({ GONE, NEXT, LAST }) do BookGroups.addBook(tales.id, path) end
local function from(text, extra)
    local row = { source = "The First Tale", file = GONE, description = text }
    for k, v in pairs(extra or {}) do row[k] = v end
    return row
end
-- the view with these files gone
local function without(gone, anchor)
    local saved = BookGroups.fileExists
    BookGroups.fileExists = function(file) return not gone[file] end
    local ok, v = pcall(SeriesXray.booksInView, group(tales.id), anchor)
    BookGroups.fileExists = saved
    assert(ok, v)
    return v
end

TestRunner:test("its entries, from the carried lists and the lines on the others' own; of two copies the longer", function()
    saveXray(NEXT, {
        characters = { { name = "Ada Reed", aliases = { "Ada" }, description = "Leaves the gate.",
            background = { { source = "The First Tale", file = GONE, text = "Keeps the gate." } } } },
        __dormant = {
            from("Rows the mail.", { name = "Joss Fenn", category = "characters", role = "Rower" }),
            from("The gate at the low road.", { name = "Tollgate", category = "locations" }),
            from("What the road takes.", { name = "Toll", category = "lexicon" }),
        } })
    saveXray(LAST, {
        characters = { { name = "Sefa Quill", description = "Comes at the end." } },
        __dormant = {
            from("Keeps the gate, and the book of who passed.", { name = "Ada", category = "characters" }),
            -- (a row another book gave, with this one's line on it)
            { name = "Joss Fenn", category = "characters", source = "The Next Tale", file = NEXT,
                description = "Rows on.", background = { { source = "The First Tale", file = GONE, text = "Rows." } } },
        } })
    local v = without({ [GONE] = true }, LAST)
    TestRunner:eq(#v.books, 3, "it stands in its place")
    local first = v.books[1]
    TestRunner:eq(first.file .. first.number .. tostring(first.gone), GONE .. "1true")
    TestRunner:eq(first.title, "The First Tale", "by the title the others knew it by, not its file's name")
    TestRunner:eq(table.concat(v.bare, "|"), GONE, "and is still named as missing")
    TestRunner:eq(first.data.type .. #first.data.characters .. #first.data.locations .. #first.data.lexicon, "fiction211",
        "each under its own kind, nobody twice")
    local ada, joss
    for _idx, item in ipairs(first.data.characters) do
        if item.description:find("gate", 1, true) then ada = item else joss = item end
    end
    TestRunner:eq(ada.description, "Keeps the gate, and the book of who passed.", "the longer copy")
    TestRunner:eq(joss.name .. joss.role .. joss.description, "Joss FennRowerRows the mail.")
    TestRunner:eq(first.data.lexicon[1].term .. first.data.lexicon[1].definition, "TollWhat the road takes.")
    TestRunner:eq(first.data[XrayParser.DORMANT_KEY], nil, "a list of its own it has none")
end)

TestRunner:test("it is joined with the others and says so over its text", function()
    local v = without({ [GONE] = true }, LAST)
    local kinds = SeriesXray.join(v.books, SeriesXray.neverPairs(v.books))
    local people = kindOf(kinds, "people")
    local ada, joss = rowOf(people, "Ada Reed") or rowOf(people, "Ada"), rowOf(people, "Joss Fenn")
    TestRunner:eq(SeriesXray.booksLabel(ada, v), "Books 1, 2")
    TestRunner:eq(SeriesXray.booksLabel(joss, v), "Book 1", "one no other book has an entry for")
    local heads = {}
    for _idx, piece in ipairs(SeriesXray.entryBlocks(ada, v)) do
        if piece.kind == "heading" then heads[#heads + 1] = piece.text end
    end
    TestRunner:eq(heads[1], "Book 1 \u{00B7} The First Tale (kept by the other books)")
    TestRunner:eq(#heads, 2)
    TestRunner:ok(not heads[2]:find("kept", 1, true), "the second has its own X-Ray")
    local hits = SeriesXray.search(kinds, "who passed")
    TestRunner:eq(#hits, 1, "and the search reads it")
end)

TestRunner:test("its type is that of its own rows, whatever the books that keep them are", function()
    saveXray(NEXT, { key_figures = { { name = "Ada Reed", description = "Her letters." } },
        __dormant = { from("Kept the tolls.", { name = "Marten Low", category = "key_figures" }),
            from("Who may pass.", { name = "Right of way", category = "core_concepts" }) } })
    saveXray(LAST, { characters = { { name = "Marten Low", description = "In the tale.",
        background = { { source = "The First Tale", file = GONE, text = "Tolls." } } } } })
    local first = without({ [GONE] = true }, LAST).books[1]
    TestRunner:eq(first.data.type .. #first.data.key_figures .. #first.data.core_concepts, "nonfiction11")
    TestRunner:eq(first.data.key_figures[1].description, "Kept the tolls.")
end)

TestRunner:test("whom the reader keeps apart stay two", function()
    -- (each in another book: within one a reading of its list joins them)
    saveXray(NEXT, { characters = {}, __dormant = {
        from("The elder.", { name = "Ada", category = "characters" }) } })
    saveXray(LAST, { characters = {}, __dormant = {
        from("The younger of the two.", { name = "Ada Reed", aliases = { "Ada" }, category = "characters" }) } })
    local one = without({ [GONE] = true }, LAST).books[1]
    TestRunner:eq(#one.data.characters, 1, "one's name is another's nickname: one")
    local saved = ActionCache.getNeverMergePairs
    ActionCache.getNeverMergePairs = function(file) return file == LAST and { { "Ada", "Ada Reed" } } or {} end
    local ok, view_of_two = pcall(without, { [GONE] = true }, LAST)
    ActionCache.getNeverMergePairs = saved
    assert(ok, view_of_two)
    local two = view_of_two.books[1]
    TestRunner:eq(#two.data.characters, 2, "kept apart in a book of the series")
end)

TestRunner:test("nothing is made of a volume that is there, that nobody keeps anything of, or that is held back", function()
    local v = without({}, LAST)
    TestRunner:eq(#v.books .. table.concat(v.bare), "2" .. GONE, "there, and never had an X-Ray")
    saveXray(NEXT, { characters = { { name = "Ada Reed", description = "Leaves." } } })
    saveXray(LAST, { characters = { { name = "Sefa Quill", description = "Comes at the end." } } })
    v = without({ [GONE] = true }, LAST)
    TestRunner:eq(#v.books .. table.concat(v.bare), "2" .. GONE, "no other book knows anything of it")
    BookGroups.moveBook(tales.id, GONE, 1)
    BookGroups.moveBook(tales.id, GONE, 1)
    saveXray(NEXT, { characters = { { name = "Ada Reed", description = "Leaves." } },
        __dormant = { from("Kept.", { name = "Joss Fenn", category = "characters" }) } })
    v = without({ [GONE] = true }, NEXT)
    TestRunner:eq(group(tales.id).books[3], GONE, "(it is the last volume now)")
    TestRunner:eq(#v.books .. #v.bare, "10", "a later volume is not named, nor shown from what an earlier one keeps")
end)

-- ---------------------------------------------------------------- the join
TestRunner:suite("one entry across the books")

TestRunner:test("by a name on one side, through a chain of names, and by nothing less", function()
    local v = view({
        { characters = { { name = "Ada Reed", aliases = { "the Warden" }, description = "Keeps the gate." },
            { name = "Bram Cole", description = "Rows." } } },
        { characters = { { name = "Ada Reed", description = "Leaves." },
            { name = "Captain Cole", aliases = { "Bram Cole" }, description = "Has a ship." } } },
        { characters = { { name = "The Warden", description = "Is back." },
            { name = "Cole", aliases = { "the captain" }, description = "Another." } } },
    })
    local people = kindOf(SeriesXray.join(v.books), "people")
    TestRunner:eq(#people.rows, 3, "three people")
    local ada = rowOf(people, "Ada Reed")
    TestRunner:eq(#ada.parts, 3, "the first book's other name joins the third's main name")
    TestRunner:eq(ada.parts[3].name, "The Warden", "each book under the name it uses")
    TestRunner:eq(ada.item.description, "Is back.", "the row stands for its last book")
    TestRunner:eq(#rowOf(people, "Captain Cole").parts, 2, "a name the second book lists")
    TestRunner:eq(#rowOf(people, "Cole").parts, 1, "a part of a name joins nobody")
end)

TestRunner:test("most books first, then by name, whatever the X-Rays' order", function()
    local v = view({
        { characters = { { name = "Zeno", description = "a" }, { name = "Bela", description = "b" } } },
        { characters = { { name = "Ulf", description = "c" }, { name = "bela", description = "d" },
            { name = "Ansa", description = "e" } } },
    })
    TestRunner:eq(names(kindOf(SeriesXray.join(v.books), "people")), "bela|Ansa|Ulf|Zeno",
        "the one of two books first (as the later book writes it), the others by name")
end)

TestRunner:test("within one kind of thing: a novel's Cast and a study's Key Figures are people, under a plain name", function()
    local v = view({
        { characters = { { name = "Ada Reed", description = "a" } },
            lexicon = { { term = "Reed", definition = "A plant." } } },
        { key_figures = { { name = "Ada Reed", description = "b" } },
            core_concepts = { { name = "Reed", description = "An idea." } } },
    }, false)
    local kinds = SeriesXray.join(v.books)
    local people = kindOf(kinds, "people")
    TestRunner:eq(#people.rows, 1, "one person")
    TestRunner:eq(people.label, "People", "neither book's own word for it")
    TestRunner:eq(#kindOf(kinds, "terms").rows .. #kindOf(kinds, "concepts").rows, "11",
        "a word and an idea of one name are two")
    TestRunner:eq(kindOf(kinds, "terms").label,
        "Lexicon", "a kind only one book has keeps that book's word")
end)

TestRunner:test("a theme meets themes alone", function()
    local v = view({
        { themes = { { name = "Salt", description = "a" } }, lexicon = { { term = "Salt", definition = "b" } } },
        { themes = { { name = "Salt", description = "c" } } },
    })
    local kinds = SeriesXray.join(v.books)
    TestRunner:eq(#kindOf(kinds, "themes").rows[1].parts, 2, "two books' theme")
    TestRunner:eq(#kindOf(kinds, "terms").rows[1].parts, 1, "the word is no part of it")
end)

TestRunner:test("who the reader keeps apart stays apart", function()
    local v = view({
        { characters = { { name = "Ada Reed", description = "The mother." } } },
        { characters = { { name = "Ada Reed", description = "The daughter." } } },
    })
    TestRunner:eq(#kindOf(SeriesXray.join(v.books), "people").rows, 1, "one, as it comes")
    TestRunner:eq(#kindOf(SeriesXray.join(v.books, { { "Ada Reed", "Ada Reed" } }), "people").rows, 2,
        "two, once the pair is on Never")
end)

TestRunner:test("two entries of one book never become one through another book", function()
    local v = view({
        { characters = { { name = "Ada Reed", description = "The mother." },
            { name = "Young Ada", description = "The daughter." } } },
        { characters = { { name = "Ada Reed", aliases = { "Young Ada" }, description = "Who is it?" } } },
    })
    local people = kindOf(SeriesXray.join(v.books), "people")
    TestRunner:eq(#people.rows, 2, "still two people")
    TestRunner:eq(#rowOf(people, "Ada Reed").parts, 2, "the one of the same name has both books")
    TestRunner:eq(#rowOf(people, "Young Ada").parts, 1, "the other has its own")
end)

TestRunner:test("events are each book's own, in the books' order", function()
    local v = view({
        { timeline = { { event = "The gate opens", chapter = "1" }, { event = "A storm", chapter = "2" } } },
        { timeline = { { event = "A storm", chapter = "1" } } },
    })
    local arc = kindOf(SeriesXray.join(v.books), "timeline")
    TestRunner:ok(arc.event, "a list of events")
    TestRunner:eq(names(arc), "The gate opens|A storm|A storm", "nothing joined, nothing sorted")
    TestRunner:eq(arc.rows[3].parts[1].book, 2, "the third is the second book's")
end)

TestRunner:test("the X-Rays are only read", function()
    local data = {
        { characters = { { name = "Ada Reed", aliases = { "the Warden" }, description = "a" } },
            [XrayParser.DORMANT_KEY] = { { name = "Old Name", category = "characters", description = "b" } } },
        { characters = { { name = "The Warden", description = "c" } } },
    }
    local v = view(data)
    local before = json.encode(data)
    local kinds = SeriesXray.join(v.books, { { "The Warden", "Nobody" } })
    TestRunner:eq(json.encode(data), before, "as they were")
    TestRunner:eq(rowOf(kindOf(kinds, "people"), "Old Name"), nil,
        "a carried entry is another book's, and that book speaks for itself")
end)

-- ---------------------------------------------------------------- the words
TestRunner:suite("what a row and a page say")

TestRunner:test("the books of a row, in short", function()
    TestRunner:eq(SeriesXray.numbers({ 1, 2, 3 }), "1\u{2013}3")
    TestRunner:eq(SeriesXray.numbers({ 1, 2 }), "1, 2", "two are named")
    TestRunner:eq(SeriesXray.numbers({ 1, 3, 4, 5, 7 }), "1, 3\u{2013}5, 7")
    local v = view({ {}, {}, {} })
    TestRunner:eq(SeriesXray.booksLabel({ parts = { { book = 2 } } }, v), "Book 2")
    TestRunner:eq(SeriesXray.booksLabel({ parts = { { book = 1 }, { book = 2 }, { book = 3 } } }, v), "Books 1\u{2013}3")
    v.books[2].number = 5
    TestRunner:eq(SeriesXray.booksLabel({ parts = { { book = 2 } } }, v), "Book 5",
        "its place in the group, where a book before it has no X-Ray")
    v.ordered = false
    TestRunner:eq(SeriesXray.booksLabel({ parts = { { book = 2 } } }, v), "Volume 2", "a project: the title")
    TestRunner:eq(SeriesXray.booksLabel({ parts = { { book = 1 }, { book = 2 } } }, v), "2 books")
end)

TestRunner:test("a book's heading says how far its X-Ray goes when that is not the end", function()
    local b = { title = "Low Water", number = 3, entry = { progress_decimal = 0.4 } }
    TestRunner:eq(SeriesXray.bookTitle(b, true), "Book 3 \u{00B7} Low Water (40%)")
    b.entry = { progress_decimal = 0.4, full_document = true }
    TestRunner:eq(SeriesXray.bookTitle(b, true), "Book 3 \u{00B7} Low Water", "a whole-text X-Ray")
    b.entry = { progress_decimal = 0.997 }
    TestRunner:eq(SeriesXray.bookTitle(b, false), "Low Water", "the last page counts as the end; no number in a project")
    TestRunner:eq(SeriesXray.reachOf({}), nil, "an X-Ray that does not say")
end)

TestRunner:test("an entry's page: its names once, then each book's own words", function()
    local v = view({
        { characters = { { name = "Ada Reed", aliases = { "the Warden" }, role = "Keeper", description = "Keeps the gate.",
            connections = { "Bram Cole" } } } },
        { characters = { { name = "Ada Reed", aliases = { "The Warden", "Ada" }, role = "Exile",
            description = "Leaves.",
            background = { { source = "Volume 1", text = "Keeps the gate." } } } } },
    })
    local row = kindOf(SeriesXray.join(v.books), "people").rows[1]
    local blocks = SeriesXray.entryBlocks(row, v)
    local out = {}
    for i, b in ipairs(blocks) do out[i] = b.kind .. "=" .. (b.label and b.label .. " " or "") .. b.text end
    TestRunner:eq(table.concat(out, "; "), "name=Ada Reed; quiet=Also known as: the Warden, Ada; "
        .. "heading=Book 1 \u{00B7} Volume 1; quiet=Keeper; text=Keeps the gate.; "
        .. "heading=Book 2 \u{00B7} Volume 2; quiet=Exile; text=Leaves.",
        "no connections, no other names twice, no line the second book was given about the first")
end)

TestRunner:test("what was written later keeps its place in the book, and no heading stands there but the books'", function()
    local XrayEntry = require("koassistant.xray.xray_entry")
    local X = XrayEntry.open(XrayEntry.begin({ type = "fiction", characters = {
        { name = "Ada Reed", role = "Keeper", description = "Keeps the gate." } } }, 20))
    X.entries[1].lines[1] = { at = 45, text = "She leaves it." }
    local v = view({ XrayEntry.close(X), { characters = { { name = "Ada Reed", description = "Comes back." } } } })
    local heads, said = {}, {}
    for _idx, b in ipairs(SeriesXray.entryBlocks(kindOf(SeriesXray.join(v.books), "people").rows[1], v)) do
        local list = b.kind == "heading" and heads or said
        list[#list + 1] = (b.label and b.label .. " " or "") .. b.text
    end
    TestRunner:eq(table.concat(heads, "; "), "Book 1 \u{00B7} Volume 1; Book 2 \u{00B7} Volume 2")
    TestRunner:eq(table.concat(said, "; "), "Ada Reed; Keeper; Keeps the gate.; 45%: She leaves it.; Comes back.")
end)

TestRunner:test("Current State: a finished book's Conclusion and the current one's state, by book", function()
    local v = view({
        { conclusion = { summary = "It ended well.", resolutions = { "The gate is shut." } } },
        { characters = { { name = "Ada Reed", description = "a" } } },
        { current_state = { summary = "She is at sea.", questions = { "Who steers?" } } },
    })
    local blocks, count = SeriesXray.statusBlocks(v)
    TestRunner:eq(count, 2, "two books say it")
    TestRunner:eq(blocks[1].text .. "/" .. blocks[2].text, "Book 1 \u{00B7} Volume 1/It ended well.")
    local at
    for i, b in ipairs(blocks) do if b.text == "Book 3 \u{00B7} Volume 3" then at = i end end
    TestRunner:eq(at and blocks[at + 1].text, "She is at sea.", "the third book's, under its own heading")
    TestRunner:eq(#(SeriesXray.statusBlocks(view({ {} }))), 0, "nobody says it")
end)

-- ---------------------------------------------------------------- the search
TestRunner:suite("the search")

TestRunner:test("names first, then other names, then texts; the row found by its text names the entry that holds it", function()
    local v = view({
        { characters = { { name = "Bram Cole", description = "Carries the lantern." },
            { name = "Ada Reed", aliases = { "Lantern Ada" }, description = "a" } } },
        { characters = { { name = "Bram Cole", description = "Rests." } },
            lexicon = { { term = "Lantern", definition = "A light." } } },
    })
    local kinds = SeriesXray.join(v.books)
    local hits, holds = SeriesXray.search(kinds, "lantern")
    local out = {}
    for i, hit in ipairs(hits) do out[i] = hit.row.name .. ":" .. hit.match_field end
    TestRunner:eq(table.concat(out, "|"), "Lantern:name|Ada Reed:alias|Bram Cole:description")
    TestRunner:eq(hits[3].item.description, "Carries the lantern.", "the first book's entry, which has the word")
    TestRunner:ok(holds("a lantern"), "the rule for one text comes with it")
    TestRunner:eq(#(SeriesXray.search(kinds, "windmill")), 0, "nothing")
end)

-- ---------------------------------------------------------------- the index
TestRunner:suite("how far a book's X-Ray goes, without opening the book's file")

TestRunner:test("kept in the results index at every save, asked again for an entry from before", function()
    TestRunner:eq(ActionCache.xrayReach(THREE), 0.4)
    TestRunner:eq(ActionCache.xrayReach(ONE), 1, "a whole-text X-Ray")
    TestRunner:eq(ActionCache.xrayReach(TWO), false, "no saved result at all")
    assert(ActionCache.set(TWO, "recap", "So far...", 0.3, { model = "m" }))
    TestRunner:eq(ActionCache.xrayReach(TWO), false, "another result, no X-Ray")

    local index = G_reader_settings._store.koassistant_artifact_index
    index[THREE] = { count = index[THREE].count, modified = index[THREE].modified }
    TestRunner:eq(ActionCache.xrayReach(THREE), nil, "an entry an earlier version wrote: not known")
    local flushed = G_reader_settings.flushed
    ActionCache.refreshIndex(THREE, { no_flush = true })
    TestRunner:eq(ActionCache.xrayReach(THREE), 0.4, "known once the file was read")
    TestRunner:eq(G_reader_settings.flushed, flushed, "and nothing written to disk by it")

    saveXray(THREE, { characters = { { name = "Ada Reed", description = "Leaves the gate." } } }, 0.7)
    TestRunner:eq(ActionCache.xrayReach(THREE), 0.7, "an update moves it")
    ActionCache.clearAll(THREE)
    TestRunner:eq(ActionCache.xrayReach(THREE), false, "gone with it")
end)

-- ---------------------------------------------------------------- cleanup
for _idx, name in ipairs(STANDINS) do package.loaded[name] = prior[name] end
for _idx, name in ipairs(UNLOADED) do package.loaded[name] = nil end
_G.G_reader_settings = prior_settings
os.execute(string.format("rm -r %q", TMP_ROOT))

print("")
print(string.format("Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
