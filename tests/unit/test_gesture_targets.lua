-- What of ours a gesture can open, run or turn over (koassistant/ui/gesture_targets.lua,
-- B501): what stands in KOReader's list of actions after a start and under which
-- names, which target a tile, an action and a panel have, and what a tile's own
-- gesture does (PanelTiles.run).
--
-- KOReader's list and its plugin for gestures are stood in; the action service and
-- the tiles are the real ones. How a reader gives a gesture or takes one away, and
-- the Gestures page: test_flow_panel_editor.lua.
--
-- Run: lua tests/unit/test_gesture_targets.lua  (or lua tests/run_tests.lua --unit)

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
local Recorder = require("ui_recorder")

print("  What of ours a gesture can open, run or turn over")

-- ── Stand-ins, given back at the end ────────────────────────────────────────

local kept_modules, loaded_before = {}, {}
for name, module in pairs(package.loaded) do
    if type(name) == "string" and name:find("^koassistant%.") then kept_modules[name] = module end
end
for name in pairs(kept_modules) do package.loaded[name] = nil end
for name in pairs(package.loaded) do loaded_before[name] = true end
local function standIn(name, module)
    kept_modules[name] = package.loaded[name] or false
    package.loaded[name] = module
end
-- KOReader's list: what was registered, in its order (a name it has stays as it is)
local list, by_name
standIn("dispatcher", {
    registerAction = function(_self, name, value)
        if by_name[name] then return end
        by_name[name], list[#list + 1] = value, name
    end,
    removeAction = function(_self, name)
        by_name[name] = nil
        for i, there in ipairs(list) do
            if there == name then table.remove(list, i) break end
        end
    end,
    _removeFromOrder = function() end,
})
standIn("docsettings", { getSidecarDir = function() return "/nowhere" end, isHashLocationEnabled = function() return false end })
standIn("mime", { b64 = function(text) return text end, unb64 = function(text) return text end })
standIn("ui/widget/menu", { extend = function(_cls, o) return o or {} end })

local ui = Recorder.install()
local UIManager = require("ui/uimanager")
local kept_tick = rawget(UIManager, "nextTick")
UIManager.nextTick = function(_um, run) run() end

local ActionService = require("koassistant.prompts.action_service")
local GestureTargets = require("koassistant.ui.gesture_targets")
local PanelStore = require("koassistant.ui.panel_store")
local PanelTiles = require("koassistant.ui.panel_tiles")

-- main.lua's own, cut from the source
local AskGPT
do
    local f = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    local src = f:read("*a")
    f:close()
    local s = assert(src:find("\nfunction AskGPT:actionGestureEvent(", 1, true))
    AskGPT = assert((loadstring or load)("local AskGPT = {}\n" .. src:sub(s + 1, assert(src:find("\nend\n", s, true)) + 4)
        .. "return AskGPT"))()
end

-- A plugin with these settings and these gestures; `calls`: what it was asked
local function plugin(o)
    o = o or {}
    list, by_name = {}, {}
    ui.stack, ui.shown = {}, {}
    local store = { features = o.features or {}, custom_actions = o.custom }
    local p = { calls = {}, ui = {
        document = o.book and { file = "/books/a novel.epub" } or nil,
        gestures = {
            ges_mode = "gesture_reader",
            settings = { data = { gesture_reader = o.reader or {}, gesture_fm = o.fm or {} }, flush = function() end },
        },
    } }
    if o.no_gestures then p.ui.gestures = nil end
    p.settings = {
        data = store,
        readSetting = function(_self, key) return store[key] end,
        saveSetting = function(_self, key, value) store[key] = value end,
        delSetting = function(_self, key) store[key] = nil end,
        flush = function() end,
    }
    p.action_service = ActionService:new(p.settings)
    p.action_service:init()
    local answers = { getCurrentProvider = "anthropic", getCurrentModel = "claude-sonnet-5-6", getProviderDisplayName = "Anthropic",
        getEffectivePrimaryLanguage = "English", _longPressBlocks = false, _inBookGroup = false }
    return setmetatable(p, { __index = function(_t, name)
        if AskGPT[name] then return AskGPT[name] end
        if type(name) ~= "string" or name:sub(1, 2) == "__" then return nil end
        return function(_self, ...)
            p.calls[#p.calls + 1] = name
            if name == "getLanguageDisplay" then return (...) end
            return answers[name]
        end
    end }), store
end

local function starting(prefix)
    local out = {}
    for _idx, name in ipairs(list) do
        if name:sub(1, #prefix) == prefix then out[#out + 1] = name end
    end
    return table.concat(out, " ")
end

-- ── What is in KOReader's list ──────────────────────────────────────────────

-- The reader's gestures and profiles are kept under these names, whatever we call
-- the thing on the screen: name, event, where it works, a line under it
local ALWAYS = [[
koassistant_chat_history KOAssistantChatHistory anywhere
koassistant_continue_last KOAssistantContinueLast anywhere
koassistant_continue_last_opened KOAssistantContinueLastOpened anywhere line
koassistant_settings KOAssistantSettings anywhere
koassistant_general_chat KOAssistantGeneralChat anywhere
koassistant_book_chat KOAssistantBookChat book
koassistant_book_overview KOAssistantBookOverview book
koassistant_ai_settings KOAssistantAISettings anywhere
koassistant_quick_actions KOAssistantQuickActions book line
koassistant_library_actions KOAssistantLibraryActions anywhere
koassistant_toggle_dictionary_bypass KOAssistantToggleDictionaryBypass anywhere
koassistant_toggle_highlight_bypass KOAssistantToggleHighlightBypass anywhere line
koassistant_select_from_page KOAssistantSelectFromPage book
koassistant_translate_page KOAssistantTranslatePage book line
koassistant_tile_sync_now KOAssistantTile anywhere line
]]

TestRunner:test("what was always in KOReader's list is there under its name, for the same place, in the same order", function()
    local p = plugin({ features = { show_in_gesture_menu = false } })
    GestureTargets.registerAll(p)
    local seen = {}
    for i, name in ipairs(list) do
        local e = by_name[name]
        TestRunner:assertEqual(e.category, "none", name)
        TestRunner:assertTrue(e.title:find("^KOAssistant: %S") ~= nil, name .. ": " .. tostring(e.title))
        TestRunner:assertTrue(e.general == true ~= (e.reader == true), name .. ": for a book, or anywhere")
        seen[i] = name .. " " .. e.event .. (e.general and " anywhere" or " book") .. (e.separator and " line" or "") .. "\n"
    end
    TestRunner:assertEqual(table.concat(seen), ALWAYS)
    TestRunner:assertEqual(by_name.koassistant_ai_settings.title, "KOAssistant: Quick Settings")
end)

TestRunner:test("actions: those ticked, and every one that has a gesture, ticked or not", function()
    local custom = {
        { id = "ui_1", text = "Mine", context = "book", prompt = "About {title}" },
        { id = "ui_2", text = "Both", context = "book+general", prompt = "Hello" },
        { id = "ui_3", text = "Unused", context = "general", prompt = "Hello" },
    }
    local p = plugin({ custom = custom, book = true, features = { gesture_actions = { ["general:ui_3"] = true } } })
    GestureTargets.registerAll(p)
    TestRunner:assertTrue(starting("koassistant_action_"):find("koassistant_action_general_ui_3", 1, true) ~= nil, "ticked")
    TestRunner:assertTrue(starting("koassistant_action_"):find("koassistant_action_book_recap", 1, true) ~= nil
        or not p.settings.data.features.gesture_actions["book:recap"], "and what ships ticked")
    TestRunner:assertEqual(by_name.koassistant_action_book_ui_1, nil, "neither ticked nor with a gesture")
    local e = by_name.koassistant_action_general_ui_3
    TestRunner:assertEqual(e.title .. " " .. e.event .. " " .. tostring(e.general) .. " " .. tostring(e.reader), "KOAssistant: Unused KOAssistantAction_general_ui_3 true nil")
    TestRunner:assertEqual(type(p["on" .. e.event]), "function", "and something answers it")

    -- none wanted in KOReader's list: one that has a gesture is there, or the gesture would do nothing
    p = plugin({ custom = custom, features = { show_in_gesture_menu = false, gesture_actions = { ["general:ui_3"] = true } },
        reader = { tap_top_left_corner = { koassistant_action_book_ui_1 = true }, pinch_gesture = { ["koassistant_action_book+general_ui_2"] = true } },
        fm = { spread_gesture = { koassistant_action_book_gone_long_ago = true } } })
    GestureTargets.registerAll(p)
    TestRunner:assertEqual(starting("koassistant_action_"), "koassistant_action_book+general_ui_2 koassistant_action_book_ui_1",
        "by their names, and nothing for an action that is gone")
    e = by_name["koassistant_action_book+general_ui_2"]
    TestRunner:assertEqual(tostring(e.general) .. " " .. tostring(e.reader), "true true", "for a book and for no book")
    TestRunner:assertEqual(tostring(by_name.koassistant_action_book_ui_1.general) .. " " .. tostring(by_name.koassistant_action_book_ui_1.reader), "false true")
end)

TestRunner:test("panels of the reader's own are there from the start, other tiles once they have a gesture", function()
    local features = { show_in_gesture_menu = false }
    local id = PanelStore.create(features, "Evening")
    local p = plugin({ features = features,
        reader = { tap_top_left_corner = { koassistant_tile_web_search = true }, pinch_gesture = { ["koassistant_tile_setting:enable_streaming"] = true } },
        fm = { spread_gesture = { ["koassistant_tile_setting:no_such_setting"] = true } } })
    -- (Sync Now is always there: it has a gesture from when it was not, and stands there once)
    p.ui.gestures.settings.data.gesture_fm.two_finger_tap = { koassistant_tile_sync_now = true }
    GestureTargets.registerAll(p)
    TestRunner:assertEqual(by_name.koassistant_tile_sync_now.title .. " " .. by_name.koassistant_tile_sync_now.arg, "KOAssistant: Sync Now sync_now")
    TestRunner:assertEqual(starting("koassistant_panel_"), "koassistant_panel_" .. id)
    TestRunner:assertEqual(by_name["koassistant_panel_" .. id].arg, id)
    TestRunner:assertEqual(starting("koassistant_tile_"),
        "koassistant_tile_sync_now koassistant_tile_setting:enable_streaming koassistant_tile_web_search")
    local e = by_name.koassistant_tile_web_search
    TestRunner:assertEqual(e.title .. " " .. e.event .. " " .. e.arg, "KOAssistant: Web Search KOAssistantTile web_search")
end)

TestRunner:test("KOReader's plugin for gestures starts after ours: they are read from its file", function()
    -- (a plugin in the reader's own folder starts before those of the app)
    local opened
    local kept = package.loaded["luasettings"]
    package.loaded["luasettings"] = { open = function(_self, path)
        opened = path
        return { data = { gesture_reader = {
            tap_top_left_corner = { koassistant_tile_web_search = true },
            pinch_gesture = { koassistant_action_book_recap = true },
        } } }
    end }
    local p = plugin({ features = { show_in_gesture_menu = false }, no_gestures = true })
    p.ui.gestures = nil
    GestureTargets.registerAll(p)
    TestRunner:assertTrue(tostring(opened):find("/gestures%.lua$") ~= nil, "KOReader's file: " .. tostring(opened))
    TestRunner:assertEqual(starting("koassistant_tile_") .. " " .. starting("koassistant_action_"),
        "koassistant_tile_sync_now koassistant_tile_web_search koassistant_action_book_recap")
    -- there is none yet: what is always there, and nothing else
    package.loaded["luasettings"] = { open = function() return {} end }
    p = plugin({ features = { show_in_gesture_menu = false }, no_gestures = true })
    p.ui.gestures = nil
    GestureTargets.registerAll(p)
    TestRunner:assertEqual(#list, #GestureTargets.FIXED)
    package.loaded["luasettings"] = kept
end)

TestRunner:test("a broken action does not cost the panels their place in the list", function()
    local p = plugin({ features = {} })
    PanelStore.create(p.settings.data.features, "Evening")
    p.action_service.getGestureActions = function() error("broken") end
    GestureTargets.registerAll(p)
    TestRunner:assertTrue(starting("koassistant_panel_") ~= "" and by_name.koassistant_settings ~= nil)
end)

-- ── Which target a thing has ────────────────────────────────────────────────

TestRunner:test("every tile there is has one target: the name it always had in KOReader's list, or one of its own", function()
    local p = plugin({ book = true, features = {} })
    PanelStore.create(p.settings.data.features, "Evening")
    local fixed, n = {}, 0
    for _idx, target in ipairs(GestureTargets.FIXED) do fixed[target.id] = target end
    for _idx, kind in ipairs({ "setting", "page", "panel", "action" }) do
        for _j, group in ipairs(PanelTiles.groups(p, kind)) do
            for _k, tile in ipairs(group.tiles) do
                local target = GestureTargets.forTile(p, tile)
                TestRunner:assertTrue(target ~= nil and target.id:find("^koassistant_") ~= nil, tile.id)
                TestRunner:assertTrue(target.title ~= nil and target.title ~= "", tile.id .. ": named")
                -- (the names that were always there work where they always did: with no
                -- book open the reader's "Chat History" is every book's)
                if not tile.gesture then
                    TestRunner:assertEqual(target.book == true, tile.needs == "book", tile.id .. ": where it works")
                end
                if tile.gesture then TestRunner:assertEqual(fixed[tile.gesture], target, tile.id .. ": the name it always had") end
                n = n + 1
            end
        end
    end
    TestRunner:assertTrue(n >= 50, n .. " tiles")
    -- one of ours stands for its fixed name; the two chat histories are two things
    TestRunner:assertEqual(GestureTargets.forTile(p, PanelTiles.get(p, "book_chats")).id, "koassistant_chat_history")
    TestRunner:assertEqual(GestureTargets.forTile(p, PanelTiles.get(p, "chat_history")).id, "koassistant_tile_chat_history")
    TestRunner:assertEqual(GestureTargets.forTile(p, PanelTiles.get(p, "quick_actions")).id, "koassistant_quick_actions")
    TestRunner:assertEqual(GestureTargets.forTile(p, PanelTiles.get(p, "line:1")), nil)
end)

TestRunner:test("an action has one target whatever it was opened from; one about a passage or several books has none", function()
    local p = plugin({ book = true, custom = { { id = "ui_2", text = "Both", context = "book+general", prompt = "Hello" } } })
    local service = p.action_service
    local function id(context, action) return (GestureTargets.forAction(p, service:getAction(context, action)) or {}).id end
    TestRunner:assertEqual(id("book", "recap"), "koassistant_action_book_recap")
    TestRunner:assertEqual(id("general", "news_update"), "koassistant_action_general_news_update")
    TestRunner:assertEqual(id("highlight", "explain"), nil)
    local both = GestureTargets.forAction(p, service:getAction("book", "ui_2"))
    TestRunner:assertEqual(both.id .. ", " .. table.concat(both.also, ", "),
        "koassistant_action_book+general_ui_2, koassistant_action_book_ui_2, koassistant_action_general_ui_2", "with the names of its two halves")
    TestRunner:assertEqual(both.book, false)
    -- with its first gesture it is ticked, so its page says what KOReader's list shows
    local recap = GestureTargets.forAction(p, service:getAction("book", "recap"))
    p.settings.data.features.gesture_actions = {}
    recap.tick()
    TestRunner:assertEqual(p.settings.data.features.gesture_actions["book:recap"], true)
end)

-- ── What a tile's gesture does ──────────────────────────────────────────────

TestRunner:test("a tile's own gesture does what a tap on it does, and says the value it changed", function()
    local p, store = plugin({ book = true, features = { enable_streaming = true } })
    TestRunner:assertEqual(PanelTiles.run(p, "setting:enable_streaming"), true)
    TestRunner:assertEqual(store.features.enable_streaming, false)
    TestRunner:assertEqual(#ui.shown .. " " .. ui.shown[1].text, "1 Enable Streaming: Off")
    PanelTiles.run(p, "setting:enable_streaming")
    TestRunner:assertEqual(#ui.shown .. " " .. ui.shown[2].text, "2 Enable Streaming: On")
    -- what opens something opens it, and says nothing
    ui.shown = {}
    PanelTiles.run(p, "browse_notebooks")
    TestRunner:assertEqual(#ui.shown, 0)
    TestRunner:assertTrue(table.concat(p.calls, " "):find("NotebookBrowser", 1, true) ~= nil or table.concat(p.calls, " "):find("otebook", 1, true) ~= nil,
        table.concat(p.calls, " "))
end)

TestRunner:test("with nothing to do it says why: no book open, a setting that waits for another, a thing that is gone", function()
    local p = plugin({ features = {} })
    PanelTiles.run(p, "notebook")
    TestRunner:assertEqual(ui.shown[1].text, "Please open a book first")
    PanelTiles.run(p, "setting:no_such_setting")
    TestRunner:assertEqual(ui.shown[2].text, "What this gesture opened no longer exists.")
    -- (large_stream_dialog is about streaming, which is off here)
    p = plugin({ features = { enable_streaming = false } })
    PanelTiles.run(p, "setting:large_stream_dialog")
    TestRunner:assertEqual(#ui.shown, 1)
    local text = ui.shown[1].text
    TestRunner:assertTrue(text:find("cannot be changed now.\n\n", 1, true) ~= nil and text:find("Turn on Enable Streaming first.", 1, true) ~= nil, text)
end)

-- ── Put back ────────────────────────────────────────────────────────────────

UIManager.nextTick = kept_tick
ui:restore()
for name in pairs(package.loaded) do
    if type(name) == "string" and name:find("^koassistant%.") and not loaded_before[name] then package.loaded[name] = nil end
end
for name, module in pairs(kept_modules) do package.loaded[name] = module or nil end

TestRunner:summary()
return TestRunner.failed == 0
