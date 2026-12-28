-- The minimal popup (B695; the maintainer, 2026-11-17: "minimal popup can go
-- to edges? or close to edges. perhaps make scrollable if no room?"). The
-- popup shows an answer the way the window a tap opens would, in a box as
-- wide as the chat window or in a panel at the foot of the screen; an answer
-- taller than its cap scrolls, or goes to the full window in "When it fits".
-- Here: where the text sits (pure), which answers are shown (the flow on
-- stand-ins for KOReader's widgets), and the wiring between the files. The
-- real widgets are tests/scenarios/s15_minimal_popup.lua.
--
-- Run: lua tests/unit/test_minimal_popup.lua  (or lua tests/run_tests.lua --unit)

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

-- the panel's two widgets, which the shared mock has no stub for
local stubbed = {}
for _i, name in ipairs({ "ui/widget/container/bottomcontainer", "ui/widget/linewidget",
        "ui/widget/textwidget", "ui/widget/overlapgroup", "ui/event" }) do
    if not package.loaded[name] then
        local C = {}
        function C:new(o) return setmetatable(o or {}, { __index = self }) end
        package.loaded[name] = C
        stubbed[#stubbed + 1] = name
    end
end

local MinimalPopup = require("koassistant.ui.minimal_popup")
local Viewer = require("koassistant.ui.chatgptviewer")
local UIManager = require("ui/uimanager")

-- The suite runs every file in one process and several files swap the device
-- mock, so each module holds whichever screen was loaded when IT was: the
-- tables completed here are the ones the two modules under test captured,
-- found among their upvalues. Everything added is taken away at the end.
local function captured(fn, name)
    for i = 1, 80 do
        local n, v = debug.getupvalue(fn, i)
        if not n then return nil end
        if n == name then return v end
    end
end
local added = {}
local function add(tbl, key, value)
    if tbl[key] == nil then
        tbl[key] = value
        added[#added + 1] = { tbl, key }
    end
end
local Device = assert(captured(MinimalPopup.init, "Device"), "the popup's device")
local Screen = assert(captured(MinimalPopup.init, "Screen"), "the popup's screen")
local Size = assert(captured(MinimalPopup.init, "Size"), "the popup's sizes")
add(Device, "isTouchDevice", function() return false end)
add(Device, "hasKeys", function() return false end)
add(Screen, "getWidth", function() return 800 end)
add(Screen, "getHeight", function() return 600 end)
add(Screen, "scaleBySize", function(_self, n) return n end)
add(Size, "radius", { window = 0 })
add(Size, "border", { window = 1 })
add(Size, "line", { thick = 1 })
add(Size, "padding", { small = 0 })
add(Size.padding, "small", 0)
add(UIManager, "setDirty", function() end)
-- a frame measures itself: the one every case below is painted as (`painted`)
add(assert(captured(MinimalPopup.init, "FrameContainer"), "the popup's frame class"), "getSize", function()
    return { w = 600, h = 200 }
end)
add(assert(captured(MinimalPopup.init, "Geom")), "copy", function(self)
    return setmetatable({ x = self.x, y = self.y, w = self.w, h = self.h }, getmetatable(self))
end)
-- the chat window's side: its fit scales a font size, its inset is two sizes
add(assert(captured(Viewer._fitContent, "Screen"), "the chat window's screen"), "scaleBySize", function(_self, n) return n end)
add(Viewer, "text_padding", 0)
add(Viewer, "text_margin", 0)

print("")
print(string.rep("=", 50))
print("  Unit Tests: the minimal popup")
print(string.rep("=", 50))

local function read(path)
    local f = assert(io.open(PLUGIN_DIR .. "/" .. path, "r"))
    local s = f:read("*a")
    f:close()
    return s
end

TestRunner:test("where the text sits: the box is KOReader's dictionary window's width, the panel the screen's", function()
    -- a 1072x1448 screen: KOReader leaves 143 beside its dictionary window (its
    -- 80 screen units there), the chat window's text inset 22, a border of 2
    local box = MinimalPopup.geometry("box", 1072, 1448, 143, 22, 2)
    TestRunner:assertEqual(box.text_w, 1072 - 143 - 4 - 44,
        "the dictionary window's width, its border inside it as KOReader's is, the chat window's inset")
    TestRunner:assertEqual(box.text_w + 44 + 4, 929, "the frame is exactly that window's width")
    TestRunner:assertEqual(box.text_w < 1018 - 44, true, "narrower than the chat window's text (1018 wide there)")
    TestRunner:assertEqual(box.border, 2)
    TestRunner:assertEqual(box.panel, false)
    TestRunner:assertEqual(box.cap, math.floor(1448 * 0.45), "the text's height cap")
    local panel = MinimalPopup.geometry("panel", 1072, 1448, 143, 22, 2)
    TestRunner:assertEqual(panel.text_w, 1072 - 44, "edge to edge, the same inset")
    TestRunner:assertEqual(panel.border, 0, "no frame, a rule above it")
    TestRunner:assertEqual(panel.panel, true)
    TestRunner:assertEqual(panel.cap, box.cap, "one cap for both shapes")
    TestRunner:assertEqual(MinimalPopup.geometry(nil, 1072, 1448, 143, 22, 2).panel, false, "the box when no shape is named")
    TestRunner:assertEqual(MinimalPopup.geometry("sideways", 1072, 1448, 143, 22, 2).panel, false, "and for a shape that is not one")
    -- a kept note shown again may be taller: the caller says how much of the screen
    TestRunner:assertEqual(MinimalPopup.geometry("box", 1072, 1448, 143, 22, 2, MinimalPopup.NOTE_CAP).cap, math.floor(1448 * 0.8))
    TestRunner:assertEqual(MinimalPopup.geometry("panel", 1072, 1448, 143, 22, 2, 0.8).cap, math.floor(1448 * 0.8))
end)

TestRunner:test("the box's width is KOReader's own rule for its dictionary window", function()
    TestRunner:assertEqual(MinimalPopup.SIDE, 80, "the screen units KOReader leaves beside its dictionary window")
    -- held against the installed app's source, when there is one to read
    local f = io.open("/Applications/KOReader.app/Contents/koreader/frontend/ui/widget/dictquicklookup.lua", "r")
    if f then
        local src = f:read("*a")
        f:close()
        TestRunner:assertEqual(src:find("Screen:getWidth() - Screen:scaleBySize(80)", 1, true) ~= nil, true,
            "KOReader's dictionary window is still the screen's width less 80 of its units")
    end
end)

TestRunner:test("how wide a short answer's text needs to be: its widest line, with the indent on its own side", function()
    -- two short lines in a text area 900 wide
    TestRunner:assertEqual(MinimalPopup.snugWidth({ { x0 = 0, x1 = 300 }, { x0 = 0, x1 = 420.4 } }, 900, 0), 422,
        "the widest line, a pixel more")
    -- a list item keeps its indent on the left, a right-to-left line its own on the right
    TestRunner:assertEqual(MinimalPopup.snugWidth({ { x0 = 30, x1 = 330 } }, 900, 0), 331, "a list's indent")
    TestRunner:assertEqual(MinimalPopup.snugWidth({ { x0 = 570, x1 = 870 } }, 900, 0), 331, "a right-to-left line's")
    -- a centred line counts as wider than it is: the box is only left wider
    TestRunner:assertEqual(MinimalPopup.snugWidth({ { x0 = 300, x1 = 600 } }, 900, 0), 601)
    -- never under the least
    TestRunner:assertEqual(MinimalPopup.snugWidth({ { x0 = 0, x1 = 40 } }, 900, 250), 250, "a word: the least")
    -- lines that fill the area keep it
    TestRunner:assertEqual(MinimalPopup.snugWidth({ { x0 = 0, x1 = 899.5 }, { x0 = 0, x1 = 100 } }, 900, 0), nil,
        "a text that wraps keeps the width")
    TestRunner:assertEqual(MinimalPopup.snugWidth({ { x0 = 0, x1 = 100 } }, 900, 950), nil, "a least wider than the area")
    -- worth a new layout only where it saves at least `gain` (a finger)
    TestRunner:assertEqual(MinimalPopup.snugWidth({ { x0 = 0, x1 = 800 } }, 900, 0, 106), nil,
        "a paragraph whose widest line comes within a word of the width keeps it")
    TestRunner:assertEqual(MinimalPopup.snugWidth({ { x0 = 0, x1 = 700 } }, 900, 0, 106), 701)
    -- nothing measured
    TestRunner:assertEqual(MinimalPopup.snugWidth({}, 900, 0), nil)
    TestRunner:assertEqual(MinimalPopup.snugWidth(nil, 900, 0), nil)
    TestRunner:assertEqual(MinimalPopup.snugWidth({ { word = "x" }, "x" }, 900, 0), nil, "no box on a line")
end)

TestRunner:test("where a box stands across the screen: under the selection's middle, kept off the screen's edges", function()
    -- a screen 1072 wide, 71 kept at each side (KOReader's dictionary window's)
    TestRunner:assertEqual(MinimalPopup.boxLeft(500, 300, 1072, 71), 350, "its middle under the selection's")
    TestRunner:assertEqual(MinimalPopup.boxLeft(60, 300, 1072, 71), 71, "a word near the left edge: the box stops at the margin")
    TestRunner:assertEqual(MinimalPopup.boxLeft(1050, 300, 1072, 71), 1072 - 71 - 300, "near the right edge")
    -- the box as wide as it gets: the middle of the screen, wherever the selection is
    TestRunner:assertEqual(MinimalPopup.boxLeft(100, 929, 1072, 71), 71)
    TestRunner:assertEqual(MinimalPopup.boxLeft(1000, 929, 1072, 71), 72, "(a pixel of play: 143 does not halve)")
    TestRunner:assertEqual(MinimalPopup.boxLeft(500, 1000, 1072, 71), 36, "wider than the room between the margins")
    TestRunner:assertEqual(MinimalPopup.boxLeft(nil, 300, 1072, 71), 386, "no selection known: the middle")
end)

-- ── The flow, on stand-ins ──────────────────────────────────────────────────
-- A content widget the way the chat window's builder returns one: an HTML
-- view that needs `needs` pixels (one page when the area is tall enough), or
-- a plain widget of `lines` lines
local built = {}
local function htmlWidget(needs)
    return function(width, height)
        local w = { width = width, height = height, freed = false }
        w.htmlbox_widget = { page_count = needs <= height and 1 or math.ceil(needs / height), free = function() w.freed = true end }
        function w.getSinglePageHeight() return needs <= height and needs or nil end
        built[#built + 1] = w
        return w
    end
end
local function plainWidget(lines, line_h)
    return function(width, height)
        local w = { width = width, height = height, freed = false }
        w.text_widget = { getAllLineCount = function() return lines end, free = function() w.freed = true end }
        function w.getLineHeight() return line_h end
        built[#built + 1] = w
        return w
    end
end
local function history(text)
    return { getMessages = function()
        return { { role = "user", content = "q" }, { role = "assistant", content = text } }
    end }
end

-- KOReader's Widget:new runs init; the mock's class stub does not
local real_new, real_show = MinimalPopup.new, UIManager.show
local shown, on_page  -- the window shown last, and the popup shown last (a menu stands over it)
local function withWidgets(fn)
    MinimalPopup.new = function(self, o)
        local p = real_new(self, o)
        p.key_events = p.key_events or {}
        p:init()
        return p
    end
    UIManager.show = function(_self, w)
        shown = w
        if w.frame then on_page = w end
    end
    shown, on_page, built = nil, nil, {}
    local ok, err = pcall(fn)
    MinimalPopup.new, UIManager.show = real_new, real_show
    if not ok then error(err, 0) end
end

local CAP = math.floor(Screen:getHeight() * MinimalPopup.CAP)

TestRunner:test("an answer that fits is shown as tall as it is, in the chat window's own drawing", function()
    withWidgets(function()
        local asked = {}
        local viewer = { markdown_font_size = 20, answerWidget = function(_self, text, w, h, dialog)
            asked[#asked + 1] = { text = text, w = w, dialog = dialog }
            return htmlWidget(100)(w, h)
        end }
        local ok = MinimalPopup.showForResponse({ history = history("**An answer.**"), viewer = viewer, only_if_fits = true })
        TestRunner:assertEqual(ok, true)
        TestRunner:assertTrue(shown ~= nil and shown.scroll_w ~= nil, "the popup is shown")
        TestRunner:assertEqual(asked[1].text, "**An answer.**", "the answer as the model wrote it: the window's pipeline draws it")
        TestRunner:assertEqual(asked[1].dialog, shown, "the content widget belongs to the popup (its scrolling redraws the popup)")
        TestRunner:assertEqual(shown:hasOverflow(), false)
        TestRunner:assertTrue(shown.text_h < CAP and shown.text_h >= 100, "as tall as the answer needs (" .. tostring(shown.text_h) .. ")")
        TestRunner:assertEqual(shown.scroll_w.onTapScrollText(), false, "a tap inside is the popup's (it opens the full window), not a scroll step")
        -- the layouts tried on the way are let go
        local kept = 0
        for _i, w in ipairs(built) do if not w.freed then kept = kept + 1 end end
        TestRunner:assertEqual(kept, 1, "one content widget is kept of " .. #built)
    end)
end)

TestRunner:test("When it fits hands an answer taller than the cap back; Always shows it, scrolling", function()
    withWidgets(function()
        local viewer = { markdown_font_size = 20, answerWidget = function(_self, _text, w, h) return htmlWidget(CAP * 3)(w, h) end }
        local ok = MinimalPopup.showForResponse({ history = history("long"), viewer = viewer, only_if_fits = true })
        TestRunner:assertEqual(ok, false, "the caller opens the full window")
        TestRunner:assertEqual(shown, nil, "nothing is shown")
        for _i, w in ipairs(built) do TestRunner:assertEqual(w.freed, true, "what the layout made is released") end
    end)
    withWidgets(function()
        local viewer = { markdown_font_size = 20, answerWidget = function(_self, _text, w, h) return htmlWidget(CAP * 3)(w, h) end }
        local ok = MinimalPopup.showForResponse({ history = history("long"), viewer = viewer })
        TestRunner:assertEqual(ok, true)
        TestRunner:assertTrue(shown ~= nil and shown:hasOverflow(), "shown, and it scrolls")
        TestRunner:assertEqual(shown.text_h, CAP, "at its cap")
    end)
end)

TestRunner:test("a caller's own drawing at the popup's size; a popup built for a caller that shows it (B895)", function()
    withWidgets(function()
        local drawn = {}
        local viewer = { markdown_font_size = 20, answerWidget = function() error("the caller's drawing, not the answer's") end }
        local ok, popup = MinimalPopup.showForResponse({ text = "an entry", viewer = viewer, unshown = true,
            content = function(w, h, dialog, font_size)
                drawn[#drawn + 1] = { dialog = dialog, font_size = font_size }
                return htmlWidget(100)(w, h)
            end })
        TestRunner:assertEqual(ok, true)
        TestRunner:assertTrue(popup ~= nil and popup.scroll_w ~= nil, "built")
        TestRunner:assertEqual(shown, nil, "not shown: KOReader's showDict shows the window it built")
        TestRunner:assertEqual(drawn[1].dialog, popup, "the drawing belongs to the popup")
        TestRunner:assertEqual(drawn[1].font_size, 20, "the chat window's size where the popup has none of its own")
        TestRunner:assertEqual(popup:getInitialVisibleArea(), nil, "asked by KOReader's showDict: known at the first paint only")
    end)
end)

TestRunner:test("the plain-text view fits and overflows by its lines", function()
    withWidgets(function()
        local viewer = { markdown_font_size = 20, answerWidget = function(_self, _text, w, h) return plainWidget(3, 20)(w, h) end }
        TestRunner:assertEqual(MinimalPopup.showForResponse({ history = history("short"), viewer = viewer, only_if_fits = true }), true)
        TestRunner:assertEqual(shown.text_h, 60, "three lines tall")
        TestRunner:assertEqual(shown:hasOverflow(), false)
    end)
    withWidgets(function()
        local viewer = { markdown_font_size = 20, answerWidget = function(_self, _text, w, h) return plainWidget(200, 20)(w, h) end }
        TestRunner:assertEqual(MinimalPopup.showForResponse({ history = history("long"), viewer = viewer, only_if_fits = true }), false)
        TestRunner:assertEqual(MinimalPopup.showForResponse({ history = history("long"), viewer = viewer }), true)
        TestRunner:assertEqual(shown:hasOverflow(), true)
    end)
end)

-- A Markdown view whose page holds lines this wide (from the area's left
-- edge), 30 pixels each: a line wider than the area less `slack` breaks in
-- two there. The scroll bar's room (18) beside the text, as KOReader's has it
local function linedWidget(widths, slack)
    return function(width, height)
        local inner_w = width - 18
        local lines = {}
        for _i, lw in ipairs(widths) do
            if lw + (slack or 0) <= inner_w then
                lines[#lines + 1] = { x0 = 0, x1 = lw }
            else
                lines[#lines + 1] = { x0 = 0, x1 = inner_w }
                lines[#lines + 1] = { x0 = 0, x1 = 30 }
            end
        end
        local needs = #lines * 30
        local w = { width = width, height = height, freed = false }
        w.htmlbox_widget = {
            page_count = needs <= height and 1 or 2, page_number = 1,
            dimen = { w = inner_w, h = height },
            document = { openPage = function()
                return { getPageText = function() return lines end, close = function() end }
            end },
            free = function() w.freed = true end,
        }
        function w.getSinglePageHeight() return needs <= height and needs or nil end
        built[#built + 1] = w
        return w
    end
end
local function showLined(widths, slack, style, keeps)
    local viewer = { markdown_font_size = 20, answerWidget = function(_self, _text, w, h)
        return linedWidget(widths, slack)(w, h)
    end }
    if keeps then
        viewer.canKeepNote, viewer.saveToNote = function() return true end, function() end
        viewer.dropNote = viewer.saveToNote
    end
    MinimalPopup.showForResponse({ history = history("a"), viewer = viewer, style = style })
end
-- the box's text area on this screen: 800 less KOReader's 80 beside its
-- dictionary window, less a border of 1 on each side (no inset here)
local BOX_TEXT_W = 800 - 80 - 2

TestRunner:test("a short answer's box is as narrow as its widest line, laid out again at that width", function()
    withWidgets(function()
        showLined({ 400, 300 }, nil, nil, true)
        TestRunner:assertEqual(shown.keep ~= nil and shown.hugs_text, true)
        TestRunner:assertEqual(shown.scroll_w.width, 401 + 18, "the widest line, a pixel more, and the scroll bar's room")
        -- the frame's padding on the scroll bar's side gives way to the bar's room (here no padding at all)
        TestRunner:assertEqual(shown.frame.padding_right, 0, "no more blank beside the text than on its other side")
        TestRunner:assertEqual(#built > 1 and built[#built] == shown.scroll_w, true, "the narrower layout is the one shown")
        local kept = 0
        for _i, w in ipairs(built) do if not w.freed then kept = kept + 1 end end
        TestRunner:assertEqual(kept, 1, "the wider layouts are let go")
    end)
    withWidgets(function()
        -- nothing to keep: the menu's three bars fill the sign's box, where a plus has one thin stroke,
        -- so the last letter ends before that box (22 wide here, 18 of it in the scroll bar's room)
        showLined({ 400, 300 })
        TestRunner:assertEqual(shown.keep == nil and shown.hugs_text, true)
        TestRunner:assertEqual(shown.scroll_w.width, 401 + 18, "the text as wide as ever")
        TestRunner:assertEqual(shown.frame.padding_right, 22 - 18, "and clear of the bars")
    end)
    withWidgets(function()
        showLined({ BOX_TEXT_W - 18, 100 })
        TestRunner:assertEqual(shown.hugs_text, nil, "a line that fills the box keeps it")
        TestRunner:assertEqual(shown.scroll_w.width, BOX_TEXT_W)
        TestRunner:assertEqual(shown.frame.padding_right, nil, "and the frame's own padding")
    end)
    withWidgets(function()
        -- the narrower layout would break the line: the box keeps its width
        showLined({ 400 }, 5)
        TestRunner:assertEqual(shown.hugs_text, nil, "a layout with other lines is not kept")
        TestRunner:assertEqual(shown.scroll_w.width, BOX_TEXT_W)
        local kept = 0
        for _i, w in ipairs(built) do if not w.freed then kept = kept + 1 end end
        TestRunner:assertEqual(kept, 1, "and is let go")
    end)
    withWidgets(function()
        -- a text that scrolls keeps the box
        showLined({ 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100 })
        TestRunner:assertEqual(shown:hasOverflow(), true)
        TestRunner:assertEqual(shown.scroll_w.width, BOX_TEXT_W, "a text that scrolls keeps the box's width")
    end)
    withWidgets(function()
        showLined({ 400 }, nil, "panel")
        TestRunner:assertEqual(shown.scroll_w.width, 800, "the panel keeps the screen's width")
    end)
end)

TestRunner:test("a box hugging a short answer is never narrower than three fingers", function()
    -- a screen of 254 dpi: a finger is about 90 pixels
    Screen.getDPI = function() return 254 end
    local finger = MinimalPopup.fingerSize(254)
    local ok, err = pcall(withWidgets, function()
        showLined({ 60 })
        TestRunner:assertEqual(shown.hugs_text, true)
        TestRunner:assertEqual(shown.scroll_w.width + shown.frame.padding_right + 2, 3 * finger,
            "the frame is three fingers wide (its border of 1 counted)")
    end)
    Screen.getDPI = nil
    if not ok then error(err, 0) end
end)

TestRunner:test("the shape is the caller's: the box unless the panel is asked for", function()
    for _i, case in ipairs({ { nil, true }, { "box", true }, { "panel", false }, { "nonsense", true } }) do
        withWidgets(function()
            local viewer = { answerWidget = function(_self, _text, w, h) return htmlWidget(50)(w, h) end }
            MinimalPopup.showForResponse({ history = history("a"), viewer = viewer, style = case[1] })
            TestRunner:assertEqual(shown.movable ~= nil, case[2], "style " .. tostring(case[1]))
        end)
    end
end)

TestRunner:test("nothing to show: no answer, an empty one", function()
    withWidgets(function()
        local viewer = { answerWidget = function() error("never asked") end }
        TestRunner:assertEqual(MinimalPopup.showForResponse({ history = history(""), viewer = viewer }), false)
        TestRunner:assertEqual(MinimalPopup.showForResponse({ history = history("  \n "), viewer = viewer }), false)
        TestRunner:assertEqual(MinimalPopup.showForResponse({ viewer = viewer }), false)
        TestRunner:assertEqual(shown, nil)
    end)
end)

TestRunner:test("a caller with no chat window gets plain text: the text-mode steps, then the trim", function()
    withWidgets(function()
        local ScrollText = require("ui/widget/scrolltextwidget")
        local real = ScrollText.new
        local given
        ScrollText.new = function(_self, o)
            given = o
            return plainWidget(2, 20)(o.width, o.height)
        end
        local ok, err = pcall(function()
            TestRunner:assertEqual(MinimalPopup.showForResponse({ history = history("**Bold** answer.\n\n"), features = {} }), true)
            TestRunner:assertTrue(given.text:find("%*%*") == nil, "the Markdown marks are stripped")
            TestRunner:assertTrue(given.text:find("%s$") == nil, "and the trailing line break is gone")
            TestRunner:assertEqual(given.dialog, shown)
        end)
        ScrollText.new = real
        if not ok then error(err, 0) end
    end)
end)

-- ── The wiring ──────────────────────────────────────────────────────────────
TestRunner:test("the response dialog hands the popup its chat window and the reader's shape", function()
    local src = read("koassistant/ui/dialogs.lua")
    local a = assert(src:find('require("koassistant.ui.minimal_popup").showForResponse({', 1, true))
    local call = src:sub(a, src:find("\n        })\n", a, true))
    TestRunner:assertTrue(call:find("viewer = chatgpt_viewer,", 1, true) ~= nil, "the window a tap opens")
    TestRunner:assertTrue(call:find("style = mp_f.minimal_popup_style,", 1, true) ~= nil, "the shape setting")
    TestRunner:assertTrue(call:find('only_if_fits = require("koassistant.core.constants").minimalPopupMode(mp_f) == "short",', 1, true) ~= nil,
        "When it fits is read through the one function that knows the view's default")
    local schema = read("koassistant/ui/settings_schema.lua")
    local row = schema:match('id = "minimal_popup_style",(.-)help_text')
    TestRunner:assertTrue(row ~= nil and row:find('default = "box"', 1, true) ~= nil, "the box is the default shape")
    for style in pairs(MinimalPopup.STYLES) do
        TestRunner:assertTrue(row:find('value = "' .. style .. '"', 1, true) ~= nil, "the setting offers " .. style)
    end
    -- the tile's long press has that Settings screen's own short panel, the
    -- shape's choices side by side there (koassistant/ui/quick_panel.lua)
    local page = require("koassistant.ui.settings_schema"):getItemById("minimal_popup_settings")
    TestRunner:assertTrue(table.concat(page.quick[1], " "):find("minimal_popup_style", 1, true) ~= nil
        and row:find("quick_choices = true,", 1, true) ~= nil,
        "and so does the tile's long press, from the same row")
    TestRunner:assertTrue(read("koassistant/ui/panel_tiles.lua"):match('id = "minimal_popup",.-panel = "([%w_]+)"') == "minimal_popup_settings",
        "which is the screen's panel")
    -- asked when the popup's own settings panel closes: the rule the dispatch sent the answer here by
    TestRunner:assertTrue(call:find("off = function()", 1, true) ~= nil
        and call:find("return not Constants.answersInPopup(gf, note_action)", 1, true) ~= nil,
        "the popup can ask whether the settings still put this action's answers in it")
    local gate = src:match("local popup_run = false\n(.-)local dict_open = false")
    TestRunner:assertTrue(gate ~= nil and gate:find('require("koassistant.core.constants").answersInPopup(f, prompt.id)', 1, true) ~= nil,
        "the dispatch asks the same function")
end)

TestRunner:test("whether an action's answers arrive in the popup: the view on and the action on its list", function()
    local Constants = require("koassistant.core.constants")
    TestRunner:assertEqual(Constants.answersInPopup(nil, "translate"), true, "as shipped: Translate")
    TestRunner:assertEqual(Constants.answersInPopup({}, "quick_define"), true)
    TestRunner:assertEqual(Constants.answersInPopup({}, "explain"), false, "an action not on the list")
    TestRunner:assertEqual(Constants.answersInPopup({ minimal_popup_mode = "off" }, "translate"), false, "the view off")
    TestRunner:assertEqual(Constants.answersInPopup({ minimal_popup_mode = "short" }, "translate"), true)
    TestRunner:assertEqual(Constants.answersInPopup({ minimal_popup_actions = { "explain" } }, "explain"), true, "the reader's list")
    TestRunner:assertEqual(Constants.answersInPopup({ minimal_popup_actions = { "explain" } }, "translate"), false)
    TestRunner:assertEqual(Constants.answersInPopup({ minimal_popup_actions = {} }, "translate"), false, "an emptied list")
    TestRunner:assertEqual(Constants.answersInPopup({}, nil), false, "no action")
end)

TestRunner:test("the popup builds no HTML of its own; the chat window has one builder per view", function()
    local popup = read("koassistant/ui/minimal_popup.lua")
    TestRunner:assertTrue(popup:find("ScrollHtmlWidget:new", 1, true) == nil and popup:find("HtmlBoxWidget", 1, true) == nil
        and popup:find("TextBoxWidget:new", 1, true) == nil,
        "so every HTML widget still gets the fonts' folder (B694) from the one place that builds them")
    local viewer = read("koassistant/ui/chatgptviewer.lua")
    local _, plain_sites = viewer:gsub("ScrollTextWidget:new", "")
    TestRunner:assertEqual(plain_sites, 1, "the plain-text widget is built in one place")
    local _, plain_uses = viewer:gsub("self:_plainWidget%(", "")
    TestRunner:assertEqual(plain_uses, 5, "init, update, rebuild, the translate toggle, one answer for the popup")
    local answer = viewer:match("function ChatGPTViewer:answerWidget%(text, width, height, dialog, opts%)(.-)\nend\n")
    TestRunner:assertTrue(answer ~= nil and answer:find("self:_markdownHtml(", 1, true) == nil,
        "one answer's drawing leaves the window's own state alone (its landing reads what its own pipeline call recorded)")
    TestRunner:assertTrue(answer:find("return self:_htmlWidget(html_body, width, height, dialog, font_size)", 1, true) ~= nil
        and answer:find("width, height, dialog, font_size)", 1, true) ~= nil,
        "both views are handed the window that shows them, and that window's own size for the text")
    -- the X-Ray card's popup style is this popup, shown the way an answer or
    -- a kept note is (B905): no popup, text widget or selection handling of
    -- the card's own
    local card = read("koassistant/xray/xray_card.lua")
    TestRunner:assertTrue(card:find("MinimalPopup.showForResponse({", 1, true) ~= nil
        and card:find("MinimalPopup.windowBehind({", 1, true) ~= nil, "the X-Ray card's popup style")
    TestRunner:assertTrue(card:find("MinimalPopup:new", 1, true) == nil and card:find("buildTextSelectionPopup", 1, true) == nil
        and card:find("stripMarkdown", 1, true) == nil, "on the window behind it, with nothing built by hand")
end)

TestRunner:test("the chat window's builders work for a window that is not it", function()
    -- fitContent: the viewer's own fit, with the font size given
    local tried = {}
    local w, h = Viewer.fitContent(function(height)
        tried[#tried + 1] = height
        return htmlWidget(120)(300, height)
    end, 10, 400, 400, 20)
    TestRunner:assertEqual(tried[1], 400, "laid out at the cap first")
    TestRunner:assertTrue(h >= 120 and h < 400 and w.height == h, "then at the height the text needs (" .. tostring(h) .. ")")
end)

TestRunner:test("the chat window draws a caller's own paragraphs in its Markdown view, and the text in Plain Text", function()
    local got
    local window = {
        render_markdown = true, text_align = "auto", strip_markdown_in_text_mode = true,
        configuration = { features = {} },
        _needsRtlFix = function() return false end,
        _plainText = Viewer._plainText,
        _htmlWidget = function(_self, html_body, _w, _h, _dialog, font_size)
            got = { html = html_body, font_size = font_size }
            return "html"
        end,
        _plainWidget = function(_self, text, _w, _h, _dialog, font_size)
            got = { plain = text, font_size = font_size }
            return "plain"
        end,
    }
    local page = "<p><strong>max_tokens</strong> · Terms</p><p>قنديل البحر مصباح يضيء الرصيف.</p>"
    TestRunner:assertEqual(Viewer.answerWidget(window, "**max_tokens** · Terms", 300, 200, {}, { html = page, font_size = 26 }), "html")
    TestRunner:assertTrue(got.html:find('<p style="margin-top:0"><strong>max_tokens</strong> · Terms</p>', 1, true) ~= nil,
        "the paragraphs as handed over (no Markdown reading: the underscore stays), flush with the frame's top: " .. got.html)
    TestRunner:assertTrue(got.html:find('<p dir="rtl">', 1, true) ~= nil, "each block in its own direction: " .. got.html)
    TestRunner:assertTrue(got.html:find("<em>", 1, true) == nil)
    TestRunner:assertEqual(got.font_size, 26, "at the size the other window asks for")
    -- the Plain Text view shows the text, the paragraphs are not its
    window.render_markdown = false
    TestRunner:assertEqual(Viewer.answerWidget(window, "**max_tokens** · Terms", 300, 200, {}, { html = page }), "plain")
    TestRunner:assertTrue(got.plain:find("max_tokens", 1, true) ~= nil and got.plain:find("<p>", 1, true) == nil
        and got.plain:find("**", 1, true) == nil, "the name in bold by the text widget's own marks: " .. got.plain)
end)

-- ── No blank the text does not need ─────────────────────────────────────────
-- (the maintainer, 2026-11-17: "why so much padding at top and bottom of
-- them? no need")
TestRunner:test("under a text that fits the frame pads only what the fit left out", function()
    -- an inset of 22: the fit leaves 22 under the ink, the frame adds its least
    TestRunner:assertEqual(MinimalPopup.footPadding(22, 22, 4), 4)
    TestRunner:assertEqual(MinimalPopup.footPadding(22, 30, 4), 4, "never less than the least")
    TestRunner:assertEqual(MinimalPopup.footPadding(22, 10, 4), 12, "what is missing to the inset")
    TestRunner:assertEqual(MinimalPopup.footPadding(22, 0, 4), 22, "nothing left blank (plain text, a text that scrolls): the inset")
    withWidgets(function()
        local viewer = { markdown_font_size = 20, answerWidget = function(_self, _text, w, h) return htmlWidget(100)(w, h) end }
        MinimalPopup.showForResponse({ history = history("fits"), viewer = viewer })
        local blank = shown.text_h - 100
        TestRunner:assertTrue(blank > 0, "the fit leaves the last line its leading (" .. blank .. ")")
        TestRunner:assertEqual(shown.frame.padding_bottom, MinimalPopup.footPadding(shown.frame.padding, blank, Size.padding.small),
            "the frame's foot is the inset less that blank")
    end)
    local viewer_src = read("koassistant/ui/chatgptviewer.lua")
    local answer = viewer_src:match("function ChatGPTViewer:answerWidget%(text, width, height, dialog, opts%)(.-)\nend\n")
    TestRunner:assertTrue(answer:find("flushTop(markdownHtml(", 1, true) ~= nil,
        "one answer's first block has no margin above it: the popup's frame is the blank above the text")
end)

TestRunner:test("the first block loses its top margin, and only that", function()
    local flush = Viewer._flushTop
    TestRunner:assertEqual(flush("<p>One.</p>\n<p>Two.</p>"), '<p style="margin-top:0">One.</p>\n<p>Two.</p>')
    TestRunner:assertEqual(flush('\n<p dir="rtl" style="text-align:right">One.</p>'),
        '\n<p dir="rtl" style="margin-top:0;text-align:right">One.</p>', "a style the direction pass wrote is kept")
    TestRunner:assertEqual(flush("<ul>\n<li>a</li>\n</ul>"), '<ul style="margin-top:0">\n<li>a</li>\n</ul>')
    TestRunner:assertEqual(flush("<hr/>\n<p>a</p>"), '<hr style="margin-top:0"/>\n<p>a</p>', "a tag that closes itself stays closed")
    TestRunner:assertEqual(flush("Plain words, <b>then</b> a tag."), "Plain words, <b>then</b> a tag.", "text before any tag: nothing to take off")
    TestRunner:assertEqual(flush(""), "")
end)

-- A Markdown view of lines 26 px tall (ink ends 8 px above a line's foot): a
-- page holds the whole lines its height has room for
local function pagedHtml(lines, first_page_ink)
    return function(height)
        local width = 300
        local w = { width = width, height = height, freed = false }
        local per_page = math.floor(height / 26)
        local ink = first_page_ink or (26 * math.min(per_page, lines) - 8)
        w.htmlbox_widget = {
            page_count = math.max(1, math.ceil(lines / math.max(1, per_page))),
            free = function() w.freed = true end,
            document = { openPage = function()
                return { getUsedBBox = function() return 0, 0, width, ink end, close = function() end }
            end },
        }
        function w.getSinglePageHeight() return w.htmlbox_widget.page_count == 1 and ink or nil end
        built[#built + 1] = w
        return w
    end
end

TestRunner:test("a text that scrolls gets an area as tall as its first page", function()
    built = {}
    -- 400 px hold 15 lines: their ink ends at 382, the last line's slack is 12
    local w, h = Viewer.fitContent(pagedHtml(60), 10, 400, 400, 20, true)
    TestRunner:assertEqual(h, 394, "the first page's ink and the last line's slack")
    TestRunner:assertEqual(w.height, 394)
    TestRunner:assertTrue(w.htmlbox_widget.page_count > 1, "it still scrolls")
    local kept = 0
    for _i, b in ipairs(built) do if not b.freed then kept = kept + 1 end end
    TestRunner:assertEqual(kept, 1, "the first layout is let go")
    -- the other fitted windows (a button row under their text) keep the ceiling
    local _w2, h2 = Viewer.fitContent(pagedHtml(60), 10, 400, 400, 20)
    TestRunner:assertEqual(h2, 400, "only a window that asks for it")
    -- something that cannot break went to the next page: the room stays
    local _w3, h3 = Viewer.fitContent(pagedHtml(60, 100), 10, 400, 400, 20, true)
    TestRunner:assertEqual(h3, 400, "a first page that ends far above the foot is not hugged")
    -- plain text: its whole lines
    local w4, h4 = Viewer.fitContent(function(height) return plainWidget(200, 26)(300, height) end, 10, 400, 400, 20, true)
    TestRunner:assertEqual(h4, 390, "fifteen whole lines")
    TestRunner:assertEqual(w4.height, 390)
    -- a text that fits is as before
    local _w5, h5 = Viewer.fitContent(pagedHtml(3), 10, 400, 400, 20, true)
    TestRunner:assertEqual(h5, 26 * 3 - 8 + 12)
end)

-- ── A word held in the popup ────────────────────────────────────────────────
TestRunner:test("a word or a passage held in the popup goes to the chat window's own handler", function()
    withWidgets(function()
        local got
        local viewer = {
            markdown_font_size = 20,
            answerWidget = function(_self, _text, w, h) return htmlWidget(50)(w, h) end,
            handleTextSelection = function(_self, ...) got = { n = select("#", ...), ... } end,
        }
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = viewer })
        TestRunner:assertTrue(type(shown.on_select) == "function", "the popup is given the handler")
        local cleared = false
        shown.on_select("ledger", 123, function() cleared = true end)
        TestRunner:assertEqual(got[1], "ledger")
        TestRunner:assertEqual(got[2], 123, "how long it was held decides between the lookup and the menu")
        TestRunner:assertEqual(got.n, 6)
        got[6].clear_highlight()
        TestRunner:assertEqual(cleared, true, "the highlight to clear is the popup's")
        -- and where the selection stands in the popup, for an answer shown beside it (B819)
        local boxes = { { x = 300, y = 400, w = 80, h = 28 } }
        shown.on_select("ledger", 123, function() end, boxes)
        TestRunner:assertEqual(got[6].boxes, boxes, "the popup's own place of the selection")
    end)
    -- a caller with no chat window is as before
    withWidgets(function()
        local ScrollText = require("ui/widget/scrolltextwidget")
        local real = ScrollText.new
        ScrollText.new = function(_self, o) return plainWidget(2, 20)(o.width, o.height) end
        local ok, err = pcall(function()
            MinimalPopup.showForResponse({ history = history("An answer."), features = {} })
            TestRunner:assertEqual(shown.on_select, nil)
        end)
        ScrollText.new = real
        if not ok then error(err, 0) end
    end)
end)

TestRunner:test("the chat window does with a selection made elsewhere what it does with its own", function()
    local real_build = Viewer.buildTextSelectionPopup
    local given
    Viewer.buildTextSelectionPopup = function(text, opts) given = { text = text, opts = opts } end
    local ok, err = pcall(function()
        local looked, own_cleared, popup_cleared = nil, 0, 0
        local window = {
            _ui = { dictionary = { onLookupWord = function(_d, word) looked = word end } },
            configuration = { document_path = "/books/a.epub" },
            onAskQuestion = function() end,  -- a window with a reply box
            clearTextHighlight = function() own_cleared = own_cleared + 1 end,
            showTextSelectionPopup = Viewer.showTextSelectionPopup,
            _selectionWidget = Viewer._selectionWidget,
        }
        local elsewhere = { clear_highlight = function() popup_cleared = popup_cleared + 1 end }
        -- one word: looked up, in the book the chat is about
        Viewer.handleTextSelection(window, "ledger", nil, nil, nil, nil, elsewhere)
        TestRunner:assertEqual(looked, "ledger")
        TestRunner:assertEqual(window._ui.dictionary._koassistant_lookup_book, "/books/a.epub")
        TestRunner:assertEqual(popup_cleared, 1, "the other window's highlight is cleared")
        TestRunner:assertEqual(own_cleared, 0, "not this window's, which is not on screen")
        TestRunner:assertEqual(given, nil, "no menu for a word")
        -- a passage: the selection menu, without Add to reply
        Viewer.handleTextSelection(window, "the toll ledger", nil, nil, nil, nil, elsewhere)
        TestRunner:assertEqual(given.text, "the toll ledger")
        TestRunner:assertEqual(given.opts.add_to_reply, nil, "its reply box is not on screen")
        TestRunner:assertEqual(given.opts.clear_highlight, elsewhere.clear_highlight)
        TestRunner:assertTrue(type(given.opts.append_to_notebook) == "function", "the rest of the menu is the window's")
        -- in the window itself nothing changed
        given = nil
        Viewer.handleTextSelection(window, "the toll ledger")
        TestRunner:assertTrue(type(given.opts.add_to_reply) == "function", "the window's own selection keeps Add to reply")
        given.opts.clear_highlight()
        TestRunner:assertEqual(own_cleared, 1)
    end)
    Viewer.buildTextSelectionPopup = real_build
    if not ok then error(err, 0) end
end)

-- ── The keep mark ───────────────────────────────────────────────────────────
TestRunner:test("where the popup's menu opens: outside the popup, its far edge on the popup's, under it or over it", function()
    -- KOReader's own rule for an anchored window, as MovableContainer:ensureAnchor has it
    -- (the caller prefers under): where the window's top-left corner lands
    local W, H = 1072, 1448
    local function koreader(a, w, h, mirrored)
        local left = mirrored and (a.x + a.w - w) or a.x
        if left < 0 then left = 0 elseif left + w > W then left = W - w end
        local above, below = a.y - h, H - (a.y + a.h + h)
        local top
        if below >= 0 then top = a.y + a.h
        elseif above >= 0 then top = a.y - h
        elseif above >= below then top = 0
        else top = H - h end
        return left, math.max(top, 0)
    end
    -- what a wide popup leaves free on each side of this screen
    local SIDE = 71
    local menu_w, menu_h = 584, 699
    local function opens(popup, w, mirrored)
        return koreader(MinimalPopup.menuAnchor(popup, w or menu_w, mirrored == true, W, SIDE), w or menu_w, menu_h, mirrored)
    end
    -- a box under a selected line near the page's top
    local popup = { x = 71, y = 282, w = 929, h = 145 }
    local left, top = opens(popup)
    TestRunner:assertEqual(left + menu_w, popup.x + popup.w, "the menu's right edge is the popup's: nothing sticks out past it")
    TestRunner:assertEqual(top, popup.y + popup.h, "under the popup: the answer stays whole")
    -- a box over a line at the page's foot: no room under, so over the popup, not over its text
    popup = { x = 71, y = 1155, w = 929, h = 145 }
    left, top = opens(popup)
    TestRunner:assertEqual(left + menu_w, popup.x + popup.w)
    TestRunner:assertEqual(top + menu_h, popup.y, "over the popup: its foot on the popup's head")
    -- a popup too tall for either: at the screen's edge where it covers less of the popup.
    -- A long answer high on the page: the foot of the screen, the answer's head stays readable
    popup = { x = 71, y = 200, w = 929, h = 705 }
    left, top = opens(popup)
    TestRunner:assertEqual(left + menu_w, popup.x + popup.w)
    TestRunner:assertEqual(top + menu_h, H, "at the foot of the screen")
    TestRunner:assertTrue(top > popup.y + 0.7 * popup.h, "and most of the answer stands above it")
    -- the same low on the page: the head of the screen
    popup = { x = 71, y = 595, w = 929, h = 705 }
    left, top = opens(popup)
    TestRunner:assertEqual(top, 0, "at the head of the screen")
    TestRunner:assertTrue(top + menu_h - popup.y < 0.3 * popup.h, "a little of the answer's head under it")
    -- an interface that runs right to left: the sign is in the left corner, the menu's left edge on the popup's
    popup = { x = 72, y = 282, w = 929, h = 145 }
    left, top = opens(popup, nil, true)
    TestRunner:assertEqual(left, popup.x)
    TestRunner:assertEqual(top, popup.y + popup.h)
    -- a menu as wide as the popup, the usual case: edge on edge
    TestRunner:assertEqual(opens({ x = 71, y = 282, w = 929, h = 145 }, 929), 71)
    TestRunner:assertEqual(opens({ x = 72, y = 282, w = 929, h = 145 }, 929), 72)
    -- never nearer to the screen's sides than a wide popup stands: a one-word
    -- answer's narrow popup, and the panel at the foot of the screen from edge to edge
    for _i, mirrored in ipairs({ false, true }) do
        for _j, narrow in ipairs({ { x = 71, y = 282, w = 180, h = 90 }, { x = 446, y = 282, w = 180, h = 90 }, { x = 820, y = 282, w = 180, h = 90 } }) do
            left = opens(narrow, 929, mirrored)
            TestRunner:assertTrue(left == 71 or left == 72, "the wide menu stands where a wide popup does: " .. left)
        end
        popup = { x = 0, y = 1307, w = 1072, h = 141 }
        left, top = opens(popup, nil, mirrored)
        TestRunner:assertEqual(mirrored and left or W - left - menu_w, SIDE, "a panel's menu, at the side of its sign")
        TestRunner:assertEqual(top + menu_h, popup.y, "over the panel")
    end
    left = opens({ x = 820, y = 282, w = 180, h = 90 })
    TestRunner:assertEqual(left + menu_w, 1000, "a narrower one still hangs from the popup's corner")
    -- a window too wide for the margins keeps KOReader's own rule: on the screen
    left = opens({ x = 71, y = 282, w = 180, h = 90 }, 1000)
    TestRunner:assertEqual(left, 0)
end)

TestRunner:test("where the keep mark sits: inside the frame's foot corner, flush with its inner edge", function()
    -- a box 1024 wide and 145 tall with a border of 3: a sign of 40, 2 above the foot, a finger's margin of 25
    local s = { side = 40, gap = 2, border = 3, margin = 25 }
    local place = MinimalPopup.keepPlace(1024, 145, s, false)
    TestRunner:assertEqual(place.sign.x + place.sign.w, 1024 - 3, "its right edge is the frame's inner edge")
    TestRunner:assertEqual(place.sign.y + place.sign.h, 145 - 3 - 2, "its foot just above the frame's")
    TestRunner:assertEqual(place.sign.w, 40)
    TestRunner:assertEqual(place.sign.h, 40)
    TestRunner:assertTrue(place.sign.x >= 0 and place.sign.y >= 0, "inside the frame: nothing sticks out of it")
    -- the touch zone: the sign and the margin around it, the frame's edge included
    TestRunner:assertEqual(place.zone.x, place.sign.x - 25)
    TestRunner:assertEqual(place.zone.y, place.sign.y - 25)
    TestRunner:assertEqual(place.zone.w, 40 + 50)
    TestRunner:assertEqual(place.zone.h, 40 + 50)
    -- a panel has no border: the screen's own corner
    local panel = MinimalPopup.keepPlace(1072, 139, { side = 40, gap = 2, border = 0, margin = 25 }, false)
    TestRunner:assertEqual(panel.sign.x + panel.sign.w, 1072)
    TestRunner:assertEqual(panel.sign.y + panel.sign.h, 139 - 2)
    -- a mirrored layout: the other corner
    local mirrored = MinimalPopup.keepPlace(1024, 145, s, true)
    TestRunner:assertEqual(mirrored.sign.x, 3, "flush with the left inner edge")
    TestRunner:assertEqual(mirrored.sign.y, place.sign.y)
end)

TestRunner:test("the mark's touch zone is a finger wide on any screen, grown into the popup alone (B801)", function()
    -- 9 mm in pixels: an e-reader of 300 dpi, a phone of 420, KOReader's default, none known
    TestRunner:assertEqual(MinimalPopup.fingerSize(300), 107)
    TestRunner:assertEqual(MinimalPopup.fingerSize(420), 149)
    TestRunner:assertEqual(MinimalPopup.fingerSize(160), 57)
    TestRunner:assertEqual(MinimalPopup.fingerSize(nil), 0, "no density known: the zone as the margin makes it")
    TestRunner:assertEqual(MinimalPopup.fingerSize(0), 0)
    local function with(least, mirrored, w, h)
        return MinimalPopup.keepPlace(w or 1024, h or 400,
            { side = 40, gap = 2, border = 3, margin = 25, least = least }, mirrored == true)
    end
    local plain = with(nil)
    TestRunner:assertEqual(plain.zone.w, 90)
    -- a zone already as wide as a finger is left as it is
    local same = with(80)
    TestRunner:assertEqual(same.zone.x, plain.zone.x)
    TestRunner:assertEqual(same.zone.y, plain.zone.y)
    TestRunner:assertEqual(same.zone.w, 90)
    TestRunner:assertEqual(same.zone.h, 90)
    -- a phone: 149 each way, and the sides beyond the corner where they were
    local phone = with(149)
    TestRunner:assertEqual(phone.zone.w, 149)
    TestRunner:assertEqual(phone.zone.h, 149)
    TestRunner:assertEqual(phone.zone.x + phone.zone.w, plain.zone.x + plain.zone.w, "no further past the frame's edge")
    TestRunner:assertEqual(phone.zone.y + phone.zone.h, plain.zone.y + plain.zone.h, "no further past the frame's foot")
    TestRunner:assertEqual(phone.sign.x, plain.sign.x, "the sign does not move")
    TestRunner:assertEqual(phone.sign.w, 40, "nor grow")
    -- a one-line box is lower than a finger: the zone stops at the frame's top
    local low = with(149, false, 1024, 100)
    TestRunner:assertEqual(low.zone.y, 0)
    TestRunner:assertEqual(low.zone.y + low.zone.h, 100 - 3 - 2 + 25)
    TestRunner:assertEqual(low.zone.w, 149)
    -- a mirrored layout: grown toward the popup's middle, the other way
    local mirrored, mirrored_plain = with(149, true), with(nil, true)
    TestRunner:assertEqual(mirrored.zone.x, mirrored_plain.zone.x, "its edge past the frame stays")
    TestRunner:assertEqual(mirrored.zone.w, 149)
    TestRunner:assertEqual(mirrored.zone.y, phone.zone.y)
    -- a frame narrower than a finger: the zone ends at the frame's far edge
    local narrow = with(149, false, 100, 400)
    TestRunner:assertEqual(narrow.zone.x, 0)
    local narrow_m = with(149, true, 100, 400)
    TestRunner:assertEqual(narrow_m.zone.x + narrow_m.zone.w, 100)
end)

-- A chat window whose answer can be kept: what saveToNote and dropNote were asked
local function keepingViewer(calls, needs)
    return {
        markdown_font_size = 20,
        answerWidget = function(_self, _text, w, h) return htmlWidget(needs or 100)(w, h) end,
        canKeepNote = function() return calls.can ~= false end,
        aboutWord = function(self) return self.original_highlighted_text end,
        saveToNote = function(_self, pick, opts)
            calls[#calls + 1] = { what = pick and "pick" or "save", pick = pick, opts = opts }
            if not pick and opts.on_saved then opts.on_saved({ created = true, text = "x" }) end
        end,
        dropNote = function(_self, saved)
            calls[#calls + 1] = { what = "drop", saved = saved }
            return calls.drop ~= false
        end,
    }
end
local function at(x, y)
    return { x = x, y = y, intersectWith = function(self, d)
        return self.x >= d.x and self.x <= d.x + d.w and self.y >= d.y and self.y <= d.y + d.h
    end }
end
-- What a paint leaves on the frame, which every touch is judged against. The
-- stand-in screen scales nothing: the sign is KEEP_SIDE wide, flush with the
-- frame's inner edge (a border of 1), one above its foot
local SIDE, MARGIN = MinimalPopup.KEEP_SIDE, MinimalPopup.KEEP_MARGIN
local SIGN = { x = 100 + 600 - 1 - SIDE, y = 100 + 200 - 1 - 1 - SIDE }
local ON_SIGN = { SIGN.x + SIDE / 2, SIGN.y + SIDE / 2 }
local function painted(p)
    p.frame.dimen = { x = 100, y = 100, w = 600, h = 200 }
    if p.movable then p.movable.dimen = { x = 100, y = 100, w = 600, h = 200 } end
    -- the events a hold is handed on under, as KOReader's containers pass
    -- them: the popup's own handler here (the stand-in content takes none)
    p.handleEvent = function(self, event)
        local handler = self["on" .. event.name]
        return handler and handler(self, (table.unpack or unpack)(event.args, 1, event.n)) or false
    end
end
-- (another file's stand-in for the event class may be the one loaded: its own
-- constructor is put back at the end)
local Event = package.loaded["ui/event"]
local real_event_new = Event.new
Event.new = function(_self, name, ...)
    return { name = name, args = { ... }, n = select("#", ...) }
end

TestRunner:test("an answer that can be kept carries the mark; one that cannot has the menu's sign there (B1106)", function()
    withWidgets(function()
        local calls = {}
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = keepingViewer(calls) })
        TestRunner:assertTrue(shown.keep ~= nil and shown.keep_mark ~= nil, "the mark")
        TestRunner:assertEqual(shown.kept, false, "not kept yet")
        TestRunner:assertEqual(shown.keep_mark[1].text, "+", "a plus")
        TestRunner:assertEqual(shown.keep_holder.overlap_offset[1], 600 - 1 - SIDE, "placed by the frame's own size")
        TestRunner:assertEqual(shown.frame.padding_bottom, 0, "the frame's foot is what it is without a mark")
        calls.can = false
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = keepingViewer(calls) })
        TestRunner:assertEqual(shown.keep, nil, "no selection to keep it with: no mark")
        TestRunner:assertEqual(shown.keep_mark[1].text, MinimalPopup.SIGNS.more)
        TestRunner:assertEqual(shown.keep_holder.overlap_offset[1], 600 - 1 - SIDE, "in the same corner")
        TestRunner:assertEqual(shown.frame.padding_bottom, 0)
    end)
end)

TestRunner:test("under an answer that scrolls the foot is as tall as the sign, so the scroll bar ends above it", function()
    withWidgets(function()
        local calls = {}
        MinimalPopup.showForResponse({ history = history("long"), viewer = keepingViewer(calls, CAP * 3) })
        TestRunner:assertTrue(shown:hasOverflow(), "it scrolls")
        TestRunner:assertEqual(shown.frame.padding_bottom, SIDE + 1, "the sign's box and its gap")
        -- the same under the menu's sign
        calls.can = false
        MinimalPopup.showForResponse({ history = history("long"), viewer = keepingViewer(calls, CAP * 3) })
        TestRunner:assertEqual(shown.frame.padding_bottom, SIDE + 1)
    end)
end)

TestRunner:test("a tap on the mark keeps the answer through the chat window, and takes it back out", function()
    withWidgets(function()
        local calls = {}
        local expanded = 0
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = keepingViewer(calls),
            on_expand = function() expanded = expanded + 1 end })
        local p = shown
        painted(p)
        TestRunner:assertEqual(p:onTap(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) }), true)
        TestRunner:assertEqual(calls[1].what, "save")
        TestRunner:assertEqual(calls[1].opts.popup, true, "the chat window is told the popup shows the answer: no notice, nothing to close")
        TestRunner:assertEqual(p.kept, true)
        TestRunner:assertEqual(p.keep_mark[1].text, "\u{2713}", "the mark is a tick")
        TestRunner:assertEqual(expanded, 0, "a tap on the mark does not open the full window")
        -- a finger's margin around the sign counts too, the frame's edge and just past it included
        TestRunner:assertEqual(p:onKeepMark(at(SIGN.x - MARGIN + 1, SIGN.y - MARGIN + 1)), true, "beside it, over the text's last line")
        TestRunner:assertEqual(p:onKeepMark(at(100 + 600 + 5, 100 + 200 + 5)), true, "on the frame's corner")
        TestRunner:assertEqual(p:onKeepMark(at(SIGN.x - MARGIN - 2, SIGN.y + 5)), false, "further into the text: not the mark's")
        TestRunner:assertEqual(p:onKeepMark(at(SIGN.x + 5, SIGN.y - MARGIN - 2)), false)
        -- a tap on the tick: out again
        p:onTap(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) })
        TestRunner:assertEqual(calls[2].what, "drop")
        TestRunner:assertEqual(calls[2].saved.text, "x", "the save it was kept by")
        TestRunner:assertEqual(p.kept, false)
        TestRunner:assertEqual(p.keep_mark[1].text, "+")
        -- a note that could not be taken out stays ticked
        p:onTap(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) })
        calls.drop = false
        p:onTap(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) })
        TestRunner:assertEqual(p.kept, true)
    end)
end)

TestRunner:test("on a screen whose density is known the mark takes a finger's width of the popup's corner (B801)", function()
    withWidgets(function()
        local Screen = require("device").screen
        local had = rawget(Screen, "getDPI")
        Screen.getDPI = function() return 300 end
        local calls, expanded = {}, 0
        local ok, err = pcall(function()
            MinimalPopup.showForResponse({ history = history("An answer."), viewer = keepingViewer(calls),
                on_expand = function() expanded = expanded + 1 end })
            local p = shown
            painted(p)
            local finger = MinimalPopup.fingerSize(300)
            TestRunner:assertEqual(p.keep_place.zone.w, finger, "9 mm by this screen's density")
            TestRunner:assertEqual(p.keep_place.zone.h, finger)
            -- a point that was the text's with the plain margin is the mark's now
            local x, y = SIGN.x - MARGIN - 20, SIGN.y - MARGIN - 20
            TestRunner:assertEqual(p:onKeepMark(at(x, y)), true)
            TestRunner:assertEqual(p:onTap(nil, { pos = at(x, y) }), true)
            TestRunner:assertEqual(calls[1] and calls[1].what, "save", "a tap there keeps the answer")
            TestRunner:assertEqual(expanded, 0)
            -- beyond a finger's width it is the text's again, and past the corner nothing grew
            TestRunner:assertEqual(p:onKeepMark(at(SIGN.x + SIDE + MARGIN - finger - 2, SIGN.y)), false)
            TestRunner:assertEqual(p:onKeepMark(at(SIGN.x + SIDE + MARGIN + 2, SIGN.y)), false, "past the frame's edge: as before")
            TestRunner:assertEqual(p:onKeepMark(at(SIGN.x, SIGN.y + SIDE + MARGIN + 2)), false, "past the frame's foot: as before")
        end)
        Screen.getDPI = had
        if not ok then error(err, 0) end
    end)
end)

TestRunner:test("a tap elsewhere in the popup still opens the full window", function()
    withWidgets(function()
        local calls = {}
        local expanded = 0
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = keepingViewer(calls),
            on_expand = function() expanded = expanded + 1 end })
        painted(shown)
        shown:onTap(nil, { pos = at(300, 150) })
        TestRunner:assertEqual(expanded, 1)
        TestRunner:assertEqual(#calls, 0, "nothing was saved")
    end)
end)

TestRunner:test("the window a tap opens is handed the way back: the same answer where the popup stood (B707)", function()
    withWidgets(function()
        local calls, back = {}, nil
        local viewer = keepingViewer(calls)
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = viewer, only_if_fits = true,
            on_expand = function(way) back = way end })
        local first = shown
        painted(first)
        first.home = { x = 0, y = 0 }
        first:onTap(nil, { pos = at(300, 150) })
        TestRunner:assertEqual(type(back), "function")
        -- back with nothing changed; the window it opens now is the caller's again
        local way, opened = back, 0
        TestRunner:assertEqual(way({ on_expand = function(next_way) opened, back = opened + 1, next_way end }), true)
        local second = shown
        TestRunner:assertTrue(second ~= first, "a popup of its own")
        TestRunner:assertEqual(second.stay and second.stay.x .. " " .. second.stay.top, "100 100", "at the place of the first one")
        TestRunner:assertEqual(second.viewer, viewer)
        TestRunner:assertEqual(second.kept, false)
        painted(second)
        second.home = { x = 0, y = 0 }
        second:onTap(nil, { pos = at(300, 150) })
        TestRunner:assertEqual(opened, 1, "a tap opens the window again")
        TestRunner:assertTrue(type(back) == "function" and back ~= way, "with a way back of its own")
        -- what the reader did in the window: another window object draws it,
        -- and the answer was kept as a note there
        local as_left = keepingViewer(calls)
        local note = { created = true, text = "kept in the window" }
        back({ viewer = as_left, kept = note })
        TestRunner:assertEqual(shown.viewer, as_left, "drawn by the window as the reader left it")
        TestRunner:assertEqual(shown.kept, true, "and ticked")
        shown.keep.toggle(function() end, shown)
        TestRunner:assertEqual(calls[#calls].saved, note, "a tap on the tick takes that note back out")
        -- a screen turned since: the place is the old screen's
        local had = rawget(Screen, "getWidth")
        Screen.getWidth = function() return 600 end
        local ok, err = pcall(way, {})
        local stay = shown.stay
        Screen.getWidth = had
        if not ok then error(err, 0) end
        TestRunner:assertEqual(stay, nil, "beside its words, as a first popup")
    end)
end)

TestRunner:test("no way back for a popup beside text selected in a window, nor for one no window draws", function()
    withWidgets(function()
        local handed = {}
        local function open(way) handed[#handed + 1] = way == nil and "none" or type(way) end
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = keepingViewer({}), on_expand = open,
            window_selection = { clear = function() end } })
        shown:expand()
        TestRunner:assertEqual(table.concat(handed, " "), "none")
        TestRunner:assertEqual(MinimalPopup.wayBack({}), nil, "a popup that cannot be shown again")
    end)
end)

TestRunner:test("an answer saved automatically arrives ticked; a tap takes that one out", function()
    withWidgets(function()
        local calls = {}
        local auto_saved = { created = true, text = "x" }
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = keepingViewer(calls), kept = auto_saved })
        local p = shown
        TestRunner:assertEqual(p.kept, true)
        TestRunner:assertEqual(p.keep_mark[1].text, "\u{2713}")
        painted(p)
        p:onTap(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) })
        TestRunner:assertEqual(calls[1].what, "drop")
        TestRunner:assertEqual(calls[1].saved, auto_saved)
        TestRunner:assertEqual(p.kept, false)
    end)
