-- The model button in the highlight menu and the dictionary popup
-- (koassistant/ui/model_switch.lua, #86 / B345 step 4): its list is the favorites
-- in their order, then the recent "More models…" picks not already listed, with
-- keyless providers left out; its label is the model in effect.
--
-- Run: lua tests/unit/test_model_switch.lua  (or lua tests/run_tests.lua --unit)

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
end
setupPaths()
require("mock_koreader")
local ModelSwitch = require("koassistant.ui.model_switch")
local TestRunner = require("test_runner"):new()

local function names(list)
    local out = {}
    for _idx, e in ipairs(list) do out[#out + 1] = e.model .. (e.favorite and "*" or "") end
    return table.concat(out, " | ")
end

TestRunner:test("favorites first in their order, then recent picks not already listed", function()
    local features = {
        favorite_models = { { provider = "openai", model = "b" }, { provider = "anthropic", model = "a" } },
        run_recent_models = { { provider = "anthropic", model = "a" }, { provider = "xai", model = "c" } },
    }
    TestRunner:assertEqual(names(ModelSwitch.entries(features)), "b* | a* | c", "order and marks")
end)

TestRunner:test("a provider without a key is left out; nothing saved lists nothing", function()
    local features = { favorite_models = { { provider = "groq", model = "x" }, { provider = "openai", model = "y" } } }
    TestRunner:assertEqual(names(ModelSwitch.entries(features, function(p) return p ~= "groq" end)), "y*",
        "keyless skipped")
    TestRunner:assertEqual(#ModelSwitch.entries({}), 0, "empty")
end)

TestRunner:test("label: the model in effect, with the robot when emoji icons are on", function()
    local features = { enable_emoji_icons = true }
    local plugin = {
        settings = { readSetting = function() return features end },
        getCurrentModel = function() return "claude-sonnet-5" end,
    }
    TestRunner:assertEqual(ModelSwitch.label(plugin), "\u{1F916} claude-sonnet-5", "emoji")
    features.enable_emoji_icons = false
    TestRunner:assertEqual(ModelSwitch.label(plugin), "Model: claude-sonnet-5", "words")
end)

TestRunner:test("relabel: the held button gets the new label at its own width", function()
    local plugin = {
        settings = { readSetting = function() return {} end },
        getCurrentModel = function() return "gpt-6" end,
    }
    local calls = {}
    local btn = { width = 240 }
    function btn:setText(text, width) calls[#calls + 1] = text .. "@" .. width end
    function btn:refresh() calls[#calls + 1] = "refresh" end
    local holder = { getButtonById = function(_self, id) return id == "koa_model" and btn or nil end }
    ModelSwitch.relabel(plugin, holder, "koa_model")
    TestRunner:assertEqual(table.concat(calls, " "), "Model: gpt-6@240 refresh", "set then refresh")
    -- A closed menu (no holder) or a missing button changes nothing
    ModelSwitch.relabel(plugin, nil, "koa_model")
    ModelSwitch.relabel(plugin, holder, "other")
    TestRunner:assertEqual(#calls, 2, "no call without a button")
end)

TestRunner:test("entries: a chat's own model and the reader's lead the list when they are listed nowhere (B806)", function()
    local features = {
        favorite_models = { { provider = "openai", model = "b" } },
        run_recent_models = { { provider = "xai", model = "c" } },
    }
    local first = { { provider = "anthropic", model = "chat" }, { provider = "openai", model = "b" },
        { provider = "groq", model = "mine" } }
    TestRunner:assertEqual(names(ModelSwitch.entries(features, nil, first)), "chat | mine | b* | c",
        "in their order, a favorite stays where it is and keeps its mark")
    TestRunner:assertEqual(names(ModelSwitch.entries(features, function(p) return p ~= "groq" end, first)),
        "chat | mine | b* | c", "the key filter is for favorites and recent picks")
    TestRunner:assertEqual(names(ModelSwitch.entries({}, nil, { { provider = "a", model = "x" }, { provider = "a", model = "x" } })),
        "x", "once")
end)

-- gearRows with the list and the panel stood in: what a pick and a changed
-- model do, for the reader's own model and for a chat's
local function gearHarness(chat)
    local state = { provider = "anthropic", model = "mine", switched = {}, picked = {}, closed = 0, after = 0 }
    local plugin = {
        settings = { readSetting = function() return {} end },
        getCurrentProvider = function() return state.provider end,
        getCurrentModel = function() return state.model end,
        switchModel = function(_self, provider, model)
            state.switched[#state.switched + 1] = provider .. "/" .. model
            state.provider, state.model = provider, model
        end,
        updateConfigFromSettings = function() end,
        onKOAssistantAISettings = function(_self, on_close) state.panel_close = on_close end,
    }
    local saved_show = ModelSwitch.show
    ModelSwitch.show = function(_plugin, on_switched, opts)
        state.list = { on_switched = on_switched, opts = opts }
    end
    local rows = ModelSwitch.gearRows(plugin, {
        close = function() state.closed = state.closed + 1 end,
        after = function() state.after = state.after + 1 end,
        chat = chat and {
            target = function() return "openai", "chat-model" end,
            pick = function(provider, model) state.picked[#state.picked + 1] = provider .. "/" .. model end,
        } or nil,
    })
    return state, rows, function() ModelSwitch.show = saved_show end
end

TestRunner:test("gearRows: the reader's model, switched for good, then Quick Settings (B806)", function()
    local state, rows, restore = gearHarness(false)
    TestRunner:assertEqual(#rows, 2, "two rows")
    TestRunner:assertEqual(rows[1][1].text, "Model: mine", "the model in effect first")
    TestRunner:assertEqual(rows[2][1].text, "Quick Settings")
    rows[1][1].callback()
    TestRunner:assertEqual(state.list.opts, nil, "the plain list: a pick switches the reader's model")
    state.list.on_switched()
    TestRunner:assertEqual(state.closed .. "/" .. state.after, "1/1", "a pick closes the menu and redraws the window")
    rows[2][1].callback()
    TestRunner:assertEqual(state.closed, 2, "the menu closes before the panel opens")
    state.provider, state.model = "openai", "other"
    state.panel_close()
    TestRunner:assertEqual(state.after, 2, "the window redraws when the panel closes")
    TestRunner:assertEqual(#state.picked, 0)
    restore()
end)

TestRunner:test("gearRows for a chat: the row names the chat's model and a pick is the chat's alone (B806)", function()
    local state, rows, restore = gearHarness(true)
    TestRunner:assertEqual(rows[1][1].text, "Model: chat-model", "the model the next reply goes to")
    rows[1][1].callback()
    local opts = state.list.opts
    TestRunner:assertEqual(opts.current.provider .. "/" .. opts.current.model, "openai/chat-model", "the list marks the chat's model")
    TestRunner:assertEqual(opts.first[1].model .. " " .. opts.first[2].model, "chat-model mine", "the chat's model and the reader's lead it")
    opts.pick("xai", "picked")
    TestRunner:assertEqual(table.concat(state.picked, " "), "xai/picked", "the chat gets the pick")
    TestRunner:assertEqual(#state.switched, 0, "the reader's own model is not switched")
    -- the reader's model changed in Quick Settings opened from the chat: the chat follows
    rows[2][1].callback()
    state.panel_close()
    TestRunner:assertEqual(#state.picked, 1, "the panel closed with the model as it was: nothing")
    rows[2][1].callback()
    state.provider, state.model = "groq", "new-mine"
    state.panel_close()
    TestRunner:assertEqual(state.picked[2], "groq/new-mine", "a model changed from inside the chat is the chat's model")
    restore()
end)

return TestRunner:summary()
