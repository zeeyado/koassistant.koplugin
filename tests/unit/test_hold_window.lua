-- The window of a long press (koassistant/ui/hold_window.lua): what stands in
-- it from top to bottom, what a change does (drawn again, where it stands),
-- what a row can do with it (redraw, close, leave), and what the one who opened
-- it is told when it is closed.
--
-- KOReader's dialog is stood in: a test reads its rows and runs its buttons.
--
-- Run: lua tests/unit/test_hold_window.lua  (or lua tests/run_tests.lua --unit)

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

local loaded_before = {}
for name in pairs(package.loaded) do loaded_before[name] = true end
local kept = {}
local function standIn(name, module)
    kept[name] = package.loaded[name] or false
    package.loaded[name] = module
end

-- KOReader's popup: the fields its caller gave it, a frame that can be moved,
-- and what was added between the title and the buttons
local Dialog = { getAddedWidgetAvailableWidth = function() return 500 end }
function Dialog:new(o)
    o.movable = {
        offset = nil,
        getMovedOffset = function(m) return m.offset end,
        setMovedOffset = function(m, offset) m.offset = offset end,
    }
    return setmetatable(o, { __index = Dialog })
end
function Dialog:addWidget(w) self.added = w end
standIn("ui/widget/buttondialog", Dialog)
standIn("ui/widget/textboxwidget", { new = function(_cls, o) return o end })
standIn("koassistant.ui.chatgptviewer", { _windowsAbove = function() return {} end, _settleBelow = function() end })

local UIManager = require("ui/uimanager")
local HoldWindow = require("koassistant.ui.hold_window")

