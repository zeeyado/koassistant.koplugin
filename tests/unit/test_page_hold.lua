--[[
The ways to a long press that picks from the picture of the page (B1039). The touch
itself is in test_page_picker.lua, its setting in test_book_settings.lua.

- the message after a long press on a page without text (main.lua, _saidNoText): its
  third button, there only where the setting could take that touch and nobody has decided
  yet; what it writes, and what it opens
- main.lua's calls: the wrapper goes on after the bypass's own, and what was read from a
  page is let go of when another one is shown and when the book is closed
- Translate Page (B1152): the page's text or its image, as the same choice says; its message
  on a page without text; Google Translate, which takes text alone

Run: lua tests/unit/test_page_hold.lua  (or lua tests/run_tests.lua --unit)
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

-- (one Lua process runs every test file: this one loads its own copies of the plugin's
-- modules, and puts the earlier ones back at its end)
local loaded_before = {}
for name, mod in pairs(package.loaded) do
    if name:match("^koassistant%.") then loaded_before[name] = mod end
end
for name in pairs(loaded_before) do package.loaded[name] = nil end

local rec = require("ui_recorder").install()
local TestRunner = require("test_runner"):new()

local BookSettings = require("koassistant.books.book_settings")
local SDS = require("koassistant.storage.doc_settings")
local KEY = BookSettings.KEY_PAGE_HOLD

print("")
print(string.rep("=", 50))
print("  Read Pages as Images: the ways to it (B1039)")
print(string.rep("=", 50))

local handle = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
local main_src = handle:read("*a")
handle:close()
local function cut(name)
    local s = assert(main_src:find("\nfunction AskGPT:" .. name .. "(", 1, true), "main.lua has no AskGPT:" .. name)
    local e = assert(main_src:find("\nend\n", s, true))
    return main_src:sub(s + 1, e + 4)
end
local runs, configuration = {}, { provider = "anthropic", features = {} }
local AskGPT = assert(load("local UIManager, _, InfoMessage, logger, Dialogs, configuration = ...\nlocal AskGPT = {}\n"
    .. cut("_saidNoText") .. cut("translateCurrentPage") .. "return AskGPT",
    "=main.lua (cut)"))(require("ui/uimanager"), require("koassistant.core.gettext"), require("ui/widget/infomessage"),
    require("koassistant.core.logger"),
    { executeDirectAction = function(_ui, action, text, _config, _plugin, opts)
        runs[#runs + 1] = { what = "text", text = text, action = action, variant = opts and opts.run_variant }
    end }, configuration)

local TEXT, SCAN = 3, 7    -- a page with text in the open book, and one without
local WAY = "Always do this in this book"

--- A reader whose long press selected nothing, and what it came to. `own` is what the
--- book holds (OF_FOLDER: its folder says Off), `more` changes the reader's screen before
--- the message.
local OF_FOLDER = {}
local function reader(own, features, more)
    local of_folder = own == OF_FOLDER
    if of_folder then own = "off" end
    local r = { book = { [KEY] = own }, flushed = 0, opened = {} }
    SDS.resolve = function()
        return {
            lookup = of_folder and function(_s, key) return r.book[key], r.book[key] and "folder", "/books" end or nil,
            readSetting = function(_s, key) return r.book[key] end,
            saveSetting = function(_s, key, value) r.book[key] = value end,
            flush = function() r.flushed = r.flushed + 1 end,
        }
    end
    local ui = {
        paging = {},
        document = { file = "/books/a scan.pdf", configurable = {},
            getPageTextBoxes = function(_doc, page) return page == TEXT and { {}, {} } or nil end },
        highlight = { view = { highlight = { disabled = false } } },
    }
    if more then more(ui) end
    r.plugin = setmetatable({
        ui = ui,
        settings = { readSetting = function() return features or {} end },
        onKOAssistantSelectFromPage = function(_p, selected) r.opened[#r.opened + 1] = selected or "nothing" end,
    }, { __index = AskGPT })
    return r
end
local function selection(page)
    return { text = "", pos0 = { page = page, x = 100, y = 200 }, pos1 = { page = page, x = 180, y = 200 }, sboxes = { {} } }
end
-- The buttons of the message that came, as the reader sees them
local function message(r, page, selected)
    rec.stack = {}
    TestRunner:assertEqual(r.plugin:_saidNoText("", page, selected), true)
    TestRunner:assertEqual(#rec.stack, 1)
    return table.concat(rec:texts(), " | ")
end

TestRunner:test("a long press on a scan's page: the message says it can be had by itself, turns it on for this book and opens the tool", function()
    local r, selected = reader(), selection(SCAN)
    TestRunner:assertEqual(message(r, nil, selected), "Select from Page Image | Close | " .. WAY)
    local text = rec:top().text
    TestRunner:assertTrue(text:find("^There is no text in this selection%.") ~= nil, text)
    TestRunner:assertTrue(text:find("\n\nA long-press on such a page can do that by itself.", 1, true) ~= nil, text)
    TestRunner:assertTrue(text:find("Book Settings turns it off again.", 1, true) ~= nil, "the way back is named")
    TestRunner:assertEqual(tostring(r.book[KEY]) .. " " .. r.flushed .. " " .. #r.opened, "nil 0 0", "nothing before a tap")
    -- the first button is for this once
    rec:tap("Select from Page Image")
    TestRunner:assertEqual(tostring(r.book[KEY]) .. " " .. #r.opened, "nil 1")
    rec:tap(WAY)
    TestRunner:assertEqual(r.book[KEY] .. " " .. r.flushed .. " " .. #r.opened, "no_text 1 2")
    TestRunner:assertEqual(r.opened[2], selected, "around what was pressed")
    -- it is decided now
    TestRunner:assertEqual(message(r, nil, selected), "Select from Page Image | Close")
    TestRunner:assertEqual(rec:top().text:find("by itself", 1, true), nil)
end)

TestRunner:test("it is not offered where somebody has decided, nor where it would take no touch", function()
    local TWO = "Select from Page Image | Close"
    TestRunner:assertEqual(message(reader("off"), nil, selection(SCAN)), TWO, "off for this book")
    TestRunner:assertEqual(message(reader(OF_FOLDER), nil, selection(SCAN)), TWO, "off for its folder")
    TestRunner:assertEqual(message(reader("always"), nil, selection(SCAN)), TWO, "on for it")
    TestRunner:assertEqual(message(reader(nil, { page_hold = "no_text" }), nil, selection(SCAN)), TWO, "on for all books")
    TestRunner:assertEqual(message(reader(), nil, selection(TEXT)), TWO, "a page with text, pressed on its white")
    TestRunner:assertEqual(message(reader(), nil, { text = "", pos0 = "/body/p[1].0" }), TWO)
    for name, more in pairs({
        ["a book whose text flows"] = function(ui) ui.paging = nil end,
        ["KOReader's own setting: nothing on a long press"] = function(ui) ui.highlight.view.highlight.disabled = true end,
        ["the page's text laid out anew"] = function(ui) ui.document.configurable.text_wrap = 1 end,
    }) do
        TestRunner:assertEqual(message(reader(nil, nil, more), nil, selection(SCAN)), TWO, name)
    end
    -- a comic, where KOReader's Panel zoom is on: the book's own choice goes before it
    TestRunner:assertEqual(message(reader(nil, nil, function(ui) ui.highlight.panel_zoom_enabled = true end), nil, selection(SCAN)),
        TWO .. " | " .. WAY)
end)

TestRunner:test("a selection with words says nothing", function()
    local r = reader()
    rec.stack = {}
    TestRunner:assertEqual(r.plugin:_saidNoText("a word", nil, selection(SCAN)), false)
    TestRunner:assertEqual(#rec.stack, 0)
end)

-- ── Translate Page (B1152) ─────────────────────────────────────────────────

local TRANSLATE = { id = "translate", text = "Translate" }

--- Translate Page on a page, in a book that holds `own`, by this translator. What it did:
--- "image 7", "text" with who translated, or the message that came.
local function translatePage(page, own, features, variant, more)
    local r = reader(own, features, more)
    runs, rec.stack = {}, {}
    configuration.features = features or {}
    r.plugin.updateConfigFromSettings = function() end
    r.plugin._openBookDS = function() return nil end
    r.plugin._scrubContextFeatures = function() end
    r.plugin._translateAction = function() return TRANSLATE end
    r.plugin._withPageAccess = function(_p, _action, f, _provider, run)
        r.asked = (r.asked or 0) + 1
        r.asked_for = BookSettings.resolveTranslateEngine(nil, f)
        run()
    end
    local stubs = {
        ["koassistant.request.context_extractor"] = { new = function()
            return { getVisiblePageText = function() return { text = page == TEXT and "The page's words." or "" } end }
        end },
        ["koassistant.ui.page_capture"] = { pages = function() return { page } end },
        ["koassistant.ui.picture_menu"] = { runOnPage = function(plugin, action, image_page, image_variant)
            TestRunner:assertTrue(plugin == r.plugin and action == TRANSLATE, "the reader's own Translate")
            runs[#runs + 1] = { what = "image", page = image_page, variant = image_variant }
        end },
    }
    r.with = function(fn)
        local kept = {}
        for name, stub in pairs(stubs) do kept[name], package.loaded[name] = package.loaded[name] or false, stub end
        local ok, err = pcall(fn)
        for name in pairs(stubs) do package.loaded[name] = kept[name] or nil end
        if not ok then error(err, 0) end
    end
    r.did = function()
        local out = {}
        for _i, run in ipairs(runs) do
            out[#out + 1] = run.what .. (run.what == "image" and " " .. tostring(run.page) or " by " .. tostring(r.asked_for))
        end
        if #rec.stack > 0 then out[#out + 1] = table.concat(rec:texts(), " | ") end
        return table.concat(out, "; ")
    end
    r.with(function() r.plugin:translateCurrentPage(variant) end)
    return r
end
local ASKS = "Translate the Image | Close | Select from Page Image"

TestRunner:test("Translate Page takes the page's image where pages are read as images, for the book or for all", function()
    for name, case in pairs({
        ["off, a page with text"] = { TEXT, nil, nil, "text by ai" },
        ["pages without text, a page with text"] = { TEXT, "no_text", nil, "text by ai" },
        ["pages without text, a scanned page"] = { SCAN, "no_text", nil, "image 7" },
        ["the same for all books"] = { SCAN, nil, { page_hold = "no_text" }, "image 7" },
        ["every page, a page with text"] = { TEXT, "always", nil, "image 3" },
        ["every page for all books, off for this one"] = { TEXT, "off", { page_hold = "always" }, "text by ai" },
    }) do
        local r = translatePage(case[1], case[2], case[3])
        TestRunner:assertEqual(r.did(), case[4], name)
        TestRunner:assertEqual(r.asked, case[4]:find("^text") and 1 or nil, name .. ": the page's text is asked for only where it goes")
    end
    -- a book whose text flows has no pages of its own: the choice for all books is not its
    local r = translatePage(TEXT, nil, { page_hold = "always" }, nil, function(ui) ui.paging = nil end)
    TestRunner:assertEqual(r.did(), "text by ai")
    -- a run option (another model for this once) goes along
    r = translatePage(SCAN, "no_text", nil, { provider = "gemini", model = "a-model" })
    TestRunner:assertEqual(runs[1].variant and runs[1].variant.model, "a-model")
end)

TestRunner:test("on a page without text the message translates its image: this once, or from now on in this book", function()
    local r = translatePage(SCAN)
    TestRunner:assertEqual(r.did(), ASKS .. " | " .. WAY, "nothing is sent by itself")
    local text = rec:top().text
    TestRunner:assertTrue(text:find("^There is no text on this page%.") ~= nil, text)
    TestRunner:assertTrue(text:find("on every page without text in this book", 1, true) ~= nil, text)
    TestRunner:assertTrue(text:find("Book Settings turns it off again.", 1, true) ~= nil, "the way back is named")
    r.with(function() rec:tap("Translate the Image") end)
    TestRunner:assertEqual(#runs .. " " .. runs[1].what .. " " .. tostring(r.book[KEY]), "1 image nil", "this once")
    r.with(function() rec:tap("Select from Page Image") end)
    TestRunner:assertEqual(#runs .. " " .. #r.opened .. " " .. r.opened[1], "1 1 nothing", "or a part of it")
    r.with(function() rec:tap(WAY) end)
    TestRunner:assertEqual(#runs .. " " .. runs[2].what .. " " .. r.book[KEY] .. " " .. r.flushed, "2 image no_text 1")
    -- decided already: it is not offered
    TestRunner:assertEqual(translatePage(SCAN, "off").did(), ASKS, "off for this book")
    TestRunner:assertEqual(translatePage(SCAN, OF_FOLDER).did(), ASKS, "off for its folder")
    TestRunner:assertEqual(translatePage(SCAN, nil, nil, nil, function(ui) ui.paging = nil end).did(), ASKS, "a book whose text flows")
end)

TestRunner:test("Google Translate takes text: with it the image goes to the AI model on a tap, never by itself", function()
    for name, case in pairs({
        ["the reader's translator"] = { { translate_engine = "machine" } },
        ["KOReader's own, taken over"] = { nil, { engine = "machine" } },
    }) do
        local features, variant = case[1], case[2]
        TestRunner:assertEqual(translatePage(TEXT, nil, features, variant).did(), "text by machine", name)
        for _i, own in ipairs({ false, "no_text", "always" }) do
            local r = translatePage(SCAN, own or nil, features, variant)
            TestRunner:assertEqual(r.did(), ASKS, name .. ", " .. tostring(own) .. ": nothing is offered for good")
            r.with(function() rec:tap("Translate the Image") end)
            TestRunner:assertEqual(#runs .. " " .. runs[1].what .. " " .. tostring(runs[1].variant), "1 image nil", name)
        end
        -- a page with text, in a book whose every page is read as an image
        local r = translatePage(TEXT, "always", features, variant)
        TestRunner:assertEqual(r.did(), "Translate the Image | Close | Translate the text with Google", name)
        TestRunner:assertTrue(rec:top().text:find("Google Translate takes text only", 1, true) ~= nil)
        r.with(function() rec:tap("Translate the Image") end)
        TestRunner:assertEqual(runs[1].what .. " " .. runs[1].page .. " " .. tostring(runs[1].variant), "image 3 nil", name)
        rec.stack = {}
        r = translatePage(TEXT, "always", features, variant)
        r.with(function() rec:tap("Translate the text with Google") end)
        TestRunner:assertEqual(#runs .. " " .. runs[1].what .. " " .. r.asked_for .. " " .. runs[1].text, "1 text machine The page's words.", name)
    end
    -- the AI picked for this once: the choice counts
    TestRunner:assertEqual(translatePage(SCAN, "no_text", { translate_engine = "machine" }, { engine = "ai" }).did(), "image 7")
end)

TestRunner:test("main.lua puts the wrapper on after the bypass's own, and lets go of a page that is left", function()
    local ready = assert(main_src:match("self%.onReaderReady = function%(%)(.-)\n  end\n"))
    local bypass = assert(ready:find("self:syncHighlightBypass()", 1, true))
    local wrapper = assert(ready:find('require("koassistant.ui.page_hold").install(self)', 1, true), "installed when a book is opened")
    TestRunner:assertTrue(bypass < wrapper, "a touch that is ours never reaches the bypass's functions")
    TestRunner:assertTrue(cut("onPageUpdate"):find('require("koassistant.ui.page_hold").onPage(pageno)', 1, true) ~= nil)
    TestRunner:assertTrue(cut("onCloseDocument"):find('require("koassistant.ui.page_hold").forget()', 1, true) ~= nil)
end)

rec:restore()
local mine = {}
for name in pairs(package.loaded) do
    if name:match("^koassistant%.") then mine[#mine + 1] = name end
end
for _idx, name in ipairs(mine) do package.loaded[name] = nil end
for name, mod in pairs(loaded_before) do package.loaded[name] = mod end

return TestRunner:summary()
