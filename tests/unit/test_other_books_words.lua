--[[
What an X-Ray holds of the group's other books, and the privacy setting of
those books (B1027): a volume the reader set to Never gives nothing to a
request about another volume, whichever way that request starts. Then the text
that left with no question because nobody said what it was made from (B1060).

The X-Ray is the invented third volume's (tests/lib/koamock.lua), whose
entries hold a line from volume one and a line from volume two, and every test
runs the function behind the door, down to the messages as they are sent. Each
is run twice: with nobody on Never the words are there (so the test sees them),
with volume one on Never its words are gone and volume two's stay.

- Chat about this: the typed message, an action run from its window
- AI Wiki
- words selected on an entry's page, on its card and in the full view
- the full view's chat, an X-Ray attached whole
- a prompt with the X-Ray's own placeholders
- Translate with Google from an entry's window
- the same run again: Try again after an error, Translate with AI, the
  buttons of the answer's own window; the search of the book before an answer
- KOReader's text viewer with the reader's data in it

The pictures' part is in test_image_gen.lua, beside what is attached to one.

Run: lua tests/unit/test_other_books_words.lua  (or lua tests/run_tests.lua --unit)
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
local function class()
    local C = {}
    function C:new(o) return setmetatable(o or {}, { __index = self }) end
    function C:extend(o) return setmetatable(o or {}, { __index = self }) end
    return C
end
standIn("ui/network/manager", { runWhenConnected = function(_self, fn) fn() end, isOnline = function() return true end })
standIn("docsettings", { open = function() return { readSetting = function() end } end,
    getSidecarDir = function() return "/nowhere" end })
standIn("ui/event", class())
standIn("ui/widget/menu", class())
-- (named by the row engine when it loads; nothing is drawn here)
for _idx, name in ipairs({ "ui/widget/horizontalgroup", "ui/widget/overlapgroup", "ui/widget/verticalspan",
        "ui/widget/container/leftcontainer", "ui/widget/container/rightcontainer" }) do
    standIn(name, class())
end
standIn("ui/widget/container/centercontainer", class())
standIn("ui/widget/textwidget", { new = function(_self, o)
    return { getSize = function() return { w = #(o.text or "") * 8 } end, free = function() end }
end })
standIn("device", {
    screen = {
        getWidth = function() return 800 end, getHeight = function() return 1000 end,
        scaleBySize = function(_self, n) return n end, isColorEnabled = function() return false end,
        getSize = function() return { w = 800, h = 1000 } end,
    },
    isTouchDevice = function() return true end, hasKeys = function() return false end, hasDPad = function() return false end,
})
standIn("ui/size", { padding = { default = 0, large = 0, fullscreen = 0, button = 0 }, margin = { default = 0 },
    line = { thick = 1, medium = 1 }, border = { default = 1 } })
standIn("ui/font", { getFace = function(_self, _name, size) return { size = size } end })
standIn("apikeys", {})
standIn("mime", { b64 = function(s) return s end, unb64 = function(s) return s end })
local saved_reader_settings = rawget(_G, "G_reader_settings")
_G.G_reader_settings = { readSetting = function(_s, _key, default) return default end,
    isTrue = function() return false end, isFalse = function() return false end, nilOrTrue = function() return true end }

local CHAT_WINDOW = "koassistant.ui.chatgptviewer"
require(CHAT_WINDOW)
local rec = require("ui_recorder").install({ CHAT_WINDOW })
local TestRunner = require("test_runner"):new()

local KoaMock = require("koamock")
local ActionCache = require("koassistant.artifacts.action_cache")
local Actions = require("koassistant.prompts.actions")
local Attachments = require("koassistant.request.attachments")
local BookSettings = require("koassistant.books.book_settings")
local BTR = require("koassistant.tools.book_tool_runner")
local Dialogs = require("koassistant.ui.dialogs")
local Gates = require("koassistant.request.privacy_gates")
local MO = require("koassistant.request.model_overrides")
local SDS = require("koassistant.storage.doc_settings")
local WindowChat = require("koassistant.ui.window_chat")
local XrayBrowser = require("koassistant.xray.xray_browser")
local XrayCard = require("koassistant.xray.xray_card")
local XrayMerge = require("koassistant.xray.xray_merge")
local XrayPage = require("koassistant.xray.xray_page")
local XrayParser = require("koassistant.xray.xray_parser")
MO._setUserForTests(false)
MO._setDerivedForTests(false)

print("")
print(string.rep("=", 50))
print("  Other books' words in an X-Ray, and their Never (B1027)")
print(string.rep("=", 50))

--------------------------------------------------------------------------------
-- What the tests share
--------------------------------------------------------------------------------

local ONE, TWO, BOOK = KoaMock.path("Mock Series 1"), KoaMock.path("Mock Series 2"), KoaMock.path("Mock Series 3")
local TITLE_ONE, TITLE_TWO = "Mock Series 1 - The Lantern", "Mock Series 2 - The Ferry"
-- volume one's line is the fixture's; volume two's is added to the same entry
local LINE_ONE = "Kept the harbor lantern and read the tide ledgers."
local LINE_TWO = "Took the night boat across."
local TEXT_KEY = BookSettings.PRIVACY_KEY_OF_KIND.book_text
local HL_KEY = BookSettings.PRIVACY_KEY_OF_KIND.highlights

local book_values -- a book's own settings by path
SDS.resolve = function(path, ui)
    path = path or (ui and ui.document and ui.document.file)
    local values = path and book_values[path] or {}
    return { readSetting = function(_s, key) return values[key] end,
        saveSetting = function(_s, key, value) values[key] = value book_values[path] = values end, flush = function() end }
end
SDS.overlayCustomProps = function(props) return props or {} end

local ui
do
    local doc = { info = { number_of_pages = 30, has_pages = false }, file = BOOK }
    function doc.getXPointer() return "xp_p10" end
    function doc.getPageFromXPointer(_d, xp) return tonumber(tostring(xp):match("xp_p(%d+)")) or 1 end
    function doc.getCurrentPage() return 10 end
    function doc.getVisiblePageCount() return 1 end
    ui = { document = doc, doc_props = { title = "The Orchard", authors = "A. Mock" },
        view = { view_mode = "page", state = { page = 10 } } }
end

local stored
local chats = {} -- what the full view's Chat button was handed
local plugin = {
    ui = ui,
    settings = { readSetting = function(_s, key) if key == "features" then return stored end return nil end,
        saveSetting = function() end, flush = function() end },
    updateConfigFromSettings = function() end,
    getProviderDisplayName = function(_self, id) return id == "google_translate" and "Google Translate" or tostring(id) end,
    _buildLaunchChatCallback = function(_self, ...) chats[#chats + 1] = { ... } return function() end end,
}

-- The requests as they go out: every message's text, and where to
local sent
local function flat(content)
    if type(content) == "string" then return content end
    local parts = {}
    for _idx, piece in ipairs(type(content) == "table" and content or {}) do parts[#parts + 1] = tostring(piece.text or "") end
    return table.concat(parts, "\n")
end
BTR.queryWith = function(_query_fn, messages, config, answer)
    local parts = {}
    for _idx, m in ipairs(messages) do parts[#parts + 1] = flat(m.content) end
    sent[#sent + 1] = { text = table.concat(parts, "\n"), config = config, machine = config.features._machine_translate,
        answer = answer }
end

local real_also = ActionCache.alsoInGroup
local function reset(features)
    stored = features or { enable_book_text_extraction = true }
    stored.provider = stored.provider or "anthropic"
    book_values, sent, chats = {}, {}, {}
    rec.stack, rec.shown = {}, {}
    Attachments.clear()
    ActionCache.alsoInGroup = function() return {} end
end
local function config()
    local f = { spoiler_free_chat = false }
    for k, v in pairs(stored) do f[k] = v end
    return { provider = f.provider, model = "claude-sonnet-5-6", provider_settings = {}, features = f }
end
local function never(path) book_values[path] = book_values[path] or {} book_values[path][TEXT_KEY] = false end

local function theXray()
    local data = KoaMock.xray("Mock Series 3")
    local tamsin
    for _idx, item in ipairs(data.characters) do if item.name == "Tamsin Vael" then tamsin = item end end
    table.insert(assert(tamsin).background, { source = TITLE_TWO, text = LINE_TWO, file = TWO })
    return data, tamsin
end
local function browser(data, more)
    local metadata = { book_file = BOOK, plugin = plugin, enable_emoji = false, configuration = config(),
        title = "The Orchard", used_book_text = true, progress = "40%" }
    for k, v in pairs(more or {}) do metadata[k] = v end
    return setmetatable({
        xray_data = data, metadata = metadata, ui = ui, nav_stack = {}, _ledger_gen = 0,
        menu = { item_table = {}, paths = {}, switchItemTable = function() end },
    }, { __index = XrayBrowser })
end

local function has(text, piece, msg)
    TestRunner:assertTrue(tostring(text):find(piece, 1, true) ~= nil, (msg or "missing") .. ": " .. piece .. " IN " .. tostring(text))
end
local function hasNot(text, piece, msg)
    TestRunner:assertTrue(tostring(text):find(piece, 1, true) == nil, (msg or "should not be there") .. ": " .. piece .. " IN " .. tostring(text))
end
local function last() return assert(sent[#sent], "a request went out").text end

--- A door, with nobody on Never and with volume one on Never. `request` runs it
--- and returns what went out.
local function door(request, features)
    reset(features)
    local all = request()
    has(all, LINE_ONE, "nobody on Never: the words are there")
    has(all, LINE_TWO)
    reset(features)
    never(ONE)
    local without = request()
    hasNot(without, LINE_ONE, "volume one on Never")
    hasNot(without, TITLE_ONE, "nor is it named")
    has(without, LINE_TWO, "volume two is not on Never")
    has(without, "Tamsin Vael", "the entry itself goes")
    return all, without
end

-- actions as a reader has them, their popups skipped
local function with(action, extra)
    local copy = {}
    for k, v in pairs(action) do copy[k] = v end
    for k, v in pairs(extra or {}) do copy[k] = v end
    return copy
end
local EXPLAIN = with(assert(Actions.getById("explain")), { skip_source_popup = true })
local DEFINE = assert(Actions.getById("quick_define"))
local TRANSLATE = assert(Actions.getById("translate"))
local function run(action, text, cfg, opts) Dialogs.executeDirectAction(ui, action, text, cfg, plugin, opts) end

-- The window of a chat about an entry, as "Chat about this" opens it: its
-- configuration and its text
local function chatAbout(data, item, entity, more)
    local got
    local real = Dialogs.showChatGPTDialog
    Dialogs.showChatGPTDialog = function(_ui, text, cfg) got = { text = text, config = cfg } end
    local b = browser(data, more)
    local ok, err = pcall(b.chatAboutItem, b, b:_entryChatText(item, "characters", entity and entity.highlights),
        entity or { name = item.name, category = "Cast" })
    Dialogs.showChatGPTDialog = real
    if not ok then error(err, 0) end
    return got
end

--------------------------------------------------------------------------------
print("\n  [the judge]")

TestRunner:test("a book on Never is held back whatever else is set; any other book's line travels", function()
    reset()
    local books = { [ONE] = true, [TWO] = true }
    local function held(features, provider, set)
        local out = Gates.heldBack(set or books, features, provider)
        return (out[ONE] and "1" or "-") .. (out[TWO] and "2" or "-")
    end
    TestRunner:assertEqual(held({}, "anthropic"), "--", "on Ask they are part of this X-Ray")
    never(ONE)
    TestRunner:assertEqual(held({}, "anthropic"), "1-")
    TestRunner:assertEqual(held({ enable_book_text_extraction = true }, "anthropic"), "1-", "over the switch for all books")
    TestRunner:assertEqual(held({ trusted_providers = { "anthropic" } }, "anthropic"), "1-", "and over trust")
    TestRunner:assertEqual(held({ _data_once = { book = ONE, kinds = { book_text = true } } }, "anthropic"), "1-", "and an Allow once")
    TestRunner:assertEqual(held({ enable_book_text_extraction = "never" }, "anthropic"), "12", "the switch on Never is every book's")
    -- Never for all but the provider the reader trusts: who it goes to decides
    local trusting = { enable_book_text_extraction = "never", trusted_providers = { "ollama" } }
    TestRunner:assertEqual(held(trusting, "ollama"), "1-")
    TestRunner:assertEqual(held(trusting, { "ollama", "openai" }), "12", "everybody it reaches has to be allowed")
    TestRunner:assertEqual(held(trusting, nil), "12", "a provider nobody named is not a trusted one")
end)

TestRunner:test("another book's own entry goes only where each kind it was made from is allowed: no question names that book", function()
    reset()
    local function held(features, kinds) return Gates.heldBack({ [ONE] = kinds }, features, "anthropic")[ONE] == true end
    TestRunner:assertEqual(held({}, { "book_text" }), true, "on Ask: it was not asked for")
    TestRunner:assertEqual(held({ enable_book_text_extraction = true }, { "book_text" }), false)
    TestRunner:assertEqual(held({ enable_book_text_extraction = true }, { "book_text", "highlights" }), true)
    TestRunner:assertEqual(held({ enable_book_text_extraction = true, enable_highlights_sharing = true }, { "book_text", "highlights" }), false)
    book_values[ONE] = { [TEXT_KEY] = true }
    TestRunner:assertEqual(held({}, { "book_text" }), false, "allowed for that book")
    never(ONE)
    TestRunner:assertEqual(held({ enable_book_text_extraction = true }, { "book_text" }), true)
end)

TestRunner:test("only the text the record was made with is touched, and nothing where nobody is held back", function()
    reset()
    local _data, tamsin = theXray()
    local made = XrayParser.entryText(tamsin, "characters")
    TestRunner:assertEqual(made.text, XrayParser.formatItemDetail(tamsin, "characters"), "the entry's text as ever")
    TestRunner:assertEqual(Gates.sendable(made.text, made, stored, "anthropic", { path = BOOK }), made.text)
    never(ONE)
    TestRunner:assertEqual(Gates.sendable("the tide ledgers", made, stored, "anthropic", { path = BOOK }), "the tide ledgers",
        "words the reader picked are the reader's")
    TestRunner:assertEqual(Gates.sendable(made.text, nil, stored, "anthropic", { path = BOOK }), made.text)
    hasNot(Gates.sendable(made.text, made, stored, "anthropic", { path = BOOK }), LINE_ONE)
end)

TestRunner:test("Book info on None: a line that goes names no book", function()
    reset()
    book_values[BOOK] = { [BookSettings.KEY_BOOK_INFO] = "none" }
    local data, tamsin = theXray()
    local made = XrayParser.entryText(tamsin, "characters")
    local text = Gates.sendable(made.text, made, stored, "anthropic", { path = BOOK })
    has(text, "Background (another book of the group): " .. LINE_ONE)
    has(text, LINE_TWO)
    hasNot(text, "Mock Series")
    hasNot(XrayParser.fullText(data, "").without({}, "another book of the group"), "Mock Series")
end)

TestRunner:test("what the reader sees keeps every line, and the X-Ray in memory is not changed", function()
    reset()
    never(ONE)
    local data, tamsin = theXray()
    local before = XrayParser.serialize(data)
    local full = XrayParser.fullText(data, "The Orchard", "40%")
    TestRunner:assertEqual(full.text, XrayParser.renderToMarkdown(data, "The Orchard", "40%"))
    hasNot(full.without({ [ONE] = true }), LINE_ONE)
    has(full.without({ [ONE] = true }), LINE_TWO)
    local entry = XrayParser.entryText(tamsin, "characters")
    hasNot(entry.without({ [ONE] = true, [TWO] = true }), "Background")
    TestRunner:assertEqual(XrayParser.serialize(data), before)
    has(XrayPage.text(browser(data):_entryBlocks(tamsin, "characters", "Tamsin Vael")), LINE_ONE, "the entry's page")
end)

TestRunner:test("where things stand is one block, and its line is left out the same way", function()
    local data = { type = "fiction", characters = { { name = "A", description = "Here." } },
        current_state = { summary = "They set out.", background = { { source = "One", text = "An old quarrel.", file = ONE } } } }
    TestRunner:assertEqual(XrayParser.allLineBooks(data)[ONE], true)
    local cut = XrayParser.withoutBooks(data, { [ONE] = true })
    TestRunner:assertEqual(cut.current_state.background, nil)
    TestRunner:assertEqual(cut.current_state.summary, "They set out.")
    TestRunner:assertEqual(#data.current_state.background, 1, "a copy")
    TestRunner:assertTrue(XrayParser.withoutBooks(data, { [TWO] = true }) == data, "nothing to leave out: the X-Ray itself")
end)

TestRunner:test("the books an X-Ray holds something of: its lines and its carried rows", function()
    reset()
    local data = theXray()
    TestRunner:assertEqual(next(XrayMerge.neverSourceFiles(data, stored, "anthropic")), nil)
    never(ONE)
    local out = XrayMerge.neverSourceFiles(data, stored, "anthropic")
    TestRunner:assertEqual(out[ONE], true)
    TestRunner:assertEqual(out[TWO], nil)
    -- a row carried from a book that gave no line counts too
    reset()
    never(TWO)
    data = { type = "fiction", characters = {}, [XrayParser.DORMANT_KEY] = { { name = "Vex", description = "A cat.", file = TWO } } }
    TestRunner:assertEqual(XrayMerge.neverSourceFiles(data, stored, "anthropic")[TWO], true)
end)

--------------------------------------------------------------------------------
print("\n  [a chat about an entry, and its AI Wiki]")

TestRunner:test("Chat about this, a typed message", function()
    door(function()
        local data, tamsin = theXray()
        local chat = chatAbout(data, tamsin)
        has(chat.text, LINE_ONE, "the window has it all")
        -- (the Send hands its text through this one: pinned in test_send_consent.lua)
        return Attachments.xrayChatTextFor(chat.text, chat.config.features, "anthropic", ui)
    end)
end)

TestRunner:test("a book set to Never while the window stands open counts, and so does a model elsewhere", function()
    reset({ enable_book_text_extraction = true })
    local data, tamsin = theXray()
    local chat = chatAbout(data, tamsin)
    local function goes(provider) return Attachments.xrayChatTextFor(chat.text, chat.config.features, provider, ui) end
    has(goes("anthropic"), LINE_ONE)
    never(ONE)
    hasNot(goes("anthropic"), LINE_ONE)
    reset({ enable_book_text_extraction = "never", trusted_providers = { "ollama" }, provider = "ollama" })
    chat = chatAbout(data, tamsin)
    has(goes("ollama"), LINE_ONE)
    hasNot(goes("openai"), LINE_ONE)
end)

TestRunner:test("the reader's highlights at its end are still judged by themselves, with a line gone or not", function()
    reset()
    local data, tamsin = theXray()
    local block = "\n\nYour highlights:\n> the tide came in"
    local function chat() return chatAbout(data, tamsin, { name = "Tamsin Vael", category = "Cast", highlights = { block = block } }) end
    local function goes(c) return Attachments.xrayChatTextFor(c.text, c.config.features, "anthropic", ui) end
    never(ONE)
    local text = goes(chat())
    hasNot(text, "the tide came in", "on Ask, not asked for here")
    hasNot(text, LINE_ONE)
    stored.enable_highlights_sharing = true
    text = goes(chat())
    TestRunner:assertEqual(text:sub(-#block), block)
    hasNot(text, LINE_ONE)
    has(text, LINE_TWO)
end)

TestRunner:test("an action run from that window", function()
    door(function()
        local data, tamsin = theXray()
        local chat = chatAbout(data, tamsin)
        run(EXPLAIN, chat.text, chat.config)
        return last()
    end)
end)

TestRunner:test("AI Wiki", function()
    door(function()
        local data, tamsin = theXray()
        browser(data):runWikiForItem(tamsin, "characters", "Tamsin Vael")
        return last()
    end)
end)

--------------------------------------------------------------------------------
print("\n  [words selected on what shows it]")

--- An entry's page as it is opened, and what it says of itself
local function pageWindow(data, item)
    rec.stack = {}
    browser(data):showItemDetail(item, "characters", "Tamsin Vael", nil, nil)
    return assert(rec:top(), "the entry's page"):windowDescription()
end
local function select(window, words, action)
    local cfg = config()
    cfg.features._xray_entry_book = BOOK
    WindowChat.attachToRun(cfg, window, words, action, BOOK, ui)
    run(action, words, cfg)
    return last()
end

TestRunner:test("an entry's page: an action about the words takes the page's text along", function()
    door(function()
        local data, tamsin = theXray()
        return select(pageWindow(data, tamsin), "Tamsin Vael", EXPLAIN)
    end)
end)

TestRunner:test("the group's other books on that page, their own entries: only where they are allowed, and their heading with them", function()
    local OWN = "Tamsin tends the lantern of volume one."
    local function also()
        return { { file = ONE, title = TITLE_ONE, direction = "predecessor", category_key = "characters",
            item = { name = "Tamsin Vael", description = OWN }, entry = { used_book_text = true } } }
    end
    local function page(features, value)
        reset(features)
        ActionCache.alsoInGroup = also
        if value ~= nil then book_values[ONE] = { [TEXT_KEY] = value } end
        local data, tamsin = theXray()
        tamsin.background = nil
        local window = pageWindow(data, tamsin)
        has(window.text, OWN, "the page shows it")
        -- (the page's own book allowed, so nothing is asked)
        book_values[BOOK] = { [TEXT_KEY] = true }
        return select(window, "Tamsin Vael", EXPLAIN)
    end
    has(page({ enable_book_text_extraction = true }), OWN)
    has(page({}, true), OWN, "allowed for that book")
    for _idx, text in ipairs({ page({}), page({}, false), page({ enable_book_text_extraction = true }, false) }) do
        hasNot(text, OWN)
        hasNot(text, "In other books of the group")
        has(text, "Tamsin Vael")
    end
end)

TestRunner:test("a dictionary action's sentence: none of a line that is left out, the words themselves as picked", function()
    reset()
    local data, tamsin = theXray()
    has(select(pageWindow(data, tamsin), "tide ledgers", DEFINE), "Kept the harbor lantern", "the sentence around them")
    reset()
    never(ONE)
    data, tamsin = theXray()
    local text = select(pageWindow(data, tamsin), "tide ledgers", DEFINE)
    hasNot(text, "Kept the harbor lantern")
    has(text, "tide ledgers")
end)

TestRunner:test("the card of an entry", function()
    door(function()
        local _data, tamsin = theXray()
        local window = XrayCard._windowFor({ name = "Tamsin Vael", item = tamsin, category_key = "characters",
            source = "live", built_from = { "book_text" } }, { name = "Tamsin Vael" })
        has(window.text, LINE_ONE)
        return select(window, "Tamsin Vael", EXPLAIN)
    end)
end)

TestRunner:test("the card of a name two entries have (B1049): each of them without what may not go", function()
    local _all, without = door(function()
        local _data, tamsin = theXray()
        local function hit(item)
            return { name = item.name, query = item.name, item = item, category_key = "characters", category_label = "Cast",
                source = "live", built_from = { "book_text" } }
        end
        local first, second = hit(tamsin), hit({ name = "Ilse Marsh", description = "Keeps the toll box.",
            background = { { source = TITLE_ONE, text = "Once a ferry hand.", file = ONE } } })
        first.query, first.choices = "the Keeper", { first, second }
        local window = XrayCard._windowFor(first, XrayCard._cardContent(first, {}))
        has(window.text, "Once a ferry hand.")
        return select(window, "toll box", EXPLAIN)
    end)
    -- (the words held are marked in their text)
    has(without:gsub(">>>", ""):gsub("<<<", ""), "Keeps the toll box.", "the other goes too")
    hasNot(without, "Once a ferry hand.")
    -- the same book under two of them: a list of kinds is the stricter
    local function text(how) return { text = "x", books = { [ONE] = how }, without = function() return "" end } end
    for _idx, list in ipairs({ { text(true), text({ "book_text" }) }, { text({ "book_text" }), text(true) } }) do
        TestRunner:assertEqual(type(XrayParser.joinTexts(list).books[ONE]), "table")
    end
end)

TestRunner:test("the full view: words selected in it, and its chat", function()
    local function fullView()
        local data = theXray()
        rec.stack = {}
        browser(data, { cache_metadata = { used_book_text = true } }):showFullView()
        return assert(rec:top(), "the full view")
    end
    door(function()
        local viewer = fullView()
        has(viewer.text, LINE_ONE)
        local window = viewer:windowDescription()
        TestRunner:assertEqual(window.kind, "saved_result")
        window.kinds = { "book_text" } -- (the saved result's own stamps: no file here)
        local wc = WindowChat.describe(window, "Tamsin Vael", "whole")
        local prefix = WindowChat.requestPrefix({ _window_chat = wc, enable_book_text_extraction = true }, "anthropic", BOOK, ui, nil)
        return prefix
    end)
    door(function()
        fullView()
        local file, title, author, content, name, opts = table.unpack(chats[#chats], 1, 6)
        Dialogs.launchArtifactChat("Who is she?", content, name, ui, config(), plugin,
            { file = file, title = title, author = author }, opts)
        return last()
    end)
end)

--------------------------------------------------------------------------------
print("\n  [an X-Ray that goes along whole]")

TestRunner:test("attached to a request: cut for the one it goes to, the attachment itself as it was", function()
    local function staged()
        local entry = assert(Attachments.makeArtifact("X-Ray", "_xray_cache",
            { result = XrayParser.serialize((theXray())), used_book_text = true, progress_decimal = 0.4 }, "The Orchard", nil, BOOK))
        has(entry.text, LINE_ONE)
        return entry
    end
    door(function()
        local entry = staged()
        Attachments.add(entry)
        local cfg = config()
        cfg.features._attachments_active = true
        run(EXPLAIN, "the passage", cfg)
        has(entry.text, LINE_ONE, "nothing is written over it")
        return last()
    end)
    -- one that is longer than an attachment may be is cut again after it
    reset()
    never(ONE)
    local real = Attachments.BUDGETS.artifact
    Attachments.BUDGETS.artifact = 300
    local ok, err = pcall(function()
        local long = { type = "artifact", label = "X-Ray", text = "x", path = BOOK, used_book_text = true,
            made = XrayParser.fullText(theXray(), "The Orchard", "40%") }
        local out = Attachments.withoutHeld(long, stored, { "anthropic" }, ui)
        TestRunner:assertTrue(#out.text < 420, tostring(#out.text))
        TestRunner:assertTrue(out.note ~= nil, "and says it was cut")
    end)
    Attachments.BUDGETS.artifact = real
    if not ok then error(err, 0) end
end)

TestRunner:test("a prompt with the X-Ray's placeholders", function()
    local real = ActionCache.getXrayCache
    ActionCache.getXrayCache = function(path)
        return path == BOOK and { result = XrayParser.serialize((theXray())), used_book_text = true, progress_decimal = 0.4 } or nil
    end
    local ok, err = pcall(function()
        for _idx, prompt in ipairs({ "Look here: {xray_cache_section}", "Look here: {xray_cache}" }) do
            local own = { id = "mine", text = "Mine", context = "highlight", prompt = prompt .. " {highlighted_text}",
                use_xray_cache = true, use_book_text = true }
            door(function()
                run(own, "the passage", config())
                return last()
            end)
            -- the book closed: the same request from the file browser
            door(function()
                local cfg = config()
                cfg.features.is_book_context = true
                cfg.features.book_metadata = { file = BOOK, title = "The Orchard" }
                local closed = with(own, { context = "book", prompt = prompt })
                Dialogs.executeDirectAction({}, closed, "", cfg, plugin, { document_path = BOOK })
                return last()
            end)
        end
        -- Book info on None: the entries' lines name no book there either
        reset()
        book_values[BOOK] = { [BookSettings.KEY_BOOK_INFO] = "none" }
        run({ id = "mine", text = "Mine", context = "highlight", prompt = "Look: {xray_cache} {highlighted_text}",
            use_xray_cache = true, use_book_text = true }, "the passage", config())
        has(last(), LINE_ONE)
        hasNot(last(), "Mock Series")
        -- where a line came from is a path of the reader's: it never goes (B1060)
        reset()
        run({ id = "mine", text = "Mine", context = "highlight", prompt = "Look: {xray_cache} {highlighted_text}",
            use_xray_cache = true, use_book_text = true }, "the passage", config())
        has(last(), TITLE_ONE)
        hasNot(last(), ".epub")
        hasNot(last(), '"file"')
        -- an X-Ray that holds nothing of another book is sent as it is saved
        reset()
        never(ONE)
        local CE = require("koassistant.request.context_extractor")
        local plain = '{"type":"fiction","characters":[{"name":"A","description":"Here."}]}'
        TestRunner:assertEqual(CE:new(ui, { document_path = BOOK, provider = "anthropic" }):_xrayForRequest(plain), plain)
    end)
    ActionCache.getXrayCache = real
    if not ok then error(err, 0) end
end)

--------------------------------------------------------------------------------
print("\n  [an entry's text is no passage (B1060)]")

local GOOGLE = { enable_book_text_extraction = true, translate_engine = "machine", translation_language = "French",
    translation_use_primary = false }

TestRunner:test("Translate with Google from an entry's window: asked for with Google named, refused on Never, and cut", function()
    local function translate(features)
        reset(with(GOOGLE, features))
        local data, tamsin = theXray()
        local chat = chatAbout(data, tamsin, { name = "Tamsin Vael", category = "Cast",
            highlights = { block = "\n\nYour highlights:\n> the tide came in" } })
        return function() run(TRANSLATE, chat.text, chat.config) end
    end
    -- the entry on Ask
    local go = translate({ enable_book_text_extraction = "ask" })
    go()
    TestRunner:assertEqual(#sent, 0, "nothing before the answer")
    local title = rec:top().title
    has(title, "Google Translate")
    has(title, "this X-Ray entry, built from the book's text")
    has(title, "your highlights that mention this entry")
    rec:tap("Cancel")
    TestRunner:assertEqual(#sent, 0)
    go = translate({ enable_book_text_extraction = "ask" })
    go()
    rec:tap("Allow once")
    TestRunner:assertEqual(#sent, 1, "and then once")
    has(sent[1].machine.text, "the tide came in")
    -- the entry's book on Never
    go = translate()
    never(BOOK)
    go()
    TestRunner:assertEqual(#sent, 0)
    has(rec:top().title or rec:top().text, "Never")
    -- allowed, the highlights on Never: the entry goes without them, and nothing is asked
    go = translate({ enable_highlights_sharing = "never" })
    never(ONE)
    go()
    TestRunner:assertEqual(#sent, 1)
    local text = sent[1].machine.text
    has(text, "Tamsin Vael")
    has(text, LINE_TWO)
    hasNot(text, LINE_ONE)
    hasNot(text, "the tide came in")
end)

TestRunner:test("a passage of the book translated by Google has nothing to ask, as ever", function()
    reset(with(GOOGLE, { enable_book_text_extraction = "ask" }))
    run(TRANSLATE, "the tide came in", config())
    TestRunner:assertEqual(#rec.stack, 0)
    TestRunner:assertEqual(sent[1] and sent[1].machine.text, "the tide came in")
    -- and words selected in a window are the reader's own pick
    reset(with(GOOGLE, { enable_book_text_extraction = "ask" }))
    local data, tamsin = theXray()
    local cfg = config()
    cfg.features._xray_entry_book = BOOK
    WindowChat.attachToRun(cfg, pageWindow(data, tamsin), "Tamsin Vael", TRANSLATE, BOOK, ui)
    rec.stack = {}
    run(TRANSLATE, "Tamsin Vael", cfg)
    TestRunner:assertEqual(#rec.stack, 0)
    TestRunner:assertEqual(sent[1] and sent[1].machine.text, "Tamsin Vael")
end)

TestRunner:test("Generate Image in that window hands on that its text is an entry's; words selected in a window are not", function()
    local real = require("koassistant.images.image_generator")
    local got
    local saved = { real.providerFirst, real.generate, real.pictureXray }
    real.providerFirst = function(_plugin, go) go() end
    real.pictureXray = function() return nil end
    real.generate = function(text, _cfg, _settings, _book, gen) got = { text = text, gen = gen } end
    local ImageOptions = require("koassistant.images.image_options")
    local show = ImageOptions.show
    ImageOptions.show = function(_plugin, spec) spec.actions[1].callback() end
    local ok, err = pcall(function()
        reset()
        run(assert(Actions.getById("image_gen")), "an entry's text", config(), { xray_context = "(Note: ...)" })
        TestRunner:assertEqual(got.gen.xray_context, "(Note: ...)")
        run(assert(Actions.getById("image_gen")), "a passage", config())
        TestRunner:assertEqual(got.gen.xray_context, nil)
    end)
    ImageOptions.show = show
    real.providerFirst, real.generate, real.pictureXray = saved[1], saved[2], saved[3]
    if not ok then error(err, 0) end
    -- the input window's own call, the one place that knows
    local f = assert(io.open(PLUGIN_DIR .. "/koassistant/ui/dialogs.lua", "r"))
    local src = f:read("*a")
    f:close()
    has(src, "xray_context = not cf._window_chat and xray_context_prefix or nil })")
end)

--------------------------------------------------------------------------------
print("\n  [the same run once more, and the search before an answer (B1060)]")

local OVERLOADED = "HTTP 503: The model is overloaded. Please try again later."
local YOURS = "the tide came in"
-- the window of an entry's chat whose page showed the reader's highlights too
local function chatWithHighlights()
    local data, tamsin = theXray()
    return chatAbout(data, tamsin, { name = "Tamsin Vael", category = "Cast",
        highlights = { block = "\n\nYour highlights:\n> " .. YOURS } })
end
local function goesCut(msg)
    has(last(), "Tamsin Vael", msg)
    has(last(), LINE_TWO, msg)
    hasNot(last(), LINE_ONE, msg)
    hasNot(last(), YOURS, msg)
end

TestRunner:test("Try again after an error: the entry's text goes as it went, and is asked for as it was", function()
    reset({ enable_book_text_extraction = true, enable_highlights_sharing = "never" })
    never(ONE)
    local chat = chatWithHighlights()
    run(EXPLAIN, chat.text, chat.config)
    TestRunner:assertEqual(#sent, 1)
    goesCut("the first time")
    for i = 2, 3 do
        sent[#sent].answer(false, nil, OVERLOADED)
        rec:tap("Try again")
        TestRunner:assertEqual(#sent, i)
        goesCut("try " .. i)
        has(last(), "The following is the X-Ray entry for", "it is still an entry's text")
    end
    -- on Ask: an Allow once was the first try's
    reset({ enable_book_text_extraction = "ask" })
    chat = chatWithHighlights()
    run(EXPLAIN, chat.text, chat.config)
    rec:tap("Allow once")
    TestRunner:assertEqual(#sent, 1)
    has(last(), YOURS)
    sent[1].answer(false, nil, OVERLOADED)
    rec:tap("Try again")
    TestRunner:assertEqual(#sent, 1, "asked for again")
    has(rec:top().title, "this X-Ray entry, built from the book's text")
    has(rec:top().title, "your highlights that mention this entry")
end)

TestRunner:test("Try again on words of a window with no book: the open book is still not named", function()
    reset({ enable_book_text_extraction = true })
    local cfg = config()
    cfg.features._non_document_selection = true
    cfg.features._xray_entry_book = false
    WindowChat.attachToRun(cfg, { kind = "chat", title = "A chat", text = "The word estuary came up." }, "estuary",
        EXPLAIN, false, ui)
    run(EXPLAIN, "estuary", cfg)
    TestRunner:assertEqual(#sent, 1)
    hasNot(last(), "The Orchard")
    local first = last()
    sent[1].answer(false, nil, OVERLOADED)
    rec:tap("Try again")
    TestRunner:assertEqual(#sent, 2)
    TestRunner:assertEqual(last(), first, "word for word the same request")
end)

TestRunner:test("Google cannot translate it: with AI it is asked for with that provider named, and goes cut", function()
    reset(with(GOOGLE, { enable_highlights_sharing = "never" }))
    never(ONE)
    local chat = chatWithHighlights()
    run(TRANSLATE, chat.text, chat.config)
    TestRunner:assertEqual(sent[1].machine ~= nil, true)
    sent[1].answer(false, nil, "No connection")
    rec:tap("Translate with AI")
    TestRunner:assertEqual(#sent, 2)
    TestRunner:assertEqual(sent[2].machine, nil)
    goesCut()
    -- on Ask
    reset(with(GOOGLE, { enable_book_text_extraction = "ask" }))
    chat = chatWithHighlights()
    run(TRANSLATE, chat.text, chat.config)
    rec:tap("Allow once")
    sent[1].answer(false, nil, "No connection")
    rec:tap("Translate with AI")
    TestRunner:assertEqual(#sent, 1)
    has(rec:top().title, "anthropic")
    has(rec:top().title, "this X-Ray entry, built from the book's text")
end)

TestRunner:test("the buttons of the answer's own window: With AI and Language run it as it was started", function()
    local function answered(features)
        reset(with(features, { translation_language = "French", translation_use_primary = false, minimal_popup_mode = "off" }))
        never(ONE)
        local chat = chatWithHighlights()
        run(TRANSLATE, chat.text, chat.config)
        if #sent == 0 then rec:tap("Allow once") end
        sent[1].answer(true, "Une traduction.")
        local window = assert(rec:top(), "the answer's window")
        TestRunner:assertEqual(window._widget, CHAT_WINDOW)
        return window
    end
    answered(with(GOOGLE, { enable_book_text_extraction = "ask" })):translateAgainWithAI()
    TestRunner:assertEqual(#sent, 1, "another company: asked for again")
    has(rec:top().title, "this X-Ray entry, built from the book's text")
    local window = answered({ enable_book_text_extraction = true, enable_highlights_sharing = "never" })
    plugin.getCombinedLanguages = function() return { "German" } end
    window._anchorToButton = function() end
    window:chooseRunLanguage(function(features, language)
        features.translation_language, features.translation_use_primary = language, false
    end)
    for _idx, row in ipairs(rec:top().buttons) do row[1].callback() end
    plugin.getCombinedLanguages = nil
    TestRunner:assertEqual(#sent, 2)
    has(last(), "German")
    goesCut()
end)

TestRunner:test("a search of the book before an answer is handed what the answer is", function()
    local real = { BTR.smartRetrievalAllowed, BTR.gatherForAction }
    local gathered
    BTR.smartRetrievalAllowed = function() return true end
    BTR.gatherForAction = function(opts) gathered = opts end
    local IN_CONTEXT = assert(Actions.getById("explain_in_context"))
    local ok, err = pcall(function()
        -- (an entry's own window offers no search; the answer's window can go on
        -- to an action that does, on the same text)
        local function search(features, held)
            reset(features)
            if held then never(held) end
            gathered = nil
            local chat = chatWithHighlights()
            Dialogs.runWithSource({ action = IN_CONTEXT, action_id = IN_CONTEXT.id, text = chat.text, ui = ui, plugin = plugin,
                config = chat.config, book = BOOK, run = function() end }, { source = "smart_retrieval", scope = "full" })
            return chat
        end
        search({ enable_book_text_extraction = true, enable_highlights_sharing = true })
        has(gathered.passage, LINE_ONE)
        has(gathered.passage, YOURS)
        search({ enable_book_text_extraction = true, enable_highlights_sharing = "never" }, ONE)
        has(gathered.passage, LINE_TWO)
        hasNot(gathered.passage, LINE_ONE)
        hasNot(gathered.passage, YOURS)
        -- on Ask: one question for both, before the search
        search({ enable_book_text_extraction = "ask" })
        TestRunner:assertEqual(gathered, nil, "nothing before the answer")
        has(rec:top().title, "the passages it looks up in this book")
        has(rec:top().title, "your highlights that mention this entry")
        rec:tap("Allow once")
        has(gathered.passage, YOURS)
        TestRunner:assertEqual(#rec.stack, 0)
        -- a passage of the book is handed over as it is
        reset({ enable_book_text_extraction = true })
        Dialogs.runWithSource({ action = IN_CONTEXT, action_id = IN_CONTEXT.id, text = "the tide", ui = ui, plugin = plugin,
            config = config(), book = BOOK, run = function() end }, { source = "smart_retrieval", scope = "full" })
        TestRunner:assertEqual(gathered.passage, "the tide")
    end)
    BTR.smartRetrievalAllowed, BTR.gatherForAction = real[1], real[2]
    if not ok then error(err, 0) end
end)

--------------------------------------------------------------------------------
print("\n  [KOReader's text viewer with the reader's data in it (B1060)]")

-- main.lua's reader of such a window, as it stands in the source
local viewerWindow
do
    local f = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    local src = f:read("*a")
    f:close()
    local body = assert(src:match("\n  local function viewerWindow(%(viewer%)\n.-\n  end)\n"), "viewerWindow")
    viewerWindow = assert(load("return function" .. body))()
end
local HIGHLIGHT = "Tamsin Vael went down to the water."
local AFTER = "went down to the water" -- (the words selected in it are marked)
local function takesAlong(window, features)
    local wc = WindowChat.describe(window, "Tamsin", "whole")
    return (WindowChat.requestPrefix(with(features, { _window_chat = wc }), "anthropic", BOOK, ui, nil))
end

TestRunner:test("a viewer that says nothing is its title and its text; one of ours is what it says", function()
    local plain = viewerWindow({ title = "A", text = "b" })
    TestRunner:assertEqual(plain.kind .. plain.title .. plain.text, "viewerAb")
    local own = { kind = "viewer", title = "A" }
    TestRunner:assertTrue(viewerWindow({ title = "A", text = "b", _koassistant_window = own }) == own)
end)

TestRunner:test("Your highlights: the list goes along only as highlights are allowed", function()
    reset()
    local data, tamsin = theXray()
    browser(data):_showEntityManagePopup(tamsin, "characters", "Tamsin Vael", nil, nil, nil, true, { highlights = { HIGHLIGHT } })
    rec:tap("Your highlights (1)…")
    local window = viewerWindow(rec:top())
    has(window.text, HIGHLIGHT)
    TestRunner:assertEqual(table.concat(window.kinds, ","), "highlights")
    has(takesAlong(window, { enable_highlights_sharing = true }), AFTER)
    hasNot(takesAlong(window, {}), AFTER, "on Ask, not asked")
    hasNot(takesAlong(window, { enable_highlights_sharing = "never" }), AFTER)
    book_values[BOOK] = { [HL_KEY] = false }
    hasNot(takesAlong(window, { enable_highlights_sharing = true }), AFTER, "Never for this book")
end)

TestRunner:test("a connection's whole line: as the X-Ray it is from", function()
    reset()
    local data = theXray()
    local b = browser(data)
    local ListRows = require("koassistant.ui.list_rows")
    local fit = ListRows.fit
    ListRows.fit = function() end -- (nothing is drawn here)
    local popup = b:_showConnections({ { name = "Oswin Tarr", raw = "Oswin Tarr (an old friend of hers)", relationship = "an old friend of hers",
        item = data.characters[2], category_key = "characters" } }, nil, "Tamsin Vael", "characters")
    ListRows.fit = fit
    rec.stack = {}
    popup[1].onMenuHold(popup[1], popup[1].item_table[1])
    local window = viewerWindow(rec:top())
    has(window.text, "an old friend of hers")
    TestRunner:assertEqual(table.concat(window.kinds, ","), "book_text")
    hasNot(takesAlong(window, {}), "an old friend of hers", "on Ask, not asked")
    has(takesAlong(window, { enable_book_text_extraction = true }), "an old friend of hers")
end)

TestRunner:test("text of two books, or of a picture whose book need not be this one: the words alone", function()
    local function source(rel)
        local f = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
        local s = f:read("*a")
        f:close()
        return s
    end
    -- every viewer of ours that shows the reader's data says what it is
    local function sites(rel)
        local s = source(rel)
        local out = {}
        for at in s:gmatch("()TextViewer:new{") do out[#out + 1] = s:sub(at, at + 900) end
        return out
    end
    local n = 0
    for _idx, rel in ipairs({ "koassistant/xray/xray_browser.lua", "koassistant/xray/xray_dedup.lua",
            "koassistant/images/image_browser.lua" }) do
        for _j, site in ipairs(sites(rel)) do
            n = n + 1
            has(site, "_koassistant_window = {", rel)
        end
    end
    TestRunner:assertEqual(n, 5, "the text viewers there are in these files")
    has(source("koassistant/xray/xray_browser.lua"), "_koassistant_window = { kind = \"viewer\", title = title },", "a carried entry beside another")
    has(source("koassistant/images/image_browser.lua"), "_koassistant_window = { kind = \"viewer\", title = item.display },", "a picture's prompt")
    -- such a window's request says where the words were selected, and no more
    local prefix = takesAlong({ kind = "viewer", title = "A ↔ B" }, {})
    has(prefix, "A ↔ B")
end)

--------------------------------------------------------------------------------
-- Put back what this file replaced
--------------------------------------------------------------------------------

ActionCache.alsoInGroup = real_also
rec:restore()
_G.G_reader_settings = saved_reader_settings
for name in pairs(package.loaded) do
    if name:match("^koassistant%.") then package.loaded[name] = nil end
end
for name, mod in pairs(loaded_before) do package.loaded[name] = mod end
for i = #stood_in, 1, -1 do package.loaded[stood_in[i].name] = stood_in[i].value end

print("")
print(string.format("  %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
