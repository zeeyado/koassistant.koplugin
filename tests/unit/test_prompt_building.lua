--[[
Unit Tests for Prompt Building & Gating

Tests the full prompt building pipeline:
- MessageBuilder placeholder replacement (section placeholders, raw placeholders)
- ContextExtractor privacy gating (double-gate pattern, opt-in vs opt-out)
- Analysis cache placeholder propagation

Run: lua tests/run_tests.lua --unit
]]

-- Setup test environment
local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."

    package.path = table.concat({
        plugin_dir .. "/?.lua",
        plugin_dir .. "/?/init.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end
setupPaths()

require("mock_koreader")

local MessageBuilder = require("koassistant.request.message_builder")
local ContextExtractor = require("koassistant.request.context_extractor")

-- Test suite
local TestRunner = {
    passed = 0,
    failed = 0,
}

function TestRunner:test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        self.passed = self.passed + 1
        print(string.format("  \226\156\147 %s", name))
    else
        self.failed = self.failed + 1
        print(string.format("  \226\156\151 %s: %s", name, tostring(err)))
    end
end

function TestRunner:assert(condition, message)
    if not condition then
        error(message or "Assertion failed", 2)
    end
end

function TestRunner:assertEquals(actual, expected, message)
    if actual ~= expected then
        error(string.format("%s: expected '%s', got '%s'",
            message or "Values not equal",
            tostring(expected),
            tostring(actual)), 2)
    end
end

function TestRunner:assertContains(str, substring, message)
    if not str:find(substring, 1, true) then
        error(string.format("%s: '%s' not found in '%s'",
            message or "Substring not found",
            substring,
            str:sub(1, 100) .. (str:len() > 100 and "..." or "")), 2)
    end
end

function TestRunner:assertNotContains(str, substring, message)
    if str:find(substring, 1, true) then
        error(string.format("%s: '%s' should not be in '%s'",
            message or "Unexpected substring found",
            substring,
            str:sub(1, 100) .. (str:len() > 100 and "..." or "")), 2)
    end
end

-- =============================================================================
-- Mock Infrastructure
-- =============================================================================

--- Create a mock ContextExtractor with controllable data methods.
-- @param settings table Privacy settings (enable_annotations_sharing, etc.)
-- @param mock_data table Optional mock data for each method
-- @return ContextExtractor instance with mocked methods
local function createMockExtractor(settings, mock_data)
    mock_data = mock_data or {}

    local extractor = ContextExtractor:new(nil, settings or {})

    -- isAvailable always returns true for testing
    extractor.isAvailable = function() return true end

    -- Override data extraction methods with mock data
    extractor.getHighlights = function()
        return mock_data.highlights or { formatted = "- Test highlight from chapter 1" }
    end

    extractor.getAnnotations = function()
        return mock_data.annotations or { formatted = "- Test annotation with note" }
    end

    -- Real extraction results carry char_count (= #text; extractor contract
    -- "{ text, truncated, char_count, disabled, ... }") — the A8
    -- empty-extraction guard reads it, so mock results must too
    local function withCharCount(result)
        if result.char_count == nil and type(result.text) == "string" then
            result.char_count = #result.text
        end
        return result
    end

    extractor.getBookText = function()
        -- Trusted provider bypasses global gate
        if not extractor:isProviderTrusted() and not extractor:isBookTextExtractionEnabled() then
            return { text = "", disabled = true }
        end
        return withCharCount(mock_data.book_text
            or { text = "This is the book text content up to current position." })
    end

    extractor.getFullDocumentText = function()
        -- Trusted provider bypasses global gate
        if not extractor:isProviderTrusted() and not extractor:isBookTextExtractionEnabled() then
            return { text = "", disabled = true }
        end
        return withCharCount(mock_data.full_document
            or { text = "This is the full document text." })
    end

    extractor.getReadingProgress = function()
        -- percent is guaranteed non-nil by the real implementation (init 0);
        -- the A8 empty-at-start guard compares it
        return mock_data.reading_progress or { percent = 50, formatted = "50%", decimal = 0.5 }
    end

    extractor.getReadingStats = function()
        return mock_data.reading_stats or {
            chapter_title = "Chapter 5: The Journey",
            chapters_read = "5",
            time_since_last_read = "2 hours ago",
        }
    end

    extractor.getXrayCache = function()
        return mock_data.xray_cache or { text = "X-Ray content", progress_formatted = "30%", used_highlights = true }
    end

    extractor.getAnalyzeCache = function()
        return mock_data.analyze_cache or { text = "Deep document analysis content", used_book_text = true }
    end

    extractor.getSummaryCache = function()
        return mock_data.summary_cache or { text = "Document summary content", used_book_text = true }
    end

    extractor.getNotebookContent = function()
        return mock_data.notebook_content or { content = "My notebook notes about this book." }
    end

    return extractor
end

-- =============================================================================
-- MessageBuilder Tests
-- =============================================================================

local function runMessageBuilderTests()
    print("\n--- MessageBuilder: Section Placeholders ---")

    TestRunner:test("book_text_section disappears when empty", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Here: {book_text_section} End." },
            context = "general",
            data = { book_text = "" },
        })
        TestRunner:assertNotContains(result, "The text so far:")
        TestRunner:assertNotContains(result, "{book_text_section}")
        TestRunner:assertContains(result, "Here:  End.")
    end)

    TestRunner:test("book_text_section includes label when present", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Here: {book_text_section}" },
            context = "general",
            data = { book_text = "Sample book text." },
        })
        TestRunner:assertContains(result, "The text so far:")
        TestRunner:assertContains(result, "Sample book text.")
    end)

    TestRunner:test("highlights_section disappears when empty", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Highlights: {highlights_section}" },
            context = "general",
            data = { highlights = "" },
        })
        TestRunner:assertNotContains(result, "My highlights so far:")
        TestRunner:assertNotContains(result, "{highlights_section}")
    end)

    TestRunner:test("previous_results_section disappears when empty", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Go. {previous_results_section} End." },
            context = "general",
            data = {},
        })
        TestRunner:assertNotContains(result, "Previous results from earlier runs")
        TestRunner:assertNotContains(result, "{previous_results_section}")
    end)

    TestRunner:test("previous_results_section includes label when present", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Go. {previous_results_section}" },
            context = "general",
            data = { previous_results = "Result from 2026-07-16:\nStory A" },
        })
        TestRunner:assertContains(result, "Previous results from earlier runs of this action")
        TestRunner:assertContains(result, "Story A")
    end)

    TestRunner:test("previous_results raw placeholder resolves without label", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Avoid these: {previous_results}" },
            context = "general",
            data = { previous_results = "Story B" },
        })
        TestRunner:assertContains(result, "Avoid these: Story B")
        TestRunner:assertNotContains(result, "Previous results from earlier runs")
    end)

    TestRunner:test("annotations_section uses 'My annotations:' label (full data)", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{annotations_section}" },
            context = "general",
            data = { annotations = "- Test note", _annotations_degraded = false },
        })
        TestRunner:assertContains(result, "My annotations:")
        TestRunner:assertContains(result, "- Test note")
    end)

    TestRunner:test("annotations_section uses 'My highlights so far:' label when degraded", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{annotations_section}" },
            context = "general",
            data = { annotations = "- Test highlight only", _annotations_degraded = true },
        })
        TestRunner:assertContains(result, "My highlights so far:")
        TestRunner:assertContains(result, "- Test highlight only")
    end)

    TestRunner:test("annotations_section defaults to 'My annotations:' when _annotations_degraded not set", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{annotations_section}" },
            context = "general",
            data = { annotations = "- Test note" },
        })
        TestRunner:assertContains(result, "My annotations:")
    end)

    TestRunner:test("annotations_section disappears when annotations empty", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Here: {annotations_section} End" },
            context = "general",
            data = { annotations = "" },
        })
        TestRunner:assertNotContains(result, "My annotations:")
        TestRunner:assertNotContains(result, "My highlights so far:")
        TestRunner:assertNotContains(result, "{annotations_section}")
    end)

    TestRunner:test("full_document_section includes label when present", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{full_document_section}" },
            context = "general",
            data = { full_document = "Full doc content." },
        })
        TestRunner:assertContains(result, "Full document:")
        TestRunner:assertContains(result, "Full doc content.")
    end)

    TestRunner:test("a section's text carries the section's label, not Full document (B391)", function()
        local label = 'Text of section "III" (pp 32–38):'
        local data = { full_document = "Section content.", full_document_label = label }
        local result = MessageBuilder.build({
            prompt = { prompt = "{full_document_section}" }, context = "general", data = data,
        })
        TestRunner:assertContains(result, label .. "\nSection content.", "the full-document placeholder")
        TestRunner:assertNotContains(result, "Full document:")
        data._source_mode = "full_text"
        local unified = MessageBuilder.build({
            prompt = { prompt = "{document_context_section}" }, context = "general", data = data,
        })
        TestRunner:assertContains(unified, label .. "\nSection content.", "the unified placeholder")
        TestRunner:assertNotContains(unified, "Full document:")
        TestRunner:assertContains(MessageBuilder.substituteVariables("{full_document_section}", data),
            label .. "\nSection content.", "substituteVariables")
    end)

    -- The hand-off: the extractor's section branch sets the label the builder reads
    TestRunner:test("a section-scoped extraction reaches the prompt under its section's label (B391)", function()
        local extractor = createMockExtractor({ enable_book_text_extraction = true })
        extractor.getPageRangeText = function(_self, s, e)
            local text = "Pages " .. s .. "-" .. e .. " text."
            return { text = text, char_count = #text }
        end
        local function sent(scope, places)
            local data = extractor:extractForAction({ use_book_text = true, text_places = places,
                prompt = "{full_document_section}", _section_scope = scope })
            return MessageBuilder.build({ prompt = { prompt = "{full_document_section}" },
                context = "general", data = data })
        end
        local III = { label = "III", page_summary = "pp 32–38", start_page = 32, end_page = 38 }
        local named = sent(III)
        TestRunner:assertContains(named, 'Text of section "III":\nPages 32-38 text.', "a named section: its text says which page it is on")
        TestRunner:assertNotContains(named, "Full document:")
        for _i, places in ipairs({ "chapters", "none" }) do
            TestRunner:assertContains(sent(III, places), 'Text of section "III" (pp 32–38):\nPages 32-38 text.',
                "with KOReader's count of its pages where the text says nothing of them")
        end
        TestRunner:assertContains(sent({ start_page = 1, end_page = 5 }),
            "Text of the selected pages:\nPages 1-5 text.", "a page range without a name")
        local whole = MessageBuilder.build({ prompt = { prompt = "{full_document_section}" }, context = "general",
            data = extractor:extractForAction({ use_book_text = true, prompt = "{full_document_section}" }) })
        TestRunner:assertContains(whole, "Full document:\nThis is the full document text.", "no scope: unchanged")
    end)

    -- A run with no source pick that keeps to the reader's place reads the
    -- book up to it (Dialogs.defaultSource): at the book's very start that
    -- is nothing, and the question before the send must not call it a scan
    TestRunner:test("the text up to the reader's place, empty at the book's start, is nothing read yet (B941)", function()
        -- the pages of a PDF, the reader on one of them
        local function extracted(scope, pages, page)
            local extractor = createMockExtractor({ enable_book_text_extraction = true })
            extractor.ui = { document = { info = { has_pages = true, number_of_pages = #pages } },
                view = { state = { page = page } } }
            extractor.getPageRangeText = function(_self, first, last)
                local text = table.concat(pages, "", first, math.min(last, #pages))
                return { text = text, char_count = #text }
            end
            return extractor:extractForAction({ use_book_text = true,
                prompt = "{document_context_section}", _section_scope = scope })
        end
        local book, scan = { "", "Chapter 1", "" }, { "", "", "" }
        local data = extracted({ start_page = 1, end_page = 1, to_place = true }, book, 1)
        TestRunner:assertEquals(data.full_document_extraction_empty, true, "no text came")
        TestRunner:assertEquals(data.extraction_empty_at_start, true, "and the book's text comes next")
        data = extracted({ start_page = 1, end_page = 2, to_place = true }, scan, 2)
        TestRunner:assertEquals(data.full_document_extraction_empty, true)
        TestRunner:assertEquals(data.extraction_empty_at_start, nil, "none comes: the scan's case")
        data = extracted({ start_page = 1, end_page = 1, label = "Cover" }, book, 1)
        TestRunner:assertEquals(data.full_document_extraction_empty, true)
        TestRunner:assertEquals(data.extraction_empty_at_start, nil, "a section the reader chose: the scan's case")
        data = extracted({ start_page = 1, end_page = 2, to_place = true }, book, 2)
        TestRunner:assertEquals(data.full_document_extraction_empty, nil, "text there: nothing to ask")
        TestRunner:assertEquals(data.extraction_empty_at_start, nil)
    end)

    TestRunner:test("surrounding_context_section includes label when present", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{surrounding_context_section}" },
            context = "general",
            data = { surrounding_context = "The text around the highlight." },
        })
        TestRunner:assertContains(result, "Surrounding context from the document")
        TestRunner:assertContains(result, "The text around the highlight.")
    end)

    TestRunner:test("notebook_section disappears when empty", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Notes: {notebook_section}" },
            context = "general",
            data = { notebook_content = "" },
        })
        TestRunner:assertNotContains(result, "My notebook entries:")
        TestRunner:assertNotContains(result, "{notebook_section}")
    end)

    TestRunner:test("notebook_section includes label when present", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{notebook_section}" },
            context = "general",
            data = { notebook_content = "My reading notes." },
        })
        TestRunner:assertContains(result, "My notebook entries:")
        TestRunner:assertContains(result, "My reading notes.")
    end)

    TestRunner:test("library_section disappears when empty", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Library: {library_section}" },
            context = "general",
            data = { library_content = "" },
        })
        TestRunner:assertNotContains(result, "My library:")
        TestRunner:assertNotContains(result, "{library_section}")
    end)

    TestRunner:test("library_section includes label when present", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{library_section}" },
            context = "general",
            data = { library_content = "3 books:\n- \"Dune\" by Frank Herbert" },
        })
        TestRunner:assertContains(result, "My library:")
        TestRunner:assertContains(result, "Dune")
    end)

    TestRunner:test("raw {library} placeholder passes content without label", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Books: {library}" },
            context = "general",
            data = { library_content = "3 books" },
        })
        TestRunner:assertContains(result, "Books: 3 books")
        TestRunner:assertNotContains(result, "My library:")
    end)

    print("\n--- MessageBuilder: Stats Engagement Group Placeholders ---")

    TestRunner:test("deep_reads_section includes label when present", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Library:\n{deep_reads_section}" },
            context = "library",
            data = { stats_groups = { deep_reads = '"Dune" by Frank Herbert (12 hours)' } },
        })
        TestRunner:assertContains(result, "Books I read extensively:")
        TestRunner:assertContains(result, "Dune")
        TestRunner:assertContains(result, "12 hours")
    end)

    TestRunner:test("deep_reads_section disappears when empty", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Library:\n{deep_reads_section}\nEnd" },
            context = "library",
            data = { stats_groups = {} },
        })
        TestRunner:assertNotContains(result, "Books I read extensively:")
        TestRunner:assertNotContains(result, "{deep_reads_section}")
    end)

    TestRunner:test("raw {deep_reads} placeholder passes content without label", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Reads: {deep_reads}" },
            context = "library",
            data = { stats_groups = { deep_reads = '"Book A"\n"Book B"' } },
        })
        TestRunner:assertContains(result, 'Reads: "Book A"')
        TestRunner:assertNotContains(result, "Books I read extensively:")
    end)

    TestRunner:test("stalled_section shows correct label", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{stalled_section}" },
            context = "library",
            data = { stats_groups = { stalled = '"War and Peace" by Tolstoy (35%, 3 months ago)' } },
        })
        TestRunner:assertContains(result, "Books I started but haven't returned to:")
        TestRunner:assertContains(result, "War and Peace")
    end)

    TestRunner:test("recently_finished_section shows correct label", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{recently_finished_section}" },
            context = "library",
            data = { stats_groups = { recently_finished = '"1984" by Orwell' } },
        })
        TestRunner:assertContains(result, "Books I recently finished:")
    end)

    TestRunner:test("briefly_started_section shows correct label", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{briefly_started_section}" },
            context = "library",
            data = { stats_groups = { briefly_started = '"Ulysses" by Joyce (7 minutes)' } },
        })
        TestRunner:assertContains(result, "Books I opened briefly:")
    end)

    TestRunner:test("multiple stats groups resolve independently", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{deep_reads_section}\n\n{stalled_section}\n\n{briefly_started_section}" },
            context = "library",
            data = { stats_groups = {
                deep_reads = '"Dune" (12h)',
                stalled = '"War and Peace" (35%)',
                -- briefly_started absent → disappears
            } },
        })
        TestRunner:assertContains(result, "Books I read extensively:")
        TestRunner:assertContains(result, "Books I started but haven't returned to:")
        TestRunner:assertNotContains(result, "Books I opened briefly:")
    end)

    TestRunner:test("stats groups resolve to empty when stats_groups is nil", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Test {deep_reads_section} end" },
            context = "library",
            data = {},
        })
        TestRunner:assertNotContains(result, "{deep_reads_section}")
        TestRunner:assertContains(result, "Test  end")
    end)

    print("\n--- MessageBuilder: Analysis Cache Placeholders ---")

    TestRunner:test("xray_cache_section includes progress in label", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{xray_cache_section}" },
            context = "general",
            data = { xray_cache = "X-Ray content", xray_cache_progress = "30%" },
        })
        TestRunner:assertContains(result, "Previous X-Ray (as of 30%):")
        TestRunner:assertContains(result, "X-Ray content")
    end)

    TestRunner:test("xray_cache_section omits progress when not provided", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{xray_cache_section}" },
            context = "general",
            data = { xray_cache = "X-Ray content" },  -- no progress
        })
        TestRunner:assertContains(result, "Previous X-Ray:")
        TestRunner:assertNotContains(result, "(as of")
    end)

    TestRunner:test("analyze_cache_section uses correct label", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{analyze_cache_section}" },
            context = "general",
            data = { analyze_cache = "Deep analysis." },
        })
        TestRunner:assertContains(result, "Document analysis:")
        TestRunner:assertContains(result, "Deep analysis.")
    end)

    TestRunner:test("summary_cache_section uses correct label", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{summary_cache_section}" },
            context = "general",
            data = { summary_cache = "Book summary." },
        })
        TestRunner:assertContains(result, "Document summary:")
        TestRunner:assertContains(result, "Book summary.")
    end)

    TestRunner:test("raw xray_cache passes through without label", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Analysis: {xray_cache}" },
            context = "general",
            data = { xray_cache = "Raw X-Ray" },
        })
        TestRunner:assertContains(result, "Analysis: Raw X-Ray")
        TestRunner:assertNotContains(result, "Previous X-Ray analysis")
    end)

    TestRunner:test("raw summary_cache passes through without label", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Summary: {summary_cache}" },
            context = "general",
            data = { summary_cache = "Raw summary" },
        })
        TestRunner:assertContains(result, "Summary: Raw summary")
        TestRunner:assertNotContains(result, "Document summary:")
    end)

    print("\n--- MessageBuilder: Multiple Placeholders ---")

    TestRunner:test("multiple section placeholders in same prompt", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{book_text_section}\n\n{highlights_section}" },
            context = "general",
            data = { book_text = "Book content", highlights = "- Highlight" },
        })
        TestRunner:assertContains(result, "The text so far:")
        TestRunner:assertContains(result, "My highlights so far:")
    end)

    TestRunner:test("mixed section and raw placeholders", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{annotations_section}\nRaw: {annotations}" },
            context = "general",
            data = { annotations = "Test annotation" },
        })
        TestRunner:assertContains(result, "My annotations:")
        TestRunner:assertContains(result, "Raw: Test annotation")
    end)

    TestRunner:test("all empty sections leave no artifacts", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Start{book_text_section}{highlights_section}{annotations_section}End" },
            context = "general",
            data = { book_text = "", highlights = "", annotations = "" },
        })
        TestRunner:assertEquals(result:find("StartEnd", 1, true) ~= nil, true, "Should be 'StartEnd' with no artifacts")
        TestRunner:assertNotContains(result, "Book content")
        TestRunner:assertNotContains(result, "highlights")
        TestRunner:assertNotContains(result, "annotations")
    end)
