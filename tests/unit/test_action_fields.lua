-- The settings of an action, in one list (B571): read into an editor, stored in
-- an own action, stored as a built-in's edits and laid over it again, copied.
--
-- Five places listed them by hand (two editors' states, the built-in editor's,
-- the code that lays the stored edits over a built-in, Duplicate) and drifted
-- apart: a built-in's temperature could not be set to Global, Duplicate handed
-- the temperature on in another place than an action keeps it.
--
-- Pure: koassistant/prompts/action_fields.lua over the plugin's own built-ins.
-- What the screens do with it: tests/unit/test_action_editor.lua.
--
-- Run: lua tests/unit/test_action_fields.lua  (or lua tests/run_tests.lua --unit)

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
local PLUGIN_DIR = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()
local ActionFields = require("koassistant.prompts.action_fields")
local Actions = require("koassistant.prompts.actions")
local Templates = require("koassistant.prompts.templates")
local Walk = require("editor_walk")   -- its diff and its deep copy
local deep, diff = Walk.deep, Walk.diff

print("")
print(string.rep("=", 50))
print("  An action's settings: one list")
print(string.rep("=", 50))

-- An own action with every setting away from its default, the ones no editor
-- shows included
local function fullAction()
    return {
        id = "ui_1", text = "Margin Notes", context = "highlight",
        prompt = "Explain {highlighted_text} in the margin's voice.",
        description = "A custom action with everything set",
        behavior_variant = "none", domain = "philosophy", skip_domain = true, skip_background = false,
        skip_language_instruction = true, include_book_context = true,
        provider = "anthropic", model = "claude-sonnet-5-5", model_tier = "fast",
        api_params = { temperature = 0.3, max_tokens = 1234 }, reasoning_config = { default = "high" },
        enable_web_search = false, accept_quick_answer = true,
        use_book_text = true, use_highlights = true, use_annotations = true, use_reading_progress = true,
        use_reading_stats = true, use_advanced_stats = true, use_notebook = true, use_library = true,
        compact_view = true, minimal_buttons = true,
        skip_spoiler = true, use_surrounding_context = false, requires = { "book_text" },
        blocked_hint = "Needs the book's text", enabled = true, source = "ui",
    }
end

