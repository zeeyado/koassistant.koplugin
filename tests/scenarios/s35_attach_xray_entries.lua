--[[
Entries of the book's X-Ray attached to a chat, picked one by one (B546).

The Attach menu of a book's window has "X-Ray entries…": the picker the pictures use, over
the window and its keyboard, with the entries the typed words and the passage name on top.
What is ticked is ONE attachment; the row again changes it. The pick asks nothing, the Send
does, once, by its name; what goes out is those entries and no others, one carried over from
an earlier book among them. The Reply box has the same row. Generate Image takes them as its
own entries, five at most, and says which ones it left out. No row in a general chat, or in a
book with no X-Ray. With an earlier book's text on Never nothing of it goes along.

Walked with the reader's taps, and read off the request as it goes out:
BookToolRunner.queryWith is the last function before the wire.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local UIManager = S.UIManager

S.shippedSettings()
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic, openai = W.FAKE.openai },
    image_gen_provider = "openai", image_gen_writer = false, enable_streaming = false,
    enable_emoji_icons = false, enable_emoji_panel_icons = false, enable_data_access_indicators = false,
    enable_web_search = false, enable_book_tools = false, quick_answer_default = false })
local ui = S.open("Mock Series 3")

local NetworkMgr = require("ui/network/manager")
for _i, name in ipairs({ "runWhenConnected", "runWhenOnline" }) do
    NetworkMgr[name] = function(_self, fn) fn() end
end
for _i, name in ipairs({ "isConnected", "isOnline", "isWifiOn" }) do
    NetworkMgr[name] = function() return true end
