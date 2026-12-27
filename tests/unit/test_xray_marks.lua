-- The underlined names on the pages of a PDF or a DjVu (koassistant/xray/xray_marks.lua, B956) and in an
-- EPUB that scrolls (B1118), with a stand-in for each document (tests/lib/mock_pdf.lua, mock_flowing.lua)
-- and one for KOReader's view, which places a page as KOReader does: zoomed, moved, several under one
-- another.
--
--   * a page's names are found once and kept in the page's own measures; every paint and every tap puts
--     them where that page stands then
--   * a page asks for its scan by being painted, a third of a second after the last paint; one that was
--     left before is never read, one without a name asks once
--   * the page after the ones in view is looked at next, so that a turn to it brings its lines along
--   * what is printed over the pages is no name's place once the name index knows it
--   * after a change the old lines stay until the new ones are there
--   * a line stands under the name, not under the comma or the quote printed at it
--   * a DjVu's line stands under the word's box; a text laid out anew has its own places
--   * an EPUB that scrolls: the same, its names kept by where they stand in the book; every page with
--     text on the screen has its own
--   * reading an EPUB takes a selection off its page: the scan waits while the reader holds words, while
--     KOReader searches and while an answer's passage is marked, in both of its views
--
-- The rules that decide which names count (capitals, longer names, density) are one function for both
-- kinds of book: tests/unit/test_xray_index.lua. In KOReader's reader: tests/scenarios/s73_*.lua and
-- s77_*.lua.
--
-- Run: lua tests/unit/test_xray_marks.lua  (or lua tests/run_tests.lua --unit)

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
local MockPdf = require("mock_pdf")
local MockFlowing = require("mock_flowing")
local json = require("json")
local unpack = table.unpack or unpack

-- ── What stands in, and is put back at the end ──────────────────────────────
local ACTION_CACHE, DEVICE, UI, GEOMETRY, TIME =
    "koassistant.artifacts.action_cache", "device", "ui/uimanager", "ui/geometry", "ui/time"
local MINE = { "koassistant.xray.xray_marks", "koassistant.xray.xray_index", "koassistant.xray.name_links",
    "koassistant.ui.selection_mark", ACTION_CACHE, DEVICE, UI, GEOMETRY, TIME }
local saved = {}
for _i, name in ipairs(MINE) do saved[name], package.loaded[name] = package.loaded[name], nil end

