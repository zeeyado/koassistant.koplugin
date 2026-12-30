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
        behavior_variant = "none", domain = "philosophy", skip_domain = true, skip_background = true,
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
local MINE = "Say it in my words: {highlighted_text}{book_text_section}"
local OTHER = {
    prompt = { MINE, "About {title}, up to {reading_progress}, and nothing beyond {reading_progress}. {highlights_section}" },
    behavior_variant = { "mini", "none" }, behavior_override = { "Answer as a tutor." },
    domain = { "philosophy" }, provider = { "openai" }, model = { "gpt-5.5" }, model_tier = { "fastest" },
    temperature = { 0, 1.4 }, reasoning_config = { "off", { anthropic = { effort = "high" } }, { deepseek = false } },
    extended_thinking = { "on", "off" }, thinking_budget = { 8000 },
    enable_web_search = { true, false }, use_surrounding_context = { true, false },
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
        if name == "prompt_from" then return end  -- (goes with the prompt, never without it)
        TestRunner:assertTrue(seen[name] and not seen[name].hidden, "the page's " .. name .. " is a field of the list")
    end
    for name in src:gmatch("state%.([%a_]+)") do known(name) end
    -- (what a pick writes: `set = function(s) s.<field> = ... end`)
    for name in src:gmatch("[^%a_.]s%.([%a_]+) = ") do known(name) end
    -- its rows of two values, the group of what an action may use, and what each row stands for
    local turned = 0
    for name in src:gmatch('_turn%("([%a_]+)"%)') do known(name); turned = turned + 1 end
    local uses, stands_for = 0, 0
    for name in assert(src:match("\nlocal MAY_USE = (%b{})"), "the group's list"):gmatch("\n    ([%a_]+) = {") do
        known(name); uses = uses + 1
    end
    for fields in assert(src:match("\nlocal FIELDS_OF = (%b{})"), "what a row stands for"):gmatch("= (%b{})") do
        for name in fields:gmatch('"([%a_]+)"') do known(name); stands_for = stands_for + 1 end
    end
    TestRunner:assertTrue(used > 60 and turned >= 3 and uses >= 6 and stands_for >= 12,
        string.format("the page's fields were found (%d, turned %d, may use %d, rows %d)", used, turned, uses, stands_for))
end)

TestRunner:test("an editor opens with an action's values, wherever the action keeps them, in tables of its own", function()
    local action = fullAction()
    local state = ActionFields.read(action)
    TestRunner:assertEqual(state.temperature, 0.3, "the temperature out of api_params")
    TestRunner:assertEqual(state.api_params, nil, "a flat state")
    TestRunner:assertEqual(state.use_surrounding_context, false, "a value of three keeps its false")
    TestRunner:assertEqual(state.enable_web_search, false, "Never stays Never")
    TestRunner:assertEqual(ActionFields.read({ enable_web_search = ActionFields.WEB_AUTOMATIC }).enable_web_search, "automatic")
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
    local state = { text = "Margin Notes", prompt = stored.prompt, context = "highlight", temperature = 0.9, use_book_text = true }
    local out = ActionFields.merge(stored, state)
    TestRunner:assertEqual(out.blocked_hint, "Needs the book's text", "what a refusal says stays")
    TestRunner:assertEqual(out.requires[1], "book_text", "requires stays")
    TestRunner:assertEqual(out.api_params.max_tokens, 1234, "max_tokens stays beside a new temperature")
    TestRunner:assertEqual(out.api_params.temperature, 0.9, "the temperature is the state's")
    TestRunner:assertEqual(out.domain, nil, "a field the state holds as nil is written as nil (no memory, no guess)")
    TestRunner:assertEqual(stored.api_params.temperature, 0.3, "the stored record's own table is not written to")
end)

