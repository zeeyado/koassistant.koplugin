-- The long press of an action's button, and of the toolbar's Send and Attach
-- (koassistant/ui/action_hold.lua, B122, B1077): what stands in its window from top
-- to bottom at every door, what an action leaves out of what the reader has on, and
-- where it stands (Move, Remove) in each menu. The window itself is
-- test_hold_window.lua's; an action's own page, behind Edit…, test_action_editor.lua's;
-- what the run buttons are, test_run_options.lua's.
--
-- Run: lua tests/unit/test_action_hold.lua  (or lua tests/run_tests.lua --unit)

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
local Attachments = require("koassistant.request.attachments")

local function same(got, want, what) TestRunner:assertEqual(got, want, what) end

-- A plugin with the real lists and actions, over settings of its own
local function world(features, spec)
    spec = spec or {}
    spec.features = require("plain_words")(features)
    local walk = Walk.new(ui, spec)
    walk.plugin._xrayTapOpens = function() return false end
    walk.plugin.onKOAssistantSettings = function(_p, id) walk.said[#walk.said + 1] = "Settings at " .. id end
    return walk.plugin, walk
end

-- The rows of a window, "==" for its double line
local function rows(dialog)
    local out = {}
    for _idx, row in ipairs((dialog or ui:top()).buttons) do
        local cells = {}
        for _j, b in ipairs(row) do cells[#cells + 1] = b.text end
        out[#out + 1] = #row == 0 and "==" or table.concat(cells, " + ")
    end
    return table.concat(out, " / ")
end

-- Its run buttons stood in for (which there are is test_run_options.lua's)
local function withRunButtons(names, fn)
    local real = ActionHold.runButtons
    ActionHold.runButtons = function(_plugin, _action, opts)
        local out = {}
        for i, name in ipairs(names) do
            out[i] = { label = name, run = function() opts.run({ asked = name }, name) end }
        end
        return out
    end
    local ok, err = pcall(fn)
    ActionHold.runButtons = real
    if not ok then error(err, 0) end
end

-- ------------------------------------------------------------ an action's window

TestRunner:test("an action: its name, one sentence, what runs it once another way, a line, its place, its page", function()
    local plugin = world()
    local ran = {}
    withRunButtons({ "One way", "Another", "More models…" }, function()
        ActionHold.show(plugin, plugin.action_service:getAction("highlight", "explain"), {
            surface = "highlight",
            run = function(variant, label) ran[#ran + 1] = { variant = variant, label = label } end,
        })
        local window = ui:top()
        same(window.title:match("^[^\n]*"), "Explain")
        same(window.text, Actions.getById("explain").about .. "\nRun once:", "one sentence and what the buttons under it are: nothing it does not use is on")
        same(rows(), "One way + Another / More models… / == / Move + Remove from Menu / Edit… + Close")
        ui:tap("Another")
        same(#ui.stack, 0, "the window goes first")
        same(ran[1].variant.asked .. ", " .. ran[1].label, "Another, Another")
    end)
end)

TestRunner:test("a menu that runs nothing from here has no run buttons; no menu, no place", function()
    local plugin = world()
    local explain = plugin.action_service:getAction("highlight", "explain")
    ActionHold.show(plugin, explain, { surface = "highlight" })
    same(rows(), "Move + Remove from Menu / Edit… + Close")
    same(ui:top().text, explain.about, "and no heading for them")
    ActionHold.show(plugin, explain, {})
    same(rows(), "Edit… + Close")
    ActionHold.show(nil, explain, { surface = "highlight" })
    same(rows(), "Close", "without a plugin: what it is, and Close")
    same(ui:top().text, explain.about)
end)

TestRunner:test("what an action is about: a built-in's own sentence, else the first of the reader's description", function()
    same(ActionHold.about({ about = "One sentence.", description = "Another. And more." }), "One sentence.")
    same(ActionHold.about({ description = "What it does. And how." }), "What it does.")
    same(ActionHold.about({ description = "" }), nil)
    same(ActionHold.about({}), nil)
    local long = ActionHold.about({ description = string.rep("ä", 80) })
    same(long, string.rep("ä", 55) .. "…", "two lines at most, cut on a whole letter")
end)

TestRunner:test("Edit… opens the action's page in the window's place; the menu below hears of a change there", function()
    local plugin = world()
    local explain, told = plugin.action_service:getAction("highlight", "explain"), {}
    local page
    local Editor = require("koassistant.ui.action_editor")
    local open = Editor.open
    Editor.open = function(manager, action, opts) page = { manager = manager, action = action, close = opts.on_close } end
    local ok, err = pcall(function()
        ActionHold.show(plugin, explain, { surface = "highlight", on_change = function() told[#told + 1] = "again" end })
        ui:tap("Edit…")
        same(#ui.stack, 0)
        same(page.action, explain)
        same(page.manager.plugin, plugin)
        page.close(false)
        same(#told, 0, "closed with nothing changed")
        page.close(true)
        same(#told, 1, "closed after a change")
    end)
    Editor.open = open
    if not ok then error(err, 0) end
end)

TestRunner:test("a look changes nothing: Close and a tap beside it tell nobody", function()
    local plugin = world()
    local told = 0
    local opts = { surface = "highlight", on_change = function() told = told + 1 end }
    local explain = plugin.action_service:getAction("highlight", "explain")
    ActionHold.show(plugin, explain, opts)
    ui:tap("Close")
    ActionHold.show(plugin, explain, opts)
    ui:tapOutside()
    same(told, 0)
end)

TestRunner:test("where a gesture can start it: the button for one, beside Edit…", function()
    local Device = require("device")
    local is_touch = Device.isTouchDevice
    Device.isTouchDevice = function() return true end
    local ok, err = pcall(function()
        local plugin = world()
        ActionHold.show(plugin, plugin.action_service:getAction("book", "book_info"), { surface = "file_browser", book_file = nil })
        TestRunner:assertTrue(rows():find("Gesture… + Edit… + Close", 1, true) ~= nil, rows())
        -- an action on selected text has none: no gesture can hand it the text
        ActionHold.show(plugin, plugin.action_service:getAction("highlight", "explain"), { surface = "highlight" })
        same(rows(), "Move + Remove from Menu / Edit… + Close")
    end)
    Device.isTouchDevice = is_touch
    if not ok then error(err, 0) end
end)

TestRunner:test("the settings of what it runs, under the double line: a page, or the one row there is", function()
    local plugin, walk = world()
    local function hold(context, id, opts)
        ActionHold.show(plugin, plugin.action_service:getAction(context, id), opts or { surface = "highlight" })
        return rows()
    end
    -- a page of the Settings menu
    TestRunner:assertTrue(hold("highlight", "fact_check"):find("^Web Search Settings… / ") ~= nil, rows())
    ui:tap("Web Search Settings…")
    same(walk.said[#walk.said], "Settings at web_search_submenu")
    -- a page that has a short panel: the panel
    hold("highlight", "translate")
    ui:tap("Translate Settings…")
    same(walk.said[#walk.said], "the panel of translate_settings opens")
    -- the one row there is about it stands there itself
    local recap = hold("book", "recap", { surface = "file_browser" })
    TestRunner:assertTrue(recap:find("^Recap Reminder: Off ▾ / ") ~= nil, recap)
    -- an action with none has none, and no line for it
    same(hold("highlight", "explain"), "Move + Remove from Menu / Edit… + Close")
end)

TestRunner:test("an action that is done here (Generate Image) has no run buttons: its choices are in its own popup", function()
    local plugin = world()
    local action
    for _idx, a in ipairs(plugin.action_service:getAllActions("highlight", true)) do
        if a.local_handler == "image_gen" then action = a end
    end
    ActionHold.show(plugin, action, { surface = "highlight", run = function() end })
    TestRunner:assertTrue(rows():find("More models…", 1, true) == nil, rows())
    TestRunner:assertTrue(rows():find("Image Settings…", 1, true) ~= nil, rows())
end)

-- ------------------------------------------------------------ what it leaves out

TestRunner:test("what the reader has on and this action does not take, in one line; nothing while it is off", function()
    local own = { id = "mine", context = "highlight", prompt = "Tell me about {highlighted_text}" }
    local state = { engine = {}, standing = { domain = "philosophy", web = true, quick = true }, domain = { name = "Philosophy" } }
    local function line(action, opts, st)
        st = st or state
        st.web = { never = require("koassistant.prompts.action_service").webRule(action) == "never" }
        return ActionHold.leavesOut(action, {}, st, opts)
    end
    same(line(Actions.getById("explain")), "Does not use: Web Search", "it takes the domain and Quick Answer")
    same(line(Actions.getById("translate")), "Does not use: Domain (Philosophy), Web Search, Quick Answer")
    same(line(own), "Does not use: Quick Answer")
    same(line(Actions.getById("translate"), nil, { engine = {}, standing = {} }), nil, "none of it is on")
    same(line(Actions.getById("translate"), nil, { engine = { current = "machine" }, standing = state.standing }), nil,
        "Google translates with none of them")
    own.domain = "philosophy"
    same(line(own), "Does not use: Quick Answer", "its own domain is the one that is on")
    own.domain = "history"
    same(line(own), "Does not use: Domain (Philosophy), Quick Answer")
    same(line({ id = "xray_lookup", local_handler = "xray_lookup" }), nil, "no request")
    same(line({ id = "add_to_notebook", menu_button = true }), nil)
end)

TestRunner:test("what is attached goes with a run from the window it was attached in: named there alone", function()
    local count = Attachments.count
    local ok, err = pcall(function()
        local state = { engine = {}, standing = {}, web = {} }
        local xray = Actions.getById("xray")
        TestRunner:assertTrue(Attachments.skippedBy(xray) and true, "it takes no attachments")
        Attachments.count = function() return 0 end
        same(ActionHold.leavesOut(xray, {}, state, { surface = "input" }), nil)
        Attachments.count = function() return 2 end
        same(ActionHold.leavesOut(xray, {}, state, { surface = "input" }), "Does not use: what you attached")
        same(ActionHold.leavesOut(xray, {}, state, { surface = "highlight" }), nil)
    end)
    Attachments.count = count
    if not ok then error(err, 0) end
end)

TestRunner:test("the window says it under the sentence, and With domain takes it in once", function()
    local plugin = world({ selected_domain = "synthesis" })
    local ran
    ActionHold.show(plugin, plugin.action_service:getAction("highlight", "translate"),
        { surface = "highlight", run = function(variant) ran = variant end })
    same(ui:top().text, Actions.getById("translate").about .. "\nDoes not use: Domain (Synthesis)\nRun once:")
    ui:tap("With domain: Synthesis")
    same(ran.domain, true)
    -- (an action that takes it says nothing of it)
    ActionHold.show(plugin, plugin.action_service:getAction("highlight", "explain"), { surface = "highlight", run = function() end })
    same(ui:top().text, Actions.getById("explain").about .. "\nRun once:")
    same(ui:has("With domain: Synthesis"), false)
end)

-- Which of the toolbar's chips, and of the settings they stand for, an action follows
-- (B849): read from the shipped actions themselves, so a changed flag changes this.
TestRunner:test("the facts behind it: what an action follows, always does and never does", function()
    local function facts(action, features, picture)
        local f = ActionHold.chipFacts(type(action) == "string" and Actions.getById(action) or action, features or {}, picture)
        return table.concat(f.follows, " ") .. " | " .. table.concat(f.always, " ") .. " | " .. table.concat(f.never, " "), f
    end
    same(facts("explain"), "domain quick ctx attach spoiler |  | web tools")
    same(facts("quick_explain"), "domain quick ctx attach spoiler |  | web tools")
    -- (an action that can search the text asks in its own source popup, whatever Text
    -- Search's button says: that button is in none of the lists for it)
    same(facts("explain_in_context"), "domain quick attach spoiler |  | web ctx")
    same(facts("analyze_in_context"), "domain attach spoiler |  | web quick ctx")
    -- (an Automatic is a never here; which run is the exception: RunOptions.stateFor)
    same(facts({ id = "auto", context = "book", prompt = "About {title}", enable_web_search = "automatic" }),
        "domain attach spoiler |  | web tools quick")
    -- (a book action flagged for it has no source row for the search: never)
    same(facts({ id = "bk", context = "book", prompt = "About {title}", smart_retrieval = true }),
        "domain web attach spoiler |  | tools quick")
    local bare, no_domain = facts("translate")
    TestRunner:assertTrue(bare:find("^ |  | ") ~= nil, bare)
    same(no_domain.dict_context, nil)
    local _line, with_context = facts("translate", { translate_use_context = true })
    same(table.concat(with_context.always, " "), "ctx", "its own switch takes the text around the selection, whatever the chip says")
    local _define, words = facts("quick_define")
    same(words.dict_context, true, "the word's sentence, by the Dictionary's settings")
    -- an action that always searches
    local _fact, always = facts("fact_check")
    same(table.concat(always.always, " "), "web")
    -- a reader's own action: every flag left open follows
    local own = { id = "mine", context = "highlight", prompt = "Tell me about {highlighted_text}", source = "ui" }
    same(facts(own), "domain web ctx attach spoiler |  | tools quick")
    -- (one set to take the text around the selection takes as much as the button says, none included)
    own.use_surrounding_context = true
    same(facts(own), "domain web ctx attach spoiler |  | tools quick")
    -- a book action: no selection, so nothing around one; the rest by its flags
    same(facts({ id = "b", context = "book", prompt = "About {title}", accept_quick_answer = true }),
        "domain web quick attach spoiler |  | tools")
    -- a general action: nothing to spoil either
    same(facts({ id = "g", context = "general", prompt = "Hello" }), "domain web attach |  | tools quick")
    -- an action that saves its result takes no Quick preset whatever its flag says: the
    -- request refuses it (RunOptions.isModelOnly)
    local saved = { id = "s", context = "book", prompt = "About {title}", accept_quick_answer = true, use_response_caching = true }
    same(facts(saved), "domain web spoiler |  | tools quick attach")
    same(require("koassistant.request.run_options").isModelOnly(saved), true, "the request's own rule")
    -- an action with a domain of its own takes neither the book's nor the global one
    local pinned = { id = "p", context = "highlight", prompt = "x {highlighted_text}", domain = "synthesis" }
    local line, f = facts(pinned)
    same(line, "web ctx attach spoiler |  | domain tools quick")
    same(f.own_domain, "synthesis")
    pinned.skip_domain = true
    _line, f = facts(pinned)
    same(f.own_domain, nil, "an action that takes no domain has none of its own")
    -- on a picture of the page there is no text around it
    for _idx, id in ipairs({ "explain", "eli5", "summarize", "fact_check", "translate", "read_as_text" }) do
        local said = facts(id, { translate_use_context = true, highlight_context_mode = "paragraph" }, true)
        TestRunner:assertFalse(said:find("ctx", 1, true) ~= nil, id .. ": " .. said)
    end
    -- each fact is what the request's own assembly reads (no rule restated here)
    local src = io.open("koassistant/ui/action_hold.lua", "r"):read("*a")
    TestRunner:assertTrue(src:find("Actions.effectiveSurroundingContextMode(action, features,", 1, true) ~= nil)
    TestRunner:assertTrue(src:find('require("koassistant.request.attachments").skippedBy(action)', 1, true) ~= nil)
end)

-- ------------------------------------------------------------ where a button stands

-- A fake action_service with the real method names: every surface's pair is
-- looked up by name, so a rename in action_service fails here, not on device.
local function fakePlugin()
    local svc = { sets = { highlight = {}, dictionary = {}, fb = {}, general = {}, input = {}, selection = {} } }
    local function has(set, id) return svc.sets[set][id] == true end
    local function flip(set, id) svc.sets[set][id] = not svc.sets[set][id] end
    function svc:isInHighlightMenu(id) return has("highlight", id) end
    function svc:toggleHighlightMenuAction(id) flip("highlight", id) end
    function svc:isInDictionaryPopup(id) return has("dictionary", id) end
    function svc:toggleDictionaryPopupAction(id) flip("dictionary", id) end
    function svc:isInFileBrowser(id) return has("fb", id) end
    function svc:toggleFileBrowserAction(id) flip("fb", id) end
    function svc:isInSelectionMenu(id) return has("selection", id) end
    function svc:toggleSelectionMenuAction(id) flip("selection", id) end
    function svc:isInGeneralMenu(id) return has("general", id) end
    function svc:toggleGeneralMenuAction(id) flip("general", id) end
    function svc:isInInput(ctx, id) return has("input", ctx .. ":" .. id) end
    function svc:toggleInputAction(ctx, id) flip("input", ctx .. ":" .. id) end
    return { action_service = svc }, svc
end

TestRunner:test("on or off a menu: each goes through its own pair", function()
    local plugin, svc = fakePlugin()
    for _idx, surface in ipairs({ "highlight", "dictionary", "file_browser", "selection" }) do
        same(ActionHold.isOn(plugin, surface, nil, "explain"), false, surface .. " off")
        same(ActionHold.toggle(plugin, surface, nil, "explain"), true, surface .. " on after toggle")
        same(ActionHold.toggle(plugin, surface, nil, "explain"), false, surface .. " off again")
    end
    same(ActionHold.toggle(plugin, "input", "book", "explain"), true, "input book")
    same(ActionHold.isOn(plugin, "input", "highlight", "explain"), false, "input contexts are separate")
    same(ActionHold.toggle(plugin, "input", "general", "explain"), true, "general dialog pair")
    same(svc.sets.general.explain, true, "general went through toggleGeneralMenuAction")
    same(ActionHold.isOn(plugin, "input", nil, "explain"), nil, "input without a context = no menu")
    same(ActionHold.isOn(plugin, "nowhere", nil, "explain"), nil, "unknown surface")
    same(ActionHold.toggle(plugin, "nowhere", nil, "explain"), nil, "unknown surface toggles nothing")
    same(ActionHold.isOn({}, "highlight", nil, "explain"), nil, "no service")
end)

TestRunner:test("on or off a panel: the tile the action has there, on that panel alone", function()
    local PanelStore = require("koassistant.ui.panel_store")
    local plugin, walk = world()
    local features = walk.data.features
    local qa = { panel = "quick_actions", name = "Quick Actions", tile = "action:recap" }
    same(ActionHold.surfaceLabel("panel", qa), "Quick Actions", "the line that says where it went")
    same(ActionHold.isOn(plugin, "panel", qa, "recap"), true, "as shipped")
    same(ActionHold.isOn(plugin, "panel", { panel = "quick_settings", tile = "action:recap" }, "recap"), false)
    same(ActionHold.toggle(plugin, "panel", qa, "recap"), false, "off it")
    same(PanelStore.holds(features, "quick_actions", "action:recap"), false)
    same(PanelStore.isArranged(features, "quick_settings"), false, "the other panel is not touched")
    same(ActionHold.toggle(plugin, "panel", qa, "recap"), true, "and on it again")
end)

TestRunner:test("on or off the toolbar: the row's own list, which knows what the reader took off", function()
    local plugin, walk = world()
    local features = function() return walk.data.features end
    same(ActionHold.isOn(plugin, "toolbar", nil, "quick"), true, "as shipped")
    same(ActionHold.toggle(plugin, "toolbar", nil, "quick"), false)
    same(table.concat(features().session_chips, " "):find("quick", 1, true), nil)
    same(features()._dismissed_session_chips[1], "quick", "remembered as taken off: no default brings it back")
    same(ActionHold.toggle(plugin, "toolbar", nil, "quick"), true)
    same(#features()._dismissed_session_chips, 0)
end)

TestRunner:test("Remove: the window goes, the button goes, the menu is told, and a line says so", function()
    local plugin = world()
    local order = {}
    ActionHold.show(plugin, plugin.action_service:getAction("highlight", "explain"), { surface = "highlight",
        on_change = function(now_on) order[#order + 1] = "menu again (" .. tostring(now_on) .. "), windows open: " .. #ui.stack end })
    ui:tap("Remove from Menu")
    same(plugin.action_service:isInHighlightMenu("explain"), false)
    same(table.concat(order, "; "), "menu again (false), windows open: 0")
    same(ui:top().text, "Removed from the highlight menu")
    -- held where it is not on the menu (a door of its own): what puts it there
    ActionHold.show(plugin, plugin.action_service:getAction("highlight", "explain"), { surface = "highlight" })
    same(rows(), "Add to the highlight menu / Edit… + Close")
    ui:tap("Add to the highlight menu")
    same(plugin.action_service:isInHighlightMenu("explain"), true)
    same(ui:top().text, "Added to the highlight menu")
end)

TestRunner:test("Move opens that menu's own list on this button; the menu is told once the list is left", function()
    local Manager = require("koassistant.ui.prompts_manager")
    local moveInMenu, asked = Manager.moveInMenu, nil
    Manager.moveInMenu = function(self, surface, ctx, id, on_close)
        asked = { plugin = self.plugin, surface = surface, ctx = ctx, id = id, done = on_close, windows = #ui.stack }
    end
    local ok, err = pcall(function()
        local plugin = world()
        local told = 0
        local function on_change() told = told + 1 end
        local function hold(context, id, opts)
            opts.on_change = on_change
            ActionHold.show(plugin, plugin.action_service:getAction(context, id), opts)
        end
        hold("highlight", "explain", { surface = "input", ctx = "highlight" })
        TestRunner:assertTrue(rows():find("Move + Remove from Window / Edit… + Close", 1, true) ~= nil, rows())
        ui:tap("Move")
        same(asked.surface .. " " .. asked.ctx .. " " .. asked.id, "input highlight explain")
        same(asked.windows, 0, "the window is gone first")
        same(asked.plugin, plugin)
        same(told, 0)
        asked.done()
        same(told, 1)
        -- a general chat's window has no order the reader sets
        same(Manager.canMove("input", "general"), false)
        same(Manager.canMove("input", "book"), true)
        same(Manager.canMove("panel"), false, "a panel's tiles are moved on the panel itself")
        -- (its own way to move, from the panel)
        local moved = 0
        hold("book", "recap", { surface = "panel", ctx = { panel = "quick_actions", name = "Quick Actions", tile = "action:recap" },
            move = function() moved = moved + 1 end })
        TestRunner:assertTrue(rows():find("Move + Remove from Panel", 1, true) ~= nil, rows())
        ui:tap("Move")
        same(moved, 1)
    end)
    Manager.moveInMenu = moveInMenu
    if not ok then error(err, 0) end
end)

TestRunner:test("each menu's list opens on the button, with the window that moves it; the place it came from hears of it once", function()
    local Manager = require("koassistant.ui.prompts_manager")
    local UIManager = require("ui/uimanager")
    local tick, waiting = rawget(UIManager, "nextTick"), {}
    UIManager.nextTick = function(_um, fn) waiting[#waiting + 1] = fn end
    local ok, err = pcall(function()
        for _idx, one in ipairs({
            { "highlight", nil, "explain" }, { "selection", nil, "translate" }, { "dictionary", nil, "dictionary" },
            { "input", "highlight", "explain" }, { "input", "library", "compare_books" }, { "toolbar", nil, "scope" },
        }) do
            local surface, ctx, id = one[1], one[2], one[3]
            local plugin = world()
            local told = 0
            Manager:new(plugin):moveInMenu(surface, ctx, id, function() told = told + 1 end)
            local list, window = ui.stack[1], ui.stack[2]
            local function place()
                for i, item in ipairs(list.item_table) do
                    if (item.button_id or item.action and item.action.id) == id then return i, item.bold end
                end
            end
            local at, bold = place()
            TestRunner:assertTrue(#ui.stack == 2 and bold == true, surface .. ": its list, on the button's row")
            local down = window.buttons[1][2]
            same(down.text, "↓", surface)
            down.callback()
            same(place(), at + 1, surface .. ": one place further down")
            same(#ui.stack, 2, "the window stays for the next move")
            ui:tapOutside()
            same(told, 0, "the list is still open")
            -- (the list's X and Back: KOReader's Menu closes itself and calls this)
            UIManager:close(list)
            list.close_callback()
            same(told, 0, "the list is off the screen first")
            for _j, fn in ipairs(waiting) do fn() end
            waiting = {}
            same(told, 1, surface)
        end
    end)
    UIManager.nextTick = tick
    if not ok then error(err, 0) end
end)

TestRunner:test("every place says what is taken off in few words", function()
    local plugin, _svc = fakePlugin()
    local win = { leave = function(run) run() end }
    for surface, words in pairs({ highlight = "Remove from Menu", selection = "Remove from Menu", file_browser = "Remove from Menu",
            dictionary = "Remove from Window" }) do
        ActionHold.toggle(plugin, surface, nil, "explain")
        local row = ActionHold.place(plugin, win, { surface = surface, id = "explain" })
        same(row[1].text .. " + " .. row[2].text, "Move + " .. words, surface)
    end
    local real = world()
    local toolbar = ActionHold.place(real, win, { surface = "toolbar", id = "web_search" })
    same(toolbar[1].text .. " + " .. toolbar[2].text, "Move + Remove from Toolbar")
    -- where only its order can be changed (the Reply box; Send)
    local fixed = ActionHold.place(real, win, { surface = "toolbar", id = "web_search", fixed = true })
    same(#fixed, 1)
    same(fixed[1].text, "Move")
    -- (one the reader hid on the toolbar still stands in the Reply box, and has no place to move to)
    ActionHold.toggle(real, "toolbar", nil, "web_search")
    same(ActionHold.place(real, win, { surface = "toolbar", id = "web_search", fixed = true }), nil)
end)

TestRunner:test("the real action_service has every method the surface table names", function()
    local ActionService = require("koassistant.prompts.action_service")
    for surface, spec in pairs(ActionHold.SURFACES) do
        if spec.is_in then
            same(type(ActionService[spec.is_in]), "function", surface .. " is_in")
            same(type(ActionService[spec.toggle]), "function", surface .. " toggle")
        end
    end
    for _idx, name in ipairs({ "isInInput", "toggleInputAction", "isInGeneralMenu", "toggleGeneralMenuAction" }) do
        same(type(ActionService[name]), "function", name)
    end
end)

-- ------------------------------------------------------------ buttons that are settings

TestRunner:test("the model's button and Quick Answer's have their tile's window, with their place in this menu", function()
    local Tiles = require("koassistant.ui.panel_tiles")
    local window, asked = Tiles.window, nil
    Tiles.window = function(_plugin, tile, o) asked = { tile = tile, o = o } end
    local ok, err = pcall(function()
        local plugin = world()
        local told = 0
        local function hold(id, opts)
            opts.on_change = function() told = told + 1 end
            opts.surface = "highlight"
            ActionHold.show(plugin, plugin.action_service:getAction("highlight", id), opts)
        end
        hold("quick_switch", {})
        same(asked.tile, "quick_answer")
        same(asked.o.name, nil, "the tile's own name")
        hold("model_switch", {})
        same(asked.tile, "model")
        same(asked.o.back ~= nil, true, "the menu again, once the settings are closed")
        same(#asked.o.place({ leave = function() end }) > 0, true, "Move and Remove")
        asked.o.on_close(false)
        same(told, 0)
        asked.o.on_close(true)
        same(told, 1, "another model: the menu says so")
        -- on something picked from a page the model is the one kept for those
        hold("model_switch", { picture = true })
        same(asked.tile, "select_from_page")
        same(asked.o.name, "Model")
    end)
    Tiles.window = window
    if not ok then error(err, 0) end
end)

-- ------------------------------------------------------------ the toolbar's Send and Attach

TestRunner:test("Send: what was typed, to another model; with nothing typed it says what it does", function()
    local plugin = world()
    local sent
    withRunButtons({ "A model", "No reasoning", "More models…" }, function()
        ActionHold.showSend(plugin, { run = function(variant) sent = variant end })
        same(ui:top().text, "Sends your message to another model. The chat goes on with it.")
        same(rows(), "A model + No reasoning / More models… / == / Close")
        ui:tap("No reasoning")
        same(sent.asked, "No reasoning")
    end)
    -- (Quick, the web and book info stay on their own buttons: the list is Send's)
    local asked
    local RunOptions = require("koassistant.request.run_options")
    local list = RunOptions.list
    RunOptions.list = function(features, o) asked = o.send return list(features, o) end
    local ok, err = pcall(ActionHold.showSend, plugin, { run = function() end })
    RunOptions.list = list
    if not ok then error(err, 0) end
    same(asked, true)
    ActionHold.showSend(plugin, {})
    same(ui:top().text, "Sends what you typed. Type a message first.")
    same(rows(), "Close")
    -- on the reader's toolbar: it can be moved there, and never taken off
    ActionHold.showSend(plugin, { on_change = function() end })
    same(rows(), "Move / Close")
end)

TestRunner:test("Attach: what can be taken along, and what is already; its place", function()
    local count = Attachments.count
    local ok, err = pcall(function()
        local plugin = world()
        local did = {}
        local menu = { open = function() did[#did + 1] = "open" end, manage = function() did[#did + 1] = "manage" end }
        Attachments.count = function() return 0 end
        ActionHold.showAttach(plugin, menu, { on_change = function() end })
        same(rows(), "Attach Something… / == / Move + Remove from Toolbar / Close")
        ui:tap("Attach Something…")
        Attachments.count = function() return 2 end
        ActionHold.showAttach(plugin, menu, { on_change = function() end, fixed = true })
        same(rows(), "Attach Something… / Attached (2): manage… / == / Move / Close", "the Reply box: its place alone")
        ui:tap("Attached (2): manage…")
        same(table.concat(did, " "), "open manage")
        same(#ui.stack > 0 and ui:top().title or nil, nil, "the window went first")
    end)
    Attachments.count = count
    if not ok then error(err, 0) end
end)

Walk.done()

return TestRunner:summary()
