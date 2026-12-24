-- What follows page turns, in KOReader's continuous view (B1002). While a
-- reflowable book scrolls, KOReader says where the reader is with PosUpdate,
-- at every step of the scroll, and never sends PageUpdate: a plugin that
-- listens to PageUpdate alone stands still there. No X-Ray checkpoint was
-- installed as the reader passed it, nothing was built automatically, no quiz
-- was offered at a chapter's end, an imported story guide stayed where it was.
--
-- Here: main.lua's two handlers, cut from the source and run on stand-ins for
-- the five that follow page turns; the windows that come by themselves, which
-- wait for a finger that drags the text; and the mark on a passage, which
-- stays while the passage may still be in sight. The whole way in KOReader's
-- own frontend: tests/scenarios/s26_continuous_view.lua.
--
-- Run: lua tests/unit/test_continuous_view.lua  (or lua tests/run_tests.lua --unit)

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
    return plugin_dir
end
local PLUGIN_DIR = setupPaths()
require("mock_koreader")

local TestRunner = require("test_runner"):new()
local had_mark_module = package.loaded["koassistant.ui.selection_mark"] ~= nil

local h = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
local main = h:read("*a")
h:close()

-- The plugin with its page handlers out of main.lua and a note of who was told what
local function plugin()
    local told = {}
    -- the page is the first number each of them is handed (the plugin itself, or nothing, before it)
    local function tell(who)
        return function(...)
            for i = 1, select("#", ...) do
                local v = (select(i, ...))
                if type(v) == "number" then told[#told + 1] = who .. " " .. v return end
            end
            told[#told + 1] = who .. " no page"
        end
    end
    local modules = {
        ["koassistant.xray.story_guide_import"] = { onPage = tell("guide") },
        ["koassistant.ui.selection_mark"] = { onPage = tell("mark") },
        ["koassistant.xray.xray_marks"] = { onPageTurn = tell("underlines") },
    }
    local AskGPT = { _quizOnPageUpdate = tell("quiz"), _xrayAutoOnPageUpdate = tell("checkpoints") }
    local screen = { currently_scrolling = false, waiting = {} }
    function screen:scheduleIn(seconds, fn) self.waiting[#self.waiting + 1] = { seconds = seconds, fn = fn } end
    local env = setmetatable({
        AskGPT = AskGPT, UIManager = screen,
        require = function(name) return modules[name] or require(name) end,
    }, { __index = _G })
    for _idx, name in ipairs({ "onPageUpdate", "onPosUpdate", "_afterScroll" }) do
        local src = main:match("\n(function AskGPT:" .. name .. "%(.-\nend)\n")
        if src then assert(load(src, "=main.lua " .. name, "t", env))() end
    end
    return AskGPT, function()
        local out = table.concat(told, ", ")
        told = {}
        return out
    end, screen
end

local function all(page)
    local out = {}
    for _idx, who in ipairs({ "quiz", "checkpoints", "guide", "mark", "underlines" }) do
        out[#out + 1] = who .. " " .. page
    end
    return table.concat(out, ", ")
end

TestRunner:test("page view: each page turn reaches the five that follow it", function()
    local p, told = plugin()
    TestRunner:assertEqual(p:onPageUpdate(12), nil, "the event goes on to the next listener")
    TestRunner:assertEqual(told(), all(12))
    p:onPageUpdate(12)
    TestRunner:assertEqual(told(), all(12), "KOReader's page events pass as they come, a repeated one too")
end)

TestRunner:test("the continuous view: a new page number reaches them, the steps within a page do not", function()
    local p, told = plugin()
    TestRunner:assertTrue(type(p.onPosUpdate) == "function", "the plugin listens to the continuous view's event")
    TestRunner:assertEqual(p:onPosUpdate(9000, 12), nil, "the event goes on to the next listener")
    TestRunner:assertEqual(told(), all(12), "the first place after the book opened")
    p:onPosUpdate(9100, 12)
    p:onPosUpdate(9200, 12)
    TestRunner:assertEqual(told(), "", "a scroll within the page tells nobody")
    p:onPosUpdate(9800, 13)
    TestRunner:assertEqual(told(), all(13))
    p:onPosUpdate(9100, 12)
    TestRunner:assertEqual(told(), all(12), "going back is a page turn too")
    p:onPosUpdate(9150, nil)
    TestRunner:assertEqual(told(), "", "no page number, nothing to follow")
end)

TestRunner:test("a change of view on the same page is no page turn", function()
    local p, told = plugin()
    p:onPageUpdate(40)
    told()
    p:onPosUpdate(30000, 40)
    TestRunner:assertEqual(told(), "", "the view alone changed")
    p:onPosUpdate(31000, 41)
    TestRunner:assertEqual(told(), all(41))
end)

TestRunner:test("a window that comes by itself waits for the finger that drags the text", function()
    local p, _told, screen = plugin()
    local shown = 0
    local function window() shown = shown + 1 end
    p:_afterScroll(window)
    TestRunner:assertEqual(shown, 1, "no scroll: at once")
    screen.currently_scrolling = true
    p:_afterScroll(window)
    TestRunner:assertEqual(shown, 1, "a scroll goes on: it waits")
    table.remove(screen.waiting).fn()
    TestRunner:assertEqual(shown, 1, "and asks again")
    screen.currently_scrolling = false
    table.remove(screen.waiting).fn()
    TestRunner:assertEqual(shown, 2, "the finger is up: shown")
    TestRunner:assertEqual(#screen.waiting, 0)
    -- a scroll that another window cut off never ends
    screen.currently_scrolling = true
    p:_afterScroll(window)
    local waited = 0
    while #screen.waiting > 0 and waited < 100 do
        local task = table.remove(screen.waiting)
        waited = waited + task.seconds
        task.fn()
    end
    TestRunner:assertEqual(shown, 3, "shown all the same")
    TestRunner:assertEqual(waited, 30, "after half a minute")
end)

TestRunner:test("what comes by itself as the reader reads on asks for that wait", function()
    for name, call in pairs({
        _offerChapterQuiz = "UIManager:scheduleIn(0.3, function() self_ref:_afterScroll(offer) end)",
        _scheduleDedupAsk = "self_ref:_afterScroll(function() self_ref:maybeOfferDedupAsk(",
    }) do
        local body = main:match("\nfunction AskGPT:" .. name .. "%(.-\nend\n")
        TestRunner:assertTrue(body ~= nil and body:find(call, 1, true) ~= nil, name)
    end
end)

TestRunner:test("a marked passage in the continuous view keeps its mark while it may be in sight", function()
    local UIManager = require("ui/uimanager")
    local saved_dirty = UIManager.setDirty
    UIManager.setDirty = function() end
    local SelectionMark = require("koassistant.ui.selection_mark")
    local function reader(view_mode)
        return {
            document = { file = "/b/book.epub", getTextFromXPointers = function() end, clearSelection = function() end },
            view = { highlight = { temp = {} }, view_mode = view_mode },
            highlight = {},
            getCurrentPage = function() return 12 end,
        }
    end
    local passage = { pos0 = "/body/p[3]/text().0", pos1 = "/body/p[3]/text().42" }
    SelectionMark.show(reader("scroll"), passage)
    SelectionMark.onPage(13)
    local one_on = SelectionMark.shown()
    SelectionMark.onPage(11)
    local one_back = SelectionMark.shown()
    SelectionMark.onPage(14)
    local two_on = SelectionMark.shown()
    SelectionMark.show(reader("page"), passage)
    SelectionMark.onPage(13)
    local turned = SelectionMark.shown()
    SelectionMark.clear()
    UIManager.setDirty = saved_dirty
    TestRunner:assertEqual(one_on, true, "the number is that of the text at the screen's top: one page on, the passage may still show")
    TestRunner:assertEqual(one_back, true)
    TestRunner:assertEqual(two_on, false, "two pages on it is out of sight")
    TestRunner:assertEqual(turned, false, "in page view a turned page takes it, as before")
end)

if not had_mark_module then package.loaded["koassistant.ui.selection_mark"] = nil end
return TestRunner:summary()
