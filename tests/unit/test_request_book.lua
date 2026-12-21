--[[
Unit tests: THE book a request's per-book values are read from
(BookSettings.requestBook), and a book's own web search value read through it
(B913).

The fault: the request bake found a book's web search value through
book_metadata alone, and a selection entry carries none. An action tapped
directly on a selection (the highlight menu, a lookup window, a gesture)
followed the switch for all books, whatever the book said: a book set to
search did not, and a book set NOT to search did. The response language, the
effort dials and the Background had been moved to one rule for that reason
(the open book for a highlight); the web value had not.

Checked here:
- requestBook: each request shape names the book its values are read from
- the real bake (Dialogs._buildUnifiedRequestConfig): a highlight on the open
  book follows that book's value, both ways; what stands above it still does
  (the action's own flag, the chat's toggle); a book request reads the book it
  names; a general chat and a window that names no book read none; a window
  that names another book reads that one
- the message's web wording (Dialogs.webSearchPreview) decides the same in
  every case: told to search with no tool declared, a model answers with its
  own tool-call markup (B798)
- every reader of the value in dialogs.lua hands the open book along

Run: lua tests/unit/test_request_book.lua  (or lua tests/run_tests.lua --unit)
]]

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        plugin_dir .. "/koassistant/api/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
    return plugin_dir
end
local PLUGIN_DIR = setupPaths()
require("mock_koreader")

-- The suite runs every file in one process: an earlier file may have left the
-- plugin's modules loaded around stand-ins of its own (a dialogs.lua that holds
-- another copy of the per-book settings module than the one a require gives
-- now). This file loads its own copies, all of one piece, and puts the earlier
-- ones back at its end.
local loaded_before = {}
for name, mod in pairs(package.loaded) do
    if name:match("^koassistant%.") then loaded_before[name] = mod end
end
for name in pairs(loaded_before) do package.loaded[name] = nil end
local BookSettings = require("koassistant.books.book_settings")
local SDS = require("koassistant.storage.doc_settings")
local Dialogs = require("koassistant.ui.dialogs")
local TestRunner = require("test_runner"):new()

print("Running: test_request_book")
print("")

local OPEN = "/books/open.epub"
local OTHER = "/books/other.epub"
local WEB = BookSettings.KEY_WEB_SEARCH

-- The books' own values, by file. The stand-in for the per-book settings is
-- taken off again at the end: the suite runs every file in one process.
local BOOKS = {}
local saved_resolve = SDS.resolve
SDS.resolve = function(path, ui)
    path = path or (ui and ui.document and ui.document.file)
    local values = path and BOOKS[path]
    if not values then return nil end
    return { data = {}, readSetting = function(_self, key) return values[key] end }
end

local READER = { ui = { document = { file = OPEN } } }   -- a book is open
local NO_BOOK = { ui = {} }                              -- the file browser

local function copy(t)
    local out = {}
    for k, v in pairs(t or {}) do
        if type(v) == "table" then
            local c = {}
            for k2, v2 in pairs(v) do c[k2] = v2 end
            out[k] = c
        else
            out[k] = v
        end
    end
    return out
end

-- What the request does: the bake's own flag, else the switch for all books
local function bakedWeb(features, action, plugin)
    local cfg = { provider = "anthropic", model = "claude-sonnet-5", provider_settings = {},
        features = copy(features), api_key = "test" }
    Dialogs._buildUnifiedRequestConfig(cfg, nil, action, plugin)
    if cfg.enable_web_search ~= nil then return cfg.enable_web_search == true end
    return cfg.features.enable_web_search == true
end

-- ── The rule ────────────────────────────────────────────────────────────────

print("  [requestBook]")

TestRunner:test("each request shape names the book its values are read from", function()
    local RB = BookSettings.requestBook
    local ui = READER.ui
    TestRunner:assertEqual(RB({}, ui), OPEN, "a highlight: the open book")
    TestRunner:assertEqual(RB({ book_metadata = { file = OTHER } }, ui), OPEN,
        "a highlight with leftover metadata: the open book still wins")
    TestRunner:assertEqual(RB({ book_metadata = { file = OTHER } }, nil), OTHER,
        "a highlight with no book open: what the request names")
    TestRunner:assertEqual(RB({ is_book_context = true, book_metadata = { file = OTHER } }, ui), OTHER,
        "a book request: the book it names (the file browser beside an open book)")
    TestRunner:assertEqual(RB({ is_book_context = true }, ui), OPEN, "a book request that names none: the open book")
    TestRunner:assertEqual(RB({ is_general_context = true }, ui), nil, "a general chat: no book")
    TestRunner:assertEqual(RB({ is_library_context = true, book_metadata = { file = OTHER } }, ui), OTHER,
        "a library action: its first book, as before")
    TestRunner:assertEqual(RB({ _xray_entry_book = OTHER }, ui), OTHER, "a window of another book: that book")
    TestRunner:assertEqual(RB({ _xray_entry_book = false }, ui), nil, "a general chat's window: no book")
    TestRunner:assertEqual(RB(nil, nil), nil, "nothing given")
end)

-- ── The bake and the message's wording ──────────────────────────────────────

print("  [a book's own web search value]")

local FOLLOWS = { id = "connect" }                                -- no value of its own
local NEVER = { id = "explain", enable_web_search = false }
local ALWAYS = { id = "fact_check", enable_web_search = true }

