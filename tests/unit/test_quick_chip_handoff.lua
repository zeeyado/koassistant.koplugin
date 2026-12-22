-- B912: the Quick chip turned off holds for an action tapped in the input window.
--
-- The input window seeds its chip from Quick Answer On by Default. A tap on an
-- action hands the chip's state to handlePredefinedPrompt as the dispatch
-- consumable _quick_answer_active, and handlePredefinedPrompt takes a run on
-- which all three consumables are absent for a direct entry (the highlight
-- menu, a gesture: no window, no chip), which it seeds from the default. The
-- chip stores "off" as nil, so a chip turned off was handed on as nothing said
-- and the default turned Quick on again.
--
-- These tests run the hand-off itself: the tap's own lines (what the window adds
-- to the run, and its one writer) and the direct-entry block, cut from
-- dialogs.lua, then the real bake.
--
-- Run: lua tests/unit/test_quick_chip_handoff.lua  (or lua tests/run_tests.lua --unit)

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
    return plugin_dir
end
local plugin_dir = setupPaths()
require("mock_koreader")
local Dialogs = require("koassistant.ui.dialogs")
local TestRunner = require("test_runner"):new()

local src
do
    local f = assert(io.open(plugin_dir .. "/koassistant/ui/dialogs.lua", "r"))
    src = f:read("*a")
    f:close()
end

--- The lines between two marks of the source, as a function of `args`.
local function cut(first, last, args, what, tail)
    local a = assert(src:find(first, 1, true), what .. ": first line not found")
    local b = assert(src:find(last, a, true), what .. ": last line not found")
    return assert(load("local " .. args .. " = ...\n" .. src:sub(a, b - 1) .. (tail or ""), "=dialogs.lua (" .. what .. ")"))
end

-- The input window's tap on an action: its part of the run read off the window,
-- then put on the configuration the request is made from
local windowPart = cut("local from_window = { typed = additional_input, state = {",
    "-- The window's Send book info switch and its language end with it", "cf, additional_input, session_web_search",
    "the tap", "\nreturn from_window")
local function tapLines(configuration)
    Dialogs.putWindowState(configuration.features, windowPart(configuration.features, "", false))
end
-- handlePredefinedPrompt's block that tells a direct entry from a window's tap
local entryBlock = cut("do\n        local tf = temp_config.features\n        if tf and tf._quick_answer_active == nil",
    "-- Minimal popup: consume its dispatch-scoped transients.", "temp_config, prompt, ui", "the direct-entry block")

-- A Quick preset whose model is on another provider: the bake's provider says
-- whether the preset was applied
local PRESET = { quick_preset_model_mode = "model", quick_preset_provider = "gemini", quick_preset_model = "gemini-fast" }
local EXPLAIN = { id = "explain", accept_quick_answer = true }
local PLAIN = { id = "connect" }

local function features(over)
    local f = {}
    for k, v in pairs(PRESET) do f[k] = v end
    for k, v in pairs(over or {}) do f[k] = v end
    return f
end

--- The run after the hand-off: handlePredefinedPrompt's copy, its direct-entry
--- block, the bake. Returns "quick" or "plain", and the chat's own features.
local function run(f, action)
    local temp = { features = {} }
    for k, v in pairs(f) do temp.features[k] = v end
    entryBlock(temp, action, nil)
    local cfg = { provider = "anthropic", model = "claude-sonnet-5", provider_settings = {}, features = temp.features }
    Dialogs._buildUnifiedRequestConfig(cfg, nil, action, nil)
    return cfg.provider == "gemini" and "quick" or "plain", temp.features
end

--- An action tapped in the input window, the chip as the reader left it.
local function tapInWindow(f, action)
    tapLines({ features = f })
    return run(f, action)
end

TestRunner:test("the chip turned off holds: Explain tapped in the window is no Quick answer, whatever the default", function()
    -- the window seeds the chip from the default (true), the reader's tap on
    -- it stores off as nil
    local how, chat = tapInWindow(features({ quick_answer_default = true, _session_quick_answer = nil }), EXPLAIN)
    TestRunner:assertEqual(how, "plain", "Quick on by default, the chip turned off")
    TestRunner:assertEqual(chat._session_quick_answer, nil, "and the chat does not start as a Quick chat, nor with a pick")
    how = tapInWindow(features({ quick_answer_default = true, _session_quick_answer = false }), EXPLAIN)
    TestRunner:assertEqual(how, "plain", "the same with off stored as false")
    how = tapInWindow(features({ quick_answer_default = false }), EXPLAIN)
    TestRunner:assertEqual(how, "plain", "the default off, the chip off")
end)

TestRunner:test("the chip on: Explain tapped in the window is a Quick answer", function()
    local how, chat = tapInWindow(features({ quick_answer_default = true, _session_quick_answer = true }), EXPLAIN)
    TestRunner:assertEqual(how, "quick", "seeded on by the default and left on")
    TestRunner:assertEqual(chat._session_quick_answer, true, "the chat is a Quick chat")
    how = tapInWindow(features({ quick_answer_default = false, _session_quick_answer = true }), EXPLAIN)
    TestRunner:assertEqual(how, "quick", "turned on by hand with the default off")
    how = tapInWindow(features({ quick_answer_default = true, _session_quick_answer = true }), PLAIN)
    TestRunner:assertEqual(how, "plain", "an action that does not take the preset stays as it is")
end)

TestRunner:test("the window's tap always says on or off, so it is never taken for a tap with no window", function()
    for _i, chip in ipairs({ "on", "off" }) do
        local f = features({ quick_answer_default = true })
        if chip == "on" then f._session_quick_answer = true end
        tapLines({ features = f })
        TestRunner:assertEqual(type(f._quick_answer_active), "boolean", "the chip " .. chip)
        TestRunner:assertEqual(f._quick_answer_active, chip == "on", "says " .. chip)
    end
end)

TestRunner:test("a long-press pick for this run still beats the chip", function()
    local how = tapInWindow(features({ quick_answer_default = true, _run_variant = { quick = true } }), EXPLAIN)
    TestRunner:assertEqual(how, "quick", "the chip off, Quick answer picked for this run")
    how = tapInWindow(features({ quick_answer_default = true, _session_quick_answer = true,
        _run_variant = { quick = false } }), EXPLAIN)
    TestRunner:assertEqual(how, "plain", "the chip on, Without Quick picked for this run")
end)

TestRunner:test("a tap with no window (the highlight menu, a gesture) follows the default, as before", function()
    local how, chat = run(features({ quick_answer_default = true }), EXPLAIN)
    TestRunner:assertEqual(how, "quick", "Quick on by default")
    TestRunner:assertEqual(chat._session_quick_answer, true, "and its replies stay quick")
    how = run(features({ quick_answer_default = false }), EXPLAIN)
    TestRunner:assertEqual(how, "plain", "the default off")
    how = run(features({ quick_answer_default = true }), PLAIN)
    TestRunner:assertEqual(how, "plain", "an action that does not take the preset")
    -- another chat's chip state left on a shared table never reaches it
    how, chat = run(features({ quick_answer_default = false, _session_quick_answer = true,
        _session_web_touched = true }), EXPLAIN)
    TestRunner:assertEqual(how, "plain", "a stale chip state is not inherited")
    TestRunner:assertEqual(chat._session_quick_answer, nil, "it is cleared")
    TestRunner:assertEqual(chat._session_web_touched, nil, "with its touch marks")
end)

TestRunner:summary()
return TestRunner.failed == 0
