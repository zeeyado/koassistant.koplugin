-- The model button in the highlight menu and the dictionary popup
-- (koassistant/ui/model_switch.lua, #86 / B345 step 4): its list is the favorites
-- in their order, then the recent "More models…" picks not already listed, with
-- keyless providers left out; its label is the model in effect. And the model of its
-- own that Select from Page Image can have (B1100): the two tabs, the gear, the Settings row.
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

TestRunner:test("relabel: the held button is built again with the new label, at its own width", function()
    local plugin = {
        settings = { readSetting = function() return require("plain_words")() end },
        getCurrentModel = function() return "gpt-6" end,
    }
    local calls = {}
    local btn = { width = 240, text = "Model: gpt-5.6-sol" }
    function btn:setText(text, width)
        self.text = text
        calls[#calls + 1] = text .. "@" .. width .. (self.did_truncation_tweaks and " built again" or "")
    end
    local holder = { getButtonById = function(_self, id) return id == "koa_model" and btn or nil end }
    ModelSwitch.relabel(plugin, holder, "koa_model")
    TestRunner:assertEqual(table.concat(calls, " "), "Model: gpt-6@240 built again")
    -- A closed menu (no holder), a missing button or the label it has already changes nothing
    ModelSwitch.relabel(plugin, nil, "koa_model")
    ModelSwitch.relabel(plugin, holder, "other")
    ModelSwitch.relabel(plugin, holder, "koa_model")
    TestRunner:assertEqual(#calls, 1, "no call without a button or without a change")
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

-- The tabs a list is opened with, the shown one in brackets: "[For this chat] | Global"
local function tabs(opts)
    local out = {}
    for i, tab in ipairs(opts.tabs) do out[i] = tab.active and "[" .. tab.text .. "]" or tab.text end
    return table.concat(out, " | ")
end

-- gearRows with the list and the panel stood in: what a pick and a changed
-- model do, for the reader's own model and for a chat's
local function gearHarness(chat, own)
    local state = { provider = "anthropic", model = "mine", switched = {}, picked = {}, followed = 0, closed = 0, after = 0,
        own = own ~= false }
    local plugin = {
        settings = { readSetting = function() return require("plain_words")() end },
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
            -- a chat on a model of its own, or one that follows the reader's
            target = function()
                if state.own then return "openai", "chat-model" end
                return state.provider, state.model
            end,
            follows = function() return not state.own end,
            pick = function(provider, model)
                state.picked[#state.picked + 1] = provider .. "/" .. model
                state.own = true
            end,
            follow = function()
                state.followed = state.followed + 1
                state.own = false
            end,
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

TestRunner:test("gearRows for a chat: the list opens on For this chat, where a pick is the chat's alone (B806)", function()
    local state, rows, restore = gearHarness(true)
    TestRunner:assertEqual(rows[1][1].text, "Model: chat-model (this chat)", "the model the next reply goes to, and that it is this chat's own")
    rows[1][1].callback()
    local opts = state.list.opts
    TestRunner:assertEqual(tabs(opts), "[For this chat] | Global",
        "the two tabs of every setting with two layers, this chat's first")
    TestRunner:assertEqual(opts.lead[1].text, "○ Follow global (mine)", "the way back to the reader's model, which it names")
    TestRunner:assertEqual(opts.current.provider .. "/" .. opts.current.model, "openai/chat-model", "the list marks the chat's model")
    TestRunner:assertEqual(opts.first[1].model .. " " .. opts.first[2].model, "chat-model mine", "the chat's model and the reader's lead it")
    opts.pick("xai", "picked")
    TestRunner:assertEqual(table.concat(state.picked, " "), "xai/picked", "the chat gets the pick")
    TestRunner:assertEqual(#state.switched, 0, "the reader's own model is not switched")
    -- Follow global: the chat's own pick goes
    opts.lead[1].callback()
    TestRunner:assertEqual(state.followed, 1, "the chat is told to follow")
    TestRunner:assertEqual(#state.switched, 0, "and nothing of the reader's changes")
    restore()
end)

TestRunner:test("a chat that follows: its row is plain, the Follow row is the marked one, no model row is", function()
    local state, rows, restore = gearHarness(true, false)
    TestRunner:assertEqual(rows[1][1].text, "Model: mine", "no mark of its own on the row")
    rows[1][1].callback()
    local opts = state.list.opts
    TestRunner:assertEqual(opts.lead[1].text, "● Follow global (mine)")
    TestRunner:assertEqual(opts.current, false, "no model row is marked beside it")
    TestRunner:assertEqual(opts.start.model, "mine", "More models… starts at the model in use")
    opts.lead[1].callback()
    TestRunner:assertEqual(state.followed, 0, "tapped as it is: nothing to change")
    restore()
end)

TestRunner:test("the Global tab: a pick is the reader's model for good, and the chat follows it", function()
    local state, rows, restore = gearHarness(true)
    rows[1][1].callback()
    state.list.opts.tabs[2].callback()
    local opts = state.list.opts
    TestRunner:assertEqual(tabs(opts), "For this chat | [Global]")
    TestRunner:assertEqual(opts.lead, nil, "no Follow row: this tab is what is followed")
    TestRunner:assertEqual(opts.current.provider .. "/" .. opts.current.model, "anthropic/mine", "the reader's own model is the marked one")
    TestRunner:assertEqual(#opts.first .. " " .. opts.first[1].model, "1 mine", "and is listed whether or not it is a favorite")
    -- the reader's model tapped as it is: a chat on a model of its own goes back to following
    opts.same()
    TestRunner:assertEqual(state.followed, 1, "the chat follows")
    TestRunner:assertEqual(#state.switched, 0, "nothing switched")
    opts.pick("groq", "new-mine")
    TestRunner:assertEqual(table.concat(state.switched, " "), "groq/new-mine", "switched for good, as the model button switches")
    TestRunner:assertEqual(state.followed, 2, "and the chat follows the new one")
    TestRunner:assertEqual(#state.picked, 0, "nothing is written as the chat's own model")
    -- back on the first tab
    opts.tabs[1].callback()
    TestRunner:assertEqual(state.list.opts.lead[1].text, "● Follow global (new-mine)")
    restore()
end)

TestRunner:test("Quick Settings opened from a chat: a model changed there is the reader's, and the chat follows", function()
    local state, rows, restore = gearHarness(true)
    rows[2][1].callback()
    state.panel_close()
    TestRunner:assertEqual(state.followed, 0, "the panel closed with the model as it was: nothing")
    rows[2][1].callback()
    state.provider, state.model = "groq", "new-mine"
    state.panel_close()
    TestRunner:assertEqual(state.followed, 1, "a model changed from inside the chat: the chat follows it")
    TestRunner:assertEqual(#state.picked, 0)
    restore()
end)

-- A model of its own for what is picked from a page (B1100): the settings live in a
-- table here, the list is stood in
local function pickHarness(features)
    local state = { features = require("plain_words")(features), provider = "anthropic", model = "mine", switched = {}, synced = 0, flushed = 0 }
    local plugin
    plugin = {
        settings = {
            readSetting = function() return state.features end,
            saveSetting = function(_s, _key, value) state.features = value end,
            flush = function() state.flushed = state.flushed + 1 end,
        },
        getCurrentProvider = function() return state.provider end,
        getCurrentModel = function() return state.model end,
        getProviderDisplayName = function(_self, id) return id end,
        updateConfigFromSettings = function() state.synced = state.synced + 1 end,
        switchModel = function(_self, provider, model)
            state.switched[#state.switched + 1] = provider .. "/" .. model
            state.provider, state.model = provider, model
        end,
    }
    local saved_show = ModelSwitch.show
    ModelSwitch.show = function(_plugin, on_switched, opts) state.list = { on_switched = on_switched, opts = opts } end
    function state.kept()
        local k = state.features.picture_model
        return type(k) == "table" and k.provider .. "/" .. k.model or tostring(k)
    end
    return state, plugin, function() ModelSwitch.show = saved_show end
end

TestRunner:test("the model of a pick's menu: its own when one is kept, and a list with its two tabs", function()
    local state, plugin, restore = pickHarness()
    local done = 0
    local function open() ModelSwitch.showForPick(plugin, function() done = done + 1 end) return state.list.opts end
    -- none kept: the reader's model is in use, so its tab is the one shown
    TestRunner:assertEqual(ModelSwitch.forPick(plugin), "mine")
    local opts = open()
    TestRunner:assertEqual(tabs(opts), "Select from Page Image | [Global]")
    TestRunner:assertEqual(opts.current.model, "mine")
    -- its own tab: the way back first, then the models that read pictures
    opts.tabs[1].callback()
    opts = state.list.opts
    TestRunner:assertEqual(tabs(opts), "[Select from Page Image] | Global")
    TestRunner:assertEqual(opts.lead[1].text, "● Follow global (mine)")
    TestRunner:assertTrue(opts.only("anthropic", "claude-haiku-5-5"))
    TestRunner:assertTrue(opts.only("openai", "nobody-knows-1"), "one nobody described can be picked")
    TestRunner:assertFalse(opts.only("groq", "openai/gpt-oss-120b"))
    opts.pick("openai", "small")
    TestRunner:assertEqual(state.kept(), "openai/small")
    TestRunner:assertEqual(state.synced .. "/" .. state.flushed, "1/1", "it holds at once, and on disk")
    TestRunner:assertEqual(#state.switched, 0, "the model the reader chats with is as it was")
    TestRunner:assertEqual(ModelSwitch.forPick(plugin), "small")
    -- opened again: its own tab, with the kept one marked and the reader's under it
    opts = open()
    TestRunner:assertEqual(tabs(opts), "[Select from Page Image] | Global")
    TestRunner:assertEqual(opts.lead[1].text, "○ Follow global (mine)")
    TestRunner:assertEqual(opts.current.provider .. "/" .. opts.current.model, "openai/small")
    TestRunner:assertEqual(opts.first[1].model .. " " .. opts.first[2].model, "small mine")
    opts.lead[1].callback()
    TestRunner:assertEqual(state.kept(), "false", "stored as none: a key taken away does not reach every copy of the settings")
    TestRunner:assertEqual(done, 1, "the menu draws itself again")
    -- the Global tab switches the reader's model for good, and the picks follow it
    ModelSwitch.keepForPictures(plugin, { provider = "openai", model = "small" })
    open().tabs[2].callback()
    TestRunner:assertEqual(state.list.opts.only, nil, "every model is there: it is the one the reader chats with")
    state.list.opts.pick("gemini", "big")
    TestRunner:assertEqual(table.concat(state.switched, " ") .. " " .. state.kept(), "gemini/big false")
    restore()
end)

TestRunner:test("a chat's gear is the same list and lists every model; the gear of a window about a pick shows the pick's", function()
    local state, plugin, restore = pickHarness({ picture_model = { provider = "openai", model = "small" } })
    local after = 0
    local function gear(picked)
        return ModelSwitch.gearRows(plugin, { close = function() end, after = function() after = after + 1 end, picked = picked })
    end
    TestRunner:assertEqual(gear(false)[1][1].text, "Model: mine", "a window about words")
    local rows = gear(true)
    TestRunner:assertEqual(rows[1][1].text, "Model: small", "one about something picked from a page")
    TestRunner:assertEqual(rows[2][1].text, "Quick Settings")
    rows[1][1].callback()
    TestRunner:assertEqual(tabs(state.list.opts), "[Select from Page Image] | Global")
    state.list.opts.pick("openai", "other")
    state.list.on_switched()
    TestRunner:assertEqual(state.kept() .. " " .. after, "openai/other 1", "the window draws itself again")
    restore()
    local chat, chat_rows, chat_restore = gearHarness(true)
    chat_rows[1][1].callback()
    TestRunner:assertEqual(chat.list.opts.only, nil)
    chat_restore()
end)

TestRunner:test("the Settings row of that model: what it says, and its two choices", function()
    local state, plugin, restore = pickHarness()
    TestRunner:assertEqual(ModelSwitch.pictureLabel(state.features), "Chat model")
    TestRunner:assertEqual(ModelSwitch.pictureLabel(nil), "Chat model")
    local items = ModelSwitch.pictureItems(plugin)
    local function said()
        local out = {}
        for i, item in ipairs(items) do out[i] = (item.checked_func() and "● " or "○ ") .. item.text_func() end
        return table.concat(out, " | ")
    end
    TestRunner:assertEqual(said(), "● Chat model (mine) | ○ Another model…")
    TestRunner:assertEqual(state.synced .. " " .. tostring(state.list), "0 nil", "nothing is written or opened by looking")
    -- the second leads on to the list; its own menu is drawn again after the pick
    local drawn = 0
    items[2].callback({ updateItems = function() drawn = drawn + 1 end })
    TestRunner:assertEqual(state.list.opts.title, "Models that read images")
    TestRunner:assertEqual(state.list.opts.current, false, "none is marked while none is kept")
    TestRunner:assertFalse(state.list.opts.only("groq", "openai/gpt-oss-120b"))
    state.list.opts.pick("openai", "small")
    state.list.on_switched()
    TestRunner:assertEqual(drawn, 1)
    TestRunner:assertEqual(said(), "○ Chat model (mine) | ● Another model (small · openai)", "with its provider, where that is another")
    TestRunner:assertEqual(ModelSwitch.pictureLabel(state.features), "small")
    ModelSwitch.keepForPictures(plugin, { provider = "anthropic", model = "cheap" })
    TestRunner:assertEqual(said(), "○ Chat model (mine) | ● Another model (cheap)")
    -- opened again, the kept one is marked and leads
    items[2].callback()
    TestRunner:assertEqual(state.list.opts.current.model .. " " .. state.list.opts.first[1].model, "cheap cheap")
    state.list.on_switched()  -- (a menu that hands nothing over)
    items[1].callback()
    TestRunner:assertEqual(state.kept() .. " " .. said(), "false ● Chat model (mine) | ○ Another model…")
    restore()
end)

-- The list itself, on a stand-in for the dialog: the rows under tabs
TestRunner:test("the list under tabs: the tabs' row, the lead rows, the models, More models…; the shown tab stays", function()
    local UIManager = require("ui/uimanager")
    local shown, closed = {}, {}
    local real_show, real_close = UIManager.show, UIManager.close
    UIManager.show = function(_self, w) shown[#shown + 1] = w end
    UIManager.close = function(_self, w) closed[#closed + 1] = w end
    local features = { favorite_models = { { provider = "openai", model = "fav" } } }
    local plugin = {
        settings = { readSetting = function() return features end },
        getCurrentProvider = function() return "anthropic" end,
        getCurrentModel = function() return "mine" end,
    }
    local ran = {}
    local function spec()
        return {
            title = "Model",
            current = false,
            start = { provider = "anthropic", model = "mine" },
            tabs = {
                { text = "For this chat", active = true, callback = function() ran[#ran + 1] = "chat" end },
                { text = "Global", callback = function() ran[#ran + 1] = "global" end },
            },
            lead = { { text = "● Follow global (mine)", callback = function() ran[#ran + 1] = "follow" end } },
            pick = function(provider, model) ran[#ran + 1] = provider .. "/" .. model end,
        }
    end
    ModelSwitch.show(plugin, function() ran[#ran + 1] = "done" end, spec())
    local dialog = shown[1]
    TestRunner:assertTrue(dialog ~= nil, "the list is shown")
    local texts = {}
    for _i, row in ipairs(dialog.buttons) do
        local cells = {}
        for _j, b in ipairs(row) do cells[#cells + 1] = require("ui_recorder").words(b) end
        texts[#texts + 1] = table.concat(cells, " + ")
    end
    TestRunner:assertEqual(texts[1], "[For this chat] + Global", "the tabs first, in one row")
    TestRunner:assertEqual(texts[2], "● Follow global (mine)", "then the lead row")
    TestRunner:assertTrue(texts[3]:find("fav", 1, true) ~= nil and texts[3]:find("^○ ") ~= nil, "then the models, none marked (" .. texts[3] .. ")")
    TestRunner:assertTrue(texts[#texts]:find("More models", 1, true) ~= nil, "More models… last")
    -- the tab that is shown stays; the other closes the list and runs
    dialog.buttons[1][1].callback()
    TestRunner:assertEqual(#closed, 0, "a tap on the shown tab closes nothing")
    TestRunner:assertEqual(#ran, 0)
    dialog.buttons[1][2].callback()
    TestRunner:assertEqual(#closed .. " " .. table.concat(ran, " "), "1 global", "the other tab: closed, then its own code")
    dialog.buttons[2][1].callback()
    TestRunner:assertEqual(ran[#ran], "follow", "a lead row runs its own code")
    dialog.buttons[3][1].callback()
    TestRunner:assertEqual(ran[#ran - 1] .. " " .. ran[#ran], "openai/fav done", "a model: the caller's pick, then the caller's after")
    -- under tabs the list is shown even with nothing but More models… in it
    shown = {}
    features.favorite_models = nil
    ModelSwitch.show(plugin, nil, spec())
    TestRunner:assertTrue(shown[1] ~= nil and #shown[1].buttons == 3, "tabs, the lead row and More models…")
    UIManager.show, UIManager.close = real_show, real_close
end)

return TestRunner:summary()
