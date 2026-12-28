--[[
The ways to a long press that picks from the picture of the page (B1039). The touch
itself is in test_page_picker.lua, its setting in test_book_settings.lua.

- the message after a long press on a page without text (main.lua, _saidNoText): its
  third button, there only where the setting could take that touch and nobody has decided
  yet; what it writes, and what it opens
- main.lua's calls: the wrapper goes on after the bypass's own, and what was read from a
  page is let go of when another one is shown and when the book is closed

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
local AskGPT = assert(load("local UIManager, _ = ...\nlocal AskGPT = {}\n" .. cut("_saidNoText") .. "return AskGPT",
    "=main.lua (cut)"))(require("ui/uimanager"), require("koassistant.core.gettext"))

local TEXT, SCAN = 3, 7    -- a page with text in the open book, and one without
local WAY = "Always do this in this book"

--- A reader whose long press selected nothing, and what it came to. `own` is what the
--- book holds, `more` changes the reader's screen before the message.
local function reader(own, features, more)
    local r = { book = { [KEY] = own }, flushed = 0, opened = {} }
    SDS.resolve = function()
        return {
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
local function message(r, what, selected)
    rec.stack = {}
    TestRunner:assertEqual(r.plugin:_saidNoText("", what, selected), true)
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
    TestRunner:assertEqual(message(reader("always"), nil, selection(SCAN)), TWO, "on for it")
    TestRunner:assertEqual(message(reader(nil, { page_hold = "no_text" }), nil, selection(SCAN)), TWO, "on for all books")
    TestRunner:assertEqual(message(reader(), nil, selection(TEXT)), TWO, "a page with text, pressed on its white")
    TestRunner:assertEqual(message(reader(), "page"), TWO, "Translate Page: no finger was on the page")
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
