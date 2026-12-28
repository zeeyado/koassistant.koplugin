-- What Copy, Save to Note, Notebook and Export take, and the way to change it
-- (B689; the maintainer, 2026-11-17: "save to note, notebook, export etc should
-- also link to permanent settings on the long rpess?").
--
-- A long press on one of these buttons asks what to take this time. Under a
-- double line the list ends with what a tap takes from now on ("Always: Whole
-- chat"), which is the Settings row itself, and with the way to the settings
-- the button belongs to. Here: those lists run in every kind of window on the
-- real Settings rows and the real list popup (cut from main.lua), the choice
-- used by the window it was changed over, and the pieces that must agree with
-- the schema.
--
-- Run: lua tests/unit/test_button_choices.lua  (or lua tests/run_tests.lua --unit)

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

print("")
print(string.rep("=", 50))
print("  Copy, Save to Note, Notebook, Export: this time, and always")
print(string.rep("=", 50))

local function eq(a, b, msg) TestRunner:assertEqual(a, b, msg) end
local function ok(v, msg) TestRunner:assertTrue(v, msg) end

local function source(rel)
    local handle = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local text = handle:read("*a")
    handle:close()
    return text
end

-- What is stood in: the exporter (which content was asked for is what is
-- checked), the notebook's files, the reader, the clipboard
local SAVED = {}
local STAND_INS = { "koassistant.chat.export", "koassistant.chat.notebook", "apps/reader/readerui" }
for _idx, name in ipairs(STAND_INS) do SAVED[name] = package.loaded[name] or false end
local folders = {}
package.loaded["koassistant.chat.export"] = {
    fromHistory = function() return {} end,
    isSingleAnswer = function() return false end,
    format = function(_data, content, style) return style .. ":" .. content end,
    getDirectory = function(where) folders[#folders + 1] = where; return "/exports", nil, false end,
    getFilename = function() return "chat.md" end,
    saveToFile = function(text, path) folders.saved = text .. " > " .. path; return true end,
}
local notebook = { exists = false }
package.loaded["koassistant.chat.notebook"] = {
    getPath = function() return "/books/a.sdr/notebook.md" end,
    exists = function() return notebook.exists end,
    saveChat = function(_path, _history, _highlight, _ui, format) notebook.format = format; return true end,
    getStats = function() return nil end,
}
package.loaded["apps/reader/readerui"] = { instance = { highlight = {} } }

local Device = require("device")
local saved_input = Device.input
local clip
Device.input = { setClipboardText = function(text) clip = text end }

local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
local Schema = require("koassistant.ui.settings_schema")

-- AskGPT:showQuickSettingsPopup, main.lua's own lines
local listPopup
do
    local body = source("main.lua"):match("\nfunction AskGPT:showQuickSettingsPopup%(title, menu_items, close_on_select, on_close_callback, anchor%)\n(.-)\nend\n")
    assert(body, "showQuickSettingsPopup is in main.lua as this test cuts it")
    local text = "return function(self, title, menu_items, close_on_select, on_close_callback, anchor)\n" .. body .. "\nend"
    local env = setmetatable({ UIManager = require("ui/uimanager"), Screen = Device.screen,
        _ = require("koassistant.core.gettext") }, { __index = _G })
    local chunk
    if setfenv then
        chunk = setfenv(assert(loadstring(text)), env)
    else
        chunk = assert(load(text, "=showQuickSettingsPopup", "t", env))
    end
    listPopup = chunk()
end

-- The plugin as the windows and the Settings rows see it
local function pluginWith(features)
    local store = { features = features or {} }
    local p = { opened = {} }
    p.settings = {
        data = store,
        readSetting = function(_self, key) return store[key] end,
        saveSetting = function(_self, key, value) store[key] = value end,
        flush = function() end,
    }
    p.updateConfigFromSettings = function() end
    p.showQuickSettingsPopup = listPopup
    p.showFeaturePanel = function(_self, id) p.opened[#p.opened + 1] = "panel " .. id end
    p.onKOAssistantSettings = function(_self, id) p.opened[#p.opened + 1] = "screen " .. id end
    p.features = store.features
    return p
end

-- A window: `kind` as its answer's action makes it; `own` = its copy of the settings
local function window(kind, plugin, own, fields)
    local features = {}
    for k, v in pairs(own or {}) do features[k] = v end
    if kind == "dictionary" then features._dictionary_action = true end
    local v = {
        _plugin = plugin,
        translate_view = kind == "translate" or nil,
        configuration = { features = features, document_path = "/books/a.epub" },
        _message_history = { created_at = 1 },
        original_highlighted_text = "a passage",
        selection_data = { pos0 = "a", pos1 = "b", text = "a passage" },
        button_table = { getButtonById = function(_self, id)
            return { dimen = { x = 1, y = 1, w = 1, h = 1, id = id } }
        end },
    }
    for k, val in pairs(fields or {}) do v[k] = val end
    return setmetatable(v, { __index = ChatGPTViewer })
end

local TICK = "\u{2713} "
-- a list as a reader sees it, "==" for the double line
local function said(dialog)
    local out = {}
    for _idx, row in ipairs(dialog.buttons) do
        out[#out + 1] = #row == 0 and "==" or row[1].text
    end
    return table.concat(out, " | ")
end
local function rowStarting(dialog, head)
    for _idx, row in ipairs(dialog.buttons) do
        if row[1] and row[1].text:sub(1, #head) == head then return row[1].text end
    end
end
-- how many lists are open (a notice stands on the same stack)
local function open(rec)
    local n = 0
    for _idx, w in ipairs(rec.stack) do if w.buttons then n = n + 1 end end
    return n
end
local function withRecorder(fn)
    local rec = Recorder.install()
    clip, folders.saved = nil, nil
    local good, err = pcall(fn, rec)
    rec:restore()
    if not good then error(err, 0) end
end

local CONTENT = "Whole chat + metadata | Whole chat | %s | Everything (debug)"
local function contentRows(last, ticked)
    local rows = CONTENT:format(last)
    if not ticked then return rows end
    local out = {}
    for row in (rows .. " | "):gmatch("(.-) | ") do out[#out + 1] = (row == ticked and TICK or "") .. row end
    return table.concat(out, " | ")
end

TestRunner:test("Copy held: what to copy this time, then what a tap copies and the way to its settings", function()
    withRecorder(function(rec)
        local plugin = pluginWith()
        window("chat", plugin):copyChat(true)
        eq(said(rec:top()), contentRows("Last response only", "Whole chat + metadata")
            .. " | == | Always: Whole chat + metadata ▾ | Content Format… | Cancel", "the chat window")
        eq(rec:top().title, "Copy Content")
        eq(rec:top().anchor().id, "copy_chat", "it hangs from the button")
        eq(clip, nil, "nothing is copied by asking")
        rec:tap("Whole chat")
        eq(clip, "markdown:qa", "this time, as picked")
        eq(plugin.features.copy_content, nil, "and the setting stays as it was")
    end)
    withRecorder(function(rec)
        window("translate", pluginWith()):copyChat(true)
        eq(said(rec:top()), contentRows("Translation only", "Translation only")
            .. " | == | Always: Translation only ▾ | Translate Settings… | Cancel", "the translate window")
    end)
    withRecorder(function(rec)
        window("dictionary", pluginWith()):copyChat(true)
        eq(said(rec:top()), contentRows("Definition only (Recommended)", "Definition only (Recommended)")
            .. " | == | Always: Definition only (Recommended) ▾ | Dictionary Settings… | Cancel",
            "a dictionary action's answer: a choice has its setting's name in both places")
    end)
end)

TestRunner:test("another choice under Always is stored, the list shows again with it, and the open window's next tap takes it", function()
    withRecorder(function(rec)
        local plugin = pluginWith()
        -- (the window's own copy of the settings is from when it opened)
        local v = window("chat", plugin, { copy_content = "full" })
        v:copyChat()
        eq(clip, "markdown:full")
        v:copyChat(true)
        rec:tap(rowStarting(rec:top(), "Always:"))
        eq(open(rec), 1, "one list at a time")
        eq(rec:top().title, "Copy Content", "the Settings row's own list")
        eq(said(rec:top()), "Ask every time | " .. contentRows("Last response only", "Whole chat + metadata") .. " | Close")
        eq(rec:top().anchor().id, "copy_chat", "from the same button")
        rec:tap("Last response only")
        eq(plugin.features.copy_content, "response", "stored as Settings stores it")
        eq(open(rec), 1)
        eq(said(rec:top()), contentRows("Last response only", "Last response only")
            .. " | == | Always: Last response only ▾ | Content Format… | Cancel", "the first list again, as it is now")
        eq(clip, "markdown:full", "nothing was copied by it")
        rec:tap("Cancel")
        eq(open(rec), 0)
        v:copyChat()
        eq(clip, "markdown:response", "the next tap, in the same window")
    end)
    withRecorder(function(rec)
        -- the list left without a pick: the first list again, nothing changed
        local plugin = pluginWith()
        window("translate", plugin):copyChat(true)
        rec:tap(rowStarting(rec:top(), "Always:"))
        rec:tapOutside()
        ok(rowStarting(rec:top(), "Always: Translation only"), "back on the long press")
        eq(plugin.features.translate_copy_content, nil)
    end)
end)

TestRunner:test("Ask every time: a tap is the same list with no tick, and Always turns the asking off", function()
    withRecorder(function(rec)
        local plugin = pluginWith({ copy_content = "ask" })
        local v = window("chat", plugin)
        v:copyChat()
        eq(clip, nil)
        eq(said(rec:top()), contentRows("Last response only") .. " | == | Always: Ask every time ▾ | Content Format… | Cancel")
        rec:tap(rowStarting(rec:top(), "Always:"))
        rec:tap("Whole chat")
        ok(rec:has(TICK .. "Whole chat"), "the pick is what a tap takes now")
        rec:tap("Cancel")
        v:copyChat()
        eq(clip, "markdown:qa")
        eq(open(rec), 0, "no list")
        eq(rec:top().text, "Copied. Hold the button for more choices.", "the first times, a word on the long press")
        v:copyChat(true)
        rec:tap("Last response only")
        eq(rec:top().text, "Copied", "who picked from the list knows it")
    end)
end)

TestRunner:test("Follow global setting is the chat window's choice as it is now, and the format is Settings' too", function()
    withRecorder(function(rec)
        local plugin = pluginWith({ translate_copy_content = "global", copy_content = "qa", export_style = "text" })
        local v = window("translate", plugin, { translate_copy_content = "response", copy_content = "full" })
        v:copyChat()
        eq(clip, "text:qa")
        v:copyChat(true)
        ok(rec:has(TICK .. "Whole chat"), "the tick is on what a tap would take")
        ok(rec:has("Always: Follow global setting ▾"), "and the row says what is set")
    end)
end)

TestRunner:test("Save to Note held: the same two rows, from the note's own setting in each kind of window", function()
    local cases = {
        { "chat", "note_content", "Always: Whole chat ▾", "Content Format…", "screen content_format" },
        { "translate", "translate_note_content", "Always: Translation only ▾", "Translate Settings…", "panel translate_settings" },
        { "dictionary", "dictionary_note_content", "Always: Definition only (Recommended) ▾", "Dictionary Settings…", "panel dictionary_settings" },
    }
    for _idx, case in ipairs(cases) do
        withRecorder(function(rec)
            local plugin = pluginWith()
            local v = window(case[1], plugin)
            v:saveToNote(true)
            local rows = said(rec:top())
            ok(rows:find(" | Edit before saving… | == | " .. case[3] .. " | " .. case[4] .. " | Cancel", 1, true), rows)
            rec:tap(case[3])
            eq(rec:top().title, "Note Content")
            eq(rec:top().anchor().id, "save_to_note")
            rec:tap("Everything (debug)")
            eq(plugin.features[case[2]], "everything", "that kind's own setting")
            eq((v:_noteContent()), "everything", "which its next save takes")
            ok(rec:has(TICK .. "Everything (debug)"))
            rec:tap(case[4])
            eq(plugin.opened[1], case[5], "the way to the settings")
            eq(open(rec), 0, "the list is gone under them")
        end)
    end
end)

TestRunner:test("from the Minimal Popup's menu: what the note holds this time and what a tap saves, the way to the settings left to that menu", function()
    withRecorder(function(rec)
        local plugin = pluginWith({ translate_note_content = "qa" })
        local v = window("translate", plugin)
        local asked
        local mark = function(dialog) asked = dialog; return { x = 5, id = "mark" }, true end
        v:saveToNote(true, { popup = true, anchor = mark })
        eq(said(rec:top()), contentRows("Translation only", "Whole chat")
            .. " | Edit before saving… | == | Always: Whole chat ▾ | Cancel")
        local list = rec:top()
        eq((list.anchor()).id, "mark", "the list hangs from the popup's mark")
        eq(asked, list, "which places a list by its size")
        -- what a tap on the mark saves from now on, set where it is asked: the list says so at once
        rec:tap("Always: Whole chat ▾")
        rec:tap("Translation only")
        eq(plugin.features.translate_note_content, "response")
        ok(rec:has("Always: Translation only ▾"))
        eq((rec:top().anchor()).id, "mark", "the list again, at the same place")
    end)
end)

TestRunner:test("Export of a chat: a tap writes what is set, held it asks, from the settings as they are now", function()
    withRecorder(function(rec)
        local plugin = pluginWith({ export_save_directory = "custom", export_custom_path = "/mnt/x" })
        local v = window("chat", plugin, { export_content = "everything" })
        plugin.features.export_content = "global"
        v:showExportDialog()
        eq(folders.saved, "markdown:full > /exports/chat.md", "Follow Copy Content: the shipped copy content")
        eq(folders[#folders].export_save_directory, "custom", "into the folder set now")
        eq(folders[#folders].export_custom_path, "/mnt/x")
        v:showExportDialog(true)
        eq(said(rec:top()), contentRows("Last response only", "Whole chat + metadata")
            .. " | == | Always: Follow Copy Content ▾ | Content Format… | Cancel")
        eq(rec:top().title, "Export Content")
        eq(rec:top().anchor().id, "export_chat")
        rec:tap("Always: Follow Copy Content ▾")
        eq(rec:top().title, "Export Content", "the Settings row has the button's name")
        rec:tap("Last response only")
        eq(plugin.features.export_content, "response")
        rec:tap("Whole chat")
        eq(folders.saved, "markdown:qa > /exports/chat.md", "this time")
        v:showExportDialog()
        eq(folders.saved, "markdown:response > /exports/chat.md", "from now on")
    end)
    withRecorder(function(rec)
        -- one setting for every kind of window: its own names there too
        window("translate", pluginWith({ export_content = "response" })):showExportDialog(true)
        eq(said(rec:top()), contentRows("Last response only", "Last response only")
            .. " | == | Always: Last response only ▾ | Content Format… | Cancel")
    end)
end)

TestRunner:test("Notebook's menu ends with what Add Chat to Notebook adds and the notebook's settings", function()
    withRecorder(function(rec)
        local plugin = pluginWith()
        local v = window("chat", plugin, { notebook_content_format = "full_qa" })
        notebook.exists = true
        v:showNotebookPopup()
        eq(said(rec:top()), "Add Chat to Notebook | Add (choose format)... | View Notebook | Edit Notebook | == | "
            .. "Content Format: Full Q&A (recommended) ▾ | Notebook Settings…")
        rec:tap("Content Format: Full Q&A (recommended) ▾")
        eq(rec:top().title, "Content Format")
        eq(rec:top().anchor().id, "save_to_notebook")
        rec:tap("Response only")
        eq(plugin.features.notebook_content_format, "response")
        ok(rec:has("Content Format: Response only ▾"), "the menu again")
        rec:tap("Add Chat to Notebook")
        eq(notebook.format, "response", "what is added from now on")
        v:showNotebookPopup()
        rec:tap("Notebook Settings…")
        eq(plugin.opened[1], "screen notebooks")
        -- the format for one time hangs from the button too
        v:showNotebookPopup()
        rec:tap("Add (choose format)...")
        eq(rec:top().anchor().id, "save_to_notebook")
    end)
end)

TestRunner:test("a saved result's Export: a tap asks for the folder; held, that and the way to the settings", function()
    withRecorder(function(rec)
        local plugin = pluginWith()
        local ran = 0
        local v = window("result", plugin, nil, { simple_view = true, on_export = function() ran = ran + 1 end })
        v:exportResult()
        eq(ran, 1)
        v:exportResult(true)
        eq(said(rec:top()), "Choose a folder… | == | Saving & Exporting…")
        eq(rec:top().anchor().id, "export_cache")
        rec:tap("Choose a folder…")
        eq(ran, 2)
        v:exportResult(true)
        rec:tap("Saving & Exporting…")
        eq(plugin.opened[1], "screen saving_and_exporting")
        eq(ran, 2)
        -- a window that knows no plugin: a hold is the tap
        window("result", nil, nil, { simple_view = true, on_export = function() ran = ran + 1 end }):exportResult(true)
        eq(ran, 3)
    end)
end)

TestRunner:test("a window that knows no plugin has the choices for this time alone, from its own copy of the settings", function()
    withRecorder(function(rec)
        local v = window("chat", nil, { copy_content = "response" })
        v:copyChat()
        eq(clip, "markdown:response")
        v:copyChat(true)
        eq(said(rec:top()), contentRows("Last response only", "Last response only") .. " | Cancel")
    end)
end)

TestRunner:test("a list opened from a row of the gear's menu hangs from the gear", function()
    local gear = { x = 3, y = 3, w = 9, h = 9 }
    local v = window("dictionary", pluginWith(), nil, {
        button_table = { getButtonById = function() return nil end },
        _titlebar = { left_button = { image = { dimen = gear } } },
    })
    eq((v:_anchorToButton("export_chat")()), gear)
end)

-- ── the list popup itself ───────────────────────────────────────────────────
TestRunner:test("a long list of boxes to tick stands two to a row, a mark on each, and stays open", function()
    withRecorder(function(rec)
        local plugin = pluginWith()
        local ticked, closed = { [3] = true }, 0
        local function items(n)
            local out = {}
            for i = 1, n do
                out[i] = { text = "Action " .. i, checked_func = function() return ticked[i] == true end,
                    callback = function() ticked[i] = not ticked[i] end }
            end
            return out
        end
        plugin:showQuickSettingsPopup("Actions", items(13), false, function() closed = closed + 1 end)
        local rows = rec:top().buttons
        eq(#rows, 9, "seven rows of two, a double line, Close")
        eq(rows[1][1].text .. " | " .. rows[1][2].text, "○ Action 1 | ○ Action 2")
        eq(rows[2][1].text, "● Action 3")
        eq(#rows[7], 1, "the thirteenth alone")
        eq(#rows[8], 0, "the double line")
        eq(rows[9][1].text, "Close")
        rows[1][2].callback()
        eq(rec:top().buttons[1][2].text, "● Action 2", "a tap ticks it, and the list is still there")
        eq(closed, 0)
        rec:top().buttons[9][1].callback()
        eq(closed, 1)
        -- (a short one is one to a row, as before)
        plugin:showQuickSettingsPopup("Actions", items(12), false)
        eq(said(rec:top()):sub(1, 40), ("Action 1 | " .. TICK .. "Action 2 | " .. TICK .. "Action 3 | "):sub(1, 40))
        -- a row that is no box (Add Custom Language...) has a row to itself and no mark
        local long = items(14)
        table.insert(long, 1, { text = "Another one…", callback = function() end })
        plugin:showQuickSettingsPopup("Actions", long, false)
        eq(#rec:top().buttons[1], 1)
        eq(rec:top().buttons[1][1].text .. " | " .. rec:top().buttons[2][1].text, "Another one… | ○ Action 1")
        -- a list that scrolls stays where it was
        rec:top().getScrolledOffset = function() return { x = 0, y = 420 } end
        local at
        local new = package.loaded["ui/widget/buttondialog"].new
        package.loaded["ui/widget/buttondialog"].new = function(class, o)
            local w = new(class, o)
            w.setScrolledOffset = function(_self, offset) at = offset.y end
            return w
        end
        rec:top().buttons[5][1].callback()
        package.loaded["ui/widget/buttondialog"].new = new
        eq(at, 420, "ticked far down, the list is still there")
    end)
end)

-- ── what must agree with the schema ─────────────────────────────────────────
TestRunner:test("each standing choice is a Settings row under its own key, with the default the windows use", function()
    local src = source("koassistant/ui/chatgptviewer.lua")
    local seen = 0
    for _idx, name in ipairs({ "NOTE_KINDS", "COPY_KINDS" }) do
        local block = src:match("local " .. name .. " = (%b{})")
        ok(block, name .. " is where this test reads it")
        for setting, default in block:gmatch('setting = "([%w_]+)", default = "([%w_]+)"') do
            local row = Schema:getItemById(setting)
            ok(row, setting .. " is a row of the schema")
            eq(row.path, "features." .. setting)
            eq(row.default, default, setting)
            seen = seen + 1
        end
    end
    eq(seen, 6)
    for _idx, case in ipairs({ { "export_content", "global" }, { "notebook_content_format", "full_qa" },
            { "export_style", "markdown" }, { "export_save_directory", "exports_folder" } }) do
        local row = Schema:getItemById(case[1])
        eq(row.path, "features." .. case[1])
        eq(row.default, case[2], case[1])
        ok(src:find('_setting("' .. case[1] .. '") or "' .. case[2] .. '"', 1, true), case[1] .. " is read with that default")
    end
end)

TestRunner:test("a door is named as the screen it opens", function()
    local v = window("chat", pluginWith())
    for _idx, id in ipairs({ "content_format", "saving_and_exporting" }) do
        eq(v:settingsDoor(id).text, Schema:getItemById(id).text .. "…", id)
    end
    -- (a page named after a thing: its door says that it is about the settings)
    for _idx, id in ipairs({ "notebooks", "translate_settings", "dictionary_settings" }) do
        eq(v:settingsDoor(id).text, Schema:getItemById(id).text .. " Settings…", id)
    end
end)

TestRunner:test("one Copy, one reader: the buttons only ask for it, and no window reads a standing choice from its own copy", function()
    local src = source("koassistant/ui/chatgptviewer.lua")
    local _s, taps = src:gsub("self:copyChat%(%)", "")
    -- (the long press asks again after Always, copyChat's own line)
    local _h, holds = src:gsub("self:copyChat%(true%)", "")
    eq(taps, 3, "the chat window's, the dictionary windows', the translate window's")
    eq(holds, 4)
    for _idx, key in ipairs({ "copy_content", "note_content", "export_content", "notebook_content_format", "export_style",
            "export_save_directory", "export_custom_path" }) do
        ok(not src:find("features%.[%w_]*" .. key), key .. " is read through _setting")
    end
end)

-- put everything back
for _idx, name in ipairs(STAND_INS) do package.loaded[name] = SAVED[name] or nil end
Device.input = saved_input

TestRunner:summary()
return TestRunner.failed == 0