-- A copy keeps the built-in's list of what it cannot do without. With the text
-- taken off by the reader the copy was refused, or asked for the whole text, for
-- a kind it no longer took
TestRunner:test("merge: an own action does not require what the reader took off it", function()
    local function requires(list, fields)
        local stored = { text = "Mine", context = "book", prompt = "x", requires = list }
        for k in pairs(fields) do stored[k] = true end
        local state, loaded = ActionFields.read(stored), ActionFields.read(stored)
        return function(change)
            change(state)
            local out = ActionFields.merge(stored, state, loaded).requires
            return out and table.concat(out, " ") or "nothing"
        end
    end
    TestRunner:assertEqual(requires({ "book_text" }, { use_book_text = true })(function(s) s.temperature = 1 end), "book_text",
        "another change leaves it")
    TestRunner:assertEqual(requires({ "book_text" }, { use_book_text = true, source_selection = true })(function(s)
        ActionFields.setBookText(s, "no", {})
    end), "nothing", "the text is off")
    local both = { use_highlights = true, use_annotations = true }
    TestRunner:assertEqual(requires({ "highlights" }, both)(function(s) s.use_annotations = nil end), "highlights", "one of the two is enough")
    TestRunner:assertEqual(requires({ "highlights", "library" }, both)(function(s)
        s.use_annotations, s.use_highlights = nil, nil
    end), "nothing")
    TestRunner:assertEqual(requires({ "highlights", "library" }, { use_library = true })(function() end), "library")
    TestRunner:assertEqual(requires({ "a_later_kind" }, {})(function() end), "a_later_kind", "what this version does not know stays")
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
            -- (a prompt is never nothing, and some have none to be written anew)
            local first = f.id == "prompt" and 2 or 1
            for i = first, f.id == "prompt" and ActionFields.promptIsFixed(shipped) and 1 or #values do
                local value = (values[i] or {})[1]
                local state = ActionFields.read(shipped)
                state[f.id] = deep(value)
                local want = deep(state)
                -- (the text switched off takes what goes with it along: bookText)
                if f.id == "use_book_text" and value == nil and shipped.use_book_text then
                    ActionFields.setBookText(want, "no", shipped)
                end
                local edits = ActionFields.edits(state, shipped)
                local got = ActionFields.read(asLoaded(shipped, edits))
                -- (a text of the reader's own replaces a shipped behavior: the
                -- variant below it stays as it ships and is not looked at)
                if want.behavior_override then want.behavior_variant, got.behavior_variant = nil, nil end
                if f.id == "prompt" then want.prompt_from = ActionFields.digest(ActionFields.promptText(shipped)) end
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
    TestRunner:assertEqual(edits.skip_background, false, "the note goes along after all")
    TestRunner:assertEqual(edits.use_surrounding_context, "global", "false would be Never")
    TestRunner:assertEqual(edits.use_library, false, "a switch the action ships on, turned off")
    TestRunner:assertEqual(edits.api_params, nil, "the edits are flat")
    TestRunner:assertTrue(edits.prompt == nil and edits.prompt_from == nil, "a prompt is never nothing")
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
        enable_web_search = "global", skip_background = false, temperature = 1.2, use_book_text = false,
        provider = "openai", model = "gpt-5.5", extended_thinking = "on", thinking_budget = 2048, something_old = 1 })
    for _idx, gone in ipairs({ "behavior_variant", "domain", "model_tier", "reasoning_config", "enable_web_search" }) do
        TestRunner:assertEqual(action[gone], nil, gone .. " back to nothing")
    end
    TestRunner:assertEqual(action.skip_background, false)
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

-- What a Save stored until v0.25: the action's shipped values beside what was changed
local function oldSave(shipped, changed)
    local edits = {}
    for id, value in pairs(ActionFields.read(shipped)) do
        for _idx, f in ipairs(editable()) do
            if f.id == id and id ~= "prompt" then edits[id] = deep(value) end
        end
    end
    for id, value in pairs(changed or {}) do edits[id] = deep(value) end
    return edits
end

TestRunner:test("the clean-up: a Save that only repeats the shipped action leaves nothing", function()
    local held = 0
    for _idx, shipped in ipairs(builtins()) do
        local edits = oldSave(shipped)
        if next(edits) then held = held + 1 end
        local before = deep(edits)
        TestRunner:assertEqual(ActionFields.tidy(edits, shipped), nil, shipped.id)
        TestRunner:assertEqual(table.concat(diff(before, edits), "; "), "", shipped.id .. ": what it is handed is not written to")
    end
    TestRunner:assertTrue(held > 40, "most built-ins ship with something a Save kept (" .. held .. ")")
    TestRunner:assertEqual(ActionFields.tidy({}, Actions.getById("explain")), nil, "an empty record marks an action as changed too")
end)

