--[[
Unit Tests for koassistant/prompts/action_service.lua

Tests pure functions: copyAction, getApiParams, migrateCustomActionsOpenBookFlags,
generateUniqueDuplicateName, createDuplicateAction.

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
    return plugin_dir
end
local PLUGIN_DIR_FOR_SCHEMA = setupPaths()

require("mock_koreader")

local ActionService = require("koassistant.prompts.action_service")
local Actions = require("koassistant.prompts.actions")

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

function TestRunner:assertEqual(actual, expected, message)
    if actual ~= expected then
        error(string.format("%s: expected '%s', got '%s'",
            message or "Values not equal",
            tostring(expected),
            tostring(actual)), 2)
    end
end

function TestRunner:assertContains(str, substring, message)
    if not str or not str:find(substring, 1, true) then
        error(string.format("%s: '%s' not found",
            message or "Substring not found",
            substring), 2)
    end
end

function TestRunner:assertNotNil(value, message)
    if value == nil then
        error(string.format("%s: expected non-nil", message or "Assertion failed"), 2)
    end
end

function TestRunner:assertNil(value, message)
    if value ~= nil then
        error(string.format("%s: expected nil, got '%s'", message or "Assertion failed", tostring(value)), 2)
    end
end

function TestRunner:assertTrue(value, message)
    if not value then
        error(string.format("%s: expected true", message or "Assertion failed"), 2)
    end
end

function TestRunner:assertType(value, expected_type, message)
    if type(value) ~= expected_type then
        error(string.format("%s: expected type '%s', got '%s'",
            message or "Type mismatch", expected_type, type(value)), 2)
    end
end

-- Helper: create a mock settings object
local function createMockSettings(data)
    return {
        readSetting = function(_self, key) return data[key] end,
        saveSetting = function(_self, key, value) data[key] = value end,
        flush = function() end,
    }
end

-- Helper: create an ActionService with mock settings and initialized modules
local function createService(settings_data)
    settings_data = settings_data or {}
    local settings = createMockSettings(settings_data)
    local service = ActionService:new(settings)
    service.Actions = Actions
    -- Load Templates module
    local ok, Templates = pcall(require, "koassistant.prompts.templates")
    if ok then service.Templates = Templates end
    return service
end

-- =============================================================================
-- copyAction() Tests
-- =============================================================================

local function runCopyActionTests()
    print("\n--- copyAction() ---")

    TestRunner:test("shallow copies primitive fields", function()
        local service = createService()
        local original = { id = "test", text = "Test", temperature = 0.5 }
        local copy = service:copyAction(original)
        TestRunner:assertEqual(copy.id, "test")
        TestRunner:assertEqual(copy.text, "Test")
        TestRunner:assertEqual(copy.temperature, 0.5)
    end)

    TestRunner:test("nested tables are copied (not shared ref)", function()
        local service = createService()
        local original = {
            id = "test",
            api_params = { temperature = 0.5, max_tokens = 1024 },
        }
        local copy = service:copyAction(original)
        -- Modify copy's nested table
        copy.api_params.temperature = 0.9
        -- Original should be unmodified
        TestRunner:assertEqual(original.api_params.temperature, 0.5, "original unmodified")
        TestRunner:assertEqual(copy.api_params.temperature, 0.9, "copy modified")
    end)

    TestRunner:test("original unmodified after copy changes", function()
        local service = createService()
        local original = { id = "test", text = "Original" }
        local copy = service:copyAction(original)
        copy.text = "Modified"
        TestRunner:assertEqual(original.text, "Original")
    end)

    TestRunner:test("copies reasoning_config table", function()
        local service = createService()
        local original = {
            id = "test",
            reasoning_config = {
                anthropic = { enabled = true, budget = 4096 },
            },
        }
        local copy = service:copyAction(original)
        TestRunner:assertNotNil(copy.reasoning_config)
        -- Note: copyAction only does one-level deep copy for tables
        TestRunner:assertNotNil(copy.reasoning_config.anthropic)
    end)
end

-- =============================================================================
-- getApiParams() Tests
-- =============================================================================

local function runGetApiParamsTests()
    print("\n--- getApiParams() ---")

    TestRunner:test("returns defaults when action has no api_params", function()
        local service = createService()
        local defaults = { temperature = 0.7, max_tokens = 1024 }
        local result = service:getApiParams({}, defaults)
        TestRunner:assertEqual(result.temperature, 0.7)
        TestRunner:assertEqual(result.max_tokens, 1024)
    end)

    TestRunner:test("action api_params override defaults", function()
        local service = createService()
        local defaults = { temperature = 0.7, max_tokens = 1024 }
        local action = { api_params = { temperature = 0.3 } }
        local result = service:getApiParams(action, defaults)
        TestRunner:assertEqual(result.temperature, 0.3)
        TestRunner:assertEqual(result.max_tokens, 1024)
    end)

    TestRunner:test("handles nil defaults", function()
        local service = createService()
        local action = { api_params = { temperature = 0.5 } }
        local result = service:getApiParams(action, nil)
        TestRunner:assertEqual(result.temperature, 0.5)
    end)

    TestRunner:test("handles nil action", function()
        local service = createService()
        local result = service:getApiParams(nil, { temperature = 0.7 })
        TestRunner:assertEqual(result.temperature, 0.7)
    end)

    TestRunner:test("handles action without api_params field", function()
        local service = createService()
        local result = service:getApiParams({ id = "test" }, { temperature = 0.7 })
        TestRunner:assertEqual(result.temperature, 0.7)
    end)
end

-- =============================================================================
-- migrateCustomActionsOpenBookFlags() Tests
-- =============================================================================

local function runMigrationTests()
    print("\n--- migrateCustomActionsOpenBookFlags() ---")

    TestRunner:test("infers safe flags from prompt text", function()
        local data = {
            custom_actions = {
                {
                    prompt = "At {reading_progress}, what's happening?",
                    context = "book",
                    text = "Progress check",
                },
            },
        }
        local service = createService(data)
        local migrated = service:migrateCustomActionsOpenBookFlags()
        TestRunner:assertEqual(migrated, true, "should migrate")
        TestRunner:assertEqual(data.custom_actions[1].use_reading_progress, true)
    end)

    TestRunner:test("does NOT infer double-gated flags (use_book_text)", function()
        local data = {
            custom_actions = {
                {
                    prompt = "Analyze {book_text_section}",
                    context = "book",
                    text = "Analyze",
                },
            },
        }
        local service = createService(data)
        service:migrateCustomActionsOpenBookFlags()
        -- use_book_text is double-gated, should NOT be auto-inferred
        TestRunner:assertNil(data.custom_actions[1].use_book_text, "should not infer use_book_text")
    end)

    TestRunner:test("does NOT infer double-gated flags (use_annotations)", function()
        local data = {
            custom_actions = {
                {
                    prompt = "Review {annotations_section}",
                    context = "book",
                    text = "Review",
                },
            },
        }
        local service = createService(data)
        service:migrateCustomActionsOpenBookFlags()
        TestRunner:assertNil(data.custom_actions[1].use_annotations, "should not infer use_annotations")
    end)

    TestRunner:test("does NOT infer double-gated flags (use_notebook)", function()
        local data = {
            custom_actions = {
                {
                    prompt = "Check {notebook_section}",
                    context = "book",
                    text = "Check notes",
                },
            },
        }
        local service = createService(data)
        service:migrateCustomActionsOpenBookFlags()
        TestRunner:assertNil(data.custom_actions[1].use_notebook, "should not infer use_notebook")
    end)

    TestRunner:test("skips actions that already have flags", function()
        local data = {
            custom_actions = {
                {
                    prompt = "At {reading_progress}, recap",
                    context = "book",
                    text = "Recap",
                    use_reading_progress = true,  -- Already has flag
                },
            },
        }
        local service = createService(data)
        local migrated = service:migrateCustomActionsOpenBookFlags()
        TestRunner:assertEqual(migrated, false, "should not migrate (already has flags)")
    end)

    TestRunner:test("returns false when no custom actions", function()
        local service = createService({})
        local migrated = service:migrateCustomActionsOpenBookFlags()
        TestRunner:assertEqual(migrated, false)
    end)

    TestRunner:test("infers use_reading_stats from {chapter_title}", function()
        local data = {
            custom_actions = {
                {
                    prompt = "Current chapter: {chapter_title}",
                    context = "book",
                    text = "Chapter info",
                },
            },
        }
        local service = createService(data)
        service:migrateCustomActionsOpenBookFlags()
        TestRunner:assertEqual(data.custom_actions[1].use_reading_stats, true)
    end)

    TestRunner:test("does NOT infer use_advanced_stats from engagement placeholders (double-gated)", function()
        local data = {
            custom_actions = {
                {
                    prompt = "My deep reads: {deep_reads_section}\nStalled: {stalled_section}",
                    context = "library",
                    text = "Stats action",
                },
            },
        }
        local service = createService(data)
        service:migrateCustomActionsOpenBookFlags()
        -- use_advanced_stats is double-gated, so migration must NOT auto-set it
        TestRunner:assertEqual(data.custom_actions[1].use_advanced_stats, nil)
    end)

    TestRunner:test("saves migrated actions to settings", function()
        local data = {
            custom_actions = {
                {
                    prompt = "At {reading_progress}",
                    context = "book",
                    text = "Progress",
                },
            },
        }
        local service = createService(data)
        service:migrateCustomActionsOpenBookFlags()
        -- saveSetting should have been called (data is mutated in place by mock)
        TestRunner:assertEqual(data.custom_actions[1].use_reading_progress, true)
    end)
end

-- =============================================================================
-- generateUniqueDuplicateName() Tests
-- =============================================================================

local function runDuplicateNameTests()
    print("\n--- generateUniqueDuplicateName() ---")

    TestRunner:test("appends ' Copy' when no collision", function()
        local service = createService({
            disabled_actions = {},
        })
        -- Initialize actions cache with no existing "Test Copy" action
        service.actions_cache = {
            highlight = { { text = "Test", id = "test" } },
            book = {},
            library = {},
            general = {},
        }
        local result = service:generateUniqueDuplicateName("Test")
        TestRunner:assertEqual(result, "Test Copy")
    end)

    TestRunner:test("increments number on collision", function()
        local service = createService({
            disabled_actions = {},
        })
        service.actions_cache = {
            highlight = {
                { text = "Test", id = "test" },
                { text = "Test Copy", id = "test_copy" },
            },
            book = {},
            library = {},
            general = {},
        }
        local result = service:generateUniqueDuplicateName("Test")
        TestRunner:assertEqual(result, "Test Copy (2)")
    end)

    TestRunner:test("finds next available number", function()
        local service = createService({
            disabled_actions = {},
        })
        service.actions_cache = {
            highlight = {
                { text = "Test", id = "test" },
                { text = "Test Copy", id = "test_copy" },
                { text = "Test Copy (2)", id = "test_copy2" },
            },
            book = {},
            library = {},
            general = {},
        }
        local result = service:generateUniqueDuplicateName("Test")
        TestRunner:assertEqual(result, "Test Copy (3)")
    end)
end

-- =============================================================================
-- createDuplicateAction() Tests
-- =============================================================================

local function runCreateDuplicateTests()
    print("\n--- createDuplicateAction() ---")

    TestRunner:test("copies basic fields", function()
        local service = createService({ disabled_actions = {} })
        service.actions_cache = { highlight = {}, book = {}, library = {}, general = {} }
        local action = {
            id = "explain",
            text = "Explain",
            context = "highlight",
            prompt = "Explain this: {highlighted_text}",
            skip_language_instruction = true,
            skip_domain = false,
        }
        local dup = service:createDuplicateAction(action)
        TestRunner:assertContains(dup.text, "Copy", "has Copy in name")
        TestRunner:assertEqual(dup.context, "highlight")
        TestRunner:assertEqual(dup.prompt, "Explain this: {highlighted_text}")
        TestRunner:assertEqual(dup.skip_language_instruction, true)
        TestRunner:assertEqual(dup.skip_domain, false)
    end)

    TestRunner:test("resolves template to prompt", function()
        local service = createService({ disabled_actions = {} })
        service.actions_cache = { highlight = {}, book = {}, library = {}, general = {} }
        local action = {
            id = "explain",
            text = "Explain",
            context = "highlight",
            template = "explain",  -- Should be resolved to prompt text
        }
        local dup = service:createDuplicateAction(action)
        TestRunner:assertNotNil(dup.prompt, "template resolved to prompt")
        TestRunner:assertContains(dup.prompt, "Explain", "resolved template contains Explain")
        TestRunner:assertNil(dup.template, "template field not copied")
    end)

    TestRunner:test("excludes id, source, enabled", function()
        local service = createService({ disabled_actions = {} })
        service.actions_cache = { highlight = {}, book = {}, library = {}, general = {} }
        local action = {
            id = "test",
            text = "Test",
            context = "highlight",
            source = "builtin",
            enabled = true,
            prompt = "test",
        }
        local dup = service:createDuplicateAction(action)
        TestRunner:assertNil(dup.id, "no id")
        TestRunner:assertNil(dup.source, "no source")
        TestRunner:assertNil(dup.enabled, "no enabled")
    end)

    TestRunner:test("copies context extraction flags", function()
        local service = createService({ disabled_actions = {} })
        service.actions_cache = { highlight = {}, book = {}, library = {}, general = {} }
        local action = {
            id = "test",
            text = "Test",
            context = "book",
            prompt = "test",
            use_book_text = true,
            use_highlights = true,
            use_annotations = true,
            use_reading_progress = true,
        }
        local dup = service:createDuplicateAction(action)
        TestRunner:assertEqual(dup.use_book_text, true)
        TestRunner:assertEqual(dup.use_highlights, true)
        TestRunner:assertEqual(dup.use_annotations, true)
        TestRunner:assertEqual(dup.use_reading_progress, true)
    end)

    TestRunner:test("copies temperature and max_tokens where an action keeps them", function()
        local service = createService({ disabled_actions = {} })
        service.actions_cache = { highlight = {}, book = {}, library = {}, general = {} }
        local action = {
            id = "test",
            text = "Test",
            context = "highlight",
            prompt = "test",
            api_params = { temperature = 0.3, max_tokens = 2048 },
        }
        local dup = service:createDuplicateAction(action)
        TestRunner:assertEqual(dup.api_params.temperature, 0.3)
        TestRunner:assertEqual(dup.api_params.max_tokens, 2048)
        TestRunner:assertTrue(dup.api_params ~= action.api_params, "a table of its own")
    end)

    TestRunner:test("copies view mode flags", function()
        local service = createService({ disabled_actions = {} })
        service.actions_cache = { highlight = {}, book = {}, library = {}, general = {} }
        local action = {
            id = "test",
            text = "Test",
            context = "highlight",
            prompt = "test",
            compact_view = true,
            minimal_buttons = true,
        }
        local dup = service:createDuplicateAction(action)
        TestRunner:assertEqual(dup.compact_view, true)
        TestRunner:assertEqual(dup.minimal_buttons, true)
    end)

    TestRunner:test("copies reasoning_config", function()
        local service = createService({ disabled_actions = {} })
        service.actions_cache = { highlight = {}, book = {}, library = {}, general = {} }
        local action = {
            id = "test",
            text = "Test",
            context = "highlight",
            prompt = "test",
            reasoning_config = {
                anthropic = { enabled = true },
            },
        }
        local dup = service:createDuplicateAction(action)
        TestRunner:assertNotNil(dup.reasoning_config)
    end)

    TestRunner:test("copies use_highlights as independent flag", function()
        local service = createService({ disabled_actions = {} })
        service.actions_cache = { highlight = {}, book = {}, library = {}, general = {} }
        local action = {
            id = "test",
            text = "Test",
            context = "highlight",
            prompt = "test",
            use_highlights = true,
        }
        local dup = service:createDuplicateAction(action)
        TestRunner:assertEqual(dup.use_highlights, true, "use_highlights should be its own field")
        TestRunner:assertEqual(dup.use_annotations, nil, "use_highlights should NOT set use_annotations")
    end)

    -- (a long press on its button then says what the copy does, as the built-in's says)
    TestRunner:test("a built-in's copy is described by the built-in's one sentence, an own action's by its own words", function()
        local service = createService({ disabled_actions = {} })
        service.actions_cache = { highlight = {}, book = {}, library = {}, general = {} }
        local explain = Actions.getById("explain")
        TestRunner:assertEqual(service:createDuplicateAction(explain).description, explain.about)
        local own = { id = "mine", text = "Mine", context = "highlight", prompt = "test", description = "What I made it for. And more." }
        TestRunner:assertEqual(service:createDuplicateAction(own).description, own.description)
    end)
end

-- =============================================================================
-- File Browser Actions Tests
-- =============================================================================

local function runFileBrowserTests()
    print("\n--- File Browser Actions ---")

    TestRunner:test("getFileBrowserActions returns defaults when no saved actions", function()
        local service = createService({})
        service.Actions = Actions
        local result = service:getFileBrowserActions()
        TestRunner:assertEqual(type(result), "table")
        -- Count how many book actions have in_file_browser set
        local expected_defaults = 0
        for _id, action in pairs(Actions.book) do
            if action.in_file_browser then expected_defaults = expected_defaults + 1 end
        end
        TestRunner:assertEqual(#result, expected_defaults)
    end)

    TestRunner:test("isInFileBrowser returns false for empty list", function()
        local service = createService({})
        service.Actions = Actions
        local result = service:isInFileBrowser("some_action")
        TestRunner:assertEqual(result, false)
    end)

    TestRunner:test("addToFileBrowser adds action and resolves text", function()
        local data = { disabled_actions = {} }
        local service = createService(data)
        -- Find a real book action that is NOT a default file browser action
        local test_action = nil
        for _id, action in pairs(Actions.book) do
            if action.id and action.text and not action.in_file_browser then
                test_action = action
                break
            end
        end
        if not test_action then error("No non-default book action found for testing") end

        service:addToFileBrowser(test_action.id)
        TestRunner:assertEqual(service:isInFileBrowser(test_action.id), true)
        -- Check stored format includes the added action
        local saved = data.file_browser_actions
        TestRunner:assertNotNil(saved)
        -- Find the added action in saved list
        local found = false
        for _i, item in ipairs(saved) do
            if item.id == test_action.id then
                TestRunner:assertEqual(item.text, test_action.text)
                found = true
                break
            end
        end
        TestRunner:assertEqual(found, true, "added action should be in saved list")
    end)

    TestRunner:test("removeFromFileBrowser removes action and adds to dismissed", function()
        -- Use a real book action so it doesn't get pruned by processFileBrowserList
        local test_action = nil
        for _id, action in pairs(Actions.book) do
            if action.id and action.text then
                test_action = action
                break
            end
        end
        if not test_action then error("No book action found for testing") end
        local data = {
            disabled_actions = {},
            file_browser_actions = {{ id = test_action.id, text = test_action.text }},
        }
        local service = createService(data)
        service:removeFromFileBrowser(test_action.id)
        TestRunner:assertEqual(service:isInFileBrowser(test_action.id), false)
        -- Should be in dismissed list
        local dismissed = data._dismissed_file_browser_actions
        TestRunner:assertNotNil(dismissed)
        TestRunner:assertEqual(#dismissed, 1)
        TestRunner:assertEqual(dismissed[1], test_action.id)
    end)

    TestRunner:test("toggleFileBrowserAction adds then removes", function()
        local data = { disabled_actions = {} }
        local service = createService(data)
        -- Find a real book action that is NOT a default
        local test_action = nil
        for _id, action in pairs(Actions.book) do
            if action.id and action.text and not action.in_file_browser then
                test_action = action
                break
            end
        end
        if not test_action then error("No non-default book action found for testing") end

        -- Toggle on
        local result = service:toggleFileBrowserAction(test_action.id)
        TestRunner:assertEqual(result, true)
        TestRunner:assertEqual(service:isInFileBrowser(test_action.id), true)

        -- Toggle off
        result = service:toggleFileBrowserAction(test_action.id)
        TestRunner:assertEqual(result, false)
        TestRunner:assertEqual(service:isInFileBrowser(test_action.id), false)
    end)

    TestRunner:test("addToFileBrowser is idempotent", function()
        local data = { disabled_actions = {} }
        local service = createService(data)
        local test_action = nil
        for _id, action in pairs(Actions.book) do
            if action.id and action.text and not action.in_file_browser then
                test_action = action
                break
            end
        end
        if not test_action then error("No non-default book action found for testing") end

        local before_count = #service:getFileBrowserActions()
        service:addToFileBrowser(test_action.id)
        service:addToFileBrowser(test_action.id)
        local saved = data.file_browser_actions
        TestRunner:assertEqual(#saved, before_count + 1, "should not duplicate")
    end)

    TestRunner:test("getFileBrowserActions prunes stale IDs", function()
        local data = {
            disabled_actions = {},
            file_browser_actions = {
                { id = "nonexistent_action_xyz", text = "Gone" },
            },
        }
        local service = createService(data)
        local result = service:getFileBrowserActions()
        -- The stale action should be pruned; only valid actions remain
        for _i, item in ipairs(result) do
            if item.id == "nonexistent_action_xyz" then
                error("stale action should have been pruned")
            end
        end
    end)
end

-- =============================================================================
-- Input-context curated default injection (defaults sweep F2, 2026-07-25)
-- =============================================================================

local function runInputInjectionTests()
    print("\n--- Input-context curated injection ---")

    -- Saved highlight list missing a curated default (as if the default was added
    -- after the user's list was saved) — must be injected on read.
    TestRunner:test("curated default added later is injected", function()
        local data = {
            input_highlight_actions = { "translate", "explain", "eli5" },
        }
        local service = createService(data)
        local result = service:getInputActions("highlight")
        local found = false
        for _i, id in ipairs(result) do
            if id == "counterpoint" then found = true end
        end
        TestRunner:assertEqual(found, true, "counterpoint should be injected from default_ids")
    end)

    TestRunner:test("dismissed default is NOT resurrected", function()
        local data = {
            input_highlight_actions = { "translate", "explain", "eli5" },
            _dismissed_input_highlight_actions = { "counterpoint" },
        }
        local service = createService(data)
        local result = service:getInputActions("highlight")
        for _i, id in ipairs(result) do
            if id == "counterpoint" then
                error("dismissed counterpoint must not be re-injected")
            end
        end
    end)

    TestRunner:test("non-default eligible actions are NOT injected into curated lists", function()
        -- quick_define: highlight-eligible, deliberately outside the curated
        -- input defaults (wiki was the fixture until it JOINED default_ids in
        -- the A9 complement reorder 2026-08-17)
        local data = {
            input_highlight_actions = { "translate", "explain", "eli5" },
        }
        local service = createService(data)
        local result = service:getInputActions("highlight")
        for _i, id in ipairs(result) do
            if id == "quick_define" then
                error("quick_define is eligible but not a curated default; must not be injected")
            end
        end
    end)

    TestRunner:test("saved order preserved, injections appended", function()
        local data = {
            input_highlight_actions = { "eli5", "translate" },
        }
        local service = createService(data)
        local result = service:getInputActions("highlight")
        TestRunner:assertEqual(result[1], "eli5", "user order kept")
        TestRunner:assertEqual(result[2], "translate", "user order kept")
    end)

    -- Fresh-install highlight-menu default order (A9 pare-down 2026-08-17;
    -- conditional rows moved to the tail 2026-08-21; the model button first,
    -- 2026-09-29).
    -- buildDefaultFromFlags sorts by the numeric in_highlight_menu values with
    -- no tiebreaker, so a future duplicate/gap in those hand-edited literals
    -- would ship a nondeterministic order silently — this pins the exact set.
    TestRunner:test("fresh highlight-menu defaults: model button first, conditional rows late, Chat/Action last", function()
        local service = createService({})
        local result = service:getHighlightMenuActions()
        -- xray_lookup (requires_xray_cache) is conditional, so it sits near the
        -- end, where a hidden row skews no position but the last ones'.
        local expected = { "model_switch", "translate", "explain", "quick_explain", "simplify",
            "quick_define", "dictionary", "summarize", "xray_lookup", "image_gen", "selection_chat" }
        TestRunner:assertEqual(#result, #expected, "exactly " .. #expected .. " default rows")
        for i, id in ipairs(expected) do
            TestRunner:assertEqual(result[i], id, "row " .. i .. " is " .. id)
        end
    end)
end

-- =============================================================================
-- Run All Tests
-- =============================================================================

local function runFitsInputTests()
    print("\n--- Which input windows an action can stand in (B571) ---")

    TestRunner:test("by the place it works in, what it needs and what the window has; off or on", function()
        local service = createService({ custom_actions = {
            { id = "ui_two", text = "Two", context = "book+general", prompt = "a", enabled = true },
            { id = "ui_off", text = "Off", context = "highlight", prompt = "a {highlighted_text}", enabled = true },
        }, disabled_actions = { ["highlight:ui_off"] = true } })
        local function windows(id)
            local out = {}
            for _i, ctx in ipairs({ "highlight", "xray_chat", "book", "book_filebrowser", "library", "general" }) do
                if service:fitsInput(ctx, service:getAction(nil, id)) then out[#out + 1] = ctx end
            end
            return table.concat(out, " ")
        end
        TestRunner:assertEqual(windows("explain"), "highlight xray_chat")
        TestRunner:assertEqual(windows("ui_off"), "highlight xray_chat", "turned off, it still has its places")
        TestRunner:assertEqual(windows("explain_in_context"), "highlight", "an X-Ray entry has no text to search")
        TestRunner:assertEqual(windows("book_info"), "book book_filebrowser")
        TestRunner:assertEqual(windows("ui_two"), "book book_filebrowser")
        TestRunner:assertEqual(windows("recap"), "book", "what reads the open book is in none without one")
        TestRunner:assertEqual(windows("compare_books"), "library")
        TestRunner:assertEqual(windows("news_update"), "", "the general chat keeps its list another way")
        TestRunner:assertEqual(windows("model_switch"), "", "a button is no action")
        TestRunner:assertEqual(windows("read_as_text"), "", "nor is one of the picture menu alone")
        -- the lists themselves take the same ones, the turned-off ones left out
        for _i, ctx in ipairs({ "highlight", "xray_chat", "book", "book_filebrowser", "library" }) do
            local ids = service:_getEligibleInputActionIds(ctx)
            TestRunner:assertTrue(#ids > 5, ctx .. " takes some")
            for _j, id in ipairs(ids) do
                TestRunner:assertTrue(service:fitsInput(ctx, service:getAction(nil, id)), ctx .. ": " .. id)
                TestRunner:assertTrue(id ~= "ui_off", "one that is off is offered in none")
            end
        end
    end)
end

local function runOrderingAndContextTests()
    print("\n--- Shared sort comparator + input-context map (audit quick wins) ---")

    local cmp = ActionService._membershipFirstComparator("in_x", "pos_x")

    TestRunner:test("members order by position; member precedes non-member", function()
        TestRunner:assertEqual(cmp({ in_x = true, pos_x = 1 }, { in_x = true, pos_x = 2 }), true)
        TestRunner:assertEqual(cmp({ in_x = true, pos_x = 9, action = {} },
            { action = { text = "aaa" } }), true)
        TestRunner:assertEqual(cmp({ action = { text = "aaa" } },
            { in_x = true, pos_x = 9, action = {} }), false)
    end)

    TestRunner:test("non-member fallback is CASE-INSENSITIVE alphabetical (the audit bug)", function()
        -- Case-sensitive compare would put "Beta" first ("B" < "a" in byte order)
        TestRunner:assertEqual(cmp({ action = { text = "alpha" } },
            { action = { text = "Beta" } }), true)
        TestRunner:assertEqual(cmp({ action = { text = "Beta" } },
            { action = { text = "alpha" } }), false)
    end)

    print("\n--- getInputContextForAction ---")
    local MAP_CASES = {
        { { context = "book" }, "book" },
        { { context = "highlight" }, "highlight" },
        -- Deliberate asymmetry: legacy compound 'both' maps to highlight ONLY,
        -- never also book (unlike Constants.expandContext) — a plausible-looking
        -- "symmetry fix" would silently break input-action placement.
        { { context = "both" }, "highlight" },
        { { context = "library" }, "library" },
        { { context = "general" }, nil },
        { nil, nil },
        -- an action of two places: the first of them (it stood in none of the
        -- input windows; the general one has a list of its own)
        { { context = "highlight+general" }, "highlight" },
        { { context = "book+general" }, "book" },
        { { context = "both+general" }, "highlight" },
    }
    TestRunner:test("context map incl. the deliberate both->highlight-only asymmetry", function()
        for _idx, case in ipairs(MAP_CASES) do
            local got = ActionService.getInputContextForAction(case[1])
            TestRunner:assertEqual(got, case[2],
                "case " .. _idx .. " (" .. tostring(case[1] and case[1].context) .. ")")
        end
    end)
end

-- The model button (#86) is the model_switch pseudo-action: the two action
-- editors place it (first when added; first in the highlight menu by default,
-- not in the dictionary popup), and it is no action for an input dialog
-- An action of two places ("book+general") is kept under each of them and names
-- itself by both (B571).
local function runTwoPlacesTests()
    print("\n--- an action of two places ---")

    TestRunner:test("an action is found by the context it names itself, one or two places", function()
        local service = createService({})
        service.actions_cache = { highlight = {}, library = {},
            book = { { id = "ui_1", context = "book+general" }, { id = "ui_2", context = "book" } },
            general = { { id = "ui_1", context = "book+general" }, { id = "ui_3", context = "general" } } }
        TestRunner:assertEqual(service:getAction("book+general", "ui_1"), service.actions_cache.book[1], "by both")
        TestRunner:assertEqual(service:getAction("general", "ui_1"), service.actions_cache.general[1], "by one of them")
        TestRunner:assertEqual(service:getAction("book+general", "ui_3"), service.actions_cache.general[2], "in either place")
        TestRunner:assertNil(service:getAction("highlight", "ui_1"), "never in a place it does not work in")
        TestRunner:assertEqual(service:getAction(nil, "ui_3"), service.actions_cache.general[2], "no context: anywhere")
        TestRunner:assertNil(service:getAction("book+general", "gone"))
    end)

    TestRunner:test("a built-in's edits: read, stored and taken away where loading an action looks for them", function()
        local service = createService({ builtin_action_overrides = { ["highlight:other"] = { domain = "x" } } })
        local stored = function() return service.settings:readSetting("builtin_action_overrides") end
        local both, one = { id = "a", context = "both" }, { id = "b", context = "book" }
        TestRunner:assertNil(service:getBuiltinEdits(both))
        service.actions_cache = { "loaded" }
        service:setBuiltinEdits(both, { temperature = 1 })
        TestRunner:assertNil(service.actions_cache, "the actions are read again")
        TestRunner:assertEqual(stored()["highlight:a"].temperature, 1)
        TestRunner:assertEqual(stored()["book:a"].temperature, 1, "under each of its places")
        TestRunner:assertEqual(service:getBuiltinEdits(both).temperature, 1)
        service:setBuiltinEdits(one, { model_tier = "fast" })
        TestRunner:assertEqual(stored()["book:b"].model_tier, "fast")
        service:setBuiltinEdits(both, nil)
        TestRunner:assertNil(stored()["highlight:a"])
        TestRunner:assertNil(stored()["book:a"])
        TestRunner:assertEqual(stored()["highlight:other"].domain, "x", "nobody else's edits are touched")
    end)
end

local function runModelButtonTests()
    print("\n--- The model button (model_switch) ---")

    TestRunner:test("added to either menu it goes first; an action goes to the end", function()
        local data = {
            highlight_menu_actions = { "translate", "explain" },
            -- removed once, so the default does not bring it back by itself
            _dismissed_highlight_menu_actions = { "model_switch" },
            dictionary_popup_actions = { "dictionary", "quick_define" },
        }
        local service = createService(data)
        -- (reading a saved list also injects the flagged defaults it lacks)
        TestRunner:assertEqual(service:isInHighlightMenu("model_switch"), false, "removed stays out")
        service:addToHighlightMenu("model_switch")
        service:addToHighlightMenu("eli5")
        local hl = service:getHighlightMenuActions()
        TestRunner:assertEqual(hl[1], "model_switch", "highlight menu: first")
        TestRunner:assertEqual(hl[2], "translate", "highlight menu: the rest keep their order")
        TestRunner:assertEqual(hl[#hl - 1] .. " " .. hl[#hl], "eli5 selection_chat", "highlight menu: an action before Chat/Action")
        service:addToDictionaryPopup("model_switch")
        service:addToDictionaryPopup("eli5")
        local dp = service:getDictionaryPopupActions()
        TestRunner:assertEqual(dp[1], "model_switch", "dictionary popup: first")
        TestRunner:assertEqual(dp[2], "dictionary", "dictionary popup: the rest keep their order")
        TestRunner:assertEqual(dp[#dp], "eli5", "dictionary popup: an action last")
    end)

    TestRunner:test("an existing highlight menu gets it first; the dictionary popup does not", function()
        local data = {
            highlight_menu_actions = { "explain", "translate" },
            dictionary_popup_actions = { "dictionary" },
        }
        local service = createService(data)
        local hl = service:getHighlightMenuActions()
        TestRunner:assertEqual(hl[1], "model_switch", "injected first")
        TestRunner:assertEqual(hl[2] .. "," .. hl[3], "explain,translate", "the reader's order kept")
        for _i, id in ipairs(service:getDictionaryPopupActions()) do
            TestRunner:assertEqual(id ~= "model_switch", true, "dictionary popup: not by default")
        end
        for _i, id in ipairs(createService({}):getDictionaryPopupActions()) do
            TestRunner:assertEqual(id ~= "model_switch", true, "fresh dictionary popup: not by default")
        end
    end)

    TestRunner:test("never an input-dialog action, nor offered in its managers", function()
        local service = createService({})
        for _i, ctx in ipairs({ "highlight", "xray_chat" }) do
            for _j, item in ipairs(service:getAllActionsWithInputState(ctx)) do
                TestRunner:assertEqual(item.action.id ~= "model_switch", true, ctx .. " manager list")
            end
        end
        local action = service:getAction("highlight", "model_switch")
        TestRunner:assertNotNil(action, "the pseudo-action resolves")
        TestRunner:assertNil(ActionService.getInputContextForAction(action), "no Input Dialog placement")
    end)
end

-- Select from Page Image (B085) in the highlight menu is the page_select entry of that
-- menu's list (B1037), as the model button is: added, moved and removed there
local function runPageSelectButtonTests()
    print("\n--- Select from Page Image in the highlight menu (page_select) ---")

    local function has(list, id)
        for _i, entry in ipairs(list) do
            if (type(entry) == "table" and entry.action.id or entry) == id then return true end
        end
        return false
    end

    TestRunner:test("not in the menu by itself: neither a new list nor a reader's own gets it", function()
        TestRunner:assertEqual(has(createService({}):getHighlightMenuActions(), "page_select"), false, "as shipped")
        TestRunner:assertEqual(has(createService({ highlight_menu_actions = { "explain", "translate" } })
            :getHighlightMenuActions(), "page_select"), false, "an existing list")
    end)

    TestRunner:test("added it goes to the end, moves like an action, and goes again", function()
        local service = createService({ highlight_menu_actions = { "explain", "translate" },
            -- (whether Generate Image shows asks the image providers: not here)
            _dismissed_highlight_menu_actions = { "image_gen", "selection_chat" } })
        service:addToHighlightMenu("page_select")
        local list = service:getHighlightMenuActions()
        TestRunner:assertEqual(list[#list], "page_select", "last (the model button alone goes first)")
        service:moveHighlightMenuAction("page_select", "up")
        list = service:getHighlightMenuActions()
        TestRunner:assertEqual(list[#list - 1], "page_select", "one place up")
        local drawn = {}
        for _i, action in ipairs(service:getHighlightMenuActionObjects(true, nil)) do drawn[#drawn + 1] = action.id end
        TestRunner:assertEqual(has(drawn, "page_select"), true, "the menu draws it")
        TestRunner:assertEqual(service:toggleHighlightMenuAction("page_select"), false)
        TestRunner:assertEqual(has(service:getHighlightMenuActions(), "page_select"), false, "taken out")
    end)

    TestRunner:test("the highlight menu's list alone offers it", function()
        local service = createService({})
        TestRunner:assertEqual(has(service:getAllHighlightActionsWithMenuState(), "page_select"), true, "the highlight menu's manager")
        TestRunner:assertEqual(has(service:getAllHighlightActionsWithPopupState(), "page_select"), false, "the dictionary popup's")
        TestRunner:assertEqual(has(service:getAllHighlightActionsWithPopupState(), "model_switch"), true, "(which keeps the model button)")
        TestRunner:assertEqual(has(service:getAllHighlightActionsWithSelectionMenuState(), "page_select"), false, "text selected in a window")
        for _i, ctx in ipairs({ "highlight", "xray_chat" }) do
            TestRunner:assertEqual(has(service:getAllActionsWithInputState(ctx), "page_select"), false, "an input window: " .. ctx)
        end
        local button = Actions.getById("page_select")
        TestRunner:assertEqual(ActionService.takesPicture(button), false, "nor the picture's own menu")
    end)
end

-- Chat/Action and Add to Notebook are entries of the highlight menu's list like
-- the others (B1037); until v0.27 each had a switch of its own and stood after it
local function runSelectionButtonsTests()
    print("\n--- Chat/Action and Add to Notebook in the highlight menu's list ---")

    local SHIPPED = "model_switch translate explain quick_explain simplify quick_define dictionary summarize xray_lookup image_gen"
    local function split(text)
        local list = {}
        for id in text:gmatch("%S+") do list[#list + 1] = id end
        return list
    end
    local function menuOf(data) return table.concat(createService(data):getHighlightMenuActions(), " ") end

    TestRunner:test("Chat/Action stands last, in a list as shipped and in a reader's own; Add to Notebook is there to add", function()
        TestRunner:assertEqual(menuOf({}), SHIPPED .. " selection_chat")
        TestRunner:assertEqual(menuOf({ highlight_menu_actions = split("image_gen dictionary model_switch translate explain quick_explain simplify summarize quick_define xray_lookup") }),
            "image_gen dictionary model_switch translate explain quick_explain simplify summarize quick_define xray_lookup selection_chat")
        TestRunner:assertEqual(menuOf({ highlight_menu_actions = split("explain"), _dismissed_highlight_menu_actions = split(SHIPPED .. " selection_chat") }),
            "explain", "taken out it stays out")
    end)

    TestRunner:test("what is added goes before them while they are last, and to the end where the reader moved them", function()
        local function added(list, ids)
            local data = { highlight_menu_actions = split(list), _dismissed_highlight_menu_actions = split(SHIPPED .. " selection_chat") }
            local service = createService(data)
            for id in ids:gmatch("%S+") do service:addToHighlightMenu(id) end
            return table.concat(service:getHighlightMenuActions(), " ")
        end
        TestRunner:assertEqual(added("explain selection_chat", "eli5 page_select"), "explain eli5 page_select selection_chat")
        TestRunner:assertEqual(added("explain selection_chat", "add_to_notebook eli5"), "explain eli5 add_to_notebook selection_chat")
        TestRunner:assertEqual(added("explain add_to_notebook", "selection_chat eli5"), "explain eli5 add_to_notebook selection_chat")
        TestRunner:assertEqual(added("selection_chat explain", "eli5"), "selection_chat explain eli5")
        TestRunner:assertEqual(added("selection_chat explain", "add_to_notebook eli5"), "selection_chat explain eli5 add_to_notebook")
        TestRunner:assertEqual(added("selection_chat", "model_switch quick_switch"), "model_switch quick_switch selection_chat")
    end)

    TestRunner:test("a new default of a later release joins the actions, not the end", function()
        -- (a list shorter than the place its flag names)
        TestRunner:assertEqual(menuOf({ highlight_menu_actions = split("explain selection_chat"),
            _dismissed_highlight_menu_actions = split("model_switch translate quick_explain simplify summarize quick_define dictionary xray_lookup") }),
            "explain image_gen selection_chat")
    end)

    -- What a reader saw before the move: the list, then each button by its switch
    TestRunner:test("the one move of the two switches changes nobody's menu", function()
        local own = "translate explain eli5 model_switch quick_explain simplify summarize quick_define dictionary xray_lookup image_gen"
        local cases = 0
        for _i, list in ipairs({ false, own, "" }) do
            for _c, chat in ipairs({ "unset", true, false }) do
                for _n, notebook in ipairs({ "unset", true, false }) do
                    local features = { something = 1 }
                    if chat ~= "unset" then features.show_koassistant_in_highlight = chat end
                    if notebook ~= "unset" then features.show_notebook_in_highlight = notebook end
                    local data = { features = features }
                    if list then data.highlight_menu_actions = split(list) end
                    if list == "" then data._dismissed_highlight_menu_actions = split(SHIPPED) end
                    local before = split(list or SHIPPED)
                    if notebook == true then before[#before + 1] = "add_to_notebook" end
                    if chat ~= false then before[#before + 1] = "selection_chat" end
                    ActionService.adoptHighlightButtons(createMockSettings(data), features)
                    local what = tostring(list) .. ", chat " .. tostring(chat) .. ", notebook " .. tostring(notebook)
                    TestRunner:assertEqual(menuOf(data), table.concat(before, " "), what)
                    TestRunner:assertEqual(menuOf(data), table.concat(before, " "), what .. ", read again")
                    TestRunner:assertNil(features.show_koassistant_in_highlight, "the old switch is gone")
                    TestRunner:assertNil(features.show_notebook_in_highlight, "and the other one")
                    TestRunner:assertEqual(features.something, 1)
                    cases = cases + 1
                end
            end
        end
        TestRunner:assertEqual(cases, 27)
    end)

    -- The highlight menu's new order (B1199): theirs is kept, and gets Simplify
    TestRunner:test("the one move to the new order: whoever never changed the menu has it, any other keeps theirs", function()
        local BEFORE = "model_switch translate explain quick_explain summarize quick_define dictionary xray_lookup image_gen"
        local NEW = SHIPPED .. " selection_chat"
        local function moved(list, off)
            local data = { highlight_menu_actions = list and split(list), _dismissed_highlight_menu_actions = off and split(off) }
            ActionService.adoptHighlightOrder(createMockSettings(data))
            return menuOf(data), data
        end
        local menu, data = moved(nil)
        TestRunner:assertEqual(menu, NEW)
        TestRunner:assertNil(data.highlight_menu_actions, "no list, none written")
        TestRunner:assertEqual(moved(BEFORE .. " selection_chat"), NEW, "stored as it shipped")
        TestRunner:assertEqual(moved("translate explain summarize quick_define dictionary"), NEW, "stored by an earlier release, which had less")
        -- put in another order, added to, or taken from: theirs, with Simplify in its place
        TestRunner:assertEqual(moved("explain translate model_switch quick_explain summarize quick_define dictionary xray_lookup image_gen selection_chat"),
            "explain translate model_switch quick_explain simplify summarize quick_define dictionary xray_lookup image_gen selection_chat")
        TestRunner:assertEqual(moved("model_switch translate explain eli5 quick_explain summarize quick_define dictionary xray_lookup image_gen selection_chat"),
            "model_switch translate explain eli5 simplify quick_explain summarize quick_define dictionary xray_lookup image_gen selection_chat")
        TestRunner:assertEqual(moved("model_switch translate explain summarize quick_define dictionary xray_lookup image_gen selection_chat", "quick_explain"),
            "model_switch translate explain summarize simplify quick_define dictionary xray_lookup image_gen selection_chat")
        -- (one who has Simplify already, and one who took it out)
        TestRunner:assertEqual(moved("simplify " .. BEFORE .. " selection_chat"), "simplify " .. BEFORE .. " selection_chat")
        TestRunner:assertEqual(moved("explain " .. BEFORE:gsub("explain ", "", 1) .. " selection_chat", "simplify"),
            "explain " .. BEFORE:gsub("explain ", "", 1) .. " selection_chat")
    end)

    -- The Background note no longer stays out with the domain (B1181)
    TestRunner:test("the Background note's one move: an action whose domain or note the reader had changed does what it did", function()
        -- (what a request read until v0.27: the note's own word, else the domain's)
        local function wasOut(note, no_domain)
            if note == true or note == false then return note end
            return no_domain == true
        end
        local NIL, cases = {}, 0
        local function given(v) if v ~= NIL then return v end end
        for _i, n in ipairs({ NIL, true, false, "domain" }) do
            for _j, d in ipairs({ NIL, true, false }) do
                local note, no_domain = given(n), given(d)
                local data = { custom_actions = { { id = "ui_1", text = "Mine", context = "highlight", prompt = "x {highlighted_text}",
                    skip_background = note, skip_domain = no_domain, enabled = true } }, builtin_action_overrides = {} }
                -- one that takes the domain, one that leaves both out, one that sends the note
                -- without a domain now, and the one that did so then
                local ids = { explain = "highlight", fact_check = "highlight", wiki = "highlight", book_reviews = "book" }
                for id, context in pairs(ids) do
                    data.builtin_action_overrides[context .. ":" .. id] = { skip_background = note, skip_domain = no_domain, temperature = 1 }
                end
                ActionService.adoptBackgroundNote(createMockSettings(data))
                local what = tostring(note) .. ", " .. tostring(no_domain)
                TestRunner:assertEqual(data.custom_actions[1].skip_background == true, wasOut(note, no_domain), "their own: " .. what)
                TestRunner:assertEqual(data.custom_actions[1].skip_domain, no_domain, "their own, the domain: " .. what)
                for id, context in pairs(ids) do
                    local shipped = Actions.getById(id)
                    -- (a value the action ships with is never stored)
                    if (note ~= nil or no_domain ~= nil) and no_domain ~= (shipped.skip_domain or false) then
                        local edit = data.builtin_action_overrides[context .. ":" .. id]
                        local then_note = note
                        if note == nil and id == "book_reviews" then then_note = false end
                        local then_domain = no_domain
                        if no_domain == nil then then_domain = shipped.skip_domain end
                        local now = edit.skip_background
                        if now == nil then now = shipped.skip_background end
                        TestRunner:assertEqual(now == true, wasOut(then_note, then_domain), id .. ": " .. what)
                        TestRunner:assertEqual(edit.temperature, 1, id)
                        cases = cases + 1
                    end
                end
            end
        end
        TestRunner:assertTrue(cases > 25, "the cases were tried (" .. cases .. ")")
        -- nothing of theirs: nothing is written, and an emptied record goes
        local data = { builtin_action_overrides = { ["highlight:wiki"] = { skip_background = false }, ["highlight:explain"] = { temperature = 1 } } }
        ActionService.adoptBackgroundNote(createMockSettings(data))
        TestRunner:assertNil(data.builtin_action_overrides["highlight:wiki"], "it sends the note by itself now")
        TestRunner:assertEqual(data.builtin_action_overrides["highlight:explain"].temperature, 1)
        TestRunner:assertNil(data.custom_actions)
        ActionService.adoptBackgroundNote(createMockSettings({}))
    end)

    TestRunner:test("as shipped nothing is written: the list keeps following the plugin's own", function()
        local data = { features = {} }
        ActionService.adoptHighlightButtons(createMockSettings(data), data.features)
        TestRunner:assertNil(data.highlight_menu_actions)
        TestRunner:assertNil(data._dismissed_highlight_menu_actions)
    end)

    TestRunner:test("the highlight menu's list alone offers them; Chat/Action has a place on a picture's menu, through picture_menu.lua", function()
        local service = createService({})
        local function has(list, id)
            for _i, entry in ipairs(list) do if entry.action.id == id then return true end end
            return false
        end
        for _i, id in ipairs({ "selection_chat", "add_to_notebook" }) do
            TestRunner:assertTrue(has(service:getAllHighlightActionsWithMenuState(), id), id .. ": the highlight menu's manager")
            TestRunner:assertEqual(has(service:getAllHighlightActionsWithPopupState(), id), false, id .. ": the dictionary popup's")
            TestRunner:assertEqual(has(service:getAllHighlightActionsWithSelectionMenuState(), id), false, id .. ": text selected in a window")
            for _k, ctx in ipairs({ "highlight", "xray_chat" }) do
                TestRunner:assertEqual(has(service:getAllActionsWithInputState(ctx), id), false, id .. ": an input window, " .. ctx)
            end
            local button = Actions.getById(id)
            TestRunner:assertEqual(ActionService.takesPicture(button), false, id)
            TestRunner:assertNil(ActionService.getInputContextForAction(button), id)
        end
        TestRunner:assertEqual(Actions.getById("selection_chat").text, "Chat/Action")
        TestRunner:assertEqual(Actions.getById("add_to_notebook").text, "Add to Notebook")
    end)

    TestRunner:test("the actions made for a picture of the page are in no list of actions; who is about them asks for them", function()
        local service = createService({})
        local names = {}
        for i, action in ipairs(service:getPictureActions()) do names[i] = action.id end
        TestRunner:assertEqual(table.concat(names, ","), "explain_figure,read_as_text", "by name")
        for _i, action in ipairs(service:getAllActions("highlight", true, true)) do
            TestRunner:assertTrue(not action.picture_only, action.id)
        end
    end)
end

-- Quick Answer on or off from the highlight menu (B1051) is the quick_switch
-- entry of that menu's list: not there as shipped, added beside the model button
local function runQuickSwitchTests()
    print("\n--- The Quick Answer button in the highlight menu (quick_switch) ---")

    local function has(list, id)
        for i, entry in ipairs(list) do
            if (type(entry) == "table" and entry.action.id or entry) == id then return i end
        end
        return false
    end
    local function added(list, gone)
        local dismissed = { "image_gen" }
        for _i, id in ipairs(gone or {}) do dismissed[#dismissed + 1] = id end
        local service = createService({ highlight_menu_actions = list, _dismissed_highlight_menu_actions = dismissed })
        service:addToHighlightMenu("quick_switch")
        return service, service:getHighlightMenuActions()
    end

    TestRunner:test("not in the menu by itself", function()
        TestRunner:assertEqual(has(createService({}):getHighlightMenuActions(), "quick_switch"), false, "as shipped")
        TestRunner:assertEqual(has(createService({ highlight_menu_actions = { "explain", "translate" } })
            :getHighlightMenuActions(), "quick_switch"), false, "an existing list")
    end)

    TestRunner:test("added it stands right after the model button, wherever that is, else first", function()
        local _service, list = added({ "model_switch", "translate", "explain" })
        TestRunner:assertEqual(list[1] .. " " .. list[2], "model_switch quick_switch")
        _service, list = added({ "translate", "model_switch", "explain" })
        TestRunner:assertEqual(has(list, "quick_switch"), has(list, "model_switch") + 1, "the reader's own order")
        local service
        service, list = added({ "translate", "explain" }, { "model_switch" })
        TestRunner:assertEqual(list[1], "quick_switch", "no model button")
        service:addToHighlightMenu("model_switch")
        list = service:getHighlightMenuActions()
        TestRunner:assertEqual(list[1] .. " " .. list[2], "model_switch quick_switch", "one added later goes before it")
        service:moveHighlightMenuAction("quick_switch", "down")
        TestRunner:assertEqual(has(service:getHighlightMenuActions(), "quick_switch"), 3, "it moves like an action")
        TestRunner:assertEqual(service:toggleHighlightMenuAction("quick_switch"), false)
        TestRunner:assertEqual(has(service:getHighlightMenuActions(), "quick_switch"), false, "and goes")
    end)

    TestRunner:test("the highlight menu's list alone offers it: it is no action", function()
        local service = createService({})
        TestRunner:assertTrue(has(service:getAllHighlightActionsWithMenuState(), "quick_switch"), "the highlight menu's manager")
        TestRunner:assertEqual(has(service:getAllHighlightActionsWithPopupState(), "quick_switch"), false, "the dictionary popup's")
        TestRunner:assertEqual(has(service:getAllHighlightActionsWithSelectionMenuState(), "quick_switch"), false, "text selected in a window")
        for _i, ctx in ipairs({ "highlight", "xray_chat" }) do
            TestRunner:assertEqual(has(service:getAllActionsWithInputState(ctx), "quick_switch"), false, "an input window: " .. ctx)
        end
        local button = Actions.getById("quick_switch")
        TestRunner:assertEqual(ActionService.takesPicture(button), false, "nor the picture's own menu")
        TestRunner:assertEqual(button.text, "Quick Answer", "by the name the tile and the settings have")
        -- (why the dictionary popup has none: no button there as shipped takes the preset)
        for _name, action in pairs(Actions.highlight) do
            if action.in_dictionary_popup then
                TestRunner:assertEqual(ActionService.takesQuick(action), false, action.id)
            end
        end
    end)
end

-- =============================================================================
-- custom_actions.lua that fails to load (B607)
-- =============================================================================

local function runCustomActionsFileTests()
    print("\n--- custom_actions.lua that fails to load (B607) ---")
    -- a scratch folder of this test's own, never the plugin's
    local dir = os.tmpname()
    os.remove(dir)
    os.execute(string.format("mkdir -p %q", dir))
    local path = dir .. "/custom_actions.lua"
    local function writeFile(text)
        local f = assert(io.open(path, "w"))
        f:write(text)
        f:close()
    end
    local function serviceOn(data)
        local service = createService(data)
        service.getCustomActionsPath = function() return path end
        return service
    end
    local GOOD = 'return {\n'
        .. '  { text = "Grammar Check", context = "both+general", prompt = "Check: {highlighted_text}" },\n'
        .. '  { text = "Second", context = "general", prompt = "Say hello" },\n'
        .. '}\n'
    local BROKEN = 'return {\n  { text = "Grammar Check", context = "both+general" prompt = "x" },\n}\n'
    local function has(list, id)
        for _idx, v in ipairs(list) do
            if v == id or (type(v) == "table" and v.id == id) then return true end
        end
        return false
    end

    TestRunner:test("a file that loads: its actions load, no error recorded", function()
        writeFile(GOOD)
        local service = serviceOn({})
        TestRunner:assertNotNil(service:getAction("highlight", "config_1"), "config_1 loaded")
        TestRunner:assertNotNil(service:getAction("general", "config_2"), "config_2 loaded")
        TestRunner:assertNil(service:customActionsError(), "no error")
    end)

    -- (the file is the reader's: what it says of the domain decides for the Background note
    -- too, as its documentation has it, unless it says something of the note)
    TestRunner:test("an action of the file that takes no domain takes no Background note, unless it asks for it", function()
        writeFile('return { { text = "A", context = "general", prompt = "x", skip_domain = true },\n'
            .. '{ text = "B", context = "general", prompt = "x", skip_domain = true, skip_background = false },\n'
            .. '{ text = "C", context = "general", prompt = "x" } }\n')
        local service = serviceOn({})
        local function out(id) return service:getAction("general", id).skip_background end
        TestRunner:assertEqual(out("config_1"), true)
        TestRunner:assertTrue(not out("config_2"))
        TestRunner:assertNil(out("config_3"))
        writeFile(GOOD)
    end)

    TestRunner:test("a broken file: the error is recorded, named by the file and line alone", function()
        writeFile(BROKEN)
        local service = serviceOn({})
        local err = service:customActionsError()
        TestRunner:assertNotNil(err, "recorded")
        TestRunner:assertEqual(err.kind, "load")
        TestRunner:assertTrue(err.detail:find("^custom_actions%.lua:2:") ~= nil,
            "the file name and the line, not the folder: " .. tostring(err.detail))
        TestRunner:assertNil(service:getAction("highlight", "config_1"), "nothing of it loaded")
    end)

    TestRunner:test("a file that returns no list: recorded as such", function()
        writeFile('local actions = {}\n')
        TestRunner:assertEqual(serviceOn({}).customActionsError(serviceOn({})).kind, "nolist")
    end)

    TestRunner:test("while the file is broken every list keeps its placements; fixed, they are back", function()
        local data = {
            highlight_menu_actions = { "config_1", "no_such_action" },
            dictionary_popup_actions = { "config_1" },
            general_menu_actions = { "config_2" },
            features = { panels = { { id = "quick_actions", seen = {},
                tiles = { "action:recap", { id = "action:config_1", name = "Grammar Check" } } } } },
            file_browser_actions = { { id = "config_1", text = "Grammar Check" } },
            input_highlight_actions = { "config_1" },
        }
        -- (an action on a panel: its tile is there while the file gives it, and its place is kept)
        local loaded = {}
        for name in pairs(package.loaded) do loaded[name] = true end
        local PanelStore, PanelTiles = require("koassistant.ui.panel_store"), require("koassistant.ui.panel_tiles")
        local function onPanel(service)
            for _idx, entry in ipairs(PanelStore.tiles(data.features, "quick_actions")) do
                if PanelStore.idOf(entry) == "action:config_1" then return PanelTiles.get({ action_service = service }, entry) or "kept" end
            end
        end
        writeFile(BROKEN)
        local service = serviceOn(data)
        TestRunner:assertTrue(has(service:getHighlightMenuActions(), "config_1"), "highlight menu kept")
        TestRunner:assertTrue(not has(service:getHighlightMenuActions(), "no_such_action"), "a stale id still goes")
        TestRunner:assertTrue(has(service:getDictionaryPopupActions(), "config_1"), "dictionary popup kept")
        TestRunner:assertTrue(has(service:getGeneralMenuActions(), "config_2"), "general menu kept")
        TestRunner:assertEqual(onPanel(service), "kept", "Quick Actions keeps it, and shows no tile for it")
        TestRunner:assertTrue(has(service:getFileBrowserActions(), "config_1"), "file browser kept")
        TestRunner:assertTrue(has(service:getInputActions("highlight"), "config_1"), "input list kept")
        TestRunner:assertTrue(has(data.highlight_menu_actions, "config_1"), "the stored list too (the readers save what they return)")
        -- the file fixed: its actions resolve and the placements hold
        writeFile(GOOD)
        service = serviceOn(data)
        TestRunner:assertNil(service:customActionsError())
        TestRunner:assertTrue(has(service:getHighlightMenuActions(), "config_1"), "highlight menu back")
        TestRunner:assertTrue(has(service:getGeneralMenuActions(), "config_2"), "general menu back")
        TestRunner:assertTrue(has(service:getFileBrowserActions(), "config_1"), "file browser back")
        TestRunner:assertNotNil(service:getAction("highlight", "config_1"), "and the action is real again")
        TestRunner:assertEqual(onPanel(service).name, "Grammar Check", "its tile too")
        -- (a tile's words come from the long press's code, which reads the X-Ray card's: none
        -- of it stays loaded for the tests after this one, whose stand-ins of KOReader's
        -- windows are others)
        for name in pairs(package.loaded) do
            if not loaded[name] and tostring(name):find("^koassistant%.") then package.loaded[name] = nil end
        end
    end)

    TestRunner:test("a file that loads with fewer entries still prunes the id that is gone (the file is the truth)", function()
        local data = { highlight_menu_actions = { "config_1", "config_2" } }
        writeFile('return { { text = "Only one", context = "highlight", prompt = "x" } }\n')
        local service = serviceOn(data)
        local list = service:getHighlightMenuActions()
        TestRunner:assertTrue(has(list, "config_1") and not has(list, "config_2"), table.concat(list, ","))
    end)

    TestRunner:test("an action that names itself in the file keeps its menu place when the file is reordered (B576)", function()
        local data = { highlight_menu_actions = { "config_news", "config_2" } }
        writeFile('return {\n'
            .. '  { id = "news", text = "News", context = "highlight", prompt = "n" },\n'
            .. '  { text = "Plain", context = "highlight", prompt = "p" },\n'
            .. '}\n')
        local service = serviceOn(data)
        TestRunner:assertEqual(service:getAction("highlight", "config_news").text, "News")
        TestRunner:assertEqual(service:getAction("highlight", "config_2").text, "Plain")
        -- a new action is written above both
        writeFile('return {\n'
            .. '  { text = "Newcomer", context = "highlight", prompt = "x" },\n'
            .. '  { id = "news", text = "News", context = "highlight", prompt = "n" },\n'
            .. '  { text = "Plain", context = "highlight", prompt = "p" },\n'
            .. '}\n')
        service = serviceOn(data)
        TestRunner:assertEqual(service:getAction("highlight", "config_news").text, "News", "the named one is found where it moved to")
        TestRunner:assertTrue(has(service:getHighlightMenuActions(), "config_news"), "and is still in the menu")
        TestRunner:assertEqual(service:getAction("highlight", "config_3").text, "Plain",
            "an action with no name of its own is its position, as before: Plain is config_3 now")
        TestRunner:assertTrue(not has(service:getHighlightMenuActions(), "config_2"), "and it left the menu with its old id")
    end)

    TestRunner:test("a named file action is kept in the lists while the file is broken, like a numbered one", function()
        local data = { highlight_menu_actions = { "config_news", "config_1" } }
        writeFile(BROKEN)
        local service = serviceOn(data)
        local list = service:getHighlightMenuActions()
        TestRunner:assertTrue(has(list, "config_news") and has(list, "config_1"), table.concat(list, ","))
    end)

    TestRunner:test("a copied built-in's id line changes nothing: the action stays its position", function()
        writeFile('return {\n'
            .. '  { id = "explain", text = "My explain", context = "highlight", prompt = "e" },\n'
            .. '}\n')
        local service = serviceOn({})
        TestRunner:assertEqual(service:getAction("highlight", "config_1").text, "My explain")
        TestRunner:assertNil(service:getAction("highlight", "config_explain"))
        TestRunner:assertTrue(service:getAction("highlight", "explain").text ~= "My explain", "the built-in is itself")
    end)

    os.remove(path)
    os.remove(dir)
end

-- =============================================================================
-- Delete takes the action's gesture entries with it (B609)
-- =============================================================================

local function runDeleteGesturesTests()
    print("\n--- Delete takes the action's gesture entries with it (B609) ---")

    TestRunner:test("deleteUserAction drops the gesture-menu keys of that id and returns them", function()
        local data = {
            custom_actions = {
                { text = "First", context = "book", prompt = "a" },
                { text = "Second", context = "general", prompt = "b" },
            },
            features = { gesture_actions = { ["book:ui_1"] = true, ["general:ui_2"] = true, ["book:summarize"] = true } },
        }
        local service = createService(data)
        local removed, dropped = service:deleteUserAction("ui_1")
        TestRunner:assertEqual(removed.text, "First")
        TestRunner:assertEqual(#dropped, 1)
        TestRunner:assertEqual(dropped[1], "book:ui_1")
        TestRunner:assertNil(data.features.gesture_actions["book:ui_1"], "its key is gone")
        TestRunner:assertEqual(data.features.gesture_actions["general:ui_2"], true, "the other entries stay")
        TestRunner:assertEqual(data.features.gesture_actions["book:summarize"], true)
        TestRunner:assertEqual(#data.custom_actions, 1)
        TestRunner:assertEqual(data.custom_actions[1].text, "Second")
        TestRunner:assertEqual(service:getAction("general", "ui_2").text, "Second",
            "and the gesture on the second still runs the second (B576)")
    end)

    TestRunner:test("an action with no gesture entries: nothing dropped; an id nothing has: nothing happens", function()
        local data = {
            custom_actions = { { text = "First", context = "book", prompt = "a" } },
            features = { gesture_actions = { ["book:summarize"] = true } },
        }
        local service = createService(data)
        local removed, dropped = service:deleteUserAction("ui_1")
        TestRunner:assertEqual(removed.text, "First")
        TestRunner:assertEqual(#dropped, 0)
        TestRunner:assertNil((service:deleteUserAction("ui_3")))
        TestRunner:assertNil((service:deleteUserAction(1)), "a place in the list is no id")
    end)
end

-- =============================================================================
-- The reader's own actions keep their ids (B576)
-- =============================================================================

local function runStableIdTests()
    print("\n--- The reader's own actions keep their ids (B576) ---")

    local function three()
        return {
            { text = "First", context = "highlight", prompt = "a" },
            { text = "Second", context = "highlight", prompt = "b" },
            { text = "Third", context = "highlight", prompt = "c" },
        }
    end
    local function has(list, id)
        for _idx, v in ipairs(list or {}) do
            if v == id then return true end
        end
        return false
    end

    TestRunner:test("a list from before ids: each action keeps the id its place gave it, written into its record", function()
        local data = { custom_actions = three() }
        local service = createService(data)
        TestRunner:assertEqual(service:getAction("highlight", "ui_2").text, "Second")
        TestRunner:assertEqual(data.custom_actions[1].id, "ui_1")
        TestRunner:assertEqual(data.custom_actions[2].id, "ui_2")
        TestRunner:assertEqual(data.custom_actions[3].id, "ui_3")
    end)

    TestRunner:test("the report: delete the first of three; the third keeps its menu place and the second its off state", function()
        local data = {
            custom_actions = three(),
            disabled_actions = { ["highlight:ui_2"] = true },
            highlight_menu_actions = { "explain", "ui_3" },
            features = { gesture_actions = {}, highlight_bypass_action = "ui_3" },
        }
        local service = createService(data)
        local removed = service:deleteUserAction("ui_1")
        TestRunner:assertEqual(removed.text, "First")
        TestRunner:assertNil(service:getAction("highlight", "ui_1"), "the deleted id names nothing")
        TestRunner:assertEqual(service:getAction("highlight", "ui_2").text, "Second")
        TestRunner:assertEqual(service:getAction("highlight", "ui_2").enabled, false, "the second is still off")
        TestRunner:assertEqual(service:getAction("highlight", "ui_3").text, "Third", "the third is still ui_3")
        TestRunner:assertEqual(service:getAction("highlight", "ui_3").enabled, true, "and did not inherit the off state")
        TestRunner:assertTrue(service:isInHighlightMenu("ui_3"), "the third is still in the highlight menu")
        TestRunner:assertEqual(ActionService.bypassActionName({ action_service = service }, "highlight", "ui_3"), "Third",
            "a bypass set to the third still names the third")
    end)

    TestRunner:test("the ids hold across a restart (a new service on the same settings)", function()
        local data = { custom_actions = three() }
        createService(data):deleteUserAction("ui_1")
        local again = createService(data)
        TestRunner:assertEqual(again:getAction("highlight", "ui_3").text, "Third")
        TestRunner:assertNil(again:getAction("highlight", "ui_1"))
        TestRunner:assertEqual(#data.custom_actions, 2)
    end)

    TestRunner:test("a new action gets an id no place can give, and it is returned", function()
        local data = { custom_actions = three() }
        local service = createService(data)
        local id = service:addUserAction({ text = "Fourth", context = "highlight", prompt = "d" })
        TestRunner:assertTrue(id:match("^ui_%d+_%d+$") ~= nil, "the time and a random number: " .. tostring(id))
        TestRunner:assertEqual(data.custom_actions[4].id, id)
        TestRunner:assertEqual(service:getAction("highlight", id).text, "Fourth")
        TestRunner:assertEqual(data.custom_actions[1].id, "ui_1", "the ones from before keep theirs")
        local id2 = service:addUserAction({ text = "Fifth", context = "highlight", prompt = "e" })
        TestRunner:assertTrue(id2 ~= id, "two made in the same second differ")
    end)

    TestRunner:test("after a delete a new action never takes the freed place's id", function()
        local data = { custom_actions = three(), highlight_menu_actions = { "ui_3" } }
        local service = createService(data)
        service:deleteUserAction("ui_3")
        local id = service:addUserAction({ text = "New third", context = "highlight", prompt = "n" })
        TestRunner:assertTrue(id ~= "ui_3", "it is the third in the list and still not ui_3")
        TestRunner:assertTrue(not service:isInHighlightMenu(id), "so it is in no menu it was not put in")
        TestRunner:assertTrue(not has(data.highlight_menu_actions, "ui_3"), "and the deleted one left the menu's list")
    end)

    TestRunner:test("the first action of an empty install is added to a list that then has ids", function()
        local data = {}
        local service = createService(data)
        local id = service:addUserAction({ text = "Only", context = "general", prompt = "o" })
        TestRunner:assertEqual(#data.custom_actions, 1)
        TestRunner:assertEqual(service:getAction("general", id).text, "Only")
    end)

    TestRunner:test("Save keeps the id, finds the record by it, and refuses an id nothing has", function()
        local data = { custom_actions = three() }
        local service = createService(data)
        service:deleteUserAction("ui_1")
        TestRunner:assertTrue(service:updateUserAction("ui_3", { text = "Third, renamed", context = "highlight", prompt = "c2" }))
        TestRunner:assertEqual(data.custom_actions[2].text, "Third, renamed", "the record at the second place, found by its id")
        TestRunner:assertEqual(data.custom_actions[2].id, "ui_3", "the id stays")
        TestRunner:assertEqual(data.custom_actions[1].text, "Second", "the other is untouched")
        TestRunner:assertEqual(service:getUserAction("ui_3").prompt, "c2")
        TestRunner:assertEqual(service:updateUserAction("ui_1", { text = "x", context = "highlight", prompt = "x" }), false)
        TestRunner:assertEqual(service:updateUserAction(2, { text = "x", context = "highlight", prompt = "x" }), false,
            "a place in the list is no id")
        TestRunner:assertEqual(#data.custom_actions, 2)
    end)

    TestRunner:test("Delete takes what names the deleted action out of every list, and nothing else", function()
        local data = {
            custom_actions = three(),
            disabled_actions = { ["highlight:ui_1"] = true, ["highlight:ui_2"] = true, ["highlight:explain"] = true },
            highlight_menu_actions = { "ui_1", "explain", "ui_2" },
            dictionary_popup_actions = { "ui_1", "ui_3" },
            input_highlight_actions = { "ui_1", "ui_2" },
            _dismissed_input_highlight_actions = { "ui_1", "eli5" },
            _dismissed_gesture_actions = { "highlight:ui_1", "general:news_update" },
            features = {
                gesture_actions = { ["highlight:ui_1"] = true, ["highlight:ui_2"] = true },
                minimal_popup_actions = { "translate", "ui_1", "ui_2" },
                auto_note_actions = { "ui_1" },
                selection_menu_order = { "ui_2", "ui_1" },
            },
        }
        local service = createService(data)
        local removed, dropped = service:deleteUserAction("ui_1")
        TestRunner:assertEqual(removed.text, "First")
        TestRunner:assertEqual(table.concat(dropped, ","), "highlight:ui_1")
        TestRunner:assertNil(data.disabled_actions["highlight:ui_1"], "its off state")
        TestRunner:assertEqual(data.disabled_actions["highlight:ui_2"], true, "another action's stays")
        TestRunner:assertEqual(data.disabled_actions["highlight:explain"], true, "a built-in's stays")
        TestRunner:assertEqual(table.concat(data.highlight_menu_actions, ","), "explain,ui_2")
        TestRunner:assertEqual(table.concat(data.dictionary_popup_actions, ","), "ui_3")
        TestRunner:assertEqual(table.concat(data.input_highlight_actions, ","), "ui_2")
        TestRunner:assertEqual(table.concat(data._dismissed_input_highlight_actions, ","), "eli5")
        TestRunner:assertEqual(table.concat(data._dismissed_gesture_actions, ","), "general:news_update")
        TestRunner:assertNil(data.features.gesture_actions["highlight:ui_1"])
        TestRunner:assertEqual(data.features.gesture_actions["highlight:ui_2"], true)
        TestRunner:assertEqual(table.concat(data.features.minimal_popup_actions, ","), "translate,ui_2")
        TestRunner:assertEqual(#data.features.auto_note_actions, 0, "the list stays a list (empty is not the default)")
        TestRunner:assertEqual(table.concat(data.features.selection_menu_order, ","), "ui_2")
        TestRunner:assertNil(data.features.anki_export_actions, "a list that was never stored is not made")
    end)

    TestRunner:test("an id that ends like another is not touched (ui_1 against ui_11)", function()
        local list = {}
        for i = 1, 11 do list[i] = { text = "A" .. i, context = "book", prompt = "p" } end
        local data = {
            custom_actions = list,
            disabled_actions = { ["book:ui_1"] = true, ["book:ui_11"] = true },
            features = { gesture_actions = { ["book:ui_1"] = true, ["book:ui_11"] = true } },
        }
        local service = createService(data)
        local _removed, dropped = service:deleteUserAction("ui_1")
        TestRunner:assertEqual(table.concat(dropped, ","), "book:ui_1")
        TestRunner:assertEqual(data.disabled_actions["book:ui_11"], true)
        TestRunner:assertEqual(data.features.gesture_actions["book:ui_11"], true)
        TestRunner:assertEqual(service:getAction("book", "ui_11").text, "A11")
    end)

    TestRunner:test("ensureIds: a record without an id in a list that has ids is a newcomer and takes nobody's", function()
        local list = {
            { text = "Kept", id = "ui_2" },
            { text = "Came later" },
            { text = "Twin", id = "ui_2" },
            { text = "Odd", id = "explain" },
        }
        TestRunner:assertTrue(ActionService.ensureIds(list))
        TestRunner:assertEqual(list[1].id, "ui_2", "the first holder keeps it")
        local seen = {}
        for i = 2, 4 do
            TestRunner:assertTrue(list[i].id:match("^ui_%d+_%d+$") ~= nil, "a new id for record " .. i .. ": " .. tostring(list[i].id))
            TestRunner:assertNil(seen[list[i].id], "each its own")
            seen[list[i].id] = true
        end
        TestRunner:assertEqual(ActionService.ensureIds(list), false, "a second pass changes nothing")
    end)

    TestRunner:test("ensureIds: nothing to do, nothing changed", function()
        TestRunner:assertEqual(ActionService.ensureIds({}), false)
        TestRunner:assertEqual(ActionService.ensureIds(nil), false)
        local list = { { text = "A", id = "ui_1" }, { text = "B", id = "ui_1766400000_123456" } }
        TestRunner:assertEqual(ActionService.ensureIds(list), false)
    end)

    TestRunner:test("a service that changes nothing writes nothing", function()
        local writes = 0
        local data = { custom_actions = { { text = "A", context = "book", prompt = "p", id = "ui_1" } } }
        local service = createService(data)
        local save = service.settings.saveSetting
        service.settings.saveSetting = function(self_, key, value)
            if key == "custom_actions" then writes = writes + 1 end
            return save(self_, key, value)
        end
        service:getAction("book", "ui_1")
        TestRunner:assertEqual(writes, 0, "ids already kept: no write at load")
        data.custom_actions[1].id = nil
        service.actions_cache = nil
        service:getAction("book", "ui_1")
        TestRunner:assertEqual(writes, 1, "a list from before ids: written once")
        service.actions_cache = nil
        service:getAction("book", "ui_1")
        TestRunner:assertEqual(writes, 1, "and never again")
    end)

    TestRunner:test("custom_actions.lua: an action that names itself keeps that id wherever it stands", function()
        local ids = ActionService.fileIds({
            { text = "A" },
            { text = "News", id = "news" },
            { text = "C" },
        })
        TestRunner:assertEqual(table.concat(ids, ","), "config_1,config_news,config_3")
        ids = ActionService.fileIds({
            { text = "News", id = "news" },
            { text = "A" },
            { text = "C" },
        })
        TestRunner:assertEqual(table.concat(ids, ","), "config_news,config_2,config_3", "moved to the top: still config_news")
    end)

    TestRunner:test("custom_actions.lua: an id that is no name, is taken, or is a built-in's is ignored", function()
        local ids = ActionService.fileIds({
            { text = "Digits", id = "7" },
            { text = "Space", id = "my news" },
            { text = "Number", id = 3 },
            { text = "First", id = "mine" },
            { text = "Twin", id = "mine" },
            { text = "Copied", id = "explain" },
            { text = "Long", id = string.rep("a", 41) },
            { text = "Fine", id = "Fine_2" },
        }, function(name) return name == "explain" end)
        TestRunner:assertEqual(table.concat(ids, ","),
            "config_1,config_2,config_3,config_mine,config_5,config_6,config_7,config_Fine_2")
    end)

    TestRunner:test("custom_actions.lua: a place in the file is told from an id that holds", function()
        TestRunner:assertTrue(ActionService.isFilePlace("config_1"))
        TestRunner:assertTrue(ActionService.isFilePlace("config_27"))
        for _i, id in ipairs({ "config_news", "config_Fine_2", "config_a1", "ui_1", "ui_1700000000_123456", "explain", "", "config_" }) do
            TestRunner:assertTrue(not ActionService.isFilePlace(id), id)
        end
        TestRunner:assertTrue(not ActionService.isFilePlace(nil))
        TestRunner:assertTrue(not ActionService.isFilePlace(3))
        -- every id fileIds gives an action without a name of its own is a place,
        -- and no id it gives a named one is
        local ids = ActionService.fileIds({ { text = "A" }, { text = "News", id = "news" }, { text = "N2", id = "n2" } })
        TestRunner:assertTrue(ActionService.isFilePlace(ids[1]))
        TestRunner:assertTrue(not ActionService.isFilePlace(ids[2]))
        TestRunner:assertTrue(not ActionService.isFilePlace(ids[3]))
    end)
end

local function runGestureDismissTests()
    print("\n--- A removed gesture default stays removed (B581) ---")

    TestRunner:test("a default removed from the gesture menu is not injected again; put back, it is", function()
        local data = { features = { gesture_actions = {} } }
        local service = createService(data)
        local map = service:getGestureActions()
        TestRunner:assertEqual(map["general:news_update"], true, "News Update is a default of the gesture menu")
        -- the tick on the action's page: off
        data.features.gesture_actions["general:news_update"] = nil
        service:setGestureDismissed("general:news_update", true)
        TestRunner:assertEqual(data["_dismissed_gesture_actions"][1], "general:news_update", "recorded")
        map = service:getGestureActions()
        TestRunner:assertNil(map["general:news_update"], "not injected again on the next read")
        -- a fresh table (no saved gestures at all) honours it too
        data.features.gesture_actions = nil
        map = service:getGestureActions()
        TestRunner:assertNil(map["general:news_update"], "nor when the defaults are seeded")
        -- on again
        service:setGestureDismissed("general:news_update", false)
        TestRunner:assertEqual(#data["_dismissed_gesture_actions"], 0, "the record is cleared")
        data.features.gesture_actions = {}
        map = service:getGestureActions()
        TestRunner:assertEqual(map["general:news_update"], true, "back as a default")
    end)

    TestRunner:test("the record holds one entry per key", function()
        local data = { features = { gesture_actions = {} } }
        local service = createService(data)
        service:setGestureDismissed("general:news_update", true)
        service:setGestureDismissed("general:news_update", true)
        TestRunner:assertEqual(#data["_dismissed_gesture_actions"], 1)
        service:setGestureDismissed(nil, true)
        TestRunner:assertEqual(#data["_dismissed_gesture_actions"], 1, "nothing for a missing key")
    end)
end

-- What made an action a dictionary action was its window until v0.27; the once-only
-- step gives it its mark, so that nothing of the reader's works differently (B687)
local function runDictionaryActionTests()
    print("\n--- The mark of a dictionary action, for what is there already (B687) ---")

    -- what counted before the step, the reader's edits laid over the shipped action
    local function was(edit, shipped)
        local function flag(name)
            if edit[name] ~= nil then return edit[name] end
            return shipped[name]
        end
        return (flag("compact_view") or flag("dictionary_view")) and true or false
    end

    TestRunner:test("the reader's own actions: one that opens in a dictionary window gets it, any other does not", function()
        local data = { custom_actions = {
            { text = "Small", prompt = "a", compact_view = true, minimal_buttons = true },
            { text = "Large", prompt = "a", dictionary_view = true },
            { text = "Chat", prompt = "a" },
            { text = "Translate", prompt = "a", translate_view = true },
            { text = "Said so", prompt = "a", compact_view = true, dictionary_action = false },
        } }
        ActionService.adoptDictionaryActions(createMockSettings(data))
        local out = {}
        for i, action in ipairs(data.custom_actions) do out[i] = action.text .. "=" .. tostring(action.dictionary_action) end
        TestRunner:assertEqual(table.concat(out, " "), "Small=true Large=true Chat=nil Translate=nil Said so=false")
        local before = data.custom_actions
        ActionService.adoptDictionaryActions(createMockSettings(data))
        TestRunner:assertEqual(data.custom_actions, before, "a second time changes nothing")
    end)

    TestRunner:test("a built-in in a window the reader gave it: a dictionary action where it counted as one, none where it did not", function()
        local ids, windows, tried = { "explain", "quick_define", "dictionary", "dictionary_deep", "eli5" }, {
            { compact_view = true, minimal_buttons = true, dictionary_view = false },
            { dictionary_view = true, compact_view = false },
            { compact_view = false, dictionary_view = false },
            { compact_view = false, dictionary_view = false, translate_view = true },
            { compact_view = false },
            { dictionary_view = true },
        }, 0
        for _i, id in ipairs(ids) do
            local shipped = Actions.getById(id)
            for w, window in ipairs(windows) do
                local edit = { temperature = 0.4 }
                for k, v in pairs(window) do edit[k] = v end
                local data = { builtin_action_overrides = { ["highlight:" .. id] = edit } }
                ActionService.adoptDictionaryActions(createMockSettings(data))
                local now = edit.dictionary_action
                if now == nil then now = shipped.dictionary_action == true end
                TestRunner:assertEqual(now, was(window, shipped), id .. ", window " .. w)
                TestRunner:assertTrue(edit.dictionary_action == nil or edit.dictionary_action ~= (shipped.dictionary_action == true),
                    id .. ", window " .. w .. ": nothing is stored that only repeats what ships")
                -- and the service answers the same
                local action = createService(data):getAction("highlight", id)
                TestRunner:assertEqual(action.dictionary_action == true, was(window, shipped), id .. " from the service")
                tried = tried + 1
            end
        end
        TestRunner:assertEqual(tried, 30)
    end)

    TestRunner:test("an edit that names no window is left alone, and so is an install without any", function()
        local data = { builtin_action_overrides = { ["highlight:quick_define"] = { temperature = 0.2 }, ["highlight:gone"] = { compact_view = true } } }
        ActionService.adoptDictionaryActions(createMockSettings(data))
        TestRunner:assertNil(data.builtin_action_overrides["highlight:quick_define"].dictionary_action)
        TestRunner:assertNil(data.custom_actions, "no list is made where there was none")
        data = {}
        ActionService.adoptDictionaryActions(createMockSettings(data))
        TestRunner:assertNil(next(data), "nothing is written")
    end)

    TestRunner:test("custom_actions.lua is never written: an action of it in a dictionary window counts as one unless it says otherwise", function()
        local path = os.tmpname()
        local f = assert(io.open(path, "w"))
        f:write('return {\n'
            .. '  { text = "Old one", context = "highlight", prompt = "a", compact_view = true },\n'
            .. '  { text = "Says no", context = "highlight", prompt = "a", dictionary_view = true, dictionary_action = false },\n'
            .. '  { text = "Says yes", context = "highlight", prompt = "a", dictionary_action = true },\n'
            .. '  { text = "Plain", context = "highlight", prompt = "a" },\n'
            .. '}\n')
        f:close()
        local service, out = createService({}), {}
        service.getCustomActionsPath = function() return path end
        for i = 1, 4 do out[i] = tostring((service:getAction("highlight", "config_" .. i) or {}).dictionary_action) end
        os.remove(path)
        TestRunner:assertEqual(table.concat(out, " "), "true false true nil")
        -- (an action of the reader's own kept in the settings says it itself after the step)
        local data = { custom_actions = { { text = "Now in a small window", context = "highlight", prompt = "a", id = "ui_1", compact_view = true } } }
        TestRunner:assertNil(createService(data):getAction("highlight", "ui_1").dictionary_action,
            "after the step a window is a window: no tick, no dictionary action")
    end)

    TestRunner:test("on a picture of the page: of a few words only, by the mark and not the window", function()
        local Pictures = require("koassistant.request.pictures")
        local few = Pictures.isFewWords
        local answer = false
        Pictures.isFewWords = function() return answer end
        local explain, small = { id = "explain", context = "highlight", prompt = "a {highlighted_text}" }, nil
        small = { id = "mine", context = "highlight", prompt = "a {highlighted_text}", compact_view = true }
        local word = { id = "word", context = "highlight", prompt = "a {highlighted_text}", dictionary_action = true }
        local ok, err = pcall(function()
            TestRunner:assertEqual(ActionService.takesPicture(explain, {}), true)
            TestRunner:assertEqual(ActionService.takesPicture(small, {}), true, "the small window alone")
            TestRunner:assertEqual(ActionService.takesPicture(word, {}), false, "a whole chart is no word")
            answer = true
            TestRunner:assertEqual(ActionService.takesPicture(word, {}), true, "a few words are")
        end)
        Pictures.isFewWords = few
        if not ok then error(err, 0) end
    end)

    TestRunner:test("what an action does is never read off the window its answer opens in", function()
        -- (what goes along, what is asked for, what is saved, what a note takes, whether it is a chat)
        for _i, file in ipairs({ "request/attachments", "request/message_builder", "request/privacy_gates", "request/run_options",
                "ui/data_access", "ui/action_hold", "ui/window_chat", "ui/kept_source", "chat/highlight_note",
                "chat/chat_history_manager", "chat/background_chat" }) do
            local f = assert(io.open(PLUGIN_DIR_FOR_SCHEMA .. "/koassistant/" .. file .. ".lua", "r"))
            local source = f:read("*a")
            f:close()
            for _w, flag in ipairs({ "compact_view", "dictionary_view" }) do
                TestRunner:assertNil(source:find(flag, 1, true), file .. ".lua reads " .. flag .. " (an action says it by dictionary_action)")
            end
        end
    end)
end

--- An older Save kept a built-in's shipped values as if they were the reader's:
--- the action was marked as changed and followed no later release (B571)
local function runTidyEditsTests()
    print("\n--- What a built-in's old Save kept of its shipped values goes once (B571) ---")

    TestRunner:test("the mark of a changed action goes where nothing was changed, and stays where something was", function()
        local gone = { temperature = 0.3, compact_view = true }
        local data = { builtin_action_overrides = {
            ["highlight:translate"] = { behavior_variant = "translator_direct", reasoning_config = "off", temperature = 0.3 },
            ["highlight:explain"] = { temperature = 0.5, enable_web_search = true },
            ["book:recap"] = {},
            ["highlight:no_more"] = gone,
            ["book:broken"] = "text",
        } }
        local function marked(context, id) return createService(data):getAction(context, id).has_override == true end
        TestRunner:assertTrue(marked("highlight", "translate") and marked("highlight", "explain") and marked("book", "recap"), "before the step")
        ActionService.tidyBuiltinEdits(createMockSettings(data))
        TestRunner:assertEqual(marked("highlight", "translate"), false, "nothing was changed")
        TestRunner:assertEqual(marked("book", "recap"), false, "an empty record says nothing")
        TestRunner:assertTrue(marked("highlight", "explain"))
        local kept = data.builtin_action_overrides
        TestRunner:assertEqual(kept["highlight:explain"].enable_web_search, true, "the reader's own")
        TestRunner:assertNil(kept["highlight:explain"].temperature, "what it ships with")
        TestRunner:assertEqual(kept["highlight:no_more"], gone, "an action that is no more is nobody's to judge")
        TestRunner:assertEqual(kept["book:broken"], "text")
        -- the action reads the same
        local action = createService(data):getAction("highlight", "translate")
        TestRunner:assertEqual(action.behavior_variant .. " " .. action.reasoning_config, "translator_direct off")
    end)

    TestRunner:test("an install that never changed a built-in is not written to", function()
        local data = {}
        ActionService.tidyBuiltinEdits(createMockSettings(data))
        TestRunner:assertNil(next(data))
    end)
end

local function runBypassLabelTests()
    print("\n--- The bypass rows name the reader's own actions (B610) ---")

    TestRunner:test("bypassActionName: a built-in, one of the reader's own, a deleted one", function()
        local data = { custom_actions = { { text = "My lookup", context = "highlight", prompt = "a" } } }
        local service = createService(data)
        local plugin = { action_service = service }
        TestRunner:assertEqual(ActionService.bypassActionName(plugin, "highlight", "ui_1"), "My lookup")
        local builtin = service:getAction("highlight", "quick_define")
        TestRunner:assertEqual(ActionService.bypassActionName(plugin, "highlight", "quick_define"), builtin.text)
        TestRunner:assertNil(ActionService.bypassActionName(plugin, "highlight", "ui_7"), "a deleted one: nil, the row says so")
        TestRunner:assertNil(ActionService.bypassActionName(nil, "highlight", "ui_7"), "no plugin")
        local schema = assert(io.open(PLUGIN_DIR_FOR_SCHEMA .. "/koassistant/ui/settings_schema.lua", "r")):read("*a")
        local _, n = schema:gsub("bypassActionName%(plugin, \"highlight\", action_id%)", "")
        TestRunner:assertEqual(n, 2, "both Bypass Action rows read it")
    end)
end

local function runAll()
    print("\n=== Testing ActionService ===")

    runCopyActionTests()
    runGetApiParamsTests()
    runMigrationTests()
    runDuplicateNameTests()
    runCreateDuplicateTests()
    runFileBrowserTests()
    runInputInjectionTests()
    runFitsInputTests()
    runOrderingAndContextTests()
    runTwoPlacesTests()
    runModelButtonTests()
    runPageSelectButtonTests()
    runSelectionButtonsTests()
    runQuickSwitchTests()
    runCustomActionsFileTests()
    runDeleteGesturesTests()
    runStableIdTests()
    runGestureDismissTests()
    runDictionaryActionTests()
    runTidyEditsTests()
    runBypassLabelTests()

    print(string.format("\n=== Results: %d passed, %d failed ===\n", TestRunner.passed, TestRunner.failed))
    return TestRunner.failed == 0
end

-- Run tests if executed directly
if arg and arg[0] and arg[0]:match("test_action_service%.lua$") then
    local success = runAll()
    os.exit(success and 0 or 1)
end

return {
    runAll = runAll,
    TestRunner = TestRunner,
}
