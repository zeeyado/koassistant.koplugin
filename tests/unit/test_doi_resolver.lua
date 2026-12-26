-- Unit tests for koassistant/books/doi_resolver.lua
-- Tests DOI matching, extraction from metadata, page text parsing, and resolution
-- No API calls - pure logic testing

-- Setup paths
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
end
setupPaths()

require("mock_koreader")

-- Simple test framework
local TestRunner = {
    passed = 0,
    failed = 0,
}

function TestRunner:suite(name)
    print(string.format("\n  [%s]", name))
end

function TestRunner:test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        self.passed = self.passed + 1
        print(string.format("    ✓ %s", name))
    else
        self.failed = self.failed + 1
        print(string.format("    ✗ %s", name))
        print(string.format("      Error: %s", tostring(err)))
    end
end

function TestRunner:assertEqual(actual, expected, msg)
    if actual ~= expected then
        error(string.format("%s: expected %q, got %q",
            msg or "assertEqual", tostring(expected), tostring(actual)))
    end
end

function TestRunner:assertNil(value, msg)
    if value ~= nil then
        error(string.format("%s: expected nil, got %q", msg or "assertNil", tostring(value)))
    end
end

function TestRunner:assertNotNil(value, msg)
    if value == nil then
        error(string.format("%s: expected non-nil", msg or "assertNotNil"))
    end
end

-- Load module under test
local DOIResolver = require("koassistant.books.doi_resolver")

print("")
print(string.rep("=", 50))
print("  Unit Tests: koassistant/books/doi_resolver.lua")
print(string.rep("=", 50))

-- ============================================================
-- matchDOI()
-- ============================================================

TestRunner:suite("matchDOI — basic patterns")

TestRunner:test("standard DOI with 4-digit registrant", function()
    TestRunner:assertEqual(DOIResolver.matchDOI("doi:10.1234/abc.def"), "10.1234/abc.def")
end)

TestRunner:test("standard DOI with 5-digit registrant", function()
    TestRunner:assertEqual(DOIResolver.matchDOI("10.12345/some-article"), "10.12345/some-article")
end)

TestRunner:test("DOI with 9-digit registrant", function()
    TestRunner:assertEqual(DOIResolver.matchDOI("10.123456789/x"), "10.123456789/x")
end)

TestRunner:test("DOI embedded in URL", function()
    TestRunner:assertEqual(
        DOIResolver.matchDOI("http://dx.doi.org/10.1098/rstb.2013.0299"),
        "10.1098/rstb.2013.0299"
    )
end)

TestRunner:test("DOI embedded in citation text", function()
    TestRunner:assertEqual(
        DOIResolver.matchDOI("NeuroImage, 270 (2023) 119955. doi:10.1016/j.neuroimage.2023.119955"),
        "10.1016/j.neuroimage.2023.119955"
    )
end)

TestRunner:test("DOI with complex suffix", function()
    TestRunner:assertEqual(
        DOIResolver.matchDOI("10.1073/pnas.0602173103"),
        "10.1073/pnas.0602173103"
    )
end)

TestRunner:suite("matchDOI — trailing punctuation stripping")

TestRunner:test("strips trailing period", function()
    TestRunner:assertEqual(DOIResolver.matchDOI("10.1234/abc."), "10.1234/abc")
end)

TestRunner:test("strips trailing comma", function()
    TestRunner:assertEqual(DOIResolver.matchDOI("10.1234/abc,"), "10.1234/abc")
end)

TestRunner:test("strips trailing semicolon", function()
    TestRunner:assertEqual(DOIResolver.matchDOI("10.1234/abc;"), "10.1234/abc")
end)

TestRunner:test("strips trailing closing paren", function()
    TestRunner:assertEqual(DOIResolver.matchDOI("(doi:10.1234/abc)"), "10.1234/abc")
end)

TestRunner:test("strips trailing closing bracket", function()
    TestRunner:assertEqual(DOIResolver.matchDOI("[10.1234/abc]"), "10.1234/abc")
end)

TestRunner:test("strips multiple trailing punctuation", function()
    TestRunner:assertEqual(DOIResolver.matchDOI("10.1234/abc.)."), "10.1234/abc")
end)

TestRunner:test("strips what a web address carries after a DOI", function()
    TestRunner:assertEqual(
        DOIResolver.matchDOI("https://www.jstor.org/stable/10.2307/2846135?seq=1&cid=pdf-reference#references_tab_contents"),
        "10.2307/2846135"
    )
    TestRunner:assertEqual(DOIResolver.matchDOI("https://doi.org/10.1234/abc.?ref=x)"), "10.1234/abc")
end)

TestRunner:test("preserves internal periods", function()
    TestRunner:assertEqual(
        DOIResolver.matchDOI("10.1016/j.neuroimage.2023.119955"),
        "10.1016/j.neuroimage.2023.119955"
    )
end)

