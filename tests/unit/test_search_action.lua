--[[
An action's "Search the text", from the tap to the answer and to the chat's next
question (B1073), through the plugin's own dialogs, its runner and its book tools.
The model is a script: what it answers, in order, a list of lookups or words.

The action's own request looks things up where it can hold our tools beside what
else it needs. Where it cannot, a search runs first and what it found goes with
the request, as every one did before.

- what that one request carries, and what is kept of it in its chat
- which runs search first all the same
- a short text goes whole, either way

The search's rounds are in test_book_tool_runner.lua, the window over several
requests in test_stream_rounds.lua and test_search_conversation.lua.

Run: lua tests/unit/test_search_action.lua  (or lua tests/run_tests.lua --unit)
]]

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

-- Copies of the plugin's modules of our own, the earlier files' put back at the end
local loaded_before = {}
for name, mod in pairs(package.loaded) do
    if name:match("^koassistant%.") then loaded_before[name] = mod end
end
for name in pairs(loaded_before) do package.loaded[name] = nil end
local stood_in = {}
local function standIn(name, value)
    stood_in[#stood_in + 1] = { name = name, value = package.loaded[name] }
    package.loaded[name] = value
end
standIn("ui/network/manager", { runWhenConnected = function(_self, fn) fn() end, isOnline = function() return true end })
standIn("docsettings", { open = function() return { readSetting = function() end } end,
    getSidecarDir = function() return "/nowhere" end })
local saved_reader_settings = rawget(_G, "G_reader_settings")
_G.G_reader_settings = { readSetting = function(_s, _key, default) return default end,
    isTrue = function() return false end, nilOrTrue = function() return true end }

local rec = require("ui_recorder").install()
-- the short messages a run shows on its way
local notes = {}
standIn("ui/widget/notification", { new = function(_self, o)
    notes[#notes + 1] = o.text
    return o
end })
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Unit Tests: an action that searches the text (B1073)")
print(string.rep("=", 50))

-- ── the model, and what it was sent ─────────────────────────────────────────

local sent, script
local GptQuery = require("koassistant.request.gpt_query")
GptQuery.query = function(messages, cfg, callback)
    local request = { provider = cfg.provider, tools = cfg.tools, system = cfg.system and cfg.system.text or "",
        streamed = cfg.features.enable_streaming ~= false, features = cfg.features }
    local texts = {}
    for i, message in ipairs(messages) do texts[i] = tostring(message.content) end
    request.messages, request.text = texts, table.concat(texts, "\n-----\n")
    sent[#sent + 1] = request
    local turn = table.remove(script, 1)
    if type(turn) ~= "table" then return callback(true, turn) end
    local wire = {}
    for i, call in ipairs(turn) do
        wire[i] = { id = "call_" .. #sent .. "_" .. i, type = "function",
            ["function"] = { name = call.name, arguments = "{}" } }
        call.id = wire[i].id
    end
    callback(true, { _tool_calls = true, calls = turn,
        raw_assistant_turn = { role = "assistant", content = "", tool_calls = wire } })
end

local MC = require("koassistant.request.model_constraints")
local MO = require("koassistant.request.model_overrides")
local ML = require("koassistant.request.model_lists")
local Actions = require("koassistant.prompts.actions")
local BTR = require("koassistant.tools.book_tool_runner")
local Templates = require("koassistant.prompts.templates")
local Dialogs = require("koassistant.ui.dialogs")
MO._setUserForTests(false)
MO._setDerivedForTests(false)
require("koassistant.storage.doc_settings").resolve = function() return { readSetting = function() end } end

-- ── the open text: ten pages, the reader on the sixth ───────────────────────

local TEXT = "/books/open.pdf"
local PASSAGE = "The rabbit gave the watch back."
local PAGES = {
    "Alice saw the white rabbit. It had borrowed a watch from the hatter.", "The path curved behind the house.",
    "Daisy wrote a letter.", "The garden was locked.", "It rained for a week.",
    "Then the sun came out. " .. PASSAGE .. " Nobody thanked it.", "Later the hatter was glad.",
    "The queen came.", "The cards fell.", "Alice woke up.",
}
local ui = {
    document = { file = TEXT, info = { has_pages = true, number_of_pages = #PAGES },
        getPageText = function(_self, page) return PAGES[page] or "" end, configurable = {},
        getPageTextBoxes = function(_self, page) return require("mock_pdf").boxes(PAGES[page]) end },
    doc_props = { title = "A Text" },
    view = { view_mode = "page", state = { page = 6 } },
}
local plugin = {
    ui = ui, settings = { saveSetting = function() end, flush = function() end, readSetting = function() end },
    getProviderDisplayName = function(_self, id) return id end,
}

-- (the dispatch the input window's own taps end in)
local dispatch
do
    local i = 1
    while true do
        local name, value = debug.getupvalue(Dialogs.executeDirectAction, i)
        if name == "handlePredefinedPrompt" then dispatch = value end
        if not name or dispatch then break end
        i = i + 1
    end
    assert(dispatch, "the dispatch")
end

local function with(action, extra)
    local copy = {}
    for k, v in pairs(action) do copy[k] = v end
    for k, v in pairs(extra or {}) do copy[k] = v end
    return copy
end
local EXPLAIN = assert(Actions.getById("explain_in_context"))
local LOOK = { { name = "search_text", args = { queries = { "watch" } } } }
local READ = { { name = "read_around", args = { page = 1 } } }
local DONE = { { name = "done", args = {} } }

--- The action on the passage, its source picked in the popup. `opts` = action, provider, model,
--- features, scope, section, passage.
--- @return table { history, cfg } of the answer (or { err }), and all that was sent in `sent`
local function run(turns, opts)
    opts = opts or {}
    sent, script, notes = {}, turns, {}
    local features = { provider = opts.provider or "deepseek", enable_book_text_extraction = true,
        spoiler_free_chat = false, tool_whole_text = false }
    for k, v in pairs(opts.features or {}) do features[k] = v end
    local cfg = { provider = features.provider, model = opts.model or "deepseek-flash", provider_settings = {},
        features = features }
    local out = { source = cfg }
    local action, passage = opts.action or EXPLAIN, opts.passage or PASSAGE
    Dialogs.runWithSource({ action = action, action_id = action.id, text = passage, ui = ui, plugin = plugin,
        config = cfg, book = TEXT, run = function()
            dispatch(action, passage, ui, cfg, nil, plugin, nil, function(history, answer_cfg)
                if history == nil then out.err = answer_cfg else out.history, out.cfg = history, answer_cfg end
            end)
        end }, { source = "smart_retrieval", scope = opts.scope or "full", section_entry = opts.section })
    return out
end

local function has(text, piece) return tostring(text):find(piece, 1, true) ~= nil end
local function toolNames(request)
    local out = {}
    for _idx, spec in ipairs(request.tools and request.tools.specs or {}) do out[#out + 1] = spec.name end
    return table.concat(out, " ")
end

-- ── one conversation ────────────────────────────────────────────────────────
print("\n  [the action's own request looks things up]")

TestRunner:test("its first request holds the task, what leads up to the passage and what can be looked up", function()
    local out = run({ LOOK, "It had borrowed it." })
    TestRunner:assertEqual(out.err, nil)
    TestRunner:assertEqual(#sent, 2, "a request that asked for a lookup, and the one that answered")
    local first = sent[1]
    TestRunner:assertEqual(toolNames(first), "search_text read_around toc")
    TestRunner:assertEqual(first.tools.mode, "AUTO", "the model decides")
    TestRunner:assertTrue(first.streamed, "it is shown as it is written")
    TestRunner:assertTrue(has(first.text, "Explain this passage in context:"), first.text)
    TestRunner:assertTrue(has(first.text, "The text that leads up to the passage"), "with its label: " .. first.text)
    TestRunner:assertTrue(has(first.text, "It rained for a week. Then the sun came out."), "and the text itself")
    TestRunner:assertTrue(has(first.text, "[What you can look up]"), first.text)
    TestRunner:assertTrue(has(first.text, "[What to look up]\nThe passage and the text that leads up to it stand above"), first.text)
    TestRunner:assertFalse(has(first.text, "Passages retrieved"), "nothing was looked up yet")
    TestRunner:assertTrue(#sent[2].messages > #first.messages, "the second goes on from it")
    for i, text in ipairs(first.messages) do TestRunner:assertEqual(sent[2].messages[i], text, "message " .. i) end
    TestRunner:assertTrue(has(sent[2].text, "borrowed a watch from the hatter"), "what was found: " .. sent[2].text)
    TestRunner:assertEqual(#notes, 0, "and no message of a search made before it: " .. table.concat(notes, " / "))
end)

TestRunner:test("the answer's language is the last thing each request says", function()
    local LINE = "Respond in English."
    run({ LOOK, READ, "It had borrowed it." })
    TestRunner:assertEqual(#sent, 3)
    TestRunner:assertEqual(sent[1].messages[#sent[1].messages], LINE, "after what can be looked up")
    for i = 2, 3 do
        local last = sent[i].messages[#sent[i].messages]
        TestRunner:assertTrue(has(last, LINE), "with what was found: " .. last)
        TestRunner:assertTrue(has(last, "remaining"), last)
    end
    -- the lookups are used up
    run({ LOOK, LOOK, "It had borrowed it." }, { features = { tool_lookup_effort = "quick" } })
    TestRunner:assertEqual(sent[3].tools.mode, "NONE")
    local last = sent[3].messages[#sent[3].messages]
    TestRunner:assertEqual(last:sub(-#LINE), LINE, last)
end)

TestRunner:test("the answer says what was looked up, and the chat's record that the text was read", function()
    local out = run({ LOOK, READ, "It had borrowed it." })
    local last = out.history:getMessages()[#out.history:getMessages()]
    TestRunner:assertEqual(last.content, "It had borrowed it.")
    local entries = out.history:getProvenanceEntries()
    TestRunner:assertEqual(#entries, 1)
    local shown = out.history:createResultText(PASSAGE, { features = {} })
    TestRunner:assertTrue(has(shown, "Text search (2)"), shown)
    TestRunner:assertEqual(table.concat(out.history.data_kinds, " "), "book_text")
end)

TestRunner:test("the next question of its chat has what was found, and does not search by itself", function()
    local out = run({ LOOK, "It had borrowed it." })
    TestRunner:assertEqual(out.cfg.features._tool_task, nil, "the task was that one request's")
    TestRunner:assertEqual(out.source.features._tool_task, nil, "and is not left for the next action")
    TestRunner:assertFalse(BTR.shouldUse(out.cfg, ui), "Text Search is off in an action's chat")
    out.history:addUserMessage("From whom?", false)
    sent, script = {}, { "From the hatter." }
    local answer
    BTR.queryWith(GptQuery.query, out.history:getMessages(), out.cfg, function(_ok, words) answer = words end, plugin, ui)
    TestRunner:assertEqual(answer, "From the hatter.")
    TestRunner:assertEqual(#sent, 1)
    TestRunner:assertEqual(sent[1].tools, nil)
    TestRunner:assertTrue(has(sent[1].text, Templates.PASSAGES_HEAD), sent[1].text)
    TestRunner:assertTrue(has(sent[1].text, "borrowed a watch from the hatter"), sent[1].text)
end)

TestRunner:test("what is found names its page where the answer says it, and in no other (B1132)", function()
    run({ LOOK, "It had borrowed it (p. 1)." })
    TestRunner:assertTrue(has(sent[2].text, '"cite_as":"p. 1"') and has(sent[2].text, "how_to_cite"), sent[2].text)
    for _i, places in ipairs({ "none", "chapters" }) do
        run({ LOOK, "It had borrowed it." }, { action = with(EXPLAIN, { text_places = places }) })
        TestRunner:assertTrue(has(sent[2].text, "borrowed a watch from the hatter"), sent[2].text)
        TestRunner:assertFalse(has(sent[2].text, "cite"), places .. ": " .. sent[2].text)
    end
    -- in two steps the same
    for _i, places in ipairs({ "answer", "none" }) do
        BTR.ONE_CONVERSATION = false
        run({ LOOK, DONE, "It had borrowed it." }, { action = with(EXPLAIN, { text_places = places }) })
        BTR.ONE_CONVERSATION = true
        local last = sent[#sent].text
        TestRunner:assertTrue(has(last, "borrowed a watch from the hatter"), last)
        TestRunner:assertEqual(has(last, "cite_as p. 1] "), places == "answer", places .. ": " .. last)
        TestRunner:assertEqual(select(2, last:gsub("after a sentence or more that you quote word for word", "")), places == "answer" and 1 or 0)
    end
end)

TestRunner:test("a passage that is not found on its page: no lead-in, and no word that there is no text", function()
    local out = run({ LOOK, "Hard to say." }, { passage = "These words stand nowhere." })
    TestRunner:assertEqual(out.err, nil)
    TestRunner:assertFalse(has(sent[1].text, "The text that leads up to"), sent[1].text)
    TestRunner:assertFalse(has(sent[1].text, Templates.TEXT_FALLBACK_NUDGE), "the text can be looked up: " .. sent[1].text)
    TestRunner:assertTrue(has(sent[1].text, "[What to look up]\nThe passage stands above"), sent[1].text)
    TestRunner:assertEqual(table.concat(out.history.data_kinds, " "), "book_text", "what was looked up is on the record")
end)

TestRunner:test("a part picked in the popup is all it can look up; up to the reader's page the same", function()
    run({ LOOK, "Nothing there." }, { scope = "section", section = { start_page = 3, end_page = 7 } })
    TestRunner:assertTrue(has(sent[1].text, "Readable page range: 3-7"), sent[1].text)
    TestRunner:assertFalse(has(sent[2].text, "borrowed a watch"), "page 1 is not in it: " .. sent[2].text)
    run({ LOOK, "Something." }, { scope = "read_so_far", features = { spoiler_free_chat = true } })
    TestRunner:assertTrue(has(sent[1].text, "Readable page range: 1-6"), sent[1].text)
    TestRunner:assertTrue(has(sent[2].text, "borrowed a watch"), sent[2].text)
end)

TestRunner:test("nothing looked up: one request, and no word of a search", function()
    local out = run({ "It is about a watch." })
    TestRunner:assertEqual(#sent, 1)
    TestRunner:assertEqual(#out.history:getProvenanceEntries(), 0)
    TestRunner:assertEqual(#notes, 0)
end)

TestRunner:test("the pick stands wherever the run was started: a chat about an X-Ray entry has no Text Search of its own", function()
    run({ LOOK, "It had borrowed it." }, { features = { _xray_chat_active = true } })
    TestRunner:assertEqual(#sent, 2)
    TestRunner:assertEqual(sent[1].tools and sent[1].tools.mode, "AUTO")
end)

-- ── the search first ────────────────────────────────────────────────────────
print("\n  [a search first, then the action's request]")

local function searchesFirst(what, opts, provider)
    local out = run({ LOOK, DONE, "It had borrowed it." }, opts)
    TestRunner:assertEqual(out.err, nil, what)
    TestRunner:assertEqual(#sent, 3, what .. ": two rounds and the answer")
    TestRunner:assertEqual(sent[1].tools.mode, "ANY", what)
    TestRunner:assertTrue(has(toolNames(sent[1]), "done"), what)
    TestRunner:assertTrue(has(sent[1].text, "Task: Explain in Context"), what .. ": " .. sent[1].text)
    TestRunner:assertEqual(sent[1].provider, provider, what)
    TestRunner:assertEqual(sent[3].tools, nil, what)
    TestRunner:assertTrue(has(sent[3].text, "Passages retrieved from the text"), what .. ": " .. sent[3].text)
    TestRunner:assertTrue(has(sent[3].text, "borrowed a watch from the hatter"), what)
    TestRunner:assertEqual(notes[1], "Searched the text: 1 lookup", what)
    TestRunner:assertEqual(#out.history:getProvenanceEntries(), 1, what)
end

TestRunner:test("where the request cannot hold our tools beside what its answer needs", function()
    local kimi = assert(ML.kimi and ML.kimi[1])
    TestRunner:assertTrue(MC.supportsCapability("kimi", kimi, "tools"), "the fixture: it can search")
    searchesFirst("tools would end its thinking", { provider = "kimi", model = kimi }, "kimi")
    local gemini = { provider = "gemini", model = "gemini-3.8-flash" }
    searchesFirst("the web is on, and Gemini takes one of the two",
        with(gemini, { action = with(EXPLAIN, { enable_web_search = true }) }), "gemini")
    -- the web off in the same action, or a company whose requests hold both
    for _idx, case in ipairs({ gemini, { provider = "anthropic", model = "claude-haiku-5-5",
            action = with(EXPLAIN, { enable_web_search = true }) } }) do
        run({ LOOK, "It had borrowed it." }, case)
        TestRunner:assertEqual(#sent, 2, case.provider)
        TestRunner:assertEqual(sent[1].tools.mode, "AUTO", case.provider)
    end
end)

TestRunner:test("where the answer is no prose for the window: a turn's words would stand in it", function()
    searchesFirst("an answer handed on whole", { action = with(EXPLAIN, { whole_answer = true }) }, "deepseek")
    TestRunner:assertFalse(BTR.oneConversation({ provider = "deepseek", model = "deepseek-flash", features = {},
        _whole_answer = true, enable_web_search = false }), "and so for its built request")
end)

TestRunner:test("and with the one switch off, everywhere", function()
    BTR.ONE_CONVERSATION = false
    local ok, err = pcall(searchesFirst, "switched off", nil, "deepseek")
    BTR.ONE_CONVERSATION = true
    TestRunner:assertTrue(ok, tostring(err))
end)

-- ── a short text ────────────────────────────────────────────────────────────
print("\n  [a text that fits]")

TestRunner:test("goes with the request whole, and nothing is looked up", function()
    for _idx, switch in ipairs({ true, false }) do
        BTR.ONE_CONVERSATION = switch
        local out = run({ "It had borrowed it." }, { features = { tool_whole_text = true } })
        BTR.ONE_CONVERSATION = true
        TestRunner:assertEqual(#sent, 1)
        TestRunner:assertEqual(sent[1].tools, nil)
        TestRunner:assertTrue(has(sent[1].text, "[The readable text, in full]"), sent[1].text)
        TestRunner:assertTrue(has(sent[1].text, "Alice woke up."), "to its last page")
        TestRunner:assertEqual(notes[1], "Read the text in full")
        TestRunner:assertEqual(#out.history:getProvenanceEntries(), 1, "Show Sources has it")
    end
end)

-- ── put everything back ─────────────────────────────────────────────────────

rec:restore()
for name in pairs(package.loaded) do
    if name:match("^koassistant%.") then package.loaded[name] = nil end
end
for i = #stood_in, 1, -1 do package.loaded[stood_in[i].name] = stood_in[i].value end
_G.G_reader_settings = saved_reader_settings
for name, mod in pairs(loaded_before) do package.loaded[name] = mod end

return TestRunner:summary()
