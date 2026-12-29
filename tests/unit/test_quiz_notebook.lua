-- B578: a quiz's results saved to the book's notebook (the results screen's
-- Notebook button). Both openers of the quiz window, the one that shows a quiz
-- just made and the one that shows a saved quiz, appended to the notebook's
-- path themselves: a book without a notebook got a file with no heading that
-- the list of notebooks did not know, a book that shares its author and title
-- with another one wrote into the other book's notebook, and the window said
-- "saved" whatever had happened.
--
-- The hand-off is run, not read: what each opener hands the window is cut from
-- the source and evaluated, then the window's own button is pressed, with the
-- notebooks as real files in a scratch folder. What the window's title says
-- (B1023) is tested here too, on the same stand-ins.
--
-- Run: lua tests/unit/test_quiz_notebook.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
    return plugin_dir
end
local plugin_dir = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()
local Recorder = require("ui_recorder")

-- What this file puts in place of others' modules, put back at its end
local replaced = {}
local function stand(name, value)
    replaced[#replaced + 1] = { name = name, was = package.loaded[name] }
    package.loaded[name] = value
end

local base = os.tmpname()
os.remove(base)
base = base .. "_quiz_notebooks"
os.execute("mkdir -p '" .. base .. "/vault'")
local function touch(path) local f = assert(io.open(path, "w")); f:write("book"); f:close() end
local function slurp(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

-- Settings, and one store per book (the link create() writes is what getPath reads back)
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
local stores = {}
local function storeFor(path)
    if not stores[path] then
        local data = {}
        stores[path] = {
            readSetting = function(_, key) return data[key] end,
            saveSetting = function(_, key, value) data[key] = value end,
            flush = function() end,
            close = function() end,
        }
    end
    return stores[path]
end
stand("docsettings", {
    open = function(_, path) return storeFor(path) end,
    getSidecarDir = function(_, path) return path .. ".sdr" end,
    isHashLocationEnabled = function() return false end,
})
stand("koassistant.storage.doc_settings", {
    resolve = function(path) return storeFor(path) end,
    overlayCustomProps = function(raw) return raw end,
})
stand("koassistant.storage.storage_registry", { migrateSidecarFile = function() return false end })
stand("util", { makePath = function(dir) os.execute("mkdir -p '" .. dir .. "' 2>/dev/null") end })
stand("koassistant.chat.notebook", nil)
local Notebook = require("koassistant.chat.notebook")

-- The quiz window draws with KOReader's widgets, which this file does not need
local Widget = {}
Widget.__index = Widget
function Widget.extend(cls, o) return setmetatable(o or {}, { __index = cls }) end
function Widget.new(cls, o) return setmetatable(o or {}, { __index = cls }) end
for _idx, name in ipairs({
    "ui/bidi", "ffi/blitbuffer", "ui/widget/buttondialog", "ui/widget/buttontable", "ui/widget/confirmbox",
    "ui/widget/container/centercontainer", "ui/widget/container/framecontainer", "ui/geometry",
    "ui/gesturerange", "ui/widget/infomessage", "ui/widget/container/inputcontainer",
    "ui/widget/container/movablecontainer", "ui/widget/scrollhtmlwidget", "ui/widget/titlebar",
    "ui/widget/verticalgroup", "ui/widget/container/widgetcontainer",
}) do
    stand(name, Widget.extend(Widget))
end
stand("ui/size", { padding = { large = 1, default = 1 }, margin = { small = 1 }, radius = { window = 1 } })
stand("koassistant.quiz.quiz_viewer", nil)
local QuizViewer = require("koassistant.quiz.quiz_viewer")

local QUIZ = { questions = {
    { type = "multiple_choice", question = "Which road is closed by the flood?", correct = "A",
        options = { A = "The north road", B = "The mill road" } },
} }

--- What an opener hands the quiz window, evaluated for one book
local OPENERS = {
    { name = "a saved quiz", file = "main.lua", cut = "local viewer_opts = (%b{})",
        env = function(path) return { parsed = QUIZ, quiz_book_title = "Same Title", quiz_book_author = "Same Author",
            self = {}, file = path, cache_key = "quiz" } end },
    { name = "a quiz just made", file = "koassistant/ui/dialogs.lua", cut = "QuizViewer:new(%b{})",
        env = function(path) return { parsed = QUIZ, quiz_title = "Same Title",
            book_metadata = { author = "Same Author" }, quiz_file = path, quiz_cache_key = "quiz" } end },
}
local function handed(opener, path)
    local cut = assert(slurp(plugin_dir .. "/" .. opener.file)):match(opener.cut)
    TestRunner:assertTrue(cut ~= nil, opener.file .. " opens the quiz window")
    local env = opener.env(path)
    env.require = require
    return assert(load("return " .. cut, opener.file, "t", env))()
end

--- The Notebook button pressed in a finished quiz: what the window then says
local function press(opener, path)
    local given = handed(opener, path)
    local window = setmetatable({ quiz_data = given.quiz_data, opts = given.opts,
        answers = { "A" }, revealed = { true }, correct = { true } }, { __index = QuizViewer })
    local ui = Recorder.install()
    window:_saveToNotebook()
    local said = ui:top() and ui:top().text
    ui:restore()
    return said
end

local SAVED = "Quiz results saved to notebook."
local function vault() return { notebook_save_location = "custom", notebook_custom_path = base .. "/vault" } end
local PROPS = { title = "Same Title", authors = "Same Author" }

for n, opener in ipairs(OPENERS) do
    print("\n  [" .. opener.name .. "]")
    settings = {}
    local dir = base .. "/" .. n
    os.execute("mkdir -p '" .. dir .. "/vault'")
    local A, B, C, D = dir .. "/a.epub", dir .. "/b.epub", dir .. "/c.epub", dir .. "/d.epub"
    for _idx, book in ipairs({ A, B, C, D }) do touch(book); storeFor(book):saveSetting("doc_props", PROPS) end

    TestRunner:test(opener.name .. ": a book that has no notebook gets one, heading and all, and the list knows it", function()
        settings.features = {}
        TestRunner:assertEqual(press(opener, C), SAVED)
        local text = slurp(C .. ".sdr/koassistant_notebook.md") or ""
        TestRunner:assertTrue(text:find("^# Notebook: Same Title\n") ~= nil, "under its heading: " .. text:sub(1, 40))
        TestRunner:assertTrue(text:find("# Quiz Results", 1, true) ~= nil, "with the results")
        local index = settings.koassistant_notebook_index or {}
        TestRunner:assertTrue(index[C] ~= nil and index[C].size == #text, "listed under Notebooks, with its size")
    end)

    TestRunner:test(opener.name .. ": a second quiz goes under the first, in the same notebook", function()
        local before = slurp(C .. ".sdr/koassistant_notebook.md") or ""
        TestRunner:assertEqual(press(opener, C), SAVED)
        local text = slurp(C .. ".sdr/koassistant_notebook.md") or ""
        TestRunner:assertEqual(text:sub(1, #before), before, "what was there stays as it was")
        TestRunner:assertTrue(text:find("# Quiz Results", #before, true) ~= nil, "the new results after it")
        TestRunner:assertEqual(select(2, text:gsub("# Notebook: ", "")), 1, "one heading")
        -- (what two devices wrote into it is joined entry by entry: each quiz is one, by its date)
        local dates, last = {}, nil
        for line in text:gmatch("[^\n]+") do
            if line:find("^# Quiz Results") then dates[#dates + 1] = require("koassistant.chat.notebook_join").dateOf(last) or "none" end
            last = line
        end
        TestRunner:assertEqual(#dates, 2)
        for _idx, date in ipairs(dates) do
            TestRunner:assertTrue(date:find("^%d%d%d%d%-%d%d%-%d%d %d%d:%d%d:%d%d$") ~= nil, "the date in front: " .. date)
        end
    end)

    TestRunner:test(opener.name .. ": never into another book's notebook of the same author and title", function()
        settings.features = vault()
        settings.features.notebook_custom_path = dir .. "/vault"
        TestRunner:assertTrue(Notebook.appendSnippet(A, "a passage of the first book"), "the first book has a notebook")
        local first = dir .. "/vault/Same Author \u{2014} Same Title.md"
        local before = slurp(first)
        TestRunner:assertTrue(before ~= nil, "under its author and title")
        TestRunner:assertEqual(press(opener, B), SAVED)
        TestRunner:assertEqual(slurp(first), before, "the first book's notebook is as it was")
        local own = slurp(dir .. "/vault/Same Author \u{2014} Same Title (2).md") or ""
        TestRunner:assertTrue(own:find("# Quiz Results", 1, true) ~= nil, "the results are in the second book's own")
        TestRunner:assertTrue(own:find('book_path: "' .. B .. '"', 1, true) ~= nil, "which records its book")
    end)

    TestRunner:test(opener.name .. ": what could not be saved is not called saved", function()
        -- a folder of the reader's own chosen as the place, and none picked yet
        settings.features = { notebook_save_location = "custom" }
        local said = press(opener, D)
        TestRunner:assertTrue(said ~= SAVED, "no folder: not saved")
        TestRunner:assertTrue(tostring(said):find("Custom notebook folder not set", 1, true) ~= nil, "and why: " .. tostring(said))
        -- a folder that cannot be made: a file stands in its place
        touch(dir .. "/taken")
        settings.features = { notebook_save_location = "custom", notebook_custom_path = dir .. "/taken" }
        said = press(opener, D)
        TestRunner:assertTrue(said ~= SAVED, "no place to write: not saved")
        TestRunner:assertTrue(tostring(said):find("Failed to create notebook", 1, true) ~= nil, "and why: " .. tostring(said))
    end)
end

print("\n  [the window itself]")

TestRunner:test("a quiz that belongs to no book says that it has no notebook", function()
    settings = { features = {} }
    TestRunner:assertEqual(press(OPENERS[1], nil), "Notebook not available for this book.")
end)

TestRunner:test("a chapter's quiz has the chapter's name for its title; the question's number is on the button", function()
    -- (B1023: the number stood at the title's end, where an ordinary chapter
    -- name cut it off)
    local questions = {}
    for i = 1, 8 do questions[i] = { type = "essay", question = "Question " .. i .. "?", key_points = { "one" } } end
    local titles, rows = {}, {}
    local bar, buttons = package.loaded["ui/widget/titlebar"], package.loaded["ui/widget/buttontable"]
    local real_bar, real_buttons = bar.new, buttons.new
    bar.new = function(_cls, o) titles[#titles + 1] = o.title; return { getHeight = function() return 40 end } end
    buttons.new = function(_cls, o) rows = o.buttons; return { getSize = function() return { w = 400, h = 40 } end } end
    local function shown(chapter)
        local window = setmetatable({ quiz_data = { questions = questions }, opts = { chapter = chapter },
            answers = {}, revealed = {}, correct = {}, phase = "taking", current_index = 4,
            width = 500, height = 700 }, { __index = QuizViewer })
        local ok, why = pcall(window._buildUI, window)
        return titles[#titles] or (not ok and why), rows[#rows] and rows[#rows][2].text
    end
    local title, number = shown("Chapter Seven. The Road to the Harbour")
    local whole_book = shown(nil)
    bar.new, buttons.new = real_bar, real_buttons
    TestRunner:assertEqual(title, "Quiz: Chapter Seven. The Road to the Harbour")
    TestRunner:assertEqual(number, "4/8", "the button says which question")
    TestRunner:assertEqual(whole_book, "Quiz: Question 4/8", "with no chapter the title says it")
end)

TestRunner:test("one function writes into a notebook: nobody else appends to its file", function()
    local found = {}
    local list = io.popen("cd '" .. plugin_dir .. "' && grep -rl --include='*.lua' 'Notebook\\.append(' main.lua koassistant")
    for line in list:lines() do found[#found + 1] = line end
    list:close()
    TestRunner:assertEqual(table.concat(found, " "), "koassistant/chat/notebook.lua")
end)

os.execute("rm -rf '" .. base .. "'")
_G.G_reader_settings = orig_G_reader_settings
for i = #replaced, 1, -1 do package.loaded[replaced[i].name] = replaced[i].was end

return TestRunner:summary()
