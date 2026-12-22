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
    "ui/widget/buttondialog", "ui/network/manager", "device",
}
local saved = {}
for _idx, k in ipairs(SAVED_KEYS) do saved[k] = package.loaded[k] end

-- A UIManager that records what is shown and closed, with a scheduler that is
-- a queue (scheduleIn returns nothing, unschedule takes the function)
local shown, closed, queue = {}, {}, {}
package.loaded["ui/uimanager"] = {
    show = function(_self, w) shown[#shown + 1] = w end,
    close = function(_self, w) closed[#closed + 1] = w end,
    scheduleIn = function(_self, sec, fn) queue[#queue + 1] = { sec = sec, fn = fn } end,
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
    runWhenConnected = function(_self, fn)
        wifi.asked = wifi.asked + 1
        fn()
    end,
}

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
    shown, closed, queue, popups = {}, {}, {}, {}
    features = {}
    wifi.manager, wifi.on, wifi.asked = true, true, 0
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
    TestRunner:assertEqual(BackgroundTasks.MAX_RUNNING, 2, "the pull request's number")
    local _one, first = run("one")
    run("two")
    local _three, third = run("three")
    TestRunner:assertEqual(third, nil, "no task for the third")
    TestRunner:assertEqual(#BackgroundTasks.rows(), 2, "two in the list")
    TestRunner:assertEqual(last("message").text,
        "2 tasks are already running in the background, so this one stays in its window.", "said to the reader")
    TestRunner:assertEqual(BackgroundTasks.rows()[1].text .. "," .. BackgroundTasks.rows()[2].text,
        "Picture: one,Picture: two", "oldest first")
    features.background_ready_picture = "notify"
    first:ready({ view = function() end, key = "one.png" })
    TestRunner:assertTrue(BackgroundTasks.hasRoom(), "a finished picture holds no place")
    local _four, fourth = run("four")
    TestRunner:assertTrue(fourth ~= nil, "the next run goes to the background")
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
    local screen = Schema:getItemById("chat_settings")
    local found = false
    for _idx, item in ipairs(screen.items) do
        if item.id == "background_tasks_settings" then
            found = item.text == "Background Tasks" and item.items[1] == row
        end
    end
    TestRunner:assertTrue(found, "on its own small screen under Chat & Export Settings")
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
    wifi.on = true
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
    task.state = "paused"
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
    local _a, one = run("one")
    local _b, two = run("two")
    TestRunner:assertTrue(one ~= nil and two ~= nil, "two pictures still have room beside it")
    local _c, three = run("three")
    TestRunner:assertEqual(three, nil, "a third does not")
    one:leave()
    two:leave()
    fresh()
    for _i = 1, BackgroundTasks.MAX_RUNNING do run("picture") end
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

    AskGPT._xray_bg_update = { file = FILE, data_once = { "book_text" } }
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
    TestRunner:assertTrue(sent[1].data_asked == nil,
        "not marked as asked: were the allowance no longer enough, the send asks")
    TestRunner:assertTrue(AskGPT._xray_update_after_sleep == nil and AskGPT._xray_update_after_sleep_variant == nil,
        "the wait is consumed")
    TestRunner:assertEqual(synced, 1, "and the list is told to look again")
    AskGPT:_resumeSleptXrayUpdate()
    TestRunner:assertEqual(#sent, 1, "one send for one wait")

    -- another book's record is not this run's allowance
    AskGPT._xray_bg_update = { file = "/books/b.epub", data_once = { "book_text" } }
    AskGPT._xray_update_after_sleep = FILE
    AskGPT:_resumeSleptXrayUpdate()
    TestRunner:assertTrue(sent[2] ~= nil and sent[2].data_once == nil, "another book's allowance is never carried")

    -- the send keeps the allowance on the run's record (source: the function is the request itself)
    local fire = mainFunction("_fireXrayAutoUpdate")
    local kept = fire:find("run.data_once = opts.data_once", 1, true)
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

suite("The hand-offs (source)")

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

TestRunner:test("one Background button: the waiting windows take it from the list's module", function()
    local stream = source("koassistant/request/stream_handler.lua")
    TestRunner:assertTrue(stream:find('require("koassistant.ui.background_tasks").button(', 1, true) ~= nil,
        "the status window's button")
    local own = {}
    for _idx, rel in ipairs({ "koassistant/request/stream_handler.lua", "koassistant/request/gpt_query.lua",
            "koassistant/images/image_generator.lua", "koassistant/tools/book_tool_runner.lua",
            "koassistant/ui/dialogs.lua" }) do
        if source(rel):find('id = "background"', 1, true) then own[#own + 1] = rel end
    end
    TestRunner:assertEqual(table.concat(own, ", "), "", "a window that builds the button itself")
end)

TestRunner:test("the panels show the row only while the list holds something, by the module's own name", function()
    local Constants = require("koassistant.core.constants")
    local in_qa, in_qs = false, false
    for _idx, u in ipairs(Constants.QUICK_ACTION_UTILITIES) do
        if u.id == "background_tasks" then in_qa = u.callback == "showBackgroundTasks" end
    end
    for _idx, id in ipairs(Constants.QS_ITEMS_DEFAULT_ORDER) do
        if id == "background_tasks" then in_qs = true end
    end
    TestRunner:assertTrue(in_qa, "a Quick Actions utility that opens the list")
    TestRunner:assertTrue(in_qs and Constants.QS_DYNAMIC_ITEMS.background_tasks == true, "a dynamic Quick Settings item")
    TestRunner:assertEqual(Constants.getQuickActionUtilityText("background_tasks", function(s) return s end),
        "Background tasks", "its name in Panel Utilities")
    TestRunner:assertEqual(Constants.getQsItemText("background_tasks", function(s) return s end),
        "Background tasks", "and in the Quick Settings manager")
    local main = source("main.lua")
    local _a, guarded = main:gsub("if BackgroundTasks%.any%(%) then", "")
    TestRunner:assertEqual(guarded, 2, "both panels ask the list first")
    local _b, labelled = main:gsub("BackgroundTasks%.label%(%)", "")
    TestRunner:assertEqual(labelled, 2, "and take its label with the count")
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

print(string.format("\n  test_background_tasks: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
