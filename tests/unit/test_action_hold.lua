-- The shared action hold menu (koassistant/ui/action_hold.lua, 2026-09-07, B122):
-- the row plan per source and surface, and the membership pair per surface. What
-- Edit… and Duplicate open is the action's page (B571): test_action_editor.lua.
--
-- Run: lua tests/unit/test_action_hold.lua  (or lua tests/run_tests.lua --unit)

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
local ActionHold = require("koassistant.ui.action_hold")
local TestRunner = require("test_runner"):new()

local function ids(rows)
    local out = {}
    for _idx, r in ipairs(rows) do out[#out + 1] = r.id end
    return table.concat(out, ",")
end

TestRunner:test("plan: built-in on a surface it is on", function()
    local rows = ActionHold.plan({ id = "explain", source = "builtin" }, "highlight", true)
    TestRunner:assertEqual(ids(rows), "membership,edit,duplicate", "rows")
    TestRunner:assertEqual(rows[1].on, true, "remove offered")
end)

TestRunner:test("plan: built-in with an override gains Reset; not on the surface = Add", function()
    local rows = ActionHold.plan({ id = "explain", source = "builtin", has_override = true }, "file_browser", false)
    TestRunner:assertEqual(ids(rows), "membership,edit,duplicate,reset", "rows")
    TestRunner:assertEqual(rows[1].on, false, "add offered")
end)

TestRunner:test("plan: the reader's own and custom_actions.lua's have the same rows as a built-in", function()
    TestRunner:assertEqual(ids(ActionHold.plan({ id = "x", source = "ui" }, "highlight", true)),
        "membership,edit,duplicate", "ui")
    TestRunner:assertEqual(ids(ActionHold.plan({ id = "x", source = "config" }, "highlight", true)),
        "membership,edit,duplicate", "config: its page says where it is changed")
end)

TestRunner:test("plan: an action whose page has no Duplicate gets no duplicate row (B424)", function()
    TestRunner:assertEqual(ids(ActionHold.plan({ id = "xray", source = "builtin", no_duplicate = true }, "highlight", true)),
        "membership,edit", "no duplicate for X-Ray")
end)

TestRunner:test("plan: a button that is no request has a page too, and no duplicate; no surface = no membership row", function()
    TestRunner:assertEqual(ids(ActionHold.plan({ id = "xray_lookup", source = "builtin", local_handler = true }, "highlight", true)),
        "membership,edit", "its page holds the menus it stands in")
    TestRunner:assertEqual(ids(ActionHold.plan({ id = "explain", source = "builtin" }, nil, nil)),
        "edit,duplicate", "no surface")
    TestRunner:assertEqual(ids(ActionHold.plan({ id = "explain", source = "builtin" }, "input", nil)),
        "edit,duplicate", "surface without membership")
end)

-- Layout (B345, run_options_plan.md Q1): membership and Edit stay in the menu,
-- the rest folds under More…; a single folded row is not worth a sub-menu.
TestRunner:test("layout: membership and Edit stay, duplicate and reset fold", function()
    local primary, more = ActionHold.layout(ActionHold.plan(
        { id = "explain", source = "builtin", has_override = true }, "highlight", true))
    TestRunner:assertEqual(ids(primary), "membership,edit", "primary")
    TestRunner:assertEqual(ids(more), "duplicate,reset", "more")
end)

TestRunner:test("layout: a single folded row is shown directly", function()
    local primary, more = ActionHold.layout(ActionHold.plan({ id = "explain", source = "builtin" }, "highlight", true))
    TestRunner:assertEqual(ids(primary), "membership,edit,duplicate", "primary")
    TestRunner:assertEqual(#more, 0, "no More…")
end)

TestRunner:test("labels: Add/Remove name the surface", function()
    TestRunner:assertEqual(ActionHold.rowLabel({ id = "membership", on = true }, "highlight"),
        "Remove from the highlight menu", "remove")
    TestRunner:assertEqual(ActionHold.rowLabel({ id = "membership", on = false }, "file_browser"),
        "Add to the file browser menu", "add")
    TestRunner:assertEqual(ActionHold.rowLabel({ id = "membership", on = true }, "panel"),
        "Remove from Panel", "a panel: short, beside Move")
    TestRunner:assertEqual(ActionHold.rowLabel({ id = "membership", on = false }, "input"),
        "Add to this input dialog", "input")
end)

-- A fake action_service with the real method names: every surface's pair is
-- looked up by name, so a rename in action_service fails here, not on device.
local function fakeService()
    local svc = { sets = { highlight = {}, dictionary = {}, fb = {}, general = {}, input = {} } }
    local function has(set, id) return svc.sets[set][id] == true end
    local function flip(set, id) svc.sets[set][id] = not svc.sets[set][id] end
    function svc:isInHighlightMenu(id) return has("highlight", id) end
    function svc:toggleHighlightMenuAction(id) flip("highlight", id) end
    function svc:isInDictionaryPopup(id) return has("dictionary", id) end
    function svc:toggleDictionaryPopupAction(id) flip("dictionary", id) end
    function svc:isInFileBrowser(id) return has("fb", id) end
    function svc:toggleFileBrowserAction(id) flip("fb", id) end
    function svc:isInGeneralMenu(id) return has("general", id) end
    function svc:toggleGeneralMenuAction(id) flip("general", id) end
    function svc:isInInput(ctx, id) return has("input", ctx .. ":" .. id) end
    function svc:toggleInputAction(ctx, id) flip("input", ctx .. ":" .. id) end
    return svc
end

TestRunner:test("membership: every surface toggles through its own pair", function()
    local svc = fakeService()
    for _idx, surface in ipairs({ "highlight", "dictionary", "file_browser" }) do
        TestRunner:assertEqual(ActionHold.isOn(svc, surface, nil, "explain"), false, surface .. " off")
        TestRunner:assertEqual(ActionHold.toggle(svc, surface, nil, "explain"), true, surface .. " on after toggle")
        TestRunner:assertEqual(ActionHold.toggle(svc, surface, nil, "explain"), false, surface .. " off again")
    end
    TestRunner:assertEqual(ActionHold.toggle(svc, "input", "book", "explain"), true, "input book")
    TestRunner:assertEqual(ActionHold.isOn(svc, "input", "highlight", "explain"), false, "input contexts are separate")
    TestRunner:assertEqual(ActionHold.toggle(svc, "input", "general", "explain"), true, "general dialog pair")
    TestRunner:assertEqual(svc.sets.general.explain, true, "general went through toggleGeneralMenuAction")
    TestRunner:assertEqual(ActionHold.isOn(svc, "input", nil, "explain"), nil, "input without a context = no membership")
    TestRunner:assertEqual(ActionHold.isOn(svc, "nowhere", nil, "explain"), nil, "unknown surface")
    TestRunner:assertEqual(ActionHold.toggle(svc, "nowhere", nil, "explain"), nil, "unknown surface toggles nothing")
end)

TestRunner:test("membership of a panel: the tile the action has there, on that panel alone", function()
    local PanelStore = require("koassistant.ui.panel_store")
    local features = {}
    local svc = { settings = {
        readSetting = function() return features end, saveSetting = function() end, flush = function() end,
    } }
    local qa = { panel = "quick_actions", name = "Quick Actions", tile = "action:recap" }
    TestRunner:assertEqual(ActionHold.surfaceLabel("panel", qa), "Quick Actions", "the line that says where it went")
    TestRunner:assertEqual(ActionHold.isOn(svc, "panel", qa, "recap"), true, "as shipped")
    TestRunner:assertEqual(ActionHold.isOn(svc, "panel", { panel = "quick_settings", tile = "action:recap" }, "recap"), false)
    TestRunner:assertEqual(ActionHold.toggle(svc, "panel", qa, "recap"), false, "off it")
    TestRunner:assertEqual(PanelStore.holds(features, "quick_actions", "action:recap"), false)
    TestRunner:assertEqual(PanelStore.isArranged(features, "quick_settings"), false, "the other panel is not touched")
    TestRunner:assertEqual(ActionHold.toggle(svc, "panel", qa, "recap"), true, "and on it again")
end)

-- Which of the toolbar chips (and of the settings they stand for) an action
-- follows, under its description (B849; the maintainer, 2026-12-06: "should we
-- have some indicators that those dont affect certain actions somehow?").
-- Read from the shipped actions themselves, so a changed flag changes the line.
TestRunner:test("the chips line: what an action follows, always does and never does", function()
    local Actions = require("koassistant.prompts.actions")
    local function line(id, features) return ActionHold.followsLine(Actions.getById(id), features or {}) end
    TestRunner:assertEqual(line("explain"),
        "Follows: your domain, Quick, Ctx, Attach, Spoiler Protection. Never: Web, Text Search.")
    TestRunner:assertEqual(line("quick_explain"),
        "Follows: your domain, Quick, Ctx, Attach, Spoiler Protection. Never: Web, Text Search.")
    -- an action that can search the text asks in its own source popup, whatever
    -- Text Search's button says: the button is in none of the lists for it
    -- ("Follows" would be wrong, and "Never: Text Search" would say that it
    -- cannot search)
    TestRunner:assertEqual(line("explain_in_context"),
        "Follows: your domain, Quick, Attach, Spoiler Protection. Never: Web, Ctx.")
    TestRunner:assertEqual(line("analyze_in_context"),
        "Follows: your domain, Attach, Spoiler Protection. Never: Web, Quick, Ctx.")
    -- (a book action flagged for it has no source row for the search: never)
    TestRunner:assertEqual(ActionHold.followsLine({ id = "bk", context = "book", prompt = "About {title}",
        smart_retrieval = true }, {}), "Follows: your domain, Web, Attach, Spoiler Protection. Never: Text Search, Quick.")
    TestRunner:assertEqual(line("translate"), "Follows none of the toolbar chips.")
    TestRunner:assertEqual(line("translate", { translate_use_context = true }), "Always: Ctx. Follows none of the other toolbar chips.",
        "with its own context switch on it takes the text around the selection, whatever the chip says")
    TestRunner:assertEqual(line("quick_define"), "Follows none of the toolbar chips. Its context: Dictionary Settings.")
    TestRunner:assertEqual(line("dictionary"), "Follows none of the toolbar chips. Its context: Dictionary Settings.")
    -- an action that always searches says so
    local fact = line("fact_check")
    TestRunner:assertTrue(fact:find("Always: Web.", 1, true) ~= nil, fact)
    TestRunner:assertTrue(fact:find("Never: your domain", 1, true) ~= nil, fact)
    -- the facts behind the line, as data
    local facts = ActionHold.chipFacts(Actions.getById("explain"), {})
    TestRunner:assertEqual(table.concat(facts.follows, " "), "domain quick ctx attach spoiler")
    TestRunner:assertEqual(table.concat(facts.never, " "), "web tools")
    TestRunner:assertEqual(#facts.always, 0)
    -- a reader's own action: every flag left open follows
    local own = { id = "mine", context = "highlight", prompt = "Tell me about {highlighted_text}", source = "ui" }
    TestRunner:assertEqual(ActionHold.followsLine(own, {}), "Follows: your domain, Web, Ctx, Attach, Spoiler Protection. Never: Text Search, Quick.")
    own.use_surrounding_context = true
    TestRunner:assertEqual(ActionHold.followsLine(own, {}),
        "Follows: your domain, Web, Attach, Spoiler Protection. Always: Ctx. Never: Text Search, Quick.")
    -- a book action: no Ctx (there is no selection), the rest by its flags
    local book = { id = "b", context = "book", prompt = "About {title}", accept_quick_answer = true }
    TestRunner:assertEqual(ActionHold.followsLine(book, {}), "Follows: your domain, Web, Quick, Attach, Spoiler Protection. Never: Text Search.")
    -- a general action: neither Ctx nor Spoiler Protection applies
    TestRunner:assertEqual(ActionHold.followsLine({ id = "g", context = "general", prompt = "Hello" }, {}),
        "Follows: your domain, Web, Attach. Never: Text Search, Quick.")
    -- an action that saves its result takes no Quick preset whatever its flag
    -- says: the request refuses it (RunOptions.isModelOnly), so the line does
    -- (B915; the line read "Follows: ... Quick" for a hand-written action)
    local saved = { id = "s", context = "book", prompt = "About {title}", accept_quick_answer = true,
        use_response_caching = true }
    local saved_line = ActionHold.followsLine(saved, {})
    TestRunner:assertTrue(saved_line:find("Never: Text Search, Quick", 1, true) ~= nil, saved_line)
    TestRunner:assertTrue(saved_line:match("^Follows: [^.]*Quick") == nil, saved_line)
    TestRunner:assertTrue(require("koassistant.request.run_options").isModelOnly(saved), "the request's own rule")
    -- an action with a domain of its own takes neither the book's nor the
    -- global one (buildUnifiedRequestConfig: action.domain first), so it does
    -- not follow the Domain chip, and the line names what it takes (B915)
    local pinned = { id = "p", context = "highlight", prompt = "x {highlighted_text}", domain = "synthesis" }
    TestRunner:assertEqual(ActionHold.followsLine(pinned, {}),
        "Follows: Web, Ctx, Attach, Spoiler Protection. Never: your domain, Text Search, Quick. Its own domain: Synthesis.")
    TestRunner:assertEqual(ActionHold.chipFacts(pinned, {}).own_domain, "synthesis", "the fact as data")
    -- (a domain that is gone is named by its id; an action that takes no domain names none)
    pinned.domain = "gone_domain"
    TestRunner:assertTrue(ActionHold.followsLine(pinned, {}):find("Its own domain: gone_domain.", 1, true) ~= nil)
    pinned.skip_domain = true
    TestRunner:assertEqual(ActionHold.followsLine(pinned, {}),
        "Follows: Web, Ctx, Attach, Spoiler Protection. Never: your domain, Text Search, Quick.")
    -- a button that is no request has no line
    TestRunner:assertEqual(ActionHold.followsLine({ id = "xray_lookup", local_handler = "xray_lookup" }, {}), nil)
    TestRunner:assertEqual(ActionHold.followsLine({ id = "model_switch", menu_button = true }, {}), nil)
    TestRunner:assertEqual(ActionHold.followsLine(nil, {}), nil)
    -- each fact is what the request's own assembly reads (no rule restated here)
    local src = io.open("koassistant/ui/action_hold.lua", "r"):read("*a")
    TestRunner:assertTrue(src:find("Actions.effectiveSurroundingContextMode(action, features,", 1, true) ~= nil)
    TestRunner:assertTrue(src:find('require("koassistant.request.attachments").skippedBy(action)', 1, true) ~= nil)
end)

-- On a picture of the page there is no text around it: the line says nothing
-- of Ctx, whatever the action and its settings are (B085).
TestRunner:test("the chips line on a picture of the page names no Ctx", function()
    local Actions = require("koassistant.prompts.actions")
    local function line(id, features) return ActionHold.followsLine(Actions.getById(id), features or {}, true) end
    TestRunner:assertEqual(line("explain"), "Follows: your domain, Quick, Attach, Spoiler Protection. Never: Web, Text Search.")
    TestRunner:assertEqual(line("translate"), "Follows none of the toolbar chips.")
    TestRunner:assertEqual(line("translate", { translate_use_context = true }), "Follows none of the toolbar chips.",
        "its own context switch has nothing to take there")
    for _idx, id in ipairs({ "explain", "eli5", "summarize", "fact_check", "translate", "read_as_text" }) do
        local said = line(id, { translate_use_context = true, highlight_context_mode = "paragraph" })
        TestRunner:assertFalse(said:find("Ctx", 1, true) ~= nil, id .. ": " .. said)
    end
end)

TestRunner:test("the menu's title: the description, then the chips line", function()
    local saved = { package.loaded["ui/widget/buttondialog"], package.loaded["koassistant.request.run_options"] }
    local shown
    package.loaded["ui/widget/buttondialog"] = { new = function(_cls, o) shown = o return o end }
    local Actions = require("koassistant.prompts.actions")
    local explain = Actions.getById("explain")
    local plugin = {
        action_service = { isInSelectionMenu = function() return true end },
        settings = { readSetting = function() return {} end },
    }
    ActionHold.show(plugin, explain, { surface = "selection" })
    TestRunner:assertTrue(type(shown) == "table" and type(shown.title) == "string", "a menu with a title")
    TestRunner:assertTrue(shown.title:find("Follows: your domain, Quick, Ctx, Attach, Spoiler Protection. Never: Web, Text Search.", 1, true) ~= nil, shown.title)
    if explain.description and explain.description ~= "" then
        TestRunner:assertEqual(shown.title:sub(1, #explain.description), explain.description, "the description first")
        TestRunner:assertTrue(shown.title:find("\n\nFollows:", 1, true) ~= nil, "the line a paragraph of its own")
    end
    TestRunner:assertEqual(shown.buttons[1][1].text, "Remove from the selection menu", "the selection menu is a surface of the menu")
    -- an action with no description: the line alone
    shown = nil
    ActionHold.show(plugin, { id = "mine", context = "highlight", prompt = "x", source = "ui" }, { surface = "selection" })
    TestRunner:assertEqual(shown.title, "Follows: your domain, Web, Ctx, Attach, Spoiler Protection. Never: Text Search, Quick.")
    package.loaded["ui/widget/buttondialog"], package.loaded["koassistant.request.run_options"] = saved[1], saved[2]
end)

-- The Quick Answer button's way to its settings (B1051)
TestRunner:test("a button's own rows stand above the double line; a tap closes the menu, then runs", function()
    local saved = package.loaded["ui/widget/buttondialog"]
    local shown
    package.loaded["ui/widget/buttondialog"] = { new = function(_cls, o) shown = o return o end }
    local UIManager = require("ui/uimanager")
    local real_close = UIManager.close
    local order = {}
    UIManager.close = function() order[#order + 1] = "closed" end
    local button = require("koassistant.prompts.actions").getById("quick_switch")
    local plugin = {
        action_service = { isInHighlightMenu = function() return true end },
        settings = { readSetting = function() return {} end },
    }
    local ok, err = pcall(function()
        ActionHold.show(plugin, button, { surface = "highlight", rows = {
            { text = "Quick Answer settings…", callback = function() order[#order + 1] = "ran" end } } })
        TestRunner:assertEqual(shown.title, button.description, "no line about the toolbar chips: it is no request")
        TestRunner:assertEqual(shown.buttons[1][1].text, "Quick Answer settings…")
        TestRunner:assertEqual(#shown.buttons[2], 0, "the double line")
        TestRunner:assertEqual(shown.buttons[3][1].text, "Remove from the highlight menu")
        TestRunner:assertEqual(shown.buttons[4][1].text, "Edit…")
        shown.buttons[1][1].callback()
        TestRunner:assertEqual(table.concat(order, " "), "closed ran")
    end)
    package.loaded["ui/widget/buttondialog"], UIManager.close = saved, real_close
    if not ok then error(err, 0) end
end)

TestRunner:test("Edit… opens the action's page, Duplicate its copy's; the menu below hears of a change there", function()
    local MANAGER, PAGE = "koassistant.ui.prompts_manager", "koassistant.ui.action_editor"
    local saved = { package.loaded[MANAGER], package.loaded[PAGE] }
    local plugin, action, opened, told = {}, { id = "mine" }, nil, 0
    local function opens(what)
        return function(manager, which, opts)
            opened = { what = what, whole = manager.plugin == plugin and which == action, closed = opts.on_close }
        end
    end
    package.loaded[MANAGER] = { new = function(_cls, p) return { plugin = p } end }
    package.loaded[PAGE] = { open = opens("its page"), openCopy = opens("its copy's") }
    local ok, err = pcall(function()
        for _idx, case in ipairs({ { "edit", "its page" }, { "duplicate", "its copy's" } }) do
            opened, told = nil, 0
            ActionHold.run(plugin, action, { id = case[1] }, { on_change = function() told = told + 1 end })
            TestRunner:assertEqual(opened and opened.what, case[2])
            TestRunner:assertTrue(opened.whole, "for this action")
            opened.closed(false)
            TestRunner:assertEqual(told, 0, "closed with nothing changed")
            opened.closed(true)
            TestRunner:assertEqual(told, 1, "closed after a change")
        end
    end)
    package.loaded[MANAGER], package.loaded[PAGE] = saved[1], saved[2]
    if not ok then error(err, 0) end
end)

TestRunner:test("the real action_service has every method the surface table names", function()
    local ActionService = require("koassistant.prompts.action_service")
    for surface, spec in pairs(ActionHold.SURFACES) do
        if spec.is_in then
            TestRunner:assertEqual(type(ActionService[spec.is_in]), "function", surface .. " is_in")
            TestRunner:assertEqual(type(ActionService[spec.toggle]), "function", surface .. " toggle")
        end
    end
    for _idx, name in ipairs({ "isInInput", "toggleInputAction", "isInGeneralMenu", "toggleGeneralMenuAction" }) do
        TestRunner:assertEqual(type(ActionService[name]), "function", name)
    end
end)

return TestRunner:summary()
