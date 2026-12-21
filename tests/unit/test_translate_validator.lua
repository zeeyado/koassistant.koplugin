-- The translation script's warnings, run from the unit suite.
--
-- scripts/translate_v2.py warns when a technical term of the source ("API")
-- is missing from a translation. It read the term as letters anywhere in the
-- source, so every string that says "capitals" warned in every language: 149
-- warnings with nothing wrong, beside the 7 real ones, in the table a person
-- reads before a paid fill. The cases are Python, beside the script's own
-- language: tests/tools/test_translate_validator.py. This file runs them where
-- there is a python3, and says so where there is none (the script itself
-- cannot run there either).
--
-- Run: lua tests/unit/test_translate_validator.lua  (or lua tests/run_tests.lua --unit)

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
local plugin_dir = setupPaths()

local TestRunner = require("test_runner"):new()

local function run(command)
    local p = io.popen(command .. " 2>&1")
    if not p then return nil end
    local out = p:read("*a")
    p:close()
    return out
end

TestRunner:test("translate_v2.py: a technical term is a word of the source", function()
    local version = run("python3 --version") or ""
    if not version:match("^Python 3") then
        print("  (no python3 here: the validator's cases were not run)")
        TestRunner:assertTrue(true, "skipped without python3")
        return
    end
    -- -I: nothing from the folder it runs in or from the user's site is loaded
    local out = run('python3 -I "' .. plugin_dir .. '/tests/tools/test_translate_validator.py"') or ""
    TestRunner:assertTrue(out:match("OK %d+ cases") ~= nil, "the cases pass: " .. out)
end)

return TestRunner:summary()
