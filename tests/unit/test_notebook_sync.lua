--[[
Unit tests: notebooks in the sync between devices (B506): koassistant/storage/book_sync.lua
(Parts.notebooks) with koassistant/chat/notebook.lua (textOf, setText, save, isBeingEdited),
and the choice that sends them (sync_choice.lua).

- what goes to the cloud folder is what is written into a notebook: no path, no title, none
  of the lines each device has at its top
- only Delete Notebook deletes one on the other devices. One that is missing for another
  reason, was begun anew after that, or is kept in another folder by now, comes back whole
- one that is open to be edited goes as it is, and what is new for it waits
- as shipped none is synced: only the reader's word sends them, on any of their devices
- three devices, whatever they do and wherever a sync breaks off: nothing that nobody took
  out is lost, and they end up with the same notebook

Devices with real files in a scratch folder, a cloud folder in memory. How two versions become
one: test_notebook_join.lua. The whole way in the app: tests/scenarios/s94_notebooks_in_the_sync.lua.

Run: lua tests/run_tests.lua --unit
]]

do
    local script_path = debug.getinfo(1, "S").source:match("@?(.*)")
    local tests_dir = (script_path:match("(.+)/[^/]+$") or "."):match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({ plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua",
        package.path }, ";")
end
require("mock_koreader")

local NAMES = { "ffi/sha2", "dump", "docsettings", "datastorage", "ui/uimanager", "koassistant.storage.auto_sync",
    "koassistant.storage.doc_settings", "koassistant.storage.book_store", "koassistant.storage.sync_join",
    "koassistant.storage.sync_choice", "koassistant.storage.book_sync", "koassistant.storage.cloud_sync",
    "koassistant.chat.notebook", "koassistant.chat.notebook_join" }
local saved, saved_settings = {}, _G.G_reader_settings
for _idx, name in ipairs(NAMES) do saved[name], package.loaded[name] = package.loaded[name], nil end