end)

-- The popup's one menu (B1067; the maintainer, 2026-12-24: "i was able to long press the + and pick show
-- a row of buttons, but then removing that is in a different place completely, with a lot of presses to
-- access. basically a nice unified pop up menu there that has sensible toggles is nice")

-- A chat window that knows the plugin: its settings as the Settings rows read
-- and write them, and what was asked of its panel opener
local function pluginOf(features, panels)
    local store = { features = features }
    return {
        settings = {
            data = store,
            readSetting = function(_self, key) return store[key] end,
            saveSetting = function(_self, key, value) store[key] = value end,
            flush = function() end,
        },
        updateConfigFromSettings = function() end,
        showFeaturePanel = function(_self, screen_id, opts)
            panels[#panels + 1] = { id = screen_id, opts = opts }
            return {}
        end,
    }
end
local function menuViewer(calls, features, panels, more)
    local viewer = keepingViewer(calls)
    viewer._plugin = pluginOf(features, panels or {})
    viewer.persistFeatureSetting = function(_self, key, value) features[key] = value end
    for k, v in pairs(more or {}) do viewer[k] = v end
    return viewer
end

-- What a menu says: its rows one after another ("==" the double line), the
-- buttons of one row side by side
local function said(menu)
    local out = {}
    for _i, row in ipairs(menu.buttons) do
        local texts = {}
        for _j, b in ipairs(row) do texts[#texts + 1] = b.text end
        out[#out + 1] = #row == 0 and "==" or table.concat(texts, " + ")
    end
    return table.concat(out, " | ")
end
-- A tap on the menu's button that reads so
local function tapOn(menu, text)
    for _i, row in ipairs(menu.buttons) do
        for _j, b in ipairs(row) do
            if b.text == text then return b.callback() end
        end
    end
    error("no button '" .. text .. "' in: " .. said(menu), 2)
end

local SHAPE_BOX = "● Floating box + ○ Footnote panel"
local SHAPE_PANEL = "○ Floating box + ● Footnote panel"
local SIZE_ROW = "Popup font size: as the chat window ▾"

TestRunner:test("a hold on the mark opens the popup's menu at once: what is done once, its switches, the settings", function()
    withWidgets(function()
        local calls, features = {}, {}
        local flips, on, closed = 0, false, 0
        local answer = history("An answer.")
        answer.prompt_action = "Translate"
        MinimalPopup.showForResponse({ history = answer, viewer = menuViewer(calls, features),
            on_close = function() closed = closed + 1 end,
            auto = {
                text = function() return "Auto-save Translate answers: " .. (on and "On" or "Off") end,
                flip = function() flips = flips + 1; on = not on; return on end,
            } })
        local p = shown
        painted(p)
        TestRunner:assertEqual(p:onPopupHold(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) }), true, "the hold is the mark's")
        local menu = shown
        TestRunner:assertTrue(menu ~= p, "the menu opens while the finger still rests there, not when it is lifted")
        TestRunner:assertEqual(#calls, 0, "and nothing is saved yet")
        TestRunner:assertEqual(menu.title, "Translate", "what the popup shows")
        TestRunner:assertEqual(said(menu), "Save to Note… | Edit before saving… | == | " .. SHAPE_BOX .. " | " .. SIZE_ROW
            .. " | Auto-save Translate answers: Off | == | Minimal Popup Settings…")
        TestRunner:assertEqual(menu.width, Screen:getWidth() - MinimalPopup.SIDE, "as wide as the widest box")
        -- it hangs from the popup's corner that holds the sign: KOReader's anchor, worked out
        -- from the menu's own size once its window has one (a box at 100,100, 600 by 200)
        menu.movable = { dimen = { w = 300, h = 250 } }
        local where, below = menu.anchor()
        TestRunner:assertEqual(where.x, 100 + 600 - 300, "the menu's far edge on the popup's")
        TestRunner:assertEqual(where.w, 300)
        TestRunner:assertEqual(where.y, 100, "the popup's own height: the menu goes under it or over it")
        TestRunner:assertEqual(where.h, 200)
        TestRunner:assertEqual(below, true, "under it where there is room")
        TestRunner:assertTrue(menu.anchor() ~= where,
            "a rectangle of its own at every call (KOReader writes on the one it is given)")
        -- a window whose size is not known yet: the sign's own rectangle
        menu.movable = nil
        where, below = menu.anchor()
        TestRunner:assertEqual(where.x, SIGN.x)
        TestRunner:assertEqual(where.y, SIGN.y)
        TestRunner:assertEqual(where.w, SIDE)
        TestRunner:assertEqual(below, true)
        -- what follows of that hold is swallowed, and opens nothing more
        TestRunner:assertEqual(p:onPopupHoldPan(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) }), true)
        TestRunner:assertEqual(p:onPopupHoldRelease(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) }), true)
        TestRunner:assertEqual(shown, menu)
        -- what goes into the note: the chat window's own list, over the popup, at its corner
        tapOn(menu, "Save to Note…")
        TestRunner:assertEqual(calls[1].pick, true, "the window's list of what to save")
        TestRunner:assertEqual(calls[1].opts.popup, true)
        TestRunner:assertEqual(calls[1].opts.anchor().x, SIGN.x, "which hangs from the same corner")
        TestRunner:assertEqual(calls[1].opts.extra, nil, "and is that list alone")
        TestRunner:assertEqual(closed, 0, "the popup stays under it")
        -- edited first: KOReader's note editor at once, the popup gone before it opens
        tapOn(menu, "Edit before saving…")
        TestRunner:assertEqual(calls[2].pick, "edit")
        calls[2].opts.before_edit()
        TestRunner:assertEqual(closed, 1)
        -- saved by itself from now on: this answer is kept too, and the menu stays, saying so
        tapOn(menu, "Auto-save Translate answers: Off")
        TestRunner:assertEqual(flips, 1)
        TestRunner:assertEqual(calls[3].what, "save")
        TestRunner:assertEqual(p.kept, true)
        TestRunner:assertTrue(shown ~= menu and said(shown):find("Auto-save Translate answers: On", 1, true) ~= nil, "the menu again")
        -- and off again in the same place: what was kept stays kept
        tapOn(shown, "Auto-save Translate answers: On")
        TestRunner:assertEqual(flips, 2)
        TestRunner:assertEqual(#calls, 3, "nothing saved, nothing taken out")
        TestRunner:assertEqual(p.kept, true)
        TestRunner:assertTrue(said(shown):find("Auto-save Translate answers: Off", 1, true) ~= nil)
    end)
