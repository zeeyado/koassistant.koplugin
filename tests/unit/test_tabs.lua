-- The tabs at the top of a window (koassistant/ui/tabs.lua): what a row of them is
-- for KOReader's button window, which of its lines the shown tab's frame takes the
-- place of, and that a window without tabs, or one built another way, is left alone.
-- How it looks is a headless scenario's (tests/scenarios/s74_tabs.lua).
--
-- Run: lua tests/unit/test_tabs.lua  (or lua tests/run_tests.lua --unit)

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

local loaded_before = {}
for name in pairs(package.loaded) do loaded_before[name] = true end
local kept = {}
local function standIn(name, module)
    kept[name] = package.loaded[name] or false
    package.loaded[name] = module
end
standIn("ui/size", { line = { thick = 2, medium = 1 }, padding = { button = 3 }, span = { vertical_default = 4 } })
standIn("ffi/blitbuffer", { COLOR_BLACK = "black", COLOR_WHITE = "white" })
standIn("ui/widget/widget", { extend = function(_cls, o)
    o.new = function(cls, t) return setmetatable(t, { __index = cls }) end
    return o
end })

local Tabs = require("koassistant.ui.tabs")

print("\n--- tabs ---")

TestRunner:test("a row of tabs: the shown one is bold and a tap on it does nothing, the other shows its own", function()
    local went = 0
    local row = Tabs.row{
        { text = "For this book", active = true, callback = function() went = went + 100 end },
        { text = "Global", active = false, callback = function() went = went + 1 end },
    }
    TestRunner:assertEqual(row.tabs, true)
    TestRunner:assertEqual(#row, 2)
    TestRunner:assertEqual(row[1].text .. " " .. row[1].tab .. " " .. tostring(row[1].font_bold), "For this book shown true",
        "the words alone: no dot before them, which would make them one more choice")
    TestRunner:assertEqual(row[2].text .. " " .. row[2].tab .. " " .. tostring(row[2].font_bold), "Global other false")
    TestRunner:assertTrue(row[1].no_vertical_sep and row[2].no_vertical_sep)
    row[1].callback()
    TestRunner:assertEqual(went, 0)
    row[2].callback()
    TestRunner:assertEqual(went, 1)
end)

-- KOReader's button window as it lays its rows out: each row, a space, a line, a space;
-- an empty row is a line of its own and stands in no layout
local function window(buttons)
    local dialog = { buttons = buttons }
    function dialog.init(this)
        this.laid_out = (this.laid_out or 0) + 1
        local container, layout, y = {}, {}, 0
        for _idx, row in ipairs(this.buttons) do
            if #row > 0 then
                local widgets = {}
                for i, b in ipairs(row) do
                    widgets[i] = { text = b.text, callback = b.callback, dimen = { x = (i - 1) * 100, y = y, w = 99, h = 20 } }
                end
                layout[#layout + 1] = widgets
                container[#container + 1] = widgets
                container[#container + 1] = "space"
            end
            y = y + 24
            container[#container + 1] = { line = true, dimen = { w = 200, h = 1 } }
            container[#container + 1] = "space"
        end
        this.buttontable = { container = container, buttons_layout = layout }
    end
    dialog:init()
    return dialog
end
local function plain(...)
    local row = {}
    for i, text in ipairs({ ... }) do row[i] = { text = text, callback = function() end } end
    return row
end
local function tabs(shown)
    return Tabs.row{
        { text = "For this book", active = shown == 1, callback = function() end },
        { text = "Global", active = shown == 2, callback = function() end },
    }
end
-- Which lines of the window are its own, "T" where the tabs' frame stands (or the black
-- line that ends what they hold)
local function lines(dialog)
    local out = {}
    for _idx, part in ipairs(dialog.buttontable.container) do
        if type(part) == "table" and part.line then out[#out + 1] = "-" end
        if type(part) == "table" and part.paintTo then out[#out + 1] = "T" end
    end
    return table.concat(out, " ")
end

TestRunner:test("dressed: the line under the tabs becomes their frame, wherever the row stands, and again after a new layout", function()
    local w = window{ tabs(1), plain("On", "Off"), plain("Close") }
    Tabs.dress(w)
    TestRunner:assertEqual(lines(w), "T - -")
    TestRunner:assertEqual(w.buttontable.buttons_layout[1][1].callback, nil, "KOReader would paint a tapped one over its frame")
    TestRunner:assertTrue(w.buttontable.buttons_layout[1][2].callback ~= nil)
    w:init()
    TestRunner:assertEqual(w.laid_out, 2)
    TestRunner:assertEqual(lines(w), "T - -", "a text put in lays the window out anew")
    -- under other rows, a double line of KOReader's among them
    w = window{ plain("Model"), {}, tabs(2), plain("On", "Off") }
    Tabs.dress(w)
    TestRunner:assertEqual(lines(w), "- - T -")
    TestRunner:assertEqual(w.buttontable.buttons_layout[2][2].callback, nil)
end)

TestRunner:test("the frame: open at its foot, on a line that runs on under the other tab, out to the window's border", function()
    local function painted(shown)
        local w = window{ tabs(shown), plain("On", "Off") }
        Tabs.dress(w)
        local out = {}
        local bb = { paintRect = function(_bb, x, y, wide, high, color)
            out[#out + 1] = x .. "," .. y .. " " .. wide .. "x" .. high .. (color == "black" and "" or " " .. tostring(color))
        end }
        for _idx, part in ipairs(w.buttontable.container) do
            if type(part) == "table" and part.paintTo then part:paintTo(bb, 0, 24) end
        end
        return table.concat(out, " | ")
    end
    -- (from 4 above the row to the foot of the line under it, at 25; the border is 3 beyond the rows)
    TestRunner:assertEqual(painted(1), "99,23 104x2 | 99,-4 2x29 | -3,-4 102x2",
        "the first one: a line from its right side to the border, that side, its head from the border")
    TestRunner:assertEqual(painted(2), "-3,23 102x2 | 99,-4 2x29 | 99,-4 104x2",
        "the last one: the same the other way round")
end)

TestRunner:test("what the tabs hold ends with a black line under its last row, from border to border, also after a new layout", function()
    local last = plain("Search Depth")
    last.tabs_end = true
    local w = window{ tabs(1), plain("On", "Off"), last, {}, plain("Move", "Remove"), plain("Close") }
    Tabs.dress(w)
    TestRunner:assertEqual(lines(w), "T - T - - -", "under the tabs and under their last row; the double line and the rest stay KOReader's")
    w:init()
    TestRunner:assertEqual(lines(w), "T - T - - -")
    local out = {}
    local bb = { paintRect = function(_bb, x, y, wide, high, color)
        out[#out + 1] = x .. "," .. y .. " " .. wide .. "x" .. high .. " " .. tostring(color)
    end }
    local n = 0
    for _idx, part in ipairs(w.buttontable.container) do
        if type(part) == "table" and part.paintTo then
            n = n + 1
            if n == 2 then part:paintTo(bb, 0, 72) end
        end
    end
    TestRunner:assertEqual(table.concat(out, " | "), "-3,71 206x2 black", "as thick as the tab's frame, and it ends where KOReader's line does")
    -- a row that is the only one the tabs hold, and rows above the tabs
    last = plain("On", "Off")
    last.tabs_end = true
    w = window{ plain("Model"), {}, tabs(2), last, plain("Close") }
    Tabs.dress(w)
    TestRunner:assertEqual(lines(w), "- - T T -")
end)

TestRunner:test("a window without tabs, or one that KOReader builds another way, stays as it is", function()
    local w = window{ plain("On", "Off"), plain("Close") }
    Tabs.dress(w)
    TestRunner:assertEqual(lines(w), "- -")
    local bare = { buttons = { tabs(1) }, init = function() end }
    Tabs.dress(bare)
    bare:init()
    bare.buttontable = { container = {}, buttons_layout = {} }
    bare:init()
    w = window{ tabs(1), plain("Close") }
    w.buttontable.container = { w.buttontable.container[1] }
    Tabs.dress(w)
    TestRunner:assertEqual(#w.buttontable.container, 1, "no line where one was looked for")
end)

-- What this file replaced goes back, and what it loaded over that is unloaded
for name in pairs(package.loaded) do
    if not loaded_before[name] and type(name) == "string" and name:find("^koassistant%.") then package.loaded[name] = nil end
end
for name, module in pairs(kept) do package.loaded[name] = module or nil end

local success = TestRunner:summary()
return success