-- Values to put into each field: nothing, and two others
local OTHER = {
    behavior_variant = { "mini", "none" }, behavior_override = { "Answer as a tutor." },
    domain = { "philosophy" }, provider = { "openai" }, model = { "gpt-5.5" }, model_tier = { "fastest" },
    temperature = { 0, 1.4 }, reasoning_config = { "off", { anthropic = { effort = "high" } }, { deepseek = false } },
    extended_thinking = { "on", "off" }, thinking_budget = { 8000 },
    skip_background = { true, false }, enable_web_search = { true, false },
}
-- The fields an editor can change in a built-in
local function editable()
    local out = {}
    for _idx, f in ipairs(ActionFields.LIST) do
        if not f.own and not f.hidden then
            out[#out + 1] = f
            if f.flag then OTHER[f.id] = { true } end
            assert(OTHER[f.id], "no values to try for the field " .. f.id)
        end
    end
    return out
end
local function builtins()
    local out = {}
    for _idx, context in ipairs({ "highlight", "book", "library", "general" }) do
        for _j, a in ipairs(Actions.getForContext(context)) do
            if not a.local_handler then out[#out + 1] = a end
        end
    end
    -- and one that ships a value in every field
    local full = fullAction()
    full.source, full.enabled = nil, nil
    out[#out + 1] = full
    return out
end
-- as the service makes its action: a copy one level deep
local function asLoaded(shipped, edits)
    local action = {}
    for k, v in pairs(shipped) do action[k] = v end
    ActionFields.applyEdits(action, edits or {})
    return action
end

TestRunner:test("the list names each field once, and every field an action's page shows is in it", function()
    local seen = {}
    for _idx, f in ipairs(ActionFields.LIST) do
        TestRunner:assertTrue(not seen[f.id], f.id .. " stands once")
        seen[f.id] = f
    end
    -- A field the page writes and the list does not know would never be saved
    local f = assert(io.open(PLUGIN_DIR .. "/koassistant/ui/action_editor.lua", "r"))
    local src = f:read("*a")
    f:close()
    local used = 0
    local function known(name)
        used = used + 1
        TestRunner:assertTrue(seen[name] and not seen[name].hidden, "the page's " .. name .. " is a field of the list")
    end
    for name in src:gmatch("state%.([%a_]+)") do known(name) end
    -- (what a pick writes: `set = function(s) s.<field> = ... end`)
    for name in src:gmatch("[^%a_.]s%.([%a_]+) = ") do known(name) end
    -- its ticks, the group "What it may use", and what each row stands for
    local ticks = 0
    for name in src:gmatch(' tick%("[%a_]+", _%b(), "([%a_]+)"') do known(name); ticks = ticks + 1 end
    local uses, stands_for = 0, 0
    for name in assert(src:match("\nlocal MAY_USE = (%b{})"), "the group's list"):gmatch("\n    ([%a_]+) = {") do
        known(name); uses = uses + 1
    end
    for fields in assert(src:match("\nlocal FIELDS_OF = (%b{})"), "what a row stands for"):gmatch("= (%b{})") do
        for name in fields:gmatch('"([%a_]+)"') do known(name); stands_for = stands_for + 1 end
    end
    TestRunner:assertTrue(used > 60 and ticks >= 2 and uses >= 6 and stands_for >= 12,
        string.format("the page's fields were found (%d, ticks %d, may use %d, rows %d)", used, ticks, uses, stands_for))
end)

TestRunner:test("an editor opens with an action's values, wherever the action keeps them, in tables of its own", function()
    local action = fullAction()
    local state = ActionFields.read(action)
    TestRunner:assertEqual(state.temperature, 0.3, "the temperature out of api_params")
    TestRunner:assertEqual(state.api_params, nil, "a flat state")
    TestRunner:assertEqual(state.skip_background, false, "a value of three keeps its false")
    TestRunner:assertEqual(state.enable_web_search, false, "Never stays Never")
    state.reasoning_config.default = "low"
    TestRunner:assertEqual(action.reasoning_config.default, "high", "the action's own table is not the state's")
    -- at the top, as an action of custom_actions.lua may write it
    TestRunner:assertEqual(ActionFields.read({ temperature = 0.8 }).temperature, 0.8)
    TestRunner:assertEqual(ActionFields.read({ temperature = 0, api_params = { temperature = 1 } }).temperature, 0, "0 is a temperature")
    -- a switch that is off and a text that is empty are nothing
    local empty = ActionFields.read({ use_library = false, behavior_override = "", prompt = "x" })
    TestRunner:assertEqual(empty.use_library, nil)
    TestRunner:assertEqual(empty.behavior_override, nil)
    -- a built-in's prompt: its text, or the template it names
    TestRunner:assertEqual(ActionFields.read({ template = "explain" }).prompt, Templates.get("explain"))
    TestRunner:assertEqual(ActionFields.promptText({}), nil, "none")
end)

-- ------------------------------------------------------------------ an own action
TestRunner:test("merge: a state that remembers nothing still keeps what no editor knows", function()
    local stored = fullAction()
    stored.id = nil
    local state = { text = "Margin Notes", prompt = stored.prompt, context = "highlight", temperature = 0.9 }
    local out = ActionFields.merge(stored, state)
    TestRunner:assertEqual(out.skip_spoiler, true, "the spoiler setting stays")
    TestRunner:assertEqual(out.use_surrounding_context, false, "the surrounding-text setting stays, false included")
    TestRunner:assertEqual(out.requires[1], "book_text", "requires stays")
    TestRunner:assertEqual(out.api_params.max_tokens, 1234, "max_tokens stays beside a new temperature")
    TestRunner:assertEqual(out.api_params.temperature, 0.9, "the temperature is the state's")
    TestRunner:assertEqual(out.domain, nil, "a field the state holds as nil is written as nil (no memory, no guess)")
    TestRunner:assertEqual(stored.api_params.temperature, 0.3, "the stored record's own table is not written to")
end)

TestRunner:test("merge: an equal table is no change, a cleared temperature leaves max_tokens, one change is one change", function()
    local stored = fullAction()
    local state, loaded = ActionFields.read(stored), ActionFields.read(stored)
    TestRunner:assertEqual(table.concat(diff(stored, ActionFields.merge(stored, state, loaded)), "; "), "", "nothing changed")
    state.reasoning_config = { default = "high" }   -- a picker hands back a new table with the same choice
    state.temperature = nil                          -- the reader set the temperature back to Global
    local out = ActionFields.merge(stored, state, loaded)
    TestRunner:assertTrue(out.reasoning_config == stored.reasoning_config, "the stored reasoning table is kept")
    TestRunner:assertEqual(table.concat(diff(stored, out), "; "), "api_params.temperature: 0.3 -> nil", "the temperature alone is gone")
    -- the last value of api_params gone: no empty table stays
    local plain = { text = "A", prompt = "x", context = "book", api_params = { temperature = 0.3 } }
    local now = ActionFields.read(plain)
    now.temperature = nil
    TestRunner:assertEqual(ActionFields.merge(plain, now, ActionFields.read(plain)).api_params, nil)
end)

TestRunner:test("merge: an action that keeps its temperature at the top is changed in one place", function()
    local stored = { text = "A", prompt = "x", context = "book", temperature = 0.2 }
    local state = ActionFields.read(stored)
    state.temperature = 1.1
    local out = ActionFields.merge(stored, state, ActionFields.read(stored))
    TestRunner:assertEqual(out.temperature, nil, "not in two places")
    TestRunner:assertEqual(ActionFields.temperature(out), 1.1, "the new one is the one a request reads")
end)

-- ------------------------------------------------------------------ a built-in's edits
TestRunner:test("every built-in opened and saved unchanged stores nothing", function()
    for _idx, shipped in ipairs(builtins()) do
        TestRunner:assertEqual(ActionFields.edits(ActionFields.read(shipped), shipped), nil, shipped.id)
    end
end)

TestRunner:test("every setting of every built-in, set to every value and to nothing, is there after the round trip", function()
    local fields, tried = editable(), 0
    for _idx, shipped in ipairs(builtins()) do
        local before = deep(shipped)
        for _j, f in ipairs(fields) do
            local values = { { nil } }
            for _k, v in ipairs(OTHER[f.id]) do values[#values + 1] = { v } end
            for i = 1, #OTHER[f.id] + 1 do
                local value = (values[i] or {})[1]
                local state = ActionFields.read(shipped)
                state[f.id] = deep(value)
                local want = deep(state)
                local edits = ActionFields.edits(state, shipped)
                local got = ActionFields.read(asLoaded(shipped, edits))
                -- (a text of the reader's own replaces a shipped behavior: the
                -- variant below it stays as it ships and is not looked at)
                if want.behavior_override then want.behavior_variant, got.behavior_variant = nil, nil end
                local lost = diff(want, got)
                TestRunner:assertEqual(table.concat(lost, "; "), "", shipped.id .. ", " .. f.id .. " = " .. tostring(value))
                tried = tried + 1
            end
        end
        TestRunner:assertEqual(table.concat(diff(before, shipped), "; "), "", shipped.id .. ": the shipped action is untouched")
    end
    TestRunner:assertTrue(tried > 1000, "all of them (" .. tried .. ")")
end)

TestRunner:test("nothing over a shipped value is stored as a word of its own, never as nothing", function()
    local full = fullAction()
    local state = ActionFields.read(full)
    for _idx, f in ipairs(editable()) do state[f.id] = nil end
    local edits = ActionFields.edits(state, full)
    TestRunner:assertEqual(edits.temperature, false, "Temperature: Global over a shipped one")
    TestRunner:assertEqual(edits.behavior_variant, false)
    TestRunner:assertEqual(edits.domain, "global")
    TestRunner:assertEqual(edits.model_tier, "none")
    TestRunner:assertEqual(edits.reasoning_config, "global")
    TestRunner:assertEqual(edits.enable_web_search, "global")
    TestRunner:assertEqual(edits.skip_background, "domain")
    TestRunner:assertEqual(edits.use_library, false, "a switch the action ships on, turned off")
    TestRunner:assertEqual(edits.api_params, nil, "the edits are flat")
    -- a reader's own text over a shipped behavior is the text alone
    state = ActionFields.read(full)
    state.behavior_override, state.behavior_variant = "Answer as a tutor.", nil
    TestRunner:assertEqual(table.concat(diff({ behavior_override = "Answer as a tutor." }, ActionFields.edits(state, full)), "; "), "")
end)

TestRunner:test("edits stored by earlier releases read as they did; a key of no list stays with them", function()
    local shipped = { id = "x", text = "X", context = "book", prompt = "p", behavior_variant = "mini", domain = "synthesis",
        model_tier = "fast", reasoning_config = "off", enable_web_search = true, skip_background = true,
        api_params = { temperature = 0.5, max_tokens = 99 }, use_book_text = true }
    local action = asLoaded(shipped, { behavior_variant = false, domain = "global", model_tier = "none", reasoning_config = "global",
        enable_web_search = "global", skip_background = "domain", temperature = 1.2, use_book_text = false,
        provider = "openai", model = "gpt-5.5", extended_thinking = "on", thinking_budget = 2048, something_old = 1 })
    for _idx, gone in ipairs({ "behavior_variant", "domain", "model_tier", "reasoning_config", "enable_web_search", "skip_background" }) do
        TestRunner:assertEqual(action[gone], nil, gone .. " back to nothing")
    end
    TestRunner:assertEqual(ActionFields.temperature(action), 1.2)
    TestRunner:assertEqual(action.api_params.max_tokens, 99, "the action's own cap stays beside it")
    TestRunner:assertEqual(shipped.api_params.temperature, 0.5, "and the shipped table is not written to")
    TestRunner:assertEqual(action.use_book_text, false)
    TestRunner:assertEqual(action.provider .. " " .. action.model .. " " .. action.extended_thinking .. " " .. action.thinking_budget,
        "openai gpt-5.5 on 2048")
    TestRunner:assertEqual(action.something_old, nil, "a key of no list is not laid over the action")
    -- at the next Save it is still there
    local kept = ActionFields.edits(ActionFields.read(shipped), shipped, { something_old = 1, domain = "philosophy" })
    TestRunner:assertEqual(table.concat(diff({ something_old = 1 }, kept), "; "), "", "and what repeats the shipped action is gone")
end)

-- ------------------------------------------------------------------ a copy
TestRunner:test("a copy of any built-in has its settings, and nothing that belongs to the built-in alone", function()
    local known = {}
    for _idx, f in ipairs(ActionFields.LIST) do if not f.api then known[f.id] = true end end
    known.api_params = true
    for _idx, shipped in ipairs(builtins()) do
        local record = ActionFields.copy(shipped)
        for k in pairs(record) do TestRunner:assertTrue(known[k], shipped.id .. ": the copy's " .. k .. " is a field of the list") end
        TestRunner:assertEqual(table.concat(diff(ActionFields.read(shipped), ActionFields.read(record)), "; "), "",
            shipped.id .. ": an editor opens the copy with the same values")
        TestRunner:assertEqual(type(record.prompt), "string", shipped.id .. ": the prompt as a text")
    end
    local full = fullAction()
    local copy = ActionFields.copy(full)
    TestRunner:assertEqual(copy.api_params.max_tokens, 1234, "the cap on the answer, where an action keeps it")
    TestRunner:assertEqual(copy.max_tokens, nil)
    TestRunner:assertEqual(copy.requires[1], "book_text")
    copy.requires[1] = "highlights"
    TestRunner:assertEqual(full.requires[1], "book_text", "tables of its own")
    TestRunner:assertEqual(copy.use_surrounding_context, false, "what no editor shows goes along, false included")
end)

return TestRunner:summary()