end)

TestRunner:test("the menu's switches go both ways where they stand: the popup changes under the menu, which stays (B1067)", function()
    withWidgets(function()
        local calls, features = {}, {}
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = menuViewer(calls, features) })
        local first = shown
        painted(first)
        first:onPopupHold(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) })
        local closes = {}
        local real_close = UIManager.close
        UIManager.close = function(_um, w) closes[#closes + 1] = w end
        local ok, err = pcall(function()
            local menu = shown
            -- the shape that is on: nothing written, the same popup's menu
            tapOn(menu, "● Floating box")
            TestRunner:assertEqual(features.minimal_popup_style, nil)
            menu, closes = shown, {}
            -- the other shape
            tapOn(menu, "○ Footnote panel")
            TestRunner:assertEqual(features.minimal_popup_style, "panel", "saved")
            TestRunner:assertEqual(closes[1], menu, "the menu closes")
            TestRunner:assertTrue(on_page ~= first and on_page.style == "panel", "the answer again, in that shape")
            TestRunner:assertTrue(shown ~= on_page and said(shown):find(SHAPE_PANEL, 1, true) ~= nil, "and its menu over it, saying so")
            -- and back, one tap in the same place
            tapOn(shown, "○ Floating box")
            TestRunner:assertEqual(features.minimal_popup_style, "box")
            TestRunner:assertEqual(on_page.style, "box")
            TestRunner:assertTrue(said(shown):find(SHAPE_BOX, 1, true) ~= nil)
            -- what a held switch says is its Settings row's help
            local notes = {}
            local InfoMessage = package.loaded["ui/widget/infomessage"]
            package.loaded["ui/widget/infomessage"] = { new = function(_self, o) notes[#notes + 1] = o.text return o end }
            for _i, row in ipairs(shown.buttons) do
                if row[1] and row[1].text == "● Floating box" then row[1].hold_callback() end
            end
            package.loaded["ui/widget/infomessage"] = InfoMessage
            TestRunner:assertTrue(notes[1] ~= nil and notes[1]:find("Where the popup appears", 1, true) == 1)
        end)
        UIManager.close = real_close
        if not ok then error(err, 0) end
    end)
end)

-- (proposed with B1067, on the list the maintainer said "ok carry on" to on 2026-12-25)
TestRunner:test("a popup with nothing to keep: a tap on its sign or a hold opens the menu, a tap beside the sign the full window (B1106)", function()
    withWidgets(function()
        local calls, features = { can = false }, {}
        local expanded, cleared = 0, 0
        local answer = history("An answer.")
        answer.prompt_action = "Translate"
        local selection = { boxes = { { x = 60, y = 20, w = 300, h = 20 } }, clear = function() cleared = cleared + 1 end }
        local ran = {}
        MinimalPopup.showForResponse({ history = answer, window_selection = selection,
            viewer = menuViewer(calls, features, nil, {
                translateAgainRow = function(_self, before)
                    return { text = "Translate again with AI", callback = function() before() ran[#ran + 1] = "again" end }
                end,
            }),
            on_expand = function() expanded = expanded + 1 end })
        local p = shown
        painted(p)
        TestRunner:assertEqual(p:onTap(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) }), true)
        local menu = shown
        TestRunner:assertTrue(menu ~= p, "a tap on the sign opens it")
        TestRunner:assertEqual(expanded, 0)
        TestRunner:assertEqual(menu.title, "Translate")
        TestRunner:assertEqual(said(menu), "Translate again with AI | == | " .. SHAPE_BOX .. " | " .. SIZE_ROW
            .. " | == | Minimal Popup Settings…", "an answer's menu without what keeps it")
        shown = nil
        TestRunner:assertEqual(p:onPopupHold(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) }), true)
        TestRunner:assertTrue(shown ~= nil and shown.buttons ~= nil, "a hold too, while the finger still rests there")
        -- a switch: the answer in the other shape beside the same words, whose mark stays, and the menu over it
        tapOn(shown, "○ Footnote panel")
        TestRunner:assertTrue(on_page ~= p and on_page.style == "panel")
        TestRunner:assertEqual(on_page.window_selection, selection)
        TestRunner:assertEqual(cleared, 0, "what was selected stays marked in its window")
        TestRunner:assertTrue(said(shown):find(SHAPE_PANEL, 1, true) ~= nil)
        tapOn(shown, "Translate again with AI")
        TestRunner:assertEqual(ran[1], "again")
        TestRunner:assertEqual(#calls, 0, "nothing was saved")
        -- anywhere else inside
        painted(p)
        p:onTap(nil, { pos = at(300, 150) })
        TestRunner:assertEqual(expanded, 1, "a tap on the text opens the full window as ever")
    end)
end)

TestRunner:test("in the corner a link has its own words, the sign the rest (B1106)", function()
    withWidgets(function()
        -- the text's area at 120,120 on the screen; a link whose reach goes on under the sign
        local link = { x0 = 380, y0 = 130, x1 = 556, y1 = 154 }
        local reach = true
        local viewer = menuViewer({ can = false }, {}, nil, { answerWidget = function(_self, _text, w, h)
            local widget = htmlWidget(100)(w, h)
            widget.htmlbox_widget.dimen = { x = 120, y = 120, w = 560, h = 160 }
            widget.htmlbox_widget.getLinkByPosition = function() return reach and link or nil end
            return widget
        end })
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = viewer })
        local p = shown
        painted(p)
        local box = p.scroll_w.htmlbox_widget
        local function on(x, y) return box:getLinkByPosition({ x = x - 120, y = y - 120 }) end
        TestRunner:assertEqual(on(300, 150), link, "away from the corner nothing changes")
        local zone, sign = p.keep_place.zone, p.keep_place.sign
        TestRunner:assertEqual(on(100 + sign.x + 2, 100 + sign.y + 2), nil, "on the sign: the sign's")
        -- in the zone, left of the sign: on the link's words, and on the blank under them
        local x = 100 + zone.x + 3
        TestRunner:assertTrue(x < 100 + sign.x and x - 120 > link.x0 and x - 120 < link.x1)
        TestRunner:assertEqual(on(x, 120 + 150), link, "a finger on its words follows the link")
        TestRunner:assertEqual(on(x, 120 + 158), nil, "beside them the sign is meant")
        reach = false
        TestRunner:assertEqual(on(300, 150), nil)
    end)
end)

TestRunner:test("a tap inside is asked about first where the text has a line that reaches past it (the way back on an X-Ray card, B1143)", function()
    withWidgets(function()
        local asked, taken = {}, true
        local viewer = menuViewer({ can = false }, {}, nil, { answerWidget = function(_self, _text, w, h)
            local widget = htmlWidget(100)(w, h)
            widget.htmlbox_widget.tapBesideText = function(_box, pos) asked[#asked + 1] = pos.x .. "," .. pos.y return taken end
            return widget
        end })
        local expanded = 0
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = viewer, on_expand = function() expanded = expanded + 1 end })
        local p = shown
        painted(p)
        TestRunner:assertEqual(p:onTap(nil, { pos = at(103, 104) }), true)
        TestRunner:assertEqual(table.concat(asked, " ") .. " " .. expanded, "103,104 0", "the line's, and the entry stays closed")
        p:onTap(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) })
        TestRunner:assertEqual(#asked, 1, "the sign in the corner is the sign's")
        taken = false
        p:onTap(nil, { pos = at(300, 150) })
        TestRunner:assertEqual(#asked .. " " .. expanded, "2 1", "not the line's: the full window, as ever")
    end)
end)

TestRunner:test("a caller's own menu and shape: an X-Ray card's has no shape to pick, and the X-Ray's settings for its door (B1106)", function()
    withWidgets(function()
        local features, panels, again = { minimal_popup_style = "panel" }, {}, 0
        local viewer = menuViewer({}, features, panels)
        viewer.configuration = { document_path = "/books/a.epub" }
        MinimalPopup.showForResponse({ text = "A card.", viewer = viewer, kind = "xray", own_shape = true, keep = false,
            menu = function() return { title = "Osric Fenn", settings = function(redo)
                return { { { text = "Card Shows: First sentence ▾", callback = redo } } }
            end } end,
            again = function() again = again + 1 return false end })
        local p = shown
        painted(p)
        TestRunner:assertEqual(p.keep, nil, "no keep mark, though its window could keep an answer")
        p:onTap(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) })
        local menu = shown
        TestRunner:assertEqual(menu.title, "Osric Fenn")
        TestRunner:assertEqual(said(menu), SIZE_ROW .. " | Card Shows: First sentence ▾ | == | X-Ray Settings…")
        tapOn(menu, "Card Shows: First sentence ▾")
        TestRunner:assertEqual(again, 1, "shown again its own way")
        TestRunner:assertEqual(p.style, "box", "and not in the shape the reader's answers have")
        tapOn(menu, "X-Ray Settings…")
        TestRunner:assertEqual(panels[1].id, "xray_settings_menu")
        TestRunner:assertEqual(panels[1].opts.file, "/books/a.epub", "of the card's book")
        panels[1].opts.on_close()
        TestRunner:assertEqual(again, 2)
    end)
end)

TestRunner:test("two buttons to a row where the words have room in half the menu, in their order", function()
    withWidgets(function()
        local calls, features = {}, {}
        local WindowButtons = require("koassistant.ui.window_buttons")
        local was = WindowButtons.needOf
        local asked = {}
        WindowButtons.needOf = function(text, size) asked[size] = true return #text * 12 end
        local ok, err = pcall(function()
            MinimalPopup.showForResponse({ history = history("An answer."), viewer = menuViewer(calls, features, nil, {
                noteKind = function() return "dictionary" end,
                aboutWord = function() return "lantern" end,
                nativeDictionaryRow = function() return { text = "Open KOReader's dictionary", callback = function() end } end,
                vocabularyRow = function() return { text = "Add to the Vocabulary builder of KOReader", callback = function() end } end,
            }) })
            painted(shown)
            shown:onPopupHold(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) })
            -- (800 wide less 80, halved: 358 for each, so 29 letters of these)
            TestRunner:assertEqual(said(shown), "Save to Note… + Edit before saving… | Open KOReader's dictionary | "
                .. "Add to the Vocabulary builder of KOReader | == | " .. SHAPE_BOX .. " | " .. SIZE_ROW
                .. " | == | Dictionary Settings… + Minimal Popup Settings…")
            TestRunner:assertEqual(asked[MinimalPopup.MENU_FONT], true, "measured at the size the menu's words have")
            for _i, row in ipairs(shown.buttons) do
                for _j, b in ipairs(row) do
                    TestRunner:assertEqual(b.font_size, MinimalPopup.MENU_FONT, b.text)
                    TestRunner:assertEqual(b.font_bold, false, b.text)
                end
            end
        end)
        WindowButtons.needOf = was
        if not ok then error(err, 0) end
    end)
