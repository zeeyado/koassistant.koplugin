-- The models a chat used (B916). A chat's record names one model, the newest
-- answer's; every answer keeps a record of its own request. What is checked:
--   * MessageHistory.modelsUsed: every model with its number of answers, the
--     newest first, for chats of every age
--   * a reply in a chat reopened from the history was recorded under the model
--     the chat was saved with, whatever model wrote it
--   * the row, the menu and the window title of a chat, its exports, and the
--     name under each answer in the window: for a chat of several models; a
--     chat of one model reads as it did
--   * the four lists of chats stand on one row and one page
--
-- Run: lua tests/unit/test_chat_models.lua  (or lua tests/run_tests.lua --unit)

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

local MessageHistory = require("koassistant.request.message_history")
local ChatList = require("koassistant.chat.chat_list")
local ConfigHelper = require("koassistant.core.config_helper")
local Export = require("koassistant.chat.export")

local function eq(actual, expected, message) TestRunner:assertEqual(actual, expected, message) end
local function contains(text, part) TestRunner:assertTrue(text:find(part, 1, true) ~= nil, part .. "\n   in\n" .. text) end

local function read(rel)
    local f = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local s = f:read("*a")
    f:close()
    return s
end

-- A chat's messages: the context, then a question and an answer for each
-- { model, provider }; a model of false = an answer without any record
local function chat(answers)
    local messages = { { role = "user", content = "The context.", is_context = true } }
    for i, a in ipairs(answers) do
        messages[#messages + 1] = { role = "user", content = "Question " .. i }
        messages[#messages + 1] = { role = "assistant", content = "Answer " .. i,
            _debug_info = a[1] ~= false and { model = a[1], provider = a[2] } or nil }
    end
    return messages
end

-- "a/openai x2, b/anthropic x1"
local function said(messages, model)
    local out = {}
    for i, entry in ipairs((MessageHistory.modelsUsed(messages, model))) do
        out[i] = (entry.model or "?") .. "/" .. (entry.provider or "-") .. " x" .. entry.answers
    end
    return table.concat(out, ", ")
end

print("\nThe models a chat used (B916)")

TestRunner:test("every model that answered, the newest answer's first, with how many answers it wrote", function()
    eq(said(chat({ { "opus", "anthropic" } }), "opus"), "opus/anthropic x1")
    eq(said(chat({ { "opus", "anthropic" }, { "opus", "anthropic" }, { "terra", "openai" } }), "terra"),
        "terra/openai x1, opus/anthropic x2")
    -- picked, left, and picked again: by its newest answer
    eq(said(chat({ { "opus", "anthropic" }, { "terra", "openai" }, { "opus", "anthropic" } }), "opus"),
        "opus/anthropic x2, terra/openai x1")
    eq(said({}, "opus"), "", "no answer, no model")
    eq(said(nil, nil), "")
    -- an answer that is part of the context is no answer of the chat
    local messages = chat({ { "opus", "anthropic" } })
    table.insert(messages, 2, { role = "assistant", content = "An example", is_context = true })
    eq(said(messages, "opus"), "opus/anthropic x1")
    local _models, wrote = MessageHistory.modelsUsed(messages, "opus")
    eq(wrote[4] and wrote[4].model, "opus", "found again by the answer's place among the messages")
    eq(wrote[2], nil)
end)

TestRunner:test("chats of every age: an answer without a record, and a record that names no model", function()
    -- before the answers kept a record: the chat's one model wrote them
    eq(said(chat({ { false }, { false } }), "opus"), "opus/- x2")
    -- no model had been picked: the record says "default", the chat says which one it was
    eq(said(chat({ { "default", "anthropic" }, { "default", "anthropic" } }), "opus"), "opus/anthropic x2")
    -- such a chat went on with another model from its reopened window, whose
    -- record kept the first one's name
    eq(said(chat({ { "default", "anthropic" }, { "terra", "openai" } }), "opus"), "terra/openai x1, opus/anthropic x1")
    -- and from its first window, whose record took the new name: which one it
    -- was before is not known, and not guessed
    eq(said(chat({ { "default", "anthropic" }, { "terra", "openai" } }), "terra"), "terra/openai x1, ?/anthropic x1")
    -- the same model by another provider is an entry of its own; one nobody is named for joins it
    eq(said(chat({ { "terra", "openai" }, { "terra", "openai_codex" } }), "terra"), "terra/openai_codex x1, terra/openai x1")
    eq(said(chat({ { false }, { "opus", "anthropic" } }), "opus"), "opus/anthropic x2")
    -- a translation no model wrote stands under its own name
    eq(said(chat({ { "Google Translate", "google_translate" } }), "Google Translate"), "Google Translate/google_translate x1")
end)

TestRunner:test("the names on a line: each once, without the date some ids end in", function()
    local function names(messages, model, unknown)
        return table.concat(MessageHistory.modelNames((MessageHistory.modelsUsed(messages, model)), unknown), "|")
    end
    eq(names(chat({ { "claude-opus-4-5-20251101", "anthropic" } }), "claude-opus-4-5-20251101"), "claude-opus-4-5")
    eq(names(chat({ { "terra", "openai" }, { "terra", "openai_codex" } }), "terra"), "terra", "one model by two providers")
    eq(names(chat({ { "default", "anthropic" }, { "terra", "openai" } }), "terra"), "terra|default model")
end)

TestRunner:test("a model that takes the chat over leaves the answers before it their name", function()
    -- an old chat, its answers without a name of their own, goes on with another model
    local history = MessageHistory:fromSavedMessages(chat({ { false }, { "default", "anthropic" } }), "opus", "c1", nil, nil, nil)
    history:addUserMessage("And then?")
    history:addAssistantMessage("Answer 3", "terra", nil, { model = "terra", provider = "openai" })
    eq(history:getModel(), "terra")
    eq(said(history:getMessages(), history:getModel()), "terra/openai x1, opus/anthropic x2",
        "both stay the first model's: the record says it from now on")
    eq(history.messages[3]._debug_info.model, "opus")
    eq(history.messages[5]._debug_info.provider, "anthropic", "the rest of a record stays")
    -- the same model again changes nothing
    local same = MessageHistory:fromSavedMessages(chat({ { false } }), "opus", "c1", nil, nil, nil)
    same:addUserMessage("And then?")
    same:addAssistantMessage("Answer 2", "opus", nil, { model = "opus", provider = "anthropic" })
    eq(same.messages[3]._debug_info, nil)
    eq(said(same:getMessages(), "opus"), "opus/anthropic x2")
    -- and what is not known is not given a name
    local unknown = MessageHistory:fromSavedMessages(chat({ { "default", "anthropic" }, { "terra", "openai" } }),
        "terra", "c1", nil, nil, nil)
    unknown:addUserMessage("And then?")
    unknown:addAssistantMessage("Answer 3", "carbon", nil, { model = "carbon", provider = "gemini" })
    eq(said(unknown:getMessages(), "carbon"), "carbon/gemini x1, terra/openai x1, ?/anthropic x1")
end)

TestRunner:test("a request's record names the model it went to, picked or not", function()
    local default = require("koassistant.api.defaults").ProviderDefaults.anthropic.model
    eq(ConfigHelper:buildDebugInfo({ provider = "anthropic", features = {} }).model, default,
        "none was picked: the provider's default, where the record used to say \"default\"")
    eq(ConfigHelper:buildDebugInfo({ provider = "anthropic", model = "a-model", features = {} }).model, "a-model")
    eq(ConfigHelper:buildDebugInfo({ provider = "anthropic", features = {},
        provider_settings = { anthropic = { model = "never sent" } } }).model, default, "as the chat's own record has it")
end)

TestRunner:test("each window's reply is recorded under the model that wrote it", function()
    for _idx, rel in ipairs({ "koassistant/ui/dialogs.lua", "koassistant/chat/chat_history_dialog.lua" }) do
        local calls = 0
        for call in read(rel):gmatch("history:addAssistantMessage(%b())") do
            calls = calls + 1
            TestRunner:assertTrue(call:find("ConfigHelper:getModelInfo%(") ~= nil or call:find("MachineTranslate.LABEL", 1, true) ~= nil,
                rel .. ": " .. call:sub(1, 120))
        end
        TestRunner:assertTrue(calls > 0, rel)
    end
end)

TestRunner:test("a pin made in the history names the provider that answered, not the one the reader has now", function()
    -- (the expression as the source has it)
    local source, at, found = read("koassistant/chat/chat_history_dialog.lua"), 1, 0
    while true do
        at = source:find("id = PinnedManager.generateId()", at, true)
        if not at then break end
        found = found + 1
        local expr = source:sub(at):match("\n%s*provider = ([^\n]-),\n")
        local env = { chat = { provider = "deepseek" }, config = { provider = "anthropic" } }
        eq(assert(load("return " .. expr, "provider", "t", env))(), "deepseek", expr)
        at = at + 1
    end
    eq(found, 2, "from a chat's menu and from its window")
end)

-- ── The row, the menu, the window's title ───────────────────────────────────

local STAMP = os.time({ year = 2026, month = 12, day = 23, hour = 22, min = 47 })
local function saved(more)
    local c = { id = "c1", title = "Explain: the bell", timestamp = STAMP, model = "terra", provider = "openai",
        messages = chat({ { "opus", "anthropic" }, { "opus", "anthropic" }, { "terra", "openai" } }) }
    for k, v in pairs(more or {}) do c[k] = v end
    return c
end

TestRunner:test("a row: the title, and under it when and which models; the number of messages at its end", function()
    local row = ChatList.row(saved())
    eq(row.text, "Explain: the bell")
    eq(row.list_row.detail(), "2026-12-23 22:47 \u{00B7} terra, opus")
    eq(row.list_row.right(), "6", "what the window shows: the context is not among them")
    eq(row.mandatory, nil)
    eq(ChatList.row(saved({ starred = true })).text, "\u{2605} Explain: the bell")
    eq(ChatList.row(saved({ starred = true }), { all_starred = true }).text, "Explain: the bell", "in the starred list each one is")
    eq(ChatList.row(saved({ launched_from = "window:footnote" })).text, "Footnote \u{00B7} Explain: the bell")
    eq(ChatList.row({ messages = {} }).text, "Untitled Chat")
    eq(ChatList.row({ messages = {} }).list_row.detail(), "")
end)

TestRunner:test("a row of a list across books names the book, cut where it would push the models off", function()
    local function detail(c, path) return ChatList.row(c, { document_path = path }).list_row.detail() end
    eq(detail(saved({ book_title = "The Lantern Road" }), "/books/lantern.epub"),
        "2026-12-23 \u{00B7} The Lantern Road \u{00B7} terra, opus")
    eq(detail(saved({ book_title = "The Lantern Road, or How the Ferry Came to Stand Still" }), "/books/lantern.epub"),
        "2026-12-23 \u{00B7} The Lantern Road, or How the F\u{2026} \u{00B7} terra, opus")
    eq(detail(saved(), "/books/Some file.epub"), "2026-12-23 \u{00B7} Some file \u{00B7} terra, opus", "a chat that kept no title")
    eq(detail(saved(), "__GENERAL_CHATS__"), "2026-12-23 \u{00B7} General Chat \u{00B7} terra, opus")
    eq(detail(saved(), "__LIBRARY_CHATS__"), "2026-12-23 \u{00B7} Library Chat \u{00B7} terra, opus")
end)

TestRunner:test("a row names three models and counts the rest; a window's title names the newest", function()
    local five = chat({ { "a", "p" }, { "b", "p" }, { "c", "p" }, { "d", "p" }, { "e", "p" } })
    eq(ChatList.row({ messages = five, model = "e" }).list_row.detail(), "e, d, c +2")
    eq(ChatList.models(five, "e", 1), "e +4")
    eq(ChatList.models(five, "e"), "e, d, c, b, a")
    eq(ChatList.models(chat({ { "a", "p" } }), "a", 1), "a")
    eq(ChatList.models({}, "a", 1), "a", "a chat without an answer has its record's")
    eq(ChatList.models({}, nil, 1), nil)
end)

TestRunner:test("a chat's menu names each model with its answers, and the providers where there are two", function()
    local function name(id) return ({ openai = "OpenAI", anthropic = "Anthropic", google_translate = "Google Translate" })[id] or id end
    eq(ChatList.facts(saved({ model = "opus", messages = chat({ { "opus", "anthropic" } }) }), name),
        "Date: 2026-12-23 22:47\nModel: opus\nMessages: 2", "one model: as it was")
    eq(ChatList.facts(saved(), name), "Date: 2026-12-23 22:47\nModels:\n\u{2022} terra (OpenAI): 1 answer\n"
        .. "\u{2022} opus (Anthropic): 2 answers\nMessages: 6")
    eq(ChatList.facts(saved({ model = "haiku", messages = chat({ { "opus", "anthropic" }, { "haiku", "anthropic" } }) }), name),
        "Date: 2026-12-23 22:47\nModels:\n\u{2022} haiku: 1 answer\n\u{2022} opus: 1 answer\nMessages: 4", "one provider: not said")
    eq(ChatList.facts(saved({ messages = chat({ { "Google Translate", "google_translate" }, { "terra", "openai" } }) }), name),
        "Date: 2026-12-23 22:47\nModels:\n\u{2022} terra (OpenAI): 1 answer\n\u{2022} Google Translate: 1 answer\nMessages: 4")
    eq(ChatList.facts({ timestamp = STAMP, messages = {} }, name), "Date: 2026-12-23 22:47\nModel: Unknown\nMessages: 0")
end)

-- ── The window ──────────────────────────────────────────────────────────────

local function shown(messages, model, features)
    return MessageHistory:fromSavedMessages(messages, model, "c1", nil, nil, nil)
        :createResultText("", { features = features or {} })
end

TestRunner:test("in a chat of several models every answer names its own; in a chat of one nothing is added", function()
    local AnswerLinks = require("koassistant.ui.answer_links")
    local messages = chat({ { "claude-opus-4-5-20251101", "anthropic" }, { "terra", "openai" } })
    messages[5].reasoning = "Because."
    local text = shown(messages, "terra")
    contains(text, "\u{25C9} KOAssistant:\n\nAnswer 1\n\n*[claude-opus-4-5](koashow://model/3)*\n\n---")
    contains(text, "\u{25C9} KOAssistant:\n\nAnswer 2\n\n*[terra](koashow://model/5) · [Reasoning](koashow://reasoning/5)*")
    eq(AnswerLinks.without(text):find("terra", 1, true), nil, "no words of the chat: a request made from the window leaves it out")
    local one = chat({ { "terra", "openai" }, { "terra", "openai_codex" } })
    eq(shown(one, "terra"):find("terra", 1, true), nil, "one model, by whichever provider")
    for _idx, view in ipairs({ "compact_view", "dictionary_view" }) do
        eq(shown(messages, "terra", { [view] = true }):find("terra", 1, true), nil, view .. " shows no labels")
    end
end)

-- ── The exports ─────────────────────────────────────────────────────────────

TestRunner:test("an export names every model, and each answer its own", function()
    local data = Export.fromSavedChat(saved())
    local md = Export.format(data, "full", "markdown")
    contains(md, "\n**Models:** terra (1 answer), opus (2 answers)\n")
    contains(md, "### User\nQuestion 1\n\n### KOAssistant (opus)\nAnswer 1\n")
    contains(md, "### KOAssistant (terra)\nAnswer 3")
    local text = Export.format(data, "everything", "text")
    contains(text, "\nModels: terra (1 answer), opus (2 answers)\n")
    contains(text, "KOAssistant (terra):\nAnswer 3")
    contains(Export.format(data, "qa", "markdown"), "[Explain: the bell • terra, opus]")
    contains(Export.format(data, "qa", "markdown", { plain_line = true }), "Explain: the bell • terra, opus\n")
    -- from the open window, the same
    local history = MessageHistory:fromSavedMessages(saved().messages, "terra", "c1", "Explain", nil, nil)
    contains(Export.format(Export.fromHistory(history), "full", "markdown"), "**Models:** terra (1 answer), opus (2 answers)")
end)

TestRunner:test("an export of a chat of one model reads as it did", function()
    local data = Export.fromSavedChat(saved({ model = "opus", messages = chat({ { "opus", "anthropic" }, { "opus", "anthropic" } }) }))
    local md = Export.format(data, "full", "markdown")
    contains(md, "\n**Model:** opus\n")
    contains(md, "### KOAssistant\nAnswer 1")
    contains(Export.format(data, "full", "text"), "\nModel: opus\n")
    contains(Export.format(data, "qa", "markdown"), "[Explain: the bell • opus]")
    contains(Export.format(Export.fromSavedChat({ messages = {} }), "full", "markdown"), "**Model:** Unknown")
end)

-- ── The four lists ──────────────────────────────────────────────────────────

-- The history's module on stand-ins; the page is what ChatList.page was handed
local function withLists(fn)
    local searchers = package.searchers or package.loaders -- luacheck: ignore
    local served = {}
    local function inert(name)
        if not (name:match("^ui/") or name:match("^apps/") or name == "dispatcher") then return nil end
        return function()
            served[#served + 1] = name
            local stub
            stub = setmetatable({}, { __index = function() return function() return stub end end,
                __call = function() return stub end })
            return stub
        end
    end
    local NAME = "koassistant.chat.chat_history_dialog"
    local had, page = package.loaded[NAME], ChatList.page
    package.loaded[NAME] = nil
    local shown_pages = {}
    ChatList.page = function(o) shown_pages[#shown_pages + 1] = o return o end
    table.insert(searchers, inert)
    local ok, err = pcall(function()
        fn(require(NAME), shown_pages)
    end)
    for i = #searchers, 1, -1 do if searchers[i] == inert then table.remove(searchers, i) end end
    for _idx, name in ipairs(served) do package.loaded[name] = nil end
    package.loaded[NAME], ChatList.page = had, page
    if not ok then error(err, 0) end
end

local function manager(left)
    return {
        getChatsUnified = function() return left.book end,
        getStarredChats = function() return left.starred end,
        getChatsByTag = function() return left.tag end,
        getChatsByDomain = function() return { d1 = left.domain } end,
        getAllDocumentsUnified = function() return {} end,
    }
end

TestRunner:test("the book's, the starred, a tag's and a domain's chats: one row and one page", function()
    local entry = { chat = saved({ starred = true, book_title = "The Lantern Road" }), document_path = "/books/lantern.epub" }
    local m = manager({ book = { entry.chat }, starred = { entry }, tag = { entry }, domain = { entry } })
    withLists(function(CHD, pages)
        local book = { path = "/books/lantern.epub", title = "The Lantern Road" }
        CHD:showChatsForDocument(nil, book, m, {}, nil)
        CHD:showStarredChats(nil, m, {}, nil)
        CHD:showChatsForTag(nil, "keep", m, {})
        CHD:showChatsForDomain(nil, "d1", { entry }, { d1 = { name = "History" } }, m, {})
        eq(#pages, 4)
        local function first(i) return pages[i].item_table[1].text .. " | " .. pages[i].item_table[1].list_row.detail() end
        eq(pages[1].title, "Chats: The Lantern Road")
        eq(first(1), "\u{2605} Explain: the bell | 2026-12-23 22:47 \u{00B7} terra, opus")
        eq(pages[2].title, "Starred Chats")
        eq(first(2), "Explain: the bell | 2026-12-23 \u{00B7} The Lantern Road \u{00B7} terra, opus")
        eq(pages[3].title, "#keep (1)")
        eq(first(3), "\u{2605} Explain: the bell | 2026-12-23 \u{00B7} The Lantern Road \u{00B7} terra, opus")
        eq(pages[4].title, "History (1)")
        eq(first(4), first(3))
        -- the menu: a book's list and the starred ones have it, as before
        for i, icon in ipairs({ "appbar.menu", "appbar.menu", "none", "none" }) do
            eq(pages[i].title_bar_left_icon or "none", icon, "page " .. i)
            eq(type(pages[i].onLeftButtonTap), icon == "none" and "nil" or "function")
        end
    end)
end)

TestRunner:test("a tap opens the chat's menu on the list, and a change shows the same list again", function()
    local entry = { chat = saved({ book_title = "The Lantern Road" }), document_path = "/books/lantern.epub" }
    local left = { tag = { entry }, domain = { entry }, book = { entry.chat }, starred = { entry } }
    local m = manager(left)
    withLists(function(CHD, pages)
        local asked
        CHD.showChatOptions = function(_self, _ui, path, c, _m, _config, book, _nav, again)
            asked = { path = path, chat = c, book = book, again = again }
        end
        CHD:showChatsForDomain(nil, "d1", { entry }, { d1 = { name = "History" } }, m, {})
        pages[1].item_table[1].callback()
        eq(asked.path .. "|" .. asked.chat.id .. "|" .. asked.book.title, "/books/lantern.epub|c1|The Lantern Road")
        asked.again()
        eq(#pages, 2)
        eq(pages[2].title, "History (1)")
        -- its last chat gone: the list above it, never an empty page
        local went
        CHD.showChatsByDomainBrowser = function() went = "domains" end
        left.domain = {}
        asked.again()
        eq(#pages, 2)
        eq(went, "domains")
        -- the arrow at the bottom
        went = nil
        pages[2].onReturn()
        eq(went, "domains")
    end)
end)

TestRunner:test("while a chat is picked to attach, a tap hands it over and the page has no menu", function()
    local entry = { chat = saved({ book_title = "The Lantern Road" }), document_path = "/books/lantern.epub" }
    local general = { chat = saved(), document_path = "__GENERAL_CHATS__" }
    local m = manager({ book = { entry.chat }, starred = { entry, general } })
    withLists(function(CHD, pages)
        local got
        local nav = { select_mode = { on_select = function(attachment) got = attachment end } }
        CHD.showChatOptions = function() error("no menu here") end
        CHD:showChatsForDocument(nil, { path = "/books/lantern.epub", title = "The Lantern Road" }, m, {}, nav)
        eq(pages[1].title, "Select chat to attach: The Lantern Road")
        eq(pages[1].title_bar_left_icon, nil)
        pages[1].item_table[1].callback()
        eq(got.type .. "|" .. got.title .. "|" .. got.book_title, "chat|Explain: the bell|The Lantern Road")
        CHD:showStarredChats(nil, m, {}, nav)
        eq(pages[2].title_bar_left_icon, nil)
        pages[2].item_table[2].callback()
        eq(got.book_title, nil, "a general chat is no book's")
    end)
end)

TestRunner:test("the X-Ray browser's own list: its chats alone, without their label, and no menu", function()
    local m = manager({ book = { saved({ launched_from = "xray_chat" }), saved({ id = "c2", title = "Another" }) } })
    withLists(function(CHD, pages)
        CHD:showChatsForDocument(nil, { path = "/books/lantern.epub", title = "The Lantern Road" }, m, {},
            { filter_launched_from = "xray_chat", list_title = "X-Ray chats", close_on_up = true })
        eq(#pages[1].item_table, 1)
        eq(pages[1].item_table[1].text, "Explain: the bell")
        eq(pages[1].title, "X-Ray chats")
        eq(pages[1].title_bar_left_icon, nil)
        CHD.showChatHistoryBrowser = function() error("the page it was opened from is under it") end
        pages[1].onReturn()
    end)
end)

TestRunner:summary()
return TestRunner.failed == 0