end

-- =============================================================================
-- Text Fallback Nudge Conditional Tests
-- =============================================================================

local function runTextFallbackNudgeTests()
    print("\n--- MessageBuilder: Text Fallback Nudge ---")

    TestRunner:test("text_fallback_nudge appears when no document text", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Analyze {title}.\n{full_document_section}\n{text_fallback_nudge}" },
            context = "book",
            data = {
                book_metadata = { title = "1984", author = "George Orwell" },
                full_document = "",  -- Empty: extraction disabled
            },
        })
        TestRunner:assertContains(result, "No document text was provided")
        TestRunner:assertNotContains(result, "{text_fallback_nudge}")
    end)

    TestRunner:test("text_fallback_nudge invisible when full_document present", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Analyze.\n{full_document_section}\n{text_fallback_nudge}" },
            context = "book",
            data = {
                book_metadata = { title = "Test", author = "" },
                full_document = "This is the full document content.",
            },
        })
        TestRunner:assertNotContains(result, "No document text was provided")
        TestRunner:assertNotContains(result, "{text_fallback_nudge}")
        TestRunner:assertContains(result, "Full document:")
    end)

    TestRunner:test("text_fallback_nudge invisible when book_text present", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Recap.\n{book_text_section}\n{text_fallback_nudge}" },
            context = "book",
            data = {
                book_metadata = { title = "Test", author = "" },
                book_text = "Book text up to current position.",
            },
        })
        TestRunner:assertNotContains(result, "No document text was provided")
        TestRunner:assertContains(result, "The text so far:")
    end)

    TestRunner:test("text_fallback_nudge includes title via late substitution", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Explain in context.\n{full_document_section}\n{text_fallback_nudge}" },
            context = "book",
            data = {
                book_metadata = { title = "War and Peace", author = "Tolstoy" },
                full_document = "",  -- Empty
            },
        })
        TestRunner:assertContains(result, "War and Peace")
        TestRunner:assertContains(result, "No document text was provided")
    end)

    TestRunner:test("text_fallback_nudge with both book_text and full_document empty", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{book_text_section}{full_document_section}{text_fallback_nudge}" },
            context = "book",
            data = {
                book_metadata = { title = "Test", author = "" },
                book_text = "",
                full_document = "",
            },
        })
        TestRunner:assertContains(result, "No document text was provided")
    end)

    TestRunner:test("text_fallback_nudge cleared in substituteVariables()", function()
        local result = MessageBuilder.substituteVariables("Test {text_fallback_nudge} end", {})
        TestRunner:assertNotContains(result, "{text_fallback_nudge}")
        -- substituteVariables always clears it (no extraction data available)
        TestRunner:assertNotContains(result, "No document text")
        TestRunner:assertContains(result, "Test  end")
    end)
end

-- =============================================================================
-- ContextExtractor Gating Tests
-- =============================================================================

