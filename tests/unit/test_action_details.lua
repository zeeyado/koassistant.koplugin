-- Action Details says what a run of the action does (B915).
--
-- The window read "Global" for four things a request does not take from the
-- global setting alone: the model of an action with a tier (Translate runs on
-- the fast model), web search and the domain of an action that names neither
-- (the chat's chip and the book's value come first), and it read "Configured"
-- for an action that turns reasoning off for every provider. An action's own
-- cap on the answer's length was shown nowhere, and the same window opened
-- from an action's long-press menu read "Temperature: Global" and "(None)"
-- for the prompt of a built-in, because that door hands it the action as the
-- service holds it (the temperature under api_params, the prompt as a
-- template's name).
--
-- The plugin's own manager and service, with the window recorded
-- (tests/lib/ui_recorder.lua). The request's side of each row is the bake's
-- (tests/unit/test_run_options.lua, test_model_tiers.lua, test_reasoning.lua).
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
local Recorder = require("ui_recorder")

print("")
print(string.rep("=", 50))
print("  Action Details: what a run of the action does")
print(string.rep("=", 50))

-- the manager's list window is KOReader's Menu, which this file never shows
local MENU = "ui/widget/menu"
local had_menu = package.loaded[MENU]
if not had_menu then
    local ok = pcall(require, MENU)
    if not ok then package.loaded[MENU] = { new = function(_c, o) return o or {} end, extend = function(_c, o) return o or {} end } end
end
local ui = Recorder.install()
local PromptsManager = require("koassistant.ui.prompts_manager")
local ActionService = require("koassistant.prompts.action_service")
local ModelConstraints = require("koassistant.request.model_constraints")

local function world(custom, features)
    local data = { custom_actions = custom or {}, builtin_action_overrides = {}, features = features or {} }
    local settings = {
        readSetting = function(_s, k) return data[k] end,
        saveSetting = function(_s, k, v) data[k] = v end,
        delSetting = function(_s, k) data[k] = nil end,
        flush = function() end,
    }
    local service = ActionService:new(settings)
    if service.init then service:init() end
    local plugin = { settings = settings, action_service = service,
        getProviderDisplayName = function(_s, id) return tostring(id) end }
    local pm = PromptsManager:new(plugin)
    pm.refreshMenu = function() end
    pm.show = function() end
    return pm, service
end
local function reset()
    for i = #ui.stack, 1, -1 do ui.stack[i] = nil end
    for i = #ui.shown, 1, -1 do ui.shown[i] = nil end
end
-- the two doors the window is opened from: the Action Manager's list entry,
-- and the action as the service hands it to the long-press menu
local function listEntry(pm, id)
    pm:loadPrompts()
    for _idx, p in ipairs(pm.prompts) do
        if p.id == id then return p end
    end
    error("the manager lists no action with the id " .. id)
end
local function serviceAction(service, context, id)
    service.actions_cache = nil
    for _idx, p in ipairs(service:getAllPrompts(context, true)) do
        if p.id == id then return p end
    end
    error("the service has no action with the id " .. id)
end
-- the window's text for an action
local function details(pm, action)
    reset()
    pm:showPromptDetails(action)
    local top = ui:top()
    assert(top and type(top.text) == "string", "Action Details shows a text window")
    return top.text
end
-- one row of it ("Label: value" up to the line's end, or to the next " | ")
local function row(text, label)
    local at = text:find("\n" .. label .. ": ", 1, true) or (text:sub(1, #label + 2) == label .. ": " and 0)
    if not at then
        local inline = text:find("  |  " .. label .. ": ", 1, true)
        if not inline then return nil end
        at = inline + 4
    end
    local from = at + #label + 3
    local line_end = text:find("\n", from, true) or (#text + 1)
    local value = text:sub(from, line_end - 1)
    local bar = value:find("  |  ", 1, true)
    if bar then value = value:sub(1, bar - 1) end
    return value
end

TestRunner:test("the model row names the tier an action runs on, as the editors do", function()
    local pm = world()
    local text = details(pm, listEntry(pm, "translate"))
    TestRunner:assertEqual(row(text, "Provider/Model"), "Global / Global (tier: Fast)", "Translate runs on the fast model")
    -- an action without a tier keeps the plain word
    TestRunner:assertEqual(row(details(pm, listEntry(pm, "connect")), "Provider/Model"), "Global / Global", "no tier")
    -- with the tiers switched off (Settings: use_action_tiers) the hint is not live
    local pm_off = world(nil, { use_action_tiers = false })
    TestRunner:assertEqual(row(details(pm_off, listEntry(pm_off, "translate")), "Provider/Model"), "Global / Global",
        "tiers off: the reader's own model")
    -- a pinned model, and a tier inside a pinned provider, as the editors word them
    local pm_own = world({
        { text = "Pinned Model", context = "highlight", prompt = "x {highlighted_text}",
            provider = "anthropic", model = "claude-sonnet-5-5", enabled = true },
        { text = "Pinned Provider", context = "highlight", prompt = "x {highlighted_text}",
            provider = "anthropic", enabled = true },
    })
    pm_own:loadPrompts()
    local by_name = {}
    for _idx, p in ipairs(pm_own.prompts) do by_name[p.text] = p end
    TestRunner:assertEqual(row(details(pm_own, by_name["Pinned Model"]), "Provider/Model"),
        "anthropic / claude-sonnet-5-5")
    TestRunner:assertEqual(row(details(pm_own, by_name["Pinned Provider"]), "Provider/Model"),
        "anthropic / Provider default")
    -- one copy of the words: the editor's, for its screens and for this window
    for path, call in pairs({ ["koassistant/ui/prompts_manager.lua"] = "Editor.modelText(prompt, features)",
            ["koassistant/ui/action_editor.lua"] = "ActionEditor.modelText(state, features)" }) do
        local src = io.open(path, "r"):read("*a")
        TestRunner:assertTrue(src:find(call, 1, true) ~= nil, path .. " takes the words from there")
        TestRunner:assertTrue(src:find('.model or _("Global")', 1, true) == nil, path .. ": no second copy that reads bare Global")
    end
end)

TestRunner:test("web search: an action that leaves it open follows the chip, the book, then the global setting", function()
    local pm = world()
    TestRunner:assertEqual(row(details(pm, listEntry(pm, "connect")), "Web Search"),
        "Follows the Web chip, then the book's setting, then the global one")
    TestRunner:assertEqual(row(details(pm, listEntry(pm, "fact_check")), "Web Search"), "Always")
    TestRunner:assertEqual(row(details(pm, listEntry(pm, "explain")), "Web Search"), "Never")
end)

TestRunner:test("the domain: a row of its own; an action that names none follows the book's, then the global one", function()
    local pm = world({
        { text = "Own Domain", context = "highlight", prompt = "x {highlighted_text}", domain = "synthesis", enabled = true },
    })
    local text = details(pm, listEntry(pm, "explain"))
    TestRunner:assertEqual(row(text, "Domain"), "Follows the book's, then the global one")
    TestRunner:assertTrue(text:find("\nDomain: ", 1, true) ~= nil, "on its own line")
    TestRunner:assertTrue(text:find("  |  Domain", 1, true) == nil, "no longer beside Skip Language")
    TestRunner:assertEqual(row(text, "Skip Language"), "No")
    -- an action that takes no domain, and one with a domain of its own (its name, not its id)
    TestRunner:assertEqual(row(details(pm, listEntry(pm, "fact_check")), "Domain"), "None")
    pm:loadPrompts()
    local own
    for _idx, p in ipairs(pm.prompts) do
        if p.text == "Own Domain" then own = p end
    end
    TestRunner:assertEqual(row(details(pm, own), "Domain"), "Synthesis")
end)

TestRunner:test("reasoning: a table that turns it off for every provider reads Force OFF", function()
    local pm = world()
    local reasoningText = require("koassistant.ui.action_editor").reasoningText
    local function shown(config) return reasoningText({ reasoning_config = config }) end
    TestRunner:assertEqual(shown({ default = "off" }), "Force OFF", "the shipped library actions' value")
    TestRunner:assertEqual(shown({ default = false }), "Force OFF")
    TestRunner:assertEqual(shown("off"), "Force OFF", "the plain choice, as before")
    TestRunner:assertEqual(shown({ default = "on" }), "Force ON")
    TestRunner:assertEqual(shown({ default = true }), "Force ON")
    TestRunner:assertEqual(shown({ anthropic = { effort = "high" }, default = "off" }), "A:H, others:OFF",
        "a provider's own value, then what every other provider gets")
    TestRunner:assertEqual(shown({ anthropic = { effort = "high" } }), "A:H", "no default: nothing added")
    TestRunner:assertEqual(shown({}), "Configured", "a table that says nothing the window knows")
    TestRunner:assertEqual(reasoningText({}), "Global")
    -- the window agrees with the request for every one of these
    for _idx, case in ipairs({
        { { default = "off" }, "off" }, { { default = false }, "off" },
        { { default = "on" }, "on" }, { { default = true }, "on" },
    }) do
        local parsed = ModelConstraints.parseActionReasoning({ reasoning_config = case[1] }, "some_provider")
        TestRunner:assertEqual(parsed and parsed.force, case[2], "the request's reading")
    end
    -- and in the window itself
    TestRunner:assertEqual(row(details(pm, listEntry(pm, "suggest_from_library")), "Reasoning"), "Force OFF")
end)

TestRunner:test("an action's own cap on the answer's length has a row; an action without one has none", function()
    local pm = world()
    local text = details(pm, listEntry(pm, "xray"))
    TestRunner:assertEqual(row(text, "Max tokens"), "65536 (or the model's limit, if lower)")
    TestRunner:assertTrue(details(pm, listEntry(pm, "explain")):find("Max tokens", 1, true) == nil, "no row for Explain")
    -- a custom action stores the cap as a field of its own
    local pm_own = world({
        { text = "Capped", context = "highlight", prompt = "x {highlighted_text}", max_tokens = 1234, enabled = true },
    })
    pm_own:loadPrompts()
    for _idx, p in ipairs(pm_own.prompts) do
        if p.text == "Capped" then
            TestRunner:assertEqual(row(details(pm_own, p), "Max tokens"), "1234 (or the model's limit, if lower)")
        end
    end
end)

TestRunner:test("both doors show one window: the list entry and the long-press menu's action", function()
    local pm, service = world()
    for _idx, id in ipairs({ "explain", "translate", "connect" }) do
        local from_list = details(pm, listEntry(pm, id))
        local from_hold = details(pm, serviceAction(service, "highlight", id))
        TestRunner:assertEqual(from_hold, from_list, id .. ": the same text from both doors")
        TestRunner:assertTrue(row(from_hold, "Temperature") ~= "Global", id .. ": its own temperature")
        TestRunner:assertTrue(from_hold:find("─── Action Prompt ───\n(None)", 1, true) == nil, id .. ": its prompt")
    end
end)

ui:restore()
if not had_menu then package.loaded[MENU] = nil end
-- (a later file loads these again under its own stand-ins)
package.loaded["koassistant.ui.prompts_manager"] = nil

return TestRunner:summary()
