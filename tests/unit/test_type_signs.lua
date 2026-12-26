--[[
What a text's own file says it is (koassistant/books/type_signs.lua, B973): each sign, and next to
it what looks like one and is none, since a paper and an article lose their spoiler protection.

- arXiv: the number down the side of the first page, old and new, and the one a file is named after
- a paper's first page: "Abstract" as a heading, what the archives of papers print
- saved from the web: KOReader's Wikipedia page, a read-later service, the news downloader
- a book's number: an ISBN, a shop's, a library's; a series

What follows from a sign: test_work_type.lua. How the first page is read and what is kept:
test_doi_resolver.lua.

Run: lua tests/unit/test_type_signs.lua  (or lua tests/run_tests.lua --unit)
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
local TestRunner = require("test_runner"):new()
local function test(name, fn) TestRunner:test(name, fn) end
local function eq(got, want, msg) TestRunner:assertEqual(got, want, msg) end

print("Running: test_type_signs")
local Signs = require("koassistant.books.type_signs")

print("\n  [arXiv]")

test("the number down the side of the first page, whatever stands around it", function()
    local texts = {
        ["arXiv:2201.11903v6 [cs.CL] 10 Jan 2023"] = "2201.11903",
        ["arXiv:0704.0001v2 [hep-ph] 24 Jul 2007 Calculation of cross sections"] = "0704.0001",
        ["Systems (NeurIPS 2022). arXiv:1706.03762v7 [cs.CL] 2 Aug 2023"] = "1706.03762",
        ["arXiv:hep-th/9711200v3 22 Jan 1998 The Large N Limit"] = "hep-th/9711200",
        ["arXiv:math/0406342v1 [math.RA] 17 Jun 2004"] = "math/0406342",
        ["arXiv:cond-mat/0211034v1 [cond-mat.mes-hall] 3 Nov 2002"] = "cond-mat/0211034",
        -- after a number that the text only names
        ["builds on arXiv:1412.6980 and arXiv:1409.0473v7 [cs.CL]. arXiv:1706.03762v7 [cs.CL] 2 Aug 2023"] = "1706.03762",
    }
    for text, number in pairs(texts) do eq(Signs.arxivDOI(text), "10.48550/arXiv." .. number, text) end
    for _idx, text in ipairs({ "see arXiv:1706.03762 for the details", "arXiv:1706.03762v7 (2023)", "arXiv:1409.0473v7 [cs.CL]",
        "arXiv: 2201.11903v6 [cs.CL] 10 Jan 2023", "arXiv:22011.903v6 [cs.CL] 10 Jan 2023", "" }) do
        eq(Signs.arxivDOI(text), nil, text)
    end
    eq(Signs.arxivDOI(nil), nil)
    eq(Signs.isArxiv("10.48550/arXiv.2201.11903"), true); eq(Signs.isArxiv("10.48550/ARXIV.2201.11903"), true)
    eq(Signs.isArxiv("10.1000/182"), false); eq(Signs.isArxiv(nil), false); eq(Signs.isArxiv(false), false)
end)

test("the number a file is named after; a year, a date or another number is none", function()
    local names = {
        ["2201.11903v6.pdf"] = "2201.11903", ["2201.11903.pdf"] = "2201.11903", ["0704.0001v2.pdf"] = "0704.0001",
        ["1412.6980.pdf"] = "1412.6980", ["1501.00001.pdf"] = "1501.00001", ["[2201.11903] Chains of Thought.pdf"] = "2201.11903",
        ["2201.11903 Chains of Thought.epub"] = "2201.11903", ["arXiv-2201.11903v6.pdf"] = "2201.11903",
        ["Chains of Thought (arXiv 2201.11903).pdf"] = "2201.11903", ["10.48550_arXiv.2201.11903.pdf"] = "2201.11903",
        ["arxiv.org_pdf_2201.11903v6.pdf"] = "2201.11903", ["2201.11903"] = "2201.11903",
    }
    for name, number in pairs(names) do
        eq(Signs.arxivDOIOfName("/mnt/onboard/1912.00001/" .. name), "10.48550/arXiv." .. number, name)
    end
    for _idx, name in ipairs({ "1984.epub", "1999.12345 days.epub", "2001.1234.pdf", "2201.119031.pdf", "2023.10.05 notes.epub",
        "0512.0001.pdf", "0612.0001.pdf", "3.1416.epub", "Report 2201.11903.pdf", "9789.12345.pdf", "2213.12345.pdf", "" }) do
        eq(Signs.arxivDOIOfName("/books/" .. name), nil, name)
    end
    eq(Signs.arxivDOIOfName(nil), nil)
end)

print("\n  [a paper's first page]")

test("Abstract as a heading: alone, letter by letter, or before the text goes on in its line", function()
    for _idx, line in ipairs({ "Abstract", "ABSTRACT", "  Abstract  ", "Abstract.", "Abstract:", "A B S T R A C T", "a b s t r a c t",
        "Abstract. We explore how", "Abstract: This paper", "ABSTRACT: The toll", "Abstract\226\128\148We propose", "Abstract \226\128\147 In this",
        "Abstract-In this paper", "Abstract -- We show" }) do
        eq(Signs.isPapersPage({ "A Title", line, "We explore how the toll is counted." }), true, line)
    end
    for _idx, line in ipairs({ "Abstract art is what he sold.", "Abstracts", "ABSTRACTS OF THE MEETING", "The abstract", "abstract.",
        "abstract", "Abstract Expressionism", "abstract. He went on", "Abstraction", "Abstract-minded people", "", "A" }) do
        eq(Signs.isPapersPage({ "A Title", line }), false, line)
    end
    eq(Signs.isPapersPage({}), false)
end)

test("what the archives of papers print on what they hand out", function()
    for _idx, line in ipairs({ "Stable URL: https://www.jstor.org/stable/2846135", "Electronic copy available at: https://ssrn.com/abstract=1234567",
        "See discussions, stats, and author profiles for this publication at: https://www.researchgate.net/publication/228372142",
        "HAL Id: hal-01234567" }) do
        eq(Signs.isPapersPage({ "A Title", line }), true, line)
    end
    eq(Signs.isPapersPage({ "Read more at https://www.example.org/stable/2846135", "his HAL Id: none" }), false)
end)

print("\n  [saved from the web]")

test("KOReader's own ways to save a page, by what they write into the file or its name", function()
    for _idx, ids in ipairs({ "wikipedia_en_342342_1261111111", "wikipedia_zh-min-nan_12_345", "urn:wallabag:9b1deb4d3b7d" }) do
        eq(Signs.fromTheWeb({ identifiers = ids }, "/books/A Title.epub"), true, ids)
    end
    for _idx, name in ipairs({ "[w-id_1234] A Title.epub", "[rw-id_01hxyz] A Title.html", "26-12-24_08-15_A Title.epub" }) do
        eq(Signs.fromTheWeb(nil, "/books/" .. name), true, name)
    end
    for _idx, name in ipairs({ "A Title.epub", "[1234] A Title.epub", "26-12-24 A Title.epub", "[w-id_1234]/A Title.epub",
        "2026-12-24_08-15_A Title.epub", "Wikipedia.epub" }) do
        eq(Signs.fromTheWeb({ identifiers = "urn:uuid:9b1deb4d", authors = "Wikipedia Jones" }, "/books/" .. name), false, name)
    end
    eq(Signs.fromTheWeb(nil, nil), false); eq(Signs.fromTheWeb({}, "/books/"), false)
end)

print("\n  [a book's number]")

test("an ISBN, a shop's or a library's own number, a series", function()
    for _idx, ids in ipairs({ "ISBN:9780141439600", "isbn: 978-602-123-456-7", "urn:isbn:978-0-14-143960-0", "9780141439600", "978-0-14-143960-0",
        "0306406152", "0-306-40615-2", "080442957X", "MOBI-ASIN:B00ABCDEFG", "ASIN:B00ABCDEFG", "amazon_uk:B00ABCDEFG", "AMAZON:0141439602",
        "GOODREADS:1234567", "google:abcdefghijkl", "http://www.gutenberg.org/11", "URI:http://www.gutenberg.org/132",
        "https://standardebooks.org/ebooks/jane-austen/emma",
        "calibre:123\nuuid:9b1deb4d-3b7d-4bad-9bdd-2b0d7b3dcb6d\n ISBN:9780141439600 " }) do
        eq(Signs.hasBookNumber({ identifiers = ids }), true, ids)
    end
    eq(Signs.hasBookNumber({ series = "The Crossing" }), true)
    for _idx, ids in ipairs({ "", "urn:uuid:9b1deb4d-3b7d-4bad-9bdd-2b0d7b3dcb6d", "calibre:123", "9780141439601", "0306406153", "1234567",
        "MOBI-ASIN:9b1deb4d-3b7d-4bad-9bdd-2b0d7b3dcb6d", "ISBN:", "koa-test-lamp", "http://www.gutenberg.org/", "wikipedia_en_342342_1261111111" }) do
        eq(Signs.hasBookNumber({ identifiers = ids }), false, ids)
    end
    eq(Signs.hasBookNumber(nil), false); eq(Signs.hasBookNumber({}), false); eq(Signs.hasBookNumber({ series = " " }), false)
end)

TestRunner:summary()
return TestRunner.failed == 0
