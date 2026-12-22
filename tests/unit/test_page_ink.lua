-- What a touch on a page means (B085, koassistant/ui/page_ink.lua), on small pages
-- drawn here: the labels beside a chart, a box, a table between lines, a chart on
-- two axes, a drawing with nothing around it, a frame that would cut through a
-- drawing; what stays the text's or KOReader's; and how much of the page a touch
-- reads. Pure. No API calls, no screen.

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end
setupPaths()

local TestRunner = require("test_runner"):new()
local Frame = require("koassistant.ui.page_frame")
local PageInk = require("koassistant.ui.page_ink")

print("\n=== What a touch on a page means (page_ink.lua) ===")

-- A page to draw on, 600 by 800. `print` = lines of print: words of letters 2 wide with a
-- pixel between them, 6 high, a line every `pitch`.
local function page(paper)
    local W, H = 600, 800
    local ink = { w = W, h = H }
    local px = {}
    function ink.at(x, y) return px[y * W + x] or 0 end
    local function dot(x, y, v)
        ink.lines, ink.turned = nil, nil        -- (what a find has kept is of the page before)
        if x >= 0 and x < W and y >= 0 and y < H then px[y * W + x] = v or 200 end
    end
    function ink.fill(x0, y0, x1, y1, v)
        for y = y0, y1 do for x = x0, x1 do dot(x, y, v) end end
        return ink
    end
    function ink.border(x0, y0, x1, y1)
        return ink.fill(x0, y0, x1, y0).fill(x0, y1, x1, y1).fill(x0, y0, x0, y1).fill(x1, y0, x1, y1)
    end
    function ink.print(x0, y0, x1, lines, pitch)
        for line = 0, (lines or 1) - 1 do
            local at, n = x0, 0
            while at + 1 <= x1 do
                ink.fill(at, y0 + line * (pitch or 13), at + 1, y0 + line * (pitch or 13) + 5)
                n = n + 1
                at = at + (n % 6 == 0 and 7 or 3)
            end
        end
        return ink
    end
    -- a thin line across; `drop` = how far it sinks from end to end (a page scanned aslant)
    function ink.across(y, x0, x1, drop)
        for x = x0, x1 do dot(x, y + math.floor((drop or 0) * (x - x0) / (x1 - x0) + 0.5), 60) end
        return ink
    end
    -- a line drawn by hand from corner to corner: { x, y, x, y, … }
    function ink.curve(at)
        for i = 1, #at - 3, 2 do
            local x0, y0, x1, y1 = at[i], at[i + 1], at[i + 2], at[i + 3]
            local n = math.max(math.abs(x1 - x0), math.abs(y1 - y0))
            for k = 0, n do dot(math.floor(x0 + (x1 - x0) * k / n + 0.5), math.floor(y0 + (y1 - y0) * k / n + 0.5), 120) end
        end
        return ink
    end
    -- how many pixels `find` looks at
    function ink.counted(find)
        local at, reads = ink.at, 0
        ink.at = function(x, y) reads = reads + 1 return at(x, y) end
        find()
        ink.at = at
        return reads
    end
    if paper then
        -- a scan: the paper itself is a little uneven
        for y = 0, H - 1, 3 do for x = y % 2, W - 1, 4 do dot(x, y, 20) end end
    end
    return ink
end
local function px(f)
    local function whole(v) return tostring(math.floor(v + 0.5)):gsub("%.0$", "") end
    return whole(f.x0 * 600) .. " " .. whole(f.y0 * 800) .. " " .. whole(f.x1 * 600) .. " " .. whole(f.y1 * 800)
end
local function rect(x0, y0, x1, y1) return Frame.ofRect({ x = x0, y = y0, w = x1 - x0 + 1, h = y1 - y0 + 1 }, 600, 800) end

