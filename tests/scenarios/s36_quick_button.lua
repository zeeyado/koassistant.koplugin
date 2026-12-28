--[[
The Quick Answer button in KOReader's own highlight menu (B1051).

The Quick Settings tile as a button of the menu a selection gets: not there
until a reader adds it, then right after the model button. On KOReader's real
menu, with a real selection:

- a tap turns Quick Answer on or off; the menu and the selection stay, and
  every button says what a tap does now (the marks follow the preset, as they
  follow a model picked from the model button);
- the action tapped next runs as the button says;
- the tile in Quick Settings and the button are one switch and say the same;
- a book with a value of its own: the button says "(book)", and a tap on it, or
  on any on/off tile of Quick Settings, turns that value over and leaves the one
  for all books as it is; the long press leads to both and to the preset;
- a value the book has from its group ("(group)"), and one that follows from its
  Type or from being finished: a tap opens the window of the long press, which
  says where the value comes from;
- a label longer than the one before it is fitted, not cut.

KOReader's lookup window, given the model button, follows a pick the same way.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local Templates = require("koassistant.prompts.templates")

-- What a tapped action would send, caught before the network
local asked
require("koassistant.request.gpt_query").query = function(_messages, cfg, cb)
    asked = cfg
    cb(false, nil, "caught by the scenario")
end
require("ui/network/manager").runWhenConnected = function(_self, fn) fn() end

S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_web_search = true, enable_book_tools = true, quick_answer_default = false })
S.open("Mock Series 3")
W.prose(4)
local MARKS = require("koassistant.prompts.action_service").MARKS
local service = S.plugin.action_service

local function setting() return (S.plugin.settings:readSetting("features") or {}).quick_answer_default == true end
local function openMenu()
    S.closeAll()
    if S.ui.highlight.clear then S.ui.highlight:clear() end
    W.select(12, 9)
    return W.highlightMenu()
