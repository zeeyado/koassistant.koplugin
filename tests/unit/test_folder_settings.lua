--[[
A folder's settings (B108): koassistant/books/folder_settings.lua, its place in the
order of a book's values (koassistant/storage/book_store.lua), the pickers and the
screens over it, driven through the real code with the dialogs recorded.

- the file: every kind of value there and back, a damaged file, a restore
- the order: the book, the group it follows, the nearest folder that sets it, the
  folders above, the value for all books; "Follow global" passes a folder by
- a Never of a folder holds for a book nobody has opened
- the pickers for a book, a group and a folder: the rows, the marks, what a pick writes
- a tap on a switch (BookSettings.turnOver): the book's own value or the one for all
  books, nothing where a group, a folder or something else about the book says it; and
  the words beside a value that say whose it is
- a folder moved, gone, chosen again; the doors
- whether a book, a group or a folder is synced between devices (B1129; what a sync makes
  of it: test_cloud_sync.lua): what is asked, what counts as the reader's pick; the page
  What to Sync
- main.lua's own part, cut from the source and run: the spacing picker, Cancel after
  Automatic X-Ray was turned on, the question about a folder that is gone

Run: lua tests/unit/test_folder_settings.lua  (or lua tests/run_tests.lua --unit)
]]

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
local TestRunner = require("test_runner"):new()
local Recorder = require("ui_recorder")
local function test(name, fn) TestRunner:test(name, fn) end
local function eq(got, want, msg) TestRunner:assertEqual(got, want, msg) end
local function ok(value, msg) TestRunner:assertTrue(value, msg) end

print("Running: test_folder_settings")