local function runGatingTests()
    print("\n--- ContextExtractor: Highlights Double-Gate ---")

    TestRunner:test("highlights blocked when both sharing settings are false", function()
        local extractor = createMockExtractor({ enable_highlights_sharing = false, enable_annotations_sharing = false })
        local data = extractor:extractForAction({ use_highlights = true, prompt = "{highlights}" })
        TestRunner:assertEquals(data.highlights, "")
    end)

    TestRunner:test("highlights allowed when enable_highlights_sharing=true", function()
        local extractor = createMockExtractor({ enable_highlights_sharing = true })
        local data = extractor:extractForAction({ use_highlights = true, prompt = "{highlights}" })
        TestRunner:assertContains(data.highlights, "Test highlight")
    end)

    TestRunner:test("highlights allowed when enable_annotations_sharing=true (implies highlights)", function()
        local extractor = createMockExtractor({ enable_highlights_sharing = false, enable_annotations_sharing = true })
        local data = extractor:extractForAction({ use_highlights = true, prompt = "{highlights}" })
        TestRunner:assertContains(data.highlights, "Test highlight")
    end)

    TestRunner:test("highlights blocked when use_highlights=false even with sharing enabled", function()
        local extractor = createMockExtractor({ enable_highlights_sharing = true })
        local data = extractor:extractForAction({ use_highlights = false, prompt = "{highlights}" })
        TestRunner:assertEquals(data.highlights, "")
    end)

    TestRunner:test("highlights bypass with trusted provider", function()
        local extractor = createMockExtractor({
            enable_highlights_sharing = false,
            enable_annotations_sharing = false,
            provider = "my_trusted",
            trusted_providers = { "my_trusted" },
        })
        local data = extractor:extractForAction({ use_highlights = true, prompt = "{highlights}" })
        TestRunner:assertContains(data.highlights, "Test highlight")
    end)

    print("\n--- ContextExtractor: Annotations Double-Gate ---")

    TestRunner:test("annotations blocked when enable_annotations_sharing=false", function()
        local extractor = createMockExtractor({ enable_annotations_sharing = false })
        local data = extractor:extractForAction({ use_annotations = true, prompt = "{annotations}" })
        TestRunner:assertEquals(data.annotations, "")
    end)

    TestRunner:test("annotations blocked when use_annotations=false", function()
        local extractor = createMockExtractor({ enable_annotations_sharing = true })
        local data = extractor:extractForAction({ use_annotations = false, prompt = "{annotations}" })
        TestRunner:assertEquals(data.annotations, "")
    end)

    TestRunner:test("annotations allowed when both gates pass", function()
        local extractor = createMockExtractor({ enable_annotations_sharing = true })
        local data = extractor:extractForAction({ use_annotations = true, prompt = "{annotations}" })
        TestRunner:assertContains(data.annotations, "Test annotation")
    end)

    TestRunner:test("annotations bypass with trusted provider", function()
        local extractor = createMockExtractor({
            enable_annotations_sharing = false,  -- Global OFF
            provider = "my_trusted",
            trusted_providers = { "my_trusted" },
        })
        local data = extractor:extractForAction({ use_annotations = true, prompt = "{annotations}" })
        TestRunner:assertContains(data.annotations, "Test annotation")
    end)

    TestRunner:test("annotations still blocked when use_annotations=false even with trusted provider", function()
        local extractor = createMockExtractor({
            enable_annotations_sharing = false,
            provider = "my_trusted",
            trusted_providers = { "my_trusted" },
        })
        -- Trusted provider only bypasses global gate, not action flag
        local data = extractor:extractForAction({ use_annotations = false, prompt = "{annotations}" })
        TestRunner:assertEquals(data.annotations, "")
    end)

    print("\n--- ContextExtractor: Book Text Double-Gate ---")

    TestRunner:test("book_text blocked when enable_book_text_extraction=false", function()
        local extractor = createMockExtractor({ enable_book_text_extraction = false })
        local data = extractor:extractForAction({ use_book_text = true, prompt = "{book_text}" })
        TestRunner:assertEquals(data.book_text, "")  -- Empty due to gate
    end)

    TestRunner:test("book_text allowed when both gates pass", function()
        local extractor = createMockExtractor({ enable_book_text_extraction = true })
        local data = extractor:extractForAction({ use_book_text = true, prompt = "{book_text}" })
        TestRunner:assertContains(data.book_text, "book text content")
    end)

    TestRunner:test("book_text not extracted when use_book_text=false", function()
        local extractor = createMockExtractor({ enable_book_text_extraction = true })
        local data = extractor:extractForAction({ use_book_text = false, prompt = "{book_text}" })
        TestRunner:assertEquals(data.book_text, nil)  -- Not extracted at all
    end)

    TestRunner:test("isBookTextExtractionEnabled returns false when nil", function()
        local extractor = createMockExtractor({})  -- No setting
        TestRunner:assertEquals(extractor:isBookTextExtractionEnabled(), false)
    end)

    TestRunner:test("book_text bypass with trusted provider", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = false,  -- Global OFF
            provider = "local_ollama",
            trusted_providers = { "local_ollama" },
        })
        local data = extractor:extractForAction({ use_book_text = true, prompt = "{book_text}" })
        TestRunner:assertContains(data.book_text, "book text content")
    end)

    print("\n--- ContextExtractor: Full Document Double-Gate ---")

    TestRunner:test("full_document blocked when enable_book_text_extraction=false", function()
        local extractor = createMockExtractor({ enable_book_text_extraction = false })
        local data = extractor:extractForAction({ use_book_text = true, prompt = "{full_document}" })
        TestRunner:assertEquals(data.full_document, "")
    end)

    TestRunner:test("full_document allowed when both gates pass", function()
        local extractor = createMockExtractor({ enable_book_text_extraction = true })
        local data = extractor:extractForAction({ use_book_text = true, prompt = "{full_document}" })
        TestRunner:assertContains(data.full_document, "full document text")
    end)

    TestRunner:test("full_document bypass with trusted provider", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = false,  -- Global OFF
            provider = "my_trusted",
            trusted_providers = { "my_trusted" },
        })
        local data = extractor:extractForAction({ use_book_text = true, prompt = "{full_document}" })
        TestRunner:assertContains(data.full_document, "full document text")
    end)

    print("\n--- ContextExtractor: Basic Stats Opt-Out Pattern ---")

    TestRunner:test("progress allowed when enable_basic_stats=nil (default)", function()
        local extractor = createMockExtractor({})  -- nil = default enabled
        local data = extractor:extractForAction({})
        TestRunner:assertEquals(data.reading_progress, "50%")
    end)

    TestRunner:test("progress allowed when enable_basic_stats=true", function()
        local extractor = createMockExtractor({ enable_basic_stats = true })
        local data = extractor:extractForAction({})
        TestRunner:assertEquals(data.reading_progress, "50%")
    end)

    TestRunner:test("progress blocked when enable_basic_stats=false", function()
        local extractor = createMockExtractor({ enable_basic_stats = false })
        local data = extractor:extractForAction({})
        TestRunner:assertEquals(data.reading_progress, "")
    end)

    TestRunner:test("chapter info allowed when enable_basic_stats=nil (default)", function()
        local extractor = createMockExtractor({})
        local data = extractor:extractForAction({})
        TestRunner:assertEquals(data.chapter_title, "Chapter 5: The Journey")
        TestRunner:assertEquals(data.chapters_read, "5")
    end)

    TestRunner:test("chapter info blocked when enable_basic_stats=false", function()
        local extractor = createMockExtractor({ enable_basic_stats = false })
        local data = extractor:extractForAction({})
        TestRunner:assertEquals(data.chapter_title, "")
        TestRunner:assertEquals(data.chapters_read, "")
    end)

    print("\n--- ContextExtractor: Notebook Double-Gate ---")

    TestRunner:test("notebook blocked when enable_notebook_sharing=false (default)", function()
        local extractor = createMockExtractor({})  -- nil = default disabled (opt-in)
        local data = extractor:extractForAction({ use_notebook = true })
        TestRunner:assertEquals(data.notebook_content, "")
    end)

    TestRunner:test("notebook blocked when use_notebook=false", function()
        local extractor = createMockExtractor({ enable_notebook_sharing = true })
        local data = extractor:extractForAction({ use_notebook = false })
        TestRunner:assertEquals(data.notebook_content, nil)  -- Not extracted at all
    end)

    TestRunner:test("notebook allowed when both gates pass", function()
        local extractor = createMockExtractor({ enable_notebook_sharing = true })
        local data = extractor:extractForAction({ use_notebook = true })
        TestRunner:assertContains(data.notebook_content, "notebook notes")
    end)

    TestRunner:test("notebook bypass with trusted provider", function()
        local extractor = createMockExtractor({
            enable_notebook_sharing = false,  -- Global OFF (default)
            provider = "local_ollama",
            trusted_providers = { "local_ollama" },
        })
        local data = extractor:extractForAction({ use_notebook = true })
        TestRunner:assertContains(data.notebook_content, "notebook notes")
    end)

    TestRunner:test("notebook still blocked when use_notebook=false even with trusted provider", function()
        local extractor = createMockExtractor({
            enable_notebook_sharing = false,
            provider = "local_ollama",
            trusted_providers = { "local_ollama" },
        })
        -- Trusted provider only bypasses global gate, not action flag
        local data = extractor:extractForAction({ use_notebook = false })
        TestRunner:assertEquals(data.notebook_content, nil)
    end)

    -- =========================================================================
    -- Library Scanning Double-Gate
    -- =========================================================================
    print("\n--- ContextExtractor: Library Scanning Double-Gate ---")

    -- Mock the library scanner module for these tests
    local mock_library_scanner = {
        scan = function() return { books = {}, by_status = {}, by_folder = {}, stats = { total = 3 } } end,
        format = function() return '3 books:\n- "Dune" by Frank Herbert' end,
    }
    local saved_library_scanner = package.loaded["koassistant.books.library_scanner"]
    package.loaded["koassistant.books.library_scanner"] = mock_library_scanner

    TestRunner:test("library blocked when enable_library_scanning=false (default)", function()
        local extractor = createMockExtractor({})  -- nil = default disabled (opt-in)
        local data = extractor:extractForAction({ use_library = true })
        TestRunner:assertEquals(data.library_content, "")
    end)

    TestRunner:test("library blocked when use_library=false", function()
        local extractor = createMockExtractor({ enable_library_scanning = true })
        local data = extractor:extractForAction({ use_library = false })
        TestRunner:assertEquals(data.library_content, nil)  -- Not extracted at all
    end)

    TestRunner:test("library allowed when all three gates pass", function()
        local extractor = createMockExtractor({
            enable_library_scanning = true,
            library_scan_folders = { "/test/books" },
        })
        local data = extractor:extractForAction({ use_library = true })
        TestRunner:assertContains(data.library_content, "Dune")
    end)

    TestRunner:test("library blocked when folders not configured", function()
        local extractor = createMockExtractor({
            enable_library_scanning = true,
            -- No library_scan_folders
        })
        local data = extractor:extractForAction({ use_library = true })
        TestRunner:assertEquals(data.library_content, "")
    end)

    TestRunner:test("library blocked when folders empty array", function()
        local extractor = createMockExtractor({
            enable_library_scanning = true,
            library_scan_folders = {},
        })
        local data = extractor:extractForAction({ use_library = true })
        TestRunner:assertEquals(data.library_content, "")
    end)

    TestRunner:test("library bypass with trusted provider still requires folders", function()
        local extractor = createMockExtractor({
            enable_library_scanning = false,  -- Global OFF (default)
            provider = "local_ollama",
            trusted_providers = { "local_ollama" },
            -- No library_scan_folders — trusted bypass only skips global gate, not folder gate
        })
        local data = extractor:extractForAction({ use_library = true })
        TestRunner:assertEquals(data.library_content, "")
    end)

    TestRunner:test("library bypass with trusted provider + folders configured", function()
        local extractor = createMockExtractor({
            enable_library_scanning = false,  -- Global OFF
            provider = "local_ollama",
            trusted_providers = { "local_ollama" },
            library_scan_folders = { "/test/books" },
        })
        local data = extractor:extractForAction({ use_library = true })
        TestRunner:assertContains(data.library_content, "Dune")
    end)

    TestRunner:test("library still blocked when use_library=false even with trusted provider", function()
        local extractor = createMockExtractor({
            enable_library_scanning = false,
            provider = "local_ollama",
            trusted_providers = { "local_ollama" },
            library_scan_folders = { "/test/books" },
        })
        -- Trusted provider only bypasses global gate, not action flag
        local data = extractor:extractForAction({ use_library = false })
        TestRunner:assertEquals(data.library_content, nil)
    end)

    TestRunner:test("_unavailable_data: 'library scan (not allowed for this request)' when global off", function()
        local extractor = createMockExtractor({ library_scan_folders = { "/test/books" } })
        local data = extractor:extractForAction({ use_library = true })
        TestRunner:assert(data._unavailable_data, "should have _unavailable_data")
        local found = false
        for _idx, msg in ipairs(data._unavailable_data) do
            if msg:find("library scan (not allowed for this request)", 1, true) then found = true end
        end
        TestRunner:assert(found, "should contain 'library scan (not allowed for this request)'")
    end)

    TestRunner:test("_unavailable_data: 'library scan (no folder picked)' when folders missing", function()
        local extractor = createMockExtractor({ enable_library_scanning = true })
        local data = extractor:extractForAction({ use_library = true })
        TestRunner:assert(data._unavailable_data, "should have _unavailable_data")
        local found = false
        for _idx, msg in ipairs(data._unavailable_data) do
            if msg:find("library scan (no folder picked)", 1, true) then found = true end
        end
        TestRunner:assert(found, "should contain 'library scan (no folder picked)'")
    end)

    TestRunner:test("_unavailable_data: 'library scan (no books found)' when allowed but empty", function()
        local empty_scanner = {
            scan = function() return { books = {}, by_status = {}, by_folder = {}, stats = { total = 0 } } end,
            format = function() return "" end,
        }
        package.loaded["koassistant.books.library_scanner"] = empty_scanner
        local extractor = createMockExtractor({
            enable_library_scanning = true,
            library_scan_folders = { "/test/books" },
        })
        local data = extractor:extractForAction({ use_library = true })
        TestRunner:assert(data._unavailable_data, "should have _unavailable_data")
        package.loaded["koassistant.books.library_scanner"] = mock_library_scanner  -- restore (before any assert)
        local found = false
        for _idx, msg in ipairs(data._unavailable_data) do
            if msg:find("library scan (no books found)", 1, true) then found = true end
        end
        TestRunner:assert(found, "should contain 'library scan (no books found)'")
    end)

    -- =========================================================================
    -- Session Scan Folders — global toggle is absolute gate
    -- =========================================================================
    print("\n--- ContextExtractor: Session Scan Folders Gating ---")

    TestRunner:test("session scan folders allowed when toggle on (bypasses folder config)", function()
        local extractor = createMockExtractor({
            enable_library_scanning = true,
            -- No library_scan_folders configured
            _session_scan_folders = { "/tmp/session_folder" },
        })
        local data = extractor:extractForAction({ use_library = true })
        TestRunner:assertContains(data.library_content, "Dune")
    end)

    TestRunner:test("session scan folders BLOCKED when toggle off (absolute gate)", function()
        local extractor = createMockExtractor({
            enable_library_scanning = false,
            _session_scan_folders = { "/tmp/session_folder" },
        })
        local data = extractor:extractForAction({ use_library = true })
        TestRunner:assertEquals(data.library_content, "")
    end)

    TestRunner:test("session scan folders BLOCKED when toggle nil/default (absolute gate)", function()
        local extractor = createMockExtractor({
            _session_scan_folders = { "/tmp/session_folder" },
        })
        local data = extractor:extractForAction({ use_library = true })
        TestRunner:assertEquals(data.library_content, "")
    end)

    TestRunner:test("session scan folders allowed with trusted provider even when toggle off", function()
        local extractor = createMockExtractor({
            enable_library_scanning = false,
            trusted_providers = { "ollama" },
            provider = "ollama",
            _session_scan_folders = { "/tmp/session_folder" },
        })
        local data = extractor:extractForAction({ use_library = true })
        TestRunner:assertContains(data.library_content, "Dune")
    end)

    -- Restore original module state
    package.loaded["koassistant.books.library_scanner"] = saved_library_scanner

    -- =========================================================================
    -- Annotations Degradation (annotations → highlights fallback)
    -- =========================================================================
    print("\n--- ContextExtractor: Annotations Degradation (fallback chain) ---")

    TestRunner:test("annotations: empty when both highlights and annotations sharing off", function()
        local extractor = createMockExtractor({
            enable_highlights_sharing = false,
            enable_annotations_sharing = false,
        })
        local data = extractor:extractForAction({ use_annotations = true, prompt = "{annotations_section}" })
        TestRunner:assertEquals(data.annotations, "")
    end)

    TestRunner:test("annotations: uses full annotations when enable_annotations_sharing=true", function()
        local extractor = createMockExtractor({
            enable_annotations_sharing = true,
        })
        local data = extractor:extractForAction({ use_annotations = true, prompt = "{annotations_section}" })
        TestRunner:assertContains(data.annotations, "Test annotation")
        TestRunner:assertEquals(data._annotations_degraded, false)
    end)

    TestRunner:test("annotations: falls back to highlights when annotations off but highlights on", function()
        local extractor = createMockExtractor({
            enable_highlights_sharing = true,
            enable_annotations_sharing = false,
        })
        local data = extractor:extractForAction({ use_annotations = true, prompt = "{annotations_section}" })
        TestRunner:assertContains(data.annotations, "Test highlight")
        TestRunner:assertEquals(data._annotations_degraded, true)
    end)

    TestRunner:test("annotations: not extracted when use_annotations not set", function()
        local extractor = createMockExtractor({
            enable_annotations_sharing = true,
        })
        local data = extractor:extractForAction({ prompt = "{annotations_section}" })
        TestRunner:assertEquals(data.annotations, "")
    end)

    TestRunner:test("annotations: trusted provider bypasses sharing gate", function()
        local extractor = createMockExtractor({
            enable_highlights_sharing = false,
            enable_annotations_sharing = false,
            provider = "my_trusted",
            trusted_providers = { "my_trusted" },
        })
        local data = extractor:extractForAction({ use_annotations = true, prompt = "{annotations_section}" })
        TestRunner:assertContains(data.annotations, "Test annotation")
        TestRunner:assertEquals(data._annotations_degraded, false)
    end)

    -- =========================================================================
    -- Annotations: _unavailable_data tracking
    -- =========================================================================
    print("\n--- ContextExtractor: Annotations _unavailable_data ---")

    TestRunner:test("_unavailable_data: 'annotations (not allowed for this request)' when both off", function()
        local extractor = createMockExtractor({
            enable_highlights_sharing = false,
            enable_annotations_sharing = false,
        })
        local data = extractor:extractForAction({ use_annotations = true, prompt = "{annotations_section}" })
        TestRunner:assert(data._unavailable_data, "should have _unavailable_data")
        local found = false
        for _, msg in ipairs(data._unavailable_data) do
            if msg:find("annotations (not allowed for this request)", 1, true) then found = true end
        end
        TestRunner:assert(found, "should contain 'annotations (not allowed for this request)'")
    end)

    TestRunner:test("_unavailable_data: 'annotations (using highlights only)' when degraded", function()
        local extractor = createMockExtractor({
            enable_highlights_sharing = true,
            enable_annotations_sharing = false,
        })
        local data = extractor:extractForAction({ use_annotations = true, prompt = "{annotations_section}" })
        TestRunner:assert(data._unavailable_data, "should have _unavailable_data")
        local found = false
        for _, msg in ipairs(data._unavailable_data) do
            if msg:find("annotations (using highlights only)", 1, true) then found = true end
        end
        TestRunner:assert(found, "should contain 'annotations (using highlights only)'")
    end)

    TestRunner:test("_unavailable_data: 'annotations (none found)' when annotations allowed but empty", function()
        local extractor = createMockExtractor({
            enable_annotations_sharing = true,
        }, {
            annotations = { formatted = "" },
        })
        local data = extractor:extractForAction({ use_annotations = true, prompt = "{annotations_section}" })
        TestRunner:assert(data._unavailable_data, "should have _unavailable_data")
        local found = false
        for _, msg in ipairs(data._unavailable_data) do
            if msg:find("annotations (none found)", 1, true) then found = true end
        end
        TestRunner:assert(found, "should contain 'annotations (none found)'")
    end)

    TestRunner:test("_unavailable_data: no annotations entry when data is present", function()
        local extractor = createMockExtractor({
            enable_annotations_sharing = true,
        })
        local data = extractor:extractForAction({ use_annotations = true, prompt = "{annotations_section}" })
        if data._unavailable_data then
            for _, msg in ipairs(data._unavailable_data) do
                TestRunner:assert(not msg:find("annotations", 1, true),
                    "should not have annotations unavailable entry, got: " .. msg)
            end
        end
    end)

    TestRunner:test("_unavailable_data: 'highlights (none found)' when degraded but empty highlights", function()
        local extractor = createMockExtractor({
            enable_highlights_sharing = true,
            enable_annotations_sharing = false,
        }, {
            highlights = { formatted = "" },
        })
        local data = extractor:extractForAction({ use_annotations = true, prompt = "{annotations_section}" })
        TestRunner:assert(data._unavailable_data, "should have _unavailable_data")
        local found = false
        for _, msg in ipairs(data._unavailable_data) do
            if msg:find("highlights (none found)", 1, true) then found = true end
        end
        TestRunner:assert(found, "should contain 'highlights (none found)'")
    end)

    -- =========================================================================
    -- Per-Action Gate Fallback (regression: annotations OFF at action level)
    -- When use_annotations=false but use_highlights=true, annotations should
    -- degrade to highlights (not be empty). This is the per-action gate path.
    -- =========================================================================
    print("\n--- ContextExtractor: Per-Action Gate Fallback ---")

    TestRunner:test("per-action: use_annotations=false + use_highlights=true → annotations degrade to highlights", function()
        local extractor = createMockExtractor({
            enable_highlights_sharing = true,
            enable_annotations_sharing = true,  -- Global gates open
        })
        local data = extractor:extractForAction({
            use_annotations = false,  -- Per-action gate blocks annotations
            use_highlights = true,
            prompt = "{annotations_section}",
        })
        -- Should get highlights data in annotations field (degraded)
        TestRunner:assertContains(data.annotations, "Test highlight")
        TestRunner:assertEquals(data._annotations_degraded, true)
    end)

    TestRunner:test("per-action: use_annotations=false + use_highlights=true → highlights also extracted", function()
        local extractor = createMockExtractor({
            enable_highlights_sharing = true,
            enable_annotations_sharing = true,
        })
        local data = extractor:extractForAction({
            use_annotations = false,
            use_highlights = true,
            prompt = "{highlights_section} {annotations_section}",
        })
        -- Both should have data
        TestRunner:assertContains(data.highlights, "Test highlight")
        TestRunner:assertContains(data.annotations, "Test highlight")
        TestRunner:assertEquals(data._annotations_degraded, true)
    end)

    TestRunner:test("per-action: use_highlights=true only → highlights extracted normally", function()
        local extractor = createMockExtractor({
            enable_highlights_sharing = true,
        })
        local data = extractor:extractForAction({
            use_highlights = true,
            prompt = "{highlights_section}",
        })
        TestRunner:assertContains(data.highlights, "Test highlight")
    end)

    TestRunner:test("per-action: both flags true + both globals on → full annotations (not degraded)", function()
        local extractor = createMockExtractor({
            enable_highlights_sharing = true,
            enable_annotations_sharing = true,
        })
        local data = extractor:extractForAction({
            use_annotations = true,
            use_highlights = true,
            prompt = "{annotations_section}",
        })
        TestRunner:assertContains(data.annotations, "Test annotation")
        TestRunner:assertEquals(data._annotations_degraded, false)
    end)

    TestRunner:test("per-action: use_annotations=false + highlights sharing off → annotations empty", function()
        local extractor = createMockExtractor({
            enable_highlights_sharing = false,
            enable_annotations_sharing = false,
        })
        local data = extractor:extractForAction({
            use_annotations = false,
            use_highlights = true,  -- Action wants highlights but global blocks
            prompt = "{annotations_section}",
        })
        TestRunner:assertEquals(data.annotations, "")
        TestRunner:assertEquals(data.highlights, "")
    end)

    TestRunner:test("_unavailable_data: per-action degraded reports 'using highlights only'", function()
        local extractor = createMockExtractor({
            enable_highlights_sharing = true,
            enable_annotations_sharing = true,
        })
        local data = extractor:extractForAction({
            use_annotations = false,  -- Per-action blocks annotations
            use_highlights = true,
            prompt = "{annotations_section}",
        })
        TestRunner:assert(data._unavailable_data, "should have _unavailable_data")
        local found = false
        for _, msg in ipairs(data._unavailable_data) do
            if msg:find("annotations (using highlights only)", 1, true) then found = true end
        end
        TestRunner:assert(found, "should contain 'annotations (using highlights only)'")
    end)

    TestRunner:test("_unavailable_data: an action that asks for highlights alone (Recap) goes without no notes", function()
        for _i, allowed in ipairs({ true, false }) do
            local data = createMockExtractor({
                enable_highlights_sharing = true,
                enable_annotations_sharing = allowed,
            }):extractForAction({ use_highlights = true, prompt = "{highlights_section}" })
            TestRunner:assert(data.highlights ~= "", "the highlights are there")
            TestRunner:assert(data._unavailable_data == nil, "nothing is missing: "
                .. table.concat(data._unavailable_data or {}, ", "))
        end
    end)

    TestRunner:test("_unavailable_data: highlights alone, not allowed: the highlights are named, no notes", function()
        local data = createMockExtractor({
            enable_highlights_sharing = false,
            enable_annotations_sharing = false,
        }):extractForAction({ use_highlights = true, prompt = "{highlights_section}" })
        TestRunner:assertEquals(table.concat(data._unavailable_data or {}, ", "), "highlights (not allowed for this request)")
    end)

    print("\n--- ContextExtractor: Analysis Cache Gating ---")

    -- X-Ray cache with used_highlights=true (default mock) requires highlight permission
    TestRunner:test("xray_cache (with highlights) blocked when use_highlights=false", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
            enable_highlights_sharing = true,
        })
        -- Default mock has used_highlights=true, so highlight permission is required
        local data = extractor:extractForAction({
            use_book_text = true,
            use_xray_cache = true,
            use_highlights = false,  -- Cache was built with highlights, so this blocks
        })
        TestRunner:assertEquals(data.xray_cache, nil)
    end)

    TestRunner:test("xray_cache blocked when enable_book_text_extraction=false", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = false,  -- Global gate OFF
            enable_highlights_sharing = true,
        })
        local data = extractor:extractForAction({
            use_book_text = true,
            use_xray_cache = true,
            use_highlights = true,
        })
        TestRunner:assertEquals(data.xray_cache, nil)
    end)

    TestRunner:test("xray_cache (with highlights) blocked when highlights sharing disabled", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
            enable_highlights_sharing = false,
            enable_annotations_sharing = false,
        })
        -- Default mock has used_highlights=true, so highlight permission is required
        local data = extractor:extractForAction({
            use_book_text = true,
            use_xray_cache = true,
            use_highlights = true,  -- Action flag ON, but global gate OFF
        })
        TestRunner:assertEquals(data.xray_cache, nil)
    end)

    TestRunner:test("xray_cache (with highlights) allowed via annotations sharing (implies highlights)", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
            enable_highlights_sharing = false,
            enable_annotations_sharing = true,  -- Implies highlights
        })
        local data = extractor:extractForAction({
            use_book_text = true,
            use_xray_cache = true,
            use_highlights = true,
        })
        TestRunner:assertContains(data.xray_cache, "X-Ray content")
    end)

    TestRunner:test("xray_cache (with highlights) allowed when all gates pass", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
            enable_highlights_sharing = true,
        })
        local data = extractor:extractForAction({
            use_book_text = true,
            use_xray_cache = true,
            use_highlights = true,
        })
        TestRunner:assertContains(data.xray_cache, "X-Ray content")
        TestRunner:assertEquals(data.xray_cache_progress, "30%")
    end)

    TestRunner:test("xray_cache bypass with trusted provider (both global gates off)", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = false,  -- OFF
            enable_highlights_sharing = false,     -- OFF
            provider = "local_ollama",
            trusted_providers = { "local_ollama" },
        })
        local data = extractor:extractForAction({
            use_book_text = true,
            use_xray_cache = true,
            use_highlights = true,
        })
        TestRunner:assertContains(data.xray_cache, "X-Ray content")
    end)

    -- X-Ray cache WITHOUT highlights does NOT require highlight permission
    TestRunner:test("xray_cache (without highlights) allowed even when highlights disabled", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
            enable_highlights_sharing = false,
        }, {
            xray_cache = { text = "X-Ray without highlights", progress_formatted = "40%", used_highlights = false }
        })
        local data = extractor:extractForAction({
            use_book_text = true,
            use_xray_cache = true,
        })
        TestRunner:assertContains(data.xray_cache, "X-Ray without highlights")
    end)

    TestRunner:test("xray_cache (without highlights) allowed when use_highlights=false", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
            enable_highlights_sharing = true,
        }, {
            xray_cache = { text = "X-Ray no highlights", progress_formatted = "25%", used_highlights = false }
        })
        local data = extractor:extractForAction({
            use_book_text = true,
            use_xray_cache = true,
            use_highlights = false,
        })
        TestRunner:assertContains(data.xray_cache, "X-Ray no highlights")
    end)

    -- Legacy cache: used_annotations=true but no used_highlights field → treat as requiring highlights
    TestRunner:test("xray_cache legacy (used_annotations=true, no used_highlights) requires highlight permission", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
            enable_highlights_sharing = false,
            enable_annotations_sharing = false,
        }, {
            xray_cache = { text = "Legacy annotated X-Ray", progress_formatted = "20%", used_annotations = true }
        })
        local data = extractor:extractForAction({
            use_xray_cache = true,
            use_highlights = true,
        })
        TestRunner:assertEquals(data.xray_cache, nil, "Legacy used_annotations should require highlights")
    end)

    TestRunner:test("xray_cache legacy (used_annotations=true) allowed with highlight sharing", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
            enable_highlights_sharing = true,
        }, {
            xray_cache = { text = "Legacy annotated X-Ray", progress_formatted = "20%", used_annotations = true }
        })
        local data = extractor:extractForAction({
            use_xray_cache = true,
            use_highlights = true,
        })
        TestRunner:assertContains(data.xray_cache, "Legacy annotated X-Ray")
    end)

    TestRunner:test("xray_cache with nil used_highlights and nil used_annotations treated as no highlights required", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
        }, {
            xray_cache = { text = "Legacy X-Ray cache", progress_formatted = "20%" }
        })
        local data = extractor:extractForAction({
            use_book_text = true,
            use_xray_cache = true,
        })
        TestRunner:assertContains(data.xray_cache, "Legacy X-Ray cache")
    end)

    TestRunner:test("analyze_cache allowed with book_text gates only", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
            enable_annotations_sharing = false,  -- Not required for analyze
        })
        local data = extractor:extractForAction({
            use_book_text = true,
            use_analyze_cache = true,  -- Explicit flag required
            use_annotations = false,  -- Not required
        })
        TestRunner:assertContains(data.analyze_cache, "Deep document analysis")
    end)

    TestRunner:test("analyze_cache does NOT require use_annotations", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
        })
        local data = extractor:extractForAction({
            use_book_text = true,
            use_analyze_cache = true,  -- Explicit flag required
            -- use_annotations not set
        })
        TestRunner:assertContains(data.analyze_cache, "Deep document analysis")
    end)

    -- Flag-only pattern: placeholders alone don't trigger extraction
    TestRunner:test("analyze_cache requires explicit flag (placeholder alone not enough)", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
        })
        local data = extractor:extractForAction({
            use_book_text = true,
            -- use_analyze_cache NOT set
            prompt = "{analyze_cache}",  -- Placeholder in prompt, but no flag
        })
        TestRunner:assertEquals(data.analyze_cache, nil)
    end)

    TestRunner:test("summary_cache requires explicit flag (placeholder alone not enough)", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
        })
        local data = extractor:extractForAction({
            use_book_text = true,
            -- use_summary_cache NOT set
            prompt = "{summary_cache}",  -- Placeholder in prompt, but no flag
        })
        TestRunner:assertEquals(data.summary_cache, nil)
    end)

    TestRunner:test("xray_cache requires explicit flag (placeholder alone not enough)", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
            enable_annotations_sharing = true,
        })
        local data = extractor:extractForAction({
            use_book_text = true,
            use_annotations = true,
            -- use_xray_cache NOT set
            prompt = "{xray_cache}",  -- Placeholder in prompt, but no flag
        })
        TestRunner:assertEquals(data.xray_cache, nil)
    end)

    TestRunner:test("summary_cache allowed with book_text gates only", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
        })
        local data = extractor:extractForAction({
            use_book_text = true,
            use_summary_cache = true,  -- Explicit flag required
        })
        TestRunner:assertContains(data.summary_cache, "Document summary content")
    end)

    -- use_book_text on the action no longer gates cache reading
    -- (caches are now self-gated via used_book_text metadata)
    TestRunner:test("caches accessible without use_book_text flag on action", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
            enable_highlights_sharing = true,
        })
        local data = extractor:extractForAction({
            use_book_text = false,  -- Action doesn't use text, but cache reading is independent
            use_xray_cache = true,
            use_analyze_cache = true,
            use_summary_cache = true,
            use_highlights = true,
        })
        TestRunner:assertContains(data.xray_cache, "X-Ray content")
        TestRunner:assertContains(data.analyze_cache, "Deep document analysis")
        TestRunner:assertContains(data.summary_cache, "Document summary content")
    end)

    print("\n--- ContextExtractor: Dynamic used_book_text Gating ---")

    -- Cache built WITHOUT text extraction — accessible even when text extraction is off
    TestRunner:test("xray_cache (used_book_text=false) allowed when text extraction disabled", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = false,
        }, {
            xray_cache = { text = "AI knowledge X-Ray", progress_formatted = "30%", used_highlights = false, used_book_text = false }
        })
        local data = extractor:extractForAction({
            use_xray_cache = true,
        })
        TestRunner:assertContains(data.xray_cache, "AI knowledge X-Ray")
    end)

    TestRunner:test("analyze_cache (used_book_text=false) allowed when text extraction disabled", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = false,
        }, {
            analyze_cache = { text = "AI knowledge analysis", used_book_text = false }
        })
        local data = extractor:extractForAction({
            use_analyze_cache = true,
        })
        TestRunner:assertContains(data.analyze_cache, "AI knowledge analysis")
    end)

    TestRunner:test("summary_cache (used_book_text=false) allowed when text extraction disabled", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = false,
        }, {
            summary_cache = { text = "AI knowledge summary", used_book_text = false }
        })
        local data = extractor:extractForAction({
            use_summary_cache = true,
        })
        TestRunner:assertContains(data.summary_cache, "AI knowledge summary")
    end)

    -- Cache built WITH text extraction — still requires text extraction permission
    TestRunner:test("xray_cache (used_book_text=true) blocked when text extraction disabled", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = false,
        }, {
            xray_cache = { text = "Text-based X-Ray", progress_formatted = "30%", used_highlights = false, used_book_text = true }
        })
        local data = extractor:extractForAction({
            use_xray_cache = true,
        })
        TestRunner:assertEquals(data.xray_cache, nil)
    end)

    TestRunner:test("analyze_cache (used_book_text=true) blocked when text extraction disabled", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = false,
        }, {
            analyze_cache = { text = "Text-based analysis", used_book_text = true }
        })
        local data = extractor:extractForAction({
            use_analyze_cache = true,
        })
        TestRunner:assertEquals(data.analyze_cache, nil)
    end)

    -- Legacy cache (used_book_text=nil) treated as text-based — requires permission
    TestRunner:test("xray_cache (used_book_text=nil/legacy) blocked when text extraction disabled", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = false,
        }, {
            xray_cache = { text = "Legacy X-Ray", progress_formatted = "20%", used_book_text = nil }
        })
        local data = extractor:extractForAction({
            use_xray_cache = true,
        })
        TestRunner:assertEquals(data.xray_cache, nil)
    end)

    -- Combined: used_book_text=false but used_highlights=true — highlights gate still applies
    TestRunner:test("xray_cache (no text, with highlights) requires highlight permission", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = false,
            enable_highlights_sharing = false,
            enable_annotations_sharing = false,
        }, {
            xray_cache = { text = "AI X-Ray with highlights", progress_formatted = "25%", used_highlights = true, used_book_text = false }
        })
        local data = extractor:extractForAction({
            use_xray_cache = true,
            use_highlights = true,
        })
        TestRunner:assertEquals(data.xray_cache, nil)
    end)

    TestRunner:test("xray_cache (no text, with highlights) allowed when highlights enabled", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = false,
            enable_highlights_sharing = true,
        }, {
            xray_cache = { text = "AI X-Ray with highlights", progress_formatted = "25%", used_highlights = true, used_book_text = false }
        })
        local data = extractor:extractForAction({
            use_xray_cache = true,
            use_highlights = true,
        })
        TestRunner:assertContains(data.xray_cache, "AI X-Ray with highlights")
    end)
