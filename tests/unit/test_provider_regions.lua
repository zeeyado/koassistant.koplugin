-- Region settings reach the wire (Z.AI, Qwen, Kimi).
--
-- These handlers route by features.<provider>_region unless config.base_url is
-- set, which they read as the user's own override (configuration.lua). The
-- router's merge used to copy the shipped default into config.base_url for
-- every provider, so the region was never consulted and every region went to
-- the international host (a China Kimi or Qwen key then fails there). Only an
-- override the user set reaches config.base_url now; every handler falls back
-- to its own default.
--
-- And the address of a server of the reader's own: as typed, in every way people
-- write one, and where its chat requests, its list of models and its test go.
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

local ConfigHelper = require("koassistant.core.config_helper")
local Defaults = require("koassistant.api.defaults")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Unit Tests: Provider Regions")
print(string.rep("=", 50))

-- The URL the provider's handler puts on the wire, after the router's merge
local function wireUrl(provider, features, provider_settings)
    local merged = ConfigHelper:mergeWithDefaults({
        provider = provider, features = features or {}, provider_settings = provider_settings,
    })
    local handler = require("koassistant.api." .. provider)
    return handler:buildRequestBody({ { role = "user", content = "hi" } }, merged).url
end

local REGIONS = {
    { "zai", {
        international = "https://api.z.ai/api/paas/v4/chat/completions",
        china = "https://open.bigmodel.cn/api/paas/v4/chat/completions",
    } },
    { "qwen", {
        international = "https://dashscope-intl.aliyuncs.com/compatible-mode/v1/chat/completions",
        china = "https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions",
        us = "https://dashscope-us.aliyuncs.com/compatible-mode/v1/chat/completions",
    } },
    { "kimi", {
        international = "https://api.moonshot.ai/v1/chat/completions",
        china = "https://api.moonshot.cn/v1/chat/completions",
    } },
}

TestRunner:test("each region setting routes the wire", function()
    for _idx, entry in ipairs(REGIONS) do
        local provider, endpoints = entry[1], entry[2]
        for region, url in pairs(endpoints) do
            TestRunner:assertEqual(wireUrl(provider, { [provider .. "_region"] = region }), url,
                provider .. " " .. region)
        end
    end
end)

TestRunner:test("no region set goes to the international host", function()
    for _idx, entry in ipairs(REGIONS) do
        TestRunner:assertEqual(wireUrl(entry[1]), entry[2].international, entry[1])
    end
end)

TestRunner:test("a configuration.lua base_url still beats the region", function()
    local proxy = "https://proxy.example/v1/chat/completions"
    for _idx, entry in ipairs(REGIONS) do
        local provider = entry[1]
        TestRunner:assertEqual(wireUrl(provider, { [provider .. "_region"] = "china" },
            { [provider] = { base_url = proxy } }), proxy, provider)
    end
end)

