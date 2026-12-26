-- Unit tests for web search features across providers
-- Tests request building, response parsing, and streaming detection
-- No API calls - tests with mock data

-- Setup paths (detect script location)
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

    return plugin_dir, tests_dir
end

setupPaths()

-- Load mocks BEFORE any plugin modules
require("mock_koreader")

-- Simple test framework
local TestRunner = {
    passed = 0,
    failed = 0,
    current_suite = "",
}

function TestRunner:suite(name)
    self.current_suite = name
    print(string.format("\n  [%s]", name))
end

function TestRunner:test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        self.passed = self.passed + 1
        print(string.format("    ✓ %s", name))
    else
        self.failed = self.failed + 1
        print(string.format("    ✗ %s", name))
        print(string.format("      Error: %s", tostring(err)))
    end
end

function TestRunner:assertEqual(actual, expected, msg)
    if actual ~= expected then
        error(string.format("%s: expected %q, got %q", msg or "Assertion failed", tostring(expected), tostring(actual)))
    end
end

function TestRunner:assertTrue(value, msg)
    if not value then
        error(string.format("%s: expected true", msg or "Assertion failed"))
    end
end

function TestRunner:assertFalse(value, msg)
    if value then
        error(string.format("%s: expected false", msg or "Assertion failed"))
    end
end

function TestRunner:assertNil(value, msg)
    if value ~= nil then
        error(string.format("%s: expected nil, got %q", msg or "Assertion failed", tostring(value)))
    end
end

function TestRunner:assertNotNil(value, msg)
    if value == nil then
        error(string.format("%s: expected non-nil value", msg or "Assertion failed"))
    end
end

function TestRunner:assertContains(str, pattern, msg)
    if not str or not str:find(pattern, 1, true) then
        error(string.format("%s: expected string to contain %q, got %q", msg or "Assertion failed", pattern, tostring(str)))
    end
end

function TestRunner:summary()
    print("")
    print(string.rep("-", 50))
    local total = self.passed + self.failed
    if self.failed == 0 then
        print(string.format("  All %d tests passed!", total))
    else
        print(string.format("  %d passed, %d failed (of %d total)", self.passed, self.failed, total))
    end
    return self.failed == 0
end

print("")
print(string.rep("=", 50))
print("  Unit Tests: Web Search (Multi-Provider)")
print(string.rep("=", 50))

-- Load modules under test
local ResponseParser = require("koassistant.api.response_parser")
local StreamHandler = require("koassistant.request.stream_handler")
local ModelConstraints = require("koassistant.request.model_constraints")

--------------------------------------------------------------------------------
-- Test: Response Parser - OpenAI web_search_used detection
--------------------------------------------------------------------------------

TestRunner:suite("Response Parser: OpenAI web_search_used")

TestRunner:test("detects web_search in tool_calls with type", function()
    local response = {
        choices = {
            {
                message = {
                    content = "Here's the latest news...",
                    tool_calls = {
                        { type = "web_search" }
                    }
                }
            }
        }
    }
    local success, content, reasoning, web_search_used = ResponseParser:parseResponse(response, "openai")
    TestRunner:assertTrue(success, "success")
    TestRunner:assertEqual(content, "Here's the latest news...", "content")
    TestRunner:assertTrue(web_search_used, "web_search_used should be true")
end)

TestRunner:test("detects web_search in tool_calls with function.name", function()
    local response = {
        choices = {
            {
                message = {
                    content = "Search results...",
                    tool_calls = {
                        { ["function"] = { name = "web_search" } }
                    }
                }
            }
        }
    }
    local success, content, reasoning, web_search_used = ResponseParser:parseResponse(response, "openai")
    TestRunner:assertTrue(success, "success")
    TestRunner:assertTrue(web_search_used, "web_search_used should be true")
end)

TestRunner:test("returns nil web_search_used when no tool_calls", function()
    local response = {
        choices = {
            {
                message = { content = "Normal response" }
            }
        }
    }
    local success, content, reasoning, web_search_used = ResponseParser:parseResponse(response, "openai")
    TestRunner:assertTrue(success, "success")
    TestRunner:assertNil(web_search_used, "web_search_used should be nil")
end)

TestRunner:test("returns nil web_search_used for other tool types", function()
    local response = {
        choices = {
            {
                message = {
                    content = "Code result",
                    tool_calls = {
                        { type = "code_interpreter" }
                    }
                }
            }
        }
    }
    local success, content, reasoning, web_search_used = ResponseParser:parseResponse(response, "openai")
    TestRunner:assertTrue(success, "success")
    TestRunner:assertNil(web_search_used, "web_search_used should be nil for non-web-search tools")
end)

--------------------------------------------------------------------------------
-- Test: Response Parser - xAI web_search_used detection
--------------------------------------------------------------------------------

TestRunner:suite("Response Parser: xAI web_search_used (live_search)")

TestRunner:test("detects live_search in tool_calls (xAI native format)", function()
    local response = {
        choices = {
            {
                message = {
                    content = "Grok found this...",
                    tool_calls = {
                        { type = "live_search" }
                    }
                }
            }
        }
    }
    local success, content, reasoning, web_search_used = ResponseParser:parseResponse(response, "xai")
    TestRunner:assertTrue(success, "success")
    TestRunner:assertEqual(content, "Grok found this...", "content")
    TestRunner:assertTrue(web_search_used, "web_search_used should be true for live_search")
end)

TestRunner:test("also detects web_search for backwards compatibility", function()
    local response = {
        choices = {
            {
                message = {
                    content = "Grok found this...",
                    tool_calls = {
                        { type = "web_search" }
                    }
                }
            }
        }
    }
    local success, content, reasoning, web_search_used = ResponseParser:parseResponse(response, "xai")
    TestRunner:assertTrue(success, "success")
    TestRunner:assertTrue(web_search_used, "web_search_used should be true")
end)

TestRunner:test("returns nil web_search_used when no tool_calls", function()
    local response = {
        choices = {
            {
                message = { content = "Normal Grok response" }
            }
        }
    }
    local success, content, reasoning, web_search_used = ResponseParser:parseResponse(response, "xai")
    TestRunner:assertTrue(success, "success")
    TestRunner:assertNil(web_search_used, "web_search_used should be nil")
end)

--------------------------------------------------------------------------------
-- Test: Response Parser - Gemini web_search_used detection (groundingMetadata)
--------------------------------------------------------------------------------

TestRunner:suite("Response Parser: Gemini web_search_used (groundingMetadata)")

TestRunner:test("detects webSearchQueries in groundingMetadata", function()
    local response = {
        candidates = {
            {
                content = { parts = { { text = "Search result..." } } },
                groundingMetadata = {
                    webSearchQueries = { "what is the weather" }
                }
            }
        }
    }
    local success, content, reasoning, web_search_used = ResponseParser:parseResponse(response, "gemini")
    TestRunner:assertTrue(success, "success")
    TestRunner:assertEqual(content, "Search result...", "content")
    TestRunner:assertTrue(web_search_used, "web_search_used should be true")
end)

TestRunner:test("detects groundingChunks in groundingMetadata", function()
    local response = {
        candidates = {
            {
                content = { parts = { { text = "Grounded response" } } },
                groundingMetadata = {
                    groundingChunks = { { web = { uri = "https://example.com" } } }
                }
            }
        }
    }
    local success, content, reasoning, web_search_used = ResponseParser:parseResponse(response, "gemini")
    TestRunner:assertTrue(success, "success")
    TestRunner:assertTrue(web_search_used, "web_search_used should be true for groundingChunks")
end)

TestRunner:test("returns nil web_search_used for empty groundingMetadata", function()
    -- When googleSearch tool is enabled but search wasn't performed
    local response = {
        candidates = {
            {
                content = { parts = { { text = "Normal response" } } },
                groundingMetadata = {}  -- Present but empty
            }
        }
    }
    local success, content, reasoning, web_search_used = ResponseParser:parseResponse(response, "gemini")
    TestRunner:assertTrue(success, "success")
    TestRunner:assertEqual(content, "Normal response", "content")
    TestRunner:assertNil(web_search_used, "web_search_used should be nil for empty metadata")
end)

TestRunner:test("returns nil web_search_used for empty arrays in groundingMetadata", function()
    local response = {
        candidates = {
            {
                content = { parts = { { text = "Normal response" } } },
                groundingMetadata = {
                    webSearchQueries = {},
                    groundingChunks = {}
                }
            }
        }
    }
    local success, content, reasoning, web_search_used = ResponseParser:parseResponse(response, "gemini")
    TestRunner:assertTrue(success, "success")
    TestRunner:assertNil(web_search_used, "web_search_used should be nil for empty arrays")
end)

TestRunner:test("returns nil web_search_used when no groundingMetadata", function()
    local response = {
        candidates = {
            {
                content = { parts = { { text = "Normal Gemini response" } } }
            }
        }
    }
    local success, content, reasoning, web_search_used = ResponseParser:parseResponse(response, "gemini")
    TestRunner:assertTrue(success, "success")
    TestRunner:assertNil(web_search_used, "web_search_used should be nil without metadata")
end)

--------------------------------------------------------------------------------
-- Test: Streaming Parser - Web search marker detection
--------------------------------------------------------------------------------

TestRunner:suite("Streaming Parser: Web search detection")

