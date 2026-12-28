--[[
What is attached is asked about where it is sent, never at its pick (B1025),
with the dialogs recorded and the real dispatch.

- a pick under Attach asks nothing; what is on Never is refused there, with
  the way to the setting
- a Send: what is attached joins its one question, another book's comes first
  by itself, and an Allow once given there stays with the attachment
- an action's run and a reply: the same; a run that searches the book first
  asks for it before the search
- one that may not go with nothing on Ask is left out by the send, never asked
  about in a circle
- the part of the text that goes along by itself with an action on a passage
  (Send with Every Request, B1072): the same question, where it stands in the
  request, and what is left of it for the next run

Run: lua tests/unit/test_attach_asks.lua  (or lua tests/run_tests.lua --unit)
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
end
setupPaths()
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
standIn("device", {
    screen = {
        getWidth = function() return 800 end, getHeight = function() return 1000 end,
        scaleBySize = function(_self, n) return n end, isColorEnabled = function() return false end,
        getSize = function() return { w = 800, h = 1000 } end,
    },
    isTouchDevice = function() return true end, hasKeys = function() return false end, hasDPad = function() return false end,
})
standIn("docsettings", { open = function() return { readSetting = function() end } end,
    getSidecarDir = function() return "/nowhere" end })
-- (the screen a page is picked on: test_page_picker.lua)
standIn("koassistant.ui.page_picker", { NAME = "Select from Page Image" })
standIn("koassistant.ui.page_capture", { pages = function() return {} end, selected = function() end })
-- (the list of saved results is a screen of its own: this one picks at once)
local to_pick
standIn("koassistant.artifacts.artifact_browser", {
    showArtifactSelector = function(_self, _path, _title, opts) opts.select_mode.on_select(to_pick) end,
})

local rec = require("ui_recorder").install()
local TestRunner = require("test_runner"):new()

local MessageHistory = require("koassistant.request.message_history")
local Attachments = require("koassistant.request.attachments")
local Gates = require("koassistant.request.privacy_gates")
local DataAccess = require("koassistant.ui.data_access")
local SDS = require("koassistant.storage.doc_settings")
local BTR = require("koassistant.tools.book_tool_runner")
local BookGroups = require("koassistant.books.book_groups")
local Notebook = require("koassistant.chat.notebook")
local Dialogs = require("koassistant.ui.dialogs")

print("")
print(string.rep("=", 50))
print("  What is attached is asked about at the send (B1025)")
print(string.rep("=", 50))

--------------------------------------------------------------------------------
-- What the tests share
--------------------------------------------------------------------------------

local BOOK, OTHER, THIRD = "/books/open.epub", "/books/other.epub", "/books/third.epub"
local book_values = {}   -- a book's own settings by path
SDS.resolve = function(path)
    local values = path and book_values[path]
    return values and { readSetting = function(_s, key) return values[key] end,
        saveSetting = function(_s, key, value) values[key] = value end, flush = function() end } or nil
end
BookGroups.displayTitle = function(path) return path == OTHER and "The Other Book" or path == THIRD and "The Third Book" or "B" end
Notebook.readForRequest = function() return "Mara limps." end

local stored             -- the reader's saved features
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
        flush = function() end,
    },
    getProviderDisplayName = function(_s, p) return p end,
}
local function reset(features)
    stored = features or {}
    book_values = {}
    Attachments.clear()
    rec.stack, rec.shown = {}, {}
end
local function result(name, path, kinds)
    local data = { result = name .. " TEXT", used_book_text = false, used_highlights = false, used_annotations = false }
    for _idx, kind in ipairs(kinds or { "book_text" }) do data["used_" .. kind] = true end
    return Attachments.makeArtifact(name, "summarize_full_document", data, "a title", nil, path)
end
local function notebook(path) return assert((Attachments.makeNotebook(path or BOOK))) end
local function attach(...)
    for _idx, e in ipairs({ ... }) do Attachments.add(e) end
end
local function labels(list)
    return Attachments.labels(list or {})
end
local function titleOf(w) return w and (w.title or w.text) or "" end
local function top() return titleOf(rec:top()) end
local function has(text, piece, msg)
    TestRunner:assertTrue(tostring(text):find(piece, 1, true) ~= nil, (msg or "missing") .. ": " .. piece .. " IN " .. tostring(text))