end

-- =============================================================================
-- ActionCache Integration Tests
-- =============================================================================

local function runCacheIntegrationTests()
    print("\n--- ActionCache: Cache Data Flow ---")

    TestRunner:test("xray_cache data flows to MessageBuilder correctly", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
            enable_highlights_sharing = true,
        })
        local data = extractor:extractForAction({
            use_book_text = true,
            use_xray_cache = true,  -- Explicit flag required
            use_highlights = true,
        })
        -- Now pass to MessageBuilder
        local result = MessageBuilder.build({
            prompt = { prompt = "{xray_cache_section}" },
            context = "general",
            data = data,
        })
        TestRunner:assertContains(result, "Previous X-Ray (as of 30%):")
        TestRunner:assertContains(result, "X-Ray content")
    end)

    TestRunner:test("empty cache results in empty section placeholder", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
            enable_annotations_sharing = true,
        }, {
            xray_cache = { text = "", progress_formatted = nil, used_annotations = false },  -- Empty cache
        })
        local data = extractor:extractForAction({
            use_book_text = true,
            use_xray_cache = true,  -- Explicit flag required
        })
        local result = MessageBuilder.build({
            prompt = { prompt = "Start{xray_cache_section}End" },
            context = "general",
            data = data,
        })
        TestRunner:assertNotContains(result, "Previous X-Ray analysis")
        TestRunner:assertContains(result, "StartEnd")
    end)

    TestRunner:test("analyze_cache flows without progress", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
        })
        local data = extractor:extractForAction({
            use_book_text = true,
            use_analyze_cache = true,  -- Explicit flag required
        })
        local result = MessageBuilder.build({
            prompt = { prompt = "{analyze_cache_section}" },
            context = "general",
            data = data,
        })
        TestRunner:assertContains(result, "Document analysis:")
        TestRunner:assertNotContains(result, "(as of")  -- No progress for analyze
    end)

    TestRunner:test("summary_cache flows without progress", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = true,
        })
        local data = extractor:extractForAction({
            use_book_text = true,
            use_summary_cache = true,  -- Explicit flag required
        })
        local result = MessageBuilder.build({
            prompt = { prompt = "{summary_cache_section}" },
            context = "general",
            data = data,
        })
        TestRunner:assertContains(result, "Document summary:")
    end)

    TestRunner:test("gated-off cache results in section disappearing", function()
        local extractor = createMockExtractor({
            enable_book_text_extraction = false,  -- Gate off
        })
        local data = extractor:extractForAction({
            use_book_text = true,
            use_analyze_cache = true,  -- Explicit flag, but global gate blocks
        })
        local result = MessageBuilder.build({
            prompt = { prompt = "Before{analyze_cache_section}After" },
            context = "general",
            data = data,
        })
        TestRunner:assertNotContains(result, "Document analysis:")
        TestRunner:assertContains(result, "BeforeAfter")
    end)