-- A plot in its box, the numbers and the names of its axes outside (the upright
-- one's name a little way off, as some programs set it), a caption well below, a
-- paragraph above and one beneath
local function chart(ink)
    ink.border(200, 300, 500, 450)
    for i = 0, 3 do
        ink.print(184, 297 + i * 50, 194, 1)            -- the numbers of the upright axis
        ink.print(192 + i * 100, 458, 206 + i * 100, 1) -- and of the other
    end
    ink.fill(162, 350, 167, 400)                        -- its name, turned
    ink.print(320, 473, 380, 1)                         -- the other's name
    ink.print(150, 500, 550, 2)                         -- the caption
    return ink.print(60, 200, 540, 6).print(60, 540, 540, 10)
end

TestRunner:test("a chart takes the numbers and the names of its axes in, and leaves the text around it", function()
    TestRunner:assertEqual(px(PageInk.withLabels(rect(200, 300, 500, 450), chart(page()))), "162 297 506 479")
    TestRunner:assertEqual(px(PageInk.withLabels(rect(200, 300, 500, 450), chart(page(true)))), "162 297 506 479", "on a scan")
end)

TestRunner:test("a caption close to a table goes with it, a paragraph as close does not", function()
    local ink = page().border(100, 300, 500, 400).print(150, 408, 450, 2).print(60, 440, 540, 9)
    TestRunner:assertEqual(px(PageInk.withLabels(rect(100, 300, 500, 400), ink)), "100 300 501 427")
    ink = page().border(100, 300, 500, 400).print(60, 408, 540, 9).print(60, 215, 540, 6)
    TestRunner:assertEqual(px(PageInk.withLabels(rect(100, 300, 500, 400), ink)), "100 300 501 401")
end)

TestRunner:test("text of two lines that is wider than a table stays out, near or further off", function()
    for _idx, y in ipairs({ 408, 412, 416, 420 }) do
        local ink = page().border(100, 300, 500, 400).print(60, y, 540, 2)
        TestRunner:assertEqual(px(PageInk.withLabels(rect(100, 300, 500, 400), ink)), "100 300 501 401", "at " .. y)
    end
    -- a caption close by goes with the table, the text further down stays out
    local ink = page().border(100, 300, 500, 400).print(150, 408, 450, 1).print(60, 432, 540, 2)
    TestRunner:assertEqual(px(PageInk.withLabels(rect(100, 300, 500, 400), ink)), "100 300 501 414")
end)

TestRunner:test("the longer reach is for the name behind an axis's numbers alone", function()
    -- a short line that far under a drawing without numbers is a heading or the text
    local ink = page().border(100, 300, 500, 400).print(100, 416, 260, 1)
    TestRunner:assertEqual(px(PageInk.withLabels(rect(100, 300, 500, 400), ink)), "100 300 501 401")
    -- behind the numbers it is the axis's name, on the right as well
    ink = page().border(100, 300, 500, 400).print(100, 406, 500, 1).print(250, 430, 350, 1)
        .print(506, 300, 520, 3).print(534, 340, 541, 2)
    TestRunner:assertEqual(px(PageInk.withLabels(rect(100, 300, 500, 400), ink)), "100 300 542 436")
end)

TestRunner:test("a column of text beside a drawing is not taken in", function()
    local ink = page().border(300, 300, 550, 500).print(60, 250, 292, 24)
    TestRunner:assertEqual(px(PageInk.withLabels(rect(300, 300, 550, 500), ink)), "300 300 551 501")
end)

TestRunner:test("the next panel of a comic is not taken in, nor the line of its border", function()
    local ink = page().border(50, 50, 290, 390).border(300, 50, 550, 390).border(50, 400, 290, 750).border(300, 400, 550, 750)
    TestRunner:assertEqual(px(PageInk.withLabels(rect(50, 50, 290, 390), ink)), "50 50 291 391")
    TestRunner:assertEqual(px(PageInk.withLabels(rect(300, 400, 550, 750), ink)), "300 400 551 751")
end)

TestRunner:test("labels at the page's edge are taken in up to the edge", function()
    local ink = page().border(20, 650, 500, 780).print(4, 700, 14, 1).print(300, 788, 330, 1)
    TestRunner:assertEqual(px(PageInk.withLabels(rect(20, 650, 500, 780), ink)), "4 650 501 794")
end)

TestRunner:test("a small plot is found by its box, with its grid and the marks of its axis", function()
    local ink = page().border(60, 300, 260, 370)
    for i = 0, 2 do ink.fill(56, 300 + i * 35, 60, 300 + i * 35).print(44, 298 + i * 35, 53, 1) end
    ink.across(335, 60, 260)                            -- a line of its grid
    ink.print(60, 200, 540, 5).print(60, 400, 540, 9)
    for _idx, at in ipairs({ 310, 335, 360 }) do
        local found = PageInk.boxAround(0.25, at / 800, ink)
        TestRunner:assertEqual(found and px(found), "56 300 261 371", "touched at " .. at)
    end
    TestRunner:assertEqual(px(PageInk.withLabels(PageInk.boxAround(0.25, 0.4, ink), ink)), "44 298 261 374")
    TestRunner:assertEqual(PageInk.boxAround(0.25, 0.27, ink), nil, "the paragraph above it")
    TestRunner:assertEqual(PageInk.boxAround(0.25, 0.55, ink), nil, "the paragraph under it")
    TestRunner:assertEqual(PageInk.boxAround(0.7, 0.42, ink), nil, "beside it")
end)

TestRunner:test("lines across without sides are no box, nor is one side", function()
    local ink = page().across(300, 60, 260).across(370, 60, 260)
    TestRunner:assertEqual(PageInk.boxAround(0.25, 0.42, ink), nil)
    TestRunner:assertEqual(PageInk.boxAround(0.25, 0.42, ink.fill(60, 300, 60, 370)), nil)
    TestRunner:assertTrue(PageInk.boxAround(0.25, 0.42, ink.fill(260, 300, 260, 370)) ~= nil)
end)

-- A table as papers have it, 60 to 540 across: a line over its head, one under
-- it, one at the end; with `last`, one over a last row too
local function lined(ink, y, rows, last, drop)
    local function line(at) return ink.across(at, 60, 540, drop) end
    line(y).print(70, y + 6, 100).print(300, y + 6, 330).print(500, y + 6, 530)
    line(y + 18)
    for i = 0, rows - 1 do
        local at = y + 26 + i * 16
        ink.print(70, at, 110).print(310, at, 330).print(510, at, 530)
    end
    local bottom = y + 26 + rows * 16
    line(bottom)
    if last then
        ink.print(70, bottom + 6, 90).print(310, bottom + 6, 330)
        line(bottom + 18)
    end
    return ink
end

TestRunner:test("a table that only lines across mark is found from its head, a row or its last row", function()
    local ink = lined(page(), 300, 8, true)             -- 300, 318, 454, 472
    ink.print(60, 200, 540, 5).print(60, 500, 540, 9)
    for _idx, at in ipairs({ { 0.5, 310 }, { 0.5, 380 }, { 0.3, 450 }, { 0.9, 462 } }) do
        local found = PageInk.betweenLines(at[1], at[2] / 800, ink)
        TestRunner:assertEqual(found and px(found), "60 300 541 473", "touched at " .. at[2])
    end
    -- (a head over two columns has a line of its own)
    ink.across(309, 260, 540)
    TestRunner:assertEqual(px(PageInk.betweenLines(0.6, 314 / 800, ink)), "60 300 541 473", "touched under a shorter line")
    TestRunner:assertEqual(PageInk.betweenLines(0.5, 220 / 800, ink), nil, "the paragraph above it")
    TestRunner:assertEqual(PageInk.betweenLines(0.5, 520 / 800, ink), nil, "the paragraph under it")
    TestRunner:assertEqual(PageInk.betweenLines(0.05, 380 / 800, ink), nil, "beside it")
end)

TestRunner:test("a table on a page that was scanned aslant is found too", function()
    local found = PageInk.betweenLines(0.5, 0.5, lined(page(true), 300, 8, false, 4))
    TestRunner:assertEqual(found and px(found), "60 302 541 457")
end)

TestRunner:test("the text between a line at the top of the page and a table is no table", function()
    local ink = lined(page().across(60, 60, 540).print(60, 80, 540, 14), 300, 8)
    TestRunner:assertEqual(PageInk.betweenLines(0.5, 150 / 800, ink), nil)
    TestRunner:assertEqual(px(PageInk.betweenLines(0.5, 380 / 800, ink)), "60 300 541 455", "the table is")
end)

TestRunner:test("the text between two tables is in neither", function()
    local ink = lined(lined(page(), 100, 6), 500, 6)
    ink.print(60, 260, 540, 14)
    TestRunner:assertEqual(PageInk.betweenLines(0.5, 350 / 800, ink), nil)
    TestRunner:assertEqual(px(PageInk.betweenLines(0.5, 170 / 800, ink)), "60 100 541 223", "the first")
    TestRunner:assertEqual(px(PageInk.betweenLines(0.5, 510 / 800, ink)), "60 500 541 623", "the second, from its head")
end)

TestRunner:test("the gap between two panels of a comic is in no table", function()
    local ink = page().border(50, 50, 290, 390).border(50, 398, 290, 750)
    TestRunner:assertEqual(PageInk.betweenLines(0.25, 394 / 800, ink), nil)
    TestRunner:assertEqual(px(PageInk.boxAround(0.25, 0.2, ink)), "50 50 291 391", "each panel is a box")
end)

TestRunner:test("print is no line, two lines are no table, nor is a dark thing", function()
    TestRunner:assertEqual(PageInk.betweenLines(0.5, 0.5, page().print(60, 100, 540, 45)), nil, "a page of text")
    TestRunner:assertEqual(PageInk.betweenLines(0.5, 0.5, page().across(300, 60, 540).across(500, 60, 540)), nil)
    local ink = page().fill(60, 300, 540, 330).fill(60, 380, 540, 410).fill(60, 460, 540, 490)
    TestRunner:assertEqual(PageInk.betweenLines(0.5, 0.45, ink), nil, "three bars")
    TestRunner:assertEqual(PageInk.betweenLines(0.5, 0.5, page()), nil, "an empty page")
end)

--------------------------------------------------------------------------------
-- Which of all these a touch means
--------------------------------------------------------------------------------

-- What a touch at a pixel finds. `asked` = what KOReader answers: { panel, block }
-- as rectangles { x0, y0, x1, y1 }, comic
local function find(ink, x, y, asked)
    asked = asked or {}
    local found = PageInk.find((x + 0.5) / 600, (y + 0.5) / 800, ink, {
        panel = asked.panel and rect(table.unpack(asked.panel)),
        block = function() return asked.block and rect(table.unpack(asked.block)) end,
        comic = asked.comic,
    })
    return found and px(found)
end

-- A plot on two axes and nothing else around it, as many papers have it: a line up
-- the side, one along the foot, two curves that keep clear of both and go on over
-- the upper end, numbers and names; print above it and under it
local function axes(ink)
    ink.fill(200, 300, 200, 450).fill(200, 450, 400, 450)
    ink.curve({ 230, 290, 260, 340, 300, 352, 399, 360 }).curve({ 215, 296, 250, 380, 300, 405, 399, 412 })
    for i = 0, 3 do ink.print(184, 297 + i * 50, 194, 1).print(202 + i * 60, 458, 212 + i * 60, 1) end
    ink.fill(172, 350, 177, 400).print(270, 470, 330, 1)
    return ink.print(60, 200, 540, 5).print(60, 520, 540, 9)
end

TestRunner:test("a chart on two axes without a border is found, whole and with its labels", function()
    local ink = axes(page())
    for _idx, at in ipairs({ { 250, 440 }, { 380, 310 }, { 210, 430 }, { 300, 380 }, { 390, 356 } }) do
        TestRunner:assertEqual(find(ink, at[1], at[2]), "172 290 401 476", "touched at " .. at[1] .. " " .. at[2])
    end
    TestRunner:assertEqual(find(axes(page(true)), 250, 440), "172 290 401 476", "on a scan")
    TestRunner:assertEqual(find(ink, 300, 230, { block = { 60, 200, 540, 257 } }), "60 200 541 258", "the text above it")
    TestRunner:assertEqual(find(ink, 300, 560, { block = { 60, 520, 540, 629 } }), "60 520 541 630", "the text under it")
end)

TestRunner:test("a touch on a chart's numbers, or on the name of an axis, means the chart", function()
    local ink = axes(page())
    TestRunner:assertEqual(find(ink, 266, 460), "172 290 401 476", "a number under it, which is no block")
    TestRunner:assertEqual(find(ink, 300, 472, { block = { 270, 470, 330, 475 } }), "172 290 401 476", "the name of the lower axis")
    TestRunner:assertEqual(find(ink, 174, 380, { block = { 172, 350, 177, 400 } }), "172 290 401 476", "of the upright one")
    ink = chart(page())
    TestRunner:assertEqual(find(ink, 294, 461, { block = { 192, 458, 506, 463 } }), "162 297 506 479", "with a border too")
    -- the caption, which stands clear of the chart, is itself
    TestRunner:assertEqual(find(ink, 300, 502, { block = { 150, 500, 550, 518 } }), "150 500 551 519")
end)

TestRunner:test("the grid of a chart is no table", function()
    local ink = page().fill(60, 300, 60, 450).fill(60, 450, 540, 450)
    for i = 0, 2 do ink.across(300 + i * 50, 60, 540) end
    ink.curve({ 60, 440, 200, 310, 400, 430, 540, 305 })
    TestRunner:assertEqual(px(PageInk.betweenLines(0.5, 415 / 800, ink)), "60 300 541 451", "(its lines alone would pass for one)")
    TestRunner:assertEqual(find(ink, 300, 415), "60 300 541 451")
    ink = page().fill(60, 300, 60, 450).fill(60, 450, 540, 450).across(400, 60, 540).across(425, 60, 540)
    TestRunner:assertEqual(find(ink, 300, 415), "60 300 541 451", "where only a part of the grid is dark enough")
end)

TestRunner:test("a drawing with nothing around it is found by the white paper", function()
    -- three boxes, an arrow from one to the next
    local ink = page().border(200, 300, 260, 330).border(200, 350, 260, 380).border(200, 400, 260, 430)
        .fill(230, 332, 230, 347).fill(230, 382, 230, 397).print(60, 200, 540, 5).print(60, 460, 540, 9)
    TestRunner:assertEqual(find(ink, 245, 340), "200 300 261 431", "beside an arrow")
    TestRunner:assertEqual(find(ink, 230, 415), "200 300 261 431", "in a box")
    TestRunner:assertEqual(find(ink, 300, 365), nil, "beside the drawing")
    TestRunner:assertEqual(find(ink, 30, 230), nil, "the page's margin")
    TestRunner:assertEqual(find(ink, 300, 285), nil, "between the text and the drawing")
    TestRunner:assertEqual(find(page(), 300, 400), nil, "an empty page")
end)

TestRunner:test("a drawing whose lines are all short is one too, a line over the footnotes makes none", function()
    -- six boxes in two rows, arrows between them: no line goes through half of it
    local ink = page()
    for row = 0, 1 do
        for col = 0, 2 do
            local x, y = 150 + col * 110, 300 + row * 60
            ink.border(x, y, x + 70, y + 30)
            for dot = 0, col < 2 and 9 or -1 do ink.fill(x + 73 + dot * 4, y + 15, x + 74 + dot * 4, y + 15) end
        end
    end
    ink.fill(405, 333, 405, 357)
    ink.print(60, 200, 540, 5).print(60, 440, 540, 9)
    TestRunner:assertEqual(find(ink, 300, 345, { block = { 180, 300, 330, 390 } }), "150 300 441 391")
    -- close print; the block of it ends in the middle of the line over the footnotes
    ink = page().across(335, 60, 250)
    for line = 0, 11 do
        for x = 60, 540, 4 do ink.fill(x, 200 + line * 13, x + 1, 205 + line * 13) end
    end
    TestRunner:assertEqual(find(ink, 100, 260, { block = { 60, 200, 200, 350 } }), "60 200 201 351")
end)

TestRunner:test("KOReader's block that would cut through a drawing gives the whole of it", function()
    local ink = axes(page())
    TestRunner:assertEqual(find(ink, 300, 454, { block = { 250, 295, 350, 470 } }), "172 290 401 476")
    -- a curve alone goes across the block's edge, aslant
    ink = page().fill(100, 300, 100, 420).fill(100, 420, 300, 420).curve({ 100, 420, 180, 330, 300, 310 })
    TestRunner:assertEqual(find(ink, 320, 425, { block = { 100, 300, 170, 420 } }), "100 300 301 421")
end)

TestRunner:test("a block of text stays KOReader's, whatever stands near it", function()
    -- a line over the footnotes, a table right under
    local ink = page().print(60, 200, 540, 10).across(335, 60, 250).print(60, 340, 540, 2)
    TestRunner:assertEqual(find(ink, 300, 260, { block = { 60, 200, 540, 322 } }), "60 200 541 323")
    TestRunner:assertEqual(find(ink, 300, 345, { block = { 60, 340, 540, 358 } }), "60 340 541 359", "the footnote")
    ink = lined(page().print(60, 200, 540, 7), 288, 6)
    TestRunner:assertEqual(find(ink, 300, 240, { block = { 60, 200, 540, 283 } }), "60 200 541 284")
    -- a heading over a paragraph
    ink = page().print(60, 200, 200, 1).print(60, 214, 540, 8)
    TestRunner:assertEqual(find(ink, 100, 202, { block = { 60, 200, 200, 205 } }), "60 200 201 206")
end)

TestRunner:test("a word of joined letters is a word, not a drawing", function()
    -- Arabic: the letters of a word hang on one stroke; the words stand well apart
    local ink = page(true)
    for line = 0, 5 do
        for word = 0, 6 do
            local x, y = 60 + word * 70, 300 + line * 30
            ink.fill(x, y + 8, x + 55, y + 9).fill(x + 5, y, x + 6, y + 8).fill(x + 30, y + 2, x + 31, y + 8).fill(x + 50, y + 10, x + 51, y + 14)
        end
    end
    TestRunner:assertEqual(find(ink, 210, 368, { block = { 60, 360, 535, 374 } }), "60 360 536 375")
end)

TestRunner:test("the part of a drawing that KOReader's search finds stands for the whole of it", function()
    -- two boxes and a little arrow; KOReader finds the lower one, whose corner is open
    local ink = page().border(230, 320, 300, 345).border(200, 350, 330, 450).fill(265, 312, 265, 319)
        .fill(300, 350, 330, 350, 0).fill(330, 351, 330, 380, 0)
    TestRunner:assertEqual(find(ink, 260, 400, { panel = { 200, 350, 330, 450 } }), "200 312 331 451")
    -- more than twice as much is something else that happens to touch it
    ink.border(200, 455, 330, 700)
    TestRunner:assertEqual(find(ink, 260, 400, { panel = { 200, 350, 330, 450 } }), "200 350 331 451")
end)

TestRunner:test("a thing with a border is itself, however close the next one", function()
    local ink = page().border(50, 50, 290, 390).border(294, 50, 550, 390).border(50, 394, 290, 750)
    TestRunner:assertEqual(find(ink, 100, 100, { panel = { 50, 50, 290, 390 } }), "50 50 291 391")
    TestRunner:assertEqual(find(ink, 100, 100), "50 50 291 391")
end)

TestRunner:test("in a comic KOReader's search stands: panels with a slanting border are not joined", function()
    local ink = page().fill(50, 50, 330, 50).curve({ 50, 50, 50, 390, 290, 390, 330, 50 })
        .curve({ 336, 50, 550, 50, 550, 390, 296, 390, 336, 50 })
    TestRunner:assertEqual(find(ink, 100, 100, { panel = { 50, 50, 330, 390 }, comic = true }), "50 50 331 391")
    TestRunner:assertEqual(find(ink, 100, 100, { block = { 50, 50, 310, 390 }, comic = true }), "50 50 311 391")
end)

TestRunner:test("nothing grows over most of the page", function()
    -- a drawing that everything on the page touches
    local ink = page().fill(60, 60, 60, 740).fill(60, 400, 540, 400).print(64, 60, 540, 52)
    TestRunner:assertEqual(find(ink, 300, 404, { block = { 200, 380, 400, 420 } }), "200 380 401 421", "KOReader's answer")
    TestRunner:assertEqual(find(ink, 300, 404), nil)
end)

TestRunner:test("a touch looks at no more of the page than it needs", function()
    local all = 600 * 800
    local ink = page().fill(100, 200, 500, 500, 150).print(60, 520, 540, 18).print(60, 60, 540, 10)     -- a photograph, text
    for _idx, at in ipairs({ { 300, 350 }, { 495, 210 }, { 300, 508 }, { 580, 400 }, { 90, 350 } }) do
        ink.lines, ink.turned = nil, nil
        local reads = ink.counted(function() find(ink, at[1], at[2]) end)
        TestRunner:assertTrue(reads < 1.5 * all, string.format("%d pixels at %d %d", reads, at[1], at[2]))
    end
    -- the lines of the page over one column are looked for once
    ink = lined(page(), 300, 8)
    local first = ink.counted(function() PageInk.betweenLines(0.5, 0.45, ink) end)
    local again = ink.counted(function() PageInk.betweenLines(0.5, 0.5, ink) end)
    TestRunner:assertTrue(again < first / 2, first .. " pixels, then " .. again)
end)

return TestRunner:summary()
