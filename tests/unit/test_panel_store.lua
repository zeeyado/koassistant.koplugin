-- What stands on which panel (koassistant/ui/panel_store.lua, B501): the ids of
-- tiles, what a panel ships with, how the reader's own list takes in a tile that
-- comes with an update, every change of it, the reader's own panels, and the one
-- move of the lists of before v0.27 into it.
--
-- Pure on a table of settings; the action service is the real one where an action
-- is deleted. What is drawn of it: test_panels.lua; the screens that arrange a
-- panel: test_flow_panel_editor.lua.
--
-- Run: lua tests/unit/test_panel_store.lua  (or lua tests/run_tests.lua --unit)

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
local PanelStore = require("koassistant.ui.panel_store")

print("  What stands on which panel")

local QS, QA = "quick_settings", "quick_actions"

local function line(entries)
    local out = {}
    for i, entry in ipairs(entries) do out[i] = PanelStore.idOf(entry) end
    return table.concat(out, " ")
end
local function tiles(features, id) return line(PanelStore.tiles(features, id)) end
local function without(list, ...)
    local gone, out = {}, {}
    for _idx, id in ipairs({ ... }) do gone[id] = true end
    for _idx, id in ipairs(list) do
        if not gone[id] then out[#out + 1] = id end
    end
    return out
end
-- What Quick Settings shipped with until v0.27
local BEFORE = { "provider", "model", "behavior", "domain", "extended_thinking", "web_search", "book_tools", "quick_answer",
    "spoiler", "minimal_popup", "h_bypass", "d_bypass", "language", "translation_language", "dictionary_language",
    "text_extraction", "chat_history", "browse_notebooks", "browse_artifacts", "background_tasks", "book_groups",
    "library_actions", "general_chat", "continue_last_chat", "manage_actions", "quick_actions", "more_settings" }
-- A panel the reader arranged with today's version
local function arranged(...) return { panels = { { id = QS, tiles = { ... }, seen = PanelStore.shipped(QS) } } } end

-- The plugin's settings as the store writes them
local function settingsOf(store)
    local flushed = 0
    return {
        readSetting = function(_self, key) return store[key] end,
        saveSetting = function(_self, key, value) store[key] = value end,
        delSetting = function(_self, key) store[key] = nil end,
        flush = function() flushed = flushed + 1 end,
        flushed = function() return flushed end,
    }
end

-- ── The ids ─────────────────────────────────────────────────────────────────

TestRunner:test("an id says what kind of tile it is", function()
    local function action(id)
        local name, general = PanelStore.actionOf(id)
        return tostring(name) .. " " .. tostring(general)
    end
    TestRunner:assertEqual(PanelStore.actionId("recap"), "action:recap")
    TestRunner:assertEqual(PanelStore.actionId("news_update", true), "action:general:news_update")
    TestRunner:assertEqual(action("action:recap"), "recap false")
    TestRunner:assertEqual(action("action:general:news_update"), "news_update true")
    TestRunner:assertEqual((PanelStore.actionOf("web_search")), nil)
    TestRunner:assertEqual(PanelStore.settingOf(PanelStore.settingId("enable_streaming")), "enable_streaming")
    TestRunner:assertEqual(PanelStore.settingOf("web_search"), nil)
    TestRunner:assertEqual(PanelStore.panelOf(PanelStore.panelId("own_1_2")), "own_1_2")
    TestRunner:assertEqual(PanelStore.panelOf("quick_actions"), nil)
    TestRunner:assertTrue(PanelStore.isLine("line:3") and not PanelStore.isLine("language"))
    TestRunner:assertEqual(PanelStore.idOf({ id = "action:config_1", name = "Mine" }), "action:config_1")
end)

-- ── As shipped ──────────────────────────────────────────────────────────────

TestRunner:test("a panel nobody arranged is what it ships with, and reading it writes nothing", function()
    local features = {}
    for _idx, id in ipairs({ QS, QA }) do
        local shipped = PanelStore.shipped(id)
        TestRunner:assertTrue(#shipped >= 20, id .. ": " .. #shipped)
        TestRunner:assertEqual(tiles(features, id), line(shipped))
        TestRunner:assertEqual(PanelStore.isArranged(features, id), false)
        shipped[1] = "changed"
        TestRunner:assertTrue(PanelStore.shipped(id)[1] ~= "changed", "a list of its own")
        PanelStore.tiles(features, id)[1] = "changed"
        TestRunner:assertTrue(PanelStore.tiles(features, id)[1] ~= "changed", "and so is the reader's")
    end
    TestRunner:assertEqual(next(features), nil)
    TestRunner:assertEqual(PanelStore.isLeft(features, QS), true)
    TestRunner:assertEqual(PanelStore.isLeft(features, QA), false)
    local names = {}
    for i, panel in ipairs(PanelStore.all(features)) do names[i] = panel.id .. "=" .. PanelStore.name(features, panel.id) end
    TestRunner:assertEqual(table.concat(names, " "), "quick_settings=Quick Settings quick_actions=Quick Actions")
    TestRunner:assertEqual(PanelStore.name(features, "no_such_panel"), nil)
end)

-- ── A tile that comes with an update ────────────────────────────────────────

TestRunner:test("a shipped tile the reader's list has never seen stands beside the one it ships next to", function()
    local shipped = PanelStore.shipped(QS)
    local function with(list, ...) return tiles({ panels = { { id = QS, tiles = list, seen = without(shipped, ...) } } }, QS) end
    TestRunner:assertEqual(with({ "domain", "model", "more_settings" }, "web_search"), "domain web_search model more_settings",
        "after the nearest before it that is there")
    TestRunner:assertEqual(with({ "more_settings", "domain" }, "model"), "more_settings model domain", "none before it: before the nearest after")
    TestRunner:assertEqual(with({ "action:recap" }, "web_search"), "action:recap web_search", "none at all: last")
    TestRunner:assertEqual(with({ "model" }, "web_search", "book_tools"), "model web_search book_tools", "two of them in their order")
    TestRunner:assertEqual(with({ "model", "web_search" }, "web_search"), "model web_search", "one that is there is not there twice")
    -- one the reader took off is known, and stays off
    TestRunner:assertEqual(with({ "model" }), "model")
    -- a list with no record of what it knew is a list of today's names
    local now = tiles({ panels = { { id = QS, tiles = { "model" } } } }, QS)
    TestRunner:assertTrue(now:find("^model extended_thinking behavior ") ~= nil, now)
    TestRunner:assertTrue(now:find("line:", 1, true) == nil, "a line is no tile that comes with an update: " .. now)
end)

TestRunner:test("Quick Settings arranged while it shipped with more tiles: it stays as it is, without the three that now stand for several", function()
    local mine = { "web_search", "model", "translation_language", "action:recap" }
    TestRunner:assertEqual(tiles({ panels = { { id = QS, tiles = mine, seen = BEFORE } } }, QS), line(mine),
        "and without the bypasses and the Dictionary they had taken off, which ship again")
    -- all of them taken off, and still nothing in their place
    TestRunner:assertEqual(tiles({ panels = { { id = QS, tiles = { "model" }, seen = BEFORE } } }, QS), "model")
    -- put back as it ships, it has today's
    local features = { panels = { { id = QS, tiles = mine, seen = BEFORE } } }
    PanelStore.reset(features, QS)
    TestRunner:assertEqual(tiles(features, QS), line(PanelStore.shipped(QS)))
    for _idx, id in ipairs({ "long_press", "languages", "browse" }) do
        TestRunner:assertTrue(PanelStore.holds(features, QS, id), id)
    end
end)

TestRunner:test("a tile that was made one with another: a list that keeps it shows that one, in its place and once", function()
    TestRunner:assertEqual(tiles(arranged("model", "language", "web_search"), QS), "model languages web_search")
    TestRunner:assertEqual(tiles(arranged("language", "model", "languages"), QS), "model languages", "both: the one that is left keeps its place")
    -- (one that knew the first alone, from before the second)
    TestRunner:assertEqual(tiles({ panels = { { id = QS, tiles = { "domain", "language" }, seen = BEFORE } } }, QS), "domain languages")
    -- on every panel, the reader's own too
    TestRunner:assertEqual(tiles({ panels = { { id = QA, tiles = { "notebook", "language" }, seen = PanelStore.shipped(QA) } } }, QA),
        "notebook languages")
    TestRunner:assertEqual(tiles({ panels = { { id = "own_1_2", name = "Mine", tiles = { "language" } } } }, "own_1_2"), "languages")
    -- reading writes nothing; a change writes the list as it reads
    local features = arranged("language", "model")
    PanelStore.tiles(features, QS)
    TestRunner:assertEqual(line(features.panels[1].tiles), "language model")
    PanelStore.moveTo(features, QS, "languages")
    TestRunner:assertEqual(line(features.panels[1].tiles), "model languages")
    PanelStore.take(features, QS, "languages")
    TestRunner:assertEqual(tiles(features, QS), "model", "taken off, it stays off")
end)

-- ── Changing ────────────────────────────────────────────────────────────────

TestRunner:test("put, take: a tile comes last, is there once, and what was taken off stays off", function()
    local features = {}
    PanelStore.put(features, QS, "action:recap")
    TestRunner:assertEqual(tiles(features, QS), line(PanelStore.shipped(QS)) .. " action:recap")
    PanelStore.put(features, QS, "action:recap")
    PanelStore.put(features, QS, "model")
    TestRunner:assertEqual(#PanelStore.tiles(features, QS), #PanelStore.shipped(QS) + 1, "once")
    PanelStore.take(features, QS, "model")
    TestRunner:assertEqual(PanelStore.holds(features, QS, "model"), false)
    TestRunner:assertEqual(PanelStore.holds(features, QS, "action:recap"), true)
    TestRunner:assertEqual(PanelStore.isArranged(features, QA), false, "the other panel is not touched")
    local before = tiles(features, QS)
    PanelStore.take(features, QS, "no_such_tile")
    TestRunner:assertEqual(tiles(features, QS), before)
    PanelStore.put(features, QS, "model")
    TestRunner:assertTrue(tiles(features, QS):find(" action:recap model$") ~= nil, "put back, it comes last")
end)

TestRunner:test("one of KOReader's own functions: kept with its value, another value is another tile, and it can take its place", function()
    local night = PanelStore.functionEntry("night_mode", true)
    TestRunner:assertEqual(night.id .. " " .. tostring(night.run.night_mode), "koreader:night_mode=true true")
    TestRunner:assertTrue(PanelStore.isFunction(night.id) and not PanelStore.isFunction("action:koreader"))
    TestRunner:assertEqual(PanelStore.functionEntry("set_night_mode", false).id, "koreader:set_night_mode=false")
    TestRunner:assertEqual(PanelStore.functionEntry("h_page_margins", { 10, 20 }).id, "koreader:h_page_margins=10/20")
    local ten, twenty = PanelStore.functionEntry("font_size", 10), PanelStore.functionEntry("font_size", 20)
    local features = arranged("model", ten, "domain")
    PanelStore.put(features, QS, twenty)
    TestRunner:assertEqual(tiles(features, QS), "model koreader:font_size=10 domain koreader:font_size=20", "both stand there")
    local thirty = PanelStore.functionEntry("font_size", 30)
    PanelStore.swap(features, QS, ten.id, thirty)
    TestRunner:assertEqual(tiles(features, QS), "model koreader:font_size=30 domain koreader:font_size=20", "in the same place")
    TestRunner:assertEqual(PanelStore.tiles(features, QS)[2].run.font_size, 30, "with what it is run with")
    PanelStore.swap(features, QS, thirty.id, PanelStore.functionEntry("font_size", 30))
    TestRunner:assertEqual(tiles(features, QS), "model koreader:font_size=30 domain koreader:font_size=20", "the value it had: nothing changes")
    PanelStore.swap(features, QS, thirty.id, twenty)
    TestRunner:assertEqual(tiles(features, QS), "model domain koreader:font_size=20", "one that is there already is not there twice")
    PanelStore.swap(features, QS, "koreader:gone=true", ten)
    TestRunner:assertEqual(tiles(features, QS), "model domain koreader:font_size=20", "a tile that is not there gives no place")
end)

TestRunner:test("moved to another's place, a tile stands where that one stood, from either side", function()
    local features = arranged("a", "b", "c", "d", "e")
    local function move(id, to)
        PanelStore.moveTo(features, QS, id, to)
        return tiles(features, QS)
    end
    TestRunner:assertEqual(move("e", "b"), "a e b c d")
    TestRunner:assertEqual(move("a", "c"), "e b c a d", "from before it: what is between moves up")
    TestRunner:assertEqual(move("e", nil), "b c a d e", "at the end")
    TestRunner:assertEqual(move("c", "c"), "b c a d e", "to its own place")
    TestRunner:assertEqual(move("b", "no_such_tile"), "c a d e b")
    TestRunner:assertEqual(move("new", "a"), "c new a d e b", "one that was not on the panel")
end)

TestRunner:test("a line goes in front of the tile under it, and a tile that crosses a line comes to stand under it", function()
    local features = arranged("a", "b", "c", "d")
    TestRunner:assertEqual(PanelStore.newLine(features, QS), "line:1")
    PanelStore.moveTo(features, QS, "line:1", "c")
    TestRunner:assertEqual(tiles(features, QS), "a b line:1 c d")
    TestRunner:assertEqual(PanelStore.newLine(features, QS), "line:2")
    -- "a" was tapped onto "c", the first one under the line: that is where it goes
    PanelStore.moveTo(features, QS, "a", "c")
    TestRunner:assertEqual(tiles(features, QS), "b line:1 a c d")
    -- a line put back above itself stays, and one moved down stands in front too
    PanelStore.moveTo(features, QS, "line:1", "d")
    TestRunner:assertEqual(tiles(features, QS), "b a c line:1 d")
end)

TestRunner:test("arranged by a screen: its order and what it took out; what it could not show stays behind its neighbour", function()
    local mine = { id = "action:config_1", name = "Mine" }
    local features = arranged("a", "off_1", mine, "b", "off_2", "off_3", "c")
    local function unseen(entry) return PanelStore.idOf(entry):find("^off_") ~= nil end
    PanelStore.arrange(features, QS, { "c", "action:config_1", "a" }, unseen)
    TestRunner:assertEqual(tiles(features, QS), "c action:config_1 off_2 off_3 a off_1")
    TestRunner:assertEqual(PanelStore.tiles(features, QS)[2].name, "Mine", "kept as it was kept")
    -- (one that stood first stays first)
    features = arranged("off_1", "a", "b")
    PanelStore.arrange(features, QS, { "b", "a" }, unseen)
    TestRunner:assertEqual(tiles(features, QS), "off_1 b a")
    PanelStore.arrange(features, QS, { "b", "new" }, unseen)
    TestRunner:assertEqual(tiles(features, QS), "off_1 b new")
end)

TestRunner:test("the words at the left or in the middle: kept beside the tiles, not with them", function()
    local features = {}
    PanelStore.setLeft(features, QA, true)
    TestRunner:assertEqual(PanelStore.isLeft(features, QA), true)
    TestRunner:assertEqual(PanelStore.isArranged(features, QA), false, "its tiles are the shipped ones still")
    TestRunner:assertEqual(tiles(features, QA), line(PanelStore.shipped(QA)))
    PanelStore.take(features, QA, "notebook")
    local mine = tiles(features, QA)
    local was = PanelStore.reset(features, QA)
    TestRunner:assertEqual(tiles(features, QA), line(PanelStore.shipped(QA)))
    TestRunner:assertEqual(PanelStore.isLeft(features, QA), true, "a reset is about its tiles")
    -- (the Setup Wizard's Back)
    TestRunner:assertEqual(PanelStore.reset(features, QA), nil, "nothing of the reader's is left on it")
    PanelStore.restore(features, QA, was)
    TestRunner:assertEqual(tiles(features, QA), mine, "what a reset took off can be put back")
    TestRunner:assertEqual(PanelStore.isLeft(features, QA), true)
    PanelStore.reset(features, QA)
    PanelStore.setLeft(features, QS, false)
    TestRunner:assertEqual(PanelStore.isLeft(features, QS), false)
    PanelStore.reset(features, "never_arranged")
    PanelStore.take(features, QS, "model")
    PanelStore.take(features, QA, "notebook")
    PanelStore.resetShipped(features)
    TestRunner:assertTrue(not PanelStore.isArranged(features, QS) and not PanelStore.isArranged(features, QA), "both at once")
end)

TestRunner:test("a change is saved and written at once", function()
    local store = { features = {} }
    local settings = settingsOf(store)
    local answer = PanelStore.change(settings, function(features)
        PanelStore.take(features, QS, "model")
        return "what it answers"
    end)
    TestRunner:assertEqual(answer, "what it answers")
    TestRunner:assertEqual(settings.flushed(), 1)
    TestRunner:assertEqual(PanelStore.holds(store.features, QS, "model"), false)
end)

-- ── A tile whose thing is gone, or became another ───────────────────────────

TestRunner:test("forgotten, a tile is off every panel; replaced, another has its place", function()
    local features = arranged("a", "action:old", "b")
    PanelStore.setTiles(features, QA, { "action:old", "action:new" })
    TestRunner:assertEqual(PanelStore.replace(features, "action:old", "action:new"), true)
    TestRunner:assertEqual(tiles(features, QS), "a action:new b", "in its place")
    TestRunner:assertEqual(tiles(features, QA), "action:new", "where the new one is there already, once")
    TestRunner:assertEqual(PanelStore.replace(features, "action:old", "action:new"), false)
    TestRunner:assertEqual(PanelStore.forget(features, "action:new"), true)
    TestRunner:assertEqual(tiles(features, QS), "a b")
    TestRunner:assertEqual(tiles(features, QA), "")
    TestRunner:assertEqual(PanelStore.forget({}, "action:new"), false, "nothing arranged, nothing to forget")
end)

TestRunner:test("a deleted action's tile goes from both panels with it (the action service's own list of places)", function()
    local store = {
        custom_actions = {
            { id = "ui_1", text = "Mine", context = "book", prompt = "About {title}" },
            { id = "ui_2", text = "Hers", context = "general", prompt = "Hello" },
        },
        features = {},
    }
    local settings = settingsOf(store)
    settings.data = store
    PanelStore.setTiles(store.features, QS, { "model", "action:ui_1", "action:general:ui_2" })
    PanelStore.setTiles(store.features, QA, { "action:ui_1", "action:recap" })
    local service = require("koassistant.prompts.action_service"):new(settings)
    service:deleteUserAction("ui_1")
    TestRunner:assertEqual(tiles(store.features, QS), "model action:general:ui_2")
    TestRunner:assertEqual(tiles(store.features, QA), "action:recap")
    service:deleteUserAction("ui_2")
    TestRunner:assertEqual(tiles(store.features, QS), "model")
end)

-- ── The reader's own panels ─────────────────────────────────────────────────

TestRunner:test("a panel of the reader's own: made empty, under an id of its own, and it holds what they put there alone", function()
    local features = {}
    local one, two = PanelStore.create(features, "Evening"), PanelStore.create(features, "Study")
    TestRunner:assertTrue(one:find("^own_%d+_%d+$") ~= nil and one ~= two, one .. " " .. two)
    TestRunner:assertEqual(PanelStore.name(features, one), "Evening")
    TestRunner:assertEqual(tiles(features, one), "")
    TestRunner:assertEqual(PanelStore.isLeft(features, one), false, "its words in the middle")
    TestRunner:assertTrue(PanelStore.isOwn(features, one) and not PanelStore.isOwn(features, QS) and not PanelStore.isOwn(features, "own_9_9"))
    local names = {}
    for i, panel in ipairs(PanelStore.all(features)) do names[i] = panel.name .. (panel.own and "*" or "") end
    TestRunner:assertEqual(table.concat(names, " "), "Quick Settings Quick Actions Evening* Study*", "after the two that come with the plugin")
    PanelStore.put(features, one, "web_search")
    PanelStore.put(features, one, "action:recap")
    PanelStore.moveTo(features, one, "action:recap", "web_search")
    TestRunner:assertEqual(tiles(features, one), "action:recap web_search", "arranged as any other, and no tile of ours comes to it by itself")
    TestRunner:assertEqual(features.panels[1].seen, nil)
    PanelStore.setLeft(features, one, true)
    TestRunner:assertEqual(PanelStore.isLeft(features, one), true)
    PanelStore.resetShipped(features)
    TestRunner:assertEqual(tiles(features, one), "action:recap web_search", "a reset of ours is not about it")
end)

TestRunner:test("renamed, it stays the same panel; deleted, it is gone with the tiles that opened it", function()
    local features = {}
    local one, two = PanelStore.create(features, "Evening"), PanelStore.create(features, "Study")
    PanelStore.put(features, one, "model")
    PanelStore.put(features, two, PanelStore.panelId(one))
    PanelStore.put(features, QA, PanelStore.panelId(one))
    PanelStore.rename(features, one, "Night")
    TestRunner:assertEqual(PanelStore.name(features, one) .. ": " .. tiles(features, one), "Night: model")
    PanelStore.rename(features, QS, "Mine")
    TestRunner:assertEqual(PanelStore.name(features, QS), "Quick Settings", "ours keep their names")
    TestRunner:assertEqual(PanelStore.delete(features, one), true)
    TestRunner:assertEqual(PanelStore.name(features, one), nil)
    TestRunner:assertEqual(tiles(features, two), "")
    TestRunner:assertEqual(tiles(features, QA), line(PanelStore.shipped(QA)))
    TestRunner:assertEqual(PanelStore.delete(features, one), false, "there is none any more")
    TestRunner:assertEqual(PanelStore.delete(features, QS), false, "and ours are not deleted")
    TestRunner:assertEqual(#PanelStore.all(features), 3)
end)

-- ── The lists of before v0.27 ───────────────────────────────────────────────

-- What a reader of v0.26 has on both panels after the move
local function moved(store)
    store.features = store.features or {}
    PanelStore.adoptOldLists(settingsOf(store), store.features)
    return store.features
end

TestRunner:test("a reader who arranged nothing has nothing arranged after the move", function()
    TestRunner:assertEqual(next(moved({})), nil)
    -- a list that was only looked at was stored whole, in the shipped order
    local features = moved({
        qs_items_order = without(BEFORE),
        quick_actions_list = { "xray", "recap", "book_info", "summarize_full_document", "main_points", "analyze_highlights",
            "extract_insights", "key_arguments", "discussion_questions", "quiz", "suggest_from_library" },
        qa_utilities_order = { "translate_page", "new_book_chat", "continue_last_chat", "general_chat",
            "chat_history", "notebook", "view_caches", "background_tasks", "book_group", "book_overview", "book_settings",
            "ai_quick_settings" },
        features = { qs_left_align = true, qa_left_align = false, qs_show_model = true },
    })
    TestRunner:assertEqual(features.panels, nil, "so the panels of a later version reach them")
    TestRunner:assertEqual(tiles(features, QS), line(PanelStore.shipped(QS)), "today's shorter Quick Settings is the first one")
    TestRunner:assertTrue(PanelStore.holds(features, QA, "book_last_chat") and not PanelStore.holds(features, QA, "continue_last_chat"),
        "and Quick Actions has the open book's last chat")
    TestRunner:assertTrue(not PanelStore.holds(features, QA, "action:book_info"), "and About no more")
end)

TestRunner:test("About (B1199): off the panel as it ships, and where it was on one that a reader has arranged", function()
    -- the rest of the panel put in another order, its actions left as they shipped
    local features = moved({ features = { qa_show_notebook = false } })
    TestRunner:assertEqual(PanelStore.isArranged(features, QA), true)
    TestRunner:assertTrue(tiles(features, QA):find("^action:xray action:recap action:book_info action:summarize_full_document ") ~= nil,
        tiles(features, QA))
    -- the actions put in another order, or one of them taken off
    features = moved({ quick_actions_list = { "book_info", "xray", "recap" }, _dismissed_quick_actions = { "summarize_full_document",
        "main_points", "analyze_highlights", "extract_insights", "key_arguments", "discussion_questions", "quiz", "suggest_from_library" } })
    TestRunner:assertTrue(tiles(features, QA):find("^action:book_info action:xray action:recap ") ~= nil, tiles(features, QA))
    -- taken off by the reader it stays off
    features = moved({ _dismissed_quick_actions = { "book_info" }, features = { qa_show_notebook = false } })
    TestRunner:assertTrue(not PanelStore.holds(features, QA, "action:book_info"), tiles(features, QA))
end)

TestRunner:test("Quick Settings: the reader's order, without what they had hidden; what is missing in it comes beside its neighbour", function()
    local features = moved({
        qs_items_order = { "web_search", "model", "a_tile_of_long_ago", "provider" },
        features = { qs_show_provider = false, qs_show_chat_history = false, qs_left_align = false },
    })
    local now = tiles(features, QS)
    TestRunner:assertTrue(now:find("^web_search book_tools quick_answer spoiler .* model behavior domain extended_thinking$") ~= nil, now)
    TestRunner:assertEqual(#PanelStore.tiles(features, QS), #BEFORE - 2, "the tiles they knew, no fewer and no others")
    TestRunner:assertTrue(not PanelStore.holds(features, QS, "provider") and not PanelStore.holds(features, QS, "chat_history"), now)
    TestRunner:assertEqual(PanelStore.isLeft(features, QS), false)
    TestRunner:assertEqual(PanelStore.isArranged(features, QA), false, "the other panel was as shipped")
end)

TestRunner:test("Quick Settings: what a reader had hidden stays off, also where it ships again, today or in a later version", function()
    local features = moved({ features = { qs_show_h_bypass = false, qs_show_d_bypass = false,
        qs_show_translation_language = false, qs_show_provider = false } })
    for _idx, id in ipairs({ "h_bypass", "d_bypass", "translation_language", "provider", "long_press", "browse" }) do
        TestRunner:assertTrue(not PanelStore.holds(features, QS, id), id .. ": " .. tiles(features, QS))
    end
    TestRunner:assertEqual(#PanelStore.tiles(features, QS), #BEFORE - 4, "and what they had is all there")
    TestRunner:assertTrue(tiles(features, QS):find(" minimal_popup languages dictionary_language ", 1, true) ~= nil,
        "Answer Language, which is one tile with Language now, in its place: " .. tiles(features, QS))
    -- (Provider ships with it no more: the list knows it all the same)
    local knows = {}
    for _idx, id in ipairs(features.panels[1].seen) do knows[id] = true end
    for _idx, id in ipairs(BEFORE) do TestRunner:assertTrue(knows[id], id .. " is nothing new to it") end
    for _idx, id in ipairs(PanelStore.shipped(QS)) do
        TestRunner:assertTrue(knows[id] or PanelStore.isLine(id), id .. " is nothing new to it")
    end
end)

TestRunner:test("Quick Actions: the actions, then the rest, each in the reader's order, with their own actions and without what they took off", function()
    local features = moved({
        quick_actions_list = { "recap", "ui_1", "xray" },
        _dismissed_quick_actions = { "book_info", "summarize_full_document", "main_points", "analyze_highlights", "extract_insights",
            "key_arguments", "discussion_questions", "quiz", "suggest_from_library", "xray" },
        qa_utilities_order = { "book_settings", "chat_history", "translate_page", "new_book_chat",
            "continue_last_chat", "general_chat", "notebook", "view_caches", "background_tasks", "book_group", "book_overview",
            "ai_quick_settings" },
        features = { qa_show_notebook = false, qa_show_chat_history = true, qa_left_align = true },
    })
    TestRunner:assertEqual(tiles(features, QA), "action:recap action:ui_1 action:xray book_settings book_chats translate_page "
        .. "select_from_page new_book_chat continue_last_chat general_chat view_caches background_tasks book_group book_overview "
        .. "ai_quick_settings", "one that is in the list is on it, dismissed once or not; Continue Last Chat stays theirs, "
        .. "and Select from Page Image, which came with v0.27, stands where it ships")
    TestRunner:assertEqual(PanelStore.isLeft(features, QA), true)
    TestRunner:assertEqual(PanelStore.isArranged(features, QS), false)
    -- a book's own chats were hidden under the name both panels had for theirs
    features = moved({ features = { qa_show_chat_history = false } })
    TestRunner:assertEqual(PanelStore.holds(features, QA, "book_chats"), false)
    TestRunner:assertEqual(PanelStore.isArranged(features, QS), false, "every book's, on the other panel, were not")
end)

TestRunner:test("Quick Actions arranged since: This Book's Last Chat took the place of Continue Last Chat, so nothing is put on it or taken off", function()
    local before = "action:xray translate_page select_from_page line:1 new_book_chat continue_last_chat general_chat book_chats"
    local list, features = {}, nil
    for id in before:gmatch("%S+") do list[#list + 1] = id end
    -- (what its list knew: what shipped by then)
    local knew = without(PanelStore.shipped(QA), "book_last_chat", "line:1")
    knew[#knew + 1] = "continue_last_chat"
    features = { panels = { { id = QA, tiles = list, seen = knew } } }
    TestRunner:assertEqual(tiles(features, QA), before)
    -- also where they had taken that one off
    features = { panels = { { id = QA, tiles = without(list, "continue_last_chat"), seen = knew } } }
    TestRunner:assertTrue(not PanelStore.holds(features, QA, "book_last_chat"), tiles(features, QA))
    -- and one who had hidden it before v0.27
    features = moved({ features = { qa_show_continue_last_chat = false } })
    TestRunner:assertTrue(not PanelStore.holds(features, QA, "book_last_chat") and not PanelStore.holds(features, QA, "continue_last_chat"),
        tiles(features, QA))
    TestRunner:assertTrue(tiles(features, QA):find(" translate_page select_from_page new_book_chat general_chat ", 1, true) ~= nil, tiles(features, QA))
end)

TestRunner:test("the old lists stay in the file, unread", function()
    local store = { qs_items_order = { "model" }, quick_actions_list = { "recap" }, features = { qs_show_domain = false } }
    moved(store)
    TestRunner:assertEqual(table.concat(store.qs_items_order, " ") .. " " .. table.concat(store.quick_actions_list, " "), "model recap")
    TestRunner:assertEqual(store.features.qs_show_domain, false)
end)

TestRunner:test("the panels are part of a backup, joined panel by panel; the move's stamp is not", function()
    local Registry = require("koassistant.storage.storage_registry")
    local where = {}
    for bucket, keys in pairs(Registry.SETTINGS_SUBKEYS) do
        for _idx, key in ipairs(keys) do where[key] = bucket end
    end
    TestRunner:assertEqual(where.panels, "assets")
    TestRunner:assertEqual(where._panels_migrated, "internal")
end)

return TestRunner:summary()
