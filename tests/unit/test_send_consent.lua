-- B396: data that went out against the reader's settings because its consent
-- was judged for one provider while the request went to another (a run option,
-- a ⚡ pick, an action's own pin) or never judged at all. Each test runs the
-- real hand-off where the code allows, or cuts the send site's own expression
-- from the source and evaluates it, so a guard can never pass while the check
-- never runs (the test_front_matter_flow lesson).
--   (a) "Chat about this notebook" checks notebook sharing for the chat's provider
--   (b) a reply in a resumed chat checks its notebook for the reply's provider
--   (c) the library Send judges the book list for the Send's provider
--   (d) an X-Ray chat's "Your highlights" block is judged for each send's provider
--   (e) is the raw doc-settings gate in test_book_store.lua
--   (f) the input window's Ctx chip counts the text around a selection only
--       where the Send may send it (B915)
--   (g) what was allowed once goes with the action it was allowed for (B999)
--
-- Run: lua tests/unit/test_send_consent.lua  (or lua tests/run_tests.lua --unit)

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
local plugin_dir = setupPaths()
require("mock_koreader")
local Dialogs = require("koassistant.ui.dialogs")
local A = require("koassistant.request.attachments")
local TestRunner = require("test_runner"):new()

local function source(rel)
    local f = assert(io.open(plugin_dir .. "/" .. rel, "r"))
    local s = f:read("*a")
    f:close()
    return s
end
local dialogs_src = source("koassistant/ui/dialogs.lua")
local history_src = source("koassistant/chat/chat_history_dialog.lua")
local browser_src = source("koassistant/xray/xray_browser.lua")

-- Stubs this file installs, restored at the end (one Lua process runs every file).
-- Taken from launchArtifactChat's own upvalues: earlier files in the suite swap
-- package.loaded entries, so a fresh require can return another table than the
-- one the dialogs module holds.
local function upvalue(fn, name)
    local i = 1
    while true do
        local n, v = debug.getupvalue(fn, i)
        if not n then return nil end
        if n == name then return v end
        i = i + 1
    end
end
local UIManager = upvalue(Dialogs.launchArtifactChat, "UIManager") or require("ui/uimanager")
local BTR = upvalue(Dialogs.launchArtifactChat, "BookToolRunner") or require("koassistant.tools.book_tool_runner")
local SDS = upvalue(Dialogs.launchArtifactChat, "SafeDocSettings") or require("koassistant.storage.doc_settings")
local saved = {
    show = UIManager.show, queryWith = BTR.queryWith, resolve = SDS.resolve,
    override = A.notebookOverrideFor, getList = A.getList,
    showChatGPTDialog = Dialogs.showChatGPTDialog,
}
local shown, sent, sent_messages = {}, 0, nil
UIManager.show = function(_self, w) shown[#shown + 1] = w end
BTR.queryWith = function(_query_fn, messages) sent = sent + 1; sent_messages = messages end
SDS.resolve = function() return nil end
local override
A.notebookOverrideFor = function() return override end

local function trusted(over)
    local f = { trusted_providers = { "ollama" }, enable_notebook_sharing = false,
        enable_highlights_sharing = false, enable_annotations_sharing = false }
    for k, v in pairs(over or {}) do f[k] = v end
    return f
end

-- ------------------------------------------------------------------- (a)

print("\n  [(a) Chat about this notebook]")

local function notebookChat(features, provider, opts)
    sent, shown = 0, {}
    local cfg = { provider = provider, model = "m", provider_settings = {}, features = features }
    Dialogs.launchArtifactChat("What do I note most?", "my notes", "Notebook", nil, cfg, nil,
        { file = "/books/b.epub", title = "B" }, opts)
    return sent, shown
end

TestRunner:test("a notebook chat goes to a trusted provider with sharing off", function()
    override = nil
    local n = notebookChat(trusted(), "ollama", { notebook = true })
    TestRunner:assertEqual(n, 1, "sent")
end)

TestRunner:test("a run option to an untrusted provider asks first (the notebook is on Ask there), nothing sent", function()
    override = nil
    local n, msgs = notebookChat(trusted({ _run_variant = { provider = "openai", model = "gpt-5.5" } }),
        "ollama", { notebook = true })
    TestRunner:assertEqual(n, 0, "not sent")
    TestRunner:assertEqual(#msgs, 1, "one dialog: the question")
    TestRunner:assertTrue((msgs[1].title or ""):find("your notebook", 1, true), "names the notebook")
    TestRunner:assertTrue((msgs[1].title or ""):find("openai", 1, true) or (msgs[1].title or ""):find("OpenAI", 1, true),
        "names the provider the chat goes to")
end)

TestRunner:test("a global Never refuses with a door, nothing sent", function()
    override = nil
    local n, msgs = notebookChat({ enable_notebook_sharing = "never" }, "openai", { notebook = true })
    TestRunner:assertEqual(n, 0, "not sent")
    TestRunner:assertEqual(#msgs, 1, "one dialog: the refusal")
    TestRunner:assertTrue((msgs[1].title or ""):find("Never for all books", 1, true), "names the layer")
end)

TestRunner:test("the book's Never beats a trusted provider; its Allow passes an untrusted one", function()
    override = false
    local n, msgs = notebookChat(trusted(), "ollama", { notebook = true })
    TestRunner:assertEqual(n, 0, "deny")
    TestRunner:assertTrue((msgs[1].title or ""):find("Never for this book", 1, true), "the refusal names the book")
    override = true
    TestRunner:assertEqual((notebookChat(trusted(), "openai", { notebook = true })), 1, "allow")
    override = nil
end)

TestRunner:test("an allowance for this run on the chat's config sends to an untrusted provider", function()
    override = nil
    local f = {}
    require("koassistant.request.privacy_gates").grantOnce(f, "/books/b.epub", { "notebook" })
    TestRunner:assertEqual((notebookChat(f, "openai", { notebook = true })), 1, "sent under the once")
    TestRunner:assertEqual((notebookChat({}, "openai", { notebook = true })), 0, "and not without it")
end)

TestRunner:test("the notebook viewer marks its chat, and the launcher passes the mark on", function()
    local main_src = source("main.lua")
    local viewer = main_src:match("function AskGPT:openNotebookInChatViewer%(.-\nend\n")
    -- the chat gets the notebook without the title line the plugin writes at
    -- its top (tests/unit/test_notebook_naming.lua holds that rule)
    TestRunner:assertTrue(viewer and viewer:find(
        '_buildLaunchChatCallback(document_path, book_title, book_author,\n      Notebook.stripHeader(content), _("Notebook"), { notebook = true })', 1, true),
        "the viewer asks for the notebook check")
    local params_body = main_src:match("\nfunction AskGPT:_buildLaunchChatCallback%((.-)\nend\n")
    TestRunner:assertTrue(params_body, "the launcher")
    local build = assert(load("local configuration, Dialogs, _ = ...\nreturn function(self, " .. params_body .. "\nend",
        "_buildLaunchChatCallback"))
    local got
    local StubDialogs = { launchArtifactChat = function(...) got = { ... } end }
    local make = build({ provider = "ollama", features = {} }, StubDialogs, function(x) return x end)
    local cb = make({ updateConfigFromSettings = function() end, ui = nil },
        "/books/b.epub", "B", "", "my notes", "Notebook", { notebook = true })
    cb("What do I note most?", nil)
    TestRunner:assertTrue(got and got[8] and got[8].notebook == true, "launchArtifactChat receives the mark")
end)

TestRunner:test("the notebook reads as the reader's own notes, an artifact as generated (B403)", function()
    override = nil
    notebookChat(trusted(), "ollama", { notebook = true })
    local first = sent_messages and sent_messages[1] and sent_messages[1].content or ""
    TestRunner:assertTrue(first:find("the reader's own notebook for this work", 1, true), "the notebook's framing")
    TestRunner:assertTrue(first:find("Notebook content:", 1, true), "its label")
    TestRunner:assertTrue(not first:find("previously generated", 1, true), "never an earlier answer")
    TestRunner:assertTrue(first:find("my notes", 1, true), "the notes themselves")
    notebookChat(trusted(), "ollama", nil)
    first = sent_messages and sent_messages[1] and sent_messages[1].content or ""
    TestRunner:assertTrue(first:find("previously generated Notebook artifact", 1, true), "an artifact keeps its framing")
    TestRunner:assertTrue(first:find("Artifact content:", 1, true), "and its label")
end)

TestRunner:test("sharing on sends anywhere; other artifacts are untouched", function()
    TestRunner:assertEqual((notebookChat(trusted({ enable_notebook_sharing = true }), "openai",
        { notebook = true })), 1, "sharing on")
    TestRunner:assertEqual((notebookChat(trusted(), "openai", nil)), 1, "an X-Ray or a pin")
end)

-- ------------------------------------------------------------------- (b)

print("\n  [(b) a reply in a resumed chat]")

TestRunner:test("every attachment message passes the send-time check", function()
    local offenders, sends = {}, 0
    for _idx, rel in ipairs({ "koassistant/ui/dialogs.lua", "koassistant/chat/chat_history_dialog.lua",
            "koassistant/ui/chatgptviewer.lua", "main.lua", "koassistant/request/attachments.lua" }) do
        local n = 0
        for line in source(rel):gmatch("[^\n]*") do
            n = n + 1
            if line:find("addTo(", 1, true) and not line:find("^function ") then
                sends = sends + 1
                if not line:find("forProvider(", 1, true) then offenders[#offenders + 1] = rel .. ":" .. n end
            end
            -- (the message is built in addTo alone)
            if line:find("buildMessage(", 1, true) and not line:find("^function ")
                    and not line:find("= Attachments.buildMessage(list)", 1, true) then
                offenders[#offenders + 1] = rel .. ":" .. n
            end
        end
    end
    TestRunner:assertEqual(table.concat(offenders, ", "), "", "addTo without forProvider")
    TestRunner:assertEqual(sends, 4, "an action, a Send, a reply, a reopened chat's reply")
end)

TestRunner:test("the resumed reply judges the notebook for the provider its overrides chose", function()
    local body = history_src:match("onAskQuestion = function%(self_viewer, question, access_ok, without%)(.-)\n%s*save_callback = ")
    TestRunner:assertTrue(body, "the resumed chat's reply callback")
    local p_over = body:find("applyQuickReplyOverrides(config", 1, true)
    local call = body:match("local attach_kinds = A%.addTo%(history, (A%.forProvider%(A%.getList%(%),.-, ui%)), send_cfg%.features, reply_book%)")
    TestRunner:assertTrue(p_over and call, "both the overrides and the check")
    TestRunner:assertTrue(p_over < body:find(call, 1, true), "the check runs after the overrides")
    local check = assert(load("local A, config, ui = ...; return " .. call, "resumed reply"))
    local list = { { type = "notebook", path = "/books/b.epub" }, { type = "note", text = "x" } }
    A.getList = function() return list end
    override = nil
    local cfg = { provider = "ollama", model = "m", provider_settings = {}, api_params = {},
        features = trusted() }
    TestRunner:assertEqual(#check(A, cfg, nil), 2, "the chat's own trusted provider keeps it")
    cfg.features._session_model = { provider = "openai", model = "gpt-5.5" }
    Dialogs.applyQuickReplyOverrides(cfg, nil)
    TestRunner:assertEqual(cfg.provider, "openai", "the reply goes elsewhere")
    local out = check(A, cfg, nil)
    TestRunner:assertEqual(#out, 1, "the notebook is left out")
    TestRunner:assertEqual(out[1].type, "note", "the rest rides")
    A.getList = saved.getList
end)

-- ------------------------------------------------------------------- (c)

print("\n  [(c) the library Send]")

TestRunner:test("the book list is judged for the provider the Send goes to", function()
    local cond = dialogs_src:match(
        "Auto%-attach library scan data.-local scan_folders_to_use\n%s*if (.-) then\n%s*scan_folders_to_use = ")
    TestRunner:assertTrue(cond, "the catalog condition")
    local cond_fn = assert(load("local lib_features, send_rv, configuration = ...; return " .. cond,
        "library catalog"))
    local function allowed(lib, rv, c) return cond_fn(lib, rv, c) end
    local lib = { enable_library_scanning = false, trusted_providers = { "ollama" } }
    local function cfg(provider, f) return { provider = provider, features = f or {} } end
    TestRunner:assertTrue(allowed(lib, nil, cfg("ollama")), "trusted provider, no re-point")
    TestRunner:assertFalse(allowed(lib, { provider = "openai", model = "gpt-5.5" }, cfg("ollama")),
        "Send's long-press to an untrusted provider")
    TestRunner:assertFalse(allowed(lib, nil, cfg("ollama",
        { _session_model = { provider = "openai", model = "gpt-5.5" } })), "a ⚡ pick")
    TestRunner:assertTrue(allowed(lib, { provider = "ollama" }, cfg("openai")), "re-pointed to trusted")
    TestRunner:assertTrue(allowed({ enable_library_scanning = true }, { provider = "openai" },
        cfg("openai")), "scanning on")
    TestRunner:assertFalse(cond:find("library_toggle_on", 1, true), "no judgment from the dialog's opening")
    local block = dialogs_src:match("Auto%-attach library scan data(.-)if scan_folders_to_use and #scan_folders_to_use")
    TestRunner:assertTrue(block:find("elseif library_toggle_on", 1, true)
        and block:find("Your library scan was left out", 1, true),
        "a list the dialog offered and this Send drops is named, never dropped silently")
    TestRunner:assertTrue(block:find(".book_list ~= false then", 1, true),
        "except after the question's Continue without: the reader chose (2026-10-20)")
end)

TestRunner:test("the position line is judged for the provider the Send goes to (the sweep of 2026-11-06)", function()
    local expr = dialogs_src:match(
        "local function appendSendPosition%(%).-allows%(\"position\",%s*{ features = configuration%.features or {},%s*provider = (.-) }%) then")
    TestRunner:assertTrue(expr, "the position gate's provider")
    local pick = assert(load("local send_rv, configuration = ...; return " .. expr, "position provider"))
    local cfg = { provider = "ollama", features = { provider = "ollama" } }
    TestRunner:assertEqual(pick({ provider = "openai", model = "gpt-5.5" }, cfg), "openai", "the Send's long-press pick")
    TestRunner:assertEqual(pick(nil, cfg), "ollama", "no pick: the dialog's provider")
    local Gates = require("koassistant.request.privacy_gates")
    local f = { enable_basic_stats = false, trusted_providers = { "ollama" } }
    TestRunner:assertTrue(Gates.allows("position", { features = f, provider = "ollama" }), "trusted: the line goes")
    TestRunner:assertFalse(Gates.allows("position", { features = f, provider = "openai" }), "re-pointed to an untrusted provider: it does not")
end)

-- ------------------------------------------------------------------- (d)

print("\n  [(d) X-Ray chat highlights]")

TestRunner:test("the highlights rule: the book's override, then sharing, then trust", function()
    local f = trusted()
    TestRunner:assertTrue(A.highlightsAllowed(f, "ollama", nil), "trusted")
    TestRunner:assertFalse(A.highlightsAllowed(f, "openai", nil), "untrusted, sharing off")
    TestRunner:assertTrue(A.highlightsAllowed(trusted({ enable_annotations_sharing = true }), "openai", nil),
        "annotations sharing covers highlights")
    TestRunner:assertFalse(A.highlightsAllowed(f, "ollama", false), "deny beats trust")
    TestRunner:assertTrue(A.highlightsAllowed(f, "openai", true), "the book's allow")
end)

local ENTRY = "Anna: a teacher in the village."
local BLOCK = "\n\n" .. "Your highlights:" .. "\n" .. "\n> Anna smiled." .. "\n> Anna left."
local FULL = ENTRY .. BLOCK

TestRunner:test("the block is cut for a provider that may not have it, nothing else changes", function()
    local f = trusted({ _xray_chat_highlights = { block = BLOCK } })
    TestRunner:assertEqual(A.xrayChatTextFor(FULL, f, "ollama"), FULL, "byte-identical when allowed")
    TestRunner:assertEqual(A.xrayChatTextFor(FULL, f, "openai"), ENTRY, "cut")
    TestRunner:assertEqual(A.xrayChatTextFor(ENTRY, f, "openai"), ENTRY, "no block, no change")
    TestRunner:assertEqual(A.xrayChatTextFor(FULL, trusted(), "openai"), FULL, "no record, no change")
    f._xray_chat_highlights.override = true
    TestRunner:assertEqual(A.xrayChatTextFor(FULL, f, "openai"), FULL, "the book's allow")
end)

-- The browser's side: "Chat about this" hands the record to the chat's config
local stubbed = {}
for _idx, name in ipairs({ "ui/event", "ui/widget/menu", "ui/widget/textviewer" }) do
    if not package.loaded[name] then
        stubbed[#stubbed + 1] = name
        local C = {}
        function C:new(o) return setmetatable(o or {}, { __index = self }) end
        function C:extend(o) return setmetatable(o or {}, { __index = self }) end
        package.loaded[name] = C
    end
end
local had_browser = package.loaded["koassistant.xray.xray_browser"]
local XrayBrowser = require("koassistant.xray.xray_browser")

-- the entry's text as the page hands it over, no other book in it
-- (test_other_books_words.lua has the ones with)
local DETAIL = { text = FULL, books = {}, without = function() error("no book to leave out") end }

local function chatAbout(features, entity)
    local captured
    Dialogs.showChatGPTDialog = function(_ui, text, config) captured = { text = text, config = config } end
    XrayBrowser.chatAboutItem({
        metadata = { configuration = { provider = "ollama", features = features }, title = "B" },
    }, DETAIL, entity)
    Dialogs.showChatGPTDialog = saved.showChatGPTDialog
    return captured
end

TestRunner:test("Chat about this hands the block to the chat, and the page builds it as appended", function()
    TestRunner:assertTrue(browser_src:find("chat_text = chat_text .. hl_record.block", 1, true),
        "the page appends exactly the recorded block")
    TestRunner:assertTrue(browser_src:find("highlights = hl_record,", 1, true), "and passes it on")
    local rec = { block = BLOCK }
    local got = chatAbout(trusted(), { name = "Anna", category = "people", highlights = rec })
    TestRunner:assertEqual(got.text, FULL, "the chat's text is unchanged")
    TestRunner:assertEqual(got.config.features._xray_chat_highlights, rec, "the record rides the chat")
    TestRunner:assertEqual(A.xrayChatTextFor(got.text, got.config.features, "openai"), ENTRY,
        "and an untrusted send drops the block")
    local stale = chatAbout(trusted({ _xray_chat_highlights = rec }), { name = "Bo", category = "people" })
    TestRunner:assertEqual(stale.config.features._xray_chat_highlights, nil, "a fresh chat never names a stale block")
end)

-- B839: opening the chat sends nothing and asks nothing (the maintainer of
-- the same question at Continue Chat, 2026-12-03: "we are being forced to
-- agree to something ... just to open a chat"). What the entry was built from
-- is asked for where the entry is sent: the input window's Send and the
-- dispatch of an action run from it.
TestRunner:test("Chat about this opens the chat and asks nothing, whatever the book's text is set to", function()
    shown = {}
    local captured
    Dialogs.showChatGPTDialog = function(_ui, text, config) captured = { text = text, config = config } end
    XrayBrowser.chatAboutItem({
        metadata = { configuration = { provider = "openai", features = {} }, title = "B",
            used_book_text = true, used_highlights = true },
    }, DETAIL, { name = "Anna", category = "people", highlights = { block = BLOCK } })
    Dialogs.showChatGPTDialog = saved.showChatGPTDialog
    TestRunner:assertTrue(captured ~= nil, "the input window opens at once, the book's text on Ask")
    TestRunner:assertEqual(#shown, 0, "no question")
    TestRunner:assertEqual(captured.config.features._data_once, nil, "and no allowance given before anything is sent")
    TestRunner:assertEqual(table.concat(captured.config.features._xray_chat_kinds, ","), "book_text,highlights",
        "what the X-Ray was built from rides the chat, for the question at its Send")
    local a = assert(browser_src:find("function XrayBrowser:chatAboutItem(", 1, true))
    local body = browser_src:sub(a, browser_src:find("\nfunction XrayBrowser", a + 10, true))
    TestRunner:assertTrue(body:find("withAccess", 1, true) == nil, "nothing in the opener asks")
end)

TestRunner:test("what a chat about an X-Ray entry sends: the entry required, its highlights block optional", function()
    local DA = require("koassistant.ui.data_access")
    local function list(kinds)
        local out = {}
        for _i, k in ipairs(kinds or {}) do out[#out + 1] = k.kind .. (k.required and "!" or "?") end
        return table.concat(out, " ")
    end
    local kinds, amounts = DA.xrayChatKinds({ _xray_context_prefix = "(Note: ...)", _xray_chat_kinds = { "book_text" },
        _xray_chat_highlights = { block = BLOCK } })
    TestRunner:assertEqual(list(kinds), "book_text! highlights?")
    TestRunner:assertEqual(amounts.book_text, "this X-Ray entry, built from the book's text")
    TestRunner:assertEqual(amounts.highlights, "your highlights that mention this entry")
    -- an X-Ray built with the highlights: required once, never a second optional line
    kinds = DA.xrayChatKinds({ _xray_context_prefix = "x", _xray_chat_kinds = { "book_text", "highlights" },
        _xray_chat_highlights = { block = BLOCK } })
    TestRunner:assertEqual(list(kinds), "book_text! highlights!")
    -- no highlights on the entry's page
    kinds = DA.xrayChatKinds({ _xray_context_prefix = "x", _xray_chat_kinds = { "book_text" } })
    TestRunner:assertEqual(list(kinds), "book_text!")
    -- not an X-Ray chat; a chat about text selected in a window with none of the
    -- window's text to send (with text: the window's own kinds, optional,
    -- test_window_chat.lua); nothing recorded
    TestRunner:assertEqual(DA.xrayChatKinds({ _xray_chat_kinds = { "book_text" } }), nil)
    TestRunner:assertEqual(DA.xrayChatKinds({ _xray_context_prefix = "x", _window_chat = { kind = "xray" },
        _xray_chat_kinds = { "book_text" } }), nil)
    TestRunner:assertEqual(DA.xrayChatKinds({ _xray_context_prefix = "x" }), nil)
    TestRunner:assertEqual(DA.xrayChatKinds(nil), nil)
    -- the Send's own question reads it, with what the dialog holds
    local s = assert(dialogs_src:find('local xr_kinds, xr_amounts = require("koassistant.ui.data_access").xrayChatKinds(', 1, true))
    local asker = assert(dialogs_src:find("if not configuration.features._data_send_asked then", 1, true))
    local ask = assert(dialogs_src:find('require("koassistant.ui.data_access").askForMessage(plugin, {', asker, true))
    TestRunner:assertTrue(asker < s and s < ask, "inside the Send's one question, before it is asked")
end)

TestRunner:test("an action run from the X-Ray chat asks for the entry at its dispatch, for the entry's book", function()
    local DA = require("koassistant.ui.data_access")
    local action = { id = "explain_entry", text = "Explain", prompt = "Explain this: {highlighted_text}" }
    local function lastText(list)
        local w = list[#list]
        return tostring(w and (w.title or w.text) or "")
    end
    local function dispatch(features)
        shown = {}
        local ran = 0
        features.book_metadata = { file = "/books/b.epub", title = "B" }
        local asked = DA.askForDispatch(nil, action, features, nil, { provider = "openai", features = features },
            function() ran = ran + 1 end)
        return asked, ran, shown
    end
    local function entry(over)
        local f = { _xray_context_prefix = "(Note: ...)", _xray_chat_kinds = { "book_text" },
            _xray_entry_book = "/books/b.epub" }
        for k, v in pairs(over or {}) do f[k] = v end
        return f
    end
    -- the book's text on Ask: the question, naming the entry
    local asked, ran, dialogs = dispatch(entry())
    TestRunner:assertEqual(asked, true, "asked before the run")
    TestRunner:assertEqual(ran, 0)
    TestRunner:assertTrue(lastText(dialogs):find("this X-Ray entry, built from the book's text", 1, true) ~= nil, lastText(dialogs))
    -- allowed for all books, or allowed once in this chat: no question
    asked = dispatch(entry({ enable_book_text_extraction = true }))
    TestRunner:assertEqual(asked, false)
    asked = dispatch(entry({ _data_once = { book = "/books/b.epub", kinds = { book_text = true } } }))
    TestRunner:assertEqual(asked, false, "the Send's Allow once covers the chat's actions")
    -- Never: refused, with the door
    asked, ran, dialogs = dispatch(entry({ enable_book_text_extraction = "never" }))
    TestRunner:assertEqual(asked, true)
    TestRunner:assertEqual(ran, 0)
    TestRunner:assertTrue(lastText(dialogs):find("Never", 1, true) ~= nil, lastText(dialogs))
    -- the same action outside an X-Ray chat, and on text selected in a window: nothing of the entry's to ask
    asked = dispatch({})
    TestRunner:assertEqual(asked, false)
    asked = dispatch(entry({ _window_chat = { kind = "xray" } }))
    TestRunner:assertEqual(asked, false, "a window's selection: the window's text is optional, its chip asks")
end)

-- Found in the real app with B846 (a quick action on another book's X-Ray
-- page asked, and after Allow once asked again): the dispatch's question went
-- by the OPEN book for every highlight-shaped request, also for one that names
-- its own book (words selected in a window of another book: B829). Its
-- allowance was then the open book's, which the run for the other book never
-- found.
TestRunner:test("an action on words selected in ANOTHER book's window is asked about for that book, and its Allow once holds", function()
    local DA = require("koassistant.ui.data_access")
    local WindowChat = require("koassistant.ui.window_chat")
    local action = { id = "explain_words", text = "Quick Explain", prompt = "Explain this: {highlighted_text}" }
    local ui = { document = { file = "/books/open.epub" } }
    local function features(over)
        local f = { _xray_entry_book = "/books/b.epub", _xray_context_prefix = "(Note: ...)" }
        f._window_chat = WindowChat.describe({ kind = "xray",
            text = "A stone house on the east road. Travellers pay their toll there before the harbour.",
            kinds = { "book_text" } }, "stone house", "auto")
        for k, v in pairs(over or {}) do f[k] = v end
        return f
    end
    local runs = 0
    local function dispatch(f)
        shown = {}
        local asked = DA.askForDispatch(nil, action, f, ui, { provider = "openai", features = f },
            function() runs = runs + 1 end)
        return asked, shown
    end
    local function tap(dialog, label)
        for _i, row in ipairs(dialog.buttons or {}) do
            for _j, b in ipairs(row) do
                if b.text == label then
                    b.callback()
                    return true
                end
            end
        end
        return false
    end
    -- the other book's text on Ask: asked, with the open book's reader on screen
    local f = features()
    local asked, dialogs = dispatch(f)
    TestRunner:assertEqual(asked, true)
    TestRunner:assertEqual(runs, 0)
    local question = dialogs[#dialogs]
    TestRunner:assertTrue(tostring(question.title):find("this X-Ray entry, built from the book's text", 1, true) ~= nil,
        tostring(question.title))
    -- Allow once: the run starts, and the allowance is the WINDOW's book's
    TestRunner:assertTrue(tap(question, "Allow once"), "the question offers Allow once")
    TestRunner:assertEqual(runs, 1, "the run goes on")
    TestRunner:assertEqual(f._data_once and f._data_once.book, "/books/b.epub", "granted for the book the words belong to")
    -- the dispatch's re-entry finds it: no second question
    asked = dispatch(f)
    TestRunner:assertEqual(asked, false, "not asked twice")
    -- an allowance for the open book is none for the window's book
    asked = dispatch(features({ _data_once = { book = "/books/open.epub", kinds = { book_text = true } } }))
    TestRunner:assertEqual(asked, true)
    -- allowed for the window's book in its own settings would be read from that book: here, for all books
    asked = dispatch(features({ enable_book_text_extraction = true }))
    TestRunner:assertEqual(asked, false)
    -- a general chat's window (no book): judged with no book, an allowance without a book holds
    local g = features({ _xray_entry_book = false })
    g._window_chat.kind = "chat"
    asked, dialogs = dispatch(g)
    TestRunner:assertEqual(asked, true)
    TestRunner:assertTrue(tap(dialogs[#dialogs], "Allow once"))
    TestRunner:assertEqual(g._data_once and g._data_once.book, nil, "no book to grant it for")
    asked = dispatch(g)
    TestRunner:assertEqual(asked, false)
    -- a plain highlight request (the key unset) still goes by the open book
    local plain = { _data_once = { book = "/books/open.epub", kinds = { book_text = true } } }
    asked = DA.askForDispatch(nil, { id = "x", text = "X", prompt = "Do {highlighted_text}\n{book_text_section}", use_book_text = true },
        plain, ui, { provider = "openai", features = plain }, function() end)
    TestRunner:assertEqual(asked, false, "the open book's allowance covers a highlight of the open book")
    -- the funnel reads the one function that says whose a highlight-shaped request is
    local src = source("koassistant/ui/data_access.lua")
    TestRunner:assertTrue(src:find('path = require("koassistant.books.book_settings").highlightRunBook(cf, ui)', 1, true) ~= nil)
end)

TestRunner:test("the freeform Send judges the block for its own provider", function()
    local expr = dialogs_src:match(
        "if xray_context_prefix then\n%s*sel_text = (require%(\"koassistant.request.attachments\"%)%.xrayChatTextFor%(.-%))\n%s*end\n%s*if not picture then table%.insert%(parts, '\"' %.%. sel_text")
    TestRunner:assertTrue(expr, "the Send's selected-text expression")
    local text_for = assert(load("local highlighted_text, configuration, send_rv = ...; return " .. expr,
        "freeform Send"))
    local function cfg(f) return { provider = "ollama", features = f } end
    local rec = { block = BLOCK }
    TestRunner:assertEqual(text_for(FULL, cfg(trusted({ _xray_chat_highlights = rec })), nil), FULL,
        "the chat's trusted provider")
    TestRunner:assertEqual(text_for(FULL, cfg(trusted({ _xray_chat_highlights = rec })),
        { provider = "openai", model = "gpt-5.5" }), ENTRY, "Send's long-press elsewhere")
    TestRunner:assertEqual(text_for(FULL, cfg(trusted({ _xray_chat_highlights = rec,
        _session_model = { provider = "openai", model = "gpt-5.5" } })), nil), ENTRY, "a ⚡ pick")
end)

TestRunner:test("an action from the X-Ray chat judges the block for the action's provider", function()
    local p_eff = dialogs_src:find("local effective_provider = effectiveDispatchProvider(", 1, true)
    local p_cut = dialogs_src:find("if xray_prefix then\n        message_data.highlighted_text = require(\"koassistant.request.attachments\").xrayChatTextFor(\n            message_data.highlighted_text, temp_config.features or {}, effective_provider, ui)", 1, true)
    local p_build = dialogs_src:find("buildConsolidatedMessage(prompt, context, message_data", 1, true)
    TestRunner:assertTrue(p_eff and p_cut and p_build, "all three")
    TestRunner:assertTrue(p_eff < p_cut and p_cut < p_build, "after the dispatch provider, before the message")
end)

-- ------------------------------------------------------------------- cleanup

-- ------------------------------------------------------------------- (e)

print("\n  [(e) a chat about a text-built artifact]")

local function artifactChat(features, provider, opts)
    sent, shown = 0, {}
    local cfg = { provider = provider, model = "m", provider_settings = {}, features = features }
    Dialogs.launchArtifactChat("Why?", "summary text", "Summary", nil, cfg, nil,
        { file = "/books/b.epub", title = "B" }, opts)
    return sent, shown
end

local function lastText(dialogs)
    local w = dialogs[#dialogs]
    return tostring(w and (w.title or w.text) or "")
end

TestRunner:test("a text-built artifact on Ask asks first, nothing sent", function()
    local n, dialogs = artifactChat({}, "openai", { stamps = { used_book_text = true } })
    TestRunner:assertEqual(n, 0, "nothing sent before the answer")
    TestRunner:assertTrue(lastText(dialogs):find("Chat about this Summary", 1, true) ~= nil, "the question names the chat: " .. lastText(dialogs))
end)

TestRunner:test("a text-built artifact under a global Never is refused, nothing sent", function()
    local n, dialogs = artifactChat({ enable_book_text_extraction = "never" }, "openai", { stamps = { used_book_text = true } })
    TestRunner:assertEqual(n, 0)
    TestRunner:assertTrue(lastText(dialogs):find("Never", 1, true) ~= nil, "a refusal naming Never: " .. lastText(dialogs))
end)

-- B839: the question comes over the box the reader typed in, and nothing
-- closes before it is answered: a Cancel keeps the typed words and the window
TestRunner:test("a saved result's chat closes its box and window only once its question is answered", function()
    local closed, cancelled = 0, 0
    local function hooks() return { stamps = { used_book_text = true },
        before_send = function() closed = closed + 1 end, on_cancel = function() cancelled = cancelled + 1 end } end
    local schedule = UIManager.scheduleIn
    UIManager.scheduleIn = function(_self, _t, fn) fn() end
    -- on Ask: the question, the caller's windows still open, nothing sent
    local n, dialogs = artifactChat({}, "openai", hooks())
    TestRunner:assertEqual(n, 0)
    TestRunner:assertEqual(closed, 0, "nothing closed while the question is up")
    local cancel
    for _i, row in ipairs(dialogs[#dialogs].buttons or {}) do
        for _j, b in ipairs(row) do
            if b.text == "Cancel" then cancel = b end
        end
    end
    TestRunner:assertTrue(cancel ~= nil, "the question's Cancel")
    cancel.callback()
    TestRunner:assertEqual(cancelled, 1, "the caller hears the Cancel")
    TestRunner:assertEqual(closed, 0, "and keeps its box and window")
    TestRunner:assertEqual(sent, 0)
    -- nothing to ask: closed once, then sent
    n = artifactChat({ enable_book_text_extraction = true }, "openai", hooks())
    TestRunner:assertEqual(closed, 1, "closed once, before the request")
    TestRunner:assertEqual(n, 1, "and sent")
    UIManager.scheduleIn = schedule
    -- the callback hands each launch options of its own (a second try from the same window asks again)
    local main = source("main.lua")
    TestRunner:assertTrue(main:find("call_opts.notebook_asked, call_opts.stamps_asked = nil, nil", 1, true) ~= nil)
    TestRunner:assertTrue(main:find("call_opts.before_send, call_opts.on_cancel = hooks.proceed, hooks.cancelled", 1, true) ~= nil)
    -- and the result's window keeps its box open until then
    local viewer = source("koassistant/ui/chatgptviewer.lua")
    local a = assert(viewer:find("local function launch(run_variant)", 1, true))
    local body = viewer:sub(a, viewer:find("chat_input = InputDialog:new{", a, true))
    local call = assert(body:find("artifact_viewer.on_launch_chat(input_text, run_variant, {", 1, true))
    local close = assert(body:find("proceed = function()\n              UIManager:close(chat_input)\n              artifact_viewer:onClose()", 1, true))
    TestRunner:assertTrue(close > call, "the box and the window close from inside the launch, once it may send")
end)

TestRunner:test("an artifact built without text, or text allowed, sends without a question", function()
    local n = artifactChat({}, "openai", { stamps = { used_book_text = false } })
    TestRunner:assertEqual(n, 1, "no text stamp: sent")
    n = artifactChat({ enable_book_text_extraction = true }, "openai", { stamps = { used_book_text = true } })
    TestRunner:assertEqual(n, 1, "Allow: sent")
    n = artifactChat({ _data_once = { book = "/books/b.epub", kinds = { book_text = true } } }, "openai",
        { stamps = { used_book_text = true } })
    TestRunner:assertEqual(n, 1, "the run's allowance on the chat's config: sent")
end)

TestRunner:test("the source popup's Allow once rides into every scope's run and never stays on the shared config", function()
    local info = debug.getinfo(1, "S")
    local here = info.source:match("@?(.*)"):match("(.+)/[^/]+$") or "."
    local f = assert(io.open(here .. "/../../main.lua", "r"))
    local src = f:read("*a")
    f:close()
    -- the five picks of part of the work are one function's five returns (the
    -- run each one starts, read again after the question: its allowance is in
    -- the options by then), and one call starts the run from them
    local a = src:find("local function sectionPick()", 1, true)
    local b = src:find("THE FUNNEL", a, true) or src:find("\n    end\n  end\nend\n", a, true)
    local body = src:sub(a, (src:find("local DA = require(\"koassistant.ui.data_access\")", a, true)))
    local picks = body:sub(1, (body:find("\n            end\n", 1, true)))
    local returns, carried = 0, 0
    for _line in picks:gmatch("\n%s+return [^\n]+") do returns = returns + 1 end
    for _hit in picks:gmatch("data_once = state%.data_once") do carried = carried + 1 end
    TestRunner:assertEqual(returns, 5, "the five scope branches found")
    TestRunner:assertEqual(carried, returns, "every section-path run carries the popup's allowance")
    local runs = 0
    for _call in body:gmatch("_executeSectionAction%(") do runs = runs + 1 end
    TestRunner:assertEqual(runs, 1, "one call starts a section's run")
    local go = assert(body:find("local function continueWithAction()", 1, true), "the function the question leads to")
    local read = body:find("local section_entry, section_label, section_opts = sectionPick()", go, true)
    local start = body:find("self_ref:_executeSectionAction(action, action_id, section_entry, section_label, section_opts)", go, true)
    TestRunner:assertTrue(read ~= nil and start ~= nil and read < start,
        "from the pick as it is read after the question")
    local asker = src:sub(a, b)
    TestRunner:assertTrue(asker:find("local da_target = runTarget()", 1, true) ~= nil,
        "where the run goes, asked again at the Run button")
    TestRunner:assertTrue(asker:find("features = da_target.features, ui = self_ref.ui,", 1, true) ~= nil,
        "the question's features table is a copy, so its once-grant never lingers on the shared config")
    TestRunner:assertTrue(asker:find("provider = da_target.provider,", 1, true) ~= nil, "and it names that provider")
    -- the copy itself: the shared table with the window's part and the run option the popup was opened
    -- with, so the question names the company the run goes to (B1003), and the shared table untouched
    local popup = src:sub((src:find("\nfunction AskGPT:_showUnifiedActionPopup(", 1, true)))
    local copy = assert(popup:match("\n  (local function runTarget%(%)\n.-\n  end)\n"), "runTarget")
    require("koassistant.ui.dialogs")
    local GEMINI = { provider = "gemini", model = "gemini-x" }
    local shared = { provider = "anthropic", model = "claude-x",
        features = { is_book_context = true, _session_book_info = true, _run_variant = { quick = true } } }
    local function run(opts, action)
        return assert(load("local configuration, opts, action, self_ref = ...\n" .. copy .. "\nreturn runTarget()", "runTarget"))(
            shared, opts, action or { id = "a" }, { ui = nil })
    end
    local to = run({ run_variant = GEMINI, from_window = { state = { _session_book_info = false } } })
    TestRunner:assertEqual(to.provider, "gemini", "a model picked at a long press: its company")
    TestRunner:assertEqual(to.features._run_variant, GEMINI, "the run option")
    TestRunner:assertEqual(to.features._session_book_info, false, "the window's switch")
    TestRunner:assertEqual(to.features.is_book_context, true, "over the shared settings")
    to = run({})
    TestRunner:assertEqual(to.provider, "anthropic", "nothing picked: the usual one")
    TestRunner:assertEqual(to.features._run_variant, nil, "no option: none, whatever another run left on the shared table")
    TestRunner:assertEqual(to.features._session_book_info, nil, "no window: none either")
    TestRunner:assertEqual(run({}, { id = "a", provider = "openai", model = "gpt-x" }).provider, "openai",
        "the action's own model: its company (B1012)")
    TestRunner:assertEqual(shared.features._session_book_info, true, "the shared table is not written")
    TestRunner:assertEqual(shared.features._run_variant.quick, true)
end)

-- ------------------------------------------------------------------- (f)

print("\n  [(f) the Ctx chip of the input window on a selection]")

-- The chip counted the sentence around the selection ("Ctx (1)") while that
-- text was set to Never and the Send left it out (B915). Its own lines, cut
-- from the source and run on the real gates.
TestRunner:test("the Ctx chip counts the text around the selection only where the Send may send it", function()
    local block = dialogs_src:match("(local function sendProvider%(%)\n.-)\n%s*local function pickMode%(%)")
    TestRunner:assertTrue(block, "the chip's count and label")
    local chip = assert(load(
        "local feats, configuration, document_path, ui_instance, mode, enable_emoji, _, T = ...\n"
        .. block .. "\nreturn label, nearbyNever()", "the Ctx chip"))
    local function label(features, provider, mode, emoji)
        return chip(features, { provider = provider, features = features }, nil, nil, mode, emoji,
            function(s) return s end, function(s, a) return (s:gsub("%%1", tostring(a))) end)
    end
    local Gates = require("koassistant.request.privacy_gates")
    local KEY = Gates.GLOBAL_KEY.nearby_text
    TestRunner:assertEqual(label({}, "openai", "sentence"), "Ctx (1)", "as shipped the sentence goes along")
    TestRunner:assertEqual(label({}, "openai", "none"), "Ctx off", "the mode Off")
    local never = { [KEY] = "never" }
    local text, is_never = label(never, "openai", "sentence")
    TestRunner:assertEqual(text, "Ctx off", "Never: nothing around the selection goes, so none is counted")
    TestRunner:assertEqual(is_never, true)
    TestRunner:assertFalse(Gates.allows("nearby_text", Gates.context(never, "openai", {})), "the Send's own gate")
    TestRunner:assertEqual(label(never, "openai", "paragraph"), "Ctx off")
    TestRunner:assertEqual(label({ [KEY] = "ask" }, "openai", "sentence"), "Ctx (1)", "on Ask it counts: the Send asks")
    -- book text picked beside the selection is another kind and still counts
    TestRunner:assertEqual(label({ [KEY] = "never", _session_scope = { kind = "page" } }, "openai", "sentence"), "Ctx (1)")
    TestRunner:assertEqual(label({ _session_scope = { kind = "page" } }, "openai", "sentence"), "Ctx (2)")
    -- judged for the provider the Send goes to: a trusted provider has its own value
    local trusted = { [KEY] = "never", trusted_providers = { "ollama" } }
    TestRunner:assertEqual(label(trusted, "ollama", "sentence"), "Ctx (1)", "the trusted column allows it")
    trusted._session_model = { provider = "openai", model = "gpt-5.5" }
    TestRunner:assertEqual(label(trusted, "ollama", "sentence"), "Ctx off", "a pick of another provider's model: Never again")
    -- the emoji labels count the same way
    TestRunner:assertTrue(label(never, "openai", "sentence", true):find("OFF", 1, true) ~= nil)
    -- and a pick under Never goes to the one question, which refuses with its door
    local pick = dialogs_src:match("local function setMode%(m%)(.-)\n%s*%-%- The picked numbered mode")
    TestRunner:assertTrue(pick and pick:find("if never and m ~= \"none\" then", 1, true) ~= nil, "the pick's Never branch")
    TestRunner:assertTrue(pick:find('require("koassistant.ui.data_access").withAccess(plugin, nil, {', 1, true) ~= nil
        and pick:find('kinds = { { kind = "nearby_text", required = true } }', 1, true) ~= nil,
        "asked through DataAccess.withAccess as a required kind")
end)

-- The Scope chip's picker judged its rows for the window's provider, where the
-- Send judges for the provider it goes to (B970): with a model picked for the
-- chat on another provider, a row was refused that the Send would carry, or
-- offered and then refused at the Send. The provider as the window's own line
-- hands it to the list, cut from the source; the list's question on the real
-- gates (what its rows then do: test_book_part).
TestRunner:test("the Scope chip's picker judges its rows for the provider the Send goes to", function()
    local block = dialogs_src:match(
        "local function pickScope%(on_left%)\n.-(provider = require%(\"koassistant%.ui%.dialogs\"%)%.effectiveDispatchProvider%(.-%)),\n%s*protected = ")
    TestRunner:assertTrue(block, "the provider the window hands to the list")
    local to = assert(load("local feats, configuration = ...\nreturn ({ " .. block .. " }).provider", "the scope picker"))
    local list = source("koassistant/ui/book_part.lua"):match("\nfunction BookPart%.show%(.-\nend\n")
    TestRunner:assertTrue(list:find("Gates.context(features, opts.provider, { path = opts.path, ui = ui })", 1, true) ~= nil,
        "which judges by it")
    TestRunner:assertEqual(select(2, list:gsub("Gates%.context%(", "")), 1, "the page and the text by the same")
    local Gates = require("koassistant.request.privacy_gates")
    local function rows(features, provider)
        local goes_to = to(features, { provider = provider, features = features })
        return Gates.usable("book_text", Gates.context(features, goes_to, {})), goes_to
    end
    local KEY = Gates.GLOBAL_KEY.book_text
    TestRunner:assertEqual(rows({}, "openai"), true, "as shipped (Ask) the rows are offered: the Send asks")
    TestRunner:assertEqual(rows({ [KEY] = "never" }, "openai"), false, "Never: the rows explain instead")
    -- a trusted provider has its own value
    local trusted = { [KEY] = "never", trusted_providers = { "ollama" } }
    TestRunner:assertEqual(rows(trusted, "ollama"), true, "the window's provider is trusted")
    -- A: a model of another provider picked for this chat. B: the picker
    trusted._session_model = { provider = "openai", model = "gpt-5.5" }
    local consent, provider = rows(trusted, "ollama")
    TestRunner:assertEqual(provider, "openai", "the Send goes to the picked model's provider")
    TestRunner:assertEqual(consent, false, "where book text is Never: the rows are not offered")
    TestRunner:assertFalse(Gates.usable("book_text", Gates.context(trusted, "openai", {})), "as the Send's own gate says")
    -- and the other way round: the window's provider refuses, the picked one is trusted
    local other = { [KEY] = "never", trusted_providers = { "ollama" }, _session_model = { provider = "ollama", model = "x" } }
    TestRunner:assertEqual(rows(other, "openai"), true, "a trusted provider's model picked for the chat: offered")
end)

-- ------------------------------------------------------------------- (g)

print("\n  [(g) what was allowed once goes with the action it was allowed for]")

-- A dispatch takes "Allow once" off the configuration it was handed as it
-- starts, and the run's own copy keeps it. Two checks that come later read the
-- first (B999): a notebook attached in the input window with Allow once was
-- left out of every action run there ("Your notebook was left out: it is not
-- allowed for this provider."), and the highlights allowed once in a chat
-- about an X-Ray entry were cut from the action without a word. The real
-- dispatch here, up to the messages that would be sent.
do
    local dispatch = upvalue(Dialogs.executeDirectAction, "handlePredefinedPrompt")
    local Gates = require("koassistant.request.privacy_gates")
    local BOOK = "/books/b.epub"
    local doc = { info = { number_of_pages = 30, has_pages = false }, file = BOOK }
    function doc.getXPointer() return "xp_p5" end
    function doc.getPageFromXPointer() return 5 end
    function doc.getVisiblePageCount() return 1 end
    local ui = { document = doc, doc_props = { title = "B" }, view = { view_mode = "page", state = { page = 5 } } }
    local plugin = { ui = ui, settings = { readSetting = function() return {} end } }
    local explain = { id = "explain", text = "Explain", context = "highlight",
        prompt = "Explain this passage:\n\n{highlighted_text}" }

    -- the messages of one run, and what the reader was shown
    local function run(features, text, allowed)
        shown, sent, sent_messages = {}, 0, nil
        if allowed then Gates.grantOnce(features, BOOK, allowed) end
        dispatch(explain, text, ui, { provider = "openai", model = "m", provider_settings = {}, features = features },
            nil, plugin, nil, function() end)
        local all = {}
        for _idx, m in ipairs(sent_messages or {}) do all[#all + 1] = m.content end
        return table.concat(all, "\n----\n"), shown[1] and (shown[1].text or shown[1].title), features
    end

    TestRunner:test("an attached notebook allowed once goes with the action", function()
        override = nil
        local staged = { { type = "notebook", path = BOOK, text = "MY NOTES", book_title = "B" } }
        A.getList = function() return staged end
        local text, notice, source = run({ _attachments_active = true }, "a passage", { "notebook" })
        TestRunner:assertEqual(sent, 1, "sent")
        TestRunner:assertTrue(text:find("MY NOTES", 1, true) ~= nil, "the notebook goes along")
        TestRunner:assertEqual(notice, nil, "and nothing says it was left out")
        TestRunner:assertEqual(source._data_once, nil, "the allowance is off the configuration the run was started with")
        -- without the allowance nothing goes: the run asks for it (B1025, test_attach_asks)
        text, notice = run({ _attachments_active = true }, "a passage")
        TestRunner:assertEqual(sent, 0, "never without it")
        TestRunner:assertTrue(notice and notice:find("your notebook for this book", 1, true) ~= nil, tostring(notice))
        A.getList = saved.getList
    end)

    TestRunner:test("an X-Ray entry's highlights allowed once go with the action run from its chat", function()
        local function chat()
            return { _xray_context_prefix = "(Note: ...)", _xray_entry_book = BOOK,
                book_metadata = { file = BOOK, title = "B" },
                _xray_chat_kinds = { "book_text" }, _xray_chat_highlights = { block = BLOCK } }
        end
        local text = run(chat(), FULL, { "book_text", "highlights" })
        TestRunner:assertEqual(sent, 1, "sent")
        TestRunner:assertTrue(text:find("Anna smiled", 1, true) ~= nil, "the highlights go along")
        text = run(chat(), FULL, { "book_text", highlights = false })
        TestRunner:assertEqual(sent, 1, "sent")
        TestRunner:assertTrue(text:find(ENTRY, 1, true) ~= nil, "the entry")
        TestRunner:assertEqual(text:find("Anna smiled", 1, true), nil, "Continue without: not the highlights")
    end)
end

UIManager.show = saved.show
BTR.queryWith = saved.queryWith
SDS.resolve = saved.resolve
A.notebookOverrideFor = saved.override
A.getList = saved.getList
Dialogs.showChatGPTDialog = saved.showChatGPTDialog
package.loaded["koassistant.xray.xray_browser"] = had_browser
for _idx, name in ipairs(stubbed) do package.loaded[name] = nil end

return TestRunner:summary()
