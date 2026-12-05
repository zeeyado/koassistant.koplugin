-- Chats and runs about text selected inside a window (B824 steps 2 and 3;
-- koassistant/ui/window_chat.lua).
--
-- A selection made in a footnote popup, a dictionary or Wikipedia window, a
-- chat window, a saved result, an X-Ray entry's page or a text viewer is not
-- a passage of the book. A request about it says where the words were
-- selected and can take some of the window's own text along; the chat is
-- marked with the window's kind. Here: the pure parts (where the selection
-- stands in the window's text, the text that goes along per choice, the note,
-- the mark and its labels, the rule that text made from the reader's data
-- needs their yes) and the wiring in the input dialog and the request.
--
-- The real-app run opens the input window from each kind of window.
--
-- Run: lua tests/unit/test_window_chat.lua  (or lua tests/run_tests.lua --unit)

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
print("  Text selected in a window: the chat about it")
print(string.rep("=", 50))

local WindowChat = require("koassistant.ui.window_chat")
local ScopeResolver = require("koassistant.request.scope_resolver")

local function read(path)
    local f = assert(io.open(PLUGIN_DIR .. "/" .. path, "r"))
    local s = f:read("*a")
    f:close()
    return s
end

local FOOTNOTE = "A lantern still burns on the table, so the night was a long one. Nobody in the house has slept.\n\nThe door was left open."

TestRunner:test("where the selection stands in the window's text", function()
    local prev, nxt = WindowChat.locate(FOOTNOTE, "night was a long")
    TestRunner:assertEqual(prev, "A lantern still burns on the table, so the ")
    TestRunner:assertEqual(nxt:sub(1, 5), " one.")
    -- a line the widget wrapped: any white space for each run of it
    prev = WindowChat.locate("one two\nthree four", "two three")
    TestRunner:assertEqual(prev, "one ")
    -- marks that mean something to a pattern are plain text
    prev = WindowChat.locate("cost (about 5%) more", "(about 5%)")
    TestRunner:assertEqual(prev, "cost ")
    -- not there, nothing selected, no text
    TestRunner:assertEqual(WindowChat.locate(FOOTNOTE, "harbour"), nil)
    TestRunner:assertEqual(WindowChat.locate(FOOTNOTE, ""), nil)
    TestRunner:assertEqual(WindowChat.locate(nil, "x"), nil)
end)

