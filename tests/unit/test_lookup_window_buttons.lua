-- The plugin's buttons on KOReader's lookup windows, built again and again
-- (B856; the maintainer, 2026-12-08: "our new Chat button causes more and more
-- chat buttons to open every time you open it ... it also didn't show up in
-- the full size wikipedia window").
--
-- KOReader builds a Wikipedia window's button rows on the dictionary module's
-- stored default layout itself (a dictionary window's on a copy) and appends
-- every plugin's transient row to it. The Chat button is the first button of
-- ours that shows on a Wikipedia window, so each such window left one more
-- Chat row in the layout every later lookup window starts from.
--
-- main.lua's own patchLookupWindowButtons and lookupChatButton, cut from the
-- source and run on a stand-in of KOReader's window class whose build does
-- what KOReader's does (the control: without the patch the rows multiply).
--
-- Run: lua tests/unit/test_lookup_window_buttons.lua  (or lua tests/run_tests.lua --unit)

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
print("  KOReader's lookup windows: the plugin's buttons, once each")
print(string.rep("=", 50))

-- What this file replaces, put back at the end (one process runs every file)
-- (what was not loaded is unloaded again)
local REPLACED, SAVED = { "util", "ui/widget/dictquicklookup", "koassistant.ui.action_hold" }, {}
for _i, name in ipairs(REPLACED) do SAVED[name] = package.loaded[name] end

local function deepCopy(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for k, v in pairs(t) do out[k] = deepCopy(v) end
    return out
end
package.loaded["util"] = { tableDeepCopy = deepCopy }
package.loaded["koassistant.ui.action_hold"] = { show = function() end }

local DictButtons = require("koassistant.ui.dict_buttons")
local ActionService = { getActionDisplayText = function(action) return action.text end, tapIndicatorOpts = function() end }
local logger = { warn = function() end }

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
local function loadPlugin()
    return assert(load(table.concat({
        "local ActionService, logger, liveInstance, Constants, _ = ...",
        "local AskGPT = {}",
        cut("lookupChatButton"),
        cut("patchLookupWindowButtons"),
        cut("patchLookupWindowSize"),
        cut("_runInLookupWindow"),
        cut("syncDictButtons"),
        cut("onDictButtonsReady"),
        "return AskGPT",
    }, "\n"), "=main.lua (cut)"))(ActionService, logger, function(fallback) return fallback end,
        require("koassistant.core.constants"), function(text) return text end)
end

-- KOReader's window class, as far as its rows go: what DictQuickLookup's
-- buildButtonLayout and populatePluginButtons do with the stored layout and
-- with plugins' conditional buttons (2026.07 to the nightlies of December 2026)
local function newClass()
    local Class = {}
    Class.__index = Class
    function Class:buildButtonLayout()
        local pool = {
            prev_dict = { id = "prev_dict" }, highlight = { id = "highlight" }, next_dict = { id = "next_dict" },
            wikipedia = { id = "wikipedia" }, search = { id = "search" }, close = { id = "close", text = "Close" },
            save = { id = "save", text = "Save as EPUB" },
        }
        if self.is_wiki_fullpage then
            return { { pool.save, pool.close } }
        end
        local dictionary = self.ui.dictionary
        local default_layout = dictionary.default_layout
        local extra = {}
        local ids = {}
        for id in pairs(dictionary._dict_buttons) do ids[#ids + 1] = id end
        table.sort(ids)
        local row = {}
        for _i, id in ipairs(ids) do
            local spec = dictionary._dict_buttons[id]
            if not spec.show_func or spec.show_func(self) then
                pool[id] = { id = id, text = spec.text }
                row[#row + 1] = id
            end
        end
        if #row > 0 then extra[#extra + 1] = row end
        local layout
        if self.is_wiki then
            layout = default_layout  -- KOReader's own: no copy
        else
            layout = deepCopy(default_layout)
        end
        for _i, r in ipairs(extra) do table.insert(layout, r) end
        local buttons = {}
        for _i, r in ipairs(layout) do
            local out = {}
            for _j, id in ipairs(r) do
                if pool[id] then out[#out + 1] = pool[id] end
            end
            if #out > 0 then buttons[#buttons + 1] = out end
        end
        return buttons
    end
    return Class
end

local CHAT = { id = "lookup_chat", text = "Chat", local_handler = "lookup_chat", menu_button = true, popup_only = true }
local DEFINE = { id = "quick_define", text = "Quick Define" }

-- A reader with the plugin's buttons registered as syncDictButtons registers them
local function newReader(AskGPT, actions, features)
    local ui = { document = { file = "/books/a.epub" } }
    ui.dictionary = {
        default_layout = { { "prev_dict", "highlight", "next_dict" }, { "wikipedia", "search", "close" } },
        _dict_buttons = {},
    }
    local plugin = setmetatable({
        ui = ui,
        settings = { readSetting = function() return features or {} end },
        action_service = { getDictionaryPopupActionObjects = function() return actions end },
    }, { __index = AskGPT })
    ui.koassistant = plugin
    for i, action in ipairs(actions) do
        local act = action
        local spec = DictButtons.scaffold(act, i, act.text, features or {})
        spec.show_func = function(popup) return DictButtons.shouldShow(popup, act, true) end
        ui.dictionary._dict_buttons[spec.id] = spec
    end
    return ui, plugin
end
local function window(Class, ui, o)
    local w = setmetatable({ ui = ui, word = "Lantern", dict_index = 1,
        results = { { dict = "Wikipedia EN", word = "Lantern", definition = "A lantern is a light." } } }, Class)
    for k, v in pairs(o or {}) do w[k] = v end
    return w
end
local function count(rows, pattern)
    local n = 0
    for _i, row in ipairs(rows) do
        for _j, b in ipairs(row) do
            if tostring(b.text):find(pattern) then n = n + 1 end
        end
    end
    return n
end
local function texts(rows)
    local out = {}
    for _i, row in ipairs(rows) do
        local r = {}
        for _j, b in ipairs(row) do r[#r + 1] = tostring(b.text or b.id) end
        out[#out + 1] = table.concat(r, ",")
    end
    return table.concat(out, " / ")
end

TestRunner:test("the control: KOReader's own build leaves one more Chat row at every Wikipedia window", function()
    local Class = newClass()
    local ui = newReader(loadPlugin(), { DEFINE, CHAT })
    local seen = {}
    for i = 1, 3 do
        seen[i] = count(window(Class, ui, { is_wiki = true }):buildButtonLayout(), "^Chat")
    end
    TestRunner:assertEqual(table.concat(seen, ","), "1,2,3", "one more each time, as reported")
    TestRunner:assertEqual(#ui.dictionary.default_layout, 5, "the stored layout took the rows")
    TestRunner:assertEqual(count(window(Class, ui, {}):buildButtonLayout(), "^Chat"), 4, "and the dictionary window shows them all")
end)

TestRunner:test("with the patch a Wikipedia window has one Chat button, however often one is built", function()
    local Class = newClass()
    package.loaded["ui/widget/dictquicklookup"] = Class
    local AskGPT = loadPlugin()
    local ui, plugin = newReader(AskGPT, { DEFINE, CHAT })
    plugin:patchLookupWindowButtons()
    local seen = {}
    for i = 1, 4 do
        seen[i] = count(window(Class, ui, { is_wiki = true }):buildButtonLayout(), "^Chat")
    end
    TestRunner:assertEqual(table.concat(seen, ","), "1,1,1,1", "one each time")
    TestRunner:assertEqual(#ui.dictionary.default_layout, 2, "the stored layout keeps its two rows")
    local rows = window(Class, ui, {}):buildButtonLayout()
    TestRunner:assertEqual(count(rows, "^Chat"), 1, "a dictionary window afterwards has one too")
    TestRunner:assertEqual(count(rows, "^Quick Define"), 1, "beside the word's actions")
    TestRunner:assertEqual(count(window(Class, ui, { is_wiki = true }):buildButtonLayout(), "^Quick Define"), 0,
        "a Wikipedia window still has none of the word's actions")
end)

TestRunner:test("the patch is installed once, and a second plugin instance adds nothing", function()
    local Class = newClass()
    package.loaded["ui/widget/dictquicklookup"] = Class
    local AskGPT = loadPlugin()
    local ui, plugin = newReader(AskGPT, { CHAT })
    plugin:patchLookupWindowButtons()
    local once = Class.buildButtonLayout
    plugin:patchLookupWindowButtons()
    TestRunner:assertTrue(Class.buildButtonLayout == once, "the same wrapper")
    TestRunner:assertEqual(count(window(Class, ui, { is_wiki_fullpage = true, is_wiki = true }):buildButtonLayout(), "^Chat"), 1,
        "one Chat button on the full page")
end)

TestRunner:test("the stored layout is put back when KOReader's build fails", function()
    local Class = newClass()
    Class.buildButtonLayout = function() error("the build broke", 0) end
    package.loaded["ui/widget/dictquicklookup"] = Class
    local AskGPT = loadPlugin()
    local ui, plugin = newReader(AskGPT, { CHAT })
    local stored = ui.dictionary.default_layout
    plugin:patchLookupWindowButtons()
    local ok, err = pcall(function() return window(Class, ui, { is_wiki = true }):buildButtonLayout() end)
    TestRunner:assertFalse(ok, "the error is the caller's")
    TestRunner:assertTrue(tostring(err):find("the build broke", 1, true) ~= nil, "with its own words")
    TestRunner:assertTrue(ui.dictionary.default_layout == stored, "and the stored layout is the stored one again")
end)

TestRunner:test("the full-page article gets the Chat button between its two buttons, where the reader has it", function()
    local Class = newClass()
    package.loaded["ui/widget/dictquicklookup"] = Class
    local AskGPT = loadPlugin()
    local ui, plugin = newReader(AskGPT, { DEFINE, CHAT }, { show_koa_suffix_in_dictionary = false })
    plugin:patchLookupWindowButtons()
    local started
    plugin.chatAboutLookup = function(_self, popup) started = popup end
    local w = window(Class, ui, { is_wiki = true, is_wiki_fullpage = true })
    local rows = w:buildButtonLayout()
    TestRunner:assertEqual(texts(rows), "Save as EPUB,Chat,Close", "Save as EPUB, Chat, Close")
    rows[1][2].callback()
    TestRunner:assertTrue(started == w, "its tap starts the chat about that window")

    -- not in the reader's list Dictionary Window Buttons: no button
    local ui2, plugin2 = newReader(AskGPT, { DEFINE })
    TestRunner:assertEqual(texts(window(Class, ui2, { is_wiki = true, is_wiki_fullpage = true }):buildButtonLayout()),
        "Save as EPUB,Close", "none when the list has no Chat button")
    TestRunner:assertTrue(plugin2 ~= nil, "(a reader of its own)")
    -- the dictionary buttons turned off: no button
    local ui3 = newReader(AskGPT, { CHAT }, { enable_dictionary_hook = false })
    TestRunner:assertEqual(texts(window(Class, ui3, { is_wiki = true, is_wiki_fullpage = true }):buildButtonLayout()),
        "Save as EPUB,Close", "none with the dictionary buttons turned off")
    -- nothing shown (a failed request): no button
    local ui4 = newReader(AskGPT, { CHAT })
    TestRunner:assertEqual(texts(window(Class, ui4, { is_wiki = true, is_wiki_fullpage = true,
        results = { { dict = "Wikipedia EN", word = "Lantern", definition = "", no_result = true } } }):buildButtonLayout()),
        "Save as EPUB,Close", "none where the window shows no article")
end)

TestRunner:test("a failure of the plugin's own button leaves KOReader's row as it is", function()
    local Class = newClass()
    package.loaded["ui/widget/dictquicklookup"] = Class
    local AskGPT = loadPlugin()
    local ui, plugin = newReader(AskGPT, { CHAT })
    plugin:patchLookupWindowButtons()
    plugin.lookupChatButton = function() error("no button today") end
    TestRunner:assertEqual(texts(window(Class, ui, { is_wiki = true, is_wiki_fullpage = true }):buildButtonLayout()),
        "Save as EPUB,Close", "the two buttons")
end)

TestRunner:test("a KOReader from before the button API is left alone", function()
    local Class = {}
    package.loaded["ui/widget/dictquicklookup"] = Class
    local AskGPT = loadPlugin()
    local _ui, plugin = newReader(AskGPT, { CHAT })
    plugin:patchLookupWindowButtons()
    TestRunner:assertTrue(Class.buildButtonLayout == nil and Class._koassistant_layout_patched == nil, "nothing installed")
end)

-- B1161: two fingers moved apart on KOReader's window, or Shift and Home, make
-- it larger: KOReader looks its word up again for a new window, and nothing
-- the plugin had handed to the first one went along
TestRunner:test("KOReader's dictionary window made larger hands on what it knew of its lookup", function()
    local calls
    local Class = {}
    Class.__index = Class
    function Class:setTemporaryLargeWindowMode()
        local d = self.ui.dictionary
        calls[#calls + 1] = tostring(d._koassistant_non_reader_lookup) .. " " .. tostring(d._koassistant_lookup_book)
            .. " " .. tostring(d._koassistant_lookup_window and d._koassistant_lookup_window.kind)
        return not self.is_large
    end
    package.loaded["ui/widget/dictquicklookup"] = Class
    local AskGPT = loadPlugin()
    local ui, plugin = newReader(AskGPT, {})
    plugin:patchLookupWindowSize()
    local once = Class.setTemporaryLargeWindowMode
    plugin:patchLookupWindowSize()
    TestRunner:assertTrue(Class.setTemporaryLargeWindowMode == once, "installed once")
    TestRunner:assertTrue(cut("init"):find("\n  self:patchLookupWindowSize()\n", 1, true) ~= nil, "as the plugin starts")
    calls = {}
    local of_a_chat = { _koassistant_non_reader = true, _koassistant_lookup_book = "/books/b.epub",
        _koassistant_lookup_window = { kind = "chat", for_word = "Lantern" } }
    TestRunner:assertEqual(window(Class, ui, of_a_chat):setTemporaryLargeWindowMode(), true)
    TestRunner:assertEqual(calls[1], "true /books/b.epub chat")
    TestRunner:assertEqual(ui.dictionary._koassistant_lookup_book, "/books/b.epub", "waiting for the larger window")
    -- a word of the page: nothing of the lookup before it
    TestRunner:assertEqual(window(Class, ui, {}):setTemporaryLargeWindowMode(), true)
    TestRunner:assertEqual(calls[2], "nil nil nil")
    -- it is large already: no lookup follows, so nothing is left for a later one
    of_a_chat.is_large = true
    TestRunner:assertEqual(window(Class, ui, of_a_chat):setTemporaryLargeWindowMode(), false)
    TestRunner:assertEqual(ui.dictionary._koassistant_lookup_book, nil)
    -- a Wikipedia window looks its article up again by a module of its own
    of_a_chat.is_large, of_a_chat.is_wiki = nil, true
    TestRunner:assertEqual(window(Class, ui, of_a_chat):setTemporaryLargeWindowMode(), true)
    TestRunner:assertEqual(calls[4], "nil nil nil")
    -- a KOReader from before it could: nothing to patch
    local old = {}
    package.loaded["ui/widget/dictquicklookup"] = old
    plugin:patchLookupWindowSize()
    TestRunner:assertEqual(next(old), nil)
end)

TestRunner:test("on a KOReader from before the button API its window knows the same of its lookup", function()
    package.loaded["ui/widget/dictquicklookup"] = { window_list = {} }
    local ui, plugin = newReader(loadPlugin(), { DEFINE }, { show_koa_suffix_in_dictionary = false })
    local ran = {}
    plugin.executeDictAction = function(_s, action, word, popup, non_reader, book)
        ran[#ran + 1] = { action = action.id, word = word, popup = popup, said = tostring(non_reader) .. " " .. tostring(book) }
    end
    local dictionary = ui.dictionary
    dictionary._koassistant_non_reader_lookup, dictionary._koassistant_lookup_book = true, "/books/b.epub"
    dictionary._koassistant_lookup_window = { kind = "chat", for_word = "lantern", at = os.time() }
    local popup, rows = { word = "lantern" }, { { "KOReader's own" } }
    plugin:onDictButtonsReady(popup, rows)
    TestRunner:assertEqual(rows[2][1].text, "Quick Define")
    rows[2][1].callback()
    TestRunner:assertEqual(ran[1].action .. " " .. ran[1].word .. " " .. ran[1].said, "quick_define lantern true /books/b.epub")
    TestRunner:assertTrue(ran[1].popup == popup)
    -- kept on the window: made larger, it hands them on
    local known = DictButtons.knownBy(popup)
    TestRunner:assertEqual(known.lookup_book, "/books/b.epub")
    TestRunner:assertEqual(known.non_reader, true)
    TestRunner:assertEqual(known.lookup_window.kind, "chat")
    TestRunner:assertEqual(dictionary._koassistant_lookup_book, nil, "and taken off the dictionary module")
    -- a word of the page
    popup, rows = { word = "table" }, { { "KOReader's own" } }
    plugin:onDictButtonsReady(popup, rows)
    rows[2][1].callback()
    TestRunner:assertEqual(ran[2].said, "false nil")
end)

TestRunner:test("a button of that window, tapped or held for another way, runs at the place the window knows", function()
    local HOLD = "koassistant.ui.action_hold"
    local real_hold, held = package.loaded[HOLD], nil
    package.loaded[HOLD] = { show = function(_plugin, _action, o) held = o end }
    package.loaded["ui/widget/dictquicklookup"] = { window_list = {} }
    local ok, err = pcall(function()
        for _i, new_api in ipairs({ true, false }) do
            local ui, plugin = newReader(loadPlugin(), { DEFINE }, { show_koa_suffix_in_dictionary = false })
            ui.highlight = {}
            local ran = {}
            plugin.executeDictAction = function(_s, action, word, _popup, non_reader, book, variant)
                local place = ui.highlight.selected_text
                ran[#ran + 1] = action.id .. " " .. word .. " " .. tostring(place and place.pos0) .. " " .. tostring(non_reader)
                    .. " " .. tostring(book) .. " " .. tostring(variant and variant.quick)
            end
            -- (kept with the small popup's +: the window has the passage, KOReader no selection)
            local popup = { word = "lantern", _koassistant_keep_selection = { text = "lantern", pos0 = "p0", pos1 = "p1" } }
            if new_api then
                ui.dictionary._dict_buttons = {}
                ui.dictionary.addToDictButtons = function(self, spec) self._dict_buttons[spec.id] = spec end
                plugin:syncDictButtons()
                local spec = ui.dictionary._dict_buttons[DictButtons.specId(1, "quick_define")]
                TestRunner:assertEqual(spec.show_func(popup), true)
                spec.callback(popup)
                spec.hold_callback(popup)
                held.run({ quick = true })
                TestRunner:assertEqual(ran[2], "quick_define lantern p0 false nil true")
            else
                local rows = { { "KOReader's own" } }
                plugin:onDictButtonsReady(popup, rows)
                rows[2][1].callback()
            end
            TestRunner:assertEqual(ran[1], "quick_define lantern p0 false nil nil", new_api and "today's KOReader" or "an older one")
            TestRunner:assertEqual(ui.highlight.selected_text, nil)
        end
    end)
    package.loaded[HOLD] = real_hold
    if not ok then error(err, 0) end
end)

TestRunner:test("the pure parts: a copy for the build, a button into a fixed row", function()
    local dictionary = { default_layout = { { "a" } } }
    local stored = dictionary.default_layout
    local rows = DictButtons.withLayoutCopy(dictionary, deepCopy, function()
        table.insert(dictionary.default_layout, { "extra" })
        return dictionary.default_layout
    end)
    TestRunner:assertEqual(#rows, 2, "the build sees its own row")
    TestRunner:assertTrue(dictionary.default_layout == stored and #stored == 1, "the stored layout is untouched")
    -- no stored layout: the build as it is
    TestRunner:assertEqual(DictButtons.withLayoutCopy({}, deepCopy, function() return "built" end), "built", "no layout, no copy")
    local fixed = DictButtons.intoFixedRow({ { "save", "close" } }, { id = "chat" })
    TestRunner:assertEqual(#fixed[1], 3, "three buttons")
    TestRunner:assertEqual(fixed[1][2].id, "chat", "before the last one")
    local same = { { "save", "close" } }
    TestRunner:assertTrue(DictButtons.intoFixedRow(same, nil) == same and #same[1] == 2, "nothing without a button")
    local lone = DictButtons.intoFixedRow({ { "close" } }, { id = "chat" })
    TestRunner:assertEqual(lone[1][1].id, "chat", "a row of one: before it")
end)

TestRunner:test("KOReader still builds a Wikipedia window on its stored layout (when not, the wrapper can go)", function()
    local handle = io.open("/Applications/KOReader.app/Contents/koreader/frontend/ui/widget/dictquicklookup.lua", "r")
    if not handle then
        print("      (no KOReader app at /Applications/KOReader.app: its own build is not read)")
        return
    end
    local text = handle:read("*a")
    handle:close()
    local body = text:match("function DictQuickLookup:buildButtonLayout%(%)(.-)\nend\n")
    TestRunner:assertTrue(body ~= nil, "KOReader has buildButtonLayout")
    TestRunner:assertTrue(body:find("if self.is_wiki then%s+button_layout = default_layout") ~= nil,
        "a Wikipedia window's rows are built on the stored layout itself")
    TestRunner:assertTrue(body:find("table.insert%(button_layout, extra_row%)") ~= nil, "and the transient rows are appended to it")
    TestRunner:assertTrue(body:find("return { { pool.save, pool.close } }", 1, true) ~= nil,
        "the full-page article has its fixed row of two")
end)

for _i, name in ipairs(REPLACED) do package.loaded[name] = SAVED[name] end

return TestRunner:summary()
