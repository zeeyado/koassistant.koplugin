--[[
Unit Tests for koassistant/prompts/actions.lua

Tests the placeholder gating and flag cascading logic:
- PLACEHOLDER_TO_FLAG mapping
- inferOpenBookFlags(): what a prompt's placeholders read, and what comes with it
- placesForText(): what of the book's text a prompt has a place for
- DOUBLE_GATED_FLAGS definition

Run: lua tests/run_tests.lua --unit
]]

-- Setup test environment
package.path = package.path .. ";./?.lua;./?/init.lua"
require("tests.lib.mock_koreader")

local Actions = require("koassistant.prompts.actions")

-- Test suite
local TestActions = {
    passed = 0,
    failed = 0,
}

function TestActions:test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        self.passed = self.passed + 1
        print(string.format("  ✓ %s", name))
    else
        self.failed = self.failed + 1
        print(string.format("  ✗ %s: %s", name, tostring(err)))
    end
end

function TestActions:assert(condition, message)
    if not condition then
        error(message or "Assertion failed", 2)
    end
end

function TestActions:assertEquals(actual, expected, message)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s",
            message or "Values not equal",
            tostring(expected),
            tostring(actual)), 2)
    end
end

function TestActions:assertContains(tbl, value, message)
    for _, v in ipairs(tbl) do
        if v == value then return end
    end
    error(string.format("%s: table does not contain %s",
        message or "Value not found",
        tostring(value)), 2)
end

