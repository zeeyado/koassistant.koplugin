-- A translation no model wrote (B785): the plugin's own Translate on the
-- translator KOReader itself uses, as a dial of that action.
--
-- What is held here:
--   * the module's pure parts: a language's code, the address, the pieces of
--     a long text, the reading of Google's answer (a recorded one), the words
--     of a failure;
--   * the dial's one resolver (one run, this book, all books) and its half in
--     an action's long-press menu;
--   * the hand-offs, through the real code: the router takes the job off the
--     config and asks no provider for it; a machine translation's window has
--     no chat to go on with, and "With AI" is a new run with the engine set;
--     the dispatch decides who translates before it asks anything.
--
-- Run: lua tests/unit/test_machine_translate.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", plugin_dir .. "/koassistant/api/?.lua",
        tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
    return plugin_dir
end
local PLUGIN_DIR = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Translate without a model: KOReader's translator as the engine")
print(string.rep("=", 50))

local MachineTranslate = require("koassistant.request.machine_translate")
local BookSettings = require("koassistant.books.book_settings")
local Languages = require("koassistant.core.languages")
local json = require("json")

local function source(rel)
    local f = assert(io.open(PLUGIN_DIR .. "/" .. rel))
    local text = f:read("*a")
    f:close()
    return text
end

-- a store that answers one per-book key
local function book(value)
    return { readSetting = function(_self, key)
        if key == BookSettings.KEY_TRANSLATE_ENGINE then return value end
    end }
end