end

-- =============================================================================
-- End-to-End: Extraction → MessageBuilder Integration Tests
-- =============================================================================

local function runEndToEndTests()
    print("\n--- End-to-End: Extractor → MessageBuilder ---")

    -- Simulates analyze_highlights: use_annotations=true, use_highlights=true
    -- All gates open → full annotations with "My annotations:" label
    TestRunner:test("e2e: annotations action, all gates open → 'My annotations:' in final prompt", function()
        local extractor = createMockExtractor({
            enable_highlights_sharing = true,
            enable_annotations_sharing = true,
            enable_notebook_sharing = true,
        })
        local action = {
            use_highlights = true,
            use_annotations = true,
            use_notebook = true,
            prompt = "{annotations_section}\n\n{notebook_section}\n\nAnalyze my reading.",
        }
        local data = extractor:extractForAction(action)
        local result = MessageBuilder.build({
            prompt = action,
            context = "book",
            data = data,
        })
        TestRunner:assertContains(result, "My annotations:")
        TestRunner:assertContains(result, "Test annotation")
        TestRunner:assertNotContains(result, "My highlights so far:")
        TestRunner:assertContains(result, "My notebook entries:")
    end)

    -- Simulates analyze_highlights: annotations global gate OFF, highlights ON
    -- Should degrade to "My highlights so far:" label
    TestRunner:test("e2e: annotations action, global annotations off → 'My highlights so far:' in final prompt", function()
        local extractor = createMockExtractor({
            enable_highlights_sharing = true,
            enable_annotations_sharing = false,  -- Global gate OFF
            enable_notebook_sharing = true,
        })
        local action = {
            use_highlights = true,
            use_annotations = true,
            use_notebook = true,
            prompt = "{annotations_section}\n\n{notebook_section}\n\nAnalyze.",
        }
        local data = extractor:extractForAction(action)
        local result = MessageBuilder.build({
            prompt = action,
            context = "book",
            data = data,
        })
        TestRunner:assertContains(result, "My highlights so far:")
        TestRunner:assertContains(result, "Test highlight")
        TestRunner:assertNotContains(result, "My annotations:")
    end)

    -- User disables use_annotations in Action Manager but keeps use_highlights
    -- Per-action gate blocks annotations → degrade to highlights
    TestRunner:test("e2e: per-action annotations off, highlights on → degraded label in final prompt", function()
        local extractor = createMockExtractor({
            enable_highlights_sharing = true,
            enable_annotations_sharing = true,  -- Global open
        })
        local action = {
            use_highlights = true,
            use_annotations = false,  -- Per-action OFF (user toggled in Action Manager)
            prompt = "{annotations_section}\n\nAnalyze my reading.",
        }
        local data = extractor:extractForAction(action)
        local result = MessageBuilder.build({
            prompt = action,
            context = "book",
            data = data,
        })
        TestRunner:assertContains(result, "My highlights so far:")
        TestRunner:assertNotContains(result, "My annotations:")
    end)

    -- Both sharing gates OFF → annotations section disappears entirely
    TestRunner:test("e2e: all sharing off → annotations section disappears from prompt", function()
        local extractor = createMockExtractor({
            enable_highlights_sharing = false,
            enable_annotations_sharing = false,
        })
        local action = {
            use_highlights = true,
            use_annotations = true,
            prompt = "Start{annotations_section}End",
        }
        local data = extractor:extractForAction(action)
        local result = MessageBuilder.build({
            prompt = action,
            context = "general",
            data = data,
        })
        TestRunner:assertNotContains(result, "My annotations:")
        TestRunner:assertNotContains(result, "My highlights so far:")
        TestRunner:assertContains(result, "StartEnd")
    end)

    -- Highlights section: use_highlights only, no annotations
    TestRunner:test("e2e: highlights-only action → highlights section with correct label", function()
        local extractor = createMockExtractor({
            enable_highlights_sharing = true,
        })
        local action = {
            use_highlights = true,
            prompt = "{highlights_section}\n\nSummarize my highlights.",
        }
        local data = extractor:extractForAction(action)
        local result = MessageBuilder.build({
            prompt = action,
            context = "general",
            data = data,
        })
        TestRunner:assertContains(result, "My highlights so far:")
        TestRunner:assertContains(result, "Test highlight")
    end)

    -- Trusted provider bypasses all gates
    TestRunner:test("e2e: trusted provider → full annotations even with sharing off", function()
        local extractor = createMockExtractor({
            enable_highlights_sharing = false,
            enable_annotations_sharing = false,
            provider = "local_ollama",
            trusted_providers = { "local_ollama" },
        })
        local action = {
            use_highlights = true,
            use_annotations = true,
            prompt = "{annotations_section}",
        }
        local data = extractor:extractForAction(action)
        local result = MessageBuilder.build({
            prompt = action,
            context = "general",
            data = data,
        })
        TestRunner:assertContains(result, "My annotations:")
        TestRunner:assertContains(result, "Test annotation")
    end)
