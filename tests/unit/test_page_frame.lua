-- The frame a reader draws on a page (B085, koassistant/ui/page_frame.lua):
-- its eight points, a drag in any direction, a point pulled past the other
-- side, the smallest frame, the crosses of a reader with keys, the rectangle in
-- the file. Pure. No API calls, no screen.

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

local function near(a, b) return math.abs(a - b) < 1e-9 end
local function show(f) return string.format("%.3f %.3f %.3f %.3f", f.x0, f.y0, f.x1, f.y1) end

print("\n=== A page's frame (page_frame.lua) ===")

TestRunner:test("a drag in any direction gives the same frame", function()
    local want = "0.200 0.300 0.700 0.900"
    TestRunner:assertEqual(show(Frame.between(0.2, 0.3, 0.7, 0.9)), want)
    TestRunner:assertEqual(show(Frame.between(0.7, 0.9, 0.2, 0.3)), want)
    TestRunner:assertEqual(show(Frame.between(0.7, 0.3, 0.2, 0.9)), want)
    TestRunner:assertEqual(show(Frame.between(0.2, 0.9, 0.7, 0.3)), want)
end)

TestRunner:test("a finger that leaves the page counts as at its edge", function()
    TestRunner:assertEqual(show(Frame.between(-0.4, 0.5, 1.8, 2)), "0.000 0.500 1.000 1.000")
end)

TestRunner:test("the eight points stand at the corners and the middles of the sides", function()
    local f = { x0 = 0.2, y0 = 0.4, x1 = 0.6, y1 = 0.8 }
    local want = {
        tl = { 0.2, 0.4 }, t = { 0.4, 0.4 }, tr = { 0.6, 0.4 },
        l = { 0.2, 0.6 }, r = { 0.6, 0.6 },
        bl = { 0.2, 0.8 }, b = { 0.4, 0.8 }, br = { 0.6, 0.8 },
    }
    local seen = 0
    for _idx, name in ipairs(Frame.POINTS) do
        local x, y = Frame.point(f, name)
        TestRunner:assertTrue(near(x, want[name][1]) and near(y, want[name][2]), name .. " at " .. x .. " " .. y)
        seen = seen + 1
    end
    TestRunner:assertEqual(seen, 8)
end)

TestRunner:test("the nearest point is judged in pixels, not in shares of the page", function()
    -- a page twice as high as wide: 0.1 down is twice as far as 0.1 across
    local f = { x0 = 0.4, y0 = 0.4, x1 = 0.6, y1 = 0.6 }
    local name, d = Frame.nearest(f, 0.4, 0.4, 500, 1000)
    TestRunner:assertEqual(name, "tl")
    TestRunner:assertTrue(near(d, 0))
    name, d = Frame.nearest(f, 0.42, 0.35, 500, 1000)
    TestRunner:assertEqual(name, "tl")
    TestRunner:assertTrue(math.abs(d - math.sqrt(10 * 10 + 50 * 50)) < 1e-6, "distance " .. d)
    name = Frame.nearest(f, 0.5, 0.3, 500, 1000)
    TestRunner:assertEqual(name, "t")
    name = Frame.nearest(f, 0.9, 0.5, 500, 1000)
    TestRunner:assertEqual(name, "r")
end)

