-- Names as links in a text of ours (koassistant/xray/name_links.lua; B1047): on
-- an X-Ray's pages and on the card a tapped name opens.
--
--   * a line of text as HTML: its names links, everything else as written; a
--     name word by word, since the page engine gives a link of several words in
--     a right-to-left script a place of no width, and one that wraps the space
--     at the line's end as well
--   * where the names stand on the page shown: one place for each line a name
--     is written on, whatever order its words come in
--   * the dotted line there, painted over the finished page: the one painter
--     of the marks in the book
--   * a tap on a name, or just beside it, is its caller's; other links stay
--     the widget's; in a text in parts, a tap anywhere in a part
--   * a link over the text (the way back on a card) has all that stands over
--     the line after it, what the text's widget is not handed too (B1143)
-- What a screen shows of it: tests/scenarios/s28_xray_pages.lua (the pages) and
-- s20_xray_card_popup.lua (the cards).
--
-- Run: lua tests/unit/test_name_links.lua  (or lua tests/run_tests.lua --unit)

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
local NameLinks = require("koassistant.xray.name_links")

local function eq(got, want, what) TestRunner:assertEqual(got, want, what) end
-- Runs `fn` with the reader's screen and settings as said, and puts them back
local function on(device, settings, fn)
    local saved_device, saved_blit, saved_reader = package.loaded["device"], package.loaded["ffi/blitbuffer"], _G.G_reader_settings
    package.loaded["device"] = {
        isTouchDevice = function() return device.touch ~= false end,
        screen = { scaleBySize = function(_s, n) return n * (device.scale or 1) end, scaleByDPI = function(_s, n) return n end },
    }
    package.loaded["ffi/blitbuffer"] = { COLOR_DARK_GRAY = "gray" }
    _G.G_reader_settings = {
        isTrue = function(_s, k) return settings[k] == true end, isFalse = function(_s, k) return settings[k] == false end,
    }
    local ok, err = pcall(fn)
    package.loaded["device"], package.loaded["ffi/blitbuffer"], _G.G_reader_settings = saved_device, saved_blit, saved_reader
    if not ok then error(err, 0) end
end

-- A name as a link in the HTML: word by word
local function a(n, text)
    local n_word = 0
    return (text:gsub("%S+", function(word)
        n_word = n_word + 1
        return '<a href="koaentry://' .. n .. "." .. n_word .. '" style="color:#000000; text-decoration:none">' .. word .. "</a>"
    end))