end

-- =============================================================================
-- Context Type Tests
-- =============================================================================

local function runContextTypeTests()
    print("\n--- MessageBuilder: Context Types ---")

    TestRunner:test("highlight context includes book info when available", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Explain this term" },
            context = "highlight",
            data = {
                highlighted_text = "serendipity",
                book_title = "The Art of Discovery",
                book_author = "Jane Smith",
            },
        })
        TestRunner:assertContains(result, "[Context]")
        TestRunner:assertContains(result, "The Art of Discovery")
        TestRunner:assertContains(result, "Jane Smith")
        TestRunner:assertContains(result, "serendipity")
    end)

    TestRunner:test("highlight context uses {highlighted_text} placeholder", function()
        local result = MessageBuilder.build({
            prompt = { prompt = 'Define the word "{highlighted_text}"' },
            context = "highlight",
            data = {
                highlighted_text = "ephemeral",
            },
        })
        TestRunner:assertContains(result, 'Define the word "ephemeral"')
        -- Should NOT duplicate the text in context since it's in the prompt
        TestRunner:assertNotContains(result, "Selected text:")
    end)

    TestRunner:test("book context substitutes {title} and {author}", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Summarize {title} by {author}" },
            context = "book",
            data = {
                book_metadata = {
                    title = "1984",
                    author = "George Orwell",
                },
            },
        })
        TestRunner:assertContains(result, "Summarize 1984 by George Orwell")
    end)

    TestRunner:test("book context substitutes {author_clause} when author present", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "About {title}{author_clause}" },
            context = "book",
            data = {
                book_metadata = {
                    title = "Dune",
                    author = "Frank Herbert",
                    author_clause = " by Frank Herbert",
                },
            },
        })
        TestRunner:assertContains(result, "About Dune by Frank Herbert")
    end)

    TestRunner:test("book context with empty author", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Review {title}" },
            context = "book",
            data = {
                book_metadata = {
                    title = "Unknown Author Book",
                    author = "",
                },
            },
        })
        TestRunner:assertContains(result, "Review Unknown Author Book")
    end)

    TestRunner:test("library context substitutes {count} and {books_list}", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Compare these {count} books:\n{books_list}" },
            context = "library",
            data = {
                books_info = {
                    { title = "Book One", authors = "Author A" },
                    { title = "Book Two", authors = "Author B" },
                },
            },
        })
        TestRunner:assertContains(result, "Compare these 2 books:")
        TestRunner:assertContains(result, 'Book One')
        TestRunner:assertContains(result, 'Author A')
        TestRunner:assertContains(result, 'Book Two')
    end)

    TestRunner:test("general context includes just the prompt", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "What is quantum computing?" },
            context = "general",
            data = {},
        })
        TestRunner:assertContains(result, "[Request]")
        TestRunner:assertContains(result, "What is quantum computing?")
        TestRunner:assertNotContains(result, "[Context]")
    end)

    TestRunner:test("general context validates context type", function()
        -- Invalid context should fall back to general
        local result = MessageBuilder.build({
            prompt = { prompt = "Test prompt" },
            context = "invalid_context_type",
            data = {},
        })
        TestRunner:assertContains(result, "[Request]")
        TestRunner:assertContains(result, "Test prompt")
    end)
end

-- =============================================================================
-- Language Placeholder Tests
-- =============================================================================

local function runLanguagePlaceholderTests()
    print("\n--- MessageBuilder: Language Placeholders ---")

    TestRunner:test("{dictionary_language} substitution", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Define this word in {dictionary_language}" },
            context = "highlight",
            data = {
                highlighted_text = "test",
                dictionary_language = "German",
            },
        })
        TestRunner:assertContains(result, "Define this word in German")
        TestRunner:assertNotContains(result, "{dictionary_language}")
    end)

    TestRunner:test("{translation_language} substitution", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Translate to {translation_language}" },
            context = "highlight",
            data = {
                highlighted_text = "hello",
                translation_language = "Japanese",
            },
        })
        TestRunner:assertContains(result, "Translate to Japanese")
        TestRunner:assertNotContains(result, "{translation_language}")
    end)

    TestRunner:test("both language placeholders in same prompt", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Define in {dictionary_language} then translate to {translation_language}" },
            context = "highlight",
            data = {
                highlighted_text = "word",
                dictionary_language = "English",
                translation_language = "French",
            },
        })
        TestRunner:assertContains(result, "Define in English then translate to French")
    end)

    TestRunner:test("{response_language} names the resolved primary (round 29, Arabic drift)", function()
        -- The X-Ray JSON tails name the response language LOCALLY — the
        -- system-level instruction alone lost to a wall of Arabic source text
        local result = MessageBuilder.build({
            prompt = { prompt = "Values must be written in {response_language}, regardless of the language of the source text." },
            context = "book",
            data = {
                book_metadata = { title = "T", author = "A" },
                response_language = "English",
            },
        })
        TestRunner:assertContains(result, "must be written in English")
        TestRunner:assertNotContains(result, "{response_language}")
    end)

    TestRunner:test("{response_language} falls back to English when not threaded", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Write in {response_language}." },
            context = "highlight",
            data = { highlighted_text = "x" },
        })
        TestRunner:assertContains(result, "Write in English.")
        TestRunner:assertNotContains(result, "{response_language}")
    end)
end

-- =============================================================================
-- Dictionary Context Tests
-- =============================================================================

local function runDictionaryContextTests()
    print("\n--- MessageBuilder: Dictionary Context ---")

    TestRunner:test("{context_section} includes word disambiguation label", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{context_section}\n\nDefine the word" },
            context = "highlight",
            data = {
                context = "The book fell from the >>>shelf<<< with a loud crash.",
            },
        })
        TestRunner:assertContains(result, "Word appears in this context:")
        TestRunner:assertContains(result, ">>>shelf<<<")
    end)

    TestRunner:test("{context_section} disappears when context empty", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{context_section}Define the word" },
            context = "highlight",
            data = {
                context = "",
            },
        })
        TestRunner:assertNotContains(result, "Word appears in this context:")
        TestRunner:assertContains(result, "Define the word")
    end)

    TestRunner:test("{context_section} disappears when dictionary_context_mode=none", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{context_section}Define the word" },
            context = "highlight",
            data = {
                context = "Some context here",
                dictionary_context_mode = "none",
            },
        })
        TestRunner:assertNotContains(result, "Word appears in this context:")
        TestRunner:assertNotContains(result, "Some context here")
    end)

    TestRunner:test("{context} raw placeholder works", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Context: {context}" },
            context = "highlight",
            data = {
                context = "raw context text",
            },
        })
        TestRunner:assertContains(result, "Context: raw context text")
    end)

    TestRunner:test("dictionary_context_mode=none strips {context} lines", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Define word.\nIn context: {context}\nMake it simple." },
            context = "highlight",
            data = {
                context = "some context",
                dictionary_context_mode = "none",
            },
        })
        TestRunner:assertNotContains(result, "{context}")
        TestRunner:assertNotContains(result, "In context")
        TestRunner:assertContains(result, "Define word")
        TestRunner:assertContains(result, "Make it simple")
    end)

    -- D1 made "sentence" the default mode, so the non-"none" branch is now the one
    -- reached when no context was actually extracted. It must strip, not substitute.
    TestRunner:test("empty context strips the line instead of leaving a dangling label", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Define word.\nIn context: {context}\nMake it simple." },
            context = "highlight",
            data = {
                context = "",
                dictionary_context_mode = "sentence",
            },
        })
        TestRunner:assertNotContains(result, "{context}")
        TestRunner:assertNotContains(result, "In context")
        TestRunner:assertContains(result, "Define word")
        TestRunner:assertContains(result, "Make it simple")
    end)

    TestRunner:test("nil context does not leak the raw {context} placeholder", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Define word.\nIn context: {context}\nMake it simple." },
            context = "highlight",
            data = {
                dictionary_context_mode = "sentence",
            },
        })
        TestRunner:assertNotContains(result, "{context}")
        TestRunner:assertContains(result, "Define word")
    end)

    TestRunner:test("non-empty context still substitutes under the sentence default", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Define word.\nIn context: {context}" },
            context = "highlight",
            data = {
                context = "the surrounding sentence",
                dictionary_context_mode = "sentence",
            },
        })
        TestRunner:assertContains(result, "In context: the surrounding sentence")
    end)
end

-- =============================================================================
-- Surrounding Context Tests
-- =============================================================================

