-- Whether a message looks things up in the open text where nobody picked On or Off for it: what
-- Text Search ships as (Constants.TEXT_SEARCH_DEFAULT), where that holds, what the button says
-- of it, and when the reader is asked for the text (BookToolRunner.defaultOn and what asks it).
--
-- What becomes of such a message is in test_search_conversation.lua.
--
-- Run: lua tests/unit/test_text_search_default.lua  (or lua tests/run_tests.lua --unit)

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
local Constants = require("koassistant.core.constants")
local BookSettings = require("koassistant.books.book_settings")
local BookToolRunner = require("koassistant.tools.book_tool_runner")
local ModelOverrides = require("koassistant.request.model_overrides")
local MockPdf = require("mock_pdf")
local shipped = Constants.TEXT_SEARCH_DEFAULT
-- (the page picker's name for itself, without its windows)
local PICKER = "koassistant.ui.page_picker"
local real_picker = package.loaded[PICKER]
package.loaded[PICKER] = real_picker or { NAME = "Select from Page Image" }
ModelOverrides._setDerivedForTests(false)

print("")
print(string.rep("=", 50))
print("  Unit Tests: Text Search where nobody picked On or Off")
print(string.rep("=", 50))

-- A PDF with words on its pages (or a scan), and what the book itself says of Text Search
local function reader(book_value, pictures)
    return {
        doc_settings = { readSetting = function(_self, key)
            if key == BookSettings.KEY_TOOLS then return book_value end
        end },
        document = {
            file = "/books/open.pdf", info = { has_pages = true, number_of_pages = 3 }, configurable = {},
            getPageText = function() return pictures and "" or "A letter." end,
            getPageTextBoxes = function() return MockPdf.boxes(not pictures and "A letter." or nil) end,
        },
    }
end

-- A message's request: where it goes, whether it searches the web, and its settings
local function to(where, web, features)
    local provider, model = where:match("^([^/]+)/(.+)$")
    local f = { is_book_context = true }
    for k, v in pairs(features or {}) do f[k] = v end
    return { provider = provider, model = model, enable_web_search = web == true, features = f }
end

local DEEPSEEK, CLAUDE, GEMINI, KIMI = "deepseek/deepseek-flash", "anthropic/claude-haiku-5-5",
    "gemini/gemini-3.5-flash-lite", "kimi/kimi-k2.6"

local function each(cases, fn)
    for _idx, case in ipairs(cases) do
        local got = { fn(case) }
        for i, want in ipairs(case.want) do
            if want == "nil" then want = nil end
            TestRunner:assertEqual(got[i], want, case[1] .. " (" .. i .. ")")
        end
    end
end

-- ------------------------------------------------------------------
print("\n  [shipped as On]")
-- ------------------------------------------------------------------
Constants.TEXT_SEARCH_DEFAULT = true

TestRunner:test("on where it costs no request of its own, and what holds it back elsewhere", function()
    each({
        { "a provider that looks up while it answers", to(DEEPSEEK), want = { true, "nil" } },
        { "its web search on as well: one request cannot hold both", to(DEEPSEEK, true), want = { false, "web" } },
        { "Gemini the same", to(GEMINI, true), want = { false, "web" } },
        { "Claude holds both", to(CLAUDE, true), want = { true, "nil" } },
        { "one that would not think beside our tools", to(KIMI), want = { false, "model" } },
        { "with the web too, that is still the reason", to(KIMI, true), want = { false, "model" } },
    }, function(case) return BookToolRunner.defaultOn(case[2], reader()) end)
end)

-- A server of the reader's own that takes no key, and what its model list says of a window
local HOME = { custom_providers = { { id = "custom_home", api_key_required = false }, { id = "custom_shop" } } }
local function listStates(window)
    ModelOverrides._setDerivedForTests(window and { custom_home = { m = { stated = { context = window } } } } or false)
end

TestRunner:test("on a server of the reader's own only where it is known to give the model enough room", function()
    local Ollama = require("koassistant.api.ollama")
    local seen = Ollama.observed_context
    local LLAMA = "ollama/llama3.1:8b"
    each({
        { "Ollama, whose window nobody knows yet", to(LLAMA), want = { false, "room" } },
        { "with the web on too", to(LLAMA, true), want = { false, "room" } },
        { "Context window at 8K", to(LLAMA, false, { ollama_num_ctx = 8192 }), want = { false, "room" } },
        { "at 16K", to(LLAMA, false, { ollama_num_ctx = 16384 }), want = { true, "nil" } },
        { "seen to give it 4K", to(LLAMA), sees = 4096, want = { false, "room" } },
        { "seen to give it 32K", to(LLAMA), sees = 32768, want = { true, "nil" } },
        { "a model of Ollama's cloud", to("ollama/gpt-oss:120b-cloud"), want = { true, "nil" } },
        { "one named by that alone", to("ollama/glm-4.6:cloud"), want = { true, "nil" } },
        { "On picked by the reader", to(LLAMA, false, { enable_book_tools = true }), want = { true, "nil" } },
        { "another server without a key", to("custom_home/m", false, HOME), want = { false, "room" } },
        { "whose list states 8K", to("custom_home/m", false, HOME), states = 8192, want = { false, "room" } },
        { "whose list states 32K", to("custom_home/m", false, HOME), states = 32768, want = { true, "nil" } },
        { "one that takes a key is somebody's service", to("custom_shop/m", false, HOME), want = { true, "nil" } },
    }, function(case)
        Ollama.observed_context = { ["llama3.1:8b"] = case.sees }
        listStates(case.states)
        return BookToolRunner.defaultOn(case[2], reader())
    end)
    Ollama.observed_context = seen
    listStates()
end)

TestRunner:test("what goes there is held to a window that is known, less the room its answer needs", function()
    local function fits(chars, window)
        return BookToolRunner.wholeTextFitsModel(to("ollama/llama3.1:8b", false, { ollama_num_ctx = window }), {})(chars)
    end
    TestRunner:assertTrue(fits(12000, 8192))
    TestRunner:assertFalse(fits(13000, 8192))
    TestRunner:assertTrue(fits(13000, 16384))
    TestRunner:assertTrue(fits(1000000, nil), "not known: no claim (the handler asks the server, and tells the reader)")
end)

TestRunner:test("On picked by the reader is on everywhere, Off nowhere", function()
    each({
        { "for all books", to(KIMI, true, { enable_book_tools = true }), reader(), want = { true, "nil" } },
        { "for this book", to(DEEPSEEK, true), reader(true), want = { true, "nil" } },
        { "off for all books", to(DEEPSEEK, false, { enable_book_tools = false }), reader(), want = { false, "nil" } },
        { "off for this book", to(DEEPSEEK, false, { enable_book_tools = true }), reader(false), want = { false, "nil" } },
        { "on for this book, off for all", to(DEEPSEEK, false, { enable_book_tools = false }), reader(true), want = { true, "nil" } },
    }, function(case) return BookToolRunner.defaultOn(case[2], case[3]) end)
end)

TestRunner:test("the chat's own On or Off comes first; a request that brings its text searches nothing", function()
    each({
        { "nothing of its own", to(DEEPSEEK), want = { true } },
        { "Off", to(DEEPSEEK, false, { _tools_active = false }), want = { false } },
        { "On where it is held back", to(KIMI, false, { _tools_active = true }), want = { true } },
        { "On, and the request brings what it is to read", to(DEEPSEEK, false, { _tools_active = true, _no_search_yet = true }), want = { false } },
        { "an action that is to look things up", to(DEEPSEEK, false, { _tools_active = false, _no_search_yet = true, _tool_task = {} }), want = { true } },
    }, function(case) return BookToolRunner.isOn(case[2], reader()) end)
end)

TestRunner:test("which messages search, and which are asked about before they are sent", function()
    each({
        { "a text on Ask: asked at the first lookup", to(DEEPSEEK), want = { true, false } },
        { "in two steps it must be allowed by now, so the send asks", to(DEEPSEEK, true, { _tools_active = true }), want = { false, true } },
        { "allowed, in two steps", to(DEEPSEEK, true, { _tools_active = true, enable_book_text_extraction = true }), want = { true, true } },
        { "Never", to(DEEPSEEK, false, { enable_book_text_extraction = "never" }), want = { false, false } },
        { "a chat about no book", to(DEEPSEEK, false, { is_book_context = false, is_general_context = true }), want = { false, false } },
        { "the library", to(DEEPSEEK, false, { is_book_context = false, is_library_context = true }), want = { false, false } },
        { "a chat about an X-Ray entry", to(DEEPSEEK, false, { _xray_chat_active = true }), want = { false, false } },
        { "one that starts with its own text", to(DEEPSEEK, false, { _no_search_yet = true }), want = { false, false } },
        { "a model that takes no tools", to("mistral/no-such-model"), want = { false, false } },
        { "a book that is not the open one", to(DEEPSEEK, false, { book_metadata = { file = "/books/other.epub" } }), want = { false, false } },
    }, function(case)
        return BookToolRunner.shouldUse(case[2], reader()), BookToolRunner.asksFirst(case[2], reader())
    end)
    TestRunner:assertFalse(BookToolRunner.shouldUse(to(DEEPSEEK), reader(nil, true)), "a scan: nothing to search")
    TestRunner:assertFalse(BookToolRunner.shouldUse(to(DEEPSEEK), {}), "no open book")
end)

TestRunner:test("a scan, a comic: the button says why", function()
    local ok, why = BookToolRunner.sessionEligible(to(DEEPSEEK), reader(nil, true), { offer = true })
    TestRunner:assertEqual(ok, false)
    TestRunner:assertEqual(why, "no_text")
    local said = BookToolRunner.unavailableText(why)
    TestRunner:assertTrue(said:find("the pages are images", 1, true) ~= nil, said)
    TestRunner:assertTrue(said:find(require(PICKER).NAME, 1, true) ~= nil, "and names what reads them")
end)

-- ------------------------------------------------------------------
print("\n  [what the button shows]")
-- ------------------------------------------------------------------

local function button(where, has, features, ui)
    local request = to(where, false, features)
    return BookToolRunner.inNextMessage({ provider = request.provider, model = request.model,
        features = request.features }, ui or reader(), has)
end

TestRunner:test("on, off, and why", function()
    each({
        { "nothing picked", DEEPSEEK, {}, want = { true, true, "nil", "nil", false } },
        { "the web on beside it", DEEPSEEK, { web = true }, want = { true, false, "nil", "web", false } },
        { "the web on for all chats", DEEPSEEK, { web_now = true }, want = { true, false, "nil", "web", false } },
        { "Text tapped on all the same: two steps, asked about at the send", DEEPSEEK, { web = true, own = true }, want = { true, true, "nil", "nil", true } },
        { "Text tapped off", DEEPSEEK, { own = false }, want = { true, false, "nil", "nil", false } },
        { "Claude with the web on", CLAUDE, { web = true }, want = { true, true, "nil", "nil", false } },
        { "Kimi", KIMI, {}, want = { true, false, "nil", "model", false } },
        { "Quick turned it off", DEEPSEEK, { quick = true }, want = { true, false, true, "nil", false } },
        { "Quick, where it was off for the web's sake: nothing of Quick's", DEEPSEEK, { quick = true, web = true }, want = { true, false, "nil", "nil", false } },
    }, function(case)
        local s = button(case[2], case[3])
        return s.eligible, s.on, s.by_quick or nil, s.held, s.asks_first or false
    end)
    local s = button(DEEPSEEK, {}, nil, reader(nil, true))
    TestRunner:assertEqual(s.reason, "no_text")
    TestRunner:assertEqual(button(DEEPSEEK, { own = true, web = true }, { is_book_context = false, is_general_context = true }).asks_first or false, false,
        "a chat about no book asks for none")
end)

TestRunner:test("its long press says what holds it back, and a tap on Web what that took away", function()
    TestRunner:assertTrue(BookToolRunner.heldNote("web"):find("because Web is on", 1, true) ~= nil)
    TestRunner:assertTrue(BookToolRunner.heldNote("model"):find("one more request", 1, true) ~= nil)
    TestRunner:assertTrue(BookToolRunner.heldNote("refused"):find("the provider refused", 1, true) ~= nil)
    TestRunner:assertTrue(BookToolRunner.heldNote("plan"):find("more than your plan allows", 1, true) ~= nil)
    TestRunner:assertTrue(BookToolRunner.heldNote("room"):find("16K", 1, true) ~= nil)
    TestRunner:assertEqual(require("koassistant.request.model_constraints").LOOKUP_ROOM, 16 * 1024, "the number it names")
    TestRunner:assertEqual(BookToolRunner.heldNote(nil), nil)
    local without, with = button(DEEPSEEK, { web = false }), button(DEEPSEEK, { web = true })
    TestRunner:assertTrue(BookToolRunner.offForWeb(without, with) ~= nil)
    TestRunner:assertEqual(BookToolRunner.offForWeb(with, without), nil, "Web off again: nothing was taken")
    TestRunner:assertEqual(BookToolRunner.offForWeb(button(CLAUDE, { web = false }), button(CLAUDE, { web = true })), nil)
    TestRunner:assertEqual(BookToolRunner.offForWeb(button(DEEPSEEK, { own = true }), button(DEEPSEEK, { own = true, web = true })), nil,
        "On picked for this chat stays on")
end)

TestRunner:test("the window's own message: the same answer, for the model this chat goes to", function()
    local features = { is_book_context = true, provider = "deepseek", model = "deepseek-flash" }
    local configuration = { provider = "deepseek", model = "deepseek-flash", features = features }
    TestRunner:assertEqual(BookToolRunner.inWindow(configuration, reader(), nil, false).on, true)
    TestRunner:assertEqual(BookToolRunner.inWindow(configuration, reader(), nil, true).held, "web")
    features._session_model = { provider = "kimi", model = "kimi-k2.6" }
    TestRunner:assertEqual(BookToolRunner.inWindow(configuration, reader(), nil, false).held, "model",
        "a model picked for this chat alone")
    TestRunner:assertEqual(features._tools_active, nil, "and nothing is written into the window's settings")
end)

-- ------------------------------------------------------------------
print("\n  [a chat that holds all there is to read]")
-- ------------------------------------------------------------------

-- A chat that was given the open text from its first page to `page`
local function given(page, more)
    local chat = require("koassistant.request.message_history"):new(nil, nil)
    chat:addUserMessage("[Context]\nThe text", true)
    local reach = { file = "/books/open.pdf", page = page, pages = 3 }
    for key, value in pairs(more or {}) do reach[key] = value end
    if page then chat:bringsText(reach) end
    chat:addAssistantMessage("An answer.", "m")
    return chat
end
local function readingOn(page, book_value)
    local ui = reader(book_value)
    ui.view = { state = { page = page } }
    return ui
end
local OPEN = { spoiler_free_chat = false }

TestRunner:test("nothing is left to look up: off by itself, on again once the reader has read on", function()
    each({
        { "the whole text", to(DEEPSEEK), readingOn(2), given(3), want = { false, "text" } },
        { "and no protection", to(DEEPSEEK, false, OPEN), readingOn(2), given(3), want = { false, "text" } },
        { "that is said first, whatever else holds it back", to(KIMI, true), readingOn(2), given(3), want = { false, "text" } },
        { "up to the reader's page", to(DEEPSEEK), readingOn(2), given(2), want = { false, "text" } },
        { "they turned back", to(DEEPSEEK), readingOn(1), given(2), want = { false, "text" } },
        { "they have read on", to(DEEPSEEK), readingOn(3), given(2), want = { true, "nil" } },
        { "protection off: the rest is there to be read too", to(DEEPSEEK, false, OPEN), readingOn(2), given(2), want = { true, "nil" } },
        { "off for this chat alone", to(DEEPSEEK, false, { _spoiler_free_active = false }), readingOn(2), given(2), want = { true, "nil" } },
        { "nobody knows where they are", to(DEEPSEEK), reader(), given(2), want = { true, "nil" } },
        { "another text's", to(DEEPSEEK), readingOn(2), given(3, { file = "/books/other.pdf" }), want = { true, "nil" } },
        { "the pages are others now", to(DEEPSEEK), readingOn(2), given(3, { pages = 5 }), want = { true, "nil" } },
        { "a chat that was given no text", to(DEEPSEEK), readingOn(2), given(nil), want = { true, "nil" } },
        { "On picked for all books", to(DEEPSEEK, false, { enable_book_tools = true }), readingOn(2), given(3), want = { true, "nil" } },
        { "On picked for this book", to(DEEPSEEK), readingOn(2, true), given(3), want = { true, "nil" } },
        { "Off picked", to(DEEPSEEK, false, { enable_book_tools = false }), readingOn(2), given(3), want = { false, "nil" } },
    }, function(case) return BookToolRunner.defaultOn(case[2], case[3], { messages = case[4]:getMessages() }) end)
end)

TestRunner:test("the reply searches nothing and asks for nothing; a tap on Text brings the search back", function()
    each({
        { "nobody tapped", to(DEEPSEEK), given(3), want = { false, false, false } },
        { "tapped on", to(DEEPSEEK, false, { _tools_active = true }), given(3), want = { true, true, false } },
        { "tapped on where it takes two steps", to(DEEPSEEK, true, { _tools_active = true }), given(3), want = { false, true, true } },
        { "in two steps, not tapped", to(KIMI, false, { enable_book_text_extraction = true }), given(3), want = { false, false, false } },
        { "a chat without the text", to(DEEPSEEK), given(nil), want = { true, true, false } },
        { "one that goes on without its stored context", to(DEEPSEEK, false, { _drop_stored_context = 1 }), given(3), want = { false, true, false } },
    }, function(case)
        local ui = readingOn(2)
        return BookToolRunner.shouldUse(case[2], ui, { messages = case[3]:getMessages() }),
            BookToolRunner.shouldUse(case[2], ui, { offer = true, chat = case[3] }),
            BookToolRunner.asksFirst(case[2], ui)
    end)
end)

TestRunner:test("the Reply box's button says so, and why", function()
    each({
        { "off, for a reason of ours", { chat = given(3) }, want = { true, false, "nil", "text" } },
        { "Quick, which turns it off too: nothing of Quick's", { chat = given(3), quick = true }, want = { true, false, "nil", "nil" } },
        { "tapped on", { chat = given(3), own = true }, want = { true, true, "nil", "nil" } },
        { "tapped off", { chat = given(3), own = false }, want = { true, false, "nil", "nil" } },
        { "a chat without the text", { chat = given(nil) }, want = { true, true, "nil", "nil" } },
    }, function(case)
        local s = button(DEEPSEEK, case[2], nil, readingOn(2))
        return s.eligible, s.on, s.by_quick or nil, s.held
    end)
    local said = BookToolRunner.heldNote("text")
    TestRunner:assertTrue(said:find("is in this chat already", 1, true) ~= nil
        and said:find("A tap on Text turns it on anyway", 1, true) ~= nil, said)
end)

-- ------------------------------------------------------------------
print("\n  [a chat goes on]")
-- ------------------------------------------------------------------

TestRunner:test("a chat is on record as given the text only once something was read of it", function()
    local chat = {}
    for _idx, found in ipairs({ false, true, { web_search = true }, { book_tools = { lookups = 0, trace = {} } } }) do
        BookToolRunner.recordRead(chat, found or nil)
        TestRunner:assertEqual(chat.data_kinds, nil)
    end
    BookToolRunner.recordRead(chat, { book_tools = { lookups = 2 } })
    TestRunner:assertEqual(table.concat(chat.data_kinds, ","), "book_text")
    chat = { data_kinds = { "highlights" } }
    BookToolRunner.recordRead(chat, { book_tools = { lookups = 0, whole_text = true } })
    TestRunner:assertEqual(table.concat(chat.data_kinds, ","), "book_text,highlights")
end)

TestRunner:test("a reply to another provider: what was allowed once for the first one is not the second's", function()
    local DataAccess = require("koassistant.ui.data_access")
    local Gates = require("koassistant.request.privacy_gates")
    local SDS = require("koassistant.storage.doc_settings")
    local resolve = SDS.resolve
    SDS.resolve = function() return nil end
    local function reply(provider)
        local features = { _data_once = { kinds = { book_text = true }, path = "/books/open.pdf" } }
        local before = Gates.resolve("book_text", Gates.context(features, provider, { path = "/books/open.pdf" }))
        local held = DataAccess.beforeReply(nil, { history = { provider = "deepseek" }, features = features,
            provider = provider, path = "/books/open.pdf", search = false }, function() end)
        return before, held, features._data_once ~= nil
    end
    local before, held, kept = reply("deepseek")
    TestRunner:assertEqual(before, "allow", "(the allowance is one the gates read)")
    TestRunner:assertEqual(held, false)
    TestRunner:assertEqual(kept, true, "the same provider: not asked again")
    before, held, kept = reply("gemini")
    SDS.resolve = resolve
    TestRunner:assertEqual(before, "allow")
    TestRunner:assertEqual(held, false, "nothing to ask before this one goes out")
    TestRunner:assertEqual(kept, false, "its first lookup asks")
end)

-- ------------------------------------------------------------------
print("\n  [shipped as Off]")
-- ------------------------------------------------------------------
Constants.TEXT_SEARCH_DEFAULT = false

TestRunner:test("off until it is picked, and nothing is said to hold it back", function()
    each({
        { "nothing picked", to(DEEPSEEK), reader(), want = { false, "nil" } },
        { "with the web", to(DEEPSEEK, true), reader(), want = { false, "nil" } },
        { "picked for all books", to(DEEPSEEK, false, { enable_book_tools = true }), reader(), want = { true, "nil" } },
        { "picked for this book", to(DEEPSEEK), reader(true), want = { true, "nil" } },
    }, function(case) return BookToolRunner.defaultOn(case[2], case[3]) end)
    TestRunner:assertFalse(BookToolRunner.shouldUse(to(DEEPSEEK), reader()))
end)

Constants.TEXT_SEARCH_DEFAULT = shipped

TestRunner:test("the settings screen starts where the code does", function()
    local found
    local function walk(items)
        for _idx, item in ipairs(items or {}) do
            if item.path == "features.enable_book_tools" or item.id == "enable_book_tools" then found = item end
            walk(item.items)
        end
    end
    walk(require("koassistant.ui.settings_schema").items)
    TestRunner:assertTrue(found ~= nil, "the switch is in the settings")
    TestRunner:assertEqual(found.default, shipped)
end)

ModelOverrides._setDerivedForTests(nil)
package.loaded[PICKER] = real_picker
TestRunner:summary()
return TestRunner.failed == 0
