-- KOReader's own Translate taken over (B785): Translate Settings, Take Over
-- KOReader's Translate.
--
-- KOReader's translator has three doors in a book: the highlight menu's
-- Translate button and the Long-press action "Translate" (both call
-- ReaderHighlight:translate), and Translate current page (its menu row and
-- its gesture, ReaderHighlight:onTranslateCurrentPage). With the switch on,
-- each runs the plugin's own Translate with Google for that one run, whatever
-- Translate With says; off, and for a selection with no text, they are
-- KOReader's own functions, untouched.
--
-- main.lua's wrappers, cut from the source, run on a stand-in reader whose
-- two functions note that they ran.
--
-- Run: lua tests/unit/test_translate_takeover.lua  (or lua tests/run_tests.lua --unit)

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

print("")
print(string.rep("=", 50))
print("  KOReader's own Translate, taken over")
print(string.rep("=", 50))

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

-- What the cut functions reach outside themselves. The run itself
-- (Dialogs.executeDirectAction) is noted with what it was handed.
local runs = {}
local Dialogs = {
    extractSurroundingContext = function() return "" end,
    contextAfterLimit = function() return nil end,
    fetchSelectionContextWindow = function(_ui, text) return { around = text } end,
    -- (the action's own provider, else the one handed in: the rest of it is test_run_target.lua's)
    runTarget = function(action, config) return { provider = action.provider or config.provider } end,
    executeDirectAction = function(_ui, action, text, config, _plugin, opts)
        runs[#runs + 1] = { action = action, text = text, config = config, opts = opts }
    end,
}
local connected = { asked = 0 }
local opened = {}
local NetworkMgr = { runWhenConnected = function(_self, fn) connected.asked = connected.asked + 1; fn() end }
local configuration = { provider = "anthropic", features = {} }

local AskGPT = assert(load(table.concat({
    "local UIManager, InfoMessage, _, logger, Dialogs, NetworkMgr, configuration = ...",
    "local AskGPT = {}",
    -- (Select from Page: tests/unit/test_picture_menu.lua)
    "function AskGPT:onKOAssistantSelectFromPage(selected) self.opened[#self.opened + 1] = selected or 'no selection' end",
    cut("_saidNoText"),
    cut("runOnSelection"),
    cut("executeHighlightBypassAction"),
    cut("_translateAction"),
    cut("translateCurrentPage"),
    cut("_withPageAccess"),
    cut("syncTranslateTakeover"),
    cut("_takesOverTranslate"),
    cut("_takeOverTranslate"),
    cut("executeQuickAction"),
    "return AskGPT",
}, "\n"), "=main.lua (cut)"))(UIManager, InfoMessage, _, logger, Dialogs, NetworkMgr, configuration)

local TRANSLATE = { id = "translate", text = "Translate", translate_view = true }

-- A reader as the wrappers see it. KOReader's own two functions note their
-- calls; the plugin's Translate is the reader's edited one from the service.
local function reader(features, opts)
    opts = opts or {}
    local r = { native = {}, closed = 0 }
    local ui = { document = { file = "/books/a.epub" }, doc_settings = { readSetting = function() end } }
    ui.highlight = {
        ui = ui,
        selected_text = opts.selection or {
            text = "Morning came grey.", pos0 = "/body/p[1].0", pos1 = "/body/p[1].18",
            sboxes = { { x = 10, y = 20, w = 300, h = 30 } },
        },
        highlight_dialog = opts.menu and {} or nil,
        translate = function(_hl, index) r.native[#r.native + 1] = { what = "translate", index = index } end,
        onTranslateCurrentPage = function() r.native[#r.native + 1] = { what = "page" } end,
        onClose = function(hl)
            r.closed = r.closed + 1
            hl.highlight_dialog = nil
            hl.selected_text = nil
        end,
    }
    local plugin = setmetatable({
        ui = ui,
        settings = { readSetting = function(_self, key) if key == "features" then return features end end },
        action_service = opts.no_action and { getAction = function() return nil end }
            or { getAction = function(_self, context, id)
                return (context == "highlight" and id == "translate") and TRANSLATE or nil
            end },
        updateConfigFromSettings = function() end,
        _openBookDS = function() return nil end,
        _scrubContextFeatures = function(_self, f) f._run_variant = nil end,
        _checkRequirements = function() return false end,
    }, { __index = AskGPT })
    plugin:syncTranslateTakeover()
    r.ui, r.hl, r.plugin = ui, ui.highlight, plugin
    return r
end

local function fresh()
    runs = {}
    connected.asked = 0
    configuration.features = {}
end

TestRunner:test("off (the default): KOReader's Translate and Translate current page are KOReader's own", function()
    for _i, features in ipairs({ {}, { translate_takeover_koreader = false }, { translate_takeover_koreader = "yes" } }) do
        fresh()
        local r = reader(features, { menu = true })
        r.hl:translate(3)
        r.hl:onTranslateCurrentPage()
        TestRunner:assertEqual(#r.native, 2, "both of KOReader's functions ran")
        TestRunner:assertEqual(r.native[1].what, "translate")
        TestRunner:assertEqual(r.native[1].index, 3, "with what KOReader handed them")
        TestRunner:assertEqual(r.native[2].what, "page")
        TestRunner:assertEqual(#runs, 0, "the plugin ran nothing")
        TestRunner:assertEqual(r.closed, 0, "and closed nothing: the selection is KOReader's")
    end
end)

TestRunner:test("on: the highlight menu's Translate runs the plugin's Translate with Google on that selection", function()
    fresh()
    local r = reader({ translate_takeover_koreader = true, translate_engine = "ai" }, { menu = true })
    local selection = r.hl.selected_text
    r.hl:translate(nil)
    TestRunner:assertEqual(#r.native, 0, "KOReader's translator window is not opened")
    TestRunner:assertEqual(#runs, 1, "one run")
    local run = runs[1]
    TestRunner:assertEqual(run.action, TRANSLATE, "the reader's own Translate, from the action service")
    TestRunner:assertEqual(run.text, "Morning came grey.", "the selection as selected")
    TestRunner:assertEqual(run.opts.run_variant.engine, "machine", "Google for this one run, whatever Translate With says")
    TestRunner:assertEqual(run.opts.run_variant.provider, nil, "no model picked along with it")
    -- everything that needs the selection was read while it was alive
    local data = run.config.features.selection_data
    TestRunner:assertEqual(data.pos0, selection.pos0)
    TestRunner:assertEqual(data.pos1, selection.pos1)
    TestRunner:assertEqual(data.sboxes, selection.sboxes, "the selection's place, for the popup and Save to Note")
    TestRunner:assertEqual(run.config.features._selection_context_window.around, "Morning came grey.")
    TestRunner:assertEqual(r.closed, 1, "the menu and the selection are closed, as after Translate (KOA)")
    TestRunner:assertEqual(r.hl.selected_text, nil)
    TestRunner:assertEqual(connected.asked, 1, "sent once the network is there")
end)

TestRunner:test("on: KOReader's Long-press action Translate (no menu) is taken the same way, a highlight's index too", function()
    fresh()
    local r = reader({ translate_takeover_koreader = true })
    r.hl:translate()
    TestRunner:assertEqual(#r.native, 0)
    TestRunner:assertEqual(#runs, 1)
    TestRunner:assertEqual(runs[1].opts.run_variant.engine, "machine")
    TestRunner:assertEqual(r.closed, 1, "the selection is cleared: a tap on the page then runs nothing")
    fresh()
    r = reader({ translate_takeover_koreader = true }, { menu = true })
    r.hl:translate(7)
    TestRunner:assertEqual(#r.native, 0, "the menu of a saved highlight")
    TestRunner:assertEqual(#runs, 1)
end)

TestRunner:test("on: a selection with no text (a scanned page) and a missing Translate stay KOReader's", function()
    fresh()
    local r = reader({ translate_takeover_koreader = true }, { selection = { text = "", pos0 = "a", pos1 = "b" } })
    r.hl:translate()
    TestRunner:assertEqual(#r.native, 1, "KOReader reads a scanned page's selection itself")
    TestRunner:assertEqual(#runs, 0)
    TestRunner:assertEqual(r.closed, 0, "nothing closed before KOReader's own function runs")
    fresh()
    r = reader({ translate_takeover_koreader = true }, { no_action = true })
    -- (the shipped table put back whatever happens: one Lua process runs the suite)
    local Actions = require("koassistant.prompts.actions")
    local saved = Actions.special
    Actions.special = nil
    local ok, err = pcall(function() r.hl:translate() end)
    Actions.special = saved
    if not ok then error(err, 0) end
    TestRunner:assertEqual(#r.native, 1, "no Translate action at all: KOReader's own")
    TestRunner:assertEqual(#runs, 0)
end)

TestRunner:test("the switch is read at each call: no restart", function()
    fresh()
    local features = {}
    local r = reader(features, { menu = true })
    r.hl:translate()
    TestRunner:assertEqual(#r.native, 1, "off")
    features.translate_takeover_koreader = true
    r.hl.selected_text = { text = "Grey light.", pos0 = "a", pos1 = "b" }
    r.hl:translate()
    TestRunner:assertEqual(#r.native, 1, "on: not KOReader's again")
    TestRunner:assertEqual(#runs, 1)
    features.translate_takeover_koreader = false
    r.hl.selected_text = { text = "Grey light.", pos0 = "a", pos1 = "b" }
    r.hl:translate()
    TestRunner:assertEqual(#r.native, 2, "off again")
    -- installing twice wraps once
    local wrapped = r.hl.translate
    r.plugin:syncTranslateTakeover()
    TestRunner:assertEqual(r.hl.translate, wrapped)
end)

-- Translate current page: the plugin's Translate Page, with Google, and the
-- question before a page goes out names Google (the page is the text around
-- what you tap, asked for whoever translates it).
TestRunner:test("on: Translate current page is the plugin's Translate Page with Google, and its question names Google", function()
    local CE_NAME, DA_NAME = "koassistant.request.context_extractor", "koassistant.ui.data_access"
    local saved_ce, saved_da = package.loaded[CE_NAME], package.loaded[DA_NAME]
    local asked = {}
    package.loaded[CE_NAME] = { new = function()
        return { getVisiblePageText = function() return { text = "The page's first line.\nIts second." } end }
    end }
    package.loaded[DA_NAME] = { withAccess = function(_plugin, _action, opts, run)
        asked[#asked + 1] = opts
        run({})
    end }
    local ok, err = pcall(function()
        fresh()
        configuration.features = { translate_engine = "ai" }
        local r = reader({ translate_takeover_koreader = true, translate_engine = "ai" })
        r.hl:onTranslateCurrentPage()
        TestRunner:assertEqual(#r.native, 0, "KOReader's page translation is not run")
        TestRunner:assertEqual(#runs, 1)
        TestRunner:assertEqual(runs[1].text, "The page's first line.\nIts second.")
        TestRunner:assertEqual(runs[1].opts.run_variant.engine, "machine")
        TestRunner:assertEqual(runs[1].config.features.is_full_page_translate, true, "the translate window's page mode")
        TestRunner:assertEqual(runs[1].config.features._run_variant.engine, "machine")
        TestRunner:assertEqual(configuration.features._run_variant, nil, "nothing left on the shared configuration")
        TestRunner:assertEqual(#asked, 1, "one question")
        TestRunner:assertEqual(asked[1].provider, require("koassistant.request.machine_translate").PROVIDER)
        TestRunner:assertEqual(asked[1].provider_name, "Google Translate", "Google is named, though Translate With says AI model")
        TestRunner:assertEqual(asked[1].kinds[1], "nearby_text")
        -- the plugin's own Translate Page keeps following the dial
        fresh()
        configuration.features = { translate_engine = "ai" }
        asked = {}
        r.plugin:translateCurrentPage()
        TestRunner:assertEqual(#runs, 1)
        TestRunner:assertEqual(runs[1].opts, nil, "no run option")
        TestRunner:assertEqual(runs[1].config.features._run_variant, nil)
        TestRunner:assertEqual(asked[1].provider, "anthropic", "the AI provider is asked for")
        -- off: KOReader's own
        fresh()
        r = reader({})
        r.hl:onTranslateCurrentPage()
        TestRunner:assertEqual(#r.native, 1)
        TestRunner:assertEqual(#runs, 0)
    end)
    package.loaded[CE_NAME], package.loaded[DA_NAME] = saved_ce, saved_da
    if not ok then error(err, 0) end
end)

-- A selection on a scanned page or across a figure holds boxes and no text
-- (B990): an action run on it asked the model about an empty passage.
local function shownBy(fn)
    local CB = "ui/widget/confirmbox"
    local saved, saved_box, shown = UIManager.show, package.loaded[CB], {}
    UIManager.show = function(_self, w) shown[#shown + 1] = w end
    package.loaded[CB] = { new = function(_class, o) return o end }
    AskGPT.opened = opened
    for i = #opened, 1, -1 do opened[i] = nil end
    local ok, err = pcall(fn)
    UIManager.show, package.loaded[CB] = saved, saved_box
    if not ok then error(err, 0) end
    return shown
end

TestRunner:test("a selection with no text runs nothing and says so, from the menu and from the bypass", function()
    local EXPLAIN = { id = "explain", text = "Explain" }
    for _i, text in ipairs({ "", "  \n " }) do
        fresh()
        local r = reader({}, { menu = true, selection = { text = text, sboxes = { { x = 1, y = 2, w = 3, h = 4 } } } })
        local shown = shownBy(function() r.plugin:runOnSelection(EXPLAIN, r.hl) end)
        TestRunner:assertEqual(#runs, 0, "nothing is run")
        TestRunner:assertEqual(connected.asked, 0, "nor is a connection asked for")
        TestRunner:assertEqual(#shown, 1, "one message")
        TestRunner:assertTrue(shown[1].text:find("no text in this selection", 1, true) ~= nil)
        TestRunner:assertEqual(shown[1].timeout, nil, "it stays until a tap")
        TestRunner:assertEqual(r.closed, 1, "the menu and the selection are closed")
        -- its button: a picture of what was selected (B085)
        TestRunner:assertEqual(shown[1].ok_text, "Select from Page")
        TestRunner:assertEqual(#opened, 0, "nothing opens by itself")
        shown[1].ok_callback()
        TestRunner:assertEqual(#opened, 1)
        TestRunner:assertEqual(opened[1].sboxes[1].w, 3, "the tool gets the selection, for the frame it starts with")

        r = reader({}, { selection = { text = text, sboxes = { { x = 5, y = 6, w = 7, h = 8 } } } })
        shown = shownBy(function() r.plugin:executeHighlightBypassAction(EXPLAIN, text, r.hl) end)
        TestRunner:assertEqual(#runs, 0)
        TestRunner:assertEqual(#shown, 1)
        shown[1].ok_callback()
        TestRunner:assertEqual(opened[1].sboxes[1].w, 7, "from the bypass too")
    end
    fresh()
    local r = reader({}, { menu = true })
    local shown = shownBy(function() r.plugin:runOnSelection(EXPLAIN, r.hl) end)
    TestRunner:assertEqual(#runs, 1, "a selection with text runs as before")
    TestRunner:assertEqual(#shown, 0)
end)

TestRunner:test("Translate Page on a page with no text says so and asks nothing", function()
    local CE_NAME = "koassistant.request.context_extractor"
    local saved_ce = package.loaded[CE_NAME]
    package.loaded[CE_NAME] = { new = function()
        return { getVisiblePageText = function() return { text = "" } end }
    end }
    local ok, err = pcall(function()
        fresh()
        local r = reader({})
        local shown = shownBy(function() r.plugin:translateCurrentPage() end)
        TestRunner:assertEqual(#runs, 0)
        TestRunner:assertEqual(#shown, 1)
        TestRunner:assertTrue(shown[1].text:find("no text on this page", 1, true) ~= nil)
        TestRunner:assertEqual(shown[1].timeout, nil)
        shown[1].ok_callback()
        TestRunner:assertEqual(opened[1], "no selection", "the whole page is there to pick from")
    end)
    package.loaded[CE_NAME] = saved_ce
    if not ok then error(err, 0) end
end)

TestRunner:test("the two buttons of the highlight menu that take the selection themselves ask first too", function()
    for _i, id in ipairs({ "koassistant_dialog", "koassistant_add_notebook" }) do
        local s = assert(main_src:find('addToHighlightDialog("' .. id .. '"', 1, true))
        local e = assert(main_src:find("\n    end)\n", s, true))
        TestRunner:assertTrue(main_src:sub(s, e):find("self:_saidNoText(selected_text, nil, ", 1, true) ~= nil, id)
    end
end)

-- The wiring a cut cannot show
TestRunner:test("the wrappers are installed at the plugin's start and at reader-ready; the row is in Translate Settings", function()
    local _s, installs = main_src:gsub("self:syncTranslateTakeover%(%)", "")
    TestRunner:assertEqual(installs, 2, "installed where the other wrappers of the highlight module are")
    -- the highlight menu's buttons and the take-over share the one capture
    local slots = cut("registerHighlightMenuActions")
    TestRunner:assertTrue(slots:find("self:runOnSelection(action, reader_highlight_instance, variant, cur_features)", 1, true) ~= nil,
        "a button of the highlight menu runs through runOnSelection")
    TestRunner:assertTrue(slots:find("fetchSelectionContextWindow", 1, true) == nil, "and captures nothing by itself")
    local SettingsSchema = require("koassistant.ui.settings_schema")
    local row
    for _i, item in ipairs(SettingsSchema.items) do
        if item.id == "translate_settings" then
            for _j, sub in ipairs(item.items) do
                if sub.id == "translate_takeover_koreader" then row = sub end
            end
        end
    end
    TestRunner:assertTrue(row ~= nil, "Translate Settings has the row")
    TestRunner:assertEqual(row.type, "toggle")
    TestRunner:assertEqual(row.path, "features.translate_takeover_koreader")
    TestRunner:assertEqual(row.default, false, "off unless the reader turns it on")
    TestRunner:assertEqual(row.quick, 2, "on the Translate tile's panel too, with its switches")
    TestRunner:assertTrue(row.help_text:find("Google Translate", 1, true) ~= nil, "the help text says who translates")
    TestRunner:assertTrue(row.help_text:find("\u{2014}", 1, true) == nil, "no em dash")
end)

return TestRunner:summary()