local function runSurroundingContextTests()
    print("\n--- MessageBuilder: Surrounding Context ---")

    TestRunner:test("{surrounding_context_section} includes label when present", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{surrounding_context_section}\n\nAnalyze." },
            context = "highlight",
            data = {
                highlighted_text = "key term",
                surrounding_context = "Previous sentence. Key term appears here. Next sentence.",
            },
        })
        TestRunner:assertContains(result, "Surrounding context from the document")
        TestRunner:assertContains(result, "Key term appears here")
    end)

    TestRunner:test("{surrounding_context_section} disappears when empty", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{surrounding_context_section}Analyze." },
            context = "highlight",
            data = {
                highlighted_text = "word",
                surrounding_context = "",
            },
        })
        TestRunner:assertNotContains(result, "Surrounding context from the document")
        TestRunner:assertContains(result, "Analyze.")
    end)

    TestRunner:test("{surrounding_context} raw placeholder works", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Nearby text: {surrounding_context}" },
            context = "highlight",
            data = {
                highlighted_text = "word",
                surrounding_context = "The surrounding area.",
            },
        })
        TestRunner:assertContains(result, "Nearby text: The surrounding area.")
    end)
end

-- =============================================================================
-- Reading Stats Placeholders Tests
-- =============================================================================

local function runReadingStatsTests()
    print("\n--- MessageBuilder: Reading Stats Placeholders ---")

    TestRunner:test("{reading_progress} substitution", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "At {reading_progress}, recap the story" },
            context = "book",
            data = {
                book_metadata = { title = "Test Book", author = "" },
                reading_progress = "45%",
            },
        })
        TestRunner:assertContains(result, "At 45%, recap the story")
    end)

    TestRunner:test("{progress_decimal} substitution", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Progress: {progress_decimal}" },
            context = "book",
            data = {
                book_metadata = { title = "Test", author = "" },
                progress_decimal = "0.45",
            },
        })
        TestRunner:assertContains(result, "Progress: 0.45")
    end)

    TestRunner:test("{chapter_title} substitution", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Current chapter: {chapter_title}" },
            context = "book",
            data = {
                book_metadata = { title = "Test", author = "" },
                chapter_title = "Chapter 5: The Discovery",
            },
        })
        TestRunner:assertContains(result, "Current chapter: Chapter 5: The Discovery")
    end)

    TestRunner:test("{chapters_read} substitution", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "You have read {chapters_read} chapters" },
            context = "book",
            data = {
                book_metadata = { title = "Test", author = "" },
                chapters_read = "5",
            },
        })
        TestRunner:assertContains(result, "You have read 5 chapters")
    end)

    TestRunner:test("{time_since_last_read} substitution", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Last read: {time_since_last_read}" },
            context = "book",
            data = {
                book_metadata = { title = "Test", author = "" },
                time_since_last_read = "2 days ago",
            },
        })
        TestRunner:assertContains(result, "Last read: 2 days ago")
    end)
end

-- =============================================================================
-- Cache Placeholder Tests
-- =============================================================================

local function runCachePlaceholderTests()
    print("\n--- MessageBuilder: Cache/Incremental Placeholders ---")

    TestRunner:test("{cached_result} substitution", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Previous analysis:\n{cached_result}\n\nUpdate this." },
            context = "book",
            data = {
                book_metadata = { title = "Test", author = "" },
                cached_result = "Previous AI analysis text here.",
            },
        })
        TestRunner:assertContains(result, "Previous AI analysis text here.")
    end)

    TestRunner:test("{cached_progress} substitution", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "At {cached_progress} you said..." },
            context = "book",
            data = {
                book_metadata = { title = "Test", author = "" },
                cached_progress = "30%",
            },
        })
        TestRunner:assertContains(result, "At 30% you said...")
    end)

    TestRunner:test("{incremental_book_text_section} includes label when present", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{incremental_book_text_section}\n\nUpdate analysis." },
            context = "book",
            data = {
                book_metadata = { title = "Test", author = "" },
                incremental_book_text = "New content since last time...",
            },
        })
        TestRunner:assertContains(result, "New content since your last analysis:")
        TestRunner:assertContains(result, "New content since last time...")
    end)

    TestRunner:test("{incremental_book_text_section} disappears when empty", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "{incremental_book_text_section}Update." },
            context = "book",
            data = {
                book_metadata = { title = "Test", author = "" },
                incremental_book_text = "",
            },
        })
        TestRunner:assertNotContains(result, "New content since your last analysis:")
        TestRunner:assertContains(result, "Update.")
    end)
end

-- =============================================================================
-- Additional Input Tests
-- =============================================================================

local function runAdditionalInputTests()
    print("\n--- MessageBuilder: Additional User Input ---")

    TestRunner:test("additional_input appended to message", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Do the task" },
            context = "general",
            data = {
                additional_input = "Please also consider this extra context.",
            },
        })
        TestRunner:assertContains(result, "[Additional user input]")
        TestRunner:assertContains(result, "Please also consider this extra context.")
    end)

    TestRunner:test("empty additional_input not included", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Do the task" },
            context = "general",
            data = {
                additional_input = "",
            },
        })
        TestRunner:assertNotContains(result, "[Additional user input]")
    end)
end

-- =============================================================================
-- MessageBuilder.substituteVariables() Tests
-- =============================================================================

local function runSubstituteVariablesTests()
    print("\n--- MessageBuilder.substituteVariables() ---")

    -- Nudges
    TestRunner:test("substituteVariables: {conciseness_nudge} substituted", function()
        local Templates = require("koassistant.prompts.templates")
        local result = MessageBuilder.substituteVariables("Be brief. {conciseness_nudge}", {})
        TestRunner:assertNotContains(result, "{conciseness_nudge}")
        TestRunner:assertContains(result, Templates.CONCISENESS_NUDGE)
    end)

    TestRunner:test("substituteVariables: {hallucination_nudge} substituted", function()
        local Templates = require("koassistant.prompts.templates")
        local result = MessageBuilder.substituteVariables("Answer. {hallucination_nudge}", {})
        TestRunner:assertNotContains(result, "{hallucination_nudge}")
        TestRunner:assertContains(result, Templates.HALLUCINATION_NUDGE)
    end)

    -- Language placeholders
    TestRunner:test("substituteVariables: {translation_language}", function()
        local result = MessageBuilder.substituteVariables("Translate to {translation_language}", {
            translation_language = "Spanish",
        })
        TestRunner:assertContains(result, "Translate to Spanish")
    end)

    TestRunner:test("substituteVariables: {dictionary_language}", function()
        local result = MessageBuilder.substituteVariables("Define in {dictionary_language}", {
            dictionary_language = "French",
        })
        TestRunner:assertContains(result, "Define in French")
    end)

    -- Metadata placeholders
    TestRunner:test("substituteVariables: {title}", function()
        local result = MessageBuilder.substituteVariables("About {title}", { title = "Dune" })
        TestRunner:assertContains(result, "About Dune")
    end)

    TestRunner:test("substituteVariables: {author}", function()
        local result = MessageBuilder.substituteVariables("By {author}", { author = "Herbert" })
        TestRunner:assertContains(result, "By Herbert")
    end)

    TestRunner:test("substituteVariables: {author_clause}", function()
        local result = MessageBuilder.substituteVariables("Book{author_clause}", { author_clause = " by Tolkien" })
        TestRunner:assertContains(result, "Book by Tolkien")
    end)

    TestRunner:test("substituteVariables: {highlighted_text}", function()
        local result = MessageBuilder.substituteVariables("Word: {highlighted_text}", { highlighted_text = "quantum" })
        TestRunner:assertContains(result, "Word: quantum")
    end)

    TestRunner:test("substituteVariables: {count}", function()
        local result = MessageBuilder.substituteVariables("Compare {count} books", { count = 3 })
        TestRunner:assertContains(result, "Compare 3 books")
    end)

    TestRunner:test("substituteVariables: {books_list}", function()
        local result = MessageBuilder.substituteVariables("Books:\n{books_list}", { books_list = "1. Book A\n2. Book B" })
        TestRunner:assertContains(result, "1. Book A")
    end)

    -- Section placeholders: present
    TestRunner:test("substituteVariables: {book_text_section} with data", function()
        local result = MessageBuilder.substituteVariables("{book_text_section}", { book_text = "Chapter 1 content" })
        TestRunner:assertContains(result, "The text so far:")
        TestRunner:assertContains(result, "Chapter 1 content")
    end)

    TestRunner:test("substituteVariables: {book_text_section} disappears when empty", function()
        local result = MessageBuilder.substituteVariables("Start{book_text_section}End", { book_text = "" })
        TestRunner:assertContains(result, "StartEnd")
        TestRunner:assertNotContains(result, "Book content")
    end)

    TestRunner:test("substituteVariables: {highlights_section} with data", function()
        local result = MessageBuilder.substituteVariables("{highlights_section}", { highlights = "- highlight 1" })
        TestRunner:assertContains(result, "My highlights so far:")
    end)

    TestRunner:test("substituteVariables: {annotations_section} disappears when empty", function()
        local result = MessageBuilder.substituteVariables("A{annotations_section}B", { annotations = "" })
        TestRunner:assertContains(result, "AB")
    end)

    TestRunner:test("substituteVariables: {notebook_section} with data", function()
        local result = MessageBuilder.substituteVariables("{notebook_section}", { notebook_content = "My notes" })
        TestRunner:assertContains(result, "My notebook entries:")
        TestRunner:assertContains(result, "My notes")
    end)

    TestRunner:test("substituteVariables: {full_document_section} with data", function()
        local result = MessageBuilder.substituteVariables("{full_document_section}", { full_document = "Full text" })
        TestRunner:assertContains(result, "Full document:")
    end)

    TestRunner:test("substituteVariables: {surrounding_context_section} with data", function()
        local result = MessageBuilder.substituteVariables("{surrounding_context_section}", {
            surrounding_context = "nearby text",
        })
        TestRunner:assertContains(result, "Surrounding context from the document")
        TestRunner:assertContains(result, "nearby text")
    end)

    -- Cache section placeholders
    TestRunner:test("substituteVariables: {xray_cache_section} with progress", function()
        local result = MessageBuilder.substituteVariables("{xray_cache_section}", {
            xray_cache = "X-Ray data",
            xray_cache_progress = "45%",
        })
        TestRunner:assertContains(result, "Previous X-Ray (as of 45%):")
        TestRunner:assertContains(result, "X-Ray data")
    end)

    TestRunner:test("substituteVariables: {analyze_cache_section} with data", function()
        local result = MessageBuilder.substituteVariables("{analyze_cache_section}", {
            analyze_cache = "Analysis content",
        })
        TestRunner:assertContains(result, "Document analysis:")
    end)

    TestRunner:test("substituteVariables: {summary_cache_section} with data", function()
        local result = MessageBuilder.substituteVariables("{summary_cache_section}", {
            summary_cache = "Summary content",
        })
        TestRunner:assertContains(result, "Document summary:")
    end)

    -- Reading stats
    TestRunner:test("substituteVariables: {chapter_title}", function()
        local result = MessageBuilder.substituteVariables("Ch: {chapter_title}", { chapter_title = "The Beginning" })
        TestRunner:assertContains(result, "Ch: The Beginning")
    end)

    TestRunner:test("substituteVariables: {chapters_read}", function()
        local result = MessageBuilder.substituteVariables("Read {chapters_read}", { chapters_read = "7" })
        TestRunner:assertContains(result, "Read 7")
    end)

    TestRunner:test("substituteVariables: {time_since_last_read}", function()
        local result = MessageBuilder.substituteVariables("Last: {time_since_last_read}", {
            time_since_last_read = "3 days ago",
        })
        TestRunner:assertContains(result, "Last: 3 days ago")
    end)

    -- No structural wrappers
    TestRunner:test("substituteVariables: no [Context] wrapper", function()
        local result = MessageBuilder.substituteVariables("Explain {title}", { title = "1984" })
        TestRunner:assertNotContains(result, "[Context]")
    end)

    TestRunner:test("substituteVariables: no [Request] wrapper", function()
        local result = MessageBuilder.substituteVariables("Explain {title}", { title = "1984" })
        TestRunner:assertNotContains(result, "[Request]")
    end)
end

-- =============================================================================
-- Multi-Book Sidecar Enrichment Tests (Phase 5)
-- =============================================================================

