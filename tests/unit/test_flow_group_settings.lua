-- Flow test (docs/test_automation_plan.md, layer 1): Group Settings is ONE
-- screen at a time (B852). A value set in a picker asks "Apply ... to all N
-- books?" one tick later, above the screen the picker's close has reopened;
-- its Apply refreshes through the screen the picker was opened FROM, whose own
-- dialog is long closed. Before the fix that refresh could not close the
-- reopened copy: two screens stood on top of each other, Close needed two
-- taps, and the one underneath was stale.
--
-- Driven through group_settings.lua's real code with the dialogs recorded
-- (tests/lib/ui_recorder.lua). The pickers are stand-ins that do what a real
-- one does in its order: save through the facade they were handed, then call
-- their close callback; the deferred tick is held and run after it, as
-- KOReader runs it. The writes into the member books are not this test's
-- (GroupSettings.apply is replaced by a count).
--
-- Run: lua tests/unit/test_flow_group_settings.lua  (or lua tests/run_tests.lua --unit)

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
-- the member books' own stores hold nothing: no such files (a scratch name
-- as the sidecar folder, so no other test's leftovers are read)
stub("docsettings", {
    getSidecarDir = function(_self, _doc_path, _force) return "/nonexistent-koa-test-sidecars" end,
    isHashLocationEnabled = function() return false end,
})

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

local BookGroups = require("koassistant.books.book_groups")
local mem = {}
BookGroups._setStoreForTests({
    readSetting = function(_self, key) return mem[key] end,
    saveSetting = function(_self, key, value) mem[key] = value end,
    flush = function() end,
})
local saved_props, saved_exists = BookGroups.displayProps, BookGroups.fileExists
BookGroups.displayProps = function(path) return (path:match("([^/]+)%.epub$") or path), nil end
BookGroups.fileExists = function() return true end

