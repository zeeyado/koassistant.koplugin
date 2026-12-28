-- A window's own row of buttons (B744; koassistant/ui/window_buttons.lua).
--
-- The chat window had two rows of six buttons. It has one row now: the
-- reader's picks in the reader's order, as many as fit at a readable size,
-- and More… for every other button, with the list one tap away. This file
-- runs what goes where (pure), the fit rule on stand-in buttons, More…'s menu
-- and the list's screen through the plugin's real code, and the doors.
--
-- Run: lua tests/unit/test_window_buttons.lua  (or lua tests/run_tests.lua --unit)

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
local PLUGIN_DIR = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()
local Recorder = require("ui_recorder")

print("")
print(string.rep("=", 50))
print("  A window's row of buttons: the reader's picks, the rest under More…")
print(string.rep("=", 50))

local function source(rel)
    local handle = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local text = handle:read("*a")
    handle:close()
    return text
end

-- The list window is KOReader's Menu: a stand-in that keeps its rows and title
local MENU = "ui/widget/menu"
local saved_menu = package.loaded[MENU]
package.loaded[MENU] = {
    new = function(_cls, o)
        o = o or {}
        o.title_bar = { left_button = { image = { dimen = { x = 0, y = 0, w = 10, h = 10 } } } }
        o.switchItemTable = function(self, title, items) self.title, self.item_table = title, items end
        return o
    end,
    extend = function(_cls, o) return o or {} end,
}
-- A button as KOReader builds it, as far as a row's look asks it: how wide a
-- label is at a size. Half the size a letter: 8 at 16, 7 at 14
local BUTTON = "ui/widget/button"
local saved_button = package.loaded[BUTTON]
local built_buttons = 0
-- (another file's stand-in screen may be the one in the module cache by now)
local Screen = require("device").screen
local saved_scale = Screen.scaleBySize
Screen.scaleBySize = function(_self, size) return size end
package.loaded[BUTTON] = {
    new = function(_cls, o)
        built_buttons = built_buttons + 1
        o.getSize = function() return { w = math.ceil(#o.text * o.text_font_size / 2) } end
        return o
    end,
}
-- (and how high a line of it is: six more than the size of its letters, 26 on
-- a button of KOReader's own)
local LABEL, FONT = "ui/widget/textwidget", "ui/font"
local saved_label, saved_font = package.loaded[LABEL], package.loaded[FONT]
package.loaded[LABEL] = { new = function(_cls, o)
    o.getSize = function() return { w = 1, h = o.face.size + 6 } end
    return o
end }
package.loaded[FONT] = setmetatable({ getFace = function(_font, _name, size) return { size = size or 16 } end },
    { __index = saved_font })
local UIManager = require("ui/uimanager")
local saved_tick = rawget(UIManager, "nextTick")
UIManager.nextTick = function(_um, fn) fn() end

local MODULES = { "koassistant.ui.window_buttons", "koassistant.ui.prompts_manager" }
local saved_modules = {}
for _idx, name in ipairs(MODULES) do
    saved_modules[name] = package.loaded[name]
    package.loaded[name] = nil
end
local ui = Recorder.install()
local Constants = require("koassistant.core.constants")
local WindowButtons = require("koassistant.ui.window_buttons")
local PromptsManager = require("koassistant.ui.prompts_manager")

local CHAT = WindowButtons.LISTS.chat
local SHIPPED = "ask_another_question copy_chat save_to_note save_to_notebook top bottom more close"
local ROW = CHAT.shipped
-- The same row for a reader who took Close off
local NO_CLOSE = { "ask_another_question", "copy_chat", "save_to_note", "save_to_notebook", "top", "bottom", "more" }

print("")
print("  [Which buttons, in which order]")

TestRunner:test("the one reader of a button list: the shipped one, the reader's own order, nothing unknown or twice", function()
    local known, shipped = { "a", "b", "c", "d" }, { "a", "b" }
    TestRunner:assertEqual(table.concat(Constants.pickedButtons(known, shipped, nil), " "), "a b")
    TestRunner:assertEqual(table.concat(Constants.pickedButtons(known, shipped, false), " "), "a b", "false: as shipped")
    TestRunner:assertEqual(table.concat(Constants.pickedButtons(known, shipped, "a"), " "), "a b", "not a list: as shipped")
    TestRunner:assertEqual(#Constants.pickedButtons(known, shipped, {}), 0, "none is a choice")
    TestRunner:assertEqual(table.concat(Constants.pickedButtons(known, shipped, { "d", "gone", "a", "d" }), " "), "d a")
    local mine = Constants.pickedButtons(known, shipped, nil)
    mine[1] = "changed"
    TestRunner:assertEqual(shipped[1], "a", "a list of the caller's own")
end)

TestRunner:test("the chat window's list: every button once, the shipped rows are of the list, each with its words", function()
    local ids = WindowButtons.listIds("chat")
    local seen = {}
    for _idx, id in ipairs(ids) do
        TestRunner:assertTrue(not seen[id], "twice in the list: " .. id)
        seen[id] = true
        local name, what = WindowButtons.words(id)
        TestRunner:assertTrue(type(name) == "string" and name ~= "" and name ~= id, "no name for " .. id)
        TestRunner:assertEqual(type(what), "string", id)
    end
    TestRunner:assertEqual(#ids, 18)
    for _idx, which in ipairs({ "shipped", "shipped_two" }) do
        local had = {}
        for _j, id in ipairs(CHAT[which]) do
            TestRunner:assertTrue(seen[id], which .. " names a button the list lacks: " .. id)
            TestRunner:assertTrue(not had[id], which .. " names a button twice: " .. id)
            had[id] = true
        end
        TestRunner:assertTrue(had.more, which .. " has More…")
        TestRunner:assertEqual(CHAT[which][#CHAT[which]], "close", which .. " ends with Close, in the window's corner")
    end
    TestRunner:assertEqual(table.concat(CHAT.shipped, " "), SHIPPED)
    TestRunner:assertEqual(WindowButtons.listName("chat"), "Chat Window Buttons")
end)

TestRunner:test("the reader's row: as shipped for the rows they set, their own list, and More… always", function()
    TestRunner:assertEqual(table.concat(WindowButtons.picked("chat", nil), " "), SHIPPED)
    TestRunner:assertEqual(table.concat(WindowButtons.picked("chat", {}), " "), SHIPPED)
    TestRunner:assertEqual(table.concat(WindowButtons.picked("chat", { chat_window_buttons = false }), " "), SHIPPED,
        "false is what Reset stores: as shipped")
    TestRunner:assertEqual(WindowButtons.rowCount(nil), 1)
    TestRunner:assertEqual(WindowButtons.rowCount({}), 1, "one row as shipped")
    TestRunner:assertEqual(WindowButtons.rowCount({ window_button_rows = 2 }), 2)
    TestRunner:assertEqual(WindowButtons.rowCount({ window_button_rows = "2" }), 2)
    TestRunner:assertEqual(WindowButtons.rowCount({ window_button_rows = 3 }), 1, "one or two")
    TestRunner:assertEqual(table.concat(WindowButtons.picked("chat", { window_button_rows = 2 }), " "),
        table.concat(CHAT.shipped_two, " "), "two rows, never arranged: what the two rows held")
    TestRunner:assertEqual(table.concat(WindowButtons.picked("chat",
        { chat_window_buttons = { "close", "copy_chat", "more", "gone" } }), " "), "close copy_chat more")
    TestRunner:assertEqual(table.concat(WindowButtons.picked("chat",
        { chat_window_buttons = { "copy_chat" } }), " "), "copy_chat more", "More… cannot be taken off")
    TestRunner:assertEqual(table.concat(WindowButtons.picked("chat", { chat_window_buttons = {} }), " "), "more")
    TestRunner:assertEqual(table.concat(WindowButtons.picked("chat",
        { window_button_rows = 2, chat_window_buttons = { "copy_chat", "more" } }), " "), "copy_chat more",
        "the reader's own list holds with two rows too")
end)

print("")
print("  [What goes where]")

local function has(ids)
    local out = {}
    for _idx, id in ipairs(ids) do out[id] = true end
    return out
end
local ALL = has(WindowButtons.listIds("chat"))
local function upTo(n)
    return function(row) return #row <= n end
end
local function laid(picked, window_has, rows, fits)
    local out, on_row = WindowButtons.layout(picked, window_has, rows, fits)
    local lines = {}
    for i, row in ipairs(out) do lines[i] = table.concat(row, " ") end
    return table.concat(lines, " | "), on_row
end

TestRunner:test("one row: the picks that fit, in the reader's order; the rest is under More…", function()
    local line, on_row = laid(WindowButtons.picked("chat", {}), ALL, 1, upTo(8))
    TestRunner:assertEqual(line, SHIPPED)
    TestRunner:assertTrue(on_row.more and on_row.copy_chat)
    TestRunner:assertTrue(not on_row.pin_star and not on_row.export_chat, "not picked: under More…")
    TestRunner:assertTrue(on_row.close)
    line, on_row = laid(NO_CLOSE, ALL, 1, upTo(8))
    TestRunner:assertEqual(line, table.concat(NO_CLOSE, " "), "a reader took Close off: it is nowhere, the corner X closes")
    TestRunner:assertTrue(not on_row.close)
end)

TestRunner:test("a row too long loses its last picks, never More… or Close", function()
    local picked = { "ask_another_question", "copy_chat", "pin_star", "tag_chat", "top", "bottom", "more", "close" }
    local line, on_row = laid(picked, ALL, 1, upTo(6))
    TestRunner:assertEqual(line, "ask_another_question copy_chat pin_star tag_chat more close")
    TestRunner:assertTrue(not on_row.top and not on_row.bottom, "what did not fit is a row of More…")
    -- More… and Close where the reader put them
    line = laid({ "more", "copy_chat", "close", "pin_star", "tag_chat", "top" }, ALL, 1, upTo(4))
    TestRunner:assertEqual(line, "more copy_chat close pin_star")
    line = laid({ "close", "more", "copy_chat", "pin_star", "tag_chat" }, ALL, 1, upTo(3))
    TestRunner:assertEqual(line, "close more copy_chat")
    -- a reader without Close on the row
    line = laid({ "copy_chat", "pin_star", "tag_chat", "top", "more" }, ALL, 1, upTo(3))
    TestRunner:assertEqual(line, "copy_chat pin_star more")
end)

TestRunner:test("a button with words gives way before an arrow does: an arrow under More… frees next to nothing", function()
    local arrows = { top = true, bottom = true }
    local function line(picked, n)
        return table.concat(WindowButtons.layout(picked, ALL, 1, upTo(n), arrows)[1], " ")
    end
    TestRunner:assertEqual(line(ROW, 7), "ask_another_question copy_chat save_to_note top bottom more close")
    TestRunner:assertEqual(line(ROW, 5), "ask_another_question top bottom more close")
    TestRunner:assertEqual(line(ROW, 3), "top more close", "no words left to take off: then an arrow")
    TestRunner:assertEqual(line(ROW, 2), "more close")
    TestRunner:assertEqual(line(NO_CLOSE, 6), "ask_another_question copy_chat save_to_note top bottom more")
    -- without the arrows' mark every pick is alike, from the row's end
    TestRunner:assertEqual((laid(ROW, ALL, 1, upTo(6))),
        "ask_another_question copy_chat save_to_note save_to_notebook more close")
end)

TestRunner:test("room for one or two buttons: More… stays, Close goes last (the corner X closes)", function()
    TestRunner:assertEqual((laid(ROW, ALL, 1, upTo(2))), "more close")
    TestRunner:assertEqual((laid(ROW, ALL, 1, upTo(1))), "more")
    TestRunner:assertEqual((laid({ "close", "more" }, ALL, 1, upTo(1))), "more")
    TestRunner:assertEqual((laid({}, ALL, 1, upTo(6))), "more", "an empty list still has the way to every button")
end)

TestRunner:test("a button the window lacks takes no place", function()
    local window_has = has({ "copy_chat", "close", "top", "export_chat", "tag_chat" })
    local line, on_row = laid(ROW, window_has, 1, upTo(6))
    TestRunner:assertEqual(line, "copy_chat top more close")
    TestRunner:assertTrue(not on_row.save_to_note)
    TestRunner:assertEqual((laid(NO_CLOSE, window_has, 1, upTo(6))), "copy_chat top more")
end)

TestRunner:test("More… is there while it would hold two buttons: nothing left, no More…; one left, that button", function()
    local picked = ROW
    local window_has = has({ "copy_chat", "close", "top" })
    TestRunner:assertEqual((laid(picked, window_has, 1, upTo(6))), "copy_chat top close")
    TestRunner:assertEqual((laid(NO_CLOSE, window_has, 1, upTo(6))), "copy_chat top",
        "Close is no row of a menu: nobody opens one to close a window")
    window_has.toggle_markdown = true
    TestRunner:assertEqual((laid(picked, window_has, 1, upTo(6))), "copy_chat top close", "the view is a row of the gear")
    window_has.export_chat = true
    local line, on_row = laid(picked, window_has, 1, upTo(6))
    TestRunner:assertEqual(line, "copy_chat top export_chat close", "at the place More… would have")
    TestRunner:assertTrue(on_row.export_chat and not on_row.more)
    TestRunner:assertEqual((laid(picked, window_has, 1, function(ids)
        for _idx, id in ipairs(ids) do
            if id == "export_chat" then return false end
        end
        return true
    end)), "copy_chat top more close", "it has no room there")
    window_has.show_reasoning = true
    TestRunner:assertEqual((laid(picked, window_has, 1, upTo(6))), "copy_chat top more close", "two are a menu")
    -- the room More… leaves is the row's
    local tight = { "copy_chat", "export_chat", "toggle_markdown", "more" }
    TestRunner:assertEqual((laid(tight, has({ "copy_chat", "export_chat", "toggle_markdown" }), 1, upTo(3))),
        "copy_chat export_chat toggle_markdown")
end)

TestRunner:test("two rows share the picks evenly: six and six, and only the second gives way to More…", function()
    local two = WindowButtons.picked("chat", { window_button_rows = 2 })
    local as_they_were = "ask_another_question copy_chat save_to_note save_to_notebook pin_star tag_chat"
        .. " | toggle_markdown toggle_highlight top bottom more close"
    TestRunner:assertEqual((laid(two, ALL, 2, upTo(6))), as_they_were, "as shipped")
    -- a wide screen, where one row would hold all twelve small: still six and six
    TestRunner:assertEqual((laid(two, ALL, 2, upTo(20))), as_they_were)
    -- a narrower window: five a row, and the second row's last picks are under More…
    local line, on_row = laid(two, ALL, 2, upTo(5))
    TestRunner:assertEqual(line, "ask_another_question copy_chat save_to_note save_to_notebook pin_star"
        .. " | tag_chat toggle_markdown toggle_highlight more close")
    TestRunner:assertTrue(not on_row.top and not on_row.bottom)
    -- a thirteenth pick: seven and six where seven have room, else six, six and one under More…
    local more = { "export_chat" }
    for _idx, id in ipairs(two) do more[#more + 1] = id end
    TestRunner:assertEqual((laid(more, ALL, 2, upTo(7))),
        "export_chat ask_another_question copy_chat save_to_note save_to_notebook pin_star tag_chat"
        .. " | toggle_markdown toggle_highlight top bottom more close")
    line, on_row = laid(more, ALL, 2, upTo(6))
    TestRunner:assertEqual(line, "export_chat ask_another_question copy_chat save_to_note save_to_notebook pin_star"
        .. " | tag_chat toggle_markdown toggle_highlight top more close")
    TestRunner:assertTrue(not on_row.bottom)
    -- a short list: two short rows, as the reader asked for two
    TestRunner:assertEqual((laid({ "copy_chat", "pin_star", "more", "close" }, ALL, 2, upTo(6))), "copy_chat pin_star | more close")
    TestRunner:assertEqual((laid({ "more" }, ALL, 2, upTo(6))), "more")
end)

print("")
print("  [How a row looks: one size of words, each button its width]")

local function defsOf(...)
    local out = {}
    for i, text in ipairs({ ... }) do out[i] = { text = text } end
    return out
end
local function sum(widths)
    local total = 0
    for _idx, w in ipairs(widths) do total = total + w end
    return total
end

TestRunner:test("the widths: a sign alone gets a finger's, the words share the rest, a longer word gets what it needs", function()
    local widths = WindowButtons.widths
    -- Stop | Background | Auto ↓ OFF | an arrow | an arrow
    local w = widths({ 60, 120, 110, 30, 30 }, { [4] = true, [5] = true }, 600, 50)
    TestRunner:assertEqual(table.concat(w, " "), "167 167 166 50 50", "even shares, the odd pixels to the first")
    TestRunner:assertEqual(sum(w), 600, "the row is as wide as its window's")
    -- one word is wider than an even share
    w = widths({ 60, 300, 110, 30, 30 }, { [4] = true, [5] = true }, 600, 50)
    TestRunner:assertEqual(table.concat(w, " "), "90 300 110 50 50",
        "what is left goes to the others, and one of them needs more than its half")
    TestRunner:assertEqual(sum(w), 600)
    -- a sign that needs more than a finger gets it
    TestRunner:assertEqual(widths({ 60, 80 }, { [2] = true }, 200, 50)[2], 80)
    -- a row of signs alone is shared evenly
    TestRunner:assertEqual(table.concat(widths({ 30, 30, 30 }, { true, true, true }, 300, 50), " "), "100 100 100")
    -- labels with no room
    TestRunner:assertEqual(widths({ 300, 200, 200 }, {}, 600, 50), nil)
    TestRunner:assertEqual(widths({ 300, 300, 30 }, { [3] = true }, 600, 50), nil, "the arrow's room counts")
    TestRunner:assertEqual(widths({ 300, 300 }, {}, 600, 50)[1], 300, "exactly enough is enough")
end)

TestRunner:test("the size: the largest at which every label stands on one line, never below the least", function()
    TestRunner:assertEqual(WindowButtons.FONT_SIZE, 16)
    TestRunner:assertEqual(WindowButtons.LEAST_FONT_SIZE, 14)
    local size, w = WindowButtons.fit(defsOf("Reply", "Copy", "Close"), 600)
    TestRunner:assertEqual(size, 16)
    TestRunner:assertEqual(sum(w), 598, "two lines between three buttons")
    -- 40 letters: 320 at 16, 300 at 15, 280 at 14
    TestRunner:assertEqual(WindowButtons.fit(defsOf(("a"):rep(20), ("b"):rep(20)), 301), 15)
    TestRunner:assertEqual(WindowButtons.fit(defsOf(("a"):rep(20), ("b"):rep(20)), 281), 14)
    size, w = WindowButtons.fit(defsOf(("a"):rep(20), ("b"):rep(20)), 280)
    TestRunner:assertTrue(size == nil and w == nil, "no room at any size")
    -- an icon alone has a size of its own and a finger's room at least, and
    -- makes no words beside it larger
    local icon = { text = "x", koa_size = 21 }
    size, w = WindowButtons.fit({ { text = "x Reply" }, icon, icon }, 600)
    TestRunner:assertEqual(size, 16)
    TestRunner:assertEqual(table.concat(w, " "), "200 199 199", "shared evenly: an icon is no narrow button")
    size, w = WindowButtons.fit({ { text = ("a"):rep(20) }, icon, icon }, 254)
    TestRunner:assertEqual(size .. " " .. table.concat(w, " "), "16 160 46 46")
    TestRunner:assertEqual((WindowButtons.fit({ { text = ("a"):rep(20) }, icon, icon }, 240)), 14, "the words give way")
    TestRunner:assertEqual(WindowButtons.fit({ icon, icon, icon }, 139), nil, "three fingers and two lines are 140")
end)

TestRunner:test("a button gets the room of every label it shows while its window stands", function()
    -- Autosaved comes after Save, by a tap: the row must hold it from the start
    local size, w = WindowButtons.fit({ { id = "save_chat", text = "Save" }, { id = "copy_chat", text = "Copy" } }, 121)
    TestRunner:assertEqual(size, 16)
    TestRunner:assertEqual(w[1], 72, "Autosaved, nine letters")
    -- a row that is no list's names its own
    size, w = WindowButtons.fit({ { text = "On", koa_words = { "On", "Off for this one" } }, { text = "Stop" } }, 161)
    TestRunner:assertTrue(size == 16 and w[1] == 128, "its longest one")
    -- a label that is worked out when the button is built
    size, w = WindowButtons.fit({ { text_func = function() return "Update to 45%" end }, { text = "a" } }, 121)
    TestRunner:assertTrue(size == 16 and w[1] == 104, "worked out")
    -- a label is measured once at each size
    local before = built_buttons
    WindowButtons.fit(defsOf("Unheard of", "Quite new"), 444)
    local first = built_buttons - before
    WindowButtons.fit(defsOf("Unheard of", "Quite new"), 333)
    TestRunner:assertTrue(first == 2 and built_buttons - before == 2, "remembered")
    -- and again on a screen of another size, where its letters are of another size (B1067)
    local screen = require("device").screen
    local had = rawget(screen, "scaleBySize")
    screen.scaleBySize = function(_self, n) return n * 2 end
    WindowButtons.needOf("Unheard of", 16)
    screen.scaleBySize = had
    TestRunner:assertEqual(built_buttons - before, 3, "measured on that screen too")
end)

TestRunner:test("a window's rows have one look: the same size on all of them, not bold, whatever a row of names needs", function()
    local rows = { defsOf("Reply", "Copy"), defsOf(("a"):rep(20), ("b"):rep(20)) }
    TestRunner:assertTrue(WindowButtons.dress(rows, 301) == rows, "in place")
    for _r, row in ipairs(rows) do
        for _i, def in ipairs(row) do
            TestRunner:assertEqual(def.font_size, 15, "the second row's size is both rows'")
            TestRunner:assertEqual(def.height, 26, "as high as a row of KOReader's, whatever size its words have")
            TestRunner:assertEqual(def.font_bold, false)
            TestRunner:assertTrue(type(def.width) == "number")
        end
    end
    -- a row whose labels fit at no size, and a row of names, make no other row
    -- small; KOReader draws each of their labels as small as it must
    rows = { defsOf("Reply", "Copy"), defsOf(("a"):rep(40), ("b"):rep(40)), {} }
    WindowButtons.dress(rows, 301)
    TestRunner:assertEqual(rows[1][1].font_size, 16)
    TestRunner:assertEqual(rows[2][1].width, nil, "KOReader's even shares")
    rows = { defsOf("Reply", "Copy"), { { text = ("a"):rep(20), koa_own_fit = true }, { text = ("b"):rep(20) } } }
    WindowButtons.dress(rows, 301)
    TestRunner:assertEqual(rows[1][1].font_size .. " " .. rows[2][1].font_size, "16 16")
    TestRunner:assertEqual(rows[2][1].width, nil)
    -- the same rows for a turned screen: the widths are worked out again
    WindowButtons.dress(rows, 601)
    TestRunner:assertEqual(rows[1][1].width, 300)
    -- an icon keeps its own size, in a row as high as every other
    rows = { { { text = "x Reply" }, { text = "x", koa_size = 21 } } }
    WindowButtons.dress(rows, 301)
    TestRunner:assertEqual(rows[1][1].font_size .. " " .. rows[1][2].font_size, "16 21")
    TestRunner:assertEqual(rows[1][1].height .. " " .. rows[1][2].height, "26 26")
    -- nothing to measure with: the window stands, at KOReader's shares
    local real = package.loaded[BUTTON]
    package.loaded[BUTTON] = { new = function() error("no such widget") end }
    rows = { defsOf("Never seen before") }
    WindowButtons.dress(rows, 301)
    package.loaded[BUTTON] = real
    TestRunner:assertTrue(rows[1][1].font_size == 16 and rows[1][1].width == nil)
end)

TestRunner:test("every window with a row of buttons takes the look from here", function()
    local viewer = source("koassistant/ui/chatgptviewer.lua")
    TestRunner:assertTrue(viewer:find("if not self._row_buttons then\n"
        .. "    WindowButtons.dress(buttons, self.width - 2 * self.button_padding)", 1, true) ~= nil,
        "the dictionary windows' rows and a page's own")
    local stream = source("koassistant/request/stream_handler.lua")
    local _a, dressed = stream:gsub("local add_arrows = dressRow%(", "")
    local _b, handed = stream:gsub("_addScrollButtons = add_arrows,", "")
    TestRunner:assertEqual(dressed .. " " .. handed, "2 2", "the waiting window's and the streaming window's")
    -- (and never its icons: Button Icons is about the windows with a finished answer)
    TestRunner:assertTrue(stream:find("WindowButtons.icons", 1, true) == nil
        and stream:find("WindowButtons.drawn", 1, true) == nil
        and stream:find("window_button_icons", 1, true) == nil, "words, whatever Button Icons says")
end)

TestRunner:test("KOReader's own fields the look relies on (the installed app's widgets)", function()
    local bundle = "/Applications/KOReader.app/Contents/koreader/frontend/ui/widget/"
    local function read(name)
        local h = io.open(bundle .. name, "r")
        if not h then return nil end
        local text = h:read("*a")
        h:close()
        return text
    end
    local button, table_, input = read("button.lua"), read("buttontable.lua"), read("inputdialog.lua")
    if not (button and table_ and input) then
        print("    (no KOReader bundle at " .. bundle .. ": the widget names are not checked)")
        return
    end
    for _idx, words in ipairs({ "text_font_size = btn_entry.font_size", "text_font_bold = btn_entry.font_bold",
            "height = btn_entry.height", "allow_hold_when_disabled = btn_entry.allow_hold_when_disabled",
            "width = btn_entry.width or default_button_width", "padding = Size.padding.buttontable",
            -- the arithmetic copied from ButtonTable: a row's width less its separators, shared evenly
            "self.width - self.sep_width * (column_cnt - 1)", "button_by_id", "getButtonById" }) do
        TestRunner:assertTrue(table_:find(words, 1, true) ~= nil, "buttontable.lua no longer has " .. words)
    end
    -- (what makes setText build a button again: ChatGPTViewer:_relabelButton)
    TestRunner:assertTrue(button:find("did_truncation_tweaks", 1, true) ~= nil)
    TestRunner:assertTrue(button:find("padding_h", 1, true) ~= nil)
    -- the dialog's arrows: added to its first row by this method, under these ids
    TestRunner:assertTrue(input:find("self:_addScrollButtons(", 1, true) ~= nil)
    TestRunner:assertTrue(input:find("function InputDialog:_addScrollButtons(nav_bar)", 1, true) ~= nil)
    TestRunner:assertTrue(input:find('id = "up"', 1, true) ~= nil and input:find('id = "down"', 1, true) ~= nil)
end)

print("")
print("  [A window's rows, and More…]")

-- A chat window as far as the rows need it: its width, its settings, and
-- every button it has, each saying when it ran. With words on its buttons,
-- which is what most of these cases read, unless the case asks for icons
local function window(features, opts)
    opts = opts or {}
    local ran = {}
    local data = { features = features or {} }
    if data.features.window_button_icons == nil then data.features.window_button_icons = false end
    local w = {
        -- (wide enough for the shipped row of these stand-in buttons, too
        -- narrow for one with words more)
        width = 470, button_padding = 0,
        render_markdown = true,
        default_hold_callback = function() ran[#ran + 1] = "hold-close" end,
        _plugin = not opts.no_plugin and {
            settings = {
                readSetting = function(_s, k) return data[k] end,
                saveSetting = function(_s, k, v) data[k] = v end,
                flush = function() end,
            },
            updateConfigFromSettings = function() end,
        } or nil,
        configuration = { features = data.features },
    }
    local function def(id, text, extra)
        local d = { id = id, text = text, callback = function() ran[#ran + 1] = id end }
        for k, v in pairs(extra or {}) do d[k] = v end
        return d
    end
    local defs = {
        def("ask_another_question", "Reply"), def("copy_chat", "Copy", { hold_callback = function() ran[#ran + 1] = "copy-hold" end }),
        def("save_to_note", "Save to Note", { enabled = false }), def("save_to_notebook", "Notebook"),
        def("pin_star", "Pin / *"), def("tag_chat", "#"),
        { id = "save_chat", text_func = function() return opts.saved and "Autosaved" or "Save" end,
          enabled_func = function() return not opts.saved end, callback = function() ran[#ran + 1] = "save_chat" end,
          hold_callback = w.default_hold_callback },
        def("export_chat", "Export"),
        def("show_reasoning", "Reasoning", { menu_when = function() return opts.reasoning == true end }),
        def("show_sources", "Sources", { menu_when = function() return opts.sources == true end }),
        def("toggle_markdown", "MD ON"), def("toggle_highlight", "Hide Highlighted Text"),
        def("top", "<<", { hold_callback = w.default_hold_callback, koa_sign = true }), def("bottom", ">>", { koa_sign = true }),
        def("close", "Close", { hold_callback = w.default_hold_callback }),
    }
    local rows = WindowButtons.rows(w, "chat", defs)
    -- the table KOReader builds from them: a button per id, each with its place
    w.button_table = {
        getButtonById = function(_bt, id)
            for _r, row in ipairs(rows) do
                for i, d in ipairs(row) do
                    if d.id == id then return { dimen = { id = id, x = i } } end
                end
            end
        end,
    }
    return w, rows, ran, data
end
local function ids(row)
    local out = {}
    for i, d in ipairs(row) do out[i] = d.id end
    return table.concat(out, " ")
end
local function fresh()
    for i = #ui.stack, 1, -1 do ui.stack[i] = nil end
    for i = #ui.shown, 1, -1 do ui.shown[i] = nil end
end

TestRunner:test("the rows a window gets: its own buttons in the reader's order, and More… where they put it", function()
    local w, rows = window()
    TestRunner:assertEqual(#rows, 1, "one row as shipped")
    TestRunner:assertEqual(ids(rows[1]), SHIPPED)
    TestRunner:assertEqual(rows[1][1].text, WindowButtons.ICONS.ask_another_question .. "  Reply", "its icon in this look too")
    TestRunner:assertEqual(rows[1][2].text .. " " .. rows[1][7].text, "Copy More…")
    TestRunner:assertTrue(w._row_buttons.on_row.more and not w._row_buttons.on_row.pin_star)
    TestRunner:assertEqual(w._row_buttons.name, "chat")
    -- one size of words, the arrows a finger wide, the row as wide as its table
    local total = 0
    for _idx, d in ipairs(rows[1]) do
        TestRunner:assertEqual(d.font_size .. " " .. tostring(d.font_bold), "16 false", d.id)
        total = total + d.width
    end
    TestRunner:assertEqual(total, 470 - 7)
    TestRunner:assertEqual(rows[1][5].width .. " " .. rows[1][6].width, "46 46")
    local w2, rows2 = window({ window_button_rows = 2 })
    TestRunner:assertEqual(#rows2, 2)
    TestRunner:assertEqual(ids(rows2[1]), "ask_another_question copy_chat save_to_note save_to_notebook pin_star tag_chat")
    TestRunner:assertEqual(ids(rows2[2]), "toggle_markdown toggle_highlight top bottom more close")
    TestRunner:assertTrue(not w2._row_buttons.on_row.save_chat, "Save is a row of More… then")
    local _w3, rows3 = window({ chat_window_buttons = { "close", "export_chat", "show_sources" } })
    TestRunner:assertEqual(ids(rows3[1]), "close export_chat show_sources more")
end)

TestRunner:test("a window with no plugin at hand follows its own copy of the settings", function()
    local _w, rows = window({ chat_window_buttons = { "top", "more" } }, { no_plugin = true })
    TestRunner:assertEqual(ids(rows[1]), "top more")
end)

TestRunner:test("More…: what a reader does with the answer and has no button on the row for, in the list's groups", function()
    fresh()
    local w, rows = window({}, { reasoning = true, sources = true })
    rows[1][7].callback()
    local menu = ui:top()
    TestRunner:assertEqual(menu._widget, "ui/widget/buttondialog")
    TestRunner:assertTrue(menu == w._more_menu)
    TestRunner:assertEqual(menu.title, nil, "no title: it hangs from its button")
    TestRunner:assertTrue(menu.shrink_unneeded_width == true)
    local lines = {}
    for i, row in ipairs(menu.buttons) do
        lines[i] = row[1] and row[1].text or "="
        TestRunner:assertTrue(#row <= 1, "a row is one button")
        if row[1] then TestRunner:assertEqual(row[1].align, "left") end
    end
    TestRunner:assertEqual(table.concat(lines, " / "),
        "Pin / ★ / # Tags / Save / Export / = / Show Reasoning / Show Sources")
    local at, below = menu.anchor()
    TestRunner:assertEqual(at.id, "more", "under its own button")
    TestRunner:assertTrue(below == true)
end)

TestRunner:test("a button with nothing to show for this chat has no row; a greyed button is a greyed row", function()
    fresh()
    local _w, rows = window({}, { saved = true })
    rows[1][7].callback()
    local menu = ui:top()
    TestRunner:assertTrue(not ui:has("Show Reasoning") and not ui:has("Show Sources"), "nothing to show: no row")
    local autosaved
    for _idx, row in ipairs(menu.buttons) do
        if row[1] and row[1].text == "Autosaved" then autosaved = row[1] end
    end
    TestRunner:assertTrue(autosaved ~= nil, "the Save button says what it says on the row")
    TestRunner:assertTrue(autosaved.enabled == false, "and is greyed as there")
    -- no empty group is left behind: Export is followed by one double line
    local lines = {}
    for i, row in ipairs(menu.buttons) do lines[i] = row[1] and row[1].text or "=" end
    TestRunner:assertEqual(table.concat(lines, " / "),
        "Pin / ★ / # Tags / Autosaved / Export")
    -- a button greyed on the row is greyed under More… as well
    fresh()
    local _w2, rows2 = window({ chat_window_buttons = { "copy_chat" } })
    rows2[1][2].callback()
    for _idx, row in ipairs(ui:top().buttons) do
        if row[1] and row[1].text == "Save to Note" then
            TestRunner:assertTrue(row[1].enabled == false, "no passage: greyed")
        end
    end
end)

TestRunner:test("a row closes the menu, then does what its button does; its long press is the button's", function()
    fresh()
    local w, rows, ran = window()
    rows[1][7].callback()
    local menu = ui:top()
    local open_when_run
    w._row_buttons.defs.export_chat.callback = function() open_when_run = ui.UIManager:isWidgetShown(menu) end
    ui:tap("Export")
    TestRunner:assertTrue(open_when_run == false, "the menu is closed before the row runs")
    TestRunner:assertEqual(ui:top(), nil)
    rows[1][7].callback()
    ui:tap("Pin / ★")
    TestRunner:assertEqual(ran[#ran], "pin_star")
    -- "hold to close everything" belongs to the bottom row's place: a menu row has none
    fresh()
    local _w2, rows2, ran2 = window({ chat_window_buttons = { "close" } })
    rows2[1][2].callback()
    local copy, without = nil, 0
    for _idx, row in ipairs(ui:top().buttons) do
        local b = row[1]
        if b and (b.text == "Save" or b.text == "⇱ First page") then
            TestRunner:assertEqual(b.hold_callback, nil, b.text .. " has no long press in the menu")
            without = without + 1
        end
        if b and b.text == "Copy" then copy = b end
    end
    TestRunner:assertEqual(without, 2)
    -- a button with a long press of its own keeps it
    copy.hold_callback()
    TestRunner:assertEqual(ran2[#ran2], "copy-hold")
    TestRunner:assertEqual(ui:top(), nil, "closed first, as for a tap")
end)

TestRunner:test("More…'s menu is the window's while it is open, and goes when the window is built again", function()
    fresh()
    local w, rows = window()
    rows[1][7].callback()
    TestRunner:assertTrue(w._more_menu ~= nil and w._more_menu == ui:top())
    ui:tapOutside()
    TestRunner:assertEqual(w._more_menu, nil, "a tap outside: closed and forgotten")
    rows[1][7].callback()
    ui:tap("Export")
    TestRunner:assertEqual(w._more_menu, nil, "a row: closed and forgotten")
    -- a window about to be built again closes it: its rows act on the old window
    rows[1][7].callback()
    local menu = ui:top()
    WindowButtons.closeMore(w)
    TestRunner:assertTrue(not ui.UIManager:isWidgetShown(menu), "closed with the window")
    TestRunner:assertEqual(w._more_menu, nil)
    WindowButtons.closeMore(w)
    TestRunner:assertEqual(ui:top(), nil, "nothing open: nothing to do")
    -- the chat window does so before it is taken down for a turned screen or another size
    local viewer = source("koassistant/ui/chatgptviewer.lua")
    local a = viewer:find("function ChatGPTViewer:_handleScreenChange(immediate)", 1, true)
    local b = viewer:find('require("koassistant.ui.window_buttons").closeMore(self)', a, true)
    local c = viewer:find("UIManager:close(self)", a, true)
    TestRunner:assertTrue(a and b and c and b < c, "the window closes its More… before itself")
end)

TestRunner:test("the gear: how the window shows its text, on the row or not, and the list of its buttons", function()
    fresh()
    local w, _rows, ran = window()
    local closed = 0
    local function close() closed = closed + 1 end
    local function words(window_)
        local out = {}
        local look, door = WindowButtons.gearRows(window_, close)
        for i, row in ipairs(look) do out[i] = row[1].text end
        return table.concat(out, " / ") .. (door and " / = / " .. door[1].text or "")
    end
    TestRunner:assertEqual(words(w), "View: Markdown / Hide Highlighted Text / = / Chat Window Buttons…",
        "the list goes by the name it has in the settings")
    w.render_markdown = false
    local look = WindowButtons.gearRows(w, close)
    TestRunner:assertEqual(look[1][1].text, "View: Plain Text", "the view the window is in")
    -- a row closes the gear's menu, then does what its button does
    local closed_when_run
    w._row_buttons.defs.toggle_highlight.callback = function() closed_when_run = closed end
    look[2][1].callback()
    TestRunner:assertEqual(closed_when_run, 1)
    look[1][1].callback()
    TestRunner:assertEqual(ran[#ran], "toggle_markdown")
    TestRunner:assertEqual(look[1][1].hold_callback, nil, "no long press where its button has none")
    -- on the row as buttons they are still there: a setting has one place
    TestRunner:assertEqual(words((window({ chat_window_buttons = { "toggle_markdown", "more" } }))),
        "View: Markdown / Hide Highlighted Text / = / Chat Window Buttons…")
    -- a window that knows no settings has no list to open; one of another kind has none of it
    TestRunner:assertEqual(words((window({}, { no_plugin = true }))), "View: Markdown / Hide Highlighted Text")
    TestRunner:assertEqual(words({}), "")
    -- every such button is one of a list, and no list has another that belongs there
    for name in pairs(WindowButtons.LISTS) do
        local n = 0
        for _idx, id in ipairs(WindowButtons.listIds(name)) do
            if WindowButtons.IN_GEAR[id] then n = n + 1 end
        end
        -- (the popup over KOReader's dictionary shows its entry one way and has no
        -- gear, and a picture is no text)
        if name == "dictionary" or name == "image" then
            TestRunner:assertEqual(n, 0)
        else
            TestRunner:assertTrue(n >= 1, name)
        end
    end
end)

TestRunner:test("what an answer came with changes no row: a More… with nothing to show for it is greyed", function()
    fresh()
    local EVERY = { "ask_another_question", "copy_chat", "save_to_note", "save_to_notebook", "pin_star", "tag_chat",
        "save_chat", "export_chat", "top", "bottom", "close" }
    local settings = { chat_window_buttons = EVERY, window_button_rows = 2 }
    local AS_PICKED = "ask_another_question copy_chat save_to_note save_to_notebook pin_star tag_chat"
        .. " | save_chat export_chat top bottom close more"
    local _w, rows = window(settings)
    TestRunner:assertEqual(ids(rows[1]) .. " | " .. ids(rows[2]), AS_PICKED)
    TestRunner:assertEqual(rows[2][6].enabled_func(), false, "no reasoning, no sources: nothing to open")
    local _w2, rows2 = window(settings, { reasoning = true })
    TestRunner:assertEqual(ids(rows2[1]) .. " | " .. ids(rows2[2]), AS_PICKED)
    TestRunner:assertEqual(rows2[2][6].enabled_func(), true)
    rows2[2][6].callback()
    TestRunner:assertEqual(table.concat(ui:texts(), " / "), "Show Reasoning")
    ui:tapOutside()
    -- the model's reasoning opened by itself: Copy, the arrows, Close
    local small = { width = 420, button_padding = 0, render_markdown = true, configuration = { features = {} } }
    local function def(id, text, sign) return { id = id, text = text, koa_sign = sign, callback = function() end } end
    local few = WindowButtons.rows(small, "result", { def("copy_cache", "Copy"), def("toggle_markdown", "MD ON"),
        def("top", "<<", true), def("bottom", ">>", true), def("close", "Close") })
    TestRunner:assertEqual(ids(few[1]), "copy_cache top bottom close")
    TestRunner:assertEqual(WindowButtons.showMore(small), nil, "no menu either")
end)

TestRunner:test("a menu opened by a button hangs from it, or from More… when the button is under More…", function()
    local w = window()
    local at = WindowButtons.anchor(w, "copy_chat")()
    TestRunner:assertEqual(at.id, "copy_chat")
    at = WindowButtons.anchor(w, "pin_star")()
    TestRunner:assertEqual(at.id, "more")
    at = WindowButtons.anchor(w, "copy_cache", "copy_chat")()
    TestRunner:assertEqual(at.id, "copy_chat", "the first of several that is there")
    TestRunner:assertEqual(WindowButtons.anchor({}, "copy_chat"), nil, "no button table: the menu stands in the middle")
    -- one that is a row of the gear's menu: from the gear, and so in a window without a More…
    w._titlebar = { left_button = { image = { dimen = { id = "gear" } } } }
    at = WindowButtons.anchor(w, "toggle_markdown")()
    TestRunner:assertEqual(at.id, "gear")
    TestRunner:assertEqual(WindowButtons.gearAnchor(w)().id, "gear")
    w.button_table = { getButtonById = function() end }
    TestRunner:assertEqual(WindowButtons.anchor(w, "export_chat")().id, "gear")
    w._titlebar = nil
    TestRunner:assertEqual(WindowButtons.anchor(w, "export_chat")(), nil)
end)

TestRunner:test("Button Icons: the row shows icons, More… and the list the icon beside its name", function()
    fresh()
    local w, rows = window({ window_button_icons = true, chat_window_buttons = { "ask_another_question", "copy_chat",
        "save_to_note", "toggle_markdown", "top", "more" } })
    local ICONS = WindowButtons.ICONS
    local texts = {}
    for i, d in ipairs(rows[1]) do texts[i] = d.text end
    TestRunner:assertEqual(table.concat(texts, "|"), ICONS.ask_another_question .. "  Reply|" .. ICONS.copy_chat .. "|"
        .. ICONS.save_to_note .. "|MD ON|<<|" .. ICONS.more, "Reply keeps its word, a state its own")
    -- words are as large as in a row of words, an icon alone is larger, and
    -- the row as high as with words
    local sizes = {}
    for i, d in ipairs(rows[1]) do
        sizes[i] = d.font_size
        TestRunner:assertEqual(d.height, 26, "one height, KOReader's own")
    end
    TestRunner:assertEqual(table.concat(sizes, " "), "16 21 21 16 18 21")
    TestRunner:assertTrue(rows[1][5].width > WindowButtons.FINGER, "among icons no button is narrower than the others")
    TestRunner:assertEqual(rows[1][3].enabled, false, "a greyed button stays greyed")
    TestRunner:assertEqual(w._row_buttons.defs.copy_chat.text, "Copy", "the window's own button is not changed")
    -- what the row shows as an icon has no words to change
    TestRunner:assertEqual(tostring(WindowButtons.showsIcon(w, "copy_chat")), "true")
    TestRunner:assertEqual(tostring(WindowButtons.showsIcon(w, "toggle_markdown")), "false")
    TestRunner:assertEqual(tostring(WindowButtons.showsIcon(w, "ask_another_question")), "false")
    TestRunner:assertEqual(tostring(WindowButtons.showsIcon({}, "copy_chat")), "false", "a window of another kind")
    TestRunner:assertEqual(tostring(WindowButtons.showsIcon((window()), "copy_chat")), "false", "a row of words")
    rows[1][6].callback()
    TestRunner:assertTrue(ui:has(ICONS.export_chat .. "  Export"), table.concat(ui:texts(), " | "))
    ui:tapOutside()
    local look = WindowButtons.gearRows(w, function() end)
    TestRunner:assertEqual(look[1][1].text .. " | " .. look[2][1].text, "View: Markdown | Hide Highlighted Text",
        "the gear's menu, whose other rows have none, stays words")
    -- every icon is a letter of the private range, where KOReader's symbols font has its glyphs
    -- (that this font has each one of them: tests/scenarios/s51_window_rows.lua)
    for id, icon in pairs(ICONS) do
        local first, second = icon:byte(1), icon:byte(2)
        TestRunner:assertTrue(#icon == 3 and (first == 0xEE or first == 0xEF and second >= 0x80 and second <= 0x93), id)
    end
end)

TestRunner:test("icons as shipped: every reader but the one who turned them off", function()
    TestRunner:assertEqual(tostring(WindowButtons.icons(nil)), "true")
    TestRunner:assertEqual(tostring(WindowButtons.icons({})), "true")
    TestRunner:assertEqual(tostring(WindowButtons.icons({ window_button_icons = true })), "true")
    TestRunner:assertEqual(tostring(WindowButtons.icons({ window_button_icons = false })), "false")
end)

TestRunner:test("what a long press says is still there when the finger has lifted, and goes at the next touch", function()
    local kept, shown = package.loaded["ui/widget/notification"], {}
    package.loaded["ui/widget/notification"] = { new = function(_class, o)
        shown[#shown + 1] = o
        -- (KOReader's: any touch takes a notice off, and goes on to the window)
        o.onGesture = function(self) self.gone = true return false end
        return o
    end }
    WindowButtons.holdNotice("First page")
    package.loaded["ui/widget/notification"] = kept
    local notice = shown[1]
    TestRunner:assertEqual(notice.text .. " " .. notice.timeout, "First page 2")
    for _idx, kind in ipairs({ "hold_pan", "hold_release" }) do
        TestRunner:assertEqual(notice:onGesture({ ges = kind }), false, "the window still gets it")
        TestRunner:assertTrue(not notice.gone, kind)
    end
    TestRunner:assertEqual(notice:onGesture({ ges = "tap" }), false)
    TestRunner:assertTrue(notice.gone == true, "the next touch")
end)

TestRunner:test("a long press on a sign says its name, unless the button has a long press of its own", function()
    local by_id, ran
    local function build(icons)
        fresh()
        local _w, rows, did = window({ window_button_icons = icons, chat_window_buttons = { "copy_chat", "save_chat",
            "export_chat", "top", "save_to_note", "close", "more" } })
        by_id, ran = {}, did
        for _idx, d in ipairs(rows[1]) do by_id[d.id] = d end
    end
    local function says(id)
        fresh()
        by_id[id].hold_callback()
        return ui:top() and ui:top().text or "nothing"
    end
    local ICONS = WindowButtons.ICONS
    build(true)
    TestRunner:assertEqual(says("export_chat"), ICONS.export_chat .. "  Export")
    -- a greyed button too: nobody could ask it otherwise
    TestRunner:assertEqual(says("save_to_note"), ICONS.save_to_note .. "  Save to Note")
    TestRunner:assertTrue(by_id.save_to_note.enabled == false and by_id.save_to_note.allow_hold_when_disabled == true)
    -- the long press that closes everything counts as none: an arrow and
    -- Save say what they are, and Close alone keeps it
    TestRunner:assertEqual(says("top"), "\u{21F1} First page")
    TestRunner:assertEqual(says("save_chat"), ICONS.save_chat .. "  Save")
    TestRunner:assertEqual(#ran, 0, table.concat(ran, " "))
    TestRunner:assertEqual(says("close"), "nothing")
    TestRunner:assertEqual(table.concat(ran, " "), "hold-close")
    -- its own list, where it has one
    TestRunner:assertEqual(says("copy_chat"), "nothing")
    TestRunner:assertEqual(table.concat(ran, " "), "hold-close copy-hold")
    -- with words on the row only the arrows have no name on them
    build(false)
    TestRunner:assertEqual(says("top"), "\u{21F1} First page")
    TestRunner:assertTrue(by_id.export_chat.hold_callback == nil, "a button with words needs none")
    TestRunner:assertTrue(by_id.save_chat.hold_callback == nil and by_id.close.hold_callback ~= nil,
        "closing everything is Close's alone in words too")
    -- (the # is what Tags has for a sign in words: not beside its icon)
    TestRunner:assertEqual(WindowButtons.withIcon("tag_chat", "# Tags", true), ICONS.tag_chat .. "  Tags")
    TestRunner:assertEqual(WindowButtons.withIcon("tag_chat", "# Tags", false), "# Tags")
end)

TestRunner:test("a notice tells of the long press three times, then never again", function()
    local _w, _rows, _ran, data = window({})
    local flushed = 0
    local plugin = { settings = {
        readSetting = function(_s, k) return data[k] end,
        saveSetting = function(_s, k, v) data[k] = v end,
        flush = function() flushed = flushed + 1 end,
    } }
    for _i = 1, WindowButtons.HOLD_HINTS do
        local text, seconds = WindowButtons.withHoldHint(plugin, "Copied")
        TestRunner:assertEqual(text .. " " .. seconds, "Copied. Hold the button for more choices. 4", "long enough to read")
    end
    TestRunner:assertEqual(select(2, WindowButtons.withHoldHint(plugin, "Copied")), 2, "the short notice as it was")
    TestRunner:assertEqual(WindowButtons.withHoldHint(plugin, "Saved as a note"), "Saved as a note", "one count for all")
    TestRunner:assertEqual(data.features._hold_hints .. " " .. flushed, "3 3", "kept over a restart, and written no more")
    TestRunner:assertEqual(WindowButtons.withHoldHint(nil, "Copied"), "Copied", "a window that knows no settings")
end)

print("")
print("  [The list: tick, order, rows]")

local function world(features)
    local data = { features = features or {} }
    -- (words, for the cases that read the rows; its own cases have icons)
    if data.features.window_button_icons == nil then data.features.window_button_icons = false end
    local flushed = 0
    local plugin = {
        settings = {
            readSetting = function(_s, k) return data[k] end,
            saveSetting = function(_s, k, v) data[k] = v end,
            flush = function() flushed = flushed + 1 end,
        },
        updateConfigFromSettings = function() end,
    }
    fresh()
    return PromptsManager:new(plugin), data, function() return flushed end, plugin
end
local function listRows(pm)
    local out = {}
    for _i, item in ipairs(pm.window_buttons_menu.item_table) do
        if item.button_id then out[#out + 1] = item.text end
    end
    return table.concat(out, " / ")
end
local function listRow(pm, id)
    for _i, item in ipairs(pm.window_buttons_menu.item_table) do
        if item.button_id == id then return item end
    end
    error("no row for the button " .. tostring(id))
end
-- (the first dial, or the one asked for)
local function dial(pm, nth)
    local left = nth or 1
    for _i, item in ipairs(pm.window_buttons_menu.item_table) do
        if not item.button_id and not item.dim then
            left = left - 1
            if left == 0 then return item end
        end
    end
    error("no dial row")
end
-- The list measures the reader's picks on the last window built since the
-- app started: none yet (the list opened from Settings after a start), or
-- one (the stand-in window above: the shipped row fits, and nothing with
-- words more)
local function noWindowYet()
    package.loaded["koassistant.ui.window_buttons"] = nil
    WindowButtons = require("koassistant.ui.window_buttons")
end
local function aWindowWasBuilt()
    noWindowYet()
    window()
end

TestRunner:test("the list: the row's buttons ticked and numbered, then the others, the rows dial, a closing line", function()
    noWindowYet()
    TestRunner:assertEqual(WindowButtons.onRow("chat", {}), nil, "nothing measured, nothing claimed")
    local pm = world()
    local closed = 0
    pm:showWindowButtonsManager("chat", function() closed = closed + 1 end)
    local menu = pm.window_buttons_menu
    TestRunner:assertEqual(menu.title, "Chat Window Buttons (8 ticked)", "no window built yet: what is ticked")
    TestRunner:assertEqual(#menu.item_table, 18 + 4, "a line of help, the buttons, the two dials, a closing line")
    TestRunner:assertEqual(menu.item_table[1].text, "✓ = on the row | Tap = toggle | Hold = move | ☰ = navigate")
    TestRunner:assertTrue(menu.item_table[1].dim == true and menu.item_table[1].button_id == nil)
    TestRunner:assertEqual(menu.item_table[#menu.item_table].text, "What is not ticked, or does not fit, is under More…")
    TestRunner:assertEqual(listRows(pm), "✓ [1] Reply / ✓ [2] Copy / ✓ [3] Save to Note / ✓ [4] Notebook / ✓ [5] ⇱ / ✓ [6] ⇲"
        .. " / ✓ [7] More… / ✓ [8] Close"
        .. " /   Pin / ★ /   # Tags /   Save / Autosaved /   Export /   Show Image /   Show Reasoning /   Show Sources"
        .. " /   → Popup /   MD ON / TXT ON /   Hide Highlighted Text")
    TestRunner:assertEqual(listRow(pm, "close").mandatory, "the X at the top closes too")
    TestRunner:assertEqual(listRow(pm, "top").mandatory, "first page")
    TestRunner:assertEqual(dial(pm).text, "Button Rows: One")
    TestRunner:assertEqual(dial(pm, 2).text, "Button Icons: Off")
    TestRunner:assertEqual(menu.close_callback ~= nil, true, "closing it tells whoever opened it")
    -- what a button is for stands at its row's right end, cut where a
    -- language or a screen leaves it no room (test_list_rows)
    local had, drawn_by = package.loaded["koassistant.ui.list_rows"], nil
    package.loaded["koassistant.ui.list_rows"] = { updateItems = function(m, page) drawn_by = { m, page } end }
    menu:updateItems(1)
    package.loaded["koassistant.ui.list_rows"] = had
    TestRunner:assertTrue(drawn_by[1] == menu and drawn_by[2] == 1)
end)

TestRunner:test("what a button is for fits beside its name on a small screen", function()
    -- (B1083: one of 61 letters filled the row. What is longer than a row's
    -- rest is cut, and half a sentence says little; the scenario
    -- s51_window_rows has the real screen)
    local function letters(s)
        local _rest, n = s:gsub("[^\128-\191]", "")
        return n
    end
    for list in pairs(WindowButtons.LISTS) do
        for _idx, id in ipairs(WindowButtons.listIds(list)) do
            local name, what = WindowButtons.words(id)
            TestRunner:assertTrue(letters(what) <= 38 and letters(name) + letters(what) <= 51,
                list .. ": " .. name .. ": " .. what .. " (" .. letters(name) .. " + " .. letters(what) .. ")")
        end
    end
end)

TestRunner:test("a tap ticks a button, placed before More… and Close, and unticks it again", function()
    noWindowYet()
    local pm, data, flushed = world()
    pm:showWindowButtonsManager("chat")
    listRow(pm, "pin_star").callback()
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Chat Window Buttons (9 ticked)")
    TestRunner:assertEqual(table.concat(data.features.chat_window_buttons, " "),
        "ask_another_question copy_chat save_to_note save_to_notebook top bottom pin_star more close")
    TestRunner:assertEqual(flushed(), 1)
    listRow(pm, "close").callback()
    TestRunner:assertEqual(table.concat(data.features.chat_window_buttons, " "),
        "ask_another_question copy_chat save_to_note save_to_notebook top bottom pin_star more",
        "Close can go: the corner X closes")
    listRow(pm, "close").callback()
    TestRunner:assertEqual(table.concat(data.features.chat_window_buttons, " "),
        "ask_another_question copy_chat save_to_note save_to_notebook top bottom pin_star more close",
        "and comes back as the last")
    listRow(pm, "pin_star").callback()
    TestRunner:assertEqual(table.concat(data.features.chat_window_buttons, " "), SHIPPED)
end)

TestRunner:test("once a window was built the list counts what is on the row, and a pick with no room says so", function()
    aWindowWasBuilt()
    local on_row = WindowButtons.onRow("chat", {})
    TestRunner:assertTrue(on_row.copy_chat and on_row.more and not on_row.pin_star)
    local pm, data = world()
    pm:showWindowButtonsManager("chat")
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Chat Window Buttons (8 on the row)")
    TestRunner:assertEqual(listRow(pm, "save_to_notebook").mandatory, "add to this book's notebook")
    -- a ninth pick: the row has no room for more words
    listRow(pm, "pin_star").callback()
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Chat Window Buttons (8 on the row)", "nine ticked, eight on the row")
    TestRunner:assertEqual(listRow(pm, "pin_star").text, "✓ [7] Pin / ★")
    TestRunner:assertEqual(listRow(pm, "pin_star").mandatory, "no room: under More…")
    TestRunner:assertEqual(listRow(pm, "save_to_notebook").mandatory, "add to this book's notebook", "the others are on the row")
    -- the view is in the gear, on the row or not
    listRow(pm, "toggle_markdown").callback()
    TestRunner:assertEqual(listRow(pm, "toggle_markdown").mandatory, "no room: in the gear")
    listRow(pm, "toggle_markdown").callback()
    -- room made: the pick is on the row
    listRow(pm, "save_to_notebook").callback()
    TestRunner:assertEqual(listRow(pm, "pin_star").text, "✓ [6] Pin / ★")
    TestRunner:assertEqual(listRow(pm, "pin_star").mandatory, "pin the answer, star the chat")
    TestRunner:assertEqual(table.concat(data.features.chat_window_buttons, " "),
        "ask_another_question copy_chat save_to_note top bottom pin_star more close")
end)

TestRunner:test("the list counts by the look its own switch gives, whichever one the open window was built in", function()
    aWindowWasBuilt()
    local pm = world()
    pm:showWindowButtonsManager("chat")
    listRow(pm, "pin_star").callback()
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Chat Window Buttons (8 on the row)", "in words a ninth has no room")
    dial(pm, 2).callback()
    TestRunner:assertEqual(dial(pm, 2).text, "Button Icons: On")
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Chat Window Buttons (9 on the row)", "among icons it has")
    TestRunner:assertEqual(listRow(pm, "pin_star").mandatory, "pin the answer, star the chat")
    dial(pm, 2).callback()
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Chat Window Buttons (8 on the row)", "and in words again it has not")
    TestRunner:assertEqual(listRow(pm, "pin_star").mandatory, "no room: under More…")
end)

TestRunner:test("a saved result's list, seen from a recap: a ticked button that window lacks is not short of room", function()
    noWindowYet()
    -- a recap's window: no Edit and no Open in Reader, which are a notebook's
    local w = { width = 420, button_padding = 0, render_markdown = true, configuration = { features = {} } }
    local function def(id, text) return { id = id, text = text, callback = function() end } end
    local function sign(id, text) return { id = id, text = text, koa_sign = true, callback = function() end } end
    WindowButtons.rows(w, "result", { def("launch_chat", "> Chat"), def("copy_cache", "Copy"),
        def("regenerate_cache", "Redo"), def("export_cache", "Export"), def("delete_cache", "Delete"),
        def("info_cache", "Info"), def("toggle_markdown", "MD ON"), sign("top", "<<"), sign("bottom", ">>"),
        def("close", "Close") })
    local on_row, had = WindowButtons.onRow("result", {})
    TestRunner:assertTrue(on_row.launch_chat and on_row.regenerate_cache and on_row.more and on_row.close)
    TestRunner:assertTrue(not on_row.edit_notebook and not had.edit_notebook, "a recap has no Edit")
    TestRunner:assertTrue(had.export_cache and not on_row.export_cache, "it has Export, under More…")
    TestRunner:assertEqual(WindowButtons.onRow("chat", {}), nil, "each kind of window is measured on its own")
    local pm, data = world()
    pm:showWindowButtonsManager("result")
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Artifact Window Buttons (7 on the row)",
        "nine ticked, seven of them this window's")
    TestRunner:assertEqual(listRow(pm, "edit_notebook").text, "✓ [4] Edit")
    TestRunner:assertEqual(listRow(pm, "edit_notebook").mandatory, "a notebook", "ticked and another kind's: its own words")
    TestRunner:assertEqual(listRow(pm, "open_reader").mandatory, "a notebook")
    TestRunner:assertEqual(listRow(pm, "info_cache").text, "  Info")
    TestRunner:assertEqual(listRow(pm, "info_cache").mandatory, "model, date, what it was made from")
    -- a pick more is on the row; the one after it leaves one button for More…,
    -- which stands in More…'s place as long as it has the room
    listRow(pm, "toggle_markdown").callback()
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Artifact Window Buttons (8 on the row)")
    TestRunner:assertEqual(table.concat(data.features.result_window_buttons, " "),
        "launch_chat copy_cache regenerate_cache edit_notebook open_reader top bottom toggle_markdown more close")
    TestRunner:assertEqual(listRow(pm, "toggle_markdown").mandatory, "Markdown or plain, also in the gear", "on the row")
    TestRunner:assertEqual(listRow(pm, "edit_notebook").mandatory, "a notebook", "still not short of room: not this window's")
    TestRunner:assertEqual(data.features.chat_window_buttons, nil, "the chat window's list is untouched")
end)

TestRunner:test("More… cannot be taken off: a tap says why and stores nothing", function()
    noWindowYet()
    local pm, data = world()
    pm:showWindowButtonsManager("chat")
    listRow(pm, "more").callback()
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/infomessage")
    TestRunner:assertEqual(ui:top().text, "More… stays: it holds every button that is not on the row.")
    TestRunner:assertEqual(data.features.chat_window_buttons, nil, "nothing stored")
end)

TestRunner:test("a hold moves a button of the row, More… too; one that is not on the row has nowhere to move", function()
    local pm, data = world()
    pm:showWindowButtonsManager("chat")
    local menu = pm.window_buttons_menu
    menu.onMenuHold(menu, listRow(pm, "more"))
    TestRunner:assertTrue(listRow(pm, "more").bold == true, "the held row is marked")
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "↑ | ↓ | To the Top | To the End")
    ui:tap("↑")
    TestRunner:assertEqual(table.concat(data.features.chat_window_buttons, " "),
        "ask_another_question copy_chat save_to_note save_to_notebook top more bottom close")
    ui:tapOutside()
    local shown = #ui.shown
    menu.onMenuHold(menu, listRow(pm, "export_chat"))
    menu.onMenuHold(menu, menu.item_table[1])
    menu.onMenuHold(menu, dial(pm))
    TestRunner:assertEqual(#ui.shown, shown, "no arrows for a button that is not on the row, the help line or the dial")
end)

TestRunner:test("Button Rows: a tap switches between one and two, and an unarranged list follows", function()
    aWindowWasBuilt()
    local pm, data = world()
    pm:showWindowButtonsManager("chat")
    dial(pm).callback()
    TestRunner:assertEqual(data.features.window_button_rows, 2)
    TestRunner:assertEqual(data.features.chat_window_buttons, nil, "the list itself is not stored by the dial")
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Chat Window Buttons (12 on the rows)")
    TestRunner:assertEqual(pm.window_buttons_menu.item_table[1].text,
        "✓ = on the rows | Tap = toggle | Hold = move | ☰ = navigate")
    TestRunner:assertEqual(dial(pm).text, "Button Rows: Two")
    TestRunner:assertTrue(listRows(pm):find("✓ [5] Pin / ★", 1, true) ~= nil, listRows(pm))
    dial(pm).callback()
    TestRunner:assertEqual(data.features.window_button_rows, 1)
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Chat Window Buttons (8 on the row)")
    -- a list the reader arranged stays theirs under both
    listRow(pm, "copy_chat").callback()
    dial(pm).callback()
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Chat Window Buttons (7 on the rows)")
end)

TestRunner:test("Button Icons: on as shipped, a tap turns them off for every window, and the list says which icon is which", function()
    aWindowWasBuilt()
    local pm, data = world()
    data.features.window_button_icons = nil
    pm:showWindowButtonsManager("chat")
    TestRunner:assertEqual(dial(pm, 2).text, "Button Icons: On")
    TestRunner:assertEqual(listRow(pm, "copy_chat").text, "✓ [2] " .. WindowButtons.ICONS.copy_chat .. "  Copy")
    TestRunner:assertEqual(listRow(pm, "toggle_markdown").text, "  MD ON / TXT ON", "one that keeps its words has none")
    dial(pm, 2).callback()
    TestRunner:assertEqual(data.features.window_button_icons, false)
    TestRunner:assertEqual(dial(pm, 2).text, "Button Icons: Off")
    TestRunner:assertEqual(listRow(pm, "copy_chat").text, "✓ [2] Copy")
    dial(pm, 2).callback()
    TestRunner:assertEqual(data.features.window_button_icons, true)
    TestRunner:assertEqual(listRow(pm, "copy_chat").text, "✓ [2] " .. WindowButtons.ICONS.copy_chat .. "  Copy")
end)

TestRunner:test("a list with no second row has one row whatever Button Rows says, and no dial for it", function()
    noWindowYet()
    WindowButtons.LISTS.small = { key = "small_window_buttons", ids = { "copy_chat", "", "more" },
        shipped = { "copy_chat", "more" } }
    TestRunner:assertEqual(WindowButtons.rowCount({ window_button_rows = 2 }, "small"), 1)
    TestRunner:assertEqual(WindowButtons.rowCount({ window_button_rows = 2 }, "chat"), 2)
    TestRunner:assertEqual(table.concat(WindowButtons.picked("small", { window_button_rows = 2 }), " "), "copy_chat more")
    local w = { width = 420, button_padding = 0, configuration = { features = { window_button_rows = 2 } } }
    local rows = WindowButtons.rows(w, "small", { { id = "copy_chat", text = "Copy" } })
    TestRunner:assertEqual(#rows, 1)
    local pm = world({ window_button_rows = 2 })
    pm:showWindowButtonsManager("small")
    TestRunner:assertEqual(dial(pm).text, "Button Icons: Off")
    TestRunner:assertEqual(pm.window_buttons_menu.item_table[1].text,
        "✓ = on the row | Tap = toggle | Hold = move | ☰ = navigate")
    WindowButtons.LISTS.small = nil
end)

TestRunner:test("the menu: Reset to defaults asks, then stores \"as shipped\", which follows Button Rows", function()
    aWindowWasBuilt()
    local pm, data = world({ chat_window_buttons = { "copy_chat" }, window_button_rows = 2 })
    pm:showWindowButtonsManager("chat")
    local first = pm.window_buttons_menu
    TestRunner:assertEqual(first.title, "Chat Window Buttons (2 on the rows)")
    first.onLeftButtonTap()
    TestRunner:assertEqual(type(ui:top().anchor), "function", "the menu hangs from its icon")
    ui:tap("Reset to defaults")
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/confirmbox")
    TestRunner:assertEqual(ui:top().text,
        "Reset Chat Window Buttons to defaults?\n\nThis restores which buttons are on the row and their order.")
    TestRunner:assertEqual(#data.features.chat_window_buttons, 1, "nothing reset before the answer")
    ui:tap("OK")
    TestRunner:assertEqual(data.features.chat_window_buttons, false, "false, never nil: a key taken out stays in the running plugin")
    TestRunner:assertEqual(data.features.window_button_rows, 2, "the rows setting is not the list's")
    TestRunner:assertTrue(pm.window_buttons_menu ~= first, "the list is shown again")
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Chat Window Buttons (12 on the rows)")
end)

TestRunner:test("from a window: the gear's row and a long press on More… open the list; a change builds the window again", function()
    fresh()
    local w, rows, _ran, data = window()
    local rebuilt = 0
    -- (the window's own way: itself, and our windows under it; test_screen_change.lua)
    w._rebuildWithThoseBelow = function()
        rebuilt = rebuilt + 1
        return true
    end
    ui.stack[#ui.stack + 1] = w   -- the window is on screen
    local managers = {}
    local saved_new = PromptsManager.new
    PromptsManager.new = function(cls, plugin)
        local pm = saved_new(cls, plugin)
        managers[#managers + 1] = pm
        return pm
    end
    local _look, door = WindowButtons.gearRows(w, function() end)
    door[1].callback()
    TestRunner:assertEqual(#managers, 1)
    local menu = managers[1].window_buttons_menu
    TestRunner:assertEqual(menu.title, "Chat Window Buttons (8 on the row)")
    -- closed with nothing changed: the window stays as it is
    menu.close_callback()
    TestRunner:assertEqual(rebuilt, 0)
    -- a long press on More… is the same door
    rows[1][7].hold_callback()
    TestRunner:assertEqual(#managers, 2)
    local pm = managers[2]
    for _i, item in ipairs(pm.window_buttons_menu.item_table) do
        if item.button_id == "pin_star" then item.callback() end
    end
    TestRunner:assertEqual(table.concat(data.features.chat_window_buttons, " "),
        "ask_another_question copy_chat save_to_note save_to_notebook top bottom pin_star more close")
    pm.window_buttons_menu.close_callback()
    TestRunner:assertEqual(rebuilt, 1, "the open window shows the new row")
    -- a window that cannot build itself again says when the change shows
    w._rebuildWithThoseBelow = function() return false end
    rows[1][7].hold_callback()
    managers[3].window_buttons_menu.item_table[2].callback()
    managers[3].window_buttons_menu.close_callback()
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/notification")
    TestRunner:assertEqual(ui:top().text, "The buttons change from the next window.")
    -- and a window that was closed meanwhile is left alone
    fresh()
    w._rebuildWithThoseBelow = function() rebuilt = rebuilt + 1 return true end
    rows[1][7].hold_callback()
    managers[4].window_buttons_menu.item_table[3].callback()
    local shown = #ui.shown
    managers[4].window_buttons_menu.close_callback()
    TestRunner:assertEqual(rebuilt, 1, "not built again")
    TestRunner:assertEqual(#ui.shown, shown, "and nothing said")
    PromptsManager.new = saved_new
end)

TestRunner:test("a window with no plugin at hand has its More…, and a long press on it does nothing", function()
    fresh()
    local _w, rows = window({}, { no_plugin = true })
    rows[1][7].callback()
    TestRunner:assertTrue(ui:has("Export"))
    ui:tapOutside()
    rows[1][7].hold_callback()
    TestRunner:assertEqual(ui:top(), nil)
end)

print("")
print("  [One menu in every list of what stands where]")

-- The rows of the open menu, "=" for a double line, "(x)" for a greyed one
local function menuRows()
    local out = {}
    for i, row in ipairs(ui:top().buttons) do
        local b = row[1]
        out[i] = not b and "=" or b.enabled == false and "(" .. b.text .. ")" or b.text
    end
    return table.concat(out, " / ")
end

TestRunner:test("the ☰ of a window's buttons, the toolbar's and the X-Ray entry page's: every list, the open one greyed", function()
    noWindowYet()
    local pm = world()
    local EVERY = "Manage Actions → / = / Highlight Menu Buttons → / Dictionary Window Buttons → / Selection Menu Buttons → / = / Chat/Action Window Buttons →"
        .. " / Toolbar Buttons → / Window Buttons → / = / Panels → / ="
        .. " / File Browser Buttons → / = / Reset to defaults"
    pm:showWindowButtonsManager("chat")
    pm.window_buttons_menu.onLeftButtonTap()
    TestRunner:assertEqual(menuRows(), EVERY)
    fresh()
    pm:showEntryButtonsManager()
    pm.entry_buttons_menu.onLeftButtonTap()
    TestRunner:assertEqual(menuRows(), EVERY)
    fresh()
    pm:showToolbarButtonsManager()
    pm.toolbar_buttons_menu.onLeftButtonTap()
    TestRunner:assertEqual(menuRows(), (EVERY:gsub("Toolbar Buttons →", "(Toolbar Buttons)")), "greyed, without the arrow")
    -- and so in every ☰ of this kind, the browsers' too: a dot is a choice's mark (● / ○)
    for _idx, rel in ipairs({ "koassistant/ui/prompts_manager.lua", "koassistant/chat/chat_history_dialog.lua",
            "koassistant/chat/notebook_manager.lua", "koassistant/artifacts/artifact_browser.lua" }) do
        TestRunner:assertTrue(source(rel):find('text = "● "', 1, true) == nil, rel)
    end
end)

TestRunner:test("Window Buttons → asks which window; the open list's own row is greyed; a pick changes the list", function()
    noWindowYet()
    local pm = world()
    pm:showWindowButtonsManager("chat")
    local first = pm.window_buttons_menu
    first.onLeftButtonTap()
    ui:tap("Window Buttons →")
    TestRunner:assertEqual(menuRows(),
        "(Chat Window Buttons) / Artifact Window Buttons / Translate Window Buttons / Image Window Buttons / Minimal Popup Buttons / Entry Page Buttons")
    TestRunner:assertEqual(type(ui:top().anchor), "function", "a submenu of the list it was opened from")
    TestRunner:assertTrue(ui.UIManager:isWidgetShown(first), "the list stays until something is picked")
    ui:tap("Translate Window Buttons")
    TestRunner:assertTrue(not ui.UIManager:isWidgetShown(first))
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Translate Window Buttons (8 ticked)")
    pm.window_buttons_menu.onLeftButtonTap()
    ui:tap("Window Buttons →")
    TestRunner:assertEqual(menuRows(),
        "Chat Window Buttons / Artifact Window Buttons / (Translate Window Buttons) / Image Window Buttons / Minimal Popup Buttons / Entry Page Buttons")
    ui:tap("Entry Page Buttons")
    TestRunner:assertTrue(pm.entry_buttons_menu ~= nil and pm.window_buttons_menu == nil)
    pm.entry_buttons_menu.onLeftButtonTap()
    ui:tap("Window Buttons →")
    TestRunner:assertEqual(menuRows(),
        "Chat Window Buttons / Artifact Window Buttons / Translate Window Buttons / Image Window Buttons / Minimal Popup Buttons / (Entry Page Buttons)")
end)

TestRunner:test("a window that opened a list hears of it once, when the reader leaves the lists", function()
    noWindowYet()
    local pm = world()
    local told = 0
    local function leave() told = told + 1 end
    -- to another list of buttons: that one has it now
    pm:showWindowButtonsManager("chat", leave)
    pm.window_buttons_menu.onLeftButtonTap()
    ui:tap("Window Buttons →")
    ui:tap("Artifact Window Buttons")
    TestRunner:assertEqual(told, 0)
    pm.window_buttons_menu.onLeftButtonTap()
    ui:tap("Toolbar Buttons →")
    TestRunner:assertEqual(told, 0)
    pm.toolbar_buttons_menu.close_callback()
    TestRunner:assertEqual(told, 1, "closed: the window can show its new row")
    -- to a list of another kind, and on from there: the last one tells (told at once,
    -- the window and its keyboard would come up over the list just opened)
    fresh()
    pm:showWindowButtonsManager("chat", leave)
    local function goOn(field, show, row)
        local real, handed = PromptsManager[show], nil
        PromptsManager[show] = function(_self, done) handed = done end
        pm[field].onLeftButtonTap()
        ui:tap(row)
        PromptsManager[show] = real
        return handed
    end
    local handed = goOn("window_buttons_menu", "showHighlightMenuManager", "Highlight Menu Buttons →")
    TestRunner:assertEqual(told, 1, "not yet")
    handed()
    TestRunner:assertEqual(told, 2, "that list's to tell")
end)

print("")
print("  [The doors and the window's own code]")

TestRunner:test("Settings: the lists' rows on one page of Menus & Buttons, their keys registered, the row count a plain setting", function()
    local Schema = require("koassistant.ui.settings_schema")
    local function find(id, items)
        for _idx, item in ipairs(items or Schema.items) do
            if item.id == id then return item end
            local below = item.items and find(id, item.items)
            if below then return below end
        end
    end
    local screen = find("window_buttons", find("menus_and_buttons").items)
    TestRunner:assertTrue(find("chat_window_buttons", screen.items) ~= nil, "on the page Window Buttons")
    local door = find("chat_window_buttons")
    TestRunner:assertEqual(door.callback, "showChatWindowButtons")
    TestRunner:assertEqual(door.keep_menu_open, true)
    local function label(item, features)
        return item.text_func({ settings = { readSetting = function() return features end } })
    end
    TestRunner:assertEqual(label(door, {}), "Chat Window Buttons: 8")
    TestRunner:assertEqual(label(door, { chat_window_buttons = { "copy_chat" } }), "Chat Window Buttons: 2")
    local rows = find("window_button_rows")
    TestRunner:assertEqual(rows.path, "features.window_button_rows")
    TestRunner:assertEqual(rows.default, 1, "one row as shipped")
    TestRunner:assertEqual(label(rows, {}), "Button Rows: One")
    TestRunner:assertEqual(label(rows, { window_button_rows = 2 }), "Button Rows: Two")
    TestRunner:assertEqual(rows.options[1].value, 1)
    TestRunner:assertEqual(rows.options[2].value, 2)
    local icons = find("window_button_icons")
    TestRunner:assertEqual(icons.path, "features.window_button_icons")
    TestRunner:assertEqual(icons.default, true, "icons as shipped")
    TestRunner:assertTrue(WindowButtons.icons({}) == true and WindowButtons.icons(nil) == true)
    TestRunner:assertTrue(WindowButtons.icons({ window_button_icons = false }) == false)
    local items = screen.items
    -- (a list per kind of window: the chat window's, a saved result's, whose
    -- own cases are in test_result_window.lua, then the translate window's,
    -- a generated image's and the popup's, whose own cases are below)
    TestRunner:assertEqual(items[#items].id, "window_button_icons")
    TestRunner:assertEqual(items[#items - 1].id, "window_button_rows")
    TestRunner:assertEqual(items[#items - 2].id, "dict_popup_buttons")
    TestRunner:assertEqual(items[#items - 3].id, "image_window_buttons")
    TestRunner:assertEqual(items[#items - 4].id, "translate_window_buttons")
    TestRunner:assertEqual(items[#items - 5].id, "result_window_buttons")
    TestRunner:assertEqual(items[1].id, "chat_window_buttons", "and nothing else on it")
    TestRunner:assertEqual(#items, 7)
    local translate = find("translate_window_buttons")
    TestRunner:assertEqual(translate.callback, "showTranslateWindowButtons")
    TestRunner:assertEqual(translate.keep_menu_open, true)
    TestRunner:assertEqual(label(translate, {}), "Translate Window Buttons: 8")
    TestRunner:assertEqual(label(translate, { chat_window_buttons = { "copy_chat" } }), "Translate Window Buttons: 8",
        "a list of its own")
    -- every list has its row: a new kind of window gets one with its list
    for name, list in pairs(WindowButtons.LISTS) do
        TestRunner:assertTrue(find(list.key, screen.items) ~= nil, "the list \"" .. name .. "\" has no row in Settings")
        local ordered = 0
        for _idx, id in ipairs(WindowButtons.ORDER) do
            if id == name then ordered = ordered + 1 end
        end
        TestRunner:assertEqual(ordered, 1, "the list \"" .. name .. "\" once in the menus' order")
    end
    local main = source("main.lua")
    TestRunner:assertTrue(main:find("function AskGPT:showChatWindowButtons(touchmenu_instance)", 1, true) ~= nil,
        "the row's method exists")
    TestRunner:assertTrue(main:find("function AskGPT:showTranslateWindowButtons(touchmenu_instance)", 1, true) ~= nil)
    TestRunner:assertTrue(main:find('showWindowButtonsManager("translate"', 1, true) ~= nil)
    local picture = find("image_window_buttons")
    TestRunner:assertEqual(picture.callback, "showImageWindowButtons")
    TestRunner:assertEqual(picture.keep_menu_open, true)
    TestRunner:assertEqual(label(picture, {}), "Image Window Buttons: 11")
    TestRunner:assertTrue(main:find("function AskGPT:showImageWindowButtons(touchmenu_instance)", 1, true) ~= nil)
    TestRunner:assertTrue(main:find('showWindowButtonsManager("image"', 1, true) ~= nil)
    local registry = source("koassistant/storage/storage_registry.lua")
    for name, list in pairs(WindowButtons.LISTS) do
        TestRunner:assertTrue(registry:find('"' .. list.key .. '",', 1, true) ~= nil, "the key of the list \"" .. name .. "\" is registered")
    end
end)

print("")
print("  [The Minimal Popup over KOReader's dictionary: a row the reader turns on]")

TestRunner:test("its list: every button once with its words, what is shipped, one row whatever Button Rows says", function()
    local LIST = WindowButtons.LISTS.dictionary
    local ids, seen = WindowButtons.listIds("dictionary"), {}
    for _idx, id in ipairs(ids) do
        TestRunner:assertTrue(not seen[id], "twice in the list: " .. id)
        seen[id] = true
        local name, what = WindowButtons.words(id)
        TestRunner:assertTrue(type(name) == "string" and name ~= "" and name ~= id, "no name for " .. id)
        TestRunner:assertTrue(type(what) == "string" and what ~= "", "nothing says what it is for: " .. id)
    end
    TestRunner:assertEqual(#ids, 12)
    for _idx, id in ipairs(LIST.shipped) do
        TestRunner:assertTrue(seen[id], "the shipped row names a button the list lacks: " .. id)
    end
    TestRunner:assertEqual(WindowButtons.listName("dictionary"), "Minimal Popup Buttons")
    local shipped = "wikipedia search translate ai_action more"
    TestRunner:assertEqual(table.concat(WindowButtons.picked("dictionary", {}), " "), shipped)
    TestRunner:assertTrue(not seen.close, "a tap outside closes a popup")
    -- Button Rows is the windows': a popup has one row
    TestRunner:assertEqual(WindowButtons.rowCount({ window_button_rows = 2 }, "chat"), 2)
    TestRunner:assertEqual(WindowButtons.rowCount({ window_button_rows = 2 }, "dictionary"), 1)
    TestRunner:assertEqual(table.concat(WindowButtons.picked("dictionary", { window_button_rows = 2 }), " "), shipped)
    TestRunner:assertEqual(table.concat(WindowButtons.picked("dictionary",
        { dict_popup_buttons = { "highlight", "gone", "wikipedia" } }), " "), "highlight wikipedia more",
        "their own list, More… always")
end)

TestRunner:test("its list's screen: no Button Rows; the switch that gives the popup its row at the foot", function()
    noWindowYet()
    local pm, data = world({ window_button_rows = 2 })
    pm:showWindowButtonsManager("dictionary")
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Minimal Popup Buttons (5 ticked)")
    TestRunner:assertEqual(pm.window_buttons_menu.item_table[1].text,
        "✓ = on the row | Tap = toggle | Hold = move | ☰ = navigate", "one row, whatever the windows have")
    TestRunner:assertEqual(listRows(pm), "✓ [1] Wikipedia / ✓ [2] Search / ✓ [3] Translate / ✓ [4] Your AI action / ✓ [5] More…"
        .. " /   AI Actions… /   Highlight /   Copy /   +Vocab /   Look Up… /   → Chat /   KOReader")
    local dials = {}
    for _i, item in ipairs(pm.window_buttons_menu.item_table) do
        if not item.button_id and not item.dim then dials[#dials + 1] = item.text end
    end
    TestRunner:assertEqual(table.concat(dials, " / "), "Buttons in the Popup: Off / Button Icons: Off")
    dial(pm).callback()
    TestRunner:assertEqual(data.features.dict_popup_row, true)
    TestRunner:assertEqual(dial(pm).text, "Buttons in the Popup: On")
    TestRunner:assertEqual(data.features.dict_popup_buttons, nil, "the list itself is not stored by the switch")
    dial(pm).callback()
    TestRunner:assertEqual(data.features.dict_popup_row, false)
    listRow(pm, "highlight").callback()
    TestRunner:assertEqual(table.concat(data.features.dict_popup_buttons, " "),
        "wikipedia search translate ai_action highlight more", "a tick stands before More…")
end)

TestRunner:test("from an open popup: a long press on More… opens the list, and the switch changed there shows the popup again too", function()
    fresh()
    local _pm, data, _flushed, plugin = world({ dict_popup_row = true })
    local rebuilt, ran = 0, {}
    local w = { width = 420, button_padding = 0, _plugin = plugin, configuration = { features = {} } }
    w._rebuildWithThoseBelow = function() rebuilt = rebuilt + 1 return true end
    local said = "Highlight"
    local rows = WindowButtons.rows(w, "dictionary", {
        { id = "wikipedia", text = "Wikipedia", callback = function() end },
        { id = "translate", text = "Translate", callback = function() end },
        { id = "highlight", text_func = function() return said end, callback = function() ran[#ran + 1] = "highlight" end },
        { id = "vocab_add", text = "+Vocab", callback = function() end, menu_when = function() return said ~= "Unhighlight" end },
        { id = "koreader_window", text = "KOReader", callback = function() end },
    })
    TestRunner:assertEqual(ids(rows[1]), "wikipedia translate more", "what this lookup has of the shipped row")
    ui.stack[#ui.stack + 1] = w
    local function lines()
        rows[1][3].callback()
        local out = {}
        for i, row in ipairs(ui:top().buttons) do out[i] = row[1] and row[1].text or "=" end
        return table.concat(out, " / ")
    end
    TestRunner:assertEqual(lines(), "Highlight / Add to vocabulary builder / Open KOReader's dictionary",
        "whole words in the menu, the mark's words as the button says them now")
    ui:tap("Highlight")
    TestRunner:assertEqual(ran[1], "highlight")
    said = "Unhighlight"
    TestRunner:assertEqual(lines(), "Unhighlight / Open KOReader's dictionary",
        "read when the menu opens, and a button with nothing left to do has no row")
    WindowButtons.closeMore(w)
    local managers, saved_new = {}, PromptsManager.new
    PromptsManager.new = function(cls, p)
        local pm = saved_new(cls, p)
        managers[#managers + 1] = pm
        return pm
    end
    rows[1][3].hold_callback()
    TestRunner:assertEqual(managers[1].window_buttons_menu.title, "Minimal Popup Buttons (3 on the row)")
    managers[1].window_buttons_menu.close_callback()
    TestRunner:assertEqual(rebuilt, 0, "closed with nothing changed")
    rows[1][3].hold_callback()
    dial(managers[2], 2).callback()
    managers[2].window_buttons_menu.close_callback()
    TestRunner:assertEqual(data.features.window_button_icons, true)
    TestRunner:assertEqual(rebuilt, 1, "Button Icons: the popup is shown again with them")
    rows[1][3].hold_callback()
    dial(managers[3]).callback()
    managers[3].window_buttons_menu.close_callback()
    PromptsManager.new = saved_new
    TestRunner:assertEqual(data.features.dict_popup_row, false)
    TestRunner:assertEqual(rebuilt, 2, "switched off: the popup is shown again, without its row")
end)

TestRunner:test("its icons: a button that is one thing has one, the reader's AI action and → Chat keep their words", function()
    local without = {}
    for _idx, id in ipairs(WindowButtons.listIds("dictionary")) do
        if not WindowButtons.ICONS[id] then without[#without + 1] = id end
    end
    TestRunner:assertEqual(table.concat(without, " "), "ai_action lookup_chat koreader_window")
    -- the mark's button is as wide as the longer of its two words from the start
    local says = "Highlight"
    local w = { width = 420, button_padding = 0,
        configuration = { features = { dict_popup_buttons = { "highlight" }, window_button_icons = false } } }
    local defs = {
        { id = "highlight", text_func = function() return says end, callback = function() end },
        { id = "copy_definition", text = "Copy", callback = function() end },
        { id = "look_up", text = "Look Up…", callback = function() end },
    }
    local width = WindowButtons.rows(w, "dictionary", defs)[1][1].width
    says = "Unhighlight"
    TestRunner:assertEqual(WindowButtons.rows(w, "dictionary", defs)[1][1].width, width)
    TestRunner:assertEqual(WindowButtons.showsIcon(w, "highlight"), false)
    w.configuration.features.window_button_icons = true
    TestRunner:assertEqual(WindowButtons.rows(w, "dictionary", defs)[1][1].text, WindowButtons.ICONS.highlight)
    TestRunner:assertEqual(WindowButtons.showsIcon(w, "highlight"), true, "its words then have nowhere to change")
end)

TestRunner:test("Settings: the switch, off as shipped, and three doors to one list", function()
    local Schema = require("koassistant.ui.settings_schema")
    local doors, switch = {}, nil
    local function walk(items, at)
        for i, item in ipairs(items or {}) do
            if item.id == "dict_popup_row" then switch = item end
            if item.id == "dict_popup_buttons" then doors[at] = { item = item, before = items[i - 1] } end
            walk(item.items, item.id)
        end
    end
    walk(Schema.items)
    TestRunner:assertEqual(switch.path, "features." .. WindowButtons.LISTS.dictionary.switch)
    TestRunner:assertEqual(switch.default, false, "an addition: off")
    TestRunner:assertEqual(switch.depends_on.id, "dictionary_in_popup", "nothing to switch while KOReader's window shows")
    TestRunner:assertTrue(doors.dictionary_koreader ~= nil and doors.dictionary_koreader.before == switch, "beside its switch")
    TestRunner:assertTrue(doors.window_buttons ~= nil, "with the other windows' lists")
    TestRunner:assertTrue(doors.minimal_popup_settings ~= nil, "with the popup's own settings")
    for _at, found in pairs(doors) do
        local door = found.item
        TestRunner:assertEqual(door.callback, "showDictPopupButtons")
        TestRunner:assertEqual(door.keep_menu_open, true)
        local function label(features)
            return door.text_func({ settings = { readSetting = function() return features end } })
        end
        TestRunner:assertEqual(label({}), "Minimal Popup Buttons: 5")
        TestRunner:assertEqual(label({ dict_popup_buttons = { "highlight" } }), "Minimal Popup Buttons: 2")
    end
    local main = source("main.lua")
    TestRunner:assertTrue(main:find("function AskGPT:showDictPopupButtons(touchmenu_instance)", 1, true) ~= nil,
        "the rows' method exists")
    TestRunner:assertTrue(main:find('showWindowButtonsManager("dictionary"', 1, true) ~= nil)
end)

TestRunner:test("the wiki's settings page counts each list's buttons as they ship", function()
    -- (its generator has the labels of rows that count written out)
    local Schema = require("koassistant.ui.settings_schema")
    local shown = {}
    local function walk(items)
        for _idx, item in ipairs(items or {}) do
            if item.id and item.text_func then
                local ok, text = pcall(item.text_func, { settings = { readSetting = function() return {} end } })
                shown[item.id] = ok and text or nil
            end
            walk(item.items)
        end
    end
    walk(Schema.items)
    local written = source("tests/tools/gen_settings_reference.lua")
    for name, list in pairs(WindowButtons.LISTS) do
        local label = written:match("\n    " .. list.key .. ' = "([^"]+)"')
        TestRunner:assertTrue(label ~= nil, list.key .. " has its label")
        TestRunner:assertEqual(label, shown[list.key], name)
    end
end)

print("")
print("  [The translate window]")

TestRunner:test("its list: every button once with its words, what is shipped, one place for the way on", function()
    local LIST = WindowButtons.LISTS.translate
    local ids, seen = WindowButtons.listIds("translate"), {}
    for _idx, id in ipairs(ids) do
        TestRunner:assertTrue(not seen[id], "twice in the list: " .. id)
        seen[id] = true
        local name, what = WindowButtons.words(id)
        TestRunner:assertTrue(type(name) == "string" and name ~= "" and name ~= id, "no name for " .. id)
        TestRunner:assertEqual(type(what), "string", id)
    end
    TestRunner:assertEqual(#ids, 15)
    for _idx, which in ipairs({ "shipped", "shipped_two" }) do
        local had = {}
        for _j, id in ipairs(LIST[which]) do
            TestRunner:assertTrue(seen[id], which .. " names a button the list lacks: " .. id)
            TestRunner:assertTrue(not had[id], which .. " names a button twice: " .. id)
            had[id] = true
        end
        TestRunner:assertTrue(had.more and LIST[which][#LIST[which]] == "close", which .. " has More…, and Close at its end")
    end
    TestRunner:assertEqual(WindowButtons.listName("translate"), "Translate Window Buttons")
    TestRunner:assertEqual(table.concat(WindowButtons.picked("translate", {}), " "),
        "expand_view copy_chat save_to_note toggle_quote top bottom more close")
    TestRunner:assertEqual(table.concat(WindowButtons.picked("translate", { translate_window_buttons = { "change_language" } }), " "),
        "change_language more")
    -- two rows, never arranged: what the two old rows held
    local has = {}
    for _idx, id in ipairs(ids) do has[id] = true end
    local rows = WindowButtons.layout(WindowButtons.picked("translate", { window_button_rows = 2 }), has, 2,
        function() return true end)
    TestRunner:assertEqual(table.concat(rows[1], " "), "expand_view copy_chat save_to_note toggle_quote")
    TestRunner:assertEqual(table.concat(rows[2], " "), "change_language toggle_markdown more close")
end)

TestRunner:test("its window: its own four buttons, the chat window's for the rest, every id of the list among them", function()
    local viewer = source("koassistant/ui/chatgptviewer.lua")
    TestRunner:assertTrue(viewer:find('require("koassistant.ui.window_buttons").rows(self, "translate", defs)', 1, true) ~= nil,
        "the translate window's rows come from the engine")
    local from = assert(viewer:find("\n  local translate_buttons = {}\n", 1, true), "its own buttons are where the test reads them")
    local to = assert(viewer:find("\n  -- A saved result's window (simple_view): every button", from, true))
    local own, count = {}, 0
    for id in viewer:sub(from, to):gmatch('\n%s+id = "([%w_]+)",') do
        if not own[id] then count = count + 1 end
        own[id] = true
    end
    TestRunner:assertEqual(count, 4, "Copy, the way on, Show Original, Language")
    -- the chat window's buttons it takes, and the three that were rows of the gear
    local chain = viewer:match("    elseif self%.translate_view then(.-)\n    else\n")
    TestRunner:assertTrue(chain ~= nil, "its branch of the chain is where the test reads it")
    for id in chain:match("local shared = (%b{})"):gmatch("([%w_]+) = true") do own[id] = true end
    TestRunner:assertTrue(chain:find("self:_chatExtraButtons()", 1, true) ~= nil)
    for id in viewer:match("function ChatGPTViewer:_chatExtraButtons%(%)(.-)\nend\n"):gmatch('id = "([%w_]+)",') do own[id] = true end
    for _idx, id in ipairs(WindowButtons.listIds("translate")) do
        if id ~= WindowButtons.MORE then
            TestRunner:assertTrue(own[id], "the window has no button with the id " .. id)
            own[id] = nil
        end
    end
    TestRunner:assertEqual(next(own), nil, "a button the list does not name would show nowhere")
end)

TestRunner:test("a button whose words change is built again, whatever window it is in; one under More… is left alone", function()
    local viewer = source("koassistant/ui/chatgptviewer.lua")
    local body = viewer:match("function ChatGPTViewer:_relabelButton%(button_id, text%)(.-)\nend\n")
    TestRunner:assertTrue(body ~= nil, "the function is where the test reads it")
    local relabel = assert((loadstring or load)("return function(self, button_id, text)" .. body .. "\nend"))()
    local said, asked
    local button = { width = 170, setText = function(b, text, width) said = { text, width, b.did_truncation_tweaks } end }
    local window = { button_table = { getButtonById = function(_bt, id)
        asked = id
        return id == "toggle_quote" and button or nil
    end } }
    relabel(window, "toggle_quote", "Hide Original")
    TestRunner:assertEqual(table.concat({ said[1], said[2], tostring(said[3]) }, " "), "Hide Original 170 true",
        "KOReader fits the new words' size only when it builds the button again")
    said = nil
    relabel(window, "toggle_markdown", "TXT ON")
    TestRunner:assertEqual(asked, "toggle_markdown")
    TestRunner:assertEqual(said, nil)
    relabel({}, "toggle_quote", "Hide Original")
    -- its three users: the view switch and the two that hide the reader's words
    local _first, uses = viewer:gsub("self:_relabelButton%(", "")
    TestRunner:assertEqual(uses, 3)
end)

TestRunner:test("relabel: a shown button's new words, redrawn where it stands; the same words change nothing", function()
    local UIManager = require("ui/uimanager")
    local real_dirty = UIManager.setDirty
    local dirty
    UIManager.setDirty = function(_ui, widget, how) dirty = { widget = widget, how = how } end
    local window, built = {}, 0
    local button = { width = 170, text = "Quick Answer: Off", show_parent = window, frame = { invert = true } }
    -- (KOReader's Button:setText, for a button that is built again: a new frame, not painted yet)
    button.setText = function(b, text)
        TestRunner:assertEqual(b.did_truncation_tweaks, true, "what makes KOReader build it again")
        built = built + 1
        b.text, b.frame = text, {}
        b[1] = b.frame
    end
    local holder = { getButtonById = function(_h, id) return id == "koa_slot_02" and button or nil end }
    local ok, err = pcall(function()
        TestRunner:assertEqual(WindowButtons.relabel(holder, "koa_slot_02", "Quick Answer: On"), true)
        TestRunner:assertEqual(button.text .. " " .. built, "Quick Answer: On 1")
        TestRunner:assertEqual(button.frame.invert, true, "a key device's cursor stays on it")
        TestRunner:assertEqual(dirty.widget == window, true, "its window draws it")
        TestRunner:assertEqual(dirty.how(), nil, "nothing refreshed before it is painted")
        button.frame.dimen = { x = 5, y = 6, w = 170, h = 40 }
        local kind, place = dirty.how()
        TestRunner:assertEqual(kind .. " " .. tostring(place == button.frame.dimen), "ui true", "and refreshes its place alone")
        dirty = nil
        TestRunner:assertEqual(WindowButtons.relabel(holder, "koa_slot_02", "Quick Answer: On"), false)
        TestRunner:assertEqual(WindowButtons.relabel(holder, "koa_slot_09", "x"), false)
        TestRunner:assertEqual(WindowButtons.relabel(nil, "koa_slot_02", "x"), false)
        TestRunner:assertEqual(tostring(dirty) .. " " .. built, "nil 1", "no window, no such button, the same words: nothing")
    end)
    UIManager.setDirty = real_dirty
    if not ok then error(err, 0) end
end)

TestRunner:test("Language: one list for the translate and the dictionary window, hanging from its button; a pick runs the same action again", function()
    -- cut from the source and run on a stand-in window
    local viewer = source("koassistant/ui/chatgptviewer.lua")
    local body = viewer:match("function ChatGPTViewer:chooseRunLanguage%(set%)(.-)\nend\n")
    TestRunner:assertTrue(body ~= nil, "the function is where the test reads it")
    local shown, closed, ran = {}, {}, nil
    local env = setmetatable({
        _ = function(s) return s end,
        UIManager = { show = function(_ui, w) shown[#shown + 1] = w end, close = function(_ui, w) closed[#closed + 1] = w end },
        Notification = { new = function(_class, o) o.notice = true return o end },
        ButtonDialog = { new = function(_class, o) return o end },
        Languages = { getDisplay = function(id) return ({ French = "Français", German = "Deutsch" })[id] or id end },
        require = function(id)
            TestRunner:assertEqual(id, "koassistant.ui.dialogs")
            return { executeDirectAction = function(ui, action, text, config, plugin, opts)
                ran = { ui = ui, action = action, text = text, config = config, plugin = plugin, opts = opts }
            end }
        end,
    }, { __index = _G })
    local text = "return function(self, set)" .. body .. "\nend"
    local chunk
    if setfenv then chunk = setfenv(assert(loadstring(text)), env) else chunk = assert(load(text, "=chooseRunLanguage", "t", env)) end
    local choose = chunk()

    local plugin = { getCombinedLanguages = function() return { "English", "French", "German" } end }
    local window = {
        original_highlighted_text = "a passage",
        configuration = { model = "m", _rerun_action = "the action", _rerun_ui = "the ui", _rerun_plugin = plugin,
            _rerun_run_variant = "quick", features = { translation_language = "French" } },
        _anchorToButton = function(_self, id) return "at " .. id end,
    }
    choose(window, function(features, lang) features.translation_language = lang end)
    local list = shown[1]
    TestRunner:assertEqual(list.title, nil, "no title: the button it hangs from names it, and a narrow list breaks one inside its words")
    TestRunner:assertEqual(list.anchor, "at change_language")
    TestRunner:assertEqual(list.shrink_unneeded_width, true)
    local words = {}
    for _idx, row in ipairs(list.buttons) do
        TestRunner:assertEqual(row[1].align, "left")
        words[#words + 1] = row[1].text
    end
    TestRunner:assertEqual(table.concat(words, " "), "English Français Deutsch", "each in its own script; a tap outside closes")

    list.buttons[3][1].callback()
    TestRunner:assertTrue(closed[1] == list and closed[2] == window, "the list closes, then the window")
    TestRunner:assertEqual(ran.config.features.translation_language, "German", "the English id")
    TestRunner:assertEqual(window.configuration.features.translation_language, "French", "for that run alone")
    TestRunner:assertEqual(ran.config.model, "m")
    TestRunner:assertEqual(ran.config._rerun_action, nil, "what cannot be copied stays out")
    TestRunner:assertEqual(ran.action .. ", " .. ran.ui .. ", " .. ran.text .. ", " .. ran.opts.run_variant,
        "the action, the ui, a passage, quick")
    TestRunner:assertTrue(ran.plugin == plugin)

    -- no languages: said, nothing opened; nothing to run again: nothing at all
    shown = {}
    plugin.getCombinedLanguages = function() return {} end
    choose(window, function() end)
    TestRunner:assertTrue(#shown == 1 and shown[1].notice == true, "it says where to set them")
    choose({ configuration = {} }, function() end)
    TestRunner:assertEqual(#shown, 1)
    -- its two users
    local _first, uses = viewer:gsub("self:chooseRunLanguage%(", "")
    TestRunner:assertEqual(uses, 2)
end)

TestRunner:test("the chat window hands its buttons to the engine: each with an id, every id of the list among them", function()
    local viewer = source("koassistant/ui/chatgptviewer.lua")
    TestRunner:assertTrue(viewer:find('require("koassistant.ui.window_buttons").rows(self, "chat", defs)', 1, true) ~= nil,
        "the chat window's rows come from the engine")
    for _idx, id in ipairs(WindowButtons.listIds("chat")) do
        if id ~= WindowButtons.MORE then
            TestRunner:assertTrue(viewer:find('id = "' .. id .. '"', 1, true) ~= nil, "the window has no button with the id " .. id)
        end
    end
    -- the gear keeps its three rows only where the window has no such buttons
    TestRunner:assertTrue(viewer:find("if not self.simple_view and not as_buttons then", 1, true) ~= nil)
    local _first, count = viewer:gsub("if not self%.simple_view and not as_buttons then", "")
    TestRunner:assertEqual(count, 2, "Export, and the two Show rows")
end)

TestRunner:test("the Save button's words and state come from one place: Autosaved, Saved, Save", function()
    -- cut from the source and run on a stand-in window
    local viewer = source("koassistant/ui/chatgptviewer.lua")
    local body = viewer:match("function ChatGPTViewer:_saveButtonState%(%)(.-)\nend\n")
    TestRunner:assertTrue(body ~= nil, "the function is where the test reads it")
    local state = assert((loadstring or load)("local _ = function(s) return s end\nreturn function(self)" .. body .. "\nend"))()
    local function of(features, saved_label)
        local words, can = state({ configuration = { features = features }, _saved_label = saved_label })
        return words .. (can and " (tap saves)" or " (grey)")
    end
    TestRunner:assertEqual(of({}), "Autosaved (grey)", "auto-save keeps every chat as shipped")
    TestRunner:assertEqual(of({ auto_save_all_chats = false }), "Save (tap saves)", "until it was saved once")
    TestRunner:assertEqual(of({ auto_save_all_chats = false, chat_saved = true }), "Autosaved (grey)")
    TestRunner:assertEqual(of({ auto_save_all_chats = false, auto_save_chats = false, chat_saved = true }), "Save (tap saves)")
    TestRunner:assertEqual(of({ auto_save_all_chats = false, auto_save_chats = false }, "Saved"), "Saved (grey)",
        "after a save by hand, wherever the button is")
    TestRunner:assertEqual(of({ storage_key = "__SKIP__" }), "Save (tap saves)", "a chat told not to save can be saved")
    TestRunner:assertEqual(of({ expanded_from_skip = true }), "Save (tap saves)")
    -- both places that save by hand leave the words on the window
    local dialogs = source("koassistant/ui/dialogs.lua")
    local _a, marks = dialogs:gsub("_saved_label = button_text", "")
    TestRunner:assertEqual(marks, 2)
end)

TestRunner:test("a window with a text box: the keyboard goes before what a button opens, and only then", function()
    local log = {}
    local window = { onCloseKeyboard = function() log[#log + 1] = "keyboard away" end }
    local function says(word) return function(arg) log[#log + 1] = word .. (arg and (" " .. arg) or "") end end
    local toggle = { callback = says("toggled"), hold_callback = says("picker") }
    local menu = { opens_menu = true, callback = says("menu"), hold_callback = says("list") }
    local plain = { callback = says("closed") }
    local rows = { { toggle, menu }, { plain } }
    local made -- the window is made after its buttons
    TestRunner:assertTrue(WindowButtons.overKeyboard(rows, function() return made end) == rows, "the same rows")
    made = window
    local function pressed(act, arg)
        log = {}
        act(arg)
        return table.concat(log, ", ")
    end
    TestRunner:assertEqual(pressed(toggle.hold_callback, "x"), "keyboard away, picker x")
    TestRunner:assertEqual(pressed(toggle.callback), "toggled", "a tap that opens nothing leaves the keyboard alone")
    TestRunner:assertEqual(pressed(menu.callback), "keyboard away, menu")
    TestRunner:assertEqual(pressed(menu.hold_callback), "keyboard away, list")
    TestRunner:assertEqual(pressed(plain.callback), "closed")
    TestRunner:assertEqual(plain.hold_callback, nil)
end)

TestRunner:test("every window with a text box and a long press hands its buttons to overKeyboard", function()
    -- the value of a box's own `buttons` (not of the menu its gear opens): up
    -- to the comma that ends it
    local function buttonsOf(box)
        local at = 0
        repeat
            local _from
            _from, at = box:find("\n%s*buttons = ", at + 1)
            if not at then return "" end
            local _s, open = box:sub(1, at):gsub("{", "")
            local _s2, closed = box:sub(1, at):gsub("}", "")
        until open - closed == 1
        local depth = 0
        for i = at + 1, #box do
            local c = box:sub(i, i)
            if c:find("[%(%{%[]") then depth = depth + 1
            elseif c:find("[%)%}%]]") then depth = depth - 1 end
            if depth < 0 or (depth == 0 and c == ",") then return box:sub(at + 1, i - 1) end
        end
        return ""
    end
    local files = io.popen('cd "' .. PLUGIN_DIR .. '" && find koassistant main.lua -name "*.lua"')
    local seen = {}
    for path in files:lines() do
        local text = source(path):gsub("%-%-[^\n]*", "")
        -- (a long text's box is made through WindowButtons.longTextBox{ ... })
        text = text:gsub("InputDialog:new%([%w_%.%(%)\"]-longTextBox%s*{", "InputDialog:new{")
        local at = 1
        while true do
            local _from, open_at = text:find("InputDialog:new%s*{", at)
            if not open_at then break end
            local rows = buttonsOf(text:match("%b{}", open_at) or "")
            -- (rows made before the box are seen by the call alone)
            if rows:find("hold_callback", 1, true) or rows:find("opens_menu", 1, true)
                    or rows:find("overKeyboard(", 1, true) then
                TestRunner:assertTrue(rows:find("overKeyboard(", 1, true) ~= nil,
                    path .. ": a text box's long press without overKeyboard")
                seen[#seen + 1] = path
            end
            at = open_at + 1
        end
    end
    files:close()
    TestRunner:assertEqual(#seen, 4, "the Reply box, the box for asking about a saved result, an action's prompt and a new action's name")
    -- the input window's rows are built by a function of their own
    local dialogs = source("koassistant/ui/dialogs.lua")
    TestRunner:assertTrue(dialogs:find("buttons = buildInputDialogButtons(),", 1, true) ~= nil)
    TestRunner:assertTrue(dialogs:find('return require("koassistant.ui.window_buttons").overKeyboard(button_rows,', 1, true) ~= nil)
    -- its buttons that open a menu on a plain tap say so: Domain, Scope (a
    -- book's, a passage's), Attach, View Artifacts, Library Scan, Items
    local _all, marked = dialogs:gsub("opens_menu = true", "")
    TestRunner:assertEqual(marked, 7)
end)

-- everything replaced goes back: one Lua process runs the whole suite
ui:restore()
UIManager.nextTick = saved_tick
package.loaded[MENU] = saved_menu
package.loaded[BUTTON] = saved_button
package.loaded[LABEL], package.loaded[FONT] = saved_label, saved_font
TestRunner:test("a long text's box: the whole screen, from its first line, with a way to scroll (B1180)", function()
    local fields = { title = "A prompt", input = "many lines" }
    TestRunner:assertTrue(WindowButtons.longTextBox(fields) == fields, "the same table")
    TestRunner:assertEqual(fields.fullscreen, true)
    TestRunner:assertEqual(fields.allow_newline, true)
    TestRunner:assertEqual(fields.cursor_at_end, false, "left to itself KOReader's full-screen box opens at the text's end")
    TestRunner:assertEqual(fields.add_nav_bar, true, "KOReader's row scrolls it and puts the keyboard away")
    TestRunner:assertEqual(fields.scroll_by_pan, true, "a drag scrolls")
    TestRunner:assertEqual(fields.title, "A prompt", "what the caller said stays")
end)

TestRunner:test("every full-screen text box of ours opens at its text's first line", function()
    -- KOReader's full-screen box measures ONE line of the text (inputdialog.lua: the stand-in it measures holds
    -- "-"), so its own rule "stay at start if overflowed" never fires there: a long prompt opened at its end
    local files = io.popen('cd "' .. PLUGIN_DIR .. '" && find koassistant main.lua -name "*.lua"')
    local boxes, through = 0, {}
    for path in files:lines() do
        local text = source(path):gsub("%-%-[^\n]*", "")
        local _text, calls = text:gsub("longTextBox%s*[{%(]", "")
        if calls > 0 and path ~= "koassistant/ui/window_buttons.lua" then through[#through + 1] = path .. " " .. calls end
        local at = 1
        while true do
            local _from, open_at = text:find("InputDialog:new%s*{", at)
            if not open_at then break end
            local box = text:match("%b{}", open_at) or ""
            if box:find("fullscreen%s*=%s*true") then
                boxes = boxes + 1
                TestRunner:assertTrue(box:find("cursor_at_end%s*=%s*false") ~= nil,
                    path .. ": a full-screen text box that opens at its text's end (WindowButtons.longTextBox)")
            end
            at = open_at + 1
        end
    end
    files:close()
    table.sort(through)
    TestRunner:assertEqual(boxes, 2, "built by hand: the notebook's editor and the old box for a behavior of one's own")
    TestRunner:assertEqual(table.concat(through, ", "),
        "koassistant/ui/action_editor.lua 2, koassistant/ui/behavior_manager.lua 1, koassistant/ui/domain_manager.lua 1",
        "an action's prompt and its own behavior text, a behavior's content, a domain's content")
end)

Screen.scaleBySize = saved_scale
for _idx, name in ipairs(MODULES) do package.loaded[name] = saved_modules[name] end

print("")
print(string.format("Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