TestRunner:test("the text that goes along: the whole text of a short window, else the paragraph; a pick is a pick", function()
    local wc = WindowChat.describe({ kind = "footnote", text = FOOTNOTE }, "night was a long")
    TestRunner:assertEqual(wc.mode, "auto", "the default")
    TestRunner:assertEqual(WindowChat.effectiveMode(wc), "whole", "a short window: all of it")
    local whole = WindowChat.contextText(wc)
    TestRunner:assertTrue(whole:find("so the >>>night was a long<<< one.", 1, true) ~= nil, "the selection marked in it")
    TestRunner:assertTrue(whole:find("The door was left open.", 1, true) ~= nil, "to the end")
    -- the paragraph, the sentence, nothing
    TestRunner:assertEqual(WindowChat.contextText(wc, "paragraph"),
        "A lantern still burns on the table, so the >>>night was a long<<< one. Nobody in the house has slept.",
        "the paragraph it stands in, from line break to line break, as written")
    TestRunner:assertEqual(WindowChat.contextText(wc, "sentence"),
        "A lantern still burns on the table, so the >>>night was a long<<< one.", "its sentence")
    -- a sentence in the middle of a paragraph: from the sentence end before it to the one after
    local mid = WindowChat.describe({ kind = "chat", text = "First one. The second holds the word here. And a third." }, "the word")
    TestRunner:assertEqual(WindowChat.contextText(mid, "sentence"), "The second holds >>>the word<<< here.")
    -- a number with a point in it is no sentence end
    local num = WindowChat.describe({ kind = "chat", text = "It cost 3.50 for the ledger and more. Next." }, "the ledger")
    TestRunner:assertEqual(WindowChat.contextText(num, "sentence"), "It cost 3.50 for >>>the ledger<<< and more.")
    TestRunner:assertEqual(WindowChat.contextText(wc, "none"), "")
    -- a long window: the default is the paragraph; the whole text is still a
    -- choice, all of it, and its row says how long it is (the maintainer,
    -- 2026-12-05: "why should it be unselectable? I thought we limited it to
    -- paragraph for long text by default, not permanently disabling the whole text")
    local long = {}
    for i = 1, 60 do long[i] = "A line of an answer that goes on for a while, number " .. i .. "." end
    local long_text = table.concat(long, " ") .. "\n\nThe harbour master keeps a ledger of every lantern.\n\n" .. table.concat(long, " ")
    local wl = WindowChat.describe({ kind = "chat", text = long_text }, "keeps a ledger")
    TestRunner:assertTrue(#long_text > ScopeResolver.MAX_CONTEXT_CHARS)
    TestRunner:assertEqual(WindowChat.effectiveMode(wl), "paragraph")
    TestRunner:assertEqual(WindowChat.isShort(wl), false)
    TestRunner:assertEqual(WindowChat.isShort(wc), true)
    local lp = WindowChat.contextText(wl)
    TestRunner:assertTrue(lp:find(">>>keeps a ledger<<<", 1, true) ~= nil and #lp <= ScopeResolver.MAX_CONTEXT_CHARS, "within the cap on text around a selection")
    TestRunner:assertEqual(WindowChat.effectiveMode(wl, "whole"), "whole", "a pick of the whole text is the whole text, whatever its length")
    local all = WindowChat.contextText(wl, "whole")
    TestRunner:assertTrue(all:find("number 1.", 1, true) ~= nil and all:find(">>>keeps a ledger<<<", 1, true) ~= nil
        and all:sub(-10) == "number 60.", "from its first line to its last, the selection marked")
    TestRunner:assertEqual(#all, #long_text + 6, "nothing left out")
    -- the reader's default set to the whole text: a long window's too
    wl.mode = "whole"
    TestRunner:assertEqual(WindowChat.contextText(wl), all)
    -- the row that sends it: a long text says how long it is, a short one does not
    TestRunner:assertEqual(WindowChat.wholeRow(wc), "Whole footnote")
    local n = WindowChat.size(wl)
    TestRunner:assertEqual(n, #long_text, "plain letters: a character each")
    local row = WindowChat.wholeRow(wl)
    TestRunner:assertTrue(row:find("^Whole text %(%d,%d%d%d characters%)$") ~= nil, row)
    TestRunner:assertEqual(row, "Whole text (" .. tostring(n):gsub("^(%d)(%d%d%d)$", "%1,%2") .. " characters)")
    -- characters, not bytes: Arabic letters are two bytes each
    local arabic = WindowChat.describe({ kind = "footnote", text = string.rep("\u{0645}\u{0636}\u{0627}\u{0641} ", 600) }, "x")
    TestRunner:assertEqual(WindowChat.size(arabic), 3000)
    TestRunner:assertEqual(WindowChat.wholeRow(arabic), "Whole footnote (3,000 characters)")
    -- the selection is the whole text: nothing to add
    TestRunner:assertEqual(WindowChat.contextText(WindowChat.describe({ kind = "viewer", text = "only this" }, "only this")), "")
    -- a selection that cannot be found: the whole text all the same, no paragraph to cut
    local lost = WindowChat.describe({ kind = "viewer", text = "Some text of a window." }, "words not in it")
    TestRunner:assertEqual(WindowChat.contextText(lost), "Some text of a window.")
    TestRunner:assertEqual(WindowChat.contextText(lost, "paragraph"), "")
    -- the text handed over as a function is read once, when the run is described
    local calls = 0
    local wf = WindowChat.describe({ kind = "chat", text = function() calls = calls + 1 return "An answer." end }, "answer")
    TestRunner:assertEqual(wf.text, "An answer.")
    WindowChat.contextText(wf)
    TestRunner:assertEqual(calls, 1, "the description outlives the window")
    -- a window that hands over nothing
    TestRunner:assertEqual(WindowChat.contextText(WindowChat.describe(nil, "x")), "")
end)

TestRunner:test("the note says where the words were selected, in the model's language", function()
    local function where(window, no_book) return WindowChat.where(WindowChat.describe(window, "x"), no_book) end
    TestRunner:assertEqual(where({ kind = "footnote" }), "a footnote or note popup of this book")
    TestRunner:assertEqual(where({ kind = "dictionary", word = "lantern" }), 'a dictionary entry for "lantern"')
    -- the dictionary's own name says what the entry is (a plugin that shows
    -- its content through KOReader's lookup names its source there)
    TestRunner:assertEqual(where({ kind = "dictionary", word = "lantern", title = "Harbour Glossary" }),
        'a dictionary entry for "lantern" in "Harbour Glossary"')
    TestRunner:assertEqual(where({ kind = "dictionary", title = "Harbour Glossary" }), 'a dictionary entry in "Harbour Glossary"')
    TestRunner:assertEqual(where({ kind = "wikipedia", word = "Lantern" }), 'the Wikipedia article "Lantern"')
    TestRunner:assertEqual(where({ kind = "chat" }), "a chat with an AI assistant about this book")
    TestRunner:assertEqual(where({ kind = "chat" }, true), "a chat with an AI assistant", "a general chat's window: no book")
    TestRunner:assertEqual(where({ kind = "saved_result", title = "Summary" }), 'a saved AI-generated result ("Summary") about this book')
    TestRunner:assertEqual(where({ kind = "xray", entry = { name = "The Toll House", category = "World" } }),
        'the X-Ray entry for "The Toll House" (World) of this book')
    TestRunner:assertEqual(where({ kind = "xray", entry = { name = "Orrin Blackwood", category = "Cast", elsewhere = true } }),
        'the X-Ray entry for "Orrin Blackwood" (Cast), carried from another book\'s X-Ray',
        "an entry carried from another book is not this book's")
    TestRunner:assertEqual(where({ kind = "viewer", title = "Harbour rules" }), 'a text window ("Harbour rules")')
    TestRunner:assertEqual(where({ kind = "something new" }), "a text window", "an unknown kind is a text window")
    -- the note alone, and with the window's text
    local wc = WindowChat.describe({ kind = "xray", entry = { name = "The Toll House", category = "World" } }, "stone house")
    TestRunner:assertEqual(WindowChat.prefix(wc),
        '(Note: The reader selected the text below in the X-Ray entry for "The Toll House" (World) of this book. It is AI-generated analysis, not text from the book itself.)')
    local with = WindowChat.prefix(WindowChat.describe({ kind = "footnote" }, "night"), "the >>>night<<< was long")
    TestRunner:assertTrue(with:find("\n\nThe text it stands in, for context (the selection is marked >>>like this<<<):\nthe >>>night<<< was long", 1, true) ~= nil, with)
    TestRunner:assertTrue(WindowChat.prefix(WindowChat.describe({ kind = "viewer" }, "x"), "all of it"):find("for context:\nall of it", 1, true) ~= nil,
        "no marks in the text: none promised")
end)

TestRunner:test("the mark on the chat's record, and the labels made from it", function()
    TestRunner:assertEqual(WindowChat.launchedFrom({ kind = "footnote" }), "window:footnote")
    TestRunner:assertEqual(WindowChat.launchedFrom({ kind = "dictionary" }), "window:dictionary")
    TestRunner:assertEqual(WindowChat.launchedFrom({ kind = "xray" }), "xray_chat", "an X-Ray entry's chat keeps the X-Ray browser's mark")
    TestRunner:assertEqual(WindowChat.launchedFrom(nil), "xray_chat")
    TestRunner:assertEqual(WindowChat.kindOf("window:footnote"), "footnote")
    TestRunner:assertEqual(WindowChat.kindOf("xray_chat"), nil)
    TestRunner:assertEqual(WindowChat.kindOf("artifact"), nil)
    TestRunner:assertEqual(WindowChat.kindOf("window:nonsense"), nil)
    TestRunner:assertEqual(WindowChat.listLabel("window:footnote"), "Footnote")
    TestRunner:assertEqual(WindowChat.listLabel("window:dictionary"), "Dictionary")
    TestRunner:assertEqual(WindowChat.listLabel("window:saved_result"), "Saved result")
    TestRunner:assertEqual(WindowChat.listLabel("xray_chat"), nil, "an X-Ray chat has its own row in the X-Ray browser")
    TestRunner:assertEqual(WindowChat.listLabel(nil), nil)
    TestRunner:assertEqual(WindowChat.dialogTitle({ kind = "footnote" }), "KOAssistant: Footnote")
    TestRunner:assertEqual(WindowChat.dialogTitle({ kind = "xray" }), "KOAssistant: X-Ray Chat")
    TestRunner:assertEqual(WindowChat.wholeLabel("footnote"), "Whole footnote")
    TestRunner:assertEqual(WindowChat.wholeLabel("xray"), "Whole entry")
    -- every chat list words a chat through the one helper
    local chd = read("koassistant/chat/chat_history_dialog.lua")
    local _a, lists = chd:gsub("local title = listTitle%(chat, ", "")
    TestRunner:assertEqual(lists, 4, "the four lists of chats")
    local _b, own = chd:gsub("local title = chat%.title or", "")
    TestRunner:assertEqual(own, 1, "none words a title by itself (the one left is the helper's own)")
end)

TestRunner:test("which runs take the note, and the reader's default", function()
    TestRunner:assertTrue(WindowChat.takesNote({ id = "quick_explain" }))
    TestRunner:assertTrue(WindowChat.takesNote({ id = "explain" }))
    TestRunner:assertFalse(WindowChat.takesNote({ id = "translate", translate_view = true }), "a translation is about the words alone")
    TestRunner:assertFalse(WindowChat.takesNote({ id = "my_translate", translate_view = true }))
    TestRunner:assertFalse(WindowChat.takesNote({ id = "quick_define", compact_view = true }))
    TestRunner:assertFalse(WindowChat.takesNote({ id = "dictionary", dictionary_view = true }))
    TestRunner:assertFalse(WindowChat.takesNote({ id = "xray_lookup", local_handler = "xray_lookup" }))
    TestRunner:assertFalse(WindowChat.takesNote(nil))
    TestRunner:assertEqual(WindowChat.defaultMode({}), "auto")
    TestRunner:assertEqual(WindowChat.defaultMode({ window_selection_context = "sentence" }), "sentence")
    TestRunner:assertEqual(WindowChat.defaultMode({ window_selection_context = "whole" }), "whole")
    TestRunner:assertEqual(WindowChat.defaultMode({ window_selection_context = "nonsense" }), "auto")
    -- the setting: its row, its default, its values
    local Schema = require("koassistant.ui.settings_schema")
    local row
    local function find(items)
        for _i, item in ipairs(items or {}) do
            if item.id == "window_selection_context" then row = item end
            if item.items then find(item.items) end
        end
    end
    find(Schema.items)
    TestRunner:assertTrue(row ~= nil, "the settings row")
    TestRunner:assertEqual(row.path, "features.window_selection_context")
    TestRunner:assertEqual(row.default, WindowChat.DEFAULT_MODE)
    local values = {}
    for _i, o in ipairs(row.options) do values[#values + 1] = o.value end
    TestRunner:assertEqual(table.concat(values, " "), "auto whole paragraph sentence none")
end)

-- A window's text made from the reader's data (an X-Ray entry built from the
-- book's text, a footnote of the book) goes to a provider only where that
-- kind is allowed for it. Nothing is asked to OPEN the input window: such
-- text stays out until the reader picks it in the context chip.
TestRunner:test("the window's text goes along only where it may; the note always does", function()
    local entry = "A stone house on the east road. Travellers pay their toll there."
    local function features(window, extra)
        local f = { _window_chat = WindowChat.describe(window, "stone house") }
        for k, v in pairs(extra or {}) do f[k] = v end
        return f
    end
    local xray = { kind = "xray", text = entry, entry = { name = "The Toll House", category = "World" }, kinds = { "book_text" } }
    -- the book's text on Ask (the default): the note alone
    local prefix, sent = WindowChat.requestPrefix(features(xray), "anthropic", "/b/x.epub", nil)
    TestRunner:assertTrue(prefix:find('the X-Ray entry for "The Toll House"', 1, true) ~= nil)
    TestRunner:assertTrue(prefix:find("Travellers pay their toll", 1, true) == nil, "the entry's text stays out")
    TestRunner:assertEqual(#sent, 0)
    TestRunner:assertFalse((WindowChat.contextAllowed(features(xray)._window_chat, {}, "anthropic", "/b/x.epub", nil)))
    -- allowed for all books: it goes along, and the kinds are named for the chat's record
    prefix, sent = WindowChat.requestPrefix(features(xray, { enable_book_text_extraction = true }), "anthropic", "/b/x.epub", nil)
    TestRunner:assertTrue(prefix:find("A >>>stone house<<< on the east road. Travellers pay their toll there.", 1, true) ~= nil, prefix)
    TestRunner:assertEqual(table.concat(sent, ","), "book_text")
    -- an allowance given in this chat (the chip's question) counts
    prefix, sent = WindowChat.requestPrefix(features(xray, { _data_once = { book = "/b/x.epub", kinds = { book_text = true } } }),
        "anthropic", "/b/x.epub", nil)
    TestRunner:assertTrue(prefix:find("Travellers pay their toll", 1, true) ~= nil, "Allow once in this chat")
    -- Never: out, whatever was picked
    prefix = WindowChat.requestPrefix(features(xray, { enable_book_text_extraction = "never" }), "anthropic", "/b/x.epub", nil)
    TestRunner:assertTrue(prefix:find("Travellers pay their toll", 1, true) == nil)
    -- a dictionary entry is nobody's data: always
    local dict = { kind = "dictionary", word = "lantern", text = "a lamp with a case around its light" }
    local f = features(dict)
    f._window_chat.sel = "lamp"
    prefix, sent = WindowChat.requestPrefix(f, "anthropic", "/b/x.epub", nil)
    TestRunner:assertTrue(prefix:find("a >>>lamp<<< with a case around its light", 1, true) ~= nil)
    TestRunner:assertEqual(#sent, 0, "nothing of the reader's went along")
    -- a footnote is the text around what you tap: allowed unless the reader says otherwise
    local foot = { kind = "footnote", text = FOOTNOTE, kinds = { "nearby_text" } }
    local ff = features(foot)
    ff._window_chat.sel = "night was a long"
    prefix, sent = WindowChat.requestPrefix(ff, "anthropic", "/b/x.epub", nil)
    TestRunner:assertTrue(prefix:find(">>>night was a long<<<", 1, true) ~= nil)
    TestRunner:assertEqual(table.concat(sent, ","), "nearby_text")
    ff.nearby_text_sharing = "never"
    prefix = WindowChat.requestPrefix(ff, "anthropic", "/b/x.epub", nil)
    TestRunner:assertTrue(prefix:find(">>>night was a long<<<", 1, true) == nil)
    -- the chip's pick of nothing
    ff.nearby_text_sharing = nil
    ff._window_chat.mode = "none"
    prefix, sent = WindowChat.requestPrefix(ff, "anthropic", "/b/x.epub", nil)
    TestRunner:assertEqual(prefix, "(Note: The reader selected the text below in a footnote or note popup of this book.)")
    TestRunner:assertEqual(#sent, 0)
    -- no window: nothing
    TestRunner:assertEqual(WindowChat.requestPrefix({}, "anthropic", nil, nil), nil)
end)

TestRunner:test("the wiring: the request, the input window's Send, its chip and its title read the window's description", function()
    local dialogs = read("koassistant/ui/dialogs.lua")
    -- the request's mark and its body label
    TestRunner:assertTrue(dialogs:find('selection_label = (xray_prefix and not window_chat) and "From the X-Ray entry:" or nil,', 1, true) ~= nil)
    -- the Send recomputes the note for the provider it goes to, and records the kinds
    local s = assert(dialogs:find("local send_prefix = xray_context_prefix", 1, true))
    local near = dialogs:sub(s, s + 1400)
    TestRunner:assertTrue(near:find('require("koassistant.ui.window_chat").requestPrefix(', 1, true) ~= nil)
    TestRunner:assertTrue(near:find("configuration.features._xray_chat_kinds = wc_kinds", 1, true) ~= nil)
    TestRunner:assertTrue(near:find("table.insert(parts, send_prefix)", 1, true) ~= nil)
    -- an action run from the input window too
    TestRunner:assertTrue(dialogs:find("configuration.features._xray_context_prefix =\n                            require(\"koassistant.ui.window_chat\").requestPrefix(configuration.features,", 1, true) ~= nil)
    -- the chip, before the book's own scope chip is ruled out
    local c = assert(dialogs:find('return require("koassistant.ui.window_chat").chip(configuration, {', 1, true))
    local gate = assert(dialogs:find("if not (chips_book_or_highlight and has_open_book) then return nil end", c, true))
    TestRunner:assertTrue(gate > c, "whatever book is open or none")
    -- the title; the selected words are NOT shown above the box (no input
    -- window of a highlight action shows its selection: the maintainer, 2026-12-05)
    TestRunner:assertTrue(dialogs:find('require("koassistant.ui.window_chat").dialogTitle(configuration.features._window_chat)', 1, true) ~= nil)
    TestRunner:assertEqual(WindowChat.selectionLine, nil)
    local d0 = assert(dialogs:find("input_dialog = InputDialog:new{\n        title = dialog_title,", 1, true))
    TestRunner:assertTrue(dialogs:sub(d0, d0 + 400):find("description", 1, true) == nil, "the input window has no line above its box")
    -- a window of no book: its chats are its store's, from both sends of the input window
    local _a, stores = dialogs:gsub("document_path or %(configuration%.features%._xray_entry_book == false", "")
    TestRunner:assertEqual(stores, 2, "the typed Send and an action's run")
    -- the note has a block to stand in when no book is named and the prompt quotes the selection itself
    local mb = read("koassistant/request/message_builder.lua")
    TestRunner:assertTrue(mb:find("local has_context = data.book_title or data.request_prefix", 1, true) ~= nil)
    -- where a chat was started when that is not over its own book
    TestRunner:assertTrue(dialogs:find('launch_context = require("koassistant.ui.window_chat").launchContext(document_path)', 1, true) ~= nil)
    TestRunner:assertTrue(dialogs:find('require("koassistant.ui.window_chat").launchContext(document_path), ui)', 1, true) ~= nil)
end)

-- The kind says what the CONTENT is where the one who shows it knows: the
-- X-Ray card in KOReader's footnote panel is an X-Ray entry, not a footnote
-- (the maintainer, 2026-12-05: "the dynamic footnote like the truncated x ray
-- entry, it doesnt actually go to x ray chat (the type of content) or get the
-- full content, but rather footnote and the truncated part, including 'tap
-- for the full entry'").
TestRunner:test("the X-Ray card says what it shows: an X-Ray entry, its whole text for an entry of this book", function()
    local XrayCard = require("koassistant.xray.xray_card")
    local item = { name = "The Toll House", description = "A stone house on the east road. Travellers pay their toll there.",
        significance = "Where the ledger was kept." }
    local function hit(source, extra)
        local h = { source = source, name = "The Toll House", category_key = "locations", category_label = "World", item = item }
        for k, v in pairs(extra or {}) do h[k] = v end
        return h
    end
    local live = hit("live", { built_from = { "book_text", "highlights" } })
    local c = XrayCard._cardContent(live, {})
    TestRunner:assertEqual(c.body, "A stone house on the east road.", "the card shows the first sentence")
    local w = XrayCard._windowFor(live, c)
    TestRunner:assertEqual(w.kind, "xray")
    TestRunner:assertEqual(w.entry.name, "The Toll House")
    TestRunner:assertEqual(w.entry.category, "World")
    TestRunner:assertTrue(w.text:find("Travellers pay their toll there.", 1, true) ~= nil, "the WHOLE entry, not the card's sentence")
    TestRunner:assertTrue(w.text:find("Where the ledger was kept.", 1, true) ~= nil)
    TestRunner:assertTrue(w.text:find("Tap for the full entry", 1, true) == nil, "none of the card's own hint")
    TestRunner:assertEqual(table.concat(w.kinds, ","), "book_text,highlights", "what its X-Ray was built from")
    -- so a chat about words selected on the card is an X-Ray chat, with the entry to pick as context
    local wc = WindowChat.describe(w, "stone house")
    TestRunner:assertEqual(WindowChat.launchedFrom(wc), "xray_chat")
    TestRunner:assertEqual(WindowChat.dialogTitle(wc), "KOAssistant: X-Ray Chat")
    TestRunner:assertTrue(WindowChat.contextText(wc):find("A >>>stone house<<< on the east road. Travellers pay their toll there.", 1, true) ~= nil)
    TestRunner:assertFalse((WindowChat.contextAllowed(wc, {}, "anthropic", "/b/x.epub", nil)), "the book's text on Ask: out until picked")
    -- a section's entry the same; stamps unknown: the book's text at least
    w = XrayCard._windowFor(hit("section"), c)
    TestRunner:assertEqual(table.concat(w.kinds, ","), "book_text")
    -- a carried entry and an earlier book's: an X-Ray entry, no text of another book's X-Ray
    for _i, source in ipairs({ "carried", "predecessor" }) do
        w = XrayCard._windowFor(hit(source, { source_title = "Vol 1" }), XrayCard._cardContent(hit(source, { source_title = "Vol 1" }), {}))
        TestRunner:assertEqual(w.kind, "xray")
        TestRunner:assertEqual(w.text, nil, source .. ": the note alone")
        TestRunner:assertEqual(w.entry.elsewhere, true)
    end
    -- an upcoming entry: the name the card shows (the entry's own may be the reveal), no text
    local ahead = hit("ahead", { query = "the House", ahead_progress = 0.5 })
    w = XrayCard._windowFor(ahead, XrayCard._cardContent(ahead, {}))
    TestRunner:assertEqual(w.entry.name, "the House", "the tapped word, as the card's own name line")
    TestRunner:assertEqual(w.text, nil, "the full entry stays behind its confirm")
    TestRunner:assertEqual(w.entry.elsewhere, nil)
    -- the hand-off: the panel carries it, and the footnote popup's wrapper hands it to the menu
    local card = read("koassistant/xray/xray_card.lua")
    TestRunner:assertTrue(card:find("_koassistant_window = windowFor(hit, c),", 1, true) ~= nil)
    local main = read("main.lua")
    TestRunner:assertTrue(main:find('window = type(popup._koassistant_window) == "table" and popup._koassistant_window or {\n          kind = "footnote",', 1, true) ~= nil)
    -- KOReader's dictionary window names its dictionary
    TestRunner:assertTrue(main:find('title = (not dql_self.is_wiki and type(from) == "table"', 1, true) ~= nil)
end)

TestRunner:test("where a chat was started, when that is not over its own book", function()
    local RU_NAME = "apps/reader/readerui"
    local saved = package.loaded[RU_NAME]
    package.loaded[RU_NAME] = { instance = { document = { file = "/b/open.epub" },
        doc_props = { display_title = "The Open Book", authors = "A. Writer\nB. Writer" } } }
    TestRunner:assertEqual(WindowChat.launchContext("/b/open.epub"), nil, "over its own book: nothing to say")
    local other = WindowChat.launchContext("/b/other.epub")
    TestRunner:assertEqual(other.title, "The Open Book")
    TestRunner:assertEqual(other.author, "A. Writer, B. Writer")
    TestRunner:assertEqual(other.file, "/b/open.epub")
    TestRunner:assertEqual(WindowChat.launchContext(nil).file, "/b/open.epub", "a chat of no book started beside a book, as a general chat's record")
    package.loaded[RU_NAME] = { instance = nil }
    TestRunner:assertEqual(WindowChat.launchContext("/b/other.epub").place, "file_browser", "no book open")
    TestRunner:assertEqual(WindowChat.launchContext(nil), nil, "no book anywhere: nothing")
    package.loaded[RU_NAME] = saved
end)

return TestRunner:summary()