-- the deferred tick, held until the test runs it
local UIManager = require("ui/uimanager")
local saved_tick = rawget(UIManager, "nextTick")
local ticks = {}
UIManager.nextTick = function(_um, fn) ticks[#ticks + 1] = fn end
local function runTicks()
    local now = ticks
    ticks = {}
    for _idx, fn in ipairs(now) do fn() end
end

local ui = Recorder.install()
local had_gs = package.loaded["koassistant.books.group_settings"]
package.loaded["koassistant.books.group_settings"] = nil
local GroupSettings = require("koassistant.books.group_settings")
local BS = require("koassistant.books.book_settings")

local saved_apply, saved_out = GroupSettings.apply, GroupSettings.outOfSync
local applied = 0
GroupSettings.apply = function(group_id)
    applied = applied + 1
    local g = BookGroups.byId(group_id)
    return g and #g.books or 0
end
GroupSettings.outOfSync = function() return {} end

-- ------------------------------------------------------------------ helpers
-- The Group Settings screens on screen now (any of its three: the main one
-- and the two sub-screens), bottom first.
local function screens()
    local out = {}
    for _idx, w in ipairs(ui.stack) do
        local title = type(w) == "table" and w._widget == "ui/widget/buttondialog" and w.title or nil
        if title and (title:find(": group settings", 1, true) or title:find(" of the group\n", 1, true)) then
            out[#out + 1] = w
        end
    end
    return out
end
local function rowStarting(w, prefix)
    for _idx, text in ipairs(ui:texts(w)) do
        if text:sub(1, #prefix) == prefix then return text end
    end
    error("no row starting with " .. prefix .. " in: " .. table.concat(ui:texts(w), " | "))
end
-- The question on top ("Apply ... to all N books in ...?"), answered and
-- closed as KOReader's ConfirmBox closes itself.
local function answer(button)
    local box = ui:top()
    TestRunner:assertTrue(box._widget == "ui/widget/confirmbox" and box.text:find("^Apply ") ~= nil,
        "the Apply question is on top (" .. tostring(box.text or box.title) .. ")")
    UIManager:close(box)
    ui:tap(button, box)
end
local function closeAll()
    for i = #ui.stack, 1, -1 do UIManager:close(ui.stack[i]) end
    ticks = {}
end
-- A picker as the shared ones behave: the value saved through the facade it
-- was handed, then its close callback.
local function pickerSaving(key, value)
    return function(popts)
        popts.doc_settings:saveSetting(key, value)
        if popts.on_close then popts.on_close() end
    end
end

-- ------------------------------------------------------------------ fixture
local g = BookGroups.create("Mock Series")
BookGroups.addBook(g.id, "/v1.epub")
BookGroups.addBook(g.id, "/v2.epub")
local closes = 0
local function open(section)
    closes = 0
    GroupSettings.show{ group_id = g.id, plugin = { settings = { readSetting = function() return {} end } },
        section = section, on_close = function() closes = closes + 1 end }
end
local saved_pickers = {
    showSpoilerFree = BS.showSpoilerFree, showXrayDepthPicker = BS.showXrayDepthPicker,
}

-- ------------------------------------------------------------------ tests
TestRunner:test("a value set and applied: one Group Settings screen, the new one", function()
    closeAll()
    BS.showSpoilerFree = pickerSaving(BS.KEY_SPOILER_FREE, true)
    open()
    TestRunner:assertEqual(#screens(), 1, "one screen to start with")
    local first = screens()[1]
    applied = 0
    ui:tap(rowStarting(first, "Spoiler protection: "), first)
    -- the picker closed: its close has reopened the screen; the question waits a tick
    TestRunner:assertEqual(#screens(), 1, "the picker's close shows the screen again, once")
    local reopened = screens()[1]
    TestRunner:assertTrue(reopened ~= first, "a new screen, the first one is closed")
    runTicks()
    answer("Apply")
    TestRunner:assertEqual(applied, 1, "the value is applied")
    TestRunner:assertEqual(#screens(), 1, "after Apply there is ONE Group Settings screen")
    TestRunner:assertTrue(screens()[1] ~= reopened, "and it is the one built after the apply, not the stale copy")
    -- one Close ends it
    ui:tap("Close", screens()[1])
    TestRunner:assertEqual(#screens(), 0, "one tap on Close and no Group Settings screen is left")
    TestRunner:assertEqual(closes, 1, "the caller hears of the close once")
end)

TestRunner:test("Not now leaves the one screen the picker's close reopened", function()
    closeAll()
    BS.showSpoilerFree = pickerSaving(BS.KEY_SPOILER_FREE, false)
    open()
    applied = 0
    ui:tap(rowStarting(screens()[1], "Spoiler protection: "), screens()[1])
    local reopened = screens()[1]
    runTicks()
    answer("Not now")
    TestRunner:assertEqual(applied, 0, "nothing applied")
    TestRunner:assertEqual(#screens(), 1, "one screen")
    TestRunner:assertTrue(screens()[1] == reopened, "the same one")
end)

TestRunner:test("on the X-Ray sub-screen too: one screen after Apply, and Back leads to one main screen", function()
    closeAll()
    BS.showXrayDepthPicker = pickerSaving(BS.KEY_XRAY_DEPTH, "deep")
    open()
    ui:tap(rowStarting(screens()[1], "X-Ray"), screens()[1])
    TestRunner:assertEqual(#screens(), 1, "the sub-screen replaces the main one")
    TestRunner:assertTrue(screens()[1].title:find("X-Ray settings of the group", 1, true) ~= nil, "it is the X-Ray one")
    ui:tap(rowStarting(screens()[1], "New X-Ray depth: "), screens()[1])
    runTicks()
    answer("Apply")
    TestRunner:assertEqual(#screens(), 1, "after Apply there is ONE screen")
    TestRunner:assertTrue(screens()[1].title:find("X-Ray settings of the group", 1, true) ~= nil, "still the X-Ray one")
    ui:tap("Back", screens()[1])
    TestRunner:assertEqual(#screens(), 1, "Back: one screen")
    TestRunner:assertTrue(screens()[1].title:find(": group settings", 1, true) ~= nil, "the main one")
end)

TestRunner:test("the checkpoint spacing's own picker: one screen after Apply", function()
    closeAll()
    closes = 0
    local spacing_opts
    GroupSettings.show{ group_id = g.id, section = "xray",
        plugin = {
            settings = { readSetting = function() return {} end },
            _showXraySpacingPicker = function(_self, o) spacing_opts = o end,
        },
        on_close = function() closes = closes + 1 end }
    ui:tap(rowStarting(screens()[1], "Checkpoint spacing: "), screens()[1])
    TestRunner:assertEqual(#screens(), 0, "the screen is closed while its picker is open")
    spacing_opts.on_pick(10)
    TestRunner:assertEqual(#screens(), 1, "a pick shows the screen again")
    runTicks()
    answer("Apply")
    TestRunner:assertEqual(#screens(), 1, "after Apply there is ONE screen")
end)

TestRunner:test("a tap outside the main screen closes it and tells the caller once", function()
    closeAll()
    open()
    ui:tapOutside(screens()[1])
    TestRunner:assertEqual(#screens(), 0, "closed")
    TestRunner:assertEqual(closes, 1, "the caller hears of it once")
    -- and the next screen shown is alone (nothing kept of the closed one)
    open()
    TestRunner:assertEqual(#screens(), 1, "opened again: one screen")
end)

-- ------------------------------------------------------------------ restore
closeAll()
BookGroups.remove(g.id)
for name, fn in pairs(saved_pickers) do BS[name] = fn end
GroupSettings.apply, GroupSettings.outOfSync = saved_apply, saved_out
ui:restore()
UIManager.nextTick = saved_tick
BookGroups.displayProps, BookGroups.fileExists = saved_props, saved_exists
package.loaded["koassistant.books.group_settings"] = had_gs
for i = #saved, 1, -1 do package.loaded[saved[i].name] = saved[i].value end

return TestRunner:summary()
