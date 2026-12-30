-- Groups that keep in step with folders, KOReader collections, and series, authors
-- or keywords that the books name (B105, B1200, docs/folder_groups_plan.md
-- section 4): the store's record
-- (koassistant/books/book_groups.lua), the look (group_sync.lua), what the
-- books that join take of the group's settings (group_settings.lua), and the
-- screens: the ticks when a group is made, the question before books go into one,
-- the list of what it keeps in sync with, the Group Hub's row and marks, the
-- Groups list, a folder's long press, the page a series is picked from.
--
-- The folders are invented: the file system, KOReader's collections and the
-- member books' own settings stand in as tables, everything else is the real
-- code, driven through tests/lib/ui_recorder.lua.
--
-- Run: lua tests/unit/test_group_sync.lua  (or lua tests/run_tests.lua --unit)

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
local Recorder = require("ui_recorder")

-- ------------------------------------------------------------------ stand-ins
-- One Lua process runs every test file: everything replaced here goes back.
local saved = {}
local function stub(name, value)
    saved[#saved + 1] = { name = name, value = package.loaded[name] }
    package.loaded[name] = value
end

-- The file system: files by path, the folders their paths name, and the ones
-- made by hand. `spelled` = a second way to write a folder's path.
local files, dirs, walks, spelled = {}, {}, 0, {}
local function mkdir(path)
    while path and path ~= "" do
        dirs[path] = true
        path = path:match("^(.+)/[^/]+$")
    end
end
local function put(...)
    for _idx, path in ipairs({ ... }) do
        files[path] = true
        mkdir(path:match("^(.+)/[^/]+$"))
    end
end
local function realpath(path)
    path = path:gsub("(.)/+$", "%1")
    for other, real in pairs(spelled) do
        if path == other or path:sub(1, #other + 1) == other .. "/" then path = real .. path:sub(#other + 1) end
    end
    return (files[path] or dirs[path]) and path or nil
end
local function modeOf(path)
    local real = realpath(path)
    return real and (files[real] and "file" or "directory") or nil
end
stub("libs/libkoreader-lfs", {
    attributes = function(path, what)
        local mode = modeOf(path)
        if not mode or what == "mode" then return mode end
        return { mode = mode, modification = 1, size = 1 }
    end,
    dir = function(path)
        local real = realpath(path)
        if not real or not dirs[real] then error("cannot open " .. path) end
        walks = walks + 1
        local names, seen = { ".", ".." }, {}
        for _idx, set in ipairs({ files, dirs }) do
            for p in pairs(set) do
                local name = p:sub(1, #real + 1) == real .. "/" and p:sub(#real + 2) or ""
                if name ~= "" and not name:find("/", 1, true) and not seen[name] then
                    seen[name] = true
                    names[#names + 1] = name
                end
            end
        end
        local i = 0
        return function()
            i = i + 1
            return names[i]
        end
    end,
})
local ffiutil = require("ffi/util")
local saved_realpath = ffiutil.realpath
ffiutil.realpath = realpath
-- KOReader opens pictures too (hasProvider says so)
stub("document/documentregistry", {
    hasProvider = function(_self, path) return path:match("%.epub$") ~= nil or path:match("%.jpg$") ~= nil end,
    isImageFile = function(_self, path) return path:match("%.jpg$") ~= nil end,
})
local function collection(...)
    local coll = {}
    for i, path in ipairs({ ... }) do coll[path] = { file = path, order = i } end
    return coll
end
local ReadCollection = { coll = {}, default_collection_name = "favorites" }
stub("readcollection", ReadCollection)
stub("readhistory", { hist = {}, reload = function() end })
stub("docsettings", {
    open = function() return { readSetting = function() end, close = function() end } end,
    getSidecarDir = function() return "/nonexistent-koa-test-sidecars" end,
    isHashLocationEnabled = function() return false end,
})
-- KOReader's Menu as the pages build it: the rows land in item_table
stub("ui/widget/menu", { new = function(cls, o)
    o = o or {}
    o.paths = o.paths or {}
    o.updatePageInfo = function() end
    o.onCloseWidget = function() end
    o.paintTo = function() end
    o.switchItemTable = function(self_m, title, items, _idx, _sub, subtitle)
        self_m.title, self_m.item_table, self_m.subtitle = title, items, subtitle
    end
    return setmetatable(o, { __index = cls })
end })
stub("ui/widget/pathchooser", { new = function(cls, o)
    o._widget = "pathchooser"
    return setmetatable(o, { __index = cls })
end })
-- (the X-Rays the books have: { [path] = its entry }, and checkpoints of one)
local xrays, ladders = {}, {}
stub("koassistant.artifacts.action_cache", {
    heldBackLaterFiles = function() return {} end,
    get = function(path) return xrays[path] end,
    getXrayLadder = function(path) return ladders[path] or {} end,
    isStoryGuide = function() return false end,
    xrayReach = function() return false end,
})
stub("koassistant.books.book_page", { show = function() end, pageName = function() return "Book Hub" end })
stub("datastorage", { getDataDir = function() return "/" end, getSettingsDir = function() return "/settings" end })
-- The member books' own settings: { [path] = { [key] = value or a marker } }
local own, writes = {}, 0
local MARKER = "_follow_group"
local by_folder = {}  -- [key] = what the folders give the books in them (B108)
stub("koassistant.storage.book_store", {
    MARKER_FIELD = MARKER,
    marker = function(id) return { [MARKER] = id } end,
    isMarker = function(v) return type(v) == "table" and v[MARKER] ~= nil end,
    settings = function(path)
        own[path] = own[path] or {}
        return {
            readRaw = function(_st, key) return own[path][key] end,
            folderValue = function(_st, key) return by_folder[key] end,
            saveSettings = function(_st, values)
                writes = writes + 1
                for key, value in pairs(values) do own[path][key] = value end
            end,
            delSetting = function(_st, key) own[path][key] = nil end,
        }
    end,
})
local saved_grs = rawget(_G, "G_reader_settings")
local prefs = {}  -- KOReader's own settings
_G.G_reader_settings = { readSetting = function(_self, key) return prefs[key] end, saveSetting = function() end,
    flush = function() end, isTrue = function() return false end }

-- The modules that take a stand-in at load come up fresh, and leave with it
for _idx, name in ipairs({ "koassistant.storage.doc_settings", "koassistant.books.library_scanner",
    "koassistant.ui.book_picker", "koassistant.books.book_groups", "koassistant.books.group_settings",
    "koassistant.books.group_sync", "koassistant.books.group_page", "koassistant.books.book_groups_ui",
    "koassistant.books.book_details", "koassistant.books.book_details_ui" }) do
    stub(name, nil)
end

-- Later = by hand: what the code put off, run in order
local UIManager = require("ui/uimanager")
local saved_um = {}
for _idx, name in ipairs({ "scheduleIn", "nextTick", "setDirty" }) do saved_um[name] = rawget(UIManager, name) or false end
local later = {}
UIManager.scheduleIn = function(_um, _s, fn) later[#later + 1] = fn end
UIManager.nextTick = function(_um, fn) later[#later + 1] = fn end
local dirty = 0
UIManager.setDirty = function() dirty = dirty + 1 end
local function runLater()
    for _round = 1, 50 do
        if #later == 0 then return end
        local now = later
        later = {}
        for _idx, fn in ipairs(now) do fn() end
    end
    error("something puts itself off for ever")
end

local ui = Recorder.install()
-- A page that closes hears of it, as in KOReader
local recorded_close = UIManager.close
UIManager.close = function(um, w)
    recorded_close(um, w)
    if w and w.item_table and w.onCloseWidget then w:onCloseWidget() end
end
local BookGroups = require("koassistant.books.book_groups")
local GroupSync = require("koassistant.books.group_sync")
local GroupSettings = require("koassistant.books.group_settings")
local GroupsUI = require("koassistant.books.book_groups_ui")
local GroupPage = require("koassistant.books.group_page")
local BookPicker = require("koassistant.ui.book_picker")
local BookDetails = require("koassistant.books.book_details")
local BS = require("koassistant.books.book_settings")
BookGroups.displayProps = function(path) return (path:match("([^/]+)%.epub$") or path), nil end

-- What KOReader reads in each file (says), what it knows without opening it,
-- and the child processes that ask: a plain call each
local says, known, reads = {}, {}, 0
local reader = { bookinfo = { getDocProps = function(_self, path, _props, cheap)
    if cheap then return known[path] and says[path] or {} end
    reads = reads + 1
    return says[path] or {}
end } }
local Waiting = require("koassistant.ui.waiting")
local saved_child = Waiting.child
local children, no_process = 0, false
Waiting.child = function(task)
    if no_process then return nil end
    children = children + 1
    local real = collectgarbage
    local results = table.pack(task())
    _G.collectgarbage = real
    return { ended = function() return true end, results = results, stop = function() end }
end

local saves, notified = 0, {}
local mem
local function fresh()
    mem = {}
    says, known, reads, children, no_process, prefs = {}, {}, 0, 0, false, { home_dir = "/lib" }
    local details = {}
    BookDetails._setStoreForTests({
        readSetting = function(_self, key) return details[key] end,
        saveSetting = function(_self, key, value) details[key] = value end,
        flush = function() end,
    })
    package.loaded["koassistant.books.book_details_ui"] = nil  -- (it remembers where was looked last)
    files, dirs, spelled, own = {}, {}, {}, {}
    xrays, ladders = {}, {}
    walks, writes, saves, dirty = 0, 0, 0, 0
    later, notified = {}, {}
    ReadCollection.coll = {}
    ui.stack, ui.shown, ui.no_added_widgets = {}, {}, nil
    GroupPage.close({ silent = true })
    GroupPage.closeList({ silent = true })
    GroupPage.closeValues({ silent = true })
    BookGroups._setStoreForTests({
        readSetting = function(_self, key) return mem[key] end,
        saveSetting = function(_self, key, value) mem[key] = value end,
        flush = function() saves = saves + 1 end,
    })
    BookGroups.on_change = function(id) notified[#notified + 1] = id end
end
local plugin = { settings = { readSetting = function() return {} end } }
local host = { plugin = plugin }
local OPTS = { plugin = plugin }

local function test(name, fn)
    TestRunner:test(name, function()
        fresh()
        fn()
    end)
end
local function eq(got, want, msg) TestRunner:assertEqual(got, want, msg) end
local function ok(value, msg) TestRunner:assertTrue(value, msg) end

-- A group's books by their names, in order
local function booksOf(id)
    local names = {}
    for _idx, p in ipairs(BookGroups.byId(id).books) do names[#names + 1] = p:match("([^/]+)%.epub$") or p end
    return table.concat(names, " ")
end
local SAGA = { kind = "folder", path = "/lib/saga", subfolders = true }
local SAGA_ALONE = { kind = "folder", path = "/lib/saga" }
-- "/lib/saga" with volumes 1 and 2, and a group that follows it and has them
local function saga(source)
    put("/lib/saga/Vol 1.epub", "/lib/saga/Vol 2.epub")
    local g = BookGroups.create("Saga")
    BookGroups.addSource(g.id, source or SAGA)
    GroupSync.look(g.id, host)
    BookGroups.takeNew(g.id)
    saves, walks, notified = 0, 0, {}
    return g.id
end
-- One of the things a group follows (the first), and what the last look at it found
local function sourceOf(id, n) return BookGroups.sourcesOf(BookGroups.byId(id))[n or 1] end
local function stateOf(id, n) return GroupSync.stateOf(id, sourceOf(id, n)) end
-- The members that are marked as gone from everything it follows
local function goneOf(id) return table.concat(GroupSync.goneFrom(BookGroups.byId(id)), " ") end
local function notices()
    local out = {}
    for _idx, w in ipairs(ui.shown) do
        if w._widget == "ui/widget/notification" then out[#out + 1] = w.text end
    end
    return table.concat(out, " / ")
end

print("Running: test_group_sync")
print("")
print("  [what a look lets in]")

test("a new volume joins at the end, in file name order; the order made by hand stays", function()
    local id = saga()
    eq(booksOf(id), "Vol 1 Vol 2")
    BookGroups.moveBook(id, "/lib/saga/Vol 2.epub", -1)
    put("/lib/saga/Vol 10.epub", "/lib/saga/Vol 3.epub")
    eq(#GroupSync.look(id, host), 2); eq(stateOf(id), "here")
    eq(booksOf(id), "Vol 2 Vol 1 Vol 3 Vol 10", "never spliced into the reader's order")
    eq(BookGroups.newCount(BookGroups.byId(id)), 2)
end)

test("pictures, KOReader's own folders and other files are no books", function()
    local id = saga()
    put("/lib/saga/cover.jpg", "/lib/saga/notes.txt", "/lib/saga/Vol 1.sdr/custom.epub")
    eq(#GroupSync.look(id, host), 0)
    eq(booksOf(id), "Vol 1 Vol 2")
end)

test("nothing new = nothing written and nobody told", function()
    local id = saga()
    GroupSync.look(id, host)
    eq(saves, 0); eq(#notified, 0)
end)

test("one write and one word to the plugin for a whole batch", function()
    local id = saga()
    put("/lib/saga/Vol 3.epub", "/lib/saga/Vol 4.epub", "/lib/saga/Vol 5.epub")
    GroupSync.look(id, host)
    eq(saves, 1); eq(#notified, 1)
end)

test("subfolders only when they were asked for", function()
    local id = saga(SAGA_ALONE)
    put("/lib/saga/extras/Tales.epub")
    eq(#GroupSync.look(id, host), 0)
    BookGroups.changeSource(id, SAGA_ALONE, SAGA)
    eq(#GroupSync.look(id, host), 1)
    eq(booksOf(id), "Vol 1 Vol 2 Tales")
end)

test("subfolders switched off: their books stay, and count as gone until it is switched on again", function()
    put("/lib/saga/extras/Tales.epub", "/other/Mine.epub")
    local id = saga()
    BookGroups.addBook(id, "/other/Mine.epub")
    BookGroups.changeSource(id, SAGA, SAGA_ALONE)
    GroupSync.look(id, host)
    eq(booksOf(id), "Tales Vol 1 Vol 2 Mine")
    eq(goneOf(id), "/lib/saga/extras/Tales.epub")
    BookGroups.changeSource(id, SAGA_ALONE, SAGA)
    eq(goneOf(id), "")
end)

test("a neighbour folder whose name begins the same is another folder", function()
    local id = saga()
    put("/lib/saga 2/Vol 9.epub")
    eq(#GroupSync.look(id, host), 0)
    eq(BookGroups.sourceHolds(sourceOf(id), "/lib/saga 2/Vol 9.epub"), false)
end)

print("")
print("  [the reader's hand comes first]")

test("a book taken out stays out, until it is brought back", function()
    local id = saga()
    BookGroups.removeBook(id, "/lib/saga/Vol 1.epub")
    eq(#GroupSync.look(id, host), 0)
    eq(booksOf(id), "Vol 2")
    eq(BookGroups.letBackIn(id), 1)
    eq(#GroupSync.look(id, host), 1)
    eq(booksOf(id), "Vol 2 Vol 1", "at the end, as every book that joins")
end)

test("adding it by hand takes it back as well", function()
    local id = saga()
    BookGroups.removeBook(id, "/lib/saga/Vol 1.epub")
    BookGroups.addBook(id, "/lib/saga/Vol 1.epub")
    eq(BookGroups.followOf(id).out, nil)
end)

test("a taken-out book whose file was deleted is new when it comes back", function()
    local id = saga()
    BookGroups.removeBook(id, "/lib/saga/Vol 1.epub")
    files["/lib/saga/Vol 1.epub"] = nil
    GroupSync.look(id, host)
    put("/lib/saga/Vol 1.epub")
    eq(#GroupSync.look(id, host), 1)
end)

test("a book from elsewhere is the reader's own: never marked as gone", function()
    local id = saga()
    put("/other/Companion.epub")
    BookGroups.addBook(id, "/other/Companion.epub")
    GroupSync.look(id, host)
    eq(goneOf(id), "")
    -- and what was in the group before it followed anything
    local g = BookGroups.create("Mixed")
    BookGroups.addBook(g.id, "/other/Companion.epub")
    BookGroups.addSource(g.id, SAGA)
    GroupSync.look(g.id, host)
    eq(booksOf(g.id), "Companion Vol 1 Vol 2")
    eq(goneOf(g.id), "")
end)

test("a volume deleted after reading stays, marked; removeBooks takes the marked ones out", function()
    local id = saga()
    files["/lib/saga/Vol 1.epub"] = nil
    eq(#GroupSync.look(id, host), 0)
    eq(booksOf(id), "Vol 1 Vol 2", "a group never shrinks by itself")
    eq(goneOf(id), "/lib/saga/Vol 1.epub")
    eq(BookGroups.removeBooks(id, GroupSync.goneFrom(BookGroups.byId(id))), 1)
    eq(booksOf(id), "Vol 2")
    eq(goneOf(id), "")
end)

print("")
print("  [a place that cannot be read decides nothing]")

test("a card that is out: nothing joins, nothing leaves, nothing is marked", function()
    local id = saga()
    files, dirs = {}, {}
    eq(#GroupSync.look(id, host), 0); eq(stateOf(id), "away"); eq(saves, 0)
    eq(booksOf(id), "Vol 1 Vol 2"); eq(goneOf(id), "")
    eq(GroupSync.awayCount(BookGroups.byId(id)), 1)
end)

test("the card's empty place left behind is no reason either", function()
    local id = saga()
    files, dirs = {}, {}
    mkdir("/lib/saga")
    eq(#GroupSync.look(id, host), 0); eq(stateOf(id), "empty")
    eq(booksOf(id), "Vol 1 Vol 2"); eq(goneOf(id), "")
end)

print("")
print("  [a KOReader collection]")

test("its books in its own order; one it dropped stays, marked; one taken out stays out", function()
    put("/a/One.epub", "/b/Two.epub", "/c/Three.epub")
    ReadCollection.coll["to read"] = collection("/c/Three.epub", "/a/One.epub")
    local g = BookGroups.create("To read")
    BookGroups.addSource(g.id, { kind = "collection", name = "to read" })
    eq(#GroupSync.look(g.id, host), 2)
    eq(booksOf(g.id), "Three One")
    ReadCollection.coll["to read"] = collection("/a/One.epub", "/b/Two.epub")
    eq(#GroupSync.look(g.id, host), 1)
    eq(booksOf(g.id), "Three One Two")
    eq(goneOf(g.id), "/c/Three.epub")
    BookGroups.removeBook(g.id, "/a/One.epub")
    eq(#GroupSync.look(g.id, host), 0)
end)

test("renamed in KOReader: the group follows on; deleted: it keeps its books", function()
    put("/a/One.epub", "/b/Two.epub")
    ReadCollection.coll["to read"] = collection("/a/One.epub")
    local g = BookGroups.create("To read")
    BookGroups.addSource(g.id, { kind = "collection", name = "to read" })
    GroupSync.look(g.id, host)
    ReadCollection.coll = { ["next up"] = collection("/a/One.epub", "/b/Two.epub") }
    eq(BookGroups.collectionRenamed("to read", "next up"), 1)
    eq(#GroupSync.look(g.id, host), 1)
    ReadCollection.coll = {}
    eq(#GroupSync.look(g.id, host), 0); eq(stateOf(g.id), "away"); eq(booksOf(g.id), "One Two")
end)

print("")
print("  [folders that move, and two names for one folder]")

test("renamed in KOReader: the members, the lists and the followed path go along", function()
    local id = saga()
    put("/lib/saga/Vol 3.epub", "/lib/saga/Vol 4.epub")
    GroupSync.look(id, host)
    BookGroups.removeBook(id, "/lib/saga/Vol 4.epub")
    files, dirs = {}, {}
    put("/lib/Epic/Vol 1.epub", "/lib/Epic/Vol 2.epub", "/lib/Epic/Vol 3.epub", "/lib/Epic/Vol 4.epub")
    BookGroups.updateForFolderMove("/lib/saga", "/lib/Epic")
    local follow = BookGroups.followOf(id)
    eq(follow.sources[1].path, "/lib/Epic")
    ok(follow.out["/lib/Epic/Vol 4.epub"], "what was taken out stays out under its new path")
    ok(follow.new["/lib/Epic/Vol 3.epub"])
    eq(#GroupSync.look(id, host), 0, "nothing joins a second time")
    eq(booksOf(id), "Vol 1 Vol 2 Vol 3")
end)

test("... also with no member left in it, and when a folder above it is renamed", function()
    mkdir("/lib/saga")
    local g = BookGroups.create("Empty")
    BookGroups.addSource(g.id, SAGA)
    saves = 0
    BookGroups.updateForFolderMove("/lib", "/library")
    eq(sourceOf(g.id).path, "/library/saga")
    eq(saves, 1, "and that is written")
end)

test("a file renamed inside the folder keeps its place", function()
    local id = saga()
    files["/lib/saga/Vol 1.epub"] = nil
    put("/lib/saga/Volume One.epub")
    BookGroups.updateForMove("/lib/saga/Vol 1.epub", "/lib/saga/Volume One.epub")
    eq(#GroupSync.look(id, host), 0)
    eq(booksOf(id), "Volume One Vol 2")
end)

test("a book moved out of the folder in KOReader: it stays, and counts as gone from the folder", function()
    local id = saga()
    files["/lib/saga/Vol 1.epub"] = nil
    put("/read/Vol 1.epub")
    BookGroups.updateForMove("/lib/saga/Vol 1.epub", "/read/Vol 1.epub")
    GroupSync.look(id, host)
    eq(goneOf(id), "/read/Vol 1.epub")
end)

test("one folder under two names (Android): no book twice", function()
    spelled["/sdcard"] = "/storage/emulated/0"
    put("/storage/emulated/0/Books/Vol 1.epub", "/storage/emulated/0/Books/Vol 2.epub")
    local g = BookGroups.create("Saga")
    BookGroups.addBook(g.id, "/sdcard/Books/Vol 1.epub")
    BookGroups.addSource(g.id, { kind = "folder", path = "/sdcard/Books/", subfolders = true })
    eq(sourceOf(g.id).path, "/storage/emulated/0/Books", "kept as the file system spells it")
    eq(BookGroups.followOf(g.id).own, nil, "the member lies in it under its other name")
    eq(#GroupSync.look(g.id, host), 1)
    eq(booksOf(g.id), "Vol 1 Vol 2")
    eq(#BookGroups.followersOf("/sdcard/Books"), 1)
end)

print("")
print("  [several things at once (B1200)]")

-- "Saga" keeps in sync with /lib/saga and the collection "to read", which holds
-- one book of the folder and one of its own
local COLL = { kind = "collection", name = "to read" }
local function sagaAndList()
    local id = saga()
    put("/a/One.epub")
    ReadCollection.coll["to read"] = collection("/a/One.epub", "/lib/saga/Vol 2.epub")
    BookGroups.addSource(id, COLL)
    GroupSync.look(id, host)
    BookGroups.takeNew(id)
    saves, walks, notified = 0, 0, {}
    return id
end

test("a group of the days when it could follow one thing: a list of one, everything else as it was", function()
    put("/lib/saga/Vol 1.epub")
    mem.book_groups = { version = 1, next_id = 4, groups = {
        { id = "g1", name = "Folder", books = { "/lib/saga/Vol 1.epub", "/other/Mine.epub" }, follow = { kind = "folder",
            path = "/lib/saga", subfolders = true, own = { ["/other/Mine.epub"] = true }, out = { ["/lib/saga/x.epub"] = true }, settings = false } },
        { id = "g2", name = "Author", books = {}, follow = { kind = "data", field = "authors", value = "Ann Lee", name = "to read" } },
        { id = "g3", name = "None", books = {} },
    } }
    local follow = BookGroups.followOf("g1")
    eq(#follow.sources, 1); eq(follow.kind, nil); eq(follow.path, nil); eq(follow.subfolders, nil)
    eq(follow.sources[1].kind, "folder"); eq(follow.sources[1].path, "/lib/saga"); eq(follow.sources[1].subfolders, true)
    ok(follow.own["/other/Mine.epub"]); ok(follow.out["/lib/saga/x.epub"]); eq(follow.settings, false)
    eq(sourceOf("g2").field, "authors"); eq(sourceOf("g2").value, "Ann Lee"); eq(sourceOf("g2").name, "to read")
    eq(BookGroups.followOf("g3"), nil); eq(#BookGroups.sourcesOf(BookGroups.byId("g3")), 0)
    eq(saves, 0, "read, not written")
    put("/lib/saga/Vol 2.epub")
    eq(#GroupSync.look("g1", host), 1)
    eq(mem.book_groups.groups[1].follow.sources[1].path, "/lib/saga", "the next write keeps it so")
end)

test("what is new in any of them joins; a book taken out stays out, whichever holds it", function()
    local id = sagaAndList()
    eq(booksOf(id), "Vol 1 Vol 2 One")
    BookGroups.removeBook(id, "/lib/saga/Vol 2.epub")
    put("/lib/saga/Vol 3.epub", "/a/Two.epub")
    ReadCollection.coll["to read"] = collection("/a/One.epub", "/lib/saga/Vol 2.epub", "/a/Two.epub")
    eq(table.concat(GroupSync.look(id, host), " "), "/lib/saga/Vol 3.epub /a/Two.epub")
    eq(booksOf(id), "Vol 1 One Vol 3 Two")
    -- gone from the folder, and still in the collection: it goes on staying out
    files["/lib/saga/Vol 2.epub"] = nil
    GroupSync.look(id, host)
    ok(BookGroups.followOf(id).out["/lib/saga/Vol 2.epub"])
    -- gone from both: when it comes back it is new
    ReadCollection.coll["to read"] = collection("/a/One.epub", "/a/Two.epub")
    GroupSync.look(id, host)
    eq(BookGroups.followOf(id).out, nil)
end)

test("a book is gone when none of them has it any more, and one that cannot be read says nothing", function()
    local id = sagaAndList()
    ReadCollection.coll["to read"] = collection("/lib/saga/Vol 2.epub")
    GroupSync.look(id, host)
    eq(goneOf(id), "/a/One.epub")
    ReadCollection.coll = {}
    GroupSync.look(id, host)
    eq(goneOf(id), "", "the collection is not there: whether it had that book cannot be told")
    ReadCollection.coll["to read"] = collection("/lib/saga/Vol 2.epub")
    files["/lib/saga/Vol 1.epub"] = nil
    GroupSync.look(id, host)
    eq(goneOf(id), "/lib/saga/Vol 1.epub /a/One.epub")
    -- the folder's card is out: its deleted-looking books are not gone, the collection's own is
    files, dirs = {}, {}
    put("/a/One.epub")
    GroupSync.look(id, host)
    eq(goneOf(id), "/a/One.epub"); eq(GroupSync.awayCount(BookGroups.byId(id)), 1)
end)

test("one of them stopped: its books stay as the reader's own, what the other holds stays the other's", function()
    local id = sagaAndList()
    BookGroups.removeBook(id, "/lib/saga/Vol 1.epub")
    BookGroups.addBook(id, "/lib/saga/Vol 1.epub")
    BookGroups.removeBook(id, "/a/One.epub")
    ok(BookGroups.dropSource(id, COLL))
    eq(booksOf(id), "Vol 2 Vol 1"); eq(BookGroups.followOf(id).own, nil)
    eq(BookGroups.followOf(id).out, nil, "nothing can bring that book any more")
    BookGroups.addBook(id, "/a/One.epub")
    BookGroups.addSource(id, COLL)
    eq(BookGroups.followOf(id).own, nil, "the collection holds it")
    ok(BookGroups.dropSource(id, SAGA))
    eq(BookGroups.followOf(id).own["/lib/saga/Vol 1.epub"], true)
    eq(BookGroups.followOf(id).own["/lib/saga/Vol 2.epub"], nil, "it is in the collection too")
    ok(BookGroups.dropSource(id, COLL))
    eq(BookGroups.followOf(id), nil); eq(BookGroups.dropSource(id, COLL), false)
    eq(booksOf(id), "Vol 2 Vol 1 One")
end)

test("the same one again is one, as asked for last; another place to look replaces the one it was", function()
    local id = saga()
    BookGroups.addSource(id, SAGA_ALONE)
    eq(#BookGroups.followOf(id).sources, 1); eq(sourceOf(id).subfolders, nil)
    ok(BookGroups.hasSource(id, SAGA)); eq(BookGroups.hasSource(id, COLL), nil)
    BookGroups.addSource(id, { kind = "data", field = "series", value = "The Sea", path = "/lib" })
    BookGroups.addSource(id, { kind = "data", field = "series", value = "the  sea", name = "to read" })
    eq(#BookGroups.followOf(id).sources, 3)
    BookGroups.changeSource(id, sourceOf(id, 3), { kind = "data", field = "series", value = "The Sea", path = "/lib" })
    eq(#BookGroups.followOf(id).sources, 2, "looked for there already"); eq(sourceOf(id, 2).path, "/lib")
    eq(BookGroups.addSource(id, { kind = "collection" }), nil, "it names nothing")
    eq(#BookGroups.followersOf("/lib/saga"), 1); eq(#BookGroups.followersOf("/lib"), 0)
end)

test("which books came from them, only where the group has some of each kind", function()
    local id = saga()
    eq(BookGroups.fromSources(BookGroups.byId(id)), nil, "all of them")
    put("/other/Mine.epub", "/lib/saga/Vol 3.epub")
    BookGroups.addBook(id, "/other/Mine.epub")
    local came = BookGroups.fromSources(BookGroups.byId(id))
    eq(came["/lib/saga/Vol 1.epub"], true); eq(came["/other/Mine.epub"], nil)
    -- added by hand, and there in the folder: it is the folder's
    BookGroups.addBook(id, "/lib/saga/Vol 3.epub")
    eq(BookGroups.fromSources(BookGroups.byId(id))["/lib/saga/Vol 3.epub"], true)
    -- the reader's own, put into the folder's collection later: from then on it is the source's
    ReadCollection.coll["to read"] = collection("/other/Mine.epub")
    BookGroups.addSource(id, COLL)
    eq(BookGroups.fromSources(BookGroups.byId(id)), nil)
    local g = BookGroups.create("By hand")
    BookGroups.addBook(g.id, "/other/Mine.epub")
    eq(BookGroups.fromSources(g), nil)
end)

test("their names: one, two, and how many more", function()
    local id = saga()
    eq(GroupsUI.syncRowLabel(id), "In sync with: saga…")
    BookGroups.addSource(id, { kind = "data", field = "authors", value = "Ann Lee", path = "/lib" })
    eq(GroupsUI.syncRowLabel(id), "In sync with: saga, Ann Lee…")
    for _idx, word in ipairs({ "sea", "islands", "salt" }) do
        BookGroups.addSource(id, { kind = "data", field = "keywords", value = word, path = "/lib" })
    end
    eq(GroupsUI.syncRowLabel(id), "In sync with: saga, Ann Lee + 3 more…")
    local labels = {}
    for i, source in ipairs(BookGroups.followOf(id).sources) do labels[i] = GroupSync.listLabel(source) end
    eq(table.concat(labels, " | ", 1, 3), "Folder: saga | Author: Ann Lee | Keyword: sea")
end)

print("")
print("  [a book is opened, or one of its doors]")

test("the third of three new volumes is opened: all three join, in order", function()
    local id = saga()
    put("/lib/saga/Vol 3.epub", "/lib/saga/Vol 4.epub", "/lib/saga/Vol 5.epub")
    GroupSync.bookSeen("/lib/saga/Vol 5.epub", host)
    eq(booksOf(id), "Vol 1 Vol 2 Vol 3 Vol 4 Vol 5")
    eq(notices(), '3 new books joined the group "Saga".')
end)

test("one book: the notice names it; a member, a taken-out one and a stranger read no folder", function()
    local id = saga()
    put("/lib/saga/Vol 3.epub", "/other/Else.epub")
    GroupSync.bookSeen("/lib/saga/Vol 3.epub", host)
    eq(notices(), 'This book joined the group "Saga".')
    BookGroups.removeBook(id, "/lib/saga/Vol 1.epub")
    walks = 0
    for _idx, p in ipairs({ "/lib/saga/Vol 1.epub", "/lib/saga/Vol 2.epub", "/other/Else.epub" }) do
        GroupSync.bookSeen(p, host)
    end
    eq(walks, 0)
end)

test("a fault in it never stops the book from opening", function()
    saga()
    put("/lib/saga/Vol 3.epub")
    local real = BookPicker.listFolderBooks
    BookPicker.listFolderBooks = function() error("broken") end
    GroupSync.bookSeen("/lib/saga/Vol 3.epub", host)
    BookPicker.listFolderBooks = real
    eq(notices(), "")
end)

print("")
print("  [what the books that join take of the group's settings]")

test("every value the book has none of its own for; its own Never and another group's stay", function()
    local id = saga()
    BookGroups.setSetting(id, BS.KEY_TEXT_EXTRACTION, true)
    BookGroups.setSetting(id, BS.KEY_DOMAIN, "history")
    put("/lib/saga/Vol 3.epub", "/lib/saga/Vol 4.epub")
    own["/lib/saga/Vol 3.epub"] = { [BS.KEY_TEXT_EXTRACTION] = false }
    own["/lib/saga/Vol 4.epub"] = { [BS.KEY_DOMAIN] = { [MARKER] = "another" } }
    writes = 0
    GroupSync.look(id, host)
    eq(own["/lib/saga/Vol 3.epub"][BS.KEY_TEXT_EXTRACTION], false, "a Never of its own is a Never")
    eq(own["/lib/saga/Vol 3.epub"][BS.KEY_DOMAIN][MARKER], id)
    eq(own["/lib/saga/Vol 4.epub"][BS.KEY_TEXT_EXTRACTION][MARKER], id)
    eq(own["/lib/saga/Vol 4.epub"][BS.KEY_DOMAIN][MARKER], "another")
    eq(writes, 2, "a book's file is written once")
    eq(next(own["/lib/saga/Vol 1.epub"] or {}), nil, "the books that were there are left alone")
end)

test("what a new book's folder gives it stays: a Never above all, which the group's Allow would lift", function()
    local id = saga()
    BookGroups.setSetting(id, BS.KEY_TEXT_EXTRACTION, true)
    BookGroups.setSetting(id, BS.KEY_DOMAIN, "history")
    put("/lib/saga/Vol 3.epub")
    by_folder[BS.KEY_TEXT_EXTRACTION] = false
    GroupSync.look(id, host)
    by_folder[BS.KEY_TEXT_EXTRACTION] = nil
    eq(own["/lib/saga/Vol 3.epub"][BS.KEY_TEXT_EXTRACTION], nil, "no marker: the folder's Never goes on counting")
    eq(own["/lib/saga/Vol 3.epub"][BS.KEY_DOMAIN][MARKER], id, "what the folder does not set comes from the group")
end)

test("Automatic X-Ray: On comes along where the book asks first, never where it would go on silently", function()
    local id = saga()
    BookGroups.setSetting(id, BS.KEY_XRAY_AUTO, "on")
    local function given(path) return ((own[path] or {})[BS.KEY_XRAY_AUTO] or {})[MARKER] end
    put("/lib/saga/Vol 3.epub", "/lib/saga/Vol 4.epub", "/lib/saga/Vol 5.epub", "/lib/saga/Vol 6.epub")
    xrays["/lib/saga/Vol 4.epub"] = { result = "{}", progress_decimal = 0.4 }
    ladders["/lib/saga/Vol 5.epub"] = { { result = "{}", progress_decimal = 0.2 } }
    -- an introduction alone reads nothing of the book: that book still asks
    ladders["/lib/saga/Vol 6.epub"] = { { result = "{}", progress_decimal = 0, intro = true } }
    GroupSync.look(id, host)
    eq(given("/lib/saga/Vol 3.epub"), id, "no X-Ray yet")
    eq(given("/lib/saga/Vol 4.epub"), nil, "it has an X-Ray")
    eq(given("/lib/saga/Vol 5.epub"), nil, "it has a checkpoint of one")
    eq(given("/lib/saga/Vol 6.epub"), id, "it has an introduction alone")
    ok(GroupSettings.joinNote(id):find("asks in each new book", 1, true), GroupSettings.joinNote(id))
    -- off is safe to hand on
    BookGroups.setSetting(id, BS.KEY_XRAY_AUTO, "off")
    put("/lib/saga/Vol 7.epub")
    xrays["/lib/saga/Vol 7.epub"] = { result = "{}", progress_decimal = 0.4 }
    GroupSync.look(id, host)
    eq(given("/lib/saga/Vol 7.epub"), id)
end)

test("switched off for the group: they take none", function()
    local id = saga()
    BookGroups.setSetting(id, BS.KEY_DOMAIN, "history")
    BookGroups.setFollowSettings(id, false)
    put("/lib/saga/Vol 3.epub")
    GroupSync.look(id, host)
    eq((own["/lib/saga/Vol 3.epub"] or {})[BS.KEY_DOMAIN], nil)
    eq(GroupSettings.joinNote(id), "")
end)

test("with the folder away its books are not counted as not following", function()
    local id = saga()
    BookGroups.setSetting(id, BS.KEY_DOMAIN, "history")
    eq(#GroupSettings.outOfSync(id), 2, "both are there and neither follows")
    files["/lib/saga/Vol 1.epub"] = nil
    eq(#GroupSettings.outOfSync(id), 1, "what a missing book follows cannot be read")
end)

print("")
print("  [a group made from a folder or a collection]")

local SYNC_FOLDER = "Keep in sync with this folder: new books join by themselves"
local SYNC_COLL = "Keep in sync with this collection: new books join by themselves"

-- The chooser is up: pick this folder in it
local function pickFolder(path)
    local chooser = ui:top()
    eq(chooser and chooser._widget, "pathchooser")
    UIManager:close(chooser)
    chooser.onConfirm(path)
    if chooser.close_callback then chooser.close_callback() end
end

test("both ticks as they come: the subfolders' books too, and the group follows", function()
    put("/lib/saga/Vol 1.epub", "/lib/saga/Vol 2.epub", "/lib/saga/extras/Tales.epub")
    GroupsUI.newGroupFromFolderFlow(OPTS)
    pickFolder("/lib/saga")
    local dialog = ui:top()
    eq(dialog.description, "3 book(s) from the folder will be added, in filename order.")
    eq(ui:ticks()["Subfolders too"], true); eq(ui:ticks()[SYNC_FOLDER], true)
    eq(dialog.input, "saga")
    ui:tap("Save")
    ui:tap("Series")
    local g = BookGroups.all()[1]
    eq(booksOf(g.id), "Tales Vol 1 Vol 2")
    eq(g.follow.sources[1].path, "/lib/saga"); eq(g.follow.sources[1].subfolders, true)
    eq(g.follow.own, nil); eq(g.follow.new, nil, "the first books are not new")
end)

test("Subfolders too changes the count above it, and the window is drawn again with it", function()
    put("/lib/saga/Vol 1.epub", "/lib/saga/Vol 2.epub", "/lib/saga/extras/Tales.epub")
    GroupsUI.newGroupFromFolder("/lib/saga", OPTS)
    local dialog, drawn = ui:top(), 0
    dialog.reinit = function() drawn = drawn + 1 end
    ui:toggle("Subfolders too")
    eq(dialog.description, "2 book(s) from the folder will be added, in filename order."); eq(drawn, 1)
    ui:toggle(SYNC_FOLDER)
    eq(drawn, 1, "that one says nothing about the count")
    ui:toggle("Subfolders too")
    eq(dialog.description, "3 book(s) from the folder will be added, in filename order."); eq(drawn, 2)
end)

test("without the subfolders: only the folder's own, now and later", function()
    put("/lib/saga/Vol 1.epub", "/lib/saga/extras/Tales.epub")
    GroupsUI.newGroupFromFolder("/lib/saga", OPTS)
    ui:toggle("Subfolders too")
    ui:tap("Save"); ui:tap("Series")
    local g = BookGroups.all()[1]
    eq(booksOf(g.id), "Vol 1"); eq(g.follow.sources[1].subfolders, nil)
    put("/lib/saga/Vol 2.epub", "/lib/saga/extras/More.epub")
    eq(#GroupSync.look(g.id, host), 1)
end)

test("no subfolders with books: one tick, and later ones count", function()
    put("/lib/saga/Vol 1.epub")
    GroupsUI.newGroupFromFolder("/lib/saga", OPTS)
    eq(ui:ticks()["Subfolders too"], nil)
    ok(ui:top().description:find("1 book(s) from the folder will be added", 1, true), ui:top().description)
    ui:tap("Save"); ui:tap("Series")
    eq(BookGroups.all()[1].follow.sources[1].subfolders, true)
end)

test("the sync tick taken out: a list of today's books, as before", function()
    put("/lib/saga/Vol 1.epub")
    GroupsUI.newGroupFromFolder("/lib/saga", OPTS)
    ui:toggle(SYNC_FOLDER)
    ui:tap("Save"); ui:tap("Series")
    eq(BookGroups.all()[1].follow, nil); eq(booksOf(BookGroups.all()[1].id), "Vol 1")
end)

test("a KOReader whose dialogs take no tick box: every book, and nothing followed unasked", function()
    ui.no_added_widgets = true
    put("/lib/saga/Vol 1.epub", "/lib/saga/extras/Tales.epub")
    GroupsUI.newGroupFromFolder("/lib/saga", OPTS)
    ui:tap("Save"); ui:tap("Series")
    eq(booksOf(BookGroups.all()[1].id), "Tales Vol 1"); eq(BookGroups.all()[1].follow, nil)
end)

test("from a collection: its order, and the group follows it", function()
    put("/a/One.epub", "/b/Two.epub")
    ReadCollection.coll["to read"] = collection("/b/Two.epub", "/a/One.epub")
    GroupsUI.newGroupFromCollectionFlow(OPTS)
    ui:tap("to read (2)")
    eq(ui:ticks()[SYNC_COLL], true)
    ui:tap("Save"); ui:tap("Plain")
    local g = BookGroups.all()[1]
    eq(booksOf(g.id), "Two One"); eq(g.follow.sources[1].kind, "collection"); eq(g.follow.sources[1].name, "to read")
end)

test("a folder added to an empty group: ticked; to one with books: not", function()
    put("/lib/saga/Vol 1.epub", "/lib/saga/Vol 2.epub", "/other/Mine.epub")
    local g = BookGroups.create("Saga")
    GroupsUI.addFolderFlow(g.id, OPTS)
    pickFolder("/lib/saga")
    eq(ui:ticks()[SYNC_FOLDER], true)
    ui:tap("Add all (2)")
    eq(sourceOf(g.id).path, "/lib/saga")
    -- one more: the group has books now, so the tick waits for the reader
    GroupsUI.addFolderFlow(g.id, OPTS)
    pickFolder("/other")
    eq(ui:ticks()[SYNC_FOLDER], false)
    ui:toggle(SYNC_FOLDER)
    ui:tap("Add all (1)")
    eq(#BookGroups.followOf(g.id).sources, 2); eq(sourceOf(g.id, 2).path, "/other")
    local g2 = BookGroups.create("Mine")
    BookGroups.addBook(g2.id, "/other/Mine.epub")
    GroupsUI.addFolderFlow(g2.id, OPTS)
    pickFolder("/lib/saga")
    eq(ui:ticks()[SYNC_FOLDER], false)
    ui:tap("Add all (2)")
    eq(BookGroups.followOf(g2.id), nil)
end)

test("Choose which… with the tick: the ones left out stay out, later ones join", function()
    put("/lib/saga/Vol 1.epub", "/lib/saga/Vol 2.epub", "/lib/saga/Vol 3.epub")
    local g = BookGroups.create("Saga")
    GroupsUI.addFolderFlow(g.id, OPTS)
    pickFolder("/lib/saga")
    local real_show, picked = BookPicker.show, nil
    BookPicker.show = function(_self, o) picked = o end
    ui:tap("Choose which…")
    BookPicker.show = real_show
    picked.on_confirm({ ["/lib/saga/Vol 1.epub"] = true, ["/lib/saga/Vol 3.epub"] = true })
    eq(booksOf(g.id), "Vol 1 Vol 3")
    put("/lib/saga/Vol 4.epub")
    GroupSync.look(g.id, host)
    eq(booksOf(g.id), "Vol 1 Vol 3 Vol 4")
end)

print("")
print("  [what a group keeps in sync with: the list, one of them, the question]")

local HEAD = "Saga\nNew books of these join the group by themselves. A book you take out stays out."
local function buttons() return table.concat(ui:texts(), " | ") end
-- (the windows lie over the group's hub)
local function openHub(id) GroupsUI.showGroup(id, { plugin = plugin, front = true }) end

test("a group that follows nothing: pick a folder, see what joins, all of them with one tap", function()
    put("/lib/saga/Vol 1.epub", "/lib/saga/Vol 2.epub", "/lib/saga/extras/Tales.epub", "/other/Mine.epub")
    local g = BookGroups.create("Saga")
    BookGroups.addBook(g.id, "/lib/saga/Vol 1.epub")
    BookGroups.addBook(g.id, "/other/Mine.epub")
    eq(GroupsUI.syncRowLabel(g.id), "Keep in sync…")
    GroupsUI.showSyncDialog(g.id, OPTS)
    ui:tap("Choose a folder…")
    pickFolder("/lib/saga")
    eq(ui:top().title, 'Add 2 book(s) from "saga" to this group, in filename order?\n1 more of its books are in the group already.')
    eq(ui:ticks()["Subfolders too"], true); eq(ui:ticks()[SYNC_FOLDER], true, "that is what the reader came for")
    ui:tap("Add all (2)")
    eq(booksOf(g.id), "Vol 1 Mine Tales Vol 2")
    eq(GroupsUI.syncRowLabel(g.id), "In sync with: saga…"); eq(sourceOf(g.id).subfolders, true)
    eq(BookGroups.followOf(g.id).own["/other/Mine.epub"], true); eq(BookGroups.followOf(g.id).own["/lib/saga/Vol 1.epub"], nil)
    eq(BookGroups.newCount(BookGroups.byId(g.id)), 0, "the reader put them in")
    ok(notices():find("Added 2 book(s).", 1, true), notices())
    eq(GroupPage._ctx.group_id, g.id, "and the hub is up")
end)

test("all of its books are in the group already: only whether to keep in sync is asked", function()
    put("/lib/saga/Vol 1.epub")
    local g = BookGroups.create("Saga")
    BookGroups.addBook(g.id, "/lib/saga/Vol 1.epub")
    GroupsUI.addFolderFlow(g.id, OPTS)
    pickFolder("/lib/saga")
    eq(ui:top().title, 'Keep this group in sync with the folder "saga"?\nAll its books are in this group already.')
    eq(next(ui:ticks()), nil); eq(buttons(), "Keep in sync | Cancel")
    ui:tap("Keep in sync")
    eq(sourceOf(g.id).path, "/lib/saga"); eq(BookGroups.followOf(g.id).own, nil)
    -- and once more: nothing to do
    GroupsUI.addFolderFlow(g.id, OPTS)
    pickFolder("/lib/saga")
    eq(ui:top().title, 'In sync with the folder "saga"\nAll its books are in this group already.')
    eq(buttons(), "Close")
end)

test("a folder without books is followed only when that is what the reader came for", function()
    local g = BookGroups.create("Saga")
    openHub(g.id)
    mkdir("/lib/new")
    GroupsUI.addFolderFlow(g.id, OPTS)
    pickFolder("/lib/new")
    eq(ui:top().text, "No books found in:\n/lib/new"); eq(BookGroups.followOf(g.id), nil)
    UIManager:close(ui:top())
    GroupsUI.showSyncDialog(g.id, OPTS)
    ui:tap("Choose a folder…")
    pickFolder("/lib/new")
    eq(ui:top().title, 'Keep this group in sync with the folder "new"?\nThere are no books in it yet. They join as they come.')
    ui:tap("Keep in sync")
    put("/lib/new/First.epub")
    eq(#GroupSync.look(g.id, host), 1)
end)

test("Cancel in the chooser and in the question comes back to the popup, with nothing changed", function()
    put("/lib/saga/Vol 1.epub")
    local g = BookGroups.create("Saga")
    GroupsUI.showSyncDialog(g.id, OPTS)
    ui:tap("Choose a folder…")
    local chooser = ui:top()
    UIManager:close(chooser)
    chooser.close_callback()
    ok(ui:has("Choose a folder…"))
    ui:tap("Choose a folder…")
    pickFolder("/lib/saga")
    ui:tap("Cancel")
    ok(ui:has("Choose a folder…"))
    eq(BookGroups.followOf(g.id), nil); eq(#BookGroups.byId(g.id).books, 0)
end)

test("the count in the question goes by Subfolders too, and both ticks are kept with it", function()
    put("/lib/saga/Vol 1.epub", "/lib/saga/Vol 2.epub", "/lib/saga/extras/Tales.epub", "/other/Mine.epub")
    local g = BookGroups.create("Saga")
    BookGroups.addBook(g.id, "/other/Mine.epub")
    GroupsUI.addFolderFlow(g.id, OPTS)
    pickFolder("/lib/saga")
    ok(ui:has("Add all (3)")); eq(ui:ticks()[SYNC_FOLDER], false)
    ui:toggle(SYNC_FOLDER)
    ui:toggle("Subfolders too")
    eq(ui:top().title, 'Add 2 book(s) from "saga" to this group, in filename order?')
    ok(ui:has("Add all (2)")); eq(ui:ticks()["Subfolders too"], false); eq(ui:ticks()[SYNC_FOLDER], true)
    ui:tap("Add all (2)")
    eq(booksOf(g.id), "Mine Vol 1 Vol 2"); eq(sourceOf(g.id).subfolders, nil)
    eq(BookGroups.followOf(g.id).out, nil, "the subfolders' books were not left out: they do not count")
end)

test("several: one row each, its own window behind it; stopping one leaves the others", function()
    local id = saga()
    put("/a/One.epub")
    ReadCollection.coll["to read"] = collection("/a/One.epub")
    openHub(id)
    GroupsUI.showSyncDialog(id, OPTS)
    eq(ui:top().title, HEAD); eq(buttons(), "Folder: saga… | Add a source… | Done")
    ui:tap("Add a source…")
    ui:tap("Choose a collection…")
    ui:tap("to read (1)")
    eq(ui:top().title, 'Add 1 book(s) from the collection "to read" to this group, in the collection\'s order?')
    eq(ui:ticks()[SYNC_COLL], true)
    ui:tap("Add all (1)")
    eq(buttons(), "Folder: saga… | Collection: to read… | Add a source… | Done", "back in the list")
    eq(booksOf(id), "Vol 1 Vol 2 One")
    ui:tap("Collection: to read…")
    eq(ui:top().title, 'In sync with the collection "to read"\nNew books in it join at the end of the list. '
        .. "A book you take out of the group stays out.")
    eq(buttons(), "Stop keeping in sync | Done")
    ui:tap("Done")
    ui:tap("Collection: to read…")
    ui:tap("Stop keeping in sync")
    eq(buttons(), "Folder: saga… | Add a source… | Done")
    eq(booksOf(id), "Vol 1 Vol 2 One"); eq(BookGroups.followOf(id).own["/a/One.epub"], true)
    -- the way back out of the choice, too
    ui:tap("Add a source…"); ui:tap("Cancel")
    eq(buttons(), "Folder: saga… | Add a source… | Done")
    ui:tap("Folder: saga…")
    ui:tap("Stop keeping in sync")
    eq(BookGroups.followOf(id), nil); eq(booksOf(id), "Vol 1 Vol 2 One")
    for _idx, w in ipairs(ui.stack) do ok(w._widget ~= "ui/widget/buttondialog", "nothing is left to list: the hub") end
end)

test("some of a collection and not in sync, beside a folder that is", function()
    local id = saga()
    put("/b/One.epub", "/b/Two.epub", "/b/Three.epub")
    ReadCollection.coll["to read"] = collection("/b/One.epub", "/b/Two.epub", "/lib/saga/Vol 1.epub")
    GroupsUI.addCollectionFlow(id, OPTS)
    ui:tap("to read (3)")
    ok(ui:top().title:find("1 more of its books are in the group already.", 1, true), ui:top().title)
    eq(ui:ticks()[SYNC_COLL], false, "the group has books: not ticked by itself")
    local real_show, picked = BookPicker.show, nil
    BookPicker.show = function(_self, o) picked = o end
    ui:tap("Choose which…")
    BookPicker.show = real_show
    eq(table.concat(picked.books.paths, " "), "/b/One.epub /b/Two.epub", "only what is not in the group yet")
    eq(picked.books.label, "to read"); ok(picked.select_all); ok(picked.fixed_source)
    picked.on_confirm({ ["/b/Two.epub"] = true })
    eq(booksOf(id), "Vol 1 Vol 2 Two"); eq(#BookGroups.followOf(id).sources, 1)
    eq(BookGroups.followOf(id).own["/b/Two.epub"], true); eq(BookGroups.followOf(id).out, nil)
    ReadCollection.coll["to read"] = collection("/b/One.epub", "/b/Two.epub", "/b/Three.epub")
    eq(#GroupSync.look(id, host), 0)
end)

test("what counts for all of them: the group's settings, what is gone, what was taken out", function()
    local id = saga()
    BookGroups.setSetting(id, BS.KEY_DOMAIN, "history")
    put("/lib/saga/extras/Tales.epub")
    BookGroups.removeBook(id, "/lib/saga/Vol 2.epub")
    openHub(id)
    GroupsUI.showSyncDialog(id, OPTS)
    eq(ui:top().title, HEAD)
    ui:tap("New books take the group's settings: On")
    eq(BookGroups.followOf(id).settings, false); eq(ui:top().title, HEAD)
    ui:tap("New books take the group's settings: Off")
    eq(BookGroups.followOf(id).settings, nil)
    ui:tap("Bring back the 1 book(s) you took out")
    eq(booksOf(id), "Vol 1 Tales Vol 2")
    ui:tap("Folder: saga…")
    ui:tap("Subfolders too: On")
    eq(sourceOf(id).subfolders, nil); ok(ui:has("Subfolders too: Off"), buttons())
    ui:tap("Done")
    ui:tap("Take out the 1 book(s) that are gone…")
    ok(ui:top().text:find('that are no longer in "saga" out of this group?', 1, true), ui:top().text)
    ui:tap("Cancel")
    BookGroups.addSource(id, { kind = "folder", path = "/more" })
    ui:tap("Take out the 1 book(s) that are gone…")
    UIManager:close(ui:top())
    GroupsUI.showSyncDialog(id, OPTS)
    ui:tap("Take out the 1 book(s) that are gone…")
    ok(ui:top().text:find("that are in none of these any more out of this group?", 1, true), ui:top().text)
    ui:tap("Take out")
    eq(booksOf(id), "Vol 1 Vol 2")
    eq(buttons(), "Folder: saga… | Folder: more (not there now)… | Add a source… | New books take the group's settings: On | Done")
end)

test("a folder renamed on a computer, picked again: the books keep their places, none twice", function()
    local id = saga()
    put("/lib/saga/Vol 3.epub")
    GroupSync.look(id, host)
    BookGroups.moveBook(id, "/lib/saga/Vol 3.epub", -1)
    files, dirs = {}, {}
    put("/lib/Epic/Vol 1.epub", "/lib/Epic/Vol 2.epub", "/lib/Epic/Vol 3.epub", "/lib/Epic/Vol 4.epub")
    -- the whole of it (indexes, pictures, links) is storage_registry's
    local followed
    local had = package.loaded["koassistant.storage.storage_registry"]
    package.loaded["koassistant.storage.storage_registry"] = { followFolderMove = function(old, new)
        followed = old .. " > " .. new
        return BookGroups.updateForFolderMove(old, new), false
    end }
    GroupsUI.showSyncDialog(id, OPTS)
    ui:tap("Folder: saga (not there now)…")
    ok(ui:top().title:find('The folder "saga" is not there now', 1, true), ui:top().title)
    eq(buttons(), "Another folder… | Stop keeping in sync | Done")
    ui:tap("Another folder…")
    pickFolder("/lib/Epic")
    ok(ui:top().title:find("3 of the 3 books from \"saga\" are in this folder under the same names", 1, true),
        ui:top().title)
    ui:tap("Yes, the books keep their places")
    package.loaded["koassistant.storage.storage_registry"] = had
    eq(followed, "/lib/saga > /lib/Epic")
    eq(booksOf(id), "Vol 1 Vol 3 Vol 2 Vol 4")
    eq(sourceOf(id).path, "/lib/Epic"); eq(#BookGroups.followOf(id).sources, 1)
    eq(buttons(), "Folder: Epic… | Add a source… | Done")
end)

test("another folder in place of one that is gone: said what joins, and the group keeps what was set for it", function()
    local id = saga()
    BookGroups.setFollowSettings(id, false)
    openHub(id)
    files, dirs = {}, {}
    put("/lib/Unrelated/Else.epub", "/lib/Unrelated/More.epub")
    GroupsUI.showSyncDialog(id, OPTS)
    ui:tap("Folder: saga (not there now)…")
    ui:tap("Another folder…")
    pickFolder("/lib/Unrelated")
    eq(ui:top().title, 'Add 2 book(s) from "Unrelated" to this group, in filename order?')
    ui:tap("Cancel")
    ok(ui:has("Another folder…"), buttons()); eq(sourceOf(id).path, "/lib/saga")
    ui:tap("Another folder…")
    pickFolder("/lib/Unrelated")
    ui:tap("Add all (2)")
    eq(#BookGroups.followOf(id).sources, 1); eq(sourceOf(id).path, "/lib/Unrelated")
    eq(BookGroups.followOf(id).settings, false); eq(booksOf(id), "Vol 1 Vol 2 Else More")
    ok(ui:has("Folder: Unrelated…"), buttons())
end)

print("")
print("  [the Group Hub, the Groups list and a folder's long press]")

local function rowOf(menu, head)
    local texts = {}
    for _idx, it in ipairs(menu and menu.item_table or {}) do
        if it.text:find(head, 1, true) then return it end
        texts[#texts + 1] = it.text
    end
    error("no row " .. head .. " in: " .. table.concat(texts, " | "), 2)
end
-- the page that is open, repainted as KOReader would after setDirty
local function painted(menu)
    menu.paintTo(menu)
    return menu
end

test("the hub is up first, then looks: new books are marked until it is opened again", function()
    local id = saga()
    put("/lib/saga/Vol 3.epub")
    GroupsUI.showGroup(id, { plugin = plugin, front = true })
    local menu = GroupPage._menu
    eq(walks, 0, "nothing is read before the page is on the screen")
    ok(rowOf(menu, 'In sync with the folder "saga"'))
    eq(rowOf(menu, "Vol 2").mandatory, nil)
    runLater()
    painted(menu)
    eq(rowOf(menu, "3. Vol 3").mandatory, "new")
    eq(notices(), '1 new book joined the group "Saga".')
    GroupsUI.showGroup(id, { plugin = plugin, front = true })
    eq(rowOf(GroupPage._menu, "3. Vol 3").mandatory, nil, "seen")
end)

test("a book that is elsewhere now says so; a deleted one is missing; a card that is out marks nothing", function()
    local id = saga()
    put("/read/Vol 1.epub")
    BookGroups.updateForMove("/lib/saga/Vol 1.epub", "/read/Vol 1.epub")
    files["/lib/saga/Vol 1.epub"] = nil
    GroupSync.look(id, host)
    GroupsUI.showGroup(id, { plugin = plugin, front = true })
    eq(rowOf(GroupPage._menu, "Vol 1").mandatory, "not in the folder")
    eq(rowOf(GroupPage._menu, "Vol 2").mandatory, nil)
    files["/lib/saga/Vol 2.epub"] = nil
    put("/lib/saga/Vol 3.epub")
    GroupsUI.showGroup(id, { plugin = plugin, front = true })
    ok(rowOf(GroupPage._menu, "2. Vol 2 (missing)"))
    files, dirs = {}, {}
    put("/read/Vol 1.epub")
    GroupsUI.showGroup(id, { plugin = plugin, front = true })
    eq(rowOf(GroupPage._menu, "In sync with").mandatory, "not there now")
    eq(rowOf(GroupPage._menu, "Vol 1").mandatory, "not in the folder", "it lies elsewhere, whatever the folder holds")
    eq(rowOf(GroupPage._menu, "2. Vol 2 (missing)").mandatory, nil)
    eq(goneOf(id), "/read/Vol 1.epub")
end)

test("where some books came from it and some were added by hand, the first carry its sign", function()
    local SIGN = require("koassistant.core.constants").SIGNS.follows
    local id = saga()
    GroupsUI.showGroup(id, { plugin = plugin, front = true })
    eq(rowOf(GroupPage._menu, "Vol 1").mandatory, nil, "one kind alone: nothing to tell apart")
    for _idx, it in ipairs(GroupPage._menu.item_table) do ok(not it.text:find("added by hand", 1, true), it.text) end
    put("/other/Mine.epub", "/lib/saga/Vol 3.epub")
    BookGroups.addBook(id, "/other/Mine.epub")
    GroupsUI.showGroup(id, { plugin = plugin, front = true })
    ok(rowOf(GroupPage._menu, SIGN .. " In sync. Books without it were added by hand.").dim)
    eq(rowOf(GroupPage._menu, "Vol 1").mandatory, SIGN); eq(rowOf(GroupPage._menu, "Mine").mandatory, nil)
    files["/lib/saga/Vol 2.epub"] = nil
    put("/read/Vol 2.epub")
    BookGroups.updateForMove("/lib/saga/Vol 2.epub", "/read/Vol 2.epub")
    runLater()
    painted(GroupPage._menu)
    eq(rowOf(GroupPage._menu, "Vol 3").mandatory, "new  " .. SIGN)
    eq(rowOf(GroupPage._menu, "Vol 2").mandatory, "not in the folder", "it is in sync with nothing any more")
end)

test("several: the row names them, and says how many are not there; a book is marked for all of them", function()
    local id = sagaAndList()
    ReadCollection.coll["to read"] = collection("/lib/saga/Vol 2.epub")
    GroupsUI.showGroup(id, { plugin = plugin, front = true })
    ok(rowOf(GroupPage._menu, "In sync with: saga, to read…"))
    eq(rowOf(GroupPage._menu, "One").mandatory, "no longer in sync")
    files["/lib/saga/Vol 1.epub"], files["/lib/saga/Vol 2.epub"], dirs["/lib/saga"] = nil, nil, nil
    GroupsUI.showGroup(id, { plugin = plugin, front = true })
    eq(rowOf(GroupPage._menu, "In sync with").mandatory, "1 not there now")
end)

test("a group that follows nothing reads no folder and has no row, only the ☰ entry", function()
    put("/lib/saga/Vol 1.epub")
    local g = BookGroups.create("Saga")
    BookGroups.addBook(g.id, "/lib/saga/Vol 1.epub")
    GroupsUI.showGroup(g.id, { plugin = plugin, front = true })
    runLater()
    eq(walks, 0)
    for _idx, it in ipairs(GroupPage._menu.item_table) do ok(not it.text:find("sync", 1, true), it.text) end
end)

test("the Groups list looks at every followed group and says how many are new", function()
    local id = saga()
    local g = BookGroups.create("By hand")
    BookGroups.addBook(g.id, "/lib/saga/Vol 1.epub")
    put("/lib/saga/Vol 3.epub", "/lib/saga/Vol 4.epub")
    GroupPage.showList({ plugin = plugin })
    local menu = GroupPage._list_menu
    eq(rowOf(menu, "Saga").mandatory, "Series · 2 books")
    eq(walks, 0)
    runLater()
    painted(menu)
    eq(rowOf(menu, "Saga").mandatory, "Series · 4 books · 2 new")
    eq(rowOf(menu, "By hand").mandatory, "Series · 1 book")
    eq(booksOf(id), "Vol 1 Vol 2 Vol 3 Vol 4")
end)

test("a list that was closed meanwhile looks no further", function()
    saga()
    GroupPage.showList({ plugin = plugin })
    GroupPage.closeList({ silent = true })
    runLater()
    eq(walks, 0)
end)

test("a folder's long press: a new group from it, then that group's hub; a choice of several", function()
    put("/lib/saga/Vol 1.epub")
    eq(GroupsUI.folderRowLabel("/lib/saga"), "New group from folder…")
    GroupsUI.openFolder("/lib/saga", { plugin = plugin })
    ui:tap("Save"); ui:tap("Series")
    eq(GroupPage._menu.title, "saga")
    eq(GroupsUI.folderRowLabel("/lib/saga"), "Group Hub")
    eq(GroupsUI.folderRowLabel("/lib"), "New group from folder…", "only the very folder it follows")
    GroupPage.close({ silent = true })
    GroupsUI.openFolder("/lib/saga", { plugin = plugin })
    eq(GroupPage._menu.title, "saga")
    local g2 = BookGroups.create("Another")
    BookGroups.addSource(g2.id, COLL)
    BookGroups.addSource(g2.id, SAGA_ALONE)
    GroupsUI.openFolder("/lib/saga", { plugin = plugin })
    eq(ui:top().title, "Which group?")
end)

test("a folder without books says so and leads nowhere else", function()
    mkdir("/lib/empty")
    GroupsUI.openFolder("/lib/empty", { plugin = plugin })
    eq(#BookGroups.all(), 0)
    ok(ui:top()._widget == "ui/widget/infomessage", ui:top()._widget)
end)

print("")
print("  [a series, an author or a keyword that the books name]")

-- A list that hangs from a button: tap the line with these words
local hanging
plugin.showQuickSettingsPopup = function(_self, _title, items, _close, _on_close, anchor)
    anchor()
    hanging = items
end
local function pickPlace(text)
    local texts = {}
    for _idx, item in ipairs(hanging) do
        if item.text == text then return item.callback() end
        texts[#texts + 1] = item.text
    end
    error("no line " .. text .. " in: " .. table.concat(texts, " | "), 2)
end
-- One step of what was put off, and what that puts off by itself
local function runSome(steps)
    for _step = 1, steps do table.remove(later, 1)() end
end
local function book(path, props)
    put(path)
    says[path] = props
end
-- "/lib": two volumes of one series, one of another, and a book of the same author
local function library()
    book("/lib/a/Salt.epub", { series = "The Long Sea", series_index = 2, authors = "Ann Lee\nBen Moss", keywords = "sea\nislands" })
    book("/lib/b/Foam.epub", { series = "The Long Sea", series_index = 1, authors = "Ann Lee", keywords = "Sea" })
    book("/lib/Alone.epub", { series = "Other", series_index = 1, authors = "Cai Orr" })
    book("/lib/Plain.epub", { authors = "Ann Lee" })
end
local DATA = { plugin = plugin, ui = reader }
-- A group that goes by that series, with its two volumes
local function longSea()
    library()
    local g = BookGroups.create("The Long Sea")
    BookGroups.addSource(g.id, { kind = "data", field = "series", value = "The Long Sea", path = "/lib" })
    GroupSync.lookAt(g.id, DATA, {}, function() end)
    runLater()
    BookGroups.takeNew(g.id)
    saves, notified, ui.shown = 0, {}, {}
    return g.id
end
-- The page of values with this one tapped
local function pickValue(field, value)
    ui:tap(field)
    runLater()
    rowOf(GroupPage._values_menu, value).callback()
end

test("a series picked from the list: its volumes by their numbers, a Series unasked, in sync", function()
    library()
    GroupsUI.newGroupFromDetailsFlow(DATA)
    ok(ui:top().title:find("New group from series, author or keyword", 1, true), ui:top().title)
    ok(ui:has("Look in: Home folder ▾"), table.concat(ui:texts(), " | "))
    ui:tap("Series…")
    ok(ui:top().text:find("Reading the metadata of your books", 1, true), tostring(ui:top().text))
    runLater()
    local page = GroupPage._values_menu
    eq(ui:top(), page, "the message is gone")
    eq(page.title, "Series (2)"); eq(page.subtitle, "Home folder")
    eq(page.item_table[1].text, "The Long Sea"); eq(page.item_table[1].mandatory, "2 books")
    eq(page.item_table[2].text, "In one book each"); eq(page.item_table[3].text, "Other")
    eq(page.item_table[3].mandatory, nil)
    page.item_table[1].callback()
    eq(ui:top().input, "The Long Sea")
    eq(ui:top().description, "2 book(s) of this series will be added, in the order of their numbers.")
    eq(ui:ticks()["Keep in sync with this series: new volumes join by themselves"], true)
    ui:tap("Save")
    local g = BookGroups.all()[1]
    eq(booksOf(g.id), "Foam Salt"); eq(BookGroups.kindOf(g), BookGroups.KIND_SERIES)
    local source = g.follow.sources[1]
    eq(source.kind, "data"); eq(source.field, "series"); eq(source.value, "The Long Sea")
    eq(source.path, "/lib"); eq(g.follow.own, nil)
    eq(notices(), "Added 2 book(s), in the order of their numbers.")
    eq(GroupPage._values_menu, nil); eq(#ui.stack, 2, "the hub and the notice")
    eq(GroupPage._menu.title, "The Long Sea")
    ok(rowOf(GroupPage._menu, 'In sync with the series "The Long Sea"'))
end)

test("an author: the kind is asked, and a tap outside is Plain; the tick taken out = today's books", function()
    library()
    GroupsUI.newGroupFromDetailsFlow(DATA)
    pickValue("Authors…", "Ann Lee")
    eq(ui:top().description, "3 book(s) by this author will be added.")
    ui:toggle("Keep in sync with this author: new books join by themselves")
    ui:tap("Save")
    ok(ui:has("Project"), "asked")
    ui:tapOutside()
    local g = BookGroups.all()[1]
    eq(BookGroups.kindOf(g), BookGroups.KIND_PLAIN); eq(g.follow, nil)
    eq(booksOf(g.id), "Foam Salt Plain", "a series' books together, by their numbers")
end)

test("a keyword written in two ways is one; it goes on being looked for", function()
    library()
    GroupsUI.newGroupFromDetailsFlow(DATA)
    ui:tap("Keywords…")
    runLater()
    eq(GroupPage._values_menu.title, "Keywords (2)")
    -- (as many books write it so: with the capital, in whatever order they are read)
    rowOf(GroupPage._values_menu, "Sea").callback()
    eq(ui:top().description, "2 book(s) with this keyword will be added.")
    ui:tap("Save"); ui:tap("Project")
    local g = BookGroups.all()[1]
    eq(booksOf(g.id), "Foam Salt")
    book("/lib/New.epub", { keywords = "Tides\nSEA" })
    GroupSync.lookAt(g.id, DATA, {}, function() end)
    runLater()
    eq(booksOf(g.id), "Foam Salt New")
end)

test("what is read once is not read again: the second list comes without a wait", function()
    library()
    GroupsUI.newGroupFromDetailsFlow(DATA)
    ui:tap("Series…"); runLater()
    eq(reads, 4)
    UIManager:close(GroupPage._values_menu)
    ui.shown = {}
    ui:tap("Authors…")
    eq(ui:top(), GroupPage._values_menu); eq(GroupPage._values_menu.title, "Authors (3)")
    eq(#ui.shown, 1, "no message for something that is there at once"); eq(reads, 4)
end)

test("every way back leads one step back, and a value that has a group leads to it", function()
    local id = longSea()
    GroupsUI.newGroupFromDetailsFlow(DATA)
    pickValue("Authors…", "Ann Lee")
    ui:tap("Cancel")
    eq(ui:top(), GroupPage._values_menu, "from the name to the list")
    UIManager:close(GroupPage._values_menu)
    ok(ui:has("Series…"), "from the list to the window")
    ui:tap("Series…"); runLater()
    eq(rowOf(GroupPage._values_menu, "The Long Sea").mandatory, "2 books · has a group")
    rowOf(GroupPage._values_menu, "The Long Sea").callback()
    eq(GroupPage._ctx.group_id, id); eq(#BookGroups.all(), 1); eq(GroupPage._values_menu, nil)
    GroupPage.close({ silent = true })
    GroupsUI.newGroupFromDetailsFlow(DATA)
    ui:tap("Cancel")
    eq(ui:top(), GroupPage._list_menu, "from the window to the Groups list")
end)

test("nothing to pick from: said, and the window stays", function()
    put("/lib/One.epub")
    GroupsUI.newGroupFromDetailsFlow(DATA)
    ui:tap("Keywords…"); runLater()
    eq(ui:top().text, 'No book in "Home folder" has keywords.')
    UIManager:close(ui:top())
    ui:tap("Cancel")
    files, dirs = {}, {}
    mkdir("/lib")
    GroupsUI.newGroupFromDetailsFlow(DATA)
    ui:tap("Keywords…"); runLater()
    eq(ui:top().text, 'No books found in "Home folder".')
    UIManager:close(ui:top())
    no_process = true
    ui:tap("Series…")
    ok(ui:top().text:find("could not be started", 1, true), ui:top().text)
end)

test("a tap on the message stops: what was read is there to pick, and the rest on a tap", function()
    for i = 1, 250 do
        book(string.format("/lib/%03d.epub", i), { series = "Long", series_index = i })
    end
    GroupsUI.newGroupFromDetailsFlow(DATA)
    ui:tap("Series…")
    runSome(2)  -- the list of files, and the first two hundred
    local message = ui:top()
    UIManager:close(message)
    message.dismiss_callback()
    runLater()
    local page = GroupPage._values_menu
    eq(page.item_table[1].text, "50 book(s) are not read yet. Tap to go on.")
    eq(rowOf(page, "Long").mandatory, "200 books")
    page.item_table[1].callback()
    runLater()
    painted(page)
    eq(page.item_table[1].text, "Long"); eq(page.item_table[1].mandatory, "250 books")
end)

test("another place to look in: a folder, a collection, remembered for the next time", function()
    library()
    put("/other/Else.epub")
    ReadCollection.coll["to read"] = collection("/lib/a/Salt.epub", "/lib/Alone.epub")
    GroupsUI.newGroupFromDetailsFlow(DATA)
    ui:tap("Look in: Home folder ▾")
    pickPlace("A collection…")
    ui:tap("to read (2)")
    ok(ui:has("Look in: Collection: to read ▾"), table.concat(ui:texts(), " | "))
    eq(#ui.stack, 1, "one window, not two")
    pickValue("Series…", "The Long Sea")
    ui:tap("Save")
    local g = BookGroups.all()[1]
    eq(booksOf(g.id), "Salt"); eq(g.follow.sources[1].name, "to read"); eq(g.follow.sources[1].path, nil)
    GroupPage.close({ silent = true })
    ui.stack = {}
    GroupsUI.newGroupFromDetailsFlow(DATA)
    ui:tap("Look in: Collection: to read ▾")
    pickPlace("Another folder…")
    pickFolder("/lib/a")
    ok(ui:has("Look in: a ▾"))
end)

test("the open book's own series: one row, its books found, the book itself wherever it lies", function()
    library()
    book("/cards/Tide.epub", { series = "The Long Sea", series_index = 1.5 })
    known["/cards/Tide.epub"] = true
    local row = GroupsUI.seriesRowFor("/cards/Tide.epub", DATA)
    eq(row.text, 'New group from series "The Long Sea"…')
    row.callback()
    ok(ui:top().title:find('New group from series "The Long Sea"', 1, true), ui:top().title)
    ok(ui:has("Look in: cards ▾"), "its own folder, which the home folder does not hold")
    ui:tap("Look in: cards ▾")
    pickPlace("Home folder")
    ui:tap("Find its books")
    runLater()
    eq(ui:top().description, "3 book(s) of this series will be added, in the order of their numbers.")
    ui:tap("Save")
    local g = BookGroups.all()[1]
    eq(booksOf(g.id), "Foam Tide Salt")
    eq(g.follow.own["/cards/Tide.epub"], true, "never marked as gone from a place it never lay in")
    -- a group goes by it now: no second suggestion, whatever the group is called
    BookGroups.rename(g.id, "Renamed")
    eq(GroupsUI.seriesRowFor("/cards/Tide.epub", DATA), nil)
    -- (among other things too)
    BookGroups.addSource(g.id, COLL)
    eq(GroupsUI.seriesRowFor("/cards/Tide.epub", DATA), nil)
    BookGroups.dropSource(g.id, sourceOf(g.id))
    ok(GroupsUI.seriesRowFor("/cards/Tide.epub", DATA))
    BookGroups.rename(g.id, "the long  sea")
    eq(GroupsUI.seriesRowFor("/cards/Tide.epub", DATA), nil)
    eq(GroupsUI.seriesRowFor("/lib/Plain.epub", DATA), nil, "a book that names none")
end)

test("a new volume goes to the place its number gives it; what was taken out stays out", function()
    local id = longSea()
    BookGroups.moveBook(id, "/lib/a/Salt.epub", -1)
    BookGroups.removeBook(id, "/lib/b/Foam.epub")
    book("/lib/Spray.epub", { series = "the long sea", series_index = 1 })
    book("/lib/Brine.epub", { series = "The Long Sea", series_index = 3 })
    local joined
    GroupSync.lookAt(id, DATA, {}, function(list) joined = list end)
    eq(joined, nil, "not at once"); runLater()
    eq(#joined, 2); eq(booksOf(id), "Spray Salt Brine")
    eq(BookGroups.newCount(BookGroups.byId(id)), 2)
    eq(#GroupSync.look(id, DATA), 0, "the look that ends at once leaves such a group alone")
end)

test("a book that no longer names it says so in the hub; an unread one and one of the reader's own do not", function()
    local id = longSea()
    put("/lib/Mine.epub", "/lib/c/Unread.epub")
    says["/lib/Mine.epub"] = { series = "Other" }
    GroupSync.lookAt(id, DATA, {}, function() end); runLater()
    BookGroups.addBook(id, "/lib/Mine.epub")
    says["/lib/a/Salt.epub"] = { series = "Something else" }
    BookDetails.forget("/lib/a/Salt.epub")
    GroupsUI.showGroup(id, { plugin = plugin, ui = reader, front = true })
    local SIGN = require("koassistant.core.constants").SIGNS.follows
    eq(rowOf(GroupPage._menu, "Salt").mandatory, SIGN, "it changed and was not read yet")
    runLater()
    painted(GroupPage._menu)
    eq(rowOf(GroupPage._menu, "Salt").mandatory, "not in the series")
    eq(rowOf(GroupPage._menu, "Mine").mandatory, nil)
    eq(rowOf(GroupPage._menu, "Foam").mandatory, SIGN)
    files, dirs = {}, {}
    GroupsUI.showGroup(id, { plugin = plugin, ui = reader, front = true })
    runLater()
    eq(rowOf(GroupPage._menu, "In sync with").mandatory, "not there now")
end)

test("a hub that was closed meanwhile looks no further, and nothing joins behind the reader's back", function()
    local id = longSea()
    book("/lib/Brine.epub", { series = "The Long Sea", series_index = 3 })
    GroupsUI.showGroup(id, { plugin = plugin, ui = reader, front = true })
    runSome(1)
    GroupPage.close({ silent = true })
    runLater()
    eq(booksOf(id), "Foam Salt")
end)

test("a book that is opened joins alone, at its place, with no folder read; another series' does not", function()
    local id = longSea()
    book("/lib/Tide.epub", { series = "The Long Sea", series_index = 1.5 })
    book("/lib/Else.epub", { series = "Other", series_index = 2 })
    book("/cards/Far.epub", { series = "The Long Sea", series_index = 3 })
    for path in pairs(files) do known[path] = true end
    walks = 0
    for _idx, path in ipairs({ "/lib/Tide.epub", "/lib/Else.epub", "/cards/Far.epub" }) do
        GroupSync.bookSeen(path, DATA)
    end
    eq(booksOf(id), "Foam Tide Salt"); eq(walks, 0)
    eq(notices(), 'This book joined the group "The Long Sea".')
end)

test("a series' own window: where it looks, and another place without losing what came from the first", function()
    local id = longSea()
    BookGroups.removeBook(id, "/lib/b/Foam.epub")
    GroupsUI.showSyncDialog(id, DATA)
    ui:tap("Series: The Long Sea…")
    ok(ui:top().title:find('In sync with the series "The Long Sea"\nNew volumes join at the place their number gives them', 1, true),
        ui:top().title)
    eq(#later, 0, "both open without a look")
    ui:tap("Look in: Home folder ▾")
    pickPlace("Another folder…")
    put("/cards/x.epub")
    book("/cards/Brine.epub", { series = "The Long Sea", series_index = 3 })
    pickFolder("/cards")
    runLater()
    ok(ui:has("Look in: cards ▾"), table.concat(ui:texts(), " | "))
    eq(booksOf(id), "Salt Brine"); eq(BookGroups.followOf(id).out["/lib/b/Foam.epub"], true)
    ui:tap("Done")
    ui:tap("Take out the 1 book(s) that are gone…")
    ok(ui:top().text:find('whose metadata no longer names "The Long Sea"', 1, true), ui:top().text)
    ui:tap("Take out")
    eq(booksOf(id), "Brine")
    ui:tap("Series: The Long Sea…")
    ui:tap("Stop keeping in sync")
    eq(BookGroups.followOf(id), nil)
end)

test("the window of a place that is away says which, and reads nothing", function()
    local id = longSea()
    files, dirs = {}, {}
    GroupsUI.showSyncDialog(id, DATA)
    ui:tap("Series: The Long Sea (not there now)…")
    ok(ui:top().title:find('Its books are looked for in "lib", which is not there now', 1, true), ui:top().title)
    eq(#later, 0)
    ok(ui:has("Look in: lib ▾"), table.concat(ui:texts(), " | "))
end)

test("a library renamed on a computer: the books keep their places, none twice", function()
    local id = longSea()
    BookGroups.moveBook(id, "/lib/a/Salt.epub", -1)
    files, dirs = {}, {}
    book("/books/a/Salt.epub", { series = "The Long Sea", series_index = 2 })
    book("/books/b/Foam.epub", { series = "The Long Sea", series_index = 1 })
    local had = package.loaded["koassistant.storage.storage_registry"]
    package.loaded["koassistant.storage.storage_registry"] = { followFolderMove = function(old, new)
        BookDetails.updateForFolderMove(old, new)
        return BookGroups.updateForFolderMove(old, new), false
    end }
    GroupsUI.showSyncDialog(id, DATA)
    ui:tap("Series: The Long Sea (not there now)…")
    ui:tap("Look in: lib ▾")
    pickPlace("Another folder…")
    pickFolder("/books")
    ok(ui:top().title:find('2 of the 2 books from "lib" are in this folder under the same names', 1, true), ui:top().title)
    ui:tap("Yes, the books keep their places")
    runLater()
    package.loaded["koassistant.storage.storage_registry"] = had
    eq(booksOf(id), "Salt Foam"); eq(sourceOf(id).path, "/books")
    ok(ui:has("Look in: books ▾"), table.concat(ui:texts(), " | "))
end)

test("a group that is there already: what joins is said first, each volume at its place", function()
    library()
    local g = BookGroups.create("")
    BookGroups.addBook(g.id, "/lib/a/Salt.epub")
    BookGroups.addBook(g.id, "/lib/Plain.epub")
    GroupsUI.showSyncDialog(g.id, DATA)
    ui:tap("Choose a series, author or keyword…")
    pickValue("Series…", "The Long Sea")
    eq(ui:top().title, 'Add 1 book(s) of the series "The Long Sea" to this group, in the order of their numbers?\n'
        .. "1 more of its books are in the group already.")
    eq(ui:ticks()["Keep in sync with this series: new volumes join by themselves"], true)
    ui:tap("Cancel")
    eq(ui:top(), GroupPage._values_menu); eq(BookGroups.followOf(g.id), nil)
    rowOf(GroupPage._values_menu, "The Long Sea").callback()
    ui:tap("Add all (1)")
    eq(booksOf(g.id), "Foam Salt Plain"); eq(BookGroups.byId(g.id).name, "The Long Sea")
    eq(GroupPage._values_menu, nil)
    local own_books = BookGroups.followOf(g.id).own
    eq(own_books["/lib/Plain.epub"], true); eq(own_books["/lib/a/Salt.epub"], nil)
    -- the window's Cancel comes back to the choice, and that one's to the list
    GroupsUI.showSyncDialog(g.id, DATA)
    ui:tap("Add a source…")
    ui:tap("Choose a series, author or keyword…")
    ui:tap("Cancel")
    ok(ui:has("Choose a series, author or keyword…"), table.concat(ui:texts(), " | "))
    ui:tap("Cancel")
    ok(ui:has("Series: The Long Sea…"), table.concat(ui:texts(), " | "))
end)

test("a keyword's books beside a folder: some of them, in sync, and the rest stays out", function()
    library()
    local id = saga()
    GroupsUI.addDetailsFlow(id, DATA)
    eq(ui:top().title, "Add from series, author or keyword\n"
        .. "Pick one from the metadata of your books. The books that name it join this group.")
    pickValue("Keywords…", "Sea")
    eq(ui:top().title, 'Add 2 book(s) with the keyword "Sea" to this group?')
    ui:toggle("Keep in sync with this keyword: new books join by themselves")
    local real_show, picked = BookPicker.show, nil
    BookPicker.show = function(_self, o) picked = o end
    ui:tap("Choose which…")
    BookPicker.show = real_show
    picked.on_confirm({ ["/lib/b/Foam.epub"] = true })
    eq(booksOf(id), "Vol 1 Vol 2 Foam"); eq(#BookGroups.followOf(id).sources, 2)
    eq(BookGroups.followOf(id).out["/lib/a/Salt.epub"], true)
    eq(GroupPage._values_menu, nil); eq(GroupsUI.syncRowLabel(id), "In sync with: saga, Sea…")
    book("/lib/New.epub", { keywords = "Sea" })
    GroupSync.lookAt(id, DATA, {}, function() end)
    runLater()
    eq(booksOf(id), "Vol 1 Vol 2 Foam New")
    -- the same words again are followed already; an author is asked for by name
    GroupsUI.addDetailsFlow(id, DATA)
    pickValue("Keywords…", "Sea")
    eq(ui:top().title, 'In sync with the keyword "Sea"\nAdd 1 book(s) with the keyword "Sea" to this group?\n'
        .. "2 more of its books are in the group already.")
    eq(next(ui:ticks()), nil)
    ui:tap("Cancel")
    UIManager:close(GroupPage._values_menu)
    pickValue("Authors…", "Ann Lee")
    ok(ui:top().title:find('Add 2 book(s) by "Ann Lee" to this group?', 1, true), ui:top().title)
end)

test("a series and a folder: whichever brings a volume, it goes to the place its number gives it", function()
    local id = longSea()
    BookGroups.addSource(id, { kind = "folder", path = "/cards" })
    book("/cards/Tide.epub", { series = "The Long Sea", series_index = 1.5 })
    book("/cards/Else.epub", { series = "Other", series_index = 1 })
    for path in pairs(files) do known[path] = true end
    eq(#GroupSync.look(id, DATA), 2)
    eq(booksOf(id), "Foam Tide Salt Else")
    -- and one that is opened: both sources are asked, no book joins twice
    book("/lib/Brine.epub", { series = "The Long Sea", series_index = 1.7 })
    book("/cards/Last.epub", { series = "The Long Sea", series_index = 9 })
    known["/lib/Brine.epub"], known["/cards/Last.epub"] = true, true
    GroupSync.bookSeen("/lib/Brine.epub", DATA)
    eq(booksOf(id), "Foam Tide Brine Salt Else", "its folder is not read for a book that lies elsewhere")
    GroupSync.bookSeen("/cards/Last.epub", DATA)
    eq(booksOf(id), "Foam Tide Brine Salt Last Else")
end)

test("the Groups list: folders first, and one place that several groups look in is listed once", function()
    local id = longSea()
    local g2, g3 = BookGroups.create("By Ann"), BookGroups.create("From folder")
    BookGroups.addSource(g2.id, { kind = "data", field = "authors", value = "Ann Lee", path = "/lib" })
    BookGroups.addSource(g3.id, { kind = "folder", path = "/lib/a" })
    book("/lib/Brine.epub", { series = "The Long Sea", series_index = 3, authors = "Ann Lee" })
    children, notified = 0, {}
    GroupPage.showList({ plugin = plugin, ui = reader })
    runLater()
    painted(GroupPage._list_menu)
    eq(rowOf(GroupPage._list_menu, "The Long Sea").mandatory, "Series · 3 books · 1 new")
    eq(rowOf(GroupPage._list_menu, "By Ann").mandatory, "Series · 4 books · 4 new")
    eq(rowOf(GroupPage._list_menu, "From folder").mandatory, "Series · 1 book · 1 new")
    eq(notified[1], g3.id); eq(notified[2], id)
    eq(children, 2, "one list of files, one turn of reading")
end)

test("a folder added while the place a series is looked for in is away: not taken for a move of it", function()
    local id = longSea()
    files, dirs = {}, {}
    put("/books/a/Salt.epub", "/books/b/Foam.epub")
    GroupsUI.showSyncDialog(id, DATA)
    ui:tap("Add a source…")
    ui:tap("Choose a folder…")
    pickFolder("/books")
    ok(ui:top().title:find('Add 2 book(s) from "books" to this group', 1, true), ui:top().title)
end)

-- ------------------------------------------------------------------ cleanup
fresh()
Waiting.child = saved_child
BookGroups._setStoreForTests(nil)
BookGroups.on_change = nil
ui:restore()
for name, fn in pairs(saved_um) do UIManager[name] = fn or nil end
ffiutil.realpath = saved_realpath
_G.G_reader_settings = saved_grs
for i = #saved, 1, -1 do package.loaded[saved[i].name] = saved[i].value end

return TestRunner:summary()
