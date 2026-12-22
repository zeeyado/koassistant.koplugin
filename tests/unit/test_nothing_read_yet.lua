-- "Up to your position" at the beginning of a book (B1000): nothing stands before the reader yet.
--
-- KOReader's engine answers a range from a place to itself with one letter. So on the first page
-- of a book that opens with its text "the book up to here" was that letter, never nothing: a Recap
-- there went out with one letter of the book and no word to the reader. And where the read did
-- come back empty, on the first page with text after a cover, the question before the send called
-- a short book a scan ("No text could be extracted from this document"), because it went by the
-- share of the book read, and page 2 of 60 is 3%.
--
-- The question has two wordings; which one it takes is told by the pages from the reader's on.
--
-- Run: lua tests/unit/test_nothing_read_yet.lua  (or lua tests/run_tests.lua --unit)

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
-- What stands in is put back at this file's end, and the modules loaded over it are let go
local before, known = {}, {}
for name in pairs(package.loaded) do known[name] = true end
local function stand(name, value)
    before[#before + 1] = { name = name, value = package.loaded[name] }
    package.loaded[name] = value
end
stand("device", { screen = { getWidth = function() return 600 end, getHeight = function() return 800 end } })
stand("koassistant.storage.doc_settings", {})

local TestRunner = require("test_runner"):new()
local ContextExtractor = require("koassistant.request.context_extractor")
local Doc = require("paged_text_doc")

local TEXT = "One two three four five. Six seven eight nine ten. Eleven twelve thirteen fourteen. The end."

-- A reflowable book: `leaves` pages without text (pictures, each with a place of its own, which
-- in the stand-in is the place of the text after them), then the text, one page every 25 bytes
local function flowing(leaves, text, opts)
    local cuts = {}
    for _i = 1, leaves do cuts[#cuts + 1] = 0 end
    for at = 0, #text - 1, 25 do cuts[#cuts + 1] = at end
    return Doc.new(text, cuts, opts)
end
-- A book of fixed pages (a PDF), each with its text
local function fixed(pages)
    return { info = { has_pages = true, number_of_pages = #pages },
        getPageText = function(_d, page) return pages[page] end }
end

local function on(doc, page)
    doc.page = page
    return ContextExtractor:new({ document = doc, view = { state = { page = page } } },
        { enable_book_text_extraction = true })
end
-- What a run "up to your position" finds: its text, and the question's wording ("" = none)
local function run(doc, page)
    local data = on(doc, page):extractForAction({ use_book_text = true, prompt = "{book_text_section}" })
    return data.book_text, not data.book_text_extraction_empty and ""
        or data.extraction_empty_at_start and "nothing read yet" or "no text in the file"
end
-- The same for a run that takes the page the reader is on too (Dialogs.defaultSource)
local function runToPlace(doc, page)
    local data = on(doc, page):extractForAction({ use_book_text = true,
        prompt = "{document_context_section}",
        _section_scope = { start_page = 1, end_page = page, to_place = true } })
    return data.full_document, not data.full_document_extraction_empty and ""
        or data.extraction_empty_at_start and "nothing read yet" or "no text in the file"
end
local function expect(what, text, question, want_text, want_question)
    TestRunner:assertEqual(text, want_text, what .. ": the text")
    TestRunner:assertEqual(question, want_question, what .. ": the question")
end

TestRunner:test("the first page of a book that opens with its text", function()
    local text, question = run(flowing(0, TEXT), 1)
    expect("page 1", text, question, "", "nothing read yet")
    text, question = run(flowing(0, TEXT), 2)
    expect("page 2", text, question, TEXT:sub(1, 25), "")
    TestRunner:assertEqual(on(flowing(0, TEXT), 1):getBookTextRange(0, 1 / 4, {}).text, "", "by its share")
end)

TestRunner:test("a book of any length, with a cover and without", function()
    local long = TEXT:rep(120)
    TestRunner:assertEqual(#long / 25 > 400, true, "a book of more than 400 pages")
    for _i, words in ipairs({ TEXT, long }) do
        for leaves = 0, 3 do
            for page = 1, leaves + 1 do
                local text, question = run(flowing(leaves, words), page)
                expect(leaves .. " pictures, page " .. page, text, question, "", "nothing read yet")
            end
            local text, question = run(flowing(leaves, words), leaves + 2)
            expect(leaves .. " pictures, the page after", text, question, words:sub(1, 25), "")
        end
    end
end)

TestRunner:test("a first page with nothing on it", function()
    local doc = flowing(1, TEXT, { no_start = { [1] = true } })
    for page = 1, 2 do
        local text, question = run(doc, page)
        expect("page " .. page, text, question, "", "nothing read yet")
    end
end)

TestRunner:test("a file with no text in it is told from a book not begun, on its first page too", function()
    for _i, count in ipairs({ 6, 400 }) do
        local pages = {}
        for page = 1, count do pages[page] = "" end
        for _j, page in ipairs({ 1, 3, count }) do
            local text, question = run(fixed(pages), page)
            expect("a scan of " .. count .. ", page " .. page, text, question, "", "no text in the file")
            text, question = runToPlace(fixed(pages), page)
            expect("a scan of " .. count .. ", page " .. page .. " taken too", text, question, "", "no text in the file")
        end
    end
    local text, question = run(flowing(5, ""), 1)
    expect("a reflowable book of pictures", text, question, "", "no text in the file")
end)

TestRunner:test("a book of fixed pages: the page the reader is on is read too", function()
    local pages = { "", "Chapter one. It rained.", "It went on raining." }
    local text, question = run(fixed(pages), 1)
    expect("on its cover", text, question, "", "nothing read yet")
    text, question = runToPlace(fixed(pages), 1)
    expect("on its cover, that page taken too", text, question, "", "nothing read yet")
    text, question = runToPlace(fixed(pages), 2)
    TestRunner:assertEqual(text:find("It rained", 1, true) ~= nil, true, "its first page with text")
    TestRunner:assertEqual(question, "", "nothing to ask there")
end)

TestRunner:test("with KOReader's hidden parts turned on", function()
    local doc = flowing(0, TEXT)
    doc.hasHiddenFlows = function() return true end
    doc.getPageFlow = function(_d, page) return page <= 2 and 1 or 0 end
    local text, question = run(doc, 1)
    expect("on a hidden page before the first one shown", text, question, "", "nothing read yet")
end)

TestRunner:test("nothing stands between a place and itself", function()
    local doc = flowing(2, TEXT)
    local text_of = ContextExtractor.pageTexts(doc)
    TestRunner:assertEqual(text_of(1) .. "|" .. text_of(2) .. "|" .. text_of(3), "||" .. TEXT:sub(1, 25),
        "two pictures and the first page of text")
    TestRunner:assertEqual(on(doc, 1):getPageRangeText(1, 2, {}).text, "", "the two pictures together")
end)

for name in pairs(package.loaded) do
    if not known[name] and type(name) == "string" and name:find("^koassistant%.") then package.loaded[name] = nil end
end
for i = #before, 1, -1 do package.loaded[before[i].name] = before[i].value end
return TestRunner:summary()