TestRunner:test("a corner moves two sides, a side's middle one", function()
    local f = { x0 = 0.2, y0 = 0.4, x1 = 0.6, y1 = 0.8 }
    TestRunner:assertEqual(show(Frame.move(f, "tl", 0.1, 0.3)), "0.100 0.300 0.600 0.800")
    TestRunner:assertEqual(show(Frame.move(f, "br", 0.9, 0.9)), "0.200 0.400 0.900 0.900")
    TestRunner:assertEqual(show(Frame.move(f, "tr", 0.7, 0.1)), "0.200 0.100 0.700 0.800")
    TestRunner:assertEqual(show(Frame.move(f, "bl", 0.1, 0.7)), "0.100 0.400 0.600 0.700")
    TestRunner:assertEqual(show(Frame.move(f, "t", 0.9, 0.1)), "0.200 0.100 0.600 0.800")
    TestRunner:assertEqual(show(Frame.move(f, "b", 0.9, 0.9)), "0.200 0.400 0.600 0.900")
    TestRunner:assertEqual(show(Frame.move(f, "l", 0.1, 0.1)), "0.100 0.400 0.600 0.800")
    TestRunner:assertEqual(show(Frame.move(f, "r", 0.9, 0.1)), "0.200 0.400 0.900 0.800")
    TestRunner:assertEqual(show(f), "0.200 0.400 0.600 0.800", "the frame handed in stays")
end)

TestRunner:test("a point pulled past the side across from it turns the frame over", function()
    local f = { x0 = 0.2, y0 = 0.4, x1 = 0.6, y1 = 0.8 }
    TestRunner:assertEqual(show(Frame.move(f, "l", 0.9, 0.5)), "0.600 0.400 0.900 0.800")
    TestRunner:assertEqual(show(Frame.move(f, "tl", 0.7, 0.9)), "0.600 0.800 0.700 0.900")
end)

TestRunner:test("what a finger takes hold of: a corner, a side anywhere on it, the frame's middle, nothing", function()
    -- a page of 1000 by 2000 pixels, a frame of 400 by 800 on it, a finger 40 wide
    local f = { x0 = 0.2, y0 = 0.3, x1 = 0.6, y1 = 0.7 }
    local function at(px, py) return tostring(Frame.grab(f, px / 1000, py / 2000, 1000, 2000, 40)) end
    TestRunner:assertEqual(at(200, 600) .. " " .. at(600, 600) .. " " .. at(200, 1400) .. " " .. at(600, 1400), "tl tr bl br")
    TestRunner:assertEqual(at(170, 570) .. " " .. at(235, 635), "tl tl", "beside a corner, on either side of it")
    TestRunner:assertEqual(at(210, 750) .. " " .. at(630, 1300) .. " " .. at(500, 570) .. " " .. at(260, 1430), "l r t b",
        "a side, wherever on it")
    TestRunner:assertEqual(at(400, 1000) .. " " .. at(245, 700), "in in", "its middle: all of it")
    TestRunner:assertEqual(at(155, 1000) .. " " .. at(400, 555) .. " " .. at(650, 1000) .. " " .. at(400, 1445), "nil nil nil nil",
        "beside it: nothing")
    -- a small frame has a middle too: 60 by 40 pixels, all of it within a finger's reach
    f = { x0 = 0.5, y0 = 0.5, x1 = 0.56, y1 = 0.52 }
    TestRunner:assertEqual(at(530, 1020), "in")
    TestRunner:assertEqual(at(512, 1020) .. " " .. at(550, 1020) .. " " .. at(530, 1005) .. " " .. at(555, 1036), "l r t br")
    TestRunner:assertEqual(at(470, 1020) .. " " .. at(530, 1070), "l b", "from outside the whole reach counts")
    -- nothing between two sides: the nearer one
    f = { x0 = 0.5, y0 = 0.5, x1 = 0.5, y1 = 0.6 }
    TestRunner:assertEqual(at(500, 1100), "l")
end)

TestRunner:test("a frame moved as a whole keeps its size, and the page's edge stops it", function()
    local f = { x0 = 0.2, y0 = 0.4, x1 = 0.6, y1 = 0.8 }
    TestRunner:assertEqual(show(Frame.shift(f, 0.1, -0.2)), "0.300 0.200 0.700 0.600")
    TestRunner:assertEqual(show(Frame.shift(f, 0.9, 0.9)), "0.600 0.600 1.000 1.000")
    TestRunner:assertEqual(show(Frame.shift(f, -0.9, -0.9)), "0.000 0.000 0.400 0.400")
    TestRunner:assertEqual(show(f), "0.200 0.400 0.600 0.800", "the frame handed in stays")
end)