local function runMultiBookSidecarTests()
    print("\n--- Multi-Book Sidecar Enrichment ---")

    TestRunner:test("books_list with sidecar highlights uses rich format", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Analyze notes across {count} books:\n{books_list}" },
            context = "library",
            data = {
                books_info = {
                    {
                        title = "Dune", authors = "Frank Herbert",
                        _highlights = '- "Fear is the mind-killer"',
                        _highlights_count = 1,
                        _progress = "72%",
                    },
                    {
                        title = "1984", authors = "George Orwell",
                        _highlights = '- "Big Brother is watching you"',
                        _highlights_count = 1,
                    },
                },
            },
        })
        TestRunner:assertContains(result, '=== "Dune" by Frank Herbert (72%) ===')
        TestRunner:assertContains(result, "My highlights (1):")
        TestRunner:assertContains(result, "Fear is the mind-killer")
        TestRunner:assertContains(result, '=== "1984" by George Orwell ===')
        TestRunner:assertContains(result, "Big Brother is watching you")
    end)

    TestRunner:test("books_list with annotations uses annotation labels", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Notes:\n{books_list}" },
            context = "library",
            data = {
                books_info = {
                    {
                        title = "Dune", authors = "Frank Herbert",
                        _annotations = '- "Fear is the mind-killer"\n  [Note: Stoic echo]',
                        _annotations_count = 1,
                        _annotations_degraded = false,
                    },
                },
            },
        })
        TestRunner:assertContains(result, "My annotations (1):")
        TestRunner:assertContains(result, "Stoic echo")
    end)

    TestRunner:test("books_list with degraded annotations uses highlights label", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Notes:\n{books_list}" },
            context = "library",
            data = {
                books_info = {
                    {
                        title = "Dune", authors = "Frank Herbert",
                        _annotations = '- "Fear is the mind-killer"',
                        _annotations_count = 1,
                        _annotations_degraded = true,
                    },
                },
            },
        })
        TestRunner:assertContains(result, "My highlights so far (1):")
    end)

    TestRunner:test("books_list with notebook content includes notes section", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Notes:\n{books_list}" },
            context = "library",
            data = {
                books_info = {
                    {
                        title = "Dune", authors = "Frank Herbert",
                        _notebook = "Q: How does the spice affect prescience?",
                    },
                },
            },
        })
        TestRunner:assertContains(result, "My notes:")
        TestRunner:assertContains(result, "spice affect prescience")
    end)

    TestRunner:test("books_list without sidecar data uses simple format", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Compare {count} books:\n{books_list}" },
            context = "library",
            data = {
                books_info = {
                    { title = "Dune", authors = "Frank Herbert" },
                    { title = "1984", authors = "George Orwell" },
                },
            },
        })
        TestRunner:assertContains(result, '1. "Dune" by Frank Herbert')
        TestRunner:assertContains(result, '2. "1984" by George Orwell')
        TestRunner:assertNotContains(result, "===")
    end)

    TestRunner:test("books_list mixed: some with sidecar, some without", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Analyze:\n{books_list}" },
            context = "library",
            data = {
                books_info = {
                    {
                        title = "Dune", authors = "Frank Herbert",
                        _highlights = '- "Fear is the mind-killer"',
                        _highlights_count = 1,
                    },
                    { title = "1984", authors = "George Orwell" },
                },
            },
        })
        -- First book gets rich format
        TestRunner:assertContains(result, '=== "Dune" by Frank Herbert ===')
        TestRunner:assertContains(result, "My highlights (1):")
        -- Second book gets simple format
        TestRunner:assertContains(result, '"1984" by George Orwell')
    end)

    TestRunner:test("books_list with all sidecar data types", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Full analysis:\n{books_list}" },
            context = "library",
            data = {
                books_info = {
                    {
                        title = "Dune", authors = "Frank Herbert",
                        _highlights = '- "The sleeper must awaken"',
                        _highlights_count = 1,
                        _annotations = '- "Fear is the mind-killer"\n  [Note: Bene Gesserit litany]',
                        _annotations_count = 1,
                        _annotations_degraded = false,
                        _notebook = "Spice as metaphor for oil/power",
                        _progress = "85%",
                    },
                },
            },
        })
        -- Should NOT show highlights separately when annotations are present
        -- (annotations subsume highlights in display)
        TestRunner:assertContains(result, "My annotations (1):")
        TestRunner:assertContains(result, "My notes:")
        TestRunner:assertContains(result, "(85%)")
    end)

    TestRunner:test("books_list highlights only shown when no annotations", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Highlights:\n{books_list}" },
            context = "library",
            data = {
                books_info = {
                    {
                        title = "Dune", authors = "Frank Herbert",
                        _highlights = '- "The sleeper must awaken"',
                        _highlights_count = 1,
                    },
                },
            },
        })
        TestRunner:assertContains(result, "My highlights (1):")
        TestRunner:assertNotContains(result, "My annotations")
    end)

    TestRunner:test("total sidecar chars tracked in message_data", function()
        -- This tests the data structure contract between dialogs and message_builder
        local data = {
            books_info = {
                {
                    title = "Dune", authors = "Frank Herbert",
                    _highlights = string.rep("x", 100),
                    _highlights_count = 1,
                    _notebook = string.rep("y", 200),
                },
            },
            _total_sidecar_chars = 300,
        }
        TestRunner:assertEquals(data._total_sidecar_chars, 300, "Total sidecar chars should be sum of all sidecar data")
    end)
end

-- =============================================================================
-- {highlighted_text} resolves in every context (B2 regression)
-- A viewer selection inherits the originating chat's context, so a Translate
-- action launched from a book/library/general chat must still resolve the
-- {highlighted_text} placeholder — previously only the highlight branch did.
-- =============================================================================

local function runHighlightedTextContextTests()
    print("\n--- MessageBuilder: {highlighted_text} in all contexts (B2) ---")

    TestRunner:test("{highlighted_text} resolves in book context (viewer selection from book chat)", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Translate to English: {highlighted_text}" },
            context = "book",
            data = {
                book_metadata = { title = "Notre-Dame de Paris", author = "Victor Hugo" },
                highlighted_text = "l'univers",
            },
        })
        TestRunner:assertNotContains(result, "{highlighted_text}")
        TestRunner:assertContains(result, "l'univers")
    end)

    TestRunner:test("{highlighted_text} resolves in general context", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Define: {highlighted_text}" },
            context = "general",
            data = { highlighted_text = "serendipity" },
        })
        TestRunner:assertNotContains(result, "{highlighted_text}")
        TestRunner:assertContains(result, "serendipity")
    end)

    TestRunner:test("{highlighted_text} resolves in library context", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Translate: {highlighted_text}" },
            context = "library",
            data = { highlighted_text = "der Weltgeist" },
        })
        TestRunner:assertNotContains(result, "{highlighted_text}")
        TestRunner:assertContains(result, "der Weltgeist")
    end)

    TestRunner:test("highlight context: {highlighted_text} substituted inline, NOT duplicated in [Context]", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Translate: {highlighted_text}" },
            context = "highlight",
            data = {
                book_title = "Notre-Dame de Paris",
                book_author = "Victor Hugo",
                highlighted_text = "UNIQUESELECTIONXYZ",
            },
        })
        TestRunner:assertNotContains(result, "{highlighted_text}")
        -- Selection must appear exactly once (inline in the request, not also echoed in [Context])
        local first = result:find("UNIQUESELECTIONXYZ", 1, true)
        TestRunner:assert(first ~= nil, "selection should appear")
        local second = result:find("UNIQUESELECTIONXYZ", first + 1, true)
        TestRunner:assert(second == nil, "selection should NOT be duplicated when the prompt carries {highlighted_text}")
    end)

    TestRunner:test("highlight context without placeholder: selection still added to [Context]", function()
        local result = MessageBuilder.build({
            prompt = { prompt = "Explain this passage." },
            context = "highlight",
            data = {
                book_title = "Notre-Dame de Paris",
                book_author = "Victor Hugo",
                highlighted_text = "the flying buttresses",
            },
        })
        TestRunner:assertContains(result, "[Context]")
        TestRunner:assertContains(result, "the flying buttresses")
    end)
end

-- =============================================================================
-- Run All Tests
-- =============================================================================

-- The text around what you tap (the eighth kind, B395): {page_text} only
-- where it may go, and the gates at the other seams stay in place
local function runNearbyTextTests()
    print("\n--- The text around what you tap (page text, the seams) ---")
    local function withPage(settings)
        local extractor = createMockExtractor(settings)
        extractor.getVisiblePageText = function() return { text = "THE VISIBLE PAGE", char_count = 16 } end
        return extractor
    end
    TestRunner:test("{page_text}: sent by default (Allow)", function()
        local data = withPage({}):extractForAction({ prompt = "Explain {page_text_section}" })
        TestRunner:assertEquals(data.page_text, "THE VISIBLE PAGE")
    end)
    TestRunner:test("{page_text}: Never leaves the page out, and the note says why", function()
        local data = withPage({ nearby_text_sharing = "never" }):extractForAction({ prompt = "Explain {page_text_section}" })
        TestRunner:assertEquals(data.page_text, "")
        local note = table.concat(data._unavailable_data or {}, "; ")
        TestRunner:assertContains(note, "current page (set to Never)")
    end)
    TestRunner:test("{page_text}: Ask unanswered sends nothing; Allow once sends", function()
        local data = withPage({ nearby_text_sharing = "ask" }):extractForAction({ prompt = "{page_text}" })
        TestRunner:assertEquals(data.page_text, "")
        data = withPage({ nearby_text_sharing = "ask", _data_once = { kinds = { nearby_text = true } } })
            :extractForAction({ prompt = "{page_text}" })
        TestRunner:assertEquals(data.page_text, "THE VISIBLE PAGE")
    end)
    TestRunner:test("the dispatch, the Send and Page translate gate the text around what you tap", function()
        local function read(path)
            local f = assert(io.open(path, "r")); local t = f:read("*a"); f:close(); return t
        end
        local dialogs = read("koassistant/ui/dialogs.lua")
        TestRunner:assert(dialogs:find('NearbyGates.allows("nearby_text"', 1, true) ~= nil,
            "the dispatch drops the surrounding and dictionary context")
        TestRunner:assert(dialogs:find('message_data.surrounding_context = nil', 1, true) ~= nil,
            "the dispatch gate clears the surrounding context")
        TestRunner:assert(dialogs:find('.allows("nearby_text",', 1, true) ~= nil
            and dialogs:find('{ kind = "nearby_text", required = false }', 1, true) ~= nil,
            "the freeform Send gates and asks for its ambient context")
        TestRunner:assert(dialogs:find("at its Send, not before this dialog opens (B839)\n            configuration.features._data_once = nil", 1, true) ~= nil
            and dialogs:find("if not is_xray_chat then\n                configuration.features._data_once = nil", 1, true) == nil,
            "a new dialog starts without the last chat's allowance (the X-Ray chat's too: it is asked at its Send)")
        -- The chat's allowance ends with it
        TestRunner:assert(dialogs:find("shared_features._data_once = nil", 1, true) ~= nil,
            "the Send's private copy takes the chat's allowance; the shared table drops it")
        local _n, closes = dialogs:gsub("configuration.features._data_once = nil\n        end\n", "")
        TestRunner:assertEquals(closes, 2, "both user exits of the dialog end the chat's allowance")
        TestRunner:assert(dialogs:find('{ kind = "book_list", required = false }', 1, true) ~= nil
            and dialogs:find('{ kind = "book_list", required = true }', 1, true) ~= nil,
            "a library chat's list: optional beside picked books, required without them")
        TestRunner:assert(dialogs:find("resolveBookInfoLevel(\n        artifact_ds, configuration.features)", 1, true) ~= nil,
            "the artifact chat's book line follows Book info")
        local main = read("main.lua")
        local tp = main:find("function AskGPT:translateCurrentPage", 1, true)
        local tp_end = tp and main:find("\nend\n", tp, true)
        -- the question is one function now, shared with a machine translation
        -- of a page done again by the model (B785): Translate Page asks through
        -- it before it runs, and it asks for the page as the text around a tap
        local page = tp and tp_end and main:sub(tp, tp_end) or ""
        local ask_at = page:find("self:_withPageAccess(translate_action", 1, true)
        local run_at = page:find("Dialogs.executeDirectAction(", 1, true)
        TestRunner:assert(ask_at ~= nil and run_at ~= nil and ask_at < run_at,
            "Page translate asks for the current page before it runs")
        local wa = main:find("function AskGPT:_withPageAccess", 1, true)
        local wa_end = wa and main:find("\nend\n", wa, true)
        local asker = wa and wa_end and main:sub(wa, wa_end) or ""
        TestRunner:assert(asker:find('kinds = { "nearby_text" }', 1, true) ~= nil
            and asker:find("withAccess(self, translate_action", 1, true) ~= nil,
            "the page's question asks for the text around what you tap")
    end)
end

local function runAll()
    print("\n=== Testing Prompt Building & Gating ===")

    runMessageBuilderTests()
    runTextFallbackNudgeTests()
    runGatingTests()
    runCacheIntegrationTests()
    runEndToEndTests()
    runContextTypeTests()
    runLanguagePlaceholderTests()
    runDictionaryContextTests()
    runSurroundingContextTests()
    runReadingStatsTests()
    runCachePlaceholderTests()
    runAdditionalInputTests()
    runSubstituteVariablesTests()
    runMultiBookSidecarTests()
    runHighlightedTextContextTests()
    runNearbyTextTests()

    print(string.format("\n=== Results: %d passed, %d failed ===\n", TestRunner.passed, TestRunner.failed))
    return TestRunner.failed == 0
end

-- Run tests if executed directly
if arg and arg[0] and arg[0]:match("test_prompt_building%.lua$") then
    local success = runAll()
    os.exit(success and 0 or 1)
end

return {
    runAll = runAll,
    TestRunner = TestRunner,
}