TestRunner:suite("matchDOI — edge cases and nil handling")

TestRunner:test("returns nil for nil input", function()
    TestRunner:assertNil(DOIResolver.matchDOI(nil))
end)

TestRunner:test("returns nil for empty string", function()
    TestRunner:assertNil(DOIResolver.matchDOI(""))
end)

TestRunner:test("returns nil for text without DOI", function()
    TestRunner:assertNil(DOIResolver.matchDOI("This is just regular text"))
end)

TestRunner:test("returns nil for citation-format string (no DOI)", function()
    -- Royal Society puts citation format in Subject, not DOI
    TestRunner:assertNil(DOIResolver.matchDOI("Phil. Trans. R. Soc. B 2014.369:20130299"))
end)

TestRunner:test("returns nil for short registrant (3 digits)", function()
    TestRunner:assertNil(DOIResolver.matchDOI("10.123/too-short"))
end)

TestRunner:test("returns first DOI when multiple present", function()
    local result = DOIResolver.matchDOI("10.1234/first 10.5678/second")
    TestRunner:assertEqual(result, "10.1234/first")
end)

TestRunner:test("handles DOI at end of string", function()
    TestRunner:assertEqual(
        DOIResolver.matchDOI("see 10.1234/end-of-string"),
        "10.1234/end-of-string"
    )
end)

TestRunner:suite("matchDOI — real-world DOI formats")

TestRunner:test("Elsevier DOI", function()
    TestRunner:assertEqual(
        DOIResolver.matchDOI("10.1016/j.neuroimage.2023.119955"),
        "10.1016/j.neuroimage.2023.119955"
    )
end)

TestRunner:test("Royal Society DOI", function()
    TestRunner:assertEqual(
        DOIResolver.matchDOI("10.1098/rstb.2013.0299"),
        "10.1098/rstb.2013.0299"
    )
end)

TestRunner:test("Wiley DOI with eLocator", function()
    TestRunner:assertEqual(
        DOIResolver.matchDOI("10.1111/cogs.13230"),
        "10.1111/cogs.13230"
    )
end)

TestRunner:test("ACL Anthology DOI", function()
    TestRunner:assertEqual(
        DOIResolver.matchDOI("10.18653/v1/2020.acl-main.463"),
        "10.18653/v1/2020.acl-main.463"
    )
end)

TestRunner:test("PNAS DOI", function()
    TestRunner:assertEqual(
        DOIResolver.matchDOI("10.1073/pnas.0602173103"),
        "10.1073/pnas.0602173103"
    )
end)

TestRunner:test("Cambridge DOI with S-prefix", function()
    TestRunner:assertEqual(
        DOIResolver.matchDOI("10.1017/S0140525X0999094X"),
        "10.1017/S0140525X0999094X"
    )
end)

-- ============================================================
-- extractDOI()
-- ============================================================

TestRunner:suite("extractDOI — metadata field priority")

TestRunner:test("extracts from identifiers (highest priority)", function()
    local result = DOIResolver.extractDOI({
        identifiers = "doi:10.1234/from-identifiers",
        description = "doi:10.1234/from-description",
        keywords = "doi:10.1234/from-keywords",
    })
    TestRunner:assertEqual(result, "10.1234/from-identifiers")
end)

TestRunner:test("falls back to description when no identifiers", function()
    local result = DOIResolver.extractDOI({
        description = "NeuroImage, 270 (2023) 119955. doi:10.1016/j.neuroimage.2023.119955",
    })
    TestRunner:assertEqual(result, "10.1016/j.neuroimage.2023.119955")
end)

TestRunner:test("falls back to keywords when no identifiers or description match", function()
    local result = DOIResolver.extractDOI({
        description = "Some text without a DOI",
        keywords = "keyword1; 10.5678/in-keywords",
    })
    TestRunner:assertEqual(result, "10.5678/in-keywords")
end)

TestRunner:test("returns nil when no fields contain DOI", function()
    TestRunner:assertNil(DOIResolver.extractDOI({
        description = "Phil. Trans. R. Soc. B 2014.369:20130299",
        keywords = "language; cognition; evolution",
    }))
end)

TestRunner:test("returns nil for nil doc_props", function()
    TestRunner:assertNil(DOIResolver.extractDOI(nil))
end)

TestRunner:test("returns nil for empty doc_props", function()
    TestRunner:assertNil(DOIResolver.extractDOI({}))
end)

TestRunner:test("handles missing fields gracefully", function()
    TestRunner:assertNil(DOIResolver.extractDOI({ title = "Some Book" }))
end)

-- ============================================================
-- readFirstPage()
-- ============================================================

TestRunner:suite("readFirstPage — page text extraction")

