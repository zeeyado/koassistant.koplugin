--[[
A picture of the page as what an action or a message is about (B085): from the
pick to what is sent, with the dialogs recorded.

- the words a picture goes by
- which picture goes out for a word: itself, or the lines it stands in, by the
  reader's settings for the text around a selection
- the question before a picture goes to a model that reads none, its ways out,
  and where a run, a Send and a reply would go
- the reader's setting for the text around what they tap, for a picture: the
  question, the refusal, the notice that is shown once, and a picture of
  another book than the request's own
- a run through the real dispatch: what is sent and what the chat records
- a reply: a new picture, the one from earlier, one that is gone
- the menu on a pick, where it stands, and the ways in
- what was picked as a highlight of the book, and its words read for it (B1101)
- the words of a pick on the clipboard (B1150)
- Generate Image from them, and a part of the page changed by an image model (B1102)

Run: lua tests/unit/test_picture_menu.lua  (or lua tests/run_tests.lua --unit)
]]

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
    return plugin_dir
end
local PLUGIN_DIR = setupPaths()
require("mock_koreader")

-- One Lua process runs every test file, and an earlier one may have left the
-- plugin's modules loaded around stand-ins of its own: this file loads its own
-- copies and puts the earlier ones back at its end.
local loaded_before = {}
for name, mod in pairs(package.loaded) do
    if name:match("^koassistant%.") then loaded_before[name] = mod end