TestRunner:test("every built-in provider keeps its default URL, and the merge sets none", function()
    local ids = {}
    for provider in pairs(Defaults.ProviderDefaults) do ids[#ids + 1] = provider end
    table.sort(ids)
    for _idx, provider in ipairs(ids) do
        local merged = ConfigHelper:mergeWithDefaults({ provider = provider, features = {} })
        TestRunner:assertEqual(merged.base_url, nil, provider .. " config.base_url")
        local default = Defaults.ProviderDefaults[provider].base_url
        local url = wireUrl(provider)
        -- Gemini appends the model to its base
        TestRunner:assertTrue(type(url) == "string" and url:sub(1, #default) == default,
            provider .. " wire url " .. tostring(url))
    end
end)

-- A server of the reader's own (ConfigHelper.serverChatUrl)

-- An address as it is typed, and where a chat request to that server goes
local TYPED = {
    -- one server at home, in every way its papers and readers write it
    { "192.168.1.20:1234", "http://192.168.1.20:1234/v1/chat/completions" },
    { "192.168.1.20:1234/", "http://192.168.1.20:1234/v1/chat/completions" },
    { "192.168.1.20:1234/v1", "http://192.168.1.20:1234/v1/chat/completions" },
    { "http://192.168.1.20:1234", "http://192.168.1.20:1234/v1/chat/completions" },
    { "http://192.168.1.20:1234/v1/", "http://192.168.1.20:1234/v1/chat/completions" },
    { " HTTP://192.168.1.20:1234/v1/chat/completions ", "http://192.168.1.20:1234/v1/chat/completions" },
    -- and a service on the internet
    { "api.example.com", "https://api.example.com/v1/chat/completions" },
    { "api.example.com/v1", "https://api.example.com/v1/chat/completions" },
    { "https://api.example.com", "https://api.example.com/v1/chat/completions" },
    { "https://api.example.com/v1/chat/completions", "https://api.example.com/v1/chat/completions" },
    -- without a scheme: a computer at home is asked without encryption, a service with it
    { "localhost:8080", "http://localhost:8080/v1/chat/completions" },
    { "desktop:1234", "http://desktop:1234/v1/chat/completions" },
    { "Study.local:1234", "http://Study.local:1234/v1/chat/completions" },
    { "[fd00::20]:1234", "http://[fd00::20]:1234/v1/chat/completions" },
    { "api.example.com:8443", "https://api.example.com:8443/v1/chat/completions" },
    { "https://192.168.1.20:1234", "https://192.168.1.20:1234/v1/chat/completions" },
    -- a path that ends in a version is where such an address begins
    { "https://api.example.com/openai/v2", "https://api.example.com/openai/v2/chat/completions" },
    { "https://api.example.com/api/paas/v4/", "https://api.example.com/api/paas/v4/chat/completions" },
    { "api.example.com/v1beta", "https://api.example.com/v1beta/chat/completions" },
    { "192.168.1.20:1234/V1", "http://192.168.1.20:1234/V1/chat/completions" },
    -- any other path is the reader's own word: it goes out as typed
    { "https://api.example.com/openai/chat/completions/", "https://api.example.com/openai/chat/completions/" },
    { "https://api.example.com/serving/some-model/invocations", "https://api.example.com/serving/some-model/invocations" },
    { "api.example.com/openai", "https://api.example.com/openai" },
    { "https://api.example.com/v1/openai", "https://api.example.com/v1/openai" },
    { "192.168.1.20:3000/api", "http://192.168.1.20:3000/api" },
    { "http://192.168.1.20:3000/api/", "http://192.168.1.20:3000/api/" },
    { "https://api.example.com/v2ex-proxy/ask", "https://api.example.com/v2ex-proxy/ask" },
    -- what follows the ? stays behind the path
    { "https://api.example.com/v1?version=2", "https://api.example.com/v1/chat/completions?version=2" },
    { "api.example.com?version=2", "https://api.example.com/v1/chat/completions?version=2" },
    { "https://api.example.com/invocations?version=2", "https://api.example.com/invocations?version=2" },
}

TestRunner:test("an address typed for a server of one's own means the same however it is written", function()
    for _idx, case in ipairs(TYPED) do
        TestRunner:assertEqual(ConfigHelper.serverChatUrl(case[1]), case[2], case[1])
        TestRunner:assertEqual(ConfigHelper.serverChatUrl(case[2]), case[2], case[1] .. ": asked again it changes nothing")
    end
    for _idx, none in ipairs({ "", "  ", "https://", "/v1/chat/completions" }) do
        TestRunner:assertEqual(ConfigHelper.serverChatUrl(none), none, "names no server: " .. none)
    end
    TestRunner:assertEqual(ConfigHelper.serverChatUrl(nil), nil)
end)

TestRunner:test("chat requests, the list of its models and the test go to that one address", function()
    local handler = require("koassistant.api.custom_openai")
    local ProviderPlugin = require("provider_plugin")
    for _idx, case in ipairs(TYPED) do
        TestRunner:assertEqual(handler:buildRequestBody({ { role = "user", content = "hi" } },
            { provider = "custom_example", model = "some-model", base_url = case[1], api_key = "x", features = {} }).url,
            case[2], "a chat request, typed as " .. case[1])
        local plugin = ProviderPlugin.new({ custom_providers = { { id = "custom_example", name = "Example", base_url = case[1] } } })
        TestRunner:assertEqual(plugin:getProviderDescriptor("custom_example").base_url, case[2], "the list and the test, typed as " .. case[1])
        TestRunner:assertEqual(plugin.data.features.custom_providers[1].base_url, case[1], "what was typed is what is stored")
    end
    ProviderPlugin.done()
end)

return TestRunner:summary()