TestRunner:test("detects live_search tool_call in delta (xAI format)", function()
    local event = {
        choices = {
            {
                delta = {
                    tool_calls = {
                        { type = "live_search" }
                    }
                }
            }
        }
    }
    local content, reasoning = StreamHandler:extractContentFromSSE(event)
    TestRunner:assertEqual(content, "__WEB_SEARCH_START__", "should return marker for live_search")
end)

TestRunner:test("detects web_search tool_call in delta (type field)", function()
    local event = {
        choices = {
            {
                delta = {
                    tool_calls = {
                        { type = "web_search" }
                    }
                }
            }
        }
    }
    local content, reasoning = StreamHandler:extractContentFromSSE(event)
    TestRunner:assertEqual(content, "__WEB_SEARCH_START__", "should return marker")
end)

TestRunner:test("detects web_search tool_call in delta (function.name)", function()
    local event = {
        choices = {
            {
                delta = {
                    tool_calls = {
                        { ["function"] = { name = "web_search" } }
                    }
                }
            }
        }
    }
    local content, reasoning = StreamHandler:extractContentFromSSE(event)
    TestRunner:assertEqual(content, "__WEB_SEARCH_START__", "should return marker")
end)

TestRunner:test("returns content normally when no tool_calls", function()
    local event = {
        choices = {
            {
                delta = { content = "Hello" }
            }
        }
    }
    local content, reasoning = StreamHandler:extractContentFromSSE(event)
    TestRunner:assertEqual(content, "Hello", "should return content")
end)

TestRunner:test("returns nil for non-web-search tool_calls", function()
    local event = {
        choices = {
            {
                delta = {
                    tool_calls = {
                        { type = "code_interpreter" }
                    }
                }
            }
        }
    }
    local content, reasoning = StreamHandler:extractContentFromSSE(event)
    TestRunner:assertNil(content, "should return nil for other tools")
end)

--------------------------------------------------------------------------------
-- Test: Streaming Parser - Gemini grounding detection
--------------------------------------------------------------------------------

TestRunner:suite("Streaming Parser: Gemini grounding detection")

TestRunner:test("detects groundingMetadata without content (Gemini format)", function()
    local event = {
        candidates = {
            {
                groundingMetadata = {
                    webSearchQueries = { "test query" }
                }
                -- No content parts
            }
        }
    }
    local content, reasoning = StreamHandler:extractContentFromSSE(event)
    TestRunner:assertEqual(content, "__WEB_SEARCH_START__", "should return marker for grounding")
end)

TestRunner:test("returns content when groundingMetadata present with content", function()
    -- When grounding metadata comes with content, prioritize content to not lose text
    local event = {
        candidates = {
            {
                groundingMetadata = {
                    webSearchQueries = { "test query" }
                },
                content = {
                    parts = {
                        { text = "Here is the search result" }
                    }
                }
            }
        }
    }
    local content, reasoning = StreamHandler:extractContentFromSSE(event)
    -- Should return content (not marker) to preserve text
    TestRunner:assertEqual(content, "Here is the search result", "should return content when both present")
end)

TestRunner:test("detects groundingMetadata with empty parts array", function()
    local event = {
        candidates = {
            {
                groundingMetadata = {
                    groundingChunks = { { url = "https://example.com" } }
                },
                content = {
                    parts = {}  -- Empty parts array
                }
            }
        }
    }
    local content, reasoning = StreamHandler:extractContentFromSSE(event)
    TestRunner:assertEqual(content, "__WEB_SEARCH_START__", "should return marker for empty parts")
end)

TestRunner:test("returns content normally without groundingMetadata", function()
    local event = {
        candidates = {
            {
                content = {
                    parts = {
                        { text = "Normal Gemini response" }
                    }
                }
            }
        }
    }
    local content, reasoning = StreamHandler:extractContentFromSSE(event)
    TestRunner:assertEqual(content, "Normal Gemini response", "should return content normally")
end)

TestRunner:test("empty groundingMetadata does NOT trigger web search marker", function()
    -- When googleSearch tool is enabled but search wasn't used, metadata exists but is empty
    local event = {
        candidates = {
            {
                groundingMetadata = {}  -- Empty - no search was performed
            }
        }
    }
    local content, reasoning = StreamHandler:extractContentFromSSE(event)
    -- Should NOT return web search marker since no actual search results
    TestRunner:assertNil(content, "should return nil for empty groundingMetadata")
end)

TestRunner:test("groundingMetadata with empty arrays does NOT trigger web search marker", function()
    local event = {
        candidates = {
            {
                groundingMetadata = {
                    webSearchQueries = {},  -- Empty array
                    groundingChunks = {},   -- Empty array
                }
            }
        }
    }
    local content, reasoning = StreamHandler:extractContentFromSSE(event)
    TestRunner:assertNil(content, "should return nil for empty arrays in groundingMetadata")
end)

--------------------------------------------------------------------------------
-- Test: Model Constraints - Web search capability
--------------------------------------------------------------------------------

TestRunner:suite("Model Constraints: Web search capability")

-- Note: OpenAI does NOT support web_search in Chat Completions API
TestRunner:test("OpenAI does NOT have web_search capability", function()
    local supports = ModelConstraints.supportsCapability("openai", "gpt-4o", "web_search")
    TestRunner:assertFalse(supports, "OpenAI should NOT have web_search capability")
end)

-- Note: xAI web search requires Responses API which is not Chat Completions compatible
-- The Chat Completions API deprecated web search on Feb 20, 2026 (410 Gone)
TestRunner:test("xAI does NOT have web_search capability (API deprecated)", function()
    local supports = ModelConstraints.supportsCapability("xai", "grok-4", "web_search")
    TestRunner:assertFalse(supports, "xAI should NOT have web_search (deprecated)")
end)

TestRunner:test("Gemini supports google_search", function()
    local supports = ModelConstraints.supportsCapability("gemini", "gemini-3.5-flash", "google_search")
    TestRunner:assertTrue(supports, "gemini-3.5-flash should support google_search")
end)

TestRunner:test("Unknown provider returns false", function()
    local supports = ModelConstraints.supportsCapability("unknown", "model", "web_search")
    TestRunner:assertFalse(supports, "unknown provider should return false")
end)

TestRunner:test("Unknown capability returns false", function()
    local supports = ModelConstraints.supportsCapability("openai", "gpt-4o", "unknown_capability")
    TestRunner:assertFalse(supports, "unknown capability should return false")
end)

--------------------------------------------------------------------------------
-- Test: OpenRouter :online suffix
--------------------------------------------------------------------------------

TestRunner:suite("OpenRouter: :online suffix")

-- Load OpenRouter handler
local OpenRouterHandler = require("openrouter")

TestRunner:test("appends :online suffix when web search enabled", function()
    local body = { model = "anthropic/claude-3-opus" }
    local config = { features = { enable_web_search = true } }
    local result = OpenRouterHandler:customizeRequestBody(body, config)
    TestRunner:assertEqual(result.model, "anthropic/claude-3-opus:online", "model should have :online suffix")
end)

TestRunner:test("does not append :online when web search disabled", function()
    local body = { model = "anthropic/claude-3-opus" }
    local config = { features = { enable_web_search = false } }
    local result = OpenRouterHandler:customizeRequestBody(body, config)
    TestRunner:assertEqual(result.model, "anthropic/claude-3-opus", "model should not have :online suffix")
end)

TestRunner:test("does not double-append :online", function()
    local body = { model = "anthropic/claude-3-opus:online" }
    local config = { features = { enable_web_search = true } }
    local result = OpenRouterHandler:customizeRequestBody(body, config)
    TestRunner:assertEqual(result.model, "anthropic/claude-3-opus:online", "should not double-append")
end)

TestRunner:test("per-action override takes precedence over global", function()
    local body = { model = "openai/gpt-4" }
    local config = {
        enable_web_search = true,  -- per-action override
        features = { enable_web_search = false }  -- global setting
    }
    local result = OpenRouterHandler:customizeRequestBody(body, config)
    TestRunner:assertEqual(result.model, "openai/gpt-4:online", "per-action should override global")
end)

TestRunner:test("per-action false overrides global true", function()
    local body = { model = "openai/gpt-4" }
    local config = {
        enable_web_search = false,  -- per-action override
        features = { enable_web_search = true }  -- global setting
    }
    local result = OpenRouterHandler:customizeRequestBody(body, config)
    TestRunner:assertEqual(result.model, "openai/gpt-4", "per-action false should override")
end)

TestRunner:test("skips :online for models without / (invalid format)", function()
    -- OpenRouter models should be in format "provider/model"
    -- If model is just "custom" or similar, skip the :online suffix
    local body = { model = "custom" }
    local config = { features = { enable_web_search = true } }
    local result = OpenRouterHandler:customizeRequestBody(body, config)
    TestRunner:assertEqual(result.model, "custom", "should NOT append :online to invalid model format")
end)

TestRunner:test("skips :online for nil model", function()
    local body = { model = nil }
    local config = { features = { enable_web_search = true } }
    local result = OpenRouterHandler:customizeRequestBody(body, config)
    TestRunner:assertNil(result.model, "should handle nil model")
end)

--------------------------------------------------------------------------------
-- Test: xAI web search NOT supported (API deprecated Feb 20, 2026)
-- xAI requires Responses API for web search, not Chat Completions
--------------------------------------------------------------------------------

TestRunner:suite("xAI: web search NOT supported (deprecated)")

-- Load xAI handler
local XAIHandler = require("xai")