TestRunner:test("extracts DOI from string page text", function()
    local mock_doc = {
        getPageText = function(self, page)
            return "Header text doi:10.1098/rstb.2013.0299 footer text"
        end,
    }
    TestRunner:assertEqual(DOIResolver.readFirstPage(mock_doc), "10.1098/rstb.2013.0299")
end)

TestRunner:test("extracts DOI from structured PDF text (blocks/spans)", function()
    local mock_doc = {
        getPageText = function(self, page)
            return {
                { -- block 1
                    { word = "Research" },
                    { word = "Article" },
                },
                { -- block 2
                    { word = "doi:10.1016/j.neuroimage.2023.119955" },
                },
                { -- block 3
                    { word = "Published" },
                    { word = "2023" },
                },
            }
        end,
    }
    TestRunner:assertEqual(DOIResolver.readFirstPage(mock_doc), "10.1016/j.neuroimage.2023.119955")
end)

TestRunner:test("returns nil when page has no DOI", function()
    local mock_doc = {
        getPageText = function(self, page)
            return "Just regular text on page 1 without any identifier"
        end,
    }
    TestRunner:assertNil(DOIResolver.readFirstPage(mock_doc))
end)

TestRunner:test("returns nil when getPageText throws", function()
    local mock_doc = {
        getPageText = function(self, page)
            error("page extraction failed")
        end,
    }
    TestRunner:assertNil(DOIResolver.readFirstPage(mock_doc))
end)

TestRunner:test("returns nil when getPageText returns nil", function()
    local mock_doc = {
        getPageText = function(self, page)
            return nil
        end,
    }
    TestRunner:assertNil(DOIResolver.readFirstPage(mock_doc))
end)

TestRunner:test("returns nil for empty table page text", function()
    local mock_doc = {
        getPageText = function(self, page)
            return {}
        end,
    }
    TestRunner:assertNil(DOIResolver.readFirstPage(mock_doc))
end)

TestRunner:test("handles mixed block types (some without word field)", function()
    local mock_doc = {
        getPageText = function(self, page)
            return {
                { -- block with non-word entries
                    { x = 10, y = 20 },
                    { word = "10.1234/mixed-block" },
                },
            }
        end,
    }
    TestRunner:assertEqual(DOIResolver.readFirstPage(mock_doc), "10.1234/mixed-block")
end)

-- ============================================================
-- resolveDOI() — resolution order and caching
-- ============================================================

TestRunner:suite("resolveDOI — resolution order")

-- Mock doc_settings for testing cache behavior
local function makeMockSettings(data)
    local store = data or {}
    return {
        has = function(self, key)
            return store[key] ~= nil
        end,
        readSetting = function(self, key)
            return store[key]
        end,
        saveSetting = function(self, key, value)
            store[key] = value
        end,
        flush = function(self) end,
        _store = store,
    }
end

TestRunner:test("returns cached DOI from doc_settings", function()
    local settings = makeMockSettings({ koassistant_doi = "10.1234/cached" })
    local result = DOIResolver.resolveDOI(nil, nil, nil, settings)
    TestRunner:assertEqual(result, "10.1234/cached")
end)

TestRunner:test("returns nil for false sentinel (scanned, not found)", function()
    local settings = makeMockSettings({ koassistant_doi = false })
    local result = DOIResolver.resolveDOI(nil, nil, nil, settings)
    TestRunner:assertNil(result)
end)

TestRunner:test("metadata takes priority over text scan when both available", function()
    local doc_props = { description = "doi:10.1234/from-metadata" }
    local mock_doc = {
        getPageText = function(self, page)
            return "doi:10.5678/from-page-text"
        end,
    }
    local settings = makeMockSettings({})
    local result = DOIResolver.resolveDOI(nil, doc_props, mock_doc, settings)
    TestRunner:assertEqual(result, "10.1234/from-metadata")
end)

TestRunner:test("falls back to text scan when metadata has no DOI", function()
    local doc_props = { description = "No DOI here" }
    local mock_doc = {
        getPageText = function(self, page)
            return "doi:10.5678/from-page-text"
        end,
    }
    local settings = makeMockSettings({})
    local result = DOIResolver.resolveDOI(nil, doc_props, mock_doc, settings)
    TestRunner:assertEqual(result, "10.5678/from-page-text")
end)

TestRunner:test("returns nil when no sources have DOI and no document", function()
    local doc_props = { description = "No DOI" }
    local settings = makeMockSettings({})
    local result = DOIResolver.resolveDOI(nil, doc_props, nil, settings)
    TestRunner:assertNil(result)
    -- Should NOT cache false when no document (file browser gap)
    TestRunner:assertEqual(settings:has("koassistant_doi"), false, "should not cache without document")
end)

TestRunner:suite("resolveDOI — caching behavior")

