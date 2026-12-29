-- Background tasks (B930, issue #131): a run the reader is waiting for can be
-- sent to the background from its waiting window, and the reader is told when
-- the result is ready. One module holds the list of such runs, the button the
-- waiting windows show, the function that tells the reader (a question, or a
-- notice, by one setting for each kind of result) and what a sleep does to a
-- run on its way. This file drives that module on stand-ins shaped like
-- KOReader's widgets; the picture run on top of it is in test_image_gen.lua,
-- the real windows in the local real-app run.
--
-- Run: lua tests/unit/test_background_tasks.lua  (or lua tests/run_tests.lua --unit)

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
local function suite(name) print(string.format("\n  [%s]", name)) end

local SAVED_KEYS = {
    "ui/uimanager", "ui/widget/notification", "ui/widget/infomessage", "ui/widget/confirmbox",
    "ui/widget/buttondialog", "ui/network/manager", "device", "util",
}
local saved = {}
for _idx, k in ipairs(SAVED_KEYS) do saved[k] = package.loaded[k] end

-- A UIManager that records what is shown and closed, with a scheduler that is
-- a queue (scheduleIn returns nothing, unschedule takes the function)
local shown, closed, queue, ticks = {}, {}, {}, {}
package.loaded["ui/uimanager"] = {
    show = function(_self, w) shown[#shown + 1] = w end,
    close = function(_self, w) closed[#closed + 1] = w end,
    scheduleIn = function(_self, sec, fn) queue[#queue + 1] = { sec = sec, fn = fn } end,
    -- (the next turn of the app's loop: kept apart, so a test runs it when
    -- the caller's own work is over)
    nextTick = function(_self, fn) ticks[#ticks + 1] = fn end,
    unschedule = function(_self, fn)
        for i = #queue, 1, -1 do if queue[i].fn == fn then table.remove(queue, i) end end
    end,
}
local function class(kind)
    return { new = function(_self, o)
        o = o or {}
        o.kind = kind
        return o
    end }
end
package.loaded["ui/widget/notification"] = class("toast")
package.loaded["ui/widget/infomessage"] = class("message")
package.loaded["ui/widget/confirmbox"] = class("confirm")
package.loaded["ui/widget/buttondialog"] = class("dialog")
local wifi = { manager = true, on = true, asked = 0 }
package.loaded["device"] = {
    screen = { getWidth = function() return 1000 end, getHeight = function() return 1400 end },
    hasWifiManager = function() return wifi.manager end,
}
package.loaded["ui/network/manager"] = {
    isWifiOn = function() return wifi.on end,
    isConnected = function() return wifi.on and not wifi.no_network end,
    runWhenConnected = function(_self, fn)
        wifi.asked = wifi.asked + 1
        fn()
    end,
}

-- What KOReader says can still be used of the memory (nil: it cannot tell)
local memory = { asked = 0 }
package.loaded["util"] = setmetatable({
    calcFreeMem = function()
        memory.asked = memory.asked + 1
        return memory.free
    end,
}, { __index = package.loaded["util"] })

package.loaded["koassistant.ui.background_tasks"] = nil
local BackgroundTasks = require("koassistant.ui.background_tasks")

-- The plugin the module finds: its settings hold the kind's row, its popup
-- shows the row's list
local features, popups
local plugin = {
    settings = {
        readSetting = function(_self, key) return key == "features" and features or nil end,
        saveSetting = function(_self, key, value) if key == "features" then features = value end end,
        flush = function() end,
    },
    updateConfigFromSettings = function() end,
    showQuickSettingsPopup = function(_self, title, items, close_on_select, on_close, anchor)
        popups[#popups + 1] = { title = title, items = items, close_on_select = close_on_select,
            on_close = on_close, anchor = anchor }
    end,
}
plugin.settings.data = setmetatable({}, { __index = function(_t, key) return key == "features" and features or nil end })
local real_instance = BackgroundTasks.pluginInstance
BackgroundTasks.pluginInstance = function() return plugin end

local function fresh()
    BackgroundTasks._reset()
    shown, closed, queue, popups, ticks = {}, {}, {}, {}, {}
    features = {}
    wifi.manager, wifi.on, wifi.asked, wifi.no_network = true, true, 0, nil
    memory.free, memory.asked = nil, 0
end
local function last(kind)
    for i = #shown, 1, -1 do
        if shown[i].kind == kind then return shown[i] end
    end
end
local function count(kind)
    local n = 0
    for _idx, w in ipairs(shown) do if w.kind == kind then n = n + 1 end end
    return n
end
-- A run as a waiting window hands it over, with a record of what was asked of it
local function run(title, extra)
    local spec = { kind = "picture", title = title or "Mara ran to the rocks.", started = os.time(),
        phase = "Generating image with OpenAI / gpt-image-2…", calls = { stop = 0, sleep = 0, wake = 0 } }
    spec.stop = function() spec.calls.stop = spec.calls.stop + 1 end
    spec.sleep = function()
        spec.calls.sleep = spec.calls.sleep + 1
        return spec.on_wire ~= false
    end
    spec.wake = function() spec.calls.wake = spec.calls.wake + 1 end
    for k, v in pairs(extra or {}) do spec[k] = v end
    return spec, BackgroundTasks.add(spec)
end
-- As many runs as the list takes; the last one's task
local function fill()
    local task
    for i = 1, BackgroundTasks.MAX_RUNNING do
        local _spec, added = run("run " .. i)
        task = added
    end
    return task
end
local function buttonTexts(dialog)
    local out = {}
    for _i, row in ipairs(dialog.buttons) do
        local texts = {}
        for _j, b in ipairs(row) do texts[#texts + 1] = b.text end
        out[#out + 1] = table.concat(texts, " | ")
    end
    return out
end
local function tap(dialog, text)
    for _i, row in ipairs(dialog.buttons) do
        for _j, b in ipairs(row) do
            if b.text == text then return b.callback() end
        end
    end
    error("no button " .. text .. " among: " .. table.concat(buttonTexts(dialog), " / "), 2)
end

suite("The list")

TestRunner:test("a run sent to the background joins the list, and the reader is told it will be announced", function()
    fresh()
    TestRunner:assertFalse(BackgroundTasks.any(), "empty at first")
    local _spec, task = run()
    TestRunner:assertTrue(task ~= nil, "a task")
    TestRunner:assertTrue(BackgroundTasks.any(), "the panels' row shows")
    TestRunner:assertEqual(BackgroundTasks.label(), "Background tasks (1)", "the row's name with the count")
    local running, ready = BackgroundTasks.counts()
    TestRunner:assertEqual(running .. "," .. ready, "1,0", "on its way")
    TestRunner:assertEqual(last("toast").text, "You will be told when the picture is ready.", "one line at the top")
    local rows = BackgroundTasks.rows()
    TestRunner:assertEqual(rows[1].text, "Picture: Mara ran to the rocks.", "named by its subject")
    TestRunner:assertEqual(rows[1].verb, "Stop", "a run on its way can be stopped")
end)

TestRunner:test("no more than MAX_RUNNING are on their way: the next stays in its window, and a finished one makes room", function()
    fresh()
    TestRunner:assertEqual(BackgroundTasks.MAX_RUNNING, 4, "four")
    local _one, first = run("one")
    run("two")
    run("three")
    run("four")
    local _five, fifth = run("five")
    TestRunner:assertEqual(fifth, nil, "no task for the fifth")
    TestRunner:assertEqual(#BackgroundTasks.rows(), 4, "four in the list")
    TestRunner:assertEqual(last("message").text,
        "4 tasks are already running in the background, so this one stays in its window.", "said to the reader")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].text .. "," .. BackgroundTasks.rows()[4].text,
        "Picture: one,Picture: four", "oldest first")
    features.background_ready_picture = "notify"
    first:ready({ view = function() end, key = "one.png" })
    TestRunner:assertTrue(BackgroundTasks.hasRoom(), "a finished picture holds no place")
    local _six, sixth = run("six")
    TestRunner:assertTrue(sixth ~= nil, "the next run goes to the background")
end)

TestRunner:test("a device short of memory: two always have room, one more only while enough is free", function()
    fresh()
    memory.free = BackgroundTasks.SPARE_MEMORY - 1
    run("one")
    local _two, second = run("two")
    TestRunner:assertTrue(second ~= nil, "two go")
    TestRunner:assertEqual(memory.asked, 0, "whatever the memory: nobody asked for it")
    local _three, third = run("three")
    TestRunner:assertEqual(third, nil, "a third stays in its window")
    TestRunner:assertEqual(last("message").text,
        "2 tasks are already running in the background, so this one stays in its window.", "said as the full list says it")
    memory.free = BackgroundTasks.SPARE_MEMORY
    _three, third = run("three")
    TestRunner:assertTrue(third ~= nil, "with enough memory free it goes")
    memory.free = BackgroundTasks.SPARE_MEMORY - 1
    TestRunner:assertFalse(BackgroundTasks.canStart("Run"), "and with less again no fourth starts")
    TestRunner:assertEqual(last("message").text:match("^%d+ tasks are already running"), "3 tasks are already running",
        "the message counts what is running")
end)

TestRunner:test("a row's subject is cut on a whole character; a message keeps more of it", function()
    fresh()
    local long = string.rep("é", 80)
    local _spec, task = run(long)
    local row = BackgroundTasks.rows()[1].text
    local subject = row:match("^Picture: (.*)…$")
    TestRunner:assertTrue(subject ~= nil, "cut with an ellipsis: " .. row)
    TestRunner:assertEqual(#subject, BackgroundTasks.ROW_TITLE_BYTES, "at the row's budget")
    TestRunner:assertEqual(subject, string.rep("é", BackgroundTasks.ROW_TITLE_BYTES / 2), "never inside a character")
    local message = task:failureText("HTTP 500")
    TestRunner:assertTrue(message:find(string.rep("é", BackgroundTasks.TITLE_BYTES / 2) .. "…", 1, true) ~= nil,
        "a message's budget is its own: " .. message)
end)

TestRunner:test("a subject is cut on a whole word where one ends near the cut, with nothing left hanging before the dots", function()
    fresh()
    local _spec, task = run("Morning came grey over Harrowgate, and Mira Tolland was already awake")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].text, "Picture: Morning came grey over…", "a row: whole words")
    TestRunner:assertEqual(task:shortTitle(), "Morning came grey over Harrowgate, and Mira Tolland was…",
        "a message: whole words, more of them")
    TestRunner:assertEqual(task:shortTitle(34), "Morning came grey over Harrowgate…", "no comma before the dots")
    TestRunner:assertEqual(task:shortTitle(200), "Morning came grey over Harrowgate, and Mira Tolland was already awake",
        "a subject that fits is left as it is")
    fresh()
    local _b, short = run("  Mara ran\n to the   rocks. ")
    TestRunner:assertEqual(short:shortTitle(), "Mara ran to the rocks.", "one line, its own full stop kept")
    -- a mark that belongs to the word before it stays: "Up to 28…" would
    -- say another thing than "Up to 28%"
    fresh()
    local _c, part = run("Up to 28%, The Lantern Road (a long title that is cut)")
    TestRunner:assertEqual(part:shortTitle(13), "Up to 28%…", "the percent sign stays, its comma goes")
    fresh()
    local _d, closed = run("The Lantern Road (second edition) and what came after it")
    TestRunner:assertEqual(closed:shortTitle(34), "The Lantern Road (second edition)…", "a closing bracket stays")
    fresh()
    local _e, chapter = run("Chapter 2: The road to the sea, and what Mira found there")
    TestRunner:assertEqual(chapter:shortTitle(10), "Chapter 2…", "a colon is left hanging by no cut")
    fresh()
    local _f, open = run("Notes ( and more words that are cut here")
    TestRunner:assertEqual(open:shortTitle(7), "Notes…", "nor an opening bracket")
end)

TestRunner:test("a failure in the background names the picture before the failure's own words", function()
    fresh()
    TestRunner:assertEqual(BackgroundTasks.failureText("picture", "Mara ran to the rocks.", "HTTP 500: overloaded"),
        "The picture made in the background (Mara ran to the rocks.) could not be finished.\n\nHTTP 500: overloaded",
        "the wording, once for every caller")
    local _spec, task = run()
    task:leave()
    TestRunner:assertFalse(BackgroundTasks.any(), "a failed run leaves the list")
    TestRunner:assertFalse(task:listed(), "and knows it")
end)

suite("Telling the reader")

TestRunner:test("Ask, the default: a question with View, Later and Only notify from now on", function()
    fresh()
    TestRunner:assertEqual(BackgroundTasks.way("picture"), "ask", "the default")
    local _spec, task = run()
    local viewed, kept = 0, 0
    task:ready({ view = function() viewed = viewed + 1 end, key = "a.png", kept = function() kept = kept + 1 end })
    local ask = last("confirm")
    TestRunner:assertTrue(ask ~= nil, "a question")
    TestRunner:assertEqual(ask.text, "Your picture is ready:\n\nMara ran to the rocks.", "it names the picture")
    TestRunner:assertEqual(ask.ok_text, "View", "the first choice")
    TestRunner:assertEqual(ask.cancel_text, "Later", "the second")
    TestRunner:assertEqual(ask.other_buttons[1][1].text, "Only notify from now on", "the third")
    TestRunner:assertEqual(ask.other_buttons_first, true, "above the two, as the chapter quiz's offer has its own")
    TestRunner:assertEqual(ask.flush_events_on_show, true, "a page-turn tap on its way does not answer it")
    local running, ready = BackgroundTasks.counts()
    TestRunner:assertEqual(running .. "," .. ready, "0,1", "ready, and still in the list")
    TestRunner:assertEqual(viewed + kept, 0, "nothing opens by itself")
    ask.ok_callback()
    TestRunner:assertEqual(viewed, 1, "View opens it")
    TestRunner:assertFalse(BackgroundTasks.any(), "an opened result leaves the list")
    TestRunner:assertEqual(kept, 0, "it was not put off")
end)

TestRunner:test("Later keeps the result in the list, where View opens it", function()
    fresh()
    local _spec, task = run()
    local viewed, kept = 0, 0
    task:ready({ view = function() viewed = viewed + 1 end, key = "a.png", kept = function() kept = kept + 1 end })
    last("confirm").cancel_callback()
    TestRunner:assertEqual(kept, 1, "the caller hears that it was not opened now")
    TestRunner:assertEqual(last("toast").text, "Kept under Background tasks.", "where it is, in one line")
    TestRunner:assertEqual(BackgroundTasks.label(), "Background tasks (1)", "the panels' row stays")
    local row = BackgroundTasks.rows()[1]
    TestRunner:assertEqual(row.verb, "View", "the row's button")
    TestRunner:assertEqual(table.concat(row.acts, ","), "view,remove", "and what its page offers")
    BackgroundTasks.show()
    tap(last("dialog"), "View")
    TestRunner:assertEqual(viewed, 1, "opened from the list")
    TestRunner:assertFalse(BackgroundTasks.any(), "and gone from it")
end)

TestRunner:test("Only notify from now on flips the kind's setting; the next result is one line at the top", function()
    fresh()
    local _spec, task = run("one")
    local kept = 0
    task:ready({ view = function() end, key = "one.png", kept = function() kept = kept + 1 end })
    last("confirm").other_buttons[1][1].callback()
    TestRunner:assertEqual(features.background_ready_picture, "notify", "the Pictures row, as Settings writes it")
    TestRunner:assertEqual(BackgroundTasks.way("picture"), "notify", "read back")
    TestRunner:assertEqual(kept, 1, "this one is kept, as after Later")
    TestRunner:assertEqual(last("toast").text, "From now on, a notice. Kept under Background tasks.", "said in one line")

    local questions = count("confirm")
    local _two, second = run("two")
    local kept_two = 0
    second:ready({ view = function() end, key = "two.png", kept = function() kept_two = kept_two + 1 end })
    TestRunner:assertEqual(count("confirm"), questions, "no question")
    TestRunner:assertEqual(last("toast").text, "Your picture is ready (Background tasks).", "a notice that names the list")
    TestRunner:assertEqual(kept_two, 1, "not opened now")
    local _running, ready = BackgroundTasks.counts()
    TestRunner:assertEqual(ready, 2, "both wait in the list")
end)

TestRunner:test("the way: Ask unless the row says Notify", function()
    fresh()
    TestRunner:assertEqual(BackgroundTasks.way("picture", {}), "ask", "unset")
    TestRunner:assertEqual(BackgroundTasks.way("picture", { background_ready_picture = "ask" }), "ask")
    TestRunner:assertEqual(BackgroundTasks.way("picture", { background_ready_picture = "notify" }), "notify")
    TestRunner:assertEqual(BackgroundTasks.way("picture", { background_ready_picture = true }), "ask",
        "a value nobody lists is the default")
    local values = {}
    for _idx, option in ipairs(BackgroundTasks.WAYS) do values[#values + 1] = option.value .. "=" .. option.label end
    TestRunner:assertEqual(table.concat(values, ";"), "ask=Ask (View / Later);notify=Notify", "the row's two choices")
end)

TestRunner:test("a result opened or deleted at its own place leaves the list; nothing else does", function()
    fresh()
    features.background_ready_picture = "notify"
    local _a, done = run("done")
    done:ready({ view = function() end, key = "done.png" })
    run("running")
    BackgroundTasks.opened("picture", "other.png")
    TestRunner:assertEqual(#BackgroundTasks.rows(), 2, "another picture's file changes nothing")
    BackgroundTasks.opened("picture", "done.png")
    TestRunner:assertEqual(#BackgroundTasks.rows(), 1, "the opened one is gone")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].text, "Picture: running", "the run on its way stays")
end)

TestRunner:test("a result announced after its task left the list is not announced", function()
    fresh()
    local _spec, task = run()
    task:leave()
    task:ready({ view = function() end, key = "a.png" })
    TestRunner:assertEqual(last("confirm"), nil, "no question for a stopped run")
    TestRunner:assertFalse(BackgroundTasks.any(), "and no row")
end)

suite("The list's window")

TestRunner:test("a row for each task with its button, Remove finished only when there is one, the setting under the double line", function()
    fresh()
    BackgroundTasks.show()
    TestRunner:assertEqual(last("message").text, "Nothing is running in the background.", "an empty list says so")
    TestRunner:assertEqual(last("dialog"), nil, "and opens no window")

    run("one")
    BackgroundTasks.show()
    local dialog = last("dialog")
    TestRunner:assertEqual(dialog.title, "Background tasks", "its name")
    TestRunner:assertEqual(table.concat(buttonTexts(dialog), " / "),
        "Picture: one | Stop /  / Pictures when ready: Ask ▾", "the row, the double line, the setting")
    TestRunner:assertEqual(dialog.buttons[1][1].align, "left", "the name is read as text")
    TestRunner:assertTrue(dialog.buttons[1][2].width ~= nil and dialog.buttons[1][2].width < 300,
        "the button is a narrow column")

    features.background_ready_picture = "notify"
    local _two, second = run("two")
    second:ready({ view = function() end, key = "two.png" })
    BackgroundTasks.show()
    dialog = last("dialog")
    TestRunner:assertEqual(table.concat(buttonTexts(dialog), " / "),
        "Picture: one | Stop / Picture: two | View / Remove finished from the list /  / Pictures when ready: Notify ▾",
        "a finished one adds its row and the clearing row")
    tap(dialog, "Remove finished from the list")
    TestRunner:assertEqual(#BackgroundTasks.rows(), 1, "the finished one is out of the list")
    TestRunner:assertEqual(table.concat(buttonTexts(last("dialog")), " / "),
        "Picture: one | Stop /  / Pictures when ready: Notify ▾", "and the list shows what is still on its way")
end)

TestRunner:test("Stop from the list asks first; only a yes stops the run", function()
    fresh()
    local spec = run("one")
    BackgroundTasks.show()
    tap(last("dialog"), "Stop")
    local ask = last("confirm")
    TestRunner:assertEqual(ask.text, "Stop making this picture?\n\none\n\nThe provider may still charge for it.",
        "what stopping means")
    TestRunner:assertEqual(ask.ok_text, "Stop", "the yes")
    TestRunner:assertEqual(spec.calls.stop, 0, "nothing stopped by the tap alone")
    TestRunner:assertEqual(#BackgroundTasks.rows(), 1, "still on its way")
    ask.ok_callback()
    TestRunner:assertEqual(spec.calls.stop, 1, "the run's own Stop")
    TestRunner:assertFalse(BackgroundTasks.any(), "and it leaves the list")
end)

TestRunner:test("a tap on a task's name shows its page; a tap outside comes back to the list", function()
    fresh()
    local _spec, task = run("Mara ran to the rocks, and the tide came in behind her.")
    task:setPhase("Downloading generated image…")
    BackgroundTasks.show()
    local list = last("dialog")
    list.buttons[1][1].callback()
    local page = last("dialog")
    TestRunner:assertTrue(page ~= list, "a page of its own")
    TestRunner:assertEqual(page.title,
        "Picture: Mara ran to the rocks, and the tide came in behind her.\n\nDownloading generated image…\nStarted less than a minute ago.",
        "the whole subject, where it stands, since when")
    TestRunner:assertEqual(table.concat(buttonTexts(page), " / "), "Stop", "what can be done")
    TestRunner:assertEqual(type(page.tap_close_callback), "function", "a tap outside is no dead end")
    local dialogs = count("dialog")
    page.tap_close_callback()
    TestRunner:assertEqual(count("dialog"), dialogs + 1, "the list is back")
    TestRunner:assertEqual(last("dialog").title, "Background tasks", "the list")
end)

TestRunner:test("a task's page follows its task: built again where the task stands now, closed with a task that left", function()
    fresh()
    local _spec, task = run("Mara ran to the rocks.")
    BackgroundTasks.show()
    last("dialog").buttons[1][1].callback()
    local page = last("dialog")
    TestRunner:assertEqual(table.concat(buttonTexts(page), " / "), "Stop", "on its way: Stop")
    -- the picture is ready while the page is open: the page first, the
    -- question over it
    local opened = 0
    task:ready({ view = function() opened = opened + 1 end, key = "a.png" })
    local rebuilt = last("dialog")
    TestRunner:assertTrue(rebuilt ~= page, "the page is built again")
    TestRunner:assertEqual(table.concat(buttonTexts(rebuilt), " / "), "View | Remove from the list",
        "for a finished picture")
    TestRunner:assertTrue(rebuilt.title:find("\n\nReady.", 1, true) ~= nil, "and says so")
    TestRunner:assertEqual(shown[#shown].kind, "confirm", "the question is shown after the page, so over it")
    -- View from the question: the page closes with the task, no stale Stop
    local dialogs, closes = count("dialog"), #closed
    last("confirm").ok_callback()
    TestRunner:assertEqual(opened, 1, "the picture opens")
    TestRunner:assertEqual(count("dialog"), dialogs, "no page for a task that left")
    TestRunner:assertTrue(#closed > closes, "the page was closed")
    TestRunner:assertEqual(closed[#closed], rebuilt, "that page")
end)

TestRunner:test("the open list follows a change, and closes with its last task", function()
    fresh()
    local _a, one = run("one")
    local _b, two = run("two")
    BackgroundTasks.show()
    local dialogs = count("dialog")
    one:leave()
    TestRunner:assertEqual(count("dialog"), dialogs + 1, "rebuilt")
    TestRunner:assertEqual(table.concat(buttonTexts(last("dialog")), " / "),
        "Picture: two | Stop /  / Pictures when ready: Ask ▾", "without the one that left")
    local closes = #closed
    two:leave()
    TestRunner:assertEqual(count("dialog"), dialogs + 1, "nothing new for an empty list")
    TestRunner:assertTrue(#closed > closes, "the list closed")
end)

suite("The button and the setting's list")

TestRunner:test("the Background button: a tap sends the run away, a long-press shows the two ways", function()
    fresh()
    local sent = 0
    local button = BackgroundTasks.button({ kind = "picture", on_background = function() sent = sent + 1 end })
    TestRunner:assertEqual(button.text, "Background", "the word on the button")
    TestRunner:assertEqual(button.id, "background", "its id")
    button.callback()
    TestRunner:assertEqual(sent, 1, "the window's own hand-over runs")
    button.hold_callback()
    TestRunner:assertEqual(#popups, 1, "the kind's list")
    TestRunner:assertEqual(popups[1].title, "When a picture is ready", "what the list is about")
    local texts, checked = {}, nil
    for _idx, item in ipairs(popups[1].items) do
        texts[#texts + 1] = item.text
        if item.checked_func and item.checked_func() then checked = item.text end
    end
    TestRunner:assertEqual(table.concat(texts, ";"), "Ask (View / Later);Notify", "the settings row's own choices")
    TestRunner:assertEqual(checked, "Ask (View / Later)", "the default is ticked")
    popups[1].items[2].callback()
    TestRunner:assertEqual(features.background_ready_picture, "notify", "a pick writes the row's value")
    TestRunner:assertEqual(popups[1].anchor, nil, "a button that names no place: the middle of the screen")
end)

TestRunner:test("the long-press list hangs from the button: the window's place for it is handed on", function()
    fresh()
    local place = function() return { x = 10, y = 20, w = 30, h = 40 } end
    local button = BackgroundTasks.button({ kind = "picture", on_background = function() end, anchor = place })
    button.hold_callback()
    TestRunner:assertEqual(popups[1].anchor, place, "the button's own place")
    TestRunner:assertEqual(popups[1].close_on_select, true, "a pick closes the list")
end)

TestRunner:test("the list's own row opens the same list, and the list comes back from it", function()
    fresh()
    run("one")
    BackgroundTasks.show()
    local dialogs = count("dialog")
    tap(last("dialog"), "Pictures when ready: Ask ▾")
    TestRunner:assertEqual(#popups, 1, "the kind's list")
    TestRunner:assertEqual(type(popups[1].on_close), "function", "with a way back")
    popups[1].on_close()
    TestRunner:assertEqual(count("dialog"), dialogs + 1, "the list of tasks again")
end)

TestRunner:test("the schema's row is the setting the module reads", function()
    local Schema = require("koassistant.ui.settings_schema")
    local row = Schema:getItemById("background_ready_picture")
    TestRunner:assertTrue(row ~= nil, "the Pictures row")
    TestRunner:assertEqual(row.path, "features." .. BackgroundTasks.KINDS.picture.setting, "one key")
    TestRunner:assertEqual(row.default, "ask", "Ask is the default")
    TestRunner:assertTrue(row.options == BackgroundTasks.WAYS, "the module's two ways, typed once")
    local screen = Schema:getItemById("background_tasks_settings")
    TestRunner:assertEqual(screen.text, "Background Tasks")
    TestRunner:assertTrue(screen.items[1] == row, "on a page of its own, one row for each kind")
    local kinds = 0
    for _kind, spec in pairs(BackgroundTasks.KINDS) do
        if spec.setting then
            kinds = kinds + 1
            TestRunner:assertEqual(Schema.above[spec.setting][2], screen, spec.setting)
        end
    end
    TestRunner:assertEqual(#screen.items, kinds)
end)

TestRunner:test("the button where there is no window yet: its own words, and the same hold", function()
    fresh()
    local taps = 0
    local place = function() return "the button's place" end
    local start = BackgroundTasks.button({ kind = "artifact", text = "Run in background", anchor = place,
        on_background = function() taps = taps + 1 end })
    TestRunner:assertEqual(start.text .. "," .. start.id, "Run in background,background", "THE button, with the popup's words")
    TestRunner:assertEqual(start.enabled, nil, "it takes taps, as KOReader's buttons do unless told")
    start.callback()
    TestRunner:assertEqual(taps, 1, "a tap is the popup's")
    start.hold_callback()
    TestRunner:assertEqual(popups[1].title, "When an artifact is ready", "a hold shows how the reader is told")
    TestRunner:assertEqual(popups[1].anchor, place, "hanging from the button")
end)

TestRunner:test("a full list is said before a start behind the page asks or sends anything", function()
    fresh()
    TestRunner:assertTrue(BackgroundTasks.canStart("Run"), "an empty list has room")
    TestRunner:assertEqual(#shown, 0, "and nothing is said")
    local newest = fill()
    TestRunner:assertFalse(BackgroundTasks.canStart("Generate"), "four on their way: no")
    TestRunner:assertEqual(last("message").text,
        "4 tasks are already running in the background. Start this one when one of them has finished, or tap \"Generate\" and wait for it in its window.",
        "what the reader can do, by the name of the button beside")
    newest:ready({ view = function() end })
    TestRunner:assertTrue(BackgroundTasks.canStart("Run"), "a finished one that waits to be opened takes no room")
end)

suite("A device that sleeps")

TestRunner:test("where KOReader leaves Wi-Fi alone for a sleep, nothing is stopped", function()
    fresh()
    wifi.manager = false
    local spec = run()
    BackgroundTasks.onSuspend()
    TestRunner:assertEqual(spec.calls.sleep, 0, "the run is left as it is")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "running", "and stays on its way")
end)

TestRunner:test("a sleep stops what is on the wire; Wi-Fi back sends it again, once the radio is on", function()
    fresh()
    local spec, task = run("one")
    BackgroundTasks.onSuspend()
    TestRunner:assertEqual(spec.calls.sleep, 1, "the run stops its request")
    local row = BackgroundTasks.rows()[1]
    TestRunner:assertEqual(row.state, "waiting", "it waits")
    TestRunner:assertEqual(row.text, "Waiting for Wi-Fi: one", "and its row says for what")
    TestRunner:assertEqual(row.verb, "Resume", "the reader can send it now")
    TestRunner:assertEqual(table.concat(row.acts, ","), "resume,stop", "or stop it, on its page")
    TestRunner:assertEqual(task.sleeps, 1, "counted")
    BackgroundTasks.onSuspend()
    TestRunner:assertEqual(spec.calls.sleep, 1, "a second announcement of the same sleep stops nothing twice")

    BackgroundTasks.onNetworkConnected()
    TestRunner:assertEqual(#queue, 1, "not at once")
    TestRunner:assertEqual(queue[1].sec, BackgroundTasks.RECONNECT_DELAY, "a few seconds later")
    wifi.on = false
    table.remove(queue, 1).fn()
    TestRunner:assertEqual(spec.calls.wake, 0, "never into a radio that is off")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "waiting", "it keeps waiting")
    wifi.on, wifi.no_network = true, true
    BackgroundTasks.onNetworkConnected()
    table.remove(queue, 1).fn()
    TestRunner:assertEqual(spec.calls.wake .. "," .. BackgroundTasks.rows()[1].state, "0,waiting",
        "nor with the radio on and no network: KOReader would ask over the page, and a \"no\" would leave a row that never ends")
    wifi.no_network = nil
    BackgroundTasks.onNetworkConnected()
    table.remove(queue, 1).fn()
    TestRunner:assertEqual(spec.calls.wake, 1, "sent again")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "running", "on its way again")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].text, "Picture: one", "the row as before")
end)

TestRunner:test("the page of a task a sleep stopped says what comes next and what Resume does", function()
    fresh()
    local _spec, task = run("Mara ran to the rocks.")
    BackgroundTasks.onSuspend()
    BackgroundTasks.show()
    last("dialog").buttons[1][1].callback()
    local page = last("dialog")
    TestRunner:assertEqual(page.title,
        "Picture: Mara ran to the rocks.\n\nStopped by the device's sleep. It is sent again when Wi-Fi is back. Resume connects and sends it now.",
        "waiting for Wi-Fi: KOReader may leave Wi-Fi off after a sleep, so the page says what Resume does")
    TestRunner:assertEqual(table.concat(buttonTexts(page), " / "), "Resume | Stop", "its two buttons, in one row")
    -- (stopped a second time)
    task.sleeps, task.state = 2, "paused"
    BackgroundTasks.show()
    last("dialog").buttons[1][1].callback()
    TestRunner:assertEqual(last("dialog").title,
        "Picture: Mara ran to the rocks.\n\nStopped by the device's sleep more than once. Resume sends it again.",
        "stopped twice: only Resume sends it")
end)

TestRunner:test("a row that says a sleep stopped its task is no wider than the other rows", function()
    fresh()
    local passage = "Morning came grey over Harrowgate, and Mira Tolland was already awake"
    local _spec, task = run(passage)
    TestRunner:assertEqual(BackgroundTasks.rows()[1].text, "Picture: Morning came grey over…",
        "on its way: the kind and the subject")
    -- the widest row a task on its way can have: the kind, a subject cut at its limit, the dots
    local widest = #"Picture: " + BackgroundTasks.ROW_TITLE_BYTES + #"…"
    BackgroundTasks.onSuspend()
    local waiting = BackgroundTasks.rows()[1].text
    TestRunner:assertEqual(waiting, "Waiting for Wi-Fi: Morning came…", "the state in the kind's place, the subject shorter")
    TestRunner:assertTrue(#waiting <= widest, "no wider than a row on its way (" .. #waiting .. " of " .. widest .. " bytes)")
    task.state = "paused"
    local paused = BackgroundTasks.rows()[1].text
    TestRunner:assertEqual(paused, "Stopped by sleep: Morning came grey…", "and for a task that waits for Resume")
    TestRunner:assertTrue(#paused <= widest, "no wider either (" .. #paused .. " of " .. widest .. " bytes)")
end)

TestRunner:test("a run with nothing on the wire is not stopped, and not sent again", function()
    fresh()
    local spec = run("one", { on_wire = false })
    BackgroundTasks.onSuspend()
    TestRunner:assertEqual(spec.calls.sleep, 1, "asked")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "running", "nothing was stopped")
    BackgroundTasks.onNetworkConnected()
    TestRunner:assertEqual(#queue, 0, "nothing waits for the network")
end)

TestRunner:test("stopped by a sleep MAX_SLEEP_STOPS times, a run waits for Resume: no more sends by themselves", function()
    fresh()
    TestRunner:assertEqual(BackgroundTasks.MAX_SLEEP_STOPS, 2, "one send by itself, then the reader's")
    local spec, task = run("one")
    BackgroundTasks.onSuspend()
    BackgroundTasks.onNetworkConnected()
    table.remove(queue, 1).fn()
    TestRunner:assertEqual(spec.calls.wake, 1, "the first stop: sent again")
    BackgroundTasks.onSuspend()
    TestRunner:assertEqual(task.sleeps, 2, "stopped a second time")
    BackgroundTasks.onNetworkConnected()
    table.remove(queue, 1).fn()
    TestRunner:assertEqual(spec.calls.wake, 1, "not sent a third time by itself")
    local row = BackgroundTasks.rows()[1]
    TestRunner:assertEqual(row.state, "paused", "it waits for the reader")
    TestRunner:assertEqual(row.text, "Stopped by sleep: one", "its row says why")
    TestRunner:assertEqual(row.verb, "Resume", "and offers the send")
    local told = last("message")
    TestRunner:assertTrue(told.text:find("was stopped by the device's sleep more than once", 1, true) ~= nil, told.text)
    TestRunner:assertTrue(told.text:find("(one)", 1, true) ~= nil, "it names the picture")
    TestRunner:assertTrue(told.text:find("Resume it from Background tasks", 1, true) ~= nil, "and the way on")
    TestRunner:assertEqual(told.flush_events_on_show, true, "unasked: taps on their way are dropped")

    BackgroundTasks.onNetworkConnected()
    TestRunner:assertEqual(#queue, 0, "a later reconnect sends nothing either")
    BackgroundTasks.show()
    tap(last("dialog"), "Resume")
    TestRunner:assertEqual(wifi.asked, 1, "the network first: the row may have stood for hours")
    TestRunner:assertEqual(spec.calls.wake, 2, "the reader's send")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "running", "on its way")
end)

TestRunner:test("Resume on a run that waits for Wi-Fi brings the network up and sends it now, once", function()
    fresh()
    local spec = run("one")
    BackgroundTasks.onSuspend()
    -- KOReader turns Wi-Fi on after a sleep only where its own setting says
    -- so: no reconnect comes by itself here
    BackgroundTasks.show()
    TestRunner:assertEqual(buttonTexts(last("dialog"))[1], "Waiting for Wi-Fi: one | Resume", "the row offers Resume")
    tap(last("dialog"), "Resume")
    TestRunner:assertEqual(wifi.asked, 1, "the network first, at the reader's word")
    TestRunner:assertEqual(spec.calls.wake, 1, "sent")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "running", "on its way again")
    -- the reconnect that Resume itself caused finds nothing left to send
    BackgroundTasks.onNetworkConnected()
    TestRunner:assertEqual(#queue, 0, "no second send is due")
    TestRunner:assertEqual(spec.calls.wake, 1, "sent once")
end)

TestRunner:test("Resume while the reconnect's own send is due: one send, not two", function()
    fresh()
    local spec = run("one")
    BackgroundTasks.onSuspend()
    BackgroundTasks.onNetworkConnected()
    TestRunner:assertEqual(#queue, 1, "the send waits out its delay")
    BackgroundTasks.show()
    tap(last("dialog"), "Resume")
    TestRunner:assertEqual(spec.calls.wake, 1, "the reader's send")
    table.remove(queue, 1).fn()
    TestRunner:assertEqual(spec.calls.wake, 1, "the delayed one finds it on its way")
end)

TestRunner:test("a sleep inside the delay keeps the run waiting for the next reconnect", function()
    fresh()
    local spec = run("one")
    BackgroundTasks.onSuspend()
    BackgroundTasks.onNetworkConnected()
    TestRunner:assertEqual(#queue, 1, "a send is due")
    BackgroundTasks.onSuspend()
    TestRunner:assertEqual(#queue, 0, "taken back: it would go into a radio that is off")
    TestRunner:assertEqual(spec.calls.wake, 0, "nothing sent")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "waiting", "still waiting")
    BackgroundTasks.onNetworkConnected()
    table.remove(queue, 1).fn()
    TestRunner:assertEqual(spec.calls.wake, 1, "sent at the next one")
end)

TestRunner:test("a finished result is no business of a sleep", function()
    fresh()
    features.background_ready_picture = "notify"
    local spec, task = run("one")
    task:ready({ view = function() end, key = "one.png" })
    BackgroundTasks.onSuspend()
    TestRunner:assertEqual(spec.calls.sleep, 0, "nothing to stop")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "ready", "it waits to be opened")
end)

local function source(rel)
    local f = assert(io.open(plugin_dir .. "/" .. rel, "r"))
    local text = f:read("*a")
    f:close()
    return text
end
-- A function of main.lua, from its first line to the next top-level one
local function mainFunction(name)
    local main = source("main.lua")
    local from = assert(main:find("\nfunction AskGPT:" .. name .. "(", 1, true), name)
    local to = main:find("\nend\n", from, true)
    return main:sub(from, to)
end
-- The same with its closing line, to load and run
local function mainFunctionWhole(name)
    local main = source("main.lua")
    local from = assert(main:find("\nfunction AskGPT:" .. name .. "(", 1, true), name)
    local _start, to = main:find("\nend\n", from, true)
    return main:sub(from, to)
end

suite("A run with an engine of its own (an X-Ray's build)")

-- A build as the X-Ray engine's side hands it over: in the list from its
-- start, never in a waiting window, with its own window as its page
local function build(extra)
    local spec = { kind = "xray", key = "/books/a.epub", title = "A Quiet Shore", own_engine = true, quiet = true,
        calls = { stop = 0, wake = 0, page = 0 } }
    spec.stop = function() spec.calls.stop = spec.calls.stop + 1 end
    spec.wake = function() spec.calls.wake = spec.calls.wake + 1 end
    spec.page = function() spec.calls.page = spec.calls.page + 1 end
    for k, v in pairs(extra or {}) do spec[k] = v end
    return spec, BackgroundTasks.add(spec)
end

TestRunner:test("an X-Ray tells with one line unless its row says Ask, and the row is the schema's", function()
    fresh()
    TestRunner:assertEqual(BackgroundTasks.way("xray", {}), "notify", "unset: one line")
    TestRunner:assertEqual(BackgroundTasks.way("xray", { background_ready_xray = "ask" }), "ask")
    TestRunner:assertEqual(BackgroundTasks.way("xray", { background_ready_xray = "notify" }), "notify")
    TestRunner:assertEqual(BackgroundTasks.way("xray", { background_ready_xray = 1 }), "notify",
        "a value nobody lists is the kind's default")
    TestRunner:assertEqual(BackgroundTasks.way("picture", { background_ready_xray = "notify" }), "ask",
        "each kind reads its own row")
    local Schema = require("koassistant.ui.settings_schema")
    local row = Schema:getItemById("background_ready_xray")
    TestRunner:assertTrue(row ~= nil, "the X-Ray row")
    TestRunner:assertEqual(row.path, "features." .. BackgroundTasks.KINDS.xray.setting, "one key")
    TestRunner:assertEqual(row.default, BackgroundTasks.KINDS.xray.default, "the schema's default is the kind's")
    TestRunner:assertTrue(row.options == BackgroundTasks.WAYS, "the module's two ways, typed once")
    local screen = Schema:getItemById("background_tasks_settings")
    TestRunner:assertTrue(screen.items[2] == row, "the second row of Background Tasks")
end)

TestRunner:test("a build joins the list without a word, is not counted, and its name shows its own window", function()
    fresh()
    local spec, task = build()
    TestRunner:assertTrue(task ~= nil, "in the list")
    TestRunner:assertEqual(count("toast"), 0, "no line of the list's: the build says its own")
    local row = BackgroundTasks.rows()[1]
    TestRunner:assertEqual(row.text .. " | " .. row.verb, "X-Ray: A Quiet Shore | Stop", "its row")
    TestRunner:assertTrue(fill() ~= nil, "four pictures still have room beside it")
    local _spec5, fifth = run("one more")
    TestRunner:assertEqual(fifth, nil, "a fifth does not")
    fresh()
    fill()
    spec, task = build()
    TestRunner:assertTrue(task ~= nil, "and a build joins a list that is full of other runs")
    BackgroundTasks.show()
    tap(last("dialog"), "X-Ray: A Quiet Shore")
    TestRunner:assertEqual(spec.calls.page, 1, "a tap on its name shows the build's own window")
    TestRunner:assertEqual(count("dialog"), 1, "and no page of the list's")
end)

TestRunner:test("the engine says where the build stands, and the list's sleep rule leaves it alone", function()
    fresh()
    local spec, task = build()
    task:report("waiting")
    local row = BackgroundTasks.rows()[1]
    TestRunner:assertEqual(row.text .. " | " .. row.verb, "Waiting for Wi-Fi: A Quiet Shore | Resume", "it waits for the connection")
    BackgroundTasks.onNetworkConnected()
    TestRunner:assertEqual(#queue, 0, "Wi-Fi back: the list schedules no send for it")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "waiting", "and does not say it runs")
    BackgroundTasks.onSuspend()
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "waiting", "a sleep changes nothing either")
    BackgroundTasks.show()
    tap(last("dialog"), "Resume")
    TestRunner:assertEqual(wifi.asked, 1, "Resume brings the network up first")
    TestRunner:assertEqual(spec.calls.wake, 1, "then wakes the engine, once")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "waiting", "which says itself when it runs again")
    task:report("running")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].text, "X-Ray: A Quiet Shore", "as it does here")
end)

TestRunner:test("sent away from its window, a build says each time that the reader will be told", function()
    fresh()
    local _spec, task = build()
    task:sentAway()
    task:sentAway()
    TestRunner:assertEqual(count("toast"), 2, "a line at each tap on Background")
    TestRunner:assertEqual(last("toast").text, "You will be told when the X-Ray is ready.")
end)

TestRunner:test("a finished build: one line and a row with View; the question when the row says Ask", function()
    fresh()
    local opened = 0
    local spec, task = build()
    task:ready({ view = function() opened = opened + 1 end })
    TestRunner:assertEqual(last("toast").text, "Your X-Ray is ready (Background tasks).", "one line that names the list")
    TestRunner:assertEqual(last("confirm"), nil, "no question by default")
    local row = BackgroundTasks.rows()[1]
    TestRunner:assertEqual(row.text .. " | " .. row.verb, "X-Ray: A Quiet Shore | View", "it waits to be opened")
    BackgroundTasks.show()
    tap(last("dialog"), "X-Ray: A Quiet Shore")
    TestRunner:assertEqual(spec.calls.page, 0, "the build's window is gone with the build")
    TestRunner:assertTrue(last("dialog").title:find("Ready.", 1, true) ~= nil, "its name shows the list's own page now")
    tap(last("dialog"), "View")
    TestRunner:assertEqual(opened, 1, "View opens the X-Ray")
    TestRunner:assertFalse(BackgroundTasks.any(), "and the row is gone")

    fresh()
    features.background_ready_xray = "ask"
    local _spec2, asked = build()
    asked:ready({ view = function() opened = opened + 1 end })
    TestRunner:assertEqual(last("confirm").text, "Your X-Ray is ready:\n\nA Quiet Shore", "the question names the book")
    last("confirm").cancel_callback()
    BackgroundTasks.opened("xray", "/books/b.epub")
    TestRunner:assertTrue(BackgroundTasks.any(), "another book's X-Ray opened: it stays")
    BackgroundTasks.opened("xray", "/books/a.epub")
    TestRunner:assertFalse(BackgroundTasks.any(), "its own X-Ray opened from any door: the row leaves (the key given at the start)")
end)

TestRunner:test("Stop from the list asks in the X-Ray's own words, and only a yes cancels the build", function()
    fresh()
    local spec = build()
    BackgroundTasks.show()
    tap(last("dialog"), "Stop")
    local question = last("confirm")
    TestRunner:assertTrue(question.text:find("Stop building this X-Ray?\n\nA Quiet Shore", 1, true) ~= nil, "the question")
    TestRunner:assertTrue(question.text:find("What is already built is kept.", 1, true) ~= nil, "says what stays")
    TestRunner:assertEqual(spec.calls.stop, 0, "nothing yet")
    question.ok_callback()
    TestRunner:assertEqual(spec.calls.stop, 1, "a yes cancels")
    TestRunner:assertFalse(BackgroundTasks.any(), "and the row is gone")
end)

TestRunner:test("the hand-off runs: the build's row follows the X-Ray engine from its start to its end", function()
    fresh()
    local FILE = "/books/a.epub"
    package.loaded["koassistant.xray.xray_auto"] = nil
    local XrayAuto = require("koassistant.xray.xray_auto")
    local saved_cache = package.loaded["koassistant.artifacts.action_cache"]
    local live_xray = { result = "{}" }
    package.loaded["koassistant.artifacts.action_cache"] = { getXrayCache = function(file) return file == FILE and live_xray or nil end }
    -- the three functions as main.lua has them, on a plugin that records
    local AskGPT = assert(load("local _ = function(s) return s end\nlocal AskGPT = {}\n"
        .. mainFunctionWhole("_syncXrayBuildTask") .. mainFunctionWhole("_tellXrayBuildReady") .. "\nreturn AskGPT"))()
    local calls = { cancel = 0, resume = 0, window = 0, viewer = {} }
    local reader = setmetatable({
        ui = { document = { file = FILE }, doc_props = { title = "A Quiet Shore", authors = "N. Adler\nR. Voss" } },
        _cancelXrayLadderBuild = function() calls.cancel = calls.cancel + 1 end,
        _resumeParkedXrayBuild = function() calls.resume = calls.resume + 1 end,
        _showXrayBuildWindow = function() calls.window = calls.window + 1 end,
        showCacheViewer = function(_self, info) calls.viewer[#calls.viewer + 1] = info end,
    }, { __index = plugin })
    BackgroundTasks.pluginInstance = function() return reader end

    -- an automatic build is not listed
    XrayAuto.beginLadderBuild(FILE, { 0.2, 0.4 }, {}, { silent = true })
    AskGPT:_syncXrayBuildTask()
    TestRunner:assertFalse(BackgroundTasks.any(), "an automatic build has no row")
    XrayAuto.endLadderBuild()
    AskGPT:_syncXrayBuildTask()

    -- a build the reader started: a row, no line of the list's
    XrayAuto.beginLadderBuild(FILE, { 0.2, 0.4 }, {}, {})
    AskGPT:_syncXrayBuildTask()
    AskGPT:_syncXrayBuildTask()
    TestRunner:assertEqual(#BackgroundTasks.rows(), 1, "one row, however often the engine changes")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].text, "X-Ray: A Quiet Shore", "named by its book")
    TestRunner:assertEqual(count("toast"), 0, "without a word")
    BackgroundTasks.show()
    tap(last("dialog"), "X-Ray: A Quiet Shore")
    TestRunner:assertEqual(calls.window, 1, "its name brings the build's window back")

    -- parked for the connection, resumed from the row, running again
    XrayAuto.setAwaitingNetwork(true)
    AskGPT:_syncXrayBuildTask()
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "waiting", "a parked build waits")
    BackgroundTasks.show()
    tap(last("dialog"), "Resume")
    TestRunner:assertEqual(calls.resume, 1, "Resume reaches the engine's own resume")
    XrayAuto.setAwaitingNetwork(false)
    AskGPT:_syncXrayBuildTask()
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "running", "released: it runs")

    -- it ends well: the task is handed the X-Ray, and View opens it as that book's
    local ended = XrayAuto.ladderBuild()
    XrayAuto.endLadderBuild()
    AskGPT:_tellXrayBuildReady(ended, FILE)
    AskGPT:_syncXrayBuildTask()
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "ready", "a finished build stays, ready")
    TestRunner:assertEqual(last("toast").text, "Your X-Ray is ready (Background tasks).", "told by the X-Ray's row")
    BackgroundTasks.show()
    tap(last("dialog"), "View")
    local info = calls.viewer[1]
    TestRunner:assertTrue(info ~= nil and info.key == "_xray_cache" and info.data == live_xray and info.file == FILE,
        "View opens the book's live X-Ray")
    TestRunner:assertEqual(tostring(info.book_title) .. " / " .. tostring(info.book_author), "A Quiet Shore / N. Adler, R. Voss",
        "under the book's own names")
    TestRunner:assertFalse(BackgroundTasks.any(), "and the row is gone")

    -- a new build takes the place of a finished one that was never opened
    XrayAuto.beginLadderBuild(FILE, { 0.2 }, {}, {})
    AskGPT:_syncXrayBuildTask()
    ended = XrayAuto.ladderBuild()
    XrayAuto.endLadderBuild()
    AskGPT:_tellXrayBuildReady(ended, FILE)
    XrayAuto.beginLadderBuild(FILE, { 0.4 }, {}, {})
    AskGPT:_syncXrayBuildTask()
    TestRunner:assertEqual(#BackgroundTasks.rows(), 1, "one row for the book")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "running", "the build on its way")

    -- cancelled, stopped or its book closed: the row leaves with the build
    XrayAuto.endLadderBuild()
    AskGPT:_syncXrayBuildTask()
    TestRunner:assertFalse(BackgroundTasks.any(), "a build that ended with nothing to open leaves no row")

    -- The single update of "Update in background": the same kind of row, from
    -- the record main.lua keeps of it (self._xray_bg_update)
    reader._cancelXrayBackgroundUpdate = function() calls.cancel_update = (calls.cancel_update or 0) + 1 end
    reader._resumeSleptXrayUpdate = function() calls.resume_update = (calls.resume_update or 0) + 1 end
    local toasts = count("toast")
    local record = { file = FILE, started_at = os.time(), phase = "Updating X-Ray in background (20% → 40%)…" }
    AskGPT._xray_bg_update = record
    XrayAuto.beginFlight(FILE)
    AskGPT:_syncXrayBuildTask()
    TestRunner:assertEqual(#BackgroundTasks.rows(), 1, "the update is a row")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].text .. " / " .. BackgroundTasks.rows()[1].state,
        "X-Ray: A Quiet Shore / running", "named by its book, on its way")
    TestRunner:assertEqual(count("toast"), toasts, "without a word of the list's (the update says its own line)")
    BackgroundTasks.show()
    tap(last("dialog"), "X-Ray: A Quiet Shore")
    TestRunner:assertTrue(last("dialog").title:find("Updating X-Ray in background (20% → 40%)…", 1, true) ~= nil,
        "its name shows the task's page with the update's line (it has no window)")
    TestRunner:assertEqual(calls.window, 1, "never the build's window")
    tap(last("dialog"), "Stop")
    TestRunner:assertTrue(last("confirm").text:find("^Stop building this X%-Ray%?") ~= nil, "Stop asks first")
    last("confirm").ok_callback()
    TestRunner:assertEqual(calls.cancel_update, 1, "and reaches the update's own cancel")
    TestRunner:assertFalse(BackgroundTasks.any(), "a stopped update leaves the list")
    XrayAuto.cancelInFlight()
    XrayAuto.consumeOutcomeFlags()
    AskGPT:_syncXrayBuildTask()
    TestRunner:assertTrue(AskGPT._xray_bg_update == nil, "and its record is dropped once nothing runs or waits")

    -- a sleep stops it: it waits from the kill on, before its callback has
    -- named the re-run, and Resume reaches the one function the reconnect calls
    record = { file = FILE, started_at = os.time(), phase = "Updating X-Ray in background (20% → 40%)…" }
    AskGPT._xray_bg_update = record
    XrayAuto.beginFlight(FILE)
    XrayAuto.registerCancel(function() end)
    AskGPT:_syncXrayBuildTask()
    record.killed_for_sleep = true            -- onSuspend's mark
    TestRunner:assertTrue(XrayAuto.cancelForSleep(), "the sleep kills the request")
    AskGPT:_syncXrayBuildTask()
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "waiting", "killed by the sleep: it waits")
    record.killed_for_sleep = nil             -- the callback: was_slept
    AskGPT._xray_update_after_sleep = FILE
    XrayAuto.consumeOutcomeFlags()
    AskGPT:_syncXrayBuildTask()
    TestRunner:assertEqual(BackgroundTasks.rows()[1].text, "Waiting for Wi-Fi: A Quiet Shore", "and still waits for the reconnect")
    BackgroundTasks.show()
    tap(last("dialog"), "Resume")
    TestRunner:assertEqual(calls.resume_update, 1, "Resume reaches the update's own re-run")
    -- the re-run: the same row, on its way again
    AskGPT._xray_update_after_sleep = nil
    XrayAuto.beginFlight(FILE)
    AskGPT:_syncXrayBuildTask()
    TestRunner:assertEqual(#BackgroundTasks.rows(), 1, "the re-run keeps its row")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "running", "on its way again")
    -- it ends well: told through the task, View opens the X-Ray
    XrayAuto.endFlight()
    AskGPT:_tellXrayBuildReady(record, FILE)
    AskGPT:_syncXrayBuildTask()
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "ready", "a finished update stays, ready")
    TestRunner:assertTrue(AskGPT._xray_bg_update == nil, "its record is over")
    BackgroundTasks.show()
    tap(last("dialog"), "View")
    TestRunner:assertTrue(calls.viewer[2] ~= nil and calls.viewer[2].file == FILE, "View opens the book's X-Ray")
    TestRunner:assertFalse(BackgroundTasks.any(), "and the row is gone")
    -- a re-run that starts nothing (Wi-Fi off again, nothing left to update)
    record = { file = FILE, started_at = os.time() }
    AskGPT._xray_bg_update = record
    AskGPT._xray_update_after_sleep = FILE
    AskGPT:_syncXrayBuildTask()
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "waiting", "a waiting update")
    AskGPT._xray_update_after_sleep = nil     -- consumed by the re-run, which returned early
    AskGPT:_syncXrayBuildTask()
    TestRunner:assertFalse(BackgroundTasks.any(), "a re-run that starts nothing takes its row with it")

    BackgroundTasks.pluginInstance = function() return plugin end
    package.loaded["koassistant.artifacts.action_cache"] = saved_cache
    package.loaded["koassistant.xray.xray_auto"] = nil
end)

TestRunner:test("the hand-off runs: an update a sleep stopped is sent again as the run the reader allowed", function()
    fresh()
    package.loaded["koassistant.xray.xray_auto"] = nil
    local XrayAuto = require("koassistant.xray.xray_auto")
    local FILE = "/books/a.epub"
    -- the re-run as main.lua has it, on a plugin that records what it sends
    local AskGPT = assert(load("local AskGPT = {}\n" .. mainFunctionWhole("_resumeSleptXrayUpdate") .. "\nreturn AskGPT"))()
    local sent, synced = {}, 0
    AskGPT.ui = { document = { file = FILE } }
    AskGPT._fireXrayAutoUpdate = function(_self, opts) sent[#sent + 1] = opts end
    AskGPT._scheduleXrayBuildTask = function() synced = synced + 1 end

    AskGPT:_resumeSleptXrayUpdate()
    TestRunner:assertEqual(#sent, 0, "nothing waits: nothing is sent")

    AskGPT._xray_bg_update = { file = FILE, data_once = { "book_text" }, book_info = false }
    AskGPT._xray_update_after_sleep = FILE
    AskGPT._xray_update_after_sleep_variant = { provider = "other" }
    XrayAuto.beginFlight(FILE)
    AskGPT:_resumeSleptXrayUpdate()
    TestRunner:assertEqual(#sent, 0, "something is on its way: not now")
    TestRunner:assertEqual(AskGPT._xray_update_after_sleep, FILE, "and the wait is kept")
    XrayAuto.endFlight()

    AskGPT:_resumeSleptXrayUpdate()
    TestRunner:assertEqual(#sent, 1, "sent again")
    TestRunner:assertTrue(sent[1].manual == true, "as the reader's own run")
    TestRunner:assertEqual(sent[1].run_variant.provider, "other", "with the run option it had")
    TestRunner:assertEqual(sent[1].data_once[1], "book_text", "and with what the reader allowed this run once")
    TestRunner:assertEqual(sent[1].book_info, false, "and with its chat window's Send book information off (B1003)")
    TestRunner:assertTrue(sent[1].data_asked == nil,
        "not marked as asked: were the allowance no longer enough, the send asks")
    TestRunner:assertTrue(AskGPT._xray_update_after_sleep == nil and AskGPT._xray_update_after_sleep_variant == nil,
        "the wait is consumed")
    TestRunner:assertEqual(synced, 1, "and the list is told to look again")
    AskGPT:_resumeSleptXrayUpdate()
    TestRunner:assertEqual(#sent, 1, "one send for one wait")

    -- another book's record is not this run's allowance
    AskGPT._xray_bg_update = { file = "/books/b.epub", data_once = { "book_text" }, book_info = true }
    AskGPT._xray_update_after_sleep = FILE
    AskGPT:_resumeSleptXrayUpdate()
    TestRunner:assertTrue(sent[2] ~= nil and sent[2].data_once == nil, "another book's allowance is never carried")
    TestRunner:assertTrue(sent[2].book_info == nil, "nor its window's switch")

    -- the send keeps the allowance on the run's record (source: the function is the request itself)
    local fire = mainFunction("_fireXrayAutoUpdate")
    local kept = fire:find("run.data_once, run.book_info = opts.data_once, opts.book_info", 1, true)
    TestRunner:assertTrue(kept ~= nil and kept < fire:find("XrayAuto.beginFlight(file)", 1, true),
        "the record takes the run's allowance before the request starts")
    package.loaded["koassistant.xray.xray_auto"] = nil
end)

TestRunner:test("the hand-off runs: a deleted X-Ray's unopened row leaves the list", function()
    fresh()
    local FILE, OTHER = "/books/a.epub", "/books/b.epub"
    local function finished(file)
        local task = BackgroundTasks.add({ kind = "xray", key = file, title = file, own_engine = true, quiet = true })
        task:ready({ view = function() end })
    end
    finished(FILE)
    finished(OTHER)
    -- the delete's own lines, cut from the source and run on that book
    local body = source("koassistant/artifacts/action_cache.lua")
        :match("\nfunction ActionCache%.deleteXray%(document_path, opts%)\n(.-)\nend\n")
    TestRunner:assertTrue(body ~= nil, "the delete found")
    local tail = body:match("\n(    local ok_bt, BackgroundTasks = pcall%(require, \"koassistant%.ui%.background_tasks\"%).-\n    end)\n")
    TestRunner:assertTrue(tail ~= nil, "its lines for the list found")
    assert(load("local document_path = ...\n" .. tail))(FILE)
    TestRunner:assertEqual(#BackgroundTasks.rows(), 1, "the deleted X-Ray's row is gone")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].task.key, OTHER, "another book's X-Ray still waits")
end)

TestRunner:test("the X-Ray popup's row for an update on its way names it as the reader's own, and cancels it as the list's Stop does", function()
    local main = source("main.lua")
    -- Every unattended run is a build: a request in flight with no build is
    -- the update the reader sent behind the page, never an automatic one
    local flights = 0
    for _hit in main:gmatch("XrayAuto%.beginFlight%(") do flights = flights + 1 end
    TestRunner:assertEqual(flights, 2, "two runs can be in flight: a build's step and the reader's update")
    TestRunner:assertTrue(mainFunction("_fireXrayAutoUpdate"):find(
        "if not manual then return self:_fireXrayAutoCheckpoints(opts) end", 1, true) ~= nil,
        "the single update is the reader's alone")
    -- (the row is built once for the popup and the X-Ray browser's menu:
    -- koassistant/xray/xray_rows.lua buildRows)
    local row = source("koassistant/xray/xray_rows.lua"):match(
        'out%.updating = row%(_%("Updating X%-Ray in the background… %(tap to cancel%)"%), function%(%)\n(.-)\n        end%)')
    TestRunner:assertTrue(row ~= nil, "the row says what runs")
    TestRunner:assertTrue(row:find("plugin:_cancelXrayBackgroundUpdate()", 1, true) ~= nil,
        "and a tap cancels through the one function the list's Stop calls")
    TestRunner:assertTrue(main:find('_("Auto-update in progress… (tap to cancel)")', 1, true) == nil,
        "no row calls the reader's update automatic")
end)

suite("A saved answer (the third kind) and the request that carries its offer")

local BOOK = "/books/a.epub"
local LONG_BOOK = "Morning came grey over Harrowgate, and Mira Tolland was already awake"

-- A request's offer as the action runner makes it, and the controls a waiting
-- window hands over with its button
local function offered(extra)
    local spec = { kind = "artifact", title = "A Quiet Shore", name = "Recap",
        key = BackgroundTasks.artifactKey(BOOK, "recap"), calls = { resend = 0 } }
    spec.resend = function() spec.calls.resend = spec.calls.resend + 1 end
    for k, v in pairs(extra or {}) do spec[k] = v end
    return spec, BackgroundTasks.offer(spec)
end
local function window()
    local w = { stops = 0, sleeps = 0, closes = 0 }
    w.controls = {
        stop = function() w.stops = w.stops + 1 end,
        sleep = function()
            w.sleeps = w.sleeps + 1
            return true
        end,
        close = function() w.closes = w.closes + 1 end,
        anchor = function() return "the button's place" end,
    }
    return w
end

TestRunner:test("a saved answer speaks in its action's name: the line, the row, the question, the notice", function()
    fresh()
    local _spec, offer = offered()
    local w = window()
    local task = offer:send(w.controls)
    TestRunner:assertEqual(last("toast").text, "You will be told when Recap is ready.", "the line at the tap")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].text, "Recap: A Quiet Shore", "the row: the action, then the book")
    task:ready({ view = function() end })
    local ask = last("confirm")
    TestRunner:assertEqual(ask.text, "Recap is ready:\n\nA Quiet Shore", "the question names both")
    TestRunner:assertEqual(ask.ok_text .. "," .. ask.cancel_text, "View,Later", "the same two answers")
    fresh()
    features.background_ready_artifact = "notify"
    local _spec2, offer2 = offered()
    offer2:send(window().controls):ready({ view = function() end })
    TestRunner:assertEqual(last("toast").text, "Recap is ready (Background tasks).", "one line where the row says Notify")
    TestRunner:assertEqual(count("confirm"), 0, "and no question")
    TestRunner:assertEqual(BackgroundTasks.way("artifact", {}), "ask", "unset, the kind asks")
end)

TestRunner:test("a long action name and a long book share one row's room; a stopped run is named by its action", function()
    fresh()
    local widest = #"Picture: " + BackgroundTasks.ROW_TITLE_BYTES + #"…"
    local _spec, offer = offered({ name = "Analyze My Highlights and Notes", title = LONG_BOOK })
    local task = offer:send(window().controls)
    local row = BackgroundTasks.rows()[1].text
    TestRunner:assertEqual(row, "Analyze My…: Morning came grey…", "both cut on a word")
    TestRunner:assertTrue(#row <= widest, "no wider than a picture's row (" .. #row .. " of " .. widest .. " bytes)")
    TestRunner:assertEqual(last("toast").text, "You will be told when Analyze My… is ready.", "the line names it short too")
    BackgroundTasks.onSuspend()
    local waiting = BackgroundTasks.rows()[1].text
    TestRunner:assertEqual(waiting, "Waiting for Wi-Fi: Analyze My…", "the state, then the action")
    TestRunner:assertTrue(#waiting <= widest, "no wider (" .. #waiting .. " of " .. widest .. " bytes)")
    task.state = "paused"
    local paused = BackgroundTasks.rows()[1].text
    TestRunner:assertEqual(paused, "Stopped by sleep: Analyze My…", "and for a run that waits for Resume")
    TestRunner:assertTrue(#paused <= widest, "no wider either")
    -- a short name leaves the book its room
    fresh()
    local _spec2, offer2 = offered({ title = LONG_BOOK })
    offer2:send(window().controls)
    local short = BackgroundTasks.rows()[1].text
    TestRunner:assertEqual(short, "Recap: Morning came grey over…", "a short name, more of the book")
    TestRunner:assertTrue(#short <= widest, "within the same room")
end)

TestRunner:test("a quiz is started, not viewed: the question's yes and the row's button say Start", function()
    fresh()
    local _spec, offer = offered({ name = "Quiz", view_text = "Start", key = BackgroundTasks.artifactKey(BOOK, "quiz") })
    local task = offer:send(window().controls)
    TestRunner:assertEqual(BackgroundTasks.rows()[1].verb, "Stop", "on its way: Stop, as every run")
    task:ready({ view = function() end })
    TestRunner:assertEqual(last("confirm").ok_text, "Start", "the question")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].verb, "Start", "the row")
end)

TestRunner:test("the offer rides a request's config as a function, and only an offer is read from it", function()
    fresh()
    local _spec, offer = offered()
    local config = { _background = offer:carrier() }
    TestRunner:assertTrue(BackgroundTasks.offerOf(config) == offer, "found again")
    TestRunner:assertTrue(type(config._background) == "function", "a function: a table would be copied on the way")
    TestRunner:assertEqual(BackgroundTasks.offerOf({}), nil, "a request with none")
    TestRunner:assertEqual(BackgroundTasks.offerOf(nil), nil, "no config")
    TestRunner:assertEqual(BackgroundTasks.offerOf({ _background = {} }), nil, "a table is no offer")
    TestRunner:assertEqual(BackgroundTasks.offerOf({ _background = function() return {} end }), nil,
        "nor is a function that returns something else")
end)

TestRunner:test("the window's button sends the run away: the task first, then the window closes", function()
    fresh()
    local spec, offer = offered()
    local w = window()
    TestRunner:assertTrue(offer:open(), "a window of this run shows the button")
    TestRunner:assertFalse(offer:away(), "the run is in its window")
    local button = offer:button(w.controls)
    TestRunner:assertEqual(button.text .. "," .. button.id, "Background,background", "THE button")
    button.hold_callback()
    TestRunner:assertEqual(popups[1].title, "When an artifact is ready", "a long-press shows the kind's two ways")
    TestRunner:assertEqual(popups[1].anchor, w.controls.anchor, "hanging from the button")
    button.callback()
    TestRunner:assertEqual(#BackgroundTasks.rows(), 1, "in the list")
    TestRunner:assertEqual(w.closes, 1, "the window is taken away")
    TestRunner:assertEqual(w.stops, 0, "and nothing is stopped")
    TestRunner:assertTrue(offer:away(), "the run is away")
    TestRunner:assertFalse(offer:open(), "a later window of the run shows no button")
    button.callback()
    TestRunner:assertEqual(#BackgroundTasks.rows(), 1, "a second tap adds nothing")
    TestRunner:assertEqual(w.closes, 1, "and closes nothing twice")
    TestRunner:assertEqual(spec.calls.resend, 0, "nothing is sent again by the tap")
end)

TestRunner:test("a run with something left to ask asks it before it leaves", function()
    fresh()
    local _spec, offer = offered()
    local w, leave = window(), nil
    offer.ask_first = function(go) leave = go end
    TestRunner:assertEqual(offer:send(w.controls), nil, "it waits for the answer")
    TestRunner:assertEqual(w.closes, 0)
    TestRunner:assertFalse(offer:away())
    TestRunner:assertFalse(BackgroundTasks.any(), "and stands in no list yet")
    offer.ask_first = nil  -- (its maker's, once it is answered)
    leave()
    TestRunner:assertTrue(offer:away())
    TestRunner:assertEqual(w.closes, 1)
    leave()
    TestRunner:assertEqual(#BackgroundTasks.rows(), 1, "once")

    -- the run ended while the question stood
    fresh()
    local _spec2, ended = offered()
    ended.ask_first = function(go) leave = go end
    ended:send(window().controls)
    ended:finish({ view = function() end })
    leave()
    TestRunner:assertFalse(BackgroundTasks.any(), "nothing is left to send away")
end)

TestRunner:test("with no room in the list the run stays in its window", function()
    fresh()
    fill()
    local _spec, offer = offered()
    local w = window()
    TestRunner:assertEqual(offer:send(w.controls), nil, "no task")
    TestRunner:assertEqual(w.closes, 0, "the window stays")
    TestRunner:assertTrue(offer:open(), "and keeps its button")
    TestRunner:assertEqual(last("message").text,
        "4 tasks are already running in the background, so this one stays in its window.", "said to the reader")
    TestRunner:assertFalse(offer:finish({ view = function() end }), "its end is the window's own")
end)

TestRunner:test("a run that ends in its window is its caller's to end, and offers nothing after", function()
    fresh()
    local _spec, offer = offered()
    TestRunner:assertFalse(offer:finish({ view = function() end }), "not sent away: the caller shows the answer")
    TestRunner:assertEqual(#shown, 0, "nothing is said here")
    TestRunner:assertFalse(offer:open(), "a run that ended has no button")
    TestRunner:assertEqual(offer:send(window().controls), nil, "and cannot be sent away")
    TestRunner:assertFalse(BackgroundTasks.any(), "nothing joined the list")
end)

TestRunner:test("sent away and saved: the reader is told through the task, and View opens the result", function()
    fresh()
    local _spec, offer = offered()
    offer:send(window().controls)
    local viewed = 0
    TestRunner:assertTrue(offer:finish({ view = function() viewed = viewed + 1 end }), "the run was away")
    local row = BackgroundTasks.rows()[1]
    TestRunner:assertEqual(row.state .. "," .. row.verb, "ready,View", "ready, in the list")
    TestRunner:assertEqual(row.task.key, BackgroundTasks.artifactKey(BOOK, "recap"), "named by its place")
    local ask = last("confirm")
    TestRunner:assertEqual(ask.text, "Recap is ready:\n\nA Quiet Shore", "the question")
    ask.ok_callback()
    TestRunner:assertEqual(viewed, 1, "View opens it")
    TestRunner:assertFalse(BackgroundTasks.any(), "and the row leaves")
    TestRunner:assertFalse(offer:away(), "the offer holds no task after the end")
end)

TestRunner:test("sent away and failed: the row leaves and one message names the run before the reason", function()
    fresh()
    local _spec, offer = offered()
    offer:send(window().controls)
    TestRunner:assertTrue(offer:finish({ message = "Rate limit reached." }), "the run was away")
    TestRunner:assertFalse(BackgroundTasks.any(), "the row leaves")
    local said = last("message")
    TestRunner:assertEqual(said.text,
        "Recap (A Quiet Shore), made in the background, could not be finished.\n\nRate limit reached.", "what and why")
    TestRunner:assertTrue(said.flush_events_on_show == true, "a page turn on its way does not dismiss it unread")
    TestRunner:assertEqual(count("confirm"), 0, "no question")
end)

TestRunner:test("sent away and stopped from the list: the window's own Stop, and nothing more is said", function()
    fresh()
    local _spec, offer = offered()
    local w = window()
    offer:send(w.controls)
    BackgroundTasks.show()
    tap(last("dialog"), "Stop")
    TestRunner:assertEqual(last("confirm").text,
        "Stop making this?\n\nRecap: A Quiet Shore\n\nThe provider may still charge for it.", "asked first, by name")
    last("confirm").ok_callback()
    TestRunner:assertEqual(w.stops, 1, "the request is stopped as its window's Stop does")
    TestRunner:assertFalse(BackgroundTasks.any(), "the row left")
    local before = #shown
    -- the stopped request then ends, as a cancelled request does
    TestRunner:assertTrue(offer:finish({}), "the end of a run that was away")
    TestRunner:assertEqual(#shown, before, "says nothing: the reader stopped it")
end)

TestRunner:test("a request that starts while the run is away hands the task its own Stop and its own sleep rule", function()
    fresh()
    local spec, offer = offered()
    local first, second = window(), window()
    offer:send(first.controls)
    BackgroundTasks.onSuspend()
    TestRunner:assertEqual(first.sleeps, 1, "the sleep stops the first request")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "waiting", "the run waits for Wi-Fi")
    BackgroundTasks.onNetworkConnected()
    table.remove(queue, 1).fn()
    TestRunner:assertEqual(spec.calls.resend, 1, "Wi-Fi back: the run's request is sent again, once")
    -- the new request has no window: it finds the run away and hands over
    TestRunner:assertTrue(offer:away(), "still away")
    offer:attach(second.controls)
    TestRunner:assertEqual(second.closes, 0, "it has no window to close")
    BackgroundTasks.onSuspend()
    TestRunner:assertEqual(first.sleeps .. "," .. second.sleeps, "1,1", "the next sleep stops the request now on the wire")
    -- (a run a sleep stopped has Resume on its row; Stop is on its page. Its
    -- second stop: it is not sent again by itself, so no row says it waits)
    BackgroundTasks.show()
    tap(last("dialog"), "Stopped by sleep: Recap")
    tap(last("dialog"), "Stop")
    last("confirm").ok_callback()
    TestRunner:assertEqual(first.stops .. "," .. second.stops, "0,1", "and Stop reaches it, never the dead one")
end)

TestRunner:test("started in the background: the run leaves as its first request goes out, once", function()
    fresh()
    local spec, offer = offered({ start_away = true })
    TestRunner:assertFalse(offer:away(), "not before its request: its questions come first")
    TestRunner:assertFalse(BackgroundTasks.any(), "nothing is in the list yet")
    offer:begin()
    TestRunner:assertTrue(offer:away(), "away as the request goes out, so no window of it is shown")
    TestRunner:assertFalse(offer:open(), "nor a Background button")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].text, "Recap: A Quiet Shore", "in the list")
    TestRunner:assertEqual(last("toast").text, "You will be told when Recap is ready.", "the same line as at the window's button")
    -- the request hands over its Stop and its sleep rule, as one sent again does
    local w = window()
    offer:attach(w.controls)
    BackgroundTasks.onSuspend()
    TestRunner:assertEqual(w.sleeps, 1, "a sleep stops it")
    BackgroundTasks.onNetworkConnected()
    table.remove(queue, 1).fn()
    TestRunner:assertEqual(spec.calls.resend, 1, "Wi-Fi back: sent again, once")
    -- (a request sent again begins too)
    offer:begin()
    TestRunner:assertEqual(#BackgroundTasks.rows(), 1, "which adds no second row")
    TestRunner:assertEqual(count("toast"), 1, "and says nothing twice")
    TestRunner:assertTrue(offer:finish({ view = function() end }), "its end is told through the task")
    TestRunner:assertEqual(last("confirm").text, "Recap is ready:\n\nA Quiet Shore", "with the question")
    -- a run nobody started in the background stays in its window
    fresh()
    local _spec2, plain = offered()
    plain:begin()
    TestRunner:assertFalse(plain:away(), "begin does nothing for it")
    TestRunner:assertTrue(plain:open(), "its window shows the button")
    TestRunner:assertEqual(#shown, 0, "and nothing is said")
end)

TestRunner:test("started in the background when the last place was taken meanwhile: it waits in its window, which keeps the button", function()
    fresh()
    local newest = fill()
    local _spec2, offer = offered({ start_away = true })
    offer:begin()
    TestRunner:assertFalse(offer:away(), "no room")
    TestRunner:assertEqual(last("message").text,
        "4 tasks are already running in the background, so this one stays in its window.", "said")
    TestRunner:assertTrue(offer:open(), "its window has the Background button")
    newest:leave()
    offer:begin()
    TestRunner:assertFalse(offer:away(), "a request sent again does not try by itself")
    offer:button(window().controls).callback()
    TestRunner:assertTrue(offer:away(), "the reader's tap does, once there is room")
end)

TestRunner:test("stopped in the list before its request went out: that request stops too", function()
    fresh()
    local _spec, offer = offered({ start_away = true })
    offer:begin()
    BackgroundTasks.show()
    tap(last("dialog"), "Stop")
    last("confirm").ok_callback()
    TestRunner:assertFalse(BackgroundTasks.any(), "the row left")
    -- the request goes out all the same (a retry's wait, the network) and hands over its Stop
    local w = window()
    offer:attach(w.controls)
    TestRunner:assertEqual(w.stops, 0, "not from inside the request's own start")
    ticks[1]()
    TestRunner:assertEqual(w.stops, 1, "it is stopped, not paid for with nobody told")
    TestRunner:assertTrue(offer:finish({}), "and its end is the end of a run that was away")
    TestRunner:assertFalse(BackgroundTasks.any(), "nothing comes back")
end)

TestRunner:test("the same result is not made twice at once: a run on its way is known by its place", function()
    fresh()
    local key = BackgroundTasks.artifactKey(BOOK, "recap")
    TestRunner:assertEqual(key, BOOK .. "\0" .. "recap", "a place: the book and the name the result is saved under")
    TestRunner:assertEqual(BackgroundTasks.artifactKey(BOOK, nil), nil, "no name, no place")
    TestRunner:assertEqual(BackgroundTasks.artifactKey(nil, "recap"), nil, "no book, no place")
    TestRunner:assertFalse(BackgroundTasks.onItsWay("artifact", key), "nothing runs yet")
    local _spec, offer = offered()
    TestRunner:assertFalse(BackgroundTasks.onItsWay("artifact", key), "a run in its window is not in the list")
    offer:send(window().controls)
    TestRunner:assertTrue(BackgroundTasks.onItsWay("artifact", key), "sent away: on its way")
    TestRunner:assertFalse(BackgroundTasks.onItsWay("artifact", BackgroundTasks.artifactKey(BOOK, "quiz")), "another result of the book")
    TestRunner:assertFalse(BackgroundTasks.onItsWay("artifact", BackgroundTasks.artifactKey("/books/b.epub", "recap")), "another book")
    TestRunner:assertFalse(BackgroundTasks.onItsWay("xray", key), "another kind")
    TestRunner:assertFalse(BackgroundTasks.onItsWay("artifact", nil), "no place asked")
    BackgroundTasks.onSuspend()
    TestRunner:assertTrue(BackgroundTasks.onItsWay("artifact", key), "a run a sleep stopped is still on its way")
    features.background_ready_artifact = "notify"
    offer:finish({ view = function() end })
    TestRunner:assertFalse(BackgroundTasks.onItsWay("artifact", key), "a finished one is not")
    -- a build with an engine of its own is that engine's to guard
    fresh()
    build()
    TestRunner:assertFalse(BackgroundTasks.onItsWay("xray", "/books/a.epub"), "an engine's run is not counted here")
end)

TestRunner:test("a finished result that was not opened gives its row to a new run of the same place", function()
    fresh()
    features.background_ready_artifact = "notify"
    local _one, first = offered()
    first:send(window().controls)
    first:finish({ view = function() end })
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "ready", "the first result waits in the list")
    local _two, second = offered()
    second:send(window().controls)
    local rows = BackgroundTasks.rows()
    TestRunner:assertEqual(#rows, 1, "one row for the place")
    TestRunner:assertEqual(rows[1].state, "running", "the new run's")
end)

TestRunner:test("a book's close stops the runs that end with it, says so once, and leaves every other run", function()
    fresh()
    local wx, wa, wo = window(), window(), window()
    local _x, xray = offered({ kind = "xray", name = false, key = BOOK, book = BOOK, ends_with_book = true })
    xray:send(wx.controls)
    local _a, recap = offered({ book = BOOK })
    recap:send(wa.controls)
    local _o, other = offered({ kind = "xray", name = false, title = "The Salt Road", key = "/books/b.epub",
        book = "/books/b.epub", ends_with_book = true })
    other:send(wo.controls)
    shown = {}
    BackgroundTasks.bookClosed(BOOK)
    TestRunner:assertEqual(wx.stops, 1, "the book's X-Ray is stopped, as its Stop does")
    TestRunner:assertEqual(wa.stops, 0, "a saved answer of the book goes on: it is saved by the book's place")
    TestRunner:assertEqual(wo.stops, 0, "another book's X-Ray goes on")
    local texts = {}
    for _idx, row in ipairs(BackgroundTasks.rows()) do texts[#texts + 1] = row.text end
    TestRunner:assertEqual(table.concat(texts, " / "), "Recap: A Quiet Shore / X-Ray: The Salt Road", "what is left")
    -- the line is said once the close is over (a toast shown from inside
    -- the close spends its seconds before the screen is drawn again)
    TestRunner:assertEqual(count("toast"), 0, "nothing is shown from inside the close")
    TestRunner:assertEqual(#ticks, 1, "the line waits for the next turn of the app's loop")
    ticks[1]()
    TestRunner:assertEqual(count("toast"), 1, "one line")
    TestRunner:assertEqual(last("toast").text, "X-Ray stopped: its book was closed.", "that says what happened")
    -- its request then ends as a stopped one: nothing more
    local before = #shown
    TestRunner:assertTrue(xray:finish({}), "the end of a run that was away")
    TestRunner:assertEqual(#shown, before, "nothing more is said")
    -- a finished X-Ray stays in the list across its book's close
    fresh()
    features.background_ready_xray = "notify"
    local _d, done = offered({ kind = "xray", name = false, key = BOOK, book = BOOK, ends_with_book = true })
    done:send(window().controls)
    done:finish({ view = function() end })
    shown = {}
    BackgroundTasks.bookClosed(BOOK)
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "ready", "what is ready stays")
    TestRunner:assertEqual(#shown, 0, "and nothing is said")
    BackgroundTasks.bookClosed(nil)
    TestRunner:assertEqual(#BackgroundTasks.rows(), 1, "no book named, nothing done")
end)

TestRunner:test("an X-Ray sent away from its stream window has the X-Ray's own words for a failure and a second sleep", function()
    fresh()
    TestRunner:assertEqual(BackgroundTasks.failureText("xray", "A Quiet Shore", "The answer was cut off."),
        "The X-Ray built in the background (A Quiet Shore) could not be finished.\n\nThe answer was cut off.", "a failure")
    local _x, xray = offered({ kind = "xray", name = false, key = BOOK, book = BOOK, ends_with_book = true })
    local task = xray:send(window().controls)
    TestRunner:assertEqual(last("toast").text, "You will be told when the X-Ray is ready.", "the line at the tap")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].text, "X-Ray: A Quiet Shore", "the X-Ray's row")
    task.sleeps = BackgroundTasks.MAX_SLEEP_STOPS
    task.state = "waiting"
    BackgroundTasks.onNetworkConnected()
    table.remove(queue, 1).fn()
    TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "paused", "stopped twice by a sleep, it waits for Resume")
    TestRunner:assertTrue(last("message").text:find("The X-Ray built in the background (A Quiet Shore) was stopped by the device's sleep more than once.", 1, true) == 1,
        "and the reader is told so")
end)

TestRunner:test("a completion is marked as one that only shows the answer, and no other counts", function()
    local shows = function() end
    local chain = function() end
    TestRunner:assertFalse(BackgroundTasks.onlyShows(shows), "unmarked at first")
    TestRunner:assertTrue(BackgroundTasks.markOnlyShows(shows) == shows, "the mark hands the function back")
    TestRunner:assertTrue(BackgroundTasks.onlyShows(shows), "marked")
    TestRunner:assertFalse(BackgroundTasks.onlyShows(chain), "another completion is not")
    TestRunner:assertFalse(BackgroundTasks.onlyShows(nil), "nor is none")
    TestRunner:assertEqual(BackgroundTasks.markOnlyShows(nil), nil, "marking nothing does nothing")
end)

suite("The hand-off runs: the action runner's offer, the window, the list, View")

-- Modules the action runner's lines load while this file's stand-ins are in
-- place: what was loaded before is put back at the file's end
local RUNNER_MODULES = {
    "koassistant.artifacts.action_cache", "koassistant.core.config_helper",
    "koassistant.request.scope_resolver", "koassistant.api.response_parser",
}
local runner_saved = {}
for _idx, k in ipairs(RUNNER_MODULES) do runner_saved[k] = package.loaded[k] end
-- The cache of saved answers, as much of it as these lines ask: the two names
-- a summary and an analysis are saved under (read from the module's own
-- source), and readers a test fills
local cache_source
local function cacheKeyName(constant)
    cache_source = cache_source or source("koassistant/artifacts/action_cache.lua")
    return assert(cache_source:match("\nActionCache%." .. constant .. ' = "([^"]+)"\n'), constant)
end
local CacheStandIn = {
    ANALYZE_CACHE_KEY = cacheKeyName("ANALYZE_CACHE_KEY"), SUMMARY_CACHE_KEY = cacheKeyName("SUMMARY_CACHE_KEY"),
    get = function() return nil end, getXrayCache = function() return nil end,
    getAnalyzeCache = function() return nil end, getSummaryCache = function() return nil end,
}
package.loaded["koassistant.artifacts.action_cache"] = CacheStandIn

-- The action runner's own lines for a run that can leave its window, cut from
-- dialogs.lua and loaded on the list module this file drives
local runner_lines
local function runnerLines()
    if runner_lines then return runner_lines end
    local src = source("koassistant/ui/dialogs.lua")
    local from = assert(src:find("\nlocal function isUserCancel(err)", 1, true), "the block's first function")
    local to = assert(src:find("\n-- Forward declaration (assigned as function expression below)\nlocal handlePredefinedPrompt\n",
        from, true), "the block's end")
    local chunk = table.concat({
        'local _ = function(s) return s end',
        'local T = require("ffi/util").template',
        'local UIManager = require("ui/uimanager")',
        'local InfoMessage = require("ui/widget/infomessage")',
        'local ScopeResolver = require("koassistant.request.scope_resolver")',
        'local Constants = require("koassistant.core.constants")',
        src:sub(from, to),
        'return { offerBackground = offerBackground, sameResultOnItsWay = sameResultOnItsWay,',
        '    savedResultPlace = savedResultPlace, notSavedReason = notSavedReason, runIsAway = runIsAway,',
        '    holdResults = holdResults }',
    }, "\n")
    runner_lines = assert(load(chunk, "=dialogs.lua, the offer's lines"))()
    return runner_lines
end

local RECAP = { id = "recap", text = "Recap", use_response_caching = true }
local ANSWER = { getMessages = function() return { { role = "assistant", content = "What happened so far." } } end }

-- A run as the action runner starts it: the caller's completion (one that only
-- shows the answer), the request's config, and the completion that stands
-- before the caller's
local function started(action, extra)
    local R = runnerLines()
    local r = { action = action or RECAP, calls = {}, temp_config = { features = {} }, features = {},
        message_data = { book_metadata = { title = "A Quiet Shore", author = "Ada Venn" } } }
    r.shows = BackgroundTasks.markOnlyShows(function(history, config_or_err)
        r.calls[#r.calls + 1] = { history = history, rest = config_or_err }
    end)
    for k, v in pairs(extra or {}) do r[k] = v end
    local saves = r.action.use_response_caching and BOOK or nil
    r.completion = R.offerBackground(r.shows, r.temp_config, r.action, r.features, BOOK, saves, r.message_data, nil)
    return r
end
-- The request on its way to a window: the router's own copy of its config
local function atTheWindow(r)
    local merged = require("koassistant.core.config_helper"):mergeWithDefaults(r.temp_config, "custom_test")
    return BackgroundTasks.offerOf(merged)
end

TestRunner:test("what a run's answer is to be saved as, for a sync to leave alone: every name it is written under, and no more", function()
    local R, held = runnerLines(), nil
    local saved_sync = package.loaded["koassistant.storage.book_sync"]
    package.loaded["koassistant.storage.book_sync"] = { holdResults = function(path, names)
        held = path .. ": " .. table.concat(names, " ")
        return "let go"
    end }
    local ActionCache = require("koassistant.artifacts.action_cache")
    local kept_keys = { ActionCache.ANALYZE_CACHE_KEY, ActionCache.SUMMARY_CACHE_KEY }
    ActionCache.ANALYZE_CACHE_KEY, ActionCache.SUMMARY_CACHE_KEY = "_analyze_cache", "_summary_cache"
    local section = { _section_scope = { cache_key = "_summary_section:One", label = "One" } }
    for _idx, case in ipairs({
        { { RECAP, {}, BOOK, BOOK }, "recap recap" },
        { { { id = "xray", cache_as_xray = true, use_response_caching = true }, {}, BOOK, BOOK }, "xray xray" },
        { { { id = "analyze_full_document", cache_as_analyze = true }, {}, BOOK, nil }, "_analyze_cache" },
        { { { id = "x", cache_as_summary = true, use_response_caching = true }, {}, BOOK, BOOK }, "_summary_cache x" },
        { { { id = "summary_section" }, section, BOOK, nil }, "_summary_section:One" },
        { { { id = "merge", cache_as_xray = nil }, {}, BOOK, nil, true }, "xray" },
        { { { id = "explain" }, {}, BOOK, nil, false } },   -- (nothing is saved)
        { { RECAP, {}, nil, nil } },                        -- (no book)
    }) do
        held = nil
        local let_go = R.holdResults(table.unpack(case[1], 1, 5))
        TestRunner:assertEqual(held, case[2] and BOOK .. ": " .. case[2] or nil, tostring(case[2]))
        TestRunner:assertEqual(let_go, case[2] and "let go" or nil)
    end
    ActionCache.ANALYZE_CACHE_KEY, ActionCache.SUMMARY_CACHE_KEY = kept_keys[1], kept_keys[2]
    package.loaded["koassistant.storage.book_sync"] = saved_sync
    -- from before the runner reads what the answer goes on from, until the run's own completion is through
    local dialogs = source("koassistant/ui/dialogs.lua")
    local from = assert(dialogs:find("\nhandlePredefinedPrompt = function(", 1, true))
    local taken = dialogs:find("message_data._let_go = holdResults(", from, true)
    local reads = dialogs:find("function() return ActionCache.get(cache_file, prompt.id) end)", from, true)
    local ends = dialogs:find("if message_data._let_go then message_data._let_go() end", from, true)
    local completes = dialogs:find("on_complete(history, temp_config)", from, true)
    TestRunner:assertTrue(taken and reads and taken < reads, "held before the base is read")
    TestRunner:assertTrue(ends and completes and completes < ends
        and ends < dialogs:find("local function sendQuery()", from, true), "and let go when all is written")
end)

TestRunner:test("the hand-off runs: offered, sent away from its window, saved, told, and View opens it by its place", function()
    fresh()
    local R = runnerLines()
    local r = started()
    TestRunner:assertTrue(r.completion ~= r.shows, "the runner's completion stands before the caller's")
    TestRunner:assertTrue(type(r.temp_config._background) == "function", "the offer rides the request's config")
    local offer = atTheWindow(r)
    TestRunner:assertTrue(offer ~= nil and offer == BackgroundTasks.offerOf(r.temp_config),
        "and reaches the window across the router's copy of that config")
    TestRunner:assertFalse(R.runIsAway(r.temp_config), "in its window so far")
    TestRunner:assertEqual(R.sameResultOnItsWay(RECAP, r.features, BOOK), nil, "nothing is on its way yet")
    -- the window's button
    local w = window()
    offer:button(w.controls).callback()
    TestRunner:assertEqual(BackgroundTasks.rows()[1].text, "Recap: A Quiet Shore", "the row: the action, then the book")
    TestRunner:assertEqual(w.closes, 1, "the window left")
    TestRunner:assertTrue(R.runIsAway(r.temp_config), "the runner knows its run is away")
    -- a second start of the same result while it is on its way
    TestRunner:assertEqual(R.sameResultOnItsWay(RECAP, r.features, BOOK),
        "Recap is already being made for this book in the background. It is listed under Background tasks.",
        "refused, with the list named")
    TestRunner:assertEqual(R.sameResultOnItsWay({ id = "quiz", text = "Quiz", use_response_caching = true }, r.features, BOOK),
        nil, "another result of the book starts")
    TestRunner:assertEqual(R.sameResultOnItsWay(RECAP, r.features, "/books/b.epub"), nil, "and the same of another book")
    -- the answer arrives and is saved
    r.features._quiz_requested_count = 5
    r.temp_config._result_saved = true
    r.completion(ANSWER, r.temp_config)
    TestRunner:assertEqual(#r.calls, 0, "the caller's completion, which opens a window, is not called")
    TestRunner:assertEqual(r.temp_config._background, nil, "the config carries no offer after the end")
    TestRunner:assertEqual(r.features._quiz_requested_count, nil, "what the caller's completion consumed is cleared")
    local row = BackgroundTasks.rows()[1]
    TestRunner:assertEqual(row.state .. "," .. row.verb, "ready,View", "the row waits with View")
    local ask = last("confirm")
    TestRunner:assertEqual(ask.text, "Recap is ready:\n\nA Quiet Shore", "the reader is asked")
    TestRunner:assertEqual(R.sameResultOnItsWay(RECAP, r.features, BOOK), nil, "a finished result is not on its way")
    -- View: the saved result, by its place, through the one opener
    local ActionCache = require("koassistant.artifacts.action_cache")
    local real_get, asked, viewed = ActionCache.get, nil, nil
    ActionCache.get = function(file, key)
        asked = file .. " " .. key
        return { result = "What happened so far." }
    end
    plugin.viewCachedAction = function(_self, action, action_id, entry, opts)
        viewed = { action = action, id = action_id, entry = entry, opts = opts }
    end
    local ok, err = pcall(ask.ok_callback)
    ActionCache.get, plugin.viewCachedAction = real_get, nil
    if not ok then error(err, 0) end
    TestRunner:assertEqual(asked, BOOK .. " recap", "read where the run saved it")
    TestRunner:assertTrue(viewed ~= nil and viewed.action == RECAP and viewed.id == "recap", "opened as that action's result")
    TestRunner:assertEqual(viewed.entry.result, "What happened so far.", "the saved answer")
    TestRunner:assertEqual(viewed.opts.file .. "," .. viewed.opts.book_title .. "," .. viewed.opts.book_author,
        BOOK .. ",A Quiet Shore,Ada Venn", "named by its book, wherever the reader is by then")
    TestRunner:assertFalse(BackgroundTasks.any(), "and the row leaves")
end)

TestRunner:test("the hand-off runs: a result that is gone when View is tapped says so and opens nothing", function()
    fresh()
    local r = started()
    atTheWindow(r):button(window().controls).callback()
    r.temp_config._result_saved = true
    r.completion(ANSWER, r.temp_config)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local real_get, opened = ActionCache.get, 0
    ActionCache.get = function() return nil end
    plugin.viewCachedAction = function() opened = opened + 1 end
    local ok, err = pcall(last("confirm").ok_callback)
    ActionCache.get, plugin.viewCachedAction = real_get, nil
    if not ok then error(err, 0) end
    TestRunner:assertEqual(opened, 0, "nothing is opened")
    TestRunner:assertEqual(last("message").text, "This result is no longer saved with its book.", "said plainly")
end)

TestRunner:test("the hand-off runs: a run that stays in its window ends through its caller, as before", function()
    fresh()
    local r = started()
    TestRunner:assertTrue(atTheWindow(r):open(), "its window shows the button")
    r.temp_config._result_saved = true
    r.completion(ANSWER, r.temp_config)
    TestRunner:assertEqual(#r.calls, 1, "the caller's completion shows the answer")
    TestRunner:assertTrue(r.calls[1].history == ANSWER and r.calls[1].rest == r.temp_config, "with what it always got")
    TestRunner:assertEqual(#shown, 0, "and the list says nothing")
    TestRunner:assertEqual(r.temp_config._background, nil, "no offer is left on the config")
    -- an error in the window is the caller's too
    local e = started()
    e.completion(nil, "Rate limit reached.")
    TestRunner:assertEqual(e.calls[1].rest, "Rate limit reached.", "an error reaches the caller")
    TestRunner:assertFalse(BackgroundTasks.any(), "nothing joined the list")
end)

TestRunner:test("in its window, an answer that was cut off opens as a chat, and a notice says that it is not the saved result (B1030)", function()
    local Parser = require("koassistant.api.response_parser")
    local function ended(action, not_saved, content, extra)
        fresh()
        local r = started(action, extra)
        r.temp_config._not_saved = not_saved
        r.completion({ getMessages = function() return { { role = "assistant", content = content } } end }, r.temp_config)
        TestRunner:assertEqual(#r.calls, 1, "the caller's completion shows it")
        TestRunner:assertEqual(count("message") + count("confirm"), 0, "the list says nothing")
        return last("toast") and last("toast").text
    end
    for _idx, cut in ipairs({
        { Parser.stoppedNotice(), "Recap not saved: you stopped the answer." },
        { Parser.TRUNCATION_NOTICE, "Recap not saved: the answer was cut off at its length limit." },
        { Parser.interruptedNotice(require("koassistant.api.base").lostConnection("closed")),
            "Recap not saved: Connection lost before the answer was complete." },
    }) do
        TestRunner:assertEqual(ended(RECAP, true, "It began" .. cut[1]), cut[2])
    end
    TestRunner:assertEqual(ended(RECAP, nil, "What happened so far."), nil, "a whole one says nothing")
    -- a part of the work has a place of its own with the book
    TestRunner:assertEqual(ended(RECAP, true, "It began" .. Parser.stoppedNotice(),
        { features = { _section_scope = { cache_key = "section:recap:Part 1", label = "Part 1" } } }),
        "Recap not saved: you stopped the answer.")
    -- an X-Ray that saved nothing asks its own question
    local XRAY = { id = "xray", text = "X-Ray", cache_as_xray = true }
    TestRunner:assertEqual(ended(XRAY, "the answer was cut off at its length limit", "It began" .. Parser.TRUNCATION_NOTICE), nil)
    TestRunner:assertEqual(ended(XRAY, true, "I cannot write about this book."), nil, "nor is a refusal a cut answer")
    -- a chat is no saved result
    fresh()
    local r = started({ id = "explain", text = "Explain" })
    TestRunner:assertTrue(r.completion == r.shows, "a run that saves nothing keeps its own completion")
end)

TestRunner:test("the hand-off runs: sent away, then failed, cut off, saved nothing or stopped: one message or none, never the caller's window", function()
    local Parser = require("koassistant.api.response_parser")
    local function away(action, extra)
        fresh()
        local r = started(action, extra)
        atTheWindow(r):button(window().controls).callback()
        shown = {}
        return r
    end
    local HEAD = "Recap (A Quiet Shore), made in the background, could not be finished.\n\n"
    -- the provider refused
    local r = away()
    r.completion(nil, "Rate limit reached.")
    TestRunner:assertEqual(last("message").text, HEAD .. "Rate limit reached.", "a failure: what and why")
    TestRunner:assertEqual(#r.calls, 0, "the caller is not called")
    TestRunner:assertFalse(BackgroundTasks.any(), "the row leaves")
    -- the answer was cut off: the message says by what, for the half answer
    -- itself is shown nowhere (B193)
    for _idx, cut in ipairs({
        { Parser.TRUNCATION_NOTICE, "Nothing was saved: the answer was cut off at its length limit." },
        { Parser.interruptedNotice(require("koassistant.api.base").lostConnection("closed")),
            "Nothing was saved: Connection lost before the answer was complete." },
        { Parser.interruptedNotice("The model is overloaded."), "Nothing was saved: The model is overloaded." },
        { Parser.interruptedNotice(), "Nothing was saved: the answer stopped before it finished." },
    }) do
        r = away()
        r.temp_config._not_saved = true
        r.completion({ getMessages = function()
            return { { role = "assistant", content = "It began" .. cut[1] } }
        end }, r.temp_config)
        TestRunner:assertEqual(last("message").text, HEAD .. cut[2], "a cut-off answer")
        TestRunner:assertEqual(count("confirm"), 0, "is not offered as ready")
    end
    -- a whole answer that was not written
    r = away()
    r.completion(ANSWER, r.temp_config)
    TestRunner:assertEqual(last("message").text, HEAD .. "The answer could not be saved.", "an answer that was not saved")
    -- an X-Ray that saved nothing says its own reason, in the X-Ray's words
    r = away({ id = "xray", text = "X-Ray", cache_as_xray = true })
    TestRunner:assertEqual(BackgroundTasks.rows()[1].text, "X-Ray: A Quiet Shore", "the book's X-Ray is an X-Ray's row")
    r.temp_config._not_saved = "the answer had no entries"
    r.completion(ANSWER, r.temp_config)
    TestRunner:assertEqual(last("message").text,
        "The X-Ray built in the background (A Quiet Shore) could not be finished.\n\nNothing was saved: the answer had no entries.",
        "the X-Ray's reason")
    -- an X-Ray the model declined to write: its own words, shortened
    r = away({ id = "xray", text = "X-Ray", cache_as_xray = true })
    r.temp_config._not_saved = true
    r.completion({ getMessages = function()
        return { { role = "assistant", content = "I cannot write about this book." } }
    end }, r.temp_config)
    TestRunner:assertTrue(last("message").text:find("Nothing was saved. The model answered:\n\nI cannot write about this book.", 1, true) ~= nil,
        "the model's own words")
    -- stopped from the list: the request ends as a cancelled one, in either spelling
    for _idx, cancelled in ipairs({ "Request cancelled by user.", "Error: Request cancelled by user." }) do
        r = away()
        r.completion(nil, cancelled)
        TestRunner:assertEqual(#shown, 0, "a stop says nothing more (" .. cancelled .. ")")
        TestRunner:assertEqual(#r.calls, 0, "and the caller is not called")
        TestRunner:assertFalse(BackgroundTasks.any(), "the row is gone")
    end
end)

TestRunner:test("the hand-off runs: who is offered, and under which place", function()
    fresh()
    local R = runnerLines()
    local key = BackgroundTasks.artifactKey
    -- only a caller that does nothing but show the answer
    local chain = function() end
    local config = { features = {} }
    TestRunner:assertTrue(R.offerBackground(chain, config, RECAP, {}, BOOK, BOOK, {}, nil) == chain,
        "a caller that goes on with the answer keeps its completion")
    TestRunner:assertEqual(config._background, nil, "and its request carries no offer")
    -- only a run the reader waits for in a window
    for _idx, case in ipairs({
        { "an unattended request", { message_data = { _background_request = true } } },
        { "an X-Ray made behind the page", { message_data = { _background_create = true } } },
        { "a step of a build", { message_data = { _ladder_build = true } } },
        { "a run with no waiting box", { temp_config = { features = { _suppress_loading_dialog = true } } } },
        { "a Minimal Popup run", { temp_config = { features = { _minimal_popup_eligible = true } } } },
        { "a run told by the corner notice", { temp_config = { features = { _corner_notice = true } } } },
        { "a machine translation", { temp_config = { features = {}, _machine_answer = true } } },
    }) do
        local r = started(RECAP, case[2])
        TestRunner:assertTrue(r.completion == r.shows, case[1] .. " keeps its completion")
        TestRunner:assertEqual(r.temp_config._background, nil, case[1] .. " carries no offer")
    end
    -- only a run that saves its answer with a book
    local plain = started({ id = "explain", text = "Explain" })
    TestRunner:assertTrue(plain.completion == plain.shows, "an action that saves nothing has no offer")
    TestRunner:assertEqual(R.savedResultPlace(RECAP, {}, nil, nil), nil, "no book, no place")
    -- the places
    local function place(action, features, saves)
        local kind, k, scope = R.savedResultPlace(action, features or {}, BOOK, saves)
        return tostring(kind) .. " " .. tostring(k), scope
    end
    TestRunner:assertEqual(place(RECAP, nil, BOOK), "artifact " .. key(BOOK, "recap"), "a saved answer: the book and the action")
    TestRunner:assertEqual(place({ id = "xray", cache_as_xray = true }), "xray " .. BOOK, "the book's own X-Ray: the book")
    TestRunner:assertEqual(place({ id = "summarize_full_document", cache_as_summary = true, use_response_caching = true }, nil, BOOK),
        "artifact " .. key(BOOK, "_summary_cache"), "the summary: the place View Artifacts opens and deletes")
    TestRunner:assertEqual(place({ id = "analyze_full_document", cache_as_analyze = true, use_response_caching = true }, nil, BOOK),
        "artifact " .. key(BOOK, "_analyze_cache"), "the analysis likewise")
    local part = { cache_key = "_xray_section:3", label = "Part Two" }
    local text, scope = place({ id = "section_xray", cache_as_xray = false }, { _section_xray = part })
    TestRunner:assertEqual(text, "artifact " .. key(BOOK, "_xray_section:3"), "a section's X-Ray: the section's own place")
    TestRunner:assertTrue(scope == part, "with its scope")
    TestRunner:assertEqual(place({ id = "recap" }, { _section_scope = { cache_key = "recap_section:2", label = "Chapter 2" } }),
        "artifact " .. key(BOOK, "recap_section:2"), "a section run of another action")
    -- what the list says of each
    local x = started({ id = "xray", text = "X-Ray", cache_as_xray = true })
    atTheWindow(x):button(window().controls).callback()
    local task = BackgroundTasks.rows()[1].task
    TestRunner:assertEqual(task.kind .. "," .. tostring(task.ends_with_book), "xray,true",
        "the X-Ray sent away from its window: an X-Ray's row, which ends with its book")
    fresh()
    local s = started({ id = "section_xray", text = "X-Ray", cache_as_xray = false }, { features = { _section_xray = part } })
    atTheWindow(s):button(window().controls).callback()
    task = BackgroundTasks.rows()[1].task
    TestRunner:assertEqual(BackgroundTasks.rows()[1].text, "X-Ray: Part Two, A Quiet Shore", "a section's: its section first")
    TestRunner:assertEqual(task.kind .. "," .. tostring(task.ends_with_book), "artifact,nil", "the third kind, saved wherever the reader goes")
    -- its View tells the opener that it is an X-Ray (the section's run is a copy that no longer says so)
    s.temp_config._result_saved = true
    features.background_ready_artifact = "notify"
    s.completion(ANSWER, s.temp_config)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local real_get, viewed = ActionCache.get, nil
    ActionCache.get = function(_file, k) return k == "_xray_section:3" and { result = "{}" } or nil end
    plugin.viewCachedAction = function(_self, action, _id, _entry, opts) viewed = { action = action, opts = opts } end
    local ok, err = pcall(function() BackgroundTasks.rows()[1].task:open() end)
    ActionCache.get, plugin.viewCachedAction = real_get, nil
    if not ok then error(err, 0) end
    TestRunner:assertTrue(viewed ~= nil and viewed.action.cache_as_xray == true, "opened as an X-Ray")
    TestRunner:assertEqual(viewed.opts.section_key .. "," .. viewed.opts.section_label, "_xray_section:3,Part Two", "of that section")
    fresh()
    local q = started({ id = "quiz", text = "Quiz", use_response_caching = true, interactive_quiz = true })
    atTheWindow(q):button(window().controls).callback()
    q.temp_config._result_saved = true
    q.completion(ANSWER, q.temp_config)
    TestRunner:assertEqual(last("confirm").ok_text, "Start", "a quiz is started")
end)

-- The router's last lines, cut from gpt_query.lua and run: the connection
-- first (KOReader asks whether to turn Wi-Fi on), then the request.
-- `network` = the stand-in for KOReader's network manager, `sent` = called
-- where the request is made
local function routerSend(temp_config, network, sent)
    local lines = assert(source("koassistant/request/gpt_query.lua"):match(
        "\n(    local function doQuery%(%)\n.-\n    return query_return\n)end\n"), "the router's last lines")
    local run_them = assert(load("local config, provider, NetworkMgr, doQueryWithAuth, STREAMING_IN_PROGRESS = ...\n"
        .. "local settings, on_complete, query_return\n" .. lines))
    return run_them(temp_config, "stub", network, sent, {})
end

TestRunner:test("the hand-off runs: a run started in the background leaves as its request goes out, and its re-run does not", function()
    fresh()
    local R = runnerLines()
    local r = started(RECAP, { temp_config = { features = { _start_in_background = true } } })
    TestRunner:assertEqual(r.temp_config.features._start_in_background, nil, "the mark is read once: a re-run copies this config")
    TestRunner:assertFalse(R.runIsAway(r.temp_config), "its questions come first")
    -- the send's own lines, cut from the action runner and run
    local src = source("koassistant/ui/dialogs.lua")
    local send = assert(src:match(
        "\n(        local background_offer = require%(\"koassistant%.ui%.background_tasks\"%)%.offerOf%(temp_config%)\n.-)\n        %-%- Highlights the place rule left out"),
        "the send's lines for the list")
    local sent = 0
    local lines = assert(load("local temp_config, sendQuery = ...\n" .. send))
    lines(r.temp_config, function() sent = sent + 1 end)
    -- Wi-Fi is off: KOReader asks, and a "no" drops the request without a word
    local asked
    local off = { runWhenConnected = function(_self, fn) asked = fn end }
    local seen_away
    local function request() seen_away = R.runIsAway(r.temp_config) end
    routerSend(r.temp_config, off, request)
    TestRunner:assertTrue(asked ~= nil and seen_away == nil, "the question about Wi-Fi stands, nothing went out")
    TestRunner:assertFalse(R.runIsAway(r.temp_config), "the run has not left")
    TestRunner:assertFalse(BackgroundTasks.any(), "a \"no\" leaves no row that never ends")
    TestRunner:assertEqual(#shown, 0, "and no line that promises an answer")
    TestRunner:assertFalse(BackgroundTasks.onItsWay("artifact", BackgroundTasks.artifactKey(BOOK, "recap")),
        "nor is the next start refused")
    -- "Turn on": the request goes out, and the run has left by then
    asked()
    TestRunner:assertEqual(seen_away, true, "away before its request is made, so no window of it is shown")
    TestRunner:assertTrue(R.runIsAway(r.temp_config), "away as it is sent")
    TestRunner:assertTrue(atTheWindow(r):away(), "which the window's code sees: it shows none")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].text, "Recap: A Quiet Shore", "the row")
    TestRunner:assertEqual(sent, 0, "the list sends nothing by itself")
    BackgroundTasks.rows()[1].task.wake()
    TestRunner:assertEqual(sent, 1, "Resume sends this run's request")
    r.temp_config._result_saved = true
    r.completion(ANSWER, r.temp_config)
    TestRunner:assertEqual(#r.calls, 0, "its caller opens no window")
    TestRunner:assertEqual(last("confirm").text, "Recap is ready:\n\nA Quiet Shore", "the reader is asked")
    -- the same with no mark: the send leaves the run in its window
    fresh()
    local plain = started()
    lines(plain.temp_config, function() end)
    routerSend(plain.temp_config, { runWhenConnected = function(_self, fn) fn() end }, function() end)
    TestRunner:assertFalse(R.runIsAway(plain.temp_config), "an ordinary run is waited for")
    TestRunner:assertTrue(atTheWindow(plain):open(), "in a window with the button")
    -- a run that saves nothing, and a caller that goes on with the answer: the mark is taken off all the same
    local none = started({ id = "explain", text = "Explain" }, { temp_config = { features = { _start_in_background = true } } })
    TestRunner:assertEqual(none.temp_config.features._start_in_background, nil, "no offer, no mark left")
    TestRunner:assertEqual(none.temp_config._background, nil)
    local chain_config = { features = { _start_in_background = true } }
    R.offerBackground(function() end, chain_config, RECAP, {}, BOOK, BOOK, {}, nil)
    TestRunner:assertEqual(chain_config.features._start_in_background, nil, "nor on a chain's")
end)

-- The scope popup's row of buttons, its lines cut from main.lua and run on the
-- runner's own rule of what is saved and this file's list
TestRunner:test("the hand-off runs: the scope popup starts an answer in the background, a saved one and a chat", function()
    local R = runnerLines()
    local main = source("main.lua")
    local popup = assert(main:find("\nfunction AskGPT:_showUnifiedActionPopup(", 1, true))
    local whole = assert(main:match(
        "\n(  local open_file = self%.ui and self%.ui%.document and self%.ui%.document%.file\n  local whole_is_saved = .-~= nil\n)", popup),
        "what the whole work's run saves")
    local from = assert(main:find("\n    local action_buttons, in_background\n", popup, true), "the row's lines")
    local to = assert(main:find("\n    action_buttons = ButtonTable:new{", from, true))
    local chunk = assert(load(table.concat({
        "local _ = function(s) return s end",
        "local self, action, opts, state, section_prefix = ...",
        whole, main:sub(from, to),
        "local ran = {}",
        "local row = withBackground({ { id = 'run', text = 'Run', callback = function()",
        "    state.in_background = in_background",
        "    ran[#ran + 1] = state.in_background == true and 'behind the page' or 'in its window' end } })",
        "action_buttons = { getButtonById = function(_self, id)",
        "    for _idx, b in ipairs(row) do if b.id == id then return { callback = b.callback, dimen = id .. ' dimen' } end end end }",
        "return row, ran",
    }, "\n"), "=main.lua, the scope popup's buttons"))
    local saved_dialogs = package.loaded["koassistant.ui.dialogs"]
    package.loaded["koassistant.ui.dialogs"] = { savedResultPlace = R.savedResultPlace }
    local KEYS = { id = "key_arguments", text = "Key Arguments", use_response_caching = true }
    local EXPLAIN = { id = "explain", text = "Explain" }
    local KEYS_PREFIX = "key_arguments_section:"
    local me = { ui = { document = { file = BOOK } } }
    local function popupRow(action, scope, prefix, opts)
        fresh()
        local state = { scope = scope }
        local row, ran = chunk(me, action, opts or {}, state, prefix)
        return row, ran, state
    end
    local ok, err = pcall(function()
        -- the whole work, a part of it, a passage
        local row, ran, state = popupRow(RECAP, "full")
        TestRunner:assertEqual(#row .. "," .. row[1].text .. "," .. row[2].text, "2,Run in background,Run", "beside Run")
        TestRunner:assertEqual(row[1].enabled, nil, "a Recap is saved with its book")
        row[2].callback()
        TestRunner:assertEqual(ran[1], "in its window", "Run is waited for")
        row[1].callback()
        TestRunner:assertEqual(ran[2], "behind the page", "the other goes through Run's own questions, marked")
        TestRunner:assertEqual(state.in_background, true, "on the pick the run is started with")
        row[1].hold_callback()
        TestRunner:assertEqual(popups[1].title, "When an artifact is ready", "a hold shows how the reader is told")
        TestRunner:assertEqual(popups[1].anchor(), "background dimen", "hanging from the button")
        -- what it will be decides how the reader is told: the button's hold
        -- opens that kind's list
        local function kindOf(...)
            local r = popupRow(...)
            TestRunner:assertEqual(#r .. "," .. r[1].text, "2,Run in background", "the button is there")
            r[1].hold_callback()
            return popups[1].title
        end
        TestRunner:assertEqual(kindOf(RECAP, "from_section"), "When a chat answer is ready",
            "a Recap from a picked section is kept nowhere: a chat")
        for _idx, scope in ipairs({ "full", "section", "read_so_far", "chapter", "range" }) do
            TestRunner:assertEqual(kindOf(KEYS, scope, KEYS_PREFIX), "When an artifact is ready",
                "an action that keeps its parts: " .. scope)
        end
        TestRunner:assertEqual(kindOf(EXPLAIN, "full"), "When a chat answer is ready", "an action that saves nothing")
        for _idx, scope in ipairs({ "full", "section", "read_so_far" }) do
            TestRunner:assertEqual(kindOf(EXPLAIN, scope, nil, { for_highlight = true }), "When a chat answer is ready",
                "a passage's run, whatever part of the book goes with it: " .. scope)
        end
        for _idx, shape in ipairs({ "compact_view", "dictionary_view", "minimal_buttons" }) do
            TestRunner:assertEqual(#popupRow({ id = "word", text = "Word", [shape] = true }, "full", nil,
                { for_highlight = true }), 1, "a dictionary-shaped answer has Run alone: " .. shape)
        end
        -- a popup shown again after a Cancel is built anew: its Run waits in its window
        local _row, _ran, again = popupRow(RECAP, "full")
        _row[1].callback()
        local second, second_ran = chunk(me, RECAP, {}, again, nil)
        second[2].callback()
        TestRunner:assertEqual(second_ran[1], "in its window", "the first tap's choice is not carried over")
        TestRunner:assertEqual(again.in_background, nil, "nor kept on the pick")
        -- a full list: said, and nothing starts
        row, ran = popupRow(RECAP, "full")
        fill()
        row[1].callback()
        TestRunner:assertEqual(#ran, 0, "the popup stays: nothing was asked or sent")
        TestRunner:assertTrue(last("message").text:find('or tap "Run" and wait for it in its window.', 1, true) ~= nil, "and says what to do")
        row[2].callback()
        TestRunner:assertEqual(ran[1], "in its window", "Run still runs")
    end)
    package.loaded["koassistant.ui.dialogs"] = saved_dialogs
    if not ok then error(err, 0) end
    -- Run's own first lines take the build's choice, and every start of the popup hands it on
    TestRunner:assertTrue(main:find('          text = _("Run"),\n          callback = function()\n            UIManager:close(current_dialog)\n            state.in_background = in_background\n',
        popup, true) ~= nil, "Run writes the choice of this build, set or not")
    local _s, handed = main:gsub("in_background = popup_state%.in_background", "")
    local _s2, starts = main:gsub("source_mode = popup_state%.source", "")
    TestRunner:assertEqual(handed, starts, "every direct start of a pick hands it on")
    TestRunner:assertTrue(starts >= 5, "(five callers when this was written)")
end)

TestRunner:test("the hand-off runs: a saved answer opened or deleted at its own place leaves the list", function()
    local R = runnerLines()
    local SUMMARY = { id = "summarize_full_document", text = "Document Summary", cache_as_summary = true, use_response_caching = true }
    local function waiting(action, book)
        local r = started(action)
        local _kind, k = R.savedResultPlace(action, {}, book or BOOK, book or BOOK)
        -- (the same place the runner's offer names)
        local task = BackgroundTasks.add({ kind = "artifact", key = k, title = "A Quiet Shore", name = action.text })
        task:ready({ view = function() end })
        return r
    end
    local function left() return #BackgroundTasks.rows() end
    local main = source("main.lua")
    -- the one opener of saved results, its first lines cut from the source and run
    local head_from = assert(main:find("\nfunction AskGPT:viewCachedAction(action, action_id, cached_entry, opts)\n", 1, true))
    local head_to = assert(main:find("\n  -- Route to document cache viewer", head_from, true))
    local opener = assert(load("local AskGPT = {}\n" .. main:sub(head_from, head_to) .. "end\nreturn AskGPT.viewCachedAction"))()
    fresh()
    features.background_ready_artifact = "notify"
    waiting(RECAP)
    waiting({ id = "quiz", text = "Quiz", use_response_caching = true })
    opener({}, RECAP, "recap", {}, { file = BOOK })
    TestRunner:assertEqual(left(), 1, "opened from another door (a list of the book's artifacts): its row leaves")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].text, "Quiz: A Quiet Shore", "the book's other result still waits")
    opener({ ui = { document = { file = BOOK } } }, {}, "quiz", {}, nil)
    TestRunner:assertEqual(left(), 0, "opened in its own book: the open book's place")
    waiting(RECAP)
    opener({ ui = { document = { file = "/books/b.epub" } } }, RECAP, "recap", {}, nil)
    TestRunner:assertEqual(left(), 1, "the same action's result of another book is another place")
    -- the cache viewer, the door of a summary, an analysis and a section's result
    local hook = assert(main:match("\n(  do\n    local opened_file = cache_info%.file.-\n  end)\n"), "the cache viewer's lines for the list")
    local viewer = assert(load("local self, cache_info = ...\n" .. hook))
    fresh()
    features.background_ready_artifact = "notify"
    waiting(SUMMARY)
    viewer({}, { key = "_analyze_cache", file = BOOK })
    TestRunner:assertEqual(left(), 1, "the analysis is another place")
    viewer({}, { key = "_summary_cache", file = BOOK })
    TestRunner:assertEqual(left(), 0, "a summary opened from View Artifacts leaves the list")
    local xray = BackgroundTasks.add({ kind = "xray", key = BOOK, title = "A Quiet Shore" })
    xray:ready({ view = function() end })
    viewer({}, { key = "_xray_cache", file = BOOK, checkpoint = true })
    TestRunner:assertEqual(left(), 1, "an older checkpoint looked at is not the X-Ray that waits")
    viewer({ ui = { document = { file = BOOK } } }, { key = "_xray_cache" })
    TestRunner:assertEqual(left(), 0, "the book's X-Ray opened: its row leaves, as before")
    -- a delete: the cache's own lines, cut from the source and run
    local body = source("koassistant/artifacts/action_cache.lua")
        :match("\nfunction ActionCache%.clear%(document_path, action_id%)\n(.-)\nend\n")
    local lines = assert(body and body:match(
        "\n(        local ok_bt, BackgroundTasks = pcall%(require, \"koassistant%.ui%.background_tasks\"%).-\n        end)\n"),
        "the delete's lines for the list")
    local delete = assert(load("local document_path, action_id = ...\n" .. lines))
    fresh()
    features.background_ready_artifact = "notify"
    waiting(RECAP)
    waiting(SUMMARY)
    delete(BOOK, "_summary_cache")
    TestRunner:assertEqual(left(), 1, "a deleted summary's row leaves")
    delete("/books/b.epub", "recap")
    TestRunner:assertEqual(left(), 1, "another book's delete takes nothing")
    delete(BOOK, "recap")
    TestRunner:assertEqual(left(), 0, "a deleted result's row leaves: its View would open nothing")
end)

-- The scope popup asks its own question about the book's text at Run, before
-- the run reaches the action runner: a pick whose result is on its way is
-- refused there first. Its lines are cut from main.lua and run on the runner's
-- own function and this file's list.
TestRunner:test("the hand-off runs: the scope popup's pick is judged by the place its run would save at, before anything is asked", function()
    fresh()
    local R = runnerLines()
    local ActionCache = require("koassistant.artifacts.action_cache")
    -- the cache's own names for a section's result, read from its source
    local cache_src = source("koassistant/artifacts/action_cache.lua")
    local names = assert(load("local ActionCache = {}\n"
        .. assert(cache_src:match("\n(ActionCache%.SECTION_PREFIXES = %b{})"), "the section prefixes")
        .. "\n" .. assert(cache_src:match("\n(function ActionCache%.getSectionPrefix%(action_id%).-\nend)\n"), "their reader")
        .. "\nreturn ActionCache"))()
    local AskGPT = assert(load(table.concat({
        "local _, T = function(s) return s end, require('ffi/util').template",
        "local AskGPT = {}",
        mainFunctionWhole("_buildSectionScope"), mainFunctionWhole("_executeSectionAction"),
        mainFunctionWhole("_sectionRun"), mainFunctionWhole("_pickOnItsWay"),
        "return AskGPT" }, "\n"), "=main.lua, a section's run"))()
    local dispatched
    local function reader(file)
        return setmetatable({
            ui = file and { document = { file = file, info = { number_of_pages = 300 },
                getPageXPointer = function(_d, page) return "xp" .. page end } } or {},
            _executeBookLevelActionDirect = function(_self, action, action_id, opts)
                dispatched = { action = action, id = action_id, opts = opts }
            end,
        }, { __index = AskGPT })
    end
    local KEYS = { id = "key_arguments", text = "Key Arguments", use_response_caching = true, prompt = "List the arguments." }
    local two = { start_page = 40, end_page = 61, title = "Chapter 2: The Road" }
    local three = { start_page = 62, end_page = 90, title = "Chapter 3" }
    local saved_modules = { ["koassistant.ui.dialogs"] = package.loaded["koassistant.ui.dialogs"],
        ["koassistant.prompts.actions"] = package.loaded["koassistant.prompts.actions"] }
    local real_prefix = ActionCache.getSectionPrefix
    ActionCache.getSectionPrefix = names.getSectionPrefix
    package.loaded["koassistant.ui.dialogs"] = { resultOnItsWay = R.sameResultOnItsWay }
    package.loaded["koassistant.prompts.actions"] = { scopedPrompt = function(action) return action.prompt end }
    local ok, err = pcall(function()
        local me = reader(BOOK)
        TestRunner:assertEqual(me:_pickOnItsWay(RECAP, "recap"), nil, "nothing on its way: the whole work starts")
        TestRunner:assertEqual(me:_pickOnItsWay(KEYS, "key_arguments", two, "Chapter 2: The Road", {}), nil, "and a part of it")
        -- the book's Recap, sent away from its window
        atTheWindow(started()):button(window().controls).callback()
        TestRunner:assertEqual(me:_pickOnItsWay(RECAP, "recap"),
            "Recap is already being made for this book in the background. It is listed under Background tasks.",
            "the same pick again: the runner's own sentence")
        TestRunner:assertEqual(me:_pickOnItsWay(KEYS, "key_arguments"), nil, "another result of the book starts")
        TestRunner:assertEqual(me:_pickOnItsWay(KEYS, "key_arguments", two, "Chapter 2: The Road", {}), nil, "a part of it too")
        TestRunner:assertEqual(reader("/books/b.epub"):_pickOnItsWay(RECAP, "recap"), nil, "and the same pick in another book")
        TestRunner:assertEqual(reader(nil):_pickOnItsWay(RECAP, "recap"), nil, "with no book open there is no place to judge")
        -- a section's run, as the popup starts it, sent away from its window
        fresh()
        me:_executeSectionAction(KEYS, "key_arguments", two, "Chapter 2: The Road", { source_mode = "full_text", data_once = "once" })
        local scope = dispatched.opts.section_scope
        TestRunner:assertEqual(scope.cache_key, "key_arguments_section:Chapter 2- The Road", "the section's own place")
        TestRunner:assertTrue(dispatched.action._section_scope == scope and dispatched.id == "key_arguments",
            "the run the popup starts is the run that was judged: one function builds both")
        TestRunner:assertEqual(tostring(dispatched.opts.data_once) .. "," .. tostring(dispatched.opts.source_mode), "once,full_text",
            "with the popup's allowance and source")
        TestRunner:assertEqual(dispatched.opts.in_background, nil, "waited for in its window")
        me:_executeSectionAction(KEYS, "key_arguments", two, "Chapter 2: The Road", { source_mode = "full_text", in_background = true })
        TestRunner:assertEqual(dispatched.opts.in_background, true, "or started behind the page, as the popup says")
        scope = dispatched.opts.section_scope
        atTheWindow(started(dispatched.action, { features = { _section_scope = scope } })):button(window().controls).callback()
        TestRunner:assertEqual(BackgroundTasks.rows()[1].text, "Key Arguments: Chapter 2: The Road…",
            "its row: the section first, cut to the row's room")
        TestRunner:assertEqual(me:_pickOnItsWay(KEYS, "key_arguments", two, "Chapter 2: The Road", {}),
            "Key Arguments is already being made for this book in the background. It is listed under Background tasks.",
            "the same section again is refused")
        TestRunner:assertEqual(me:_pickOnItsWay(KEYS, "key_arguments", three, "Chapter 3", {}), nil, "another section starts")
        TestRunner:assertEqual(me:_pickOnItsWay(KEYS, "key_arguments"), nil, "and so does the whole work")
        -- an action whose section runs are kept nowhere has no place to refuse by
        TestRunner:assertEqual(me:_pickOnItsWay(RECAP, "recap", two, "Chapter 2: The Road", {}), nil, "a section run that saves nothing")
    end)
    ActionCache.getSectionPrefix = real_prefix
    for k, v in pairs(saved_modules) do package.loaded[k] = v end
    package.loaded["koassistant.ui.dialogs"] = saved_modules["koassistant.ui.dialogs"]
    package.loaded["koassistant.prompts.actions"] = saved_modules["koassistant.prompts.actions"]
    if not ok then error(err, 0) end
end)

suite("The hand-offs (source)")

TestRunner:test("the action runner offers and refuses at one place each, and only two callers are stood in for", function()
    local dialogs = source("koassistant/ui/dialogs.lua")
    local function times(text)
        local n, at = 0, 1
        while true do
            local hit = dialogs:find(text, at, true)
            if not hit then return n end
            n, at = n + 1, hit + #text
        end
    end
    TestRunner:assertEqual(times("on_complete = offerBackground(on_complete, temp_config, prompt, config.features, cache_file, cache_enabled,"),
        1, "one offer, where a request's completion is set")
    TestRunner:assertEqual(times("sameResultOnItsWay(prompt, config.features,"), 1,
        "one refusal of a second run of the same result (run, with its place before the data question, in test_shared_state.lua)")
    TestRunner:assertEqual(times("runBookFile("), 3, "on the book the run's values are read from: one reader, the refusal's and the runner's")
    TestRunner:assertEqual(times("    resultOnItsWay = sameResultOnItsWay,\n"), 1,
        "the same function for a door that asks before the runner is reached")
    -- that door: the scope popup's Run, whose question about the book's text
    -- comes before the run
    local main = source("main.lua")
    local run = assert(main:find('          text = _("Run"),\n          callback = function()\n            UIManager:close(current_dialog)\n', 1, true),
        "the scope popup's Run")
    local judged = main:find("local already = self_ref:_pickOnItsWay(action, action_id, sectionPick())", run, true)
    local question = main:find('local DA = require("koassistant.ui.data_access")', run, true)
    local goes_on = main:find("local function continueWithAction()", run, true)
    TestRunner:assertTrue(judged ~= nil and judged < question and judged < goes_on,
        "the popup's pick is judged before its question and before anything of the run")
    local _n, calls = main:gsub("_pickOnItsWay%(", "")
    TestRunner:assertEqual(calls, 2, "at that one place (and the function itself)")
    TestRunner:assertEqual(times("markOnlyShows("), 2, "two completions only show the answer")
    TestRunner:assertEqual(times('require("koassistant.ui.background_tasks").markOnlyShows(onPromptComplete)'), 1,
        "the input window's")
    TestRunner:assertEqual(times('require("koassistant.ui.background_tasks").markOnlyShows(onComplete)'), 1,
        "and a direct tap's; a caller that goes on with the answer (a chain, a run made for its text) is never stood in for")
    TestRunner:assertEqual(times("temp_config._result_saved = true"), 5, "every write of a result says that it was saved")
    local from = assert(dialogs:find("\nhandlePredefinedPrompt = function(", 1, true))
    local cleared = dialogs:find("temp_config._result_saved = nil", from, true)
    local first_write = dialogs:find("temp_config._result_saved = true", from, true)
    TestRunner:assertTrue(cleared ~= nil and cleared < first_write, "and a request starts with the mark cleared")
    TestRunner:assertTrue(dialogs:find("temp_config._background = nil", from, true) ~= nil, "as it starts with no offer")
    -- what a run with a window shows by itself at its end is left out for a run that is away
    TestRunner:assertEqual(times("not runIsAway(temp_config)"), 2, "the duplicate review's offer and Try again")
    TestRunner:assertEqual(times("message_data._precreate_fold_asked or runIsAway(temp_config)"), 1, "and the note about an earlier book")
end)

TestRunner:test("the windows a run waits in take the offer from its request, and the plugin's own hooks reach the list", function()
    local query = source("koassistant/request/gpt_query.lua")
    TestRunner:assertTrue(query:find('background = require("koassistant.ui.background_tasks").offerOf(config),', 1, true) ~= nil,
        "the stream window's, among its settings")
    TestRunner:assertTrue(query:find('require("koassistant.ui.background_tasks").offerOf(config) or nil', 1, true) ~= nil,
        "the waiting window's")
    local close = mainFunction("onCloseDocument")
    TestRunner:assertTrue(close:find('require("koassistant.ui.background_tasks").bookClosed(self.ui.document.file)', 1, true) ~= nil,
        "a book's close reaches the list")
    local main = source("main.lua")
    local _a, busy = main:gsub('require%("koassistant%.ui%.background_tasks"%)%.busyText%(%)', "")
    TestRunner:assertEqual(busy, 2, "an X-Ray start the reader asked for says why it does not start (a build, an update)")
end)

TestRunner:test("the plugin's sleep and reconnect handlers reach the list before their own early returns", function()
    local suspend = mainFunction("onSuspend")
    local call = suspend:find('require("koassistant.ui.background_tasks").onSuspend()', 1, true)
    TestRunner:assertTrue(call ~= nil, "onSuspend calls the list")
    TestRunner:assertTrue(call < suspend:find("hasWifiManager", 1, true), "before the X-Ray's own gate")
    local connected = mainFunction("onNetworkConnected")
    call = connected:find('require("koassistant.ui.background_tasks").onNetworkConnected()', 1, true)
    TestRunner:assertTrue(call ~= nil, "onNetworkConnected calls the list")
    TestRunner:assertTrue(call < connected:find("if not file then return end", 1, true),
        "before the open-book gate: a run goes on in the file browser")
end)

TestRunner:test("one Background button: the waiting windows and the popups take it from the list's module", function()
    local stream = source("koassistant/request/stream_handler.lua")
    TestRunner:assertTrue(stream:find('require("koassistant.ui.background_tasks").button(', 1, true) ~= nil,
        "the status window's button")
    for _idx, rel in ipairs({ "main.lua", "koassistant/images/image_options.lua" }) do
        TestRunner:assertTrue(source(rel):find("BackgroundTasks.button({", 1, true) ~= nil, rel .. ": the popup's second button")
    end
    local own = {}
    for _idx, rel in ipairs({ "koassistant/request/stream_handler.lua", "koassistant/request/gpt_query.lua",
            "koassistant/images/image_generator.lua", "koassistant/tools/book_tool_runner.lua",
            "koassistant/ui/dialogs.lua", "koassistant/images/image_options.lua", "main.lua" }) do
        if source(rel):find('id = "background"', 1, true) then own[#own + 1] = rel end
    end
    TestRunner:assertEqual(table.concat(own, ", "), "", "a window that builds the button itself")
end)

TestRunner:test("the panels show the tile only while the list holds something, by the module's own name", function()
    local PanelStore = require("koassistant.ui.panel_store")
    for _idx, panel in ipairs({ "quick_actions", "quick_settings" }) do
        TestRunner:assertTrue(PanelStore.holds({}, panel, "background_tasks"), panel .. " ships with it")
    end
    local PanelTiles = require("koassistant.ui.panel_tiles")
    local own = PanelTiles.get({}, "background_tasks")
    TestRunner:assertEqual(own.name, "Background tasks", "its name in the lists")
    TestRunner:assertEqual(PanelTiles.kindOf(own), "comes and goes")
    -- (one tile for both panels: koassistant/ui/panel_tiles.lua)
    local tiles = source("koassistant/ui/panel_tiles.lua")
    local tile = tiles:match('id = "background_tasks".-\n    },')
    TestRunner:assertTrue(tile and tile:find('shown = function() return require("koassistant.ui.background_tasks").any() end', 1, true) ~= nil,
        "the panels ask the list first")
    TestRunner:assertTrue(tile and tile:find('text = function() return require("koassistant.ui.background_tasks").label() end', 1, true) ~= nil,
        "and take its label with the count")
end)

BackgroundTasks.pluginInstance = real_instance
BackgroundTasks._reset()
for _idx, k in ipairs(SAVED_KEYS) do package.loaded[k] = saved[k] end
package.loaded["koassistant.ui.background_tasks"] = nil
-- the schema took the module's table of ways while this file's stand-ins
-- were in place: the next file loads its own
package.loaded["koassistant.ui.settings_schema"] = nil
package.loaded["koassistant.ui.settings_manager"] = nil
package.loaded["koassistant.ui.quick_panel"] = nil
package.loaded["koassistant.ui.panel_tiles"] = nil
-- and what the action runner's lines loaded here goes back to what it was
for _idx, k in ipairs(RUNNER_MODULES) do package.loaded[k] = runner_saved[k] end

print(string.format("\n  test_background_tasks: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
