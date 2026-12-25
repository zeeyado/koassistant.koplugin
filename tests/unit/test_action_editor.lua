-- The editor of an action: three screens on one base (B571).
--
-- Quick Edit, the wizard (a new action, and Full Editor) and a built-in's
-- settings were three editors with a copy of each picker. Walked button by
-- button they lost what was picked in some places, stored a change before
-- Save in others and left windows open behind them. The rules below hold for
-- every button of every screen, whichever setting it is: a new setting, or a
-- change to a picker, is looked at by the same walk (tests/lib/editor_walk.lua).
--
-- What a record looks like after a Save, field by field: test_action_fields.lua
-- and test_action_editors_roundtrip.lua.
--
-- Run: lua tests/unit/test_action_editor.lua  (or lua tests/run_tests.lua --unit)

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

print("")
print(string.rep("=", 50))
print("  The editor of an action, button by button")
print(string.rep("=", 50))

-- the manager's list window is KOReader's Menu, which this file never shows
local MENU = "ui/widget/menu"
local had_menu = package.loaded[MENU]
if not had_menu then
    local ok = pcall(require, MENU)
    if not ok then package.loaded[MENU] = { new = function(_c, o) return o or {} end, extend = function(_c, o) return o or {} end } end
end
local ui = require("ui_recorder").install({ "ui/widget/spinwidget" })
local Walk = require("editor_walk")
local ActionEditor = require("koassistant.ui.action_editor")

local WORLD = {
    custom = {
        -- every setting away from its default
        { text = "Margin Notes", context = "highlight", prompt = "Explain {highlighted_text}.",
            behavior_variant = "none", include_book_context = true, skip_language_instruction = true, skip_domain = true,
            skip_background = false, domain = "philosophy", api_params = { temperature = 0.3, max_tokens = 1234 },
            provider = "anthropic", model = "claude-sonnet-5-5", model_tier = "fast",
            use_book_text = true, use_highlights = true, use_annotations = true, use_notebook = true, use_library = true,
            use_advanced_stats = true, accept_quick_answer = true, compact_view = true, minimal_buttons = true,
            enable_web_search = false, enabled = true },
        -- a reasoning of its own for some providers
        { text = "Book Reads", context = "book", prompt = "About {title}. {book_text_section}", use_book_text = true,
            provider = "openai", reasoning_config = { anthropic = { effort = "high", budget = 4096 }, openai = { effort = "low" },
                gemini = { level = "high" }, deepseek = true }, enabled = true },
        -- two places in one action
        { text = "Two Worlds", context = "highlight+general", prompt = "Hm.", dictionary_view = true, minimal_buttons = true, enabled = true },
        { text = "Book Or Not", context = "book+general", prompt = "Hm.", enabled = true },
        -- the reasoning fields from before reasoning_config
        { text = "Old Thinking", context = "highlight", prompt = "Hm {highlighted_text}.", extended_thinking = "on",
            thinking_budget = 8000, enabled = true },
        { text = "Plain", context = "highlight", prompt = "Hm {highlighted_text}.", enabled = true },
    },
    overrides = { ["book:recap"] = { reasoning_config = { anthropic = { effort = "low" } }, use_notebook = true } },
    features = {
        custom_behaviors = { { id = "mine", name = "Mine", text = "Be mine." } },
        custom_domains = { { id = "own_domain", name = "Own Domain", context = "All of it." } },
        custom_providers = { { id = "custom_stub", name = "My Server", default_model = "m-one",
            base_url = "http://localhost", api_key_required = false } },
        custom_models = { custom_stub = { "m-one", "m-two" } },
        minimal_popup_actions = { "dictionary" },
    },
}
local function world() return Walk.new(ui, WORLD) end