end)

TestRunner:test("an answer about a word: KOReader's dictionary among what is done once, before the switches", function()
    withWidgets(function()
        local calls, looked, features = {}, {}, {}
        local viewer = menuViewer(calls, features)
        viewer.original_highlighted_text = "lantern"
        viewer.configuration = { features = { short_selection_words = 1 } }
        -- the chat window's own builder: a row for a word, nothing for a passage
        viewer.nativeDictionaryRow = function(word, asked_features, ui, selection)
            looked.asked = { word = word, features = asked_features, ui = ui, selection = selection }
            if word:find(" ") then return nil end
            return { text = "Open KOReader's dictionary", callback = function() looked[#looked + 1] = word end }
        end
        local the_ui, the_selection = {}, { pos0 = "a", pos1 = "b", text = "lantern" }
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = viewer, ui = the_ui,
            selection_data = the_selection })
        local p = shown
        painted(p)
        p:onPopupHold(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) })
        TestRunner:assertEqual(looked.asked.word, "lantern", "asked for the word the answer is about")
        TestRunner:assertEqual(looked.asked.features, viewer.configuration.features)
        TestRunner:assertEqual(looked.asked.ui, the_ui)
        TestRunner:assertEqual(looked.asked.selection, the_selection, "the answer's passage goes along, for +Note on KOReader's window")
        TestRunner:assertEqual(said(shown), "Save to Note… | Edit before saving… | Open KOReader's dictionary | == | "
            .. SHAPE_BOX .. " | " .. SIZE_ROW .. " | == | Minimal Popup Settings…")
        tapOn(shown, "Open KOReader's dictionary")
        TestRunner:assertEqual(looked[1], "lantern")
        -- a word picked as a picture: with the word the answer begins with (B1101)
        local with_word = { pos0 = "a", pos1 = "b", text = "lantern" }
        viewer.notePassage = function() return with_word end
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = viewer, ui = the_ui,
            selection_data = { pos0 = "a", pos1 = "b", text = "Word on page 14", unread = true } })
        painted(shown)
        shown:onPopupHold(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) })
        TestRunner:assertEqual(looked.asked.selection, with_word)
        viewer.notePassage = nil
        -- a passage has no such row
        viewer.original_highlighted_text = "Morning came grey over the town."
        MinimalPopup.showForResponse({ history = history("Une ligne."), viewer = viewer })
        painted(shown)
        shown:onPopupHold(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) })
        TestRunner:assertEqual(said(shown):find("dictionary", 1, true), nil)
        -- a window that knows no plugin (nothing to set, no panel to open): what is done once, alone
        MinimalPopup.showForResponse({ history = history("Une ligne."), viewer = keepingViewer({}) })
        painted(shown)
        shown:onPopupHold(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) })
        TestRunner:assertEqual(said(shown), "Save to Note… | Edit before saving…")
    end)
end)

TestRunner:test("a hold anywhere else is the text's, then the box's, as before; a hold whose release never comes leaves nothing behind", function()
    withWidgets(function()
        local calls = {}
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = keepingViewer(calls) })
        local p = shown
        painted(p)
        local moved, released = 0, 0
        p.movable.onMovableHold = function() moved = moved + 1; return false end
        p.movable.onMovableHoldPan = function() return false end
        p.movable.onMovableHoldRelease = function() released = released + 1; return false end
        -- a hold on the mark whose release went to the window it opened
        p:onPopupHold(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) })
        local menu = shown
        TestRunner:assertTrue(menu ~= p, "the popup's menu")
        -- the next hold is on the text: handed on under the names the content widget knows
        local seen = {}
        local handle = p.handleEvent
        p.handleEvent = function(self, event)
            seen[#seen + 1] = event.name
            return handle(self, event)
        end
        TestRunner:assertEqual(p:onPopupHold(nil, { pos = at(300, 150) }), false)
        p:onPopupHoldPan(nil, { pos = at(320, 150) })
        p:onPopupHoldRelease("the selection's callback", { pos = at(320, 150) })
        TestRunner:assertEqual(table.concat(seen, ","), "HoldStartText,HoldPanText,HoldReleaseText")
        TestRunner:assertEqual(moved, 1, "one the text does not take is the box's")
        TestRunner:assertEqual(released, 1, "its release too: the hold before left nothing behind")
        TestRunner:assertEqual(shown, menu, "and no menu opened")
    end)
end)

-- ── a hold on white is the box's ────────────────────────────────────────────
TestRunner:test("whose a hold is: the box's wherever the finger lands on no text, the text's on a line of text", function()
    local frame = { x = 100, y = 100, w = 600, h = 200 }
    local text = { x = 125, y = 125, w = 550, h = 150 }
    -- two lines: a full one, then a short last line; a paragraph of one line further down
    local lines = {
        { x0 = 0, y0 = 0, x1 = 550, y1 = 30 },
        { x0 = 0, y0 = 30, x1 = 200, y1 = 60 },
        { x0 = 0, y0 = 90, x1 = 320, y1 = 120 },
    }
    local function owner(x, y, known)
        return MinimalPopup.holdOwner({ x = x, y = y }, frame, text, 20, known ~= false and lines or nil, 4)
    end
    TestRunner:assertEqual(owner(300, 140), "text", "on the first line")
    TestRunner:assertEqual(owner(200, 170), "text", "on the short line")
    TestRunner:assertEqual(owner(328, 170), "text", "a finger's width past its last word still counts")
    TestRunner:assertEqual(owner(400, 170), "box", "the white after a short last line")
    TestRunner:assertEqual(owner(300, 200), "box", "the white between two paragraphs")
    TestRunner:assertEqual(owner(300, 260), "box", "the white under the last line")
    TestRunner:assertEqual(owner(110, 180), "box", "the frame's own margin")
    TestRunner:assertEqual(owner(690, 110), "box")
    TestRunner:assertEqual(owner(90, 180), "box", "a strip just outside the border")
    TestRunner:assertEqual(owner(400, 315), "box", "under the frame too")
    TestRunner:assertEqual(owner(79, 180), nil, "beyond the strip: not the popup's")
    TestRunner:assertEqual(owner(400, 321), nil)
    -- a view whose lines are not known (Plain Text): its whole area is the text's, the edges still the box's
    TestRunner:assertEqual(owner(400, 170, false), "text")
    TestRunner:assertEqual(owner(300, 260, false), "text")
    TestRunner:assertEqual(owner(110, 180, false), "box")
    TestRunner:assertEqual(owner(90, 180, false), "box")
end)

