-- Run state on the plugin's shared configuration: what one entry point
-- leaves there must not change what the next one does, and a run about a
-- book must act on that book. The class of defect behind most "opening X
-- broke Y" reports (the shared-state map of 2026-11-12: the module-level
-- configuration table holds the settings AND every run's state, for both
-- plugin instances and every entry point).
--
-- Each test is a cell of that map's matrix, "do A, then B": the state A
-- leaves is built on a table, and B's own code, cut from the source or
-- called for real, runs on it. The four cells here failed on the code of
-- 2026-11-12 before their fixes:
--   Continue from Chat History, then an artifact window: the window's
--     selection tools acted on the continued chat's book
--   a Send with a Scope pick past the position, then another chat: the
--     consent stayed on the shared table and stood the spoiler line down
--   a dialog's action, then a file-browser action on another book: the last
--     chat's Spoiler chip value decided that book's protection
--   an X-Ray entry's chat or wiki beside another open book: the request read
--     the open book's settings
--   (B1107, of 2026-12-25) a model picked in the gear of a window about a picture,
--     then its Send: the message went to the model from before
--   (B1135, of 2026-12-27) a language picked in Quick Settings, then a passage
--     selected with the highlight bypass on: translated into the one from before
--   (B1019, of 2026-12-28; KOReader's dictionary module is the shared table there)
--     a word of a chat that no dictionary has, then a word held on the page: it
--     went out without its sentence, as a word of the chat's book
-- A fix of this class gets its cell here.
--
-- Run: lua tests/unit/test_shared_state.lua  (or lua tests/run_tests.lua --unit)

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

local TestRunner = { passed = 0, failed = 0 }
function TestRunner:test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        self.passed = self.passed + 1
        print(string.format("  \226\156\147 %s", name))
    else
        self.failed = self.failed + 1
        print(string.format("  \226\156\151 %s: %s", name, tostring(err)))
    end
end
function TestRunner:assertEqual(actual, expected, msg)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", msg or "eq", tostring(expected), tostring(actual)), 2)
    end
end
function TestRunner:assertTrue(v, msg) if not v then error((msg or "expected true"), 2) end end

local function read(rel)
    local h = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local s = h:read("*a")
    h:close()
    return s
end
local loadChunk = loadstring or load
-- A chunk run in an environment of its own (Lua 5.1 and later)
local function chunkIn(src, name, env)
    local chunk = assert(loadChunk(src, name, "t", env))
    if setfenv then setfenv(chunk, env) end
    return chunk
end
-- A method of main.lua as source text, from its first line to its closing end
local function methodSource(main, name)
    local a = main:find("\nfunction AskGPT:" .. name .. "(", 1, true)
    TestRunner:assertTrue(a ~= nil, name .. " exists in main.lua")
    local b = main:find("\nend\n", a, true)
    return main:sub(a + 1, b + 4)
end

-- What a chat window adds to a run started from it (dialogs.lua): the keys, and
-- their one writer
local function windowStateOf(dialogs)
    local a = assert(dialogs:find("\nlocal WINDOW_STATE = {", 1, true), "WINDOW_STATE")
    local b = assert(dialogs:find("\nend\n", a, true), "putWindowState's end")
    return chunkIn(dialogs:sub(a + 1, b + 4) .. "\nreturn WINDOW_STATE, putWindowState", "the window's state",
        setmetatable({}, { __index = _G }))()
end

-- The action runner's reader of a run's book (the book its per-book settings
-- are read from and its answer is saved with), cut from dialogs.lua, in the
-- shape the request's per-book block calls it
local function perBookFileOf(dialogs)
    local a = dialogs:find("\nlocal function runBookFile(context, features, ui)\n", 1, true)
    local b = a and dialogs:find("\nend\n", a, true)
    TestRunner:assertTrue(a ~= nil and b ~= nil, "the reader of a run's book is where it was")
    TestRunner:assertTrue(dialogs:find("\n    local per_book_file = runBookFile(context, config.features, ui)\n", 1, true) ~= nil,
        "the request's per-book block asks it")
    local runBookFile = assert(loadChunk(dialogs:sub(a + 1, b + 4) .. "\nreturn runBookFile", "runBookFile"))()
    return function(context, ui, config) return runBookFile(context, config.features, ui) end
end

local OPEN_BOOK = "/books/Open.epub"
local OTHER_BOOK = "/books/Other.epub"

print("\nRun state on the shared configuration: do A, then B")

-- ── Continue a chat, then open an artifact window ───────────────────────────
-- The chat history module, loaded for one call: the frontend widgets the mock
-- lacks load as inert stubs, and everything this load put in package.loaded
-- (the stubs, the module built on them) is taken out again, since the suite
-- runs every file in one process.
local function withChatHistoryDialog(fn)
    local searchers = package.searchers or package.loaders -- luacheck: ignore
    local served = {}
    local function inert(name)
        if not (name:match("^ui/") or name:match("^apps/") or name:match("^frontend/") or name == "dispatcher") then return nil end
        return function()
            served[#served + 1] = name
            local stub
            stub = setmetatable({}, {
                __index = function() return function() return stub end end,
                __call = function() return stub end,
            })
            return stub
        end
    end
    local module_name = "koassistant.chat.chat_history_dialog"
    local had = package.loaded[module_name]
    package.loaded[module_name] = nil
    table.insert(searchers, inert)
    local ok_load, CHD = pcall(require, module_name)
    local ok_run, err = true, nil
    if ok_load then ok_run, err = pcall(fn, CHD) end
    for i = #searchers, 1, -1 do
        if searchers[i] == inert then table.remove(searchers, i) end
    end
    for _i, name in ipairs(served) do package.loaded[name] = nil end
    package.loaded[module_name] = had
    TestRunner:assertTrue(ok_load, "the chat history module loads: " .. tostring(CHD))
    TestRunner:assertTrue(ok_run, tostring(err))
end

TestRunner:test("Continue from Chat History leaves no book on the table it is handed", function()
    local shared = { provider = "anthropic", features = {} }
    local manager = { getChatById = function() return nil end, setLastOpenedChat = function() end }
    withChatHistoryDialog(function(CHD)
        -- runs as far as the mock lets it: the write this guards came before the window
        pcall(CHD.continueChat, CHD, nil, OTHER_BOOK, { id = "c1", messages = {} }, manager, shared)
    end)
    TestRunner:assertEqual(shared.document_path, nil, "the passed (shared) table names no book")
    local src = read("koassistant/chat/chat_history_dialog.lua")
    local a = src:find("\nfunction ChatHistoryDialog:continueChat(", 1, true)
    local b = src:find("\nend\n", a, true)
    local body = src:sub(a, b)
    local copy_at = body:find("        config = {}\n", 1, true)
    local write_at = body:find("config.document_path = document_path", 1, true)
    TestRunner:assertTrue(copy_at ~= nil and write_at ~= nil and write_at > copy_at,
        "the chat's book is written after the private copy is made, so on the copy")
    local _s, writes = body:gsub("config%.document_path = document_path", "")
    TestRunner:assertEqual(writes, 1, "and nowhere else")
end)

-- ── A general or a library chat's window, then a saved chat reopened (B1022) ──
-- What a reopened chat's window is handed, and what its replies go out with:
-- the real continueChat on a record of each kind, on the shared table as a
-- window before it left it. Returns the window's configuration and its text.
local function reopened(shared, path, chat)
    local viewer_module = "koassistant.ui.chatgptviewer"
    local had, spec = package.loaded[viewer_module], nil
    package.loaded[viewer_module] = {
        startsOnReply = function() return false end,
        new = function(_class, s)
            spec = s
            return s
        end,
    }
    local AskGPT = {}
    chunkIn("local AskGPT = ...\n" .. methodSource(read("main.lua"), "_scrubContextFeatures"),
        "_scrubContextFeatures", setmetatable({}, { __index = _G }))(AskGPT)
    local manager = { getChatById = function() return chat end, setLastOpenedChat = function() end }
    local ok, err = pcall(withChatHistoryDialog, function(CHD)
        CHD:continueChat({ koassistant = AskGPT }, path, chat, manager, shared)
    end)
    package.loaded[viewer_module] = had
    TestRunner:assertTrue(ok and spec ~= nil, "the chat's window opens: " .. tostring(err))
    return spec.configuration, spec.text
end

local function record(more)
    local chat = { id = "c1", model = "a-model", provider = "anthropic", messages = {
        { role = "user", content = "Who keeps the lamp?" }, { role = "assistant", content = "Mara." } } }
    for k, v in pairs(more or {}) do chat[k] = v end
    return chat
end

-- The line about spoilers a reply goes out with, no book being open: the
-- chat's own book's protection and saved place
local function spoilerLineOf(cfg)
    local Docs = require("koassistant.storage.doc_settings")
    local saved = Docs.resolve
    Docs.resolve = function(path)
        TestRunner:assertEqual(path, OTHER_BOOK, "the chat's own book is read")
        return { readSetting = function(_self, key)
            if key == "percent_finished" then return 0.64 end
            return nil
        end }
    end
    local ok, line = pcall(require("koassistant.tools.book_tool_runner")._liveSpoilerLine, cfg, nil)
    Docs.resolve = saved
    TestRunner:assertTrue(ok, tostring(line))
    return line
end

TestRunner:test("a chat reopened from the history is about its own book, whatever window was open before it", function()
    local book_chat = record({ book_title = "The Salt Stair", book_author = "Ivo Venn",
        original_highlighted_text = "the lamp room" })
    for what, left in pairs({
        ["a general chat"] = { is_general_context = true },
        ["a library chat"] = { is_library_context = true, books_info = { { title = "Third" } } },
        ["another book's action"] = { is_book_context = true, book_context = "Third",
            book_metadata = { title = "Third", file = "/books/Third.epub" } },
        ["a word looked up, with a yes for one run"] = { dictionary_context = "the sentence around it",
            selection_data = { text = "a word" }, _data_once = { book = OTHER_BOOK, kinds = { book_text = true } } },
    }) do
        local shared = { provider = "anthropic", features = { spoiler_free_chat = true } }
        for k, v in pairs(left) do shared.features[k] = v end
        local cfg, text = reopened(shared, OTHER_BOOK, book_chat)
        local f = cfg.features
        TestRunner:assertEqual(tostring(f.is_general_context) .. tostring(f.is_library_context) .. tostring(f.is_book_context),
            "nilnilnil", "after " .. what .. ": it takes over no mark")
        TestRunner:assertEqual(f.book_metadata.file .. "," .. f.book_metadata.title .. "," .. f.book_metadata.author,
            OTHER_BOOK .. ",The Salt Stair,Ivo Venn", "after " .. what .. ": it names its own book")
        for _i, k in ipairs({ "books_info", "book_context", "dictionary_context", "selection_data", "_data_once" }) do
            TestRunner:assertEqual(f[k], nil, "after " .. what .. ": without the other's " .. k)
        end
        for k, v in pairs(left) do TestRunner:assertEqual(shared.features[k], v, "the shared table keeps its " .. k) end
        -- the fault: its replies went out without this line
        local line = spoilerLineOf(cfg)
        TestRunner:assertTrue(type(line) == "string" and line:find("64%", 1, true) ~= nil,
            "after " .. what .. ": a reply still asks for no spoilers past the reader's place: " .. tostring(line))
        TestRunner:assertTrue(text:find('Highlighted text: "the lamp room"', 1, true) ~= nil,
            "after " .. what .. ": its passage stands over the chat as its own: " .. text:sub(1, 80))
    end
end)

TestRunner:test("a general and a library chat reopened from the history say what they are", function()
    -- a fresh start, and after a run about a book
    for _i, left in ipairs({ {}, { is_book_context = true, book_metadata = { title = "Third", file = "/books/Third.epub" } } }) do
        local shared = { provider = "anthropic", features = { spoiler_free_chat = true } }
        for k, v in pairs(left) do shared.features[k] = v end
        local general = reopened(shared, "__GENERAL_CHATS__", record())
        TestRunner:assertEqual(tostring(general.features.is_general_context) .. "," .. tostring(general.features.is_library_context),
            "true,nil", "a general chat")
        TestRunner:assertEqual(general.features.book_metadata, nil, "of no book")
        local books = { { title = "The Salt Stair" }, { title = "The Lantern Road" } }
        local library, text = reopened(shared, "__LIBRARY_CHATS__",
            record({ metadata = { books_info = books }, original_highlighted_text = "1. The Salt Stair" }))
        TestRunner:assertEqual(tostring(library.features.is_general_context) .. "," .. tostring(library.features.is_library_context),
            "nil,true", "a library chat")
        TestRunner:assertEqual(library.features.books_info, books, "with the books it was asked about (its copies and exports name them)")
        TestRunner:assertTrue(text:find("Selected books:", 1, true) ~= nil, "listed over the chat as they were at its start")
        TestRunner:assertEqual(spoilerLineOf(general), nil, "and no line about a book's spoilers")
        TestRunner:assertEqual(spoilerLineOf(library), nil, "nor in a library chat")
    end
end)

TestRunner:test("an artifact window names its own book, whatever the shared configuration names", function()
    local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
    -- what an older Continue, or any other writer, may have left
    local shared = { provider = "anthropic", document_path = OTHER_BOOK, features = { a_setting = 7 } }
    local own = ChatGPTViewer.ownBookConfiguration(shared, true, OPEN_BOOK)
    TestRunner:assertTrue(own ~= shared, "the window takes a copy")
    TestRunner:assertEqual(own.document_path, OPEN_BOOK, "that names the window's book")
    TestRunner:assertEqual(shared.document_path, OTHER_BOOK, "the shared table is not written")
    TestRunner:assertTrue(own.features == shared.features, "settings are still read live (features is the same table)")
    TestRunner:assertTrue(ChatGPTViewer.ownBookConfiguration(shared, false, OPEN_BOOK) == shared, "a chat window keeps its configuration")
    TestRunner:assertTrue(ChatGPTViewer.ownBookConfiguration(shared, true, nil) == shared, "a window without a book of its own too")
    local same = { document_path = OPEN_BOOK, features = {} }
    TestRunner:assertTrue(ChatGPTViewer.ownBookConfiguration(same, true, OPEN_BOOK) == same, "no copy when the book already matches")
    -- the window's selection tools read the configuration: Add to Notebook
    local viewer = setmetatable({ configuration = own, simple_view = true, _artifact_file = OPEN_BOOK },
        { __index = ChatGPTViewer })
    local appended
    local saved = ChatGPTViewer.appendSnippetToNotebook
    ChatGPTViewer.appendSnippetToNotebook = function(path) appended = path end
    local ok, err = pcall(ChatGPTViewer.appendSelectionToNotebook, viewer, "a line")
    ChatGPTViewer.appendSnippetToNotebook = saved
    TestRunner:assertTrue(ok, tostring(err))
    TestRunner:assertEqual(appended, OPEN_BOOK, "Add to Notebook writes into the window's own book's notebook")
    -- and the window is built that way
    local src = read("koassistant/ui/chatgptviewer.lua")
    local a = src:find("\nfunction ChatGPTViewer:init()", 1, true)
    TestRunner:assertTrue(src:find("self.configuration = ChatGPTViewer.ownBookConfiguration(self.configuration, self.simple_view, self._artifact_file)",
        a, true) ~= nil, "init takes the copy before anything reads the configuration")
end)

-- ── A Send whose Scope pick went past the position, then another chat ───────
TestRunner:test("the Send's consent to read past the position rides its own copy and leaves the shared table", function()
    local dialogs = read("koassistant/ui/dialogs.lua")
    local a = dialogs:find("                    do\n                        -- ALWAYS rebind `configuration` to a private per-Send copy", 1, true)
    local b = a and dialogs:find("                    -- Set spoiler-free flag for system prompt injection", a, true)
    TestRunner:assertTrue(a ~= nil and b ~= nil, "the Send's copy block is where it was")
    local send_copy = assert(loadChunk("return function(configuration, history, send_rv)\n"
        .. dialogs:sub(a, b - 1) .. "\nreturn configuration\nend", "send_copy"))()
    -- the Send wrote the consent on the dialog's configuration (the shared
    -- table for the dialogs main.lua opens with it) just before this block
    local shared = { provider = "anthropic", features = { spoiler_free_chat = true, _spoiler_scope_consent = true } }
    local copy = send_copy(shared, { conversation_id = "c1" }, nil)
    TestRunner:assertTrue(copy ~= shared and copy.features ~= shared.features, "the Send runs on a copy")
    TestRunner:assertEqual(copy.features._spoiler_scope_consent, true, "which carries the consent to its own request")
    TestRunner:assertEqual(shared.features._spoiler_scope_consent, nil, "the shared table no longer holds it for the next chat")
    -- what a leftover did: the next protected send got no spoiler line
    local BTR = require("koassistant.tools.book_tool_runner")
    local function cfg(extra)
        local f = { _spoiler_live = true, spoiler_free_chat = true, enable_basic_stats = true }
        for k, v in pairs(extra or {}) do f[k] = v end
        return { provider = "anthropic", features = f }
    end
    local ok1, line = pcall(BTR._liveSpoilerLine, cfg(), nil)
    TestRunner:assertTrue(ok1 and type(line) == "string" and #line > 0, "a protected chat's send carries the line")
    local ok2, none = pcall(BTR._liveSpoilerLine, cfg({ _spoiler_scope_consent = true }), nil)
    TestRunner:assertTrue(ok2 and none == nil, "and a consent stands it down (the reason a leftover matters)")
end)

-- ── A dialog's action, then a file-browser action on another book ───────────
TestRunner:test("a file-browser action runs on a scrubbed copy about its own book", function()
    local main = read("main.lua")
    -- what the last dialog left: its Spoiler chip value (off, on a finished
    -- book), a consent, a dictionary context, a run allowance
    local shared = { provider = "anthropic", features = {
        spoiler_free_chat = true,
        _spoiler_free_active = false,
        _spoiler_scope_consent = true,
        dictionary_context = "the sentence around a word looked up earlier",
        _data_once = { book = OPEN_BOOK, kinds = { book_text = true } },
        is_library_context = true,
    } }
    local AskGPT, got = {}, nil
    local env = setmetatable({
        configuration = shared,
        buildBookMetadata = function(t, a, f) return { title = t, author = a, file = f } end,
        bookContextString = function(bm) return bm.title end,
        getRawDocProps = function() return nil end,
        -- the network comes up later: another entry has rewritten the shared
        -- table's book in between
        NetworkMgr = { runWhenConnected = function(_s, f)
            shared.features.book_metadata = { title = "Third", file = "/books/Third.epub" }
            shared.features.book_context = "Third"
            f()
        end },
        Dialogs = { executeDirectAction = function(_ui, _action, _text, config) got = config end },
        Notification = { new = function() return {} end },
        UIManager = { show = function() end },
    }, { __index = _G })
    for _i, name in ipairs({ "_scrubContextFeatures", "_asBookRunFor", "_whenOnlineFor", "executeFileBrowserAction" }) do
        chunkIn("local AskGPT = ...\n" .. methodSource(main, name), name, env)(AskGPT)
    end
    local plugin = setmetatable({
        ui = nil,
        ensureInitialized = function() end, updateConfigFromSettings = function() end,
        _doorRefuses = function() return false end,
        action_service = { getAction = function(_s, _ctx, id) return { id = id, context = "book" } end },
    }, { __index = AskGPT })
    plugin:executeFileBrowserAction(OTHER_BOOK, "Other", "Someone", {}, "book_info")
    TestRunner:assertTrue(got ~= nil and got ~= shared and got.features ~= shared.features, "the run is on a copy")
    TestRunner:assertEqual(got.features._spoiler_free_active, nil, "without the last chat's Spoiler chip value")
    TestRunner:assertEqual(got.features._spoiler_scope_consent, nil, "without its consent to read past the position")
    TestRunner:assertEqual(got.features.dictionary_context, nil, "without its dictionary context")
    TestRunner:assertEqual(got.features._data_once, nil, "without its run allowance")
    TestRunner:assertEqual(got.features.is_library_context, nil, "without a library mark")
    TestRunner:assertEqual(got.features.is_book_context, true, "a book run")
    TestRunner:assertEqual(got.features.book_metadata.file, OTHER_BOOK,
        "about the row's own book, even when the shared table was rewritten while the network came up")
    TestRunner:assertEqual(got.features.spoiler_free_chat, true, "settings ride the copy")
    -- the book's own protection decides again
    local BookSettings = require("koassistant.books.book_settings")
    local protected_book = { readSetting = function(_s, k) if k == BookSettings.KEY_SPOILER_FREE then return true end end }
    local posture = BookSettings.resolveSpoilerPosture(protected_book, got.features, { session = got.features._spoiler_free_active })
    TestRunner:assertEqual(posture.protected, true, "a protected book runs protected")
    -- the closed book's Regenerate makes the same kind of copy
    local _s, uses = main:gsub("_asBookRunFor%(config_copy%.features, own_metadata, ", "")
    TestRunner:assertEqual(uses, 2, "both closed-book copies (the file-browser action, Regenerate) go through _asBookRunFor")
end)

-- ── An X-Ray entry's chat or wiki beside another open book ──────────────────
TestRunner:test("an X-Ray entry's chat or wiki reads the entry's book's settings, not the open book's", function()
    local dialogs = read("koassistant/ui/dialogs.lua")
    local perBookFile = perBookFileOf(dialogs)
    local ui = { document = { file = OPEN_BOOK } }
    local entry_chat = { features = { book_metadata = { file = OTHER_BOOK }, _xray_entry_book = OTHER_BOOK } }
    TestRunner:assertEqual(perBookFile("highlight", ui, entry_chat), OTHER_BOOK,
        "a chat about another book's X-Ray entry takes that book")
    TestRunner:assertEqual(perBookFile("highlight", nil, entry_chat), OTHER_BOOK, "with no book open too")
    -- a real highlight is the open book's, whatever identity an earlier entry left
    local highlight = { features = { book_metadata = { file = OTHER_BOOK } } }
    TestRunner:assertEqual(perBookFile("highlight", ui, highlight), OPEN_BOOK, "a highlight in the open book stays the open book's")
    TestRunner:assertEqual(perBookFile("general", ui, highlight), nil, "a general request has no book")
    TestRunner:assertEqual(perBookFile("book", ui, highlight), OTHER_BOOK, "a book request takes its named book")
    -- both entries name the entry's book on their own copies, and the scrub knows the key
    local browser = read("koassistant/xray/xray_browser.lua")
    TestRunner:assertTrue(browser:find("config.features._xray_entry_book = self.metadata.book_file or nil", 1, true) ~= nil,
        "the entry's chat names its book")
    TestRunner:assertTrue(browser:find("config.features._xray_entry_book = file", 1, true) ~= nil, "the AI Wiki run too")
    local main = read("main.lua")
    local AskGPT = {}
    assert(loadChunk("local AskGPT = ...\n" .. methodSource(main, "_scrubContextFeatures"), "scrub"))(AskGPT)
    local features = { _xray_entry_book = OTHER_BOOK }
    AskGPT:_scrubContextFeatures(features)
    TestRunner:assertEqual(features._xray_entry_book, nil, "an entry that scrubs drops the key")
end)

-- ── Text selected in a window of one book, beside another open book ─────────
-- The selection menu's runs (Translate, the quick actions) named no book, so
-- the request took the open book's settings and saved its chat there; with no
-- book open the chat was saved nowhere (B829). The run's configuration now
-- names the window's book, or says "no book" for a general chat's window.
TestRunner:test("a run from a window's selection menu reads and saves for the window's book, not the open one (B829)", function()
    local BookSettings = require("koassistant.books.book_settings")
    local ui = { document = { file = OPEN_BOOK } }
    -- THE read of the run's book
    TestRunner:assertEqual(BookSettings.highlightRunBook({ _xray_entry_book = OTHER_BOOK }, ui), OTHER_BOOK)
    TestRunner:assertEqual(BookSettings.highlightRunBook({ _xray_entry_book = OTHER_BOOK }, nil), OTHER_BOOK, "with no book open")
    TestRunner:assertEqual(BookSettings.highlightRunBook({ _xray_entry_book = false }, ui), nil,
        "a general chat's window: no book, whatever is open")
    TestRunner:assertEqual(BookSettings.highlightRunBook({}, ui), OPEN_BOOK, "a highlight is the open book's")
    TestRunner:assertEqual(BookSettings.highlightRunBook(nil, nil), nil)

    -- the request's per-book settings
    local dialogs = read("koassistant/ui/dialogs.lua")
    local perBookFile = perBookFileOf(dialogs)
    TestRunner:assertEqual(perBookFile("highlight", ui, { features = { _xray_entry_book = OTHER_BOOK } }), OTHER_BOOK,
        "the window's book's domain, languages and Background")
    TestRunner:assertEqual(perBookFile("highlight", ui, { features = { _xray_entry_book = false } }), nil,
        "none of the open book's for a general chat's window")

    -- the run's book and its chat's store (executeDirectAction's own block)
    local c = assert(dialogs:find("    local forced_path = opts and opts.document_path\n", 1, true))
    local d = assert(dialogs:find("forced_path = target end\n    end\n", c, true))
    local owner = assert(loadChunk("return function(opts, ui, configuration)\n"
        .. dialogs:sub(c, d + #"forced_path = target end\n    end\n" - 1)
        .. "\nreturn forced_path, no_book_store\nend", "forced_path"))()
    local forced, store = owner(nil, ui, { features = { _xray_entry_book = OTHER_BOOK } })
    TestRunner:assertEqual(forced, OTHER_BOOK, "the chat is saved under the window's book")
    TestRunner:assertEqual(store, nil)
    forced, store = owner(nil, ui, { document_path = "__GENERAL_CHATS__", features = { _xray_entry_book = false } })
    TestRunner:assertEqual(forced, nil, "no book")
    TestRunner:assertEqual(store, "__GENERAL_CHATS__", "the general chats")
    forced, store = owner(nil, ui, { document_path = "__LIBRARY_CHATS__", features = { _xray_entry_book = false } })
    TestRunner:assertEqual(store, "__LIBRARY_CHATS__")
    forced, store = owner(nil, ui, { features = { _xray_entry_book = false,
        is_book_context = true, book_metadata = { file = OTHER_BOOK } } })
    TestRunner:assertEqual(forced, nil, "no book stays no book")
    TestRunner:assertEqual(store, "__GENERAL_CHATS__")
    forced, store = owner({ document_path = "/books/third.epub" }, ui, { features = { _xray_entry_book = OTHER_BOOK } })
    TestRunner:assertEqual(forced, "/books/third.epub", "a caller's explicit book still wins")
    forced, store = owner(nil, ui, { features = {} })
    TestRunner:assertEqual(forced, nil, "nothing named: the open book, as before")
    TestRunner:assertEqual(store, nil)
    -- the open document's identity is not read for a run of no book's, and
    -- the answer's window and saved chat are that store's
    TestRunner:assertTrue(dialogs:find("if not no_book_store and ui and ui.document and (not forced_path or ui.document.file == forced_path) then",
        1, true) ~= nil)
    -- (with what was on screen when it was started, where that is not its own book)
    TestRunner:assertTrue(dialogs:find("document_path or no_book_store, plugin, book_metadata, launched_from, ui)", 1, true) ~= nil)
    local starts = assert(dialogs:find('\n    local launched_from = require("koassistant.ui.window_chat").launchContext(document_path)\n', 1, true))
    TestRunner:assertTrue(starts < assert(dialogs:find("\n    local function onComplete(history, temp_config_or_error)", starts, true)),
        "read as the run starts, not when its answer arrives (another book may be open by then)")

    -- who translates and the Quick default ask the same book
    local _n, reads = dialogs:gsub("%.highlightRunBook%(", "")
    TestRunner:assertEqual(reads, 6, "the per-book settings, who translates (twice: the dispatch and the direct run), the book a window's text is judged for (twice: the note, and the dictionary's context cut from a window's text, B846), the book whose text a run with no source pick reads (B935)")
    -- (whether a tap opens the scope and source popup, B974, and whether a part of the
    -- text goes along, B1072, are one question: a passage of the open book)
    TestRunner:assertTrue(dialogs:find("picksSource(action) and BookSettings.passageOfOpenBook(features, ui)", 1, true) ~= nil)
    -- (the Quick default asks through BookSettings.quickDefaultSettings: the next test)
    -- the request config's block (Background, answer language, effort dials, the
    -- book's own web search value): a request that names its book, or none, never
    -- takes the open one. It asks the one function (B913; its cases in full:
    -- tests/unit/test_request_book.lua)
    TestRunner:assertTrue(dialogs:find("    local lang_file = BookSettings.requestBook(features, plugin and plugin.ui)\n    if lang_file then\n",
        1, true) ~= nil, "the request config's block names its book through BookSettings.requestBook")
    local langFile = function(features, plugin) return BookSettings.requestBook(features, plugin and plugin.ui) end
    local plugin = { ui = ui }
    TestRunner:assertEqual(langFile({ _xray_entry_book = OTHER_BOOK }, plugin), OTHER_BOOK,
        "the window's book's Background and answer language (an X-Ray entry's chat had the open book's)")
    TestRunner:assertEqual(langFile({ _xray_entry_book = false }, plugin), nil, "none for a general chat's window")
    TestRunner:assertEqual(langFile({}, plugin), OPEN_BOOK, "a highlight in the open book: the open book's, as before")
    TestRunner:assertEqual(langFile({ is_book_context = true, book_metadata = { file = OTHER_BOOK } }, plugin), OTHER_BOOK,
        "a book request: its named book, as before")
    TestRunner:assertEqual(langFile({ is_general_context = true }, plugin), nil, "a general request: none, as before")

    -- a word looked up from a window of another book: the dictionary popup's
    -- buttons and the bypass name that book on the run's own copy
    -- (through the one writer, which also knows a general chat's window; the
    -- owner is the lookup's mark or the nearest window under it that names
    -- one: tests/unit/test_dictionary_row.lua runs the bypass's half)
    local main = read("main.lua")
    TestRunner:assertTrue(main:find("applySelectionOwner(dict_config, owner)\n", 1, true) ~= nil)
    TestRunner:assertTrue(main:find("applySelectionOwner(dict_config, lookup_owner)\n", 1, true) ~= nil)
    TestRunner:assertTrue(main:find("local owner, owner_file = self:_lookupOwner(lookup_book, dict_popup)\n", 1, true) ~= nil,
        "the dictionary popup's buttons ask whose the popup is")
    -- and KOReader's dictionary window hands its menu the book the lookup
    -- came from, else the owner of the window it was opened from
    TestRunner:assertTrue(main:find("local doc_path = dql_self._koassistant_lookup_book\n"
        .. "          or ChatGPTViewer.ownerUnder(dql_self) or open_path\n", 1, true) ~= nil)
    -- KOReader's text viewer and its footnote popup ask the same
    TestRunner:assertTrue(main:find("local doc_path = ChatGPTViewer.ownerUnder(self) or open_path\n", 1, true) ~= nil)
    TestRunner:assertTrue(main:find("local doc_path = ChatGPTViewer.ownerUnder(popup) or open_path\n", 1, true) ~= nil)
end)

-- ── The Quick default of a run on another book's window ─────────────────────
-- Do A: Quick Answer On by Default set for the open book alone. Then B: a
-- quick action on words selected in a window of ANOTHER book (or of a general
-- chat). The direct tap's seed read the default from the request's named book
-- "or the open one", and a window's run names its book another way
-- (_xray_entry_book): the run took the open book's preset, while the same
-- tap's search decision read the window's book (B970). One function names the
-- book now, and the input window's chip asks it too.
TestRunner:test("the Quick default of a run is its own book's, never the open book's for another book's window (B970)", function()
    local BookSettings = require("koassistant.books.book_settings")
    local saved = package.loaded["koassistant.storage.doc_settings"]
    local settings_of = {}
    local function ds(path)
        settings_of[path] = settings_of[path] or { path = path }
        return settings_of[path]
    end
    package.loaded["koassistant.storage.doc_settings"] = {
        resolve = function(path) if path then return ds(path) end return nil end,
    }
    local open_ds = { path = "the open book's own instance" }
    local ui = { document = { file = OPEN_BOOK }, doc_settings = open_ds }
    local Q = BookSettings.quickDefaultSettings
    local ok, err = pcall(function()
        TestRunner:assertEqual(Q({}, ui), open_ds, "a passage of the open book")
        TestRunner:assertEqual(Q({ book_metadata = { file = OTHER_BOOK } }, ui), ds(OTHER_BOOK), "a request that names its book")
        TestRunner:assertEqual(Q({ is_book_context = true, book_metadata = { file = OTHER_BOOK } }, nil), ds(OTHER_BOOK),
            "with no book open")
        TestRunner:assertEqual(Q({ _xray_entry_book = OTHER_BOOK }, ui), ds(OTHER_BOOK),
            "words selected in another book's window: that book, not the open one")
        TestRunner:assertEqual(Q({ _xray_entry_book = false }, ui), nil,
            "a general chat's window: no book, so the global value alone")
        TestRunner:assertEqual(Q({ _xray_entry_book = OPEN_BOOK }, ui), ds(OPEN_BOOK), "a window of the open book")
        TestRunner:assertEqual(Q({ is_general_context = true }, ui), nil, "a general request beside an open book")
        TestRunner:assertEqual(Q({ is_library_context = true, book_metadata = { file = OTHER_BOOK } }, ui), nil,
            "a library request")
        TestRunner:assertEqual(Q(nil, nil), nil)
    end)
    package.loaded["koassistant.storage.doc_settings"] = saved
    if not ok then error(err, 0) end

    -- every reader of the default in the dialogs asks that function: the
    -- input window's chip (at open, and after its editor) and the direct tap's
    -- seed, which decides what the tap searches too (B1012)
    local dialogs = read("koassistant/ui/dialogs.lua")
    local _a, asks = dialogs:gsub("%.quickDefaultSettings%(", "")
    local _b, resolves = dialogs:gsub("%.resolveQuickAnswerDefault%(", "")
    TestRunner:assertEqual(asks, 3, "three readers ask the one function")
    TestRunner:assertEqual(resolves, 3, "and no reader resolves the default with a book rule of its own")
    local seed = dialogs:find("and BookSettings.resolveQuickAnswerDefault(BookSettings.quickDefaultSettings(f, ui), f) then", 1, true)
    TestRunner:assertTrue(seed ~= nil, "the direct tap's seed")
end)

-- ── Words of another book's window, or of a general chat's, beside an open book ──
-- A quick action on words selected in a chat about ANOTHER book, run with the
-- reader on screen, was read from the open book: the extractor adds the
-- reading position of the document it is given to every request, and the
-- protection line told the model "the reader is at N% of this book" with the
-- open book's place; a general chat's window got that line too (B874, found
-- 2026-12-08 in the requests of the real-app run). And an action named no
-- book where a typed question from the same window did (B861).
TestRunner:test("a run on words of another book's window, or of no book's, takes nothing of the open book: its place, its name (B874, B861)", function()
    local dialogs = read("koassistant/ui/dialogs.lua")
    local ui = { document = { file = OPEN_BOOK } }

    -- 1. what the request is read from: the run's own book's files, never the
    -- open document (the dispatch's own lines)
    local a = assert(dialogs:find("    local cfg_metadata = config.features and config.features.book_metadata\n", 1, true))
    local b = assert(dialogs:find("        is_file_browser_target = true\n    end\n", a, true))
    local target = assert(loadChunk("return function(context, ui, config, per_book_file)\n"
        .. dialogs:sub(a, b + #"        is_file_browser_target = true\n    end\n" - 1)
        .. "\nreturn fb_document_path, is_file_browser_target and true or false\nend", "target"))()
    local file, elsewhere = target("highlight", ui, { features = {} }, OPEN_BOOK)
    TestRunner:assertEqual(elsewhere, false, "a passage of the open book: the live document, as before")
    file, elsewhere = target("highlight", ui, { features = { _xray_entry_book = OPEN_BOOK } }, OPEN_BOOK)
    TestRunner:assertEqual(elsewhere, false, "a window of the open book: the live document")
    file, elsewhere = target("highlight", ui, { features = { _xray_entry_book = OTHER_BOOK } }, OTHER_BOOK)
    TestRunner:assertEqual(file, OTHER_BOOK, "another book's window: that book's own files")
    TestRunner:assertEqual(elsewhere, true, "and nothing of the open document")
    file, elsewhere = target("highlight", ui, { features = { _xray_entry_book = false } }, nil)
    TestRunner:assertEqual(file, nil, "a general chat's window: no book is read")
    TestRunner:assertEqual(elsewhere, true, "the open document least of all")
    file, elsewhere = target("highlight", nil, { features = { _xray_entry_book = OTHER_BOOK } }, OTHER_BOOK)
    TestRunner:assertEqual(file, OTHER_BOOK, "with no book open: the same")
    TestRunner:assertEqual(elsewhere, true)
    file, elsewhere = target("book", ui, { features = { book_metadata = { file = OTHER_BOOK } } }, OTHER_BOOK)
    TestRunner:assertEqual(file, OTHER_BOOK, "a book action on another book: as before")
    TestRunner:assertEqual(elsewhere, true)
    file, elsewhere = target("book", ui, { features = { _xray_entry_book = OTHER_BOOK } }, OPEN_BOOK)
    TestRunner:assertEqual(elsewhere, false, "the key is a highlight-shaped request's alone")
    -- the open document's place is the fallback only for a run read from it
    TestRunner:assertTrue(dialogs:find("or (ui and ui.document and not is_file_browser_target\n"
        .. '                        and require("koassistant.request.context_extractor")', 1, true) ~= nil,
        "the protection's own read of the position goes by the same target")
    TestRunner:assertTrue(dialogs:find('and not (context == "highlight" and config.features and config.features._xray_entry_book == false) then',
        1, true) ~= nil, "a run of no book has no protection to apply")

    -- 2. who may get the protection line at all (the request config's own lines)
    local c = assert(dialogs:find("        local spoiler_excluded = features._spoiler_exclude == true\n", 1, true))
    local d = assert(dialogs:find("            features._spoiler_live = true\n        end\n", c, true))
    local eligible = assert(loadChunk("return function(features, action)\n"
        .. dialogs:sub(c, d + #"            features._spoiler_live = true\n        end\n" - 1)
        .. "\nreturn features._spoiler_live\nend", "eligible"))()
    TestRunner:assertEqual(eligible({}, { id = "explain" }), true, "a passage of the open book")
    TestRunner:assertEqual(eligible({ _xray_entry_book = OTHER_BOOK }, { id = "explain" }), true, "another book's window: that book's")
    TestRunner:assertEqual(eligible({ _xray_entry_book = false }, { id = "explain" }), nil, "a general chat's window: none")
    TestRunner:assertEqual(eligible({ is_general_context = true }, nil), nil, "a general chat, as before")
    TestRunner:assertEqual(eligible({}, { id = "translate", skip_spoiler = true }), nil, "an action that skips it, as before")

    -- 3. the line itself, at every send: the run's own book's protection and saved place
    local BTR = require("koassistant.tools.book_tool_runner")
    local saved_extractor = package.loaded["koassistant.request.context_extractor"]
    local saved_resolve = require("koassistant.storage.doc_settings").resolve
    package.loaded["koassistant.request.context_extractor"] = {
        new = function() return { getReadingProgress = function() return { formatted = "12%" } end } end,
    }
    local other_place = 0.64
    require("koassistant.storage.doc_settings").resolve = function(path)
        TestRunner:assertEqual(path, OTHER_BOOK, "the book that is read is the run's own")
        return { readSetting = function(_self, key)
            if key == "percent_finished" then return other_place end
            return nil
        end }
    end
    local open_ui = { document = { file = OPEN_BOOK }, doc_settings = { readSetting = function() return nil end } }
    local function line(features)
        features._spoiler_live = true
        return BTR._liveSpoilerLine({ features = features, provider = "anthropic" }, open_ui)
    end
    local ok, err = pcall(function()
        local own = line({})
        TestRunner:assertTrue(type(own) == "string" and own:find("12%", 1, true) ~= nil, "the open book's passage: its live place")
        local same = line({ _xray_entry_book = OPEN_BOOK })
        TestRunner:assertTrue(type(same) == "string" and same:find("12%", 1, true) ~= nil, "a window of the open book: the same")
        local other = line({ _xray_entry_book = OTHER_BOOK })
        TestRunner:assertTrue(type(other) == "string", "another book's window is protected by that book's own setting")
        TestRunner:assertTrue(other:find("64%", 1, true) ~= nil, "with that book's saved place: " .. other:sub(1, 80))
        TestRunner:assertTrue(other:find("12%", 1, true) == nil, "never the open book's")
        other_place = nil
        local unread = line({ _xray_entry_book = OTHER_BOOK })
        TestRunner:assertEqual(unread, require("koassistant.prompts.templates").SPOILER_FREE_NUDGE_NO_PROGRESS,
            "a book with no saved place: the line that names none")
        TestRunner:assertEqual(line({ _xray_entry_book = false }), nil, "a general chat's window: no line at all")
    end)
    package.loaded["koassistant.request.context_extractor"] = saved_extractor
    require("koassistant.storage.doc_settings").resolve = saved_resolve
    TestRunner:assertTrue(ok, tostring(err))

    -- 4. the book's name: an action on words of a window that has a book names
    -- it, from the run's own book's identity (the dispatch's own lines)
    local e = assert(dialogs:find("        local window_book = non_document_selection and should_include_book\n", 1, true))
    local f = assert(dialogs:find("            message_data.book_author = book_metadata.author\n        end\n", e, true))
    local named = assert(loadChunk("return function(non_document_selection, should_include_book, window_chat, per_book_file, book_metadata)\n"
        .. "local message_data = {}\n"
        .. dialogs:sub(e, f + #"            message_data.book_author = book_metadata.author\n        end\n" - 1)
        .. "\nreturn message_data\nend", "named"))()
    local meta = { title = "The Other Book", author = "Its Author" }
    local got = named(true, true, { kind = "chat" }, OTHER_BOOK, meta)
    TestRunner:assertEqual(got.book_title, "The Other Book", "the window's book, by the identity the run was handed")
    TestRunner:assertEqual(got.book_author, "Its Author")
    TestRunner:assertEqual(named(true, true, { kind = "chat" }, nil, meta).book_title, nil, "a window of no book names none")
    TestRunner:assertEqual(named(true, false, { kind = "chat" }, OTHER_BOOK, meta).book_title, nil,
        "an action that names no book in the book (Translate, a dictionary action) names none in a window")
    TestRunner:assertEqual(named(true, true, nil, OTHER_BOOK, meta).book_title, nil,
        "words that are no window's selection: as before (the open book's identity is not theirs)")
    TestRunner:assertEqual(named(true, true, { kind = "chat" }, OTHER_BOOK, nil).book_title, nil, "no identity handed over: none invented")
    TestRunner:assertEqual(named(false, true, { kind = "chat" }, OPEN_BOOK, meta).book_title, nil,
        "a passage of the book goes the book's own way, below")
    got = named(true, true, { kind = "footnote" }, OPEN_BOOK, { title = "notes file", author = "", title_from_filename = true })
    TestRunner:assertEqual(got.book_title_from_filename, true, "a file name standing in for a title is said to be one")
    -- and ui.doc_props, the OPEN book's, is not read for it
    TestRunner:assertTrue(dialogs:sub(e, f):find("doc_props", 1, true) == nil)
    TestRunner:assertTrue(dialogs:find("        if should_include_book and not non_document_selection then\n", f, true) ~= nil,
        "every other selection outside the page still takes no book's identity")
end)

-- ── A model picked in a chat window, then anything else ─────────────────────
-- A typed chat with nothing picked at Send runs on the module's shared
-- configuration. The gear's model row writes the chat's pick: on the shared
-- table it would send the next request of anything to that model, and the
-- next entry point would clear it under the chat (B806).
TestRunner:test("a model picked in a chat window's gear is on the chat's own config, never the shared one", function()
    local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
    local Dialogs = require("koassistant.ui.dialogs")
    local ModelSwitch = require("koassistant.ui.model_switch")
    local shared = { provider = "anthropic", model = "mine", features = { is_general_context = true },
        provider_settings = { anthropic = { model = "mine" } }, api_params = {} }
    local plugin = {
        settings = { readSetting = function() return {} end },
        getCurrentProvider = function() return "anthropic" end,
        getCurrentModel = function() return "mine" end,
        onKOAssistantAISettings = function() end,
    }
    local viewer = setmetatable({
        configuration = shared, _plugin = plugin, onAskQuestion = function() end,
        isMachineTranslation = function() return false end,
    }, { __index = ChatGPTViewer })
    TestRunner:assertTrue(viewer:hasReplyModel(), "a chat window with a Reply button")
    local saved_show = ModelSwitch.show
    local list
    ModelSwitch.show = function(_plugin, _on_switched, opts) list = opts end
    local saved_notification = package.loaded["ui/widget/notification"]
    package.loaded["ui/widget/notification"] = { new = function(_self, o) return o end }
    local rows = viewer:chatGearRows(function() end)
    rows[1][1].callback()
    list.pick("openai", "picked")
    ModelSwitch.show = saved_show
    package.loaded["ui/widget/notification"] = saved_notification
    TestRunner:assertTrue(viewer.configuration ~= shared, "the window now holds a config of its own")
    TestRunner:assertEqual(viewer.configuration.features._session_model.model, "picked", "with the pick on it")
    TestRunner:assertEqual(shared.features._session_model, nil, "the shared table holds no pick")
    TestRunner:assertEqual(shared.model, "mine", "and its model is the reader's")
    local provider, model = Dialogs.replyTarget(viewer.configuration, plugin)
    TestRunner:assertEqual(tostring(provider) .. "/" .. tostring(model), "openai/picked", "the next reply goes to the pick")
    provider, model = Dialogs.replyTarget(shared, plugin)
    TestRunner:assertEqual(tostring(provider) .. "/" .. tostring(model), "anthropic/mine", "anything else goes where it went")
    -- a second pick stays on the same private config
    local held = viewer.configuration
    TestRunner:assertTrue(Dialogs.privateChatConfig(viewer) == held, "a private config is not copied again")
end)

-- The list's second tab, Global, and its row Follow global: the reader's model
-- is the settings' (switched for good), and what the chat holds is a mark on
-- its OWN config that says "follow", never anything on the shared table.
TestRunner:test("Global in a chat's gear switches the reader's model; the chat follows through a mark on its own config", function()
    local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
    local Dialogs = require("koassistant.ui.dialogs")
    local ModelSwitch = require("koassistant.ui.model_switch")
    local mine = { provider = "anthropic", model = "mine" }
    local switched = {}
    local plugin = {
        settings = { readSetting = function() return require("plain_words")() end },
        getCurrentProvider = function() return mine.provider end,
        getCurrentModel = function() return mine.model end,
        switchModel = function(_self, provider, model)
            switched[#switched + 1] = provider .. "/" .. model
            mine.provider, mine.model = provider, model
        end,
        onKOAssistantAISettings = function() end,
    }
    local function window(config)
        return setmetatable({
            configuration = config, _plugin = plugin, onAskQuestion = function() end,
            isMachineTranslation = function() return false end,
        }, { __index = ChatGPTViewer })
    end
    local saved_show = ModelSwitch.show
    local list
    ModelSwitch.show = function(_plugin, _on_switched, opts) list = opts end
    local saved_notification = package.loaded["ui/widget/notification"]
    package.loaded["ui/widget/notification"] = { new = function(_self, o) return o end }

    -- a typed chat on the shared configuration
    local shared = { provider = "anthropic", model = "mine", features = { is_general_context = true },
        provider_settings = { anthropic = { model = "mine" } }, api_params = {} }
    local viewer = window(shared)
    local rows = viewer:chatGearRows(function() end)
    TestRunner:assertEqual(rows[1][1].text, "Model: mine", "a chat on the reader's model: no mark of its own")
    rows[1][1].callback()
    TestRunner:assertEqual(list.lead[1].text, "● Follow global (mine)", "it follows")
    list.tabs[2].callback()
    list.pick("openai", "new-mine")
    TestRunner:assertEqual(table.concat(switched, " "), "openai/new-mine", "the reader's model is switched for good")
    TestRunner:assertTrue(viewer.configuration ~= shared, "the window holds a config of its own")
    TestRunner:assertTrue(viewer.configuration.features._session_model.follow == true, "with the mark that says follow")
    TestRunner:assertEqual(shared.features._session_model, nil, "the shared table holds no mark")
    local provider, model = Dialogs.replyTarget(viewer.configuration, plugin)
    TestRunner:assertEqual(tostring(provider) .. "/" .. tostring(model), "openai/new-mine", "the chat's next reply goes to the reader's new model")

    -- a chat started on a model of its own (an action's): Follow global brings it to the reader's
    local baked = { provider = "groq", model = "fast", features = {},
        provider_settings = { groq = { model = "fast" } }, api_params = {} }
    local second = window(baked)
    rows = second:chatGearRows(function() end)
    TestRunner:assertEqual(rows[1][1].text, "Model: fast (this chat)", "a chat on another model than the reader's says so")
    rows[1][1].callback()
    TestRunner:assertEqual(list.lead[1].text, "○ Follow global (new-mine)", "Follow global is offered, unmarked")
    TestRunner:assertEqual(list.current.provider .. "/" .. list.current.model, "groq/fast", "its own model is the marked one")
    list.lead[1].callback()
    TestRunner:assertTrue(second.configuration.features._session_model.follow == true, "told to follow, on its own config")
    TestRunner:assertEqual(baked.features._session_model, nil, "the config it was started with holds no mark")
    provider, model = Dialogs.replyTarget(second.configuration, plugin)
    TestRunner:assertEqual(tostring(provider) .. "/" .. tostring(model), "openai/new-mine", "its next reply goes to the reader's model")
    TestRunner:assertEqual(#switched, 1, "Follow global switches nothing of the reader's")
    rows = second:chatGearRows(function() end)
    TestRunner:assertEqual(rows[1][1].text, "Model: new-mine", "and the row has no mark of its own again")

    ModelSwitch.show = saved_show
    package.loaded["ui/widget/notification"] = saved_notification
end)

TestRunner:test("windows without a Reply button get no model row: Quick Settings alone", function()
    local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
    local plugin = {
        settings = { readSetting = function() return {} end },
        getCurrentProvider = function() return "anthropic" end,
        getCurrentModel = function() return "mine" end,
        onKOAssistantAISettings = function() end,
    }
    local function window(fields)
        fields.configuration = fields.configuration or { features = {} }
        fields._plugin = plugin
        fields.onAskQuestion = function() end
        if fields.isMachineTranslation == nil then fields.isMachineTranslation = function() return false end end
        return setmetatable(fields, { __index = ChatGPTViewer })
    end
    for _i, case in ipairs({
        { name = "a saved result", w = window({ simple_view = true }) },
        { name = "a dictionary window", w = window({ minimal_buttons = true }) },
        { name = "a translate window", w = window({ translate_view = true }) },
        { name = "a translation no model wrote", w = window({ isMachineTranslation = function() return true end }) },
    }) do
        TestRunner:assertTrue(not case.w:hasReplyModel(), case.name .. ": no reply model")
        local rows = case.w:chatGearRows(function() end)
        TestRunner:assertEqual(#rows, 1, case.name .. ": one row")
        TestRunner:assertEqual(rows[1][1].text, "Quick Settings", case.name)
    end
    TestRunner:assertEqual(#window({ _no = true }):chatGearRows(function() end), 2, "a chat window: both rows")
end)

-- ── A book search that is stopped or fails, then the next run on that book ──
-- B651 (a). The scope popup's question answered Allow once puts the allowance
-- on the input window's configuration, which is the shared table, for the
-- search and the run after it. A search the reader stops, or one that fails,
-- ends the run before any dispatch consumes the allowance: it stayed there,
-- and the next run about the same book on a copy that does not clear it took
-- it as its own (the dispatch copies the key before it clears the source).
-- The cell runs runSmartRetrieval and dropDispatchTransients as cut from
-- dialogs.lua, with a stand-in for the search, then asks the real gate.
local function smartRetrievalFrom(gather, shown)
    local dialogs = read("koassistant/ui/dialogs.lua")
    local a = assert(dialogs:find("\nlocal DISPATCH_TRANSIENTS = {", 1, true), "the transients list")
    local drop = assert(dialogs:find("\nlocal function dropDispatchTransients(", a, true), "its drop")
    local drop_end = assert(dialogs:find("\nend\n", drop, true))
    local run = assert(dialogs:find("\nlocal function runSmartRetrieval(", 1, true), "runSmartRetrieval")
    local run_end = assert(dialogs:find("\nend\n", run, true))
    local src = dialogs:sub(a + 1, drop_end + 4) .. dialogs:sub(run + 1, run_end + 4)
        .. "\nreturn runSmartRetrieval"
    local widget = { new = function(_self, o) return o end }
    local env = setmetatable({
        BookToolRunner = {
            gatherForAction = gather,
            actionTask = require("koassistant.tools.book_tool_runner").actionTask,
            oneConversation = function() return false end,
        },
        webSearchPreview = function() return false end,
        ActionServiceModule = require("koassistant.prompts.action_service"),
        PromptsActions = require("koassistant.prompts.actions"),
        queryChatGPT = function() end,
        UIManager = { show = function(_self, w) shown[#shown + 1] = w.text end },
        InfoMessage = widget,
        _ = function(s) return s end,
        T = function(s, v) return (s:gsub("%%1", tostring(v))) end,
        require = function(name)
            if name == "ui/widget/notification" then return widget end
            return require(name)
        end,
    }, { __index = _G })
    return chunkIn(src, "runSmartRetrieval", env)()
end

-- What the scope popup's Run leaves on the shared table before the search
local function beforeSearch(marks)
    local features = {
        _highlight_section_scope = { start_page = 1, end_page = 9 },
        _selection_context_window = { text = "a sentence around the selection" },
        _window_selection = { clear = function() marks.cleared = (marks.cleared or 0) + 1 end },
    }
    require("koassistant.request.privacy_gates").grantOnce(features, OPEN_BOOK, { "book_text" })
    return features
end

-- The next run about that book: may its text go out without a question?
local function nextRunMaySendText(features)
    local Gates = require("koassistant.request.privacy_gates")
    return Gates.allows("book_text", Gates.context(features, "anthropic", { path = OPEN_BOOK, book = {} }))
end

TestRunner:test("a book search stopped by the reader leaves no allowance for the next run on that book (B651)", function()
    local marks, shown, proceeded = {}, {}, 0
    local features = beforeSearch(marks)
    TestRunner:assertTrue(nextRunMaySendText(features), "the allowance stands while its own run is on its way")
    local run = smartRetrievalFrom(function(params) params.on_complete(nil, { cancelled = true }) end, shown)
    run({ text = "Explain" }, "explain", "a passage", {}, { features = features, config = { features = features } }, nil,
        function() proceeded = proceeded + 1 end)
    TestRunner:assertEqual(proceeded, 0, "the action does not run")
    TestRunner:assertEqual(#shown, 0, "a stop shows no message")
    TestRunner:assertEqual(features._data_once, nil, "the allowance is gone")
    TestRunner:assertTrue(not nextRunMaySendText(features), "the next run on that book is asked again")
    TestRunner:assertEqual(features._source_mode, nil, "the source pick too")
    TestRunner:assertEqual(features._highlight_section_scope, nil, "and the scope")
    TestRunner:assertEqual(features._selection_context_window, nil, "and the selection's sentence")
    TestRunner:assertEqual(marks.cleared, 1, "a window's mark comes off, as when a question is cancelled")
    TestRunner:assertEqual(features._window_selection, nil)
end)

TestRunner:test("a book search that fails says so and leaves no allowance either", function()
    local marks, shown, proceeded = {}, {}, 0
    local features = beforeSearch(marks)
    local run = smartRetrievalFrom(function(params) params.on_complete(nil, { error = "no route to host" }) end, shown)
    run({ text = "Explain" }, "explain", "a passage", {}, { features = features, config = { features = features } }, nil,
        function() proceeded = proceeded + 1 end)
    TestRunner:assertEqual(proceeded, 0, "the action does not run")
    TestRunner:assertEqual(shown[1], "Text search failed: no route to host")
    TestRunner:assertEqual(features._data_once, nil, "the allowance is gone")
    TestRunner:assertTrue(not nextRunMaySendText(features), "the next run on that book is asked again")
end)

TestRunner:test("a book search that ends well keeps the allowance for the run it was given to", function()
    local marks, shown, proceeded = {}, {}, 0
    local features = beforeSearch(marks)
    local asked
    local run = smartRetrievalFrom(function(params)
        asked = params
        params.on_complete("the passages", { tool_calls = 2 })
    end, shown)
    local at_dispatch
    run({ text = "Explain", prompt = "Say what {highlighted_text} answers to." }, "explain", "a passage", {},
        { features = features, config = { features = features } }, nil, function()
            proceeded = proceeded + 1
            at_dispatch = nextRunMaySendText(features)
        end)
    TestRunner:assertEqual(proceeded, 1, "the action runs")
    TestRunner:assertEqual(asked.question, "Task: Explain\n\nSay what the passage below answers to.",
        "the search is told what the action asks (B992)")
    TestRunner:assertEqual(asked.passage, "a passage", "and the passage")
    TestRunner:assertTrue(at_dispatch, "with its allowance, which the dispatch consumes")
    TestRunner:assertEqual(features._forced_document_context, "the passages")
    TestRunner:assertEqual(features._source_mode, "smart_retrieval")
    TestRunner:assertEqual(marks.cleared, nil, "the window's mark stays for the run to take over")
    TestRunner:assertEqual(shown[1], "Searched the text: 2 lookups")
end)

TestRunner:test("Answer now in that search: the answer after it is asked for at once, never one the book keeps", function()
    -- (B547. The mark is one of DISPATCH_TRANSIENTS.entry: the dispatch copies
    -- it for its own request and clears it here)
    local function searched(action, lookups, now)
        local shown, went = {}, 0
        local features = beforeSearch({})
        local run = smartRetrievalFrom(function(params)
            params.on_complete("the passages", { tool_calls = lookups, answer_now = now })
        end, shown)
        run(action, "mine", "a passage", {}, { features = features, config = { features = features } }, nil, function() went = went + 1 end)
        TestRunner:assertEqual(went, 1, "the action runs")
        return tostring(features._answering_now) .. " | " .. table.concat(shown, ",")
    end
    local explain = { text = "Explain", prompt = "x" }
    TestRunner:assertEqual(searched(explain, 1, true), "true | Searched the text: 1 lookup")
    TestRunner:assertEqual(searched(explain, 1), "nil | Searched the text: 1 lookup", "a search that ended by itself")
    TestRunner:assertEqual(searched(explain, 0, true), "true | ", "before the first lookup: not said to be needless")
    TestRunner:assertEqual(searched(explain, 0), "nil | No lookups needed")
    TestRunner:assertEqual(searched({ text = "Summary", prompt = "x", use_response_caching = true }, 1, true),
        "nil | Searched the text: 1 lookup", "a result the book keeps is thought through as it is set to be")
    TestRunner:assertEqual(searched({ text = "Fact Check", prompt = "x", enable_web_search = true }, 1, true),
        "nil | Searched the text: 1 lookup", "one made to search the web goes on to do so")
end)

TestRunner:test("a run sent to the background in a book, then the book closed: it is announced by the settings as they are then", function()
    -- The list of background tasks is the module's, not a plugin instance's
    -- (B930): the reader's instance is gone when the book closes, the file
    -- browser's is another one, and a result that comes then is announced
    -- through it, by the Pictures row as it stands at that moment.
    local KEYS = { "ui/uimanager", "ui/widget/notification", "ui/widget/confirmbox",
        "koassistant.ui.background_tasks" }
    local saved = {}
    for _i, k in ipairs(KEYS) do saved[k] = package.loaded[k] end
    local shown = {}
    package.loaded["ui/uimanager"] = { show = function(_self, w) shown[#shown + 1] = w end, close = function() end }
    local function class(kind)
        return { new = function(_self, o)
            o = o or {}
            o.kind = kind
            return o
        end }
    end
    package.loaded["ui/widget/notification"] = class("toast")
    package.loaded["ui/widget/confirmbox"] = class("confirm")
    package.loaded["koassistant.ui.background_tasks"] = nil
    local BackgroundTasks = require("koassistant.ui.background_tasks")
    local function instance(features)
        return { settings = { readSetting = function(_self, key) return key == "features" and features or nil end } }
    end
    local reader, browser = instance({}), instance({ background_ready_picture = "notify" })
    local live = reader
    local real = BackgroundTasks.pluginInstance
    BackgroundTasks.pluginInstance = function() return live end

    local ok, err = pcall(function()
        -- A: sent away while the book is open (the reader's instance: Ask)
        local task = BackgroundTasks.add({ kind = "picture", title = "Mara ran.", stop = function() end })
        TestRunner:assertEqual(BackgroundTasks.way("picture"), "ask", "the reader's instance asks")
        -- B: the book is closed; the file browser's instance is the live one
        live = browser
        TestRunner:assertEqual(BackgroundTasks.label(), "Background tasks (1)", "the list is still there for its panel")
        local opened = 0
        task:ready({ view = function() opened = opened + 1 end, key = "a.png" })
        local last = shown[#shown]
        TestRunner:assertEqual(last.kind, "toast", "announced by the settings as they are now: a notice")
        TestRunner:assertEqual(last.text, "Your picture is ready (Background tasks).")
        BackgroundTasks.rows()[1].task:open()
        TestRunner:assertEqual(opened, 1, "and opened from the list in the file browser")
    end)
    BackgroundTasks.pluginInstance = real
    BackgroundTasks._reset()
    for _i, k in ipairs(KEYS) do package.loaded[k] = saved[k] end
    if not ok then error(err, 0) end
end)

-- ── A chat window's run on part of the book, then another run ──────────────
-- The popup such a run comes from starts it on a scrubbed copy (B1003): the
-- window's part (its chips, the picks for this chat, Send book information) goes back
-- on after the scrub, and nothing of it is the next run's.
TestRunner:test("a chat window's run on part of the book, then a run from the panel: the first is the window's, the second nobody's", function()
    local KEYS, putWindowState = windowStateOf(read("koassistant/ui/dialogs.lua"))
    local main = read("main.lua")
    local shared = { provider = "anthropic", features = {} }
    local AskGPT, got, got_opts = {}, nil, nil
    local env = setmetatable({
        configuration = shared,
        buildBookMetadata = function(t, a, f) return { title = t, author = a, file = f } end,
        bookContextString = function(bm) return bm.title end,
        getRawDocProps = function() return nil end,
        NetworkMgr = { runWhenConnected = function(_s, f) f() end },
        Dialogs = { putWindowState = putWindowState,
            executeDirectAction = function(_ui, _action, _text, config, _plugin, opts) got, got_opts = config, opts end },
    }, { __index = _G })
    for _i, name in ipairs({ "_scrubContextFeatures", "_whenOnlineFor", "_executeBookLevelActionDirect" }) do
        chunkIn("local AskGPT = ...\n" .. methodSource(main, name), name, env)(AskGPT)
    end
    local plugin = setmetatable({
        ui = { document = { file = OPEN_BOOK }, doc_props = { title = "Open" } },
        updateConfigFromSettings = function() end,
    }, { __index = AskGPT })
    local ARGUMENTS = { id = "counterarguments", text = "Counterarguments" }
    -- every key of the list, each with a value of its own (off is false, never nil)
    local state = {}
    for i, k in ipairs(KEYS) do state[k] = i % 2 == 0 and "value " .. i or false end
    TestRunner:assertTrue(#KEYS >= 14 and state._session_book_info ~= nil and state._web_search_active ~= nil)
    -- A: from the window, with the typed words
    plugin:_executeBookLevelActionDirect(ARGUMENTS, "counterarguments",
        { source_mode = "full_text", from_window = { typed = "why", state = state } })
    for _i, k in ipairs(KEYS) do
        TestRunner:assertEqual(got.features[k], state[k], "A: " .. k .. " is the window's")
        TestRunner:assertEqual(shared.features[k], nil, k .. " never reaches the shared table")
    end
    TestRunner:assertEqual(got_opts and got_opts.from_window and got_opts.from_window.typed, "why", "and its words go on with it")
    -- B: from the panel, another chat's values still on the shared table
    for k, v in pairs(state) do shared.features[k] = v end
    plugin:_executeBookLevelActionDirect(ARGUMENTS, "counterarguments", { source_mode = "full_text" })
    TestRunner:assertEqual(got_opts and got_opts.from_window, nil, "no window")
    TestRunner:assertEqual(got.features._session_book_info, nil, "B: the book's own Book info setting")
    TestRunner:assertEqual(got.features._session_language, nil, "and language")
    TestRunner:assertEqual(got.features._spoiler_free_active, nil, "and spoiler protection")
    TestRunner:assertEqual(got.features._text_along, nil, "and what goes along by itself (B1072)")
    -- a window that left a key unset clears what an earlier chat had there
    local f = { _session_book_info = false, _session_model = { provider = "x" }, kept = 1 }
    putWindowState(f, { state = {} })
    TestRunner:assertTrue(f._session_book_info == nil and f._session_model == nil and f.kept == 1, "unset clears, the rest stays")
    putWindowState(f, nil)
    TestRunner:assertEqual(f.kept, 1, "a run with no window: nothing is touched")
end)

TestRunner:test("Send book information off and a language picked in a chat window, its popup closed with no run: the next window starts on the settings", function()
    -- the tap's own lines, cut from the source: what the window adds is read,
    -- then the window's switch and language end with it
    local src = read("koassistant/ui/dialogs.lua")
    local a = assert(src:find("local from_window = { typed = additional_input, state = {", 1, true), "the tap")
    local b = assert(src:find("if run_variant and run_label\n", a, true))
    local tap = chunkIn("local cf, additional_input, session_web_search = ...\n" .. src:sub(a, b - 1)
        .. "\nreturn from_window, endWindow", "the tap", setmetatable({}, { __index = _G }))
    local shared = { _session_book_info = false, _session_language = "German", enable_web_search = false }
    local from_window, endWindow = tap(shared, "why", true)
    TestRunner:assertEqual(from_window.state._session_book_info, false, "the run it starts has the switch")
    TestRunner:assertEqual(from_window.state._session_language, "German")
    TestRunner:assertEqual(from_window.state._web_search_active, true, "the Web chip")
    TestRunner:assertEqual(from_window.typed, "why")
    endWindow()
    TestRunner:assertEqual(shared._session_book_info, nil, "and the shared table no longer holds it")
    TestRunner:assertEqual(shared._session_language, nil)
    TestRunner:assertEqual(shared.enable_web_search, false, "the settings stay")
    -- called on both ways out of the tap: a local action's, and every other's before a popup can open
    local rest = src:sub(b, assert(src:find("local function runAction(update_opts)", b, true)))
    TestRunner:assertTrue(rest:find("endWindow()\n            return\n        end\n        endWindow()\n", 1, true) ~= nil,
        "the local action's return, and before any popup or run")
    -- the passage's question and its search come before runAction: they have the switch
    local spec = assert(src:match("\n(        local function sourceSpec%(%)\n.-\n        end)\n"), "sourceSpec")
    TestRunner:assertTrue(spec:find("configuration.features._session_book_info = from_window.state._session_book_info", 1, true) ~= nil)
end)

TestRunner:test("an X-Ray built behind the page takes its window's Send book information, never what a later window left", function()
    local main = read("main.lua")
    for name, from in pairs({ _fireXrayLadderRung = "build.book_info", _fireXrayAutoUpdate = "opts.book_info" }) do
        local body = methodSource(main, name)
        local copied = assert(body:find("for k, v in pairs((configuration or {}).features or {}) do config_copy.features[k] = v end", 1, true), name)
        local set = body:find("config_copy.features._session_book_info = " .. from, copied, true)
        TestRunner:assertTrue(set ~= nil and set < assert(body:find("Dialogs.executeActionForResult(", copied, true)),
            name .. " sets it on its copy before the request")
    end
    -- every start the creation form makes hands it over: five builds and an update
    local form = methodSource(main, "_showXrayCreationChooser")
    local _s, n = form:gsub("book_info = window_book_info", "")
    TestRunner:assertEqual(n, 5, "the form's starts behind the page")
end)

-- ── A run sent to the background, then the next run in its window ───────────
-- The scope popup's Run in background (B930) is one run's choice: on the run's
-- own copy, never on the shared table, and a stray there starts nothing
-- behind the page.
TestRunner:test("a run started in the background, then the next run about that book: the second waits in its window", function()
    local main = read("main.lua")
    local shared = { provider = "anthropic", features = {} }
    local AskGPT, got = {}, nil
    local env = setmetatable({
        configuration = shared,
        buildBookMetadata = function(t, a, f) return { title = t, author = a, file = f } end,
        bookContextString = function(bm) return bm.title end,
        getRawDocProps = function() return nil end,
        NetworkMgr = { runWhenConnected = function(_s, f) f() end },
        Dialogs = { executeDirectAction = function(_ui, _action, _text, config) got = config end,
            putWindowState = select(2, windowStateOf(read("koassistant/ui/dialogs.lua"))) },
    }, { __index = _G })
    for _i, name in ipairs({ "_scrubContextFeatures", "_whenOnlineFor", "_executeBookLevelActionDirect" }) do
        chunkIn("local AskGPT = ...\n" .. methodSource(main, name), name, env)(AskGPT)
    end
    local plugin = setmetatable({
        ui = { document = { file = OPEN_BOOK }, doc_props = { title = "Open" } },
        updateConfigFromSettings = function() end,
    }, { __index = AskGPT })
    local RECAP = { id = "recap", text = "Recap" }
    plugin:_executeBookLevelActionDirect(RECAP, "recap", { source_mode = "full_text", in_background = true })
    TestRunner:assertEqual(got.features._start_in_background, true, "A: the choice is on the run's own copy")
    TestRunner:assertEqual(shared.features._start_in_background, nil, "never on the shared table")
    plugin:_executeBookLevelActionDirect(RECAP, "recap", { source_mode = "full_text" })
    TestRunner:assertEqual(got.features._start_in_background, nil, "B: a tap on Run is waited for")
    -- the input window's door writes the choice on its configuration, which can
    -- be the shared table: a start that never reached the dispatch leaves it there
    shared.features._start_in_background = true
    plugin:_executeBookLevelActionDirect(RECAP, "recap", nil)
    TestRunner:assertEqual(got.features._start_in_background, nil, "a stray starts nothing behind the page")
    -- the dispatch takes it off its source, and the funnel's Cancel drops it
    local src = read("koassistant/ui/dialogs.lua")
    local list = assert(src:find("\nlocal DISPATCH_TRANSIENTS = {", 1, true), "the transients list")
    local drop = assert(src:find("\nlocal function dropDispatchTransients(", list, true))
    local drop_end = assert(src:find("\nend\n", drop, true))
    local transients, dropAll = chunkIn(src:sub(list + 1, drop_end + 4) .. "\nreturn DISPATCH_TRANSIENTS, dropDispatchTransients",
        "the transients", setmetatable({}, { __index = _G }))()
    local entry = {}
    for _i, k in ipairs(transients.entry) do entry[k] = true end
    TestRunner:assertTrue(entry._start_in_background, "among the keys a dispatch consumes as it starts")
    dropAll(shared.features)
    TestRunner:assertEqual(shared.features._start_in_background, nil, "gone after a cancelled question")
end)

-- Two requests are alive at once from the moment a run leaves its window
-- (B930). What they could share: the end of a run (each has its own offer, so
-- the one in its window ends through its caller and the one that is away
-- through its task), the place a result is saved at (the same result is not
-- started twice), and the one flag that says a request is on the wire.
TestRunner:test("a run sent to the background, then the next run in its window: each ends its own way, and the same result is not started twice", function()
    local KEYS = { "ui/uimanager", "ui/widget/notification", "ui/widget/confirmbox", "ui/widget/infomessage",
        "koassistant.ui.background_tasks", "koassistant.artifacts.action_cache",
        "koassistant.request.scope_resolver", "koassistant.api.response_parser" }
    local saved = {}
    for _i, k in ipairs(KEYS) do saved[k] = package.loaded[k] end
    local shown = {}
    package.loaded["ui/uimanager"] = { show = function(_self, w) shown[#shown + 1] = w end, close = function() end,
        scheduleIn = function() end, unschedule = function() end }
    local function class(kind)
        return { new = function(_self, o)
            o = o or {}
            o.kind = kind
            return o
        end }
    end
    package.loaded["ui/widget/notification"] = class("toast")
    package.loaded["ui/widget/confirmbox"] = class("confirm")
    package.loaded["ui/widget/infomessage"] = class("message")
    package.loaded["koassistant.artifacts.action_cache"] = { ANALYZE_CACHE_KEY = "_analyze_cache",
        SUMMARY_CACHE_KEY = "_summary_cache" }
    package.loaded["koassistant.ui.background_tasks"] = nil
    local BackgroundTasks = require("koassistant.ui.background_tasks")
    local real = BackgroundTasks.pluginInstance
    BackgroundTasks.pluginInstance = function()
        return { settings = { readSetting = function() return {} end } }
    end

    local ok, err = pcall(function()
        -- the action runner's own lines for the offer, cut from the source
        local src = read("koassistant/ui/dialogs.lua")
        local from = assert(src:find("\nlocal function isUserCancel(err)", 1, true))
        local to = assert(src:find("\n-- Forward declaration (assigned as function expression below)\nlocal handlePredefinedPrompt\n",
            from, true))
        local R = assert(load(table.concat({
            'local _ = function(s) return s end',
            'local T = require("ffi/util").template',
            'local UIManager = require("ui/uimanager")',
            'local InfoMessage = require("ui/widget/infomessage")',
            'local ScopeResolver = require("koassistant.request.scope_resolver")',
            'local Constants = require("koassistant.core.constants")',
            src:sub(from, to),
            'return { offerBackground = offerBackground, sameResultOnItsWay = sameResultOnItsWay }',
        }, "\n")))()
        local history = { getMessages = function() return { { role = "assistant", content = "An answer." } } end }
        local function start(action)
            local run = { ended = 0, temp_config = { features = {} }, features = {} }
            local shows = BackgroundTasks.markOnlyShows(function() run.ended = run.ended + 1 end)
            run.completion = R.offerBackground(shows, run.temp_config, action, run.features, OPEN_BOOK, OPEN_BOOK,
                { book_metadata = { title = "Open" } }, nil)
            run.offer = BackgroundTasks.offerOf(run.temp_config)
            return run
        end
        local RECAP = { id = "recap", text = "Recap", use_response_caching = true }
        local QUIZ = { id = "quiz", text = "Quiz", use_response_caching = true }
        -- A: a recap is sent away from its window
        local a = start(RECAP)
        a.offer:send({ stop = function() end, close = function() end })
        TestRunner:assertEqual(BackgroundTasks.label(), "Background tasks (1)", "A is in the list")
        -- B: the next run, in its window
        TestRunner:assertTrue(R.sameResultOnItsWay(RECAP, {}, OPEN_BOOK) ~= nil, "the same result is not started a second time")
        TestRunner:assertEqual(R.sameResultOnItsWay(RECAP, {}, OTHER_BOOK), nil, "another book's is")
        TestRunner:assertEqual(R.sameResultOnItsWay(QUIZ, {}, OPEN_BOOK), nil, "and another result of this book")
        local b = start(QUIZ)
        TestRunner:assertTrue(b.offer ~= a.offer, "B carries an offer of its own")
        b.temp_config._result_saved = true
        b.completion(history, b.temp_config)
        TestRunner:assertEqual(b.ended, 1, "B, in its window, ends through its caller")
        TestRunner:assertEqual(a.ended, 0, "A's caller is not called by B's end")
        TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "running", "and A is still on its way")
        TestRunner:assertEqual(#BackgroundTasks.rows(), 1, "B never joined the list")
        -- A's answer comes while the reader is elsewhere
        a.temp_config._result_saved = true
        a.completion(history, a.temp_config)
        TestRunner:assertEqual(a.ended, 0, "A is told through its task, never by its caller's window")
        TestRunner:assertEqual(shown[#shown].text, "Recap is ready:\n\nOpen", "the question names A")
        TestRunner:assertEqual(R.sameResultOnItsWay(RECAP, {}, OPEN_BOOK), nil, "and its result can be made again")
    end)
    BackgroundTasks.pluginInstance = real
    BackgroundTasks._reset()
    for _i, k in ipairs(KEYS) do package.loaded[k] = saved[k] end
    if not ok then error(err, 0) end
end)

-- A typed question holds its answer's window, its replies and its save on the
-- copy of the configuration its Send makes. Sent away from its window (B930)
-- the chat lives on while other requests of any kind use the shared table: the
-- Send's own lines for the copy, cut from the source, then another book's chat.
TestRunner:test("a question sent to the background, then another book's chat: neither finds anything of the other", function()
    local KEYS = { "ui/uimanager", "ui/widget/notification", "ui/widget/confirmbox", "ui/widget/infomessage",
        "koassistant.ui.background_tasks", "koassistant.chat.background_chat" }
    local saved = {}
    for _i, k in ipairs(KEYS) do saved[k] = package.loaded[k] end
    local loaded_before = {}
    for name in pairs(package.loaded) do loaded_before[name] = true end
    package.loaded["ui/uimanager"] = { show = function() end, close = function() end,
        scheduleIn = function() end, unschedule = function() end }
    local plain = { new = function(_self, o) return o or {} end }
    package.loaded["ui/widget/notification"] = plain
    package.loaded["ui/widget/confirmbox"] = plain
    package.loaded["ui/widget/infomessage"] = plain
    package.loaded["koassistant.ui.background_tasks"] = nil
    package.loaded["koassistant.chat.background_chat"] = nil
    local BackgroundTasks = require("koassistant.ui.background_tasks")
    local BackgroundChat = require("koassistant.chat.background_chat")
    local MessageHistory = require("koassistant.request.message_history")
    local plugin = { settings = { readSetting = function() return {} end } }
    plugin.ui = { koassistant = plugin, document = { file = OPEN_BOOK } }
    BackgroundTasks.pluginInstance = function() return plugin end

    local ok, err = pcall(function()
        local src = read("koassistant/ui/dialogs.lua")
        local from = assert(src:find("\n                        local shared_features = configuration.features\n"
            .. "                        local copy = {}\n", 1, true), "the Send's copy")
        local _s, to = assert(src:find("\n                        if send_rv then configuration.features._run_variant = send_rv end\n", from, true))
        local ownCopy = chunkIn("local configuration, history, send_rv = ...\n" .. src:sub(from, to) .. "return configuration",
            "the Send's copy", _G)
        local shared = { provider = "anthropic", model = "mine", features = {
            is_book_context = true, book_metadata = { title = "Open", file = OPEN_BOOK },
            auto_save_all_chats = false, _data_once = { book_text = true }, _session_language = "French" } }
        local function ask(question, book, run_variant)
            local chat = { history = MessageHistory:new(nil, nil), document_path = book, plugin = plugin }
            chat.history.source_input = question
            chat.history:addUserMessage(question, false)
            chat.config = ownCopy(shared, chat.history, run_variant)
            BackgroundChat.send(chat, chat.config, function() end)
            return chat, BackgroundTasks.offerOf(chat.config)
        end
        -- A: asked about the open book, sent away from its window
        local a, away = ask("Who keeps the bridge?", OPEN_BOOK, { model = { provider = "openai", model = "picked" } })
        away:send({ stop = function() end, close = function() end })
        TestRunner:assertTrue(BackgroundChat.isAway(a.history), "A is on its way behind the page")
        TestRunner:assertTrue(a.config ~= shared and a.config.features ~= shared.features, "on a configuration of its own")
        TestRunner:assertEqual(BackgroundTasks.offerOf(shared), nil, "the shared table carries nothing of it to the next request")
        for _i, key in ipairs({ "_data_once", "_session_language", "_run_variant" }) do
            TestRunner:assertEqual(shared.features[key], nil, "nor its own picks: " .. key)
        end
        TestRunner:assertEqual(shared.conversation_id, nil, "nor its conversation")
        -- B: another book is opened, another model picked, and asked about
        shared.provider, shared.model = "gemini", "another"
        local f = shared.features
        f.book_metadata, f.auto_save_all_chats = { title = "Other", file = OTHER_BOOK }, true
        f.is_book_context, f.is_highlight_context = nil, true
        local b, waits = ask("Who wrote the letter?", OTHER_BOOK)
        TestRunner:assertTrue(waits ~= nil and waits ~= away, "B has an offer of its own")
        TestRunner:assertTrue(waits:open(), "its window shows the button")
        TestRunner:assertTrue(not BackgroundChat.isAway(b.history), "and it is waited for there")
        TestRunner:assertEqual(b.config.features._data_once, nil, "A's Allow once is not B's")
        TestRunner:assertEqual(b.config.features._run_variant, nil, "nor A's model for one run")
        TestRunner:assertTrue(a.config.conversation_id ~= b.config.conversation_id, "two conversations")
        -- A, still waiting, is what it was
        local cf = a.config.features
        TestRunner:assertEqual(a.config.provider .. "/" .. a.config.model, "anthropic/mine")
        TestRunner:assertEqual(cf.book_metadata.file, OPEN_BOOK, "its book")
        TestRunner:assertEqual(cf.is_book_context, true)
        TestRunner:assertEqual(cf.is_highlight_context, nil)
        TestRunner:assertEqual(cf.auto_save_all_chats, false, "the settings it was sent under")
        TestRunner:assertEqual(cf._data_once.book_text, true, "its Allow once, for its replies")
        TestRunner:assertEqual(cf._session_language, "French")
        -- each ends its own way
        TestRunner:assertTrue(not BackgroundChat.waits(b.history), "B's answer is its window's to show")
        TestRunner:assertEqual(BackgroundTasks.rows()[1].state, "running", "which ends nothing of A")
        TestRunner:assertTrue(BackgroundChat.waits(a.history, true, function() end), "A's waits in the list")
        TestRunner:assertEqual(#BackgroundTasks.rows(), 1)
        TestRunner:assertEqual(BackgroundTasks.rows()[1].text, "Chat: Who keeps the bridge?")
    end)
    BackgroundTasks._reset()
    for _i, k in ipairs(KEYS) do package.loaded[k] = saved[k] end
    for name in pairs(package.loaded) do
        if not loaded_before[name] and tostring(name):match("^koassistant%.") then package.loaded[name] = nil end
    end
    if not ok then error(err, 0) end
end)

-- A second start of a result that is on its way is refused (B930) before the
-- dispatch consumes what its entry put on the source config for that one run:
-- an Allow once the scope popup's question left there, a run option, the scope
-- pick, the mark of a headless run. The refusal's own lines, cut from the
-- action runner and run with its real helpers, then the next run on that book.
TestRunner:test("a second start of a result that is on its way, refused before the data question: nothing of it reaches the next run", function()
    local KEYS = { "ui/uimanager", "ui/widget/notification", "ui/widget/confirmbox", "ui/widget/infomessage",
        "koassistant.ui.background_tasks", "koassistant.artifacts.action_cache" }
    local saved = {}
    for _i, k in ipairs(KEYS) do saved[k] = package.loaded[k] end
    local function class()
        return { new = function(_self, o) return o or {} end }
    end
    package.loaded["ui/uimanager"] = { show = function() end, close = function() end,
        scheduleIn = function() end, unschedule = function() end }
    package.loaded["ui/widget/notification"] = class()
    package.loaded["ui/widget/confirmbox"] = class()
    package.loaded["ui/widget/infomessage"] = class()
    package.loaded["koassistant.artifacts.action_cache"] = { ANALYZE_CACHE_KEY = "_analyze_cache",
        SUMMARY_CACHE_KEY = "_summary_cache" }
    package.loaded["koassistant.ui.background_tasks"] = nil
    local BackgroundTasks = require("koassistant.ui.background_tasks")
    local real = BackgroundTasks.pluginInstance
    BackgroundTasks.pluginInstance = function()
        return { settings = { readSetting = function() return {} end } }
    end

    local ok, err = pcall(function()
        local src = read("koassistant/ui/dialogs.lua")
        -- a function at the file's top level, from its first line to its closing end
        local function top(head)
            local a = assert(src:find("\n" .. head, 1, true), head)
            local b = assert(src:find("\nend\n", a, true))
            return src:sub(a + 1, b + 4)
        end
        local list = assert(src:find("\nlocal DISPATCH_TRANSIENTS = {", 1, true), "the transients list")
        local drop_end = assert(src:find("\nend\n", assert(src:find("\nlocal function dropDispatchTransients(", list, true)), true))
        local offer_from = assert(src:find("\nlocal function isUserCancel(err)", 1, true))
        local offer_to = assert(src:find("\n-- Forward declaration (assigned as function expression below)\nlocal handlePredefinedPrompt\n",
            offer_from, true))
        local runner = assert(src:find("\nhandlePredefinedPrompt = function(", 1, true))
        local refusal = assert(src:find("\n    -- B930: the result this run would save is on its way already", runner, true),
            "the refusal")
        local funnel = assert(src:find("\n    -- THE FUNNEL", runner, true), "the funnel")
        TestRunner:assertTrue(refusal < funnel, "the refusal stands before the data question")
        TestRunner:assertTrue(funnel < assert(src:find("DataAccess.askForDispatch(plugin, prompt, cf, ui, config, function()", runner, true)),
            "which is asked in the funnel")
        local start, offerBackground = chunkIn(table.concat({
            'local UIManager = require("ui/uimanager")',
            'local InfoMessage = require("ui/widget/infomessage")',
            'local Constants = require("koassistant.core.constants")',
            top("local function getPromptContext(config)"),
            top("local function runBookFile(context, features, ui)"),
            src:sub(list + 1, drop_end + 4),
            src:sub(offer_from, offer_to),
            'local function start(prompt, config, ui, on_complete)',
            src:sub(refusal, funnel),
            '    return "went on"',
            'end',
            'return start, offerBackground',
        }, "\n"), "the refusal", setmetatable({
            _ = function(s) return s end,
            T = require("ffi/util").template,
        }, { __index = _G }))()

        local RECAP = { id = "recap", text = "Recap", use_response_caching = true }
        -- what the entry of a book action leaves on the shared table for one run
        local function entry(marks)
            local features = beforeSearch(marks)
            features.is_book_context = true
            features.book_metadata = { file = OPEN_BOOK, title = "Open" }
            features._run_variant = { model = "another-model" }
            features._source_mode = "full_text"
            features._data_no_question = true
            return features
        end
        -- nothing is on its way: the start goes on to the funnel with everything it was handed
        local marks = {}
        local features = entry(marks)
        local told = {}
        local function completion(history, text) told[#told + 1] = { history = history, text = text } end
        TestRunner:assertEqual(start(RECAP, { features = features }, {}, completion), "went on", "a first start goes on")
        TestRunner:assertEqual(#told, 0)
        TestRunner:assertTrue(nextRunMaySendText(features), "with its allowance, which the dispatch consumes")
        TestRunner:assertEqual(features._source_mode, "full_text")
        TestRunner:assertEqual(features._data_no_question, true, "and the headless mark, which the funnel takes off")
        TestRunner:assertEqual(marks.cleared, nil)
        -- A: a recap of this book is sent away from its window
        local away = { features = {} }
        offerBackground(BackgroundTasks.markOnlyShows(function() end), away, RECAP, {}, OPEN_BOOK, OPEN_BOOK,
            { book_metadata = { title = "Open" } }, nil)
        BackgroundTasks.offerOf(away):send({ stop = function() end, close = function() end })
        TestRunner:assertEqual(BackgroundTasks.label(), "Background tasks (1)", "A is in the list")
        -- B: the same recap is started again, from the same shared table
        marks, told = {}, {}
        features = entry(marks)
        TestRunner:assertEqual(start(RECAP, { features = features }, {}, completion), nil, "the second start ends here")
        TestRunner:assertEqual(#told, 1, "its caller is told once")
        TestRunner:assertEqual(told[1].history, nil)
        TestRunner:assertEqual(told[1].text,
            "Recap is already being made for this book in the background. It is listed under Background tasks.")
        TestRunner:assertEqual(BackgroundTasks.alreadyIn("Error: recap - " .. told[1].text), told[1].text,
            "a sentence the window that shows it can tell from a failed request")
        TestRunner:assertEqual(BackgroundTasks.alreadyIn("Error: 401 invalid x-api-key"), nil)
        -- C: the next run about that book, on the same table
        TestRunner:assertTrue(not nextRunMaySendText(features), "the refused run's Allow once is gone")
        TestRunner:assertEqual(features._run_variant, nil, "as is its run option")
        TestRunner:assertEqual(features._source_mode, nil, "its source pick")
        TestRunner:assertEqual(features._highlight_section_scope, nil, "its scope")
        TestRunner:assertEqual(features._data_no_question, nil, "and the mark that would let the next run skip the question")
        TestRunner:assertEqual(marks.cleared, 1, "the mark in the window it was started from came off")
        -- a start with no completion (a caller that takes the answer itself) is told the same way
        local none, text = start(RECAP, { features = entry({}) }, {}, nil)
        TestRunner:assertEqual(none, nil)
        TestRunner:assertEqual(text, told[1].text)
        -- another book's recap, a recap of no book and another result of this book go on
        local other = entry({})
        other.book_metadata = { file = OTHER_BOOK, title = "Other" }
        TestRunner:assertEqual(start(RECAP, { features = other }, {}, completion), "went on", "another book's")
        local general = entry({})
        general.is_book_context, general.is_general_context = nil, true
        TestRunner:assertEqual(start(RECAP, { features = general }, {}, completion), "went on", "a run about no book")
        TestRunner:assertEqual(start({ id = "quiz", text = "Quiz", use_response_caching = true },
            { features = entry({}) }, {}, completion), "went on", "another result of this book")
        TestRunner:assertEqual(#told, 1, "none of them was refused")
    end)
    BackgroundTasks.pluginInstance = real
    BackgroundTasks._reset()
    for _i, k in ipairs(KEYS) do package.loaded[k] = saved[k] end
    if not ok then error(err, 0) end
end)

TestRunner:test("a stream sent to the background, then a second stream that ends first: a request counts as on the wire until both have ended", function()
    -- _G.KOAssistantStreaming was one flag a stream set and cleared: the first
    -- of two streams to end cleared it for both, and the X-Ray's automatic
    -- starts and the update popup, which wait it out, came in the middle of
    -- the other. The stream handler's own lines for the count, cut and run.
    local src = read("koassistant/request/stream_handler.lua")
    local from = assert(src:find("\nlocal wire_holds = 0\n", 1, true), "the count")
    local _s, to = src:find("\nfunction StreamHandler%.wireHold%(%)\n.-\nend\n", from)
    assert(to, "its one writer")
    local StreamHandler = assert(load("local StreamHandler = {}\n" .. src:sub(from, to) .. "return StreamHandler"))()
    local before = _G.KOAssistantStreaming
    _G.KOAssistantStreaming = nil
    local ok, err = pcall(function()
        local away = StreamHandler.wireHold()       -- A: sent to the background
        local window = StreamHandler.wireHold()     -- B: the next stream, in its window
        window()
        TestRunner:assertEqual(_G.KOAssistantStreaming, true, "B ended: A is still on the wire")
        window()
        TestRunner:assertEqual(_G.KOAssistantStreaming, true, "an end counted twice takes nothing from A")
        away()
        TestRunner:assertEqual(_G.KOAssistantStreaming, nil, "both ended: nothing is on the wire")
        local next_one = StreamHandler.wireHold()
        TestRunner:assertEqual(_G.KOAssistantStreaming, true, "the next stream sets it again")
        next_one()
        TestRunner:assertEqual(_G.KOAssistantStreaming, nil)
    end)
    _G.KOAssistantStreaming = before
    if not ok then error(err, 0) end
    -- no other writer: the flag is set and cleared by the count alone
    local writers = 0
    for _idx, rel in ipairs({ "koassistant/request/stream_handler.lua", "koassistant/request/gpt_query.lua",
            "koassistant/ui/dialogs.lua", "koassistant/tools/book_tool_runner.lua", "main.lua" }) do
        for _hit in read(rel):gmatch("KOAssistantStreaming%s*=[^=]") do writers = writers + 1 end
    end
    TestRunner:assertEqual(writers, 2, "set and cleared in wireHold, nowhere else")
end)

-- ── A run on a picture of the page, then a run on a selection ───────────────
-- B085. What a pick on the page is stands on the run's own configuration
-- (features._picture; Pictures.passage reads it), and a model picked because
-- the run's own reads no pictures on the source configuration for that one
-- dispatch (features._picture_model). Neither may reach the next run.
TestRunner:test("a run on a picture of the page, then one on a selection: no picture and no model picked for it is left", function()
    local main, dialogs = read("main.lua"), read("koassistant/ui/dialogs.lua")
    local Pictures = require("koassistant.request.pictures")
    local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
    local shared = { provider = "anthropic", features = { a_setting = 7 } }
    local AskGPT = {}
    chunkIn("local AskGPT = ...\n" .. methodSource(main, "_scrubContextFeatures"), "scrub",
        setmetatable({}, { __index = _G }))(AskGPT)
    local plugin = setmetatable({ configuration = shared, updateConfigFromSettings = function() end }, { __index = AskGPT })
    -- A: Explain on a part of page 3, on the copy the picture menu makes
    local label = "the part of page 3"
    local own = ChatGPTViewer.selectionRunConfig(plugin)
    own.features._picture = { label = label, record = { id = "p1", kind = "part", page = 3 }, path = OPEN_BOOK }
    TestRunner:assertTrue(own.features ~= shared.features, "the run is on a copy")
    TestRunner:assertEqual(shared.features._picture, nil, "and the shared table knows nothing of the picture")
    TestRunner:assertTrue(Pictures.passage(own.features, label) ~= nil, "A is about the picture")
    -- B: a selection, on the copy every entry makes; a stray on the shared
    -- table (an entry of its own that copied the run's) dies in the scrub
    shared.features._picture = own.features._picture
    local next_run = ChatGPTViewer.selectionRunConfig(plugin)
    TestRunner:assertEqual(next_run.features._picture, nil, "the scrub takes a stray off")
    TestRunner:assertEqual(Pictures.passage(next_run.features, "a line the reader selected"), nil, "B is about its words")
    -- (and a picture only ever stands in for its own label)
    TestRunner:assertEqual(Pictures.passage(own.features, "a line the reader selected"), nil)
    -- the model picked for one dispatch: taken as it starts, or dropped with
    -- the dispatch when the question after it is cancelled
    local list = assert(dialogs:find("\nlocal DISPATCH_TRANSIENTS = {", 1, true), "the transients list")
    local drop_end = assert(dialogs:find("\nend\n",
        assert(dialogs:find("\nlocal function dropDispatchTransients(", list, true)), true))
    local transients, dropAll = chunkIn(dialogs:sub(list + 1, drop_end + 4)
        .. "\nreturn DISPATCH_TRANSIENTS, dropDispatchTransients", "the transients", setmetatable({}, { __index = _G }))()
    local entry = {}
    for _i, k in ipairs(transients.entry) do entry[k] = true end
    TestRunner:assertTrue(entry._picture_model, "among the keys a dispatch consumes as it starts")
    TestRunner:assertTrue(not entry._picture, "the picture itself stays with its run: Try again needs it")
    shared.features._picture_model = { provider = "openai", model = "gpt-5.5" }
    dropAll(shared.features)
    TestRunner:assertEqual(shared.features._picture_model, nil, "gone after a cancelled question")
end)

-- B1107. The input window about a picture of the page, about words selected in
-- another window or about an X-Ray entry has a configuration of its own, made when
-- it opened. A model picked in its gear was shown there, and the message went to the
-- one from before.
TestRunner:test("the model or a setting changed from inside a window that has a configuration of its own, then its Send: the window goes by it", function()
    local main, dialogs = read("main.lua"), read("koassistant/ui/dialogs.lua")
    local a = assert(main:find("\nlocal function putSettings(into, features)\n", 1, true), "the one merge of the settings")
    local b = assert(main:find("\nend\n", a, true))
    local shared = { provider = "anthropic", model = "mine", features = { a_setting = 1, gone = "old", of_the_file = "f" } }
    local disk = { a_setting = 1, gone = "old", model = "mine" }
    local AskGPT = {}
    chunkIn("local AskGPT, configuration, config_file_defaults = ...\n" .. main:sub(a + 1, b + 4)
        .. methodSource(main, "refreshRunConfig"), "main.lua (cut)", setmetatable({}, { __index = _G }))(
        AskGPT, shared, { features = { of_the_file = "f" } })
    local read_again = 0
    local plugin = setmetatable({
        settings = { readSetting = function() return disk end },
        -- (what the real one does for the shared table, in two lines)
        updateConfigFromSettings = function()
            read_again = read_again + 1
            shared.provider, shared.model, shared.features.a_setting = disk.provider or "anthropic", disk.model, disk.a_setting
            shared.features.gone = disk.gone
        end,
    }, { __index = AskGPT })
    -- A: the window opens on a copy, about a picture; its Web chip is tapped
    local picture = { label = "Image: a word on page 3" }
    local own = { provider = "anthropic", model = "mine", features = { a_setting = 1, gone = "old", of_the_file = "f",
        _picture = picture, _session_web_search = true, is_book_context = true, book_metadata = { title = "T" } } }
    -- the reader picks another model in its gear, changes a setting and takes one back
    disk = { provider = "openai", model = "other", a_setting = 2, _session_web_search = false }
    plugin:refreshRunConfig(own)
    -- B: what its Send goes by
    TestRunner:assertEqual(own.provider .. "/" .. own.model, "openai/other", "the message goes to the model the gear shows")
    TestRunner:assertEqual(own.features.a_setting, 2)
    TestRunner:assertEqual(own.features.gone, nil, "a setting that was taken away")
    TestRunner:assertEqual(own.features.of_the_file, "f", "configuration.lua's own stays")
    TestRunner:assertTrue(own.features._picture == picture and own.features._session_web_search == true
        and own.features.is_book_context == true and own.features.book_metadata.title == "T", "what it is about, and its chips, stay")
    TestRunner:assertEqual(shared.features._picture, nil, "and nothing of it is on the shared table")
    TestRunner:assertEqual(read_again, 1)
    -- a window on the shared configuration needs nothing: that one is up to date
    plugin:refreshRunConfig(shared)
    plugin:refreshRunConfig(nil)
    plugin:refreshRunConfig({ provider = "x" })
    TestRunner:assertEqual(read_again, 1)
    -- the window is drawn again after every change made from inside it: there
    local redraw = assert(dialogs:match("\n    refreshInputDialog = function%(%)\n(.-)\n    end\n"), "its redraw")
    local call = redraw:find("plugin:refreshRunConfig(configuration)", 1, true)
    TestRunner:assertTrue(call ~= nil and call < redraw:find("showChatGPTDialog(ui_instance, highlighted_text, configuration", 1, true),
        "before it opens again")
end)

-- B1135. A panel or a list writes a setting into the settings alone; a run reads them
-- into the shared configuration as it starts. The highlight bypass and Translate Page
-- did not: they ran on what the last run had read.
TestRunner:test("a setting changed in a panel, then the highlight bypass or Translate Page: the run goes by it", function()
    local main = read("main.lua")
    local ran
    local env = setmetatable({
        require = function(name)
            if name == "koassistant.request.context_extractor" then
                return { new = function() return { getVisiblePageText = function() return { text = "A page." } end } end }
            end
            return require(name)
        end,
    }, { __index = _G })
    local shared = { provider = "anthropic", features = { translation_language = "English" } }
    local AskGPT = {}
    chunkIn("local AskGPT, configuration, Dialogs, logger = ...\n"
        .. methodSource(main, "executeHighlightBypassAction") .. methodSource(main, "translateCurrentPage"),
        "main.lua (cut)", env)(AskGPT, shared, {
            fetchSelectionContextWindow = function() end,
            executeDirectAction = function(_ui, _action, _text, config) ran = config end,
        }, { dbg = function() end })
    local settings
    local plugin = setmetatable({
        ui = { document = {} },
        -- (what the real one does for the shared table, in two lines)
        updateConfigFromSettings = function()
            shared.provider = settings.provider
            shared.features.translation_language = settings.translation_language
        end,
        _saidNoText = function() return false end,
        _checkRequirements = function() return false end,
        _scrubContextFeatures = function() end,
        _translateAction = function() return { id = "translate" } end,
        _openBookDS = function() return nil end,
        _withPageAccess = function(_self, _action, _features, _provider, go) go() end,
    }, { __index = AskGPT })
    for name, run in pairs({
        ["the highlight bypass"] = function() plugin:executeHighlightBypassAction({ id = "translate" }, "A passage.") end,
        ["Translate Page"] = function() plugin:translateCurrentPage() end,
    }) do
        shared.provider, shared.features.translation_language, ran = "anthropic", "English", nil
        -- A: Languages and Model, in Quick Settings
        settings = { provider = "openai", translation_language = "Esperanto" }
        -- B
        run()
        TestRunner:assertEqual(ran and ran.features.translation_language, "Esperanto", name)
        TestRunner:assertEqual(ran.provider, "openai", name)
    end
end)

-- B965. What is attached in a chat window and its Spoiler button go with the
-- picture started there. The staged list is the module's, one for every window,
-- and the button's value stands on the shared table from the tap on: neither
-- may be there for what comes after a popup that was closed with no picture.
TestRunner:test("Generate Image from a window with something attached and Spoiler off, its popup closed: the next chat and the next run have none of it", function()
    local dialogs = read("koassistant/ui/dialogs.lua")
    local Attachments = require("koassistant.request.attachments")
    Attachments.clear()
    local a = assert(dialogs:find("\n        if action.local_handler then\n", 1, true), "a local action's own way out of the window")
    local b = assert(dialogs:find("\n            return\n        end\n", a, true))
    local handed
    local env = setmetatable({
        require = function(name)
            if name == "koassistant.ui.dialogs" then
                return { quickPresetForces = require("koassistant.request.quick_preset").forces,
                    executeDirectAction = function(_ui, _action, _text, config, _plugin, opts)
                    handed = { opts = opts, spoiler_on_table = config.features._spoiler_free_active,
                        staged = Attachments.count() }
                end }
            end
            return require(name)
        end,
    }, { __index = _G })
    local tap = chunkIn("local action, configuration, from_window, additional_input = ...\n"
        .. "local cf, ended = configuration.features, 0\nlocal function endWindow() ended = ended + 1 end\n"
        .. "local ui_instance, highlighted_text, plugin, document_path = {}, nil, {}, '/books/Open.epub'\n"
        .. dialogs:sub(a, b) .. "            return ended\n        end\nreturn 'not a local action'", "the tap", env)
    local shared = { features = { _spoiler_free_active = false, spoiler_free_chat = true } }
    Attachments.add({ type = "chat", label = "Who is Mara?", text = "Reader: Who?" })
    local list = Attachments.getList()
    -- A: the tap; the popup it opens is closed again, nothing is drawn
    local ended = tap({ id = "image_words", local_handler = "image_words" }, shared,
        { state = { _spoiler_free_active = false } }, "Mara at the rail")
    TestRunner:assertEqual(ended, 1, "the window ended")
    TestRunner:assertEqual(handed.opts.attached, list, "the picture has what was attached")
    TestRunner:assertEqual(handed.opts.spoiler, false, "and the window's Spoiler button, off")
    TestRunner:assertEqual(handed.opts.typed, "Mara at the rail")
    -- B: the next chat's first reply, and the next run about the book
    TestRunner:assertEqual(handed.staged, 0, "nothing is staged from the tap on")
    TestRunner:assertEqual(Attachments.getList(), nil)
    TestRunner:assertEqual(shared.features._spoiler_free_active, nil, "the button's value is off the shared table")
    TestRunner:assertEqual(handed.spoiler_on_table, nil)
    TestRunner:assertEqual(shared.features.spoiler_free_chat, true, "the setting stays")
    -- what a later chat attaches is a list of its own
    Attachments.add({ type = "note", label = "a note", text = "x" })
    TestRunner:assertEqual(#handed.opts.attached, 1, "the picture's list is not the chat's")
    Attachments.clear()
end)

-- B687. A run started from a window copies that window's configuration: what made
-- a word's answer no chat and kept it from streaming is that action's, not the next
-- one's. Until then every action started from KOReader's dictionary window was taken
-- for a word's: it was never saved, not even after a reply.
TestRunner:test("a word looked up, then Explain from its window: the second is an ordinary chat, saved and streamed as the settings say", function()
    local dialogs = read("koassistant/ui/dialogs.lua")
    local function cut(first, last)
        local a = assert(dialogs:find(first, 1, true), "dialogs.lua has: " .. first)
        local _start, b = dialogs:find(last, a, true)
        return dialogs:sub(a, assert(b, "its end"))
    end
    -- the dispatch's own lines: what it takes off the copy, then what the action says
    local consume = cut("        local tf = temp_config.features\n        if tf then\n            -- Per-request by nature", "\n        end\n    end\n")
    local says = cut("    temp_config.features._dictionary_action = prompt.dictionary_action == true or nil\n", "\n    end\n")
    local dispatch = chunkIn("local temp_config, config, prompt, plugin = ...\ndo\n" .. consume .. says .. "return temp_config.features\n",
        "the dispatch (cut)", setmetatable({}, { __index = _G }))
    -- the window's: an answer that is not saved by itself, in a window to chat in
    local window = chunkIn("local temp_config = ...\n" .. cut("        local f = temp_config and temp_config.features\n        if f and f.storage_key == \"__SKIP__\"",
        "\n        end\n") .. "return temp_config.features\n", "the window (cut)", setmetatable({}, { __index = _G }))
    local Actions = require("koassistant.prompts.actions")
    local WORD, EXPLAIN = Actions.special.quick_define, Actions.highlight.explain
    local stored = {}
    local plugin = { settings = { readSetting = function() return stored end } }
    local function run(prompt, from)
        local features = {}
        for k, v in pairs(from) do features[k] = v end
        return dispatch({ features = features }, { features = from }, prompt, plugin)
    end
    local function says_of(f)
        return string.format("%s, %s, %s", f.storage_key == "__SKIP__" and "not saved" or "saved",
            f.enable_streaming == false and "not streamed" or "streamed", f._dictionary_action and "a definition" or "an answer")
    end
    -- A: a word, with Dictionary Settings as shipped, then with streaming off there
    local settings = {}
    TestRunner:assertEqual(says_of(run(WORD, settings)), "not saved, streamed, a definition")
    settings = { dictionary_enable_streaming = false }
    local word = run(WORD, settings)
    TestRunner:assertEqual(says_of(word), "not saved, not streamed, a definition")
    -- B: Explain, on a copy of that window's configuration
    TestRunner:assertEqual(says_of(run(EXPLAIN, word)), "saved, streamed, an answer")
    stored.enable_streaming = false
    TestRunner:assertEqual(says_of(run(EXPLAIN, word)), "saved, not streamed, an answer", "off for everything: off")
    stored.enable_streaming = nil
    -- and a word again from there, with Disable Auto-save for Dictionary off
    settings = { dictionary_disable_auto_save = false }
    TestRunner:assertEqual(says_of(run(WORD, settings)), "saved, streamed, a definition")
    -- a chat that was saved does not make the next one a saved chat
    local first = { chat_saved = true, expanded_from_skip = true }
    local next_one = run(EXPLAIN, first)
    TestRunner:assertEqual(tostring(next_one.chat_saved) .. " " .. tostring(next_one.expanded_from_skip), "nil nil")

    -- the word's answer in a window: a small one keeps it out for good, in one to
    -- chat in Save and a reply keep it
    local f = window({ features = { storage_key = "__SKIP__" } })
    TestRunner:assertEqual(tostring(f.storage_key) .. " " .. tostring(f.expanded_from_skip), "nil true")
    for _idx, view in ipairs({ "compact_view", "dictionary_view", "translate_view" }) do
        f = window({ features = { storage_key = "__SKIP__", [view] = true } })
        TestRunner:assertEqual(tostring(f.storage_key) .. " " .. tostring(f.expanded_from_skip), "__SKIP__ nil", view)
    end
    f = window({ features = { storage_key = "__GENERAL_CHATS__" } })
    TestRunner:assertEqual(f.storage_key, "__GENERAL_CHATS__", "a store the action names stays")
end)

-- ── What a lookup leaves on KOReader's dictionary module (B1019) ────────────
-- Do A: a word selected in another book's chat that KOReader finds nowhere (its
-- box "No results found", Cancel: no window takes what the chat sent along).
-- Then B: a word held on the page. main.lua's own wrapper runs the pair, for
-- each kind of B, in tests/unit/test_dictionary_row.lua; here the two doors of
-- the plugin's windows, and that there is no third.
TestRunner:test("a lookup in a window that found nothing leaves nothing to the next lookup, and only two doors leave marks", function()
    local Viewer = require("koassistant.ui.chatgptviewer")
    local DictButtons = require("koassistant.ui.dict_buttons")
    -- KOReader's dictionary module, with the wrapper's first line before it
    local at_start = {}
    local dict = {}
    function dict:onLookupWord(_word, is_sane, _boxes, _highlight, _link, close_callback)
        DictButtons.startClean(self, is_sane, close_callback)
        at_start = { window = self._koassistant_non_reader_lookup, book = self._koassistant_lookup_book,
            passage = self._koassistant_keep_selection }
    end
    local function said()
        return table.concat({ tostring(at_start.window), tostring(at_start.book), tostring(at_start.passage and at_start.passage.text) }, " ")
    end
    local PASSAGE = { pos0 = "a", pos1 = "b", text = "ledger" }
    -- A: the chat's word; B: the page's
    Viewer.lookupFromWindow(dict, nil, function() dict:onLookupWord("zorblat") end, nil, "zorblat", OTHER_BOOK)
    TestRunner:assertEqual(said(), "true " .. OTHER_BOOK .. " nil", "the chat's word brings its window's book")
    dict:onLookupWord("lantern", false, {}, {})
    TestRunner:assertEqual(said(), "nil nil nil", "the page's word nothing")
    -- A: an answer's Open KOReader's dictionary, for the word it is about; B: a chat's word
    local liveUI = Viewer.liveUI
    Viewer.liveUI = function() return { dictionary = dict } end
    local ok, err = pcall(Viewer.lookupNative, "zorblat", nil, PASSAGE)
    Viewer.liveUI = liveUI
    TestRunner:assertTrue(ok, tostring(err))
    TestRunner:assertEqual(said(), "nil nil ledger", "that answer's passage, for +Note")
    Viewer.lookupFromWindow(dict, nil, function() dict:onLookupWord("lantern") end, nil, "lantern", OTHER_BOOK)
    TestRunner:assertEqual(said(), "true " .. OTHER_BOOK .. " nil", "never the passage of another word's answer")

    -- nobody writes a mark on the dictionary module by hand (it would be gone
    -- when KOReader's lookup starts, or stay for the next one): but for the
    -- one function that hands what a window knows to the next one (B1161)
    local by_hand = {}
    for _i, rel in ipairs({ "main.lua", "koassistant/ui/chatgptviewer.lua", "koassistant/ui/dict_buttons.lua",
        "koassistant/ui/dict_popup.lua", "koassistant/ui/minimal_popup.lua", "koassistant/quiz/quiz_viewer.lua",
        "koassistant/xray/xray_browser.lua", "koassistant/xray/xray_card.lua" }) do
        for line in read(rel):gmatch("[^\n]+") do
            local object, mark, value = line:match("([%w_%.]+)%._koassistant_([%w_]+)%s*=%s*([^=%s].*)")
            if object and (mark:find("^lookup_") or mark == "non_reader_lookup" or mark == "keep_selection")
                and mark ~= "lookup_place" and object:find("dict") and object ~= "dict_popup" and value:sub(1, 3) ~= "nil" then
                by_hand[#by_hand + 1] = rel:match("[^/]+$") .. " " .. mark
            end
        end
    end
    TestRunner:assertEqual(table.concat(by_hand, ", "), "dict_buttons.lua non_reader_lookup, dict_buttons.lua lookup_book, "
        .. "dict_buttons.lua keep_selection, dict_buttons.lua lookup_window", "DictButtons.handOn")
end)

print(string.format("\n=== Results: %d passed, %d failed ===", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
