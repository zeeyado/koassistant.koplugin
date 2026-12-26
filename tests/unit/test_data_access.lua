--[[
Unit tests: koassistant/ui/data_access.lua's pure helpers (B395 slice 5) and the
attachments' stamps.

- carriedKinds: the kinds a request's context carried, from message_data
- stampsFromKinds: a chat's record as an artifact's (a pin's) stamps
- resumeNeeds: what a resumed chat needs (Never refuses, another provider asks the
  Ask kinds, the same provider passes, legacy chats pass)
- sendableMessages: the saved context messages left out after "Continue without
  the stored context"
- needsFor: a kinds list mixing required and optional kinds; a set of books, each
  with its own kinds
- makeArtifact / makePinned carry their book and stamps; artifactAllowed and
  forProvider judge them for the provider

Run: lua tests/run_tests.lua --unit
]]

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        plugin_dir .. "/?/init.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end
setupPaths()
require("mock_koreader")

local TestRunner = require("test_runner"):new()
local DataAccess = require("koassistant.ui.data_access")
local Gates = require("koassistant.request.privacy_gates")
local A = require("koassistant.request.attachments")
local SDS = require("koassistant.storage.doc_settings")
local UIManager = require("ui/uimanager")
local saved = { resolve = SDS.resolve, show = UIManager.show }
SDS.resolve = function() return nil end  -- no book values in these tests
local shown = {}
UIManager.show = function(_self, w) shown[#shown + 1] = w end

print("Running: test_data_access")
print("")
print("  [the chat's record]")

TestRunner:test("carriedKinds lists what the gather put in the request, in KINDS order", function()
    TestRunner:assertEqual(DataAccess.carriedKinds({}), nil, "nothing of the reader's: no record")
    local k = DataAccess.carriedKinds({ highlights = "h", book_text = "t", library_content = "l",
        stats_groups = { deep = {} }, surrounding_context = "s" })
    TestRunner:assertEqual(table.concat(k, ","), "book_text,highlights,habits,book_list,nearby_text")
    k = DataAccess.carriedKinds({ cached_used_book_text = true, _inherited_stamps = { annotations = true } })
    TestRunner:assertEqual(table.concat(k, ","), "book_text,annotations", "stored material read along counts")
    TestRunner:assertEqual(DataAccess.carriedKinds({ highlights = "" }), nil, "an empty section is nothing")
end)

TestRunner:test("carriedKinds: a highlights-only copy sent under a notes refusal is highlights (B619)", function()
    local k = DataAccess.carriedKinds({ annotations = "a passage, no note", _annotations_degraded = true })
    TestRunner:assertEqual(table.concat(k, ","), "highlights", "the degraded copy holds no notes")
    k = DataAccess.carriedKinds({ annotations = "a passage [Note: mine]", _annotations_degraded = false })
    TestRunner:assertEqual(table.concat(k, ","), "annotations", "the full copy holds the notes")
    k = DataAccess.carriedKinds({ annotations = "a passage [Note: mine]" })
    TestRunner:assertEqual(table.concat(k, ","), "annotations", "with nothing said about it, the section is notes (the strict reading)")
    -- and a pin made from such a chat is not stamped with notes either
    local stamps = DataAccess.stampsFromKinds(DataAccess.carriedKinds({ annotations = "p", _annotations_degraded = true }))
    TestRunner:assertEqual(stamps.used_annotations, false, "a pin of that chat carries no notes stamp")
    TestRunner:assertEqual(stamps.used_highlights, true, "and the highlights one")
end)

-- The stamps a saved result is written with (B617), as the write site itself
-- computes them: its own lines, cut from dialogs.lua and run on what the
-- gather hands it, then read back by the gates' own reader.
TestRunner:test("a result built with the reader's notes is stamped as built with notes (B617)", function()
    local root = debug.getinfo(1, "S").source:match("@?(.*)"):match("(.+)/tests/unit/[^/]+$") or "."
    local f = assert(io.open(root .. "/koassistant/ui/dialogs.lua", "r"))
    local src = f:read("*a")
    f:close()
    local a = assert(src:find("local highlights_were_provided = (message_data.highlights", 1, true), "the write site's first line")
    local b = assert(src:find("-- Position-irrelevant actions (no use_reading_progress) store 1.0", a, true), "its last")
    local body = src:sub(a, b - 1)
    TestRunner:assertEqual(src:find("used_annotations = annotations_were_provided or nil,", b, true) ~= nil, true,
        "and the write passes the notes stamp on")
    local stampsOf = assert(load("local message_data, using_cache = ...\n" .. body
        .. "\nreturn { used_highlights = highlights_were_provided, used_annotations = annotations_were_provided or nil }",
        "=dialogs.lua (the stamps)"))
    local Gates = require("koassistant.request.privacy_gates")
    local function kinds(md, using_cache)
        local st = stampsOf(md, using_cache)
        st.used_book_text = false
        return table.concat(Gates.stampedList(st), ",")
    end
    TestRunner:assertEqual(kinds({ highlights = "h", annotations = "h [Note: n]", _annotations_degraded = false }),
        "highlights,annotations", "notes sent: the result says so")
    TestRunner:assertEqual(kinds({ annotations = "h [Note: n]", _annotations_degraded = false }),
        "highlights,annotations", "also when the action asks for the notes section alone")
    TestRunner:assertEqual(kinds({ highlights = "h", annotations = "h", _annotations_degraded = true }),
        "highlights", "a highlights-only copy is highlights")
    TestRunner:assertEqual(kinds({ highlights = "", annotations = "" }), "", "nothing sent, nothing stamped")
    TestRunner:assertEqual(kinds({ highlights = "", annotations = "", _inherited_stamps = { annotations = true, highlights = true } }),
        "highlights,annotations", "a result built from a result that held notes inherits the stamp")
    TestRunner:assertEqual(kinds({ highlights = "", annotations = "", cached_used_highlights = true, cached_used_annotations = true }, true),
        "highlights,annotations", "an update of a result built with notes keeps it")
    TestRunner:assertEqual(kinds({ highlights = "", annotations = "", cached_used_annotations = true }, true),
        "", "an old entry whose notes stamp meant highlights adds no notes stamp by itself")
end)

TestRunner:test("stampsFromKinds: a record as an artifact's stamps; nothing recorded is text-free", function()
    local s = DataAccess.stampsFromKinds({ "book_text", "notebook" })
    TestRunner:assertEqual(s.used_book_text, true)
    TestRunner:assertEqual(s.used_notebook, true)
    TestRunner:assertEqual(s.used_highlights, false)
    TestRunner:assertEqual(DataAccess.stampsFromKinds(nil).used_book_text, false)
    TestRunner:assertEqual(Gates.stampedKinds(DataAccess.stampsFromKinds({ "notebook" })).notebook, true,
        "the gates read the notebook stamp")
end)

print("  [resume]")

TestRunner:test("resumeNeeds: Never refuses, another provider asks the Ask kinds, the same provider passes", function()
    local chat = { data_kinds = { "book_text", "highlights" }, provider = "anthropic" }
    local r = DataAccess.resumeNeeds(chat, {}, "anthropic", "/b/x.epub", nil)
    TestRunner:assertEqual(#r.asked, 0, "the provider that answered has the data")
    TestRunner:assertEqual(r.refused, nil)
    r = DataAccess.resumeNeeds(chat, {}, "openai", "/b/x.epub", nil)
    TestRunner:assertEqual(table.concat(r.asked, ","), "book_text,highlights", "another provider: asked once")
    r = DataAccess.resumeNeeds(chat, { enable_book_text_extraction = "never" }, "anthropic", "/b/x.epub", nil)
    TestRunner:assertEqual(r.refused and r.refused.kind, "book_text", "Never refuses whatever the provider")
    TestRunner:assertEqual(r.refused and r.refused.layer, "global")
    r = DataAccess.resumeNeeds(chat, { trusted_providers = { "ollama" } }, "ollama", "/b/x.epub", nil)
    TestRunner:assertEqual(#r.asked, 0, "a trusted provider's column is Allow by default")
    TestRunner:assertEqual(DataAccess.resumeNeeds({ provider = "openai" }, {}, "anthropic", nil, nil).refused, nil,
        "no record: nothing to check")
    TestRunner:assertEqual(#DataAccess.resumeNeeds({ data_kinds = {} }, {}, "anthropic", nil, nil).asked, 0)
end)

TestRunner:test("beforeReply: an open chat's reply to another provider is asked as a reopened chat is (B806)", function()
    local history = { data_kinds = { "book_text" }, provider = "anthropic",
        getMessages = function() return { {}, {}, {} } end }
    local went, cancelled = 0, 0
    local function spec(features, provider)
        return { history = history, features = features, provider = provider, path = "/b/x.epub",
            on_cancel = function() cancelled = cancelled + 1 end }
    end
    local function go() went = went + 1 end
    local function button(dialog, text)
        for _i, row in ipairs(dialog.buttons or {}) do
            for _j, b in ipairs(row) do
                if b.text == text then return b end
            end
        end
    end
    -- the provider that answered, a chat that carried nothing, a chat with no
    -- provider on record: sent at once
    shown = {}
    TestRunner:assertFalse(DataAccess.beforeReply(nil, spec({}, "anthropic"), go), "the same provider")
    TestRunner:assertFalse(DataAccess.beforeReply(nil,
        { history = { provider = "anthropic" }, features = {}, provider = "openai" }, go), "nothing carried")
    TestRunner:assertFalse(DataAccess.beforeReply(nil,
        { history = { data_kinds = { "book_text" } }, features = {}, provider = "openai" }, go), "no provider on record")
    TestRunner:assertEqual(#shown, 0, "nothing is shown for them")
    -- another provider and the kind on Ask: the question, and nothing sent before its answer
    TestRunner:assertTrue(DataAccess.beforeReply(nil, spec({}, "openai"), go), "another provider: held")
    TestRunner:assertEqual(#shown, 1, "the question is up")
    TestRunner:assertEqual(went, 0, "nothing is sent before the answer")
    local allow = button(shown[1], "Allow once")
    TestRunner:assertTrue(allow ~= nil, "it offers Allow once")
    allow.callback()
    TestRunner:assertEqual(went, 1, "Allow once sends the reply")
    -- an Allow once given when the chat started was for the provider it went
    -- to then: the new provider is still asked about
    shown = {}
    TestRunner:assertTrue(DataAccess.beforeReply(nil,
        spec({ _data_once = { book = "/b/x.epub", kinds = { book_text = true } } }, "openai"), go),
        "the first run's Allow once does not answer for another provider")
    TestRunner:assertEqual(#shown, 1, "the question is up again")
    -- allowed for all books: nothing to ask
    shown = {}
    TestRunner:assertFalse(DataAccess.beforeReply(nil, spec({ enable_book_text_extraction = true }, "openai"), go),
        "Allow: sent at once")
    -- Never for the new provider: the refusal, with the way on without the stored context
    shown = {}
    local features = { enable_book_text_extraction = "never" }
    TestRunner:assertTrue(DataAccess.beforeReply(nil, spec(features, "openai"), go), "Never: held")
    TestRunner:assertTrue(tostring(shown[1].title):find("Never for all books", 1, true) ~= nil, "it says where Never is set")
    button(shown[1], "Cancel").callback()
    TestRunner:assertEqual(cancelled, 1, "Cancel runs the hook (the typed reply is kept)")
    TestRunner:assertEqual(went, 1, "and sends nothing")
    button(shown[1], "Continue without the stored context").callback()
    TestRunner:assertEqual(went, 2, "Continue sends")
    TestRunner:assertEqual(features._drop_stored_context, 3, "without the messages the chat had")
    -- from then on the chat sends none of it: not asked again
    shown = {}
    TestRunner:assertFalse(DataAccess.beforeReply(nil, spec(features, "openai"), go), "no second question")
    TestRunner:assertEqual(#shown, 0)
end)

-- A saved chat OPENS with no question: opening it sends nothing (the
-- maintainer, 2026-12-03: "Continue is just to open the chat ... we are being
-- forced to agree to something just to open a chat"). What it was given is
-- judged when it is about to go out again, at the first reply, by the
-- resume's whole rule.
TestRunner:test("a reopened chat is asked at its first reply, by the resume's whole rule", function()
    local went, cancelled = 0, 0
    local function go() went = went + 1 end
    local function spec(history, features, provider, resumed)
        history.getMessages = history.getMessages or function() return { {}, {} } end
        return { history = history, features = features, provider = provider, path = "/b/x.epub",
            resumed = resumed, on_cancel = function() cancelled = cancelled + 1 end }
    end
    local function button(dialog, text)
        for _i, row in ipairs(dialog.buttons or {}) do
            for _j, b in ipairs(row) do
                if b.text == text then return b end
            end
        end
    end
    local kinds = { "book_text" }
    -- the provider that answered it, everything on Ask: it has the text already, nothing asked
    shown = {}
    TestRunner:assertFalse(DataAccess.beforeReply(nil,
        spec({ data_kinds = kinds, provider = "anthropic" }, {}, "anthropic", true), go), "the same provider: sent")
    TestRunner:assertEqual(#shown, 0)
    -- another provider: the question, at the reply
    TestRunner:assertTrue(DataAccess.beforeReply(nil,
        spec({ data_kinds = kinds, provider = "openai" }, {}, "anthropic", true), go), "another provider: held")
    TestRunner:assertEqual(#shown, 1, "the question is up")
    TestRunner:assertTrue(tostring(shown[1].title):find("Continue this chat will send to", 1, true) ~= nil)
    button(shown[1], "Allow once").callback()
    TestRunner:assertEqual(went, 1, "Allow once sends the reply")
    -- the same provider, but the kind is Never now: refused, in the resume's words
    shown = {}
    local features = { enable_book_text_extraction = "never" }
    TestRunner:assertTrue(DataAccess.beforeReply(nil,
        spec({ data_kinds = kinds, provider = "anthropic" }, features, "anthropic", true), go), "Never: held whatever the provider")
    TestRunner:assertTrue(tostring(shown[1].title):find("Never for all books now. Its stored context will not be sent again.", 1, true) ~= nil,
        "no other provider is named: " .. tostring(shown[1].title))
    button(shown[1], "Continue without the stored context").callback()
    TestRunner:assertEqual(went, 2)
    TestRunner:assertEqual(features._drop_stored_context, 2, "without the messages the chat was saved with")
    -- a chat with no provider on record: asked at the resume (an open chat's reply passes it)
    shown = {}
    TestRunner:assertTrue(DataAccess.beforeReply(nil, spec({ data_kinds = kinds }, {}, "anthropic", true), go),
        "no provider on record: asked once")
    TestRunner:assertFalse(DataAccess.beforeReply(nil, spec({ data_kinds = kinds }, {}, "anthropic", false), go),
        "the same chat once a reply has gone: not again")
    -- a chat that carried nothing: never
    TestRunner:assertFalse(DataAccess.beforeReply(nil, spec({ provider = "openai" }, {}, "anthropic", true), go))
    -- the hand-off: Continue opens the chat at once, and the reply send says the chat is a reopened one
    local h = assert(io.open("koassistant/chat/chat_history_dialog.lua", "r"))
    local src = h:read("*a")
    h:close()
    local from = assert(src:find("\nfunction ChatHistoryDialog:continueChat(", 1, true))
    local body = src:sub(from, assert(src:find("\nend\n", from, true)))
    TestRunner:assertTrue(body:find("resumeNeeds(", 1, true) == nil, "nothing is judged when the chat is opened")
    TestRunner:assertTrue(body:find("withAccess(", 1, true) == nil, "and nothing is asked there")
    TestRunner:assertTrue(body:find("resumed = resume_pending,", 1, true) ~= nil, "the first reply is judged as a resume")
    local ask_at = body:find("beforeReply(", 1, true)
    local clear_at = body:find("resume_pending = false", 1, true)
    TestRunner:assertTrue(ask_at ~= nil and clear_at ~= nil and ask_at < clear_at,
        "and only a reply that passed the question ends the resume")
end)

TestRunner:test("the two reply sends ask before a reply goes to another provider, and keep the answering provider (B806)", function()
    local function read(rel)
        local h = assert(io.open(rel, "r"))
        local text = h:read("*a")
        h:close()
        return text
    end
    for _i, rel in ipairs({ "koassistant/ui/dialogs.lua", "koassistant/chat/chat_history_dialog.lua" }) do
        local src = read(rel)
        local from = src:find("onAskQuestion = function(", 1, true)
        TestRunner:assertTrue(from ~= nil, rel .. " has the reply send")
        local body = src:sub(from, from + 14000)
        local override_at = body:find("applyQuickReplyOverrides(", 1, true)
        local ask_at = body:find("beforeReply(", 1, true)
        local send_at = body:find("addUserMessage(", 1, true) or body:find("addMessage(question", 1, true)
        TestRunner:assertTrue(override_at ~= nil and ask_at ~= nil and send_at ~= nil, rel .. ": the three steps are there")
        TestRunner:assertTrue(override_at < ask_at and ask_at < send_at,
            rel .. ": the chat's model is settled, then the question, then the message")
        TestRunner:assertTrue(src:find("sendableMessages(history:getMessages(), c", 1, true) ~= nil,
            rel .. ": the send honours 'without the stored context'")
    end
end)

-- A reply that searches the book reads its text, so it asks for it as the
-- input window's Send does (B964): the button said N/A in the Reply box while
-- book text stood on Ask, the shipped setting.
TestRunner:test("a reply that searches the book asks for its text", function()
    local BOOK = "/b/x.epub"
    local went, cancelled = 0, 0
    local function go() went = went + 1 end
    local function ask(history, features, provider)
        shown, went, cancelled = {}, 0, 0
        history.getMessages = history.getMessages or function() return { {}, {} } end
        return DataAccess.beforeReply(nil, { history = history, features = features, provider = provider or "anthropic",
            path = BOOK, search = true, on_cancel = function() cancelled = cancelled + 1 end }, go)
    end
    local function says(text) return tostring(shown[#shown].title):find(text, 1, true) ~= nil end
    local function tap(text)
        for _i, row in ipairs(shown[#shown].buttons or {}) do
            for _j, b in ipairs(row) do
                if b.text == text then return b.callback() end
            end
        end
        error("no button " .. text)
    end
    local function has(text)
        for _i, row in ipairs(shown[#shown].buttons or {}) do
            for _j, b in ipairs(row) do
                if b.text == text then return true end
            end
        end
        return false
    end

    -- a chat that was given nothing: the passages alone
    local features = {}
    TestRunner:assertTrue(ask({ provider = "anthropic" }, features), "on Ask: held")
    TestRunner:assertTrue(says("Reply will send to"), tostring(shown[1].title))
    TestRunner:assertTrue(says("the passages it looks up in this book"), tostring(shown[1].title))
    TestRunner:assertFalse(has("Continue without"), "the search is what was asked for: no way round it but Text OFF")
    tap("Cancel")
    TestRunner:assertEqual(cancelled .. " " .. went, "1 0", "Cancel keeps the typed words and sends nothing")
    TestRunner:assertEqual(features._data_once, nil, "and allows nothing")
    -- Allow once is this chat's: its next search is not asked about
    TestRunner:assertTrue(ask({ provider = "anthropic" }, features))
    tap("Allow once")
    TestRunner:assertEqual(went, 1)
    TestRunner:assertTrue(Gates.allows("book_text", Gates.context(features, "anthropic", { path = BOOK })), "allowed for this chat")
    TestRunner:assertFalse(ask({ provider = "anthropic" }, features), "the next one: sent")
    TestRunner:assertEqual(#shown, 0)
    -- a general Allow: nothing to ask; a reply that does not search: neither
    TestRunner:assertFalse(ask({ provider = "anthropic" }, { enable_book_text_extraction = true }))
    TestRunner:assertFalse(DataAccess.beforeReply(nil, { history = { provider = "anthropic" }, features = {},
        provider = "anthropic", path = BOOK }, go), "no search: no question")

    -- another provider than the one that answered: ONE question for what the
    -- chat was given and for the search
    TestRunner:assertTrue(ask({ provider = "openai", data_kinds = { "highlights" } }, {}))
    TestRunner:assertEqual(#shown, 1)
    TestRunner:assertTrue(says("Continue this chat will send to") and says("the highlights this chat was given")
        and says("the passages it looks up in this book"), tostring(shown[1].title))
    TestRunner:assertTrue(ask({ provider = "openai", data_kinds = { "book_text" } }, {}))
    TestRunner:assertTrue(says("the book text this chat was given, and the passages it looks up in this book"),
        tostring(shown[1].title))
    -- a search on the way to the answer asks at its first lookup; but where the text the chat was
    -- given is asked about anyway, that answer is the search's too, and the question says so
    local function on_the_way(history, looks_up)
        shown = {}
        history.getMessages = function() return { {}, {} } end
        return DataAccess.beforeReply(nil, { history = history, features = {}, provider = "anthropic",
            path = BOOK, search = false, looks_up = looks_up }, go)
    end
    TestRunner:assertFalse(on_the_way({ provider = "anthropic" }, true), "nothing to ask before it is sent")
    TestRunner:assertFalse(on_the_way({ provider = "openai" }, true), "nor for another provider")
    TestRunner:assertEqual(#shown, 0)
    TestRunner:assertTrue(on_the_way({ provider = "openai", data_kinds = { "book_text" } }, true))
    TestRunner:assertTrue(says("the book text this chat was given, and the passages it looks up in this book"),
        tostring(shown[1].title))
    TestRunner:assertTrue(on_the_way({ provider = "openai", data_kinds = { "book_text" } }, false))
    TestRunner:assertTrue(says("the book text this chat was given") and not says("the passages it looks up"),
        "no search: only what it was given")
    TestRunner:assertTrue(on_the_way({ provider = "openai", data_kinds = { "highlights" } }, true))
    TestRunner:assertFalse(says("the passages it looks up"), "the text is not asked about here: its first lookup asks")
    -- what was allowed for the earlier provider does not answer for this one,
    -- and is there again after a Cancel
    local once = { book = BOOK, kinds = { book_text = true } }
    features = { _data_once = once }
    TestRunner:assertTrue(ask({ provider = "openai" }, features), "the earlier provider's Allow once")
    tap("Cancel")
    TestRunner:assertEqual(features._data_once, once)
    -- with the same provider it stays, and this answer joins it
    features = { _data_once = { book = BOOK, kinds = { highlights = true } } }
    TestRunner:assertTrue(ask({ provider = "anthropic" }, features))
    tap("Allow once")
    TestRunner:assertTrue(features._data_once.kinds.highlights and features._data_once.kinds.book_text, "both")

    -- something the chat was given is Never for the new provider: that first,
    -- then the search, which is still to be asked about
    features = { enable_highlights_sharing = "never" }
    TestRunner:assertTrue(ask({ provider = "openai", data_kinds = { "highlights" } }, features))
    tap("Continue without the stored context")
    TestRunner:assertEqual(went, 0, "not sent yet")
    TestRunner:assertEqual(#shown, 2, "the search's own question")
    TestRunner:assertTrue(says("the passages it looks up in this book"), tostring(shown[2].title))
    tap("Allow once")
    TestRunner:assertEqual(went, 1)
    TestRunner:assertEqual(features._drop_stored_context, 2, "without what the chat was given")
end)

-- The two reply sends hand the question what it needs: the reader's own Web
-- and Text buttons first, then whether this reply starts with a search (never
-- for "Try again without …"), and a reply that read something in the text is on
-- the chat's record.
TestRunner:test("both reply sends settle the Reply box's buttons before they ask, and record what was read", function()
    for _i, c in ipairs({
        { "koassistant/ui/dialogs.lua", "cfg.features._tools_active = viewer.session_tools_override",
            "and BookToolRunner.asksFirst(cfg, ui_instance)",
            "BookToolRunner.recordRead(history, web_search_used)" },
        { "koassistant/chat/chat_history_dialog.lua", "config.features._tools_active = viewer_tools",
            "and BookToolRunner.asksFirst(config, searchUi())",
            "BookToolRunner.recordRead(chat, web_search_used)" },
    }) do
        local h = assert(io.open(c[1], "r"))
        local src = h:read("*a")
        h:close()
        local from = assert(src:find("onAskQuestion = function(", 1, true))
        local function at(text)
            local place = src:find(text, from, true)
            TestRunner:assertTrue(place ~= nil, c[1] .. ": " .. text)
            return place or 0
        end
        local buttons, asks, searches = at(c[2]), at("beforeReply("), at(c[3])
        TestRunner:assertTrue(buttons < asks and asks < searches, c[1] .. ": its buttons, then the question")
        TestRunner:assertTrue(src:sub(asks, searches):find("search = not (without and without.tools)", 1, true) ~= nil,
            c[1] .. ": tried again without the search, it is not asked about")
        TestRunner:assertTrue(src:sub(searches, searches + 260):find("looks_up = not %(without and without%.tools%)%s+and BookToolRunner%.shouldUse%(")
            ~= nil, c[1] .. ": nor said to look anything up")
        TestRunner:assertTrue(src:find(c[4], 1, true) ~= nil, c[1] .. ": the chat's record")
        local _s, times = src:gsub("_tools_active = viewer[%._]", "")
        TestRunner:assertEqual(times, 1, c[1] .. ": the button is applied once")
    end
end)

TestRunner:test("sendableMessages drops only the context messages saved with the chat", function()
    local msgs = {
        { role = "user", content = "ctx", is_context = true },
        { role = "user", content = "q" },
        { role = "assistant", content = "a" },
        { role = "user", content = "attached", is_context = true },
    }
    TestRunner:assertEqual(#DataAccess.sendableMessages(msgs, {}), 4, "no choice made: everything")
    local out = DataAccess.sendableMessages(msgs, { _drop_stored_context = 3 })
    TestRunner:assertEqual(#out, 3)
    TestRunner:assertEqual(out[1].content, "q", "the saved context message is out")
    TestRunner:assertEqual(out[3].content, "attached", "a context message added since rides")
end)

print("  [needs]")

TestRunner:test("needsFor: a list may mix required and optional kinds; a set judges each book's own kinds", function()
    local needs = DataAccess.needsFor(nil, { features = {}, provider = "openai",
        kinds = { { kind = "book_text", required = true }, { kind = "highlights", required = false } } })
    TestRunner:assertEqual(needs[1].required, true)
    TestRunner:assertEqual(needs[2].required, false)
    TestRunner:assertEqual(needs[1].state, "ask")
    local set_needs, never_books = DataAccess.needsFor(nil, { features = {}, provider = "openai",
        books = { { file = "/b/1.epub", kinds = { book_text = true } }, { file = "/b/2.epub", kinds = { highlights = true } } } })
    local asked = {}
    for _idx, n in ipairs(set_needs) do asked[n.kind] = n.state end
    TestRunner:assertEqual(asked.book_text, "ask", "the first book's kind")
    TestRunner:assertEqual(asked.highlights, "ask", "the second book's kind")
    TestRunner:assertEqual(never_books, 0)
    local _n2, never2 = DataAccess.needsFor(nil, { features = { enable_book_text_extraction = "never" }, provider = "openai",
        books = { { file = "/b/1.epub", kinds = { book_text = true } } } })
    TestRunner:assertEqual(never2, 1, "a book whose kind is Never is counted")
end)

print("  [attachments carry their stamps]")

TestRunner:test("makeArtifact and makePinned carry the book and the stamps; an old general pin is text-free", function()
    local e = A.makeArtifact("Summary", "summarize_full_document",
        { result = "text", used_book_text = true, used_highlights = false }, "B", nil, "/b/x.epub")
    TestRunner:assertEqual(e.path, "/b/x.epub")
    TestRunner:assertEqual(e.used_book_text, true)
    TestRunner:assertEqual(table.concat(Gates.stampedList(e), ","), "book_text")
    local p = A.makePinned({ result = "r", name = "P", document_path = "/b/x.epub", context_type = "book" })
    TestRunner:assertEqual(Gates.stampedKinds(p).book_text, true, "an old book pin counts as built from text")
    TestRunner:assertEqual(p.path, "/b/x.epub")
    local g = A.makePinned({ result = "r", name = "G", document_path = "__GENERAL_CHATS__", context_type = "general" })
    TestRunner:assertEqual(Gates.stampedKinds(g).book_text, false, "an old general pin sent nothing of a book")
    local n = A.makePinned({ result = "r", name = "N", document_path = "/b/x.epub", context_type = "book",
        used_book_text = false, used_notebook = true })
    TestRunner:assertEqual(table.concat(Gates.stampedList(n), ","), "notebook", "a new pin's record")
end)

TestRunner:test("artifactAllowed and forProvider judge a text-built artifact for the provider", function()
    local e = A.makeArtifact("Summary", "summarize_full_document", { result = "text", used_book_text = true }, "B", nil, "/b/x.epub")
    TestRunner:assertFalse(A.artifactAllowed({}, "openai", e, nil), "Ask: not allowed to send")
    TestRunner:assertTrue(A.artifactAllowed({ enable_book_text_extraction = true }, "openai", e, nil), "Allow")
    TestRunner:assertTrue(A.artifactAllowed({ trusted_providers = { "ollama" } }, "ollama", e, nil), "a trusted provider's column")
    TestRunner:assertTrue(A.artifactAllowed({ _data_once = { book = "/b/x.epub", kinds = { book_text = true } } }, "openai", e, nil),
        "the run's allowance for its book")
    TestRunner:assertFalse(A.artifactAllowed({ _data_once = { book = "/b/other.epub", kinds = { book_text = true } } }, "openai", e, nil),
        "another book's allowance is not this one's")
    TestRunner:assertTrue(A.artifactAllowed({}, "openai", { type = "artifact", used_book_text = false }, nil),
        "no text stamp: nothing to judge")
    shown = {}
    local note = A.makeNote("a note")
    local kept = A.forProvider({ e, note }, {}, "openai", nil)
    TestRunner:assertEqual(#kept, 1, "the artifact is left out")
    TestRunner:assertEqual(kept[1].type, "note")
    TestRunner:assertTrue(#shown == 1 and tostring(shown[1].text):find("attached artifact", 1, true) ~= nil, "a notice says so")
    TestRunner:assertEqual(#A.forProvider({ e, note }, { enable_book_text_extraction = true }, "openai", nil), 2, "Allow: both ride")
end)

-- B395 slice 3 and B500: the no-title rule, the presets' names, the group's
-- privacy keys

TestRunner:test("needsTitle: an action with nothing of the book but its title (B500)", function()
    TestRunner:assertTrue(DataAccess.needsTitle({ prompt = 'Tell me about "{title}"{author_clause}.' }, nil),
        "an AI-knowledge book action")
    TestRunner:assertTrue(DataAccess.needsTitle({ template = "book_info" }, nil), "through its template")
    TestRunner:assertFalse(DataAccess.needsTitle({ prompt = 'X-Ray of "{title}"', use_book_text = true }, nil),
        "the text goes")
    TestRunner:assertTrue(DataAccess.needsTitle({ prompt = 'Summarize "{title}"', use_book_text = true }, "ai_knowledge"),
        "the AI-knowledge source sends no text")
    TestRunner:assertFalse(DataAccess.needsTitle({ prompt = 'My notes on "{title}"', use_annotations = true }, nil),
        "the reader's notes go")
    TestRunner:assertFalse(DataAccess.needsTitle({ prompt = "Explain this." }, nil), "no title in the prompt")
    -- B514: judged on what the run sends
    local args = { prompt = 'Key arguments of "{title}"', use_book_text = true, use_summary_cache = true, source_selection = true }
    TestRunner:assertTrue(DataAccess.needsTitle(args, "ai_knowledge"), "AI knowledge only: no text, no summary")
    TestRunner:assertFalse(DataAccess.needsTitle(args, "summary"), "the summary goes")
    TestRunner:assertFalse(DataAccess.needsTitle(args, "full_text"), "the text goes")
    TestRunner:assertFalse(DataAccess.needsTitle(args, nil), "no source picked yet: the action could use both")
    TestRunner:assertFalse(DataAccess.needsTitle({ prompt = 'Something like "{title}"', use_library = true }, nil),
        "the book list goes (Suggest from Library)")
end)

TestRunner:test("the presets' names and the layers' words", function()
    TestRunner:assertEqual(DataAccess.presetLabel("default"), "Default (Ask)")
    TestRunner:assertEqual(DataAccess.presetLabel(nil), "Custom")
    TestRunner:assertEqual(DataAccess.layerLabel("once"), "this run")
end)

TestRunner:test("a group can hold the five privacy values (B395 slice 4)", function()
    local GS = require("koassistant.books.group_settings")
    local BS = require("koassistant.books.book_settings")
    local keys = {}
    for _idx, k in ipairs(GS.keys()) do keys[k] = true end
    for _kind, key in pairs(BS.PRIVACY_KEY_OF_KIND) do
        TestRunner:assertTrue(keys[key], key .. " is a group key")
        TestRunner:assertTrue(GS.keyLabel(key) ~= key, key .. " has a label")
    end
    TestRunner:assertEqual(GS.valueLabel(BS.KEY_TEXT_EXTRACTION, false), "Never")
    TestRunner:assertEqual(GS.valueLabel(BS.KEY_HIGHLIGHTS_SHARING, true), "Allow")
end)

TestRunner:test("the privacy picker's spec: the book holds Allow or Never, all books Ask, Allow or Never", function()
    local BS = require("koassistant.books.book_settings")
    local spec = BS.privacySpec("book_text")
    TestRunner:assertEqual(#spec.book_options, 2)
    TestRunner:assertEqual(#spec.options, 3)
    local f = {}
    spec.set_global(f, "never")
    TestRunner:assertEqual(f.enable_book_text_extraction, "never")
    spec.set_global(f, "allow")
    TestRunner:assertEqual(f.enable_book_text_extraction, true)
    spec.set_global(f, "ask")
    TestRunner:assertEqual(Gates.globalState(f, "book_text"), "ask")
    local notes = BS.privacySpec("annotations")
    local g = {}
    notes.set_global(g, "allow")
    TestRunner:assertEqual(g.enable_highlights_sharing, true, "allowing notes allows highlights")
    local near = BS.privacySpec("nearby_text")
    local h = {}
    near.set_global(h, "never")
    TestRunner:assertEqual(h.nearby_text_sharing, "never", "string-valued")
    TestRunner:assertEqual(BS.privacySpec("position").global({}), true, "position on unless off")
end)

TestRunner:test("a refusal or a Cancel runs the caller's hook; nothing runs", function()
    shown = {}
    local refused, ran = false, false
    local ok = DataAccess.withAccess(nil, nil, {
        features = { enable_book_text_extraction = "never" }, provider = "openai",
        kinds = { "book_text" }, action_name = "X-Ray",
        on_refused = function() refused = true end,
    }, function() ran = true end)
    TestRunner:assertFalse(ok, "refused")
    TestRunner:assertTrue(refused, "the hook ran")
    TestRunner:assertFalse(ran, "the run did not")
end)

TestRunner:test("a pick for something that asks where it is sent: only a Never is told, for whoever will get it", function()
    local ran, refused = 0, 0
    local function pick(features, providers)
        return DataAccess.withAccess(nil, nil, {
            features = features, provider = "anthropic", providers = providers, kinds = { "book_text" }, ask_later = true,
            action_name = "Attach", on_refused = function() refused = refused + 1 end,
        }, function(granted) ran = ran + 1 assert(granted.asked == false and granted.once == nil) end)
    end
    TestRunner:assertEqual(pick({}, { "anthropic", "openai" }), true)
    TestRunner:assertEqual(ran, 1, "on Ask: picked at once, the question comes with the request")
    TestRunner:assertEqual(pick({ enable_book_text_extraction = "never" }, { "anthropic", "openai" }), false)
    TestRunner:assertEqual(ran .. "/" .. refused, "1/1")
    -- one of the two may not have it: refused as well
    local trusted_only = { enable_book_text_extraction = "never", trusted_providers = { "anthropic" } }
    TestRunner:assertEqual(pick(trusted_only, { "anthropic" }), true)
    TestRunner:assertEqual(pick(trusted_only, { "anthropic", "openai" }), false)
end)

TestRunner:test("attachedKinds: a line for each thing under its kind, all of it required", function()
    local kinds, amounts, shows = DataAccess.attachedKinds({
        { type = "artifact", label = "Summary", used_book_text = true, used_highlights = true },
        { type = "notebook", label = "Notebook (this book)" },
        { type = "artifact", label = "Analysis", used_book_text = true },
        { type = "chat", label = "Who is Mara?" },
        { type = "picture", record = { kind = "page", page = "12" } },
    })
    local names = {}
    for _idx, k in ipairs(kinds) do
        TestRunner:assertEqual(k.required, true)
        names[#names + 1] = k.kind
    end
    TestRunner:assertEqual(table.concat(names, ","), "book_text,highlights,notebook,nearby_text")
    TestRunner:assertEqual(amounts.book_text, "Summary (attached, built from the book's text)\n\u{2022} Analysis (attached, built from the book's text)")
    TestRunner:assertEqual(amounts.highlights, "Summary (attached, built with your highlights)")
    TestRunner:assertEqual(amounts.notebook, "your notebook for this book")
    TestRunner:assertEqual(amounts.nearby_text, "a picture of page 12")
    TestRunner:assertTrue(shows:find("everything on the page", 1, true) ~= nil, tostring(shows))
    kinds, amounts, shows = DataAccess.attachedKinds({})
    TestRunner:assertEqual(#kinds, 0)
    TestRunner:assertEqual(next(amounts), nil)
    TestRunner:assertEqual(shows, nil)
end)

TestRunner:test("the funnel's Cancel clears every dispatch transient, as the dispatch would have (the sweep of 2026-11-06)", function()
    -- A direct entry sets its run option, the chips' state and the allowance
    -- on a shared config just in time; handlePredefinedPrompt consumes them.
    -- A Cancel at the question never reaches those reads, so the funnel's
    -- drop must clear the same list, or the next unrelated request inherits them
    local Dialogs = require("koassistant.ui.dialogs")
    local stubbed = {}
    local function stub(name, fn) stubbed[name] = DataAccess[name]; DataAccess[name] = fn end
    stub("needsFor", function() return { { kind = "book_text", state = "ask" } }, nil end)
    stub("plan", function() return { asked = { "book_text" } } end)
    stub("scanFolders", function() return { "/x" } end)
    stub("windowAmounts", function() return nil, nil end)
    stub("folderWindowNeed", function() return nil end)
    stub("withAccess", function(plugin, action, opts, run_fn) opts.on_cancel() end)
    local cf = { is_general_context = true, enable_web_search = true,
        _web_search_active = true, _model_override_active = { provider = "x", model = "y" },
        _quick_answer_active = true, _attachments_active = true, _run_variant = { web = true },
        _data_once = { book = "b" }, _highlight_context_active = "sentence", _xray_context_prefix = "p",
        _source_mode = "summary", _forced_document_context = "ctx" }
    local ok, asked = pcall(DataAccess.askForDispatch, {}, { id = "a", prompt = "" }, cf, nil,
        { provider = "anthropic" }, function() end)
    for name, fn in pairs(stubbed) do DataAccess[name] = fn end
    TestRunner:assertTrue(ok, "askForDispatch ran: " .. tostring(asked))
    TestRunner:assertEqual(asked, true, "the question was asked")
    local left = {}
    for k in pairs(cf) do
        if k:sub(1, 1) == "_" then left[#left + 1] = k end
    end
    table.sort(left)
    TestRunner:assertEqual(table.concat(left, ","), "", "no transient left on the shared features")
    TestRunner:assertEqual(cf.enable_web_search, true, "the settings stay")
    TestRunner:assertEqual(cf.is_general_context, true)
    -- The list is the one the dispatch consumes: every `config.features._x = nil`
    -- inside handlePredefinedPrompt names a key of the list (a new consumable
    -- added at a read site must join it, or a Cancel leaves it behind)
    local f = assert(io.open("koassistant/ui/dialogs.lua"))
    local src = f:read("*a")
    f:close()
    local from = src:find("\nhandlePredefinedPrompt = function(", 1, true)
    local to = src:find("\nlocal function ", from + 1, true) or #src
    local span = src:sub(from, to)
    local listed = {}
    for _idx, k in ipairs(Dialogs.DISPATCH_TRANSIENTS.entry) do listed[k] = true end
    for _idx, k in ipairs(Dialogs.DISPATCH_TRANSIENTS.later) do listed[k] = true end
    local n = 0
    for key in span:gmatch("config%.features%.(_[%w_]+) = nil") do
        -- (the headless runs' marks never reach the question: the funnel skips
        -- them, and _data_no_question is cleared before it)
        local headless = key:find("^_background_") or key:find("^_ladder_")
            or key == "_merge_payload" or key == "_data_no_question"
        if not headless then
            n = n + 1
            TestRunner:assertTrue(listed[key] == true, "consumed at a read site and in the list: " .. key)
        end
    end
    TestRunner:assertTrue(n >= 7, "the read sites were found (" .. n .. ")")
end)

-- Audit 2026-11-12: a run that continues its own saved result sends that
-- result back with the new text, so what the result was built with is a kind
-- the run needs. The question named the book's text alone; the dispatch then
-- withheld a result built with highlights whatever the reader answered: an
-- X-Ray from when X-Rays read highlights was rebuilt in full by every update
-- and never continued by a checkpoint step ("nothing was sent").
print("")
print("  [a run that continues its own saved result asks for what it was built with]")

local function kindsOf(needs)
    local out = {}
    for _idx, n in ipairs(needs) do out[#out + 1] = n.kind .. (n.required and "!" or "") .. ":" .. n.state end
    return table.concat(out, " ")
end

TestRunner:test("Gates.needs: the saved result's highlights and notes are asked, optional; the text stays the action's", function()
    local action = { id = "xray", use_book_text = true, requires = { "book_text" },
        prompt = "{book_text_section}", update_prompt = "{cached_result} {incremental_book_text_section}" }
    local ctx = Gates.context({}, "openai", {})
    TestRunner:assertEqual(kindsOf(Gates.needs(action, ctx, {})), "book_text!:ask", "no saved result: the text alone")
    TestRunner:assertEqual(kindsOf(Gates.needs(action, ctx, { stamps = { own = { result = "{}", used_book_text = true } } })),
        "book_text!:ask", "a result built from text alone adds nothing")
    TestRunner:assertEqual(kindsOf(Gates.needs(action, ctx,
        { stamps = { own = { result = "{}", used_book_text = true, used_highlights = true } } })),
        "book_text!:ask highlights:ask", "a result built with highlights: highlights asked, optional")
    TestRunner:assertEqual(kindsOf(Gates.needs(action, ctx,
        { stamps = { own = { result = "{}", used_highlights = true, used_annotations = true } } })),
        "book_text!:ask highlights:ask annotations:ask", "and with notes: both")
    -- nothing live to send does not drop a kind the saved result carries
    TestRunner:assertEqual(kindsOf(Gates.needs(action, ctx,
        { stamps = { own = { result = "{}", used_highlights = true } }, exists = { highlights = false } })),
        "book_text!:ask highlights:ask", "kept although the book holds no highlights now")
    -- already allowed: listed as allowed, so the question has nothing to ask for it
    local allowed = Gates.context({ enable_highlights_sharing = true }, "openai", {})
    TestRunner:assertEqual(kindsOf(Gates.needs(action, allowed,
        { stamps = { own = { result = "{}", used_highlights = true } } })),
        "book_text!:ask highlights:allow", "Highlights on Allow: nothing to ask")
end)

TestRunner:test("baseKinds: the kinds and the question's lines for a build that lists its kinds by hand", function()
    local kinds, amounts = DataAccess.baseKinds({ result = "{}", used_book_text = true, used_highlights = true }, "X-Ray")
    TestRunner:assertEqual(#kinds, 1, "one kind")
    TestRunner:assertEqual(kinds[1].kind, "highlights")
    TestRunner:assertEqual(kinds[1].required, false, "optional: declined, the run starts over from the text")
    TestRunner:assertEqual(amounts.highlights, "the saved X-Ray, which was built with your highlights")
    local none = DataAccess.baseKinds({ result = "{}", used_book_text = true }, "X-Ray")
    TestRunner:assertEqual(#none, 0, "a result built from text alone: nothing more to ask")
    TestRunner:assertEqual(#DataAccess.baseKinds(nil, "X-Ray"), 0, "no saved result")
    -- the list a build hands to the question: the text required, the rest optional
    local list = { "book_text" }
    for _idx, k in ipairs(kinds) do list[#list + 1] = k end
    local needs = DataAccess.needsFor({ id = "xray" }, { features = {}, provider = "openai", kinds = list, required = true })
    TestRunner:assertEqual(kindsOf(needs), "book_text!:ask highlights:ask", "as the question reads it")
    local plan = DataAccess.plan(needs)
    TestRunner:assertEqual(#plan.asked, 2, "both asked in one question")
end)

TestRunner:test("the three X-Ray build questions and the dispatch question all ask for the saved result's kinds", function()
    local function read(rel)
        local info = debug.getinfo(1, "S").source:match("@?(.*)")
        local root = info:match("(.+)/tests/unit/[^/]+$") or "."
        local f = assert(io.open(root .. "/" .. rel, "r"))
        local text = f:read("*a")
        f:close()
        return text
    end
    local main = read("main.lua")
    local n = 0
    for _hit in main:gmatch("kinds = self:_xrayBuildKinds%(") do n = n + 1 end
    TestRunner:assertEqual(n, 3, "the automatic engine's question, the background update's and the checkpoint build's")
    TestRunner:assertTrue(main:find('kinds = { "book_text" }, required = true', 1, true) == nil,
        "no X-Ray build lists the text alone any more")
    local da = read("koassistant/ui/data_access.lua")
    TestRunner:assertTrue(da:find("stamps.own = own", 1, true) ~= nil, "the dispatch question collects the run's own saved result")
    TestRunner:assertTrue(da:find("not cf._xray_rebuild and not cf._ladder_fresh", 1, true) ~= nil,
        "never for a rebuild, which sends no saved result")
end)

SDS.resolve = saved.resolve
UIManager.show = saved.show

return TestRunner:summary()
