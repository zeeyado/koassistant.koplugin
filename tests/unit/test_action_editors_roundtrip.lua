-- A pick on an action's page changes that one setting, and nothing else (B575).
--
-- The windows before the page each rebuilt the stored record from the fields
-- their own state held. Opened from the Action Manager, whose list entries
-- carried a subset of the action, a Save or a Duplicate dropped the domain, the
-- Quick switch, the spoiler and surrounding-text settings, requires and
-- max_tokens; the wizard turned Web "Never" into "Follow global" and lost the
-- temperature; a built-in saved unchanged stored its shipped values as an
-- override.
--
-- The plugin's own page (tests/lib/editor_walk.lua), opened from both doors
-- (the manager's list entry, and the action as the service hands it to the
-- long press), with the stored record compared with what was stored. The merge
-- itself, field by field: tests/unit/test_action_fields.lua; every row and
-- every button: tests/unit/test_action_editor.lua.
--
-- Run: lua tests/unit/test_action_editors_roundtrip.lua  (or lua tests/run_tests.lua --unit)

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

print("")
print(string.rep("=", 50))
print("  An action's page: a pick changes one setting and keeps the rest")
print(string.rep("=", 50))

local Walk = require("editor_walk")
local ui = Walk.start()
local Actions = require("koassistant.prompts.actions")
local diff, deep = Walk.diff, Walk.deep

-- An action with every setting away from its default, and four the page has no
-- row for (the spoiler and surrounding-text settings, requires and its hint,
-- max_tokens)
local function fullAction()
    return {
        text = "Margin Notes",
        context = "highlight",
        prompt = "Explain {highlighted_text} in the margin's voice.",
        description = "A custom action with everything set",
        behavior_variant = "none",
        include_book_context = true,
        skip_language_instruction = true,
        skip_domain = true,
        skip_background = true,
        domain = "philosophy",
        api_params = { temperature = 0.3, max_tokens = 1234 },
        reasoning_config = { default = "high" },
        provider = "anthropic",
        model = "claude-sonnet-5-5",
        model_tier = "fast",
        use_book_text = true,
        use_highlights = true,
        use_annotations = true,
        use_reading_progress = true,
        use_reading_stats = true,
        use_advanced_stats = true,
        use_notebook = true,
        use_library = true,
        accept_quick_answer = true,
        compact_view = true,
        minimal_buttons = true,
        enable_web_search = false,        -- tri-state: false = Never
        skip_spoiler = true,
        use_surrounding_context = false,  -- tri-state: false = never
        requires = { "book_text" },
        blocked_hint = "Needs the book's text",
        enabled = true,
    }
end
local function world(custom, overrides)
    return Walk.new(ui, { custom = custom, overrides = overrides })
end
local DOORS = { { "list", "the Action Manager's list" }, { "hold", "the long press" } }

-- ------------------------------------------------------------------ own actions
for _idx, door in ipairs(DOORS) do
    local from = "from " .. door[2]

    TestRunner:test(from .. ": a page opened and closed changes nothing", function()
        local w = world({ fullAction() })
        w:open("Margin Notes", door[1])
        TestRunner:assertEqual(w:row("quick").tick, true, "the page shows the Quick switch as it is stored (on)")
        TestRunner:assertEqual(w:value("web"), "Never", "and Never for the web search")
        w:act("close")
        TestRunner:assertEqual(table.concat(w:storedDiff(), "; "), "", "nothing changed")
    end)

    TestRunner:test(from .. ": each pick changes that setting alone", function()
        local w = world({ fullAction() })
        for _j, case in ipairs({
            { "accept_quick_answer: true -> nil", "row:quick" },
            { "text: Margin Notes -> Margin Notes II", "row:name", "type:Margin Notes II", "tap:Save" },
            { "description: A custom action with everything set -> Short.", "row:description", "type:Short.", "tap:Save" },
            { "prompt: Explain {highlighted_text} in the margin's voice. -> Say {highlighted_text}.",
                "row:prompt", "type:Say {highlighted_text}.", "tap:Save" },
            { "enable_web_search: false -> true", "row:web", "tap:Always" },
            { "api_params.temperature: 0.3 -> nil", "row:temperature", "spin:extra" },
            { "behavior_variant: none -> mini", "row:behavior", "tap:Claude Style (Mini)" },
            { "use_notebook: true -> nil", "row:notebook" },
            { "", "row:on" },   -- (kept in a list of its own, not in the action)
        }) do
            w:reset()
            w:open("Margin Notes", door[1])
            for i = 2, #case do w:act(case[i]) end
            TestRunner:assertTrue(w:atPage(), case[1] .. ": the page is on top again")
            local changed = diff(w.before.stored[1][1], w.data.custom_actions[1])
            TestRunner:assertEqual(table.concat(changed, "; "), case[1], table.concat(case, " ", 2))
        end
    end)

    TestRunner:test("Duplicate " .. from .. " keeps the action's settings", function()
        local w = world({ fullAction() })
        w:open("Margin Notes", door[1])
        w.pm:duplicateAction(w.opened)
        local copy = w.data.custom_actions[2]
        TestRunner:assertTrue(type(copy) == "table", "a second action was stored")
        local want = deep(w.data.custom_actions[1])
        want.text = copy.text                 -- the copy has its own name
        want.enabled = nil                    -- a new action is on without saying so
        TestRunner:assertTrue(type(copy.id) == "string" and copy.id ~= want.id, "and its own id (B576)")
        want.id = copy.id
        TestRunner:assertEqual(table.concat(diff(want, copy), "; "), "", "every setting came along")
    end)
