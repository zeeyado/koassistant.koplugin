-- B618: a reply that gets no answer, failed or stopped. It used to take the
-- question out of the chat and show the reason for two seconds: a provider's
-- several lines on a rate limit could not be read, there was no way to try
-- again, and what the reader had typed was gone. ONE function serves both
-- chat windows now (the one a chat was made in, and a chat reopened from the
-- history): the question goes back into the reply box, and the reason is told
-- as a first request's is.
--
-- Driven through the plugin's real code with the dialogs recorded
-- (tests/lib/ui_recorder.lua).
--
-- Run: lua tests/unit/test_failed_reply.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
    return plugin_dir
end
local plugin_dir = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()
local Recorder = require("ui_recorder")
local Dialogs = require("koassistant.ui.dialogs")
local BookToolRunner = require("koassistant.tools.book_tool_runner")

local KEPT = "What you typed is kept: tap Reply to change it or send it again."
local LIMIT = "HTTP 429: Rate limit reached for this minute."
local QUESTION = "And what came after?"

--- A failed reply: returns the recorder, the window and what was sent again
local function fail(err, offer, windows)
    local ui = Recorder.install()
    local sent = {}
    windows = windows or { { title = "the chat window" } }
    local at = { i = 1 }
    Dialogs.showReplyError(function() return windows[at.i] end, QUESTION, err, offer,
        function(window, without) sent[#sent + 1] = { window = window, without = without } end)
    return ui, windows, sent, at
end

print("\n  [the question goes back into the reply box]")

TestRunner:test("whatever stopped the reply, the reply box holds what was typed", function()
    for _idx, err in ipairs({ LIMIT, "HTTP 500: the server had an error", "Request cancelled by user." }) do
        local ui, windows = fail(err)
        ui:restore()
        TestRunner:assertEqual(windows[1].reply_draft, QUESTION, err)
    end
end)

TestRunner:test("and what was attached to it is attached again, out of the chat it stayed in unseen", function()
    local Attachments = require("koassistant.request.attachments")
    for _idx, err in ipairs({ LIMIT, "HTTP 500: the server had an error", "Request cancelled by user." }) do
        local history = require("koassistant.request.message_history"):new(nil, nil)
        Attachments.clear()
        Attachments.add({ type = "note", label = "Note", text = "mine" })
        Attachments.addTo(history, Attachments.getList(), {}, nil)
        Attachments.clear()
        TestRunner:assertEqual(#history:getMessages(), 1)
        local ui = fail(err, nil, { { title = "the chat window", original_history = history } })
        ui:restore()
        TestRunner:assertEqual(#history:getMessages(), 0, err)
        TestRunner:assertEqual(Attachments.labels(), "Note", err)
    end
    Attachments.clear()
end)

TestRunner:test("a failure with no reason still says something", function()
    local ui = fail(nil)
    local text = ui:top().text
    ui:restore()
    TestRunner:assertEqual(text, "Error: Unknown error\n\n" .. KEPT)
end)

print("\n  [the reason, told as a first request's is]")

TestRunner:test("a rate limit is a dialog with Try again: the same question, the box empty", function()
    local ui, windows, sent = fail(LIMIT)
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/buttondialog", "a dialog, not a notice")
    TestRunner:assertEqual(ui:top().title, "Error: " .. LIMIT .. "\n\n" .. KEPT)
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Close | Try again")
    ui:tap("Try again")
    ui:restore()
    TestRunner:assertEqual(#sent, 1)
    TestRunner:assertEqual(sent[1].window, windows[1])
    TestRunner:assertEqual(sent[1].without, nil, "with everything the reply had")
    TestRunner:assertEqual(windows[1].reply_draft, nil, "the box holds nothing a reader could send twice")
end)

TestRunner:test("Close sends nothing and leaves the question in the box", function()
    local ui, windows, sent = fail(LIMIT)
    ui:tap("Close")
    ui:restore()
    TestRunner:assertEqual(#sent, 0)
    TestRunner:assertEqual(windows[1].reply_draft, QUESTION)
end)

TestRunner:test("a reply that searched the web can be tried again without it", function()
    local offer = { web = true, tools = false }
    local ui, _windows, sent = fail(LIMIT, offer)
    TestRunner:assertTrue(ui:has("Try again without web search"), "the row is there")
    ui:tap("Try again without web search")
    ui:restore()
    TestRunner:assertEqual(sent[1].without, offer)
end)

TestRunner:test("any other failure is a notice that stays; a stopped answer's goes by itself", function()
    local ui = fail("HTTP 500: the server had an error")
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/infomessage")
    TestRunner:assertEqual(ui:top().timeout, nil, "it stays until it is tapped")
    ui:restore()
    ui = fail("Request cancelled by user.")
    local top = ui:top()
    ui:restore()
    TestRunner:assertEqual(top.text, "Request cancelled by user.\n\n" .. KEPT, "no \"Error\": the reader stopped it")
    TestRunner:assertEqual(top.timeout, 6)
end)

TestRunner:test("the screen turned meanwhile: the window that shows the chat now", function()
    local ui, windows, sent, at = fail(LIMIT, nil, { { title = "first" }, { title = "after the turn", reply_draft = QUESTION } })
    at.i = 2
    ui:tap("Try again")
    ui:restore()
    TestRunner:assertEqual(sent[1].window, windows[2])
    TestRunner:assertEqual(windows[2].reply_draft, nil)
end)

print("\n  [what a failed request can be tried again without]")

local function withTools(on, fn)
    local before = BookToolRunner.shouldUse
    BookToolRunner.shouldUse = function() return on end
    local ok, err = pcall(fn)
    BookToolRunner.shouldUse = before
    if not ok then error(err, 0) end
end

TestRunner:test("web search as the chat has it, else as the settings have it; book tools as the runner decides", function()
    withTools(false, function()
        TestRunner:assertEqual(Dialogs.retryOffer({ features = {} }), nil, "neither: no row")
        TestRunner:assertEqual(Dialogs.retryOffer({ enable_web_search = true, features = {} }).web, true)
        TestRunner:assertEqual(Dialogs.retryOffer({ features = { enable_web_search = true } }).web, true)
        TestRunner:assertEqual(Dialogs.retryOffer({ enable_web_search = false, features = { enable_web_search = true } }), nil,
            "switched off for this chat")
    end)
    withTools(true, function()
        local offer = Dialogs.retryOffer({ features = {} })
        TestRunner:assertEqual(offer.tools, true)
        TestRunner:assertEqual(offer.web, false)
    end)
end)

TestRunner:test("the retry goes out on a copy; the chat keeps its own", function()
    local cfg = { provider = "gemini", enable_web_search = true, features = { enable_web_search = true, _tools_active = true } }
    local copy = Dialogs.withoutExtras(cfg, { web = true, tools = true })
    TestRunner:assertEqual(copy.provider, "gemini")
    TestRunner:assertEqual(copy.enable_web_search, false)
    TestRunner:assertEqual(copy.features.enable_web_search, false)
    TestRunner:assertEqual(copy.features._tools_active, false)
    TestRunner:assertEqual(cfg.enable_web_search, true, "the chat still searches")
    TestRunner:assertEqual(cfg.features.enable_web_search, true)
    TestRunner:assertEqual(cfg.features._tools_active, true)
    -- only what is offered goes
    copy = Dialogs.withoutExtras(cfg, { web = true, tools = false })
    TestRunner:assertEqual(copy.features._tools_active, true)
end)

print("\n  [both chat windows]")

TestRunner:test("both replies hand a failure to it, and neither builds a notice of its own", function()
    for _idx, rel in ipairs({ "koassistant/ui/dialogs.lua", "koassistant/chat/chat_history_dialog.lua" }) do
        local f = assert(io.open(plugin_dir .. "/" .. rel, "r"))
        local src = f:read("*a")
        f:close()
        local body = src:match("onAskQuestion = function(%(.-)\n%s*save_callback = function%(%)")
        TestRunner:assertTrue(body, rel .. " has the reply send")
        TestRunner:assertTrue(body:find("D.showReplyError(shownWindow, question, err,", 1, true), rel .. " hands it over")
        TestRunner:assertTrue(body:find("BackgroundChat.failed(history, err)", 1, true),
            rel .. " asks the background list first: a reply sent away has no window to say it in")
        TestRunner:assertTrue(body:find("true, dropped or without)", 1, true), rel .. " sends the same question again, asked once")
        TestRunner:assertFalse(src:find("Failed to get response", 1, true), rel .. ": the two-second notice is gone")
    end
end)

return TestRunner:summary()
