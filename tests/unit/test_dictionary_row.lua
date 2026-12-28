-- KOReader's own dictionary stays reachable while the dictionary bypass is on
-- (B716, B583).
--
-- The bypass replaces ReaderDictionary:onLookupWord, the one function behind
-- every lookup, so with it on nothing reached KOReader's dictionary: not the
-- highlight menu's own Dictionary row (a pick of that dictionary by name), and
-- not a word under the Vocabulary Builder's review, whose Forgot and Got it
-- buttons live on KOReader's window. An exact X-Ray name opened its card from
-- the same places, bypass or not.
--
-- main.lua's own syncDictionaryBypass, cut from the source and run on a
-- stand-in reader: what the wrappers do with a held word, with the menu's
-- row, with the default highlight action, with a review word, and what
-- switching everything off puts back.
--
-- Run: lua tests/unit/test_dictionary_row.lua  (or lua tests/run_tests.lua --unit)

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
print("  KOReader's dictionary beside the bypass")
print(string.rep("=", 50))

local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local _ = require("koassistant.core.gettext")
local logger = require("koassistant.core.logger")
-- The X-Ray lookup's index, as a stand-in for this file (the real module reads
-- KOReader's sidecar code); put back at the end: one Lua process runs the suite
local AC_NAME = "koassistant.artifacts.action_cache"
local saved_action_cache = package.loaded[AC_NAME]
local ActionCache = { matchAnyXrayExact = function() return false end }
package.loaded[AC_NAME] = ActionCache

local main_src
do
    local f = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    main_src = f:read("*a")
    f:close()
end
local function cut(name)
    local s = main_src:find("\nfunction AskGPT:" .. name .. "(", 1, true)
    assert(s, "main.lua has no AskGPT:" .. name)
    local e = assert(main_src:find("\nend\n", s, true))
    return main_src:sub(s + 1, e + 4)
end

