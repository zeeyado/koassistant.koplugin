-- The selection an answer is about, kept marked while the minimal popup
-- shows it (koassistant/ui/selection_mark.lua, B810; the maintainer,
-- 2026-12-01: "maybe the selection should stay marked until the minimal popup
-- is closed"). KOReader's own selection is cleared when an action is tapped
-- (it has to be: a tap while KOReader still holds a hold's place runs the
-- long-press action again), so the mark is drawn again by the plugin and is
-- nobody's selection: crengine's own marking of a range in a reflowable book,
-- the page's temporary boxes in a paged one.
--
-- Here: how a selection is marked (pure), the mark shown and taken off on
-- stand-ins for the reader, what is left alone (a selection the reader made
-- since, a book that was closed), and the places that show and clear it.
--
-- Run: lua tests/unit/test_selection_mark.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
    return plugin_dir
end
local PLUGIN_DIR = setupPaths()
require("mock_koreader")

local TestRunner = require("test_runner"):new()
local UIManager = require("ui/uimanager")
local SelectionMark = require("koassistant.ui.selection_mark")

local function read(rel)
    local h = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local s = h:read("*a")
    h:close()
    return s
end

-- the mock's UIManager has no setDirty, and its geometry is a bare table
local dirtied = 0
local saved_dirty = UIManager.setDirty
UIManager.setDirty = function() dirtied = dirtied + 1 end
local saved_geom = package.loaded["ui/geometry"]
package.loaded["ui/geometry"] = { new = function(_self, o)
    local g = {}
    for k, v in pairs(o or {}) do g[k] = v end
    g.is_geom = true
    return g
end }

-- A reflowable book's reader: crengine marks a range and clears it
local function rollingReader(file)
    local calls = {}
    local ui = {
        document = { file = file or "/b/book.epub" },
        view = { highlight = { temp = {} } },
        highlight = {},
        getCurrentPage = function() return 12 end,
    }
    function ui.document.getTextFromXPointers(_self, pos0, pos1, draw)
        calls[#calls + 1] = "mark " .. pos0 .. " " .. pos1 .. " " .. tostring(draw)
    end
    function ui.document.clearSelection()
        calls[#calls + 1] = "clear"
    end
    return ui, calls
end

local SELECTION = { text = "a passage", pos0 = "/body/p[3]/text().0", pos1 = "/body/p[3]/text().42",
    sboxes = { { x = 10, y = 100, w = 200, h = 20 } } }

TestRunner:test("how a selection is marked: a range in a reflowable book, the page's boxes in a paged one", function()
    local plan = SelectionMark.plan(false, SELECTION)
    TestRunner:assertEqual(plan.kind, "native")
    TestRunner:assertEqual(plan.pos0 .. " " .. plan.pos1, SELECTION.pos0 .. " " .. SELECTION.pos1)
    TestRunner:assertEqual(SelectionMark.plan(false, nil), nil, "nothing selected")
    TestRunner:assertEqual(SelectionMark.plan(false, { sboxes = SELECTION.sboxes }), nil,
        "rectangles alone (a kept note's highlight): nothing to mark")
    TestRunner:assertEqual(SelectionMark.plan(false, { pos0 = { x = 1, y = 2 }, pos1 = { x = 3, y = 4 } }), nil,
        "positions that are no places in the text")
    local paged = { pos0 = { page = 7, x = 1, y = 2 }, pos1 = { page = 7 }, sboxes = { { x = 1, y = 2, w = 3, h = 4 }, "junk" } }
    plan = SelectionMark.plan(true, paged)
    TestRunner:assertEqual(plan.kind, "boxes")
    TestRunner:assertEqual(plan.page, 7)
    TestRunner:assertEqual(#plan.boxes, 1, "its rectangles, the ones that are rectangles")
    TestRunner:assertTrue(plan.boxes[1] ~= paged.sboxes[1], "as copies: the selection's own table is KOReader's")
    TestRunner:assertEqual(SelectionMark.plan(true, { pos0 = { page = 7 }, sboxes = {} }), nil, "no rectangle")
    TestRunner:assertEqual(SelectionMark.plan(true, { sboxes = paged.sboxes }), nil, "no page")
end)

TestRunner:test("a reflowable book: the range is marked by crengine, and cleared once", function()
    local ui, calls = rollingReader()
    dirtied = 0
    TestRunner:assertEqual(SelectionMark.show(ui, SELECTION), true)
    TestRunner:assertEqual(calls[1], "mark " .. SELECTION.pos0 .. " " .. SELECTION.pos1 .. " true",
        "crengine is asked to draw the selection between the two places")
    TestRunner:assertTrue(dirtied >= 1, "and the page is drawn again")
    TestRunner:assertEqual(SelectionMark.shown(), true)
    TestRunner:assertEqual(ui.highlight.hold_pos, nil, "KOReader's highlight module holds no selection for it")
    TestRunner:assertEqual(ui.highlight.selected_text, nil)
    TestRunner:assertEqual(SelectionMark.clear(), true)
    TestRunner:assertEqual(calls[2], "clear")
    TestRunner:assertEqual(SelectionMark.shown(), false)
    TestRunner:assertEqual(SelectionMark.clear(), false, "a second clear does nothing")
    TestRunner:assertEqual(#calls, 2)
end)

TestRunner:test("one mark at a time: a new one takes the old one off first", function()
    local ui, calls = rollingReader()
    SelectionMark.show(ui, SELECTION)
    SelectionMark.show(ui, { pos0 = "a", pos1 = "b" })
    TestRunner:assertEqual(table.concat(calls, " | "),
        "mark " .. SELECTION.pos0 .. " " .. SELECTION.pos1 .. " true | clear | mark a b true")
    SelectionMark.clear()
end)

TestRunner:test("a selection the reader has made since is theirs: the mark is forgotten, nothing is cleared", function()
    local ui, calls = rollingReader()
    SelectionMark.show(ui, SELECTION)
    ui.highlight.hold_pos = { x = 1, y = 1 }  -- the reader holds a word
    TestRunner:assertEqual(SelectionMark.clear(), false)
    TestRunner:assertEqual(#calls, 1, "crengine's selection is KOReader's now: not cleared by us")
    TestRunner:assertEqual(SelectionMark.shown(), false)
    -- and no mark is put over a selection KOReader holds
    TestRunner:assertEqual(SelectionMark.show(ui, SELECTION), false)
    TestRunner:assertEqual(#calls, 1)
    ui.highlight.hold_pos = nil
    ui.highlight.selected_text = { text = "x" }
    TestRunner:assertEqual(SelectionMark.show(ui, SELECTION), false, "nor while KOReader keeps a selected text")
end)

TestRunner:test("a book that was closed took the mark with it", function()
    local ui, calls = rollingReader()
    SelectionMark.show(ui, SELECTION)
    ui.document = { file = "/b/another.epub", clearSelection = function() calls[#calls + 1] = "clear other" end }
    TestRunner:assertEqual(SelectionMark.clear(), false)
    TestRunner:assertEqual(#calls, 1, "another book's selection is not touched")
    ui, calls = rollingReader()
    SelectionMark.show(ui, SELECTION)
    ui.document = nil
    TestRunner:assertEqual(SelectionMark.clear(), false, "no book open")
end)

TestRunner:test("a paged document: the page's temporary boxes, and only its own are taken off", function()
    local ui = { paging = {}, document = { file = "/b/doc.pdf" }, view = { highlight = { temp = {} } }, highlight = {},
        getCurrentPage = function() return 7 end }
    local paged = { pos0 = { page = 7 }, pos1 = { page = 7 }, sboxes = { { x = 1, y = 2, w = 3, h = 4 } } }
    TestRunner:assertEqual(SelectionMark.show(ui, paged), true)
    local boxes = ui.view.highlight.temp[7]
    TestRunner:assertTrue(type(boxes) == "table" and boxes[1].is_geom and boxes[1].w == 3, "KOReader's own boxes for the page")
    TestRunner:assertEqual(SelectionMark.clear(), true)
    TestRunner:assertEqual(ui.view.highlight.temp[7], nil)
    -- KOReader put its own boxes there since: they stay
    SelectionMark.show(ui, paged)
    local theirs = { { x = 9 } }
    ui.view.highlight.temp[7] = theirs
    SelectionMark.clear()
    TestRunner:assertTrue(ui.view.highlight.temp[7] == theirs, "boxes that are not the mark's are left")
end)

TestRunner:test("a page that is left takes the mark with it; the page it is on does not", function()
    local ui, calls = rollingReader()
    SelectionMark.show(ui, SELECTION)
    SelectionMark.onPage(12)
    TestRunner:assertEqual(SelectionMark.shown(), true, "the same page: the mark stays")
    SelectionMark.onPage(13)
    TestRunner:assertEqual(SelectionMark.shown(), false)
    TestRunner:assertEqual(calls[#calls], "clear")
    SelectionMark.onPage(14)  -- nothing marked: nothing happens
    TestRunner:assertEqual(#calls, 2)
end)

TestRunner:test("after a popup the reader closed: the mark stays a moment longer, then comes off (B1009)", function()
    local had_schedule, had_defaults = UIManager.scheduleIn, G_defaults
    local timers = {}
    UIManager.scheduleIn = function(_self, seconds, fn) timers[#timers + 1] = { seconds = seconds, fn = fn } end
    local ok, err = pcall(function()
        -- the mark that is shown (an answer's popup)
        local ui, calls = rollingReader()
        SelectionMark.show(ui, SELECTION)
        TestRunner:assertEqual(SelectionMark.linger(), true)
        TestRunner:assertEqual(#calls, 1, "nothing taken off yet")
        TestRunner:assertEqual(timers[1].seconds, 0.5, "half a second")
        TestRunner:assertEqual(SelectionMark.shown(), false, "it is about to go: a popup that opens now shows its own")
        timers[1].fn()
        TestRunner:assertEqual(calls[2], "clear")
        TestRunner:assertEqual(SelectionMark.current, nil)
        -- a word KOReader's selection has just let go of (the dictionary's popup)
        ui, calls = rollingReader()
        TestRunner:assertEqual(SelectionMark.linger(ui, SELECTION), true)
        TestRunner:assertEqual(#calls, 1, "marked for that moment")
        timers[2].fn()
        TestRunner:assertEqual(calls[2], "clear")
        -- another run's mark in the meantime stays
        ui, calls = rollingReader()
        SelectionMark.show(ui, SELECTION)
        SelectionMark.linger()
        SelectionMark.show(ui, { pos0 = "a", pos1 = "b" })
        timers[3].fn()
        TestRunner:assertEqual(calls[#calls], "mark a b true", "the timer is the first mark's alone")
        TestRunner:assertEqual(SelectionMark.shown(), true)
        SelectionMark.clear()
        -- the reader holds a word in that moment: theirs
        ui, calls = rollingReader()
        SelectionMark.show(ui, SELECTION)
        SelectionMark.linger()
        ui.highlight.hold_pos = { x = 1, y = 1 }
        timers[4].fn()
        TestRunner:assertEqual(#calls, 1, "KOReader's selection is not cleared")
        TestRunner:assertEqual(SelectionMark.current, nil)
        -- a page turned in that moment takes it off at once, and the timer does nothing more
        ui, calls = rollingReader()
        SelectionMark.show(ui, SELECTION)
        SelectionMark.linger()
        SelectionMark.onPage(13)
        TestRunner:assertEqual(calls[2], "clear")
        timers[5].fn()
        TestRunner:assertEqual(#calls, 2)
        -- nothing marked, nothing to mark: no timer
        TestRunner:assertEqual(SelectionMark.linger(), false)
        TestRunner:assertEqual(SelectionMark.linger(ui, { sboxes = SELECTION.sboxes }), false)
        TestRunner:assertEqual(#timers, 5)
        -- KOReader's own delay for a closed dictionary window, where it says one
        G_defaults = { readSetting = function(_self, key) return key == "DELAY_CLEAR_HIGHLIGHT_S" and 0.9 or nil end }
        ui = rollingReader()
        SelectionMark.linger(ui, SELECTION)
        TestRunner:assertEqual(timers[6].seconds, 0.9)
        SelectionMark.clear()
    end)
    UIManager.scheduleIn, G_defaults = had_schedule, had_defaults
    if not ok then error(err, 0) end
end)

TestRunner:test("a reader that cannot mark is no error", function()
    TestRunner:assertEqual(SelectionMark.show(nil, SELECTION), false)
    TestRunner:assertEqual(SelectionMark.show({ document = { file = "x" }, view = {} }, SELECTION), false,
        "an engine without the call")
    local ui = rollingReader()
    ui.document.getTextFromXPointers = function() error("a place that is gone") end
    TestRunner:assertEqual(SelectionMark.show(ui, SELECTION), false, "a failing call is caught")
    TestRunner:assertEqual(SelectionMark.shown(), false)
end)

TestRunner:test("who shows the mark and who takes it off", function()
    local dialogs = read("koassistant/ui/dialogs.lua")
    -- shown where a run becomes the popup's
    local eligible = dialogs:find("temp_config.features._minimal_popup_eligible = true", 1, true)
    local show = dialogs:find('require("koassistant.ui.selection_mark").show(ui,', 1, true)
    TestRunner:assertTrue(eligible ~= nil and show ~= nil and show > eligible and show - eligible < 600,
        "the dispatch marks the selection where it makes the run a popup run")
    -- taken off: the full window opens instead, the answer is kept at once, the run ends with no answer
    local _s, clears = dialogs:gsub('require%("koassistant%.ui%.selection_mark"%)%.clear%(%)', "")
    TestRunner:assertEqual(clears, 3, "the three ends of a popup run that are not the popup")
    local popup = read("koassistant/ui/minimal_popup.lua")
    local close = popup:match("function MinimalPopup:onCloseWidget%(%)(.-)\nend\n")
    TestRunner:assertTrue(close ~= nil and close:find("selection_mark", 1, true) ~= nil and close:find("reopening", 1, true) ~= nil,
        "the popup takes it off when it closes, unless the same answer is shown again")
    local kept = popup:match("function MinimalPopup:setKept%(kept%)(.-)\nend\n")
    TestRunner:assertTrue(kept ~= nil and kept:find("SelectionMark.clear()", 1, true) ~= nil
        and kept:find("SelectionMark.show(self.ui, self.selection_data)", 1, true) ~= nil,
        "a kept answer's passage is a highlight: the mark comes off, and goes back on when the answer is taken out")
    local main = read("main.lua")
    local page = main:match("function AskGPT:onPageUpdate%(pageno%)(.-)\nend\n")
    TestRunner:assertTrue(page ~= nil and page:find('selection_mark").onPage(pageno)', 1, true) ~= nil,
        "the net: a page that is left")
    -- nothing else in the plugin draws or clears a selection of crengine's this way
    for _i, rel in ipairs({ "koassistant/ui/dialogs.lua", "koassistant/ui/minimal_popup.lua", "koassistant/ui/chatgptviewer.lua" }) do
        TestRunner:assertTrue(read(rel):find("getTextFromXPointers", 1, true) == nil, rel .. " leaves the marking to the module")
    end
end)

UIManager.setDirty = saved_dirty
package.loaded["ui/geometry"] = saved_geom
SelectionMark.current = nil

return TestRunner:summary()
