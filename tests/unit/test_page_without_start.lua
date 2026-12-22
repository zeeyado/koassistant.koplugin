-- A page with nothing on it (B878): a blank page between two parts, or the last page of most
-- MOBI files. KOReader's engine has no position for it: its start is an empty pointer, a range
-- that ends on an empty pointer reads as nothing, and the page of an empty pointer is page 1
-- (all measured in the real engine; the stand-in document answers the same way).
--
-- What a reader met: on such a last page a Recap said "up to your position (1%)" and then that
-- no text could be extracted from the document; on the page before it no X-Ray name was
-- underlined; a notebook entry made there named page 1.
--
-- Run: lua tests/unit/test_page_without_start.lua  (or lua tests/run_tests.lua --unit)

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
-- What stands in is put back at this file's end, and the modules loaded over it are let go:
-- the question about a book's end measures the screen, the notebook's module asks for
-- KOReader's settings files.
local before, known = {}, {}
for name in pairs(package.loaded) do known[name] = true end
local function stand(name, value)
    before[#before + 1] = { name = name, value = package.loaded[name] }
    package.loaded[name] = value
end
stand("device", { screen = { getWidth = function() return 600 end, getHeight = function() return 800 end } })
stand("docsettings", { isHashLocationEnabled = function() return false end })
stand("koassistant.storage.doc_settings", {})
stand("koassistant.chat.notebook", nil)

local TestRunner = require("test_runner"):new()
local ContextExtractor = require("koassistant.request.context_extractor")
local Doc = require("paged_text_doc")

local TEXT = "One two three four five. Six seven eight nine ten. Eleven twelve thirteen fourteen. The end."
-- pages 3 and 6 hold nothing
local CUTS = { 0, 25, 51, 51, 84, #TEXT }
local BLANK = { no_start = { [3] = true, [6] = true } }
local TOTAL = #CUTS
-- the text before each page's top, and the text up to each page's end
local BEFORE = { 0, 25, 51, 51, 84, #TEXT }
local THROUGH = { 25, 51, 51, 84, #TEXT, #TEXT }
-- The book up to a page: nothing stands before the first one (tests/unit/test_nothing_read_yet.lua)
local function upTo(page) return TEXT:sub(1, BEFORE[page]) end

local function reader(doc, page, on_view)
    doc.page = page
    local ui = { document = doc, view = { state = { page = on_view } } }
    return ui, ContextExtractor:new(ui, { enable_book_text_extraction = true })
end

TestRunner:test("the reader's page, and how far that is, on every page", function()
    for page = 1, TOTAL do
        local ui, extractor = reader(Doc.new(TEXT, CUTS, BLANK), page)
        TestRunner:assertEqual(ContextExtractor.currentPage(ui), page, "the page, on page " .. page)
        TestRunner:assertEqual(ContextExtractor.lastPageOnScreen(ui), page, "the last page on screen")
        local progress = extractor:getReadingProgress()
        TestRunner:assertEqual(progress.current_page, page, "the progress' page")
        TestRunner:assertEqual(progress.percent, math.floor(page / TOTAL * 100 + 0.5), "its share")
    end
end)

TestRunner:test("the book up to the reader's page, and the reader stays there", function()
    for page = 1, TOTAL do
        local doc = Doc.new(TEXT, CUTS, BLANK)
        local _ui, extractor = reader(doc, page)
        TestRunner:assertEqual(extractor:getBookText({}).text, upTo(page), "up to page " .. page)
        TestRunner:assertEqual(doc.page, page, "the reader's page after it")
        TestRunner:assertEqual(extractor:getBookTextRange(0, page / TOTAL, {}).text,
            page == TOTAL and TEXT or upTo(page), "by its share")
        TestRunner:assertEqual(doc.page, page, "the reader's page after that")
        TestRunner:assertEqual(extractor:getFullDocumentText({}).text, TEXT, "the whole book")
        TestRunner:assertEqual(doc.page, page, "and after that")
    end
end)

TestRunner:test("a range of pages that begins or ends on or before such a page", function()
    local _ui, extractor = reader(Doc.new(TEXT, CUTS, BLANK), 1)
    for from = 1, TOTAL do
        for to = from, TOTAL do
            TestRunner:assertEqual(extractor:getPageRangeText(from, to, {}).text,
                TEXT:sub(BEFORE[from] + 1, THROUGH[to]), "pages " .. from .. " to " .. to)
        end
    end
end)

TestRunner:test("the same with KOReader's hidden parts turned on", function()
    local doc = Doc.new(TEXT, CUTS, BLANK)
    -- page 1 is hidden
    doc.hasHiddenFlows = function() return true end
    doc.getPageFlow = function(_d, page) return page == 1 and 1 or 0 end
    for page = 2, TOTAL do
        local _ui, extractor = reader(doc, page)
        TestRunner:assertEqual(extractor:getBookText({}).text, TEXT:sub(26, THROUGH[page]), "up to page " .. page)
        TestRunner:assertEqual(extractor:getReadingProgress().current_page, page, "the page")
    end
end)

TestRunner:test("a book whose first page holds nothing", function()
    local doc = Doc.new(TEXT, { 0, 0, 25, 51 }, { no_start = { [1] = true } })
    local _ui, extractor = reader(doc, 3)
    TestRunner:assertEqual(extractor:getBookTextRange(0, 3 / 4, {}).text, TEXT:sub(1, 25), "from its start")
    TestRunner:assertEqual(extractor:getBookText({}).text, TEXT:sub(1, 25), "up to the reader")
    TestRunner:assertEqual(extractor:getFullDocumentText({}).text, TEXT, "the whole book")
    TestRunner:assertEqual(extractor:getPageRangeText(1, 2, {}).text, TEXT:sub(1, 25), "its first pages")
end)

TestRunner:test("where the engine cannot tell the book's end, only the last text is missing", function()
    local opts = { no_start = BLANK.no_start, no_end = true }
    local _ui, extractor = reader(Doc.new(TEXT, CUTS, opts), 6)
    TestRunner:assertEqual(extractor:getPageRangeText(1, 6, {}).text, TEXT:sub(1, 84), "to a blank last page")
    TestRunner:assertEqual(extractor:getPageRangeText(1, 5, {}).text, TEXT:sub(1, 84), "to the page before it")
    TestRunner:assertEqual(extractor:getFullDocumentText({}).text, TEXT:sub(1, 84), "the whole book")
end)

TestRunner:test("two blank pages in a row", function()
    local doc = Doc.new(TEXT, { 0, 25, 25, 25, 51 }, { no_start = { [2] = true, [3] = true } })
    local _ui, extractor = reader(doc, 2)
    TestRunner:assertEqual(extractor:getPageRangeText(1, 1, {}).text, TEXT:sub(1, 25), "the page before them")
    TestRunner:assertEqual(extractor:getPageRangeText(2, 4, {}).text, TEXT:sub(26, 51), "from the first of them on")
    TestRunner:assertEqual(extractor:getBookText({}).text, TEXT:sub(1, 25), "up to the first")
end)

TestRunner:test("the text on the screen: none on such a page, never the page before's last word", function()
    -- the engine answers the screen's corners with the nearest word
    local function screen(page, visible, cuts, no_start)
        local doc = Doc.new(TEXT, cuts or CUTS, { no_start = no_start or BLANK.no_start })
        doc.getVisiblePageCount = function() return visible or 1 end
        doc.getTextFromPositions = function(d)
            if d.page == 2 then return { text = "Six seven eight nine ten." } end
            return { text = "ten." }
        end
        local ui, extractor = reader(doc, page)
        ui.view.dimen = { w = 600, h = 800 }
        return extractor:getVisiblePageText().text
    end
    TestRunner:assertEqual(screen(2), "Six seven eight nine ten.", "a page with text, as the engine gives it")
    TestRunner:assertEqual(screen(3), "", "a page with nothing on it")
    TestRunner:assertEqual(screen(6), "", "a last page with nothing on it")
    TestRunner:assertEqual(screen(3, 2), "Eleven twelve thirteen fourteen. ", "two pages side by side: the other one's")
end)

TestRunner:test("a notebook entry, and the book search, know the page", function()
    local Notebook = require("koassistant.chat.notebook")
    local BookTools = require("koassistant.tools.book_tools")
    for page = 1, TOTAL do
        local ui = reader(Doc.new(TEXT, CUTS, BLANK), page)
        local info = Notebook.getPageInfo(ui)
        TestRunner:assertEqual(info.page, page, "the entry's page")
        TestRunner:assertEqual(info.progress, math.floor(page / TOTAL * 100), "and its share")
        TestRunner:assertEqual(BookTools:new(ui, {}):getCurrentPage(), page, "how far the search reads")
    end
    -- while a book scrolls the view keeps the page it had in page view
    local ui = reader(Doc.new(TEXT, CUTS, BLANK), 2, 6)
    TestRunner:assertEqual(BookTools:new(ui, {}):getCurrentPage(), 2, "the view's old page does not count")
end)

TestRunner:test("a book with fixed pages: the page is the view's", function()
    local ui = reader(Doc.new(TEXT, CUTS, { paged = true }), 1, 4)
    TestRunner:assertEqual(ContextExtractor.currentPage(ui), 4, "the view's page")
    TestRunner:assertEqual(ContextExtractor.currentPage(nil), nil, "no book open")
    TestRunner:assertEqual(ContextExtractor.currentPage({}), nil, "no document")
end)

-- Whoever asks the engine for a position handles the empty answer right there (a comparison with
-- "" within the next lines), or says why it cannot come: `raw-place: <reason>` in the comment
-- above. Everybody else asks ContextExtractor: currentPage, readerPage, lastPageOnScreen,
-- startFrom, rangeEndXPointer.
TestRunner:test("nobody asks the engine for a position and trusts the answer", function()
    local list = io.popen('cd "' .. PLUGIN_DIR .. '" && ls main.lua && find koassistant -name "*.lua"')
    local bad, files, asked = {}, 0, 0
    for file in list:lines() do
        files = files + 1
        local lines = {}
        for line in io.lines(PLUGIN_DIR .. "/" .. file) do lines[#lines + 1] = line end
        for n, line in ipairs(lines) do
            local code = line:gsub("%-%-.*$", "")
            if code:find("[.:]getXPointer%(") or code:find("[.:]getXPointer,")
                    or code:find("[.:]getPageXPointer%(") or code:find("[.:]getPageXPointer,") then
                asked = asked + 1
                local fine = false
                for i = n, math.min(#lines, n + 4) do
                    if lines[i]:gsub("%-%-.*$", ""):find('[=~]= ""') then fine = true end
                end
                for i = math.max(1, n - 2), n do
                    if lines[i]:find("raw%-place: %S") then fine = true end
                end
                if not fine then bad[#bad + 1] = file .. ":" .. n end
            end
        end
    end
    list:close()
    TestRunner:assertEqual(files > 100, true, "the files were found (" .. files .. ")")
    TestRunner:assertEqual(asked >= 10, true, "the places were found (" .. asked .. ")")
    TestRunner:assertEqual(table.concat(bad, ", "), "", "a position taken as it came")
end)

-- While a reflowable book scrolls (KOReader's continuous view) the view keeps the page it had in
-- page view, or none: "up to your position" sent the book up to a page left long ago, under the
-- right percent (B1001). The reader's page is ContextExtractor.currentPage(ui); a line that reads
-- the view's own number says why it may: `view-page: <reason>` in the comment above.
TestRunner:test("nobody takes the view's own page for the reader's", function()
    local list = io.popen('cd "' .. PLUGIN_DIR .. '" && ls main.lua && find koassistant -name "*.lua"')
    local bad, asked = {}, 0
    for file in list:lines() do
        -- the extractor's own functions tell the two kinds of book apart
        if not file:find("context_extractor%.lua$") then
            local lines = {}
            for line in io.lines(PLUGIN_DIR .. "/" .. file) do lines[#lines + 1] = line end
            for n, line in ipairs(lines) do
                if line:gsub("%-%-.*$", ""):find("view%.state%.page%f[^%w_]") then
                    asked = asked + 1
                    local fine = false
                    for i = math.max(1, n - 3), n do
                        if lines[i]:find("view%-page: %S") then fine = true end
                    end
                    if not fine then bad[#bad + 1] = file .. ":" .. n end
                end
            end
        end
    end
    list:close()
    TestRunner:assertEqual(asked >= 3, true, "the places were found (" .. asked .. ")")
    TestRunner:assertEqual(table.concat(bad, ", "), "", "the view's page taken as it came")
end)

for name in pairs(package.loaded) do
    if not known[name] and type(name) == "string" and name:find("^koassistant%.") then package.loaded[name] = nil end
end
for i = #before, 1, -1 do package.loaded[before[i].name] = before[i].value end
return TestRunner:summary()
