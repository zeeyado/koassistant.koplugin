-- Unit tests for the reasoning wires of a provider with none of its own: the
-- shared base's customizeRequestBody turns the neutral api_params.custom_reasoning
-- record into the wire it names (koassistant/api/openai_compatible.lua). The
-- names are the ones a reader may write in custom_models.lua. Which record a
-- model gets is test_model_facts_general.lua's.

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

local CustomOpenAIHandler = require("koassistant.api.custom_openai")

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

local function customize(body, cr)
    return CustomOpenAIHandler:customizeRequestBody(body,
        { api_params = cr and { custom_reasoning = cr } or {} })
end

print("")
print(string.rep("=", 50))
print("  Unit Tests: Custom Provider Reasoning Wire")
print(string.rep("=", 50))

TestRunner:test("wire=effort ON writes reasoning_effort", function()
    local body = customize({ model = "some-model" },
        { wire = "effort", on = true, effort = "high" })
    TestRunner:eq(body.reasoning_effort, "high")
end)

TestRunner:test("wire=effort OFF with off_option writes the off value", function()
    local body = customize({ model = "some-model" },
        { wire = "effort", on = false, off_option = "none" })
    TestRunner:eq(body.reasoning_effort, "none")
end)

TestRunner:test("wire=effort OFF without off_option leaves the field untouched", function()
    local body = customize({ model = "some-model" },
        { wire = "effort", on = false })
    TestRunner:eq(body.reasoning_effort, nil)
end)

TestRunner:test("wire=enable_thinking writes a REAL boolean both ways", function()
    local on = customize({ model = "m" }, { wire = "enable_thinking", on = true })
    TestRunner:eq(on.chat_template_kwargs.enable_thinking, true)
    local off = customize({ model = "m" }, { wire = "enable_thinking", on = false })
    TestRunner:eq(off.chat_template_kwargs.enable_thinking, false, "off is boolean false, never nil")
end)

-- A body's fields as one line, tables opened
local function line(value)
    if type(value) ~= "table" then return tostring(value) end
    local parts = {}
    for key, v in pairs(value) do parts[#parts + 1] = key .. "=" .. line(v) end
    table.sort(parts)
    return "{" .. table.concat(parts, " ") .. "}"
end

TestRunner:test("the other wires, on, off, and with a level", function()
    for wire, want in pairs({
        chat_template = {
            on = "{chat_template_kwargs={enable_thinking=true thinking=true} model=m}",
            off = "{chat_template_kwargs={enable_thinking=false thinking=false} model=m}",
            high = "{chat_template_kwargs={enable_thinking=true thinking=true} model=m reasoning_effort=high}",
        },
        enable_thinking_top = {
            on = "{enable_thinking=true model=m}",
            off = "{enable_thinking=false model=m}",
            high = "{enable_thinking=true model=m reasoning_effort=high}",
        },
        thinking = {
            on = "{model=m}",  -- its default: nothing to say
            off = "{model=m thinking={type=disabled}}",
            high = "{model=m reasoning_effort=high}",
        },
        reasoning = {
            on = "{model=m reasoning={enabled=true}}",
            off = "{model=m reasoning={enabled=false}}",
            high = "{model=m reasoning={effort=high}}",
        },
    }) do
        TestRunner:eq(line(customize({ model = "m" }, { wire = wire, on = true })), want.on, wire .. " on")
        TestRunner:eq(line(customize({ model = "m" }, { wire = wire, on = false, effort = "low" })), want.off, wire .. " off")
        TestRunner:eq(line(customize({ model = "m" }, { wire = wire, on = true, effort = "high" })), want.high,
            wire .. " at high")
    end
    TestRunner:eq(line(customize({ model = "m" }, { wire = "thinking", on = true, default_off = true })),
        "{model=m thinking={type=enabled}}", "a model that is quiet unless asked is asked")
    TestRunner:eq(line(customize({ model = "m" }, { wire = "no_such_wire", on = true, effort = "high" })), "{model=m}",
        "a name nobody knows sends nothing")
end)

TestRunner:test("every name in the sample file is a wire, and every wire is in it", function()
    local dir = debug.getinfo(1, "S").source:match("@?(.*)/tests/unit/") or "."
    local handle = assert(io.open(dir .. "/custom_models.lua.sample", "r"))
    local sample = handle:read("*a")
    handle:close()
    local names = {}
    -- (a name in quotes at a line's start, its request beside it)
    for name in sample:gmatch('\n%-%-%s+"([%w_]+)"%s%s+%a') do names[#names + 1] = name end
    table.sort(names)
    TestRunner:eq(table.concat(names, " "), "chat_template effort enable_thinking enable_thinking_top reasoning thinking")
    for _idx, name in ipairs(names) do
        TestRunner:eq(line(customize({ model = "m" }, { wire = name, on = false, off_option = "none" })) ~= "{model=m}",
            true, name .. " says off")
    end
end)

TestRunner:test("needs_temp_1 forces 1.0 only while reasoning is ON", function()
    local on = customize({ model = "m", temperature = 0.3 },
        { wire = "effort", on = true, effort = "low", needs_temp_1 = true })
    TestRunner:eq(on.temperature, 1.0, "forced while on")
    local off = customize({ model = "m", temperature = 0.3 },
        { wire = "effort", on = false, needs_temp_1 = true })
    TestRunner:eq(off.temperature, 0.3, "not forced while off")
end)

TestRunner:test("gpt-5-family rename: max_tokens becomes max_completion_tokens", function()
    local body = customize({ model = "gpt-5-anything", max_tokens = 100 }, nil)
    TestRunner:eq(body.max_completion_tokens, 100)
    TestRunner:eq(body.max_tokens, nil)
end)

print("")
print(string.rep("-", 50))
print(string.format("  Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
print(string.rep("-", 50))
return TestRunner.failed == 0
