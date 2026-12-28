-- A full page of ours (koassistant/ui/full_page.lua): the title bar of
-- KOReader's own full lists, and what it does on a turned screen: it takes the
-- screen's shape and keeps its title, its rows and its way back.
-- KOReader's own list starts over at every change of the screen's size
-- (Menu:onScreenResize = init()): the first page of the rows, the title it
-- was made with, no way back, and the width it was handed. The guard at the
-- end reads the source: every page of the plugin answers through this module
-- and hands its list no size.
--
-- Run: lua tests/unit/test_full_page.lua  (or lua tests/run_tests.lua --unit)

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
local PLUGIN_DIR = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

-- The module reads the screen when it is loaded: a screen of this file's own
local screen = { w = 1072, h = 1448, mode = 0 }
local saved_device, saved_page = package.loaded["device"], package.loaded["koassistant.ui.full_page"]
package.loaded["device"] = { screen = {
    getWidth = function() return screen.w end,
    getHeight = function() return screen.h end,
    getSize = function() return { w = screen.w, h = screen.h } end,
    getRotationMode = function() return screen.mode end,
    scaleBySize = function(_self, n) return n end,
} }
package.loaded["koassistant.ui.full_page"] = nil
local FullPage = require("koassistant.ui.full_page")
package.loaded["device"], package.loaded["koassistant.ui.full_page"] = saved_device, saved_page

