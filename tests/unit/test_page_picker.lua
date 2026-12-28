--[[
Select from Page Image (B085): the picture a page gives (koassistant/ui/page_capture.lua)
and the screen on which a reader picks it (koassistant/ui/page_picker.lua), with
stand-ins for KOReader's drawing. What only a screen shows is a scenario's.

- how large a part is drawn, which page is meant, what a touch finds: a word with
  its line and paragraph, a drawing (how words are read: test_page_words.lua)
- the picture that goes out: its format and size, the page as the file has it on
  every KOReader the plugin runs on, nothing left behind on disk; somebody else's
  words in it, and the lines around a word with a box around it
- the pick as a passage of the book, for a highlight there
- a passage over the end of a page: both parts in one picture, one passage of the book
- what a chat remembers of it, and the same picture drawn again from the file
- a frame around KOReader's selection
- a finger: a tap that takes at once, a long press that goes from word to word, a
  drag whose frame goes to whole words, a fast one, the frame's points, its sides
  and its middle
- a zoomed view: the button, two fingers, the page keys; the view goes along
- a reader with keys; a turned screen; how the screen ends
- one name at every door
- a long press on the book's own page, and what Select began with one, ended with the next

Run: lua tests/unit/test_page_picker.lua  (or lua tests/run_tests.lua --unit)
]]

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
end
setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

--------------------------------------------------------------------------------
-- KOReader's part
--------------------------------------------------------------------------------

-- One Lua process runs every test file: what stands in here is taken off again,
-- and the plugin's modules loaded around it with it.
local loaded_before = {}
for name, mod in pairs(package.loaded) do
    if name:match("^koassistant%.") then loaded_before[name] = mod end
