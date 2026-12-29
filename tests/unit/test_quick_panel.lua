-- A feature's settings as a quick panel (koassistant/ui/quick_panel.lua, B807;
-- the maintainer, 2026-12-01: "long press more qs tiles for more settings,
-- incl translate and dict ... quick access in a nice and organized unified ux
-- way to these settings"; and of the first panels, which showed every row of
-- their screen: "too many options and they are a bit mixed").
--
-- The panel's rows ARE the Settings rows, the ones the schema marks. Here:
-- which rows each panel holds and in which groups (run on the real schema), how
-- a row looks (choices side by side, a switch, a list), what a tap on each does
-- (a stand-in for the dialog and the list popup), the caller's rows, the foot,
-- and the wiring in main.lua. The window they stand in: test_hold_window.lua;
-- the tiles' own: test_panels.lua; how a panel is used: test_flow_panel_editor.lua.
--
-- Run: lua tests/unit/test_quick_panel.lua  (or lua tests/run_tests.lua --unit)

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

-- (no touch screen: a tile's window has no word about gestures then)
local Device = require("device")
local kept_touch = Device.isTouchDevice
Device.isTouchDevice = function() return false end

local UIManager = require("ui/uimanager")
local Schema = require("koassistant.ui.settings_schema")
local QuickPanel = require("koassistant.ui.quick_panel")

local function read(rel)
    local h = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local s = h:read("*a")
    h:close()
    return s
end

-- a plugin as the Settings rows see it; the lists a row builds when asked are
-- stood in (they are main.lua's)
local function plugin(features)
    local store = { features = features or {} }
    local p = {
        opened = {},
        lists = {},
        settings = {
            data = store,  -- the Settings rows read and write the file's own table
            readSetting = function(_self, key) return store[key] end,
            saveSetting = function(_self, key, value) store[key] = value end,
            flush = function() end,
        },
        updateConfigFromSettings = function() end,
        getEffectivePrimaryLanguage = function() return "English" end,
        getCombinedLanguages = function() return { "English", "French" } end,
        getLanguageDisplay = function(_self, lang) return lang end,
        syncDictionaryBypass = function() end,
        syncHighlightBypass = function() end,
        warnIfLongPressBlocks = function() end,
        _longPressBlocks = function() return false end,
        patchDictionarySelectionSave = function() end,
        bypassLabel = function(_self, kind) return kind == "dictionary" and "Dictionary Bypass: Quick Define" or "Highlight Bypass: Translate" end,
    }
    function p:showQuickSettingsPopup(title, items, close_on_select, on_close)
        self.lists[#self.lists + 1] = { title = title, items = items, close_on_select = close_on_select, on_close = on_close }
    end
    function p:onKOAssistantSettings(open_id) self.opened[#self.opened + 1] = open_id or "top" end
    -- any list a row asks the plugin for by name: one ticked choice
    return setmetatable(p, { __index = function(_t, name)
        if type(name) == "string" and name:find("^build") then
            return function()
                return { { text = "A choice", checked_func = function() return true end, callback = function() end, radio = true } }
            end
        end
        if type(name) == "string" and name:find("^toggle") then
            -- (as main.lua's do: the menu it stands in is drawn again)
            return function(_self, menu)
                store.features._toggled = (store.features._toggled or 0) + 1
                if menu then menu:updateItems() end
            end
        end
    end }), store
end

-- the dialog and the notices, stood in
local shown, closed = {}, {}
local real_show, real_close = UIManager.show, UIManager.close
UIManager.show = function(_self, w) shown[#shown + 1] = w end
UIManager.close = function(_self, w) closed[#closed + 1] = w end
local function reset() shown, closed = {}, {} end

local function buttonsOf(dialog)
    local out = {}
    for _i, row in ipairs(dialog.buttons) do
        for _j, b in ipairs(row) do out[#out + 1] = b end
    end
    return out
end
local function find(dialog, pattern)
    for _i, b in ipairs(buttonsOf(dialog)) do
        if b.text and b.text:find(pattern) then return b end
    end
end

local function idsOf(groups)
    local out = {}
    for _i, group in ipairs(groups) do
        local ids = {}
        for _j, entry in ipairs(group) do ids[#ids + 1] = entry.item.id end
        out[#out + 1] = table.concat(ids, " ")
    end
    return table.concat(out, " | ")
end
local function rowTexts(dialog)
    local out = {}
    for _i, row in ipairs(dialog.buttons) do
        local cells = {}
        for _j, b in ipairs(row) do cells[#cells + 1] = b.text end
        out[#out + 1] = #row == 0 and "==" or table.concat(cells, " + ")
    end
    return out
end

TestRunner:test("the X-Ray's panel: the caller's top rows stand first; one Settings row as a row of another menu", function()
    reset()
    local p = plugin()
    local dialog = QuickPanel.show(p, "xray_settings_menu", { rows = function()
        return {
            { top = true, { text = "Automatic X-Ray: Off", callback = function() end } },
            { top = true, { text = "Spoiler protection: On", callback = function() end } },
            { { text = "Underlined names & cards…", callback = function() end } },
        }
    end })
    TestRunner:assertEqual(table.concat(rowTexts(dialog), " / "),
        "Automatic X-Ray: Off / Spoiler protection: On / == / X-Ray Button Opens: The X-Ray ▾ / Entry Lists: Roomy ▾"
            .. " / Mentions by Chapter Rows: Compact ▾ / == / Underlined names & cards… / == / All Settings… + Close")
    -- a panel with no top row starts with its first group, as before
    TestRunner:assertEqual(rowTexts(QuickPanel.show(plugin(), "xray_settings_menu"))[1],
        "X-Ray Button Opens: The X-Ray ▾")
    -- a page's own setting in that page's menu: the Settings row's words and its list
    local row = QuickPanel.row(p, "xray_entry_lists")
    TestRunner:assertEqual(row.text, "Entry Lists: Roomy ▾")
    local done = 0
    row.pick(function() done = done + 1 end)
    local list = p.lists[#p.lists]
    TestRunner:assertEqual(list.title, "Entry Lists")
    TestRunner:assertEqual(list.close_on_select, true, "a pick closes the list")
    TestRunner:assertEqual(#list.items, 4, "the four looks")
    list.on_close()
    TestRunner:assertEqual(done, 1, "every exit of the list tells the page")
    TestRunner:assertEqual(QuickPanel.row(p, "no_such_row"), nil)
    TestRunner:assertEqual(QuickPanel.row(p, "xray_auto_update"), nil, "a switch is no list")
    -- the X-Ray button's popup has the panel as its one settings row, with an X-Ray and without
    local main = read("main.lua")
    local _a, doors = main:gsub('self_ref:showFeaturePanel%("xray_settings_menu", { file = sx_file', "")
    TestRunner:assertEqual(doors, 2, "both forms of the popup open the panel")
    local _b, marks = main:gsub('_%("Underlined names & cards…"%)', "")
    TestRunner:assertEqual(marks, 1, "the marks' row is the panel's alone")
    local _c, autos = main:gsub('T%(_%("Automatic X%-Ray: %%1"%)', "")
    TestRunner:assertEqual(autos, 1, "and so is this book's Automatic X-Ray")
end)

TestRunner:test("the X-Ray's panel: the book's own rows with their values, and none that does nothing for the book", function()
    -- main.lua's builder of the panel's rows, cut from the source and run on
    -- stand-ins for the book's settings
    local main = read("main.lua")
    local body = main:match("\nfunction AskGPT:_xrayPanelRows%(file, redraw, close%)\n(.-)\nend\n")
    TestRunner:assertTrue(body ~= nil, "the panel's rows are one function of main.lua")
    local build = assert((loadstring or load)(
        "local _, T = ...\nreturn function(self, file, redraw, close)\n" .. body .. "\nend"))(
        function(text) return text end, require("ffi/util").template)
    local BS, SDS = "koassistant.books.book_settings", "koassistant.storage.doc_settings"
    local saved_bs, saved_sds = package.loaded[BS], package.loaded[SDS]
    local opened = {}
    local function door(name)
        return function(opts) opened[#opened + 1] = { name = name, opts = opts } end
    end
    local stored, protected = {}, true
    package.loaded[BS] = {
        xrayAutoLabel = function() return "Off" end,
        -- (the words of Book Settings' own row: test_work_type.lua)
        spoilerRowText = function() return "Spoiler protection: Follow global (On)" end,
        xrayUpdatesLabel = function()
            return protected and "Follow my position (protected)" or "Newest first"
        end,
        showXrayAutoPicker = door("auto"), showSpoilerFree = door("spoiler"),
        showXrayUpdatesPicker = door("updates"), showXrayConfig = door("book"),
    }
    package.loaded[SDS] = {
        resolve = function(file) return file and { readSetting = function(_self, key) return stored[key] end } or nil end,
        samePath = function(a, b) return a == b end,
    }
    local ok, err = pcall(function()
        local function panel(doc, file)
            local redrawn, closes = 0, 0
            local p = {
                ui = doc and { document = doc } or nil,
                settings = { readSetting = function() return {} end },
            }
            local rows = build(p, file, function() redrawn = redrawn + 1 end, function() closes = closes + 1 end)
            local top, rest = {}, {}
            for _i, row in ipairs(rows) do
                local into = row.top and top or rest
                into[#into + 1] = row[1].text
            end
            return rows, table.concat(top, " / "), table.concat(rest, " / "),
                function() return redrawn, closes end
        end
        -- the open book: all three, then the doors
        local rows, top, rest, counts = panel({ file = "/b/open.epub", info = {} }, nil)
        TestRunner:assertEqual(top, "Automatic X-Ray: Off / Spoiler protection: Follow global (On)"
            .. " / X-Ray updates: Follow my position (protected)")
        TestRunner:assertEqual(rest, "Underlined names & cards… / This Book's X-Ray…")
        -- X-Ray updates: the panel closes, the book's picker opens, and every exit of it draws the panel again
        rows[3][1].callback()
        local last = opened[#opened]
        TestRunner:assertEqual(last.name, "updates")
        TestRunner:assertEqual(last.opts.document_path, "/b/open.epub", "the book the panel was opened for")
        local redrawn, closes = counts()
        TestRunner:assertTrue(closes == 1 and redrawn == 0, "the panel closed first")
        last.opts.on_close()
        TestRunner:assertEqual((counts()), 1, "back to the panel")
        -- protection off: the pick itself
        protected = false
        local _r, top_off = panel({ file = "/b/open.epub", info = {} }, nil)
        TestRunner:assertTrue(top_off:find("X-Ray updates: Newest first", 1, true) ~= nil, top_off)
        protected = true
        -- a book in pages (a PDF) has the same (B956)
        local _r2, top_paged = panel({ file = "/b/open.pdf", info = { has_pages = true } }, nil)
        TestRunner:assertEqual(top_paged, top)
        -- another book than the open one (the Book Hub, a list of results): no
        -- Automatic X-Ray row (it needs the open book), the other two for that book
        local rows_closed, top_closed = panel({ file = "/b/open.pdf", info = { has_pages = true } }, "/b/other.epub")
        TestRunner:assertEqual(top_closed, "Spoiler protection: Follow global (On)"
            .. " / X-Ray updates: Follow my position (protected)")
        rows_closed[2][1].callback()
        TestRunner:assertEqual(opened[#opened].opts.document_path, "/b/other.epub")
        -- with no book at all: no rows
        TestRunner:assertEqual(#build({ settings = { readSetting = function() return {} end } }, nil,
            function() end, function() end), 0)
    end)
    package.loaded[BS], package.loaded[SDS] = saved_bs, saved_sds
    if not ok then error(err, 0) end
    -- one function words the value for the panel and for Book Settings' own screen
    local _n, labels = main:gsub('BookSettings%.xrayUpdatesLabel%(', "")
    TestRunner:assertEqual(labels, 1, "the panel's row")
    local book = read("koassistant/books/book_settings.lua")
    local _m, pickers = book:gsub('BookSettings%.showXrayUpdatesPicker%(', "")
    TestRunner:assertEqual(pickers, 2, "the picker's definition and Book Settings' row: no second copy of it")
end)

TestRunner:test("Select from Page Image's panel: what it is, this book's long press, its model; a pick from the model list draws it again (B1099, B1100)", function()
    reset()
    local ModelSwitch = require("koassistant.ui.model_switch")
    local p, store = plugin()
    p.getCurrentProvider = function() return "anthropic" end
    p.getCurrentModel = function() return "mine" end
    p.pictureModelItems = function(self) return ModelSwitch.pictureItems(self) end
    local dialog = QuickPanel.show(p, "select_from_page_settings", { about = "What it is.", rows = function()
        return { { top = true, { text = "Read pages as images: Off ▾", callback = function() end } } }
    end })
    TestRunner:assertEqual(dialog.title, "Select from Page Image\nWhat it is.", "the name, then the line of its door")
    TestRunner:assertEqual(table.concat(rowTexts(dialog), " / "),
        "Read pages as images: Off ▾ / == / Model: Chat model ▾ / == / All Settings… + Close")
    TestRunner:assertEqual(QuickPanel.show(p, "select_from_page_settings").title, "Select from Page Image", "without one, the name alone")
    -- the model's list: its two choices, on the plugin's list popup, which closes at a pick
    dialog.buttons[3][1].callback()
    local list = p.lists[1]
    TestRunner:assertEqual(list.title .. " " .. tostring(list.close_on_select), "Model true")
    TestRunner:assertEqual(#list.items, 2)
    -- the second leads on to the models: that list's pick is what draws the panel again
    local show, models = ModelSwitch.show, nil
    ModelSwitch.show = function(_plugin, on_switched, opts) models = { on_switched = on_switched, opts = opts } end
    local before = #shown
    list.items[2].callback()
    ModelSwitch.show = show
    TestRunner:assertEqual(#shown, before, "nothing is drawn while the models are being looked at")
    models.opts.pick("openai", "small")
    models.on_switched()
    TestRunner:assertEqual(store.features.picture_model.provider .. "/" .. store.features.picture_model.model, "openai/small")
    TestRunner:assertEqual(#shown, before + 1)
    TestRunner:assertEqual(rowTexts(shown[#shown])[3], "Model: small ▾")
    TestRunner:assertEqual(shown[#shown].title, "Select from Page Image\nWhat it is.", "with its line, as it was opened")
end)

TestRunner:test("Select from Page Image's own row: the open book's long press, for a book whose pages can be without text alone", function()
    local main = read("main.lua")
    local body = main:match("\nfunction AskGPT:_pagePickPanelRows%(redraw, close%)\n(.-)\nend\n")
    TestRunner:assertTrue(body ~= nil, "it is one function of main.lua")
    local build = assert((loadstring or load)("local _, T = ...\nreturn function(self, redraw, close)\n" .. body .. "\nend"))(
        function(text) return text end, require("ffi/util").template)
    local BS, SDS = "koassistant.books.book_settings", "koassistant.storage.doc_settings"
    local saved_bs, saved_sds = package.loaded[BS], package.loaded[SDS]
    local opened
    package.loaded[BS] = {
        isPageBased = function(_ui, path) return path:match("%.pdf$") ~= nil end,
        pageHoldRowLabel = function(ds, f) return (ds and "book " or "none ") .. tostring(f.page_hold) end,
        showPageHoldPicker = function(opts) opened = opts end,
    }
    package.loaded[SDS] = { resolve = function(path) return { path = path } end }
    local ok, err = pcall(function()
        local order = {}
        local function rows(doc)
            return build({ ui = doc and { document = doc } or {}, settings = { readSetting = function() return { page_hold = "no_text" } end } },
                function() order[#order + 1] = "redraw" end, function() order[#order + 1] = "close" end)
        end
        TestRunner:assertEqual(#rows(nil), 0, "no book open")
        TestRunner:assertEqual(#rows({ file = "/b/a.epub" }), 0, "a book whose text flows")
        local r = rows({ file = "/b/a.pdf" })
        TestRunner:assertEqual(#r, 1)
        TestRunner:assertTrue(r[1].top == true, "above the Settings rows")
        TestRunner:assertEqual(r[1][1].text, "Read pages as images: book no_text ▾")
        r[1][1].callback()
        TestRunner:assertEqual(table.concat(order, " "), "close", "the panel goes first")
        TestRunner:assertEqual(opened.document_path .. " " .. opened.target_override, "/b/a.pdf book", "Book Settings' own list, on this book's tab")
        opened.on_close()
        TestRunner:assertEqual(table.concat(order, " "), "close redraw", "and it comes back")
    end)
    package.loaded[BS], package.loaded[SDS] = saved_bs, saved_sds
    if not ok then error(err, 0) end
    local own = main:match("function AskGPT:featurePanelRows%(screen_id, file%)(.-)\nend\n")
    TestRunner:assertTrue(own:find('elseif screen_id == "select_from_page_settings" then', 1, true) ~= nil
        and own:find("self_ref:_pagePickPanelRows(redraw, close)", 1, true) ~= nil)
end)

TestRunner:test("a feature's tile and its other doors show the same panel: the same sentence, the same rows", function()
    local PanelTiles = require("koassistant.ui.panel_tiles")
    local panels = 0
    for _i, id in ipairs({ "minimal_popup", "translation_language", "dictionary_language", "select_from_page" }) do
        local tile = PanelTiles.get(nil, id)
        local p = plugin()
        p.getCurrentProvider = function() return "anthropic" end
        p.getCurrentModel = function() return "mine" end
        p.featurePanelRows = function() return function() return { { top = true, { text = "Its own row" } } } end end
        reset()
        PanelTiles.hold(tile, { plugin = p, close = function() end, reopen = function() end, redraw = function() end })
        local held = shown[1]
        local other = QuickPanel.show(p, tile.panel, { about = PanelTiles.aboutScreen(tile.panel), rows = p.featurePanelRows() })
        TestRunner:assertEqual(held.text, tile.about, id)
        TestRunner:assertEqual(other.text, tile.about, id)
        -- (what only a tile has: its place on the panel, right above the foot)
        local rows = rowTexts(held)
        TestRunner:assertEqual(table.remove(rows, #rows - 1), "Move + Remove from Panel", id)
        TestRunner:assertEqual(table.concat(rows, " / "), table.concat(rowTexts(other), " / "), id)
        TestRunner:assertEqual(rows[1], "Its own row", id)
        panels = panels + 1
    end
    TestRunner:assertEqual(panels, 4)
    TestRunner:assertEqual(PanelTiles.aboutScreen("xray_settings_menu"), nil, "no tile stands for the X-Ray's settings")
end)

TestRunner:test("each panel holds the rows the schema marks, in their groups, and stays short", function()
    local want = {
        translate_settings = "translate_engine translation_language"
            .. " | translate_takeover_koreader translate_use_context translate_auto_note",
        -- (KOReader's dictionary in the Minimal Popup with what a long-press on a word does, B921)
        dictionary_settings = "dictionary_language | dictionary_bypass short_selection_words dictionary_in_popup"
            .. " | dictionary_context_mode auto_note_actions",
        -- (the saved answers' switch is on the Settings screen alone: set once)
        minimal_popup_settings = "minimal_popup_mode minimal_popup_style minimal_popup_font_size minimal_popup_actions"
            .. " dictionary_in_popup",
        -- (the X-Ray's panel: what its button opens and how the browser's lists look; the book's
        -- own rows are the caller's)
        xray_settings_menu = "xray_button_opens xray_entry_lists xray_appearances_rows",
        -- (Select from Page Image's: the model; the long press on the open book's page is the caller's row)
        select_from_page_settings = "picture_model",
    }
    for screen_id, ids in pairs(want) do
        local p = plugin()
        local groups = QuickPanel.groups(p, screen_id)
        TestRunner:assertTrue(groups ~= nil, screen_id .. " has a panel")
        TestRunner:assertEqual(idsOf(groups), ids, screen_id .. ": its rows and groups")
        local rows, on_screen = 0, 0
        -- (all there is on the page and on the pages inside it)
        local function count(items)
            for _j, item in ipairs(items) do
                if item.items then count(item.items) else on_screen = on_screen + 1 end
            end
        end
        count(Schema:getItemById(screen_id).items)
        for _j, group in ipairs(groups) do
            for _k, entry in ipairs(group) do
                rows = rows + 1
                if QuickPanel.choices(entry.item, entry.menu_item) then
                    TestRunner:assertTrue(entry.item.quick_choices == true, entry.item.id .. " shows its choices because the schema says so")
                else
                    local text = QuickPanel.dialText(entry.item, entry.menu_item)
                    TestRunner:assertTrue(type(text) == "string" and #text > 3, entry.item.id .. " has words")
                    if entry.item.type == "toggle" then
                        TestRunner:assertTrue(text:find(": Off$") ~= nil or text:find(": On$") ~= nil,
                            entry.item.id .. " says whether it is on (" .. text .. ")")
                    elseif entry.item.type ~= "action" then
                        TestRunner:assertTrue(text:find(" ▾$") ~= nil, entry.item.id .. " opens a list or a number (" .. text .. ")")
                    end
                end
            end
        end
        -- what is changed often, never the whole screen (the first panels showed all of it)
        TestRunner:assertTrue(rows <= 7, screen_id .. ": at most seven rows (" .. rows .. ")")
        if screen_id ~= "minimal_popup_settings" then
            TestRunner:assertTrue(rows * 2 <= on_screen, screen_id .. ": under half of its screen (" .. rows .. " of " .. on_screen .. ")")
        end
    end
    TestRunner:assertEqual(QuickPanel.groups(plugin(), "no_such_screen"), nil)
    -- a screen with no marked row has an empty panel, never every row
    local groups = QuickPanel.groups(plugin(), "saving_and_exporting")
    TestRunner:assertEqual(#groups, 0, "nothing marked, nothing shown")
end)

TestRunner:test("a dial's words: a switch, a list by its value, a long value cut", function()
    local toggle = { type = "toggle" }
    TestRunner:assertEqual(QuickPanel.dialText(toggle, { text = "Enable Streaming", checked_func = function() return true end }),
        "Enable Streaming: On")
    TestRunner:assertEqual(QuickPanel.dialText(toggle, { text = "Enable Streaming", checked_func = function() return false end }),
        "Enable Streaming: Off")
    -- a switch's shorter name for a panel (the schema's `quick_text`)
    TestRunner:assertEqual(QuickPanel.dialText({ type = "toggle", quick_text = "Streaming" },
        { text = "Enable Streaming", checked_func = function() return true end }), "Streaming: On")
    local dropdown = { type = "dropdown" }
    TestRunner:assertEqual(QuickPanel.dialText(dropdown, { text_func = function() return "Translate With: AI model" end }),
        "Translate With: AI model ▾")
    local long = QuickPanel.dialText(dropdown, { text_func = function()
        return "Note Content: " .. string.rep("a very long value ", 4)
    end })
    TestRunner:assertTrue(long:find("…", 1, true) ~= nil and long:find(" ▾$") ~= nil and #long < 60, "cut: " .. long)
    -- a radio row names itself alone: its value is the ticked choice
    TestRunner:assertEqual(QuickPanel.dialText({ type = "radio" }, { text = "Hide Original",
        sub_item_table = { { text = "Never" }, { text = "Always", checked_func = function() return true end } } }),
        "Hide Original: Always ▾")
    TestRunner:assertEqual(QuickPanel.dialText({ type = "action" }, { text_func = function() return "Auto-save: On" end }),
        "Auto-save: On", "a row that runs something keeps its own words")
end)

TestRunner:test("choices side by side: the schema's options, their short names, the one in use marked", function()
    local function texts(p, screen_id, row_id)
        for _i, group in ipairs(QuickPanel.groups(p, screen_id)) do
            for _j, entry in ipairs(group) do
                if entry.item.id == row_id then
                    local out = {}
                    for _k, c in ipairs(QuickPanel.choices(entry.item, entry.menu_item) or {}) do
                        out[#out + 1] = (c.checked and "[x] " or "[ ] ") .. c.text
                    end
                    return table.concat(out, " | ")
                end
            end
        end
    end
    TestRunner:assertEqual(texts(plugin(), "translate_settings", "translate_engine"), "[x] AI model | [ ] Google Translate",
        "who translates, the short name of Google's")
    TestRunner:assertEqual(texts(plugin({ translate_engine = "machine" }), "translate_settings", "translate_engine"),
        "[ ] AI model | [x] Google Translate")
    TestRunner:assertEqual(texts(plugin(), "minimal_popup_settings", "minimal_popup_mode"), "[ ] Off | [ ] When it fits | [x] Always",
        "the popup's view: Always for a reader who never picked one")
    TestRunner:assertEqual(texts(plugin({ minimal_popup_mode = "short" }), "minimal_popup_settings", "minimal_popup_mode"),
        "[ ] Off | [x] When it fits | [ ] Always")
    TestRunner:assertEqual(texts(plugin(), "minimal_popup_settings", "minimal_popup_style"), "[x] Floating box | [ ] Footnote panel")
    -- only where the schema says so, and never more than fit side by side
    TestRunner:assertEqual(QuickPanel.choices({ options = { {}, {} } }, { sub_item_table = { {}, {} } }), nil, "not marked: a dial")
    local four = { quick_choices = true, options = { {}, {}, {}, {} } }
    TestRunner:assertEqual(QuickPanel.choices(four, { sub_item_table = { {}, {}, {}, {} } }), nil, "four choices: a dial")
end)

TestRunner:test("the panel: one setting to a row, the groups apart, the screen's name, the way to the whole screen, Close", function()
    reset()
    local p = plugin()
    local closed_cb = 0
    local dialog = QuickPanel.show(p, "translate_settings", { on_close = function() closed_cb = closed_cb + 1 end })
    TestRunner:assertTrue(dialog ~= nil and shown[1] == dialog, "shown")
    TestRunner:assertEqual(dialog.title, "Translate", "titled as its screen")
    TestRunner:assertEqual(dialog.title_align, nil, "the title where the Minimal Popup's screen has it")
    local texts = rowTexts(dialog)
    TestRunner:assertEqual(texts[1], "● AI model + ○ Google Translate", "who translates first, its choices side by side")
    TestRunner:assertTrue(texts[2]:find("^Translation Language: ") ~= nil and texts[2]:find(" ▾$") ~= nil, "then the language (" .. texts[2] .. ")")
    TestRunner:assertEqual(texts[3], "==", "a double line between the groups")
    TestRunner:assertEqual(texts[4], "Show KOReader's Translate in KOAssistant: Off", "the switches: KOReader's own Translate first")
    TestRunner:assertEqual(texts[5], "Include Surrounding Context: Off")
    TestRunner:assertTrue(texts[6]:find("^Auto%-save Translations as Notes") ~= nil, texts[6])
    TestRunner:assertEqual(texts[7], "==", "and one above the foot")
    TestRunner:assertEqual(texts[8], "All Settings… + Close")
    TestRunner:assertEqual(#texts, 8, "nothing else: " .. table.concat(texts, " / "))
    local foot = dialog.buttons[#dialog.buttons]
    foot[1].callback()
    TestRunner:assertEqual(p.opened[1], "translate_settings", "All Settings… opens the Settings window on this screen")
    foot[2].callback()
    TestRunner:assertEqual(closed_cb, 1, "Close tells the caller")
    TestRunner:assertTrue(dialog.tap_close_callback ~= nil, "and so does a tap outside")
    -- a caller whose own window stands under the panel is told before the whole Settings screen opens
    reset()
    p = plugin()
    local order = {}
    function p:onKOAssistantSettings(open_id) order[#order + 1] = "settings:" .. tostring(open_id) end
    dialog = QuickPanel.show(p, "dictionary_settings", {
        on_settings = function() order[#order + 1] = "caller" end,
        on_close = function() order[#order + 1] = "closed" end,
    })
    dialog.buttons[#dialog.buttons][1].callback()
    TestRunner:assertEqual(table.concat(order, " "), "caller settings:dictionary_settings",
        "the caller first, then the screen; no close told (the panel went on, it was not closed)")
    -- the Dictionary panel: three groups, a row each; the bypass is a switch and what it runs
    reset()
    local BYPASS = "Dictionary Bypass: Off + Quick Define ▾"
    texts = rowTexts(QuickPanel.show(plugin(), "dictionary_settings"))
    local lines = 0
    for _i, t in ipairs(texts) do
        if t == "==" then lines = lines + 1
        else TestRunner:assertTrue(t:find(" + ", 1, true) == nil or t == "All Settings… + Close" or t == BYPASS, "one setting to a row: " .. t) end
    end
    TestRunner:assertEqual(texts[3], BYPASS)
    TestRunner:assertEqual(lines, 3, "two double lines between its three groups and one above the foot")
    TestRunner:assertEqual(#texts, 10, "six rows, three lines, the foot: " .. table.concat(texts, " / "))
    -- a switch whose Settings name is longer than a row holds: its shorter name here (B921)
    TestRunner:assertEqual(texts[5], "KOReader's Dictionary in the Popup: Off")
    local long = Schema:getItemById("dictionary_in_popup")
    TestRunner:assertEqual(long.text, "Show KOReader's Dictionary in the Minimal Popup", "the Settings row keeps its name")
    TestRunner:assertTrue(#long.quick_text + #": Off" <= 40, "a row of a panel at its own size (" .. #long.quick_text .. ")")
    -- the row flips the one switch both Settings rows show
    reset()
    local p2, store = plugin()
    local dict = QuickPanel.show(p2, "dictionary_settings")
    find(dict, "^KOReader's Dictionary in the Popup").callback()
    TestRunner:assertEqual(store.features.dictionary_in_popup, true, "the key of the Dictionary page's and the Minimal Popup's row")
    TestRunner:assertEqual(rowTexts(shown[#shown])[5], "KOReader's Dictionary in the Popup: On", "drawn again, on")
end)

TestRunner:test("a switch with a list of its own: two buttons, the switch and what it runs, each its own setting", function()
    reset()
    local p, store = plugin()
    -- (the switch's own code puts the bypass to work a tick later)
    local saved_tick = UIManager.nextTick
    UIManager.nextTick = function() end
    local dialog = QuickPanel.show(p, "dictionary_settings")
    -- which action it is can be picked while the bypass is off, and turns nothing on
    find(dialog, "^Quick Define ▾$").callback()
    TestRunner:assertEqual(p.lists[1].title, "Bypass Action")
    TestRunner:assertEqual(p.lists[1].items[1].text, "A choice", "the list of the actions alone: no Off in it")
    TestRunner:assertEqual(store.features.dictionary_bypass_enabled, nil)
    p.lists[1].on_close()
    -- the switch
    find(shown[#shown], "^Dictionary Bypass: Off$").callback()
    TestRunner:assertEqual(store.features.dictionary_bypass_enabled, true)
    TestRunner:assertEqual(rowTexts(shown[#shown])[3], "Dictionary Bypass: On + Quick Define ▾", "drawn again, on")
    find(shown[#shown], "^Dictionary Bypass: On$").callback()
    UIManager.nextTick = saved_tick
    TestRunner:assertEqual(store.features.dictionary_bypass_enabled, false)
    -- held: what the switch does, what the action is for
    reset()
    local row = QuickPanel.buttons(p, QuickPanel.entry(p, "highlight_bypass"), function() end)
    TestRunner:assertEqual(#row, 2)
    TestRunner:assertEqual(row[1].text, "Highlight Bypass: Off")
    TestRunner:assertEqual(row[2].text, "Translate ▾")
    row[1].hold_callback()
    row[2].hold_callback()
    TestRunner:assertEqual(shown[1].text, Schema:getItemById("highlight_bypass_enabled").help_text)
    TestRunner:assertEqual(shown[2].text, Schema:getItemById("highlight_bypass_action").help_text)
end)

TestRunner:test("a tap on a choice picks it, a tap on a switch flips it, and the panel is drawn again; a list opens in the list popup", function()
    reset()
    local p, store = plugin({ translate_use_context = false })
    local dialog = QuickPanel.show(p, "translate_settings")
    local google = find(dialog, "Google Translate$")
    TestRunner:assertTrue(google ~= nil and google.text:find("^○ ") ~= nil, "Google's choice is there, not in use")
    google.callback()
    TestRunner:assertEqual(store.features.translate_engine, "machine", "the pick is the Settings row's own")
    TestRunner:assertTrue(closed[1] == dialog and #shown == 2, "the panel is drawn again")
    TestRunner:assertTrue(find(shown[2], "^● Google Translate$") ~= nil, "with the pick marked")
    -- the choice in use, tapped: nothing written, drawn again all the same
    store.features.translate_engine = "machine"
    find(shown[2], "^● Google Translate$").callback()
    TestRunner:assertEqual(store.features.translate_engine, "machine")
    local context = find(shown[3], "^Include Surrounding Context: Off")
    TestRunner:assertTrue(context ~= nil, "the switch reads Off")
    context.callback()
    TestRunner:assertEqual(store.features.translate_use_context, true, "the setting is written, as the Settings row writes it")
    TestRunner:assertTrue(find(shown[4], "^Include Surrounding Context: On") ~= nil, "drawn again with the new value")
    -- a list: the quick list popup, the Settings row's own choices; a pick draws the panel again
    reset()
    p, store = plugin()
    dialog = QuickPanel.show(p, "dictionary_settings")
    local short = find(dialog, "^Look Up Short Selections: ")
    TestRunner:assertTrue(short ~= nil and short.text:find(" ▾$") ~= nil, "a list reads its value")
    short.callback()
    local list = p.lists[1]
    TestRunner:assertEqual(list.title, "Look Up Short Selections")
    -- a row that words its own label is listed under its name, without the value
    find(dialog, "^Dictionary Language: ").callback()
    TestRunner:assertEqual(p.lists[2].title, "Dictionary Language", "the list's title is the row's name")
    TestRunner:assertTrue(#list.items >= 3, "the row's own choices")
    TestRunner:assertEqual(list.close_on_select, true, "one pick closes it")
    list.items[2].callback()
    TestRunner:assertTrue(store.features.short_selection_words ~= nil, "the pick is the Settings row's")
    list.on_close()
    TestRunner:assertEqual(#shown, 2, "and the panel is drawn again")
    -- once per panel: a row's own code and the tap may both ask
    list.on_close()
    TestRunner:assertEqual(#shown, 2, "a panel is drawn again once")
end)

TestRunner:test("a held row shows its Settings row's help; a row that runs something runs the row's own code", function()
    reset()
    local p, store = plugin()
    local dialog = QuickPanel.show(p, "translate_settings")
    local engine = find(dialog, "AI model$")
    TestRunner:assertTrue(engine.hold_callback ~= nil, "a choice has the row's hold")
    engine.hold_callback()
    TestRunner:assertTrue(type(shown[2].text) == "string" and shown[2].text:find("Google", 1, true) ~= nil, "the help is the row's own")
    local context = find(dialog, "^Include Surrounding Context")
    TestRunner:assertTrue(context.hold_callback ~= nil, "and so has a dial")
    local auto = find(dialog, "^Auto%-save Translations as Notes")
    TestRunner:assertTrue(auto ~= nil, "the auto-save row is there")
    auto.callback()
    TestRunner:assertEqual(store.features._toggled, 1, "its own function ran")
    TestRunner:assertEqual(#shown, 3, "and the panel is drawn again")
end)

TestRunner:test("the caller's rows: one for a group ends that group, the others stand together above the foot", function()
    reset()
    local ran = 0
    local dialog = QuickPanel.show(plugin(), "dictionary_settings", {
        rows = function()
            return {
                { group = 1, { text = "Language for This Book…", callback = function() ran = ran + 1 end } },
                { { text = "○ One" }, { text = "● Two" } },
                { { text = "○ Three" } },
            }
        end,
    })
    local texts = rowTexts(dialog)
    TestRunner:assertTrue(texts[1]:find("^Dictionary Language: ") ~= nil, texts[1])
    TestRunner:assertEqual(texts[2], "Language for This Book…", "the book's row ends the language group")
    TestRunner:assertEqual(texts[3], "==")
    local n = #texts
    TestRunner:assertEqual(texts[n], "All Settings… + Close")
    TestRunner:assertEqual(texts[n - 1], "==")
    TestRunner:assertEqual(texts[n - 2], "○ Three")
    TestRunner:assertEqual(texts[n - 3], "○ One + ● Two", "a row of two stays a row of two")
    TestRunner:assertEqual(texts[n - 4], "==", "under a double line of their own")
    dialog.buttons[2][1].callback()
    TestRunner:assertEqual(ran, 1)
end)

TestRunner:test("one Settings row in a menu elsewhere: the panel's own buttons for it, with its values and its help (B1067)", function()
    reset()
    local p, store = plugin({ dictionary_in_popup = true })
    local told = 0
    local function row(id)
        local entry = QuickPanel.entry(p, id)
        TestRunner:assertEqual(entry.item, Schema:getItemById(id))
        return QuickPanel.buttons(p, entry, function() told = told + 1 end)
    end
    -- a row of choices: side by side, the one in use marked; a pick writes the setting, then the menu is told
    local shape = row("minimal_popup_style")
    TestRunner:assertEqual(shape[1].text .. " + " .. shape[2].text, "● Floating box + ○ Footnote panel")
    shape[1].callback()
    TestRunner:assertEqual(store.features.minimal_popup_style, nil, "the one in use: nothing written")
    TestRunner:assertEqual(told, 1)
    shape[2].callback()
    TestRunner:assertEqual(store.features.minimal_popup_style, "panel")
    TestRunner:assertEqual(told, 2)
    shape = row("minimal_popup_style")
    TestRunner:assertEqual(shape[1].text .. " + " .. shape[2].text, "○ Floating box + ● Footnote panel")
    -- a switch: one button, both ways
    local switch = row("dict_popup_row")
    TestRunner:assertEqual(#switch, 1)
    TestRunner:assertEqual(switch[1].text, "Buttons in the Popup: Off")
    TestRunner:assertEqual(switch[1].enabled, true)
    switch[1].callback()
    TestRunner:assertEqual(store.features.dict_popup_row, true)
    TestRunner:assertEqual(row("dict_popup_row")[1].text, "Buttons in the Popup: On")
    row("dict_popup_row")[1].callback()
    TestRunner:assertEqual(store.features.dict_popup_row, false)
    TestRunner:assertEqual(told, 4)
    switch[1].hold_callback()
    TestRunner:assertEqual(shown[1].text, Schema:getItemById("dict_popup_row").help_text, "a held button says what the Settings row's help says")
    -- greyed where the Settings row is
    store.features.dictionary_in_popup = false
    TestRunner:assertEqual(row("dict_popup_row")[1].enabled, false)
    TestRunner:assertEqual(QuickPanel.entry(p, "no_such_row"), nil)
end)

TestRunner:test("two buttons to a row where both have room, in their order; a long one has a row to itself (B1067)", function()
    local function laid(...)
        local entries = {}
        for _i, text in ipairs({ ... }) do entries[#entries + 1] = { text = text } end
        local out = {}
        for _i, row in ipairs(QuickPanel.twoToARow(entries, function(text) return #text <= 5 end)) do
            local cells = {}
            for _j, b in ipairs(row) do cells[#cells + 1] = b.text end
            out[#out + 1] = table.concat(cells, "+")
        end
        return table.concat(out, " ")
    end
    TestRunner:assertEqual(laid("a", "b", "c", "d"), "a+b c+d")
    TestRunner:assertEqual(laid("a", "b", "c"), "a+b c", "the last one alone")
    TestRunner:assertEqual(laid("a", "a long one", "b", "c"), "a a long one b+c", "none is moved past another")
    TestRunner:assertEqual(laid("a long one", "b", "c"), "a long one b+c")
    TestRunner:assertEqual(laid(), "")
end)

TestRunner:test("the switch a tile stands for: On and Off side by side, the one in use marked (B373)", function()
    reset()
    local p, store = plugin()
    local told = 0
    local function row() return QuickPanel.onOff(QuickPanel.entry(p, "highlight_bypass_enabled"), function() told = told + 1 end) end
    TestRunner:assertEqual(row()[1].text .. " + " .. row()[2].text, "○ On + ● Off")
    row()[2].callback()
    TestRunner:assertEqual(store.features.highlight_bypass_enabled, nil, "the one in use: nothing written")
    row()[1].callback()
    TestRunner:assertEqual(store.features.highlight_bypass_enabled, true)
    TestRunner:assertEqual(row()[1].text .. " + " .. row()[2].text, "● On + ○ Off")
    row()[1].callback()
    TestRunner:assertEqual(store.features.highlight_bypass_enabled, true, "On, tapped while it is on, turns nothing over")
    row()[2].callback()
    TestRunner:assertEqual(store.features.highlight_bypass_enabled, false)
    TestRunner:assertEqual(told, 4, "the window is told every time")
    row()[1].hold_callback()
    TestRunner:assertEqual(shown[1].text, Schema:getItemById("highlight_bypass_enabled").help_text)
end)

TestRunner:test("a long press on Hide Highlighted Text asks what Settings asks: one question of three choices, for the chats to come", function()
    reset()
    local Viewer = require("koassistant.ui.chatgptviewer")
    local p, store = plugin()
    local window = { _plugin = p, _anchorToButton = function(_self, id) return id end }
    local function ask()
        Viewer.showQuoteQuickSettings(window)
        local list = p.lists[#p.lists]
        local words, by = {}, {}
        for i, it in ipairs(list.items) do
            words[i] = it.text .. (it.checked_func and it.checked_func() and "*" or "") .. (it.enabled == false and " (gray)" or "")
            by[it.text] = it
        end
        return table.concat(words, " | "), by, list
    end
    local words, rows, list = ask()
    TestRunner:assertEqual(list.title, "Show Highlighted Text (new chats)")
    TestRunner:assertEqual(words, "Always | Only when short* | Never | Long Highlight Threshold: 280")
    rows["Never"].callback()
    TestRunner:assertEqual(tostring(store.features.hide_highlighted_text), "true")
    words, rows = ask()
    TestRunner:assertEqual(words:match("^(.-) | Long"), "Always | Only when short | Never*")
    rows["Always"].callback()
    TestRunner:assertEqual(tostring(store.features.hide_highlighted_text) .. " " .. tostring(store.features.hide_long_highlights),
        "false false", "both keys, so that the older ones never disagree")
    -- a window that has no settings to change asks nothing
    local before = #p.lists
    Viewer.showQuoteQuickSettings({})
    TestRunner:assertEqual(#p.lists, before)
end)

TestRunner:test("the wiring: one way to a feature's panel, and the Settings window on a screen", function()
    local main = read("main.lua")
    -- one opener for a feature's panel, for every door that is no tile (the dictionary popup's menu, ...)
    local opener = main:match("function AskGPT:showFeaturePanel%(screen_id, opts%)(.-)\nend\n")
    TestRunner:assertTrue(opener ~= nil, "the opener is there")
    TestRunner:assertTrue(opener:find('require("koassistant.ui.quick_panel").show(self, screen_id, {', 1, true) ~= nil)
    TestRunner:assertTrue(opener:find("on_settings = opts.on_settings", 1, true) ~= nil)
    TestRunner:assertTrue(opener:find("rows = self:featurePanelRows(screen_id, opts.file)", 1, true) ~= nil
        and opener:find("aboutScreen(screen_id)", 1, true) ~= nil, "with the feature's own rows and the tile's sentence")
    TestRunner:assertTrue(read("koassistant/ui/panel_tiles.lua"):find("plugin:featurePanelRows(tile.panel)", 1, true) ~= nil,
        "the tile's long press takes the same rows")
    -- those rows, run: the book's own languages on the two screens that are about a language, with a book open alone
    local body = main:match("\nfunction AskGPT:featurePanelRows%(screen_id, file%)\n(.-)\nend\n")
    local own = assert((loadstring or load)("local _ = ...\nreturn function(self, screen_id, file)\n" .. body .. "\nend"))(
        function(text) return text end)
    local open = { ui = { document = {} } }
    for _i, screen_id in ipairs({ "translate_settings", "dictionary_settings" }) do
        TestRunner:assertEqual(own({ ui = {} }, screen_id), nil, screen_id .. ": no book open")
        local rows = own(open, screen_id)(function() end, function() end)
        TestRunner:assertEqual(#rows .. " " .. rows[1].group .. " " .. rows[1][1].text, "1 1 Language for This Book…")
    end
    TestRunner:assertEqual(own(open, "minimal_popup_settings"), nil, "the Minimal Popup's are the Settings rows alone")
    TestRunner:assertTrue(own({ ui = {} }, "xray_settings_menu") ~= nil, "the X-Ray's are asked whatever is open")
    -- a popup's own menu: the popup's one opener, handed the screen (the dictionary popup names its own)
    local popup_src = read("koassistant/ui/minimal_popup.lua")
    TestRunner:assertTrue(popup_src:find('return plugin:showFeaturePanel(screen_id or "minimal_popup_settings", {', 1, true) ~= nil,
        "and so does a popup's own settings row")
    local _p, popup_doors = popup_src:gsub("showFeaturePanel%(", "")
    TestRunner:assertEqual(popup_doors, 1, "one call in the popup")
    local dict_src = read("koassistant/ui/dict_popup.lua")
    TestRunner:assertTrue(popup_src:find('self:settingsRow(_("Dictionary Settings…"), "dictionary_settings")', 1, true) ~= nil
        and popup_src:find('self:settingsRow(_("Translate Settings…"), "translate_settings")', 1, true) ~= nil,
        "the settings of what a popup shows, on their own screens")
    TestRunner:assertTrue(popup_src:find("ipairs(self:settingsRows())", 1, true) ~= nil and dict_src:find("settingsRow", 1, true) == nil,
        "the popup's one menu ends with them, the dictionary popup's too")
    TestRunner:assertTrue(dict_src:find("showFeaturePanel", 1, true) == nil, "which has no opener of its own")
    -- and no popup builds a menu of its own beside that one (B1067)
    local _m, menus = popup_src:gsub('require%("ui/widget/buttondialog"%)', "")
    TestRunner:assertEqual(menus, 1, "one menu in the popup's module")
    TestRunner:assertTrue(dict_src:find("menu = function(current) return menuOf(state, current) end", 1, true) ~= nil,
        "the dictionary popup hands its rows to it")
    -- the actions that answer in the popup are one list, the actions on a picture of the page at its end
    local list = main:match("function AskGPT:_tickableActions%(key%)(.-)\nend\n")
    TestRunner:assertTrue(main:match("function AskGPT:_actionListMenu%(key%)(.-)\nend\n"):find("self:_tickableActions(key)", 1, true) ~= nil)
    TestRunner:assertTrue(list:find('key == "minimal_popup_actions"', 1, true) ~= nil
        and list:find('getPictureActions()', 1, true) ~= nil and list:find('key = "picture_popup_actions"', 1, true) ~= nil)
    local _q, shows = main:gsub('require%("koassistant%.ui%.quick_panel"%)%.show%(', "")
    TestRunner:assertEqual(shows, 1, "a panel is shown from one place in main.lua")
    TestRunner:assertTrue(main:find('require("koassistant.ui.settings_window").show(self, open_id, on_close)', 1, true) ~= nil,
        "the Settings window opens on a named screen (test_settings_window: how)")
    -- the saved answers' switch stands on the popup's page too: the same row (a door), and
    -- not in the panel
    local popup_page, on_it = Schema:getItemById("minimal_popup_settings"), nil
    for _i, item in ipairs(popup_page.items) do
        if item.id == "kept_answer_popup" then on_it = item end
    end
    TestRunner:assertTrue(on_it ~= nil and on_it.door == true, "on the popup's page")
    TestRunner:assertEqual(on_it.path, Schema:getItemById("kept_answer_popup").path, "one key")
    for _i, ids in ipairs(popup_page.quick) do
        TestRunner:assertTrue((" " .. table.concat(ids, " ") .. " "):find(" kept_answer_popup ", 1, true) == nil, "not in the panel")
    end
    -- one copy of the list-popup shaping
    local image = read("koassistant/images/image_options.lua")
    TestRunner:assertTrue(image:find('require("koassistant.ui.quick_panel").popupItems(items)', 1, true) ~= nil,
        "the picture popup shapes its lists through the same function")
end)

UIManager.show, UIManager.close = real_show, real_close
Device.isTouchDevice = kept_touch

return TestRunner:summary()
