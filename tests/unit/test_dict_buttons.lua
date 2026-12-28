--[[
Unit Tests for koassistant/ui/dict_buttons.lua

Covers the dependency-free decision logic shared by both dictionary-popup
button adapters in main.lua (new addToDictButtons API + legacy onDictButtonsReady):
- spec id formatting & ordering (zero-padded so KOReader's orderedPairs keeps order)
- row-group assignment (rows of 3)
- our-key detection for stale clearing
- visibility gating (wiki / empty word / requires_open_book / requires_xray_cache)
- non-reader-lookup flag consumption (idempotent)
- row splitting

main.lua itself can't be loaded under the harness (pulls in KOReader UI modules),
so the bug-prone logic lives in this pure module and is exercised here.

Run: lua tests/run_tests.lua --unit
]]

package.path = package.path .. ";./?.lua;./?/init.lua"
require("tests.lib.mock_koreader")

local DictButtons = require("koassistant.ui.dict_buttons")

local T = {
    passed = 0,
    failed = 0,
}

function T:test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        self.passed = self.passed + 1
        print(string.format("  ✓ %s", name))
    else
        self.failed = self.failed + 1
        print(string.format("  ✗ %s: %s", name, tostring(err)))
    end
end

function T:assert(condition, message)
    if not condition then error(message or "Assertion failed", 2) end
end

function T:assertEquals(actual, expected, message)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s",
            message or "Values not equal", tostring(expected), tostring(actual)), 2)
    end
end