-- label, the books' values, the features, the action, the plugin, what is wanted
local CASES = {
    { "a selection in a book set to search, the switch for all books off (B913)",
        { [OPEN] = { [WEB] = true } }, {}, FOLLOWS, READER, true },
    { "a selection in a book set NOT to search, the switch for all books on (B913)",
        { [OPEN] = { [WEB] = false } }, { enable_web_search = true }, FOLLOWS, READER, false },
    { "a book that follows, the switch on", { [OPEN] = {} }, { enable_web_search = true }, FOLLOWS, READER, true },
    { "a book that follows, the switch off", { [OPEN] = {} }, {}, FOLLOWS, READER, false },
    { "the chat's toggle off beats the book's on",
        { [OPEN] = { [WEB] = true } }, { _web_search_active = false }, FOLLOWS, READER, false },
    { "the chat's toggle on beats the book's off",
        { [OPEN] = { [WEB] = false } }, { _web_search_active = true }, FOLLOWS, READER, true },
    { "an action that never searches, in a book set to search",
        { [OPEN] = { [WEB] = true } }, {}, NEVER, READER, false },
    { "an action that always searches, in a book set not to",
        { [OPEN] = { [WEB] = false } }, {}, ALWAYS, READER, true },
    { "a book request names another book: that book's value, not the open one's",
        { [OPEN] = { [WEB] = false }, [OTHER] = { [WEB] = true } },
        { is_book_context = true, book_metadata = { file = OTHER } }, FOLLOWS, READER, true },
    { "a book request from the file browser, the book set to search",
        { [OTHER] = { [WEB] = true } },
        { is_book_context = true, book_metadata = { file = OTHER } }, FOLLOWS, NO_BOOK, true },
    { "a general chat beside an open book set to search: the switch for all books",
        { [OPEN] = { [WEB] = true } }, { is_general_context = true }, FOLLOWS, READER, false },
    { "words selected in a window of another book: that book's value",
        { [OPEN] = { [WEB] = true }, [OTHER] = { [WEB] = false } },
        { _xray_entry_book = OTHER, enable_web_search = true }, FOLLOWS, READER, false },
    { "words selected in a general chat's window: no book, the switch",
        { [OPEN] = { [WEB] = true } }, { _xray_entry_book = false }, FOLLOWS, READER, false },
    { "no book anywhere: the switch", {}, { enable_web_search = true }, FOLLOWS, NO_BOOK, true },
}

TestRunner:test("the request follows the book's own value, and what stands above it still does", function()
    for _idx, c in ipairs(CASES) do
        BOOKS = c[2]
        TestRunner:assertEqual(bakedWeb(c[3], c[4], c[5]), c[6], c[1])
    end
    BOOKS = {}
end)

TestRunner:test("the message's web wording decides what the request does, in every case", function()
    for _idx, c in ipairs(CASES) do
        BOOKS = c[2]
        local preview = Dialogs.webSearchPreview(c[4], copy(c[3]), "anthropic", "claude-sonnet-5", c[5].ui)
        TestRunner:assertEqual(preview, c[6], c[1] .. " (the wording)")
        TestRunner:assertEqual(bakedWeb(c[3], c[4], c[5]), preview, c[1] .. " (the request agrees)")
    end
    BOOKS = {}
end)

TestRunner:test("without the open book handed along, a selection's book is not found (the fault, kept as a control)", function()
    BOOKS = { [OPEN] = { [WEB] = true } }
    TestRunner:assertEqual(Dialogs.webSearchPreview(FOLLOWS, {}, "anthropic", "claude-sonnet-5", nil), false,
        "no ui, no book: the switch for all books")
    TestRunner:assertEqual(Dialogs.webSearchPreview(FOLLOWS, {}, "anthropic", "claude-sonnet-5", READER.ui), true,
        "with the open book: its value")
    BOOKS = {}
end)

-- ── Every reader hands the open book along ──────────────────────────────────

print("  [the readers in dialogs.lua]")

TestRunner:test("every read of the book's web value passes the open book, and the wording is asked with it", function()
    local f = assert(io.open(PLUGIN_DIR .. "/koassistant/ui/dialogs.lua", "r"))
    local src = f:read("*a")
    f:close()
    local calls, bare = 0, 0
    for args in src:gmatch("bookWebSearchOverride(%b())") do
        calls = calls + 1
        if not args:find(",", 1, true) then bare = bare + 1 end
    end
    -- the definition and three readers: the bake, the wording, a failed run's
    -- "without web search" offer
    TestRunner:assertEqual(calls, 4, "the definition and its three readers")
    TestRunner:assertEqual(bare, 0, "none reads through book_metadata alone")
    TestRunner:assertTrue(src:find("temp_config.model,\n        plugin and plugin.ui)", 1, true) ~= nil,
        "the message's wording is asked with the bake's own ui")
    TestRunner:assertTrue(src:find("local lang_file = BookSettings.requestBook(features, plugin and plugin.ui)", 1, true) ~= nil,
        "the bake reads the response language, the dials and the Background from the same book")
end)

SDS.resolve = saved_resolve
local mine = {}
for name in pairs(package.loaded) do
    if name:match("^koassistant%.") then mine[#mine + 1] = name end
end
for _i, name in ipairs(mine) do package.loaded[name] = nil end
for name, mod in pairs(loaded_before) do package.loaded[name] = mod end

TestRunner:summary()
return TestRunner.failed == 0
