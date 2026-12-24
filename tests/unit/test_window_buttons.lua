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
-- A button as KOReader builds it, as far as the fit rule reads it (button.lua's
-- own steps): a label needs ten units a letter at its full size, 20. One that
-- is too wide is drawn a size smaller at a time; from the size two lines have
-- room at (16 here) it goes into a text box as soon as none of its words is
-- broken there, which is two lines for words with a space between them and one
-- small line for a single word. A box that needs a third line is cut off.
local BUTTON = "ui/widget/button"
local saved_button = package.loaded[BUTTON]
local TEXTBOX = "ui/widget/textboxwidget"
local saved_textbox = package.loaded[TEXTBOX]
local LABEL_HEIGHT, TWO_LINES = 40, 16
package.loaded[TEXTBOX] = {
    getFontSizeToFitHeight = function(_cls, height, lines) return math.floor(height / lines * 0.8) end,
}
local built_buttons = 0
package.loaded[BUTTON] = {
    new = function(_cls, o)
        built_buttons = built_buttons + 1
        o.text_font_size = 20
        o.label_container = { dimen = { h = LABEL_HEIGHT } }
        local room = o.width
        local function wide(text, size) return #text * 10 * size / 20 end
        if wide(o.text, 20) <= room then
            o.did_truncation_tweaks = false
            o.label_widget = { face = { orig_size = 20 } }
            return o
        end
        o.did_truncation_tweaks = true
        local size = 20
        while true do
            size = size - 1
            if size <= TWO_LINES then
                local lines, used, broken = 1, 0, false
                for word in o.text:gmatch("%S+") do
                    local w = wide(word, size)
                    if w > room then broken = true end
                    if used > 0 and used + wide(" ", size) + w > room then
                        lines, used = lines + 1, w
                    else
                        used = used + (used > 0 and wide(" ", size) or 0) + w
                    end
                end
                if not broken or size < 8 then
                    o.label_widget = { face = { orig_size = size }, height_overflow_show_ellipsis = true,
                        line_with_ellipsis = lines > 2 and 2 or nil }
                    return o
                end
            end
            if wide(o.text, size) <= room then
                o.label_widget = { face = { orig_size = size } }
                return o
            end
        end
    end,
}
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
local SHIPPED = "ask_another_question copy_chat save_to_note save_to_notebook more close"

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
    TestRunner:assertEqual(#ids, 17)
    for _idx, which in ipairs({ "shipped", "shipped_two" }) do
        local had = {}
        for _j, id in ipairs(CHAT[which]) do
            TestRunner:assertTrue(seen[id], which .. " names a button the list lacks: " .. id)
            TestRunner:assertTrue(not had[id], which .. " names a button twice: " .. id)
            had[id] = true
        end
        TestRunner:assertTrue(had.more, which .. " has More…")
        TestRunner:assertTrue(had.close, which .. " has Close")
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
    local line, on_row = laid(WindowButtons.picked("chat", {}), ALL, 1, upTo(6))
    TestRunner:assertEqual(line, SHIPPED)
    TestRunner:assertTrue(on_row.more and on_row.close and on_row.copy_chat)
    TestRunner:assertTrue(not on_row.pin_star and not on_row.export_chat, "not picked: under More…")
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

TestRunner:test("room for one or two buttons: More… stays, Close goes last (the corner X closes)", function()
    TestRunner:assertEqual((laid(WindowButtons.picked("chat", {}), ALL, 1, upTo(2))), "more close")
    TestRunner:assertEqual((laid(WindowButtons.picked("chat", {}), ALL, 1, upTo(1))), "more")
    TestRunner:assertEqual((laid({ "close", "more" }, ALL, 1, upTo(1))), "more")
    TestRunner:assertEqual((laid({}, ALL, 1, upTo(6))), "more", "an empty list still has the way to every button")
end)

TestRunner:test("a button the window lacks takes no place", function()
    local window_has = has({ "copy_chat", "close", "top" })
    local line, on_row = laid(WindowButtons.picked("chat", {}), window_has, 1, upTo(6))
    TestRunner:assertEqual(line, "copy_chat more close")
    TestRunner:assertTrue(not on_row.save_to_note)
end)

TestRunner:test("two rows share the picks evenly: six and six, and only the second gives way to More…", function()
    local two = WindowButtons.picked("chat", { window_button_rows = 2 })
    local as_they_were = "ask_another_question copy_chat save_to_note save_to_notebook pin_star tag_chat"
        .. " | toggle_markdown toggle_highlight top bottom more close"
    TestRunner:assertEqual((laid(two, ALL, 2, upTo(6))), as_they_were)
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
print("  [How many fit: measured on the buttons KOReader builds]")

local function defsOf(...)
    local out = {}
    for i, text in ipairs({ ... }) do out[i] = { text = text } end
    return out
end

TestRunner:test("a label at its full size fits; one drawn a little smaller too; one drawn much smaller does not", function()
    -- (the stand-in: ten units a letter; a row of n buttons 600 wide gives each (600 - (n-1)) / n)
    TestRunner:assertTrue(WindowButtons.fits(defsOf("Reply", "Copy", "Close"), 600), "full size")
    TestRunner:assertTrue(WindowButtons.fits(defsOf("Reply", "Copy", "Notebook", "More…", "Close", "Pin", "Tag"), 600),
        "Notebook at 84 for 80: full size")
    -- eight letters in 74 units: 18 of 20, nine tenths
    TestRunner:assertTrue(WindowButtons.fits(defsOf("a", "b", "c", "d", "e", "f", "g", "Notebook"), 600),
        "a little smaller is still read")
    -- eight letters in 65 units: 16 of 20, the limit itself
    TestRunner:assertTrue(WindowButtons.fits(defsOf("a", "b", "c", "d", "e", "f", "g", "h", "Notebook"), 600),
        "four fifths is the limit")
    TestRunner:assertEqual(WindowButtons.MIN_LABEL, 0.8)
end)

TestRunner:test("a single word that KOReader shrinks into its text box is as small as it is drawn", function()
    -- eight letters in 59 units: KOReader ends on a text box at 14 of 20, one line.
    -- A box is no promise of two readable lines: the first rule let this through,
    -- and a row of nine drew Notebook at half its size
    TestRunner:assertTrue(not WindowButtons.fits(defsOf("a", "b", "c", "d", "e", "f", "g", "h", "i", "Notebook"), 600),
        "three quarters is not read")
    TestRunner:assertTrue(not WindowButtons.fits(
        defsOf("a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l", "m", "n", "Notebook"), 600), "nor half")
end)

TestRunner:test("a label on two lines fits at the size KOReader gives two lines, unless it is cut off there", function()
    -- twelve letters in 99 units: two lines at 16
    TestRunner:assertTrue(WindowButtons.fits(defsOf("a", "b", "c", "d", "e", "Save to Note"), 600))
    -- in 49 units "Save" has no room on a line at 16: smaller still, which is not read
    TestRunner:assertTrue(not WindowButtons.fits(
        defsOf("a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "Save to Note"), 600))
    -- three lines' worth of words: the second line is cut off
    TestRunner:assertTrue(not WindowButtons.fits(defsOf("a", "b", "c", "d", "e", "one two three four five six seven"), 600))
    -- a screen on which two lines have room at 15 only: that is their size there, and they read
    LABEL_HEIGHT, TWO_LINES = 38, 15
    TestRunner:assertTrue(WindowButtons.fits(defsOf("a", "b", "c", "d", "e", "f", "Save to Note"), 601),
        "two lines at KOReader's own size for them")
    LABEL_HEIGHT, TWO_LINES = 40, 16
end)

TestRunner:test("a button whose words are worked out when it is built is measured by those words; one button always fits", function()
    local before = built_buttons
    TestRunner:assertTrue(WindowButtons.fits({ { text_func = function() return "A very long label of one button" end } }, 50))
    TestRunner:assertEqual(built_buttons, before, "nothing to measure for one button")
    TestRunner:assertTrue(not WindowButtons.fits({ { text = "a" }, { text_func = function() return "Extraordinarily" end } }, 100),
        "fifteen letters in 49 units")
    -- the same row at the same width is measured once
    before = built_buttons
    WindowButtons.fits(defsOf("Reply", "Copy", "Notebook"), 444)
    local first = built_buttons - before
    WindowButtons.fits(defsOf("Reply", "Copy", "Notebook"), 444)
    TestRunner:assertTrue(first > 0 and built_buttons - before == first, "remembered")
end)

TestRunner:test("the fields the rule reads are KOReader's own (the installed app's widgets)", function()
    local bundle = "/Applications/KOReader.app/Contents/koreader/frontend/ui/widget/"
    local function read(name)
        local h = io.open(bundle .. name, "r")
        if not h then return nil end
        local text = h:read("*a")
        h:close()
        return text
    end
    local button, box, table_ = read("button.lua"), read("textboxwidget.lua"), read("buttontable.lua")
    if not (button and box and table_) then
        print("    (no KOReader bundle at " .. bundle .. ": the widget names are not checked)")
        return
    end
    for _idx, name in ipairs({ "did_truncation_tweaks", "height_overflow_show_ellipsis", "orig_size", "text_font_size",
            "avoid_text_truncation", "label_container", "getFontSizeToFitHeight(reference_height, 2, 0)" }) do
        TestRunner:assertTrue(button:find(name, 1, true) ~= nil, "button.lua no longer has " .. name)
    end
    TestRunner:assertTrue(box:find("line_with_ellipsis", 1, true) ~= nil, "textboxwidget.lua no longer has line_with_ellipsis")
    TestRunner:assertTrue(box:find("has_split_inside_word", 1, true) ~= nil)
    TestRunner:assertTrue(box:find("function TextBoxWidget:getFontSizeToFitHeight(height_px, nb_lines, line_height_em", 1, true) ~= nil,
        "the size two lines have room at is asked another way now")
    -- the arithmetic copied from ButtonTable: a row's width less its separators, shared evenly
    TestRunner:assertTrue(table_:find("self.width - self.sep_width * (column_cnt - 1)", 1, true) ~= nil,
        "ButtonTable shares a row's width another way now")
    TestRunner:assertTrue(table_:find("padding = Size.padding.buttontable", 1, true) ~= nil)
    TestRunner:assertTrue(table_:find("button_by_id", 1, true) ~= nil and table_:find("getButtonById", 1, true) ~= nil)
end)

print("")
print("  [A window's rows, and More…]")

-- A chat window as far as the rows need it: its width, its settings, and
-- every button it has, each saying when it ran
local function window(features, opts)
    opts = opts or {}
    local ran = {}
    local data = { features = features or {} }
    local w = {
        -- (wide enough for six of these stand-in buttons, too narrow for seven)
        width = 420, button_padding = 0,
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
        def("toggle_markdown", "MD ON"), def("toggle_highlight", "Hide Quote"),
        def("top", "<<", { hold_callback = w.default_hold_callback }), def("bottom", ">>"),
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
    TestRunner:assertEqual(rows[1][5].text, "More…")
    TestRunner:assertTrue(w._row_buttons.on_row.more and not w._row_buttons.on_row.pin_star)
    TestRunner:assertEqual(w._row_buttons.name, "chat")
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

TestRunner:test("More…: every button not on the row, in the list's groups, then the list itself", function()
    fresh()
    local w, rows = window({}, { reasoning = true, sources = true })
    rows[1][5].callback()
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
        "Pin / ★ / # Tags / Save / Export / = / Show Reasoning / Show Sources / = / View: Markdown / Hide Quote"
        .. " / ⇱ First page / ⇲ Last page / = / Buttons in this window…")
    local at, below = menu.anchor()
    TestRunner:assertEqual(at.id, "more", "under its own button")
    TestRunner:assertTrue(below == true)
end)

TestRunner:test("a button with nothing to show for this chat has no row; a greyed button is a greyed row", function()
    fresh()
    local _w, rows = window({}, { saved = true })
    rows[1][5].callback()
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
        "Pin / ★ / # Tags / Autosaved / Export / = / View: Markdown / Hide Quote / ⇱ First page / ⇲ Last page"
        .. " / = / Buttons in this window…")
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
    rows[1][5].callback()
    local menu = ui:top()
    local open_when_run
    w._row_buttons.defs.export_chat.callback = function() open_when_run = ui.UIManager:isWidgetShown(menu) end
    ui:tap("Export")
    TestRunner:assertTrue(open_when_run == false, "the menu is closed before the row runs")
    TestRunner:assertEqual(ui:top(), nil)
    rows[1][5].callback()
    ui:tap("Pin / ★")
    TestRunner:assertEqual(ran[#ran], "pin_star")
    -- "hold to close everything" belongs to the bottom row's place: a menu row has none
    rows[1][5].callback()
    for _idx, row in ipairs(ui:top().buttons) do
        local b = row[1]
        if b and (b.text == "Save" or b.text == "⇱ First page") then
            TestRunner:assertEqual(b.hold_callback, nil, b.text .. " has no long press in the menu")
        end
    end
    ui:tapOutside()
    -- a button with a long press of its own keeps it
    fresh()
    local _w2, rows2, ran2 = window({ chat_window_buttons = { "close" } })
    rows2[1][2].callback()
    local copy
    for _idx, row in ipairs(ui:top().buttons) do
        if row[1] and row[1].text == "Copy" then copy = row[1] end
    end
    copy.hold_callback()
    TestRunner:assertEqual(ran2[#ran2], "copy-hold")
    TestRunner:assertEqual(ui:top(), nil, "closed first, as for a tap")
end)

TestRunner:test("More…'s menu is the window's while it is open, and goes when the window is built again", function()
    fresh()
    local w, rows = window()
    rows[1][5].callback()
    TestRunner:assertTrue(w._more_menu ~= nil and w._more_menu == ui:top())
    ui:tapOutside()
    TestRunner:assertEqual(w._more_menu, nil, "a tap outside: closed and forgotten")
    rows[1][5].callback()
    ui:tap("Export")
    TestRunner:assertEqual(w._more_menu, nil, "a row: closed and forgotten")
    -- a window about to be built again closes it: its rows act on the old window
    rows[1][5].callback()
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

TestRunner:test("the view's row says which view the window is in", function()
    fresh()
    local w, rows = window()
    w.render_markdown = false
    rows[1][5].callback()
    TestRunner:assertTrue(ui:has("View: Plain Text"), table.concat(ui:texts(), " | "))
    ui:tapOutside()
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
end)

print("")
print("  [The list: tick, order, rows]")

local function world(features)
    local data = { features = features or {} }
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
local function dial(pm)
    for _i, item in ipairs(pm.window_buttons_menu.item_table) do
        if not item.button_id and not item.dim then return item end
    end
    error("no dial row")
end
-- The list measures the reader's picks on the last window built since the
-- app started: none yet (the list opened from Settings after a start), or
-- one (the stand-in window above: six of its buttons fit a row)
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
    TestRunner:assertEqual(menu.title, "Chat Window Buttons (6 ticked)", "no window built yet: what is ticked")
    TestRunner:assertEqual(#menu.item_table, 17 + 3, "a line of help, the buttons, the dial, a closing line")
    TestRunner:assertEqual(menu.item_table[1].text, "✓ = on the row | Tap = toggle | Hold = move")
    TestRunner:assertTrue(menu.item_table[1].dim == true and menu.item_table[1].button_id == nil)
    TestRunner:assertEqual(menu.item_table[#menu.item_table].text, "What is not ticked, or does not fit, is under More…")
    TestRunner:assertEqual(listRows(pm), "✓ [1] Reply / ✓ [2] Copy / ✓ [3] Save to Note / ✓ [4] Notebook / ✓ [5] More… / ✓ [6] Close"
        .. " /   Pin / ★ /   # Tags /   Save / Autosaved /   Export /   Show Picture /   Show Reasoning /   Show Sources"
        .. " /   MD ON / TXT ON /   Hide Quote /   ⇱ /   ⇲")
    TestRunner:assertEqual(listRow(pm, "top").mandatory, "first page")
    TestRunner:assertEqual(dial(pm).text, "Button Rows: One")
    TestRunner:assertEqual(menu.close_callback ~= nil, true, "closing it tells whoever opened it")
end)

TestRunner:test("a tap ticks a button, placed before More… and Close, and unticks it again", function()
    noWindowYet()
    local pm, data, flushed = world()
    pm:showWindowButtonsManager("chat")
    listRow(pm, "pin_star").callback()
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Chat Window Buttons (7 ticked)")
    TestRunner:assertEqual(table.concat(data.features.chat_window_buttons, " "),
        "ask_another_question copy_chat save_to_note save_to_notebook pin_star more close")
    TestRunner:assertEqual(flushed(), 1)
    listRow(pm, "close").callback()
    TestRunner:assertEqual(table.concat(data.features.chat_window_buttons, " "),
        "ask_another_question copy_chat save_to_note save_to_notebook pin_star more", "Close can go: the corner X closes")
    listRow(pm, "close").callback()
    TestRunner:assertEqual(table.concat(data.features.chat_window_buttons, " "),
        "ask_another_question copy_chat save_to_note save_to_notebook pin_star more close", "and comes back as the last")
    listRow(pm, "pin_star").callback()
    TestRunner:assertEqual(table.concat(data.features.chat_window_buttons, " "), SHIPPED)
end)

TestRunner:test("once a window was built the list counts what is on the row, and a pick with no room says so", function()
    aWindowWasBuilt()
    local on_row = WindowButtons.onRow("chat", {})
    TestRunner:assertTrue(on_row.copy_chat and on_row.more and not on_row.pin_star)
    local pm, data = world()
    pm:showWindowButtonsManager("chat")
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Chat Window Buttons (6 on the row)")
    TestRunner:assertEqual(listRow(pm, "save_to_notebook").mandatory, "add to this book's notebook")
    -- a seventh pick: the row holds six of these buttons
    listRow(pm, "pin_star").callback()
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Chat Window Buttons (6 on the row)", "seven ticked, six on the row")
    TestRunner:assertEqual(listRow(pm, "pin_star").text, "✓ [5] Pin / ★")
    TestRunner:assertEqual(listRow(pm, "pin_star").mandatory, "no room: under More…")
    TestRunner:assertEqual(listRow(pm, "save_to_notebook").mandatory, "add to this book's notebook", "the others are on the row")
    -- room made: the pick is on the row
    listRow(pm, "save_to_notebook").callback()
    TestRunner:assertEqual(listRow(pm, "pin_star").text, "✓ [4] Pin / ★")
    TestRunner:assertEqual(listRow(pm, "pin_star").mandatory, "pin the answer, star the chat")
    TestRunner:assertEqual(table.concat(data.features.chat_window_buttons, " "),
        "ask_another_question copy_chat save_to_note pin_star more close")
end)

TestRunner:test("a saved result's list, seen from a recap: a ticked button that window lacks is not short of room", function()
    noWindowYet()
    -- a recap's window: no Edit and no Open in Reader, which are a notebook's
    local w = { width = 420, button_padding = 0, render_markdown = true, configuration = { features = {} } }
    local function def(id, text) return { id = id, text = text, callback = function() end } end
    WindowButtons.rows(w, "result", { def("launch_chat", "> Chat"), def("copy_cache", "Copy"),
        def("regenerate_cache", "Redo"), def("export_cache", "Export"), def("delete_cache", "Delete"),
        def("info_cache", "Info"), def("toggle_markdown", "MD ON"), def("top", "<<"), def("bottom", ">>"),
        def("close", "Close") })
    local on_row, had = WindowButtons.onRow("result", {})
    TestRunner:assertTrue(on_row.launch_chat and on_row.regenerate_cache and on_row.more and on_row.close)
    TestRunner:assertTrue(not on_row.edit_notebook and not had.edit_notebook, "a recap has no Edit")
    TestRunner:assertTrue(had.export_cache and not on_row.export_cache, "it has Export, under More…")
    TestRunner:assertEqual(WindowButtons.onRow("chat", {}), nil, "each kind of window is measured on its own")
    local pm, data = world()
    pm:showWindowButtonsManager("result")
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Artifact Window Buttons (5 on the row)",
        "seven ticked, five of them this window's")
    TestRunner:assertEqual(listRow(pm, "edit_notebook").text, "✓ [4] Edit")
    TestRunner:assertEqual(listRow(pm, "edit_notebook").mandatory, "a notebook", "ticked and another kind's: its own words")
    TestRunner:assertEqual(listRow(pm, "open_reader").mandatory, "a notebook")
    TestRunner:assertEqual(listRow(pm, "info_cache").text, "  Info")
    TestRunner:assertEqual(listRow(pm, "info_cache").mandatory, "model, date, what it was made from")
    -- three more picks: the row holds seven of these short buttons, so the last has no room
    listRow(pm, "export_cache").callback()
    listRow(pm, "info_cache").callback()
    listRow(pm, "delete_cache").callback()
    TestRunner:assertEqual(table.concat(data.features.result_window_buttons, " "),
        "launch_chat copy_cache regenerate_cache edit_notebook open_reader export_cache info_cache delete_cache more close")
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Artifact Window Buttons (7 on the row)")
    TestRunner:assertEqual(listRow(pm, "export_cache").mandatory, "", "on the row")
    TestRunner:assertEqual(listRow(pm, "info_cache").mandatory, "model, date, what it was made from", "on the row")
    TestRunner:assertEqual(listRow(pm, "delete_cache").mandatory, "no room: under More…")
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
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "↑ | ↓")
    ui:tap("↑")
    TestRunner:assertEqual(table.concat(data.features.chat_window_buttons, " "),
        "ask_another_question copy_chat save_to_note more save_to_notebook close")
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
    TestRunner:assertEqual(pm.window_buttons_menu.item_table[1].text, "✓ = on the rows | Tap = toggle | Hold = move")
    TestRunner:assertEqual(dial(pm).text, "Button Rows: Two")
    TestRunner:assertTrue(listRows(pm):find("✓ [5] Pin / ★", 1, true) ~= nil, listRows(pm))
    dial(pm).callback()
    TestRunner:assertEqual(data.features.window_button_rows, 1)
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Chat Window Buttons (6 on the row)")
    -- a list the reader arranged stays theirs under both
    listRow(pm, "close").callback()
    dial(pm).callback()
    TestRunner:assertEqual(pm.window_buttons_menu.title, "Chat Window Buttons (5 on the rows)")
end)

TestRunner:test("the menu: Reset to defaults asks, then stores \"as shipped\", which follows Button Rows", function()
    aWindowWasBuilt()
    local pm, data = world({ chat_window_buttons = { "copy_chat" }, window_button_rows = 2 })
    pm:showWindowButtonsManager("chat")
    local first = pm.window_buttons_menu
    TestRunner:assertEqual(first.title, "Chat Window Buttons (2 on the rows)")
    first.onLeftButtonTap()
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Reset to defaults")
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

TestRunner:test("from a window: More…'s last row and a long press on More… open the list; a change builds the window again", function()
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
    rows[1][5].callback()
    ui:tap("Buttons in this window…")
    TestRunner:assertEqual(#managers, 1)
    local menu = managers[1].window_buttons_menu
    TestRunner:assertEqual(menu.title, "Chat Window Buttons (6 on the row)")
    -- closed with nothing changed: the window stays as it is
    menu.close_callback()
    TestRunner:assertEqual(rebuilt, 0)
    -- a long press on More… is the same door
    rows[1][5].hold_callback()
    TestRunner:assertEqual(#managers, 2)
    local pm = managers[2]
    for _i, item in ipairs(pm.window_buttons_menu.item_table) do
        if item.button_id == "pin_star" then item.callback() end
    end
    TestRunner:assertEqual(table.concat(data.features.chat_window_buttons, " "),
        "ask_another_question copy_chat save_to_note save_to_notebook pin_star more close")
    pm.window_buttons_menu.close_callback()
    TestRunner:assertEqual(rebuilt, 1, "the open window shows the new row")
    -- a window that cannot build itself again says when the change shows
    w._rebuildWithThoseBelow = function() return false end
    rows[1][5].hold_callback()
    managers[3].window_buttons_menu.item_table[2].callback()
    managers[3].window_buttons_menu.close_callback()
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/notification")
    TestRunner:assertEqual(ui:top().text, "The buttons change from the next window.")
    -- and a window that was closed meanwhile is left alone
    fresh()
    w._rebuildWithThoseBelow = function() rebuilt = rebuilt + 1 return true end
    rows[1][5].hold_callback()
    managers[4].window_buttons_menu.item_table[3].callback()
    local shown = #ui.shown
    managers[4].window_buttons_menu.close_callback()
    TestRunner:assertEqual(rebuilt, 1, "not built again")
    TestRunner:assertEqual(#ui.shown, shown, "and nothing said")
    PromptsManager.new = saved_new
end)

TestRunner:test("a window with no plugin at hand has More… without the list's row, and a long press does nothing", function()
    fresh()
    local _w, rows = window({}, { no_plugin = true })
    rows[1][5].callback()
    TestRunner:assertTrue(not ui:has("Buttons in this window…"))
    ui:tapOutside()
    rows[1][5].hold_callback()
    TestRunner:assertEqual(ui:top(), nil)
end)

print("")
print("  [The doors and the window's own code]")

TestRunner:test("Settings: the lists' rows under Menus & Buttons, their keys registered, the row count a plain setting", function()
    local Schema = require("koassistant.ui.settings_schema")
    local function find(id, items)
        for _idx, item in ipairs(items or Schema.items) do
            if item.id == id then return item end
            local below = item.items and find(id, item.items)
            if below then return below end
        end
    end
    local screen = find("menus_and_buttons")
    TestRunner:assertTrue(find("chat_window_buttons", screen.items) ~= nil, "on the Menus & Buttons screen")
    local door = find("chat_window_buttons")
    TestRunner:assertEqual(door.callback, "showChatWindowButtons")
    TestRunner:assertEqual(door.keep_menu_open, true)
    local function label(item, features)
        return item.text_func({ settings = { readSetting = function() return features end } })
    end
    TestRunner:assertEqual(label(door, {}), "Chat Window Buttons: 6")
    TestRunner:assertEqual(label(door, { chat_window_buttons = { "copy_chat" } }), "Chat Window Buttons: 2")
    local rows = find("window_button_rows")
    TestRunner:assertEqual(rows.path, "features.window_button_rows")
    TestRunner:assertEqual(rows.default, 1, "one row as shipped")
    TestRunner:assertEqual(label(rows, {}), "Button Rows: One")
    TestRunner:assertEqual(label(rows, { window_button_rows = 2 }), "Button Rows: Two")
    TestRunner:assertEqual(rows.options[1].value, 1)
    TestRunner:assertEqual(rows.options[2].value, 2)
    TestRunner:assertEqual(rows.separator, true, "the group's last row")
    -- the group stands last on its screen, under its own heading
    local items = screen.items
    -- (a list per kind of window: the chat window's, a saved result's, whose
    -- own cases are in test_result_window.lua, then the translate window's)
    TestRunner:assertEqual(items[#items].id, "window_button_rows")
    TestRunner:assertEqual(items[#items - 1].id, "translate_window_buttons")
    TestRunner:assertEqual(items[#items - 2].id, "result_window_buttons")
    TestRunner:assertEqual(items[#items - 3].id, "chat_window_buttons")
    TestRunner:assertEqual(items[#items - 4].type, "header")
    local translate = find("translate_window_buttons")
    TestRunner:assertEqual(translate.callback, "showTranslateWindowButtons")
    TestRunner:assertEqual(translate.keep_menu_open, true)
    TestRunner:assertEqual(label(translate, {}), "Translate Window Buttons: 6")
    TestRunner:assertEqual(label(translate, { chat_window_buttons = { "copy_chat" } }), "Translate Window Buttons: 6",
        "a list of its own")
    -- every list has its row: a new kind of window gets one with its list
    for name, list in pairs(WindowButtons.LISTS) do
        TestRunner:assertTrue(find(list.key, screen.items) ~= nil, "the list \"" .. name .. "\" has no row in Settings")
    end
    local main = source("main.lua")
    TestRunner:assertTrue(main:find("function AskGPT:showChatWindowButtons(touchmenu_instance)", 1, true) ~= nil,
        "the row's method exists")
    TestRunner:assertTrue(main:find("function AskGPT:showTranslateWindowButtons(touchmenu_instance)", 1, true) ~= nil)
    TestRunner:assertTrue(main:find('showWindowButtonsManager("translate"', 1, true) ~= nil)
    local registry = source("koassistant/storage/storage_registry.lua")
    for name, list in pairs(WindowButtons.LISTS) do
        TestRunner:assertTrue(registry:find('"' .. list.key .. '",', 1, true) ~= nil, "the key of the list \"" .. name .. "\" is registered")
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
    TestRunner:assertEqual(#ids, 14)
    for _idx, which in ipairs({ "shipped", "shipped_two" }) do
        local had = {}
        for _j, id in ipairs(LIST[which]) do
            TestRunner:assertTrue(seen[id], which .. " names a button the list lacks: " .. id)
            TestRunner:assertTrue(not had[id], which .. " names a button twice: " .. id)
            had[id] = true
        end
        TestRunner:assertTrue(had.more and had.close, which .. " has More… and Close")
    end
    TestRunner:assertEqual(WindowButtons.listName("translate"), "Translate Window Buttons")
    TestRunner:assertEqual(table.concat(WindowButtons.picked("translate", {}), " "),
        "expand_view copy_chat save_to_note toggle_quote more close")
    TestRunner:assertEqual(table.concat(WindowButtons.picked("translate", { translate_window_buttons = { "change_language" } }), " "),
        "change_language more")
    -- two rows, never arranged: what the two old rows held, four and four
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
        local at = 1
        while true do
            local _from, open_at = text:find("InputDialog:new%s*{", at)
            if not open_at then break end
            local rows = buttonsOf(text:match("%b{}", open_at) or "")
            if rows:find("hold_callback", 1, true) or rows:find("opens_menu", 1, true) then
                TestRunner:assertTrue(rows:find("overKeyboard(", 1, true) ~= nil,
                    path .. ": a text box's long press without overKeyboard")
                seen[#seen + 1] = path
            end
            at = open_at + 1
        end
    end
    files:close()
    TestRunner:assertEqual(#seen, 2, "the Reply box and the box for asking about a saved result")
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
package.loaded[TEXTBOX] = saved_textbox
for _idx, name in ipairs(MODULES) do package.loaded[name] = saved_modules[name] end

print("")
print(string.format("Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
