-- A chat's answer that is waited for behind the page (B930, issue #131): the
-- offer each request of a chat carries, what happens to an answer that comes
-- while the reader reads on (saved as the Auto-save settings say, else it
-- waits unsaved), a request that brings nothing, and a chat that goes on after
-- its book was closed or another one opened. This file drives
-- koassistant/chat/background_chat.lua on the real list module and the real
-- save rule, over stand-ins shaped like KOReader's widgets; the list itself is
-- test_background_tasks.lua, the record a save builds test_chat_record_kind.lua,
-- the real windows the local real-app run.
--
-- Run: lua tests/unit/test_background_chat.lua  (or lua tests/run_tests.lua --unit)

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
local plugin_dir = setupPaths()
require("mock_koreader")

local TestRunner = require("test_runner"):new()
local function suite(name) print(string.format("\n  [%s]", name)) end

local OWN_KEYS = {
    "ui/uimanager", "ui/widget/notification", "ui/widget/infomessage", "ui/widget/confirmbox",
    "ui/widget/buttondialog", "ui/network/manager", "device",
    "koassistant.ui.background_tasks", "koassistant.chat.background_chat",
    "koassistant.ui.dialogs", "koassistant.chat.chat_history_dialog",
    "koassistant.chat.chat_history_manager", "koassistant.request.message_history",
    "koassistant.artifacts.action_cache", "koassistant.api.response_parser",
}
local saved = {}
for _idx, k in ipairs(OWN_KEYS) do saved[k] = package.loaded[k] end
-- (a module this file is the first to load holds this file's stand-ins: it is
-- taken out again at the end)
local loaded_before = {}
for name in pairs(package.loaded) do loaded_before[name] = true end

