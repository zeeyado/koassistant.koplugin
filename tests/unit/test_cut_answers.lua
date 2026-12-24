--[[
An answer that was cut off is never saved as a whole one (B1029).

An action keeps that rule for what it saves itself (B362). The runs that save
their result on their own, through Dialogs.executeActionForResult, did not ask:
the X-Ray parser repairs half a JSON and reads it as whole, so an AI merge
saved the entries that had come, said it was done, and offered to delete the
section X-Rays it was made of; and half an AI Wiki took the place of the saved
one.

From the answer to what the book keeps, through the plugin's real code (the
request's answer alone is given here; the files are real, in a scratch folder):

- why an answer is not whole, in words (ResponseParser.cutReason), and what the
  headless run hands its caller
- the AI merge of section X-Rays, into the main X-Ray and into a section
- the AI merge of another book's X-Ray
- the AI Wiki of the selection menu: a new one and one made again; made again
  and nothing came, its window is back with the reason over it (B1032)
- the summary made on the way to a run that reads it: cut off, the run does
  not go out without it (B193)

(The AI merge of two entries and the AI Wiki of an X-Ray entry are walked by
their buttons in test_flow_xray_entry.lua.)

Run: lua tests/unit/test_cut_answers.lua  (or lua tests/run_tests.lua --unit)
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
end
setupPaths()
require("mock_koreader")

-- One Lua process runs every test file, and an earlier one may have left the
-- plugin's modules loaded around stand-ins of its own: this file loads its own
-- copies and puts the earlier ones back at its end.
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
local TMP_ROOT = "/tmp/koassistant_cut_answers_" .. tostring(os.time()) .. "_" .. tostring(math.random(100000))
os.execute(string.format("mkdir -p %q", TMP_ROOT .. "/book.sdr"))
standIn("ui/network/manager", { runWhenConnected = function(_self, fn) fn() end, isOnline = function() return true end })
standIn("docsettings", {
    open = function() return { readSetting = function() end } end,
    getSidecarDir = function() return TMP_ROOT .. "/book.sdr" end,
    isHashLocationEnabled = function() return false end,
})
standIn("util", { makePath = function(dir) os.execute(string.format("mkdir -p %q", dir)) end })
standIn("luasettings", { open = function() return { readSetting = function() end, close = function() end } end })
standIn("mime", { b64 = function(s) return s end, unb64 = function(s) return s end })
local saved_reader_settings = rawget(_G, "G_reader_settings")
_G.G_reader_settings = { readSetting = function(_s, _key, default) return default end, saveSetting = function() end,
    flush = function() end, isTrue = function() return false end, nilOrTrue = function() return true end }

local rec = require("ui_recorder").install()
local TestRunner = require("test_runner"):new()

local RP = require("koassistant.api.response_parser")
local SDS = require("koassistant.storage.doc_settings")
local BTR = require("koassistant.tools.book_tool_runner")
local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
local Dialogs = require("koassistant.ui.dialogs")
local Actions = require("koassistant.prompts.actions")
local ActionCache = require("koassistant.artifacts.action_cache")
local XrayParser = require("koassistant.xray.xray_parser")
local XrayMerge = require("koassistant.xray.xray_merge")
SDS.resolve = function() return { readSetting = function() end } end
-- (a merge that comes to nothing logs "FAILED", which a look through the
-- suite's output would take for a failed test; this logger is this file's own)
require("koassistant.core.logger").info = function() end

print("")
print("Running: test_cut_answers")

local DOC = "/mock/two_banks.epub"
local AT_LENGTH = "the answer was cut off at its length limit"
local LOST = require("koassistant.api.base").lostConnection("timeout")
-- the ways an answer comes back not whole, as the readers of a provider's
-- answer mark it, and what a reader is told of each: where the half answer is
-- not shown, this is all that says what happened (B193)
local CUTS = {
    { RP.TRUNCATION_NOTICE, AT_LENGTH },
    { RP.interruptedNotice("The model is overloaded."), "The model is overloaded" },
    { RP.interruptedNotice(LOST), "Connection lost before the answer was complete (timeout)" },
    { RP.interruptedNotice(), "the answer stopped before it finished" },
    { RP.stopNotice("SAFETY"), "the provider stopped the answer early (SAFETY)" },
    { RP.stoppedNotice(), "you stopped the answer" },
}

-- the request's answer: what every send of the plugin gets back here, and
-- whether the last one could take half of it (then Stop in its window keeps
-- the words, B1030)
local answer, whole_only
local saved_query = BTR.queryWith
BTR.queryWith = function(_query_fn, _messages, sent, callback)
    whole_only = sent._whole_answer == true
    if answer.text then callback(true, answer.text) else callback(false, nil, answer.err) end
end

local function history(content)
    return { getMessages = function()
        return { { role = "user", content = "q" }, { role = "assistant", content = content } }
    end, getModel = function() return "m" end }
end

print("")
print("  [why an answer is not whole]")

TestRunner:test("in words, for every way an answer is cut; nothing for a whole one", function()
    for _idx, cut in ipairs(CUTS) do
        TestRunner:assertEqual(RP.cutReason("Half a sen" .. cut[1]), cut[2], cut[1])
    end
    TestRunner:assertEqual(RP.cutReason("A whole answer."), nil)
    TestRunner:assertEqual(RP.cutReason(""), nil)
    TestRunner:assertEqual(RP.cutReason(nil), nil)
    TestRunner:assertEqual(RP.cutReason(RP.withStopNotice("A whole answer.", "end_turn")), nil, "a normal stop")
end)

TestRunner:test("the reason is the notice's own words: nothing of the text around it, and nothing that would not read in a sentence", function()
    for _idx, case in ipairs({
        { "Try *again* later!", "Try *again* later", "marks inside it stay; the sentence around it has a full stop of its own" },
        { "Quota exceeded.\n\nLimit: 50 a day...", "Quota exceeded. Limit: 50 a day", "one line, no full stops at its end" },
        { "...", "the answer stopped before it finished", "a message of full stops says nothing" },
    }) do
        TestRunner:assertEqual(RP.cutReason("It said: *Response interrupted: no*." .. RP.interruptedNotice(case[1])), case[2], case[3])
    end
    -- the sources a provider lists stand under the notice
    TestRunner:assertEqual(RP.cutReason("Half" .. RP.interruptedNotice("Overloaded") .. "\n\n---\n[1] *a source*"), "Overloaded")
    TestRunner:assertEqual(RP.cutReason("Half" .. RP.stopNotice("SAFETY") .. "\n\n---\n[1] *a source*"),
        "the provider stopped the answer early (SAFETY)")
end)

TestRunner:test("a headless run hands it to its caller, beside what came", function()
    for _idx, cut in ipairs(CUTS) do
        local text, meta = Dialogs._headlessResult(history("Half a sen" .. cut[1]), { features = {} })
        TestRunner:assertEqual(text, "Half a sen" .. cut[1], "what came is there to be shown")
        TestRunner:assertEqual(meta.cut, cut[2], cut[1])
    end
    local _text, meta = Dialogs._headlessResult(history("A whole answer."), { features = {} })
    TestRunner:assertEqual(meta.cut, nil, "a whole answer")
end)

TestRunner:test("an action that takes a whole answer or none gets the reason in its place", function()
    local whole = { id = "a_merge", whole_answer = true }
    for _idx, cut in ipairs(CUTS) do
        local text, err = Dialogs._headlessResult(history("Half a sen" .. cut[1]), { features = {} }, whole)
        TestRunner:assertEqual(text, nil, "no answer")
        TestRunner:assertEqual(err, cut[2], cut[1])
    end
    TestRunner:assertEqual((Dialogs._headlessResult(history("A whole answer."), { features = {} }, whole)), "A whole answer.")
    TestRunner:assertEqual(select(2, Dialogs._headlessResult(nil, "503 overloaded", whole)), "503 overloaded", "a failure")
end)

-- ── the AI merges ───────────────────────────────────────────────────────────

local function xray(list) return XrayParser.serialize({ type = "fiction", characters = list }) end
local MAIN = { { name = "Mira Tolland", description = "She keeps the ferry's books." } }
local PART_ONE = { { name = "Mira Tolland", description = "Came to the east bank as a child." } }
local PART_TWO = { { name = "Elias Marsh", description = "The ferryman." }, { name = "Wren Sallow", description = "Reads the river." } }
-- what a merge of all of it answers, and where it is cut: Elias has come, Wren has not
local MERGED = '{"type": "fiction", "characters": ['
    .. '{"name": "Mira Tolland", "description": "She keeps the ferry\'s books and came to the east bank as a child."}, '
    .. '{"name": "Elias Marsh", "description": "The ferryman."}, '
    .. '{"name": "Wren Sallow", "description": "Reads the river."}]}'
local HALF = MERGED:sub(1, assert(MERGED:find("Wren Sal", 1, true)) + 4)

local function names(json_text)
    local out = {}
    for _idx, e in ipairs((XrayParser.parse(json_text) or {}).characters or {}) do out[#out + 1] = e.name end
    return table.concat(out, " | ")
end
TestRunner:assertEqual(names(HALF .. RP.TRUNCATION_NOTICE), "Mira Tolland | Elias Marsh",
    "the fixture: the parser's repair reads the half answer as an X-Ray of two people")

local function config()
    return { provider = "anthropic", model = "claude-sonnet-5-6", provider_settings = {},
        features = { provider = "anthropic", spoiler_free_chat = false } }
end

--- A book with an X-Ray and two section X-Rays, and the merge of the two.
local function mergeSections(target, text)
    ActionCache.clearSectionXrays(DOC)
    ActionCache.setXrayCache(DOC, xray(MAIN), 0.4, { model = "m", used_book_text = true })
    for i, list in ipairs({ PART_ONE, PART_TWO }) do
        TestRunner:assertTrue(ActionCache.set(DOC, XrayMerge.sectionKeyFor("Part " .. i), xray(list), 1.0,
            { model = "m", used_book_text = true, scope_label = "Part " .. i, scope_start_page = i * 10,
                scope_end_page = i * 10 + 9, scope_page_summary = "pp " .. i * 10 }), "the fixture: a section")
    end
    local sections = ActionCache.getSectionXrays(DOC)
    TestRunner:assertEqual(#sections, 2, "the fixture: two sections")
    answer = { text = text }
    local done
    XrayMerge.execute({
        file = DOC, ui = {}, configuration = config(), sections = sections, target = target,
        main_entry = ActionCache.getXrayCache(DOC), delta_mode = true, coverage_ratio = 0.5, title = "Two Banks", author = "",
        on_done = function(ok, err) done = { ok = ok, err = err } end,
    })
    TestRunner:assertTrue(done ~= nil, "the merge has come to its end")
    return done
end
local function sectionsNow()
    local merged = 0
    local all = ActionCache.getSectionXrays(DOC)
    for _idx, sec in ipairs(all) do
        if sec.data.merged_to_main then merged = merged + 1 end
    end
    return #all, merged
end

print("")
print("  [an AI merge takes a whole answer or none]")

TestRunner:test("the merge of section X-Rays into the main X-Ray: cut off, it says why, and the X-Ray is as it was", function()
    for _idx, cut in ipairs(CUTS) do
        local done = mergeSections("main", HALF .. cut[1])
        TestRunner:assertEqual(done.ok, false, "not done: " .. cut[1])
        TestRunner:assertEqual(done.err, cut[2])
        TestRunner:assertEqual(names(ActionCache.getXrayCache(DOC).result), "Mira Tolland", "the main X-Ray")
        TestRunner:assertEqual(select(2, sectionsNow()), 0, "no section counts as merged")
    end
    local done = mergeSections("main", MERGED)
    TestRunner:assertEqual(done.ok, true, tostring(done.err))
    TestRunner:assertEqual(names(ActionCache.getXrayCache(DOC).result), "Mira Tolland | Elias Marsh | Wren Sallow")
    TestRunner:assertEqual(select(2, sectionsNow()), 2, "a whole answer: merged as ever")
end)

TestRunner:test("the merge of section X-Rays into a new section: cut off, no section is written", function()
    local done = mergeSections("section", HALF .. RP.TRUNCATION_NOTICE)
    TestRunner:assertEqual(done.ok, false)
    TestRunner:assertEqual(done.err, AT_LENGTH)
    TestRunner:assertEqual((sectionsNow()), 2)
    done = mergeSections("section", MERGED)
    TestRunner:assertEqual(done.ok, true, tostring(done.err))
    TestRunner:assertEqual((sectionsNow()), 3, "a whole answer: the third")
end)

--- The merge of an earlier book's X-Ray into this book's.
local function mergeBooks(text)
    ActionCache.setXrayCache(DOC, xray({ MAIN[1], { name = "Elias Marsh", description = "The ferryman." } }), 0.4,
        { model = "m", used_book_text = true })
    answer = { text = text }
    local done
    XrayMerge.executeCrossBook({
        file = DOC, ui = {}, configuration = config(), title = "Two Banks", author = "",
        main_entry = ActionCache.getXrayCache(DOC),
        source = { file = "/mock/one_bank.epub", title = "One Bank", author = "",
            entry = { result = xray({ { name = "Mira Tolland", description = "A child who carries messages." },
                { name = "Elias Marsh", description = "Knew her father." } }), timestamp = 5, used_book_text = true } },
        on_done = function(ok, err, outcome) done = { ok = ok, err = err, outcome = outcome } end,
    })
    TestRunner:assertTrue(done ~= nil, "the merge has come to its end")
    return done
end
local BACKGROUND = '{"background_updates": [{"name": "Mira Tolland", "background": "As a child she carried messages."}, '
    .. '{"name": "Elias Marsh", "background": "Knew her father."}]}'

TestRunner:test("the merge of another book's X-Ray: cut off, it says why, and nothing is changed", function()
    local half = BACKGROUND:sub(1, assert(BACKGROUND:find("Elias", 1, true)) + 3)
    for _idx, cut in ipairs(CUTS) do
        -- (cut before the first name as well: that is no "these books share nothing")
        for _k, text in ipairs({ half, '{"background_updates": []}', "{}" }) do
            local done = mergeBooks(text .. cut[1])
            TestRunner:assertEqual(done.ok, false, text .. cut[1])
            TestRunner:assertEqual(done.err, cut[2])
            TestRunner:assertTrue(done.outcome ~= nil and done.outcome.no_answer == true,
                "known as a request that brought no answer, never as an answer that could not be used")
            TestRunner:assertFalse(ActionCache.getXrayCache(DOC).result:find("carried messages", 1, true) ~= nil)
        end
    end
    local done = mergeBooks(BACKGROUND)
    TestRunner:assertEqual(done.ok, true, tostring(done.err))
    TestRunner:assertTrue(ActionCache.getXrayCache(DOC).result:find("carried messages", 1, true) ~= nil, "a whole answer: merged as ever")
    done = mergeBooks("{}")
    TestRunner:assertTrue(done.ok == true and done.outcome.no_overlap == true, "a whole answer that names nobody: the books share nothing")
end)

-- ── the AI Wiki of the selection menu ───────────────────────────────────────

print("")
print("  [the AI Wiki of the selection menu]")

local WIKI = assert(Actions.getById("wiki"))
local ui = { document = { file = DOC, info = { number_of_pages = 30 } }, doc_props = { title = "Two Banks" } }
local viewers = {}
local real_viewer_new = rawget(ChatGPTViewer, "new")
ChatGPTViewer.new = function(_cls, o)
    o._widget = "wiki"
    viewers[#viewers + 1] = o
    return o
end

local function said()
    for i = #rec.shown, 1, -1 do
        if rec.shown[i]._widget ~= "wiki" then return rec.shown[i].text end
    end
end
local function kept()
    local entry = ActionCache.getWikiEntry(DOC, "highlight", "the east bank")
    return entry and entry.result
end
local function look(text, err, opts)
    answer = { text = text, err = err }
    rec.stack, rec.shown = {}, {}
    local before = #viewers
    Dialogs.executeDirectAction(ui, WIKI, "the east bank", config(), nil, opts)
    return #viewers > before and viewers[#viewers] or nil
end

TestRunner:test("cut off, it is shown and says that it is not saved; the next look asks again", function()
    ActionCache.clearWikiEntry(DOC, "highlight", "the east bank")
    for _idx, cut in ipairs(CUTS) do
        local win = look("The east ba" .. cut[1])
        TestRunner:assertTrue(win ~= nil, "a window")
        TestRunner:assertFalse(whole_only, "half of it can be read: Stop in its window keeps the words")
        TestRunner:assertEqual(win.text, "The east ba" .. cut[1], "what came, with the line that says it is not whole")
        TestRunner:assertEqual(win.title, "AI Wiki: the east bank · not saved")
        TestRunner:assertTrue(win.on_delete == nil and win.on_regenerate ~= nil, "nothing to delete; it can be made again")
        TestRunner:assertEqual(said(), "Nothing was saved: " .. cut[2] .. ".")
        TestRunner:assertEqual(kept(), nil, "the book keeps nothing")
    end
    local win = look("The east bank is the older town.")
    TestRunner:assertEqual(win.title, "AI Wiki: the east bank")
    TestRunner:assertTrue(win.on_delete ~= nil)
    TestRunner:assertEqual(kept(), "The east bank is the older town.", "a whole one is kept, as ever")
end)

TestRunner:test("made again and cut off, the one that was there stays", function()
    local win = look("never asked: the saved one is shown")
    TestRunner:assertEqual(win.text, "The east bank is the older town.")
    answer = { text = "The ea" .. RP.TRUNCATION_NOTICE }
    rec.stack, rec.shown = {}, {}
    win.on_regenerate()
    TestRunner:assertEqual(viewers[#viewers].title, "AI Wiki: the east bank · not saved")
    TestRunner:assertEqual(viewers[#viewers].text, "The ea" .. RP.TRUNCATION_NOTICE)
    TestRunner:assertEqual(kept(), "The east bank is the older town.", "from its window")
    -- a run option asks for a new one past the saved one
    TestRunner:assertEqual(look("The ea" .. RP.interruptedNotice(), nil, { run_variant = { web = false } }).title,
        "AI Wiki: the east bank · not saved")
    TestRunner:assertEqual(kept(), "The east bank is the older town.", "from the menu")
    -- again from the window of the half one: whole this time, and kept
    answer = { text = "The east bank, newly told." }
    viewers[#viewers].on_regenerate()
    TestRunner:assertEqual(viewers[#viewers].title, "AI Wiki: the east bank")
    TestRunner:assertEqual(kept(), "The east bank, newly told.")
end)

TestRunner:test("made again and nothing came: its window is back, and the reason stays over it (B1032)", function()
    -- (the window closed at the tap: one that is not saved was gone with it)
    local function again(win)
        local n = #viewers
        rec.stack, rec.shown = {}, {}
        win.on_regenerate()
        TestRunner:assertEqual(#viewers - n, 1, "its window, once")
        TestRunner:assertEqual(viewers[#viewers].title .. ": " .. viewers[#viewers].text, win.title .. ": " .. win.text)
        TestRunner:assertEqual(#rec.shown, 2, "the window, one message")
        TestRunner:assertTrue(rec.shown[1] == viewers[#viewers], "the message over it")
        return rec:top()
    end
    local cfg = config()
    local function look2(text, opts)
        answer = { text = text }
        Dialogs.executeDirectAction(ui, WIKI, "the east bank", cfg, nil, opts)
        return viewers[#viewers]
    end
    for _idx, win in ipairs({ look2(), look2("The ea" .. RP.TRUNCATION_NOTICE, { run_variant = { web = false } }) }) do
        answer = { err = "HTTP 503: The model is overloaded." }
        local said_now = again(win)
        TestRunner:assertEqual(said_now.text, "Error: HTTP 503: The model is overloaded.", win.title)
        TestRunner:assertEqual(said_now.timeout, nil, "until it is tapped")
        answer = { err = "Request cancelled by user." }
        TestRunner:assertEqual(again(win).timeout, 3, "the reader's own cancel passes by itself")
        -- the question before it, cancelled: nothing is sent
        cfg.features.nearby_text_sharing = "ask"
        cfg.features._selection_context_window = { before = "The ferry left. ", after = " lay behind them." }
        answer = { text = "never asked for" }
        rec.stack, rec.shown = {}, {}
        win.on_regenerate()
        rec:tap("Cancel")
        TestRunner:assertEqual(rec:top() and rec:top().title, win.title, "Cancel: its window")
        TestRunner:assertEqual(rec:top() and rec:top().text, win.text)
        TestRunner:assertTrue(cfg.features._selection_context_window == nil, "what was put on the config for the run is gone")
        cfg.features.nearby_text_sharing = nil
    end
    TestRunner:assertEqual(kept(), "The east bank, newly told.", "the saved one stays")
end)

-- ── a summary on the way to a run ───────────────────────────────────────────

print("")
print("  [the summary a run waits for]")

local ContextExtractor = require("koassistant.request.context_extractor")
local saved_extract = ContextExtractor.extractForAction
ContextExtractor.extractForAction = function()
    return { full_document = "The ferry crossed at dusk.", book_text = "The ferry crossed at dusk." }
end
local PART = { label = "Part 1", cache_key = "section:summary:Part 1", start_page = 1, end_page = 9, page_summary = "pp 1" }

--- The summary of a book or a part of it: what the run that waits is told
--- (true: it goes out), and what the reader reads
local function summary(text, err, part)
    ActionCache.clearSummaryCache(DOC)
    ActionCache.clear(DOC, PART.cache_key)
    ActionCache.clear(DOC, "summarize_full_document")
    answer = { text = text, err = err }
    rec.stack, rec.shown = {}, {}
    local c = config()
    c.features.enable_book_text_extraction = true
    c.features._section_scope = part and PART or nil
    local told
    local UIManager = require("ui/uimanager")
    local schedule, later = UIManager.scheduleIn, {}
    UIManager.scheduleIn = function(_self, _seconds, fn) later[#later + 1] = fn end
    Dialogs.generateSummaryCache(ui, c, nil, { title = "Two Banks", author = "", file = DOC },
        function(ok) told = ok end, part and PART or nil)
    for i = 1, #later do later[i]() end  -- (the run goes on a moment later)
    UIManager.scheduleIn = schedule
    local entry = part and ActionCache.get(DOC, PART.cache_key) or ActionCache.getSummaryCache(DOC)
    return told, said(), entry and entry.result
end

TestRunner:test("cut off, there is none: the run does not go out, and the message says why", function()
    for _idx, part in ipairs({ false, true }) do
        local HEAD = part and "Section summary generation failed.\n\n" or "Summary generation failed.\n\n"
        for _k, cut in ipairs(CUTS) do
            local told, message, saved_now = summary("The ferry cro" .. cut[1], nil, part)
            TestRunner:assertEqual(saved_now, nil, "nothing is saved: " .. cut[2])
            TestRunner:assertEqual(told, false, "the run that waits: " .. cut[2])
            TestRunner:assertEqual(message, HEAD .. "Nothing was saved: " .. cut[2] .. ".")
        end
        local told, message = summary(nil, "HTTP 529: Overloaded", part)
        TestRunner:assertEqual(told, false)
        TestRunner:assertEqual(message, HEAD .. "HTTP 529: Overloaded", "a request that failed says why too")
        told, message = summary(nil, "Request cancelled by user.", part)
        TestRunner:assertEqual(told, false)
        TestRunner:assertTrue(message == nil or message:find("generation failed", 1, true) == nil,
            "a reader who stopped it is told nothing: " .. tostring(message))
        local saved_now
        told, message, saved_now = summary("The ferry crossed, and nobody spoke.", nil, part)
        TestRunner:assertEqual(saved_now, "The ferry crossed, and nobody spoke.", "a whole one is saved")
        TestRunner:assertEqual(told, true, "and the run goes on: " .. tostring(message))
        TestRunner:assertTrue(whole_only, "its request says that half of it is of no use: Stop cancels it")
    end
    TestRunner:assertEqual(Actions.getById("summarize_full_document").whole_answer, nil,
        "a summary the reader asked for itself is theirs to stop and read")
end)

ContextExtractor.extractForAction = saved_extract
BTR.queryWith = saved_query
ChatGPTViewer.new = real_viewer_new
rec:restore()
_G.G_reader_settings = saved_reader_settings
for name in pairs(package.loaded) do
    if name:match("^koassistant%.") then package.loaded[name] = nil end
end
for name, mod in pairs(loaded_before) do package.loaded[name] = mod end
for i = #stood_in, 1, -1 do package.loaded[stood_in[i].name] = stood_in[i].value end
os.execute(string.format("rm -rf %q", TMP_ROOT))

TestRunner:summary()
return TestRunner.failed == 0
