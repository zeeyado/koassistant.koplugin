-- A default changed by the long press on a chat's own button reaches the chat
-- the reader is in (B964).
--
-- A long press on a button of the toolbar (Domain, Web, Text, Quick, Scope or Ctx,
-- Spoiler), in the input window and in the Reply box, opens the window of what the
-- button stands for, with its default (B1077). In the Reply box a pick there once
-- changed new chats alone, and the button of the open chat stood as it was; in the
-- input window every close, a mere look included, threw away what the reader had
-- tapped for this chat. Both ask one function now (BookSettings.showChatDefault),
-- which says what of a visit concerns the chat. Driven here with the real windows.
--
-- Run: lua tests/unit/test_chat_defaults.lua  (or lua tests/run_tests.lua --unit)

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
local Recorder = require("ui_recorder")
-- (KOReader's list, which Move opens the toolbar's own in)
local loaded_before, menu_before = {}, package.loaded["ui/widget/menu"]
for name in pairs(package.loaded) do loaded_before[name] = true end
package.loaded["ui/widget/menu"] = menu_before or {}
local BookSettings = require("koassistant.books.book_settings")
local SafeDocSettings = require("koassistant.storage.doc_settings")

print("")
print(string.rep("=", 50))
print("  Unit Tests: a default changed from a chat's own button")
print(string.rep("=", 50))

local BOOK = "/books/one.epub"

