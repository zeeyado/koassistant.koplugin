-- One name for the AI's search of the open text: "Text Search" (B950).
--
-- The reader met it under six names (AI Book Tools, Book tools, Tools, Smart
-- retrieval, Book search, Extract text for its opposite) and nowhere read what
-- it does. Held here: no text on a screen says an old name, the input window's
-- toolbar and the Reply box take their button and its explanations from one
-- place, the settings stand on one screen beside Web Search and begin with
-- what the search is, and the pickers lead to that screen.
--
-- The keys and the chip's id keep their first names (enable_book_tools, book_tools).
--
-- Run: lua tests/unit/test_text_search_words.lua  (or lua tests/run_tests.lua --unit)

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
print("  Unit Tests: Text Search, one name on every screen")
print(string.rep("=", 50))

local BookSettings = require("koassistant.books.book_settings")
local BookToolRunner = require("koassistant.tools.book_tool_runner")
local Constants = require("koassistant.core.constants")
local Schema = require("koassistant.ui.settings_schema")
-- What it is, the same sentence on both screens
local LINE = "The AI can search the text and read what it needs."

local function source(file)
    local f = assert(io.open(PLUGIN_DIR .. "/" .. file, "r"))
    local src = f:read("*a")
    f:close()
    return src
end

print("\n  [The words on the screens]")