TestRunner:test("the clean-up: as v0.24 stored them, word for word", function()
    local stored = {
        translate = { behavior_variant = "translator_direct", reasoning_config = "off", temperature = 0.3 },
        quick_define = { behavior_variant = "dictionary_direct", reasoning_config = "off", temperature = 0.3 },
        recap = { temperature = 0.5 },
        xray = { reasoning_config = "off", temperature = 0.5 },
        dictionary_deep = { reasoning_config = "off", skip_domain = true, skip_language_instruction = true, temperature = 0.4,
            dictionary_view = true, behavior_variant = "dictionary_detailed", minimal_buttons = true },
    }
    for id, edits in pairs(stored) do
        local shipped = Actions.getById(id)
        TestRunner:assertEqual(ActionFields.tidy(edits, shipped), nil, id)
        edits.temperature = 1.1
        TestRunner:assertEqual(table.concat(diff({ temperature = 1.1 }, ActionFields.tidy(edits, shipped)), "; "), "", id .. " with a change of the reader's")
    end
    -- (v0.19 kept the thinking of an action in a field of its own)
    TestRunner:assertEqual(ActionFields.tidy({ extended_thinking = "off", temperature = 0.3 }, Actions.getById("translate")), nil,
        "it says nothing where the action says its reasoning")
end)

TestRunner:test("the clean-up: of a reader's change exactly that is left, as today's Save would store it", function()
    local tried = 0
    for _idx, shipped in ipairs(builtins()) do
        for _j, f in ipairs(editable()) do
            for i = 1, f.id == "prompt" and 0 or #OTHER[f.id] do
                local state = ActionFields.read(shipped)
                state[f.id] = deep(OTHER[f.id][i])
                local want = ActionFields.edits(state, shipped)
                local edits = oldSave(shipped, want)
                -- (a text of the reader's own takes the shipped behavior's place: kept or not, nothing reads it)
                local got = ActionFields.tidy(edits, shipped)
                local where = shipped.id .. ", " .. f.id .. " = " .. tostring(OTHER[f.id][i])
                -- the two of before reasoning_config are no change where that says something
                local idle = (f.id == "extended_thinking" or f.id == "thinking_budget") and shipped.reasoning_config ~= nil
                    -- (nor was a Never, where the action ships as Automatic: they were one value then)
                    or shipped.enable_web_search == ActionFields.WEB_AUTOMATIC and state.enable_web_search == false
                TestRunner:assertEqual(table.concat(diff(idle and {} or want or {}, got or {}), "; "), "", where)
                tried = tried + 1
            end
        end
    end
    TestRunner:assertTrue(tried > 1000, "all of them (" .. tried .. ")")
end)

