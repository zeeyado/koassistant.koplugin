-- A saved quiz can be deleted (B955). A quiz opens in a window of its own, which
-- had no menu and no Delete, and main.lua showed it before the function that
-- deletes a saved result was built: a whole book's quiz went only with "Delete
-- all" or a new quiz. A part's quiz had a long press in the Quiz popup's list
-- alone, whose Cancel left the list gone.
--
-- Run, not read: the window is the real one on stand-in widgets, both openers'
-- own lines and the lists are cut from the source, and the saved results are
-- real files in a scratch folder.
--
-- Run: lua tests/unit/test_quiz_delete.lua  (or lua tests/run_tests.lua --unit)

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

-- What this file loads beside its stand-ins goes again at its end
local loaded_before = {}
for name in pairs(package.loaded) do loaded_before[name] = true end
local replaced = {}
local function stand(name, value)
    replaced[#replaced + 1] = { name = name, was = package.loaded[name] }
    package.loaded[name] = value
end

local base = os.tmpname()
os.remove(base)
base = base .. "_quiz_delete"
os.execute("mkdir -p '" .. base .. "'")
local BOOK = base .. "/book.epub"

local orig_G_reader_settings = _G.G_reader_settings
local settings = {}
_G.G_reader_settings = {
    readSetting = function(_, key, default)
        if settings[key] == nil then return default end
        return settings[key]
    end,
    saveSetting = function(_, key, value) settings[key] = value end,
    flush = function() end,
}
stand("docsettings", {
    getSidecarDir = function(_, path, loc) return path .. (loc and ("." .. loc) or "") .. ".sdr" end,
    isHashLocationEnabled = function() return false end,
    open = function() return { readSetting = function() end } end,
})
stand("util", { makePath = function(dir) os.execute("mkdir -p '" .. dir .. "' 2>/dev/null") end })
-- (a device of this file's own: in the whole suite another file's may be there,
-- with less in it than the quiz window asks)
stand("device", {
    screen = { getWidth = function() return 600 end, getHeight = function() return 800 end,
        scaleBySize = function(_, size) return size end },
    hasKeys = function() return false end,
    isTouchDevice = function() return false end,
})

-- KOReader's widgets: tables that remember what they were made of. A title bar
-- has its left button only when it is given an icon, as the real one
local Widget = {}
function Widget.extend(cls, o) return setmetatable(o or {}, { __index = cls }) end
function Widget.new(cls, o) return setmetatable(o or {}, { __index = cls }) end
function Widget.getSize() return { w = 400, h = 40 } end
function Widget.getHeight() return 40 end
for _idx, name in ipairs({
    "ui/bidi", "ffi/blitbuffer", "ui/widget/buttondialog", "ui/widget/buttontable", "ui/widget/confirmbox",
    "ui/widget/container/centercontainer", "ui/widget/container/framecontainer", "ui/geometry",
    "ui/gesturerange", "ui/widget/infomessage", "ui/widget/container/inputcontainer",
    "ui/widget/container/movablecontainer", "ui/widget/menu", "ui/widget/notification",
    "ui/widget/scrollhtmlwidget", "ui/widget/verticalgroup", "ui/widget/container/widgetcontainer",
}) do
    stand(name, Widget.extend(Widget))
end
local ICON = { x = 10, y = 10, w = 40, h = 40 }
stand("ui/widget/titlebar", Widget.extend(Widget, { new = function(cls, o)
    if o.left_icon then o.left_button = { image = { dimen = ICON } } end
    return setmetatable(o, { __index = cls })
end }))
stand("ui/size", { padding = { large = 1, default = 1 }, margin = { small = 1 }, radius = { window = 1 } })
stand("koassistant.ui.html_selection", { install = function() end })
for _idx, name in ipairs({ "koassistant.artifacts.action_cache", "koassistant.artifacts.artifact_browser",
        "koassistant.quiz.quiz_viewer", "koassistant.ui.icon_menu", "koassistant.ui.background_tasks" }) do
    stand(name, nil)
end
local ActionCache = require("koassistant.artifacts.action_cache")
local ArtifactBrowser = require("koassistant.artifacts.artifact_browser")
local QuizViewer = require("koassistant.quiz.quiz_viewer")
-- (KOReader's Widget.new runs init)
function QuizViewer.new(cls, o)
    o = setmetatable(o or {}, { __index = cls })
    o.key_events = {}
    o:init()
    return o
end
local Device = require("device")
local T = require("ffi/util").template
local function _(text) return text end

-- ------------------------------------------------------------ the saved results
local QUIZ = '{"questions":[{"type":"multiple_choice","question":"Which road is closed by the flood?",'
    .. '"options":{"A":"The north road","B":"The mill road","C":"The harbour road","D":"The south road"},'
    .. '"correct":"A","explanation":"It is closed by the flood."}]}'
local META = { model = "a-model", used_book_text = true }
local PREFIX = ActionCache.getSectionPrefix("quiz")
local XRAY_PREFIX = ActionCache.getSectionPrefix("xray")
local function fill(what)
    ActionCache.clearAll(BOOK)
    for _idx, key in ipairs(what) do
        ActionCache.set(BOOK, key, key == "recap" and "A recap." or QUIZ, 1.0, META)
    end
end
local KEYS = { "quiz", "recap", PREFIX .. "One", PREFIX .. "Two", XRAY_PREFIX .. "One", XRAY_PREFIX .. "Two" }
local function there()
    local out = {}
    for _idx, key in ipairs(KEYS) do
        if ActionCache.get(BOOK, key) then out[#out + 1] = key end
    end
    return table.concat(out, " ")
end

local ui
local function asked(what)
    local top = ui:top()
    TestRunner:assertEqual(top and (top.text or top.title), what, "the question")
end
-- The window's ☰ tapped: its rows
local function menuOf(window)
    TestRunner:assertEqual(window.title_bar.left_icon, "appbar.menu", "the window has a menu")
    window.title_bar.left_icon_tap_callback()
    TestRunner:assertTrue(ui:top().anchor() == ICON, "hanging from its icon")
    return table.concat(ui:texts(), " | ")
end
local function withUI(fn)
    return function()
        ui = Recorder.install()
        local ok, err = pcall(fn)
        ui:restore()
        if not ok then error(err, 0) end
    end
end
local function test(name, fn) TestRunner:test(name, withUI(fn)) end

-- ------------------------------------------------------------ main.lua's own functions
local function source(rel)
    local f = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local text = f:read("*a")
    f:close()
    return text
end
local main_src, dialogs_src = source("main.lua"), source("koassistant/ui/dialogs.lua")
local function cut(name)
    local s = main_src:find("\nfunction AskGPT:" .. name .. "(", 1, true)
    if not s then return "" end
    return main_src:sub(s + 1, assert(main_src:find("\nend\n", s, true)) + 4)
end
local text_windows = {}
local AskGPT = assert(load(table.concat({
    "local UIManager, InfoMessage, Notification, T, _, require, configuration = ...",
    "local AskGPT = {}",
    "function AskGPT.cacheInfoText(entry) return 'Model: ' .. entry.model end",
    "local function formatRelativeTime() return '' end",
    "local function buildInfoPopupText(entry) return AskGPT.cacheInfoText(entry) end",
    "local function buildCautionLines() return nil end",
    cut("_resultDeleter"), cut("viewCachedAction"), cut("_showSectionList"), cut("_showSectionXrayList"),
    "return AskGPT",
}, "\n"), "=main.lua (cut)"))(require("ui/uimanager"), require("ui/widget/infomessage"),
    require("ui/widget/notification"), T, _, function(name)
        if name == "koassistant.ui.chatgptviewer" then
            return { new = function(_cls, o) text_windows[#text_windows + 1] = o; return o end }
        end
        return require(name)
    end, {})
local ACTIONS = {
    quiz = { id = "quiz", text = "Quiz", interactive_quiz = true, use_response_caching = true },
    recap = { id = "recap", text = "Recap" },
}
local function plugin()
    return setmetatable({
        _file_dialog_row_cache = { file = BOOK, rows = { "old" } },
        ui = { document = { file = BOOK }, doc_props = { title = "A Mock" } },
        action_service = { getAction = function(_self, _context, id) return ACTIONS[id] end },
        _inBookGroup = function() return false end,
        _buildLaunchChatCallback = function() return function() end end,
        showCacheViewer = function() end,
    }, { __index = AskGPT })
end

print("")
print("  [the quiz window]")

local QUESTIONS = { { type = "multiple_choice", question = "Which road?", correct = "A",
    options = { A = "The north road", B = "The mill road" } } }
local function window(opts, more)
    local o = { quiz_data = { questions = QUESTIONS }, opts = opts, width = 500, height = 700 }
    for k, v in pairs(more or {}) do o[k] = v end
    local w = QuizViewer:new(o)
    ui.UIManager:show(w)
    return w
end

test("a quiz the book keeps has a menu on both its screens: how it was made, and Delete", function()
    local w = window({ on_delete = function() end, info_text = "Model: a-model" })
    TestRunner:assertEqual(menuOf(w), "About this result… | Delete", "with a question on screen")
    ui:tap("About this result…")
    TestRunner:assertEqual(ui:top().text, "Model: a-model", "what About shows")
    ui.UIManager:close(ui:top())
    TestRunner:assertTrue(ui:top() == w, "over the quiz")
    w = window({ on_delete = function() end, info_text = "Model: a-model" }, { phase = "complete" })
    TestRunner:assertEqual(w.title_bar.title, "Quiz Results")
    TestRunner:assertEqual(menuOf(w), "About this result… | Delete", "with the results on screen")
end)

test("an answer that was not saved has none: there is nothing to delete", function()
    TestRunner:assertEqual(window({}).title_bar.left_icon, nil)
    TestRunner:assertEqual(window({}, { phase = "complete" }).title_bar.left_icon, nil)
end)

test("Delete asks; Cancel keeps the quiz; Delete closes it and saves none of its answers", function()
    local deleted, saved = 0, 0
    local w = window({ on_delete = function() deleted = deleted + 1 end, on_save_state = function() saved = saved + 1 end },
        { revealed = { true }, answers = { "A" } })
    TestRunner:assertEqual(menuOf(w), "Delete", "no About without its text")
    ui:tap("Delete")
    asked("Delete this Quiz?")
    TestRunner:assertEqual(deleted, 0, "nothing before the answer")
    ui.UIManager:close(ui:top())
    TestRunner:assertTrue(ui:top() == w, "the quiz is still open")
    menuOf(w)
    ui:tap("Delete")
    ui:tap("Delete")
    TestRunner:assertEqual(deleted, 1)
    TestRunner:assertEqual(saved, 0, "the answers go with it")
    TestRunner:assertFalse(ui.UIManager:isWidgetShown(w), "and the window is closed")
end)

test("the Menu key opens it, on a device with keys, where there is a menu", function()
    local has_keys, input = Device.hasKeys, Device.input
    Device.hasKeys = function() return true end
    Device.input = { group = { Back = "Back" } }
    local ok, err = pcall(function()
        local w = window({ on_delete = function() end })
        TestRunner:assertEqual(w.key_events.ShowQuizMenu[1][1], "Menu")
        TestRunner:assertTrue(w:onShowQuizMenu() == true, "the key is taken")
        TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Delete")
        TestRunner:assertEqual(window({}).key_events.ShowQuizMenu, nil, "no menu, no key")
    end)
    Device.hasKeys, Device.input = has_keys, input
    if not ok then error(err, 0) end
end)

print("")
print("  [the openers hand it over]")

test("a saved quiz, the book's or a part's: its Delete takes that one alone, and says which", function()
    for _idx, case in ipairs({
        { key = "quiz", opts = { file = BOOK }, says = "Quiz deleted",
            left = "recap " .. PREFIX .. "One " .. PREFIX .. "Two" },
        { key = PREFIX .. "One", opts = { file = BOOK, section_key = PREFIX .. "One", section_label = "One" },
            says = "Section Quiz: One deleted", left = "quiz recap " .. PREFIX .. "Two" },
        -- opened from the lists of saved results: a name alone, the action looked up
        { key = "quiz", stub = { text = "Quiz" }, opts = nil, says = "Quiz deleted",
            left = "recap " .. PREFIX .. "One " .. PREFIX .. "Two" },
    }) do
        fill({ "quiz", "recap", PREFIX .. "One", PREFIX .. "Two" })
        local p = plugin()
        p:viewCachedAction(case.stub or ACTIONS.quiz, "quiz", ActionCache.get(BOOK, case.key), case.opts)
        local w = ui:top()
        TestRunner:assertEqual(menuOf(w), "About this result… | Delete", case.key)
        TestRunner:assertEqual(w.opts.info_text, "Model: a-model", "About has what is saved of it")
        ui:tap("Delete")
        ui:tap("Delete")
        TestRunner:assertEqual(there(), case.left, "what is left")
        TestRunner:assertEqual(ui:top().text, case.says)
        TestRunner:assertEqual(p._file_dialog_row_cache.rows, nil, "the file browser reads its rows again")
    end
end)

test("a quiz with answers: Continue / Review opens it, and its Delete takes the answers too", function()
    fill({ "quiz" })
    ActionCache.updateField(BOOK, "quiz", "quiz_state", { answers = { "A" }, revealed = { true }, correct = { true },
        current_index = 1, phase = "complete" })
    plugin():viewCachedAction(ACTIONS.quiz, "quiz", ActionCache.get(BOOK, "quiz"), { file = BOOK })
    ui:tap("Continue / Review")
    local w = ui:top()
    TestRunner:assertEqual(w.title_bar.title, "Quiz Results")
    menuOf(w)
    ui:tap("Delete")
    ui:tap("Delete")
    TestRunner:assertEqual(there(), "")
    -- (a window that closes later writes nothing back)
    w:onClose()
    TestRunner:assertEqual(there(), "", "and nothing of it comes back")
end)

test("every other saved result has the same Delete", function()
    fill({ "recap", "quiz" })
    plugin():viewCachedAction(ACTIONS.recap, "recap", ActionCache.get(BOOK, "recap"), { file = BOOK })
    local w = text_windows[#text_windows]
    TestRunner:assertEqual(w.cache_type_name, "Recap")
    w.on_delete()
    TestRunner:assertEqual(there(), "quiz")
    TestRunner:assertEqual(ui:top().text, "Recap deleted")
end)

-- The lines that open a quiz just made, cut from dialogs.lua
local from = assert(dialogs_src:find('local QuizViewer = require("koassistant.quiz.quiz_viewer")', 1, true))
local to = assert(dialogs_src:find("if requested_count and #parsed.questions ~= requested_count then", from, true))
local openFresh = assert(load("local parsed, book_metadata, configuration, ui, plugin, action, temp_config, nothing_saved, UIManager, T, _ = ...\n"
    .. dialogs_src:sub(from, to - 1), "=dialogs.lua (cut)"))
local function fresh(p, run)
    openFresh({ questions = QUESTIONS }, { title = "A Mock" }, { features = { _section_scope = run.scope } },
        p.ui, p, ACTIONS.quiz, { _cache_file = BOOK, _result_saved = run.saved }, run.cut, ui.UIManager, T, _)
    return ui:top()
end

test("a quiz just made, once it is saved: the same menu, for the part it is about", function()
    fill({ "quiz", PREFIX .. "One" })
    local p = plugin()
    menuOf(fresh(p, { saved = true, scope = { cache_key = PREFIX .. "One", label = "One" } }))
    ui:tap("Delete")
    ui:tap("Delete")
    TestRunner:assertEqual(there(), "quiz", "the part's alone")
    TestRunner:assertEqual(ui:top().text, "Section Quiz: One deleted")
    menuOf(fresh(p, { saved = true }))
    ui:tap("Delete")
    ui:tap("Delete")
    TestRunner:assertEqual(there(), "")
end)

test("a quiz whose answer was cut off is not the saved one: no Delete, and its answers stay out of that", function()
    for _idx, run in ipairs({ { saved = true, cut = true }, { saved = nil } }) do
        fill({ "quiz" })
        local w = fresh(plugin(), run)
        TestRunner:assertEqual(w.title_bar.left_icon, nil, "no menu")
        w.revealed, w.answers = { true }, { "B" }
        w:onClose()
        TestRunner:assertEqual(ActionCache.get(BOOK, "quiz").quiz_state, nil, "the saved quiz has no answers of another")
    end
end)

print("")
print("  [a long press on a part's row]")

-- A row of the popup on top, by the part's name (its pages and age may follow it)
local function find(text)
    for _idx, r in ipairs(ui:top().buttons) do
        if r[1].text == text or r[1].text:find(text .. " (", 1, true) == 1 then return r[1] end
    end
end
local function row(text)
    return find(text) or error("no row " .. text .. " in: " .. table.concat(ui:texts(), " | "), 2)
end
local function walk(list, show, keys, after)
    fill({ "quiz", keys[1], keys[2] })
    show()
    local popup = ui:top()
    row("One").hold_callback()
    asked("Delete section 'One'?")
    ui:tap("Cancel")
    TestRunner:assertTrue(ui:top() == popup, list .. ": Cancel is back on the list")
    row("One").hold_callback()
    ui:tapOutside()
    TestRunner:assertTrue(ui:top() == popup, list .. ": and so is a tap outside")
    TestRunner:assertEqual(there(), "quiz " .. keys[1] .. " " .. keys[2], list .. ": nothing is gone")
    row("One").hold_callback()
    ui:tap("Delete")
    TestRunner:assertEqual(there(), "quiz " .. keys[2], list .. ": that one is gone")
    TestRunner:assertFalse(ui.UIManager:isWidgetShown(popup), list .. ": the list of before is closed")
    TestRunner:assertTrue(find("One") == nil and find("Two") ~= nil, list .. ": and comes again without it")
    if after then after(1) end
    row("Two").hold_callback()
    ui:tap("Delete")
    TestRunner:assertEqual(there(), "quiz", list .. ": the last one goes too")
    TestRunner:assertEqual(ui:top(), nil, list .. ": and no list of nothing is left")
    if after then after(2) end
end

test("in the Quiz popup's list and in the X-Ray's", function()
    local p = plugin()
    walk("Quiz", function() p:_showSectionList(ACTIONS.quiz, "quiz") end, { PREFIX .. "One", PREFIX .. "Two" })
    TestRunner:assertEqual(p._file_dialog_row_cache.rows, nil, "the file browser reads its rows again")
    walk("X-Ray", function() p:_showSectionXrayList({ file = BOOK }) end, { XRAY_PREFIX .. "One", XRAY_PREFIX .. "Two" })
end)

test("in both lists of a book's saved results: what lies under the list hears of it", function()
    local p = plugin()
    local told = {}
    local function heard(dest) told[#told + 1] = tostring(dest) end
    walk("saved results", function()
        ArtifactBrowser:_showSectionGroupPopup(ActionCache.getSections(BOOK, PREFIX), BOOK, "A Mock", p, "quiz", nil, heard)
    end, { PREFIX .. "One", PREFIX .. "Two" }, function(n)
        TestRunner:assertEqual(table.concat(told, " "), ("list "):rep(n):sub(1, -2), "told once for each")
    end)
    told = {}
    walk("saved X-Rays", function()
        ArtifactBrowser:_showSectionXrayGroupPopup(ActionCache.getSectionXrays(BOOK), BOOK, "A Mock", p, nil, heard)
    end, { XRAY_PREFIX .. "One", XRAY_PREFIX .. "Two" })
    TestRunner:assertEqual(table.concat(told, " "), "list list")
end)

test("the result a window shows is left out of its list: with no other one left, no list comes again", function()
    fill({ PREFIX .. "One", PREFIX .. "Two" })
    ArtifactBrowser:_showSectionGroupPopup(ActionCache.getSections(BOOK, PREFIX), BOOK, "A Mock", plugin(), "quiz",
        PREFIX .. "Two")
    row("One").hold_callback()
    ui:tap("Delete")
    TestRunner:assertEqual(there(), PREFIX .. "Two")
    TestRunner:assertEqual(ui:top(), nil, "neither a list nor a message")
end)

test("Attach's lists are picks: a long press there deletes nothing", function()
    fill({ PREFIX .. "One", XRAY_PREFIX .. "One" })
    local pick = { select_mode = { on_select = function() end } }
    ArtifactBrowser:_showSectionGroupPopup(ActionCache.getSections(BOOK, PREFIX), BOOK, "A Mock", plugin(), "quiz",
        nil, nil, pick)
    TestRunner:assertEqual(row("One").hold_callback, nil)
    ArtifactBrowser:_showSectionXrayGroupPopup(ActionCache.getSectionXrays(BOOK), BOOK, "A Mock", plugin(),
        nil, nil, pick)
    TestRunner:assertEqual(row("One").hold_callback, nil)
end)

test("opened from the input window: that stays open, with what is typed in it", function()
    -- the window's own lines, cut from dialogs.lua
    local at = assert(dialogs_src:find("before_open = function(dest)\n", 1, true))
    local body = dialogs_src:sub(at + #"before_open = ", assert(dialogs_src:find("\n                                        end,", at, true)) + 43)
    local selector, input_dialog = { name = "the list" }, { name = "the input window" }
    local function run(dest)
        local p = { current_input_dialog = input_dialog }
        ui.UIManager:show(input_dialog)
        ui.UIManager:show(selector)
        assert(load("local UIManager, selector, input_dialog, plugin = ...\nreturn " .. body))(ui.UIManager, selector,
            input_dialog, p)(dest)
        local left = ui:top() and ui:top().name
        ui.stack = {}
        return left, p.current_input_dialog
    end
    local left, current = run("list")
    TestRunner:assertEqual(left, "the input window")
    TestRunner:assertTrue(current == input_dialog)
    left, current = run("viewer")
    TestRunner:assertEqual(left, nil, "a result that opens takes its place, as before")
    TestRunner:assertEqual(current, nil)
    -- its rows are read when the button is tapped: a list from before would
    -- still offer what was deleted
    local button = assert(dialogs_src:find("artifact_button = {", 1, true))
    local rows = dialogs_src:sub(button, at)
    TestRunner:assertTrue(rows:find("ipairs(ActionCache.getAvailableArtifactsWithPinned(artifact_file, nil, open_doc))", 1, true) ~= nil)
end)

os.execute("rm -rf '" .. base .. "'")
_G.G_reader_settings = orig_G_reader_settings
for i = #replaced, 1, -1 do package.loaded[replaced[i].name] = replaced[i].was end
for name in pairs(package.loaded) do
    if not loaded_before[name] and name:find("^koassistant%.") then package.loaded[name] = nil end
end

return TestRunner:summary()