-- ------------------------------------------------------------------ stand-ins
-- One Lua process runs every test file: everything replaced here goes back.
local saved = {}
local function stub(name, value)
    saved[#saved + 1] = { name = name, value = package.loaded[name] }
    package.loaded[name] = value
end

local TMP = os.tmpname()
os.remove(TMP)
TMP = TMP .. "_koa_folder_settings"
os.execute('mkdir -p "' .. TMP .. '"')
stub("datastorage", { getSettingsDir = function() return TMP end, getDataDir = function() return TMP end })

-- The disk: books and folders by path; the plugin's per-book files as tables
local files, dirs, stores = {}, {}, {}
local function put(...)
    for _idx, path in ipairs({ ... }) do
        files[path] = true
        local dir = path:match("^(.*)/")
        while dir and dir ~= "" do
            dirs[dir] = true
            dir = dir:match("^(.*)/")
        end
    end
end
local function takeAway(folder)
    for _idx, list in ipairs({ files, dirs }) do
        for path in pairs(list) do
            if path == folder or path:sub(1, #folder + 1) == folder .. "/" then list[path] = nil end
        end
    end
end
stub("libs/libkoreader-lfs", {
    attributes = function(path, what)
        local mode = (files[path] or stores[path]) and "file" or dirs[path] and "directory" or nil
        local real = path:sub(1, #TMP) == TMP and io.open(path)  -- (our own file is a real one)
        if real then
            real:close()
            mode = "file"
        end
        if what == "mode" then return mode end
        return mode and { mode = mode, modification = 1, size = 1 } or nil
    end,
    dir = function(path)
        local names, i = { ".", ".." }, 0
        for _idx, list in ipairs({ files, dirs }) do
            for p in pairs(list) do
                if p:match("^(.*)/[^/]*$") == path then names[#names + 1] = p:match("[^/]*$") end
            end
        end
        return function() i = i + 1; return names[i] end
    end,
})
stub("luasettings", { open = function(_cls, path)
    local data = stores[path] or {}
    return {
        readSetting = function(_ls, key) return data[key] end,
        saveSetting = function(_ls, key, value) data[key] = value end,
        flush = function() stores[path] = data end,
    }
end })
stub("docsettings", {
    getSidecarDir = function(_cls, doc) return doc .. ".sdr" end,
    isHashLocationEnabled = function() return false end,
    open = function() return { readSetting = function() return nil end, saveSetting = function() end, flush = function() end } end,
})
-- One folder under two names, as on Android
local ffiutil = require("ffi/util")
local saved_realpath = ffiutil.realpath
ffiutil.realpath = function(path) return (path:gsub("^/sdcard", "/storage/emulated/0")) end
local saved_grs = rawget(_G, "G_reader_settings")
local reader = {}
_G.G_reader_settings = { readSetting = function(_s, key) return reader[key] end,
    saveSetting = function(_s, key, value) reader[key] = value end, flush = function() end }

for _idx, name in ipairs({ "koassistant.storage.book_store", "koassistant.storage.doc_settings",
    "koassistant.books.folder_settings", "koassistant.books.folder_settings_ui", "koassistant.books.book_groups",
    "koassistant.books.book_groups_ui", "koassistant.books.group_settings", "koassistant.books.book_settings",
    "koassistant.request.privacy_gates", "koassistant.storage.storage_registry",
    "koassistant.books.library_scanner", "koassistant.storage.sync_choice", "koassistant.storage.sync_join",
    "koassistant.storage.book_sync", "koassistant.storage.cloud_sync" }) do
    stub(name, nil)
end
local UIManager = require("ui/uimanager")
local saved_um = {}
for _idx, name in ipairs({ "nextTick", "getTopmostVisibleWidget" }) do saved_um[name] = rawget(UIManager, name) or false end
UIManager.nextTick = function() end
local ui = Recorder.install()
stub("ui/widget/pathchooser", { new = function(_cls, o) return o end })
stub("koassistant.artifacts.action_cache", { get = function() end, getXrayLadder = function() end })

local BookStore = require("koassistant.storage.book_store")
local SafeDocSettings = require("koassistant.storage.doc_settings")
local FolderSettings = require("koassistant.books.folder_settings")
local BookGroups = require("koassistant.books.book_groups")
local BS = require("koassistant.books.book_settings")
local GroupSettings = require("koassistant.books.group_settings")
local FolderUI = require("koassistant.books.folder_settings_ui")
local Gates = require("koassistant.request.privacy_gates")

local DOMAIN, TEXT, SPOILER = BS.KEY_DOMAIN, BS.KEY_TEXT_EXTRACTION, BS.KEY_SPOILER_FREE
local GLOBAL = BookStore.ALL_BOOKS

local groups_mem
local features, plugin
local function fresh(folder_values)
    for _idx, t in ipairs({ files, dirs, stores, reader }) do for k in pairs(t) do t[k] = nil end end
    groups_mem = {}
    BookGroups._setStoreForTests({ readSetting = function(_s, key) return groups_mem[key] end,
        saveSetting = function(_s, key, value) groups_mem[key] = value end, flush = function() end })
    BookStore._resetForTests()
    FolderSettings._setForTests({ folders = folder_values or {} })
    features = { spoiler_free_chat = true }
    plugin = { settings = { readSetting = function() return features end, saveSetting = function() end,
        flush = function() end }, updateConfigFromSettings = function() end }
    for i = #ui.stack, 1, -1 do ui.stack[i] = nil end
    ui.shown = {}
end
local function bookOf(path) return SafeDocSettings.resolve(path) end
local function rowOf(prefix, w)
    for _idx, text in ipairs(ui:texts(w)) do
        for _j, dot in ipairs({ "", "● ", "○ " }) do
            if text:sub(1, #dot + #prefix) == dot .. prefix then return text end
        end
    end
    return nil
end
local function marked(w)
    local out = {}
    for _idx, text in ipairs(ui:texts(w)) do
        if text:find("● ", 1, true) == 1 then out[#out + 1] = (text:gsub("^● ", "")) end
    end
    return table.concat(out, " / ")
end
local function lastNotice()
    local w = ui.shown[#ui.shown]
    return w and w._widget == "ui/widget/notification" and w.text or nil
end

-- ------------------------------------------------------------------ the file
print("\n  [the file]")

test("every kind of value there and back; no copy of the older state stays", function()
    fresh()
    local path = TMP .. "/one.lua"
    local text = 'He said "read it".\nTwo lines, a \\ and 100%.'
    local content = { folders = {
        ["/lib/Papers \"2024\""] = { [DOMAIN] = "science", [TEXT] = false, [SPOILER] = true, spacing = 0.15,
            [BS.KEY_BACKGROUND] = text, [BS.KEY_XRAY_AUTO] = BookStore.globalMarker() },
    }, asked = { ["/lib/Gone"] = true } }
    ok(FolderSettings.writeFile(path, content))
    ok(FolderSettings.writeFile(path, content), "over an existing file")
    local back = FolderSettings.readFile(path)
    local v = back.folders["/lib/Papers \"2024\""]
    eq(v[DOMAIN], "science"); eq(v[TEXT], false); eq(v[SPOILER], true); eq(v.spacing, 0.15)
    eq(v[BS.KEY_BACKGROUND], text)
    ok(BookStore.isGlobalMarker(v[BS.KEY_XRAY_AUTO]))
    eq(back.asked["/lib/Gone"], true)
    local left = 0
    for name in io.popen('ls -a "' .. TMP .. '"'):lines() do if name:find("one.lua", 1, true) then left = left + 1 end end
    eq(left, 1, "no temp file, no .old")
end)

test("what is written is read at the next start; a damaged file reads as none and is said in the log", function()
    fresh()
    FolderSettings._setForTests(nil)
    FolderSettings.set("/lib/Papers", { [DOMAIN] = "science" })
    FolderSettings.reload()
    eq(FolderSettings.get("/lib/Papers", DOMAIN), "science")
    local f = io.open(FolderSettings.filePath(), "w")
    f:write("return { folders = { [")
    f:close()
    FolderSettings.reload()
    eq(#FolderSettings.list(), 0)
    eq(FolderSettings.readFile(TMP .. "/not_there.lua"), nil)
    os.remove(FolderSettings.filePath())
end)

-- ------------------------------------------------------------------ the order
print("\n  [which value counts]")

test("the nearest folder that sets it, then the ones above; a folder named alike is another", function()
    fresh({ ["/lib"] = { [DOMAIN] = "general", [SPOILER] = false }, ["/lib/Papers"] = { [DOMAIN] = "science" } })
    local ds = bookOf("/lib/Papers/2024/a.pdf")
    eq(ds:readSetting(DOMAIN), "science")
    eq(ds:readSetting(SPOILER), false, "a stored Off is a value")
    local _v, layer, folder = ds:lookup(SPOILER)
    eq(layer, "folder"); eq(folder, "/lib")
    eq(bookOf("/lib/Papers 2/a.pdf"):readSetting(DOMAIN), "general")
    eq(bookOf("/other/a.pdf"):readSetting(DOMAIN), nil)
    eq(bookOf("/other/a.pdf"):readSetting(DOMAIN, "none"), "none", "the caller's own default")
    eq(ds:has(DOMAIN), false, "the book itself holds nothing")
end)

test("the book's own value first, then the group it follows; a group that is gone leaves it to the folder", function()
    fresh({ ["/lib/Papers"] = { [DOMAIN] = "science", [SPOILER] = false } })
    local g = BookGroups.create("Course")
    BookGroups.setSetting(g.id, DOMAIN, "history")
    local ds = bookOf("/lib/Papers/a.pdf")
    ds:saveSetting(DOMAIN, BookStore.marker(g.id))
    ds:saveSetting(SPOILER, BookStore.marker(g.id))
    eq(ds:readSetting(DOMAIN), "history")
    eq(BS.layerOf(ds, DOMAIN), "group")
    eq(ds:readSetting(SPOILER), false, "the group does not set this one: the folder does")
    eq(BS.layerOf(ds, SPOILER), "folder")
    BookGroups.remove(g.id)
    eq(ds:readSetting(DOMAIN), "science")
    ds:saveSetting(DOMAIN, "law")
    eq(ds:readSetting(DOMAIN), "law")
    eq(BS.layerOf(ds, DOMAIN), "own")
end)

test("\"Follow global\" of a book, and of a folder inside another, passes the folder by", function()
    fresh({ ["/lib"] = { [DOMAIN] = "general" }, ["/lib/Novels"] = { [DOMAIN] = BookStore.globalMarker() } })
    eq(bookOf("/lib/Novels/a.epub"):readSetting(DOMAIN), nil)
    eq(BS.layerOf(bookOf("/lib/Novels/a.epub"), DOMAIN), nil)
    local ds = bookOf("/lib/b.epub")
    ds:saveSetting(DOMAIN, BookStore.globalMarker())
    eq(ds:readSetting(DOMAIN), nil)
    -- a version without folder settings reads the mark as a group that is gone: the value for all books too
    eq(BookGroups.byId(GLOBAL), nil)
end)

test("a book under its other name (Android) lies in the same folder", function()
    fresh({ ["/storage/emulated/0/Books"] = { [DOMAIN] = "science" } })
    eq(FolderSettings.realOf("/sdcard/Books/"), "/storage/emulated/0/Books")
    eq(bookOf("/sdcard/Books/a.epub"):readSetting(DOMAIN), "science")
end)

test("a folder's Never holds for a book nobody has opened, and beats a provider's Allow", function()
    fresh({ ["/lib/Private"] = { [TEXT] = false } })
    features.enable_text_extraction = true
    features.trusted_providers = { "anthropic" }
    local ctx = Gates.context(features, "anthropic", { path = "/lib/Private/a.epub" })
    local state, layer = Gates.resolve("book_text", ctx)
    eq(state, "never"); eq(layer, "book")
    eq(Gates.allows("book_text", Gates.context(features, "anthropic", { path = "/lib/b.epub" })), true)
end)

test("the memory of which folders a book lies in goes with every change", function()
    fresh()
    local ds = bookOf("/lib/Papers/a.pdf")
    eq(ds:readSetting(DOMAIN), nil)
    FolderSettings.set("/lib", { [DOMAIN] = "general" })
    eq(ds:readSetting(DOMAIN), "general")
    FolderSettings.set("/lib/Papers", { [DOMAIN] = "science" })
    eq(ds:readSetting(DOMAIN), "science")
    FolderSettings.clear("/lib/Papers")
    eq(ds:readSetting(DOMAIN), "general")
    FolderSettings.set("/lib", { [DOMAIN] = FolderSettings.UNSET })
    eq(ds:readSetting(DOMAIN), nil)
    eq(#FolderSettings.list(), 0, "a folder that sets nothing is not listed")
end)

-- ------------------------------------------------------------------ the pickers
print("\n  [the pickers]")

test("a book in such a folder: three things to follow, the folder's marked; what each pick writes", function()
    fresh({ ["/lib/Papers"] = { [SPOILER] = false } })
    local path = "/lib/Papers/a.pdf"
    local ds = bookOf(path)
    local function open() BS.showSpoilerFree({ plugin = plugin, document_path = path, target_override = "book" }) end
    open()
    ok(marked():find("Follow folder Papers (Off)", 1, true), marked())
    ok(rowOf("Follow global (On)"), table.concat(ui:texts(), " | "))
    eq(BS.followGroupLabel(ds, SPOILER, "Off"), "Follow folder Papers (Off)")
    ui:tap("○ Follow global (On)")
    ok(BookStore.isGlobalMarker(ds:readRaw(SPOILER)))
    eq(BS.resolveSpoilerPosture(ds, features).protected, true, "the value for all books counts")
    open()
    ok(marked():find("Follow global (On)", 1, true), marked())
    ui:tap("○ Follow folder Papers (Off)")
    eq(ds:readRaw(SPOILER), nil, "nothing of its own")
    open()
    ui:tap("○ On")
    eq(ds:readRaw(SPOILER), true)
    open()
    ok(marked():find("On", 1, true) and not marked():find("Follow", 1, true), marked())
end)

test("without a folder that sets it, Follow global writes nothing, as before", function()
    fresh()
    local path = "/lib/a.pdf"
    local ds = bookOf(path)
    ds:saveSetting(SPOILER, true)
    BS.showSpoilerFree({ plugin = plugin, document_path = path, target_override = "book" })
    eq(rowOf("Follow folder"), nil)
    ui:tap("○ Follow global (On)")
    eq(ds:readRaw(SPOILER), nil)
end)

test("the words for a book, a group and a folder", function()
    eq(BS.byPlace(nil, "b", "g", "f"), "b"); eq(BS.byPlace("book", "b", "g", "f"), "b")
    eq(BS.byPlace("group", "b", "g", "f"), "g"); eq(BS.byPlace("folder", "b", "g", "f"), "f")
    fresh({ ["/lib"] = { [SPOILER] = false } })
    local function pick(folder)
        BS.showSpoilerFree({ plugin = plugin, scope = "folder", target_override = "book",
            doc_settings = FolderSettings.facade(folder) })
        return ui:top()
    end
    local w = pick("/other")
    ok(ui:has("● Not set (books follow global: On)", w), table.concat(ui:texts(w), " | "))
    w = pick("/lib/Papers")
    ok(ui:has("○ Follow global (On)", w) and ui:has("● Follow folder lib (Off)", w), table.concat(ui:texts(w), " | "))
    ui:tap("○ Follow global (On)", w)
    ok(BookStore.isGlobalMarker(FolderSettings.get("/lib/Papers", SPOILER)))
    eq(FolderSettings.valueFor("/lib/Papers/a.pdf", SPOILER), nil)
end)

test("the Domain of a book: the folder's rows, and None as a pick of its own; the Type beside it in the long press's window", function()
    for _idx, held in ipairs({ { [BS.KEY_TYPE] = "paper" }, { [BS.KEY_RESEARCH] = true } }) do
        held[DOMAIN] = "_none"
        fresh({ ["/lib/Papers"] = held })
        features.selected_domain = "history"
        BS.showDomainPicker({ plugin = plugin, document_path = "/lib/Papers/a.pdf" })
        local texts = table.concat(ui:texts(), " | ")
        ok(texts:find("[For this book] | Global | ○ Follow global (", 1, true) == 1, texts)
        ok(texts:find("● Follow folder Papers (None)", 1, true), texts)
        ok(texts:find("○ None", 1, true) and not texts:find("● None", 1, true), "the folder's None is not the book's own pick")
        ok(not texts:find("Type", 1, true) and not texts:find("Background", 1, true), "the domains alone: " .. texts)
        BS.showLayeredPicker(BS.domainSpecs(), { plugin = plugin, document_path = "/lib/Papers/a.pdf" })
        texts = table.concat(ui:texts(), " | ")
        ok(texts:find("Domain: Follow folder Papers (None) ▾ | Type: Follow folder Papers (Paper) ▾", 1, true), texts)
    end
end)

test("the counts: a book's own settings and the group's, not what a folder gives it", function()
    fresh({ ["/lib/Papers"] = { [SPOILER] = false, [DOMAIN] = "science" } })
    local ds = bookOf("/lib/Papers/a.pdf")
    eq(BS.countCustomized(ds, { SPOILER, DOMAIN }), 0)
    ds:saveSetting(DOMAIN, BookStore.globalMarker())
    eq(BS.countCustomized(ds, { SPOILER, DOMAIN }), 1, "passing the folder by is a pick")
end)

-- The switches of the panels that a book can have its own value of, as a tap finds them
local SWITCHES = {
    { name = "Web Search", spec = BS.webSearchSpec, key = BS.KEY_WEB_SEARCH,
        on = function(ds) return BS.resolveWebSearch(ds, features) end },
    { name = "Text Search", spec = BS.textSearchSpec, key = BS.KEY_TOOLS,
        on = function(ds) return (BS.resolveBookTools(ds, features)) end },
    { name = "Quick Answer", spec = BS.quickAnswerSpec, key = BS.KEY_QUICK_ANSWER,
        on = function(ds) return BS.resolveQuickAnswerDefault(ds, features) end },
    { name = "Spoiler Protection", spec = BS.spoilerSpec, key = SPOILER,
        on = function(ds) return BS.resolveSpoilerPosture(ds, features).protected end },
}

test("a tap on a switch turns over what it shows, where that is kept: the book's own value, else the one for all books", function()
    for _idx, one in ipairs(SWITCHES) do
        fresh()
        local function tap(ds) return BS.turnOver(one.spec(), plugin, ds, one.on(ds)) end
        local function said(ds) return BS.withPlace(one.on(ds) and "On" or "Off", ds, one.key) end
        -- no book open
        local was = one.on(nil)
        eq(tap(nil), true, one.name)
        eq(one.on(nil), not was, one.name .. ": for all books")
        eq(said(nil), was and "Off" or "On", one.name)
        -- a book with nothing of its own: likewise, and it still has nothing
        local ds = bookOf("/lib/a.pdf")
        eq(tap(ds), true)
        eq(one.on(nil), was, one.name .. ": for all books again")
        eq(ds:readRaw(one.key), nil, one.name)
        eq(said(ds), was and "On" or "Off", one.name .. ": nothing beside it")
        -- its own value: turned over there, as often as wanted, and nothing else changes
        ds:saveSetting(one.key, not was)
        eq(said(ds), (was and "Off" or "On") .. " (book)", one.name)
        eq(tap(ds), true)
        eq(said(ds), (was and "On" or "Off") .. " (book)", one.name)
        eq(tap(ds), true)
        eq(ds:readRaw(one.key), not was, one.name)
        eq(one.on(nil), was, one.name .. ": the one for all books stays as it is")
    end
end)

test("a value from the book's group or folder is no tap's to change: nothing is written, and the words say whose it is", function()
    for _idx, one in ipairs(SWITCHES) do
        fresh({ ["/lib/Papers"] = { [one.key] = false } })
        local before = {}
        for k, v in pairs(features) do before[k] = v end
        local function unchanged(what)
            for k, v in pairs(features) do eq(v, before[k], one.name .. ", " .. what .. ": " .. k) end
        end
        local function try(ds) return BS.turnOver(one.spec(), plugin, ds, one.on(ds)) end
        local ds = bookOf("/lib/Papers/a.pdf")
        eq(try(ds), false, one.name)
        eq(ds:readRaw(one.key), nil)
        eq(FolderSettings.get("/lib/Papers", one.key), false)
        unchanged("the folder's")
        eq(BS.withPlace("Off", ds, one.key), "Off (folder)", one.name)
        -- passed by with Follow global: the value for all books again, which a tap changes
        ds:saveSetting(one.key, BookStore.globalMarker())
        eq(BS.withPlace("On", ds, one.key), "On", one.name)
        local was = one.on(ds)
        eq(try(ds), true, one.name)
        eq(one.on(nil), not was)
        ok(BookStore.isGlobalMarker(ds:readRaw(one.key)), one.name .. ": the book still follows it")
        eq(try(ds), true)
        -- its group's
        local g = BookGroups.create("Course")
        BookGroups.addBook(g.id, "/other/b.epub")
        BookGroups.setSetting(g.id, one.key, false)
        ds = bookOf("/other/b.epub")
        ds:saveSetting(one.key, BookStore.marker(g.id))
        for k in pairs(before) do before[k] = nil end
        for k, v in pairs(features) do before[k] = v end
        eq(try(ds), false, one.name)
        ok(BookStore.isMarker(ds:readRaw(one.key)), one.name .. ": the book still follows its group")
        eq(BookGroups.getSetting(g.id, one.key), false, one.name)
        unchanged("the group's")
        eq(BS.withPlace("Off", ds, one.key), "Off (group)", one.name)
    end
end)

test("Spoiler Protection: what follows from the Type or from being finished is no tap's to change either", function()
    fresh()
    local ds = bookOf("/lib/a.pdf")
    local function try() return BS.turnOver(BS.spoilerSpec(), plugin, ds, BS.resolveSpoilerPosture(ds, features).protected) end
    ds:saveSetting(BS.KEY_TYPE, "paper")
    eq(try(), false, "a paper has nothing to spoil")
    eq(features.spoiler_free_chat, true)
    eq(ds:readRaw(SPOILER), nil)
    -- (whatever the book has of its own)
    ds:saveSetting(SPOILER, true)
    eq(try(), false)
    eq(ds:readRaw(SPOILER), true)
    ds:saveSetting(BS.KEY_TYPE, nil)
    eq(try(), true, "without it, its own value")
    eq(ds:readRaw(SPOILER), false)
end)

test("Spoiler Protection of a finished book: On counts where it is the book's own, never what its folder says", function()
    fresh({ ["/lib/Novels"] = { [SPOILER] = true } })
    local path = "/lib/Novels/a.epub"
    local ds = BookStore.wrap({ data = { doc_path = path },
        readSetting = function(_s, key) return key == "summary" and { status = "complete" } or nil end }, path)
    local function now() return BS.resolveSpoilerPosture(ds, features) end
    local function try() return BS.turnOver(BS.spoilerSpec(), plugin, ds, now().protected) end
    eq(ds:readSetting(SPOILER), true, "the folder says On")
    eq(now().protected, false, "that was said of all its books, the unread ones among them")
    eq(now().reason, "finished")
    eq(BS.spoilerRowText(ds, features), "Spoiler protection: Follow folder Novels (On) (off: book finished)")
    ds:saveSetting(SPOILER, true)
    eq(now().protected, true, "On for this book itself")
    eq(now().reason, "book")
    eq(BS.spoilerRowText(ds, features), "Spoiler protection: On")
    eq(try(), true, "and a tap turns it over")
    eq(ds:readRaw(SPOILER), false)
    eq(now().reason, "finished", "then the book is finished again, and nothing more")
    eq(try(), false, "which is no tap's to change")
end)

-- ------------------------------------------------------------------ the folder's own screen
print("\n  [a folder's screen]")

test("the settings object the pickers edit: own, above, taken away, several at once", function()
    fresh({ ["/lib"] = { [DOMAIN] = "general", [SPOILER] = false } })
    local told = {}
    local f = FolderSettings.facade("/lib/Papers", { on_write = function(keys) told[#told + 1] = table.concat(keys, "+") end })
    eq(f:readSetting(DOMAIN), "general"); eq(f:has(DOMAIN), false)
    f:saveSetting(DOMAIN, "science")
    eq(f:readSetting(DOMAIN), "science"); eq(f:has(DOMAIN), true)
    f:saveSetting(DOMAIN, nil)
    eq(f:has(DOMAIN), false); eq(f:readSetting(DOMAIN), "general")
    f:delSetting(DOMAIN)
    f:saveSettings({ a_key = 1, b_key = 2 })
    eq(table.concat(told, " "), DOMAIN .. " " .. DOMAIN .. " a_key+b_key", "each write is told once, a write of nothing not at all")
    eq(FolderSettings.count("/lib/Papers"), 2)
end)

test("the screen: what it sets, what a folder above gives, and Clear", function()
    fresh({ ["/lib"] = { [SPOILER] = false }, ["/lib/Papers"] = { [BS.KEY_TYPE] = "article", [TEXT] = false } })
    local closed = 0
    FolderUI.open("/lib/Papers/", { plugin = plugin, on_close = function() closed = closed + 1 end })
    local w = ui:top()
    ok(w.title:find("Papers: folder settings", 1, true) == 1, w.title)
    ok(ui:has("Type: Article", w), table.concat(ui:texts(w), " | "))
    ok(not ui:has("Research mode", w), "no row of its own any more")
    ok(ui:has("Spoiler protection: Follow folder lib (Off)", w), table.concat(ui:texts(w), " | "))
    ok(ui:has("Domain: not set", w), table.concat(ui:texts(w), " | "))
    ui:tap("Domain: not set", w)
    local texts = table.concat(ui:texts(), " | ")
    ok(ui:top().title == "Domain" and texts:find("[For this folder] | Global | ● Not set (books follow global: ", 1, true) == 1, texts)
    ok(not texts:find("Type", 1, true) and not texts:find("Background", 1, true), "the domains alone: they have rows of their own")
    ui:tap("Close")
    w = ui:top()
    FolderSettings.facade("/lib"):saveSetting(SPOILER, nil)
    ui:tap("Close")
    FolderUI.open("/lib/Papers/", { plugin = plugin, on_close = function() closed = closed + 1 end })
    ok(ui:has("Spoiler protection: not set (off: Type is Article)"), "what its Type does to it: " .. table.concat(ui:texts(), " | "))
    FolderSettings.facade("/lib"):saveSetting(SPOILER, false)
    closed = 0
    w = ui:top()
    ui:tap("Privacy & Data (1 set) ▸", w)
    ok(ui:has("Book text: Never"), table.concat(ui:texts(), " | "))
    ok(ui:top().title:find("Kept on this device", 1, true), ui:top().title)
    ui:tap("Back")
    ui:tap("Clear all folder settings…")
    ui:tap("Clear")
    eq(FolderSettings.count("/lib/Papers"), 0)
    eq(FolderSettings.count("/lib"), 1, "the folder above is left alone")
    ui:tap("Close")
    eq(closed, 1)
end)

test("a group's Apply says which books have another value from their folder", function()
    fresh({ ["/lib/Papers"] = { [SPOILER] = false } })
    put("/lib/Papers/a.pdf", "/lib/b.epub")
    local g = BookGroups.create("Course")
    BookGroups.addBook(g.id, "/lib/Papers/a.pdf")
    BookGroups.addBook(g.id, "/lib/b.epub")
    local later
    UIManager.nextTick = function(_um, fn) later = fn end
    GroupSettings.facade(g.id, { plugin = plugin }):saveSetting(SPOILER, true)
    if later then later() end
    UIManager.nextTick = function() end
    local box = ui:top()
    ok(box and box.text and box.text:find("1 of them have another value from their folder", 1, true),
        tostring(box and box.text))
end)

-- ------------------------------------------------------------------ the doors
print("\n  [the doors]")

test("a book's button names the folder whose settings reach it first", function()
    fresh()
    eq(FolderUI.bookRowLabel("/lib/Papers/2024/a.pdf"), "2024")
    FolderSettings.set("/lib", { [DOMAIN] = "general" })
    eq(FolderUI.bookRowLabel("/lib/Papers/2024/a.pdf"), "lib (1 set)")
    FolderSettings.set("/lib/Papers", { [DOMAIN] = "science", [SPOILER] = false })
    eq(FolderUI.bookRowLabel("/lib/Papers/2024/a.pdf"), "Papers (2 set)")
    eq(FolderUI.rowLabel("/lib/Papers/"), "Folder Settings (2)")
    eq(FolderUI.rowLabel("/lib/Papers/2024"), "Folder Settings")
end)

test("its tap: the one folder at once, or which one when a folder above holds settings", function()
    fresh()
    local back = 0
    local opts = { plugin = plugin, on_close = function() back = back + 1 end }
    FolderUI.showForBook("/lib/Papers/a.pdf", opts)
    ok(ui:top().title:find("Papers: folder settings", 1, true) == 1, ui:top().title)
    ui:tap("Close")
    eq(back, 1)
    FolderSettings.set("/lib", { [DOMAIN] = "general" })
    FolderUI.showForBook("/lib/Papers/a.pdf", opts)
    eq(table.concat(ui:texts(), " | "), "Papers | lib (1 set) | Close")
    ui:tapOutside()
    eq(back, 2, "a tap outside comes back too")
    FolderUI.showForBook("/lib/Papers/a.pdf", opts)
    ui:tap("lib (1 set)")
    ok(ui:top().title:find("lib: folder settings", 1, true) == 1, ui:top().title)
end)

test("the list: by name, two of one name told apart, one that is not there; a new one is chosen", function()
    fresh({ ["/lib/2024"] = { [DOMAIN] = "a" }, ["/scans/2024"] = { [DOMAIN] = "b", [SPOILER] = true },
        ["/lib/Papers"] = { [DOMAIN] = "c" } })
    put("/lib/2024/a.pdf", "/scans/2024/b.pdf", "/lib/Novels/c.epub")
    local closed = 0
    FolderUI.showList({ plugin = plugin, on_close = function() closed = closed + 1 end })
    eq(table.concat(ui:texts(), " | "),
        "lib/2024 (1 set) | scans/2024 (2 set) | Papers (not there now) | Choose a folder… | Close")
    ui:tap("Choose a folder…")
    local chooser = ui:top()
    UIManager:close(chooser)
    chooser.onConfirm("/lib/Novels")
    ok(ui:top().title:find("Novels: folder settings", 1, true) == 1, ui:top().title)
    ui:tap("Close")
    ok(ui:has("Choose a folder…"), "back to the list")
    ui:tap("Close")
    eq(closed, 1)
end)

-- ------------------------------------------------------------------ a folder moved or gone
print("\n  [a folder moved, or gone]")

test("moved in KOReader: its settings and those of the folders in it go along; the new place's own stay", function()
    fresh({ ["/lib/Papers"] = { [DOMAIN] = "science" }, ["/lib/Papers/2024"] = { [SPOILER] = false },
        ["/lib/Papers 2"] = { [DOMAIN] = "law" }, ["/lib/Articles"] = { [DOMAIN] = "history" } })
    eq(FolderSettings.updateForFolderMove("/lib/Papers", "/lib/Articles"), 2)
    eq(FolderSettings.get("/lib/Articles", DOMAIN), "history")
    eq(FolderSettings.get("/lib/Articles/2024", SPOILER), false)
    eq(FolderSettings.get("/lib/Papers 2", DOMAIN), "law")
    eq(FolderSettings.count("/lib/Papers"), 0)
end)

test("gone: named once while the folder it lay in is there, never with a card that is out", function()
    fresh({ ["/lib/Papers"] = { [DOMAIN] = "science" }, ["/card/Books"] = { [DOMAIN] = "law" } })
    put("/lib/a.epub")
    dirs["/card"] = true  -- the empty place of a card that is out
    eq(FolderSettings.takeGone(), "/lib/Papers")
    eq(FolderSettings.takeGone(), nil, "asked once")
    put("/lib/Papers/b.pdf")
    eq(FolderSettings.takeGone(), nil, "it is back")
    takeAway("/lib/Papers")
    eq(FolderSettings.takeGone(), "/lib/Papers", "and may be named again")
end)

test("chosen again: the settings go there, and all the plugin keeps by path when its books lie there", function()
    fresh({ ["/lib/Papers"] = { [DOMAIN] = "science" } })
    put("/lib/Articles/a.pdf")
    local Registry = require("koassistant.storage.storage_registry")
    local real, followed = Registry.followFolderMove, nil
    Registry.followFolderMove = function(old, new)
        followed = old .. " > " .. new
        return FolderSettings.updateForFolderMove(old, new), false
    end
    local function chooseArticles()
        ui:tap("Choose where it is…")
        local chooser = ui:top()
        eq(chooser.path, "/lib", "it opens where the folder lay")
        UIManager:close(chooser)
        chooser.onConfirm("/lib/Articles")
    end
    local done = 0
    FolderUI.askGone("/lib/Papers", { plugin = plugin }, function() done = done + 1 end)
    ok(ui:top().title:find('The folder "Papers" is not there now', 1, true), ui:top().title)
    chooseArticles()
    eq(followed, nil, "no book the plugin knows lies there: the settings alone")
    eq(FolderSettings.get("/lib/Articles", DOMAIN), "science")
    eq(lastNotice(), 'The settings of "Papers" count for "Articles" now.')
    eq(done, 1)
    -- once more, with a chat about one of its books
    FolderSettings._setForTests({ folders = { ["/lib/Papers"] = { [DOMAIN] = "science" } } })
    reader.koassistant_chat_index = { ["/lib/Papers/a.pdf"] = { count = 1 } }
    FolderUI.askGone("/lib/Papers", { plugin = plugin }, function() done = done + 1 end)
    chooseArticles()
    Registry.followFolderMove = real
    eq(followed, "/lib/Papers > /lib/Articles")
    eq(FolderSettings.get("/lib/Articles", DOMAIN), "science")
end)

test("Cancel in the chooser comes back to the question; Remove takes them away; asked by itself it can wait", function()
    fresh({ ["/lib/Papers"] = { [DOMAIN] = "science" } })
    dirs["/lib"] = true
    FolderUI.askGone("/lib/Papers", { plugin = plugin, asked = true })
    ok(not ui:top().title:find("card", 1, true), "the look has ruled a card out")
    ui:tap("Choose where it is…")
    local chooser = ui:top()
    UIManager:close(chooser)
    chooser.close_callback()
    ok(ui:has("Not now"), table.concat(ui:texts(), " | "))
    ui:tap("Not now")
    eq(FolderSettings.count("/lib/Papers"), 1)
    FolderUI.askGone("/lib/Papers", { plugin = plugin })
    ui:tap("Remove its settings")
    eq(FolderSettings.count("/lib/Papers"), 0)
end)

-- ------------------------------------------------------------------ what is synced
print("\n  [what is synced between devices]")

local BookSync = require("koassistant.storage.book_sync")
local CloudSync = require("koassistant.storage.cloud_sync")
local SyncChoice = require("koassistant.storage.sync_choice")
local SYNC = BS.KEY_SYNC
BookSync.saveDevice = function() end
stub("document/documentregistry", { hasProvider = function(_r, path) return path:find("%.%a+$") ~= nil end })
stub("ffi/sha2", { md5 = function(s)
    local a = 7
    for i = 1, #s do a = (a * 31 + s:byte(i)) % 4294967291 end
    return ("%08x"):format(a):rep(4)
end })

-- Books and folders as given; the device syncs unless `folder` is false
local function syncing(folder, mode)
    fresh()
    BookSync.forgetDevice()
    local device = BookSync.device()
    device.folder = folder ~= false and { epoch = "e" } or nil
    device.choice = { mode = mode }
    put("/lib/a.epub", "/lib/Papers/b.pdf", "/lib/Papers/2024/c.pdf")
    UIManager.nextTick = function(_um, fn) fn() end
end
local function confirm()
    local w = ui:top()
    return w and w._widget == "ui/widget/confirmbox" and w or nil
end
-- KOReader's question closes itself at a tap
local function answer(text)
    local w = confirm()
    UIManager:close(w)
    ui:tap(text, w)
end
-- What the next sync hears of as the reader's pick
local function wordFor(path) return tostring((SyncChoice.wordOf(path))) end
local function picked()
    local out = {}
    for _idx, path in ipairs({ "/lib/a.epub", "/lib/Papers/b.pdf", "/lib/Papers/2024/c.pdf" }) do
        local _word, is_picked = SyncChoice.wordOf(path)
        if is_picked then out[#out + 1] = path:match("([^/]+)%.%w+$") end
    end
    return table.concat(out, " ")
end
local function pickerOf(path, scope, place)
    BS.showSyncPicker({ plugin = plugin, document_path = path, scope = scope, doc_settings = place })
    return ui:top()
end

-- The page What to Sync, its list as rows: "Chats: On | Books | ..."
local shown_page
stub("koassistant.ui.list_rows", { page = function(o)
    shown_page = o
    function o:switchItemTable(_title, items) self.items = items end
    return o
end })
local picker_of_books
stub("koassistant.ui.book_picker", { show = function(_p, o) picker_of_books = o end })
stub("koassistant.ui.sync_page", nil)
stub("apps/filemanager/filemanagerutil", { abbreviate = function(path) return path end })
local SyncPage = require("koassistant.ui.sync_page")
local function pageRows(o)
    local out = {}
    for _idx, item in ipairs((o or shown_page).items) do
        out[#out + 1] = item.text .. (item.list_row.right and ": " .. item.list_row.right or "")
    end
    return table.concat(out, " | ")
end
local function tapRow(text, o)
    for _idx, item in ipairs((o or shown_page).items) do
        if item.text == text then return item.callback() end
    end
    error("no row " .. text .. " in: " .. pageRows(o), 2)
end

test("a book: what takes it out of the sync is asked first, what does not is not", function()
    syncing()
    local path = "/lib/a.epub"
    local ds = bookOf(path)
    pickerOf(path)
    eq(marked(), "Follow global (On)")
    ui:tap("○ Off")
    ok(confirm() and confirm().text:find("Stop syncing this book?", 1, true) == 1, "asked")
    ok(confirm().text:find("What was synced stays on your devices and is deleted in the cloud folder at the next sync. This applies to all your devices.", 1, true), confirm().text)
    eq(ds:readRaw(SYNC), nil, "nothing is written before the answer")
    eq(picked(), "", "nor told")
    answer("Stop Syncing")
    eq(ds:readRaw(SYNC), false); eq(picked() .. " " .. wordFor(path), "a false")
    for _idx, row in ipairs({ "○ On", "○ Follow global (On)" }) do
        BookSync.device().choice.picked = nil
        ds:saveSetting(SYNC, false)
        pickerOf(path)
        eq(marked(), "Off")
        ui:tap(row)
        eq(confirm(), nil, "back into the sync: nothing to ask")
        eq(ds:readRaw(SYNC), row == "○ On" and true or nil)
        eq(picked() .. " " .. wordFor(path), row == "○ On" and "a true" or "a nil", "a value taken away is a pick too")
    end
end)

test("only chosen books are synced: Follow global takes one out and asks; without a cloud folder nothing asks", function()
    syncing(nil, "chosen")
    local ds = bookOf("/lib/a.epub")
    ds:saveSetting(SYNC, true)
    pickerOf("/lib/a.epub")
    ok(rowOf("Follow global (Off)"), table.concat(ui:texts(), " | "))
    ui:tap("○ Follow global (Off)")
    ok(confirm(), "asked")
    answer("Cancel")
    eq(ds:readRaw(SYNC), true)
    pickerOf("/lib/Papers/b.pdf")
    ui:tap("○ Off")
    eq(confirm(), nil, "it was not synced")
    eq(bookOf("/lib/Papers/b.pdf"):readRaw(SYNC), false)
    syncing(false)
    pickerOf("/lib/a.epub")
    ui:tap("○ Off")
    eq(confirm(), nil)
    eq(bookOf("/lib/a.epub"):readRaw(SYNC), false)
end)

test("a folder: asked about its books, told as picked with all that lies in it, taken away as well", function()
    syncing()
    FolderUI.open("/lib/Papers", { plugin = plugin })
    ui:tap("Privacy & Data ▸")
    ui:tap("Sync between devices: not set")
    eq(marked(), "Not set (books follow global: On)")
    ui:tap("○ Off")
    ok(confirm() and confirm().text:find("Stop syncing the books in this folder?", 1, true) == 1, "asked")
    eq(FolderSettings.get("/lib/Papers", SYNC), nil)
    answer("Stop Syncing")
    eq(FolderSettings.get("/lib/Papers", SYNC), false)
    eq(picked(), "b c")
    ok(ui:has("Sync between devices: Off"), table.concat(ui:texts(), " | "))
    BookSync.device().choice.picked = nil
    ui:tap("Back")
    ui:tap("Clear all folder settings…")
    answer("Clear")
    eq(FolderSettings.count("/lib/Papers"), 0)
    eq(picked(), "b c", "cleared by the reader")
end)

test("a folder that is off: books that stay on by another setting are counted, a cleared one says what follows", function()
    syncing()
    put("/lib/Papers/2024/d.pdf")
    BookSync.books = function() return { "/lib/a.epub", "/lib/Papers/b.pdf", "/lib/Papers/2024/c.pdf", "/lib/Papers/2024/d.pdf" } end
    local g = BookGroups.create("Course")
    BookGroups.addBook(g.id, "/lib/Papers/2024/c.pdf")
    GroupSettings.setSync(g.id, true, { plugin = plugin })
    SyncChoice.say({ "/lib/a.epub", "/lib/Papers/b.pdf" }, true)
    FolderSettings.set("/lib/Papers/2024", { [SYNC] = true })
    local facade = FolderSettings.facade("/lib/Papers", { on_write = function(keys)
        GroupSettings.afterApply({ plugin = plugin }, keys, nil, "/lib/Papers")
    end })
    pickerOf(nil, "folder", facade)
    ui:tap("○ Off")
    ok(confirm().text:find("Books in it that stay on by another setting (their own, their group's or a subfolder's): 3.", 1, true),
        confirm().text)
    answer("Stop Syncing")
    eq(picked(), "a b c")
    SyncPage.show(plugin)
    tapRow("Turn Off for a Book, Group or Folder…")
    ui:tap("Folder…")
    local chooser = ui:top()
    UIManager:close(chooser)
    chooser.onConfirm("/lib/Papers")
    ok(confirm().text:find("Stop syncing the books in the folder Papers?", 1, true) == 1
        and confirm().text:find("Books in it that stay on by another setting", 1, true), "the page's question too: " .. confirm().text)
    answer("Cancel")
    for _idx, mode in ipairs({ "all", "chosen" }) do
        BookSync.device().choice.mode = mode == "chosen" and mode or nil
        for _j, value in ipairs({ false, true }) do
            facade:saveSetting(SYNC, value)
            FolderUI.open("/lib/Papers", { plugin = plugin })
            ui:tap("Clear all folder settings…")
            local text = confirm().text
            eq(text:find("are uploaded to your cloud folder at the next sync", 1, true) ~= nil, not value and mode == "all", text)
            eq(text:find("is deleted in the cloud folder at the next sync", 1, true) ~= nil, value and mode == "chosen", text)
            answer("Cancel")
            ui:tap("Privacy & Data (1 set) ▸")
            ok(ui:top().title:find("Kept on this device: the same folder on another one does not have them. Only Sync between devices applies to all your devices.", 1, true),
                ui:top().title)
        end
    end
end)

test("a group turned off: one question before anything is saved; a book that leaves it, or a group that goes, is no pick", function()
    syncing()
    local g = BookGroups.create("Course")
    BookGroups.addBook(g.id, "/lib/a.epub")
    BookGroups.addBook(g.id, "/lib/Papers/b.pdf")
    bookOf("/lib/a.epub"):saveSetting(SYNC, true)
    local host = { plugin = plugin }
    pickerOf(nil, "group", GroupSettings.facade(g.id, host))
    ui:tap("○ Off")
    ok(confirm() and confirm().text:find("Stop syncing the books in the group Course?", 1, true) == 1, confirm() and confirm().text)
    ok(confirm().text:find("deleted in the cloud folder at the next sync", 1, true), confirm().text)
    ok(confirm().text:find("Books with their own setting (On), which this replaces: 1.", 1, true), confirm().text)
    answer("Cancel")
    eq(tostring(BookGroups.getSetting(g.id, SYNC)) .. " " .. tostring(bookOf("/lib/a.epub"):readRaw(SYNC)), "nil true")
    eq(picked(), "", "nothing is saved, nor told")
    pickerOf(nil, "group", GroupSettings.facade(g.id, host))
    ui:tap("○ Off")
    answer("Stop Syncing")
    eq(confirm(), nil, "one question")
    eq(tostring(bookOf("/lib/a.epub"):readSetting(SYNC)) .. " " .. tostring(bookOf("/lib/Papers/b.pdf"):readSetting(SYNC)), "false false")
    eq(picked() .. " " .. wordFor("/lib/a.epub"), "a b false")
    eq(#GroupSettings.outOfSync(g.id), 0)
    -- the books follow it now: on again is done at once, and Cancel at the next Off keeps them on
    pickerOf(nil, "group", GroupSettings.facade(g.id, host))
    ui:tap("○ On")
    eq(lastNotice(), "Applied to 2 book(s).")
    eq(bookOf("/lib/a.epub"):readSetting(SYNC), true)
    pickerOf(nil, "group", GroupSettings.facade(g.id, host))
    ui:tap("○ Off")
    ok(not confirm().text:find("own setting", 1, true), confirm().text)
    answer("Cancel")
    eq(tostring(BookGroups.getSetting(g.id, SYNC)) .. " " .. tostring(bookOf("/lib/a.epub"):readSetting(SYNC)), "true true")
    -- without a cloud folder there is nothing to ask
    BookSync.device().folder = nil
    pickerOf(nil, "group", GroupSettings.facade(g.id, host))
    ui:tap("○ Off")
    eq(confirm(), nil)
    eq(bookOf("/lib/a.epub"):readSetting(SYNC), false)
    bookOf("/lib/a.epub"):saveSetting(SYNC, false)
    GroupSettings.setSync(g.id, true, host)
    eq(confirm(), nil)
    GroupSettings.setSync(g.id, false, host)
    BookSync.device().folder = { epoch = "e" }
    -- a book that joins, asked about
    BookGroups.addBook(g.id, "/lib/Papers/2024/c.pdf")
    GroupSettings.offerJoin(g.id, { "/lib/Papers/2024/c.pdf" }, host)
    ok(confirm().text:find("They are no longer synced then: what was synced stays on your devices and is deleted in the cloud folder", 1, true),
        confirm().text)
    answer("Keep their own")
    BookGroups.removeBook(g.id, "/lib/Papers/2024/c.pdf")
    BookSync.device().choice.picked = nil
    GroupSettings.onLeave(g.id, "/lib/a.epub")
    eq(bookOf("/lib/a.epub"):readSetting(SYNC), nil)
    eq(picked(), "", "it left: nobody asked for it to be synced")
    pickerOf(nil, "group", GroupSettings.facade(g.id, host))
    ui:tap(rowOf("Not set"))
    eq(bookOf("/lib/Papers/b.pdf"):readSetting(SYNC), nil)
    eq(picked() .. " " .. wordFor("/lib/Papers/b.pdf"), "b nil", "the group's answer taken away by the reader")
    BookSync.device().choice.picked = nil
    GroupSettings.apply(g.id, { SYNC }, { "/lib/Papers/b.pdf" }, host)
    BookSync.device().choice.picked = nil
    GroupSettings.onRemoved(g.id, { "/lib/Papers/b.pdf" })
    eq(picked(), "")
end)

test("a group turned on: a book that is off by itself stays off, by whatever door; new books take what the group says", function()
    syncing(nil, "chosen")
    local g = BookGroups.create("Course")
    local all = { "/lib/a.epub", "/lib/Papers/b.pdf", "/lib/Papers/2024/c.pdf" }
    for _idx, path in ipairs(all) do BookGroups.addBook(g.id, path) end
    local own, host = bookOf(all[1]), { plugin = plugin }
    own:saveSetting(SYNC, false)
    FolderSettings.set("/lib/Papers/2024", { [SYNC] = false })
    local function said()
        local out = {}
        for i, path in ipairs(all) do out[i] = tostring(bookOf(path):readSetting(SYNC)) end
        return table.concat(out, " ") .. " " .. tostring(own:readRaw(SYNC))
    end
    pickerOf(nil, "group", GroupSettings.facade(g.id, host))
    ui:tap("○ On")
    for _idx, line in ipairs({ "Sync the books in the group Course?",
            "These are uploaded to your cloud folder at the next sync: Chats, Saved Results. This applies to all your devices.",
            "Books that are off by their own setting, and stay off: 1.",
            "Books in a folder that is off: 1. The group's setting comes first, so they are synced." }) do
        ok(confirm().text:find(line, 1, true), line .. " in: " .. confirm().text)
    end
    ok(not confirm().text:find("join by themselves", 1, true), confirm().text)
    answer("Cancel")
    eq(tostring(BookGroups.getSetting(g.id, SYNC)) .. " " .. picked(), "nil ")
    pickerOf(nil, "group", GroupSettings.facade(g.id, host))
    ui:tap("○ On")
    answer("Sync")
    eq(said(), "false true true false")
    eq(lastNotice(), "Applied to 2 book(s).")
    eq(#GroupSettings.outOfSync(g.id), 0, "it is as the reader wants it, not out of step")
    -- the group's other settings written again, and a book that joins
    BookGroups.setSetting(g.id, DOMAIN, "science")
    GroupSettings.show({ group_id = g.id, plugin = plugin })
    ui:tap(rowOf("Re-apply to all"))
    ok(confirm().text:find("Books that have Sync between devices turned off themselves stay off.", 1, true), confirm().text)
    answer("Apply")
    eq(said() .. " " .. own:readSetting(DOMAIN), "false true true false science")
    GroupSettings.offerJoin(g.id, { all[1] }, host)
    ok(confirm().text:find("Books that have Sync between devices turned off themselves stay off.", 1, true), confirm().text)
    answer("Apply")
    eq(said(), "false true true false")
    GroupSettings.offerJoin(g.id, { all[2] }, host)
    ok(not confirm().text:find("stay off", 1, true), confirm().text)
    answer("Keep their own")
    -- off by another group it follows: likewise
    local other = BookGroups.create("Other")
    BookGroups.addBook(other.id, all[2])
    GroupSettings.setSync(other.id, false, host)
    answer("Stop Syncing")
    eq(said(), "false false true false")
    GroupSettings.apply(g.id, { SYNC }, nil, host)
    eq(said(), "false false true false")
    -- the reader turns the book itself on, then it goes along with its group
    own:saveSetting(SYNC, true)
    GroupSettings.apply(g.id, { SYNC }, { all[1] }, host)
    ok(BookStore.isMarker(own:readRaw(SYNC)))
    -- the group's clearing says what follows
    GroupSettings.show({ group_id = g.id, plugin = plugin })
    ui:tap("Clear all group settings…")
    ok(confirm().text:find("deleted in the cloud folder at the next sync", 1, true), confirm().text)
    answer("Cancel")
    BookGroups.byId(g.id).follow = { folder = "/lib" }
    ok(GroupSettings.joinNote(g.id):find("New books also take what this group allows to be sent.", 1, true),
        tostring(GroupSettings.joinNote(g.id)))
    GroupSettings.setSync(g.id, true, host)
    ok(confirm().text:find("Books that join by themselves later take it too.", 1, true), confirm().text)
    answer("Cancel")
    BookSync.device().choice.picked = nil
    GroupSettings.joinQuietly(g.id, { all[3] }, host)
    eq(picked(), "", "it had it")
    bookOf(all[3]):delSetting(SYNC)
    GroupSettings.joinQuietly(g.id, { all[3] }, host)
    eq(picked(), "", "off by its folder: nobody is there to ask")
    FolderSettings.clear("/lib/Papers/2024")
    GroupSettings.joinQuietly(g.id, { all[3] }, host)
    eq(picked(), "c")
end)

test("a book's reset: a pick where the book held an answer, said in its question", function()
    syncing()
    local ds = bookOf("/lib/a.epub")
    ds:saveSetting(DOMAIN, "science")
    BS.resetBook(ds)
    eq(picked(), "")
    ds:saveSetting(SYNC, false)
    BS.resetBook(ds)
    eq(ds:readRaw(SYNC), nil)
    eq(picked() .. " " .. wordFor("/lib/a.epub"), "a nil")
end)

test("the books the other devices have to hear of: those given an answer, and all in a folder with one", function()
    syncing()
    eq(#SyncChoice.answered(), 0)
    SyncChoice.say({ "/lib/a.epub" }, false)
    FolderSettings.set("/lib/Papers", { [SYNC] = false })
    FolderSettings.set("/lib", { [DOMAIN] = "science" })
    FolderSettings.set("/lib/Gone", { [SYNC] = true })
    local out = SyncChoice.answered()
    table.sort(out)
    eq(table.concat(out, " "), "/lib/Papers/2024/c.pdf /lib/Papers/b.pdf /lib/a.epub", "never opened ones too")
    -- the reader takes the folder's answer back: until a sync is through they have to hear that too
    FolderUI.open("/lib/Papers", { plugin = plugin })
    ui:tap("Privacy & Data (1 set) ▸")
    ui:tap("Sync between devices: Off")
    ui:tap("○ Not set (books follow global: On)")
    eq(FolderSettings.get("/lib/Papers", SYNC), nil)
    eq(#SyncChoice.answered(), 3)
    SyncChoice.settled(BookSync.device().choice_changed)
    eq(table.concat(SyncChoice.answered(), " "), "/lib/a.epub")
end)

test("what has its own answer: folders, groups, books, and a book that is as all others in a folder that is not", function()
    syncing()
    SyncChoice.say({ "/lib/a.epub" }, false)
    FolderSettings.set("/lib/Papers", { [SYNC] = false })
    SyncChoice.say({ "/lib/Papers/b.pdf" }, BookStore.globalMarker())
    BookGroups.setSetting(BookGroups.create("Course").id, SYNC, true)
    BookGroups.create("Other")
    local function own()
        local out = {}
        for _idx, one in ipairs(SyncChoice.own()) do
            out[#out + 1] = one.kind .. " " .. (one.path or one.group.name) .. "=" .. tostring(one.value)
        end
        table.sort(out)
        return table.concat(out, ", ")
    end
    eq(own(), "book /lib/Papers/b.pdf=true, book /lib/a.epub=false, folder /lib/Papers=false, group Course=true")
    BookSync.device().choice.mode = "chosen"
    ok(own():find("b.pdf=false", 1, true), own())
    SyncChoice.reset()
    eq(SyncChoice.picked("mode"), nil)
    ok(own():find("a.epub=false", 1, true), "a fresh start leaves a book its answer: " .. own())
    -- on a device where nothing was ever picked it writes nothing
    local was, writes = BookSync.saveDevice, 0
    BookSync.saveDevice = function() writes = writes + 1 end
    BookSync.device().choice, BookSync.device().choice_changed = nil, nil
    SyncChoice.reset()
    eq(writes, 0)
    SyncChoice.pick("chats", false)
    SyncChoice.reset()
    BookSync.saveDevice = was
    eq(writes .. " " .. tostring(SyncChoice.picked("chats")), "2 nil")
end)

test("a folder that was renamed on a computer and is found again: the next sync looks at its books", function()
    syncing()
    FolderSettings.set("/lib/Gone", { [SYNC] = false })
    FolderUI.askGone("/lib/Gone", { plugin = plugin }, function() end)
    ui:tap("Choose where it is…")
    local chooser = ui:top()
    UIManager:close(chooser)
    chooser.onConfirm("/lib/Papers")
    eq(FolderSettings.get("/lib/Papers", SYNC), false)
    eq(picked(), "b c")
end)

test("whose pick it was: the folder's, for all that lies in it and nothing beside it, until a whole sync is through", function()
    syncing()
    SyncChoice.changed(nil, "/lib/Papers/2024")
    eq(picked(), "c")
    local mark = BookSync.device().choice_changed
    SyncChoice.changed({ "/lib/a.epub" })
    SyncChoice.settled(mark)
    eq(picked(), "a c", "something was picked while it ran: the next sync does it")
    SyncChoice.settled(BookSync.device().choice_changed)
    eq(picked(), ""); eq(BookSync.device().choice_changed, nil)
end)

test("what was picked is the word, whatever comes over the book's settings before the next sync", function()
    syncing()
    local path = "/lib/Papers/b.pdf"
    SyncChoice.say({ path }, false)
    bookOf(path):saveSetting(SYNC, true)  -- (a file sync's older copy)
    eq(wordFor(path) .. " " .. tostring(SyncChoice.saidOf(path)), "false true")
    -- the folder's own is picked later: the book has nothing of its own by then
    SyncChoice.say({ path }, nil)
    eq(wordFor(path), "nil")
    FolderSettings.set("/lib/Papers", { [SYNC] = false })
    SyncChoice.changed(nil, "/lib/Papers")
    eq(wordFor(path) .. " " .. picked(), "false b c")
end)

test("the rows that open the picker: once this device syncs, or where something was picked", function()
    syncing(false)
    local ds = bookOf("/lib/a.epub")
    eq(BS.showsSync(ds), false); eq(BS.showsSync(nil), false)
    ds:saveSetting(SYNC, false)
    eq(BS.showsSync(ds), true); eq(BS.showsSync(nil), false)
    syncing()
    eq(BS.showsSync(bookOf("/lib/a.epub")), true); eq(BS.showsSync(nil), true)
    eq(BS.syncValue(bookOf("/lib/a.epub")), "Follow global (On)")
    pickerOf("/lib/a.epub")
    ok(ui:top().title:find("for your other devices: Chats, Saved Results. The choice", 1, true), "what goes: " .. ui:top().title)
    ok(not ui:top().title:find("Turned off for all books", 1, true), "that notebooks are off as shipped is no news: " .. ui:top().title)
    BookSync.device().choice.chats, BookSync.device().choice.notebooks = false, true
    pickerOf("/lib/a.epub")
    ok(ui:top().title:find("for your other devices: Saved Results, Notebooks. The choice", 1, true), ui:top().title)
    ok(ui:top().title:find("Turned off for all books under What to Sync: Chats", 1, true), ui:top().title)
end)

test("the page: a row says what is; what is on asks before it goes off; what is shipped is stored as nothing", function()
    syncing()
    SyncPage.show(plugin)
    eq(pageRows(), "Chats: On | Saved Results: On | Notebooks: Off | Books | Which Books: All | General Chats: On | Library Chats: On"
        .. " | With Their Own Setting | Turn Off for a Book, Group or Folder… | How This Works…")
    tapRow("Saved Results")
    ok(confirm().text:find("They stay on your devices and are deleted in the cloud folder at the next sync. This applies to all your devices.", 1, true),
        confirm().text)
    answer("Cancel")
    eq(SyncChoice.picked("results"), nil)
    tapRow("Saved Results")
    answer("Stop Syncing")
    eq(SyncChoice.picked("results"), false)
    ok(pageRows():find("Saved Results: Off", 1, true), pageRows())
    tapRow("Saved Results")
    eq(confirm(), nil, "back on: nothing to ask")
    eq(SyncChoice.picked("results"), nil)
    -- a kind that is off as shipped: once it was on, its "off" is a word of its own (an
    -- upload that got lost would turn it on again)
    tapRow("Notebooks")
    eq(confirm(), nil)
    eq(SyncChoice.picked("notebooks"), true)
    ok(pageRows():find("Notebooks: On", 1, true), pageRows())
    tapRow("Notebooks")
    ok(confirm().text:find("Stop syncing notebooks?", 1, true) == 1, confirm().text)
    answer("Stop Syncing")
    eq(SyncChoice.picked("notebooks"), false)
    ok(pageRows():find("Notebooks: Off", 1, true), pageRows())
    tapRow("Which Books")
    ok(confirm().text:find("Sync only the books you choose?", 1, true) == 1 and confirm().text:find("of all other books", 1, true), confirm().text)
    answer("Only Chosen Books")
    eq(SyncChoice.picked("mode"), "chosen")
    ok(pageRows():find("Which Books: Only chosen ones | General Chats: Off | Library Chats: Off", 1, true), pageRows())
    ok(pageRows():find("Turn On for a Book, Group or Folder…", 1, true), pageRows())
    tapRow("General Chats")
    eq(confirm(), nil)
    eq(SyncChoice.picked("general"), true)
    tapRow("General Chats")
    answer("Stop Syncing")
    eq(SyncChoice.picked("general"), nil)
    tapRow("Which Books")
    ok(confirm().text:find("Sync all books?", 1, true) == 1, confirm().text)
    answer("Sync All Books")
    eq(SyncChoice.picked("mode"), nil)
end)

test("one more on the page: books, a group, a folder; each is asked about once and listed, and its row opens its picker", function()
    syncing()
    local reads, writes = {}, 0
    CloudSync.nameOfBook = function(path)
        reads[path] = (reads[path] or 0) + 1
        return path:match("([^/]+)%.%w+$"), "Ann"
    end
    BookSync.saveDevice = function() writes = writes + 1 end
    SyncPage.show(plugin)
    local add = "Turn Off for a Book, Group or Folder…"
    tapRow(add)
    eq(table.concat(ui:texts(), " | "), "Books… | Folder… | Cancel", "no group with books: no row for one")
    ui:tap("Books…")
    picker_of_books.on_confirm({ ["/lib/a.epub"] = true, ["/lib/Papers/b.pdf"] = true })
    ok(confirm().text:find("Stop syncing these 2 books?", 1, true) == 1, confirm().text)
    eq(bookOf("/lib/a.epub"):readSetting(SYNC), nil)
    answer("Stop Syncing")
    eq(picked(), "a b")
    eq(writes, 1, "the device's own file is written once for all of them")
    ok(pageRows():find("With Their Own Setting | a: Off | b: Off | ", 1, true), pageRows())
    local g = BookGroups.create("Course")
    BookGroups.addBook(g.id, "/lib/a.epub")
    BookGroups.addBook(g.id, "/lib/Papers/2024/c.pdf")
    tapRow(add)
    ui:tap("Group…")
    ok(confirm().text:find("Stop syncing the books in the group Course?", 1, true) == 1, "the only one there is: " .. confirm().text)
    answer("Cancel")
    eq(BookGroups.getSetting(g.id, SYNC), nil)
    ok(not pageRows():find("Course", 1, true), pageRows())
    tapRow(add)
    ui:tap("Group…")
    answer("Stop Syncing")
    ok(BookStore.isMarker(bookOf("/lib/a.epub"):readRaw(SYNC)), "the book follows its group")
    eq(confirm(), nil, "one question, not the group's own as well")
    ok(pageRows():find("Course: Off", 1, true), pageRows())
    BookSync.device().choice.picked = nil
    tapRow(add)
    ui:tap("Folder…")
    local chooser = ui:top()
    UIManager:close(chooser)
    chooser.onConfirm("/lib/Papers")
    answer("Stop Syncing")
    eq(FolderSettings.get("/lib/Papers", SYNC), false)
    eq(picked(), "b c")
    ok(pageRows():find("With Their Own Setting | Papers: Off | Course: Off | b: Off | ", 1, true), pageRows())
    tapRow("Papers")
    ui:tap("○ Not set (books follow global: On)")
    eq(FolderSettings.get("/lib/Papers", SYNC), nil)
    ok(not pageRows():find("Papers", 1, true), "drawn again: " .. pageRows())
    eq(reads["/lib/Papers/b.pdf"], 1, "a book's name is read once, however often the page is drawn")
end)

test("only chosen ones, a group turned on from the page: its books that are off stay off, and the page says so before", function()
    syncing(nil, "chosen")
    local g = BookGroups.create("Course")
    BookGroups.addBook(g.id, "/lib/a.epub")
    SyncPage.show(plugin)
    local add = "Turn On for a Book, Group or Folder…"
    tapRow(add)
    ui:tap("Group…")
    eq(confirm(), nil, "nothing to say")
    eq(bookOf("/lib/a.epub"):readSetting(SYNC), true)
    ok(pageRows():find("With Their Own Setting | Course: On", 1, true), pageRows())
    GroupSettings.setSync(g.id, false, { plugin = plugin })
    answer("Stop Syncing")
    bookOf("/lib/a.epub"):saveSetting(SYNC, false)
    BookGroups.addBook(g.id, "/lib/Papers/b.pdf")
    tapRow(add)
    ui:tap("Group…")
    ok(confirm().text:find("Books that are off by their own setting, and stay off: 1.", 1, true), confirm().text)
    answer("Sync")
    eq(tostring(bookOf("/lib/a.epub"):readSetting(SYNC)) .. " " .. tostring(bookOf("/lib/Papers/b.pdf"):readSetting(SYNC)), "false true")
    ok(pageRows():find("With Their Own Setting | Course: On | a: Off", 1, true), pageRows())
end)

test("books of other devices: deleted in the cloud folder by the reader's word alone, which can be taken back", function()
    syncing()
    local folder = CloudSync.folder()
    folder.others = { c1 = { "Zebra", "Ann\nBo" }, c2 = { "", nil } }
    SyncPage.show(plugin)
    ok(pageRows():find("Books From Other Devices: 2 ▸", 1, true), pageRows())
    tapRow("Books From Other Devices")
    local list = shown_page
    eq(pageRows(list), "(unnamed) | Zebra")
    eq(list.items[2].list_row.detail, "Ann, Bo")
    tapRow("Zebra", list)
    ok(confirm().text:find("Delete the synced data of \"Zebra\" in the cloud folder?", 1, true) == 1
        and confirm().text:find("The devices that have it keep it, and stop syncing this book.", 1, true), confirm().text)
    answer("Cancel")
    eq(next(folder.dropped or {}), nil)
    tapRow("Zebra", list)
    answer("Delete")
    eq(folder.dropped.c1, true)
    ok(BookSync.device().choice_changed ~= nil, "the next sync does it")
    eq(pageRows(list), "(unnamed) | Zebra: Deleted at the next sync")
    tapRow("Zebra", list)
    eq(confirm(), nil)
    eq(folder.dropped.c1, nil)
    -- the sync was turned off while the list stood open
    tapRow("Zebra", list)
    BookSync.device().folder = nil
    answer("Delete")
    eq(pageRows(list), "")
end)

-- ------------------------------------------------------------------ main.lua's part
print("\n  [in main.lua]")

local main = assert(io.open(plugin_dir .. "/main.lua")):read("*a")
local function method(name, args)
    local body = main:match("\nfunction AskGPT:" .. name .. "%(" .. args:gsub("%p", "%%%0") .. "%)\n(.-)\nend\n")
    ok(body ~= nil, name .. " is found in main.lua")
    return assert((loadstring or load)("local _, T, UIManager = ...\nreturn function(self" .. (args ~= "" and ", " or "")
        .. args .. ")\n" .. body .. "\nend"))(function(text) return text end, ffiutil.template, UIManager)
end

test("the spacing picker: the folder's row, a spacing marked only when it is the book's own", function()
    fresh({ ["/lib/Saga"] = { [BS.KEY_XRAY_SPACING] = 0.2 } })
    local show = method("_showXraySpacingPicker", "opts")
    local ds = bookOf("/lib/Saga/1.epub")
    local host = { _xraySpacingPctLabel = function(_s, v) return tostring(math.floor(v * 100 + 0.5)) end }
    local function open()
        show(host, { ds = ds, path = "/lib/Saga/1.epub", on_pick = function(val) ds:saveSetting(BS.KEY_XRAY_SPACING, val) end })
    end
    open()
    eq(marked(), "Follow folder Saga (every 20%)")
    ui:tap("○ Every 5%")
    eq(BS.xraySpacingOverride(ds), 0.05)
    open()
    eq(marked(), "Every 5%")
    ui:tap(rowOf("Use recommended"))
    ok(BookStore.isGlobalMarker(ds:readRaw(BS.KEY_XRAY_SPACING)))
    eq(BS.xraySpacingOverride(ds), nil)
    open()
    ui:tap("○ Follow folder Saga (every 20%)")
    eq(ds:readRaw(BS.KEY_XRAY_SPACING), nil)
    eq(BS.xraySpacingOverride(ds), 0.2)
end)

test("a pick that sets several keys at once: the folder's row says all that the folder gives", function()
    fresh({ ["/lib/Saga"] = { [BS.KEY_XRAY_CATEGORIES] = "people", [BS.KEY_XRAY_STATUS] = "off" } })
    local ds = bookOf("/lib/Saga/1.epub")
    BS.showXrayCategoriesPicker({ plugin = plugin, doc_settings = ds, document_path = "/lib/Saga/1.epub" })
    eq(rowOf("Follow folder"), "● Follow folder Saga (People, no Current State)")
    ui:tap("Done")
    BS.showXrayPresetPicker({ plugin = plugin, doc_settings = ds, document_path = "/lib/Saga/1.epub" })
    eq(rowOf("Follow folder"), "● Follow folder Saga (Characters only)")
    ui:tap("Close")
end)

test("Automatic X-Ray turned on and cancelled: the book holds what it held, not a copy of the group's value", function()
    fresh()
    local g = BookGroups.create("Saga")
    BookGroups.setSetting(g.id, BS.KEY_XRAY_AUTO, "off")
    local path = "/lib/Saga/1.epub"
    local ds = bookOf(path)
    ds:saveSetting(BS.KEY_XRAY_AUTO, BookStore.marker(g.id))
    local turnedOn, catch_up = method("_onXrayAutoTurnedOn", "prev, after, held"), nil
    plugin.ui = { document = { file = path, info = { has_pages = false } } }
    plugin._openBookDS = function() return ds end
    plugin._refreshXrayAutoState = function() end
    plugin._xrayFollowCatchUp = function(_s, _decimal, o) catch_up = o end
    plugin._onXrayAutoTurnedOn = turnedOn
    BS.showXrayAutoPicker({ plugin = plugin, ui = plugin.ui, document_path = path })
    ui:tap(rowOf("On"))
    eq(ds:readRaw(BS.KEY_XRAY_AUTO), "on")
    catch_up.revert()
    eq(BookStore.isMarker(ds:readRaw(BS.KEY_XRAY_AUTO)) and ds:readRaw(BS.KEY_XRAY_AUTO)[BookStore.MARKER_FIELD], g.id)
end)

test("the question about a folder that is gone comes over the page alone", function()
    fresh({ ["/lib/Papers"] = { [DOMAIN] = "science" } })
    put("/lib/a.epub")
    local ask = method("_askAboutGoneFolder", "")
    local reader_ui, top = {}, {}
    UIManager.getTopmostVisibleWidget = function() return top end
    local host = { ui = reader_ui, _afterScroll = function(_s, fn) fn() end }
    ask(host)
    eq(#ui.stack, 0, "another window is open: it waits, and is not counted as asked")
    top = reader_ui
    ask(host)
    ok(ui:top() and ui:has("Not now"), "asked")
    ui:tap("Not now")
    ask(host)
    eq(#ui.stack, 0, "once")
end)

-- ------------------------------------------------------------------ restore everything
FolderSettings._setForTests(nil)
BookGroups._setStoreForTests(nil)
ui:restore()
for name, fn in pairs(saved_um) do UIManager[name] = fn or nil end
ffiutil.realpath = saved_realpath
_G.G_reader_settings = saved_grs
for i = #saved, 1, -1 do package.loaded[saved[i].name] = saved[i].value end
for _idx, name in ipairs({ "one.lua", FolderSettings.FILE }) do os.remove(TMP .. "/" .. name) end
os.remove(TMP)

return TestRunner:summary()