TestRunner:test("a zoomed view shows the page around a place, never past its edge", function()
    -- room for 1000 by 1200, the page drawn 2000 by 3000
    TestRunner:assertEqual(show(Frame.window(0.5, 0.5, 2000, 3000, 1000, 1200)), "0.250 0.300 0.750 0.700")
    TestRunner:assertEqual(show(Frame.window(0.1, 0.95, 2000, 3000, 1000, 1200)), "0.000 0.600 0.500 1.000")
    TestRunner:assertEqual(show(Frame.window(0.5, 0.5, 900, 3000, 1000, 1200)), "0.000 0.300 1.000 0.700", "no wider than the page")
end)

TestRunner:test("the view follows what is worked on once it comes near the edge", function()
    local win = { x0 = 0.2, y0 = 0.2, x1 = 0.6, y1 = 0.6 }
    local small = { x0 = 0.3, y0 = 0.3, x1 = 0.4, y1 = 0.4 }
    TestRunner:assertTrue(Frame.follow(win, small, 0.4, 0.4, 0.05, 0.05) == win, "room on every side: it stays")
    -- a side at the edge: the whole frame, in the middle; the other way stays as it was
    TestRunner:assertEqual(show(Frame.follow(win, { x0 = 0.45, y0 = 0.3, x1 = 0.58, y1 = 0.4 }, 0.58, 0.4, 0.05, 0.05)),
        "0.315 0.200 0.715 0.600")
    TestRunner:assertEqual(show(Frame.follow(win, { x0 = 0.1, y0 = 0.1, x1 = 0.3, y1 = 0.3 }, 0.1, 0.1, 0.05, 0.05)),
        "0.000 0.000 0.400 0.400", "out of sight on two sides, and the page's edge stops it")
    -- a frame larger than the view: the place that was moved
    local large = { x0 = 0.05, y0 = 0.3, x1 = 0.62, y1 = 0.4 }
    TestRunner:assertEqual(show(Frame.follow(win, large, 0.62, 0.35, 0.05, 0.05)), "0.420 0.200 0.820 0.600")
    large.x1 = 0.5
    TestRunner:assertTrue(Frame.follow(win, large, 0.5, 0.35, 0.05, 0.05) == win, "it has room: the other end may be out of sight")
    -- at the page's edge there is nothing more to show
    local corner = { x0 = 0.6, y0 = 0.6, x1 = 1, y1 = 1 }
    TestRunner:assertTrue(Frame.follow(corner, { x0 = 0.8, y0 = 0.8, x1 = 1, y1 = 1 }, 1, 1, 0.05, 0.05) == corner)
end)

TestRunner:test("a frame is never smaller than the smallest, also at the page's edge", function()
    TestRunner:assertEqual(show(Frame.atLeast({ x0 = 0.5, y0 = 0.5, x1 = 0.5, y1 = 0.5 }, 0.1, 0.2)),
        "0.450 0.400 0.550 0.600")
    TestRunner:assertEqual(show(Frame.atLeast({ x0 = 0, y0 = 0.98, x1 = 0.02, y1 = 1 }, 0.1, 0.1)),
        "0.000 0.900 0.100 1.000")
    TestRunner:assertEqual(show(Frame.atLeast({ x0 = 0.1, y0 = 0.1, x1 = 0.9, y1 = 0.9 }, 0.1, 0.1)),
        "0.100 0.100 0.900 0.900", "a large frame is left as it is")
    TestRunner:assertEqual(show(Frame.atLeast({ x0 = 0.3, y0 = 0.3, x1 = 0.4, y1 = 0.4 }, 5, 5)),
        "0.000 0.000 1.000 1.000", "never more than the page")
end)

