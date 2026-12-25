--[[
Why no X-Ray came (B020, step 5 of X-Ray on a PDF): a text that holds none, a text the AI made
nothing of, an answer that is none, a step one of the reader's limits would cut.

- the words themselves (koassistant/xray/xray_rows.lua), in a PDF and in a flowing book
- a build that stops (main.lua): the reason with what works, and for a limit its door; the
  notice stays under the settings, so that Resume is the next tap
- an update the reader started behind the page: it said nothing where nothing was sent
- the sentence about the limit, from the step that stops to the notice

The question in the window, the refused answer and a section's X-Ray that must not be replaced
are the real dialogs' (tests/scenarios/s56_no_xray_words.lua).

Run: lua tests/unit/test_no_xray_words.lua  (or lua tests/run_tests.lua --unit)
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
    return plugin_dir
end
local PLUGIN_DIR = setupPaths()
require("mock_koreader")

-- (one Lua process runs every test file: this one loads its own copies of the plugin's
-- modules, and puts the earlier ones back at its end)
local loaded_before = {}
for name, mod in pairs(package.loaded) do
    if name:match("^koassistant%.") then loaded_before[name] = mod end
end
for name in pairs(loaded_before) do package.loaded[name] = nil end

-- (the page's window draws on a screen the stand-ins do not have; the words need its name alone)
local TOOL = "Select from Page"
package.loaded["koassistant.ui.page_picker"] = { NAME = TOOL }
-- (KOReader's own way to write a number, which not every file's stand-in for `util` has)
local util = require("util")
local size_before = rawget(util, "getFormattedSize")
util.getFormattedSize = function(n) return tostring(n) end

local rec = require("ui_recorder").install()
local TestRunner = require("test_runner"):new()

local XrayRows = require("koassistant.xray.xray_rows")
local XrayAuto = require("koassistant.xray.xray_auto")
local Actions = require("koassistant.prompts.actions")
local function source(rel)
    local f = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local s = f:read("*a")
    f:close()
    return s
end

local PDF = { document = { file = "/b/paper.pdf", info = { has_pages = true } } }
local BOOK = { document = { file = "/b/novel.epub", info = {} } }

local function has(text, part, what)
    TestRunner:assertTrue(type(text) == "string" and text:find(part, 1, true) ~= nil,
        (what or part) .. " in: " .. tostring(text))
end
local function hasNot(text, part, what)
    TestRunner:assertTrue(type(text) == "string" and text:find(part, 1, true) == nil,
        (what or part) .. " must not be in: " .. tostring(text))
end

print("")
print(string.rep("=", 50))
print("  Why no X-Ray came: the words, and where they stand")
print(string.rep("=", 50))

TestRunner:test("a PDF's words name the two ways its text can be missing, and what works", function()
    local none = XrayRows.noTextWords("no_text", PDF)
    has(none, "No readable text was found in these pages."); has(none, "scans"); has(none, "damaged even though its pages look fine")
    has(none, "What works: an EPUB of the book, or a file with good text."); has(none, TOOL)
    local nothing = XrayRows.noTextWords("nothing_built", PDF)
    has(nothing, "The AI found nothing in this text to make an X-Ray from."); has(nothing, "too little of it"); has(nothing, TOOL)
    hasNot(nothing, "scan")
end)

TestRunner:test("a flowing book has no such text: its words say no more than is true of it", function()
    for _i, kind in ipairs({ "no_text", "nothing_built" }) do
        for _j, ui in ipairs({ BOOK, {} }) do
            local words = XrayRows.noTextWords(kind, ui)
            hasNot(words, "damaged"); hasNot(words, "EPUB"); hasNot(words, TOOL)
        end
        hasNot(XrayRows.noTextWords(kind, nil), "damaged")
    end
    has(XrayRows.noTextWords("no_text", BOOK), "There is no text in this part of the book.")
    has(XrayRows.noTextWords("nothing_built", BOOK), "too little of it (a title page, a table of contents).")
end)

TestRunner:test("the AI's refusal is said in our words, its own come along where they are its own", function()
    local standard = '"error": "' .. Actions.XRAY_REFUSAL .. ', so no X-Ray can be built from it."'
    has(Actions.book.xray.prompt, standard, "the sentence the prompt gives it")
    local words = XrayRows.refusedWords(Actions.XRAY_REFUSAL .. ", so no X-Ray can be built from it.", PDF)
    TestRunner:assertEqual(words, "No X-Ray was made.\n\n" .. XrayRows.noTextWords("nothing_built", PDF))
    words = XrayRows.refusedWords("  I do not know this work.\n", BOOK, true)
    TestRunner:assertEqual(words, "The X-Ray was not updated.\n\n" .. XrayRows.noTextWords("nothing_built", BOOK)
        .. "\n\nIn the AI's own words: I do not know this work.")
    for _i, said in ipairs({ "", " ", true, { "x" } }) do
        TestRunner:assertEqual(XrayRows.refusedWords(said, BOOK), "No X-Ray was made.\n\n" .. XrayRows.noTextWords("nothing_built", BOOK))
    end
    TestRunner:assertEqual(XrayRows.refusedWords(nil, BOOK), XrayRows.refusedWords("", BOOK))
end)

TestRunner:test("an answer that is no X-Ray says which", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    TestRunner:assertEqual(XrayRows.notAnXray(nil), "the response was not valid X-Ray data")
    has(XrayRows.notAnXray(XrayParser.parse('{"type": "fiction", "current_state": {"summary": "It rains."}}')), "no characters or other entries")
    TestRunner:assertEqual(XrayRows.notAnXray(XrayParser.parse('{"type": "fiction", "characters": [{"name": "Tobin", "description": "A boatwright."}]}')), nil)
end)

-- main.lua's own functions, on a reader's plugin
local main_src = source("main.lua")
local function cut(name)
    local s = assert(main_src:find("\nfunction AskGPT:" .. name .. "(", 1, true), "main.lua has no AskGPT:" .. name)
    local e = assert(main_src:find("\nend\n", s, true))
    return main_src:sub(s + 1, e + 4)
end
local AskGPT = assert(load(table.concat({
    "local UIManager, InfoMessage, ButtonDialog, _, T = ...",
    "local AskGPT = {}",
    cut("_xrayStopText"), cut("_xrayStopDetails"), cut("_sayXrayNotUpdated"), cut("_showXrayLadderStop"), cut("_xrayStopReasonLabel"),
    "return AskGPT",
}, "\n"), "=main.lua (cut)"))(require("ui/uimanager"), require("ui/widget/infomessage"), require("ui/widget/buttondialog"),
    require("koassistant.core.gettext"), require("ffi/util").template)
local function plugin(ui)
    local p = { ui = ui, log = {} }
    function p:onKOAssistantSettings(id) p.log[#p.log + 1] = "settings " .. tostring(id) end
    function p:_startXrayLadderBuild(opts) p.log[#p.log + 1] = "build " .. tostring(opts.goal or opts.target or "to the end") end
    return setmetatable(p, { __index = AskGPT })
end

-- The step's own sentence, as the two aborts of dialogs.lua make it
local PREFIX = assert(source("koassistant/ui/dialogs.lua"):match('on_complete%(nil, "(background: over the limit: )"'),
    "the abort of a step over the limit")
local CUT = "Only part of the text would be sent: from 41% to 80% of this document. The rest is over your limit: Max Pages (250)."
do
    local cutWords = require("koassistant.request.context_extractor").cutWords
    TestRunner:test("the sentence about the limit is the one the question in the window has", function()
        has(cutWords(41, 80, { pages = 250 }), "from 41% to 80%"); has(cutWords(41, 80, { pages = 250 }), "Max Pages (")
        local kind, transient = XrayAuto.classifyStopReason(PREFIX .. cutWords(1, 9, { chars = 1000 }))
        TestRunner:assertEqual(kind .. " " .. tostring(transient), "over_limit false")
    end)
end

TestRunner:test("a stop says why, and what works, under its one line", function()
    local p = plugin(PDF)
    local function said(kind, err, single) return p:_xrayStopText({ single_step = single, idx = 2, total = 7 }, kind, err) end
    TestRunner:assertEqual(said("no_text"), "Checkpoint build stopped at 2 of 7.\n\n" .. XrayRows.noTextWords("no_text", PDF))
    TestRunner:assertEqual(said("nothing_built", nil, true), "The X-Ray was not generated.\n\n" .. XrayRows.noTextWords("nothing_built", PDF))
    TestRunner:assertEqual(said("over_limit", PREFIX .. CUT), "Checkpoint build stopped at 2 of 7.\n\n" .. CUT)
    TestRunner:assertEqual(said("timeout"), "Checkpoint build stopped at 2 of 7 (request timed out).", "every other stop as it was")
    TestRunner:assertEqual(said("other", "odd"), "Checkpoint build stopped at 2 of 7.")
    -- the rows of the popup have a clause for each
    for kind, clause in pairs({ no_text = "no readable text in this part", over_limit = "over your text limit" }) do
        TestRunner:assertEqual(p:_xrayStopReasonLabel(kind), clause)
    end
end)

TestRunner:test("stopped at a limit: its door is on the notice, and Resume waits under the settings", function()
    local p = plugin(PDF)
    XrayAuto.beginLadderBuild(PDF.document.file, { 0.4, 0.8 })
    local build = XrayAuto.ladderBuild()
    XrayAuto.endLadderBuild()
    XrayAuto.recordLadderStop(PDF.document.file, { step = 2, total = 2, kind = "over_limit" }, build)
    p:_showXrayLadderStop(PDF.document.file, "It stopped.")
    TestRunner:assertEqual(table.concat(rec:texts(), " | "), "Change the limit… | Close | Resume")
    rec:tap("Change the limit…")
    TestRunner:assertEqual(#rec.stack, 1, "the notice stays")
    rec:tap("Resume")
    TestRunner:assertEqual(#rec.stack, 0)
    TestRunner:assertEqual(table.concat(p.log, ", "), "settings text_extraction, build 0.8")
    -- any other stop has the two buttons it had, and a text that gives nothing no Resume
    for kind, buttons in pairs({ network = "Close | Resume", no_text = "Close", nothing_built = "Close" }) do
        XrayAuto.recordLadderStop(PDF.document.file, { step = 2, total = 2, kind = kind }, build)
        p:_showXrayLadderStop(PDF.document.file, "It stopped.")
        TestRunner:assertEqual(table.concat(rec:texts(), " | "), buttons, kind)
        rec:tap("Close")
    end
    XrayAuto.beginLadderBuild(PDF.document.file, { 1 })
    XrayAuto.endLadderBuild()
end)

TestRunner:test("an update behind the page that sent nothing says why, the reader asked for it", function()
    local p = plugin(PDF)
    p:_sayXrayNotUpdated("no_text", "background: no book text")
    TestRunner:assertEqual(rec:top().text, "The X-Ray was not updated.\n\n" .. XrayRows.noTextWords("no_text", PDF))
    TestRunner:assertEqual(rec:top().timeout, nil, "it stays until a tap")
    p:_sayXrayNotUpdated("over_limit", PREFIX .. CUT)
    TestRunner:assertEqual(rec:top().text, "The X-Ray was not updated.\n\n" .. CUT)
    rec:tap("Change the limit…")
    TestRunner:assertEqual(p.log[1], "settings text_extraction")
    p:_sayXrayNotUpdated("aborted", "background: incremental update not applicable")
    TestRunner:assertEqual(rec:top().text, "The X-Ray was not updated (nothing was sent).")
    -- and that is what the run's end calls, for every abort before the send
    has(main_src, 'if msg:find("^background:") then')
    has(main_src, "self_ref:_sayXrayNotUpdated(XrayAuto.classifyStopReason(msg), msg)")
end)

rec:restore()
util.getFormattedSize = size_before
for name in pairs(package.loaded) do
    if name:match("^koassistant%.") then package.loaded[name] = nil end
end
for name, mod in pairs(loaded_before) do package.loaded[name] = mod end

return TestRunner:summary()
