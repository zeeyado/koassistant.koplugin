-- Groups that keep in step with a folder, a KOReader collection, or a series, an
-- author or a keyword that the books name (B105, docs/folder_groups_plan.md
-- section 4): the store's record
-- (koassistant/books/book_groups.lua), the look (group_sync.lua), what the
-- books that join take of the group's settings (group_settings.lua), and the
-- screens: the ticks when a group is made, the popup, the Group Hub's row and
-- marks, the Groups list, a folder's long press, the page a series is picked from.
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
-- "/lib/saga" with volumes 1 and 2, and a group that follows it and has them
local function saga(subfolders)
    put("/lib/saga/Vol 1.epub", "/lib/saga/Vol 2.epub")
    local g = BookGroups.create("Saga")
    BookGroups.setFollow(g.id, { kind = "folder", path = "/lib/saga", subfolders = subfolders ~= false })
    GroupSync.look(g.id, host)
    BookGroups.takeNew(g.id)
    saves, walks, notified = 0, 0, {}
    return g.id
end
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
    local joined, state = GroupSync.look(id, host)
    eq(#joined, 2); eq(state, "here")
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
    local id = saga(false)
    put("/lib/saga/extras/Tales.epub")
    eq(#GroupSync.look(id, host), 0)
    BookGroups.setFollow(id, { kind = "folder", path = "/lib/saga", subfolders = true })
    eq(#GroupSync.look(id, host), 1)
    eq(booksOf(id), "Vol 1 Vol 2 Tales")
end)

test("subfolders switched off: their books stay, and count as gone until it is switched on again", function()
    put("/lib/saga/extras/Tales.epub", "/other/Mine.epub")
    local id = saga()
    BookGroups.addBook(id, "/other/Mine.epub")
    BookGroups.setFollow(id, { kind = "folder", path = "/lib/saga" })
    GroupSync.look(id, host)
    eq(booksOf(id), "Tales Vol 1 Vol 2 Mine")
    eq(table.concat(BookGroups.goneFromSource(BookGroups.byId(id)), " "), "/lib/saga/extras/Tales.epub")
    BookGroups.setFollow(id, { kind = "folder", path = "/lib/saga", subfolders = true })
    eq(#BookGroups.goneFromSource(BookGroups.byId(id)), 0)
end)

test("a neighbour folder whose name begins the same is another folder", function()
    local id = saga()
    put("/lib/saga 2/Vol 9.epub")
    eq(#GroupSync.look(id, host), 0)
    eq(BookGroups.sourceHolds(BookGroups.followOf(id), "/lib/saga 2/Vol 9.epub"), false)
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
    eq(#BookGroups.goneFromSource(BookGroups.byId(id)), 0)
    -- and what was in the group before it followed anything
    local g = BookGroups.create("Mixed")
    BookGroups.addBook(g.id, "/other/Companion.epub")
    BookGroups.setFollow(g.id, { kind = "folder", path = "/lib/saga", subfolders = true })
    GroupSync.look(g.id, host)
    eq(booksOf(g.id), "Companion Vol 1 Vol 2")
    eq(#BookGroups.goneFromSource(BookGroups.byId(g.id)), 0)
end)

test("a volume deleted after reading stays, marked; removeBooks takes the marked ones out", function()
    local id = saga()
    files["/lib/saga/Vol 1.epub"] = nil
    eq(#GroupSync.look(id, host), 0)
    eq(booksOf(id), "Vol 1 Vol 2", "a group never shrinks by itself")
    local gone = BookGroups.goneFromSource(BookGroups.byId(id))
    eq(table.concat(gone, " "), "/lib/saga/Vol 1.epub")
    eq(BookGroups.removeBooks(id, gone), 1)
    eq(booksOf(id), "Vol 2")
    eq(#BookGroups.goneFromSource(BookGroups.byId(id)), 0)
end)

print("")
print("  [a place that cannot be read decides nothing]")

test("a card that is out: nothing joins, nothing leaves, nothing is marked", function()
    local id = saga()
    files, dirs = {}, {}
    local joined, state = GroupSync.look(id, host)
    eq(#joined, 0); eq(state, "away"); eq(saves, 0)
    eq(booksOf(id), "Vol 1 Vol 2")
    ok(GroupSync.isAway(BookGroups.followOf(id)))
end)

test("the card's empty place left behind is no reason either", function()
    local id = saga()
    files, dirs = {}, {}
    mkdir("/lib/saga")
    local joined, state = GroupSync.look(id, host)
    eq(#joined, 0); eq(state, "empty"); eq(booksOf(id), "Vol 1 Vol 2")
end)

print("")
print("  [a KOReader collection]")

test("its books in its own order; one it dropped stays, marked; one taken out stays out", function()
    put("/a/One.epub", "/b/Two.epub", "/c/Three.epub")
    ReadCollection.coll["to read"] = collection("/c/Three.epub", "/a/One.epub")
    local g = BookGroups.create("To read")
    BookGroups.setFollow(g.id, { kind = "collection", name = "to read" })
    eq(#GroupSync.look(g.id, host), 2)
    eq(booksOf(g.id), "Three One")
    ReadCollection.coll["to read"] = collection("/a/One.epub", "/b/Two.epub")
    eq(#GroupSync.look(g.id, host), 1)
    eq(booksOf(g.id), "Three One Two")
    eq(table.concat(BookGroups.goneFromSource(BookGroups.byId(g.id)), " "), "/c/Three.epub")
    BookGroups.removeBook(g.id, "/a/One.epub")
    eq(#GroupSync.look(g.id, host), 0)
end)

test("renamed in KOReader: the group follows on; deleted: it keeps its books", function()
    put("/a/One.epub", "/b/Two.epub")
    ReadCollection.coll["to read"] = collection("/a/One.epub")
    local g = BookGroups.create("To read")
    BookGroups.setFollow(g.id, { kind = "collection", name = "to read" })
    GroupSync.look(g.id, host)
    ReadCollection.coll = { ["next up"] = collection("/a/One.epub", "/b/Two.epub") }
    eq(BookGroups.collectionRenamed("to read", "next up"), 1)
    eq(#GroupSync.look(g.id, host), 1)
    ReadCollection.coll = {}
    local joined, state = GroupSync.look(g.id, host)
    eq(#joined, 0); eq(state, "away"); eq(booksOf(g.id), "One Two")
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
    eq(follow.path, "/lib/Epic")
    ok(follow.out["/lib/Epic/Vol 4.epub"], "what was taken out stays out under its new path")
    ok(follow.new["/lib/Epic/Vol 3.epub"])
    eq(#GroupSync.look(id, host), 0, "nothing joins a second time")
    eq(booksOf(id), "Vol 1 Vol 2 Vol 3")
end)

test("... also with no member left in it, and when a folder above it is renamed", function()
    mkdir("/lib/saga")
    local g = BookGroups.create("Empty")
    BookGroups.setFollow(g.id, { kind = "folder", path = "/lib/saga", subfolders = true })
    saves = 0
    BookGroups.updateForFolderMove("/lib", "/library")
    eq(BookGroups.followOf(g.id).path, "/library/saga")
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
    eq(table.concat(BookGroups.goneFromSource(BookGroups.byId(id)), " "), "/read/Vol 1.epub")
end)

test("one folder under two names (Android): no book twice", function()
    spelled["/sdcard"] = "/storage/emulated/0"
    put("/storage/emulated/0/Books/Vol 1.epub", "/storage/emulated/0/Books/Vol 2.epub")
    local g = BookGroups.create("Saga")
    BookGroups.addBook(g.id, "/sdcard/Books/Vol 1.epub")
    BookGroups.setFollow(g.id, { kind = "folder", path = "/sdcard/Books/", subfolders = true })
    eq(BookGroups.followOf(g.id).path, "/storage/emulated/0/Books", "kept as the file system spells it")
    eq(BookGroups.followOf(g.id).own, nil, "the member lies in it under its other name")
    eq(#GroupSync.look(g.id, host), 1)
    eq(booksOf(g.id), "Vol 1 Vol 2")
    eq(#BookGroups.followersOf("/sdcard/Books"), 1)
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
    ok(dialog.description:find("2 book(s) in the folder and 1 in its subfolders", 1, true), dialog.description)
    eq(ui:ticks()["Subfolders too"], true); eq(ui:ticks()[SYNC_FOLDER], true)
    eq(dialog.input, "saga")
    ui:tap("Save")
    ui:tap("Series")
    local g = BookGroups.all()[1]
    eq(booksOf(g.id), "Tales Vol 1 Vol 2")
    eq(g.follow.path, "/lib/saga"); eq(g.follow.subfolders, true)
    eq(g.follow.own, nil); eq(g.follow.new, nil, "the first books are not new")
end)

test("without the subfolders: only the folder's own, now and later", function()
    put("/lib/saga/Vol 1.epub", "/lib/saga/extras/Tales.epub")
    GroupsUI.newGroupFromFolder("/lib/saga", OPTS)
    ui:toggle("Subfolders too")
    ui:tap("Save"); ui:tap("Series")
    local g = BookGroups.all()[1]
    eq(booksOf(g.id), "Vol 1"); eq(g.follow.subfolders, nil)
    put("/lib/saga/Vol 2.epub", "/lib/saga/extras/More.epub")
    eq(#GroupSync.look(g.id, host), 1)
end)

test("no subfolders with books: one tick, and later ones count", function()
    put("/lib/saga/Vol 1.epub")
    GroupsUI.newGroupFromFolder("/lib/saga", OPTS)
    eq(ui:ticks()["Subfolders too"], nil)
    ok(ui:top().description:find("1 book(s) from the folder will be added", 1, true), ui:top().description)
    ui:tap("Save"); ui:tap("Series")
    eq(BookGroups.all()[1].follow.subfolders, true)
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
    eq(booksOf(g.id), "Two One"); eq(g.follow.kind, "collection"); eq(g.follow.name, "to read")
end)

test("a folder added to an empty group: ticked; to one with books: not", function()
    put("/lib/saga/Vol 1.epub", "/lib/saga/Vol 2.epub", "/other/Mine.epub")
    local g = BookGroups.create("Saga")
    GroupsUI.addFolderFlow(g.id, OPTS)
    pickFolder("/lib/saga")
    eq(ui:ticks()[SYNC_FOLDER], true)
    ui:tap("Add all (2)")
    eq(BookGroups.followOf(g.id).path, "/lib/saga")
    -- it follows something: the question has no tick any more
    GroupsUI.addFolderFlow(g.id, OPTS)
    pickFolder("/other")
    eq(next(ui:ticks()), nil)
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
print("  [the popup]")

test("a group that follows nothing: pick a folder, see what joins, keep in sync", function()
    put("/lib/saga/Vol 1.epub", "/lib/saga/Vol 2.epub", "/lib/saga/extras/Tales.epub", "/other/Mine.epub")
    local g = BookGroups.create("Saga")
    BookGroups.addBook(g.id, "/lib/saga/Vol 1.epub")
    eq(GroupsUI.syncRowLabel(g.id), "Keep in sync…")
    GroupsUI.showSyncDialog(g.id, OPTS)
    ui:tap("Choose a folder…")
    pickFolder("/lib/saga")
    ok(ui:top().title:find("1 book(s) in it and 1 in its subfolders are not in this group yet", 1, true), ui:top().title)
    ui:tap("Keep in sync")
    eq(booksOf(g.id), "Vol 1 Tales Vol 2")
    eq(GroupsUI.syncRowLabel(g.id), "In sync with: saga…")
    ok(notices():find("2 new books joined", 1, true), notices())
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
    eq(BookGroups.followOf(g.id), nil)
end)

test("what it shows and changes while the group follows a folder", function()
    local id = saga()
    BookGroups.setSetting(id, BS.KEY_DOMAIN, "history")
    put("/lib/saga/extras/Tales.epub")
    BookGroups.removeBook(id, "/lib/saga/Vol 2.epub")
    GroupsUI.showSyncDialog(id, OPTS)
    ok(ui:top().title:find('In sync with the folder "saga"', 1, true), ui:top().title)
    ui:tap("New books take the group's settings: On")
    eq(BookGroups.followOf(id).settings, false)
    ui:tap("New books take the group's settings: Off")
    eq(BookGroups.followOf(id).settings, nil)
    ui:tap("Bring back the 1 book(s) you took out")
    eq(booksOf(id), "Vol 1 Tales Vol 2")
    ui:tap("Subfolders too: On")
    eq(BookGroups.followOf(id).subfolders, nil)
    ok(ui:has("Take out the 1 book(s) that are gone…"), table.concat(ui:texts(), " | "))
    ui:tap("Take out the 1 book(s) that are gone…")
    ui:tap("Take out")
    eq(booksOf(id), "Vol 1 Vol 2")
    ui:tap("Stop keeping in sync")
    eq(BookGroups.followOf(id), nil); eq(booksOf(id), "Vol 1 Vol 2")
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
    ok(ui:top().title:find('The folder "saga" is not there now', 1, true), ui:top().title)
    ui:tap("Another folder…")
    pickFolder("/lib/Epic")
    ok(ui:top().title:find("3 of the 3 books from \"saga\" are in this folder under the same names", 1, true),
        ui:top().title)
    ui:tap("Yes, the books keep their places")
    package.loaded["koassistant.storage.storage_registry"] = had
    eq(followed, "/lib/saga > /lib/Epic")
    eq(booksOf(id), "Vol 1 Vol 3 Vol 2 Vol 4")
    eq(BookGroups.followOf(id).path, "/lib/Epic")
end)

test("a folder that is only away is not offered as another place for nothing", function()
    local id = saga()
    files, dirs = {}, {}
    put("/lib/Unrelated/Else.epub")
    GroupsUI.showSyncDialog(id, OPTS)
    ui:tap("Another folder…")
    pickFolder("/lib/Unrelated")
    ok(ui:top().title:find('Keep this group in sync with the folder "Unrelated"?', 1, true), ui:top().title)
    ui:tap("Cancel")
    eq(BookGroups.followOf(id).path, "/lib/saga")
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
    eq(rowOf(GroupPage._menu, "Vol 1").mandatory, nil)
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
    BookGroups.setFollow(g2.id, { kind = "folder", path = "/lib/saga" })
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
    BookGroups.setFollow(g.id, { kind = "data", field = "series", value = "The Long Sea", path = "/lib" })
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
    eq(g.follow.kind, "data"); eq(g.follow.field, "series"); eq(g.follow.value, "The Long Sea")
    eq(g.follow.path, "/lib"); eq(g.follow.own, nil)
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
    eq(booksOf(g.id), "Salt"); eq(g.follow.name, "to read"); eq(g.follow.path, nil)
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
    BookGroups.setFollow(g.id, nil)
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
    eq(rowOf(GroupPage._menu, "Salt").mandatory, nil, "it changed and was not read yet")
    runLater()
    painted(GroupPage._menu)
    eq(rowOf(GroupPage._menu, "Salt").mandatory, "not in the series")
    eq(rowOf(GroupPage._menu, "Mine").mandatory, nil)
    eq(rowOf(GroupPage._menu, "Foam").mandatory, nil)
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

test("the popup: where it looks, and another place without losing what came from the first", function()
    local id = longSea()
    BookGroups.removeBook(id, "/lib/b/Foam.epub")
    GroupsUI.showSyncDialog(id, DATA)
    ok(ui:top().title:find('In sync with the series "The Long Sea"\nNew volumes join at the place their number gives them', 1, true),
        ui:top().title)
    eq(#later, 0, "it opens without a look")
    ui:tap("Look in: Home folder ▾")
    pickPlace("Another folder…")
    put("/cards/x.epub")
    book("/cards/Brine.epub", { series = "The Long Sea", series_index = 3 })
    pickFolder("/cards")
    runLater()
    ok(ui:has("Look in: cards ▾"), table.concat(ui:texts(), " | "))
    eq(booksOf(id), "Salt Brine"); eq(BookGroups.followOf(id).out["/lib/b/Foam.epub"], true)
    ui:tap("Take out the 1 book(s) that are gone…")
    ok(ui:top().text:find('whose metadata no longer names "The Long Sea"', 1, true), ui:top().text)
    ui:tap("Take out")
    eq(booksOf(id), "Brine")
    ui:tap("Stop keeping in sync")
    eq(BookGroups.followOf(id), nil)
end)

test("the popup of a place that is away says which, and reads nothing", function()
    local id = longSea()
    files, dirs = {}, {}
    GroupsUI.showSyncDialog(id, DATA)
    ok(ui:top().title:find('Its books are looked for in "lib", which is not there now', 1, true), ui:top().title)
    eq(#later, 0)
    ok(ui:has("Another series, author or keyword…"))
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
    ui:tap("Look in: lib ▾")
    pickPlace("Another folder…")
    pickFolder("/books")
    ok(ui:top().title:find('2 of the 2 books from "lib" are in this folder under the same names', 1, true), ui:top().title)
    ui:tap("Yes, the books keep their places")
    runLater()
    package.loaded["koassistant.storage.storage_registry"] = had
    eq(booksOf(id), "Salt Foam"); eq(BookGroups.followOf(id).path, "/books")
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
    ok(ui:top().title:find('Keep this group in sync with the series "The Long Sea"?\n1 book(s) of it are not in this group yet. '
        .. "They join now, each at the place its number gives it.", 1, true), ui:top().title)
    ui:tap("Cancel")
    eq(ui:top(), GroupPage._values_menu); eq(BookGroups.followOf(g.id), nil)
    rowOf(GroupPage._values_menu, "The Long Sea").callback()
    ui:tap("Keep in sync")
    eq(booksOf(g.id), "Foam Salt Plain"); eq(BookGroups.byId(g.id).name, "The Long Sea")
    eq(GroupPage._values_menu, nil)
    local own_books = BookGroups.followOf(g.id).own
    eq(own_books["/lib/Plain.epub"], true); eq(own_books["/lib/a/Salt.epub"], nil)
    -- the window's Cancel comes back to the popup
    GroupsUI.showSyncDialog(g.id, DATA)
    ui:tap("Another series, author or keyword…")
    ui:tap("Cancel")
    ok(ui:has("Another series, author or keyword…"), table.concat(ui:texts(), " | "))
end)

test("the Groups list: folders first, and one place that several groups look in is listed once", function()
    local id = longSea()
    local g2, g3 = BookGroups.create("By Ann"), BookGroups.create("From folder")
    BookGroups.setFollow(g2.id, { kind = "data", field = "authors", value = "Ann Lee", path = "/lib" })
    BookGroups.setFollow(g3.id, { kind = "folder", path = "/lib/a" })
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

test("a group's own folder flow is not asked about a move of the place a series is looked for in", function()
    local id = longSea()
    files, dirs = {}, {}
    put("/books/a/Salt.epub", "/books/b/Foam.epub")
    GroupsUI.showSyncDialog(id, DATA)
    ui:tap("A folder instead…")
    pickFolder("/books")
    ok(ui:top().title:find('Keep this group in sync with the folder "books"?', 1, true), ui:top().title)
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