TestRunner:test("the clean-up: an action runs as before, whatever is stored on it", function()
    -- two settings of one record can lean on each other: every pair of them
    local fields, tried = editable(), 0
    for _idx, id in ipairs({ "translate", "explain_in_context", "recap", "dictionary", "x" }) do
        local shipped = Actions.getById(id) or builtins()[#builtins()]
        for a = 1, #fields do
            for b = a + 1, #fields do
                local edits = oldSave(shipped)
                for _k, f in ipairs({ fields[a], fields[b] }) do
                    if f.id == "prompt" then
                        if not ActionFields.promptIsFixed(shipped) then edits.prompt, edits.prompt_from = MINE, "1:2" end
                    else
                        edits[f.id] = deep(OTHER[f.id][#OTHER[f.id]])
                    end
                end
                local before, now = ActionFields.read(asLoaded(shipped, edits)), ActionFields.read(asLoaded(shipped, ActionFields.tidy(edits, shipped)))
                if before.reasoning_config ~= nil then
                    for _k, old in ipairs({ "extended_thinking", "thinking_budget" }) do before[old], now[old] = nil, nil end
                end
                -- (what a Never did in an action that ships as Automatic now, Automatic does)
                if shipped.enable_web_search == ActionFields.WEB_AUTOMATIC and before.enable_web_search == false then
                    before.enable_web_search = ActionFields.WEB_AUTOMATIC
                end
                TestRunner:assertEqual(table.concat(diff(before, now), "; "), "", shipped.id .. ": " .. fields[a].id .. " and " .. fields[b].id)
                tried = tried + 1
            end
        end
    end
    TestRunner:assertTrue(tried > 1000, "all of them (" .. tried .. ")")
end)

TestRunner:test("the clean-up: a prompt of the reader's, a key of no list and a value the action no longer ships stay", function()
    local shipped = Actions.getById("recap")
    local edits = { prompt = MINE, prompt_from = "1:2", something_old = 1, temperature = 0.7 }
    local left = ActionFields.tidy(edits, shipped)
    TestRunner:assertEqual(table.concat(diff(edits, left), "; "), "",
        "0.7 is what Recap shipped with before v0.20: nobody can tell it from a reader's own")
end)

TestRunner:test("web search: a Never over what ships as Automatic is a change of today's, and stays one (B1198)", function()
    local shipped = Actions.getById("key_arguments")
    TestRunner:assertEqual(shipped.enable_web_search, ActionFields.WEB_AUTOMATIC)
    local state = ActionFields.read(shipped)
    state.enable_web_search = false
    local edits = ActionFields.edits(state, shipped)
    TestRunner:assertEqual(table.concat(diff({ enable_web_search = false }, edits), "; "), "")
    TestRunner:assertEqual(asLoaded(shipped, edits).enable_web_search, false)
    state.enable_web_search = ActionFields.WEB_AUTOMATIC
    TestRunner:assertEqual(ActionFields.edits(state, shipped, edits), nil, "and back leaves nothing")
end)

-- ------------------------------------------------------------------ a built-in's prompt, written anew
local SystemPrompts = require("koassistant.prompts.system_prompts")

-- A built-in as it runs with this text in place of its own
local function withPrompt(id, text, more)
    local shipped = assert(Actions.getById(id), id)
    local state = ActionFields.read(shipped)
    state.prompt = text
    ActionFields.followPrompt(state, ActionFields.promptText(shipped), shipped)
    for k, v in pairs(more or {}) do state[k] = v end
    return asLoaded(shipped, ActionFields.edits(state, shipped)), shipped
end

TestRunner:test("a prompt of the reader's is the only text the action has: nothing of the shipped one goes out beside it", function()
    local fixed, laid = {}, 0
    for _idx, shipped in ipairs(builtins()) do
        if ActionFields.promptIsFixed(shipped) then
            fixed[#fixed + 1] = shipped.id
        else
            local state = ActionFields.read(shipped)
            state.prompt = MINE
            local edits = ActionFields.edits(state, shipped)
            local now, of_it = asLoaded(shipped, edits), shipped.id
            TestRunner:assertEqual(ActionFields.promptText(now), MINE, of_it)
            TestRunner:assertTrue(now.template == nil and now.doi_prompt == nil, of_it .. ": neither a template nor a text for papers")
            TestRunner:assertEqual(now.update_prompt ~= nil, shipped.update_prompt ~= nil, of_it .. ": it is brought up to date as before")
            if now.update_prompt then
                TestRunner:assertTrue(now.update_prompt:find("Say it in my words: {highlighted_text}", 1, true) ~= nil, of_it .. ": by theirs")
            end
            -- where the text came from, for the release that changes it
            TestRunner:assertEqual(now.prompt_from, ActionFields.digest(ActionFields.promptText(shipped)), of_it)
            TestRunner:assertEqual(edits.prompt_from, now.prompt_from, of_it)
            -- a copy has the reader's text, and is their own: it was made from nothing
            local copy = ActionFields.copy(now)
            TestRunner:assertTrue(copy.prompt == MINE and copy.prompt_from == nil and copy.template == nil, of_it .. ": the copy")
            laid = laid + 1
        end
    end
    TestRunner:assertEqual(table.concat(fixed, " "), "xray", "an X-Ray's prompt is put together from its settings")
    TestRunner:assertTrue(laid > 50, "all of them (" .. laid .. ")")
    local xray = asLoaded(Actions.getById("xray"), { prompt = MINE, prompt_from = "1:1" })
    TestRunner:assertTrue(xray.prompt == Actions.getById("xray").prompt and xray.prompt_from == nil and xray.doi_prompt ~= nil,
        "an edit stored for it by hand changes nothing")
end)

TestRunner:test("the shipped text saved again is no edit, and what was stored of the prompt goes with it", function()
    local shipped = Actions.getById("explain")
    local state = ActionFields.read(shipped)
    state.prompt, state.temperature = MINE, 0.4
    local stored = ActionFields.edits(state, shipped)
    TestRunner:assertEqual(table.concat(diff({ prompt = MINE, temperature = 0.4,
        prompt_from = ActionFields.digest(ActionFields.promptText(shipped)) }, stored), "; "), "")
    state.prompt = ActionFields.promptText(shipped)
    stored = ActionFields.edits(state, shipped, stored)
    TestRunner:assertEqual(table.concat(diff({ temperature = 0.4 }, stored), "; "), "")
    -- a prompt that is no text (a file edited by hand) is not laid over the action
    for _idx, broken in ipairs({ false, 5, {} }) do
        local now = asLoaded(shipped, { prompt = broken })
        TestRunner:assertTrue(now.template == "explain" and now.prompt == nil and now.prompt_from == nil, type(broken))
    end
end)

TestRunner:test("the original has changed: told by the text the reader's was made from, until they write or look again", function()
    TestRunner:assertEqual(ActionFields.digest("abc"), "3:96354", "the same number on every device")
    TestRunner:assertTrue(ActionFields.digest("ab c") ~= ActionFields.digest("a bc"))
    local was = Actions.getById("eli5")
    local state = ActionFields.read(was)
    state.prompt = MINE
    local stored = ActionFields.edits(state, was)
    -- a later release ships other words
    local later = deep(was)
    later.prompt, later.template = "Other words. {highlighted_text}", nil
    local base = ActionFields.digest(later.prompt)
    local loaded = asLoaded(later, stored)
    TestRunner:assertEqual(loaded.prompt, MINE, "the reader's text stays")
    TestRunner:assertTrue(loaded.prompt_from ~= base, "and is known to be of an older one")
    -- another setting picked in between says nothing about the prompt
    state = ActionFields.read(loaded)
    state.enable_web_search = true
    stored = ActionFields.edits(state, later, stored)
    TestRunner:assertTrue(stored.prompt_from ~= base and stored.prompt == MINE and stored.enable_web_search == true)
    -- a new text, or a look at the original: made from this one now
    state.prompt_from = nil
    TestRunner:assertEqual(ActionFields.edits(state, later, stored).prompt_from, base)
end)

TestRunner:test("the app's own line about spoilers comes back where the reader's text drops the rule the shipped one had", function()
    local cases = 0
    for _idx, id in ipairs({ "recap", "xray_simple", "reading_guide" }) do
        local now, shipped = withPrompt(id, MINE)
        TestRunner:assertTrue(shipped.skip_spoiler == true and now.skip_spoiler == nil, id .. ": it says nothing of the reader's place")
        TestRunner:assertEqual(withPrompt(id, "Short, and nothing beyond {reading_progress}.").skip_spoiler, true, id .. ": it keeps the rule")
        cases = cases + 1
    end
    TestRunner:assertEqual(cases, 3)
    -- a placeholder for that line is one to be filled in, whatever the action
    TestRunner:assertEqual(withPrompt("translate", MINE .. " {spoiler_free_nudge}").skip_spoiler, nil)
    -- one that never had the rule (a translation, a quiz) goes on without the line
    for _idx, id in ipairs({ "translate", "dictionary", "extract_insights" }) do
        TestRunner:assertEqual(withPrompt(id, MINE).skip_spoiler, true, id)
    end
    -- and a copy is as the action is
    TestRunner:assertEqual(ActionFields.copy(withPrompt("recap", MINE)).skip_spoiler, nil)
    -- what follows from their text is no edit of theirs, and gives way to one
    local recap = Actions.getById("recap")
    local state = ActionFields.read(recap)
    state.prompt = MINE
    ActionFields.followPrompt(state, ActionFields.promptText(recap), recap)
    TestRunner:assertEqual(ActionFields.edits(state, recap).skip_spoiler, nil, "nothing stored for it")
    TestRunner:assertEqual(withPrompt("recap", MINE, { skip_spoiler = true }).skip_spoiler, true, "their own pick holds")
    TestRunner:assertEqual(withPrompt("extract_insights", MINE, { skip_spoiler = false }).skip_spoiler, false, "either way")
    -- and goes with the text it followed from
    state.prompt = ActionFields.promptText(recap)
    ActionFields.followPrompt(state, MINE, recap)
    TestRunner:assertEqual(ActionFields.edits(state, recap), nil, "the original again: no edit at all")
end)

-- ------------------------------------------------------------------ the book's text
TestRunner:test("the book's text: No, Yes and You pick, on built-ins and on the reader's own", function()
    -- one about a passage that has the popup as it ships
    local with = Actions.getById("explain_in_context")
    local state = ActionFields.read(with)
    TestRunner:assertEqual(ActionFields.bookText(state), "pick")
    ActionFields.setBookText(state, "no", with)
    TestRunner:assertEqual(ActionFields.bookText(state), "no")
    TestRunner:assertTrue(not (state.source_selection or state.smart_retrieval or state.use_summary_cache), "nothing left to pick")
    local now = asLoaded(with, ActionFields.edits(state, with))
    TestRunner:assertEqual(ActionFields.bookText(ActionFields.read(now)), "no")
    ActionFields.setBookText(state, "yes", with)
    TestRunner:assertTrue(state.use_book_text and not state.source_selection and not state.smart_retrieval, "it goes along")
    ActionFields.setBookText(state, "pick", with)
    TestRunner:assertEqual(ActionFields.edits(state, with), nil, "back to what it ships with")
    local connection = Actions.getById("thematic_connection")
    state = ActionFields.read(connection)
    ActionFields.setBookText(state, "yes", connection)
    ActionFields.setBookText(state, "pick", connection)
    TestRunner:assertEqual(state.smart_retrieval, nil, "one that ships without the search gets none")
    -- one whose result is saved picks the part of the book in its popup
    local saved = Actions.getById("key_arguments")
    state = ActionFields.read(saved)
    ActionFields.setBookText(state, "no", saved)
    TestRunner:assertTrue(ActionFields.bookText(state) == "no" and state.source_selection == true and not state.use_summary_cache)
    -- one without it, and the reader's own
    for _idx, a in ipairs({ Actions.getById("explain"), { context = "highlight", prompt = "x" }, { context = "both", prompt = "x" },
            { context = "highlight+general", prompt = "x" } }) do
        state = ActionFields.read(a)
        ActionFields.setBookText(state, "pick", a)
        TestRunner:assertTrue(state.use_book_text and state.source_selection and state.use_summary_cache and state.smart_retrieval,
            a.context .. ": the popup, with all it can offer")
        ActionFields.setBookText(state, "no", a)
        TestRunner:assertEqual(table.concat(diff(ActionFields.read(a), state), "; "), "", a.context .. ": and nothing of it")
    end
    local book = { context = "book", prompt = "x" }
    state = ActionFields.read(book)
    ActionFields.setBookText(state, "pick", book)
    TestRunner:assertTrue(state.source_selection and not state.smart_retrieval, "a run on the book itself has no row for the search")
    -- a summary the prompt itself asks for is not the popup's
    state = ActionFields.read({ context = "book", prompt = "{summary_cache_section}", use_summary_cache = true })
    ActionFields.setBookText(state, "no", state)
    TestRunner:assertEqual(state.use_summary_cache, true)
end)

TestRunner:test("a No stored by a release with one box for the text is a whole one", function()
    for _idx, id in ipairs({ "explain_in_context", "analyze_in_context", "thematic_connection" }) do
        local now = asLoaded(Actions.getById(id), { use_book_text = false })
        TestRunner:assertTrue(now.use_book_text == false and not now.source_selection and not now.smart_retrieval
            and not now.use_summary_cache, id .. ": no popup that offers the text and sends none")
    end
    -- the X-Ray says why it cannot run by this value
    TestRunner:assertEqual(asLoaded(Actions.getById("xray"), { use_book_text = false }).use_book_text, false)
    TestRunner:assertEqual(asLoaded(Actions.getById("key_arguments"), { use_book_text = false }).source_selection, true)
end)

TestRunner:test("a new prompt: what it asks for may go along, and what nobody else speaks for goes with its placeholder", function()
    local function follow(state, new, shipped)
        local before = state.prompt
        state.prompt = new
        return table.concat(ActionFields.followPrompt(state, before, shipped), " ")
    end
    local own = { context = "book", prompt = "{title}" }
    TestRunner:assertEqual(follow(own, "{title} {xray_cache_section} {page_text_section} {chapter_title} {reading_progress}"),
        "use_page_text use_xray_cache use_reading_progress use_reading_stats", "a saved result brings no book text and no highlights along")
    TestRunner:assertEqual(follow(own, "{title} {annotations_section}"), "use_highlights use_annotations", "notes come with their passages")
    TestRunner:assertTrue(not (own.use_page_text or own.use_xray_cache or own.use_reading_progress or own.use_reading_stats), "gone again")
    TestRunner:assertEqual(follow(own, "{title}"), "")
    TestRunner:assertTrue(own.use_annotations and own.use_highlights, "a tick of the page is the reader's to take off")
    TestRunner:assertEqual(follow(own, "{title} {document_context_section}"), "use_book_text")
    own.use_book_text = nil
    TestRunner:assertEqual(follow(own, "{author} {document_context_section}"), "", "what they took off stays off")
    TestRunner:assertEqual(follow({ context = "library", prompt = "x" }, "{deep_reads_section}"), "use_advanced_stats use_library",
        "the habits are read from the library's books")
    -- the text around the selection has three values: a Never gives way
    local passage = { context = "highlight", prompt = "x", use_surrounding_context = false }
    TestRunner:assertEqual(follow(passage, "{surrounding_context_section}"), "use_surrounding_context")
    TestRunner:assertEqual(passage.use_surrounding_context, nil)
    TestRunner:assertEqual(follow({ context = "highlight", prompt = "x" }, "{surrounding_context_section}"), "", "nothing to say otherwise")
    -- the popup keeps its summary whatever the prompt asks for
    own = { context = "highlight", prompt = "{summary_cache_section} {document_context_section}" }
    ActionFields.setBookText(own, "pick", own)
    follow(own, "{document_context_section}")
    TestRunner:assertEqual(own.use_summary_cache, true)
    -- what a built-in ships with is more than its placeholder: a Recap knows how far it goes
    local recap = Actions.getById("recap")
    local state = ActionFields.read(recap)
    follow(state, MINE, recap)
    TestRunner:assertEqual(state.use_reading_progress, true)
    TestRunner:assertEqual(ActionFields.edits(state, recap).use_reading_progress, nil)
end)

TestRunner:test("the last line, which names the answer's language, gives way to a text that names one", function()
    local function line(id, text)
        local action = withPrompt(id, text)
        action.builtin = true
        return SystemPrompts.answerLanguageLine(action, "German", nil)
    end
    TestRunner:assertEqual(line("quick_explain", MINE), "Respond in German.")
    TestRunner:assertEqual(line("quick_explain", "In two short sentences, in plain language: {highlighted_text}"), "Respond in German.",
        "the words the shipped text has too say nothing")
    for _idx, says in ipairs({ "Explain in English: ", "explain in arabic: ", "Antworte auf Deutsch: ", "in the language of the passage: ",
            "Explain it in {response_language}: ", "In plain language, in the language of the passage: " }) do
        TestRunner:assertEqual(line("quick_explain", says .. "{highlighted_text}"), nil, says)
    end
    -- the dictionary's own placeholder left out: its ticks still keep the line away
    TestRunner:assertEqual(line("dictionary", MINE), nil)
end)

TestRunner:test("a result is brought up to date by the reader's own words, over what is new alone", function()
    local text = "Three lines on where I stopped.\n\n{book_text_section}\n\n\n{highlights_section}\n\n{text_fallback_nudge}{full_document_section}"
    local whole = Actions.updateAround(text)
    TestRunner:assertTrue(whole:find("----------\nThree lines on where I stopped.\n\n{highlights_section}\n----------", 1, true) ~= nil, whole)
    for _idx, once in ipairs({ "{cached_result}", "{cached_progress}", "{incremental_book_text_section}", "{reading_progress}", "{title}", "{author_clause}" }) do
        TestRunner:assertTrue(whole:find(once, 1, true) ~= nil, once)
    end
    for _idx, gone in ipairs({ "{book_text_section}", "{full_document_section}", "{text_fallback_nudge}", "{book_text}", "{full_document}" }) do
        TestRunner:assertTrue(not whole:find(gone, 1, true), gone .. " would send the whole of it again")
    end
    -- a % of the reader's is a % (their words are no pattern)
    TestRunner:assertTrue(Actions.updateAround("Up to 50% of it, {title} (100%1)."):find("Up to 50% of it, {title} (100%1).", 1, true) ~= nil)
end)

-- ------------------------------------------------------------------ a copy
TestRunner:test("a copy of any built-in has its settings, and nothing that belongs to the built-in alone", function()
    local known = {}
    for _idx, f in ipairs(ActionFields.LIST) do if not f.api then known[f.id] = true end end
    known.api_params = true
    for _idx, shipped in ipairs(builtins()) do
        local record = ActionFields.copy(shipped)
        for k in pairs(record) do TestRunner:assertTrue(known[k], shipped.id .. ": the copy's " .. k .. " is a field of the list") end
        local want = ActionFields.read(shipped)
        -- (a copy is no paper's action: Automatic is left to it for the runs without the text its popup offers)
        if want.enable_web_search == ActionFields.WEB_AUTOMATIC and not want.source_selection then want.enable_web_search = false end
        TestRunner:assertEqual(table.concat(diff(want, ActionFields.read(record)), "; "), "",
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
    TestRunner:assertEqual(copy.use_surrounding_context, false, "Never goes along as Never")
    -- a copy of an action with the popup has the popup
    local popup = ActionFields.copy(Actions.getById("explain_in_context"))
    TestRunner:assertTrue(popup.source_selection and popup.smart_retrieval and popup.use_summary_cache and popup.use_book_text)
    TestRunner:assertEqual(popup.use_response_caching, nil, "what saves its answer stays behind")
    -- and what the text says of its own place (asked for pages, a recap begins to quote, and a
    -- quiz would have them in its answers)
    for id, places in pairs({ recap = "chapters", xray = "chapters", quiz = "none", key_arguments = "answer" }) do
        local shipped = Actions.getById(id)
        TestRunner:assertEqual(Actions.textPlaces(shipped) or "none", places, id)
        TestRunner:assertEqual(Actions.textPlaces(ActionFields.copy(shipped)) or "none", places, "a copy of " .. id)
    end
end)

-- ------------------------------------------------------------------ who takes an action as it ships
-- Code that starts a built-in by itself (the summary another action needs, an
-- entry's AI Wiki) took it from the shipped list, past what the reader had
-- changed on its page. It takes it through ActionService.asChanged now; these
-- are the places that name a shipped one, each with its reason.
local AS_SHIPPED = {
    ["main.lua"] = {
        translate = "where the service has none, and the name in the bypass lists",
        dictionary = "the name in the bypass lists",
    },
    ["koassistant/ui/chatgptviewer.lua"] = {
        translate = "where there is no service",
        xray_lookup = "no request of its own: nothing on its page changes what it does",
    },
    ["koassistant/ui/picture_menu.lua"] = {
        read_as_text = "one word read for the dictionaries: the plugin takes the answer apart",
    },
}

TestRunner:test("no code starts a built-in past what the reader changed on its page", function()
    local list = assert(io.popen("cd '" .. PLUGIN_DIR .. "' && find main.lua koassistant -name '*.lua' ! -path 'koassistant/prompts/*'"))
    local files, found = 0, 0
    for path in list:lines() do
        files = files + 1
        local f = assert(io.open(PLUGIN_DIR .. "/" .. path, "r"))
        local src = f:read("*a")
        f:close()
        local function named(id)
            if not Actions.getById(id) and not (Actions.special or {})[id] then return end
            found = found + 1
            TestRunner:assertTrue((AS_SHIPPED[path] or {})[id] ~= nil, path .. " takes " .. id
                .. " as it ships: ActionService.asChanged(plugin, id) has what the reader made of it")
        end
        for _idx, context in ipairs({ "highlight", "book", "library", "general", "special" }) do
            for id in src:gmatch('[aA]ctions"?%)?%.' .. context .. "%.([%a_]+)") do named(id) end
        end
        for id in src:gmatch('getById%("([%a_]+)"%)') do named(id) end
    end
    list:close()
    TestRunner:assertTrue(files > 100 and found >= 6, string.format("the code was read (%d files, %d places)", files, found))
end)

return TestRunner:summary()
