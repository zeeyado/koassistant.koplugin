--[[
What a tap on a passage's action takes of the book, kept by the reader (B202):
koassistant/ui/kept_source.lua over the real per-book engine (own, group, folder,
all books), with the dialogs recorded.

- what is stored: the values, the names actions are stored under
- which place counts, and "Ask every time"
- the popup: what it opens on, its row, what each pick stores at Run, its grey line
- the pickers and the list, for a book, a group, a folder and all books
- the counts, the reset, leaving a group, a deleted action
- the rows of an action's long-press menu

The two doors that ask it at a tap: test_same_door.lua.

Run: lua tests/unit/test_kept_source.lua  (or lua tests/run_tests.lua --unit)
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
end
setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()
local Recorder = require("ui_recorder")
local function test(name, fn) TestRunner:test(name, fn) end
local function eq(got, want, msg) TestRunner:assertEqual(got, want, msg) end
local function ok(value, msg) TestRunner:assertTrue(value, msg) end

print("Running: test_kept_source")

-- ------------------------------------------------------------------ stand-ins
-- One Lua process runs every test file: everything replaced here goes back.
local saved = {}
local function stub(name, value)
    saved[#saved + 1] = { name = name, value = package.loaded[name] }
    package.loaded[name] = value
end

local stores = {}
stub("datastorage", { getSettingsDir = function() return "/none" end, getDataDir = function() return "/none" end })
stub("libs/libkoreader-lfs", { attributes = function(path, what)
    if what == "mode" then return path:match("%.epub$") and "file" or stores[path] and "file" or nil end
    return nil
end, dir = function() return function() end end })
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
local ffiutil = require("ffi/util")
local saved_realpath = ffiutil.realpath
ffiutil.realpath = function(path) return path end
local saved_grs = rawget(_G, "G_reader_settings")
_G.G_reader_settings = { readSetting = function() end, saveSetting = function() end, flush = function() end }
for _idx, name in ipairs({ "koassistant.storage.book_store", "koassistant.storage.doc_settings",
    "koassistant.books.folder_settings", "koassistant.books.book_groups", "koassistant.books.book_groups_ui",
    "koassistant.books.group_settings", "koassistant.books.book_settings", "koassistant.ui.kept_source" }) do
    stub(name, nil)
end
local UIManager = require("ui/uimanager")
local saved_tick = rawget(UIManager, "nextTick") or false
local later
UIManager.nextTick = function(_um, fn) later = fn end
local ui = Recorder.install()

local BookStore = require("koassistant.storage.book_store")
local SafeDocSettings = require("koassistant.storage.doc_settings")
local FolderSettings = require("koassistant.books.folder_settings")
local BookGroups = require("koassistant.books.book_groups")
local BS = require("koassistant.books.book_settings")
local GroupSettings = require("koassistant.books.group_settings")
local ActionService = require("koassistant.prompts.action_service")
local Actions = require("koassistant.prompts.actions")
local KeptSource = require("koassistant.ui.kept_source")
-- (nothing of the folders goes to a file here)
local saved_write = FolderSettings.writeFile
FolderSettings.writeFile = function() return true end

local EXPLAIN = Actions.highlight.explain_in_context
local THEMATIC = Actions.highlight.connect_with_theme or Actions.highlight.thematic_connection
local KEY = BS.SOURCE_PREFIX .. EXPLAIN.id
local BOOK, OTHER = "/lib/Novels/a.epub", "/lib/Novels/b.epub"

local settings, plugin, groups_mem, menus
local function fresh(folder_values)
    for k in pairs(stores) do stores[k] = nil end
    groups_mem = {}
    BookGroups._setStoreForTests({ readSetting = function(_s, key) return groups_mem[key] end,
        saveSetting = function(_s, key, value) groups_mem[key] = value end, flush = function() end })
    BookStore._resetForTests()
    FolderSettings._setForTests({ folders = folder_values or {} })
    settings = { features = {} }
    local ls = { readSetting = function(_s, key) return settings[key] end,
        saveSetting = function(_s, key, value) settings[key] = value end, flush = function() end }
    menus = {}
    plugin = {
        settings = ls, ui = { document = { file = BOOK } }, updateConfigFromSettings = function() end,
        action_service = ActionService:new(ls),
        showQuickSettingsPopup = function(_p, title, items, close, on_close, anchor)
            menus[#menus + 1] = { title = title, items = items, close = close, on_close = on_close, anchor = anchor }
        end,
    }
    plugin.action_service:initialize()
    for i = #ui.stack, 1, -1 do ui.stack[i] = nil end
    ui.shown, later = {}, nil
end
local function bookOf(path) return SafeDocSettings.resolve(path or BOOK) end
local function resolve(path) return KeptSource.resolve(EXPLAIN, settings.features, bookOf(path)) end
local function all(w) return table.concat(ui:texts(w), " | ") end

-- What KeptSource.step hands the popup, as the popup opened with it (it started on
-- `scope`), and a pick of the row as a finger makes it: the row's button, then a row
-- of the small menu
local function keptFor(path, scope)
    local value, layer = resolve(path)
    local kept = { plugin = plugin, action = EXPLAIN, doc_settings = bookOf(path), value = value, layer = layer }
    local so_far = scope == "read_so_far"
    KeptSource.startOn(kept, { source = "smart_retrieval", scope = scope or "full" }, { so_far = so_far, protected = so_far })
    return kept
end
local function setRow(kept, pick, words)
    local drawn = 0
    KeptSource.popupButton(kept, pick, { anchor = "here", rebuild = function() drawn = drawn + 1 end }).callback()
    local menu = menus[#menus]
    for _idx, item in ipairs(menu.items) do
        if item.text == words then
            item.callback()
            return drawn, menu
        end
    end
    error("no row " .. words)
end
local function rowText(kept, pick) return KeptSource.popupButton(kept, pick, {}).text end

-- ------------------------------------------------------------------ stored
print("\n  [what is stored]")

test("a pick there and back: the scope stands only where it is not the popup's own", function()
    for _idx, c in ipairs({
        { "full_text", "full", "full", "full_text" }, { "full_text", "read_so_far", "read_so_far", "full_text" },
        { "full_text", "full", "read_so_far", "full_text/full" },
        { "smart_retrieval", "read_so_far", "full", "smart_retrieval/read_so_far" },
        { "summary", "read_so_far", "full", "summary" }, { "ai_knowledge", "full", "read_so_far", "ai_knowledge" },
    }) do
        local value = KeptSource.valueOf({ source = c[1], scope = c[2] }, c[3])
        eq(value, c[4])
        local source, scope = KeptSource.parse(value)
        eq(source, c[1])
        if value:find("/", 1, true) then eq(scope, c[2]) else eq(scope, nil) end
    end
end)

test("a part of the book picked by hand is this one run's; what is not known reads as nothing", function()
    for _idx, scope in ipairs({ "section", "chapter", "custom", "from_section" }) do
        eq(KeptSource.valueOf({ source = "full_text", scope = scope }, "full"), nil, scope)
    end
    for _idx, value in ipairs({ "ask", "", "book_tools", "full_text/section", "summary/full", "full_text/", 1, true, {} }) do
        eq(KeptSource.parse(value), nil, tostring(value))
    end
end)

test("which actions, and under which name", function()
    ok(EXPLAIN and THEMATIC, "the built-ins this file is about")
    ok(KeptSource.applies(EXPLAIN)); ok(KeptSource.applies(THEMATIC))
    ok(KeptSource.applies({ id = "x", context = "both", source_selection = true, use_book_text = true }))
    ok(KeptSource.applies({ id = "x", context = "highlight+general", source_selection = true, use_book_text = true }))
    ok(not KeptSource.applies({ id = "x", context = "highlight", source_selection = true }), "nothing to pick")
    ok(not KeptSource.applies({ id = "x", context = "highlight" }), "no popup, nothing to keep")
    ok(not KeptSource.applies({ id = "x", context = "book", source_selection = true, use_book_text = true }))
    ok(KeptSource.applies({ id = "x", context = "highlight", original_context = "both", source_selection = true,
        use_book_text = true }))
    ok(not KeptSource.applies(nil))
    eq(KeptSource.keyOf(EXPLAIN), EXPLAIN.id)
    eq(KeptSource.keyOf({ id = "config_2", text = "My action" }), "name:My action", "a place in the file is no name")
    eq(KeptSource.keyOf({ text = "My action" }), "name:My action")
    fresh()
    eq(KeptSource.nameOfKey(KEY, plugin), EXPLAIN.text)
    eq(KeptSource.nameOfKey(KEY), EXPLAIN.text, "a built-in without the plugin too")
    eq(KeptSource.nameOfKey(BS.SOURCE_PREFIX .. "name:My action"), "My action")
    eq(KeptSource.nameOfKey(BS.SOURCE_PREFIX .. "ui_gone", plugin), "ui_gone")
    eq(KeptSource.nameOfKey(BS.KEY_DOMAIN), nil)
end)

-- ------------------------------------------------------------------ the places
print("\n  [which place counts]")

test("the book, the group it follows, its folder, all books; \"Ask every time\" stops the search", function()
    fresh({ ["/lib"] = { [KEY] = "summary" } })
    settings.features.action_sources = { [EXPLAIN.id] = "ai_knowledge" }
    local value, layer = resolve()
    eq(value, "summary"); eq(layer, "folder")
    local g = BookGroups.create("Series")
    BookGroups.setSetting(g.id, KEY, "smart_retrieval")
    local ds = bookOf()
    ds:saveSetting(KEY, BookStore.marker(g.id))
    value, layer = resolve()
    eq(value, "smart_retrieval"); eq(layer, "group")
    ds:saveSetting(KEY, "full_text/full")
    value, layer = resolve()
    eq(value, "full_text/full"); eq(layer, "own")
    ds:saveSetting(KEY, KeptSource.ASK)
    eq(resolve(), nil, "asks, whatever the folder and all books say")
    ds:saveSetting(KEY, BookStore.globalMarker())
    value, layer = resolve()
    eq(value, "ai_knowledge", "the folder is passed by"); eq(layer, "global")
    value, layer = resolve("/other/c.epub")
    eq(value, "ai_knowledge"); eq(layer, "global")
    eq(KeptSource.resolve(THEMATIC, settings.features, bookOf()), nil, "another action's is its own")
    eq(KeptSource.resolve(EXPLAIN, settings.features, nil), "ai_knowledge", "no book: what counts for all")
end)

test("a value this version does not know asks", function()
    fresh()
    settings.features.action_sources = { [EXPLAIN.id] = "from_the_future" }
    eq(resolve(), nil)
    bookOf():saveSetting(KEY, "page_images")
    eq(resolve(), nil)
end)

-- ------------------------------------------------------------------ the popup's row
print("\n  [the popup's row]")

test("nothing kept: No; In this book is stored at Run and only then", function()
    fresh()
    local kept, pick = keptFor(), { source = "smart_retrieval", scope = "full" }
    eq(rowText(kept, pick), "Always run like this: No ▾")
    local drawn, menu = setRow(kept, pick, "In this book")
    eq(drawn, 1); eq(menu.anchor, "here"); eq(menu.close, true)
    ok(menu.title:find("long-press the action", 1, true))
    ok(menu.items[1].checked_func() and not menu.items[2].checked_func())
    eq(rowText(kept, pick), "Always run like this: In this book ▾")
    eq(resolve(), nil, "not before Run")
    KeptSource.store(kept, pick)
    local value, layer = resolve()
    eq(value, "smart_retrieval"); eq(layer, "own")
    eq(resolve(OTHER), nil, "another book asks")
    eq(rowText(keptFor(), pick), "Always run like this: In this book ▾", "the next popup says it")
end)

test("a popup nobody touched the row of stores nothing", function()
    fresh()
    bookOf():saveSetting(KEY, "summary")
    KeptSource.store(keptFor(), { source = "full_text", scope = "full" })
    eq(resolve(), "summary")
end)

test("In all books: for all, and the book's own value and its folder's no longer count here", function()
    fresh({ ["/lib"] = { [KEY] = "summary" } })
    bookOf():saveSetting(KEY, "ai_knowledge")
    local kept, pick = keptFor(), { source = "full_text", scope = "full" }
    eq(rowText(kept, pick), "Always run like this: No ▾", "another pick than the kept one")
    setRow(kept, pick, "In all books")
    KeptSource.store(kept, pick)
    local value, layer = resolve()
    eq(value, "full_text"); eq(layer, "global")
    eq(resolve(OTHER), "summary", "the folder's other books keep what it sets")
    eq(resolve("/other/c.epub"), "full_text")
    eq(rowText(keptFor(), pick), "Always run like this: In all books ▾")
end)

test("No takes a kept pick away, wherever it is kept", function()
    local pick = { source = "summary", scope = "full" }
    -- its own
    fresh()
    bookOf():saveSetting(KEY, "summary")
    local kept = keptFor()
    setRow(kept, pick, "No")
    KeptSource.store(kept, pick)
    eq(resolve(), nil); eq(bookOf():has(KEY), false, "nothing is left in the book")
    -- its own, over one for all books: this book asks, the others keep it
    fresh()
    settings.features.action_sources = { [EXPLAIN.id] = "full_text" }
    bookOf():saveSetting(KEY, "summary")
    kept = keptFor()
    setRow(kept, pick, "No")
    KeptSource.store(kept, pick)
    eq(resolve(), nil); eq(resolve(OTHER), "full_text")
    -- for all books
    fresh()
    settings.features.action_sources = { [EXPLAIN.id] = "summary", other = "ai_knowledge" }
    kept = keptFor()
    eq(rowText(kept, pick), "Always run like this: In all books ▾")
    setRow(kept, pick, "No")
    KeptSource.store(kept, pick)
    eq(resolve(), nil); eq(resolve(OTHER), nil)
    eq(settings.features.action_sources.other, "ai_knowledge", "another action's stays")
    -- a folder's
    fresh({ ["/lib"] = { [KEY] = "summary" } })
    kept = keptFor()
    eq(rowText(kept, pick), "Always run like this: In this folder ▾")
    setRow(kept, pick, "No")
    KeptSource.store(kept, pick)
    eq(resolve(), nil); eq(resolve(OTHER), "summary", "the folder's stays")
    -- a group's
    fresh()
    local g = BookGroups.create("Series")
    BookGroups.setSetting(g.id, KEY, "summary")
    bookOf():saveSetting(KEY, BookStore.marker(g.id))
    kept = keptFor()
    eq(rowText(kept, pick), "Always run like this: In this group ▾")
    setRow(kept, pick, "No")
    KeptSource.store(kept, pick)
    eq(resolve(), nil); eq(BookGroups.getSetting(g.id, KEY), "summary")
end)

test("the last pick taken away leaves an empty table, never none (the running configuration keeps a key that is gone)", function()
    fresh()
    settings.features.action_sources = { [EXPLAIN.id] = "summary" }
    local before = settings.features.action_sources
    local kept, pick = keptFor(), { source = "summary", scope = "full" }
    setRow(kept, pick, "No")
    KeptSource.store(kept, pick)
    ok(type(settings.features.action_sources) == "table" and next(settings.features.action_sources) == nil)
    ok(settings.features.action_sources ~= before, "a table of its own")
end)

test("No, and then another source for this one run: the kept pick is gone all the same", function()
    fresh()
    bookOf():saveSetting(KEY, "summary")
    local kept, pick = keptFor(), { source = "summary", scope = "full" }
    setRow(kept, pick, "No")
    pick.source = "full_text"
    eq(rowText(kept, pick), "Always run like this: No ▾")
    KeptSource.store(kept, pick)
    eq(resolve(), nil)
end)

test("another source for one run, and a row set and taken back: the kept pick stays", function()
    fresh()
    bookOf():saveSetting(KEY, "summary")
    local kept, pick = keptFor(), { source = "full_text", scope = "full" }
    setRow(kept, pick, "In all books")
    setRow(kept, pick, "No")
    eq(rowText(kept, pick), "Always run like this: No ▾")
    KeptSource.store(kept, pick)
    eq(resolve(), "summary")
    eq(resolve(OTHER), nil)
end)

test("the scope: kept where it is not the one the popup starts on, and grey for a part picked by hand", function()
    fresh()
    local kept, pick = keptFor(nil, "read_so_far"), { source = "full_text", scope = "full" }
    setRow(kept, pick, "In this book")
    KeptSource.store(kept, pick)
    eq(resolve(), "full_text/full")
    eq(rowText(keptFor(nil, "read_so_far"), pick), "Always run like this: In this book ▾")
    eq(rowText(keptFor(nil, "read_so_far"), { source = "full_text", scope = "read_so_far" }), "Always run like this: No ▾")
    pick.scope = "section"
    local button = KeptSource.popupButton(kept, pick, {})
    eq(button.enabled, false); eq(button.text, "Always run like this: No ▾")
    fresh()
    kept = keptFor()
    pick.scope = "full"
    setRow(kept, pick, "In this book")
    pick.scope = "section"
    KeptSource.store(kept, pick)
    eq(resolve(), nil, "nothing of a picked part is kept, whatever the row was set to before")
    -- a summary is the whole work's: its scope never counts
    bookOf():saveSetting(KEY, "summary")
    eq(rowText(keptFor(nil, "read_so_far"), { source = "summary", scope = "full" }), "Always run like this: In this book ▾")
end)

test("the popup opens on the pick that is kept", function()
    fresh()
    local function opens(value, scope, so_far, protected)
        local start_source, start_scope = KeptSource.parse(value)
        local kept = { start = start_source and { source = start_source, scope = start_scope } }
        local state = { source = "full_text", scope = scope }
        KeptSource.startOn(kept, state, { so_far = so_far, protected = protected })
        return state.source .. " " .. state.scope
    end
    eq(opens(nil, "read_so_far", true, true), "full_text read_so_far", "nothing kept: as it starts by itself")
    eq(opens("smart_retrieval", "read_so_far", true, true), "smart_retrieval read_so_far")
    eq(opens("smart_retrieval", "full", true, false), "smart_retrieval full")
    eq(opens("full_text/full", "read_so_far", true, true), "full_text full")
    eq(opens("full_text/read_so_far", "full", true, false), "full_text read_so_far")
    eq(opens("full_text/read_so_far", "full", false, false), "full_text full", "no such row at the book's end")
    eq(opens("summary", "read_so_far", true, true), "summary full", "a summary is the whole work's")
    eq(opens("ai_knowledge", "read_so_far", true, true), "ai_knowledge read_so_far")
end)

test("a chat's Spoiler button moved the start: the pick is kept with its scope", function()
    -- (the same pick without a scope would mean the other one at the next tap)
    local function stored(starts_on, picked_scope, protected)
        fresh()
        local kept = { plugin = plugin, action = EXPLAIN, doc_settings = bookOf() }
        local pick = { source = "full_text", scope = starts_on }
        KeptSource.startOn(kept, pick, { so_far = true, protected = protected })
        pick.scope = picked_scope
        setRow(kept, pick, "In this book")
        KeptSource.store(kept, pick)
        return resolve()
    end
    eq(stored("full", "full", true), "full_text/full", "protection holds, this chat switched it off")
    eq(stored("full", "read_so_far", true), "full_text/read_so_far")
    eq(stored("read_so_far", "read_so_far", false), "full_text/read_so_far", "and the other way round")
    eq(stored("read_so_far", "read_so_far", true), "full_text")
    eq(stored("full", "full", false), "full_text")
end)

test("what cannot run now is said in one line", function()
    fresh()
    eq(KeptSource.cantLine({ value = "summary" }), nil)
    eq(KeptSource.cantLine({ value = "full_text/full", cant = "cant" }),
        "Kept for this action: Send the text (full document). It can't run here.")
    eq(KeptSource.cantLine({ value = "summary", cant = "no_summary" }),
        "Kept for this action: Use the summary. This text has no summary yet.")
end)

test("a prompt that takes the whole text, and one that stops at the reader's place by itself", function()
    local whole = require("koassistant.request.scope_resolver").takesWholeText
    ok(whole("Read this. {document_context_section}"))
    ok(whole("{full_document_section}"))
    ok(not whole("{book_text_section}"))
    ok(not whole("{full_document_section} {book_text_section}"))
    ok(not whole("{incremental_book_text_section} {document_context_section}"))
    ok(not whole("Explain {highlighted_text}")); ok(not whole(nil))
    ok(whole(EXPLAIN.prompt), "the passage's actions take the whole text")
end)

-- ------------------------------------------------------------------ the pickers
print("\n  [the pickers]")

test("one action's picker: the choices it can have, and what each tab writes", function()
    fresh()
    local told
    local o = { plugin = plugin, document_path = BOOK, action = EXPLAIN, on_pick = function(v) told = v end }
    KeptSource.showPicker(o)
    ok(ui:top().title:find("Source of " .. EXPLAIN.text, 1, true) == 1, ui:top().title)
    eq(all(), "○ For this book | ● Global | ● Ask every time | ○ Search the text | ○ Send the text"
        .. " | ○ Use the summary | ○ AI knowledge only | Close")
    ui:tap("○ For this book")
    eq(all(), "● For this book | ○ Global | ● Follow global (Ask every time) | ○ Ask every time | ○ Search the text"
        .. " | ○ Send the text | ○ Use the summary | ○ AI knowledge only | Close")
    ui:tap("○ Search the text")
    eq(resolve(), "smart_retrieval"); eq(told, "smart_retrieval"); eq(#ui.stack, 0)
    KeptSource.showPicker(o)
    ok(ui:has("● Search the text"), "opens on this book's value")
    ui:tap("○ Global")
    ui:tap("○ Send the text")
    eq(settings.features.action_sources[EXPLAIN.id], "full_text")
end)

test("an action without the search, one that needs the text; a scope kept from the popup", function()
    fresh()
    KeptSource.showPicker({ plugin = plugin, action = THEMATIC, target_override = "global" })
    ok(not all():find("Search the text", 1, true), all())
    KeptSource.showPicker({ plugin = plugin, target_override = "global", action = { id = "mine", text = "Mine",
        context = "highlight", source_selection = true, use_book_text = true, use_summary_cache = true,
        requires = { "book_text" } } })
    eq(all(), "● Ask every time | ○ Send the text | Close")
    settings.features.action_sources = { [EXPLAIN.id] = "smart_retrieval/read_so_far" }
    bookOf():saveSetting(KEY, "full_text/full")
    KeptSource.showPicker({ plugin = plugin, document_path = BOOK, action = EXPLAIN })
    eq(all(), "● For this book | ○ Global | ○ Follow global (Search the text (up to your position)) | ○ Ask every time"
        .. " | ○ Search the text | ○ Search the text (up to your position) | ○ Send the text"
        .. " | ● Send the text (full document) | ○ Use the summary | ○ AI knowledge only | Close")
end)

test("the list: each action with what counts here; its picker opens on the same tab and comes back", function()
    fresh()
    settings.features.action_sources = { [THEMATIC.id] = "summary" }
    bookOf():saveSetting(KEY, "smart_retrieval")
    eq(KeptSource.listRowLabel(bookOf(), plugin.action_service), "Source for each action (1) ▸")
    local closed = 0
    KeptSource.showList({ plugin = plugin, document_path = BOOK, on_close = function() closed = closed + 1 end })
    ok(ui:has(EXPLAIN.text .. ": Search the text"), all())
    ok(ui:has(THEMATIC.text .. ": Follow global (Use the summary)"), all())
    ui:tap(THEMATIC.text .. ": Follow global (Use the summary)")
    ok(ui:has("● Follow global (Use the summary)"), all())
    ui:tap("○ AI knowledge only")
    ok(ui:has(THEMATIC.text .. ": AI knowledge only"), "back on the list, with the new value: " .. all())
    ui:tap("○ Global")
    ok(ui:has(EXPLAIN.text .. ": Ask every time") and ui:has(THEMATIC.text .. ": Use the summary"), all())
    ui:tap("Close")
    eq(closed, 1); eq(#ui.stack, 0)
    eq(KeptSource.listRowLabel(bookOf(), plugin.action_service), "Source for each action (2) ▸")
end)

test("only actions the popup is there for are on the list, an own one with its name", function()
    fresh()
    settings.custom_actions = {
        { id = "ui_1", text = "My look at it", context = "highlight", prompt = "p {document_context_section}",
            enabled = true, use_book_text = true, source_selection = true },
        { id = "ui_2", text = "Plain", context = "highlight", prompt = "p", enabled = true },
    }
    local names = {}
    for _idx, action in ipairs(KeptSource.actions(plugin.action_service)) do names[action.text] = true end
    ok(names[EXPLAIN.text] and names[THEMATIC.text] and names["My look at it"])
    ok(not names["Plain"] and not names["Explain"])
end)

test("a folder's screen, and a group's with its question for the books in it", function()
    fresh()
    GroupSettings.show({ folder = "/lib", plugin = plugin })
    ui:tap("Source for each action ▸")
    ok(ui:has(EXPLAIN.text .. ": not set"), all())
    ui:tap(EXPLAIN.text .. ": not set")
    ok(ui:has("● For this folder") and ui:has("● Not set (books follow global: Ask every time)"), all())
    ui:tap("○ Send the text")
    eq(FolderSettings.get("/lib", KEY), "full_text")
    local value, layer = resolve()
    eq(value, "full_text"); eq(layer, "folder")
    KeptSource.showPicker({ plugin = plugin, document_path = BOOK, action = EXPLAIN, target_override = "book" })
    ok(ui:has("● Follow folder lib (Send the text)"), all())

    fresh()
    local g = BookGroups.create("Series")
    BookGroups.addBook(g.id, BOOK); BookGroups.addBook(g.id, OTHER)
    GroupSettings.show({ group_id = g.id, plugin = plugin })
    ui:tap("Source for each action ▸")
    ui:tap(EXPLAIN.text .. ": not set")
    ui:tap("○ Search the text")
    eq(BookGroups.getSetting(g.id, KEY), "smart_retrieval")
    eq(resolve(), nil, "no book follows before the question is answered")
    ok(later, "the question")
    later()
    ok(ui:top().text:find("Apply Source of " .. EXPLAIN.text .. ": Search the text to all 2 books in Series?", 1, true),
        ui:top().text)
    ui:tap("Apply")
    value, layer = resolve()
    eq(value, "smart_retrieval"); eq(layer, "group")
    eq(GroupSettings.replacedNotice(KEY, g.id, { plugin = plugin }),
        "Source of " .. EXPLAIN.text .. ": this book no longer follows the group Series.")
    KeptSource.showPicker({ plugin = plugin, document_path = BOOK, action = EXPLAIN, target_override = "book" })
    ok(ui:has("● Follow group Series (Search the text)"), all())
end)

-- ------------------------------------------------------------------ what goes with it
print("\n  [counts, reset, leaving, deleting]")

test("a book's count and its reset know the picks; leaving a group takes its marker off", function()
    fresh()
    local ds = bookOf()
    ds:saveSetting(KEY, "summary")
    ds:saveSetting(BS.SOURCE_PREFIX .. THEMATIC.id, "ai_knowledge")
    ds:saveSetting(BS.KEY_DOMAIN, "science")
    eq(BS.countCustomized(ds), 3)
    eq(BS.countCustomized(ds, { BS.KEY_DOMAIN }), 1)
    eq(#BS.perBookKeys(ds, {}), 2); eq(#BS.perBookKeys(ds), #BS.SIDECAR_KEYS + 2)
    eq(#BS.perBookKeys(nil, { "a" }), 1)
    BS.resetBook(ds)
    eq(BS.countCustomized(ds), 0); eq(resolve(), nil)

    local g = BookGroups.create("Series")
    BookGroups.addBook(g.id, BOOK)
    BookGroups.setSetting(g.id, KEY, "summary")
    GroupSettings.apply(g.id, { KEY }, nil, { plugin = plugin })
    eq(resolve(), "summary")
    GroupSettings.clearMarkers(g.id, { BOOK }, nil, { plugin = plugin })
    eq(resolve(), nil); eq(bookOf():has(KEY), false)
end)

test("Chat behavior has the row, for a book", function()
    fresh()
    bookOf():saveSetting(KEY, "summary")
    BS.showChatBehaviorConfig({ plugin = plugin, document_path = BOOK })
    ok(ui:has("Source for each action (1) ▸"), all())
    ui:tap("Source for each action (1) ▸")
    ui:tap(EXPLAIN.text .. ": Use the summary")
    ui:tap("○ Follow global (Ask every time)")
    ui:tap("Close")
    ok(ui:has("Source for each action ▸"), "back on Chat behavior: " .. all())
end)

test("an action that is deleted takes its pick for all books along", function()
    fresh()
    settings.custom_actions = { { id = "ui_1", text = "Mine", context = "highlight",
        prompt = "p {document_context_section}", enabled = true, use_book_text = true, source_selection = true } }
    settings.features.action_sources = { ui_1 = "summary", [EXPLAIN.id] = "full_text" }
    plugin.action_service:forgetId("ui_1")
    eq(settings.features.action_sources.ui_1, nil)
    eq(settings.features.action_sources[EXPLAIN.id], "full_text")
end)

-- ------------------------------------------------------------------ the long-press menu
print("\n  [the long-press menu]")

test("Source, and the popup once while a pick is kept", function()
    fresh()
    local ran, changed
    local opts = { run = function(variant) ran = variant end, on_change = function() changed = true end }
    eq(KeptSource.holdRows(plugin, Actions.highlight.explain or { id = "explain", context = "highlight" }, opts), nil,
        "an action without the popup has none")
    local rows = KeptSource.holdRows(plugin, EXPLAIN, opts)
    eq(rows.once, nil, "a tap asks: the popup is the tap")
    eq(rows.always.text, "Source: Ask every time ▾")
    rows.always.callback()
    ui:tap("○ For this book")
    ui:tap("○ Search the text")
    ok(changed, "the window behind draws its marks again")
    rows = KeptSource.holdRows(plugin, EXPLAIN, opts)
    eq(rows.always.text, "Source: Search the text ▾")
    eq(rows.once.text, "Scope and source…")
    rows.once.callback()
    eq(ran.pick_source, true)
    rows = KeptSource.holdRows(plugin, EXPLAIN, {})
    eq(rows.once, nil, "a surface with nothing to run")
    settings.features.action_sources = { [EXPLAIN.id] = "ai_knowledge" }
    plugin.ui = {}
    rows = KeptSource.holdRows(plugin, EXPLAIN, opts)
    eq(rows.once, nil, "no book is open: the popup has nothing to choose from")
    eq(rows.always.text, "Source: AI knowledge only ▾")
    rows.always.callback()
    ok(not ui:has("○ For this book") and ui:has("● AI knowledge only"), all())
end)

-- ------------------------------------------------------------------ restore everything
FolderSettings.writeFile = saved_write
FolderSettings._setForTests(nil)
BookGroups._setStoreForTests(nil)
ui:restore()
UIManager.nextTick = saved_tick or nil
ffiutil.realpath = saved_realpath
_G.G_reader_settings = saved_grs
for i = #saved, 1, -1 do package.loaded[saved[i].name] = saved[i].value end

return TestRunner:summary()