TestRunner:test("room around a guessed frame stops at the page's edge", function()
    TestRunner:assertEqual(show(Frame.padded({ x0 = 0.005, y0 = 0.5, x1 = 0.5, y1 = 0.6 }, 0.01, 0.02)),
        "0.000 0.480 0.510 0.620")
end)

TestRunner:test("what a frame holds and how much of the page it covers", function()
    local f = { x0 = 0.2, y0 = 0.4, x1 = 0.6, y1 = 0.8 }
    TestRunner:assertTrue(Frame.contains(f, 0.2, 0.8))
    TestRunner:assertFalse(Frame.contains(f, 0.19, 0.5))
    TestRunner:assertFalse(Frame.contains(f, 0.3, 0.81))
    TestRunner:assertTrue(near(Frame.share(f), 0.16))
    TestRunner:assertTrue(near(Frame.share(Frame.whole()), 1))
end)

TestRunner:test("how much of a frame lies in another one", function()
    local a = { x0 = 0.2, y0 = 0.2, x1 = 0.6, y1 = 0.4 }
    TestRunner:assertTrue(near(Frame.overlap(a, Frame.whole()), 1))
    TestRunner:assertTrue(near(Frame.overlap(a, { x0 = 0.4, y0 = 0.1, x1 = 0.9, y1 = 0.3 }), 0.25))
    TestRunner:assertTrue(near(Frame.overlap(a, { x0 = 0.6, y0 = 0.1, x1 = 0.9, y1 = 0.3 }), 0))
    TestRunner:assertTrue(near(Frame.overlap({ x0 = 0.3, y0 = 0.3, x1 = 0.3, y1 = 0.3 }, a), 0), "a point has nothing to share")
end)

TestRunner:test("the crosses of a reader with keys stop at the page's edge and at each other", function()
    local f = Frame.whole()
    f = Frame.step(f, "tl", 0.1, 0.2, 0.05, 0.05)
    TestRunner:assertEqual(show(f), "0.100 0.200 1.000 1.000")
    f = Frame.step(f, "tl", -0.5, 0, 0.05, 0.05)
    TestRunner:assertEqual(show(f), "0.000 0.200 1.000 1.000")
    f = Frame.step(f, "br", -0.3, -0.9, 0.05, 0.05)
    TestRunner:assertEqual(show(f), "0.000 0.200 0.700 0.250", "the lower corner stays under the upper one")
    f = Frame.step(f, "tl", 0.9, 0.9, 0.05, 0.05)
    TestRunner:assertEqual(show(f), "0.650 0.200 0.700 0.250")
end)

TestRunner:test("the rectangle in the file is whole, inside the page and never empty", function()
    local r = Frame.onPage({ x0 = 0.1, y0 = 0.25, x1 = 0.5, y1 = 0.75 }, 419.5, 595.3)
    TestRunner:assertEqual(string.format("%d %d %d %d", r.x, r.y, r.w, r.h), "41 148 169 299")
    r = Frame.onPage(Frame.whole(), 419.5, 595.3)
    TestRunner:assertEqual(string.format("%d %d %d %d", r.x, r.y, r.w, r.h), "0 0 420 596")
    r = Frame.onPage({ x0 = 1, y0 = 1, x1 = 1, y1 = 1 }, 400, 600)
    TestRunner:assertEqual(string.format("%d %d %d %d", r.x, r.y, r.w, r.h), "399 599 1 1")
end)

TestRunner:test("a rectangle of the page and its frame are the same place", function()
    local f = Frame.ofRect({ x = 40, y = 60, w = 100, h = 30 }, 400, 600)
    TestRunner:assertEqual(show(f), "0.100 0.100 0.350 0.150")
    local r = Frame.onPage(f, 400, 600)
    TestRunner:assertEqual(string.format("%d %d %d %d", r.x, r.y, r.w, r.h), "40 60 100 30")
end)

return TestRunner:summary()
