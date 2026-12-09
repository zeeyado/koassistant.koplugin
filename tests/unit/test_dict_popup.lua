-- KOReader's dictionaries in the Minimal Popup (B832; the maintainer,
-- 2026-12-04: "yes we should build this. clicking through brings the real
-- window then right, jsut like clikcin thorgh to our KOA answers brings their
-- window").
--
-- Here: which lookups the popup takes, the word's place handed along from a
-- window, what it shows of a result and the turning (pure); a lookup's flow
-- on stand-ins (shown, closed, opened in KOReader's window, kept and taken
-- out, a failed show handing everything back, a word looked up inside the
-- popup, the mark's menu); main.lua's wrapper of showDict, cut from the
-- source; the two doors of the switch. The popup's own turning row is in
-- test_minimal_popup.lua; the real widgets in the real app's scenario.
--
-- Run: lua tests/unit/test_dict_popup.lua  (or lua tests/run_tests.lua --unit)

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

print("")
print(string.rep("=", 50))
print("  KOReader's dictionaries in the Minimal Popup")
print(string.rep("=", 50))

local DictPopup = require("koassistant.ui.dict_popup")
local UIManager = require("ui/uimanager")

local BOXES = { { x = 500, y = 40, w = 60, h = 20 } }
local function results(n)
    local list = {
        { dict = "First Dictionary", word = "sow", definition = "to plant seed\nto scatter" },
        { dict = "Second Dictionary", word = "sowed", definition = "<p>past of sow</p>", is_html = true },
        { dict = "Third Dictionary", word = "sow", definition = "a female pig" },
    }
    local out = {}
    for i = 1, n do out[i] = list[i] end
    return out
end

-- ── Pure ────────────────────────────────────────────────────────────────────

TestRunner:test("which lookups the popup takes: a held word with a place, answered, the switch on", function()
    local function l(over)
        local base = { on = true, boxes = BOXES, results = results(1), open_windows = 0 }
        for k, v in pairs(over or {}) do base[k] = v end
        return base
    end
    TestRunner:assertTrue(DictPopup.takes(l()), "a word held on the page")
    TestRunner:assertFalse(DictPopup.takes(l({ on = false })), "the switch off")
    TestRunner:assertFalse(DictPopup.takes(l({ on = "yes" })), "only a switch that is on")
    TestRunner:assertFalse(DictPopup.takes(l({ is_wiki = true })), "Wikipedia: KOReader's window")
    TestRunner:assertFalse(DictPopup.takes(l({ link = { a = 1 } })), "a word inside a link: that window offers to follow it")
    TestRunner:assertFalse(DictPopup.takes(l({ review = true })), "the word under the Vocabulary builder's review")
    TestRunner:assertFalse(DictPopup.takes(l({ open_windows = 1 })), "a lookup made inside KOReader's window")
    TestRunner:assertFalse(DictPopup.takes(l({ boxes = false })), "no place on the screen (the menu's search)")
    TestRunner:assertFalse(DictPopup.takes(l({ boxes = { { x = 1 } } })), "a rectangle that is not one")
    local cancelled = results(1)
    cancelled.lookup_cancelled = true
    TestRunner:assertFalse(DictPopup.takes(l({ results = cancelled })), "an interrupted lookup")
    TestRunner:assertFalse(DictPopup.takes(l({ results = { { dict = "x", no_result = true } } })),
        "no result: KOReader's window offers the next step")
    TestRunner:assertFalse(DictPopup.takes(l({ results = {} })))
    TestRunner:assertFalse(DictPopup.takes(nil))
end)

TestRunner:test("a word's place handed along from a window: this word's, a moment ago", function()
    local clean = function(text) return (text:gsub("%p", "")) end
    local spot = { boxes = BOXES, word = "lantern,", at = 100 }
    TestRunner:assertEqual(DictPopup.spotFor(spot, "lantern", 110, clean), BOXES, "the word as KOReader cleaned it")
    TestRunner:assertEqual(DictPopup.spotFor(spot, "lamp", 110, clean), nil, "another word's place is not this one's")
    TestRunner:assertEqual(DictPopup.spotFor(spot, "lantern", 100 + DictPopup.SPOT_SECONDS + 1, clean), nil, "too long ago")
    TestRunner:assertEqual(DictPopup.spotFor(spot, "lantern", 100 + DictPopup.SPOT_SECONDS, clean), BOXES)
    TestRunner:assertEqual(DictPopup.spotFor({ boxes = BOXES, at = 100 }, "lantern", 101), nil, "a place that names no word")
    TestRunner:assertEqual(DictPopup.spotFor({ boxes = {}, word = "lantern" }, "lantern", 101), nil, "no rectangle")
    TestRunner:assertEqual(DictPopup.spotFor(nil, "lantern", 101), nil)
end)

TestRunner:test("what a result shows: the definition as a note keeps it, the headword by the reader's choice", function()
    local how = { to_plain = function(h) return (h:gsub("<[^>]+>", "")) end, fold = string.lower }
    local text, from = DictPopup.entryText(results(2), 1, "sowed", {}, how)
    TestRunner:assertEqual(text, "**sow**\n\nto plant seed\n\nto scatter",
        "the headword where it is not the word (the default), each line a paragraph")
    TestRunner:assertEqual(from.dictionary, "First Dictionary")
    TestRunner:assertEqual(from.headword, "sow")
    TestRunner:assertEqual(DictPopup.entryText(results(2), 1, "sowed", { dict_note_headword = "never" }, how),
        "to plant seed\n\nto scatter", "Never: no headword")
    TestRunner:assertEqual(DictPopup.entryText(results(2), 2, "sowed", {}, how), "past of sow",
        "an HTML entry as text; its headword is the word: none")
    TestRunner:assertEqual(DictPopup.entryText(results(2), 2, "sowed", { dict_note_headword = "always" }, how),
        "**sowed**\n\npast of sow", "Always")
    TestRunner:assertEqual(DictPopup.entryText({ { dict = "x", no_result = true, definition = "nothing" } }, 1, "w", {}, how), nil)
    TestRunner:assertEqual(DictPopup.entryText({ { dict = "x", word = "w", definition = "  " } }, 1, "w", {}, how), nil)
end)

TestRunner:test("turning: one step on or back, round the ends as KOReader's window turns", function()
    TestRunner:assertEqual(DictPopup.turned(1, 3, 1), 2)
    TestRunner:assertEqual(DictPopup.turned(3, 3, 1), 1, "on from the last: the first")
    TestRunner:assertEqual(DictPopup.turned(1, 3, -1), 3, "back from the first: the last")
    TestRunner:assertEqual(DictPopup.turned(2, 3, -1), 1)
    TestRunner:assertEqual(DictPopup.turned(1, 0, 1), 1)
end)

-- ── A lookup's flow, on stand-ins ────────────────────────────────────────────
-- The popup and the chat window that draws the text are stand-ins: what the
-- popup was asked to show is recorded, and the popup stand-in shows itself
-- again through the caller's `again` as the real one does.

local VIEWER, POPUP = "koassistant.ui.chatgptviewer", "koassistant.ui.minimal_popup"
local saved_viewer, saved_popup = package.loaded[VIEWER], package.loaded[POPUP]
local asked = {}           -- every showForResponse's options, in order
local viewers = {}         -- every chat window built
local fail_show = false

local Viewer = {}
function Viewer:new(o)
    o = setmetatable(o or {}, { __index = self })
    o.freed = false
    viewers[#viewers + 1] = o
    return o
end
function Viewer:free() self.freed = true end
function Viewer:vocabularyRow() return { text = "Add to vocabulary builder", callback = function() self.vocab_added = true end } end
function Viewer:dropNote(saved) self.dropped = saved; return true end

local function popupStandIn(opts)
    local p = { opts = opts, closed = 0, reopened = 0 }
    function p:onClose() self.closed = self.closed + 1; if opts.on_close then opts.on_close() end; return true end
    function p:reopen() self.reopened = self.reopened + 1; return opts.again and opts.again(self) end
    function p:fontRow() return { text = "Popup font size", callback = function() end } end
    return p
end
local MinimalPopupStandIn = {
    showForResponse = function(opts)
        asked[#asked + 1] = opts
        if fail_show then return false end
        local p = popupStandIn(opts)
        opts._popup = p
        return true, p
    end,
}

-- KOReader's HTML to text (the shared mock's answers nothing)
local util = require("util")
local saved_to_plain = util.htmlToPlainTextIfHtml
local function useStandIns()
    util.htmlToPlainTextIfHtml = function(h) return (h:gsub("<[^>]+>", "")) end
    package.loaded[VIEWER] = Viewer
    package.loaded[POPUP] = MinimalPopupStandIn
    for i = #asked, 1, -1 do asked[i] = nil end
    for i = #viewers, 1, -1 do viewers[i] = nil end
    fail_show = false
    for i = #DictPopup.open, 1, -1 do DictPopup.open[i] = nil end
end

-- A reader with a word held on the page, and the plugin
local function reader(features)
    local log = { closed = 0, cleared = 0, windows = {}, kept = {}, ran = {}, dismissed = 0 }
    local highlight = {
        selected_text = { text = "sowed", pos0 = "p0", pos1 = "p1", sboxes = BOXES },
        clear = function() log.cleared = log.cleared + 1 end,
    }
    local dict = {
        highlight = highlight,
        cleanSelection = function(_self, word) return word end,
        dismissLookupInfo = function() log.dismissed = log.dismissed + 1 end,
    }
    local plugin = {
        ui = { document = { file = "/books/a.epub" }, dictionary = dict },
        settings = { readSetting = function() return features end },
        action_service = { getAction = function(_s, _ctx, id) return { id = id, text = "Quick Define" } end },
        keepDictionaryDefinition = function(_self, popup, part, opts)
            log.kept[#log.kept + 1] = { popup = popup, part = part, opts = opts }
            return true, { created = true, note = "x" }
        end,
        executeDictAction = function(_self, action, word, window, non_reader, book)
            log.ran[#log.ran + 1] = { action = action.id, word = word, window = window, non_reader = non_reader, book = book }
        end,
    }
    local function window(d, word, res, boxes, link, close_callback)
        log.windows[#log.windows + 1] = { dict = d, word = word, results = res, boxes = boxes, link = link,
            close_callback = close_callback, flags = {
                non_reader = d._koassistant_non_reader_lookup, book = d._koassistant_lookup_book,
                keep = d._koassistant_keep_selection, window = d._koassistant_lookup_window,
            }, highlight = d.highlight }
        d.dict_window = { changeDictionary = function(_w, index) log.turned_to = index end }
    end
    local function close_callback() log.closed = log.closed + 1 end
    return plugin, dict, window, close_callback, log
end

local ON = { dictionary_in_popup = true }

TestRunner:test("the switch off: KOReader's window, and nothing the lookup carried is touched", function()
    useStandIns()
    local plugin, dict, window, close = reader({})
    dict._koassistant_lookup_book = "/books/b.epub"
    TestRunner:assertFalse(DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close))
    TestRunner:assertEqual(#asked, 0, "no popup")
    TestRunner:assertEqual(dict._koassistant_lookup_book, "/books/b.epub", "for KOReader's window")
end)

TestRunner:test("a word held on the page: the popup beside it, KOReader keeping the word selected", function()
    useStandIns()
    local plugin, dict, window, close, log = reader(ON)
    TestRunner:assertTrue(DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close))
    local o = asked[1]
    TestRunner:assertEqual(o.text, "**sow**\n\nto plant seed\n\nto scatter", "the first dictionary's entry")
    TestRunner:assertEqual(o.word_boxes, BOXES, "beside the word")
    TestRunner:assertEqual(o.selection_data.text, "sowed", "the word's passage")
    TestRunner:assertEqual(o.marked, true, "KOReader marks it: no mark of the popup's own over it")
    TestRunner:assertTrue(o.keep ~= nil, "the + to keep it")
    TestRunner:assertEqual(o.turn.index, 1)
    TestRunner:assertEqual(o.turn.count, 2, "two dictionaries to turn through")
    TestRunner:assertEqual(o.viewer.compact_view, true, "drawn by a dictionary window (Text Mode for Dictionary)")
    TestRunner:assertEqual(o.viewer.configuration.features.minimal_buttons, true)
    TestRunner:assertEqual(log.dismissed, 1, "KOReader's 'Looking up' notice goes, as its window takes it")
    TestRunner:assertEqual(log.cleared, 0, "the word stays selected")
    TestRunner:assertEqual(#DictPopup.open, 1)
    -- a run on words held in the definition is told it is an entry of the reader's dictionary
    local described = o.viewer.describe_window()
    TestRunner:assertEqual(described.kind, "dictionary")
    TestRunner:assertEqual(described.title, "First Dictionary")
    -- a tap outside: the selection comes off at once, the lookup's close callback runs
    o._popup:onClose()
    TestRunner:assertEqual(log.cleared, 1, "KOReader's selection of the word comes off")
    TestRunner:assertEqual(log.closed, 1, "the lookup's close callback")
    TestRunner:assertEqual(#DictPopup.open, 0)
    TestRunner:assertTrue(viewers[1].freed, "the drawing window is let go")
    TestRunner:assertEqual(#log.windows, 0, "KOReader's window never opened")
end)

TestRunner:test("turning: the next dictionary in a popup at the same place, kept or not as it is", function()
    useStandIns()
    local plugin, dict, window, close, log = reader(ON)
    DictPopup.take(plugin, dict, window, "sowed", results(3), BOXES, nil, close)
    asked[1].turn.go(2, asked[1]._popup)
    TestRunner:assertEqual(asked[1]._popup.reopened, 1, "the popup shows itself again")
    TestRunner:assertEqual(asked[2].text, "past of sow", "the second dictionary's entry")
    TestRunner:assertEqual(asked[2].turn.index, 2)
    TestRunner:assertEqual(asked[2].word_boxes, BOXES, "at the same place")
    TestRunner:assertTrue(viewers[1].freed, "the first entry's drawing window is let go")
    -- a font size change shows the same entry again the same way
    asked[2]._popup:reopen()
    TestRunner:assertEqual(asked[3].text, "past of sow")
    TestRunner:assertEqual(log.closed, 0, "turning ends nothing")
    TestRunner:assertEqual(log.cleared, 0)
end)

TestRunner:test("a tap inside: KOReader's window for the same lookup, at the entry shown, with all it carried", function()
    useStandIns()
    local plugin, dict, window, close, log = reader(ON)
    dict._koassistant_non_reader_lookup = true
    dict._koassistant_lookup_book = "/books/b.epub"
    dict._koassistant_lookup_window = { kind = "chat", for_word = "sowed", at = os.time() }
    local highlight = dict.highlight
    DictPopup.take(plugin, dict, window, "sowed", results(3), BOXES, nil, close)
    TestRunner:assertEqual(dict._koassistant_lookup_book, nil, "the popup's while it shows")
    asked[1].turn.go(3, asked[1]._popup)
    dict.highlight = nil  -- (another lookup's, meanwhile)
    asked[2].on_expand()
    local w = log.windows[1]
    TestRunner:assertTrue(w ~= nil, "KOReader's window")
    TestRunner:assertEqual(w.word, "sowed")
    TestRunner:assertEqual(w.boxes, BOXES)
    TestRunner:assertEqual(w.close_callback, close, "the lookup's close callback is that window's now")
    TestRunner:assertEqual(w.highlight, highlight, "and KOReader's selection of the word")
    TestRunner:assertEqual(w.flags.non_reader, true)
    TestRunner:assertEqual(w.flags.book, "/books/b.epub")
    TestRunner:assertEqual(w.flags.window.kind, "chat", "the window the word stands in")
    TestRunner:assertEqual(log.turned_to, 3, "at the entry the popup showed")
    TestRunner:assertEqual(log.cleared, 0, "nothing cleared: that window's close does it")
    TestRunner:assertEqual(log.closed, 0)
    TestRunner:assertEqual(#DictPopup.open, 0)
end)

TestRunner:test("a popup closed by other code: its lookup leaves the open popups, nothing else is touched", function()
    useStandIns()
    local plugin, dict, window, close, log = reader(ON)
    DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close)
    local first = asked[1]
    first.turn.go(2, first._popup)
    first.on_gone(first._popup)
    TestRunner:assertEqual(#DictPopup.open, 1, "a popup shown again for the same lookup: the lookup goes on")
    -- closed with no tap (the next tick after it went)
    asked[2].on_gone(asked[2]._popup)
    TestRunner:assertEqual(#DictPopup.open, 0, "out of the list of open popups")
    TestRunner:assertTrue(viewers[2].freed, "its drawing window let go")
    TestRunner:assertEqual(log.cleared, 0, "the selection stays with what closed it, as with KOReader's window")
    TestRunner:assertEqual(log.closed, 0, "and the close callback")
    -- a word held later is no onward lookup of the gone popup's word
    dict.highlight = nil
    DictPopup.take(plugin, dict, window, "plant", results(1), BOXES, nil, function() end)
    TestRunner:assertEqual(asked[3].keep, nil, "no passage of the gone popup's to keep it on")
    -- a tap outside, then the tick after: nothing twice
    asked[3]._popup:onClose()
    asked[3].on_gone(asked[3]._popup)
    TestRunner:assertEqual(#DictPopup.open, 0)
end)

TestRunner:test("a turn to an entry with nothing to show: KOReader's window at it", function()
    useStandIns()
    local plugin, dict, window, close, log = reader(ON)
    local list = results(2)
    list[2] = { dict = "Second Dictionary", word = "sowed", definition = "" }
    DictPopup.take(plugin, dict, window, "sowed", list, BOXES, nil, close)
    asked[1].turn.go(2, asked[1]._popup)
    TestRunner:assertEqual(#asked, 1, "no second popup")
    TestRunner:assertTrue(log.windows[1] ~= nil, "KOReader's window")
    TestRunner:assertEqual(log.turned_to, 2, "at that entry")
    TestRunner:assertEqual(#DictPopup.open, 0)
end)

TestRunner:test("a popup that cannot be shown hands everything back to KOReader's window", function()
    useStandIns()
    local plugin, dict, window, close = reader(ON)
    dict._koassistant_non_reader_lookup = true
    dict._koassistant_lookup_book = "/books/b.epub"
    dict._koassistant_lookup_window = { kind = "chat", for_word = "sowed", at = os.time() }
    fail_show = true
    TestRunner:assertFalse(DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close))
    TestRunner:assertEqual(dict._koassistant_non_reader_lookup, true)
    TestRunner:assertEqual(dict._koassistant_lookup_book, "/books/b.epub")
    TestRunner:assertEqual(dict._koassistant_lookup_window and dict._koassistant_lookup_window.kind, "chat")
    TestRunner:assertEqual(#DictPopup.open, 0)
    TestRunner:assertTrue(viewers[1].freed)
end)

TestRunner:test("the + keeps the shown entry as the word's note, the tick takes it out again", function()
    useStandIns()
    local plugin, dict, window, close, log = reader(ON)
    DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close)
    asked[1].turn.go(2, asked[1]._popup)
    local o = asked[2]
    local set
    o.keep.toggle(function(kept) set = kept end)
    local k = log.kept[1]
    TestRunner:assertTrue(k ~= nil, "through the one writer of a kept definition")
    TestRunner:assertEqual(k.opts.stay, true, "the popup stays and shows it kept")
    TestRunner:assertEqual(k.popup.dict_index, 2, "the entry shown")
    TestRunner:assertEqual(k.popup._koassistant_keep_selection.pos0, "p0", "on the word's passage")
    TestRunner:assertEqual(k.popup._koassistant_keep_onward, nil)
    TestRunner:assertEqual(set, true)
    TestRunner:assertEqual(log.cleared, 1, "the word is a highlight now: KOReader's selection of it goes")
    TestRunner:assertEqual(o.keep.current().note, "x")
    -- shown again (a font size): still kept
    o._popup:reopen()
    TestRunner:assertEqual(asked[3].keep.kept, true)
    TestRunner:assertEqual(asked[3].marked, false, "KOReader marks it no longer: the popup's own mark")
    asked[3].keep.toggle(function(kept) set = kept end)
    TestRunner:assertEqual(viewers[#viewers].dropped.note, "x", "taken out through the window's own")
    TestRunner:assertEqual(set, false)
    -- the close clears nothing more and runs the callback once
    asked[3]._popup:onClose()
    TestRunner:assertEqual(log.cleared, 1)
    TestRunner:assertEqual(log.closed, 1)
end)

TestRunner:test("a word held in the popup: its definition beside it, kept on the first word's passage", function()
    useStandIns()
    local plugin, dict, window, close, log = reader(ON)
    DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close)
    -- the word held in the popup's text: KOReader holds no selection of it
    dict.highlight = nil
    local held = { { x = 520, y = 300, w = 40, h = 20 } }
    TestRunner:assertTrue(DictPopup.take(plugin, dict, window, "plant", results(1), held, nil, function() end))
    local o = asked[2]
    TestRunner:assertEqual(o.word_boxes, held, "beside the word held in the popup")
    TestRunner:assertEqual(o.selection_data, nil, "no passage of its own on the page")
    TestRunner:assertEqual(o.marked, false)
    TestRunner:assertTrue(o.keep ~= nil, "it can still be kept")
    o.keep.toggle(function() end)
    TestRunner:assertEqual(log.kept[1].popup._koassistant_keep_selection.pos0, "p0", "on the first word's passage")
    TestRunner:assertEqual(log.kept[1].popup._koassistant_keep_onward, true, "as an onward lookup")
    TestRunner:assertEqual(log.cleared, 0, "the first word's selection is the first popup's")
    TestRunner:assertEqual(#DictPopup.open, 2)
    o._popup:onClose()
    TestRunner:assertEqual(#DictPopup.open, 1, "closing it shows the first again")
end)

TestRunner:test("a word looked up from a window: the place handed along, this word's alone", function()
    useStandIns()
    local plugin, dict, window, close = reader(ON)
    dict.highlight = nil
    dict._koassistant_lookup_spot = { boxes = BOXES, word = "sowed", at = os.time() }
    TestRunner:assertTrue(DictPopup.take(plugin, dict, window, "sowed", results(1), nil, nil, close))
    TestRunner:assertEqual(asked[1].word_boxes, BOXES)
    TestRunner:assertEqual(dict._koassistant_lookup_spot, nil, "taken")
    TestRunner:assertEqual(asked[1].keep, nil, "no passage to keep it on: no mark")
    asked[1]._popup:onClose()
    dict._koassistant_lookup_spot = { boxes = BOXES, word = "lantern", at = os.time() }
    TestRunner:assertFalse(DictPopup.take(plugin, dict, window, "sowed", results(1), nil, nil, close),
        "another word's place: KOReader's window")
end)

TestRunner:test("a lookup made while KOReader's window is open stays in KOReader's windows", function()
    useStandIns()
    local DQL = "ui/widget/dictquicklookup"
    local had = package.loaded[DQL]
    package.loaded[DQL] = { window_list = { {} } }
    local plugin, dict, window, close = reader(ON)
    local ok, taken = pcall(DictPopup.take, plugin, dict, window, "sowed", results(1), BOXES, nil, close)
    package.loaded[DQL] = had
    TestRunner:assertTrue(ok)
    TestRunner:assertFalse(taken)
end)

TestRunner:test("the mark's menu: KOReader's dictionary, the Vocabulary builder, the Bypass Action, the font size", function()
    useStandIns()
    local plugin, dict, window, close, log = reader(ON)
    dict._koassistant_non_reader_lookup = true
    dict._koassistant_lookup_book = "/books/b.epub"
    DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close)
    local o = asked[1]
    local shown = {}
    local real_show, real_close = UIManager.show, UIManager.close
    UIManager.show = function(_self, w) shown[#shown + 1] = w end
    UIManager.close = function() end
    local ok, err = pcall(function()
        o.keep.menu(function() end, function() end, nil, o._popup)
        local dialog = shown[1]
        TestRunner:assertTrue(dialog ~= nil, "the menu")
        TestRunner:assertEqual(dialog.title, "First Dictionary", "titled by the dictionary shown")
        local texts = {}
        for _i, row in ipairs(dialog.buttons) do texts[#texts + 1] = row[1] and row[1].text or "" end
        TestRunner:assertEqual(table.concat(texts, " | "),
            "Open KOReader's dictionary | Add to vocabulary builder | Quick Define |  | Popup font size",
            "one-offs above the double line, the setting under it")
        -- the Bypass Action runs on the word, then the popup goes
        dialog.buttons[3][1].callback()
        TestRunner:assertEqual(log.ran[1].action, "quick_define")
        TestRunner:assertEqual(log.ran[1].word, "sowed")
        TestRunner:assertEqual(log.ran[1].non_reader, true)
        TestRunner:assertEqual(log.ran[1].book, "/books/b.epub", "the lookup's book")
        TestRunner:assertEqual(o._popup.closed, 1, "the popup closes after the run started")
        TestRunner:assertEqual(log.closed, 1)
    end)
    UIManager.show, UIManager.close = real_show, real_close
    if not ok then error(err, 0) end
end)

package.loaded[VIEWER], package.loaded[POPUP] = saved_viewer, saved_popup
util.htmlToPlainTextIfHtml = saved_to_plain
for i = #DictPopup.open, 1, -1 do DictPopup.open[i] = nil end

-- ── main.lua's wrapper of showDict ───────────────────────────────────────────

local main_src
do
    local f = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    main_src = f:read("*a")
    f:close()
end
local function cutFn(head)
    local s = assert(main_src:find("\n" .. head, 1, true), "main.lua has no " .. head)
    local e = assert(main_src:find("\nend\n", s, true))
    return main_src:sub(s + 1, e + 4)
end

TestRunner:test("main.lua: a finished lookup goes to the popup first, on every KOReader version", function()
    local DP = "koassistant.ui.dict_popup"
    local had = package.loaded[DP]
    local decide, seen = false, {}
    package.loaded[DP] = { take = function(_plugin, _dict, window, word)
        seen[#seen + 1] = { word = word, window = window }
        if decide == "fail" then error("a stand-in's failure") end
        return decide
    end }
    local warned = {}
    local logger = { warn = function(...) warned[#warned + 1] = table.concat({ ... }, " ") end }
    local chunk = table.concat({
        "local logger = ...",
        "local AskGPT = {}",
        cutFn("function AskGPT.nativeMethod("),
        cutFn("function AskGPT:installDictButtonRegistration("),
        "return AskGPT",
    }, "\n")
    local AskGPT = assert(load(chunk, "=main.lua (cut)"))(logger)
    local ok, err = pcall(function()
        for _i, new_api in ipairs({ false, true }) do
            local natives = 0
            -- (a KOReader class: the instance's metatable is the class)
            local Class = { showDict = function() natives = natives + 1 end }
            Class.__index = Class
            local dictionary = setmetatable({ addToDictButtons = new_api and function() end or nil }, Class)
            local synced = 0
            local plugin = setmetatable({ ui = { dictionary = dictionary },
                syncDictButtons = function() synced = synced + 1 end }, { __index = AskGPT })
            plugin:installDictButtonRegistration()
            TestRunner:assertTrue(rawget(dictionary, "showDict") ~= nil,
                new_api and "wrapped where the buttons' API is" or "wrapped on an older KOReader too")
            decide = true
            dictionary._koassistant_lookup_spot = { word = "x" }
            dictionary:showDict("sowed", {}, BOXES)
            TestRunner:assertEqual(natives, 0, "taken: KOReader's window does not open")
            TestRunner:assertEqual(seen[#seen].word, "sowed")
            decide = false
            dictionary:showDict("sowed", {}, BOXES)
            TestRunner:assertEqual(natives, 1, "not taken: KOReader's window")
            TestRunner:assertEqual(dictionary._koassistant_lookup_spot, nil, "and the handed-along place goes with it")
            -- the popup's way to KOReader's window is the same path
            seen[#seen].window(dictionary, "sowed", {}, BOXES)
            TestRunner:assertEqual(natives, 2)
            decide = "fail"
            dictionary:showDict("sowed", {}, BOXES)
            TestRunner:assertEqual(natives, 3, "a failure of the popup: KOReader's window")
            TestRunner:assertTrue(#warned > 0, "and a warning in the log")
            TestRunner:assertEqual(synced > 0, new_api, "the buttons are synced only where the API is")
        end
    end)
    package.loaded[DP] = had
    if not ok then error(err, 0) end
end)

TestRunner:test("a lookup from a window hands the word's place along, for that word, and drops it when a run takes it", function()
    local Viewer = require("koassistant.ui.chatgptviewer")
    local dict = {}
    local selection = { boxes = BOXES, clear = function() end }
    local spot_seen
    Viewer.lookupFromWindow(dict, selection, function() spot_seen = dict._koassistant_lookup_spot end,
        { kind = "chat", for_word = "sowed" })
    TestRunner:assertEqual(spot_seen.word, "sowed", "the word of the window's description")
    TestRunner:assertEqual(spot_seen.boxes, BOXES)
    TestRunner:assertEqual(dict._koassistant_lookup_spot, spot_seen, "waits for the results (KOReader shows them later)")
    -- a window with no description says the word itself
    Viewer.lookupFromWindow(dict, selection, function() end, nil, "lantern")
    TestRunner:assertEqual(dict._koassistant_lookup_spot.word, "lantern")
    -- the bypass takes the lookup: no place waits
    Viewer.lookupFromWindow(dict, selection, function() dict._koassistant_lookup_place = nil end, nil, "lantern")
    TestRunner:assertEqual(dict._koassistant_lookup_spot, nil)
    -- no word known, no selection: none
    Viewer.lookupFromWindow(dict, selection, function() end)
    TestRunner:assertEqual(dict._koassistant_lookup_spot, nil)
    Viewer.lookupFromWindow(dict, nil, function() end, nil, "lantern")
    TestRunner:assertEqual(dict._koassistant_lookup_spot, nil)
    -- a lookup that fails takes it away
    pcall(Viewer.lookupFromWindow, dict, selection, function() error("no dictionary", 0) end, nil, "lantern")
    TestRunner:assertEqual(dict._koassistant_lookup_spot, nil)
    -- every caller says the word
    local quiz = io.open(PLUGIN_DIR .. "/koassistant/quiz/quiz_viewer.lua"):read("*a")
    TestRunner:assertTrue(quiz:find("onLookupWord(text) end, nil, text)", 1, true) ~= nil, "the quiz window, which has no description")
end)

TestRunner:test("the switch: off as shipped, in Dictionary Settings and on the Minimal Popup screen, one key", function()
    local Schema = require("koassistant.ui.settings_schema")
    local rows = {}
    local function walk(items)
        for _i, item in ipairs(items or {}) do
            if item.id then rows[item.id] = item end
            walk(item.items)
        end
    end
    walk(Schema.items or Schema)
    local a, b = rows.dictionary_in_popup, rows.minimal_popup_dictionary
    TestRunner:assertTrue(a ~= nil and b ~= nil, "both doors")
    TestRunner:assertEqual(a.path, "features.dictionary_in_popup")
    TestRunner:assertEqual(b.path, a.path, "the same key")
    TestRunner:assertEqual(a.default, false, "off as shipped")
    TestRunner:assertEqual(b.default, false)
    TestRunner:assertEqual(a.text, b.text)
    TestRunner:assertTrue(a.help_text:find("Minimal Popup → Show KOReader's Dictionary in the Minimal Popup", 1, true) ~= nil,
        "each names the other door")
    TestRunner:assertTrue(b.help_text:find("Dictionary Settings → Show KOReader's Dictionary in the Minimal Popup", 1, true) ~= nil)
    TestRunner:assertTrue(not a.help_text:find("\u{2014}", 1, true), "no em dash")
end)

package.loaded["koassistant.ui.dict_popup"] = nil

return TestRunner:summary()
