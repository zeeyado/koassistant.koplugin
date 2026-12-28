#!/usr/bin/env lua
-- KOAssistant Test Runner
-- Runs unit tests (no API calls) and integration tests (real API calls)
--
-- Usage:
--   lua tests/run_tests.lua              # Run integration tests (providers)
--   lua tests/run_tests.lua --unit       # Run unit tests only (fast, free)
--   lua tests/run_tests.lua --unit --share=<folder>  # One of several runs that share the unit tests
--   lua tests/run_tests.lua --all        # Run all tests
--   lua tests/run_tests.lua anthropic    # Test single provider
--   lua tests/run_tests.lua --verbose    # Show responses
--   lua tests/run_tests.lua openai -v    # Test one provider, verbose
--   lua tests/run_tests.lua groq --full  # Run comprehensive tests for a provider
--   lua tests/run_tests.lua --full       # Run comprehensive tests for all providers
--   lua tests/run_tests.lua --reasoning  # Test reasoning/thinking across providers

-- Detect script location and set up paths
local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")

    -- Get directory containing this script
    local tests_dir = script_path:match("(.+)/[^/]+$") or "."

    -- Go up one level to get plugin directory
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."

    -- Debug path detection
    -- print("Script path:", script_path)
    -- print("Tests dir:", tests_dir)
    -- print("Plugin dir:", plugin_dir)

    -- Set up package path to find our modules
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")

    return plugin_dir, tests_dir
end

local PLUGIN_DIR, TESTS_DIR = setupPaths()

-- Load mocks BEFORE any plugin modules
require("mock_koreader")

-- Now load test configuration
local TestConfig = require("test_config")

-- Parse command line arguments
local function parseArgs()
    local args = {
        provider = nil,
        verbose = false,
        help = false,
        unit = false,
        all = false,
        full = false,
        models = false,
        reasoning = false,
    }

    -- Apply defaults from local config
    args.verbose = TestConfig.isVerboseDefault()

    for i = 1, #arg do
        local a = arg[i]
        if a == "--verbose" or a == "-v" then
            args.verbose = true
        elseif a == "--help" or a == "-h" then
            args.help = true
        elseif a == "--unit" then
            args.unit = true
        elseif a:match("^%-%-share=.") then
            args.share = a:match("^%-%-share=(.+)$")
        elseif a == "--all" then
            args.all = true
        elseif a == "--full" then
            args.full = true
        elseif a == "--models" then
            args.models = true
        elseif a == "--reasoning" then
            args.reasoning = true
        elseif not a:match("^%-") then
            args.provider = a
        end
    end

    return args
end

local function printUsage()
    print([[
KOAssistant Test Runner

Usage: lua tests/run_tests.lua [options] [provider]

Options:
  --unit           Run unit tests only (fast, no API calls)
  --share=<folder> With --unit: one of several runs at once, each taking the next
                   test file nobody has taken (tests/README.md)
  --all            Run both unit and integration tests
  --full           Run comprehensive tests (behaviors, temps, domains, languages)
  --models         Validate ALL models (minimal cost ~1 token per model)
  --reasoning      Test reasoning/thinking parameters across providers
  -v, --verbose    Show API responses
  -h, --help       Show this help

Examples:
  lua tests/run_tests.lua              # Basic connectivity test for all providers
  lua tests/run_tests.lua --unit       # Run unit tests only (fast, free)
  lua tests/run_tests.lua --all        # Run all tests (unit + integration)
  lua tests/run_tests.lua anthropic    # Test only Anthropic (basic)
  lua tests/run_tests.lua groq --full  # Comprehensive tests for Groq
  lua tests/run_tests.lua --full       # Comprehensive tests for all providers
  lua tests/run_tests.lua --models     # Validate all models (detects constraints)
  lua tests/run_tests.lua --models openai  # Validate only OpenAI models
  lua tests/run_tests.lua --reasoning  # Test reasoning for all providers
  lua tests/run_tests.lua --reasoning deepseek  # Test reasoning for one provider
  lua tests/run_tests.lua -v openai    # Test OpenAI with verbose output

Providers:
  anthropic, openai, deepseek, gemini, ollama, groq, mistral,
  xai, openrouter, requesty, qwen, kimi, together, fireworks, sambanova,
  cohere, doubao, zai, perplexity, opencode, opencode_go, a2agent, nanogpt

Configuration:
  Create tests/local_config.lua from tests/local_config.lua.sample
  to customize paths and default settings.

Note: Providers without valid API keys in apikeys.lua will be skipped.
]])
end

