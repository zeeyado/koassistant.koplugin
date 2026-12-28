--[[
One window behind every long press (B1077), on KOReader's own menus and windows.

What stands in the window is unit-tested (tests/unit/test_action_hold.lua,
test_chat_defaults.lua, test_hold_window.lua). Here: that it is a small window in the
middle whatever the action, and that the place a button was held in comes back as it
was left, with what the window changed:

- the highlight menu: run once another way with the passage still selected; Remove and
  Move bring the menu back without the button, or with it in its new place, and the
  passage is still selected; every built-in's window stays a small one, its words whole;
- the input window: the window of each button stands over the keyboard, a look changes
  nothing, a pick is on the button once the window is closed, and what was typed is
  still there; Scope beside a book and Ctx beside a passage let the reader pick;
- the Reply box: the same windows, with Move and without Remove;
- KOReader's file menu and its dictionary window: the same window for a button there.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local UIManager, Screen = S.UIManager, S.Screen
local Actions = require("koassistant.prompts.actions")
local ActionHold = require("koassistant.ui.action_hold")

-- What a run would send, caught before the network
require("ui/network/manager").runWhenConnected = function(_self, fn) fn() end
local asked, answer
require("koassistant.request.gpt_query").query = function(_messages, cfg, cb)
    asked = cfg
    if answer then
        cb(true, answer)
        return answer
    end
    cb(false, nil, "caught by the scenario")
end

-- (as many ways to run an action as there can be: two favorites, a domain that some
-- actions leave out, a model that thinks and can search the web)
S.features({ provider = "anthropic", model = "claude-opus-5-6", api_keys = { anthropic = W.FAKE.anthropic },
    favorite_models = { { provider = "anthropic", model = "claude-sonnet-5-6" }, { provider = "anthropic", model = "claude-haiku-5-5" } },
    selected_domain = "synthesis", enable_streaming = false, _emoji_font_offered = true })
S.open("Mock Series 3")
W.features({ enable_book_text_extraction = true })
W.prose(4)
local service = S.plugin.action_service

-- The window on top: { h, w, y } as it is painted
local function box()
    UIManager:forceRePaint()
    local movable = S.top().movable
    return movable and movable.dimen
end
local function rows(w) return table.concat(S.texts(w), " | ") end
-- The highlight menu's own order of the reader's actions, from its buttons
local function order(menu, names)
    local found = {}
    for _i, text in ipairs(S.texts(menu)) do
        for _j, name in ipairs(names) do
            if text == name or text:sub(1, #name + 1) == name .. " " then found[#found + 1] = name end
        end
    end
    return table.concat(found, ", ")
end
local function openMenu()
    S.closeAll()
    if S.ui.highlight.clear then S.ui.highlight:clear() end
    W.select(12, 9)
    return W.highlightMenu()
end
local function selected()
    local sel = S.ui.highlight.selected_text
    return sel and sel.text
end
-- (the window that moves a row of a list, and the list itself, as Back closes them)
local function leaveList()
    local arrows = S.top()
    arrows.tap_close_callback()
    UIManager:close(arrows)
    local list = S.top()
    list:onCloseAllMenus()
    S.settle()
    UIManager:forceRePaint()
end

-- ── The highlight menu ──────────────────────────────────────────────────────

local menu = openMenu()
local passage = selected()
local NAMES = { "Summarize", "Explain", "Quick Explain" }
local shipped = order(menu, NAMES)
S.hold({ "^Explain" })
local window = S.top()
S.check(window.title == "Explain" and window.text:find(Actions.highlight.explain.about, 1, true) == 1,
    "a long press on Explain: its name and one sentence: " .. tostring(window.text))
S.note("held:", rows())
S.shot("explain")
local at = box()
S.check(math.abs((at.y + at.h / 2) - Screen:getHeight() / 2) < Screen:getHeight() / 20, "it stands in the middle")

-- once another way, with the passage
S.tap({ "claude%-sonnet%-5%-6" })
S.check(asked ~= nil and asked.model == "claude-sonnet-5-6", "a model tapped there runs it once, on that model: "
    .. tostring(asked and asked.model))
S.check(S.plugin.settings:readSetting("features").model == "claude-opus-5-6", "the reader's own stays")

-- Remove, and the menu that comes back
menu = openMenu()
S.hold({ "^Quick Explain" })
S.tap("Remove from Menu")
S.check(S.ui.highlight.highlight_dialog == S.top() and S.top() ~= menu, "Remove brings the menu back")
S.check(shipped:find("Quick Explain", 1, true) and order(S.top(), NAMES) == "Explain, Summarize",
    "without the button: " .. order(S.top(), NAMES) .. " (before: " .. shipped .. ")")
S.check(selected() == passage, "the passage is still selected")
service:addToHighlightMenu("quick_explain")

-- Move
menu = openMenu()
local before = order(menu, NAMES)
S.hold({ "^Explain" })
S.tap("Move")
S.check(S.top().buttons and S.texts()[1] == "\u{2191}", "Move opens the menu's list, with the arrows for this button: " .. rows())
S.shot("move")
S.tap("\u{2193}")
leaveList()
S.check(S.top() == S.ui.highlight.highlight_dialog, "the list closed, the menu is back")
S.check(order(S.top(), NAMES) == "Summarize, Explain, Quick Explain",
    "with the button in its new place: " .. order(S.top(), NAMES) .. " (before: " .. before .. ")")
S.check(selected() == passage, "and the passage still selected")
S.shot("menu_after_move")

-- Edit…, and a change there
S.hold({ "^Explain" })
S.tap("Edit…")
S.check(S.top().item_table and S.top().title == "Explain", "Edit… opens its page")
S.top():onCloseAllMenus()
S.settle()
S.check(S.top() == S.ui.highlight.highlight_dialog, "closed again, the menu is there")

-- ── Every built-in's window ─────────────────────────────────────────────────

local tallest, tallest_id, count = 0, nil, 0
local cut = {}
local function words(w, out, depth)
    if type(w) ~= "table" or depth > 14 then return out end
    if type(w.text) == "string" and type(w.isTruncated) == "function" and w:isTruncated() then out[#out + 1] = w.text end
    for i = 1, #w do words(w[i], out, depth + 1) end
    return out
end
for _context, group in pairs(Actions.getAllBuiltin()) do
    for id, action in pairs(group) do
        ActionHold.show(S.plugin, action, { surface = "highlight", run = function() end })
        S.settle()
        local h = box().h / Screen:getHeight()
        if h > tallest then tallest, tallest_id = h, id end
        for _i, text in ipairs(words(S.top(), {}, 0)) do cut[#cut + 1] = id .. ": " .. text end
        count = count + 1
        UIManager:close(S.top())
    end
end
-- (eight rows is the most there are: Model's)
S.check(tallest <= 0.62, string.format("%d windows, the tallest (%s) is %d%% of the screen's height", count, tostring(tallest_id), tallest * 100))
S.check(#cut == 0, "nothing in them is cut short" .. (#cut > 0 and ": " .. table.concat(cut, "; ") or ""))
ActionHold.show(S.plugin, Actions.getById(tallest_id), { surface = "highlight", run = function() end })
S.settle()
S.shot("tallest")
S.closeAll()

-- ── The input window ────────────────────────────────────────────────────────

local TYPED = "Who keeps the lamp?"
local function input()
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if type(w.setInputText) == "function" then return w end
    end
end
local function chips(w)
    local out = {}
    for _i, b in ipairs(S.buttons(w or input())) do out[b.text] = true end
    return out
end
-- Holds every button of the toolbar that begins like this, and says what its window has
local function look(name, pattern, wanted, also)
    S.hold({ pattern })
    local w = S.top()
    local said = tostring(w.title) .. ": " .. rows()
    local good = w ~= input() and w.movable ~= nil
    for _i, text in ipairs(wanted) do good = good and S.find(text) == w end
    if also then good = good and also(w) end
    S.check(good, name .. ": " .. said)
    S.check(box().h <= Screen:getHeight() * 0.6, name .. ": it is a small window (" .. math.floor(box().h / Screen:getHeight() * 100) .. "%)")
    S.shot("held_" .. name)
    return w
end
local function close() S.tap("Close", S.top()) end

S.plugin:onKOAssistantBookChat()
S.settle()
input():setInputText(TYPED)
local shown = table.concat(S.texts(input()), " | ")
S.note("the input window:", shown)
local LOOKS = {
    { "domain", "^\u{1F3DB}", { "Move", "Remove from Toolbar", "All Settings…" } },
    { "web", "^\u{1F310}", { "Search Depth: Standard ▾", "Move", "Remove from Toolbar" } },
    { "text", "^\u{1F50D}", { "Move", "Remove from Toolbar" } },
    { "quick", "^\u{26A1}", { "What It Turns Off…", "Move", "Remove from Toolbar" } },
    { "scope", "^\u{1F3AF}", { "● Nothing", "○ Current chapter", "○ Up to current position", "○ Full document", "Move", "Remove from Toolbar" } },
    { "attach", "^\u{1F4CE}", { "Attach Something…", "Move", "Remove from Toolbar" } },
    { "spoiler", "^\u{1F6E1}", { "Move", "Remove from Toolbar" } },
    { "send", "^Send", { "Move" } },
}
for _i, one in ipairs(LOOKS) do
    look(one[1], one[2], one[3])
    close()
end
S.check(table.concat(S.texts(input()), " | ") == shown, "a look at each changes nothing: " .. table.concat(S.texts(input()), " | "))
S.check(input():getInputText() == TYPED, "and what was typed is still there")

-- a pick: on the button once the window is closed
S.hold({ "^\u{1F3AF}" })
S.tap("○ Current chapter")
S.check(S.find("● Current chapter") == S.top(), "a pick shows in the window, which stays")
close()
S.note("the input window after the pick:", table.concat(S.texts(input()), " | ", 1, 8))
S.check(input():getInputText() == TYPED, "and what was typed is still there")
S.shot("after_a_pick")
S.closeAll()

-- beside a passage the same button is the text around it
openMenu()
S.tap({ "^Chat/Action" })
S.note("the input window beside a passage:", table.concat(S.texts(input()), " | ", 1, 8))
look("context", "^\u{1F3AF}", { "○ None", "● Sentence", "○ Paragraph(s)", "○ Characters", "Send with Every Request: Current chapter ▾",
    "Move", "Remove from Toolbar" })
S.check(not S.top().text:find("Spoiler", 1, true), "nothing about spoiler protection while it cuts nothing off: " .. S.top().text)
S.tap("○ Paragraph(s)")
S.check(S.top().text:find("Spoiler protection is on", 1, true) ~= nil, "a pick that it cuts: said there")
S.tap("○ Sentence")
close()
S.closeAll()

-- ── The Reply box ───────────────────────────────────────────────────────────

answer = "An answer."
S.plugin:onKOAssistantBookChat()
S.settle()
input():setInputText(TYPED)
S.tap({ "^Send" }, input())
_G.ActiveChatViewer:askAnotherQuestion()
S.settle()
input():setInputText(TYPED)
S.note("the Reply box:", table.concat(S.texts(input()), " | "))
for _i, one in ipairs({ { "reply_web", "^\u{1F310}" }, { "reply_attach", "^\u{1F4CE}" }, { "reply_send", "^Send" } }) do
    look(one[1], one[2], { "Move" }, function(w) return not rows(w):find("Remove", 1, true) end)
    close()
end
S.hold({ "^\u{1F310}" })
S.tap("○ On")
close()
S.check(chips()["\u{1F310} ON"] and input():getInputText() == TYPED, "a pick is this chat's at once, the words are kept: "
    .. table.concat(S.texts(input()), " | "))
S.tap("Close", input())
S.closeAll()
answer = nil

-- ── KOReader's dictionary window ────────────────────────────────────────────

S.ui.dictionary:showDict("lantern", { { dict = "A dictionary", word = "lantern", definition = "A light with a case around it." } })
S.settle()
UIManager:forceRePaint()
local lookup = S.top()
S.hold({ "^Dictionary %(KOA%)" })
S.check(S.top().title == "Dictionary" and S.find("Remove from Window") == S.top(), "a button in KOReader's dictionary window: "
    .. tostring(S.top().title) .. ": " .. rows())
S.shot("held_dictionary")
S.tap("Remove from Window")
S.check(S.top() == lookup, "the window is still there (its buttons are KOReader's to make, at the next lookup)")
service:addToDictionaryPopup("dictionary")
S.closeAll()

-- ── KOReader's file menu ────────────────────────────────────────────────────

S.close()
local fm = S.fileManager(S.BOOKS)
local file = S.book("Mock Series 3")
local function fileMenu()
    fm.file_chooser:showFileDialog({ path = file, is_file = true, text = file:match("[^/]+$") })
    S.settle()
    UIManager:forceRePaint()
    return S.top()
end
local dialog = fileMenu()
S.note("the file menu:", rows(dialog))
S.hold({ "^About" })
S.check(S.top() ~= dialog and S.top().title == "About" and S.find("Remove from Menu") == S.top(), "a button in KOReader's file menu: "
    .. tostring(S.top().title) .. ": " .. rows())
S.shot("held_file_menu")
S.tap("Close", S.top())
S.check(S.top() == dialog, "a look leaves the menu open")
S.hold({ "^About" })
S.tap("Remove from Menu")
S.check(not rows():find("About", 1, true) and S.top() ~= dialog, "taken off, the menu goes")
dialog = fileMenu()
S.check(not rows(dialog):find("About", 1, true), "and has no such button when it opens again")
S.closeAll()

S.finish()
