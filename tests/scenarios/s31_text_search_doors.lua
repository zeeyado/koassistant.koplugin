--[[
Text Search: one name, and the doors to what it is (B950).

The AI's search of the open text is called Text Search on every screen, and a
long press on its button says what it is, in one sentence, and leads to its
settings: from the Quick Settings panel, from the input window's toolbar and
from the Reply box. Walked here with the reader's taps on KOReader's own windows:

- Settings: Text Search stands beside Web Search and opens on what it is;
- each long press opens the picker, whose All Settings… row opens that screen;
  closed again, the button shows the value as it was left there;
- nothing opened from a window with the on-screen keyboard up (the Reply box
  always, the input window once its field was tapped) lies under the keyboard:
  KOReader keeps the keyboard above every plain window. Walked for every button
  of the two windows that opens something, by its tap or its long press;
- the source popup of Explain in Context names its two ways as a pair, Send the
  text and Search the text; it opens on the search whether the window's Text
  button reads OFF or ON, which is for what is typed (B974); and the search
  stays where it was picked when a part of the text is picked after it: a
  section, a range of sections, from a section on, up to the reader's place
  (B148).
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local UIManager = S.UIManager

-- KOReader's on-screen keyboard on a device with a real one too (a computer
-- shows none unless its reader asked for it)
_G.G_reader_settings:saveSetting("virtual_keyboard_enabled", true)
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_emoji_icons = false, enable_emoji_panel_icons = false, enable_data_access_indicators = false,
    enable_web_search = false, enable_book_tools = false, quick_answer_default = false })
S.open("Mock Series 3")
W.features({ enable_book_text_extraction = true })
W.prose(4)

