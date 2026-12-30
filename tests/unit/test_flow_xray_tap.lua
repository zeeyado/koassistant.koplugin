-- Flow test (docs/test_automation_plan.md, layer 1): what a tap on X-Ray opens
-- (B1048; Settings, X-Ray, X-Ray Button Opens). As shipped a tap opens the X-Ray
-- the book has, and the popup stays: for a book with none, for one kept as plain
-- text, for a run option from the long press, and behind the long press's own row.
-- Set to the popup, a tap has that, with View first. The long press leads to the
-- X-Ray's settings either way.
--
-- main.lua's own functions, cut from the source and run on a stand-in plugin
-- with the dialogs recorded (tests/lib/ui_recorder.lua).
--
-- Run: lua tests/unit/test_flow_xray_tap.lua  (or lua tests/run_tests.lua --unit)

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

print("")
print(string.rep("=", 50))
print("  Flow Tests: a tap on X-Ray")
print(string.rep("=", 50))

-- (what this file loads first goes again at its end: it was loaded beside the
-- stand-ins below)
local loaded_before = {}
for name in pairs(package.loaded) do loaded_before[name] = true end
if not package.loaded["docsettings"] then
    package.loaded["docsettings"] = {
        getSidecarDir = function() return "/tmp" end,
        isHashLocationEnabled = function() return false end,
    }
end
local ui = Recorder.install()
local UIManager = require("ui/uimanager")
local ActionCache = require("koassistant.artifacts.action_cache")

local main_src
do
    local f = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    main_src = f:read("*a")
    f:close()
end
-- A method of the plugin, from its first line to the "end" at the margin;
-- "" when a tree does not have it (this file then fails test by test)
local function cut(name)
    local s = main_src:find("\nfunction AskGPT:" .. name .. "(", 1, true)
    if not s then return "" end
    return main_src:sub(s + 1, assert(main_src:find("\nend\n", s, true)) + 4)
end
local AskGPT = assert(load(table.concat({
    "local UIManager, InfoMessage, Notification, T, _, formatRelativeTime = ...",
    "local AskGPT = {}",
    cut("_xrayTapOpens"), cut("showCacheActionPopup"), cut("_showXrayScopePopup"), cut("viewCachedAction"),
    "return AskGPT",
}, "\n"), "=main.lua (cut)"))(UIManager, require("ui/widget/infomessage"), require("ui/widget/notification"),
    require("ffi/util").template, function(text) return text end, function() return "" end)

-- ---------------------------------------------------------------- the fixture
local FILE = "/books/mock.epub"
local ACTION = { id = "xray", text = "X-Ray", cache_as_xray = true, about = "Who is who.",
    use_response_caching = true, settings = require("koassistant.prompts.actions").getById("xray").settings }
local entry
local kept = {}
for name, fn in pairs({
    get = function(file, id) return file == FILE and id == "xray" and entry or nil end,
    getXrayCache = function(file) return file == FILE and entry or nil end,
    getXrayLadder = function() return {} end,
    getXrayCheckpoints = function() return {} end,
    getXrayLadderCount = function() return 0 end,
    getXrayCheckpointCount = function() return 0 end,
    getSectionXrayCount = function() return 0 end,
    findMatchingSections = function() return {} end,
}) do
    kept[name] = ActionCache[name]
    ActionCache[name] = fn