TestRunner:test("does not add tools (no customizeRequestBody override)", function()
    -- xAI handler no longer overrides customizeRequestBody
    -- So body passes through unchanged
    local body = { model = "grok-4" }
    local config = { features = { enable_web_search = true } }
    local result = XAIHandler:customizeRequestBody(body, config)
    TestRunner:assertNil(result.tools, "tools should NOT be added (API deprecated)")
end)

--------------------------------------------------------------------------------
-- Test: OpenAI - No web search support
-- Note: OpenAI Chat Completions API does NOT support native web search.
-- Web search requires function calling with external tools, which we don't implement.
--------------------------------------------------------------------------------

TestRunner:suite("OpenAI: web search NOT supported")

-- Load OpenAI handler
local OpenAIHandler = require("openai")

TestRunner:test("does not add tools even when web search enabled", function()
    local messages = {}
    local config = {
        api_key = "test-key",
        model = "gpt-4o",
        features = { enable_web_search = true }
    }
    local result = OpenAIHandler:buildRequestBody(messages, config)
    -- OpenAI Chat Completions API doesn't support native web search
    TestRunner:assertNil(result.body.tools, "tools should NOT be added for OpenAI")
end)

--------------------------------------------------------------------------------
-- Test: OpenAI-compatible base handler web_search_used propagation
--------------------------------------------------------------------------------

TestRunner:suite("OpenAI-compatible: web_search_used propagation")

-- Create a test handler that uses the OpenAI-compatible base
local function createTestCompatibleHandler()
    local OpenAICompatibleHandler = require("openai_compatible")
    local TestHandler = OpenAICompatibleHandler:new()
    function TestHandler:getProviderName() return "TestProvider" end
    function TestHandler:getProviderKey() return "xai" end  -- Use xai parser which has web_search detection
    return TestHandler
end

-- Note: Full integration test would require mocking https.request
-- These tests verify the handler is correctly configured

TestRunner:test("handler uses xai parser key which detects web_search", function()
    local handler = createTestCompatibleHandler()
    TestRunner:assertEqual(handler:getResponseParserKey(), "xai", "parser key should be xai")
end)

TestRunner:test("xai response parser returns web_search_used as 4th value", function()
    local response = {
        choices = {
            {
                message = {
                    content = "Test",
                    tool_calls = {{ type = "web_search" }}
                }
            }
        }
    }
    local success, content, reasoning, web_search_used = ResponseParser:parseResponse(response, "xai")
    TestRunner:assertTrue(success, "parse success")
    TestRunner:assertTrue(web_search_used, "web_search_used should be returned as 4th value")
end)

--------------------------------------------------------------------------------
-- Test: OpenRouter web_search_used detection via annotations
--------------------------------------------------------------------------------

TestRunner:suite("Response Parser: OpenRouter web_search_used (annotations)")

TestRunner:test("detects url_citation in annotations (OpenRouter/Exa format)", function()
    local response = {
        choices = {
            {
                message = {
                    content = "Here's what I found from web search...",
                    annotations = {
                        { type = "url_citation", url = "https://example.com", title = "Example" }
                    }
                }
            }
        }
    }
    local success, content, reasoning, web_search_used = ResponseParser:parseResponse(response, "openrouter")
    TestRunner:assertTrue(success, "success")
    TestRunner:assertEqual(content, "Here's what I found from web search...", "content")
    TestRunner:assertTrue(web_search_used, "web_search_used should be true for url_citation")
end)

TestRunner:test("returns nil web_search_used when no annotations", function()
    local response = {
        choices = {
            {
                message = { content = "Normal OpenRouter response" }
            }
        }
    }
    local success, content, reasoning, web_search_used = ResponseParser:parseResponse(response, "openrouter")
    TestRunner:assertTrue(success, "success")
    TestRunner:assertNil(web_search_used, "web_search_used should be nil when no annotations")
end)

TestRunner:test("returns nil web_search_used for non-url_citation annotations", function()
    local response = {
        choices = {
            {
                message = {
                    content = "Response with other annotation type",
                    annotations = {
                        { type = "other_type", data = "some data" }
                    }
                }
            }
        }
    }
    local success, content, reasoning, web_search_used = ResponseParser:parseResponse(response, "openrouter")
    TestRunner:assertTrue(success, "success")
    TestRunner:assertNil(web_search_used, "web_search_used should be nil for non-url_citation")
end)

--------------------------------------------------------------------------------
-- Test: Streaming Parser - OpenRouter annotations detection
--------------------------------------------------------------------------------

TestRunner:suite("Streaming Parser: OpenRouter annotations detection")

TestRunner:test("detects url_citation annotation in delta (OpenRouter format)", function()
    local event = {
        choices = {
            {
                delta = {
                    annotations = {
                        { type = "url_citation", url = "https://example.com" }
                    }
                }
            }
        }
    }
    local content, reasoning = StreamHandler:extractContentFromSSE(event)
    TestRunner:assertEqual(content, "__WEB_SEARCH_START__", "should return marker for url_citation")
end)

TestRunner:test("returns content normally when no annotations in delta", function()
    local event = {
        choices = {
            {
                delta = { content = "Normal streaming content" }
            }
        }
    }
    local content, reasoning = StreamHandler:extractContentFromSSE(event)
    TestRunner:assertEqual(content, "Normal streaming content", "should return content")
end)

-- A chunk that carries text AND a citation keeps its text: the marker took the
-- chunk's place and the text was lost.
TestRunner:test("a chunk with text and a citation keeps its text", function()
    local event = {
        choices = { { delta = {
            content = "the last words.",
            annotations = { { type = "url_citation", url_citation = { url = "https://example.com" } } },
        } } },
    }
    local content = StreamHandler:extractContentFromSSE(event)
    TestRunner:assertEqual(content, "the last words.", "the chunk's text, not the marker")
    TestRunner:assertTrue(StreamHandler.hasCitation(event), "the citation is still seen")
end)

TestRunner:test("hasCitation and isSearchEvidence tell proof of a search from its start", function()
    local cited = { choices = { { delta = { content = "", annotations = {
        { type = "url_citation", url_citation = { url = "https://example.com" } } } } } } }
    local grounded = { candidates = { { groundingMetadata = { webSearchQueries = { "q" } } } } }
    local started = { choices = { { delta = {}, server_tool_event = { type = "call_started",
        call = { type = "deepseek_web_search", action = { type = "search", queries = { "q" } } } } } } }
    local sentinel = function() end  -- luajson's null
    TestRunner:assertTrue(StreamHandler.hasCitation(cited), "a url_citation annotation")
    TestRunner:assertTrue(StreamHandler.isSearchEvidence(cited), "citations are proof")
    TestRunner:assertTrue(StreamHandler.isSearchEvidence(grounded), "grounding data is proof")
    TestRunner:assertFalse(StreamHandler.hasCitation(grounded), "grounding data is no citation")
    TestRunner:assertFalse(StreamHandler.isSearchEvidence(started), "a call that starts is a start")
    TestRunner:assertFalse(StreamHandler.isSearchEvidence({ type = "response.output_item.added",
        item = { type = "web_search_call" } }), "a Responses search call is a start")
    TestRunner:assertFalse(StreamHandler.hasCitation({ choices = { { delta = {
        annotations = { { type = "file_citation" } } } } } }), "another annotation type")
    TestRunner:assertFalse(StreamHandler.hasCitation({ choices = sentinel }), "null choices")
    TestRunner:assertFalse(StreamHandler.hasCitation({ choices = { { delta = sentinel } } }), "null delta")
    TestRunner:assertFalse(StreamHandler.isSearchEvidence({ candidates = { { groundingMetadata = sentinel } } }),
        "null grounding data")
    TestRunner:assertFalse(StreamHandler.isSearchEvidence(nil), "no event")
end)

--------------------------------------------------------------------------------
-- Test: Streaming Parser - DeepSeek's own web search (deepseek_web_search, PR #128)
-- Event shapes as DeepSeek sent them on 2026-11-30: call_started carries the
-- call's type, kind and action; call_completed carries status and sources and
-- NO type, kind or action.
--------------------------------------------------------------------------------

TestRunner:suite("Streaming Parser: DeepSeek server-side web search")

local DS_STARTED = {
    choices = { {
        index = 0,
        delta = {},
        server_tool_event = {
            type = "call_started",
            step = 0,
            call = {
                index = 0,
                id = "srvtoolu_s_00_961b",
                type = "deepseek_web_search",
                kind = "search",
                action = { type = "search", queries = { "Iceland population 2025", "Iceland population site:statice.is" } },
            },
        },
    } },
}
local DS_COMPLETED = {
    choices = { {
        index = 0,
        delta = {},
        server_tool_event = {
            type = "call_completed",
            step = 0,
            call = {
                index = 0,
                id = "srvtoolu_s_00_961b",
                status = "completed",
                sources = {
                    { type = "url", url = "https://statice.is/population", title = "Statistics Iceland", snippet = "..." },
                    { type = "url", url = "https://example.org/iceland", title = "Iceland" },
                },
            },
        },
    } },
}

TestRunner:test("call_started returns the web search marker", function()
    local content, reasoning = StreamHandler:extractContentFromSSE(DS_STARTED)
    TestRunner:assertEqual(content, "__WEB_SEARCH_START__", "should return marker")
    TestRunner:assertNil(reasoning, "no reasoning")
end)

