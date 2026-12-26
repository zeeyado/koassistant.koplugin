-- Text selected INSIDE a window, and the answer about it (B819).
--
-- A reader selects words in a chat window, in the minimal popup, in
-- KOReader's text viewer or dictionary window, and taps Translate or looks
-- the word up. An action on the Minimal Popup's list answers in the popup:
-- that popup stands beside the selected words, where they are in that window
-- (it stood by the passage of the BOOK the window was about, which is under
-- the window, or in the middle of the screen), and the words stay marked
-- until the popup goes.
--
-- Here: where a selection stands (pure, from what KOReader's two text widgets
-- keep), the one object that carries the place and the way the mark comes
-- off, the lookup's hand-over, the chat window's two doors and its selection
-- popup's rows on the real builder, and the wiring between the files. The
-- popup's own side is tests/unit/test_minimal_popup.lua; the dictionary
-- bypass's is tests/unit/test_dictionary_row.lua.
--
-- Run: lua tests/unit/test_window_selection.lua  (or lua tests/run_tests.lua --unit)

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
print("  Text selected inside a window")
print(string.rep("=", 50))

local Viewer = require("koassistant.ui.chatgptviewer")
local Dialogs = require("koassistant.ui.dialogs")

local function read(path)
    local f = assert(io.open(PLUGIN_DIR .. "/" .. path, "r"))
    local s = f:read("*a")
    f:close()
    return s
end
-- what a function of the module captured when the module was loaded (one Lua
-- process runs the suite, and other files swap the shared stand-ins)
local function captured(fn, name)
    for i = 1, 120 do
        local n, v = debug.getupvalue(fn, i)
        if not n then return nil end
        if n == name then return v end
    end
end
local function show(boxes)
    local out = {}
    for _i, b in ipairs(boxes or {}) do out[#out + 1] = string.format("%d,%d %dx%d", b.x, b.y, b.w, b.h) end
    return table.concat(out, " | ")
end

TestRunner:test("where a selection stands: the widget's own rectangles, on the screen, top one first", function()
    -- KOReader's text widgets keep what they darken, in their own coordinates
    local widget = {
        dimen = { x = 50, y = 150, w = 900, h = 1000 },
        highlight_rects = {
            { x = 300, y = 40, w = 500, h = 30 },   -- the first line's end
            { x = 0, y = 70, w = 220, h = 30 },     -- the second line's start
        },
    }
    TestRunner:assertEqual(show(Viewer.selectionBoxes(widget)), "350,190 500x30 | 50,220 220x30")
    -- whatever order the widget lists them in
    widget.highlight_rects = { widget.highlight_rects[2], widget.highlight_rects[1] }
    TestRunner:assertEqual(show(Viewer.selectionBoxes(widget)), "350,190 500x30 | 50,220 220x30", "sorted by where they stand")
    -- two on one line: left one first
    widget.highlight_rects = { { x = 400, y = 40, w = 50, h = 30 }, { x = 100, y = 40, w = 50, h = 30 } }
    TestRunner:assertEqual(show(Viewer.selectionBoxes(widget)), "150,190 50x30 | 450,190 50x30")
    -- a rectangle with no area is none
    widget.highlight_rects = { { x = 10, y = 40, w = 0, h = 30 }, { x = 10, y = 70, w = 80, h = 30 }, "junk" }
    TestRunner:assertEqual(show(Viewer.selectionBoxes(widget)), "60,220 80x30")
    -- the caller's table is never handed on (the popup's anchor code writes on what it is given)
    local boxes = Viewer.selectionBoxes(widget)
    TestRunner:assertTrue(boxes[1] ~= widget.highlight_rects[2], "copies")
    -- nothing known: no widget, a widget not laid out yet, no selection
    TestRunner:assertEqual(Viewer.selectionBoxes(nil), nil)
    TestRunner:assertEqual(Viewer.selectionBoxes({ highlight_rects = { { x = 1, y = 1, w = 5, h = 5 } } }), nil, "no place on the screen yet")
    TestRunner:assertEqual(Viewer.selectionBoxes({ dimen = { x = 0, y = 0, w = 10, h = 10 } }), nil, "nothing selected")
    TestRunner:assertEqual(Viewer.selectionBoxes({ dimen = { x = 0, y = 0, w = 10, h = 10 }, highlight_rects = {} }), nil)
end)

TestRunner:test("a KOReader that keeps no rectangles: the lines the finger touched", function()
    -- before 2025.04 a text widget kept the hold's two points alone
    local widget = {
        dimen = { x = 50, y = 150, w = 900, h = 1000 },
        line_height_px = 40,
        hold_start_pos = { x = 600, y = 300 },
        hold_end_pos = { x = 100, y = 120 },
    }
    TestRunner:assertEqual(show(Viewer.selectionBoxes(widget)), "50,250 900x40 | 50,430 900x40",
        "a line's band around each point, as wide as the text, the upper one first")
    -- the HTML widget names no line height: the caller's
    widget.line_height_px = nil
    TestRunner:assertEqual(Viewer.selectionBoxes(widget), nil, "no height known: no place")
    TestRunner:assertEqual(show(Viewer.selectionBoxes(widget, 30)), "50,255 900x30 | 50,435 900x30")
    -- rectangles win where there are any
    widget.highlight_rects = { { x = 0, y = 0, w = 10, h = 10 } }
    TestRunner:assertEqual(show(Viewer.selectionBoxes(widget, 30)), "50,150 10x10")
end)

TestRunner:test("a window's selection: its place and the one way its mark comes off", function()
    local cleared = 0
    local boxes = { { x = 1, y = 2, w = 3, h = 4 } }
    local selection = Viewer.windowSelection(boxes, function() cleared = cleared + 1 end)
    TestRunner:assertEqual(selection.boxes, boxes)
    selection.clear()
    selection.clear()
    selection.clear()
    TestRunner:assertEqual(cleared, 1, "whoever ends up with it may clear it any number of times")
    -- no place known: no object, and the caller clears the mark itself, as before
    TestRunner:assertEqual(Viewer.windowSelection(nil, function() end), nil)
    TestRunner:assertEqual(Viewer.windowSelection({}, function() end), nil)
    -- a window that has no mark to take off still has a place
    local bare = Viewer.windowSelection(boxes, nil)
    TestRunner:assertTrue(bare ~= nil and pcall(bare.clear))
    -- the window may be gone by the time the run ends (rebuilt for a turned
    -- screen): a clear that fails does not take the answer's window down
    local gone = Viewer.windowSelection(boxes, function() error("the widget was freed") end)
    TestRunner:assertTrue(pcall(gone.clear), "a failed clear is not an error of the run")
end)