end
for name in pairs(loaded_before) do package.loaded[name] = nil end
local stood_in = {}
local function standIn(name, value)
    stood_in[#stood_in + 1] = { name = name, value = package.loaded[name] }
    package.loaded[name] = value
    return value
end

local Geom = {}
Geom.__index = Geom
function Geom.new(_self, o)
    o = o or {}
    o.x, o.y, o.w, o.h = o.x or 0, o.y or 0, o.w or 0, o.h or 0
    return setmetatable(o, Geom)
end
function Geom:copy() return Geom:new{ x = self.x, y = self.y, w = self.w, h = self.h } end
function Geom:contains(g)
    return self.x <= g.x and self.y <= g.y and self.x + self.w >= g.x + (g.w or 0) and self.y + self.h >= g.y + (g.h or 0)
end
function Geom:combine(b)
    local x, y = math.min(self.x, b.x), math.min(self.y, b.y)
    return Geom:new{ x = x, y = y, w = math.max(self.x + self.w, b.x + b.w) - x, h = math.max(self.y + self.h, b.y + b.h) - y }
end
function Geom:intersect(b)
    local x, y = math.max(self.x, b.x), math.max(self.y, b.y)
    return Geom:new{ x = x, y = y, w = math.min(self.x + self.w, b.x + b.w) - x, h = math.min(self.y + self.h, b.y + b.h) - y }
end
function Geom.boundingBox(boxes)
    local box = Geom.new(nil, { x = boxes[1].x, y = boxes[1].y, w = boxes[1].w, h = boxes[1].h })
    for i = 2, #boxes do box = box:combine(boxes[i]) end
    return box
end
standIn("ui/geometry", Geom)

-- A buffer that remembers what was done with it. `encoded` = what KOReader's
-- encoders write for it: the sizes decide the format a picture goes out in.
local BB = { TYPE_BB4 = 0, TYPE_BB8 = 1, TYPE_BB8A = 2, TYPE_BBRGB24 = 4, TYPE_BBRGB32 = 5,
    COLOR_WHITE = "white", COLOR_BLACK = "black", COLOR_DARK_GRAY = "grey",
    ColorRGB32 = function(r, g, b) return { r = r, g = g, b = b, getColor8 = function() return "a grey for " .. r .. "," .. g .. "," .. b end } end }
local encoded = { png = 5000, jpg = 3000 }
local alive = 0          -- buffers made and not freed
local Buffer = {}
Buffer.__index = Buffer
function BB.new(w, h, kind)
    alive = alive + 1
    return setmetatable({ w = w, h = h, kind = kind or BB.TYPE_BB8, did = {} }, Buffer)
end
function Buffer:getWidth() return self.w end
function Buffer:getHeight() return self.h end
function Buffer:getType() return self.kind end
function Buffer:free()
    assert(not self.freed, "a buffer freed twice")
    self.freed = true
    alive = alive - 1
end
for _idx, name in ipairs({ "fill", "blitFrom", "pmulalphablitFrom", "alphablitFrom", "paintBorder", "paintRect", "paintRectRGB32", "invertRect", "lightenRect", "darkenRect" }) do
    Buffer[name] = function(self, ...)
        assert(not self.freed, "a freed buffer drawn on")
        self.did[#self.did + 1] = { name, ... }
    end
end
-- (a shade that gets lighter to the right and further down)
function Buffer:getPixel(x, y)
    assert(not self.freed and x >= 0 and y >= 0 and x < self.w and y < self.h, "a pixel outside")
    local shade = 100 + (x + y) / (self.w + self.h) * 100
    local function grey() return { a = shade } end
    return { getColor8 = grey, getColorRGB32 = function() return { at = x .. "," .. y, getColor8 = grey } end }
end
-- (KOReader's own are C code that ends the whole app on a pair of buffers it
-- does not know: blitbuffer.c, BB_pmulalpha_blit_from and BB_alpha_blit_from)
for _idx, name in ipairs({ "pmulalphablitFrom", "alphablitFrom" }) do
    local lay = Buffer[name]
    Buffer[name] = function(self, source, ...)
        assert(self.kind == BB.TYPE_BB8 or self.kind == BB.TYPE_BBRGB32 or self.kind == source.kind,
            "incompatible bb: KOReader exits here")
        return lay(self, source, ...)
    end
end
local function writes(kind, head)
    return function(self, path)
        assert(not self.freed)
        if not encoded[kind] then error("no encoder") end
        local f = assert(io.open(path, "wb"))
        f:write(head .. string.rep("x", encoded[kind] - #head))
        f:close()
    end
end
Buffer.writePNG, Buffer.writeJPG = writes("png", "\137PNG"), writes("jpg", "\255\216")
standIn("ffi/blitbuffer", BB)

standIn("ui/renderimage", {
    scaleBlitBuffer = function(_self, bb, w, h) bb:free() return BB.new(w, h, bb.kind) end,
    renderImageData = function(_self, _data, size) return BB.new(size, 100, BB.TYPE_BBRGB24) end,
})

local screen = { w = 1000, h = 1400 }
local touch, keys, dpad = true, false, false
standIn("device", {
    screen = {
        getWidth = function() return screen.w end, getHeight = function() return screen.h end,
        scaleBySize = function(_self, n) return n end, low_pan_rate = false,
    },
    isTouchDevice = function() return touch end, hasKeys = function() return keys end, hasDPad = function() return dpad end,
    input = { group = { Back = "Back", PgFwd = "PgFwd", PgBack = "PgBack" } },
})
standIn("ui/size", {
    padding = { default = 5, large = 10, button = 2 }, border = { thin = 1, thick = 2 }, line = { medium = 1 },
    item = { height_default = 40 },
})
standIn("ui/font", { getFace = function(_self, name) return { name = name } end })
local now = 0
standIn("ui/time", { now = function() return now end, s = function(n) return n end })

-- Widgets: a size, and what they were made with
local function widget(size)
    local W = {}
    W.__index = W
    function W.extend(_self, o)
        o = o or {}
        o.__index = o
        return setmetatable(o, { __index = W })
    end
    function W.new(self, o)
        o = setmetatable(o or {}, self == W and W or { __index = self })
        if o.init then o:init() end
        return o
    end
    function W:getSize() return size(self) end
    function W:free() end
    return W
end
local function own(self) return self.dimen or { w = self.width or 0, h = self.height or 0 } end
for _idx, name in ipairs({ "ui/widget/container/centercontainer", "ui/widget/container/framecontainer",
        "ui/widget/container/inputcontainer", "ui/widget/verticalgroup", "ui/widget/widget", "ui/widget/infomessage" }) do
    standIn(name, widget(own))
end
standIn("ui/widget/textboxwidget", widget(function(self) return { w = self.width, h = 20 * math.ceil(#self.text / 60) } end))
standIn("ui/widget/button", widget(function(self) return { w = 10 * #self.text + 2 * self.padding_h, h = 60 } end))
-- KOReader's row of buttons: on a reader with arrow keys it takes them, and the
-- middle key, for its own focus
local ButtonTable = widget(function() return { w = 990, h = 60 } end)
local newTable = ButtonTable.new
ButtonTable.new = function(class, o)
    local row = newTable(class, o)
    row.key_events = dpad and {
        FocusUp = { { "Up" }, event = "FocusMove" }, FocusDown = { { "Down" }, event = "FocusMove" },
        FocusLeft = { { "Left" }, event = "FocusMove" }, FocusRight = { { "Right" }, event = "FocusMove" },
        Press = { { "Press" }, event = "Press" },
    } or {}
    return row
end
standIn("ui/widget/buttontable", ButtonTable)
standIn("ui/gesturerange", { new = function(_self, o) return o end })

local shown, dirty, later = {}, 0, {}
standIn("ui/uimanager", {
    show = function(_self, w) shown[#shown + 1] = w end,
    close = function(_self, w)
        for i = #shown, 1, -1 do if shown[i] == w then table.remove(shown, i) end end
        if w.onCloseWidget then w:onCloseWidget() end
    end,
    setDirty = function() dirty = dirty + 1 end,
    scheduleIn = function(_self, _s, fn) later[#later + 1] = fn end,
})
standIn("ffi", { string = function(data) return data end, C = { free = function() end } })
-- A Kobo whose screen wants blue first: KOReader has MuPDF turn its pixels
local mupdf = { bgr = true }
standIn("ffi/mupdf", mupdf)

local DIR = os.tmpname()
os.remove(DIR)
assert(os.execute("mkdir -p '" .. DIR .. "'"))
standIn("datastorage", { getDataDir = function() return DIR end })

-- KOReader's document: what the page is, and the last page drawn (all of them: how large)
local drawn, drawings = nil, {}
local renderer = { newer = true, whole = false }
local Document = { renderPage = function(doc, page, rect, zoom, rotation, gamma, last)
    drawn = { doc = doc, page = page, rect = rect, zoom = zoom, rotation = rotation, gamma = gamma, last = last, colour = doc.render_color,
        blue_first = mupdf.bgr }
    drawings[#drawings + 1] = rect.w .. "x" .. rect.h
    if renderer.fails then error("no memory") end
    -- (a KOReader that knows no part of a page draws all of it)
    local bb = renderer.whole and BB.new(math.ceil(600 * zoom), math.ceil(800 * zoom), BB.TYPE_BBRGB32)
        or BB.new(rect.w, rect.h, BB.TYPE_BBRGB32)
    -- the page drawn is KOReader's own, kept in its cache: never ours to free
    alive, bb.free = alive - 1, function() error("KOReader's page was freed") end
    return { bb = bb, excerpt = renderer.whole and { x = 0, y = 0 } or nil }
end }
standIn("document/document", setmetatable({}, { __index = function(_t, key)
    if key == "getPagePartHash" then return renderer.newer and function() end or nil end
    return Document[key]
end }))

local rtl_books = { he = true, ar = true }
standIn("ui/language", { isLanguageRTL = function(_self, code) return rtl_books[code] or false end })

local Frame = require("koassistant.ui.page_frame")
local Pictures = require("koassistant.request.pictures")
local PageCapture = require("koassistant.ui.page_capture")
local PagePicker = require("koassistant.ui.page_picker")
local PrintPage = require("print_page")

--- A reader on a fixed document of 600 by 800 points
local function pdf(more)
    local doc = { file = "/b/paper.pdf", is_color_capable = true, render_color = false, colour_was = {},
        getNativePageDimensions = function() return { w = 600, h = 800 } end,
        getPageCount = function() return 40 end }
    doc._document = { setColorRendering = function(_self, on) doc.colour_was[#doc.colour_was + 1] = on end }
    for k, v in pairs(more or {}) do doc[k] = v end
    return { document = doc, paging = {}, view = { state = { page = 7 } } }
end
--- A reader on a flowing one, the screen 1000 by 1400 with a line of crengine's on top
local function epub(more)
    local doc = { file = "/b/story.epub", render_color = false, _smooth_scaling = true,
        getXPointer = function() return "/body/p[3]" end, getPageFromXPointer = function() return 12 end,
        getCurrentPage = function() return 12 end, getHeaderHeight = function() return 40 end,
        getCurrentPos = function() return 5000 end,
        drawCurrentView = function(_self, bb) bb.did[#bb.did + 1] = { "page" } end }
    doc._document = { drawCurrentPage = function(_self, bb, colour, night, smooth, dither)
        bb.did[#bb.did + 1] = { "page", colour, night, smooth, dither }
        doc.last = bb
    end }
    for k, v in pairs(more or {}) do doc[k] = v end
    return { document = doc, view = { view_mode = "page", visible_area = { w = 1000, h = 1400 } } }
end
-- What stands on the page when it is looked at: ink(x, y) = how dark a pixel is
-- there, on paper that is not white. nil = a page that cannot be looked at
local read_rows = setmetatable({}, { __mode = "k" })
local function looksLike(ink)
    -- (Each row is kept as it is read, with one table for all pixels of a shade: a page is
    -- looked at again in case after case, and a new table for every pixel took seconds.
    -- So a page is drawn first and handed over here once it is whole.)
    local rows, shades = ink and read_rows[ink] or {}, {}
    if ink then read_rows[ink] = rows end
    Buffer.getPixelP = ink and function(self, _x, y)
        assert(not self.freed and self.kind == BB.TYPE_BB8, "read from a grey picture of ours")
        rows[y] = rows[y] or setmetatable({}, { __index = function(row, x)
            local shade = 225 - ink(x, y)
            shades[shade] = shades[shade] or { a = shade }
            row[x] = shades[shade]
            return row[x]
        end })
        return rows[y]
    end or nil
end
-- A page of print, 600 by 800: lines 1 to 4 and 5 to 7 are two paragraphs, 8 is a
-- word alone, 9 the label under a plot (KOReader's finder of panels gives `plot`),
-- 10 a line alone
local plot = { x = 120, y = 440, w = 240, h = 160 }
local the_print
local function printed()
    if the_print then looksLike(the_print.at) return the_print.rows end
    local page = PrintPage.new(600, 800)
    local lines = { { 3, 5, 2, 7, 4, 6, 5, 4 }, { 4, 6, 3, 5, 2, 8, 3, 6, 4 }, { 5, 2, 7, 3, 6, 4, 4, 5, 3 }, { 6, 3, 4 } }
    local rows = page:paragraph(60, 60, lines, { indent = 24 })
    for _idx, row in ipairs(page:paragraph(60, 172, { lines[1], lines[2], { 3, 5, 4 } }, { indent = 24 })) do rows[#rows + 1] = row end
    rows[8] = page:line(200, 330, { 6 })
    page:border(plot.x, plot.y, plot.x + plot.w, plot.y + plot.h)
    rows[9] = page:line(200, 612, { 4, 3 })
    rows[10] = page:line(200, 740, { 4, 3 })
    looksLike(page.at)
    the_print = { at = page.at, rows = rows }
    return rows
end
-- A page of nothing but running print, 600 by 800, `n` = which one: other words on each
local RUN = { { 3, 5, 2, 7, 4, 6, 5, 4 }, { 4, 6, 3, 5, 2, 7, 4, 5 }, { 5, 2, 7, 3, 6, 4, 4, 5 }, { 6, 4, 2, 5, 3, 7, 5, 4 }, { 2, 7, 4, 4, 6, 5, 3, 5 } }
local running = {}
local function runningPage(n)
    if not running[n] then
        local page, lines = PrintPage.new(600, 800), {}
        for i = 1, 24 do lines[i] = RUN[(i + 2 * n) % #RUN + 1] end
        running[n] = { at = page.at, rows = page:paragraph(60, 70, lines) }
    end
    looksLike(running[n].at)
    return running[n].rows
end
-- The middle of what was drawn there, 0 to 1
local function middle(b, h) return (b.l + b.r) / 2 / 600, (b.t + b.b) / 2 / (h or 800) end
-- Whether a frame stands around a box, closely
local function closely(f, b)
    local left, top, right, bottom = b.l - f.x0 * 600, b.t - f.y0 * 800, f.x1 * 600 - b.r - 1, f.y1 * 800 - b.b - 1
    return left >= 0 and left <= 9 and top >= 0 and top <= 9 and right >= 0 and right <= 9 and bottom >= 0 and bottom <= 9
end
local function round(f) return string.format("%.3f %.3f %.3f %.3f", f.x0, f.y0, f.x1, f.y1) end
local function files()
    local p = assert(io.popen("ls -A '" .. DIR .. "'"))
    local s = p:read("*a")
    p:close()
    return s
end

print("")
print(string.rep("=", 50))
print("  Select from Page Image: the picture and the screen (B085)")
print(string.rep("=", 50))

--------------------------------------------------------------------------------
print("\n  [which page, and what is on it]")

TestRunner:test("the page in view, the one that shows the most first", function()
    TestRunner:assertEqual(#PageCapture.pages({}), 0, "no book")
    TestRunner:assertEqual(#PageCapture.pages(nil), 0)
    TestRunner:assertEqual(table.concat(PageCapture.pages(pdf()), ","), "7")
    TestRunner:assertEqual(table.concat(PageCapture.pages(epub()), ","), "12")
    -- (a page with nothing on it has no position of its own: B878)
    TestRunner:assertEqual(table.concat(PageCapture.pages(epub({ getXPointer = function() return "" end,
        getPageFromXPointer = function() return 1 end })), ","), "12", "a blank page is still the page it is")
    local ui = pdf()
    ui.view.page_scroll = true
    ui.view.page_states = {
        { page = 7, visible_area = { w = 600, h = 100 } }, { page = 8, visible_area = { w = 600, h = 500 } },
        { page = 9, visible_area = { w = 600, h = 100 } },
    }
    TestRunner:assertEqual(table.concat(PageCapture.pages(ui), ","), "8,7,9", "the fuller one, then from the top")
    TestRunner:assertEqual(PageCapture.open(ui).page, 8)
    TestRunner:assertEqual(PageCapture.open(ui, 9).page, 9)
end)

TestRunner:test("the page's number is the one the reader knows", function()
    TestRunner:assertEqual(PageCapture.open(pdf()).number, "7")
    local ui = epub()
    TestRunner:assertEqual(PageCapture.open(ui).number, "12")
    ui.pagemap = { wantsPageLabels = function() return true end, getCurrentPageLabel = function() return "xii" end }
    TestRunner:assertEqual(PageCapture.open(ui).number, "xii", "the publisher's numbers when KOReader shows them")
    ui.pagemap.wantsPageLabels = function() return false end
    TestRunner:assertEqual(PageCapture.open(ui).number, "12")
    ui.pagemap.wantsPageLabels = function() error("no map") end
    TestRunner:assertEqual(PageCapture.open(ui).number, "12", "a failing map is no reason to fail")
end)

TestRunner:test("a flowing page ends under KOReader's own line at its top", function()
    local view = PageCapture.open(epub())
    TestRunner:assertEqual(view.w .. "x" .. view.h, "1000x1360")
    local ui = epub()
    ui.view.view_mode = "scroll"
    TestRunner:assertEqual(PageCapture.open(ui).h, 1400, "which scrolling has not")
end)

TestRunner:test("a tap frames the thing with a border, else the block under it, never the page", function()
    local asked = {}
    local ui = pdf{
        getPanelFromPage = function(_self, page, pos)
            asked[#asked + 1] = page .. ":" .. pos.x .. "," .. pos.y
            return { x = 120, y = 160, w = 240, h = 240 }
        end,
        getPageBlock = function() return { x0 = 0.1, y0 = 0.2, x1 = 0.9, y1 = 0.6 } end,
    }
    local view = PageCapture.open(ui)
    TestRunner:assertEqual(round(view:find(0.5, 0.4).frame), "0.192 0.194 0.608 0.506", "with a little room")
    TestRunner:assertEqual(asked[1], "7:300.0,320.0", "asked in the page's own points")
    TestRunner:assertEqual(round(view:find(0.8, 0.4).frame), "0.092 0.194 0.908 0.606", "the block, beside the bordered thing")
    ui.document.getPanelFromPage = function() return { x = 0, y = 0, w = 600, h = 800 } end
    TestRunner:assertEqual(round(view:find(0.5, 0.4).frame), "0.092 0.194 0.908 0.606", "a border around the page is no thing")
    TestRunner:assertEqual(view:find(0.5, 0.9), nil, "nothing there")
end)

TestRunner:test("a chart's labels go with it, a small plot is found: read from a small picture, drawn once a page and freed", function()
    -- the page as KOReader draws it for the look, 600 by 800
    local before = alive
    -- a plot KOReader finds, and numbers beside it
    looksLike(function(x, y) return x >= 100 and x <= 112 and (y >= 170 and y <= 175 or y >= 330 and y <= 335) and 195 or 0 end)
    local ui = pdf{ getPanelFromPage = function() return { x = 120, y = 160, w = 240, h = 240 } end }
    local view = PageCapture.open(ui)
    drawings = {}
    TestRunner:assertEqual(round(view:find(0.5, 0.4).frame), "0.159 0.194 0.608 0.506")
    TestRunner:assertEqual(round(view:find(0.4, 0.3).frame), "0.159 0.194 0.608 0.506")
    -- (its numbers are 6 pixels high: too small for the spaces between words, so
    -- those are looked for in a picture twice as large)
    TestRunner:assertEqual(table.concat(drawings, " ") .. " of page " .. drawn.page, "600x800 1200x1600 of page 7", "once for all touches")
    TestRunner:assertEqual(alive, before + 1, "the larger one is gone again")
    view:free()
    TestRunner:assertEqual(alive, before, "nothing of it is left")
    -- one it does not find: its box alone, 200 by 70
    looksLike(function(x, y) return x >= 120 and x <= 320 and y >= 300 and y <= 370 and (x == 120 or x == 320 or y == 300 or y == 370) and 195 or 0 end)
    ui = pdf{ getPageBlock = function() return { x0 = 0, y0 = 0.3, x1 = 0.5, y1 = 0.35 } end }
    view = PageCapture.open(ui)
    drawings = {}
    TestRunner:assertEqual(round(view:find(0.4, 0.42).frame), "0.192 0.369 0.543 0.470")
    view:free()
    view:free()
    TestRunner:assertEqual(table.concat(drawings, " "), "600x800")
    TestRunner:assertEqual(alive, before)
    looksLike(nil)
    TestRunner:assertEqual(round(PageCapture.open(ui):find(0.4, 0.33).frame), "0.000 0.294 0.508 0.356", "a page that cannot be looked at")
    TestRunner:assertEqual(alive, before)
end)

local function kinds(found)
    local list = {}
    for i, choice in ipairs(found.choices) do list[i] = tostring(choice.unit) .. (choice == found and "*" or "") end
    return table.concat(list, " ")
end

TestRunner:test("a tap on a word finds it, and offers its line and its paragraph", function()
    local before = alive
    local rows = printed()
    local view = PageCapture.open(pdf())
    drawings = {}
    local found = view:find(middle(rows[2][3]))
    TestRunner:assertEqual(kinds(found), "word* line paragraph")
    TestRunner:assertTrue(closely(found.frame, rows[2][3]), round(found.frame))
    TestRunner:assertEqual(found.words .. " " .. found.choices[2].words .. " " .. found.choices[3].words, "1 9 " .. 8 + 9 + 9 + 3)
    TestRunner:assertTrue(found.choices[2].choices == found.choices, "each of them knows the others")
    -- what would be the same as the one before is left out
    TestRunner:assertEqual(kinds(view:find(middle(rows[8][1]))), "word*", "a word alone in its line")
    TestRunner:assertEqual(kinds(view:find(middle(rows[10][1]))), "word* line", "a line that is its paragraph")
    TestRunner:assertEqual(view:find(0.9, 0.82), nil, "nothing there")
    TestRunner:assertEqual(table.concat(drawings, " "), "600x800", "the page is looked at once")
    view:free()
    TestRunner:assertEqual(alive, before)
    looksLike(nil)
end)

TestRunner:test("a word of a sentence is itself, a label is more likely the drawing it belongs to", function()
    local rows = printed()
    local ui = pdf{ getPanelFromPage = function() return plot end }
    local view = PageCapture.open(ui)
    -- (the label stands under the plot, whose labels go with it)
    local found = view:find(middle(rows[9][1]))
    TestRunner:assertEqual(kinds(found), "word line figure*")
    TestRunner:assertTrue(found.frame.y0 * 800 < plot.y and found.frame.y1 * 800 > rows[9][1].b, round(found.frame))
    TestRunner:assertEqual(kinds(view:find(0.4, 0.65)), "figure*", "in the plot there is no word")
    -- a table all over the page, and running text in it
    ui.document.getPanelFromPage = function() return { x = 40, y = 40, w = 520, h = 400 } end
    view = PageCapture.open(ui)
    TestRunner:assertEqual(kinds(view:find(middle(rows[2][3]))), "word* line paragraph figure")
    -- a comic's panel is what a tap means there, whatever is written in it
    ui.highlight = { panel_zoom_enabled = true }
    view = PageCapture.open(ui)
    TestRunner:assertEqual(kinds(view:find(middle(rows[2][3]))), "word line paragraph figure*")
    looksLike(nil)
end)

TestRunner:test("a sign of a formula is most likely touched for all of it, and its lines go along with a box around it", function()
    local before = alive
    local page = PrintPage.new(600, 800)
    local text = page:paragraph(60, 60, { { 3, 5, 2, 7, 4, 6, 5, 4 }, { 4, 6, 3, 5, 2, 8, 3, 6, 4 }, { 6, 3, 4 } }, { indent = 24 })
    local left = page:line(200, 193, { 2 })[1]
    page:equals(224, 193)
    local over = page:line(254, 178, { 3, 2 })
    page:fill(248, 199, 308, 200)
    page:line(266, 206, { 3 })
    page:paragraph(60, 250, { { 4, 6, 3, 5, 2, 8, 3, 6, 4 }, { 5, 2, 7, 3, 6, 4, 4, 5, 3 }, { 3, 5, 4 } })
    looksLike(page.at)
    local ui = pdf()
    local view = PageCapture.open(ui)
    for _idx, at in ipairs({ left, over[1], over[2] }) do
        local found = view:find(middle(at))
        TestRunner:assertEqual(kinds(found), "word formula*")
        TestRunner:assertEqual(found.words, nil, "it is no words: no dictionary takes it")
        local f = found.frame
        TestRunner:assertTrue(f.x0 * 600 < 200 and f.x1 * 600 > 308 and f.y0 * 800 < over[2].t and f.y1 * 800 > 217, round(f))
    end
    TestRunner:assertEqual(kinds(view:find(middle(text[2][3]))), "word* line paragraph")
    local pick = PageCapture.take(view, view:find(middle(left)))
    pick.bb:free()
    TestRunner:assertEqual(tostring(pick.record.unit) .. " " .. tostring(pick.record.words) .. " " .. tostring(pick.record.lines), "formula nil nil")
    local lines = pick.around(2, 2)
    TestRunner:assertEqual(lines.unit .. " " .. tostring(lines.words) .. " " .. lines.lines, "formula nil 1")
    TestRunner:assertTrue(lines.id ~= pick.record.id and lines.w / lines.h < pick.record.w / pick.record.h, lines.w .. "x" .. lines.h)
    -- in a drawing it is one of the drawing's labels
    ui.document.getPanelFromPage = function() return { x = 150, y = 150, w = 250, h = 90 } end
    TestRunner:assertEqual(kinds(view:find(middle(left))):match("figure%*"), "figure*")
    -- tall brackets, or the bars of its fractions, look drawn: what covers them is the formula
    ui.document.getPanelFromPage = function() return { x = 196, y = 174, w = 118, h = 48 } end
    TestRunner:assertEqual(kinds(view:find(middle(left))), "word formula*")
    TestRunner:assertEqual(kinds(view:find(278 / 600, 199.5 / 800)):match("formula%*"), "formula*", "a finger on the bar of the fraction")
    view:free()
    TestRunner:assertEqual(alive, before, "nothing of it is left")
    looksLike(nil)
end)

TestRunner:test("where no word can be read the block of text is found, as KOReader finds it", function()
    looksLike(function() return 0 end)
    local view = PageCapture.open(pdf{ getPageBlock = function() return { x0 = 0.1, y0 = 0.2, x1 = 0.9, y1 = 0.6 } end })
    local found = view:find(0.5, 0.4)
    TestRunner:assertEqual(kinds(found) .. " " .. round(found.frame), "nil* 0.092 0.194 0.908 0.606")
    TestRunner:assertEqual(found.words, nil)
    looksLike(nil)
end)

TestRunner:test("small print is read in a larger picture of the page, which is gone again", function()
    -- letters of 6 pixels on a page 800 high
    local small = PrintPage.new(600, 800)
    for y = 100, 300, 14 do
        for x = 60, 500, 4 do if x % 7 > 1 then small:fill(x, y, x + 1, y + 5) end end
    end
    local asked = {}
    local PageWords = require("koassistant.ui.page_words")
    local read = PageWords.read
    PageWords.read = function(ink, opts)
        asked[#asked + 1] = ink.w .. "x" .. ink.h .. " least " .. tostring(opts.least)
        return read(ink, opts)
    end
    looksLike(small.at)
    local before = alive
    local view = PageCapture.open(pdf())
    drawings = {}
    view:find(0.5, 0.2)
    view:find(0.5, 0.3)
    TestRunner:assertEqual(table.concat(drawings, " "), "600x800 1200x1600")
    TestRunner:assertEqual(table.concat(asked, ", "), "600x800 least 11, 1200x1600 least nil")
    TestRunner:assertEqual(alive, before + 1)
    view:free()
    TestRunner:assertEqual(alive, before)
    -- a page that cannot be read costs no second try, and is no reason to fail
    PageWords.read = function() asked = asked + 1 error("a strange page") end
    asked = 0
    view = PageCapture.open(pdf{ getPageBlock = function() return { x0 = 0.1, y0 = 0.1, x1 = 0.9, y1 = 0.4 } end })
    local found, word = view:find(0.5, 0.2), view:wordAt(0.5, 0.2)
    local fitted = view:fitted({ x0 = 0.1, y0 = 0.2, x1 = 0.4, y1 = 0.3 })
    PageWords.read = read
    TestRunner:assertEqual(kinds(found) .. " " .. round(found.frame), "nil* 0.092 0.094 0.908 0.406", "the block, as KOReader finds it")
    TestRunner:assertEqual(word, nil)
    TestRunner:assertEqual(asked, 1)
    TestRunner:assertEqual(round(fitted.frame), "0.100 0.200 0.400 0.300")
    view:free()
    looksLike(nil)
end)

TestRunner:test("a book in a script read from the right says so: Hebrew letters stand alone like any other", function()
    local PageWords = require("koassistant.ui.page_words")
    local read, said = PageWords.read, nil
    PageWords.read = function(ink, opts) said = tostring(opts.rtl) return read(ink, opts) end
    printed()
    for language, want in pairs({ he = "true", ["he-IL"] = "true", HE = "true", en = "nil", [""] = "nil" }) do
        local ui = pdf()
        ui.doc_props = { language = language ~= "" and language or nil }
        PageCapture.open(ui):wordAt(0.5, 0.2)
        TestRunner:assertEqual(said, want, language)
    end
    PageWords.read = read
    looksLike(nil)
end)

TestRunner:test("from one word to another, and a frame drawn by hand goes to whole words", function()
    local rows = printed()
    local view = PageCapture.open(pdf())
    local a, b = view:wordAt(middle(rows[2][8])), view:wordAt(middle(rows[3][2]))
    local pick = view:between(a, b)
    TestRunner:assertEqual(tostring(pick.unit) .. " " .. pick.words .. " " .. #pick.boxes, "nil 4 2")
    TestRunner:assertEqual(view:between(a, a).unit, "word")
    -- from the middle of 2.2 to the middle of 2.4
    local x0, y0 = middle(rows[2][2])
    local x1 = middle(rows[2][4])
    pick = view:fitted({ x0 = x0 - 0.01, y0 = y0 - 0.01, x1 = x1 + 0.01, y1 = y0 + 0.01 })
    TestRunner:assertEqual(pick.words .. " " .. tostring(pick.unit), "3 nil")
    pick = view:fitted({ x0 = x0 - 0.02, y0 = y0 - 0.01, x1 = x0 + 0.02, y1 = y0 + 0.01 })
    TestRunner:assertEqual(pick.words .. " " .. pick.unit, "1 word")
    TestRunner:assertTrue(closely(pick.frame, rows[2][2]), round(pick.frame))
    -- a frame around the plot is no mere words, whatever is written under it
    pick = view:fitted({ x0 = 0.18, y0 = 0.53, x1 = 0.62, y1 = 0.79 })
    TestRunner:assertEqual(tostring(pick.words) .. " " .. tostring(pick.around), "nil nil")
    looksLike(nil)
end)

TestRunner:test("what a first touch would wait for is worked out before it, a step at a time", function()
    printed()
    local view = PageCapture.open(pdf())
    drawings = {}
    TestRunner:assertTrue(view:ahead(), "the picture that is looked at")
    TestRunner:assertEqual(#drawings, 1)
    TestRunner:assertFalse(view:ahead(), "and its words: nothing more to do")
    local PageWords = require("koassistant.ui.page_words")
    local read = PageWords.read
    PageWords.read = function() error("read again") end
    local word = view:wordAt(0.2, 0.082)
    PageWords.read = read
    TestRunner:assertTrue(word ~= nil)
    TestRunner:assertEqual(#drawings, 1)
    -- a picture opened as a book has nothing to find
    local picture_file = pdf()
    picture_file.document.is_pic = true
    TestRunner:assertFalse(PageCapture.open(picture_file):ahead())
    TestRunner:assertEqual(#drawings, 1)
    view:free()
    looksLike(nil)
end)

TestRunner:test("the words of a flowing book are read as the screen shows them, under KOReader's line", function()
    local before = alive
    local page = PrintPage.new(1000, 1360)
    local rows = page:paragraph(60, 200, { { 4, 6, 3, 5, 2, 8 }, { 5, 2, 7, 3, 6, 4 }, { 3, 4 } })
    looksLike(page.at)
    local ui = epub()
    ui.document._document.getImageDataFromPosition = function() return nil end
    local view = PageCapture.open(ui)
    local b = rows[2][3]
    local found = view:find((b.l + b.r) / 2000, (b.t + b.b) / 2 / 1360)
    TestRunner:assertEqual(kinds(found), "word* line paragraph")
    TestRunner:assertTrue(math.abs(found.boxes[1].x0 * 1000 - b.l) < 1.1 and math.abs(found.boxes[1].y0 * 1360 - b.t) < 1.1, round(found.boxes[1]))
    local cut = ui.document.last
    TestRunner:assertEqual(cut.w .. "x" .. cut.h, "1000x1400", "drawn with the line")
    view:free()
    TestRunner:assertEqual(alive, before)
    -- drawn by a page that fails: no words, and nothing leaks
    ui.document._document.drawCurrentPage = function() error("no page") end
    view = PageCapture.open(ui)
    TestRunner:assertEqual(view:find(0.5, 0.5), nil)
    TestRunner:assertEqual(alive, before)
    looksLike(nil)
end)

TestRunner:test("a comic's panel is KOReader's: by its switch for panels, or by the kind of file", function()
    local PageInk = require("koassistant.ui.page_ink")
    local find, comic = PageInk.find, nil
    Buffer.getPixelP = function() return setmetatable({}, { __index = function() return { a = 255 } end }) end
    PageInk.find = function(_x, _y, _ink, asked) comic = asked.comic return asked.panel end
    local ui = pdf{ getPanelFromPage = function() return { x = 120, y = 160, w = 240, h = 240 } end }
    for _idx, case in ipairs({ { "/b/paper.pdf", false, false }, { "/b/strip.pdf", true, true }, { "/b/Strip.CBR", false, true }, { "/b/strip.cbz", nil, true } }) do
        ui.document.file, ui.highlight = case[1], case[2] ~= nil and { panel_zoom_enabled = case[2] } or nil
        local view = PageCapture.open(ui)
        TestRunner:assertEqual(round(view:find(0.5, 0.4).frame), "0.192 0.194 0.608 0.506")
        TestRunner:assertEqual(comic, case[3], case[1])
        view:free()
    end
    PageInk.find, Buffer.getPixelP = find, nil
end)

TestRunner:test("a touch in the gap beside a line finds the line", function()
    local asked = {}
    local ui = pdf{ getPageBlock = function(_self, _page, _x, y)
        asked[#asked + 1] = string.format("%.2f", y)
        if y > 0.505 then return { x0 = 0.1, y0 = 0.506, x1 = 0.9, y1 = 0.53 } end
    end }
    TestRunner:assertEqual(round(PageCapture.open(ui):find(0.5, 0.5).frame), "0.092 0.500 0.908 0.536")
    TestRunner:assertEqual(asked[1] .. " " .. asked[2], "0.50 0.51", "the nearest first")
end)

TestRunner:test("a block is as wide as its widest line, whichever line was touched", function()
    -- as KOReader answers: the block's height, the width of the line asked for
    local ui = pdf{ getPageBlock = function(_self, _page, x, y)
        if y >= 0.2 and y < 0.26 then
            local right = y < 0.24 and 0.9 or 0.4     -- a paragraph's short last line
            return x <= right and { x0 = 0.1, y0 = 0.2, x1 = right, y1 = 0.26 } or nil
        elseif y >= 0.26 and y < 0.3 then             -- the next thing, right under it
            return { x0 = 0.05, y0 = 0.26, x1 = 0.95, y1 = 0.3 }
        end
    end }
    local view = PageCapture.open(ui)
    TestRunner:assertEqual(round(view:find(0.2, 0.25).frame), "0.092 0.194 0.908 0.266", "touched on the short line")
    TestRunner:assertEqual(round(view:find(0.8, 0.21).frame), "0.092 0.194 0.908 0.266", "touched past its end")
end)

TestRunner:test("a KOReader or a document without the finders finds nothing, and says nothing", function()
    TestRunner:assertEqual(PageCapture.open(pdf()):find(0.5, 0.5), nil)
    local ui = pdf{ getPanelFromPage = function() error("broken page") end, getPageBlock = function() error("broken page") end }
    TestRunner:assertEqual(PageCapture.open(ui):find(0.5, 0.5), nil)
end)

TestRunner:test("a tap in a flowing book finds a picture; a JPEG comes as the file has it", function()
    local at, data = nil, nil
    local ui = epub()
    ui.document._document.getImageDataFromPosition = function(_self, x, y) at = x .. "," .. y return data, data and #data end
    local view = PageCapture.open(ui)
    TestRunner:assertEqual(view:find(0.5, 0.5), nil, "text")
    TestRunner:assertEqual(at, "500.0,720.0", "asked on the screen, under KOReader's line")
    data = "\255\216 a jpeg"
    local found = view:find(0.5, 0.5)
    TestRunner:assertEqual(found.raw, data)
    TestRunner:assertEqual(found.item:getWidth(), #data)
    found.item:free()
    data = "\137PNG picture"
    found = view:find(0.5, 0.5)
    TestRunner:assertEqual(found.raw, nil, "any other format is written anew")
    found.item:free()
end)

--------------------------------------------------------------------------------
print("\n  [the picture that goes out]")

TestRunner:test("a page goes as large as the size box, a part up to four times the file's points", function()
    local function size(w, h, zoom)
        local z = PageCapture.fit(w, h, zoom or PageCapture.MAX_ZOOM)
        return string.format("%.0fx%.0f", w * z, h * z)
    end
    TestRunner:assertEqual(size(600, 800), "1072x1429", "an upright page")
    TestRunner:assertEqual(size(800, 600), "1429x1072", "a sideways one")
    TestRunner:assertEqual(size(200, 100), "800x400", "a part: four times")
    TestRunner:assertEqual(size(300, 10), "1448x48", "a line: as long as the box allows")
    TestRunner:assertEqual(size(40, 10), "224x56", "a word: tall enough to be taken")
    TestRunner:assertEqual(size(400, 300, 1), "400x300", "a picture of the book is never blown up")
    TestRunner:assertEqual(size(4000, 3000, 1), "1429x1072", "and a large one comes down")
    TestRunner:assertEqual(size(20, 10, 1), "112x56", "a tiny one goes up to what a model takes")
end)

TestRunner:test("a part of a page is drawn from the file, in colour, on every KOReader", function()
    local ui = pdf()
    local view = PageCapture.open(ui)
    local pick = PageCapture.take(view, { frame = { x0 = 0.1, y0 = 0.25, x1 = 0.6, y1 = 0.5 } })
    TestRunner:assertEqual(pick.record.kind .. " " .. pick.record.page .. " " .. pick.record.w .. "x" .. pick.record.h, "area 7 1200x800")
    TestRunner:assertEqual(pick.page, 7, "with the document's own number of its page")
    TestRunner:assertEqual(string.format("%d %d,%d %dx%d zoom %g", drawn.page, drawn.rect.x, drawn.rect.y, drawn.rect.w, drawn.rect.h, drawn.zoom),
        "7 240,800 1200x800 zoom 4")
    TestRunner:assertEqual(drawn.rect.scaled_rect.x, 240, "the newer KOReader is told that the part is measured already")
    TestRunner:assertTrue(drawn.colour, "in colour, on a grey reader too")
    TestRunner:assertEqual(ui.document.render_color, false, "and the document is as it was")
    TestRunner:assertEqual(ui.document.colour_was[1] == true and ui.document.colour_was[2], false)
    TestRunner:assertEqual(drawn.last, 1.0, "the argument after gamma: the saturation (or a hint)")
    -- the page is KOReader's: ours is a copy
    TestRunner:assertEqual(pick.bb.did[2][1], "blitFrom")
    pick.bb:free()
    -- an older KOReader: another last argument, and the whole page to cut from
    renderer.newer, renderer.whole = false, true
    pick = PageCapture.take(PageCapture.open(pdf()), { frame = { x0 = 0.1, y0 = 0.25, x1 = 0.6, y1 = 0.5 } })
    renderer.newer, renderer.whole = true, false
    TestRunner:assertEqual(drawn.last, 0, "the drawing mode: as it is")
    local cut = pick.bb.did[2]
    TestRunner:assertEqual(table.concat({ cut[5], cut[6], cut[7], cut[8] }, " "), "240 800 1200 800", "the part cut out of it")
    pick.bb:free()
end)

-- What KOReader's DjVu engine is told: a part begins where the drawing context
-- says, whatever place the call names (djvu.c, drawPage)
local context
standIn("ffi/drawcontext", { new = function()
    return {
        setZoom = function(self, zoom) self.zoom = zoom end, setGamma = function(self, gamma) self.gamma = gamma end,
        setOffset = function(self, x, y) self.x, self.y = x, y end,
    }
end })

TestRunner:test("a part of a DjVu is that part, with the file's own greys and never larger than its pixels", function()
    local closed = 0
    local ui = pdf{ is_djvu = true, getNativePageDimensions = function() return { w = 2400, h = 3200 } end }
    ui.document._document.openPage = function(_self, page)
        return {
            draw = function(_page, dc, bb, _x, _y, mode)
                context = { page = page, zoom = dc.zoom, gamma = dc.gamma, x = dc.x, y = dc.y, bb = bb, mode = mode, colour = ui.document.render_color }
            end,
            close = function() closed = closed + 1 end,
        }
    end
    drawn = nil
    local view = PageCapture.open(ui)
    TestRunner:assertEqual(view.finds, "part")
    local pick = PageCapture.take(view, { frame = { x0 = 0.1, y0 = 0.25, x1 = 0.35, y1 = 0.35 } })
    TestRunner:assertEqual(pick.record.w .. "x" .. pick.record.h .. " zoom " .. context.zoom, "600x320 zoom 1", "its measure is pixels")
    TestRunner:assertEqual(context.page .. ": " .. context.x .. "," .. context.y, "7: -240,-800", "where the part begins")
    TestRunner:assertEqual(context.gamma .. " " .. context.mode, "2.0 0", "KOReader's 1 draws every grey of a DjVu lighter")
    TestRunner:assertTrue(context.colour, "in colour, on a grey reader too")
    TestRunner:assertEqual(context.bb:getType(), BB.TYPE_BBRGB24)
    TestRunner:assertEqual(ui.document.render_color, false, "and the document is as it was")
    TestRunner:assertEqual(drawn, nil, "not by KOReader's own way, which would draw the upper left corner")
    pick.bb:free()
    pick = PageCapture.take(view, { frame = Frame.whole() })
    TestRunner:assertEqual(pick.record.w .. "x" .. pick.record.h .. " " .. pick.record.kind, "1072x1430 page")
    pick.bb:free()
    -- the page on the picking screen: grey on a grey reader
    local shown_page = view:draw(500, 500)
    TestRunner:assertEqual(shown_page:getType() .. " " .. shown_page:getWidth() .. "x" .. shown_page:getHeight(), BB.TYPE_BB8 .. " 375x500")
    shown_page:free()
    TestRunner:assertEqual(closed, 3, "every page opened is closed")
end)

TestRunner:test("a part of a picture file is cut from the picture: KOReader's engine would squeeze all of it in", function()
    drawn = nil
    local before, closed = alive, 0
    local frame
    local ui = pdf{ is_pic = true, getNativePageDimensions = function() return { w = 800, h = 600 } end }
    ui.document._document.openPage = function(_self, page)
        frame = BB.new(800, 600, BB.TYPE_BBRGB32)
        return { page = page, image_bb = frame, close = function() closed = closed + 1 frame:free() end }
    end
    local view = PageCapture.open(ui)
    TestRunner:assertEqual(view.finds, nil, "a touch finds nothing on it")
    local pick = PageCapture.take(view, { frame = { x0 = 0.5, y0 = 0, x1 = 1, y1 = 0.5 } })
    TestRunner:assertEqual(pick.record.w .. "x" .. pick.record.h .. " " .. pick.record.kind, "400x300 area", "in its own pixels")
    TestRunner:assertEqual(drawn, nil, "nothing is drawn by the engine")
    local paper = pick.bb.did[1][2]
    TestRunner:assertEqual(paper.did[1][1] .. " " .. paper.did[1][2] .. ", " .. paper.did[2][1], "fill white, alphablitFrom", "what is see-through is white")
    local cut = paper.did[2][2]
    TestRunner:assertEqual(table.concat({ cut.did[1][1], cut.did[1][5], cut.did[1][6], cut.did[1][7], cut.did[1][8] }, " "), "blitFrom 400 0 400 300")
    TestRunner:assertEqual(closed, 1, "the frame of a GIF is KOReader's to free")
    pick.bb:free()
    TestRunner:assertEqual(alive, before, "nothing leaks")
    -- a picture that cannot be read is no picture
    ui.document._document.openPage = function() error("no more frames") end
    local none, err = PageCapture.take(view, { frame = Frame.whole() })
    TestRunner:assertEqual(tostring(none) .. " " .. err, "nil draw")
end)

-- What was painted on a picture: { x, y, w, h, color }, .. by the name of the call
local function painted(bb, name)
    local list = {}
    for _idx, d in ipairs(bb.did) do if d[1] == name then list[#list + 1] = { d[2], d[3], d[4], d[5], color = d[6] } end end
    return list
end

TestRunner:test("a word goes out large enough for every model, and says that it is one", function()
    local rows = printed()
    local view = PageCapture.open(pdf())
    local pick = PageCapture.take(view, view:find(middle(rows[2][4])))
    local r = pick.record
    TestRunner:assertEqual(r.kind .. " " .. r.unit .. " " .. r.words .. " " .. tostring(r.lines), "area word 1 nil")
    TestRunner:assertTrue(r.h >= PageCapture.SMALLEST and r.w > r.h, r.w .. "x" .. r.h)
    TestRunner:assertEqual(pick.place.page, 7)
    pick.bb:free()
    pick = PageCapture.take(view, { frame = { x0 = 0.2, y0 = 0.55, x1 = 0.6, y1 = 0.75 }, unit = "figure" })
    TestRunner:assertEqual(pick.record.unit .. " " .. tostring(pick.record.words) .. " " .. tostring(pick.around), "figure nil nil")
    pick.bb:free()
    looksLike(nil)
end)

TestRunner:test("somebody else's words in a picture go under the paper beside them", function()
    local rows = printed()
    local view = PageCapture.open(pdf())
    -- a passage from a line's end to the next one's second word: most of both lines is not in it
    local what = view:between(view:wordAt(middle(rows[2][8])), view:wordAt(middle(rows[3][2])))
    local pick = PageCapture.take(view, what)
    local over = painted(pick.bb, "paintRectRGB32")
    TestRunner:assertTrue(#what.out >= 12, #what.out .. " words are out")
    TestRunner:assertEqual(#over, #what.out)
    for _idx, o in ipairs(over) do
        TestRunner:assertTrue(o[1] >= 0 and o[2] >= 0 and o[1] + o[3] <= pick.bb.w and o[2] + o[4] <= pick.bb.h, "inside the picture")
        TestRunner:assertEqual(o.color.at, (o[1] + o[3] - 1) .. "," .. (o[2] + o[4] - 1), "its lightest corner is the paper")
    end
    TestRunner:assertEqual(#painted(pick.bb, "paintRect"), 0)
    pick.bb:free()
    -- a KOReader from before 2024.11 paints greys alone
    local paint = Buffer.paintRectRGB32
    Buffer.paintRectRGB32 = nil
    pick = PageCapture.take(view, what)
    Buffer.paintRectRGB32 = paint
    over = painted(pick.bb, "paintRect")
    TestRunner:assertEqual(#over .. " " .. type(over[1].color.a), #what.out .. " number")
    pick.bb:free()
    looksLike(nil)
end)

TestRunner:test("a word's lines are a picture of their own, with a box around the word", function()
    local before = alive
    local rows = printed()
    local ui = pdf()
    local view = PageCapture.open(ui)
    local paint, red = Buffer.paintRectRGB32, {}
    Buffer.paintRectRGB32 = function(self, x, y, w, h, color)
        if color.r then red[#red + 1] = { x, y, w, h, bb = self } end
        return paint(self, x, y, w, h, color)
    end
    local pick = PageCapture.take(view, view:find(middle(rows[2][4])))
    pick.bb:free()
    TestRunner:assertEqual(#red, 0, "the word alone has none")
    local lines = pick.around(1, 1)
    TestRunner:assertEqual(lines.unit .. " " .. lines.words .. " " .. lines.lines .. " " .. lines.kind, "word 1 1 area")
    TestRunner:assertTrue(lines.id ~= pick.record.id and lines.h > pick.record.h and lines.w > 4 * pick.record.w, lines.w .. "x" .. lines.h)
    TestRunner:assertEqual(#red, 4, "its four sides")
    for _idx, side in ipairs(red) do
        TestRunner:assertTrue(side[1] > 0 and side[2] > 0 and side[1] + side[3] < lines.w and side[2] + side[4] < lines.h, table.concat(side, " "))
        TestRunner:assertTrue(math.min(side[3], side[4]) >= 2, "seen on a small screen too")
    end
    -- a passage over two lines: a box for each
    red = {}
    pick = PageCapture.take(view, view:between(view:wordAt(middle(rows[2][8])), view:wordAt(middle(rows[3][2]))))
    pick.bb:free()
    lines = pick.around(1, 1)
    TestRunner:assertEqual(#red .. " " .. lines.lines .. " " .. lines.words, "8 2 4")
    -- a word with nothing around it, and a page that is gone
    pick = PageCapture.take(view, view:find(middle(rows[8][1])))
    pick.bb:free()
    TestRunner:assertEqual(pick.around(2, 2), nil)
    pick = PageCapture.take(view, view:find(middle(rows[2][4])))
    pick.bb:free()
    ui.document = pdf().document
    TestRunner:assertEqual(pick.around(1, 1), nil, "another book is open by now")
    Buffer.paintRectRGB32 = paint
    view:free()
    TestRunner:assertEqual(alive, before, "nothing of it is left")
    looksLike(nil)
end)

TestRunner:test("the lines around a word of a flowing book can be had while the same piece of it is on the screen", function()
    local page = PrintPage.new(1000, 1360)
    local rows = page:paragraph(60, 200, { { 4, 6, 3, 5, 2, 8 }, { 5, 2, 7, 3, 6, 4 }, { 3, 4 } })
    looksLike(page.at)
    local ui = epub()
    ui.document._document.getImageDataFromPosition = function() return nil end
    local b, pos = rows[2][3], 5000
    ui.document.getCurrentPos = function() return pos end
    local view = PageCapture.open(ui)
    local pick = PageCapture.take(view, view:find((b.l + b.r) / 2000, (b.t + b.b) / 2 / 1360))
    pick.bb:free()
    TestRunner:assertEqual(pick.around(1, 1).unit, "word")
    pos = 6000
    TestRunner:assertEqual(pick.around(1, 1), nil, "the reader has turned the page")
    pos = 5000
    screen.w = 1200
    TestRunner:assertEqual(pick.around(1, 1), nil, "or the screen")
    screen.w = 1000
    TestRunner:assertTrue(pick.around(1, 1) ~= nil)
    looksLike(nil)
end)

TestRunner:test("the whole page says so, by a hair too", function()
    local view = PageCapture.open(pdf())
    local pick = PageCapture.take(view, { frame = Frame.whole() })
    TestRunner:assertEqual(pick.record.kind .. " " .. pick.record.w .. "x" .. pick.record.h, "page 1072x1430")
    pick.bb:free()
    pick = PageCapture.take(view, { frame = { x0 = 0.004, y0 = 0.004, x1 = 0.996, y1 = 1 } })
    TestRunner:assertEqual(pick.record.kind, "page")
    pick.bb:free()
end)

TestRunner:test("a clean page goes as a PNG, a photograph as a JPEG, and no file stays", function()
    local view = PageCapture.open(pdf())
    local what = { frame = Frame.whole() }
    local function sent(png, jpg)
        encoded.png, encoded.jpg = png, jpg
        local pick, err = PageCapture.take(view, what)
        encoded.png, encoded.jpg = 5000, 3000
        if not pick then return "none: " .. tostring(err) end
        pick.bb:free()
        local size = #Pictures.get(pick.record)
        return pick.record.mime .. " " .. size
    end
    TestRunner:assertEqual(sent(5000, 3000), "image/png 5000", "small enough: letters stay sharp")
    TestRunner:assertEqual(sent(900000, 300000), "image/jpeg 300000")
    TestRunner:assertEqual(sent(300000, 400000), "image/png 300000", "a JPEG that is larger is no help")
    TestRunner:assertEqual(sent(nil, 4000), "image/jpeg 4000", "one encoder that fails leaves the other")
    TestRunner:assertEqual(sent(nil, nil), "none: draw")
    TestRunner:assertEqual(sent(4 * 1000 * 1000, 3500 * 1000), "none: too_large")
    TestRunner:assertEqual(files(), "", "nothing is left on disk")
end)

TestRunner:test("a page that cannot be drawn is no picture, and nothing leaks", function()
    local ui = pdf()
    renderer.fails = true
    local before = alive
    local pick, err = PageCapture.take(PageCapture.open(ui), { frame = Frame.whole() })
    TestRunner:assertEqual(PageCapture.open(ui):draw(500, 500), nil)
    renderer.fails = nil
    TestRunner:assertEqual(pick, nil)
    TestRunner:assertEqual(err, "draw")
    TestRunner:assertEqual(ui.document.render_color, false, "the document is as it was")
    TestRunner:assertEqual(alive, before)
end)

TestRunner:test("a flowing page is drawn once more for the picture: in colour, not turned over for the night", function()
    local ui = epub()
    local before = alive
    local pick = PageCapture.take(PageCapture.open(ui), { frame = { x0 = 0.1, y0 = 0.5, x1 = 0.6, y1 = 0.75 } })
    TestRunner:assertEqual(pick.record.w .. "x" .. pick.record.h .. " " .. pick.record.kind, "500x340 area", "as large as on the screen")
    local call = ui.document.last.did[1]
    TestRunner:assertEqual(tostring(call[2]) .. " " .. tostring(call[3]) .. " " .. tostring(call[4]) .. " " .. tostring(call[5]), "true false true false")
    TestRunner:assertEqual(table.concat({ pick.bb.did[1][5], pick.bb.did[1][6] }, ","), "100,720", "cut under KOReader's line")
    pick.bb:free()
    TestRunner:assertEqual(alive, before, "nothing leaks")
end)

-- What an answer shown beside the part goes by (SelectionMark.boxes; B1035)
TestRunner:test("where the picked part stands goes with the picture: on the page of the file, or on the screen", function()
    local function said(place)
        return place and string.format("page %d: %d,%d %dx%d", place.page, place.rect.x, place.rect.y, place.rect.w, place.rect.h) or "nowhere"
    end
    local pick = PageCapture.take(PageCapture.open(pdf()), { frame = { x0 = 0.1, y0 = 0.25, x1 = 0.6, y1 = 0.5 } })
    TestRunner:assertEqual(said(pick.place), "page 7: 60,200 300x200", "in the page's own measure")
    TestRunner:assertEqual(pick.place.pos, nil)
    pick.bb:free()
    -- a whole page is beside nothing
    pick = PageCapture.take(PageCapture.open(pdf()), { frame = Frame.whole() })
    TestRunner:assertEqual(pick.place, nil)
    pick.bb:free()
    -- a flowing page: the screen it was picked on, and which piece of the book that showed
    pick = PageCapture.take(PageCapture.open(epub()), { frame = { x0 = 0.1, y0 = 0.5, x1 = 0.6, y1 = 0.75 } })
    TestRunner:assertEqual(said(pick.place), "page 12: 100,720 500x340", "under KOReader's line")
    TestRunner:assertEqual(pick.place.pos .. " " .. pick.place.screen_w .. "x" .. pick.place.screen_h, "5000 1000x1400")
    pick.bb:free()
    -- a picture of the book: where crengine says it stands
    local ui = epub()
    local engine, asked = ui.document._document, nil
    engine.getImageDataFromPosition = function() return "\255\216 a jpeg", 9 end
    engine.getTextFromPositions = function(_self, x0, y0, x1, y1, draw, drawing, images)
        asked = table.concat({ x0, y0, x1, y1, tostring(draw), tostring(drawing), tostring(images) }, " ")
        return { pos0 = "/body/img.0", pos1 = "/body/img.1" }
    end
    local boxes = { { x0 = 0, y0 = 10, x1 = 40, y1 = 20 }, { x0 = 300, y0 = 600, x1 = 700, y1 = 900 } }
    engine.getWordBoxesFromPositions = function(_self, pos0, pos1, segments, images)
        asked = asked .. " | " .. pos0 .. " " .. pos1 .. " " .. tostring(segments) .. " " .. tostring(images)
        return boxes
    end
    local view = PageCapture.open(ui)
    pick = PageCapture.take(view, view:find(0.5, 0.5))
    TestRunner:assertEqual(asked, "500.0 720.0 500.0 720.0 false false true | /body/img.0 /body/img.1 true true",
        "asked without drawing a selection")
    TestRunner:assertEqual(said(pick.place), "page 12: 300,600 400x300", "the one that holds the touch")
    pick.bb:free()
    boxes = { { x0 = 0, y0 = 10, x1 = 40, y1 = 20 }, { x0 = 50, y0 = 10, x1 = 90, y1 = 20 } }
    pick = PageCapture.take(view, view:find(0.5, 0.5))
    TestRunner:assertEqual(pick.place, nil, "none of several does: not known")
    pick.bb:free()
    -- an older KOReader knows no pictures there: the picture is taken all the same
    engine.getTextFromPositions = function() return nil end
    pick = PageCapture.take(view, view:find(0.5, 0.5))
    TestRunner:assertEqual(pick.record.kind .. " " .. said(pick.place), "item nowhere")
    pick.bb:free()
    engine.getTextFromPositions = function() error("an older engine") end
    pick = PageCapture.take(view, view:find(0.5, 0.5))
    TestRunner:assertEqual(pick.record.kind .. " " .. said(pick.place), "item nowhere")
    pick.bb:free()
end)

-- What a highlight of it is made from (B1101): two places and the boxes that are drawn, in
-- the page's own measure, as KOReader keeps a selection
TestRunner:test("what was picked is a passage too: the words where they were marked, a figure as its frame", function()
    local rows = printed()
    local view = PageCapture.open(pdf())
    local function passage(what)
        local pick = PageCapture.take(view, what)
        pick.bb:free()
        return pick.passage, pick
    end
    local function near(a, b) return math.abs(a - b) < 0.01 end
    -- whether a place is on what was drawn there
    local function on(at, b)
        TestRunner:assertEqual(at.page .. " " .. at.zoom .. " " .. at.rotation, "7 1 0")
        return at.x > b.l and at.x < b.r and at.y > b.t and at.y < b.b
    end
    local word = view:find(middle(rows[2][3]))
    local got = passage(word)
    TestRunner:assertTrue(on(got.pos0, rows[2][3]) and on(got.pos1, rows[2][3]), "it begins and ends in the word")
    TestRunner:assertEqual(got.pos0.picked .. " " .. got.pos1.picked, "words words")
    TestRunner:assertEqual(#got.pboxes .. " " .. tostring(got.text) .. " " .. tostring(got.drawer), "1 nil nil",
        "its text is not known, and it looks as the reader has it")
    local marked, b = word.boxes[1], got.pboxes[1]
    TestRunner:assertTrue(near(b.x, marked.x0 * 600) and near(b.y, marked.y0 * 800) and near(b.w, (marked.x1 - marked.x0) * 600)
        and near(b.h, (marked.y1 - marked.y0) * 800), "the box that was marked is the one that is drawn")
    -- a paragraph: from its first word to its last, a box for each line
    got = passage(word.choices[3])
    TestRunner:assertTrue(on(got.pos0, rows[1][1]) and on(got.pos1, rows[4][3]))
    TestRunner:assertEqual(#got.pboxes, 4)
    -- a frame around nothing but words is those words
    got = passage(view:fitted({ x0 = rows[2][2].l / 600 - 0.003, y0 = rows[2][2].t / 800 - 0.003,
        x1 = rows[2][4].r / 600 + 0.003, y1 = rows[2][4].b / 800 + 0.003 }))
    TestRunner:assertTrue(on(got.pos0, rows[2][2]) and on(got.pos1, rows[2][4]))
    -- a figure, or a frame around something drawn: its corners, and a line under it
    got = passage({ frame = { x0 = 0.1, y0 = 0.5, x1 = 0.7, y1 = 0.75 }, unit = "figure" })
    TestRunner:assertEqual(got.pos0.picked .. " " .. got.drawer .. " " .. #got.pboxes, "part underscore 1")
    TestRunner:assertTrue(near(got.pos0.x, 60) and near(got.pos0.y, 400) and near(got.pos1.x, 420) and near(got.pos1.y, 600))
    TestRunner:assertEqual(passage({ frame = { x0 = 0.1, y0 = 0.5, x1 = 0.7, y1 = 0.75 } }).drawer, "underscore")
    TestRunner:assertEqual(tostring(passage({ frame = { x0 = 0.1, y0 = 0.5, x1 = 0.7, y1 = 0.75 }, unit = "formula" }).drawer), "nil",
        "a formula is text: it is highlighted")
    -- all of the page is no passage; and KOReader has no highlights in a file that is a picture
    TestRunner:assertEqual(passage({ frame = Frame.whole() }), nil)
    TestRunner:assertEqual(PageCapture.open(pdf{ is_pic = true }):passage({ frame = { x0 = 0.1, y0 = 0.5, x1 = 0.7, y1 = 0.75 } }), nil)
    -- all the words of the page, for KOReader's own selection there (page_highlights.lua)
    local lines = view:textBoxes()
    TestRunner:assertEqual(#lines .. " " .. #lines[2], #rows .. " " .. #rows[2])
    TestRunner:assertTrue(near(lines[2][3].x0, rows[2][3].l) and near(lines[2][3].x1, rows[2][3].r + 1))
    looksLike(nil)
    TestRunner:assertEqual(PageCapture.open(pdf()):textBoxes(), nil, "a page that cannot be looked at")
end)

TestRunner:test("on a flowing page the words are the book's own text; what is not text there is no passage", function()
    printed()
    local asked
    local found = { text = "horn and hollow", pos0 = "/body/p[3].4", pos1 = "/body/p[3].19", sboxes = { "boxes" } }
    local ui = epub{ getTextFromPositions = function(_doc, from, to, undrawn)
        asked = string.format("%d,%d %d,%d %s", from.x, from.y, to.x, to.y, tostring(undrawn))
        if not found then error("an older engine") end
        return found
    end }
    local view = PageCapture.open(ui)
    local function passage(what)
        asked = nil
        local pick = PageCapture.take(view, what)
        pick.bb:free()
        return pick.passage
    end
    local frame = { x0 = 0.1, y0 = 0.5, x1 = 0.6, y1 = 0.75 }
    local words = { frame = frame, words = 3, ends = { { x = 0.1, y = 0.25 }, { x = 0.3, y = 0.25 } } }
    local got = passage(words)
    -- (under KOReader's line of 40, on a page of 1000 by 1360)
    TestRunner:assertEqual(asked, "100,380 300,380 true", "KOReader selects nothing on the screen for it")
    TestRunner:assertEqual(table.concat({ got.text, got.pos0, got.pos1, got.sboxes[1] }, " "), "horn and hollow /body/p[3].4 /body/p[3].19 boxes")
    -- print in a picture of the book, an engine that finds nothing, one that fails
    for _i, none in ipairs({ { text = "  ", pos0 = "a", pos1 = "b" }, { text = "x" }, false }) do
        found = none
        TestRunner:assertEqual(passage(words), nil)
    end
    TestRunner:assertEqual(passage({ frame = frame, unit = "figure" }), nil)
    TestRunner:assertEqual(asked, nil, "a figure is not asked for")
    looksLike(nil)
end)

-- What was picked on page 7 before (from one word to another, `down` = lines from its
-- first one), as Select keeps it, and a page after or before it
local function begunOn7(ui, from, to)
    local rows = runningPage(7)
    local view = PageCapture.open(ui, 7)
    local what = view:between(view:wordAt(middle(rows[from[1]][from[2]])), view:wordAt(middle(rows[to[1]][to[2]])))
    return { page = 7, span = what.span }, view
end
local function wordOn(ui, n, i, k)
    local rows = runningPage(n)
    local view = PageCapture.open(ui, n)
    return view, (view:wordAt(middle(rows[i][k])))
end
-- What was laid into a picture: where, from the left and from the top, and how large
local function laid(bb)
    local list = {}
    for _idx, d in ipairs(bb.did) do
        if d[1] == "blitFrom" then list[#list + 1] = { x = d[3], y = d[4], w = d[7], h = d[8] } end
    end
    return list
end

TestRunner:test("what was picked goes on: to a word of its own page, or over the end of it", function()
    local ui = pdf()
    local began, seven = begunOn7(ui, { 22, 3 }, { 22, 4 })
    local rows = runningPage(7)
    local function reach(i, k) return PageCapture.reach(seven, began, seven:wordAt(middle(rows[i][k]))) end
    -- (eight words in each line)
    local here, whole = reach(23, 2)
    TestRunner:assertEqual(here.words .. " " .. tostring(whole), "8 nil", "from its first word to that one")
    TestRunner:assertEqual(reach(21, 8).words, 5, "a word before it: from there to its last")
    TestRunner:assertEqual(reach(22, 4).words, 2, "one of its own: all of it")
    local again = reach(23, 2)
    TestRunner:assertTrue(again.span.first == began.span.first and again.around ~= nil, "a pick like any other, which can go on as well")
    -- (a picture knows whether its words stand in one line: Pictures.wordsFirst)
    local function broken(what, lines)
        local pick = PageCapture.take(seven, what)
        pick.bb:free()
        return tostring((lines and pick.around(1, 1) or pick.record).broken)
    end
    local two_lines, one_line = reach(23, 2), reach(22, 4)
    TestRunner:assertEqual(broken(two_lines) .. " " .. broken(two_lines, true) .. ", " .. broken(one_line) .. " " .. broken(one_line, true), "true true, nil nil")

    -- the page after it
    local view, word = wordOn(ui, 8, 1, 3)
    here, whole = PageCapture.reach(view, began, word)
    TestRunner:assertEqual(here.words, 3, "on this page: from its top to the word")
    local both, what = whole()
    TestRunner:assertEqual(both.number .. " " .. both.page .. " " .. what.words .. " " .. #what.parts, "7–8 8 25 2")
    TestRunner:assertEqual(what.parts[1].words .. " " .. what.parts[2].words, "22 3")
    -- the page before it: the other way round, and that page is the one in view
    view, word = wordOn(ui, 6, 24, 7)
    here, whole = PageCapture.reach(view, began, word)
    TestRunner:assertEqual(here.words, 2)
    both, what = whole()
    TestRunner:assertEqual(both.number .. " " .. both.page .. " " .. what.parts[1].words .. "+" .. what.parts[2].words, "6–7 6 2+172")
    -- further away it does not go
    view, word = wordOn(ui, 9, 1, 3)
    TestRunner:assertEqual(PageCapture.reach(view, began, word), nil)
    looksLike(nil)
end)

-- From a word of page 7 to one of page 8: both as one view, and what is picked on them
local function overTo8(ui, from, to)
    local began = begunOn7(ui, from, from)
    local view, word = wordOn(ui, 8, to[1], to[2])
    local _here, whole = PageCapture.reach(view, began, word)
    drawings = {}
    return whole()
end

TestRunner:test("both parts are one picture: the second right under the first, each where a line begins", function()
    -- the end of a line and the beginning of another: nothing between them
    local both, what = overTo8(pdf(), { 24, 3 }, { 1, 4 })
    local pick = PageCapture.take(both, what)
    local record, parts = pick.record, laid(pick.bb)
    TestRunner:assertEqual(tostring(record.goes_on) .. " " .. record.kind .. " " .. record.page .. " " .. record.words .. " " .. tostring(record.unit), "true area 7–8 10 nil")
    TestRunner:assertEqual(record.broken, true)
    TestRunner:assertEqual(#parts .. " " .. #drawings, "2 2", "each is drawn from the file")
    local function under(at_the_right)
        for i, part in ipairs(parts) do
            TestRunner:assertEqual(part.x, at_the_right and pick.bb.w - part.w or 0, "where a line begins: " .. i)
            TestRunner:assertEqual(part.y, i == 2 and parts[1].h or 0, "nothing between them: " .. i)
        end
        TestRunner:assertEqual(pick.bb.w .. "x" .. pick.bb.h, math.max(parts[1].w, parts[2].w) .. "x" .. parts[1].h + parts[2].h)
        TestRunner:assertTrue(parts[1].w ~= parts[2].w)
    end
    under()
    -- KOReader's passage: its ends, and what is drawn on each page
    local got = pick.passage
    TestRunner:assertEqual(got.pos0.page .. " " .. got.pos1.page .. " " .. got.pos0.picked .. " " .. got.pos1.picked .. " " .. tostring(got.pboxes), "7 8 words words nil")
    TestRunner:assertEqual(#got.ext[7].pboxes .. " " .. #got.ext[8].pboxes .. " " .. got.ext[7].pos1.page .. " " .. got.ext[8].pos0.page, "1 1 7 8")
    TestRunner:assertTrue(got.pos0.x == got.ext[7].pos0.x and got.pos1.x == got.ext[8].pos1.x and got.pos0 ~= got.ext[7].pos0,
        "the same places, in tables of their own")
    -- on the screen it is the part on the page in view
    TestRunner:assertEqual(pick.page .. " " .. pick.place.page, "8 8")
    local mark = both:marked(what)
    TestRunner:assertEqual(#mark.sboxes .. " on " .. mark.pos0.page, "1 on 8")
    TestRunner:assertEqual(pick.around, nil, "no lines around it: it is a passage")
    pick.bb:free()
    -- most of both pages: no larger than a picture may be, both drawn as large as each other
    pick = PageCapture.take(overTo8(pdf(), { 3, 1 }, { 22, 8 }))
    parts = laid(pick.bb)
    TestRunner:assertTrue(parts[2].y == parts[1].h and math.abs(parts[1].w - parts[2].w) <= 2)
    TestRunner:assertTrue(pick.record.h <= PageCapture.LONG_SIDE + 2 and pick.record.h > PageCapture.LONG_SIDE - 20, pick.record.h)
    pick.bb:free()
    -- a script that is read from the right begins its lines there
    local hebrew = pdf()
    hebrew.doc_props = { language = "he" }
    pick = PageCapture.take(overTo8(hebrew, { 24, 6 }, { 1, 5 }))
    parts = laid(pick.bb)
    under(true)
    pick.bb:free()
    -- a page that cannot be drawn is no picture, and nothing is left of the other one
    both, what = overTo8(pdf(), { 24, 3 }, { 1, 4 })
    local before, fine = alive, Document.renderPage
    Document.renderPage = function(doc, page, ...)
        if page == 8 then error("no memory") end
        return fine(doc, page, ...)
    end
    local none, err = PageCapture.take(both, what)
    Document.renderPage = fine
    TestRunner:assertEqual(tostring(none) .. " " .. err .. " " .. alive - before, "nil draw 0")
    looksLike(nil)
end)

TestRunner:test("a picture of the book goes as the file has it, on white where it is see-through", function()
    local view = PageCapture.open(epub())
    local pick = PageCapture.take(view, { item = BB.new(800, 600, BB.TYPE_BBRGB24), raw = "\255\216 a jpeg" })
    TestRunner:assertEqual(pick.record.kind .. " " .. pick.record.mime .. " " .. Pictures.get(pick.record), "item image/jpeg \255\216 a jpeg")
    pick.bb:free()
    -- larger than the box: drawn smaller and written anew
    pick = PageCapture.take(view, { item = BB.new(4000, 3000, BB.TYPE_BBRGB24), raw = "\255\216 a jpeg" })
    TestRunner:assertEqual(pick.record.mime .. " " .. pick.record.w .. "x" .. pick.record.h, "image/png 1429x1072")
    pick.bb:free()
    -- a formula drawn in black on nothing: laid on white paper, in a buffer
    -- KOReader can lay it on, and then without the see-through layer
    local before = alive
    pick = PageCapture.take(view, { item = BB.new(300, 100, BB.TYPE_BBRGB32) })
    TestRunner:assertEqual(pick.bb:getType(), BB.TYPE_BBRGB24)
    TestRunner:assertEqual(pick.bb.did[1][1], "blitFrom")
    local paper = pick.bb.did[1][2]
    TestRunner:assertEqual(paper:getType(), BB.TYPE_BBRGB32)
    TestRunner:assertEqual(paper.did[1][1] .. " " .. paper.did[1][2] .. ", " .. paper.did[2][1], "fill white, pmulalphablitFrom")
    pick.bb:free()
    TestRunner:assertEqual(alive, before, "nothing leaks")
    -- a grey one the same, on grey paper
    pick = PageCapture.take(view, { item = BB.new(300, 100, BB.TYPE_BB8A) })
    TestRunner:assertEqual(pick.bb:getType(), BB.TYPE_BB8)
    TestRunner:assertEqual(pick.bb.did[1][1] .. " " .. pick.bb.did[1][2] .. ", " .. pick.bb.did[2][1], "fill white, pmulalphablitFrom")
    pick.bb:free()
    TestRunner:assertEqual(alive, before, "nothing leaks")
end)

TestRunner:test("the colours are the file's where the screen wants blue first", function()
    local ui = pdf()
    TestRunner:assertEqual(mupdf.bgr, true, "KOReader's switch on such a Kobo")
    PageCapture.take(PageCapture.open(ui), { frame = { x0 = 0.1, y0 = 0.1, x1 = 0.6, y1 = 0.4 } }).bb:free()
    TestRunner:assertEqual(drawn.blue_first, nil, "a part of a page is drawn red first")
    TestRunner:assertEqual(mupdf.bgr, true, "and the switch is as it was")
    renderer.fails = true
    PageCapture.take(PageCapture.open(ui), { frame = { x0 = 0.1, y0 = 0.1, x1 = 0.6, y1 = 0.4 } })
    renderer.fails = nil
    TestRunner:assertEqual(mupdf.bgr, true, "after a failure too")
    -- the page on the picking screen is for the screen: as KOReader has it
    PageCapture.open(ui):draw(300, 400):free()
    TestRunner:assertEqual(drawn.blue_first, true)
    -- a picture of a flowing book
    local render_image = package.loaded["ui/renderimage"].renderImageData
    local asked
    package.loaded["ui/renderimage"].renderImageData = function(...)
        asked = tostring(mupdf.bgr)
        return render_image(...)
    end
    local book = epub()
    book.document._document.getImageDataFromPosition = function() return "\137PNG and so on", 120 end
    PageCapture.open(book):find(0.5, 0.5).item:free()
    package.loaded["ui/renderimage"].renderImageData = render_image
    TestRunner:assertEqual(asked, "nil", "read red first")
    TestRunner:assertEqual(mupdf.bgr, true)
end)

--------------------------------------------------------------------------------
print("\n  [KOReader's selection, as something to pick]")

local two_lines = { { x = 60, y = 80, w = 120, h = 20 }, { x = 60, y = 110, w = 300, h = 20 } }

TestRunner:test("on a page of the file, its own page and boxes; on a flowing one the screen's", function()
    local ui = pdf()
    local page, what, view = PageCapture.selected(ui, { pos0 = { page = 9 }, pboxes = two_lines })
    TestRunner:assertEqual(page .. " " .. view.page, "9 9")
    TestRunner:assertEqual(round(what.frame) .. " " .. tostring(what.words), "0.092 0.094 0.608 0.169 nil", "around both lines, with a little room")
    page, what = PageCapture.selected(epub(), { sboxes = { { x = 100, y = 720, w = 500, h = 40 } } })
    TestRunner:assertEqual(page, nil)
    TestRunner:assertEqual(round(what.frame), "0.092 0.494 0.608 0.535")
end)

TestRunner:test("a selection without boxes is no frame", function()
    TestRunner:assertEqual(PageCapture.selected(pdf(), nil), nil)
    TestRunner:assertEqual((PageCapture.selected(pdf(), { pos0 = { page = 9 } })), 9, "its page is known")
    TestRunner:assertEqual(select(2, PageCapture.selected(pdf(), { pos0 = { page = 9 }, pboxes = {} })), nil)
    TestRunner:assertEqual(select(2, PageCapture.selected(pdf(), { pboxes = { { x = 1, y = 1, w = 9, h = 9 } } })), nil, "nor one with no page")
    TestRunner:assertEqual(select(2, PageCapture.selected(epub(), { sboxes = { { x = 1, y = 100, w = 0, h = 0 } } })), nil, "nor an empty one")
end)

TestRunner:test("on a page without text it is the words the finger was at, wherever KOReader's own stand", function()
    local rows = printed()
    local function place(b)
        local x, y = middle(b)
        return { page = 9, x = x * 600, y = y * 800 }
    end
    -- KOReader calls this both for a passage and for a held word (one place), whichever end came first
    local function picked(ui, from, to)
        local _page, what = PageCapture.selected(ui, { pos0 = from, pos1 = to, pboxes = two_lines })
        return what
    end
    local what = picked(pdf(), place(rows[2][4]), place(rows[2][2]))
    TestRunner:assertEqual(tostring(what.unit) .. " " .. what.words, "nil 3")
    TestRunner:assertTrue(what.frame.x0 * 600 <= rows[2][2].l and what.frame.x1 * 600 >= rows[2][4].r, round(what.frame))
    what = picked(pdf(), place(rows[2][3]), place(rows[2][3]))
    TestRunner:assertEqual(what.unit .. " " .. what.words, "word 1", "so the dictionaries can have it")
    TestRunner:assertTrue(closely(what.frame, rows[2][3]), round(what.frame))
    TestRunner:assertEqual(picked(pdf(), place(rows[2][3])).unit, "word", "a selection with one end")
    local _page, _what, view = PageCapture.selected(pdf(), { pos0 = place(rows[2][3]) })
    TestRunner:assertEqual(view.page .. " " .. tostring(view:ahead()), "9 false", "the page it was found on, looked at")
    -- where no word is, KOReader's boxes are all there is; and where a page has text they are right
    local around = "0.092 0.094 0.608 0.169"
    TestRunner:assertEqual(round(picked(pdf(), { page = 9, x = 300, y = 780 }, place(rows[2][3])).frame), around)
    TestRunner:assertEqual(round(picked(pdf(), place(rows[2][3]), { page = 9, x = 300, y = 780 }).frame), around)
    local text = { configurable = {}, getPageTextBoxes = function() return { {}, {} } end }
    TestRunner:assertEqual(round(picked(pdf(text), place(rows[2][2]), place(rows[2][4])).frame), around)
    looksLike(nil)
end)

--------------------------------------------------------------------------------
print("\n  [what a chat remembers of it, and the same picture later]")

-- (what `again` is handed in another session: the chat's file writes the numbers)
local function remembered(record)
    local at = {}
    for k, v in pairs(record.at) do at[k] = v end
    return at
end

TestRunner:test("a page of a file is remembered by its place, a flowing one by nothing; both by their book", function()
    local part = PageCapture.take(PageCapture.open(pdf()), { frame = { x0 = 0.1, y0 = 0.25, x1 = 0.6, y1 = 0.5 } })
    TestRunner:assertEqual(part.record.at.page .. " of " .. part.record.at.of .. ": " .. round(part.record.at), "7 of 40: 0.100 0.250 0.600 0.500")
    TestRunner:assertEqual(Pictures.bookOf(part.record), "/b/paper.pdf")
    part.bb:free()
    local page = PageCapture.take(PageCapture.open(pdf()), { frame = Frame.whole() })
    TestRunner:assertEqual(page.record.kind .. " " .. round(page.record.at), "page 0.000 0.000 1.000 1.000")
    page.bb:free()
    local flowing = PageCapture.take(PageCapture.open(epub()), { frame = { x0 = 0.1, y0 = 0.25, x1 = 0.6, y1 = 0.5 } })
    TestRunner:assertEqual(flowing.record.at, nil)
    TestRunner:assertEqual(Pictures.bookOf(flowing.record), "/b/story.epub")
    flowing.bb:free()
    local item = PageCapture.take(PageCapture.open(epub()), { item = BB.new(200, 100, BB.TYPE_BBRGB24) })
    TestRunner:assertEqual(item.record.at, nil)
    item.bb:free()
end)

TestRunner:test("the same picture is drawn again: from the open book, or from its file, which is closed again", function()
    local opened, closed, there = {}, 0, { ["/b/paper.pdf"] = true }
    standIn("libs/libkoreader-lfs", { attributes = function(path) return there[path] and "file" or nil end })
    standIn("document/documentregistry", { openDocument = function(_self, path)
        opened[#opened + 1] = path
        return pdf({ close = function() closed = closed + 1 end }).document
    end })
    local before = alive
    local ui = pdf{ close = function() error("the reader's own document") end }
    local pick = PageCapture.take(PageCapture.open(ui), { frame = { x0 = 0.1, y0 = 0.25, x1 = 0.6, y1 = 0.5 } })
    local at = remembered(pick.record)
    pick.bb:free()
    local rect = drawn.rect
    drawn = nil
    local data, mime, w, h = PageCapture.again(at, "/b/paper.pdf", ui)
    TestRunner:assertTrue(data == Pictures.get(pick.record) and mime == pick.record.mime, "the same picture")
    TestRunner:assertEqual(w .. "x" .. h, pick.record.w .. "x" .. pick.record.h)
    TestRunner:assertEqual(drawn.page .. " " .. drawn.rect.x .. "," .. drawn.rect.y .. " " .. drawn.rect.w, "7 " .. rect.x .. "," .. rect.y .. " " .. rect.w)
    TestRunner:assertEqual(#opened, 0)
    -- another book is open, or none
    for _idx, reader in ipairs({ epub(), false }) do
        data = PageCapture.again(at, "/b/paper.pdf", reader or nil)
        TestRunner:assertTrue(data ~= nil)
    end
    TestRunner:assertEqual(#opened .. " " .. closed, "2 2")
    TestRunner:assertEqual(alive, before, "nothing of it is left")
end)

TestRunner:test("what was painted over, and the box around a word, are remembered and drawn again", function()
    local rows = printed()
    local ui = pdf()
    local view = PageCapture.open(ui)
    local what = view:between(view:wordAt(middle(rows[2][8])), view:wordAt(middle(rows[3][2])))
    local pick = PageCapture.take(view, what)
    pick.bb:free()
    local lines = pick.around(1, 1)
    TestRunner:assertEqual(#pick.record.at.out .. " " .. tostring(pick.record.at.mark), #what.out .. " nil")
    TestRunner:assertEqual(#lines.at.mark, 2)
    for _idx, f in ipairs({ pick.record.at.out[1], lines.at.mark[2] }) do
        for _k, key in ipairs({ "x0", "y0", "x1", "y1" }) do
            TestRunner:assertTrue(#tostring(f[key]) <= 7, "no more figures than a picture can show: " .. f[key])
        end
    end
    local paint, over, red = Buffer.paintRectRGB32, 0, 0
    Buffer.paintRectRGB32 = function(self, x, y, w, h, color)
        if color.r then red = red + 1 else over = over + 1 end
        return paint(self, x, y, w, h, color)
    end
    TestRunner:assertTrue(PageCapture.again(remembered(pick.record), "/b/paper.pdf", ui) ~= nil)
    TestRunner:assertEqual(over .. " " .. red, #what.out .. " 0")
    over = 0
    TestRunner:assertTrue(PageCapture.again(remembered(lines), "/b/paper.pdf", ui) ~= nil)
    TestRunner:assertEqual(red, 8)
    Buffer.paintRectRGB32 = paint
    -- (a chat from before there were any)
    pick = PageCapture.take(view, { frame = { x0 = 0.1, y0 = 0.25, x1 = 0.6, y1 = 0.5 } })
    TestRunner:assertEqual(tostring(pick.record.at.out) .. " " .. tostring(pick.record.at.mark), "nil nil")
    pick.bb:free()
    looksLike(nil)
end)

TestRunner:test("a passage over the end of a page is remembered by both its places, and drawn again as it was", function()
    local ui = pdf()
    local pick = PageCapture.take(overTo8(ui, { 24, 3 }, { 1, 4 }))
    local record = pick.record
    pick.bb:free()
    TestRunner:assertEqual(record.at.page .. " " .. record.at.more.page .. " " .. tostring(record.at.rtl), "7 8 nil")
    local before = alive
    drawings = {}
    local data, _mime, w, h = PageCapture.again(remembered(record), "/b/paper.pdf", ui)
    TestRunner:assertTrue(data ~= nil)
    TestRunner:assertEqual(w .. "x" .. h .. " " .. #drawings .. " " .. alive - before, record.w .. "x" .. record.h .. " 2 0")
    -- (from the right again, whatever is known of the book by then)
    local hebrew = pdf()
    hebrew.doc_props = { language = "he" }
    pick = PageCapture.take(overTo8(hebrew, { 24, 6 }, { 1, 5 }))
    local at, was = remembered(pick.record), laid(pick.bb)
    pick.bb:free()
    TestRunner:assertEqual(at.rtl, true)
    local blit, last = Buffer.blitFrom, nil
    Buffer.blitFrom = function(self, ...)
        last = self
        return blit(self, ...)
    end
    PageCapture.again(at, "/b/paper.pdf", ui)
    Buffer.blitFrom = blit
    local now = laid(last)
    TestRunner:assertEqual(now[1].x .. "," .. now[1].y .. " " .. now[2].x .. "," .. now[2].y,
        was[1].x .. "," .. was[1].y .. " " .. was[2].x .. "," .. was[2].y)
    TestRunner:assertTrue(was[1].x ~= was[2].x)
    looksLike(nil)
end)

TestRunner:test("nothing is drawn from a file that is gone, locked, or another one by now", function()
    local answer, closed = nil, 0
    standIn("libs/libkoreader-lfs", { attributes = function(path) return path ~= "/b/gone.pdf" and "file" or nil end })
    standIn("document/documentregistry", { openDocument = function() return answer end })
    local at = { page = 7, of = 40, x0 = 0.1, y0 = 0.25, x1 = 0.6, y1 = 0.5 }
    local function closing(more)
        more.close = function() closed = closed + 1 end
        return pdf(more).document
    end
    drawn = nil
    TestRunner:assertEqual(PageCapture.again(at, "/b/gone.pdf"), nil)
    TestRunner:assertEqual(PageCapture.again(at, "/b/broken.pdf"), nil, "KOReader could not open it")
    answer = closing{ is_locked = true, getPageCount = function() error("no pages before the password") end }
    TestRunner:assertEqual(PageCapture.again(at, "/b/locked.pdf"), nil)
    answer = closing{ getPageCount = function() return 41 end }
    TestRunner:assertEqual(PageCapture.again(at, "/b/paper.pdf"), nil, "another number of pages")
    TestRunner:assertEqual(closed, 2)
    TestRunner:assertEqual(drawn, nil)
    answer = closing{}
    renderer.fails = true
    local data = PageCapture.again(at, "/b/paper.pdf")
    renderer.fails = nil
    TestRunner:assertEqual(data, nil)
    TestRunner:assertEqual(closed, 3, "closed whatever came of it")
end)

--------------------------------------------------------------------------------
print("\n  [the screen: fingers]")

local picks, cancelled = {}, 0
local function open(ui, more)
    shown, later, picks, cancelled = {}, {}, {}, 0
    local opts = { on_pick = function(pick) picks[#picks + 1] = pick pick.bb:free() end, on_cancel = function() cancelled = cancelled + 1 end }
    for k, v in pairs(more or {}) do opts[k] = v end
    return PagePicker.show(ui, opts)
end
local function at(p, x, y)
    local sx, sy = p:toScreen(x, y)
    return Geom:new{ x = sx, y = sy }
end
local function button(p, text)
    for _idx, b in ipairs(p.bar.buttons[1]) do if b.text == text then return b end end
end
-- the frame as it stands, to the pixel of the page as drawn
local function near(frame, want, msg)
    TestRunner:assertTrue(frame ~= nil, (msg or "") .. ": no frame")
    for i, key in ipairs({ "x0", "y0", "x1", "y1" }) do
        TestRunner:assertTrue(math.abs(frame[key] - want[i]) < 0.003, (msg or "") .. " " .. key .. " " .. round(frame))
    end
end
local function drag(p, a, b, how, start_missing)
    for i = 1, 4 do
        local pos = Geom:new{ x = a.x + (b.x - a.x) * i / 4, y = a.y + (b.y - a.y) * i / 4 }
        now = now + 1
        p:onDragMove(nil, { pos = pos, start_pos = not start_missing and a or nil,
            relative = { x = pos.x - a.x, y = pos.y - a.y } })
    end
    if how == "fast" then p:onDragFast(nil, { pos = a, end_pos = b }) else p:onDragEnd(nil, { pos = b }) end
end

TestRunner:test("it opens on the page, whole and centred, with nothing framed", function()
    TestRunner:assertEqual(PagePicker.show({}, {}), nil, "without a book nothing opens")
    local p = open(pdf())
    TestRunner:assertEqual(shown[1], p)
    TestRunner:assertEqual(p.state, "empty")
    local r = p.page_rect
    TestRunner:assertTrue(math.abs((r.x + r.w / 2) - 500) <= 1 and r.y > p.area.y and r.y + r.h < p.area.y + p.area.h, "inside its area")
    TestRunner:assertTrue(math.abs(r.w / r.h - 600 / 800) < 0.01, "in its own shape")
    TestRunner:assertFalse(button(p, "Use this area").enabled_func())
    p:close()
end)

TestRunner:test("the line above the page promises only what a tap finds there", function()
    TestRunner:assertEqual(PagePicker.helpText("empty", "part"), "Tap a word, a figure or a table, or drag across what you want.")
    TestRunner:assertEqual(PagePicker.helpText("empty", "picture"), "Tap a word or an image, or drag across what you want.")
    TestRunner:assertEqual(PagePicker.helpText("empty", nil), "Drag across what you want.")
    -- a page of the file, a flowing one, a picture opened as a book
    TestRunner:assertEqual(PageCapture.open(pdf()).finds, "part")
    local picture_file = pdf()
    picture_file.document.is_pic = true
    TestRunner:assertEqual(PageCapture.open(picture_file).finds, nil, "its engine draws the whole picture: nothing to look for")
end)

TestRunner:test("a drag draws a frame, slow or fast, from any corner, with or without a stated start", function()
    local p = open(pdf())
    drag(p, at(p, 0.2, 0.3), at(p, 0.7, 0.6))
    near(p.frame, { 0.2, 0.3, 0.7, 0.6 }, "slow")
    TestRunner:assertEqual(p.state, "drawn")
    TestRunner:assertTrue(button(p, "Use this area").enabled_func())
    drag(p, at(p, 0.95, 0.95), at(p, 0.85, 0.75), "fast")
    near(p.frame, { 0.85, 0.75, 0.95, 0.95 }, "fast, from the lower right: a new frame")
    drag(p, at(p, 0.1, 0.1), at(p, 0.4, 0.2), nil, true)
    near(p.frame, { 0.1, 0.1, 0.4, 0.2 }, "no start stated")
    -- a swipe alone, with no move reported before it
    p:onDragFast(nil, { pos = at(p, 0.5, 0.5), end_pos = at(p, 0.9, 0.7) })
    near(p.frame, { 0.5, 0.5, 0.9, 0.7 }, "the swipe alone")
    p:close()
end)

TestRunner:test("a finger that rests first, and one that ends off the page", function()
    local p = open(pdf())
    p:onHoldStart(nil, { pos = at(p, 0.2, 0.3) })
    now = now + 1
    p:onHoldMove(nil, { pos = at(p, 0.5, 0.5), start_pos = at(p, 0.2, 0.3) })
    p:onHoldEnd(nil, { pos = at(p, 1.3, 0.6) })
    near(p.frame, { 0.2, 0.3, 1, 0.6 })
    -- one that starts on the buttons draws nothing
    local before = p.frame
    local below = Geom:new{ x = 500, y = 1390 }
    p:onDragMove(nil, { pos = at(p, 0.5, 0.5), start_pos = below })
    p:onDragEnd(nil, { pos = at(p, 0.5, 0.5) })
    TestRunner:assertEqual(p.frame, before)
    p:close()
end)

TestRunner:test("a drag on one of the frame's points moves it, by as much as the finger went", function()
    local p = open(pdf())
    drag(p, at(p, 0.2, 0.2), at(p, 0.6, 0.6))
    -- (grabbed a little beside the corner: it does not jump to the finger)
    drag(p, at(p, 0.61, 0.61), at(p, 0.81, 0.71))
    near(p.frame, { 0.2, 0.2, 0.8, 0.7 }, "a corner")
    drag(p, at(p, 0.5, 0.2), at(p, 0.5, 0.1))
    near(p.frame, { 0.2, 0.1, 0.8, 0.7 }, "the middle of a side: that side alone")
    drag(p, at(p, 0.8, 0.25), at(p, 0.9, 0.35))
    near(p.frame, { 0.2, 0.1, 0.9, 0.7 }, "or any other place on it")
    p:close()
end)

TestRunner:test("a drag in the frame's middle moves all of it; one a tap framed is only a guess: there it draws", function()
    local ui = pdf{ getPageBlock = function() return { x0 = 0.1, y0 = 0.2, x1 = 0.9, y1 = 0.8 } end }
    local p = open(ui)
    p:onPageTap(nil, { pos = at(p, 0.5, 0.5) })
    TestRunner:assertEqual(p.state, "guessed")
    drag(p, at(p, 0.3, 0.4), at(p, 0.6, 0.5))
    near(p.frame, { 0.3, 0.4, 0.6, 0.5 }, "a formula in a block of text")
    drag(p, at(p, 0.45, 0.45), at(p, 0.55, 0.65))
    near(p.frame, { 0.4, 0.6, 0.7, 0.7 }, "a drawn one goes along with the finger")
    drag(p, at(p, 0.55, 0.65), at(p, 0.95, 0.65), "fast")
    near(p.frame, { 0.7, 0.6, 1, 0.7 }, "and stops at the page's edge, as large as it was")
    TestRunner:assertEqual(p.state, "drawn")
    -- a guess the reader has changed is theirs
    p:onPageTap(nil, { pos = at(p, 0.5, 0.3) })
    drag(p, at(p, 0.092, 0.5), at(p, 0.3, 0.5))
    near(p.frame, { 0.3, 0.194, 0.908, 0.806 })
    drag(p, at(p, 0.6, 0.5), at(p, 0.5, 0.6))
    near(p.frame, { 0.2, 0.294, 0.808, 0.906 })
    p:close()
end)

TestRunner:test("a finger that hardly moved was a tap", function()
    local ui = pdf{ getPageBlock = function() return { x0 = 0.1, y0 = 0.4, x1 = 0.9, y1 = 0.6 } end }
    local p = open(ui)
    local a = at(p, 0.5, 0.5)
    p:onDragMove(nil, { pos = Geom:new{ x = a.x + 3, y = a.y + 2 }, start_pos = a })
    p:onDragEnd(nil, { pos = Geom:new{ x = a.x + 4, y = a.y + 2 } })
    TestRunner:assertEqual(p.state, "guessed", "it framed what is there")
    near(p.frame, { 0.092, 0.394, 0.908, 0.606 })
    p:close()
end)

TestRunner:test("a tap: what is there, else the nearest point of a frame the reader drew", function()
    local block
    local ui = pdf{ getPageBlock = function() return block end }
    local p = open(ui)
    p:onPageTap(nil, { pos = at(p, 0.5, 0.5) })
    TestRunner:assertEqual(p.state, "nothing", "nothing there")
    TestRunner:assertEqual(p.frame, nil)
    block = { x0 = 0.1, y0 = 0.4, x1 = 0.9, y1 = 0.6 }
    p:onPageTap(nil, { pos = at(p, 0.5, 0.5) })
    TestRunner:assertEqual(p.state, "guessed")
    local guessed = p.frame
    block = nil
    p:onPageTap(nil, { pos = at(p, 0.5, 0.9) })
    TestRunner:assertEqual(p.frame, guessed, "a guessed frame is not pulled to a stray tap")
    TestRunner:assertEqual(p.state, "nothing")
    drag(p, at(p, 0.2, 0.2), at(p, 0.6, 0.5))
    p:onPageTap(nil, { pos = at(p, 0.4, 0.35) })
    near(p.frame, { 0.2, 0.2, 0.6, 0.5 }, "a tap in its middle with nothing there: it stays")
    p:onPageTap(nil, { pos = at(p, 0.9, 0.9) })
    near(p.frame, { 0.2, 0.2, 0.9, 0.9 }, "a tap beside a drawn one takes its nearest point there")
    local x, y = p.page_rect.x - 5, p.page_rect.y + 5
    local before = p.frame
    p:onPageTap(nil, { pos = Geom:new{ x = x, y = y } })
    TestRunner:assertEqual(p.frame, before, "a tap beside the page is none")
    p:close()
end)

local function drawnOn(p, name)
    local target, list = BB.new(1000, 1400), {}
    p:paintPage(target)
    for _idx, d in ipairs(target.did) do if d[1] == name then list[#list + 1] = d end end
    return list
end

TestRunner:test("a tap on a word takes it at once; its line can be taken in its place", function()
    local rows = printed()
    local p = open(pdf())
    p:onPageTap(nil, { pos = at(p, middle(rows[2][3])) })
    TestRunner:assertEqual(#picks .. " " .. picks[1].record.unit .. " " .. picks[1].record.words, "1 word 1")
    TestRunner:assertTrue(closely(p.frame, rows[2][3]) and p.frame == p.picked.frame, "framed as small as it is: " .. round(p.frame))
    TestRunner:assertEqual(p.state, "guessed")
    TestRunner:assertEqual(shown[1], p, "the screen stays open under what follows")
    p:choose(picks[1].what.choices[2])
    TestRunner:assertEqual(#picks .. " " .. picks[2].record.unit .. " " .. picks[2].record.words, "2 line 9")
    TestRunner:assertEqual(p.frame, p.picked.frame)
    button(p, "Use this area").callback()
    TestRunner:assertEqual(picks[3].record.unit, "line", "the button takes what is framed, as what it is")
    p:close()
    looksLike(nil)
end)

TestRunner:test("the frame of a small thing leaves it to be seen: its points stand beside it, what is out is faded", function()
    local rows = printed()
    screen.w, screen.h = 600, 800
    local p = open(pdf())
    p:onPageTap(nil, { pos = at(p, middle(rows[2][3])) })
    local f = p:onScreen(p.frame)
    TestRunner:assertTrue(f.w < 42 and f.h < 42, "no larger than three of its points")
    local points = 0
    for _idx, d in ipairs(drawnOn(p, "paintRect")) do
        if d[4] == 14 and d[5] == 14 then
            points = points + 1
            TestRunner:assertTrue(d[2] + 14 <= f.x or d[2] >= f.x + f.w or d[3] + 14 <= f.y or d[3] >= f.y + f.h, table.concat({ d[2], d[3] }, " "))
        end
    end
    TestRunner:assertEqual(points, 4, "its corners alone")
    -- a passage: the words beside it in its lines are faded too
    p:choose(p.view:between(p.view:wordAt(middle(rows[2][8])), p.view:wordAt(middle(rows[3][2]))))
    TestRunner:assertEqual(#drawnOn(p, "lightenRect"), 4 + #p.picked.out)
    p:close()
    screen.w, screen.h = 1000, 1400
    looksLike(nil)
end)

TestRunner:test("a long press shows the word under the finger and takes it when the finger is up", function()
    local rows = printed()
    local ui = pdf{ getPanelFromPage = function() return plot end }
    local p = open(ui)
    p:onHoldStart(nil, { pos = at(p, middle(rows[2][3])) })
    TestRunner:assertEqual(#picks .. " " .. #drawnOn(p, "darkenRect") .. " " .. #drawnOn(p, "paintRect"), "0 1 0", "grey, without a frame")
    p:onHoldEnd(nil, { pos = at(p, middle(rows[2][3])) })
    TestRunner:assertEqual(#picks .. " " .. picks[1].record.unit .. " " .. #picks[1].what.choices, "1 word 3", "with all that a tap there can mean")
    TestRunner:assertEqual(#drawnOn(p, "darkenRect"), 0)
    -- a word of a drawing: a tap means the drawing, a long press the word
    p:onPageTap(nil, { pos = at(p, middle(rows[9][1])) })
    TestRunner:assertEqual(picks[2].record.unit, "figure")
    p:onHoldStart(nil, { pos = at(p, middle(rows[9][1])) })
    p:onHoldEnd(nil, { pos = at(p, middle(rows[9][1])) })
    TestRunner:assertEqual(picks[3].record.unit .. " " .. #picks[3].what.choices, "word 3")
    p:close()
    -- KOReader before 2024.11 turns a selection over
    local darken = Buffer.darkenRect
    Buffer.darkenRect = nil
    p = open(ui)
    p:onHoldStart(nil, { pos = at(p, middle(rows[2][3])) })
    TestRunner:assertEqual(#drawnOn(p, "invertRect"), 1)
    Buffer.darkenRect = darken
    p:close()
    looksLike(nil)
end)

TestRunner:test("a long press goes from word to word while the finger stays down, forwards and back", function()
    local rows = printed()
    local p = open(pdf())
    local from = at(p, middle(rows[2][6]))
    p:onHoldStart(nil, { pos = from })
    local function to(b)
        now = now + 1
        p:onHoldMove(nil, { pos = at(p, middle(b)), start_pos = from })
        return p.picked.words .. " in " .. #drawnOn(p, "darkenRect")
    end
    TestRunner:assertEqual(to(rows[2][8]), "3 in 1")
    TestRunner:assertEqual(to(rows[3][2]), "6 in 2", "into the next line")
    TestRunner:assertEqual(to(rows[2][5]), "2 in 1", "and back over the first word")
    -- in the white beside a line it is still about that line
    now = now + 1
    local end_of = rows[4][3]
    p:onHoldMove(nil, { pos = at(p, (end_of.r + 60) / 600, (end_of.t + end_of.b) / 2 / 800), start_pos = from })
    TestRunner:assertEqual(p.picked.words, 4 + 9 + 3)
    -- in a picture on the way it stays at the last word
    now = now + 1
    p:onHoldMove(nil, { pos = at(p, 0.4, 0.65), start_pos = from })
    TestRunner:assertEqual(p.picked.words, 16)
    p:onHoldEnd(nil, { pos = at(p, middle(rows[3][2])) })
    TestRunner:assertEqual(#picks .. " " .. tostring(picks[1].record.unit) .. " " .. picks[1].record.words, "1 nil 6")
    TestRunner:assertEqual(picks[1].what.choices, nil, "from here to there: nothing to choose")
    -- back on the word it began with: that word, with its choices
    p:onHoldStart(nil, { pos = from })
    to(rows[2][8])
    p:onHoldEnd(nil, { pos = from })
    TestRunner:assertEqual(#picks .. " " .. picks[2].record.unit .. " " .. #picks[2].what.choices, "2 word 3")
    p:close()
    looksLike(nil)
end)

TestRunner:test("a long press beside the words draws, and in a frame the reader drew it moves that frame", function()
    local rows = printed()
    local p = open(pdf())
    p:onHoldStart(nil, { pos = at(p, 0.15, 0.65) })
    TestRunner:assertEqual(p.drag, nil, "nothing is shown yet")
    now = now + 1
    p:onHoldMove(nil, { pos = at(p, 0.5, 0.7), start_pos = at(p, 0.15, 0.65) })
    p:onHoldEnd(nil, { pos = at(p, 0.65, 0.79) })
    near(p.frame, { 0.15, 0.65, 0.65, 0.79 }, "a frame, around the lower part of the plot and its label")
    TestRunner:assertEqual(#picks .. " " .. p.state, "0 drawn")
    -- in its middle stands a word of the label
    local x, y = middle(rows[9][1])
    p:onHoldStart(nil, { pos = at(p, x, y - 0.03) })
    now = now + 1
    p:onHoldMove(nil, { pos = at(p, x, y - 0.13), start_pos = at(p, x, y - 0.03) })
    p:onHoldEnd(nil, { pos = at(p, x, y - 0.13) })
    near(p.frame, { 0.15, 0.55, 0.65, 0.69 }, "it went along")
    TestRunner:assertEqual(#picks, 0)
    -- a long press alone, in its middle on a word: about that word
    drag(p, at(p, 0.05, 0.05), at(p, 0.9, 0.2))
    p:onHoldStart(nil, { pos = at(p, middle(rows[2][5])) })
    p:onHoldEnd(nil, { pos = at(p, middle(rows[2][5])) })
    TestRunner:assertEqual(#picks .. " " .. picks[1].record.unit, "1 word")
    p:close()
    looksLike(nil)
end)

TestRunner:test("a drawn frame goes to whole words when the finger is up; one the reader moves stays where it is put", function()
    local rows = printed()
    local p = open(pdf())
    -- through the middle of 2.2 and just past the middle of 3.5
    local x0, y0 = middle(rows[2][2])
    local x1, y1 = middle(rows[3][5])
    drag(p, at(p, x0 - 0.01, y0 - 0.008), at(p, x1 + 0.01, y1 + 0.008))
    TestRunner:assertEqual(p.state .. " " .. #picks, "drawn 0", "it waits for the button")
    TestRunner:assertTrue(p.picked.words >= 6 and #p.picked.boxes == 2, p.picked.words .. " words")
    TestRunner:assertTrue(p.frame.x0 * 600 < rows[2][2].l and p.frame.x0 * 600 > rows[2][1].r - 4, "its side stands before a word: " .. round(p.frame))
    button(p, "Use this area").callback()
    TestRunner:assertEqual(picks[1].record.words, p.picked.words)
    TestRunner:assertEqual(picks[1].record.unit, nil)
    -- its left side, moved into the middle of a word
    local f = p.frame
    drag(p, at(p, f.x0, (f.y0 + f.y1) / 2), at(p, x0, (f.y0 + f.y1) / 2))
    TestRunner:assertTrue(math.abs(p.frame.x0 - x0) < 0.003, round(p.frame))
    TestRunner:assertEqual(p.picked, nil)
    button(p, "Use this area").callback()
    TestRunner:assertEqual(tostring(picks[2].record.unit) .. " " .. tostring(picks[2].record.words) .. " " .. #painted(picks[2].bb, "paintRectRGB32"), "nil nil 0",
        "a part of the page as it is")
    p:close()
    looksLike(nil)
end)

TestRunner:test("a tap in the middle of a drawn frame is about what is there, on one of its points it moves that point", function()
    local rows = printed()
    local p = open(pdf())
    drag(p, at(p, 0.05, 0.05), at(p, 0.9, 0.38))
    p:onPageTap(nil, { pos = at(p, middle(rows[2][3])) })
    TestRunner:assertEqual(#picks .. " " .. picks[1].record.unit, "1 word")
    drag(p, at(p, 0.05, 0.05), at(p, 0.9, 0.38))
    local before = p.frame
    -- (a word stands there too)
    p:onPageTap(nil, { pos = at(p, before.x0 + 0.02, before.y0 + 0.015) })
    TestRunner:assertEqual(#picks, 1)
    near(p.frame, { before.x0 + 0.02, before.y0 + 0.015, before.x1, before.y1 }, "the corner")
    p:close()
    looksLike(nil)
end)

TestRunner:test("the page is looked at while the reader does, not while a finger is down and not once the screen is closed", function()
    printed()
    local p = open(pdf())
    drawings = {}
    p:onShow()
    TestRunner:assertEqual(#later .. " " .. #drawings, "1 0")
    local function next_step() table.remove(later, 1)() end
    p:onDragMove(nil, { pos = at(p, 0.3, 0.3), start_pos = at(p, 0.2, 0.2) })
    next_step()
    TestRunner:assertEqual(#later .. " " .. #drawings, "1 0", "later: the finger comes first")
    p:onDragEnd(nil, { pos = at(p, 0.3, 0.3) })
    drawings = {}
    p.view:free()
    next_step()
    TestRunner:assertEqual(#later .. " " .. #drawings, "1 1", "the picture of the page")
    next_step()
    TestRunner:assertEqual(#later .. " " .. #drawings, "0 1", "then its words, and that is all")
    p:close()
    p = open(pdf())
    p:onShow()
    drawings = {}
    p:close()
    next_step()
    TestRunner:assertEqual(#later .. " " .. #drawings, "0 0")
    looksLike(nil)
end)

TestRunner:test("a tap on a picture of a flowing book takes it at once", function()
    local ui = epub()
    ui.document._document.getImageDataFromPosition = function() return "\255\216 a jpeg", 9 end
    local p = open(ui)
    p:onPageTap(nil, { pos = at(p, 0.5, 0.5) })
    TestRunner:assertEqual(#picks, 1)
    TestRunner:assertEqual(picks[1].record.kind, "item")
    TestRunner:assertEqual(shown[1], p, "the screen stays open under what follows")
    p:close()
end)

TestRunner:test("the smallest frame is one a finger can grab", function()
    local p = open(pdf())
    drag(p, at(p, 0.5, 0.5), at(p, 0.5, 0.52))
    TestRunner:assertTrue((p.frame.x1 - p.frame.x0) * p.page_rect.w >= 19.9, round(p.frame))
    p:close()
end)

--------------------------------------------------------------------------------
print("\n  [the screen: a zoomed view]")

local function window(p) return p.window and round(p.window) or "all of it" end
-- how much of the view the frame fills, the wider way
local function fills(p)
    local f = p:onScreen(p.frame)
    return math.max(f.w / p.page_rect.w, f.h / p.page_rect.h)
end
-- two fingers: "spread" and "pinch" in a moment, or slowly
local function fingers(p, kind, pos, span, slow, to)
    local ges = { ges = kind, pos = pos, start_span = span and span[1], span = span and span[2], end_pos = to }
    if not slow then return p:onTwoFingersFast(nil, ges) end
    ges.ges = ({ spread = "outward_pan", pinch = "inward_pan", two_finger_swipe = "two_finger_pan" })[kind]
    if to then ges.start_pos, ges.pos, ges.end_pos = pos, to, nil end
    p:onTwoFingers(nil, ges)
    return p:onTwoFingersUp()
end

TestRunner:test("Zoom in brings what is framed nearer, drawn anew from the file; Zoom out shows the page again", function()
    local p = open(pdf())
    TestRunner:assertFalse(button(p, "Zoom in").enabled_func(), "nothing is framed yet")
    drag(p, at(p, 0.4, 0.5), at(p, 0.55, 0.55))
    TestRunner:assertTrue(button(p, "Zoom in").enabled_func())
    local whole = p.page_rect.w
    button(p, "Zoom in").callback()
    TestRunner:assertTrue(p.window ~= nil and p.window.x0 < 0.4 and p.window.x1 > 0.55, window(p))
    TestRunner:assertTrue(math.abs(fills(p) - 2 / 3) < 0.02, "it fills two thirds of the view: " .. fills(p))
    TestRunner:assertTrue(p:pageSize() / whole > 4, "more than four times as large")
    TestRunner:assertTrue(p.page_rect.w > 900 and p.page_rect.h > 1000, "the view is as large as the screen lets it be")
    TestRunner:assertEqual(string.format("%d %d %dx%d", drawn.rect.x, drawn.rect.y, drawn.rect.w, drawn.rect.h),
        string.format("%d %d %dx%d", math.floor(p.window.x0 * 600 * drawn.zoom), math.floor(p.window.y0 * 800 * drawn.zoom),
            p.page_rect.w, p.page_rect.h), "that part of the page is drawn, at its own size")
    near(p.frame, { 0.4, 0.5, 0.55, 0.55 }, "the frame is where it was on the page")
    -- (the picture is made from the file as before: nothing of the view is in it)
    button(p, "Use this area").callback()
    TestRunner:assertTrue(math.abs(picks[1].record.w - 360) <= 6 and math.abs(picks[1].record.h - 160) <= 6,
        picks[1].record.w .. "x" .. picks[1].record.h .. ", as without it")
    TestRunner:assertEqual(button(p, "Zoom in"), nil)
    button(p, "Zoom out").callback()
    TestRunner:assertEqual(window(p) .. " " .. p.page_rect.w, "all of it " .. whole)
    TestRunner:assertTrue(button(p, "Zoom in") ~= nil)
    -- a very small thing: no nearer than six times
    drag(p, at(p, 0.7, 0.8), at(p, 0.75, 0.82))
    p:zoomIn()
    TestRunner:assertEqual(p.times, 6)
    p:close()
end)

TestRunner:test("there a finger's way is a small one on the page", function()
    local p = open(pdf())
    drag(p, at(p, 0.4, 0.5), at(p, 0.6, 0.6))
    local w0 = p:pageSize()
    p:zoomIn()
    local times = p:pageSize() / w0
    TestRunner:assertTrue(times > 3, "times " .. times)
    local corner = at(p, 0.6, 0.6)
    drag(p, corner, Geom:new{ x = corner.x + 45, y = corner.y - 45 })
    local r = p:pageSize()
    TestRunner:assertTrue(math.abs((p.frame.x1 - 0.6) * r - 45) < 1.5, "the corner went as far as the finger, seen there")
    TestRunner:assertTrue((p.frame.x1 - 0.6) * w0 < 15, "which is less than a third of it on the page as it was")
    near(p.frame, { 0.4, 0.5, p.frame.x1, p.frame.y1 })
    -- a tap beside a point takes it there, to the pixel of this view
    corner = at(p, p.frame.x0, p.frame.y0)
    local from = p.frame.x0
    p:onPageTap(nil, { pos = Geom:new{ x = corner.x - 20, y = corner.y - 12 } })
    TestRunner:assertTrue(math.abs((from - p.frame.x0) * r - 20) < 1.5, round(p.frame))
    p:close()
end)

TestRunner:test("a frame that is large already: the page comes nearer at the point that was touched last", function()
    local p = open(pdf())
    drag(p, at(p, 0.1, 0.1), at(p, 0.9, 0.8))
    p:zoomIn()
    local w = p.window
    TestRunner:assertTrue(math.abs(p.times - 2.5) < 1e-6 and w.x1 > 0.9 and w.y1 > 0.8 and w.x0 < 0.9 and w.y0 < 0.8,
        "the corner where the finger went up: " .. window(p))
    p:zoomOut()
    drag(p, at(p, 0.1, 0.3), at(p, 0.05, 0.3))
    p:zoomIn()
    w = p.window
    TestRunner:assertTrue(w.x0 < 0.05 and w.y0 < 0.45 and w.y1 > 0.45, "the middle of the side that was moved: " .. window(p))
    p:close()
end)

TestRunner:test("the view goes along with what is moved in it, once it comes near the edge", function()
    local p = open(pdf())
    drag(p, at(p, 0.4, 0.5), at(p, 0.5, 0.54))
    p:zoomIn()
    local w, count = p.window, drawn
    drag(p, at(p, 0.45, 0.54), at(p, 0.45, 0.545))
    TestRunner:assertTrue(p.window == w and drawn == count, "room on every side: nothing is drawn again")
    -- its right side to the edge of the view
    local side = at(p, p.frame.x1, 0.52)
    drag(p, side, Geom:new{ x = p.page_rect.x + p.page_rect.w - 4, y = side.y })
    TestRunner:assertTrue(p.window ~= w, "the view went along")
    local f = p:onScreen(p.frame)
    TestRunner:assertTrue(p.page_rect.x + p.page_rect.w - f.x - f.w >= 36 and f.x - p.page_rect.x >= 36, "a finger's room on both sides")
    -- the whole frame moved out of sight comes back into it
    drag(p, at(p, (p.frame.x0 + p.frame.x1) / 2, 0.52), Geom:new{ x = p.page_rect.x + 10, y = p.page_rect.y + 10 })
    f = p:onScreen(p.frame)
    TestRunner:assertTrue(f.x >= p.page_rect.x and f.y >= p.page_rect.y, "after the frame as a whole too")
    p:close()
end)

TestRunner:test("two fingers: apart brings the page nearer there, together takes it back, quick or slow", function()
    for _idx, slow in ipairs({ false, true }) do
        local p = open(pdf())
        fingers(p, "spread", at(p, 0.25, 0.75), { 100, 300 }, slow)
        TestRunner:assertTrue(math.abs(p.times - 3) < 1e-6, "three times as far apart: three times as near")
        TestRunner:assertTrue(math.abs((p.window.x0 + p.window.x1) / 2 - 0.25) < 0.01 and math.abs((p.window.y0 + p.window.y1) / 2 - 0.75) < 0.01,
            "around the place between them: " .. window(p))
        TestRunner:assertEqual(p.frame, nil, "nothing is framed by it")
        fingers(p, "spread", at(p, 0.25, 0.75), { 100, 900 }, slow)
        TestRunner:assertEqual(p.times, 6, "no nearer than that")
        fingers(p, "pinch", at(p, 0.25, 0.75), { 300, 100 }, slow)
        TestRunner:assertTrue(math.abs(p.times - 2) < 1e-6)
        fingers(p, "pinch", at(p, 0.25, 0.75), { 300, 100 }, slow)
        TestRunner:assertEqual(window(p), "all of it")
        fingers(p, "pinch", at(p, 0.25, 0.75), { 300, 100 }, slow)
        TestRunner:assertEqual(window(p), "all of it", "and no farther")
        -- a KOReader that does not say how far apart they were
        fingers(p, "spread", at(p, 0.5, 0.5), nil, slow)
        TestRunner:assertEqual(p.times, 2.5)
        -- side by side: the view moves the other way than the page goes
        local w, h = p:pageSize()
        local before = p.window
        fingers(p, "two_finger_swipe", at(p, 0.5, 0.5), nil, slow, Geom:new{ x = at(p, 0.5, 0.5).x - 90, y = at(p, 0.5, 0.5).y + 60 })
        TestRunner:assertTrue(math.abs(p.window.x0 - before.x0 - 90 / w) < 0.002 and math.abs(p.window.y0 - before.y0 + 60 / h) < 0.002, window(p))
        p:zoomOut()
        fingers(p, "two_finger_swipe", at(p, 0.5, 0.5), nil, slow, at(p, 0.2, 0.2))
        TestRunner:assertEqual(window(p), "all of it", "the whole page has nowhere to go")
        p:onTwoFingersUp()
        p:close()
    end
end)

TestRunner:test("fingers that rested before they moved: KOReader's other names for the same", function()
    local p = open(pdf())
    drag(p, at(p, 0.2, 0.2), at(p, 0.6, 0.6))
    local frame = p.frame
    -- a hold and its way, with how far apart the two are: no drag of one finger
    local function rested(from, to, start_span, span, release)
        p:onHoldStart(nil, { pos = from })
        p:onHoldMove(nil, { ges = "hold_pan", pos = from, end_pos = to, start_span = start_span, span = span })
        TestRunner:assertEqual(p.frame, frame, "the frame does not move with them")
        p:onTwoFingersUp(nil, { ges = release })
        TestRunner:assertEqual(tostring(p.drag) .. " " .. tostring(p.drag_from) .. " " .. tostring(p.two_fingers), "nil nil nil")
    end
    rested(at(p, 0.5, 0.5), at(p, 0.5, 0.5), 100, 300, "two_finger_hold_pan_release")
    TestRunner:assertTrue(p.window ~= nil and math.abs(p.times - 3) < 1e-6, "apart")
    rested(at(p, 0.5, 0.5), at(p, 0.5, 0.5), 300, 100, "two_finger_pan_release")
    TestRunner:assertEqual(window(p), "all of it", "together")
    rested(at(p, 0.5, 0.5), at(p, 0.5, 0.5), 100, 300, "rotate")
    TestRunner:assertTrue(p.window ~= nil, "apart, one of them where it was")
    -- side by side
    local before, w = p.window, p:pageSize()
    local from = at(p, 0.5, 0.5)
    p:onTwoFingers(nil, { ges = "two_finger_hold_pan", start_pos = from, pos = Geom:new{ x = from.x - 90, y = from.y } })
    p:onTwoFingersUp()
    TestRunner:assertTrue(math.abs(p.window.x0 - before.x0 - 90 / w) < 0.002, window(p))
    -- two that rest and go up again: nothing, and what the first began is gone
    before = p.window
    p:onHoldStart(nil, { pos = from })
    p:onTwoFingersUp(nil, { ges = "two_finger_hold_release" })
    TestRunner:assertTrue(p.window == before and p.frame == frame and p.drag_from == nil)
    -- a KOReader that says how far apart they are, not how far they were
    p:onTwoFingers(nil, { ges = "hold_pan", span = 200, pos = from })
    p:onTwoFingersUp()
    TestRunner:assertTrue(p.window == before, "it cannot be told which way: the view stays")
    -- one finger that rested draws and moves as ever
    p:zoomOut()
    p:onHoldStart(nil, { pos = at(p, 0.7, 0.7) })
    p:onHoldMove(nil, { ges = "hold_pan", pos = at(p, 0.9, 0.9) })
    p:onHoldEnd(nil, { pos = at(p, 0.9, 0.9) })
    near(p.frame, { 0.7, 0.7, 0.9, 0.9 })
    p:close()
end)

TestRunner:test("what the first finger had begun before the second came is taken back", function()
    local p = open(pdf())
    drag(p, at(p, 0.2, 0.2), at(p, 0.6, 0.6))
    local before = p.frame
    p:onDragMove(nil, { pos = at(p, 0.9, 0.9), start_pos = at(p, 0.7, 0.7) })
    TestRunner:assertTrue(p.frame ~= before)
    fingers(p, "spread", at(p, 0.5, 0.5), { 100, 250 }, true)
    TestRunner:assertEqual(p.frame, before, "the frame is the one that stood")
    TestRunner:assertEqual(tostring(p.drag) .. " " .. tostring(p.drag_from), "nil nil")
    drag(p, at(p, 0.45, 0.45), at(p, 0.55, 0.55))
    near(p.frame, { 0.3, 0.3, 0.7, 0.7 }, "and the next finger starts anew")
    p:close()
end)

TestRunner:test("a tap in a zoomed view: what is there is framed, and all of it is shown", function()
    local block = { x0 = 0.45, y0 = 0.48, x1 = 0.55, y1 = 0.52 }
    local ui = pdf{ getPageBlock = function() return block end }
    local p = open(ui)
    fingers(p, "spread", at(p, 0.5, 0.5), { 100, 300 })
    local w = p.window
    p:onPageTap(nil, { pos = at(p, 0.5, 0.5) })
    near(p.frame, { 0.442, 0.474, 0.558, 0.526 })
    TestRunner:assertTrue(p.window == w, "it is in the view")
    block = { x0 = 0.3, y0 = 0.4, x1 = 0.7, y1 = 0.6 }
    p:onPageTap(nil, { pos = at(p, 0.5, 0.61) })
    near(p.frame, { 0.292, 0.394, 0.708, 0.606 })
    TestRunner:assertTrue(p.window ~= w and p.times > 1.3 and p.times < 3 and p.window.x0 < 0.292 and p.window.x1 > 0.708, "larger: farther " .. window(p))
    block = { x0 = 0.1, y0 = 0.1, x1 = 0.9, y1 = 0.9 }
    p:onPageTap(nil, { pos = at(p, 0.5, 0.65) })
    TestRunner:assertEqual(window(p), "all of it", "most of the page: the page")
    p:close()
end)

TestRunner:test("the frame may reach past the view: nothing is drawn outside the page's place", function()
    local p = open(pdf())
    drag(p, at(p, 0.1, 0.1), at(p, 0.9, 0.9))
    p:zoomIn()
    local target = BB.new(1000, 1400)
    p:paintPage(target)
    local a, seen = p.area, 0
    for _idx, d in ipairs(target.did) do
        if d[1] == "paintRect" or d[1] == "lightenRect" then
            seen = seen + 1
            TestRunner:assertTrue(d[2] >= a.x and d[3] >= a.y and d[2] + d[4] <= a.x + a.w and d[3] + d[5] <= a.y + a.h and d[4] > 0 and d[5] > 0,
                table.concat({ d[1], d[2], d[3], d[4], d[5] }, " "))
        end
    end
    TestRunner:assertTrue(seen > 4)
    p:close()
end)

TestRunner:test("every kind of page has its zoomed view", function()
    -- an EPUB: the page as crengine shows it, cut under KOReader's line and enlarged
    local p = open(epub())
    fingers(p, "spread", at(p, 0.5, 0.5), { 100, 200 })
    TestRunner:assertTrue(p.window ~= nil and p.page_bb ~= nil)
    TestRunner:assertTrue(p.page_rect.w > 900 and p.page_rect.h > 1000, p.page_rect.w .. "x" .. p.page_rect.h)
    p:close()
    local view = PageCapture.open(epub())
    local bb = view:draw(1000, 1360, { x0 = 0.25, y0 = 0.5, x1 = 0.75, y1 = 1 })
    TestRunner:assertEqual(bb.w .. "x" .. bb.h, "1000x1360", "twice as large")
    bb:free()
    -- a picture file opened as a book: cut out of the picture, in its own pixels
    local cut
    local pic = pdf{ is_pic = true, getNativePageDimensions = function() return { w = 400, h = 600 } end }
    pic.document._document.openPage = function()
        return { image_bb = BB.new(400, 600, BB.TYPE_BBRGB24), close = function(self) self.image_bb:free() end }
    end
    local scale = package.loaded["ui/renderimage"].scaleBlitBuffer
    package.loaded["ui/renderimage"].scaleBlitBuffer = function(self, source, w, h) cut = source return scale(self, source, w, h) end
    view = PageCapture.open(pic)
    bb = view:draw(1000, 1200, { x0 = 0.5, y0 = 0.5, x1 = 1, y1 = 1 })
    package.loaded["ui/renderimage"].scaleBlitBuffer = scale
    TestRunner:assertEqual(cut.w .. "x" .. cut.h .. " from " .. cut.did[1][5] .. "," .. cut.did[1][6], "200x300 from 200,300")
    TestRunner:assertEqual(bb.w .. "x" .. bb.h, "800x1200")
    bb:free()
end)

--------------------------------------------------------------------------------
print("\n  [the screen: its buttons, keys, a turn, the end]")

TestRunner:test("Whole page and Use this area hand over a picture; a failure is said", function()
    local p = open(pdf())
    button(p, "Whole page").callback()
    TestRunner:assertEqual(picks[1].record.kind, "page")
    drag(p, at(p, 0.2, 0.3), at(p, 0.7, 0.6))
    button(p, "Use this area").callback()
    TestRunner:assertEqual(picks[2].record.kind, "area")
    renderer.fails = true
    button(p, "Whole page").callback()
    renderer.fails = nil
    TestRunner:assertEqual(#picks, 2)
    TestRunner:assertEqual(shown[#shown].text, "The image could not be made.")
    -- where the menu on a pick stands: beside the frame, where that is on the screen, and
    -- nowhere for a page with nothing framed
    local from, to = at(p, 0.2, 0.3), at(p, 0.7, 0.6)
    local box = p:boxes()[1]
    TestRunner:assertTrue(math.abs(box.x - from.x) <= 1 and math.abs(box.y - from.y) <= 1
        and math.abs(box.x + box.w - to.x) <= 1 and math.abs(box.y + box.h - to.y) <= 1,
        box.x .. "," .. box.y .. " " .. box.w .. "x" .. box.h)
    button(p, "Whole page").callback()
    p:close()
    p = open(pdf())
    TestRunner:assertEqual(p:boxes(), nil)
    p:close()
end)

TestRunner:test("two pages on the screen: a button for the other one", function()
    local ui = pdf()
    ui.view.page_scroll = true
    ui.view.page_states = { { page = 7, visible_area = { w = 600, h = 300 } }, { page = 8, visible_area = { w = 600, h = 500 } } }
    local p = open(ui)
    TestRunner:assertEqual(p.view.page, 8)
    drag(p, at(p, 0.2, 0.3), at(p, 0.7, 0.6))
    button(p, "Page 7").callback()
    TestRunner:assertEqual(p.view.page .. " " .. tostring(p.frame) .. " " .. p.state, "7 nil empty", "that page, with nothing framed")
    TestRunner:assertTrue(button(p, "Page 8") ~= nil, "and the way back")
    p:close()
end)

TestRunner:test("each button of the row is as wide as its label asks where an even share is too small", function()
    local function widths(w, two)
        screen.w = w
        local ui = pdf()
        if two then
            ui.view.page_scroll = true
            ui.view.page_states = { { page = 7, visible_area = { w = 600, h = 300 } }, { page = 8, visible_area = { w = 600, h = 500 } } }
        end
        local p = open(ui)
        local list, sum = {}, 0
        for i, b in ipairs(p.bar.buttons[1]) do list[i], sum = tostring(b.width), sum + (b.width or 0) end
        p:close()
        screen.w = 1000
        return table.concat(list, " "), sum
    end
    -- (a stand-in's label is 10 wide for each letter, 4 more for its sides)
    TestRunner:assertEqual(widths(1000, true), "nil nil nil nil nil", "KOReader's even row does")
    local list, sum = widths(600, true)
    TestRunner:assertEqual(list, "93 133 103 93 163", "Page 7, Whole page, Zoom in, Cancel, Use this area")
    TestRunner:assertTrue(sum <= 600 - 2 * 5 - 4, "and they fit, with the lines between")
    TestRunner:assertEqual(widths(400, true), "nil nil nil nil nil", "no room for the labels: KOReader draws them smaller")
end)

TestRunner:test("what is handed in stands framed from the start, and is still what it was", function()
    local p = open(pdf(), { page = 9, what = { frame = { x0 = 0.1, y0 = 0.2, x1 = 0.9, y1 = 0.3 } } })
    TestRunner:assertEqual(p.view.page .. " " .. p.state, "9 drawn")
    button(p, "Use this area").callback()
    TestRunner:assertEqual(picks[1].record.page .. " " .. tostring(picks[1].record.unit), "9 nil")
    p:close()
    -- a held word, and the page it was found on: nothing is looked for twice
    local rows, ui = printed(), pdf()
    local view = PageCapture.open(ui, 9)
    local word = view:wordAt(middle(rows[2][3]))
    drawings = {}
    p = open(ui, { page = 9, view = view, what = view:between(word, word) })
    TestRunner:assertEqual(p.view, view)
    TestRunner:assertEqual(view:ahead(), false, "all is there for the first tap")
    TestRunner:assertEqual(#drawings, 1, "the page for the screen, and no small one to look at")
    TestRunner:assertTrue(p.state == "drawn" and closely(p.frame, rows[2][3]), round(p.frame))
    button(p, "Use this area").callback()
    TestRunner:assertEqual(picks[1].record.unit .. " " .. picks[1].record.words, "word 1", "so the dictionaries can have it")
    -- its frame moved, it is what stands in it now
    local f = p.frame
    p:onDragMove(nil, { pos = at(p, f.x1, f.y1), start_pos = at(p, f.x1, f.y1) })
    TestRunner:assertEqual(p.drawn, true)
    p:close()
    looksLike(nil)
end)

-- A key as KOReader hands it over: the row of buttons first, then the screen.
-- Returns who took it.
local function press(p, name)
    for who, w in ipairs({ p.bar, p }) do
        for id, seq in pairs(w.key_events or {}) do
            if seq[1][1] == name then
                if who == 1 then return "the buttons" end
                p["on" .. (seq.event or id)](p, seq.args)
                return "the page"
            end
        end
    end
end

TestRunner:test("with keys and no touch: one corner, then the other, then the picture", function()
    touch, keys, dpad = false, true, true
    local p = open(pdf())
    TestRunner:assertEqual(p.state .. " " .. round(p.frame), "key_tl 0.000 0.000 1.000 1.000")
    TestRunner:assertEqual(p.ges_events and next(p.ges_events), nil)
    for _i = 1, 10 do TestRunner:assertEqual(press(p, "Right"), "the page", "the arrow moves the corner, not the buttons' focus") end
    for _i = 1, 5 do press(p, "Down") end
    TestRunner:assertTrue(math.abs(p.frame.x0 * p.page_rect.w - 100) < 0.1 and math.abs(p.frame.y0 * p.page_rect.h - 50) < 0.1, round(p.frame))
    TestRunner:assertEqual(press(p, "Press"), "the page", "the middle key presses no button")
    TestRunner:assertEqual(p.state, "key_br")
    press(p, "Left")
    TestRunner:assertTrue(math.abs((1 - p.frame.x1) * p.page_rect.w - 10) < 0.1)
    press(p, "Up")
    TestRunner:assertTrue(math.abs((1 - p.frame.y1) * p.page_rect.h - 10) < 0.1)
    press(p, "Press")
    TestRunner:assertEqual(#picks, 1, "the middle key uses it")
    p:onClose()
    TestRunner:assertEqual(cancelled, 1)
    touch, keys, dpad = true, false, false
end)

TestRunner:test("with keys the frame goes to whole words too, unless it is all of the page", function()
    touch, keys, dpad = false, true, true
    local rows = printed()
    local p = open(pdf())
    press(p, "Press")
    press(p, "Press")
    TestRunner:assertEqual(picks[1].record.kind .. " " .. tostring(picks[1].record.words), "page nil")
    p:onClose()
    p = open(pdf(), { what = { out = { {} }, frame = { x0 = middle(rows[2][2]) - 0.01, y0 = rows[2][2].t / 800, x1 = rows[2][5].r / 600, y1 = rows[2][2].b / 800 } } })
    TestRunner:assertEqual(p.state .. " " .. tostring(p.picked), "key_tl nil", "the crosses move a plain frame")
    press(p, "Press")
    press(p, "Press")
    TestRunner:assertEqual(picks[1].record.kind .. " " .. picks[1].record.words, "area 4")
    p:onClose()
    touch, keys, dpad = true, false, false
    looksLike(nil)
end)

TestRunner:test("with keys and a touch screen the keys work the buttons, as in every window of KOReader's", function()
    touch, keys, dpad = true, true, true
    local p = open(pdf())
    TestRunner:assertEqual(p.state .. " " .. tostring(p.frame), "empty nil")
    TestRunner:assertEqual(press(p, "Right") .. ", " .. press(p, "Press"), "the buttons, the buttons")
    p:onClose()
    touch, keys, dpad = true, false, false
end)

TestRunner:test("the page keys zoom, and the crosses then move in small steps with the view behind them", function()
    touch, keys, dpad = false, true, true
    local p = open(pdf())
    for _i = 1, 8 do press(p, "Right") press(p, "Down") end
    local step = p.frame.x0 / 8
    TestRunner:assertEqual(press(p, "PgFwd"), "the page")
    TestRunner:assertTrue(p.window ~= nil and p.window.x0 <= p.frame.x0 and p.window.y0 <= p.frame.y0, "nearer, at the cross: " .. window(p))
    -- and nearer once more, still at the cross, however far it is from the view's middle
    press(p, "PgFwd")
    TestRunner:assertTrue(p.times == 6 and p.window.x0 <= p.frame.x0 and p.window.y0 <= p.frame.y0, "nearer still, at the cross: " .. window(p))
    press(p, "PgBack")
    local before = p.frame.x0
    press(p, "Right")
    TestRunner:assertTrue(p.frame.x0 - before < step / 2, "a smaller step on the page")
    local moved = p.window
    for _i = 1, 80 do press(p, "Right") end
    TestRunner:assertTrue(p.window.x0 > moved.x0 and p.window.x1 > p.frame.x0, "the view goes along")
    press(p, "Press")
    TestRunner:assertEqual(p.cross, "br")
    TestRunner:assertTrue(p.window.x1 >= 0.999 and p.window.y1 >= 0.999, "to the other corner too: " .. window(p))
    press(p, "PgFwd")
    TestRunner:assertEqual(p.times, 6)
    press(p, "PgBack")
    press(p, "PgBack")
    TestRunner:assertEqual(window(p), "all of it")
    press(p, "PgBack")
    p:onClose()
    -- on a reader with a touch screen and page keys: what is framed, as the button does
    touch, keys, dpad = true, true, false
    p = open(pdf())
    TestRunner:assertEqual(press(p, "PgFwd"), "the page")
    TestRunner:assertEqual(window(p), "all of it", "nothing is framed yet")
    drag(p, at(p, 0.4, 0.5), at(p, 0.5, 0.54))
    press(p, "PgFwd")
    TestRunner:assertTrue(p.window ~= nil)
    p:onClose()
    touch, keys, dpad = true, false, false
end)

TestRunner:test("on a turned screen the frame stays on the page, and a menu above it is closed", function()
    local p = open(pdf())
    drag(p, at(p, 0.2, 0.3), at(p, 0.7, 0.6))
    p:zoomIn()
    local over = 0
    p.over = function() over = over + 1 end
    screen.w, screen.h = 1400, 1000
    p:onScreenResize()
    p:onScreenResize()
    TestRunner:assertEqual(#later, 1, "once for one turn")
    later[1]()
    TestRunner:assertEqual(over, 1)
    near(p.frame, { 0.2, 0.3, 0.7, 0.6 })
    TestRunner:assertEqual(p.dimen.w, 1400)
    TestRunner:assertEqual(window(p), "all of it", "a zoomed view was made for the other screen")
    TestRunner:assertEqual(shown[#shown], p, "on top again")
    TestRunner:assertTrue(p.page_bb ~= nil and not p.page_bb.freed, "with its page")
    screen.w, screen.h = 1000, 1400
    p:close()
    -- closed before the turn is done
    p = open(pdf())
    p:onScreenResize()
    p:close()
    later[1]()
    TestRunner:assertEqual(#shown, 0, "a closed screen stays closed")
end)

TestRunner:test("a turned flowing book holds another piece of it: nothing is framed any more", function()
    local p = open(epub())
    drag(p, at(p, 0.2, 0.3), at(p, 0.7, 0.6))
    p:onScreenResize()
    later[1]()
    TestRunner:assertEqual(tostring(p.frame) .. " " .. p.state, "nil empty")
    p:close()
end)

TestRunner:test("Cancel tells the opener, a close does not, and every buffer is freed", function()
    local before = alive
    local p = open(pdf())
    button(p, "Cancel").callback()
    TestRunner:assertEqual(cancelled, 1)
    TestRunner:assertEqual(#shown, 0)
    p = open(pdf())
    drag(p, at(p, 0.2, 0.3), at(p, 0.7, 0.6))
    p:zoomIn()
    drag(p, at(p, 0.7, 0.6), at(p, 0.95, 0.9))
    p:close()
    p:close()
    TestRunner:assertEqual(cancelled, 0)
    TestRunner:assertEqual(alive, before, "no buffer of ours is left")
end)

TestRunner:test("the page is drawn with the frame over it, faded outside but not while it is dragged", function()
    local p = open(pdf())
    local function names(bb)
        local n = {}
        for _idx, d in ipairs(bb.did) do n[d[1]] = (n[d[1]] or 0) + 1 end
        return n
    end
    local target = BB.new(1000, 1400)
    p:paintPage(target)
    TestRunner:assertEqual(names(target).blitFrom .. " " .. names(target).paintBorder .. " " .. tostring(names(target).lightenRect), "1 1 nil")
    drag(p, at(p, 0.2, 0.3), at(p, 0.7, 0.6))
    target = BB.new(1000, 1400)
    p:paintPage(target)
    TestRunner:assertEqual(names(target).lightenRect, 4, "above, below and beside")
    TestRunner:assertEqual(names(target).paintRect, 24, "a white line and a black one on each side, eight points of two squares")
    now = now + 1
    p:onDragMove(nil, { pos = at(p, 0.9, 0.9), start_pos = at(p, 0.7, 0.6) })
    target = BB.new(1000, 1400)
    p:paintPage(target)
    TestRunner:assertEqual(tostring(names(target).lightenRect) .. " " .. tostring(names(target).paintRect), "nil 8", "its lines alone")
    p:close()
end)

TestRunner:test("one name at every door: the highlight menu's button and the panel's are called as the tool is", function()
    TestRunner:assertEqual(require("koassistant.prompts.actions").getById("page_select").text, PagePicker.NAME)
    TestRunner:assertEqual(require("koassistant.ui.panel_tiles").get({}, "select_from_page").name, PagePicker.NAME)
end)

--------------------------------------------------------------------------------
print("\n  [the same touch on the book's own page (page_hold.lua, B1039)]")

-- What the reader picked, for all books or for this one, and what the bypasses do
local mode, layer, reader = "no_text", "book", {}
standIn("koassistant.books.book_settings", { resolvePageHold = function() return mode, layer end })
standIn("koassistant.storage.doc_settings", { resolve = function() return {} end })
standIn("device/gesturedetector", { LONG_HOLD_INTERVAL_S = 3 })
standIn("koassistant.prompts.action_service", { takesPicture = function(action) return not action.blind end })
-- The menu and the run it leads to: what they were handed
local menus, runs, refused = {}, {}, false
standIn("koassistant.ui.picture_menu", {
    show = function(_plugin, pick, picker) menus[#menus + 1] = { pick = pick, picker = picker } end,
    run = function(_plugin, action, pick) runs[#runs + 1] = { id = action.id, pick = pick } end,
    chat = function(_plugin, pick) runs[#runs + 1] = { id = "the input window", pick = pick } end,
    pick = function(_plugin, page, what) menus.opened = { page = page, what = what } end,
    refused = function() return refused end,
})
local UI = package.loaded["ui/uimanager"]
local clock = {}
UI.unschedule = function(_self, fn) clock[fn] = nil end
local PageHold = require("koassistant.ui.page_hold")
local SelectionMark = require("koassistant.ui.selection_mark")

--- KOReader's highlight module, as far as a touch on a page goes: what it was asked, in turn
local Highlight = {}
Highlight.__index = Highlight
function Highlight:clear()
    self.view.highlight.temp = {}
    if self.hold_pos then self.hold_pos, self.selected_text = nil, nil end
end
function Highlight:_resetHoldTimer(clear)
    self.long_hold_reached_action = self.long_hold_reached_action or function() self.long_hold_reached = true end
    UI:unschedule(self.long_hold_reached_action)
    self.long_hold_reached = false
    if not clear then self.did[#self.did + 1] = "KOReader's clock" end
end
function Highlight:onHold(_arg, ges)
    self.did[#self.did + 1] = "hold " .. ges.pos.x .. "," .. ges.pos.y .. (self.panel_zoom_enabled and " (panel)" or "")
    if not self.finds then return false end
    self.hold_pos, self.selected_text = ges.pos, { text = "" }
    return true
end
function Highlight:onHoldPan(_arg, ges)
    self.did[#self.did + 1] = "pan " .. ges.pos.x .. "," .. ges.pos.y
    return true
end
function Highlight:onHoldRelease()
    self.did[#self.did + 1] = "release" .. (self.long_hold_reached and ", very long" or "")
    return true
end

--- The reader on the printed page: 600 by 800 points, on the screen a half larger and 50 down
local function onBook(more)
    local ui = pdf{ configurable = {}, getPageTextBoxes = function() return nil end,
        getPanelFromPage = function() return plot end }
    for k, v in pairs(more or {}) do ui.document[k] = v end
    ui.getCurrentPage = function() return ui.view.state.page end
    ui.view.highlight = { temp = {}, disabled = false }
    ui.view.view_modules = {}
    ui.view.registerViewModule = function(self, name, module) self.view_modules[name] = module end
    ui.view.screenToPageTransform = function(self, pos)
        local x, y = pos.x / 1.5, (pos.y - 50) / 1.5
        if x < 0 or y < 0 or x > 600 or y > 800 then return nil end
        return { x = x, y = y, page = self.state.page, zoom = 1.5 }
    end
    ui.view.pageToScreenTransform = function(_self, _page, rect)
        return Geom:new{ x = rect.x * 1.5, y = rect.y * 1.5 + 50, w = rect.w * 1.5, h = rect.h * 1.5 }
    end
    ui.highlight = setmetatable({ ui = ui, view = ui.view, did = {}, finds = true }, Highlight)
    local plugin = { ui = ui,
        settings = { readSetting = function() return reader end },
        action_service = { getAction = function(_self, _context, id)
            if id == "selection_chat" then return { id = id, blind = true, bypass_too = true, local_handler = id } end
            return { id = id, blind = id == "blind" }
        end },
        nativeMethod = function(obj, name, kept)
            if type(kept) == "function" then return kept end
            return getmetatable(obj)[name]
        end }
    PageHold.install(plugin)
    menus, runs, refused, reader, mode, layer = {}, {}, false, {}, "no_text", "book"
    UI.scheduleIn = function(_self, s, fn) clock[fn] = s end
    return ui, plugin, ui.highlight
end
local function finger(x, y) return { ges = "hold", pos = Geom:new{ x = math.floor(x * 900 + 0.5), y = math.floor(y * 1200 + 50.5) } } end
local function said(hl)
    local all = table.concat(hl.did, "; ")
    hl.did = {}
    return all
end
-- What is marked on the page: words as KOReader marks them, or a line around a part
local function marked(ui)
    local cur = SelectionMark.current
    if not cur then return "nothing" end
    if cur.kind == "area" then return "a part" end
    assert(ui.view.highlight.temp[cur.page] == cur.boxes, "KOReader draws it")
    return cur.kind .. " " .. #cur.boxes .. " on " .. cur.page
end

TestRunner:test("whose a long press is", function()
    local asked
    local function takes(state)
        asked = 0
        state.has_text = function() asked = asked + 1 return state.text or false end
        return tostring(PageHold.takes(state)) .. " " .. asked
    end
    TestRunner:assertEqual(takes{ mode = "off" }, "false 0")
    TestRunner:assertEqual(takes{ mode = "no_text" }, "true 1")
    TestRunner:assertEqual(takes{ mode = "no_text", text = true }, "false 1", "a page with text is KOReader's")
    TestRunner:assertEqual(takes{ mode = "always", text = true }, "true 0", "nothing to ask the page")
    -- KOReader's own: nothing on a long press, the end of a highlight it waits for, a page laid out anew
    for _idx, key in ipairs({ "disabled", "select_mode", "reflow" }) do
        TestRunner:assertEqual(takes{ mode = "always", by_book = true, [key] = true }, "false 0", key)
    end
    -- its Panel zoom, on for comics as shipped: only a choice made for the book itself goes before it
    TestRunner:assertEqual(takes{ mode = "always", panel_zoom = true }, "false 0")
    TestRunner:assertEqual(takes{ mode = "always", panel_zoom = true, by_book = true }, "true 0")
end)

TestRunner:test("off, on a page with text and beside the page, KOReader's functions run as they were called", function()
    printed()
    local ui, _plugin, hl = onBook()
    mode = "off"
    TestRunner:assertEqual(hl:onHold(nil, finger(0.5, 0.2)), true, "its answer")
    hl:onHoldPan(nil, finger(0.6, 0.2))
    hl:onHoldRelease()
    TestRunner:assertEqual(said(hl), "hold 450,290; pan 540,290; release")
    hl.finds = false
    TestRunner:assertEqual(hl:onHold(nil, finger(0.5, 0.2)), false, "and this one")
    mode = "no_text"
    ui.document.getPageTextBoxes = function() return { {}, {} } end
    hl.did = {}
    hl:onHold(nil, finger(0.5, 0.2))
    TestRunner:assertEqual(said(hl), "hold 450,290", "a page with text")
    -- text KOReader is told not to use counts as none
    ui.document.configurable.forced_ocr = 1
    hl:onHold(nil, finger(0.5, 0.2))
    TestRunner:assertEqual(said(hl), "")
    hl:onHoldRelease()
    -- (the finger is on the bar under the page)
    hl:onHold(nil, { pos = Geom:new{ x = 450, y = 1300 } })
    hl:onHoldRelease()
    TestRunner:assertEqual(said(hl), "hold 450,1300; release")
    PageHold.forget()
    looksLike(nil)
end)

TestRunner:test("another plugin's own function, put on KOReader's class later, is the one that runs; one book, one wrapper", function()
    printed()
    local _ui, plugin, hl = onBook()
    mode = "off"
    local wrapped = hl.onHold
    PageHold.install(plugin)
    TestRunner:assertEqual(hl.onHold, wrapped)
    local own = Highlight.onHold
    Highlight.onHold = function(self) self.did[#self.did + 1] = "theirs" return true end
    hl:onHold(nil, finger(0.5, 0.2))
    Highlight.onHold = own
    TestRunner:assertEqual(said(hl), "theirs")
    -- a book whose text flows, and no book
    local flowing = { ui = { highlight = setmetatable({}, Highlight) } }
    PageHold.install(flowing)
    PageHold.install({ ui = {} })
    TestRunner:assertEqual(rawget(flowing.ui.highlight, "onHold"), nil)
    looksLike(nil)
end)

TestRunner:test("the word under the finger is marked at once, and taken with all it can mean when the finger is up", function()
    local rows = printed()
    local ui, _plugin, hl = onBook()
    local alive_before = alive
    hl.selected_text = { text = "an older one" }
    TestRunner:assertEqual(hl:onHold(nil, finger(middle(rows[2][3]))), true)
    TestRunner:assertEqual(marked(ui), "boxes 1 on 7")
    local box = SelectionMark.current.boxes[1]
    TestRunner:assertTrue(closely(Frame.ofRect(box, 600, 800), rows[2][3]), "around the word, in the page's own measure")
    TestRunner:assertEqual(tostring(hl.hold_pos) .. " " .. tostring(hl.selected_text), "nil nil", "KOReader holds nothing: the next tap is a tap")
    TestRunner:assertEqual(#menus, 0)
    TestRunner:assertEqual(hl:onHoldRelease(), true)
    local menu = menus[1]
    TestRunner:assertEqual(#menus .. " " .. menu.pick.record.unit .. " " .. #menu.pick.what.choices .. " " .. menu.pick.page, "1 word 3 7")
    TestRunner:assertEqual(said(hl), "", "nothing was KOReader's")
    -- the menu stands by it: where it is on the screen
    local at = menu.picker:boxes()[1]
    TestRunner:assertEqual(at.x .. " " .. at.y, box.x * 1.5 .. " " .. box.y * 1.5 + 50)
    TestRunner:assertEqual(marked(ui), "boxes 1 on 7", "marked while the menu is open")
    -- its line taken instead, then the menu closed with a tap beside it
    menu.picker:choose(menu.pick.what.choices[2])
    TestRunner:assertEqual(menus[2].pick.record.unit, "line")
    TestRunner:assertTrue(SelectionMark.current.boxes[1].w > box.w * 4, "the line is marked")
    menus[2].picker:dismissed()
    TestRunner:assertEqual(marked(ui), "nothing")
    TestRunner:assertEqual(next(ui.view.highlight.temp), nil)
    for _idx, m in ipairs(menus) do m.pick.bb:free() end
    PageHold.forget()
    TestRunner:assertEqual(alive, alive_before, "the small picture of the page is gone")
    looksLike(nil)
end)

TestRunner:test("with the finger kept down everything up to another word, forwards and back", function()
    local rows = printed()
    local ui, _plugin, hl = onBook()
    hl:onHold(nil, finger(middle(rows[2][6])))
    TestRunner:assertEqual(hl:onHoldPan(nil, finger(middle(rows[3][2]))), true)
    TestRunner:assertEqual(marked(ui), "boxes 2 on 7", "into the next line")
    -- in the white beside the page's text it stays at the last word
    hl:onHoldPan(nil, finger(0.5, 0.97))
    TestRunner:assertEqual(marked(ui), "boxes 2 on 7")
    hl:onHoldRelease()
    TestRunner:assertEqual(tostring(menus[1].pick.record.unit) .. " " .. menus[1].pick.record.words .. " " .. tostring(menus[1].pick.what.choices),
        "nil 6 nil", "from here to there: nothing to choose")
    menus[1].picker:close()
    -- back on the word it began with: that word, with its choices
    hl:onHold(nil, finger(middle(rows[2][6])))
    hl:onHoldPan(nil, finger(middle(rows[2][8])))
    hl:onHoldPan(nil, finger(middle(rows[2][6])))
    TestRunner:assertEqual(marked(ui), "boxes 1 on 7")
    hl:onHoldRelease()
    TestRunner:assertEqual(menus[2].pick.record.unit .. " " .. #menus[2].pick.what.choices, "word 3")
    menus[2].picker:close()
    -- another page of the book on the way: this one's words alone
    hl:onHold(nil, finger(middle(rows[2][6])))
    ui.view.state.page = 8
    hl:onHoldPan(nil, finger(middle(rows[3][2])))
    ui.view.state.page = 7
    hl:onHoldRelease()
    TestRunner:assertEqual(menus[3].pick.record.unit, "word")
    menus[3].picker:close()
    PageHold.forget()
    looksLike(nil)
end)

TestRunner:test("where there is no word: the drawing there, or a frame around what the finger goes over", function()
    local rows = printed()
    local ui, _plugin, hl = onBook()
    hl:onHold(nil, finger(0.35, 0.65))
    TestRunner:assertEqual(marked(ui), "a part")
    -- (a finger that rests is never quite still)
    hl:onHoldPan(nil, { pos = Geom:new{ x = 0.35 * 900 + 6, y = 0.65 * 1200 + 55 } })
    hl:onHoldRelease()
    TestRunner:assertEqual(menus[1].pick.record.unit, "figure")
    local at = menus[1].picker:boxes()
    TestRunner:assertTrue(#at == 1 and at[1].x <= plot.x * 1.5 and at[1].y <= plot.y * 1.5 + 50, "the menu stands by it")
    menus[1].picker:close()
    TestRunner:assertEqual(marked(ui) .. " " .. tostring(next(ui.view.view_modules)), "nothing nil")
    -- a word of the drawing's label is a word
    hl:onHold(nil, finger(middle(rows[9][1])))
    hl:onHoldRelease()
    TestRunner:assertEqual(menus[2].pick.record.unit, "word")
    menus[2].picker:close()
    -- from the white beside the text over some words: a frame, and its sides go to them
    hl:onHold(nil, finger(0.02, 0.06))
    TestRunner:assertEqual(marked(ui), "nothing")
    hl:onHoldPan(nil, finger(0.97, 0.13))
    TestRunner:assertEqual(marked(ui), "a part")
    hl:onHoldRelease()
    local pick = menus[3].pick
    TestRunner:assertEqual(tostring(pick.record.unit) .. " " .. tostring(pick.what.choices), "nil nil")
    TestRunner:assertTrue(pick.record.words >= 15 and pick.what.frame.x0 > 0.05, pick.record.words .. " words, " .. round(pick.what.frame))
    TestRunner:assertTrue(marked(ui):find("^boxes ") ~= nil, "marked as words")
    menus[3].picker:close()
    -- around nothing much, in the drawing: never smaller than a finger can see
    hl:onHold(nil, finger(0.3, 0.6))
    hl:onHoldPan(nil, finger(0.32, 0.601))
    hl:onHoldRelease()
    local f = menus[4].pick.what.frame
    TestRunner:assertTrue((f.x1 - f.x0) * 900 >= 19.9 and (f.y1 - f.y0) * 1200 >= 19.9, round(f))
    menus[4].picker:close()
    -- nothing there, and the finger did not move: the reader is told what would do it
    shown = {}
    hl:onHold(nil, finger(0.02, 0.97))
    TestRunner:assertEqual(#shown .. " " .. tostring(hl:onHoldRelease()), "0 true")
    TestRunner:assertEqual(#menus .. " " .. marked(ui) .. " " .. said(hl), "4 nothing ")
    TestRunner:assertEqual(#shown .. " " .. shown[1].text, "1 Nothing to frame there. Drag across what you want.")
    shown = {}
    PageHold.forget()
    looksLike(nil)
end)

TestRunner:test("a bypass takes what it takes of text; a very long press and an action without eyes open the menu", function()
    local rows = printed()
    local ui, _plugin, hl = onBook()
    local settings_before = rawget(_G, "G_reader_settings")
    _G.G_reader_settings = { readSetting = function() end }
    local function hold(to, long)
        menus, runs = {}, {}
        hl:onHold(nil, finger(middle(rows[2][3])))
        if to then hl:onHoldPan(nil, finger(middle(to))) end
        if long then for fn, s in pairs(clock) do if s == 3 then fn() end end end
        hl:onHoldRelease()
        local what = runs[1] and runs[1].id .. " on " .. tostring(runs[1].pick.record.words) or #menus .. " menu"
        for _idx, m in ipairs(menus) do m.picker:close() m.pick.bb:free() end
        TestRunner:assertEqual(marked(ui), "nothing")
        return what
    end
    TestRunner:assertEqual(hold(), "1 menu")
    TestRunner:assertEqual(next(clock), nil, "no clock without a switch: the menu opens anyway")
    reader = { dictionary_bypass_enabled = true }
    TestRunner:assertEqual(hold(), "quick_define on 1")
    TestRunner:assertEqual(runs[1].pick.bb, nil, "the picture for the menu is let go of")
    TestRunner:assertEqual(hold(rows[2][5]), "1 menu", "a passage is not its")
    TestRunner:assertEqual(hold(nil, true), "1 menu", "a very long press")
    TestRunner:assertEqual(next(clock), nil, "and its clock is off")
    TestRunner:assertEqual(hold(), "quick_define on 1", "the next one is short again")
    reader = { highlight_bypass_enabled = true, highlight_bypass_action = "explain" }
    TestRunner:assertEqual(hold(rows[2][5]), "explain on 3")
    TestRunner:assertEqual(hold(rows[2][5], true), "1 menu")
    TestRunner:assertEqual(hold(), "1 menu", "a held word is KOReader's to look up")
    reader = { dictionary_bypass_enabled = true, dictionary_bypass_action = "blind" }
    TestRunner:assertEqual(hold(), "1 menu")
    -- Chat/Action: the input window on what was picked (B299)
    reader = { dictionary_bypass_enabled = true, dictionary_bypass_action = "selection_chat",
        highlight_bypass_enabled = true, highlight_bypass_action = "selection_chat" }
    TestRunner:assertEqual(hold(), "the input window on 1")
    TestRunner:assertEqual(runs[1].pick.bb, nil)
    TestRunner:assertEqual(hold(rows[2][5]), "the input window on 3")
    -- for a reader who selects with keys KOReader has no clock
    hl.long_hold_disabled = true
    hl:onHold(nil, finger(middle(rows[2][3])))
    TestRunner:assertEqual(next(clock), nil)
    hl:onHoldRelease()
    _G.G_reader_settings = settings_before
    PageHold.forget()
    looksLike(nil)
end)

TestRunner:test("KOReader's own menu gets the same touch once more; the picking screen gets what was picked", function()
    local rows = printed()
    local ui, _plugin, hl = onBook()
    local closed = 0
    local menu = { close = function() closed = closed + 1 menus[#menus].picker:close() end }
    local function row(i) return menus[#menus].picker:rows(menu)[1][i] end
    hl.panel_zoom_enabled = true
    hl:onHold(nil, finger(middle(rows[2][3])))
    hl:onHoldPan(nil, finger(middle(rows[2][5])))
    hl:onHoldRelease()
    TestRunner:assertEqual(#menus[1].picker:rows(menu) .. " " .. row(1).text .. " | " .. row(2).text,
        "1 Select from Page Image | Open KOReader's menu")
    row(2).callback()
    TestRunner:assertEqual(closed .. " " .. marked(ui), "1 nothing", "the mark is off before KOReader makes its own")
    local from, to = finger(middle(rows[2][3])).pos, finger(middle(rows[2][5])).pos
    TestRunner:assertEqual(said(hl), "hold " .. from.x .. "," .. from.y .. "; pan " .. to.x .. "," .. to.y .. "; release, very long",
        "its words, never its zoom of a panel")
    TestRunner:assertEqual(tostring(hl.panel_zoom_enabled) .. " " .. tostring(hl.long_hold_reached), "true false")
    -- the next touch is ours again
    hl:clear()
    hl.panel_zoom_enabled = false
    hl:onHold(nil, finger(middle(rows[2][3])))
    hl:onHoldRelease()
    TestRunner:assertEqual(#menus .. " " .. said(hl), "2 ")
    -- KOReader finds nothing there
    hl.finds, shown = false, {}
    row(2).callback()
    TestRunner:assertEqual(said(hl) .. " | " .. shown[1].text, "hold " .. from.x .. "," .. from.y .. " | KOReader finds no words there.")
    -- the picking screen, on the same page around the same thing
    hl:onHold(nil, finger(0.35, 0.65))
    hl:onHoldRelease()
    row(1).callback()
    TestRunner:assertEqual(menus.opened.page .. " " .. tostring(menus.opened.what == menus[3].pick.what) .. " " .. menus.opened.what.unit, "7 true figure")
    TestRunner:assertEqual(marked(ui), "nothing")
    shown = {}
    PageHold.forget()
    looksLike(nil)
end)

TestRunner:test("on Never the reader is told, when the finger is up; nothing is picked", function()
    local rows = printed()
    local ui, _plugin, hl = onBook()
    refused = true
    hl:onHold(nil, finger(middle(rows[2][3])))
    hl:onHoldRelease()
    TestRunner:assertEqual(#menus .. " " .. marked(ui), "0 nothing")
    PageHold.forget()
    looksLike(nil)
end)

TestRunner:test("a page is read once for all touches on it, and let go of when another is shown or the book is closed", function()
    local rows = printed()
    local ui, _plugin, hl = onBook()
    local before = alive
    local function touch()
        hl:onHold(nil, finger(middle(rows[2][3])))
        hl:onHoldRelease()
        menus[#menus].picker:close()
        menus[#menus].pick.bb:free()
    end
    touch()
    local kept = alive
    TestRunner:assertEqual(kept, before + 1, "one small picture of the page")
    drawings = {}
    touch()
    TestRunner:assertEqual(#drawings, 1, "the picture of the word alone")
    PageHold.onPage(7)
    TestRunner:assertEqual(alive, kept)
    PageHold.onPage(8)
    TestRunner:assertEqual(alive, before)
    touch()
    -- a page turned while the finger is down: its end is KOReader's
    hl:onHold(nil, finger(middle(rows[2][3])))
    PageHold.onPage(8)
    hl:onHoldRelease()
    TestRunner:assertEqual(said(hl), "release")
    ui.view.state.page = 8
    touch()
    TestRunner:assertEqual(menus[#menus].pick.page, 8)
    PageHold.forget()
    TestRunner:assertEqual(alive, before)
    PageHold.forget()
    SelectionMark.clear()
    looksLike(nil)
end)

--------------------------------------------------------------------------------
print("\n  [a passage that goes on: Select, then a long press on its last word (B1151)]")

-- KOReader's highlight of where it began, and whether KOReader still waits for the end
local waits, ended
standIn("koassistant.chat.highlight_note", {
    begin = function(_ui, passage)
        waits = { of = passage }
        return waits
    end,
    isOpen = function(_ui, item) return item ~= nil and item == waits end,
    finish = function(_ui, item)
        ended[#ended + 1] = item == waits
        waits = nil
    end,
})
standIn("ui/widget/notification", widget(own))

-- Page 7 of a book of running print, a word of it picked and Select tapped, as the menu
-- does it. `page(n)` shows another page; `press(i, k, i2, k2)` = a long press there on it
local function selecting(i, k)
    local ui, plugin, hl = onBook()
    shown, ended, waits = {}, {}, nil
    local rows
    local function page(n)
        ui.view.state.page = n
        rows = runningPage(n)
        PageHold.onPage(n)
    end
    local function press(from_line, from_word, to_line, to_word)
        local ours = hl:onHold(nil, finger(middle(rows[from_line][from_word])))
        if to_line then hl:onHoldPan(nil, finger(middle(rows[to_line][to_word]))) end
        local at = marked(ui)
        hl:onHoldRelease()
        return ours, at
    end
    page(7)
    press(i, k)
    local pick = menus[1].pick
    menus[1].picker:close()
    PageHold.begin(plugin, { passage = pick.passage, span = pick.what.span, page = pick.page, number = pick.record.page })
    mode = "off"
    return ui, hl, page, press, plugin
end
local function lastShown() return shown[#shown] and shown[#shown].text or "nothing" end

TestRunner:test("on the next page it ends whatever the reader's choice for a long press says, and the menu comes for both parts", function()
    local ui, hl, page, press = selecting(24, 3)
    TestRunner:assertEqual(lastShown(), "Now long-press the last word, here or on the next page")
    local begun = waits
    page(8)
    -- (KOReader's own long presses are not ours while it waits for an end of its own)
    hl.select_mode = true
    local ours, at = press(1, 2, 2, 3)
    TestRunner:assertEqual(tostring(ours) .. ", " .. at, "true, boxes 2 on 8", "from the top of the page to the finger")
    TestRunner:assertEqual(said(hl), "", "nothing of it was KOReader's")
    TestRunner:assertEqual(#menus, 2)
    local pick, picker = menus[2].pick, menus[2].picker
    TestRunner:assertEqual(pick.record.page .. " " .. pick.record.words .. " " .. tostring(pick.record.goes_on) .. " " .. pick.page, "7–8 17 true 8")
    TestRunner:assertEqual(#ended .. " " .. tostring(ended[1]) .. " " .. tostring(begun.of ~= nil), "1 true true", "KOReader's highlight of its beginning is gone")
    TestRunner:assertEqual(#picker:rows({}), 0, "no way on from here is about two pages")
    local boxes = picker:boxes()
    TestRunner:assertEqual(#boxes, 2, "the menu stands by the part that is on the screen")
    TestRunner:assertEqual(marked(ui), "boxes 2 on 8")
    picker:close()
    -- the next long press is KOReader's again
    hl.select_mode = false
    TestRunner:assertEqual(press(5, 5), true)
    TestRunner:assertTrue(said(hl):find("^hold %d+,%d+; release$") ~= nil)
    TestRunner:assertEqual(#menus, 2)
    PageHold.forget()
    looksLike(nil)
end)

TestRunner:test("on its own page it ends as a selection from one word to another, whichever came first", function()
    local ui, hl, page, press = selecting(10, 3)
    page(9)
    page(7)
    local _ours, at = press(11, 2)
    TestRunner:assertEqual(at, "boxes 2 on 7")
    local pick = menus[2].pick
    TestRunner:assertEqual(pick.record.page .. " " .. pick.record.words .. " " .. tostring(pick.record.goes_on), "7 8 nil")
    TestRunner:assertTrue(pick.what.span ~= nil and pick.around ~= nil, "a pick like any other")
    local rows = menus[2].picker:rows({ close = function() end })
    TestRunner:assertEqual(#rows .. " " .. #rows[1] .. " " .. rows[1][1].text, "1 1 " .. PagePicker.NAME,
        "KOReader's own menu would have the last long press alone")
    menus[2].picker:close()
    TestRunner:assertEqual(#ended, 1)
    PageHold.forget()

    ui, hl, page, press = selecting(10, 3)
    press(9, 7)
    TestRunner:assertEqual(menus[2].pick.record.words, 5, "a word before it")
    menus[2].picker:close()
    PageHold.forget()
    TestRunner:assertEqual(ui.document == hl.ui.document and page ~= nil, true)
    looksLike(nil)
end)

TestRunner:test("too far away, or where there is no word, the reader is told, and it still waits", function()
    local ui, hl, page, press = selecting(24, 3)
    page(9)
    local ours, at = press(1, 2)
    TestRunner:assertEqual(tostring(ours) .. ", " .. at, "true, boxes 1 on 9", "the word alone is marked")
    TestRunner:assertEqual(lastShown(), "Your selection began on page 7. It can end there, or on the page before or after.")
    TestRunner:assertEqual(#menus .. " " .. #ended .. " " .. marked(ui), "1 0 nothing")
    page(8)
    hl:onHold(nil, finger(0.5, 0.97))
    TestRunner:assertEqual(marked(ui), "nothing")
    hl:onHoldRelease()
    TestRunner:assertEqual(lastShown() .. " " .. #menus .. " " .. #ended, "There is no word there. Long-press the last word of your selection. 1 0")
    -- from the white beside the text to a word: that one
    hl:onHold(nil, finger(0.5, 0.97))
    hl:onHoldPan(nil, finger(middle(runningPage(8)[1][3])))
    TestRunner:assertEqual(marked(ui), "boxes 1 on 8")
    hl:onHoldRelease()
    TestRunner:assertEqual(menus[2].pick.record.page .. " " .. menus[2].pick.record.words, "7–8 9")
    menus[2].picker:close()
    PageHold.forget()

    -- the page before: that page's part comes first
    ui, hl, page, press = selecting(1, 2)
    page(6)
    press(24, 8)
    TestRunner:assertEqual(menus[2].pick.record.page .. " " .. menus[2].pick.record.words, "6–7 3")
    menus[2].picker:close()
    PageHold.forget()
    TestRunner:assertEqual(marked(ui) .. " " .. said(hl), "nothing ")
    looksLike(nil)
end)

TestRunner:test("it is KOReader's again once the reader has ended it, on a page laid out anew, and for the next book", function()
    local ui, hl, page, press = selecting(24, 3)
    page(8)
    ui.document.configurable.text_wrap = 1
    TestRunner:assertEqual(press(1, 2), true)
    TestRunner:assertTrue(said(hl) ~= "", "KOReader reflows the page")
    ui.document.configurable.text_wrap = nil
    waits = nil          -- (a tap on the sign in the corner)
    press(1, 2)
    TestRunner:assertTrue(said(hl) ~= "" and #menus == 1)
    PageHold.forget()

    ui, hl, page, press = selecting(24, 3)
    PageHold.forget()    -- (the book is closed)
    page(8)
    press(1, 2)
    TestRunner:assertTrue(said(hl) ~= "" and #menus == 1)
    TestRunner:assertEqual(#ended .. " " .. marked(ui), "0 nothing")
    looksLike(nil)
end)

TestRunner:test("on Never the reader is told at its end; with keys KOReader's cross is there to go on with", function()
    local ui, hl, page, press = selecting(24, 3)
    page(8)
    refused = true
    press(1, 2)
    TestRunner:assertEqual(#menus .. " " .. #ended .. " " .. marked(ui), "1 0 nothing")
    refused = false
    PageHold.forget()

    touch = false
    local started = 0
    local plugin
    ui, hl, page, press, plugin = selecting(24, 3)
    TestRunner:assertEqual(started, 0, "a KOReader without one")
    ui.keyselection = { startHighlightIndicator = function() started = started + 1 end, isActive = function() return false end }
    PageHold.begin(plugin, { passage = {}, page = 7, number = "7" })
    TestRunner:assertEqual(started, 1)
    ui.keyselection = nil
    hl.onStartHighlightIndicator = function() started = started + 1 end
    PageHold.begin(plugin, { passage = {}, page = 7, number = "7" })
    TestRunner:assertEqual(started, 2, "where older ones have it")
    touch = true
    page(7)
    PageHold.forget()
    TestRunner:assertTrue(press ~= nil)
    SelectionMark.clear()
    shown = {}
    looksLike(nil)
end)

TestRunner:test("a bypass takes what it takes of a passage, over two pages too; a very long press opens the menu", function()
    local settings_before = rawget(_G, "G_reader_settings")
    _G.G_reader_settings = { readSetting = function() end }
    local function ending(long)
        local ui, hl, page = selecting(24, 3)
        reader = { highlight_bypass_enabled = true, highlight_bypass_action = "explain" }
        page(8)
        hl:onHold(nil, finger(middle(runningPage(8)[1][3])))
        if long then for fn, s in pairs(clock) do if s == 3 then fn() end end end
        hl:onHoldRelease()
        local what = runs[1] and runs[1].id .. " on " .. runs[1].pick.record.page or #menus - 1 .. " menu"
        if menus[2] then menus[2].picker:close() end
        TestRunner:assertEqual(#ended .. " " .. marked(ui), "1 nothing")
        PageHold.forget()
        return what
    end
    TestRunner:assertEqual(ending(), "explain on 7–8")
    TestRunner:assertEqual(ending(true), "1 menu")
    reader = {}
    _G.G_reader_settings = settings_before
    looksLike(nil)
end)

--------------------------------------------------------------------------------

os.execute("rmdir '" .. DIR .. "'")
for i = #stood_in, 1, -1 do package.loaded[stood_in[i].name] = stood_in[i].value end
local mine = {}
for name in pairs(package.loaded) do
    if name:match("^koassistant%.") then mine[#mine + 1] = name end
end
for _idx, name in ipairs(mine) do package.loaded[name] = nil end
for name, mod in pairs(loaded_before) do package.loaded[name] = mod end

return TestRunner:summary()