-- One visit to the window of `kind`: `act(ui, doors)` does what a reader does
-- there, and Close ends it where it is still open. Returns what the chat is told:
-- "nothing" for a visit that does not concern it, else its on (nil = "as it is") and
-- the settings it is handed
local function visit(kind, state, act)
    state.features = state.features or {}
    state.book = state.book or {}
    local ds = {
        readSetting = function(_self, k) return state.book[k] end,
        readRaw = function(_self, k) return state.book[k] end,
        saveSetting = function(_self, k, v) state.book[k] = v end,
        delSetting = function(_self, k) state.book[k] = nil end,
        flush = function() end,
    }
    local ui = Recorder.install()
    local real_resolve = SafeDocSettings.resolve
    SafeDocSettings.resolve = function(path) return path == BOOK and ds or nil end
    local told, change = 0, nil
    local settings_doors = { state = state }
    local settings = {
        readSetting = function() return state.features end,
        saveSetting = function(_self, _k, v) state.features = v end,
        flush = function() end,
    }
    local ok, err = pcall(function()
        BookSettings.showChatDefault(kind, {
            plugin = {
                settings = settings,
                action_service = { settings = settings },
                updateConfigFromSettings = function() end,
                onKOAssistantSettings = function(_self, id, on_close)
                    settings_doors[#settings_doors + 1] = { id = id, on_close = on_close }
                end,
            },
            document_path = not state.no_book and BOOK or nil,
            provider = state.provider,
            note = state.note, fixed = state.fixed,
            on_close = function(c) told, change = told + 1, c end,
        })
        act(ui, settings_doors)
        if ui:has("Close") then ui:tap("Close") end
    end)
    ui:restore()
    SafeDocSettings.resolve = real_resolve
    if not ok then error(err, 0) end
    TestRunner:assertEqual(told, 1, kind .. ": the window behind it is told once")
    if not change then return "nothing" end
    local handed = {}
    change.onto(handed)
    return change.on, handed
end
-- The words and the rows of a window, "==" for its double line, the tab that is shown
-- in brackets
local function window(ui)
    local rows = {}
    for _idx, row in ipairs(ui:top().buttons) do
        local cells = {}
        for _j, b in ipairs(row) do cells[#cells + 1] = Recorder.words(b) end
        rows[#rows + 1] = #row == 0 and "==" or table.concat(cells, " + ")
    end
    return table.concat(rows, " / "), ui:top().title
end
-- What a chat is handed, in one line
local function line(t)
    local keys, out = {}, {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    for _idx, k in ipairs(keys) do out[#out + 1] = k .. "=" .. tostring(t[k]) end
    return table.concat(out, " ")
end

print("\n  [a look, a pick]")

TestRunner:test("a look changes nothing, whichever way it ends", function()
    for _idx, kind in ipairs({ "web", "text", "quick", "spoiler", "scope", "context", "domain" }) do
        TestRunner:assertEqual(visit(kind, {}, function(ui) ui:tap("Close") end), "nothing", kind .. ": Close")
        TestRunner:assertEqual(visit(kind, {}, function(ui) ui:tapOutside() end), "nothing", kind .. ": a tap outside")
        TestRunner:assertEqual(visit(kind, { book = {} }, function(ui)
            ui:tap(kind == "domain" and "Global" or "For this book")
            ui:tap("Close")
        end), "nothing", kind .. ": the other tab, then Close")
    end
end)

TestRunner:test("a pick is this chat's from now on, for this book and for all of them", function()
    -- { button, for all books, its key, the key of a book's own value, the value picked }
    for _idx, c in ipairs({
        { "web", "enable_web_search", BookSettings.KEY_WEB_SEARCH, "On", true },
        { "text", "enable_book_tools", BookSettings.KEY_TOOLS, "Off", false },
        { "quick", "quick_answer_default", BookSettings.KEY_QUICK_ANSWER, "On", true },
        { "spoiler", "spoiler_free_chat", BookSettings.KEY_SPOILER_FREE, "Off", false },
    }) do
        local kind, field, key, label, value = c[1], c[2], c[3], c[4], c[5]
        local state = {}
        local on, handed = visit(kind, state, function(ui) ui:tap("○ " .. label) end)
        TestRunner:assertEqual(on, value, kind .. ": for all books")
        -- (a chat with no On or Off of its own for Text follows the setting, on its copy)
        TestRunner:assertEqual(line(handed), kind == "text" and "enable_book_tools=false" or "",
            kind .. ": and nothing beside it")
        TestRunner:assertEqual(state.features[field], value, kind .. ": it is saved")
        state = {}
        on = visit(kind, state, function(ui)
            ui:tap("For this book")
            ui:tap("○ " .. label)
        end)
        TestRunner:assertEqual(on, value, kind .. ": for this book")
        TestRunner:assertEqual(state.book[key], value, kind .. ": it is the book's")
        TestRunner:assertEqual(state.features[field], nil, kind .. ": and not everybody's")
    end
end)

TestRunner:test("the value that holds already, picked again, is still a pick", function()
    -- (the reader had tapped the chat's own button the other way)
    TestRunner:assertEqual(visit("text", { features = { enable_book_tools = true } },
        function(ui) ui:tap("● On") end), true)
    TestRunner:assertEqual(visit("web", { features = { enable_web_search = false } },
        function(ui) ui:tap("● Off") end), false)
end)

-- Text Search ships as On, and as shipped it stays off where it costs a request of its own
-- (BookToolRunner.defaultOn): the On that is marked already, tapped, is what turns it on there
TestRunner:test("Text's On as shipped, tapped, is stored as the reader's own", function()
    local state = {}
    local on, handed = visit("text", state, function(ui) ui:tap("● On") end)
    TestRunner:assertEqual(on, true, "this chat's from now on")
    TestRunner:assertEqual(line(handed), "enable_book_tools=true")
    TestRunner:assertEqual(state.features.enable_book_tools, true, "for all books")
    local _on, chosen = BookSettings.resolveBookTools(nil, state.features)
    TestRunner:assertEqual(chosen, true)
end)

TestRunner:test("a default for all books is not this chat's while its book has its own", function()
    local state = { features = { enable_web_search = true }, book = { [BookSettings.KEY_WEB_SEARCH] = true } }
    TestRunner:assertEqual(visit("web", state, function(ui)
        ui:tap("Global")
        ui:tap("○ Off")
    end), "nothing", "the book's own On holds here")
    TestRunner:assertEqual(state.features.enable_web_search, false, "the other books have the new one")
    state = { features = { enable_book_tools = true }, book = { [BookSettings.KEY_TOOLS] = true } }
    TestRunner:assertEqual(visit("text", state, function(ui)
        ui:tap("Global")
        ui:tap("○ Off")
    end), nil, "the same for Text: the chat's own On or Off is left alone")
    TestRunner:assertEqual(state.features.enable_book_tools, false)
    -- the book told to follow again: what it follows is this chat's
    TestRunner:assertEqual(visit("text", state, function(ui) ui:tap("○ Follow global (Off)") end), false)
    TestRunner:assertEqual(state.book[BookSettings.KEY_TOOLS], nil)
end)

-- Scope's default is a part of the text, not an On or Off (Send with Every Request, B1072)
TestRunner:test("Scope: a part picked is this chat's from now on, for this book and for all of them", function()
    local state = {}
    TestRunner:assertEqual(visit("scope", state, function(ui) ui:tap("○ Up to current position") end), "to_position")
    TestRunner:assertEqual(state.features.text_along, "to_position")
    state = {}
    TestRunner:assertEqual(visit("scope", state, function(ui)
        ui:tap("For this book")
        ui:tap("○ Full document")
    end), "full")
    TestRunner:assertEqual(state.book[BookSettings.KEY_TEXT_ALONG], "full")
    TestRunner:assertEqual(state.features.text_along, nil)
    -- the row that is marked already, tapped: the chat's own pick goes, the setting's comes
    TestRunner:assertEqual(visit("scope", { features = { text_along = "chapter" } },
        function(ui) ui:tap("● Current chapter") end), "chapter")
    -- for all books while this one has its own: not this chat's
    state = { features = { text_along = "full" }, book = { [BookSettings.KEY_TEXT_ALONG] = "chapter" } }
    TestRunner:assertEqual(visit("scope", state, function(ui)
        ui:tap("Global")
        ui:tap("○ Nothing")
    end), "nothing")
    TestRunner:assertEqual(state.features.text_along, "none")
    TestRunner:assertEqual(visit("scope", state, function(ui) ui:tap("○ Follow global (Nothing)") end), "none",
        "the book told to follow again")
end)

-- Beside a selected passage the same button is Ctx: how much of the text around it
TestRunner:test("Context: how much goes along, picked where the button is held; the part of the text is a row under it", function()
    local state = {}
    local on, handed = visit("context", state, function(ui)
        ui:tap("○ None")
        TestRunner:assertTrue(ui:has("● None"), "the window stays, and says so")
    end)
    TestRunner:assertEqual(on, "none", "this chat's from now on")
    TestRunner:assertEqual(line(handed), "")
    TestRunner:assertEqual(state.features.highlight_context_mode, "none")
    state = {}
    TestRunner:assertEqual(visit("context", state, function(ui)
        ui:tap("For this book")
        ui:tap("○ Paragraph(s)")
    end), "paragraph")
    TestRunner:assertEqual(state.book[BookSettings.KEY_HIGHLIGHT_CONTEXT], "paragraph")
    TestRunner:assertEqual(state.features.highlight_context_mode, nil)
    on, handed = visit("context", {}, function(ui)
        ui:tap("Send with Every Request: Nothing ▾")
        ui:tap("○ Current chapter")
    end)
    TestRunner:assertEqual(on, nil, "the button's own value is as it was")
    TestRunner:assertEqual(line(handed), "text_along=chapter")
end)

TestRunner:test("Context: spoiler protection is named where the pick is one it cuts off, and nowhere else", function()
    local function says(mode, limit, protected)
        local found
        visit("context", { features = { highlight_context_mode = mode, spoiler_context_limit = limit,
            spoiler_free_chat = protected } }, function(ui)
            found = ui:top().title:find("Spoiler protection is on", 1, true) ~= nil
        end)
        return found
    end
    TestRunner:assertEqual(says(nil), false, "a sentence, as shipped: it ends where the protection does")
    TestRunner:assertEqual(says("sentence", "selection"), true, "a sentence, and nothing after the selection may go")
    TestRunner:assertEqual(says("none", "selection"), false, "nothing goes along")
    TestRunner:assertEqual(says("paragraph"), true, "paragraphs: those after the selection stay out")
    TestRunner:assertEqual(says("characters"), true)
    TestRunner:assertEqual(says("paragraph", "off"), false, "the reader took the limit away")
    TestRunner:assertEqual(says("paragraph", nil, false), false, "no protection")
end)

TestRunner:test("a general chat has no book: the one default there is", function()
    TestRunner:assertEqual(visit("web", { no_book = true }, function(ui)
        TestRunner:assertEqual(ui:has("For this book"), false, "no tab of a book")
        ui:tap("○ On")
    end), true)
end)

TestRunner:test("web: a provider that searches as shipped has On as its default", function()
    -- (the switch untouched: Perplexity searches, the others do not)
    TestRunner:assertEqual(visit("web", { provider = "perplexity" }, function(ui) ui:tap("Close") end), "nothing")
    local state = { provider = "perplexity", book = { [BookSettings.KEY_WEB_SEARCH] = false } }
    TestRunner:assertEqual(visit("web", state, function(ui)
        ui:tap("○ Follow global (Off)")
    end), true, "a book that follows again")
end)

print("\n  [what stands beside a default]")

TestRunner:test("a depth, an effort, a size: handed to the chat, its button left alone", function()
    local on, handed = visit("web", {}, function(ui)
        ui:tap("Search Depth: Standard ▾")
        ui:tap("○ Thorough (most searches)")
    end)
    TestRunner:assertEqual(on, nil)
    TestRunner:assertEqual(line(handed), "web_search_effort=thorough")
    on, handed = visit("text", {}, function(ui)
        ui:tap("Search Depth: Standard ▾")
        ui:tap("○ Light (up to 4 lookups)")
    end)
    TestRunner:assertEqual(on, nil)
    TestRunner:assertEqual(line(handed), "tool_lookup_effort=quick")
    -- Off is a value of its own
    on, handed = visit("text", {}, function(ui)
        ui:tap("Read Short Texts Whole: Medium ▾")
        ui:tap("○ Off")
    end)
    TestRunner:assertEqual(on, nil)
    TestRunner:assertEqual(line(handed), "tool_whole_text=false")
    -- for the book alone: what holds for it is what the chat gets
    local state = { book = {} }
    on, handed = visit("text", state, function(ui)
        ui:tap("For this book")
        ui:tap("Search Depth: Follow global (Standard) ▾")
        ui:tap("○ Thorough (up to 16 lookups)")
    end)
    TestRunner:assertEqual(on, nil)
    TestRunner:assertEqual(line(handed), "tool_lookup_effort=thorough")
    TestRunner:assertEqual(state.features.tool_lookup_effort, nil, "for this book alone")
    TestRunner:assertEqual(visit("text", {}, function(ui)
        ui:tap("Search Depth: Standard ▾")
        ui:tap("● Standard (up to 8 lookups)")
    end), "nothing", "the same effort again")
end)

TestRunner:test("the settings behind All Settings…: whatever changed there", function()
    local state = {}
    local on, handed = visit("text", state, function(ui, doors)
        ui:tap("All Settings…")
        TestRunner:assertEqual(doors[1].id, "text_search_submenu")
        state.features.enable_book_tools = false
        state.features.tool_whole_text = "large"
        doors[1].on_close()
    end)
    TestRunner:assertEqual(on, false, "the switch")
    TestRunner:assertEqual(line(handed), "enable_book_tools=false tool_whole_text=large", "and a row under it")
    -- turned off and on again there: On as before, and the reader's own now, which a chat with
    -- nothing of its own reads on its copy of the settings
    on, handed = visit("text", {}, function(ui, doors)
        ui:tap("All Settings…")
        doors.state.features.enable_book_tools = true
        doors[1].on_close()
    end)
    TestRunner:assertEqual(on, nil, "the chat's own button stays as the reader left it")
    TestRunner:assertEqual(line(handed), "enable_book_tools=true")
    TestRunner:assertEqual(visit("web", {}, function(ui, doors)
        ui:tap("All Settings…")
        doors[1].on_close()
    end), "nothing", "a look there")
end)

TestRunner:test("Quick's preset: its rows are the chat's too, its button is not", function()
    -- (the editor of the preset itself: test_quick_preset.lua)
    local Dialogs, editor = package.loaded["koassistant.ui.dialogs"], nil
    package.loaded["koassistant.ui.dialogs"] = { showQuickPresetEditor = function(o) editor(o.on_close) end }
    local ok, err = pcall(function()
        local state = { features = { quick_preset_web_off = true } }
        editor = function(done)
            state.features.quick_preset_web_off = false
            state.features.quick_preset_tier = "fast"
            state.features.quick_answer_nothing = "x"
            done()
        end
        local on, handed = visit("quick", state, function(ui) ui:tap("What It Turns Off…") end)
        TestRunner:assertEqual(on, nil)
        TestRunner:assertEqual(line(handed), "quick_preset_tier=fast quick_preset_web_off=false")
        -- a row taken away: the chat's copy loses it as well
        state = { features = { quick_preset_model = "m" } }
        editor = function(done)
            state.features.quick_preset_model = nil
            done()
        end
        local kept = {}
        local change_on
        change_on, handed = visit("quick", state, function(ui) ui:tap("What It Turns Off…") end)
        TestRunner:assertEqual(change_on, nil)
        TestRunner:assertEqual(line(handed), "", "nothing written")
        -- (and what stood on the chat's copy goes)
        local ui = Recorder.install()
        local features = { quick_preset_model = "m" }
        editor = function(done) features.quick_preset_model = nil done() end
        local settings = { readSetting = function() return features end }
        local fine, why = pcall(function()
            BookSettings.showChatDefault("quick", {
                plugin = { settings = settings, action_service = { settings = settings } },
                on_close = function(change) kept.change = change end,
            })
            ui:tap("What It Turns Off…")
            ui:tap("Close")
        end)
        ui:restore()
        if not fine then error(why, 0) end
        local chat = { quick_preset_model = "m", other = 1 }
        kept.change.onto(chat)
        TestRunner:assertEqual(line(chat), "other=1", "and it is gone from the chat's copy")
    end)
    package.loaded["koassistant.ui.dialogs"] = Dialogs
    if not ok then error(err, 0) end
end)

print("\n  [the window]")

TestRunner:test("the button's name, what it is for, what a tap on it does, its default, its place", function()
    local function look(kind, state)
        local rows, title
        visit(kind, state or {}, function(ui) rows, title = window(ui) end)
        return rows, title
    end
    local rows, title = look("scope")
    TestRunner:assertEqual(title, "Scope\nWhat of the text goes along with every message.\nA tap on the button picks it for this chat.")
    TestRunner:assertEqual(rows, "For this book + [Global] / ● Nothing + ○ Current chapter / ○ Up to current position + ○ Full document"
        .. " / == / Move + Remove from Toolbar / All Settings… + Close")
    rows, title = look("context", { features = { spoiler_free_chat = false } })
    TestRunner:assertEqual(title, "Surrounding Context\nHow much text around the passage goes along.\nA tap on the button picks it for this chat.")
    TestRunner:assertEqual(rows, "For this book + [Global] / ○ None + ● Sentence / ○ Paragraph(s) + ○ Characters"
        .. " / Send with Every Request: Nothing ▾ / == / Move + Remove from Toolbar / All Settings… + Close")
    rows, title = look("web")
    TestRunner:assertEqual(title:match("[^\n]*$"), "A tap on the button changes this chat alone.")
    TestRunner:assertEqual(rows, "For this book + [Global] / ○ On + ● Off / Search Depth: Standard ▾ / == / Move + Remove from Toolbar"
        .. " / All Settings… + Close")
    -- a tap on Domain opens the picker of the same setting: nothing is said of this chat alone
    rows, title = look("domain")
    TestRunner:assertEqual(title, "Domain\nThe field of knowledge the AI answers from, such as history or medicine.")
    TestRunner:assertEqual(rows:find("^%[For this book%] %+ Global / Domain: Follow global %(None%) ▾ / Type: ") ~= nil, true, rows)
    -- a button that Quick has changed: why, in the place of what a tap does
    rows, title = look("web", { note = "Quick keeps it off.", fixed = true })
    TestRunner:assertEqual(title:match("[^\n]*$"), "Quick keeps it off.")
    -- in the Reply box a button is not taken off the toolbar
    TestRunner:assertEqual(rows:match("== / (.*)$"), "Move / All Settings… + Close")
end)

TestRunner:test("taken off the toolbar: the window behind it hears of it once, with nothing for this chat", function()
    local state = {}
    TestRunner:assertEqual(visit("web", state, function(ui)
        ui:tap("Remove from Toolbar")
        TestRunner:assertEqual(ui:top().text, "Removed from the toolbar")
    end), "nothing")
    TestRunner:assertEqual(state.features._dismissed_session_chips[1], "web_search")
    -- a pick and then that: the pick counts
    TestRunner:assertEqual(visit("web", {}, function(ui)
        ui:tap("○ On")
        ui:tap("Remove from Toolbar")
    end), true)
end)

-- A chat about words selected inside a window has the text of that window around them,
-- not the book's: the same button, the same window, another setting
TestRunner:test("Context in a chat about words of a window: how much of that window's text goes along", function()
    local WindowChat = require("koassistant.ui.window_chat")
    local function held(features, wc, act)
        local stored, told = {}, 0
        for k, v in pairs(features) do stored[k] = v end
        features._window_chat = wc
        local settings = {
            readSetting = function() return stored end,
            saveSetting = function(_self, _k, v) stored = v end,
            flush = function() end,
        }
        local ui = Recorder.install()
        local ok, err = pcall(function()
            WindowChat.pickDefault({ features = features }, {
                plugin = { settings = settings, action_service = { settings = settings } },
                refresh = function() told = told + 1 end,
            })
            act(ui)
            if ui:has("Close") then ui:tap("Close") end
        end)
        ui:restore()
        if not ok then error(err, 0) end
        return stored, told
    end
    local rows, title
    local wc = { mode = "auto" }
    local stored, told = held({}, wc, function(ui) rows, title = window(ui) end)
    TestRunner:assertEqual(title, "Surrounding Context\nHow much of a window's text goes along with the words you select in it."
        .. "\nA tap on the button picks it for this chat.")
    TestRunner:assertEqual(rows, "● Whole text when short, else the paragraph / ○ Whole text + ○ Paragraph / ○ Sentence + ○ Nothing"
        .. " / == / Move + Remove from Toolbar / All Settings… + Close")
    TestRunner:assertEqual(told, 0, "a look changes nothing")
    TestRunner:assertEqual(stored.window_selection_context, nil)
    -- a pick: the setting, and this chat's too, which had none of its own; the window stays
    stored, told = held({}, wc, function(ui)
        ui:tap("○ Nothing")
        TestRunner:assertTrue(ui:has("● Nothing"), "the window shows it")
    end)
    TestRunner:assertEqual(stored.window_selection_context, "none")
    TestRunner:assertEqual(wc.mode, "none")
    TestRunner:assertEqual(told, 1, "the window behind it is drawn again once it is closed")
    -- a chat with a pick of its own keeps it
    wc = { mode = "sentence", picked = true }
    stored = held({}, wc, function(ui) ui:tap("○ Whole text") end)
    TestRunner:assertEqual(stored.window_selection_context, "whole")
    TestRunner:assertEqual(wc.mode, "sentence")
    -- its place on the toolbar
    stored, told = held({}, wc, function(ui) ui:tap("Remove from Toolbar") end)
    TestRunner:assertEqual(stored._dismissed_session_chips and stored._dismissed_session_chips[1], "scope")
    TestRunner:assertEqual(told, 1)
end)

print("\n  [the Domain button]")

-- The button's own function in dialogs.lua, as it stands there, in a chat about the open
-- book or (`general`) about no book beside it: act(ui, press, chat) does what a reader
-- does. press(held, note) = the button; chat = what the function reads and assigns, its
-- configuration a copy of the plugin's shared one, as a chat about an X-Ray entry has it
local function inChat(general, act)
    local f = assert(io.open(PLUGIN_DIR .. "/koassistant/ui/dialogs.lua", "r"))
    local src = f:read("*a")
    f:close()
    local last = "\n    end\n"
    local from = src:find("    local function showDomainSelector(note, held)\n", 1, true)
    TestRunner:assertTrue(from ~= nil, "the button's function is where it was")
    src = src:sub(from, src:find(last, from, true) + #last) .. "return showDomainSelector"

    local DomainLoader = require("koassistant.prompts.domain_loader")
    local real_sorted, real_resolve = DomainLoader.getSortedDomains, SafeDocSettings.resolve
    DomainLoader.getSortedDomains = function()
        return { { id = "history", name = "History" }, { id = "philosophy", name = "Philosophy" } }
    end
    local stored, book = { selected_domain = "history" }, {}
    local settings = {
        readSetting = function(_self, k) if k == "features" then return stored end end,
        saveSetting = function(_self, k, v) if k == "features" then stored = v end end,
        flush = function() end,
    }
    local ds = {
        readSetting = function(_self, k) return book[k] end,
        readRaw = function(_self, k) return book[k] end,
        saveSetting = function(_self, k, v) book[k] = v end,
        delSetting = function(_self, k) book[k] = nil end,
        flush = function() end,
    }
    -- (no path: KOReader's open book)
    SafeDocSettings.resolve = function(path, ui) return (path == BOOK or path == nil and ui) and ds or nil end
    local chat = setmetatable({
        BookSettings = BookSettings, ui_instance = { document = { file = BOOK } },
        plugin = { settings = settings, action_service = { settings = settings }, updateConfigFromSettings = function() end },
        configuration = { features = { selected_domain = "history" } },
        doc_settings = not general and ds or nil, document_path = not general and BOOK or nil,
        getBookDomain = function(of) return of and of:readSetting(BookSettings.KEY_DOMAIN) end,
        session_spoiler_free = true, drawn = 0, stored = function() return stored end,
    }, { __index = _G })
    chat.refreshInputDialog = function() chat.drawn = chat.drawn + 1 end
    local chunk = assert((loadstring or load)(src, "the Domain button", "t", chat))
    if setfenv then setfenv(chunk, chat) end
    local showDomainSelector = chunk()
    local ui = Recorder.install()
    local ok, err = pcall(act, ui, function(held, note) showDomainSelector(note, held) end, chat)
    ui:restore()
    DomainLoader.getSortedDomains, SafeDocSettings.resolve = real_sorted, real_resolve
    if not ok then error(err, 0) end
end

TestRunner:test("a tap has the domains alone, for the book the chat is about; a chat about no book, those for all books", function()
    inChat(false, function(ui, press, chat)
        press()
        local rows, title = window(ui)
        TestRunner:assertEqual(title, "Domain")
        TestRunner:assertEqual(rows, "[For this book] + Global / ● Follow global (History) / ○ None / ○ History / ○ Philosophy / Close")
        ui:tap("○ Philosophy")
        TestRunner:assertEqual(chat.book_domain_id, "philosophy", "the button shows it, and the Send uses it")
        TestRunner:assertEqual(chat.drawn, 1, "the chat's window is there again")
        TestRunner:assertEqual(#ui.stack, 0)
        TestRunner:assertEqual(chat.stored().selected_domain, "history", "the one for all books stays")
        press(false, "Quick leaves it out.")
        TestRunner:assertEqual(ui:top().title, "Domain\nQuick leaves it out.", "what the asterisk on the button means")
    end)
    inChat(true, function(ui, press, chat)
        press()
        TestRunner:assertEqual(window(ui), "○ None / ● History / ○ Philosophy / Close", "the open book is not this chat's")
        ui:tap("○ Philosophy")
        TestRunner:assertEqual(chat.selected_domain, "philosophy")
        TestRunner:assertEqual(chat.book_domain_id, nil)
        press(true)
        TestRunner:assertEqual(window(ui):match("^(.-) / =="), "Domain: Philosophy ▾ / Type: Automatic ▾", "nor its long press's")
    end)
end)

-- Audit 2026-11-12: the button's close re-read the domain for all books from the chat's
-- own configuration. A chat about an X-Ray entry holds that as a copy, which a Global pick
-- (written to the settings and to the plugin's shared configuration) never reached. The
-- same for a Type picked there: the Spoiler button had kept what the window opened with,
-- so a question about a manual still went out as protected (B973).
TestRunner:test("a Global pick reaches a chat that runs on a copy of the configuration; a Type from the long press, the Spoiler button", function()
    inChat(false, function(ui, press, chat)
        press()
        ui:tap("Global")
        ui:tap("○ Philosophy")
        TestRunner:assertEqual(chat.stored().selected_domain, "philosophy", "the pick is in the settings")
        TestRunner:assertEqual(chat.configuration.features.selected_domain, "philosophy", "and on the chat's own copy")
        TestRunner:assertEqual(chat.selected_domain, "philosophy", "and it is the domain the button shows and the Send uses")
        TestRunner:assertEqual(chat.session_spoiler_free, true, "a domain says nothing about spoilers: the button stays as it is")
        press(true)
        ui:tap("Type: Automatic ▾")
        ui:tap("○ Manual")
        TestRunner:assertTrue(ui:has("Type: Manual ▾"), "back on the window it came from")
        TestRunner:assertEqual(chat.session_spoiler_free, true, "not before that window is closed")
        ui:tap("Close")
        TestRunner:assertEqual(chat.session_spoiler_free, nil, "nothing in a manual to spoil: the button starts anew")
        chat.session_spoiler_free = true  -- (tapped on by the reader in this chat)
        press(true)
        ui:tap("Type: Manual ▾")
        ui:tap("○ Paper")
        ui:tap("Close")
        TestRunner:assertEqual(chat.session_spoiler_free, true, "nothing changed about spoilers: what the reader tapped stays")
    end)
end)

print("\n  [both windows]")

TestRunner:test("the input window and the Reply box open these windows through it", function()
    local function source(file)
        local f = assert(io.open(PLUGIN_DIR .. "/" .. file, "r"))
        local src = f:read("*a")
        f:close()
        return src
    end
    local input, reply = source("koassistant/ui/dialogs.lua"), source("koassistant/ui/chatgptviewer.lua")
    for _idx, kind in ipairs({ "domain", "web", "text", "quick", "spoiler", "scope", "context" }) do
        TestRunner:assertTrue(input:find('showChatDefault("' .. kind .. '"', 1, true) ~= nil, "the input window: " .. kind)
    end
    for _idx, kind in ipairs({ "web", "text", "quick" }) do
        TestRunner:assertTrue(reply:find('defaultPicker("' .. kind .. '"', 1, true) ~= nil, "the Reply box: " .. kind)
    end
    for file, src in pairs({ dialogs = input, chatgptviewer = reply }) do
        for _idx, own in ipairs({ "showWebSearch(", "showToolsPosture(", "showQuickAnswerDefault(", "showSpoilerFree(",
                "showHighlightContext(" }) do
            TestRunner:assertEqual(src:find("BookSettings." .. own, 1, true), nil, file .. " opens no picker by itself: " .. own)
        end
    end
end)

package.loaded["ui/widget/menu"] = menu_before
for name in pairs(package.loaded) do
    if type(name) == "string" and name:find("^koassistant%.") and not loaded_before[name] then package.loaded[name] = nil end
end

print("")
print(string.rep("-", 50))
TestRunner:summary()
return TestRunner.failed == 0
