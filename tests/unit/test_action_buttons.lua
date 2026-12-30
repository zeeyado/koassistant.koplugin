--[[
KOReader's highlight menu with KOAssistant's buttons in it: main.lua's
registerHighlightMenuActions and what the buttons do (cut from the source), on
koassistant/ui/action_buttons.lua and the real list, in a stand-in of KOReader's
highlight module that builds its menu as KOReader does.

- one list holds every button: the actions, the model's and Quick Answer's,
  Select from Page Image, Add to Notebook, Chat/Action (B1037)
- Show Actions off leaves the two that are no quick actions
- the settings are read once per menu; the model's and Quick Answer's buttons keep
  the menu open and every button then says what a tap does now
- a long press opens the window every button has, and the menu comes back as it is
  by then, on the same selection
- Chat/Action and Add to Notebook take what they need while the selection lives,
  and say so when it holds no text

Run: lua tests/unit/test_action_buttons.lua  (or lua tests/run_tests.lua --unit)
]]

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

-- One Lua process runs every test file: this one loads its own copies of the
-- plugin's modules and puts the earlier ones back at its end
local loaded_before = {}
for name, mod in pairs(package.loaded) do
    if name:match("^koassistant%.") then loaded_before[name] = mod end
end
for name in pairs(loaded_before) do package.loaded[name] = nil end
-- (Look up in X-Ray asks whether the book has one: here it has none)
package.loaded["koassistant.artifacts.action_cache"] = { hasAnyXray = function() return false end }

local rec = require("ui_recorder").install()
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  The highlight menu's buttons")
print(string.rep("=", 50))

local ActionService = require("koassistant.prompts.action_service")
local Actions = require("koassistant.prompts.actions")
local Constants = require("koassistant.core.constants")
local BookSettings = require("koassistant.books.book_settings")
local ModelSwitch = require("koassistant.ui.model_switch")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local _ = require("koassistant.core.gettext")
local logger = require("koassistant.core.logger")

local function source(rel)
    local handle = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local text = handle:read("*a")
    handle:close()
    return text
end
local main_src = source("main.lua")
local function cut(name)
    local s = main_src:find("\nfunction AskGPT:" .. name .. "(", 1, true)
    assert(s, "main.lua has no AskGPT:" .. name)
    local e = assert(main_src:find("\nend\n", s, true))
    return main_src:sub(s + 1, e + 4)
end