TestRunner:test("caches DOI found from metadata", function()
    local doc_props = { identifiers = "10.1234/cached-from-meta" }
    local settings = makeMockSettings({})
    DOIResolver.resolveDOI(nil, doc_props, nil, settings)
    TestRunner:assertEqual(settings._store.koassistant_doi, "10.1234/cached-from-meta")
end)

TestRunner:test("caches DOI found from text scan", function()
    local mock_doc = {
        getPageText = function(self, page)
            return "doi:10.1234/cached-from-scan"
        end,
    }
    local settings = makeMockSettings({})
    DOIResolver.resolveDOI(nil, nil, mock_doc, settings)
    TestRunner:assertEqual(settings._store.koassistant_doi, "10.1234/cached-from-scan")
end)

TestRunner:test("caches false sentinel when text scan finds no DOI", function()
    local mock_doc = {
        getPageText = function(self, page)
            return "No DOI on this page"
        end,
    }
    local settings = makeMockSettings({})
    DOIResolver.resolveDOI(nil, nil, mock_doc, settings)
    TestRunner:assertEqual(settings._store.koassistant_doi, false, "should cache false sentinel")
end)

TestRunner:test("does not cache when no document and no metadata DOI", function()
    local settings = makeMockSettings({})
    DOIResolver.resolveDOI(nil, { description = "no doi" }, nil, settings)
    TestRunner:assertEqual(settings:has("koassistant_doi"), false, "should not cache")
end)

TestRunner:test("cache prevents re-scanning", function()
    local scan_count = 0
    local mock_doc = {
        getPageText = function(self, page)
            scan_count = scan_count + 1
            return "doi:10.1234/scan-once"
        end,
    }
    local settings = makeMockSettings({})
    -- First call: scans and caches
    DOIResolver.resolveDOI(nil, nil, mock_doc, settings)
    TestRunner:assertEqual(scan_count, 1)
    -- Second call: reads from cache
    DOIResolver.resolveDOI(nil, nil, mock_doc, settings)
    TestRunner:assertEqual(scan_count, 1, "should not re-scan")
end)

-- ============================================================
-- The signs of a paper beside a printed DOI (B973): arXiv's number, the heading
-- "Abstract"; what counts as one is test_type_signs.lua's
-- ============================================================

TestRunner:suite("the signs of a paper")