local shown = {}
local real_show, real_close = UIManager.show, UIManager.close
UIManager.show = function(_self, w) shown[#shown + 1] = w end
UIManager.close = function(_self, w)
    for i = #shown, 1, -1 do
        if shown[i] == w then table.remove(shown, i) end
    end
end
local function top() return shown[#shown] end
local function rows(dialog)
    local out = {}
    for _i, row in ipairs((dialog or top()).buttons) do
        local cells = {}
        for _j, b in ipairs(row) do cells[#cells + 1] = require("ui_recorder").words(b) end
        out[#out + 1] = #row == 0 and "==" or table.concat(cells, " + ")
    end
    return table.concat(out, " / ")
end
local function tap(text)
    for _i, row in ipairs(top().buttons) do
        for _j, b in ipairs(row) do
            if b.text == text then return b.callback() end
        end
    end
    error("no button " .. text .. " in " .. rows(), 2)
end

-- the window with `log` for what is told to whoever opened it
local function open(o)
    shown = {}
    local log = {}
    local spec = {
        plugin = { onKOAssistantSettings = function(_self, id, back)
            log[#log + 1] = "settings " .. id
            log.back = back
        end },
        name = "Web Search", about = "The AI looks things up on the web before it answers.",
        leave = function() log[#log + 1] = "what stands under it closed" end,
        on_close = function(changed) log[#log + 1] = "closed " .. tostring(changed) end,
    }
    for k, v in pairs(o or {}) do spec[k] = v end
    HoldWindow.show(spec)
    return log
end

TestRunner:test("from top to bottom: the name, one sentence, the rows, a double line, the page and Close", function()
    open{ settings = "web_search_submenu", rows = function()
        return { { { text = "One" }, { text = "Two" } }, { { text = "Three ▾" } } }
    end }
    TestRunner:assertEqual(top().title, "Web Search")
    TestRunner:assertEqual(top().added.text, "The AI looks things up on the web before it answers.", "under the name, a text of its own")
    TestRunner:assertEqual(top().added.width, 500)
    TestRunner:assertEqual(top().text, top().added.text, "and the dialog says what it is")
    TestRunner:assertEqual(rows(), "One + Two / Three ▾ / == / All Settings… + Close")
end)

TestRunner:test("a sentence that says what is so now is asked for at every drawing", function()
    local set = "one thing"
    open{ about = function() return "It is set to " .. set .. "." end, rows = function(win)
        return { { { text = "Change", callback = function() set = "another" win.redraw() end } } }
    end }
    TestRunner:assertEqual(top().added.text, "It is set to one thing.")
    tap("Change")
    TestRunner:assertEqual(top().added.text, "It is set to another.")
end)

TestRunner:test("a part nobody gave is not there", function()
    open()
    TestRunner:assertEqual(rows(), "Close", "a button with nothing to change: its name, its sentence, Close")
    open{ settings = "x" }
    TestRunner:assertEqual(rows(), "All Settings… + Close")
    open{ about = false }
    TestRunner:assertEqual(top().added, nil)
    TestRunner:assertEqual(top().title, "Web Search")
    open{ page = function() end }
    TestRunner:assertEqual(rows(), "All Settings… + Close", "a page that is none of the Settings menu's")
end)

TestRunner:test("an action's: the settings of the one thing it runs and its place under the double line, Edit… in the foot", function()
    local log
    log = open{ settings = "web_search_submenu",
        rows = function() return { { { text = "Another model" } } } end,
        own = function(win) return { { { text = "Quiz Settings…", callback = win.redraw } } } end,
        place = function() return { { text = "Move" }, { text = "Remove" } } end,
        edit = function(changed) log[#log + 1] = "its page, changed " .. tostring(changed) end,
    }
    TestRunner:assertEqual(rows(), "Another model / == / Quiz Settings… / Move + Remove / Edit… + Close", "its page, not the Settings menu's")
    tap("Edit…")
    TestRunner:assertEqual(table.concat(log, " | "), "what stands under it closed | its page, changed false")
    log = open{ own = function(win) return { { { text = "Quiz Settings…", callback = win.redraw } } } end,
        edit = function(changed) log[#log + 1] = "its page, changed " .. tostring(changed) end }
    TestRunner:assertEqual(rows(), "Quiz Settings… / Edit… + Close", "nothing over them, no line")
    tap("Quiz Settings…")
    tap("Edit…")
    TestRunner:assertEqual(table.concat(log, " | "), "what stands under it closed | its page, changed true", "it hears of a change before it")
    open{ place = function() return nil end }
    TestRunner:assertEqual(rows(), "Close", "no place of its own")
end)

TestRunner:test("the sentence can be asked for at each drawing, before the rows", function()
    local asked, on = {}, false
    open{ about = function()
        asked[#asked + 1] = "sentence"
        return on and "On now." or "Off now."
    end, rows = function(win)
        asked[#asked + 1] = "rows"
        return { { { text = "Turn", callback = function() on = true win.redraw() end } } }
    end }
    TestRunner:assertEqual(top().added.text, "Off now.")
    tap("Turn")
    TestRunner:assertEqual(top().added.text, "On now.")
    TestRunner:assertEqual(table.concat(asked, " "), "sentence rows sentence rows")
    open{ about = function() return nil end }
    TestRunner:assertEqual(top().added, nil)
end)

TestRunner:test("a KOReader that takes no text between title and buttons has both in the title", function()
    local width = Dialog.getAddedWidgetAvailableWidth
    Dialog.getAddedWidgetAvailableWidth = nil
    open()
    Dialog.getAddedWidgetAvailableWidth = width
    TestRunner:assertEqual(top().title, "Web Search\nThe AI looks things up on the web before it answers.")
    TestRunner:assertEqual(top().added, nil)
end)

TestRunner:test("a change: drawn again with the values as they are, where the reader moved it; told once, at the end", function()
    local value = "Off"
    local log = open{ rows = function(win)
        return { { { text = "Depth: " .. value, callback = function()
            value = "On"
            win.redraw()
        end } } }
    end }
    local first = top()
    first.movable.offset = { x = 10, y = 20 }
    tap("Depth: Off")
    TestRunner:assertTrue(top() ~= first and #shown == 1, "one window")
    TestRunner:assertEqual(rows(), "Depth: On / == / Close")
    TestRunner:assertEqual(top().movable.offset.y, 20)
    TestRunner:assertEqual(#log, 0, "nobody is told yet")
    tap("Close")
    TestRunner:assertEqual(#shown, 0)
    TestRunner:assertEqual(table.concat(log, " | "), "closed true")
end)

TestRunner:test("closed without a change: told so; a tap outside is Close", function()
    local log = open()
    top().tap_close_callback()
    TestRunner:assertEqual(table.concat(log, " | "), "closed false")
end)

TestRunner:test("asked twice from one drawing it is drawn once; not at all once it is gone", function()
    local kept_win
    open{ rows = function(win)
        kept_win = kept_win or win
        return { { { text = "Run", callback = function() win.redraw() win.redraw() end } } }
    end }
    local drawn = 0
    local show = UIManager.show
    UIManager.show = function(self, w) drawn = drawn + 1 return show(self, w) end
    tap("Run")
    TestRunner:assertEqual(drawn, 1, "the row's own code and its tap may both ask")
    kept_win.redraw()
    TestRunner:assertEqual(drawn, 1, "an answer to the drawing before this one")
    tap("Run")
    TestRunner:assertEqual(drawn, 2, "this one's own")
    tap("Close")
    kept_win.redraw()
    UIManager.show = show
    TestRunner:assertEqual(drawn, 2, "a late answer brings nothing back")
    TestRunner:assertEqual(#shown, 0)
end)

TestRunner:test("a picker of a row's stands in its place, and comes back to it", function()
    local win_of_row
    local log = open{ rows = function(win)
        return { { { text = "Provider ▾", callback = function()
            win_of_row = win
            win.close()
        end } } }
    end }
    tap("Provider ▾")
    TestRunner:assertEqual(#shown, 0, "off the screen")
    TestRunner:assertEqual(#log, 0, "and not over")
    win_of_row.redraw()
    TestRunner:assertEqual(rows(), "Provider ▾ / == / Close")
    tap("Close")
    TestRunner:assertEqual(table.concat(log, " | "), "closed true", "something may have been picked there")
end)

TestRunner:test("what opens in its place and in the panel's: both are closed first, nobody is told it was closed", function()
    local log
    log = open{ settings = "web_search_submenu", rows = function(win)
        return { { { text = "Browse…", callback = function() win.leave(function() log[#log + 1] = "browse" end) end } } }
    end }
    tap("Browse…")
    TestRunner:assertEqual(table.concat(log, " | "), "what stands under it closed | browse")
    TestRunner:assertEqual(#shown, 0)
    local function back() end
    log = open{ settings = "web_search_submenu", back = back }
    tap("All Settings…")
    TestRunner:assertEqual(table.concat(log, " | "), "what stands under it closed | settings web_search_submenu")
    TestRunner:assertEqual(log.back, back, "the settings know the way back")
    log = open{ page = function() log[#log + 1] = "book" end }
    tap("All Settings…")
    TestRunner:assertEqual(table.concat(log, " | "), "what stands under it closed | book")
end)

TestRunner:test("a setting a book can have its own value of: its tabs, its values side by side, its note, on the same tab after a pick", function()
    local BookSettings = require("koassistant.books.book_settings")
    local book, features = {}, {}
    local ds = {
        readSetting = function(_self, key) return book[key] end,
        saveSetting = function(_self, key, value) book[key] = value end,
        flush = function() end,
    }
    local plugin = {
        settings = {
            readSetting = function() return features end, saveSetting = function() end, flush = function() end,
        },
        updateConfigFromSettings = function() end,
        onKOAssistantSettings = function() end,
    }
    local note
    local log = open{ plugin = plugin, settings = "chat_settings",
        layered = { opts = { plugin = plugin, doc_settings = ds }, spec = {
            title = "Never seen", key = "own_key", field = "all_key",
            note = function() return note end,
            global = function(f) return f.all_key == true end,
            options = { { value = true, label = "On" }, { value = false, label = "Off" } },
            bottom_rows = function() return { { { text = "Depth ▾" } } } end,
        } },
        rows = function() return { { { text = "One more" } } } end,
    }
    TestRunner:assertEqual(top().title, "Web Search", "the button's name, not the setting's")
    TestRunner:assertEqual(rows(), "For this book + [Global] / ○ On + ● Off / Depth ▾ / One more / == / All Settings… + Close")
    tap("○ On")
    TestRunner:assertEqual(features.all_key, true)
    TestRunner:assertEqual(rows(), "For this book + [Global] / ● On + ○ Off / Depth ▾ / One more / == / All Settings… + Close")
    tap("For this book")
    TestRunner:assertEqual(rows(),
        "[For this book] + Global / ● Follow global (On) / ○ On + ○ Off / Depth ▾ / One more / == / All Settings… + Close")
    note = "This book is marked finished."
    tap("○ Off")
    TestRunner:assertEqual(book.own_key, false)
    TestRunner:assertEqual(rows():match("^(.-) / Depth"), "[For this book] + Global / ○ Follow global (On) / ○ On + ● Off", "still this book's tab")
    TestRunner:assertEqual(top().text, "The AI looks things up on the web before it answers.\nThis book is marked finished.",
        "how things stand, under the sentence")
    tap("Close")
    TestRunner:assertEqual(table.concat(log, " | "), "closed true")
    -- a look at the other tab is no change
    log = open{ plugin = plugin, layered = { opts = { plugin = plugin, doc_settings = ds }, spec = {
        key = "own_key", global = function() return false end, field = "all_key",
        options = { { value = true, label = "On" }, { value = false, label = "Off" } },
    } } }
    tap("Global")
    tap("Close")
    TestRunner:assertEqual(table.concat(log, " | "), "closed false")
    TestRunner:assertTrue(BookSettings.layeredRows ~= nil)
end)

TestRunner:test("it comes up on the tab that holds what counts, and stays there when a pick leaves the book nothing of its own", function()
    local book, features, decided = { own_key = false }, {}, nil
    local ds = {
        readSetting = function(_self, key) return book[key] end,
        saveSetting = function(_self, key, value) book[key] = value end,
        flush = function() end,
    }
    local plugin = {
        settings = { readSetting = function() return features end, saveSetting = function() end, flush = function() end },
        updateConfigFromSettings = function() end,
    }
    local function look()
        open{ plugin = plugin, layered = { opts = { plugin = plugin, doc_settings = ds }, spec = {
            key = "own_key", global = function(f) return f.all_key == true end, field = "all_key",
            decided = function() return decided end,
            options = { { value = true, label = "On" }, { value = false, label = "Off" } },
        } } }
        return rows()
    end
    TestRunner:assertEqual(look(), "[For this book] + Global / ○ Follow global (Off) / ○ On + ● Off / == / Close")
    tap("○ Follow global (Off)")
    TestRunner:assertEqual(rows(), "[For this book] + Global / ● Follow global (Off) / ○ On + ○ Off / == / Close",
        "a next tap here is still this book's")
    tap("○ On")
    TestRunner:assertEqual(tostring(book.own_key) .. " " .. tostring(features.all_key), "true nil")
    book.own_key = nil
    TestRunner:assertEqual(look(), "For this book + [Global] / ○ On + ● Off / == / Close", "nothing of its own")
    decided = true
    TestRunner:assertEqual(look(), "[For this book] + Global / ● Follow global (Off) / ○ On + ○ Off / == / Close",
        "something else about the book decides")
end)

UIManager.show, UIManager.close = real_show, real_close
for name in pairs(package.loaded) do
    if type(name) == "string" and name:find("^koassistant%.") and not loaded_before[name] then package.loaded[name] = nil end
end
for name, module in pairs(kept) do package.loaded[name] = module or nil end

return TestRunner:summary()
