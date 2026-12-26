-- List rows with a second line (koassistant/ui/list_rows.lua): what is drawn
-- inside a row of KOReader's own list, and what is left alone.
--   * a row with a spec gets its text in bold, the word beside it, the word at
--     its end and its line of detail; a row without one stays KOReader's row
--   * the words are asked for when the row is drawn, never before
--   * what does not fit is left out or cut: a row too low for two lines keeps
--     the first, a long text leaves no word beside it, the word at the end
--     never takes more than its share
--   * a row that cannot be drawn stays KOReader's row, and the others are drawn
--   * a heading over a group of such rows: its text alone in regular weight,
--     low on the line that opens the group
--   * a page of such rows holds as many as fit, never more than a page of names
--   * the looks: compact as close as two lines allow, roomy with the text two
--     points larger and white around the lines, two lines with the detail in
--     a box of two lines; the detail is asked for with the lines it shows
--   * KOReader's own word at a row's right end, which it lays out whole: cut
--     to what the row's text leaves it, for both ways to hold the screen
--
-- These run the engine against stand-ins for KOReader's widgets that keep
-- what they were built with; the real drawing is the headless scenario's.
--
-- Run: lua tests/unit/test_list_rows.lua  (or lua tests/run_tests.lua --unit)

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

-- ------------------------------------------------------------------ stubs
-- One Lua process runs every test file: everything replaced here is put back
-- at the end, and the engine is loaded again by whoever needs it next.
local saved = {}
local function stub(name, value)
    saved[#saved + 1] = { name = name, value = package.loaded[name] }
    package.loaded[name] = value
end
-- A widget that keeps the table it was built with (its children are the
-- table's array part, as in KOReader)
local function widget(kind)
    local C = {}
    function C:new(o)
        o = o or {}
        o._kind = kind
        return setmetatable(o, { __index = self })
    end
    function C:free() self._freed = true end
    return C
end
for _idx, name in ipairs({ "ui/widget/horizontalgroup", "ui/widget/overlapgroup", "ui/widget/verticalgroup",
        "ui/widget/verticalspan", "ui/widget/container/leftcontainer", "ui/widget/container/rightcontainer" }) do
    stub(name, widget(name:match("([^/]+)$")))
end
stub("ui/geometry", {
    new = function(_self, o)
        o.copy = function(g) return { w = g.w, h = g.h, copy = g.copy } end
        return o
    end,
})
stub("ui/font", { getFace = function(_self, name, size) return { name = name, size = size } end })
stub("ui/size", { span = { vertical_default = 2, horizontal_default = 10 }, line = { medium = 1 },
    padding = { fullscreen = 15 } })
local screen = { w = 1072, h = 1448 }
stub("device", { screen = { getWidth = function() return screen.w end, getHeight = function() return screen.h end } })
-- Text: half its size a letter wide, its size plus eight high, cut at max_width
local TextWidget = widget("text")
local function letters(s)
    local _rest, n = s:gsub("[^\128-\191]", "")
    return n
end
function TextWidget:getWidth()
    local w = letters(self.text) * self.face.size / 2
    if self.max_width and w > self.max_width then w = self.max_width end
    return w
end
function TextWidget:getSize() return { w = self:getWidth(), h = self.face.size + 8 } end
function TextWidget:getBaseline() return self.face.size end
function TextWidget:setMaxWidth(w) self.max_width = w end
stub("ui/widget/textwidget", TextWidget)
-- A box of several lines: a text too, as high as it was built
local TextBox = widget("text")
function TextBox:getSize() return { w = self.width, h = self.height } end
stub("ui/widget/textboxwidget", TextBox)

local had_engine = package.loaded["koassistant.ui.list_rows"]
package.loaded["koassistant.ui.list_rows"] = nil
local ListRows = require("koassistant.ui.list_rows")
local logger = require("koassistant.core.logger")

-- KOReader's list as far as the engine reads it: updateItems builds one row
-- per item, each with the frame its content is drawn in
local function fakeMenu(items, opts)
    opts = opts or {}
    local menu = { item_table = items, font_size = 18, linesize = 1, available_height = 600, builds = 0,
        list_rows_look = opts.look }
    function menu:updateItems()
        self.builds = self.builds + 1
        self.item_group = {}
        for i, item in ipairs(self.item_table) do
            local stock = { _stock = true, free = function(w) w._freed = true end }
            self.item_group[i] = {
                entry = item, text = item.text, font_size = self.font_size, dim = item.dim,
                content_width = opts.width or 600, dimen = { w = 620, h = opts.height or 60 },
                _underline_container = { stock },
                _stock = stock,
            }
        end
    end
    return menu
end
-- Every text drawn in a row, in the order of the row's parts
local function drawn(w, out)
    out = out or {}
    if type(w) ~= "table" then return out end
    if w._kind == "text" then
        out[#out + 1] = w
        return out
    end
    for _i, child in ipairs(w) do drawn(child, out) end
    return out
end
local function words(row)
    local out = {}
    for i, t in ipairs(drawn(row._underline_container[1])) do out[i] = t.text end
    return table.concat(out, "|")
end
local function show(items, opts)
    local menu = fakeMenu(items, opts)
    ListRows.install(menu)
    menu:updateItems()
    return menu
end

-- ------------------------------------------------------------------ tests
print("")
print("  [a row with a second line]")

TestRunner:test("the text in bold, the word beside it, the word at its end, the line below", function()
    local menu = show({
        { text = "Tamsin Vael", list_row = { beside = "Orchard warden", right = "Book 2",
            detail = "… has come inland to mind the orchard." } },
    })
    local row = menu.item_group[1]
    TestRunner:assertEqual(words(row), "Tamsin Vael|  ·  |Orchard warden|Book 2|… has come inland to mind the orchard.")
    local t = drawn(row._underline_container[1])
    TestRunner:assertEqual(t[1].bold, true, "the row's text is bold")
    TestRunner:assertEqual(t[1].face.size, 18, "at the list's own size")
    TestRunner:assertEqual(t[3].bold, nil, "the word beside it is not")
    TestRunner:assertEqual(t[3].face.size, 18)
    TestRunner:assertEqual(t[4].face.size, 14, "the word at the end is small")
    TestRunner:assertTrue(t[4].fgcolor ~= nil, "and grey")
    TestRunner:assertEqual(t[5].face.size, 15, "the line below is smaller than the text")
    TestRunner:assertEqual(t[5].fgcolor, nil, "and black")
    TestRunner:assertEqual(t[5].max_width, 600, "cut at the row's end")
    TestRunner:assertEqual(row._underline_container[1].dimen.w, 600, "the row's own width")
    TestRunner:assertEqual(row._underline_container[1].dimen.h, 60, "and height")
    TestRunner:assertTrue(row._stock._freed, "what KOReader drew there is let go")
end)

TestRunner:test("a row marked dim keeps its grey", function()
    local menu = show({
        { text = "Zora", dim = true, list_row = { detail = "A line." } },
        { text = "Abel", list_row = { detail = "A line." } },
    })
    TestRunner:assertTrue(drawn(menu.item_group[1]._underline_container[1])[1].fgcolor ~= nil)
    TestRunner:assertEqual(drawn(menu.item_group[2]._underline_container[1])[1].fgcolor, nil)
end)

TestRunner:test("each piece of the caller's text takes its direction from its own letters", function()
    local menu = show({ { text = "Name", list_row = { beside = "Role", right = "Book 2", detail = "Line." } } })
    local t = drawn(menu.item_group[1]._underline_container[1])
    TestRunner:assertEqual(t[1].auto_para_direction, true, "the text")
    TestRunner:assertEqual(t[2].auto_para_direction, nil, "the separator is the interface's")
    TestRunner:assertEqual(t[3].auto_para_direction, true, "the word beside it")
    TestRunner:assertEqual(t[5].auto_para_direction, true, "the line below")
end)

TestRunner:test("a row without a spec is KOReader's row, untouched", function()
    local menu = show({
        { text = "From earlier books (3)", bold = true },
        { text = "Zora", list_row = { detail = "This book's lead." } },
    })
    local plain = menu.item_group[1]
    TestRunner:assertTrue(plain._underline_container[1] == plain._stock, "the same content")
    TestRunner:assertEqual(plain._stock._freed, nil)
    TestRunner:assertEqual(words(menu.item_group[2]), "Zora|This book's lead.")
end)

TestRunner:test("the words are asked for when the row is drawn, once a drawing", function()
    local asked = { right = 0, detail = 0 }
    local items = {}
    for i = 1, 3 do
        items[i] = { text = "Row " .. i, list_row = {
            right = function() asked.right = asked.right + 1 return "Book 1" end,
            detail = function() asked.detail = asked.detail + 1 return "A line." end,
        } }
    end
    local menu = fakeMenu(items)
    ListRows.install(menu)
    TestRunner:assertEqual(asked.detail, 0, "nothing while the list is only set up")
    menu:updateItems()
    TestRunner:assertEqual(asked.detail, 3, "one line a row")
    TestRunner:assertEqual(asked.right, 3)
    menu:updateItems()
    TestRunner:assertEqual(asked.detail, 6, "and again when the page is drawn again")
end)

TestRunner:test("installing twice draws once", function()
    local menu = fakeMenu({ { text = "Zora", list_row = { detail = "A line." } } })
    ListRows.install(menu)
    local wrapped = menu.updateItems
    ListRows.install(menu)
    TestRunner:assertTrue(menu.updateItems == wrapped, "the same function")
    menu:updateItems()
    TestRunner:assertEqual(menu.builds, 1, "KOReader builds the page once")
    TestRunner:assertEqual(words(menu.item_group[1]), "Zora|A line.")
end)

print("")
print("  [what does not fit, and what is not there]")

TestRunner:test("no text for a part: the part is left out", function()
    local menu = show({
        { text = "No Text", list_row = { beside = "Silent" } },
        { text = "Blank", list_row = { beside = "", right = "   ", detail = " \n " } },
        { text = "Odd", list_row = { beside = 7, right = function() return nil end, detail = function() return {} end } },
    })
    TestRunner:assertEqual(words(menu.item_group[1]), "No Text|  ·  |Silent")
    TestRunner:assertEqual(words(menu.item_group[2]), "Blank", "blank text is no text")
    TestRunner:assertEqual(words(menu.item_group[3]), "Odd", "and so is anything that is not text")
end)

TestRunner:test("a line break in any part is a space", function()
    local menu = show({ { text = "Line\nBreak", list_row = { beside = "Two\n lines", detail = "One.\n\nTwo." } } })
    TestRunner:assertEqual(words(menu.item_group[1]), "Line Break|  ·  |Two lines|One. Two.")
end)

TestRunner:test("a row too low for two lines keeps the first", function()
    -- the text is 26 high, the line below 23
    local menu = show({ { text = "Zora", list_row = { beside = "Lead", detail = "This book's lead." } } }, { height = 48 })
    TestRunner:assertEqual(words(menu.item_group[1]), "Zora|  ·  |Lead")
    menu = show({ { text = "Zora", list_row = { beside = "Lead", detail = "This book's lead." } } }, { height = 49 })
    TestRunner:assertEqual(words(menu.item_group[1]), "Zora|  ·  |Lead|This book's lead.")
end)

TestRunner:test("a long text is cut at the row's end and leaves no word beside it", function()
    local long = string.rep("Featherstonehaugh ", 6)   -- 108 letters, 9 units each: wider than the row
    local menu = show({ { text = long, list_row = { beside = "Keeper", detail = "He never leaves." } } })
    local t = drawn(menu.item_group[1]._underline_container[1])
    TestRunner:assertEqual(#t, 2, "the text and the line below")
    TestRunner:assertEqual(t[1].max_width, 600, "the whole row is the text's")
    TestRunner:assertEqual(t[2].text, "He never leaves.")
end)

TestRunner:test("the word beside the text takes what the text left, cut there", function()
    -- text: 30 letters = 270 wide; room 600; the separator is 5 letters = 45
    local menu = show({ { text = string.rep("a", 30), list_row = { beside = string.rep("b", 60) } } })
    local t = drawn(menu.item_group[1]._underline_container[1])
    TestRunner:assertEqual(#t, 3)
    TestRunner:assertEqual(t[3].max_width, 600 - 270 - 45)
    -- less than two line heights left (52): no word, and no separator alone
    menu = show({ { text = string.rep("a", 61), list_row = { beside = "Lead" } } })
    TestRunner:assertEqual(#drawn(menu.item_group[1]._underline_container[1]), 1)
end)

TestRunner:test("the word at the end never takes more than its share, and the text gets the rest", function()
    local menu = show({ { text = "A short event", list_row = { right = string.rep("Chapter ", 20) } } })
    local t = drawn(menu.item_group[1]._underline_container[1])
    TestRunner:assertEqual(t[2].max_width, 270, "45 parts in 100 of the row")
    TestRunner:assertEqual(t[1].max_width, 600 - 270 - 10, "the text: the row less the word and a gap")
    -- a short word leaves the text nearly the whole row
    menu = show({ { text = "A short event", list_row = { right = "Book 2" } } })
    t = drawn(menu.item_group[1]._underline_container[1])
    TestRunner:assertEqual(t[1].max_width, 600 - 6 * 7 - 10)
end)

print("")
print("  [a row that cannot be drawn]")

TestRunner:test("it stays KOReader's row, the others are drawn, and one warning is logged", function()
    local saved_warn, warnings = logger.warn, 0
    logger.warn = function() warnings = warnings + 1 end
    local ok, err = pcall(function()
        local menu = show({
            { text = "Broken", list_row = { detail = function() error("boom") end } },
            { text = "Zora", list_row = { detail = "A line." } },
            { text = "Broken too", list_row = { right = function() error("again") end } },
        })
        local broken = menu.item_group[1]
        TestRunner:assertTrue(broken._underline_container[1] == broken._stock, "KOReader's content is still there")
        TestRunner:assertEqual(broken._stock._freed, nil, "and whole")
        TestRunner:assertEqual(words(menu.item_group[2]), "Zora|A line.")
        TestRunner:assertEqual(warnings, 1, "said once, not for every row")
    end)
    logger.warn = saved_warn
    if not ok then error(err, 0) end
end)

TestRunner:test("a list that builds its rows another way is left as it is", function()
    local menu = fakeMenu({ { text = "Zora", list_row = { detail = "A line." } } })
    local build = menu.updateItems
    function menu:updateItems()
        build(self)
        self.item_group[1]._underline_container = nil
    end
    ListRows.install(menu)
    menu:updateItems()
    TestRunner:assertEqual(menu.item_group[1]._underline_container, nil, "nothing is put where no frame is")
    -- and a list with no rows at all
    local empty = { updateItems = function() end }
    ListRows.install(empty)
    empty:updateItems()
end)

print("")
print("  [a heading over a group of rows]")

TestRunner:test("its text alone, in regular weight, low on the line that opens the group", function()
    local menu = show({
        { text = "From earlier books (3)", bold = true, list_row = { heading = true } },
        { text = "Zora", list_row = { detail = "This book's lead." } },
    })
    local row = menu.item_group[1]
    local t = drawn(row._underline_container[1])
    TestRunner:assertEqual(#t, 1, "nothing but its text")
    TestRunner:assertEqual(t[1].text, "From earlier books (3)")
    TestRunner:assertEqual(t[1].bold, nil, "not bold: the texts of the rows under it are")
    TestRunner:assertEqual(t[1].face.size, 18, "at the list's own size")
    TestRunner:assertEqual(t[1].fgcolor, nil, "black")
    TestRunner:assertEqual(t[1].max_width, 600, "cut at the row's end")
    TestRunner:assertEqual(t[1].auto_para_direction, nil, "the interface's own words, in its direction")
    -- the row is 60 high and the text 26: the gap and the row's line (3) under
    -- it, the rest of the row's white above
    local group = row._underline_container[1][1]
    TestRunner:assertEqual(group[1].width, 31, "the white of the row is above the text")
    TestRunner:assertTrue(group[2] == t[1])
    TestRunner:assertEqual(group[3].width, 3, "the text stands just over the row's line")
    TestRunner:assertEqual(row._underline_container[1].dimen.w, 600, "the row's own width")
    TestRunner:assertEqual(row._underline_container[1].dimen.h, 60, "and height")
    TestRunner:assertTrue(row._stock._freed, "what KOReader drew there is let go")
    TestRunner:assertEqual(words(menu.item_group[2]), "Zora|This book's lead.", "the rows under it are drawn as ever")
end)

TestRunner:test("a heading is its text and nothing else; a dim one keeps its grey", function()
    local asked = 0
    local menu = show({
        { text = "Chapter 2", dim = true, list_row = { heading = true, beside = "Part One", right = "12",
            detail = function() asked = asked + 1 return "A line." end } },
    })
    local t = drawn(menu.item_group[1]._underline_container[1])
    TestRunner:assertEqual(#t, 1)
    TestRunner:assertEqual(t[1].text, "Chapter 2")
    TestRunner:assertTrue(t[1].fgcolor ~= nil)
    TestRunner:assertEqual(asked, 0, "no other part is asked for")
end)

TestRunner:test("a heading in a row lower than its text still shows", function()
    local menu = show({ { text = "Chapter 2", list_row = { heading = true } } }, { height = 20 })
    local group = menu.item_group[1]._underline_container[1][1]
    TestRunner:assertEqual(group[1].width, 0)
    TestRunner:assertEqual(group[2].text, "Chapter 2")
    TestRunner:assertEqual(group[3].width, 0)
end)

print("")
print("  [how many rows a page holds]")

TestRunner:test("as many as two lines allow, never more than a page of names", function()
    -- a row: 26 (text) + 23 (line) + 2 * 2 + 1 = 54
    TestRunner:assertEqual(ListRows.rowHeight(18, 1), 54)
    local menu = { available_height = 600, font_size = 18, linesize = 1 }
    TestRunner:assertEqual(ListRows.perPage(menu, 14), 11)
    TestRunner:assertEqual(ListRows.perPage(menu), 11)
    TestRunner:assertEqual(ListRows.perPage(menu, 10), 10, "a reader who set fewer, taller rows keeps them")
    TestRunner:assertEqual(ListRows.perPage({ available_height = 20, font_size = 18, linesize = 1 }, 14), 1,
        "never none")
end)

TestRunner:test("a list that was not laid out yet gives no count", function()
    TestRunner:assertEqual(ListRows.perPage(nil, 14), nil)
    TestRunner:assertEqual(ListRows.perPage({ font_size = 18 }, 14), nil)
    TestRunner:assertEqual(ListRows.perPage({ available_height = 0 }, 14), nil)
end)

TestRunner:test("a KOReader that keeps the list's height to itself: its rows times their height", function()
    local old = { perpage = 14, item_dimen = { h = 43 }, font_size = 18, linesize = 1 }   -- 602
    TestRunner:assertEqual(ListRows.perPage(old, 14), 11)
end)

TestRunner:test("a list shown on its own: its described rows are drawn and its pages sized for them", function()
    local menu = fakeMenu({ { text = "Zora", list_row = { detail = "Leads the crossing." } }, { text = "A heading" } })
    menu.perpage = 14
    menu:updateItems()
    TestRunner:assertEqual(menu.builds, 1)
    ListRows.fit(menu)
    TestRunner:assertEqual(menu.items_per_page, 11, "as many rows as two lines allow")
    TestRunner:assertEqual(menu.builds, 2, "built once more, for the new rows")
    TestRunner:assertEqual(words(menu.item_group[1]), "Zora|Leads the crossing.")
    TestRunner:assertEqual(menu.item_group[2]._underline_container[1]._stock, true, "a row without a spec is untouched")
    -- a turned screen asks again, against the list's own fourteen (full_page.lua)
    TestRunner:assertEqual(menu:rows_for_height(), 11)
    menu.available_height = menu.available_height * 10
    TestRunner:assertEqual(menu:rows_for_height(), 14, "never more than a list of names shows")
    -- a reader's fewer, taller rows are kept
    local tall = fakeMenu({ { text = "Zora", list_row = { detail = "Leads." } } })
    tall.perpage = 8
    ListRows.fit(tall)
    TestRunner:assertEqual(tall.items_per_page, 8)
end)

TestRunner:test("a list with no described row is left as it was built", function()
    local menu = fakeMenu({ { text = "Zora" }, { text = "Abel" } })
    menu.perpage = 14
    menu:updateItems()
    ListRows.fit(menu)
    TestRunner:assertEqual(menu.builds, 1, "not built again")
    TestRunner:assertEqual(menu.items_per_page, nil)
    TestRunner:assertEqual(rawget(menu, "_list_rows"), nil, "and nothing is installed on it")
    ListRows.fit(nil)
end)

TestRunner:test("the sizes follow the list's own, with a floor", function()
    local s = ListRows.sizes(18)
    TestRunner:assertEqual(s.title, 18)
    TestRunner:assertEqual(s.detail, 15)
    TestRunner:assertEqual(s.right, 14)
    s = ListRows.sizes(11)
    TestRunner:assertEqual(s.detail, 10)
    TestRunner:assertEqual(s.right, 10)
    TestRunner:assertEqual(ListRows.sizes().title, 18, "a list that names no size is KOReader's default")
end)

print("")
print("  [the looks]")

TestRunner:test("roomy: the text two points larger, everything else at the list's sizes", function()
    local menu = show({
        { text = "Zora", list_row = { beside = "Lead", right = "Book 2", detail = "Leads the crossing." } },
        { text = "From earlier books", list_row = { heading = true } },
    }, { look = "roomy", height = 80 })
    local t = drawn(menu.item_group[1]._underline_container[1])
    TestRunner:assertEqual(words(menu.item_group[1]), "Zora|  ·  |Lead|Book 2|Leads the crossing.")
    TestRunner:assertEqual(t[1].face.size, 20, "the text, two points larger")
    TestRunner:assertEqual(t[1].bold, true)
    TestRunner:assertEqual(t[2].face.size, 18, "the separator at the list's size")
    TestRunner:assertEqual(t[3].face.size, 18, "and the word beside the text")
    TestRunner:assertEqual(t[4].face.size, 14, "the word at the end as ever")
    TestRunner:assertEqual(t[5].face.size, 15, "the line below as ever")
    TestRunner:assertEqual(t[5].height, nil, "one line: no box")
    local heading = drawn(menu.item_group[2]._underline_container[1])
    TestRunner:assertEqual(heading[1].face.size, 18, "a heading keeps the list's size")
end)

TestRunner:test("two lines: the detail in a box of two lines, asked for with the lines it shows", function()
    local asked = {}
    local function detail(lines)
        asked[#asked + 1] = lines
        return "Leads the crossing.\nShe counts the boats twice."
    end
    -- the text is 28 high (20 + 8), a line of the box 17 (1.15 times 15)
    local menu = show({ { text = "Zora", list_row = { detail = detail } } }, { look = "two_lines", height = 90 })
    local t = drawn(menu.item_group[1]._underline_container[1])
    TestRunner:assertEqual(asked[1], 2, "the caller is told the row shows two lines")
    TestRunner:assertEqual(#t, 2)
    TestRunner:assertEqual(t[2].text, "Leads the crossing. She counts the boats twice.")
    TestRunner:assertEqual(t[2].height, 34, "a box of two lines")
    TestRunner:assertEqual(t[2].width, 600, "as wide as the row")
    TestRunner:assertEqual(t[2].height_adjust, true, "no higher than its text")
    TestRunner:assertEqual(t[2].height_overflow_show_ellipsis, true, "the cut is marked")
    TestRunner:assertEqual(t[2].auto_para_direction, true)
    TestRunner:assertEqual(t[2].face.size, 15)
    -- a row with room for one line of detail only: one line, and the caller is told
    asked = {}
    menu = show({ { text = "Zora", list_row = { detail = detail } } }, { look = "two_lines", height = 60 })
    t = drawn(menu.item_group[1]._underline_container[1])
    TestRunner:assertEqual(asked[1], 1)
    TestRunner:assertEqual(t[2].height, nil, "one line: no box")
    -- compact and roomy rows always ask for one
    asked = {}
    show({ { text = "Zora", list_row = { detail = detail } } }, { look = "roomy", height = 200 })
    show({ { text = "Zora", list_row = { detail = detail } } }, { height = 200 })
    TestRunner:assertEqual(asked[1], 1)
    TestRunner:assertEqual(asked[2], 1)
end)

TestRunner:test("a page holds fewer rows in a roomier look; a look nobody knows is compact", function()
    -- roomy: 28 (text) + 23 (line) + 11 (half a line of white) + 2 * 2 + 1
    TestRunner:assertEqual(ListRows.rowHeight(18, 1, "roomy"), 67)
    -- two lines: 28 + 2 * 17 + 5 (a quarter line of white) + 2 * 2 + 1
    TestRunner:assertEqual(ListRows.rowHeight(18, 1, "two_lines"), 72)
    TestRunner:assertEqual(ListRows.rowHeight(18, 1, "compact"), 54)
    TestRunner:assertEqual(ListRows.rowHeight(18, 1, "airy"), 54)
    local menu = { available_height = 600, font_size = 18, linesize = 1 }
    TestRunner:assertEqual(ListRows.perPage(menu, 14), 11)
    menu.list_rows_look = "roomy"
    TestRunner:assertEqual(ListRows.perPage(menu, 14), 8)
    menu.list_rows_look = "two_lines"
    TestRunner:assertEqual(ListRows.perPage(menu, 14), 8)
    TestRunner:assertEqual(ListRows.perPage(menu, 6), 6, "a reader's fewer rows are kept in every look")
    TestRunner:assertEqual(ListRows.sizes(18, "roomy").title, 20)
    TestRunner:assertEqual(ListRows.sizes(18, "roomy").beside, 18)
    TestRunner:assertEqual(ListRows.sizes(18, "two_lines").title, 20)
    TestRunner:assertEqual(ListRows.sizes(18, "compact").title, 18)
end)

TestRunner:test("a list shown on its own takes the look it is handed", function()
    local menu = fakeMenu({ { text = "Zora", list_row = { detail = "Leads the crossing." } } })
    menu.perpage = 14
    ListRows.fit(menu, "roomy")
    TestRunner:assertEqual(menu.list_rows_look, "roomy")
    TestRunner:assertEqual(menu.items_per_page, 8)
    local t = drawn(menu.item_group[1]._underline_container[1])
    TestRunner:assertEqual(t[1].face.size, 20)
    -- handed none: compact
    menu = fakeMenu({ { text = "Zora", list_row = { detail = "Leads the crossing." } } })
    menu.perpage = 14
    ListRows.fit(menu)
    TestRunner:assertEqual(menu.items_per_page, 11)
end)

print("")
print("  [KOReader's own word at a row's right end]")

-- KOReader's list as far as the two texts of a row need it (MenuItem:init):
-- the right end whole, the name the rest, and the app ended where that is
-- nothing
stub("ui/widget/menu", { updateItems = function(menu)
    menu.drawn = {}
    for i, item in ipairs(menu.item_table) do
        local right = item.mandatory_func and item.mandatory_func() or item.mandatory or ""
        local width = menu.item_dimen.w - 2 * 15
            - (menu.is_enable_shortcut and math.floor(menu.item_dimen.h * 4 / 5) + 10 or 0)
        local rest = width - 10 - letters(right) * (menu.items_mandatory_font_size or menu.font_size - 4) / 2
        assert(rest > 0, "width must be strictly positive")
        menu.drawn[i] = { right = right, whole = letters(item.text) * menu.font_size / 2 <= rest }
    end
end })
local util = require("util")
local saved_split = rawget(util, "splitToChars")
rawset(util, "splitToChars", function(s)
    local chars = {}
    for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do chars[#chars + 1] = ch end
    return chars
end)
local fitRight = ListRows.fitRight

TestRunner:test("what fits stays whole, the rest is cut to what the name leaves", function()
    -- (a row of 1042: a name's letter is 9 wide, a letter at the right 7; a share of 0.45 = 66 letters)
    local long = ("w"):rep(100)
    TestRunner:assertEqual(fitRight("Zora", "Lead"), "Lead")
    TestRunner:assertEqual(fitRight("Zora", ("w"):rep(66)), ("w"):rep(66))
    TestRunner:assertEqual(fitRight("Zora", long), ("w"):rep(65) .. "…", "never more than its share, however short the name")
    TestRunner:assertEqual(fitRight(("n"):rep(80), long), ("w"):rep(43) .. "…", "a longer name leaves less")
    TestRunner:assertEqual(fitRight(("n"):rep(80), long, { kept = " · Book 2" }), ("w"):rep(34) .. "…",
        "and words that stand whole beside it take of that")
    TestRunner:assertEqual(fitRight(("n"):rep(200), long), "wwwww…", "a name longer than the row: a few letters")
    TestRunner:assertEqual(fitRight(("n"):rep(200), long, { min_chars = 15 }), ("w"):rep(15) .. "…")
    TestRunner:assertEqual(fitRight(("n"):rep(200), "abc"), "abc")
    TestRunner:assertEqual(fitRight("Zora", long, { max_share = 0.5 }), ("w"):rep(73) .. "…")
    TestRunner:assertEqual(fitRight(nil, long), ("w"):rep(65) .. "…", "no name: the share alone")
    TestRunner:assertEqual(fitRight("Zora", ("\229\173\151"):rep(100)), ("\229\173\151"):rep(65) .. "…",
        "letters of three bytes: never cut inside one")
    for _idx, none in ipairs({ "", 5, false }) do TestRunner:assertEqual(fitRight("Zora", none), "") end
    TestRunner:assertEqual(fitRight("Zora", nil), "")
    -- another row than a full page's names its own numbers
    TestRunner:assertEqual(fitRight("Zora", long, { content_width = 400, padding = 20, max_share = 1,
        text_face = { size = 20 }, mandatory_face = { size = 10 } }), ("w"):rep(67) .. "…")
end)

TestRunner:test("a list keeps its rows when the screen turns: what the wide side has room for leaves the narrow one some", function()
    local long = ("w"):rep(400)
    screen.w, screen.h = 1448, 1072
    -- an e-reader held sideways: the share of its wide side
    TestRunner:assertEqual(letters(fitRight("Zora", long)), math.floor(1418 * 0.45 / 7))
    TestRunner:assertEqual(letters(fitRight(nil, long, { narrow = true })), math.floor(1042 * 0.45 / 7),
        "a row whose lines KOReader counts from these words: for the narrow side at once")
    -- a phone, more than twice as long as it is wide: its share alone would fill the narrow side
    screen.w, screen.h = 2400, 1080
    TestRunner:assertTrue(2370 * 0.45 > 1050)
    TestRunner:assertEqual(letters(fitRight("Zora", long)), math.floor(1050 * 0.7 / 7))
    local tag = ("t"):rep(20)
    TestRunner:assertEqual(letters(tag .. fitRight("Zora", long, { kept = tag })), math.floor(1050 * 0.7 / 7),
        "with all that stands there")
    -- a word cut at each drawing names the width its row has now
    TestRunner:assertEqual(letters(fitRight("Zora", long, { content_width = 2370 })), math.floor(2370 * 0.45 / 7))
    screen.w, screen.h = 1072, 1448
end)

TestRunner:test("a list whose rows say what they are for: every name whole, the words cut to its rest at the list's own sizes", function()
    local Menu = require("ui/widget/menu")
    local long = ("w"):rep(200)
    local function page(o)
        o.item_table = { { text = "Versions…", mandatory = long }, { text = "Close", mandatory = "closes it" },
            { text = "a line of help" }, { text = "Rows", mandatory = "2", mandatory_func = function() return "its own" end } }
        o.item_dimen, o.font_size = { w = 600, h = 50 }, 20
        return o
    end
    local menu = page{}
    TestRunner:assertTrue(not pcall(Menu.updateItems, menu), "KOReader's list alone ends the app")
    menu.updateItems = ListRows.updateItems
    menu:updateItems(1, true)
    -- 570 less the name's 90 and the white between: 58 letters of 8
    TestRunner:assertEqual(menu.drawn[1].right, ("w"):rep(57) .. "…")
    TestRunner:assertEqual(menu.drawn[2].right, "closes it")
    TestRunner:assertEqual(menu.drawn[3].right, "")
    TestRunner:assertEqual(menu.drawn[4].right, "its own", "a row that words its end itself is left alone")
    for i, row in ipairs(menu.drawn) do TestRunner:assertTrue(row.whole, "the name of row " .. i) end
    TestRunner:assertEqual(menu.item_table[1].mandatory, long, "the row keeps its words")
    -- the screen turned: the same rows, more room
    menu.item_dimen.w = 1900
    menu:updateItems()
    TestRunner:assertEqual(menu.drawn[1].right, long)
    -- a device with keys (a box with the row's key before it), and a list that names its sizes
    menu = page{ updateItems = ListRows.updateItems, is_enable_shortcut = true, items_mandatory_font_size = 14 }
    menu:updateItems()
    TestRunner:assertEqual(letters(menu.drawn[1].right), 60)
    TestRunner:assertTrue(menu.drawn[1].whole)
end)

-- ------------------------------------------------------------------ cleanup
rawset(util, "splitToChars", saved_split)
package.loaded["koassistant.ui.list_rows"] = had_engine
for i = #saved, 1, -1 do package.loaded[saved[i].name] = saved[i].value end

return TestRunner:summary()
