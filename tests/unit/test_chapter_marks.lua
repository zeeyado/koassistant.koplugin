-- Which chapter an X-Ray's text is in, said between its paragraphs (chapter_marks.lua, B1117). A small
-- model asked in which chapter something happens named a wrong one for one event in nine of a PDF once
-- the titles over its pages were gone, and for one in 13 of an EPUB, which never had any. With a line
-- "[Chapter X, continued]" now and then it is none or one in 150. The marks are lines of ours in a text
-- of the book's: what stands here is that not one word of it changes, that each mark names the chapter
-- it stands in, and who has them. (The page numbers that other requests have: test_page_marks.lua.)
--
-- Run: lua tests/unit/test_chapter_marks.lua  (or lua tests/run_tests.lua --unit)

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
local PLUGIN_DIR = setupPaths()
require("mock_koreader")
-- (the engine tells a document's end by a screen of some size)
local kept_device = package.loaded["device"]
package.loaded["device"] = { screen = { getWidth = function() return 600 end, getHeight = function() return 800 end } }

local TestRunner = require("test_runner"):new()
local ChapterMarks = require("koassistant.request.chapter_marks")
local ContextExtractor = require("koassistant.request.context_extractor")
local FixedPage = require("koassistant.request.fixed_page")
local Actions = require("koassistant.prompts.actions")
local Doc = require("paged_text_doc")

print("")
print(string.rep("=", 50))
print("  Unit Tests: which chapter an X-Ray's text is in")
print(string.rep("=", 50))

local MARK = "%[([^\n]-), continued%]\n"
-- The text without the marks, and what each says with the byte of that text it stands before
local function without(text)
    local out, marks, size, from = {}, {}, 0, 1
    while true do
        local first, last, title = text:find(MARK, from)
        out[#out + 1] = text:sub(from, (first or #text + 1) - 1)
        size = size + #out[#out]
        if not first then return table.concat(out), marks end
        marks[#marks + 1] = { title = title, at = size + 1 }
        from = last + 1
    end
end
local function names(marks)
    local out = {}
    for i, mark in ipairs(marks) do out[i] = mark.title end
    return table.concat(out, " / ")
end
-- `count` paragraphs of about 300 bytes, each beginning with a word that says which one it is
local function paragraphs(name, count)
    local out = {}
    for i = 1, count do
        out[i] = name .. "_" .. i .. " " .. ("the keeper of the ferry said nothing of it, "):rep(6) .. "and so it was left.\n"
    end
    return table.concat(out)
end

-- The headings -------------------------------------------------------------------------------------------

print("\n  [What a chapter is called]")

local function titles(entries)
    local out = {}
    for i, chapter in ipairs(ChapterMarks.titles(entries) or {}) do out[i] = chapter.title end
    return table.concat(out, " | ")
end

TestRunner:test("in the words of the contents, a chapter of a part with the part's title", function()
    TestRunner:assertEqual(titles({
        { title = "Preface", depth = 1, page = 1 },
        { title = " Part  One ", depth = 1, page = 3 },
        { title = "Chapter 1", depth = 2, page = 3 }, { title = "The boat", depth = 3, page = 5 },
        { title = "Chapter 2", depth = 2, page = 9 },
        { title = "Part Two", depth = 1, page = 20 }, { title = "Part Two", depth = 2, page = 20 },
        { title = "Chapter 1", depth = 2, page = 21 },
    }), "Preface | Part One | Part One, Chapter 1 | Chapter 1, The boat | Part One, Chapter 2 | Part Two | Part Two"
        .. " | Part Two, Chapter 1")
end)

TestRunner:test("a level left out, a title of nothing, one with brackets and one without an end", function()
    TestRunner:assertEqual(titles({
        { title = "One", depth = 1, page = 1 }, { title = "Deep", depth = 3, page = 2 },
        { title = "Two", depth = 1, page = 3 }, { title = "under Two", depth = 2, page = 4 },
        { title = "", depth = 1, page = 5 }, { title = "under nothing", depth = 2, page = 6 },
        { title = "Notes [1887]\n of a keeper", page = 7 }, { page = 8 },
    }), "One | Deep | Two | Two, under Two |  | under nothing | Notes 1887 of a keeper | ")
    local long = ChapterMarks.titles({ { title = ("a word "):rep(60), depth = 1, page = 1 } })[1].title
    TestRunner:assertTrue(#long <= 100 and #long > 90, "cut at a hundred: " .. #long)
    long = ChapterMarks.titles({ { title = ("\217\139\216\168"):rep(60), depth = 1, page = 1 } })[1].title
    TestRunner:assertTrue(#long <= 100 and require("koassistant.request.scope_resolver").utf8FirstBad(long) == nil, "at a letter's end")
end)

TestRunner:test("where none is of use: no contents, too many of them, an entry that stands elsewhere", function()
    TestRunner:assertEqual(ChapterMarks.titles(nil), nil)
    TestRunner:assertEqual(ChapterMarks.titles({}), nil)
    local many = {}
    for i = 1, 3001 do many[i] = { title = "Word " .. i, depth = 1, page = i } end
    TestRunner:assertEqual(ChapterMarks.titles(many), nil, "a dictionary's")
    many[3001] = nil
    TestRunner:assertEqual(#ChapterMarks.titles(many), 3000)
    -- (the cover, listed first and bound at the end: KOReader gives it its neighbour's page)
    TestRunner:assertEqual(titles({ { title = "Cover", page = 1, orig_page = 300 }, { title = "One", page = 1 } }), "One")
    TestRunner:assertEqual(ChapterMarks.titles({ { title = "Cover", page = 1, orig_page = 300 } }), nil)
end)

TestRunner:test("several headings at one place: the one under the other, else what is over them all", function()
    local function at(place, ...)
        local list = {}
        for _i, heading in ipairs({ ... }) do
            list[#list + 1] = { title = heading[1], depth = heading[2], xpointer = heading[3] or place, page = 1 }
        end
        return titles(list)
    end
    TestRunner:assertEqual(at("a", { "Part One", 1 }, { "Chapter 1", 2 }), "Part One, Chapter 1", "a part and its first chapter")
    TestRunner:assertEqual(at("a", { "Part One", 1 }, { "Chapter 1", 2 }, { "The boat", 3 }), "Chapter 1, The boat")
    TestRunner:assertEqual(at("a", { "Part One", 1 }, { "Chapter 1", 2 }, { "Chapter 2", 2 }, { "The boat", 3 }), "Part One",
        "a part's chapters in one file, no anchors")
    TestRunner:assertEqual(at("a", { "Part One", 1 }, { "Chapter 1", 2 }, { "Part Two", 1 }, { "Chapter 2", 2 }), "",
        "every chapter of a book at its first page: nobody can say where one is")
    TestRunner:assertEqual(at("a", { "Chapter 1", 1 }, { "Chapter 2", 1 }, { "Chapter 3", 1, "b" }, { "Chapter 4", 1, "c" }),
        " | Chapter 3 | Chapter 4", "the others as they are")
    TestRunner:assertEqual(at("a", { "Part One", 1 }, { "Chapter 1", 2, "b" }, { "Chapter 2", 2, "b" }, { "Chapter 3", 2, "c" }),
        "Part One | Part One | Part One, Chapter 3")
    -- A PDF's headings are known by their pages, and several on one are the usual thing; all on one are none
    TestRunner:assertEqual(titles({ { title = "2.1", page = 4 }, { title = "2.2", page = 4 }, { title = "3", page = 5 } }), "2.1 | 2.2 | 3")
    TestRunner:assertEqual(ChapterMarks.titles({ { title = "One", page = 1 }, { title = "Two", page = 1 }, { title = "Three", page = 1 } }), nil)
    TestRunner:assertEqual(titles({ { title = "One", page = 1 } }), "One")
end)

-- The lines ----------------------------------------------------------------------------------------------

print("\n  [Where the lines go]")

-- Every mark names the chapter that has the text after it, none stands nearer to another or to the
-- chapter's beginning than 4,000 bytes and none in its last thousand. `chapters` = what apply is given
local function checked(text, chapters, inside_first)
    local bare, marks = without(ChapterMarks.apply(text, chapters))
    TestRunner:assertEqual(bare, text, "not a word is changed")
    for i, mark in ipairs(marks) do
        local at, stop = 1, #text + 1
        for c, chapter in ipairs(chapters) do
            if chapter.at <= mark.at then at, stop = c, chapters[c + 1] and chapters[c + 1].at or #text + 1 end
        end
        local chapter = chapters[at]
        TestRunner:assertEqual(mark.title, chapter.title, "mark " .. i)
        TestRunner:assertTrue(mark.at == 1 or text:sub(mark.at - 1, mark.at - 1) == "\n", "mark " .. i .. " begins a line")
        if not (inside_first and i == 1) then
            local since = math.max(chapter.at, marks[i - 1] and marks[i - 1].at or 1)
            TestRunner:assertTrue(mark.at - since >= 4000 and mark.at - since < 4400, "mark " .. i .. " after " .. mark.at - since)
            TestRunner:assertTrue(stop - mark.at >= 1000, "mark " .. i .. " before " .. stop - mark.at)
        end
    end
    return marks
end

TestRunner:test("about every four thousand bytes, at the beginning of a line, not in a chapter's last thousand", function()
    local one, two, three = paragraphs("one", 40), paragraphs("two", 3), paragraphs("three", 18)
    local text = "The title page.\n" .. one .. two .. three
    local at = 17
    local marks = checked(text, {
        { at = at, title = "One" }, { at = at + #one, title = "Two" }, { at = at + #one + #two, title = "Three" },
    })
    TestRunner:assertEqual(names(marks), "One / One / Three", #one .. ", " .. #two .. ", " .. #three)
end)

TestRunner:test("a text that begins inside a chapter says so first, a short one too", function()
    local text = paragraphs("one", 2) .. paragraphs("two", 2)
    local chapters = { { at = 1, title = "One", inside = true }, { at = #paragraphs("one", 2) + 1, title = "Two" } }
    TestRunner:assertEqual(names(checked(text, chapters, true)), "One")
    TestRunner:assertEqual(ChapterMarks.apply(text, chapters):sub(1, 22), "[One, continued]\none_1")
end)

TestRunner:test("a chapter without a title, a text before the first one, and nothing at all", function()
    local text = paragraphs("front", 30)
    TestRunner:assertEqual(ChapterMarks.apply(text, { { at = 1 } }), text)
    TestRunner:assertEqual(ChapterMarks.apply(text, { { at = 1, title = "", inside = true } }), text)
    TestRunner:assertEqual(ChapterMarks.apply(text, {}), text)
    TestRunner:assertEqual(ChapterMarks.apply("", { { at = 1, title = "One", inside = true } }), "")
    TestRunner:assertEqual(ChapterMarks.apply(" \n ", { { at = 1, title = "One", inside = true } }), " \n ",
        "a scan's text stays the nothing it is")
    TestRunner:assertEqual(names(checked(text .. text, { { at = #text + 1, title = "One" } })), "One", "the front has none")
end)

TestRunner:test("a chapter set as one paragraph: at the end of a sentence, in whatever script", function()
    local function broken(sentence, count)
        local text = sentence:rep(count)
        local marked = ChapterMarks.apply(text, { { at = 1, title = "One" } })
        local _bare, marks = without(marked)
        TestRunner:assertEqual((marked:gsub("\n%[One, continued%]\n", "")), text, "not a word is changed")
        return #marks, marked:match("(..?.?)\n%[")
    end
    local count, before = broken("The keeper said that Mr. Hale had gone with the boat. ", 400)
    TestRunner:assertTrue(count >= 4, "marks: " .. count)
    TestRunner:assertEqual(before, "at.", "not after Mr.")
    count, before = broken("\232\136\185\229\164\171\228\187\128\228\185\136\228\185\159\230\178\161\232\175\180\227\128\130", 700)
    TestRunner:assertTrue(count >= 3, "marks: " .. count)
    TestRunner:assertEqual(before, "\227\128\130")
    -- no sentence ends in it at all: it stays whole
    TestRunner:assertEqual(broken("the keeper said nothing and went on ", 600), 0)
    -- one paragraph a little longer than others is no reason to break it
    local text = ("The keeper said nothing. "):rep(300) .. "\n" .. paragraphs("one", 5)
    local _bare, marks = without(ChapterMarks.apply(text, { { at = 1, title = "One" } }))
    TestRunner:assertEqual(marks[1].at, 25 * 300 + 2, "the line after it")
end)

TestRunner:test("where only the page of a heading is known: not before that page has ended", function()
    local text = paragraphs("one", 40)
    local _bare, marks = without(ChapterMarks.apply(text, { { at = 1, title = "One", sure = 6000 } }))
    TestRunner:assertTrue(marks[1].at >= 6000 and marks[1].at < 6400, "the first at " .. marks[1].at)
    TestRunner:assertTrue(marks[2].at >= 10000 and marks[2].at < 10800, "the next at " .. marks[2].at)
    _bare, marks = without(ChapterMarks.apply(text, { { at = 1, title = "One", sure = 1500 } }))
    TestRunner:assertTrue(marks[1].at >= 4000 and marks[1].at < 4400, "a short page changes nothing: " .. marks[1].at)
    -- a text that begins with a chapter's last lines, and the next one on the same page
    local got = ChapterMarks.apply(text, { { at = 1, title = "One", inside = true }, { at = 1, title = "Two", sure = 2000 } })
    TestRunner:assertEqual(names(select(2, without(got))), "One / Two / Two")
    TestRunner:assertEqual(got:sub(1, 22), "[One, continued]\none_1")
end)

TestRunner:test("for an answer: a text that is sent again, longer, begins with the very same bytes", function()
    -- (what a provider has kept of the first request counts for the second only that far; the last chapter
    -- but one is one paragraph, the last one's paragraphs are long)
    local one, two = paragraphs("one", 33), paragraphs("two", 17)
    local three = ("The keeper said that Mr. Hale had gone with the boat. "):rep(700) .. "\n"
    local four = (("Nobody asked him where it went. "):rep(90) .. "\n"):rep(8)
    local text = one .. two .. three .. four
    local begin = { 1, #one + 1, #one + #two + 1, #one + #two + #three + 1 }
    local function upTo(size)
        local chapters = {}
        for i, title in ipairs({ "One", "Two", "Three", "Four" }) do
            if begin[i] <= size then chapters[i] = { at = begin[i], title = title } end
        end
        return ChapterMarks.apply(text:sub(1, size), chapters, true)
    end
    local whole = upTo(#text)
    TestRunner:assertEqual(names(select(2, without(whole))),
        "One / One / Two" .. (" / Three"):rep(9) .. (" / Four"):rep(3))
    TestRunner:assertEqual((whole:gsub("%[%a+, continued%]\n", ""):gsub("\n", "")), (text:gsub("\n", "")), "not a word is changed")
    for size = begin[2], #text, 61 do
        local part = upTo(size)
        TestRunner:assertEqual(part, whole:sub(1, #part), "up to byte " .. size)
    end
    TestRunner:assertEqual(upTo(begin[2] - 1), one, "all of one chapter: nothing to tell apart")
end)

-- A reflowable book ---------------------------------------------------------------------------------------

print("\n  [In a reflowable book]")

-- Chapters of so many paragraphs, a title page before them, about `size` bytes a page
local function novel(lengths, size)
    local text, toc = "The title page of it.\n", {}
    for c, count in ipairs(lengths) do
        toc[c] = { title = "Chapter " .. c, depth = 1, xpointer = Doc.pointer(#text) }
        text = text .. "CHAPTER " .. c .. "\n" .. paragraphs("p" .. c, count)
    end
    local doc = Doc.new(text, Doc.cuts(text, { 0 }, size or 1500))
    for _i, entry in ipairs(toc) do entry.page = doc:getPageFromXPointer(entry.xpointer) end
    return doc, toc, text
end
local function reader(doc, toc, settings)
    settings = settings or {}
    settings.enable_book_text_extraction = true
    return ContextExtractor:new({ document = doc, toc = { toc = toc }, view = { state = { page = doc.page } } }, settings)
end
local TELLS = { marks = "chapters" }
-- The chapter a mark stands in, by the name of the first paragraph after it (before the next heading:
-- a text may begin with a chapter's last lines)
local function rightly(text)
    for title, after in text:gmatch(MARK .. "(.-)_") do
        if not after:find("CHAPTER", 1, true) then
            TestRunner:assertEqual(title, "Chapter " .. after:match("p(%d+)$"), "the paragraph after it")
        end
    end
end

TestRunner:test("the whole of it, and the text up to the reader's place", function()
    local doc, toc, text = novel({ 40, 3, 25, 30 })
    local ex = reader(doc, toc)
    TestRunner:assertEqual(ex:getFullDocumentText({}).text, text, "nobody asked for them")
    local got = ex:getFullDocumentText(TELLS)
    local bare, marks = without(got.text)
    TestRunner:assertEqual(bare, text)
    TestRunner:assertEqual(names(marks), "Chapter 1 / Chapter 1 / Chapter 3 / Chapter 4")
    TestRunner:assertEqual(got.char_count, #got.text)
    rightly(got.text)
    -- to page 9: inside the first chapter
    doc.page = 9
    ex = reader(doc, toc)
    bare, marks = without(ex:getBookText(TELLS).text)
    TestRunner:assertEqual(bare, ex:getBookText({}).text)
    TestRunner:assertEqual(names(marks), "Chapter 1 / Chapter 1")
end)

TestRunner:test("a contents list whose entries all point to the first page says nothing, and changes nothing", function()
    local doc, toc, text = novel({ 40, 3, 25, 30 })
    for _i, entry in ipairs(toc) do entry.xpointer, entry.page = toc[1].xpointer, toc[1].page end
    TestRunner:assertEqual(reader(doc, toc):getFullDocumentText(TELLS).text, text)
    TestRunner:assertEqual(reader(doc, toc):getBookTextRange(0.5, 1, TELLS).text, reader(doc, toc):getBookTextRange(0.5, 1, {}).text)
end)

TestRunner:test("nothing after the text's end is read, whatever the contents say of a heading's page", function()
    local doc, toc = novel({ 20, 20, 20, 20 })
    local plain = reader(doc, toc):getBookTextRange(0.1, 0.4, {}).text
    for page = 1, 12 do -- (pages of another layout)
        for _i, entry in ipairs(toc) do entry.page = page end
        TestRunner:assertEqual(without(reader(doc, toc):getBookTextRange(0.1, 0.4, TELLS).text), plain, "all on page " .. page)
    end
    -- a place this document does not have (a table of contents made by hand, before the file was changed)
    for _i, nowhere in ipairs({ "/body/DocFragment[99]", "" }) do
        doc, toc = novel({ 40, 20, 20, 20 })
        toc[2].xpointer = nowhere
        local got, marks = without(reader(doc, toc):getBookTextRange(0.1, 0.9, TELLS).text)
        TestRunner:assertEqual(got, (reader(doc, toc):getBookTextRange(0.1, 0.9, {}).text))
        TestRunner:assertEqual(names(marks), "Chapter 1 / Chapter 1 / Chapter 1 / Chapter 1 / Chapter 3", nowhere)
    end
end)

TestRunner:test("what was read since: begun in the middle of a chapter it says which one, at a heading it does not", function()
    -- (the engine puts a heading before the top of the page it stands on: the element before its first letter)
    local function above(doc, toc, by)
        for _i, entry in ipairs(toc) do entry.xpointer = Doc.pointer(tonumber(entry.xpointer:match("%d+")) - by) end
        local was = doc.getTextFromXPointers
        function doc:getTextFromXPointers(a, b) -- the byte before a heading is no text
            for _i, entry in ipairs(toc) do if a == entry.xpointer then a = Doc.pointer(tonumber(a:match("%d+")) + by) end end
            if tonumber(a:match("%d+")) >= tonumber(b:match("%d+")) then return "" end
            return was(self, a, b)
        end
    end
    do
        local doc, toc, text = novel({ 40, 30 })
        local at = tonumber(toc[2].xpointer:match("%d+"))
        doc = Doc.new(text, Doc.cuts(text, { 0, at }, 1500))
        toc[2].page = doc:getPageFromXPointer(toc[2].xpointer)
        above(doc, toc, 1)
        local got = reader(doc, toc):getBookTextRange(toc[2].page / doc.info.number_of_pages, 1, TELLS).text
        TestRunner:assertEqual(got:sub(1, 9), "CHAPTER 2", "at the very top of its page")
        TestRunner:assertEqual(names(select(2, without(got))), "Chapter 2")
    end
    local doc, toc = novel({ 40, 3, 25, 30 })
    local ex, total = reader(doc, toc), doc.info.number_of_pages
    for from = 1, total - 1 do
        local got, plain = ex:getBookTextRange(from / total, 1, TELLS).text, ex:getBookTextRange(from / total, 1, {}).text
        TestRunner:assertEqual(without(got), plain, "from page " .. from)
        rightly(got)
        local starts, inside = doc:getPageXPointer(from), nil
        for c, entry in ipairs(toc) do
            local order = doc:compareXPointers(entry.xpointer, starts)
            if order == 1 then inside = c elseif order == 0 then inside = nil end
        end
        TestRunner:assertEqual(got:match("^" .. MARK), inside and "Chapter " .. inside, "the text from page " .. from)
    end
end)

TestRunner:test("a section, from its own heading to the next, and a heading inside it", function()
    local doc, toc, text = novel({ 20, 25 })
    table.insert(toc, 2, { title = "The boat", depth = 2, xpointer = Doc.pointer(text:find("p1_11 ", 1, true) - 1) })
    toc[2].page = doc:getPageFromXPointer(toc[2].xpointer)
    local ex = reader(doc, toc)
    local function section(from, upto)
        return ex:getPageRangeText(toc[from].page, toc[upto] and toc[upto].page - 1 or doc.info.number_of_pages,
            { marks = "chapters", starts_at = toc[from], ends_at = toc[upto] }).text
    end
    TestRunner:assertEqual(section(1, 3):sub(1, 9), "CHAPTER 1", "it begins with its heading")
    local _bare, marks = without(section(3))
    TestRunner:assertEqual(names(marks), "Chapter 2")
    -- the text goes on for four thousand bytes in neither of the two parts of the first chapter
    toc[2].xpointer = Doc.pointer(text:find("p1_3 ", 1, true) - 1)
    toc[2].page = doc:getPageFromXPointer(toc[2].xpointer)
    _bare, marks = without(section(1, 3))
    TestRunner:assertEqual(names(marks), "Chapter 1, The boat")
end)

TestRunner:test("contents that are out of order, or point nowhere, break nothing", function()
    local doc, toc, text = novel({ 40, 3, 25, 30 })
    toc[2], toc[3] = toc[3], toc[2]
    local ex = reader(doc, toc)
    TestRunner:assertEqual(without(ex:getFullDocumentText(TELLS).text), text)
    doc, toc, text = novel({ 40, 3, 25, 30 })
    toc[3].xpointer = "nowhere"
    toc[4].xpointer = nil
    table.insert(toc, 1, { title = "Cover", depth = 1, page = 1, orig_page = doc.info.number_of_pages,
        xpointer = Doc.pointer(#text - 5) })
    local bare, marks = without(reader(doc, toc):getFullDocumentText(TELLS).text)
    TestRunner:assertEqual(bare, text)
    TestRunner:assertEqual(marks[1].title .. " / " .. marks[2].title, "Chapter 1 / Chapter 1")
end)

TestRunner:test("a book without contents, one with a single heading at its start, and nothing read yet", function()
    local doc, toc, text = novel({ 40 })
    TestRunner:assertEqual(reader(doc, {}):getFullDocumentText(TELLS).text, text)
    toc[1].page, toc[1].xpointer = 1, Doc.pointer(0)
    TestRunner:assertEqual(reader(doc, toc):getFullDocumentText(TELLS).text, text, "the book's title alone")
    doc, toc = novel({ 40, 30 })
    doc.page = 1
    TestRunner:assertEqual(reader(doc, toc):getBookText(TELLS).text, "", "still on the first page")
end)

TestRunner:test("with pages hidden: each run of the others by itself", function()
    local doc, toc = novel({ 40, 3, 25, 30 })
    local first, last = toc[3].page, toc[3].page + 2
    function doc.hasHiddenFlows() return true end
    function doc.getPageFlow(_self, page) return page >= first and page <= last and 1 or 0 end
    function doc.getTotalPagesInFlow() return doc.info.number_of_pages - 3 end
    function doc.getPageNumberInFlow(_self, page) return page > last and page - 3 or page end
    local ex = reader(doc, toc)
    local got = ex:getFullDocumentText(TELLS).text
    TestRunner:assertEqual(without(got), ex:getFullDocumentText({}).text)
    rightly(got)
    TestRunner:assertTrue(got:find("\n[Chapter 3, continued]\n", 1, true) ~= nil, "its heading is on a hidden page")
    TestRunner:assertEqual(got:find("CHAPTER 3", 1, true), nil)
end)

-- A PDF ---------------------------------------------------------------------------------------------------

print("\n  [In a PDF]")

-- Pages of `rows` printed lines, every word of a page's own: "k4x…" stands on page 4. A paragraph ends in
-- every seventh line. The last one of a page is full, its last word broken over the page's end on every third
-- page. `heads` = { [page] = { [row] = a heading's words } }
local function pdf(total, rows, blank, heads)
    local function letters(n) return (tostring(n):gsub("%d", function(d) return ("abdefghjkn"):sub(d + 1, d + 1) end)) end
    local function line(p, r, words)
        local out, x = {}, 50
        for w = 1, words do
            local text = "k" .. p .. "x" .. letters(r) .. letters(w)
            if w == words then text = text .. (words < 8 and "." or r == rows and p % 3 == 0 and "-" or "") end
            local wide = 6 * #text
            out[w] = { word = text, x0 = x, x1 = x + wide, y0 = 40 + r * 13, y1 = 50 + r * 13 }
            x = x + wide + 4
        end
        return out
    end
    return { provider = "mupdf", file = "/a.pdf", page = total, info = { number_of_pages = total, has_pages = true },
        getPageText = function(_self, p)
            local lines = {}
            for r = 1, p == blank and 0 or rows do
                lines[r] = line(p, r, r % 7 == 0 and 3 or 8)
                if heads and heads[p] and heads[p][r] then
                    lines[r] = {}
                    for word in heads[p][r]:gmatch("%S+") do
                        local x = 50 + 60 * #lines[r]
                        lines[r][#lines[r] + 1] = { word = word, x0 = x, x1 = x + 50, y0 = 40 + r * 13, y1 = 50 + r * 13 }
                    end
                end
            end
            return lines
        end }
end
local function contents(...)
    local out = {}
    for i, page in ipairs({ ... }) do out[i] = { title = "Chapter " .. i, depth = 1, page = page } end
    return out
end
-- Every mark names the chapter of the page whose words stand after it
local function by_page(text, toc)
    for title, page in text:gmatch(MARK .. "k(%d+)x") do
        local of
        for _i, entry in ipairs(toc) do if entry.page <= tonumber(page) then of = entry.title end end
        TestRunner:assertEqual(title, of, "before page " .. page)
    end
end

TestRunner:test("the whole of it and what was read since, the words as they are without the marks", function()
    local doc, toc = pdf(24, 30), contents(1, 9, 11, 20)
    local ex = reader(doc, toc)
    local got = ex:getFullDocumentText(TELLS).text
    local bare, marks = without(got)
    -- (a paragraph goes on for pages here: the marks break it at the end of a page's text or not at all)
    TestRunner:assertEqual((bare:gsub("%s+", " ")), (ex:getFullDocumentText({}).text:gsub("%s+", " ")))
    TestRunner:assertTrue(#marks > 4, "marks: " .. #marks)
    by_page(got, toc)
    for from = 1, 23 do
        got = ex:getBookTextRange(from / 24, 1, TELLS).text
        local plain = ex:getBookTextRange(from / 24, 1, {}).text
        TestRunner:assertEqual((without(got):gsub("%s+", " ")), (plain:gsub("%s+", " ")), "from page " .. from + 1)
        by_page(got, toc)
        local of, on_heading = nil, false
        for _i, entry in ipairs(toc) do
            if entry.page <= from + 1 then of, on_heading = entry.title, entry.page == from + 1 end
        end
        TestRunner:assertEqual(got:match("^" .. MARK), not on_heading and of or nil, "the text from page " .. from + 1)
    end
end)

TestRunner:test("where each chapter begins in the text: with the first word of its page, a broken word before it or not", function()
    local given
    local was = ChapterMarks.apply
    ChapterMarks.apply = function(text, chapters) given = { text = text, chapters = chapters } return text end
    local ok, err = pcall(function()
        -- page 7 is blank, page 5 hidden; two headings stand on page 10
        local doc = pdf(16, 12, 7)
        function doc.hasHiddenFlows() return true end
        function doc.getPageFlow(_self, p) return p == 5 and 1 or 0 end
        local toc = contents(2, 4, 5, 7, 10, 10, 13, 16)
        FixedPage.rangeText(doc, 1, 15, nil, nil, nil, { chapters = ChapterMarks.titles(toc) })
        local said = {}
        for _i, chapter in ipairs(given.chapters) do
            said[#said + 1] = chapter.title:match("%d+") .. " on " .. given.text:match("^k(%d+)x", chapter.at)
                .. (chapter.inside and " inside" or "")
        end
        TestRunner:assertEqual(table.concat(said, ", "), "1 on 2, 2 on 4, 3 on 6 inside, 4 on 8 inside, 6 on 10, 7 on 13")
        FixedPage.rangeText(doc, 3, 3, nil, nil, nil, { chapters = ChapterMarks.titles(toc) })
        TestRunner:assertEqual(#given.chapters .. given.chapters[1].title, "1Chapter 1")
        TestRunner:assertEqual(given.chapters[1].inside, true)
        given = nil
        FixedPage.rangeText(doc, 1, 15)
        TestRunner:assertEqual(given, nil, "a caller that asked for none")
    end)
    ChapterMarks.apply = was
    if not ok then error(err, 0) end
end)

TestRunner:test("a heading in the middle of a page: no line names its chapter above it, and the lines above it have theirs", function()
    -- pages of some 5,000 letters; the headings low on page 3, high and low on page 5, on top of page 7
    local heads = { [1] = { [1] = "Chapter 1" }, [3] = { [80] = "Chapter 2" }, [5] = { [14] = "Chapter 3", [70] = "Chapter 4" },
        [7] = { [1] = "Chapter 5" } }
    local doc, toc = pdf(9, 90, nil, heads), contents(1, 3, 5, 5, 7)
    local ex = reader(doc, toc)
    local function text(from, upto) return ex:getBookTextRange((from - 1) / 9, (upto or 9) / 9, TELLS).text end
    for from = 1, 9 do
        local got = text(from)
        for title, at in got:gmatch(MARK .. "()") do
            local heading = got:find("\n" .. title .. "\n", 1, true)
            TestRunner:assertTrue(not heading or heading < at, "from page " .. from .. ", " .. title)
        end
    end
    TestRunner:assertEqual(names(select(2, without(text(1)))):gsub("Chapter ", ""), "1 / 2 / 4 / 5 / 5")
    local function first(from) return text(from):match("^" .. MARK) end
    TestRunner:assertEqual(first(3), "Chapter 1", "the lines over the heading are the chapter's before it")
    TestRunner:assertEqual(first(4), "Chapter 2")
    TestRunner:assertEqual(first(5), "Chapter 2", "two headings on the page")
    TestRunner:assertEqual(first(6), "Chapter 4")
    TestRunner:assertEqual(first(7), nil, "a heading on top of the page")
    local lines_of = doc.getPageText
    function doc:getPageText(p)
        local lines = lines_of(self, p)
        if p == 7 then table.insert(lines, 1, { { word = " ", x0 = 50, x1 = 60, y0 = 40, y1 = 50 } }) end
        return lines
    end
    TestRunner:assertEqual(first(7), nil, "with a line of nothing over it")
    doc.getPageText = lines_of
    TestRunner:assertEqual(first(8), "Chapter 5")
    -- a part that begins with its own heading, further down on that page than another one
    local got = ex:getPageRangeText(5, 6, { marks = "chapters", starts_at = toc[4], ends_at = toc[5] }).text
    TestRunner:assertEqual(got:sub(1, 10), "Chapter 4\n")
    TestRunner:assertEqual(names(select(2, without(got))), "", "it is too short for one: " .. #got)
    got = ex:getPageRangeText(3, 9, { marks = "chapters", starts_at = toc[2] }).text
    TestRunner:assertEqual(got:sub(1, 10), "Chapter 2\n")
    TestRunner:assertEqual(names(select(2, without(got))), "Chapter 4 / Chapter 5 / Chapter 5")
end)

-- Who has them --------------------------------------------------------------------------------------------

print("\n  [Whose text has them]")

TestRunner:test("an X-Ray's request and a recap's, whatever their way to the text, with no line that explains them", function()
    local doc, toc = novel({ 40, 3, 25, 30 })
    doc.page = 20
    local function text(action, settings)
        local data = reader(doc, toc, settings):extractForAction(action)
        return data.book_text or data.full_document or ""
    end
    local function check(action, what, settings)
        local got = text(action, settings)
        TestRunner:assertTrue(got:find("%[Chapter %d, continued%]") ~= nil, what)
        TestRunner:assertEqual(got:find("quote word for word", 1, true), nil, what .. ": nothing is asked with them")
    end
    local UP_TO, WHOLE = "{book_text_section}", "{full_document_section}"
    local xray = { use_book_text = true, text_places = Actions.getById("xray").text_places, prompt = UP_TO }
    check(xray, "up to the reader")
    check(xray, "a checkpoint", { _ladder_target_ratio = 0.5 })
    check({ use_book_text = true, text_places = xray.text_places, prompt = WHOLE }, "the whole text")
    -- (as main.lua hands a section's X-Ray over: every field of the X-Ray's, _generateSectionXray)
    check({ id = "section_xray", use_book_text = true, text_places = xray.text_places, prompt = WHOLE,
        _section_scope = { start_page = toc[4].page, end_page = doc.info.number_of_pages, starts_at = toc[4] } }, "a section's")
    check({ use_book_text = true, text_places = Actions.getById("recap").text_places, prompt = UP_TO }, "a recap")
end)

TestRunner:test("who asks for what: the one list", function()
    local chapters, none, answer = {}, {}, 0
    for _context, group in pairs(Actions.getAllBuiltin()) do
        for id, action in pairs(group) do
            if type(action) == "table" and action.use_book_text then
                local places = Actions.textPlaces(action)
                if places == "chapters" then chapters[#chapters + 1] = id
                elseif places == "answer" then answer = answer + 1
                else none[#none + 1] = id end
            elseif type(action) == "table" and action.id then
                TestRunner:assertEqual(Actions.textPlaces(action), nil, id .. " reads no text of the work")
            end
        end
    end
    table.sort(chapters)
    TestRunner:assertEqual(table.concat(chapters, " "), "recap xray", "the chapters alone")
    TestRunner:assertEqual(table.concat(none, " "), "quiz", "nothing, though it reads the text")
    TestRunner:assertTrue(answer >= 11, "the others say where a quotation stands: " .. answer)
    TestRunner:assertEqual(Actions.textPlaces({ use_book_text = true, prompt = "x" }), "answer", "the reader's own")
    TestRunner:assertEqual(Actions.textPlaces(nil), nil)
end)

TestRunner:test("an update's text has them too: what dialogs.lua asks the extractor for", function()
    local file = assert(io.open(PLUGIN_DIR .. "/koassistant/ui/dialogs.lua", "r"))
    local source = file:read("*a")
    file:close()
    local asked, calls = nil, 0
    for args in source:gmatch("extractor:getBookTextRange%(from_raw, to_raw,%s+(%b{})%)") do asked, calls = args, calls + 1 end
    TestRunner:assertEqual(calls, 1, "one place reads what is new")
    local loader = loadstring or load
    local function options(prompt)
        local chunk = assert(loader("return function(PromptsActions, prompt) return " .. asked .. " end"))
        return chunk()(Actions, prompt)
    end
    local doc, toc = novel({ 40, 3, 25, 30 })
    local ex = reader(doc, toc)
    local function first(action) return ex:getBookTextRange(0.2, 0.3, options(action)).text:match("^" .. MARK) end
    TestRunner:assertEqual(first(Actions.getById("xray")), "Chapter 1")
    TestRunner:assertEqual(first(Actions.getById("recap")), "Chapter 1")
    TestRunner:assertEqual(first(Actions.getById("quiz")), nil)
end)

-- What comes back ----------------------------------------------------------------------------------------

print("\n  [An answer in the marks' words]")

TestRunner:test("a chapter called as the marks call it is that chapter", function()
    local function eq(answer, want, entries)
        TestRunner:assertEqual(ChapterMarks.without(answer, entries), want)
    end
    -- (as a small model wrote it, one X-Ray in six of an essay's: where an entry lists what it goes with)
    eq('{"references": ["Chapter II, continued.", "Tolls"]}', '{"references": ["Chapter II", "Tolls"]}')
    eq('{"event": "She leaves.", "chapter": "Part One, 3, continued"}', '{"event": "She leaves.", "chapter": "Part One, 3"}')
    eq('{"chapter": "[Chapter 4, continued]"}', '{"chapter": "[Chapter 4]"}')
    eq('{"description": "He owns it (Chapter 2, continued). In \\"Chapter 3, continued\\" he sells it."}',
        '{"description": "He owns it (Chapter 2). In \\"Chapter 3\\" he sells it."}')
    -- the word in a sentence is the model's own
    for _i, own in ipairs({ '{"description": "The work, continued by his son, was never sold."}', '{"description": "The feud continued."}',
            '{"now": "She continued."}', "{}", "" }) do
        eq(own, own)
    end
end)

TestRunner:test("a document whose own chapters are called so keeps them", function()
    local answer = '{"timeline": [{"event": "They land.", "chapter": "The Voyage, continued"}]}'
    local function entries(...)
        local out = {}
        for i, title in ipairs({ ... }) do out[i] = { title = title, page = i, depth = 1 } end
        return out
    end
    TestRunner:assertEqual(ChapterMarks.without(answer, entries("The Voyage", "The Voyage, continued", "Home")), answer)
    TestRunner:assertEqual(ChapterMarks.without(answer, entries("THE VOYAGE", "THE SAME, CONTINUED")), answer)
    TestRunner:assertEqual(ChapterMarks.without(answer, entries("The Voyage", "Home")),
        '{"timeline": [{"event": "They land.", "chapter": "The Voyage"}]}')
end)

package.loaded["device"] = kept_device
return TestRunner:summary()
