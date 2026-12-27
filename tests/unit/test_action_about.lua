-- What each built-in action says of itself where its button is held (B1077): one
-- sentence (`about`) and, where there is one, the page of the settings that is about it
-- (`settings`). Every built-in is asked, so a new one without its sentence, or a page of
-- the settings that is renamed or goes, fails here and not on a reader's screen. The
-- window itself is test_action_hold.lua's.
--
-- Run: lua tests/unit/test_action_about.lua  (or lua tests/run_tests.lua --unit)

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

local Walk = require("editor_walk")
local ui = Walk.start()
local ActionHold = require("koassistant.ui.action_hold")
local Actions = require("koassistant.prompts.actions")

local EM_DASH = "\226\128\148"

-- Every built-in, in a fixed order: { id, action, context }
local function builtins()
    local out = {}
    for context, group in pairs(Actions.getAllBuiltin()) do
        for id, action in pairs(group) do out[#out + 1] = { id = id, action = action, context = context } end
    end
    table.sort(out, function(a, b) return a.context .. a.id < b.context .. b.id end)
    return out
end

TestRunner:test("every built-in says what it does in one short sentence of its own", function()
    local seen, count = {}, 0
    for _idx, one in ipairs(builtins()) do
        local about = one.action.about
        TestRunner:assertEqual(type(about), "string", one.id .. " has no `about`")
        local _text, letters = about:gsub("[^\128-\191]", "")
        TestRunner:assertTrue(letters >= 15 and letters <= 105, one.id .. ": " .. letters .. " letters")
        TestRunner:assertTrue(about:find("%.$") ~= nil, one.id .. ": ends with a full stop")
        TestRunner:assertEqual(about:find("[\n%%]"), nil, one.id .. ": one line, nothing to fill in")
        TestRunner:assertEqual(about:find(EM_DASH, 1, true), nil, one.id .. ": no em dash")
        TestRunner:assertTrue(seen[about] == nil or seen[about] == one.id, one.id .. " says the same as " .. tostring(seen[about]))
        seen[about] = one.id
        count = count + 1
    end
    TestRunner:assertTrue(count >= 60, "built-ins looked at: " .. count)
end)

TestRunner:test("the settings of what it runs are a page, or a row, that is there", function()
    local Schema = require("koassistant.ui.settings_schema")
    local count = 0
    for _idx, one in ipairs(builtins()) do
        if one.action.settings then
            TestRunner:assertTrue(Schema:getItemById(one.action.settings) ~= nil,
                one.id .. ": no settings of the name " .. tostring(one.action.settings))
            count = count + 1
        end
    end
    TestRunner:assertTrue(count >= 20, "with settings: " .. count)
end)

TestRunner:test("every built-in's window: its name, its sentence, words on every row", function()
    local walk = Walk.new(ui, { features = {} })
    walk.plugin._xrayTapOpens = function() return true end
    local real = ActionHold.runButtons
    ActionHold.runButtons = function() return { { label = "More models…", run = function() end } } end
    local PanelTiles = require("koassistant.ui.panel_tiles")
    local window, tiles = PanelTiles.window, 0
    PanelTiles.window = function() tiles = tiles + 1 end
    local ok, err = pcall(function()
        for _idx, one in ipairs(builtins()) do
            local shown, before = #ui.stack, tiles
            ActionHold.show(walk.plugin, one.action, { surface = "highlight", run = function() end })
            if tiles > before then
                TestRunner:assertEqual(#ui.stack, shown, one.id .. " has its tile's window")
            else
                TestRunner:assertEqual(#ui.stack, shown + 1, one.id .. ": one window")
                local w = ui:top()
                TestRunner:assertEqual(w.title:match("^[^\n]*"), one.action.text, one.id)
                TestRunner:assertTrue(((w.title or "") .. (w.text or "")):find(one.action.about, 1, true) ~= nil, one.id)
                for _j, row in ipairs(w.buttons) do
                    for _k, b in ipairs(row) do
                        TestRunner:assertTrue(type(b.text) == "string" and b.text ~= "" or b.text_func ~= nil,
                            one.id .. ": a row without words")
                    end
                end
                ui:tap("Close")
            end
        end
    end)
    ActionHold.runButtons, PanelTiles.window = real, window
    if not ok then error(err, 0) end
    TestRunner:assertEqual(tiles, 2, "Switch model and Quick Answer")
end)

Walk.done()

return TestRunner:summary()