TestRunner:test("call_completed and step_reasoning_done show nothing", function()
    local content, reasoning = StreamHandler:extractContentFromSSE(DS_COMPLETED)
    TestRunner:assertNil(content, "no content on the completed event")
    TestRunner:assertNil(reasoning, "no reasoning")
    content = StreamHandler:extractContentFromSSE({ choices = { { index = 0, delta = {},
        server_tool_event = { type = "step_reasoning_done", step = 0 } } } })
    TestRunner:assertNil(content, "the step marker is not a search start")
end)

TestRunner:test("a null server_tool_event is ignored (luajson sentinel)", function()
    local sentinel = function() end
    local content = StreamHandler:extractContentFromSSE({ choices = { {
        delta = { content = "text" }, server_tool_event = sentinel } } })
    TestRunner:assertEqual(content, "text", "the chunk's text")
end)

TestRunner:test("the closing chunk (empty content, citations, every call) is proof, not text", function()
    local closing = { choices = { { index = 0, finish_reason = "stop", delta = {
        content = "",
        annotations = { { type = "url_citation", url_citation = {
            url = "https://statice.is/population", title = "Statistics Iceland", start_index = 0, end_index = 7 } } },
        server_tool_calls = { { index = 0, calls = { DS_STARTED.choices[1].server_tool_event.call } } },
    } } } }
    local content = StreamHandler:extractContentFromSSE(closing)
    TestRunner:assertEqual(content, "__WEB_SEARCH_START__", "the marker (the poll loop reads it as proof)")
    TestRunner:assertTrue(StreamHandler.isSearchEvidence(closing), "proof of a search that ran")
end)

--------------------------------------------------------------------------------
-- Test: ModelConstraints.supportsWebSearch (UI gating source of truth)
--------------------------------------------------------------------------------

TestRunner:suite("Model Constraints: supportsWebSearch matrix")

-- Providers that support web search for ALL models
-- (zai joined 2026-07-25: web_search tool on the chat wire, verified live)
for _idx, p in ipairs({ "anthropic", "openrouter", "perplexity", "zai" }) do
    TestRunner:test(p .. " supports web search (any model)", function()
        TestRunner:assertTrue(
            ModelConstraints.supportsWebSearch(p, "any-model"),
            p .. " should support web search")
    end)
end

-- Gemini: only google_search-capable models
TestRunner:test("gemini-3.5-flash supports web search", function()
    TestRunner:assertTrue(
        ModelConstraints.supportsWebSearch("gemini", "gemini-3.5-flash"),
        "gemini-3.5-flash should support web search")
end)

TestRunner:test("gemini unsupported model does NOT support web search", function()
    TestRunner:assertFalse(
        ModelConstraints.supportsWebSearch("gemini", "gemini-2.0-flash"),
        "gemini-2.0-flash should NOT support web search")
end)

-- OpenAI: only Responses-capable models (gpt-5.x route to /v1/responses)
TestRunner:test("openai gpt-5.5 supports web search (Responses API)", function()
    TestRunner:assertTrue(
        ModelConstraints.supportsWebSearch("openai", "gpt-5.5"),
        "gpt-5.5 should support web search via Responses")
end)

TestRunner:test("openai gpt-5.4-mini supports web search (prefix match)", function()
    TestRunner:assertTrue(
        ModelConstraints.supportsWebSearch("openai", "gpt-5.4-mini"),
        "gpt-5.4-mini should support web search via Responses")
end)

TestRunner:test("openai unlisted model does NOT support web search", function()
    TestRunner:assertFalse(
        ModelConstraints.supportsWebSearch("openai", "gpt-4o"),
        "gpt-4o should NOT support web search")
end)

TestRunner:test("qwen supports web search (enable_search, 2026-08-15)", function()
    TestRunner:assertTrue(
        ModelConstraints.supportsWebSearch("qwen", "qwen3-max"),
        "qwen should support web search via DashScope enable_search")
end)

-- DeepSeek: its own web search on the flash ids only (PR #128; probed 2026-11-30:
-- deepseek-v4-pro refuses a request that declares the tool)
TestRunner:test("deepseek-flash supports web search (deepseek_web_search)", function()
    TestRunner:assertTrue(ModelConstraints.supportsWebSearch("deepseek", "deepseek-flash"),
        "deepseek-flash should support web search")
end)

TestRunner:test("the old name deepseek-v4-flash supports web search too", function()
    TestRunner:assertTrue(ModelConstraints.supportsWebSearch("deepseek", "deepseek-v4-flash"),
        "DeepSeek serves it as deepseek-flash and takes the tool there")
end)

TestRunner:test("deepseek-v4-pro does NOT support web search", function()
    TestRunner:assertFalse(ModelConstraints.supportsWebSearch("deepseek", "deepseek-v4-pro"),
        "DeepSeek refuses the tool on deepseek-v4-pro")
    TestRunner:assertFalse(ModelConstraints.supportsWebSearch("deepseek", "any-model"),
        "no family fallback: an unknown id must not declare a tool that fails the request")
end)

