-- Which page a text is on, said where each page begins: "[p. 132]" (page_marks.lua, B1132), so that an
-- answer can say where a quotation stands. A PDF's page has the number that is printed on it, a reflowable
-- document KOReader's stable page numbers, and one without either its chapters (test_chapter_marks.lua).
-- What stands here: the numbers are the right ones, not a word of the text changes, the line that asks for
-- them is there exactly when they are, and nothing that is translated, quoted or searched has any.
--
-- Run: lua tests/unit/test_page_marks.lua  (or lua tests/run_tests.lua --unit)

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
setupPaths()
require("mock_koreader")

-- One Lua process runs every test file: this one loads its own copies of the plugin's modules around its
-- stand-in, and puts the earlier ones back at its end
local loaded_before = {}
for name, mod in pairs(package.loaded) do
    if name:match("^koassistant%.") then loaded_before[name] = mod end
end
for name in pairs(loaded_before) do package.loaded[name] = nil end
local kept_docsettings, kept_settings, kept_device = package.loaded["docsettings"], _G.G_reader_settings, package.loaded["device"]
-- (the engine tells a document's end by a screen of some size)
package.loaded["device"] = { screen = { getWidth = function() return 600 end, getHeight = function() return 800 end } }
package.loaded["docsettings"] = { open = function() return { readSetting = function() end } end,
    getSidecarDir = function() return "/nowhere" end }
_G.G_reader_settings = { readSetting = function() end, isTrue = function() return false end, nilOrTrue = function() return true end }

local TestRunner = require("test_runner"):new()
local PageMarks = require("koassistant.request.page_marks")
local ChapterMarks = require("koassistant.request.chapter_marks")
local ContextExtractor = require("koassistant.request.context_extractor")
local FixedPage = require("koassistant.request.fixed_page")
local Actions = require("koassistant.prompts.actions")
local Doc = require("paged_text_doc")

print("")
print(string.rep("=", 50))
print("  Unit Tests: which page a text is on")
print(string.rep("=", 50))

local MARK = "%[p%. ([^%[%]\n]+)%] "
local NAMELESS = "[a page without a number] "
-- The text without the marks, and what they say, in their order
local function without(text)
    local said = {}
    local bare = text:gsub("%[a page without a number%] ", ""):gsub(MARK, "")
    for from, words in text:gmatch("()%[([^%[%]\n]+)%] ") do
        if words:find("^p%. ") then said[#said + 1] = words:sub(4)
        elseif text:sub(from, from + #NAMELESS - 1) == NAMELESS then said[#said + 1] = "?" end
    end
    return bare, table.concat(said, " ")
end

-- What the pages are called --------------------------------------------------------------------------------

print("\n  [What a page is called]")

-- names("132 . 134 iv") = what the pages of a run are called, from what is printed on each ("." = nothing);
-- raw = the first one's place in the file
local function names(printed, raw)
    local ROMAN = { i = 1, ii = 2, iii = 3, iv = 4, v = 5, vi = 6, ix = 9, xii = 12 }
    local pages = {}
    for word in printed:gmatch("%S+") do
        local n = tonumber(word) or ROMAN[word]
        pages[#pages + 1] = { page = (raw or 1) + #pages, number = n and { n = n, roman = ROMAN[word] and true or nil } or nil }
    end
    PageMarks.name(pages)
    local out = {}
    for i, page in ipairs(pages) do out[i] = page.name or "?" end
    return table.concat(out, " ")
end

TestRunner:test("by the number that is printed on it; without one, by the pages around it", function()
    TestRunner:assertEqual(names("132 133 134"), "132 133 134")
    TestRunner:assertEqual(names("132 . . 135 ."), "132 133 134 135 136")
    TestRunner:assertEqual(names(". . 7 8"), "5 6 7 8", "a chapter's first pages")
    TestRunner:assertEqual(names("ii iii . v"), "ii iii iv v")
    TestRunner:assertEqual(names("ix . . xii"), "ix x xi xii")
end)

TestRunner:test("a preface in Roman figures: the page before a 2 is page 1, the one after a iv is v", function()
    TestRunner:assertEqual(names("iii iv . 2 3"), "iii iv 1 2 3")
    TestRunner:assertEqual(names("iii iv . 1 2"), "iii iv v 1 2")
    TestRunner:assertEqual(names("iv . . . 2"), "iv v vi 1 2", "a blank page among them")
end)

TestRunner:test("a page the numbers do not count has none: a cover, a plate bound in", function()
    TestRunner:assertEqual(names(". . 1 2"), "? ? 1 2")
    TestRunner:assertEqual(names("40 . 41 42"), "40 ? 41 42")
    TestRunner:assertEqual(names("40 . . 41"), "40 ? ? 41")
end)

TestRunner:test("KOReader's own count for all of them, where none is printed or one comes twice", function()
    TestRunner:assertEqual(names(". . ."), "1 2 3")
    TestRunner:assertEqual(names(". . .", 41), "41 42 43", "a part of the file")
    TestRunner:assertEqual(names("12 13 1 2 12 13"), "1 2 3 4 5 6", "several papers in one file")
    TestRunner:assertEqual(names("12 13 1 2 3"), "12 13 1 2 3", "each once: still one page to a name")
end)

-- The marks in a text -------------------------------------------------------------------------------------

print("\n  [Where they stand]")

TestRunner:test("before the first word of a page, and what else is known by its place moves along", function()
    local text = "One two.\nThree four.\nFive."
    local places = { { at = 1 }, { at = 10, sure = 21 }, { at = 22 } }
    local got = PageMarks.apply(text, { { at = 1, name = "7" }, { at = 10, name = false }, { at = 22, name = "8" }, { name = "9" } }, places)
    TestRunner:assertEqual(got, "[p. 7] One two.\n[a page without a number] Three four.\n[p. 8] Five.")
    TestRunner:assertEqual(got:sub(places[1].at, places[1].at + 6), "[p. 7] ", "a chapter begins before the number of its page")
    TestRunner:assertEqual(got:sub(places[2].at, places[2].at + 6), "[a page")
    TestRunner:assertEqual(got:sub(places[3].at), "[p. 8] Five.")
    TestRunner:assertEqual(places[2].sure, 21 + 7 + #NAMELESS, "and has begun by the end of it")
    TestRunner:assertEqual(PageMarks.apply(text, {}), text)
end)

TestRunner:test("in the text of a reflowable document: found again, before the word the page begins in", function()
    local text = "The first page ends with its paragraph.\nThe second one ends in a word of twenty letters: "
        .. "overcomplicatedness, and the third goes on."
    local function at(needle) return text:find(needle, 1, true) end
    -- (as the engine gives them one by one: the line break between two of them is gone)
    local placed = PageMarks.placed(text, {
        { text = "The first page ends with its paragraph." },
        { name = "12", text = "The second one ends in a word of twenty letters: overcompl" },
        { name = "13", text = "icatedness, and the third goes on." },
    })
    TestRunner:assertEqual(#placed, 2, "what stands before the first number has none")
    TestRunner:assertEqual(placed[1].name .. " " .. placed[1].at, "12 " .. at("The second"))
    TestRunner:assertEqual(placed[2].name .. " " .. placed[2].at, "13 " .. at("overcomplicatedness"))
    -- a page that says nothing, one that is not in the text: the others keep their places
    placed = PageMarks.placed(text, {
        { name = "11", text = "The first page ends with its paragraph." }, { name = "12", text = " \n" },
        { name = "13", text = "what never stood there" }, { name = "14", text = "icatedness, and the third goes on." },
    })
    TestRunner:assertEqual(#placed, 2)
    TestRunner:assertEqual(placed[2].name .. " " .. placed[2].at, "14 " .. at("overcomplicatedness"))
    -- a word cut twice belongs to the page it ends on
    placed = PageMarks.placed("over compl icatedness overcomplicatedness", { { name = "1", text = "over compl icatedness over" },
        { name = "2", text = "complicated" }, { name = "3", text = "ness" } })
    TestRunner:assertEqual(placed[#placed].name .. " of " .. #placed, "3 of 2")
end)

TestRunner:test("Chinese has no spaces: a page begins where it begins", function()
    local one, two = ("船夫什么也没说"):rep(12), ("潮水退了"):rep(12)
    local placed = PageMarks.placed(one .. two, { { name = "1", text = one }, { name = "2", text = two } })
    TestRunner:assertEqual(placed[2].at, #one + 1)
end)

-- A PDF ---------------------------------------------------------------------------------------------------

print("\n  [In a PDF]")

-- (in letters: a number that goes up with the pages would be a page's number)
local FIGURES = "abcdefghij"
local function letters(n) return (tostring(n):gsub("%d", function(d) return FIGURES:sub(d + 1, d + 1) end)) end
local function figures(word) return tonumber((word:gsub("%l", function(c) return FIGURES:find(c) - 1 end))) end
local function printed(text, x, y)
    local out = {}
    for word in text:gmatch("%S+") do
        out[#out + 1] = { word = word, x0 = x, x1 = x + 5 * #word, y0 = y, y1 = y + 10 }
        x = x + 5 * #word + 3
    end
    return out
end
-- Pages of twenty rows, each word a page's own ("zexbb" stands on page 4), what `foot(page)` says under them.
-- A page's last row is full and has no stop: the next one goes on with it. `last` = { [page] = its last word },
-- `first` = { [page] = its first one }
local ROWS = 20
local function pdf(total, foot, opts)
    opts = opts or {}
    local pages = {}
    for p = 1, total do
        local lines = {}
        for r = 1, opts.blank == p and 0 or ROWS do
            local words = {}
            for w = 1, r % 7 == 0 and 3 or 8 do words[w] = "z" .. letters(p) .. "x" .. letters(r) .. letters(w) end
            if r % 7 == 0 then words[3] = words[3] .. "." end
            if r == 1 and opts.first and opts.first[p] then words[1] = opts.first[p] end
            if r == ROWS and opts.last and opts.last[p] then words[8] = opts.last[p] end
            lines[r] = printed(table.concat(words, " "), 40, 60 + r * 14)
        end
        local under = opts.blank ~= p and foot and foot(p)
        if under then lines[#lines + 1] = printed(tostring(under), 200, 575) end
        pages[p] = lines
    end
    return { provider = "mupdf", file = "/a.pdf", page = 1, info = { number_of_pages = total, has_pages = true },
        getPageText = function(_self, p) return pages[p] end }
end
local function reader(doc, toc, settings)
    settings = settings or {}
    settings.enable_book_text_extraction = true
    return ContextExtractor:new({ document = doc, toc = { toc = toc or {} }, view = { state = { page = doc.page } } }, settings)
end
local ANSWER = { marks = "answer" }
-- What an extractor gives with the numbers, against what it gives without: the line before the text, the
-- text the same, each number before the first word of the page it names
local function checked(what, got, plain, of)
    TestRunner:assertEqual(got:sub(1, #PageMarks.ABOUT + 2), PageMarks.ABOUT .. "\n\n", what .. ": the line about them first")
    local body = got:sub(#PageMarks.ABOUT + 3)
    local bare, said = without(body)
    TestRunner:assertEqual(bare, plain, what .. ": not a word of the text is changed")
    for name, page in body:gmatch(MARK .. "z(%l-)x") do
        TestRunner:assertEqual(name, tostring(of(figures(page))), what .. ": the page that begins there")
    end
    return said, body
end

TestRunner:test("each page by its printed number, whatever its place in the file", function()
    local doc = pdf(12, function(p) return p + 131 end)
    local ex = reader(doc)
    local said, body = checked("the whole of it", ex:getFullDocumentText(ANSWER).text, ex:getFullDocumentText({}).text,
        function(p) return p + 131 end)
    TestRunner:assertEqual(said, "132 133 134 135 136 137 138 139 140 141 142 143")
    TestRunner:assertEqual(body:sub(1, 14), "[p. 132] zbxbb")
    TestRunner:assertTrue(body:find(" zbxcai? ?%[p%. 133%] zcxbb") ~= nil, "in the middle of the sentence that goes on there")
    TestRunner:assertEqual(ex:getFullDocumentText({}).text:find("132", 1, true), nil, "the printed number itself is not in the text")
    -- up to a page, from one on, a part
    doc.page = 5
    ex = reader(doc)
    TestRunner:assertEqual((checked("up to the reader", ex:getBookText(ANSWER).text, ex:getBookText({}).text,
        function(p) return p + 131 end)), "132 133 134 135 136")
    TestRunner:assertEqual((checked("since page 5", ex:getBookTextRange(5 / 12, 8 / 12, ANSWER).text,
        ex:getBookTextRange(5 / 12, 8 / 12, {}).text, function(p) return p + 131 end)), "137 138 139")
    TestRunner:assertEqual((checked("a part", ex:getPageRangeText(9, 10, ANSWER).text, ex:getPageRangeText(9, 10, {}).text,
        function(p) return p + 131 end)), "140 141")
end)

TestRunner:test("a page without a number, a blank one, and a part none of whose pages has one", function()
    -- (a chapter's first page, 6, has none printed; page 9 is blank)
    local doc = pdf(12, function(p) return p ~= 6 and p + 131 end, { blank = 9 })
    local ex = reader(doc)
    TestRunner:assertEqual((checked("the whole of it", ex:getFullDocumentText(ANSWER).text, ex:getFullDocumentText({}).text,
        function(p) return p + 131 end)), "132 133 134 135 136 137 138 139 141 142 143")
    TestRunner:assertEqual((checked("page 6 alone", ex:getPageRangeText(6, 6, ANSWER).text, ex:getPageRangeText(6, 6, {}).text,
        function(p) return p + 131 end)), "137", "by the pages beside it")
end)

TestRunner:test("a document that prints none, and one whose numbers begin again: KOReader's count", function()
    local doc = pdf(8)
    local ex = reader(doc)
    TestRunner:assertEqual((checked("none", ex:getFullDocumentText(ANSWER).text, ex:getFullDocumentText({}).text,
        function(p) return p end)), "1 2 3 4 5 6 7 8")
    TestRunner:assertEqual((checked("a part of it", ex:getPageRangeText(4, 5, ANSWER).text, ex:getPageRangeText(4, 5, {}).text,
        function(p) return p end)), "4 5")
    doc = pdf(16, function(p) return (p - 1) % 8 + 1 end)
    ex = reader(doc)
    TestRunner:assertEqual((checked("two papers", ex:getFullDocumentText(ANSWER).text, ex:getFullDocumentText({}).text,
        function(p) return p end)), "1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16")
end)

TestRunner:test("a word broken over a page's end is whole, and stands on the page where it begins", function()
    -- (a hyphen at the end of the page; a name with a hyphen of its own)
    local doc = pdf(6, function(p) return p + 10 end, { last = { [2] = "ferry-", [3] = "Anglo-" }, first = { [3] = "keepers", [4] = "Saxon" } })
    local ex = reader(doc)
    local got = ex:getFullDocumentText(ANSWER).text
    local plain = ex:getFullDocumentText({}).text
    TestRunner:assertTrue(plain:find("ferrykeepers", 1, true) ~= nil, "(the word is joined)")
    checked("broken words", got, plain, function(p) return p + 10 end)
    TestRunner:assertTrue(got:find("[p. 13] ferrykeepers ", 1, true) ~= nil, "before the whole of it")
    TestRunner:assertTrue(got:find("[p. 14] Anglo-Saxon ", 1, true) ~= nil, "a name's too")
end)

TestRunner:test("one page alone, and a text MuPDF lays out itself, have no page to name", function()
    local ex = reader(pdf(1, function() return 5 end))
    TestRunner:assertEqual(ex:getFullDocumentText(ANSWER).text, ex:getFullDocumentText({}).text)
    local doc = pdf(6)
    doc.is_reflowable = true
    ex = reader(doc)
    TestRunner:assertEqual(ex:getFullDocumentText(ANSWER).text, ex:getFullDocumentText({}).text, "a text file in MuPDF")
end)

TestRunner:test("a scan's text stays the nothing it is", function()
    local doc = pdf(4)
    function doc.getPageText() return {} end
    local got = reader(doc):getFullDocumentText(ANSWER)
    TestRunner:assertEqual(got.text .. "|" .. got.char_count, "|0")
end)

TestRunner:test("with its chapters: a chapter's line stands before the number of the page it goes on on", function()
    local toc = { { title = "One", depth = 1, page = 1 }, { title = "Two", depth = 1, page = 4 } }
    local doc = pdf(30, function(p) return p + 100 end)
    local ex = reader(doc, toc)
    local got = ex:getFullDocumentText(ANSWER).text
    local lines = select(2, got:gsub("%[%w+, continued%]\n", ""))
    TestRunner:assertTrue(lines >= 2, "chapter lines: " .. lines)
    TestRunner:assertEqual(got:find("\n%[%w+, continued%]\n%[p%. ") ~= nil or got:find("continued%]\nz") ~= nil, true, "a line of its own")
    checked("both", (got:gsub("%[%w+, continued%]\n", "")), ex:getFullDocumentText({}).text, function(p) return p + 100 end)
    got = ex:getPageRangeText(7, 9, ANSWER).text
    TestRunner:assertEqual(got:sub(#PageMarks.ABOUT + 3, #PageMarks.ABOUT + 14), "[p. 107] zhx", "a text of one chapter needs no line that says which")
end)

TestRunner:test("cut by Max Text Characters: the notice, the line, and the first whole page after the cut", function()
    local doc = pdf(12, function(p) return p + 131 end)
    local all = #reader(doc):getFullDocumentText(ANSWER).text
    local got = reader(doc, nil, { max_book_text_chars = math.floor(all / 2) }):getFullDocumentText({ marks = "answer" })
    TestRunner:assertEqual(got.truncated, true)
    local notice, rest = got.text:match("^(%[Document text covers[^\n]*%])\n\n(.*)$")
    TestRunner:assertTrue(notice ~= nil, "the notice first")
    TestRunner:assertEqual(rest:sub(1, #PageMarks.ABOUT + 2), PageMarks.ABOUT .. "\n\n")
    TestRunner:assertTrue(rest:sub(#PageMarks.ABOUT + 3):find("^" .. MARK .. "z%l-xbb ") ~= nil,
        "then a page from its beginning: " .. rest:sub(#PageMarks.ABOUT + 3, #PageMarks.ABOUT + 30))
end)

TestRunner:test("the text up to the reader's page, sent again further on, begins with the very same bytes", function()
    -- (what a provider has kept of the first request counts for the second only that far)
    local toc = { { title = "One", depth = 1, page = 1 }, { title = "Two", depth = 1, page = 4 }, { title = "Three", depth = 1, page = 19 } }
    local doc = pdf(30, function(p) return p % 5 ~= 0 and p + 100 end)
    local whole = reader(doc, toc):getFullDocumentText(ANSWER).text
    for page = 4, 29 do
        doc.page = page
        local got = reader(doc, toc):getBookText(ANSWER).text
        TestRunner:assertEqual(got, whole:sub(1, #got), "up to page " .. page)
    end
end)

-- A reflowable document --------------------------------------------------------------------------------------

print("\n  [In a reflowable document]")

local function paragraphs(name, count)
    local out = {}
    for i = 1, count do
        out[i] = name .. "_" .. i .. " " .. ("the keeper of the ferry said nothing of it, "):rep(6) .. "and so it was left.\n"
    end
    return table.concat(out)
end
-- A book of `count` paragraphs with a stable number every `every` bytes, `label(i)` its words
local function numbered(count, every, label, size)
    local text = paragraphs("p", count)
    local doc = Doc.new(text, Doc.cuts(text, { 0 }, size or 1500))
    local map = {}
    for i = 1, math.floor(#text / every) do
        local at = (i - 1) * every + 40
        map[i] = { label = label and label(i) or tostring(i + 6), xpointer = Doc.pointer(at), page = doc:getPageFromXPointer(Doc.pointer(at)) }
    end
    function doc.hasPageMap() return map[1] ~= nil end
    function doc.getPageMap() return map end
    return doc, text, map
end
local function named(got)
    TestRunner:assertEqual(got:sub(1, #PageMarks.ABOUT + 2), PageMarks.ABOUT .. "\n\n", "the line about them first")
    return without(got:sub(#PageMarks.ABOUT + 3))
end

TestRunner:test("by its stable page numbers, in any size, the text the same to the last byte", function()
    local want
    for _i, size in ipairs({ 900, 1500, 4000 }) do
        local doc, text = numbered(40, 2000, nil, size)
        local got, said = named(reader(doc):getFullDocumentText(ANSWER).text)
        TestRunner:assertEqual(got, text, "size " .. size)
        want = want or said
        TestRunner:assertEqual(said, want, "size " .. size)
        TestRunner:assertEqual(said:match("^7 8 9 10 11"), "7 8 9 10 11")
    end
end)

TestRunner:test("a part that begins in the middle of a page has that page's number first", function()
    local doc = numbered(40, 2000)
    local ex, total = reader(doc), doc.info.number_of_pages
    for from = 1, total - 1 do
        local got, said = named(ex:getBookTextRange(from / total, 1, ANSWER).text)
        TestRunner:assertEqual(got, ex:getBookTextRange(from / total, 1, {}).text, "from page " .. from)
        local at = tonumber(doc:getPageXPointer(from + 0):match("%d+"))
        local page = math.floor((at - 40) / 2000) + 1
        if page >= 1 then TestRunner:assertEqual(said:match("^%S+"), tostring(page + 6), "from page " .. from) end
    end
end)

TestRunner:test("the text up to the reader's place, sent again further on, begins with the very same bytes", function()
    for _i, stable in ipairs({ true, false }) do
        local doc, text = numbered(60, 2000)
        if not stable then function doc.hasPageMap() return false end end
        local toc = {}
        for c, paragraph in ipairs({ 1, 9, 27, 41 }) do
            local at = text:find("p_" .. paragraph .. " ", 1, true) - 1
            toc[c] = { title = "Chapter " .. c, depth = 1, xpointer = Doc.pointer(at), page = doc:getPageFromXPointer(Doc.pointer(at)) }
        end
        local whole = reader(doc, toc):getFullDocumentText(ANSWER).text
        TestRunner:assertTrue(whole:find("\n[Chapter 2, continued]\n", 1, true) ~= nil and (whole:find("[p. 9] ", 1, true) ~= nil) == stable)
        -- (from the first line that says its place on: before that there is none about them either)
        local seen = 0
        for page = 2, doc.info.number_of_pages do
            doc.page = page
            local got = reader(doc, toc):getBookText(ANSWER).text
            if got:sub(1, 1) == "[" then
                seen = seen + 1
                TestRunner:assertEqual(got, whole:sub(1, #got), "up to page " .. page)
            end
        end
        TestRunner:assertTrue(seen >= doc.info.number_of_pages - 6, "texts looked at: " .. seen)
    end
end)

TestRunner:test("before the word a page begins in, never inside one", function()
    local doc, text = numbered(40, 2000)
    local got = reader(doc):getFullDocumentText(ANSWER).text:sub(#PageMarks.ABOUT + 3)
    for before in got:gmatch("(.)" .. MARK) do
        TestRunner:assertTrue(before:find("%s") ~= nil, "after [" .. before .. "]")
    end
    TestRunner:assertTrue(#text > 0)
end)

TestRunner:test("a page is called what KOReader calls it: 'Page 12' is 12, a number twice is no number", function()
    local doc = numbered(40, 2000, function(i) return "Page " .. i end)
    local _bare, said = named(reader(doc):getFullDocumentText(ANSWER).text)
    TestRunner:assertEqual(said:match("^1 2 3 4 5"), "1 2 3 4 5")
    doc = numbered(40, 2000, function(i) return i < 4 and ("ii" .. i) or "[A-" .. i .. "]" end)
    _bare, said = named(reader(doc):getFullDocumentText(ANSWER).text)
    TestRunner:assertEqual(said:match("^ii1 ii2 ii3  ?A%-4"), "ii1 ii2 ii3 A-4", "names of any kind, without brackets")
    -- several books in one file: page 3 could be either
    local text
    doc, text = numbered(40, 2000, function(i) return tostring((i - 1) % 4 + 1) end)
    TestRunner:assertEqual(reader(doc):getFullDocumentText(ANSWER).text, text, "no numbers and no line about them")
end)

TestRunner:test("whatever is wrong with a file's page numbers, its text goes out", function()
    local doc, text, map = numbered(60, 2000)
    map[3].xpointer, map[5].page, map[7].xpointer = "nowhere", 1, nil
    local got, said = named(reader(doc):getFullDocumentText(ANSWER).text)
    TestRunner:assertEqual(got, text)
    -- (the page before the one whose place nobody knows ends nowhere: it goes with it)
    TestRunner:assertEqual(said, "7 10 12 14")
    local marked = reader(doc):getFullDocumentText(ANSWER).text:sub(#PageMarks.ABOUT + 3)
    for before, name in marked:gmatch("()" .. MARK) do
        local stands = #without(marked:sub(1, before - 1))
        local should = (tonumber(name) - 7) * 2000 + 40
        TestRunner:assertTrue(stands <= should + 1 and should - stands < 12, name .. " stands at " .. stands .. ", its page begins at " .. should)
    end
    function doc.getPageMap() error("a page map that cannot be read") end
    TestRunner:assertEqual(reader(doc):getFullDocumentText(ANSWER).text, text, "a list that cannot be read")
    doc, text = numbered(40, 2000)
    local plain = doc.getTextFromXPointers
    function doc:getTextFromXPointers(a, b)
        if self.once then error("a page that cannot be read") end
        self.once = true
        return plain(self, a, b)
    end
    TestRunner:assertEqual(reader(doc):getFullDocumentText(ANSWER).text, text, "a page that cannot be read")
end)

TestRunner:test("with pages hidden: each run of the others has its numbers", function()
    local doc = numbered(40, 2000)
    function doc.hasHiddenFlows() return true end
    function doc.getPageFlow(_self, page) return page >= 3 and page <= 5 and 1 or 0 end
    function doc.getTotalPagesInFlow() return doc.info.number_of_pages - 3 end
    function doc.getPageNumberInFlow(_self, page) return page > 5 and page - 3 or page end
    local ex = reader(doc)
    local got, said = named(ex:getFullDocumentText(ANSWER).text)
    TestRunner:assertEqual(got, ex:getFullDocumentText({}).text)
    TestRunner:assertEqual(said:match("^7 8 "), "7 8 ")
    TestRunner:assertTrue(select(2, said:gsub("%S+", "")) >= 4, said)
end)

-- Without page numbers ---------------------------------------------------------------------------------------

print("\n  [A document without page numbers]")

local function novel(lengths)
    local text, toc = "The title page of it.\n", {}
    for c, count in ipairs(lengths) do
        toc[c] = { title = "Chapter " .. c, depth = 1, xpointer = Doc.pointer(#text) }
        text = text .. "CHAPTER " .. c .. "\n" .. paragraphs("p" .. c, count)
    end
    local doc = Doc.new(text, Doc.cuts(text, { 0 }, 1500))
    for _i, entry in ipairs(toc) do entry.page = doc:getPageFromXPointer(entry.xpointer) end
    return doc, toc, text
end

TestRunner:test("has its chapters, with the same rule for them", function()
    local doc, toc, text = novel({ 40, 30, 30 })
    local got = reader(doc, toc):getFullDocumentText(ANSWER).text
    TestRunner:assertEqual(got:sub(1, #ChapterMarks.ABOUT + 2), ChapterMarks.ABOUT .. "\n\n")
    TestRunner:assertEqual((got:sub(#ChapterMarks.ABOUT + 3):gsub("%[[^\n]-, continued%]\n", "")), text)
    TestRunner:assertEqual(got:find("[p. ", 1, true), nil)
    -- one chapter of it, as a chat about a chapter sends it
    local ex = reader(doc, toc)
    local function section(from) return { marks = "answer", starts_at = toc[from], ends_at = toc[from + 1] } end
    local one = ex:getPageRangeText(toc[1].page, toc[2].page, section(1)).text
    TestRunner:assertEqual(one:sub(1, 9), "CHAPTER 1", "a text of one chapter: neither the lines nor the rule")
    TestRunner:assertEqual(one:find("continued", 1, true), nil)
end)

TestRunner:test("nor chapters: the text as it is", function()
    local doc, _toc, text = novel({ 40, 30 })
    TestRunner:assertEqual(reader(doc):getFullDocumentText(ANSWER).text, text)
end)

-- Whose text has them -----------------------------------------------------------------------------------------

print("\n  [Whose text has them]")

TestRunner:test("an action's whose answer is read: from the pages of the file to the words of the request", function()
    local MessageBuilder = require("koassistant.request.message_builder")
    local doc = pdf(12, function(p) return p + 131 end)
    doc.page = 12
    local function sent(action, scope)
        action = setmetatable({ _section_scope = scope }, { __index = action })
        local data = reader(doc):extractForAction(action)
        data._source_mode = "full_text"
        return MessageBuilder.build({ prompt = { prompt = action.prompt }, context = "book", data = data })
    end
    local got = sent(Actions.getById("summarize_full_document"))
    TestRunner:assertTrue(got:find("\nFull document:\n" .. PageMarks.ABOUT .. "\n\n[p. 132] zbxbb", 1, true) ~= nil, "the whole of it")
    TestRunner:assertTrue(got:find(" [p. 143] zbcxbb", 1, true) ~= nil)
    local section = { label = "The Quay", page_summary = "pp 3–4", start_page = 3, end_page = 4 }
    got = sent(Actions.getById("key_arguments"), section)
    TestRunner:assertTrue(got:find('Text of section "The Quay":\n' .. PageMarks.ABOUT .. "\n\n[p. 134] zdxbb", 1, true) ~= nil,
        "a section, without KOReader's count of its pages")
    got = sent(Actions.getById("quiz"), section)
    TestRunner:assertTrue(got:find('Text of section "The Quay" (pp 3–4):\nzdxbb', 1, true) ~= nil, "a quiz has none")
    got = sent({ use_book_text = true, prompt = "What of the toll?\n\n{full_document_section}" })
    TestRunner:assertTrue(got:find(PageMarks.ABOUT, 1, true) ~= nil, "the reader's own action")
    for _i, id in ipairs({ "xray", "recap" }) do
        local data = reader(doc):extractForAction(Actions.getById(id))
        TestRunner:assertEqual(data.book_text:sub(1, 5), "zbxbb", id .. ": no page numbers")
    end
end)

TestRunner:test("a message's that takes a part of the text along", function()
    local doc = pdf(12, function(p) return p + 131 end)
    doc.page = 8
    local ui = { document = doc, toc = { toc = {} }, view = { state = { page = 8 } } }
    local BookPart = require("koassistant.ui.book_part")
    local function part(pick) return BookPart.read(pick, { ui = ui, features = {} }).text end
    TestRunner:assertEqual(part({ kind = "full" }):sub(1, #PageMarks.ABOUT + 16), PageMarks.ABOUT .. "\n\n[p. 132] zbxbb")
    TestRunner:assertTrue(part({ kind = "to_position" }):find("[p. 139] zixbb", 1, true) ~= nil, "up to the reader")
end)

TestRunner:test("nobody else's: a page to translate, a run of pages for a search or a count", function()
    local doc = pdf(12, function(p) return p + 131 end)
    local ex = reader(doc)
    for _i, got in ipairs({ ex:getFullDocumentText().text, ex:getBookText().text, ex:getBookTextRange(0, 1).text,
            ex:getPageRangeText(2, 3).text, FixedPage.rangeText(doc, 1, 12), FixedPage.text(doc, 3) }) do
        TestRunner:assertTrue(#got > 100 and not got:find("[p. ", 1, true), "text " .. _i)
    end
end)

package.loaded["docsettings"], _G.G_reader_settings, package.loaded["device"] = kept_docsettings, kept_settings, kept_device
local mine = {}
for name in pairs(package.loaded) do
    if name:match("^koassistant%.") then mine[#mine + 1] = name end
end
for _i, name in ipairs(mine) do package.loaded[name] = nil end
for name, mod in pairs(loaded_before) do package.loaded[name] = mod end

return TestRunner:summary()
