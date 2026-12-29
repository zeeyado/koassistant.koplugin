-- What a reader sees of a story guide (koassistant/xray/story_guide_ui.lua, B840): the words of
-- the import's message and refusals, the row that starts an import, the message's buttons and
-- what each does, and the menu of a book that shows a guide.
--
-- The dialogs are the plugin's real code driven through tests/lib/ui_recorder.lua; the book is
-- the fixture's invented text behind a stand-in document; the book's page-by-page read is run
-- in place (the real flow runs it off the screen's thread: tests/scenarios/s18_story_guide.lua).
--
-- Run: lua tests/unit/test_story_guide_ui.lua  (or lua tests/run_tests.lua --unit)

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

local ROOT = "/tmp/koassistant_story_guide_ui_test_" .. tostring(os.time()) .. "_" .. tostring(math.random(100000))
local SIDECAR = ROOT .. "/book.sdr"
local BOOK = ROOT .. "/book.epub"
os.execute(string.format("mkdir -p %q", SIDECAR))

-- everything replaced here is put back at the end, and a module of the plugin first loaded
-- below is unloaded again (the suite runs every file in one process)
local REPLACED = { "docsettings", "util", "device", "ui/trapper",
    "koassistant.artifacts.action_cache", "koassistant.xray.story_guide_import", "koassistant.xray.story_guide_ui" }
local before = {}
for _i, name in ipairs(REPLACED) do before[name] = package.loaded[name] end
local settings_before = _G.G_reader_settings
local loaded_before = {}
for name in pairs(package.loaded) do loaded_before[name] = true end

_G.G_reader_settings = {
    readSetting = function(_self, key, default)
        if key == "document_metadata_folder" then return "doc" end
        return default
    end,
    saveSetting = function() end,
    isTrue = function() return false end,
    nilOrTrue = function() return true end,
    flush = function() end,
}
package.loaded["docsettings"] = {
    getSidecarDir = function() return SIDECAR end,
    isHashLocationEnabled = function() return false end,
}
package.loaded["util"] = { makePath = function(dir) os.execute(string.format("mkdir -p %q", dir)) end }
package.loaded["device"] = { screen = { getWidth = function() return 600 end, getHeight = function() return 800 end } }
package.loaded["ui/trapper"] = nil
package.loaded["koassistant.artifacts.action_cache"] = nil
package.loaded["koassistant.xray.story_guide_import"] = nil
package.loaded["koassistant.xray.story_guide_ui"] = nil

local TestRunner = require("test_runner"):new()
local Recorder = require("ui_recorder")
local StoryGuide = require("koassistant.xray.story_guide")
local ActionCache = require("koassistant.artifacts.action_cache")
local Import = require("koassistant.xray.story_guide_import")
local UI = require("koassistant.xray.story_guide_ui")
local Doc = require("paged_text_doc")

local function readFile(name)
    local f = assert(io.open(plugin_dir .. "/tests/fixtures/story_guide/" .. name, "rb"))
    local content = f:read("*a")
    f:close()
    return content
end
local function writeFile(path, content)
    local f = assert(io.open(path, "wb"))
    f:write(content)
    f:close()
end

local PARTS = {}
for line in readFile("book.txt"):gmatch("[^\n]*\n") do
    if line:sub(1, 3) == "## " then PARTS[#PARTS + 1] = "" end
    PARTS[#PARTS] = PARTS[#PARTS] .. line
end
local TEXT = table.concat(PARTS)
local GUIDE_BYTES = readFile("guide.json")
local GUIDE_PATH = ROOT .. "/the-guide.storyguide"
writeFile(GUIDE_PATH, GUIDE_BYTES)
local function partStart(n)
    local bytes = 0
    for i = 1, n - 1 do bytes = bytes + #PARTS[i] end
    return bytes
end
local CUTS = Doc.cuts(TEXT, { 0, partStart(2), partStart(3), partStart(4), partStart(5) }, 150)
local function pageOfPart(n)
    for page, bytes in ipairs(CUTS) do
        if bytes == partStart(n) then return page end
    end
end

local stores = {}
Import._settings = function(file)
    local store = stores[file]
    if not store then
        store = { data = {} }
        function store:readSetting(key) return self.data[key] end
        function store:saveSetting(key, value) self.data[key] = value end
        function store:delSetting(key) self.data[key] = nil end
        stores[file] = store
    end
    return store
end
-- the book's page-by-page read, in place
UI._lineUp = function(document, guide)
    local read, why = Import.readBook(document, guide)
    return read, why
end

local function reader(page, opts)
    opts = opts or {}
    local doc = Doc.new(opts.text or TEXT, opts.cuts or CUTS, { file = BOOK, paged = opts.paged })
    doc.page = page or 1
    local plugin = {
        posture = opts.posture or "track",
        opened = 0,
        ui = { document = doc, doc_settings = { readSetting = function() return nil end },
            doc_props = { title = opts.book_title or "The Lantern at Oslet" } },
        settings = { readSetting = function(_self, key)
            if key == "features" then return opts.features or { story_guide_import = true } end
        end },
    }
    function plugin.ui:getCurrentPage() return doc.page end
    function plugin:_xrayPosture() return self.posture end
    function plugin:_refreshXrayAutoState() end
    function plugin:_showLiveXray(file) self.opened = self.opened + 1; self.opened_file = file end
    return plugin, doc
end

local function fresh()
    ActionCache.deleteXray(BOOK)
    stores[BOOK] = nil
    os.remove(SIDECAR .. "/" .. Import.GUIDE_FILE)
    Import._forget()
end

local function plain(text)
    return not text:find("\226\128\148", 1, true) -- no em dash
end

-- ------------------------------------------------------------------ the words

TestRunner:test("refusals say what is wrong with the file, each in a sentence", function()
    local seen = {}
    for _i, why in ipairs({ "damaged", "newer", "too_large", "no_zlib", "own", "write", "not_a_guide", "unreadable" }) do
        local text = UI.refusal(why)
        TestRunner:assertTrue(type(text) == "string" and #text > 15 and text:sub(-1) == ".", "a sentence for " .. why)
        TestRunner:assertTrue(plain(text), "plain punctuation: " .. why)
        seen[text] = true
    end
    TestRunner:assertEqual(UI.refusal("not_a_guide"), UI.refusal("unreadable"), "a file that is no guide, however it fails")
    TestRunner:assertTrue(UI.refusal("damaged") ~= UI.refusal("newer"), "a damaged file and a newer one are told apart")
end)

TestRunner:test("the message: whose guide, what it holds, how it fits, what that means for spoilers", function()
    local d = { title = "The Lantern at Oslet", authors = { "A. Fixture" }, people = 233, places = 0, terms = 0,
        summaries = 34, named = 777 }
    local text, case = UI.fitText({ described = d, fit = "fits", book_title = "The Lantern at Oslet", protected = true })
    TestRunner:assertEqual(case, "follow", "a guide that fits follows the reader")
    TestRunner:assertTrue(text:find('A story guide for "The Lantern at Oslet" by A. Fixture.', 1, true) ~= nil, "whose guide")
    TestRunner:assertTrue(text:find("Your book is", 1, true) == nil, "the same title is not said twice")
    TestRunner:assertTrue(text:find("It describes 233 people and has 34 chapter summaries.", 1, true) ~= nil, "what it holds")
    TestRunner:assertTrue(text:find("544 names it only lists", 1, true) ~= nil, "what is left out, counted")
    TestRunner:assertTrue(text:find("It fits your copy. You will see what it says up to the last chapter you finished.", 1, true) ~= nil,
        "the fit and what the reader will see")
    TestRunner:assertTrue(plain(text) and #text < 420, "short and plain (" .. #text .. " characters)")

    local off, off_case = UI.fitText({ described = d, fit = "fits", book_title = "The Lantern at Oslet", protected = false })
    TestRunner:assertEqual(off_case, "whole", "with protection off a guide that fits is shown whole: a case of its own")
    TestRunner:assertTrue(off:find("\n\nSpoiler protection is off for this book, so the whole guide is shown at once, spoilers included.", 1, true) ~= nil,
        "said in a paragraph of its own")
    TestRunner:assertTrue(off:find("Turn protection on (in the guide's menu) and it follows your reading.", 1, true) ~= nil,
        "with the way to have it follow")
    TestRunner:assertTrue(off:find("up to the last chapter you finished", 1, true) == nil, "and no promise that it follows")
    TestRunner:assertTrue(plain(off) and #off < 520, "short and plain (" .. #off .. " characters)")

    local partly = UI.fitText({ described = d, fit = "partly", book_title = "Another Title", protected = true })
    TestRunner:assertTrue(partly:find('Your book is "Another Title".', 1, true) ~= nil, "another title is named")
    TestRunner:assertTrue(partly:find("a line may show a little early or late", 1, true) ~= nil, "what cannot be promised")
end)

TestRunner:test("the message for a text that cannot be lined up names the two choices by what they do", function()
    local d = { title = "The Lantern at Oslet", authors = {}, people = 3, places = 2, terms = 2, summaries = 5, named = 8 }
    local text, case = UI.fitText({ described = d, fit = "apart", protected = true })
    TestRunner:assertEqual(case, "choose", "the reader chooses")
    TestRunner:assertTrue(text:find("made from a different text than your copy", 1, true) ~= nil, "why")
    TestRunner:assertTrue(text:find("Follow my position roughly: by how far you are in the book, one chapter behind. A line may still show early.", 1, true) ~= nil,
        "the first choice, with what it cannot promise")
    TestRunner:assertTrue(text:find("Show everything: the whole guide at once, spoilers included.", 1, true) ~= nil, "the second")
    TestRunner:assertTrue(text:find("It also describes 4 places and things.", 1, true) ~= nil, "a guide that describes places says so")
    TestRunner:assertTrue(text:find("1 names it only lists", 1, true) ~= nil, "and the one bare name")
    local paged = UI.fitText({ described = d, fit = "paged", protected = true })
    TestRunner:assertTrue(paged:find("This book has fixed pages", 1, true) ~= nil, "a PDF's own reason")
    TestRunner:assertTrue(plain(text) and #text < 620, "within the budget (" .. #text .. ")")
end)

TestRunner:test("the protection row names the state in effect and its cause", function()
    TestRunner:assertEqual(UI.protectionLabel({ protected = true, reason = "global" }), "Spoiler protection: On ▾", "on")
    TestRunner:assertEqual(UI.protectionLabel({ protected = false, reason = "book" }), "Spoiler protection: Off ▾", "off")
    TestRunner:assertEqual(UI.protectionLabel({ protected = false, reason = "type", type = "manual" }),
        "Spoiler protection: Off (Type: Manual) ▾", "off because of what the text is, whatever the switch says")
    TestRunner:assertEqual(UI.protectionLabel({ protected = false, reason = "finished" }),
        "Spoiler protection: Off (book finished) ▾", "off because the book is finished")
    TestRunner:assertEqual(UI.protectionLabel({ protected = false, reason = "global", hold = true }),
        "Spoiler protection: Off (X-Ray updates follow your position) ▾", "off, and the book's X-Ray held at the position all the same")
end)

TestRunner:test("the title and the status line say what is shown", function()
    local record = { chapters = { { title = "One" }, { title = "" }, { title = "Three" } }, shown = 2, mode = "follow" }
    TestRunner:assertEqual(UI.titleFor(record), "Story guide (2 of 3 chapters)", "how far")
    TestRunner:assertEqual(UI.statusLine(record), "Showing what it says through chapter 2.", "a chapter without a title is numbered")
    record.shown = 0
    TestRunner:assertEqual(UI.statusLine(record), 'Nothing to show yet: its first lines come at the end of "One".', "the empty start")
    record.shown, record.by_posture = "all", true
    TestRunner:assertEqual(UI.titleFor(record), "Story guide (everything)", "everything")
    TestRunner:assertEqual(UI.statusLine(record), "Showing everything: spoiler protection is off for this book.", "and why")
    record.shown, record.by_posture, record.mode = 1, nil, "rough"
    TestRunner:assertTrue(UI.statusLine(record):find("roughly, one chapter behind", 1, true) ~= nil, "a rough follow says so")
end)

-- ------------------------------------------------------------------ the row and the flow

TestRunner:test("the import row: only once turned on, for the open book without an X-Ray of its own, nowhere else", function()
    fresh()
    TestRunner:assertEqual(UI.importRow(reader(1, { features = {} }), BOOK, function() end), nil,
        "off as shipped (BookOrbit stopped sharing guide files): no row")
    TestRunner:assertEqual(UI.importRow(reader(1, { features = { story_guide_import = false } }), BOOK, function() end), nil,
        "turned off: no row")
    local schema_row = require("koassistant.ui.settings_schema"):getItemById("story_guide_import")
    TestRunner:assertTrue(schema_row and schema_row.type == "toggle" and schema_row.default == false
        and schema_row.path == "features.story_guide_import", "the switch is a row of the Settings, off by default")
    local plugin = reader(1)
    local row = UI.importRow(plugin, BOOK, function() end)
    TestRunner:assertEqual(row and row[1].text, "Import a story guide…", "the row, once turned on")
    TestRunner:assertEqual(UI.importRow(plugin, ROOT .. "/another.epub", function() end), nil, "not for a book that is not open")
    TestRunner:assertEqual(UI.importRow({ ui = {} }, BOOK, function() end), nil, "not with no book open")
    ActionCache.setXrayCache(BOOK, '{"type":"fiction","characters":[{"name":"Own Entry","description":"Mine."}]}', 0.4,
        { model = "some-model", used_book_text = true })
    TestRunner:assertEqual(UI.importRow(plugin, BOOK, function() end), nil, "not for a book with an X-Ray of its own")
    ActionCache.deleteXray(BOOK)
end)

TestRunner:test("a guide that fits: one message, Show story guide keeps it and opens it; Cancel keeps nothing", function()
    fresh()
    local ui = Recorder.install()
    local ok, err = pcall(function()
        local plugin = reader(pageOfPart(3))
        TestRunner:assertTrue(UI.check(plugin, BOOK, GUIDE_PATH), "the file is taken")
        local message = ui:top()
        TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Cancel | Show story guide", "its two buttons")
        TestRunner:assertTrue(message.title:find("It fits your copy.", 1, true) ~= nil, "the fit is said")
        TestRunner:assertFalse(Import.inUse(BOOK), "nothing is kept before the reader's tap")
        ui:tap("Cancel")
        TestRunner:assertFalse(Import.inUse(BOOK), "Cancel keeps nothing")
        TestRunner:assertEqual(ActionCache.getXrayCache(BOOK), nil, "and writes nothing")

        UI.check(plugin, BOOK, GUIDE_PATH)
        ui:tap("Show story guide")
        local record = Import.record(BOOK)
        TestRunner:assertEqual(record and record.mode, "follow", "kept, following the reader")
        TestRunner:assertEqual(record.shown, 1, "at the reader's chapter")
        TestRunner:assertEqual(record.source, "the-guide.storyguide", "the picked file's name, without its folder")
        TestRunner:assertEqual(plugin.opened, 1, "and the guide is opened")
        TestRunner:assertTrue(ActionCache.isStoryGuide(ActionCache.getXrayCache(BOOK)), "as the book's X-Ray")
    end)
    ui:restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("a guide that fits, with spoiler protection off for the book: the message and its button say the whole guide", function()
    fresh()
    local ui = Recorder.install()
    local ok, err = pcall(function()
        local plugin = reader(pageOfPart(3), { posture = "full" })
        TestRunner:assertTrue(UI.check(plugin, BOOK, GUIDE_PATH), "the file is taken")
        TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Cancel | Show the whole guide", "the button says what it shows")
        TestRunner:assertTrue(ui:top().title:find("the whole guide is shown at once, spoilers included", 1, true) ~= nil,
            "and so does the message")
        ui:tap("Show the whole guide")
        local record = Import.record(BOOK)
        TestRunner:assertEqual(record and record.mode, "follow", "kept as a guide that follows its book's settings")
        TestRunner:assertEqual(record.shown, "all", "showing everything now")
        TestRunner:assertEqual(UI.titleFor(record), "Story guide (everything)", "titled so")
        TestRunner:assertEqual(UI.statusLine(record), "Showing everything: spoiler protection is off for this book.", "with the reason")
    end)
    ui:restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("a text that does not line up: the reader chooses, and each choice is kept as chosen", function()
    local other = ("Nothing of that book stands in this copy, word for word. "):rep(40)
    local cuts = Doc.cuts(other, { 0 }, 200)
    for _i, choice in ipairs({ { "Follow my position roughly", "rough" }, { "Show everything", "all" } }) do
        fresh()
        local ui = Recorder.install()
        local ok, err = pcall(function()
            local plugin = reader(3, { text = other, cuts = cuts, book_title = "Some Other Book" })
            UI.check(plugin, BOOK, GUIDE_PATH)
            TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Follow my position roughly | Show everything | Cancel",
                "three buttons")
            TestRunner:assertTrue(ui:top().title:find('Your book is "Some Other Book".', 1, true) ~= nil, "the other title is named")
            ui:tap(choice[1])
            TestRunner:assertEqual(Import.record(BOOK).mode, choice[2], choice[1])
            TestRunner:assertEqual(plugin.opened, 1, "and opened")
        end)
        ui:restore()
        if not ok then error(err, 0) end
    end
    TestRunner:assertEqual(Import.record(BOOK).shown, "all", "everything is everything")
end)

TestRunner:test("a file that is no guide, a damaged one, a book with an X-Ray of its own: said, and nothing kept", function()
    fresh()
    local ui = Recorder.install()
    local ok, err = pcall(function()
        local plugin = reader(1)
        local other = ROOT .. "/settings.storyguide"
        writeFile(other, '{"format": "something-else", "version": 1}')
        TestRunner:assertFalse(UI.check(plugin, BOOK, other), "another kind of file is not taken")
        TestRunner:assertEqual(ui:top().text, "This file is not a story guide.", "and said to be no guide")
        local junk = ROOT .. "/cut.storyguide"
        writeFile(junk, GUIDE_BYTES:sub(1, 300))
        TestRunner:assertFalse(UI.check(plugin, BOOK, junk), "a file cut short is not taken")
        TestRunner:assertEqual(ui:top().text, UI.refusal("damaged"), "and said to be damaged")
        local newer = ROOT .. "/newer.storyguide"
        writeFile(newer, (GUIDE_BYTES:gsub('"minReader": 1', '"minReader": 99', 1)))
        UI.check(plugin, BOOK, newer)
        TestRunner:assertEqual(ui:top().text, UI.refusal("newer"), "a newer file says to update")
        TestRunner:assertFalse(Import.inUse(BOOK), "nothing is kept")
        ActionCache.setXrayCache(BOOK, '{"type":"fiction","characters":[{"name":"Own Entry","description":"Mine."}]}', 0.4,
            { model = "some-model", used_book_text = true })
        UI.check(plugin, BOOK, GUIDE_PATH)
        TestRunner:assertEqual(ui:top().text, UI.refusal("own"), "a book with its own X-Ray says why")
        ActionCache.deleteXray(BOOK)
    end)
    ui:restore()
    if not ok then error(err, 0) end
end)

-- ------------------------------------------------------------------ a book that shows a guide

TestRunner:test("the menu of a book that shows a guide: open it, bring it to the page, what it is, remove it", function()
    fresh()
    local ui = Recorder.install()
    local ok, err = pcall(function()
        local plugin, doc = reader(pageOfPart(3))
        UI.check(plugin, BOOK, GUIDE_PATH)
        ui:tap("Show story guide")
        plugin.opened = 0

        UI.menu(plugin, BOOK)
        TestRunner:assertEqual(table.concat(ui:texts(), " | "),
            "Open story guide | Spoiler protection: On ▾ | About this story guide | Remove story guide… | Close",
            "on the page of what is shown: open, the setting that decides what is shown, about, remove")
        TestRunner:assertTrue(ui:top().title:find('Showing what it says through "One: The Pilot".', 1, true) ~= nil,
            "the title says what is shown")

        -- the protection row opens the setting's own list for this book; a pick there shows in
        -- the menu that comes back, with no page turned (the list itself is stood in for)
        local BookSettings = require("koassistant.books.book_settings")
        local real_picker, asked = BookSettings.showSpoilerFree, nil
        BookSettings.showSpoilerFree = function(o) asked = o end
        local ok_rows, rows_err = pcall(function()
            ui:tap("Spoiler protection: On ▾")
            TestRunner:assertTrue(asked and asked.plugin == plugin and asked.target_override == "book",
                "the Spoiler Protection list, on this book")
            plugin.posture = "full" -- Off picked there
            asked.on_close()
            TestRunner:assertEqual(Import.record(BOOK).shown, "all", "the whole guide, at once")
            TestRunner:assertTrue(ui:top().title:find("Showing everything: spoiler protection is off for this book.", 1, true) ~= nil,
                "the menu is back and says so")
            TestRunner:assertTrue(ui:has("Spoiler protection: Off ▾"), "and the row names the new state")
            TestRunner:assertFalse(ui:has('Show it up to my position (through "One: The Pilot")'), "nothing to bring to the page while everything is shown")
            ui:tap("Spoiler protection: Off ▾")
            plugin.posture = "track" -- and On again
            asked.on_close()
            TestRunner:assertEqual(Import.record(BOOK).shown, 1, "back at the reader's place")
            TestRunner:assertTrue(ui:top().title:find('Showing what it says through "One: The Pilot".', 1, true) ~= nil,
                "which the menu says")
        end)
        BookSettings.showSpoilerFree = real_picker
        if not ok_rows then error(rows_err, 0) end

        -- a setting changed on another screen, no page turned: the menu itself brings the guide along
        plugin.posture = "full"
        UI.menu(plugin, BOOK)
        TestRunner:assertTrue(ui:top().title:find("Showing everything", 1, true) ~= nil, "opened after the change, it shows what holds now")
        plugin.posture = "track"
        UI.menu(plugin, BOOK)
        TestRunner:assertEqual(Import.record(BOOK).shown, 1, "and back")
        plugin.opened = 0
        ui:tap("About this story guide")
        local about = ui:top().text
        TestRunner:assertTrue(about:find('Story guide for "The Lantern at Oslet" by A. Fixture.', 1, true) ~= nil, "whose")
        TestRunner:assertTrue(about:find("Imported from the-guide.storyguide", 1, true) ~= nil, "from which file")
        TestRunner:assertTrue(about:find("It fits your copy.", 1, true) ~= nil, "how it fits")
        TestRunner:assertTrue(about:find("Nothing in it was written by your AI provider", 1, true) ~= nil, "and that it is no AI request")

        -- the reader is three chapters on (a jump): the menu offers to bring the guide along
        doc.page = #CUTS
        UI.menu(plugin, BOOK)
        TestRunner:assertTrue(ui:has('Show it up to my position (through "Three: The Ferryman")'), "the row names the chapter")
        ui:tap('Show it up to my position (through "Three: The Ferryman")')
        TestRunner:assertEqual(Import.record(BOOK).shown, 3, "shown up to the page")
        TestRunner:assertEqual(plugin.opened, 1, "and opened there")
        -- and back
        doc.page = pageOfPart(3)
        UI.menu(plugin, BOOK)
        TestRunner:assertTrue(ui:has('Show it only up to my position (through "One: The Pilot")'), "going back is worded as less")

        ui:tap("Remove story guide…")
        TestRunner:assertTrue(ui:top().text:find("Nothing you made is deleted", 1, true) ~= nil, "Remove asks first, and says what stays")
        ui:tap("Cancel")
        TestRunner:assertTrue(Import.inUse(BOOK), "Cancel keeps the guide")
        UI.menu(plugin, BOOK)
        ui:tap("Remove story guide…")
        ui:tap("Remove")
        TestRunner:assertFalse(Import.inUse(BOOK), "Remove takes it out")
        TestRunner:assertEqual(ActionCache.getXrayCache(BOOK), nil, "with its view")
        TestRunner:assertEqual(UI.menu(plugin, BOOK), nil, "and the menu is no more")
    end)
    ui:restore()
    if not ok then error(err, 0) end
end)

os.execute(string.format("rm -rf %q", ROOT))
local first_loaded = {}
for name in pairs(package.loaded) do
    if not loaded_before[name] and name:sub(1, 12) == "koassistant." then first_loaded[#first_loaded + 1] = name end
end
for _i, name in ipairs(first_loaded) do package.loaded[name] = nil end
for _i, name in ipairs(REPLACED) do package.loaded[name] = before[name] end
_G.G_reader_settings = settings_before
return TestRunner:summary()
