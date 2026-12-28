-- A word added to KOReader's Vocabulary builder by hand (B827, B582).
--
-- The builder is handed a word and nothing else: it reads the sentence
-- around the word itself, from the selection KOReader holds at that moment.
-- A reader who taps +Vocab in a dictionary window, or the row of the minimal
-- popup's mark, does so long after that selection is gone, so the word was
-- stored without its sentence. The window knows the word's place in the book
-- (the same place Save to Note uses) and lends it to KOReader for the one
-- call. The minimal popup, where a quick definition lands by default, had no
-- way to add the word at all.
--
-- Here: the add itself (what the builder is handed and what it can read
-- while it is handed it), the row and the cases that have none, and the
-- wiring of both doors.
--
-- Run: lua tests/unit/test_vocabulary_add.lua  (or lua tests/run_tests.lua --unit)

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
print("  A word added to the Vocabulary builder by hand")
print(string.rep("=", 50))

local Viewer = require("koassistant.ui.chatgptviewer")

local function read(path)
    local f = assert(io.open(PLUGIN_DIR .. "/" .. path, "r"))
    local s = f:read("*a")
    f:close()
    return s
end

-- A reader with the Vocabulary builder, and what the builder is handed
local function reader(o)
    o = o or {}
    local seen = {}
    local ui = {
        doc_props = { display_title = "A Book" },
        dictionary = { cleanSelection = function(_self, word) return (word:gsub("[%p]+$", "")) end },
        highlight = { selected_text = o.koreader_selection },
    }
    if o.builder ~= false then ui.vocabbuilder = {} end
    function ui:handleEvent(event)
        if o.fails then error("the builder failed", 0) end
        local held = self.highlight.selected_text
        seen[#seen + 1] = { name = event.name, word = event.args[1], title = event.args[2], by_hand = event.args[3],
            selection = held and (tostring(held.text) .. "@" .. tostring(held.pos0) .. ":" .. tostring(held.pos1)) or "none" }
    end
    return ui, seen
end
-- The chat window, as far as these functions know it
local function window(fields)
    local w = { configuration = { features = { _dictionary_action = true } }, original_highlighted_text = "lantern," }
    for k, v in pairs(fields or {}) do w[k] = v end
    return setmetatable(w, { __index = Viewer })
end
-- Run with a reader and KOReader's event class in place of the mock's
local function with(ui, fn)
    local key_ui, key_event = "apps/reader/readerui", "ui/event"
    local had_ui, had_event = package.loaded[key_ui], package.loaded[key_event]
    package.loaded[key_ui] = { instance = ui }
    package.loaded[key_event] = { new = function(_self, name, ...) return { name = name, args = { ... } } end }
    local ok, err = pcall(fn)
    package.loaded[key_ui], package.loaded[key_event] = had_ui, had_event
    if not ok then error(err, 0) end
end

