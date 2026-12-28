-- TrustedRouter's request: the endpoint, the reader's key, the seed model and
-- the app attribution headers, and that no other plain gateway gets those headers.
--
-- Run: lua tests/run_tests.lua --unit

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

local Constants = require("koassistant.core.constants")
local ModelLists = require("koassistant.request.model_lists")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Unit Tests: TrustedRouter")
print(string.rep("=", 50))

local function build(provider)
    return require("koassistant.api." .. provider):buildRequestBody(
        { { role = "user", content = "Hello" } },
        { api_key = "test-key", features = {}, api_params = {} })
end

TestRunner:test("a request carries the endpoint, the key and the seed model", function()
    local built = build("trustedrouter")
    TestRunner:assertEqual(built.url, "https://api.trustedrouter.com/v1/chat/completions", "endpoint")
    TestRunner:assertEqual(built.headers["Authorization"], "Bearer test-key", "key")
    TestRunner:assertEqual(built.body.model, ModelLists.trustedrouter[1], "the first seed id is the default")
end)

TestRunner:test("the attribution headers name the app, on this gateway alone", function()
    local built = build("trustedrouter")
    TestRunner:assertEqual(built.headers["X-Title"], "KOAssistant", "title")
    TestRunner:assertEqual(built.headers["HTTP-Referer"], Constants.GITHUB.URL, "referer")
    TestRunner:assertEqual(build("vercel").headers["X-Title"], nil, "Vercel's stay as they were")
end)

return TestRunner:summary()