local shown, queue
package.loaded["ui/uimanager"] = {
    show = function(_self, w) shown[#shown + 1] = w end,
    close = function() end,
    scheduleIn = function(_self, sec, fn) queue[#queue + 1] = { sec = sec, fn = fn } end,
    nextTick = function(_self, fn) fn() end,
    unschedule = function(_self, fn)
        for i = #queue, 1, -1 do if queue[i].fn == fn then table.remove(queue, i) end end
    end,
}
local function class(kind)
    return { new = function(_self, o)
        o = o or {}
        o.kind = kind
        return o
    end }
end
package.loaded["ui/widget/notification"] = class("toast")
package.loaded["ui/widget/infomessage"] = class("message")
package.loaded["ui/widget/confirmbox"] = class("confirm")
package.loaded["ui/widget/buttondialog"] = class("dialog")
package.loaded["device"] = {
    screen = { getWidth = function() return 1000 end, getHeight = function() return 1400 end },
    hasWifiManager = function() return true end,
}
package.loaded["ui/network/manager"] = {
    isWifiOn = function() return true end,
    isConnected = function() return true end,
    runWhenConnected = function(_self, fn) fn() end,
}

for _idx, k in ipairs({ "koassistant.ui.background_tasks", "koassistant.chat.background_chat",
    "koassistant.chat.chat_history_manager" }) do package.loaded[k] = nil end
local BackgroundTasks = require("koassistant.ui.background_tasks")
local BackgroundChat = require("koassistant.chat.background_chat")
local MessageHistory = require("koassistant.request.message_history")
local ChatHistoryManager = require("koassistant.chat.chat_history_manager")

-- The windows a chat is opened in, as far as this module calls them
-- (the window on screen is the one the single-chat slot names, as in the app)
local CANCELLED = "Request cancelled by user."
local opened_windows
local real_active = rawget(_G, "ActiveChatViewer")
package.loaded["koassistant.ui.dialogs"] = {
    isUserCancel = function(err) return err == CANCELLED end,
    showResponseDialog = function(title, history, text, add, config, path, plugin, meta, launch, ui, later)
        local window = { title = title, history = history, original_history = history, text = text, add = add,
            config = config, path = path, plugin = plugin, meta = meta, launch = launch, ui = ui, later = later,
            askAnotherQuestion = function(self) self.box = self.reply_draft or "" end }
        opened_windows[#opened_windows + 1] = window
        _G.ActiveChatViewer = window
    end,
}
local list_window = { current_chat_viewer = nil }
package.loaded["koassistant.chat.chat_history_dialog"] = list_window

-- The chat store: what a save writes, by path and id
local BOOK, OTHER = "/books/lantern.epub", "/books/salt.epub"
local store
local real_new = ChatHistoryManager.new
ChatHistoryManager.new = function()
    return setmetatable({
        getChatById = function(_self, path, id) return store[path] and store[path][id] or nil end,
        saveGeneralChat = function(_self, record) store["__GENERAL_CHATS__"][record.id] = record return record.id end,
        saveLibraryChat = function(_self, record) store["__LIBRARY_CHATS__"][record.id] = record return record.id end,
        saveChatToDocSettings = function(_self, ui, record)
            store.ui = ui
            store[record.document_path][record.id] = record
            return record.id
        end,
        chatPlaces = function() return { "__GENERAL_CHATS__", "__LIBRARY_CHATS__", BOOK, OTHER } end,
        getChatsUnified = function(_self, _ui, path)
            local out = {}
            for _id, record in pairs(store[path]) do out[#out + 1] = record end
            return out
        end,
    }, { __index = ChatHistoryManager })
end

-- The plugin instance that is there: KOReader makes one for each reader and
-- one for the file browser
local function instance(book)
    local plugin = { settings = {
        data = {}, readSetting = function() return nil end, saveSetting = function() end, flush = function() end,
    } }
    plugin.ui = { koassistant = plugin, document = book and { file = book } or nil }
    return plugin
end
local live
local real_instance = BackgroundTasks.pluginInstance
BackgroundTasks.pluginInstance = function() return live end

local function fresh()
    BackgroundTasks._reset()
    shown, queue, opened_windows = {}, {}, {}
    _G.ActiveChatViewer = nil
    store = { [BOOK] = {}, [OTHER] = {}, ["__GENERAL_CHATS__"] = {}, ["__LIBRARY_CHATS__"] = {} }
    list_window.current_chat_viewer = nil
    live = instance(BOOK)
end
local function last(kind)
    for i = #shown, 1, -1 do if shown[i].kind == kind then return shown[i] end end
end
local function count(kind)
    local n = 0
    for _idx, w in ipairs(shown) do if w.kind == kind then n = n + 1 end end
    return n
end
local function rowTexts()
    local out = {}
    for _idx, row in ipairs(BackgroundTasks.rows()) do out[#out + 1] = row.text .. " | " .. row.verb end
    return table.concat(out, "\n")
end
-- What a waiting window hands over with its button
local function window()
    local w = { stops = 0, sleeps = 0, closes = 0 }
    w.controls = {
        stop = function() w.stops = w.stops + 1 end,
        sleep = function()
            w.sleeps = w.sleeps + 1
            return true
        end,
        close = function() w.closes = w.closes + 1 end,
    }
    return w
end
-- The Background button of the window a request waits in, tapped
local function sendAway(config)
    local w = window()
    BackgroundTasks.offerOf(config):button(w.controls).callback()
    return w
end

-- A chat as its window is built from it. `action` = an action whose answer is
-- a chat; without it the chat was typed.
local function chat(opts)
    opts = opts or {}
    local history = MessageHistory:new(nil, opts.action, opts.action and opts.action:lower())
    history.source_highlight = opts.passage
    history.source_input = opts.typed
    history:addUserMessage("[Context]", true)
    if opts.typed then history:addUserMessage(opts.typed) end
    return {
        title = opts.action or "Chat", history = history, text = opts.passage,
        config = { provider = "one", model = "a-model", features = opts.features or {} },
        document_path = opts.path == nil and BOOK or opts.path or nil,
        plugin = opts.plugin or live, ui = (opts.plugin or live).ui,
        book_metadata = { title = "The Lantern Road", author = "Ada Venn" },
        launch_context = opts.launch,
    }
end
local ANSWER = "The keeper of the light."
local function answer(c, text)
    c.history:addAssistantMessage(text or ANSWER, "a-model")
end

suite("A first answer")

TestRunner:test("a chat is known by its question; an action's by its name and the passage", function()
    fresh()
    local function name(c, question)
        local title, action = BackgroundChat.subject(c.history, question, "The Lantern Road")
        return tostring(action) .. " / " .. title
    end
    TestRunner:assertEqual(name(chat({ typed = "Who is Orsolya?" })), "nil / Who is Orsolya?")
    TestRunner:assertEqual(name(chat({ typed = "Who is Orsolya?", passage = "the lamp room" })), "nil / Who is Orsolya?",
        "a question about a passage: the question")
    TestRunner:assertEqual(name(chat({ action = "Explain", passage = "the lamp room", typed = "shortly" })), "Explain / the lamp room",
        "an action: the passage")
    TestRunner:assertEqual(name(chat({ action = "Explain", typed = "shortly" })), "Explain / shortly")
    TestRunner:assertEqual(name(chat({ action = "Explain" })), "Explain / The Lantern Road", "nothing else at hand: the book")
    TestRunner:assertEqual(name(chat({ action = "Explain", passage = "the lamp room" }), "And her brother?"),
        "Explain / And her brother?", "a reply: its question")
    TestRunner:assertEqual(name(chat({ typed = "  \n " })), "nil / The Lantern Road", "blank is nothing")
end)

TestRunner:test("a chat with a language of its own goes out on a copy, which carries the same offer to its window", function()
    fresh()
    local history = MessageHistory:new(nil, nil)
    history:addUserMessage("Who keeps the bridge?", false)
    local config = { system = { text = "Always respond in English." }, features = { _session_language = "French" } }
    local prompts = require("koassistant.prompts.system_prompts")
    local real_pick = prompts.withPickedLanguage
    prompts.withPickedLanguage = function(system, language) return { text = system.text .. " " .. language } end
    local offer = BackgroundChat.offer(config, history, {})
    local sent = require("koassistant.tools.book_tool_runner").pickedLanguageConfig(config)
    prompts.withPickedLanguage = real_pick
    TestRunner:assertTrue(sent ~= config, "a copy goes out")
    TestRunner:assertTrue(BackgroundTasks.offerOf(sent) == offer, "with the offer of the request")
end)

TestRunner:test("sent away and answered: saved as the settings say, told, and View opens the chat's window", function()
    fresh()
    local c = chat({ typed = "Who is Orsolya?", passage = "the lamp room", launch = { title = "Another Book" } })
    local sent = {}
    BackgroundChat.send(c, c.config, function(plugin, ui) sent[#sent + 1] = { plugin = plugin, ui = ui } end)
    TestRunner:assertEqual(#sent, 1, "on the wire")
    TestRunner:assertTrue(sent[1].plugin == live and sent[1].ui == live.ui, "with the plugin and the reader it was typed in")
    -- (the router's own copy of its config reaches the window)
    local merged = require("koassistant.core.config_helper"):mergeWithDefaults(c.config, "custom_test")
    TestRunner:assertFalse(BackgroundChat.isAway(c.history), "waited for so far")
    local w = sendAway(merged)
    TestRunner:assertEqual(w.closes, 1, "the waiting window leaves")
    TestRunner:assertEqual(rowTexts(), "Chat: Who is Orsolya? | Stop", "its row")
    TestRunner:assertEqual(last("toast").text, "You will be told when the answer is ready.")
    TestRunner:assertTrue(BackgroundChat.isAway(c.history))
    answer(c)
    TestRunner:assertTrue(BackgroundChat.arrived(c), "the caller shows nothing")
    TestRunner:assertEqual(#opened_windows, 0, "no window in the middle of reading")
    local record = store[BOOK][c.history.conversation_id]
    TestRunner:assertTrue(record ~= nil, "saved with its book")
    TestRunner:assertEqual(#record.messages .. "," .. record.original_highlighted_text .. "," .. record.launch_context.title,
        "3,the lamp room,Another Book", "whole, as its window would have saved it")
    TestRunner:assertEqual(c.config.features.chat_saved, true)
    TestRunner:assertEqual(last("confirm").text, "Your answer is ready:\n\nWho is Orsolya?")
    TestRunner:assertEqual(rowTexts(), "Chat: Who is Orsolya? | View")
    last("confirm").cancel_callback()
    TestRunner:assertEqual(last("toast").text, "Kept under Background tasks.")
    BackgroundTasks.rows()[1].task:open()
    TestRunner:assertEqual(#opened_windows, 1)
    local o = opened_windows[1]
    TestRunner:assertTrue(o.history == c.history and o.config == c.config and o.path == BOOK and o.text == "the lamp room", "the chat itself")
    TestRunner:assertEqual(tostring(o.later.reply) .. "," .. tostring(o.later.window) .. "," .. tostring(o.box), "false,nil,nil",
        "a first answer")
    TestRunner:assertEqual(#BackgroundTasks.rows(), 0, "its row leaves")
    TestRunner:assertEqual(c.config.features.expanded_from_skip, nil, "the Save button says that it is saved")
end)

TestRunner:test("Auto-save All Chats off: it waits unsaved, and nothing warns a reader who does not save chats", function()
    fresh()
    local c = chat({ action = "Explain", passage = "the lamp room", features = { auto_save_all_chats = false } })
    BackgroundChat.send(c, c.config, function() end)
    sendAway(c.config)
    answer(c)
    TestRunner:assertTrue(BackgroundChat.arrived(c))
    TestRunner:assertEqual(next(store[BOOK]), nil, "nothing is saved that the reader did not save")
    last("confirm").cancel_callback()
    TestRunner:assertEqual(last("toast").text, "Kept under Background tasks.")
    TestRunner:assertEqual(rowTexts(), "Explain: the lamp room | View")
    BackgroundTasks.show()
    last("dialog").buttons[1][1].callback()
    local page = last("dialog")
    TestRunner:assertEqual(page.title, "Explain: the lamp room\n\nReady.")
    local asked = count("confirm")
    page.buttons[1][2].callback()
    TestRunner:assertEqual(#BackgroundTasks.rows() .. "," .. count("confirm") - asked, "0,0", "Remove takes it away, unasked")
    -- opened: its Save button saves it, as in the window of a chat of today
    c = chat({ action = "Explain", passage = "the lamp room", features = { auto_save_all_chats = false } })
    BackgroundChat.send(c, c.config, function() end)
    sendAway(c.config)
    answer(c)
    BackgroundChat.arrived(c)
    last("confirm").ok_callback()
    TestRunner:assertEqual(#opened_windows, 1, "View")
    TestRunner:assertEqual(opened_windows[1].config.features.expanded_from_skip, nil, "(auto-save never handled this chat)")
end)

TestRunner:test("Auto-save on and the chat could not be saved: it waits unsaved, and its Save button works", function()
    fresh()
    -- (a translation, a word looked up: an action whose answers are not kept)
    local c = chat({ action = "Translate", passage = "the lamp room", features = { storage_key = "__SKIP__" } })
    BackgroundChat.send(c, c.config, function() end)
    sendAway(c.config)
    answer(c)
    TestRunner:assertTrue(BackgroundChat.arrived(c))
    TestRunner:assertEqual(next(store[BOOK]), nil)
    last("confirm").cancel_callback()
    TestRunner:assertEqual(last("toast").text, "Kept under Background tasks.")
    TestRunner:assertEqual(c.config.features.expanded_from_skip, true, "a Save button that saves, not one that says Autosaved")
end)

TestRunner:test("waited for in its window: the caller shows it, and the finished request offers nothing", function()
    fresh()
    local c = chat({ typed = "Who is Orsolya?" })
    BackgroundChat.send(c, c.config, function() end)
    answer(c)
    TestRunner:assertFalse(BackgroundChat.arrived(c), "the caller goes on")
    TestRunner:assertEqual(next(store[BOOK]), nil, "with its own save")
    TestRunner:assertFalse(BackgroundTasks.offerOf(c.config):open(), "no Background button any more")
    TestRunner:assertEqual(#shown, 0)
    -- a chat with no offer at all (a machine translation's window)
    local plain = chat({ typed = "Who?" })
    TestRunner:assertFalse(BackgroundChat.isAway(plain.history))
    TestRunner:assertFalse(BackgroundChat.arrived(plain))
    TestRunner:assertFalse(BackgroundChat.failed(plain.history, "HTTP 500"))
end)

suite("Another book by then")

TestRunner:test("the book was closed and another opened: saved with its own book, and nothing of the open one goes with it", function()
    fresh()
    local passage = { text = "the lamp room", pos0 = "a", pos1 = "b" }
    local c = chat({ typed = "Who is Orsolya?", passage = "the lamp room", features = { selection_data = passage } })
    local home = live
    BackgroundChat.send(c, c.config, function() end)
    sendAway(c.config)
    live = instance(OTHER)
    answer(c)
    BackgroundChat.arrived(c)
    TestRunner:assertTrue(store[BOOK][c.history.conversation_id] ~= nil, "its own book's chat")
    TestRunner:assertEqual(next(store[OTHER]), nil)
    TestRunner:assertTrue(store.ui == live.ui, "written through the reader that is there")
    last("confirm").ok_callback()
    local o = opened_windows[1]
    TestRunner:assertTrue(o.plugin == live, "the plugin that is there")
    TestRunner:assertEqual(o.ui, nil, "no reader: the open book's place and text are not this chat's")
    TestRunner:assertEqual(o.config.features.selection_data, nil, "a passage of another book takes no note here")
    TestRunner:assertEqual(o.config.features._xray_entry_book, BOOK, "a highlight-shaped chat names its book")
    -- its own book open again: the passage is back, and the name is not needed
    live = home
    local plugin, ui = BackgroundChat.nowOpen(c)
    TestRunner:assertTrue(plugin == home and ui == home.ui)
    TestRunner:assertTrue(c.config.features.selection_data == passage)
    TestRunner:assertEqual(c.config.features._xray_entry_book, nil)
end)

TestRunner:test("a chat about the book itself, and one about no book", function()
    fresh()
    local c = chat({ typed = "What is it about?", features = { is_book_context = true } })
    live = instance(OTHER)
    local _plugin, ui = BackgroundChat.nowOpen(c)
    TestRunner:assertEqual(ui, nil, "another book is open")
    TestRunner:assertEqual(c.config.features._xray_entry_book, nil, "its book is in its book_metadata, as ever")
    live = instance(nil)
    _plugin, ui = BackgroundChat.nowOpen(c)
    TestRunner:assertEqual(ui, nil, "the file browser is no reader of this book")
    for _idx, path in ipairs({ "__GENERAL_CHATS__", "__LIBRARY_CHATS__" }) do
        local g = chat({ typed = "Hello", path = path, features = { is_general_context = true } })
        live = instance(OTHER)
        _plugin, ui = BackgroundChat.nowOpen(g)
        TestRunner:assertTrue(ui == live.ui, "a chat of no book goes on wherever the reader is: " .. path)
        TestRunner:assertEqual(g.config.features._xray_entry_book, nil)
    end
    -- the plugin a run was started from is gone, and none is there (KOReader closing)
    live = nil
    local d = chat({ typed = "Hello", plugin = instance(BOOK) })
    local plugin, reader = BackgroundChat.nowOpen(d)
    TestRunner:assertTrue(plugin == d.plugin and reader == d.plugin.ui, "the one it knows")
end)

TestRunner:test("a rerun's handles follow, on the chat's config and on the copy a request went out with", function()
    fresh()
    local c = chat({ action = "Explain", passage = "the lamp room", features = { selection_data = { text = "x" } } })
    c.config._rerun_action, c.config._rerun_ui, c.config._rerun_plugin = {}, live.ui, live
    local attempt = { features = { selection_data = c.config.features.selection_data } }
    live = instance(OTHER)
    BackgroundChat.nowOpen(c, attempt)
    TestRunner:assertTrue(c.config._rerun_ui == live.ui and c.config._rerun_plugin == live)
    for _idx, cfg in ipairs({ c.config, attempt }) do
        TestRunner:assertEqual(cfg.features.selection_data, nil)
        TestRunner:assertEqual(cfg.features._xray_entry_book, BOOK, "a copy without web search is the same chat")
    end
end)

suite("A request that brings nothing")

TestRunner:test("a first question that failed behind the page: one message that names it, and the typed text can be had back", function()
    fresh()
    local c = chat({ typed = "Who is Orsolya?" })
    BackgroundChat.send(c, c.config, function() end)
    sendAway(c.config)
    live = instance(OTHER)
    TestRunner:assertTrue(BackgroundChat.failed(c.history, "HTTP 500: overloaded", "Who is Orsolya?"))
    TestRunner:assertEqual(last("message").text,
        "The answer made in the background (Who is Orsolya?) could not be finished.\n\nHTTP 500: overloaded\n\n"
        .. "What you typed is kept. To get it back, open the Chat/Action window, tap the gear ⚙, then \"Restore last input\".")
    TestRunner:assertEqual(live._last_input, "Who is Orsolya?", "in the plugin that is there now")
    TestRunner:assertEqual(#BackgroundTasks.rows(), 0, "its row leaves")
    -- the words are the input window's own
    local f = assert(io.open(plugin_dir .. "/koassistant/ui/dialogs.lua", "r"))
    local dialogs = f:read("*a")
    f:close()
    TestRunner:assertTrue(dialogs:find('_("Restore last input")', 1, true) ~= nil and dialogs:find("plugin._last_input", 1, true) ~= nil,
        "the row the message names")
end)

TestRunner:test("stopped from the list: nothing is said, and an action's failure promises no typed text", function()
    fresh()
    local c = chat({ typed = "Who is Orsolya?" })
    BackgroundChat.send(c, c.config, function() end)
    sendAway(c.config)
    local before = #shown
    TestRunner:assertTrue(BackgroundChat.failed(c.history, CANCELLED, "Who is Orsolya?"))
    TestRunner:assertEqual(#shown, before, "the reader stopped it")
    TestRunner:assertEqual(#BackgroundTasks.rows(), 0)
    TestRunner:assertEqual(live._last_input, "Who is Orsolya?", "what was typed is there all the same")
    local a = chat({ action = "Explain", passage = "the lamp room" })
    BackgroundChat.send(a, a.config, function() end)
    sendAway(a.config)
    BackgroundChat.failed(a.history, "HTTP 500", "")
    TestRunner:assertEqual(last("message").text,
        "The answer made in the background (Explain: the lamp room) could not be finished.\n\nHTTP 500")
    -- waited for: its window says it
    local w = chat({ typed = "Who?" })
    BackgroundChat.send(w, w.config, function() end)
    TestRunner:assertFalse(BackgroundChat.failed(w.history, "HTTP 500", "Who?"))
end)

suite("A reply")

-- A reply as a chat's window sends it: the question in the history, the offer,
-- the window the chat is read in
local function reply(c, question)
    local r = { chat = c, resends = 0, reopened = {} }
    r.viewer = { closes = 0, onClose = function(self) self.closes = self.closes + 1 end }
    c.history:addUserMessage(question)
    r.sent = BackgroundChat.offerReply({
        config = c.config, history = c.history, question = question,
        window = function() return r.viewer end,
        resend = function() r.resends = r.resends + 1 end,
        reopen = function(draft)
            r.reopened[#r.reopened + 1] = draft or "no draft"
            BackgroundChat.open(c, { reply = true, window = r.sent.window, draft = draft })
        end,
    })
    return r
end
local function savedChat(opts)
    opts = opts or {}
    opts.typed = opts.typed or "Who is Orsolya?"
    local c = chat(opts)
    answer(c)
    if opts.unsaved then return c end
    c.history.chat_id = c.history.conversation_id
    store[c.document_path][c.history.chat_id] = { id = c.history.chat_id, messages = { 1, 2, 3 } }
    return c
end

TestRunner:test("sent away, the chat's window leaves with the waiting one, and View brings the chat back at its new answer", function()
    fresh()
    local c = savedChat()
    TestRunner:assertTrue(BackgroundChat.mayReply(c.history, BOOK))
    local r = reply(c, "And her brother?")
    TestRunner:assertEqual(r.sent.window, nil, "both windows stand")
    local w = sendAway(c.config)
    TestRunner:assertEqual(w.closes .. "," .. r.viewer.closes, "1,1", "both leave")
    TestRunner:assertTrue(r.sent.window == r.viewer)
    TestRunner:assertEqual(rowTexts(), "Chat: And her brother? | Stop", "known by the reply's question")
    answer(c, "Drowned at the narrows.")
    TestRunner:assertTrue(BackgroundChat.arrived(c, r.sent))
    TestRunner:assertEqual(#store[BOOK][c.history.chat_id].messages, 5, "saved")
    last("confirm").ok_callback()
    local later = opened_windows[1].later
    TestRunner:assertTrue(later.reply == true and later.window == r.viewer, "as the reader had that window")
    TestRunner:assertEqual(opened_windows[1].box, nil, "an answer came: no reply box opens")
    TestRunner:assertEqual(#r.reopened, 0)
end)

TestRunner:test("a reply is saved by the rule of a reply: in a saved chat, or with every chat saved", function()
    fresh()
    local function run(features, unsaved)
        local c = savedChat({ features = features, unsaved = unsaved })
        local r = reply(c, "And her brother?")
        sendAway(c.config)
        answer(c, "Drowned at the narrows.")
        BackgroundChat.arrived(c, r.sent)
        last("confirm").cancel_callback()
        local record = store[BOOK][c.history.conversation_id]
        return record and #record.messages or 0
    end
    TestRunner:assertEqual(run({ auto_save_all_chats = false, chat_saved = true }), 5, "Auto-save Continued Chats")
    TestRunner:assertEqual(run({ auto_save_all_chats = false }, true), 0, "a chat that was never saved")
    TestRunner:assertEqual(run({ auto_save_all_chats = false, auto_save_chats = false, chat_saved = true }), 3,
        "saved by hand before: what is in the store is the older chat")
end)

TestRunner:test("a reply that failed: No answer in the list, and the chat opens with the question in its box", function()
    fresh()
    local c = savedChat()
    local r = reply(c, "And her brother?")
    sendAway(c.config)
    -- (the chat's window takes the unanswered question back out first)
    c.history:removeLastUserMessage()
    TestRunner:assertTrue(BackgroundChat.failed(c.history, "HTTP 500: overloaded"))
    TestRunner:assertEqual(rowTexts(), "No answer: And her brother? | View")
    local ask = last("confirm")
    TestRunner:assertEqual(ask.text, "The answer made in the background (And her brother?) could not be finished.\n\n"
        .. "HTTP 500: overloaded\n\nThe chat and what you typed are kept.")
    TestRunner:assertEqual(ask.ok_text .. "," .. ask.cancel_text, "Open chat,Later")
    ask.cancel_callback()
    TestRunner:assertEqual(last("toast").text, "Kept under Background tasks.", "the chat itself is saved")
    BackgroundTasks.rows()[1].task:open()
    TestRunner:assertEqual(r.reopened[1], "And her brother?")
    TestRunner:assertEqual(opened_windows[1].box, "And her brother?", "in the reply box, which is open")
    TestRunner:assertEqual(#c.history:getMessages(), 3, "and not in the chat")
    TestRunner:assertEqual(#BackgroundTasks.rows(), 0)
end)

TestRunner:test("what was attached to it is attached again as its chat opens, not before", function()
    fresh()
    local Attachments = require("koassistant.request.attachments")
    Attachments.clear()
    local c = savedChat()
    Attachments.addTo(c.history, { { type = "note", label = "Note", text = "mine" } }, {}, BOOK)
    reply(c, "And her brother?")
    sendAway(c.config)
    c.history:removeLastUserMessage()
    BackgroundChat.failed(c.history, "HTTP 500: overloaded")
    last("confirm").cancel_callback()
    TestRunner:assertEqual(Attachments.count(), 0, "another window's list may stand there now")
    BackgroundTasks.rows()[1].task:open()
    TestRunner:assertEqual(Attachments.labels(), "Note")
    TestRunner:assertEqual(#c.history:getMessages(), 3)
    Attachments.clear()
end)

TestRunner:test("a reply that was stopped: no question, and its row stays", function()
    fresh()
    local c = savedChat({ unsaved = true, features = { auto_save_all_chats = false } })
    reply(c, "And her brother?")
    sendAway(c.config)
    c.history:removeLastUserMessage()
    local asked = count("confirm")
    TestRunner:assertTrue(BackgroundChat.failed(c.history, CANCELLED))
    TestRunner:assertEqual(count("confirm"), asked, "the reader stopped it: nothing is asked")
    TestRunner:assertEqual(rowTexts(), "No answer: And her brother? | View")
    BackgroundTasks.show()
    last("dialog").buttons[1][1].callback()
    TestRunner:assertEqual(last("dialog").title, "Chat: And her brother?\n\nNo answer came. What you typed is in the chat's reply box.")
end)

TestRunner:test("a sleep stops a reply: sent again once by itself, then by Resume alone, and Stop gives the question back", function()
    fresh()
    local c = savedChat()
    local r = reply(c, "And her brother?")
    local w = sendAway(c.config)
    BackgroundTasks.onSuspend()
    TestRunner:assertEqual(w.sleeps, 1, "taken off the wire")
    TestRunner:assertEqual(rowTexts(), "Waiting for Wi-Fi: And her… | Resume")
    BackgroundTasks.onNetworkConnected()
    TestRunner:assertEqual(r.resends, 0, "a few seconds later, not at once")
    table.remove(queue, 1).fn()
    TestRunner:assertEqual(r.resends, 1, "by itself")
    TestRunner:assertEqual(rowTexts(), "Chat: And her brother? | Stop", "on its way again")
    TestRunner:assertEqual(last("message"), nil, "and nothing is said")
    -- a second sleep: the next send is the reader's
    BackgroundTasks.onSuspend()
    TestRunner:assertEqual(rowTexts(), "Stopped by sleep: And her… | Resume", "no row says that it waits for Wi-Fi")
    BackgroundTasks.onNetworkConnected()
    table.remove(queue, 1).fn()
    TestRunner:assertEqual(r.resends, 1, "a further send may be paid for")
    TestRunner:assertEqual(last("message").text, "The answer made in the background (And her brother?) was stopped by the device's sleep more than once.\n\n"
        .. "It was not sent again, since a provider may charge for every send. Resume it from Background tasks.")
    BackgroundTasks.show()
    last("dialog").buttons[1][2].callback()
    TestRunner:assertEqual(r.resends, 2, "Resume")
    BackgroundTasks.onSuspend()
    BackgroundTasks.show()
    last("dialog").buttons[1][1].callback()
    local page = last("dialog")
    page.buttons[1][2].callback()
    last("confirm").ok_callback()
    TestRunner:assertEqual(rowTexts(), "No answer: And her brother? | View", "stopped with nothing on the wire: nobody else would have said so")
    BackgroundTasks.rows()[1].task:open()
    TestRunner:assertEqual(#c.history:getMessages(), 3, "the question that still stood in the chat is taken out")
    TestRunner:assertEqual(opened_windows[1].box, "And her brother?", "and is in the reply box")
end)

TestRunner:test("a chat goes on from the list while it is there, and never from a window that is older than the store", function()
    fresh()
    local c = savedChat()
    reply(c, "And her brother?")
    sendAway(c.config)
    TestRunner:assertFalse(BackgroundChat.mayReply(c.history, BOOK), "on its way")
    TestRunner:assertEqual(last("message").text,
        "This chat has an answer on its way, or one you have not opened yet, under Background tasks. Open it from there to go on.")
    answer(c, "Drowned at the narrows.")
    BackgroundChat.arrived(c, {})
    TestRunner:assertFalse(BackgroundChat.mayReply(c.history, BOOK), "not opened yet")
    last("confirm").ok_callback()
    TestRunner:assertTrue(BackgroundChat.mayReply(c.history, BOOK), "opened: it goes on in that window")
    -- another window of the same chat, opened before that answer came
    local older = MessageHistory:fromSavedMessages({ {}, {}, {} }, "a-model", c.history.chat_id)
    TestRunner:assertFalse(BackgroundChat.mayReply(older, BOOK))
    TestRunner:assertEqual(last("message").text,
        "This chat went on after this window was opened. Close it and open the chat from Chat History to go on.")
    -- a window that knows more than the store: its reply goes
    local ahead = savedChat({ features = { auto_save_all_chats = false, auto_save_chats = false } })
    ahead.history:addUserMessage("And her brother?")
    ahead.history:addAssistantMessage("Drowned.", "a-model")
    TestRunner:assertTrue(BackgroundChat.mayReply(ahead.history, BOOK))
    -- a chat that was never saved has nothing to compare with
    local new = chat({ typed = "Hello" })
    answer(new)
    TestRunner:assertTrue(BackgroundChat.mayReply(new.history, BOOK))
end)

TestRunner:test("opened in Chat History: a saved chat's row leaves; one that is in the list alone is opened from it", function()
    fresh()
    local c = savedChat()
    local r = reply(c, "And her brother?")
    sendAway(c.config)
    answer(c, "Drowned at the narrows.")
    BackgroundChat.arrived(c, r.sent)
    TestRunner:assertFalse(BackgroundTasks.openHere("chat", c.history.conversation_id), "Chat History opens it itself")
    TestRunner:assertEqual(#BackgroundTasks.rows(), 0, "and its row leaves")
    TestRunner:assertEqual(#opened_windows, 0)
    local d = savedChat()
    reply(d, "And her brother?")
    sendAway(d.config)
    d.history:removeLastUserMessage()
    BackgroundChat.failed(d.history, CANCELLED)
    TestRunner:assertTrue(BackgroundTasks.openHere("chat", d.history.conversation_id), "with the question it got no answer to")
    TestRunner:assertEqual(opened_windows[1].box, "And her brother?")
    -- a window of the same chat, opened from Chat History meanwhile, gives way
    local e = savedChat()
    local re = reply(e, "And her brother?")
    sendAway(e.config)
    local older = { closes = 0, original_history = { conversation_id = e.history.conversation_id },
        onClose = function(self) self.closes = self.closes + 1 end }
    list_window.current_chat_viewer = older
    answer(e, "Drowned at the narrows.")
    BackgroundChat.arrived(e, re.sent)
    last("confirm").ok_callback()
    TestRunner:assertEqual(older.closes, 1, "it shows less of the chat")
    local other = { closes = 0, original_history = { conversation_id = "another" }, onClose = older.onClose }
    list_window.current_chat_viewer = other
    BackgroundChat.open(e, {})
    TestRunner:assertEqual(other.closes, 0, "another chat stays open")
end)

suite("A chat that is deleted")

-- The store's delete, as this file's store knows it (`broken`: the file cannot be written)
local function deletes(broken)
    local manager = ChatHistoryManager:new()
    manager.deleteChatFromDocSettings = function(_self, _ui, id, path)
        if broken or not store[path][id] then return false end
        store[path][id] = nil
        return true
    end
    return manager
end

TestRunner:test("Delete stops the request a chat waits for; the chat does not come back, and nothing is said", function()
    fresh()
    local c = savedChat()
    reply(c, "And her brother?")
    local w = sendAway(c.config)
    local id, said = c.history.chat_id, #shown
    -- (the request ends inside its stop, as the streaming window's does)
    BackgroundTasks.rows()[1].task.stop = function()
        w.stops = w.stops + 1
        c.history:removeLastUserMessage()
        BackgroundChat.failed(c.history, CANCELLED)
    end
    TestRunner:assertEqual(BackgroundChat.deleteNote({ id }),
        "\n\nIt is waiting for an answer in the background. That request is stopped.")
    TestRunner:assertTrue(deletes():deleteChat(BOOK, id))
    TestRunner:assertEqual(w.stops .. "," .. #BackgroundTasks.rows() .. "," .. #shown - said, "1,0,0",
        "stopped once, its row left (no \"No answer\" either), nothing on the screen")
end)

TestRunner:test("an answer that was in before the stop reached it: no window, no word, and the chat is not written back", function()
    fresh()
    local c = savedChat()
    local r = reply(c, "And her brother?")
    sendAway(c.config)
    local id, said = c.history.chat_id, #shown
    TestRunner:assertTrue(deletes():deleteChat(BOOK, id))
    answer(c, "Drowned at the narrows.")
    TestRunner:assertEqual(BackgroundChat.arrived(c, r.sent), true, "(true: the caller opens no window for it)")
    TestRunner:assertEqual(tostring(store[BOOK][id]) .. "," .. #BackgroundTasks.rows() .. "," .. #shown - said
        .. "," .. #opened_windows, "nil,0,0,0")
end)

TestRunner:test("a chat whose sleep-stopped request waits for Wi-Fi is not sent again once it is deleted", function()
    fresh()
    local c = savedChat()
    local r = reply(c, "And her brother?")
    sendAway(c.config)
    BackgroundTasks.onSuspend()
    BackgroundTasks.onNetworkConnected()
    TestRunner:assertTrue(deletes():deleteChat(BOOK, c.history.chat_id))
    for _idx, q in ipairs(queue) do q.fn() end
    TestRunner:assertEqual(r.resends .. "," .. #BackgroundTasks.rows(), "0,0")
end)

TestRunner:test("an answer nobody opened goes with its chat, and the question says so", function()
    fresh()
    local c = savedChat({ features = { auto_save_all_chats = false, auto_save_chats = false } })
    local r = reply(c, "And her brother?")
    sendAway(c.config)
    answer(c, "Drowned at the narrows.")
    BackgroundChat.arrived(c, r.sent)
    TestRunner:assertEqual(BackgroundTasks.rows()[1].task.unsaved, true, "(in the list alone)")
    TestRunner:assertEqual(BackgroundChat.deleteNote({ c.history.chat_id }),
        "\n\nIts newest answer, which you have not opened yet, goes with it.")
    TestRunner:assertTrue(deletes():deleteChat(BOOK, c.history.chat_id))
    TestRunner:assertEqual(#BackgroundTasks.rows(), 0)
end)

TestRunner:test("a chat that could not be deleted keeps its request and its row", function()
    fresh()
    local c = savedChat()
    reply(c, "And her brother?")
    local w = sendAway(c.config)
    TestRunner:assertFalse(deletes(true):deleteChat(BOOK, c.history.chat_id))
    TestRunner:assertEqual(w.stops .. "," .. rowTexts(), "0,Chat: And her brother? | Stop")
end)

TestRunner:test("several at once: the question counts those that wait and those not opened yet, and is silent about the rest", function()
    fresh()
    local asked = 0
    TestRunner:assertEqual(BackgroundChat.deleteNote(function() asked = asked + 1 return { "x" } end), "")
    TestRunner:assertEqual(asked, 0, "nothing waits in the background: no store is read for it")
    local ids = { "one", "two" }
    local function more(question, done)
        local c = savedChat({ typed = question })
        local r = reply(c, question)
        sendAway(c.config)
        if done then
            answer(c, done)
            BackgroundChat.arrived(c, r.sent)
        end
        ids[#ids + 1] = c.history.chat_id
    end
    more("First?")
    TestRunner:assertEqual(BackgroundChat.deleteNote({ "one", "two" }), "", "another chat's request is not theirs")
    TestRunner:assertEqual(BackgroundChat.deleteNote(ids),
        "\n\nOne of them is waiting for an answer in the background. That request is stopped.")
    more("Second?")
    more("Third?", "Yes.")
    TestRunner:assertEqual(BackgroundChat.deleteNote(function() return ids end),
        "\n\n2 of them are waiting for an answer in the background. Those requests are stopped."
        .. "\n\nOne of them has an answer you have not opened yet. It goes too.")
    more("Fourth?", "No.")
    TestRunner:assertTrue(BackgroundChat.deleteNote(ids):find("2 of them have an answer you have not opened yet. They go too.", 1, true) ~= nil)
    -- a question that got no answer is neither
    fresh()
    local c = savedChat()
    reply(c, "And her brother?")
    sendAway(c.config)
    c.history:removeLastUserMessage()
    BackgroundChat.failed(c.history, CANCELLED)
    TestRunner:assertEqual(BackgroundChat.deleteNote({ c.history.chat_id }), "")
    TestRunner:assertTrue(deletes():deleteChat(BOOK, c.history.chat_id))
    TestRunner:assertEqual(#BackgroundTasks.rows(), 0, "and its row goes as well")
end)

TestRunner:test("every door that deletes all of a place's chats says it, the settings row included", function()
    fresh()
    local here = savedChat()
    reply(here, "And her brother?")
    sendAway(here.config)
    local manager = ChatHistoryManager:new()
    local WAITS = "\n\nIt is waiting for an answer in the background. That request is stopped."
    TestRunner:assertEqual(manager:waitingNote({ BOOK }), WAITS, "the book's own")
    TestRunner:assertEqual(manager:waitingNote({ OTHER }), "", "another book's chats: nothing of theirs waits")
    TestRunner:assertEqual(manager:waitingNote(), WAITS, "every chat")
    local row = require("koassistant.ui.settings_schema"):getItemById("clear_chat_history")
    require("koassistant.ui.settings_manager"):createMenuItem({}, row, require("koassistant.ui.settings_schema")).callback()
    TestRunner:assertEqual(last("confirm").text,
        "Delete all chat history?\n\nThis removes all saved conversations across all books.\n\nThis cannot be undone." .. WAITS)
    BackgroundTasks._reset()
    TestRunner:assertEqual(row.confirm_text():match("undone%.(.*)$"), "", "nothing waits: the question as ever")
end)

suite("An action whose answer is a chat")

-- The action runner's own lines (dialogs.lua) on this file's list
local function runnerLines()
    local f = assert(io.open(plugin_dir .. "/koassistant/ui/dialogs.lua", "r"))
    local src = f:read("*a")
    f:close()
    local from = assert(src:find("\nlocal function isUserCancel(err)", 1, true))
    local to = assert(src:find("\n-- Forward declaration (assigned as function expression below)\nlocal handlePredefinedPrompt\n", from, true))
    return assert(load(table.concat({
        'local _ = function(s) return s end',
        'local T = require("ffi/util").template',
        'local UIManager = require("ui/uimanager")',
        'local InfoMessage = require("ui/widget/infomessage")',
        'local ScopeResolver = require("koassistant.request.scope_resolver")',
        'local Constants = require("koassistant.core.constants")',
        src:sub(from, to),
        'return offerBackground',
    }, "\n"), "=dialogs.lua, the offer's lines"))()
end
local EXPLAIN = { id = "explain_in_context", text = "Explain in Context" }
local function started(action, features, extra)
    local offerBackground = runnerLines()
    local c = chat({ action = "Explain in Context", passage = "the lamp room", features = features })
    local r = { chat = c, calls = {} }
    r.shows = function(history, rest) r.calls[#r.calls + 1] = { history = history, rest = rest } end
    if not (extra and extra.chain) then BackgroundTasks.markOnlyShows(r.shows) end
    r.completion = offerBackground(r.shows, c.config, action, extra and extra.features or {}, BOOK, nil, {}, nil,
        { history = c.history, config = c.config, document_path = BOOK, plugin = live, book_metadata = c.book_metadata },
        extra and extra.typed)
    r.offer = BackgroundTasks.offerOf(c.config)
    return r
end

TestRunner:test("it has the offer, and one a caller goes on with or a window shaped like a dictionary has none", function()
    fresh()
    local r = started(EXPLAIN)
    TestRunner:assertTrue(r.offer ~= nil and r.completion ~= r.shows, "an offer")
    TestRunner:assertTrue(r.offer == BackgroundTasks.offerOf(r.chat.history), "on the conversation too, where its window is built")
    TestRunner:assertFalse(r.offer:away(), "waited for, unless the reader says otherwise")
    for _idx, case in ipairs({
        { "a caller that goes on with the answer", EXPLAIN, {}, { chain = true } },
        { "a compact window", EXPLAIN, { compact_view = true } },
        { "a dictionary window", EXPLAIN, { dictionary_view = true } },
        { "one with a dictionary's few buttons", EXPLAIN, { minimal_buttons = true } },
        { "the Minimal Popup", EXPLAIN, { _minimal_popup_eligible = true } },
        { "an answer the corner notice waits for", EXPLAIN, { _corner_notice = true } },
        { "an action that saves its answer, with no book to save it with", { id = "x", use_response_caching = true }, {} },
    }) do
        if case[2].use_response_caching then
            -- (its saved copy is what its caller opens)
            local offerBackground = runnerLines()
            local c = chat({ action = "X" })
            local shows = BackgroundTasks.markOnlyShows(function() end)
            TestRunner:assertTrue(offerBackground(shows, c.config, case[2], {}, nil, nil, {}, nil, { history = c.history, config = c.config }) == shows, case[1])
        else
            local none = started(case[2], case[3], case[4])
            TestRunner:assertTrue(none.completion == none.shows and none.offer == nil, case[1])
        end
    end
    -- a part of the work that has no place with the book (a Recap from a picked section): the
    -- run is a copy of its action that saves nothing
    local part = started({ id = "recap", text = "Recap" }, {}, { features = { _section_scope = { label = "Chapter 2" } } })
    TestRunner:assertEqual(part.offer and part.offer.kind, "chat", "its answer is a chat")
end)

TestRunner:test("started in the background it leaves as its request goes out; its answer reaches its caller, which opens the window", function()
    fresh()
    local r = started(EXPLAIN, { _start_in_background = true })
    TestRunner:assertEqual(r.chat.config.features._start_in_background, nil, "read once")
    r.offer:begin()
    TestRunner:assertTrue(BackgroundChat.isAway(r.chat.history))
    TestRunner:assertEqual(rowTexts(), "Explain in Context: the lamp room | Stop")
    answer(r.chat)
    r.completion(r.chat.history, r.chat.config)
    TestRunner:assertEqual(#r.calls, 1, "the caller's completion opens the chat's window, where the answer is kept from the page")
    TestRunner:assertTrue(BackgroundChat.arrived(r.chat))
    TestRunner:assertEqual(last("confirm").text, "Your answer is ready:\n\nExplain in Context: the lamp room")
end)

TestRunner:test("one that failed behind the page never reaches its caller, and what was typed with it is kept", function()
    fresh()
    local r = started(EXPLAIN, { _start_in_background = true }, { typed = "in two lines" })
    r.offer:begin()
    r.completion(nil, "HTTP 500")
    TestRunner:assertEqual(#r.calls, 0, "no second notice over the page")
    TestRunner:assertTrue(last("message").text:find("What you typed is kept.", 1, true) ~= nil)
    TestRunner:assertEqual(live._last_input, "in two lines")
    -- waited for: its caller says it, as before
    local w = started(EXPLAIN)
    w.completion(nil, "HTTP 500")
    TestRunner:assertEqual(#w.calls .. "," .. tostring(w.calls[1].rest), "1,HTTP 500")
end)

TestRunner:test("sent again after a sleep, it goes on with what is open then", function()
    fresh()
    local r = started(EXPLAIN, { selection_data = { text = "the lamp room" }, _start_in_background = true })
    live = instance(OTHER)
    local plugin, ui = r.offer.now_open()
    TestRunner:assertTrue(plugin == live and ui == nil)
    TestRunner:assertEqual(r.chat.config.features.selection_data, nil)
    TestRunner:assertEqual(r.chat.config.features._xray_entry_book, BOOK)
    -- the runner's own resend asks for them before it sends
    local f = assert(io.open(plugin_dir .. "/koassistant/ui/dialogs.lua", "r"))
    local src = f:read("*a")
    f:close()
    TestRunner:assertTrue(src:find("if background_offer.now_open then plugin, ui = background_offer.now_open() end", 1, true) ~= nil)
end)

ChatHistoryManager.new = real_new
BackgroundTasks.pluginInstance = real_instance
BackgroundTasks._reset()
_G.ActiveChatViewer = real_active
for _idx, k in ipairs(OWN_KEYS) do package.loaded[k] = saved[k] end
for name in pairs(package.loaded) do
    if not loaded_before[name] and tostring(name):match("^koassistant%.") then package.loaded[name] = nil end
end
package.loaded["koassistant.ui.settings_schema"] = nil

print(string.format("\n  test_background_chat: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
