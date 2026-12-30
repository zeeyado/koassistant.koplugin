-- The one window of the Setup Wizard (koassistant/ui/question_window.lua): what
-- it hands KOReader's dialog, that one tap is one answer and the window is gone
-- before it runs, marks that a tap moves over a foot that leaves the window
-- (B1196), the same words on a KOReader whose dialog takes no widget, and the plain
-- page behind a chain of questions. How it looks, and a list too long for the
-- screen: the headless scenario s61_setup_wizard.
--
-- Run: lua tests/unit/test_question_window.lua  (or lua tests/run_tests.lua --unit)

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
local Recorder = require("ui_recorder")
local QuestionWindow = require("koassistant.ui.question_window")

print("Running: test_question_window")
print("")

-- KOReader's drawing pieces, each a table that knows what it is
local PIECES = {
    "ui/widget/textboxwidget", "ui/widget/textwidget", "ui/widget/linewidget", "ui/widget/verticalgroup",
    "ui/widget/verticalspan", "ui/widget/horizontalgroup", "ui/widget/horizontalspan", "ui/geometry",
    "ui/widget/container/inputcontainer", "ui/widget/container/framecontainer",
    "ui/widget/container/centercontainer", "ui/gesturerange",
}

--- Run fn(ui) with those pieces, the recorder, and a KOReader dialog that tells
--- how wide a part under its heading may be (dialog_h = how tall it then is);
--- with dialog_h nil it tells nothing, as before 2025.08.
local function with(dialog_h, fn)
    local saved, Font, device_before = {}, require("ui/font"), package.loaded["device"]
    -- (a device of its own: the one a test before this left may lack a function)
    package.loaded["device"] = {
        screen = { getWidth = function() return 800 end, getHeight = function() return 600 end,
            scaleBySize = function(_s, n) return n end },
        isTouchDevice = function() return true end, hasKeys = function() return true end,
        input = { group = { Back = "the Back keys" } },
    }
    for _i, name in ipairs(PIECES) do
        saved[name] = package.loaded[name] or false
        local kind = name:match("[^/]+$")
        package.loaded[name] = { new = function(_cls, o)
            o = o or {}
            o._kind = kind
            o.ges_events, o.key_events = {}, {}
            o.getSize = function(w) return { w = 10 * #tostring(w.text or ""), h = 20 } end
            o.free = function() end
            return o
        end }
    end
    local getFace = Font.getFace
    Font.getFace = function(_f, name, size) return { name = name, size = size } end
    local ui = Recorder.install()
    local ButtonDialog = require("ui/widget/buttondialog")
    local UIManager = require("ui/uimanager")
    local put_back = {}
    for _i, name in ipairs({ "setDirty", "nextTick", "getTopmostVisibleWidget" }) do put_back[name] = rawget(UIManager, name) or false end
    local dirty = {}
    UIManager.setDirty = function(_um, widget, how) dirty[#dirty + 1] = { widget, (how()) } end
    -- (what is asked for the next tick runs at ui.tick(), and what that asks for at the one after)
    local waiting = {}
    UIManager.nextTick = function(_um, later) waiting[#waiting + 1] = later end
    ui.tick = function()
        local now = waiting
        waiting = {}
        for _i, later in ipairs(now) do later() end
    end
    UIManager.getTopmostVisibleWidget = function() return ui:top() end
    if dialog_h then
        ButtonDialog.getAddedWidgetAvailableWidth = function() return 500 end
        ButtonDialog.movable = { { getSize = function() return { h = dialog_h } end },
            setMovedOffset = function(self, offset) self.offset = offset end }
    end
    local ok, err = pcall(fn, ui, ButtonDialog.movable, dirty)
    ButtonDialog.getAddedWidgetAvailableWidth, ButtonDialog.movable = nil, nil
    for name, fn_before in pairs(put_back) do UIManager[name] = fn_before or nil end
    ui:restore()
    Font.getFace, package.loaded["device"] = getFace, device_before
    for name, mod in pairs(saved) do package.loaded[name] = mod or nil end
    if not ok then error(err, 0) end
end

-- the texts drawn between the heading and the buttons, top to bottom, with their face's size
local function drawn(part)
    local out = {}
    local function walk(w)
        if w._kind == "textboxwidget" or w._kind == "textwidget" then
            out[#out + 1] = w.text .. (w.face and w.face.size and " (" .. w.face.size .. ")" or "")
        end
        for _i, child in ipairs(w) do walk(child) end
    end
    walk(part)
    return table.concat(out, " | ")
end

local SPEC = {
    title = "A question",
    sample = { text = "A B C" },
    text = { "First.", "Second." },
    facts = { { "One", "1" }, { "Two", "2\n3" } },
    after = "Last.",
    note = "In grey.",
}

TestRunner:test("the words under a heading, as one text", function()
    TestRunner:assertEqual(QuestionWindow.words(SPEC), "A B C\nFirst.\nSecond.\n• One: 1\n• Two: 2, 3\nLast.\nIn grey.")
    TestRunner:assertEqual(QuestionWindow.words({ text = "One line." }), "One line.")
    TestRunner:assertEqual(QuestionWindow.words({}), "")
    -- (a font of its own: in the text's font these would be empty boxes)
    TestRunner:assertEqual(QuestionWindow.words({ sample = { text = "A B C", face = {} }, text = "T." }), "T.")
end)

TestRunner:test("answers two to a row, under the rows there are", function()
    local rows = QuestionWindow.addPairs({ { "first" } }, { "a", "b", "c" })
    TestRunner:assertEqual(#rows, 3)
    TestRunner:assertEqual(rows[2][1] .. rows[2][2], "ab")
    TestRunner:assertEqual(rows[3][1], "c")
    TestRunner:assertEqual(rows[3][2], nil, "the last one alone")
    TestRunner:assertEqual(#QuestionWindow.addPairs({}, {}), 0)
end)

TestRunner:test("a bold heading, and under it the text, the lines and the grey note as one part", function()
    with(300, function(ui)
        local dialog = QuestionWindow.show(SPEC)
        TestRunner:assertTrue(ui:top() == dialog)
        TestRunner:assertEqual(dialog.title, "A question", "the heading alone")
        TestRunner:assertEqual(dialog.use_info_style, false, "KOReader's bold one")
        TestRunner:assertEqual(dialog.text, QuestionWindow.words(SPEC), "the words, for whoever looks for them")
        TestRunner:assertEqual(#dialog._added, 1)
        TestRunner:assertEqual(drawn(dialog._added[1]),
            "A B C (26) | First. (20) | Second. (20) | One (18) | 1 (18) | Two (18) | 2\n3 (18) | Last. (20) | In grey. (16)")
        TestRunner:assertEqual(dialog._added[1].not_focusable, true, "the arrow keys go to the buttons")
    end)
    -- nothing to say under the heading: no part at all
    with(300, function() TestRunner:assertEqual(QuestionWindow.show({ title = "T" })._added, nil) end)
    -- a value begins with a capital in its column, a name as it is written; in a running line neither changes
    local facts = { { "Icons", "off" }, { "AI provider", "xAI (Grok)", as_is = true }, { "Language", "\u{440}\u{443}" } }
    with(300, function()
        TestRunner:assertEqual(drawn(QuestionWindow.show({ title = "T", facts = facts })._added[1]),
            "Icons (18) | Off (18) | AI provider (18) | xAI (Grok) (18) | Language (18) | \u{440}\u{443} (18)")
    end)
    TestRunner:assertEqual(QuestionWindow.words({ facts = facts }), "• Icons: off\n• AI provider: xAI (Grok)\n• Language: \u{440}\u{443}")
end)

TestRunner:test("a question that comes by itself stays above what opens after it", function()
    with(300, function()
        TestRunner:assertEqual(QuestionWindow.show({ title = "T", modal = true }).modal, true, "KOReader's own word for it")
        TestRunner:assertEqual(QuestionWindow.show({ title = "T" }).modal, nil, "the others may be covered: a key's box opens from them")
    end)
end)

TestRunner:test("a chain's windows keep one top edge and show how far along the reader is", function()
    local function chain(h, step)
        local offset, bars
        with(h, function(_ui, movable)
            local dialog = QuestionWindow.show({ title = "T", text = "t", step = step })
            offset = movable.offset and movable.offset.y
            local group = dialog._added[1][1]
            if group._kind == "horizontalgroup" then
                bars = 0
                for _i, w in ipairs(group) do if w._kind == "linewidget" then bars = bars + 1 end end
            end
        end)
        return offset, bars
    end
    -- the screen is 600 high: the middle would put them at 150 and at 50, both begin at 72
    local offset, bars = chain(300, { at = 2, of = 6 })
    TestRunner:assertEqual(offset, 72 - 150)
    TestRunner:assertEqual(bars, 6, "one short bar for each question")
    TestRunner:assertEqual((chain(500, { at = 1, of = 6 })), 72 - 50)
    -- one that is nearly as tall as the screen stays on it, and one that fills it stays where it is
    TestRunner:assertEqual((chain(580, { at = 1, of = 6 })), 20 - 10)
    TestRunner:assertEqual((chain(600, { at = 1, of = 6 })), 0)
    -- a window of its own stands in the middle, with no bars; a chain with nothing to ask has none either
    offset, bars = chain(300, nil)
    TestRunner:assertEqual(offset, nil)
    TestRunner:assertEqual(bars, nil)
    TestRunner:assertEqual(select(2, chain(300, { at = 0, of = 0 })), nil)
end)

TestRunner:test("a KOReader whose dialog tells no width gets the same words under the heading", function()
    with(nil, function(ui)
        local dialog = QuestionWindow.show({ title = "A question", text = { "First.", "Second." }, step = { at = 1, of = 6 },
            facts = { { "One", "1" } }, rows = { { { text = "Go", run = function() end } } } })
        TestRunner:assertEqual(dialog.title, "A question\nFirst.\nSecond.\n• One: 1")
        TestRunner:assertEqual(dialog.use_info_style, true, "its plain style: a page of bold text reads badly")
        TestRunner:assertEqual(dialog._added, nil)
        TestRunner:assertEqual(table.concat(ui:texts(), "|"), "Go")
    end)
end)

TestRunner:test("one tap is one answer, and the window is gone before it runs", function()
    with(300, function(ui)
        local log = {}
        local function says(what)
            return function() log[#log + 1] = what .. " over " .. #ui.stack end
        end
        local function show()
            return QuestionWindow.show({ title = "T", rows = {
                { { text = "Picked", on = true, run = says("picked") }, { text = "Other", on = false, run = says("other"), id = "other" } },
                { { text = "Look", stays = true, run = says("look"), align = "left", hold = says("held") } },
                { { text = "Skip", quiet = true, run = says("skip") } },
                { { text = "Close", quiet = true } },
            }, outside = says("outside") })
        end
        local dialog = show()
        TestRunner:assertEqual(table.concat(ui:texts(), "|"), "● Picked|○ Other|Look|Skip|Close", "what is set now is marked")
        TestRunner:assertEqual(dialog.buttons[1][2].id, "other")
        TestRunner:assertEqual(dialog.buttons[2][1].align, "left")
        TestRunner:assertEqual(dialog.buttons[3][1].font_bold, false, "the way past a question is not bold")
        TestRunner:assertEqual(dialog.buttons[1][1].font_bold, nil)
        TestRunner:assertTrue(dialog.buttons[2][1].hold_callback ~= nil and dialog.buttons[1][1].hold_callback == nil, "a long press where one is given")
        -- a button that keeps the window, twice; then an answer, and whatever comes after it is no second one
        ui:tap("Look")
        ui:tap("Look")
        TestRunner:assertEqual(table.concat(log, ", "), "look over 1, look over 1")
        ui:tap("○ Other")
        TestRunner:assertEqual(#ui.stack, 0)
        ui:tap("● Picked", dialog)
        dialog.tap_close_callback()
        TestRunner:assertEqual(table.concat(log, ", ", 3), "other over 0", "a second tap on a window that is going does nothing")
        -- beside it, or Back
        log = {}
        show()
        ui:tapOutside()
        TestRunner:assertEqual(table.concat(log, ", "), "outside over 1", "KOReader closes that window itself, after this")
        TestRunner:assertEqual(#ui.stack, 0)
        -- one that stays is handed its window
        local given
        dialog = QuestionWindow.show({ title = "T", rows = { { { text = "Look", stays = true, run = function(window) given = window end } } } })
        ui:tap("Look")
        TestRunner:assertTrue(given == dialog)
        ui.stack = {}
        -- a button that only closes
        log = {}
        show()
        ui:tap("Close")
        TestRunner:assertEqual(#ui.stack + #log, 0)
        -- nothing given for a tap beside: it closes, and that is all
        QuestionWindow.show({ title = "T" })
        ui:tapOutside()
        TestRunner:assertEqual(#ui.stack, 0)
    end)
end)

-- A question of the setup: marks that a tap moves, and a foot
local function marks(log)
    local draft = { one = "a", many = { x = true } }
    local function one(value)
        return { text = "Answer " .. value, stays = true, on = function() return draft.one == value end,
            run = function() draft.one = value end }
    end
    local function many(value)
        return { text = "Box " .. value, box = true, stays = true, on = function() return draft.many[value] == true end,
            run = function() draft.many[value] = not draft.many[value] or nil end }
    end
    return { title = "T", rows = { { one("a"), one("b") }, { many("x"), many("y") },
            { { text = function() return draft.one == "b" and "Door: b" or "Door…" end, on = function() end, run = log("door") } } },
        foot = {
            { { text = "Nothing", quiet = true, run = log("nothing") },
                { text = "Next", enabled = function() return next(draft.many) ~= nil end, run = log("next") } },
        },
        back = log("back"), outside = log("outside") }
end

TestRunner:test("over a foot a tap only marks, and what a mark changes is drawn again", function()
    with(300, function(ui, _movable, dirty)
        local said = {}
        local function log(what) return function() said[#said + 1] = what .. " over " .. #ui.stack end end
        local dialog = QuestionWindow.show(marks(log))
        TestRunner:assertEqual(table.concat(ui:texts(), "|"), "● Answer a|○ Answer b|☑ Box x|☐ Box y|Door…|Nothing|Next")
        TestRunner:assertEqual(#dialog.buttons, 5, "three rows, KOReader's double line, the foot")
        TestRunner:assertEqual(#dialog.buttons[4], 0)
        for _i, at in ipairs({ { 1, 1 }, { 3, 1 }, { 5, 1 } }) do
            TestRunner:assertEqual(dialog.buttons[at[1]][at[2]].font_bold, false, "as light as a panel's tiles")
        end
        TestRunner:assertEqual(dialog.buttons[5][2].font_bold, nil, "Next alone stands out")
        ui:tap("○ Answer b")
        ui:tap("☐ Box y")
        ui:tap("☑ Box x")
        TestRunner:assertEqual(table.concat(ui:texts(), "|"), "○ Answer a|● Answer b|☐ Box x|☑ Box y|Door: b|Nothing|Next",
            "the marks, and a button that names what is marked")
        TestRunner:assertEqual(#said, 0, "nothing else has run")
        TestRunner:assertTrue(ui:top() == dialog, "one window all along")
        -- nothing ticked: Next waits, and is drawn grey and black again
        local before = #dirty
        ui:tap("☑ Box y")
        TestRunner:assertEqual(#dirty, before + 1)
        TestRunner:assertTrue(dirty[#dirty][1] == dialog and dirty[#dirty][2] == "ui")
        TestRunner:assertFalse(pcall(ui.tap, ui, "Next"), "greyed out")
        ui:tap("☐ Box x")
        TestRunner:assertEqual(#dirty, before + 2)
        ui:tap("○ Answer a")
        TestRunner:assertEqual(#dirty, before + 2, "a tap that leaves it as it is draws nothing of it")
        ui:tap("Next")
        TestRunner:assertEqual(table.concat(said, ", "), "next over 0", "the window is gone before it runs")
        -- a tap that opens the next window: nothing is drawn in the one that is gone
        QuestionWindow.show({ title = "T", foot = { { { text = "OK" } } }, rows = { { { text = "Go", stays = true, on = function() return false end,
            run = function(window) require("ui/uimanager"):close(window) end } } } })
        ui:tap("○ Go")
        TestRunner:assertEqual(#ui.stack, 0)
    end)
end)

TestRunner:test("a window with a foot is left by its buttons alone; the device's Back key does what its Back does", function()
    with(300, function(ui)
        local said = {}
        local function log(what) return function() said[#said + 1] = what .. " over " .. #ui.stack end end
        local dialog = QuestionWindow.show(marks(log))
        TestRunner:assertEqual(ui:tapOutside(), true, "the tap is taken")
        TestRunner:assertTrue(ui:top() == dialog and #said == 0, "and nothing happens")
        TestRunner:assertEqual(ui:back(), true)
        TestRunner:assertEqual(table.concat(said, ", "), "back over 0")
        ui:tap("Next", dialog)
        TestRunner:assertEqual(#said, 1, "one way out is one way out")
        -- the first question of a chain has no Back: neither has the key
        dialog = QuestionWindow.show({ title = "T", foot = { { { text = "Start", run = log("start") } } } })
        TestRunner:assertEqual(#dialog.buttons, 1, "no line over a foot that stands alone")
        TestRunner:assertEqual(ui:back(), true, "the key goes no further")
        ui:tapOutside()
        TestRunner:assertTrue(ui:top() == dialog)
        ui:tap("Start")
        TestRunner:assertEqual(said[2], "start over 0")
    end)
end)

TestRunner:test("the screen gets another shape: the same question again, laid out for it", function()
    with(300, function(ui, movable)
        local UIManager, Screen = require("ui/uimanager"), require("device").screen
        local answers = 0
        local page = QuestionWindow.page("The setup")
        UIManager:show(page)
        local dialog = QuestionWindow.show({ title = "T", text = "t", step = { at = 1, of = 6 }, page = page,
            rows = { { { text = "Go", run = function() answers = answers + 1 end } } } })
        local high = Screen.getHeight
        Screen.getHeight = function() return 1000 end
        TestRunner:assertEqual(dialog.onScreenResize(), nil, "every other window is told too")
        dialog.onScreenResize() -- (told twice)
        TestRunner:assertTrue(ui:top() == dialog, "nothing is shown from inside the event")
        ui.tick()
        -- a window from further down has been rebuilt, and is on top now
        local box = { text = "the input box" }
        UIManager:show(box)
        ui.tick()
        Screen.getHeight = high
        TestRunner:assertEqual(#ui.stack, 3)
        local again = ui:top()
        TestRunner:assertTrue(ui.stack[1] == box and ui.stack[2] == page and again ~= dialog,
            "the page and the question are back over it, one of each")
        TestRunner:assertEqual(again.title .. again.text, "Tt")
        TestRunner:assertEqual(movable.offset.y, 120 - 350, "at the new height")
        ui:tap("Go")
        TestRunner:assertEqual(answers, 1)
        -- a question with a window of its own over it stays under it
        dialog = QuestionWindow.show({ title = "T" })
        local result = { text = "it works" }
        UIManager:show(result)
        dialog.onScreenResize()
        ui.tick()
        ui.tick()
        TestRunner:assertTrue(ui:top() == result and ui.stack[#ui.stack - 1] == dialog)
    end)
end)

TestRunner:test("the page behind a chain: it covers the screen, follows a turn, and closes at a tap that reaches it or at Back", function()
    with(300, function(ui, _movable, dirty)
        local UIManager, Screen = require("ui/uimanager"), require("device").screen
        for _i, way in ipairs({ "onTap", "onClose" }) do
            local page = QuestionWindow.page("The setup")
            TestRunner:assertEqual(page.covers_fullscreen, true, "nothing under it is drawn")
            TestRunner:assertEqual(page.dimen.w .. "x" .. page.dimen.h, "800x600")
            TestRunner:assertEqual(drawn(page), "The setup (18)")
            TestRunner:assertTrue(page.ges_events.Tap ~= nil and page.key_events.Close ~= nil)
            UIManager:show(page)
            page.onShow()
            TestRunner:assertEqual(page[way](), true, way .. ": taken")
            TestRunner:assertEqual(#ui.stack, 0, way)
            page.onCloseWidget()
            TestRunner:assertEqual(dirty[#dirty][1], nil, "what was under it is drawn again")
        end
        -- the screen turned
        local page = QuestionWindow.page("The setup")
        local w, h = Screen.getWidth, Screen.getHeight
        Screen.getWidth, Screen.getHeight = h, w
        page.onScreenResize()
        Screen.getWidth, Screen.getHeight = w, h
        TestRunner:assertEqual(page.dimen.w .. "x" .. page.dimen.h, "600x800")
        TestRunner:assertEqual(page[1].width .. "x" .. page[1].height, "600x800")
        TestRunner:assertTrue(dirty[#dirty][1] == page)
        TestRunner:assertEqual(page.onScreenResize(), nil, "every other window is told too")
    end)
end)

return TestRunner:summary()