local numbers, n_texts = {}, 0
package.loaded["ffi/sha2"] = { md5 = function(text)
    if not numbers[text] then numbers[text], n_texts = string.format("%032x", n_texts), n_texts + 1 end
    return numbers[text]:sub(-16) .. numbers[text]:sub(1, 16)
end }
local function dump(v)
    if type(v) == "table" then
        local out = {}
        for k, x in pairs(v) do out[#out + 1] = "[" .. dump(k) .. "]=" .. dump(x) end
        return "{" .. table.concat(out, ",") .. "}"
    end
    return type(v) == "string" and string.format("%q", v) or tostring(v)
end
package.loaded["dump"] = dump

local ROOT = os.tmpname()
os.remove(ROOT)
ROOT = ROOT .. "_notebook_sync"
local lfs = require("libs/libkoreader-lfs")
local makeFolder
function makeFolder(dir)
    if lfs.attributes(dir, "mode") == "directory" then return end
    makeFolder(dir:gsub("/+$", ""):match("^(.+)/[^/]+$") or "/")
    lfs.mkdir(dir)
end
local function write(path, text)
    local f = assert(io.open(path, "w"))
    f:write(text)
    f:close()
end
local function read(path)
    local f = path and io.open(path, "r")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end

-- The device these lines are run on: { root, grs = KOReader's settings, stores = its books',
-- state = what BookSync keeps of the device }
local here = { root = ROOT, grs = {}, stores = {} }
_G.G_reader_settings = {
    readSetting = function(_self, key, default)
        if here.grs[key] == nil then here.grs[key] = default end
        return here.grs[key]
    end,
    saveSetting = function(_self, key, value) here.grs[key] = value end,
    flush = function() end,
}
local function storeFor(path)
    here.stores[path] = here.stores[path] or {}
    local data = here.stores[path]
    return {
        readSetting = function(_self, key) return data[key] end,
        readRaw = function(_self, key) return data[key] end,
        lookup = function(_self, key) return data[key], data[key] ~= nil and "own" or nil end,
        folderValue = function() return nil end,
        saveSetting = function(_self, key, value) data[key] = value end,
        delSetting = function(_self, key) data[key] = nil end,
        flush = function() end, close = function() end,
    }
end
local function sidecarOf(path) return (path:gsub("%.epub$", ".sdr")) end
package.loaded["docsettings"] = {
    open = function(_self, path) return storeFor(path) end,
    getSidecarDir = function(_self, path) return sidecarOf(path) end,
    isHashLocationEnabled = function() return false end,
}
package.loaded["datastorage"] = { getDataDir = function() return here.root .. "/data" end,
    getSettingsDir = function() return here.root .. "/data" end }
package.loaded["koassistant.storage.doc_settings"] = { resolve = storeFor,
    overlayCustomProps = function(raw) return raw end, effectiveProps = function(props) return props end }
package.loaded["koassistant.storage.book_store"] = { settings = storeFor,
    pathFor = function(path, name) return sidecarOf(path) .. "/" .. name end }
local windows, n_saved = {}, 0
package.loaded["ui/uimanager"] = { _window_stack = windows, show = function() end, close = function() end }
package.loaded["koassistant.storage.auto_sync"] = { saved = function() n_saved = n_saved + 1 end }
local util_mod = package.loaded["util"]
if not util_mod then util_mod = {}; package.loaded["util"] = util_mod end
local saved_makePath = util_mod.makePath
util_mod.makePath = makeFolder

local SyncJoin = require("koassistant.storage.sync_join")
local SyncChoice = require("koassistant.storage.sync_choice")
local BookSync = require("koassistant.storage.book_sync")
local CloudSync = require("koassistant.storage.cloud_sync")
local Notebook = require("koassistant.chat.notebook")
local NotebookJoin = require("koassistant.chat.notebook_join")

local TestRunner = require("test_runner"):new()
print("")
print("  [notebooks in the sync between devices]")

-- ── Devices and a cloud folder ───────────────────────────────────────────────

local STATE_AT
for i = 1, 20 do
    if debug.getupvalue(BookSync.device, i) == "device" then STATE_AT = i end
end

local function on(device)
    here.state = BookSync.device()
    here = device
    debug.setupvalue(BookSync.device, STATE_AT, device.state)
end
-- The app ends and starts again: it knows what is on the disk
local function restart()
    BookSync.forgetDevice()
    BookSync.device()
end

local n_devices = 0
-- @param location "sidecar" | "custom" | "central"
-- @param o table|nil { title = the book's name there, off = true: notebooks are not synced there }
local function device(location, o)
    o = o or {}
    n_devices = n_devices + 1
    local root = ROOT .. "/" .. n_devices
    makeFolder(root .. "/vault")
    makeFolder(root .. "/data")
    makeFolder(root .. "/books")
    local it = { root = root, stores = {}, grs = { features = { notebook_save_location = location,
        notebook_custom_path = root .. "/vault" } } }
    it.book = root .. "/books/ferry.epub"
    write(it.book, "book")
    on(it)
    restart()
    BookSync.device().folder = { epoch = "epoch" }
    if not o.off then BookSync.device().choice = { notebooks = true } end
    BookSync.saveDevice()
    storeFor(it.book):saveSetting("doc_props", { title = o.title or "The Ferry", authors = "A. Writer" })
    return it
end

local cloud
local FILE = "koassistant_c1_notebooks.lua"
local function newCloud()
    cloud = { files = {}, n = 0 }
    cloud.door = {
        get = function(name)
            local file = cloud.files[name]
            if not file then return "absent" end
            return "there", file.text, file.tag
        end,
        put = function(name, text, tag)
            if type(text) == "function" then text = text() end
            -- (what happens while it is on its way there, once)
            local happens = cloud.meanwhile
            cloud.meanwhile = nil
            if happens then happens() end
            local there = cloud.files[name]
            if tag and not (there and there.tag == tag) then return "changed" end
            if not tag and there and happens then return "changed" end
            cloud.n = cloud.n + 1
            cloud.files[name] = { text = text, tag = "t" .. cloud.n }
            return "done"
        end,
    }
end
local function inCloud()
    local file = cloud.files[FILE] and assert(SyncJoin.decode(cloud.files[FILE].text))
    return file and file.records.notebook and file.records.notebook.text or nil
end

-- One sync of the book on this device, as cloud_sync.lua does it
local function sync()
    local memory = BookSync.memoryOf(here.book, "epoch")
    local store = BookSync.store(here.book, "notebooks", memory, { features = here.grs.features })
    local ok, joined, why = pcall(SyncJoin.exchange, cloud.door, FILE, store)
    if not ok and joined == "killed" then return restart() end
    assert(ok, joined)
    BookSync.saveMemory(here.book, memory)
    return joined, why, store
end
-- @return string what it did: "went", "came", "gone", "removed", "" = nothing
local function did()
    local joined, why = sync()
    if not joined then return "not: " .. why end
    local out = {}
    for _idx, what in ipairs({ "came", "went", "gone", "removed" }) do
        for _jdx, id in ipairs(joined[what]) do
            TestRunner:assertEqual(id, "notebook")
            out[#out + 1] = what
        end
    end
    return table.concat(out, " ")
end
local function noteOf()
    local done = BookSync.device().notebooks[here.book]
    return done and table.concat(done, " ")
end

local n_entries = 0
local function entry(word)
    n_entries = n_entries + 1
    return string.format("**[2026-12-%02d %02d:%02d:00]**\n\nPage 4 (2%%)\n\n%s\n\n---\n", 1 + math.floor(n_entries / 1440) % 28,
        math.floor(n_entries / 60) % 24, n_entries % 60, word)
end
local function add(word) assert(Notebook.addEntry(here.book, entry(word))) end
local function file() return Notebook.getPath(here.book) end
local function text() return Notebook.read(here.book) end
-- The words of a text in their order (its front matter names the scratch folder)
local function words(of)
    local out = {}
    for word in Notebook.stripFrontmatter(of):gmatch("%f[%w]w%a+") do out[#out + 1] = word end
    return table.concat(out, " ")
end
-- Two devices with one notebook: "wone wtwo"
local function two(location_a, location_b)
    newCloud()
    local a, b = device(location_a or "sidecar"), nil
    add("wone")
    add("wtwo")
    TestRunner:assertEqual(did(), "went")
    b = device(location_b or "sidecar")
    TestRunner:assertEqual(did(), "came")
    TestRunner:assertEqual(words(text()), "wone wtwo")
    return a, b
end

-- ── What goes, and where it lands ────────────────────────────────────────────

TestRunner:test("in the cloud folder is what was written into it: no path, no title, no line of a device's own", function()
    newCloud()
    local a = device("custom")
    add("wone")
    -- (the reader's own property at the top of their file)
    local own = read(file()):gsub("\ncreated:", "\ntags: [tides]\ncreated:", 1)
    write(file(), own)
    TestRunner:assertEqual(did(), "went")
    local all = cloud.files[FILE].text
    for _idx, not_there in ipairs({ ROOT, "book_path", "tides", "The Ferry", "A. Writer", "# Notebook" }) do
        TestRunner:assertEqual(all:find(not_there, 1, true), nil, not_there)
    end
    TestRunner:assertEqual(words(inCloud()), "wone")
    -- On a device that calls the book something else and keeps its notebooks beside the books
    device("sidecar", { title = "La barca" })
    TestRunner:assertEqual(did(), "came")
    TestRunner:assertEqual(read(sidecarOf(here.book) .. "/koassistant_notebook.md"), "# Notebook: La barca\n\n---\n\n" .. inCloud())
    TestRunner:assertEqual(type(here.grs.koassistant_notebook_index[here.book]), "table", "it is in the list of notebooks")
    add("wtwo")
    TestRunner:assertEqual(did(), "went")
    on(a)
    TestRunner:assertEqual(did(), "came")
    TestRunner:assertEqual(read(file()):sub(1, #own), own, "the first device's own lines stay, byte for byte")
    TestRunner:assertEqual(words(text()), "wone wtwo")
    local n = cloud.n
    TestRunner:assertEqual(did(), "")
    TestRunner:assertEqual(cloud.n, n, "and nothing is uploaded for nothing")
end)

TestRunner:test("what each wrote, and what one took out, is so on both", function()
    local a, b = two("sidecar", "central")
    write(file(), (read(file()):gsub("%*%*%[[^\n]*\n\nPage 4 %(2%%%)\n\nwone\n\n%-%-%-\n", "")))
    add("wbee")
    on(a)
    add("way")
    TestRunner:assertEqual(did(), "went")
    on(b)
    TestRunner:assertEqual(did(), "came went")
    on(a)
    TestRunner:assertEqual(did(), "came")
    TestRunner:assertEqual(words(text()), "wtwo wbee way")
    on(b)
    TestRunner:assertEqual(words(text()), "wtwo wbee way")
    TestRunner:assertEqual(did(), "")
end)

TestRunner:test("one that nothing was written into is no news; one the reader emptied is", function()
    newCloud()
    local a = device("sidecar")
    assert(Notebook.create(here.book))
    TestRunner:assertEqual(did(), "")
    TestRunner:assertEqual(cloud.files[FILE], nil)
    a = two()
    on(a)
    local top = read(file()):match("^(.-%-%-%-\n\n)")
    assert(Notebook.save(here.book, file(), top))
    TestRunner:assertEqual(did(), "went")
    TestRunner:assertEqual(words(inCloud()), "")
    device("custom")
    TestRunner:assertEqual(did(), "came")
    TestRunner:assertTrue(read(file()):find("\n# Notebook: The Ferry\n\n%-%-%-\n\n$") ~= nil, "the same everywhere: there, and empty")
end)

TestRunner:test("a file made by hand that has the notebook's name: nothing in it goes", function()
    two()
    device("custom")
    local by_hand = here.root .. "/vault/A. Writer \u{2014} The Ferry.md"
    write(by_hand, "wown words\n")
    TestRunner:assertTrue(did():find("came", 1, true) ~= nil)
    TestRunner:assertEqual(words(read(by_hand)), "wown words wone wtwo")
    -- (also where the book is linked to a notebook that is gone: then this file is found only as
    -- the new one is written)
    device("custom")
    by_hand = here.root .. "/vault/A. Writer \u{2014} The Ferry.md"
    write(by_hand, "wmine alone\n")
    here.grs.koassistant_notebook_index = { [here.book] = { filename = "Gone.md", size = 1, modified = 1 } }
    TestRunner:assertEqual(did(), "came")
    TestRunner:assertEqual(words(read(by_hand)), "wmine wown words wone wtwo")
end)

-- ── Gone, and gone ───────────────────────────────────────────────────────────

TestRunner:test("deleted by the reader: deleted on the other device too", function()
    local a, b = two("sidecar", "custom")
    on(a)
    Notebook.remove(here.book)
    TestRunner:assertEqual(noteOf(), "deleted")
    restart()
    TestRunner:assertEqual(did(), "removed")
    TestRunner:assertEqual(inCloud(), nil)
    TestRunner:assertEqual(noteOf(), nil, "that was that")
    on(b)
    local path = file()
    TestRunner:assertEqual(did(), "gone")
    TestRunner:assertEqual(read(path), nil)
    TestRunner:assertEqual(here.grs.koassistant_notebook_index[here.book], nil)
    TestRunner:assertEqual(storeFor(here.book):readSetting("koassistant_notebook_ref"), nil)
    TestRunner:assertEqual(did(), "")
    TestRunner:assertEqual(noteOf(), nil)
end)

TestRunner:test("deleted here and written into there: it comes back, all of it", function()
    local a, b = two()
    add("wbee")
    on(a)
    Notebook.remove(here.book)
    TestRunner:assertEqual(did(), "removed")
    on(b)
    TestRunner:assertEqual(did(), "went")
    on(a)
    TestRunner:assertEqual(did(), "came")
    TestRunner:assertEqual(words(text()), "wone wtwo wbee")
    TestRunner:assertEqual(noteOf(), nil)
    -- (and before this one heard of it)
    Notebook.remove(here.book)
    on(b)
    add("wcee")
    TestRunner:assertEqual(did(), "went")
    on(a)
    TestRunner:assertEqual(did(), "came")
    TestRunner:assertEqual(words(text()), "wone wtwo wbee wcee")
end)

TestRunner:test("deleted and begun anew: the old entries are gone everywhere, the new one is there", function()
    local a, b = two()
    on(a)
    Notebook.remove(here.book)
    add("wnew")
    TestRunner:assertEqual(noteOf(), "deleted begun")
    TestRunner:assertEqual(did(), "went")
    on(b)
    TestRunner:assertEqual(did(), "came")
    TestRunner:assertEqual(words(text()), "wnew")
end)

TestRunner:test("missing, and nobody deleted it: it comes back, and nothing goes on the other device", function()
    for _idx, location in ipairs({ "sidecar", "custom" }) do
        local a, b = two(location)
        on(a)
        local n = cloud.n
        for _jdx, goes in ipairs({ os.remove, function(path) write(path, "") end }) do
            goes(file())
            restart()
            TestRunner:assertEqual(did(), "came")
            TestRunner:assertEqual(words(text()), "wone wtwo")
        end
        TestRunner:assertEqual(cloud.n, n)
        on(b)
        TestRunner:assertEqual(did(), "")
    end
end)

TestRunner:test("missing and begun anew: what was in it comes back beside the new entry", function()
    local a, b = two()
    on(a)
    os.remove(file())
    add("wnew")
    TestRunner:assertEqual(noteOf(), "begun")
    restart()
    TestRunner:assertEqual(did(), "came went")
    TestRunner:assertEqual(words(text()), "wone wtwo wnew")
    TestRunner:assertEqual(noteOf(), nil)
    on(b)
    TestRunner:assertEqual(did(), "came")
    TestRunner:assertEqual(words(text()), "wone wtwo wnew")
    -- (what the reader deletes then is the one that was begun, not the one that went missing)
    os.remove(file())
    add("wbee")
    Notebook.remove(here.book)
    TestRunner:assertEqual(noteOf(), "begun deleted")
    TestRunner:assertEqual(did(), "came")
    TestRunner:assertEqual(words(text()), "wone wtwo wnew")
end)

TestRunner:test("kept in another folder by now, where an older copy lies: nothing counts as taken out", function()
    local a = two("custom")
    on(a)
    local name = file():match("[^/]+$")
    local older = read(file()):gsub("%*%*%[[^\n]*\n\nPage 4 %(2%%%)\n\nwtwo\n\n%-%-%-\n", "")
    TestRunner:assertEqual(words(older), "wone")
    makeFolder(here.root .. "/other")
    write(here.root .. "/other/" .. name, older)
    here.grs.features.notebook_custom_path = here.root .. "/other"
    TestRunner:assertEqual(did(), "came")
    TestRunner:assertEqual(words(text()), "wone wtwo")
    -- In the same folder what is not there any more was taken out by the reader
    write(file(), older)
    TestRunner:assertEqual(did(), "went")
    TestRunner:assertEqual(words(inCloud()), "wone")
end)

TestRunner:test("the reader's folder for notebooks is not there: said, and nothing is written or deleted", function()
    local a = two("custom")
    on(a)
    local vault = here.root .. "/vault"
    assert(os.rename(vault, vault .. "_away"))
    local n = cloud.n
    TestRunner:assertEqual(did(), "not: no_notebook_folder")
    TestRunner:assertEqual(cloud.n, n)
    TestRunner:assertEqual(lfs.attributes(vault, "mode"), nil, "none is made in its place")
    assert(os.rename(vault .. "_away", vault))
    TestRunner:assertEqual(did(), "")
    TestRunner:assertEqual(words(text()), "wone wtwo")
    -- (one line for all books: which of them it is does not matter)
    local report = { came = { notebook = 2 }, went = {}, gone = {}, removed = {}, dropped = {},
        failed = {}, no_notebook_folder = true }
    TestRunner:assertEqual(CloudSync.words(report), "Received from your other devices:\n• Notebooks: 2\n\nNot synced:\n"
        .. "• Notebooks: The folder you chose for notebooks was not found.")
end)

-- ── While something else happens ─────────────────────────────────────────────

TestRunner:test("open to be edited: it goes as it is, and what is new for it waits until it is closed", function()
    local a, b = two()
    add("wbee")
    TestRunner:assertEqual(did(), "went")
    on(a)
    add("way")
    windows[1] = { widget = { save_callback = function() end, title = "koassistant_notebook.md" } }
    TestRunner:assertTrue(Notebook.isBeingEdited(here.book))
    local before = read(file())
    local joined, _why, store = sync()
    TestRunner:assertEqual(#joined.came, 0)
    TestRunner:assertEqual(read(file()), before)
    TestRunner:assertTrue(store.in_use, "it is looked at again")
    -- (the editor saves the whole text it was opened with)
    assert(Notebook.save(here.book, file(), before .. entry("wcee")))
    windows[1] = nil
    TestRunner:assertFalse(Notebook.isBeingEdited(here.book))
    TestRunner:assertEqual(did(), "came went")
    TestRunner:assertEqual(words(text()), "wone wtwo wbee way wcee")
    on(b)
    TestRunner:assertEqual(did(), "came")
    TestRunner:assertEqual(words(text()), "wone wtwo wbee way wcee")
    -- One with nothing in it, open here, and another device's has something: Save would put its
    -- empty text over what came, and that would look as if the reader had emptied it
    device("sidecar")
    assert(Notebook.create(here.book))
    windows[1] = { widget = { save_callback = function() end, title = "koassistant_notebook.md" } }
    before = read(file())
    TestRunner:assertEqual(did(), "")
    TestRunner:assertEqual(read(file()), before)
    assert(Notebook.save(here.book, file(), before))
    windows[1] = nil
    TestRunner:assertEqual(did(), "came")
    TestRunner:assertEqual(words(text()), "wone wtwo wbee way wcee")
    on(b)
    TestRunner:assertEqual(did(), "")
    -- What was written here alone goes though it is open
    windows[1] = { widget = { save_callback = function() end, title = "koassistant_notebook.md" } }
    add("wdee")
    TestRunner:assertEqual(did(), "went")
    windows[1] = nil
    -- (another window that can save is not the editor)
    windows[1] = { widget = { save_callback = function() end, title = "Another.md" } }
    TestRunner:assertFalse(Notebook.isBeingEdited(here.book))
    windows[1] = nil
end)

TestRunner:test("written into or deleted while it goes up: the next sync sees it", function()
    local a, b = two()
    on(a)
    add("way")
    cloud.meanwhile = function() add("wbee") end
    local _joined, _why = sync()
    TestRunner:assertEqual(BookSync.memoryOf(here.book, "epoch").parts.notebooks.stamp, "again")
    TestRunner:assertEqual(did(), "went")
    add("wcee")
    cloud.meanwhile = function() Notebook.remove(here.book) end
    sync()
    TestRunner:assertEqual(words(inCloud()), "wone wtwo way wbee wcee")
    TestRunner:assertEqual(noteOf(), "deleted", "the reader's word stands")
    TestRunner:assertEqual(did(), "removed")
    on(b)
    TestRunner:assertEqual(did(), "gone")
    -- Begun, and deleted while it goes up for the first time
    add("wnew")
    TestRunner:assertEqual(noteOf(), "begun")
    cloud.meanwhile = function() Notebook.remove(here.book) end
    sync()
    TestRunner:assertEqual(words(inCloud()), "wnew")
    TestRunner:assertEqual(noteOf(), "deleted", "what the sync saw is done with")
    TestRunner:assertEqual(did(), "removed")
end)

TestRunner:test("a sync that breaks off: what was done with the notebook is still known to the next", function()
    local a, b = two()
    on(a)
    os.remove(file())
    add("wnew")
    cloud.meanwhile = function() error("killed", 0) end
    sync()
    TestRunner:assertEqual(noteOf():match("^%a+"), "begun")
    Notebook.remove(here.book)
    TestRunner:assertEqual(did(), "came", "the one that went missing was never deleted")
    TestRunner:assertEqual(words(text()), "wone wtwo")
    on(b)
    TestRunner:assertEqual(did(), "")
end)

TestRunner:test("it goes missing just when another device writes in between: nothing goes there", function()
    local a, b = two()
    on(a)
    add("way")
    cloud.meanwhile = function()
        os.remove(file())
        on(b)
        add("wbee")
        sync()
        on(a)
    end
    sync()
    TestRunner:assertEqual(words(text()), "wone wtwo wbee")
    TestRunner:assertEqual(words(inCloud()), "wone wtwo wbee")
end)

TestRunner:test("what another app wrote into the file is found by its time and its size", function()
    local a = two("custom")
    on(a)
    local function pending()
        local joined = sync()
        return #BookSync.pending(here.book, BookSync.memoryOf(here.book, "epoch"), { notebooks = joined.mark },
            function(part) return part == "notebooks" end)
    end
    TestRunner:assertEqual(pending(), 0)
    local memory = BookSync.memoryOf(here.book, "epoch")
    write(file(), read(file()) .. "wown words\n")
    TestRunner:assertEqual(#BookSync.pending(here.book, memory, { notebooks = memory.parts.notebooks.mark },
        function(part) return part == "notebooks" end), 1)
    TestRunner:assertEqual(did(), "went")
end)

-- ── The reader's choice ──────────────────────────────────────────────────────

TestRunner:test("as shipped none is synced; it is the reader who turns them on, for all their devices", function()
    device("sidecar", { off = true })
    TestRunner:assertTrue(SyncChoice.goes(here.book, "chats") and SyncChoice.goes(here.book, "results"))
    TestRunner:assertFalse(SyncChoice.goes(here.book, "notebooks"))
    TestRunner:assertEqual(CloudSync.deleteNotebookNote(here.book), "")
    TestRunner:assertEqual(CloudSync.namesOf(true), "Chats, Saved Results")
    n_saved = 0
    add("wone")
    Notebook.remove(here.book)
    TestRunner:assertEqual(noteOf(), nil, "nothing is noted of what is not synced")
    TestRunner:assertEqual(n_saved, 0, "and no sync is started for it")
    SyncChoice.pick("notebooks", true)
    TestRunner:assertTrue(SyncChoice.goes(here.book, "notebooks"))
    TestRunner:assertTrue(CloudSync.deleteNotebookNote(here.book):find("also deleted on your other devices", 1, true) ~= nil)
    TestRunner:assertEqual(CloudSync.namesOf(true), "Chats, Saved Results, Notebooks")
    TestRunner:assertEqual(CloudSync.namesOf(false), "")
    add("wone")
    TestRunner:assertEqual(n_saved, 2, "the notebook, and the entry in it")
    -- Back to what is shipped is a word of its own: else a list that lost it would turn it on again
    SyncChoice.pick("notebooks", nil)
    TestRunner:assertEqual(SyncChoice.picked("notebooks"), false)
    TestRunner:assertEqual(CloudSync.namesOf(false), "Notebooks")
    SyncChoice.pick("chats", nil)
    TestRunner:assertEqual(SyncChoice.picked("chats"), nil)
    -- By what all devices share
    local function goes(records) return SyncChoice.goesBy(records, "c1", "notebooks") end
    TestRunner:assertFalse(goes({}))
    TestRunner:assertTrue(goes({ notebooks = { value = true } }))
    TestRunner:assertFalse(goes({ notebooks = { value = false } }))
    TestRunner:assertFalse(goes({ notebooks = { value = "a newer version's word" } }))
    TestRunner:assertFalse(goes({ notebooks = { value = true }, mode = { value = "chosen" } }))
    TestRunner:assertTrue(goes({ notebooks = { value = true }, mode = { value = "chosen" }, ["b:c1"] = { value = true } }))
    TestRunner:assertFalse(goes({ notebooks = { value = true }, ["b:c1"] = { value = false } }))
    TestRunner:assertFalse(goes({ ["b:c1"] = { value = true } }), "a book that is on: its notebook only with the others")
    TestRunner:assertTrue(SyncChoice.newsIn({ notebooks = { value = true } }, nil))
end)

-- The list of books alone, as cloud_sync.lua brings it together
local function hear()
    local store = SyncChoice.store{ look = function() return { { path = here.book, code = "c1" } } end,
        word = SyncChoice.wordOf, memory = here.heard, remember = function(memory) here.heard = memory end }
    assert(SyncJoin.exchange(cloud.door, "list", store))
    return SyncChoice.goes(here.book, "notebooks")
end

TestRunner:test("turned on on one device: on on the others. Off beats on where two did not know of each other", function()
    newCloud()
    local a = device("sidecar", { off = true })
    TestRunner:assertFalse(hear())
    local b = device("sidecar", { off = true })
    TestRunner:assertFalse(hear())
    SyncChoice.pick("notebooks", true)
    TestRunner:assertTrue(hear())
    on(a)
    TestRunner:assertTrue(hear())
    -- Off here; the list with that word is lost before the other one has seen it
    local old = cloud.files.list
    SyncChoice.pick("notebooks", nil)
    TestRunner:assertFalse(hear())
    cloud.files.list = old
    on(b)
    TestRunner:assertTrue(hear())
    on(a)
    TestRunner:assertFalse(hear())
    on(b)
    TestRunner:assertFalse(hear())
    cloud.files.list = nil
    TestRunner:assertFalse(hear())
    on(a)
    TestRunner:assertFalse(hear())
end)

-- ── The file ─────────────────────────────────────────────────────────────────

TestRunner:test("Save in the editor: the whole text or none of it", function()
    device("sidecar")
    add("wone")
    local open, before = io.open, read(file())
    io.open = function(path, mode) -- luacheck: ignore 122
        if mode == "w" then return nil, "no space" end
        return open(path, mode)
    end
    local ok = Notebook.save(here.book, file(), "other")
    io.open = open -- luacheck: ignore 122
    TestRunner:assertFalse(ok)
    TestRunner:assertEqual(read(file()), before)
    TestRunner:assertTrue(Notebook.save(here.book, file(), "other"))
    TestRunner:assertEqual(read(file()), "other")
    newCloud()
    TestRunner:assertEqual(did(), "went")
    assert(Notebook.save(here.book, file(), "another"))
    TestRunner:assertEqual(noteOf(), nil, "an edit is no deletion")
    -- emptied to the last line
    TestRunner:assertTrue(Notebook.save(here.book, file(), ""))
    TestRunner:assertEqual(noteOf(), "deleted")
    TestRunner:assertEqual(Notebook.textOf(here.book), nil)
    TestRunner:assertEqual(did(), "removed")
end)

TestRunner:test("the front matter alone is left out: an entry between two rules is none", function()
    local strip = Notebook.stripFrontmatter
    TestRunner:assertEqual(strip("---\ntitle: \"T\"\n---\nText\n"), "Text\n")
    TestRunner:assertEqual(strip("---\r\ntitle: \"T\"\r\n---\r\nText\r\n"), "Text\r\n")
    TestRunner:assertEqual(strip("---\n\n*Note (2026-12-01 10:00):*\n\nText\n\n---\n\nMore\n"),
        "---\n\n*Note (2026-12-01 10:00):*\n\nText\n\n---\n\nMore\n")
    TestRunner:assertEqual(strip("Text\n\n---\n\nMore\n"), "Text\n\n---\n\nMore\n")
end)

TestRunner:test("typed above the file's own first lines: the words are the reader's, the path stays here", function()
    for _idx, typed in ipairs({ "Typed.\n---\n", "Typed.---\n", "---Typed.\n", "---Typed.\n\n", "\n\nTyped.\n\n---\n", "---\n\nTyped.\n",
            "Typed.\n" }) do
        device("custom")
        add("wone")
        local whole = read(file())
        TestRunner:assertEqual(whole:sub(1, 11), "---\ntitle: ")
        write(file(), typed .. whole:sub(5))
        for what, text in pairs({ goes = Notebook.textOf(here.book), shown = Notebook.read(here.book) }) do
            TestRunner:assertTrue(text:find("Typed.\n", 1, true) and text:find("wone", 1, true), what .. ": the words, with " .. typed)
            TestRunner:assertFalse(text:find("book_path", 1, true) or text:find(here.root, 1, true), what .. ": the path, with " .. typed)
        end
        -- (written into by a sync, the file has its lines on top again)
        TestRunner:assertTrue(Notebook.setText(here.book, Notebook.textOf(here.book) .. "more\n"))
        local now = read(file())
        TestRunner:assertEqual(now:sub(1, 11), "---\ntitle: ")
        TestRunner:assertEqual(select(2, now:gsub("book_path: ", "")), 1)
        TestRunner:assertEqual(select(2, now:gsub("Typed%.", "")), 1)
        TestRunner:assertEqual(Notebook.bookIn(now), here.book)
    end
    -- An entry that quotes such lines is the reader's, in a notebook that has none of its own
    device("sidecar")
    add("---\ntitle: \"T\"\nbook_path: \"/books/t.epub\"\n---\nwone")
    TestRunner:assertTrue(Notebook.textOf(here.book):find("book_path: \"/books/t.epub\"", 1, true) ~= nil)
end)

TestRunner:test("the editor's cursor starts under those lines", function()
    local split = util_mod.splitToChars
    util_mod.splitToChars = function(text)
        local chars = {}
        for char in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do chars[#chars + 1] = char end
        return chars
    end
    local lengths = {}
    for i, location in ipairs({ "sidecar", "custom" }) do
        device(location, { title = "Die F\195\164hre" })
        add("wone")
        local text = read(file())
        local from = text:find("**[2026", 1, true)
        lengths[i] = { Notebook.topLength(text), from - 1 - 1 }  -- (the letter of two bytes, once)
        if location == "custom" then lengths[i][2] = lengths[i][2] - 1 end  -- (and once more in the title line)
    end
    lengths[3] = { Notebook.topLength("Made by hand.\n"), 0 }
    lengths[4] = { Notebook.topLength(""), 0 }
    lengths[5] = { Notebook.topLength("Typed.\n---\ntitle: \"T\"\nbook_path: \"/t.epub\"\n---\n# Notebook: T\n"), 0 }
    util_mod.splitToChars = split
    for _idx, length in ipairs(lengths) do TestRunner:assertEqual(length[1], length[2]) end
end)

-- ── Whatever they do ─────────────────────────────────────────────────────────

-- KOA_LIVES = so many times as many, KOA_SEED = where they begin
TestRunner:test("three devices, whatever they do and wherever a sync breaks off: nothing that nobody took out is lost", function()
    local more, first = tonumber(os.getenv("KOA_LIVES") or 1), tonumber(os.getenv("KOA_SEED") or 1)
    local LOCATIONS = { "sidecar", "custom", "central" }
    local clock = os.time()
    for life = first, first + 20 * more - 1 do
        math.randomseed(life)
        newCloud()
        local mark  -- what the list of the cloud folder says of the notebook
        local devices, out, log, n = {}, {}, {}, 0
        for i = 1, 3 do devices[i] = device(LOCATIONS[math.random(3)]) end
        local function say(...) log[#log + 1] = table.concat({ tostring(here.root:match("%d+$") - devices[1].root:match("%d+$") + 1), ... }, " ") end
        local function newWord()
            n = n + 1
            return "w" .. string.char(97 + math.floor(n / 26), 97 + n % 26)
        end
        -- (a second passes, so that a changed file has another time)
        local function pass()
            clock = clock + 1
            local now = Notebook.textOf(here.book)
            if now ~= here.seen and now then lfs.touch(file(), clock, clock) end
            here.seen = now
        end
        local function syncIt()
            local memory = BookSync.memoryOf(here.book, "epoch")
            local function goes(part) return part == "notebooks" end
            if #BookSync.pending(here.book, memory, { notebooks = mark }, goes) == 0 then return say("has nothing to sync") end
            local joined = sync()
            if joined then mark = joined.mark end
            say("synced", joined and "" or "not")
        end
        -- What the reader takes out: an entry in a text
        local function without(of)
            local all = {}
            for word in of:gmatch("%f[%w]w%a%a%f[%W]") do all[#all + 1] = word end
            local word = all[math.random(math.max(#all, 1))]
            if not word then return of end
            out[word] = true
            say("takes out", word)
            return (of:gsub("%*%*%[[^\n]*\n\nPage 4 %(2%%%)\n\n" .. word .. "\n\n%-%-%-\n", ""))
        end
        local function close()
            if not here.editor then return end
            say("saves")
            assert(Notebook.save(here.book, here.editor.path, here.editor.text))
            here.editor = nil
        end
        for _step = 1, 40 do
            on(devices[math.random(3)])
            -- (the window that is open on this device)
            windows[1] = here.editor and { widget = { save_callback = close, title = here.editor.path:match("[^/]+$") } }
            local dice = math.random(100)
            if here.editor then
                if dice <= 30 then
                    here.editor.text = without(here.editor.text)
                elseif dice <= 50 then
                    local word = newWord()
                    say("types", word)
                    here.editor.text = here.editor.text .. entry(word)
                elseif dice <= 75 then
                    close()
                else
                    syncIt()
                end
            elseif dice <= 30 then
                local word = newWord()
                say("writes", word)
                add(word)
            elseif dice <= 38 and Notebook.exists(here.book) then
                say("opens the editor")
                here.editor = { path = file(), text = read(file()) }
            elseif dice <= 42 and Notebook.exists(here.book) then
                for word in (text() or ""):gmatch("%f[%w]w%a%a%f[%W]") do out[word] = true end
                say("deletes it")
                Notebook.remove(here.book)
            elseif dice <= 47 then
                say("loses the file")
                -- (what was written since the last sync is lost with it, and nobody can help that)
                for word in (Notebook.textOf(here.book) or ""):gmatch("%f[%w]w%a%a%f[%W]") do
                    if not (inCloud() or ""):find("%f[%w]" .. word .. "%f[%W]") then out[word] = true end
                end
                if Notebook.exists(here.book) then os.remove(file()) end
            elseif dice <= 52 then
                local features, to = here.grs.features, LOCATIONS[math.random(3)]
                if to ~= features.notebook_save_location then
                    say("moves it:", to)
                    Notebook.migrateAll(features.notebook_save_location, to, features)
                    features.notebook_save_location = to
                end
            elseif dice <= 54 and here.grs.features.notebook_save_location == "custom" then
                say("(its folder is away)")
                local vault = here.root .. "/vault"
                assert(os.rename(vault, vault .. "_away"))
                syncIt()
                assert(os.rename(vault .. "_away", vault))
            elseif dice <= 57 then
                say("starts the app again")
                restart()
            elseif dice <= 65 then
                local one = here
                local other = devices[math.random(3)]
                cloud.meanwhile = other ~= here and function()
                    say("(and in between)")
                    on(other)
                    windows[1] = other.editor and { widget = { save_callback = close, title = other.editor.path:match("[^/]+$") } }
                    syncIt()
                    on(one)
                    windows[1] = nil
                end or function()
                    say("(and the app ends)")
                    error("killed", 0)
                end
                syncIt()
                cloud.meanwhile = nil
            else
                syncIt()
            end
            pass()
        end
        windows[1] = nil
        for _round = 1, 3 do
            for _idx, it in ipairs(devices) do
                on(it)
                close()
                pass()
                syncIt()
                pass()
            end
        end
        local function trouble(what) return "life " .. life .. ": " .. what .. "\n" .. table.concat(log, "\n") end
        local all = NotebookJoin.prints(inCloud() or "")
        for i, it in ipairs(devices) do
            on(it)
            local now = Notebook.textOf(here.book) or ""
            TestRunner:assertEqual(NotebookJoin.prints(now), all, trouble("device " .. i .. " has another one"))
        end
        for i = 1, n do
            local word = "w" .. string.char(97 + math.floor(i / 26), 97 + i % 26)
            if not out[word] then
                TestRunner:assertTrue((inCloud() or ""):find("%f[%w]" .. word .. "%f[%W]") ~= nil, trouble(word .. " is lost"))
            end
        end
    end
    math.randomseed()  -- (chance again, for whoever comes after)
end)

here = nil
os.execute("rm -rf '" .. ROOT .. "'")
util_mod.makePath = saved_makePath
_G.G_reader_settings = saved_settings
for _idx, name in ipairs(NAMES) do package.loaded[name] = saved[name] end

TestRunner:summary()
return TestRunner.failed == 0