-- Every text handed to _( ), with the line it stands on.
local function screenTexts(src)
    local texts, from = {}, 1
    -- (counted on from the text before: from the file's start each time took seconds)
    local line, counted = 1, 0
    while true do
        local s, e, quote = src:find('%f[%w_]_%(%s*(["%[])', from)
        if not s then break end
        local text
        if quote == '"' then
            local i = e + 1
            while true do
                local c = src:sub(i, i)
                if c == "\\" then i = i + 2
                elseif c == '"' or c == "" then break
                else i = i + 1 end
            end
            text, e = src:sub(e + 1, i - 1), i
        else
            local close = src:find("]]", e, true) or e
            text, e = src:sub(e + 2, close - 1), close
        end
        local _s, breaks = src:sub(counted + 1, s):gsub("\n", "")
        line, counted = line + breaks, s
        texts[#texts + 1] = { text = text, line = line }
        from = e + 1
    end
    return texts
end

local OLD = { "book tools?%f[%A]", "smart retrieval", "book search", "book lookups?", "^extract text",
    "%f[%a]tools on%f[%A]", "%f[%a]tools off%f[%A]", "%f[%a]tools n/a", "gather mode", "agentic" }

local function oldName(text)
    local lower = text:lower()
    for _idx, pattern in ipairs(OLD) do
        -- (Lua has no optional letter inside a word: "tools?" means s or nothing)
        if lower:find(pattern) then return pattern end
    end
end

TestRunner:test("no text on a screen calls the search by an old name", function()
    local list = assert(io.popen('cd "' .. PLUGIN_DIR .. '" && ls main.lua && find koassistant -name "*.lua" | LC_ALL=C sort'))
    local seen, bad = 0, {}
    for file in list:lines() do
        for _idx, one in ipairs(screenTexts(source(file))) do
            seen = seen + 1
            if oldName(one.text) then bad[#bad + 1] = file .. ":" .. one.line .. ": " .. one.text:sub(1, 80) end
        end
    end
    list:close()
    TestRunner:assertTrue(seen > 4000, "the texts were read: " .. seen)
    TestRunner:assertEqual(#bad, 0, table.concat(bad, "\n"))
end)

TestRunner:test("the guard sees an old name, in both quotings", function()
    local got = screenTexts('x(_("AI Book Tools"))\ny(_([[Smart retrieval (AI searches the book)]]))\nz(_("a \\"quoted\\" word"))')
    TestRunner:assertEqual(#got, 3)
    TestRunner:assertTrue(oldName(got[1].text) ~= nil and oldName(got[2].text) ~= nil)
    TestRunner:assertEqual(got[2].line, 2)
    TestRunner:assertEqual(got[3].text, 'a \\"quoted\\" word')
    TestRunner:assertEqual(oldName(got[3].text), nil)
    TestRunner:assertEqual(oldName("Tools OFF") ~= nil, true)
    TestRunner:assertEqual(oldName("Opened from KOReader's Tools menu"), nil, "KOReader's own menu keeps its name")
end)

print("\n  [The button, in the input window and in the Reply box]")

TestRunner:test("its words: the first word of the name, or the magnifier with icons on", function()
    TestRunner:assertEqual(BookToolRunner.buttonLabel(true, false), "Text ON")
    TestRunner:assertEqual(BookToolRunner.buttonLabel(false, false), "Text OFF")
    TestRunner:assertEqual(BookToolRunner.buttonLabel(nil, false), "Text N/A")
    local sign = Constants.SESSION_CHIP_SIGNS.book_tools
    TestRunner:assertEqual(BookToolRunner.buttonLabel(true, true), sign .. " ON")
    TestRunner:assertEqual(BookToolRunner.buttonLabel(false, true), sign .. " OFF")
    TestRunner:assertEqual(BookToolRunner.buttonLabel(nil, true), sign .. " N/A")
end)

TestRunner:test("what a tap says while it reads N/A: the cause, one sentence for each", function()
    local why = BookToolRunner.unavailableText
    TestRunner:assertEqual(why("xray"), "Text Search isn't available in X-Ray chats.")
    TestRunner:assertTrue(why("scope"):find("Take it off there", 1, true) ~= nil, "what to do about it")
    TestRunner:assertTrue(why("scope"):find("Ctx beside a passage", 1, true) ~= nil, "where it was picked")
    -- book text on Never is a book's or everybody's: both doors are named
    local never = why("consent", "groq")
    TestRunner:assertTrue(never:find("set to Never", 1, true) ~= nil, never)
    TestRunner:assertTrue(never:find("Book Settings → Privacy & Data", 1, true) ~= nil, never)
    TestRunner:assertTrue(never:find("Settings → Privacy & Data", 1, true) ~= nil, never)
    TestRunner:assertEqual(never:find("Allow Text Extraction", 1, true), nil, "no setting has that name any more")
    TestRunner:assertTrue(why("provider", "perplexity"):find("isn't available for perplexity", 1, true) ~= nil)
    TestRunner:assertTrue(why("provider", nil):find("isn't available for this provider", 1, true) ~= nil)
end)

TestRunner:test("both windows take the button from that one place", function()
    for _idx, file in ipairs({ "koassistant/ui/dialogs.lua", "koassistant/ui/chatgptviewer.lua" }) do
        local src = source(file)
        TestRunner:assertTrue(src:find("BookToolRunner.buttonLabel(", 1, true) ~= nil, file .. ": the words")
        for _j, reason in ipairs({ '"xray"', "reason, " }) do
            TestRunner:assertTrue(src:find("BookToolRunner.unavailableText(" .. reason, 1, true) ~= nil, file .. ": " .. reason)
        end
        for _j, own in ipairs({ '_("Text ON")', '_("Text OFF")', '_("Text N/A")' }) do
            TestRunner:assertEqual(src:find(own, 1, true), nil, file .. " has no copy of its own: " .. own)
        end
    end
end)

print("\n  [The settings]")

local function screenOf(id)
    for _idx, item in ipairs(Schema.items) do
        for i, child in ipairs(item.items or {}) do
            if child.id == id then return child, item, i end
        end
    end
end

TestRunner:test("one screen, right after Web Search, that begins with what the search is", function()
    local screen, parent, place = screenOf("text_search_submenu")
    TestRunner:assertTrue(screen ~= nil, "the screen")
    TestRunner:assertEqual(screen.text, "Text Search")
    TestRunner:assertEqual(parent.items[place - 1].id, "web_search_submenu", "beside its sibling")
    TestRunner:assertEqual(screen.items[1].type, "info")
    TestRunner:assertEqual(screen.items[1].text, LINE)
    local ids = {}
    for i = 2, #screen.items do ids[#ids + 1] = screen.items[i].id end
    TestRunner:assertEqual(table.concat(ids, " "),
        "enable_book_tools action_sources text_along tool_lookup_effort tool_whole_text show_book_tools_indicator tool_workflow_diagnostics")
    -- none of them is left outside of it
    for _idx, item in ipairs(parent.items) do
        for _j, id in ipairs(ids) do TestRunner:assertTrue(item.id ~= id, id .. " stands on its own") end
    end
end)

-- What a chat does with the search off is not the search's to say: the text can go along by the
-- Scope chip, by something attached, or with an action that is sent it ("It answers without the
-- text" was wrong). The two actions that can search ask the reader themselves: the text says so
TestRunner:test("the switch says what it is, what goes out, where it works, what it needs, and nothing of Off", function()
    local switch = Schema:getItemById("enable_book_tools")
    TestRunner:assertEqual(switch.path, "features.enable_book_tools", "the stored key is the old one")
    TestRunner:assertEqual(switch.default, true, "on as shipped (B1073)")
    TestRunner:assertEqual(switch.help_text:sub(1, #LINE), LINE, "it begins with the one sentence")
    for _idx, words in ipairs({ "Only those parts are sent",
        "In a chat about the open book, the AI decides at every message whether it needs the text",
        "The first time it does, you are asked (unless you allowed it)",
        "Explain in Context and Analyze in Context ask you when they start, whether this is on or off",
        "The Text button changes one chat, Book Settings one book",
        "a model that can use tools",
        "With some models and servers it stays off until you tap the Text button (a long press on it says why)",
        "it reads up to your place" }) do
        TestRunner:assertTrue(switch.help_text:find(words, 1, true) ~= nil, words)
    end
    TestRunner:assertEqual(switch.help_text:find("Off:", 1, true), nil)
    TestRunner:assertEqual(switch.help_text:find("without the text", 1, true), nil)
    TestRunner:assertTrue(#switch.help_text <= 700, "short enough to be read: " .. #switch.help_text)
end)

print("\n  [The pickers]")

local function openPicker(show, opts)
    local ui = Recorder.install()
    local opened = {}
    local features = { tool_lookup_effort = "standard" }
    opts.plugin = {
        settings = {
            readSetting = function() return features end, saveSetting = function() end, flush = function() end,
        },
        updateConfigFromSettings = function() end,
        onKOAssistantSettings = function(_self, id, on_close) opened[#opened + 1] = { id = id, on_close = on_close } end,
    }
    local ok, err = pcall(show, opts)
    return ui, opened, ok, err
end

TestRunner:test("Text Search's picker says what it is in one sentence, and its last row opens the settings", function()
    local closed = 0
    local ui, opened, ok, err = openPicker(BookSettings.showToolsPosture, { on_close = function() closed = closed + 1 end })
    local ran, why = pcall(function()
        TestRunner:assertTrue(ok, tostring(err))
        local dialog = ui.stack[#ui.stack]
        TestRunner:assertEqual(dialog.title, "Text Search\n" .. LINE)
        ui:tap("All Settings…")
        TestRunner:assertEqual(#ui.stack, 0, "the picker is gone")
        TestRunner:assertEqual(#opened, 1)
        TestRunner:assertEqual(opened[1].id, "text_search_submenu")
        TestRunner:assertEqual(closed, 0, "what stands under it is told once the settings close")
        opened[1].on_close()
        TestRunner:assertEqual(closed, 1)
    end)
    ui:restore()
    if not ran then error(why, 0) end
end)

TestRunner:test("Web Search's picker has the same door", function()
    local ui, opened, ok, err = openPicker(BookSettings.showWebSearch, {})
    local ran, why = pcall(function()
        TestRunner:assertTrue(ok, tostring(err))
        ui:tap("All Settings…")
        TestRunner:assertEqual(opened[1] and opened[1].id, "web_search_submenu")
    end)
    ui:restore()
    if not ran then error(why, 0) end
end)

TestRunner:test("the screens those doors name are screens the Settings window can open, as deep as one lies", function()
    for _idx, id in ipairs({ "text_search_submenu", "web_search_submenu" }) do
        local screen = screenOf(id)
        TestRunner:assertTrue(screen ~= nil and screen.type == "submenu", id)
    end
    -- main.lua's own way to a screen (the rows it taps, the outermost first), run on the menu
    local opener = assert(source("main.lua"):match("function AskGPT:onKOAssistantSettings%(open_id, on_close%).-\nend\n"))
    local steps = assert(opener:match("  local function wayTo%(screen%)\n.-\n  end\n"), "the way to a screen")
    local function wayTo(id)
        return assert((loadstring or load)("local open_id, SettingsSchema = ...\n" .. steps .. "return wayTo(SettingsSchema)"))(id, Schema)
    end
    local deepest, seen = 0, 0
    local function walk(page, way)
        for _idx, item in ipairs(page.items) do
            if item.items then
                way[#way + 1] = item
                if item.id then
                    local found = wayTo(item.id)
                    TestRunner:assertEqual(found and #found, #way, item.id)
                    for i, row in ipairs(way) do TestRunner:assertTrue(found[i] == row, item.id .. ", step " .. i) end
                    seen, deepest = seen + 1, math.max(deepest, #way)
                end
                walk(item, way)
                way[#way] = nil
            end
        end
    end
    walk(Schema, {})
    TestRunner:assertTrue(seen >= 25 and deepest >= 2, seen .. " screens, " .. deepest .. " deep")
    TestRunner:assertTrue(wayTo("no_such_screen") == nil and wayTo(nil) == nil, "anything else opens the first page")
    TestRunner:assertTrue(opener:find("open_item = way[step] and SettingsManager:createMenuItem(self, way[step], SettingsSchema)", 1, true) ~= nil,
        "every row of the way is tapped")
    TestRunner:assertTrue(opener:find('UIManager:close(menu_container)\n    if type(on_close) == "function" then on_close() end', 1, true) ~= nil,
        "the caller is told after the window is gone")
end)

print("")
print(string.rep("-", 50))
TestRunner:summary()
return TestRunner.failed == 0
