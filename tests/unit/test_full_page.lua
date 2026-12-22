-- A full page of ours on a turned screen (koassistant/ui/full_page.lua): it
-- takes the screen's shape and keeps its title, its rows and its way back.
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
local screen = { w = 1072, h = 1448 }
local saved_device, saved_page = package.loaded["device"], package.loaded["koassistant.ui.full_page"]
package.loaded["device"] = { screen = {
    getWidth = function() return screen.w end,
    getHeight = function() return screen.h end,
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
        local indent, name = l:match("^(%s*).-([%w_]+):new{%s*$")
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

TestRunner:test("every full page of the plugin answers a turned screen and hands its list no size", function()
    local pages, bad = 0, {}
    for _idx, rel in ipairs(files()) do
        for _j, call in ipairs(calls(rel, "Menu")) do
            -- a page covers the screen; a list in a box is a popup
            if has(call.body, "^is_popout = false") then
                pages = pages + 1
                if not has(call.body, "^onScreenResize = .*[%.]onScreenResize,") then bad[#bad + 1] = call.where .. ": no onScreenResize" end
                if has(call.body, "^width = ") or has(call.body, "^height = ") then bad[#bad + 1] = call.where .. ": hands a size" end
            end
        end
    end
    TestRunner:assertEqual(table.concat(bad, "; "), "")
    TestRunner:assertTrue(pages >= 36, "the pages were found: " .. pages)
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