end
for name in pairs(loaded_before) do package.loaded[name] = nil end
local stood_in = {}
local function standIn(name, value)
    stood_in[#stood_in + 1] = { name = name, value = package.loaded[name] }
    package.loaded[name] = value
end
standIn("ui/network/manager", { runWhenConnected = function(_self, fn) fn() end, isOnline = function() return true end })
local clipboard
standIn("device", {
    hasClipboard = function() return true end,
    input = { setClipboardText = function(text) clipboard = text end },
    screen = {
        getWidth = function() return 800 end, getHeight = function() return 1000 end,
        scaleBySize = function(_self, n) return n end, isColorEnabled = function() return false end,
        getSize = function() return { w = 800, h = 1000 } end,
    },
    isTouchDevice = function() return true end, hasKeys = function() return false end, hasDPad = function() return false end,
})
standIn("docsettings", { open = function() return { readSetting = function() end } end,
    getSidecarDir = function() return "/nowhere" end })
standIn("mime", { b64 = function(s) return s end, unb64 = function(s) return s end })

-- (the picking screen has a test of its own: test_page_picker.lua)
local PagePicker = { NAME = "Select from Page Image" }
standIn("koassistant.ui.page_picker", PagePicker)
standIn("koassistant.ui.page_capture", {
    pages = function(u) return u and u.document and { 5 } or {} end,
    selected = function(_u, selected) if selected then return selected.page, selected.what, selected.view end end,
})

local Recorder = require("ui_recorder")
local rec = Recorder.install()
local TestRunner = require("test_runner"):new()

local ModelConstraints = require("koassistant.request.model_constraints")
local ModelOverrides = require("koassistant.request.model_overrides")
local MessageHistory = require("koassistant.request.message_history")
local Pictures = require("koassistant.request.pictures")
local Attachments = require("koassistant.request.attachments")
local Gates = require("koassistant.request.privacy_gates")
local DataAccess = require("koassistant.ui.data_access")
local PictureMenu = require("koassistant.ui.picture_menu")
local ActionService = require("koassistant.prompts.action_service")
local Actions = require("koassistant.prompts.actions")
local SDS = require("koassistant.storage.doc_settings")
local BTR = require("koassistant.tools.book_tool_runner")
local Dialogs = require("koassistant.ui.dialogs")

ModelOverrides._setUserForTests(false)
ModelOverrides._setDerivedForTests(false)
-- (what the plugin learns goes into memory here, never into a file)
local learned = {}
local saved_record, saved_learned = ModelOverrides.recordLearned, ModelOverrides.learned
ModelOverrides.recordLearned = function(provider, model, what) learned[provider .. "/" .. model] = what end
ModelOverrides.learned = function(provider, model) return learned[provider .. "/" .. model] end

print("")
print(string.rep("=", 50))
print("  A picture as the passage, and beside a message (B085)")
print(string.rep("=", 50))

--------------------------------------------------------------------------------
-- What the tests share
--------------------------------------------------------------------------------

local BOOK, OTHER = "/books/open.epub", "/books/other.epub"
local book_values = {}   -- a book's own settings by path
SDS.resolve = function(path)
    local values = path and book_values[path]
    return values and { readSetting = function(_s, key) return values[key] end } or nil
end

local stored             -- the reader's saved features
local flushed = 0
local ui = {}
do
    local doc = { info = { number_of_pages = 30, has_pages = false }, file = BOOK }
    function doc.getXPointer() return "xp_p5" end
    function doc.getPageFromXPointer() return 5 end
    function doc.getCurrentPage() return 5 end
    function doc.getVisiblePageCount() return 1 end
    ui.document = doc
    ui.doc_props = { title = "B" }
    ui.view = { view_mode = "page", state = { page = 5 } }
end
local plugin = {
    ui = ui,
    settings = {
        readSetting = function(_s, key) if key == "features" then return stored end return nil end,
        saveSetting = function(_s, key, value) if key == "features" then stored = value end end,
        flush = function() flushed = flushed + 1 end,
    },
    getCurrentProvider = function() return "anthropic" end,
    updateConfigFromSettings = function() end,
}
local function reset(features)
    stored = require("plain_words")(features)
    flushed = 0
    learned = {}
    book_values = {}
    Attachments.clear()
    rec.stack, rec.shown = {}, {}
end

local function picture(kind, page, more)
    local p = { data = "\137PNG" .. tostring(kind) .. tostring(page), mime = "image/png",
        w = 640, h = 480, kind = kind or "area", page = page == nil and "12" or page or nil }
    for k, v in pairs(more or {}) do p[k] = v end
    return assert(Pictures.add(p))
end
-- A picked word (or what `more` says), whose lines can be had: `asked` = how many
-- above and below, in turn
local function wordPicked(more)
    local asked, what = {}, { unit = "word", words = 1 }
    for k, v in pairs(more or {}) do what[k] = v or nil end
    local record = picture("area", "12", what)
    return record, function(above, below)
        asked[#asked + 1] = above .. "/" .. tostring(below)
        return picture("area", "12", { unit = what.unit, words = what.words, lines = 1, data = "\137PNG lines " .. #asked })
    end, asked
end
local function titleOf(w) return w and (w.title or w.text) or "" end
local function has(text, piece, msg)
    TestRunner:assertTrue(tostring(text):find(piece, 1, true) ~= nil, (msg or "missing") .. ": " .. piece .. " IN " .. tostring(text))
end
local function hasNot(text, piece, msg)
    TestRunner:assertTrue(tostring(text):find(piece, 1, true) == nil, (msg or "should not be there") .. ": " .. piece .. " IN " .. tostring(text))
end

local explain = Actions.getById("explain")

-- (names of models the plugin's own table answers for)
TestRunner:assertEqual(ModelConstraints.readsPictures("anthropic", "claude-opus-5-6"), true)
TestRunner:assertEqual(ModelConstraints.readsPictures("zai", "glm-5.2"), false)
TestRunner:assertEqual(ModelConstraints.readsPictures("openai", "nobody-knows-1"), nil)

--------------------------------------------------------------------------------
print("\n  [the words]")

TestRunner:test("a picture is called what was picked, with the page as the reader knows it", function()
    local function words(kind, page)
        local r = { kind = kind, page = page }
        return PictureMenu.name(r) .. " | " .. PictureMenu.label(r) .. " | " .. PictureMenu.amount({ r })
    end
    TestRunner:assertEqual(words("area", "xii"), "Part of page xii | Image: part of page xii | an image of the part of page xii you framed")
    TestRunner:assertEqual(words("page", "7"), "Page 7 | Image: page 7 | an image of page 7")
    TestRunner:assertEqual(words("item", "7"), "Image on page 7 | Image on page 7 | the image you picked on page 7")
    -- without a number none of them is left with a hole
    for _idx, kind in ipairs({ "area", "page", "item" }) do hasNot(words(kind, nil), "%1") hasNot(words(kind, nil), "nil") end
end)

TestRunner:test("one thing on a page goes by its own name: a word, a line, a paragraph, a formula, a figure", function()
    local function words(r)
        r.kind, r.page = "area", r.page or "7"
        return PictureMenu.name(r) .. " | " .. PictureMenu.label(r) .. " | " .. PictureMenu.amount({ r })
    end
    local what = " | an image of what you picked on page 7"
    TestRunner:assertEqual(words{ unit = "word", words = 1 }, "Word on page 7 | Image: a word on page 7" .. what)
    TestRunner:assertEqual(words{ words = 3 }, "Words on page 7 | Image: some words on page 7" .. what)
    TestRunner:assertEqual(words{ unit = "line", words = 9 }, "Line on page 7 | Image: a line on page 7" .. what)
    TestRunner:assertEqual(words{ unit = "paragraph", words = 60 }, "Paragraph on page 7 | Image: a paragraph on page 7" .. what)
    TestRunner:assertEqual(words{ unit = "formula" }, "Formula on page 7 | Image: a formula on page 7" .. what)
    TestRunner:assertEqual(words{ unit = "figure" }, "Figure on page 7 | Image: a figure on page 7" .. what)
    TestRunner:assertEqual(words{ words = 40 }, "Passage on page 7 | Image: a passage on page 7" .. what)
    -- over the end of a page
    what = " | an image of what you picked on pages 7\226\128\1478"
    TestRunner:assertEqual(words{ words = 40, page = "7\226\128\1478", goes_on = true },
        "Passage on pages 7\226\128\1478 | Image: a passage on pages 7\226\128\1478" .. what)
    TestRunner:assertEqual(words{ words = 3, page = "7\226\128\1478", goes_on = true },
        "Words on pages 7\226\128\1478 | Image: some words on pages 7\226\128\1478" .. what)
    TestRunner:assertEqual(PictureMenu.amount({ { kind = "area", unit = "word", words = 1, lines = 1, page = "7" } }),
        "an image of what you picked on page 7, with the lines around it", "the question says so when they go too")
    TestRunner:assertEqual(PictureMenu.name({ kind = "area", unit = "word", words = 1 }), "Part of a page", "without a page's number")
end)

TestRunner:test("what a picture shows is said of a page and of a part, not of a picture of the book", function()
    has(PictureMenu.shows({ { kind = "page" } }), "everything on the page")
    has(PictureMenu.shows({ { kind = "area" } }), "everything in that part of the page")
    has(PictureMenu.shows({ { kind = "area" }, { kind = "page" } }), "everything on the page", "the wider one speaks for both")
    TestRunner:assertEqual(PictureMenu.shows({ { kind = "item" } }), nil)
    TestRunner:assertEqual(PictureMenu.shows({ { kind = "area", unit = "word", words = 1 } }), nil, "nor of a word")
    TestRunner:assertEqual(PictureMenu.shows({ { kind = "area", unit = "formula" } }), nil, "nor of a formula")
    has(PictureMenu.shows({ { kind = "area", unit = "figure" } }), "everything in that part of the page")
    has(PictureMenu.amount({ { kind = "item" }, { kind = "area" } }), "2 images")
end)

TestRunner:test("a picture counts for the text it was handed over with, and for no other", function()
    local r = picture()
    local f = { _picture = { label = "Image: part of page 12", record = r } }
    TestRunner:assertEqual(Pictures.passage(f, "Image: part of page 12"), f._picture)
    TestRunner:assertEqual(Pictures.passage(f, "words selected in the answer"), nil)
    TestRunner:assertEqual(Pictures.passage(f, nil), nil)
    TestRunner:assertEqual(Pictures.passage({}, "Image: part of page 12"), nil)
end)

--------------------------------------------------------------------------------
print("\n  [a word, or the lines it stands in]")

-- How many lines above and below go for `action` with these settings ("itself": the
-- word alone goes)
local function linesOf(action, features, more, values)
    book_values = { [BOOK] = values }
    local record, around, asked = wordPicked(more)
    local entry = { label = "a word", record = record, around = around, path = BOOK }
    local goes = PictureMenu.sent(entry, action, features, ui)
    book_values = {}
    if goes == record then
        TestRunner:assertEqual(#asked, 0)
        return "itself"
    end
    TestRunner:assertEqual(goes.lines, 1)
    return table.concat(asked, " ")
end

TestRunner:test("the lines go where the text around a selection would, and as many as the settings say", function()
    TestRunner:assertEqual(linesOf(explain, {}), "2/2", "a sentence, as shipped")
    TestRunner:assertEqual(linesOf(explain, { highlight_context_mode = "none" }), "itself")
    TestRunner:assertEqual(linesOf(explain, { highlight_context_mode = "paragraph" }), "8/8")
    TestRunner:assertEqual(linesOf(explain, { highlight_context_mode = "characters", highlight_context_chars = 240 }), "5/5")
    TestRunner:assertEqual(linesOf(explain, { highlight_context_mode = "characters", highlight_context_chars = 5000 }), "8/8", "eight at most")
    TestRunner:assertEqual(linesOf(explain, {}, nil, { koassistant_book_highlight_context = "none" }), "itself", "the book's own")
    TestRunner:assertEqual(linesOf(explain, { _highlight_context_active = "none" }), "itself", "the run's own")
end)

TestRunner:test("a word goes in its lines for every action while Surrounding Context is on: it is read right far more often", function()
    local translate, read = Actions.getById("translate"), Actions.getById("read_as_text")
    local none = { id = "x", context = "highlight", prompt = "p", use_surrounding_context = false }
    for _i, action in ipairs({ translate, read, none }) do
        TestRunner:assertEqual(linesOf(action, {}), "2/2", action.id)
        TestRunner:assertEqual(linesOf(action, {}, { unit = false, words = 3 }), "2/2", action.id .. ": a few words")
        TestRunner:assertEqual(linesOf(action, { highlight_context_mode = "none" }), "itself", action.id .. ": off")
        TestRunner:assertEqual(linesOf(action, {}, nil, { koassistant_book_highlight_context = "none" }), "itself", action.id .. ": off for the book")
        TestRunner:assertEqual(linesOf(action, { _highlight_context_active = "none" }), "itself", action.id .. ": off for the run")
        -- (as many as the reading needs, not what the setting would send as context)
        TestRunner:assertEqual(linesOf(action, { highlight_context_mode = "paragraph" }), "2/2", action.id)
        -- what is long enough to be read by itself goes by the action's own rule
        TestRunner:assertEqual(linesOf(action, {}, { unit = "line", words = 9 }), "itself", action.id .. ": a line")
        TestRunner:assertEqual(linesOf(action, {}, { unit = "paragraph", words = 60 }), "itself", action.id .. ": a paragraph")
    end
    TestRunner:assertEqual(linesOf(translate, { translate_use_context = true }, { unit = "line", words = 9 }), "2/2", "Translate with its context on")
    TestRunner:assertEqual(linesOf(translate, { translate_use_context = true, highlight_context_mode = "paragraph" }), "8/8")
    TestRunner:assertEqual(linesOf(translate, { spoiler_context_limit = "selection" }), "2/nil", "nothing after it, where that is the reader's limit")
end)

TestRunner:test("a dictionary goes by its own setting, and by its window's Ctx button", function()
    local dictionary = Actions.getById("dictionary")
    TestRunner:assertEqual(linesOf(dictionary, {}), "2/2")
    TestRunner:assertEqual(linesOf(dictionary, { highlight_context_mode = "none" }), "2/2", "the other setting says nothing here")
    TestRunner:assertEqual(linesOf(dictionary, { dictionary_context_mode = "none" }), "itself")
    TestRunner:assertEqual(linesOf(dictionary, { dictionary_context_mode = "paragraph" }), "8/8")
    TestRunner:assertEqual(linesOf(dictionary, {}, nil, { koassistant_book_dictionary_context = "none" }), "itself", "the book's own")
    TestRunner:assertEqual(linesOf(dictionary, { _dictionary_context_explicit = true, dictionary_context_mode = "none" }, nil,
        { koassistant_book_dictionary_context = "sentence" }), "itself", "Ctx: OFF over the book's")
    TestRunner:assertEqual(linesOf(dictionary, { _dictionary_context_explicit = true, dictionary_context_mode = "sentence" }, nil,
        { koassistant_book_dictionary_context = "none" }), "2/2", "and Ctx: ON")
end)

TestRunner:test("Spoiler Protection holds for the lines after it as for the text after a selection", function()
    TestRunner:assertEqual(linesOf(explain, { spoiler_context_limit = "selection" }), "2/nil", "nothing after the word")
    TestRunner:assertEqual(linesOf(explain, { spoiler_context_limit = "sentence" }), "2/1")
    TestRunner:assertEqual(linesOf(explain, { spoiler_context_limit = "off" }), "2/2")
    TestRunner:assertEqual(linesOf(explain, { spoiler_context_limit = "selection", spoiler_free_chat = false }), "2/2", "off for all books")
    TestRunner:assertEqual(linesOf(explain, { spoiler_context_limit = "selection", _spoiler_free_active = false }), "2/2", "off for this chat")
    TestRunner:assertEqual(linesOf(explain, { highlight_context_direction = "before", spoiler_free_chat = false }), "2/nil", "text before it alone")
end)

TestRunner:test("a typed message goes by the settings and the chat's own Ctx picks", function()
    TestRunner:assertEqual(linesOf(nil, {}), "2/2")
    TestRunner:assertEqual(linesOf(nil, { _session_highlight_context = "none" }), "itself")
    TestRunner:assertEqual(linesOf(nil, { _session_highlight_context = "characters", _session_ctx_chars = 150 }), "3/3")
    TestRunner:assertEqual(linesOf(explain, { _session_highlight_context = "none" }), "2/2", "(an action's button reads what the window hands on)")
end)

TestRunner:test("the picture of the lines is made once, and again when this session has let go of it", function()
    local record, around, asked = wordPicked()
    local entry = { label = "a word", record = record, around = around, path = BOOK }
    local first = PictureMenu.sent(entry, explain, {}, ui)
    TestRunner:assertEqual(PictureMenu.sent(entry, explain, {}, ui), first)
    TestRunner:assertEqual(#asked, 1)
    PictureMenu.sent(entry, explain, { highlight_context_mode = "paragraph" }, ui)
    TestRunner:assertEqual(table.concat(asked, " "), "2/2 8/8", "one for each setting")
    Pictures.drop(first)
    TestRunner:assertTrue(PictureMenu.sent(entry, explain, {}, ui) ~= first)
    TestRunner:assertEqual(#asked, 3)
    -- a page that is gone, a word with nothing around it, a figure
    entry = { label = "a word", record = record, around = function() return nil end, path = BOOK }
    TestRunner:assertEqual(PictureMenu.sent(entry, explain, {}, ui), record)
    TestRunner:assertEqual(PictureMenu.sent({ record = record }, explain, {}, ui), record)
end)

--------------------------------------------------------------------------------
print("\n  [a model that reads no pictures]")

local function ask(provider, model, extra)
    local got = {}
    local spec = { provider = provider, model = model,
        pick = function(p, m) got[#got + 1] = "pick " .. p .. "/" .. m end,
        anyway = function() got[#got + 1] = "anyway" end,
        on_cancel = function() got[#got + 1] = "cancel" end }
    for k, v in pairs(extra or {}) do spec[k] = v end
    return PictureMenu.askModel(plugin, spec), got
end

TestRunner:test("nothing is asked of a model that reads them, nor of one nobody has described", function()
    reset()
    TestRunner:assertFalse((ask("anthropic", "claude-opus-5-6")))
    TestRunner:assertFalse((ask("openai", "nobody-knows-1")))
    TestRunner:assertEqual(#rec.shown, 0)
end)

TestRunner:test("Send it anyway is kept for that exact model; Cancel and a tap outside are the same", function()
    reset()
    local up, got = ask("zai", "glm-5.2")
    TestRunner:assertTrue(up)
    has(titleOf(rec:top()), "glm-5.2 does not read images")
    TestRunner:assertEqual(table.concat(rec:texts(), " | "), "Choose another model… | Send it anyway | Cancel")
    rec:tap("Cancel")
    TestRunner:assertEqual(table.concat(got, ","), "cancel")
    TestRunner:assertEqual(#rec.stack, 0, "the question is gone")
    got = select(2, ask("zai", "glm-5.2"))
    rec:tapOutside()
    TestRunner:assertEqual(table.concat(got, ","), "cancel")
    TestRunner:assertEqual(next(learned), nil, "nothing was learned by either")
    got = select(2, ask("zai", "glm-5.2"))
    rec:tap("Send it anyway")
    TestRunner:assertEqual(table.concat(got, ","), "anyway")
    TestRunner:assertFalse((ask("zai", "glm-5.2")), "that model is not asked about again")
    TestRunner:assertTrue((ask("zai", "glm-5.1")), "another one is")
end)

TestRunner:test("Choose another model lists those that read pictures, over the question", function()
    reset()
    local ModelSwitch = require("koassistant.ui.model_switch")
    local saved, opts = ModelSwitch.show, nil
    ModelSwitch.show = function(_plugin, _after, o) opts = o end
    local _up, got = ask("zai", "glm-5.2")
    rec:tap("Choose another model…")
    ModelSwitch.show = saved
    TestRunner:assertEqual(#rec.stack, 1, "the question stays under the list")
    TestRunner:assertTrue(opts.only("anthropic", "claude-opus-5-6"))
    TestRunner:assertTrue(opts.only("openai", "nobody-knows-1"), "a model nobody described can be picked")
    TestRunner:assertFalse(opts.only("zai", "glm-5.2"))
    opts.pick("anthropic", "claude-opus-5-6")
    TestRunner:assertEqual(table.concat(got, ","), "pick anthropic/claude-opus-5-6")
    TestRunner:assertEqual(#rec.stack, 0)
end)

TestRunner:test("where a run goes is asked as the dispatch asks it", function()
    reset()
    local function target(action, features, variant)
        local p, m = PictureMenu.target(action, { provider = "zai", model = "glm-5.2", features = features or {} }, variant, ui)
        return p .. "/" .. tostring(m)
    end
    TestRunner:assertEqual(target(explain), "zai/glm-5.2", "the reader's model")
    TestRunner:assertEqual(target(explain, {}, { provider = "openai", model = "m1" }), "openai/m1", "a run option")
    TestRunner:assertEqual(target({ id = "x", context = "highlight", provider = "gemini", model = "m2" }), "gemini/m2", "the action's own model")
    TestRunner:assertEqual(target(nil, { _session_model = { provider = "openai", model = "m3" } }), "openai/m3", "a chat's own model")
end)

TestRunner:test("a model picked because the first reads none stays with that picture", function()
    reset()
    local config = { provider = "zai", model = "glm-5.2", features = {} }
    local entry = { label = "Image: part of page 12", record = picture(), path = BOOK }
    config.features._picture = entry
    local pictures = PictureMenu.ofRun(explain, entry.label, config.features)
    local again = 0
    local ModelSwitch = require("koassistant.ui.model_switch")
    local saved, opts = ModelSwitch.show, nil
    ModelSwitch.show = function(_plugin, _after, o) opts = o end
    TestRunner:assertTrue(PictureMenu.askForRun(plugin, explain, config, pictures, { ui = ui }, function() again = again + 1 end))
    TestRunner:assertEqual(table.concat(rec:texts(), " | "),
        "Choose a model for Select from Page Image… | Choose another model this time… | Send it anyway | Cancel")
    rec:tap("Choose another model this time…")
    ModelSwitch.show = saved
    opts.pick("anthropic", "claude-opus-5-6")
    TestRunner:assertEqual(again, 1, "the run comes through again")
    TestRunner:assertEqual(stored.picture_model, nil, "and nothing is kept for the next one")
    local variant = PictureMenu.variant(config.features, pictures, nil)
    TestRunner:assertEqual(variant.provider .. "/" .. variant.model, "anthropic/claude-opus-5-6")
    TestRunner:assertFalse(PictureMenu.askForRun(plugin, explain, config, pictures, { ui = ui, variant = variant }, function() end))
    -- the reader's own run option goes first, and keeps what else it says
    TestRunner:assertEqual(PictureMenu.variant(config.features, pictures, { provider = "openai", model = "m" }).provider, "openai")
    local with = PictureMenu.variant(config.features, pictures, { quick = true })
    TestRunner:assertEqual(with.quick and with.provider, "anthropic")
end)

TestRunner:test("a model chosen for Select from Page Image is kept for every pick, and this run goes on with it (B1100)", function()
    reset()
    local ModelSwitch = require("koassistant.ui.model_switch")
    local saved, opts = ModelSwitch.show, nil
    ModelSwitch.show = function(_plugin, _after, o) opts = o end
    -- an action's run
    local config = { provider = "zai", model = "glm-5.2", features = {} }
    config.features._picture = { label = "Image: part of page 12", record = picture(), path = BOOK }
    local pictures, again = PictureMenu.ofRun(explain, "Image: part of page 12", config.features), 0
    PictureMenu.askForRun(plugin, explain, config, pictures, { ui = ui }, function() again = again + 1 end)
    rec:tap("Choose a model for Select from Page Image…")
    TestRunner:assertFalse(opts.only("zai", "glm-5.2"), "of the models that read pictures")
    opts.pick("anthropic", "claude-haiku-5-5")
    TestRunner:assertEqual(stored.picture_model.provider .. "/" .. stored.picture_model.model, "anthropic/claude-haiku-5-5")
    TestRunner:assertTrue(flushed > 0)
    TestRunner:assertEqual(again .. " " .. PictureMenu.variant(config.features, pictures, nil).model, "1 claude-haiku-5-5")
    -- a question typed about a pick: its chat goes to it, and so do the next ones
    reset()
    config = { provider = "zai", model = "glm-5.2", features = { _picture = { record = picture() } } }
    local sent_with = "nothing"
    PictureMenu.askForSend(plugin, config, nil, function(v) sent_with = v end)
    rec:tap("Choose a model for Select from Page Image…")
    opts.pick("openai", "gpt-6")
    ModelSwitch.show = saved
    TestRunner:assertEqual(tostring(sent_with) .. " " .. config.features._session_model.model .. " " .. stored.picture_model.model, "nil gpt-6 gpt-6")
    -- the next pick asks nothing: its model reads pictures
    config = { provider = "zai", model = "glm-5.2", features = { picture_model = stored.picture_model, _picture = { record = picture() } } }
    TestRunner:assertFalse(PictureMenu.askForSend(plugin, config, nil, function() end))
    local p, m = PictureMenu.target(explain, config, nil, ui)
    TestRunner:assertEqual(p .. "/" .. m, "openai/gpt-6")
    -- a picture attached to a chat is that chat's model's to read
    config.features._picture = nil
    TestRunner:assertTrue(PictureMenu.askForSend(plugin, config, nil, function() end))
    TestRunner:assertEqual(table.concat(rec:texts(), " | "), "Choose another model… | Send it anyway | Cancel")
end)

TestRunner:test("beside an action the pick lasts for the one dispatch, Send it anyway too", function()
    reset()
    local config = { provider = "zai", model = "glm-5.2", features = { _attachments_active = true } }
    Attachments.add(Attachments.makePicture(picture(), "Image: part of page 12", BOOK))
    local pictures = PictureMenu.ofRun(explain, "a passage of words", config.features)
    TestRunner:assertEqual(pictures.passage, nil, "words are the passage")
    TestRunner:assertEqual(#pictures.records, 1)
    TestRunner:assertTrue(PictureMenu.askForRun(plugin, explain, config, pictures, { ui = ui }, function() end))
    rec:tap("Send it anyway")
    TestRunner:assertTrue(config.features._picture_model.anyway)
    TestRunner:assertFalse(PictureMenu.askForRun(plugin, explain, config, pictures, { ui = ui }, function() end))
    TestRunner:assertEqual(PictureMenu.variant(config.features, pictures, nil), nil, "and no model of its own")
    -- an action that takes no attachments has none, a window that offers none neither
    TestRunner:assertEqual(PictureMenu.ofRun(explain, "words", {}), nil)
    TestRunner:assertEqual(PictureMenu.ofRun({ id = "summary", context = "book", cache_as_summary = true, use_response_caching = true },
        nil, config.features), nil, "an artifact action")
end)

TestRunner:test("a model picked at a Send is the chat's, or takes the place of the Send's own", function()
    reset()
    local config = { provider = "zai", model = "glm-5.2", features = {} }
    local ModelSwitch = require("koassistant.ui.model_switch")
    local saved, opts = ModelSwitch.show, nil
    ModelSwitch.show = function(_plugin, _after, o) opts = o end
    local sent_with = "nothing"
    TestRunner:assertTrue(PictureMenu.askForSend(plugin, config, nil, function(v) sent_with = v end))
    rec:tap("Choose another model…")
    opts.pick("anthropic", "claude-opus-5-6")
    TestRunner:assertEqual(sent_with, nil)
    TestRunner:assertEqual(config.features._session_model.model, "claude-opus-5-6")
    TestRunner:assertFalse(PictureMenu.askForSend(plugin, config, nil, function() end), "and it reads pictures")
    config.features._session_model = nil
    PictureMenu.askForSend(plugin, config, { provider = "zai", model = "glm-5.1", quick = true }, function(v) sent_with = v end)
    rec:tap("Choose another model…")
    opts.pick("openai", "gpt-6")
    ModelSwitch.show = saved
    TestRunner:assertEqual(sent_with.provider .. "/" .. sent_with.model .. "/" .. tostring(sent_with.quick), "openai/gpt-6/true")
    TestRunner:assertEqual(config.features._session_model, nil, "the chat keeps its own model")
end)

--------------------------------------------------------------------------------
print("\n  [the reader's setting]")

local function message(features, pictures, extra)
    local done = {}
    local opts = { features = features, provider = "anthropic", path = BOOK, ui = ui, kinds = {}, amounts = {},
        action_name = "Send", on_cancel = function() done[#done + 1] = "cancel" end,
        on_refused = function() done[#done + 1] = "refused" end }
    for k, v in pairs(extra or {}) do opts[k] = v end
    local up = DataAccess.askForMessage(plugin, opts, pictures, function() done[#done + 1] = "go" end)
    return up, done, opts
end

TestRunner:test("on Allow the first picture is told about, once, and Send sends", function()
    reset({})
    local pics = { records = { picture() }, path = BOOK }
    local up, done = message(stored, pics)
    TestRunner:assertTrue(up)
    local text = titleOf(rec:top())
    has(text, "Send will send to")
    has(text, "an image of the part of page 12 you framed")
    has(text, "its words, its drawings")
    has(text, "You see this once")
    TestRunner:assertEqual(table.concat(rec:texts(), " | "), "Send | Cancel")
    rec:tap("Cancel")
    TestRunner:assertEqual(table.concat(done, ","), "cancel")
    TestRunner:assertEqual(stored._picture_notice_seen, nil, "a Cancel is not an answer")
    up, done = message(stored, pics)
    rec:tap("Send")
    TestRunner:assertEqual(table.concat(done, ","), "go")
    TestRunner:assertTrue(stored._picture_notice_seen and flushed > 0, "written down")
    TestRunner:assertFalse((message(stored, pics)), "and never again")
end)

TestRunner:test("on Ask it is a line of the question, and the notice is not shown after it", function()
    reset({ nearby_text_sharing = "ask" })
    local pics = { records = { picture() }, path = BOOK }
    local _up, done = message(stored, pics)
    local text = titleOf(rec:top())
    has(text, "an image of the part of page 12 you framed")
    has(text, "its words, its drawings")
    hasNot(text, "You see this once")
    TestRunner:assertEqual(table.concat(rec:texts(), " | "), "Allow once | Allow for this book | More… | Cancel")
    rec:tap("Allow once")
    TestRunner:assertEqual(table.concat(done, ","), "go")
    TestRunner:assertTrue(stored._picture_notice_seen, "a reader who was asked has read the same")
    TestRunner:assertTrue(Gates.onceFor(stored, BOOK).nearby_text, "allowed for this request")
end)

TestRunner:test("the words of the page beside a picture are a line of their own", function()
    reset({ nearby_text_sharing = "ask" })
    message(stored, { records = { picture() }, path = BOOK },
        { kinds = { { kind = "nearby_text", required = true } }, amounts = { nearby_text = "the page on screen" } })
    local text = titleOf(rec:top())
    has(text, "• an image of the part of page 12 you framed\n• the page on screen")
end)

TestRunner:test("on Never it is refused, by the setting's name, with a word about pictures", function()
    reset({ nearby_text_sharing = "never" })
    local _up, done = message(stored, { records = { picture() }, path = BOOK })
    TestRunner:assertEqual(table.concat(done, ","), "refused")
    local all = titleOf(rec:top()) .. " " .. tostring(rec:top() and rec:top().text)
    has(all, "An image of a page goes by this setting too.")
end)

TestRunner:test("a picture of another book than the chat's is asked for by its own book, and keeps its Allow once", function()
    reset({ nearby_text_sharing = "ask" })
    local entry = Attachments.makePicture(picture(), "Image: part of page 12", BOOK)
    Attachments.add(entry)
    local pics = PictureMenu.ofMessage(nil, stored)
    TestRunner:assertEqual(pics.path, BOOK)
    local _up, done = message(stored, pics, { path = OTHER })
    rec:tap("Allow once")
    TestRunner:assertEqual(table.concat(done, ","), "go")
    TestRunner:assertEqual(entry.once, "anthropic", "kept with the picture, for that provider")
    TestRunner:assertEqual(stored._data_once, nil, "the chat's own book has no allowance from it")
    TestRunner:assertEqual(#(Attachments.forProvider(Attachments.getList(), stored, "anthropic", ui) or {}), 1, "it goes")
    TestRunner:assertEqual(Attachments.forProvider(Attachments.getList(), stored, "openai", ui), nil, "to that provider alone")
    -- that book's Never holds, whatever was allowed once
    book_values[BOOK] = { koassistant_book_nearby_text = false }
    TestRunner:assertEqual(Attachments.forProvider(Attachments.getList(), stored, "anthropic", ui), nil, "its book's Never")
end)

TestRunner:test("whether a picture could go to anybody: the tool opens on Ask, never on Never", function()
    reset()
    local function usable(features) return (Gates.usableByAny("nearby_text", features, "openai", { path = BOOK, ui = ui })) end
    TestRunner:assertTrue(usable({}))
    TestRunner:assertTrue(usable({ nearby_text_sharing = "ask" }))
    TestRunner:assertFalse(usable({ nearby_text_sharing = "never" }))
    TestRunner:assertTrue(usable({ nearby_text_sharing = "never", trusted_providers = { "ollama" } }), "a trusted provider may have it")
    TestRunner:assertFalse(usable({ nearby_text_sharing = "never", trusted_providers = { "ollama" }, trusted_nearby_text = "never" }))
    book_values = { [BOOK] = { koassistant_book_nearby_text = false } }
    TestRunner:assertFalse(usable({ trusted_providers = { "ollama" } }), "the book's Never is everybody's")
    book_values = {}
end)

--------------------------------------------------------------------------------
print("\n  [a run through the real dispatch]")

local function upvalue(fn, name)
    local i = 1
    while true do
        local n, v = debug.getupvalue(fn, i)
        if not n then return nil end
        if n == name then return v end
        i = i + 1
    end
end
local dispatch = assert(upvalue(Dialogs.executeDirectAction, "handlePredefinedPrompt"), "the dispatch")
local sent, sent_messages, sent_config = 0, nil, nil
local answer                -- what the provider answers (nil: nothing comes back)
BTR.queryWith = function(_query_fn, messages, config, callback)
    sent, sent_messages, sent_config = sent + 1, messages, config
    if answer then callback(true, answer) end
end

local function run(action, features, opts)
    opts = opts or {}
    rec.stack, rec.shown = {}, {}
    sent, sent_messages, sent_config = 0, nil, nil
    local config = { provider = opts.provider or "anthropic", model = opts.model or "claude-opus-5-6",
        provider_settings = {}, features = features }
    dispatch(action, opts.text or features._picture.label, ui, config, nil, plugin, nil, opts.done or function() end)
    return config
end
local function onPicture(more, kind)
    local r = picture(kind)
    local f = { _picture_notice_seen = true, _picture = { label = PictureMenu.label(r), record = r, page = 14, path = BOOK } }
    for k, v in pairs(more or {}) do f[k] = v end
    return f, r
end

TestRunner:test("the picture goes with the message that speaks of it, once", function()
    reset({ _picture_notice_seen = true })
    local f, r = onPicture()
    run(explain, f)
    TestRunner:assertEqual(sent, 1, "sent")
    local with = {}
    for i, m in ipairs(sent_messages) do
        if m.pictures then with[#with + 1] = i end
    end
    TestRunner:assertEqual(#with, 1, "one message carries pictures")
    local msg = sent_messages[with[1]]
    TestRunner:assertEqual(#msg.pictures, 1)
    TestRunner:assertEqual(msg.pictures[1].id, r.id)
    has(msg.content, "The reader picked a part of a page of the text they are reading.")
    has(msg.content, Pictures.STAND_IN, "the prompt speaks of it")
    hasNot(msg.content, "Image: part of page 12", "not by the reader's name for it")
    hasNot(msg.content, "Selected text", "and no text is claimed")
end)

-- The one message with pictures of what was sent, and everything that was said
local function withPicture()
    local found, all = nil, {}
    for _i, m in ipairs(sent_messages) do
        all[#all + 1] = m.content
        if m.pictures then
            TestRunner:assertEqual(found, nil, "one message carries pictures")
            found = m
        end
    end
    return found, table.concat(all, "\n")
end
local function onWord(more, what)
    local record, around, asked = wordPicked(what)
    local f = { _picture_notice_seen = true, _picture = { label = PictureMenu.label(record), record = record, around = around,
        page = 14, path = BOOK } }
    for k, v in pairs(more or {}) do f[k] = v end
    return f, record, asked
end

TestRunner:test("a word goes in its lines, one picture, and the prompt speaks of the word in the box", function()
    reset({ _picture_notice_seen = true })
    local f, record, asked = onWord()
    run(explain, f)
    TestRunner:assertEqual(sent, 1)
    local msg, all = withPicture()
    TestRunner:assertEqual(#msg.pictures .. " " .. msg.pictures[1].lines .. " " .. table.concat(asked, " "), "1 1 2/2")
    TestRunner:assertTrue(msg.pictures[1].id ~= record.id)
    has(msg.content, "The attached picture shows the lines it stands in, with a box drawn around it. Only what is in the box is the passage")
    has(msg.content, "do not quote, translate or explain them", "the other lines are what the text around a selection is")
    has(msg.content, "[the word in the box in the attached picture]")
    hasNot(all, "Image: a word on page 12", "not by the reader's name for it")
    -- by the reader's setting the word alone
    f, record = onWord({ highlight_context_mode = "none" })
    run(explain, f)
    msg = withPicture()
    TestRunner:assertEqual(msg.pictures[1].id, record.id)
    has(msg.content, "[the word in the attached picture]")
    hasNot(msg.content, "box")
    -- one that writes the word out is told to read all that is in the box
    run(Actions.getById("read_as_text"), (onWord()))
    has(withPicture().content, "and the word in the box is the passage this request speaks of. Read it as it is drawn")
end)

-- With a line of the prompt to fill in for the lines ("Word appears in this context: …"),
-- models wrote the reader's own sentence under the entry (B1149)
TestRunner:test("a dictionary on a word: its headword stands for what the picture shows, its context is the picture's alone; Ctx: OFF sends the word alone", function()
    reset({ _picture_notice_seen = true })
    for _i, id in ipairs({ "dictionary", "quick_define" }) do
        local f, record = onWord()
        run(Actions.getById(id), f)
        TestRunner:assertEqual(sent, 1, id)
        local msg, all = withPicture()
        TestRunner:assertEqual(msg.pictures[1].lines, 1, id)
        has(all, "**[that word, as it is printed]**", id .. ": the headword is the model's to read")
        hasNot(all, "appears in this context", id .. ": the picture shows the lines, no line of the prompt speaks of them")
        hasNot(all, Pictures.LINES, id)
        hasNot(all, "Image: a word on page 12", id)
        -- (the window's Ctx button is told that there is a context)
        TestRunner:assertEqual(sent_config.features.dictionary_context, Pictures.LINES, id)
        -- the window's own button
        f, record = onWord({ _dictionary_context_explicit = true, dictionary_context_mode = "none" })
        run(Actions.getById(id), f)
        msg, all = withPicture()
        TestRunner:assertEqual(msg.pictures[1].id, record.id, id .. ", Ctx: OFF")
        TestRunner:assertEqual(sent_config.features.dictionary_context, "", id)
        has(all, "[the word in the attached picture]")
    end
end)

TestRunner:test("on Ask the question names what goes: the word, or the lines it stands in too", function()
    reset({ nearby_text_sharing = "ask" })
    run(explain, (onWord({ nearby_text_sharing = "ask" })))
    TestRunner:assertEqual(sent, 0)
    has(titleOf(rec:top()), "an image of what you picked on page 12, with the lines around it")
    hasNot(titleOf(rec:top()), "everything")
    rec:tap("Cancel")
    run(explain, (onWord({ nearby_text_sharing = "ask", highlight_context_mode = "none" })))
    has(titleOf(rec:top()), "an image of what you picked on page 12")
    hasNot(titleOf(rec:top()), "the lines around it")
    rec:tap("Cancel")
end)

TestRunner:test("nothing around a selection is sent with a picture", function()
    reset({ _picture_notice_seen = true })
    local f = onPicture({ highlight_context_mode = "sentence", _selection_context_window = { before = "WORDS BEFORE. ", after = " WORDS AFTER." } })
    run(explain, f)
    TestRunner:assertEqual(sent, 1)
    for _i, m in ipairs(sent_messages) do hasNot(m.content, "WORDS") end
end)

TestRunner:test("on Ask the run waits for the answer; Cancel sends nothing", function()
    reset({ nearby_text_sharing = "ask" })
    local f = onPicture({ nearby_text_sharing = "ask" })
    run(explain, f)
    TestRunner:assertEqual(sent, 0)
    has(titleOf(rec:top()), "Explain will send to")
    has(titleOf(rec:top()), "an image of the part of page 12 you framed")
    rec:tap("Cancel")
    TestRunner:assertEqual(sent, 0)
    f = onPicture({ nearby_text_sharing = "ask" })
    run(explain, f)
    rec:tap("Allow once")
    TestRunner:assertEqual(sent, 1, "and Allow once sends")
end)

TestRunner:test("the first picture of a reader on Allow is told about, and Run runs", function()
    reset({})
    local f = onPicture()
    f._picture_notice_seen = nil
    run(explain, f)
    TestRunner:assertEqual(sent, 0)
    TestRunner:assertEqual(table.concat(rec:texts(), " | "), "Run | Cancel")
    rec:tap("Run")
    TestRunner:assertEqual(sent, 1)
end)

TestRunner:test("on Never the run is refused", function()
    reset({ nearby_text_sharing = "never" })
    run(explain, (onPicture({ nearby_text_sharing = "never" })))
    TestRunner:assertEqual(sent, 0)
    TestRunner:assertTrue(#rec.shown > 0, "and the reader is told")
end)

TestRunner:test("a model that reads none is asked about before anything else", function()
    reset({ nearby_text_sharing = "ask" })
    local f = onPicture({ nearby_text_sharing = "ask" })
    run(explain, f, { provider = "zai", model = "glm-5.2" })
    has(titleOf(rec:top()), "glm-5.2 does not read images")
    rec:tap("Send it anyway")
    has(titleOf(rec:top()), "Explain will send to", "then the question about the data")
    rec:tap("Allow once")
    TestRunner:assertEqual(sent, 1)
end)

TestRunner:test("the model kept for what is picked from a page gets the run, and is the one the question names (B1100)", function()
    local kept = { provider = "openai", model = "gpt-5.5" }
    reset({ _picture_notice_seen = true, picture_model = kept })
    run(explain, (onPicture({ picture_model = kept })))
    TestRunner:assertEqual(sent .. " " .. sent_config.provider .. "/" .. sent_config.model, "1 openai/gpt-5.5")
    TestRunner:assertEqual(sent_config.features._run_model.model, "gpt-5.5", "and the replies of its chat")
    TestRunner:assertEqual(#(withPicture()).pictures, 1)
    -- a run about words is the reader's own model's
    run(explain, { picture_model = kept }, { text = "a passage of words" })
    TestRunner:assertEqual(sent .. " " .. sent_config.provider, "1 anthropic")
    -- on Ask: whom the picture goes to
    reset({ nearby_text_sharing = "ask", picture_model = kept })
    run(explain, (onPicture({ nearby_text_sharing = "ask", picture_model = kept })))
    has(titleOf(rec:top()), "Explain will send to openai:")
    rec:tap("Cancel")
    -- a model of the reader's that reads none is no hindrance any more
    reset({ _picture_notice_seen = true, picture_model = kept })
    run(explain, (onPicture({ picture_model = kept })), { provider = "zai", model = "glm-5.2" })
    TestRunner:assertEqual(sent .. " " .. #rec.shown, "1 0", "nothing is asked")
end)

TestRunner:test("an attached picture rides in a message of its own after the action's", function()
    reset({ _picture_notice_seen = true })
    local r = picture("page", "7")
    Attachments.add(Attachments.makePicture(r, "Image: page 7", BOOK))
    local f = { _picture_notice_seen = true, _attachments_active = true }
    run(explain, f, { text = "a passage of words" })
    TestRunner:assertEqual(sent, 1)
    local last = sent_messages[#sent_messages]
    TestRunner:assertEqual(last.pictures and last.pictures[1].id, r.id)
    has(last.content, "[Attached as a picture: a whole page of the text the reader is reading]")
    local all = {}
    for _i, m in ipairs(sent_messages) do all[#all + 1] = m.content end
    has(table.concat(all, "\n"), "a passage of words", "the passage is still the words")
end)

TestRunner:test("an attached picture of another book is asked for by itself, by its own book, before the run", function()
    local function attach()
        local r = picture()
        Attachments.add(Attachments.makePicture(r, "Image: part of page 12", OTHER))
        return r
    end
    local function start()
        local f = { nearby_text_sharing = stored.nearby_text_sharing, _picture_notice_seen = true, _attachments_active = true }
        run(explain, f, { text = "a passage of words" })
        return f
    end
    -- Ask: the picture's line alone; Allow once stays with the picture
    reset({ nearby_text_sharing = "ask", _picture_notice_seen = true })
    local r = attach()
    start()
    TestRunner:assertEqual(sent, 0, "nothing before the answer")
    has(titleOf(rec:top()), "an image of the part of page 12 you framed")
    rec:tap("Cancel")
    TestRunner:assertEqual(sent, 0, "Cancel sends nothing")
    TestRunner:assertEqual(#(Attachments.getList() or {}), 1, "and the picture is still attached")
    local f = start()
    rec:tap("Allow once")
    TestRunner:assertEqual(sent, 1, "sent, and asked once")
    TestRunner:assertEqual(f._data_once, nil, "the run's own book was given no allowance")
    local last = sent_messages[#sent_messages]
    TestRunner:assertEqual(last.pictures and last.pictures[1].id, r.id)
    -- its own book's Never: refused, though this book and all books allow it
    reset({ _picture_notice_seen = true })
    attach()
    book_values[OTHER] = { koassistant_book_nearby_text = false }
    start()
    TestRunner:assertEqual(sent, 0, "the other book's Never")
    has(titleOf(rec:top()), "An image of a page goes by this setting too.")
    -- its own book's Allow: nothing is asked, whatever this book says
    reset({ nearby_text_sharing = "ask", _picture_notice_seen = true })
    attach()
    book_values[OTHER] = { koassistant_book_nearby_text = true }
    start()
    TestRunner:assertEqual(sent, 1, "the other book's Allow")
end)

TestRunner:test("an action that searches the book first searches with the model picked for the picture", function()
    reset({ _picture_notice_seen = true })
    local saved_allowed, saved_gather = BTR.smartRetrievalAllowed, BTR.gatherForAction
    local gathered
    BTR.smartRetrievalAllowed = function() return true end
    BTR.gatherForAction = function(opts) gathered = opts end
    local looks_up = { id = "custom_looks_up", text = "Look it up", prompt = "Look up {highlighted_text}.",
        context = "highlight", enabled = true, smart_retrieval = true }
    local function direct(f)
        rec.stack, rec.shown = {}, {}
        gathered = nil
        Dialogs.executeDirectAction(ui, looks_up, f._picture.label,
            { provider = "zai", model = "glm-5.2", provider_settings = {}, features = f }, plugin)
    end
    local ok, err = pcall(function()
        local f, r = onPicture()
        direct(f)
        TestRunner:assertEqual(gathered, nil, "nothing is searched before the question")
        has(titleOf(rec:top()), "glm-5.2 does not read images")
        f, r = onPicture()
        f._picture.target = { provider = "anthropic", model = "claude-opus-5-6" }
        direct(f)
        TestRunner:assertTrue(gathered ~= nil, "searched")
        TestRunner:assertEqual(gathered.config.provider, "anthropic")
        TestRunner:assertEqual(gathered.config.model, "claude-opus-5-6")
        TestRunner:assertEqual(gathered.pictures and gathered.pictures[1].id, r.id, "and it is shown the picture")
        has(gathered.passage, "The reader picked a part of a page")
        TestRunner:assertEqual(gathered.passage_page, 14, "with its page in the document (not the number the reader sees)")
        -- on Ask the question comes before the search, which is shown the picture
        reset({ nearby_text_sharing = "ask" })
        local function asked()
            local ask = onPicture({ nearby_text_sharing = "ask" })
            ask._picture.target = { provider = "anthropic", model = "claude-opus-5-6" }
            direct(ask)
            TestRunner:assertEqual(gathered, nil, "nothing is searched before the answer")
            has(titleOf(rec:top()), "an image of the part of page 12 you framed")
        end
        asked()
        rec:tap("Cancel")
        TestRunner:assertEqual(gathered, nil, "Cancel searches nothing")
        asked()
        rec:tap("Allow once")
        TestRunner:assertEqual(gathered and gathered.pictures and #gathered.pictures, 1, "Allow once searches")
        sent = 0
        gathered.on_complete("what the search found", { tool_calls = 1, trace = {} })
        TestRunner:assertEqual(sent, 1, "and the run asks nothing more")
    end)
    BTR.smartRetrievalAllowed, BTR.gatherForAction = saved_allowed, saved_gather
    if not ok then error(err, 0) end
end)

-- The search is no dispatch: nothing behind it asks again, so what is asked
-- about the other book's picture is no go for it
TestRunner:test("with a picture of another book attached, a run that searches this one still asks for its text first", function()
    local saved_gather, gathered = BTR.gatherForAction, 0
    BTR.gatherForAction = function(opts)
        gathered = gathered + 1
        opts.on_complete("THE PASSAGES", { tool_calls = 1, trace = {} })
    end
    local looks_up = { id = "custom_looks_up", text = "Look it up", context = "highlight", enabled = true,
        prompt = "Look up {highlighted_text}.\n{document_context_section}", source_selection = true, use_book_text = true }
    local function start(saved)
        reset(saved)
        sent, gathered = 0, 0
        Attachments.add(Attachments.makePicture(picture(), "Image: part of page 12", OTHER))
        local features = { _attachments_active = true }
        for k, v in pairs(saved) do features[k] = v end
        local config = { provider = "anthropic", model = "claude-opus-5-6", provider_settings = {}, features = features }
        Dialogs.runWithSource({ action = looks_up, action_id = looks_up.id, text = "a passage of words", ui = ui,
            plugin = plugin, config = config, book = BOOK,
            run = function() dispatch(looks_up, "a passage of words", ui, config, nil, plugin, nil, function() end) end,
        }, { source = "smart_retrieval", scope = "full" })
    end
    -- the answer to what comes first, and then this book's own question
    local function thenAsksForThisBook(first)
        TestRunner:assertEqual(gathered, 0)
        rec:tap(first)
        TestRunner:assertEqual(gathered, 0, "nothing is looked up on the answer about the other book")
        has(titleOf(rec:top()), "the passages it looks up in this book")
    end
    local ok, err = pcall(function()
        -- the picture is on Ask: its own question comes first
        start({ nearby_text_sharing = "ask" })
        has(titleOf(rec:top()), "an image of the part of page 12 you framed")
        thenAsksForThisBook("Allow once")
        rec:tap("Allow once")
        TestRunner:assertEqual(gathered, 1, "looked up")
        TestRunner:assertEqual(sent, 1, "and nothing is asked after the search")
        -- on Allow, as shipped: the notice that is shown once
        start({})
        TestRunner:assertEqual(table.concat(rec:texts(), " | "), "Run | Cancel")
        thenAsksForThisBook("Run")
        rec:tap("Cancel")
        TestRunner:assertEqual(gathered + sent, 0, "a Cancel there: no search, nothing sent")
        TestRunner:assertEqual(#(Attachments.getList() or {}), 1, "and the picture is still attached")
    end)
    BTR.gatherForAction = saved_gather
    if not ok then error(err, 0) end
end)

TestRunner:test("Translate on a picture is a model's work, whoever translates words", function()
    reset({ _picture_notice_seen = true })
    run(Actions.getById("translate"), (onPicture({ translate_engine = "google" })))
    TestRunner:assertEqual(sent, 1, "a request to the model")
    TestRunner:assertEqual(sent_config and sent_config.provider, "anthropic")
end)

TestRunner:test("Read as Text answers in the popup as shipped, whatever list the reader made for the others; a whole page has its window", function()
    reset({ _picture_notice_seen = true })
    local read = Actions.getById("read_as_text")
    -- what a page has beside its lines goes along (B1119: left out by models that were not told)
    for _i, said in ipairs({ "a note in the margin", "a note under the text", "as a raised digit", "only where one is printed" }) do
        TestRunner:assertTrue(read.prompt:find(said, 1, true) ~= nil, said)
    end
    local function inPopup(action, kind, more)
        run(action, (onPicture(more, kind)))
        TestRunner:assertEqual(sent, 1, action.id .. " " .. kind)
        return sent_config.features._minimal_popup_eligible == true
    end
    TestRunner:assertTrue(inPopup(read, "area"))
    TestRunner:assertTrue(inPopup(read, "area", { minimal_popup_actions = { "translate" } }), "a list made before it came")
    TestRunner:assertFalse(inPopup(read, "area", { picture_popup_actions = {} }), "the reader took it off")
    TestRunner:assertFalse(inPopup(read, "area", { minimal_popup_mode = "off" }), "the view is off")
    TestRunner:assertFalse(inPopup(read, "page"), "all of a page")
    TestRunner:assertFalse(inPopup(Actions.getById("explain_figure"), "area"), "Explain Figure in its window")
    TestRunner:assertTrue(inPopup(Actions.getById("explain_figure"), "area", { picture_popup_actions = { "explain_figure" } }))
end)

TestRunner:test("a whole page's translation opens the translate window, a part's may stay in the popup", function()
    reset({ _picture_notice_seen = true })
    local popup = { minimal_popup_mode = "on" }
    local Constants = require("koassistant.core.constants")
    local saved = Constants.answersInPopup
    Constants.answersInPopup = function() return true end
    local function eligible(action, kind)
        run(action, (onPicture(popup, kind)))
        TestRunner:assertEqual(sent, 1, action.id .. " " .. kind)
        return sent_config.features._minimal_popup_eligible == true
    end
    local translate = Actions.getById("translate")
    local area, page, other = eligible(translate, "area"), eligible(translate, "page"), eligible(explain, "page")
    Constants.answersInPopup = saved
    TestRunner:assertTrue(area, "a part")
    TestRunner:assertFalse(page, "a page: as Translate Page")
    TestRunner:assertTrue(other, "another action stays where the reader keeps it")
end)

--------------------------------------------------------------------------------
print("\n  [a reply]")

local function reply(history, features, model)
    local done = {}
    local up = PictureMenu.beforeReply(plugin, { history = history, features = features, provider = model and "zai" or "anthropic",
        model = model or "claude-opus-5-6", path = BOOK, ui = ui,
        on_cancel = function() done[#done + 1] = "cancel" end,
        pick = function(p, m) done[#done + 1] = "pick " .. p .. "/" .. m end,
        again = function() done[#done + 1] = "again" end }, function() done[#done + 1] = "go" end)
    return up, done
end
local function chat(record)
    local h = MessageHistory:new(nil, "Explain")
    h:addUserMessage("the request", true, { record })
    h:addAssistantMessage("an answer", "m")
    h:addUserMessage("a question")
    return h
end

TestRunner:test("a reply without a new picture asks nothing; what is left behind is said once per model", function()
    reset({ _picture_notice_seen = true })
    local h = chat(picture())
    TestRunner:assertFalse((reply(h, stored)))
    TestRunner:assertEqual(#rec.shown, 0, "the picture goes again: nothing to say")
    TestRunner:assertFalse((reply(h, stored, "glm-5.2")))
    has(titleOf(rec:top()), "glm-5.2 does not read images: the one from earlier in this chat is not sent to it.")
    reply(h, stored, "glm-5.2")
    TestRunner:assertEqual(#rec.shown, 1, "once")
    -- a picture of an earlier session
    h = chat({ id = "1x1-1", mime = "image/png", w = 1, h = 1, kind = "area" })
    TestRunner:assertFalse((reply(h, stored)))
    has(titleOf(rec:top()), "is no longer there, so it is not sent again")
end)

TestRunner:test("a picture of an earlier session is brought back for a model that reads it, and then goes", function()
    reset({ _picture_notice_seen = true })
    local ChatPictures = require("koassistant.chat.chat_pictures")
    local saved_bring, brought = ChatPictures.bring, {}
    ChatPictures.bring = function(records, path, reader)
        brought[#brought + 1] = #records .. " of " .. path .. (reader == ui and ", the reader" or "")
        for _idx, record in ipairs(records) do
            if record.kept then Pictures.restore(record, "\137PNG kept", "image/png") end
        end
    end
    local h = chat({ id = "1x1-7", mime = "image/png", w = 1, h = 1, kind = "area", kept = true })
    reply(h, stored, "glm-5.2")
    local for_none, said_none = #brought, titleOf(rec:top())
    reset({ _picture_notice_seen = true })
    TestRunner:assertFalse((reply(h, stored)))
    local after, shown = table.concat(brought, "; "), #rec.shown
    local goes = Pictures.has(h:getMessages()[1].pictures[1])
    h = chat({ id = "1x1-8", mime = "image/png", w = 1, h = 1, kind = "page", kept = false })
    reply(h, stored)
    ChatPictures.bring = saved_bring
    TestRunner:assertEqual(for_none, 0, "not for one that reads none")
    has(said_none, "glm-5.2 does not read images")
    TestRunner:assertEqual(after, "1 of " .. BOOK .. ", the reader")
    TestRunner:assertTrue(goes and shown == 0, "nothing to say: it goes again")
    has(titleOf(rec:top()), "The image from earlier in this chat is no longer there, so it is not sent again.")
end)

TestRunner:test("a new picture with a reply: the model first, then the reader's setting", function()
    reset({ nearby_text_sharing = "ask" })
    Attachments.add(Attachments.makePicture(picture(), "Image: part of page 12", BOOK))
    local h = chat(picture())
    local up, done = reply(h, stored, "glm-5.2")
    TestRunner:assertTrue(up)
    has(titleOf(rec:top()), "glm-5.2 does not read images")
    rec:tap("Send it anyway")
    TestRunner:assertEqual(table.concat(done, ","), "again", "the reply starts over")
    up, done = reply(h, stored, "glm-5.2")
    TestRunner:assertTrue(up)
    has(titleOf(rec:top()), "Reply will send to")
    rec:tap("Allow once")
    TestRunner:assertEqual(table.concat(done, ","), "go")
end)

TestRunner:test("a picture of a message that got no answer is still to be read", function()
    reset({ _picture_notice_seen = true })
    local h = MessageHistory:new(nil, "Chat")
    h:addUserMessage("an attachment", true, { picture() })
    h:addUserMessage("a question")
    local up = reply(h, stored, "glm-5.2")
    TestRunner:assertTrue(up, "the model question comes for it")
    rec:tap("Cancel")
end)

-- The window a chat is shown in, made by the plugin's real code with the
-- window itself left out: what stands in for it is the table it is made from.
local showResponse = assert(upvalue(Dialogs.executeDirectAction, "showResponseDialog"), "the chat window")
local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
local function chatWindow(history, config)
    local saved_new = ChatGPTViewer.new
    local window
    ChatGPTViewer.new = function(_class, o)
        o.update = o.update or function() end
        window = o
        return o
    end
    local ok, err = pcall(showResponse, "Explain", history, "a passage", function() end, config, BOOK, plugin,
        { title = "B" }, nil, ui)
    ChatGPTViewer.new = saved_new
    _G.ActiveChatViewer = nil
    if not ok then error(err, 0) end
    return window
end

TestRunner:test("what goes with a reply joins the chat's record of what it was given", function()
    reset({ _picture_notice_seen = true })
    local h = MessageHistory:new(nil, "Explain")
    h:addUserMessage("the request", true)
    h:addAssistantMessage("an answer", "m")
    h.data_kinds, h.provider = { "book_text" }, "anthropic"
    local config = { provider = "anthropic", model = "claude-opus-5-6", provider_settings = {}, features = stored }
    local window = chatWindow(h, config)
    local r = picture()
    Attachments.add(Attachments.makePicture(r, "Image: part of page 12", BOOK))
    sent, answer = 0, nil
    window.onAskQuestion(window, "And this?")
    TestRunner:assertEqual(sent, 1, "sent")
    TestRunner:assertEqual(table.concat(h.data_kinds, ","), "book_text,nearby_text")
    TestRunner:assertEqual(#(Attachments.getList() or {}), 0, "and it goes once")
    local with = sent_messages[#sent_messages - 1]
    TestRunner:assertEqual(with.pictures and with.pictures[1].id, r.id, "before the question")
    has(sent_messages[#sent_messages].content, "And this?")
    -- a reply with nothing attached adds nothing
    window.onAskQuestion(window, "And then?")
    TestRunner:assertEqual(table.concat(h.data_kinds, ","), "book_text,nearby_text")
end)

--------------------------------------------------------------------------------
print("\n  [a chat's pictures in its window]")

local EMPTY = { features = {} }

TestRunner:test("the window names what was attached: under the question, or above the answer to an action", function()
    local h = MessageHistory:new("sys", "Explain")
    h:addUserMessage("the request", true, { picture() })
    h:addAssistantMessage("an answer", "m")
    local text = h:createResultText("Image: part of page 12", EMPTY)
    local _t, times = text:gsub("Image:", "")
    TestRunner:assertEqual(times, 1, "the passage's own line, and no second one")
    h:addUserMessage("an attachment", true, { picture("page", "14"), picture("item", "15") })
    h:addUserMessage("And these?")
    h:addAssistantMessage("a second answer", "m")
    has(h:createResultText("Image: part of page 12", EMPTY),
        "▶ User:\n\nImage: page 14\n\nImage on page 15\n\nAnd these?\n\n")
    h = MessageHistory:new("sys", "Explain")
    h:addUserMessage("the request", true)
    h:addUserMessage("an attachment", true, { picture() })
    h:addAssistantMessage("an answer", "m")
    has(h:createResultText("a passage", EMPTY), "\n\nImage: part of page 12\n\n◉ KOAssistant:\n\nan answer")
    -- without a system prompt the opening message is the first
    h = chat(picture())
    h:addAssistantMessage("a second answer", "m")
    hasNot(h:createResultText("words", EMPTY), "Image:", "named by the caller, above")
end)

-- A chat's window as far as its pictures ask
local function windowOf(history, more)
    local w = { _message_history = history, _ui = ui, ownerPath = function() return BOOK end }
    for k, v in pairs(more or {}) do w[k] = v end
    return setmetatable(w, { __index = ChatGPTViewer })
end

TestRunner:test("each picture's line is a link to it; the same words in a sentence are not", function()
    -- (the window's links, as far as a picture's line asks: name_links.lua)
    local targets = {}
    local links = { link = function(_self, words, to)
        targets[#targets + 1] = to
        return "<" .. words .. "|" .. #targets .. ">"
    end }
    local first, second = picture(), picture()
    local h = MessageHistory:new("sys", "Explain")
    h:addUserMessage("the request", true, { first })
    h:addAssistantMessage("The line \"Image: part of page 12\" is no picture.", "m")
    h:addUserMessage("an attachment", true, { second })
    h:addUserMessage("And this?")
    h:addAssistantMessage("a second answer", "m")
    local w = windowOf(h)
    local text = w:_linkPictures(h:createResultText("Image: part of page 12", EMPTY), links)
    TestRunner:assertEqual(text:find("<Image: part of page 12|1>\n\n", 1, true), 1)
    has(text, "\"Image: part of page 12\" is no picture")
    has(text, "▶ User:\n\n<Image: part of page 12|2>\n\nAnd this?", "the second picture's own")
    local opened = {}
    w.showPictures = function(_self, record) opened[#opened + 1] = record end
    w:_openOwnLink(targets[2])
    w:_openOwnLink(targets[1])
    TestRunner:assertTrue(#opened == 2 and opened[1] == second and opened[2] == first)
    -- the translate window begins with its mark
    h = MessageHistory:new("sys", "Translate")
    h:addUserMessage("the request", true, { first })
    h:addAssistantMessage("Il était une fois", "m")
    has(windowOf(h):_linkPictures(h:createTranslateViewText("Image: part of page 12", false), links),
        "▶ <Image: part of page 12|3>\n\n---")
end)

TestRunner:test("a picture that can't be had is named and is no link", function()
    local h = MessageHistory:new("sys", "Explain")
    h:addUserMessage("the request", true, { { id = "1x1-9", mime = "image/png", kind = "page", page = "12", kept = false } })
    h:addAssistantMessage("an answer", "m")
    local w = windowOf(h)
    local text = h:createResultText("Image: page 12", EMPTY)
    TestRunner:assertEqual(w:_linkPictures(text), text)
    TestRunner:assertEqual(#w:_chatPictures(), 0)
    TestRunner:assertEqual(windowOf(nil):_linkPictures(text), text, "a window without a chat")
    TestRunner:assertEqual(w:_linkPictures(nil), nil)
end)

TestRunner:test("Show Picture: grey on the row and no row of More… without one, and it opens them all", function()
    local function button(w)
        for _idx, entry in ipairs(w:_chatExtraButtons()) do if entry.id == "show_picture" then return entry end end
    end
    local h = MessageHistory:new("sys", "Explain")
    h:addUserMessage("the request", true)
    h:addAssistantMessage("an answer", "m")
    local none = button(windowOf(h))
    TestRunner:assertTrue(none.enabled_func() == false and none.menu_when() == false)
    h:addUserMessage("an attachment", true, { picture(), picture("page") })
    local w = windowOf(h)
    local some = button(w)
    TestRunner:assertTrue(some.enabled_func() and some.menu_when())
    local opened
    local saved_view = PictureMenu.view
    PictureMenu.view = function(records, path, reader) opened = #records .. " of " .. path .. (reader == ui and ", the reader" or "") end
    some.callback()
    PictureMenu.view = saved_view
    TestRunner:assertEqual(opened, "2 of " .. BOOK .. ", the reader")
end)

TestRunner:test("they fill the screen in KOReader's viewer, one or all; a gone one is said", function()
    standIn("ui/renderimage", { renderImageData = function(_self, data, size) return { data = data, size = size } end })
    local views = {}
    standIn("ui/widget/imageviewer", { new = function(_class, o) views[#views + 1] = o return o end })
    reset()
    local one, two = picture(), picture("page", "14")
    PictureMenu.view({ one }, BOOK, ui)
    TestRunner:assertEqual(views[1].image.data, Pictures.get(one))
    TestRunner:assertEqual(views[1].title_text, "Part of page 12")
    PictureMenu.view({ one, two }, BOOK, ui)
    TestRunner:assertEqual(#views[2].image, 2, "a list, drawn when it is turned to")
    TestRunner:assertEqual(views[2].image[2]().data, Pictures.get(two))
    TestRunner:assertTrue(views[2].image.image_disposable == true)
    TestRunner:assertEqual(views[2].title_text, "Images in this chat")
    PictureMenu.view({ { id = "1x1-10", kind = "area" } }, BOOK, ui)
    TestRunner:assertEqual(#views, 2)
    has(titleOf(rec:top()), "This image can't be shown any more")
end)

--------------------------------------------------------------------------------
print("\n  [the menu and the ways in]")

TestRunner:test("what is made for a picture is on this menu alone, and an action that cannot take a picture is not", function()
    local service = ActionService:new({ readSetting = function() return nil end, saveSetting = function() end, flush = function() end })
    service:init()
    for _i, id in ipairs({ "read_as_text", "explain_figure" }) do
        TestRunner:assertTrue(service:getAction("highlight", id) ~= nil, "the menu finds it: " .. id)
        for _k, a in ipairs(service:getAllActions("highlight", true)) do
            TestRunner:assertTrue(a.id ~= id, "in no list of actions: " .. id)
        end
    end
    for _i, id in ipairs({ "dictionary", "quick_define", "deep", "wiki" }) do
        local a = Actions.getById(id)
        if a then TestRunner:assertFalse(ActionService.takesPicture(a), id) end
    end
    for _i, id in ipairs({ "translate", "explain", "quick_explain", "read_as_text", "explain_figure" }) do
        TestRunner:assertTrue(ActionService.takesPicture(Actions.getById(id)), id)
    end
    -- what looks a word up can, where the picture is of a word or a few
    for _i, case in ipairs({ { 1, true }, { 5, true }, { 6, false } }) do
        for _k, id in ipairs({ "dictionary", "quick_define", "deep", "wiki" }) do
            local a = Actions.getById(id)
            if a then TestRunner:assertEqual(ActionService.takesPicture(a, { words = case[1] }), case[2], id .. " on " .. case[1]) end
        end
    end
    TestRunner:assertFalse(ActionService.takesPicture({ id = "x", context = "highlight", local_handler = "wikipedia" }, { words = 1 }))
    -- what draws what the words tell can, where there are words: a few, a passage, all of
    -- a page, and not one word alone (B1102)
    for _i, case in ipairs({ { { words = 1, unit = "word" }, false }, { { words = 2 }, true }, { { words = 40 }, true }, { { kind = "page" }, true },
            { { unit = "formula" }, false }, { { unit = "figure" }, false }, { { kind = "area" }, false }, { { kind = "item" }, false } }) do
        TestRunner:assertEqual(ActionService.takesPicture(Actions.getById("image_gen"), case[1]), case[2], "Generate Image, case " .. _i)
    end
    TestRunner:assertFalse(ActionService.takesPicture(Actions.getById("image_gen")))
end)

TestRunner:test("the menu's list is the highlight menu's, then Read as Text; on a figure the two that are made for it come first", function()
    local service, off = { asked = nil }, {}
    local list = { "translate", "dictionary", "explain" }
    function service:getHighlightMenuActionObjects(has_book, file)
        self.asked = tostring(has_book) .. " " .. tostring(file)
        local actions = {}
        for i, id in ipairs(list) do actions[i] = id == "explain" and explain or Actions.getById(id) end
        return actions
    end
    function service:getAction(_ctx, id) local a = Actions.getById(id) a.enabled = not off[id] return a end
    plugin.action_service = service
    local function ids(record)
        local list = {}
        for _i, a in ipairs(PictureMenu.actions(plugin, record)) do list[#list + 1] = a.id end
        return table.concat(list, ",")
    end
    TestRunner:assertEqual(ids(picture("page")), "translate,explain,read_as_text", "a whole page")
    TestRunner:assertEqual(ids(picture("area", "12", { unit = "paragraph", words = 40 })), "translate,explain,read_as_text")
    TestRunner:assertEqual(ids(picture("area", "12", { words = 40 })), "translate,explain,read_as_text", "a frame around nothing but words")
    TestRunner:assertEqual(ids(picture("area", "12", { unit = "formula" })), "translate,explain,read_as_text")
    TestRunner:assertEqual(ids(picture("area", "12", { unit = "word", words = 1 })), "translate,dictionary,explain,read_as_text", "a word can be looked up")
    for _i, record in ipairs({ picture("area", "12", { unit = "figure" }), picture(), picture("item") }) do
        TestRunner:assertEqual(ids(record), "explain_figure,read_as_text,translate,explain", record.unit or record.kind)
    end
    off.explain_figure = true
    TestRunner:assertEqual(ids(picture("item")), "read_as_text,translate,explain", "one that is switched off is left out")
    off.explain_figure, off.read_as_text = nil, true
    TestRunner:assertEqual(ids(picture("page")), "translate,explain")
    off.read_as_text = nil
    ids(picture("item"))    -- (the shipped actions are on again for the tests that follow)
    TestRunner:assertEqual(service.asked, "true " .. BOOK)

    -- the buttons of the highlight menu that are no action: the model's, Quick
    -- Answer's and Chat/Action have their place here too, where the reader has them
    list = { "model_switch", "quick_switch", "translate", "page_select", "explain", "image_gen", "add_to_notebook", "selection_chat" }
    local PAGE, FIGURE = picture("page"), picture("item")
    TestRunner:assertEqual(ids(PAGE), "model_switch,quick_switch,translate,explain,image_gen,read_as_text,selection_chat")
    TestRunner:assertEqual(ids(FIGURE), "model_switch,quick_switch,explain_figure,read_as_text,translate,explain,selection_chat")
    list = { "selection_chat", "translate", "model_switch", "explain" }
    TestRunner:assertEqual(ids(PAGE), "selection_chat,translate,model_switch,explain,read_as_text", "in the reader's order")
    TestRunner:assertEqual(ids(FIGURE), "explain_figure,read_as_text,selection_chat,translate,model_switch,explain")
    list = { "translate" }
    TestRunner:assertEqual(ids(PAGE), "translate,read_as_text", "Chat/Action taken out of the list is not here either")
    list = { "model_switch" }
    TestRunner:assertEqual(ids(FIGURE), "model_switch,explain_figure,read_as_text")
end)

-- The picture menu over a picking screen that counts what is done to it; `more` = what
-- else that screen has (a page of the book itself: page_hold.lua)
local function menuOn(actions, record, what, more)
    reset({ _picture_notice_seen = true })
    plugin.action_service = {
        getHighlightMenuActionObjects = function() return actions end,
        getAction = function(_s, _ctx, id) local a = Actions.getById(id) if a then a.enabled = true end return a end,
    }
    local picker = { closed = 0, chosen = {} }
    function picker:close() self.closed = self.closed + 1 end
    function picker:choose(choice) self.chosen[#self.chosen + 1] = choice end
    for k, v in pairs(more or {}) do picker[k] = v end
    local bb = { freed = 0 }
    function bb:free() self.freed = self.freed + 1 end
    local pick = { record = record, bb = bb, page = 14, what = what }
    PictureMenu.show(plugin, pick, picker)
    return picker, bb, pick
end
local function wordChoices()
    local list = { { unit = "word" }, { unit = "line" }, { unit = "paragraph" }, { unit = "figure" } }
    for _i, choice in ipairs(list) do choice.choices = list end
    return list
end

TestRunner:test("the menu of a word: what else the tap can mean, the actions, KOReader's dictionary, and the door to the list", function()
    local choices = wordChoices()
    local record = wordPicked()
    local picker, bb = menuOn({ explain, Actions.getById("dictionary"), Actions.getById("xray_lookup"), Actions.getById("selection_chat") },
        record, choices[1])
    TestRunner:assertEqual(titleOf(rec:top()), "Word on page 12")
    local rows = {}
    for i, row in ipairs(rec:top().buttons) do
        local texts = {}
        for k, b in ipairs(row) do texts[k] = b.text end
        rows[i] = table.concat(texts, " | ")
    end
    TestRunner:assertEqual(rows[1], "● Word | ○ Line | ○ Paragraph | ○ Figure")
    TestRunner:assertEqual(rows[#rows - 3], "Chat/Action | Open KOReader's dictionary")
    TestRunner:assertEqual(rows[#rows - 2], "Copy", "(it is no passage of the book here)")
    TestRunner:assertEqual(rows[#rows - 1], "", "a double line")
    TestRunner:assertEqual(rows[#rows], "Choose and Sort Actions…")
    local all = table.concat(rows, " | ")
    for _i, name in ipairs({ "Explain", "Dictionary", "Look up in X-Ray", "Read as Text", "Chat/Action" }) do has(all, name) end
    -- the one that is picked stays, another one takes its place
    rec:tap("● Word")
    TestRunner:assertEqual(#rec.stack .. " " .. #picker.chosen .. " " .. bb.freed, "1 0 0")
    rec:tap("○ Paragraph")
    TestRunner:assertEqual(#rec.stack .. " " .. #picker.chosen .. " " .. bb.freed, "0 1 1")
    TestRunner:assertEqual(picker.chosen[1], choices[3])
    TestRunner:assertFalse(Pictures.has(record), "the word's picture is gone")
    TestRunner:assertEqual(picker.closed .. " " .. tostring(picker.over), "0 nil", "the page stays")
end)

TestRunner:test("a formula: the sign that was touched can be taken instead; it is no word for a dictionary", function()
    local list = { { unit = "word" }, { unit = "formula" } }
    for _i, choice in ipairs(list) do choice.choices = list end
    menuOn({ explain, Actions.getById("dictionary"), Actions.getById("xray_lookup") }, picture("area", "12", { unit = "formula" }), list[2])
    TestRunner:assertEqual(titleOf(rec:top()), "Formula on page 12")
    local all = table.concat(rec:texts(), " | ")
    has(all, "○ Word | ● Formula")
    hasNot(all, "ictionary")
    has(all, "Explain")
end)

TestRunner:test("the model's button and Quick Answer's: the menu stays, and its buttons say what a tap does now", function()
    local ModelSwitch = require("koassistant.ui.model_switch")
    local BookSettings = require("koassistant.books.book_settings")
    local model = "m-1"
    local saved = { ModelSwitch.show, plugin.getCurrentModel, plugin._openBookDS, BookSettings.toggleQuickAnswer, ActionService.tapIndicatorOpts }
    local changed
    ModelSwitch.show = function(_plugin, on_switched) changed = on_switched end
    plugin.getCurrentModel = function() return model end
    plugin._openBookDS = function() return nil end
    BookSettings.toggleQuickAnswer = function()
        stored.quick_answer_default = not stored.quick_answer_default
        return true
    end
    ActionService.tapIndicatorOpts = function(_plugin, features) return { quick_on = features.quick_answer_default == true, usable = {} } end
    local ok, err = pcall(function()
        local record = picture("page")
        local picker, bb = menuOn({ Actions.getById("model_switch"), Actions.getById("quick_switch"), explain, Actions.getById("selection_chat") }, record)
        stored.enable_data_access_indicators = true
        local menu = rec:top()
        function menu:getButtonById(id)
            for _i, row in ipairs(self.buttons) do
                for _k, b in ipairs(row) do
                    if b.id == id then
                        b.setText = b.setText or function(this, text) this.text = text end
                        return b
                    end
                end
            end
        end
        has(table.concat(rec:texts(), " | "), "Model: m-1 | Quick Answer: Off | Explain | ")
        rec:tap("Quick Answer: Off")
        has(table.concat(rec:texts(menu), " | "), "Model: m-1 | Quick Answer: On | Explain " .. ActionService.MARKS.quick .. " | ")
        rec:tap("Model: m-1")
        model = "m-2"
        changed()
        has(table.concat(rec:texts(menu), " | "), "Model: m-2 | Quick Answer: On | ")
        TestRunner:assertTrue(rec:top() == menu and picker.closed == 0 and bb.freed == 0 and Pictures.has(record), "nothing is closed, the pick is kept")
        -- the model kept for picks alone (B1100): the button says it at once
        ModelSwitch.keepForPictures(plugin, { provider = "openai", model = "small" })
        changed()
        has(table.concat(rec:texts(menu), " | "), "Model: small | Quick Answer: On | ")
    end)
    ModelSwitch.show, plugin.getCurrentModel, plugin._openBookDS, BookSettings.toggleQuickAnswer, ActionService.tapIndicatorOpts =
        saved[1], saved[2], saved[3], saved[4], saved[5]
    if not ok then error(err, 0) end
end)

TestRunner:test("a passage has no other meaning and no dictionary", function()
    menuOn({ explain, Actions.getById("dictionary"), Actions.getById("xray_lookup") }, picture("area", "12", { words = 30 }), { words = 30 })
    local all = table.concat(rec:texts(), " | ")
    hasNot(all, "●")
    hasNot(all, "ictionary")
    hasNot(all, "X-Ray")
    has(all, "Explain")
end)

TestRunner:test("a tap outside, and a turned screen, close the menu and let go of the picture", function()
    for _i, how in ipairs({ "outside", "turned" }) do
        local record = picture()
        local picker, bb = menuOn({ explain }, record)
        if how == "outside" then rec:tapOutside() else picker.over() end
        TestRunner:assertEqual(#rec.stack .. " " .. bb.freed .. " " .. picker.closed .. " " .. tostring(picker.over), "0 1 0 nil", how)
        TestRunner:assertFalse(Pictures.has(record), how)
    end
end)

TestRunner:test("it stands beside the pick, where KOReader's setting puts its own menu for a selection there", function()
    local spot, asked = { { x = 10, y = 20, w = 30, h = 40 } }, nil
    local Highlight = {}
    function Highlight:_getDialogAnchor(dialog, index)
        asked = { dialog = dialog, index = index, boxes = self.selected_text.sboxes, ui = self.ui }
        return { y = 77 }, true
    end
    ui.highlight = setmetatable({ ui = ui }, { __index = Highlight })
    local ok, err = pcall(function()
        local at_pick = { boxes = function() return spot end }
        menuOn({ explain }, picture(), nil, at_pick)
        local menu = rec:top()
        local at, down = menu.anchor()
        TestRunner:assertEqual(at.y .. " " .. tostring(down), "77 true", "KOReader's answer, whole")
        TestRunner:assertTrue(asked.boxes == spot and asked.dialog == menu and asked.index == nil, "asked about the pick")
        TestRunner:assertEqual(next(asked.ui), nil, "the screen's own measures: no page to work them out from")
        TestRunner:assertEqual(rawget(ui.highlight, "selected_text"), nil, "KOReader holds no selection by it")
        -- a page with nothing framed, a KOReader that cannot say: the middle of the screen
        at_pick.boxes = function() return nil end
        menuOn({ explain }, picture(), nil, at_pick)
        TestRunner:assertEqual(rec:top().anchor(), nil)
        at_pick.boxes = function() return spot end
        menuOn({ explain }, picture(), nil, at_pick)
        Highlight._getDialogAnchor = function() error("another KOReader") end
        TestRunner:assertEqual(rec:top().anchor(), nil)
        Highlight._getDialogAnchor = nil
        TestRunner:assertEqual(rec:top().anchor(), nil)
    end)
    ui.highlight = nil
    if not ok then error(err, 0) end
end)

TestRunner:test("what was picked on the book's own page: its ways on are rows above the double line, and it hears of a tap outside", function()
    local gone = 0
    local on_page = {
        rows = function(_picker, menu) return { { { text = "Another way", callback = function() menu.close() end } } } end,
        dismissed = function() gone = gone + 1 end,
    }
    local record = picture()
    local picker, bb = menuOn({ explain }, record, nil, on_page)
    local buttons = rec:top().buttons
    TestRunner:assertEqual(buttons[#buttons - 2][1].text .. " | " .. #buttons[#buttons - 1] .. " | " .. buttons[#buttons][1].text,
        "Another way | 0 | Choose and Sort Actions…")
    rec:tap("Another way")
    TestRunner:assertEqual(#rec.stack .. " " .. bb.freed .. " " .. picker.closed .. " " .. gone, "0 1 1 0", "the menu and the page's part in it are over")
    TestRunner:assertFalse(Pictures.has(record))
    record = picture()
    picker, bb = menuOn({ explain }, record, nil, on_page)
    rec:tapOutside()
    TestRunner:assertEqual(#rec.stack .. " " .. bb.freed .. " " .. picker.closed .. " " .. gone, "0 1 0 1")
    TestRunner:assertFalse(Pictures.has(record))
    -- the device is turned: the menu was laid out for the other screen
    record = picture()
    picker, bb = menuOn({ explain }, record, nil, on_page)
    rec:top():onScreenResize()
    TestRunner:assertEqual(#rec.stack .. " " .. bb.freed .. " " .. picker.closed .. " " .. gone, "0 1 0 2")
    TestRunner:assertEqual(picker.over, nil, "nothing more for the screen underneath to close")
    TestRunner:assertFalse(Pictures.has(record))
end)

TestRunner:test("Choose and Sort Actions… opens the highlight menu's list; closing it brings the menu back with what the list says now", function()
    -- (the list is a full page of KOReader's: here only that it opens, and closes)
    local manager
    standIn("koassistant.ui.prompts_manager", { new = function(_class, p)
        manager = { plugin = p }
        function manager:showHighlightMenuManager(on_close)
            self.on_close, self.highlight_menu_manager = on_close, { list = true }
            require("ui/uimanager"):show(self.highlight_menu_manager)
        end
        return manager
    end })
    local actions, record = { explain }, picture()
    local picker, bb = menuOn(actions, record)
    rec:tap("Choose and Sort Actions…")
    TestRunner:assertTrue(rec:top().list, "the list")
    TestRunner:assertEqual(#rec.stack .. " " .. bb.freed .. " " .. picker.closed, "1 0 0", "the pick is kept")
    actions[2] = Actions.getById("translate")
    rec.stack = {}
    manager.on_close()
    has(table.concat(rec:texts(), " | "), "Translate", "the menu again, with the new row")
    TestRunner:assertTrue(Pictures.has(record))
    -- the screen is turned while the list is open, opened anew by its Reset: it goes,
    -- and the pick with it
    rec:tap("Choose and Sort Actions…")
    rec.stack = {}
    manager:showHighlightMenuManager(manager.on_close)
    picker.over()
    TestRunner:assertEqual(#rec.stack .. " " .. bb.freed, "0 1")
    TestRunner:assertFalse(Pictures.has(record))
end)

TestRunner:test("KOReader's dictionary and the X-Ray get the word as text: one small request reads it", function()
    local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
    local saved = { Dialogs.executeActionForResult, Dialogs.executeDirectAction, ChatGPTViewer.lookupNative, plugin._checkRequirements,
        Dialogs.showRequestError }
    local reading, looked, direct, said
    Dialogs.executeActionForResult = function(action, label, _ui, config, _plugin, _book, on_result, asks)
        reading = { action = action, label = label, picture = config.features._picture, on_result = on_result, asks = asks }
    end
    Dialogs.executeDirectAction = function(_ui, action, text, config) direct = { action.id, text, config.features._picture } end
    Dialogs.showRequestError = function(text) said = text end
    ChatGPTViewer.lookupNative = function(word) looked = word end
    plugin._checkRequirements = function() return false end
    local ok, err = pcall(function()
        local record = wordPicked()
        local picker = menuOn({ explain }, record, { unit = "word" })
        rec:tap("Open KOReader's dictionary")
        TestRunner:assertEqual(picker.closed, 1)
        TestRunner:assertEqual(reading.action.text, "Open KOReader's dictionary", "the question names what was tapped")
        TestRunner:assertTrue(reading.asks and reading.picture.record == record and Pictures.has(record))
        TestRunner:assertEqual(reading.action.id, "read_as_text")
        TestRunner:assertTrue(reading.action.whole_answer, "half a word is no word to look up: Stop cancels")
        TestRunner:assertEqual(Actions.getById("read_as_text").whole_answer, nil, "Read as Text itself keeps what had come")
        -- (as models write a word: with the mark that touches it)
        for answer, word in pairs({ [" **horn**\n"] = "horn", ["horn,"] = "horn", ["\226\128\156Mara's.\226\128\157"] = "Mara's",
            ["الْقَرْنِ،"] = "الْقَرْنِ" }) do
            reading.on_result(answer)
            TestRunner:assertEqual(looked, word)
        end
        -- what cannot be read is said, and nothing is looked up
        looked = nil
        for _i, bad in ipairs({ "[?]", "hor[?]", "  ", "،", string.rep("a word ", 30) }) do
            rec.shown = {}
            reading.on_result(bad)
            has(titleOf(rec.shown[1]), "could not be read")
        end
        rec.shown = {}
        reading.on_result(nil, "Request cancelled by user.")
        TestRunner:assertEqual(#rec.shown .. " " .. tostring(said), "0 nil", "the reader stopped it")
        reading.on_result(nil, "no credit")
        has(said, "no credit")
        TestRunner:assertEqual(looked, nil)
        -- the X-Ray's lookup
        menuOn({ Actions.getById("xray_lookup") }, (wordPicked()), { unit = "word" })
        for _r, row in ipairs(rec:top().buttons) do
            for _b, b in ipairs(row) do if (b.text or ""):find("X%-Ray") then b.callback() break end end
        end
        reading.on_result("Mara,")
        TestRunner:assertEqual(direct[1] .. " " .. direct[2] .. " " .. tostring(direct[3]), "xray_lookup Mara nil")
    end)
    Dialogs.executeActionForResult, Dialogs.executeDirectAction, ChatGPTViewer.lookupNative, plugin._checkRequirements,
        Dialogs.showRequestError = saved[1], saved[2], saved[3], saved[4], saved[5]
    if not ok then error(err, 0) end
end)

-- The open book's highlights as KOReader keeps them, and the requests that read words
-- (each { action, label, config, on_result, asks }); `fn(list, reading, reader)`
local function onHighlights(fn)
    local util = require("util")
    local saved = { ui.annotation, ui.highlight, rawget(util, "cleanupSelectedText"), Dialogs.executeActionForResult,
        plugin._checkRequirements }
    local list, reading, reader = {}, {}, {}
    ui.annotation = { annotations = list, onAnnotationsModified = function() end }
    ui.highlight = { clear = function() end, saveHighlight = function(self)
        local sel = self.selected_text
        if reader.fails then return nil end
        list[#list + 1] = { drawer = sel.drawer or "lighten", text = sel.text, pos0 = sel.pos0, pos1 = sel.pos1, pboxes = sel.pboxes }
        return #list
    end }
    util.cleanupSelectedText = function(text) return (text:gsub("^%s+", ""):gsub("%s+$", "")) end
    Dialogs.executeActionForResult = function(action, label, _ui, config, _plugin, _book, on_result, asks)
        reading[#reading + 1] = { action = action, label = label, config = config, on_result = on_result, asks = asks }
    end
    plugin._checkRequirements = function() return false end
    local ok, err = pcall(fn, list, reading, reader)
    ui.annotation, ui.highlight, util.cleanupSelectedText, Dialogs.executeActionForResult, plugin._checkRequirements =
        saved[1], saved[2], saved[3], saved[4], saved[5]
    if not ok then error(err, 0) end
end
-- What page_capture.lua hands along with a pick, a fresh one for each touch: the words
-- stand where they stood, the finger somewhere else in them
local touches = 0
local function passage(picked, more)
    touches = touches + 1
    local got = { pos0 = { page = 14, x = 10 + touches / 10, y = 20, picked = picked }, pos1 = { page = 14, x = 40, y = 20, picked = picked },
        pboxes = { { x = 8, y = 12, w = 40, h = 14 } } }
    for k, v in pairs(more or {}) do got[k] = v end
    return got
end
-- What was said last in the screen's corner
local function noticed()
    local last = rec.shown[#rec.shown]
    rec.shown = {}
    return last and last._widget == "ui/widget/notification" and last.text or nil
end

TestRunner:test("after the actions, what KOReader's own menu does with a selection: Highlight, Copy, its dictionary; Change picture… on what is no text", function()
    local actions
    -- (all that stands after the actions, a row's end as "/"; on a page of a file with `file`)
    local function own(record, what, pass, file)
        reset({ _picture_notice_seen = true })
        plugin.action_service = { getHighlightMenuActionObjects = function() return actions end, getAction = function() return nil end }
        local saved = { ui.paging, ui.highlight }
        if file then ui.paging, ui.highlight = {}, { startSelection = function() end } end
        PictureMenu.show(plugin, { record = record, bb = { free = function() end }, page = 14, what = what, passage = pass },
            { close = function() end })
        ui.paging, ui.highlight = saved[1], saved[2]
        local rows = rec:top().buttons
        local texts = {}
        for i = 1, #rows - 2 do
            for k, b in ipairs(rows[i]) do texts[#texts + 1] = (k == 1 and "/ " or "| ") .. b.text end
        end
        return (table.concat(texts, " "):gsub("^.*Explain ", ""))
    end
    actions = { explain, explain }
    TestRunner:assertEqual(own(wordPicked(), { unit = "word" }, passage("words")), "/ Open KOReader's dictionary / Highlight | Copy")
    TestRunner:assertEqual(own(picture("area", "12", { unit = "line", words = 9 }), { unit = "line" }, passage("words")), "/ Highlight | Copy")
    -- KOReader's own three stand in one row, as in its menu
    TestRunner:assertEqual(own(picture("area", "12", { unit = "line", words = 9 }), { unit = "line", span = {} }, passage("words"), true),
        "/ Select | Highlight | Copy")
    TestRunner:assertEqual(own(picture("area", "12", { unit = "formula" }), { unit = "formula" }, passage("part")), "/ Highlight | Copy")
    -- (something drawn has no words to copy, and an image model can change it: B1102)
    TestRunner:assertEqual(own(picture("area", "12", { unit = "figure" }), { unit = "figure" }, passage("part")), "/ Highlight | Change picture…")
    -- a whole page, a file that is a picture: no highlight there
    TestRunner:assertEqual(own(picture("page"), nil, nil), "/ Copy | Change picture…")
    TestRunner:assertEqual(own(wordPicked(), { unit = "word" }, nil), "/ Open KOReader's dictionary / Copy")
    TestRunner:assertEqual(own(picture("item"), nil, nil), "/ Change picture…")
    -- its dictionary is one of the actions, two to a row
    actions = { explain }
    TestRunner:assertEqual(own(picture("area", "12", { unit = "line", words = 9 }), { unit = "line" }, passage("words")),
        "/ Highlight | Copy")
    TestRunner:assertEqual(own(wordPicked(), { unit = "word" }, passage("words")), "| Open KOReader's dictionary / Highlight | Copy")
end)

TestRunner:test("Select, where the page is one of a file: KOReader's own mode, ended by the next long press (B1151)", function()
    reset({ _picture_notice_seen = true })
    plugin.action_service = { getHighlightMenuActionObjects = function() return { explain, explain } end, getAction = function() return nil end }
    local saved, begun = { ui.paging, ui.highlight, package.loaded["koassistant.ui.page_hold"] }, {}
    package.loaded["koassistant.ui.page_hold"] = { begin = function(_plugin, what) begun[#begun + 1] = what end }
    local span, closed, freed = { first = "a word", last = "another" }, 0, 0
    local record
    local function show(what, pass)
        record = wordPicked({ at = { page = 14 } })
        PictureMenu.show(plugin, { record = record, bb = { free = function() freed = freed + 1 end }, page = 14, what = what, passage = pass },
            { close = function() closed = closed + 1 end })
        local texts = {}
        for _i, row in ipairs(rec:top().buttons) do
            for _k, b in ipairs(row) do texts[#texts + 1] = b.text end
        end
        return table.concat(texts, " | "):match("| (Select | Highlight) |") or "none"
    end
    ui.highlight = { startSelection = function() end }
    TestRunner:assertEqual(show({ unit = "word", span = span }, passage("words")), "none", "a book whose text flows: KOReader's own menu has it")
    ui.paging = {}
    TestRunner:assertEqual(show({ unit = "figure" }, passage("part")), "none", "a figure stays on its page")
    TestRunner:assertEqual(show({ parts = {}, words = 9 }, passage("words")), "none", "it is over two pages already")
    TestRunner:assertEqual(show({ unit = "word", span = span }, nil), "none", "a file that is a picture has no highlights")
    ui.highlight = {}
    TestRunner:assertEqual(show({ unit = "word", span = span }, passage("words")), "none", "a KOReader without it")
    ui.highlight = { startSelection = function() end }
    TestRunner:assertEqual(show({ unit = "word", span = span }, passage("words")), "Select | Highlight")
    closed, freed = 0, 0
    rec:tap("Select")
    local got = begun[1]
    TestRunner:assertEqual(#begun .. " " .. closed .. " " .. freed .. " " .. #rec.stack, "1 1 1 5", "the menu and what is under it are gone")
    TestRunner:assertTrue(got.span == span and got.page == 14 and got.number == "12")
    TestRunner:assertEqual(got.passage.text .. " " .. tostring(got.passage.unread), "Word on page 12 true", "its highlight says what it is")
    TestRunner:assertFalse(Pictures.has(record), "its picture is let go of")
    ui.paging, ui.highlight, package.loaded["koassistant.ui.page_hold"] = saved[1], saved[2], saved[3]
end)

TestRunner:test("Copy: the words of a scan are read once, on the clipboard and shown, and nothing opens", function()
    onHighlights(function(list, reading)
        reset({ _picture_notice_seen = true })
        plugin.action_service = { getHighlightMenuActionObjects = function() return { explain } end, getAction = function() return nil end }
        local at = { page = 14, x0 = 0.1, y0 = 0.2, x1 = 0.3, y1 = 0.25 }
        local function word() return (wordPicked({ at = at, book = BOOK })) end
        local closed = 0
        PictureMenu.show(plugin, { record = word(), bb = { free = function() end }, page = 14, what = { unit = "word" }, passage = passage("words") },
            { close = function() closed = closed + 1 end })
        rec.shown, clipboard = {}, nil
        rec:tap("Copy")
        TestRunner:assertEqual(closed .. " " .. #reading .. " " .. #rec.stack .. " " .. #list, "1 1 0 0")
        TestRunner:assertEqual(reading[1].action.id .. " / " .. reading[1].action.text .. " / " .. reading[1].action.waiting,
            "read_as_text / Copy / Reading the words…", "a question names what was tapped, the corner says what is waited for")
        TestRunner:assertTrue(reading[1].asks and reading[1].action.whole_answer)
        TestRunner:assertEqual(clipboard, nil, "nothing before the words are there")
        reading[1].on_result("**horn,**")
        TestRunner:assertEqual(clipboard .. " / " .. noticed(), "horn / Copied: horn", "shown, so that a wrong letter is seen")
        -- the same words again, and as a highlight: nothing more is asked for
        clipboard = nil
        PictureMenu.copy(plugin, { record = word(), passage = passage("words") })
        TestRunner:assertEqual(clipboard .. " " .. #reading .. " / " .. noticed(), "horn 1 / Copied: horn")
        PictureMenu.highlight(plugin, { record = word(), passage = passage("words") })
        TestRunner:assertEqual(list[1].text .. " " .. #reading .. " / " .. noticed(), "horn 1 / Highlighted: horn")
        -- other words, and the same ones by a model picked because a letter was wrong
        PictureMenu.copy(plugin, { record = wordPicked({ at = { page = 14, x0 = 0.5, y0 = 0.2, x1 = 0.6, y1 = 0.25 }, book = BOOK }) })
        TestRunner:assertEqual(#reading, 2)
        plugin.configuration = { features = { picture_model = { provider = "openai", model = "small" } } }
        PictureMenu.copy(plugin, { record = word() })
        plugin.configuration = nil
        TestRunner:assertEqual(#reading, 3)
        -- a passage is not shown
        clipboard = nil
        PictureMenu.copy(plugin, { record = picture("area", "12", { unit = "paragraph", words = 30 }), passage = passage("words") })
        reading[4].on_result("The horn\nand its use.\n")
        TestRunner:assertEqual(clipboard .. " / " .. noticed(), "The horn\nand its use. / Selection copied to clipboard.")
        -- a passage over the end of a page has two places: the same again is not read twice, one
        -- that ends elsewhere on the next page is
        local function over(x1)
            return { record = picture("area", "14\226\128\14715", { words = 30, goes_on = true, book = BOOK,
                at = { page = 14, x0 = 0.1, y0 = 0.8, x1 = 0.9, y1 = 0.9, more = { page = 15, x0 = 0.1, y0 = 0.1, x1 = x1, y1 = 0.2 } } }) }
        end
        PictureMenu.copy(plugin, over(0.5))
        reading[5].on_result("From here to there.")
        PictureMenu.copy(plugin, over(0.5))
        TestRunner:assertEqual(#reading, 5)
        PictureMenu.copy(plugin, over(0.6))
        TestRunner:assertEqual(#reading, 6)
    end)
end)

TestRunner:test("Copy: words that cannot be read are said, and the next tap asks again; a reader's own cancel is silent", function()
    onHighlights(function(_list, reading)
        reset({ _picture_notice_seen = true })
        local said
        local showRequestError = Dialogs.showRequestError
        Dialogs.showRequestError = function(err) said = err end
        local ok, err = pcall(function()
            clipboard = "before"
            local pick = { record = wordPicked({ at = { page = 15, x0 = 0.1, y0 = 0.2, x1 = 0.3, y1 = 0.25 }, book = BOOK }) }
            for i, bad in ipairs({ "[?]", "  " }) do
                PictureMenu.copy(plugin, pick)
                TestRunner:assertEqual(#reading, i)
                rec.shown = {}
                reading[i].on_result(bad)
                has(titleOf(rec.shown[1]), "The words could not be read.")
            end
            rec.shown = {}
            PictureMenu.copy(plugin, pick)
            reading[3].on_result(nil, "Request cancelled by user.")
            TestRunner:assertEqual(#rec.shown .. " " .. tostring(said), "0 nil")
            PictureMenu.copy(plugin, pick)
            reading[4].on_result(nil, "no credit")
            has(said, "no credit")
            TestRunner:assertEqual(clipboard, "before", "what was there stays")
        end)
        Dialogs.showRequestError = showRequestError
        if not ok then error(err, 0) end
    end)
end)

TestRunner:test("Copy: a book whose text flows has the words itself, a whole page's too", function()
    onHighlights(function(_list, reading)
        reset()
        PictureMenu.copy(plugin, { record = wordPicked(), passage = { text = " horn\n", pos0 = "/body/p[3].4", pos1 = "/body/p[3].8" } })
        TestRunner:assertEqual(clipboard .. " / " .. noticed() .. " " .. #reading, "horn / Copied: horn 0")
        ui.document.getTextFromXPointer = function() return "All that stands on the page." end
        PictureMenu.copy(plugin, { record = picture("page") })
        ui.document.getTextFromXPointer = nil
        TestRunner:assertEqual(clipboard .. " / " .. noticed() .. " " .. #reading, "All that stands on the page. / Selection copied to clipboard. 0")
        -- (a page of a file is a picture for this tool, whatever text lies under it)
        ui.paging = {}
        PictureMenu.copy(plugin, { record = picture("page") })
        ui.paging = nil
        TestRunner:assertEqual(#reading, 1)
    end)
end)

-- Generate Image with who draws, the picture popup and the drawing itself stood in for:
-- `fn(ready, seen)`: the calls who draws was asked for, each with what goes on then;
-- seen = { popup = what the popup was opened with, drawn = what is drawn }
local function onDrawing(fn)
    local ImageGenerator, ImageOptions = require("koassistant.images.image_generator"), require("koassistant.images.image_options")
    local saved = { ImageGenerator.providerFirst, ImageGenerator.generate, ImageGenerator.pictureXray, ImageOptions.show }
    local ready, seen = {}, {}
    ImageGenerator.providerFirst = function(_plugin, go) ready[#ready + 1] = go end
    ImageGenerator.pictureXray = function() return nil end
    ImageGenerator.generate = function(text, config, _settings, book, gen)
        seen.drawn = { text = text, features = config.features, book = book, gen = gen }
    end
    ImageOptions.show = function(_plugin, spec) seen.popup = spec end
    local ok, err = pcall(fn, ready, seen)
    ImageGenerator.providerFirst, ImageGenerator.generate, ImageGenerator.pictureXray, ImageOptions.show =
        saved[1], saved[2], saved[3], saved[4]
    if not ok then error(err, 0) end
end

TestRunner:test("Generate Image on a passage: who draws comes first, then one small request reads the words, and they are drawn as selected ones are (B1102)", function()
    local draw = Actions.getById("image_gen")
    onHighlights(function(_list, reading)
        onDrawing(function(ready, seen)
            local record, pass = picture("area", "12", { unit = "paragraph", words = 30 }), passage("words")
            reset({ _picture_notice_seen = true })
            plugin.action_service = { getHighlightMenuActionObjects = function() return { explain, draw } end, getAction = function() return nil end }
            local closed = 0
            PictureMenu.show(plugin, { record = record, bb = { free = function() end }, page = 14, what = { unit = "paragraph" }, passage = pass },
                { close = function() closed = closed + 1 end })
            rec:tap("Generate Image")
            TestRunner:assertEqual(closed .. " " .. #ready .. " " .. #reading, "1 1 0", "no request before it is known that somebody can draw")
            ready[1]()
            TestRunner:assertEqual(#reading .. " " .. tostring(seen.popup), "1 nil")
            TestRunner:assertEqual(reading[1].action.id .. " / " .. reading[1].action.text .. " / " .. reading[1].action.waiting,
                "read_as_text / Generate Image / Reading the words…", "a question names what was tapped")
            TestRunner:assertTrue(reading[1].asks and reading[1].config.features._picture.record == record)
            reading[1].on_result("The horn\nand its use.\n")
            ready[2]()
            TestRunner:assertEqual(seen.popup.passage .. " " .. #reading .. " " .. #ready, "The horn\nand its use. 1 2")
            TestRunner:assertTrue(seen.popup.note == true and seen.popup.words == nil, "the popup of a selection")
            seen.popup.actions[1].callback()
            TestRunner:assertEqual(seen.drawn.text .. " / " .. seen.drawn.book.file, "The horn\nand its use. / " .. BOOK)
            TestRunner:assertEqual(seen.drawn.gen.passage_at, pass.pos0, "with its place in the book")
            TestRunner:assertFalse(seen.drawn.gen.whole_page or false, "a passage is a passage, however its words were read")
            TestRunner:assertEqual(seen.drawn.features._picture, nil, "the image has done its part")
        end)
    end)
end)

TestRunner:test("Generate Image: a book whose text flows has the words itself; a whole page's are said to be that; what was typed goes along", function()
    local draw = Actions.getById("image_gen")
    onHighlights(function(_list, reading)
        onDrawing(function(ready, seen)
            local function go(pick)
                PictureMenu.run(plugin, draw, pick)
                ready[#ready]()
                ready[#ready]()
                seen.popup.actions[1].callback()
                return seen.drawn
            end
            reset({ _picture_notice_seen = true })
            local pass = { text = " The horn\n", pos0 = "/body/p[3].4", pos1 = "/body/p[3].12" }
            local drawn = go({ record = picture("area", "12", { words = 2 }), page = 14, passage = pass })
            TestRunner:assertEqual(drawn.text .. " " .. #reading .. " " .. drawn.gen.passage_at, "The horn 0 /body/p[3].4")
            ui.document.getTextFromXPointer = function() return "All that stands on the page." end
            local ok, err = pcall(go, { record = picture("page"), page = 14 })
            ui.document.getTextFromXPointer = nil
            if not ok then error(err, 0) end
            drawn = seen.drawn
            TestRunner:assertEqual(drawn.text .. " " .. #reading, "All that stands on the page. 0")
            TestRunner:assertTrue(drawn.gen.whole_page, "asked for as a page's text is, where a passage is not")
            TestRunner:assertEqual(drawn.gen.passage_at.page, 14)
            -- the chat window on a passage: its note, what was attached there
            local config, record = { features = { _picture_notice_seen = true } }, picture("area", "12", { words = 30 })
            config.features._picture = { label = PictureMenu.label(record), record = record, page = 14, path = BOOK,
                passage = { text = "The horn", pos0 = "/body/p[3].4" } }
            config.features.selection_data = config.features._picture.passage
            local attached = { { type = "file", label = "a file", text = "x" } }
            Dialogs.executeDirectAction(ui, draw, PictureMenu.label(record), config, plugin, { typed = "at night", attached = attached })
            ready[#ready]()
            ready[#ready]()
            TestRunner:assertEqual(seen.popup.passage .. " " .. seen.popup.state.note .. " " .. tostring(seen.popup.state.attached == attached),
                "The horn at night true")
            seen.popup.actions[1].callback()
            TestRunner:assertEqual(seen.drawn.gen.note .. " " .. tostring(seen.drawn.gen.attached == attached), "at night true")
        end)
    end)
end)

TestRunner:test("Generate Image: words that cannot be read are said, and nothing is drawn; one that nobody can draw reads nothing", function()
    local draw = Actions.getById("image_gen")
    onHighlights(function(_list, reading)
        onDrawing(function(ready, seen)
            reset({ _picture_notice_seen = true })
            local function pick() return { record = picture("area", "12", { words = 30 }), page = 14, passage = passage("words") } end
            PictureMenu.run(plugin, draw, pick())
            ready[1]()
            rec.shown = {}
            reading[1].on_result("[?]")
            has(titleOf(rec.shown[1]), "The words could not be read.")
            PictureMenu.run(plugin, draw, pick())
            ready[2]()
            rec.shown = {}
            reading[2].on_result(nil, "Request cancelled by user.")
            TestRunner:assertEqual(#rec.shown .. " " .. #ready .. " " .. tostring(seen.popup), "0 2 nil", "the reader stopped it")
            PictureMenu.run(plugin, draw, pick())
            TestRunner:assertEqual(#ready .. " " .. #reading, "3 2", "the question who draws was not answered")
        end)
    end)
end)

TestRunner:test("Change picture…: the box of the gallery's own, with the image itself and what is known of its place", function()
    local PictureActions = require("koassistant.images.picture_actions")
    local change, got = PictureActions.change, nil
    PictureActions.change = function(item, ctx) got = { item = item, ctx = ctx } end
    local ok, err = pcall(function()
        reset({ _picture_notice_seen = true })
        plugin.action_service = { getHighlightMenuActionObjects = function() return { explain } end, getAction = function() return nil end }
        local function tap(record, pass)
            local closed = 0
            PictureMenu.show(plugin, { record = record, bb = { free = function() end }, page = 14, what = { unit = record.unit }, passage = pass },
                { close = function() closed = closed + 1 end })
            rec:tap("Change picture…")
            TestRunner:assertEqual(closed .. " " .. #rec.stack, "1 0")
            return got.item
        end
        local at = { page = 14, x0 = 0.1, y0 = 0.2, x1 = 0.6, y1 = 0.5 }
        local record = picture("area", "12", { unit = "figure", at = at, book = BOOK })
        local item = tap(record, passage("part"))
        TestRunner:assertTrue(item.record == record and Pictures.has(record), "its bytes are still there to send")
        TestRunner:assertEqual(item.name .. " / " .. item.entry.picked, "14|0.1|0.2|0.6|0.5 / 14|0.1|0.2|0.6|0.5", "the same part again is the same one")
        TestRunner:assertEqual(item.entry.description .. " / " .. item.entry.book_file .. " / " .. item.entry.book_title .. " / "
            .. table.concat(item.entry.kinds, ","), "Figure on page 12 / " .. BOOK .. " / B / nearby_text")
        TestRunner:assertEqual(item.entry.prompt, nil, "nothing was drawn from words")
        TestRunner:assertTrue(got.ctx.plugin == plugin and got.ctx.ui == ui)
        -- (a picture of an EPUB has no place the file can be asked for again)
        record = picture("item", "12")
        item = tap(record)
        TestRunner:assertEqual(item.name .. " " .. item.entry.picked, record.id .. " " .. record.id)
        TestRunner:assertEqual(item.entry.description, "Image on page 12")
        TestRunner:assertEqual(tap(picture("page")).entry.description, "Page 12")
    end)
    PictureActions.change = change
    if not ok then error(err, 0) end
end)

TestRunner:test("Highlight on a scan's word: made at once under its name, then one small request reads the word for it", function()
    onHighlights(function(list, reading)
        local record = wordPicked()
        local pass = passage("words")
        reset({ _picture_notice_seen = true })
        plugin.action_service = { getHighlightMenuActionObjects = function() return { explain } end, getAction = function() return nil end }
        local closed = 0
        PictureMenu.show(plugin, { record = record, bb = { free = function() end }, page = 14, what = { unit = "word" }, passage = pass },
            { close = function() closed = closed + 1 end })
        rec.shown = {}
        rec:tap("Highlight")
        TestRunner:assertEqual(closed .. " " .. #list .. " " .. #reading, "1 1 1")
        TestRunner:assertEqual(list[1].text, "Word on page 12")
        TestRunner:assertEqual(#list[1].pboxes, 1)
        local asked = reading[1]
        TestRunner:assertEqual(asked.action.id .. " " .. asked.action.text, "read_as_text Highlight", "a question names what was tapped")
        TestRunner:assertTrue(asked.action.unseen and asked.action.waiting == nil and asked.action.whole_answer, "nothing is shown while it runs")
        TestRunner:assertEqual(Actions.getById("read_as_text").unseen, nil, "Read as Text itself is as it was")
        TestRunner:assertTrue(asked.asks and asked.config.features._picture.record == record, "it asks what a run asks")
        TestRunner:assertEqual(asked.config.features._run_variant, nil, "and goes where a run goes")
        TestRunner:assertEqual(noticed(), nil)
        asked.on_result("**horn,**")
        TestRunner:assertEqual(list[1].text .. " / " .. noticed(), "horn / Highlighted: horn", "shown, so that a wrong letter is seen")
        -- the same word once more
        PictureMenu.highlight(plugin, { record = record, passage = passage("words") })
        TestRunner:assertEqual(#list .. " " .. #reading .. " " .. noticed(), "1 1 This passage is a highlight already")
    end)
end)

TestRunner:test("words that cannot be read leave the highlight its name, and Highlight on them tries again", function()
    onHighlights(function(list, reading)
        reset()
        local record = wordPicked()
        local function tap() PictureMenu.highlight(plugin, { record = record, passage = passage("words") }) return reading[#reading] end
        local why = "Highlighted, but the words could not be read"
        for _i, bad in ipairs({ { "hor[?]" }, { "  " }, { nil, "no credit" } }) do
            tap().on_result(bad[1], bad[2])
            TestRunner:assertEqual(list[1].text .. " / " .. noticed(), "Word on page 12 / " .. why)
        end
        TestRunner:assertTrue(#why <= 60, "KOReader cuts a longer one at the screen's edge")
        tap().on_result(nil, "Request cancelled by user.")
        TestRunner:assertEqual(noticed(), nil, "the reader said no")
        TestRunner:assertEqual(#list .. " " .. #reading, "1 4")
        -- gone, or with words of the reader's own, by the time the answer comes
        tap()
        list[1].text = "horn (mine)"
        reading[5].on_result("corn")
        TestRunner:assertEqual(list[1].text .. " " .. tostring(noticed()), "horn (mine) nil")
        list[1].text = "Word on page 12"
        tap()
        list[1] = nil
        reading[6].on_result("horn")
        reading[6].on_result(nil, "no credit")
        TestRunner:assertEqual(noticed(), nil)
    end)
end)

TestRunner:test("KOReader's own highlight there has no text: Highlight on the same words gives it theirs", function()
    onHighlights(function(list, reading)
        reset()
        local own = passage()
        list[1] = { drawer = "lighten", text = "", pos0 = own.pos0, pos1 = own.pos1, pboxes = own.pboxes }
        PictureMenu.highlight(plugin, { record = wordPicked(), passage = passage("words") })
        TestRunner:assertEqual(#list .. " " .. #reading, "1 1")
        reading[1].on_result("horn")
        TestRunner:assertEqual(list[1].text .. " / " .. noticed(), "horn / Highlighted: horn")
    end)
end)

TestRunner:test("what needs no reading: a figure, the book's own text; a passage's words are not all shown", function()
    onHighlights(function(list, reading, reader)
        reset()
        PictureMenu.highlight(plugin, { record = picture("area", "12", { unit = "figure" }), passage = passage("part", { drawer = "underscore" }) })
        TestRunner:assertEqual(list[1].text .. " " .. list[1].drawer .. " " .. #reading .. " " .. tostring(noticed()), "Figure on page 12 underscore 0 nil")
        PictureMenu.highlight(plugin, { record = wordPicked(), passage = { text = "horn", pos0 = "/body/p[3].4", pos1 = "/body/p[3].8" } })
        TestRunner:assertEqual(list[2].text .. " " .. #reading .. " " .. tostring(noticed()), "horn 0 nil")
        local formula = passage("part", { pboxes = { { x = 50, y = 90, w = 80, h = 20 } } })
        PictureMenu.highlight(plugin, { record = picture("area", "12", { unit = "formula" }), passage = formula })
        reading[1].on_result("E = mc²")
        TestRunner:assertEqual(list[3].text .. " " .. tostring(noticed()), "E = mc² nil")
        local lines = passage("words", { pboxes = { { x = 5, y = 190, w = 80, h = 20 }, { x = 5, y = 210, w = 80, h = 20 } } })
        PictureMenu.highlight(plugin, { record = picture("area", "12", { unit = "paragraph", words = 30 }), passage = lines })
        reading[2].on_result("The horn\nand its use.")
        TestRunner:assertEqual(list[4].text .. " " .. tostring(noticed()), "The horn\nand its use. nil")
        -- KOReader makes none
        reader.fails = true
        PictureMenu.highlight(plugin, { record = wordPicked(), passage = passage("words", { pboxes = { { x = 1, y = 1, w = 9, h = 9 } } }) })
        TestRunner:assertEqual(#list .. " " .. noticed(), "4 Failed to create highlight")
    end)
end)

TestRunner:test("for an answer that is kept, the model that gave it reads the words: it has the picture, and nobody is asked again", function()
    onHighlights(function(list, reading)
        reset()
        local pass = passage("words")
        list[1] = { drawer = "lighten", text = "Word on page 12", pos0 = pass.pos0, pos1 = pass.pos1, note = "corne" }
        local pick = { record = wordPicked(), passage = pass }
        PictureMenu.readFor(plugin, pick, list[1], { provider = "openai", model = "small" })
        TestRunner:assertEqual(reading[1].config.features._run_variant.model, "small")
        TestRunner:assertEqual(reading[1].asks, false)
        -- the chat went on with a model that reads no pictures: asked as a run asks
        PictureMenu.readFor(plugin, pick, list[1], { provider = "zai", model = "glm-5.2" })
        TestRunner:assertEqual(tostring(reading[2].config.features._run_variant) .. " " .. tostring(reading[2].asks), "nil true")
        -- one that has its words is left alone
        list[1].text = "horn"
        PictureMenu.readFor(plugin, pick, list[1], { provider = "openai", model = "small" })
        TestRunner:assertEqual(#reading, 2)
    end)
end)

TestRunner:test("through the real dispatch: the word is asked for with nothing on the screen, and is written on the highlight", function()
    local headless = Dialogs.executeActionForResult
    onHighlights(function(list)
        Dialogs.executeActionForResult = headless
        reset({ _picture_notice_seen = true, enable_streaming = true, provider = "openai", minimal_popup_mode = "always" })
        local record, around, asked = wordPicked()
        answer, sent = "**horn**", 0
        local ok, err = pcall(function()
            PictureMenu.highlight(plugin, { record = record, around = around, passage = passage("words") })
            TestRunner:assertEqual(sent .. " " .. list[1].text .. " / " .. noticed(), "1 horn / Highlighted: horn")
            local f = sent_config.features
            TestRunner:assertEqual(tostring(f._suppress_loading_dialog) .. " " .. tostring(f.enable_streaming) .. " " .. tostring(f._corner_notice),
                "true false nil", "no box, no window, no notice")
            -- (Read as Text's own answers arrive in the small popup, beside the part, which is marked)
            local Mark = require("koassistant.ui.selection_mark")
            TestRunner:assertEqual(tostring(f._minimal_popup_eligible) .. " " .. tostring(Mark.current), "nil nil")
            local msg = withPicture()
            TestRunner:assertEqual(#msg.pictures .. " " .. msg.pictures[1].lines .. " " .. table.concat(asked, " "), "1 1 2/2",
                "in its lines, as for every action: it is read right far more often")
            -- the dictionary's word is waited for: the corner says so
            local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
            local native = ChatGPTViewer.lookupNative
            ChatGPTViewer.lookupNative = function() end
            PictureMenu.dictionary(plugin, "Open KOReader's dictionary", { record = record, around = around })
            ChatGPTViewer.lookupNative = native
            f = sent_config.features
            TestRunner:assertEqual(sent .. " " .. tostring(f._suppress_loading_dialog) .. " " .. tostring(f._corner_notice) .. " " .. f.loading_message,
                "2 nil true Reading the word…")
            TestRunner:assertEqual(tostring(f._minimal_popup_eligible) .. " " .. tostring(Mark.current), "nil nil")
        end)
        answer = nil
        if not ok then error(err, 0) end
    end)
end)

TestRunner:test("a run knows the passage its answer can be kept on; the dictionary is handed it with the word", function()
    onHighlights(function(_list, reading)
        local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
        local saved = { Dialogs.executeDirectAction, ChatGPTViewer.lookupNative }
        local ran, looked
        Dialogs.executeDirectAction = function(_ui, _action, _text, config) ran = config.features end
        ChatGPTViewer.lookupNative = function(word, _ui, pass) looked = { word, pass } end
        local ok, err = pcall(function()
            reset()
            local pass = passage("words")
            PictureMenu.run(plugin, explain, { record = wordPicked(), passage = pass })
            TestRunner:assertEqual(ran.selection_data, pass)
            TestRunner:assertEqual(ran._picture.passage, pass)
            TestRunner:assertEqual(pass.text .. " " .. tostring(pass.unread), "Word on page 12 true")
            pass = passage("part")
            PictureMenu.run(plugin, explain, { record = picture("area", "12", { unit = "figure" }), passage = pass })
            TestRunner:assertEqual(pass.text .. " " .. tostring(pass.unread), "Figure on page 12 nil", "it stands for no words")
            pass = passage("part")
            PictureMenu.run(plugin, explain, { record = picture("area", "12", { unit = "formula" }), passage = pass })
            TestRunner:assertEqual(tostring(pass.unread), "true")
            PictureMenu.run(plugin, explain, { record = picture("page") })
            TestRunner:assertEqual(ran.selection_data, nil, "a whole page is no passage")

            pass = passage("words")
            PictureMenu.dictionary(plugin, "Open KOReader's dictionary", { record = wordPicked(), passage = pass })
            reading[#reading].on_result("horn,")
            TestRunner:assertEqual(looked[1] .. " " .. looked[2].text .. " " .. tostring(looked[2].unread), "horn horn nil")
            TestRunner:assertEqual(looked[2], pass)
            -- (the book's own text there is what the highlight has)
            pass = { text = "Horn,", pos0 = "/body/p[3].4", pos1 = "/body/p[3].9" }
            PictureMenu.dictionary(plugin, "Open KOReader's dictionary", { record = wordPicked(), passage = pass })
            reading[#reading].on_result("horn")
            TestRunner:assertEqual(looked[1] .. " " .. looked[2].text, "horn Horn,")
        end)
        Dialogs.executeDirectAction, ChatGPTViewer.lookupNative = saved[1], saved[2]
        if not ok then error(err, 0) end
    end)
end)

TestRunner:test("a tap while attaching shows what it means first; a frame the reader drew is attached at once", function()
    local opened, done = nil, 0
    PagePicker.show = function(_ui, o) opened = o return { close = function() end } end
    reset({})
    PictureMenu.attach(plugin, { features = stored, provider = "openai", ui = ui, done = function() done = done + 1 end })
    local choices, closed, chosen = wordChoices(), 0, nil
    local picker = { close = function() closed = closed + 1 end, choose = function(_self, choice) chosen = choice end }
    opened.on_pick({ record = wordPicked(), what = choices[1] }, picker)
    TestRunner:assertEqual(table.concat(rec:texts(), " | "), "● Word | ○ Line | ○ Paragraph | ○ Figure | Attach")
    TestRunner:assertEqual(done .. " " .. closed, "0 0")
    rec:tap("○ Figure")
    TestRunner:assertEqual(chosen, choices[4])
    opened.on_pick({ record = picture("area", "12", { unit = "figure" }), what = choices[4] }, picker)
    rec:tap("Attach")
    TestRunner:assertEqual(done .. " " .. closed .. " " .. #rec.stack, "1 1 0")
    TestRunner:assertEqual(Attachments.labels(), "Image: a figure on page 12")
    opened.on_pick({ record = picture("area", "12"), what = { frame = {} } }, picker)
    TestRunner:assertEqual(done .. " " .. closed .. " " .. #rec.shown, "2 2 2", "no menu")
    TestRunner:assertEqual(Attachments.count(), 2)
end)

TestRunner:test("an action on the menu and Chat/Action run on the picture, with the page it is on", function()
    reset({ _picture_notice_seen = true })
    local service = plugin.action_service
    plugin.action_service = {
        getHighlightMenuActionObjects = function() return { explain, Actions.getById("selection_chat") } end,
        getAction = function() return nil end,
    }
    local saved = { Dialogs.executeDirectAction, Dialogs.showChatGPTDialog, plugin._checkRequirements }
    local ran = {}
    Dialogs.executeDirectAction = function(_ui, action, text, config) ran[#ran + 1] = { action.id, text, config.features._picture } end
    Dialogs.showChatGPTDialog = function(_ui, text, config) ran[#ran + 1] = { "chat", text, config.features._picture } end
    plugin._checkRequirements = function() return false end
    local ok, err = pcall(function()
        for _i, name in ipairs({ "Explain", "Chat/Action" }) do
            local record, closed = picture("area", "xii"), 0
            local place = { page = 14, rect = { x = 1, y = 2, w = 3, h = 4 } }
            PictureMenu.show(plugin, { record = record, page = 14, place = place }, { close = function() closed = closed + 1 end })
            local button
            for _r, row in ipairs(rec:top().buttons) do
                for _b, b in ipairs(row) do if (b.text or ""):find(name, 1, true) then button = b end end
            end
            TestRunner:assertTrue(button ~= nil, name .. " is on the menu")
            button.callback()
            local got = ran[#ran]
            TestRunner:assertEqual(#ran .. " " .. closed, _i .. " 1", "it runs, and the page closes")
            TestRunner:assertEqual(got[2], "Image: part of page xii")
            TestRunner:assertTrue(got[3].record == record and got[3].label == got[2] and got[3].path == BOOK)
            TestRunner:assertEqual(got[3].page, 14, "the document's own number beside the one the reader sees")
            TestRunner:assertEqual(got[3].place, place, "and where on it the part stands: an answer can be shown beside it")
        end
    end)
    Dialogs.executeDirectAction, Dialogs.showChatGPTDialog, plugin._checkRequirements = saved[1], saved[2], saved[3]
    plugin.action_service = service
    if not ok then error(err, 0) end
end)

TestRunner:test("Translate Page with the page's image: the whole page, with nothing to pick (B1152)", function()
    local PageCapture = require("koassistant.ui.page_capture")
    local translate = Actions.getById("translate")
    local saved = { Dialogs.executeDirectAction, plugin._checkRequirements, plugin.configuration }
    local opened, taken, ran, freed, judged
    PageCapture.open = function(_ui, page) opened = page or "the one in view" return { page = page or 5 } end
    PagePicker.picture = function(view, what)
        taken = what.frame
        return { record = picture("page", "xii"), bb = { free = function() freed = true end }, page = view.page }
    end
    Dialogs.executeDirectAction = function(_ui, action, text, config, _p, opts)
        ran = { action = action.id, text = text, picture = config.features._picture, variant = opts and opts.run_variant,
            passage = config.features.selection_data }
    end
    plugin._checkRequirements = function(_s, _a, _c, provider) judged = provider or "the main one" return false end
    local ok, err = pcall(function()
        reset({ nearby_text_sharing = "never" })
        PictureMenu.runOnPage(plugin, translate, 7)
        TestRunner:assertTrue(opened == nil and ran == nil, "on Never the page is not even drawn")
        has(titleOf(rec:top()), "Select from Page Image")

        plugin.configuration = { features = { picture_model = { provider = "gemini", model = "gemini-3.1-flash-lite" } } }
        reset({ _picture_notice_seen = true })
        PictureMenu.runOnPage(plugin, translate, 7, { label = "a run option" })
        TestRunner:assertEqual(opened, 7)
        TestRunner:assertEqual(taken.x0 .. " " .. taken.y0 .. " " .. taken.x1 .. " " .. taken.y1, "0 0 1 1", "all of it")
        TestRunner:assertEqual(ran.action .. ", " .. ran.text .. ", " .. ran.picture.page, "translate, Image: page xii, 7")
        TestRunner:assertEqual(ran.picture.record.kind, "page")
        TestRunner:assertEqual(ran.picture.place or ran.passage, nil, "no place on it, and nothing to highlight")
        TestRunner:assertEqual(ran.variant.label, "a run option")
        TestRunner:assertEqual(judged, "gemini", "by the model kept for what is picked")
        TestRunner:assertEqual(freed, true)

        PictureMenu.runOnPage(plugin, translate)
        TestRunner:assertEqual(opened, "the one in view")
        TestRunner:assertEqual(ran.variant, nil)

        -- a page that can't be drawn (the screen has said so)
        ran, PagePicker.picture = nil, function() return nil end
        PictureMenu.runOnPage(plugin, translate, 7)
        TestRunner:assertEqual(ran, nil)
    end)
    Dialogs.executeDirectAction, plugin._checkRequirements, plugin.configuration = saved[1], saved[2], saved[3]
    PageCapture.open, PagePicker.picture = nil, nil
    if not ok then error(err, 0) end
end)

TestRunner:test("Select from Page Image: without a book a word, on Never a refusal, else the page", function()
    local opened
    PagePicker.show = function(_ui, o) opened = o return { close = function() end } end
    reset({})
    PictureMenu.open({ ui = {}, settings = plugin.settings })
    has(titleOf(rec:top()), "Please open a book first")
    TestRunner:assertEqual(opened, nil)
    reset({ nearby_text_sharing = "never" })
    PictureMenu.open(plugin)
    TestRunner:assertEqual(opened, nil)
    has(titleOf(rec:top()), "Select from Page Image")
    reset({ nearby_text_sharing = "ask" })
    PictureMenu.open(plugin)
    TestRunner:assertTrue(opened ~= nil and #rec.shown == 0, "on Ask it opens, and asks nothing yet")
    TestRunner:assertEqual(opened.page or opened.what, nil)
    PictureMenu.open(plugin, { page = 3, what = "the words", view = "the page" })
    TestRunner:assertEqual(opened.page .. ", " .. opened.what .. ", " .. opened.view, "3, the words, the page", "a selection's page and what it stands on are handed on")
end)

TestRunner:test("a long press on the book's page asks the same of the reader's setting; the tool it opens has the same menu", function()
    reset({ nearby_text_sharing = "never" })
    TestRunner:assertEqual(PictureMenu.refused(plugin), true)
    has(titleOf(rec:top()), "Select from Page Image")
    for _i, value in ipairs({ "ask", "allow" }) do
        reset({ nearby_text_sharing = value })
        TestRunner:assertEqual(PictureMenu.refused(plugin), false, value)
        TestRunner:assertEqual(#rec.shown, 0, value)
    end
    -- the book's own Never
    book_values[BOOK] = { koassistant_book_nearby_text = false }
    TestRunner:assertEqual(PictureMenu.refused(plugin), true, "the book's")
    local opened
    PagePicker.show = function(_ui, o) opened = o return "the screen" end
    reset({ _picture_notice_seen = true })
    plugin.action_service = { getHighlightMenuActionObjects = function() return { explain } end, getAction = function() return nil end }
    TestRunner:assertEqual(PictureMenu.pick(plugin, 9, "the word"), "the screen")
    TestRunner:assertEqual(opened.page .. ", " .. opened.what, "9, the word")
    local bb = { free = function() end }
    opened.on_pick({ record = picture(), bb = bb, page = 9 }, { close = function() end })
    has(table.concat(rec:texts(), " | "), "Explain")
end)

TestRunner:test("the Attach row: judged for the chat's provider, a pick is staged, a Cancel is not", function()
    local opened
    PagePicker.show = function(_ui, o) opened = o return { close = function() end } end
    local calls = {}
    local opts = { features = stored, provider = "openai", ui = ui, done = function() calls[#calls + 1] = "done" end }
    reset({ nearby_text_sharing = "never", trusted_providers = { "ollama" } })
    opts.features = stored
    PictureMenu.attach(plugin, opts)
    TestRunner:assertEqual(opened, nil, "a trusted provider does not help a chat with another one")
    TestRunner:assertEqual(#calls, 0)
    reset({ nearby_text_sharing = "ask" })
    opts.features = stored
    PictureMenu.attach(plugin, opts)
    TestRunner:assertEqual(#calls, 0)
    opened.on_cancel()
    TestRunner:assertEqual(#calls, 1, "a Cancel brings the window back")
    TestRunner:assertEqual(#(Attachments.getList() or {}), 0)
    local freed, closed = 0, 0
    opened.on_pick({ record = picture("page", "7"), bb = { free = function() freed = freed + 1 end } },
        { close = function() closed = closed + 1 end })
    TestRunner:assertEqual(freed .. "," .. closed, "1,1")
    local entry = Attachments.getList()[1]
    TestRunner:assertEqual(entry.type .. "/" .. entry.label .. "/" .. entry.path, "picture/Image: page 7/" .. BOOK)
    TestRunner:assertEqual(#rec.shown, 0, "nothing is asked at a pick")
end)

-- (a window shown while KOReader's keyboard is up opens beneath it, its buttons
-- behind the keys: the keyboard goes before anything can ask. What the other
-- buttons open: WindowButtons.overKeyboard, test_window_buttons)
TestRunner:test("the keyboard is away before a Send can ask anything", function()
    local f = assert(io.open(PLUGIN_DIR .. "/koassistant/ui/dialogs.lua", "r"))
    local dialogs = f:read("*a")
    f:close()
    local before_asking = assert(dialogs:match("Type a message first, or tap an action button%.(.-)\n%s*local scope_block\n"),
        "the start of the input window's Send")
    has(before_asking, "input_dialog:onCloseKeyboard()", "Send")
end)

TestRunner:test("the Attach list has the page's row, after the notebook", function()
    reset({})
    Dialogs.showAttachMenu({ configuration = { provider = "anthropic", features = stored }, ui = ui, plugin = plugin,
        document_path = BOOK, chips_book_or_highlight = true }).open()
    TestRunner:assertEqual(#rec.shown, 1)
    has(table.concat(rec:texts(), " | "), "Notebook (this book) | Select from Page Image… | Artifact…")
end)

TestRunner:test("the same menu on a picture's own list (B965): no note there, nothing asked at a pick, the chat's list untouched", function()
    reset({})
    Attachments.add({ type = "chat", label = "staged for the chat", text = "x" })
    local own, changed = { { type = "chat", label = "Who is Mara?", text = "x" } }, 0
    local menu = Dialogs.showAttachMenu({ configuration = { provider = "anthropic", features = stored }, ui = ui, plugin = plugin,
        document_path = BOOK, chips_book_or_highlight = true, list = own, providers = { "anthropic", "openai" },
        on_change = function() changed = changed + 1 end })
    menu.open()
    TestRunner:assertEqual(titleOf(rec:top()), "Attach to this picture")
    TestRunner:assertEqual(table.concat(rec:texts(), " | "),
        "Attached (1): manage… | Notebook (this book) | Select from Page Image… | Artifact… | Chat… | Text file… | Cancel")
    -- the notebook, on Ask: on the list at once (its question comes with Generate)
    local Notebook = require("koassistant.chat.notebook")
    local read = Notebook.readForRequest
    Notebook.readForRequest = function() return "Mara limps." end
    rec:tap("Notebook (this book)")
    TestRunner:assertEqual(#rec.stack, 0, "no question, and the menu is gone")
    TestRunner:assertEqual(Attachments.labels(own), "Who is Mara?, Notebook (this book)")
    TestRunner:assertEqual(changed, 1)
    TestRunner:assertEqual(own[2].once, nil)
    TestRunner:assertEqual(Attachments.labels(), "staged for the chat")
    -- on Never for one of those who get it: told at once
    book_values[BOOK] = { [require("koassistant.books.book_settings").PRIVACY_KEY_OF_KIND.notebook] = false }
    menu.open()
    rec:tap("Notebook (this book)")
    has(titleOf(rec:top()), "Attach needs")
    TestRunner:assertEqual(#own, 2)
    Notebook.readForRequest = read
    -- its manage list: taken off this list alone
    rec.stack = {}
    menu.manage()
    TestRunner:assertEqual(titleOf(rec:top()), "Attached to this picture")
    rec:tap("Remove: Who is Mara?")
    rec:tap("Close")
    TestRunner:assertEqual(Attachments.labels(own), "Notebook (this book)")
    TestRunner:assertEqual(Attachments.count(), 1)
    -- the chat's menu has the Note row too (what its picks do: test_attach_asks)
    reset({})
    Dialogs.showAttachMenu({ configuration = { provider = "anthropic", features = stored }, ui = ui, plugin = plugin,
        document_path = BOOK, chips_book_or_highlight = true }).open()
    has(table.concat(rec:texts(), " | "), "Text file… | Note… | Cancel")
    TestRunner:assertEqual(titleOf(rec:top()), "Attach to this chat")
end)

TestRunner:test("a page picked for a picture goes on that picture's list", function()
    local opened
    PagePicker.show = function(_u, o) opened = o return { close = function() end } end
    local own, done = {}, 0
    local function attach()
        opened = nil
        PictureMenu.attach(plugin, { features = stored, provider = "ollama", providers = { "ollama", "openai" }, ui = ui,
            list = own, done = function() done = done + 1 end })
    end
    reset({ nearby_text_sharing = "never", trusted_providers = { "ollama" } })
    attach()
    TestRunner:assertEqual(opened, nil, "who draws may not have it: told at once")
    has(titleOf(rec:top()), "Select from Page Image")
    reset({})
    attach()
    opened.on_pick({ record = picture("page", "7") }, { close = function() end })
    TestRunner:assertEqual(Attachments.labels(own), "Image: page 7")
    TestRunner:assertEqual(Attachments.getList(), nil, "nothing is staged for the chat")
    TestRunner:assertEqual(done, 1)
end)

--------------------------------------------------------------------------------
print("\n  [what the chat's record says]")

TestRunner:test("a picture is the text around what was tapped, on the chat's record and at its next provider", function()
    TestRunner:assertEqual(table.concat(DataAccess.carriedKinds({ picture = { id = "x" } }), ","), "nearby_text")
    TestRunner:assertEqual(table.concat(DataAccess.carriedKinds({ _attached_kinds = { "notebook", "nearby_text" } }), ","), "notebook,nearby_text")
    TestRunner:assertEqual(table.concat(DataAccess.joinKinds({ "highlights" }, { "nearby_text", "book_text" }), ","), "book_text,highlights,nearby_text")
    TestRunner:assertEqual(DataAccess.joinKinds(nil, {}), nil, "nothing joined to nothing is no record")
    has(DataAccess.chatAmounts({ { pictures = { {} } } }).nearby_text, "image of the page")
    hasNot(DataAccess.chatAmounts({ {} }).nearby_text, "image")
end)

TestRunner:test("what is attached goes on the record of the chat it goes to", function()
    reset({})
    local text, pictures, kinds = Attachments.buildMessage({
        { type = "notebook", text = "NOTES", book_title = "B" },
        Attachments.makePicture(picture(), "Image: part of page 12", BOOK),
        { type = "note", text = "typed" },
    })
    has(text, "NOTES") has(text, "typed")
    has(text, "[Attached as a picture: a part of a page of the text the reader is reading]")
    TestRunner:assertEqual(#pictures, 1)
    TestRunner:assertEqual(table.concat(kinds, ","), "notebook,nearby_text")
    TestRunner:assertEqual((Attachments.buildMessage({})), nil)
    local _t, none = Attachments.buildMessage({ { type = "note", text = "typed" } })
    TestRunner:assertEqual(none, nil)
end)

TestRunner:test("an action's run keeps on its chat's record what was attached to it", function()
    local function record(features, staged, text)
        reset({ _picture_notice_seen = true })
        for _i, e in ipairs(staged) do Attachments.add(e) end
        local history
        answer = "An answer."
        run(explain, features, { text = text, done = function(h) history = h end })
        answer = nil
        TestRunner:assertEqual(sent, 1, "sent")
        assert(type(history) == "table", "the run came back with its chat")
        return table.concat(history.data_kinds or {}, ",")
    end
    local function features(more)
        local f = { _picture_notice_seen = true, _attachments_active = true }
        for k, v in pairs(more or {}) do f[k] = v end
        return f
    end
    TestRunner:assertEqual(record(features(), {}, "a passage"), "", "nothing attached, nothing on it")
    TestRunner:assertEqual(record(features(), { Attachments.makePicture(picture(), "Image: part of page 12", BOOK) }, "a passage"),
        "nearby_text", "a picture")
    -- (an artifact names what it was made from)
    TestRunner:assertEqual(record(features({ enable_book_text_extraction = true }),
        { { type = "artifact", label = "Summary", text = "WORDS", used_book_text = true } }, "a passage"),
        "book_text", "a saved result")
    TestRunner:assertEqual(record(onPicture(), {}), "nearby_text", "the picture the run is about")
end)

TestRunner:test("the last chat's opening message says whether it is about a picture", function()
    TestRunner:assertTrue(chat(picture()):isAboutPicture())
    local h = MessageHistory:new(nil, "Chat")
    h:addUserMessage("words", true)
    h:addUserMessage("an attachment", true, { picture() })
    TestRunner:assertFalse(h:isAboutPicture())
end)

--------------------------------------------------------------------------------

ModelOverrides.recordLearned, ModelOverrides.learned = saved_record, saved_learned
rec:restore()
for _i = #stood_in, 1, -1 do package.loaded[stood_in[_i].name] = stood_in[_i].value end
local mine = {}
for name in pairs(package.loaded) do
    if name:match("^koassistant%.") then mine[#mine + 1] = name end
end
for _i, name in ipairs(mine) do package.loaded[name] = nil end
for name, mod in pairs(loaded_before) do package.loaded[name] = mod end

return TestRunner:summary()
