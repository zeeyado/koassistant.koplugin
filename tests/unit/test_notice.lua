--[[
A notice of ours is made by koassistant/ui/notice.lua alone (B1164): KOReader's own has
one line and cuts off what does not fit on it, ours takes a second line then. Here: no
other file makes one of KOReader's; and what the file does with the notice KOReader hands
it, on a stand-in of the same shape. How it looks and stands among others, on KOReader's
own widgets: tests/scenarios/s94_notices.lua.

Run: lua tests/unit/test_notice.lua  (or lua tests/run_tests.lua --unit)
]]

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
local plugin_dir = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Notices")
print(string.rep("=", 50))

TestRunner:test("no other file makes a notice of KOReader's", function()
    local pipe = assert(io.popen('cd "' .. plugin_dir .. '" && ls main.lua && find koassistant -name "*.lua" | LC_ALL=C sort'))
    local read, found = 0, {}
    for file in pipe:lines() do
        read = read + 1
        local f = assert(io.open(plugin_dir .. "/" .. file, "rb"))
        local src = f:read("*a")
        f:close()
        if file ~= "koassistant/ui/notice.lua" and src:find("ui/widget/notification", 1, true) then found[#found + 1] = file end
    end
    pipe:close()
    TestRunner:assertTrue(read > 150, "files read: " .. read)
    TestRunner:assertEqual(table.concat(found, ", "), "", "take koassistant.ui.notice there")
end)

-- ── What the file does with KOReader's notice ───────────────────────────────

local KEYS = { "ui/widget/notification", "ui/widget/textboxwidget", "ui/uimanager" }
local kept = {}
for _idx, key in ipairs(KEYS) do kept[key] = package.loaded[key] end

-- KOReader's widget as far as the file reads it: a line that holds 20 letters, the list
-- of the notices on the screen, 10 pixels to a line
local places, boxes
local function world()
    places, boxes = {}, {}
    local now = 100
    package.loaded["ui/uimanager"] = { getTime = function() now = now + 1 return now end }
    package.loaded["ui/widget/textboxwidget"] = { new = function(_class, o)
        local lines = math.ceil(#o.text / 20)
        function o.getLineHeight() return 10 end
        function o.getSize() return { h = o.height or lines * 10 } end
        function o.free() o.freed = true end
        boxes[#boxes + 1] = o
        return o
    end }
    package.loaded["ui/widget/notification"] = { new = function(_class, o)
        local n = setmetatable(o, { __index = { timeout = 2, face = "face", _shown_list = places,
            onCloseWidget = function(self) places[self.idx] = false; self.closed = true end } })
        places[#places + 1] = now
        n.idx = #places
        n.line = { max_width = 200, isTruncated = function() return #n.text > 20 end, free = function() n.line.freed = true end }
        n.frame = { { n.line }, bordersize = 3 }
        n[1] = { {}, n.frame, resetLayout = function(self) self.laid_out_again = true end }
        return n
    end }
    return require("koassistant.ui.notice")
end

TestRunner:test("a text that fits is left as KOReader makes it", function()
    local n = world():new{ text = "Saved", timeout = 1 }
    TestRunner:assertEqual(n.frame[1][1], n.line)
    TestRunner:assertEqual(#boxes, 0)
    TestRunner:assertEqual(#places, 1)
    TestRunner:assertEqual(n.timeout, 1)
end)

TestRunner:test("a longer one gets two lines, two places and more time; closed, both places are free", function()
    local Notice = world()
    local n = Notice:new{ text = "The settings of this book were kept", timeout = 3 }
    TestRunner:assertEqual(n.frame[1], boxes[1])
    TestRunner:assertEqual(boxes[1].width, 194, "as wide as KOReader's line may be, less the frame's border")
    TestRunner:assertTrue(boxes[1].height == nil, "no higher than its text")
    TestRunner:assertTrue(n.line.freed and n[1].laid_out_again)
    TestRunner:assertEqual(n.timeout, 4)
    TestRunner:assertEqual(#places, 2)
    local under = Notice:new{ text = "Saved" }
    TestRunner:assertEqual(under.idx, 3, "the next one comes under both lines")
    n:onCloseWidget()
    TestRunner:assertTrue(n.closed and places[1] == false and places[2] == false and places[3] ~= false)
end)

TestRunner:test("its second place, given to another notice meanwhile, stays that one's", function()
    local n = world():new{ text = "The settings of this book were kept" }
    places[2] = 5000
    n:onCloseWidget()
    TestRunner:assertEqual(places[2], 5000)
end)

TestRunner:test("one longer than two lines is cut there; told to stay, it stays that long", function()
    local Notice = world()
    local n = Notice:new{ text = ("long "):rep(20), timeout = 9 }
    TestRunner:assertEqual(#boxes, 2)
    TestRunner:assertTrue(boxes[1].freed == true and n.frame[1] == boxes[2])
    TestRunner:assertEqual(boxes[2].height, 20)
    TestRunner:assertEqual(boxes[2].height_overflow_show_ellipsis, true)
    TestRunner:assertEqual(n.timeout, 9)
    n = Notice:new{ text = ("long "):rep(20), timeout = false }
    TestRunner:assertEqual(n.timeout, false, "one that stays until it is closed")
end)

TestRunner:test("a KOReader that builds its notice another way keeps its own", function()
    local Notice = world()
    package.loaded["ui/widget/notification"] = { new = function(_class, o) return o end }
    local o = { text = "The settings of this book were kept" }
    TestRunner:assertEqual(Notice:new(o), o)
    package.loaded["ui/widget/notification"] = { new = function(_class, w)
        w.frame = { { { isTruncated = function() return true end } } }
        return w
    end }
    TestRunner:assertEqual(Notice:new(o), o)
    TestRunner:assertEqual(#boxes, 0)
end)

for _idx, key in ipairs(KEYS) do package.loaded[key] = kept[key] end

local success = TestRunner:summary()
return success
