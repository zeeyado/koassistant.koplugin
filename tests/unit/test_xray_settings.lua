-- X-Ray Settings (B1080): one window for all that can be set about X-Rays, the same from every
-- door. Its pages are the Settings menu's, row for row and under the menu's names; a row says what
-- holds and whose it is; a list has the tabs For this book | Global where a book can have its own.
--
-- The windows, the lists and their stores are the plugin's real code, the dialogs recorded
-- (tests/lib/ui_recorder.lua); what the screen shows of them: tests/scenarios/s97_xray_settings.lua.
--
-- Run: lua tests/unit/test_xray_settings.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local unit_dir = info.source:match("@?(.*)"):match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
    return plugin_dir
end
local plugin_dir = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()
-- (no book here has files: a folder no other test writes to)
local saved_docsettings = package.loaded["docsettings"]
package.loaded["docsettings"] = {
    getSidecarDir = function() return "/nonexistent-koa-test-sidecars" end,
    isHashLocationEnabled = function() return false end,
}
local ui = require("ui_recorder").install()
local UIManager = require("ui/uimanager")
local ActionCache = require("koassistant.artifacts.action_cache")
local BookSettings = require("koassistant.books.book_settings")
local SafeDocSettings = require("koassistant.storage.doc_settings")
local Schema = require("koassistant.ui.settings_schema")
local XraySettings = require("koassistant.books.xray_settings")

-- everything replaced goes back: one Lua process runs the whole suite
local saved = {
    resolve = SafeDocSettings.resolve, same = SafeDocSettings.samePath, xray = ActionCache.getXrayCache,
    sections = ActionCache.getSectionXrayCount, group = ActionCache.groupXrays,
}
local books, sources = {}, {}
local saved_tick = rawget(UIManager, "nextTick")
UIManager.nextTick = function(_um, fn) fn() end
SafeDocSettings.resolve = function(path) return books[path] end
SafeDocSettings.samePath = function(a, b) return a == b end
ActionCache.getXrayCache = function() return sources.xray and { result = '{"characters": []}' } or nil end
ActionCache.getSectionXrayCount = function() return sources.sections or 0 end
ActionCache.groupXrays = function() return sources.group or {} end

local BOOK = "/b/one.epub"
local PAGES = { "xray_new", "xray_building", "xray_marks_and_cards", "xray_lists" }
local function eq(a, b, msg) TestRunner:assertEqual(a, b, msg) end
local function truthy(v, msg) TestRunner:assertTrue(v, msg) end

local function closeAll() for i = #ui.stack, 1, -1 do UIManager:close(ui.stack[i]) end end
-- A plugin on these settings, and a book with these values of its own (none: no book open)
local function world(features, values)
    closeAll()
    books, sources = {}, {}
    local p = { ui = {}, calls = {}, features = features or {} }
    p.settings = {
        data = { features = p.features },
        readSetting = function() return p.features end,
        saveSetting = function(_s, _k, v) assert(v == p.features) end,
        flush = function() end,
    }
    for _idx, name in ipairs({ "updateConfigFromSettings", "syncXrayMarks", "syncDictionaryBypass",
            "syncHighlightBypass", "_refreshXrayAutoState" }) do
        p[name] = function() p.calls[name] = (p.calls[name] or 0) + 1 end
    end
    local ds
    if values then
        ds = { data = values }
        function ds:readSetting(k) return self.data[k] end
        ds.readRaw = ds.readSetting
        function ds:saveSetting(k, v) self.data[k] = v end
        function ds:delSetting(k) self.data[k] = nil end
        function ds:flush() end
        books[BOOK] = ds
        p.ui.document = { file = BOOK }
    end
    return p, ds