-- Discover unit test files
local function discoverUnitTests()
    local tests = {}
    local unit_dir = TESTS_DIR .. "/unit"

    -- Use io.popen to list files (works on Unix-like systems)
    local handle = io.popen('ls "' .. unit_dir .. '"/*.lua 2>/dev/null')
    if handle then
        for file in handle:lines() do
            table.insert(tests, file)
        end
        handle:close()
    end

    return tests
end

-- What the runner itself has loaded, and how it stands, module by module: put back
-- before every file. A stand-in a file leaves in package.loaded or among the globals,
-- a function it replaced inside a shared module (lfs, os, a mock) and the modules it
-- loaded under them go with it, so no file depends on the ones that ran before it.
local function keepState()
    local function copyOf(t)
        local copy = {}
        for k, v in next, t do copy[k] = v end
        return copy
    end
    local kept = { [package.loaded] = copyOf(package.loaded), [package.preload] = copyOf(package.preload) }
    for _name, module in next, package.loaded do
        if type(module) == "table" and not kept[module] then kept[module] = copyOf(module) end
    end
    return function()
        for t, was in next, kept do
            for k in next, t do
                if was[k] == nil then rawset(t, k, nil) end
            end
            for k, v in next, was do
                if not rawequal(rawget(t, k), v) then rawset(t, k, v) end
            end
        end
    end
end

-- Run unit tests. With `share` this is one of several runs at once: that folder holds
-- todo/ with one empty file per test file, named like it, and an empty taken/. A name
-- moved from the one to the other is this run's: the system does that in one step, so
-- no two runs get the same.
local function runUnitTests(share)
    local move = os.rename -- a test may leave a stand-in for it
    print("")
    print(string.rep("=", 70))
    print("  Unit Tests (No API Calls)")
    print(string.rep("=", 70))

    local tests = discoverUnitTests()
    if #tests == 0 then
        print("\n  No unit tests found in tests/unit/")
        return true
    end

    if share and not move(share .. "/todo", share .. "/todo") then
        print("\n    ✗ --share: there is no folder " .. share .. "/todo")
        return false
    end

    local all_passed = true
    local ran = 0

    -- No unit test reads the real keys file (tests/lib/mock_koreader.lua says why);
    -- what runs after the unit tests in this process (--all) reads it again
    local Mocks = require("mock_koreader")
    Mocks.hideRealKeys()

    local putBack = keepState()

    for _, test_file in ipairs(tests) do
        -- Extract test name
        local test_name = test_file:match("([^/]+)%.lua$")
        if share and not move(share .. "/todo/" .. test_name, share .. "/taken/" .. test_name) then
            goto continue
        end
        ran = ran + 1
        print(string.format("\n  Running: %s", test_name))

        -- Fresh random numbers for every file: one that starts them from a fixed
        -- seed (test_cloud_sync) hands its numbers to all after it, and two suites
        -- in the same second then share their folders in /tmp
        math.randomseed()
        putBack()

        -- Load and run the test
        local chunk, err = loadfile(test_file)
        if not chunk then
            print(string.format("    ✗ Failed to load: %s", err))
            all_passed = false
        else
            local ok, result = pcall(chunk)
            if not ok then
                print(string.format("    ✗ Error: %s", tostring(result)))
                all_passed = false
            elseif result == nil then
                -- Harness contract (test-suite audit 2026-08-17): a nil return
                -- used to count as PASSING, silently skipping a whole file's
                -- verdict. Every test file must return a boolean or a
                -- runAll-table.
                print("    ✗ Test file returned nil (must return TestRunner.failed == 0 or a runAll table)")
                all_passed = false
            elseif result == false then
                all_passed = false
            elseif type(result) == "table" and type(result.runAll) == "function" then
                -- Module-pattern test: returned a table with runAll() method
                local run_ok, run_result = pcall(result.runAll, result)
                if not run_ok then
                    print(string.format("    ✗ Error in runAll: %s", tostring(run_result)))
                    all_passed = false
                elseif run_result == false then
                    all_passed = false
                end
            end
        end
        ::continue::
    end

    putBack()
    Mocks.showRealKeys()
    print(string.format("\n  Unit test files run: %d", ran))
    return all_passed