local function stack()
    local names = {}
    for _i, w in ipairs(UIManager._window_stack) do names[#names + 1] = w.widget end
    return names
end
-- The window on top, whatever it is; the on-screen keyboard among the windows
local function keyboardAt()
    for i, w in ipairs(stack()) do
        if w.name == "VirtualKeyboard" then return i end
    end
end
local function placeOf(widget)
    for i, w in ipairs(stack()) do
        if w == widget then return i end
    end
end
-- The settings window a picker's All Settings… row opens: its list
local function settingsList()
    local w = S.top()
    return w and w[1] and w[1].item_table and w[1] or nil
end
local function rowsOf(menu)
    local out = {}
    for _i, item in ipairs(menu.item_table) do out[#out + 1] = tostring(S.itemText(item)) end
    return out
end
local function tapRow(menu, text)
    for _i, item in ipairs(menu.item_table) do
        if S.itemText(item) == text then
            menu:onMenuSelect(item)
            S.settle()
            UIManager:forceRePaint()
            return
        end
    end
    error("no row " .. text .. "; there: " .. table.concat(rowsOf(menu), " | "))
end
local function withWindow(field)
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if type(w[field]) == "function" then return w end
    end
end

local LINE = "The AI can search the text and read what it needs."
local ROWS = LINE .. " | Enable Text Search | Source for Each Action… | Search Depth: Standard"
    .. " | Read Short Texts Whole: Medium | When It Searches: Before the answer"
    .. " | Show Link Under Answers | Show Lookups (debug)"

-- ── The settings ────────────────────────────────────────────────────────────
S.menuPath({ "KOAssistant", "Advanced" })
local advanced = S.menuRows()
local at
for i, row in ipairs(advanced) do if row == "Text Search" then at = i end end
S.check(at ~= nil and advanced[at - 1] == "Web Search", "Settings, Advanced: Text Search stands under Web Search")
S.shot("advanced")
S.menuTap("Text Search")
local rows = table.concat(S.menuRows(), " | ")
S.check(rows == ROWS, "its screen, from what it is to its debug row: " .. rows)
S.shot("settings")
S.closeMenu()

-- ── A picker opened by a long press, and the way through it ──────────────────
-- from = the button's words now, to = what they are once the search is switched
-- the other way in the settings the picker leads to
local function throughThePicker(where, from, to, shot)
    S.hold(from)
    local picker = S.top()
    -- (a tile's window has the sentence under its name, a chip's picker in its title)
    local title = tostring(picker.title) .. (type(picker.text) == "string" and "\n" .. picker.text or "")
    S.check(title:sub(1, #LINE + 12) == "Text Search\n" .. LINE, where .. ": the long press says what it is")
    local keys = keyboardAt()
    S.check(keys == nil or keys < (placeOf(picker) or 0), where .. ": the picker does not lie under the keyboard")
    if shot then S.shot(shot) end
    S.tap("All Settings…")
    local menu = settingsList()
    S.check(menu ~= nil and rowsOf(menu)[2] == "Enable Text Search", where .. ": All Settings… opens the Text Search screen")
    keys = keyboardAt()
    S.check(keys == nil or keys < (placeOf(S.top()) or 0), where .. ": nor do the settings")
    if shot then S.shot(shot .. "_all_settings") end
    if not menu then return end
    tapRow(menu, "Enable Text Search")
    menu:closeMenu()
    S.settle()
    UIManager:forceRePaint()
    local shown
    for i = #UIManager._window_stack, 1, -1 do
        for _j, text in ipairs(S.texts(UIManager._window_stack[i].widget)) do
            if text == to then shown = true end
        end
    end
    S.check(shown == true, where .. ": closed again, its button reads " .. to)
end

-- Every other button that opens something: pressed with the keyboard up, what
-- it opens is the window on top and the keyboard is gone. open() shows the
-- window with its keyboard and returns it; each press = { "tap" | "hold", the
-- button's words }
local function opensOverTheKeyboard(where, open, presses)
    local fine, wrong = {}, {}
    for _i, press in ipairs(presses) do
        S.closeAll()
        local box = open()
        if not keyboardAt() then wrong[#wrong + 1] = "no keyboard to begin with" break end
        local text = S[press[1]](press[2])
        local name = press[1] .. " " .. text
        local list = (keyboardAt() or S.top() == box) and wrong or fine
        list[#list + 1] = name
    end
    S.check(#wrong == 0 and #fine == #presses, where .. ": over the keyboard: " .. table.concat(fine, ", ")
        .. (#wrong > 0 and ("; under it, or nothing opened: " .. table.concat(wrong, ", ")) or ""))
    S.closeAll()
end

-- The Quick Settings panel
S.plugin:onKOAssistantAISettings()
S.settle()
S.shot("quick_settings")
throughThePicker("Quick Settings", "Text Search: Off", "Text Search: On", "picker")
S.closeAll()

-- The input window, its field tapped first: the keyboard is up
local function inputWindow()
    S.plugin:onKOAssistantBookChat()
    S.settle()
    local input = withWindow("setInputText")
    input:onShowKeyboard()
    S.settle()
    return input
end
S.plugin:onKOAssistantBookChat()
S.settle()
S.shot("input_window")
S.closeAll()
inputWindow()
S.check(keyboardAt() ~= nil, "the input window: the keyboard is up")
throughThePicker("the input window", "Text ON", "Text OFF", "input_picker")
opensOverTheKeyboard("the input window", function()
    local input = inputWindow()
    input:setInputText("A question.")
    return input
end, {
    { "tap", { "Domain$" } }, { "hold", { "^Web O" } }, { "hold", { "^Text O" } }, { "hold", { "^Quick" } },
    { "tap", { "^Scope" } }, { "hold", { "^Scope" } }, { "tap", { "^Attach" } }, { "hold", { "^Attach" } },
    { "hold", { "^\u{F132} O" } }, { "hold", "Send" }, { "hold", { "^About" } }, { "tap", "View Artifacts" },
})

-- The Reply box, which opens with its keyboard
local MessageHistory = require("koassistant.request.message_history")
local Viewer = require("koassistant.ui.chatgptviewer")
local history = MessageHistory:new("system prompt")
history:addUserMessage("a passage", true)
history:addAssistantMessage("An answer.", "claude-haiku-5-5")
local features = {}
for k, v in pairs(S.plugin.settings:readSetting("features")) do features[k] = v end
features.is_book_context = true
local config = { features = features, provider = "anthropic" }
local function replyBox(draft)
    local viewer = Viewer:new{ title = "chat", text = history:createResultText(nil, config), configuration = config,
        original_history = history, _message_history = history, _plugin = S.plugin, _ui = S.ui,
        onAskQuestion = function() end }
    UIManager:show(viewer)
    S.settle()
    viewer.reply_draft = draft
    viewer:askAnotherQuestion()
    S.settle()
    UIManager:forceRePaint()
    return withWindow("setInputText")
end
replyBox()
S.shot("reply_box")
S.check(keyboardAt() ~= nil, "the Reply box: the keyboard is up")
throughThePicker("the Reply box", "Text OFF", "Text ON", "reply_picker")
opensOverTheKeyboard("the Reply box", function() return replyBox("A reply.") end, {
    { "hold", { "^Web O" } }, { "hold", { "^Text O" } }, { "hold", { "^Quick" } }, { "tap", { "^Attach" } },
    { "hold", { "^Attach" } }, { "hold", "Send" },
})

-- ── The source popup ────────────────────────────────────────────────────────
W.select(0, 16)
W.highlightMenu()
S.tap({ "^Chat/Action" })
S.tap({ "^Explain in Context" })
S.shot("source_popup")
local named = {}
for _i, b in ipairs(S.buttons()) do named[#named + 1] = tostring(b.text) end
local all = table.concat(named, " | ")
S.check(all:find("Send the text", 1, true) ~= nil and all:find("Search the text (only passages are sent)", 1, true) ~= nil,
    "Explain in Context: Send the text, Search the text: " .. all)

-- What of the text a run covers is one pick, how it reaches the model another
local function picked()
    local on = {}
    for _i, b in ipairs(S.buttons()) do
        if b.checked then on[#on + 1] = b.text end
    end
    return table.concat(on, " + ")
end
-- The table of contents a section is picked from sits inside a container
local function menuIn(w, depth)
    if type(w) ~= "table" or (depth or 0) > 6 then return nil end
    if w.item_table and w.onMenuSelect then return w end
    for i = 1, #w do
        local m = menuIn(w[i], (depth or 0) + 1)
        if m then return m end
    end
end
local function pickSection(n)
    local toc = menuIn(S.top())
    S.tap(toc.item_table[n].text, toc)
    S.settle()
end
local SEARCH = "Search the text (only passages are sent)"
for _i, state in ipairs({ "Text OFF", "Text ON" }) do
    S.closeAll()
    W.select(0, 16)
    W.highlightMenu()
    S.tap({ "^Chat/Action" })
    if not S.find(state) then S.tap({ "^Text O" }) end
    local reads = S.find(state) ~= nil
    S.tap({ "^Explain in Context" })
    S.check(reads and picked():find(SEARCH, 1, true) ~= nil,
        "from a window that reads " .. state .. " it opens on the search: " .. picked())
end
S.tap("Pick section…")
pickSection(2)
S.check(picked() == "Pick section… + " .. SEARCH, "a section: the search stays: " .. picked())
S.shot("source_popup_section")
S.tap("Pick section range…")
pickSection(1)
pickSection(3)
S.check(picked() == "Pick section range… + " .. SEARCH, "a range of sections: the search stays: " .. picked())
S.tap({ "^From section" })
pickSection(1)
S.check(picked():find("^From section") ~= nil and picked():find(SEARCH, 1, true) ~= nil, "from a section on: " .. picked())
S.tap({ "^Up to current position" })
S.check(picked():find("^Up to current position") ~= nil and picked():find(SEARCH, 1, true) ~= nil,
    "up to the reader's place: " .. picked())
S.tap("Send the text")
S.tap("Pick section…")
pickSection(2)
S.check(picked() == "Pick section… + Send the text", "and the text stays where it was the pick: " .. picked())
S.finish()