end
-- the texts of the menu's buttons that begin with one of these names
local function reads(menu, names)
    local out = {}
    for _i, name in ipairs(names) do
        for _j, text in ipairs(S.texts(menu)) do
            if text == name or text:sub(1, #name + 1) == name .. " " then out[#out + 1] = text break end
        end
    end
    return table.concat(out, " | ")
end
local WATCHED = { "\u{26A1}", "Explain", "Quick Explain", "Explain in Context", "Connect" }
-- (Explain in Context's source popup offers the book's text and a search of it)
local EITHER = MARKS.book_text .. MARKS.book_search
local function says(menu, expected, what)
    local got = reads(menu, WATCHED)
    S.check(got == expected, what .. (got ~= expected and (": " .. got .. "; expected " .. expected) or ""))
end
-- the notices shown since the last look (they are gone once S.settle has run)
local notices = {}
do
    local show = S.UIManager.show
    S.UIManager.show = function(ui_manager, widget, ...)
        if type(widget) == "table" and widget.toast and widget.text then notices[#notices + 1] = widget end
        return show(ui_manager, widget, ...)
    end
end
local function noticed()
    local texts, cut = {}, false
    for _i, w in ipairs(notices) do
        texts[#texts + 1] = w.text
        local label = w.frame[1][1]
        if label:isTruncated() then cut = true end
    end
    notices = {}
    return table.concat(texts, " | ") .. (cut and " (CUT)" or "")
end

-- ── Where it stands ─────────────────────────────────────────────────────────

local menu = openMenu()
S.check(not table.concat(S.texts(menu), " | "):find("Quick Answer", 1, true), "as shipped the menu has no such button")
S.shot("menu_as_shipped")
for _i, id in ipairs({ "explain_in_context", "connect" }) do service:addToHighlightMenu(id) end

S.closeAll()
S.plugin:showHighlightMenuManager()
S.settle()
local editor = S.top()
for _i, item in ipairs(editor.item_table) do
    if item.action and item.action.id == "quick_switch" then
        editor.onMenuHold(editor, item)
        S.settle()
        S.note("held in the list:", tostring((S.top() or {}).text))
        if S.top() ~= editor then S.UIManager:close(S.top()) end
        editor:onMenuSelect(item)
        S.settle()
        break
    end
end
local ids = service:getHighlightMenuActions()
S.check(ids[1] == "model_switch" and ids[2] == "quick_switch", "added in the menu's list it stands after the model button: "
    .. table.concat({ ids[1], ids[2], ids[3] }, ", "))
S.shot("editor")

-- ── A tap, with the menu open ───────────────────────────────────────────────

menu = openMenu()
says(menu, "⚡ Quick Answer: Off | Explain | Quick Explain | Explain in Context " .. EITHER .. " | Connect " .. MARKS.web,
    "Quick off: what searches the web, and what sends the book's text or searches it")
S.shot("menu_quick_off")
local selected = S.ui.highlight.selected_text and S.ui.highlight.selected_text.text
S.tap("⚡ Quick Answer: Off")
S.check(S.top() == menu and S.ui.highlight.highlight_dialog == menu, "a tap leaves the menu open")
S.check(selected ~= nil and S.ui.highlight.selected_text and S.ui.highlight.selected_text.text == selected, "and the selection")
S.check(setting(), "Quick Answer is on for all books")
says(menu, "⚡ Quick Answer: On | Explain " .. MARKS.quick .. " | Quick Explain " .. MARKS.quick
    .. " | Explain in Context " .. MARKS.book_text .. MARKS.quick .. " | Connect " .. MARKS.web,
    "the open menu says so at once: who takes the preset, whose search it turns off")
S.shot("menu_quick_on")

-- the action tapped next runs as the button says; the other way too
S.tap("Explain " .. MARKS.quick)
S.check(asked and asked.system and asked.system.text:find(Templates.QUICK_ANSWER_NUDGE, 1, true) ~= nil,
    "Explain, tapped from that menu, asks for a quick answer")
menu = openMenu()
says(menu, "⚡ Quick Answer: On | Explain " .. MARKS.quick .. " | Quick Explain " .. MARKS.quick
    .. " | Explain in Context " .. MARKS.book_text .. MARKS.quick .. " | Connect " .. MARKS.web, "the menu opened again says the same")
S.tap("⚡ Quick Answer: On")
S.check(not setting(), "a second tap turns it off")
asked = nil
S.tap("Explain")
S.check(asked and asked.system and not asked.system.text:find(Templates.QUICK_ANSWER_NUDGE, 1, true),
    "and Explain then does not")

-- ── The tile in Quick Settings: the same switch ─────────────────────────────

S.closeAll()
S.plugin:onKOAssistantAISettings()
S.settle()
S.tap("⚡ Quick Answer: Off")
S.check(setting() and S.find("⚡ Quick Answer: On") ~= nil, "the tile turns it on and says so")
S.closeAll()
menu = openMenu()
S.check(reads(menu, { "\u{26A1}" }) == "⚡ Quick Answer: On", "and the menu's button follows")

-- ── A book with a value of its own ──────────────────────────────────────────

S.hold("⚡ Quick Answer: On")
S.check(S.top().title == "Quick Answer" and table.concat(S.texts(), " | ") == "For this book | [Global] | ● On | ○ Off"
        .. " | What It Turns Off… | Move | Remove from Menu | All Settings… | Close",
    "the long press: the setting itself, what it turns off, its place in the menu: " .. table.concat(S.texts(), " | "))
S.shot("held")
S.tap("For this book")
S.tap("○ Off")
S.check(S.find("● Off") ~= nil, "a pick shows at once, the window stays")
S.tap("Close", S.top())
menu = S.top()
says(menu, "⚡ Quick Answer: Off (book) | Explain | Quick Explain | Explain in Context " .. EITHER .. " | Connect " .. MARKS.web,
    "off for this book, whatever is set for all")
S.shot("menu_book_off")
do
    -- the longer label is drawn whole: in a smaller size, or on two lines
    local cut
    for _i, b in ipairs(S.buttons(menu)) do
        if b.text == "⚡ Quick Answer: Off (book)" then
            local label = b.button.label_widget
            cut = label.isTruncated and label:isTruncated() or label.has_split_inside_word or false
        end
    end
    S.check(cut == false, "and drawn whole")
end
noticed()
S.tap("⚡ Quick Answer: Off (book)")
S.check(S.top() == menu and setting(), "a tap leaves the value for all books as it is")
says(menu, "⚡ Quick Answer: On (book) | Explain " .. MARKS.quick .. " | Quick Explain " .. MARKS.quick
    .. " | Explain in Context " .. MARKS.book_text .. MARKS.quick .. " | Connect " .. MARKS.web, "and turns over the book's own, which the button shows")
S.tap("⚡ Quick Answer: On (book)")
S.check(reads(menu, { "\u{26A1}" }) == "⚡ Quick Answer: Off (book)" and noticed() == "", "and back, with no line about it")

-- the same value from the book's group: no tap's to change, so its window opens
do
    local BookSettings = require("koassistant.books.book_settings")
    local BookGroups = require("koassistant.books.book_groups")
    local ds = S.plugin:_openBookDS()
    local group = BookGroups.groupsFor(S.ui.document.file)[1]
    BookGroups.setSetting(group.id, BookSettings.KEY_QUICK_ANSWER, false)
    ds:saveSetting(BookSettings.KEY_QUICK_ANSWER, require("koassistant.storage.book_store").marker(group.id))
    menu = openMenu()
    S.check(reads(menu, { "\u{26A1}" }) == "⚡ Quick Answer: Off (group)", "a value of the book's group: " .. reads(menu, { "\u{26A1}" }))
    S.tap("⚡ Quick Answer: Off (group)")
    local opened = table.concat(S.texts(), " | ")
    S.check(S.top().title == "Quick Answer" and opened == "[For this book] | Global | ○ Follow global (On) | ● Follow group " .. group.name
        .. " (Off) | ○ On | ○ Off | What It Turns Off… | All Settings… | Close", "a tap opens the window, which says where it is from: " .. opened)
    S.check(setting() and BookGroups.getSetting(group.id, BookSettings.KEY_QUICK_ANSWER) == false, "and has changed nothing")
    S.shot("group_window")
    S.tap("○ Follow global (On)")
    S.check(S.find("[For this book]") ~= nil and S.find("● Follow global (On)") ~= nil, "a pick there stays on the book's tab")
    S.tap("Close")
    S.check(S.top() == menu and reads(menu, { "\u{26A1}" }) == "⚡ Quick Answer: On", "and the menu says what holds now: "
        .. reads(menu, { "\u{26A1}" }))
    BookGroups.setSetting(group.id, BookSettings.KEY_QUICK_ANSWER, nil)
    ds:saveSetting(BookSettings.KEY_QUICK_ANSWER, false)
end

-- the on/off tiles of Quick Settings a book can have its own value for
do
    local BookSettings = require("koassistant.books.book_settings")
    local ds = S.plugin:_openBookDS()
    for _i, tile in ipairs({
        { name = "Web Search", key = BookSettings.KEY_WEB_SEARCH, field = "enable_web_search" },
        { name = "Text Search", key = BookSettings.KEY_TOOLS, field = "enable_book_tools" },
        { name = "Quick Answer", key = BookSettings.KEY_QUICK_ANSWER, field = "quick_answer_default" },
        { name = "Spoiler Protection", key = BookSettings.KEY_SPOILER_FREE, field = "spoiler_free_chat" },
    }) do
        S.closeAll()
        local before = ds:readSetting(tile.key)
        ds:saveSetting(tile.key, true)
        S.plugin:onKOAssistantAISettings()
        S.settle()
        local value = (S.plugin.settings:readSetting("features") or {})[tile.field]
        noticed()
        S.tap({ tile.name .. ": On %(book%)" })
        S.check(ds:readSetting(tile.key) == false
            and table.concat(S.texts(), " | "):find(tile.name .. ": Off (book)", 1, true) ~= nil, "the " .. tile.name .. " tile: a tap turns over this book's own value, and the tile says so")
        local now, line = (S.plugin.settings:readSetting("features") or {})[tile.field], noticed()
        -- (with protection off the X-Ray's newest checkpoint is shown at once, and that is said)
        S.check(now == value and (line == "" or line:find("^X%-Ray updated to ") ~= nil),
            "the one for all books is left alone, with no line about it: " .. tostring(value) .. ", " .. tostring(now) .. " " .. line)
        ds:saveSetting(tile.key, before)
    end
    -- the two other reasons a book is not protected, whatever is set for all: the window says which
    S.closeAll()
    ds:saveSetting(BookSettings.KEY_SPOILER_FREE, nil)
    for _i, why in ipairs({
        { mark = "Type: Paper", says = "Off here, whatever is picked below: the Type is Paper, and there is nothing in one to spoil.",
          set = function(on) ds:saveSetting(BookSettings.KEY_TYPE, on and "paper" or nil) end },
        { mark = "book finished", says = "Off here by itself: this book is marked finished. Pick On for this book to keep it on.",
          set = function(on)
              local summary = S.ui.doc_settings:readSetting("summary") or {}
              summary.status = on and "complete" or "reading"
              S.ui.doc_settings:saveSetting("summary", summary)
          end },
    }) do
        why.set(true)
        S.plugin:onKOAssistantAISettings()
        S.settle()
        local value = (S.plugin.settings:readSetting("features") or {}).spoiler_free_chat
        S.tap({ "Spoiler Protection: Off %(" .. why.mark .. "%)" })
        local window = S.top()
        S.check(window.title == "Spoiler Protection" and window.text:find(why.says, 1, true) ~= nil
            and S.find("[For this book]") ~= nil, "Spoiler Protection, " .. why.mark .. ": its window says why: " .. tostring(window.text))
        S.shot("spoiler_" .. (why.mark:find("Type") and "type" or "finished"))
        S.check((S.plugin.settings:readSetting("features") or {}).spoiler_free_chat == value
            and ds:readSetting(BookSettings.KEY_SPOILER_FREE) == nil, "and nothing was changed")
        if why.mark == "book finished" then
            -- On for this book itself counts, though it is finished; a tap on the tile turns it over
            S.tap("○ On")
            S.tap("Close")
            S.shot("spoiler_finished_on")
            S.tap({ "Spoiler Protection: On %(book%)" })
            S.check(ds:readSetting(BookSettings.KEY_SPOILER_FREE) == false
                and table.concat(S.texts(), " | "):find("Spoiler Protection: Off (book finished)", 1, true) ~= nil,
                "a finished book is protected where the reader says so for it: " .. tostring(ds:readSetting(BookSettings.KEY_SPOILER_FREE)))
            ds:saveSetting(BookSettings.KEY_SPOILER_FREE, nil)
        end
        S.closeAll()
        why.set(false)
    end
end

-- ── A model picked from the model button: the marks follow it too ───────────

do
    local RunOptions = require("koassistant.request.run_options")
    W.features({ api_keys = { anthropic = W.FAKE.anthropic, mistral = "sk-scenario-not-a-key" } })
    RunOptions.toggleFavorite(S.plugin, "mistral", "mistral-large-latest")
    menu = openMenu()
    says(menu, "⚡ Quick Answer: Off (book) | Explain | Quick Explain | Explain in Context " .. EITHER .. " | Connect " .. MARKS.web,
        "a model that can search the web")
    S.tap({ "^\u{1F916}" })
    S.tap({ "^○ .*mistral%-large%-latest" })
    S.check(S.top() == menu, "a model is picked, the menu stays")
    says(menu, "⚡ Quick Answer: Off (book) | Explain | Quick Explain | Explain in Context " .. EITHER .. " | Connect",
        "at a provider without web search nothing claims it any more")
    S.check(reads(menu, { "\u{1F916}" }):find("mistral-large-latest", 1, true) ~= nil, "and the model button names it")
    S.shot("menu_other_model")
end

-- ── KOReader's lookup window with the model button: its marks follow too ─────

do
    W.features({ provider = "anthropic", model = "claude-haiku-5-5" })
    service:addToDictionaryPopup("model_switch")
    service:addToDictionaryPopup("connect")
    S.closeAll()
    S.ui.dictionary:showDict("lantern", { { dict = "A dictionary", word = "lantern", definition = "A light with a case around it." } })
    S.settle()
    local window = S.top()
    local function shown(id)
        for i, action in ipairs(service:getDictionaryPopupActionObjects(true, S.ui.document.file)) do
            if action.id == id then
                local button = window.button_table:getButtonById(require("koassistant.ui.dict_buttons").specId(i, id))
                return button and button.text
            end
        end
    end
    S.check(shown("connect") == "Connect " .. MARKS.web, "the lookup window, a model that can search the web: " .. tostring(shown("connect")))
    S.tap({ "^\u{1F916}" }, window)
    S.tap({ "^○ .*mistral%-large%-latest" })
    S.check(S.top() == window, "a model is picked, the window stays")
    S.check(shown("connect") == "Connect", "and nothing in it claims a search any more: " .. tostring(shown("connect")))
    S.check((shown("model_switch") or ""):find("mistral-large-latest", 1, true) ~= nil, "its model button names the model")
    S.shot("lookup_other_model")
    S.closeAll()
end

-- ── Taken out again ─────────────────────────────────────────────────────────

openMenu()
S.hold("⚡ Quick Answer: Off (book)")
S.tap("Remove from Menu")
S.check(reads(S.top(), { "\u{26A1}" }) == "", "the open menu is drawn again without it")
menu = openMenu()
S.check(reads(menu, { "\u{26A1}" }) == "" and not service:isInHighlightMenu("quick_switch"), "removed, it is gone the next time the menu opens")
S.closeAll()

S.finish()