-- What the cut functions reach outside themselves
local ran, chats = {}, {}
local Dialogs = { fetchSelectionContextWindow = function(ui, text)
    return { around = text, alive = ui.highlight.selected_text ~= nil }
end }
local configuration = { features = {} }
local AskGPT = assert(load(table.concat({
    "local Device, UIManager, InfoMessage, _, logger, Dialogs, Constants, ActionService, configuration, showChatGPTDialog, ran = ...",
    "local AskGPT = {}",
    cut("registerHighlightMenuActions"),
    cut("chatAboutSelection"),
    cut("_chatAboutPageText"),
    cut("executeHighlightBypassAction"),
    cut("addSelectionToNotebook"),
    cut("_saidNoText"),
    -- (what a run on the selection does: test_translate_takeover.lua; the page: test_picture_menu.lua)
    "function AskGPT:runOnSelection(action, hl, variant) ran[#ran + 1] = { action.id, hl.selected_text.text, variant } end",
    "function AskGPT:onKOAssistantSelectFromPage(selected) ran[#ran + 1] = { 'page', selected and selected.text } end",
    "function AskGPT:ensureInitialized() end",
    "function AskGPT:updateConfigFromSettings() end",
    "function AskGPT:_scrubContextFeatures(f) f.stale = nil end",
    "function AskGPT:_openBookDS() return nil end",
    "return AskGPT",
}, "\n"), "=main.lua (cut)"))({ hasClipboard = function() return true end }, UIManager, InfoMessage, _, logger,
    Dialogs, Constants, ActionService, configuration,
    function(_ui, text, config) chats[#chats + 1] = { text, config.features.selection_data, config.features._selection_context_window, config.features.stale } end,
    ran)

-- A reader with a selection, and KOReader's highlight menu on it
local function reader(data, opts)
    opts = opts or {}
    data = data or {}
    data.features = require("plain_words")(data.features)
    local service = ActionService:new({
        readSetting = function(_s, key) return data[key] end,
        saveSetting = function(_s, key, value) data[key] = value end,
        flush = function() end,
    })
    service.Actions = Actions
    local ui = { document = { file = "/books/a.epub" }, doc_props = { display_title = "A Book" } }
    local hl = { ui = ui, factories = {}, closed = 0 }
    ui.highlight = hl
    function hl:addToHighlightDialog(id, factory) self.factories[id] = factory end
    function hl:onClose()
        self.closed = self.closed + 1
        self.selected_text, self.highlight_dialog = nil, nil
    end
    local plugin = setmetatable({
        ui = ui, action_service = service, model = "m-1",
        settings = service.settings,
        getCurrentModel = function(p) return p.model end,
        switchModel = function() end,
    }, { __index = AskGPT })
    plugin:registerHighlightMenuActions()
    local r = { data = data, service = service, plugin = plugin, hl = hl, reads = 0 }
    -- as KOReader's own builds it: every factory in the order of its id, a button
    -- that hides itself left out
    function hl:onShowHighlightMenu(index)
        if not self.selected_text then return end
        local ids = {}
        for id in pairs(hl.factories) do ids[#ids + 1] = id end
        table.sort(ids)
        local buttons, by_id = {}, {}
        for _i, id in ipairs(ids) do
            local button = hl.factories[id](hl, index)
            if not button.show_in_highlight_dialog_func or button.show_in_highlight_dialog_func() then
                buttons[#buttons + 1] = button
                button.setText = function(b, text) b.text = text end
                if button.id then by_id[button.id] = button end
            end
        end
        hl.highlight_dialog = { getButtonById = function(_d, id) return by_id[id] end }
        r.buttons, r.index, r.shown = buttons, index, (r.shown or 0) + 1
    end
    -- @param index number|nil the highlight the menu is opened on, nil for a selection
    function r.open(selection, index)
        hl.selected_text = selection or { text = "Morning came grey.", pos0 = "p0", pos1 = "p1", sboxes = { {} } }
        hl:onShowHighlightMenu(index)
        return r.texts()
    end
    function r.texts()
        local out = {}
        for i, button in ipairs(r.buttons) do out[i] = button.text end
        return table.concat(out, " | ")
    end
    function r.button(name)
        for _i, button in ipairs(r.buttons) do
            if button.text == name then return button end
        end
        error("no button " .. name .. " in " .. r.texts(), 2)
    end
    return r
end

-- (what the marks say is test_action_display_text.lua's: here only that they are asked for)
local asked_marks = 0
local tapIndicatorOpts = ActionService.tapIndicatorOpts
ActionService.tapIndicatorOpts = function(plugin, features)
    asked_marks = asked_marks + 1
    return features.enable_data_access_indicators and { quick_on = features.quick_answer_default == true, usable = {},
        model = plugin.model } or nil
end

local SHIPPED = "Model: m-1 | Translate (KOA) | Explain | Quick Explain | Simplify | Quick Define | Dictionary (KOA)"
    .. " | Summarize | Generate Image | Chat/Action"

TestRunner:test("as shipped: the model's button, the actions, Chat/Action; read once for the whole menu", function()
    local r = reader()
    asked_marks = 0
    -- (Look up in X-Ray is there for a book with an X-Ray alone)
    TestRunner:assertEqual(r.open(), SHIPPED)
    TestRunner:assertEqual(asked_marks, 1, "the marks are worked out once, not per button")
    r.open()
    TestRunner:assertEqual(asked_marks, 2, "and again for the next menu")
end)

TestRunner:test("the reader's own order: Chat/Action first, Add to Notebook in the middle", function()
    local r = reader({ highlight_menu_actions = { "selection_chat", "explain", "add_to_notebook", "translate" },
        _dismissed_highlight_menu_actions = { "model_switch", "quick_explain", "simplify", "summarize", "quick_define", "dictionary", "xray_lookup", "image_gen" } })
    TestRunner:assertEqual(r.open(), "Chat/Action | Explain | Add to Notebook | Translate (KOA)")
    r.service:toggleHighlightMenuAction("selection_chat")
    TestRunner:assertEqual(r.open(), "Explain | Add to Notebook | Translate (KOA)", "taken out, the next menu has it no more")
    r.data.features.show_koa_suffix_in_highlight = true
    TestRunner:assertEqual(r.open(), "Explain (KOA) | Add to Notebook (KOA) | Translate (KOA)", "the mark on every button")
end)

TestRunner:test("Show Actions off leaves Chat/Action, and Add to Notebook where it is ticked", function()
    local r = reader({ features = { show_quick_actions_in_highlight = false } })
    TestRunner:assertEqual(r.open(), "Chat/Action")
    r.service:addToHighlightMenu("add_to_notebook")
    TestRunner:assertEqual(r.open(), "Add to Notebook | Chat/Action")
    r.service:toggleHighlightMenuAction("selection_chat")
    r.service:toggleHighlightMenuAction("add_to_notebook")
    TestRunner:assertEqual(r.open(), "", "none of ours is left")
    r.data.features.show_quick_actions_in_highlight = true
    TestRunner:assertEqual(r.open(), (SHIPPED:gsub(" | Chat/Action", "")), "the actions were in the list all along")
end)

TestRunner:test("a list of thirty-two is shown whole", function()
    local list, gone = {}, {}
    for i = 1, 31 do list[i] = "ui_" .. i end
    list[32] = "selection_chat"
    for id in ("model_switch translate explain quick_explain simplify summarize quick_define dictionary xray_lookup image_gen"):gmatch("%S+") do gone[#gone + 1] = id end
    local r = reader({ highlight_menu_actions = list, _dismissed_highlight_menu_actions = gone })
    local get = r.service.getAction
    r.service.getAction = function(s, context, id)
        if id:match("^ui_") then return { id = id, text = "Mine " .. id, enabled = true, context = "highlight" } end
        return get(s, context, id)
    end
    r.open()
    TestRunner:assertEqual(#r.buttons, 32)
    TestRunner:assertEqual(r.buttons[32].text, "Chat/Action")
end)

TestRunner:test("a tap on an action runs it on the selection; Select from Page Image takes its place along", function()
    local r = reader()
    r.service:addToHighlightMenu("page_select")
    r.open()
    r.button("Explain").callback()
    TestRunner:assertEqual(ran[#ran][1] .. "|" .. ran[#ran][2], "explain|Morning came grey.")
    r.button("Select from Page Image").callback()
    TestRunner:assertEqual(ran[#ran][1] .. "|" .. ran[#ran][2], "page|Morning came grey.")
    TestRunner:assertEqual(r.hl.closed, 1, "the menu and the selection are closed first")
end)

TestRunner:test("Chat/Action: the input window on the selection, which is read while it is there", function()
    local r = reader()
    r.open({ text = "Morning came grey.", pos0 = "p0", pos1 = "p1", sboxes = { "s" }, pboxes = { "p" }, ext = "e", drawer = "d", color = "c" })
    configuration.features = { stale = "of an earlier run" }
    r.button("Chat/Action").callback()
    local text, data, window, stale = (table.unpack or unpack)(chats[#chats], 1, 4)
    TestRunner:assertEqual(text, "Morning came grey.")
    TestRunner:assertEqual(table.concat({ data.text, data.pos0, data.pos1, data.sboxes[1], data.pboxes[1], data.ext, data.drawer, data.color }, "|"),
        "Morning came grey.|p0|p1|s|p|e|d|c", "for Save to Note")
    TestRunner:assertTrue(window.alive, "the text around it is read before the menu closes")
    TestRunner:assertEqual(stale, nil, "nothing of an earlier run goes along")
    TestRunner:assertEqual(r.hl.closed, 1)
end)

TestRunner:test("Chat/Action as the highlight bypass's action: the same window, with no menu before it", function()
    local r = reader()
    r.hl.selected_text = { text = "Morning came grey.", pos0 = "p0", pos1 = "p1" }
    local before = #chats
    r.plugin:executeHighlightBypassAction(Actions.getById("selection_chat"), "Morning came grey.", r.hl)
    TestRunner:assertEqual(#chats, before + 1)
    TestRunner:assertEqual(chats[#chats][1] .. "|" .. chats[#chats][2].pos0, "Morning came grey.|p0")
    TestRunner:assertTrue(chats[#chats][3].alive, "the text around it is read while it is selected")
    TestRunner:assertEqual(r.hl.closed, 1, "the selection comes off")
    -- (a scanned page: the message, no window)
    r.hl.selected_text = { text = "" }
    r.plugin:executeHighlightBypassAction(Actions.getById("selection_chat"), "", r.hl)
    TestRunner:assertEqual(#chats, before + 1)
    TestRunner:assertEqual(r.hl.closed, 2)
end)

TestRunner:test("Add to Notebook: the selection into this book's notebook, nothing sent", function()
    local saved = {}
    for name, stand in pairs({
        ["koassistant.ui.chatgptviewer"] = { appendSnippetToNotebook = function(path, text, info)
            saved[#saved + 1] = table.concat({ path, text, info.page_info, info.book_title }, "|")
        end },
        ["koassistant.chat.notebook"] = { getPageInfo = function() return "page 5" end },
    }) do package.loaded[name] = stand end
    local r = reader()
    r.service:addToHighlightMenu("add_to_notebook")
    r.open()
    local before = #ran + #chats
    r.button("Add to Notebook").callback()
    package.loaded["koassistant.ui.chatgptviewer"], package.loaded["koassistant.chat.notebook"] = nil, nil
    TestRunner:assertEqual(saved[1], "/books/a.epub|Morning came grey.|page 5|A Book")
    TestRunner:assertEqual(#saved .. " " .. (#ran + #chats - before) .. " " .. r.hl.closed, "1 0 1")
end)

TestRunner:test("on a selection that holds no text both say so and do nothing", function()
    for _i, name in ipairs({ "Chat/Action", "Add to Notebook" }) do
        local r = reader()
        r.service:addToHighlightMenu("add_to_notebook")
        r.open({ text = " ", sboxes = { {} } })
        local before, shown = #chats, #rec.shown
        r.button(name).callback()
        TestRunner:assertEqual(#chats - before, 0, name)
        TestRunner:assertEqual(#rec.shown - shown, 1, name)
        TestRunner:assertTrue(rec:top().text:find("There is no text in this selection", 1, true) ~= nil, name)
        TestRunner:assertEqual(r.hl.closed, 1, name .. ": the menu is closed")
    end
end)

TestRunner:test("a model picked in the menu: it stays open, and every button says what a tap does now", function()
    local r = reader({ features = { enable_data_access_indicators = true } })
    local texts = ActionService.getActionDisplayText
    ActionService.getActionDisplayText = function(action, _features, marks) return action.text .. " " .. tostring(marks and marks.model) end
    local show, changed = ModelSwitch.show, nil
    ModelSwitch.show = function(_plugin, on_switched) changed = on_switched end
    local ok, err = pcall(function()
        TestRunner:assertTrue(r.open():find("Model: m-1 | Translate m-1 (KOA) | Explain m-1 |", 1, true) == 1, r.texts())
        r.button("Model: m-1").callback()
        r.plugin.model = "m-2"
        changed()
        TestRunner:assertTrue(r.texts():find("Model: m-2 | Translate m-2 (KOA) | Explain m-2 |", 1, true) == 1, r.texts())
        TestRunner:assertTrue(r.texts():find("| Chat/Action", 1, true) ~= nil, "a button with no marks keeps its words")
        TestRunner:assertEqual(r.hl.closed, 0)
    end)
    ActionService.getActionDisplayText, ModelSwitch.show = texts, show
    if not ok then error(err, 0) end
end)

TestRunner:test("on something picked from a page the menu shows and marks the model kept for those, and its button opens that one's list (B1100)", function()
    local r = reader({ features = { enable_data_access_indicators = true, picture_model = { provider = "openai", model = "small" } } })
    local texts, marks = ActionService.getActionDisplayText, ActionService.tapIndicatorOpts
    local judged = {}
    ActionService.tapIndicatorOpts = function(_plugin, _features, _path, _as_in_a_book, model)
        judged[#judged + 1] = model and model.provider .. "/" .. model.model or "the reader's"
        return { model = model and model.model or r.plugin.model }
    end
    ActionService.getActionDisplayText = function(action, _features, said) return action.text .. " " .. said.model end
    local show, for_pick, opened, changed = ModelSwitch.show, ModelSwitch.showForPick, {}, nil
    ModelSwitch.show = function() opened[#opened + 1] = "the reader's list" end
    ModelSwitch.showForPick = function(_plugin, done) opened[#opened + 1] = "the pick's list" changed = done end
    local ok, err = pcall(function()
        local ActionButtons = require("koassistant.ui.action_buttons")
        local list = { r.service:getAction("highlight", "model_switch"), r.service:getAction("highlight", "explain") }
        local by_id = {}
        local function menu(picked)
            local buttons = ActionButtons.new(r.plugin, list, { picked = picked, window = function()
                return { getButtonById = function(_w, id) return by_id[id] end }
            end })
            for i in ipairs(list) do
                by_id[ActionButtons.id(i)] = { text = buttons:text(list[i]), width = 100, setText = function(b, text) b.text = text end }
            end
            return buttons, function() return by_id[ActionButtons.id(1)].text .. " | " .. by_id[ActionButtons.id(2)].text end
        end
        local buttons, said = menu(true)
        TestRunner:assertEqual(said(), "Model: small | Explain small")
        buttons:switch(1).callback()
        TestRunner:assertEqual(opened[1], "the pick's list")
        r.data.features.picture_model = false
        changed()
        TestRunner:assertEqual(said(), "Model: m-1 | Explain m-1", "none of its own any more: the reader's")
        r.data.features.picture_model = { provider = "openai", model = "small" }
        buttons, said = menu(false)
        TestRunner:assertEqual(said(), "Model: m-1 | Explain m-1", "on selected words the reader's model, whatever is kept")
        buttons:switch(1).callback()
        TestRunner:assertEqual(opened[2], "the reader's list")
        TestRunner:assertEqual(table.concat(judged, " "), "openai/small the reader's the reader's")
    end)
    ActionService.getActionDisplayText, ActionService.tapIndicatorOpts = texts, marks
    ModelSwitch.show, ModelSwitch.showForPick = show, for_pick
    if not ok then error(err, 0) end
end)

TestRunner:test("Quick Answer turned on in the menu: it stays open, and every button says what a tap does now", function()
    local r = reader({ features = {} })
    r.service:addToHighlightMenu("quick_switch")
    local toggle, label = BookSettings.toggleQuickAnswer, BookSettings.quickAnswerLabel
    local PanelTiles = require("koassistant.ui.panel_tiles")
    local window, opened = PanelTiles.window, nil
    PanelTiles.window = function(_plugin, tile, o) opened = { tile = tile, o = o } end
    local its_own_to_change = true
    BookSettings.toggleQuickAnswer = function()
        if its_own_to_change then r.data.features.quick_answer_default = not r.data.features.quick_answer_default end
        return its_own_to_change
    end
    BookSettings.quickAnswerLabel = function(_ds, f) return "Quick Answer: " .. (f.quick_answer_default and "On" or "Off") end
    local ok, err = pcall(function()
        TestRunner:assertTrue(r.open():find("Model: m-1 | Quick Answer: Off |", 1, true) == 1, r.texts())
        r.button("Quick Answer: Off").callback()
        TestRunner:assertTrue(r.texts():find("Model: m-1 | Quick Answer: On |", 1, true) == 1, r.texts())
        TestRunner:assertEqual(r.shown, 1, "the same menu")
        TestRunner:assertTrue(opened == nil, "no window for it")
        -- the book has it from its group: the window of its long press, and the menu follows what is done there
        its_own_to_change = false
        r.button("Quick Answer: On").callback()
        TestRunner:assertEqual(opened.tile, "quick_answer")
        TestRunner:assertTrue(r.texts():find("| Quick Answer: On |", 1, true) ~= nil, "nothing is turned over: " .. r.texts())
        r.data.features.quick_answer_default = false
        opened.o.on_close()
        TestRunner:assertTrue(r.texts():find("| Quick Answer: Off |", 1, true) ~= nil, r.texts())
        r.data.features.quick_answer_default = true
        opened.o.back()
        TestRunner:assertTrue(r.texts():find("| Quick Answer: On |", 1, true) ~= nil, "from the page behind All Settings… too: " .. r.texts())
    end)
    PanelTiles.window = window
    BookSettings.toggleQuickAnswer, BookSettings.quickAnswerLabel = toggle, label
    if not ok then error(err, 0) end
end)

TestRunner:test("a long press: every button's window, with a way to run it where it is an action; the menu comes back as it is by then", function()
    local r = reader()
    r.service:addToHighlightMenu("page_select")
    r.service:addToHighlightMenu("quick_switch")
    r.open(nil, 7)
    local ActionHold = require("koassistant.ui.action_hold")
    local hold, held = ActionHold.show, nil
    ActionHold.show = function(plugin, action, opts) held = { plugin = plugin, id = action.id, opts = opts } end
    local function holdOn(name)
        held = nil
        r.button(name).hold_callback()
        TestRunner:assertEqual(held.plugin, r.plugin)
        TestRunner:assertEqual(held.opts.surface, "highlight", name)
        TestRunner:assertEqual(type(held.opts.on_change), "function", name)
        return held.id .. (held.opts.run and " runs" or "")
    end
    local ok, err = pcall(function()
        TestRunner:assertEqual(holdOn("Explain"), "explain runs")
        local before = #ran
        held.opts.run({ web = true })
        TestRunner:assertEqual(ran[before + 1][1] .. " " .. tostring(ran[before + 1][3].web), "explain true", "on the selection, once another way")
        TestRunner:assertEqual(holdOn("Select from Page Image"), "page_select")
        TestRunner:assertEqual(holdOn("Chat/Action"), "selection_chat")
        TestRunner:assertEqual(holdOn("Model: m-1"), "model_switch")
        TestRunner:assertEqual(holdOn("Quick Answer: Off"), "quick_switch")
        TestRunner:assertEqual(r.shown, 1, "a look changes nothing")
        -- something was changed there: the menu again, on the same selection. A wrapper of
        -- ours around KOReader's function could run the bypass's action instead: the
        -- function under it is asked
        r.service:toggleHighlightMenuAction("explain")
        r.hl._koassistant_original_onShowHighlightMenu = r.hl.onShowHighlightMenu
        r.hl.onShowHighlightMenu = function() error("the bypass's action would run") end
        holdOn("Quick Explain")
        held.opts.on_change()
        TestRunner:assertEqual(r.shown, 2)
        TestRunner:assertTrue(r.texts():find("| Explain |", 1, true) == nil, r.texts())
        TestRunner:assertEqual(r.index, 7, "on the highlight it was opened on")
        TestRunner:assertEqual(r.hl.closed, 0)
        TestRunner:assertEqual(r.hl.selected_text.text, "Morning came grey.")
    end)
    ActionHold.show = hold
    if not ok then error(err, 0) end
end)

ActionService.tapIndicatorOpts = tapIndicatorOpts
rec:restore()
for name in pairs(package.loaded) do
    if name:match("^koassistant%.") then package.loaded[name] = nil end
end
for name, mod in pairs(loaded_before) do package.loaded[name] = mod end

return TestRunner:summary()