TestRunner:test("every language the plugin lists has Google's code, or is said to have none", function()
    local none = { ["Norwegian (Nynorsk)"] = true, ["Ancient Greek"] = true, ["Biblical Hebrew"] = true }
    for _idx, id in ipairs(Languages.getAllIds()) do
        local code = MachineTranslate.code(id)
        if none[id] then
            TestRunner:assertEqual(code, nil, id .. " has no translation at Google")
        else
            TestRunner:assertTrue(type(code) == "string" and #code >= 2, id .. " has a code (" .. tostring(code) .. ")")
        end
    end
    -- the ones a table of names would get wrong (asked of the real endpoint, 2026-11-30)
    TestRunner:assertEqual(MachineTranslate.code("French"), "fr")
    TestRunner:assertEqual(MachineTranslate.code("Chinese (Simplified)"), "zh")
    TestRunner:assertEqual(MachineTranslate.code("Chinese (Traditional)"), "zh-TW")
    TestRunner:assertEqual(MachineTranslate.code("Portuguese"), "pt-PT", "European Portuguese has its own code")
    TestRunner:assertEqual(MachineTranslate.code("Portuguese (Brazilian)"), "pt")
    TestRunner:assertEqual(MachineTranslate.code("Norwegian (Bokmål)"), "no")
    TestRunner:assertEqual(MachineTranslate.code("Classical Arabic"), "ar")
    -- the names KOReader's own languages fall back to, and names a reader types
    for name, code in pairs({ Esperanto = "eo", Basque = "eu", Galician = "gl", Kazakh = "kk",
            ["  hebrew "] = "he", ["Spanish (Mexico)"] = "es", TAGALOG = "tl", Farsi = "fa" }) do
        TestRunner:assertEqual(MachineTranslate.code(name), code, name)
    end
    TestRunner:assertEqual(MachineTranslate.code("Klingon"), nil)
    TestRunner:assertEqual(MachineTranslate.code(""), nil)
    TestRunner:assertEqual(MachineTranslate.code(nil), nil)
end)

TestRunner:test("the address: the text and two codes, escaped, on KOReader's server or the reader's own", function()
    local url = MachineTranslate.url(nil, "Où est-elle ?\n\"Ici\" & là.", "en", nil)
    TestRunner:assertEqual(url, "https://translate.googleapis.com/translate_a/single?client=gtx&ie=UTF-8&oe=UTF-8"
        .. "&sl=auto&tl=en&dt=t&q=O%C3%B9%20est-elle%20%3F%0A%22Ici%22%20%26%20l%C3%A0.")
    TestRunner:assertEqual(MachineTranslate.url("http://127.0.0.1:8123/", "a b", "zh-TW", "fr"),
        "http://127.0.0.1:8123/translate_a/single?client=gtx&ie=UTF-8&oe=UTF-8&sl=fr&tl=zh-TW&dt=t&q=a%20b")
    -- nothing but the text and the codes is in it
    TestRunner:assertEqual(select(2, url:gsub("[?&]", "")), 7, "seven fields: client, ie, oe, sl, tl, dt, q")
end)

TestRunner:test("Google's answer, as recorded from the real endpoint: the sentences joined, lines kept", function()
    local recorded = source("tests/fixtures/translate/gtx_en_fr.json")
    local text, from = MachineTranslate.parse(json.decode(recorded))
    TestRunner:assertEqual(text, "Le bus est en retard et mon téléphone portable est en panne.\n"
        .. "Elle dit : « Attends-moi à la lampe. »")
    TestRunner:assertEqual(from, "en", "the language Google took the text for")
    -- one pair that holds a line break inside (the shape of a language Google rewrites, pt-PT)
    local one = MachineTranslate.parse({ { { "Um.\nDois.", "One.\nTwo." } }, nil, "en" })
    TestRunner:assertEqual(one, "Um.\nDois.")
    -- KOReader's decoder gives a function where the answer says null
    local null = function() end
    local with_nulls = MachineTranslate.parse({ { { "Oui.", "Yes.", null, null, 3 }, { null, "x" } }, null, null })
    TestRunner:assertEqual(with_nulls, "Oui.", "a pair with no text is skipped, a null language is no language")
    for _idx, bad in ipairs({ {}, { "text" }, { {} }, { { { "   " } } }, "text", 5 }) do
        TestRunner:assertEqual(MachineTranslate.parse(bad), nil, "no translation in " .. tostring(bad))
    end
    TestRunner:assertEqual(MachineTranslate.parse(nil), nil)
end)

-- valid UTF-8, as far as a cut can break it: no piece starts or ends inside a character
local function wholeCharacters(s)
    if s == "" then return true end
    local first, last = s:byte(1), s:byte(#s)
    if first >= 0x80 and first < 0xC0 then return false end
    if last >= 0xC0 then return false end
    -- the last character is complete
    local i = #s
    while i > 1 and s:byte(i) >= 0x80 and s:byte(i) < 0xC0 do i = i - 1 end
    local lead = s:byte(i)
    local need = lead >= 0xF0 and 4 or lead >= 0xE0 and 3 or lead >= 0xC0 and 2 or 1
    return #s - i + 1 == need
end

TestRunner:test("a long text goes in pieces a request can carry, and comes back whole", function()
    local page = "Morning came grey over the harbour. Nobody was awake yet!\n\n"
        .. "  \"Wait for me at the lamp,\" she said; then she was gone.\n"
        .. "第一章。清晨灰蒙蒙地来了，没有人醒着。她说：“在灯下等我。”然后她走了。\n"
        .. string.rep("averyveryverylongwordwithnospaceatall", 12) .. "\n"
        .. "صباح رمادي فوق الميناء. لم يكن أحد مستيقظا؟\n\n\nThe end."
    for _idx, case in ipairs({
        { text = page, budget = 120 },
        { text = page, budget = 60 },
        { text = page, budget = 4500 },
        { text = "\n\n  " .. page .. "  \n", budget = 90 },
        { text = "short", budget = 4500 },
        { text = "", budget = 100 },
        { text = "   \n ", budget = 100 },
    }) do
        local pieces = MachineTranslate.split(case.text, case.budget)
        local joined = {}
        for _idx2, piece in ipairs(pieces) do
            joined[#joined + 1] = piece.text .. piece.tail
            TestRunner:assertTrue(#MachineTranslate.escape(piece.text) <= case.budget,
                "a piece fits the budget of " .. case.budget .. " (" .. #MachineTranslate.escape(piece.text) .. ")")
            TestRunner:assertTrue(wholeCharacters(piece.text), "no character is cut: " .. piece.text:sub(1, 30))
            TestRunner:assertTrue(not piece.text:find("^%s") and not piece.text:find("%s$"),
                "a piece carries no white space at its ends (it is in the tail)")
            TestRunner:assertTrue(not piece.tail:find("%S"), "a tail is white space alone")
        end
        TestRunner:assertEqual(table.concat(joined), case.text, "the pieces and their tails are the text, budget " .. case.budget)
    end
    -- a text that fits is one request
    TestRunner:assertEqual(#MachineTranslate.split(page, 100000), 1)
    -- lines stay whole while they fit, and a line too long is cut after a sentence
    local two = MachineTranslate.split("One line here.\nAnother line here.", 20)
    TestRunner:assertEqual(two[1].text, "One line here.")
    TestRunner:assertEqual(two[1].tail, "\n")
    local long_line = MachineTranslate.split("First sentence ends. Second one follows it and is longer.", 30)
    TestRunner:assertEqual(long_line[1].text, "First sentence ends.")
    -- a full stop that ends none is no place to cut (B1075)
    local titled = MachineTranslate.split("The door shut. Then Mr. Marrow walked in from the cold.", 32)
    TestRunner:assertEqual(titled[1].text, "The door shut.")
end)

TestRunner:test("what one run sends: the text and the codes, or why not", function()
    local job = MachineTranslate.job("Bonjour.", "English")
    TestRunner:assertEqual(job.text, "Bonjour.")
    TestRunner:assertEqual(job.target, "en")
    TestRunner:assertEqual(job.source, "auto")
    local count = 0
    for _k in pairs(job) do count = count + 1 end
    TestRunner:assertEqual(count, 4, "text, target, source and the language's name: nothing of a prompt or a book")
    local none, why = MachineTranslate.job("  \n", "English")
    TestRunner:assertEqual(none, nil)
    TestRunner:assertEqual(why, "empty")
    none, why = MachineTranslate.job("Hei.", "Norwegian (Nynorsk)")
    TestRunner:assertEqual(none, nil)
    TestRunner:assertEqual(why, "language")
    TestRunner:assertEqual(MachineTranslate.noLanguageText("Norwegian (Nynorsk)"), "Google Translate has no Norwegian (Nynorsk).")
    -- a PDF page comes as its printed lines: joined, so a sentence is translated whole
    local page = "The road ran on past the\ntoll house and down to the\n  ferry.\nNobody was there."
    TestRunner:assertEqual(MachineTranslate.job(page, "French", { printed_lines = true }).text,
        "The road ran on past the toll house and down to the ferry. Nobody was there.")
    TestRunner:assertEqual(MachineTranslate.job(page, "French").text, page, "a reflowable page's lines are its paragraphs: kept")
end)

TestRunner:test("a failure in the reader's words; nothing of the address in it", function()
    TestRunner:assertEqual(MachineTranslate.errorText("MT unreachable: connection refused"),
        "Google Translate could not be reached (connection refused). Check the connection and try again.")
    TestRunner:assertTrue(MachineTranslate.errorText("MT status 429"):find("too many translations", 1, true) ~= nil)
    TestRunner:assertEqual(MachineTranslate.errorText("MT status 400"), "Google Translate answered with an error (HTTP 400).")
    TestRunner:assertEqual(MachineTranslate.errorText("MT unreadable"), "Google Translate's answer could not be read.")
    TestRunner:assertEqual(MachineTranslate.errorText("Failed to parse response from Google Translate"),
        "Google Translate's answer could not be read.")
    TestRunner:assertEqual(MachineTranslate.errorText("Request cancelled by user."), "Request cancelled by user.",
        "the reader's own Stop is passed on as it is")
    TestRunner:assertEqual(MachineTranslate.errorText(nil), "Google Translate did not answer.")
    -- the reader of what the child wrote
    local ok, text = MachineTranslate.responseParser({ translation = "Oui.", source = "en" })
    TestRunner:assertEqual(ok, true)
    TestRunner:assertEqual(text, "Oui.")
    ok, text = MachineTranslate.responseParser({ translation = " " })
    TestRunner:assertEqual(ok, false)
    TestRunner:assertEqual(text, "Google Translate sent no translation back.")
    -- the child's lines never carry the address: the text to translate is part of it
    local child = source("koassistant/request/machine_translate.lua")
    local from = child:find("function MachineTranslate.backgroundFn", 1, true)
    local to = child:find("\nend\n", from, true)
    local body = child:sub(from, to)
    for line in body:gmatch("[^\n]+") do
        if line:find("fail(", 1, true) and not line:find("local function fail", 1, true) then
            TestRunner:assertTrue(not line:find("url", 1, true) and not line:find("piece.text", 1, true),
                "a failure's line names neither the address nor the text: " .. line:gsub("^%s+", ""))
        end
    end
    TestRunner:assertTrue(not body:find("logger", 1, true), "nothing of the request is logged")
end)

TestRunner:test("who translates: one run's pick, then this book, then all books, then the AI model", function()
    local R = BookSettings.resolveTranslateEngine
    TestRunner:assertEqual(R(nil, {}), "ai", "nothing set: the AI model, as before")
    TestRunner:assertEqual(R(nil, nil), "ai")
    TestRunner:assertEqual(R(nil, { translate_engine = "machine" }), "machine")
    TestRunner:assertEqual(R(nil, { translate_engine = "ai" }), "ai")
    TestRunner:assertEqual(R(nil, { translate_engine = "something" }), "ai", "an unknown value is the AI model")
    -- this book over all books, both ways
    TestRunner:assertEqual(R(book("machine"), { translate_engine = "ai" }), "machine")
    TestRunner:assertEqual(R(book("ai"), { translate_engine = "machine" }), "ai")
    TestRunner:assertEqual(R(book(nil), { translate_engine = "machine" }), "machine", "a book with no choice follows")
    -- one run over both
    TestRunner:assertEqual(R(book("machine"), { translate_engine = "machine", _run_variant = { engine = "ai" } }), "ai")
    TestRunner:assertEqual(R(book("ai"), { _run_variant = { engine = "machine" } }), "machine")
    -- a model picked for the run is a model
    TestRunner:assertEqual(R(book("machine"), { translate_engine = "machine",
        _run_variant = { provider = "anthropic", model = "m" } }), "ai")
    TestRunner:assertEqual(R(nil, { translate_engine = "machine", _run_variant = { web = true } }), "machine",
        "a run option about something else changes nothing")
    -- the key is one of the book's own (reset and count follow the list)
    local listed = false
    for _idx, key in ipairs(BookSettings.SIDECAR_KEYS) do
        if key == BookSettings.KEY_TRANSLATE_ENGINE then listed = true end
    end
    TestRunner:assertTrue(listed, "the per-book key is on the list every reset reads")
    TestRunner:assertEqual(BookSettings.translateEngineLabel("machine"), "Google Translate")
    TestRunner:assertEqual(BookSettings.translateEngineLabel("ai"), "AI model")
    -- only the plugin's own Translate takes the dial
    TestRunner:assertTrue(MachineTranslate.appliesTo({ id = "translate" }))
    TestRunner:assertFalse(MachineTranslate.appliesTo({ id = "config_3", translate_view = true }),
        "a reader's own translating action is a prompt for a model")
    TestRunner:assertFalse(MachineTranslate.appliesTo(nil))
end)

TestRunner:test("the long-press menu offers the other engine for one translation, for Translate alone", function()
    local RunOptions = require("koassistant.request.run_options")
    local function state(engine)
        return { base = { provider = "p", model = "m" }, engine = engine, book_info = { applies = false },
            quick = { receptive = false, on = false }, reasoning = { pinned = true },
            web = { pinned = true }, configured = function() return true end, emoji = false }
    end
    local function labels(st, action)
        local out = {}
        for _idx, b in ipairs(RunOptions.buttons(RunOptions.list({}), action, st)) do
            if b.variant.engine then out[#out + 1] = b.label .. "=" .. b.variant.engine end
        end
        return table.concat(out, ",")
    end
    local translate = { id = "translate", context = "highlight" }
    TestRunner:assertEqual(labels(state({ applies = true, current = "ai" }), translate),
        "With Google Translate=machine", "the standing choice is the AI model: the other one is offered")
    TestRunner:assertEqual(labels(state({ applies = true, current = "machine" }), translate), "With AI=ai")
    TestRunner:assertEqual(labels(state({ applies = false }), { id = "explain", context = "highlight" }), "",
        "no other action has it")
    -- never on a long-press of Send
    for _idx, e in ipairs(RunOptions.list({}, { send = true })) do
        TestRunner:assertEqual(e.engine, nil, "Send has no engine")
    end
    -- the state asks the dial's own resolver
    local st_src = source("koassistant/request/run_options.lua")
    TestRunner:assertTrue(st_src:find("BookSettings.resolveTranslateEngine(ds, features)", 1, true) ~= nil)
end)

TestRunner:test("the router takes the job off the config and asks no provider for it", function()
    local GptQuery = require("koassistant.request.gpt_query")
    local saved_send = MachineTranslate.send
    local calls = {}
    MachineTranslate.send = function(job, config, on_complete, run_whole, pending)
        calls[#calls + 1] = { job = job, config = config, run_whole = run_whole, pending = pending,
            still_there = config.features._machine_translate }
        on_complete(true, "Oui.")
        return pending
    end
    -- no provider, no model, no key anywhere: a model's request is refused on such a config
    local job = MachineTranslate.job("Yes.", "French")
    local config = { features = { _machine_translate = job, loading_message = "x" } }
    local answers = {}
    local ok, result = pcall(GptQuery.query, { { role = "user", content = "Translate this to French: Yes." } },
        config, function(success, content, err) answers[#answers + 1] = { success, content, err } end)
    MachineTranslate.send = saved_send
    TestRunner:assertTrue(ok, "the router ran: " .. tostring(result))
    TestRunner:assertEqual(#calls, 1, "the job went to the translator, once")
    TestRunner:assertEqual(calls[1].job, job)
    TestRunner:assertEqual(calls[1].still_there, nil, "taken off the config before the send")
    TestRunner:assertEqual(config.features._machine_translate, nil, "one send: a later request of this config goes to its provider")
    TestRunner:assertTrue(type(calls[1].run_whole) == "function", "through the router's own whole-answer path")
    TestRunner:assertTrue(GptQuery.isStreamingInProgress(result), "the answer is on its way, as any request's")
    TestRunner:assertEqual(answers[1][2], "Oui.")
    -- and the same config a second time is a model's request again (refused here: it has no provider)
    local second = {}
    pcall(GptQuery.query, {}, config, function(success, content, err) second[#second + 1] = { success, content, err } end)
    TestRunner:assertEqual(#calls, 1, "no second machine send")
    -- the branch stands before anything about providers and keys
    local src = source("koassistant/request/gpt_query.lua")
    local at = src:find("temp_config.features._machine_translate = nil", 1, true)
    local merge = src:find("local config = ConfigHelper:mergeWithDefaults(temp_config or CONFIGURATION)", 1, true)
    TestRunner:assertTrue(at ~= nil and merge ~= nil and at < merge, "before the provider's config is looked at")
end)

TestRunner:test("send: the whole-answer path gets a view of the config, plain errors, the translator's name", function()
    local saved_bg = MachineTranslate.backgroundFn
    MachineTranslate.backgroundFn = function(job) return function() return job end end
    local seen
    local function run_whole(background_fn, name, on_complete, parser, view, model)
        seen = { background_fn = background_fn, name = name, parser = parser, view = view, model = model }
        on_complete(false, nil, "MT status 429")
    end
    local cancel = function() end
    local config = { provider = "anthropic", model = "m", api_key = "k",
        features = { loading_message = "Translating…", _minimal_popup_eligible = true, _background_request = true },
        _register_cancel = cancel }
    local got
    local pending = {}
    local result = MachineTranslate.send(MachineTranslate.job("Yes.", "French"), config,
        function(success, content, err) got = { success, content, err } end, run_whole, pending)
    MachineTranslate.backgroundFn = saved_bg
    TestRunner:assertEqual(result, pending)
    TestRunner:assertEqual(seen.name, "Google Translate")
    TestRunner:assertEqual(seen.parser, MachineTranslate.responseParser)
    TestRunner:assertEqual(seen.model, nil)
    TestRunner:assertEqual(seen.view.features, config.features, "the waiting message and the popup's notice are the request's own")
    TestRunner:assertEqual(seen.view._register_cancel, cancel, "a Stop reaches it")
    TestRunner:assertEqual(seen.view._plain_request_errors, true)
    for _idx, key in ipairs({ "provider", "model", "api_key" }) do
        TestRunner:assertEqual(seen.view[key], nil, "nothing of the AI provider goes along: " .. key)
    end
    TestRunner:assertEqual(got[1], false)
    TestRunner:assertTrue(got[3]:find("too many translations", 1, true) ~= nil, "the failure in the reader's words")
    -- the path words a provider's refusal with its hints, and leaves this one alone
    local src = source("koassistant/request/gpt_query.lua")
    TestRunner:assertTrue(src:find("if of_config and of_config._plain_request_errors then return err end", 1, true) ~= nil)
    local path_from = src:find("local function handleNonStreamingBackground(", 1, true)
    local path_to = src:find("\nend\n", path_from, true)
    local path = src:sub(path_from, path_to)
    TestRunner:assertEqual(select(2, path:gsub("ModelConstraints%.decorateRequestError%(", "")), 1,
        "the whole-answer path words every refusal through its one helper")
    TestRunner:assertEqual(select(2, path:gsub("finish%(false, nil, requestError%(", "")), 2)
end)

TestRunner:test("a machine translation's window has no chat to go on with; With AI is a new run of Translate", function()
    local Viewer = require("koassistant.ui.chatgptviewer")
    local saved_dialogs = package.loaded["koassistant.ui.dialogs"]
    local runs = {}
    package.loaded["koassistant.ui.dialogs"] = { executeDirectAction = function(ui, action, text, config, plugin, opts)
        runs[#runs + 1] = { ui = ui, action = action, text = text, config = config, plugin = plugin, opts = opts }
    end }
    local action, ui = { id = "translate" }, {}
    local asked = {}
    local plugin = { _withPageAccess = function(_self, act, features, provider, run)
        asked[#asked + 1] = { action = act, features = features, provider = provider }
        run()
    end }
    local function window(features, variant)
        return setmetatable({
            configuration = { provider = "anthropic", _machine_answer = { target = "fr" },
                _rerun_action = action, _rerun_ui = ui, _rerun_plugin = plugin, _rerun_run_variant = variant,
                features = features },
            original_highlighted_text = "Yes.",
        }, { __index = Viewer })
    end
    -- a selection
    local w = window({ translate_view = true, _data_once = { kinds = { nearby_text = true } }, selection_data = { text = "Yes." } },
        { engine = "machine" })
    TestRunner:assertTrue(w:isMachineTranslation())
    TestRunner:assertTrue(w:translateAgainWithAI())
    TestRunner:assertEqual(#runs, 1)
    TestRunner:assertEqual(runs[1].action, action)
    TestRunner:assertEqual(runs[1].text, "Yes.")
    TestRunner:assertEqual(runs[1].opts.run_variant.engine, "ai", "the engine is set for that run")
    TestRunner:assertEqual(runs[1].config._machine_answer, nil, "the new run's config is no machine answer's")
    TestRunner:assertEqual(runs[1].config.features._data_once, nil,
        "an allowance given while Google translated is not carried to the AI provider")
    TestRunner:assertEqual(runs[1].config.features.selection_data.text, "Yes.", "the passage goes along: the popup and the keep mark")
    TestRunner:assertEqual(runs[1].config._rerun_action, nil)
    TestRunner:assertEqual(w.configuration.features._data_once ~= nil, true, "the window's own config is not written to")
    TestRunner:assertEqual(#asked, 0, "a selection has no page to ask for")
    -- a page: its text is asked for again, for the provider it now goes to
    runs = {}
    w = window({ translate_view = true, is_full_page_translate = true }, nil)
    w:translateAgainWithAI()
    TestRunner:assertEqual(#asked, 1, "the page's question is asked before the model gets it")
    TestRunner:assertEqual(asked[1].features._run_variant.engine, "ai", "and it names the AI provider: the engine it reads is this run's")
    TestRunner:assertEqual(#runs, 1)
    -- the popup's row: only after a machine translation
    local closed = 0
    local row = w:translateAgainRow(function() closed = closed + 1 end)
    TestRunner:assertEqual(row.text, "Translate again with AI")
    runs = {}
    row.callback()
    TestRunner:assertEqual(closed, 1, "the popup closes first")
    TestRunner:assertEqual(#runs, 1)
    local model_window = setmetatable({ configuration = { _rerun_action = action, features = {} },
        original_highlighted_text = "Yes." }, { __index = Viewer })
    TestRunner:assertFalse(model_window:isMachineTranslation())
    TestRunner:assertEqual(model_window:translateAgainRow(), nil, "a model's answer has no such row")
    package.loaded["koassistant.ui.dialogs"] = saved_dialogs
    -- the window's button: the chat's door only where a model answered
    local src = source("koassistant/ui/chatgptviewer.lua")
    local from = src:find("-- Translate: Open full chat button", 1, true)
    local to = src:find("-- Translate: Toggle Quote button", from, true)
    local block = src:sub(from, to)
    local machine_at = block:find("if self:isMachineTranslation() then", 1, true)
    local else_at = block:find("\n  else\n", machine_at, true)
    local chat_at = block:find("self:expandToFullView()", 1, true)
    TestRunner:assertTrue(machine_at ~= nil and else_at ~= nil and chat_at ~= nil and chat_at > else_at,
        "the chat's button is built only when no machine translated")
    TestRunner:assertEqual(select(2, block:gsub("expandToFullView", "")), 1)
    -- and the popup asks the window for the row
    TestRunner:assertTrue(source("koassistant/ui/minimal_popup.lua"):find("viewer:translateAgainRow(function() popup:onClose() end)", 1, true) ~= nil)
end)

TestRunner:test("the dispatch decides who translates before it asks or gathers anything", function()
    local src = source("koassistant/ui/dialogs.lua")
    local from = src:find("\nhandlePredefinedPrompt = function(", 1, true)
    local to = src:find("\nlocal function ", from + 1, true)
    local body = src:sub(from, to)
    local decided = body:find("machine_run = require(\"koassistant.books.book_settings\").resolveTranslateEngine(", 1, true)
    local funnel = body:find("DataAccess.askForDispatch(", 1, true)
    TestRunner:assertTrue(decided ~= nil and funnel ~= nil and decided < funnel, "decided before the question")
    TestRunner:assertTrue(body:find("or cf._data_no_question or machine_run", 1, true) ~= nil,
        "a machine translation of a selection sends nothing the question is about")
    TestRunner:assertTrue(body:find('prompt.id == "translate" and not picture and not prompt.local_handler', 1, true) ~= nil,
        "the plugin's own Translate alone, and never on a picture: Google is given words")
    TestRunner:assertTrue(body:find('and not (type(additional_input) == "string" and additional_input:find("%S")) then', 1, true) ~= nil,
        "words typed along with it are an instruction: a model's")
    TestRunner:assertTrue(body:find("{ printed_lines = temp_config.features.page_printed_lines }", 1, true) ~= nil,
        "a PDF page's printed lines are joined for the translator")
    -- a saved page translation continued later reaches an AI provider: the page is on its record
    local page_rule = body:find("if temp_config.features and temp_config.features.is_full_page_translate then\n                local with_page = {}", 1, true)
    TestRunner:assertTrue(page_rule ~= nil and body:find("with_page.page_text = highlightedText", page_rule, true) ~= nil
        and body:find("history.data_kinds = require(\"koassistant.ui.data_access\").carriedKinds(with_page)", page_rule, true) ~= nil,
        "a translated page is recorded as the text around what you tap, whoever translated it")
    local kinds = require("koassistant.ui.data_access").carriedKinds({ page_text = "a page" })
    TestRunner:assertEqual(kinds and table.concat(kinds, ","), "nearby_text", "a page is the text around what you tap")
    TestRunner:assertTrue(body:find("if machine_run then sc_mode = nil end", 1, true) ~= nil,
        "the text around the selection is not gathered into a chat that never asked for it")
    -- the job is set where the language is known, and the mark is this request's own
    local lang = body:find("temp_config.features.translation_language = effective_translation_language", 1, true)
    local job = body:find("temp_config.features._machine_translate = job", 1, true)
    TestRunner:assertTrue(lang ~= nil and job ~= nil and lang < job)
    local reset = body:find("temp_config._machine_answer = nil", 1, true)
    TestRunner:assertTrue(reset ~= nil and reset < job, "a window's re-run does not inherit the mark")
    -- it waits as a popup run does, in the screen's corner, whatever window the
    -- answer opens in (a page's translation too): one line, this request's own
    local corner = body:find('temp_config.features.loading_message = _("Translating…")\n            temp_config.features._corner_notice = true', 1, true)
    TestRunner:assertTrue(corner ~= nil and corner > job, "a machine translation asks for the corner notice")
    local corner_reset = body:find("tf._corner_notice = nil", 1, true)
    TestRunner:assertTrue(corner_reset ~= nil and corner_reset < corner, "and a window's re-run does not inherit it")
    TestRunner:assertTrue(body:find("MachineTranslate.LABEL .. \"\\n\\n\"", 1, true) == nil,
        "no box of two lines in the middle of the screen for it any more")
    local router = source("koassistant/request/gpt_query.lua")
    TestRunner:assertTrue(router:find("and (config.features._minimal_popup_eligible == true\n                or config.features._corner_notice == true)\n            and config.features.loading_message ~= nil", 1, true) ~= nil,
        "the router shows the corner notice for it")
    -- who answered, on the record: the translator's name and id where a model's stand
    TestRunner:assertTrue(body:find("history:addAssistantMessage(display_answer, MachineTranslate.LABEL, nil,", 1, true) ~= nil)
    TestRunner:assertTrue(body:find('history.provider = require("koassistant.request.machine_translate").PROVIDER', 1, true) ~= nil)
    -- Translate Page's question names whoever translates
    local main = source("main.lua")
    local wa = main:find("function AskGPT:_withPageAccess", 1, true)
    local asker = main:sub(wa, main:find("\nend\n", wa, true))
    TestRunner:assertTrue(asker:find("provider = machine and MachineTranslate.PROVIDER", 1, true) ~= nil)
    TestRunner:assertTrue(asker:find("provider_name = machine and MachineTranslate.LABEL or nil", 1, true) ~= nil)
    -- the debug block says so
    local info = MachineTranslate.debugInfo(MachineTranslate.job("Yes.", "French"))
    TestRunner:assertEqual(info.provider, "google_translate")
    TestRunner:assertEqual(info.model, "Google Translate")
    TestRunner:assertEqual(info.machine.target, "fr")
    TestRunner:assertTrue(source("koassistant/request/message_history.lua"):find("no AI model: the text and two language codes", 1, true) ~= nil)
    -- the setting: off unless picked
    local Schema = require("koassistant.ui.settings_schema")
    TestRunner:assertEqual(Schema.getDefaults()["features.translate_engine"], "ai")
end)

return TestRunner:summary()