end
-- Every place where one of `names` stands in a line, as the finder hands them out
local function finder(...)
    local names = { ... }
    return function(line)
        local out = {}
        for _idx, name in ipairs(names) do
            local s, e = line:find(name, 1, true)
            if s then out[#out + 1] = { s = s, e = e, name = name } end
        end
        table.sort(out, function(x, y) return x.s < y.s end)
        return out
    end
end

print("")
print("  [the text]")

TestRunner:test("a line of text: its names links, in the text's own black and without the engine's line; the rest as written", function()
    local links = NameLinks.new(finder("Osric", "the weir"))
    eq(links:html("<Osric> & co. at the weir."), "&lt;" .. a(1, "Osric") .. "&gt; &amp; co. at " .. a(2, "the weir") .. ".")
    eq(links:html("Nobody < here."), "Nobody &lt; here.")
    eq(links:html("Osric!"), a(3, "Osric") .. "!", "the numbers run on through the text")
    eq(#links.names .. " " .. links.names[2].name, "3 the weir")
    TestRunner:assertTrue(links:any())
    -- a text that names nobody, and a line with no finder at all (a card's way back alone)
    links = NameLinks.new(finder("Osric"))
    eq(links:html("Nobody & nothing."), "Nobody &amp; nothing.")
    TestRunner:assertTrue(not links:any())
    links = NameLinks.new(nil)
    eq(links:html("Osric & co."), "Osric &amp; co.")
    eq(links:link("Gil & Jory", { name = "x" }), a(1, "Gil &amp; Jory"), "one name by itself")
    TestRunner:assertTrue(links:any())
end)

TestRunner:test("a name is written word by word, each with the name's number and its own", function()
    local links = NameLinks.new(finder("سلمى بنت طارق", "Gil Rook"))
    local look = '" style="color:#000000; text-decoration:none">'
    eq(links:html("جاءت سلمى بنت طارق و Gil Rook."),
        'جاءت <a href="koaentry://1.1' .. look .. 'سلمى</a> <a href="koaentry://1.2' .. look .. 'بنت</a> <a href="koaentry://1.3'
        .. look .. 'طارق</a> و <a href="koaentry://2.1' .. look .. 'Gil</a> <a href="koaentry://2.2' .. look .. "Rook</a>.")
    eq(#links.names, 2, "and is one name")
end)

print("")
print("  [on the screen]")

-- KOReader's HTML widget as far as the links need it: `pages` = what the
-- engine reports of each page's links, `texts` = where its lines stand
local function widget(pages, texts)
    local w = { page_number = 1, dimen = { x = 0, y = 0 }, opened = 0, painted = {}, taps = {} }
    w.document = { openPage = function(_d, n)
        w.opened = w.opened + 1
        local closed
        return { getPageLinks = function() assert(not closed) return pages[n] end, close = function() closed = true end,
            getPageText = function()
                assert(not closed)
                local lines = {}
                for i, l in ipairs(assert(texts, "nobody asked for the lines")[n]) do lines[i] = { x0 = 0, y0 = l[1], x1 = 300, y1 = l[2] } end
                return lines
            end }
    end }
    function w.paintTo(self, _bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        self.painted[#self.painted + 1] = "page"
    end
    function w.getLinkByPosition() return { uri = "KOReader's" } end
    function w.html_link_tapped_callback(link) w.taps[#w.taps + 1] = link.uri end
    w.bb = { paintRect = function(_bb, x, y, width, height, color)
        w.painted[#w.painted + 1] = table.concat({ x, y, width, height, color }, " ")
    end }
    return w
end
local function link(uri, x0, y0, x1, y1) return { uri = "koaentry://" .. uri, x0 = x0, y0 = y0, x1 = x1, y1 = y1 } end

TestRunner:test("where the names stand: a place for each line, a name's words together whatever their order", function()
    local links = NameLinks.new(finder("Osric Dunmere", "سلمى بنت طارق"))
    links:html("Osric Dunmere and سلمى بنت طارق")
    local w = widget({ {
        link("1.1", 90, 10, 140, 30), link("1.2", 0, 40, 60, 60),     -- wrapped: two lines
        -- from right to left, the first word furthest right; its last word on the next line
        link("2.1", 120, 40, 150, 60), link("2.2", 95, 40, 115, 60), link("2.3", 170, 70, 200, 90),
        { uri = "https://a.example/koaentry://1", x0 = 0, y0 = 0, x1 = 9, y1 = 9 }, link("7", 0, 0, 9, 9),
    } })
    local out = {}
    for _idx, p in ipairs(links:places(w)) do
        out[#out + 1] = p.name.name:sub(1, 5) .. " " .. table.concat({ p.x0, p.y0, p.x1, p.y1, "+" .. math.ceil(p.foot - p.y1) }, ",")
    end
    eq(table.concat(out, " | "), "Osric 90,10,140,30,+3 | Osric 0,40,60,60,+3 | سل" .. ("م"):sub(1, 1) .. " 95,40,150,60,+3 | سل"
        .. ("م"):sub(1, 1) .. " 170,70,200,90,+3", "its dots at the line's foot, a little under the link's own box")
    -- a word the engine names from its right edge to its left one
    links = NameLinks.new(nil)
    links:link("Osric", { name = "Osric" })
    local p = links:places(widget({ { link("1.1", 104, 0, 56, 20) } }))[1]
    eq(p.x0 .. " " .. p.x1, "56 104", "never a place of less than no width")
end)

TestRunner:test("the dotted line: painted over the finished page, under each name; looked up once for a page", function()
    on({}, {}, function()
        local links = NameLinks.new(finder("Osric"))
        links:html("Osric")
        local w = widget({ { link("1", 10.4, 20, 21.6, 39.5) }, {} })
        links:dress(w, function() end)
        w:paintTo(w.bb, 100, 200)
        eq(table.concat(w.painted, " | "), "page | 110 241 3 2 gray | 115 241 3 2 gray | 120 241 2 2 gray")
        w:paintTo(w.bb, 0, 0)
        eq(w.opened, 1, "the page's links are read once, not at every repaint")
        w.page_number, w.painted = 2, {}
        w:paintTo(w.bb, 0, 0)
        eq(table.concat(w.painted, " | "), "page", "scrolled to a page that names nobody")
        eq(w.opened, 2)
    end)
end)

TestRunner:test("the painter is the book's too: dashes for who is ahead of the reader, nothing for a box too small", function()
    on({ scale = 2 }, {}, function()
        local painted = {}
        local bb = { paintRect = function(_bb, x, y, w, h) painted[#painted + 1] = table.concat({ x, y, w, h }, " ") end }
        NameLinks.dots(bb, { { x = 0, y = 0, w = 24, h = 40, ahead = true }, { x = 5, y = 0, w = 6, h = 40 },
            { x = 0, y = 0, w = 9, h = 4 }, { x = 0, y = 0, w = 0, h = 40 }, { x = 0 } })
        eq(table.concat(painted, " | "), "0 36 14 4 | 18 36 6 4 | 5 36 6 4")
    end)
end)

TestRunner:test("a tap on a name or just beside it, the nearest one's; any other link is the widget's own", function()
    local settings = {}
    on({}, settings, function()
        local links = NameLinks.new(finder("Osric", "Gil"))
        links:html("Osric and Gil")
        local w = widget({ { link("1", 100, 100, 160, 120), link("2", 175, 100, 200, 120) } })
        local tapped
        links:dress(w, function(name, place) tapped = name.name .. " " .. table.concat({ place.x, place.y, place.w, place.h }, " ") end)
        w:paintTo(w.bb, 0, 0)
        w.dimen.x, w.dimen.y = 1000, 2000
        local function at(x, y, close_to)
            local l = (close_to or w):getLinkByPosition({ x = x, y = y })
            return l.name and l.name.name or l.uri
        end
        eq(at(130, 110), "Osric")
        eq(at(130, 129), "Osric", "under the word, where its line is")
        eq(at(130, 131), "KOReader's", "further off the tap is the page's")
        eq(at(92, 92), "KOReader's", "the corner is as far as it is")
        eq(at(166, 110), "Osric", "between two: the nearer one")
        eq(at(169, 110), "Gil")
        settings.larger_tap_area_to_follow_links = true
        eq(at(130, 149), "Osric", "KOReader's larger tap area around links")
        -- a card has a use of its own for a tap beside its names
        local card = widget({ { link("1", 100, 100, 160, 120) } })
        links:dress(card, function() end, { close = true })
        eq(at(130, 129, card) .. " " .. at(130, 135, card), "Osric KOReader's", "never more than the smaller reach there")
        -- the tap itself
        w.html_link_tapped_callback(w:getLinkByPosition({ x = 180, y = 110 }))
        eq(tapped, "Gil 1175 2100 25 23", "handed over with its place on the screen, its dots with it")
        tapped = nil
        w.html_link_tapped_callback({ uri = "https://a.example/" })
        eq(tostring(tapped) .. " " .. table.concat(w.taps, ","), "nil https://a.example/", "another link goes where it went")
    end)
end)

TestRunner:test("a text in parts, a name at the head of each: a tap is the part's it falls in, one above the first nobody's", function()
    on({}, {}, function()
        local links = NameLinks.new()
        for _idx, name in ipairs({ "Osric Dunmere", "Gil", "Jory" }) do links:link(name, { name = name }) end
        -- (the second one's name wrapped: its part starts at the first of its lines)
        local w = widget({ { link("1.1", 0, 40, 50, 60), link("1.2", 55, 40, 120, 60), link("2.1", 150, 100, 190, 120), link("2.1", 0, 120, 20, 140),
            link("3.1", 0, 200, 40, 220) } })
        local tapped = {}
        links:dress(w, function(name) tapped[#tapped + 1] = name.name end, { close = true, parts = true })
        w:paintTo(w.bb, 0, 0)
        local function at(x, y)
            local l = w:getLinkByPosition({ x = x, y = y })
            return l and l.name.name or "nobody"
        end
        eq(at(20, 10), "nobody")
        eq(at(20, 40) .. ", " .. at(500, 99) .. ", " .. at(400, 100) .. ", " .. at(300, 199) .. ", " .. at(10, 5000),
            "Osric Dunmere, Osric Dunmere, Gil, Gil, Jory")
        w.html_link_tapped_callback(w:getLinkByPosition({ x = 300, y = 170 }))
        eq(table.concat(tapped, ","), "Gil")
        TestRunner:assertTrue(#w.painted > 1, "the names have their dotted lines")
    end)
end)

TestRunner:test("a link over the text has everything over the line after it, beside the text and above it too; under that line nothing changes", function()
    on({}, {}, function()
        local links = NameLinks.new(finder("Gil"))
        eq(links:head("\u{2190} Osric", { name = "back" }), a(1, "\u{2190} Osric"), "written as any link")
        links:html("Gil Rook")
        -- the way back, Gil's name in bold under a gap, his text; on the second page a name alone
        local w = widget({ { link("1.1", 4, 4, 12, 20), link("1.2", 16, 4, 70, 20), link("2.1", 0, 80, 40, 100) }, { link("2.1", 0, 4, 40, 24) } },
            { { { 4, 20 }, { 34, 56 }, { 80, 100 } }, { { 4, 24 } } })
        local tapped = {}
        links:dress(w, function(name) tapped[#tapped + 1] = name.name end, { close = true })
        w:paintTo(w.bb, 1000, 2000)
        local function at(x, y)
            local l = w:getLinkByPosition({ x = x, y = y })
            return l and l.name and l.name.name or l.uri
        end
        eq(at(30, 12) .. " " .. at(290, 0) .. " " .. at(290, 33), "back back back", "the whole width, down to the name in bold")
        eq(at(30, 34) .. " " .. at(290, 34), "KOReader's KOReader's", "on that name the tap is the card's")
        eq(at(20, 90), "Gil", "a name in the text")
        -- what the widget is not handed: on the screen, over its box, and left of it
        eq(w:tapBesideText({ x = 1200, y = 1990 }), true)
        eq(w:tapBesideText({ x = 985, y = 2030 }), true)
        eq(w:tapBesideText({ x = 985, y = 2034 }), false, "beside the text itself")
        eq(table.concat(tapped, " "), "back back")
        w.page_number = 2
        eq(at(290, 0), "KOReader's", "scrolled on, the line is out of sight and has nothing")
        eq(w:tapBesideText({ x = 1200, y = 1990 }), false)
        -- of a name so long that it takes two lines, both; with nothing under it, its own line
        links = NameLinks.new()
        links:head("\u{2190} Osric of the Lower Gate", { name = "back" })
        w = widget({ { link("1.1", 4, 4, 200, 20), link("1.2", 4, 24, 90, 40) } }, { { { 4, 20 }, { 24, 40 } } })
        links:dress(w, function() end, { close = true })
        eq(at(290, 22), "back")
        eq(at(290, 60), "KOReader's")
        eq(at(50, 45), "back", "as near as any link")
        -- a card of several: over the first name the way back, under it each name's part
        links = NameLinks.new()
        links:head("\u{2190} Osric", { name = "back" })
        links:link("Gil", { name = "Gil" })
        w = widget({ { link("1.1", 4, 4, 60, 20), link("2.1", 0, 60, 40, 80) } }, { { { 4, 20 }, { 30, 46 }, { 60, 80 }, { 84, 100 } } })
        links:dress(w, function() end, { close = true, parts = true })
        eq(at(290, 0) .. " " .. at(290, 40) .. " " .. at(290, 60) .. " " .. at(290, 300), "back back Gil Gil")
    end)
end)

TestRunner:test("no name is a link where a tap on one does nothing", function()
    local function followed(device, settings)
        local got
        on(device, settings, function() got = NameLinks.followed() end)
        return got
    end
    eq(followed({}, {}), true)
    eq(followed({ touch = false }, {}), false, "a reader with keys alone")
    eq(followed({}, { tap_to_follow_links = false }), false, "KOReader's own setting for links in a text")
end)

return TestRunner:summary()