function T:runAll()
    print("\nDictButtons (dictionary popup helpers)")

    -- ---- specId / ordering ----
    self:test("specId is zero-padded and embeds the action id", function()
        self:assertEquals(DictButtons.specId(1, "dictionary"), "koassistant_dict_01_dictionary")
        self:assertEquals(DictButtons.specId(12, "xray_lookup"), "koassistant_dict_12_xray_lookup")
    end)

    self:test("specId order survives alphabetical (orderedPairs) sorting", function()
        -- KOReader iterates _dict_buttons with byte-lexicographic orderedPairs.
        -- Build ids for 12 actions, sort as strings, expect 1..12 order preserved.
        local ids = {}
        for i = 1, 12 do ids[i] = DictButtons.specId(i, "act" .. i) end
        local sorted = {}
        for i = 1, #ids do sorted[i] = ids[i] end
        table.sort(sorted)  -- string sort, mimicking orderedPairs
        for i = 1, 12 do
            self:assertEquals(sorted[i], ids[i], "position " .. i .. " must keep insertion order")
        end
    end)

    -- ---- rowGroup (rows of 3) ----
    self:test("rowGroup buckets indices into rows of 3", function()
        self:assertEquals(DictButtons.rowGroup(1), "koassistant_dict_row1")
        self:assertEquals(DictButtons.rowGroup(3), "koassistant_dict_row1")
        self:assertEquals(DictButtons.rowGroup(4), "koassistant_dict_row2")
        self:assertEquals(DictButtons.rowGroup(6), "koassistant_dict_row2")
        self:assertEquals(DictButtons.rowGroup(7), "koassistant_dict_row3")
    end)

    -- ---- label ----
    self:test("label: as shipped the (KOA) mark only on names KOReader has too; every button where picked", function()
        self:assertEquals(DictButtons.label("AI Dictionary"), "AI Dictionary", "as shipped")
        self:assertEquals(DictButtons.label("Dictionary", nil, { id = "dictionary", text = "Dictionary" }),
            "Dictionary (KOA)", "a name KOReader has too, as shipped")
        self:assertEquals(DictButtons.label("AI Dictionary", { show_koa_suffix_in_dictionary = true }),
            "AI Dictionary (KOA)", "every button")
    end)

    self:test("label drops the suffix where the reader picked Never (B348)", function()
        self:assertEquals(DictButtons.label("AI Wiki", { show_koa_suffix_in_dictionary = false }), "AI Wiki")
        self:assertEquals(DictButtons.label("AI Wiki", { show_koa_suffix_in_highlight = false,
            show_koa_suffix_in_dictionary = true }), "AI Wiki (KOA)", "the highlight menu's choice does not reach it")
        local spec = DictButtons.scaffold({ id = "ai_wiki" }, 4, "AI Wiki",
            { show_koa_suffix_in_dictionary = false })
        self:assertEquals(spec.text, "AI Wiki")
    end)

    self:test("label, only names KOReader has too: by the action's own name, and the Chat button by its own word (B875)", function()
        local f = { show_koa_suffix_in_dictionary = "same_name" }
        self:assertEquals(DictButtons.label("Dictionary", f, { id = "dictionary", text = "Dictionary" }), "Dictionary (KOA)")
        self:assertEquals(DictButtons.label("Quick Define", f, { id = "quick_define", text = "Quick Define" }), "Quick Define")
        self:assertEquals(DictButtons.label("+Note", f), "+Note", "a button that is no action is named by its label")
        self:assertEquals(DictButtons.label("Chat", f, { id = "lookup_chat", text = "Chat", keeps_koa_mark = true }), "Chat (KOA)")
        -- the scaffold hands its action on
        self:assertEquals(DictButtons.scaffold({ id = "dictionary", text = "Dictionary" }, 1, "Dictionary 📄", f).text,
            "Dictionary 📄 (KOA)")
        self:assertEquals(DictButtons.scaffold({ id = "ai_wiki", text = "AI Wiki" }, 4, "AI Wiki", f).text, "AI Wiki")
        self:assertEquals(DictButtons.scaffold({ id = "lookup_chat", text = "Chat", keeps_koa_mark = true }, 7, "Chat", f).text,
            "Chat (KOA)")
    end)

    -- ---- scaffold ----
    self:test("scaffold returns conditional, bold, correctly-keyed spec", function()
        local spec = DictButtons.scaffold({ id = "ai_wiki" }, 4, "AI Wiki", { show_koa_suffix_in_dictionary = true })
        self:assertEquals(spec.id, "koassistant_dict_04_ai_wiki")
        self:assertEquals(spec.text, "AI Wiki (KOA)")
        self:assertEquals(spec.font_bold, true)
        self:assertEquals(spec.conditional, true)
        self:assertEquals(spec.row_group, "koassistant_dict_row2")
    end)

    -- ---- ourKeys (stale clearing) ----
    self:test("ourKeys returns only koassistant_dict_ keys, leaves foreign", function()
        local dict_buttons = {
            koassistant_dict_01_dictionary = {},
            koassistant_dict_02_xray_lookup = {},
            prev_dict = {},                 -- built-in KOReader button
            wikipedia = {},                 -- another plugin / built-in
        }
        local keys = DictButtons.ourKeys(dict_buttons)
        table.sort(keys)
        self:assertEquals(#keys, 2)
        self:assertEquals(keys[1], "koassistant_dict_01_dictionary")
        self:assertEquals(keys[2], "koassistant_dict_02_xray_lookup")
    end)

    self:test("ourKeys on nil/empty returns empty list", function()
        self:assertEquals(#DictButtons.ourKeys(nil), 0)
        self:assertEquals(#DictButtons.ourKeys({}), 0)
    end)

    -- ---- shouldShow gating ----
    local function popup(opts)
        opts = opts or {}
        return { is_wiki = opts.is_wiki, word = opts.word == nil and "hello" or opts.word }
    end

    self:test("shouldShow: normal action on a normal popup -> true", function()
        self:assert(DictButtons.shouldShow(popup(), {}, true, nil))
    end)

    self:test("shouldShow: Wikipedia popup -> false", function()
        self:assert(not DictButtons.shouldShow(popup({ is_wiki = true }), {}, true, nil))
    end)

    self:test("shouldShow: empty/no word -> false", function()
        self:assert(not DictButtons.shouldShow(popup({ word = "" }), {}, true, nil))
        self:assert(not DictButtons.shouldShow(popup({ word = false }), {}, true, nil))
    end)

    self:test("shouldShow: requires_open_book with no document -> false", function()
        self:assert(not DictButtons.shouldShow(popup(), { requires_open_book = true }, false, nil))
        self:assert(DictButtons.shouldShow(popup(), { requires_open_book = true }, true, nil))
    end)

    self:test("shouldShow: requires_xray_cache gates on has_xray_fn", function()
        local action = { requires_xray_cache = true }
        self:assert(not DictButtons.shouldShow(popup(), action, true, function() return false end))
        self:assert(DictButtons.shouldShow(popup(), action, true, function() return true end))
    end)

    self:test("shouldShow: has_xray_fn only called when action requires it", function()
        local calls = 0
        local fn = function() calls = calls + 1; return true end
        DictButtons.shouldShow(popup(), {}, true, fn)                       -- normal action
        self:assertEquals(calls, 0, "must not probe X-Ray cache for normal actions")
        DictButtons.shouldShow(popup(), { requires_xray_cache = true }, true, fn)
        self:assertEquals(calls, 1, "must probe X-Ray cache for conditional X-Ray action")
    end)

    -- ---- consumeNonReader (idempotent flag transfer) ----
    self:test("consumeNonReader transfers flag from dict to popup, clears dict", function()
        local dict = { _koassistant_non_reader_lookup = true }
        local p = {}
        local v = DictButtons.consumeNonReader(p, dict)
        self:assertEquals(v, true)
        self:assertEquals(p._koassistant_non_reader, true)
        self:assertEquals(dict._koassistant_non_reader_lookup, nil, "flag must be consumed")
    end)

    self:test("consumeNonReader defaults to false when no flag set", function()
        local p = {}
        self:assertEquals(DictButtons.consumeNonReader(p, {}), false)
        self:assertEquals(p._koassistant_non_reader, false)
    end)

    self:test("consumeNonReader is idempotent across rebuilds", function()
        local p = {}
        DictButtons.consumeNonReader(p, { _koassistant_non_reader_lookup = true })  -- captures true
        -- Second call (e.g. pagination rebuild) with a fresh non-reader flag set:
        -- must NOT overwrite the value already captured for this popup.
        local dict2 = { _koassistant_non_reader_lookup = true }
        DictButtons.consumeNonReader(p, dict2)
        self:assertEquals(p._koassistant_non_reader, true)
        self:assertEquals(dict2._koassistant_non_reader_lookup, true,
            "second call must not consume a new flag once popup value is set")
    end)

    self:test("consumeNonReader tolerates nil dict", function()
        local p = {}
        self:assertEquals(DictButtons.consumeNonReader(p, nil), false)
    end)

    self:test("consumeNonReader transfers lookup book alongside flag, clears dict", function()
        local dict = {
            _koassistant_non_reader_lookup = true,
            _koassistant_lookup_book = "/books/other.epub",
        }
        local p = {}
        DictButtons.consumeNonReader(p, dict)
        self:assertEquals(p._koassistant_lookup_book, "/books/other.epub")
        self:assertEquals(dict._koassistant_lookup_book, nil, "book must be consumed")
        -- Rebuild with a fresh dict: captured book must survive (idempotence)
        DictButtons.consumeNonReader(p, { _koassistant_lookup_book = "/books/third.epub" })
        self:assertEquals(p._koassistant_lookup_book, "/books/other.epub")
    end)

    self:test("consumeNonReader leaves lookup book nil when dict has none", function()
        local p = {}
        DictButtons.consumeNonReader(p, { _koassistant_non_reader_lookup = true })
        self:assertEquals(p._koassistant_lookup_book, nil)
    end)

    -- ---- what goes along with a lookup (B1019) ----
    -- (KOReader hands on the word alone: all else waits on its dictionary
    -- module, and not every lookup ends in a window that takes it)
    local function marks(dict)
        local out = {}
        for key in pairs(dict) do out[#out + 1] = (key:gsub("^_koassistant_", "")) end
        table.sort(out)
        return table.concat(out, " ")
    end
    local PASSAGE = { pos0 = "a", pos1 = "b", text = "lantern" }

    self:test("withMarks: a lookup of the plugin's own brings its own marks and nothing an earlier one left", function()
        local dict = { _koassistant_keep_selection = PASSAGE, _koassistant_lookup_book = "/books/other.epub" }
        local during
        local ok = DictButtons.withMarks(dict, { _koassistant_non_reader_lookup = true }, function() during = marks(dict) end)
        self:assertEquals(ok, true)
        self:assertEquals(during, "non_reader_lookup own_lookup", "in the call: its own marks, and the word that they are")
        self:assertEquals(marks(dict), "non_reader_lookup", "after it they wait for the window")
        -- a lookup that fails has no window to come
        local err
        ok, err = DictButtons.withMarks(dict, { _koassistant_keep_selection = PASSAGE }, function() error("no dictionary", 0) end)
        self:assertEquals(ok, false)
        self:assertEquals(err, "no dictionary")
        self:assertEquals(marks(dict), "")
    end)

    self:test("startClean: only the plugin's own lookup, and KOReader's dictionary going on, keep the marks", function()
        local close = function() end
        local function after(own, is_sane, callback)
            local dict = { _koassistant_non_reader_lookup = true, _koassistant_lookup_book = "/books/other.epub",
                _koassistant_lookup_window = {}, _koassistant_lookup_spot = {}, _koassistant_keep_selection = PASSAGE,
                _koassistant_own_lookup = own or nil }
            local by_name = DictButtons.startClean(dict, is_sane, callback)
            return marks(dict) .. (by_name and " | by name" or "")
        end
        local ALL = "keep_selection lookup_book lookup_spot lookup_window non_reader_lookup"
        self:assertEquals(after(true, false, nil), ALL, "the plugin's own (the word that it is, is for this one call)")
        self:assertEquals(after(true, nil, close), ALL, "and through a window of KOReader's, with that window's callback")
        -- KOReader's dictionary is what is meant then, whatever the bypass and the X-Ray's card would do (B1161)
        self:assertEquals(after(false, true, close), ALL .. " | by name", "Search with preset, a window made larger")
        self:assertEquals(after(true, true, close), ALL .. " | by name", "larger, with what that window knew")
        self:assertEquals(after(false, false, nil), "", "a word held on the page")
        self:assertEquals(after(false, true, nil), "", "a typed word, a row of the history, the Vocabulary builder")
        self:assertEquals(after(false, nil, nil), "", "a result's word held in KOReader's window, another plugin's lookup")
        self:assertEquals(after(false, nil, close), "", "a word held in a window of KOReader's while the plugin leaves those alone")
    end)

    -- ---- from one window of KOReader's to the next (B1161) ----
    self:test("handOn and knownBy: what a window knows of its lookup is what the next one is given", function()
        local window = { kind = "chat", for_word = "lantern", at = 5 }
        local popup = { word = "lantern", _koassistant_non_reader = true, _koassistant_lookup_book = "/books/other.epub",
            _koassistant_lookup_window = window, _koassistant_keep_selection = PASSAGE }
        local dict = {}
        DictButtons.handOn(dict, DictButtons.knownBy(popup))
        self:assertEquals(marks(dict), "keep_selection lookup_book lookup_window non_reader_lookup")
        self:assertEquals(dict._koassistant_lookup_window ~= window, true, "a copy: the window keeps its own")
        self:assertEquals(window.at, 5)
        self:assertEquals(DictButtons.lookupWindowFor(dict._koassistant_lookup_window, "lantern", os.time()) ~= nil, true,
            "fresh again, however long the first window stood")
        -- the window it opens reads the same from them, however often
        local larger = { word = "lantern" }
        self:assertEquals(DictButtons.consumeNonReader(larger, dict), true)
        self:assertEquals(DictButtons.takeKeepSelection(larger, dict, {}), PASSAGE)
        self:assertEquals(larger._koassistant_lookup_book, "/books/other.epub")
        self:assertEquals(larger._koassistant_lookup_window.kind, "chat")
        self:assertEquals(marks(dict), "", "and takes them")
        -- a word of the page knows nothing: nothing of an earlier lookup stays either
        dict = { _koassistant_non_reader_lookup = true, _koassistant_lookup_book = "/books/third.epub" }
        DictButtons.handOn(dict, DictButtons.knownBy({ word = "lantern", _koassistant_non_reader = false,
            _koassistant_lookup_window = false }))
        self:assertEquals(marks(dict), "")
        -- the passage of the first window's word: the next one settles it from that window again
        self:assertEquals(DictButtons.knownBy({ word = "table", _koassistant_keep_selection = PASSAGE,
            _koassistant_keep_onward = true }).keep_selection, nil)
    end)

    self:test("larger: KOReader's window made larger is given all this one knew, and nothing lies about after it", function()
        local popup = { word = "lantern", _koassistant_non_reader = true, _koassistant_lookup_book = "/books/other.epub",
            _koassistant_lookup_window = { kind = "chat", for_word = "lantern" } }
        -- (KOReader's own: the lookup, with something to do at the end; its answer says that there was one)
        local dict = { _koassistant_keep_selection = PASSAGE }
        local during, by_name
        self:assertEquals(DictButtons.larger(dict, popup, function(window)
            self:assertEquals(window, popup)
            by_name = DictButtons.startClean(dict, true, function() end)
            during = marks(dict)
            return true
        end), true)
        self:assertEquals(by_name, true)
        self:assertEquals(during, "lookup_book lookup_window non_reader_lookup", "its own alone, no earlier passage")
        self:assertEquals(marks(dict), during, "they wait for the larger window")
        -- it is large already: no lookup, no window to come
        dict = {}
        self:assertEquals(DictButtons.larger(dict, popup, function() return false end), false)
        self:assertEquals(marks(dict), "")
        -- KOReader's failure is KOReader's
        local ok, err = pcall(DictButtons.larger, dict, popup, function() error("no such dictionary", 0) end)
        self:assertEquals(tostring(ok) .. " " .. tostring(err), "false no such dictionary")
        self:assertEquals(marks(dict), "")
    end)

    self:test("wordPlace: where the window's word stands in the book, and no other word's place", function()
        local how = { clean = function(text) return (text:gsub(",$", "")) end }
        local passage = { pos0 = "p0", pos1 = "p1", text = "lantern," }
        local function placeOf(o)
            local popup = { word = "Lantern", _koassistant_keep_selection = passage }
            for k, v in pairs(o or {}) do popup[k] = v end
            return DictButtons.wordPlace(popup, how)
        end
        self:assertEquals(placeOf(), passage, "its definition was kept, or the window came from an answer about it")
        self:assertEquals(placeOf({ _koassistant_keep_onward = true }), nil, "looked up onward: the passage is the first word's")
        self:assertEquals(placeOf({ _koassistant_non_reader = true }), nil, "a word of a window")
        self:assertEquals(placeOf({ word = "brass lantern" }), nil, "an answer about another passage")
        self:assertEquals(placeOf({ _koassistant_keep_selection = false }), nil, "none is known")
        self:assertEquals(DictButtons.wordPlace(nil, how), nil)
        local live = { pos0 = "a", pos1 = "b", text = "lantern" }
        self:assertEquals(placeOf({ highlight = { selected_text = live } }), live, "KOReader's own selection comes first")
    end)

    self:test("lend: KOReader holds the word's place for one call, never in place of a selection of its own", function()
        local place = { pos0 = "p0", pos1 = "p1", text = "lantern", sboxes = {} }
        local highlight, seen = {}, {}
        local function call() seen[#seen + 1] = highlight.selected_text or false end
        DictButtons.lend(highlight, place, call)
        self:assertEquals(seen[1] and seen[1].pos0 .. " " .. seen[1].text, "p0 lantern")
        self:assertEquals(seen[1].sboxes == place.sboxes and seen[1] ~= place, true, "all of it, on a table of its own")
        self:assertEquals(highlight.selected_text, nil, "and gives it back")
        -- a call that fails says so, and leaves nothing selected
        local ok, err = pcall(DictButtons.lend, highlight, place, function() error("no such page", 0) end)
        self:assertEquals(tostring(ok) .. " " .. tostring(err), "false no such page")
        self:assertEquals(highlight.selected_text, nil)
        -- the call alone: nothing is known, or a part of a page's image that has no words
        DictButtons.lend(highlight, nil, call)
        DictButtons.lend(highlight, { pos0 = { picked = {} }, pos1 = {}, text = "lantern" }, call)
        self:assertEquals(tostring(seen[2]) .. " " .. tostring(seen[3]), "false false")
        local ran = 0
        DictButtons.lend(nil, place, function() ran = ran + 1 end)
        self:assertEquals(ran, 1, "no highlight module (the file browser)")
        -- KOReader's own selection stays, and one made meanwhile
        local own, new = { text = "brass" }, { text = "table" }
        highlight.selected_text = own
        DictButtons.lend(highlight, place, call)
        self:assertEquals(seen[4] == own and highlight.selected_text == own, true)
        highlight.selected_text = nil
        DictButtons.lend(highlight, place, function() highlight.selected_text = new end)
        self:assertEquals(highlight.selected_text, new)
    end)

    self:test("madeInside: the same word again keeps all, any other word stands nowhere in the text", function()
        local window = { kind = "chat", for_word = "Lantern", at = 5 }
        local first = { word = "Lantern", non_reader = true, lookup_book = "/books/other.epub", lookup_window = window }
        local function after(word, windows, dict, how)
            dict = dict or {}
            DictButtons.madeInside(dict, word, windows, how)
            return marks(dict), dict
        end
        self:assertEquals((after("lantern", {})), "", "no dictionary window is open: a word of the page, a typed one")
        -- over a word of the page, whose selection KOReader still holds
        local page = { word = "lantern" }
        self:assertEquals((after("table", { page })), "non_reader_lookup", "not in the page's sentence")
        self:assertEquals((after("lantern", { page })), "", "the page's own word, with another preset")
        -- over a word of a chat of another book
        local left, dict = after("table", { first })
        self:assertEquals(left, "lookup_book non_reader_lookup", "nor in the chat's; of that chat's book")
        self:assertEquals(dict._koassistant_lookup_book, "/books/other.epub")
        left, dict = after("lantern", { first }, nil, { fold = string.lower })
        self:assertEquals(left, "lookup_book lookup_window non_reader_lookup", "the chat's own word, whatever its capitals")
        self:assertEquals(dict._koassistant_lookup_window.kind, "chat")
        self:assertEquals(window.at, 5, "the first window's description is its own")
        -- one window over the other: the nearest that is about the word; another word is the first one's book's
        local typed = { word = "table", non_reader = true, lookup_book = "/books/other.epub" }
        self:assertEquals((after("table", { page, typed })), "lookup_book non_reader_lookup")
        self:assertEquals((after("lantern", { page, typed })), "", "back to the page's word: its sentence is there again")
        self:assertEquals((after("brass", { page, typed })), "non_reader_lookup")
        self:assertEquals((after("lantern", { page, first }, nil, { fold = string.lower })),
            "lookup_book lookup_window non_reader_lookup", "the word of a chat opened over the page's: the chat's")
        -- a lookup that says itself where its word stands is left alone, and so is a passage to keep a definition on
        self:assertEquals((after("table", { first }, { _koassistant_non_reader_lookup = true })), "non_reader_lookup")
        self:assertEquals((after("table", { page }, { _koassistant_lookup_window = window })), "lookup_window")
        left, dict = after("table", { page }, { _koassistant_keep_selection = PASSAGE })
        self:assertEquals(left, "keep_selection non_reader_lookup")
        self:assertEquals(dict._koassistant_keep_selection, PASSAGE)
        -- a book that lies there from nobody's lookup is not the word's
        self:assertEquals((after("table", { page }, { _koassistant_lookup_book = "/books/third.epub" })), "non_reader_lookup")
    end)

    self:test("a Wikipedia window takes nothing of a dictionary lookup, and it is gone", function()
        local dict = { _koassistant_non_reader_lookup = true, _koassistant_lookup_book = "/books/other.epub",
            _koassistant_lookup_window = { for_word = "lantern" }, _koassistant_keep_selection = PASSAGE }
        local p = { is_wiki = true, word = "lantern" }
        self:assertEquals(DictButtons.consumeNonReader(p, dict), false)
        self:assertEquals(p._koassistant_lookup_book, nil, "not that window's book")
        self:assertEquals(p._koassistant_lookup_window, nil)
        self:assertEquals(DictButtons.takeKeepSelection(p, dict, {}), nil, "nor its passage")
        self:assertEquals(marks(dict), "")
        -- the passage of the dictionary window it was opened from, as before (B800)
        p = { is_wiki = true, word = "lantern" }
        self:assertEquals(DictButtons.takeKeepSelection(p, {}, { { _koassistant_keep_selection = PASSAGE } }), PASSAGE)
    end)

    -- ---- splitRows ----
    local function rowSizes(rows)
        local sizes = {}
        for i = 1, #rows do sizes[i] = #rows[i] end
        return table.concat(sizes, ",")
    end

    self:test("splitRows groups into rows of 3 with partial last row", function()
        self:assertEquals(rowSizes(DictButtons.splitRows({ 1, 2, 3, 4, 5 })), "3,2")
        self:assertEquals(rowSizes(DictButtons.splitRows({ 1, 2, 3 })), "3")
        self:assertEquals(rowSizes(DictButtons.splitRows({ 1, 2, 3, 4, 5, 6 })), "3,3")
        self:assertEquals(rowSizes(DictButtons.splitRows({ 1, 2, 3, 4, 5, 6, 7 })), "3,3,1")
        self:assertEquals(rowSizes(DictButtons.splitRows({ 1 })), "1")
        self:assertEquals(#DictButtons.splitRows({}), 0)
    end)

    self:test("splitRows preserves element order and contents", function()
        local rows = DictButtons.splitRows({ "a", "b", "c", "d" })
        self:assertEquals(rows[1][1], "a")
        self:assertEquals(rows[1][3], "c")
        self:assertEquals(rows[2][1], "d")
    end)

    print(string.format("\nResults: %d passed, %d failed\n", self.passed, self.failed))
    return self.failed == 0
end

-- Run directly
if arg and arg[0] and arg[0]:match("test_dict_buttons%.lua$") then
    local success = T:runAll()
    os.exit(success and 0 or 1)
end

return T
