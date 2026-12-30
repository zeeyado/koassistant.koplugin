-- Flow test (docs/test_automation_plan.md, layer 1): the Group Hub's member
-- rows hold a later volume of a series back (B591, 2026-11-05), as the
-- "→ Group" popup does (B418): the row reads "(later in the series)" and
-- asks before that volume's Book Hub opens (its rows open the volume's X-Ray
-- and Recap); an earlier volume opens at once; with no book leading to the
-- hub (the Groups list) nothing is held back; the open book stands in. And the
-- hub's rows (B1056): the group's X-Ray first where its kind shares, and how far
-- each book's X-Ray goes, learned a moment later where the results' index does
-- not say it; a series whose books another series counts for says so, with the
-- way to turn it round (B419). Driven through group_page.lua's real code with the
-- dialogs recorded (tests/lib/ui_recorder.lua); the series' hold-back set and the
-- index's word are stubbed (their rules have their own tests) and the Book Hub
-- is recorded.
--
-- Run: lua tests/unit/test_flow_group_hub.lua  (or lua tests/run_tests.lua --unit)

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

-- ------------------------------------------------------------------ stubs
-- One Lua process runs every test file: everything replaced here goes back.
local saved = {}
local function stub(name, value)
    saved[#saved + 1] = { name = name, value = package.loaded[name] }
    package.loaded[name] = value
end
local opened = {}
-- KOReader's Menu as the page builds it: the rows land in item_table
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
stub("koassistant.books.group_settings", { rowLabel = function() return "Group Settings" end, show = function() end })
stub("koassistant.books.book_page", { show = function(o) opened[#opened + 1] = o end })

local BookGroups = require("koassistant.books.book_groups")
local mem = {}
BookGroups._setStoreForTests({
    readSetting = function(_self, key) return mem[key] end,
    saveSetting = function(_self, key, value) mem[key] = value end,
    flush = function() end,
})
-- titles from the paths, every file present
local saved_props, saved_exists = BookGroups.displayProps, BookGroups.fileExists
BookGroups.displayProps = function(path) return (path:match("([^/]+)%.epub$") or path), nil end
BookGroups.fileExists = function() return true end
local GroupsUI = require("koassistant.books.book_groups_ui")
local saved_coll = GroupsUI.hasCollections
GroupsUI.hasCollections = function() return false end
-- the artifact cache's load-time needs (the flow tests' shared stubs)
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
-- the series' hold-back set, by the book the hub is opened for
local ActionCache = require("koassistant.artifacts.action_cache")
local saved_held = ActionCache.heldBackLaterFiles
local held_from = {}
ActionCache.heldBackLaterFiles = function(file) return held_from[file] or {} end
-- how far each book's X-Ray goes, as the results' index has it (none: false)
local saved_reach, saved_refresh = ActionCache.xrayReach, ActionCache.refreshIndex
local reach, looked_at = {}, {}
ActionCache.xrayReach = function(file)
    if reach[file] == "unknown" then return nil end
    return reach[file] or false
end
ActionCache.refreshIndex = function(file) looked_at[#looked_at + 1] = file reach[file] = 0.4 end

local ui = Recorder.install()
local had_page = package.loaded["koassistant.books.group_page"]
package.loaded["koassistant.books.group_page"] = nil
local GroupPage = require("koassistant.books.group_page")

-- ------------------------------------------------------------------ fixture
local g = BookGroups.create("Mock Series")
BookGroups.addBook(g.id, "/v1.epub")
BookGroups.addBook(g.id, "/v2.epub")
BookGroups.addBook(g.id, "/v3.epub")
held_from["/v1.epub"] = { ["/v3.epub"] = "v3" }
local plugin = { settings = { readSetting = function() return require("plain_words")() end } }

local function rowFor(menu, head)
    for _idx, it in ipairs(menu.item_table or {}) do
        if it.text:find(head, 1, true) then return it end
    end
    local texts = {}
    for _idx, it in ipairs(menu.item_table or {}) do texts[#texts + 1] = it.text end
    error("no row " .. head .. " in: " .. table.concat(texts, " | "))
end
local function hub(opts, group_id)
    GroupPage.close({ silent = true })
    ui.stack = {}
    opened = {}
    opts.group_id, opts.plugin, opts.front = group_id or g.id, plugin, true
    GroupPage.show(opts)
    local menu = ui:top()
    TestRunner:assertTrue(menu and menu.item_table ~= nil, "the hub is a Menu with rows")
    return menu
end

print("Running: test_flow_group_hub")
print("")
print("  [a later volume held back on the hub's rows (B591)]")

TestRunner:test("from volume 1: volume 3's row says so and asks; Open it opens its Book Hub", function()
    local menu = hub({ file = "/v1.epub" })
    local r3 = rowFor(menu, "3. v3")
    TestRunner:assertTrue(r3.text:find("(later in the series)", 1, true) ~= nil, r3.text)
    TestRunner:assertTrue(rowFor(menu, "2. v2").text:find("later", 1, true) == nil, "volume 2 is not held back")
    r3.callback()
    local confirm = ui:top()
    TestRunner:assertEqual(confirm and confirm.ok_text, "Open it", "the confirm")
    TestRunner:assertTrue(tostring(confirm.text):find("v3 comes later in the series", 1, true) ~= nil, tostring(confirm.text))
    TestRunner:assertEqual(#opened, 0, "nothing opened before the confirm")
    ui:tap("Open it")
    TestRunner:assertEqual(#opened, 1)
    TestRunner:assertEqual(opened[1].file, "/v3.epub")
    TestRunner:assertEqual(opened[1].title, "v3", "the Book Hub's header keeps the undecorated title")
end)

TestRunner:test("an earlier volume opens at once", function()
    local menu = hub({ file = "/v1.epub" })
    rowFor(menu, "2. v2").callback()
    TestRunner:assertEqual(#opened, 1)
    TestRunner:assertEqual(opened[1].file, "/v2.epub")
    TestRunner:assertTrue(ui:top() == menu, "no confirm")
end)

TestRunner:test("from the Groups list, with no book open, nothing is held back", function()
    local menu = hub({})
    TestRunner:assertTrue(rowFor(menu, "3. v3").text:find("later", 1, true) == nil, "no reference book, no hold-back")
    rowFor(menu, "3. v3").callback()
    TestRunner:assertEqual(#opened, 1, "opens at once")
end)

TestRunner:test("the open book stands in when no book led to the hub", function()
    local menu = hub({ ui = { document = { file = "/v1.epub" } } })
    TestRunner:assertTrue(rowFor(menu, "3. v3").text:find("(later in the series)", 1, true) ~= nil)
    TestRunner:assertEqual(rowFor(menu, "1. v1").mandatory, "open", "and its own row says open")
end)

TestRunner:test("the row of the group's chats opens them (B724)", function()
    local asked
    plugin.openLibraryDialogForGroup = function() end
    plugin.showChatHistoryForGroup = function(_plugin, id) asked = id end
    rowFor(hub({}), "Chat History").callback()
    TestRunner:assertEqual(asked, g.id)
    plugin.openLibraryDialogForGroup, plugin.showChatHistoryForGroup = nil, nil
end)

TestRunner:test("the words and the confirm are one copy with the → Group popup", function()
    TestRunner:assertEqual(GroupsUI.laterLabel("v3"), "v3 (later in the series)")
    ui.stack = {}
    local ran = false
    GroupsUI.confirmLaterVolume("v3", function() ran = true end)
    TestRunner:assertEqual(ui:top().ok_text, "Open it")
    ui:tap("Open it")
    TestRunner:assertTrue(ran, "Open it runs the opener")
end)

print("")
print("  [the hub's own rows: the group's X-Ray first (B1056), no AI merge row (B768)]")

TestRunner:test("a series and a project: the X-Ray, the Chat/Action row, its chats, Group Settings, no paid merge among them", function()
    -- a plugin that can start every merge and the group's chat: the row was
    -- there for any group that shares knowledge and has two books
    local saved_plugin = plugin
    plugin = { settings = saved_plugin.settings, _startCrossBookXrayFlow = function() end,
        _startGroupXrayMergeFlow = function() end, openLibraryDialogForGroup = function() end }
    for _idx, case in ipairs({ { BookGroups.KIND_SERIES, "Series X-Ray…", "Series Chat/Action" },
            { BookGroups.KIND_PROJECT, "Project X-Ray…", "Project Chat/Action" },
            { BookGroups.KIND_PLAIN, nil, "Group Chat/Action" } }) do
        BookGroups.setKind(g.id, case[1])
        local menu = hub({})
        local texts = {}
        for _idx2, it in ipairs(menu.item_table) do texts[#texts + 1] = it.text end
        local all = table.concat(texts, " | ")
        TestRunner:assertTrue(all:find("AI merge", 1, true) == nil, case[1] .. ": " .. all)
        TestRunner:assertEqual(all:find("X-Ray…", 1, true) ~= nil, case[2] ~= nil, "a plain list shares nothing: " .. all)
        if case[2] then TestRunner:assertEqual(table.remove(texts, 1), case[2], "the first row") end
        TestRunner:assertTrue(texts[1]:find(case[3], 1, true) ~= nil, "then: " .. texts[1])
        TestRunner:assertEqual(texts[2], "Chat History…")
        TestRunner:assertTrue(texts[3]:find("Group Settings", 1, true) ~= nil, "then: " .. texts[3])
    end
    BookGroups.setKind(g.id, BookGroups.KIND_SERIES)
    plugin = saved_plugin
    TestRunner:assertEqual(GroupsUI.foldFlow, nil, "the hub's merge flow left with its row")
end)

TestRunner:test("each book's row says how far its X-Ray goes, beside what it says already", function()
    reach = { ["/v1.epub"] = 1, ["/v2.epub"] = 0.404, ["/v3.epub"] = true }
    local menu = hub({ ui = { document = { file = "/v2.epub" } } })
    TestRunner:assertEqual(rowFor(menu, "1. v1").mandatory, "X-Ray", "a whole book's")
    TestRunner:assertEqual(rowFor(menu, "2. v2").mandatory, "open \u{00B7} X-Ray 40%")
    TestRunner:assertEqual(rowFor(menu, "3. v3").mandatory, "X-Ray", "one that does not say how far")
    reach = {}
    TestRunner:assertEqual(rowFor(hub({}), "1. v1").mandatory, nil, "none: nothing is said")
end)

TestRunner:test("a book the index says nothing of is looked at after the page is up, then the row says it", function()
    reach, looked_at = { ["/v1.epub"] = 1, ["/v2.epub"] = "unknown", ["/v3.epub"] = "unknown" }, {}
    local UIManager, tasks = ui.UIManager, {}
    local saved_in, saved_dirty = UIManager.scheduleIn, UIManager.setDirty
    UIManager.scheduleIn = function(_um, _s, fn) tasks[#tasks + 1] = fn end
    UIManager.setDirty = function() end
    local menu = hub({})
    TestRunner:assertEqual(#looked_at, 0, "not before")
    TestRunner:assertEqual(rowFor(menu, "2. v2").mandatory, nil)
    while #tasks > 0 do table.remove(tasks, 1)() end
    UIManager.scheduleIn, UIManager.setDirty = saved_in, saved_dirty
    TestRunner:assertEqual(table.concat(looked_at, " "), "/v2.epub /v3.epub", "those two alone, once")
    menu:paintTo()
    TestRunner:assertEqual(rowFor(menu, "2. v2").mandatory, "X-Ray 40%")
    reach = {}
end)

TestRunner:test("a missing book says nothing of an X-Ray, and its results are not looked for", function()
    reach, looked_at = { ["/v1.epub"] = 1, ["/v2.epub"] = "unknown", ["/v3.epub"] = 1 }, {}
    local UIManager, tasks = ui.UIManager, {}
    local saved_in, saved_there = UIManager.scheduleIn, BookGroups.fileExists
    UIManager.scheduleIn = function(_um, _s, fn) tasks[#tasks + 1] = fn end
    BookGroups.fileExists = function(path) return path == "/v3.epub" end
    local menu = hub({})
    while #tasks > 0 do table.remove(tasks, 1)() end
    UIManager.scheduleIn, BookGroups.fileExists = saved_in, saved_there
    TestRunner:assertEqual(rowFor(menu, "1. v1 (missing)").mandatory, nil, "the index still has it: the file is gone")
    TestRunner:assertEqual(rowFor(menu, "3. v3").mandatory, "X-Ray", "the one that is there")
    TestRunner:assertEqual(#looked_at, 0, "a card that is out must not cost the index its entry")
    reach = {}
end)

TestRunner:test("asked for from over the group's X-Ray, the hub is what shows", function()
    local SeriesPage = require("koassistant.books.series_page")
    local saved_close, closed = SeriesPage.close, 0
    SeriesPage.close = function() closed = closed + 1 end
    hub({})
    SeriesPage.close = saved_close
    TestRunner:assertEqual(closed, 1)
end)

print("")
print("  [a book in two series: the one that stands higher counts, the other says so (B419)]")

local function rowsOf(menu)
    local texts = {}
    for i, it in ipairs(menu.item_table) do texts[i] = it.text end
    return table.concat(texts, " | ")
end
local ORDER = "X-Rays go by the order of"

TestRunner:test("the row stands on the lower one alone; the popup says why and turns it round", function()
    local other = BookGroups.create("By Date Of Print")
    BookGroups.addBook(other.id, "/v3.epub")
    BookGroups.addBook(other.id, "/v1.epub")
    TestRunner:assertTrue(rowsOf(hub({})):find(ORDER, 1, true) == nil, "the first in the list counts: nothing to say")
    local menu = hub({}, other.id)
    TestRunner:assertEqual(rowFor(menu, ORDER).text, "X-Rays go by the order of \"Mock Series\"…")
    rowFor(menu, ORDER).callback()
    local asked = ui:top()
    TestRunner:assertTrue(tostring(asked.title):find('2 book(s) here are also in "Mock Series", which stands higher in the Groups list.', 1, true) ~= nil,
        tostring(asked.title))
    TestRunner:assertTrue(ui:has('Open "Mock Series"') and ui:has("Close"), table.concat(ui:texts(), " | "))
    local saved_dirty = ui.UIManager.setDirty
    ui.UIManager.setDirty = function() end
    ui:tap("Go by this order instead")
    ui.UIManager.setDirty = saved_dirty
    TestRunner:assertEqual(BookGroups.groupIndex(other.id), 1, "it stands first now")
    menu:paintTo()
    TestRunner:assertTrue(rowsOf(menu):find(ORDER, 1, true) == nil, "the open hub says so at once")
    TestRunner:assertTrue(rowsOf(hub({}, other.id)):find(ORDER, 1, true) == nil, "its own order counts: the row is gone")
    TestRunner:assertEqual(rowFor(hub({}), ORDER).text, "X-Rays go by the order of \"By Date Of Print\"…", "and stands in the other's hub")
    BookGroups.remove(other.id)
    TestRunner:assertTrue(rowsOf(hub({})):find(ORDER, 1, true) == nil, "one series again")
end)

TestRunner:test("its popup leads to the other series; a project or a plain list beside it has no such row", function()
    local other = BookGroups.create("By Date Of Print")
    BookGroups.addBook(other.id, "/v2.epub")
    rowFor(hub({}, other.id), ORDER).callback()
    ui:tap('Open "Mock Series"')
    TestRunner:assertEqual(ui:top().title, "Mock Series", "that hub is what shows")
    for _idx, kind in ipairs({ BookGroups.KIND_PROJECT, BookGroups.KIND_PLAIN }) do
        BookGroups.setKind(other.id, kind)
        TestRunner:assertTrue(rowsOf(hub({}, other.id)):find(ORDER, 1, true) == nil, kind .. " has no order")
    end
    BookGroups.remove(other.id)
end)

-- ------------------------------------------------------------------ cleanup
GroupPage.close({ silent = true })
BookGroups.remove(g.id)
ui:restore()
BookGroups.displayProps, BookGroups.fileExists = saved_props, saved_exists
GroupsUI.hasCollections = saved_coll
ActionCache.heldBackLaterFiles = saved_held
ActionCache.xrayReach, ActionCache.refreshIndex = saved_reach, saved_refresh
package.loaded["koassistant.books.group_page"] = had_page
for i = #saved, 1, -1 do package.loaded[saved[i].name] = saved[i].value end

return TestRunner:summary()