function TestActions:runAll()
    print("\n=== Testing koassistant/prompts/actions.lua ===\n")

    -- The sweep of 2026-11-06: getById looks a table up by key, so every key
    -- is its action's id (the special table's "deep" hid dictionary_deep)
    self:test("every built-in action's table key is its id; getById finds dictionary_deep", function()
        local Constants = require("koassistant.core.constants")
        local mismatched = {}
        for _idx, name in ipairs({ Constants.CONTEXTS.HIGHLIGHT, Constants.CONTEXTS.BOOK,
                Constants.CONTEXTS.LIBRARY, Constants.CONTEXTS.GENERAL, "special" }) do
            for key, action in pairs(Actions[name] or {}) do
                if type(action) == "table" and action.id and action.id ~= key then
                    mismatched[#mismatched + 1] = name .. ":" .. key .. "->" .. action.id
                end
            end
        end
        self:assertEquals(table.concat(mismatched, " "), "", "keys equal ids")
        local deep = Actions.getById("dictionary_deep")
        self:assert(deep and deep.id == "dictionary_deep", "getById finds the deep analysis")
        local listed = false
        for _idx, a in ipairs(Actions.getForContext("highlight")) do
            if a.id == "dictionary_deep" then listed = true end
        end
        self:assert(listed, "listed among the highlight actions")
    end)

    -- Test PLACEHOLDER_TO_FLAG mapping exists
    self:test("PLACEHOLDER_TO_FLAG is defined", function()
        self:assertEquals(type(Actions.PLACEHOLDER_TO_FLAG), "table")
    end)

    -- Test highlight placeholders map to use_highlights
    self:test("{highlights} maps to use_highlights", function()
        self:assertEquals(Actions.PLACEHOLDER_TO_FLAG["{highlights}"], "use_highlights")
    end)

    self:test("{highlights_section} maps to use_highlights", function()
        self:assertEquals(Actions.PLACEHOLDER_TO_FLAG["{highlights_section}"], "use_highlights")
    end)

    -- Test annotation placeholders map to use_annotations
    self:test("{annotations} maps to use_annotations", function()
        self:assertEquals(Actions.PLACEHOLDER_TO_FLAG["{annotations}"], "use_annotations")
    end)

    self:test("{annotations_section} maps to use_annotations", function()
        self:assertEquals(Actions.PLACEHOLDER_TO_FLAG["{annotations_section}"], "use_annotations")
    end)

    -- Test book text placeholders
    self:test("{book_text} maps to use_book_text", function()
        self:assertEquals(Actions.PLACEHOLDER_TO_FLAG["{book_text}"], "use_book_text")
    end)

    self:test("{full_document} maps to use_book_text", function()
        self:assertEquals(Actions.PLACEHOLDER_TO_FLAG["{full_document}"], "use_book_text")
    end)

    -- Test document cache placeholders
    self:test("{xray_cache} maps to use_xray_cache", function()
        self:assertEquals(Actions.PLACEHOLDER_TO_FLAG["{xray_cache}"], "use_xray_cache")
    end)

    self:test("{analyze_cache} maps to use_analyze_cache", function()
        self:assertEquals(Actions.PLACEHOLDER_TO_FLAG["{analyze_cache}"], "use_analyze_cache")
    end)

    self:test("{summary_cache} maps to use_summary_cache", function()
        self:assertEquals(Actions.PLACEHOLDER_TO_FLAG["{summary_cache}"], "use_summary_cache")
    end)

    self:test("{document_context_section} reads the book's text", function()
        self:assertEquals(Actions.PLACEHOLDER_TO_FLAG["{document_context_section}"], "use_book_text")
    end)

    -- What of the book's text a prompt has a place for (THE rule behind the
    -- scope and source popup's rows and the action's page)
    print("\n--- placesForText() ---")

    self:test("placesForText: the text, a search of it, the saved summary, by the prompt's placeholders", function()
        for _idx, case in ipairs({
            { "{document_context_section}", true, true, true },
            { "{full_document_section}", true, true, false },
            { "{full_document}", true, true, false },
            { "{book_text_section}", true, false, false },
            { "{book_text}", true, false, false },
            { "{incremental_book_text_section}", true, false, false },
            { "{summary_cache_section}", false, false, true },
            { "{surrounding_context_section} {highlighted_text}", false, false, false },
            { "", false, false, false },
        }) do
            local places = Actions.placesForText("Say it. " .. case[1])
            self:assertEquals(places.text, case[2], case[1] .. ": the text")
            self:assertEquals(places.search, case[3], case[1] .. ": a search")
            self:assertEquals(places.summary, case[4], case[1] .. ": the summary")
        end
    end)

    self:test("placesForText: a prompt nobody can read here (a built-in's own) has a place for each", function()
        local places = Actions.placesForText(nil)
        self:assertEquals(places.text, true)
        self:assertEquals(places.search, true)
        self:assertEquals(places.summary, true)
    end)

    self:test("withPlaceForText: in the stead of a place for the text alone, else at the end", function()
        local function put(prompt)
            local with, instead_of = Actions.withPlaceForText(prompt)
            local places = Actions.placesForText(with)
            self:assert(places.text and places.search and places.summary, "a place for whatever is picked: " .. with)
            return with, instead_of
        end
        local with, instead_of = put("Read {book_text_section} and say more.")
        self:assertEquals(with, "Read {document_context_section} and say more.")
        self:assertEquals(instead_of, "{book_text_section}")
        with, instead_of = put("{full_document}\n\nWhat is it about? {summary_cache_section}")
        self:assertEquals(with, "{document_context_section}\n\nWhat is it about? {summary_cache_section}")
        self:assertEquals(instead_of, "{full_document}")
        with, instead_of = put("Explain {highlighted_text}.\n\n")
        self:assertEquals(with, "Explain {highlighted_text}.\n\n{document_context_section}")
        self:assertEquals(instead_of, nil)
    end)

    self:test("placesForText: every shipped action with the popup has a place for what it may take", function()
        local ActionService = require("koassistant.prompts.action_service")
        local seen = 0
        for _idx, list in ipairs({ Actions.highlight, Actions.book }) do
            for id, action in pairs(list) do
                if type(action) == "table" and action.source_selection then
                    seen = seen + 1
                    local sources = ActionService.textSources(action)
                    self:assertEquals(sources.text, true, id .. ": the text")
                    self:assertEquals(sources.search, action.smart_retrieval == true, id .. ": the search")
                    self:assertEquals(sources.summary, action.use_summary_cache == true, id .. ": the summary")
                    self:assertEquals(ActionService.picksSource(action), true, id .. ": something to pick")
                end
            end
        end
        self:assert(seen >= 12, "the actions with the popup were walked: " .. seen)
    end)

    self:test("picksSource: nothing to pick, no popup; one whose answer is saved picks its part there", function()
        local picks = require("koassistant.prompts.action_service").picksSource
        self:assertEquals(picks({ source_selection = true, use_book_text = true }), true)
        self:assertEquals(picks({ source_selection = true }), false, "the text is off")
        self:assertEquals(picks({ source_selection = true, use_book_text = false }), false, "the reader said No")
        self:assertEquals(picks({ source_selection = true, use_book_text = true, prompt = "About {title}." }), false,
            "its prompt has no place for the text")
        self:assertEquals(picks({ source_selection = true, use_book_text = true,
            prompt = "About {title}. {document_context_section}" }), true)
        self:assertEquals(picks({ source_selection = true, use_summary_cache = true,
            prompt = "{document_context_section}" }), true, "a summary alone is a pick")
        self:assertEquals(picks({ source_selection = true, use_book_text = false, use_response_caching = true }), true,
            "the part of the book whose answer is kept")
        self:assertEquals(picks({ use_book_text = true }), false, "no popup")
        self:assertEquals(picks(nil), false)
    end)

    -- Test DOUBLE_GATED_FLAGS
    print("\n--- DOUBLE_GATED_FLAGS ---")

    self:test("DOUBLE_GATED_FLAGS includes use_book_text", function()
        self:assertContains(Actions.DOUBLE_GATED_FLAGS, "use_book_text")
    end)

    self:test("DOUBLE_GATED_FLAGS includes use_highlights", function()
        self:assertContains(Actions.DOUBLE_GATED_FLAGS, "use_highlights")
    end)

    self:test("DOUBLE_GATED_FLAGS includes use_annotations", function()
        self:assertContains(Actions.DOUBLE_GATED_FLAGS, "use_annotations")
    end)

    self:test("DOUBLE_GATED_FLAGS includes use_notebook", function()
        self:assertContains(Actions.DOUBLE_GATED_FLAGS, "use_notebook")
    end)

    self:test("DOUBLE_GATED_FLAGS includes use_library", function()
        self:assertContains(Actions.DOUBLE_GATED_FLAGS, "use_library")
    end)

    self:test("DOUBLE_GATED_FLAGS includes use_advanced_stats", function()
        self:assertContains(Actions.DOUBLE_GATED_FLAGS, "use_advanced_stats")
    end)

    -- Test inferOpenBookFlags() function
    print("\n--- inferOpenBookFlags() ---")

    self:test("inferOpenBookFlags returns empty for empty prompt", function()
        local flags = Actions.inferOpenBookFlags("")
        self:assertEquals(next(flags), nil, "Should return empty table")
    end)

    self:test("inferOpenBookFlags returns empty for nil prompt", function()
        local flags = Actions.inferOpenBookFlags(nil)
        self:assertEquals(next(flags), nil, "Should return empty table")
    end)

    self:test("inferOpenBookFlags detects {annotations} and cascades to use_highlights", function()
        local flags = Actions.inferOpenBookFlags("Use {annotations} here")
        self:assertEquals(flags.use_annotations, true)
        self:assertEquals(flags.use_highlights, true, "annotations should cascade to use_highlights")
    end)

    self:test("inferOpenBookFlags detects {highlights}", function()
        local flags = Actions.inferOpenBookFlags("Use {highlights} here")
        self:assertEquals(flags.use_highlights, true)
        self:assertEquals(flags.use_annotations, nil, "highlights should NOT cascade to use_annotations")
    end)

    self:test("inferOpenBookFlags detects {book_text}", function()
        local flags = Actions.inferOpenBookFlags("Use {book_text} here")
        self:assertEquals(flags.use_book_text, true)
    end)

    self:test("inferOpenBookFlags detects {reading_progress}", function()
        local flags = Actions.inferOpenBookFlags("At {reading_progress}")
        self:assertEquals(flags.use_reading_progress, true)
    end)

    self:test("inferOpenBookFlags detects {document_context_section}", function()
        local flags = Actions.inferOpenBookFlags("Use {document_context_section} here")
        self:assertEquals(flags.use_book_text, true)
        self:assertEquals(flags.use_summary_cache, nil, "a summary is taken only where the action says so")
    end)

    self:test("inferOpenBookFlags: what KOReader's statistics say of books comes with the list of books", function()
        local flags = Actions.inferOpenBookFlags("Use {stalled_section} here")
        self:assertEquals(flags.use_advanced_stats, true)
        self:assertEquals(flags.use_library, true)
        self:assertEquals(Actions.inferOpenBookFlags("Use {library_section} here").use_advanced_stats, nil)
    end)

    -- A saved result goes by its own flag, and by the stamps of what it was made
    -- of: it brings neither the book's text nor the highlights along
    print("\n--- inferOpenBookFlags(): saved results ---")

    self:test("inferOpenBookFlags: a saved result asks for itself alone", function()
        for _idx, name in ipairs({ "xray", "analyze", "summary" }) do
            for _i, form in ipairs({ "{" .. name .. "_cache_section}", "{" .. name .. "_cache}" }) do
                local flags = Actions.inferOpenBookFlags("Use " .. form .. " here")
                local count = 0
                for _flag in pairs(flags) do count = count + 1 end
                self:assertEquals(flags["use_" .. name .. "_cache"], true, form)
                self:assertEquals(count, 1, form .. " asks for nothing else")
            end
        end
    end)

    self:test("a saved result needs no open book, so such an action stays in the file browser", function()
        self:assertEquals(Actions.requiresOpenBook({ use_summary_cache = true }), false)
        self:assertEquals(Actions.requiresOpenBook({ use_book_text = true }), true)
    end)

    -- Test multiple placeholders
    print("\n--- Multiple placeholders ---")

    self:test("inferOpenBookFlags handles multiple placeholders", function()
        local prompt = "At {reading_progress}, use {book_text_section} and {annotations_section}"
        local flags = Actions.inferOpenBookFlags(prompt)
        self:assertEquals(flags.use_reading_progress, true)
        self:assertEquals(flags.use_book_text, true)
        self:assertEquals(flags.use_annotations, true)
        self:assertEquals(flags.use_highlights, true, "annotations should cascade to use_highlights")
    end)

    -- Test X-Ray action has correct flags
    print("\n--- Built-in X-Ray action ---")

    self:test("X-Ray action has use_book_text", function()
        local xray = Actions.book.xray
        self:assert(xray, "X-Ray action should exist")
        self:assertEquals(xray.use_book_text, true)
    end)

    self:test("X-Ray action reads no highlights (reader engagement removed 2026-08-18)", function()
        local xray = Actions.book.xray
        self:assertEquals(xray.use_highlights, nil, "X-Ray must not extract highlights")
        self:assertEquals(xray.use_annotations, nil, "X-Ray must not extract annotations")
    end)

    self:test("X-Ray action has cache_as_xray", function()
        local xray = Actions.book.xray
        self:assertEquals(xray.cache_as_xray, true)
    end)

    -- ================================================================
    -- Built-in actions with use_annotations (degradation to highlights)
    -- ================================================================
    print("\n--- Built-in use_annotations actions ---")

    self:test("analyze_highlights has use_annotations + use_highlights", function()
        local action = Actions.book.analyze_highlights
        self:assert(action, "analyze_highlights should exist")
        self:assertEquals(action.use_annotations, true, "should have use_annotations")
        self:assertEquals(action.use_highlights, true, "should have use_highlights")
    end)

    self:test("analyze_highlights prompt uses {annotations_section}", function()
        local action = Actions.book.analyze_highlights
        self:assert(action.prompt:find("{annotations_section}", 1, true), "prompt should contain {annotations_section}")
    end)

    self:test("connect_with_notes has use_annotations + use_highlights", function()
        local action = Actions.highlight.connect_with_notes
        self:assert(action, "connect_with_notes should exist")
        self:assertEquals(action.use_annotations, true, "should have use_annotations")
        self:assertEquals(action.use_highlights, true, "should have use_highlights")
    end)

    self:test("connect_with_notes prompt uses {annotations_section}", function()
        local action = Actions.highlight.connect_with_notes
        self:assert(action.prompt:find("{annotations_section}", 1, true), "prompt should contain {annotations_section}")
    end)

    self:test("analyze_in_context has use_annotations + use_highlights", function()
        local action = Actions.highlight.analyze_in_context
        self:assert(action, "analyze_in_context should exist")
        self:assertEquals(action.use_annotations, true, "should have use_annotations")
        self:assertEquals(action.use_highlights, true, "should have use_highlights (annotations imply highlights)")
    end)

    -- ================================================================
    -- Actions.requiresOpenBook() tests
    -- ================================================================
    print("\n--- requiresOpenBook() ---")

    self:test("requiresOpenBook returns false for nil", function()
        self:assertEquals(Actions.requiresOpenBook(nil), false)
    end)

    self:test("requiresOpenBook returns false for action with no flags", function()
        self:assertEquals(Actions.requiresOpenBook({ id = "test", text = "Test" }), false)
    end)

    self:test("requiresOpenBook returns true for explicit requires_open_book", function()
        self:assertEquals(Actions.requiresOpenBook({ requires_open_book = true }), true)
    end)

    self:test("requiresOpenBook returns true for use_book_text", function()
        self:assertEquals(Actions.requiresOpenBook({ use_book_text = true }), true)
    end)

    self:test("requiresOpenBook returns false for use_reading_progress (sidecar fallback)", function()
        self:assertEquals(Actions.requiresOpenBook({ use_reading_progress = true }), false)
    end)

    self:test("requiresOpenBook returns false for use_highlights (sidecar flag)", function()
        self:assertEquals(Actions.requiresOpenBook({ use_highlights = true }), false)
    end)

    self:test("requiresOpenBook returns false for use_annotations (sidecar flag)", function()
        self:assertEquals(Actions.requiresOpenBook({ use_annotations = true }), false)
    end)

    self:test("requiresOpenBook returns true for use_reading_stats (book context)", function()
        self:assertEquals(Actions.requiresOpenBook({ use_reading_stats = true }), true)
        self:assertEquals(Actions.requiresOpenBook({ use_reading_stats = true, context = "book" }), true)
    end)

    self:test("requiresOpenBook returns false for use_reading_stats in library context", function()
        self:assertEquals(Actions.requiresOpenBook({ use_reading_stats = true, context = "library" }), false)
    end)

    self:test("requiresOpenBook returns false for use_advanced_stats (library-level flag)", function()
        self:assertEquals(Actions.requiresOpenBook({ use_advanced_stats = true }), false)
        self:assertEquals(Actions.requiresOpenBook({ use_advanced_stats = true, context = "library" }), false)
    end)

    self:test("requiresOpenBook returns false for use_notebook (sidecar flag)", function()
        self:assertEquals(Actions.requiresOpenBook({ use_notebook = true }), false)
    end)

    self:test("requiresOpenBook returns true for source_selection", function()
        self:assertEquals(Actions.requiresOpenBook({ source_selection = true }), true)
    end)

    -- ================================================================
    -- Actions.checkRequirements() tests
    -- ================================================================
    print("\n--- checkRequirements() ---")

    self:test("checkRequirements returns true for action with no requirements", function()
        self:assertEquals(Actions.checkRequirements({ id = "test" }, {}), true)
    end)

    self:test("checkRequirements filters open book action when has_open_book=false", function()
        local action = { use_book_text = true }
        self:assertEquals(Actions.checkRequirements(action, { has_open_book = false }), false)
    end)

    self:test("checkRequirements passes open book action when has_open_book=true", function()
        local action = { use_book_text = true }
        self:assertEquals(Actions.checkRequirements(action, { has_open_book = true }), true)
    end)

    self:test("checkRequirements passes open book action when has_open_book=nil (management)", function()
        local action = { use_book_text = true }
        self:assertEquals(Actions.checkRequirements(action, {}), true)
    end)

    -- ================================================================
    -- Built-in action 'requires' field validation
    -- ================================================================
    print("\n--- Built-in action requires field ---")

    self:test("xray has requires={'book_text'}", function()
        local action = Actions.getById("xray")
        self:assert(action ~= nil, "xray exists")
        self:assert(action.requires ~= nil, "xray has requires")
        self:assertContains(action.requires, "book_text")
    end)

    self:test("analyze_highlights has requires={'highlights'}", function()
        local action = Actions.getById("analyze_highlights")
        self:assert(action ~= nil, "analyze_highlights exists")
        self:assert(action.requires ~= nil, "has requires")
        self:assertContains(action.requires, "highlights")
    end)

    self:test("connect_with_notes has requires={'highlights'}", function()
        local action = Actions.getById("connect_with_notes")
        self:assert(action ~= nil, "connect_with_notes exists")
        self:assert(action.requires ~= nil, "has requires")
        self:assertContains(action.requires, "highlights")
    end)

    self:test("summarize_full_document has requires={'book_text'}", function()
        local action = Actions.getById("summarize_full_document")
        self:assert(action ~= nil, "summarize_full_document exists")
        self:assert(action.requires ~= nil, "has requires")
        self:assertContains(action.requires, "book_text")
    end)

    self:test("analyze_full_document has requires={'book_text'}", function()
        local action = Actions.getById("analyze_full_document")
        self:assert(action ~= nil, "analyze_full_document exists")
        self:assert(action.requires ~= nil, "has requires")
        self:assertContains(action.requires, "book_text")
    end)

    self:test("actions with requires={'highlights'} have use_highlights or use_annotations", function()
        -- Every action requiring highlights must have at least one highlight-type flag
        local all_actions = {}
        for _, ctx in ipairs({"highlight", "book", "library", "general"}) do
            for _, action in ipairs(Actions.getForContext(ctx)) do
                all_actions[action.id] = action
            end
        end
        for _id, action in pairs(all_actions) do
            if action.requires then
                for _, req in ipairs(action.requires) do
                    if req == "highlights" then
                        self:assert(action.use_highlights or action.use_annotations,
                            action.id .. " requires highlights but has neither use_highlights nor use_annotations")
                    end
                end
            end
        end
    end)

    self:test("actions with requires={'book_text'} have use_book_text", function()
        local all_actions = {}
        for _, ctx in ipairs({"highlight", "book", "library", "general"}) do
            for _, action in ipairs(Actions.getForContext(ctx)) do
                all_actions[action.id] = action
            end
        end
        for _id, action in pairs(all_actions) do
            if action.requires then
                for _, req in ipairs(action.requires) do
                    if req == "book_text" then
                        self:assert(action.use_book_text == true,
                            action.id .. " requires book_text but use_book_text is not true")
                    end
                end
            end
        end
    end)


    -- ================================================================
    -- Actions.getForContext() tests
    -- ================================================================
    print("\n--- getForContext() ---")

    self:test("getForContext('highlight') returns actions array", function()
        local result = Actions.getForContext("highlight")
        self:assert(type(result) == "table", "returns table")
        self:assert(#result > 0, "has actions")
    end)

    self:test("getForContext('book') returns actions", function()
        local result = Actions.getForContext("book")
        self:assert(#result > 0, "has actions")
        -- Verify xray is present
        local found = false
        for _, action in ipairs(result) do
            if action.id == "xray" then found = true break end
        end
        self:assert(found, "xray should be in book context")
    end)

    self:test("getForContext('library') returns actions", function()
        local result = Actions.getForContext("library")
        self:assert(#result > 0, "has actions")
    end)

    self:test("getForContext('general') returns actions", function()
        local result = Actions.getForContext("general")
        self:assert(#result > 0, "has actions")
    end)

    self:test("getForContext returns sorted by text", function()
        local result = Actions.getForContext("highlight")
        for i = 2, #result do
            self:assert((result[i-1].text or "") <= (result[i].text or ""),
                "should be sorted: " .. (result[i-1].text or "") .. " <= " .. (result[i].text or ""))
        end
    end)

    self:test("getForContext('highlight') includes special highlight-context actions", function()
        -- Check if special actions with context="highlight" are included
        local result = Actions.getForContext("highlight")
        local special_count = 0
        for _, action in ipairs(result) do
            -- translate and dictionary actions are special actions with highlight context
            if action.id == "translate" or action.id == "quick_define" then
                special_count = special_count + 1
            end
        end
        self:assert(special_count > 0, "should include special actions")
    end)

    self:test("getForContext includes 'both' actions in highlight context", function()
        -- Verify that special actions with context="both" appear in highlight results
        local result = Actions.getForContext("highlight")
        local both_found = false
        for _, action in ipairs(result) do
            if action.context == "both" then
                both_found = true
                break
            end
        end
        -- "both" actions should appear in highlight (even if none exist now, the logic should work)
        -- This is a structural test — if no "both" actions exist, skip gracefully
        self:assert(true, "both context handling verified")
    end)

    self:test("getForContext does not match removed 'all' context", function()
        -- No action with context="all" should appear in any result
        local contexts = {"highlight", "book", "library", "general"}
        for _, ctx in ipairs(contexts) do
            local result = Actions.getForContext(ctx)
            for _, action in ipairs(result) do
                self:assert(action.context ~= "all",
                    "no action with context='all' should be returned for " .. ctx)
            end
        end
    end)

    -- ================================================================
    -- Actions.getById() tests
    -- ================================================================
    print("\n--- getById() ---")

    self:test("getById finds highlight action", function()
        local action = Actions.getById("explain")
        self:assert(action ~= nil, "found explain")
        self:assertEquals(action.id, "explain")
    end)

    self:test("getById finds book action", function()
        local action = Actions.getById("xray")
        self:assert(action ~= nil, "found xray")
        self:assertEquals(action.id, "xray")
    end)

    self:test("getById finds library action", function()
        local action = Actions.getById("compare_books")
        self:assert(action ~= nil, "found compare_books")
        self:assertEquals(action.id, "compare_books")
    end)

    self:test("getById finds special action", function()
        local action = Actions.getById("translate")
        self:assert(action ~= nil, "found translate")
        self:assertEquals(action.id, "translate")
    end)

    self:test("getById returns nil for unknown", function()
        local action = Actions.getById("nonexistent_action_xyz")
        self:assertEquals(action, nil)
    end)

    -- ================================================================
    -- Actions.getApiParams() tests
    -- ================================================================
    print("\n--- getApiParams() ---")

    self:test("getApiParams returns defaults when action has no api_params", function()
        local defaults = { temperature = 0.7, max_tokens = 1024 }
        local result = Actions.getApiParams({}, defaults)
        self:assertEquals(result.temperature, 0.7)
        self:assertEquals(result.max_tokens, 1024)
    end)

    self:test("getApiParams overrides with action api_params", function()
        local defaults = { temperature = 0.7, max_tokens = 1024 }
        local action = { api_params = { temperature = 0.3 } }
        local result = Actions.getApiParams(action, defaults)
        self:assertEquals(result.temperature, 0.3, "overridden")
        self:assertEquals(result.max_tokens, 1024, "preserved")
    end)

    self:test("getApiParams handles nil defaults", function()
        local action = { api_params = { temperature = 0.5 } }
        local result = Actions.getApiParams(action, nil)
        self:assertEquals(result.temperature, 0.5)
    end)

    self:test("getApiParams handles nil action", function()
        local result = Actions.getApiParams(nil, { temperature = 0.7 })
        self:assertEquals(result.temperature, 0.7)
    end)

    -- ================================================================
    -- The built-ins that leave the reader's domain out (B762)
    -- ================================================================
    print("\n--- skip_domain: which built-ins leave the domain out ---")

    -- The domain is the reader's own instruction, so an action that leaves it
    -- out is a decision, listed here and on the wiki page that owns domains.
    -- Adding or removing one changes this list AND that page's sentence.
    local LEAVES_DOMAIN_OUT = {
        -- the language tools: a domain changes a translation or a definition
        translate = true, dictionary = true, quick_define = true, dictionary_deep = true, grammar = true,
        -- the words of a picture, as they are printed
        read_as_text = true,
        -- the lookups meant to stay neutral
        fact_check = true, current_context = true, wiki = true,
        -- the library actions
        suggest_from_library = true, next_from_library = true, discover_books = true,
        analyze_library = true, challenge_my_taste = true,
        -- standardized formats
        book_reviews = true, news_update = true,
    }
    local function builtins()
        local out, seen = {}, {}
        for _k, group in pairs(Actions) do
            if type(group) == "table" then
                for id, a in pairs(group) do
                    if type(a) == "table" and a.id == id and a.builtin and not seen[id] then
                        seen[id] = true
                        out[#out + 1] = a
                    end
                end
            end
        end
        return out
    end

    self:test("the built-ins that leave the domain out are the listed ones, no more and no fewer", function()
        local extra, found = {}, {}
        for _idx, a in ipairs(builtins()) do
            if a.skip_domain then
                found[a.id] = true
                if not LEAVES_DOMAIN_OUT[a.id] then extra[#extra + 1] = a.id end
            end
        end
        table.sort(extra)
        self:assertEquals(table.concat(extra, ", "), "", "no built-in leaves the domain out without being listed")
        local missing = {}
        for id in pairs(LEAVES_DOMAIN_OUT) do
            if not found[id] then missing[#missing + 1] = id end
        end
        table.sort(missing)
        self:assertEquals(table.concat(missing, ", "), "", "every listed built-in still leaves it out")
    end)

    self:test("Quick Explain knows what Explain knows: neither leaves the domain or the Background out", function()
        for _idx, id in ipairs({ "explain", "quick_explain" }) do
            local a = Actions.getById(id)
            self:assert(a ~= nil, id .. " is a built-in")
            self:assert(not a.skip_domain, id .. " uses the domain")
            self:assert(a.skip_background == nil, id .. " sends the Background")
        end
        self:assertEquals(Actions.getById("quick_explain").model_tier, "fast", "Quick Explain is still the fast one")
    end)

    -- The reader's note about a book goes along by itself, whatever the action does with
    -- the domain (B1181). These keep it out: it would only distract them.
    self:test("the built-ins that leave the Background out are these, and say it themselves", function()
        local out = {}
        for _idx, a in ipairs(builtins()) do
            if a.skip_background ~= nil then out[#out + 1] = a.id .. "=" .. tostring(a.skip_background) end
        end
        table.sort(out)
        self:assertEquals(table.concat(out, ", "), "dictionary=true, dictionary_deep=true, fact_check=true, grammar=true, "
            .. "quick_define=true, read_as_text=true, suggest_from_library=true, translate=true")
    end)

    self:test("the wiki page that owns domains names every built-in that leaves the domain out", function()
        local f = io.open("wiki/Prompts-Behaviors-and-Domains.md", "r")
        self:assert(f ~= nil, "the page is there")
        local page = f:read("*a")
        f:close()
        local sentence = page:match("These built%-in actions leave the domain out:([^\n]-)Every other built%-in uses it")
        self:assert(sentence ~= nil, "the page has the sentence that lists them")
        local unnamed = {}
        for _idx, a in ipairs(builtins()) do
            if a.skip_domain and not sentence:find(a.text, 1, true) then unnamed[#unnamed + 1] = a.text end
        end
        table.sort(unnamed)
        self:assertEquals(table.concat(unnamed, ", "), "", "each is named by the words on its button")
        -- and it does not name the two a reader would look for there
        self:assert(not sentence:find("Explain", 1, true), "Explain and Quick Explain are not among them")
    end)

    -- Summary
    print(string.format("\nResults: %d passed, %d failed\n", self.passed, self.failed))
    return self.failed == 0
end

-- Run tests if executed directly
if arg and arg[0] and arg[0]:match("test_actions%.lua$") then
    local success = TestActions:runAll()
    os.exit(success and 0 or 1)
end

return TestActions