end

TestRunner:test("a new action is stored as it was filled in, and nothing beside it", function()
    local w = world({})
    w:addAction()
    w:go("type:Fresh", "tap:Prompt →", "type:Say hello to {highlighted_text}.", "tap:Create")
    local rec = w.data.custom_actions[1]
    TestRunner:assertTrue(type(rec) == "table" and #w.data.custom_actions == 1, "one action was stored")
    TestRunner:assertTrue(type(rec.id) == "string", "with an id")
    rec.id = nil
    TestRunner:assertEqual(table.concat(diff({}, rec), "; "),
        "context: nil -> highlight; enabled: nil -> true; include_book_context: nil -> true; "
            .. "prompt: nil -> Say hello to {highlighted_text}.; text: nil -> Fresh", "the title and the author go along, as its page shows")
end)

-- ------------------------------------------------------------------ built-ins
-- One that ships a temperature, a reasoning pin or a behavior of its own: the
-- fields a Save used to store whenever they were set
local function pinnedBuiltins()
    local out = {}
    for _idx, context in ipairs({ "highlight", "book", "library", "general" }) do
        for _j, a in ipairs(Actions.getForContext(context)) do
            if not a.local_handler and (a.reasoning_config ~= nil or a.behavior_variant ~= nil
                    or (a.api_params and a.api_params.temperature)) then
                out[#out + 1] = { context = context, action = a }
            end
        end
    end
    return out
end

TestRunner:test("a built-in's page opened and closed stores nothing, from either door", function()
    local seen = 0
    for _idx, one in ipairs(pinnedBuiltins()) do
        for _j, door in ipairs(DOORS) do
            if not (one.action.picture_only and door[1] == "list") then
                local w = world()
                w:open(one.action.id, door[1])
                w:act("close")
                TestRunner:assertEqual(table.concat(w:storedDiff(), "; "), "", one.action.id .. " from " .. door[2])
                seen = seen + 1
            end
        end
    end
    TestRunner:assertTrue(seen > 20, "built-ins with values of their own were found (" .. seen .. ")")
end)

TestRunner:test("a built-in's stored setting stays when another is picked, and nothing joins the two", function()
    local key = "highlight:explain"
    local w = world({}, { [key] = { domain = "philosophy" } })
    w:open("explain"):go("row:web", "tap:Always")
    TestRunner:assertEqual(table.concat(diff({ domain = "philosophy" }, w.data.builtin_action_overrides[key]), "; "),
        "enable_web_search: nil -> true")
    w:go("row:web", "tap:Never")
    TestRunner:assertEqual(table.concat(diff({ domain = "philosophy" }, w.data.builtin_action_overrides[key]), "; "), "",
        "set back: the domain alone, as before")
end)

TestRunner:test("stored values that only repeat the shipped ones go with the next change", function()
    local one = pinnedBuiltins()[1]
    local builtin, stale = one.action, {}
    if builtin.api_params and builtin.api_params.temperature then stale.temperature = builtin.api_params.temperature end
    if builtin.behavior_variant then stale.behavior_variant = builtin.behavior_variant end
    if builtin.reasoning_config ~= nil then stale.reasoning_config = deep(builtin.reasoning_config) end
    local key = one.context .. ":" .. builtin.id
    local w = world({}, { [key] = stale })
    w:open(builtin.id):act("row:book_info")
    TestRunner:assertEqual(table.concat(diff({}, w.data.builtin_action_overrides[key] or {}), "; "),
        "include_book_context: nil -> " .. tostring(not builtin.include_book_context), builtin.id .. ": the change alone")
    w:act("row:book_info")
    TestRunner:assertTrue(w.data.builtin_action_overrides[key] == nil, "and taken back, the action follows releases again")
end)

-- The action as a request gets it, after a pick
local function asRun(w, id)
    w.service.actions_cache = nil
    return w:action(id, "hold")
end

-- A built-in that ships with the domain left out (B762). The Domain picker
-- cleared the switch to nil for "Global"; written as nil into the override it
-- was no entry at all, so the action kept leaving the domain out behind a row
-- that read "Domain: Global" until the editor was opened again.
TestRunner:test("a built-in that leaves the domain out can be given it back, from either door, and set back", function()
    local id, key = "fact_check", "highlight:fact_check"
    TestRunner:assertEqual(Actions.getById(id).skip_domain, true, "Fact Check ships with the domain left out")
    for _idx, door in ipairs(DOORS) do
        local from = "from " .. door[2]
        local w = world()
        w:open(id, door[1])
        TestRunner:assertEqual(w:value("domain"), "None", from .. ": the row shows the shipped state")
        w:go("row:domain", "tap:Follow global")
        TestRunner:assertEqual(w:value("domain"), "Follow global (None)", from .. ": the row shows the pick")
        TestRunner:assertEqual(table.concat(diff({}, w.data.builtin_action_overrides[key]), "; "), "skip_domain: nil -> false")
        TestRunner:assertEqual(asRun(w, id).skip_domain, false, from .. ": the action a run gets uses the domain")
        -- opened again it shows the pick
        w:act("close")
        w:open(id, door[1])
        TestRunner:assertEqual(w:value("domain"), "Follow global (None)", from .. ": opened again, the row still shows the pick")
        -- and back to the shipped state: nothing is stored, the action follows releases again
        w:go("row:domain", "tap:None (default)")
        TestRunner:assertTrue(w.data.builtin_action_overrides[key] == nil, from .. ": set back to None, nothing is stored")
        TestRunner:assertEqual(asRun(w, id).skip_domain, true, from .. ": and the action leaves the domain out again")
    end
end)

TestRunner:test("a built-in that uses the domain can be set to leave it out", function()
    local w = world()
    w:open("explain"):go("row:domain", "tap:None")
    TestRunner:assertEqual(table.concat(diff({}, w.data.builtin_action_overrides["highlight:explain"]), "; "), "skip_domain: nil -> true")
end)

-- the behavior a request for this action resolves to, by the request's own resolver
local function resolvedSource(action)
    local _text, source = require("koassistant.prompts.system_prompts").resolveBehavior({
        behavior_variant = action.behavior_variant,
        behavior_override = action.behavior_override,
        global_variant = "standard",
    })
    return source
end

-- A built-in that ships with a behavior of its own (B914). The Behavior picker
-- cleared the variant to nil for "Global (use setting)"; written as nil into the
-- override it was no entry at all, so the action kept its shipped behavior and
-- the row read the shipped one again the next time the editor was opened.
TestRunner:test("a built-in that ships its own behavior can be set to the reader's, from either door, and set back", function()
    local id, key = "translate", "highlight:translate"
    TestRunner:assertEqual(Actions.getById(id).behavior_variant, "translator_direct", "Translate ships with the translator's behavior")
    for _idx, door in ipairs(DOORS) do
        local from = "from " .. door[2]
        local w = world()
        w:open(id, door[1])
        TestRunner:assertEqual(w:value("behavior"), "Direct Translator", from .. ": the row shows the shipped behavior")
        TestRunner:assertEqual(resolvedSource(asRun(w, id)), "variant", from .. ": untouched, a request takes the action's own")
        w:go("row:behavior", "tap:Follow global")
        TestRunner:assertEqual(w:value("behavior"), "Follow global (Claude Style (Standard))", from .. ": the row shows the pick")
        TestRunner:assertEqual(table.concat(diff({}, w.data.builtin_action_overrides[key]), "; "), "behavior_variant: nil -> false")
        local run_action = asRun(w, id)
        TestRunner:assertTrue(run_action.behavior_variant == nil, from .. ": the action a run gets has no behavior of its own")
        TestRunner:assertEqual(resolvedSource(run_action), "global", from .. ": and a request takes the reader's")
        TestRunner:assertTrue(w:action(id, "list").behavior_variant == nil, from .. ": the manager's list entry says the same")
        w:act("close")
        w:open(id, door[1])
        TestRunner:assertEqual(w:value("behavior"), "Follow global (Claude Style (Standard))", from .. ": opened again, the row still shows the pick")
        w:go("row:behavior", "tap:Direct Translator")
        TestRunner:assertEqual(w:value("behavior"), "Direct Translator", from .. ": picked again, the row shows the shipped behavior")
        TestRunner:assertTrue(w.data.builtin_action_overrides[key] == nil, from .. ": set back, nothing is stored")
        TestRunner:assertEqual(asRun(w, id).behavior_variant, "translator_direct", from .. ": and the action has its own again")
    end
end)

TestRunner:test("every built-in that ships its own behavior takes the reader's", function()
    local seen = 0
    for _idx, one in ipairs(pinnedBuiltins()) do
        local a = one.action
        if a.behavior_variant ~= nil then
            seen = seen + 1
            local w = world()
            w:open(a.id, "hold"):go("row:behavior", "tap:Follow global")
            TestRunner:assertEqual(w.data.builtin_action_overrides[one.context .. ":" .. a.id].behavior_variant, false,
                a.id .. " (ships " .. tostring(a.behavior_variant) .. "): the pick is stored")
            TestRunner:assertEqual(resolvedSource(asRun(w, a.id)), "global", a.id .. ": a request takes the reader's")
        end
    end
    TestRunner:assertTrue(seen >= 5, "the built-ins that ship a behavior were found (" .. seen .. ")")
end)

TestRunner:test("a text of the reader's own over a shipped behavior, then their setting: the text goes and the pick holds", function()
    local id, key = "translate", "highlight:translate"
    local w = world({}, { [key] = { behavior_override = "Answer as a patient tutor." } })
    TestRunner:assertEqual(resolvedSource(asRun(w, id)), "override", "the reader's own text decides while it is stored")
    w:open(id)
    TestRunner:assertEqual(w:value("behavior"), "Custom")
    w:act("row:quick")
    TestRunner:assertEqual(table.concat(diff({ behavior_override = "Answer as a patient tutor.", accept_quick_answer = true },
        w.data.builtin_action_overrides[key]), "; "), "", "another pick keeps the text alone (no stored behavior beside it)")
    w:go("row:quick", "row:behavior", "tap:Follow global")
    TestRunner:assertEqual(table.concat(diff({ behavior_variant = false }, w.data.builtin_action_overrides[key]), "; "), "",
        "the text is gone and the pick is stored")
    TestRunner:assertEqual(resolvedSource(asRun(w, id)), "global", "a request takes the reader's")
end)

-- ------------------------------------------------------------------ the guard
TestRunner:test("no window stores a record it built itself", function()
    local function read(path)
        local f = assert(io.open(PLUGIN_DIR .. path, "r"))
        local text = f:read("*a")
        f:close()
        return text
    end
    local src = read("/koassistant/ui/action_editor.lua")
    local updates, merged = 0, 0
    for line in src:gmatch("[^\n]+") do
        if line:find("service:updateUserAction(", 1, true) then
            updates = updates + 1
            if line:find("ActionFields.merge(", 1, true) then merged = merged + 1 end
        end
    end
    TestRunner:assertTrue(updates >= 1, "the way an action is stored is still where this test looks")
    TestRunner:assertEqual(merged, updates, "every change of an own action goes through ActionFields.merge")
    TestRunner:assertTrue(src:find("service:addUserAction(ActionFields.merge(nil, state))", 1, true) ~= nil,
        "a new action is written by the same view of the state")
    TestRunner:assertTrue(read("/koassistant/ui/prompts_manager.lua"):find("updateUserAction(", 1, true) == nil,
        "and the manager writes no action itself")
end)

-- everything replaced goes back: one Lua process runs the whole suite
Walk.done()

return TestRunner:summary()