end
local function words(w) return table.concat(ui:texts(w), " | ") end
local function row(prefix)
    for _idx, text in ipairs(ui:texts()) do
        if text:sub(1, #prefix) == prefix then return text end
    end
    error("no row starting with " .. prefix .. " in: " .. words(), 0)
end
local function nameOf(id) return Schema.nameOf(Schema:getItemById(id)) end
local function openPage(p, id, opts)
    XraySettings.show(p, opts)
    ui:tap(nameOf(id) .. "…")
end

print("\n  [The window and its pages]")

TestRunner:test("first what the book's X-Ray does now, then a door to each page of Settings → X-Ray", function()
    local p = world({}, {})
    truthy(XraySettings.show(p) == ui:top(), "it hands back the window it shows")
    eq(ui:top().title, "X-Ray Settings")
    eq(words(), "X-Ray Shows: Up to my position (protected) ▾ | Spoiler Protection: On ▾ | Automatic X-Ray: Off ▾"
        .. " | New X-Rays… | Building & Updates… | Underlined Names & Cards… | Lists & Entry Pages…"
        .. " | All Settings… | Close")
    -- what the Settings page has besides its pages is on the first window
    for _idx, item in ipairs(Schema:getItemById("xray_settings_menu").items) do
        if not item.items then
            truthy(words():find(XraySettings.name(item.id, true) .. ": ", 1, true) ~= nil, item.id .. " is on the window")
        end
    end
end)

TestRunner:test("a page has every row of the menu's page, in its order and under its name, and what a book alone has", function()
    local book_only = { xray_new = "Instructions", xray_building = "Checkpoint Spacing, Build Up To", xray_marks_and_cards = "", xray_lists = "" }
    local seen = {}
    for _idx, page_id in ipairs(PAGES) do
        local page = Schema:getItemById(page_id)
        local p = world({}, {})
        openPage(p, page_id)
        eq(ui:top().title:match("^[^\n]+"), nameOf(page_id), "the page's own name")
        local texts = ui:texts()
        eq(table.remove(texts), "Back", "it leads back")
        local at, besides = 1, {}
        local want = {}
        for _i, item in ipairs(page.items) do
            -- (the one row that is nobody's business beside a book)
            if item.id ~= "xray_auto_cooldown" then want[#want + 1] = item.book_text or Schema.nameOf(item, p) end
        end
        for _i, text in ipairs(texts) do
            local name = text:match("^(.-): ")
            truthy(name and text:find(name:gsub("%p", "%%%0") .. ": .+ ?[▾…]$") ~= nil, "a name, a value, and what a tap does: " .. text)
            truthy(not seen[name], name .. " stands once in all of it")
            seen[name] = true
            if name == want[at] then at = at + 1 else besides[#besides + 1] = name end
        end
        eq(at - 1, #want, page_id .. ": every row, in the menu's order")
        eq(table.concat(besides, ", "), book_only[page_id])
    end
end)

TestRunner:test("Back and a tap outside lead to the window, Close to who opened it", function()
    local p = world({}, {})
    local closed = 0
    openPage(p, "xray_lists", { on_close = function() closed = closed + 1 end })
    eq(#ui.stack, 1, "one window at a time")
    ui:tap("Back")
    eq(ui:top().title, "X-Ray Settings")
    ui:tap("New X-Rays…")
    ui:tapOutside()
    eq(ui:top().title, "X-Ray Settings")
    -- a list, left without a pick
    ui:tap("New X-Rays…")
    ui:tap(row("Depth: "))
    truthy(ui:top().title:find("^Depth") ~= nil or ui:top().title:find("epth", 1, true) ~= nil, ui:top().title)
    ui:tap("Close")
    eq(ui:top().title, "New X-Rays")
    ui:tap("Back")
    eq(#ui.stack .. " " .. closed, "1 0")
    ui:tap("Close")
    eq(#ui.stack .. " " .. closed, "0 1")
end)

TestRunner:test("with no book at hand: the values for all books, no row that is a book's alone, no tabs", function()
    local p = world({})
    XraySettings.show(p)
    truthy(words():find("Spoiler Protection: On ▾ | Automatic X-Ray (all books): Off ▾ | New X-Rays…", 1, true) == 1, words())
    for _idx, page_id in ipairs(PAGES) do
        ui:tap(nameOf(page_id) .. "…")
        for _i, name in ipairs({ "Instructions: ", "Checkpoint Spacing: ", "Build Up To: ", "Follow global" }) do
            truthy(not words():find(name, 1, true), page_id .. " without " .. name)
        end
        truthy(not words():find("(book)", 1, true), words())
        ui:tap("Back")
    end
    ui:tap("Underlined Names & Cards…")
    ui:tap(row("Card Shows: "))
    eq(ui:top().title:match("^[^\n]+"), "Card Shows (all books)")
    truthy(not words():find("Global", 1, true), "no tabs: " .. words())
    ui:tap("○ Whole entry")
    eq(p.features.xray_card_length, "full")
    eq(row("Card Shows: "), "Card Shows: Whole entry ▾")
end)

print("\n  [What a book has of its own]")

-- Each row a book can have its own value of, by what decides it in the end
local OWN = { "passive_marking", "xray_marking_families", "xray_marking_tap", "xray_selection_intercept",
    "upcoming_entities", "exact_hits", "xray_card_length" }
-- What BookSettings.resolveXrayMarking, the reader of all of them, makes of a book's values
local READS = {
    xray_marking = "enabled", xray_marking_density = "density", xray_marking_families = "families", xray_marking_tap = "tap",
    xray_selection_intercept = "intercept", xray_show_ahead_entities = "ahead", xray_ahead_card = "ahead_card",
    xray_card_length = "card_length",
}

TestRunner:test("every choice of every such row: the book keeps it, the row says it is the book's, all books' value stands", function()
    local many = 0
    for _idx, id in ipairs(OWN) do
        local item = Schema:getItemById(id)
        local choices = item.options or { { label = "On", value = true }, { label = "Off", value = false } }
        for i, choice in ipairs(choices) do
            local p, ds = world({}, {})
            openPage(p, "xray_marks_and_cards")
            local before = row(XraySettings.name(id, true) .. ": ")
            truthy(not before:find("(book)", 1, true), before)
            ui:tap(before)
            truthy(words():find("[For this book] | Global", 1, true) == 1, id .. ": the tabs, on this book's: " .. words())
            truthy(words():find("● Follow global (", 1, true) ~= nil, "it follows the value for all books: " .. words())
            ui:tap("○ " .. (choice.label or choice.text))
            local after = row(XraySettings.name(id, true) .. ": ")
            eq(after, XraySettings.name(id, true) .. ": " .. (choice.short or choice.label or choice.text) .. " (book) ▾")
            eq(next(p.features), nil, id .. ": nothing is written for all books")
            -- what the pick means is what the reader of these values finds
            local found = BookSettings.resolveXrayMarking(ds, {})
            for setting, value in pairs(choice.set or { [id] = choice.value }) do
                if READS[setting] and found[READS[setting]] ~= nil then
                    eq(found[READS[setting]], value, id .. " choice " .. i .. ": " .. setting)
                    many = many + 1
                end
            end
            -- and Follow global takes it all away again
            ui:tap(after)
            ui:tap("○ " .. words():match("○ (Follow global %b())"))
            eq(next(ds.data), nil, id .. " choice " .. i .. ": nothing of it is left with the book")
            eq(row(XraySettings.name(id, true) .. ": "), before)
        end
    end
    truthy(many >= 16, "choices looked up: " .. many)
end)

TestRunner:test("a row for two settings is one list: whether names are underlined, and how often", function()
    -- off for all books, and a book that says only how often: Off is not the book's
    local p, ds = world({ xray_marking = false }, { [BookSettings.KEY_XRAY_MARKING_DENSITY] = "chapter" })
    openPage(p, "xray_marks_and_cards")
    eq(row("Underline Names: "), "Underline Names: Off ▾")
    -- on in this book: how often is the book's own already
    ui:tap(row("Underline Names: "))
    truthy(words():find("● Follow global (Off)", 1, true) ~= nil, words())
    ui:tap("○ Off")
    eq(row("Underline Names: "), "Underline Names: Off (book) ▾")
    eq(ds.data[BookSettings.KEY_XRAY_MARKING_DENSITY], "chapter", "Off leaves how often as it was")
    -- the value for all books, from its tab: two settings, each told
    ui:tap(row("Underline Names: "))
    ui:tap("Global")
    local before = p.calls.syncXrayMarks or 0
    local choice = Schema:getItemById("passive_marking").options[3]
    ui:tap("○ " .. (choice.label or choice.text))
    eq(p.features.xray_marking, choice.set.xray_marking)
    eq(p.features.xray_marking_density, choice.set.xray_marking_density)
    truthy((p.calls.syncXrayMarks or 0) > before, "the page's lines are drawn anew")
    eq(row("Underline Names: "), "Underline Names: Off (book) ▾", "the book's own stands")
end)

TestRunner:test("Follow global for all of these: there while the book holds one of the nine, and all go", function()
    local p, ds = world({}, { [BookSettings.KEY_XRAY_CARD] = "popup", [BookSettings.KEY_XRAY_MARKING_TAP] = false,
        [BookSettings.KEY_XRAY_DEPTH] = "deep" })
    sources = { xray = true, sections = 2, group = { 1 } }
    openPage(p, "xray_marks_and_cards")
    truthy((ui:top().title .. (ui:top().text or "")):find("The names come from: this book's X-Ray, 2 section X-Rays, 1 other book in its group", 1, true) ~= nil,
        "whose names they are (B329)")
    eq(row("Open Entries As: "), "Open Entries As: Floating popup (book) ▾")
    ui:tap("Follow global for all of these")
    eq(ds.data[BookSettings.KEY_XRAY_CARD], nil)
    eq(ds.data[BookSettings.KEY_XRAY_MARKING_TAP], nil)
    eq(ds.data[BookSettings.KEY_XRAY_DEPTH], "deep", "no other setting of the book's")
    truthy(not words():find("Follow global", 1, true), "the row went with them: " .. words())
    eq(p.calls.syncXrayMarks .. " " .. p.calls.syncDictionaryBypass .. " " .. p.calls.syncHighlightBypass, "1 1 1")
end)

TestRunner:test("New X-Rays and Building & Updates: the book's own, in the words of their lists", function()
    local p, ds = world({}, { [BookSettings.KEY_XRAY_DEPTH] = "deep", [BookSettings.KEY_XRAY_GOAL] = 0.4,
        [BookSettings.KEY_XRAY_CARRIED] = "list" })
    openPage(p, "xray_new")
    eq(row("Preset: "), "Preset: Custom (book) ▾")
    eq(row("Depth: "), "Depth: " .. BookSettings.xrayDepthLabel("deep") .. " (book) ▾")
    eq(row("Instructions: "), "Instructions: not set ▾")
    ui:tap("Back")
    ui:tap("Lists & Entry Pages…")
    eq(row("Entries from Other Books: "), "Entries from Other Books: Separate list only (book) ▾")
    ui:tap("Back")
    ui:tap("Building & Updates…")
    eq(row("Checkpoint Spacing: "), "Checkpoint Spacing: Recommended ▾")
    eq(row("Build Up To: "), "Build Up To: 40% ▾")
    ui:tap(row("Build Up To: "))
    ui:tap("○ Whole book (default)")
    eq(ds.data[BookSettings.KEY_XRAY_GOAL], nil)
    eq(row("Build Up To: "), "Build Up To: Whole book ▾")
    -- the spacing's own list
    local asked
    p._showXraySpacingPicker = function(_p, o) asked = o end
    ui:tap(row("Checkpoint Spacing: "))
    eq(#ui.stack .. " " .. asked.path, "0 " .. BOOK)
    asked.on_pick(0.1)
    eq(row("Checkpoint Spacing: "), "Checkpoint Spacing: " .. BookSettings.xraySpacingLabel(0.1) .. " (book) ▾")
end)

TestRunner:test("another book than the open one: its values, and its lists write to it", function()
    local p = world({}, {})
    local other = { data = { [BookSettings.KEY_XRAY_CARD_LENGTH] = "full" } }
    for name, fn in pairs(books[BOOK]) do if type(fn) == "function" then other[name] = fn end end
    books["/b/other.epub"] = other
    openPage(p, "xray_marks_and_cards", { file = "/b/other.epub" })
    eq(row("Card Shows: "), "Card Shows: Whole entry (book) ▾")
    ui:tap(row("Card Shows: "))
    ui:tap("○ First sentence only")
    eq(other.data[BookSettings.KEY_XRAY_CARD_LENGTH], "sentence")
    eq(next(books[BOOK].data), nil, "the open book holds nothing of it")
end)

print("\n  [The same rows elsewhere]")

TestRunner:test("the Settings menu's row says the same value, and one of them is a row of a card's or the browser's menu", function()
    local p = world({ xray_default_depth = "deep", xray_carried_entries = "list" }, {})
    for id, want in pairs({
        xray_default_preset_picker = "Preset: Custom", xray_default_categories_picker = "Categories: People, Places, Ideas, Terms",
        xray_default_depth_picker = "Depth: " .. BookSettings.xrayDepthLabel("deep"),
        xray_carried_entries_picker = "Entries from Other Books: Separate list only",
    }) do
        eq(Schema:getItemById(id).text_func(p), want)
    end
    local picked, closed = nil, 0
    local card = XraySettings.row(p, "xray_card_length", BOOK)
    eq(card.text, "Card Shows: First sentence ▾")
    card.pick({ target_override = "book", on_pick = function(value) picked = value end, on_close = function() closed = closed + 1 end })
    ui:tap("○ Whole entry")
    truthy(picked ~= nil and closed == 1, "who asked is told of the pick")
    eq(XraySettings.row(p, "xray_card_length").text, "Card Shows: Whole entry (book) ▾", "(the open book's)")
end)

TestRunner:test("every door opens the one window: Settings' own page names it, and Book Settings leads to it", function()
    local QuickPanel = require("koassistant.ui.quick_panel")
    local p = world({}, {})
    eq(Schema:getItemById(XraySettings.PAGE).window, "koassistant.books.xray_settings")
    truthy(QuickPanel.has(p, XraySettings.PAGE) and QuickPanel.has(p, "dictionary_settings") and not QuickPanel.has(p, "xray_new")
        and not QuickPanel.has(p, "no_such_page"))
    local closed = 0
    truthy(QuickPanel.show(p, XraySettings.PAGE, { file = BOOK, on_close = function() closed = closed + 1 end }) == ui:top())
    eq(ui:top().title, "X-Ray Settings")
    ui:tap("Close")
    eq(closed, 1)
    local asked
    p.showFeaturePanel = function(_p, id, opts) asked = { id = id, opts = opts } end
    local back = function() end
    BookSettings.showXrayConfig({ plugin = p, ui = p.ui, document_path = BOOK, on_close = back })
    eq(asked.id .. " " .. asked.opts.file, XraySettings.PAGE .. " " .. BOOK)
    truthy(asked.opts.on_close == back)
    -- the X-Ray button's popup, with an X-Ray and without
    local fh = assert(io.open(plugin_dir .. "/main.lua", "r"))
    local main = fh:read("*a")
    fh:close()
    local _a, doors = main:gsub('self_ref:showFeaturePanel%("xray_settings_menu", { file = sx_file', "")
    eq(doors, 2, "both forms of the popup")
end)

closeAll()
SafeDocSettings.resolve, SafeDocSettings.samePath = saved.resolve, saved.same
ActionCache.getXrayCache, ActionCache.getSectionXrayCount, ActionCache.groupXrays = saved.xray, saved.sections, saved.group
ui:restore()
UIManager.nextTick = saved_tick
package.loaded["docsettings"] = saved_docsettings

print("")
print(string.format("Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