end

local TestHelpers = require("test_helpers")

-- Test a single provider
local function testProvider(provider, api_key, verbose)
    -- Validate API key
    if not TestConfig.isValidApiKey(api_key) then
        return nil, "No valid API key"
    end

    -- Load the handler
    local handler_ok, handler = pcall(require, "koassistant.api." .. provider)
    if not handler_ok then
        return false, "Failed to load handler: " .. tostring(handler)
    end

    -- Patch handler to make synchronous HTTP calls in test environment
    TestHelpers.patchHandlerForSync(handler)

    -- Build test config
    -- Note: max_tokens defaults to 512 in test_config to handle thinking models
    local config = TestConfig.buildConfig(provider, api_key, {
        system_prompt = "You are a test assistant. Respond very briefly.",
        debug = verbose,
    })

    -- Get test messages
    local messages = TestConfig.getTestMessages()

    -- Make the request
    -- Use socket.gettime() for wall-clock time (os.clock() measures CPU time, not I/O wait)
    local socket = require("socket")
    local start_time = socket.gettime()
    local ok, result = pcall(function()
        return handler:query(messages, config)
    end)
    local elapsed = socket.gettime() - start_time

    return TestHelpers.handleQueryResult(ok, result, elapsed)
end

-- Run model validation tests (--models flag)
local function runModelValidation(args)
    -- Load the model validation module
    local ModelValidation = require("integration.test_model_validation")
    ModelValidation:reset()

    return ModelValidation:runAllValidation(args)
end

-- Run comprehensive tests (--full flag)
local function runFullTests(args)
    -- Load the full provider test module
    local FullProviderTests = require("integration.test_full_provider")
    FullProviderTests:reset()

    -- Load API keys
    local apikeys = TestConfig.loadApiKeys()

    -- Print header
    print("")
    print(string.rep("=", 70))
    print("  KOAssistant Comprehensive Provider Tests (--full)")
    print(string.rep("=", 70))

    -- Get providers to test
    local providers = TestConfig.getAllProviders()
    local target = args.provider

    -- If no specific provider, use default from local config if set
    if not target and not args.full then
        -- This shouldn't happen, but just in case
        target = TestConfig.getDefaultProvider()
    end

    local all_passed = true

    -- Test each provider
    for _, provider in ipairs(providers) do
        -- Skip if specific provider requested and this isn't it
        if target and target ~= provider then
            goto continue
        end

        -- Check if provider should be skipped via local config
        if TestConfig.isProviderSkipped(provider) then
            print(string.format("\n  [%s] \27[33m⊘ SKIP\27[0m (disabled in local config)", provider))
            goto continue
        end

        -- Get API key for this provider
        local api_key = apikeys[provider]

        if not TestConfig.isValidApiKey(api_key) then
            print(string.format("\n  [%s] \27[33m⊘ SKIP\27[0m (no API key)", provider))
            goto continue
        end

        -- Run full tests for this provider
        local success = FullProviderTests:runAllTests(provider, api_key, args.verbose)
        if not success then
            all_passed = false
        end

        ::continue::
    end

    -- Print summary
    FullProviderTests:printSummary()

    return all_passed