end
local function hasNot(text, piece, msg)
    TestRunner:assertTrue(tostring(text):find(piece, 1, true) == nil, (msg or "should not be there") .. ": " .. piece .. " IN " .. tostring(text))
end

--------------------------------------------------------------------------------
print("\n  [a pick]")

local function menu(features)
    return Dialogs.showAttachMenu({ configuration = { provider = "anthropic", features = features }, ui = ui, plugin = plugin,
        document_path = BOOK, chips_book_or_highlight = true })
end

TestRunner:test("the notebook and a saved result go on the list at once while their kind is on Ask", function()
    reset({})
    menu(stored).open()
    rec:tap("Notebook (this book)")
    TestRunner:assertEqual(#rec.stack, 0, "the menu is gone and no question came")
    to_pick = result("Summary", OTHER, { "book_text", "highlights" })
    menu(stored).open()
    rec:tap("Artifact…")
    TestRunner:assertEqual(labels(Attachments.getList()), "Notebook (this book), Summary")
    TestRunner:assertEqual(#rec.stack, 0)
    TestRunner:assertEqual(stored._data_once, nil, "and nothing is allowed by a pick")
    TestRunner:assertEqual(to_pick.once, nil)
end)

TestRunner:test("what is on Never is refused at the pick, with the way to the setting", function()
    reset({ enable_notebook_sharing = "never", enable_book_text_extraction = "never" })
    menu(stored).open()
    rec:tap("Notebook (this book)")
    has(top(), "Attach needs")
    has(top(), "set to Never for all books")
    TestRunner:assertEqual(table.concat(rec:texts(), " | "), "Open Settings | Close")
    TestRunner:assertEqual(Attachments.count(), 0)
    -- a saved result is judged by its own book
    reset({ enable_book_text_extraction = true })
    book_values[OTHER] = { [require("koassistant.books.book_settings").PRIVACY_KEY_OF_KIND.book_text] = false }
    to_pick = result("Summary", OTHER)
    menu(stored).open()
    rec:tap("Artifact…")
    has(top(), "set to Never for this book")
    TestRunner:assertEqual(Attachments.count(), 0)
    -- judged for where the Send goes: a model picked in this window counts
    reset({ enable_notebook_sharing = "never", trusted_providers = { "ollama" } })
    local features = { enable_notebook_sharing = "never", trusted_providers = { "ollama" },
        _session_model = { provider = "ollama", model = "m" } }
    menu(features).open()
    rec:tap("Notebook (this book)")
    TestRunner:assertEqual(labels(Attachments.getList()), "Notebook (this book)")
end)

TestRunner:test("a part of the open book's text: the Scope button's list where the window has one, else it is attached", function()
    local BookPart = require("koassistant.ui.book_part")
    local attach_before, opened = BookPart.attach, nil
    BookPart.attach = function(_plugin, o) opened = o end
    local function open(o)
        reset({})
        opened = nil
        local spec = { configuration = { provider = "anthropic", model = "m", features = stored }, ui = ui, plugin = plugin,
            document_path = BOOK, chips_book_or_highlight = true, spoiler = false }
        for k, v in pairs(o or {}) do spec[k] = v end
        Dialogs.showAttachMenu(spec).open()
        if not rec:has("Book text…") then return "no row" end
        rec:tap("Book text…")
        TestRunner:assertEqual(#rec.stack, 0, "the menu is gone")
        return opened and "attached" or "nothing"
    end
    local scope = 0
    local ok, err = pcall(function()
        local list = function() scope = scope + 1 end
        TestRunner:assertEqual(open({ scope_list = function() return list end }), "nothing")
        TestRunner:assertEqual(scope, 1, "the window's own list")
        TestRunner:assertEqual(open({ scope_list = function() end }), "attached", "its Scope button is not on the row")
        TestRunner:assertEqual(open(), "attached", "a reply")
        TestRunner:assertEqual(opened.chat_path, BOOK)
        TestRunner:assertEqual(opened.spoiler, false, "with the chat's own Spoiler button")
        TestRunner:assertEqual(opened.provider .. " " .. opened.model, "anthropic m", "for where the message goes")
        TestRunner:assertEqual(open({ chips_book_or_highlight = false, document_path = nil }), "attached", "a general chat")
        TestRunner:assertEqual(opened.chat_path, nil)
        TestRunner:assertEqual(open({ list = {} }), "no row", "a picture's own list")
        TestRunner:assertEqual(open({ ui = {} }), "no row", "no document open")
    end)
    BookPart.attach = attach_before
    if not ok then error(err, 0) end
end)

--------------------------------------------------------------------------------
print("\n  [what is left to ask about]")

TestRunner:test("toAsk: this book's for its own question, the others' by book, what is allowed left out", function()
    reset({})
    local mine, notes, theirs, more, third = result("Mine", BOOK), notebook(), result("Theirs", OTHER),
        result("More", OTHER, { "highlights" }), result("Third", THIRD)
    local list = { theirs, mine, { type = "note", label = "Note", text = "x" }, third, notes, more }
    local own, others = Attachments.toAsk(list, {}, { "anthropic" }, BOOK, ui)
    TestRunner:assertEqual(labels(own), "Mine, Notebook (this book)")
    TestRunner:assertEqual(#others, 2)
    TestRunner:assertEqual(others[1].path .. ": " .. labels(others[1].entries), OTHER .. ": Theirs, More")
    TestRunner:assertEqual(others[2].path .. ": " .. labels(others[2].entries), THIRD .. ": Third")
    -- a value that stands, and an allowance: nothing left of those
    own, others = Attachments.toAsk(list, { enable_book_text_extraction = true }, { "anthropic" }, BOOK, ui)
    TestRunner:assertEqual(labels(own), "Notebook (this book)")
    TestRunner:assertEqual(#others .. " " .. labels(others[1].entries), "1 More")
    local allowed = {}
    Gates.grantOnce(allowed, BOOK, { "book_text", "notebook" })
    own = Attachments.toAsk(list, allowed, { "anthropic" }, BOOK, ui)
    TestRunner:assertEqual(#own, 0)
    -- one of those who get it may not have it yet: asked
    local trusted = { trusted_providers = { "ollama" } }
    TestRunner:assertEqual(#(Attachments.toAsk({ mine }, trusted, { "ollama" }, BOOK, ui)), 0)
    TestRunner:assertEqual(#(Attachments.toAsk({ mine }, trusted, { "ollama", "anthropic" }, BOOK, ui)), 1)
    own, others = Attachments.toAsk(nil, {}, { "anthropic" }, BOOK, ui)
    TestRunner:assertEqual(#own + #others, 0)
end)

--------------------------------------------------------------------------------
print("\n  [a Send]")

-- The question of a typed message, as the input window asks it
local NONE = {}   -- (extra.path = NONE: a chat about no book)
local function send(extra)
    local done = {}
    local opts = { features = stored, provider = "anthropic", path = BOOK, ui = ui, kinds = {}, amounts = {},
        action_name = "Send", attached = Attachments.getList(), on_cancel = function() done[#done + 1] = "cancel" end,
        on_refused = function() done[#done + 1] = "refused" end }
    for k, v in pairs(extra or {}) do opts[k] = v end
    if opts.path == NONE then opts.path = nil end
    local up = DataAccess.askForMessage(plugin, opts, nil, function() done[#done + 1] = "go" end)
    return up, done
end
local function goes(provider)
    return labels(Attachments.forProvider(Attachments.getList(), stored, provider or "anthropic", ui))
end

TestRunner:test("what is attached is on the Send's one question, beside what the Send asks for itself", function()
    reset({})
    attach(notebook(), result("Summary", BOOK), result("Analysis", BOOK))
    local up, done = send({ kinds = { "book_text" }, amounts = { book_text = "text from this book, the scope you picked" } })
    TestRunner:assertTrue(up)
    TestRunner:assertEqual(#rec.stack, 1, "one question")
    TestRunner:assertEqual(top(), table.concat({ "Send will send to anthropic:",
        "• text from this book, the scope you picked",
        "• Summary (attached, built from the book's text)",
        "• Analysis (attached, built from the book's text)",
        "• your notebook for this book" }, "\n"))
    TestRunner:assertEqual(table.concat(rec:texts(), " | "), "Allow once | Allow for this book | More… | Cancel",
        "there to be sent: nothing to go on without")
    rec:tap("Cancel")
    TestRunner:assertEqual(table.concat(done, ","), "cancel")
    TestRunner:assertEqual(Attachments.count(), 3, "all of it stays attached")
    TestRunner:assertEqual(goes(), "", "and allowed is nothing")
    rec.stack = {}
    done = select(2, send())
    rec:tap("Allow once")
    TestRunner:assertEqual(table.concat(done, ","), "go")
    TestRunner:assertEqual(goes(), "Notebook (this book), Summary, Analysis")
    TestRunner:assertFalse((send()), "the Send that goes on finds nothing left to ask")
end)

-- A part of the open book's text, as BookPart.attach makes it
local function bookText(kind, amount, path)
    return Attachments.makeBookText({ kind = "full" },
        { label = "The whole text of the work:", text = "Mara limps.", kind = kind or "book_text" },
        { path = path or BOOK, name = "Full document", amount = amount or "the whole text of this book" })
end

TestRunner:test("a part of the book's text is asked for by what it is; a chat about something else names the book", function()
    reset({})
    attach(bookText())
    TestRunner:assertTrue((send()))
    TestRunner:assertEqual(top(), "Send will send to anthropic:\n• the whole text of this book")
    rec:tap("Allow once")
    TestRunner:assertEqual(goes(), "Book text: Full document")
    -- the current page is the text around what you tap, allowed as shipped
    reset({})
    attach(bookText("nearby_text", "the text of your current page"))
    TestRunner:assertFalse((send()))
    TestRunner:assertEqual(goes(), "Book text: Full document")
    -- a chat about no book, with this one open
    reset({})
    attach(bookText())
    local _up, done = send({ path = NONE })
    has(top(), "• the whole text of this book")
    has(top(), "This book: B")
    rec:tap("Allow once")
    TestRunner:assertEqual(table.concat(done, ","), "go")
    TestRunner:assertEqual(stored._data_once, nil, "allowed for the attachment, not for the chat")
    TestRunner:assertEqual(labels(Attachments.forProvider(Attachments.getList(), stored, "anthropic", ui)), "Book text: Full document")
    TestRunner:assertEqual(Attachments.forProvider(Attachments.getList(), stored, "openai", ui), nil, "to the one it named")
    TestRunner:assertEqual(top(), "The book text was left out: it is not allowed for this provider.")
    -- set to Never meanwhile
    reset({})
    attach(bookText())
    stored.enable_book_text_extraction = "never"
    done = select(2, send())
    TestRunner:assertEqual(table.concat(done, ","), "refused")
end)

TestRunner:test("a chat, a file and a note are asked about by nobody", function()
    reset({})
    attach({ type = "chat", label = "Who is Mara?", text = "x" }, { type = "note", label = "Note", text = "y" })
    TestRunner:assertFalse((send()))
    TestRunner:assertEqual(#rec.shown, 0)
end)

TestRunner:test("another book's comes first, by itself, and its Allow once stays with it", function()
    reset({})
    local theirs = result("Summary", OTHER)
    attach(result("Analysis", BOOK), theirs)
    local up, done = send()
    TestRunner:assertTrue(up)
    has(top(), "• Summary (attached, built from the book's text)")
    hasNot(top(), "Analysis")
    has(top(), "This book: The Other Book")
    rec:tap("Allow once")
    TestRunner:assertEqual(#done, 0, "then this book's")
    has(top(), "• Analysis (attached, built from the book's text)")
    hasNot(top(), "This book:")
    TestRunner:assertEqual(theirs.once, "anthropic")
    TestRunner:assertEqual(stored._data_once, nil, "this book has no allowance from it")
    rec:tap("Cancel")
    TestRunner:assertEqual(table.concat(done, ","), "cancel")
    -- the first answer is not asked for again
    rec.stack = {}
    done = select(2, send())
    has(top(), "• Analysis")
    rec:tap("Allow once")
    TestRunner:assertEqual(table.concat(done, ","), "go")
    TestRunner:assertEqual(goes(), "Analysis, Summary")
    TestRunner:assertEqual(theirs.once, "anthropic")
    hasNot(goes("openai"), "Summary", "to the provider that was named alone")
end)

TestRunner:test("two other books are asked about one after the other; a Cancel stops there and changes nothing else", function()
    reset({})
    Gates.grantOnce(stored, BOOK, { "highlights" })
    local before = stored._data_once
    attach(result("Summary", OTHER), result("Recap", THIRD))
    local _up, done = send()
    has(top(), "This book: The Other Book")
    TestRunner:assertEqual(stored._data_once, nil, "this book's allowance answers for no other")
    rec:tap("Allow once")
    has(top(), "This book: The Third Book")
    rec:tap("Cancel")
    TestRunner:assertEqual(table.concat(done, ","), "cancel")
    TestRunner:assertEqual(stored._data_once, before, "this book's allowance is back")
    rec.stack = {}
    done = select(2, send())
    has(top(), "This book: The Third Book")
    rec:tap("Allow for this book")
    TestRunner:assertEqual(table.concat(done, ","), "go")
    TestRunner:assertEqual(stored._data_once, before)
end)

TestRunner:test("set to Never since the pick: the Send is refused, with the way to the setting", function()
    reset({})
    attach(notebook())
    stored.enable_notebook_sharing = "never"
    local _up, done = send()
    TestRunner:assertEqual(table.concat(done, ","), "refused")
    has(top(), "Send needs notebook, which is set to Never for all books")
    reset({})
    book_values[OTHER] = { [require("koassistant.books.book_settings").PRIVACY_KEY_OF_KIND.book_text] = false }
    attach(result("Summary", OTHER))
    done = select(2, send())
    TestRunner:assertEqual(table.concat(done, ","), "refused")
    has(top(), "set to Never for this book")
end)

TestRunner:test("one that may not go with nothing on Ask is not asked about in a circle: the send leaves it out", function()
    reset({ enable_book_text_extraction = true })
    local judge = Attachments.entryAllowed
    Attachments.entryAllowed = function(e, ...) if e.stuck then return false end return judge(e, ...) end
    for _idx, path in ipairs({ OTHER, BOOK }) do
        Attachments.clear()
        rec.stack, rec.shown = {}, {}
        local e = result("Summary", path)
        e.stuck = true
        attach(e)
        TestRunner:assertFalse((send()), path)
        TestRunner:assertEqual(#rec.shown, 0)
        TestRunner:assertEqual(goes(), "")
        has(top(), "An attached artifact was left out")
    end
    Attachments.entryAllowed = judge
end)

--------------------------------------------------------------------------------
print("\n  [an action's run, through the real dispatch]")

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
local sent, sent_text = 0, ""
BTR.queryWith = function(_query_fn, messages)
    local all = {}
    for _idx, m in ipairs(messages) do all[#all + 1] = m.content end
    sent, sent_text = sent + 1, table.concat(all, "\n----\n")
end
local EXPLAIN = { id = "explain", text = "Explain", context = "highlight",
    prompt = "Explain this passage:\n\n{highlighted_text}" }
local function run(action, more)
    rec.stack, rec.shown = {}, {}
    sent, sent_text = 0, ""
    local features = { _attachments_active = Attachments.count() > 0 or nil }
    for k, v in pairs(stored) do features[k] = v end
    for k, v in pairs(more or {}) do features[k] = v end
    local config = { provider = "anthropic", model = "claude-opus-5-6", provider_settings = {}, features = features }
    dispatch(action or EXPLAIN, "a passage", ui, config, nil, plugin, nil, function() end)
    return features
end

TestRunner:test("the run asks for what is attached; Allow once sends it, a Cancel sends nothing", function()
    reset({})
    attach(notebook(), result("Summary", BOOK))
    local features = run()
    TestRunner:assertEqual(sent, 0)
    TestRunner:assertEqual(top(), table.concat({ "Explain will send to anthropic:",
        "• your notebook for this book", "• Summary (attached, built from the book's text)" }, "\n"))
    rec:tap("Cancel")
    TestRunner:assertEqual(sent, 0)
    TestRunner:assertEqual(features._attachments_active, nil, "nothing of the run is left for the next one")
    run()
    rec:tap("Allow once")
    TestRunner:assertEqual(sent, 1, "asked once")
    has(sent_text, "Mara limps.")
    has(sent_text, "Summary TEXT")
    has(sent_text, "a passage")
    TestRunner:assertEqual(Attachments.count(), 0, "gone with the run")
end)

TestRunner:test("what the action sends of a kind and what is attached of it are a line each, and go or stay together", function()
    reset({ enable_book_text_extraction = true })
    attach(result("Summary", BOOK, { "highlights" }))
    ui.annotation = { annotations = { { drawer = "lighten", page = "xp_p5", pos0 = "xp_p5", pos1 = "xp_p5", text = "a kept line" } } }
    run({ id = "mine", text = "My action", context = "highlight", use_highlights = true,
        prompt = "On this:\n{highlighted_text}\n{highlights_section}" })
    ui.annotation = nil
    TestRunner:assertEqual(top(), table.concat({ "My action will send to anthropic:",
        "• your highlights (1)", "• Summary (attached, built with your highlights)" }, "\n"))
    TestRunner:assertEqual(table.concat(rec:texts(), " | "), "Allow once | Allow for this book | More… | Cancel",
        "the action could do without them, what is attached cannot")
end)

TestRunner:test("another book's comes before the run's own question, and goes to the one it named", function()
    reset({})
    attach(result("Summary", OTHER), notebook())
    run()
    has(top(), "This book: The Other Book")
    hasNot(top(), "notebook")
    rec:tap("Allow once")
    TestRunner:assertEqual(sent, 0)
    TestRunner:assertEqual(top(), "Explain will send to anthropic:\n• your notebook for this book")
    rec:tap("Allow once")
    TestRunner:assertEqual(sent, 1)
    has(sent_text, "Summary TEXT")
    has(sent_text, "Mara limps.")
end)

TestRunner:test("an action that takes no attachments asks about none", function()
    reset({})
    attach(notebook())
    run({ id = "tr", text = "Translate", context = "highlight", translate_view = true, prompt = "Translate:\n{highlighted_text}" })
    for _idx, w in ipairs(rec.shown) do hasNot(titleOf(w), "notebook") end
    TestRunner:assertEqual(sent, 1)
    hasNot(sent_text, "Mara limps.")
end)

TestRunner:test("one that may not go with nothing on Ask does not hold the run", function()
    reset({ enable_book_text_extraction = true })
    local judge = Attachments.entryAllowed
    Attachments.entryAllowed = function(e, ...) if e.stuck then return false end return judge(e, ...) end
    for _idx, path in ipairs({ OTHER, BOOK }) do
        Attachments.clear()
        local e = result("Summary", path)
        e.stuck = true
        attach(e)
        run()
        TestRunner:assertEqual(sent, 1, path)
        hasNot(sent_text, "Summary TEXT")
    end
    Attachments.entryAllowed = judge
end)

-- What goes along by itself (which actions, what each value is and the question
-- before a very long text: test_book_part.lua; the reading: the real app)
local BookPart = require("koassistant.ui.book_part")
local read_part = BookPart.read
local function along(fn)
    return function()
        BookPart.read = function(pick)
            return { label = "Text (" .. pick.kind .. "):", text = "It rained all night.", kind = "book_text",
                standing = pick.standing, cut = pick.cut }
        end
        local ok, err = pcall(fn)
        BookPart.read = read_part
        if not ok then error(err, 0) end
    end
end
local first_sent
local count_only = BTR.queryWith
BTR.queryWith = function(query_fn, messages, ...)
    first_sent = messages
    return count_only(query_fn, messages, ...)
end
local function wire(at) return (MessageHistory.wireMessages(first_sent)[at] or {}).content end

TestRunner:test("a part of the text goes along with an action on a passage: first in the request, a line of it in the chat", along(function()
    reset({ enable_book_text_extraction = true, text_along = "to_position" })
    run()
    TestRunner:assertEqual(sent, 1)
    TestRunner:assertEqual(#rec.shown, 0, "allowed: nothing to ask")
    TestRunner:assertEqual(wire(1), "Text (to_position):\nIt rained all night.")
    has(sent_text, "[Sent along, not kept with the saved chat: Text (to_position)]")
    hasNot(sent_text, "It rained", "what the chat keeps")
    has(sent_text, "a passage")
    -- as shipped, and for an action on the book itself: nothing
    for name, case in pairs({ shipped = { nil, {} }, book = { { id = "b", text = "B", context = "book", prompt = "On {title}" },
            { is_book_context = true, book_metadata = { title = "B", file = BOOK }, text_along = "to_position" } } }) do
        reset({ enable_book_text_extraction = true })
        run(case[1], case[2])
        TestRunner:assertEqual(sent, 1, name)
        hasNot(wire(1), "It rained", name)
    end
end))

TestRunner:test("on Ask the run's question has it, and it can go on without", along(function()
    reset({ text_along = "to_position" })
    attach(notebook())
    run()
    TestRunner:assertEqual(sent, 0)
    has(top(), "• text from this book, up to your")
    has(top(), "• your notebook for this book")
    TestRunner:assertEqual(table.concat(rec:texts(), " | "),
        "Allow once | Allow for this book | Allow once, without text from this book | More… | Cancel")
    rec:tap("Allow once")
    TestRunner:assertEqual(sent, 1)
    has(wire(1), "It rained all night.")
    has(sent_text, "Mara limps.")
    -- without it: the action's own request, and the attached notebook
    reset({ text_along = "to_position" })
    attach(notebook())
    run()
    rec:tap("Allow once, without text from this book")
    TestRunner:assertEqual(sent, 1)
    hasNot(wire(1), "It rained")
    hasNot(sent_text, "Sent along")
    has(sent_text, "Mara limps.")
end))

TestRunner:test("what is attached of the book's text and what goes along have a line each", along(function()
    reset({ text_along = "to_position" })
    attach(result("Summary", BOOK))
    run()
    has(top(), "• Summary (attached, built from the book's text)")
    has(top(), "• text from this book, up to your")
    rec:tap("Allow once")
    TestRunner:assertEqual(sent, 1)
    has(wire(1), "It rained all night.")
    has(sent_text, "Summary TEXT")
end))

TestRunner:test("picked in a window, then a run from the highlight menu: the second takes what the settings say", along(function()
    reset({ enable_book_text_extraction = true, text_along = "to_position" })
    local features = run(nil, { _text_along = { kind = "section", title = "Two", start_page = 1, end_page = 4 } })
    TestRunner:assertEqual(sent, 1)
    has(sent_text, "Text (section):\nIt rained all night.", "picked by hand: it stays in the chat")
    TestRunner:assertEqual(features._text_along, nil, "consumed by the run it was picked for")
    run(nil, { _text_along = features._text_along })
    has(wire(1), "Text (to_position):")
    -- none in that window
    features = run(nil, { _text_along = false })
    hasNot(wire(1), "It rained")
    TestRunner:assertEqual(features._text_along, nil)
    -- a run that is cancelled at its question leaves no pick behind
    reset({ text_along = "none" })
    features = run(nil, { _text_along = { kind = "section", title = "Two", start_page = 1, end_page = 4 } })
    TestRunner:assertEqual(sent, 0)
    rec:tap("Cancel")
    TestRunner:assertEqual(sent, 0)
    TestRunner:assertEqual(features._text_along, nil)
end))

TestRunner:test("a run nobody started by hand takes none, and says nothing of it to the next", along(function()
    reset({ enable_book_text_extraction = true, text_along = "to_position" })
    local features = run(nil, { _data_no_question = true })
    TestRunner:assertEqual(sent, 1)
    hasNot(wire(1), "It rained")
    TestRunner:assertEqual(features._text_along, nil)
    run()
    has(wire(1), "It rained all night.")
end))

BTR.queryWith = count_only

-- A run whose source is the search of the book: the gather comes before the
-- dispatch, and so does the question (the input window puts the mark that
-- something is attached on the run's settings before it: sourceSpec)
local function searchRun()
    rec.stack, rec.shown = {}, {}
    sent, sent_text = 0, ""
    local gathers = 0
    local kept = BTR.gatherForAction
    BTR.gatherForAction = function(spec)
        gathers = gathers + 1
        spec.on_complete("THE PASSAGES", { tool_calls = 1 })
    end
    local features = { _attachments_active = Attachments.count() > 0 or nil }
    for k, v in pairs(stored) do features[k] = v end
    local config = { provider = "anthropic", model = "claude-opus-5-6", provider_settings = {}, features = features }
    local action = { id = "mine", text = "My action", context = "highlight", source_selection = true, use_book_text = true,
        prompt = "On this:\n{highlighted_text}\n{document_context_section}" }
    Dialogs.runWithSource({ action = action, action_id = "mine", text = "a passage", ui = ui, plugin = plugin,
        config = config, book = BOOK,
        run = function() dispatch(action, "a passage", ui, config, nil, plugin, nil, function() end) end,
    }, { source = "smart_retrieval", scope = "full" })
    return function() return gathers end, function() BTR.gatherForAction = kept end, features
end

TestRunner:test("a run that searches the book first asks for what is attached with the search, before it, and once", function()
    reset({})
    attach(notebook(), result("Summary", OTHER))
    local gathers, back, features = searchRun()
    has(top(), "This book: The Other Book")
    TestRunner:assertEqual(gathers(), 0)
    rec:tap("Allow once")
    TestRunner:assertEqual(#rec.stack, 1)
    has(top(), "• the passages it looks up in this book")
    has(top(), "• your notebook for this book")
    TestRunner:assertEqual(gathers(), 0, "nothing is looked up before the answer")
    rec:tap("Allow once")
    TestRunner:assertEqual(gathers(), 1)
    TestRunner:assertEqual(sent, 1, "and nothing is asked after the search")
    has(sent_text, "THE PASSAGES")
    has(sent_text, "Mara limps.")
    has(sent_text, "Summary TEXT")
    back()
    -- a Cancel: no search, nothing sent, nothing left on the settings
    reset({})
    attach(notebook())
    gathers, back, features = searchRun()
    rec:tap("Cancel")
    TestRunner:assertEqual(gathers() + sent, 0)
    TestRunner:assertEqual(features._attachments_active, nil)
    TestRunner:assertEqual(Attachments.count(), 1)
    back()
end)

--------------------------------------------------------------------------------
print("\n  [a reply]")

local function reply(history, more)
    local done = {}
    local spec = { history = history, features = stored, provider = "anthropic", path = BOOK, ui = ui,
        on_cancel = function() done[#done + 1] = "cancel" end }
    for k, v in pairs(more or {}) do spec[k] = v end
    return DataAccess.beforeReply(plugin, spec, function() done[#done + 1] = "go" end), done
end
local function chat(provider, kinds)
    local h = MessageHistory:new(nil, "Explain")
    h:addUserMessage("the request", true)
    h:addAssistantMessage("an answer", "m")
    h.provider, h.data_kinds = provider, kinds
    return h
end

TestRunner:test("a reply asks for what was attached to it, a chat about another book first by that book", function()
    reset({})
    TestRunner:assertFalse((reply(chat("anthropic"))), "nothing attached: nothing asked")
    attach(notebook(), result("Summary", OTHER))
    local up, done = reply(chat("anthropic"))
    TestRunner:assertTrue(up)
    has(top(), "Reply will send to anthropic:\n• Summary (attached, built from the book's text)")
    has(top(), "This book: The Other Book")
    rec:tap("Allow once")
    TestRunner:assertEqual(top(), "Reply will send to anthropic:\n• your notebook for this book")
    rec:tap("Cancel")
    TestRunner:assertEqual(table.concat(done, ","), "cancel")
    rec.stack = {}
    done = select(2, reply(chat("anthropic")))
    rec:tap("Allow once")
    TestRunner:assertEqual(table.concat(done, ","), "go")
    TestRunner:assertEqual(goes(), "Notebook (this book), Summary")
end)

TestRunner:test("with a search, and with what the chat was given, it is one question", function()
    reset({})
    attach(notebook(), result("Summary", BOOK))
    reply(chat("anthropic"), { search = true })
    TestRunner:assertEqual(top(), table.concat({ "Reply will send to anthropic:",
        "• the passages it looks up in this book", "• Summary (attached, built from the book's text)",
        "• your notebook for this book" }, "\n"))
    -- the chat goes to another provider now: what was allowed before was for the
    -- one before, and comes back with a Cancel
    rec.stack = {}
    Gates.grantOnce(stored, BOOK, { "notebook" })
    local before = stored._data_once
    local _up, done = reply(chat("openai", { "highlights" }))
    TestRunner:assertEqual(#rec.stack, 1)
    has(top(), "Continue this chat will send to anthropic:")
    has(top(), "• your notebook for this book")
    has(top(), "• Summary (attached, built from the book's text)")
    rec:tap("Cancel")
    TestRunner:assertEqual(table.concat(done, ","), "cancel")
    TestRunner:assertEqual(stored._data_once, before)
end)

TestRunner:test("a chat on Never for its new provider goes on without its context, and what is attached is still asked for", function()
    reset({ enable_highlights_sharing = "never" })
    attach(notebook())
    local _up, done = reply(chat("openai", { "highlights" }))
    has(top(), "set to Never")
    rec:tap("Continue without the stored context")
    TestRunner:assertEqual(#done, 0)
    TestRunner:assertEqual(top(), "Reply will send to anthropic:\n• your notebook for this book")
    rec:tap("Allow once")
    TestRunner:assertEqual(table.concat(done, ","), "go")
end)

--------------------------------------------------------------------------------

Attachments.clear()
rec:restore()
for _i = #stood_in, 1, -1 do package.loaded[stood_in[_i].name] = stood_in[_i].value end
local mine = {}
for name in pairs(package.loaded) do
    if name:match("^koassistant%.") then mine[#mine + 1] = name end
end
for _i, name in ipairs(mine) do package.loaded[name] = nil end
for name, mod in pairs(loaded_before) do package.loaded[name] = mod end

return TestRunner:summary()
