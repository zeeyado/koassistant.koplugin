--[[
X-Ray entries as something to attach (B546): the row in the Attach menu, the
picker it opens, what goes along, and a picture started from that window. The
dialogs are recorded (tests/lib/ui_recorder.lua) and the X-Ray is an invented
one with entries carried over from two earlier books (tests/lib/koamock.lua).

- the row is there for a book that has an X-Ray, in a chat window alone
- the picker: what the passage and the typed words name on top, ten at most
- one attachment per book: picked again, the same one changes in its place
- it follows the X-Ray's stamps, and the Never of a book an entry comes from
- a picture started from the window has the entries on its own list

Run: lua tests/unit/test_attach_xray_entries.lua  (or lua tests/run_tests.lua --unit)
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
standIn("mime", { b64 = function(s) return s end })
-- KOReader's list, as the picker uses it
standIn("ui/widget/menu", { new = function(_cls, o)
    o.switchItemTable = function(self_m, title, items) self_m.title, self_m.item_table = title, items end
    return o
end })
standIn("koassistant.ui.page_picker", { NAME = "Select from Page Image" })
standIn("koassistant.ui.page_capture", { pages = function() return {} end, selected = function() end })

local rec = require("ui_recorder").install()
local TestRunner = require("test_runner"):new()

local KoaMock = require("koamock")
local XrayParser = require("koassistant.xray.xray_parser")
local ActionCache = require("koassistant.artifacts.action_cache")
local Attachments = require("koassistant.request.attachments")
local BookGroups = require("koassistant.books.book_groups")
local BookSettings = require("koassistant.books.book_settings")
local DataAccess = require("koassistant.ui.data_access")
local ImageOptions = require("koassistant.images.image_options")
local SDS = require("koassistant.storage.doc_settings")
local WindowChat = require("koassistant.ui.window_chat")
local Dialogs = require("koassistant.ui.dialogs")

print("")
print(string.rep("=", 50))
print("  X-Ray entries as something to attach (B546)")
print(string.rep("=", 50))

--------------------------------------------------------------------------------
-- What the tests share
--------------------------------------------------------------------------------

local DATA, BOOK = KoaMock.xray("Mock Series 3")
local FERRY, LANTERN = KoaMock.path("Mock Series 2"), KoaMock.path("Mock Series 1")
local TEXT_KEY = BookSettings.PRIVACY_KEY_OF_KIND.book_text
local ALLOW = { enable_book_text_extraction = true }

local book_values = {} -- a book's own settings by path
SDS.resolve = function(path)
    local values = path and book_values[path]
    return values and { readSetting = function(_s, key) return values[key] end,
        saveSetting = function(_s, key, value) values[key] = value end, flush = function() end } or nil
end
BookGroups.carriedSourceLabeler = function()
    return function(stub) return stub.file == FERRY and "Book 2" or "Book 1" end
end
local stamps -- the X-Ray's own record: how far it reaches, what it was built from
ActionCache.parsedXrayFor = function(file)
    return file == BOOK and stamps and { file = BOOK, title = "t", data = DATA, entry = stamps, stamp = "1" } or nil
end
local stored
local ui = { document = { file = "/elsewhere/open.epub" } }
local plugin = {
    ui = ui,
    settings = {
        readSetting = function(_s, key) if key == "features" then return stored end return nil end,
        saveSetting = function(_s, key, value) if key == "features" then stored = value end end,
        flush = function() end,
    },
    getProviderDisplayName = function(_s, p) return p end,
}
local changes
local function reset(features)
    stored, book_values, changes = features or {}, {}, 0
    stamps = { progress_decimal = 0.4, used_book_text = true, used_highlights = false, used_annotations = false }
    Attachments.clear()
    rec.stack, rec.shown = {}, {}
end
local function menu(opts)
    opts = opts or {}
    return Dialogs.showAttachMenu({
        configuration = { provider = "anthropic", features = stored }, ui = ui, plugin = plugin,
        document_path = opts.book or BOOK, chips_book_or_highlight = opts.general ~= true,
        on_change = function() changes = changes + 1 end, list = opts.list,
        about = function() return opts.passage, opts.typed end,
    })
end
local ROW = "X-Ray entries…"
local function openPicker(opts)
    menu(opts).open()
    rec:tap(ROW)
    return rec:top()
end
local function rows(picker)
    local out = {}
    for _idx, it in ipairs(picker.item_table) do out[#out + 1] = it.text end
    return out
end
local function pick(picker, ...)
    for _idx, name in ipairs({ ... }) do
        local found
        for _j, it in ipairs(picker.item_table) do
            if it.text == "\u{2610} " .. name or it.text == "\u{2611} " .. name
                    or it.text:find("[\u{2610}\u{2611}] " .. name .. " \u{00B7} ") or it.text:find(name .. " \u{00B7} ", 1, true) then
                found = it
                break
            end
        end
        assert(found, "no row for " .. name .. " in: " .. table.concat(rows(picker), " | "))
        found.callback()
    end
end
local function closePicker(picker)
    require("ui/uimanager"):close(picker)
    picker.close_callback()
end
local function attached(list) return Attachments.xrayEntries(BOOK, list) end
local function names(entry) return entry and table.concat(entry.names, ", ") end
local function top() local w = rec:top() return w and (w.title or w.text) or "" end
local function has(text, piece, msg)
    TestRunner:assertTrue(tostring(text):find(piece, 1, true) ~= nil, (msg or "missing") .. ": " .. piece .. " IN " .. tostring(text))
end
local function hasNot(text, piece, msg)
    TestRunner:assertTrue(tostring(text):find(piece, 1, true) == nil, (msg or "should not be there") .. ": " .. piece .. " IN " .. tostring(text))
end
local function count(text, piece)
    return select(2, text:gsub(piece:gsub("%p", "%%%0"), ""))
end

--------------------------------------------------------------------------------
print("\n  [the row]")

TestRunner:test("a chat window about a book with an X-Ray has the row, under the notebook's; nobody else has", function()
    reset(ALLOW)
    menu().open()
    local texts = rec:texts()
    TestRunner:assertEqual(table.concat({ texts[1], texts[2], texts[3] }, " | "), "Book text… | Notebook (this book) | " .. ROW)
    rec:tap("Cancel")
    -- no X-Ray, no book, a picture's own list (its popup has its list of entries)
    stamps = nil
    menu().open()
    TestRunner:assertFalse(rec:has(ROW), "a book without an X-Ray")
    rec:tap("Cancel")
    reset(ALLOW)
    menu({ general = true }).open()
    TestRunner:assertFalse(rec:has(ROW), "a general chat")
    rec:tap("Cancel")
    menu({ list = {} }).open()
    TestRunner:assertFalse(rec:has(ROW), "a picture's own list")
    rec:tap("Cancel")
end)

--------------------------------------------------------------------------------
print("\n  [the picker]")

TestRunner:test("what the passage and the typed words name is suggested; every other entry stands under its category", function()
    reset(ALLOW)
    local picker = openPicker({ passage = "Gil Rook crossed the orchard.", typed = "is Oswin Tarr his friend?" })
    TestRunner:assertEqual(picker.title, "Pick X-Ray entries (0 of 10)")
    local list = rows(picker)
    TestRunner:assertEqual(list[1], "Suggested")
    has(list[2], "Oswin Tarr", "the typed words first")
    has(list[3], "Gil Rook")
    local all = table.concat(list, "\n")
    has(all, "Hollowmere")
    has(all, "Orrin Blackwood")
    has(all, " \u{00B7} Book 2", "an entry carried over names its book, on this screen alone")
    TestRunner:assertEqual(#rec.stack, 1, "nothing was asked")
    closePicker(picker)
    TestRunner:assertEqual(Attachments.count(), 0)
    TestRunner:assertEqual(changes, 0, "closed with nothing picked: the window is not built again")
end)

TestRunner:test("in a book's own window the title stands where a passage would, and suggests nobody", function()
    local title = '"The Orchard" by A. Mock'
    reset(ALLOW)
    has(rows(openPicker({ passage = title }))[2], "The Drowned", "a passage's word of a name counts")
    reset({ enable_book_text_extraction = true, is_book_context = true })
    hasNot(table.concat(rows(openPicker({ passage = title })), "\n"), "Suggested")
    has(rows(openPicker({ passage = title, typed = "Gil Rook?" }))[2], "Gil Rook", "what is typed there still does")
end)

TestRunner:test("the entries picked are ONE attachment, each as its page gives it, in the order picked", function()
    reset(ALLOW)
    local picker = openPicker()
    pick(picker, "Hollowmere", "Gil Rook")
    TestRunner:assertEqual(picker.title, "Pick X-Ray entries (2 of 10)")
    closePicker(picker)
    TestRunner:assertEqual(Attachments.count(), 1)
    TestRunner:assertEqual(changes, 1)
    local e = attached()
    TestRunner:assertEqual(names(e), "Hollowmere, Gil Rook")
    TestRunner:assertEqual(e.label, "X-Ray entries: Hollowmere, Gil Rook")
    local message, _pictures, kinds = Attachments.buildMessage(Attachments.getList())
    has(message, "[Attached: 2 entries of this work's X-Ray, built at 40% reading progress]")
    TestRunner:assertEqual(count(message, WindowChat.XRAY_IS), 1, "what an X-Ray is, once")
    TestRunner:assertEqual(table.concat(kinds, ","), "book_text")
    -- each with all its page says, numbered, with what kind of thing it is
    for _idx, cat in ipairs(XrayParser.getCategories(DATA)) do
        for _j, item in ipairs(cat.items or {}) do
            local name = XrayParser.getItemName(item, cat.key)
            if name == "Hollowmere" then
                has(message, "Entry 1 (place):\n" .. XrayParser.formatItemDetail(item, cat.key):gsub("%s+$", ""))
            elseif name == "Gil Rook" then
                has(message, "Entry 2 (person):\n" .. XrayParser.formatItemDetail(item, cat.key):gsub("%s+$", ""))
            end
        end
    end
    hasNot(message, "Oswin Tarr (", "no other entry")
end)

TestRunner:test("picked again, the same attachment changes in its place; none left takes it off", function()
    reset(ALLOW)
    local picker = openPicker()
    pick(picker, "Gil Rook")
    closePicker(picker)
    Attachments.add({ type = "note", label = "Note", text = "x" })
    TestRunner:assertEqual(changes, 1)
    picker = openPicker()
    TestRunner:assertEqual(picker.title, "Pick X-Ray entries (1 of 10)")
    has(rows(picker)[1], "\u{2611} Gil Rook", "what is attached stands on top, ticked")
    closePicker(picker)
    TestRunner:assertEqual(changes, 1, "closed as it was opened: nothing changed")
    picker = openPicker()
    pick(picker, "Gil Rook", "Oswin Tarr", "Hollowmere")
    closePicker(picker)
    TestRunner:assertEqual(changes, 2)
    TestRunner:assertEqual(Attachments.labels(), "X-Ray entries: Oswin Tarr, Hollowmere, Note", "in its old place, before the note")
    picker = openPicker()
    pick(picker, "Oswin Tarr", "Hollowmere")
    closePicker(picker)
    TestRunner:assertEqual(Attachments.labels(), "Note")
    TestRunner:assertEqual(changes, 3)
    -- and the list of what is attached takes it off as it does any other
    picker = openPicker()
    pick(picker, "Gil Rook")
    closePicker(picker)
    menu().manage()
    rec:tap("Remove: X-Ray entries: Gil Rook")
    TestRunner:assertEqual(Attachments.labels(), "Note")
end)

TestRunner:test("ten at most, and a tap on one more says so", function()
    reset(ALLOW)
    local picker = openPicker()
    local n = 0
    for _idx, text in ipairs(rows(picker)) do
        local name = text:match("^\u{2610} (.-) \u{00B7}") or text:match("^\u{2610} (.+)$")
        if name and n < 11 then
            n = n + 1
            pick(picker, name)
        end
    end
    TestRunner:assertEqual(n, 11)
    TestRunner:assertEqual(picker.title, "Pick X-Ray entries (10 of 10)")
    TestRunner:assertEqual(top(), "You can attach 10 entries at most.")
    require("ui/uimanager"):close(rec:top())
    closePicker(picker)
    TestRunner:assertEqual(#attached().names, 10)
end)

TestRunner:test("a name that two entries share brings both, and counts as one pick", function()
    local data = { type = "fiction", characters = { { name = "Mist", description = "A thief." } },
        locations = { { name = "Mist", description = "A valley." } } }
    local e = Attachments.makeXrayEntries({ "Mist", "Gone Since" }, data, { full_document = true, progress_decimal = 1 }, BOOK)
    TestRunner:assertEqual(names(e), "Mist", "a name that is no entry any more is left out")
    TestRunner:assertEqual(Attachments.whatItIs(e), "2 entries of this work's X-Ray", "and a whole book's X-Ray has no reach to tell")
    has(e.text, "A thief.")
    has(e.text, "A valley.")
    TestRunner:assertEqual(Attachments.makeXrayEntries({ "Gone Since" }, data, {}, BOOK), nil)
    TestRunner:assertEqual(Attachments.whatItIs(Attachments.makeXrayEntries({ "Mist" },
        { type = "fiction", characters = data.characters }, {}, BOOK)), "an entry of this work's X-Ray")
end)

--------------------------------------------------------------------------------
print("\n  [what may go]")

TestRunner:test("the X-Ray's stamps: nothing asked at the pick, one line for each kind at the send", function()
    reset({})
    stamps.used_highlights = true
    local picker = openPicker()
    pick(picker, "Gil Rook")
    closePicker(picker)
    TestRunner:assertEqual(#rec.stack, 0)
    TestRunner:assertEqual(stored._data_once, nil)
    TestRunner:assertFalse(Attachments.entryAllowed(attached(), stored, "anthropic", ui))
    local sent
    DataAccess.askForMessage(plugin, { features = stored, provider = "anthropic", path = BOOK, ui = ui, kinds = {}, amounts = {},
        action_name = "Send", attached = Attachments.getList() }, nil, function() sent = true end)
    has(top(), "• X-Ray entries: Gil Rook (attached, built from the book's text)")
    has(top(), "• X-Ray entries: Gil Rook (attached, built with your highlights)")
    TestRunner:assertEqual(sent, nil)
    rec:tap("Allow once")
    TestRunner:assertEqual(sent, true)
    TestRunner:assertEqual(#Attachments.forProvider(Attachments.getList(), stored, "anthropic", ui), 1)
end)

TestRunner:test("text on Never for this book: the pick is refused, and no picker opens", function()
    reset(ALLOW)
    book_values[BOOK] = { [TEXT_KEY] = false }
    menu().open()
    rec:tap(ROW)
    has(top(), "Attach needs")
    has(top(), "set to Never for this book")
    TestRunner:assertEqual(rec:top().item_table, nil)
    TestRunner:assertEqual(Attachments.count(), 0)
end)

TestRunner:test("an entry carried over is told as one, with no book named, and follows that book's Never", function()
    reset(ALLOW)
    local picker = openPicker()
    pick(picker, "Orrin Blackwood", "Cass Merrow", "Gil Rook")
    closePicker(picker)
    local e = attached()
    has(e.text, "Entry 1 (person, carried from another book's X-Ray):\nOrrin Blackwood")
    has(e.text, "Entry 3 (person):\nGil Rook")
    hasNot(e.text, "The Ferry")
    hasNot(e.text, "Book 2")
    TestRunner:assertTrue(e.sources[FERRY] and e.sources[LANTERN])
    TestRunner:assertTrue(Attachments.entryAllowed(e, stored, "anthropic", ui))
    -- set to Never for that book after the pick: the entries stay behind, with a word about it
    book_values[FERRY] = { [TEXT_KEY] = false }
    TestRunner:assertFalse(Attachments.entryAllowed(e, stored, "anthropic", ui))
    TestRunner:assertEqual(Attachments.forProvider(Attachments.getList(), stored, "anthropic", ui), nil)
    has(top(), "The X-Ray entries were left out")
    -- and the picker does not offer them any more
    rec.stack = {}
    Attachments.clear()
    local all = table.concat(rows(openPicker()), "\n")
    hasNot(all, "Orrin Blackwood")
    has(all, "Cass Merrow", "the other book's stay")
end)

TestRunner:test("what another book added to an entry of this one goes along, unless that book is on Never", function()
    local from_ferry, from_lantern = "Background (Mock Series 2 - The Ferry): Oswin Tarr kept", "Background (Mock Series 1 - The Lantern): Kept the harbor lantern"
    reset(ALLOW)
    local picker = openPicker()
    pick(picker, "Oswin Tarr", "Tamsin Vael")
    closePicker(picker)
    local e = attached()
    has(e.text, from_ferry)
    has(e.text, from_lantern)
    -- set to Never for that book after the pick: they stay behind, as an entry carried over does
    book_values[FERRY] = { [TEXT_KEY] = false }
    TestRunner:assertFalse(Attachments.entryAllowed(e, stored, "anthropic", ui))
    -- before the pick: the entry is this book's own and stays on the list, without that sentence
    Attachments.clear()
    picker = openPicker()
    pick(picker, "Oswin Tarr", "Tamsin Vael")
    closePicker(picker)
    e = attached()
    hasNot(e.text, "The Ferry")
    has(e.text, "Entry 1 (person):\nOswin Tarr")
    has(e.text, from_lantern, "the other book's stays")
    TestRunner:assertTrue(Attachments.entryAllowed(e, stored, "anthropic", ui))
    -- the X-Ray itself is as it was
    reset(ALLOW)
    picker = openPicker()
    pick(picker, "Oswin Tarr")
    closePicker(picker)
    has(attached().text, from_ferry)
end)

--------------------------------------------------------------------------------
print("\n  [a picture started from that window]")

local PromptWriter = require("koassistant.images.prompt_writer")
-- (as a picture reads the X-Ray: the entries carried over are in it)
local ALL = PromptWriter.withCarried(DATA, {})
local function made(...) return Attachments.makeXrayEntries({ ... }, ALL, stamps, BOOK) end

TestRunner:test("the entries are the picture's own: on its list, off what is attached", function()
    reset(ALLOW)
    local note = { type = "note", label = "Note", text = "x" }
    local state = { attached = { note, made("Gil Rook", "Hollowmere") } }
    ImageOptions.takeEntries(state, DATA, BOOK)
    TestRunner:assertEqual(table.concat(state.picked, ", "), "Gil Rook, Hollowmere")
    TestRunner:assertEqual(Attachments.labels(state.attached), "Note")
    -- nothing else attached: the popup has no Attach button, as for any picture
    state = { attached = { made("Gil Rook") } }
    ImageOptions.takeEntries(state, DATA, BOOK)
    TestRunner:assertEqual(state.attached, nil)
    TestRunner:assertEqual(#state.left_out, 0)
end)

TestRunner:test("five at most: the popup says which stayed behind", function()
    reset(ALLOW)
    local state = { attached = { made("Gil Rook", "Hollowmere", "Oswin Tarr", "Jory", "Tamsin Vael", "The Drowned", "Warden") } }
    ImageOptions.takeEntries(state, DATA, BOOK)
    TestRunner:assertEqual(table.concat(state.picked, ", "), "Gil Rook, Hollowmere, Oswin Tarr, Jory, Tamsin Vael")
    TestRunner:assertEqual(table.concat(state.left_out, ", "), "The Drowned, Warden")
end)

TestRunner:test("a passage's picture: AI writes its prompt, since only a written one takes them in; the reader's words do not need it", function()
    reset(ALLOW)
    local off = { image_gen_writer = false, image_gen_words_writer = false }
    local state = { attached = { made("Gil Rook") } }
    ImageOptions.takeEntries(state, DATA, BOOK)
    TestRunner:assertEqual(ImageOptions.writes(state, off), true, "whatever the setting says")
    TestRunner:assertEqual(ImageOptions.writes(state, off, true), false, "the words take their entries along as typed")
    state.as_is = true
    TestRunner:assertEqual(ImageOptions.writes(state, off), false, "as is, picked for this picture")
    TestRunner:assertEqual(ImageOptions.writes({ picked = { "Gil Rook" } }, off), false, "the passage's own entries turn nothing on")
end)

TestRunner:test("entries the picture may not read stay attached, where the run says so", function()
    reset(ALLOW)
    local state = { attached = { made("Gil Rook", "Orrin Blackwood") } }
    ImageOptions.takeEntries(state, ALL, BOOK)
    TestRunner:assertEqual(table.concat(state.picked, ", "), "Gil Rook, Orrin Blackwood")
    state = { attached = { made("Gil Rook", "Orrin Blackwood") } }
    -- (for who draws, the book Orrin comes from is on Never: his row is not in the data)
    ImageOptions.takeEntries(state, PromptWriter.withCarried(DATA, { skip = { [FERRY] = true } }), BOOK)
    TestRunner:assertEqual(state.picked, nil)
    TestRunner:assertEqual(#state.attached, 1)
    -- another book's entries, no X-Ray, no book: nothing moves
    ImageOptions.takeEntries(state, DATA, "/another.epub")
    ImageOptions.takeEntries(state, nil, BOOK)
    ImageOptions.takeEntries(state, DATA, nil)
    TestRunner:assertEqual(#state.attached, 1)
    ImageOptions.takeEntries({}, DATA, BOOK)
end)

--------------------------------------------------------------------------------
-- Restore (one Lua process runs the whole suite)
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
