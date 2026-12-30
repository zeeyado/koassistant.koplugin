-- What the rows of an action's page say, and that a run does it (B915, B571).
--
-- The window before the page read "Global" for four things a request does not
-- take from the global setting alone: the model of an action with a tier
-- (Translate runs on the fast model), web search and the domain of an action
-- that names neither (the chat's chip and the book's value come first), and it
-- read "Configured" for an action that turns reasoning off for every provider.
-- An action's own cap on the answer's length was shown nowhere, and the same
-- window opened from an action's long-press menu read "Temperature: Global" and
-- "(None)" for the prompt of a built-in, because that door hands it the action
-- as the service holds it (the temperature under api_params, the prompt as a
-- template's name). The page has one rule for every row: a value of the action's
-- own is black and names it, one that follows the reader's settings is grey.
--
-- The plugin's own page, opened as the reader does (tests/lib/editor_walk.lua).
-- The request's side of each row is the bake's (tests/unit/test_run_options.lua,
-- test_model_tiers.lua, test_reasoning.lua).
--
-- Run: lua tests/unit/test_action_details.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
end
setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  An action's page: its rows say what a run of it does")
print(string.rep("=", 50))

local Walk = require("editor_walk")
local ui = Walk.start()
local ActionEditor = require("koassistant.ui.action_editor")
local Actions = require("koassistant.prompts.actions")
local ModelConstraints = require("koassistant.request.model_constraints")

-- A row that follows, with what that comes to now
local function follows(now) return "Follow global (" .. now .. ") (in grey)" end
local MODEL = "claude-sonnet-5-6"
-- A row's value and its color
local function says(w, row)
    local value, grey = w:value(row)
    return tostring(value) .. (grey and " (in grey)" or "")
end
local function ofPage(spec, which, row, door)
    return says(Walk.new(ui, spec):open(which, door), row)
end

TestRunner:test("the model row names the speed an action runs on, a model or a provider of its own", function()
    TestRunner:assertEqual(ofPage({}, "translate", "model"), "Fast (claude-haiku-5-5)", "Translate runs on the fast model, and says which that is")
    TestRunner:assertEqual(ofPage({}, "connect", "model"), follows(MODEL), "an action without a speed follows")
    -- with the speeds switched off (Settings: use_action_tiers) the hint is not live
    TestRunner:assertEqual(ofPage({ features = { use_action_tiers = false } }, "translate", "model"), follows(MODEL),
        "speeds off: the reader's own model")
    local own = { custom = {
        { text = "Pinned Model", context = "highlight", prompt = "x {highlighted_text}",
            provider = "anthropic", model = "claude-sonnet-5-5", enabled = true },
        { text = "Pinned Provider", context = "highlight", prompt = "x {highlighted_text}",
            provider = "anthropic", enabled = true },
        { text = "Pinned Speed", context = "highlight", prompt = "x {highlighted_text}",
            provider = "anthropic", model_tier = "fast", enabled = true },
        -- (a model without its provider counts for nothing in a request)
        { text = "Model Alone", context = "highlight", prompt = "x {highlighted_text}",
            model = "claude-sonnet-5-5", enabled = true },
    } }
    TestRunner:assertEqual(ofPage(own, "Pinned Model", "model"), "claude-sonnet-5-5")
    TestRunner:assertEqual(ofPage(own, "Pinned Provider", "model"), "<anthropic>: default model (claude-sonnet-5-6)")
    TestRunner:assertEqual(ofPage(own, "Pinned Speed", "model"), "<anthropic>: Fast (claude-haiku-5-5)")
    TestRunner:assertEqual(ofPage(own, "Model Alone", "model"), follows(MODEL))
end)

TestRunner:test("web search: left open, it follows, and says what that is now; the picker says whom", function()
    TestRunner:assertEqual(ofPage({}, "connect", "web"), follows("Off"))
    TestRunner:assertEqual(ofPage({ features = { enable_web_search = true } }, "connect", "web"), follows("On"))
    TestRunner:assertEqual(ofPage({}, "fact_check", "web"), "Always")
    TestRunner:assertEqual(ofPage({}, "explain", "web"), "Never")
    local w = Walk.new(ui, {}):open("connect")
    w:act("row:web")
    TestRunner:assertEqual(w:top().title, "Web search for Connect\n"
        .. "Follow global: your setting for all books, unless this book or the window's Web button says otherwise.")
end)

TestRunner:test("the domain: none, one of its own by its name, or the reader's", function()
    local own = { custom = {
        { text = "Own Domain", context = "highlight", prompt = "x {highlighted_text}", domain = "synthesis", enabled = true },
        { text = "Lost Domain", context = "highlight", prompt = "x {highlighted_text}", domain = "no_such", enabled = true },
    } }
    TestRunner:assertEqual(ofPage({}, "explain", "domain"), follows("None"))
    TestRunner:assertEqual(ofPage({ features = { selected_domain = "synthesis" } }, "explain", "domain"), follows("Synthesis"))
    TestRunner:assertEqual(ofPage({}, "fact_check", "domain"), "None", "an action that takes no domain")
    TestRunner:assertEqual(ofPage(own, "Own Domain", "domain"), "Synthesis")
    TestRunner:assertEqual(ofPage(own, "Lost Domain", "domain"), "no_such (no longer there)")
end)

TestRunner:test("reasoning: one level for every provider by its name, a table that differs by provider as one word", function()
    local function shown(config) return ActionEditor.reasoningText({ reasoning_config = config }) end
    TestRunner:assertEqual(shown({ default = "off" }), "Off", "the shipped library actions' value")
    TestRunner:assertEqual(shown({ default = false }), "Off")
    TestRunner:assertEqual(shown("off"), "Off", "the plain choice, as before")
    TestRunner:assertEqual(shown({ default = "on" }), "On")
    TestRunner:assertEqual(shown({ default = true }), "On")
    TestRunner:assertEqual(shown({ default = { effort = "high" } }), "High")
    TestRunner:assertEqual(shown({ anthropic = { effort = "high" }, default = "off" }), "By provider")
    TestRunner:assertEqual(shown({ anthropic = { effort = "high" } }), "By provider")
    TestRunner:assertEqual(ActionEditor.reasoningText({}), "Follow global")
    -- the row agrees with the request for every one of these
    for _idx, case in ipairs({
        { { default = "off" }, "off" }, { { default = false }, "off" }, { "off", "off" },
        { { default = "on" }, "on" }, { { default = true }, "on" },
    }) do
        local parsed = ModelConstraints.parseActionReasoning({ reasoning_config = case[1] }, "some_provider")
        TestRunner:assertEqual(parsed and parsed.force, case[2], "the request's reading")
    end
    -- and on the page itself
    TestRunner:assertEqual(ofPage({}, "suggest_from_library", "reasoning"), "Off")
    TestRunner:assertTrue(ofPage({}, "connect", "reasoning"):find("^Follow global %(.+%) %(in grey%)$") ~= nil, "with what the model does now")
end)

TestRunner:test("an action's own cap on the answer's length has a row; an action without one has none", function()
    TestRunner:assertEqual(ofPage({}, "xray", "length"), "65536 tokens")
    TestRunner:assertTrue(Walk.new(ui, {}):open("explain"):row("length") == nil, "no row for Explain")
    -- a custom action stores the cap as a field of its own
    TestRunner:assertEqual(ofPage({ custom = {
        { text = "Capped", context = "highlight", prompt = "x {highlighted_text}", max_tokens = 1234, enabled = true },
    } }, "Capped", "length"), "1234 tokens")
end)

TestRunner:test("a temperature shows only where the reader gave one: the shipped ones are not on the page", function()
    TestRunner:assertTrue(Actions.getById("translate").api_params.temperature ~= nil, "Translate ships with one")
    TestRunner:assertTrue(Walk.new(ui, {}):open("translate"):row("temperature") == nil, "no row for it")
    TestRunner:assertEqual(ofPage({ overrides = { ["highlight:translate"] = { temperature = 0.9 } } }, "translate", "temperature"), "0.9")
    TestRunner:assertEqual(ofPage({ custom = { { text = "Warm", context = "highlight", prompt = "x {highlighted_text}",
        api_params = { temperature = 1.1 }, enabled = true } } }, "Warm", "temperature"), "1.1")
    -- (a built-in that goes by the reader's setting in place of its own: its page says so)
    TestRunner:assertEqual(ofPage({ overrides = { ["highlight:translate"] = { temperature = false } } }, "translate", "temperature"),
        "Follow global (0.7) (in grey)")
end)

TestRunner:test("a built-in's temperature: the reader's setting and its own default are two ways back", function()
    local w = Walk.new(ui, { overrides = { ["highlight:translate"] = { temperature = 0.9 } } }):open("translate")
    local function stored() return ((w:stored()[2] or {})["highlight:translate"] or {}).temperature end
    w:go("row:temperature", "spin:extra")
    TestRunner:assertEqual(stored(), false, "Follow global: stored as nothing of its own")
    TestRunner:assertTrue(w:row("temperature") ~= nil, "and the row stays, so that it can be taken back")
    w:go("row:temperature", "spin:option")
    TestRunner:assertEqual(stored(), nil, "Reset to Default: no edit left")
    TestRunner:assertTrue(w:row("temperature") == nil, "and no row")
end)

TestRunner:test("the prompt: the default for a built-in, its own first words for one of the reader's, whose settings make it", function()
    TestRunner:assertEqual(ofPage({}, "explain", "prompt"), "Default")
    TestRunner:assertEqual(ofPage({ custom = { { text = "Mine", context = "highlight", prompt = "Say\n\nwhat {highlighted_text}  is.",
        enabled = true } } }, "Mine", "prompt"), "Say what {highlighted_text} is.")
    TestRunner:assertEqual(ofPage({}, "xray", "prompt"), "Follow X-Ray Settings (in grey)")
    TestRunner:assertEqual(ofPage({}, "image_gen", "prompt"), "Follow Image Settings (in grey)")
    -- a built-in's text is written in a box, and the default one stays a tap away
    local w = Walk.new(ui, {})
    w:open("explain", "hold"):act("row:prompt")
    TestRunner:assertEqual(w:top().title, "Explain: prompt")
    TestRunner:assertEqual(w:top():getInputText(), require("koassistant.prompts.templates").get("explain"), "the template's text, not its name")
    w:act("tap:Default Prompt")
    TestRunner:assertEqual(w:top().title, "Explain: default prompt")
    -- the window behind the row says what the text is, for one that is put together
    local function window(which)
        w:reset()
        w:open(which, "hold"):act("row:prompt")
        return w:top().title, w:top().text
    end
    local title, text = window("xray")
    TestRunner:assertEqual(title, "X-Ray: prompt")
    TestRunner:assertTrue(text:find("^An X%-Ray's prompt is put together from your X%-Ray settings%.") ~= nil)
    title, text = window("image_gen")
    TestRunner:assertEqual(title, "Generate Image: prompt")
    TestRunner:assertTrue(text:find("surrounding text are included only when available", 1, true) ~= nil
        and text:find("{selected text}", 1, true) ~= nil, "the builder's own text")
    text = select(2, window("image_words"))
    TestRunner:assertTrue(text:find("only when you ask from a book", 1, true) ~= nil and text:find("{your words}", 1, true) ~= nil)
end)

TestRunner:test("an action whose result is kept is always written whole, and its row says so", function()
    TestRunner:assertEqual(ofPage({}, "recap", "quick"), "Never (it saves a result)")
    local w = Walk.new(ui, {})
    TestRunner:assertEqual(w:open("explain"):row("quick").tick, true)
end)

TestRunner:test("under the title: whose it is, what it works on, what it does, and when it can run", function()
    local w = Walk.new(ui, { custom = { { text = "Mine", context = "book+general", prompt = "Hm.", enabled = true } } })
    local function head(which)
        w:reset()
        w:open(which, "hold")
        return w:page().subtitle, tostring(w:page().described)
    end
    local subtitle, described = head("explain")
    TestRunner:assertEqual(subtitle, "Built-in, for selected text")
    TestRunner:assertEqual(described, Actions.getById("explain").description, "its description, whole")
    subtitle, described = head("recap")
    TestRunner:assertEqual(subtitle, "Built-in, for a book")
    TestRunner:assertTrue(described:find("\nIt runs while the book is open, not from the file browser.", 1, true) ~= nil)
    subtitle, described = head("Mine")
    TestRunner:assertEqual(subtitle, "Your own, for a book or a general chat")
    TestRunner:assertEqual(described, "nil", "nothing where there is no description")
    -- one that is no request says what it does instead
    TestRunner:assertTrue(select(2, head("xray_lookup")):find("This is a local action: no AI call is made.", 1, true) ~= nil)
    TestRunner:assertTrue(select(2, head("image_gen")):find("The Prompt row shows what is sent.", 1, true) ~= nil)
end)

TestRunner:test("both doors show one page: the list's entry and the action a long press hands on", function()
    for _idx, id in ipairs({ "explain", "translate", "connect", "recap", "news_update" }) do
        local from_list = Walk.new(ui, {}):open(id, "list"):shown()
        local from_hold = Walk.new(ui, {}):open(id, "hold"):shown()
        TestRunner:assertEqual(from_hold, from_list, id .. ": the same rows and words from both doors")
    end
end)

TestRunner:test("one copy of the words: the list of the actions has none for their settings", function()
    local src = io.open("koassistant/ui/prompts_manager.lua", "r"):read("*a")
    TestRunner:assertTrue(src:find('_("Global")', 1, true) == nil and src:find("reasoning_config", 1, true) == nil,
        "they are the page's alone")
end)

Walk.done()

return TestRunner:summary()