local queue, dirty = {}, {}
local top_window  -- what stands over the page (nil = nothing)
package.loaded[UI] = {
    scheduleIn = function(_s, delay, fn) queue[#queue + 1] = { delay, fn } end,
    unschedule = function() end,
    setDirty = function(_s, _w, mode, region) dirty[#dirty + 1] = { mode, region } end,
    isWidgetShown = function(_s, w) return w.shown end,
    getTopmostVisibleWidget = function() return top_window end,
}
package.loaded[GEOMETRY] = { new = function(_s, o) return o end }
package.loaded[TIME] = { now = function() return 0 end, to_ms = function(t) return t end }
package.loaded[DEVICE] = { screen = { getWidth = function() return 400 end, getHeight = function() return 300 end,
    scaleBySize = function(_s, x) return x end } }
local xray
package.loaded[ACTION_CACHE] = {
    getPath = function() end, getUserAliasesPath = function() end, getXrayLadderPath = function() end,
    autoCaps = function() return nil, "none" end, getXrayCache = function() return xray end,
    getSectionXrays = function() return {} end, getXrayLadder = function() return {} end,
    groupXrays = function() return {}, "-" end, matchOverlay = function() end,
}
local XrayIndex = require("koassistant.xray.xray_index")
local XrayMarks = require("koassistant.xray.xray_marks")
local log = require("koassistant.core.logger")
local asked, known  -- the name index: the last request for it, and the layout it holds
XrayIndex.request = function(_ui, forms, on_ready) asked = { forms = forms, on_ready = on_ready } end
XrayIndex.layout = function() return known end
local read = {}  -- the pages of an EPUB that were looked at, in order
local pageRun = XrayIndex.pageRun
XrayIndex.pageRun = function(doc, first, ...)
    read[#read + 1] = first
    return pageRun(doc, first, ...)
end
local SelectionMark = require("koassistant.ui.selection_mark")
-- (the book's end is found by measuring the screen: the stand-in says it)
local ContextExtractor = require("koassistant.request.context_extractor")
local document_end = ContextExtractor.documentEndXPointer
ContextExtractor.documentEndXPointer = function(doc) return doc:endXPointer() end

-- ── A PDF of eight-line pages, and KOReader's view of it ────────────────────
local TEXT = {
    [1] = { "At dusk Mara Quill came" },
    [2] = { "the name of Theo-", "dora Lint twice" },
    [3] = { "nobody at all" },
    [4] = { "Mara Quill and Quill" },
    [11] = { "\226\128\156Quill?\226\128\157 (he)" },
    [12] = { "so (Mara", "Quill), he" },
    [13] = { "\194\171\216\179\216\167\216\177\216\169\194\187\216\140 he" }, -- Sara, in Arabic, in quotes, a comma behind them
    [14] = { "on Theo-", "dora Lint. so" },
}
local function book(fields)
    local pages = {}
    for p = 1, 16 do
        local own = TEXT[p] or { "Mara Quill on " .. p }
        pages[p] = { p % 2 == 0 and p .. " Mara Quill" or "THE LOG " .. p, own[1], own[2] or "and so on",
            "l four", "l five", "l six", "l seven", "l eight" }
    end
    return MockPdf.new(pages, fields)
end
local ZOOM, PAGE_H, GAP, FOOTER = 2, 220, 10, 20  -- a page is 110 high, the screen 300
local function viewOf(ui)
    local view = { view_modules = {}, dimen = { w = 400, h = 300 }, footer_visible = true, page_gap = { height = GAP },
        footer = { getHeight = function() return FOOTER end }, state = { page = 1, zoom = ZOOM, offset = { x = 0, y = 0 } },
        visible_area = { x = 0, y = 0, w = 400, h = 280 }, page_scroll = false, page_states = {} }
    function view:registerViewModule(name, w) w.view, w.ui = self, ui self.view_modules[name] = w end
    function view:getCurrentPageList()
        if not self.page_scroll then return { self.state.page } end
        local list = {}
        for i, s in ipairs(self.page_states) do list[i] = s.page end
        return list
    end
    local function placed(rect, zoom, area, x, y)
        local at = { x = math.floor(rect.x * zoom), y = math.floor(rect.y * zoom), w = math.ceil(rect.w * zoom), h = math.ceil(rect.h * zoom) }
        if at.x >= area.x + area.w or at.x + at.w <= area.x or at.y >= area.y + area.h or at.y + at.h <= area.y then return nil end
        at.x, at.y = at.x - area.x + x, at.y - area.y + y
        return at
    end
    function view:pageToScreenTransform(page, rect)
        if not self.page_scroll then return placed(rect, self.state.zoom, self.visible_area, self.state.offset.x, self.state.offset.y) end
        local y = 0
        for _i, s in ipairs(self.page_states) do
            if s.page == page then return placed(rect, ZOOM, s.visible_area, 0, y) end
            y = y + s.visible_area.h + GAP
        end
    end
    -- the continuous view with `top` pixels of the pages above the screen
    function view:scrollTo(top)
        self.page_scroll, self.page_states = true, {}
        local page, at, room = math.floor(top / (PAGE_H + GAP)) + 1, top % (PAGE_H + GAP), 280
        self.state.page = page
        while room > 0 do
            local h = math.min(PAGE_H - at, room)
            if h > 0 then
                self.page_states[#self.page_states + 1] = { page = page, zoom = ZOOM, visible_area = { x = 0, y = at, w = 400, h = h } }
            end
            room, page, at = room - h - GAP, page + 1, 0
        end
    end
    return view
end

local XRAY = { type = "fiction", characters = {
    { name = "Mara Quill", aliases = { "Quill" }, description = "d" }, { name = "Theodora Lint", description = "d" },
    { name = "\216\179\216\167\216\177\216\169", description = "d" } },
    locations = {}, themes = {}, lexicon = {}, timeline = {} }
-- A book opened with this X-Ray and these settings: what the test does with it afterwards
local function opened(ui, features)
    queue, dirty, asked, known, read = {}, {}, nil, nil, {}
    xray = { result = json.encode(XRAY), timestamp = 1, full_document = true }
    local plugin = { ui = ui, settings = { readSetting = function() return features or {} end } }
    local o = { ui = ui, plugin = plugin, view = ui.view, doc = ui.document }
    XrayMarks.sync(plugin)
    -- what waits runs, as when the reader stays on the page; `rest`: until nothing waits any more
    function o.wait()
        local due = queue
        queue = {}
        for _i, task in ipairs(due) do task[2]() end
    end
    function o.rest()
        for _i = 1, 5 do o.wait() end
        TestRunner:assertEqual(#queue, 0, "nothing goes round")
    end
    function o.paint()
        local strips = {}
        ui.view.view_modules.koassistant_xray_marks:paintTo({ paintRect = function(_bb, x, y, w, h)
            local last = strips[#strips]
            if last and last.y == y and x <= last.x + last.w + 2 then last.w = x + w - last.x
            else strips[#strips + 1] = { x = x, y = y, w = w, h = h } end
        end }, 0, 0)
        local out = {}
        for i, s in ipairs(strips) do out[i] = s.x .. "-" .. s.x + s.w .. "@" .. s.y end
        return table.concat(out, " ")
    end
    function o.turn(page)
        ui.view.page_scroll, ui.view.state.page, ui.document.current_page = false, page, page
        XrayMarks.onPageTurn(plugin, page)
        return o.paint()
    end
    function o.tap(x, y) return XrayMarks.tapTarget(plugin, { pos = { x = x, y = y } }) end
    return o
end
local function open(features, fields)
    local ui = { document = book(fields), paging = {}, dialog = "the page" }
    ui.view = viewOf(ui)
    return opened(ui, features)
end
local function eq(got, want, what) TestRunner:assertEqual(got, want, what) end
-- Line n of a page (0 = its head) stands 24 px under the one before, 20 high, its strip 2: its foot
local function foot(n) return n * 24 + 20 - 2 + 24 end

print("")
print("  [found once, drawn where the page stands]")

TestRunner:test("a page is read once, a third of a second after it was painted; its names are underlined from then on", function()
    local o = open()
    eq(o.paint(), "", "nothing is known yet")
    eq(o.doc.reads, 0, "and nothing is read while the page is drawn")
    eq(queue[1][1], 0.3)
    o.wait()
    -- "At dusk Mara Quill came": Mara begins at (10+3+20+3) and Quill ends 48 further, twice as large
    eq(o.paint(), "72-168@" .. foot(1), "one line under both words")
    eq(o.doc.reads, 1)
    eq(#dirty, 1, "one refresh")
    eq(dirty[1][1] .. " " .. dirty[1][2].x .. " " .. dirty[1][2].y .. " " .. dirty[1][2].w, "ui 72 48 96", "of that line's part of the screen")
    o.rest()
    local reads = o.doc.reads
    for _i = 1, 3 do o.paint() end
    eq(#queue, 0, "a page that is known asks for nothing")
    eq(o.doc.reads, reads)
end)

TestRunner:test("the page after is looked at next, and a turn to it brings its lines along", function()
    local o = open()
    o.paint() o.wait()
    eq(o.doc.reads .. " " .. #queue, "1 1", "once this page's line is drawn")
    o.wait()
    eq(o.doc.reads .. " " .. #queue .. " " .. #dirty, "2 0 1", "page 2 alone, nothing is drawn for it")
    eq(o.turn(2), "16-112@" .. foot(0) .. " 108-156@" .. foot(1) .. " 0-86@" .. foot(2))
    o.wait()
    eq(#dirty, 1, "no second refresh")
    o.turn(9)
    o.wait()
    eq(o.doc.reads, 3, "a jump away: page 3 is not looked at any more, page 9 is")
    o.turn(16)
    o.rest()
    eq(o.doc.reads, 4, "nothing comes after the last page")
end)

TestRunner:test("zoomed, moved: the same names at their new places, and nothing is read", function()
    local o = open()
    o.paint() o.wait()
    o.view.state.zoom = 3
    -- (the row of dots can end a gap before the box does)
    eq(o.paint(), "108-251@" .. (36 + 36 + 30 - 2), "three times as large")
    o.view.visible_area.x, o.view.visible_area.y = 100, 50
    eq(o.paint(), "8-151@" .. (36 + 36 + 30 - 2 - 50))
    eq(o.tap(20, 40), "Mara Quill")
    eq(o.doc.reads, 1)
end)

TestRunner:test("a name over a line's end has a line under each part", function()
    local o = open()
    o.turn(2) o.wait()
    -- "Theo-" ends its line, "dora Lint" begins the next (its head names Mara Quill)
    eq(o.paint(), "16-112@" .. foot(0) .. " 108-156@" .. foot(1) .. " 0-86@" .. foot(2))
end)

TestRunner:test("what is printed at a name is not underlined with it: a comma, a bracket, a quote", function()
    local o = open({ xray_marking_density = "all" })
    local function under(page, x, line)
        if o.view.state.page ~= page then o.turn(page) o.wait() end
        local _name, box = o.tap(x, line * 24 + 24 + 7)
        return box and box.x .. "+" .. box.w
    end
    -- a quote, five letters, a question mark, a quote: the name is the letters 2 to 6 of 8, 5 wide each
    eq(under(11, 30, 1), "10+50")
    -- "(Mara" ends a line, 25 wide from 13 on; "Quill)," begins the next, 35 wide: a bracket and a comma
    -- count as 0.55 of a letter
    eq(under(12, 40, 1), "32+44")
    eq(under(12, 20, 2), "0+58")
    -- from right to left what follows the name stands at its left (a quote and a comma), what goes
    -- before it at its right (a quote)
    eq(under(13, 30, 1), "16+43")
    -- the hyphen of a name the print broke stands inside the name
    eq(under(14, 40, 1), "26+50")
    eq(under(14, 20, 2), "0+90")
end)

TestRunner:test("a turn back to a page that is known: its lines come with the page", function()
    local o = open()
    o.paint() o.wait()
    o.turn(3) o.wait()
    eq(o.turn(1), "72-168@" .. foot(1))
    o.wait()
    eq(o.doc.reads, 2, "page 1 and page 3, once each")
end)

TestRunner:test("pages that are only turned over are never read; a page without a name asks once", function()
    local o = open()
    o.paint()
    for p = 2, 9 do o.turn(p) end
    o.turn(3)
    o.wait()
    eq(o.doc.reads, 1, "the page the reader stayed on")
    o.rest()
    eq(o.paint(), "", "it names nobody")
    eq(#queue, 0, "and is not asked again")
    eq(#dirty, 0, "nor is anything drawn again")
end)

print("")
print("  [pages under one another]")

TestRunner:test("the continuous view: every page in view has its names, wherever it is scrolled to", function()
    local o = open()
    o.view:scrollTo(0)
    o.paint() o.wait()
    eq(o.doc.reads, 2, "both pages on the screen")
    local lines = o.paint()
    TestRunner:assertTrue(lines:find("72-168@" .. foot(1), 1, true) ~= nil, lines)
    -- page 2 begins at 230; its head and the first line of its text are above the status bar
    TestRunner:assertTrue(lines:find("@" .. (230 + foot(0)), 1, true) ~= nil, lines)
    o.view:scrollTo(30)
    TestRunner:assertTrue(o.paint():find("72-168@" .. (foot(1) - 30), 1, true) ~= nil)
    eq(o.doc.reads, 2)
end)

TestRunner:test("a line the foot of the screen cuts is not underlined over the status bar, and no tap is for it", function()
    local o = open()
    o.view:scrollTo(0)
    o.paint() o.wait()
    -- the first line of page 2's text stands at 230 + 48 .. 68: below 280 is the status bar
    local lines = o.paint()
    eq(lines:find("@" .. (230 + foot(1)), 1, true), nil, lines)
    eq(o.tap(100, 230 + 55), nil)
    o.view:scrollTo(30)
    TestRunner:assertTrue(o.paint():find("@" .. (200 + foot(1)), 1, true) ~= nil, "scrolled up by its height it has its line")
end)

TestRunner:test("scrolled back up, with no page turn told: the page that came into view is looked at", function()
    local o = open()
    o.view:scrollTo(2 * (PAGE_H + GAP) + 40)
    o.paint() o.rest()
    eq(o.doc.reads, 3, "pages 3 and 4, and the one after them")
    o.view:scrollTo(2 * (PAGE_H + GAP) - 60)
    o.paint()
    eq(#queue, 1)
    o.rest()
    eq(o.doc.reads, 4, "page 2")
end)

TestRunner:test("more pages in view than are kept: each is read once, and nothing goes round", function()
    local o = open()
    o.view.page_scroll = true
    for p = 1, 15 do o.view.page_states[p] = { page = p, zoom = ZOOM, visible_area = { x = 0, y = 0, w = 400, h = 1 } } end
    o.paint() o.rest() o.paint()
    eq(o.doc.reads, 16)
    eq(#queue, 0)
end)

print("")
print("  [what is printed over the pages, and changes]")

TestRunner:test("the name index lands: a name in the page's head loses its line, the whole page is drawn once", function()
    local o = open({ xray_marking_density = "all" })
    o.turn(4) o.wait()
    TestRunner:assertTrue(o.paint():find("@" .. foot(0), 1, true) ~= nil, "until then the head counts")
    TestRunner:assertTrue(asked and #asked.forms > 0, "the names were asked for")
    known = { stamp = "x", forms = {}, heads = "4:1" }
    dirty = {}
    asked.on_ready()
    TestRunner:assertTrue(o.paint():find("@" .. foot(0), 1, true) ~= nil, "the old lines stay until the page was looked at")
    o.wait()
    local lines = o.paint()
    eq(lines:find("@" .. foot(0), 1, true), nil, lines)
    TestRunner:assertTrue(lines:find("@" .. foot(1), 1, true) ~= nil, lines)
    eq(#dirty, 1)
    eq(dirty[1][2], nil, "the whole page")
end)

TestRunner:test("the X-Ray changed: new names after the next scan, the pages kept from before forgotten", function()
    local o = open()
    o.paint() o.wait()
    o.turn(4) o.wait()
    eq(o.doc.reads, 2)
    xray = { result = json.encode({ type = "fiction", characters = { { name = "Theodora Lint", description = "d" } }, locations = {},
        themes = {}, lexicon = {}, timeline = {} }), timestamp = 2, full_document = true }
    XrayMarks.refresh(o.plugin)
    TestRunner:assertTrue(o.paint() ~= "", "still the old line")
    o.wait()
    eq(o.paint(), "", "Mara Quill is nobody any more")
    eq(dirty[#dirty][2], nil, "the whole page is drawn")
    eq(o.turn(1), "", "nor on a page that was known before")
end)

TestRunner:test("switched off, everything is gone; a book without an X-Ray reads nothing", function()
    local features = {}
    local o = open(features)
    o.paint() o.wait()
    features.xray_marking = false
    dirty = {}
    XrayMarks.sync(o.plugin)
    eq(o.view.view_modules.koassistant_xray_marks, nil)
    eq(#dirty, 1)
    eq(o.tap(100, 55), nil)
    o = open()
    xray = nil
    o.paint() o.wait() o.paint()
    eq(o.doc.reads .. " " .. #queue .. " " .. #dirty, "0 0 0")
end)

TestRunner:test("an error inside KOReader's paint ends the lines, never the app", function()
    local o = open()
    o.paint() o.wait()
    local warn, said = log.warn, 0
    log.warn = function() said = said + 1 end
    o.view.footer.getHeight = function() error("another KOReader") end
    eq(o.paint() .. o.paint(), "")
    eq(o.tap(100, 55), nil)
    log.warn = warn
    eq(said, 1, "said once")
end)

print("")
print("  [taps]")

TestRunner:test("a tap on a name gives the name as it is written there and its place on the screen", function()
    local o = open({ xray_marking_density = "all" })
    known = { stamp = "x", forms = {}, heads = "4:1" }
    o.turn(4) o.wait()
    local name, box = o.tap(80, 55)
    eq(name, "Mara Quill")
    eq(table.concat({ box.x, box.y, box.w, box.h }, " "), "0 48 96 20")
    eq((o.tap(160, 55)), "Quill", "the name that was tapped, not the entry's")
    eq((o.tap(160, 55 + 24)), nil, "a line below it")
    o.turn(1)
    eq((o.tap(80, 55)), nil, "another page now, not looked at yet")
end)

TestRunner:test("not where the reader switched taps off", function()
    local o = open({ xray_marking_tap = false })
    o.paint() o.wait()
    TestRunner:assertTrue(o.paint() ~= "")
    eq(o.tap(100, 55), nil)
end)

print("")
print("  [a DjVu, and a text laid out anew]")

TestRunner:test("a DjVu's word box ends at the ink: the line stands under it", function()
    local o = open(nil, { is_djvu = true })
    o.paint() o.wait()
    eq(o.paint(), "72-168@" .. foot(1) + 2)
end)

-- KOReader's engine for a text it lays out anew keeps a record of the pieces of lines it moved, here
-- { x, y, w, h as printed, x, y there, how much larger }, a page's empty edges (5 and 7 wide) cut off
local function laidOutAnew(o, pieces)
    local moved = { n = #pieces, wrectmap = {} }
    for i, p in ipairs(pieces) do
        local x, y, w, h, there_x, there_y, larger = unpack(p)
        moved.wrectmap[i - 1] = { srcdpiw = 160 * larger, srcdpih = 160 * larger, coords = {
            [0] = { x = (x - 5) * larger, y = (y - 7) * larger }, { x = there_x, y = there_y }, { x = w * larger, y = h * larger } } }
    end
    o.doc.koptinterface.getCachedContext = function()
        return { rectmaps = moved, dev_dpi = 160, quality = 1, zoom = 1, bbox = { x0 = 5, y0 = 7 } }
    end
end

TestRunner:test("laid out anew: a name has its own share of the piece KOReader moved, looked for again in each layout", function()
    local o = open(nil, { configurable = { text_wrap = 1, font = 1 }, getPageBBox = function() return {} end })
    o.doc.koptinterface.getContextHash = function(_s, doc, page, _box, list)
        list[#list + 1] = page
        list[#list + 1] = doc.configurable.font
    end
    o.view.state.zoom = 1
    -- twice as large, "At dusk Mara" on one line and "Quill came" on the next
    laidOutAnew(o, { { 0, 24, 56, 10, 10, 100, 2 }, { 59, 24, 48, 10, 10, 130, 2 } })
    o.paint() o.wait()
    -- (the row of dots ends a gap before the box: 40 and 50 wide)
    eq(o.paint(), "82-120@118 10-58@148", "a line under each word, not under the words beside it")
    eq(#queue, 0, "KOReader is not made to lay out the next page for it")
    -- as large as printed: the whole line is one piece
    laidOutAnew(o, { { 0, 24, 107, 10, 10, 60, 1 } })
    o.doc.configurable.font = 2
    eq(o.paint(), "", "the old places are another layout's")
    o.wait()
    eq(o.paint(), "46-94@68")
    -- a name in what KOReader left out has no place there
    laidOutAnew(o, { { 0, 60, 107, 10, 10, 60, 1 } })
    o.doc.configurable.font = 3
    o.paint() o.wait()
    eq(o.paint(), "")
    o.doc.configurable.text_wrap, o.view.state.zoom = 0, 2
    o.paint() o.wait()
    eq(o.paint(), "72-168@" .. foot(1), "as it is printed again")
end)

-- ── An EPUB, whose lines are 24 px under one another and 20 high ────────────
local STORY = {
    "At dusk Mara Quill came", "and so on", "a third line", "a fourth line",       -- page 1
    "Quill alone",                                                                 -- page 2: one line; page 3 has none
    "Theodora Lint sat", "nobody", "nobody at all", "and then Mara " .. "Quill went", -- page 4, to the middle of a name
    "a line", "another", "a third",                                                -- page 5, from there on
    "at last Mara Quill sat", "a line", "another", "a third", "a fourth", "a fifth", "a sixth", -- page 6
}
local STARTS = { { 1, 0 }, { 5, 0 }, false, { 6, 0 }, { 9, 14 }, { 13, 0 } }
-- 120 px of it on the screen, the status bar over the last 20. `pos`: scrolled so far; nil = page view
local epubs = 0
local function openEpub(pos, features)
    epubs = epubs + 1
    local ui = { document = MockFlowing.new(STORY, STARTS), rolling = {}, dialog = "the page", highlight = {}, search = {} }
    ui.document.pos, ui.document.file = pos, "/books/" .. epubs .. ".epub"
    ui.view = { view_modules = {}, dimen = { w = 400, h = 120 }, footer_visible = true, state = { page = 1 },
        footer = { getHeight = function() return FOOTER end }, view_mode = pos and "scroll" or "page" }
    function ui.view:registerViewModule(name, w) w.view, w.ui = self, ui self.view_modules[name] = w end
    return opened(ui, features)
end
-- Where a name is underlined: letters `from` to `to` of line n, the book scrolled by `pos` (a letter is as
-- wide as a dot and its gap, 3 and 2: the row ends a gap before the box does)
local function under(n, from, to, pos) return 10 + from * 5 .. "-" .. 10 + to * 5 - 2 .. "@" .. (n - 1) * 24 + 18 - pos end

print("")
print("  [an EPUB that scrolls]")

TestRunner:test("read once, a third of a second after it was painted; its names move with the text", function()
    local o = openEpub(0)
    eq(o.paint(), "", "nothing is known yet")
    eq(o.doc.calls, 0, "and nothing is read while the page is drawn")
    eq(queue[1][1], 0.3)
    o.wait()
    eq(table.concat(read, " "), "1 2", "the pages with text on the screen")
    eq(o.paint(), under(1, 8, 18, 0))
    eq(#dirty, 1)
    eq(dirty[1][2].x .. " " .. dirty[1][2].y .. " " .. dirty[1][2].w, "50 0 50", "the refresh is of that line")
    o.doc.pos = 7
    o.paint() o.rest()
    eq(table.concat(read, " "), "1 2 3 4 5", "what came in at the foot, and the page after it")
    local calls = o.doc.calls
    o.doc.pos = 14
    eq(o.paint(), under(1, 8, 18, 14), "fourteen pixels further up")
    eq((o.tap(60, 3)), "Mara Quill")
    eq(#queue, 0)
    eq(o.doc.calls, calls, "nothing is read for it")
end)

TestRunner:test("a line off the screen's top or cut by its foot is not underlined, and no tap is for it", function()
    local o = openEpub(0)
    o.paint() o.rest()
    -- page 2's one line stands at 96 to 116: below 100 is the status bar
    eq(o.paint(), under(1, 8, 18, 0))
    eq(o.tap(20, 98), nil)
    o.doc.pos = 16
    eq(o.paint(), under(1, 8, 18, 16) .. " " .. under(5, 0, 5, 16), "right above the status bar it has its line")
    o.doc.pos = 20
    eq(o.paint(), under(5, 0, 5, 20), "the first line is gone at the top")
    eq(o.tap(60, 0), nil)
    eq((o.tap(20, 85)), "Quill")
end)

TestRunner:test("short pages and one with nothing on it: every page on the screen has its names, a name over a page's end one line", function()
    local o = openEpub(96)
    o.paint() o.wait()
    eq(table.concat(read, " "), "2 3 4 5")
    eq(o.paint(), under(5, 0, 5, 96) .. " " .. under(6, 0, 13, 96), "the name in line 9 is under the status bar")
    o.doc.pos = 120
    eq(o.paint(), under(6, 0, 13, 120) .. " " .. under(9, 9, 19, 120), "both words of it, half of it on either page")
    o.doc.pos = 192
    eq(o.doc:getCurrentPage(), 4)
    eq(o.paint(), under(9, 9, 19, 192))
end)

TestRunner:test("scrolled on, the next page brings its lines along; scrolled to a new one, the paint asks", function()
    local o = openEpub(96)
    o.paint() o.rest()
    eq(table.concat(read, " "), "2 3 4 5 6", "the page after the ones on the screen too")
    o.doc.pos = 216
    eq(o.paint(), under(13, 8, 18, 216))
    eq(#queue, 0)
    o.doc.pos = 0
    o.paint()
    eq(#queue, 1, "page 1, with no page turn told")
    o.rest()
    eq(table.concat(read, " "), "2 3 4 5 6 1")
    eq(o.paint(), under(1, 8, 18, 0))
end)

TestRunner:test("other letters, another margin: the old places are gone at once, all that is on the screen is found anew", function()
    local o = openEpub(0)
    o.paint() o.rest()
    o.doc.hash, o.doc.line = 2, 12
    eq(o.paint(), "")
    o.wait()
    -- half as high, twice as much of the book is on the screen
    eq(o.paint(), "50-98@6 10-33@54 10-73@66", "pages 1, 2 and 4")
    o.doc.margin = 30
    eq(o.paint(), "")
    o.wait()
    eq(o.paint(), "70-118@6 30-53@54 30-93@66")
end)

TestRunner:test("a setting changes: the old lines stay until the page was looked at, then all of it is drawn once", function()
    local features = {}
    local o = openEpub(120, features)
    o.paint() o.rest()
    local before = o.paint()
    eq(before, under(6, 0, 13, 120) .. " " .. under(9, 9, 19, 120))
    features.xray_marking_families, dirty = "places", {}
    known = { stamp = "x", forms = {} }
    xray = { result = json.encode({ type = "fiction", characters = { { name = "Theodora Lint", description = "d" } }, locations = {},
        themes = {}, lexicon = {}, timeline = {} }), timestamp = 2, full_document = true }
    XrayMarks.sync(o.plugin)
    eq(#dirty, 0)
    eq(o.paint(), before)
    o.wait()
    eq(o.paint(), under(6, 0, 13, 120))
    eq(#dirty, 1)
    eq(dirty[1][2], nil, "the whole page")
    features.xray_marking, dirty = false, {}
    XrayMarks.sync(o.plugin)
    eq(o.view.view_modules.koassistant_xray_marks, nil, "switched off")
    eq(#dirty, 1, "it is drawn without them")
    eq(o.tap(20, 5), nil)
end)

TestRunner:test("from page view to the continuous view and back: no line of the other view is left", function()
    local o = openEpub()
    o.paint() o.rest()
    eq(o.paint(), "8-16@28", "as the page stands on the screen")
    eq(table.concat(read, " "), "1", "page view looks at the page that is there")
    o.view.view_mode, o.doc.pos = "scroll", 0
    eq(o.paint(), "")
    eq((o.tap(12, 25)), nil)
    o.wait()
    eq(o.paint(), under(1, 8, 18, 0))
    o.view.view_mode, o.doc.pos = "page", nil
    eq(o.turn(1), "")
    o.wait()
    eq(o.paint(), "8-16@28")
end)

print("")
print("  [a scan would take the reader's selection off an EPUB's page]")

-- Something of the reader's on the page: how it comes, how it goes
local HELD = {
    { "words the reader holds", function(o) o.ui.highlight.hold_pos = {} end, function(o) o.ui.highlight.hold_pos = nil end },
    { "the passage an answer is about", function() SelectionMark.current = { kind = "native" } end, function() SelectionMark.current = nil end },
    { "KOReader's search", function(o) o.ui.search._koassistant_search_session = true end,
        function(o) o.ui.search._koassistant_search_session = nil end },
    { "KOReader's search, its window open", function(o) o.ui.search.search_dialog = { shown = true } end,
        function(o) o.ui.search.search_dialog.shown = false end },
    { "KOReader's window that goes through all results", function()
            top_window = { getButtonById = function(_s, id) return id == "result_counter" and {} or nil end }
        end, function() top_window = { getButtonById = function() end } end },
}
for _i, view in ipairs({ { "the continuous view", 0, under(1, 8, 18, 0) }, { "page view", nil, "8-16@28" } }) do
    for _j, held in ipairs(HELD) do
        TestRunner:test(view[1] .. ", " .. held[1] .. ": the scan waits, and the paint after it asks again", function()
            local o = openEpub(view[2])
            held[2](o)
            o.paint() o.rest()
            eq(o.paint(), "") o.rest()
            eq(o.doc.calls, 0, "nothing is read, however often the page is drawn")
            held[3](o)
            o.paint() o.wait()
            eq(o.paint(), view[3])
            top_window = nil
        end)
    end
end

TestRunner:test("page view: a page that was left while it waited is not looked at; in a PDF nothing waits", function()
    local o = openEpub()
    o.ui.highlight.hold_pos = {}
    o.paint() o.rest()
    o.ui.highlight.hold_pos = nil
    o.turn(4) o.rest()
    eq(table.concat(read, " "), "4")
    o = open()
    o.ui.highlight, o.ui.search = { hold_pos = {} }, { _koassistant_search_session = true }
    o.paint() o.wait()
    eq(o.paint(), "72-168@" .. foot(1))
end)

for _i, name in ipairs(MINE) do package.loaded[name] = saved[name] end
ContextExtractor.documentEndXPointer = document_end

return TestRunner:summary()