end

-- Run reasoning tests (--reasoning flag)
local function runReasoningTests(args)
    local ReasoningTests = require("integration.test_reasoning")
    ReasoningTests:reset()

    local apikeys = TestConfig.loadApiKeys()

    print("")
    print(string.rep("=", 70))
    print("  KOAssistant Reasoning Tests (--reasoning)")
    print(string.rep("=", 70))
    print("")

    local all_passed = ReasoningTests:runAllTests(apikeys, args)

    ReasoningTests:printSummary()

    return all_passed
end

-- Run integration tests (provider tests with real API calls)
local function runIntegrationTests(args)
    -- Load API keys
    local apikeys = TestConfig.loadApiKeys()

    -- Print header
    print("")
    print(string.rep("=", 70))
    print("  KOAssistant Provider Tests")
    print(string.rep("=", 70))
    print("")

    -- Get providers to test
    local providers = TestConfig.getAllProviders()
    local target = args.provider

    -- Track results
    local results = {
        passed = {},
        failed = {},
        skipped = {},
    }

    -- Test each provider
    for _, provider in ipairs(providers) do
        -- Skip if specific provider requested and this isn't it
        if target and target ~= provider then
            goto continue
        end

        -- Get API key for this provider
        local api_key = apikeys[provider]

        -- Run test
        io.write(string.format("  %-12s ", provider))
        io.flush()

        local success, response, elapsed = testProvider(provider, api_key, args.verbose)

        if success == nil then
            -- Skipped (no API key)
            print("\27[33m⊘ SKIP\27[0m  (no API key)")
            table.insert(results.skipped, provider)
        elseif success then
            -- Passed
            local time_str = elapsed and TestConfig.formatTime(elapsed) or ""
            print(string.format("\27[32m✓ PASS\27[0m  (%s)", time_str))
            table.insert(results.passed, provider)

            if args.verbose and response then
                -- Show truncated response
                local clean = response:gsub("\n", " "):sub(1, 80)
                print(string.format("           → %s%s", clean, #response > 80 and "..." or ""))
            end
        else
            -- Failed
            print("\27[31m✗ FAIL\27[0m")
            print(string.format("           %s", tostring(response)))
            table.insert(results.failed, { provider = provider, error = response })
        end

        ::continue::
    end

    -- Print summary
    print("")
    print(string.rep("-", 70))
    print(string.format("  Results: \27[32m%d passed\27[0m, \27[31m%d failed\27[0m, \27[33m%d skipped\27[0m",
        #results.passed, #results.failed, #results.skipped))

    if #results.failed > 0 then
        print("")
        print("  Failed providers:")
        for _, f in ipairs(results.failed) do
            print(string.format("    - %s: %s", f.provider, tostring(f.error)))
        end
    end

    print("")

    -- Exit with error code if any failed
    return #results.failed == 0
end

-- Main entry point
local args = parseArgs()

if args.help then
    printUsage()
    os.exit(0)
end

local success = true

-- Run unit tests if --unit or --all
if args.unit or args.all then
    local unit_success = runUnitTests(args.share)
    success = success and unit_success
end

-- Run model validation tests if --models flag is set
if args.models then
    local models_success = runModelValidation(args)
    success = success and models_success
-- Run reasoning tests if --reasoning flag is set
elseif args.reasoning then
    local reasoning_success = runReasoningTests(args)
    success = success and reasoning_success
-- Run full comprehensive tests if --full flag is set
elseif args.full then
    local full_success = runFullTests(args)
    success = success and full_success
-- Run basic integration tests if --all or no specific flag (default behavior)
elseif args.all or (not args.unit) then
    local integration_success = runIntegrationTests(args)
    success = success and integration_success
end

os.exit(success and 0 or 1)