end
local BookSettings = require("koassistant.books.book_settings")
local kept_auto = BookSettings.resolveXrayAuto
BookSettings.resolveXrayAuto = function() return false end
-- (the Link and merge group reads the X-Ray through its browser: not this file's)
local XrayRows = require("koassistant.xray.xray_rows")
local kept_merge = XrayRows.linkMergeRows
XrayRows.linkMergeRows = function() return {} end
local ContextExtractor = require("koassistant.request.context_extractor")
local kept_new = ContextExtractor.new
ContextExtractor.new = function()
    return { getReadingProgress = function() return { decimal = 0.4, formatted = "40%" } end }
end

local function plugin(features)
    local p = { opened = {}, live = {}, features = features or {} }
    p.settings = { readSetting = function(_self, key) return key == "features" and p.features or nil end }
    p.ui = { document = { file = FILE, info = { has_pages = true }, getPageCount = function() return 100 end },
        toc = { toc = { { title = "One" } } } }
    p.action_service = {}
    p.showCacheViewer = function(_self, info) p.opened[#p.opened + 1] = info end
    p._checkRequirements = function() return false end
    p._doorRefuses = function() return false end
    p._xrayPosture = function() return "track" end
    p._xrayAuthoringMode = function() return "extend", 0.3 end
    p._trackLiveWindow = function(_self, dialog, reopen) p.live = { dialog = dialog, reopen = reopen } end
    return setmetatable(p, { __index = AskGPT })
end
-- A tap on X-Ray as every door does it: showCacheActionPopup, with its opts
local function tap(p, opts)
    ui.stack = {}
    p:showCacheActionPopup(ACTION, "xray", function() end, opts)
    local top = ui:top()
    return top and tostring(top.title) or nil
end
local function xray(result, extra)
    local e = { result = result or '{"characters":[]}', progress_decimal = 0.3, version = 1 }
    for k, v in pairs(extra or {}) do e[k] = v end
    return e
end

-- ---------------------------------------------------------------- the tap
TestRunner:test("set to the popup, a tap opens that, View first", function()
    entry = xray()
    local p = plugin({ xray_button_opens = "popup" })
    local title = tap(p)
    TestRunner:assertTrue(title:find("^X%-Ray %(30%%%)") ~= nil, title)
    TestRunner:assertEqual(ui:texts()[1], "View X-Ray (30%)")
    TestRunner:assertEqual(#p.opened, 0)
end)

TestRunner:test("as shipped a tap opens the X-Ray itself, with the book it was tapped for", function()
    entry = xray()
    local picked = plugin({ xray_button_opens = "xray" })
    TestRunner:assertEqual(tap(picked), nil, "no popup, picked by hand")
    TestRunner:assertEqual(#picked.opened, 1)
    local p = plugin()
    TestRunner:assertEqual(tap(p), nil, "no popup")
    TestRunner:assertEqual(#p.opened, 1)
    TestRunner:assertEqual(p.opened[1].key, "_xray_cache")
    TestRunner:assertEqual(p.opened[1].data, entry)
    -- (the input window names its own book)
    tap(p, { file = FILE, book_title = "The Mock", book_author = "A. Mock" })
    TestRunner:assertEqual(p.opened[2].file, FILE)
    TestRunner:assertEqual(p.opened[2].book_title, "The Mock")
    -- an X-Ray in a code fence is one too, and so is an imported story guide
    entry = xray("```json\n{\"characters\":[]}\n```")
    TestRunner:assertEqual(tap(p), nil)
    entry = xray("(no JSON)", { producer = ActionCache.STORY_GUIDE })
    TestRunner:assertEqual(tap(p), nil)
    TestRunner:assertEqual(#p.opened, 4)
end)

TestRunner:test("the popup stays where there is no X-Ray to open", function()
    local p = plugin({ xray_button_opens = "xray" })
    entry = nil
    TestRunner:assertEqual(tap(p), "X-Ray")
    TestRunner:assertEqual(ui:texts()[1], "Build X-Ray…")
    -- one kept as plain text opens in a window with no menu to rebuild it from
    entry = xray("Tamsin Vael is the orchard's keeper.")
    TestRunner:assertTrue(tap(p) ~= nil)
    TestRunner:assertEqual(ui:texts()[1], "View X-Ray (30%)")
    TestRunner:assertEqual(#p.opened, 0)
end)

TestRunner:test("a run option goes through the popup, and whoever asks for the popup gets it", function()
    entry = xray()
    local p = plugin({ xray_button_opens = "xray" })
    TestRunner:assertTrue(tap(p, { run_variant = { provider = "openai", model = "m" } }) ~= nil,
        "what the option is for starts there")
    TestRunner:assertTrue(tap(p, { popup = true }) ~= nil)
    TestRunner:assertEqual(#p.opened, 0)
    -- drawn again while it is open (a build that moves on) it is the popup again
    local first = ui:top()
    TestRunner:assertEqual(p.live.dialog, first)
    ui.stack = {}
    p.live.reopen()
    TestRunner:assertTrue(ui:top() ~= nil and ui:top() ~= first)
    TestRunner:assertEqual(ui:texts()[1], "View X-Ray (30%)")
    TestRunner:assertEqual(#p.opened, 0, "never the X-Ray in its place")
end)

TestRunner:test("the popup's View opens the X-Ray in both settings", function()
    entry = xray()
    for _idx, opens in ipairs({ "popup", "xray" }) do
        local p = plugin({ xray_button_opens = opens })
        tap(p, { popup = true })
        ui:tap("View X-Ray (30%)")
        TestRunner:assertEqual(#p.opened, 1)
        TestRunner:assertEqual(ui:top(), nil, "the popup is gone")
    end
end)

-- ------------------------------------------------------------ the long press
-- (loaded afresh: one that an earlier file of the suite loaded holds that file's dialogs)
local HOLD = "koassistant.ui.action_hold"
local kept_hold = package.loaded[HOLD]
package.loaded[HOLD] = nil
local ActionHold = require(HOLD)
local RunOptions = require("koassistant.request.run_options")
local kept_state, kept_list = RunOptions.stateFor, RunOptions.list
RunOptions.stateFor = function() return { base = {}, engine = {}, standing = {}, web = {}, domain = {} } end
RunOptions.list = function() return {} end

local ROW = "Open the X-Ray popup…"
local function hold(p, action, opts)
    ui.stack = {}
    p.action_service = { settings = p.settings, getAction = function() return ACTION end }
    -- (the action's tile on a panel)
    opts.surface, opts.ctx = "panel", { panel = "quick_actions", tile = "action:" .. action.id }
    opts.move = function() end
    ActionHold.show(p, action, opts)
    return ui:top()
end

TestRunner:test("where a tap opens the X-Ray, the long press has the popup, above what changes the action", function()
    entry = xray()
    local ran = {}
    local function run(variant, label, popup) ran[#ran + 1] = { variant = variant, label = label, popup = popup } end
    local p = plugin({ xray_button_opens = "xray" })
    local menu = hold(p, ACTION, { run = run })
    TestRunner:assertTrue(ui:has(ROW, menu), table.concat(ui:texts(menu), " | "))
    local at, line
    for i, row in ipairs(menu.buttons) do
        if row[1] and row[1].text == ROW then at = i end
        if #row == 0 then line = line or i end
    end
    TestRunner:assertTrue(at ~= nil and line ~= nil and at < line, "what runs now stands above the double line")
    ui:tap(ROW, menu)
    TestRunner:assertEqual(ui:top(), nil)
    TestRunner:assertEqual(#ran, 1)
    TestRunner:assertEqual(ran[1].popup, true)
    TestRunner:assertEqual(ran[1].variant, nil, "it is no run option: nothing it starts runs any other way")
end)

TestRunner:test("no such row where a tap has the popup already, nor on another action or a surface that runs nothing", function()
    local function run() end
    entry = xray()
    TestRunner:assertTrue(not ui:has(ROW, hold(plugin({ xray_button_opens = "popup" }), ACTION, { run = run })))
    local p = plugin({ xray_button_opens = "xray" })
    TestRunner:assertTrue(not ui:has(ROW, hold(p, ACTION, {})))
    TestRunner:assertTrue(not ui:has(ROW, hold(p, { id = "recap", text = "Recap" }, { run = run })))
    entry = nil
    TestRunner:assertTrue(not ui:has(ROW, hold(p, ACTION, { run = run })),
        "a book with no X-Ray: a tap opens the popup")
end)

TestRunner:test("the long press leads to the X-Ray's settings, and they come back to it", function()
    entry = xray()
    for _idx, features in ipairs({ {}, { xray_button_opens = "popup" } }) do
        local p = plugin(features)
        local asked
        p.showFeaturePanel = function(_self, screen, opts) asked = { screen = screen, opts = opts } end
        local menu = hold(p, ACTION, { run = function() end })
        TestRunner:assertTrue(ui:has("X-Ray Settings…", menu), table.concat(ui:texts(menu), " | "))
        local at, line
        for i, row in ipairs(menu.buttons) do
            if row[1] and row[1].text == "X-Ray Settings…" then at = i end
            if #row == 0 then line = line or i end
        end
        TestRunner:assertTrue(not line or line < at, "it changes how things are: below the double line")
        ui:tap("X-Ray Settings…", menu)
        TestRunner:assertEqual(asked and asked.screen, "xray_settings_menu")
        TestRunner:assertEqual(ui:top(), nil, "the menu makes room")
        asked.opts.on_close()
        TestRunner:assertTrue(ui:has("X-Ray Settings…", ui:top()), "closing them: the long press again")
    end
    -- no other action's
    local p = plugin()
    p.showFeaturePanel = function() end
    TestRunner:assertTrue(not ui:has("X-Ray Settings…", hold(p, { id = "recap", text = "Recap" }, {})))
end)

-- ---------------------------------------------------------------- the doors
TestRunner:test("the two surfaces that run X-Ray hand the long press's popup on (source guard)", function()
    local f = assert(io.open(PLUGIN_DIR .. "/koassistant/ui/dialogs.lua", "r"))
    local dialogs = f:read("*a")
    f:close()
    local _s, runs = dialogs:gsub("run = available and function%(variant, label, popup%)", "")
    TestRunner:assertEqual(runs, 2, "the input window's buttons")
    TestRunner:assertTrue(dialogs:find("from_window = from_window, popup = popup }", 1, true) ~= nil)
    local t = assert(io.open(PLUGIN_DIR .. "/koassistant/ui/panel_tiles.lua", "r"))
    local tiles = t:read("*a")
    t:close()
    TestRunner:assertTrue(tiles:find("plugin:executeBookLevelAction(action.id, variant, label, popup)", 1, true) ~= nil,
        "an action's tile on a panel")
    TestRunner:assertTrue(main_src:find("popup and { popup = true, run_variant = run_variant } or rv_opts)", 1, true) ~= nil)
end)

-- ---------------------------------------------------------------- put back
RunOptions.stateFor, RunOptions.list = kept_state, kept_list
package.loaded[HOLD] = kept_hold
for name, fn in pairs(kept) do ActionCache[name] = fn end
BookSettings.resolveXrayAuto = kept_auto
XrayRows.linkMergeRows = kept_merge
ContextExtractor.new = kept_new
ui:restore()
for name in pairs(package.loaded) do
    if not loaded_before[name] and (name:find("^koassistant%.") or name == "docsettings") then package.loaded[name] = nil end
end

TestRunner:summary()
return TestRunner.failed == 0