end
local sent = {}
require("koassistant.tools.book_tool_runner").queryWith = function(_query, messages, _config, done)
    local text = {}
    for _i, m in ipairs(messages) do text[#text + 1] = tostring(m.content) end
    sent[#sent + 1] = table.concat(text, "\n")
    done(true, "An answer.")
    return "An answer."
end
local drawn
require("koassistant.images.image_generator").generate = function(text, _config, _settings, _book_info, gen_opts)
    drawn = { text = text, gen_opts = gen_opts }
end
local Attachments = require("koassistant.request.attachments")

local function texts(w) return table.concat(S.texts(w), " | ") end
local function question()
    local window = S.find("Allow once")
    return window and tostring(window.title or ""):gsub("\n", " / ") or nil
end
-- The box the reader types in, under its keyboard or not
local function box()
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if type(w.setInputText) == "function" then return w end
    end
end
local function has(text, words) return type(text) == "string" and text:find(words, 1, true) ~= nil end
-- What a notice said (it goes by itself, so it is caught as it is shown)
local notice
local show = UIManager.show
UIManager.show = function(self, widget, ...)
    if type(widget) == "table" and widget.timeout and type(widget.text) == "string" then notice = widget.text end
    return show(self, widget, ...)
end
-- The picker: on top of everything, or nil; the title it shows (its count
-- changes in place)
local function count()
    local w = S.top()
    local bar = w and w.title_bar
    return bar and bar.title_widget and bar.title_widget.text or ""
end
local function picker()
    local w = S.top()
    return w and type(w.title) == "string" and w.title:find("^Pick X%-Ray entries") and w or nil
end
local function closePicker()
    picker():onClose()
    S.settle()
    UIManager:forceRePaint()
end
local function openPicker()
    S.tap({ "^Attach" })
    S.tap("X-Ray entries…")
    return picker()
end
local function bookWindow(words)
    S.closeAll()
    S.plugin:onKOAssistantBookChat()
    S.settle()
    box():setInputText(words)
end

-- (a home that starts here shows its privacy notice over the first window)
S.plugin:onKOAssistantBookChat()
S.settle()

-- ── The row, and the picker over the window ─────────────────────────────────
bookWindow("What do Gil Rook and Jory want from each other?")
S.tap({ "^Attach" })
S.note("attach menu:", texts())
S.check(texts():find("^Notebook %(this book%) | X%-Ray entries… | ") ~= nil, "the menu has X-Ray entries… under the notebook")
S.shot("menu")
S.tap("X-Ray entries…")
S.check(picker() ~= nil, "the picker is on top of the window and its keyboard: " .. tostring(S.top().title))
S.note("picker:", texts())
S.check(count() == "Pick X-Ray entries (0 of 10)", "ten entries at most")
S.check(texts():find("^Suggested | ☐ Gil Rook · [^|]- | ☐ Jory · [^|]- | ☐ Jory Pell · [^|]- | Cast | ") ~= nil,
    "what the typed words name is on top, and nothing of the book's title")
S.shot("picker")
S.tap({ "^☐ Gil Rook" })
S.tap({ "^☐ Jory ·" })
S.tap({ "^☐ Cass Merrow" })
S.check(count() == "Pick X-Ray entries (3 of 10)", "three ticked, one of them from an earlier book")
S.shot("picker_ticked")
closePicker()
S.check(picker() == nil and Attachments.count() == 1 and S.find("Attach (1)") ~= nil, "closed: one attachment")
S.check(question() == nil, "nothing is asked")
S.check(box():getInputText() == "What do Gil Rook and Jory want from each other?", "the words are still there")
S.shot("window")

-- ── The row again changes that one ──────────────────────────────────────────
S.check(openPicker() ~= nil and texts():find("^☑ Gil Rook · [^|]- | ☑ Jory · [^|]- | ☑ Cass Merrow") ~= nil,
    "opened again, the three lead the list, ticked")
S.tap({ "^☑ Jory" })
closePicker()
S.check(Attachments.count() == 1, "it is that attachment, changed")
S.tap({ "^Attach" })
S.tap("Attached (1): manage…")
S.check(S.find("Remove: X-Ray entries: Gil Rook, Cass Merrow") ~= nil, "the list of what is attached names them: " .. texts())
S.tap("Close")
openPicker()
S.tap({ "^☑ Gil Rook" })
S.tap({ "^☑ Cass Merrow" })
closePicker()
S.check(Attachments.count() == 0 and S.find("Attach") ~= nil, "all taken off: nothing is attached")
openPicker()
S.tap({ "^☐ Gil Rook" })
S.tap({ "^☐ Cass Merrow" })
S.shot("picker_two")
closePicker()

-- ── The Send asks, and sends those entries alone ────────────────────────────
S.tap("Send", box())
S.settle()
S.note("asked:", tostring(question()))
S.check(#sent == 0 and has(question(), "X-Ray entries: Gil Rook, Cass Merrow (attached, built from the book's text)"),
    "the Send asks for them by name")
S.shot("question")
S.tap("Allow once")
S.settle()
local request = sent[#sent] or ""
S.note("sent:", (request:match("=== ATTACHED.*") or request):sub(1, 1200):gsub("\n", " / "))
S.check(#sent == 1 and question() == nil, "allowed, the message goes, asked once")
S.check(has(request, "2 entries of this book's X-Ray, built at"), "the message says what they are, and how far the X-Ray reaches")
S.check(has(request, "Entry 1 (person):\nGil Rook") and has(request, "Entry 2 (person, carried from another book's X-Ray):\nCass Merrow"),
    "each entry under its kind, the earlier book's marked")
S.check(has(request, "Gil Rook") and has(request, "Cass Merrow records the tides"), "with what the X-Ray says of them")
S.check(not has(request, "Orrin Blackwood"), "and of nobody else")
S.check(Attachments.count() == 0, "nothing stays attached for the next message")

-- ── The Reply box ───────────────────────────────────────────────────────────
_G.ActiveChatViewer:askAnotherQuestion()
S.settle()
UIManager:forceRePaint()
box():setInputText("And Jory?")
S.check(openPicker() ~= nil, "the Reply box has the row, and its picker comes up on top")
S.note("picker, reply:", texts():sub(1, 200))
S.check(texts():find("^Suggested | ☐ Jory · [^|]- | ☐ Jory Pell · [^|]- | Cast | ") ~= nil, "with what the reply names on top")
S.tap({ "^☐ Jory ·" })
closePicker()
S.check(S.find("Attach (1)") ~= nil and box():getInputText() == "And Jory?", "attached to the reply, the words kept")
S.tap("Send", box())
S.settle()
S.note("reply asked:", tostring(question()))
if question() then S.tap("Allow once") S.settle() end
request = sent[#sent] or ""
S.check(#sent == 2 and has(request, "an entry of this book's X-Ray, built at") and has(request, "Entry 1 (person):\nJory"),
    "the reply takes it along")

-- ── A book of the group whose text is on Never ──────────────────────────────
local function sendOne(name)
    bookWindow("What has she seen?")
    openPicker()
    local rows = texts()
    S.tap({ "^☐ " .. name })
    closePicker()
    S.tap("Send", box())
    S.settle()
    if question() then S.tap("Allow once") S.settle() end
    return sent[#sent], rows
end
local first = sendOne("Tamsin Vael")
S.check(has(first, "Entry 1 (person):\nTamsin Vael") and has(first, "The Lantern): Kept the harbor lantern"),
    "an entry of this book goes with the sentence an earlier book added to it")
do
    local ds = require("koassistant.storage.doc_settings").resolve(S.book("Mock Series 1"), ui)
    ds:saveSetting(require("koassistant.books.book_settings").PRIVACY_KEY_OF_KIND.book_text, false)
    ds:flush()
end
local after, rows = sendOne("Tamsin Vael")
S.check(after ~= first and has(after, "She distrusts the quiet") and not has(after, "Lantern"),
    "that book on Never: the entry goes without it")
S.check(not has(rows, "Cass Merrow") and has(rows, "Orrin Blackwood"), "and the entries carried from it are not in the list")
S.note("rows, an earlier book on Never:", rows:sub(1, 400))
do
    local ds = require("koassistant.storage.doc_settings").resolve(S.book("Mock Series 1"), ui)
    ds:delSetting(require("koassistant.books.book_settings").PRIVACY_KEY_OF_KIND.book_text)
    ds:flush()
end

-- ── A picture in the reader's own words takes them as its own ───────────────
bookWindow("a storm over the orchard")
openPicker()
S.tap({ "^☐ Gil Rook" })
S.tap({ "^☐ Jory ·" })
closePicker()
S.tap("Generate Image")
S.note("popup, own words:", texts())
S.check(texts():find("^What to draw: a storm over the orchard | Search the text: Off ▾ | X%-Ray entries: Gil Rook, Jory ▾ | ") ~= nil
    and not texts():find("Attached", 1, true), "they are on the picture's list of entries, and no longer attached")
S.check(S.find("Prompt: As you typed it ▾") ~= nil, "the reader's own words still go as typed")
S.check(S.top()._scroll == nil, "it fits the screen")
S.shot("popup_words")
S.tap("Generate")
S.check(drawn and table.concat(drawn.gen_opts.picked or {}, "|") == "Gil Rook|Jory" and drawn.gen_opts.attached == nil,
    "Generate takes both")

-- more than a picture takes: the rest is named
bookWindow("the whole village at the table")
openPicker()
local ticked = {}
for _i = 1, 7 do
    local name = S.tap({ "^☐ " })
    ticked[#ticked + 1] = name:match("^☐ (.-) ·") or name:match("^☐ (.+)$")
end
S.note("ticked:", table.concat(ticked, ", "))
closePicker()
notice = nil
S.tap("Generate Image")
S.note("notice:", tostring(notice))
S.check(notice == "Not added (a picture takes 5 entries at most): " .. ticked[6] .. ", " .. ticked[7],
    "seven attached: the picture takes five and says which two it left out")
S.shot("popup_left_out")
S.tap("Generate")
S.check(drawn and #(drawn.gen_opts.picked or {}) == 5 and drawn.gen_opts.picked[1] == ticked[1], "the first five picked")

-- ── A passage's window: the passage's names, and its picture ────────────────
local function passageWindow()
    S.closeAll()
    W.select(0, 16)
    local words = ui.highlight.selected_text.text
    W.highlightMenu()
    S.tap({ "^Chat/Action" })
    return words
end
S.chapter("The Grafter")
drawn = nil
S.note("passage:", passageWindow())
openPicker()
S.note("picker, passage:", texts():sub(1, 200))
S.shot("picker_passage")
S.tap({ "^☐ Cass Merrow" })
closePicker()
S.tap("Show More Actions…")
S.tap("Generate Image")
S.note("popup, passage:", texts())
S.check(texts():find("X-Ray entries: Cass Merrow", 1, true) ~= nil and not texts():find("Attached", 1, true),
    "a passage's picture has the attached entry first on its list")
S.check(S.find("Prompt: Written by AI ▾") ~= nil, "and its prompt is written by AI for it, which alone reads entries")
S.shot("popup_passage")
S.tap("Generate")
S.check(drawn and drawn.gen_opts.written == true and (drawn.gen_opts.picked or {})[1] == "Cass Merrow", "Generate takes it")
S.check((S.plugin.settings:readSetting("features") or {}).image_gen_writer == false, "no setting changed")

-- ── Where there is nothing to pick from ─────────────────────────────────────
S.closeAll()
S.plugin:onKOAssistantGeneralChat()
S.settle()
S.tap({ "^Attach" })
S.check(S.find("X-Ray entries…") == nil and S.find("Artifact…") ~= nil, "a general chat has no such row")
S.closeAll()
S.open("Mock Series 4")
bookWindow("Who is this?")
S.tap({ "^Attach" })
S.check(S.find("X-Ray entries…") == nil and S.find("Notebook (this book)") ~= nil, "nor has a book without an X-Ray")
S.closeAll()

S.finish()
