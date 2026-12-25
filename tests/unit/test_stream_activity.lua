-- What the streaming window shows while no words of the answer come (B903):
-- the model's thinking and its searches, under the words that are there so far
-- (koassistant/request/stream_activity.lua, pure). How the window draws them is
-- in test_stream_markdown.lua, the whole loop in test_stream_ratelimit_marker.lua.
--
-- Run: lua tests/unit/test_stream_activity.lua  (or lua tests/run_tests.lua --unit)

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

local TestRunner = { passed = 0, failed = 0 }
function TestRunner:test(name, fn)
    local ok, err = pcall(fn)
    if ok then self.passed = self.passed + 1; print("  ✓ " .. name)
    else self.failed = self.failed + 1; print("  ✗ " .. name .. ": " .. tostring(err)) end
end
function TestRunner:assertEqual(actual, expected, msg)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", msg or "assert",
            tostring(expected), tostring(actual)), 2)
    end
end
function TestRunner:assertTrue(v, msg) if not v then error(msg or "expected truthy", 2) end end

local Activity = require("koassistant.request.stream_activity")

--- The pieces as "kind:head|text", to compare in one line
local function shown(activity, waiting, note)
    local out = {}
    for _idx, p in ipairs(activity:pieces(waiting, note)) do
        out[#out + 1] = p.kind .. ":" .. p.head .. "|" .. p.text
    end
    return table.concat(out, " / ")
end

print("\n=== test_stream_activity ===")

TestRunner:test("the thinking stands under a heading, whole, and the answer's words take it away", function()
    local a = Activity.new()
    TestRunner:assertEqual(shown(a), "", "nothing before the first of it")
    TestRunner:assertTrue(a:think("\n  Checking "), "a stretch begins")
    TestRunner:assertTrue(not a:think("the clock."), "and goes on")
    TestRunner:assertEqual(shown(a), "thinking:Thinking:|Checking the clock.", "no blank before it")
    TestRunner:assertTrue(a:words(), "something stood there")
    TestRunner:assertEqual(shown(a), "", "gone")
    TestRunner:assertTrue(not a:words(), "nothing stood there the second time")
    TestRunner:assertTrue(a:think("Once more."), "a new stretch after words")
    TestRunner:assertEqual(shown(a), "thinking:Thinking:|Once more.", "holds the new one alone")
end)

TestRunner:test("a search stands above the thinking, its queries once each, the sites under them", function()
    local a = Activity.new({ emoji = true })
    a:search()
    TestRunner:assertEqual(shown(a), "search:🔍 Searching the web...|", "a search that names nothing yet")
    a:query("clock tower")
    a:query("clock tower")
    a:query("the toll")
    a:query("")
    a:sites("Found: a.example")
    a:think("Two sources agree.")
    TestRunner:assertEqual(shown(a),
        "search:🔍 Searching the web:|• clock tower\n• the toll\nFound: a.example / thinking:Thinking:|Two sources agree.",
        "in this order, whichever came last")
    a:words()
    a:search()
    TestRunner:assertEqual(shown(a), "search:🔍 Searching the web...|", "the next search starts its own list")
end)

TestRunner:test("a search ends a stretch: a short one stays beside it, a long one goes", function()
    local a = Activity.new()
    a:think("I look it up.")
    a:search()
    TestRunner:assertEqual(shown(a), "search:Searching the web...| / thinking:Thinking:|I look it up.", "short: still there to read")
    TestRunner:assertTrue(a:think("Found it."), "what it thinks after the search is a new stretch")
    TestRunner:assertEqual(shown(a), "search:Searching the web...| / thinking:Thinking:|Found it.", "in the place of the first")
    a = Activity.new()
    a:think(string.rep("x", Activity.KEPT))
    a:search()
    TestRunner:assertTrue(a:thoughts() ~= nil, "up to the measure it stays")
    a = Activity.new()
    a:think(string.rep("x", Activity.KEPT + 1))
    a:search()
    TestRunner:assertEqual(shown(a), "search:Searching the web...|", "a longer one would push the search off the page")
end)

TestRunner:test("kept off the screen it says that it thinks, never what", function()
    local a = Activity.new({ hidden = true })
    TestRunner:assertTrue(not a:withheld(), "nothing to keep back yet")
    a:think("It was the brother.")
    TestRunner:assertTrue(a:withheld(), "now there is")
    TestRunner:assertEqual(a:thoughts(), nil, "no text")
    TestRunner:assertEqual(shown(a, "Thinking ..", "Why, and how to see it."),
        "waiting:Thinking ..|Why, and how to see it.", "the line and the note alone")
    local before = a.rev
    a:think(" No doubt.")
    TestRunner:assertEqual(a.rev, before, "more of it changes nothing on screen")
    a:search()
    TestRunner:assertTrue(not a:withheld(), "a search ends it")
    TestRunner:assertEqual(shown(a), "search:Searching the web...|", "and its short stretch does not stay either")
    a:hide(false)
    TestRunner:assertEqual(shown(a), "search:Searching the web...|", "nor come back once it may be shown")
    a:think("Or the sister.")
    TestRunner:assertEqual(shown(a), "search:Searching the web...| / thinking:Thinking:|Or the sister.", "what comes from here on does")
end)

TestRunner:test("a tap shows all of the stretch that is arriving, and Hide takes it away again", function()
    local a = Activity.new({ hidden = true })
    a:think("It was ")
    a:think("the brother.")
    local before = a.rev
    a:hide(false)
    TestRunner:assertTrue(a.rev ~= before, "the window draws it")
    TestRunner:assertEqual(shown(a), "thinking:Thinking:|It was the brother.", "from its first word")
    a:hide(true)
    TestRunner:assertEqual(shown(a), "", "hidden again")
end)

TestRunner:test("the queries as each provider names them", function()
    -- Anthropic: pieces of JSON on the search's block, final when it ends
    local a = Activity.new()
    a:search()
    TestRunner:assertTrue(not a:readQueries({ type = "content_block_start", index = 2,
        content_block = { type = "server_tool_use", name = "web_search" } }), "the block names nothing yet")
    TestRunner:assertTrue(not a:readQueries({ type = "content_block_delta", index = 2,
        delta = { type = "input_json_delta", partial_json = '{"query": "clock' } }), "half a query")
    TestRunner:assertTrue(not a:readQueries({ type = "content_block_delta", index = 1,
        delta = { type = "input_json_delta", partial_json = ' of another block"}' } }), "another block's")
    TestRunner:assertTrue(a:readQueries({ type = "content_block_delta", index = 2,
        delta = { type = "input_json_delta", partial_json = ' tower"}' } }), "its closing quote")
    TestRunner:assertEqual(shown(a), "search:Searching the web:|• clock tower", "shown while the block is open")
    a:readQueries({ type = "content_block_stop", index = 2 })
    TestRunner:assertEqual(shown(a), "search:Searching the web:|• clock tower", "and once when it closed")
    -- OpenAI, Perplexity, DeepSeek: whole
    a = Activity.new()
    a:search()
    TestRunner:assertTrue(a:readQueries({ type = "response.output_item.done",
        item = { type = "web_search_call", action = { query = "one" } } }), "OpenAI's finished item")
    TestRunner:assertTrue(a:readQueries({ type = "response.reasoning.search_queries", queries = { "two", "three" } }),
        "Perplexity's event")
    TestRunner:assertTrue(a:readQueries({ choices = { { server_tool_event = { type = "call_started",
        call = { action = { queries = { "four" } } } } } } }), "DeepSeek's event")
    TestRunner:assertEqual(shown(a), "search:Searching the web:|• one\n• two\n• three\n• four", "all of them")
end)

TestRunner:test("an event of another shape changes nothing and breaks nothing", function()
    local null = function() end  -- what KOReader's JSON decoder gives for null
    local a = Activity.new()
    for _idx, event in ipairs({ {}, { type = "content_block_start" }, { choices = {} }, { choices = { {} } },
            { content_block = null, type = "content_block_start" }, { choices = { null } }, { choices = null },
            { type = "response.output_item.done", item = null },
            { type = "response.output_item.done", item = { type = "web_search_call", action = null } },
            { type = "response.output_item.done", item = { type = "web_search_call", action = { query = null } } },
            { type = "response.reasoning.search_queries", queries = null },
            { type = "response.reasoning.search_queries", queries = { null } },
            { choices = { { server_tool_event = { type = "call_started", call = null } } } },
            { choices = { { server_tool_event = { type = "call_started", call = { action = { queries = { null } } } } } } } }) do
        TestRunner:assertTrue(not a:readQueries(event), "event " .. _idx)
    end
    TestRunner:assertTrue(not a:readQueries("a text"), "no table")
    TestRunner:assertEqual(#a.queries, 0, "no query")
end)

TestRunner:test("busy: a search, a thought, a mere count of one, until the next words (B547)", function()
    local a = Activity.new()
    TestRunner:assertTrue(not a:busy(), "nothing yet")
    a:think("Let me see.")
    TestRunner:assertTrue(a:busy(), "thinking")
    a:search()
    TestRunner:assertTrue(a:busy(), "searching")
    a:words()
    TestRunner:assertTrue(not a:busy(), "writing")
    a:counts()
    TestRunner:assertTrue(a:busy(), "a model that says how much it thinks and not what")
    TestRunner:assertEqual(shown(a), "", "with nothing of it to show")
    a:words()
    TestRunner:assertTrue(not a:busy(), "writing again")
    local hidden = Activity.new({ hidden = true })
    hidden:think("The heir is alive.")
    TestRunner:assertTrue(hidden:busy(), "kept off the screen it is thinking all the same")
end)

TestRunner:test("as plain text: under the answer's words, a blank line between the pieces", function()
    local a = Activity.new()
    TestRunner:assertEqual(Activity.plain("Words.", a:pieces()), "Words.", "nothing under them")
    TestRunner:assertEqual(Activity.plain("Words.", a:pieces("..")), "Words.\n\n..", "a pause")
    TestRunner:assertEqual(Activity.plain("", a:pieces("..")), "..", "before any word")
    a:search()
    a:query("clock tower")
    a:think("Hm.")
    TestRunner:assertEqual(Activity.plain("Words.", a:pieces("..", "Why.")),
        "Words.\n\nSearching the web:\n• clock tower\n\nThinking:\nHm.\n\n..\n\nWhy.", "all of them")
end)

print(string.format("\nResults: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