TestRunner:test("a hold on white moves the box as far as the finger went; a hold on a line of text still selects", function()
    withWidgets(function()
        local calls = {}
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = keepingViewer(calls) })
        local p = shown
        painted(p)
        -- the answer's text area and its one short line, as the page engine reports them
        local reads = 0
        p.scroll_w.htmlbox_widget.dimen = { x = 125, y = 125, w = 550, h = 150 }
        p.scroll_w.htmlbox_widget.page_number = 1
        p.scroll_w.htmlbox_widget.document = { openPage = function()
            reads = reads + 1
            return { getPageText = function() return { { x0 = 0, y0 = 0, x1 = 200, y1 = 30 } } end, close = function() end }
        end }
        local box = {}
        p.movable.onMovableHold = function(_m, _arg, ges) box[#box + 1] = { "hold", ges.pos.x, ges.pos.y } return true end
        p.movable.onMovableHoldPan = function(_m, _arg, ges) box[#box + 1] = { "pan", ges.pos.x, ges.pos.y } return true end
        p.movable.onMovableHoldRelease = function(_m, _arg, ges) box[#box + 1] = { "release", ges.pos.x, ges.pos.y } return true end
        local seen = {}
        local handle = p.handleEvent
        p.handleEvent = function(self, event)
            seen[#seen + 1] = event.name
            return handle(self, event)
        end
        -- on the white after the short line, dragged 40 right and 90 up
        TestRunner:assertEqual(p:onPopupHold(nil, { pos = at(500, 140) }), true)
        p:onPopupHoldPan(nil, { pos = at(520, 100) })
        p:onPopupHoldRelease("the selection's callback", { pos = at(540, 50) })
        TestRunner:assertEqual(#seen, 0, "nothing of it reaches the text: no word is marked")
        TestRunner:assertEqual(#box, 3, "the box takes the hold, the drag and the release")
        TestRunner:assertEqual(box[1][2] .. "," .. box[1][3], "500,140", "where the finger is")
        TestRunner:assertEqual(box[3][2] .. "," .. box[3][3], "540,50")
        -- in the strip outside the border: handed over as a hold ON the border, every point moved alike
        box = {}
        p:onPopupHold(nil, { pos = at(92, 180) })
        p:onPopupHoldRelease(nil, { pos = at(92, 380) })
        TestRunner:assertEqual(box[1][2] .. "," .. box[1][3], "101,180", "a hold KOReader's container takes as on it (past its edge)")
        TestRunner:assertEqual(box[2][2] .. "," .. box[2][3], "101,380", "the same 200 down as the finger")
        TestRunner:assertEqual(#seen, 0)
        -- on the line of text: the text's, as before
        box = {}
        p:onPopupHold(nil, { pos = at(200, 140) })
        p:onPopupHoldPan(nil, { pos = at(260, 140) })
        p:onPopupHoldRelease("the selection's callback", { pos = at(260, 140) })
        TestRunner:assertEqual(table.concat(seen, ","), "HoldStartText,HoldPanText,HoldReleaseText")
        TestRunner:assertEqual(reads, 1, "the page's lines are read once")
        TestRunner:assertEqual(#calls, 0, "and the keep mark's choices never opened")
    end)
end)

-- KOReader's container as far as the popup's own switch asks it: where the box is, and how see-through
local function standInBox(p, at)
    local m = p.movable
    -- (its rectangle as KOReader's geometry class gives it: copied and joined for the redraw)
    m.dimen = setmetatable({ x = 100, y = 100, w = 600, h = 200 },
        { __index = { copy = function(d) return d end, combine = function(d) return d end } })
    m.offset = { x = at.x, y = at.y }
    m.getMovedOffset = function(self) return { x = self.offset.x, y = self.offset.y } end
    m.setMovedOffset = function(self, to) self.offset = { x = to.x, y = to.y } end
    m.resets, m.releases = 0, 0
    m.resetEventState = function(self) self.resets = self.resets + 1 end
    m.onMovableHold = function() return true end
    m.onMovableHoldRelease = function(self) self.releases = self.releases + 1 return true end
    return m
end

TestRunner:test("a hold on the box lifted where it began: back to where the box first stood, and there see-through", function()
    withWidgets(function()
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = keepingViewer({}) })
        local p = shown
        painted(p)
        p.scroll_w.htmlbox_widget.dimen = { x = 125, y = 125, w = 550, h = 150 }
        -- a box its selection placed: KOReader's container holds that place as an offset
        p.home = { x = 0, y = -346 }
        local m = standInBox(p, { x = 0, y = -176 })
        local redrawn = 0
        local real_dirty = rawget(UIManager, "setDirty")
        UIManager.setDirty = function(_um, what) if what == "all" then redrawn = redrawn + 1 end end
        local function lift(x, y)
            p:onPopupHold(nil, { pos = at(x, y) })
            return p:onPopupHoldRelease(nil, { pos = at(x + 2, y - 1) })
        end
        TestRunner:assertEqual(lift(110, 180), true)
        TestRunner:assertEqual(m.offset.x .. "," .. m.offset.y, "0,-346", "moved earlier: back to where it first stood, not to the middle of the screen")
        TestRunner:assertEqual(m.alpha, nil, "and still solid")
        lift(110, 180)
        TestRunner:assertEqual(m.alpha, MinimalPopup.SEE_THROUGH, "lifted again there: see-through")
        TestRunner:assertEqual(m.offset.y, -346, "where it stands")
        lift(110, 180)
        TestRunner:assertEqual(m.alpha, nil, "and solid again")
        TestRunner:assertEqual(m.releases, 0, "KOReader's own switch is never run: it would send the box to the screen's middle")
        TestRunner:assertEqual(m.resets, 3, "its container is told each hold is over")
        TestRunner:assertEqual(redrawn, 3, "and the screen under the box is drawn again each time")
        -- a hold that travels is a move, KOReader's own
        p:onPopupHold(nil, { pos = at(110, 180) })
        p:onPopupHoldRelease(nil, { pos = at(110, 260) })
        TestRunner:assertEqual(m.releases, 1)
        UIManager.setDirty = real_dirty
    end)
end)

TestRunner:test("a popup nothing is selected in: a hold anywhere on it is the box's", function()
    withWidgets(function()
        local p = MinimalPopup:new{ content = htmlWidget(100), font_size = 20 }
        TestRunner:assertTrue(p.on_select == nil and p.keep == nil, "no chat window behind it: nothing to select, nothing to keep")
        painted(p)
        local m = standInBox(p, { x = 0, y = 0 })
        local holds = 0
        m.onMovableHold = function() holds = holds + 1 return true end
        local seen = {}
        p.handleEvent = function(_self, event) seen[#seen + 1] = event.name return false end
        TestRunner:assertEqual(p:onPopupHold(nil, { pos = at(400, 200) }), true, "in the middle of its text")
        p:onPopupHoldRelease(nil, { pos = at(400, 300) })
        TestRunner:assertEqual(holds, 1)
        TestRunner:assertEqual(m.releases, 1, "dragged: moved")
        TestRunner:assertEqual(#seen, 0, "nothing is handed to the text")
    end)
end)

TestRunner:test("the panel does not move: a hold in it is the text's or nobody's", function()
    withWidgets(function()
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = keepingViewer({}), style = "panel" })
        local p = shown
        TestRunner:assertEqual(p.movable, nil, "no box to move")
        p.frame.dimen = { x = 0, y = 600, w = 1072, h = 200 }
        local seen = {}
        p.handleEvent = function(_self, event) seen[#seen + 1] = event.name return false end
        p:onPopupHold(nil, { pos = at(5, 605) })
        TestRunner:assertEqual(seen[1], "HoldStartText", "handed to the text as before")
    end)
end)

-- ── a kept answer shown again (showForNote) ─────────────────────────────────
-- The chat window the popup builds for a note, as a stand-in: what it was
-- built with, and a drawing of `needs` pixels
local function withNoteWindow(needs, fn, methods)
    local real_viewer_new = Viewer.new
    local made = {}
    Viewer.new = function(_cls, o)
        made[#made + 1] = o
        o.markdown_font_size = 20
        o.freed = 0
        o.free = function(self) self.freed = self.freed + 1 end
        o.answerWidget = function(_self, text, w, h, _dialog, opts)
            o.drawn, o.drawn_opts = text, opts
            return htmlWidget(needs)(w, h)
        end
        for name, method in pairs(methods or {}) do o[name] = method end
        return o
    end
    local ok, err = pcall(withWidgets, function() fn(made) end)
    Viewer.new = real_viewer_new
    if not ok then error(err, 0) end
end

TestRunner:test("a note's kind: the one its pieces share, else a chat", function()
    TestRunner:assertEqual(MinimalPopup.noteKind({ { kind = "translate" } }), "translate")
    TestRunner:assertEqual(MinimalPopup.noteKind({ { kind = "translate" }, { kind = "translate" } }), "translate")
    TestRunner:assertEqual(MinimalPopup.noteKind({ { kind = "dictionary" } }), "dictionary")
    TestRunner:assertEqual(MinimalPopup.noteKind({ { kind = "translate" }, { kind = "chat" } }), "chat")
    TestRunner:assertEqual(MinimalPopup.noteKind({ { kind = "chat" } }), "chat")
    TestRunner:assertEqual(MinimalPopup.noteKind({ {} }), "chat")
end)

TestRunner:test("a kept translation: the translate window's drawing of the note, in the popup, with no keep mark", function()
    withNoteWindow(100, function(made)
        local features = { minimal_popup_style = "panel", markdown_font_size = 24, rtl_font = "naskh",
            -- marks a request may have left on a settings table: none belongs on a note
            compact_view = true, dictionary_view = true, translate_view = true, minimal_buttons = true,
            is_full_page_translate = true }
        local boxes = { { x = 40, y = 120, w = 600, h = 30 } }
        local expanded = 0
        local plugin, ui = { name = "plugin" }, { document = { file = "/books/a.epub" } }
        local ok = MinimalPopup.showForNote({
            parts = { { kind = "translate", text = "Premier paragraphe.\nDeuxième." } },
            features = features, plugin = plugin, ui = ui, boxes = boxes,
            on_expand = function() expanded = expanded + 1 end,
        })
        TestRunner:assertEqual(ok, true)
        TestRunner:assertEqual(#made, 1, "one chat window is built for it")
        local v = made[1]
        TestRunner:assertEqual(v.translate_view, true, "a translate window: it keeps a translation's lines apart")
        TestRunner:assertEqual(v.compact_view, nil)
        TestRunner:assertEqual(v.text, "Premier paragraphe.\nDeuxième.", "the note as it is")
        TestRunner:assertEqual(v.drawn, v.text, "and that is what the popup draws")
        TestRunner:assertEqual(v._plugin, plugin)
        TestRunner:assertEqual(v._ui, ui)
        TestRunner:assertEqual(v.configuration.document_path, "/books/a.epub", "the window is about the open book")
        local f = v.configuration.features
        TestRunner:assertTrue(f ~= features, "a copy of the settings, never the reader's own table")
        TestRunner:assertEqual(f.markdown_font_size, 24, "the reader's settings ride along")
        TestRunner:assertEqual(f.rtl_font, "naskh")
        for _i, mark in ipairs({ "compact_view", "dictionary_view", "translate_view", "minimal_buttons",
                "is_full_page_translate" }) do
            TestRunner:assertEqual(f[mark], nil, mark .. " is not carried onto a note's window")
        end
        TestRunner:assertEqual(features.translate_view, true, "and the reader's table is not written to")
        TestRunner:assertEqual(v.selection_data, nil, "nothing to keep: the answer is kept")
        -- the popup itself
        TestRunner:assertTrue(shown ~= nil, "shown")
        TestRunner:assertEqual(shown.style, "panel", "the reader's shape")
        TestRunner:assertEqual(shown.selection_data.sboxes, boxes, "by the highlight")
        TestRunner:assertEqual(shown.ui, ui)
        TestRunner:assertEqual(shown.keep, nil, "no keep mark")
        TestRunner:assertEqual(v.freed, 0, "the window lives while the popup shows its drawing (a held word is its to look up)")
        shown.on_expand()
        TestRunner:assertEqual(expanded, 1, "a tap inside is the caller's: KOReader's own note window")
        TestRunner:assertEqual(v.freed, 1, "and the window that was never shown is let go")
    end)
    -- closed without a tap inside: let go as well
    withNoteWindow(100, function(made)
        MinimalPopup.showForNote({ parts = { { kind = "translate", text = "Une ligne." } }, features = {} })
        shown.on_close()
        TestRunner:assertEqual(made[1].freed, 1)
    end)
end)

TestRunner:test("a kept definition is a dictionary window's; answers of several kinds are a chat's, a translation's lines told apart", function()
    withNoteWindow(100, function(made)
        MinimalPopup.showForNote({ parts = { { kind = "dictionary", text = "**lantern** (n.)" } }, features = {} })
        TestRunner:assertEqual(made[1].compact_view, true, "Dictionary Settings' Plain Text and the dictionary language are that window's")
        TestRunner:assertEqual(made[1].translate_view, nil)
        -- a translation and an explanation kept on one passage
        local parts = {
            { kind = "translate", text = "Premier paragraphe.\nDeuxième." },
            { kind = "chat", text = "Quick Explain:\n\nIt is **early**.\nStill dark." },
        }
        MinimalPopup.showForNote({ parts = parts, features = {} })
        TestRunner:assertEqual(made[2].translate_view, nil)
        TestRunner:assertEqual(made[2].compact_view, nil)
        TestRunner:assertEqual(made[2].text,
            "Premier paragraphe.\n\nDeuxième.\n\nQuick Explain:\n\nIt is **early**.\nStill dark.",
            "the translation's lines a blank line apart for the Markdown view; the answer as the model wrote it")
        -- the Plain Text view shows lines as typed: nothing to tell apart
        MinimalPopup.showForNote({ parts = parts, features = { render_markdown = false } })
        TestRunner:assertEqual(made[3].text,
            "Premier paragraphe.\nDeuxième.\n\nQuick Explain:\n\nIt is **early**.\nStill dark.")
    end)
end)

TestRunner:test("a note the reader has written in: shown as it is now, each answer that still stands drawn by its kind", function()
    withNoteWindow(100, function(made)
        -- a translation, the reader's line under it, then an explanation kept later
        local translation = "Premier paragraphe.\nDeuxième."
        local mine = "my own line\nand another"
        local answer = "Quick Explain:\n\nIt is **early**."
        local note = translation .. "\n\n" .. mine .. "\n\n" .. answer
        local parts = {
            { kind = "translate", from = 1, text = translation },
            { kind = "chat", from = #translation + #mine + 5, text = answer },
        }
        MinimalPopup.showForNote({ parts = parts, note = note, features = {} })
        TestRunner:assertEqual(made[1].text,
            "Premier paragraphe.\n\nDeuxième.\n\nmy own line\nand another\n\nQuick Explain:\n\nIt is **early**.",
            "the translation's lines told apart, the reader's words between as they wrote them")
        -- a translation alone with a line added: the translate window's, the note whole
        MinimalPopup.showForNote({ parts = { { kind = "translate", from = 1, text = "Une ligne." } },
            note = "Une ligne.\nxx", features = {} })
        TestRunner:assertEqual(made[2].translate_view, true)
        TestRunner:assertEqual(made[2].text, "Une ligne.\nxx")
        -- the answer itself corrected: no piece stands as saved, the note is shown as it is
        MinimalPopup.showForNote({ parts = { { kind = "translate", from = 1 } }, note = "Une ligne, corrigée.", features = {} })
        TestRunner:assertEqual(made[3].translate_view, true, "still a translation's window: the note was made by Translate")
        TestRunner:assertEqual(made[3].text, "Une ligne, corrigée.")
        -- a piece whose place the record has wrong (it overlaps the one before): shown as written, never twice
        MinimalPopup.showForNote({ parts = { { kind = "translate", from = 1, text = "Une ligne." },
            { kind = "translate", from = 5, text = "ligne." } }, note = "Une ligne.", features = {} })
        TestRunner:assertEqual(made[4].text, "Une ligne.")
    end)
end)

TestRunner:test("a kept note is shown whatever its length: as tall as it is up to four fifths of the screen, then it scrolls", function()
    local NOTE_CAP = math.floor(Screen:getHeight() * MinimalPopup.NOTE_CAP)
    TestRunner:assertTrue(NOTE_CAP > CAP, "taller than a new answer's popup may be")
    local parts = { { kind = "translate", text = "long" } }
    -- taller than a new answer's cap and under the note's: whole, nothing to scroll
    withNoteWindow(CAP + 50, function(made)
        TestRunner:assertEqual(MinimalPopup.showForNote({ parts = parts, features = {} }), true,
            "the default mode, When it fits, is about new answers")
        TestRunner:assertEqual(shown.cap, NOTE_CAP)
        TestRunner:assertEqual(shown:hasOverflow(), false, "shown whole")
        TestRunner:assertEqual(made[1].freed, 0)
    end)
    -- taller than that: it scrolls, in the popup, whatever the reader's When setting
    withNoteWindow(NOTE_CAP * 2, function()
        for _i, mode in ipairs({ "short", "always", "off" }) do
            shown = nil
            TestRunner:assertEqual(MinimalPopup.showForNote({ parts = parts, features = { minimal_popup_mode = mode } }), true, mode)
            TestRunner:assertTrue(shown ~= nil and shown:hasOverflow(), mode .. ": shown, scrolling")
        end
    end)
    -- a new answer's popup keeps its own cap
    withWidgets(function()
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = keepingViewer({}) })
        TestRunner:assertEqual(shown.cap, CAP)
    end)
    TestRunner:assertEqual(MinimalPopup.showForNote({ parts = {}, features = {} }), false)
    TestRunner:assertEqual(MinimalPopup.showForNote({ features = {} }), false)
end)

TestRunner:test("a kept note's menu: its sign in the corner; a tap on the sign or anywhere inside opens the menu, hanging from the popup's corner", function()
    withNoteWindow(100, function(made)
        local ran, expanded = {}, 0
        local rows = {
            { text = "Edit note", callback = function() ran[#ran + 1] = "edit" end },
            { separator = true },
            { text = "Delete note", callback = function() ran[#ran + 1] = "delete" end },
        }
        MinimalPopup.showForNote({ parts = { { kind = "translate", text = "Une ligne." } }, features = {},
            rows = rows, info = "Translate · small-model · 2026-11-24",
            on_expand = function() expanded = expanded + 1 end })
        local p = shown
        TestRunner:assertEqual(p.keep, nil, "no keep mark: the answer is kept")
        TestRunner:assertTrue(p.more ~= nil and p.keep_mark ~= nil, "the menu's sign")
        TestRunner:assertEqual(p.keep_mark[1].text, MinimalPopup.SIGNS.more)
        TestRunner:assertEqual(p.keep_holder.overlap_offset[1], 600 - 1 - SIDE, "in the corner a new answer's mark has")
        painted(p)
        local closes = {}
        local real_close = UIManager.close
        UIManager.close = function(_um, w) closes[#closes + 1] = w end
        local ok, err = pcall(function()
            -- a tap inside: the menu, the popup left standing under it
            TestRunner:assertEqual(p:onTap(nil, { pos = at(300, 150) }), true)
            local menu = shown
            TestRunner:assertTrue(menu ~= p and type(menu.buttons) == "table", "a menu opens")
            TestRunner:assertEqual(#closes, 0, "the popup stays")
            TestRunner:assertEqual(expanded, 0, "and no other window opens")
            TestRunner:assertEqual(menu.title, "Translate · small-model · 2026-11-24", "its title: where the answer came from")
            TestRunner:assertEqual(said(menu), "Edit note | == | Delete note", "the note's rows, its groups apart")
            -- it hangs from the popup's corner that holds the sign, as a new answer's menu does
            -- (a box at 100,100, 600 by 200, on a screen 600 tall: a menu 300 by 250 fits under it)
            menu.movable = { dimen = { w = 300, h = 250 } }
            local where, below = menu.anchor()
            TestRunner:assertEqual(where.x, 100 + 600 - 300, "its far edge on the popup's")
            TestRunner:assertEqual(where.y, 100)
            TestRunner:assertEqual(where.h, 200, "under the popup, nothing of the note covered")
            TestRunner:assertEqual(below, true)
            -- a row closes the menu and the popup, then runs
            tapOn(menu, "Delete note")
            TestRunner:assertEqual(closes[1], menu)
            TestRunner:assertEqual(closes[2], p)
            TestRunner:assertEqual(ran[1], "delete")
            TestRunner:assertEqual(made[1].freed, 1, "the window that was never shown is let go")
            -- a tap on the sign opens the same menu, and so does a hold on it, at once
            shown = nil
            p:onTap(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) })
            TestRunner:assertTrue(shown ~= nil and shown.buttons ~= nil, "a tap on the sign")
            shown = nil
            TestRunner:assertEqual(p:onPopupHold(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) }), true)
            TestRunner:assertTrue(shown ~= nil and shown.buttons ~= nil, "a hold: while the finger still rests there")
            TestRunner:assertEqual(p:onPopupHoldPan(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) }), true)
            TestRunner:assertEqual(p:onPopupHoldRelease(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) }), true, "the rest of that hold opens nothing more")
            -- a tap outside closes the popup, as ever
            closes = {}
            p:onTap(nil, { pos = at(10, 10) })
            TestRunner:assertEqual(closes[1], p)
            TestRunner:assertEqual(expanded, 0)
        end)
        UIManager.close = real_close
        if not ok then error(err, 0) end
    end)
    -- a new answer's popup: its corner is the keep mark's, a tap inside the full window
    withWidgets(function()
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = keepingViewer({}) })
        TestRunner:assertEqual(shown.more, nil)
        TestRunner:assertEqual(shown.keep_mark[1].text, "+")
        -- a window that knows no settings and has no row to give: no empty menu opens
        MinimalPopup.showForResponse({ history = history("An answer."), viewer = keepingViewer({ can = false }) })
        local p = shown
        TestRunner:assertEqual(p:openMenu(), nil)
        TestRunner:assertEqual(shown, p, "nothing opened")
    end)
end)

TestRunner:test("a row of a note's menu that opens something beside the note leaves the popup standing", function()
    withNoteWindow(100, function()
        local ran = {}
        MinimalPopup.showForNote({ parts = { { kind = "dictionary", text = "**lantern**, a lamp." } }, features = {},
            rows = {
                { text = "Open KOReader's dictionary", keep = true, callback = function() ran[#ran + 1] = "dictionary" end },
                { text = "Delete note", callback = function() ran[#ran + 1] = "delete" end },
            } })
        local p = shown
        painted(p)
        local closes = {}
        local real_close = UIManager.close
        UIManager.close = function(_um, w) closes[#closes + 1] = w end
        local ok, err = pcall(function()
            p:onTap(nil, { pos = at(300, 150) })
            local menu = shown
            menu.buttons[1][1].callback()
            TestRunner:assertEqual(ran[1], "dictionary")
            TestRunner:assertEqual(#closes, 1, "the menu closes")
            TestRunner:assertEqual(closes[1], menu, "the popup stays under what opened")
            -- every other row still closes both
            closes = {}
            p:onTap(nil, { pos = at(300, 150) })
            menu = shown
            menu.buttons[2][1].callback()
            TestRunner:assertEqual(closes[1], menu)
            TestRunner:assertEqual(closes[2], p)
            TestRunner:assertEqual(ran[2], "delete")
        end)
        UIManager.close = real_close
        if not ok then error(err, 0) end
    end)
end)

TestRunner:test("the answer handed over as text is shown without a chat's history", function()
    withWidgets(function()
        local asked
        local viewer = { markdown_font_size = 20, answerWidget = function(_self, text, w, h)
            asked = text
            return htmlWidget(100)(w, h)
        end }
        TestRunner:assertEqual(MinimalPopup.showForResponse({ text = "A kept answer.", viewer = viewer }), true)
        TestRunner:assertEqual(asked, "A kept answer.")
        -- given both, the text is the answer
        MinimalPopup.showForResponse({ text = "This one.", history = history("not this"), viewer = viewer })
        TestRunner:assertEqual(asked, "This one.")
        TestRunner:assertEqual(MinimalPopup.showForResponse({ text = "  ", viewer = viewer }), false)
    end)
end)

-- ── Beside the selection, not over it (B809) ────────────────────────────────
-- (the maintainer, 2026-12-01: "if its gonna scroll anyway ... that way you can
-- see the original text the whole time")
TestRunner:test("how tall the text may be beside the selection: the roomier side's room, never less than a few lines", function()
    -- a cap of 650, a frame that adds 60, 170 as the least worth a box
    local cap, lowered = MinimalPopup.capBeside(650, nil, 60, 170)
    TestRunner:assertEqual(cap, 650, "no selection known: the cap as it is")
    TestRunner:assertEqual(lowered, false)
    cap, lowered = MinimalPopup.capBeside(650, { above = 300, below = 500 }, 60, 170)
    TestRunner:assertEqual(cap, 440, "the roomier side's room less the frame")
    TestRunner:assertEqual(lowered, true)
    cap, lowered = MinimalPopup.capBeside(650, { above = 900, below = 200 }, 60, 170)
    TestRunner:assertEqual(cap, 650, "room enough on one side: the cap as it is")
    TestRunner:assertEqual(lowered, false)
    cap, lowered = MinimalPopup.capBeside(650, { above = 200, below = 180 }, 60, 170)
    TestRunner:assertEqual(cap, 650, "neither side leaves a few lines: the box covers the selection, as before")
    TestRunner:assertEqual(lowered, false)
    cap = MinimalPopup.capBeside(650, { above = 229, below = 230 }, 60, 170)
    TestRunner:assertEqual(cap, 170, "just the least: a box of its own")
    -- a panel stands at the foot of the screen: only the room under the selection is its
    cap, lowered = MinimalPopup.capBeside(650, { above = 900, below = 400 }, 60, 170, true)
    TestRunner:assertEqual(cap, 340)
    TestRunner:assertEqual(lowered, true)
end)

TestRunner:test("Always: a long answer is as tall as the room beside its selection and scrolls there; When it fits is as it was", function()
    withWidgets(function()
        local H = Screen:getHeight()
        -- a selected paragraph in the middle of the page: less room than the
        -- cap above it and under it
        local top, bottom = math.floor(H * 0.3), math.floor(H * 0.7)
        local selection = { sboxes = { { x = 40, y = top, w = 300, h = 20 }, { x = 40, y = bottom - 20, w = 200, h = 20 } } }
        local long = { markdown_font_size = 20, answerWidget = function(_self, _text, w, h) return htmlWidget(5000)(w, h) end }
        TestRunner:assertEqual(MinimalPopup.showForResponse({ history = history("long"), viewer = long,
            selection_data = selection, ui = {} }), true)
        local room = shown:selectionRoom()
        TestRunner:assertTrue(room.above > 0 and room.below > 0, "the room on both sides is known")
        TestRunner:assertEqual(shown.stands_beside, true, "the selection lowered the cap")
        TestRunner:assertTrue(shown.cap < CAP, "under the screen's own cap (" .. shown.cap .. " < " .. CAP .. ")")
        local frame_h = shown.text_h + shown.frame.padding + shown.frame.padding_bottom + 2 * shown.frame.bordersize
        TestRunner:assertTrue(frame_h <= math.max(room.above, room.below),
            "the whole frame fits on the roomier side (" .. frame_h .. " <= " .. math.max(room.above, room.below) .. ")")
        TestRunner:assertTrue(shown:hasOverflow(), "and the answer scrolls in it")
        -- an answer that fits beside the selection anyway is as tall as it is
        local short = { markdown_font_size = 20, answerWidget = function(_self, _text, w, h) return htmlWidget(60)(w, h) end }
        MinimalPopup.showForResponse({ history = history("short"), viewer = short, selection_data = selection, ui = {} })
        TestRunner:assertTrue(shown.text_h < shown.cap and not shown:hasOverflow(), "a short answer is not stretched")
        -- When it fits: the whole answer or the full window; the box is not lowered for the selection
        local middling = { markdown_font_size = 20,
            answerWidget = function(_self, _text, w, h) return htmlWidget(CAP - 40)(w, h) end }
        TestRunner:assertEqual(MinimalPopup.showForResponse({ history = history("middling"), viewer = middling,
            selection_data = selection, ui = {}, only_if_fits = true }), true, "it fits the cap: shown")
        TestRunner:assertTrue(shown.stands_beside ~= true and shown.cap == CAP, "as tall as the answer, up to the cap, as before")
        -- a PDF's selection says where it is on its PAGE: KOReader's own arithmetic places it (B1035)
        local pdf = { paging = {}, document = { file = "/b/doc.pdf" }, highlight = {},
            view = { state = { page = 7 }, highlight = { temp = {} },
                pageToScreenTransform = function(_view, _page, r) return { x = r.x, y = r.y + 10, w = r.w, h = r.h } end } }
        local on_page = { pos0 = { page = 7 }, sboxes = selection.sboxes }
        MinimalPopup.showForResponse({ history = history("long"), viewer = long, selection_data = on_page, ui = pdf })
        TestRunner:assertEqual(shown.stands_beside, true, "a PDF's popup stands beside its selection too")
        TestRunner:assertEqual(shown:selectionRoom().above, room.above + 10, "by where the selection is on the screen")
        TestRunner:assertEqual(shown:selectionRoom().below, room.below - 10)
        -- not known where (the page was turned while the answer came): the cap as it is
        pdf.view.state.page = 8
        MinimalPopup.showForResponse({ history = history("long"), viewer = long, selection_data = on_page, ui = pdf })
        TestRunner:assertTrue(shown.stands_beside ~= true and shown.cap == CAP, "another page: in the middle of the screen")
        pdf.view.state.page = 7
        -- a part of a page picked as a picture: the popup stands beside that part
        local place = { page = 7, rect = { x = 40, y = top - 10, w = 300, h = bottom - top } }
        MinimalPopup.showForResponse({ history = history("long"), viewer = long, place = place, ui = pdf })
        TestRunner:assertEqual(shown.stands_beside, true, "a picked part of a page")
        TestRunner:assertEqual(shown:selectionRoom().above, room.above)
        TestRunner:assertEqual(shown:selectionRoom().below, room.below)
        TestRunner:assertEqual(shown.selection_data.place, place)
        -- (it is a passage for a note too, B1101: the part's own line marks it all the same)
        MinimalPopup.showForResponse({ history = history("long"), viewer = long, place = place, selection_data = on_page, ui = pdf })
        TestRunner:assertEqual(shown.selection_data.place, place)
        TestRunner:assertEqual(shown:selectionRoom().above, room.above)
        -- a kept note shown again stands beside its passage too
        MinimalPopup.showForResponse({ text = "a long note", viewer = long, selection_data = selection, ui = {},
            cap_share = MinimalPopup.NOTE_CAP })
        TestRunner:assertEqual(shown.stands_beside, true, "a kept note's popup")
    end)
end)

-- ── The popup's own font size (B803) ────────────────────────────────────────
TestRunner:test("the popup's own font size: the reader's number, else the chat window's", function()
    TestRunner:assertEqual(MinimalPopup.ownFontSize(nil), nil)
    TestRunner:assertEqual(MinimalPopup.ownFontSize({}), nil, "unset: the chat window's size")
    TestRunner:assertEqual(MinimalPopup.ownFontSize({ minimal_popup_font_size = 24 }), 24)
    TestRunner:assertEqual(MinimalPopup.ownFontSize({ minimal_popup_font_size = "22" }), 22)
    TestRunner:assertEqual(MinimalPopup.ownFontSize({ minimal_popup_font_size = 11 }), nil, "below the range: not a size")
    TestRunner:assertEqual(MinimalPopup.ownFontSize({ minimal_popup_font_size = 40 }), nil, "above it")
    TestRunner:assertEqual(MinimalPopup.ownFontSize({ minimal_popup_font_size = false }), nil)
    withWidgets(function()
        local features = {}
        local drawn_at
        local viewer = menuViewer({}, features, nil, {
            answerWidget = function(_self, _text, w, h, _dialog, opts)
                drawn_at = opts and opts.font_size or "window"
                return htmlWidget(100)(w, h)
            end,
        })
        MinimalPopup.showForResponse({ history = history("an answer"), viewer = viewer })
        TestRunner:assertEqual(drawn_at, "window", "nothing set: drawn at the chat window's size")
        TestRunner:assertEqual(shown.font_size, 20)
        TestRunner:assertEqual(shown:fontRow().text, "Popup font size: as the chat window ▾", "the row says so")
        -- the spinner opens over the menu, which stays under it, and sets a size: saved, the same
        -- answer shown again at it, and the menu again over that
        local first = shown
        local menu = first:openMenu()
        local closed = {}
        local real_close = UIManager.close
        UIManager.close = function(_self, w) closed[#closed + 1] = w end
        local real_spin = package.loaded["ui/widget/spinwidget"]
        local spinner
        package.loaded["ui/widget/spinwidget"] = { new = function(_self, o) spinner = o return o end }
        local ok, err = pcall(function()
            tapOn(menu, "Popup font size: as the chat window ▾")
            TestRunner:assertTrue(spinner ~= nil and spinner.value == 20 and spinner.default_value == 20,
                "the spinner starts at the chat window's size")
            TestRunner:assertEqual(#closed, 0, "cancelled, the reader is back in the menu")
            spinner.callback({ value = 26 })
            TestRunner:assertEqual(features.minimal_popup_font_size, 26, "the size is saved as the popup's own")
            TestRunner:assertTrue(closed[1] == menu and closed[2] == first, "the menu and the popup at the old size are closed")
            TestRunner:assertTrue(on_page ~= first, "and a new one shown")
            TestRunner:assertEqual(drawn_at, 26, "drawn at the new size")
            TestRunner:assertEqual(on_page.font_size, 26, "and measured at it")
            TestRunner:assertTrue(said(shown):find("Popup font size: 26 ▾", 1, true) ~= nil, "under the menu, which says so")
            -- back to the chat window's
            tapOn(shown, "Popup font size: 26 ▾")
            spinner.extra_callback()
            TestRunner:assertEqual(features.minimal_popup_font_size, nil, "the popup's own size is cleared")
            TestRunner:assertEqual(drawn_at, "window")
            TestRunner:assertTrue(said(shown):find(SIZE_ROW, 1, true) ~= nil)
            -- asked for by itself, it shows the answer again and nothing over it
            on_page:fontRow().callback()
            spinner.callback({ value = 24 })
            TestRunner:assertEqual(shown, on_page)
            TestRunner:assertEqual(shown.font_size, 24)
        end)
        UIManager.close = real_close
        package.loaded["ui/widget/spinwidget"] = real_spin
        if not ok then error(err, 0) end
    end)
    -- a popup with no chat window behind it has no such row
    TestRunner:assertEqual(MinimalPopup.fontRow({}), nil)
end)

TestRunner:test("a size change keeps the answer kept or not as it is, and never hands it to the full window", function()
    withWidgets(function()
        local features = {}
        local saves = 0
        local viewer = {
            markdown_font_size = 20,
            _plugin = { settings = { readSetting = function() return features end } },
            answerWidget = function(_self, _text, w, h, _dialog, opts)
                -- at 30 the answer is taller than the cap
                return htmlWidget(opts and opts.font_size == 30 and 5000 or 100)(w, h)
            end,
            persistFeatureSetting = function(_self, key, value) features[key] = value end,
            canKeepNote = function() return true end,
            saveToNote = function(_self, _pick, o)
                saves = saves + 1
                o.on_saved({ index = 1 })
            end,
        }
        TestRunner:assertEqual(MinimalPopup.showForResponse({ history = history("an answer"), viewer = viewer,
            only_if_fits = true }), true)
        shown.keep.toggle(function(kept) shown:setKept(kept) end)
        TestRunner:assertEqual(shown.kept, true, "kept with a tap")
        features.minimal_popup_font_size = 30
        local first = shown
        TestRunner:assertEqual(first:reopen(), true, "shown again though it no longer fits")
        TestRunner:assertTrue(shown ~= first and shown.kept == true, "the new popup arrives ticked")
        TestRunner:assertTrue(shown:hasOverflow(), "and scrolls")
        TestRunner:assertEqual(saves, 1, "nothing was saved a second time")
    end)
end)

-- ── The door to the popup's settings (B921) ─────────────────────────────────
-- (the maintainer, 2026-12-21, of the dictionary popup's menu: "should the
-- plus/check/hamburger menu also include a quick link to dict settings (liek
-- when you long press the dict chup in QS panel?)"; the same door in an
-- answer's and a kept note's menu on their yes to that lean the same day)
TestRunner:test("an answer's menu ends with the popup's settings: its panel over the popup, then the answer as the settings are by then", function()
    withWidgets(function()
        local features, panels = {}, {}
        local expanded, ended, off = 0, 0, false
        local viewer = menuViewer({}, features, panels)
        local function show()
            MinimalPopup.showForResponse({ history = history("An answer."), viewer = viewer,
                off = function() return off end,
                on_expand = function() expanded = expanded + 1 end,
                on_close = function() ended = ended + 1 end })
            painted(shown)
            return shown
        end
        local first = show()
        TestRunner:assertEqual(first.style, "box")
        first:onPopupHold(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) })
        local menu = shown
        TestRunner:assertEqual(menu.buttons[#menu.buttons][1].text, "Minimal Popup Settings…", "the door, last")
        TestRunner:assertEqual(#menu.buttons[#menu.buttons - 1], 0, "under a double line")
        local closes = {}
        local real_close = UIManager.close
        UIManager.close = function(_um, w) closes[#closes + 1] = w end
        local ok, err = pcall(function()
            tapOn(menu, "Minimal Popup Settings…")
            TestRunner:assertEqual(#panels, 1)
            TestRunner:assertEqual(panels[1].id, "minimal_popup_settings", "the panel a hold on the Minimal Popup tile shows")
            TestRunner:assertEqual(#closes, 1, "the menu closes, the popup stays under the panel")
            TestRunner:assertEqual(closes[1], menu)
            -- closed, another shape picked there: the same answer again, in that shape
            closes = {}
            features.minimal_popup_style = "panel"
            panels[1].opts.on_close()
            TestRunner:assertEqual(closes[1], first, "the popup as it was goes")
            TestRunner:assertTrue(shown ~= first and shown == on_page, "and the answer is shown again")
            TestRunner:assertEqual(shown.style, "panel", "in the shape picked in the panel")
            TestRunner:assertTrue(shown.off ~= nil and shown.again ~= nil, "which asks and shows again as the first did")
            TestRunner:assertEqual(expanded, 0)
            TestRunner:assertEqual(ended, 0, "nothing ended")
            -- a change of the font size alone keeps that shape
            local second = shown
            second:reopen()
            TestRunner:assertEqual(shown.style, "panel")
            -- turned off there for this answer: the window a tap inside opens, and no popup again
            local third = shown
            closes = {}
            TestRunner:assertEqual(third:openSettings(), true)
            off = true
            panels[2].opts.on_close()
            TestRunner:assertEqual(closes[1], third)
            TestRunner:assertEqual(shown, third, "no new popup")
            TestRunner:assertEqual(expanded, 1, "the answer in its window")
            TestRunner:assertEqual(ended, 0)
            -- on to the whole Settings screen: the popup closes first, as closed by the reader
            off = false
            local fourth = show()
            closes = {}
            fourth:openSettings()
            panels[3].opts.on_settings()
            TestRunner:assertEqual(closes[1], fourth)
            TestRunner:assertEqual(ended, 1)
            TestRunner:assertEqual(expanded, 1)
        end)
        UIManager.close = real_close
        if not ok then error(err, 0) end
    end)
    -- a window that knows no plugin with a panel, or a popup that cannot be shown again: no row
    local opener = { showFeaturePanel = function() end }
    TestRunner:assertEqual(MinimalPopup.settingsRow({}), nil)
    TestRunner:assertEqual(MinimalPopup.settingsRow({ viewer = { _plugin = {} }, again = function() end }), nil)
    TestRunner:assertEqual(MinimalPopup.settingsRow({ viewer = { _plugin = opener } }), nil)
    TestRunner:assertEqual(MinimalPopup.openSettings({ viewer = {} }), false)
    -- a caller's own words and panel (the dictionary popup's row)
    local asked
    local row = MinimalPopup.settingsRow({ viewer = { _plugin = opener }, again = function() end,
        openSettings = function(_self, screen_id) asked = screen_id end }, "Dictionary Settings…", "dictionary_settings")
    TestRunner:assertEqual(row.text, "Dictionary Settings…")
    row.callback()
    TestRunner:assertEqual(asked, "dictionary_settings")
end)

TestRunner:test("a kept note's menu has the popup's switches and settings too, and the note is shown again after a change", function()
    local features, panels = {}, {}
    local plugin = pluginOf(features, panels)
    withNoteWindow(100, function(made)
        local ran = {}
        MinimalPopup.showForNote({ parts = { { kind = "translate", text = "Une ligne." } }, features = features,
            plugin = plugin,
            rows = {
                { text = "Edit note", callback = function() ran[#ran + 1] = "edit" end },
                { separator = true },
                { text = "Delete note", callback = function() ran[#ran + 1] = "delete" end },
            } })
        local p = shown
        painted(p)
        local closes = {}
        local real_close = UIManager.close
        UIManager.close = function(_um, w) closes[#closes + 1] = w end
        local ok, err = pcall(function()
            p:onTap(nil, { pos = at(300, 150) })
            local menu = shown
            TestRunner:assertEqual(said(menu),
                "Edit note | == | Delete note | == | " .. SHAPE_BOX .. " | " .. SIZE_ROW
                    .. " | == | Translate Settings… | Minimal Popup Settings…",
                "the note's rows, the popup's switches, then the settings: what the note is, then the popup")
            tapOn(menu, "Minimal Popup Settings…")
            TestRunner:assertEqual(#closes, 1, "the menu closes")
            TestRunner:assertEqual(closes[1], menu, "the popup stays under the panel")
            TestRunner:assertEqual(panels[1].id, "minimal_popup_settings")
            TestRunner:assertEqual(#ran, 0)
            -- the panel closed: the note again (a note is shown whatever the view says)
            features.minimal_popup_mode = "off"
            features.minimal_popup_style = "panel"
            closes = {}
            panels[1].opts.on_close()
            TestRunner:assertEqual(closes[1], p)
            TestRunner:assertTrue(shown ~= p and shown ~= menu and shown.more ~= nil, "the note's popup again, with its menu")
            TestRunner:assertEqual(shown.style, "panel", "in the shape picked in the panel")
            TestRunner:assertEqual(#made, 1, "drawn by the window it had")
            TestRunner:assertEqual(made[1].freed, 0, "which lives on")
            -- the shape from the menu itself: the note's rows run nothing, the menu is there again
            painted(shown)
            shown:onTap(nil, { pos = at(300, 150) })
            tapOn(shown, "○ Floating box")
            TestRunner:assertEqual(on_page.style, "box")
            TestRunner:assertEqual(shown.title, menu.title)
            TestRunner:assertTrue(said(shown):find("Edit note", 1, true) == 1 and #ran == 0)
        end)
        UIManager.close = real_close
        if not ok then error(err, 0) end
    end, { persistFeatureSetting = function(_self, key, value) features[key] = value end })
end)

-- (the maintainer, 2026-12-22: "in the minimal popup, when using koreader dict ... we get dictionary
-- settings ... but when using our "dicitnary style" ansewers ... we only have minimal popup options,
-- should basically both of those be there in both windows or?"; B983)
TestRunner:test("every menu ends with the settings of what the popup shows, then the popup's own", function()
    local features, panels = {}, {}
    -- a new answer: its window says what it is (ChatGPTViewer:noteKind, the real one)
    local function answer(window, flags)
        local menu
        withWidgets(function()
            local viewer = menuViewer({}, features, panels, {
                noteKind = Viewer.noteKind,
                configuration = { features = flags or {} },
            })
            for k, v in pairs(window or {}) do viewer[k] = v end
            MinimalPopup.showForResponse({ history = history("An answer."), viewer = viewer })
            painted(shown)
            shown:onPopupHold(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) })
            menu = shown
        end)
        return menu
    end
    local ONCE = "Save to Note… | Edit before saving… | == | "
    local SWITCHES = SHAPE_BOX .. " | " .. SIZE_ROW .. " | == | "
    local dictionary = answer({ compact_view = true }, { _dictionary_action = true, minimal_buttons = true, compact_view = true })
    TestRunner:assertEqual(said(dictionary), ONCE .. SWITCHES .. "Dictionary Settings… | Minimal Popup Settings…",
        "Quick Define, Dictionary")
    TestRunner:assertEqual(said(answer({}, { _dictionary_action = true })), said(dictionary),
        "a dictionary action whose own window is another one (B687)")
    TestRunner:assertEqual(said(answer({ compact_view = true }, { minimal_buttons = true, compact_view = true })),
        ONCE .. SWITCHES .. "Minimal Popup Settings…", "and another action that opens in the small dictionary window is none")
    local translation = answer({ translate_view = true }, { translate_view = true })
    TestRunner:assertEqual(said(translation), ONCE .. SWITCHES .. "Translate Settings… | Minimal Popup Settings…", "a translation")
    local chat = answer()
    TestRunner:assertEqual(said(chat), ONCE .. SWITCHES .. "Minimal Popup Settings…",
        "any other answer has no settings screen of its own")
    -- each door opens its own screen's panel
    tapOn(dictionary, "Dictionary Settings…")
    tapOn(dictionary, "Minimal Popup Settings…")
    tapOn(translation, "Translate Settings…")
    tapOn(translation, "Minimal Popup Settings…")
    tapOn(chat, "Minimal Popup Settings…")
    local ids = {}
    for _i, panel in ipairs(panels) do ids[#ids + 1] = panel.id end
    TestRunner:assertEqual(table.concat(ids, " "), "dictionary_settings minimal_popup_settings translate_settings "
        .. "minimal_popup_settings minimal_popup_settings")

    -- a kept note: the kind its answers share says it (the window built for it has no request's flags)
    local plugin = pluginOf(features, panels)
    local function note(...)
        local parts = {}
        for _i, kind in ipairs({ ... }) do parts[#parts + 1] = { kind = kind, text = "Text." } end
        local text
        withNoteWindow(100, function()
            MinimalPopup.showForNote({ parts = parts, features = features, plugin = plugin,
                rows = { { text = "Edit note", callback = function() end } } })
            text = said(shown:openMenu())
        end, { persistFeatureSetting = function() end, noteKind = Viewer.noteKind })
        return text
    end
    TestRunner:assertEqual(note("dictionary"), "Edit note | == | " .. SWITCHES .. "Dictionary Settings… | Minimal Popup Settings…")
    TestRunner:assertEqual(note("translate", "translate"), "Edit note | == | " .. SWITCHES .. "Translate Settings… | Minimal Popup Settings…")
    TestRunner:assertEqual(note("translate", "chat"), "Edit note | == | " .. SWITCHES .. "Minimal Popup Settings…", "answers of several kinds")
end)

-- ── An answer about text selected in a window (B819) ────────────────────────
TestRunner:test("text selected in a window: the popup stands beside it there, whatever book is under the window", function()
    withWidgets(function()
        local H = Screen:getHeight()
        local long = { markdown_font_size = 20, answerWidget = function(_self, _text, w, h) return htmlWidget(5000)(w, h) end }
        local function selection(y0, y1)
            return { boxes = { { x = 60, y = y0, w = 300, h = 20 }, { x = 60, y = y1 - 20, w = 120, h = 20 } },
                clear = function() end }
        end
        local top, bottom = math.floor(H * 0.3), math.floor(H * 0.7)
        -- a PDF is open under the window (the book's own selections give a PDF's popup no place): the window's do
        local SelectionMark = require("koassistant.ui.selection_mark")
        local real_show, marked = SelectionMark.show, 0
        SelectionMark.show = function() marked = marked + 1 return true end
        local ok, err = pcall(function()
            TestRunner:assertEqual(MinimalPopup.showForResponse({ history = history("long"), viewer = long,
                window_selection = selection(top, bottom), ui = { paging = {} } }), true)
            local room = shown:selectionRoom()
            TestRunner:assertTrue(room ~= nil, "the place is known")
            TestRunner:assertEqual(room.above, top, "the room over the first line of the selection")
            TestRunner:assertEqual(room.below, H - bottom, "and under its last")
            TestRunner:assertEqual(shown.stands_beside, true, "a long answer is as tall as the room beside it")
            -- no reader at all (a chat opened from the file browser)
            MinimalPopup.showForResponse({ history = history("long"), viewer = long, window_selection = selection(top, bottom) })
            TestRunner:assertTrue(shown:selectionRoom() ~= nil, "no book is needed")
            -- the window is about a passage of the book: the popup stands by the text selected in the WINDOW
            local page_passage = { pos0 = "a", pos1 = "b", sboxes = { { x = 40, y = 20, w = 300, h = 20 } } }
            MinimalPopup.showForResponse({ history = history("long"), viewer = long, ui = {},
                selection_data = page_passage, window_selection = selection(top, bottom) })
            TestRunner:assertEqual(shown:selectionRoom().above, top, "not by the page's passage under the window")
            TestRunner:assertTrue(shown.marks_selection ~= true, "and the page's mark is not this popup's")
            TestRunner:assertEqual(marked, 0, "nothing is marked on the page under the window")
            -- a selection that left the screen (the window re-laid out meanwhile): the middle, as for a page turned
            MinimalPopup.showForResponse({ history = history("long"), viewer = long,
                window_selection = selection(H - 10, H + 60) })
            TestRunner:assertEqual(shown:selectionRoom(), nil)
        end)
        SelectionMark.show = real_show
        if not ok then error(err, 0) end
    end)
end)

TestRunner:test("text selected in a window stays marked until its popup goes", function()
    withWidgets(function()
        local SelectionMark = require("koassistant.ui.selection_mark")
        local real_clear, page_cleared = SelectionMark.clear, 0
        SelectionMark.clear = function() page_cleared = page_cleared + 1 return false end
        local ok, err = pcall(function()
            local cleared = 0
            local done = false
            local selection = { boxes = { { x = 60, y = 200, w = 300, h = 20 } },
                clear = function() if not done then done = true cleared = cleared + 1 end end }
            local features = {}
            local viewer = { markdown_font_size = 20, configuration = { features = features },
                answerWidget = function(_self, _text, w, h) return htmlWidget(60)(w, h) end }
            MinimalPopup.showForResponse({ history = history("short"), viewer = viewer, window_selection = selection })
            TestRunner:assertEqual(cleared, 0, "shown: the selection is still marked in its window")
            -- the same answer shown again at another font size: the mark stays
            features.minimal_popup_font_size = 30
            local first = shown
            TestRunner:assertEqual(first:reopen(), true)
            first:onCloseWidget()
            TestRunner:assertEqual(cleared, 0, "a popup that is shown again takes nothing off")
            TestRunner:assertTrue(shown ~= first and shown.window_selection == selection, "the new popup has the selection")
            -- closed: the window's mark goes, the page's is not this popup's to touch
            shown:onCloseWidget()
            TestRunner:assertEqual(cleared, 1, "closed: the mark comes off")
            TestRunner:assertEqual(page_cleared, 0, "the page's own mark belongs to another selection")
        end)
        SelectionMark.clear = real_clear
        if not ok then error(err, 0) end
    end)
end)

-- ── Several answers to turn through (B832: KOReader's dictionaries) ─────────

TestRunner:test("the turning row stands at the frame's foot, its arrows close by the count, a touch a finger wide each side of the count's middle", function()
    -- a frame 600x200, a border of 2, an inset of 22, the row 30 tall over a foot of 4:
    -- an arrow 14 wide, 10 off a count 60 wide; a finger is 106
    local s = { border = 2, inset = 22, foot = 4, row_h = 30, zone = 106, count_w = 60, arrow_w = 14, gap = 10 }
    -- from the frame's edge to the count's middle: 24 + 14 + 10 + 30 = 78, a finger less 28
    TestRunner:assertEqual(MinimalPopup.turnLead(s), 28, "the row starts as far in as gives the arrow back a finger of the frame")
    local p = MinimalPopup.turnPlace(600, 200, s, false)
    TestRunner:assertEqual(p.row.x, 24 + 28, "near the text's left edge (the keep mark has the right corner)")
    TestRunner:assertEqual(p.row.y, 200 - 2 - 4 - 30, "on the frame's foot")
    TestRunner:assertEqual(p.row.w, 2 * 14 + 2 * 10 + 60, "the two arrows, the count and what stands between them: no columns a finger wide")
    TestRunner:assertEqual(p.back.x, 0, "back: from the frame's own edge")
    TestRunner:assertEqual(p.back.w, 106, "a finger wide")
    TestRunner:assertEqual(p.on.x, 106, "on: from the count's middle")
    TestRunner:assertEqual(p.on.x, p.row.x + 14 + 10 + 30)
    TestRunner:assertEqual(p.on.w, 106, "a finger wide, over the start of what follows the row")
    TestRunner:assertEqual(p.on.y + p.on.h, 200 - 2, "a zone reaches the frame's inner foot")
    TestRunner:assertEqual(p.on.h, 106, "and is a finger tall, over the end of the text where the row is lower")
    -- each arrow lies inside its own zone
    TestRunner:assertTrue(p.row.x >= p.back.x and p.row.x + 14 <= p.back.x + p.back.w)
    TestRunner:assertTrue(p.row.x + p.row.w - 14 >= p.on.x and p.row.x + p.row.w <= p.on.x + p.on.w)
    -- a mirrored layout: the row from the right edge, the arrow on the left the next one
    local m = MinimalPopup.turnPlace(600, 200, s, true)
    TestRunner:assertEqual(m.row.x + m.row.w, 600 - 24 - 28, "near the text's right edge")
    TestRunner:assertEqual(m.back.x + m.back.w, 600, "back: the right one, to the frame's edge")
    TestRunner:assertEqual(m.on.x + m.on.w, m.back.x, "on: the left one, up to the count's middle")
    TestRunner:assertEqual(m.on.w, 106)
    -- a frame lower than a finger: the zone stops at the frame's top
    local low = MinimalPopup.turnPlace(600, 80, s, false)
    TestRunner:assertEqual(low.on.y, 2)
    -- a wide inset (the count's middle further in than a finger): the row at the text's edge, a finger each side of the middle
    local wide = { border = 2, inset = 90, foot = 4, row_h = 30, zone = 106, count_w = 60, arrow_w = 14, gap = 10 }
    TestRunner:assertEqual(MinimalPopup.turnLead(wide), 0)
    local w = MinimalPopup.turnPlace(600, 200, wide, false)
    TestRunner:assertEqual(w.row.x, 92)
    TestRunner:assertEqual(w.back.x, 92 + 14 + 10 + 30 - 106)
    TestRunner:assertEqual(w.back.x + w.back.w, w.on.x, "the two zones meet at the count's middle")
    -- a box hardly wider than the row: a zone stops at the frame's far edge
    local narrow = MinimalPopup.turnPlace(180, 200, s, false)
    TestRunner:assertEqual(narrow.on.x + narrow.on.w, 180)
end)

TestRunner:test("several answers: a tap on an arrow or a swipe turns, a tap elsewhere opens the full window (B832)", function()
    -- the two widgets the row is built of, which the shared mock has no stub for
    local extra = {}
    for _i, name in ipairs({ "ui/widget/horizontalgroup", "ui/widget/verticalspan", "ui/widget/horizontalspan" }) do
        if not package.loaded[name] then
            local C = {}
            function C:new(o) return setmetatable(o or {}, { __index = self }) end
            package.loaded[name] = C
            extra[#extra + 1] = name
        end
    end
    local TextWidget = assert(captured(MinimalPopup.init, "TextWidget"), "the popup's text widget class")
    local had_size = rawget(TextWidget, "getSize")
    TextWidget.getSize = function(self) return { w = 12 * #(self.text or ""), h = 30 } end
    local Screen = require("device").screen
    local had_dpi = rawget(Screen, "getDPI")
    Screen.getDPI = function() return 300 end
    local ok, err = pcall(withWidgets, function()
        local went, expanded = {}, 0
        local function turning(index, count)
            return { index = index, count = count, go = function(i, popup) went[#went + 1] = { index = i, popup = popup } end }
        end
        MinimalPopup.showForResponse({ history = history("A definition."), viewer = keepingViewer({}),
            turn = turning(1, 3), on_expand = function() expanded = expanded + 1 end })
        local p = shown
        painted(p)
        local place = p.turn_place
        TestRunner:assertTrue(place ~= nil, "the row's place is known")
        local finger = MinimalPopup.fingerSize(300)
        TestRunner:assertEqual(place.on.w, finger, "an arrow is a finger wide")
        TestRunner:assertEqual(p.frame.padding_bottom, 0, "the frame's foot under the row (Size.padding.small here)")
        local function ignores(popup, name)
            for _i, e in ipairs(popup.movable and popup.movable.ignore_events or {}) do
                if e == name then return true end
            end
            return false
        end
        TestRunner:assertTrue(ignores(p, "swipe"), "a swipe is the popup's, not the box's to move it (KOReader's window's way)")
        local function centre(r) return at(100 + r.x + r.w / 2, 100 + r.y + r.h / 2) end
        TestRunner:assertEqual(p:onTap(nil, { pos = centre(place.on) }), true)
        TestRunner:assertEqual(went[1].index, 2, "on: the next one")
        TestRunner:assertEqual(went[1].popup, p, "the popup it turns from")
        p:onTap(nil, { pos = centre(place.back) })
        TestRunner:assertEqual(went[2].index, 3, "back from the first: the last")
        -- the two zones meet at the count's middle: a tap on the count's first half is back, on its second half on
        TestRunner:assertEqual(place.back.x + place.back.w, place.on.x)
        p:onTap(nil, { pos = at(100 + place.on.x - 1, 100 + place.on.y + 5) })
        TestRunner:assertEqual(went[3].index, 3, "just before the middle: back")
        p:onTap(nil, { pos = at(100 + place.on.x, 100 + place.on.y + 5) })
        TestRunner:assertEqual(went[4].index, 2, "from the middle on: the next one")
        went[3], went[4] = nil, nil
        -- a swipe left is the next one, right the one before (KOReader's window)
        TestRunner:assertEqual(p:onSwipe(nil, { direction = "west", pos = at(300, 150) }), true)
        TestRunner:assertEqual(went[3].index, 2)
        p:onSwipe(nil, { direction = "east", pos = at(300, 150) })
        TestRunner:assertEqual(went[4].index, 3)
        TestRunner:assertEqual(expanded, 0, "no turn opened the full window")
        -- the text above the row is the popup's as ever: the full window
        p:onTap(nil, { pos = at(300, 120) })
        TestRunner:assertEqual(expanded, 1)
        TestRunner:assertEqual(#went, 4)
        -- one answer: no row, a swipe sideways does nothing
        MinimalPopup.showForResponse({ history = history("A definition."), viewer = keepingViewer({}), turn = turning(1, 1) })
        TestRunner:assertEqual(shown.turn_place, nil)
        TestRunner:assertTrue(ignores(shown, "swipe"), "one answer: no swipe moves the box either")
        TestRunner:assertEqual(shown:onSwipe(nil, { direction = "west", pos = at(300, 150) }), false)
        TestRunner:assertEqual(#went, 4)
    end)
    TextWidget.getSize = had_size
    Screen.getDPI = had_dpi
    for _i, name in ipairs(extra) do package.loaded[name] = nil end
    if not ok then error(err, 0) end
end)

-- ── The foot line, and a popup in the place of the one before (B921) ────────
-- The widgets the foot line is built of, which the shared mock has no stub
-- for; a text widget that measures itself; a screen that knows its density;
-- KOReader's small padding as a number that shows
local function withFoot(fn)
    local extra = {}
    for _i, name in ipairs({ "ui/widget/horizontalgroup", "ui/widget/verticalspan", "ui/widget/horizontalspan" }) do
        if not package.loaded[name] then
            local C = {}
            function C:new(o) return setmetatable(o or {}, { __index = self }) end
            package.loaded[name] = C
            extra[#extra + 1] = name
        end
    end
    local TextWidget = assert(captured(MinimalPopup.init, "TextWidget"), "the popup's text widget class")
    local had_size = rawget(TextWidget, "getSize")
    TextWidget.getSize = function(self) return { w = 12 * #(self.text or ""), h = 30 } end
    local had_dpi = rawget(Screen, "getDPI")
    Screen.getDPI = function() return 300 end
    local had_small = Size.padding.small
    Size.padding.small = 4
    local ok, err = pcall(withWidgets, fn)
    Size.padding.small = had_small
    TextWidget.getSize = had_size
    Screen.getDPI = had_dpi
    for _i, name in ipairs(extra) do package.loaded[name] = nil end
    if not ok then error(err, 0) end
end
local function turningTo(went)
    return function(index, count)
        return { index = index, count = count, go = function(i, popup) went[#went + 1] = { index = i, popup = popup } end }
    end
end

TestRunner:test("several answers: one low line under the text, the name in grey beside the count, cut to its room (B921)", function()
    withFoot(function()
        local turning = turningTo({})
        local finger = MinimalPopup.fingerSize(300)
        MinimalPopup.showForResponse({ history = history("A definition."), viewer = keepingViewer({}),
            turn = turning(2, 7), caption = "A Dictionary With a Very Long Name" })
        local p = shown
        local content = p.frame[1]
        TestRunner:assertEqual(content[1], p.scroll_w, "the text first")
        TestRunner:assertTrue(content[2].width <= 4, "the line right under it: the small padding at most (" .. tostring(content[2].width) .. ")")
        TestRunner:assertEqual(p.frame.padding_bottom, 4, "and the small padding under the line: no row of its own, no inset")
        local line = content[3]
        local row, name = line[1], line[3]
        -- the row: what it starts in from the text's edge, an arrow, a gap, the count, a gap, an arrow
        -- (here: the count "2 / 7" 60 wide and 30 tall, an arrow 36 wide, a gap a third of the line's height)
        local back, count, on = row[2], row[4], row[6]
        TestRunner:assertEqual(count.text, "2 / 7", "the count between the arrows")
        TestRunner:assertEqual(back[1].text, MinimalPopup.TURN_SIGNS.left)
        TestRunner:assertEqual(on[1].text, MinimalPopup.TURN_SIGNS.right)
        TestRunner:assertEqual(back.dimen.h, 30, "the line is as tall as its small text: the arrows stand inside it")
        TestRunner:assertEqual(back.dimen.w, 36, "an arrow takes its own width: no column a finger wide around it")
        TestRunner:assertEqual(row[3].width, 10, "a small gap off the count")
        TestRunner:assertEqual(row[5].width, 10)
        TestRunner:assertTrue(MinimalPopup.FOOT_FONT.text <= 16 and MinimalPopup.FOOT_FONT.arrow < 28,
            "small text, smaller arrows than the row of its own had")
        TestRunner:assertEqual(p.turn_place.on.h, finger, "an arrow still takes a touch a finger tall, up over the text's end")
        TestRunner:assertEqual(p.turn_place.on.w, finger, "and a finger wide, from the count's middle")
        TestRunner:assertEqual(p.turn_place.back.w, finger)
        local lead = MinimalPopup.turnLead({ border = p.frame.bordersize, inset = p.frame.padding, zone = finger,
            count_w = 60, arrow_w = 36, gap = 10 })
        TestRunner:assertEqual(row[1].width, lead, "the row starts where the arrow back has a finger of the frame")
        TestRunner:assertEqual(p.turn_place.back.x, 0)
        TestRunner:assertEqual(p.turn_place.row.x, p.frame.bordersize + p.frame.padding + lead)
        TestRunner:assertEqual(name.text, "A Dictionary With a Very Long Name")
        TestRunner:assertEqual(name.face, count.face, "in the count's small face")
        TestRunner:assertTrue(name.fgcolor ~= nil, "in grey")
        TestRunner:assertEqual(line[2].width, 20, "set off from the arrows by twice their gap")
        -- what the line has left beside the row, that gap and the corner sign: KOReader's
        -- text widget cuts the name there with an ellipsis
        local row_w = lead + 2 * 36 + 2 * 10 + 60
        TestRunner:assertEqual(name.max_width, BOX_TEXT_W - row_w - 20 - (22 + 4))
        TestRunner:assertTrue(row_w < 2 * finger, "the whole row is narrower than the two columns it had")
        TestRunner:assertEqual(p.scroll_w.width, BOX_TEXT_W, "the name never widens the box")
        -- a popup that turns keeps its width whatever its text: the next entry stands in its place
        local lined = { markdown_font_size = 20, answerWidget = function(_self, _text, w, h)
            return linedWidget({ 400, 300 })(w, h)
        end }
        MinimalPopup.showForResponse({ history = history("a"), viewer = lined, turn = turning(1, 2) })
        TestRunner:assertEqual(shown.hugs_text, nil, "no hugging while there are answers to turn through")
        TestRunner:assertEqual(shown.scroll_w.width, BOX_TEXT_W)
        -- one answer with a name (the caller's choice): the name alone, and the box still hugs its text
        MinimalPopup.showForResponse({ history = history("a"), viewer = lined, caption = "A Dictionary With a Very Long Name" })
        p = shown
        TestRunner:assertEqual(p.turn_place, nil, "no arrows")
        TestRunner:assertEqual(p.hugs_text, true)
        line = p.frame[1][3]
        TestRunner:assertEqual(#line, 1, "the name alone in the line")
        TestRunner:assertEqual(line[1].max_width, p.scroll_w.width + p.frame.padding_right - (22 + 4),
            "cut to the box its text made, short of the sign")
        -- no name and one answer: no line at all, the frame as it always was
        MinimalPopup.showForResponse({ history = history("a"), viewer = lined, caption = "  " })
        TestRunner:assertEqual(shown.frame[1], shown.scroll_w)
        MinimalPopup.showForResponse({ history = history("a"), viewer = lined })
        TestRunner:assertEqual(shown.frame[1], shown.scroll_w)
    end)
    -- the room a name has, pure
    TestRunner:assertEqual(MinimalPopup.captionRoom({ content_w = 700, turn_w = 274, gap = 10, sign_w = 26, least = 90 }), 390)
    -- a screen whose density is not known (no finger): an arrow's touch is its half of the row
    withFoot(function()
        local had = rawget(Screen, "getDPI")
        Screen.getDPI = nil
        local ok, err = pcall(function()
            MinimalPopup.showForResponse({ history = history("A definition."), viewer = keepingViewer({}), turn = turningTo({})(1, 3) })
            local place = shown.turn_place
            TestRunner:assertEqual(place.on.w, 36 + 10 + 30, "an arrow, the gap and half the count")
            TestRunner:assertEqual(place.back.x + place.back.w, place.on.x)
            TestRunner:assertEqual(place.back.x, place.row.x, "the row at the text's edge, the zone its first half")
        end)
        Screen.getDPI = had
        if not ok then error(err, 0) end
    end)
    TestRunner:assertEqual(MinimalPopup.captionRoom({ content_w = 700, turn_w = 0, gap = 10, sign_w = 26, least = 90 }), 674,
        "alone in the line: no gap to keep from a count")
    TestRunner:assertEqual(MinimalPopup.captionRoom({ content_w = 380, turn_w = 274, gap = 10, sign_w = 26, least = 90 }), nil,
        "too little for a few letters: no name, the count alone")
end)

TestRunner:test("where the next answer stands: on the side of the word the one before stood on, its edge by the word kept (B921)", function()
    -- which side of its word a box is on, read off the screen
    local word = { x = 300, y = 400, w = 80, h = 30 }
    TestRunner:assertEqual(MinimalPopup.sideOf({ x = 71, y = 150, w = 600, h = 240 }, word, word), "above")
    TestRunner:assertEqual(MinimalPopup.sideOf({ x = 71, y = 440, w = 600, h = 240 }, word, word), "below")
    TestRunner:assertEqual(MinimalPopup.sideOf({ x = 71, y = 150, w = 600, h = 262 }, word, word), "above",
        "a box that reaches a few pixels into the word's line is still above it")
    TestRunner:assertEqual(MinimalPopup.sideOf({ x = 71, y = 300, w = 600, h = 240 }, word, word), nil, "over the word: neither")
    TestRunner:assertEqual(MinimalPopup.sideOf({ x = 71, y = 150, w = 600, h = 240 }, nil, nil), nil, "no word known")
    -- a passage over several lines: above its first line, under its last
    local first, last = { x = 300, y = 400, w = 80, h = 30 }, { x = 40, y = 520, w = 200, h = 30 }
    TestRunner:assertEqual(MinimalPopup.sideOf({ x = 71, y = 560, w = 600, h = 100 }, first, last), "below")
    TestRunner:assertEqual(MinimalPopup.sideOf({ x = 71, y = 440, w = 600, h = 60 }, first, last), nil, "between its lines")

    -- how tall the next one may be there: a cap of 650, a frame that adds 60, 170 the least worth a box,
    -- a screen 1448 tall
    local above = { x = 71, top = 150, bottom = 390, side = "above" }
    TestRunner:assertEqual(MinimalPopup.capStaying(above, 650, 60, 170, 1448), 330, "above: down to where the foot was, up to the screen's top")
    TestRunner:assertEqual(MinimalPopup.capStaying({ x = 71, top = 700, bottom = 900, side = "above" }, 650, 60, 170, 1448), 650,
        "room enough: the cap as it is")
    TestRunner:assertEqual(MinimalPopup.capStaying({ x = 71, top = 20, bottom = 229, side = "above" }, 650, 60, 170, 1448), nil,
        "too little there for a few lines: placed as a first popup is")
    TestRunner:assertEqual(MinimalPopup.capStaying({ x = 71, top = 20, bottom = 230, side = "above" }, 650, 60, 170, 1448), 170)
    local below = { x = 71, top = 1000, bottom = 1200, side = "below" }
    TestRunner:assertEqual(MinimalPopup.capStaying(below, 650, 60, 170, 1448), 388, "below: from where the top was to the screen's foot")
    TestRunner:assertEqual(MinimalPopup.capStaying({ x = 71, top = 1300, bottom = 1440, side = "below" }, 650, 60, 170, 1448), nil)
    TestRunner:assertEqual(MinimalPopup.capStaying({ x = 71, top = 1000, bottom = 1200 }, 650, 60, 170, 1448), 388,
        "a box the reader moved over its word: its top stays")
    TestRunner:assertEqual(MinimalPopup.capStaying(nil, 650, 60, 170, 1448), nil, "a first popup")
    TestRunner:assertEqual(MinimalPopup.capStaying({ side = "above" }, 650, 60, 170, 1448), nil, "a place that is not one")

    -- where KOReader's container puts it then: its own rule for an anchored window that hangs under its
    -- anchor (MovableContainer:ensureAnchor), in either direction of the interface
    local function koreader(a, w, h, screen_w, screen_h, mirrored)
        local left = mirrored and (a.x + a.w - w) or a.x
        if left < 0 then left = 0 elseif left + w > screen_w then left = screen_w - w end
        local over, under = a.y - h, screen_h - (a.y + a.h + h)
        local top
        if under >= 0 then top = a.y + a.h
        elseif over >= 0 then top = a.y - h
        elseif over >= under then top = 0
        else top = screen_h - h end
        return left, math.max(top, 0)
    end
    for _i, mirrored in ipairs({ false, true }) do
        -- a short entry after a tall one, above the word: its foot stays on the word's side
        local a, under = MinimalPopup.stayAnchor(above, 600, 120, 1448)
        TestRunner:assertEqual(under, true)
        local left, top = koreader(a, 600, 120, 1072, 1448, mirrored)
        TestRunner:assertEqual(left, 71, "the left edge where it was")
        TestRunner:assertEqual(top + 120, 390, "the foot where it was: it does not jump under the word")
        -- a tall one after a short one: it grows upward
        left, top = koreader(MinimalPopup.stayAnchor(above, 600, 380, 1448), 600, 380, 1072, 1448, mirrored)
        TestRunner:assertEqual(top + 380, 390)
        -- one a pixel taller than the room above stays on the screen and on its side
        left, top = koreader(MinimalPopup.stayAnchor(above, 600, 391, 1448), 600, 391, 1072, 1448, mirrored)
        TestRunner:assertEqual(top, 0, "never under the word, where KOReader's own rule would put it")
        -- under the word: the top stays, whatever the height
        left, top = koreader(MinimalPopup.stayAnchor(below, 600, 120, 1448), 600, 120, 1072, 1448, mirrored)
        TestRunner:assertEqual(top, 1000)
        left, top = koreader(MinimalPopup.stayAnchor(below, 600, 440, 1448), 600, 440, 1072, 1448, mirrored)
        TestRunner:assertEqual(top, 1000)
        TestRunner:assertEqual(left, 71)
        -- taller than the room under it: up as far as it must to be whole on the screen
        left, top = koreader(MinimalPopup.stayAnchor(below, 600, 500, 1448), 600, 500, 1072, 1448, mirrored)
        TestRunner:assertEqual(top + 500, 1448)
    end
    -- (a rectangle of its own at every call: KOReader's container writes on the one it is given)
    TestRunner:assertTrue(MinimalPopup.stayAnchor(above, 600, 120, 1448) ~= MinimalPopup.stayAnchor(above, 600, 120, 1448))
end)

TestRunner:test("the next answer is laid out for the place it takes, and says where it stands for the one after (B921)", function()
    withFoot(function()
        local MovableContainer = assert(captured(MinimalPopup.buildAnchor, "MovableContainer"), "the popup's container class")
        local had = rawget(MovableContainer, "ensureAnchor")
        MovableContainer.ensureAnchor = function() end
        local ok, err = pcall(function()
            local turning = turningTo({})
            local word = { { x = 300, y = 410, w = 60, h = 20 } }
            local long = { markdown_font_size = 20, answerWidget = function(_self, _text, w, h) return htmlWidget(5000)(w, h) end }
            local short = keepingViewer({})
            -- what the frame adds here: the line (30) between two small paddings, a border of 1 each side
            local chrome = 4 + 30 + 4 + 2
            -- the one before stood above its word, from 190 to 400
            MinimalPopup.showForResponse({ history = history("short"), viewer = short, turn = turning(2, 3),
                word_boxes = word, ui = {}, stay = { x = 50, top = 190, bottom = 400, side = "above" } })
            local p = shown
            TestRunner:assertTrue(p.stay ~= nil, "the place is taken")
            TestRunner:assertEqual(p.cap, CAP, "room enough above: the cap as it is")
            local a, under = p.movable.anchor()
            TestRunner:assertEqual(a.x, 50, "the left edge where it was")
            TestRunner:assertEqual(a.y + 200, 400, "the foot where it was (a frame 200 tall here)")
            TestRunner:assertEqual(a.w, 600, "as wide as the frame: the edge holds in an interface that runs right to left")
            TestRunner:assertEqual(a.h, 0)
            TestRunner:assertEqual(under, true)
            -- a long entry in a low place: as tall as the room above the word, and it scrolls there
            MinimalPopup.showForResponse({ history = history("long"), viewer = long, turn = turning(2, 3),
                word_boxes = word, ui = {}, stay = { x = 50, top = 60, bottom = 200, side = "above" } })
            p = shown
            TestRunner:assertEqual(p.cap, 200 - chrome, "the room down to where the foot was, less the frame")
            TestRunner:assertEqual(p.stands_beside, true)
            TestRunner:assertTrue(p:hasOverflow(), "the entry scrolls in it")
            -- the one before stood under its word: the top stays
            MinimalPopup.showForResponse({ history = history("long"), viewer = long, turn = turning(2, 3),
                word_boxes = word, ui = {}, stay = { x = 50, top = 440, bottom = 520, side = "below" } })
            p = shown
            TestRunner:assertEqual(p.cap, 600 - 440 - chrome, "the room from where the top was to the screen's foot")
            MinimalPopup.showForResponse({ history = history("short"), viewer = short, turn = turning(2, 3),
                word_boxes = word, ui = {}, stay = { x = 50, top = 300, bottom = 380, side = "below" } })
            a = shown.movable.anchor()
            TestRunner:assertEqual(a.y, 300, "the top where it was")
            -- that side has too little room for a few lines: placed as a first popup, by its word
            MinimalPopup.showForResponse({ history = history("short"), viewer = short, turn = turning(2, 3),
                word_boxes = word, ui = {}, stay = { x = 50, top = 10, bottom = 100, side = "above" } })
            p = shown
            TestRunner:assertEqual(p.stay, nil, "the place is let go")
            a, under = p.movable.anchor()
            TestRunner:assertEqual(a.y, 410 - 4, "anchored on the word, the small padding off it")
            TestRunner:assertEqual(a.h, 20 + 8)
            TestRunner:assertEqual(under, true, "under it by preference, as any first popup")
            -- the panel is at the screen's foot whatever stood before
            MinimalPopup.showForResponse({ history = history("short"), viewer = short, turn = turning(2, 3), style = "panel",
                word_boxes = word, ui = {}, stay = { x = 50, top = 190, bottom = 400, side = "above" } })
            TestRunner:assertEqual(shown.stay, nil)
            TestRunner:assertEqual(shown.movable, nil)
            TestRunner:assertEqual(shown:placed(), nil, "and has no place to hand on")

            -- where a popup stands, for the one that takes its place
            MinimalPopup.showForResponse({ history = history("short"), viewer = short, turn = turning(1, 3),
                word_boxes = word, ui = {} })
            p = shown
            TestRunner:assertEqual(p:placed(), nil, "not on the screen yet: nothing to take the place of")
            painted(p)
            p.home = { x = 0, y = 0 }
            local at_now = p:placed()
            TestRunner:assertEqual(at_now.x, 100)
            TestRunner:assertEqual(at_now.top, 100)
            TestRunner:assertEqual(at_now.bottom, 300)
            TestRunner:assertEqual(at_now.side, "above", "read off the screen: its foot is over the word (at 410)")
            -- moved by the reader under the word, or over it
            p.movable.dimen = { x = 100, y = 440, w = 600, h = 150 }
            TestRunner:assertEqual(p:placed().side, "below")
            p.movable.dimen = { x = 100, y = 300, w = 600, h = 200 }
            TestRunner:assertEqual(p:placed().side, nil, "over its word: neither side, its top stays")
            TestRunner:assertEqual(p:placed().top, 300)
            -- the caller hands it on at a turn
            local spec_src = read("koassistant/ui/minimal_popup.lua")
            TestRunner:assertTrue(spec_src:find("stay = opts.stay,", 1, true) ~= nil, "showForResponse takes the place")
            TestRunner:assertTrue(spec_src:find("caption = opts.caption,", 1, true) ~= nil)
        end)
        MovableContainer.ensureAnchor = had
        if not ok then error(err, 0) end
    end)
end)

TestRunner:test("no swipe and no drag moves a popup: a swipe sideways turns, a hold is handed out as ever (B921)", function()
    withFoot(function()
        local went = {}
        local turning = turningTo(went)
        local function ignores(popup, name)
            for _i, e in ipairs(popup.movable and popup.movable.ignore_events or {}) do
                if e == name then return true end
            end
            return false
        end
        MinimalPopup.showForResponse({ history = history("A definition."), viewer = keepingViewer({}),
            turn = turning(1, 3) })
        local p = shown
        painted(p)
        for _i, name in ipairs({ "swipe", "touch", "pan", "pan_release" }) do
            TestRunner:assertTrue(ignores(p, name), "KOReader's container is given no " .. name .. " to move the box by")
        end
        for _i, name in ipairs({ "hold", "hold_pan", "hold_release" }) do
            TestRunner:assertTrue(ignores(p, name), "a " .. name .. " is the popup's to hand out")
        end
        local moved = 0
        p.movable.onMovableSwipe = function() moved = moved + 1 return true end
        TestRunner:assertEqual(p:onSwipe(nil, { direction = "north", pos = at(300, 150) }), false, "up and down are the text's (it scrolls)")
        TestRunner:assertEqual(p:onSwipe(nil, { direction = "southeast", pos = at(300, 150) }), false)
        TestRunner:assertEqual(moved, 0, "no swipe moves the box")
        TestRunner:assertEqual(p:onSwipe(nil, { direction = "west", pos = at(300, 150) }), true)
        TestRunner:assertEqual(went[1].index, 2, "sideways still turns")
        -- a hold on the box still moves it (the popup hands it to KOReader's container itself)
        local held = 0
        p.movable.onMovableHold = function() held = held + 1 return true end
        p:onPopupHold(nil, { pos = at(102, 150) })
        TestRunner:assertEqual(held, 1, "a hold on the frame's own margin is the box's")
        -- an answer's popup with nothing to turn through: the same
        MinimalPopup.showForResponse({ history = history("A definition."), viewer = keepingViewer({}) })
        p = shown
        painted(p)
        for _i, name in ipairs({ "swipe", "touch", "pan", "pan_release" }) do
            TestRunner:assertTrue(ignores(p, name), "one answer: no " .. name .. " for the container either")
        end
        TestRunner:assertEqual(p.turn_place, nil)
        p.movable.onMovableSwipe = function() moved = moved + 1 return true end
        TestRunner:assertEqual(p:onSwipe(nil, { direction = "east", pos = at(300, 150) }), false, "and nothing to turn")
        TestRunner:assertEqual(moved, 0)
        -- nothing asks for the old way: the popup has no switch for it
        local src = read("koassistant/ui/minimal_popup.lua")
        TestRunner:assertTrue(src:find("onMovableSwipe", 1, true) == nil, "the popup never hands a swipe to KOReader's container")
        TestRunner:assertTrue(src:find("opts.still", 1, true) == nil and read("koassistant/ui/dict_popup.lua"):find("still = true", 1, true) == nil)
    end)
end)

-- ── Page keys, held arrows, the list of the answers (B1009, B960) ───────────
-- Keys as an e-reader with buttons has them
local function withKeys(fn)
    local had_keys, had_input = rawget(Device, "hasKeys"), rawget(Device, "input")
    Device.hasKeys = function() return true end
    Device.input = { group = { Back = "Back", PgFwd = "PgFwd", PgBack = "PgBack" } }
    local ok, err = pcall(fn)
    Device.hasKeys, Device.input = had_keys, had_input
    if not ok then error(err, 0) end
end
-- What a page key asks the popup for, by the name of its handler
local function press(p, key)
    for name, seq in pairs(p.key_events) do
        if seq[1][1] == key then return p["on" .. name](p) end
    end
    error("no key event for " .. key)
end
-- Several answers and what turning was asked: { index, at_end } each
local function turningAt(went, index, count, list)
    return { index = index, count = count, list = list,
        go = function(i, _popup, at_end) went[#went + 1] = { index = i, at_end = at_end } end }
end

TestRunner:test("no page key closes a popup: at the end of the only answer it does nothing, whatever the shape (B960)", function()
    withKeys(function()
        withWidgets(function()
            for _i, style in ipairs({ "box", "panel" }) do
                local closed, expanded = 0, 0
                MinimalPopup.showForResponse({ history = history("An answer."), viewer = keepingViewer({}), style = style,
                    on_close = function() closed = closed + 1 end, on_expand = function() expanded = expanded + 1 end })
                painted(shown)
                TestRunner:assertEqual(press(shown, "PgFwd"), true, style .. ": the key is the popup's: the page under it does not turn")
                TestRunner:assertEqual(press(shown, "PgBack"), true)
                TestRunner:assertEqual(closed + expanded, 0, style .. ": it neither closes the popup nor opens the window")
                TestRunner:assertEqual(press(shown, "Back"), true)
                TestRunner:assertEqual(closed, 1, style .. ": Back closes it")
            end
        end)
        -- a kept note's popup is this engine's too
        withWidgets(function()
            MinimalPopup.showForResponse({ text = "A kept answer.", viewer = keepingViewer({ can = false }),
                more = { rows = { { text = "Edit note", callback = function() end } } } })
            painted(shown)
            local closes = 0
            shown.onClose = function() closes = closes + 1 return true end
            press(shown, "PgFwd")
            press(shown, "PgBack")
            TestRunner:assertEqual(closes, 0, "a kept note stays open too")
        end)
    end)
end)

TestRunner:test("several answers: a page key left over goes to the next one, or to the one before at its end, round the ends (B1009)", function()
    withKeys(function()
        withFoot(function()
            local went = {}
            MinimalPopup.showForResponse({ history = history("A definition."), viewer = keepingViewer({}),
                turn = turningAt(went, 2, 3) })
            painted(shown)
            press(shown, "PgFwd")
            TestRunner:assertEqual(went[1].index, 3)
            TestRunner:assertEqual(went[1].at_end, nil, "the next one from its start")
            press(shown, "PgBack")
            TestRunner:assertEqual(went[2].index, 1)
            TestRunner:assertEqual(went[2].at_end, true, "the one before from its end: read on backwards")
            MinimalPopup.showForResponse({ history = history("A definition."), viewer = keepingViewer({}),
                turn = turningAt(went, 3, 3) })
            press(shown, "PgFwd")
            TestRunner:assertEqual(went[3].index, 1, "after the last the first, as KOReader's window turns")
            -- a swipe and a tap on an arrow show an answer from its start, back too
            painted(shown)
            shown:onSwipe(nil, { direction = "east", pos = at(300, 150) })
            TestRunner:assertEqual(went[4].index, 2)
            TestRunner:assertEqual(went[4].at_end, nil)
        end)
    end)
    -- with a keyboard: Shift and a page key, straight to the next or the one
    -- before, each from its start; the key KOReader has for it where a device
    -- has no Shift
    for _i, device in ipairs({ { modifier = "Shift", hasKeyboard = true }, { modifier = "ScreenKB", hasScreenKB = true }, {} }) do
        local had = { hasKeyboard = rawget(Device, "hasKeyboard"), hasScreenKB = rawget(Device, "hasScreenKB") }
        Device.hasKeyboard = function() return device.hasKeyboard == true end
        Device.hasScreenKB = function() return device.hasScreenKB == true end
        local ok, err = pcall(function()
            withKeys(function()
                withFoot(function()
                    local went = {}
                    MinimalPopup.showForResponse({ history = history("A definition."), viewer = keepingViewer({}),
                        turn = turningAt(went, 2, 3) })
                    painted(shown)
                    local taken = {}
                    for name, seq in pairs(shown.key_events) do
                        if seq[1][2] then taken[seq[1][1] .. " " .. seq[1][2]] = name end
                    end
                    if not device.modifier then
                        TestRunner:assertEqual(next(taken), nil, "no keyboard: no key with another")
                        return
                    end
                    for _j, key in ipairs({ "PgFwd", "PgBack" }) do
                        local name = taken[device.modifier .. " " .. key]
                        TestRunner:assertEqual(shown["on" .. tostring(name)](shown), true, device.modifier .. " and " .. key)
                    end
                    TestRunner:assertEqual(went[1].index, 3)
                    TestRunner:assertEqual(went[2].index, 1)
                    TestRunner:assertEqual(went[2].at_end, nil, "the one before from its start too, as KOReader's window has it")
                end)
            end)
        end)
        Device.hasKeyboard, Device.hasScreenKB = had.hasKeyboard, had.hasScreenKB
        if not ok then error(err, 0) end
    end
    -- from its end: a long answer scrolls there, a short one has no other place
    withWidgets(function()
        for _i, case in ipairs({ { needs = CAP * 3, to = 1 }, { needs = 100 } }) do
            local ratio
            local viewer = { markdown_font_size = 20, answerWidget = function(_self, _text, w, h)
                local widget = htmlWidget(case.needs)(w, h)
                function widget.scrollToRatio(_w, r) ratio = r end
                return widget
            end }
            MinimalPopup.showForResponse({ history = history("a"), viewer = viewer })
            shown:toEnd()
            TestRunner:assertEqual(ratio, case.to)
        end
    end)
end)

TestRunner:test("a hold on an arrow goes to the first or the last answer at once; on a line of text it stays the text's (B1009)", function()
    withFoot(function()
        local went, selected = {}, 0
        local viewer = keepingViewer({}, nil)
        -- a line of text the arrow's touch reaches over: 150 to 290 across, 230 to 255 down on the
        -- screen (the frame stands at 100, 100; its text area too, with no inset here)
        viewer.answerWidget = function(_self, _text, w, h)
            local widget = htmlWidget(100)(w, h)
            widget.htmlbox_widget.dimen = { x = 101, y = 101, w = 598, h = 164 }
            widget.htmlbox_widget.page_number = 1
            widget.htmlbox_widget.document = { openPage = function()
                return { getPageText = function() return { { x0 = 49, y0 = 129, x1 = 189, y1 = 154 } } end, close = function() end }
            end }
            return widget
        end
        MinimalPopup.showForResponse({ history = history("A definition."), viewer = viewer, turn = turningAt(went, 2, 4) })
        local p = shown
        painted(p)
        p.onHoldStartText = function() selected = selected + 1 return true end
        local moved = 0
        p.movable.onMovableHold = function() moved = moved + 1 return true end
        local place = p.turn_place
        local function on(r) return { pos = at(100 + r.x + r.w / 2, 100 + r.y + r.h - 10) } end
        TestRunner:assertEqual(p:onPopupHold(nil, on(place.on)), true)
        TestRunner:assertEqual(went[1].index, 4, "the arrow on: the last one, while the finger still rests there")
        TestRunner:assertEqual(p:onPopupHoldPan(nil, on(place.on)), true)
        TestRunner:assertEqual(p:onPopupHoldRelease(nil, on(place.on)), true)
        TestRunner:assertEqual(#went, 1, "its release does nothing more")
        p:onPopupHold(nil, on(place.back))
        TestRunner:assertEqual(went[2].index, 1, "the arrow back: the first one")
        p:onPopupHoldRelease(nil, on(place.back))
        TestRunner:assertEqual(moved + selected, 0, "neither the box nor the text takes it")
        -- a word on the last line, under the arrow's touch: looked up as anywhere
        local word = { pos = at(170, 240) }
        TestRunner:assertEqual(p:onTurnArrow(word.pos), -1, "a tap there turns")
        p:onPopupHold(nil, word)
        TestRunner:assertEqual(selected, 1, "a hold there is the text's")
        TestRunner:assertEqual(#went, 2)
        -- the one that is shown already: nothing
        MinimalPopup.showForResponse({ history = history("A definition."), viewer = keepingViewer({}), turn = turningAt(went, 1, 4) })
        painted(shown)
        shown:onPopupHold(nil, on(shown.turn_place.back))
        TestRunner:assertEqual(#went, 2, "held on the first: it is the first")
    end)
end)

TestRunner:test("the name at the foot opens the list of the answers: a sign says so, a touch the rest of the line wide (B1009)", function()
    -- pure: from the arrow on to the frame's far edge, as low as the line and the blank over it
    local s = { border = 2, inset = 22, foot = 4, row_h = 30, zone = 106, count_w = 60, arrow_w = 14, gap = 10 }
    local place = MinimalPopup.turnPlace(600, 200, s, false)
    local r = MinimalPopup.listPlace(place, 600, 200, { over = 4, under = 10 }, false)
    TestRunner:assertEqual(r.x, 212, "where the arrow's touch ends")
    TestRunner:assertEqual(r.x + r.w, 600, "to the frame's far edge")
    TestRunner:assertEqual(r.y, 160, "no higher than the blank over the line: the text keeps its tap")
    TestRunner:assertEqual(r.y + r.h, 210, "and a little under the frame, as the corner sign's touch reaches")
    local m = MinimalPopup.listPlace(MinimalPopup.turnPlace(600, 200, s, true), 600, 200, { over = 4, under = 10 }, true)
    TestRunner:assertEqual(m.x, 0, "a mirrored layout: the other side")
    TestRunner:assertEqual(m.w, 388)
    withFoot(function()
        local listed, went = {}, {}
        local expanded = 0
        local function show(turn, caption)
            MinimalPopup.showForResponse({ history = history("A definition."), viewer = keepingViewer({}), turn = turn,
                caption = caption, on_expand = function() expanded = expanded + 1 end })
            painted(shown)
            return shown
        end
        local function list(popup) listed[#listed + 1] = popup end
        local p = show(turningAt(went, 1, 3, list), "A Dictionary With a Very Long Name")
        local line = p.frame[1][3]
        local name, sign = line[3], line[5]
        TestRunner:assertEqual(sign.text, MinimalPopup.LIST_SIGN, "a small sign after the name")
        TestRunner:assertEqual(sign.face, name.face)
        TestRunner:assertTrue(sign.fgcolor ~= nil, "in the name's grey")
        TestRunner:assertEqual(line[4].width, 5)
        local plain = show(turningAt(went, 1, 3), "A Dictionary With a Very Long Name").frame[1][3][3]
        TestRunner:assertEqual(name.max_width, plain.max_width - 5 - 12 * #MinimalPopup.LIST_SIGN,
            "the sign's room comes off the name's, which is cut there: the sign never is")
        TestRunner:assertEqual(shown.list_place, nil, "a caller with no list: a name as before")
        TestRunner:assertEqual(#shown.frame[1][3], 3)
        -- a tap on the name
        local z = p.list_place
        TestRunner:assertEqual(z.y, 200 - 1 - 4 - 30 - 4)
        TestRunner:assertEqual(p:onTap(nil, { pos = at(100 + z.x + 60, 100 + z.y + 20) }), true)
        TestRunner:assertEqual(listed[1], p, "the caller is asked for its list, with the popup it hangs from")
        TestRunner:assertEqual(expanded, 0)
        -- a little above the line: the text's, the full window
        p:onTap(nil, { pos = at(100 + z.x + 60, 100 + z.y - 2) })
        TestRunner:assertEqual(expanded, 1)
        TestRunner:assertEqual(#listed, 1)
        -- the corner sign's touch lies over the end of the line and comes first
        local kept = 0
        p.keep = { toggle = function() kept = kept + 1 end }
        p:onTap(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) })
        TestRunner:assertEqual(kept, 1)
        TestRunner:assertEqual(#listed, 1)
        -- no name shown: nothing to tap
        p = show(turningAt(went, 1, 3, list), nil)
        TestRunner:assertEqual(p.list_place, nil)
        TestRunner:assertEqual(p:onListPlace(at(400, 280)), false)
        TestRunner:assertEqual(#went, 0, "no tap here turned")
        -- the list hangs from the popup, as its menu does
        local dialog = { movable = { dimen = { w = 600, h = 150 } } }
        local with, under = p:keepAnchor()(dialog)
        TestRunner:assertEqual(with.y + with.h, 300, "under the popup")
        TestRunner:assertEqual(with.x, 100)
        TestRunner:assertEqual(under, true)
        -- a lookup that cannot be kept: its sign's zone is the menu's before it is the list's
        MinimalPopup.showForResponse({ history = history("A definition."), viewer = menuViewer({ can = false }, {}),
            turn = turningAt(went, 1, 3, list), caption = "A Dictionary" })
        p = shown
        painted(p)
        p:onTap(nil, { pos = at(ON_SIGN[1], ON_SIGN[2]) })
        TestRunner:assertTrue(shown ~= p and said(shown):find("Minimal Popup Settings…", 1, true) ~= nil, "the menu")
        TestRunner:assertEqual(#listed, 1, "not the list")
    end)
end)

TestRunner:test("closed by the reader with nothing after it, the passage stays marked a moment; any other way out takes the mark off (B1009)", function()
    local SelectionMark = require("koassistant.ui.selection_mark")
    local real = { clear = SelectionMark.clear, linger = SelectionMark.linger, show = SelectionMark.show, shown = SelectionMark.shown }
    local did = {}
    SelectionMark.clear = function() did[#did + 1] = "clear" return true end
    SelectionMark.linger = function() did[#did + 1] = "linger" return true end
    SelectionMark.show = function() did[#did + 1] = "show" return true end
    SelectionMark.shown = function() return false end
    -- (the close the UI manager tells a window about)
    local real_close = UIManager.close
    UIManager.close = function(_self, w) if w and w.onCloseWidget then w:onCloseWidget() end end
    local ok, err = pcall(withWidgets, function()
        local selection = { pos0 = "/body/p[1]/text().0", pos1 = "/body/p[1]/text().5", text = "words" }
        local function show(style)
            did = {}
            MinimalPopup.showForResponse({ history = history("An answer."), viewer = keepingViewer({}), style = style,
                selection_data = selection, ui = { document = {} }, on_expand = function() did[#did + 1] = "window" end })
            painted(shown)
            TestRunner:assertEqual(table.concat(did, " "), "show", "marked while the popup shows")
            did = {}
            return shown
        end
        show():onTap(nil, { pos = at(300, 500) })
        TestRunner:assertEqual(table.concat(did, " "), "linger", "a tap outside")
        show():onDismiss()
        TestRunner:assertEqual(table.concat(did, " "), "linger", "Back")
        show("panel"):onSwipe(nil, { direction = "south", pos = at(300, 500) })
        TestRunner:assertEqual(table.concat(did, " "), "linger", "the panel's swipe")
        show():onTap(nil, { pos = at(300, 150) })
        TestRunner:assertEqual(table.concat(did, " "), "clear window", "a tap inside: the window follows, the mark goes first")
        show():onClose()
        TestRunner:assertEqual(table.concat(did, " "), "clear", "a row that leads somewhere else, other code")
        local p = show()
        p.again = function() return true end
        p:reopen()
        TestRunner:assertEqual(#did, 0, "shown again at another size: the mark stays")
    end)
    for name, fn in pairs(real) do SelectionMark[name] = fn end
    UIManager.close = real_close
    if not ok then error(err, 0) end
end)

TestRunner:test("a caller's own mark, its own way to show again and a word's place (B832)", function()
    withWidgets(function()
        local toggled, again = 0, 0
        local keep = { kept = true, toggle = function() toggled = toggled + 1 end, current = function() return "saved" end }
        MinimalPopup.showForResponse({ history = history("A definition."), viewer = keepingViewer({}),
            keep = keep, again = function() again = again + 1; return true end,
            word_boxes = { { x = 500, y = 40, w = 60, h = 20 } }, marked = true })
        local p = shown
        TestRunner:assertEqual(p.keep, keep, "the caller's mark, not the chat window's Save to Note")
        TestRunner:assertEqual(p.kept, true, "shown kept as the caller says")
        p:reopen()
        TestRunner:assertEqual(again, 1, "a size change shows the caller's answer again its own way")
        TestRunner:assertEqual(p.word_boxes and p.word_boxes[1].x, 500, "the looked-up word's place, which the box stands beside")
    end)
end)

-- ── A caller's row of buttons under the answer (B1009) ──────────────────────
-- The engine of the windows' rows and KOReader's table of buttons as far as
-- the popup asks them (what they do: test_window_buttons.lua; how it looks:
-- the real app)
local ROW_H = 40
local function withRow(fn)
    local names = { engine = "koassistant.ui.window_buttons", table_ = "ui/widget/buttontable" }
    local saved = {}
    for key, name in pairs(names) do saved[key] = package.loaded[name] end
    local seen = { laid = {}, freed = 0, closed = {} }
    package.loaded[names.engine] = {
        rows = function(window, name, defs)
            seen.laid[#seen.laid + 1] = { window = window, name = name, width = window.width,
                padding = window.button_padding, plugin = window._plugin, configuration = window.configuration }
            local row = {}
            for i, def in ipairs(defs) do row[i] = def end
            row[#row + 1] = { id = "more", text = "More…" }
            seen.rows = { row }
            return seen.rows
        end,
        closeMore = function(window) seen.closed[#seen.closed + 1] = window end,
        icons = function(features) return features.window_button_icons == true end,
    }
    local Table = {}
    function Table:new(o) return setmetatable(o or {}, { __index = self }) end
    function Table:getSize() return { w = self.width, h = ROW_H } end
    function Table:free() seen.freed = seen.freed + 1 end
    package.loaded[names.table_] = Table
    -- (what the shared mock's sizes and groups lack)
    local had_line, had_default = Size.line.medium, Size.padding.default
    Size.line.medium, Size.padding.default = 1, 5
    local Group = assert(captured(MinimalPopup.buttonRow, "VerticalGroup"), "the popup's column")
    local had_size = rawget(Group, "getSize")
    Group.getSize = function(self)
        local h = 0
        for _i, child in ipairs(self) do h = h + (child.dimen and child.dimen.h or 0) end
        return { w = 0, h = h }
    end
    local ok, err = pcall(withFoot, function() fn(seen) end)
    Group.getSize = had_size
    Size.line.medium, Size.padding.default = had_line, had_default
    for key, name in pairs(names) do package.loaded[name] = saved[key] end
    if not ok then error(err, 0) end
end
-- Two buttons, and which popup they were asked for
local function twoButtons(asked)
    return { name = "dictionary", defs = function(popup)
        if asked then asked[#asked + 1] = popup end
        return { { id = "wikipedia", text = "Wikipedia" }, { id = "search", text = "Search" } }
    end }
end
-- The popup as a paint leaves it: the text's part 200 tall (what the frame
-- here measures), the row 50 under it: from 300 to 350 on the screen
local function paintedWithRow(p)
    painted(p)
    p.outer.dimen = { x = 100, y = 100, w = 600, h = 250 }
end

TestRunner:test("a row of buttons: under the text in the popup's own border, laid out by the windows' engine for this popup (B1009)", function()
    withRow(function(seen)
        local viewer = keepingViewer({})
        viewer._plugin, viewer.configuration = { name = "the plugin" }, { features = {} }
        local asked = {}
        MinimalPopup.showForResponse({ history = history("A definition."), viewer = viewer, buttons = twoButtons(asked) })
        local p = shown
        TestRunner:assertEqual(#seen.laid, 1)
        TestRunner:assertEqual(asked[1], p, "the caller names its buttons for this popup")
        local laid = seen.laid[1]
        TestRunner:assertEqual(laid.window, p, "the popup is the engine's window: its menus hang from it")
        TestRunner:assertEqual(laid.name, "dictionary")
        TestRunner:assertEqual(laid.width, BOX_TEXT_W, "a row as wide as the popup inside its border")
        TestRunner:assertEqual(laid.plugin, viewer._plugin, "the reader's settings are the window's behind it")
        TestRunner:assertEqual(laid.configuration, viewer.configuration)
        TestRunner:assertEqual(p.button_table.width, BOX_TEXT_W - 2 * laid.padding, "the width the engine measured with")
        TestRunner:assertEqual(p.button_table.show_parent, p)
        TestRunner:assertEqual(p.button_table.buttons, seen.rows, "drawn as the engine dressed them, as every window's row is")
        -- one border around the text and the row
        TestRunner:assertTrue(p.outer ~= p.frame)
        TestRunner:assertEqual(p.outer.bordersize, 1)
        TestRunner:assertTrue(p.outer.radius ~= nil and p.outer.background ~= nil, "the box's round corners and its white ground")
        TestRunner:assertEqual(p.frame.bordersize, 0)
        TestRunner:assertEqual(p.frame.radius, nil)
        TestRunner:assertEqual(p.frame.background, nil, "a square ground of the text's own would cut the corners")
        TestRunner:assertEqual(p.outer[1][2][2][1], p.button_table, "a grey line, then the buttons, under the text")
        p:release()
        TestRunner:assertEqual(seen.freed, 1, "built and not shown: the buttons are let go with the text")
        -- a popup with no buttons is what it was
        MinimalPopup.showForResponse({ history = history("A definition."), viewer = viewer })
        TestRunner:assertEqual(shown.button_table, nil)
        TestRunner:assertEqual(shown.outer, shown.frame)
        TestRunner:assertEqual(shown.frame.bordersize, 1)
        TestRunner:assertEqual(#seen.laid, 1, "the engine is not asked")
    end)
end)

TestRunner:test("a popup with a row is always as wide as it gets, its text as tall as what the row leaves (B1009)", function()
    withRow(function()
        local MovableContainer = assert(captured(MinimalPopup.buildAnchor, "MovableContainer"))
        local had = rawget(MovableContainer, "ensureAnchor")
        MovableContainer.ensureAnchor = function() end
        local ok, err = pcall(function()
            local lined = { markdown_font_size = 20, answerWidget = function(_self, _text, w, h)
                return linedWidget({ 200, 150 })(w, h)
            end }
            MinimalPopup.showForResponse({ history = history("a"), viewer = lined })
            TestRunner:assertEqual(shown.hugs_text, true, "a short answer's box hugs its text")
            MinimalPopup.showForResponse({ history = history("a"), viewer = lined, buttons = twoButtons() })
            TestRunner:assertEqual(shown.hugs_text, nil, "with a row it does not")
            TestRunner:assertEqual(shown.scroll_w.width, BOX_TEXT_W)
            -- the place of the one before: from the word's side to where its foot was, less the row
            local long = { markdown_font_size = 20, answerWidget = function(_self, _text, w, h) return htmlWidget(5000)(w, h) end }
            local function cap(buttons)
                MinimalPopup.showForResponse({ history = history("long"), viewer = long, turn = turningTo({})(2, 3),
                    word_boxes = { { x = 300, y = 410, w = 60, h = 20 } }, ui = {}, buttons = buttons,
                    stay = { x = 50, top = 60, bottom = 250, side = "above" } })
                return shown.cap
            end
            TestRunner:assertEqual(cap(nil) - cap(twoButtons()), ROW_H + 1, "the row and its line come off the text's room")
        end)
        MovableContainer.ensureAnchor = had
        if not ok then error(err, 0) end
    end)
end)

TestRunner:test("touches on a popup with a row: the text's, the row's, and nothing between two buttons (B1009)", function()
    withRow(function()
        local went, did = {}, {}
        MinimalPopup.showForResponse({ history = history("A definition."), viewer = keepingViewer({}),
            turn = turningAt(went, 1, 3, function() did[#did + 1] = "list" end), caption = "A Dictionary", buttons = twoButtons(),
            on_expand = function() did[#did + 1] = "window" end, on_close = function() did[#did + 1] = "closed" end })
        local p = shown
        paintedWithRow(p)
        TestRunner:assertEqual(p:onTap(nil, { pos = at(300, 325) }), true)
        TestRunner:assertEqual(#did, 0, "between two buttons (a button takes its own): not the text, not outside")
        p:onSwipe(nil, { direction = "west", pos = at(300, 325) })
        TestRunner:assertEqual(went[1].index, 2, "a swipe over the row turns as over the text")
        local held = 0
        p.movable.onMovableHold = function() held = held + 1 return true end
        p.scroll_w.htmlbox_widget.dimen = { x = 101, y = 101, w = 598, h = 100 }
        p:onPopupHold(nil, { pos = at(300, 325) })
        TestRunner:assertEqual(held, 1, "a hold there moves the box, as on any white of it")
        p:onTap(nil, { pos = at(300, 120) })
        TestRunner:assertEqual(did[1], "window", "the text: the full window")
        p:onTap(nil, { pos = at(300, 420) })
        TestRunner:assertEqual(did[2], "closed", "beside the popup")
        -- what stands at the text's foot takes no touch of the row's
        TestRunner:assertTrue(p.keep_place.zone.y + p.keep_place.zone.h <= 200, "the corner sign's")
        TestRunner:assertTrue(p.list_place.y + p.list_place.h <= 200, "the dictionary's name")
        TestRunner:assertTrue(p.turn_place.on.y + p.turn_place.on.h <= 200, "an arrow's")
        -- a panel: its rectangle is the text's and the row's together
        MinimalPopup.showForResponse({ history = history("A definition."), viewer = keepingViewer({}), style = "panel",
            buttons = twoButtons() })
        paintedWithRow(shown)
        TestRunner:assertEqual(shown:region().h, 250 + shown.rule_h, "what hangs from the popup hangs under its row")
    end)
    -- pure: with a row under the frame the sign's touch ends at the frame's foot, else a margin beyond it
    local s = { side = 40, gap = 2, border = 0, margin = 25, least = 107 }
    TestRunner:assertEqual(MinimalPopup.keepPlace(600, 200, s, false).zone.y + 107, 200 - 2 + 25)
    s.over_row = true
    local place = MinimalPopup.keepPlace(600, 200, s, false)
    TestRunner:assertEqual(place.zone.y + place.zone.h, 200)
    TestRunner:assertEqual(place.zone.h, 107, "still a finger tall")
end)

TestRunner:test("the row's list or its switch changed: the same answer again; an open menu of the row goes with its popup (B1009)", function()
    withRow(function(seen)
        local again = 0
        MinimalPopup.showForResponse({ history = history("A definition."), viewer = keepingViewer({}), buttons = twoButtons(),
            again = function() again = again + 1 return true end })
        local p = shown
        paintedWithRow(p)
        TestRunner:assertEqual(p:_rebuildWithThoseBelow(), true, "what the engine asks of a window: built again")
        TestRunner:assertEqual(again, 1, "the caller shows the answer again, by the settings as they are now")
        -- one of our windows under it (the word was looked up in it): built
        -- again only where its own buttons change too, with Button Icons
        local Viewer = package.loaded["koassistant.ui.chatgptviewer"]
        local had_below, below = Viewer._windowsBelow, 0
        local chat = { _recreate_func = function() end, _handleScreenChange = function(_w, at_once)
            TestRunner:assertEqual(at_once, true)
            TestRunner:assertEqual(again, 3, "the popup first: the window goes back under it")
            below = below + 1
        end }
        Viewer._windowsBelow = function(window)
            TestRunner:assertEqual(window, p)
            return { chat, { name = "KOReader's own" } }
        end
        p._row_buttons = { icons = false }
        p:_rebuildWithThoseBelow()
        TestRunner:assertEqual(below, 0, "the popup's own list alone")
        p.viewer.configuration = { features = { window_button_icons = true } }
        p:_rebuildWithThoseBelow()
        TestRunner:assertEqual(below, 1)
        Viewer._windowsBelow = had_below
        p:onCloseWidget()
        TestRunner:assertEqual(#seen.closed, 0, "no menu open")
        p._more_menu = { "More…" }
        p:onCloseWidget()
        TestRunner:assertEqual(seen.closed[1], p)
    end)
end)

-- ── The window behind a popup with no chat of its own ───────────────────────
TestRunner:test("the window behind a popup: the reader's settings on a copy, the caller's fields, let go once", function()
    withNoteWindow(100, function(made)
        local features = { markdown_font_size = 24, compact_view = true, translate_view = true, minimal_buttons = true }
        local plugin, ui = { name = "plugin" }, { name = "ui" }
        local describe = function() return { kind = "xray" } end
        local viewer, release = MinimalPopup.windowBehind({
            text = "Some text.", features = features, document_path = "/books/b.epub", plugin = plugin, ui = ui,
            fields = { describe_window = describe, translate_view = true },
        })
        TestRunner:assertEqual(viewer, made[1])
        TestRunner:assertEqual(viewer.title, "", "never shown: no title")
        TestRunner:assertEqual(viewer.text, "Some text.")
        TestRunner:assertEqual(viewer._plugin, plugin)
        TestRunner:assertEqual(viewer._ui, ui)
        TestRunner:assertEqual(viewer.configuration.document_path, "/books/b.epub")
        TestRunner:assertEqual(viewer.describe_window, describe, "the caller's own fields ride along")
        TestRunner:assertEqual(viewer.translate_view, true)
        local f = viewer.configuration.features
        TestRunner:assertTrue(f ~= features and f.markdown_font_size == 24, "a copy of the settings")
        TestRunner:assertTrue(f.compact_view == nil and f.translate_view == nil and f.minimal_buttons == nil,
            "without the marks a request left on them")
        TestRunner:assertEqual(features.compact_view, true, "the reader's table is not written to")
        release()
        release()
        TestRunner:assertEqual(viewer.freed, 1, "let go once, however often it is asked")
        -- nothing but a text
        local bare = MinimalPopup.windowBehind({ text = "x" })
        TestRunner:assertTrue(type(bare.configuration.features) == "table" and bare.configuration.document_path == nil)
    end)
end)

TestRunner:test("a caller's own paragraphs reach the window's drawing, beside the popup's font size", function()
    withWidgets(function()
        local got
        local viewer = { markdown_font_size = 20,
            configuration = { features = {} },
            answerWidget = function(_self, text, w, h, _dialog, opts)
                got = { text = text, opts = opts }
                return htmlWidget(100)(w, h)
            end }
        MinimalPopup.showForResponse({ text = "**Name**", html = "<p><strong>Name</strong></p>", viewer = viewer })
        TestRunner:assertEqual(got.text, "**Name**", "the text, for the Plain Text view")
        TestRunner:assertEqual(got.opts.html, "<p><strong>Name</strong></p>", "the paragraphs, for the Markdown view")
        TestRunner:assertEqual(got.opts.font_size, nil, "at the chat window's size")
        viewer.configuration.features.minimal_popup_font_size = 26
        MinimalPopup.showForResponse({ text = "**Name**", html = "<p><strong>Name</strong></p>", viewer = viewer })
        TestRunner:assertEqual(got.opts.font_size, 26, "or at the popup's own")
        TestRunner:assertEqual(got.opts.html, "<p><strong>Name</strong></p>")
        -- an answer has none: the window reads its Markdown, as before
        MinimalPopup.showForResponse({ text = "An answer.", viewer = viewer })
        TestRunner:assertEqual(got.opts.html, nil)
        viewer.configuration.features.minimal_popup_font_size = nil
        MinimalPopup.showForResponse({ text = "An answer.", viewer = viewer })
        TestRunner:assertEqual(got.opts, nil)
    end)
end)

-- ── The X-Ray card's popup style (B905) ─────────────────────────────────────
-- The card is shown the way a kept note is: a chat window built for it and
-- never shown draws its lines and takes a word or a passage held in them.
-- (The maintainer, 2026-12-12: "x ray pop up (not footnote), text not
-- selectable etc. basically why dont we re-use code instead of hardcoding
-- different things for different windows".)
local XrayCard = require("koassistant.xray.xray_card")
local function cardHit(source)
    return {
        name = "Tamsin Vael", query = "Tamsin", source = source or "live",
        category_key = "characters", category_label = "Cast",
        item = { name = "Tamsin Vael", role = "Keeper",
            description = "Keeps the sea-lamp of the north pier. Minds the orchard too." },
    }
end

TestRunner:test("the X-Ray card as a popup: a window behind it draws the card and says what it is", function()
    withNoteWindow(100, function(made)
        local features = { markdown_font_size = 24, strip_markdown_in_text_mode = false, translate_view = true,
            minimal_popup_style = "panel", minimal_popup_font_size = 26 }
        local plugin, ui = { name = "plugin" }, { document = { file = "/books/open.epub" } }
        local boxes = { { x = 40, y = 120, w = 90, h = 30 } }
        local hit, full = cardHit(), {}
        XrayCard.show(hit, { style = "popup", ui = ui, plugin = plugin, features = features, sboxes = boxes,
            document_path = "/books/other.epub", card_length = "sentence",
            on_full = function(h) full[#full + 1] = h end })
        TestRunner:assertEqual(#made, 1, "one chat window is built for it")
        local v = made[1]
        TestRunner:assertEqual(v.text, "**Tamsin Vael** · Cast (Keeper)\n\nKeeps the sea-lamp of the north pier.",
            "the card's lines, for the Plain Text view")
        TestRunner:assertEqual(v.drawn, v.text)
        TestRunner:assertEqual(v.drawn_opts.html,
            "<p><strong>Tamsin Vael</strong> · Cast (Keeper)</p><p>Keeps the sea-lamp of the north pier.</p>",
            "and as paragraphs for the Markdown view: an entry's words are never read as Markdown")
        TestRunner:assertEqual(v.drawn_opts.font_size, 26, "at the popup's own font size")
        TestRunner:assertEqual(v._plugin, plugin)
        TestRunner:assertEqual(v._ui, ui)
        TestRunner:assertEqual(v.configuration.document_path, "/books/other.epub", "the card's own book, not the open one")
        local f = v.configuration.features
        TestRunner:assertTrue(f ~= features and f.markdown_font_size == 24, "the reader's settings on a copy")
        TestRunner:assertEqual(f.strip_markdown_in_text_mode, nil, "the card's bold name is the card's own Markdown")
        TestRunner:assertEqual(f.translate_view, nil)
        TestRunner:assertEqual(features.strip_markdown_in_text_mode, false, "the reader's table is not written to")
        TestRunner:assertEqual(v.para_direction_rtl, nil, "a card of left-to-right text")
        -- what the window says it is, to a chat or a run about words held in it
        local window = Viewer.windowDescription(v)
        TestRunner:assertEqual(window.kind, "xray")
        TestRunner:assertEqual(window.entry.name, "Tamsin Vael")
        TestRunner:assertEqual(window.entry.category, "Cast")
        TestRunner:assertTrue(type(window.text) == "string" and window.text:find("Minds the orchard too.", 1, true) ~= nil,
            "the whole entry stands behind the first sentence, for this book's own X-Ray")
        -- the popup itself
        TestRunner:assertTrue(shown ~= nil, "shown")
        TestRunner:assertEqual(shown.style, "box", "the card's own shape, whatever the Minimal Popup's is")
        TestRunner:assertEqual(shown.selection_data.sboxes, boxes, "by the tapped name")
        TestRunner:assertEqual(shown.selection_data.page, nil)
        TestRunner:assertEqual(shown.beside, true, "and beside it, never over it while there is room")
        TestRunner:assertEqual(shown.ui, ui)
        TestRunner:assertTrue(shown.keep == nil and shown.more == nil, "no keep mark, no menu: a tap inside is the entry")
        TestRunner:assertEqual(v.freed, 0, "the window lives while the popup shows its drawing")
        shown.on_expand()
        TestRunner:assertEqual(#full, 1, "a tap inside opens the entry, as before")
        TestRunner:assertEqual(full[1], hit)
        TestRunner:assertEqual(v.freed, 1, "and the window that was never shown is let go")
    end)
    -- no book named by the caller: the open one
    withNoteWindow(100, function(made)
        XrayCard.show(cardHit(), { style = "popup", ui = { document = { file = "/books/open.epub" } }, features = {} })
        TestRunner:assertEqual(made[1].configuration.document_path, "/books/open.epub")
    end)
    -- a name in a PDF: its rectangles are its page's (B1035); a looked-up word's are the screen's
    withNoteWindow(100, function()
        local boxes = { { x = 40, y = 120, w = 90, h = 30 } }
        XrayCard.show(cardHit(), { style = "popup", ui = { document = { file = "/books/open.pdf" } }, features = {},
            sboxes = boxes, page = 7 })
        TestRunner:assertEqual(shown.selection_data.page, 7)
        XrayCard.show(cardHit(), { style = "popup", ui = { document = { file = "/books/open.pdf" } }, features = {},
            word_boxes = boxes })
        TestRunner:assertEqual(shown.word_boxes, boxes)
        TestRunner:assertEqual(shown.selection_data, nil)
    end)
end)

TestRunner:test("a word or a passage held in the card is the window's: looked up, or the selection menu, told it is an X-Ray entry", function()
    local real_build = Viewer.buildTextSelectionPopup
    local given
    Viewer.buildTextSelectionPopup = function(text, opts) given = { text = text, opts = opts } end
    local looked
    local dictionary = { onLookupWord = function(_d, word) looked = word end }
    local ok, err = pcall(withNoteWindow, 100, function(made)
        XrayCard.show(cardHit(), { style = "popup", ui = { dictionary = dictionary }, features = {},
            document_path = "/books/other.epub" })
        TestRunner:assertTrue(type(shown.on_select) == "function", "the popup hands what is held in it to the window")
        local cleared = 0
        local boxes = { { x = 300, y = 400, w = 80, h = 28 } }
        -- one word, a short hold: the reader's dictionary, for the card's own book
        shown.on_select("orchard", nil, function() cleared = cleared + 1 end, boxes)
        TestRunner:assertEqual(looked, "orchard")
        TestRunner:assertEqual(dictionary._koassistant_lookup_book, "/books/other.epub")
        TestRunner:assertEqual(dictionary._koassistant_lookup_window.kind, "xray", "a run that takes the lookup over knows the window")
        TestRunner:assertEqual(given, nil, "no menu for a word")
        -- a passage: the selection menu
        shown.on_select("the north pier", nil, function() cleared = cleared + 1 end, boxes)
        TestRunner:assertEqual(given.text, "the north pier")
        TestRunner:assertEqual(given.opts.window.kind, "xray", "told what the window is, as the footnote panel's card tells it")
        TestRunner:assertEqual(given.opts.window.entry.name, "Tamsin Vael")
        TestRunner:assertEqual(given.opts.document_path, "/books/other.epub")
        TestRunner:assertEqual(given.opts.selection_boxes, boxes, "where the selection stands in the popup")
        TestRunner:assertEqual(given.opts.add_to_reply, nil, "no reply box behind a card")
        TestRunner:assertEqual(given.opts.save_selection, nil, "and nothing to keep as a note")
        given.opts.clear_highlight()
        TestRunner:assertTrue(cleared >= 1, "the mark to clear is the popup's")
    end, {
        -- the chat window's own handling, on the stand-in
        handleTextSelection = Viewer.handleTextSelection,
        showTextSelectionPopup = Viewer.showTextSelectionPopup,
        _selectionWidget = Viewer._selectionWidget,
    })
    Viewer.buildTextSelectionPopup = real_build
    if not ok then error(err, 0) end
end)

TestRunner:test("an upcoming entry's card is staged in the popup too: each tap a new popup, each window let go", function()
    withNoteWindow(100, function(made)
        local hit, full = cardHit("ahead"), 0
        hit.ahead_progress = 0.4
        XrayCard.show(hit, { style = "popup", features = {}, ahead_card = "name", on_full = function() full = full + 1 end })
        local first = shown
        TestRunner:assertEqual(made[1].text, "\u{26A0} **Tamsin** · Cast\n\n"
            .. "\u{26A0} From the next checkpoint (to 40%), may contain spoilers\n\nTap to show a one-line description",
            "the tapped name, the warning and what a tap does")
        local html = made[1].drawn_opts.html
        TestRunner:assertTrue(html:find("<p>\u{26A0} <strong>Tamsin</strong> · Cast</p>", 1, true) ~= nil)
        TestRunner:assertTrue(html:find('color:#555555">\u{26A0} From the next checkpoint (to 40%), may contain spoilers</span></p>', 1, true) ~= nil,
            "the warning in the small grey line, as the footnote panel has it")
        TestRunner:assertTrue(html:find('color:#555555">Tap to show a one-line description</span></p>', 1, true) ~= nil)
        first.on_expand()
        TestRunner:assertEqual(#made, 2, "the next stage is a new card")
        TestRunner:assertTrue(shown ~= first)
        TestRunner:assertEqual(made[1].freed, 1, "the first one's window is let go")
        TestRunner:assertTrue(made[2].text:find("Keeps the sea-lamp of the north pier.", 1, true) ~= nil, "with the one line")
        TestRunner:assertEqual(full, 0)
        shown.on_expand()
        TestRunner:assertEqual(full, 1, "then the full entry, which the router keeps behind its confirm")
        TestRunner:assertEqual(made[2].freed, 1)
    end)
end)

TestRunner:test("the card's window is let go once however the popup goes; a right-to-left card is laid out so in Plain Text", function()
    withNoteWindow(100, function(made)
        XrayCard.show(cardHit(), { style = "popup", features = {} })
        shown.on_close()
        shown.on_gone(shown)
        TestRunner:assertEqual(made[1].freed, 1, "closed by a tap outside, then the popup's own last word")
        XrayCard.show(cardHit(), { style = "popup", features = {} })
        shown.on_gone(shown)
        TestRunner:assertEqual(made[2].freed, 1, "closed by other code")
        -- an entry in Arabic letters
        local hit = cardHit()
        hit.name, hit.category_label = "قنديل البحر", "مصطلحات"
        hit.item = { name = hit.name, description = "مصباح يضيء الرصيف الشمالي." }
        XrayCard.show(hit, { style = "popup", features = {} })
        TestRunner:assertEqual(made[3].para_direction_rtl, true)
        TestRunner:assertEqual(made[3].auto_para_direction, false)
    end)
end)

Event.new = real_event_new
for i = #added, 1, -1 do added[i][1][added[i][2]] = nil end
for _i, name in ipairs(stubbed) do package.loaded[name] = nil end

return TestRunner:summary()