-- Providers WITHOUT web search (toggle is a no-op there) — root cause of issue #81
-- (qwen moved OUT 2026-08-15: DashScope enable_search wired in qwen.lua; kimi's
-- $web_search builtin is probed but unwired — it stays in this list until the
-- tool-loop integration lands. deepseek moved OUT 2026-11-30, PR #128.)
for _idx, p in ipairs({ "xai", "mistral", "groq",
                        "kimi", "together", "fireworks", "sambanova",
                        "cohere", "doubao", "ollama", "requesty" }) do
    TestRunner:test(p .. " does NOT support web search", function()
        TestRunner:assertFalse(
            ModelConstraints.supportsWebSearch(p, "any-model"),
            p .. " should NOT support web search")
    end)
end

TestRunner:test("nil provider returns false", function()
    TestRunner:assertFalse(ModelConstraints.supportsWebSearch(nil, "x"),
        "nil provider should be false")
end)

TestRunner:test("getWebSearchProvidersLabel lists supported providers (single source)", function()
    local label = ModelConstraints.getWebSearchProvidersLabel()
    for _idx, name in ipairs({ "Anthropic", "Gemini", "OpenAI", "Perplexity", "OpenRouter", "Z.AI", "DeepSeek" }) do
        TestRunner:assertNotNil(label:find(name, 1, true), name .. " should appear in label")
    end
end)

--------------------------------------------------------------------------------
-- Test: Request building - supported providers DO inject web search
--------------------------------------------------------------------------------

TestRunner:suite("Request building: Anthropic web_search tool")

local AnthropicRequest = require("anthropic_request")

TestRunner:test("Anthropic adds web_search tool when enabled", function()
    local body = AnthropicRequest:build({
        model = "claude-sonnet-4-6",
        messages = { { role = "user", content = "hi" } },
        features = { enable_web_search = true },
    })
    TestRunner:assertNotNil(body.tools, "tools should be present")
    TestRunner:assertEqual(body.tools[1].type, "web_search_20250305", "web_search tool injected")
end)

TestRunner:test("Anthropic omits web_search tool when disabled", function()
    local body = AnthropicRequest:build({
        model = "claude-sonnet-4-6",
        messages = { { role = "user", content = "hi" } },
        features = { enable_web_search = false },
    })
    TestRunner:assertNil(body.tools, "tools should NOT be present")
end)

TestRunner:suite("Request building: Gemini grounding (gated)")

local GeminiHandler = require("gemini")

TestRunner:test("Gemini adds googleSearch for supported model", function()
    local result = GeminiHandler:buildRequestBody({ { role = "user", content = "hi" } }, {
        api_key = "test-key",
        model = "gemini-3.5-flash",
        api_params = {},
        features = { enable_web_search = true },
    })
    TestRunner:assertNotNil(result.body.tools, "tools should be present for capable model")
    TestRunner:assertNotNil(result.body.tools[1].googleSearch, "googleSearch grounding injected")
end)

TestRunner:test("Gemini skips grounding for unsupported model", function()
    local result = GeminiHandler:buildRequestBody({ { role = "user", content = "hi" } }, {
        api_key = "test-key",
        model = "gemini-2.0-flash",
        api_params = {},
        features = { enable_web_search = true },
    })
    TestRunner:assertNil(result.body.tools, "tools should NOT be present for unsupported model")
end)

TestRunner:suite("Request building: Z.AI web_search tool (chat wire)")

local ZaiHandler = require("zai")

TestRunner:test("Z.AI adds web_search tool when enabled (features fallback)", function()
    local result = ZaiHandler:buildRequestBody({ { role = "user", content = "hi" } }, {
        api_key = "test-key",
        model = "glm-5.2",
        api_params = {},
        features = { enable_web_search = true },
    })
    TestRunner:assertNotNil(result.body.tools, "tools should be present")
    TestRunner:assertEqual(result.body.tools[1].type, "web_search", "web_search tool injected")
    TestRunner:assertTrue(result.body.tools[1].web_search.search_result,
        "search_result=true (needed for the provenance results array)")
    TestRunner:assertEqual(result.body.tools[1].web_search.search_engine, "search_pro_jina",
        "international engine by default (search_std returns Chinese SEO junk)")
    TestRunner:assertNil(result.body.tools[1].web_search.count, "standard effort sends no count")
end)

TestRunner:test("Z.AI search engine setting overrides the default", function()
    local result = ZaiHandler:buildRequestBody({ { role = "user", content = "hi" } }, {
        api_key = "test-key",
        model = "glm-5.2",
        api_params = {},
        features = { enable_web_search = true, zai_search_engine = "search_pro_quark" },
    })
    TestRunner:assertEqual(result.body.tools[1].web_search.search_engine, "search_pro_quark",
        "zai_search_engine setting respected")
end)

TestRunner:test("Z.AI effort dial: light -> count=3, thorough -> content_size=high", function()
    local light = ZaiHandler:buildRequestBody({ { role = "user", content = "hi" } }, {
        api_key = "test-key", model = "glm-5.2", api_params = {},
        features = { enable_web_search = true, web_search_effort = "light" },
    })
    TestRunner:assertEqual(light.body.tools[1].web_search.count, 3, "light caps results at 3")
    local thorough = ZaiHandler:buildRequestBody({ { role = "user", content = "hi" } }, {
        api_key = "test-key", model = "glm-5.2", api_params = {},
        features = { enable_web_search = true, web_search_effort = "thorough" },
    })
    TestRunner:assertNil(thorough.body.tools[1].web_search.count,
        "thorough sends no count (>10 clamps silently - can't raise)")
    TestRunner:assertEqual(thorough.body.tools[1].web_search.content_size, "high",
        "thorough asks for fuller snippets")
end)

TestRunner:test("Z.AI top-level override wins over global (layering)", function()
    local result = ZaiHandler:buildRequestBody({ { role = "user", content = "hi" } }, {
        api_key = "test-key",
        model = "glm-5.2",
        enable_web_search = false,
        api_params = {},
        features = { enable_web_search = true },
    })
    TestRunner:assertNil(result.body.tools, "override-off must beat global-on")
end)

TestRunner:test("Z.AI omits web_search tool when off", function()
    local result = ZaiHandler:buildRequestBody({ { role = "user", content = "hi" } }, {
        api_key = "test-key",
        model = "glm-5.2",
        api_params = {},
        features = {},
    })
    TestRunner:assertNil(result.body.tools, "tools should NOT be present")
end)

TestRunner:test("Z.AI web tool coexists with thinking param", function()
    local result = ZaiHandler:buildRequestBody({ { role = "user", content = "hi" } }, {
        api_key = "test-key",
        model = "glm-5.2",
        api_params = { zai_thinking = { type = "enabled" } },
        features = { enable_web_search = true },
    })
    TestRunner:assertNotNil(result.body.thinking, "thinking kept")
    TestRunner:assertEqual(result.body.tools[1].type, "web_search", "web tool kept")
end)

-- DeepSeek's own web search (PR #128). The tool is declared on the flash ids
-- only, and `thinking` is whatever the reasoning resolver decided, as on every
-- other provider: DeepSeek gives its quick search with thinking off and its
-- "deep thinking search" with thinking on (its default).
TestRunner:suite("Request building: DeepSeek deepseek_web_search (chat wire)")

local DeepSeekHandler = require("deepseek")
local DS_MESSAGES = { { role = "user", content = "hi" } }

TestRunner:test("DeepSeek declares deepseek_web_search when web search is on", function()
    local result = DeepSeekHandler:buildRequestBody(DS_MESSAGES, {
        api_key = "test-key",
        model = "deepseek-flash",
        api_params = {},
        features = { enable_web_search = true },
    })
    TestRunner:assertNotNil(result.body.tools, "tools should be present")
    TestRunner:assertEqual(#result.body.tools, 1, "one tool")
    TestRunner:assertEqual(result.body.tools[1].type, "deepseek_web_search", "DeepSeek's own tool")
    TestRunner:assertNil(result.body.tool_choice, "no tool_choice (naming the tool is refused)")
    TestRunner:assertNil(result.body.thinking, "nothing set for reasoning: thinking is not sent")
end)

TestRunner:test("DeepSeek web search leaves the reader's reasoning as set", function()
    for _idx, state in ipairs({ "enabled", "disabled" }) do
        local result = DeepSeekHandler:buildRequestBody(DS_MESSAGES, {
            api_key = "test-key",
            model = "deepseek-flash",
            api_params = { deepseek_thinking = { type = state } },
            features = { enable_web_search = true },
        })
        TestRunner:assertEqual(result.body.thinking.type, state, "thinking " .. state .. " is sent as set")
        TestRunner:assertEqual(result.body.tools[1].type, "deepseek_web_search", "the tool beside it")
    end
end)

TestRunner:test("DeepSeek declares nothing when web search is off", function()
    local result = DeepSeekHandler:buildRequestBody(DS_MESSAGES, {
        api_key = "test-key",
        model = "deepseek-flash",
        api_params = {},
        features = {},
    })
    TestRunner:assertNil(result.body.tools, "tools should NOT be present")
end)

TestRunner:test("DeepSeek declares nothing on deepseek-v4-pro (it refuses the request)", function()
    local result = DeepSeekHandler:buildRequestBody(DS_MESSAGES, {
        api_key = "test-key",
        model = "deepseek-v4-pro",
        api_params = {},
        features = { enable_web_search = true },
    })
    TestRunner:assertNil(result.body.tools, "no tool on deepseek-v4-pro")
end)

TestRunner:test("DeepSeek declares the tool on the old name and on the default model", function()
    local old = DeepSeekHandler:buildRequestBody(DS_MESSAGES, {
        api_key = "test-key",
        model = "deepseek-v4-flash",
        api_params = {},
        features = { enable_web_search = true },
    })
    TestRunner:assertEqual(old.body.tools[1].type, "deepseek_web_search", "deepseek-v4-flash takes it")
    local default = DeepSeekHandler:buildRequestBody(DS_MESSAGES, {
        api_key = "test-key",
        api_params = {},
        features = { enable_web_search = true },
    })
    TestRunner:assertEqual(default.body.model, "deepseek-flash", "the default model")
    TestRunner:assertEqual(default.body.tools[1].type, "deepseek_web_search", "no model in the config")
end)

TestRunner:test("DeepSeek: the request's own web decision wins over the global one", function()
    local off = DeepSeekHandler:buildRequestBody(DS_MESSAGES, {
        api_key = "test-key",
        model = "deepseek-flash",
        enable_web_search = false,
        api_params = {},
        features = { enable_web_search = true },
    })
    TestRunner:assertNil(off.body.tools, "off for this request beats the global on")
    local on = DeepSeekHandler:buildRequestBody(DS_MESSAGES, {
        api_key = "test-key",
        model = "deepseek-flash",
        enable_web_search = true,
        api_params = {},
        features = {},
    })
    TestRunner:assertEqual(on.body.tools[1].type, "deepseek_web_search", "on for this request (the Web chip)")
end)

-- DeepSeek refuses client tools beside its web tool unless it is thinking
-- (probed 2026-11-30), and a book-tools round runs with thinking off.
TestRunner:test("DeepSeek: a book-tools round carries the book tools alone", function()
    local result = DeepSeekHandler:buildRequestBody(DS_MESSAGES, {
        api_key = "test-key",
        model = "deepseek-flash",
        api_params = { deepseek_thinking = { type = "enabled" } },
        features = { enable_web_search = true },
        tools = {
            mode = "ANY",
            specs = { { name = "toc", description = "contents", parameters = { type = "object", properties = {} } } },
        },
    })
    TestRunner:assertEqual(#result.body.tools, 1, "one tool")
    TestRunner:assertEqual(result.body.tools[1].type, "function", "the book tool")
    TestRunner:assertEqual(result.body.tool_choice, "required", "the forced lookup")
    TestRunner:assertEqual(result.body.thinking.type, "disabled", "thinking off in a tools round, as before")
end)

--------------------------------------------------------------------------------
-- Test: DeepSeek whole (not streamed) answers: the web search's record
-- message.server_tool_calls and message.annotations, as DeepSeek sent them on
-- 2026-11-30 (cut to two sources)
--------------------------------------------------------------------------------

TestRunner:suite("Response Parser: DeepSeek web search (server_tool_calls)")

TestRunner:test("a searched answer reports the queries and the sources", function()
    local response = {
        model = "deepseek-flash",
        choices = { {
            index = 0,
            finish_reason = "stop",
            message = {
                role = "assistant",
                content = "397,710 ",
                annotations = { { type = "url_citation", url_citation = {
                    url = "https://www.statice.is/population-q3", title = "Statistics Iceland: the third quarter",
                    start_index = 0, end_index = 7 } } },
                server_tool_calls = { { index = 0, calls = { {
                    index = 0,
                    id = "srvtoolu_s_00_a1",
                    type = "deepseek_web_search",
                    kind = "search",
                    action = { type = "search", queries = { "Iceland population 2026", "Iceland population live count 2026" } },
                    status = "completed",
                    sources = {
                        { type = "url", url = "https://www.statice.is/population-q3", title = "Statistics Iceland: the third quarter" },
                        { type = "url", url = "https://example.org/iceland", title = "Iceland" },
                    },
                } } } },
            },
        } },
    }
    local success, content, reasoning, web = ResponseParser:parseResponse(response, "deepseek")
    TestRunner:assertTrue(success, "parsed")
    TestRunner:assertEqual(content, "397,710 ", "the answer, no citation marks added")
    TestRunner:assertNil(reasoning, "no reasoning")
    TestRunner:assertEqual(type(web), "table", "a provenance table")
    TestRunner:assertEqual(web.web_search, true, "a search was used")
    TestRunner:assertEqual(#web.queries, 2, "both queries")
    TestRunner:assertEqual(#web.sources, 2, "both results, the cited one once")
    TestRunner:assertEqual(web.sources[1].title, "Statistics Iceland: the third quarter", "title kept")
end)

TestRunner:test("a deep search's opened page is a source", function()
    local response = { choices = { { finish_reason = "stop", message = {
        role = "assistant",
        reasoning_content = "I have enough to answer.",
        content = "The tower is 330 metres tall.",
        server_tool_calls = {
            { index = 0, reasoning_content = "", calls = { {
                index = 0, type = "deepseek_web_search", kind = "deep_search",
                action = { type = "search", queries = { "Eiffel Tower height" } },
                status = "completed",
                sources = { { type = "url", url = "https://example.com/tower", title = "The tower" } },
            } } },
            { index = 1, reasoning_content = "Open the official page.", calls = { {
                index = 0, type = "deepseek_web_search", kind = "deep_search",
                action = { type = "open_page", url = "https://www.toureiffel.paris/en/key-figures" },
                status = "completed",
                page = { url = "https://www.toureiffel.paris/en/key-figures", title = "Key figures" },
            } } },
        },
    } } } }
    local success, content, reasoning, web = ResponseParser:parseResponse(response, "deepseek")
    TestRunner:assertTrue(success, "parsed")
    TestRunner:assertEqual(content, "The tower is 330 metres tall.", "the answer")
    TestRunner:assertEqual(reasoning, "I have enough to answer.", "the last step's thinking")
    TestRunner:assertEqual(#web.queries, 1, "the search's query")
    TestRunner:assertEqual(#web.sources, 2, "the result and the opened page")
    TestRunner:assertEqual(web.sources[2].url, "https://www.toureiffel.paris/en/key-figures", "the page")
end)

TestRunner:test("an answer without a search reports none, null fields included", function()
    local sentinel = function() end
    local plain = { choices = { { finish_reason = "stop", message = { role = "assistant", content = "Hello." } } } }
    local _ok, _content, _reasoning, web = ResponseParser:parseResponse(plain, "deepseek")
    TestRunner:assertNil(web, "no search, no flag")
    local nulls = { choices = { { finish_reason = "stop", message = {
        role = "assistant", content = "Hello.", server_tool_calls = sentinel, annotations = sentinel } } } }
    local ok, content, _r, web2 = ResponseParser:parseResponse(nulls, "deepseek")
    TestRunner:assertTrue(ok, "parsed")
    TestRunner:assertEqual(content, "Hello.", "the answer")
    TestRunner:assertNil(web2, "null fields are no search")
    local failed = { choices = { { finish_reason = "stop", message = { role = "assistant", content = "Sorry.",
        server_tool_calls = { { index = 0, calls = { { index = 0, type = "deepseek_web_search", kind = "search",
            action = { type = "search", queries = sentinel }, status = "failed", error = { code = "unavailable" } } } } } } } } }
    local _ok3, _c3, _r3, web3 = ResponseParser:parseResponse(failed, "deepseek")
    TestRunner:assertEqual(web3, true, "a call without queries or results still says a search ran")
end)

--------------------------------------------------------------------------------
-- Test: Web search effort dial (report 3(a)) — per-provider wire mappings
--------------------------------------------------------------------------------

TestRunner:suite("Effort dial: Anthropic max_uses")

local AnthropicRequestDial = require("anthropic_request")

local function anthropicTools(features)
    local body = AnthropicRequestDial:build({
        model = "claude-sonnet-4-6",
        messages = { { role = "user", content = "hi" } },
        features = features,
    })
    return body.tools and body.tools[1]
end

TestRunner:test("default (standard) maps to max_uses 5", function()
    local tool = anthropicTools({ enable_web_search = true })
    TestRunner:assertEqual(tool.max_uses, 5)
end)

TestRunner:test("light maps to max_uses 2", function()
    local tool = anthropicTools({ enable_web_search = true, web_search_effort = "light" })
    TestRunner:assertEqual(tool.max_uses, 2)
end)

TestRunner:test("thorough maps to max_uses 10", function()
    local tool = anthropicTools({ enable_web_search = true, web_search_effort = "thorough" })
    TestRunner:assertEqual(tool.max_uses, 10)
end)

TestRunner:test("legacy web_search_max_uses wins over the dial", function()
    local tool = anthropicTools({ enable_web_search = true,
        web_search_effort = "light", web_search_max_uses = 7 })
    TestRunner:assertEqual(tool.max_uses, 7, "configuration.lua power-user value respected")
end)

TestRunner:suite("Effort dial: OpenRouter web plugin")

TestRunner:test("standard keeps the plain :online suffix, no plugins", function()
    local result = OpenRouterHandler:customizeRequestBody({ model = "openai/gpt-4" },
        { features = { enable_web_search = true, web_search_effort = "standard" } })
    TestRunner:assertEqual(result.model, "openai/gpt-4:online")
    TestRunner:assertNil(result.plugins)
end)

TestRunner:test("light uses the web plugin with max_results 3, no suffix", function()
    local result = OpenRouterHandler:customizeRequestBody({ model = "openai/gpt-4" },
        { features = { enable_web_search = true, web_search_effort = "light" } })
    TestRunner:assertEqual(result.model, "openai/gpt-4", "no :online when plugin used")
    TestRunner:assertEqual(result.plugins[1].id, "web")
    TestRunner:assertEqual(result.plugins[1].max_results, 3)
end)

TestRunner:test("thorough uses max_results 10 and strips a baked-in suffix", function()
    local result = OpenRouterHandler:customizeRequestBody({ model = "openai/gpt-4:online" },
        { features = { enable_web_search = true, web_search_effort = "thorough" } })
    TestRunner:assertEqual(result.model, "openai/gpt-4", "baked :online stripped")
    TestRunner:assertEqual(result.plugins[1].max_results, 10)
end)

TestRunner:test("web search off emits no plugins regardless of dial", function()
    local result = OpenRouterHandler:customizeRequestBody({ model = "openai/gpt-4" },
        { features = { enable_web_search = false, web_search_effort = "thorough" } })
    TestRunner:assertEqual(result.model, "openai/gpt-4")
    TestRunner:assertNil(result.plugins)
end)

TestRunner:suite("Effort dial: Perplexity search_context_size (Agent API web_search tool)")

local PerplexityHandler = require("perplexity")

local function perplexityBody(model, features)
    return PerplexityHandler:buildRequestBody({ { role = "user", content = "q" } },
        { model = model, api_key = "k", features = features }).body
end

TestRunner:test("standard on a preset sends no tools (the preset's own search)", function()
    TestRunner:assertNil(perplexityBody("fast", { web_search_effort = "standard" }).tools)
end)

TestRunner:test("light sends search_context_size low", function()
    local body = perplexityBody("fast", { web_search_effort = "light" })
    TestRunner:assertEqual(body.tools[1].type, "web_search")
    TestRunner:assertEqual(body.tools[1].search_context_size, "low")
end)

TestRunner:test("thorough sends search_context_size high", function()
    TestRunner:assertEqual(perplexityBody("fast", { web_search_effort = "thorough" }).tools[1].search_context_size, "high")
end)

TestRunner:test("a direct model rides the search preset: standard sends no tool", function()
    local body = perplexityBody("perplexity/sonar", { web_search_effort = "standard" })
    TestRunner:assertEqual(body.model, "perplexity/sonar")
    TestRunner:assertEqual(body.preset, "fast", "the preset brings the search")
    TestRunner:assertNil(body.tools)
    TestRunner:assertEqual(perplexityBody("perplexity/sonar", { web_search_effort = "thorough" }).tools[1].search_context_size,
        "high")
end)

TestRunner:test("web search off sends no tool, whatever the dial", function()
    local body = perplexityBody("fast", { enable_web_search = false, web_search_effort = "thorough" })
    TestRunner:assertNil(body.tools)
    TestRunner:assertNil(body.preset, "a preset always searches, so off leaves it")
end)

--------------------------------------------------------------------------------
-- Test: Web-search provenance (sources/queries in the web_search slot)
--------------------------------------------------------------------------------

TestRunner:suite("Response Parser: web-search provenance (sources/queries)")

TestRunner:test("Anthropic captures queries and result URLs", function()
    local response = {
        content = {
            { type = "server_tool_use", name = "web_search", input = { query = "moby dick reviews" } },
            { type = "web_search_tool_result", content = {
                { type = "web_search_result", url = "https://example.com/a", title = "Review A" },
                { type = "web_search_result", url = "https://example.com/b", title = "Review B" },
                { type = "web_search_result", url = "https://example.com/a", title = "Dup" },
            } },
            { type = "text", text = "The reviews say..." },
        },
    }
    local success, content, _r, prov = ResponseParser:parseResponse(response, "anthropic")
    TestRunner:assertTrue(success, "parse succeeds")
    TestRunner:assertEqual(content, "The reviews say...", "content extracted")
    TestRunner:assertEqual(type(prov), "table", "provenance table returned")
    TestRunner:assertTrue(prov.web_search, "web_search flag set")
    TestRunner:assertEqual(#prov.sources, 2, "sources deduped by URL")
    TestRunner:assertEqual(prov.sources[1].title, "Review A", "title captured")
    TestRunner:assertEqual(prov.queries[1], "moby dick reviews", "query captured")
end)

TestRunner:test("Anthropic search without result details collapses to true", function()
    local response = {
        content = {
            { type = "server_tool_use", name = "web_search" },
            { type = "text", text = "Answer." },
        },
    }
    local _s, _c, _r, prov = ResponseParser:parseResponse(response, "anthropic")
    TestRunner:assertEqual(prov, true, "bare true when no sources/queries captured")
end)

TestRunner:test("Gemini captures grounding chunks and queries", function()
    local response = {
        candidates = { {
            content = { parts = { { text = "Grounded answer" } } },
            groundingMetadata = {
                webSearchQueries = { "whale symbolism" },
                groundingChunks = {
                    { web = { uri = "https://g.example/1", title = "site-one.com" } },
                    { web = { uri = "https://g.example/2", title = "site-two.com" } },
                },
            },
        } },
    }
    local success, _c, _r, prov = ResponseParser:parseResponse(response, "gemini")
    TestRunner:assertTrue(success, "parse succeeds")
    TestRunner:assertEqual(type(prov), "table", "provenance table returned")
    TestRunner:assertEqual(#prov.sources, 2, "grounding chunks become sources")
    TestRunner:assertEqual(prov.sources[2].url, "https://g.example/2", "uri mapped to url")
    TestRunner:assertEqual(prov.queries[1], "whale symbolism", "search query captured")
end)

TestRunner:test("OpenRouter captures url_citation annotations", function()
    local response = {
        choices = { { message = {
            content = "Cited answer",
            annotations = {
                { type = "url_citation", url_citation = { url = "https://exa.example/x", title = "Exa X" } },
            },
        } } },
    }
    local success, _c, _r, prov = ResponseParser:parseResponse(response, "openrouter")
    TestRunner:assertTrue(success, "parse succeeds")
    TestRunner:assertEqual(type(prov), "table", "provenance table returned")
    TestRunner:assertEqual(prov.sources[1].url, "https://exa.example/x", "annotation url captured")
    TestRunner:assertEqual(prov.sources[1].title, "Exa X", "annotation title captured")
end)

local function pplxAnswer(text)
    return { type = "message", role = "assistant", status = "completed",
        content = { { type = "output_text", text = text } } }
end

TestRunner:test("Perplexity search_results items become titled sources", function()
    local response = { status = "completed", output = {
        { type = "search_results", queries = { "q one" },
          results = { { id = 1, url = "https://p.example/1", title = "Titled One" } } },
        pplxAnswer("Agent answer"),
    } }
    local success, _c, _r, prov = ResponseParser:parseResponse(response, "perplexity")
    TestRunner:assertTrue(success, "parse succeeds")
    TestRunner:assertEqual(type(prov), "table", "provenance table returned")
    TestRunner:assertEqual(#prov.sources, 1, "one source")
    TestRunner:assertEqual(prov.sources[1].title, "Titled One", "title captured")
    TestRunner:assertEqual(prov.queries[1], "q one", "query captured")
end)

TestRunner:test("Perplexity without any results reports NO search (honest provenance)", function()
    -- A web-off request goes to a model without tools: nothing came back, so
    -- nothing may claim a search happened. An empty results item is no search either.
    local response = { status = "completed", output = {
        { type = "search_results", results = {} }, pplxAnswer("Agent answer"),
    } }
    local _s, _c, _r, prov = ResponseParser:parseResponse(response, "perplexity")
    TestRunner:assertNil(prov, "no search artifacts -> web_search_used nil")
end)

TestRunner:test("Z.AI captures web_search result links", function()
    local response = {
        choices = { { message = { content = "GLM answer" } } },
        web_search = {
            { title = "Zhipu Result", link = "https://z.example/1" },
        },
    }
    local _s, _c, _r, prov = ResponseParser:parseResponse(response, "zai")
    TestRunner:assertEqual(type(prov), "table", "provenance table returned")
    TestRunner:assertEqual(prov.sources[1].url, "https://z.example/1", "link mapped to url")
end)

--------------------------------------------------------------------------------
-- Test: Streaming source harvest (StreamHandler.harvestWebSources)
--------------------------------------------------------------------------------

TestRunner:suite("Streaming: web source harvest")

local function newProv()
    return { sources = {}, queries = {}, seen = {} }
end

TestRunner:test("harvests Anthropic web_search_tool_result blocks", function()
    local prov = newProv()
    StreamHandler.harvestWebSources({
        type = "content_block_start",
        content_block = { type = "web_search_tool_result", content = {
            { type = "web_search_result", url = "https://a.example", title = "A" },
        } },
    }, prov)
    TestRunner:assertEqual(#prov.sources, 1, "source harvested")
    TestRunner:assertEqual(prov.sources[1].title, "A", "title harvested")
end)

TestRunner:test("harvests Gemini grounding metadata and dedupes across events", function()
    local prov = newProv()
    local event = {
        candidates = { {
            groundingMetadata = {
                webSearchQueries = { "q1" },
                groundingChunks = { { web = { uri = "https://g.example", title = "G" } } },
            },
        } },
    }
    StreamHandler.harvestWebSources(event, prov)
    StreamHandler.harvestWebSources(event, prov)  -- repeated chunk in later event
    TestRunner:assertEqual(#prov.sources, 1, "sources deduped across events")
    TestRunner:assertEqual(#prov.queries, 1, "queries deduped across events")
end)

TestRunner:test("harvests Z.AI web_search array from the final chunk", function()
    local prov = newProv()
    local final_chunk = {
        choices = { { index = 0, finish_reason = "stop", delta = { role = "assistant", content = "" } } },
        usage = { prompt_tokens = 2814, completion_tokens = 28 },
        web_search = {
            { refer = "ref_1", title = "KOReader", link = "http://koreader.rocks/",
              content = "KOReader is a document viewer...", media = "", icon = "" },
            { refer = "ref_2", title = "Releases", link = "https://github.com/koreader/koreader/releases" },
        },
    }
    StreamHandler.harvestWebSources(final_chunk, prov)
    StreamHandler.harvestWebSources(final_chunk, prov)  -- repeated event must dedupe
    TestRunner:assertEqual(#prov.sources, 2, "both results harvested, deduped")
    TestRunner:assertEqual(prov.sources[1].url, "http://koreader.rocks/", "link field mapped to url")
    TestRunner:assertEqual(prov.sources[1].title, "KOReader", "title harvested")
end)

TestRunner:test("harvests OpenRouter delta annotations", function()
    local prov = newProv()
    StreamHandler.harvestWebSources({
        choices = { { delta = { annotations = {
            { type = "url_citation", url_citation = { url = "https://o.example", title = "O" } },
        } } } },
    }, prov)
    TestRunner:assertEqual(#prov.sources, 1, "annotation source harvested")
end)

TestRunner:test("harvests DeepSeek's search events, once each with the closing chunk", function()
    local prov = newProv()
    StreamHandler.harvestWebSources(DS_STARTED, prov)
    TestRunner:assertEqual(#prov.queries, 2, "the queries come with call_started")
    TestRunner:assertEqual(#prov.sources, 0, "no results yet")
    StreamHandler.harvestWebSources(DS_COMPLETED, prov)
    TestRunner:assertEqual(#prov.sources, 2, "the results come with call_completed")
    TestRunner:assertEqual(prov.sources[1].title, "Statistics Iceland", "title kept")
    -- the closing chunk lists every call again and carries the citations
    StreamHandler.harvestWebSources({ choices = { { finish_reason = "stop", delta = {
        content = "",
        annotations = { { type = "url_citation", url_citation = {
            url = "https://statice.is/population", title = "Statistics Iceland" } } },
        server_tool_calls = { { index = 0, calls = { {
            index = 0, type = "deepseek_web_search", kind = "search", status = "completed",
            action = { type = "search", queries = { "Iceland population 2025", "Iceland population site:statice.is" } },
            sources = DS_COMPLETED.choices[1].server_tool_event.call.sources,
        } } } },
    } } } }, prov)
    TestRunner:assertEqual(#prov.queries, 2, "no query twice")
    TestRunner:assertEqual(#prov.sources, 2, "no source twice")
end)

TestRunner:test("harvests a page DeepSeek's deep search opened, and the closing chunk alone", function()
    local prov = newProv()
    StreamHandler.harvestWebSources({ choices = { { delta = {}, server_tool_event = {
        type = "call_completed", step = 1,
        call = { index = 0, status = "completed",
            page = { url = "https://www.toureiffel.paris/en/key-figures", title = "Key figures" } },
    } } } }, prov)
    TestRunner:assertEqual(#prov.sources, 1, "the opened page is a source")
    -- a stream whose events were missed still yields everything from the closing chunk
    local late = newProv()
    StreamHandler.harvestWebSources({ choices = { { finish_reason = "stop", delta = {
        content = "",
        server_tool_calls = { { index = 0, calls = { {
            index = 0, type = "deepseek_web_search", kind = "search", status = "completed",
            action = { type = "search", queries = { "q" } },
            sources = { { type = "url", url = "https://a.example", title = "A" } },
        } } } },
    } } } }, late)
    TestRunner:assertEqual(#late.queries, 1, "query from the closing chunk")
    TestRunner:assertEqual(#late.sources, 1, "source from the closing chunk")
end)

TestRunner:test("harvests Perplexity search_results", function()
    local prov = newProv()
    StreamHandler.harvestWebSources({
        search_results = { { url = "https://p.example", title = "P" } },
    }, prov)
    TestRunner:assertEqual(#prov.sources, 1, "search_results harvested")
end)

TestRunner:test("harvests the Perplexity Agent API search events", function()
    local prov = newProv()
    StreamHandler.harvestWebSources({ type = "response.reasoning.search_queries",
        queries = { "novel first edition" }, thought = "Searching the web..." }, prov)
    StreamHandler.harvestWebSources({ type = "response.reasoning.search_results",
        results = { { id = 1, url = "https://a.example/1", title = "A" } } }, prov)
    StreamHandler.harvestWebSources({ type = "response.reasoning.fetch_url_results",
        contents = { { url = "https://b.example/page", title = "B", snippet = "x" } } }, prov)
    -- the terminal event carries the same results again: no duplicates
    StreamHandler.harvestWebSources({ type = "response.completed", response = { output = {
        { type = "search_results", queries = { "novel first edition" },
          results = { { id = 1, url = "https://a.example/1", title = "A" } } },
    } } }, prov)
    TestRunner:assertEqual(#prov.queries, 1, "query once")
    TestRunner:assertEqual(#prov.sources, 2, "search result + fetched page, once each")
    TestRunner:assertEqual(prov.sources[1].title, "A", "title kept")
end)

TestRunner:test("a Perplexity search start shows the searching status", function()
    local content = StreamHandler:extractContentFromSSE({ type = "response.reasoning.search_queries",
        queries = { "q" } })
    TestRunner:assertEqual(content, "__WEB_SEARCH_START__")
    TestRunner:assertNil((StreamHandler:extractContentFromSSE({ type = "response.reasoning.started" })),
        "lifecycle events show nothing")
end)

TestRunner:test("tolerates luajson null sentinels and junk shapes", function()
    local prov = newProv()
    local sentinel = function() end  -- luajson decodes JSON null to a truthy function
    StreamHandler.harvestWebSources({
        type = "content_block_start",
        content_block = { type = "web_search_tool_result", content = sentinel },
        candidates = { { groundingMetadata = sentinel } },
        choices = { { delta = sentinel } },
        search_results = { sentinel, { url = 42, title = "bad" } },
    }, prov)
    TestRunner:assertEqual(#prov.sources, 0, "no sources from junk")
    TestRunner:assertEqual(#prov.queries, 0, "no queries from junk")
end)

--------------------------------------------------------------------------------
-- Test: Pre-search prose assembly (report 3(b) — segments + inline marker)
--------------------------------------------------------------------------------

TestRunner:suite("Anthropic assembly: pre-search prose segments")

local MARKER = ResponseParser.WEB_SEARCH_MARKER
local LONG_PROSE = "Fanon is first mentioned on page 28, in the introductory chapter, "
    .. "where Said lists him among the pivotal anticolonial thinkers."

TestRunner:test("substantive pre-search prose is kept behind the marker", function()
    local response = {
        content = {
            { type = "text", text = LONG_PROSE },
            { type = "server_tool_use", name = "web_search", input = { query = "fanon parents" } },
            { type = "web_search_tool_result", content = {
                { type = "web_search_result", url = "https://w.example", title = "W" } } },
            { type = "text", text = "His father was Félix Casimir Fanon." },
        },
    }
    local success, content = ResponseParser:parseResponse(response, "anthropic")
    TestRunner:assertTrue(success, "parse succeeds")
    TestRunner:assertContains(content, LONG_PROSE)
    TestRunner:assertContains(content, MARKER)
    TestRunner:assertContains(content, "Félix Casimir Fanon")
    TestRunner:assertTrue(content:find(LONG_PROSE, 1, true) < content:find(MARKER, 1, true),
        "pre-search prose comes before the marker")
end)

TestRunner:test("short pre-search filler is dropped, no marker", function()
    local response = {
        content = {
            { type = "text", text = "Let me search the web." },
            { type = "server_tool_use", name = "web_search" },
            { type = "web_search_tool_result", content = {} },
            { type = "text", text = "The answer is 42." },
        },
    }
    local _s, content = ResponseParser:parseResponse(response, "anthropic")
    TestRunner:assertEqual(content, "The answer is 42.", "filler dropped, clean answer")
end)

TestRunner:test("search before any prose leaves no leading marker", function()
    local response = {
        content = {
            { type = "server_tool_use", name = "web_search" },
            { type = "web_search_tool_result", content = {} },
            { type = "text", text = "Straight answer after searching." },
        },
    }
    local _s, content = ResponseParser:parseResponse(response, "anthropic")
    TestRunner:assertEqual(content, "Straight answer after searching.")
end)

TestRunner:test("prose between two searches is preserved with two markers", function()
    local response = {
        content = {
            { type = "text", text = LONG_PROSE },
            { type = "server_tool_use", name = "web_search" },
            { type = "web_search_tool_result", content = {} },
            { type = "text", text = LONG_PROSE .. " (second angle, still substantive prose here)" },
            { type = "server_tool_use", name = "web_search" },
            { type = "web_search_tool_result", content = {} },
            { type = "text", text = "Final synthesis." },
        },
    }
    local _s, content = ResponseParser:parseResponse(response, "anthropic")
    local _, marker_count = content:gsub(MARKER:gsub("%p", "%%%0"), "")
    TestRunner:assertEqual(marker_count, 2, "one marker per search burst")
    TestRunner:assertContains(content, "Final synthesis.")
end)

TestRunner:test("trailing search without prose leaves no dangling marker", function()
    local response = {
        content = {
            { type = "text", text = LONG_PROSE },
            { type = "server_tool_use", name = "web_search" },
            { type = "web_search_tool_result", content = {} },
        },
    }
    local _s, content = ResponseParser:parseResponse(response, "anthropic")
    TestRunner:assertEqual(content, LONG_PROSE, "no trailing marker")
end)

TestRunner:suite("Streaming: closeSearchSegment")

TestRunner:test("substantive buffer gets the marker appended", function()
    local buffer = { LONG_PROSE:sub(1, 60), LONG_PROSE:sub(61) }
    local next_start = StreamHandler.closeSearchSegment(buffer, 1, "WEB_SEARCH_MARKER")
    TestRunner:assertEqual(#buffer, 1, "the segment is one entry, its mark under it")
    TestRunner:assertEqual(buffer[1], LONG_PROSE .. "\n\n" .. MARKER .. "\n\n")
    TestRunner:assertEqual(next_start, 2, "next segment starts after the marker")
end)

TestRunner:test("filler buffer is truncated back, no marker", function()
    local buffer = { "Let me ", "search the web." }
    local next_start = StreamHandler.closeSearchSegment(buffer, 1, "WEB_SEARCH_MARKER")
    TestRunner:assertEqual(#buffer, 0, "filler removed")
    TestRunner:assertEqual(next_start, 1, "segment start reset")
end)

TestRunner:test("only the current segment is considered", function()
    local buffer = { LONG_PROSE, "\n\n" .. MARKER .. "\n\n", "Short tail." }
    local next_start = StreamHandler.closeSearchSegment(buffer, 3, "WEB_SEARCH_MARKER")
    TestRunner:assertEqual(#buffer, 2, "only the short tail segment dropped")
    TestRunner:assertEqual(buffer[1], LONG_PROSE, "earlier kept segment untouched")
    TestRunner:assertEqual(next_start, 3)
end)

TestRunner:test("a lookup in the open text has a mark of its own", function()
    local buffer = { LONG_PROSE }
    StreamHandler.closeSearchSegment(buffer, 1, "TEXT_SEARCH_MARKER")
    TestRunner:assertEqual(buffer[1], LONG_PROSE .. "\n\n" .. ResponseParser.TEXT_SEARCH_MARKER .. "\n\n")
end)

TestRunner:test("an answer that ends with a mark loses it, whichever it is", function()
    local text = ResponseParser.TEXT_SEARCH_MARKER
    TestRunner:assertEqual(ResponseParser.withoutLastMark(LONG_PROSE .. "\n\n" .. text), LONG_PROSE)
    TestRunner:assertEqual(ResponseParser.withoutLastMark(LONG_PROSE .. "\n\n" .. MARKER .. "\n\n" .. text), LONG_PROSE)
    TestRunner:assertEqual(ResponseParser.withoutLastMark(text), "")
    TestRunner:assertEqual(ResponseParser.withoutLastMark(LONG_PROSE), LONG_PROSE)
end)

TestRunner:test("what two requests of one answer found on the web is told as one", function()
    local join = ResponseParser.joinWeb
    TestRunner:assertEqual(join(nil, nil), nil)
    TestRunner:assertEqual(join(true, nil), true)
    TestRunner:assertEqual(join(nil, true), true)
    TestRunner:assertEqual(join(true, true), true, "a provider that gives no details")
    local first = { web_search = true, sources = { { url = "u1", title = "One" }, { url = "u2" } }, queries = { "who" } }
    local second = { web_search = true, sources = { { url = "u2", title = "Two" }, { url = "u3" } }, queries = { "who", "when" } }
    TestRunner:assertEqual(join(first, nil), first)
    local both = join(first, second)
    local urls = {}
    for _idx, source in ipairs(both.sources) do urls[#urls + 1] = source.url end
    TestRunner:assertEqual(table.concat(urls, " "), "u1 u2 u3", "each address once")
    TestRunner:assertEqual(table.concat(both.queries, ","), "who,when")
    TestRunner:assertEqual(both.web_search, true)
    TestRunner:assertEqual(both._seen, nil, "nothing of the joining stays")
    TestRunner:assertEqual(#first.sources, 2, "and the two are left alone")
    TestRunner:assertEqual(#join(first, true).sources, 2)
end)

TestRunner:test("empty buffer is a no-op", function()
    local buffer = {}
    local next_start = StreamHandler.closeSearchSegment(buffer, 1, "WEB_SEARCH_MARKER")
    TestRunner:assertEqual(#buffer, 0)
    TestRunner:assertEqual(next_start, 1)
end)

--------------------------------------------------------------------------------
-- Summary
--------------------------------------------------------------------------------

local success = TestRunner:summary()
return success
