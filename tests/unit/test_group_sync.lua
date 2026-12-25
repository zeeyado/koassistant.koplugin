-- Groups that keep in step with a folder or a KOReader collection (B105,
-- docs/folder_groups_plan.md section 4): the store's record
-- (koassistant/books/book_groups.lua), the look (group_sync.lua), what the
-- books that join take of the group's settings (group_settings.lua), and the
-- screens: the ticks when a group is made, the popup, the Group Hub's row and
-- marks, the Groups list, a folder's long press.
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
_G.G_reader_settings = { readSetting = function() return nil end, saveSetting = function() end,
    flush = function() end, isTrue = function() return false end }

-- The modules that take a stand-in at load come up fresh, and leave with it
for _idx, name in ipairs({ "koassistant.storage.doc_settings", "koassistant.books.library_scanner",
    "koassistant.ui.book_picker", "koassistant.books.book_groups", "koassistant.books.group_settings",
    "koassistant.books.group_sync", "koassistant.books.group_page", "koassistant.books.book_groups_ui" }) do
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
local BS = require("koassistant.books.book_settings")
BookGroups.displayProps = function(path) return (path:match("([^/]+)%.epub$") or path), nil end

local saves, notified = 0, {}
local mem
local function fresh()
    mem = {}
    files, dirs, spelled, own = {}, {}, {}, {}
    xrays, ladders = {}, {}
    walks, writes, saves, dirty = 0, 0, 0, 0
    later, notified = {}, {}
    ReadCollection.coll = {}
    ui.stack, ui.shown, ui.no_added_widgets = {}, {}, nil
    GroupPage.close({ silent = true })
    GroupPage.closeList({ silent = true })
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

-- ------------------------------------------------------------------ cleanup
fresh()
BookGroups._setStoreForTests(nil)
BookGroups.on_change = nil
ui:restore()
for name, fn in pairs(saved_um) do UIManager[name] = fn or nil end
ffiutil.realpath = saved_realpath
_G.G_reader_settings = saved_grs
for i = #saved, 1, -1 do package.loaded[saved[i].name] = saved[i].value end

return TestRunner:summary()
