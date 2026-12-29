-- Flow tests on the koamock fixture (docs/test_automation_plan.md, layer 1):
-- an X-Ray entry's More… popup and what it opens, driven through the browser's
-- REAL code with the dialogs recorded (tests/lib/ui_recorder.lua), on the
-- invented "Mock Series 3" X-Ray the desktop fixture writes to disk
-- (tests/lib/koamock.lua). The device round's do-X-expect-Y steps, minus
-- what only a screen shows:
--   * B534: Move back to entries from other books only on an entry added from the carried
--     list, never on one that only carries history from an earlier book
--   * B535: Illustrate… opens the image settings panel; Illustrate with a
--     note… asks for the note and draws the entry with it
--   * B535: a note that names an entry brings it to the prompt writer
--   * Merge with another entry…: the entry page stays under the pick (Cancel,
--     Back and a tap outside land on it); a merge, by hand or by the AI,
--     lands on the kept entry
--   * B1020: Link with an entry of another book… marks a later volume of the
--     series and asks before its names are listed
--   * B1026: Not the same as in another book…: where the row stands, its
--     question, and what the entry gives back; who merely shares a nickname
--     with an entry is neither "already linked" nor "already in this book"
--   * B918: a long press on an entry's row in a list opens the entry's menu
--     (the page's More… rows plus what the page has as buttons), in the
--     middle of the screen, and what a row of it opens comes back to the list
--     (the names screen stays over the list: no entry page is opened under it)
--   * B579: an entry an update named anew keeps what the reader set about its
--     names, its AI Wiki, its Move back and its page
--   * B1029: an answer that was cut off: the AI merge of two entries refuses
--     it, an AI Wiki shows it and keeps the saved one
--   * B943: the entry page's buttons (the reader's row over the fixed row,
--     back saying where it goes, a button with nothing for the entry greyed
--     out), its connections as a popup over the page, More… with the page's
--     settings under a double line, name buttons for a reader who asked
--   * B1043: More… has what fits the page: nothing about names where things
--     stand, a title to change for an event, and no More… with nothing in it
--   * B1158: a part of events: its page to read (every event's names as links,
--     a card from it, that entry's page and back to the place it was left at),
--     its list, an event's own page (who is in it, no History, no connections),
--     a chat about the whole part
--   * a name in the page's text: the card a tap on a marked name in the book
--     opens, from it that entry's page, and back to where the reader was
--   * B012: a card's name that two entries hold: the card's tap asks which,
--     its rows tell two of one name apart, a tap beside it opens nothing
--   * B943: an entry's history one step at a time (the steps and their
--     words, the window that walks them, the question before the first step
--     past the reader's place)
--   * B1090: that window opens on what each checkpoint added to the entry
--   * B956: what KOReader's search is given for a mention tapped in a PDF
--
-- Run: lua tests/unit/test_flow_xray_entry.lua  (or lua tests/run_tests.lua --unit)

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
end
setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()
local Recorder = require("ui_recorder")
local KoaMock = require("koamock")

-- ------------------------------------------------------------------ stubs
-- One Lua process runs every test file: everything replaced here goes back.
local saved = {}
local function stub(name, value)
    saved[#saved + 1] = { name = name, value = package.loaded[name] }
    package.loaded[name] = value
end
local function class()
    local C = {}
    function C:new(o) return setmetatable(o or {}, { __index = self }) end
    function C:extend(o) return setmetatable(o or {}, { __index = self }) end
    return C
end
for _idx, name in ipairs({ "ui/event", "ui/widget/menu" }) do
    -- (an earlier file of the suite may have left a list that cannot be built:
    -- the popup of connections builds one)
    if not (package.loaded[name] and package.loaded[name].new) then stub(name, class()) end
end
stub("ui/widget/textwidget", {
    new = function(_self, o)
        -- (eight dots a letter at a button's own size, fewer at a smaller one)
        local per_letter = o.face and o.face.size and o.face.size * 0.4 or 8
        return { getSize = function() return { w = #(o.text or "") * per_letter } end, free = function() end }
    end,
})
stub("device", {
    screen = {
        getWidth = function() return 800 end,
        getHeight = function() return 600 end,
        scaleBySize = function(_self, n) return n end,
        isColorEnabled = function() return false end,
        getSize = function() return { w = 800, h = 600 } end,
    },
    isTouchDevice = function() return false end,
    hasKeys = function() return false end,
})
stub("ui/font", { getFace = function(_self, _name, size) return { size = size } end })
stub("ui/size", { padding = { default = 0, large = 0, fullscreen = 0, button = 0 }, margin = { default = 0 },
    line = { thick = 1, medium = 1 }, border = { default = 1 } })
stub("ui/network/manager", { runWhenConnected = function(_self, fn) fn() end })
-- The keys file is the machine's own: with no stand-in, who can draw a picture
-- (Illustrate…) depends on where the suite runs. No keys here; a test that
-- needs one brings it (withKeys).
stub("apikeys", {})
-- luasocket's mime is not in the shared mock; the image generator calls it
-- only at response time
if not package.loaded["mime"] then
    stub("mime", { b64 = function(s) return s end, unb64 = function(s) return s end })
end
stub("koassistant.books.book_groups", {
    KIND_SERIES = "series", KIND_PROJECT = "project", KIND_PLAIN = "plain",
    groupsFor = function() return {} end,
    kindOf = function(g) return g.kind end,
    displayTitle = function(path) return path end,
    shortName = function(text) return text end,
    -- no groups here: a carried row names its source title
    carriedSourceLabeler = function() return function(s) return s.source or "", false end end,
})
local SDS = require("koassistant.storage.doc_settings")
local saved_resolve, saved_overlay = SDS.resolve, SDS.overlayCustomProps
SDS.resolve = function()
    return { readSetting = function() return nil end }
end
SDS.overlayCustomProps = function(props) return props or {} end
_G.G_reader_settings = _G.G_reader_settings or {
    _store = {},
    readSetting = function(self, key, default)
        local v = self._store[key]
        if v == nil then return default end
        return v
    end,
    saveSetting = function(self, key, value) self._store[key] = value end,
    flush = function() end,
}
stub("docsettings", {
    getSidecarDir = function(_self, _doc_path, _force) return "/tmp" end,
    isHashLocationEnabled = function() return false end,
})
-- (loaded anew, with this file's book settings and not another file's)
stub("koassistant.artifacts.pinned_manager", nil)
-- The dialogs are recorded from here on, and the X-Ray's pages (chat windows:
-- the real class but for what it would lay out); the browser and the chat
-- window are loaded fresh so they pick up this file's stubs
local CHAT_WINDOW = "koassistant.ui.chatgptviewer"
local had_window = package.loaded[CHAT_WINDOW]
package.loaded[CHAT_WINDOW] = nil
require(CHAT_WINDOW)
local ui = Recorder.install({ CHAT_WINDOW })
local ActionCache = require("koassistant.artifacts.action_cache")
local promoted = {}
local saved_promoted, saved_ladder = ActionCache.getPromotedStubs, ActionCache.getXrayLadderCount
ActionCache.getPromotedStubs = function() return promoted end
ActionCache.getXrayLadderCount = function() return 0 end
local had_browser = package.loaded["koassistant.xray.xray_browser"]
package.loaded["koassistant.xray.xray_browser"] = nil
local XrayBrowser = require("koassistant.xray.xray_browser")
local XrayParser = require("koassistant.xray.xray_parser")
local ImageGenerator = require("koassistant.images.image_generator")

-- ------------------------------------------------------------------ fixture
-- The plugin as the browser sees it: settings with an image provider, whose
-- key withKeys brings (the keys are fake and nothing is sent: the picture
-- itself is stubbed below)
local features = { image_gen_provider = "openai", provider = "anthropic" }
local plugin = {
    settings = { data = { features = features },
        readSetting = function(_self, k) return k == "features" and features or nil end },
    updateConfigFromSettings = function() end,
    imageStyleItems = function() return {} end,
    showQuickSettingsPopup = function() end,
}

local function browser(data, file)
    return setmetatable({
        xray_data = data,
        metadata = { book_file = file, plugin = plugin, enable_emoji = false,
            configuration = { features = features }, title = "Mock Series 3 - The Orchard" },
        nav_stack = {},
        menu = { item_table = {}, paths = {}, switchItemTable = function() end },
        _ledger_gen = 0,
    }, { __index = XrayBrowser })
end

local function entry(data, cat, name)
    for _idx, item in ipairs(data[cat] or {}) do
        if XrayParser.getItemName(item, cat) == name then return item end
    end
    error("no entry " .. name)
end

local function withKeys(fn)
    local prev = package.loaded["apikeys"]
    package.loaded["apikeys"] = { openai = "sk-flow-test" }
    local ok, err = pcall(fn)
    package.loaded["apikeys"] = prev
    if not ok then error(err, 0) end
end

local function moreOf(b, item, cat)
    ui.stack = {}
    b:_showEntityManagePopup(item, cat, XrayParser.getItemName(item, cat), nil, nil, nil, true, {})
    return ui:top()
end

-- What a run that saves its own result gets for an answer: the plugin's real
-- hand-over (the browser's flows reach a stand-in of the dialogs, which sends
-- nothing)
local real_dialogs
local function realDialogs()
    if not real_dialogs then
        local had = package.loaded["koassistant.ui.dialogs"]
        package.loaded["koassistant.ui.dialogs"] = nil
        real_dialogs = require("koassistant.ui.dialogs")
        package.loaded["koassistant.ui.dialogs"] = had
    end
    return real_dialogs
end
local function handedOver(answer, action)
    local messages = { { role = "user", content = "q" }, { role = "assistant", content = answer } }
    return realDialogs()._headlessResult({ getMessages = function() return messages end,
        getModel = function() return "mock-model" end }, { features = {} }, action)
end
--- How a failed request is said, by the real function
local function saysWhy(...) return realDialogs().showRequestError(...) end

-- ------------------------------------------------------------------ tests
print("")
print("  [More… on an entry (B534)]")

TestRunner:test("an entry with history from an earlier book: no Move back", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local tamsin = entry(data, "characters", "Tamsin Vael")
    TestRunner:assertTrue(type(tamsin.background) == "table" and #tamsin.background > 0,
        "the fixture gives her a line from volume 1")
    local popup = moreOf(browser(data, file), tamsin, "characters")
    TestRunner:assertTrue(ui:has("Names and matching…", popup), table.concat(ui:texts(popup), " | "))
    TestRunner:assertTrue(not ui:has("Edit search terms", popup) and not ui:has("Rename…", popup),
        "B533: one row for both")
    TestRunner:assertTrue(not ui:has("Move back to entries from other books", popup),
        "never carried here: " .. table.concat(ui:texts(popup), " | "))
end)

TestRunner:test("an entry added from the carried list: Move back, then its confirm", function()
    local data, file = KoaMock.xray("Mock Series 3")
    -- Oswin Tarr: the fixture's hand-added entry and its record
    promoted = KoaMock.promoted("Mock Series 3")
    local ok, err = pcall(function()
        TestRunner:assertEqual(promoted["oswin tarr"], "Oswin Tarr", "the planted record")
        local popup = moreOf(browser(data, file), entry(data, "characters", "Oswin Tarr"), "characters")
        ui:tap("Move back to entries from other books", popup)
        local confirm = ui:top()
        TestRunner:assertTrue(confirm and confirm.ok_text == "Move", "the confirm")
        TestRunner:assertTrue(tostring(confirm.text):find("Oswin Tarr", 1, true) ~= nil, tostring(confirm.text))
        -- the same record on Tamsin, who has history but was never added by hand
        local tamsin = moreOf(browser(data, file), entry(data, "characters", "Tamsin Vael"), "characters")
        TestRunner:assertTrue(not ui:has("Move back to entries from other books", tamsin), "the record names Oswin only")
        -- an update has called him by another name since (B579)
        local oswin = entry(data, "characters", "Oswin Tarr")
        oswin.name, oswin.aliases = "Oswin of the Marsh", { "Oswin Tarr" }
        local b, cleared = browser(data, file), {}
        b._commitDormantOp = function() return true end
        b.buildCategoryItems = function() return {} end
        local saved_clear = ActionCache.clearPromotedStub
        ActionCache.clearPromotedStub = function(_file, name) cleared[#cleared + 1] = name end
        local ok2, err2 = pcall(function()
            ui:tap("Move back to entries from other books", moreOf(b, oswin, "characters"))
            ui:tap("Move")
        end)
        ActionCache.clearPromotedStub = saved_clear
        if not ok2 then error(err2, 0) end
        TestRunner:assertEqual(table.concat(cleared, "|"), "oswin tarr", "off the record under the name he had")
    end)
    promoted = {}
    if not ok then error(err, 0) end
end)

print("")
print("  [Illustrate (B535)]")

TestRunner:test("Illustrate… opens the picture popup: a note for this picture, then the picture", function()
    -- the popup's own widgets are the headless scenario's (s06); here its spec
    local ImageOptions = require("koassistant.images.image_options")
    local saved_generate, saved_show = ImageGenerator.generate, ImageOptions.show
    local drawn, spec
    ImageGenerator.generate = function(_text, _config, _settings, book_info, gen_opts)
        drawn = { book_info = book_info, gen_opts = gen_opts }
    end
    ImageOptions.show = function(_plugin, s) spec = s end
    local ok, err = pcall(withKeys, function()
        local data, file = KoaMock.xray("Mock Series 3")
        local popup = moreOf(browser(data, file), entry(data, "characters", "Gil Rook"), "characters")
        ui:tap("Illustrate…", popup)
        TestRunner:assertEqual(spec.title, "Illustrate \"Gil Rook\"")
        TestRunner:assertTrue(spec.note == true and spec.writer == true, "a note row and the writer row")
        TestRunner:assertTrue(spec.xray == nil, "no picks: the entry is the subject")
        TestRunner:assertEqual(spec.book, file, "the book, for its own image style")
        TestRunner:assertEqual(#spec.actions, 1)
        TestRunner:assertEqual(spec.actions[1].text .. " | " .. spec.actions[1].background_text, "Illustrate | Illustrate in background")
        spec.state.note = "up the ladder, at dusk"
        spec.actions[1].callback(true)
        TestRunner:assertEqual(drawn.gen_opts.start_away, true, "the second button: behind the page")
        spec.actions[1].callback()
        TestRunner:assertEqual(drawn.gen_opts.start_away, nil, "the first one: in its window, whatever was tapped before")
        TestRunner:assertTrue(drawn ~= nil, "the picture was asked for")
        TestRunner:assertEqual(drawn.gen_opts.note, "up the ladder, at dusk")
        TestRunner:assertEqual(drawn.gen_opts.entry.name, "Gil Rook")
        TestRunner:assertEqual(drawn.book_info.file, file)
        drawn, spec = nil, nil
        moreOf(browser(data, file), entry(data, "characters", "Gil Rook"), "characters")
        ui:tap("Illustrate…")
        spec.actions[1].callback()
        TestRunner:assertTrue(drawn ~= nil and drawn.gen_opts.note == nil, "no note typed: none sent")
    end)
    ImageGenerator.generate, ImageOptions.show = saved_generate, saved_show
    if not ok then error(err, 0) end
end)

TestRunner:test("Illustrate… is there with no key at all: the tap asks who draws, takes a key and goes on (B1045)", function()
    local ImageOptions = require("koassistant.images.image_options")
    local saved_show, saved_box = ImageOptions.show, plugin.showApiKeyDialog
    local spec, box
    ImageOptions.show = function(_plugin, s) spec = s end
    plugin.showApiKeyDialog = function(_self, provider, _name, _optional, on_change, _append, on_cancel)
        box = { provider = provider, on_change = on_change, on_cancel = on_cancel }
    end
    local ok, err = pcall(function()
        local data, file = KoaMock.xray("Mock Series 3")
        moreOf(browser(data, file), entry(data, "characters", "Gil Rook"), "characters")
        ui:tap("Illustrate…")
        TestRunner:assertTrue(spec == nil, "no picture popup before somebody can draw")
        TestRunner:assertEqual((ui:top().title:gsub("\n.*", "")), "OpenAI is your image provider, but it has no API key yet. "
            .. "A provider marked (no key) asks for its API key first. Your answer is saved as the image provider (Settings → Images → Provider).")
        ui:tap("OpenAI (no key)")
        TestRunner:assertEqual(box.provider, "openai")
        -- left without a key: the question is back
        box.on_cancel()
        TestRunner:assertTrue(ui:has("OpenAI (no key)"), "the question again")
        ui:tap("OpenAI (no key)")
        features.api_keys = { openai = "sk-flow-test" }
        box.on_change()
        TestRunner:assertTrue(spec ~= nil, "the picture's popup")
        TestRunner:assertEqual(spec.title, "Illustrate \"Gil Rook\"")
        TestRunner:assertEqual(features.image_gen_provider, "openai")
    end)
    features.api_keys = nil
    ImageOptions.show, plugin.showApiKeyDialog = saved_show, saved_box
    if not ok then error(err, 0) end
end)

TestRunner:test("a note that names an entry brings it to the prompt writer", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local saved_parsed, saved_run = ActionCache.parsedXrayFor, ImageGenerator._run
    local DataAccess = require("koassistant.ui.data_access")
    local saved_access = DataAccess.withAccess
    local run
    ActionCache.parsedXrayFor = function() return { data = data, entry = { used_book_text = true } } end
    DataAccess.withAccess = function(_plugin, _action, _opts, run_fn) run_fn({}) end
    ImageGenerator._run = function(st) run = st end
    local ok, err = pcall(function()
        ImageGenerator._askAndRun("openai", "He handed her the knife by way of hello.",
            { provider = "anthropic", features = { image_gen_frame_context = false } }, plugin.settings,
            { file = file, title = "Mock Series 3 - The Orchard" },
            { note = "this is Gil Rook by the way", plugin = plugin })
        TestRunner:assertTrue(run ~= nil, "the run went ahead")
        TestRunner:assertEqual(#run.entries, 1, "the passage names nobody; the note names one")
        TestRunner:assertEqual(run.entries[1].name, "Gil Rook")
    end)
    ActionCache.parsedXrayFor, ImageGenerator._run = saved_parsed, saved_run
    DataAccess.withAccess = saved_access
    if not ok then error(err, 0) end
end)

print("")
print("  [Link with an entry of another book… (B1020)]")

TestRunner:test("a later volume says so and asks before its names are listed; an earlier one lists them at once", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local Groups = package.loaded["koassistant.books.book_groups"]
    local saved_groups, saved_cache, saved_held = Groups.groupsFor, ActionCache.getXrayCache, ActionCache.heldBackLaterFiles
    local saved_never = ActionCache.getNeverMergePairs
    local EARLIER, LATER = "/b/Mock Series 2.epub", "/b/Mock Series 4.epub"
    Groups.groupsFor = function() return { { id = "g", kind = "series", books = { EARLIER, file, LATER } } } end
    ActionCache.getXrayCache = function(path)
        if path == EARLIER then return { result = '{"characters":[{"name":"Petra Lund"}]}' } end
        if path == LATER then return { result = '{"characters":[{"name":"Tamsin Vael"},{"name":"Ysolde Wren"}]}' } end
    end
    plugin._inBookGroup = function() return true end
    local held = { [LATER] = "Mock Series 4" }
    ActionCache.heldBackLaterFiles = function(book) return book == file and held or {} end
    local function books()
        ui:tap("Link with an entry of another book…",
            moreOf(browser(data, file), entry(data, "characters", "Tamsin Vael"), "characters"))
        return ui:top()
    end
    local ok, err = pcall(function()
        local pick = books()
        TestRunner:assertTrue(ui:has(LATER .. " (later in the series)", pick), table.concat(ui:texts(pick), " | "))
        TestRunner:assertTrue(ui:has(EARLIER, pick), "the volume before is not marked")
        ui:tap(LATER .. " (later in the series)", pick)
        local confirm = ui:top()
        TestRunner:assertEqual(confirm.ok_text, "Open it")
        TestRunner:assertTrue(tostring(confirm.text):find(LATER .. " comes later in the series", 1, true) ~= nil,
            tostring(confirm.text))
        TestRunner:assertTrue(not ui:has("Ysolde Wren") and not ui:has("Tamsin Vael (already linked)"),
            "neither a name of that volume nor who comes back in it")
        confirm.ok_callback()
        TestRunner:assertTrue(ui:has("Ysolde Wren") and ui:has("Tamsin Vael (already linked)"), "Open it lists them")
        -- the volume before asks nothing
        ui:tap(EARLIER, books())
        TestRunner:assertTrue(ui:has("Petra Lund"), table.concat(ui:texts(ui:top()), " | "))
        -- nor does the later one once the reader may see it
        held = {}
        pick = books()
        TestRunner:assertTrue(ui:has(LATER, pick), table.concat(ui:texts(pick), " | "))
        ui:tap(LATER, pick)
        TestRunner:assertTrue(ui:has("Ysolde Wren"), "listed at once")
        -- one who shares a name with the entry is it already, unless the reader keeps the two apart (B580)
        ActionCache.getXrayCache = function()
            return { result = '{"characters":[{"name":"Old Vael","aliases":["Tamsin Vael"]}]}' }
        end
        ui:tap(EARLIER, books())
        TestRunner:assertTrue(ui:has("Old Vael (already linked)"), table.concat(ui:texts(ui:top()), " | "))
        ActionCache.getNeverMergePairs = function(book)
            return book == file and { { "Old Vael", "Tamsin Vael" } } or {}
        end
        ui:tap(EARLIER, books())
        TestRunner:assertTrue(ui:has("Old Vael"), "kept apart: it can be linked after all: "
            .. table.concat(ui:texts(ui:top()), " | "))
        -- one who merely shares a nickname with it is not it by that: the link would say so (B1026)
        ActionCache.getNeverMergePairs = function() return {} end
        entry(data, "characters", "Tamsin Vael").aliases = { "the Warden" }
        ActionCache.getXrayCache = function()
            return { result = '{"characters":[{"name":"Old Vael","aliases":["the Warden"]}]}' }
        end
        ui:tap(EARLIER, books())
        TestRunner:assertTrue(ui:has("Old Vael"), table.concat(ui:texts(ui:top()), " | "))
    end)
    Groups.groupsFor, ActionCache.getXrayCache, ActionCache.heldBackLaterFiles = saved_groups, saved_cache, saved_held
    ActionCache.getNeverMergePairs = saved_never
    plugin._inBookGroup = nil
    if not ok then error(err, 0) end
end)

print("")
print("  [Not the same as in another book… (B1026)]")

-- An entry with lines from other books, whose X-Rays `others` holds by file
local NOT_THE_SAME = "Not the same as in another book…"
local function partHarness(elias, others, fn)
    local names = { "getNeverMergePairs", "addNeverMergePair", "clearRemovedStub", "parsedXrayFor" }
    local before = {}
    for _idx, name in ipairs(names) do before[name] = ActionCache[name] end
    local h = { pairs = {}, wanted = {} }
    ActionCache.getNeverMergePairs = function() return h.pairs end
    ActionCache.addNeverMergePair = function(_file, a, b) h.pairs[#h.pairs + 1] = { a, b } return true end
    ActionCache.clearRemovedStub = function(_file, name) h.wanted[#h.wanted + 1] = name end
    ActionCache.parsedXrayFor = function(file) return others[file] and { data = others[file] } or nil end
    h.data = { type = "fiction", characters = { elias, { name = "Petra Lund", description = "Kept the orchard." } },
        timeline = { { event = "The ferry sinks", significance = "x" } } }
    h.b = browser(h.data, "/b/this.epub")
    h.b._commitDormantOp = function(_self, apply_fn, text)
        h.said = text
        return apply_fn(h.data)
    end
    h.b._rebuildToDetail = function(_self, key, name) h.landed = key .. "/" .. name end
    -- the entry as its page reads: names, and what each other book says
    function h.told(item)
        local out = { item.name, "[" .. table.concat(item.aliases or {}, ", ") .. "]" }
        for _idx, b in ipairs(item.background or {}) do out[#out + 1] = b.source .. ": " .. b.text end
        return table.concat(out, " ")
    end
    function h.carried()
        local out = {}
        for i, row in ipairs(h.data[XrayParser.DORMANT_KEY] or {}) do
            out[i] = h.told(row) .. " (" .. row.source .. ": " .. row.description .. ")"
        end
        return table.concat(out, " | ")
    end
    local ok, err = pcall(fn, h)
    for _idx, name in ipairs(names) do ActionCache[name] = before[name] end
    if not ok then error(err, 0) end
end
local function line(n, text) return { source = "Vol " .. n, file = "/" .. n, text = text } end

TestRunner:test("where an entry has a line from another book; the question names both, and the other one is carried again", function()
    local elias = { name = "Elias Marsh", aliases = { "the Captain", "Captain Voss", "Old Voss" }, description = "A lieutenant.",
        background = { line(1, "Drowned with the ferry.") } }
    partHarness(elias, { ["/1"] = { type = "fiction", characters = {
        { name = "Elias Marsh", description = "A cadet." },
        { name = "Captain Voss", aliases = { "the Captain", "Old Voss" }, role = "Ferryman", description = "Drowned with the ferry." },
    } } }, function(h)
        local petra, event = h.data.characters[2], h.data.timeline[1]
        TestRunner:assertTrue(not ui:has(NOT_THE_SAME, moreOf(h.b, petra, "characters")), "nothing of another book on her page")
        TestRunner:assertTrue(not ui:has(NOT_THE_SAME, moreOf(h.b, event, "timeline")), "an event is nobody")
        h.b.scope = { label = "Chapter 1" }
        TestRunner:assertTrue(not ui:has(NOT_THE_SAME, moreOf(h.b, elias, "characters")), "not from a section's view")
        h.b.scope = nil
        -- (added by hand from the carried list: he is that book's, and goes back there)
        promoted = { ["elias marsh"] = "Elias Marsh" }
        local by_hand = moreOf(h.b, elias, "characters")
        promoted = {}
        TestRunner:assertTrue(ui:has("Move back to entries from other books", by_hand) and not ui:has(NOT_THE_SAME, by_hand))

        local popup = moreOf(h.b, elias, "characters")
        TestRunner:assertTrue(ui:has(NOT_THE_SAME, popup), table.concat(ui:texts(popup), " | "))
        ui:tap(NOT_THE_SAME, popup)
        TestRunner:assertEqual(ui:top().text, '"Elias Marsh" is not the same as "Captain Voss" in Vol 1?\n\n'
            .. "What Vol 1 says is taken off this entry, with the names that came with it, and goes back to the entries from other books. "
            .. "The two stay apart until you link them there.", "the one whose text it is, not the one of his name")
        ui:tap("Cancel")
        TestRunner:assertEqual(#h.pairs .. h.told(elias), "0Elias Marsh [the Captain, Captain Voss, Old Voss] Vol 1: Drowned with the ferry.")
        ui:tap(NOT_THE_SAME, moreOf(h.b, elias, "characters"))
        ui:tap("Not the same")
        TestRunner:assertEqual(h.told(elias), "Elias Marsh [the Captain]")
        TestRunner:assertEqual(h.carried(), "Captain Voss [the Captain, Old Voss] (Vol 1: Drowned with the ferry.)")
        TestRunner:assertEqual(table.concat(h.pairs[1], "/") .. " " .. table.concat(h.wanted, ","), "Captain Voss/Elias Marsh Captain Voss")
        TestRunner:assertEqual(h.said, "Remembered: they are not the same")
        TestRunner:assertEqual(h.landed, "characters/Elias Marsh", "his page again")
        TestRunner:assertTrue(not ui:has(NOT_THE_SAME, moreOf(h.b, elias, "characters")), "and the row is gone")
    end)
end)

TestRunner:test("of several books: which one is asked first; what came along with that one goes too, the rest stays", function()
    -- Vol 3's captain has Vol 1's line of him too; Vol 2's Elias is the lieutenant himself
    local elias = { name = "Elias Marsh", aliases = { "the Captain", "Captain Voss" }, description = "A lieutenant.",
        background = { line(3, "Remembered in a song."), line(1, "Drowned with the ferry."), line(2, "A cadet.") } }
    partHarness(elias, {
        ["/3"] = { type = "fiction", characters = { { name = "Captain Voss", aliases = { "the Captain" }, description = "Remembered in a song.",
            background = { line(1, "Drowned with the ferry.") } } } },
        ["/2"] = { type = "fiction", characters = { { name = "Elias Marsh", description = "A cadet." } } },
    }, function(h)
        ui:tap(NOT_THE_SAME, moreOf(h.b, elias, "characters"))
        TestRunner:assertEqual(ui:top().title, '"Elias Marsh" is not the same as:')
        TestRunner:assertEqual(table.concat(ui:texts(ui:top()), " | "), "Captain Voss (Vol 3) | Elias Marsh (Vol 1)",
            "Vol 1's X-Ray is gone: its line goes by the entry's own name, as the one of Vol 2 does")
        ui:tap("Captain Voss (Vol 3)")
        ui:tap("Not the same")
        TestRunner:assertEqual(h.told(elias), "Elias Marsh [the Captain] Vol 2: A cadet.")
        TestRunner:assertEqual(h.carried(),
            "Captain Voss [the Captain] Vol 1: Drowned with the ferry. (Vol 3: Remembered in a song.)")
    end)
end)

TestRunner:test("two of one name: the other book's is said to be somebody else, here and in every look at that book", function()
    local mishal = { name = "Mishal", aliases = { "the girl" }, description = "A princess.", background = { line(1, "Sells tea.") } }
    local vol1 = { type = "fiction", characters = { { name = "Mishal", description = "Sells tea." }, { name = "Mishal Akhtar", aliases = { "Mishal" } } } }
    partHarness(mishal, { ["/1"] = vol1 }, function(h)
        ui:tap(NOT_THE_SAME, moreOf(h.b, mishal, "characters"))
        TestRunner:assertTrue(ui:top().text:find('"Mishal" is not the same as "Mishal" in Vol 1?', 1, true) == 1, ui:top().text)
        ui:tap("Not the same")
        TestRunner:assertEqual(h.told(mishal) .. " | " .. h.carried(), "Mishal [the girl] | Mishal [] (Vol 1: Sells tea.)")
        TestRunner:assertEqual(#XrayParser.wakeDormant(h.data, { never_pairs = h.pairs }), 0, "an update leaves the two alone")
        ActionCache.parsedXrayFor = function(file) return { data = file == "/1" and vol1 or h.data } end
        local names = { "Mishal", "the girl" }
        local found = ActionCache.sameEntryFinder("/b/this.epub", names)(vol1, "characters")
        TestRunner:assertEqual(found and found.name, "Mishal Akhtar", "nor is that book's Mishal him, but one she may be is")
        found = ActionCache.sameEntryFinder("/b/this.epub", names, h.data, true)({ type = "fiction",
            characters = { { name = "Mishal", tag = "before" } } }, "characters")
        TestRunner:assertEqual(found and found.tag, "before", "an older version of this book's own X-Ray: she is she")
    end)
end)

print("")
print("  [Pictures beside their entries (B486) and picked entries (B535)]")

TestRunner:test("More…: Pictures (N)… beside Illustrate…, opening the gallery on that entry", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local saved_pics = ImageGenerator.picturesOf
    local had_ib = package.loaded["koassistant.images.image_browser"]
    local shown
    package.loaded["koassistant.images.image_browser"] = { show = function(o) shown = o end }
    ImageGenerator.picturesOf = function(book, names)
        return (book == file and names["gil rook"]) and { "x.png", "y.png" } or {}
    end
    local ok, err = pcall(withKeys, function()
        local popup = moreOf(browser(data, file), entry(data, "characters", "Gil Rook"), "characters")
        TestRunner:assertTrue(ui:has("Pictures (2)…", popup) and ui:has("Illustrate…", popup),
            table.concat(ui:texts(popup), " | "))
        ui:tap("Pictures (2)…", popup)
        TestRunner:assertTrue(shown and shown.entry, "the gallery opened on an entry")
        TestRunner:assertEqual(shown.entry.book_file, file)
        TestRunner:assertEqual(shown.entry.title, "Gil Rook")
        TestRunner:assertTrue(shown.entry.names["gil rook"] == true, "matched by its names")
        TestRunner:assertTrue(shown.entry.named("Gil Rook climbed.") and not shown.entry.named("Tamsin climbed."),
            "and by the words of an older picture (B1044)")
        popup = moreOf(browser(data, file), entry(data, "characters", "Tamsin Vael"), "characters")
        TestRunner:assertTrue(not table.concat(ui:texts(popup), "|"):find("Pictures", 1, true),
            "an entry without pictures: Illustrate… alone")
    end)
    ImageGenerator.picturesOf = saved_pics
    package.loaded["koassistant.images.image_browser"] = had_ib
    if not ok then error(err, 0) end
end)

TestRunner:test("a picture records what it shows: the picks, the passage's names, the entry drawn", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local saved_parsed, saved_run = ActionCache.parsedXrayFor, ImageGenerator._run
    local DataAccess = require("koassistant.ui.data_access")
    local saved_access = DataAccess.withAccess
    local run
    ActionCache.parsedXrayFor = function() return { data = data, entry = { used_book_text = true } } end
    DataAccess.withAccess = function(_plugin, _action, _opts, run_fn) run_fn({}) end
    ImageGenerator._run = function(st) run = st end
    local book = { file = file, title = "Mock Series 3 - The Orchard" }
    local ok, err = pcall(function()
        ImageGenerator._askAndRun("openai", "He handed her the knife by way of hello.",
            { provider = "anthropic", features = { image_gen_frame_context = false } }, plugin.settings,
            book, { picked = { "Gil Rook" }, plugin = plugin })
        TestRunner:assertEqual(run.entries[1] and run.entries[1].name, "Gil Rook", "the pick goes to the writer")
        TestRunner:assertEqual(table.concat(run.about or {}, "|"), "Gil Rook", "and is recorded with the picture")
        run = nil
        ImageGenerator._askAndRun("openai", "Gil Rook was up a ladder in the salt-apple rows.",
            { provider = "anthropic", features = { image_gen_frame_context = false, image_gen_writer = false } },
            plugin.settings, book, { plugin = plugin })
        TestRunner:assertEqual(#run.entries, 0, "the writer off: no entries sent")
        TestRunner:assertEqual(table.concat(run.about or {}, "|"), "Gil Rook",
            "but the picture still records whom the passage names")
        run = nil
        ImageGenerator._askAndRun("openai", nil,
            { provider = "anthropic", features = { image_gen_frame_context = false } }, plugin.settings,
            book, { entry = { name = "Tamsin Vael", description = "d" }, plugin = plugin })
        TestRunner:assertEqual(table.concat(run.about or {}, "|"), "Tamsin Vael", "Illustrate: the entry drawn")
    end)
    ActionCache.parsedXrayFor, ImageGenerator._run = saved_parsed, saved_run
    DataAccess.withAccess = saved_access
    if not ok then error(err, 0) end
end)

TestRunner:test("the note box: OK hands the note over, a blank one as none, Cancel nothing", function()
    local got, called = nil, 0
    local ok, err = pcall(function()
        ui.stack = {}
        ImageGenerator.askNote("from behind", function(text) got, called = text, called + 1 end)
        local note = ui:top()
        TestRunner:assertEqual(note.title, "Note for the picture")
        TestRunner:assertEqual(note.input, "from behind", "opens on the note so far")
        TestRunner:assertTrue(note.description == nil and type(note.input_hint) == "string"
            and note.input_hint:find("in the rain", 1, true) ~= nil
            and note.input_hint:find("what to include", 1, true) ~= nil,
            "the examples are the gray hint inside the box")
        TestRunner:assertTrue(note.text_height ~= nil, "a box the size of the chat's (text_height alone sizes it)")
        TestRunner:assertEqual(table.concat(ui:texts(note), " | "), "Cancel | OK")
        ui:type("at dusk", note)
        ui:tap("OK", note)
        TestRunner:assertEqual(got, "at dusk")
        ImageGenerator.askNote(nil, function(text) got, called = text, called + 1 end)
        ui:type("   ")
        ui:tap("OK")
        TestRunner:assertTrue(got == nil and called == 2, "a blank note is none")
        ImageGenerator.askNote(nil, function() called = called + 1 end)
        ui:tap("Cancel")
        TestRunner:assertEqual(called, 2, "Cancel hands nothing over")
    end)
    if not ok then error(err, 0) end
end)

TestRunner:test("the picker: picked, suggested, then by category; closing hands the list back (B537)", function()
    local saved_menu = package.loaded["ui/widget/menu"]
    local menu
    package.loaded["ui/widget/menu"] = { new = function(_cls, o)
        menu = o
        o.switchItemTable = function(self_m, title, items) self_m.title, self_m.item_table = title, items end
        return o
    end }
    local done, called = nil, 0
    local ok, err = pcall(function()
        local rows = {}
        for i = 3, 7 do rows[#rows + 1] = { name = "Name " .. i } end
        local tiers = {
            picked = { { name = "Name 2", role = "a role" } },
            suggested = { { name = "Name 1" } },
            groups = { { label = "Cast", rows = rows } },
        }
        ImageGenerator.pickEntries(tiers, { "Name 2" }, function(names) done, called = names, called + 1 end)
        local texts = {}
        for _idx, it in ipairs(menu.item_table) do texts[#texts + 1] = it.text end
        TestRunner:assertEqual(table.concat(texts, "|"),
            "\u{2611} Name 2 \u{00B7} a role|Suggested|\u{2610} Name 1|Cast|\u{2610} Name 3|\u{2610} Name 4|\u{2610} Name 5|\u{2610} Name 6|\u{2610} Name 7",
            "the picked first, then the suggested and each category under a heading; no Done row")
        local function tap(label)
            for _idx, it in ipairs(menu.item_table) do
                if it.text:find(label, 1, true) then return menu.onMenuSelect(menu, it) end
            end
            error("no row " .. label)
        end
        TestRunner:assertTrue(menu.title:find("1 of 5", 1, true) ~= nil, menu.title)
        tap("Suggested")
        TestRunner:assertTrue(menu.title:find("1 of 5", 1, true) ~= nil, "a heading does nothing")
        tap("Name 4"); tap("Name 1"); tap("Name 2")
        TestRunner:assertTrue(menu.title:find("2 of 5", 1, true) ~= nil, "Name 2 cleared: " .. menu.title)
        TestRunner:assertTrue(menu.item_table[1].text:find("Name 2", 1, true) ~= nil,
            "a cleared row keeps its place")
        tap("Name 5"); tap("Name 6"); tap("Name 7")
        TestRunner:assertTrue(menu.title:find("5 of 5", 1, true) ~= nil, menu.title)
        tap("Name 3")
        TestRunner:assertTrue(menu.title:find("5 of 5", 1, true) ~= nil, "a sixth is refused")
        TestRunner:assertEqual(called, 0, "nothing handed back while it is open")
        menu.close_callback()
        TestRunner:assertEqual(table.concat(done or {}, "|"), "Name 4|Name 1|Name 5|Name 6|Name 7",
            "closing it (the X, Back) hands the list back in the order picked")
    end)
    package.loaded["ui/widget/menu"] = saved_menu
    if not ok then error(err, 0) end
end)

print("")
print("  [Names and matching (B533)]")

-- The book's alias file and its live X-Ray "on disk", in memory: the screen's
-- writes are checked without files. The view is the disk copy with the alias
-- file merged, as the browser reads it after every commit.
local function deepcopy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = deepcopy(x) end
    return out
end
local function namesHarness()
    local data, file = KoaMock.xray("Mock Series 3")
    local disk = KoaMock.xray("Mock Series 3")
    -- Gil Rook gets an alias from the AI, on both copies
    entry(data, "characters", "Gil Rook").aliases = { "the grafter" }
    entry(disk, "characters", "Gil Rook").aliases = { "the grafter" }
    local store, replays, auto = {}, {}, {}
    local saved_get, saved_set, saved_wiki = ActionCache.getUserAliases, ActionCache.setUserAliases,
        ActionCache.getWikiEntry
    local saved_auto, saved_counts = ActionCache.autoCaps, ActionCache.capsCounts
    ActionCache.getUserAliases = function() return deepcopy(store) end
    ActionCache.setUserAliases = function(_file, t) store = deepcopy(t) return true end
    ActionCache.getWikiEntry = function() return nil end
    -- the book's usage, as the name index would report it (B533 S3), and the
    -- rule's counts for one name (nil = not indexed yet)
    local counts
    ActionCache.autoCaps = function() return auto, "" end
    ActionCache.capsCounts = function() if counts then return counts[1], counts[2] end return nil end
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local saved_replay = WriteBack.replayIntoRungs
    WriteBack.replayIntoRungs = function(_file, fn) replays[#replays + 1] = fn return 0 end
    local b = browser(data, file)
    local function view()
        local v = XrayParser.parse(XrayParser.serialize(disk))
        local overlay = deepcopy(store)
        if next(auto) then overlay[XrayParser.AUTO_CAPS_KEY] = auto end
        XrayParser.mergeUserAliases(v, overlay)
        return v
    end
    b.showItemDetail = function() end
    b._rebuildToDetail = function() end
    b._dismissDetail = function() end
    b._commitDormantOp = function(self, apply_fn)
        if not apply_fn(disk) then return false end
        self.xray_data = view()
        return true
    end
    b.reloadLiveMain = function(self)
        self.xray_data = view()
        return true
    end
    local h = { b = b, disk = disk, replays = replays, view = view }
    function h.store() return store end
    function h.setAuto(t) auto = t end
    function h.setCounts(p, l) counts = p and { p, l } or nil end
    function h.restore()
        ActionCache.getUserAliases, ActionCache.setUserAliases = saved_get, saved_set
        ActionCache.getWikiEntry = saved_wiki
        ActionCache.autoCaps, ActionCache.capsCounts = saved_auto, saved_counts
        WriteBack.replayIntoRungs = saved_replay
    end
    return h
end
local function rowsOf(w)
    return table.concat(ui:texts(w), " | ")
end
-- a name's choices (the one in force marked ●, the others ○)
local NOT_MATCHED = "Not matched (no underline, count or lookup)"

TestRunner:test("every name with what it is and whether it is matched", function()
    local h = namesHarness()
    local ok, err = pcall(function()
        ui.stack = {}
        h.b:editSearchTerms(entry(h.b.xray_data, "characters", "Gil Rook"), "characters", "Gil Rook")
        local names = ui:top()
        TestRunner:assertEqual(names.title, "Names of \"Gil Rook\"")
        TestRunner:assertTrue(ui:has("Gil Rook · main name · any case (automatic)", names), rowsOf(names))
        TestRunner:assertTrue(ui:has("the grafter · from the AI · matched", names),
            "a name with no capital is just matched: " .. rowsOf(names))
        TestRunner:assertTrue(ui:has("Add a name…", names) and ui:has("Close", names), rowsOf(names))
        TestRunner:assertTrue(not ui:has("Reset to the AI's names", names), "nothing differs yet")
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("the main name stops matching: no form, no direct hit, still the entry's name", function()
    local h = namesHarness()
    local ok, err = pcall(function()
        local gil = entry(h.b.xray_data, "characters", "Gil Rook")
        ui.stack = {}
        h.b:editSearchTerms(gil, "characters", "Gil Rook")
        ui:tap("Gil Rook · main name · any case (automatic)")
        TestRunner:assertTrue(ui:has("Rename…") and ui:has("● Automatic (now any case)")
            and ui:has("○ " .. NOT_MATCHED), rowsOf())
        TestRunner:assertTrue(not ui:has("Delete"), "the AI's name is never deleted")
        ui:tap("○ " .. NOT_MATCHED)
        TestRunner:assertEqual(h.store()["Gil Rook"].ignore[1], "Gil Rook", "written to the alias file")
        TestRunner:assertTrue(ui:has("● " .. NOT_MATCHED) and ui:has("○ Automatic (now any case)"),
            "the choice stays open, the mark moved: " .. rowsOf())
        ui:tap("Back")
        TestRunner:assertTrue(ui:has("Gil Rook · main name · not matched"), rowsOf())
        TestRunner:assertTrue(ui:has("Reset to the AI's names"), rowsOf())
        -- a fresh read of the book, as every surface does
        local fresh = XrayParser.parse(XrayParser.serialize(h.disk))
        XrayParser.mergeUserAliases(fresh, h.store())
        local item = entry(fresh, "characters", "Gil Rook")
        local set = XrayParser.matchTermSet(item)
        TestRunner:assertEqual(table.concat(set.all, ","), "the grafter", "only the alias is matched")
        TestRunner:assertEqual(#XrayParser.searchAll(fresh, "Gil Rook", { exact = true }), 0, "no direct hit")
        TestRunner:assertEqual(#XrayParser.searchAll(fresh, "Gil Rook"), 1, "a typed search still lists it")
        local terms = XrayParser.collectSearchTerms(item)
        TestRunner:assertEqual(#terms, 1, "the search hand-over leaves it out")
        local handles = {}
        XrayParser.foldExactHandles(fresh, handles)
        TestRunner:assertTrue(not XrayParser.matchExactHandle(handles, "gil rook"), "the selection intercept too")
        -- and back
        ui:tap("Gil Rook · main name · not matched")
        ui:tap("○ Automatic (now any case)")
        ui:tap("Back")
        TestRunner:assertTrue(ui:has("Gil Rook · main name · any case (automatic)"), rowsOf())
        TestRunner:assertEqual(#(h.store()["Gil Rook"] or { ignore = {} }).ignore, 0, "out of the alias file")
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("a rename keeps the AI's name matched, asks nothing, and Reset undoes it all", function()
    local h = namesHarness()
    local ok, err = pcall(function()
        ui.stack = {}
        h.b:editSearchTerms(entry(h.b.xray_data, "characters", "Gil Rook"), "characters", "Gil Rook")
        ui:tap("Gil Rook · main name · any case (automatic)")
        ui:tap("Rename…")
        ui:type("Gil Rookwood")
        ui:tap("Rename")
        local names = ui:top()
        TestRunner:assertEqual(names.title, "Names of \"Gil Rookwood\"", "the screen of the renamed entry, no question")
        TestRunner:assertTrue(ui:has("Gil Rook · the AI's name · any case (automatic)", names), rowsOf(names))
        local rec = h.store()["Gil Rookwood"]
        TestRunner:assertEqual(rec.ai_name, "Gil Rook", "the record holds the AI's name")
        TestRunner:assertEqual(rec.typed[1], "Gil Rookwood", "and the typed one")
        TestRunner:assertEqual(#h.replays, 1, "the built checkpoints take the rename")
        -- the AI's alias as the main name: the typed name becomes a name of the reader's
        ui:tap("the grafter · from the AI · matched", names)
        ui:tap("Make it the main name")
        names = ui:top()
        TestRunner:assertEqual(names.title, "Names of \"the grafter\"")
        TestRunner:assertTrue(ui:has("Gil Rookwood · your name · any case (automatic)", names), rowsOf(names))
        TestRunner:assertEqual(h.store()["the grafter"].ai_name, "Gil Rook", "the AI's name kept through renames")
        TestRunner:assertEqual(#h.store()["the grafter"].typed, 1, "the AI's alias is not a typed name")
        -- the reader's own name deletes
        ui:tap("Gil Rookwood · your name · any case (automatic)", names)
        ui:tap("Delete")
        local grafter = entry(h.disk, "characters", "the grafter")
        for _idx, a in ipairs(grafter.aliases or {}) do
            TestRunner:assertTrue(a ~= "Gil Rookwood", "out of the X-Ray's aliases")
        end
        TestRunner:assertTrue(h.store()["the grafter"].typed == nil or #h.store()["the grafter"].typed == 0,
            "out of the record")
        -- Reset: the AI's name and aliases back, the record gone
        ui:tap("Reset to the AI's names")
        ui:tap("Reset")
        local gil = entry(h.disk, "characters", "Gil Rook")
        TestRunner:assertEqual(table.concat(gil.aliases or {}, ","), "the grafter", "the AI's aliases as they were")
        TestRunner:assertTrue(h.store()["Gil Rook"] == nil and h.store()["the grafter"] == nil, "the record cleared")
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("an upcoming entity's names and matching from its full entry (#120): the same rows, choices and record", function()
    local h = namesHarness()
    local ok, err = pcall(function()
        local CAPS = "Capitals only (\"Lady\", not \"lady\")"
        local hit = { source = "ahead", ahead_progress = 0.5, query = "lady", name = "Lady", category_key = "characters",
            item = { name = "Lady", description = "A direwolf.", aliases = { "the she-wolf" } } }
        ui.stack = {}
        XrayBrowser.showUpcomingNames(hit, "/mock/book.epub")
        TestRunner:assertEqual(ui:top().title, "Names of \"Lady\" (from the next checkpoint)")
        TestRunner:assertTrue(ui:has("Lady · main name · any case (automatic)") and ui:has("the she-wolf · from the AI · matched"),
            rowsOf())
        TestRunner:assertTrue(not ui:has("Add a name…") and not ui:has("Reset to the AI's names"), "nothing that edits the X-Ray: " .. rowsOf())
        ui:tap("Lady · main name · any case (automatic)")
        TestRunner:assertTrue(ui:has("● Automatic (now any case)") and ui:has("○ " .. CAPS) and ui:has("○ " .. NOT_MATCHED), rowsOf())
        TestRunner:assertTrue(not ui:has("Rename…") and not ui:has("Delete"), "no rename or delete on an upcoming entity: " .. rowsOf())
        ui:tap("○ " .. CAPS)
        TestRunner:assertEqual(h.store()["Lady"].case["lady"], "capitals", "written to the alias file, by the entry's name")
        TestRunner:assertTrue(hit.item._caps and hit.item._caps["lady"] == true, "the entry in hand follows")
        TestRunner:assertTrue(ui:has("● " .. CAPS) and ui:has("○ Automatic (now any case)"), "the list stays open, the mark moved: " .. rowsOf())
        ui:tap("○ " .. NOT_MATCHED)
        TestRunner:assertEqual(h.store()["Lady"].ignore[1], "Lady", "not matched")
        TestRunner:assertTrue(hit.item._name_off == true)
        ui:tap("Back")
        TestRunner:assertTrue(ui:has("Lady · main name · not matched"), rowsOf())
        ui:tap("Close")
        TestRunner:assertEqual(ui:top(), nil, "closed")
    end)
    h.restore()
    if not ok then error(err, 0) end
end)
TestRunner:test("the reveal box's Matching… holds the tapped name alone, under its own words; the full entry's every name (B590)", function()
    local h = namesHarness()
    local ok, err = pcall(function()
        -- the spoiler-surfaces sweep's reproduction: a nickname tapped before
        -- Reveal; the list was titled with the entry's name and listed every alias
        local hit = { source = "ahead", ahead_progress = 0.5, query = "the Ferryman", name = "Osric Dunmere",
            category_key = "characters",
            item = { name = "Osric Dunmere", description = "A ferryman of the marsh. Secretly the lost heir.",
                aliases = { "the Ferryman", "the Lost Heir" } } }
        local function nothingOfTheEntry(where)
            local all = tostring(ui:top().title) .. "|" .. rowsOf()
            TestRunner:assertTrue(not all:find("Osric", 1, true) and not all:find("Dunmere", 1, true)
                and not all:find("Lost Heir", 1, true) and not all:find("from the AI", 1, true)
                and not all:find("main name", 1, true), where .. ": " .. all)
        end
        ui.stack = {}
        XrayBrowser.showUpcomingNames(hit, "/mock/book.epub", { tapped = true })
        TestRunner:assertEqual(ui:top().title, "Matching of \"the Ferryman\" (from the next checkpoint)")
        TestRunner:assertEqual(rowsOf(), "the Ferryman · any case (automatic) | Close", "the tapped name alone, not what it is")
        nothingOfTheEntry("the list")
        ui:tap("the Ferryman · any case (automatic)")
        TestRunner:assertEqual((tostring(ui:top().title):match("^[^\n]+")), "the Ferryman", "the choices under the tapped word alone")
        TestRunner:assertTrue(ui:has("○ " .. NOT_MATCHED) and ui:has("● Automatic (now any case)"), rowsOf())
        nothingOfTheEntry("the choices")
        ui:tap("○ " .. NOT_MATCHED)
        TestRunner:assertEqual(h.store()["Osric Dunmere"].ignore[1], "the Ferryman", "saved by the entry's name, as the full list saves")
        TestRunner:assertTrue(ui:has("● " .. NOT_MATCHED), "the list stays open, the mark moved: " .. rowsOf())
        ui:tap("Back")
        TestRunner:assertEqual(rowsOf(), "the Ferryman · not matched | Close")
        nothingOfTheEntry("the list after the pick")
        ui:tap("Close")
        TestRunner:assertEqual(ui:top(), nil, "closed")
        -- after Reveal, the full entry's Matching…: every name, the pick kept
        ui.stack = {}
        XrayBrowser.showUpcomingNames(hit, "/mock/book.epub")
        TestRunner:assertEqual(ui:top().title, "Names of \"Osric Dunmere\" (from the next checkpoint)")
        TestRunner:assertTrue(ui:has("Osric Dunmere · main name · any case (automatic)")
            and ui:has("the Lost Heir · from the AI · any case (automatic)")
            and ui:has("the Ferryman · from the AI · not matched"), rowsOf())
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("the box's wiring in main.lua: the box's Matching… passes the tapped name, the full entry's does not (B590)", function()
    local here = debug.getinfo(1, "S").source:match("@?(.*)")
    local root = here:gsub("/?tests/unit/[^/]+$", "")
    if root == "" then root = "." end
    local f = assert(io.open(root .. "/main.lua", "r"))
    local src = f:read("*all")
    f:close()
    local at = assert(src:find('ok_text = _("Reveal")', 1, true), "the ahead confirm")
    local block = src:sub(math.max(1, at - 1800), at + 400)
    TestRunner:assertTrue(block:find("showUpcomingNames(h, file, tapped and { tapped = true } or nil)", 1, true) ~= nil,
        "one opener, the tapped flag decides")
    TestRunner:assertTrue(block:find('other_buttons = {{{ text = _("Matching…"), callback = function() matching(true) end }}}', 1, true) ~= nil,
        "the box passes the tapped name")
    TestRunner:assertTrue(block:find('buttons = {{{ text = _("Matching…"), callback = function() matching(false) end }}}', 1, true) ~= nil,
        "the full entry lists every name")
end)

TestRunner:test("capitals: automatic, capitals only, any case; one choice marked, the row says which, Reset clears it (S2, S3)", function()
    local h = namesHarness()
    local ok, err = pcall(function()
        local CAPS = "Capitals only (\"the Drowned\", not \"the drowned\")"
        local ANY = "Any case (\"the Drowned\" and \"the drowned\")"
        ui.stack = {}
        h.b:editSearchTerms(entry(h.b.xray_data, "characters", "The Drowned"), "characters", "The Drowned")
        ui:tap("The Drowned · main name · any case (automatic)")
        TestRunner:assertTrue(ui:has("● Automatic (now any case)") and ui:has("○ " .. CAPS) and ui:has("○ " .. ANY)
            and ui:has("○ " .. NOT_MATCHED), "every choice, automatic marked: " .. rowsOf())
        TestRunner:assertTrue(ui:top().title:find("Automatic decides from how the book writes the name, once the book's names are indexed.", 1, true) ~= nil,
            "the title says what automatic is, and that the index has no counts yet: " .. tostring(ui:top().title))
        -- the index has the book: the rule's own counts (#120)
        h.setCounts(3, 1)
        ui:tap("Back")
        ui:tap("The Drowned · main name · any case (automatic)")
        TestRunner:assertTrue(ui:top().title:find("Automatic decides from how the book writes the name: its capitals in 3 of 4 counted mentions.", 1, true) ~= nil,
            "the counts: " .. tostring(ui:top().title))
        h.setCounts(nil)
        ui:tap("○ " .. CAPS)
        TestRunner:assertEqual(h.store()["The Drowned"].case["the drowned"], "capitals", "written to the alias file")
        TestRunner:assertTrue(ui:has("● " .. CAPS) and ui:has("○ Automatic (now any case)"),
            "the choice stays open, the mark moved: " .. rowsOf())
        ui:tap("Back")
        TestRunner:assertTrue(ui:has("The Drowned · main name · capitals only"), rowsOf())
        TestRunner:assertTrue(ui:has("Reset to the AI's names"), rowsOf())
        -- a fresh read of the book, as every surface does: the matcher asks the capitals
        local fresh = XrayParser.parse(XrayParser.serialize(h.disk))
        XrayParser.mergeUserAliases(fresh, h.store())
        TestRunner:assertEqual(XrayParser.matchTermSet(entry(fresh, "characters", "The Drowned")).caps["the drowned"], 2)
        -- any case, picked: the record says so, the row too
        ui:tap("The Drowned · main name · capitals only")
        ui:tap("○ " .. ANY)
        TestRunner:assertEqual(h.store()["The Drowned"].case["the drowned"], "any", "kept as the reader's pick")
        ui:tap("Back")
        TestRunner:assertTrue(ui:has("The Drowned · main name · any case"), rowsOf())
        -- the book writes it both ways: the rule sets capitals only, unless picked otherwise
        h.setAuto({ ["the drowned"] = true })
        fresh = h.view()
        TestRunner:assertTrue(XrayParser.matchTermSet(entry(fresh, "characters", "The Drowned")).caps == nil,
            "Any case keeps the automatic rule off the name")
        ui:tap("The Drowned · main name · any case")
        TestRunner:assertTrue(ui:has("● " .. ANY) and ui:has("○ Automatic (now capitals only)"),
            "automatic says what it would do: " .. rowsOf())
        ui:tap("○ Automatic (now capitals only)")
        TestRunner:assertEqual(h.store()["The Drowned"].case, nil, "out of the alias file: automatic again")
        TestRunner:assertTrue(ui:has("● Automatic (now capitals only)"), rowsOf())
        ui:tap("Back")
        TestRunner:assertTrue(ui:has("The Drowned · main name · capitals only (automatic)"), rowsOf())
        fresh = h.view()
        TestRunner:assertEqual(XrayParser.matchTermSet(entry(fresh, "characters", "The Drowned")).caps["the drowned"], 2,
            "the automatic choice reaches the matcher")
        -- not matched, then a capitals choice: matched again with that choice, in one tap
        ui:tap("The Drowned · main name · capitals only (automatic)")
        ui:tap("○ " .. NOT_MATCHED)
        TestRunner:assertEqual(h.store()["The Drowned"].ignore[1], "The Drowned", "not matched")
        ui:tap("○ " .. ANY)
        TestRunner:assertEqual(#h.store()["The Drowned"].ignore, 0, "matched again")
        TestRunner:assertEqual(h.store()["The Drowned"].case["the drowned"], "any", "with the choice")
        ui:tap("Back")
        TestRunner:assertTrue(ui:has("The Drowned · main name · any case"), rowsOf())
        -- Reset clears the pick with the rest: automatic again
        ui:tap("Reset to the AI's names")
        ui:tap("Reset")
        TestRunner:assertEqual(h.store()["The Drowned"], nil, "the record cleared")
        TestRunner:assertTrue(ui:has("The Drowned · main name · capitals only (automatic)")
            and not ui:has("Reset to the AI's names"), rowsOf())
        h.setAuto({})
        -- a one-word term names itself; a name with no capital is matched or not, nothing else
        ui.stack = {}
        h.b:editSearchTerms(entry(h.b.xray_data, "lexicon", "Warden"), "lexicon", "Warden")
        ui:tap("Warden · main name · any case (automatic)")
        TestRunner:assertTrue(ui:has("○ Capitals only (\"Warden\", not \"warden\")"), rowsOf())
        ui.stack = {}
        h.b:editSearchTerms(entry(h.b.xray_data, "characters", "Gil Rook"), "characters", "Gil Rook")
        ui:tap("the grafter · from the AI · matched")
        TestRunner:assertTrue(ui:has("● Matched") and ui:has("○ " .. NOT_MATCHED), rowsOf())
        for _idx, t in ipairs(ui:texts()) do
            TestRunner:assertTrue(not t:find("apitals", 1, true) and not t:find("case", 1, true),
                "no capital to require: " .. rowsOf())
        end
        TestRunner:assertTrue(not ui:top().title:find("Automatic", 1, true), "nor a word about it in the title")
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("two entries of one name (B1004): the reader's rename and Reset mean the one they stand on", function()
    local XrayEntry = require("koassistant.xray.xray_entry")
    local h = namesHarness()
    local ok, err = pcall(function()
        -- A second Gil Rook, his son, in an X-Ray that gives its entries numbers
        for _idx, data in ipairs({ h.disk, h.b.xray_data }) do
            table.insert(data.characters, { name = "Gil Rook", identity = "The grafter's son.",
                description = "He keeps the bees.", aliases = { "young Rook" } })
            XrayEntry.begin(data, 40)
        end
        h.b.xray_data = h.view()
        local store = { ["Gil Rook"] = { add = { "Rooky" }, ignore = {} } }
        ActionCache.setUserAliases(nil, store)
        local function byId(data, id)
            for _idx, it in ipairs(data.characters) do
                if XrayEntry.idOf(it) == id then return it end
            end
        end
        local n = #h.disk.characters
        local father, son = byId(h.disk, 1), byId(h.disk, XrayEntry.idOf(h.disk.characters[n]))
        for _idx, it in ipairs(h.disk.characters) do
            if it.name == "Gil Rook" and it ~= son then father = it end
        end
        local son_id, father_id = XrayEntry.idOf(son), XrayEntry.idOf(father)
        local shown = {}
        h.b._rebuildToDetail = function(_self, _cat, name, id) shown[#shown + 1] = { name, id } end

        ui.stack = {}
        h.b:editSearchTerms(byId(h.b.xray_data, son_id), "characters", "Gil Rook")
        ui:tap("Gil Rook · main name · any case (automatic)")
        ui:tap("Rename…")
        ui:type("Gil Rook the younger")
        ui:tap("Rename")
        TestRunner:assertEqual(byId(h.disk, son_id).name, "Gil Rook the younger", "the son has the new name")
        TestRunner:assertEqual(byId(h.disk, father_id).name, "Gil Rook", "the father keeps his")
        TestRunner:assertEqual(table.concat(byId(h.disk, father_id).aliases, ","), "the grafter")
        TestRunner:assertEqual(ui:top().title, "Names of \"Gil Rook the younger\"")
        TestRunner:assertTrue(ui:has("young Rook · from the AI · any case (automatic)"), rowsOf())
        TestRunner:assertEqual(shown[1][2], son_id, "the page of the one that was renamed")
        TestRunner:assertEqual(h.store()["Gil Rook"].add[1], "Rooky", "the father keeps what the reader added")
        TestRunner:assertEqual(h.store()["Gil Rook the younger"].ai_name, "Gil Rook")
        TestRunner:assertEqual(h.store()["Gil Rook the younger"].ai_shared, true, "a name the AI gave another one too")
        TestRunner:assertEqual(h.store()["Gil Rook"].ai_shared, nil)
        -- the built checkpoints: the son there, never the father
        local rung = XrayParser.parse(XrayParser.serialize(h.disk))
        byId(rung, son_id).name = "Gil Rook"
        TestRunner:assertEqual(h.replays[1](rung), true)
        TestRunner:assertEqual(byId(rung, son_id).name, "Gil Rook the younger")
        TestRunner:assertEqual(byId(rung, father_id).name, "Gil Rook")
        local before = XrayParser.parse(XrayParser.serialize(h.disk))
        table.remove(before.characters, n)
        TestRunner:assertTrue(not h.replays[1](before), "a checkpoint from before the son is left alone")

        ui:tap("Reset to the AI's names")
        ui:tap("Reset")
        TestRunner:assertEqual(byId(h.disk, son_id).name, "Gil Rook", "the AI's name again")
        TestRunner:assertEqual(table.concat(byId(h.disk, son_id).aliases, ","), "young Rook",
            "and the names it had: the typed one is gone")
        TestRunner:assertEqual(byId(h.disk, father_id).name, "Gil Rook")
        TestRunner:assertEqual(h.store()["Gil Rook"].add[1], "Rooky", "the father's record is his")
        TestRunner:assertEqual(h.store()["Gil Rook the younger"], nil, "the son's is cleared")
        TestRunner:assertEqual(shown[#shown][2], son_id)
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

-- The orchard's X-Ray with a second Gil Rook in it, his son: { father, son }
-- are their numbers
local function withSon(data)
    local XrayEntry = require("koassistant.xray.xray_entry")
    entry(data, "characters", "Gil Rook").aliases = { "the grafter" }
    XrayEntry.begin(data, 20)
    local X = XrayEntry.open(data)
    local E = XrayEntry.add(X, "characters", { name = "Gil Rook", identity = "The grafter's son.",
        description = "He keeps the bees.", aliases = { "young Rook" } }, 40)
    local ids = { father = XrayEntry.idOf(entry(data, "characters", "Gil Rook")), son = E.id }
    XrayEntry.close(X)
    return data, ids
end
local function numbered(data, id)
    for _idx, it in ipairs(data.characters) do
        if require("koassistant.xray.xray_entry").idOf(it) == id then return it end
    end
end

TestRunner:test("two entries of one name (B1004): a name the reader adds is that one's alone", function()
    local h = namesHarness()
    local ok, err = pcall(function()
        local _d, ids = withSon(h.disk)
        h.b.xray_data = h.view()
        local function namesOf(id)
            ui.stack = {}
            h.b:editSearchTerms(numbered(h.b.xray_data, id), "characters", "Gil Rook")
            return rowsOf()
        end
        namesOf(ids.son)
        ui:tap("Add a name…")
        ui:type("the bee man")
        ui:tap("Add")
        TestRunner:assertEqual(rowsOf(), "Gil Rook · main name · any case (automatic) | young Rook · from the AI · any case (automatic)"
            .. " | the bee man · your name · matched | Add a name… | Reset to the AI's names | Close")
        TestRunner:assertEqual(table.concat(numbered(h.disk, ids.son).aliases, "|"), "young Rook|the bee man",
            "written into his own entry")
        TestRunner:assertEqual(table.concat(numbered(h.disk, ids.father).aliases, "|"), "the grafter")
        TestRunner:assertTrue(not namesOf(ids.father):find("the bee man", 1, true), "his father is not called that: " .. rowsOf())
        -- the checkpoints: the one that knows the son takes it, one from before him is left alone
        TestRunner:assertEqual(#h.replays, 1)
        local rung = withSon(KoaMock.xray("Mock Series 3"))
        TestRunner:assertEqual(h.replays[1](rung), true)
        TestRunner:assertEqual(table.concat(numbered(rung, ids.son).aliases, "|"), "young Rook|the bee man")
        TestRunner:assertEqual(table.concat(numbered(rung, ids.father).aliases, "|"), "the grafter")
        for i, it in ipairs(rung.characters) do
            if it == numbered(rung, ids.son) then table.remove(rung.characters, i) break end
        end
        TestRunner:assertTrue(not h.replays[1](rung), "no such entry there")
        -- Reset on the father's page: nothing of his was typed, and that is no error
        namesOf(ids.father)
        ui:tap("Reset to the AI's names")
        ui:tap("Reset")
        TestRunner:assertEqual(ui:top().title, "Names of \"Gil Rook\"", "the names screen again, no notice of a failure")
        TestRunner:assertEqual(table.concat(numbered(h.disk, ids.son).aliases, "|"), "young Rook|the bee man", "the son keeps his")
        -- a name added again is the reader's to delete
        namesOf(ids.son)
        ui:tap("Add a name…")
        ui:type("the honey boy")
        ui:tap("Add")
        ui:tap("the honey boy · your name · matched")
        ui:tap("Delete")
        TestRunner:assertEqual(table.concat(numbered(h.disk, ids.son).aliases, "|"), "young Rook|the bee man")
        TestRunner:assertTrue(not ui:has("the honey boy · your name · matched"), rowsOf())
        -- the father renamed: the son's typed names are none of his
        namesOf(ids.son)
        ui:tap("Add a name…")
        ui:type("Beekeeper Rook")
        ui:tap("Add")
        namesOf(ids.father)
        ui:tap("Gil Rook · main name · any case (automatic)")
        ui:tap("Rename…")
        ui:type("Old Gil")
        ui:tap("Rename")
        TestRunner:assertEqual(table.concat(h.store()["Old Gil"].typed, "|"), "Old Gil")
        TestRunner:assertEqual(numbered(h.disk, ids.father).name, "Old Gil")
        TestRunner:assertTrue(table.concat(numbered(h.disk, ids.son).aliases, "|"):find("Beekeeper Rook", 1, true) ~= nil)
        -- one bearer of the name again: a name is kept beside the X-Ray, as ever
        namesOf(ids.son)
        ui:tap("Add a name…")
        ui:type("Hive Rook")
        ui:tap("Add")
        TestRunner:assertTrue(ui:has("Hive Rook · added by you · any case (automatic)"), rowsOf())
        TestRunner:assertTrue(not table.concat(numbered(h.disk, ids.son).aliases, "|"):find("Hive Rook", 1, true))
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

-- An update called "the grafter" Gil Rook: his old name is an alias now, and
-- what the reader had set about him is kept under it (B579)
local function renamedHarness(records)
    local h = namesHarness()
    ActionCache.setUserAliases(nil, records)
    h.b:reloadLiveMain()
    function h.names()
        ui.stack = {}
        h.b:editSearchTerms(entry(h.b.xray_data, "characters", "Gil Rook"), "characters", "Gil Rook")
    end
    return h
end

TestRunner:test("an entry an update named anew: its names as the reader set them, and every change goes there (B579)", function()
    local h = renamedHarness({ ["the grafter"] = { add = { "Rook's man" }, ignore = { "the grafter" },
        case = { ["gil rook"] = "capitals" } } })
    local ok, err = pcall(function()
        h.names()
        TestRunner:assertEqual(rowsOf(), "Gil Rook · main name · capitals only | Rook's man · added by you · matched"
            .. " | the grafter · from the AI · not matched | Add a name… | Reset to the AI's names | Close")
        ui:tap("Rook's man · added by you · matched")
        ui:tap("Delete")
        ui:tap("Add a name…")
        ui:type("Old Rook")
        ui:tap("Add")
        ui:tap("Gil Rook · main name · capitals only")
        ui:tap("○ " .. NOT_MATCHED)
        ui:tap("Back")
        TestRunner:assertEqual(rowsOf(), "Gil Rook · main name · not matched | Old Rook · added by you · any case (automatic)"
            .. " | the grafter · from the AI · not matched | Add a name… | Reset to the AI's names | Close")
        local rec = h.store()["the grafter"]
        TestRunner:assertEqual(h.store()["Gil Rook"], nil, "one record, where it was")
        TestRunner:assertEqual(table.concat(rec.add, "|") .. "/" .. table.concat(rec.ignore, "|"),
            "Old Rook/the grafter|Gil Rook")
        -- the reader's own name for him: everything comes along, and the AI's name is the one it uses now
        ui:tap("Gil Rook · main name · not matched")
        ui:tap("Rename…")
        ui:type("Uncle Gil")
        ui:tap("Rename")
        TestRunner:assertEqual(ui:top().title, "Names of \"Uncle Gil\"")
        TestRunner:assertTrue(ui:has("Gil Rook · the AI's name · not matched") and ui:has("Old Rook · added by you · any case (automatic)"),
            rowsOf())
        rec = h.store()["Uncle Gil"]
        TestRunner:assertTrue(h.store()["the grafter"] == nil and rec ~= nil, "under the name he has now")
        TestRunner:assertEqual(rec.ai_name, "Gil Rook")
        TestRunner:assertEqual(table.concat(rec.typed, "|"), "Uncle Gil")
        ui:tap("Reset to the AI's names")
        ui:tap("Reset")
        TestRunner:assertEqual(next(h.store()), nil, "nothing left of it")
        TestRunner:assertEqual(table.concat(entry(h.b.xray_data, "characters", "Gil Rook").aliases, "|"), "the grafter")
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("an entry with a record under each name it had: a change holds in both, Reset clears both (B579)", function()
    local h = renamedHarness({
        ["the grafter"] = { add = { "Rook's man" }, ignore = { "the grafter" } },
        ["Gil Rook"] = { add = { "Gilly", "Rook's man" }, ignore = {}, case = { ["gil rook"] = "capitals" } },
    })
    local ok, err = pcall(function()
        h.names()
        TestRunner:assertTrue(ui:has("Rook's man · added by you · matched") and ui:has("the grafter · from the AI · not matched")
            and ui:has("Gil Rook · main name · capitals only"), rowsOf())
        ui:tap("Rook's man · added by you · matched")
        ui:tap("Delete")
        ui:tap("the grafter · from the AI · not matched")
        ui:tap("○ Matched")
        ui:tap("Back")
        TestRunner:assertTrue(not ui:has("Rook's man · added by you · matched") and ui:has("the grafter · from the AI · matched"),
            "neither comes back from the other record: " .. rowsOf())
        h.b:reloadLiveMain()
        h.names()
        TestRunner:assertTrue(not ui:has("Rook's man · added by you · matched") and ui:has("the grafter · from the AI · matched"),
            "nor at the next opening: " .. rowsOf())
        ui:tap("Reset to the AI's names")
        ui:tap("Reset")
        TestRunner:assertEqual(next(h.store()), nil)
        TestRunner:assertEqual(rowsOf(), "Gil Rook · main name · any case (automatic) | the grafter · from the AI · matched"
            .. " | Add a name… | Close")
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("an upcoming entry the next checkpoint names anew: its choices are the ones set before (B579)", function()
    local h = renamedHarness({ ["the grafter"] = { add = {}, ignore = { "the grafter" } } })
    local ok, err = pcall(function()
        -- (the entry as the look ahead hands it over: of a view, like every hit)
        local hit = { source = "ahead", ahead_progress = 0.5, query = "gil rook", name = "Gil Rook",
            category_key = "characters", item = entry(h.view(), "characters", "Gil Rook") }
        ui.stack = {}
        XrayBrowser.showUpcomingNames(hit, "/mock/book.epub")
        TestRunner:assertEqual(rowsOf(), "Gil Rook · main name · any case (automatic) | the grafter · from the AI · not matched | Close")
        ui:tap("Gil Rook · main name · any case (automatic)")
        ui:tap("○ " .. NOT_MATCHED)
        ui:tap("Back")
        TestRunner:assertTrue(ui:has("Gil Rook · main name · not matched"), rowsOf())
        TestRunner:assertEqual(h.store()["Gil Rook"], nil)
        TestRunner:assertEqual(table.concat(h.store()["the grafter"].ignore, "|"), "the grafter|Gil Rook")
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("a name not matched that the X-Ray lists no more: matched again, it is the reader's own (B579)", function()
    local h = renamedHarness({ ["Gil Rook"] = { add = {}, ignore = { "the ladder man" } } })
    local ok, err = pcall(function()
        h.names()
        ui:tap("the ladder man · from the AI · not matched")
        ui:tap("○ Matched")
        TestRunner:assertEqual(rowsOf(), "Make it the main name | Delete | Back", "its choices stay open")
        h.b:reloadLiveMain()
        h.names()
        TestRunner:assertTrue(ui:has("the ladder man · added by you · matched"), "matched at the next opening too: " .. rowsOf())
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("a rebuild that names the entry as the AI did gets the reader's name back", function()
    local rebuilt = KoaMock.xray("Mock Series 3")
    local records = { ["Gil Rookwood"] = { ai_name = "Gil Rook", typed = { "Gil Rookwood", "Rook the Younger" } } }
    TestRunner:assertEqual(XrayParser.keepRenames(rebuilt, records), 1)
    local gil = entry(rebuilt, "characters", "Gil Rookwood")
    TestRunner:assertEqual(gil.aliases[1], "Gil Rook", "the AI's name as the first alias")
    TestRunner:assertTrue(table.concat(gil.aliases, ","):find("Rook the Younger", 1, true) ~= nil,
        "the reader's other typed names as aliases")
    TestRunner:assertEqual(XrayParser.keepRenames(rebuilt, records), 0, "an update that carried it: nothing to do")
end)

print("")
print("  [Merge with another entry]")

-- The duplicate flow seeded from an entry, on an in-memory disk copy; the
-- entry page is a shown widget, so the test sees whether it stays
local UIManager = require("ui/uimanager")
local function mergeHarness()
    local data, file = KoaMock.xray("Mock Series 3")
    local h = { disk = KoaMock.xray("Mock Series 3"), writes = 0 }
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local saved_cache, saved_get, saved_set = ActionCache.getXrayCache, ActionCache.getUserAliases,
        ActionCache.setUserAliases
    local saved_ladder, saved_never, saved_commit = ActionCache.getXrayLadder, ActionCache.addNeverMergePair,
        WriteBack.commitXray
    ActionCache.getXrayCache = function()
        return { result = XrayParser.serialize(h.disk), progress_decimal = 0.5 }
    end
    ActionCache.getUserAliases = function() return {} end
    ActionCache.setUserAliases = function() return true end
    ActionCache.getXrayLadder = function() return {} end
    ActionCache.addNeverMergePair = function() h.never = true end
    WriteBack.commitXray = function(_file, json_text)
        h.disk = XrayParser.parse(json_text)
        h.writes = h.writes + 1
        return true
    end
    local b = browser(data, file)
    b.reloadLiveMain = function(self)
        self.xray_data = XrayParser.parse(XrayParser.serialize(h.disk))
        return true
    end
    b._rebuildToDetail = function(_self, cat, name) h.rebuilt = cat .. "/" .. name end
    -- the entry page: closes like the window it is
    h.page = { onClose = function(w) UIManager:close(w) end }
    h.b = b
    function h.open(item)
        ui.stack = {}
        UIManager:show(h.page)
        b._detail_viewer = h.page
        b:_showEntityManagePopup(item or entry(b.xray_data, "characters", "Gil Rook"), "characters",
            "Gil Rook", nil, nil, h.page, true, {})
        ui:tap("Merge with another entry…")
    end
    function h.restore()
        ActionCache.getXrayCache, ActionCache.getUserAliases = saved_cache, saved_get
        ActionCache.setUserAliases, ActionCache.getXrayLadder = saved_set, saved_ladder
        ActionCache.addNeverMergePair, WriteBack.commitXray = saved_never, saved_commit
    end
    return h
end
local PICK = "Pick the entry to pair with \"Gil Rook\""

TestRunner:test("the entry page stays under the pick: Cancel, Back and a tap outside land on it", function()
    local h = mergeHarness()
    local ok, err = pcall(function()
        h.open()
        local pick = ui:top()
        TestRunner:assertEqual(pick.title, PICK)
        TestRunner:assertTrue(UIManager:isWidgetShown(h.page), "the entry page is still open")
        TestRunner:assertTrue(ui:has("Jory", pick) and not ui:has("Gil Rook", pick), rowsOf(pick))
        ui:tap("Cancel", pick)
        TestRunner:assertTrue(ui:top() == h.page, "Cancel: the entry page")
        -- the pair's Back and a tap outside it: the pick again, never the duplicates list
        h.open()
        ui:tap("Jory")
        TestRunner:assertTrue(ui:has("Merge: keep \"Gil Rook\""), rowsOf())
        ui:tap("Back")
        TestRunner:assertEqual(ui:top().title, PICK)
        ui:tap("Jory")
        ui:tapOutside()
        TestRunner:assertEqual(ui:top().title, PICK)
        ui:tap("Cancel")
        TestRunner:assertTrue(ui:top() == h.page and h.writes == 0, "nothing written, the page on top")
        -- Not the same: remembered, and back on the page
        h.open()
        ui:tap("Jory")
        ui:tap("Not the same")
        ui:tap("Not the same")
        TestRunner:assertTrue(h.never, "the pair remembered")
        TestRunner:assertTrue(UIManager:isWidgetShown(h.page) and h.rebuilt == nil, "the page stays")
        TestRunner:assertTrue(not tostring(ui:top().title or ""):find("Possible duplicate", 1, true),
            "no duplicates list")
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("a merge lands on the kept entry", function()
    local h = mergeHarness()
    local ok, err = pcall(function()
        h.open()
        ui:tap("Jory")
        ui:tap("Merge: keep \"Gil Rook\"")
        TestRunner:assertEqual(h.writes, 1, "the merge written")
        TestRunner:assertTrue(not UIManager:isWidgetShown(h.page), "the old page closed")
        TestRunner:assertEqual(h.rebuilt, "characters/Gil Rook", "rebuilt onto the kept entry")
        local gil = entry(h.b.xray_data, "characters", "Gil Rook")
        TestRunner:assertTrue(table.concat(gil.aliases or {}, ","):find("Jory", 1, true) ~= nil,
            "Jory is one of his names now")
        for _idx, w in ipairs(ui.stack) do
            TestRunner:assertTrue(not tostring(w.title or ""):find("Possible duplicate", 1, true),
                "no duplicates list")
        end
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("two entries of one name: the merge is the one's whose page it is, in the checkpoints too (B1004)", function()
    local XrayEntry = require("koassistant.xray.xray_entry")
    local h = mergeHarness()
    local X = XrayEntry.open(XrayEntry.begin(h.disk, 10))
    local son = XrayEntry.add(X, "characters", { name = "Gil Rook", identity = "The innkeeper's son.", description = "He pours." }, 20)
    XrayEntry.close(X)
    h.b:reloadLiveMain()
    local rungs, saved_save = { { result = XrayParser.serialize(h.disk) } }, ActionCache.saveXrayLadder
    ActionCache.getXrayLadder = function() return rungs end
    ActionCache.saveXrayLadder = function(_file, list) rungs = list return true end
    local function whoIsJory(data)
        local out = {}
        for _idx, item in ipairs(data.characters) do
            if table.concat(item.aliases or {}, ","):find("Jory", 1, true) then out[#out + 1] = XrayEntry.idOf(item) end
        end
        return table.concat(out, " ")
    end
    local ok, err = pcall(function()
        for _idx, item in ipairs(h.b.xray_data.characters) do
            if XrayEntry.idOf(item) == son.id then h.open(item) end
        end
        TestRunner:assertEqual(ui:top().title, PICK)
        ui:tap("Jory")
        ui:tap("Merge: keep \"Gil Rook\"")
        TestRunner:assertEqual(whoIsJory(h.disk), tostring(son.id))
        TestRunner:assertEqual(whoIsJory(XrayParser.parse(rungs[1].result)), tostring(son.id))
    end)
    ActionCache.saveXrayLadder = saved_save
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("merged by hand after a Never: that pair no longer holds, the others do (B580)", function()
    local h = mergeHarness()
    local kept = { [ActionCache.NEVER_MERGE_KEY] = { { "Jory", "Gil Rook" }, { "Gil Rook", "Mother Agna" } } }
    ActionCache.getUserAliases = function() return kept end
    ActionCache.setUserAliases = function(_file, all) kept = all return true end
    local ok, err = pcall(function()
        h.open()
        ui:tap("Jory")
        TestRunner:assertEqual(#kept[ActionCache.NEVER_MERGE_KEY], 2, "nothing goes before the merge is written")
        ui:tap("Merge: keep \"Gil Rook\"")
        TestRunner:assertEqual(h.writes, 1, "the merge written")
        local left = kept[ActionCache.NEVER_MERGE_KEY]
        TestRunner:assertEqual(#left, 1)
        TestRunner:assertEqual(left[1][2], "Mother Agna")
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("a merge of an entry an update named anew keeps what the reader set about it (B579)", function()
    local h = mergeHarness()
    entry(h.disk, "characters", "Gil Rook").aliases = { "the grafter" }
    local jory = entry(h.disk, "characters", "Jory")
    jory.aliases = { "the ferry boy", "the boy" }
    local kept = { ["the grafter"] = { add = { "Rook's man" }, ignore = { "the grafter" } },
        ["the ferry boy"] = { add = { "Joss" }, ignore = { "the boy" } } }
    ActionCache.getUserAliases = function() return deepcopy(kept) end
    ActionCache.setUserAliases = function(_file, all) kept = deepcopy(all) return true end
    local ok, err = pcall(function()
        h.open()
        ui:tap("Jory")
        ui:tap("Merge: keep \"Gil Rook\"")
        TestRunner:assertEqual(h.writes, 1, "the merge written")
        TestRunner:assertTrue(kept["Gil Rook"] == nil and kept["the ferry boy"] == nil, "one record, where he had his")
        local view = XrayParser.mergeUserAliases(XrayParser.parse(XrayParser.serialize(h.disk)), kept)
        TestRunner:assertEqual(table.concat(entry(view, "characters", "Gil Rook").aliases, "|"),
            "Jory|the ferry boy|Rook's man|Joss", "both entries' names, but for the two that are not matched")
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("an AI merge lands on the kept entry; one the AI declines or that is cut off leaves the page", function()
    local XrayMerge = require("koassistant.xray.xray_merge")
    local saved_access, saved_cfg = XrayMerge.withDataAccess, XrayMerge.buildHeadlessConfig
    local saved_dialogs = package.loaded["koassistant.ui.dialogs"]
    local answer
    XrayMerge.withDataAccess = function(_opts, _books, _name, run) run({ features = features }) end
    XrayMerge.buildHeadlessConfig = function() return {}, {} end
    package.loaded["koassistant.ui.dialogs"] = {
        showRequestError = saysWhy,
        executeActionForResult = function(action, _text, _ui, _config, _plugin, _bm, done)
            done(handedOver(answer, action))
        end,
    }
    local AI_ROW = "AI merge: combined description, keep \"Gil Rook\""
    local ok, err = pcall(function()
        local h = mergeHarness()
        local ok2, err2 = pcall(function()
            answer = "DIFFERENT ENTITIES\nA grafter and a boy who share an orchard."
            h.open()
            ui:tap("Jory")
            ui:tap(AI_ROW)
            ui:tap("Not now")
            TestRunner:assertTrue(h.writes == 0 and h.rebuilt == nil, "declined: nothing written or rebuilt")
            TestRunner:assertTrue(UIManager:isWidgetShown(h.page), "the page stays")
            -- half a description is none (B1029)
            answer = "A grafter of the orch" .. require("koassistant.api.response_parser").TRUNCATION_NOTICE
            h.open()
            ui:tap("Jory")
            ui:tap(AI_ROW)
            TestRunner:assertEqual(ui:top().text, "AI merge failed: the answer was cut off at its length limit")
            TestRunner:assertEqual(ui:top().timeout, nil, "it stays until it is tapped (B1032)")
            TestRunner:assertTrue(h.writes == 0 and h.rebuilt == nil and UIManager:isWidgetShown(h.page),
                "cut off: nothing written, the page stays")
            answer = "A grafter of the orchard, also called Jory."
            h.open()
            ui:tap("Jory")
            ui:tap(AI_ROW)
            TestRunner:assertEqual(h.writes, 1, "the merge written")
            TestRunner:assertEqual(h.rebuilt, "characters/Gil Rook", "rebuilt onto the kept entry")
            TestRunner:assertTrue(not UIManager:isWidgetShown(h.page), "the old page closed")
            TestRunner:assertEqual(entry(h.b.xray_data, "characters", "Gil Rook").description,
                "A grafter of the orchard, also called Jory.", "the combined description")
        end)
        h.restore()
        if not ok2 then error(err2, 0) end
    end)
    XrayMerge.withDataAccess, XrayMerge.buildHeadlessConfig = saved_access, saved_cfg
    package.loaded["koassistant.ui.dialogs"] = saved_dialogs
    if not ok then error(err, 0) end
end)

TestRunner:test("a mention tapped in a PDF: the words KOReader's own search finds that very place by (B956)", function()
    local pdf = require("mock_pdf").new({ { "Hannah told Ann. Then Albert", "Einstein came; Einstein left.", "Kubrick’|s film: Ku-", "brick’|s end.", "李|白|写|了" } })
    local function given(item, k, document)
        return XrayBrowser._mentionSearchText({ ui = { document = document or pdf } },
            { page = 1, k = k or 1, set = require("koassistant.xray.xray_parser").matchTermSet(item) })
    end
    TestRunner:assertEqual(given({ name = "Ann" }), " Ann ", "whole words, or KOReader stops at Hannah")
    local einstein = { name = "Albert Einstein", aliases = { "Einstein" } }
    TestRunner:assertEqual(given(einstein), "Albert Einstein", "over a line's end")
    TestRunner:assertEqual(given(einstein, 2), " Einstein ", "the name it is called by there")
    TestRunner:assertEqual(given({ name = "Kubrick" }), " Kubrick ")
    TestRunner:assertEqual(given({ name = "Kubrick" }, 2), "Ku- brick’", "broken by the print: as it stands there")
    TestRunner:assertEqual(given({ name = "李白" }), " 李白 ")
    TestRunner:assertEqual(given({ name = "Ann" }, 2), nil, "no such mention on that page")
    -- a KOReader that has no search of one page
    local old = require("mock_pdf").new({ { "Hannah told Ann." } })
    old.koptinterface = nil
    TestRunner:assertEqual(given({ name = "Ann" }, 1, old), "Ann.")
end)

print("")
print("  [The entry page's buttons and its connections (B026, B943)]")

-- The entry page with the browser's real code under it: a chat window (B718),
-- which closes as the class does: the close, then its close_callback. The
-- list underneath keeps its title and rows. The popup of connections is
-- KOReader's list in a holder; the row engine, which lays a real list out, is
-- stood in for.
local function connectionsHarness(page_features)
    local HOLDER = "ui/widget/container/centercontainer"
    local h = { saved_rows = package.loaded["koassistant.ui.list_rows"], saved_holder = package.loaded[HOLDER] }
    package.loaded[HOLDER] = { new = function(_cls, o) return o or {} end }
    package.loaded["koassistant.ui.list_rows"] = { fit = function(menu, look) menu.fitted_look = look end }
    -- (the reader's settings are the plugin's: what a test sets goes back)
    for k, v in pairs(page_features or {}) do features[k] = v end
    local data, file = KoaMock.xray("Mock Series 3")
    local tamsin = entry(data, "characters", "Tamsin Vael")
    tamsin.connections = { "Gil Rook (taught her the knots)", "Oswin Tarr (rival)", "Jory (brother)" }
    local b = browser(data, file)
    b.menu = { item_table = {}, paths = {}, title = "X-Ray" }
    function b.menu:switchItemTable(title, items) self.title = title; self.item_table = items end
    ui.stack = {}
    b:navigateForward("Cast (7)", { { text = "Tamsin Vael" } })
    local index
    for i, it in ipairs(data.characters) do
        if it == tamsin then index = i end
    end
    h.nav = { items = data.characters, index = index, category_key = "characters", category_label = "Cast" }
    b:showItemDetail(tamsin, "characters", "Tamsin Vael", nil, h.nav)
    h.b, h.page, h.tamsin = b, ui:top(), tamsin
    function h.restore()
        package.loaded["koassistant.ui.list_rows"] = h.saved_rows
        package.loaded[HOLDER] = h.saved_holder
        features.xray_entry_buttons, features.xray_entry_connections, features.xray_connection_buttons = nil, nil, nil
    end
    return h
end
-- a page's rows of buttons, as texts
local function pageRows(page)
    local out = {}
    for _idx, row in ipairs(page.buttons_table) do
        local texts = {}
        for _idx2, button in ipairs(row) do texts[#texts + 1] = button.text end
        out[#out + 1] = table.concat(texts, " | ")
    end
    return out
end
local function run(h, fn)
    local ok, err = pcall(fn)
    h.restore()
    if not ok then error(err, 0) end
end

TestRunner:test("after an edit the entry's page comes back with its place in the list (B1026)", function()
    local h = connectionsHarness()
    run(h, function()
        local b = h.b
        package.loaded["koassistant.ui.list_rows"].perPage = function() return 10 end
        b:_dismissDetail(h.page)
        -- (what a rename, a merge, a link and a parting end with)
        b:_rebuildToDetail("characters", "Tamsin Vael")
        TestRunner:assertEqual(ui:top().title, "Cast · 1 of 7")
        TestRunner:assertEqual(pageRows(ui:top())[2], "← Cast | ◀ | ▶ | More…")
        ui:top():onClose()
        TestRunner:assertEqual(b.menu.title, "Cast (7 + 8)", "over its list")
    end)
end)

TestRunner:test("the page: the reader's buttons over the fixed row, and back says where it goes", function()
    local h = connectionsHarness()
    run(h, function()
        local b = h.b
        TestRunner:assertEqual(h.page._widget, CHAT_WINDOW, "the entry page")
        TestRunner:assertEqual(h.page.title, "Cast · 1 of 7", "the list and the place in it: the name heads the page itself")
        TestRunner:assertTrue(h.page.full_page ~= nil, "over the whole screen")
        TestRunner:assertEqual(h.page.text:match("^[^\n]+"), "Tamsin Vael (Orchard warden)")
        local rows = pageRows(h.page)
        TestRunner:assertEqual(#rows, 2, table.concat(rows, " / "))
        TestRunner:assertEqual(rows[1], "Connections (3) | Mentions | Chat about this",
            "as shipped, less History: this book has no checkpoints")
        TestRunner:assertEqual(rows[2], "← Cast | ◀ | ▶ | More…", "back, the arrows, More…")
        -- a book with checkpoints: History takes its place
        b:_dismissDetail(h.page)
        ActionCache.getXrayLadderCount = function() return 2 end
        b:showItemDetail(h.tamsin, "characters", "Tamsin Vael", nil, h.nav)
        ActionCache.getXrayLadderCount = function() return 0 end
        TestRunner:assertEqual(pageRows(ui:top())[1], "Connections (3) | Mentions | History | Chat about this")
        b:_dismissDetail(ui:top())
        -- an entry with no links of its own that another entry names: that is
        -- a connection too (B945)
        local gil = entry(b.xray_data, "characters", "Gil Rook")
        gil.connections = nil
        b:showItemDetail(gil, "characters", "Gil Rook", nil, h.nav)
        local first = ui:top().buttons_table[1][1]
        TestRunner:assertEqual(first.text, "Connections (1)", "Tamsin Vael names him")
        TestRunner:assertTrue(first.enabled ~= false, "and the button opens the list")
        b:_dismissDetail(ui:top())
        -- an entry with no connections either way: the button keeps its place, greyed out
        local drowned = entry(b.xray_data, "characters", "The Drowned")
        drowned.connections = nil
        b:showItemDetail(drowned, "characters", "The Drowned", nil, h.nav)
        first = ui:top().buttons_table[1][1]
        TestRunner:assertEqual(first.text, "Connections")
        TestRunner:assertEqual(first.enabled, false)
        TestRunner:assertEqual(pageRows(ui:top())[1], "Connections | Mentions | Chat about this")
        b:_dismissDetail(ui:top())
        -- reached with no category under it: back names nothing
        b:showItemDetail(gil, "characters", "Gil Rook", nil, nil)
        local fixed = ui:top().buttons_table[#ui:top().buttons_table]
        TestRunner:assertEqual(fixed[1].text, "←")
        TestRunner:assertEqual(fixed[2].text, "⇱", "no list to walk: top and bottom")
        -- a long name is cut at a letter
        b:_dismissDetail(ui:top())
        b:showItemDetail(gil, "characters", "Gil Rook", nil,
            { items = b.xray_data.characters, index = 1, category_key = "characters", category_label = "Técnicas e Método" })
        fixed = ui:top().buttons_table[#ui:top().buttons_table]
        TestRunner:assertEqual(fixed[1].text, "← Técnicas…", "ten bytes, no half letter, no space before the mark")
    end)
end)

TestRunner:test("Connections: a popup over the page; a row opens its target with the page as its way back", function()
    local h = connectionsHarness()
    run(h, function()
        local b = h.b
        ui:tap("Connections (3)", h.page)
        local holder = ui:top()
        local popup = holder[1]
        TestRunner:assertTrue(UIManager:isWidgetShown(h.page), "the entry's page stays under it")
        TestRunner:assertEqual(#b.nav_stack, 1, "and the browser's pages are as they were")
        TestRunner:assertEqual(popup.title, "Tamsin Vael: connections (3)")
        TestRunner:assertEqual(#popup.item_table, 3)
        TestRunner:assertEqual(popup.item_table[1].text, "Gil Rook", "the name")
        TestRunner:assertEqual(popup.item_table[1].list_row.detail, "taught her the knots", "and what ties the two")
        TestRunner:assertEqual(popup.fitted_look, "roomy", "in the look of the reader's lists")
        TestRunner:assertEqual(popup.is_popout, true)
        -- a long press: the line whole
        TestRunner:assertEqual(popup.onMenuHold(popup, popup.item_table[1]), true)
        TestRunner:assertEqual(ui:top().text, "Gil Rook (taught her the knots)")
        UIManager:close(ui:top())
        -- a row: the popup goes, the target's page takes the owner's place
        popup.item_table[2].callback()
        TestRunner:assertTrue(not UIManager:isWidgetShown(holder), "the popup closed")
        TestRunner:assertTrue(not UIManager:isWidgetShown(h.page), "and the owner's page")
        local target = ui:top()
        TestRunner:assertEqual(target.title, "Connections · 2 of 3", "the connections are the carousel")
        TestRunner:assertEqual(target.text:match("^Oswin Tarr"), "Oswin Tarr")
        local fixed = target.buttons_table[#target.buttons_table]
        TestRunner:assertEqual(fixed[1].text, "← Tamsin Vael", "back names the entry it came from")
        fixed[1].callback()
        local again = ui:top()
        TestRunner:assertTrue(again ~= nil and again ~= h.page, "the owner's page is opened again")
        TestRunner:assertEqual(again.title, "Cast · 1 of 7", "with its place in the category")
        TestRunner:assertEqual(b.menu.title, "Cast (7)")
        -- and the entry's own back button then shows the category page
        again.buttons_table[#again.buttons_table][1].callback()
        TestRunner:assertEqual(ui:top(), nil)
        TestRunner:assertEqual(b.menu.title, "Cast (7)")
        TestRunner:assertEqual(#b.nav_stack, 1)
    end)
end)

TestRunner:test("an entry reached from another entry keeps its own way back", function()
    local h = connectionsHarness()
    run(h, function()
        local b = h.b
        -- Tamsin's page was opened from Gil Rook's
        b:_dismissDetail(h.page)
        local gil = entry(b.xray_data, "characters", "Gil Rook")
        local from = { item = gil, category_key = "characters", title = "Gil Rook" }
        b:showItemDetail(h.tamsin, "characters", "Tamsin Vael", from, nil)
        local page = ui:top()
        TestRunner:assertEqual(page.buttons_table[#page.buttons_table][1].text, "← Gil Rook")
        ui:tap("Connections (3)", page)
        ui:top()[1].item_table[2].callback()
        local target = ui:top()
        TestRunner:assertEqual(target.title, "Connections · 2 of 3")
        target.buttons_table[#target.buttons_table][1].callback()
        local again = ui:top()
        TestRunner:assertEqual(again.title, "Cast", "no list to walk: its category")
        TestRunner:assertEqual(again.text:match("^Tamsin Vael"), "Tamsin Vael")
        TestRunner:assertEqual(again.buttons_table[#again.buttons_table][1].text, "← Gil Rook",
            "back from the connection: the entry with its way back to Gil Rook")
    end)
end)

-- A name as a link in a page's HTML
local function a(n, text)
    local n_word = 0
    return (text:gsub("%S+", function(word)
        n_word = n_word + 1
        return '<a href="koaentry://' .. n .. "." .. n_word .. '" style="color:#000000; text-decoration:none">' .. word .. "</a>"
    end))
end
-- run() on a touch screen: `fn(tap, asked)`, tap(n) = a finger on the name of
-- number n of the page on top, which answers with the card it opened
-- ({ hit, opts }; nil when it opened none); asked.group = the book whose group
-- was asked who else has the entry
local function runTapping(h, fn)
    local Device, XrayCard = require("device"), require("koassistant.xray.xray_card")
    local before = { touch = Device.isTouchDevice, reader = _G.G_reader_settings, show = XrayCard.show,
        also = ActionCache.alsoInGroup, dpi = Device.screen.scaleByDPI }
    Device.isTouchDevice, Device.screen.scaleByDPI = function() return true end, function(_s, n) return n end
    _G.G_reader_settings = setmetatable({ isFalse = function() return false end, isTrue = function() return false end },
        { __index = before.reader })
    local card
    local asked = {}
    XrayCard.show = function(hit, opts) card = { hit = hit, opts = opts } end
    ActionCache.alsoInGroup = function(file) asked.group = file return {} end
    local function tap(n)
        card = nil
        local box = { page_number = 1, dimen = { x = 10, y = 20 }, paintTo = function() end,
            document = { openPage = function() return { close = function() end, getPageLinks = function()
                return { { uri = "koaentry://" .. n, x0 = 1, y0 = 2, x1 = 31, y1 = 14 } }
            end } end } }
        ui:top().full_page.dress(box)
        box.html_link_tapped_callback(box:getLinkByPosition({ x = 5, y = 5 }))
        return card
    end
    local ok, err = pcall(run, h, function() fn(tap, asked) end)
    features.xray_card_landing, features.xray_card_style = nil, nil
    Device.isTouchDevice, _G.G_reader_settings = before.touch, before.reader
    Device.screen.scaleByDPI = before.dpi
    XrayCard.show, ActionCache.alsoInGroup = before.show, before.also
    if not ok then error(err, 0) end
end

TestRunner:test("a name in the text: its card over the page, then its page, and back to where the reader was", function()
    local h = connectionsHarness()
    runTapping(h, function(tap, asked)
        local b = h.b
        h.tamsin.description = "Took over from Gil Rook, she says. Jory brings the sacks to Gil Rook."
        b:_dismissDetail(h.page)
        b:showItemDetail(h.tamsin, "characters", "Tamsin Vael", nil, h.nav)
        local page = ui:top()
        local html = page.full_page.html
        TestRunner:assertTrue(html:find("from " .. a(1, "Gil Rook") .. ", she says. "
            .. a(2, "Jory") .. " brings the sacks to Gil Rook.", 1, true) ~= nil, html)
        function page:capturePlace() return { ratio = 0.4 } end
        asked.group = nil
        local card = tap(1)
        TestRunner:assertTrue(card ~= nil and UIManager:isWidgetShown(page), "a card over the page")
        TestRunner:assertEqual(card.opts.style, "footnote", "as the reader's marked names open it")
        TestRunner:assertEqual(card.hit.name .. "/" .. card.hit.query .. "/" .. card.hit.source, "Gil Rook/Gil Rook/live")
        TestRunner:assertEqual(card.hit.category_label, "Cast")
        TestRunner:assertTrue(card.hit.item == entry(b.xray_data, "characters", "Gil Rook"), "the entry itself, not looked up")
        TestRunner:assertTrue(type(card.hit.built_from) == "table", "what the X-Ray was built from goes with it")
        TestRunner:assertEqual(asked.group, b.metadata.book_file, "and which other books of the group have it")
        local box = card.opts.word_boxes[1]
        TestRunner:assertEqual(table.concat({ box.x, box.y, box.w, box.h }, " "), "11 22 30 14", "the popup style stands beside the name")
        TestRunner:assertEqual(card.opts.document_path, b.metadata.book_file)
        -- a tap on the card
        card.opts.on_full(card.hit)
        TestRunner:assertTrue(not UIManager:isWidgetShown(page), "its page takes this one's place")
        local target = ui:top()
        TestRunner:assertEqual(target.title, "Cast")
        TestRunner:assertEqual(target.text:match("^Gil Rook"), "Gil Rook")
        local fixed = target.buttons_table[#target.buttons_table]
        TestRunner:assertEqual(fixed[1].text .. " " .. fixed[2].text, "← Tamsin Vael ⇱", "no list to walk")
        fixed[1].callback()
        local again = ui:top()
        TestRunner:assertEqual(again.title .. ": " .. again.text:match("^Tamsin Vael"), "Cast · 1 of 7: Tamsin Vael")
        TestRunner:assertEqual(again._initial_place.ratio, 0.4, "where the reader was in its text")
        -- the other two styles
        features.xray_card_style = "popup"
        card = tap(2)
        TestRunner:assertEqual(card.opts.style .. " " .. card.hit.name, "popup Jory")
        features.xray_card_landing = false
        TestRunner:assertTrue(tap(2) == nil, "names open the full entry: no card")
        TestRunner:assertEqual(ui:top().text:match("^Jory"), "Jory")
        b:_dismissDetail(ui:top())
        -- an earlier version's page says nothing of the group's other books, on the card too
        features.xray_card_landing, features.xray_card_style = nil, nil
        b.metadata.checkpoint, asked.group = { progress = 0.2 }, nil
        b:showItemDetail(h.tamsin, "characters", "Tamsin Vael", nil, h.nav)
        card = tap(1)
        TestRunner:assertEqual(asked.group, nil)
        TestRunner:assertEqual(card.hit.name, "Gil Rook")
    end)
end)

-- The first words of the page on top, and what its ← says; back() = a tap on it
local function onTop()
    local page = ui:top()
    return page.title .. ": " .. page.text:match("^%S+ %S+") .. ", " .. page.buttons_table[#page.buttons_table][1].text
end
local function back()
    local page = ui:top()
    page.buttons_table[#page.buttons_table][1].callback()
end

TestRunner:test("a carried entry's page: the names in its text lead to this book's entries and to other carried ones, its own to nobody", function()
    local h = connectionsHarness()
    runTapping(h, function(tap)
        local b = h.b
        b:_dismissDetail(h.page)
        local osric = { name = "Osric Dunmere", category = "characters", source = "Mock Series 1", file = "/koamock/1",
            description = "Osric Dunmere ferried Gil Rook across, and Mira Fenn, and Nobody Known.",
            background = { { source = "The Lantern", text = "Taught Jory to row.", file = "/koamock/1" } } }
        local mira = { name = "Mira Fenn", category = "characters", source = "Mock Series 1",
            description = "Osric Dunmere's aunt, of whom Gil Rook is fond." }
        b.xray_data[XrayParser.DORMANT_KEY] = { osric, mira }
        b:showDormantDetail(1, osric, { rows = b:_dormantRows(), index = 2 })
        local page = ui:top()
        function page:capturePlace() return { ratio = 0.4 } end
        local html = page.full_page.html
        TestRunner:assertTrue(html:find("Osric Dunmere ferried " .. a(1, "Gil Rook") .. " across, and " .. a(2, "Mira Fenn")
            .. ", and Nobody Known.", 1, true) ~= nil, html)
        TestRunner:assertTrue(html:find("Taught " .. a(3, "Jory") .. " to row.", 1, true) ~= nil, "an earlier book's line too: " .. html)
        local card = tap(1)
        TestRunner:assertEqual(card.hit.name .. "/" .. card.hit.source, "Gil Rook/live")
        TestRunner:assertTrue(UIManager:isWidgetShown(page), "over the page")
        card.opts.on_full(card.hit)
        TestRunner:assertTrue(not UIManager:isWidgetShown(page))
        TestRunner:assertEqual(onTop(), "Cast: Gil Rook, ← Osric Dunm…")
        back()
        TestRunner:assertEqual(onTop(), "From the group · 2 of 2: Osric Dunmere, ←", "the page it was tapped on, in its list")
        TestRunner:assertEqual(ui:top()._initial_place.ratio, 0.4, "where the reader was in its text")
        -- another carried one, and on to a third page from there
        card = tap(2)
        TestRunner:assertEqual(card.hit.name .. "/" .. card.hit.source .. "/" .. card.hit.source_title, "Mira Fenn/carried/Mock Series 1")
        card.opts.on_full(card.hit)
        TestRunner:assertEqual(onTop(), "From the group: Mira Fenn, ← Osric Dunm…")
        card = tap(2)
        card.opts.on_full(card.hit)
        TestRunner:assertEqual(onTop(), "Cast: Gil Rook, ← Mira Fenn")
        back()
        TestRunner:assertEqual(onTop(), "From the group: Mira Fenn, ← Osric Dunm…")
        back()
        TestRunner:assertEqual(onTop(), "From the group · 2 of 2: Osric Dunmere, ←")
        back()
        TestRunner:assertTrue(ui:top() == nil, "and the first page's ← shows the list")
        -- an entry's own text that names somebody of an earlier book
        h.tamsin.description = "Fears Mira Fenn."
        b:showItemDetail(h.tamsin, "characters", "Tamsin Vael", nil, h.nav)
        card = tap(1)
        card.opts.on_full(card.hit)
        TestRunner:assertEqual(onTop(), "From the group: Mira Fenn, ← Tamsin Vael")
        back()
        TestRunner:assertEqual(onTop(), "Cast · 1 of 7: Tamsin Vael, ← Cast")
        ui:top():onClose()
        -- somebody of this book who goes by the same name is somebody else
        mira.name, mira.description = "Gil Rook", "Gil Rook the elder, whom Jory never met."
        -- (the row from before the list was read again, as a way back holds it)
        b:showDormantDetail(2, { name = "Gil Rook", category = "characters", source = "Mock Series 1", description = "Old." })
        html = ui:top().full_page.html
        TestRunner:assertTrue(html:find("Gil Rook the elder, whom " .. a(1, "Jory") .. " never met.", 1, true) ~= nil, html)
        ui:top():onClose()
    end)
end)

TestRunner:test("another book's entry: a name in it opens that book's entry over it, and the switch to that X-Ray leaves both", function()
    local h = connectionsHarness()
    local had_dialogs, had_viewer = package.loaded["koassistant.ui.dialogs"], plugin.showCacheViewer
    package.loaded["koassistant.ui.dialogs"] = nil
    local saved_live = ActionCache.getXrayCache
    ActionCache.getXrayCache = function(file) return file == "/koamock/1" and { result = "{}" } or nil end
    local ok, err = pcall(runTapping, h, function(tap)
        local Dialogs = require("koassistant.ui.dialogs")
        local XrayCard = require("koassistant.xray.xray_card")
        h.b:_dismissDetail(h.page)
        local book = { file = "/koamock/1", title = "The Lantern", direction = "earlier", data = { characters = {
            { name = "Osric Fenn", description = "Keeps the gate with Mira Dunmere.", connections = { "Edric Fenn (father)" } },
            { name = "Mira Dunmere", description = "Rows by night." },
            { name = "Edric Fenn", description = "Dead since the flood." },
        } } }
        local retired, viewed = 0, nil
        plugin.showCacheViewer = function(_self, what) viewed = what.file end
        Dialogs.showPredecessorEntity{
            ui = {}, plugin = plugin, config = { features = features }, document_path = h.b.metadata.book_file,
            hit = XrayCard.memberHit(book, { item = book.data.characters[1], category_key = "characters", category_label = "Cast" }),
            before_open = function() retired = retired + 1 end,
        }
        local first = ui:top()
        local html = first.full_page.html
        TestRunner:assertTrue(html:find("Keeps the gate with " .. a(1, "Mira Dunmere") .. ".", 1, true) ~= nil, html)
        TestRunner:assertTrue(html:find(a(2, "Edric Fenn"), 1, true) ~= nil, "its connections: " .. html)
        local card = tap(1)
        TestRunner:assertEqual(card.hit.name .. "/" .. card.hit.source .. "/" .. card.hit.source_title,
            "Mira Dunmere/predecessor/The Lantern", "that book's own")
        TestRunner:assertEqual(card.opts.document_path, h.b.metadata.book_file, "in the style of the book the reader looked from")
        card.opts.on_full(card.hit)
        local second = ui:top()
        TestRunner:assertEqual(second.text:match("^Mira Dunmere"), "Mira Dunmere")
        TestRunner:assertTrue(UIManager:isWidgetShown(first), "over the first")
        ui:tap("Close", second)
        TestRunner:assertTrue(ui:top() == first, "which is there again")
        card.opts.on_full(card.hit)
        ui:tap("Open in The Lantern's X-Ray", ui:top())
        TestRunner:assertTrue(ui:top() == nil, "the switch leaves both pages")
        TestRunner:assertEqual(retired .. " " .. tostring(viewed), "1 /koamock/1")
    end)
    ActionCache.getXrayCache = saved_live
    package.loaded["koassistant.ui.dialogs"], plugin.showCacheViewer = had_dialogs, had_viewer
    if not ok then error(err, 0) end
end)

TestRunner:test("another book's entry: already in this book, on its carried list, or to be added, by the carry's own rule (B1026)", function()
    local h = connectionsHarness()
    local had_dialogs = package.loaded["koassistant.ui.dialogs"]
    package.loaded["koassistant.ui.dialogs"] = nil
    local saved_live, saved_never = ActionCache.getXrayCache, ActionCache.getNeverMergePairs
    local here, never = nil, {}
    ActionCache.getXrayCache = function(file) return file == "/koamock/1" and { result = "{}" } or { result = here } end
    ActionCache.getNeverMergePairs = function() return never end
    local ok, err = pcall(runTapping, h, function()
        local Dialogs = require("koassistant.ui.dialogs")
        local XrayCard = require("koassistant.xray.xray_card")
        h.b:_dismissDetail(h.page)
        local people = { { name = "Captain Voss", aliases = { "the Captain" }, description = "Drowned." },
            { name = "Elias Marsh", description = "A cadet." }, { name = "The Pilot", aliases = { "the Captain" }, description = "Steers." } }
        local book = { file = "/koamock/1", title = "The Lantern", direction = "earlier", data = { characters = people } }
        local function said(i, json)
            here = json
            Dialogs.showPredecessorEntity{ ui = {}, plugin = plugin, config = { features = features }, document_path = "/b/this.epub",
                hit = XrayCard.memberHit(book, { item = people[i], category_key = "characters", category_label = "Cast" }) }
            local page = ui:top()
            local out
            for _idx, text in ipairs({ "Already in this book's X-Ray", "Already among this book's entries from other books", "Add to this book's entries from other books" }) do
                if ui:has(text, page) then out = (out and out .. " + " or "") .. text end
            end
            ui:tap("Close", page)
            return out
        end
        local ELIAS = '{"characters":[{"name":"Elias Marsh","aliases":["the Captain"],"description":"x"}]%s}'
        TestRunner:assertEqual(said(2, ELIAS:format("")), "Already in this book's X-Ray", "the same main name")
        TestRunner:assertEqual(said(1, ELIAS:format("")), "Add to this book's entries from other books", "a nickname they share")
        TestRunner:assertEqual(said(1, '{"characters":[{"name":"The Captain","description":"x"}]}'), "Add to this book's entries from other books",
            "two of that book go by the name: which of them he is, nobody knows")
        TestRunner:assertEqual(said(1, ELIAS:format(',"__dormant":[{"name":"Captain Voss","category":"characters","source":"The Lantern","description":"x"}]')),
            "Already among this book's entries from other books")
        TestRunner:assertEqual(said(1, ELIAS:format(',"__dormant":[{"name":"The Pilot","aliases":["the Captain"],"category":"characters","source":"The Lantern","description":"x"}]')),
            "Add to this book's entries from other books", "the one on the list merely shares the nickname")
        never = { { "Elias Marsh", "Elias Marsh" } }
        TestRunner:assertEqual(said(2, ELIAS:format("")), "Add to this book's entries from other books", "the reader says he is another of the name")
        TestRunner:assertEqual(people[2].never_with, nil, "that book's X-Ray is only read")
    end)
    ActionCache.getXrayCache, ActionCache.getNeverMergePairs = saved_live, saved_never
    package.loaded["koassistant.ui.dialogs"] = had_dialogs
    if not ok then error(err, 0) end
end)

TestRunner:test("More…: what the page does not show; the page's settings are in its gear, and a change draws it again", function()
    local panels = {}
    plugin.showFeaturePanel = function(_self, id, opts) panels[#panels + 1] = { id = id, opts = opts } end
    local h = connectionsHarness()
    local saved_pm = package.loaded["koassistant.ui.prompts_manager"]
    local closed_list
    package.loaded["koassistant.ui.prompts_manager"] = { new = function(_cls, p)
        TestRunner:assertTrue(p == plugin, "the list is the plugin's")
        return { showEntryButtonsManager = function(_self, on_close) closed_list = on_close end }
    end }
    local ok, err = pcall(function()
        local b = h.b
        ui:tap("More…", h.page)
        local more = ui:top()
        TestRunner:assertEqual(more.title, nil, "the page it hangs in names the entry")
        -- it hangs from its button on the page, its rows to the left
        local asked
        h.page.button_table = { getButtonById = function(_bt, id)
            asked = id
            return { dimen = { x = 7 } }
        end }
        TestRunner:assertEqual(more.anchor().x, 7)
        TestRunner:assertEqual(asked, "more")
        local fixed = h.page.buttons_table[#h.page.buttons_table]
        TestRunner:assertEqual(fixed[#fixed].id, "more", "the button it asks for is the page's More…")
        TestRunner:assertEqual(more.shrink_unneeded_width, true)
        for _idx, row in ipairs(more.buttons) do
            for _j, button in ipairs(row) do TestRunner:assertEqual(button.align, "left", button.text) end
        end
        TestRunner:assertEqual(table.concat(ui:texts(more), " | "),
            "AI Wiki | Illustrate… | Edit this entry: | Names and matching… | Look in pictures… | Merge with another entry…"
                .. " | Not the same as in another book…",
            "no row for what the page shows as a button, and no Cancel: a tap outside closes it")
        ui:tapOutside()
        -- the gear: the X-Ray's settings, the list of the page's buttons, how it offers its connections
        local closed = 0
        local function close() closed = closed + 1 end
        local gear = h.page.full_page.gear_rows(close)
        local names = {}
        for i, row in ipairs(gear) do names[i] = row[1].text end
        TestRunner:assertEqual(table.concat(names, " | "),
            "X-Ray Settings… | Entry Page Buttons… | Entry Page Connections: One Button ▾")
        -- the list of buttons, closed with nothing changed: the page stays
        gear[2][1].callback()
        TestRunner:assertEqual(closed, 1, "the menu closed first")
        TestRunner:assertTrue(type(closed_list) == "function", "the list is opened")
        closed_list()
        TestRunner:assertTrue(ui:top() == h.page, "nothing changed: the same page")
        -- a button unticked there: the page is drawn again without it, and More… has its row
        features.xray_entry_buttons = { "connections", "chat" }
        function h.page:capturePlace() return { ratio = 0.4 } end
        closed_list()
        local page = ui:top()
        TestRunner:assertEqual(page._initial_place.ratio, 0.4, "where the reader was in its text")
        TestRunner:assertTrue(page ~= h.page and not UIManager:isWidgetShown(h.page), "the page is drawn again")
        TestRunner:assertEqual(page.title, "Cast · 1 of 7", "as it was reached")
        TestRunner:assertEqual(pageRows(page)[1], "Connections (3) | Chat about this")
        ui:tap("More…", page)
        TestRunner:assertEqual(ui:texts()[1], "Mentions by Chapter", "what left the page is a row of More…")
        ui:tapOutside()
        -- the X-Ray's panel, for this book
        gear = page.full_page.gear_rows(close)
        gear[1][1].callback()
        TestRunner:assertEqual(closed, 2, "the gear's menu closed first")
        TestRunner:assertEqual(panels[1].id, "xray_settings_menu")
        TestRunner:assertEqual(panels[1].opts.file, b.metadata.book_file)
        panels[1].opts.on_close()
        TestRunner:assertTrue(ui:top() == page, "a panel that changed nothing of the page leaves it")
        -- one that did: the page is drawn again
        features.xray_entry_buttons = { "chat" }
        panels[1].opts.on_close()
        TestRunner:assertTrue(ui:top() ~= page, "a panel that changed what the page shows")
        page = ui:top()
        TestRunner:assertEqual(pageRows(page)[1], "Chat about this")
        -- no buttons at all: the fixed row alone, everything under More…
        features.xray_entry_buttons = {}
        b:_dismissDetail(page)
        b:showItemDetail(h.tamsin, "characters", "Tamsin Vael", nil, h.nav)
        TestRunner:assertEqual(table.concat(pageRows(ui:top()), " / "), "← Cast | ◀ | ▶ | More…")
        ui:tap("More…")
        local all = table.concat(ui:texts(), " | ")
        for _idx, want in ipairs({ "Mentions by Chapter", "AI Wiki", "Chat about this", "List connections (3)…" }) do
            TestRunner:assertTrue(all:find(want, 1, true) ~= nil, want .. " in: " .. all)
        end
    end)
    package.loaded["koassistant.ui.prompts_manager"] = saved_pm
    plugin.showFeaturePanel = nil
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("More… has what fits the page: where things stand has no names, an event a title (B1043)", function()
    plugin.showFeaturePanel = function() end
    local h = connectionsHarness()
    run(h, function()
        local b = h.b
        b:_dismissDetail(h.page)
        local saved_group = plugin._inBookGroup
        plugin._inBookGroup = function() return true end
        local ok, err = pcall(function()
            local function open(cat, item, title)
                b:showItemDetail(item, cat, title or XrayParser.getItemName(item, cat))
                return ui:top()
            end
            local function lastRow(page) return pageRows(page)[#page.buttons_table] end
            local function moreRows(page)
                ui:tap("More…", page)
                local texts = table.concat(ui:texts(ui:top()), " | ")
                ui:tapOutside()
                return texts
            end
            -- where things stand: its one button is on the page, so no More…
            b.xray_data.current_state = { summary = "The salt is rising." }
            for _idx, label in ipairs({ "Current State", "Conclusion" }) do
                local page = open(label == "Conclusion" and "conclusion" or "current_state",
                    b.xray_data.current_state, label)
                TestRunner:assertEqual(pageRows(page)[1], "Chat about this", label)
                TestRunner:assertEqual(lastRow(page), "← | ⇱ | ⇲", label .. ": nothing is left for a More…")
                b:_dismissDetail(page)
            end
            -- the same page with that button taken off: More… has it, and the
            -- page's buttons; nothing to rename, join, link or look for in the
            -- group, and no dial for connections it cannot have
            features.xray_entry_buttons = { "connections" }
            local page = open("current_state", b.xray_data.current_state, "Current State")
            TestRunner:assertEqual(#page.buttons_table, 1, "no place is kept for connections either")
            TestRunner:assertEqual(moreRows(page), "Chat about this")
            local gear = page.full_page.gear_rows(function() end)
            TestRunner:assertEqual(#gear, 2, "its gear: the X-Ray's settings, the page's buttons")
            TestRunner:assertEqual(gear[2][1].text, "Entry Page Buttons…")
            b:_dismissDetail(page)
            -- an event: its title can be changed, and that is all
            features.xray_entry_buttons = {}
            local event = b.xray_data.timeline[1]
            page = open("timeline", event)
            TestRunner:assertEqual(moreRows(page), "Chat about this | Illustrate… | Edit this entry: | Rename…")
            TestRunner:assertEqual(#page.full_page.gear_rows(function() end), 2,
                "and nothing about its connections: who is in it stands on the page")
            ui:tap("More…", page)
            ui:tap("Rename…", ui:top())
            TestRunner:assertEqual(ui:top().title, 'Rename "' .. event.event .. '"')
            TestRunner:assertEqual(ui:top().description, "The old title is kept with it, so you can go back to it.")
            UIManager:close(ui:top())
            b:_dismissDetail(page)
            -- once it was renamed the names screen has the way back
            event.aliases = { "As it was called" }
            page = open("timeline", event)
            TestRunner:assertTrue(moreRows(page):find("| Names…$") ~= nil, moreRows(page))
            event.aliases = nil
            b:_dismissDetail(page)
            -- an argument is an entry (it can be joined and known elsewhere), but
            -- nothing is looked for in the text under its name
            local argument = { name = "The tide argument", claim = "Salt follows the moon." }
            b.xray_data = { type = "nonfiction", key_figures = {}, locations = {}, core_concepts = {},
                arguments = { argument }, terminology = {}, argument_development = {} }
            page = open("arguments", argument)
            TestRunner:assertEqual(moreRows(page), "Chat about this | Illustrate… | → Group | Edit this entry: | Rename…"
                .. " | Merge with another entry… | Link with an entry of another book…")
        end)
        plugin._inBookGroup = saved_group
        if not ok then error(err, 0) end
    end)
    plugin.showFeaturePanel = nil
end)

TestRunner:test("a chat about where things stand names it, not an entry called Unknown (B1043)", function()
    local data, file = KoaMock.xray("Mock Series 3")
    data.current_state = { summary = "The salt is rising." }
    local b = browser(data, file)
    local saved_dialogs, sent = package.loaded["koassistant.ui.dialogs"], nil
    package.loaded["koassistant.ui.dialogs"] = { showChatGPTDialog = function(_ui, _text, config) sent = config end }
    local ok, err = pcall(function()
        ui.stack = {}
        b:showItemDetail(data.current_state, "current_state", "Current State")
        local page = ui:top()
        ui:tap("Chat about this", page)
        local note = sent.features._xray_context_prefix
        TestRunner:assertTrue(note:find('The following is the "Current State" section from the X-Ray of this work',
            1, true) ~= nil, note)
        TestRunner:assertTrue(not note:find("Unknown", 1, true), note)
        -- the same for words selected on the page
        local where = require("koassistant.ui.window_chat").where(page.describe_window())
        TestRunner:assertEqual(where, 'the "Current State" section of the X-Ray of this work')
        -- an entry's words are as they were
        b:showItemDetail(entry(data, "characters", "Gil Rook"), "characters", "Gil Rook")
        ui:tap("Chat about this", ui:top())
        note = sent.features._xray_context_prefix
        TestRunner:assertTrue(note:find('The following is the X-Ray entry for "Gil Rook"', 1, true) ~= nil, note)
        TestRunner:assertEqual(require("koassistant.ui.window_chat").where(ui:top().describe_window()),
            'the X-Ray entry for "Gil Rook" (characters) of this work')
    end)
    package.loaded["koassistant.ui.dialogs"] = saved_dialogs
    if not ok then error(err, 0) end
end)

-- The X-Ray's first page with three events in its Story Arc (B1158). The first
-- one lists somebody the X-Ray has no entry for, the second one nobody.
local function eventsHarness(page_features)
    local h = connectionsHarness(page_features)
    package.loaded["koassistant.ui.list_rows"].perPage = function() return 10 end
    local b = h.b
    b:_dismissDetail(h.page)
    b:navigateBack()
    b.xray_data.timeline = {
        { event = "Tamsin Vael takes the orchard post from Gil Rook.", chapter = "1. The Gate",
            significance = "Gil Rook stays on as her teacher.", characters = { "Tamsin Vael", "Old Marl", "Gil Rook" } },
        { event = "Gil Rook finds the salt line rising.", chapter = "1. The Gate" },
        { event = "The cart goes through the ice with Gil Rook in it.", chapter = "3. Ice",
            significance = "The sacks are lost.", characters = { "Jory", "Gil Rook" } },
    }
    function h.openPart()
        for _idx, row in ipairs(b:buildCategoryItems()) do
            if tostring(row.text):find("Story Arc", 1, true) then
                row.callback()
                return ui:top()
            end
        end
        error("no row for the part")
    end
    return h
end

TestRunner:test("a part of events: a page to read, the names in every event as links, and back to where the reader was (B1158)", function()
    local h = eventsHarness()
    runTapping(h, function(tap)
        local b = h.b
        local page = h.openPart()
        TestRunner:assertEqual(page._widget, CHAT_WINDOW)
        TestRunner:assertEqual(page.title, "Story Arc (3)", "as its list is called")
        TestRunner:assertEqual(#b.nav_stack, 0, "over the X-Ray's first page")
        TestRunner:assertEqual(table.concat(pageRows(page), " / "), "← X-Ray | ⇱ | ⇲ | As a list | Chat about this")
        local went = {}
        function page:scrollToEdge(bottom) went[#went + 1] = bottom and "end" or "start" end
        ui:tap("⇲", page)
        ui:tap("⇱", page)
        TestRunner:assertEqual(table.concat(went, " "), "end start", "a way to the page's end and back (B1194)")
        TestRunner:assertEqual(ui:top(), page, "and it stays open")
        TestRunner:assertEqual(page.text, "1. The Gate\n\nTamsin Vael takes the orchard post from Gil Rook.\n"
            .. "Gil Rook stays on as her teacher.\n\nGil Rook finds the salt line rising.\n\n"
            .. "3. Ice\n\nThe cart goes through the ice with Gil Rook in it.\nThe sacks are lost.")
        local html = page.full_page.html
        for _idx, want in ipairs({
            "<h3>1. The Gate</h3>",
            a(1, "Tamsin Vael") .. " takes the orchard post from " .. a(2, "Gil Rook") .. ".",
            "<h6>Gil Rook stays on as her teacher.</h6><p>" .. a(3, "Gil Rook") .. " finds the salt line rising.</p>",
            "through the ice with " .. a(4, "Gil Rook") .. " in it.",
        }) do
            TestRunner:assertTrue(html:find(want, 1, true) ~= nil, want .. " in: " .. html)
        end
        local XrayPage = require("koassistant.xray.xray_page")
        TestRunner:assertEqual(page.full_page.css, XrayPage.CSS .. XrayPage.EVENTS_CSS, "with the gaps of a page of events")
        -- a name in a later event: its card, its page, and back to the very place
        function page:capturePlace() return { ratio = 0.7 } end
        local card = tap(3)
        TestRunner:assertEqual(card.hit.name, "Gil Rook")
        TestRunner:assertTrue(UIManager:isWidgetShown(page), "a card over the page")
        card.opts.on_full(card.hit)
        TestRunner:assertTrue(not UIManager:isWidgetShown(page), "its page takes this one's place")
        TestRunner:assertEqual(onTop(), "Cast: Gil Rook, ← Story Arc")
        TestRunner:assertEqual(b.location.item_name, "Gil Rook")
        back()
        local again = ui:top()
        TestRunner:assertEqual(again.title, "Story Arc (3)")
        TestRunner:assertEqual(again._initial_place.ratio, 0.7)
        TestRunner:assertEqual(#b.nav_stack, 0, "nothing was opened under it")
        TestRunner:assertEqual(b.location.category_key .. " " .. tostring(b.location.item_name), "timeline nil")
        -- ← X-Ray: the first page
        ui:tap("← X-Ray", again)
        TestRunner:assertEqual(ui:top(), nil)
        TestRunner:assertEqual(#b.nav_stack, 0)
        TestRunner:assertEqual(b.location, nil, "and the browser is where it was before")
    end)
end)

TestRunner:test("a part of events: As a list, a row's own page, and that page's way back to the list (B1158)", function()
    local h = eventsHarness()
    run(h, function()
        local b = h.b
        ui:tap("As a list", h.openPart())
        TestRunner:assertEqual(ui:top(), nil, "the page is closed")
        TestRunner:assertEqual(b.menu.title .. " " .. #b.nav_stack, "Story Arc (3) 1")
        TestRunner:assertEqual(b.menu.item_table[3].text .. ": " .. b.menu.item_table[3].list_row.detail,
            "3. Ice: The cart goes through the ice with Gil Rook in it.")
        b.menu.item_table[3].callback()
        TestRunner:assertEqual(ui:top().title, "Story Arc · 3 of 3")
        TestRunner:assertEqual(table.concat(pageRows(ui:top()), " / "), "Chat about this / ← Story Arc | ◀ | ▶ | More…")
        back()
        TestRunner:assertEqual(ui:top(), nil)
        TestRunner:assertEqual(b.menu.title .. " " .. #b.nav_stack, "Story Arc (3) 1", "the list, not the page")
        -- an update has written the X-Ray anew under the page: the list is today's
        b:navigateBack()
        local page = h.openPart()
        b.xray_data = { type = "fiction", characters = {}, timeline = { { event = "A fourth thing.", chapter = "4" } } }
        ui:tap("As a list", page)
        TestRunner:assertEqual(b.menu.title, "Story Arc (1)")
    end)
end)

TestRunner:test("an event's own page: who is in it, no History and no connections whatever is picked (B1158)", function()
    -- every button there is, the connections as name buttons too, and a book with checkpoints
    local every = {}
    for i, id in ipairs(require("koassistant.core.constants").XRAY_ENTRY_BUTTON_IDS) do every[i] = id end
    local h = eventsHarness({ xray_entry_buttons = every, xray_entry_connections = "names" })
    ActionCache.getXrayLadderCount = function() return 2 end
    plugin.showFeaturePanel = function() end
    local ok, err = pcall(runTapping, h, function(tap)
        local b = h.b
        local arc = b.xray_data.timeline
        local nav = { items = arc, index = 1, category_key = "timeline", category_label = "Story Arc" }
        b:showItemDetail(arc[1], "timeline", arc[1].event, nil, nav)
        local page = ui:top()
        TestRunner:assertEqual(page.text, "1. The Gate: Tamsin Vael takes the orchard post from Gil Rook.\n\n"
            .. "Gil Rook stays on as her teacher.\n\nIn this event: Tamsin Vael, Old Marl, Gil Rook")
        local html = page.full_page.html
        TestRunner:assertTrue(html:find("<p>" .. a(1, "Gil Rook") .. " stays on as her teacher.</p><p><b>In this event:</b> "
            .. a(2, "Tamsin Vael") .. ", Old Marl, " .. a(3, "Gil Rook") .. "</p>", 1, true) ~= nil,
            "everybody the X-Ray has an entry for, named above or not: " .. html)
        TestRunner:assertEqual(tap(3).hit.name, "Gil Rook")
        TestRunner:assertEqual(table.concat(pageRows(page), " / "), "Chat about this | Illustrate… / ← Story Arc | ◀ | ▶ | More…",
            "only what does something for an event, none greyed out, and no names as buttons")
        local gear = page.full_page.gear_rows(function() end)
        TestRunner:assertEqual(#gear, 2, "nothing about how it offers its connections")
        ui:tap("More…", page)
        TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Rename…", "the one thing the page has no button for")
        ui:tapOutside()
        b:_dismissDetail(page)
        -- the second event names nobody
        b:showItemDetail(arc[2], "timeline", arc[2].event, nil, nav)
        TestRunner:assertEqual(ui:top().text, "1. The Gate: Gil Rook finds the salt line rising.")
        b:_dismissDetail(ui:top())
        -- the menu of a long press on its row in the list
        b:showCategoryItems(b:_partNow("timeline"))
        ui.stack = {}
        local held = ui:texts(b:_showEntryMenu(b.menu.item_table[1]))
        TestRunner:assertEqual(table.concat(held, " | "), "Chat about this | Illustrate… | Edit this entry: | Rename…")
        ui:tapOutside()
        -- an entry of the cast keeps all of it
        b:showItemDetail(h.tamsin, "characters", "Tamsin Vael", nil, h.nav)
        local cast = table.concat(pageRows(ui:top()), " / ")
        for _idx, want in ipairs({ "History", "Gil Rook | Oswin Tarr | Jory" }) do
            TestRunner:assertTrue(cast:find(want, 1, true) ~= nil, want .. " in: " .. cast)
        end
    end)
    ActionCache.getXrayLadderCount = function() return 0 end
    plugin.showFeaturePanel = nil
    if not ok then error(err, 0) end
end)

TestRunner:test("a chat about a part of events takes the whole part, and is a chat about a section (B1158)", function()
    local h = eventsHarness()
    local saved_dialogs, sent, text = package.loaded["koassistant.ui.dialogs"], nil, nil
    package.loaded["koassistant.ui.dialogs"] = { showChatGPTDialog = function(_ui, words, config) text, sent = words, config end }
    local ok, err = pcall(run, h, function()
        local page = h.openPart()
        ui:tap("Chat about this", page)
        TestRunner:assertTrue(UIManager:isWidgetShown(page), "the page stays under the chat")
        TestRunner:assertEqual(text, page.text, "every event goes along, under its chapter")
        TestRunner:assertTrue(sent.features._xray_context_prefix:find(
            'The following is the "Story Arc" section from the X-Ray of this work', 1, true) ~= nil,
            sent.features._xray_context_prefix)
        TestRunner:assertTrue(sent.features._xray_chat_context)
        TestRunner:assertEqual(type(sent.features._xray_chat_kinds), "table", "with what the X-Ray was built from")
        local described = page.describe_window()
        TestRunner:assertEqual(require("koassistant.ui.window_chat").where(described),
            'the "Story Arc" section of the X-Ray of this work')
        TestRunner:assertEqual(described.text, page.text)
    end)
    package.loaded["koassistant.ui.dialogs"] = saved_dialogs
    if not ok then error(err, 0) end
end)

TestRunner:test("a part of events drawn anew after an AI merge, at the same place; its X closes one page (B1158)", function()
    local h = eventsHarness()
    run(h, function()
        local b = h.b
        local page = h.openPart()
        function page:capturePlace() return { ratio = 0.5 } end
        local saved_reload = b.reloadLiveMain
        b.reloadLiveMain = function(self)
            table.insert(self.xray_data.timeline, { event = "The ice holds.", chapter = "4. Thaw" })
            return true
        end
        TestRunner:assertTrue(b:redrawLive(b.metadata.book_file))
        b.reloadLiveMain = saved_reload
        local anew = ui:top()
        TestRunner:assertTrue(anew ~= page and not UIManager:isWidgetShown(page))
        TestRunner:assertEqual(anew.title .. " " .. anew._initial_place.ratio, "Story Arc (4) 0.5")
        TestRunner:assertEqual(#ui.stack, 1, "one page, not two")
        TestRunner:assertEqual(#b.nav_stack, 0)
        -- the reader's own X: the browser is where it was, and stays open
        local closed
        b.menu.close_callback = function() closed = true end
        anew:onClose()
        TestRunner:assertEqual(ui:top(), nil)
        TestRunner:assertEqual(b.location, nil)
        TestRunner:assertTrue(not closed)
    end)
end)

TestRunner:test("more than four buttons make even rows; name buttons for a reader who asked for them", function()
    local h = connectionsHarness({ xray_entry_buttons = { "connections", "appearances", "chat", "wiki", "highlights" } })
    run(h, function()
        local b = h.b
        local rows = pageRows(h.page)
        TestRunner:assertEqual(rows[1], "Connections (3) | Mentions | Chat about this")
        TestRunner:assertEqual(rows[2], "AI Wiki | Highlights", "five: three and two")
        TestRunner:assertEqual(h.page.buttons_table[2][2].enabled, false, "no highlight names this entry: greyed out")
        TestRunner:assertEqual(#rows, 3)
        -- name buttons: as many boxes as the reader's number, the last one the list
        b:_dismissDetail(h.page)
        features.xray_entry_buttons = nil
        features.xray_entry_connections, features.xray_connection_buttons = "names", 2
        b:showItemDetail(h.tamsin, "characters", "Tamsin Vael", nil, h.nav)
        local page = ui:top()
        rows = pageRows(page)
        TestRunner:assertEqual(rows[2], "Gil Rook | All connections (3)…", table.concat(rows, " / "))
        TestRunner:assertEqual(rows[3], "← Cast | ◀ | ▶ | More…")
        -- (the window gives its rows one size of words, window_buttons.lua: a
        -- long name in this row makes no other row small)
        for i, row in ipairs(page.buttons_table) do
            TestRunner:assertEqual(row[1].koa_own_fit, i == 2 and true or nil, "row " .. i)
        end
        ui:tap("All connections (3)…", page)
        TestRunner:assertEqual(ui:top()[1].title, "Tamsin Vael: connections (3)", "the same popup")
        UIManager:close(ui:top())
        ui:tap("Gil Rook", page)
        TestRunner:assertEqual(ui:top().title, "Connections · 1 of 3")
        TestRunner:assertEqual(ui:top().buttons_table[#ui:top().buttons_table][1].text, "← Tamsin Vael")
        -- with room for every name there is no box for the list
        b:_dismissDetail(ui:top())
        features.xray_connection_buttons = nil
        b:showItemDetail(h.tamsin, "characters", "Tamsin Vael", nil, h.nav)
        TestRunner:assertEqual(pageRows(ui:top())[2], "Gil Rook | Oswin Tarr | Jory")
    end)
end)

print("")
print("  [A long press on an entry's row: its menu, without opening the entry (B918)]")

-- A category's list as the browser builds it, and the row of one entry
local function listWith(b, name)
    local _title, rows = b:_categoryPage({ key = "characters", label = "Cast", items = b.xray_data.characters })
    for _idx, row in ipairs(rows) do
        if row.entry_ref and row.entry_ref.title == name then return row, rows end
    end
    error("no row for " .. name)
end
TestRunner:test("a held row: the entry's menu, named after it, in the middle of the screen", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local b = browser(data, file)
    local held = listWith(b, "Gil Rook")
    TestRunner:assertTrue(held.entry_ref.item == entry(data, "characters", "Gil Rook"), "the row names its entry")
    TestRunner:assertEqual(held.entry_ref.nav_context.category_label, "Cast", "and the list the page would walk")
    ui.stack = {}
    local ok, err = pcall(withKeys, function()
        local menu = b:_showEntryMenu(held)
        TestRunner:assertTrue(menu ~= nil and ui:top() == menu, "a menu is shown")
        TestRunner:assertEqual(menu.title, "Gil Rook")
        TestRunner:assertTrue(menu.anchor == nil, "in the middle of the screen: it hangs from no row")
        local texts = table.concat(ui:texts(menu), " | ")
        for _idx, want in ipairs({ "Mentions by Chapter", "AI Wiki", "Chat about this", "Illustrate…",
                "Edit this entry:", "Names and matching…", "Merge with another entry…" }) do
            TestRunner:assertTrue(ui:has(want, menu), want .. " in: " .. texts)
        end
        TestRunner:assertTrue(not ui:has("Cancel", menu), "a tap outside closes it: no Cancel row")
        for _idx, row in ipairs(menu.buttons) do
            for _idx2, button in ipairs(row) do
                TestRunner:assertEqual(button.align, "left", tostring(button.text))
            end
        end
    end)
    if not ok then error(err, 0) end
end)

TestRunner:test("the page's More… and the held row's menu are one list", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local b = browser(data, file)
    local tamsin = entry(data, "characters", "Tamsin Vael")
    tamsin.connections = { "Gil Rook (taught her the knots)", "Oswin Tarr (rival)" }
    local ok, err = pcall(withKeys, function()
        local held = listWith(b, "Tamsin Vael")
        ui.stack = {}
        local on_list = ui:texts(b:_showEntryMenu(held))
        TestRunner:assertTrue(table.concat(on_list, " | "):find("List connections (2)…", 1, true) ~= nil,
            table.concat(on_list, " | "))
        -- a page that shows two of them as buttons: its More… has the others, in the same order
        ui.stack = {}
        b:_showEntityManagePopup(tamsin, "characters", "Tamsin Vael", nil, held.entry_ref.nav_context, nil, true,
            { connections = b:_connectionEntries(tamsin, "characters"),
              shown = { appearances = true, connections = true } })
        local on_page = ui:texts(ui:top())
        TestRunner:assertTrue(not ui:has("Cancel", ui:top()), "a tap outside closes it: no Cancel row")
        local rest = {}
        for _idx, text in ipairs(on_list) do
            if text ~= "Mentions by Chapter" and text ~= "List connections (2)…" then rest[#rest + 1] = text end
        end
        TestRunner:assertEqual(table.concat(on_page, " | "), table.concat(rest, " | "),
            "the same rows in the same order")
        TestRunner:assertEqual(#rest, #on_list - 2, "less the two the page shows")
    end)
    if not ok then error(err, 0) end
end)

TestRunner:test("List connections from a held row: the popup over the list, and a row's page closes onto the list", function()
    local h = connectionsHarness()
    run(h, function()
        local b = h.b
        -- the reader is on the category's list: no entry page over it
        b:_dismissDetail(h.page)
        TestRunner:assertEqual(ui:top(), nil, "the list alone")
        TestRunner:assertEqual(b.menu.title, "Cast (7)")
        local held = listWith(b, "Tamsin Vael")
        local menu = b:_showEntryMenu(held)
        TestRunner:assertTrue(ui:texts(menu)[1] ~= "Read the whole line", "a category's row is the name")
        ui:tap("List connections (3)…", menu)
        TestRunner:assertTrue(not UIManager:isWidgetShown(menu), "the menu closed first")
        local holder = ui:top()
        TestRunner:assertEqual(holder[1].title, "Tamsin Vael: connections (3)")
        TestRunner:assertEqual(#b.nav_stack, 1, "the list under it is the category's still")
        TestRunner:assertEqual(b.menu.title, "Cast (7)")
        -- a row: that entry's page over the list, the connections its carousel
        holder[1].item_table[1].callback()
        TestRunner:assertTrue(not UIManager:isWidgetShown(holder), "the popup closed")
        local target = ui:top()
        TestRunner:assertEqual(target.title, "Connections · 1 of 3")
        local fixed = target.buttons_table[#target.buttons_table]
        TestRunner:assertEqual(fixed[1].text, "←", "back names no entry: the list is underneath")
        fixed[1].callback()
        TestRunner:assertEqual(ui:top(), nil, "nothing over the list: the owner's page was never opened")
        TestRunner:assertEqual(b.menu.title, "Cast (7)")
        -- the popup's own close (its X, a tap outside): the popup alone goes
        menu = b:_showEntryMenu(held)
        ui:tap("List connections (3)…", menu)
        holder = ui:top()
        holder[1].close_callback()
        TestRunner:assertEqual(ui:top(), nil)
        TestRunner:assertEqual(#b.nav_stack, 1)
    end)
end)

TestRunner:test("Mentions by Chapter, AI Wiki and Chat about this from a held row come back to the list", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local b = browser(data, file)
    local gil = entry(data, "characters", "Gil Rook")
    local held = listWith(b, "Gil Rook")
    local saved_wiki = ActionCache.getWikiEntry
    local cached
    ActionCache.getWikiEntry = function() return cached end
    local seen = {}
    b.showItemDistribution = function(_self, item, cat, name, ctx) seen.dist = { item, cat, name, ctx } end
    b._showReaderRequired = function(_self, o) seen.reader = o end
    b.runWikiForItem = function(_self, ...) seen.run = { n = select("#", ...), ... } end
    b.showWikiViewer = function(_self, ...) seen.view = { n = select("#", ...), ... } end
    b.chatAboutItem = function(_self, detail, about) seen.chat = { text = detail.text, about = about } end
    local ok, err = pcall(function()
        -- no book open: the appearances need the reader
        ui.stack = {}
        ui:tap("Mentions by Chapter", b:_showEntryMenu(held))
        TestRunner:assertTrue(seen.dist == nil and seen.reader and seen.reader.item_name == "Gil Rook",
            "asked to open the book")
        -- the book open on page 40 of 300, with two highlights that name him
        b.ui = {
            document = { info = { has_pages = true, number_of_pages = 300 } },
            view = { state = { page = 40 } },
            annotation = { annotations = {
                { text = "Gil Rook was up a ladder.", drawer = "lighten", page = 12 },
                { text = "A row of salt-apples.", drawer = "lighten", page = 20 },
                { text = "Nobody had seen Gil Rook since.", drawer = "lighten", page = 200 },
            } },
        }
        ui.stack = {}
        local with_book = b:_showEntryMenu(held)
        TestRunner:assertTrue(ui:has("Your highlights (2)…", with_book), table.concat(ui:texts(with_book), " | "))
        ui:tap("Your highlights (2)…", with_book)
        TestRunner:assertEqual(ui:top().text, "> Gil Rook was up a ladder.\n\n> Nobody had seen Gil Rook since.",
            "every highlight that names him is shown on the device, the later one too")
        UIManager:close(ui:top())
        ui.stack = {}
        ui:tap("Mentions by Chapter", b:_showEntryMenu(held))
        TestRunner:assertTrue(seen.dist[1] == gil and seen.dist[3] == "Gil Rook", "the entry's appearances")
        TestRunner:assertTrue(seen.dist[4].from_list == true, "told it came from a list")
        TestRunner:assertTrue(seen.dist[4].nav_context == held.entry_ref.nav_context, "with the list's own walk")
        TestRunner:assertEqual(ui:top(), nil, "the menu closed")
        -- Chat about this with the book open: the highlights up to the page, never the later one (B917)
        ui.stack = {}
        ui:tap("Chat about this", b:_showEntryMenu(held))
        TestRunner:assertTrue(seen.chat.text:find("> Gil Rook was up a ladder.", 1, true) ~= nil, seen.chat.text)
        TestRunner:assertTrue(not seen.chat.text:find("Nobody had seen", 1, true), "the later highlight stays out")
        TestRunner:assertTrue(seen.chat.about.highlights ~= nil
            and seen.chat.text:sub(-#seen.chat.about.highlights.block) == seen.chat.about.highlights.block,
            "and the block is recorded with the chat")
        seen.chat = nil
        b.ui = nil
        -- AI Wiki: made from the list, then read from the list
        ui.stack = {}
        ui:tap("AI Wiki", b:_showEntryMenu(held))
        TestRunner:assertTrue(seen.run[1] == gil and seen.run.n == 6 and seen.run[6].from_list == true,
            "the run is told it came from a list")
        cached = { result = "A grafter." }
        ui.stack = {}
        local menu = b:_showEntryMenu(held)
        TestRunner:assertTrue(ui:has("View AI Wiki", menu) and not ui:has("AI Wiki", menu), "a saved one is viewed")
        ui:tap("View AI Wiki", menu)
        TestRunner:assertTrue(seen.view[3] == cached and seen.view[7].from_list == true and seen.view[8] == nil,
            "and so is the viewer; it is kept under his own name")
        -- Chat about this: what the page's own button hands over
        ui.stack = {}
        ui:tap("Chat about this", b:_showEntryMenu(held))
        TestRunner:assertEqual(seen.chat.about.name, "Gil Rook")
        TestRunner:assertEqual(seen.chat.about.category, "Cast", "the category by its label, as on the page")
        TestRunner:assertEqual(seen.chat.text, XrayParser.formatItemDetail(gil, "characters"), "the entry's full text")
    end)
    ActionCache.getWikiEntry = saved_wiki
    if not ok then error(err, 0) end
end)

TestRunner:test("an AI Wiki opened from a list leaves the list showing: no entry page after Delete or a new one", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local gil = entry(data, "characters", "Gil Rook")
    local had_viewer = package.loaded["koassistant.ui.chatgptviewer"]
    local had_dialogs = package.loaded["koassistant.ui.dialogs"]
    local saved_clear, saved_set, saved_get = ActionCache.clearWikiEntry, ActionCache.setWikiEntry, ActionCache.getWikiEntry
    local DataAccess = require("koassistant.ui.data_access")
    local saved_access = DataAccess.withAccess
    package.loaded["koassistant.ui.chatgptviewer"] = { new = function(_cls, o) o._widget = "wiki"; return o end,
        wikiExport = function() return {} end, wikiInfo = function() end }
    package.loaded["koassistant.ui.dialogs"] = {
        runTarget = function(_action, config) return { provider = config.provider } end,
        executeActionForResult = function(_action, _text, _ui, _config, _plugin, _bm, done) done("A grafter.", {}) end,
    }
    ActionCache.clearWikiEntry = function() end
    ActionCache.setWikiEntry = function() end
    ActionCache.getWikiEntry = function() return { result = "A grafter." } end
    DataAccess.withAccess = function(_plugin, _action, _opts, run) run({}) end
    local ok, err = pcall(function()
        for _idx, from_list in ipairs({ true, false }) do
            local b = browser(data, file)
            local opened = 0
            b.showItemDetail = function() opened = opened + 1 end
            local opts = from_list and { from_list = true } or nil
            local what = from_list and "from a list" or "from the entry's page"
            -- made: the viewer over the list, or over the entry's page opened again
            ui.stack = {}
            b:runWikiForItem(gil, "characters", "Gil Rook", nil, nil, opts)
            local viewer = ui:top()
            TestRunner:assertTrue(viewer and viewer._widget == "wiki", "the AI Wiki is shown, " .. what)
            TestRunner:assertEqual(opened, from_list and 0 or 1, "the entry's page under a new AI Wiki, " .. what)
            -- deleted
            opened = 0
            viewer.on_delete()
            TestRunner:assertEqual(opened, from_list and 0 or 1, "the entry's page after Delete, " .. what)
            -- made again from the viewer: the same way
            opened = 0
            viewer.on_regenerate()
            TestRunner:assertEqual(opened, from_list and 0 or 1, "the entry's page after Regenerate, " .. what)
        end
    end)
    package.loaded["koassistant.ui.chatgptviewer"] = had_viewer
    package.loaded["koassistant.ui.dialogs"] = had_dialogs
    ActionCache.clearWikiEntry, ActionCache.setWikiEntry, ActionCache.getWikiEntry = saved_clear, saved_set, saved_get
    DataAccess.withAccess = saved_access
    if not ok then error(err, 0) end
end)

TestRunner:test("an entry's AI Wiki is asked for as the reader set that action up on its page", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local gil = entry(data, "characters", "Gil Rook")
    local had_dialogs, had_service = package.loaded["koassistant.ui.dialogs"], plugin.action_service
    local DataAccess = require("koassistant.ui.data_access")
    local saved_access = DataAccess.withAccess
    local judged, ran
    package.loaded["koassistant.ui.dialogs"] = {
        runTarget = function(action, config) judged = action; return { provider = config.provider } end,
        executeActionForResult = function(action) ran = action end,
    }
    DataAccess.withAccess = function(_plugin, _action, _opts, run) run({}) end
    local ok, err = pcall(function()
        plugin.action_service = nil
        browser(data, file):runWikiForItem(gil, "characters", "Gil Rook")
        TestRunner:assertEqual(ran.id, "wiki", "as it ships where nothing else is known")
        local theirs = { id = "wiki", text = "AI Wiki", context = "highlight", prompt = "Who was {highlighted_text}?" }
        plugin.action_service = { getAction = function(_self, _context, id) return id == "wiki" and theirs or nil end }
        browser(data, file):runWikiForItem(gil, "characters", "Gil Rook")
        TestRunner:assertTrue(ran == theirs and judged == theirs, "their prompt, and the question names their model")
    end)
    package.loaded["koassistant.ui.dialogs"], plugin.action_service = had_dialogs, had_service
    DataAccess.withAccess = saved_access
    if not ok then error(err, 0) end
end)

TestRunner:test("an AI Wiki made before an update named the entry anew is shown, and replaced once a new one is saved (B579)", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local gil = entry(data, "characters", "Gil Rook")
    gil.aliases = { "the grafter" }
    local key = ActionCache.WIKI_PREFIX .. "characters:"
    local kept = { [key .. "the grafter"] = { result = "Grafting is an old craft.", timestamp = 1 } }
    local had_viewer = package.loaded["koassistant.ui.chatgptviewer"]
    local had_dialogs = package.loaded["koassistant.ui.dialogs"]
    local DataAccess = require("koassistant.ui.data_access")
    local saved = { access = DataAccess.withAccess }
    for _idx, name in ipairs({ "getWikiEntry", "clearWikiEntry", "setWikiEntry" }) do saved[name] = ActionCache[name] end
    package.loaded["koassistant.ui.chatgptviewer"] = { new = function(_cls, o) o._widget = "wiki"; return o end,
        wikiExport = function() return {} end, wikiInfo = function() end }
    local answer
    package.loaded["koassistant.ui.dialogs"] = {
        runTarget = function(_action, config) return { provider = config.provider } end,
        executeActionForResult = function(_action, _text, _ui, _config, _plugin, _bm, done)
            if answer then done(answer, {}) else done(nil, "No response received") end
        end,
        showRequestError = saysWhy,
    }
    -- (the book's file, in memory; whose an older one is: the parser's own rule)
    ActionCache.getWikiEntry = function(_file, cat, name, of, item)
        local own = kept[key .. name]
        if own then return own, name end
        if not of then return nil end
        local names = {}
        for k in pairs(kept) do names[k:sub(#key + 1)] = true end
        local older = (XrayParser.ownersOf(of, names)[item] or {})[1]
        return older and kept[ActionCache.WIKI_PREFIX .. cat .. ":" .. older], older
    end
    ActionCache.clearWikiEntry = function(_file, cat, name) kept[ActionCache.WIKI_PREFIX .. cat .. ":" .. name] = nil end
    ActionCache.setWikiEntry = function(_file, cat, name, result)
        kept[ActionCache.WIKI_PREFIX .. cat .. ":" .. name] = { result = result, timestamp = 2 }
        return true
    end
    DataAccess.withAccess = function(_plugin, _action, _opts, run) run({}) end
    local ok, err = pcall(function()
        local b = browser(data, file)
        b.showItemDetail = function() end
        ui.stack = {}
        ui:tap("View AI Wiki", b:_showEntryMenu(listWith(b, "Gil Rook")))
        TestRunner:assertEqual(ui:top().text, "Grafting is an old craft.")
        TestRunner:assertTrue(ui:top().title:find("^AI Wiki: Gil Rook ") ~= nil, "under the name he has now: " .. ui:top().title)
        -- a new one that fails leaves it; one that is saved takes its place
        ui:top().on_regenerate()
        TestRunner:assertTrue(kept[key .. "the grafter"] ~= nil and kept[key .. "Gil Rook"] == nil, "no answer: kept")
        answer = "Grafting, newly told."
        ui.stack = {}
        b:runWikiForItem(gil, "characters", "Gil Rook")
        TestRunner:assertTrue(kept[key .. "the grafter"] == nil, "the older one gone")
        TestRunner:assertEqual(kept[key .. "Gil Rook"].result, "Grafting, newly told.")
        -- Delete takes the one that is shown
        kept = { [key .. "the grafter"] = { result = "Grafting is an old craft.", timestamp = 1 } }
        ui.stack = {}
        ui:tap("View AI Wiki", b:_showEntryMenu(listWith(b, "Gil Rook")))
        ui:top().on_delete()
        TestRunner:assertEqual(next(kept), nil)
    end)
    package.loaded["koassistant.ui.chatgptviewer"] = had_viewer
    package.loaded["koassistant.ui.dialogs"] = had_dialogs
    for _idx, name in ipairs({ "getWikiEntry", "clearWikiEntry", "setWikiEntry" }) do ActionCache[name] = saved[name] end
    DataAccess.withAccess = saved.access
    if not ok then error(err, 0) end
end)

TestRunner:test("an AI Wiki made in a version ahead of the reader stays with that view (B592)", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local gil = entry(data, "characters", "Gil Rook")
    local had_viewer = package.loaded["koassistant.ui.chatgptviewer"]
    local had_dialogs = package.loaded["koassistant.ui.dialogs"]
    local saved_clear, saved_set, saved_get = ActionCache.clearWikiEntry, ActionCache.setWikiEntry, ActionCache.getWikiEntry
    local saved_live, saved_ds = ActionCache.getXrayCache, SDS.resolve
    local DataAccess = require("koassistant.ui.data_access")
    local saved_access = DataAccess.withAccess
    package.loaded["koassistant.ui.chatgptviewer"] = { new = function(_cls, o) o._widget = "wiki"; return o end,
        wikiExport = function() return {} end, wikiInfo = function() end }
    local n = 0
    package.loaded["koassistant.ui.dialogs"] = {
        runTarget = function(_action, config) return { provider = config.provider } end,
        executeActionForResult = function(_action, _text, _ui, _config, _plugin, _bm, done)
            n = n + 1
            done("Answer " .. n, { model = "mock-model" })
        end,
    }
    -- what the book keeps: the entry's name to its AI Wiki
    local book = {}
    ActionCache.setWikiEntry = function(_f, _cat, name, result) book[name] = { result = result, timestamp = 5 } end
    ActionCache.getWikiEntry = function(_f, _cat, name) return book[name] end
    ActionCache.clearWikiEntry = function(_f, _cat, name) book[name] = nil end
    ActionCache.getXrayCache = function() return { progress_decimal = 0.28, result = "{}" } end
    SDS.resolve = function()
        return { readSetting = function(_self, key) return key == "percent_finished" and 0.28 or nil end }
    end
    DataAccess.withAccess = function(_plugin, _action, _opts, run) run({}) end
    -- the view of a version that reaches this far (nil: the reader's own X-Ray)
    local function view(at)
        local b = browser(data, file)
        b.showItemDetail = function() end
        if at then
            b.metadata.checkpoint, b.metadata.checkpoint_data = true, { progress_decimal = at, timestamp = 9, result = "{}" }
        end
        return b
    end
    local function make(b)
        ui.stack = {}
        b:runWikiForItem(gil, "characters", "Gil Rook")
        for i = #ui.stack, 1, -1 do
            if ui.stack[i]._widget == "wiki" then return ui.stack[i] end
        end
    end
    local function says() return tostring(ui:top().text) end
    local ok, err = pcall(function()
        -- a version ahead: nothing is saved with the book, the view has it
        local ahead = view(0.67)
        local win = make(ahead)
        TestRunner:assertEqual(win.title, "AI Wiki: Gil Rook · not saved")
        TestRunner:assertEqual(says(), "Not saved: made from a version beyond your position.")
        TestRunner:assertTrue(win.on_delete == nil and win.on_regenerate ~= nil, "nothing to delete, another one can be made")
        TestRunner:assertTrue(next(book) == nil, "the book keeps nothing")
        TestRunner:assertEqual((ahead:_entryWiki("characters", "Gil Rook") or {}).result, "Answer 1", "this view shows it again")
        TestRunner:assertEqual((ahead:_entryWiki("characters", "Gil Rook") or {}).model, "mock-model")
        TestRunner:assertTrue(view(0.67):_entryWiki("characters", "Gil Rook") == nil, "the version opened anew has none")
        TestRunner:assertTrue(view():_entryWiki("characters", "Gil Rook") == nil, "nor has the reader's own X-Ray")
        -- the reader's own, and a version they have read up to: saved as ever
        win = make(view())
        TestRunner:assertTrue(win.title:find("not saved", 1, true) == nil and win.on_delete ~= nil, win.title)
        TestRunner:assertEqual(book["Gil Rook"].result, "Answer 2")
        make(view(0.28))
        TestRunner:assertEqual(book["Gil Rook"].result, "Answer 3")
        -- a new one made in the version ahead leaves the saved one alone
        ahead = view(0.67)
        TestRunner:assertEqual(ahead:_entryWiki("characters", "Gil Rook").result, "Answer 3", "the saved one is shown there")
        make(ahead)
        TestRunner:assertEqual(book["Gil Rook"].result, "Answer 3")
        TestRunner:assertEqual(ahead:_entryWiki("characters", "Gil Rook").result, "Answer 4")
        -- without spoiler protection every version's is saved
        features.spoiler_free_chat = false
        make(view(0.67))
        TestRunner:assertEqual(book["Gil Rook"].result, "Answer 5")
    end)
    features.spoiler_free_chat = nil
    package.loaded["koassistant.ui.chatgptviewer"] = had_viewer
    package.loaded["koassistant.ui.dialogs"] = had_dialogs
    ActionCache.clearWikiEntry, ActionCache.setWikiEntry, ActionCache.getWikiEntry = saved_clear, saved_set, saved_get
    ActionCache.getXrayCache, SDS.resolve = saved_live, saved_ds
    DataAccess.withAccess = saved_access
    if not ok then error(err, 0) end
end)

TestRunner:test("an AI Wiki that was cut off is shown and never kept: the saved one stays (B1029)", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local gil = entry(data, "characters", "Gil Rook")
    local RP = require("koassistant.api.response_parser")
    local had_viewer = package.loaded["koassistant.ui.chatgptviewer"]
    local had_dialogs = package.loaded["koassistant.ui.dialogs"]
    local DataAccess = require("koassistant.ui.data_access")
    local saved = { access = DataAccess.withAccess }
    for _idx, name in ipairs({ "getWikiEntry", "clearWikiEntry", "setWikiEntry" }) do saved[name] = ActionCache[name] end
    package.loaded["koassistant.ui.chatgptviewer"] = { new = function(_cls, o) o._widget = "wiki"; return o end,
        wikiExport = function() return {} end, wikiInfo = function() end }
    local answer
    package.loaded["koassistant.ui.dialogs"] = {
        runTarget = function(_action, config) return { provider = config.provider } end,
        executeActionForResult = function(action, _text, _ui, _config, _plugin, _bm, done)
            done(handedOver(answer, action))
        end,
    }
    local book = { ["Gil Rook"] = { result = "Grafting is an old craft.", timestamp = 1 } }
    ActionCache.setWikiEntry = function(_f, _cat, name, result) book[name] = { result = result, timestamp = 2 } return true end
    ActionCache.getWikiEntry = function(_f, _cat, name) return book[name], book[name] and name end
    ActionCache.clearWikiEntry = function(_f, _cat, name) book[name] = nil end
    DataAccess.withAccess = function(_plugin, _action, _opts, run) run({}) end
    local function make(b, text)
        answer = text
        ui.stack = {}
        b:runWikiForItem(gil, "characters", "Gil Rook")
        for i = #ui.stack, 1, -1 do
            if ui.stack[i]._widget == "wiki" then return ui.stack[i] end
        end
    end
    local ok, err = pcall(function()
        for _idx, cut in ipairs({
            { RP.TRUNCATION_NOTICE, "Nothing was saved: the answer was cut off at its length limit." },
            { RP.interruptedNotice("The model is overloaded."), "Nothing was saved: The model is overloaded." },
        }) do
            for _k, ahead in ipairs({ false, true }) do
                local what = cut[2] .. (ahead and " (in the view of a version ahead)" or "")
                local b = browser(data, file)
                b.showItemDetail = function() end
                b._viewsVersionAhead = function() return ahead end
                local win = make(b, "Grafting is an o" .. cut[1])
                TestRunner:assertEqual(win.title, "AI Wiki: Gil Rook · not saved", what)
                TestRunner:assertEqual(win.text, "Grafting is an o" .. cut[1], what)
                TestRunner:assertTrue(win.on_delete == nil and win.on_regenerate ~= nil,
                    "nothing to delete, another one can be made: " .. what)
                TestRunner:assertEqual(ui:top().text, cut[2])
                TestRunner:assertEqual(book["Gil Rook"].result, "Grafting is an old craft.", "the saved one: " .. what)
                TestRunner:assertEqual(b:_entryWiki("characters", "Gil Rook").result, "Grafting is an old craft.",
                    "and the entry shows it: " .. what)
            end
        end
        -- made again from the window of the half one, whole this time
        local b = browser(data, file)
        b.showItemDetail = function() end
        local win = make(b, "Grafting is an o" .. RP.TRUNCATION_NOTICE)
        answer = "Grafting, newly told."
        ui.stack = {}
        win.on_regenerate()
        TestRunner:assertEqual(book["Gil Rook"].result, "Grafting, newly told.", "a whole one is kept, as ever")
        TestRunner:assertTrue(ui:top().title:find("not saved", 1, true) == nil and ui:top().on_delete ~= nil, ui:top().title)
    end)
    package.loaded["koassistant.ui.chatgptviewer"] = had_viewer
    package.loaded["koassistant.ui.dialogs"] = had_dialogs
    for _idx, name in ipairs({ "getWikiEntry", "clearWikiEntry", "setWikiEntry" }) do ActionCache[name] = saved[name] end
    DataAccess.withAccess = saved.access
    if not ok then error(err, 0) end
end)

TestRunner:test("an AI Wiki that brings nothing says why, and the reader is where they were (B1032)", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local gil = entry(data, "characters", "Gil Rook")
    local RP = require("koassistant.api.response_parser")
    local had_viewer = package.loaded["koassistant.ui.chatgptviewer"]
    local had_dialogs = package.loaded["koassistant.ui.dialogs"]
    local DataAccess = require("koassistant.ui.data_access")
    local saved = { access = DataAccess.withAccess }
    for _idx, name in ipairs({ "getWikiEntry", "clearWikiEntry", "setWikiEntry" }) do saved[name] = ActionCache[name] end
    package.loaded["koassistant.ui.chatgptviewer"] = { new = function(_cls, o) o._widget = "wiki"; return o end,
        wikiExport = function() return {} end, wikiInfo = function() end }
    local answer, why
    package.loaded["koassistant.ui.dialogs"] = {
        runTarget = function(_action, config) return { provider = config.provider } end,
        executeActionForResult = function(action, _text, _ui, _config, _plugin, _bm, done)
            if answer then done(handedOver(answer, action)) else done(nil, why) end
        end,
        showRequestError = saysWhy,
    }
    ActionCache.getWikiEntry = function() return nil end
    ActionCache.setWikiEntry = function() return true end
    local cancel
    DataAccess.withAccess = function(_plugin, _action, opts, run)
        if cancel then return opts.on_cancel and opts.on_cancel() end
        run({})
    end
    local WHY = "HTTP 503: The model is overloaded. Please try again later."
    local ok, err = pcall(function()
        for _idx, from_list in ipairs({ true, false }) do
            local b = browser(data, file)
            b._viewsVersionAhead = function() return false end
            local opened = 0
            b.showItemDetail = function() opened = opened + 1 end
            local opts = from_list and { from_list = true } or nil
            local what = from_list and "from a list" or "from the entry's page"
            -- the entry's page is on screen while the request runs
            local page = { _widget = "page", closed = 0, capturePlace = function() end }
            function page:onClose() self.closed = self.closed + 1 UIManager:close(self) end
            local function run()
                ui.stack = {}
                if not from_list then
                    b._detail_viewer = page
                    UIManager:show(page)
                end
                b:runWikiForItem(gil, "characters", "Gil Rook", nil, nil, opts)
            end
            answer, why = nil, WHY
            run()
            TestRunner:assertEqual(ui:top().text, "Error: " .. WHY, what)
            TestRunner:assertEqual(ui:top().timeout, nil, "until it is tapped, " .. what)
            UIManager:close(ui:top())
            TestRunner:assertTrue(ui:top() == (not from_list and page or nil), "under it what was there, " .. what)
            TestRunner:assertEqual(opened + page.closed, 0, "never closed or opened again, " .. what)
            why = "Request cancelled by user."
            run()
            TestRunner:assertEqual(ui:top().timeout, 3, "the reader's own cancel passes by itself, " .. what)
            TestRunner:assertEqual(opened + page.closed, 0, what)
            -- made again from its window: one that is not saved, since a cut-off
            -- one is kept nowhere. Its window closed at the tap and comes back
            answer = "Grafting is an o" .. RP.TRUNCATION_NOTICE
            run()
            local win
            for i = #ui.stack, 1, -1 do
                if ui.stack[i]._widget == "wiki" then win = win or ui.stack[i] end
            end
            TestRunner:assertEqual(win.title, "AI Wiki: Gil Rook · not saved")
            for _k, way in ipairs({ "refused", "cancelled at the question" }) do
                ui.stack = {}
                answer, why, cancel = nil, WHY, way ~= "refused"
                win.on_regenerate()
                if not cancel then
                    TestRunner:assertEqual(ui:top().text, "Error: " .. WHY, way .. ", " .. what)
                    UIManager:close(ui:top())
                end
                TestRunner:assertEqual(#ui.stack, 1, "its window and no second notice, " .. way .. ", " .. what)
                TestRunner:assertEqual(ui:top().title .. ": " .. ui:top().text, win.title .. ": " .. win.text)
                TestRunner:assertTrue(ui:top().on_regenerate ~= nil, "it can be made again from there")
            end
            cancel = nil
        end
    end)
    package.loaded["koassistant.ui.chatgptviewer"] = had_viewer
    package.loaded["koassistant.ui.dialogs"] = had_dialogs
    for _idx, name in ipairs({ "getWikiEntry", "clearWikiEntry", "setWikiEntry" }) do ActionCache[name] = saved[name] end
    DataAccess.withAccess = saved.access
    if not ok then error(err, 0) end
end)

TestRunner:test("Names and matching from a held row keeps the list: no entry page opens under the names screen", function()
    local h = namesHarness()
    local ok, err = pcall(function()
        local b = h.b
        -- the entry's page as the browser opens it: a window, and the field
        -- that outlives it
        local opened, dismissed, rebuilt = 0, {}, {}
        b.showItemDetail = function(self, item, cat, _title, _source, _nav, place)
            opened = opened + 1
            local page = { _widget = "page", name = XrayParser.getItemName(item, cat), place = place,
                capturePlace = function() return { ratio = 0.3 } end }
            self._detail_viewer = page
            UIManager:show(page)
        end
        -- (closed as the browser closes it from a flow of its own: the page it
        -- is handed, or nothing when no page is on screen)
        b._dismissDetail = function(_self, viewer)
            dismissed[#dismissed + 1] = viewer or false
            if viewer then UIManager:close(viewer) end
        end
        b._rebuildToDetail = function(_self, _cat, name) rebuilt[#rebuilt + 1] = name end
        local function page()
            for _idx, w in ipairs(ui.stack) do
                if w._widget == "page" then return w end
            end
            return nil
        end
        local function fromList(name)
            ui.stack = {}
            ui:tap("Names and matching…", b:_showEntryMenu(listWith(b, name)))
            return ui:top()
        end

        -- from a list: the names screen over the list, and it stays so
        local names = fromList("Gil Rook")
        TestRunner:assertEqual(names.title, "Names of \"Gil Rook\"")
        TestRunner:assertEqual(#ui.stack, 1, "the names screen alone over the list")
        ui:tap("Add a name…")
        ui:type("the pruner")
        ui:tap("Add")
        TestRunner:assertEqual(h.store()["Gil Rook"].add[1], "the pruner", "the name is written")
        TestRunner:assertEqual(ui:top().title, "Names of \"Gil Rook\"", "the names screen again")
        TestRunner:assertTrue(ui:has("the pruner · added by you · matched"), rowsOf())
        TestRunner:assertTrue(opened == 0 and page() == nil, "a name added: no entry page under it")
        ui:tap("the grafter · from the AI · matched")
        ui:tap("○ " .. NOT_MATCHED)
        TestRunner:assertTrue(ui:has("● " .. NOT_MATCHED), "the choice stays open, the mark moved: " .. rowsOf())
        TestRunner:assertTrue(opened == 0 and page() == nil, "a name's matching changed: no entry page")
        ui:tap("Back")
        ui:tap("the pruner · added by you · matched")
        ui:tap("Delete")
        TestRunner:assertTrue(not ui:has("the pruner · added by you · matched"), rowsOf())
        TestRunner:assertTrue(opened == 0 and page() == nil, "an added name deleted: no entry page")
        ui:tap("Reset to the AI's names")
        ui:tap("Reset")
        TestRunner:assertEqual(ui:top().title, "Names of \"Gil Rook\"", "after Reset the names screen again")
        TestRunner:assertTrue(h.store()["Gil Rook"] == nil, "the record cleared")
        TestRunner:assertTrue(opened == 0 and page() == nil, "Reset: no entry page")
        ui:tap("Close")
        -- (the recorder keeps the notices and the answered question)
        for _idx, w in ipairs(ui.stack) do
            TestRunner:assertTrue(w._widget == "ui/widget/notification" or w._widget == "ui/widget/confirmbox",
                "closed: no names screen and no entry page are left over the list (" .. tostring(w._widget) .. ")")
        end

        -- from the entry's page: the page is drawn again under the names screen
        ui.stack = {}
        local gil = entry(b.xray_data, "characters", "Gil Rook")
        b:showItemDetail(gil, "characters")
        local first = page()
        b:editSearchTerms(gil, "characters", "Gil Rook")
        ui:tap("Add a name…")
        ui:type("the pruner")
        ui:tap("Add")
        TestRunner:assertEqual(opened, 2, "from the page: the page is opened again")
        TestRunner:assertTrue(page() ~= nil and page() ~= first and not UIManager:isWidgetShown(first),
            "the new page in place of the old one")
        TestRunner:assertTrue(#dismissed == 1 and dismissed[1] == first,
            "the old page goes through the page's own close, which puts the browser's place back (B944)")
        TestRunner:assertEqual(page().place.ratio, 0.3, "where the reader was in its text")
        TestRunner:assertEqual(ui:top().title, "Names of \"Gil Rook\"", "with the names screen over it")

        -- the page closed by the reader: the field still names it, and a
        -- change from a list opens no page and closes nothing
        ui:tap("Close")
        UIManager:close(page())
        TestRunner:assertTrue(b._detail_viewer ~= nil and page() == nil, "the page is gone, the field is not")
        fromList("Gil Rook")
        ui:tap("the grafter · from the AI · matched")
        ui:tap("○ " .. NOT_MATCHED)
        TestRunner:assertTrue(opened == 2 and page() == nil, "a page closed earlier is not opened again")
        ui:tap("Back")

        -- a rename from a list is handed no page to close, and ends as it
        -- does from the page: the browser rebuilt onto the renamed entry
        local before = #dismissed
        ui:tap("Gil Rook · main name · any case (automatic)")
        ui:tap("Rename…")
        ui:type("Gil Rookwood")
        ui:tap("Rename")
        TestRunner:assertTrue(#dismissed == before + 1 and dismissed[#dismissed] == false,
            "no page of an earlier visit is closed")
        TestRunner:assertEqual(rebuilt[1], "Gil Rookwood", "the browser shows the renamed entry")
        TestRunner:assertEqual(ui:top().title, "Names of \"Gil Rookwood\"")
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("the list hands a held row to the entry's menu, and takes no hold on any other row", function()
    -- The hook the browser puts on its list, cut from the source and run
    local path = debug.getinfo(1, "S").source:match("@?(.*)"):gsub("tests/unit/[^/]+$", "")
        .. "koassistant/xray/xray_browser.lua"
    local fh = assert(io.open(path, "r"))
    local src = fh:read("*a")
    fh:close()
    local hook = src:match("self%.menu%.onMenuHold = (function%(_menu, held%).-\n    end)\n")
    TestRunner:assertTrue(hook ~= nil, "the browser's list takes a hold")
    local shown = {}
    local self_ref = { _showEntryMenu = function(_self, row) shown[#shown + 1] = row end }
    local onMenuHold = assert((loadstring or load)("local self_ref = ...; return " .. hook))(self_ref)
    local entry_row = { text = "Gil Rook", entry_ref = { title = "Gil Rook" } }
    TestRunner:assertEqual(onMenuHold({}, entry_row), true, "the hold is taken")
    TestRunner:assertTrue(#shown == 1 and shown[1] == entry_row, "an entry's row: its menu")
    TestRunner:assertEqual(onMenuHold({}, { text = "Cast (7)" }), true)
    TestRunner:assertEqual(onMenuHold({}, nil), true)
    TestRunner:assertEqual(#shown, 1, "a category's row, a heading, nothing: no menu")
    -- every list of this book's entries builds its rows through entryRow
    local _n, built = src:gsub("entryRow%(self_ref, ", "")
    TestRunner:assertEqual(built, 5, "the builder itself and the four lists (a new list of entries: one more)")
end)

print("")
print("  [The menu's settings rows (B942)]")

TestRunner:test("the menu ends with the page's settings, X-Ray Settings… and Quick Settings under one double line", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local b = browser(data, file)
    local panels, lists, calls = {}, {}, {}
    local saved_popup = plugin.showQuickSettingsPopup
    plugin.onKOAssistantAISettings = function() end
    plugin.showFeaturePanel = function(_self, id, opts) panels[#panels + 1] = { id = id, opts = opts } end
    plugin.showQuickSettingsPopup = function(_self, title, items, _close_on_select, on_close)
        lists[#lists + 1] = { title = title, items = items, on_close = on_close }
    end
    b._unwindToRoot = function() calls[#calls + 1] = "root" end
    b.showCategoryItems = function(_self, cat) calls[#calls + 1] = "open " .. tostring(cat.key) end
    local function menuOf()
        ui.stack = {}
        b:_openOptionsDialog({ {{ text = "Info" }} }, function() end, { {{ text = "Entries from other books: X…" }} })
        local menu, out = ui:top(), {}
        for _idx, row in ipairs(menu.buttons) do out[#out + 1] = row[1] and row[1].text or "==" end
        return table.concat(out, " | "), menu
    end
    local function tap(menu, text)
        for _idx, row in ipairs(menu.buttons) do
            if row[1] and row[1].text == text then return row[1].callback() end
        end
        error("no row " .. text)
    end
    local ok, err = pcall(function()
        -- the first page: no list of entries on it
        local texts, menu = menuOf()
        TestRunner:assertEqual(texts, "Info | Open Book | == | Entries from other books: X… | X-Ray Settings… | Quick Settings")
        tap(menu, "X-Ray Settings…")
        TestRunner:assertEqual(panels[1].id, "xray_settings_menu")
        TestRunner:assertEqual(panels[1].opts.file, file, "the panel is this book's")
        panels[1].opts.on_close()
        TestRunner:assertEqual(#calls, 0, "nothing changed: the page stays")
        -- a category's page: how its list shows the entries, the Settings row itself
        b.nav_stack = { {} }
        b.location = { category_key = "characters", category_label = "Cast" }
        texts, menu = menuOf()
        TestRunner:assertEqual(texts,
            "Info | Open Book | == | Entries from other books: X… | Entry Lists: Roomy ▾ | X-Ray Settings… | Quick Settings")
        tap(menu, "Entry Lists: Roomy ▾")
        TestRunner:assertEqual(lists[1].title, "Entry Lists")
        lists[1].on_close()
        TestRunner:assertEqual(#calls, 0, "the list closed with no pick: the page stays")
        features.xray_entry_lists = "compact"
        lists[1].on_close()
        TestRunner:assertEqual(table.concat(calls, ", "), "root, open characters",
            "a new look: the category is opened again from the first page")
        -- the same after the panel, where the look is a row too
        calls = {}
        texts, menu = menuOf()
        TestRunner:assertTrue(texts:find("Entry Lists: Compact ▾", 1, true) ~= nil, texts)
        tap(menu, "X-Ray Settings…")
        features.xray_entry_lists = "names"
        panels[#panels].opts.on_close()
        TestRunner:assertEqual(table.concat(calls, ", "), "root, open characters")
        -- a deeper page (a list of connections): the row is not offered, and a
        -- look picked in the panel shows from the next list
        calls = {}
        b.nav_stack = { {}, {} }
        texts, menu = menuOf()
        TestRunner:assertTrue(texts:find("Entry Lists", 1, true) == nil, texts)
        tap(menu, "X-Ray Settings…")
        features.xray_entry_lists = "roomy"
        panels[#panels].opts.on_close()
        TestRunner:assertEqual(#calls, 0)
    end)
    features.xray_entry_lists = nil
    plugin.onKOAssistantAISettings, plugin.showFeaturePanel = nil, nil
    plugin.showQuickSettingsPopup = saved_popup
    if not ok then error(err, 0) end
end)

print("")
print("  [An entry's history, one step at a time (B943)]")

-- A stored version's line for an entry, as the window is handed it
local function hrow(cov, text, more)
    local r = { cov = cov, ts = cov * 100, text = text }
    for k, v in pairs(more or {}) do r[k] = v end
    return r
end
-- The steps in words: text, where the step ends, since when the text read so
local function stepsWords(steps)
    local out = {}
    for _idx, s in ipairs(steps) do
        local words = { s.text, tostring(math.floor(s.cov * 100 + 0.5)),
            s.since.intro and "intro" or tostring(math.floor(s.since.cov * 100 + 0.5)) }
        if s.intro then words[#words + 1] = "is-intro" end
        if s.complete then words[#words + 1] = "whole" end
        if s.installed then words[#words + 1] = "now" end
        if s.ahead then words[#words + 1] = "ahead" end
        out[#out + 1] = table.concat(words, ":")
    end
    return table.concat(out, " | ")
end
-- Seven stored versions in no order: the introduction, two checkpoints with
-- one text (the reader's X-Ray is a copy of the second), two with another,
-- and the whole book
local function sevenRows()
    return {
        hrow(0.6, "B"), hrow(0, "I", { intro = true }), hrow(1, "C", { complete = true }), hrow(0.4, "A"),
        hrow(0.2, "A"), hrow(0.4, "A", { installed = true }), hrow(0.8, "B"),
    }
end

TestRunner:test("the steps: versions with one text are one step, named by the last of them", function()
    local rows = sevenRows()
    local steps, start = XrayBrowser.historySteps(rows, nil)
    TestRunner:assertEqual(stepsWords(steps), "I:0:intro:is-intro | A:40:20:now | B:80:60 | C:100:100:whole")
    TestRunner:assertEqual(start, 2, "it opens on the reader's own X-Ray")
    TestRunner:assertEqual(#rows, 7, "the rows are the caller's: left as they were")
    TestRunner:assertEqual(rows[1].text .. rows[1].cov, "B0.6")
end)

TestRunner:test("the steps under protection: what lies past the reader's place is marked, and no step reaches across", function()
    local steps, start = XrayBrowser.historySteps(sevenRows(), 0.45)
    TestRunner:assertEqual(stepsWords(steps),
        "I:0:intro:is-intro | A:40:20:now | B:80:60:ahead | C:100:100:whole:ahead")
    TestRunner:assertEqual(start, 2)
    -- a text that stays the same past the reader's place: its later part is a
    -- step of its own (the first one says nothing about what lies ahead)
    steps, start = XrayBrowser.historySteps({ hrow(0.2, "A"), hrow(0.4, "A"), hrow(0.4, "A", { installed = true }),
        hrow(0.6, "A"), hrow(0.8, "B") }, 0.4)
    TestRunner:assertEqual(stepsWords(steps), "A:40:20:now | A:60:20:ahead | B:80:80:ahead")
    TestRunner:assertEqual(start, 1)
    -- every version that knows the entry is ahead: no step to open on
    steps, start = XrayBrowser.historySteps({ hrow(0.6, "B"), hrow(0.8, "B") }, 0.3)
    TestRunner:assertEqual(stepsWords(steps), "B:80:60:ahead")
    TestRunner:assertEqual(start, 0)
    -- no X-Ray of the reader's own among them: the last step before the place
    steps, start = XrayBrowser.historySteps({ hrow(0.1, "X"), hrow(0.2, "A"), hrow(0.6, "B") }, 0.3)
    TestRunner:assertEqual(start, 2)
end)

TestRunner:test("the steps: the reader's X-Ray stands for the checkpoint it was copied from", function()
    -- (its text differs once the reader changed it: one step, the reader's)
    local steps = XrayBrowser.historySteps({ hrow(0.2, "A"), hrow(0.4, "A"),
        hrow(0.4, "A, as the reader changed it", { installed = true }) }, nil)
    TestRunner:assertEqual(stepsWords(steps), "A:20:20 | A, as the reader changed it:40:40:now")
    -- whichever of the two sorts first
    steps = XrayBrowser.historySteps({ hrow(0.4, "A", { chapter = "Chapter 5" }),
        hrow(0.3999, "A, changed", { installed = true }) }, nil)
    TestRunner:assertEqual(stepsWords(steps), "A, changed:40:40:now")
    TestRunner:assertEqual(steps[1].chapter, "Chapter 5", "the checkpoint's chapter stays with it")
    -- the introduction carried on unchanged: a step that ends later, since the introduction
    steps = XrayBrowser.historySteps({ hrow(0, "P", { intro = true }), hrow(0.2, "P"),
        hrow(0.2, "P", { installed = true }) }, nil)
    TestRunner:assertEqual(stepsWords(steps), "P:20:intro:now")
end)

-- What a step's page says, as text
local function said(page) return require("koassistant.xray.xray_page").text(page.blocks) end
TestRunner:test("a step's page: where it ends, what it is to the reader, since when, and the two ways on", function()
    local steps = XrayBrowser.historySteps(sevenRows(), 0.45)
    local page = XrayBrowser.historyPage(steps, 2, false)
    TestRunner:assertEqual(said(page), "Up to 40%\nYour X-Ray shows this now.\nUnchanged since 20%.\n\nA")
    TestRunner:assertEqual(page.blocks[1].kind .. " " .. page.blocks[2].kind .. " " .. page.blocks[4].kind, "title quiet text",
        "how far into the book heads the page")
    TestRunner:assertEqual(page.earlier.text, "◀ Earlier (Introduction)")
    TestRunner:assertEqual(page.earlier.to, 1)
    TestRunner:assertEqual(page.later.text, "Later (asks first) ▶", "the next step is past the reader's place")
    TestRunner:assertTrue(page.later.asks == true and page.later.to == 3)
    -- once the reader said yes: the step's own place on the button
    page = XrayBrowser.historyPage(steps, 2, true)
    TestRunner:assertEqual(page.later.text, "Later (80%) ▶")
    TestRunner:assertTrue(page.later.asks == nil)
    -- a step past the reader's place says so
    page = XrayBrowser.historyPage(steps, 3, true)
    TestRunner:assertEqual(said(page),
        "Up to 80%\n⚠ Beyond your position, may contain spoilers.\nUnchanged since 60%.\n\nB")
    TestRunner:assertEqual(page.earlier.text, "◀ Earlier (40%)")
    TestRunner:assertEqual(page.later.text, "Later (100%) ▶")
    -- the two ends: a button with nothing that way has an arrow and leads nowhere
    page = XrayBrowser.historyPage(steps, 4, true)
    TestRunner:assertEqual(said(page), "Whole book\n⚠ Beyond your position, may contain spoilers.\n\nC")
    TestRunner:assertTrue(page.later.text == "▶" and page.later.to == nil)
    page = XrayBrowser.historyPage(steps, 1, false)
    TestRunner:assertEqual(said(page), "Introduction\n\nI")
    TestRunner:assertTrue(page.earlier.text == "◀" and page.earlier.to == nil)
    TestRunner:assertEqual(page.later.text, "Later (40%) ▶", "a step before the reader's place asks nothing")
end)

TestRunner:test("a step's page: the chapter a checkpoint ends with, the introduction, and nothing yet", function()
    local steps = XrayBrowser.historySteps({ hrow(0.4, "A", { chapter = "Chapter 5" }) }, nil)
    TestRunner:assertEqual(said(XrayBrowser.historyPage(steps, 1, false)), "Up to 40%, end of Chapter 5\n\nA")
    steps = XrayBrowser.historySteps({ hrow(0, "P", { intro = true }), hrow(0.2, "P"),
        hrow(0.2, "P", { installed = true }) }, 0.2)
    TestRunner:assertEqual(said(XrayBrowser.historyPage(steps, 1, false)),
        "Up to 20%\nYour X-Ray shows this now.\nUnchanged since the introduction.\n\nP")
    -- every step is past the reader's place: one sentence, and the way on asks
    steps = XrayBrowser.historySteps({ hrow(0.6, "B") }, 0.3)
    local page = XrayBrowser.historyPage(steps, 0, false)
    TestRunner:assertEqual(said(page), "Every version with this entry is beyond your position.")
    TestRunner:assertTrue(page.earlier.to == nil)
    TestRunner:assertTrue(page.later.asks == true and page.later.to == 1)
end)

-- The entry's page in a book with checkpoints. `versions`: what each stored
-- version says of Tamsin Vael ({ at, says, role, now = the X-Ray the reader
-- has, whole, intro, chapter, gone = it does not know her, plain = without
-- her line from an earlier book, status = where things stand there, ending =
-- the conclusion it has in that place, also = one more person in it; data = a
-- whole X-Ray in its place }); `place`: how far the reader has read.
local function historyHarness(versions, place)
    local saved_count, saved_rungs, saved_live = ActionCache.getXrayLadderCount, ActionCache.getXrayLadder,
        ActionCache.getXrayCache
    local saved_ds = SDS.resolve
    local function stored(v)
        local data = v.data or KoaMock.xray("Mock Series 3")
        local people = data.characters
        for i = v.data and 0 or #people, 1, -1 do
            if people[i].name == "Tamsin Vael" then
                if v.gone then
                    table.remove(people, i)
                else
                    people[i].description = v.says
                    if v.role then people[i].role = v.role end
                    if v.plain then people[i].background = nil end
                end
            end
        end
        people[#people + 1] = v.also
        if v.status then data.current_state = { summary = v.status } end
        if v.ending then
            data.current_state = nil
            data.conclusion = { summary = v.ending }
        end
        return { result = XrayParser.serialize(data), progress_decimal = v.at, full_document = v.whole,
            intro = v.intro, chapter_label = v.chapter, timestamp = 1000 + math.floor((v.at or 0) * 100) }
    end
    local rungs, live = {}, nil
    for _idx, v in ipairs(versions) do
        if v.now then live = stored(v) else rungs[#rungs + 1] = stored(v) end
    end
    ActionCache.getXrayLadderCount = function() return #rungs end
    ActionCache.getXrayLadder = function() return rungs end
    ActionCache.getXrayCache = function() return live end
    SDS.resolve = function()
        return { readSetting = function(_self, key)
            if key == "percent_finished" then return place end
            return nil
        end }
    end
    local ok, h = pcall(connectionsHarness)
    local function putBack()
        ActionCache.getXrayLadderCount, ActionCache.getXrayLadder, ActionCache.getXrayCache =
            saved_count, saved_rungs, saved_live
        SDS.resolve = saved_ds
        features.spoiler_free_chat = nil
    end
    if not ok then
        putBack()
        error(h, 0)
    end
    local restore_page = h.restore
    function h.restore()
        restore_page()
        putBack()
    end
    return h
end
-- A confirm answered with its OK, as KOReader runs it: the box goes, then the answer
local function sayYes(confirm)
    UIManager:close(confirm)
    confirm.ok_callback()
end
-- History opens on what changed; the versions one at a time are a tap further
local function versionByVersion(page)
    ui:tap("History", page)
    ui:tap("Version by version", ui:top())
    return ui:top()
end
-- What the first page tells, without its line on top
local WHAT = "What changed in this entry, by its place in the book."
local function news(win)
    TestRunner:assertEqual(win.text:match("^[^\n]*"), WHAT)
    return (win.text:gsub("^[^\n]*\n+", ""))
end
local HER = "Tamsin Vael (Orchard warden)\n\n"
local FIVE = {
    { at = 0.1, says = "A stranger at the gate." },
    { at = 0.2, says = "Tamsin Vael has come inland." },
    { at = 0.4, says = "Tamsin Vael has come inland." },
    { at = 0.4, says = "Tamsin Vael has come inland.", now = true },
    { at = 0.6, says = "Tamsin Vael has left the orchard." },
    { at = 1, whole = true, says = "Tamsin Vael is the Reeve." },
}

TestRunner:test("History on the page: the entry as the X-Ray shows it now, and a step either way", function()
    local h = historyHarness(FIVE, 0.45)
    run(h, function()
        TestRunner:assertEqual(pageRows(h.page)[1], "Connections (3) | Mentions | History | Chat about this")
        local windows = #ui.stack
        local win = versionByVersion(h.page)
        TestRunner:assertEqual(win._widget, CHAT_WINDOW)
        TestRunner:assertEqual(win.title, "History: Tamsin Vael")
        local head = win.full_page.html:match("^<h1>.-<p>")
        TestRunner:assertEqual(head, "<h1>Up to 40%</h1><h6>Your X-Ray shows this now.</h6><h6>Unchanged since 20%.</h6>"
            .. "<h3>Tamsin Vael</h3><h6>Orchard warden</h6><p>", "the entry's name is the smaller heading there")
        TestRunner:assertEqual(#ui.stack, windows + 1, "over the entry's page")
        TestRunner:assertEqual(win.text, "Up to 40%\nYour X-Ray shows this now.\nUnchanged since 20%.\n\n"
            .. HER .. "Tamsin Vael has come inland.")
        local rows = pageRows(win)
        TestRunner:assertEqual(rows[1], "◀ Earlier (10%) | Later (asks first) ▶")
        TestRunner:assertEqual(rows[2], "What changed | ← Tamsin Vael", "the way back names the page under the window")
        -- a step back: the window is drawn again in its place
        ui:tap("◀ Earlier (10%)", win)
        TestRunner:assertEqual(#ui.stack, windows + 1, "one window, not two")
        TestRunner:assertTrue(ui:top() ~= win)
        win = ui:top()
        TestRunner:assertEqual(win.text, "Up to 10%\n\n" .. HER .. "A stranger at the gate.")
        TestRunner:assertEqual(pageRows(win)[1], "◀ | Later (40%) ▶")
        TestRunner:assertTrue(win.buttons_table[1][1].enabled == false, "nothing earlier: greyed, in its place")
        TestRunner:assertTrue(win.buttons_table[1][2].enabled == true)
        ui:tap("Later (40%) ▶", win)
        win = ui:top()
        TestRunner:assertEqual(pageRows(win)[1], "◀ Earlier (10%) | Later (asks first) ▶")
        -- its own button closes it onto the entry's page
        ui:tap("← Tamsin Vael", win)
        TestRunner:assertTrue(ui:top() == h.page, "the entry's page")
    end)
end)

TestRunner:test("History: a name in a step leads to its entry as the X-Ray has it now; who is not in it yet is no link", function()
    local versions = {
        { at = 0.1, says = "A stranger at Gil Rook's gate." },
        { at = 0.4, says = "Tamsin Vael has come inland.", now = true },
        { at = 0.6, says = "Tamsin Vael has left with Osric Dunmere, and Jory after her.",
            also = { name = "Osric Dunmere", description = "Rows." } },
    }
    local h = historyHarness(versions, 0.45)
    runTapping(h, function(tap)
        function h.page:capturePlace() return { ratio = 0.7 } end
        versionByVersion(h.page)
        ui:tap("Later (asks first) ▶", ui:top())
        sayYes(ui:top())
        local html = ui:top().full_page.html
        TestRunner:assertTrue(html:find("has left with Osric Dunmere, and " .. a(1, "Jory") .. " after her.", 1, true) ~= nil,
            "whom only the later version knows is not marked: " .. html)
        ui:tap("◀ Earlier (40%)", ui:top())
        ui:tap("◀ Earlier (10%)", ui:top())
        local win = ui:top()
        TestRunner:assertTrue(win.full_page.html:find("A stranger at " .. a(1, "Gil Rook") .. "'s gate.", 1, true) ~= nil,
            win.full_page.html)
        local card = tap(1)
        TestRunner:assertEqual(card.hit.name .. "/" .. card.hit.source, "Gil Rook/live")
        TestRunner:assertTrue(UIManager:isWidgetShown(win), "over the step")
        card.opts.on_full(card.hit)
        TestRunner:assertTrue(not UIManager:isWidgetShown(win) and not UIManager:isWidgetShown(h.page), "his page in their place")
        local target = ui:top()
        TestRunner:assertEqual(target.text:match("^Gil Rook"), "Gil Rook")
        ui:tap("← Tamsin Vael", target)
        TestRunner:assertTrue(ui:top().text:find("^Tamsin Vael") ~= nil, "back at the entry whose history it was")
        TestRunner:assertEqual(ui:top()._initial_place.ratio, 0.7, "where the reader had been in it")
        -- the same from More… and, over a list, from the menu of a held row
        features.xray_entry_buttons = { "chat" }
        h.b:_dismissDetail(ui:top())
        h.b:showItemDetail(h.tamsin, "characters", "Tamsin Vael", nil, h.nav)
        ui:tap("More…", ui:top())
        ui:tap("History…", ui:top())
        -- (on what changed her role is running text too: its warden is the first)
        TestRunner:assertTrue(ui:top().full_page.html:find("A stranger at " .. a(2, "Gil Rook") .. "'s gate.", 1, true) ~= nil,
            ui:top().full_page.html)
        card = tap(2)
        card.opts.on_full(card.hit)
        ui:tap("← Tamsin Vael", ui:top())
        h.b:_dismissDetail(ui:top())
        local held = listWith(h.b, "Tamsin Vael")
        local windows = #ui.stack
        ui:tap("History…", h.b:_showEntryMenu(held))
        card = tap(2)
        card.opts.on_full(card.hit)
        TestRunner:assertEqual(#ui.stack, windows + 1, "his page over the list")
        TestRunner:assertEqual(ui:top().text:match("^Gil Rook"), "Gil Rook")
    end)
end)

TestRunner:test("History: the first step past the reader's place asks, once for the window", function()
    local h = historyHarness(FIVE, 0.45)
    run(h, function()
        local win = versionByVersion(h.page)
        ui:tap("Later (asks first) ▶", win)
        local confirm = ui:top()
        TestRunner:assertEqual(confirm._widget, "ui/widget/confirmbox")
        TestRunner:assertEqual(confirm.ok_text, "Show them")
        TestRunner:assertTrue(tostring(confirm.text):find("beyond your position", 1, true) ~= nil,
            tostring(confirm.text))
        TestRunner:assertTrue(UIManager:isWidgetShown(win), "the step the reader is on stays under the question")
        -- No: nothing moves
        UIManager:close(confirm)
        TestRunner:assertTrue(ui:top() == win)
        TestRunner:assertEqual(pageRows(win)[1], "◀ Earlier (10%) | Later (asks first) ▶")
        -- Yes: the step ahead, marked
        ui:tap("Later (asks first) ▶", win)
        sayYes(ui:top())
        win = ui:top()
        TestRunner:assertEqual(win.text, "Up to 60%\n⚠ Beyond your position, may contain spoilers.\n\n"
            .. HER .. "Tamsin Vael has left the orchard.")
        TestRunner:assertEqual(pageRows(win)[1], "◀ Earlier (40%) | Later (100%) ▶", "the next one asks no more")
        ui:tap("Later (100%) ▶", win)
        win = ui:top()
        TestRunner:assertEqual(win.text, "Whole book\n⚠ Beyond your position, may contain spoilers.\n\n"
            .. HER .. "Tamsin Vael is the Reeve.")
        TestRunner:assertEqual(pageRows(win)[1], "◀ Earlier (60%) | ▶")
        TestRunner:assertTrue(win.buttons_table[1][2].enabled == false)
        -- back on the reader's own step, the way on says where it leads
        ui:tap("◀ Earlier (60%)", win)
        ui:tap("◀ Earlier (40%)", ui:top())
        TestRunner:assertEqual(pageRows(ui:top())[1], "◀ Earlier (10%) | Later (60%) ▶")
        -- a window opened anew asks again
        ui:tap("← Tamsin Vael", ui:top())
        TestRunner:assertEqual(pageRows(versionByVersion(h.page))[1], "◀ Earlier (10%) | Later (asks first) ▶")
    end)
end)

TestRunner:test("History without spoiler protection: nothing is marked and nothing asks", function()
    local h = historyHarness(FIVE, 0.45)
    run(h, function()
        features.spoiler_free_chat = false
        TestRunner:assertEqual(pageRows(versionByVersion(h.page))[1], "◀ Earlier (10%) | Later (60%) ▶")
        ui:tap("Later (60%) ▶", ui:top())
        TestRunner:assertEqual(ui:top().text, "Up to 60%\n\n" .. HER .. "Tamsin Vael has left the orchard.")
    end)
end)

TestRunner:test("History: a version that has not met the entry shows nobody the reader keeps apart from it (B580)", function()
    local versions = {
        { at = 0.1, gone = true, also = { name = "Old Vael", aliases = { "Tamsin Vael" }, description = "Her grandmother." } },
        { at = 0.4, says = "Tamsin Vael has come inland.", now = true },
    }
    local h = historyHarness(versions, 0.45)
    run(h, function()
        TestRunner:assertEqual(pageRows(versionByVersion(h.page))[1], "◀ Earlier (10%) | ▶", "who goes by her name counts as her")
    end)
    local saved_never = ActionCache.getNeverMergePairs
    ActionCache.getNeverMergePairs = function() return { { "Tamsin Vael", "Old Vael" } } end
    h = historyHarness(versions, 0.45)
    local ok, err = pcall(run, h, function()
        ui:tap("History", h.page)
        TestRunner:assertEqual(news(ui:top()), "40%: Orchard warden. Tamsin Vael has come inland.",
            "kept apart: her history begins with her")
        TestRunner:assertTrue(ui:top().buttons_table[1][1].enabled == false, "one version: nothing to go through")
    end)
    ActionCache.getNeverMergePairs = saved_never
    if not ok then error(err, 0) end
end)

TestRunner:test("History from a held row: the same window over the list, closed with Close", function()
    local h = historyHarness(FIVE, 0.45)
    run(h, function()
        local b = h.b
        b:_dismissDetail(h.page)
        local held = listWith(b, "Tamsin Vael")
        local windows = #ui.stack
        ui:tap("History…", b:_showEntryMenu(held))
        local win = ui:top()
        TestRunner:assertEqual(win.title, "History: Tamsin Vael")
        TestRunner:assertEqual(#ui.stack, windows + 1, "the menu went, the window is over the list")
        TestRunner:assertEqual(pageRows(win)[2], "Close", "no entry page is under it")
        ui:tap("Version by version", win)
        TestRunner:assertEqual(pageRows(ui:top())[2], "What changed | Close")
        ui:tap("Close", ui:top())
        TestRunner:assertEqual(#ui.stack, windows)
    end)
end)

TestRunner:test("History: any part of the entry that changed is a step; an earlier book's line is none", function()
    -- only her role differs between the two versions
    local h = historyHarness({
        { at = 0.2, says = "Tamsin Vael has come inland.", role = "A stranger" },
        { at = 0.4, says = "Tamsin Vael has come inland.", now = true },
    }, 0.45)
    run(h, function()
        ui:tap("History", h.page)
        TestRunner:assertEqual(news(ui:top()), "20%: A stranger. Tamsin Vael has come inland.\n\n"
            .. "40%: Now described as: Orchard warden.")
        ui:tap("Version by version", ui:top())
        TestRunner:assertEqual(pageRows(ui:top())[1], "◀ Earlier (20%) | ▶")
        ui:tap("◀ Earlier (20%)", ui:top())
        TestRunner:assertEqual(ui:top().text, "Up to 20%\n\nTamsin Vael (A stranger)\n\nTamsin Vael has come inland.")
    end)
    -- the reader's X-Ray carries her line from volume 1, the checkpoint before does not
    h = historyHarness({
        { at = 0.2, says = "Tamsin Vael has come inland.", plain = true },
        { at = 0.4, says = "Tamsin Vael has come inland.", now = true },
    }, 0.45)
    run(h, function()
        TestRunner:assertTrue(type(h.tamsin.background) == "table" and #h.tamsin.background > 0, "the fixture's line")
        ui:tap("History", h.page)
        TestRunner:assertEqual(news(ui:top()), "20%: Orchard warden. Tamsin Vael has come inland.\n\n"
            .. "Nothing new since then, up to 40%.", "one step: nothing changed in this book")
        TestRunner:assertTrue(ui:top().buttons_table[1][1].enabled == false)
    end)
end)

TestRunner:test("History: an entry no stored version knows, and one only later versions know", function()
    local h = historyHarness({ { at = 0.2, gone = true }, { at = 0.4, gone = true, now = true } }, 0.45)
    run(h, function()
        local windows = #ui.stack
        ui:tap("History", h.page)
        TestRunner:assertEqual(ui:top()._widget, "ui/widget/infomessage")
        TestRunner:assertEqual(ui:top().text, "No version has this entry.")
        TestRunner:assertEqual(#ui.stack, windows + 1, "a notice, no window")
    end)
    h = historyHarness({ { at = 0.2, gone = true, now = true }, { at = 0.6, says = "Tamsin Vael has left the orchard." } },
        0.25)
    run(h, function()
        ui:tap("History", h.page)
        local win = ui:top()
        TestRunner:assertEqual(win.text, "Every version with this entry is beyond your position.")
        TestRunner:assertEqual(pageRows(win)[1], "Version by version | Later (asks first) ▶")
        ui:tap("Later (asks first) ▶", win)
        sayYes(ui:top())
        TestRunner:assertEqual(news(ui:top()), "⚠ Beyond your position, may contain spoilers.\n\n"
            .. "60%: Orchard warden. Tamsin Vael has left the orchard.")
        TestRunner:assertEqual(pageRows(ui:top())[1], "Version by version")
    end)
    -- two of them, both past the reader's place: the versions begin before the first
    h = historyHarness({ { at = 0.2, gone = true, now = true }, { at = 0.6, says = "Tamsin Vael has left the orchard." },
        { at = 0.8, says = "Tamsin Vael is the Reeve." } }, 0.25)
    run(h, function()
        local win = versionByVersion(h.page)
        TestRunner:assertEqual(win.text, "Every version with this entry is beyond your position.")
        TestRunner:assertEqual(pageRows(win)[1], "◀ | Later (asks first) ▶")
        ui:tap("Later (asks first) ▶", win)
        sayYes(ui:top())
        TestRunner:assertEqual(ui:top().text, "Up to 60%\n⚠ Beyond your position, may contain spoilers.\n\n"
            .. HER .. "Tamsin Vael has left the orchard.")
    end)
end)

-- What a version's entry says, for the page of what changed (saysOf's shape)
local function vrow(cov, says, more)
    says.lines, says.others, says.at = says.lines or {}, says.others or {}, says.at or 0
    says.opening, says.name = says.opening or "", says.name or "Tamsin Vael"
    local r = hrow(cov, says.text .. (says.label or "") .. says.name .. table.concat(says.others, ","), more)
    for _idx, line in ipairs(says.lines) do r.text = r.text .. "\n\n" .. line.at .. "%: " .. line.text end
    r.says = says
    return r
end
local function changed(rows, gate, revealed, status)
    local page = XrayBrowser.historyNews(XrayBrowser.historySteps(rows, gate), revealed, status)
    return (require("koassistant.xray.xray_page").text(page.blocks):gsub("^[^\n]*\n\n", "")), page.asks
end

TestRunner:test("what changed: the first text whole, then only what was not said before (B1090)", function()
    local first = "Tamsin Vael keeps the orchard. She came from the coast with one trunk."
    local rows = {
        vrow(0.1, { label = "Orchard warden", text = first }),
        vrow(0.2, { label = "Orchard warden", text = first }),
        -- told again in other words, with one thing new
        vrow(0.3, { label = "Orchard warden", text = "From the coast she came with one trunk, Tamsin Vael, and keeps the orchard now. "
            .. "The salt has killed the lower rows." }),
        -- in other words alone: nothing to tell
        vrow(0.4, { label = "Orchard warden", text = "Tamsin Vael keeps the orchard. Coast born, she came with one trunk. "
            .. "Salt has killed the lower rows." }),
        vrow(0.6, { label = "The Reeve", others = { "the Reeve" }, text = "Tamsin Vael keeps the orchard. Coast born, she came with one trunk. "
            .. "Salt has killed the lower rows." }, { installed = true }),
    }
    TestRunner:assertEqual(changed(rows), "10%: Orchard warden. " .. first
        .. "\n\n30%: The salt has killed the lower rows."
        .. "\n\n60%: Now described as: The Reeve. Other names: the Reeve.")
    -- read on with nothing new: the page says how far that holds
    rows[#rows + 1] = vrow(0.8, rows[5].says)
    TestRunner:assertEqual(changed(rows):match("[^\n]*$"), "Nothing new since then, up to 80%.")
end)

TestRunner:test("what changed: dated news under its own place, folded news once, another sentence of who this is", function()
    local open_, body = "Tamsin Vael is a stranger from the coast.", "She keeps to herself."
    local one, two = { at = 20, text = "She buys the orchard." }, { at = 30, text = "The well runs dry." }
    local both = "She buys the orchard and keeps to herself. Its well runs dry."
    local rows = {
        vrow(0.1, { opening = open_, at = 10, text = open_ .. " " .. body }),
        -- two updates came between this version and the one before
        vrow(0.3, { opening = open_, at = 10, text = open_ .. " " .. body, lines = { one, two } }),
        -- the news is worked into the text: told already, and one thing more
        vrow(0.4, { opening = open_, at = 40, text = open_ .. " " .. both .. " A letter came for her at midsummer." }),
        vrow(0.5, { opening = "Tamsin Vael is the orchard's keeper, who came from the coast.", at = 40,
            text = "Tamsin Vael is the orchard's keeper, who came from the coast. " .. both .. " A letter came for her at midsummer." }),
        -- an update named her anew
        vrow(0.6, { name = "Tamsin Rook", others = { "Tamsin Vael" }, opening = "Tamsin Vael is the orchard's keeper, who came from the coast.", at = 40,
            text = "Tamsin Vael is the orchard's keeper, who came from the coast. " .. both .. " A letter came for her at midsummer." }),
    }
    TestRunner:assertEqual(changed(rows), "10%: " .. open_ .. " " .. body
        .. "\n\n20%: She buys the orchard.\n\n30%: The well runs dry."
        .. "\n\n40%: A letter came for her at midsummer."
        .. "\n\n50%: Now described as: Tamsin Vael is the orchard's keeper, who came from the coast."
        .. "\n\n60%: Now called: Tamsin Rook.")
    -- the first version there is has news from before it: each at its place, what was written first on top
    table.remove(rows, 1)
    TestRunner:assertEqual(changed({ rows[1] }), "10%: " .. open_ .. " " .. body
        .. "\n\n20%: She buys the orchard.\n\n30%: The well runs dry.")
end)

TestRunner:test("what changed under protection: nothing past the reader's place until they say so", function()
    local rows = {
        vrow(0, { text = "Tamsin Vael is named on the first page." }, { intro = true }),
        vrow(0.2, { text = "Tamsin Vael has come inland." }, { installed = true }),
        vrow(0.4, { text = "Tamsin Vael has come inland." }),
        vrow(0.6, { text = "Tamsin Vael is buried under the salt-apples." }),
    }
    local before = "Introduction: Tamsin Vael is named on the first page.\n\n20%: Tamsin Vael has come inland."
    local text, asks = changed(rows, 0.3, false)
    TestRunner:assertEqual(text, before, "that nothing is new to 40% is not said either")
    TestRunner:assertTrue(asks == true)
    text, asks = changed(rows, 0.3, true)
    TestRunner:assertEqual(text, before .. "\n\n⚠ Beyond your position, may contain spoilers."
        .. "\n\n60%: Tamsin Vael is buried under the salt-apples.")
    TestRunner:assertTrue(asks == nil)
    text, asks = changed({ rows[2], rows[3] }, 0.4, false)
    TestRunner:assertEqual(text, "20%: Tamsin Vael has come inland.\n\nNothing new since then, up to 40%.")
    TestRunner:assertTrue(asks == nil)
    -- where what comes later begins, for the window to open there
    local function later(rows_, revealed)
        local page = XrayBrowser.historyNews((XrayBrowser.historySteps(rows_, 0.3)), revealed)
        return page.later and page.blocks[page.later].text, page.blocks[#page.blocks].text
    end
    TestRunner:assertEqual(later(rows, true), "Tamsin Vael is buried under the salt-apples.")
    TestRunner:assertEqual(later(rows, false), nil)
    local none, last = later({ rows[1], rows[2], vrow(0.9, { text = "Tamsin Vael has come inland." }) }, true)
    TestRunner:assertEqual(none, nil, "what comes later brought nothing")
    TestRunner:assertEqual(last, "Nothing new since then, up to 90%.", "and the page's last line says so")
end)

TestRunner:test("History opens on what changed, and leads to the versions and back (B1090)", function()
    local h = historyHarness(FIVE, 0.45)
    run(h, function()
        local windows = #ui.stack
        ui:tap("History", h.page)
        local win = ui:top()
        TestRunner:assertEqual(win.title, "History: Tamsin Vael")
        TestRunner:assertEqual(news(win), "10%: Orchard warden. A stranger at the gate.\n\n20%: Tamsin Vael has come inland."
            .. "\n\nNothing new since then, up to 40%.")
        TestRunner:assertTrue(win.full_page.html:find("<p><b>20%:</b> Tamsin Vael has come", 1, true) ~= nil, win.full_page.html)
        local rows = pageRows(win)
        TestRunner:assertEqual(rows[1], "Version by version | Later (asks first) ▶")
        TestRunner:assertEqual(rows[2], "← Tamsin Vael")
        -- the versions and back: one window
        ui:tap("Version by version", win)
        TestRunner:assertEqual(#ui.stack, windows + 1)
        ui:tap("What changed", ui:top())
        TestRunner:assertEqual(#ui.stack, windows + 1)
        TestRunner:assertEqual(news(ui:top()), news(win))
        -- what comes later: asked for once, and the window opens where it begins
        win = ui:top()
        TestRunner:assertEqual(win._initial_place, nil, "before that at its top")
        ui:tap("Later (asks first) ▶", win)
        UIManager:close(ui:top())
        TestRunner:assertTrue(ui:top() == win, "No: nothing moves")
        ui:tap("Later (asks first) ▶", win)
        sayYes(ui:top())
        win = ui:top()
        TestRunner:assertEqual(table.concat(win._initial_place.words, " "), "60 Tamsin Vael has left the orchard")
        local begins = win.text:find("60%: Tamsin", 1, true)
        TestRunner:assertTrue(math.abs(win._initial_place.ratio - begins / #win.text) < 0.02, tostring(win._initial_place.ratio))
        TestRunner:assertEqual(news(win), "10%: Orchard warden. A stranger at the gate.\n\n20%: Tamsin Vael has come inland."
            .. "\n\n⚠ Beyond your position, may contain spoilers."
            .. "\n\n60%: Tamsin Vael has left the orchard.\n\n100%: Tamsin Vael is the Reeve.")
        TestRunner:assertEqual(pageRows(win)[1], "Version by version", "nothing more to ask for")
        ui:tap("Version by version", win)
        TestRunner:assertEqual(pageRows(ui:top())[1], "◀ Earlier (10%) | Later (60%) ▶", "nor in the versions")
        ui:tap("← Tamsin Vael", ui:top())
        TestRunner:assertTrue(ui:top() == h.page, "the entry's page")
        -- words selected on it, for a chat: the page's own
        ui:tap("History", h.page)
        local about = ui:top().describe_window()
        TestRunner:assertEqual(about.text, ui:top().text)
        TestRunner:assertEqual(about.entry.name .. "/" .. about.entry.category, "Tamsin Vael/characters")
    end)
end)

TestRunner:test("History of where things stand: the block of each version, the conclusion at the end", function()
    local says = "Tamsin Vael has come inland."
    local h = historyHarness({
        { at = 0.2, says = says, status = "Tamsin arrives at Hollowmere." },
        { at = 0.4, says = says, status = "The salt is rising.", now = true },
        { at = 1, whole = true, says = says, ending = "The orchard holds." },
    }, 0.45)
    run(h, function()
        local b = h.b
        b:_dismissDetail(h.page)
        -- the page as the browser's first page opens it
        local status
        for _idx, cat in ipairs(XrayParser.getCategories(b.xray_data)) do
            if cat.key == "current_state" then status = cat end
        end
        b:showItemDetail(status.items[1], "current_state", status.label)
        local page = ui:top()
        TestRunner:assertEqual(pageRows(page)[1], "History | Chat about this",
            "no place is kept for what this page can never have")
        ui:tap("History", page)
        local win = ui:top()
        TestRunner:assertEqual(win.title, "History: Current State", "it has no name: its page's title")
        TestRunner:assertEqual(win.text, "Where things stood in each version, by its place in the book.\n\n"
            .. "20%: Tamsin arrives at Hollowmere.\n\n40%: The salt is rising.")
        TestRunner:assertEqual(pageRows(win)[2], "← Current State")
        ui:tap("Version by version", win)
        win = ui:top()
        TestRunner:assertEqual(win.text, "Up to 40%\nYour X-Ray shows this now.\n\nThe salt is rising.")
        local rows = pageRows(win)
        TestRunner:assertEqual(rows[1], "◀ Earlier (20%) | Later (asks first) ▶")
        TestRunner:assertEqual(rows[2], "What changed | ← Current State")
        ui:tap("◀ Earlier (20%)", win)
        TestRunner:assertEqual(ui:top().text, "Up to 20%\n\nTamsin arrives at Hollowmere.")
        ui:tap("Later (40%) ▶", ui:top())
        ui:tap("Later (asks first) ▶", ui:top())
        sayYes(ui:top())
        TestRunner:assertEqual(ui:top().text,
            "Whole book\n⚠ Beyond your position, may contain spoilers.\n\nConclusion\n\nThe orchard holds.",
            "the last version has its conclusion in that place, under its own word")
        ui:tap("What changed", ui:top())
        TestRunner:assertTrue(ui:top().text:find("\n\n100%: The orchard holds.", 1, true) ~= nil, ui:top().text)
    end)
end)

print("")
print("  [A page drawn again, and an entry after its names changed (B944, B940)]")

TestRunner:test("a page drawn again in place: the browser's place is the list's when it closes (B944)", function()
    local h = connectionsHarness()
    run(h, function()
        local b = h.b
        -- the reader is on the category's list, and opens an entry from it
        b:_dismissDetail(h.page)
        local on_list = { category_key = "characters", category_label = "Cast" }
        b.location = on_list
        b:showItemDetail(h.tamsin, "characters", "Tamsin Vael", nil, h.nav)
        local first = ui:top()
        TestRunner:assertEqual(b.location.item_name, "Tamsin Vael", "on the page the place is the entry")
        -- the page is drawn again (a name added, a button unticked)
        b:_redrawDetail(h.tamsin, "characters", "Tamsin Vael", nil, h.nav)
        local again = ui:top()
        TestRunner:assertTrue(again ~= first and not UIManager:isWidgetShown(first), "a new page in its place")
        TestRunner:assertEqual(b.location.item_name, "Tamsin Vael")
        -- and closed by the reader: the list's place again, never the entry's
        again:onClose()
        TestRunner:assertTrue(b.location == on_list, "the place the first page was opened from")
        -- the same close for the page under a new or a deleted AI Wiki
        b:showItemDetail(h.tamsin, "characters", "Tamsin Vael", nil, h.nav)
        local page = ui:top()
        b:_closeShownDetail()
        TestRunner:assertTrue(not UIManager:isWidgetShown(page) and b._detail_viewer == nil, "the page is closed")
        TestRunner:assertTrue(b.location == on_list, "through its own close")
        -- with no page on screen: nothing to close, nothing opened
        b:_closeShownDetail()
        b:_redrawDetail(h.tamsin, "characters", "Tamsin Vael", nil, h.nav)
        TestRunner:assertEqual(ui:top(), nil, "a list stays a list")
    end)
    -- no flow of the browser closes the entry's page past its own close
    local path = debug.getinfo(1, "S").source:match("@?(.*)"):gsub("tests/unit/[^/]+$", "")
        .. "koassistant/xray/xray_browser.lua"
    local fh = assert(io.open(path, "r"))
    local src = fh:read("*a")
    fh:close()
    TestRunner:assertEqual(select(2, src:gsub("UIManager:close%(self[_ref]*%._detail_viewer%)", "")), 0,
        "the page is closed with _closeShownDetail or _dismissDetail")
end)

TestRunner:test("an entry from before a change is found as the X-Ray holds it now (B940)", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local b = browser(data, file)
    local gil = entry(data, "characters", "Gil Rook")
    TestRunner:assertTrue(b:_currentEntry(gil, "characters") == gil, "an entry the X-Ray holds: itself")
    -- the X-Ray read again after a change: the same names in new tables
    b.xray_data = XrayParser.parse(XrayParser.serialize(data))
    local now = entry(b.xray_data, "characters", "Gil Rook")
    TestRunner:assertTrue(now ~= gil and b:_currentEntry(gil, "characters") == now, "the entry of its name")
    -- two entries of one name (two events may share their words): the one where it stood
    local events = b.xray_data.timeline
    local first, second = events[1], events[2]
    local key
    for _idx, k in ipairs({ "event", "name", "title" }) do
        if type(first[k]) == "string" then key = k end
    end
    TestRunner:assertTrue(key ~= nil, "the fixture's events have their words")
    second[key] = first[key]
    local old = { [key] = first[key] }
    TestRunner:assertTrue(b:_currentEntry(old, "timeline", 2) == second, "the place it stood in its list first")
    TestRunner:assertTrue(b:_currentEntry(old, "timeline") == first, "with no place: the first of that name")
    TestRunner:assertTrue(b:_currentEntry(old, "timeline", 9) == first, "a place the list no longer has")
    -- an entry an update named anew: the one that lists the name it had (B579)
    now.name, now.aliases = "Gilbert Rook", { "Gil Rook" }
    TestRunner:assertTrue(b:_currentEntry(gil, "characters") == now, "the entry he is now")
    -- an entry the X-Ray no longer names, a category it does not have, nothing
    local gone = { name = "Nobody At All" }
    TestRunner:assertTrue(b:_currentEntry(gone, "characters") == gone, "as it is")
    TestRunner:assertTrue(b:_currentEntry(gone, "no_such_category") == gone)
    TestRunner:assertEqual(b:_currentEntry(nil, "characters"), nil)
end)

TestRunner:test("after a typed name is deleted, the same row opens and holds the entry as it is now (B940)", function()
    local h = namesHarness()
    local ok, err = pcall(function()
        local b = h.b
        local function namesFrom(row)
            ui.stack = {}
            ui:tap("Names and matching…", b:_showEntryMenu(row))
            return ui:top()
        end
        -- a rename, then the AI's other name as the main one: the typed name
        -- stays as a name of the reader's
        namesFrom(listWith(b, "Gil Rook"))
        ui:tap("Gil Rook · main name · any case (automatic)")
        ui:tap("Rename…")
        ui:type("Gil Rookwood")
        ui:tap("Rename")
        ui:tap("the grafter · from the AI · matched")
        ui:tap("Make it the main name")
        TestRunner:assertEqual(ui:top().title, "Names of \"the grafter\"")
        -- the list as the browser builds it after that (a rename builds it again)
        local row = listWith(b, "the grafter")
        local before = row.entry_ref.item
        -- the typed name deleted: the X-Ray is written and read again, the list stays
        ui:tap("Gil Rookwood · your name · any case (automatic)")
        ui:tap("Delete")
        TestRunner:assertTrue(entry(b.xray_data, "characters", "the grafter") ~= before,
            "the X-Ray was read again: the row holds the entry from before")
        TestRunner:assertTrue(table.concat(before.aliases or {}, "|"):find("Gil Rookwood", 1, true) ~= nil,
            "which still lists the deleted name")
        -- the same row held: the names as they are now
        local names = namesFrom(row)
        TestRunner:assertEqual(names.title, "Names of \"the grafter\"")
        TestRunner:assertTrue(rowsOf(names):find("Gil Rookwood", 1, true) == nil, rowsOf(names))
        TestRunner:assertTrue(ui:has("Gil Rook · the AI's name · any case (automatic)", names), rowsOf(names))
        -- the same row tapped: the page of the entry as it is now
        ui.stack = {}
        b.showItemDetail, b._dismissDetail = nil, nil
        row.callback()
        local page = ui:top()
        TestRunner:assertEqual(page._widget, CHAT_WINDOW, "the entry's page")
        TestRunner:assertTrue(page.text:find("Other names: Gil Rook", 1, true) ~= nil, page.text)
        TestRunner:assertTrue(page.text:find("Gil Rookwood", 1, true) == nil, "the deleted name is on no page: " .. page.text)
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

print("")
print("  [Connections from both sides (B945)]")

TestRunner:test("the connections of an entry: its own links, then the entries that name it, each in its own words", function()
    local h = connectionsHarness()
    run(h, function()
        local b = h.b
        b:_dismissDetail(h.page)
        local data = b.xray_data
        -- named by an entry she does not name, with what ties them; by a
        -- place, bare; by one of her own links (no second row); by an event
        -- (an event that names somebody is no entry about them)
        entry(data, "characters", "The Drowned").connections = { "Tamsin Vael (hunts her through the orchard)" }
        entry(data, "locations", "Hollowmere").references = { "Tamsin Vael" }
        entry(data, "characters", "Gil Rook").connections = { "Tamsin Vael (his apprentice)" }
        data.timeline[1].characters = { "Tamsin Vael" }
        b._link_index = nil
        local list = b:_connectionEntries(h.tamsin, "characters")
        TestRunner:assertEqual(#list, 5, "three of her own, two from the other side")
        TestRunner:assertTrue(list[1].links_back == true and list[1].their_relationship == "his apprentice",
            "an entry of her own that names her back keeps one row")
        TestRunner:assertTrue(list[4].reverse == true and list[5].reverse == true)
        TestRunner:assertTrue(b:_linkIndex() == b:_linkIndex(), "the links are resolved once for the X-Ray on screen")
        -- the page counts them, and so does its list
        b:showItemDetail(h.tamsin, "characters", "Tamsin Vael", nil, h.nav)
        local page = ui:top()
        TestRunner:assertEqual(pageRows(page)[1], "Connections (5) | Mentions | Chat about this")
        ui:tap("Connections (5)", page)
        local holder = ui:top()
        local popup = holder[1]
        TestRunner:assertEqual(popup.title, "Tamsin Vael: connections (5)")
        local texts = {}
        for _idx, row in ipairs(popup.item_table) do texts[#texts + 1] = row.text end
        TestRunner:assertEqual(table.concat(texts, " | "),
            "Gil Rook | Oswin Tarr | Jory | Entries that name this one | The Drowned | Hollowmere")
        TestRunner:assertEqual(popup.item_table[3].separator, true, "a line closes her own links")
        local heading = popup.item_table[4]
        TestRunner:assertTrue(heading.list_row.heading == true and heading.select_enabled == false,
            "a heading: a tap on it does nothing and leaves the list open")
        -- what ties the two is in the OTHER entry's words there: shown as that entry writes it
        local drowned = popup.item_table[5]
        TestRunner:assertEqual(drowned.list_row.detail, "Tamsin Vael (hunts her through the orchard)")
        TestRunner:assertEqual(popup.onMenuHold(popup, drowned), true)
        TestRunner:assertEqual(ui:top().text, "Tamsin Vael (hunts her through the orchard)", "a long press: the line whole")
        UIManager:close(ui:top())
        -- a bare name: how that entry reads, and its category at the row's end
        local place = popup.item_table[6]
        TestRunner:assertEqual(type(place.list_row.detail), "function", "the entry's own line, worded when drawn")
        TestRunner:assertEqual(place.list_row.right, "World")
        TestRunner:assertEqual(place.whole_line, nil)
        -- her own rows are as before
        TestRunner:assertEqual(popup.item_table[1].list_row.detail, "taught her the knots")
        -- a row from the other side opens that entry, the list its carousel, the page its way back
        drowned.callback()
        TestRunner:assertTrue(not UIManager:isWidgetShown(holder) and not UIManager:isWidgetShown(page))
        local target = ui:top()
        TestRunner:assertEqual(target.title, "Connections · 4 of 5")
        TestRunner:assertEqual(target.text:match("^The Drowned"), "The Drowned")
        TestRunner:assertEqual(target.buttons_table[#target.buttons_table][1].text, "← Tamsin Vael")
        TestRunner:assertEqual(pageRows(target)[1], "Connections (1) | Mentions | Chat about this",
            "and from there she is a link of its own")
        -- a change of names in place drops the kept links; a new X-Ray has its own
        local kept = b:_linkIndex()
        b:_dismissDetail(target)
        b:_redrawDetail(h.tamsin, "characters", "Tamsin Vael", nil, h.nav)
        TestRunner:assertTrue(b:_linkIndex() ~= kept, "resolved again after the names changed")
        kept = b:_linkIndex()
        b.xray_data = XrayParser.parse(XrayParser.serialize(data))
        TestRunner:assertTrue(b:_linkIndex() ~= kept, "and for the X-Ray read again")
    end)
end)

print("")
print("  [The browser's menu for a closed book (B758)]")

TestRunner:test("a closed book's menu offers the free switch to the complete version, and no paid row", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local saved_cache, saved_rungs = ActionCache.getXrayCache, ActionCache.getXrayLadder
    local live = { result = "{}", progress_decimal = 0.4 }
    ActionCache.getXrayCache = function() return live end
    ActionCache.getXrayLadder = function()
        return { { progress_decimal = 0.6 }, { progress_decimal = 1.0, full_document = true } }
    end
    local switched = {}
    plugin._switchToCompleteXrayRung = function(_self, opts) switched[#switched + 1] = opts end
    local SWITCH = "Switch to complete version (100%), instant"
    -- (the browser's list on screen, its menu over it)
    local function menuOf(b)
        ui.stack = {}
        UIManager:show(b.menu)
        b:showOptions()
        return ui:top(), table.concat(ui:texts(ui:top()), " | ")
    end
    local ok, err = pcall(function()
        -- opened from the Book Hub or a list of results: no open book, so no update and no form
        local b = browser(data, file)
        local menu, texts = menuOf(b)
        TestRunner:assertTrue(ui:has(SWITCH, menu), texts)
        TestRunner:assertTrue(texts:find("Update X-Ray", 1, true) == nil and texts:find("Rebuild", 1, true) == nil
            and texts:find("Update to", 1, true) == nil, "nothing that needs the book's text: " .. texts)
        TestRunner:assertTrue(UIManager:isWidgetShown(b.menu), "the browser under its menu")
        ui:tap(SWITCH, menu)
        TestRunner:assertEqual(#switched, 1)
        TestRunner:assertEqual(switched[1].file, file, "this book's X-Ray")
        TestRunner:assertEqual(switched[1].reopen_live, true, "and the reader lands in the complete one")
        TestRunner:assertTrue(not UIManager:isWidgetShown(menu), "the menu closed")
        TestRunner:assertTrue(not UIManager:isWidgetShown(b.menu),
            "and the browser, which showed the version before")
        -- the open book's menu keeps its one row
        b = browser(data, file)
        b.on_update = function() end
        menu, texts = menuOf(b)
        TestRunner:assertEqual(select(2, texts:gsub("Switch to complete version", "")), 1, texts)
        -- an X-Ray that is complete already has nothing to switch to
        live = { result = "{}", progress_decimal = 1.0, full_document = true }
        menu, texts = menuOf(browser(data, file))
        TestRunner:assertTrue(not ui:has(SWITCH, menu), texts)
    end)
    ActionCache.getXrayCache, ActionCache.getXrayLadder = saved_cache, saved_rungs
    plugin._switchToCompleteXrayRung = nil
    if not ok then error(err, 0) end
end)

print("")
print("  [What the X-Ray popup has, in the browser's menu too (B1048)]")

TestRunner:test("the open book's menu has the Section X-Rays, the version at the reader's place and, in Info, what comes next", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local ContextExtractor = require("koassistant.request.context_extractor")
    local kept = {}
    for name, fn in pairs({
        getXrayCache = function() return { result = "{}", progress_decimal = 0.6 } end,
        getXrayLadder = function() return { { progress_decimal = 0.3 }, { progress_decimal = 0.6 } } end,
        getXrayCheckpoints = function() return {} end,
        getXrayLadderCount = function() return 2 end,
        getXrayCheckpointCount = function() return 0 end,
        getSectionXrayCount = function() return 2 end,
        findMatchingSections = function()
            return { { label = "Part Two", key = "section_xray:2", data = { result = "{}" } } }
        end,
        reconvertPageSummary = function() return "pp 40–80" end,
    }) do
        kept[name] = ActionCache[name]
        ActionCache[name] = fn
    end
    local kept_new = ContextExtractor.new
    ContextExtractor.new = function()
        return { getReadingProgress = function() return { decimal = 0.4, formatted = "40%" } end }
    end
    -- (a book in pages, its checkpoints built as far as the reader wanted: none waits)
    plugin.ui = { document = { file = file, info = { has_pages = true }, getPageCount = function() return 300 end },
        doc_settings = { readSetting = function() end },
        toc = { toc = { { title = "One", page = 1 }, { title = "Two", page = 40 } } } }
    local calls, had = {}, {}
    for name, fn in pairs({
        _xrayPosture = function() return "track" end,
        showCacheViewer = function(_self, info) calls[#calls + 1] = info end,
        _showSectionXrayList = function(_self, opts) calls[#calls + 1] = opts end,
        _showSectionPicker = function(_self, _action, opts) calls[#calls + 1] = opts end,
        _showLiveXray = function(_self, book_file, opts) calls[#calls + 1] = { live = book_file, title = opts.book_title } end,
        _openBookDS = function() return { readSetting = function() return 0.6 end } end,
    }) do
        had[name] = plugin[name]
        plugin[name] = fn
    end
    local function menuOf(scope)
        local b = browser(data, file)
        b.ui = plugin.ui
        b.scope = scope
        b.on_update = function() end
        ui.stack = {}
        UIManager:show(b.menu)
        b:showOptions()
        return b, table.concat(ui:texts(ui:top()), " | ")
    end
    local GROUP = "Section X-Rays (2)…"
    local ok, err = pcall(function()
        local b, texts = menuOf()
        TestRunner:assertTrue(ui:has(GROUP) and ui:has("View earlier version (30%)"), texts)
        -- one row in the menu, its rows in the menu's place, and Back
        ui:tap(GROUP)
        TestRunner:assertEqual(table.concat(ui:texts(ui:top()), " | "), "View \"Part Two\" (pp 40–80)"
            .. " | View Section X-Rays (2) | Build Section X-Ray… | Build for several sections… | Back")
        ui:tap("Back")
        TestRunner:assertTrue(ui:has(GROUP), "the menu again")
        -- the list leaves the X-Ray under it until a section is picked there
        ui:tap(GROUP)
        ui:tap("View Section X-Rays (2)")
        TestRunner:assertEqual(ui:top(), b.menu, "the X-Ray is still there")
        TestRunner:assertEqual(calls[1].file, file)
        calls[1].close_browser()
        calls[1].close_browser()
        TestRunner:assertEqual(ui:top(), nil, "a pick there closes it, once")
        -- a section the reader is in opens in the X-Ray's place
        b = menuOf()
        ui:tap(GROUP)
        ui:tap("View \"Part Two\" (pp 40–80)")
        TestRunner:assertTrue(not UIManager:isWidgetShown(b.menu))
        TestRunner:assertEqual(calls[2].key, "section_xray:2")
        -- a new one: the picker, whose Cancel comes back to this X-Ray
        b = menuOf()
        ui:tap(GROUP)
        ui:tap("Build Section X-Ray…")
        TestRunner:assertTrue(not UIManager:isWidgetShown(b.menu))
        calls[3].on_cancel()
        TestRunner:assertEqual(calls[4].live, file)
        -- the version at the reader's place, to look at
        b = menuOf()
        ui:tap("View earlier version (30%)")
        TestRunner:assertTrue(not UIManager:isWidgetShown(b.menu))
        TestRunner:assertEqual(calls[5].checkpoint, true)
        TestRunner:assertEqual(calls[5].data.progress_decimal, 0.3)
        -- Info ends with where the reader is
        menuOf()
        ui:tap("Info")
        TestRunner:assertTrue(tostring(ui:top().text):find("\n\nYou're at 40%.", 1, true) ~= nil, tostring(ui:top().text))
        -- a section's own view has none of it
        local _b, in_section = menuOf({ label = "Part Two", cache_key = "section_xray:2" })
        TestRunner:assertTrue(in_section:find("Section X-Rays", 1, true) == nil
            and in_section:find("earlier version", 1, true) == nil, in_section)
    end)
    for name, fn in pairs(kept) do ActionCache[name] = fn end
    for _idx, name in ipairs({ "_xrayPosture", "showCacheViewer", "_showSectionXrayList", "_showSectionPicker",
        "_showLiveXray", "_openBookDS" }) do plugin[name] = had[name] end
    ContextExtractor.new = kept_new
    plugin.ui = nil
    if not ok then error(err, 0) end
end)

print("")
print("  [The browser's menu while a build runs or waits (B758)]")

TestRunner:test("the open book's menu shows a running build with its cancel, and no form row beside it", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local XrayAuto = require("koassistant.xray.xray_auto")
    local BookSettings = require("koassistant.books.book_settings")
    local saved_cache, saved_rungs = ActionCache.getXrayCache, ActionCache.getXrayLadder
    local saved_auto = BookSettings.resolveXrayAuto
    local live = { result = "{}", progress_decimal = 0.4 }
    local ladder, auto_on, calls = {}, false, {}
    ActionCache.getXrayCache = function() return live end
    ActionCache.getXrayLadder = function() return ladder end
    BookSettings.resolveXrayAuto = function() return auto_on end
    -- the book is open, and the plugin has the functions a row calls
    plugin.ui = { document = { file = file, info = {}, getPageCount = function() return 300 end }, doc_settings = {} }
    local added = { "_xrayAuthoringMode", "_cancelXrayLadderBuild", "_cancelXrayBackgroundUpdate", "_xrayBuildWindowRow",
        "_xrayAutoPausedLabel", "_xrayStopReasonLabel", "_fireXrayAutoCheckpoints", "_startXrayLadderBuild", "_openBookDS" }
    plugin._xrayAuthoringMode = function() return "extend", 0.4 end
    plugin._cancelXrayLadderBuild = function() calls[#calls + 1] = "cancel build" end
    plugin._cancelXrayBackgroundUpdate = function() calls[#calls + 1] = "cancel update" end
    plugin._xrayBuildWindowRow = function(_self, close)
        return {{ text = "Show build progress…", callback = function()
            close()
            calls[#calls + 1] = "window"
        end }}
    end
    plugin._xrayAutoPausedLabel = function() return "Resume automatic building (paused)…" end
    plugin._xrayStopReasonLabel = function() return nil end
    plugin._fireXrayAutoCheckpoints = function(_self, opts)
        calls[#calls + 1] = "automatic" .. (opts.explicit and " explicit" or "")
    end
    plugin._startXrayLadderBuild = function() calls[#calls + 1] = "resume" end
    plugin._openBookDS = function() return { readSetting = function() return nil end } end
    local function quiet()
        XrayAuto.endLadderBuild()
        XrayAuto.endFlight()
        XrayAuto.clearAutoSuppression(file)
    end
    -- (the browser's list on screen, its menu over it; the open book's
    -- browser has the update and the form)
    local function menuOf()
        local b = browser(data, file)
        b.on_update = function() end
        b.on_extend_rebuild = function() calls[#calls + 1] = "form" end
        ui.stack = {}
        UIManager:show(b.menu)
        b:showOptions()
        return ui:top(), table.concat(ui:texts(ui:top()), " | "), b
    end
    local RUNNING = "Building checkpoints: 1 of 2, to 60%… (tap to cancel)"
    local ok, err = pcall(function()
        quiet()
        -- nothing runs: the form rows, and no row of a build
        local menu, texts, b = menuOf()
        TestRunner:assertTrue(ui:has("Update to…", menu) and ui:has("Rebuild…", menu), texts)
        TestRunner:assertTrue(texts:find("tap to cancel", 1, true) == nil and texts:find("Resume", 1, true) == nil
            and texts:find("Show build progress", 1, true) == nil, "nothing of a build: " .. texts)
        -- a checkpoint build runs: its row first, the way back to its window, no form row
        XrayAuto.beginLadderBuild(file, { 0.6, 0.8 })
        menu, texts, b = menuOf()
        TestRunner:assertEqual(ui:texts(menu)[1], RUNNING, "what runs stands first: " .. texts)
        TestRunner:assertEqual(ui:texts(menu)[2], "Show build progress…")
        TestRunner:assertTrue(not ui:has("Update to…", menu) and not ui:has("Rebuild…", menu),
            "no form beside a running build: " .. texts)
        ui:tap(RUNNING, menu)
        TestRunner:assertEqual(table.concat(calls, ", "), "cancel build")
        TestRunner:assertTrue(not UIManager:isWidgetShown(menu), "the menu closed")
        TestRunner:assertTrue(UIManager:isWidgetShown(b.menu), "the browser stays")
        menu = menuOf()
        ui:tap("Show build progress…", menu)
        TestRunner:assertEqual(calls[#calls], "window")
        TestRunner:assertTrue(not UIManager:isWidgetShown(menu), "the menu makes room for the build's window")
        -- the single update on its way: its cancel row, and the form stays (an update is no build)
        quiet()
        XrayAuto.beginFlight(file)
        menu, texts = menuOf()
        TestRunner:assertEqual(ui:texts(menu)[1], "Updating X-Ray in the background… (tap to cancel)", texts)
        TestRunner:assertTrue(ui:has("Update to…", menu), texts)
        ui:tap("Updating X-Ray in the background… (tap to cancel)", menu)
        TestRunner:assertEqual(calls[#calls], "cancel update")
        -- a build stopped by hand, with checkpoints built: Resume beside the form
        quiet()
        ladder = { { progress_decimal = 0.5 }, { progress_decimal = 0.6 } }
        menu, texts, b = menuOf()
        TestRunner:assertTrue(ui:has("Resume building checkpoints (from 60%)…", menu), texts)
        TestRunner:assertTrue(ui:has("Update to…", menu) and ui:has("Rebuild…", menu), "the form beside it: " .. texts)
        ui:tap("Resume building checkpoints (from 60%)…", menu)
        TestRunner:assertEqual(calls[#calls], "resume")
        TestRunner:assertTrue(not UIManager:isWidgetShown(b.menu),
            "a build started from the menu writes this X-Ray: the browser goes, as for Update to…")
        -- a paused automatic build: its way back in Resume's place, the form still there
        auto_on = true
        XrayAuto.suppressAuto(file)
        menu, texts, b = menuOf()
        TestRunner:assertTrue(ui:has("Resume automatic building (paused)…", menu), texts)
        TestRunner:assertTrue(texts:find("Resume building checkpoints", 1, true) == nil, "one way back, not two: " .. texts)
        TestRunner:assertTrue(ui:has("Update to…", menu), texts)
        ui:tap("Resume automatic building (paused)…", menu)
        TestRunner:assertEqual(calls[#calls], "automatic explicit")
        TestRunner:assertTrue(not UIManager:isWidgetShown(b.menu), "and here too")
        -- another book's browser (this one is not open): nothing of the open book's build
        quiet()
        auto_on = false
        XrayAuto.beginLadderBuild("/b/another.epub", { 0.6, 0.8 })
        plugin.ui.document.file = "/b/another.epub"
        local closed = browser(data, file)
        ui.stack = {}
        UIManager:show(closed.menu)
        closed:showOptions()
        texts = table.concat(ui:texts(ui:top()), " | ")
        TestRunner:assertTrue(texts:find("tap to cancel", 1, true) == nil and texts:find("Show build progress", 1, true) == nil
            and texts:find("Resume", 1, true) == nil, "another book's build is not this menu's: " .. texts)
    end)
    quiet()
    ActionCache.getXrayCache, ActionCache.getXrayLadder = saved_cache, saved_rungs
    BookSettings.resolveXrayAuto = saved_auto
    plugin.ui = nil
    for _idx, name in ipairs(added) do plugin[name] = nil end
    if not ok then error(err, 0) end
end)

print("")
print("  [Full View, the AI Wiki's window and the line for another book (B967, B968)]")

TestRunner:test("Full View's Delete asks whether the earlier versions are kept, as the menu's Delete does", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local had_viewer = package.loaded["koassistant.ui.chatgptviewer"]
    local saved_count, saved_prepared = ActionCache.getXrayCheckpointCount, ActionCache.getXrayLadderCount
    package.loaded["koassistant.ui.chatgptviewer"] = { new = function(_cls, o) o._widget = "full"; return o end }
    local versions, prepared = 2, 0
    ActionCache.getXrayCheckpointCount = function() return versions end
    ActionCache.getXrayLadderCount = function() return prepared end
    local ok, err = pcall(function()
        local function fullView(b)
            ui.stack = {}
            b:showFullView()
            local w = ui:top()
            TestRunner:assertTrue(w and w._widget == "full", "Full View is shown")
            return w
        end
        local b = browser(data, file)
        local picks = {}
        b.on_delete = function(keep) picks[#picks + 1] = tostring(keep) end
        -- two earlier versions: the window gets the menu's own choice
        local w = fullView(b)
        local choice = require("koassistant.xray.xray_rows").deleteChoice(file)
        TestRunner:assertEqual(w.delete_title, choice.title, "the question the menu's Delete asks")
        TestRunner:assertEqual(#w.delete_options, 2)
        TestRunner:assertEqual(w.delete_options[1].text, "Archive X-Ray (keep 2 versions)")
        TestRunner:assertEqual(w.delete_options[2].text, "Delete X-Ray and 2 versions")
        -- the window hands a row's `arg` to on_delete: the pick reaches the delete
        w.on_delete(w.delete_options[1].arg)
        w.on_delete(w.delete_options[2].arg)
        TestRunner:assertEqual(table.concat(picks, " "), "true false", "Archive keeps the versions, Delete takes them")
        -- only prepared checkpoints: one confirm that names them, nothing to keep
        versions, prepared = 0, 3
        w = fullView(b)
        TestRunner:assertEqual(w.delete_options, nil)
        TestRunner:assertTrue(w.delete_title:find("Its 3 checkpoints are deleted with it", 1, true) ~= nil, w.delete_title)
        -- no versions at all: the window's own plain confirm
        versions, prepared = 0, 0
        w = fullView(b)
        TestRunner:assertEqual(w.delete_options, nil)
        TestRunner:assertEqual(w.delete_title, nil)
        -- a section X-Ray owns no versions: never the choice
        versions = 2
        b.scope = { label = "Part One" }
        w = fullView(b)
        TestRunner:assertEqual(w.delete_options, nil, "a section X-Ray")
        TestRunner:assertEqual(w.delete_title, nil, "a section X-Ray")
        -- an X-Ray that cannot be deleted from here: no Delete, no question
        w = fullView(browser(data, file))
        TestRunner:assertEqual(w.on_delete, nil)
        TestRunner:assertEqual(w.delete_options, nil)
        TestRunner:assertEqual(w.delete_title, nil)
    end)
    package.loaded["koassistant.ui.chatgptviewer"] = had_viewer
    ActionCache.getXrayCheckpointCount, ActionCache.getXrayLadderCount = saved_count, saved_prepared
    if not ok then error(err, 0) end
end)

TestRunner:test("an AI Wiki's window is handed the reader's settings, as Full View is", function()
    local data, file = KoaMock.xray("Mock Series 3")
    local gil = entry(data, "characters", "Gil Rook")
    local had_viewer = package.loaded["koassistant.ui.chatgptviewer"]
    -- (the window's two helpers for an AI Wiki entry say what they were asked)
    package.loaded["koassistant.ui.chatgptviewer"] = { new = function(_cls, o) return o end,
        wikiExport = function(name, title, author, entry)
            return { name = name, title = title, author = author, entry = entry }
        end,
        wikiInfo = function(plugin, entry) return { plugin = plugin, entry = entry } end }
    local ok, err = pcall(function()
        local b = browser(data, file)
        ui.stack = {}
        local saved_entry = { result = "A grafter." }
        local saved_author, chat_author = b.metadata.book_author, nil
        b.metadata.book_author = "The Mock Author"
        b.metadata.plugin._buildLaunchChatCallback = function(_p, _file, _title, author)
            chat_author = author
            return function() end
        end
        b:showWikiViewer(gil, "characters", saved_entry, "Gil Rook")
        b.metadata.plugin._buildLaunchChatCallback, b.metadata.book_author = nil, saved_author
        local wiki = ui:top()
        TestRunner:assertEqual(wiki.text, "A grafter.")
        TestRunner:assertTrue(wiki.configuration ~= nil and wiki.configuration == b.metadata.configuration,
            "the text size and the Markdown choice come from the reader's settings")
        -- Export and About this result…, as every saved result has them
        TestRunner:assertEqual(wiki.cache_metadata.name, "Gil Rook", "the export names the entry")
        TestRunner:assertEqual(wiki.cache_metadata.title, b.metadata.title, "and its book")
        -- (the browser's facts hold the author as book_author: this window read
        -- a field that is never there, so the author was missing everywhere)
        TestRunner:assertEqual(wiki.cache_metadata.author, "The Mock Author", "with its author")
        TestRunner:assertEqual(wiki._artifact_book_author, "The Mock Author")
        TestRunner:assertEqual(chat_author, "The Mock Author", "and → Chat about the entry names them")
        TestRunner:assertTrue(wiki.cache_metadata.entry == saved_entry and wiki._info_text.entry == saved_entry,
            "both are made from the saved entry")
        TestRunner:assertTrue(wiki._info_text.plugin == b.metadata.plugin)
        ui.stack = {}
        b:showFullView()
        TestRunner:assertTrue(ui:top().configuration == wiki.configuration, "the same table Full View hands its window")
    end)
    package.loaded["koassistant.ui.chatgptviewer"] = had_viewer
    if not ok then error(err, 0) end
end)

TestRunner:test("the page's line for another book of the group runs on past a short first sentence", function()
    local saved_also = ActionCache.alsoInGroup
    local long_text = "Is now dead. " .. string.rep("Before that she kept the nets at the weir and taught the knots. ", 6)
    ActionCache.alsoInGroup = function()
        return {
            { title = "Mock Series 2", direction = "earlier",
              item = { name = "Tamsin Vael", description = "Is now dead. Before that she kept the nets at the weir." } },
            { title = "Mock Series 1", direction = "earlier", item = { name = "Tamsin Vael", description = long_text } },
            { title = "Mock Series 0", direction = "earlier", item = { name = "Tamsin Vael" } },
        }
    end
    local h
    local ok, err = pcall(function()
        h = connectionsHarness()
        local text = h.page.text
        TestRunner:assertTrue(text:find("In other books of the group:", 1, true) ~= nil, "the block is on the page")
        TestRunner:assertTrue(text:find("Mock Series 2: Is now dead. Before that she kept the nets at the weir.", 1, true) ~= nil,
            "a first sentence of three words is not all the page says of that book")
        -- a long text is cut where the lists cut theirs, the cut marked
        local line = text:match("Mock Series 1: ([^\n]*)")
        TestRunner:assertTrue(line ~= nil and #line <= 223 and line:sub(-3) == "\u{2026}"
            and line:find("Is now dead. Before that she kept the nets", 1, true) == 1, tostring(line))
        TestRunner:assertEqual(line, require("koassistant.xray.xray_card").listLine({ description = long_text }),
            "the lists' own line, whole (no name is cut from its start)")
        -- an entry with no text: the book alone
        TestRunner:assertTrue(text:find("\nMock Series 0\n", 1, true) ~= nil or text:sub(-14) == "\nMock Series 0", text:sub(-80))
    end)
    if h then h.restore() end
    ActionCache.alsoInGroup = saved_also
    if not ok then error(err, 0) end
end)

print("  [An open X-Ray follows a write of its book's X-Ray (B986)]")

-- main.lua's own words for a saved X-Ray's facts (cut with the three helpers
-- they call) and its handler of the cache's edit hook, so the open, the
-- reload and the hand-off between the cache and the pages run the real thing
local function mainCut()
    local here = debug.getinfo(1, "S").source:match("@?(.*)")
    local root = here:gsub("/?tests/unit/[^/]+$", "")
    if root == "" then root = "." end
    local fh = assert(io.open(root .. "/main.lua", "r"))
    local src = fh:read("*all")
    fh:close()
    local h1 = assert(src:find("\nlocal function formatCacheSourceLabel(", 1, true), "the source label's function")
    local h2 = assert(src:find("\n--- The cautions about how a saved result was made", h1, true), "the end of the Info text's function")
    local m1 = assert(src:find("\nfunction AskGPT:_xrayBrowserFacts(", 1, true), "main.lua has no AskGPT:_xrayBrowserFacts")
    local m2 = assert(src:find("\nend\n", m1, true))
    local AskGPT = assert(load(table.concat({
        "local _, T, formatRelativeTime = ...",
        "local AskGPT = {}",
        src:sub(h1 + 1, h2),
        src:sub(m1 + 1, m2 + 4),
        "return AskGPT",
    }, "\n"), "=main.lua (cut: the facts)"))(function(text) return text end,
        function(text, a, b)
            local args = { a, b }
            return (text:gsub("%%(%d)", function(d) return tostring(args[tonumber(d)]) end))
        end,
        function() return "just now" end)
    local k1 = assert(src:find("\n  ActionCache.on_xray_edited = function(file)\n", 1, true), "the edit hook's handler")
    local k2 = assert(src:find("\n  end\n", k1, true))
    local install = assert(load("local ActionCache, self_ref, require, package = ...\n" .. src:sub(k1 + 1, k2 + 6),
        "=main.lua (cut: the edit hook)"))
    return AskGPT, install, src
end

-- A book's X-Ray open in the browser, and the cache as the pages read it:
-- `live` is what the book holds (a write replaces it), `newer` the X-Ray a
-- checkpoint or an update brings (one entry more, one entry's text changed).
-- The next tick is a queue the test runs by hand.
local function followHarness()
    local AskGPT, install = mainCut()
    local data, file = KoaMock.xray("Mock Series 3")
    local newer = KoaMock.xray("Mock Series 3")
    table.insert(newer.characters, { name = "Nell Farrow", role = "Supporting", description = "Keeps the gate at the weir." })
    entry(newer, "characters", "Gil Rook").description = "Now the head grafter."
    local h = { file = file, data = data, reads = 0, shown = {}, queue = {}, archived = {} }
    h.live = { result = XrayParser.serialize(data), progress_decimal = 0.28, timestamp = 1700000000,
        model = "first-model", used_book_text = true }
    h.newer = { result = XrayParser.serialize(newer), progress_decimal = 0.67, timestamp = 1700000600,
        model = "second-model", used_book_text = true, used_highlights = true, previous_progress_decimal = 0.28 }
    local saved_cache, saved_overlay_fn, saved_set = ActionCache.getXrayCache, ActionCache.matchOverlay, ActionCache.set
    local saved_push = ActionCache.pushXrayCheckpoint
    ActionCache.pushXrayCheckpoint = function(_file, version) h.archived[#h.archived + 1] = version; return true end
    local saved_hook, saved_tick, saved_facts = ActionCache.on_xray_edited, UIManager.nextTick, plugin._xrayBrowserFacts
    ActionCache.getXrayCache = function(f)
        if f ~= file then return nil end
        h.reads = h.reads + 1
        return h.live
    end
    ActionCache.matchOverlay = function() return {} end
    -- a write keeps what was written, as the book's file would (no file here)
    ActionCache.set = function(f, key, result, progress, meta)
        if f == file and key == ActionCache.XRAY_CACHE_KEY then
            local e = { result = result, progress_decimal = progress }
            for k, v in pairs(meta or {}) do e[k] = v end
            h.live = e
        end
        return true
    end
    UIManager.nextTick = function(_self, fn) h.queue[#h.queue + 1] = fn end
    plugin._xrayBrowserFacts = AskGPT._xrayBrowserFacts
    -- (the first page counts the chats about its book: none, and the book is no file here)
    local Chats = require("koassistant.chat.chat_history_manager")
    local saved_chats = Chats.getChatsUnified
    Chats.getChatsUnified = function() return {} end
    local b = browser(data, file)
    b.menu.switchItemTable = function(_menu, title, items) h.shown[#h.shown + 1] = { title = title, items = items } end
    plugin:_xrayBrowserFacts(h.live, b.metadata)
    h.b, h.facts = b, AskGPT
    -- the cache's hook as main.lua sets it, with this browser as the open one
    function h.hook()
        install(ActionCache, { _refreshMarksSoon = function() end },
            function() return { changed = function() end } end,
            { loaded = { ["koassistant.xray.xray_browser"] = b } })
    end
    function h.tick()
        local run = h.queue
        h.queue = {}
        for _idx, fn in ipairs(run) do fn() end
    end
    function h.restore()
        ActionCache.getXrayCache, ActionCache.matchOverlay, ActionCache.set = saved_cache, saved_overlay_fn, saved_set
        ActionCache.pushXrayCheckpoint = saved_push
        ActionCache.on_xray_edited, UIManager.nextTick, plugin._xrayBrowserFacts = saved_hook, saved_tick, saved_facts
        Chats.getChatsUnified = saved_chats
    end
    return h
end

TestRunner:test("a saved X-Ray's facts are worded by one function, every field each time", function()
    local AskGPT, _install, src = mainCut()
    local export = { cache_type = "xray", book_title = "The Orchard", progress_decimal = 0.28, model = "first-model",
        timestamp = 1700000000, used_annotations = true }
    -- the facts of the X-Ray from before are in the table already
    local into = { title = "The Orchard", progress = "28%", used_annotations = true, merged_from = { "x" },
        merged_from_books = "Mock Series 2", cache_metadata = export }
    local same = AskGPT:_xrayBrowserFacts({ progress_decimal = 0.67, previous_progress_decimal = 0.28,
        timestamp = 1700000600, model = "second-model", used_book_text = true, used_highlights = true }, into)
    TestRunner:assertTrue(same == into, "the table it was handed")
    TestRunner:assertEqual(into.progress, "67%")
    TestRunner:assertEqual(into.previous_progress, "28%")
    TestRunner:assertEqual(into.model, "second-model")
    TestRunner:assertEqual(into.timestamp, 1700000600)
    TestRunner:assertEqual(into.used_highlights, true, "the stamps are the new X-Ray's")
    TestRunner:assertEqual(into.used_annotations, nil, "a stamp the new X-Ray does not carry is gone")
    TestRunner:assertTrue(into.merged_from == nil and into.merged_from_books == nil, "and so are the merges of the one before")
    TestRunner:assertEqual(into.title, "The Orchard", "what is not the X-Ray's own stays")
    TestRunner:assertEqual(into.source_label, "Based on extracted document text")
    TestRunner:assertTrue(into.formatted_date:find("(just now)", 1, true) ~= nil, into.formatted_date)
    TestRunner:assertTrue(into.info_popup_text:find("Progress: 67% (updated from 28%)", 1, true) ~= nil
        and into.info_popup_text:find("Model: second-model", 1, true) ~= nil, into.info_popup_text)
    TestRunner:assertTrue(export.progress_decimal == 0.67 and export.model == "second-model"
        and export.timestamp == 1700000600 and export.used_annotations == nil and export.used_book_text == true
        and export.book_title == "The Orchard", "an export says the new X-Ray's facts")
    -- a whole X-Ray
    local whole = AskGPT:_xrayBrowserFacts({ progress_decimal = 1, full_document = true, timestamp = 1700000600 }, {})
    TestRunner:assertEqual(whole.progress, "Complete")
    TestRunner:assertTrue(whole.info_popup_text:find("Progress:", 1, true) == nil, whole.info_popup_text)
    -- the open of a saved X-Ray words them through it, and types none itself
    local s1 = assert(src:find("\nfunction AskGPT:showCacheViewer(", 1, true))
    local body = src:sub(s1, assert(src:find("\nend\n", s1, true)))
    TestRunner:assertTrue(body:find("self:_xrayBrowserFacts(cache_info.data, {", 1, true) ~= nil,
        "showCacheViewer hands the entry to the one function")
    for _idx, typed in ipairs({ "formatted_date =", "used_highlights =", "merged_from =", "source_label =" }) do
        TestRunner:assertTrue(body:find(typed, 1, true) == nil, "showCacheViewer types a fact itself: " .. typed)
    end
end)

TestRunner:test("a checkpoint installed under the open first page shows there: title, rows, facts", function()
    local h = followHarness()
    local ok, err = pcall(function()
        local b = h.b
        h.hook()
        TestRunner:assertTrue(b:buildMainTitle():find("X-Ray (28%)", 1, true) == 1, b:buildMainTitle())
        -- the real install, through the cache's own write and its hook
        TestRunner:assertTrue(ActionCache.promoteXrayLadderRung(h.file, h.newer, 0, { manual = true }), "the install")
        TestRunner:assertTrue(#h.archived == 1 and h.archived[1].progress_decimal == 0.28, "the one it replaced is kept")
        TestRunner:assertEqual(#h.shown, 0, "nothing is drawn inside the write")
        TestRunner:assertEqual(#h.queue, 1, "one read waits for the next tick")
        h.tick()
        TestRunner:assertEqual(#h.shown, 1, "the first page is drawn again, once")
        TestRunner:assertTrue(h.shown[1].title:find("X-Ray (67%)", 1, true) == 1, h.shown[1].title)
        TestRunner:assertTrue(b.current_title == h.shown[1].title, "and the browser knows its title")
        TestRunner:assertTrue(pcall(entry, b.xray_data, "characters", "Nell Farrow"), "the new entry is in the X-Ray shown")
        TestRunner:assertEqual(entry(b.xray_data, "characters", "Gil Rook").description, "Now the head grafter.")
        -- its rows were built on the new X-Ray
        local counts = {}
        for _idx, row in ipairs(h.shown[1].items) do counts[#counts + 1] = tostring(row.mandatory or "") end
        local n = #b.xray_data.characters
        TestRunner:assertEqual(n, #h.data.characters + 1, "one character more than the X-Ray from before")
        TestRunner:assertTrue((" " .. table.concat(counts, " ") .. " "):find(" " .. n .. " ", 1, true) ~= nil,
            "a row counts the characters of the new X-Ray: " .. table.concat(counts, ", "))
        -- the facts are the installed X-Ray's
        TestRunner:assertEqual(b.metadata.progress, "67%")
        TestRunner:assertEqual(b.metadata.model, "second-model")
        TestRunner:assertEqual(b.metadata.timestamp, 1700000600)
        TestRunner:assertEqual(b.metadata.used_highlights, true, "a chat about an entry is judged by the new X-Ray's stamps")
        TestRunner:assertEqual(b.metadata.previous_progress, nil, "a checkpoint is no update of the one before")
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("an update that ends behind the page reaches the open X-Ray the same way", function()
    local h = followHarness()
    local ok, err = pcall(function()
        local b = h.b
        h.hook()
        -- the write an update's end makes (WriteBack.commitXray ends in it)
        local meta = {}
        for k, v in pairs(h.newer) do if k ~= "result" and k ~= "progress_decimal" then meta[k] = v end end
        TestRunner:assertTrue(ActionCache.setXrayCache(h.file, h.newer.result, 0.67, meta), "the write")
        h.tick()
        TestRunner:assertEqual(#h.shown, 1)
        TestRunner:assertTrue(h.shown[1].title:find("X-Ray (67%)", 1, true) == 1, h.shown[1].title)
        TestRunner:assertEqual(b.metadata.previous_progress, "28%", "Info says what it was updated from")
        TestRunner:assertTrue(b.metadata.info_popup_text:find("Progress: 67% (updated from 28%)", 1, true) ~= nil,
            b.metadata.info_popup_text)
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("the writes of one step are read once, and a read by whoever wrote leaves nothing to do", function()
    local h = followHarness()
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local saved_edit = WriteBack.editLiveXray
    local ok, err = pcall(function()
        local b = h.b
        h.live = h.newer
        -- two writes in one step (an install writes the X-Ray under two keys; a rename writes two files)
        b:liveChanged(h.file)
        b:liveChanged(h.file)
        TestRunner:assertEqual(#h.queue, 2)
        h.reads = 0
        h.tick()
        TestRunner:assertEqual(#h.shown, 1, "one read, one drawing")
        -- the writer reads it again itself (a merge of duplicates, a story guide's step): nothing is left
        b:liveChanged(h.file)
        TestRunner:assertTrue(b:reloadLiveMain(h.file), "the writer's own read")
        TestRunner:assertEqual(#h.shown, 2)
        h.tick()
        TestRunner:assertEqual(#h.shown, 2, "no second read at the tick")
        -- the browser's own edit holds what it wrote: no read at all
        WriteBack.editLiveXray = function(f)
            b:liveChanged(f)
            return true, nil, XrayParser.parse(h.newer.result)
        end
        h.reads = 0
        TestRunner:assertTrue(b:_commitDormantOp(function() return true end, "Done."), "the edit")
        h.tick()
        TestRunner:assertEqual(h.reads, 0, "the X-Ray is not read again after the browser's own edit")
        TestRunner:assertEqual(#h.shown, 3, "the edit draws the first page itself, once")
    end)
    WriteBack.editLiveXray = saved_edit
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("a list or an entry's page that is open stays; the first page behind it is the new one", function()
    local h = followHarness()
    local ok, err = pcall(function()
        local b = h.b
        local old_rows = { "the first page's rows from before" }
        local old_gil = entry(h.data, "characters", "Gil Rook")
        -- the reader is in a list (or on an entry's page over it): the first page waits in the way back
        b.nav_stack = { { title = b:buildMainTitle(), items = old_rows } }
        h.live = h.newer
        b:liveChanged(h.file)
        h.tick()
        TestRunner:assertEqual(#h.shown, 0, "the page on screen is not drawn again")
        -- a row of the list from before opens the entry as the X-Ray holds it now
        local now = b:_currentEntry(old_gil, "characters")
        TestRunner:assertTrue(now ~= old_gil, "the entry of the new X-Ray")
        TestRunner:assertEqual(now.description, "Now the head grafter.")
        -- the list's own way back draws the first page of the new X-Ray
        b:navigateBack()
        TestRunner:assertEqual(#h.shown, 1, "the first page is drawn where the reader goes back to it")
        TestRunner:assertTrue(h.shown[1].title:find("X-Ray (67%)", 1, true) == 1, h.shown[1].title)
        TestRunner:assertTrue(b.current_title:find("X-Ray (67%)", 1, true) == 1, "and the browser knows its title: " .. tostring(b.current_title))
        TestRunner:assertTrue(h.shown[1].items ~= old_rows, "its rows are not the rows from before")
        local counts = {}
        for _idx, row in ipairs(h.shown[1].items) do counts[#counts + 1] = tostring(row.mandatory or "") end
        TestRunner:assertTrue((" " .. table.concat(counts, " ") .. " "):find(" " .. #b.xray_data.characters .. " ", 1, true) ~= nil,
            "a row counts the characters of the new X-Ray: " .. table.concat(counts, ", "))
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("another book's write, a section's view, an earlier version and a closed browser read nothing", function()
    local h = followHarness()
    local ok, err = pcall(function()
        local b = h.b
        h.live = h.newer
        b:liveChanged("/books/another.epub")
        TestRunner:assertEqual(#h.queue, 0, "another book's X-Ray")
        b.scope = { label = "Part One" }
        b:liveChanged(h.file)
        TestRunner:assertEqual(#h.queue, 0, "a section's view is not the book's X-Ray")
        TestRunner:assertTrue(b:reloadLiveMain(h.file) == false)
        b.scope = nil
        b.metadata.checkpoint = true
        b:liveChanged(h.file)
        TestRunner:assertEqual(#h.queue, 0, "an earlier version stays the version it is")
        b.metadata.checkpoint = nil
        -- closed between the write and the tick
        b:liveChanged(h.file)
        TestRunner:assertEqual(#h.queue, 1)
        local menu = b.menu
        b.menu = nil
        h.reads = 0
        h.tick()
        TestRunner:assertTrue(h.reads == 0 and #h.shown == 0, "a closed browser reads nothing")
        b:liveChanged(h.file)
        TestRunner:assertEqual(#h.queue, 0, "and hears nothing")
        -- opened anew between the write and the tick: the new view was read at its open
        b.menu = menu
        b:liveChanged(h.file)
        b._reload_token = nil
        h.tick()
        TestRunner:assertTrue(h.reads == 0 and #h.shown == 0, "a view opened after the write is not read twice")
        local here = debug.getinfo(1, "S").source:match("@?(.*)")
        local root = here:gsub("/?tests/unit/[^/]+$", "")
        if root == "" then root = "." end
        local fh = assert(io.open(root .. "/koassistant/xray/xray_browser.lua", "r"))
        local src = fh:read("*all")
        fh:close()
        local s1 = assert(src:find("\nfunction XrayBrowser:show(", 1, true))
        TestRunner:assertTrue(src:sub(s1, s1 + 2000):find("self._reload_token = nil", 1, true) ~= nil,
            "every open forgets a read that waited for the view before")
    end)
    h.restore()
    if not ok then error(err, 0) end
end)

print("  [Two people of one name (B1004)]")

-- The orchard at 20% with one Gil Rook, at 40% with his son too, at 60% with
-- news of both, as three versions of one X-Ray; `at` 40 is the reader's
local function sonVersions()
    local before, now, later = (KoaMock.xray("Mock Series 3")), withSon((KoaMock.xray("Mock Series 3"))),
        withSon((KoaMock.xray("Mock Series 3")))
    entry(before, "characters", "Gil Rook").aliases = { "the grafter" }
    require("koassistant.xray.xray_entry").begin(before, 20)
    local _d, ids = withSon((KoaMock.xray("Mock Series 3")))
    numbered(later, ids.son).description = "He keeps the bees and mends the hives."
    return { { at = 0.2, data = before }, { at = 0.4, data = now, now = true }, { at = 0.6, data = later } }, ids
end
-- a page's own words, without its first lines (the step and what is said of it)
local function told(win) return win.text:match("\n\n(.*)$") end

TestRunner:test("History of one of two: that one's versions alone", function()
    local versions, ids = sonVersions()
    local h = historyHarness(versions, 0.45)
    run(h, function()
        h.b.xray_data = XrayParser.parse(ActionCache.getXrayCache(h.b.metadata.book_file).result)
        h.b:showItemDetail(numbered(h.b.xray_data, ids.son), "characters", "Gil Rook")
        local win = versionByVersion(ui:top())
        TestRunner:assertTrue(told(win):find("He keeps the bees.", 1, true) ~= nil, win.text)
        TestRunner:assertEqual(pageRows(win)[1], "◀ | Later (asks first) ▶",
            "nothing at 20%: the only Gil Rook there is his father")
        ui:tap("Later (asks first) ▶", win)
        sayYes(ui:top())
        TestRunner:assertTrue(told(ui:top()):find("He keeps the bees and mends the hives.", 1, true) ~= nil, ui:top().text)
        ui:tap("← Gil Rook", ui:top())
        h.b:showItemDetail(numbered(h.b.xray_data, ids.father), "characters", "Gil Rook")
        win = versionByVersion(ui:top())
        TestRunner:assertTrue(win.text:find("Up to 40%\nYour X-Ray shows this now.\nUnchanged since 20%.", 1, true) == 1, win.text)
        TestRunner:assertTrue(not win.text:find("bees", 1, true), "no word of his son's: " .. win.text)
        ui:tap("Later (asks first) ▶", win)
        sayYes(ui:top())
        TestRunner:assertTrue(told(ui:top()):find("grafts the salt-apple rows", 1, true) ~= nil
            and not ui:top().text:find("bees", 1, true), "nor at 60%: " .. ui:top().text)
    end)
end)

TestRunner:test("History of one of two in an X-Ray that was built anew: the one whose text is nearest", function()
    local versions, ids = sonVersions()
    -- the 60% one is from another build: other numbers, the two in the other order
    local anew = KoaMock.xray("Mock Series 3")
    local gil = entry(anew, "characters", "Gil Rook")
    for i, it in ipairs(anew.characters) do if it == gil then table.remove(anew.characters, i) break end end
    table.insert(anew.characters, 1, { name = "Gil Rook", identity = "The grafter's son, who keeps the bees.",
        description = "He sells the honey." })
    table.insert(anew.characters, gil)
    versions[3].data = require("koassistant.xray.xray_entry").begin(anew, 60)
    local h = historyHarness(versions, 0.45)
    run(h, function()
        h.b.xray_data = XrayParser.parse(ActionCache.getXrayCache(h.b.metadata.book_file).result)
        h.b:showItemDetail(numbered(h.b.xray_data, ids.son), "characters", "Gil Rook")
        TestRunner:assertEqual(pageRows(versionByVersion(ui:top()))[1], "◀ | Later (asks first) ▶")
        ui:tap("Later (asks first) ▶", ui:top())
        sayYes(ui:top())
        TestRunner:assertTrue(told(ui:top()):find("He sells the honey.", 1, true) ~= nil, ui:top().text)
    end)
end)

-- main.lua's own way from a tapped name to its card and on to the full entry,
-- cut whole from the source: `open(word)` runs it for the orchard's X-Ray and
-- answers with the card's hit and what a tap on the card does
local function cardOpener(Dialogs, file)
    local _facts, _install, src = mainCut()
    local parts = { "local _, T, logger, UIManager, Dialogs, configuration = ...", "local AskGPT = {}" }
    for _idx, name in ipairs({ "_openXrayEntityDirect", "openXrayCard" }) do
        local s1 = assert(src:find("\nfunction AskGPT:" .. name .. "(", 1, true), "main.lua has no AskGPT:" .. name)
        local s2 = assert(src:find("\nend\n", s1, true))
        parts[#parts + 1] = src:sub(s1 + 1, s2 + 4)
    end
    parts[#parts + 1] = "return AskGPT"
    local AskGPT = assert(load(table.concat(parts, "\n"), "=main.lua (cut: the card's opener)"))(
        function(text) return text end, function(text) return text end,
        { dbg = function() end }, UIManager, Dialogs, { features = {} })
    local askgpt = setmetatable({
        ui = {}, settings = plugin.settings, updateConfigFromSettings = function() end,
        action_service = { getAction = function()
            return { id = "xray_lookup", text = "Look up", local_handler = "xray_lookup" }
        end },
        _xrayAheadEnabled = function() return false end,
        _xrayReaderPosition = function() return 0.45 end,
    }, { __index = AskGPT })
    return function(word)
        local XrayCard = require("koassistant.xray.xray_card")
        local show, shown = XrayCard.show, nil
        -- (part = a finger on that one of several, else a tap that names nobody)
        XrayCard.show = function(hit, opts)
            shown = { hit = hit, tap = function(part) opts.on_full(part and hit.choices[part] or hit) end }
        end
        local ok, err = pcall(askgpt.openXrayCard, askgpt, word, { document_path = file })
        XrayCard.show = show
        if not ok then error(err, 0) end
        return assert(shown, "no card for " .. word)
    end
end

-- The two Gil Rooks' X-Ray, the browser's pages replaced by notes of what was
-- opened: `fn(open, opened, ids, lookUp)`, lookUp = a word looked up with no
-- card before it. opts: `ledger` = the X-Ray's list of names from earlier
-- books, `unnumbered` = an X-Ray from before the entries had numbers, `section`
-- = the two are in a section's X-Ray, and the book's own has a lane named after
-- them alone
local function withTwoRooks(fn, opts)
    opts = opts or {}
    local versions, ids = sonVersions()
    local data, sections = versions[2].data, {}
    data[XrayParser.DORMANT_KEY] = opts.ledger
    if opts.unnumbered then require("koassistant.xray.xray_entry").strip(data) end
    if opts.section then
        sections[1] = { key = "section_xray:2", label = "Part Two", data = { result = XrayParser.serialize(data) } }
        local whole = KoaMock.xray("Mock Series 3")
        entry(whole, "characters", "Gil Rook").name = "Gil Rook's Lane"
        versions[2].data = whole
    end
    local h = historyHarness(versions, 0.45)
    local had_dialogs = package.loaded["koassistant.ui.dialogs"]
    local had_guide = package.loaded["koassistant.xray.story_guide_import"]
    local had = {}
    for _idx, name in ipairs({ "show", "showCategoryItems", "showItemDetail", "showSearchResults", "showDormantList",
            "_dormantRows", "showDormantDetail" }) do
        had[name] = rawget(XrayBrowser, name)
    end
    local saved_overlay_fn, saved_sections = ActionCache.matchOverlay, ActionCache.getSectionXrays
    ActionCache.matchOverlay = function() return {} end
    ActionCache.getSectionXrays = function() return sections end
    local ok, err = pcall(run, h, function()
        package.loaded["koassistant.xray.story_guide_import"] = { settle = function() end }
        package.loaded["koassistant.ui.dialogs"] = nil
        local Dialogs = require("koassistant.ui.dialogs")
        local XrayEntry = require("koassistant.xray.xray_entry")
        local file, opened = h.b.metadata.book_file, {}
        XrayBrowser.show = function(_self, _data, facts)
            opened[#opened + 1] = facts and facts.scope and "the section's X-Ray" or "the X-Ray"
        end
        XrayBrowser.showCategoryItems = function() end
        XrayBrowser.showItemDetail = function(_self, item)
            opened[#opened + 1] = XrayEntry.idOf(item) or item.description:find("bees", 1, true) and "the son" or "the father"
        end
        XrayBrowser.showSearchResults = function(_self, query) opened[#opened + 1] = "the search for " .. query end
        XrayBrowser.showDormantList = function() end
        XrayBrowser._dormantRows = function() return {} end
        XrayBrowser.showDormantDetail = function(_self, _place, stub) opened[#opened + 1] = stub.name .. ", " .. stub.category end
        fn(cardOpener(Dialogs, file), opened, ids, function(word)
            Dialogs.executeDirectAction({}, { id = "xray_lookup", text = "Look up", local_handler = "xray_lookup" },
                word, { features = {} }, plugin, { document_path = file })
        end)
    end)
    for name, was in pairs(had) do XrayBrowser[name] = was end
    ActionCache.matchOverlay, ActionCache.getSectionXrays = saved_overlay_fn, saved_sections
    package.loaded["koassistant.ui.dialogs"] = had_dialogs
    package.loaded["koassistant.xray.story_guide_import"] = had_guide
    if not ok then error(err, 0) end
end
local function list(t) return table.concat(t, " | ") end

TestRunner:test("the card of a name one of the two alone has: its tap opens that one, and no other", function()
    withTwoRooks(function(open, opened, ids)
        local before = ui:top()
        local card = open("young Rook")
        TestRunner:assertTrue(card.hit.choices == nil, "nobody else is called that")
        card.tap()
        TestRunner:assertEqual(list(opened), list({ "the X-Ray", ids.son }), "the son's page")
        open("the grafter").tap()
        TestRunner:assertEqual(opened[4], ids.father)
        TestRunner:assertEqual(#opened, 4)
        TestRunner:assertTrue(ui:top() == before, "and nothing was asked")
    end)
end)

TestRunner:test("the card of the name both have: a finger on one of them opens that one, though both have the very same name (B1049)", function()
    withTwoRooks(function(open, opened, ids)
        local before = ui:top()
        local card = open("Gil Rook")
        TestRunner:assertEqual(#(card.hit.choices or {}), 2, "both are on it")
        card.tap(2)
        TestRunner:assertEqual(list(opened), list({ "the X-Ray", ids.son }))
        card.tap(1)
        TestRunner:assertEqual(opened[4], ids.father)
        TestRunner:assertTrue(ui:top() == before, "and nothing was asked")
    end)
end)

TestRunner:test("a person and a word of the very same name, both from an earlier book: each one's card opens its own page", function()
    local function known(category) return { name = "Keelson", category = category, source = "Mock Series 1", description = "Of the " .. category .. "." } end
    withTwoRooks(function(open, opened)
        local card = open("Keelson")
        TestRunner:assertEqual(card.hit.source .. " " .. #card.hit.choices, "carried 2")
        card.tap(2)
        card.tap(1)
        TestRunner:assertEqual(list(opened), "the X-Ray | Keelson, lexicon | the X-Ray | Keelson, characters")
    end, { ledger = { known("characters"), known("lexicon") } })
end)

TestRunner:test("nor does it take numbers to open the right one of the two: an X-Ray from before them", function()
    withTwoRooks(function(open, opened)
        local card = open("Gil Rook")
        TestRunner:assertEqual(#(card.hit.choices or {}), 2, "both are on it")
        card.tap(2)
        card.tap(1)
        TestRunner:assertEqual(list(opened), "the X-Ray | the son | the X-Ray | the father")
    end, { unnumbered = true })
end)

TestRunner:test("two of one name in a section's X-Ray: the tapped one opens there, and the question is about those two", function()
    withTwoRooks(function(open, opened)
        local card = open("Gil Rook")
        TestRunner:assertEqual(card.hit.source .. " " .. #(card.hit.choices or {}), "section 2")
        card.tap(2)
        TestRunner:assertEqual(list(opened), "the section's X-Ray | the son")
        card.tap()
        local rows = ui:texts(ui:top())
        TestRunner:assertEqual(#rows, 3, list(rows))
        ui:tap(rows[1], ui:top())
        TestRunner:assertEqual(list(opened), "the section's X-Ray | the son | the section's X-Ray | the father")
        -- a name one of them alone has: that one at once, though the book's
        -- own X-Ray has another entry with the word in its name
        open("the grafter").tap()
        TestRunner:assertEqual(opened[5] .. " | " .. opened[6], "the section's X-Ray | the father")
    end, { unnumbered = true, section = true })
end)

TestRunner:test("a tap on that card that names neither asks which, and the two rows can be told apart (B012)", function()
    withTwoRooks(function(open, opened, ids)
        local card = open("Gil Rook")
        card.tap()
        TestRunner:assertEqual(list(opened), "", "nothing is opened before the reader has chosen")
        local ask = ui:top()
        local rows = ui:texts(ask)
        TestRunner:assertEqual(#rows, 3, list(rows))
        TestRunner:assertTrue(rows[1] ~= rows[2] and rows[1]:find("Gil Rook  ·  ", 1, true) == 1
            and rows[2]:find("Gil Rook  ·  ", 1, true) == 1, list(rows))
        TestRunner:assertTrue(rows[2]:find("son", 1, true) ~= nil or rows[2]:find("bees", 1, true) ~= nil,
            "the son's says who he is: " .. rows[2])
        TestRunner:assertEqual(rows[3], "Full search results…")
        ui:tap(rows[2], ask)
        TestRunner:assertEqual(list(opened), list({ "the X-Ray", ids.son }))
        card.tap()
        ui:tap(rows[1], ui:top())
        TestRunner:assertEqual(opened[4], ids.father)
    end)
end)

TestRunner:test("a tap beside that small window opens nothing, from a card and for a word looked up (B012)", function()
    withTwoRooks(function(open, opened, _ids, lookUp)
        open("Gil Rook").tap()
        ui:tapOutside(ui:top())
        TestRunner:assertEqual(list(opened), "", "back on the page: no X-Ray underneath")
        lookUp("Gil Rook")
        TestRunner:assertEqual(#ui:texts(ui:top()), 3, "the same question")
        ui:tapOutside(ui:top())
        TestRunner:assertEqual(list(opened), "")
        lookUp("Gil Rook")
        ui:tap("Full search results…", ui:top())
        TestRunner:assertEqual(list(opened), list({ "the X-Ray", "the search for Gil Rook" }))
        -- a word nobody bears as a name goes to the search at once, as before
        lookUp("Rook")
        TestRunner:assertEqual(opened[4], "the search for Rook")
    end)
end)

-- ------------------------------------------------------------------ cleanup
ui:restore()
package.loaded[CHAT_WINDOW] = had_window
ActionCache.getPromotedStubs, ActionCache.getXrayLadderCount = saved_promoted, saved_ladder
SDS.resolve, SDS.overlayCustomProps = saved_resolve, saved_overlay
package.loaded["koassistant.xray.xray_browser"] = had_browser
for i = #saved, 1, -1 do package.loaded[saved[i].name] = saved[i].value end

return TestRunner:summary()
