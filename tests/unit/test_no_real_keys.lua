-- No unit test reads the developer's real keys file (B962).
--
-- tests/lib/mock_koreader.lua hides apikeys.lua from every unit test: the runner
-- calls hideRealKeys around its unit files, and a unit file run on its own gets it
-- from the stand-ins file itself. This file fails where that stops holding: with a
-- keys file beside the code a test would read real keys, without one the require
-- would raise, and a test's result would depend on the machine again (one did: with
-- an image provider's key the X-Ray entry's menu gained a row).
--
-- Run: lua tests/run_tests.lua --unit  (or directly: lua tests/unit/test_no_real_keys.lua)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."

    package.path = table.concat({
        plugin_dir .. "/?.lua",
        plugin_dir .. "/koassistant/api/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end

setupPaths()
require("mock_koreader")

local TestRunner = { passed = 0, failed = 0 }

function TestRunner.assert(condition, message)
    if condition then
        TestRunner.passed = TestRunner.passed + 1
    else
        TestRunner.failed = TestRunner.failed + 1
        print("  FAIL: " .. message)
    end
end

print("\n" .. string.rep("=", 50))
print("  Unit Tests: no unit test reads the real keys file (B962)")
print(string.rep("=", 50))

-- As any test leaves it: nothing of a test's own in package.loaded. Whatever the
-- answer holds is never printed: it could be the reader's keys.
local saved = package.loaded["apikeys"]
package.loaded["apikeys"] = nil
local ok, keys = pcall(require, "apikeys")
TestRunner.assert(ok, 'require("apikeys") answers in a unit test, with a keys file beside the code or without')
TestRunner.assert(ok and type(keys) == "table" and next(keys) == nil,
    "its answer is the empty stand-in, never the keys in the file")

-- The plugin's own reader, after a test that cleared its table as test_api_keys.lua does
package.loaded["apikeys"] = nil
local Base = require("koassistant.api.base")
local found = 0
for _idx, provider in ipairs({ "anthropic", "openai", "gemini", "openrouter", "replicate" }) do
    found = found + #Base.listApiKeys(provider, nil)
end
TestRunner.assert(found == 0, "the plugin's key reader finds no key from the file: " .. found .. " found")

-- A test's own table still wins, and what follows it is the stand-in again
package.loaded["apikeys"] = { openai = "sk-own-table-of-this-test" }
TestRunner.assert(#Base.listApiKeys("openai", nil) == 1, "a test's own keys table is the one read")
package.loaded["apikeys"] = nil
TestRunner.assert(#Base.listApiKeys("openai", nil) == 0, "and after it is cleared, the stand-in, not the file")

package.loaded["apikeys"] = saved

print(string.format("\n  Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