-- what the cut function reaches outside itself
local ran = {}          -- the bypass action's runs: the word each got
local Dialogs = {
    extractSurroundingContext = function() return "" end,
    contextAfterLimit = function() return nil end,
    fetchSelectionContextWindow = function() return nil end,
    executeDirectAction = function(_ui, action, word, config)
        ran[#ran + 1] = { action = action.id, word = word, config = config }
    end,
}
local NetworkMgr = { runWhenConnected = function(_self, fn) fn() end }
-- (a helper written with a dot: no self)
local function cutStatic(name)
    local s = main_src:find("\nfunction AskGPT." .. name .. "(", 1, true)
    assert(s, "main.lua has no AskGPT." .. name)
    local e = assert(main_src:find("\nend\n", s, true))
    return main_src:sub(s + 1, e + 4)
end
local chats = {}        -- Chat/Action's input windows
local chunk = table.concat({
    "local UIManager, InfoMessage, _, logger, Dialogs, NetworkMgr, configuration, showChatGPTDialog = ...",
    "local AskGPT = {}",
    "function AskGPT:ensureInitialized() end",
    cutStatic("nativeMethod"),
    cut("_lookupOwner"),
    cut("_attachLookupWindow"),
    cut("_chatAboutPageText"),
    cut("_chatAboutWord"),
    cut("_runInLookupWindow"),
    cut("executeDictAction"),
    cut("syncDictionaryBypass"),
    "return AskGPT",
}, "\n")
local AskGPT = assert(load(chunk, "=main.lua (cut)"))(UIManager, InfoMessage, _, logger, Dialogs, NetworkMgr,
    { features = {} }, function(_ui, text, config)
        chats[#chats + 1] = { text = text, place = config.features.selection_data, around = config.features._selection_context_window }
    end)

-- A reader as the wrappers see it. KOReader's own two functions record their
-- calls; lookupDict hands the selection to the dictionary as KOReader's does.
local function reader(features)
    local looked, cards = {}, {}
    local ui = { document = { file = "/books/a.epub" }, doc_settings = { readSetting = function() end } }
    ui.dictionary = {
        ui = ui,
        cleanSelection = function(_self, word) return word end,
        onLookupWord = function(_self, word) looked[#looked + 1] = word; return true end,
    }
    ui.highlight = {
        ui = ui,
        selected_text = { text = "lantern" },
        lookupDict = function(self)
            if not self.selected_text then return end
            return self.ui.dictionary:onLookupWord(self.selected_text.text, false, nil, self)
        end,
        clear = function() end,
    }
    local intercept = false
    local plugin = setmetatable({
        ui = ui,
        settings = { readSetting = function() return features end },
        action_service = { getAction = function(_s, _ctx, id) return { id = id, local_handler = "stand-in" } end },
        updateConfigFromSettings = function() end,
        _scrubContextFeatures = function() end,
        _openBookDS = function() return ui.doc_settings end,
        _xrayInterceptEnabled = function() return intercept end,
        _xrayAheadEnabled = function() return false end,
        _xrayReaderPosition = function() return 0 end,
        openXrayCard = function(_s, word) cards[#cards + 1] = word end,
    }, { __index = AskGPT })
    return plugin, ui, looked, cards, function(on) intercept = on end
end
local function reset()
    for i = #ran, 1, -1 do ran[i] = nil end
end
-- A word looked up from a window, the way every window of the plugin's does it
-- @param o { place = where it stands, window = what the window is, book = whose it is,
--            closed = the close callback KOReader's own windows send along }
local function fromWindow(ui, word, o)
    o = o or {}
    return require("koassistant.ui.chatgptviewer").lookupFromWindow(ui.dictionary, o.place, function()
        return ui.dictionary:onLookupWord(word, false, nil, nil, nil, o.closed)
    end, o.window, word, o.book)
end
-- the highlight menu is open while its Dictionary row's callback runs
local function pickDictionaryRow(ui)
    ui.highlight.highlight_dialog = {}
    ui.highlight:lookupDict()
    ui.highlight.highlight_dialog = nil
end

TestRunner:test("with the bypass on a held word runs the bypass action (the control)", function()
    reset()
    local plugin, ui, looked = reader({ dictionary_bypass_enabled = true, dictionary_bypass_action = "quick_define" })
    plugin:syncDictionaryBypass()
    ui.dictionary:onLookupWord("lantern", false, nil, ui.highlight)
    TestRunner:assertEqual(#ran, 1, "the action ran")
    TestRunner:assertEqual(ran[1].word, "lantern", "with the held word")
    TestRunner:assertEqual(#looked, 0, "and KOReader's dictionary did not open")
end)

-- Chat/Action as the bypass's action (B299)
TestRunner:test("Chat/Action on a held word: the input window on it, with its place and the text around it read while it is selected", function()
    reset()
    local plugin, ui, looked = reader({ dictionary_bypass_enabled = true, dictionary_bypass_action = "selection_chat" })
    local chat = { id = "selection_chat", local_handler = "selection_chat" }
    plugin.action_service = { getAction = function() return chat end }
    ui.dictionary.cleanSelection = function(_self, word) return (word:gsub("%.$", "")) end
    ui.highlight.clear = function(self) self.selected_text = nil end
    local saved = Dialogs.fetchSelectionContextWindow
    Dialogs.fetchSelectionContextWindow = function(of, text) return { text = text, alive = of.highlight.selected_text ~= nil } end
    plugin:syncDictionaryBypass()
    ui.highlight.selected_text = { text = "lantern.", pos0 = "p0", pos1 = "p1" }
    TestRunner:assertEqual(ui.dictionary:onLookupWord("lantern.", false, nil, ui.highlight), true, "handled")
    TestRunner:assertEqual(#chats, 1)
    TestRunner:assertEqual(chats[1].text, "lantern", "the word as KOReader's dictionary cleans it")
    TestRunner:assertEqual(chats[1].place.text .. " " .. chats[1].place.pos0, "lantern. p0", "its place in the book, for Save to Note")
    TestRunner:assertEqual(chats[1].around.text .. " " .. tostring(chats[1].around.alive), "lantern true", "and its sentence")
    TestRunner:assertEqual(ui.highlight.selected_text, nil, "the selection comes off")
    TestRunner:assertEqual(#ran + #looked, 0, "no request, and no dictionary")
    -- the AI button under KOReader's dictionary in the Minimal Popup, on the same word
    ui.highlight.selected_text = { text = "lantern", pos0 = "p2" }
    plugin:executeDictAction(chat, "lantern", { word = "lantern" })
    TestRunner:assertEqual(#chats .. " " .. chats[2].text .. " " .. chats[2].place.pos0, "2 lantern p2")
    Dialogs.fetchSelectionContextWindow = saved
    chats[1], chats[2] = nil, nil
end)

TestRunner:test("Chat/Action on a word of a window: that window's chat; Dictionary picked in its menu is still the dictionary", function()
    reset()
    local WC = "koassistant.ui.window_chat"
    local real_chat, started = package.loaded[WC], {}
    package.loaded[WC] = { start = function(text, o) started[#started + 1] = { text = text, o = o } end }
    local plugin, ui, looked = reader({ dictionary_bypass_enabled = true, dictionary_bypass_action = "selection_chat" })
    local chat = { id = "selection_chat", local_handler = "selection_chat" }
    plugin.action_service = { getAction = function() return chat end }
    plugin:syncDictionaryBypass()
    local window, unmarked = { kind = "chat", text = "A lantern stood there.", for_word = "lantern" }, 0
    fromWindow(ui, "lantern", { book = "/books/b.epub", window = window, place = { clear = function() unmarked = unmarked + 1 end } })
    fromWindow(ui, "lantern", { book = "__GENERAL_CHATS__", window = window })
    package.loaded[WC] = real_chat
    TestRunner:assertEqual(#started, 2)
    TestRunner:assertEqual(started[1].text .. " " .. started[1].o.document_path .. " " .. started[1].o.window.text,
        "lantern /books/b.epub A lantern stood there.")
    TestRunner:assertTrue(started[1].o.plugin == plugin)
    TestRunner:assertEqual(unmarked, 1, "its mark in the window comes off")
    TestRunner:assertEqual(started[2].o.document_path, "__GENERAL_CHATS__", "a general chat's window: no book's")
    TestRunner:assertEqual(#chats + #ran + #looked, 0, "never the open book's page")
    ui.dictionary._koassistant_skip_xray = true
    fromWindow(ui, "lantern", { book = "/books/b.epub" })
    TestRunner:assertEqual(#looked .. " " .. #started, "1 2")
end)

-- A lookup sent as an event stops at the function that handled it: KOReader's
-- own returns true. The wrapper returned nothing after the bypass's run, so a
-- word held inside KOReader's dictionary window (which sends the event) went
-- on to KOReader's Wikipedia module, which inherits the dictionary's function
-- and looked the word up again ("Searching dictionary for: ..." left on
-- screen over the answer, an error in the log).
TestRunner:test("the wrapper says it handled the lookup, as KOReader's own function does", function()
    reset()
    local plugin, ui = reader({ dictionary_bypass_enabled = true, dictionary_bypass_action = "quick_define" })
    plugin:syncDictionaryBypass()
    TestRunner:assertEqual(ui.dictionary:onLookupWord("lantern", false, nil, ui.highlight), true, "the bypass's run")
    TestRunner:assertEqual(#ran, 1)
    -- a request (not a local action) too
    reset()
    plugin.action_service = { getAction = function(_s, _ctx, id) return { id = id } end }
    TestRunner:assertEqual(ui.dictionary:onLookupWord("lantern", false, nil, ui.highlight), true, "a request")
    TestRunner:assertEqual(#ran, 1)
    -- an X-Ray entry's card
    reset()
    local saved = ActionCache.matchAnyXrayExact
    ActionCache.matchAnyXrayExact = function() return true, "lantern" end
    local card_plugin, card_ui, card_looked, cards, setIntercept = reader({})
    setIntercept(true)
    card_plugin:syncDictionaryBypass()
    local handled = card_ui.dictionary:onLookupWord("lantern", false, nil, card_ui.highlight)
    ActionCache.matchAnyXrayExact = saved
    TestRunner:assertEqual(#cards, 1, "the card opened")
    TestRunner:assertEqual(#card_looked, 0)
    TestRunner:assertEqual(handled, true, "the card")
    -- a lookup that stays KOReader's own: KOReader's own answer (the stand-in's true)
    local own_plugin, own_ui, own_looked, _cards, ownIntercept = reader({})
    ownIntercept(true)
    own_plugin:syncDictionaryBypass()
    TestRunner:assertEqual(own_ui.dictionary:onLookupWord("brass", false, nil, own_ui.highlight), true)
    TestRunner:assertEqual(#own_looked, 1, "KOReader's dictionary opened")
end)

-- KOReader's own cleaning takes off the Latin marks alone, and a word of a PDF brings
-- the mark that touches it in any script
TestRunner:test("a word held in a PDF is looked up without the Arabic comma that touches it; a typed one as it is", function()
    reset()
    local asked = {}
    local saved = ActionCache.matchAnyXrayExact
    ActionCache.matchAnyXrayExact = function(_file, word, opts) asked[#asked + 1] = word .. " " .. opts.also return false end
    local plugin, ui, looked, _cards, setIntercept = reader({ dictionary_bypass_enabled = true })
    setIntercept(true)
    plugin:syncDictionaryBypass()
    ui.dictionary:onLookupWord("القرن،", false, nil, ui.highlight)
    ui.dictionary:onLookupWord("القرن،", true, nil, ui.highlight)
    ui.dictionary:onLookupWord("،", false, nil, ui.highlight)
    ActionCache.matchAnyXrayExact = saved
    TestRunner:assertEqual(table.concat(asked, " | "), "القرن، القرن | القرن، القرن، | ، ", "the X-Ray is asked for both")
    TestRunner:assertEqual(#ran .. " " .. ran[1].word .. " " .. ran[2].word, "2 القرن القرن،", "the bypass's action")
    TestRunner:assertEqual(table.concat(looked, " "), "،", "a mark alone is KOReader's to answer")
end)

TestRunner:test("the highlight menu's own Dictionary row opens KOReader's dictionary", function()
    reset()
    local plugin, ui, looked = reader({ dictionary_bypass_enabled = true })
    plugin:syncDictionaryBypass()
    pickDictionaryRow(ui)
    TestRunner:assertEqual(#looked, 1, "KOReader's dictionary opened")
    TestRunner:assertEqual(looked[1], "lantern", "for the selected word")
    TestRunner:assertEqual(#ran, 0, "and the bypass action did not run")
end)

TestRunner:test("the pick is for that one lookup: the next held word is the bypass's again", function()
    reset()
    local plugin, ui, looked = reader({ dictionary_bypass_enabled = true })
    plugin:syncDictionaryBypass()
    pickDictionaryRow(ui)
    ui.dictionary:onLookupWord("brass", false, nil, ui.highlight)
    TestRunner:assertEqual(#looked, 1, "one lookup went to KOReader")
    TestRunner:assertEqual(#ran, 1, "the next one to the action")
    TestRunner:assertEqual(ran[1].word, "brass", "with its own word")
    -- a row tapped with nothing selected reaches no lookup, and leaves no mark behind
    reset()
    ui.highlight.selected_text = nil
    pickDictionaryRow(ui)
    TestRunner:assertTrue(ui.dictionary._koassistant_explicit_dictionary == nil, "no mark is left by a pick that looked nothing up")
    ui.dictionary:onLookupWord("table", false, nil, ui.highlight)
    TestRunner:assertEqual(#ran, 1, "so the next held word still runs the action")
end)

-- The wrapper sits on the reader's dictionary OBJECT; KOReader's own function
-- lives on its class. Another plugin may put its own function on the class
-- AFTER our wrapper went in (plugins start in name order; a plugin that
-- patches the module at its own start comes later for the first book of a
-- session). A copy kept at install was KOReader's from before that patch, and
-- every lookup the wrapper did not take itself skipped the other plugin.
TestRunner:test("KOReader's own lookup is looked up at each call: a function put on the class later is the one asked", function()
    reset()
    local plugin, ui = reader({ dictionary_bypass_enabled = true, dictionary_bypass_action = "quick_define" })
    local calls = {}
    local Class = { onLookupWord = function(_self, word) calls[#calls + 1] = "koreader:" .. word; return true end }
    Class.__index = Class
    ui.dictionary = setmetatable({ ui = ui, cleanSelection = function(_self, word) return word end }, Class)
    plugin:syncDictionaryBypass()
    TestRunner:assertTrue(rawget(ui.dictionary, "onLookupWord") ~= nil, "the wrapper is on the object")
    -- another plugin patches the module now, as a patch at its own start does
    local before = Class.onLookupWord
    Class.onLookupWord = function(self, word, ...)
        calls[#calls + 1] = "other plugin:" .. word
        return before(self, word, ...)
    end
    pickDictionaryRow(ui)   -- a lookup the wrapper hands to KOReader's own function
    TestRunner:assertEqual(table.concat(calls, " "), "other plugin:lantern koreader:lantern",
        "the other plugin's function is asked, and it reaches KOReader's")
    TestRunner:assertEqual(#ran, 0)
    -- that plugin's own lookups ask the class's function directly: never the bypass
    calls = {}
    Class.onLookupWord(ui.dictionary, "chapter 78 2")
    TestRunner:assertEqual(#ran, 0, "a lookup made through the class is not the bypass's")
    TestRunner:assertEqual(calls[#calls], "koreader:chapter 78 2")
    -- everything off: nothing of ours stays on the object
    plugin.settings = { readSetting = function() return { xray_selection_intercept = false } end }
    plugin:syncDictionaryBypass()
    TestRunner:assertTrue(rawget(ui.dictionary, "onLookupWord") == nil, "the object is as it was: the class's function shows again")
    TestRunner:assertTrue(ui.dictionary._koassistant_original_onLookupWord == nil)
end)

TestRunner:test("KOReader's own dictionary window function is looked up at each call too", function()
    local chunk2 = table.concat({
        "local AskGPT = {}",
        cutStatic("nativeMethod"),
        cut("installDictButtonRegistration"),
        "return AskGPT",
    }, "\n")
    local Cut = assert(load(chunk2, "=main.lua (cut 2)"))()
    local calls = {}
    local Class = {
        showDict = function(_self, word) calls[#calls + 1] = "koreader:" .. tostring(word); return "shown" end,
        addToDictButtons = function() end,
    }
    Class.__index = Class
    local dictionary = setmetatable({}, Class)
    local synced = 0
    local plugin = setmetatable({ ui = { dictionary = dictionary }, syncDictButtons = function() synced = synced + 1 end },
        { __index = Cut })
    plugin:installDictButtonRegistration()
    TestRunner:assertTrue(rawget(dictionary, "showDict") ~= nil, "the wrapper is on the object")
    local before = Class.showDict
    Class.showDict = function(self, word, ...)
        calls[#calls + 1] = "other plugin:" .. tostring(word)
        return before(self, word, ...)
    end
    TestRunner:assertEqual(dictionary:showDict("lantern"), "shown", "KOReader's own answer comes back")
    TestRunner:assertEqual(table.concat(calls, " "), "other plugin:lantern koreader:lantern",
        "a function put on the class after our wrapper is the one asked")
    TestRunner:assertTrue(synced >= 2, "and the buttons were brought up to date before the window was built")
    -- with the bypass and the X-Ray's card off nothing of ours sees a lookup
    -- start: a word of the page (KOReader's highlight module goes with it) is
    -- told here from what an earlier lookup left (B1019)
    local seen
    Class.showDict = function(dict) seen = tostring(dict._koassistant_lookup_book) end
    dictionary._koassistant_lookup_book, dictionary.highlight = "/books/other.epub", { selected_text = {} }
    dictionary:showDict("lantern")
    TestRunner:assertEqual(seen, "nil", "a word of the page: nothing is left for its window")
    dictionary._koassistant_lookup_book, dictionary.highlight = "/books/other.epub", nil
    dictionary:showDict("lantern")
    TestRunner:assertEqual(seen, "/books/other.epub", "a window's word: its window's book")
end)

TestRunner:test("a function another plugin put on the object itself before ours is kept and put back", function()
    reset()
    local plugin, ui, looked = reader({ dictionary_bypass_enabled = true })
    local theirs = ui.dictionary.onLookupWord   -- the stand-in's own field: on the object
    plugin:syncDictionaryBypass()
    pickDictionaryRow(ui)
    TestRunner:assertEqual(#looked, 1, "it is the one a handed-over lookup reaches")
    plugin.settings = { readSetting = function() return { xray_selection_intercept = false } end }
    plugin:syncDictionaryBypass()
    TestRunner:assertTrue(ui.dictionary.onLookupWord == theirs, "and it is back where it stood")
end)

-- A held "word" with no letter in it (a number, a verse mark, a glyph from a
-- font's private range) is nothing a dictionary action can define, and
-- KOReader's own lookup is what another plugin answers such a hold through.
TestRunner:test("a held word with no letter in it goes to KOReader's lookup, bypass or not", function()
    reset()
    local plugin, ui, looked = reader({ dictionary_bypass_enabled = true, dictionary_bypass_action = "quick_define" })
    plugin:syncDictionaryBypass()
    for _i, word in ipairs({ "12", "\u{0662}", "\u{FD3F}\u{0667}\u{FD3E}", "\u{06DD}", "\u{2014}", "\u{E01A}" }) do
        ui.dictionary:onLookupWord(word, false, nil, ui.highlight)
    end
    TestRunner:assertEqual(#looked, 6, "each went to KOReader's lookup")
    TestRunner:assertEqual(#ran, 0, "none to the bypass action")
    for _i, word in ipairs({ "lantern", "\u{0633}\u{0628}\u{064A}\u{0644}", "caf\u{00E9}", "\u{6771}\u{4EAC}", "4th" }) do
        ui.dictionary:onLookupWord(word, false, nil, ui.highlight)
    end
    TestRunner:assertEqual(#ran, 5, "a word of any script still runs the action")
    TestRunner:assertEqual(#looked, 6)
end)

-- B829: whose a lookup is. A word looked up in a window is that window's
-- book's: the mark a window sends along, else the nearest window under the
-- one on top that names its owner (a KOReader window opened from another
-- book's chat carries no mark of its own), else the open book.
TestRunner:test("a lookup made in a window belongs to that window's owner, with a mark or through the windows under it", function()
    local saved_stack = UIManager._window_stack
    -- the settings of a book that is not open are read through the store's
    -- resolver (KOReader's own settings class, which this harness has not):
    -- a stand-in that notes whose settings were asked for
    local DS_NAME = "koassistant.storage.doc_settings"
    local real_ds = require(DS_NAME)
    local resolved = {}
    local function run(stack, mark)
        reset()
        resolved = {}
        local plugin, ui = reader({ dictionary_bypass_enabled = true, dictionary_bypass_action = "quick_define" })
        plugin.action_service = { getAction = function(_s, _ctx, id) return { id = id } end }
        plugin:syncDictionaryBypass()
        UIManager._window_stack = stack
        package.loaded[DS_NAME] = setmetatable({
            resolve = function(path)
                resolved[#resolved + 1] = path
                return { readSetting = function() end }
            end,
        }, { __index = real_ds })
        local ok, err = pcall(function()
            if mark then return fromWindow(ui, "lantern", { book = mark }) end
            return ui.dictionary:onLookupWord("lantern")
        end)
        UIManager._window_stack = saved_stack
        package.loaded[DS_NAME] = real_ds
        assert(ok, err)
        return ran[1] and ran[1].config
    end
    local function chat(path) return { widget = { ownerPath = function() return path end } } end
    local koreader_window = { widget = {} }   -- a dictionary or Wikipedia window, a text viewer: no owner of its own
    -- a held word on the page: nobody says, the open book's as ever
    local cfg = run({ { widget = {} } })
    TestRunner:assertTrue(cfg ~= nil, "the action ran")
    TestRunner:assertTrue(cfg.features._xray_entry_book == nil and cfg.document_path == nil, "no owner named: the open book")
    TestRunner:assertTrue(cfg.features._non_document_selection == nil, "and a word of the page")
    -- a KOReader window over another book's chat window
    cfg = run({ { widget = {} }, chat("/books/b.epub"), koreader_window })
    TestRunner:assertEqual(cfg.features._xray_entry_book, "/books/b.epub", "the chat's book, through the window under")
    TestRunner:assertEqual(cfg.document_path, "/books/b.epub")
    TestRunner:assertEqual(cfg.features._non_document_selection, true, "a word of a window, not of the page")
    TestRunner:assertEqual(resolved[1], "/books/b.epub", "and the dictionary language is that book's")
    -- two KOReader windows deep (a word held in a Wikipedia article opened from that chat)
    cfg = run({ { widget = {} }, chat("/books/b.epub"), koreader_window, { widget = {} } })
    TestRunner:assertEqual(cfg.document_path, "/books/b.epub", "everything opened from there in turn")
    -- a dictionary window that carried its lookup's book says so itself
    cfg = run({ { widget = {} }, { widget = { _koassistant_lookup_book = "/books/c.epub" } }, koreader_window })
    TestRunner:assertEqual(cfg.document_path, "/books/c.epub")
    -- a general chat's window: no book at all
    cfg = run({ { widget = {} }, chat("__GENERAL_CHATS__"), koreader_window })
    TestRunner:assertEqual(cfg.features._xray_entry_book, false, "a general chat's window: no book")
    TestRunner:assertEqual(cfg.document_path, "__GENERAL_CHATS__")
    TestRunner:assertEqual(#resolved, 0, "and no book's languages")
    -- the mark a window sends along wins over the windows under
    cfg = run({ { widget = {} }, chat("/books/b.epub") }, "/books/c.epub")
    TestRunner:assertEqual(cfg.document_path, "/books/c.epub", "the mark first")
    -- a chat window that names nothing (a chat about the open book) leaves it the open book's
    cfg = run({ { widget = {} }, chat(nil) })
    TestRunner:assertTrue(cfg.document_path == nil)
end)

TestRunner:test("KOReader's default highlight action Dictionary (no menu) stays the bypass's", function()
    reset()
    local plugin, ui, looked = reader({ dictionary_bypass_enabled = true })
    plugin:syncDictionaryBypass()
    ui.highlight:lookupDict()   -- no highlight_dialog: the release itself went to the dictionary
    TestRunner:assertEqual(#ran, 1, "the action ran")
    TestRunner:assertEqual(#looked, 0, "KOReader's dictionary did not open")
end)

TestRunner:test("an X-Ray name: a held word opens its card, the menu's Dictionary row the dictionary", function()
    reset()
    local saved = ActionCache.matchAnyXrayExact
    ActionCache.matchAnyXrayExact = function() return true, "lantern" end
    local plugin, ui, looked, cards, setIntercept = reader({})   -- the bypass off: the intercept alone installs the wrapper
    setIntercept(true)
    plugin:syncDictionaryBypass()
    ui.dictionary:onLookupWord("lantern", false, nil, ui.highlight)
    TestRunner:assertEqual(#cards, 1, "the held word opened the X-Ray card")
    TestRunner:assertEqual(#looked, 0, "not the dictionary")
    pickDictionaryRow(ui)
    TestRunner:assertEqual(#looked, 1, "the row opened KOReader's dictionary")
    TestRunner:assertEqual(#cards, 1, "and no second card")
    ActionCache.matchAnyXrayExact = saved
end)

TestRunner:test("an X-Ray name picked for the Dictionary in the plugin's own selection popup is never the card's", function()
    -- the popup of a chat window or an X-Ray page: Dictionary and "Look up in
    -- X-Ray" are two rows there, and the first one opened the card of a word
    -- that is an entry. Its row marks the lookup for the one call.
    local function pickPopupDictionary(ui, word)
        ui.dictionary._koassistant_skip_xray = true
        fromWindow(ui, word)
        ui.dictionary._koassistant_skip_xray = nil
    end
    reset()
    local saved = ActionCache.matchAnyXrayExact
    ActionCache.matchAnyXrayExact = function() return true, "lantern" end
    -- the bypass off: KOReader's dictionary
    local plugin, ui, looked, cards, setIntercept = reader({})
    setIntercept(true)
    plugin:syncDictionaryBypass()
    pickPopupDictionary(ui, "lantern")
    TestRunner:assertEqual(#cards, 0, "no X-Ray card")
    TestRunner:assertEqual(#looked, 1, "KOReader's dictionary opened")
    TestRunner:assertTrue(ui.dictionary._koassistant_skip_xray == nil, "the mark is gone after the call")
    -- the next held word is the card's again
    ui.dictionary:onLookupWord("lantern", false, nil, ui.highlight)
    TestRunner:assertEqual(#cards, 1, "a held word still opens the card")
    -- the bypass on: the reader's own dictionary action, still not the card
    reset()
    plugin, ui, looked, cards, setIntercept = reader({ dictionary_bypass_enabled = true, dictionary_bypass_action = "quick_define" })
    setIntercept(true)
    plugin:syncDictionaryBypass()
    pickPopupDictionary(ui, "lantern")
    TestRunner:assertEqual(#cards, 0, "no X-Ray card with the bypass on either")
    TestRunner:assertEqual(#ran, 1, "the bypass action ran, as for any word looked up there")
    TestRunner:assertEqual(#looked, 0, "in place of KOReader's dictionary")
    -- the bypass set to Look up in X-Ray: the pick is still the dictionary's
    reset()
    plugin, ui, looked, cards, setIntercept = reader({ dictionary_bypass_enabled = true, dictionary_bypass_action = "xray_lookup" })
    plugin.action_service = { getAction = function(_s, _ctx, id) return { id = id, local_handler = id } end }
    setIntercept(true)
    plugin:syncDictionaryBypass()
    pickPopupDictionary(ui, "lantern")
    TestRunner:assertEqual(#cards, 0, "no X-Ray card")
    TestRunner:assertEqual(#ran, 0, "and no X-Ray lookup in the bypass's name")
    TestRunner:assertEqual(#looked, 1, "KOReader's dictionary opened")
    ActionCache.matchAnyXrayExact = saved
    -- and the row itself sets the mark around its one call
    local f = assert(io.open(PLUGIN_DIR .. "/koassistant/ui/chatgptviewer.lua", "r"))
    local viewer_src = f:read("*a")
    f:close()
    local a = assert(viewer_src:find("function ChatGPTViewer.buildTextSelectionPopup(", 1, true))
    local body = viewer_src:sub(a, assert(viewer_src:find("\nend\n", a, true)))
    local set_at = body:find("dui.dictionary._koassistant_skip_xray = true", 1, true)
    local call_at = body:find("dui.dictionary:onLookupWord(text)", 1, true)
    local clear_at = body:find("dui.dictionary._koassistant_skip_xray = nil", 1, true)
    TestRunner:assertTrue(set_at ~= nil and call_at ~= nil and clear_at ~= nil and set_at < call_at and call_at < clear_at,
        "the popup's Dictionary row marks its lookup, then clears the mark")
end)

-- B819: a word selected INSIDE a window (a chat window, KOReader's text
-- viewer or dictionary window) comes with where it stands on the screen
-- (ChatGPTViewer.lookupFromWindow). The bypass takes that for its run, whose
-- answer is then shown beside the word, the word kept marked until then.
TestRunner:test("a word selected in a window brings its place: the bypass's run takes it, KOReader's own lookup does not", function()
    local function place()
        local p = { boxes = { { x = 60, y = 190, w = 120, h = 30 } }, cleared = 0 }
        p.clear = function() p.cleared = p.cleared + 1 end
        return p
    end
    -- the bypass on, its action a request
    reset()
    local plugin, ui, looked = reader({ dictionary_bypass_enabled = true, dictionary_bypass_action = "quick_define" })
    plugin.action_service = { getAction = function(_s, _ctx, id) return { id = id } end }
    plugin:syncDictionaryBypass()
    local here, closed = place(), 0
    local function close() closed = closed + 1 end
    TestRunner:assertEqual(fromWindow(ui, "lantern", { place = here, closed = close }), true, "taken over")
    TestRunner:assertEqual(#ran, 1, "the bypass's action ran")
    TestRunner:assertEqual(ui.dictionary._koassistant_lookup_place, nil, "the place is taken")
    TestRunner:assertEqual(ran[1].config.features._window_selection, here, "and is the run's: its popup stands there")
    TestRunner:assertEqual(ran[1].config.features._non_document_selection, true)
    TestRunner:assertEqual(here.cleared, 0, "the word stays marked: the run takes the mark off when it ends")
    TestRunner:assertEqual(closed, 0, "the window's own way of clearing the mark is not run in its place")
    -- the same lookup with no place: as before (KOReader's dictionary window clears its word through that callback)
    reset()
    closed = 0
    fromWindow(ui, "lantern", { closed = close })
    TestRunner:assertEqual(#ran, 1)
    TestRunner:assertEqual(ran[1].config.features._window_selection, nil, "no place, none on the run")
    TestRunner:assertEqual(closed, 1)
    -- the bypass's action answers nothing in a popup (a local one): the mark goes at once
    reset()
    plugin, ui = reader({ dictionary_bypass_enabled = true, dictionary_bypass_action = "quick_define" })
    plugin:syncDictionaryBypass()
    here = place()
    fromWindow(ui, "lantern", { place = here })
    TestRunner:assertEqual(#ran, 1)
    TestRunner:assertEqual(ui.dictionary._koassistant_lookup_place, nil)
    TestRunner:assertEqual(here.cleared, 1, "cleared")
    -- a lookup that is KOReader's own (its Dictionary row by name): nobody takes the place, the caller clears
    reset()
    plugin, ui, looked = reader({ dictionary_bypass_enabled = true, dictionary_bypass_action = "quick_define" })
    plugin:syncDictionaryBypass()
    here = place()
    ui.dictionary._koassistant_explicit_dictionary = true
    TestRunner:assertEqual(fromWindow(ui, "lantern", { place = here }), false, "the place was not taken")
    ui.dictionary._koassistant_explicit_dictionary = nil
    TestRunner:assertEqual(#looked, 1, "KOReader's dictionary opened")

    -- THE WINDOW'S SENTENCE (B857): a word held in a window brings what the
    -- window is, and the bypass's run is told, so the dispatch gives it the
    -- word's sentence from the window's text. The word stands twice in this
    -- footnote: the neighbours say which place the finger was on.
    reset()
    plugin, ui = reader({ dictionary_bypass_enabled = true, dictionary_bypass_action = "quick_define",
        dictionary_context_mode = "sentence" })
    plugin.action_service = { getAction = function(_s, _ctx, id)
        return { id = id, compact_view = true, dictionary_action = true, prompt = "Define {highlighted_text}. {context_section}" }
    end }
    plugin:syncDictionaryBypass()
    local note = "A lantern hung by the door. Nobody slept that night. The second lantern stood on the table."
    local function footnote(word)
        return { kind = "footnote", kinds = { "nearby_text" }, text = note, for_word = word,
            around = { before = "that night. The second", after = "stood on the table." } }
    end
    fromWindow(ui, "lantern", { window = footnote("lantern") })
    TestRunner:assertEqual(#ran, 1, "the bypass's action ran")
    TestRunner:assertEqual(ui.dictionary._koassistant_lookup_window, nil, "the description is taken")
    local f = ran[1].config.features
    TestRunner:assertTrue(type(f._window_chat) == "table", "the run is told what window the word stands in")
    TestRunner:assertEqual(f._window_chat.kind, "footnote")
    TestRunner:assertEqual(f._window_chat.sel, "lantern")
    TestRunner:assertEqual(f._window_chat.dict_mode, "sentence", "under the dictionary's own setting")
    TestRunner:assertEqual(f.dictionary_context_mode, "sentence")
    TestRunner:assertEqual(f._no_context_available, nil, "there is a sentence to switch on and off")
    TestRunner:assertEqual(f._original_context, nil)
    TestRunner:assertEqual(f._non_document_selection, true, "and still no sentence of the open book's page")
    TestRunner:assertEqual(f._xray_context_prefix, nil, "a dictionary answer takes no note")
    local WindowChat = require("koassistant.ui.window_chat")
    local sentence = WindowChat.dictionaryContext(f._window_chat, "sentence", 100)
    TestRunner:assertTrue(sentence:find(">>>lantern<<<  stood on the table.", 1, true) ~= nil,
        "the sentence of the place the finger was on (" .. sentence .. ")")
    TestRunner:assertTrue(sentence:find("hung by the door", 1, true) == nil, "not the first place the word stands in")
    -- a description handed over with ANOTHER word (a lookup that never reached its window): not this word's
    reset()
    fromWindow(ui, "lantern", { window = footnote("door") })
    TestRunner:assertEqual(#ran, 1)
    TestRunner:assertEqual(ran[1].config.features._window_chat, nil, "left out")
    TestRunner:assertEqual(ran[1].config.features._no_context_available, true, "and the answer has no context to switch on, as before")
    TestRunner:assertEqual(ui.dictionary._koassistant_lookup_window, nil, "dropped all the same")
    -- one that waited on the dictionary module since an earlier lookup (which never reached its window): not this lookup's
    reset()
    local old_one = footnote("lantern")
    old_one.at = os.time() - 120
    fromWindow(ui, "lantern", { window = old_one })
    TestRunner:assertEqual(ran[1].config.features._window_chat, nil, "an old description is left out")
    local DictButtons = require("koassistant.ui.dict_buttons")
    local fresh = footnote("lantern")
    fresh.at = os.time()
    TestRunner:assertTrue(DictButtons.lookupWindowFor(fresh, "lantern", os.time()) == fresh, "this lookup's own")
    TestRunner:assertEqual(DictButtons.lookupWindowFor(fresh, "door", os.time()), nil, "another word's")
    TestRunner:assertEqual(DictButtons.lookupWindowFor(old_one, "lantern", os.time()), nil, "an old one")
    TestRunner:assertTrue(DictButtons.lookupWindowFor(old_one, "lantern") == old_one, "once its window took it over its age is not asked again")
    TestRunner:assertEqual(DictButtons.lookupWindowFor(nil, "lantern", os.time()), nil)
    TestRunner:assertEqual(DictButtons.lookupWindowFor(fresh, nil, os.time()), nil, "no word, no window")
    -- KOReader's own window takes a fresh description over with its other marks, and leaves an old one
    local popup = { word = "lantern" }
    local dict = { _koassistant_non_reader_lookup = true, _koassistant_lookup_window = fresh }
    DictButtons.consumeNonReader(popup, dict)
    TestRunner:assertTrue(popup._koassistant_lookup_window == fresh and dict._koassistant_lookup_window == nil, "moved onto the window")
    popup = { word = "lantern" }
    dict = { _koassistant_non_reader_lookup = true, _koassistant_lookup_window = old_one }
    DictButtons.consumeNonReader(popup, dict)
    TestRunner:assertEqual(popup._koassistant_lookup_window, nil, "an old one is not")
    TestRunner:assertEqual(dict._koassistant_lookup_window, nil, "and is dropped")
    -- an action that answers about the words (the reader's bypass action is theirs to pick): the note too
    reset()
    plugin.action_service = { getAction = function(_s, _ctx, id) return { id = id, prompt = "Explain {highlighted_text}" } end }
    fromWindow(ui, "lantern", { window = footnote("lantern") })
    TestRunner:assertTrue(tostring(ran[1].config.features._xray_context_prefix):find("a footnote or note popup of this work", 1, true) ~= nil,
        "it says where the word was held")
    -- a lookup that stays KOReader's own keeps the description for its window's buttons
    reset()
    plugin, ui, looked = reader({ dictionary_bypass_enabled = true, dictionary_bypass_action = "quick_define" })
    plugin:syncDictionaryBypass()
    ui.dictionary._koassistant_explicit_dictionary = true
    local kept = footnote("lantern")
    fromWindow(ui, "lantern", { window = kept })
    ui.dictionary._koassistant_explicit_dictionary = nil
    TestRunner:assertEqual(#looked, 1, "KOReader's dictionary opened")
    TestRunner:assertEqual(ui.dictionary._koassistant_lookup_window, kept, "the description is there for its window")
    TestRunner:assertEqual(here.cleared, 0, "and nothing was cleared here: the window that asked does it")
end)

-- A word is often selected with the mark that follows it: KOReader's HTML
-- widget ends a word at a space. KOReader takes the mark off before it looks the
-- word up, and its window knows the word by that alone: it did not take the
-- description handed over with "brass," for its own, and the word went out
-- without its sentence (B1160).
TestRunner:test("a word selected with a comma after it keeps its window's sentence", function()
    local DictButtons = require("koassistant.ui.dict_buttons")
    reset()
    local plugin, ui, looked = reader({ dictionary_context_mode = "sentence" })
    ui.dictionary.cleanSelection = function(_self, word) return (word:gsub("%p+$", "")) end
    plugin:syncDictionaryBypass()
    local window = { kind = "chat", kinds = {}, text = "A brass bell rang. Under the brass, a cat sleeps.", for_word = "brass,",
        at = os.time(), around = { before = "rang. Under the", after = "a cat sleeps." } }
    fromWindow(ui, "brass,", { window = window })
    TestRunner:assertEqual(looked[1], "brass,", "KOReader is handed the word as selected and cleans it itself")
    local popup = { word = "brass" }
    DictButtons.consumeNonReader(popup, ui.dictionary)
    TestRunner:assertTrue(popup._koassistant_lookup_window == window, "its window takes the description over")
    TestRunner:assertTrue(DictButtons.lookupWindowFor(window, "brass") == window, "and a button's run there reads it")
    TestRunner:assertEqual(DictButtons.lookupWindowFor(window, "bras"), nil, "another word's it is not")
    local sentence = require("koassistant.ui.window_chat").dictionaryContext(
        require("koassistant.ui.window_chat").describe(window, "brass", "none"), "sentence", 100)
    TestRunner:assertTrue(sentence:find("Under the%s+>>>brass<<<") ~= nil,
        "marked at the place the finger was on, not at the first (" .. sentence .. ")")
    -- the bypass's run is handed the word as selected: the same description
    reset()
    plugin, ui = reader({ dictionary_bypass_enabled = true, dictionary_bypass_action = "quick_define",
        dictionary_context_mode = "sentence" })
    ui.dictionary.cleanSelection = function(_self, word) return (word:gsub("%p+$", "")) end
    plugin.action_service = { getAction = function(_s, _ctx, id)
        return { id = id, compact_view = true, dictionary_action = true, prompt = "Define {highlighted_text}. {context_section}" }
    end }
    plugin:syncDictionaryBypass()
    fromWindow(ui, "brass,", { window = window })
    TestRunner:assertEqual(ran[1].word, "brass", "the run is about the word itself")
    TestRunner:assertTrue(type(ran[1].config.features._window_chat) == "table", "with the window it stands in")
end)

-- B1019: KOReader does not answer every lookup with a window. Where it finds
-- nothing it can open a box of its own ("No results found", with its fuzzy
-- search off or a dictionary preset saved), and after Cancel there nothing had
-- taken what the plugin left on the dictionary module for that window: that the
-- word stood in a window, whose book that is, the passage a definition is kept
-- on. The next lookup took it all for its own: a word of the page went out
-- without its sentence and as another book's.
TestRunner:test("a lookup that ended without a window leaves nothing to the next one", function()
    local OTHER = "/books/other.epub"
    local MARKS = { "non_reader_lookup", "lookup_book", "lookup_window", "lookup_spot", "keep_selection" }
    local function left(dict)
        local out = {}
        for _i, mark in ipairs(MARKS) do
            if dict["_koassistant_" .. mark] ~= nil then out[#out + 1] = mark end
        end
        return table.concat(out, " ")
    end
    local asked_of
    local saved = ActionCache.matchAnyXrayExact
    ActionCache.matchAnyXrayExact = function(file) asked_of = file return false end
    -- the reader whose KOReader answers "42" with its box, Cancel tapped: no
    -- window, and what the lookup brought is still there
    local function afterTheBox(features)
        reset()
        local plugin, ui, looked, _cards, setIntercept = reader(features)
        plugin.action_service = { getAction = function(_s, _ctx, id) return { id = id } end }
        setIntercept(true)
        -- what lies on the module when KOReader's own lookup starts
        local seen = {}
        local own = ui.dictionary.onLookupWord
        ui.dictionary.onLookupWord = function(dict, word, ...)
            seen[#seen + 1] = left(dict)
            return own(dict, word, ...)
        end
        plugin:syncDictionaryBypass()
        fromWindow(ui, "42", { book = OTHER, window = { kind = "chat", for_word = "42", at = os.time() },
            place = { boxes = { { x = 1, y = 2, w = 3, h = 4 } }, clear = function() end } })
        TestRunner:assertEqual(#looked, 1, "KOReader's own lookup")
        TestRunner:assertEqual(seen[1], "non_reader_lookup lookup_book lookup_window lookup_spot", "which has all of it for its window")
        TestRunner:assertEqual(left(ui.dictionary), seen[1], "and no window came")
        return plugin, ui, seen
    end
    local function theOpenBooks(config, what)
        local f = config.features
        TestRunner:assertTrue(config.document_path == nil and f._xray_entry_book == nil, what .. ": the open book's")
        TestRunner:assertTrue(f._non_document_selection == nil and f._no_context_available == nil, what .. ": with its sentence")
        TestRunner:assertEqual(f._window_chat, nil, what .. ": and no window's")
    end
    local ok, err = pcall(function()
        local bypass = { dictionary_bypass_enabled = true, dictionary_bypass_action = "quick_define" }
        -- a word held on the page, the bypass on
        local _plugin, ui = afterTheBox(bypass)
        ui.dictionary:onLookupWord("lantern", false, {}, ui.highlight)
        TestRunner:assertEqual(#ran, 1)
        theOpenBooks(ran[1].config, "a word of the page")
        TestRunner:assertEqual(asked_of, "/books/a.epub", "the X-Ray asked for it is the open book's")
        TestRunner:assertEqual(left(ui.dictionary), "", "nothing is left")
        -- a word typed into KOReader's box, or tapped in its history of lookups
        _plugin, ui = afterTheBox(bypass)
        ui.dictionary:onLookupWord("lantern", true)
        theOpenBooks(ran[1].config, "a typed word")
        -- the bypass off: KOReader's window, which gets no flag of that lookup
        local seen
        _plugin, ui, seen = afterTheBox({})
        ui.dictionary:onLookupWord("lantern", false, {}, ui.highlight)
        TestRunner:assertEqual(seen[2], "", "KOReader's window for a word of the page")
        -- the passage of an answer whose "Open KOReader's dictionary" found
        -- nothing is not where a word of another window is kept
        ui.dictionary._koassistant_keep_selection = { pos0 = "a", pos1 = "b" }
        fromWindow(ui, "brass", { book = OTHER })
        TestRunner:assertEqual(seen[3], "non_reader_lookup lookup_book", "a window's word brings its own alone")
        -- On from the box is the same lookup: KOReader's Search with preset
        -- asks again with a word that needs no cleaning, no selection and
        -- something to do at the end (the preset put back)
        _plugin, ui, seen = afterTheBox({})
        ui.dictionary:onLookupWord("forty-two", true, nil, nil, nil, function() end)
        TestRunner:assertEqual(seen[2], seen[1], "Search with preset, from the box")
        -- the X-Ray's card takes a window's word: nothing waits for a window either
        ActionCache.matchAnyXrayExact = function() return true, "lantern" end
        fromWindow(ui, "lantern", { book = OTHER, window = { kind = "chat", for_word = "lantern" } })
        TestRunner:assertEqual(left(ui.dictionary), "", "after a card")
    end)
    ActionCache.matchAnyXrayExact = saved
    if not ok then error(err, 0) end
end)

-- B1161: KOReader's own dictionary window goes on by itself in two ways, with
-- one of the reader's presets and made larger; both are its lookup again, and
-- with the bypass on the AI's answer came in place of it. A word typed there is
-- another word, with KOReader's selection of the first one still on the page.
-- (another book's settings are read for its languages: none here)
local function withWindows(windows, fn)
    local DQL, DS = "ui/widget/dictquicklookup", "docsettings"
    local had, had_ds = package.loaded[DQL], package.loaded[DS]
    package.loaded[DQL] = { window_list = windows }
    package.loaded[DS] = { open = function() return { readSetting = function() end } end }
    local ok, err = pcall(fn)
    package.loaded[DQL], package.loaded[DS] = had, had_ds
    if not ok then error(err, 0) end
end
TestRunner:test("with a preset, or its window made larger, it stays KOReader's dictionary, whatever the bypass and the card are set to", function()
    local saved = ActionCache.matchAnyXrayExact
    ActionCache.matchAnyXrayExact = function() return true, "lantern" end   -- (an entry of the X-Ray, too)
    local ok, err = pcall(function()
        reset()
        local plugin, ui, looked, cards, setIntercept = reader({ dictionary_bypass_enabled = true })
        setIntercept(true)
        plugin:syncDictionaryBypass()
        ui.dictionary:onLookupWord("lantern", false, nil, ui.highlight)
        TestRunner:assertEqual(#cards .. " " .. #looked, "1 0", "the control: held on the page it is the card's")
        -- (KOReader's own words for both: cleaned already, the selection, something to do at the end)
        ui.dictionary:onLookupWord("lantern", true, {}, ui.highlight, nil, function() end)
        TestRunner:assertEqual(#looked .. " " .. #cards .. " " .. #ran, "1 1 0", "KOReader's window again")
        setIntercept(false)
        ui.dictionary:onLookupWord("lantern", true, {}, nil, nil, function() end)
        TestRunner:assertEqual(#looked .. " " .. #ran, "2 0", "of a word with no selection (a window's) as well")
        -- it is for that one lookup
        ui.dictionary:onLookupWord("lantern", false, nil, ui.highlight)
        TestRunner:assertEqual(#looked .. " " .. #ran, "2 1", "the next held word is the bypass's")
    end)
    ActionCache.matchAnyXrayExact = saved
    if not ok then error(err, 0) end
end)

TestRunner:test("a word typed in KOReader's window with the bypass on goes out in no sentence of the first word's", function()
    local plugin, ui
    local function open(windows, word, is_sane, closed)
        reset()
        plugin, ui = reader({ dictionary_bypass_enabled = true, dictionary_context_mode = "sentence" })
        plugin.action_service = { getAction = function(_s, _ctx, id)
            return { id = id, compact_view = true, dictionary_action = true, prompt = "Define {highlighted_text}. {context_section}" }
        end }
        plugin:syncDictionaryBypass()
        withWindows(windows, function() ui.dictionary:onLookupWord(word, is_sane, nil, nil, nil, closed) end)
        TestRunner:assertEqual(#ran, 1)
        return ran[1].config.features, ran[1].config
    end
    -- KOReader's window of a word of the page
    local page = { word = "lantern" }
    TestRunner:assertEqual(open({ page }, "table", true)._non_document_selection, true, "typed")
    TestRunner:assertEqual(open({ page }, "table", nil, function() end)._non_document_selection, true,
        "held in its entry, Selection Menu in KOReader's Windows off")
    TestRunner:assertEqual(open({ page }, "Lantern", true)._non_document_selection, nil, "the page's word once more: the page's sentence")
    TestRunner:assertEqual(open({}, "table", true)._non_document_selection, nil, "no window: KOReader's search from its menu, as before")
    -- of a word of another book's chat
    local OTHER = "/books/other.epub"
    local chat = { word = "lantern", _koassistant_non_reader = true, _koassistant_lookup_book = OTHER,
        _koassistant_lookup_window = { kind = "chat", kinds = {}, for_word = "lantern", at = 5, text = "A lantern still burned there. Nobody slept." } }
    local f, config = open({ chat }, "table", true)
    TestRunner:assertEqual(tostring(config.document_path) .. " " .. tostring(f._window_chat), OTHER .. " nil", "that book's, in no sentence")
    f, config = open({ chat }, "lantern", true)
    TestRunner:assertEqual(config.document_path, OTHER)
    TestRunner:assertEqual(f._window_chat and f._window_chat.sel, "lantern", "the chat's own word: with the chat's sentence")
end)

-- A word KOReader found nowhere, corrected in its box: the sentence is the
-- page's as it stands there (it went out with the new word in the old one's place)
TestRunner:test("the mark in a sentence of the page is on the page's own word", function()
    local marked = {}
    local saved = Dialogs.extractSurroundingContext
    Dialogs.extractSurroundingContext = function(_ui, word) marked[#marked + 1] = word return "" end
    local ok, err = pcall(function()
        reset()
        local plugin, ui = reader({ dictionary_bypass_enabled = true })
        plugin.action_service = { getAction = function(_s, _ctx, id) return { id = id } end }
        plugin:syncDictionaryBypass()
        ui.highlight.selected_text = { text = "lamtern" }
        ui.highlight.getSelectedWordContext = function() end   -- (KOReader's, asked for before the text is)
        plugin:executeDictAction({ id = "quick_define" }, "lantern", { word = "lantern" })
        ui.dictionary:onLookupWord("lantern", true)
        TestRunner:assertEqual(ran[1].word .. " " .. ran[2].word, "lantern lantern", "the run is about the word typed")
        ui.highlight.selected_text = nil
        ui.dictionary:onLookupWord("lantern", true)
        TestRunner:assertEqual(table.concat(marked, " "), "lamtern lamtern lantern", "a button of KOReader's window, and the bypass")
    end)
    Dialogs.extractSurroundingContext = saved
    if not ok then error(err, 0) end
end)

-- KOReader's own selection of a word is gone once its definition was kept with
-- the small popup's +, and where its window came from an answer or a note about
-- it: a button there sent the word alone (B1161)
TestRunner:test("a button of KOReader's window finds the word's sentence at the place the window knows", function()
    local saved = Dialogs.fetchSelectionContextWindow
    Dialogs.fetchSelectionContextWindow = function(of) return of.highlight.selected_text end
    local ok, err = pcall(function()
        reset()
        local plugin, ui = reader({ dictionary_context_mode = "sentence" })
        ui.highlight.selected_text = nil
        ui.highlight.getSelectedWordContext = function() end   -- (KOReader's, asked for before the text is)
        local passage = { text = "lantern,", pos0 = "p0", pos1 = "p1" }
        local function run(o, variant)
            local popup = { word = "lantern", _koassistant_keep_selection = passage }
            for k, v in pairs(o or {}) do popup[k] = v end
            ui.dictionary.cleanSelection = function(_self, word) return (word:gsub(",$", "")) end
            plugin:_runInLookupWindow(popup, { id = "quick_define", compact_view = true }, variant)
            local f = ran[#ran].config.features
            return tostring(f._selection_context_window and f._selection_context_window.pos0) .. " "
                .. tostring(f.selection_data and f.selection_data.text), f
        end
        TestRunner:assertEqual(run(), "p0 lantern,", "the text around it, and its place for a note")
        TestRunner:assertEqual(ui.highlight.selected_text, nil, "KOReader holds no selection afterwards")
        TestRunner:assertEqual(ran[1].word, "lantern")
        TestRunner:assertEqual(run({ _koassistant_keep_onward = true }), "nil nil", "another word's place is none for this one")
        local said, f = run({ _koassistant_non_reader = true })
        TestRunner:assertEqual(said, "nil nil", "a word of a window")
        TestRunner:assertEqual(f._non_document_selection, true)
    end)
    Dialogs.fetchSelectionContextWindow = saved
    if not ok then error(err, 0) end
end)

TestRunner:test("KOReader's box and its Search with preset are as the wrapper takes them", function()
    local f = io.open("/Applications/KOReader.app/Contents/koreader/frontend/apps/reader/modules/readerdictionary.lua", "r")
    if not f then print("    (skipped: no installed KOReader)") return end
    local src = f:read("*a")
    f:close()
    TestRunner:assertTrue(src:find("function ReaderDictionary:showNoResultsDialog(", 1, true) ~= nil, "a box where nothing is found")
    TestRunner:assertTrue(src:find("self:onLookupWord(word, true, boxes, self.highlight, link,\n                        function()", 1, true) ~= nil,
        "on with a preset: cleaned, the first lookup's selection (a window's word has none), a callback of its own")
    TestRunner:assertTrue(src:find("self:onLookupWord(self.dictionary_lookup_dialog:getInputText(), true)", 1, true) ~= nil,
        "a typed word brings no callback")
end)

TestRunner:test("a word under the Vocabulary Builder's review gets KOReader's window, with its buttons", function()
    reset()
    local plugin, ui, looked = reader({ dictionary_bypass_enabled = true })
    plugin:syncDictionaryBypass()
    ui.vocabbuilder = { widget = { current_lookup_word = "lantern" } }   -- the builder's list is open on this word
    ui.dictionary:onLookupWord("lantern", true)
    TestRunner:assertEqual(#looked, 1, "KOReader's window opened")
    TestRunner:assertEqual(#ran, 0, "the bypass action did not run")
    -- another word looked up meanwhile is not under review
    ui.dictionary:onLookupWord("brass", true)
    TestRunner:assertEqual(#ran, 1, "another word is the bypass's")
    -- the builder closed: its window is gone, the word is an ordinary one again
    ui.vocabbuilder.widget = nil
    ui.dictionary:onLookupWord("lantern", true)
    TestRunner:assertEqual(#ran, 2, "after the builder closed the word is the bypass's again")
end)

-- KOReader's Vocabulary builder is handed the word alone: it reads the
-- sentence around the word itself, from KOReader's live selection, at that
-- moment. The bypass sent the word after it had cleared the selection, so
-- every word it added arrived with no sentence (B823; measured in the real
-- app: "lantern | before: nil | after: nil").
TestRunner:test("the bypass hands the word to the Vocabulary builder while the selection is still there", function()
    local real_settings, real_event = rawget(_G, "G_reader_settings"), package.loaded["ui/event"]
    local builder_on = true
    _G.G_reader_settings = { readSetting = function(_s, key)
        if key == "vocabulary_builder" then return { enabled = builder_on } end
    end }
    package.loaded["ui/event"] = { new = function(_s, name, ...) return { name = name, args = { ... } } end }
    local ok, err = pcall(function()
        local function run(features, local_action)
            reset()
            local plugin, ui = reader(features)
            if not local_action then
                plugin.action_service = { getAction = function(_s, _ctx, id) return { id = id } end }
            end
            plugin:syncDictionaryBypass()
            ui.vocabbuilder = {}
            ui.doc_props = { display_title = "A Book" }
            local order = {}
            ui.handleEvent = function(_s, event)
                order[#order + 1] = event.name .. ":" .. tostring(event.args[1]) .. ":" .. tostring(event.args[2])
                    .. (ui.highlight.selected_text and ":selection" or ":none")
            end
            ui.highlight.clear = function(hl) order[#order + 1] = "clear" hl.selected_text = nil end
            ui.dictionary:onLookupWord("lantern", false, nil, ui.highlight)
            return order
        end
        local on = { dictionary_bypass_enabled = true, dictionary_bypass_action = "quick_define" }
        local order = run(on)
        TestRunner:assertEqual(table.concat(order, " | "), "WordLookedUp:lantern:A Book:selection | clear",
            "the word goes to the builder first, then the selection is cleared")
        TestRunner:assertEqual(#ran, 1, "and the bypass's action runs")
        TestRunner:assertEqual(ran[1].config.features.vocab_word_auto_added, true, "the window's button reads Added")
        -- the bypass's own switch off: nothing is sent
        order = run({ dictionary_bypass_enabled = true, dictionary_bypass_action = "quick_define",
            dictionary_bypass_vocab_add = false })
        TestRunner:assertEqual(table.concat(order, " | "), "clear")
        TestRunner:assertEqual(ran[1].config.features.vocab_word_auto_added, nil)
        -- the builder's own Auto add off: nothing is sent
        builder_on = false
        order = run(on)
        TestRunner:assertEqual(table.concat(order, " | "), "clear")
        builder_on = true
        -- a local action (the X-Ray lookup as the bypass's action) asks nobody: no word added, as before
        order = run(on, true)
        TestRunner:assertEqual(table.concat(order, " | "), "clear")
    end)
    _G.G_reader_settings = real_settings
    package.loaded["ui/event"] = real_event
    if not ok then error(err, 0) end
end)

TestRunner:test("switching the bypass and the X-Ray lookup off puts both of KOReader's functions back", function()
    local features = { dictionary_bypass_enabled = true }
    local plugin, ui = reader(features)
    local own_lookup, own_row = ui.dictionary.onLookupWord, ui.highlight.lookupDict
    plugin:syncDictionaryBypass()
    TestRunner:assertTrue(ui.dictionary.onLookupWord ~= own_lookup, "the lookup is wrapped")
    TestRunner:assertTrue(ui.highlight.lookupDict ~= own_row, "the row's function is wrapped")
    features.dictionary_bypass_enabled = false
    features.xray_selection_intercept = false
    plugin:syncDictionaryBypass()
    TestRunner:assertTrue(ui.dictionary.onLookupWord == own_lookup, "the lookup is KOReader's again")
    TestRunner:assertTrue(ui.highlight.lookupDict == own_row, "the row's function is KOReader's again")
    -- and on again: wrapped once, not twice
    features.dictionary_bypass_enabled = true
    plugin:syncDictionaryBypass()
    plugin:syncDictionaryBypass()
    TestRunner:assertTrue(ui.highlight._koassistant_original_lookupDict == own_row, "a second sync keeps KOReader's function as the original")
end)

TestRunner:test("the KOReader names this rests on exist in the installed app", function()
    local base = "/Applications/KOReader.app/Contents/koreader/"
    local function bundle(path)
        local f = io.open(base .. path, "r")
        if not f then return nil end
        local s = f:read("*a")
        f:close()
        return s
    end
    local hl = bundle("frontend/apps/reader/modules/readerhighlight.lua")
    if not hl then
        print("    (skipped: KOReader is not at " .. base .. ")")
        return
    end
    TestRunner:assertTrue(hl:find("function ReaderHighlight:lookupDict(index)", 1, true) ~= nil, "ReaderHighlight:lookupDict")
    TestRunner:assertTrue(hl:find("this:lookupDict(index)", 1, true) ~= nil, "the Dictionary row calls it")
    TestRunner:assertTrue(hl:find("self.highlight_dialog = ButtonDialog:new{", 1, true) ~= nil, "the menu is highlight_dialog")
    TestRunner:assertTrue(hl:find("self:lookupDict()", 1, true) ~= nil, "the default highlight action calls it with no menu")
    local vb = bundle("plugins/vocabbuilder.koplugin/main.lua")
    TestRunner:assertTrue(vb ~= nil and vb:find("self.current_lookup_word = item.word", 1, true) ~= nil,
        "the Vocabulary Builder names the word under review")
    TestRunner:assertTrue(vb ~= nil and vb:find("self.vocabbuilder.widget = nil", 1, true) ~= nil,
        "and forgets its window when it closes")
end)

package.loaded[AC_NAME] = saved_action_cache

return TestRunner:summary()
