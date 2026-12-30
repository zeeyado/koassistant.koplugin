--[[
What a tap on a passage's action takes of the text, kept by the reader (B202).

Explain in Context, Analyze in Context and Thematic Connection ask at every tap
what to take of the text. "Always run like this" in the popup that asks keeps the
answer, and a tap then runs at once, wherever the action is tapped. Walked with
the reader's own taps on KOReader's own windows; every request is read as it
would go out:

- the row stands above Run and says No; its small menu hangs from it; what is
  picked there is kept by Run alone, never by the popup's X;
- kept in this book: a tap in the highlight menu and one in the input window run
  at once, with the Text button off too; the button's mark says what goes;
  another action still asks;
- the action's long press: the popup for one run, which changes nothing, and
  Source, where "Ask every time" brings the popup back;
- in all books: another book's tap runs at once too; the list in Settings says so
  for each action, and so does the row in the book's own settings;
- a full document is asked about once, when it is kept; a yes to it leaves the
  line about spoilers in a passage's request (the whole text only explains the
  passage) and takes it out of the reader's own action about the book;
- a pick that cannot run now opens the popup, which says why: no summary yet, or
  the text on Never. Nothing goes in its place.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local UIManager = S.UIManager
local FACE = os.getenv("KOA_EMOJI") ~= nil -- a run for pictures, with the icons font

-- Every request as it would go out, nothing on the network
local sent = {}
require("koassistant.request.gpt_query").query = function(messages, cfg, on_done)
    local parts = {}
    for _i, m in ipairs(messages) do parts[#parts + 1] = tostring(m.content) end
    sent[#sent + 1] = { searched = cfg.tools ~= nil, text = table.concat(parts, "\n") }
    on_done(true, "An answer.")
    return "An answer."
end
require("ui/network/manager").runWhenConnected = function(_self, fn) fn() end

S.shippedSettings()
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_streaming = false, tool_whole_text = false, minimal_popup_mode = "off", spoiler_free_chat = true,
    enable_emoji_icons = FACE, enable_emoji_panel_icons = FACE, enable_data_access_indicators = true })
W.preSetting("custom_actions", { { text = "What it is about", context = "book", enabled = true,
    prompt = "What is {title} about?\n{document_context_section}", use_book_text = true, source_selection = true } })
S.open("Mock Series 3")
W.features({ enable_book_text_extraction = true })
for _i, id in ipairs({ "explain_in_context", "analyze_in_context" }) do
    S.plugin.action_service:addToHighlightMenu(id)
end
W.prose(4)

local EXPLAIN = { "^Explain in Context" }
local MARKS = require("koassistant.prompts.action_service").MARKS
local ROW = "Always run like this: "

-- What the requests since `before` carry of the text, in order
local function carried(before)
    local each = {}
    for i = before + 1, #sent do
        local text = sent[i].text
        each[#each + 1] = sent[i].searched and "a search"
            or text:find("Text from the beginning up to the reader's current page:", 1, true) and "the text up to the page"
            or text:find('Text of section "Up to ', 1, true) and "the text up to the page"
            or text:find("Full document:", 1, true) and "the whole text"
            or "the answer"
    end
    return #each > 0 and table.concat(each, ", then ") or "nothing"
end
local function goes(expected, what, act)
    local before = #sent
    act()
    S.settle()
    local got = carried(before)
    S.check(got == expected, what .. ": " .. got .. (got ~= expected and " (expected " .. expected .. ")" or ""))
end
local function highlightMenu()
    S.closeAll()
    W.select(0, 16)
    W.highlightMenu()
end
-- A button of the window on top, by the start of its text
local function button(start, w)
    for _i, b in ipairs(S.buttons(w or S.top())) do
        if tostring(b.text):find(start, 1, true) == 1 then return b end
    end
end
local function row() local b = button(ROW) return b and b.text:sub(#ROW + 1):gsub(" ▾$", "") or "(no such row)" end
local function picked()
    local on = {}
    for _i, b in ipairs(S.buttons()) do if b.checked then on[#on + 1] = b.text end end
    return table.concat(on, " + ")
end
local function popupIs(expected_row, expected_pick, what)
    local r, p = row(), picked()
    S.check(r == expected_row and p:find(expected_pick, 1, true) ~= nil, what .. ": " .. r .. " | " .. p)
end
-- The popup, by a tap in the highlight menu
local function ask(name)
    highlightMenu()
    S.tap(name or EXPLAIN)
end
-- The row's small menu, one of its lines tapped
local function keep(words)
    S.tap({ "^" .. ROW })
    S.tap(words)
end
local SEARCH, SEND = "Search the text (only passages are sent)", "Send the text"

-- ── The row ─────────────────────────────────────────────────────────────────
print("-- the row")
goes("nothing", "as shipped a tap asks", ask)
popupIs("No", SEARCH, "the popup has the row")
do
    local mine, run = button(ROW).button, button("Run").button
    S.check(mine.dimen.y < run.dimen.y, "it stands above Run")
    S.check(not mine.did_truncation_tweaks, "and its words fit")
    S.shot("popup")
    local top = mine.dimen.y
    S.tap({ "^" .. ROW })
    local menu = S.top()
    local rows = table.concat(S.texts(menu), " | ")
    S.check(rows == "✓ No | In this book | In all books | Close", "its small menu: " .. rows)
    local box = menu.movable and menu.movable.dimen or menu.dimen
    S.check(box ~= nil and (math.abs(box.y + box.h - top) < 12 or math.abs(box.y - (top + mine.dimen.h)) < 12),
        "it hangs from the row (menu " .. tostring(box and box.y) .. " to " .. tostring(box and box.y + box.h) .. ", row at " .. top .. ")")
    S.shot("small_menu")
end
S.tap("In this book")
popupIs("In this book", SEARCH, "picked there, the popup says so")
S.shot("popup_in_this_book")
S.tap("Send the text")
popupIs("In this book", SEND, "another source: the row stays as it was set")
S.closeAll()
goes("nothing", "closed without Run: the next tap asks", ask)
popupIs("No", SEARCH, "and nothing was kept")

-- ── Kept in this book ───────────────────────────────────────────────────────
print("-- in this book")
keep("In this book")
goes("a search", "Run", function() S.tap("Run") end)
local function label(start)
    highlightMenu()
    local b = button(start)
    return b and b.text or "(not there)"
end
S.check(label("Explain in Context") == "Explain in Context " .. MARKS.book_search,
    "the button's mark is the search's alone: " .. label("Explain in Context"))
goes("a search", "a tap in the highlight menu runs at once", ask)
local function windowTap(state)
    highlightMenu()
    S.tap({ "^Chat/Action" })
    if not S.find(state) then S.tap({ "^Text O" }) end
    local reads = S.find(state) ~= nil
    goes("a search", "a tap in the input window that reads " .. state .. (reads and "" or " (IT DOES NOT)"),
        function() S.tap(EXPLAIN) end)
end
if not FACE then
    windowTap("Text OFF")
    windowTap("Text ON")
end
goes("nothing", "Analyze in Context still asks", function() ask({ "^Analyze in Context" }) end)
popupIs("No", SEARCH, "with its own row")

-- ── The long press ──────────────────────────────────────────────────────────
print("-- the long press")
local function hold()
    highlightMenu()
    S.hold(EXPLAIN)
end
hold()
local rows = table.concat(S.texts(), " | ")
S.check(rows:find("Scope and source…", 1, true) ~= nil and rows:find("Source: Search the text ▾", 1, true) ~= nil,
    "the long press has the popup and the source: " .. rows)
S.shot("long_press")
goes("nothing", "Scope and source…", function() S.tap("Scope and source…") end)
popupIs("In this book", SEARCH, "the popup, on what is kept")
S.tap(SEND)
popupIs("No", SEND, "another pick is this one run's")
goes("the text up to the page", "Run", function() S.tap("Run") end)
goes("a search", "and the next tap runs as kept", ask)
hold()
S.tap("Source: Search the text ▾")
rows = table.concat(S.texts(), " | ")
S.check(rows:find("[For this book]", 1, true) ~= nil and rows:find("● Search the text", 1, true) ~= nil,
    "Source opens on this book's: " .. rows)
S.shot("picker")
S.tap("○ Ask every time")
S.closeAll()
goes("nothing", "Ask every time: the popup is back", ask)
popupIs("No", SEARCH, "and says so")

-- ── In all books ────────────────────────────────────────────────────────────
print("-- in all books")
S.tap(SEND)
keep("In all books")
goes("the text up to the page", "Run", function() S.tap("Run") end)
goes("the text up to the page", "the next tap", ask)
S.closeAll()
S.close()
S.open("Mock Series 2")
W.prose(4)
goes("the text up to the page", "another book's first tap runs at once too", ask)
S.closeAll()
S.menuPath({ "KOAssistant", "AI Answers", "Text Search", "Source for Each Action…" })
rows = table.concat(S.texts(), " | ")
S.check(rows:find("Explain in Context: Send the text", 1, true) ~= nil and rows:find("Analyze in Context: Ask every time", 1, true) ~= nil
    and rows:find("Thematic Connection: Ask every time", 1, true) ~= nil, "Settings lists each action: " .. rows)
S.shot("settings_list")
S.closeAll()
S.closeMenu()

-- ── The whole text, asked about once ────────────────────────────────────────
print("-- a full document")
local UNREAD = "This covers parts you haven't read yet."
hold()
S.tap("Scope and source…")
S.tap({ "^Full document" })
keep("In this book")
goes("nothing", "Run asks first", function() S.tap("Run") end)
local asked = false
for i = #UIManager._window_stack, 1, -1 do
    local w = UIManager._window_stack[i].widget
    if tostring(w.text or w.title or ""):find(UNREAD, 1, true) then asked = true end
end
S.check(asked, "\"" .. UNREAD .. "\"")
S.shot("unread_question")
goes("the whole text", "a yes", function() S.tap("Continue") end)
goes("the whole text", "and the next tap asks nothing", ask)
S.closeAll()
-- The line about spoilers of the last request, and whether it is there
local function reminded(expected, what)
    local there = sent[#sent].text:find("Do not reveal", 1, true) ~= nil
    S.check(there == expected, what .. ": " .. (there and "reminded" or "not reminded"))
end
reminded(true, "a passage explained by the whole text")
local ABOUT = S.plugin.settings:readSetting("custom_actions")[1].id
local function about()
    S.plugin:executeBookLevelAction(ABOUT)
    S.settle()
end
goes("nothing", "the reader's own action about the book asks", about)
S.shot("own_book_action")
S.tap({ "^Up to current position" })
goes("the text up to the page", "up to the place", function() S.tap("Run") end)
reminded(true, "the book up to the place")
S.closeAll()
about()
S.tap({ "^Full document" })
goes("nothing", "the whole book: a question first", function() S.tap("Run") end)
goes("the whole text", "a yes", function() S.tap("Continue") end)
reminded(false, "asked for on purpose, the whole book may be told of")
S.closeAll()
require("koassistant.books.book_settings").show({ plugin = S.plugin, ui = S.ui })
S.settle()
S.tap({ "^Chat behavior" })
local own = button("Source for each action")
S.check(own ~= nil and own.text == "Source for each action (1) ▸", "Book Settings counts the one of its own: " .. (own and own.text or "(no such row)"))
S.tap({ "^Source for each action" })
rows = table.concat(S.texts(), " | ")
S.check(rows:find("Explain in Context: Send the text (full document)", 1, true) ~= nil
    and rows:find("Analyze in Context: Follow global (Ask every time)", 1, true) ~= nil, "and says them: " .. rows)
S.shot("book_list")

-- ── What cannot run ─────────────────────────────────────────────────────────
print("-- what cannot run")
local function line()
    local found
    local function walk(node, depth)
        if type(node) ~= "table" or depth > 30 or found then return end
        if type(node.text) == "string" and node.text:find("^Kept for this action") then found = node.text return end
        for i = 1, #node do walk(node[i], depth + 1) end
    end
    walk(S.top(), 0)
    return found or "(no line)"
end
hold()
S.tap({ "^Source: Send the text" })
S.tap("○ Use the summary")
S.closeAll()
goes("nothing", "a summary there is none of: the popup opens", ask)
S.check(line() == "Kept for this action: Use the summary. This text has no summary yet.", "it says: " .. line())
S.check(picked():find("Generate summary", 1, true) ~= nil, "on making one: " .. picked())
S.shot("no_summary")
hold()
S.tap({ "^Source: Use the summary" })
S.tap("○ Search the text")
W.features({ enable_book_text_extraction = "never" })
goes("nothing", "the text on Never: the popup opens", ask)
S.check(line() == "Kept for this action: Search the text. It can't run here.", "it says: " .. line())
S.shot("text_on_never")
W.features({ enable_book_text_extraction = true })
goes("a search", "allowed again, the tap runs at once", ask)
S.finish()