TestRunner:test("a lookup from a window says where the text stands, for that one call", function()
    local selection = Viewer.windowSelection({ { x = 1, y = 2, w = 3, h = 4 } }, function() end)
    -- a lookup that takes it (the dictionary bypass's run)
    local dict = {}
    local seen
    local taken = Viewer.lookupFromWindow(dict, selection, function()
        seen = dict._koassistant_lookup_place
        dict._koassistant_lookup_place = nil
    end)
    TestRunner:assertEqual(seen, selection, "the lookup sees the place")
    TestRunner:assertEqual(taken, true, "taken: the run clears the mark when it ends")
    -- a lookup that does not (KOReader's own dictionary, an X-Ray card)
    seen = nil
    taken = Viewer.lookupFromWindow(dict, selection, function() seen = dict._koassistant_lookup_place end)
    TestRunner:assertEqual(seen, selection)
    TestRunner:assertEqual(taken, false, "not taken: the mark is still the caller's")
    TestRunner:assertEqual(dict._koassistant_lookup_place, nil, "and nothing is left for the next lookup")
    -- no place known: never taken
    TestRunner:assertEqual(Viewer.lookupFromWindow(dict, nil, function() dict._koassistant_lookup_place = nil end), false)
    -- a lookup that fails leaves no place behind and fails as it would have
    local ok, err = pcall(Viewer.lookupFromWindow, dict, selection, function() error("no dictionary", 0) end)
    TestRunner:assertEqual(ok, false)
    TestRunner:assertEqual(err, "no dictionary")
    TestRunner:assertEqual(dict._koassistant_lookup_place, nil)
end)

-- A chat window as its selection handler sees it: a text widget with a
-- selection, a reader whose dictionary notes what it was asked
local function window(bypass)
    local state = { looked = {}, cleared = 0, places = {} }
    local win
    win = {
        _ui = { dictionary = {} },
        configuration = { document_path = "/books/a.epub", features = {} },
        scroll_text_w = { htmlbox_widget = {
            dimen = { x = 50, y = 150, w = 900, h = 1000 },
            highlight_rects = { { x = 10, y = 40, w = 120, h = 30 } },
        } },
        _selectionWidget = Viewer._selectionWidget,
        clearTextHighlight = function() state.cleared = state.cleared + 1 end,
        showTextSelectionPopup = Viewer.showTextSelectionPopup,
    }
    win._ui.dictionary.onLookupWord = function(dict, word)
        state.looked[#state.looked + 1] = word
        state.places[#state.places + 1] = dict._koassistant_lookup_place or false
        -- the dictionary bypass takes the place for its run; KOReader's own dictionary does not
        if bypass then dict._koassistant_lookup_place = nil end
    end
    return win, state
end

TestRunner:test("a word held in a chat window: the bypass's run keeps the mark, KOReader's dictionary clears it", function()
    -- KOReader's own dictionary: the mark goes at once, as it always did
    local win, state = window(false)
    Viewer.handleTextSelection(win, "ledger")
    TestRunner:assertEqual(state.looked[1], "ledger")
    TestRunner:assertEqual(show(state.places[1].boxes), "60,190 120x30", "the lookup is told where the word stands in the window")
    TestRunner:assertEqual(state.cleared, 1, "nobody took it over: cleared")
    TestRunner:assertEqual(win._ui.dictionary._koassistant_lookup_place, nil)
    -- the dictionary bypass: its run has the mark now
    win, state = window(true)
    Viewer.handleTextSelection(win, "ledger")
    TestRunner:assertEqual(state.cleared, 0, "the word stays marked while the answer is on its way")
    state.places[1].clear()
    state.places[1].clear()
    TestRunner:assertEqual(state.cleared, 1, "and the run takes the mark off, once")
    -- a window whose widget keeps no place (not laid out): the old way
    win, state = window(true)
    win.scroll_text_w.htmlbox_widget.dimen = nil
    Viewer.handleTextSelection(win, "ledger")
    TestRunner:assertEqual(state.places[1], false, "no place to hand on")
    TestRunner:assertEqual(state.cleared, 1, "cleared at once")
    -- the Plain Text view's widget serves the same way
    win, state = window(false)
    win.scroll_text_w = { text_widget = { dimen = { x = 5, y = 5, w = 100, h = 100 },
        highlight_rects = { { x = 1, y = 2, w = 30, h = 12 } } } }
    Viewer.handleTextSelection(win, "ledger")
    TestRunner:assertEqual(show(state.places[1].boxes), "6,7 30x12")
    -- a word held in ANOTHER window that shows this chat's text (the popup): that window's place and mark
    win, state = window(true)
    local other_cleared = 0
    Viewer.handleTextSelection(win, "ledger", nil, nil, nil, nil, {
        clear_highlight = function() other_cleared = other_cleared + 1 end,
        boxes = { { x = 300, y = 700, w = 80, h = 28 } },
    })
    TestRunner:assertEqual(show(state.places[1].boxes), "300,700 80x28", "the other window's place, not this one's")
    state.places[1].clear()
    TestRunner:assertEqual(other_cleared, 1)
    TestRunner:assertEqual(state.cleared, 0, "this window's own mark is not touched")
end)

TestRunner:test("a passage selected in a chat window: its menu is told where the passage stands", function()
    local real_build = Viewer.buildTextSelectionPopup
    local given
    Viewer.buildTextSelectionPopup = function(text, opts) given = { text = text, opts = opts } end
    local ok, err = pcall(function()
        local win = window(false)
        Viewer.handleTextSelection(win, "the toll ledger")
        TestRunner:assertEqual(show(given.opts.selection_boxes), "60,190 120x30")
        -- made in the popup: the popup's
        Viewer.handleTextSelection(win, "the toll ledger", nil, nil, nil, nil, {
            clear_highlight = function() end, boxes = { { x = 300, y = 700, w = 80, h = 28 } } })
        TestRunner:assertEqual(show(given.opts.selection_boxes), "300,700 80x28")
        -- made in another window that knows no place: none (never this window's own, which is not on screen)
        Viewer.handleTextSelection(win, "the toll ledger", nil, nil, nil, nil, { clear_highlight = function() end })
        TestRunner:assertEqual(given.opts.selection_boxes, nil)
    end)
    Viewer.buildTextSelectionPopup = real_build
    if not ok then error(err, 0) end
end)

-- The real selection popup, its dialog caught and its rows tapped
local function popup(opts)
    local ButtonDialog = assert(captured(Viewer.buildTextSelectionPopup, "ButtonDialog"), "the viewer's dialog class")
    local UIManager = assert(captured(Viewer.buildTextSelectionPopup, "UIManager"), "the viewer's UI manager")
    local real_new, real_show, real_close = ButtonDialog.new, UIManager.show, UIManager.close
    local dialog, closed = nil, 0
    ButtonDialog.new = function(_self, o) dialog = o return o end
    UIManager.show = function() end
    UIManager.close = function(_self, w) if w == dialog then closed = closed + 1 end end
    local ok, err = pcall(Viewer.buildTextSelectionPopup, opts.text or "the toll ledger", opts)
    local function restore()
        ButtonDialog.new, UIManager.show, UIManager.close = real_new, real_show, real_close
    end
    if not ok then restore() error(err, 0) end
    local rows = {}
    for _i, row in ipairs(dialog.buttons) do
        for _j, b in ipairs(row) do rows[b.text] = b.callback end
    end
    return rows, function() return closed end, restore, dialog
end

TestRunner:test("the selection menu's Translate: the run gets the place, the passage stays marked", function()
    local real_run = Dialogs.executeDirectAction
    local runs = {}
    Dialogs.executeDirectAction = function(_ui, action, text, cfg) runs[#runs + 1] = { action = action, text = text, cfg = cfg } end
    local restore = function() end
    local ok, err = pcall(function()
        local cleared = 0
        -- the window this text was selected in is a chat about a passage of the book
        local base = { provider = "p", features = { selection_data = { pos0 = "a", pos1 = "b" }, is_book_context = true } }
        local plugin = { configuration = base,
            action_service = { getAction = function(_s, ctx, id) return { id = id, context = ctx } end } }
        local boxes = { { x = 60, y = 190, w = 120, h = 30 } }
        local rows, closed
        rows, closed, restore = popup({ ui = {}, plugin = plugin, configuration = base,
            clear_highlight = function() cleared = cleared + 1 end, selection_boxes = boxes })
        TestRunner:assertTrue(type(rows["Translate"]) == "function", "the menu has Translate")
        rows["Translate"]()
        TestRunner:assertEqual(closed(), 1, "the menu closes")
        TestRunner:assertEqual(cleared, 0, "the passage stays marked: the run takes the mark off")
        TestRunner:assertEqual(#runs, 1)
        local f = runs[1].cfg.features
        TestRunner:assertEqual(runs[1].action.id, "translate")
        TestRunner:assertEqual(f._window_selection.boxes, boxes, "the run knows where the passage stands")
        TestRunner:assertEqual(f._non_document_selection, true, "it is not the book's text")
        TestRunner:assertEqual(f.selection_data, nil,
            "nor the book's passage the window is about: nothing of it is kept on that passage, and no popup stands by it")
        TestRunner:assertEqual(f.is_book_context, nil)
        TestRunner:assertTrue(runs[1].cfg ~= base and f ~= base.features, "on a copy")
        TestRunner:assertTrue(base.features.selection_data ~= nil and base.features._window_selection == nil,
            "the window's own config is as it was")
        f._window_selection.clear()
        f._window_selection.clear()
        TestRunner:assertEqual(cleared, 1, "the run's clear is the window's, once")
        restore()

        -- no place known: the mark goes at the tap, as before, and the run has none
        cleared, runs = 0, {}
        rows, closed, restore = popup({ ui = {}, plugin = plugin, configuration = base,
            clear_highlight = function() cleared = cleared + 1 end })
        rows["Translate"]()
        TestRunner:assertEqual(cleared, 1)
        TestRunner:assertEqual(closed(), 1)
        TestRunner:assertEqual(runs[1].cfg.features._window_selection, nil)
        TestRunner:assertEqual(runs[1].cfg.features.selection_data, nil)
        restore()

        -- a run started from a window that was itself about a window's selection inherits none of it
        cleared, runs = 0, {}
        local stale = { features = { _window_selection = { boxes = boxes, clear = function() error("stale") end } } }
        rows, closed, restore = popup({ ui = {}, plugin = plugin, configuration = stale,
            clear_highlight = function() cleared = cleared + 1 end })
        rows["Translate"]()
        TestRunner:assertEqual(runs[1].cfg.features._window_selection, nil, "set or cleared, never inherited")
        restore()

        -- the rows that answer nothing beside the selection clear the mark as they close
        cleared = 0
        local saved_part
        rows, closed, restore = popup({ ui = {}, plugin = plugin, configuration = base,
            clear_highlight = function() cleared = cleared + 1 end, selection_boxes = boxes,
            save_selection = function(part) saved_part = part end })
        rows["Save Selection to Note"]()
        TestRunner:assertEqual(cleared, 1, "Save Selection to Note")
        TestRunner:assertEqual(closed(), 1)
        TestRunner:assertEqual(saved_part, "the toll ledger")
    end)
    restore()
    Dialogs.executeDirectAction = real_run
    if not ok then error(err, 0) end
end)

TestRunner:test("a run started from the selection menu: the reader's settings as they are now, never the window's (B820)", function()
    local real_run = Dialogs.executeDirectAction
    -- (the artifact cache as the suite has it, or a stand-in: the menu asks it
    -- whether the window's book has an X-Ray)
    local cache_key = "koassistant.artifacts.action_cache"
    local had_cache = package.loaded[cache_key]
    local ActionCache = had_cache or {}
    local real_has = ActionCache.hasAnyXray
    package.loaded[cache_key] = ActionCache
    local runs = {}
    Dialogs.executeDirectAction = function(_ui, action, text, cfg, _plugin, opts)
        runs[#runs + 1] = { action = action, text = text, cfg = cfg, opts = opts }
    end
    ActionCache.hasAnyXray = function() return true end
    local restore = function() end
    local ok, err = pcall(function()
        -- the reader's settings now, on the shared table (another dialog's leftovers on it too)
        local updates, scrubbed = 0, nil
        local live = { provider = "now", model = "m-now", features = { minimal_popup_mode = "short",
            translate_engine = "machine", is_library_context = true, book_metadata = { title = "another dialog's" },
            _run_variant = { engine = "ai" }, selection_data = { pos0 = "x" } } }
        local plugin = { configuration = live,
            updateConfigFromSettings = function() updates = updates + 1 live.features.read_at_the_tap = true end,
            _scrubContextFeatures = function(_s, f)
                scrubbed = f
                f.is_library_context, f.book_metadata, f._run_variant, f.selection_data = nil, nil, nil, nil
            end,
            action_service = { getAction = function(_s, ctx, id) return { id = id, context = ctx } end } }
        -- the window: the copy its own request was made with, some time ago
        local window = { provider = "then", model = "m-then", features = { minimal_popup_mode = "always",
            translate_engine = "ai", _session_model = { provider = "then", model = "the chat's own" },
            _quick_reply_orig = { provider = "then" }, selection_data = { pos0 = "a", pos1 = "b" } } }

        local cfg = Viewer.selectionRunConfig(plugin, window)
        TestRunner:assertEqual(updates, 1, "the settings are read when the row is tapped")
        TestRunner:assertEqual(cfg.provider, "now")
        TestRunner:assertEqual(cfg.model, "m-now")
        TestRunner:assertEqual(cfg.features.minimal_popup_mode, "short", "the popup's view as it is now")
        TestRunner:assertEqual(cfg.features.translate_engine, "machine", "who translates, as it is now")
        TestRunner:assertEqual(cfg.features.read_at_the_tap, true)
        TestRunner:assertEqual(cfg.features._session_model, nil, "nothing of the chat's own model")
        TestRunner:assertEqual(cfg.features._quick_reply_orig, nil)
        TestRunner:assertTrue(cfg ~= live and cfg.features ~= live.features, "on a copy of the run's own")
        TestRunner:assertEqual(scrubbed, cfg.features, "the last dialog's context is scrubbed from the copy")
        TestRunner:assertEqual(cfg.features.is_library_context, nil)
        TestRunner:assertEqual(cfg.features.book_metadata, nil)
        TestRunner:assertTrue(live.features.is_library_context == true and live.features.book_metadata ~= nil,
            "the shared table is as it was")
        -- a caller with no plugin: the window's own, still on a copy
        local alone = Viewer.selectionRunConfig(nil, window)
        TestRunner:assertEqual(alone.provider, "then")
        TestRunner:assertTrue(alone ~= window and alone.features ~= window.features)
        TestRunner:assertEqual(type(Viewer.selectionRunConfig(nil, nil).features), "table")

        -- the menu's two rows that start a run
        updates = 0
        local rows
        local _closed
        rows, _closed, restore = popup({ ui = {}, plugin = plugin, configuration = window,
            document_path = "/books/one.epub", clear_highlight = function() end,
            selection_boxes = { { x = 60, y = 190, w = 120, h = 30 } } })
        rows["Translate"]()
        TestRunner:assertEqual(#runs, 1)
        TestRunner:assertEqual(updates, 1)
        TestRunner:assertEqual(runs[1].cfg.provider, "now", "Translate goes where the reader's settings say now")
        TestRunner:assertEqual(runs[1].cfg.features.minimal_popup_mode, "short")
        TestRunner:assertEqual(runs[1].cfg.features.translate_engine, "machine")
        TestRunner:assertEqual(runs[1].cfg.features._session_model, nil)
        TestRunner:assertEqual(runs[1].cfg.features._non_document_selection, true)
        TestRunner:assertTrue(runs[1].cfg.features._window_selection ~= nil)
        TestRunner:assertEqual(runs[1].cfg.features.selection_data, nil)
        TestRunner:assertTrue(window.features._session_model ~= nil and window.features._window_selection == nil,
            "the window's own config is as it was")
        TestRunner:assertTrue(type(rows["Look up in X-Ray"]) == "function", "the menu has the X-Ray row for a book with an X-Ray")
        rows["Look up in X-Ray"]()
        TestRunner:assertEqual(#runs, 2)
        TestRunner:assertEqual(runs[2].action.id, "xray_lookup")
        TestRunner:assertEqual(runs[2].cfg.provider, "now")
        TestRunner:assertEqual(runs[2].cfg.features.minimal_popup_mode, "short")
        TestRunner:assertTrue(runs[2].cfg ~= live and runs[2].cfg.features ~= live.features, "on a copy too")
        TestRunner:assertEqual(runs[2].opts and runs[2].opts.document_path, "/books/one.epub", "about the window's own book")
    end)
    restore()
    Dialogs.executeDirectAction = real_run
    ActionCache.hasAnyXray = real_has
    package.loaded[cache_key] = had_cache
    if not ok then error(err, 0) end

    -- and no row of the menu reads the window's configuration for a run
    local src = read("koassistant/ui/chatgptviewer.lua")
    local a = assert(src:find("function ChatGPTViewer.buildTextSelectionPopup(text, opts)", 1, true))
    local body = src:sub(a, assert(src:find("\nend\n", a, true)))
    local _b, copies = body:gsub("ChatGPTViewer%.selectionRunConfig%(plugin, opts%.configuration%)", "")
    TestRunner:assertEqual(copies, 2, "Look up in X-Ray and Translate")
    local _c, runs_in_menu = body:gsub("Dialogs%.executeDirectAction%(", "")
    TestRunner:assertEqual(runs_in_menu, copies, "every run the menu starts is built on that copy")
    TestRunner:assertTrue(body:find("opts.configuration or", 1, true) == nil, "none on the window's own configuration")
end)

TestRunner:test("the selection menu offers the reader's quick actions, each run on the selected text alone (B824)", function()
    local Constants = require("koassistant.core.constants")
    -- the list: it follows the Minimal Popup's until it is changed (Translate
    -- first and always), then it is its own, in its order (an empty one included)
    local function list(saved, popup)
        local ids, following = Constants.resolveSelectionMenuList(saved, popup)
        return table.concat(ids, " ") .. (following and " (following)" or "")
    end
    TestRunner:assertEqual(list(nil, nil), "translate quick_define quick_explain simplify (following)")
    TestRunner:assertEqual(list(nil, { "explain" }), "translate explain (following)",
        "the popup's list as the reader has it; a selection can still be translated")
    TestRunner:assertEqual(list({ "grammar", "translate", "grammar" }, { "explain" }), "grammar translate", "its own, in its order, each once")
    TestRunner:assertEqual(list({}, { "explain" }), "", "none is a choice")

    local real_run = Dialogs.executeDirectAction
    local runs = {}
    Dialogs.executeDirectAction = function(_ui, action, text, cfg) runs[#runs + 1] = { action = action, text = text, cfg = cfg } end
    local restore = function() end
    local ok, err = pcall(function()
        -- (the row "Chat/Action" has a test of its own below: off here)
        local features = { selection_menu_chat = false }
        local all = {
            { id = "dictionary", text = "Dictionary", context = "highlight", dictionary_view = true, dictionary_action = true },
            { id = "explain", text = "Explain", context = "highlight" },
            { id = "quick_define", text = "Quick Define", context = "highlight", compact_view = true, dictionary_action = true },
            { id = "quick_explain", text = "Quick Explain", context = "highlight" },
            { id = "simplify", text = "Simplify", context = "highlight" },
            { id = "translate", text = "Translate", context = "highlight", translate_view = true },
            { id = "xray_lookup", text = "Look up in X-Ray", context = "highlight", local_handler = "xray_lookup" },
            { id = "ask", text = "Ask about it", context = "highlight", requires_input = true },
            { id = "summary", text = "Summary", context = "book" },
        }
        local asked = {}
        local base = { provider = "p", features = { selection_data = { pos0 = "a" }, is_book_context = true } }
        -- the real service's list functions over a service that knows these actions
        local settings = { readSetting = function() return features end,
            saveSetting = function(_s, _key, value) features = value end, flush = function() end }
        local service = setmetatable({
            settings = settings,
            getAction = function(_s, _ctx, id)
                for _i, a in ipairs(all) do if a.id == id then return a end end
                return nil
            end,
            getAllActions = function(_s, ctx, include_disabled, has_book)
                asked = { ctx = ctx, include_disabled = include_disabled, has_book = has_book }
                return all
            end,
        }, { __index = require("koassistant.prompts.action_service") })
        local plugin = { configuration = base, settings = settings, action_service = service }
        local boxes = { { x = 60, y = 190, w = 120, h = 30 } }
        local cleared = 0
        local function menu(ui)
            restore()
            local rows, closed, r, dialog = popup({ ui = ui or { document = {} }, plugin = plugin, configuration = base,
                clear_highlight = function() cleared = cleared + 1 end, selection_boxes = boxes })
            restore = r
            local order = {}
            for _i, row in ipairs(dialog.buttons) do
                for _j, b in ipairs(row) do order[#order + 1] = b.text end
            end
            return rows, table.concat(order, " | "), closed
        end

        -- a reader who never changed the list: Translate, then the Minimal Popup's others by name
        local rows, order, closed = menu()
        TestRunner:assertEqual(order, "Copy | Translate | Quick Define | Quick Explain | Simplify")
        TestRunner:assertEqual(asked.ctx, "highlight")
        TestRunner:assertEqual(asked.include_disabled, false, "an action the reader turned off is no row")
        TestRunner:assertEqual(asked.has_book, true)
        rows["Quick Explain"]()
        TestRunner:assertEqual(closed(), 1, "the menu closes")
        TestRunner:assertEqual(cleared, 0, "the selection stays marked: the run takes the mark off")
        TestRunner:assertEqual(#runs, 1)
        TestRunner:assertEqual(runs[1].action.id, "quick_explain")
        TestRunner:assertEqual(runs[1].text, "the toll ledger")
        local f = runs[1].cfg.features
        TestRunner:assertEqual(f._non_document_selection, true, "it is not the book's text: nothing about the book goes along")
        TestRunner:assertEqual(f._window_selection.boxes, boxes, "the answer's place is the selection's")
        TestRunner:assertEqual(f.selection_data, nil, "and nothing is kept on the passage the window is about")
        TestRunner:assertEqual(f.is_book_context, nil)
        TestRunner:assertEqual(f._no_context_available, nil)
        TestRunner:assertTrue(runs[1].cfg ~= base and f ~= base.features, "on a copy")
        -- a dictionary-type action: no sentence of the book around a word of a window
        rows = menu()
        rows["Quick Define"]()
        TestRunner:assertEqual(runs[2].action.id, "quick_define")
        TestRunner:assertEqual(runs[2].cfg.features.dictionary_context, "")
        TestRunner:assertEqual(runs[2].cfg.features._no_context_available, true)
        TestRunner:assertEqual(runs[2].cfg.features._non_document_selection, true)

        -- the popup's list as the reader has it
        features.minimal_popup_actions = { "explain", "translate" }
        rows, order = menu()
        TestRunner:assertEqual(order, "Copy | Translate | Explain")

        -- a list of its own: an action named like a row of the menu is told apart,
        -- and what cannot run from here is no row (no request, typed words wanted, a book action)
        features.selection_menu_actions = { "dictionary", "explain", "xray_lookup", "ask", "summary" }
        rows, order = menu({ document = {}, dictionary = {} })
        TestRunner:assertEqual(order, "Copy | Dictionary | Dictionary (KOA) | Explain",
            "the reader's own list, in its order: Translate is theirs to keep or not")
        rows["Dictionary (KOA)"]()
        TestRunner:assertEqual(runs[3].action.id, "dictionary", "the reader's AI dictionary, not KOReader's lookup")
        TestRunner:assertEqual(runs[3].cfg.features._no_context_available, true)
        -- the order is the list's
        features.selection_menu_actions = { "quick_explain", "translate", "explain" }
        rows, order = menu()
        TestRunner:assertEqual(order, "Copy | Quick Explain | Translate | Explain")
        rows["Translate"]()
        TestRunner:assertEqual(runs[4].action.id, "translate")
        TestRunner:assertEqual(runs[4].action.translate_view, true, "the reader's own Translate, from the service")

        -- the manager's writes, through the service (what a tap and a hold's arrows do)
        features.selection_menu_actions = nil
        features.minimal_popup_actions = nil
        local state, following = service:getAllHighlightActionsWithSelectionMenuState()
        local function shown()
            local t = {}
            for _i, item in ipairs(state) do
                if not item.action.menu_row then
                    t[#t + 1] = (item.in_menu and (item.menu_position .. ":") or "-") .. item.action.id
                end
            end
            return table.concat(t, " ")
        end
        TestRunner:assertEqual(following, "popup")
        TestRunner:assertEqual(shown(), "1:translate 2:quick_define 3:quick_explain 4:simplify -dictionary -explain",
            "what can be a row: no local action, none that wants typed words, no book action")
        TestRunner:assertEqual(service:toggleSelectionMenuAction("explain"), true, "a tap adds it")
        TestRunner:assertEqual(table.concat(features.selection_menu_actions, " "),
            "translate quick_define quick_explain simplify explain", "and the list is the menu's own from there, starting from what it showed")
        service:moveSelectionMenuAction("explain", "up")
        service:moveSelectionMenuAction("explain", "up")
        service:moveSelectionMenuAction("translate", "up")
        TestRunner:assertEqual(table.concat(features.selection_menu_actions, " "),
            "translate quick_define explain quick_explain simplify", "moved up twice; the first row does not move up")
        TestRunner:assertEqual(service:toggleSelectionMenuAction("translate"), false, "Translate can be taken off")
        state, following = service:getAllHighlightActionsWithSelectionMenuState()
        TestRunner:assertEqual(following, false)
        TestRunner:assertEqual(shown(), "1:quick_define 2:explain 3:quick_explain 4:simplify -dictionary -translate")
        rows, order = menu()
        TestRunner:assertEqual(order, "Copy | Quick Define | Explain | Quick Explain | Simplify")
        -- an id whose action is gone keeps its place and is stepped over
        features.selection_menu_actions = { "explain", "gone_action", "quick_define" }
        service:moveSelectionMenuAction("quick_define", "up")
        TestRunner:assertEqual(table.concat(features.selection_menu_actions, " "), "quick_define gone_action explain")
        -- back to following
        service:setSelectionMenuActions(nil)
        rows, order = menu()
        TestRunner:assertEqual(order, "Copy | Translate | Quick Define | Quick Explain | Simplify")

        -- none ticked: no action rows
        features.selection_menu_actions = {}
        rows, order = menu()
        TestRunner:assertEqual(order, "Copy")
        -- no book open: the service is asked for what runs without one
        features.selection_menu_actions = nil
        menu({})
        TestRunner:assertEqual(asked.has_book, false)
        -- a window with no plugin behind it has no such rows (and no Translate)
        TestRunner:assertEqual(#Viewer.selectionActionRows(nil, {}), 0)
        -- a plugin whose service has no list yet (an old caller): Translate alone, as before
        local bare = Viewer.selectionActionRows({ action_service = { getAction = function() return { id = "translate" } end } }, {})
        TestRunner:assertEqual(#bare, 1)
        TestRunner:assertEqual(bare[1].text, "Translate")
    end)
    restore()
    Dialogs.executeDirectAction = real_run
    if not ok then error(err, 0) end
end)

-- Whose a run from the menu is (B829). The menu's runs named no book: the
-- request took the OPEN book for its per-book settings and its saved chat,
-- whatever the window was (another book's X-Ray, a chat of another book, a
-- general chat), and with no book open the chat was saved nowhere.
TestRunner:test("a run from the selection menu belongs to the window's book, whatever is open (B829)", function()
    -- the rule, pure
    TestRunner:assertEqual(Viewer.selectionOwner("/books/other.epub").book, "/books/other.epub")
    TestRunner:assertEqual(Viewer.selectionOwner("/books/other.epub").store, nil)
    TestRunner:assertEqual(Viewer.selectionOwner("__GENERAL_CHATS__").store, "__GENERAL_CHATS__", "a general chat's window: no book")
    TestRunner:assertEqual(Viewer.selectionOwner("__GENERAL_CHATS__").book, nil)
    TestRunner:assertEqual(Viewer.selectionOwner("__LIBRARY_CHATS__").store, "__LIBRARY_CHATS__")
    TestRunner:assertEqual(next(Viewer.selectionOwner(nil)), nil, "a window that names nothing: the open book's, as a highlight")
    TestRunner:assertEqual(next(Viewer.selectionOwner("")), nil)

    -- what a window says it belongs to
    local function window(cfg) return setmetatable({ configuration = cfg }, { __index = Viewer }) end
    TestRunner:assertEqual(window({ document_path = "/books/other.epub", features = {} }):ownerPath(), "/books/other.epub")
    TestRunner:assertEqual(window({ document_path = "__GENERAL_CHATS__", features = {} }):ownerPath(), "__GENERAL_CHATS__",
        "a continued general chat")
    TestRunner:assertEqual(window({ features = { is_general_context = true } }):ownerPath(), "__GENERAL_CHATS__",
        "a new general chat names no store yet: its context says so")
    TestRunner:assertEqual(window({ features = { is_library_context = true } }):ownerPath(), "__LIBRARY_CHATS__")
    TestRunner:assertEqual(window({ features = {} }):ownerPath(), nil)
    TestRunner:assertEqual(window(nil):ownerPath(), nil)

    -- the menu's own runner, on the real menu
    local real_run = Dialogs.executeDirectAction
    local runs = {}
    Dialogs.executeDirectAction = function(_ui, action, text, cfg, _plugin, opts)
        runs[#runs + 1] = { action = action, cfg = cfg, opts = opts }
    end
    -- (the menu asks whether the window's book has an X-Ray, for its lookup row)
    local cache_key = "koassistant.artifacts.action_cache"
    local had_cache = package.loaded[cache_key]
    package.loaded[cache_key] = { hasAnyXray = function() return false end }
    local restore = function() end
    local ok, err = pcall(function()
        -- the shared table as an earlier chat left it: another book named at its top
        local base = { provider = "p", document_path = "/books/stale.epub", features = {} }
        local plugin = { configuration = base,
            action_service = { getAction = function(_s, ctx, id) return { id = id, context = ctx } end } }
        local function translateFrom(document_path)
            local rows, _closed
            rows, _closed, restore = popup({ ui = { document = { file = "/books/open.epub" } }, plugin = plugin,
                configuration = base, document_path = document_path })
            rows["Translate"]()
            restore()
            return runs[#runs].cfg
        end
        local cfg = translateFrom("/books/other.epub")
        TestRunner:assertEqual(cfg.features._xray_entry_book, "/books/other.epub", "the window's book, beside another open book")
        TestRunner:assertEqual(cfg.document_path, "/books/other.epub")
        cfg = translateFrom("/books/open.epub")
        TestRunner:assertEqual(cfg.features._xray_entry_book, "/books/open.epub", "KOReader's windows hand the open book")
        cfg = translateFrom("__GENERAL_CHATS__")
        TestRunner:assertEqual(cfg.features._xray_entry_book, false, "a general chat's window: no book's, whatever is open")
        TestRunner:assertEqual(cfg.document_path, "__GENERAL_CHATS__", "and that chat store")
        cfg = translateFrom(nil)
        TestRunner:assertEqual(cfg.features._xray_entry_book, nil, "nothing named: the open book's")
        TestRunner:assertEqual(cfg.document_path, nil, "and never what an earlier chat left on the shared table")
        TestRunner:assertEqual(base.document_path, "/books/stale.epub", "the shared table is not written to")
        TestRunner:assertEqual(base.features._xray_entry_book, nil)
    end)
    restore()
    Dialogs.executeDirectAction = real_run
    package.loaded[cache_key] = had_cache
    if not ok then error(err, 0) end

    -- the rows offered: an action that needs the OPEN book only where the open book is the window's
    local asked = {}
    local plugin = {
        settings = { readSetting = function() return { selection_menu_actions = { "quick_explain" } } end },
        action_service = { getAllActions = function(_s, _ctx, _disabled, has_open_book)
            asked[#asked + 1] = has_open_book
            return { { id = "quick_explain", context = "highlight", text = "Quick Explain" } }
        end },
    }
    local open = { document = { file = "/books/open.epub" } }
    Viewer.selectionActionRows(plugin, open, {}, Viewer.selectionOwner("/books/open.epub"))
    Viewer.selectionActionRows(plugin, open, {}, Viewer.selectionOwner(nil))
    Viewer.selectionActionRows(plugin, open, {}, nil)
    Viewer.selectionActionRows(plugin, open, {}, Viewer.selectionOwner("/books/other.epub"))
    Viewer.selectionActionRows(plugin, open, {}, Viewer.selectionOwner("__GENERAL_CHATS__"))
    Viewer.selectionActionRows(plugin, {}, {}, Viewer.selectionOwner("/books/other.epub"))
    TestRunner:assertEqual(table.concat({ tostring(asked[1]), tostring(asked[2]), tostring(asked[3]),
        tostring(asked[4]), tostring(asked[5]), tostring(asked[6]) }, " "), "true true true false false false")
end)

TestRunner:test("the selection menu's Dictionary: the bypass's run keeps the mark, KOReader's dictionary clears it", function()
    local restore = function() end
    local ok, err = pcall(function()
        local boxes = { { x = 60, y = 190, w = 120, h = 30 } }
        for _i, bypass in ipairs({ false, true }) do
            local cleared, place, marks = 0, nil, {}
            local ui = { dictionary = {} }
            ui.dictionary.onLookupWord = function(dict)
                place = dict._koassistant_lookup_place
                marks = { skip = dict._koassistant_skip_xray, non_reader = dict._koassistant_non_reader_lookup }
                if bypass then dict._koassistant_lookup_place = nil end
            end
            local rows, closed
            rows, closed, restore = popup({ ui = ui, clear_highlight = function() cleared = cleared + 1 end,
                selection_boxes = boxes })
            TestRunner:assertTrue(type(rows["Dictionary"]) == "function", "the menu has Dictionary")
            rows["Dictionary"]()
            TestRunner:assertEqual(closed(), 1, "the menu closes")
            TestRunner:assertEqual(place and place.boxes, boxes, "the lookup is told where the text stands")
            TestRunner:assertEqual(marks.skip, true, "still the reader's dictionary flow, never the X-Ray card")
            TestRunner:assertEqual(marks.non_reader, true)
            TestRunner:assertEqual(ui.dictionary._koassistant_skip_xray, nil)
            TestRunner:assertEqual(ui.dictionary._koassistant_lookup_place, nil)
            if bypass then
                TestRunner:assertEqual(cleared, 0, "the bypass's run has the mark")
                place.clear()
                TestRunner:assertEqual(cleared, 1)
            else
                TestRunner:assertEqual(cleared, 1, "KOReader's own dictionary: cleared at once")
            end
            restore()
        end
    end)
    restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("the wiring: every window says where its selection stands, and the run carries it to the popup", function()
    -- every caller of the selection menu hands the place over
    local callers, with_place = 0, 0
    for _i, path in ipairs({ "koassistant/ui/chatgptviewer.lua", "main.lua", "koassistant/quiz/quiz_viewer.lua" }) do
        local src = read(path)
        local from = 1
        while true do
            local a = src:find("ChatGPTViewer.buildTextSelectionPopup(text, {", from, true)
            if not a then break end
            callers = callers + 1
            -- its table closes at the call's own indentation
            local line = a
            while line > 1 and src:sub(line - 1, line - 1) ~= "\n" do line = line - 1 end
            local indent = src:sub(line, a - 1):match("^%s*")
            local b = assert(src:find("\n" .. indent .. "})", a, true), path .. ": the call's end")
            if src:sub(a, b):find("selection_boxes = ", 1, true) then with_place = with_place + 1 end
            from = b
        end
    end
    TestRunner:assertEqual(callers, 5,
        "the chat window (an X-Ray's pages are chat windows), KOReader's text viewer, dictionary window and footnote popup, the quiz")
    TestRunner:assertEqual(with_place, callers, "each hands its selection's place over")
    -- and every word lookup made from a window goes through the one hand-over
    local main = read("main.lua")
    local _a, lookups = main:gsub("ChatGPTViewer%.lookupFromWindow%(", "")
    TestRunner:assertEqual(lookups, 3, "KOReader's text viewer, its dictionary window and its footnote popup")
    TestRunner:assertTrue(read("koassistant/quiz/quiz_viewer.lua"):find("ChatGPTViewer.lookupFromWindow(", 1, true) ~= nil)
    -- KOReader's dictionary window: a lookup that stays its own keeps its own way with the mark
    local a = assert(main:find("function AskGPT:patchTextSelectionHandlers()", 1, true))
    local patch = main:sub(a, assert(main:find("\nend\n", a, true)))
    TestRunner:assertTrue(patch:find("            ChatGPTViewer.lookupFromWindow(reader_ui.dictionary,\n"
        .. "              ChatGPTViewer.windowSelection(ChatGPTViewer.selectionBoxes(dictTextWidget(dql_self)),\n"
        .. "                function() clearDictHighlight(dql_self) end),\n"
        .. "              function() orig_args(text, hold_duration) end,\n", 1, true) ~= nil,
        "nothing is cleared for it here (the call's answer is not asked for)")
    -- ... and every one of the three hands on what its window is, with what
    -- stands around the word (B857: the word's sentence for a run that takes the lookup over)
    local _b, described = patch:gsub("ChatGPTViewer%.windowAt%(", "")
    TestRunner:assertEqual(described, 3, "the text viewer, the dictionary window, the footnote popup")

    -- KOReader's footnote popup (B825): the same rule, its own lookup for a word, the menu for more
    local fa = assert(patch:find("function FootnoteWidget:init(...)", 1, true), "the footnote popup's start is wrapped")
    local footnote = patch:sub(fa)
    TestRunner:assertTrue(footnote:find("if not switchOn() or not (reader_ui and reader_ui.dictionary) then\n        return orig_args(text, hold_duration)", 1, true) ~= nil,
        "the switch off: KOReader's own answer to a selection there")
    TestRunner:assertTrue(footnote:find("ChatGPTViewer.windowSelection(ChatGPTViewer.selectionBoxes(textWidget()), clear),\n          function() orig_args(text, hold_duration) end,", 1, true) ~= nil,
        "a word: the popup's own lookup, told where the word stands")
    TestRunner:assertTrue(footnote:find("selection_boxes = ChatGPTViewer.selectionBoxes(textWidget()),", 1, true) ~= nil)
    -- and KOReader's three windows select as the plugin's own do, under the switch (B821, B828)
    local _f, fixes = patch:gsub("fixSelection%(", "")
    TestRunner:assertEqual(fixes, 4, "its definition, then the dictionary window, the footnote popup and the text viewer")
    TestRunner:assertTrue(patch:find("local inner = scroll_widget and scroll_widget.htmlbox_widget\n    if inner and switchOn() then", 1, true) ~= nil,
        "the HTML text alone, and only while the switch is on")

    -- the dispatch: consumed from the caller's config, kept for a popup run, cleared for any other
    local dialogs = read("koassistant/ui/dialogs.lua")
    local listed = false
    for _i, k in ipairs(Dialogs.DISPATCH_TRANSIENTS.later) do listed = listed or k == "_window_selection" end
    TestRunner:assertTrue(listed, "a question that is cancelled leaves none on the config")
    TestRunner:assertTrue(dialogs:find("local window_selection = f._window_selection\n        if config.features then config.features._window_selection = nil end", 1, true) ~= nil)
    TestRunner:assertTrue(dialogs:find("            if not dict_open or window_selection ~= nil then\n                popup_run = true", 1, true) ~= nil,
        "text selected in a window is on screen, in KOReader's dictionary window too")
    TestRunner:assertTrue(dialogs:find('if window_selection and not popup_run and type(window_selection.clear) == "function" then\n            window_selection.clear()', 1, true) ~= nil,
        "a run that is no popup run takes the mark off at once")
    -- the page's own mark is another selection's (a popup under this window may be showing it)
    local d = assert(dialogs:find("if window_selection then\n                    -- its mark is the window's own, already drawn", 1, true))
    TestRunner:assertTrue(dialogs:find('require("koassistant.ui.selection_mark").show(ui,', d, true) ~= nil)
    -- the show seam: read once, off the config, handed to the popup, cleared where the full window opens instead
    TestRunner:assertTrue(dialogs:find("local window_selection = mp_f and mp_f._window_selection\n    if mp_f then mp_f._window_selection = nil end\n    if use_minimal_popup and not window_selection then", 1, true) ~= nil,
        "and the dictionary window's guard at show time stands down for it")
    TestRunner:assertTrue(dialogs:find("            window_selection = window_selection,\n            ui = ui_instance,", 1, true) ~= nil)
    local s = assert(dialogs:find("    if not popup_shown then", 1, true))
    TestRunner:assertTrue(dialogs:sub(s, s + 500):find("window_selection.clear()", 1, true) ~= nil)
    -- a run with no answer, and one that is no request at all
    local e = assert(dialogs:find("\nlocal function executeDirectAction(", 1, true))
    local direct = dialogs:sub(e, assert(dialogs:find("\nend\n", e, true)))
    TestRunner:assertTrue(direct:find("local window_selection = configuration and configuration.features\n        and configuration.features._window_selection", 1, true) ~= nil,
        "read before the dispatch consumes it")
    local _b, clears = direct:gsub("window_selection%.clear%(%)", "")
    TestRunner:assertEqual(clears, 2, "a local action, and a run that ends with no answer")
end)

-- Since B846 a quick row in a window can ask before it runs (the window's
-- text, where that needs the reader's yes). A question cancelled or refused
-- is a run that never starts: the selection's mark in its window comes off.
TestRunner:test("a question cancelled before a run from a window: the selection's mark comes off with the run's other marks", function()
    TestRunner:assertTrue(type(Dialogs.dropDispatchTransients) == "function")
    local cleared = 0
    local features = {
        _window_selection = { boxes = {}, clear = function() cleared = cleared + 1 end },
        _xray_context_prefix = "(Note: ...)", _non_document_selection = true, _data_once = {}, kept = true,
    }
    Dialogs.dropDispatchTransients(features)
    TestRunner:assertEqual(cleared, 1, "the one way the window's mark comes off, called once")
    TestRunner:assertEqual(features._window_selection, nil)
    TestRunner:assertEqual(features._xray_context_prefix, nil)
    TestRunner:assertEqual(features._data_once, nil)
    TestRunner:assertEqual(features.kept, true, "a setting is no transient")
    -- nothing to clear, a mark with no way off, a clear that fails: never an error
    Dialogs.dropDispatchTransients({})
    Dialogs.dropDispatchTransients({ _window_selection = {} })
    Dialogs.dropDispatchTransients({ _window_selection = { clear = function() error("the window is gone") end } })
    Dialogs.dropDispatchTransients(nil)
    -- the dispatch's question hands this function over for its Cancel and its refusal
    local dialogs = read("koassistant/ui/dialogs.lua")
    TestRunner:assertTrue(dialogs:find("dropDispatchTransients = dropDispatchTransients,", 1, true) ~= nil)
end)

-- B824 steps 2 and 3: "Chat/Action" is a row of the menu (named as the same
-- door is in the book's highlight menu; the maintainer, 2026-12-06), and every
-- run started there knows what kind of window the words were selected in and
-- takes of its text what the action takes of the text around a selection in
-- the book (B846).
TestRunner:test("Chat/Action is a row of the menu; a quick row's run says where the words were selected and carries the window's text as the action takes it", function()
    local WindowChat = require("koassistant.ui.window_chat")
    local real_run, real_start = Dialogs.executeDirectAction, WindowChat.start
    local runs, starts = {}, {}
    -- (the menu asks whether the window's book has an X-Ray: a stand-in for
    -- the module that reads KOReader's sidecar files)
    local cache_key = "koassistant.artifacts.action_cache"
    local had_cache = package.loaded[cache_key]
    package.loaded[cache_key] = { hasAnyXray = function() return false end }
    Dialogs.executeDirectAction = function(_ui, action, text, cfg) runs[#runs + 1] = { action = action, text = text, cfg = cfg } end
    WindowChat.start = function(text, o) starts[#starts + 1] = { text = text, o = o } end
    local restore = function() end
    local ok, err = pcall(function()
        local features = {}
        local all = {
            { id = "quick_define", text = "Quick Define", context = "highlight", compact_view = true, dictionary_action = true },
            { id = "quick_explain", text = "Quick Explain", context = "highlight" },
            { id = "translate", text = "Translate", context = "highlight", translate_view = true },
        }
        local base = { provider = "p", features = {} }
        local settings = { readSetting = function() return features end,
            saveSetting = function(_s, _key, value) features = value end, flush = function() end }
        local service = setmetatable({
            settings = settings,
            getAction = function(_s, _ctx, id)
                for _i, a in ipairs(all) do if a.id == id then return a end end
                return nil
            end,
            getAllActions = function() return all end,
        }, { __index = require("koassistant.prompts.action_service") })
        local plugin = { configuration = base, settings = settings, action_service = service }
        local ui = { document = { file = "/books/open.epub" } }
        local window = { kind = "footnote",
            text = "The carter kept the toll ledger through the winter. A lantern still burns on the table.",
            kinds = { "nearby_text" } }
        local cleared = 0
        local function menu(opts)
            restore()
            local o = { ui = ui, plugin = plugin, configuration = base, document_path = "/books/open.epub",
                clear_highlight = function() cleared = cleared + 1 end, window = window }
            for k, v in pairs(opts or {}) do o[k] = v end
            local rows, closed, r, dialog = popup(o)
            restore = r
            local order = {}
            for _i, row in ipairs(dialog.buttons) do
                for _j, b in ipairs(row) do order[#order + 1] = b.text end
            end
            return rows, table.concat(order, " | "), closed
        end
        -- as shipped: the row is there, last of the action rows
        local rows, order, closed = menu()
        TestRunner:assertEqual(order, "Copy | Translate | Quick Define | Quick Explain | Chat/Action")
        rows["Chat/Action"]()
        TestRunner:assertEqual(closed(), 1, "the menu closes")
        TestRunner:assertEqual(cleared, 1, "the selection's mark goes: the input window covers it")
        TestRunner:assertEqual(#starts, 1)
        TestRunner:assertEqual(starts[1].text, "the toll ledger", "on the selected words")
        TestRunner:assertEqual(starts[1].o.document_path, "/books/open.epub", "the window's book")
        -- (a copy of what the window handed over: the menu adds what stands around the selection)
        TestRunner:assertTrue(starts[1].o.window ~= window, "and what the window is, on a copy of the menu's own")
        TestRunner:assertEqual(starts[1].o.window.kind, "footnote")
        TestRunner:assertEqual(starts[1].o.window.text, window.text)
        TestRunner:assertEqual(window.around, nil, "the window's own table is untouched")
        TestRunner:assertEqual(starts[1].o.ui, ui)
        TestRunner:assertEqual(#runs, 0, "nothing is asked of a model to open it")
        -- a quick row that answers about the words: the window's kind on its copy, one sentence for the model
        rows = menu()
        rows["Quick Explain"]()
        local f = runs[1].cfg.features
        TestRunner:assertEqual(f._window_chat.kind, "footnote")
        TestRunner:assertEqual(f._window_chat.sel, "the toll ledger")
        TestRunner:assertEqual(f._window_chat.mode, "auto", "the reader's setting for windows: what a chat about the same words would send")
        TestRunner:assertEqual(f._window_chat.dict_mode, "sentence", "and the dictionary's own setting, for an action that has its place for it")
        TestRunner:assertEqual(f._xray_context_prefix,
            "(Note: The reader selected the text below in a footnote or note popup of this work. "
            .. require("koassistant.ui.window_chat").NOTE_RULE .. ")",
            "the note alone here: the window's text is added at the dispatch, after its question")
        -- what the dispatch then writes for this action, and what it asks for first
        local WC = require("koassistant.ui.window_chat")
        local note, kinds = WC.requestPrefix(f, "p", "/books/open.epub", nil, runs[1].action)
        TestRunner:assertTrue(note:find("The text it stands in, for context (the selection is marked >>>like this<<<):\n"
            .. "The carter kept >>>the toll ledger<<< through the winter. A lantern still burns on the table.", 1, true) ~= nil, note)
        TestRunner:assertEqual(#kinds, 1)
        local needed = WC.neededKinds(f, runs[1].action)
        TestRunner:assertEqual(needed[1].kind, "nearby_text")
        TestRunner:assertEqual(needed[1].required, false, "optional: the run goes on without it")
        -- a translation and a dictionary-shaped answer are about the words alone
        rows = menu()
        rows["Translate"]()
        TestRunner:assertEqual(runs[2].cfg.features._xray_context_prefix, nil, "no note before a text to translate")
        TestRunner:assertEqual(runs[2].cfg.features._window_chat.kind, "footnote", "the kind is on record all the same")
        TestRunner:assertEqual(WC.neededKinds(runs[2].cfg.features, runs[2].action), nil, "and a translation takes nothing of the window's text")
        rows = menu()
        rows["Quick Define"]()
        TestRunner:assertEqual(runs[3].cfg.features._xray_context_prefix, nil)
        TestRunner:assertEqual(runs[3].cfg.features.dictionary_context, "", "never a sentence of the open book: the window's is put there at the dispatch")
        TestRunner:assertEqual(runs[3].cfg.features._no_context_available, nil, "the window has the words' sentence: the answer's window can switch it off and on")
        -- (its prompt has the dictionary's place for context)
        runs[3].action.prompt = "Define {highlighted_text}\n\n{context_section}"
        TestRunner:assertEqual(WC.neededKinds(runs[3].cfg.features, runs[3].action)[1].kind, "nearby_text")
        -- words that are not in the window's text have no sentence there
        rows = menu({ text = "a phrase from elsewhere" })
        rows["Quick Define"]()
        TestRunner:assertEqual(runs[4].cfg.features._no_context_available, true)
        TestRunner:assertEqual(runs[4].cfg.features._original_context, "")
        table.remove(runs)
        -- the reader's setting on Nothing: nothing of the window's text with a quick row
        base.features.window_selection_context = "none"
        rows = menu()
        rows["Quick Explain"]()
        TestRunner:assertEqual(runs[4].cfg.features._window_chat.mode, "none")
        TestRunner:assertEqual(WC.neededKinds(runs[4].cfg.features, runs[4].action), nil)
        table.remove(runs)
        base.features.window_selection_context = nil
        -- a general chat's window: no book to speak of
        rows = menu({ document_path = "__GENERAL_CHATS__", window = { kind = "chat", text = "An answer." } })
        rows["Quick Explain"]()
        TestRunner:assertEqual(runs[4].cfg.features._xray_context_prefix,
            "(Note: The reader selected the text below in a chat with an AI assistant. It may be the assistant's own earlier answer, not text from the work itself. "
            .. require("koassistant.ui.window_chat").NOTE_RULE .. ")")
        -- a window that says nothing of itself: the run is as before
        rows = menu({ window = false })
        rows["Quick Explain"]()
        TestRunner:assertEqual(runs[5].cfg.features._window_chat, nil)
        TestRunner:assertEqual(runs[5].cfg.features._xray_context_prefix, nil)
        -- the switch off: no row
        features.selection_menu_chat = false
        rows, order = menu()
        TestRunner:assertEqual(order, "Copy | Translate | Quick Define | Quick Explain")
        -- every caller of the menu hands over what its window is, or has none to chat about
        local main = read("main.lua")
        for _i, kind in ipairs({ 'kind = "viewer"', 'window = require("koassistant.ui.dict_buttons").windowOf(dql_self,', 'kind = "footnote"' }) do
            TestRunner:assertTrue(main:find(kind, 1, true) ~= nil, "main.lua: " .. kind)
        end
        TestRunner:assertTrue(read("koassistant/ui/dict_buttons.lua"):find('kind = popup.is_wiki and "wikipedia" or "dictionary",', 1, true) ~= nil)
        TestRunner:assertTrue(read("koassistant/xray/xray_browser.lua"):find('kind = "xray"', 1, true) ~= nil)
        TestRunner:assertTrue(read("koassistant/ui/chatgptviewer.lua"):find("window = ChatGPTViewer.windowDescription(self),", 1, true) ~= nil)
    end)
    restore()
    Dialogs.executeDirectAction, WindowChat.start = real_run, real_start
    package.loaded[cache_key] = had_cache
    if not ok then error(err, 0) end
end)

-- B829, the windows KOReader opens: its dictionary and Wikipedia window, a
-- footnote popup and a text viewer carry no book. One opened from a window of
-- another book than the open one, or of a general chat, belongs with that
-- window, and so does everything opened from there in turn (the maintainer,
-- 2026-12-03: "once a book's owned window is opened, the rest belongs to it").
TestRunner:test("a window that names no owner belongs to the nearest window under it that does (B829)", function()
    local UIManager = require("ui/uimanager")
    local saved = UIManager._window_stack
    local function chat(path) return { ownerPath = function() return path end } end
    local reader, wiki, dict, viewer = {}, {}, {}, {}
    local function under(stack, widget)
        local entries = {}
        for i, w in ipairs(stack) do entries[i] = { widget = w } end
        UIManager._window_stack = entries
        local owner = Viewer.ownerUnder(widget)
        UIManager._window_stack = saved
        return owner
    end
    local b_chat = chat("/books/b.epub")
    TestRunner:assertEqual(under({ reader, b_chat, wiki }, wiki), "/books/b.epub", "a Wikipedia article opened from another book's chat")
    TestRunner:assertEqual(under({ reader, b_chat, wiki, dict }, dict), "/books/b.epub", "a word held in that article: the same book")
    TestRunner:assertEqual(under({ reader, b_chat, wiki, dict, viewer }, viewer), "/books/b.epub", "and on, whatever is opened from there")
    TestRunner:assertEqual(under({ reader, chat("__GENERAL_CHATS__"), dict }, dict), "__GENERAL_CHATS__", "a general chat's window: its store")
    TestRunner:assertEqual(under({ reader, dict }, dict), nil, "a window over the open book: nobody says, the open book's")
    TestRunner:assertEqual(under({ reader, chat(nil), dict }, dict), nil, "a chat that names nothing leaves it so")
    -- a window asked about is never its own owner; the one on top is asked when none is named
    TestRunner:assertEqual(under({ reader, b_chat }, b_chat), nil, "under it, not itself")
    TestRunner:assertEqual(under({ reader, b_chat, wiki }, nil), "/books/b.epub", "from the window on top")
    TestRunner:assertEqual(under({ reader, b_chat }, {}), "/books/b.epub", "a window not shown yet: from the top")
    -- the two other ways a window names its owner
    TestRunner:assertEqual(under({ reader, { _koassistant_owner = "/books/x.epub" }, viewer }, viewer), "/books/x.epub",
        "an X-Ray's own page")
    TestRunner:assertEqual(under({ reader, { _koassistant_lookup_book = "/books/c.epub" }, dict }, dict), "/books/c.epub",
        "a dictionary window that carried its lookup's book")
    -- the nearest one wins
    TestRunner:assertEqual(under({ reader, b_chat, chat("/books/c.epub"), dict }, dict), "/books/c.epub")
    -- and the X-Ray browser tags its list; an entry's page is a chat window
    -- that names the X-Ray's book (ownBookConfiguration, by its _artifact_file)
    local xb = read("koassistant/xray/xray_browser.lua")
    TestRunner:assertTrue(xb:find("self.menu._koassistant_owner = self.metadata.book_file", 1, true) ~= nil)
    local page = Viewer.ownBookConfiguration({ document_path = "/books/open.epub", features = {} }, true, "/books/x.epub")
    TestRunner:assertEqual(under({ reader, { ownerPath = Viewer.ownerPath, configuration = page }, dict }, dict), "/books/x.epub")
end)

TestRunner:test("hasLetter: a number, a mark or a font's own glyph is no word to look up", function()
    for _i, text in ipairs({ "lantern", "4th", "caf\u{00E9}", "\u{0633}\u{0628}\u{064A}\u{0644}", "\u{05E9}\u{05DC}\u{05D5}\u{05DD}",
        "\u{6771}\u{4EAC}", "\u{0E44}\u{0E17}\u{0E22}", "\u{0915}", "(a)", "\u{0645}\u{064F}" }) do
        TestRunner:assertTrue(Viewer.hasLetter(text), text)
    end
    for _i, text in ipairs({ "", "12", "3.14", "\u{0662}", "\u{06F5}", "\u{FD3F}\u{0667}\u{FD3E}", "\u{06DD}\u{0661}\u{0662}",
        "\u{2014}", "...", "\u{201C}\u{201D}", "\u{E01A}", "\u{064E}", "\u{0967}", "\u{FF11}\u{FF12}", "\u{1F600}", "\u{3002}" }) do
        TestRunner:assertFalse(Viewer.hasLetter(text), "no letter in: " .. text)
    end
    TestRunner:assertFalse(Viewer.hasLetter(nil))
    TestRunner:assertFalse(Viewer.hasLetter(12))
end)

return TestRunner:summary()
