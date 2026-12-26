-- Unit tests for Gemini tool request construction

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

local GeminiHandler = require("koassistant.api.gemini")

local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Unit Tests: Gemini Tool Requests")
print(string.rep("=", 50))

TestRunner:test("preserves raw Gemini parts and adds function declarations", function()
    local function_declarations = {
        {
            name = "search_text",
            description = "Search book text.",
            parameters = {
                type = "object",
                properties = {
                    query = { type = "string" },
                },
                required = { "query" },
            },
        },
    }

    local result = GeminiHandler:buildRequestBody({
        {
            role = "model",
            parts = {
                {
                    functionCall = {
                        name = "search_text",
                        args = { query = "Daisy" },
                    },
                },
            },
        },
        {
            role = "tool",
            parts = {
                {
                    functionResponse = {
                        name = "search_text",
                        response = { ok = true },
                    },
                },
            },
        },
    }, {
        api_key = "test",
        model = "gemini-2.5-flash",
        tools = {
            specs = function_declarations,
            mode = "AUTO",
        },
    })

    local body = result.body
    TestRunner:assertEqual(body.contents[1].role, "model", "model role")
    TestRunner:assertEqual(body.contents[2].role, "user", "tool response role")
    TestRunner:assertTrue(body.contents[1].parts[1].functionCall ~= nil, "function call part")
    TestRunner:assertTrue(body.contents[2].parts[1].functionResponse ~= nil, "function response part")
    TestRunner:assertEqual(body.tools[1].functionDeclarations[1].name, "search_text", "tool declaration")
    TestRunner:assertEqual(body.toolConfig.functionCallingConfig.mode, "AUTO", "tool mode")
end)

TestRunner:test("final pass (mode NONE) keeps declarations and forbids calls", function()
    local result = GeminiHandler:buildRequestBody({
        { role = "user", content = "where is daisy?" },
    }, {
        api_key = "test",
        model = "gemini-2.5-flash",
        tools = {
            specs = { { name = "search_text", description = "Search.", parameters = { type = "object" } } },
            mode = "NONE",
        },
    })
    local body = result.body
    TestRunner:assertTrue(body.tools ~= nil, "declarations stay on the final pass")
    TestRunner:assertEqual(body.toolConfig.functionCallingConfig.mode, "NONE", "mode NONE forbids further calls")
end)

-- Parity audit F060 (2026-09-07): Google's default content filter blocks
-- literary text; every request relaxes the four adjustable categories unless
-- the reader picked Provider default (Content Filter).
TestRunner:test("safety settings ride every request by default", function()
    local result = GeminiHandler:buildRequestBody({ { role = "user", content = "hi" } },
        { model = "gemini-2.5-flash" })
    local ss = result.body.safetySettings
    TestRunner:assertTrue(type(ss) == "table" and #ss == 4, "four categories")
    for _idx, entry in ipairs(ss) do
        TestRunner:assertEqual(entry.threshold, "BLOCK_NONE", entry.category)
    end
end)

TestRunner:test("Provider default sends no safety settings", function()
    local result = GeminiHandler:buildRequestBody({ { role = "user", content = "hi" } },
        { model = "gemini-2.5-flash", features = { gemini_safety = "google" } })
    TestRunner:assertEqual(result.body.safetySettings, nil, "omitted")
end)

return TestRunner:summary()
