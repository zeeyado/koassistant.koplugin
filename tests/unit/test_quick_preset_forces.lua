-- Unit tests for koassistant/request/quick_preset.lua: THE quick-preset
-- facet-off rule (Dialogs.quickPresetForces, release-blocking six-pack [1]),
-- previously hand-duplicated at ~12 dispatch/label/toast sites, table-driven so
-- the maintainer's governance matrix reads as data; the asterisk on a button
-- the preset has changed, and what a chat has of its own behind it (B1052).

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

local QPF = require("koassistant.ui.dialogs").quickPresetForces
local QuickPreset = require("koassistant.request.quick_preset")

local TestRunner = { passed = 0, failed = 0 }
function TestRunner:test(name, fn)
    local ok, err = pcall(fn)
    if ok then self.passed = self.passed + 1; print("    ✓ " .. name)
    else self.failed = self.failed + 1; print("    ✗ " .. name); print("      Error: " .. tostring(err)) end
end
function TestRunner:eq(a, b, msg)
    if a ~= b then error(string.format("%s: expected %s, got %s",
        msg or "eq", tostring(b), tostring(a)), 2) end
end

print("")
print(string.rep("=", 50))
print("  Unit Tests: Quick Preset Forces")
print(string.rep("=", 50))

-- The governance matrix as data: { facet, quick_on, features, action, expected }
local CASES = {
    { "web off: quick on, component default-on, untouched",
        "web", true, {}, nil, true },
    { "web survives: the touch mark is the pin",
        "web", true, { _session_web_touched = true }, nil, false },
    { "web survives: action explicitly forces web on (matrix rule)",
        "web", true, {}, { enable_web_search = true }, false },
    { "web off: an action that merely ALLOWS web (nil flag) is not exempt",
        "web", true, {}, { enable_web_search = nil }, true },
    { "web survives: preset component disabled",
        "web", true, { quick_preset_web_off = false }, nil, false },
    { "web survives: quick not on",
        "web", false, {}, nil, false },
    { "tools off: quick on, untouched",
        "tools", true, {}, nil, true },
    { "tools off: NO action exemption even when the action forces web on (deliberate asymmetry)",
        "tools", true, {}, { enable_web_search = true }, true },
    { "tools survives: the touch mark is the pin",
        "tools", true, { _session_tools_touched = true }, nil, false },
    { "tools survives: preset component disabled",
        "tools", true, { quick_preset_tools_off = false }, nil, false },
    { "book info is no facet (removed 2026-10-20): never forced",
        "book_info", true, { quick_preset_book_info_off = true }, nil, false },
    { "domain survives: the preset leaves it alone as shipped",
        "domain", true, {}, nil, false },
    { "domain left out: Skip domain lens on",
        "domain", true, { quick_preset_skip_domain = true }, nil, true },
    { "domain survives: the action's own",
        "domain", true, { quick_preset_skip_domain = true }, { domain = "philosophy" }, false },
    { "domain survives: quick not on",
        "domain", nil, { quick_preset_skip_domain = true }, nil, false },
    { "unknown facet never forces",
        "reasoning", true, {}, nil, false },
    { "nil features never forces",
        "web", true, nil, nil, false },
}

for _idx, case in ipairs(CASES) do
    local name, facet, quick_on, features, action, expected =
        case[1], case[2], case[3], case[4], case[5], case[6]
    TestRunner:test(name, function()
        TestRunner:eq(QPF(facet, quick_on, features, action), expected)
    end)
end

