-- AI API's request: the endpoint, the reader's key and the seed model, no
-- headers that name the app, and the address of one model's entry.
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

local ModelFacts = require("koassistant.request.model_facts")
local ModelLists = require("koassistant.request.model_lists")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Unit Tests: AI API (aiapi.network)")
print(string.rep("=", 50))

local function build()
    return require("koassistant.api.aiapi_network"):buildRequestBody(
        { { role = "user", content = "Hello" } },
        { api_key = "test-key", features = {}, api_params = {} })
end

TestRunner:test("a request carries the endpoint, the key and the seed model", function()
    local built = build()
    TestRunner:assertEqual(built.url, "https://api.aiapi.network/v1/chat/completions", "endpoint")
    TestRunner:assertEqual(built.headers["Authorization"], "Bearer test-key", "key")
    TestRunner:assertEqual(built.body.model, ModelLists.aiapi_network[1], "the first seed id is the default")
    TestRunner:assertEqual(built.headers["X-Title"], nil, "no header names the app")
    TestRunner:assertEqual(built.headers["HTTP-Referer"], nil, "nor its address")
end)

TestRunner:test("one model's entry has an address of its own", function()
    local url, unsure = ModelFacts.oneModelUrl("aiapi_network", "https://api.aiapi.network/v1/models", "glm-5.4")
    TestRunner:assertEqual(url, "https://api.aiapi.network/v1/models/glm-5.4", "under the list")
    TestRunner:assertEqual(unsure, nil, "known to be there")
end)

return TestRunner:summary()