-- KOReader's Menu as far as a turn needs it: init() starts over
local function list(o)
    local menu = o
    menu.laid_out = 0
    function menu:init()
        self.laid_out = self.laid_out + 1
        self.page = 1
        self.paths = {}
        self.dimen = { w = self.width or screen.w, h = self.height or screen.h }
        self.title_bar = { title_widget = { text = self.title },
            subtitle_widget = self.subtitle and { text = self.subtitle } or nil }
        self:_recalculateDimen()
        self:updateItems(1, true)
    end
    function menu:_recalculateDimen()
        self.perpage = self.items_per_page or 14
        self.page_num = math.max(1, math.ceil(#self.item_table / self.perpage))
    end
    function menu:getPageNumber(n) return math.ceil(math.min(n, #self.item_table) / self.perpage) end
    function menu:getFirstVisibleItemIndex() return self.first or 1 end
    function menu:updateItems()
        self.first = (self.page - 1) * self.perpage + 1
        self.arrow = #self.paths > 0
    end
    menu:init()
    return menu
end
local function rows(n)
    local out = {}
    for i = 1, n do out[i] = { text = "row " .. i } end
    return out
end
local function turn() screen.w, screen.h = screen.h, screen.w end

print("  a full page of ours on a turned screen")

TestRunner:test("the title it shows, the row that topped it and the way back stay", function()
    local menu = list{ title = "X-Ray (28%)", subtitle = "A book", item_table = rows(40),
        onScreenResize = FullPage.onScreenResize }
    -- the reader went a page deeper: the title changed in the bar alone
    menu.title_bar.title_widget.text = "Cast (40)"
    menu.title_bar.subtitle_widget.text = "A book, by somebody"
    menu.paths = { true }
    menu.page = 3
    menu:updateItems()
    TestRunner:assertEqual(menu.first, 29)
    turn()
    menu:onScreenResize({ w = screen.w, h = screen.h })
    TestRunner:assertEqual(menu.title_bar.title_widget.text, "Cast (40)", "the title on screen, not the one it was made with")
    TestRunner:assertEqual(menu.title_bar.subtitle_widget.text, "A book, by somebody")
    TestRunner:assertEqual(menu.page, 3, "the page it showed")
    TestRunner:assertEqual(menu.first, 29)
    TestRunner:assertEqual(#menu.paths, 1)
    TestRunner:assertTrue(menu.arrow == true, "and the arrow back is alive")
    TestRunner:assertEqual(menu.dimen.w, screen.w, "as wide as the screen is now")
    TestRunner:assertEqual(menu.dimen.h, screen.h)
    turn()
end)

TestRunner:test("a page that counts its own rows counts them again, and shows the same row", function()
    local fits = 10
    local menu = list{ title = "Cast (26)", item_table = rows(26), items_per_page = 10,
        rows_for_height = function() return fits end }
    menu.page = 2
    menu:updateItems()
    TestRunner:assertEqual(menu.first, 11)
    fits = 7 -- the turned screen is lower
    FullPage.onScreenResize(menu)
    TestRunner:assertEqual(menu.items_per_page, 7)
    TestRunner:assertEqual(menu.perpage, 7)
    TestRunner:assertEqual(menu.page, 2, "rows 8 to 14 hold the eleventh")
    TestRunner:assertEqual(menu.first, 8)
    -- a page of plain rows in the same list has no number of its own
    fits = nil
    FullPage.onScreenResize(menu)
    TestRunner:assertEqual(menu.items_per_page, 7, "nil leaves the list's number")
end)

-- A list's title bar is KOReader's TitleBar: cleared and laid out again, it is
-- as high as what is in it, and the list counts its rows on what is left
local function listWithBar(o)
    local BAR, LINES = 100, { short = 40, long = 200 }
    local menu = o
    menu.item_table, menu.onScreenResize, menu.cleared = rows(20), FullPage.onScreenResize, 0
    function menu:init()
        self.page, self.paths = 1, {}
        self.dimen = { w = screen.w, h = screen.h }
        self.title_bar = { title_widget = { text = self.title }, height = BAR, subtitle = self.subtitle or "",
            clear = function() self.cleared = self.cleared + 1 end,
            init = function(bar) bar.height = BAR + (LINES[bar.info_text] or 0) end }
        self:_recalculateDimen()
        self:updateItems()
    end
    function menu:_recalculateDimen()
        self.available_height = self.dimen.h - self.title_bar.height
        self.perpage = self.items_per_page or 14
        self.item_dimen = { h = math.floor(self.available_height / self.perpage) }
        self.page_num = math.max(1, math.ceil(#self.item_table / self.perpage))
    end
    function menu:getPageNumber(n) return math.ceil(n / self.perpage) end
    function menu:getFirstVisibleItemIndex() return 1 end
    function menu:updateItems() end
    menu:init()
    return menu
end
local function withFonts(fn)
    local saved = { package.loaded["ui/font"], package.loaded["ui/size"] }
    package.loaded["ui/font"] = { getFace = function(_f, name) return { orig_font = name } end }
    package.loaded["ui/size"] = { padding = { fullscreen = 15 } }
    local ok, err = pcall(fn)
    package.loaded["ui/font"], package.loaded["ui/size"] = saved[1], saved[2]
    if not ok then error(err, 0) end
end

TestRunner:test("a paragraph under the title: fewer rows of the same height, on a turned screen too, and gone again", function()
    withFonts(function()
        local menu = listWithBar{ title = "Explain" }
        local row = menu.item_dimen.h
        FullPage.describe(menu, "long")
        TestRunner:assertEqual(menu.title_bar.info_text, "long")
        TestRunner:assertEqual(menu.title_bar.subtitle, nil, "in the empty second line's place")
        TestRunner:assertEqual(menu.perpage, 11, "two rows' height and a bit went to the words")
        TestRunner:assertTrue(math.abs(menu.item_dimen.h - row) < 10, "a row is as high as before: " .. menu.item_dimen.h .. ", " .. row)
        FullPage.describe(menu, "long")
        TestRunner:assertEqual(menu.cleared, 1, "the same words: nothing is laid out again")
        turn()
        menu:onScreenResize({ w = screen.w, h = screen.h })
        TestRunner:assertEqual(menu.title_bar.info_text, "long", "the words stay on a turned screen")
        TestRunner:assertTrue(menu.perpage < 14, "counted anew there: " .. menu.perpage)
        turn()
        menu:onScreenResize({ w = screen.w, h = screen.h })
        TestRunner:assertEqual(menu.perpage, 11, "and back")
        FullPage.describe(menu, "short")
        TestRunner:assertEqual(menu.perpage, 13)
        FullPage.describe(menu, "")
        TestRunner:assertTrue(menu.described == nil and menu.title_bar.info_text == nil, "no paragraph any more")
        TestRunner:assertEqual(menu.perpage, 14, "and all the rows")
        TestRunner:assertEqual(menu.title_bar.subtitle, "", "and the empty line as every page has it")
        menu.title_bar.subtitle = "A book" -- (a page changes its bar alone)
        FullPage.describe(menu, "short")
        TestRunner:assertEqual(menu.title_bar.subtitle, "A book", "a second line that says something stays over the paragraph")
    end)
end)

TestRunner:test("a paragraph over rows with a second line, which the page counts itself: none gets lower than its two lines", function()
    withFonts(function()
        local TWO_LINES = 134
        local menu = listWithBar{ title = "a-model", rows_for_height = function(self)
            return math.floor(self.available_height / TWO_LINES)
        end }
        local function look(count, what)
            TestRunner:assertEqual(menu.perpage, count, what)
            TestRunner:assertTrue(menu.item_dimen.h >= TWO_LINES, what .. ": " .. menu.item_dimen.h)
        end
        menu:onScreenResize()
        look(10, "without words")
        FullPage.describe(menu, "long")
        look(8, "with them")
        turn()
        menu:onScreenResize({ w = screen.w, h = screen.h })
        look(5, "on a turned screen")
        turn()
        menu:onScreenResize({ w = screen.w, h = screen.h })
        look(8, "and back")
        FullPage.describe(menu, nil)
        look(10, "the words gone")
    end)
end)

TestRunner:test("a bar a page makes itself has the sizes KOReader gives its full lists, and a second line", function()
    local bar = FullPage.barFields({ title = "Generated Images" })
    TestRunner:assertEqual(bar.title, "Generated Images", "the page's own fields stay")
    TestRunner:assertEqual(bar.left_icon_size_ratio, 1)
    TestRunner:assertEqual(bar.right_icon_size_ratio, 1)
    TestRunner:assertEqual(bar.title_top_padding, 6)
    TestRunner:assertEqual(bar.button_padding, 5)
    TestRunner:assertEqual(bar.subtitle, "")
    TestRunner:assertEqual(FullPage.barFields({ subtitle = "A book" }).subtitle, "A book")
end)

TestRunner:test("a page without a title bar, and one with a title and no subtitle", function()
    local title, subtitle = FullPage.shownTitle(nil)
    TestRunner:assertTrue(title == nil and subtitle == nil)
    title, subtitle = FullPage.shownTitle({ title_widget = { text = "Notebooks" } })
    TestRunner:assertEqual(title, "Notebooks")
    TestRunner:assertEqual(subtitle, nil)
    title = FullPage.shownTitle({ title = "An older bar" })
    TestRunner:assertEqual(title, "An older bar", "a bar that keeps its title itself")
end)

TestRunner:test("a text page takes the screen's size and lays itself out again", function()
    local again = 0
    local viewer = { width = 1072, height = 1448, reinit = function(self)
        again = again + 1
        self.seen = { self.width, self.height }
    end }
    screen.w, screen.h = 1448, 1072
    FullPage.onTextScreenResize(viewer)
    TestRunner:assertEqual(again, 1)
    TestRunner:assertEqual(viewer.seen[1], 1448, "the size is set before the layout")
    TestRunner:assertEqual(viewer.seen[2], 1072)
    screen.w, screen.h = 1072, 1448
end)

-- A device's own sensor asks the window on top alone: that page turns the
-- screen through the app underneath and tells the windows below it
do
    local VIEWER, EVENT = "koassistant.ui.chatgptviewer", "ui/event"
    -- the stand-ins for one turn: `app(turn)` makes KOReader's side
    local function turned(app, rotation, run)
        local saved_viewer, saved_event = package.loaded[VIEWER], package.loaded[EVENT]
        local told = {}
        local function window(name)
            return { handleEvent = function(_self, e) told[#told + 1] = name .. " " .. e.name .. " " .. e.arg.w end }
        end
        package.loaded[EVENT] = { new = function(_cls, name, arg) return { name = name, arg = arg } end }
        package.loaded[VIEWER] = {
            liveUI = function() return app end,
            _windowsBelow = function() return { window("grid"), window("places") } end,
        }
        local page = { onScreenResize = function(_self, size) told[#told + 1] = "page " .. size.w end }
        local ok, err = pcall(run, FullPage.turnScreen(page, rotation), table.concat(told, ", "))
        package.loaded[VIEWER], package.loaded[EVENT] = saved_viewer, saved_event
        screen.w, screen.h, screen.mode = 1072, 1448, 0
        if not ok then error(err, 0) end
    end
    local function turn(asked)
        return function(_self, mode)
            asked[#asked + 1] = mode
            if (mode - screen.mode) % 2 == 1 then screen.w, screen.h = screen.h, screen.w end
            screen.mode = mode
        end
    end

    TestRunner:test("turnScreen: the screen turned through the book, then the page and the windows under it told", function()
        local asked = {}
        turned({ view = { onSetRotationMode = turn(asked) } }, 1, function(handled, told)
            TestRunner:assertEqual(handled, true)
            TestRunner:assertEqual(asked[1], 1, "the reader's view turns the screen")
            TestRunner:assertEqual(told, "page 1448, grid ScreenResize 1448, places ScreenResize 1448")
        end)
        -- the file browser underneath turns it itself
        asked = {}
        turned({ onSetRotationMode = turn(asked) }, 3, function(_handled, told)
            TestRunner:assertEqual(asked[1], 3)
            TestRunner:assertEqual(told, "page 1448, grid ScreenResize 1448, places ScreenResize 1448")
        end)
    end)
    TestRunner:test("turnScreen: a half turn, the turn the screen has, and no app underneath: nothing is laid out again", function()
        local asked = {}
        turned({ view = { onSetRotationMode = turn(asked) } }, 2, function(handled, told)
            TestRunner:assertEqual(asked[1], 2, "upside down: turned")
            TestRunner:assertEqual(told, "", "and the size is the same")
            TestRunner:assertEqual(handled, true)
        end)
        asked = {}
        for _idx, rotation in ipairs({ 0, false }) do
            turned({ view = { onSetRotationMode = turn(asked) } }, rotation or nil, function(handled, told)
                TestRunner:assertEqual(#asked, 0)
                TestRunner:assertEqual(told, "")
                TestRunner:assertEqual(handled, true)
            end)
        end
        turned(nil, 1, function(handled, told)
            TestRunner:assertEqual(told, "")
            TestRunner:assertEqual(handled, true)
        end)
    end)
end

-- Every page of the plugin, read from the source

local function files()
    local out = {}
    local pipe = assert(io.popen('cd "' .. PLUGIN_DIR .. '" && find main.lua koassistant -name "*.lua"'))
    for name in pipe:lines() do out[#out + 1] = name end
    pipe:close()
    table.sort(out)
    return out
end

-- The constructor calls of a file: { line, what, body } with the body's own
-- fields alone (what is nested deeper is another widget's)
local function calls(rel, what)
    local found = {}
    local handle = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local lines = {}
    for l in handle:lines() do lines[#lines + 1] = l end
    handle:close()
    for i, l in ipairs(lines) do
        local indent, name
        -- (the plain words first: the pattern on every line of the tree took seconds)
        if l:find(":new{", 1, true) then
            indent, name = l:match("^(%s*).-([%w_]+):new{%s*$")
            -- (a file that needs the list once asks for it on the spot)
            if not name then
                indent = l:match('^(%s*).-require%("ui/widget/menu"%):new{%s*$')
                name = indent and "Menu"
            end
        end
        if name == what then
            local own, body = nil, {}
            for j = i + 1, #lines do
                if lines[j]:match("^" .. indent .. "}") then break end
                own = own or lines[j]:match("^(%s*)%S")
                if own and lines[j]:sub(1, #own) == own and lines[j]:sub(#own + 1, #own + 1):match("%S") then
                    body[#body + 1] = lines[j]:sub(#own + 1)
                end
            end
            found[#found + 1] = { where = rel .. ":" .. i, body = body }
        end
    end
    return found
end
local function has(body, pattern)
    for _idx, l in ipairs(body) do if l:match(pattern) then return true end end
    return false
end

TestRunner:test("every full page of the plugin answers a turned screen, hands its list no size and has KOReader's title bar for a full list", function()
    local pages, bad = 0, {}
    for _idx, rel in ipairs(files()) do
        for _j, call in ipairs(calls(rel, "Menu")) do
            -- a page covers the screen; a list in a box is a popup
            if has(call.body, "is_popout = false,") then
                pages = pages + 1
                if not has(call.body, "^onScreenResize = .*[%.]onScreenResize,") then bad[#bad + 1] = call.where .. ": no onScreenResize" end
                if has(call.body, "^width = ") or has(call.body, "^height = ") then bad[#bad + 1] = call.where .. ": hands a size" end
                if not has(call.body, "^title_bar_fm_style = true,") then bad[#bad + 1] = call.where .. ": a window's small menu and X" end
            end
        end
    end
    TestRunner:assertEqual(table.concat(bad, "; "), "")
    TestRunner:assertTrue(pages >= 34, "the pages were found: " .. pages)
end)

TestRunner:test("every text page over the whole screen answers it too", function()
    local pages, bad = 0, {}
    for _idx, rel in ipairs(files()) do
        for _j, call in ipairs(calls(rel, "TextViewer")) do
            local whole = (has(call.body, "^width = Screen:getWidth%(%),") and has(call.body, "^height = Screen:getHeight%(%),"))
                or (has(call.body, "^width = self%.width,") and has(call.body, "^height = self%.height,"))
            if whole then
                pages = pages + 1
                if not has(call.body, "^onScreenResize = .*[%.]onTextScreenResize,") then bad[#bad + 1] = call.where end
            end
        end
    end
    TestRunner:assertEqual(table.concat(bad, "; "), "")
    TestRunner:assertTrue(pages >= 2, "the pages were found: " .. pages)
end)

TestRunner:test("an X-Ray's page is a chat window, built again at the reader's place on a turned screen", function()
    -- (what the window does with it: tests/unit/test_xray_page.lua)
    local handle = assert(io.open(PLUGIN_DIR .. "/koassistant/xray/xray_page.lua", "r"))
    local src = handle:read("*all")
    handle:close()
    TestRunner:assertTrue(src:find("_recreate_func = open,", 1, true) ~= nil)
    TestRunner:assertTrue(src:find("_initial_place = state and state.place,", 1, true) ~= nil)
end)

print("")
print(string.format("  Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
