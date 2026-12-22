-- The commit hook is tracked as an executable file (B963).
--
-- git runs hooks/pre-commit only when the file is executable. When it is not, git
-- prints one line of advice and commits: every check in the hook is off, and nothing
-- stops. This repository sets core.fileMode false, so git writes the file with the
-- mode it TRACKS, whatever the working file had. Tracked as a plain file, the hook
-- kept its bit only until a landing changed its content: git wrote the file again,
-- the bit went, and the next landing ran no hook. Tracked as executable, every
-- checkout and every landing writes it executable.
--
-- Run: lua tests/run_tests.lua --unit  (or directly: lua tests/unit/test_commit_hook.lua)

local TestRunner = { passed = 0, failed = 0 }

function TestRunner.assert(condition, message)
    if condition then
        TestRunner.passed = TestRunner.passed + 1
    else
        TestRunner.failed = TestRunner.failed + 1
        print("  FAIL: " .. message)
    end
end

-- The mode git tracks for a path ("100755"), or nil where there is no answer: no
-- git, or a copy of the code without its repository.
local function trackedMode(path)
    local pipe = io.popen("git ls-files -s " .. path .. " 2>/dev/null")
    if not pipe then return nil end
    local line = pipe:read("*l")
    pipe:close()
    return line and line:match("^(%d+) ")
end

print("\n" .. string.rep("=", 50))
print("  Unit Tests: the commit hook is tracked as executable (B963)")
print(string.rep("=", 50))

local mode = trackedMode("hooks/pre-commit")
if mode == nil then
    print("  (no git answer here: a copy without its repository has nothing to check)")
    TestRunner.passed = TestRunner.passed + 1
else
    TestRunner.assert(mode == "100755",
        "hooks/pre-commit is tracked with mode " .. mode .. ", not 100755: git skips a hook that is not"
        .. " executable (git update-index --chmod=+x hooks/pre-commit)")
end

print(string.format("\n  Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
