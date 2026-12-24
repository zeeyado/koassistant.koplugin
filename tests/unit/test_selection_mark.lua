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
-- The module takes its screen when it is loaded: a screen of this file's own, and the
-- module read anew on it (another file's stand-in may have no size)
local saved_device, saved_mark = package.loaded["device"], package.loaded["koassistant.ui.selection_mark"]
package.loaded["device"] = { screen = {
    getWidth = function() return 800 end,
    getHeight = function() return 600 end,
} }
package.loaded["koassistant.ui.selection_mark"] = nil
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

-- A reader on page 7 of a PDF, shown at twice its size with a margin of 10 cut
-- off at the top and 40 pixels of the screen above the page
local function pagedReader(more)
    local view = { highlight = { temp = {} }, state = { page = 7, zoom = 2 }, view_modules = {}, asked = {} }
    function view.pageToScreenTransform(_view, page, rect)
        view.asked[#view.asked + 1] = page
        if rect.y > 700 then return nil end  -- outside the part in view
        return { x = rect.x * 2, y = (rect.y - 10) * 2 + 40, w = rect.w * 2, h = rect.h * 2 }
    end
    function view.registerViewModule(_view, name, widget) view.view_modules[name] = widget end
    local ui = { paging = {}, document = { file = "/b/doc.pdf" }, view = view, highlight = {},
        getCurrentPage = function() return view.state.page end }
    for k, v in pairs(more or {}) do view[k] = v end
    return ui
end
local function said(boxes)
    if not boxes then return "nothing" end
    local out = {}
    for i, b in ipairs(boxes) do out[i] = string.format("%d,%d %dx%d", b.x, b.y, b.w, b.h) end
    return table.concat(out, " | ")
end

TestRunner:test("where a selection stands on the screen: an EPUB's rectangles are the screen's, a PDF's are its page's (B1035)", function()
    local epub = rollingReader()
    TestRunner:assertEqual(SelectionMark.boxes(epub, SELECTION), SELECTION.sboxes, "handed on as they are")
    TestRunner:assertEqual(SelectionMark.boxes(epub, { sboxes = {} }), nil)
    TestRunner:assertEqual(SelectionMark.boxes(epub, {}), nil)
    TestRunner:assertEqual(SelectionMark.boxes(epub, nil), nil)
    TestRunner:assertEqual(SelectionMark.boxes(nil, SELECTION), nil)
    -- a PDF: placed as KOReader places its own menu there
    local pdf = pagedReader()
    local selected = { pos0 = { page = 7 }, sboxes = { { x = 100, y = 110, w = 200, h = 12 }, { x = 50, y = 125, w = 80, h = 12 } } }
    TestRunner:assertEqual(said(SelectionMark.boxes(pdf, selected)), "200,240 400x24 | 100,270 160x24")
    TestRunner:assertEqual(selected.sboxes[1].x, 100, "the selection's own table is as it was")
    -- a rectangle KOReader does not show is left out; none shown = not known
    TestRunner:assertEqual(said(SelectionMark.boxes(pdf, { pos0 = { page = 7 },
        sboxes = { { x = 100, y = 110, w = 200, h = 12 }, { x = 50, y = 750, w = 80, h = 12 } } })), "200,240 400x24")
    TestRunner:assertEqual(SelectionMark.boxes(pdf, { pos0 = { page = 7 }, sboxes = { { x = 50, y = 750, w = 80, h = 12 } } }), nil)
    -- only what is on the screen counts (the page can reach past it)
    TestRunner:assertEqual(said(SelectionMark.boxes(pdf, { pos0 = { page = 7 }, sboxes = { { x = -20, y = 110, w = 60, h = 12 } } })),
        "0,240 80x24")
    -- the page was turned: KOReader, showing one page at a time, would not say so
    pdf.view.state.page = 8
    TestRunner:assertEqual(SelectionMark.boxes(pdf, selected), nil, "another page is shown")
    -- a caller without positions names the page; one that names none has nothing to go by
    pdf.view.state.page = 7
    TestRunner:assertEqual(said(SelectionMark.boxes(pdf, { page = 7, sboxes = selected.sboxes })), "200,240 400x24 | 100,270 160x24")
    TestRunner:assertEqual(SelectionMark.boxes(pdf, { sboxes = selected.sboxes }), nil, "no page")
    -- where KOReader scrolls through the pages, it is KOReader that knows which are in view
    local scrolled = pagedReader({ page_scroll = true, state = {} })
    TestRunner:assertEqual(said(SelectionMark.boxes(scrolled, selected)), "200,240 400x24 | 100,270 160x24")
    TestRunner:assertEqual(scrolled.view.asked[1], 7)
end)

TestRunner:test("where a picked part of a page stands: on its page of a PDF, on the screen of an EPUB (B1035)", function()
    local place = { page = 7, rect = { x = 100, y = 110, w = 200, h = 90 } }
    local pdf = pagedReader()
    TestRunner:assertEqual(said(SelectionMark.boxes(pdf, { place = place })), "200,240 400x180")
    pdf.view.state.page = 8
    TestRunner:assertEqual(SelectionMark.boxes(pdf, { place = place }), nil, "another page is shown")
    -- KOReader shows the page's text laid out anew: its own arithmetic says where the part went
    pdf = pagedReader()
    pdf.document.configurable = { text_wrap = 1 }
    pdf.document.nativeToPageRectTransform = function(_doc, page, rect)
        return { x = rect.x / 2, y = rect.y + page, w = rect.w / 2, h = rect.h }
    end
    TestRunner:assertEqual(said(SelectionMark.boxes(pdf, { place = place })), "100,254 200x180")
    pdf.document.nativeToPageRectTransform = function() return nil end
    TestRunner:assertEqual(SelectionMark.boxes(pdf, { place = place }), nil, "a picture there is no such place for")
    pdf.document.nativeToPageRectTransform = function() error("no such page") end
    TestRunner:assertEqual(SelectionMark.boxes(pdf, { place = place }), nil, "nor is a failure one")
    -- an EPUB: the same piece of the book on the same screen
    local Screen = require("device").screen
    local w, h = Screen:getWidth(), Screen:getHeight()
    local epub = rollingReader()
    local pos = 5000
    epub.document.getCurrentPos = function() return pos end
    local on_screen = { page = 12, rect = { x = 30, y = 200, w = 300, h = 100 }, pos = 5000, screen_w = w, screen_h = h }
    TestRunner:assertEqual(said(SelectionMark.boxes(epub, { place = on_screen })), "30,200 300x100")
    pos = 5400
    TestRunner:assertEqual(SelectionMark.boxes(epub, { place = on_screen }), nil, "the text has moved")
    pos = 5000
    on_screen.screen_w, on_screen.screen_h = h, w
    if w ~= h then TestRunner:assertEqual(SelectionMark.boxes(epub, { place = on_screen }), nil, "the screen was turned") end
end)

TestRunner:test("a picked part of a page: a line around it, drawn with the page, gone with the mark (B1035)", function()
    local had = {}
    for _i, name in ipairs({ "ffi/blitbuffer", "ui/size" }) do had[name] = package.loaded[name] end
    package.loaded["ffi/blitbuffer"] = { COLOR_WHITE = "white", COLOR_BLACK = "black" }
    package.loaded["ui/size"] = { border = { thin = 1, thick = 2 } }
    local ok, err = pcall(function()
        local place = { page = 7, rect = { x = 100, y = 110, w = 200, h = 90 } }
        local ui = pagedReader()
        dirtied = 0
        TestRunner:assertEqual(SelectionMark.show(ui, { place = place }), true)
        TestRunner:assertTrue(dirtied >= 1 and SelectionMark.shown())
        local name, module = next(ui.view.view_modules)
        TestRunner:assertTrue(name ~= nil and module.paintTo ~= nil, "KOReader draws it with the page")
        local drawn = {}
        local bb = { paintBorder = function(_bb, x, y, w, h, width, color)
            drawn[#drawn + 1] = string.format("%d,%d %dx%d %d %s", x, y, w, h, width, color)
        end }
        module:paintTo(bb, 5, 0)
        TestRunner:assertEqual(table.concat(drawn, " | "), "202,237 406x186 4 white | 203,238 404x184 2 black",
            "black between two white lines, outside the part and none of it covered")
        -- another page: nothing to draw, and it comes off as a page that is left takes every mark with it
        ui.view.state.page = 8
        module:paintTo(bb, 0, 0)
        TestRunner:assertEqual(#drawn, 2)
        SelectionMark.onPage(8)
        TestRunner:assertEqual(SelectionMark.shown(), false)
        TestRunner:assertEqual(next(ui.view.view_modules), nil, "KOReader draws nothing of ours any more")
        -- it is no selection: a word the reader holds since does not leave the line standing
        ui = pagedReader()
        SelectionMark.show(ui, { place = place })
        ui.highlight.hold_pos = { x = 1, y = 1 }
        TestRunner:assertEqual(SelectionMark.clear(), true)
        TestRunner:assertEqual(next(ui.view.view_modules), nil)
        -- a part that is not in view: no line, and nothing left behind
        ui = pagedReader()
        ui.view.state.page = 9
        TestRunner:assertEqual(SelectionMark.show(ui, { place = place }), false)
        TestRunner:assertEqual(next(ui.view.view_modules), nil)
        TestRunner:assertEqual(SelectionMark.shown(), false)
        -- a whole page has no place: nothing is drawn around it
        TestRunner:assertEqual(SelectionMark.show(pagedReader(), {}), false)
        -- the mark of a selection takes it off as any other
        ui = pagedReader()
        SelectionMark.show(ui, { place = place })
        SelectionMark.show(ui, { pos0 = { page = 7 }, pos1 = { page = 7 }, sboxes = { { x = 1, y = 2, w = 3, h = 4 } } })
        TestRunner:assertEqual(next(ui.view.view_modules), nil, "one mark at a time")
        TestRunner:assertTrue(ui.view.highlight.temp[7] ~= nil)
        SelectionMark.clear()
    end)
    for _i, name in ipairs({ "ffi/blitbuffer", "ui/size" }) do package.loaded[name] = had[name] end
    if not ok then error(err, 0) end
end)

TestRunner:test("who shows the mark and who takes it off", function()
    local dialogs = read("koassistant/ui/dialogs.lua")
    -- shown where a run becomes the popup's
    local eligible = dialogs:find("temp_config.features._minimal_popup_eligible = true", 1, true)
    local show = dialogs:find('require("koassistant.ui.selection_mark").show(ui,', 1, true)
    TestRunner:assertTrue(eligible ~= nil and show ~= nil and show > eligible and show - eligible < 800,
        "the dispatch marks the selection where it makes the run a popup run")
    TestRunner:assertTrue(dialogs:find("show(ui, picture and { place = picture.place }", show - 60, true) ~= nil,
        "and the part of a page that was picked")
    -- taken off: the full window opens instead, the answer is kept at once, the run ends with no answer
    local _s, clears = dialogs:gsub('require%("koassistant%.ui%.selection_mark"%)%.clear%(%)', "")
    TestRunner:assertEqual(clears, 3, "the three ends of a popup run that are not the popup")
    local popup = read("koassistant/ui/minimal_popup.lua")
    local close = popup:match("function MinimalPopup:onCloseWidget%(%)(.-)\nend\n")
    TestRunner:assertTrue(close ~= nil and close:find("selection_mark", 1, true) ~= nil and close:find("reopening", 1, true) ~= nil,
        "the popup takes it off when it closes, unless the same answer is shown again")
    local kept = popup:match("function MinimalPopup:setKept%(kept%)(.-)\nend\n")
    TestRunner:assertTrue(kept ~= nil and kept:find("self:setHighlighted(kept)", 1, true) ~= nil,
        "a kept answer's passage is a highlight")
    local highlighted = popup:match("function MinimalPopup:setHighlighted%(yes%)(.-)\nend\n")
    TestRunner:assertTrue(highlighted ~= nil and highlighted:find("SelectionMark.clear()", 1, true) ~= nil
        and highlighted:find("SelectionMark.show(self.ui, self.selection_data)", 1, true) ~= nil,
        "a passage that is a highlight: the mark comes off, and goes back on when it is none any more")
    TestRunner:assertTrue(popup:find('selection_mark").boxes(self.ui, self.selection_data)', 1, true) ~= nil,
        "the popup asks the module where what it is about stands")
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
package.loaded["device"] = saved_device
package.loaded["koassistant.ui.selection_mark"] = saved_mark

return TestRunner:summary()