TestRunner:test("the word is handed over cleaned, by hand, and the builder can read its sentence while it is", function()
    local ui, seen = reader()
    with(ui, function()
        local w = window({ selection_data = { text = "lantern,", pos0 = "p0", pos1 = "p1" } })
        local added, word = w:addToVocabulary()
        TestRunner:assertEqual(added, true)
        TestRunner:assertEqual(word, "lantern", "as KOReader's own lookups store a word")
        TestRunner:assertEqual(#seen, 1)
        TestRunner:assertEqual(seen[1].name, "WordLookedUp")
        TestRunner:assertEqual(seen[1].word .. " | " .. seen[1].title .. " | " .. tostring(seen[1].by_hand), "lantern | A Book | true")
        TestRunner:assertEqual(seen[1].selection, "lantern,@p0:p1", "the word's place in the book is KOReader's selection for that call")
        TestRunner:assertEqual(ui.highlight.selected_text, nil, "and for that call alone: a tap afterwards ends no selection")
        TestRunner:assertEqual(w._vocab_word_added, true)
    end)
end)

TestRunner:test("a selection KOReader holds is the reader's: left as it is; and a word with no place is still added", function()
    local theirs = { text = "another passage", pos0 = "x0", pos1 = "x1" }
    local ui, seen = reader({ koreader_selection = theirs })
    with(ui, function()
        local w = window({ selection_data = { text = "lantern,", pos0 = "p0", pos1 = "p1" } })
        TestRunner:assertEqual(w:addToVocabulary(), true)
        TestRunner:assertEqual(seen[1].selection, "another passage@x0:x1")
        TestRunner:assertEqual(ui.highlight.selected_text, theirs, "nothing of theirs is taken away")
    end)
    -- a word selected in a window, not in the book: no place, no sentence, the word all the same
    ui, seen = reader()
    with(ui, function()
        TestRunner:assertEqual(window():addToVocabulary(), true)
        TestRunner:assertEqual(seen[1].selection, "none")
        TestRunner:assertEqual(ui.highlight.selected_text, nil)
    end)
end)

TestRunner:test("no builder, no word, a builder that fails", function()
    local ui, seen = reader({ builder = false })
    with(ui, function()
        local added, why = window():addToVocabulary()
        TestRunner:assertEqual(added, false)
        TestRunner:assertEqual(why, "unavailable", "the plugin is turned off in KOReader")
        TestRunner:assertEqual(#seen, 0)
        TestRunner:assertEqual(window({ original_highlighted_text = "" }):addToVocabulary(), false)
    end)
    -- an error on the way: the lent place goes back before the error is passed on
    ui = reader({ fails = true })
    with(ui, function()
        local w = window({ selection_data = { text = "lantern", pos0 = "p0", pos1 = "p1" } })
        local ok, err = pcall(w.addToVocabulary, w)
        TestRunner:assertEqual(ok, false)
        TestRunner:assertTrue(tostring(err):find("the builder failed", 1, true) ~= nil)
        TestRunner:assertEqual(ui.highlight.selected_text, nil, "KOReader is left holding nothing")
        TestRunner:assertEqual(w._vocab_word_added, nil)
    end)
end)

TestRunner:test("the row of the minimal popup's mark: a dictionary answer about a word, not added yet", function()
    local ui, seen = reader()
    with(ui, function()
        local w = window({ selection_data = { text = "lantern,", pos0 = "p0", pos1 = "p1" } })
        local row = w:vocabularyRow()
        TestRunner:assertTrue(row ~= nil, "a quick definition of a word of the book")
        TestRunner:assertEqual(row.text, "Add to vocabulary builder", "KOReader's own words for it")
        local UIManager = require("ui/uimanager")
        local real_show = UIManager.show
        local shown = 0
        UIManager.show = function() shown = shown + 1 end
        local ok, err = pcall(row.callback)
        UIManager.show = real_show
        if not ok then error(err, 0) end
        TestRunner:assertEqual(#seen, 1, "a tap adds the word")
        TestRunner:assertEqual(seen[1].selection, "lantern,@p0:p1", "with its sentence within reach")
        TestRunner:assertEqual(shown, 1, "and says so")
        TestRunner:assertEqual(w:vocabularyRow(), nil, "once added, no row")
        -- the cases with none
        TestRunner:assertEqual(window({ configuration = { features = {} } }):vocabularyRow(), nil, "a chat's answer")
        TestRunner:assertEqual(window({ configuration = { features = {} }, translate_view = true }):vocabularyRow(), nil, "a translation")
        TestRunner:assertEqual(window({ original_highlighted_text = "a whole passage of several words" }):vocabularyRow(), nil,
            "a passage is no word")
        TestRunner:assertEqual(window({ configuration = { features = { _dictionary_action = true, vocab_word_auto_added = true } } }):vocabularyRow(),
            nil, "the builder's own Auto add already took it")
    end)
    ui = reader({ builder = false })
    with(ui, function()
        TestRunner:assertEqual(window():vocabularyRow(), nil, "no builder, no row")
    end)
end)

-- A word picked on the page as a picture (Select from Page Image, B1040): what the run was
-- handed is a label, never a word
TestRunner:test("a word picked as a picture is the one the answer begins with", function()
    local ui, seen = reader()
    with(ui, function()
        local label = "Image: a word on page 12"
        local function picked(answer, words)
            local messages = { { role = "user", content = "the request" }, answer and { role = "assistant", content = answer } or nil }
            return window({ original_highlighted_text = label,
                configuration = { features = { _dictionary_action = true,
                    _picture = { label = label, record = { id = "x", unit = "word", words = words or 1 } } } },
                original_history = { getMessages = function() return messages end } })
        end
        TestRunner:assertEqual(window():aboutWord(), "lantern,", "a selected word is itself")
        local w = picked("**horn** /hɔːn/, noun: the hard stuff of an animal's horn")
        TestRunner:assertEqual(w:aboutWord(), "horn")
        TestRunner:assertTrue(w:vocabularyRow() ~= nil, "the row is there")
        TestRunner:assertEqual(w:addToVocabulary(), true)
        TestRunner:assertEqual(seen[1].word .. " " .. seen[1].selection, "horn none", "no place in the book's text: no sentence")
        -- (its place on the page is a note's, B1101: KOReader has no words there to read a sentence from)
        w.selection_data = { text = "Word on page 12", unread = true, pos0 = { page = 12, x = 1, y = 1, picked = "words" },
            pos1 = { page = 12, x = 9, y = 1, picked = "words" } }
        TestRunner:assertEqual(w:addToVocabulary(), true)
        TestRunner:assertEqual(seen[2].word .. " " .. seen[2].selection, "horn none")
        for name, other in pairs({ ["no answer yet"] = picked(nil), ["no headword"] = picked("I cannot read it."),
                ["a passage"] = picked("**horn** is one of its words", 40) }) do
            TestRunner:assertEqual(other:aboutWord(), nil, name)
            TestRunner:assertEqual(other:vocabularyRow(), nil, name)
            TestRunner:assertEqual(other:addToVocabulary(), false, name .. ": the label is never added")
        end
        TestRunner:assertEqual(#seen, 2)
        -- words selected in that answer are words again
        w.original_highlighted_text = "animal"
        TestRunner:assertEqual(w:aboutWord(), "animal")
    end)
end)

TestRunner:test("the wiring: one add for both doors", function()
    local viewer = read("koassistant/ui/chatgptviewer.lua")
    local _a, sends = viewer:gsub('Event:new%("WordLookedUp"', "")
    TestRunner:assertEqual(sends, 1, "one place hands a word to the builder from a window")
    local a = assert(viewer:find('id = "vocab_add",', 1, true), "the dictionary windows' +Vocab button")
    TestRunner:assertTrue(viewer:sub(a, a + 200):find("local added, word = self:addToVocabulary()", 1, true) ~= nil)
    local popup = read("koassistant/ui/minimal_popup.lua")
    local b = assert(popup:find("viewer.nativeDictionaryRow and viewer.nativeDictionaryRow(", 1, true))
    local c = assert(popup:find("settings = save and opts.auto and function(", b, true))
    TestRunner:assertTrue(popup:sub(b, c):find("rows[#rows + 1] = viewer.vocabularyRow and viewer:vocabularyRow()", 1, true) ~= nil,
        "the popup's menu offers it among what is done once, before its switches")
end)

return TestRunner:summary()