-- A PDF of one printed line per entry, and how often its first page was read
local function printed(lines)
    local doc = { reads = 0, file = "/books/a.pdf", info = { has_pages = true, number_of_pages = 12 } }
    function doc:getPageText()
        self.reads = self.reads + 1
        local out = {}
        for i, line in ipairs(lines) do
            local words, x = { x0 = 40, y0 = i * 20, x1 = 400, y1 = i * 20 + 12 }, 40
            for word in line:gmatch("%S+") do
                words[#words + 1] = { word = word, x0 = x, y0 = i * 20, x1 = x + 6 * #word, y1 = i * 20 + 12 }
                x = x + 6 * #word + 6
            end
            out[i] = words
        end
        return out
    end
    return doc
end

TestRunner:test("arXiv's number down the side is this paper's, before a DOI the page names", function()
    local doc = printed({ "A Study of Tolls", "It builds on doi:10.1234/another.one, arXiv:1412.6980 and others.",
        "arXiv:2201.11903v6 [cs.CL] 10 Jan 2023" })
    local settings = makeMockSettings({})
    TestRunner:assertEqual(DOIResolver.resolveDOI("/books/a.pdf", {}, doc, settings), "10.48550/arXiv.2201.11903")
    TestRunner:assertEqual(settings._store.koassistant_doi, "10.48550/arXiv.2201.11903")
end)

TestRunner:test("arXiv's number in the file's name, with no document at all; after the metadata's own DOI", function()
    local settings = makeMockSettings({})
    TestRunner:assertEqual(DOIResolver.resolveDOI("/books/2201.11903v6.pdf", {}, nil, settings), "10.48550/arXiv.2201.11903")
    TestRunner:assertEqual(settings._store.koassistant_doi, "10.48550/arXiv.2201.11903")
    TestRunner:assertEqual(DOIResolver.resolveDOI("/books/2201.11903v6.pdf", { identifiers = "doi:10.1234/its.own" }, nil,
        makeMockSettings({})), "10.1234/its.own")
end)

TestRunner:test("a paper's first page is kept beside the DOI, and looked at once", function()
    local doc = printed({ "A Study of Tolls", "Abstract", "We count the tolls of a river." })
    local settings = makeMockSettings({})
    TestRunner:assertNil(DOIResolver.resolveDOI("/books/a.pdf", {}, doc, settings))
    TestRunner:assertEqual(settings._store.koassistant_first_page, "paper")
    TestRunner:assertEqual(settings._store.koassistant_doi, false)
    DOIResolver.resolveDOI("/books/a.pdf", {}, doc, settings)
    TestRunner:assertEqual(doc.reads, 1, "one look for a book")
    -- a page that is no paper's
    settings, doc = makeMockSettings({}), printed({ "CHAPTER ONE", "The abstract idea of a toll had never crossed his mind." })
    DOIResolver.resolveDOI("/books/a.pdf", {}, doc, settings)
    TestRunner:assertEqual(settings._store.koassistant_first_page, false)
    DOIResolver.resolveDOI("/books/a.pdf", {}, doc, settings)
    TestRunner:assertEqual(doc.reads, 1)
end)

TestRunner:test("a book looked at by a version that knew the DOI alone is looked at once more", function()
    local doc = printed({ "A Study of Tolls", "ABSTRACT. We count the tolls of a river." })
    local settings = makeMockSettings({ koassistant_doi = false })
    DOIResolver.resolveDOI("/books/a.pdf", {}, doc, settings)
    TestRunner:assertEqual(settings._store.koassistant_first_page, "paper")
    -- one whose DOI is known needs no look
    settings, doc = makeMockSettings({ koassistant_doi = "10.1234/kept" }), printed({ "Abstract" })
    TestRunner:assertEqual(DOIResolver.resolveDOI("/books/a.pdf", {}, doc, settings), "10.1234/kept")
    TestRunner:assertEqual(doc.reads, 0)
end)

-- A text that flows, page by page
local function flowing(pages, file)
    local ranges = {}
    local doc = { file = file or "/books/a.epub", info = { has_pages = false, number_of_pages = #pages } }
    local extractor = require("koassistant.request.context_extractor")
    local before = extractor.rangeText
    return function(fn)
        extractor.rangeText = function(_document, from, to)
            ranges[#ranges + 1] = from .. "-" .. to
            return table.concat(pages, "\n", from, to)
        end
        local ok, err = pcall(fn, doc, ranges)
        extractor.rangeText = before
        if not ok then error(err, 0) end
    end
end

TestRunner:test("of a text that flows the first three pages are read: its first is often the cover", function()
    flowing({ "", "A Study of Tolls", "Abstract\nWe count the tolls of a river.", "10.1234/of-the-fourth" })(function(doc, ranges)
        local settings = makeMockSettings({})
        TestRunner:assertNil(DOIResolver.resolveDOI(doc.file, {}, doc, settings))
        TestRunner:assertEqual(table.concat(ranges, " "), "1-3")
        TestRunner:assertEqual(settings._store.koassistant_first_page, "paper")
    end)
    flowing({ "One page. doi:10.1234/of-one-page" })(function(doc, ranges)
        TestRunner:assertEqual(DOIResolver.resolveDOI(doc.file, {}, doc, makeMockSettings({})), "10.1234/of-one-page")
        TestRunner:assertEqual(table.concat(ranges, " "), "1-1")
    end)
end)

TestRunner:test("a page saved from the web is not read: the DOI on it is that of a work it writes about", function()
    flowing({ "A page about tolls. See doi:10.1234/another.one" }, "/books/[w-id_7] Tolls.epub")(function(doc, ranges)
        local settings = makeMockSettings({})
        TestRunner:assertNil(DOIResolver.resolveDOI(doc.file, {}, doc, settings))
        TestRunner:assertEqual(#ranges, 0)
        TestRunner:assertEqual(settings._store.koassistant_first_page, false, "and not asked about again")
    end)
    -- a PDF kept by such a plugin is a paper's own page as any other
    local doc = printed({ "A Study of Tolls", "Abstract" })
    doc.file = "/books/[w-id_7] Tolls.pdf"
    local settings = makeMockSettings({})
    DOIResolver.resolveDOI(doc.file, {}, doc, settings)
    TestRunner:assertEqual(settings._store.koassistant_first_page, "paper")
end)

-- ofText with this reader open (nil = none), whose stand-in goes back after it
local function ofText(settings, instance)
    local name = "apps/reader/readerui"
    local before = package.loaded[name]
    package.loaded[name] = { instance = instance }
    local ok, doi = pcall(DOIResolver.ofText, settings)
    package.loaded[name] = before
    if not ok then error(doi, 0) end
    return doi
end

TestRunner:test("ofText: the open text's first page is read the first time anybody asks, and once", function()
    local doc = printed({ "A Study of Tolls", "Abstract", "doi:10.1234/on-the-page" })
    local settings = makeMockSettings({ doc_path = doc.file })
    local reader = { document = doc, doc_settings = settings }
    TestRunner:assertEqual(ofText(settings, reader), "10.1234/on-the-page")
    TestRunner:assertEqual(settings._store.koassistant_first_page, "paper")
    TestRunner:assertEqual(ofText(settings, reader), "10.1234/on-the-page")
    TestRunner:assertEqual(doc.reads, 1)
    -- where the page says nothing, that is kept as well
    doc = printed({ "CHAPTER ONE" })
    settings = makeMockSettings({ doc_path = doc.file })
    reader = { document = doc, doc_settings = settings }
    TestRunner:assertNil(ofText(settings, reader)); TestRunner:assertNil(ofText(settings, reader))
    TestRunner:assertEqual(doc.reads, 1); TestRunner:assertEqual(settings._store.koassistant_first_page, false)
    -- a DOI put into its properties later is found all the same
    settings._store.doc_props = { identifiers = "doi:10.1234/added.later" }
    TestRunner:assertEqual(ofText(settings, reader), "10.1234/added.later")
end)

TestRunner:test("ofText: for any other text its metadata and its name, with nothing opened and nothing written", function()
    local doc = printed({ "doi:10.1234/of-the-open-one" })
    local reader = { document = doc, doc_settings = makeMockSettings({ doc_path = doc.file }) }
    local function other(values)
        local settings = makeMockSettings(values)
        local doi = ofText(settings, reader)
        TestRunner:assertEqual(settings:has("koassistant_first_page"), false)
        return doi, settings:has("koassistant_doi")
    end
    local doi, kept = other({ doc_path = "/books/b.pdf" })
    TestRunner:assertNil(doi); TestRunner:assertEqual(kept, false)
    doi, kept = other({ doc_path = "/books/b.pdf", doc_props = { description = "doi:10.1234/its.own" } })
    TestRunner:assertEqual(doi, "10.1234/its.own"); TestRunner:assertEqual(kept, false)
    TestRunner:assertEqual((other({ doc_path = "/books/2201.11903v6.pdf" })), "10.48550/arXiv.2201.11903")
    TestRunner:assertNil((other({})), "a group's or a folder's settings are of no file")
    TestRunner:assertNil(ofText(nil, reader))
    TestRunner:assertEqual(doc.reads, 0)
    -- and with no reader open at all
    TestRunner:assertEqual(ofText(makeMockSettings({ koassistant_doi = "10.1234/kept" })), "10.1234/kept")
    TestRunner:assertNil(ofText(makeMockSettings({ doc_path = "/books/a.pdf" })))
end)

TestRunner:test("ofText: a text that flows is read once it is laid out, and a held selection is drawn again", function()
    flowing({ "", "A Study of Tolls", "Abstract" })(function(doc, ranges)
        local drawn = {}
        function doc:getTextFromXPointers(from, to, draw) drawn[#drawn + 1] = from .. ">" .. to .. " " .. tostring(draw) end
        local settings = makeMockSettings({ doc_path = doc.file })
        local reader = { document = doc, doc_settings = settings,
            highlight = { selected_text = { text = "tolls", pos0 = "/p[2].4", pos1 = "/p[2].9" } } }
        doc.info.number_of_pages = 0
        TestRunner:assertNil(ofText(settings, reader))
        TestRunner:assertEqual(#ranges, 0); TestRunner:assertEqual(settings:has("koassistant_first_page"), false, "asked again later")
        doc.info.number_of_pages = 3
        ofText(settings, reader)
        TestRunner:assertEqual(settings._store.koassistant_first_page, "paper")
        TestRunner:assertEqual(table.concat(drawn, " "), "/p[2].4>/p[2].9 true")
        ofText(settings, reader)
        TestRunner:assertEqual(#drawn, 1, "nothing was read, so nothing is drawn")
    end)
end)

-- ============================================================
-- buildBookMetadata()
-- ============================================================

TestRunner:suite("buildBookMetadata")

TestRunner:test("builds metadata with DOI from doc_props", function()
    local result = DOIResolver.buildBookMetadata(
        "Test Title", "Test Author", "/path/to/file",
        { identifiers = "10.1234/test-doi" }, nil, makeMockSettings({})
    )
    TestRunner:assertEqual(result.title, "Test Title")
    TestRunner:assertEqual(result.author, "Test Author")
    TestRunner:assertEqual(result.author_clause, " by Test Author")
    TestRunner:assertEqual(result.doi, "10.1234/test-doi")
    TestRunner:assertEqual(result.doi_clause, "\nDOI: 10.1234/test-doi")
end)

TestRunner:test("builds metadata without DOI (fiction book)", function()
    local result = DOIResolver.buildBookMetadata(
        "A Novel", "Some Author", "/path/to/novel",
        { description = "A great story" }, nil, makeMockSettings({})
    )
    TestRunner:assertNil(result.doi)
    TestRunner:assertEqual(result.doi_clause, "")
end)

TestRunner:test("handles nil title", function()
    local result = DOIResolver.buildBookMetadata(nil, "Author", nil, nil, nil, nil)
    TestRunner:assertEqual(result.title, "Unknown")
end)

TestRunner:test("handles nil authors", function()
    local result = DOIResolver.buildBookMetadata("Title", nil, nil, nil, nil, nil)
    TestRunner:assertEqual(result.author, "")
    TestRunner:assertEqual(result.author_clause, "")
end)

TestRunner:test("handles empty authors", function()
    local result = DOIResolver.buildBookMetadata("Title", "", nil, nil, nil, nil)
    TestRunner:assertEqual(result.author_clause, "")
end)

TestRunner:test("preserves file path", function()
    local result = DOIResolver.buildBookMetadata("T", "A", "/some/path.pdf", nil, nil, makeMockSettings({}))
    TestRunner:assertEqual(result.file, "/some/path.pdf")
end)

-- ============================================================
-- Real-world PDF fixtures (from docs/pdf/)
-- ============================================================

-- Metadata extracted from actual academic PDFs via PyMuPDF
local PDF_FIXTURES = {
    wei = {
        name = "Wei et al. 2023",
        doc_props = {
            title = "Native language differences in the structural connectome of the human brain",
            authors = "Xuehu Wei",
            description = "NeuroImage, 270 (2023) 119955. doi:10.1016/j.neuroimage.2023.119955",
            keywords = '"Human brain"; "Language connectome"; "Cross-linguistic"; "German"; "Arabic"; "Structural connectivity"; "Diffusion MRI"; "Tractography"',
        },
        expected_doi = "10.1016/j.neuroimage.2023.119955",
        doi_source = "description",
    },
    kiverstein = {
        name = "Kiverstein & Van Dijk 2021",
        doc_props = {
            title = "Language without representation: Gibson's first- and second-hand perception on a pragmatic continuum1",
            authors = "Julian Kiverstein & Ludger van Dijk",
            description = "Language & Communication, 85 (2021) 101380. doi:10.1016/j.langsci.2021.101380",
            keywords = "Ecological information, Radical empiricism, Perception, Language, James Gibson, Post-cognitivism, zzzmallowling, zzzarticles",
        },
        expected_doi = "10.1016/j.langsci.2021.101380",
        doi_source = "description",
    },
    beecher = {
        name = "Beecher 2021",
        doc_props = {
            title = "Why Are No Animal Communication Systems Simple Languages?",
            authors = "Michael D. Beecher",
            description = "Individuals of some animal species have been taught simple versions of human language despite their natural communication systems failing to rise to the level of a simple language.",
            keywords = "animal communication, language evolution, animal cognition, animal language studies, information, zzzmallowling, zzzarticles",
        },
        expected_doi = nil,  -- no DOI in metadata; needs page scan
        doi_source = "none",
        page_text_doi = "10.3389/fpsyg.2021.602635",
    },
    bender = {
        name = "Bender & Koller 2020",
        doc_props = {
            title = "Climbing towards NLU: On Meaning, Form, and Understanding in the Age of Data",
            authors = "Emily M. Bender ; Alexander Koller",
            description = "acl 2020",
            keywords = "acl 2020, zzzmallowling, zzzarticles",
        },
        expected_doi = nil,  -- no DOI anywhere in metadata
        doi_source = "none",
        page_text_doi = nil,  -- no DOI on first page either
    },
    dingemanse = {
        name = "Dingemanse et al. 2023",
        doc_props = {
            title = "Beyond Single-Mindedness: A Figure-Ground Reversal for the Cognitive Sciences",
            authors = "",
            description = "",
            keywords = "",
        },
        expected_doi = nil,  -- empty metadata; needs page scan
        doi_source = "none",
        page_text_doi = "10.1111/cogs.13230",
    },
    monaghan = {
        name = "Monaghan et al. 2014",
        doc_props = {
            title = "How Arbitrary is Language",
            authors = "Monaghan et al",
            description = "Phil. Trans. R. Soc. B 2014.369:20130299",  -- citation format, NOT a DOI
            keywords = "Phil. Trans. R. Soc. B 2014.369:20130299, zzzmallowling, zzzarticles",
        },
        expected_doi = nil,  -- citation format doesn't match DOI pattern
        doi_source = "none",
        page_text_doi = "10.1098/rstb.2013.0299",
    },
    krauska = {
        name = "Krauska (no year)",
        doc_props = {
            title = "Moving away from lexicalism in psycho- and neuro-linguistics",
            authors = "Alexandra Krauska",
            description = "In standard models of language production or comprehension, the elements which are retrieved from memory and combined into a syntactic structure are ``lemmas'' or ``lexical items.''",
            keywords = "lexicalism, psycholinguistics, neurolinguistics, language production, lemma, aphasia",
        },
        expected_doi = nil,  -- no DOI in metadata
        doi_source = "none",
        -- Page text DOI has Unicode ligature: 10.3389/ﬂang... (ﬂ = U+FB02 instead of "fl")
        -- matchDOI handles this: ligature bytes aren't in the exclusion charset
        -- Result is non-canonical but sufficient to trigger research mode
        page_text_doi = "10.3389/\xEF\xAC\x82ang.2023.1125127",
    },
}

TestRunner:suite("Real-world PDFs — metadata extraction (extractDOI)")

for key, fixture in pairs(PDF_FIXTURES) do
    TestRunner:test(fixture.name .. " — extractDOI", function()
        local result = DOIResolver.extractDOI(fixture.doc_props)
        if fixture.expected_doi then
            TestRunner:assertEqual(result, fixture.expected_doi,
                fixture.name .. " DOI from " .. fixture.doi_source)
        else
            TestRunner:assertNil(result, fixture.name .. " should return nil from metadata")
        end
    end)
end

TestRunner:suite("Real-world PDFs — full resolution with page text fallback")

for key, fixture in pairs(PDF_FIXTURES) do
    if fixture.page_text_doi then
        TestRunner:test(fixture.name .. " — falls back to page text scan", function()
            local mock_doc = {
                getPageText = function(self, page)
                    -- Simulate first-page text containing the DOI
                    return "Header text doi:" .. fixture.page_text_doi .. " more text"
                end,
            }
            local settings = makeMockSettings({})
            local result = DOIResolver.resolveDOI(nil, fixture.doc_props, mock_doc, settings)
            TestRunner:assertEqual(result, fixture.page_text_doi,
                fixture.name .. " should find DOI via page scan")
        end)
    end
end

TestRunner:test("Bender & Koller — no DOI from any source", function()
    local fixture = PDF_FIXTURES.bender
    local mock_doc = {
        getPageText = function(self, page)
            return "Proceedings of the 58th Annual Meeting of the Association for Computational Linguistics, pages 5185-5198 July 5-10, 2020."
        end,
    }
    local settings = makeMockSettings({})
    local result = DOIResolver.resolveDOI(nil, fixture.doc_props, mock_doc, settings)
    TestRunner:assertNil(result, "Bender & Koller has no DOI anywhere")
    -- Should cache false sentinel since document was scanned
    TestRunner:assertEqual(settings._store.koassistant_doi, false, "caches false sentinel")
end)

TestRunner:suite("Real-world PDFs — buildBookMetadata integration")

TestRunner:test("Wei — DOI from metadata, no page scan needed", function()
    local f = PDF_FIXTURES.wei
    local scan_called = false
    local mock_doc = {
        getPageText = function(self, page)
            scan_called = true
            return "doi:10.1016/j.neuroimage.2023.119955"
        end,
    }
    local result = DOIResolver.buildBookMetadata(
        f.doc_props.title, f.doc_props.authors, "/path/to/wei.pdf",
        f.doc_props, mock_doc, makeMockSettings({})
    )
    TestRunner:assertEqual(result.doi, "10.1016/j.neuroimage.2023.119955")
    TestRunner:assertEqual(result.doi_clause, "\nDOI: 10.1016/j.neuroimage.2023.119955")
    -- Metadata found DOI, so page scan should NOT have been called
    TestRunner:assertEqual(scan_called, false, "page scan should be skipped when metadata has DOI")
end)

TestRunner:test("Monaghan — DOI only from page scan", function()
    local f = PDF_FIXTURES.monaghan
    local result = DOIResolver.buildBookMetadata(
        f.doc_props.title, f.doc_props.authors, "/path/to/monaghan.pdf",
        f.doc_props,
        { getPageText = function(self, page) return "http://dx.doi.org/10.1098/rstb.2013.0299 One contribution" end },
        makeMockSettings({})
    )
    TestRunner:assertEqual(result.doi, "10.1098/rstb.2013.0299")
    TestRunner:assertEqual(result.doi_clause, "\nDOI: 10.1098/rstb.2013.0299")
end)

TestRunner:test("Dingemanse — empty metadata, DOI from page scan", function()
    local f = PDF_FIXTURES.dingemanse
    local result = DOIResolver.buildBookMetadata(
        f.doc_props.title, f.doc_props.authors, "/path/to/dingemanse.pdf",
        f.doc_props,
        { getPageText = function(self, page) return "doi: 10.1111/cogs.13230" end },
        makeMockSettings({})
    )
    TestRunner:assertEqual(result.doi, "10.1111/cogs.13230")
end)

TestRunner:test("Fiction book — no DOI, empty clause", function()
    local result = DOIResolver.buildBookMetadata(
        "The Great Gatsby", "F. Scott Fitzgerald", "/path/to/gatsby.epub",
        { description = "A novel about the American Dream" },
        { getPageText = function(self, page) return "Chapter 1. In my younger and more vulnerable years..." end },
        makeMockSettings({})
    )
    TestRunner:assertNil(result.doi)
    TestRunner:assertEqual(result.doi_clause, "")
end)

-- ============================================================
-- Summary
-- ============================================================

print("")
print(string.rep("-", 50))
print(string.format("  Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
print(string.rep("-", 50))

return TestRunner.failed == 0