-- What a button shows: { name, facet, own value, quick_on, features, the value
-- shown, whether it carries the asterisk }
local SHOWN = {
    { "a button that is on reads off, and Quick is why",
        "web", true, true, {}, false, true },
    { "one that was off anyway says nothing new",
        "web", false, true, {}, false, false },
    { "one that follows a setting nobody has set: neither",
        "tools", nil, true, {}, false, false },
    { "Quick off: the button's own value",
        "tools", true, false, {}, true, false },
    { "tapped while Quick is on: the reader's, on",
        "web", true, true, { _session_web_touched = true }, true, false },
    { "tapped while Quick is on: the reader's, off",
        "tools", false, true, { _session_tools_touched = true }, false, false },
    { "a preset that leaves the web alone",
        "web", true, true, { quick_preset_web_off = false }, true, false },
    { "a domain that Quick leaves out",
        "domain", true, true, { quick_preset_skip_domain = true }, false, true },
}
for _idx, case in ipairs(SHOWN) do
    TestRunner:test("shown: " .. case[1], function()
        local value, by_quick = QuickPreset.shown(case[2], case[3], case[4], case[5])
        TestRunner:eq(value, case[6], "value")
        TestRunner:eq(by_quick, case[7], "by Quick")
    end)
end

TestRunner:test("the asterisk and what it means go together", function()
    TestRunner:eq(QuickPreset.signed("Web OFF", true), "Web OFF*")
    TestRunner:eq(QuickPreset.signed("Web OFF", false), "Web OFF")
    TestRunner:eq(QuickPreset.note(true):sub(1, 2), "* ", "the line begins with the asterisk")
    TestRunner:eq(QuickPreset.note(false), nil, "no line where there is no asterisk")
    TestRunner:eq(QuickPreset.note(nil), nil)
end)

-- A chat's own Web and Text: { name, config, web, tools }
local OWN = {
    { "a chat with nothing behind it runs with its own",
        { enable_web_search = true, features = { _tools_active = false } }, true, false },
    { "begun with Quick on: what the bake put on record",
        { enable_web_search = false, features = { _tools_active = false,
            _before_quick = { web = true, tools = true } } }, true, true },
    { "only the part that was on record, the other as it runs",
        { enable_web_search = false, features = { _tools_active = false,
            _before_quick = { web = true } } }, true, false },
    { "after its first quick reply: what that put away",
        { enable_web_search = false, features = { _tools_active = false,
            _quick_reply_orig = { enable_web_search = true, tools_active = true } } }, true, true },
    { "put away as following the settings: so it does",
        { enable_web_search = false, features = { _tools_active = false,
            _quick_reply_orig = {} } }, nil, nil },
}
for _idx, case in ipairs(OWN) do
    TestRunner:test("own: " .. case[1], function()
        local web, tools = QuickPreset.own(case[2])
        TestRunner:eq(web, case[3], "web")
        TestRunner:eq(tools, case[4], "text")
    end)
end
TestRunner:test("own: no config at all", function()
    local web, tools = QuickPreset.own(nil)
    TestRunner:eq(web, nil)
    TestRunner:eq(tools, nil)
end)

TestRunner:test("setOwn: a default picked in the Reply box reaches every place the value is kept", function()
    local shared = { web = true, tools = true }
    local cfg = { enable_web_search = false, features = { _tools_active = false,
        _before_quick = shared, _session_web_touched = true, _session_tools_touched = true } }
    QuickPreset.setOwn(cfg, "web", false)
    local web, tools = QuickPreset.own(cfg)
    TestRunner:eq(web, false, "web, before the first reply")
    TestRunner:eq(tools, true, "text left alone")
    TestRunner:eq(cfg.features._session_web_touched, nil, "the pin goes with it")
    TestRunner:eq(cfg.features._session_tools_touched, true, "the other's stays")
    TestRunner:eq(shared.web, true, "a copy of the chat's settings holds the same record: not written")
    cfg = { enable_web_search = false, features = { _tools_active = false,
        _quick_reply_orig = { enable_web_search = true, tools_active = false } } }
    QuickPreset.setOwn(cfg, "tools", true)
    web, tools = QuickPreset.own(cfg)
    TestRunner:eq(web, true, "web left alone")
    TestRunner:eq(tools, true, "text, after a quick reply")
    TestRunner:eq(cfg.features._tools_active, true, "and what the chat runs with")
end)

print("")
print(string.rep("-", 50))
print(string.format("  Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
print(string.rep("-", 50))
return TestRunner.failed == 0