-- ------------------------------------------------------------------ the walk
-- Every path of an editor, and what is wrong at its end.
local function walkOf(editor, which, door)
    local walk, faults, screens, seen = world(), {}, {}, 0
    local function fault(what, key, more)
        faults[#faults + 1] = what .. ": " .. key .. (more and " (" .. more .. ")" or "")
    end
    walk:each(editor, which, door, function(path, w)
        seen = seen + 1
        local key, last = table.concat(path, " > "), path[#path]
        screens[key] = w:screen()
        if last ~= "tap:Save" and last ~= "tap:Create" then
            local stored = w:storedDiff()
            if #stored > 0 then fault("stored before a Save", key, table.concat(stored, "; ")) end
        end
        local save = w:atSettings()
        if save then
            if #ui.stack > 1 then fault("a window is left under the settings", key, tostring(#ui.stack)) end
            local shown = w:rows()
            -- (a pick that was not the picked one shows)
            if #path == 2 and last:find("tap:○", 1, true) and shown == screens["rows"] then fault("the pick does not show", key) end
            w:act("tap:" .. save)
            if #ui.stack > 0 then fault("a window is left after the Save", key, tostring(ui:top().title)) end
            if editor ~= "new" then
                w:open(editor, w.id, door)
                if w:rows() ~= shown then fault("not there when opened again", key, shown .. "\n      -> " .. w:rows()) end
            end
        elseif #path == 0 then
            fault("the settings screen did not open", key)
        end
        if #path == 0 then w:reset(); w:open(editor, which, door); screens["rows"] = w:rows() end
        local touched = w:touched()
        if #touched > 0 then fault("changed in place", key, table.concat(touched, "; ")) end
    end)
    -- A tap outside a picker (KOReader's Back key too) is its Cancel; the list
    -- of the providers has Done, and a tap outside is Done
    for key, screen in pairs(screens) do
        local before = key:match("^(.*)outside$")
        if before then
            local other = screens[before .. "tap:Cancel"] or screens[before .. "tap:Done"]
            if other and other ~= screen then fault("a tap outside is not its Cancel", key) end
        end
    end
    return faults, seen, screens
end

for _idx, job in ipairs({
    { "quick", "Margin Notes", "list" }, { "wizard", "Book Reads", "hold" }, { "wizard", "Two Worlds", "list" },
    { "quick", "Old Thinking", "hold" }, { "new", "Highlight", "list" }, { "new", "Library", "list" },
    { "builtin", "dictionary", "hold" }, { "builtin", "recap", "list" }, { "builtin", "analyze_library", "list" },
}) do
    local editor, which, door = job[1], job[2], job[3]
    TestRunner:test(string.format("%s, %s (%s): every button and every pick", editor, which, door), function()
        local faults, seen = walkOf(editor, which, door)
        TestRunner:assertTrue(seen > 250, "the screens were walked (" .. seen .. " paths)")
        TestRunner:assertEqual(#faults, 0, table.concat(faults, "\n    ", 1, math.min(#faults, 5)))
    end)
end

-- ------------------------------------------------------------------ from Quick Edit into the wizard
TestRunner:test("Full Editor takes what was changed in Quick Edit along; its Save writes that alone", function()
    local w = world()
    w:open("quick", "Margin Notes")
    w:act("tap:☑ Takes the Quick preset")
    w:act("tap:Name: Margin Notes")
    w:act("type:Margin Notes II")
    w:act("tap:OK")
    w:act("tap:Full Editor")
    TestRunner:assertEqual(ui:top().input, "Margin Notes II", "the new name is in the first step")
    w:act("tap:Next →")
    w:act("tap:Next →")
    TestRunner:assertTrue(ui:has("☐ Takes the Quick preset"), "the switch is off in the last one")
    TestRunner:assertEqual(#w:storedDiff(), 0, "nothing is stored on the way")
    w:act("tap:Save")
    TestRunner:assertEqual(table.concat(w:storedDiff(), "; "),
        "1.1.accept_quick_answer: true -> nil; 1.1.text: Margin Notes -> Margin Notes II")
    -- and left without a Save nothing of it stays
    w:reset()
    w:open("quick", "Margin Notes")
    w:act("tap:☑ Takes the Quick preset")
    w:act("tap:Full Editor")
    w:act("tap:Cancel")
    TestRunner:assertEqual(#w:storedDiff(), 0)
    w:open("quick", "Margin Notes")
    TestRunner:assertTrue(ui:has("☑ Takes the Quick preset"), "opened again, the switch is as it was")
end)

-- ------------------------------------------------------------------ the wizard's first step
TestRunner:test("the two boxes of the first step: an action's real places, changed at the Save and not before", function()
    local w = world()
    local id = w:action("Plain", "list").id
    w.service:toggleHighlightMenuAction(id)
    local function first()
        w.pm:showPromptEditor(w:action("Plain", "list"))
        return ui:texts()
    end
    first()
    TestRunner:assertTrue(ui:has("☑ Highlight Menu") and ui:has("☐ Dictionary Popup"), "where the action stands now")
    w:act("tap:☑ Highlight Menu")
    w:act("tap:☐ Dictionary Popup")
    TestRunner:assertTrue(ui:has("☐ Highlight Menu") and ui:has("☑ Dictionary Popup"), "the boxes turn")
    TestRunner:assertTrue(w.service:isInHighlightMenu(id) and not w.service:isInDictionaryPopup(id), "the menus wait for the Save")
    w:act("tap:Cancel")
    first()
    TestRunner:assertTrue(ui:has("☑ Highlight Menu") and ui:has("☐ Dictionary Popup"), "Cancel changed nothing")
    w:act("tap:☑ Highlight Menu")
    w:act("tap:☐ Dictionary Popup")
    w:act("tap:Next →")
    w:act("tap:Next →")
    w:act("tap:Save")
    TestRunner:assertTrue(not w.service:isInHighlightMenu(id) and w.service:isInDictionaryPopup(id), "the Save moves it")
    -- a Save that leaves the boxes alone moves nothing
    first()
    w:act("tap:Next →")
    w:act("tap:Next →")
    w:act("tap:Save")
    TestRunner:assertTrue(not w.service:isInHighlightMenu(id) and w.service:isInDictionaryPopup(id))
    -- an action of a book has no such boxes
    w.pm:showPromptEditor(w:action("Book Reads", "list"))
    TestRunner:assertTrue(not table.concat(ui:texts(), "|"):find("Highlight Menu", 1, true))
end)

TestRunner:test("a new action goes into the menus its boxes name once it is created", function()
    local w = world()
    w.pm:showPromptEditor(nil)
    w:act("type:Fresh")
    w:act("tap:Context: Not set")
    w:act("tap:○ Highlight")
    TestRunner:assertEqual(ui:top().input, "Fresh", "the name typed before the context stays")
    w:act("tap:☐ Highlight Menu")
    w:act("tap:Next →")
    w:act("type:Say hello.")
    w:act("tap:Next →")
    w:act("tap:Create")
    local record = w.data.custom_actions[#w.data.custom_actions]
    TestRunner:assertEqual(record.text .. " " .. record.context .. " " .. record.prompt, "Fresh highlight Say hello.")
    TestRunner:assertTrue(w.service:isInHighlightMenu(record.id) and not w.service:isInDictionaryPopup(record.id))
    TestRunner:assertTrue(table.concat(w.said, "\n"):find("Added to the highlight menu", 1, true) ~= nil, "and the reader is told")
end)

TestRunner:test("the wizard's way out draws the list in the place of the one below it, never over it", function()
    for _idx, way in ipairs({ "tap:Cancel", "outside", "tap:Save" }) do
        local w = world()
        local list = { _widget = MENU, title = "Manage Actions" }
        ui.UIManager:show(list)
        w.pm.prompts_menu = list
        w.pm:showPromptEditor(w:action("Plain", "list"))
        if way ~= "tap:Cancel" then
            w:act("tap:Next →")
            w:act("tap:Next →")
        end
        w:act(way)
        TestRunner:assertTrue(not ui.UIManager:isWidgetShown(list), way .. ": the list below is closed")
        TestRunner:assertEqual(w.pm.prompts_menu, nil, way)
        local opened = 0
        for _j, s in ipairs(w.said) do if s == "the list opens again" then opened = opened + 1 end end
        TestRunner:assertEqual(opened, 1, way .. ": and opened once")
        TestRunner:assertEqual(#ui.stack, 0, way .. ": nothing else is open")
    end
end)

-- ------------------------------------------------------------------ the boxes
TestRunner:test("the library boxes: Library Scan on every editor's screen, reading habits under it", function()
    local scan, habits = "Allow Library Scan", "Allow reading habits"
    for _idx, job in ipairs({ { "quick", "Plain" }, { "wizard", "Book Reads" }, { "new", "General" }, { "new", "Library" } }) do
        local w = world()
        w:open(job[1], job[2])
        TestRunner:assertTrue(ui:has("☐ " .. scan) and not ui:has("☐ " .. habits), job[1] .. ", " .. job[2])
        w:act("tap:☐ " .. scan)
        TestRunner:assertTrue(ui:has("☑ " .. scan) and ui:has("☐ " .. habits), "ticked, the habits' box shows")
        w:act("tap:☐ " .. habits)
        w:act("tap:☑ " .. scan)
        w:act("tap:" .. w:atSettings())
        local record = w.data.custom_actions[#w.data.custom_actions]
        TestRunner:assertTrue(record.use_library == nil and record.use_advanced_stats == nil, "unticked, the habits go off with it")
    end
    -- a built-in: where it takes the library as it ships, ticked or not
    local w = world()
    w:open("builtin", "analyze_library")
    w:act("tap:☑ " .. scan)
    TestRunner:assertTrue(ui:has("☐ " .. scan), "the box stays when it is unticked")
    w:act("tap:Save")
    TestRunner:assertEqual(w.data.builtin_action_overrides["library:analyze_library"].use_library, false, "the pick is kept")
    w:open("builtin", "recap")
    TestRunner:assertTrue(not table.concat(ui:texts(), "|"):find(scan, 1, true), "one that takes none has no box")
end)

TestRunner:test("notes come with their highlights: the box is held while the notes are on", function()
    local w = world()
    w:open("quick", "Plain")
    w:act("tap:☐ Allow annotation use (notes)")
    TestRunner:assertTrue(ui:has("☑ Allow highlight use ←"), "ticked by the notes")
    w:act("tap:☑ Allow highlight use ←")
    TestRunner:assertTrue(ui:has("☑ Allow highlight use ←"), "a tap says why and changes nothing")
    TestRunner:assertTrue(w.said[#w.said]:find("Highlights are always on", 1, true) ~= nil)
    w:act("tap:☑ Allow annotation use (notes)")
    TestRunner:assertTrue(ui:has("☑ Allow highlight use"), "the notes off, the highlights stay and can be turned off")
end)

-- ------------------------------------------------------------------ an action of two places
TestRunner:test("an action of two places: one row, off and on in both, the same action from every door", function()
    local w = world()
    w.pm:loadPrompts()
    local rows = 0
    for _idx, item in ipairs(w.pm:_buildActionManagerItems()) do
        if item.prompt and item.prompt.text == "Book Or Not" then rows = rows + 1 end
    end
    TestRunner:assertEqual(rows, 1, "one row in Manage Actions")
    local action = w:action("Book Or Not", "list")
    local id = action.id
    TestRunner:assertEqual(action.context, "book+general", "with both its places")
    w.pm:setPromptEnabled(id, action.context, false)
    for _idx, context in ipairs({ "book", "general" }) do
        for _j, a in ipairs(w.service:getAllPrompts(context, true)) do
            if a.id == id then TestRunner:assertEqual(a.enabled, false, "off in " .. context) end
        end
    end
    w.pm:setPromptEnabled(id, action.context, true)
    TestRunner:assertEqual(w.service:getAction("general", id).enabled, true)
    TestRunner:assertEqual((w.service:getAction("book+general", id) or {}).id, id, "found by the context it names itself")
    w.pm:duplicateAction(w:action("Book Or Not", "list"))
    TestRunner:assertEqual(w.data.custom_actions[#w.data.custom_actions].context, "book+general", "its copy works in both")
    -- "Insert…" offers what both of them fill in
    w.pm:showPromptEditor(action)
    w:act("tap:Next →")
    w:act("tap:Insert...")
    local offered = table.concat(ui:texts(), "|")
    TestRunner:assertTrue(offered:find("{title}", 1, true) ~= nil and offered:find("{previous_results}", 1, true) ~= nil, offered)
end)

TestRunner:test("its gesture is found again, under its own context, and taken away wherever it stands", function()
    local w = world()
    local action = w:action("Book Or Not", "list")
    local function stored() return (w.data.features.gesture_actions or {}) end
    TestRunner:assertEqual(w.pm:isGestureEnabled(action), false)
    w.pm:setGestureEnabled(action, true)
    TestRunner:assertEqual(stored()["book+general:" .. action.id], true)
    TestRunner:assertEqual(w.pm:isGestureEnabled(w:action(action.id, "hold")), true, "from the long press too")
    w.pm:setGestureEnabled(action, false)
    TestRunner:assertEqual(next(stored()), nil)
    -- one added from the list by an earlier release stands under one place
    w.data.features.gesture_actions = { ["book:" .. action.id] = true }
    TestRunner:assertEqual(w.pm:isGestureEnabled(action), true)
    w.pm:setGestureEnabled(action, false)
    TestRunner:assertEqual(next(stored()), nil, "taken away there")
    -- an action of one place, as before
    local plain = w:action("Book Reads", "list")
    w.pm:setGestureEnabled(plain, true)
    TestRunner:assertEqual(stored()["book:" .. plain.id], true)
end)

-- ------------------------------------------------------------------ the words
TestRunner:test("the Reasoning row names an off for one provider, whichever it is", function()
    local function text(config) return ActionEditor.reasoningText({ reasoning_config = config }) end
    TestRunner:assertEqual(text({ anthropic = false }), "A:OFF")
    TestRunner:assertEqual(text({ openai = false, gemini = { level = "high" } }), "O:OFF, G:H")
    TestRunner:assertEqual(text({ anthropic = { effort = "high", budget = 4096 } }), "A:H, A:4096")
    TestRunner:assertEqual(text({ zai = true, openrouter = { effort = "low" } }), "Z:ON, OR:L")
    TestRunner:assertEqual(ActionEditor.reasoningText({ extended_thinking = "on", thinking_budget = 8000 }), "On (8000 tokens)")
    TestRunner:assertEqual(ActionEditor.reasoningText({ extended_thinking = "off" }), "Force OFF")
end)

-- everything replaced goes back: one Lua process runs the whole suite
ui:restore()
if not had_menu then package.loaded[MENU] = nil end

return TestRunner:summary()
