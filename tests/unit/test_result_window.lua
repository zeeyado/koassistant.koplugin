-- A saved result's window (B744, B927, B689): a summary, a recap, a pinned
-- answer, an AI Wiki entry, the X-Ray's Full View, a notebook, Reasoning and
-- Sources.
--
-- It had two rows of buttons, a line above its heading saying that reasoning
-- or a web search was used, and each kind had its own set of faults: one kind
-- was not built again on a turned screen, another took the shipped text size
-- whatever the reader set, a third offered Open Doc for a book that was
-- already open. It has one row now, the reader's own (the list "result" of
-- koassistant/ui/window_buttons.lua), nothing above its heading, and every
-- kind is built, built again and described the same way.
--
-- Run: lua tests/unit/test_result_window.lua  (or lua tests/run_tests.lua --unit)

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
local WindowButtons = require("koassistant.ui.window_buttons")
local ChatGPTViewer = require("koassistant.ui.chatgptviewer")

print("")
print(string.rep("=", 50))
print("  A saved result's window: one row, nothing above the heading")
print(string.rep("=", 50))

local function source(rel)
    local handle = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local text = handle:read("*a")
    handle:close()
    return text
end
local viewer_src = source("koassistant/ui/chatgptviewer.lua")
local main_src = source("main.lua")

-- The object a function of the window itself holds under a name (one Lua
-- process runs the whole suite: another file's stand-in may be the one in
-- the module cache by now)
local function held(fn, wanted)
    for i = 1, 60 do
        local name, value = debug.getupvalue(fn, i)
        if not name then return nil end
        if name == wanted then return value end
    end
end

local RESULT = WindowButtons.LISTS.result
local function has(ids)
    local out = {}
    for _idx, id in ipairs(ids) do out[id] = true end
    return out
end
local function row(window_has, features, fits)
    local rows = WindowButtons.layout(WindowButtons.picked("result", features or {}), has(window_has),
        WindowButtons.rowCount(features), fits or function() return true end)
    local lines = {}
    for i, ids in ipairs(rows) do lines[i] = table.concat(ids, " ") end
    return table.concat(lines, " | ")
end

print("")
print("  [The list and each kind's row]")

TestRunner:test("the list: every button once with its words, the shipped rows are of the list", function()
    local ids = WindowButtons.listIds("result")
    local seen = {}
    for _idx, id in ipairs(ids) do
        TestRunner:assertTrue(not seen[id], "twice in the list: " .. id)
        seen[id] = true
        local name, what = WindowButtons.words(id)
        TestRunner:assertTrue(type(name) == "string" and name ~= "" and name ~= id, "no name for " .. id)
        TestRunner:assertEqual(type(what), "string", id)
    end
    TestRunner:assertEqual(#ids, 16)
    for _idx, which in ipairs({ "shipped", "shipped_two" }) do
        local had = {}
        for _j, id in ipairs(RESULT[which]) do
            TestRunner:assertTrue(seen[id], which .. " names a button the list lacks: " .. id)
            TestRunner:assertTrue(not had[id], which .. " names a button twice: " .. id)
            had[id] = true
        end
        TestRunner:assertTrue(had.more and RESULT[which][#RESULT[which]] == "close", which .. " has More…, and Close at its end")
    end
    TestRunner:assertEqual(WindowButtons.listName("result"), "Artifact Window Buttons")
    TestRunner:assertEqual(RESULT.key, "result_window_buttons")
    TestRunner:assertEqual(table.concat(WindowButtons.picked("result", {}), " "),
        "launch_chat copy_cache regenerate_cache edit_notebook open_reader top bottom more close")
    TestRunner:assertEqual(table.concat(WindowButtons.picked("result", { result_window_buttons = { "copy_cache" } }), " "),
        "copy_cache more", "More… cannot be taken off")
    TestRunner:assertEqual(table.concat(WindowButtons.picked("chat", { result_window_buttons = { "copy_cache" } }), " "),
        table.concat(WindowButtons.LISTS.chat.shipped, " "), "a list of its own: the chat window's is untouched")
end)

TestRunner:test("each kind shows the buttons it has: one shipped list, five different rows", function()
    local view = { "toggle_markdown", "top", "bottom", "close" }
    local function kind(ids)
        local out = {}
        for _idx, id in ipairs(ids) do out[#out + 1] = id end
        for _idx, id in ipairs(view) do out[#out + 1] = id end
        return out
    end
    -- an action's result: a summary, a recap
    TestRunner:assertEqual(row(kind({ "copy_cache", "artifacts", "export_cache", "launch_chat", "info_cache",
        "regenerate_cache", "delete_cache" })), "launch_chat copy_cache regenerate_cache top bottom more close")
    -- a pinned answer has nothing to make again
    TestRunner:assertEqual(row(kind({ "copy_cache", "export_cache", "launch_chat", "info_cache", "delete_cache" })),
        "launch_chat copy_cache top bottom more close")
    -- a notebook: Edit and Open in Reader where a result has Regenerate
    TestRunner:assertEqual(row(kind({ "copy_cache", "export_cache", "launch_chat", "open_reader", "edit_notebook" })),
        "launch_chat copy_cache edit_notebook open_reader top bottom export_cache close",
        "the one button left stands where More… would")
    -- Reasoning, Sources, a notebook whose book is gone
    TestRunner:assertEqual(row(kind({ "copy_cache", "export_cache" })), "copy_cache top bottom export_cache close")
    TestRunner:assertEqual(row(kind({ "copy_cache" })), "copy_cache top bottom close", "nothing is left for a More…")
    -- two rows, never arranged: most of what the two rows held, six and six at most
    TestRunner:assertEqual(row(kind({ "copy_cache", "artifacts", "export_cache", "launch_chat", "info_cache",
        "regenerate_cache", "delete_cache" }), { window_button_rows = 2 }),
        "launch_chat copy_cache regenerate_cache export_cache artifacts | toggle_markdown info_cache delete_cache more close")
    -- the reader's own order, with a button from under More… on the row
    TestRunner:assertEqual(row(kind({ "copy_cache", "export_cache", "launch_chat", "info_cache", "delete_cache" }),
        { result_window_buttons = { "close", "info_cache", "export_cache", "more" } }), "close info_cache export_cache more")
end)

TestRunner:test("the window hands its buttons to the engine: each with an id of the list, every id among them", function()
    TestRunner:assertTrue(viewer_src:find('require("koassistant.ui.window_buttons").rows(self, "result", defs)', 1, true) ~= nil,
        "a saved result's rows come from the engine")
    local from = assert(viewer_src:find("\n  local simple_view_row1 = {\n", 1, true), "the result's buttons are where the test reads them")
    local to = assert(viewer_src:find("\n  local buttons = self.buttons_table or {}\n", from, true))
    local block = viewer_src:sub(from, to)
    local listed, built = has(WindowButtons.listIds("result")), {}
    for id in block:gmatch('\n%s+id = "([%w_]+)",') do
        TestRunner:assertTrue(listed[id], "a button the list does not know: " .. id)
        built[id] = true
    end
    for id in pairs(listed) do
        if id ~= WindowButtons.MORE then
            TestRunner:assertTrue(built[id], "the window has no button with the id " .. id)
        end
    end
    -- every button of the block has an id: one without would be on no row and in no menu
    local _a, inserted = block:gsub("\n%s+table%.insert%(simple_view_row[12], {\n", "")
    local _b, ids = block:gsub('\n%s+id = "[%w_]+",', "")
    -- (Copy is the table's own first entry; the box that starts a chat has a Cancel with an id of its own)
    TestRunner:assertEqual(ids, inserted + 2, "one id per button")
end)

TestRunner:test("in a menu the Info button reads About this result…, the view switch says what is shown", function()
    TestRunner:assertEqual(WindowButtons.menuText({ id = "info_cache", text = "Info" }, {}), "About this result…")
    TestRunner:assertEqual(WindowButtons.menuText({ id = "toggle_markdown", text = "MD ON" }, { render_markdown = true }),
        "View: Markdown")
    TestRunner:assertEqual(WindowButtons.menuText({ id = "delete_cache", text = "Delete" }, {}), "Delete")
    TestRunner:assertEqual(WindowButtons.menuText({ id = "regenerate_cache", text = "Update to 45%" }, {}), "Update to 45%",
        "the button's own words, as the caller worded them")
end)

TestRunner:test("Show Reasoning says that it may hold spoilers where the thinking stayed off the screen (B903)", function()
    local ui = { document = { file = "/tmp/x.epub" }, doc_settings = { readSetting = function() return nil end } }
    local function row(features) return WindowButtons.menuText({ id = "show_reasoning" }, { configuration = { features = features }, _ui = ui }) end
    TestRunner:assertEqual(row({ is_book_context = true }), "Show Reasoning (may contain spoilers)", "a chat about a protected book")
    TestRunner:assertEqual(row({ is_book_context = true, _spoiler_free_active = false }), "Show Reasoning", "protection off for the chat")
    TestRunner:assertEqual(row({ is_general_context = true }), "Show Reasoning", "a general chat")
    -- the gear of a window that has no More… reads the same words
    TestRunner:assertTrue(viewer_src:find('menuText({ id = "show_reasoning" }, self)', 1, true) ~= nil, "the gear's row")
end)

TestRunner:test("the reasoning window: the text as the streaming window draws it, a heading over each only where there are several", function()
    local function open(entries)
        local got
        ChatGPTViewer.showReasoningViewer({
            original_history = { getReasoningEntries = function() return entries end },
            showToolTextViewer = function(_self, title, text, base, mode) got = { title = title, text = text, base = base, mode = mode } end,
        })
        return got
    end
    local one = open({ { msg_num = 1, has_content = true, reasoning = "It *is*.\nSo." } })
    TestRunner:assertEqual(one.text, "It *is*.\nSo.\n\n", "one: the reasoning alone")
    TestRunner:assertEqual(one.title, "AI Reasoning")
    TestRunner:assertEqual(one.mode, "thinking", "in the look of thinking")
    local two = open({ { msg_num = 1, has_content = true, reasoning = "First." }, { msg_num = 3, has_content = true, reasoning = "Third." } })
    TestRunner:assertEqual(two.text, "## Response #1\n\nFirst.\n\n## Response #3\n\nThird.\n\n")
    TestRunner:assertTrue(open({ { msg_num = 1, requested_only = true, effort = "high" } }).title == "Reasoning Status",
        "a provider that keeps it to itself")
end)

print("")
print("  [Every kind is built the same way]")

TestRunner:test("a window handed no configuration takes a copy of the reader's settings", function()
    local stored = { markdown_font_size = 28, render_markdown = false }
    local plugin = { settings = { readSetting = function(_s, key) return key == "features" and stored or nil end } }
    local config = ChatGPTViewer.settingsConfiguration(plugin)
    TestRunner:assertEqual(config.features.markdown_font_size, 28, "the reader's text size")
    TestRunner:assertEqual(config.features.render_markdown, false, "and their view")
    TestRunner:assertTrue(config.features ~= stored, "a copy: the window writes its own view into it")
    config.features.render_markdown = true
    TestRunner:assertEqual(stored.render_markdown, false)
    TestRunner:assertEqual(ChatGPTViewer.settingsConfiguration(nil), nil)
    TestRunner:assertEqual(ChatGPTViewer.settingsConfiguration({}), nil)
    TestRunner:assertEqual(ChatGPTViewer.settingsConfiguration({ settings = { readSetting = function() return nil end } }), nil)
    -- read where a window starts, before its own book is put on the configuration
    local init = assert(viewer_src:match("\nfunction ChatGPTViewer:init%(%)\n(.-)\n  self%.align = \"center\"\n"))
    local taken = init:find("self.configuration = ChatGPTViewer.settingsConfiguration(self._plugin)", 1, true)
    local own = init:find("self.configuration = ChatGPTViewer.ownBookConfiguration(", 1, true)
    TestRunner:assertTrue(taken ~= nil and own ~= nil and taken < own)
    TestRunner:assertTrue(init:find("if self.configuration == nil then", 1, true) ~= nil, "only a window handed none")
end)

TestRunner:test("Open Doc: ONE rule, the result's own book when it is a file and no book is being read", function()
    local LFS, READER = "libs/libkoreader-lfs", "apps/reader/readerui"
    local saved_lfs, saved_reader = package.loaded[LFS], package.loaded[READER]
    local files = { ["/books/one.epub"] = "file", ["/books"] = "directory" }
    package.loaded[LFS] = { attributes = function(path, what) return what == "mode" and files[path] or nil end }
    local reader = {}
    package.loaded[READER] = reader
    local ok, err = pcall(function()
        TestRunner:assertEqual(ChatGPTViewer.bookToOpen("/books/one.epub", false), "/books/one.epub")
        TestRunner:assertEqual(ChatGPTViewer.bookToOpen("/books/one.epub", nil), "/books/one.epub")
        TestRunner:assertEqual(ChatGPTViewer.bookToOpen("/books/one.epub", true), nil, "the caller says a book is open")
        TestRunner:assertEqual(ChatGPTViewer.bookToOpen("/books/gone.epub", false), nil, "no such file on this device")
        TestRunner:assertEqual(ChatGPTViewer.bookToOpen("/books", false), nil, "a folder")
        TestRunner:assertEqual(ChatGPTViewer.bookToOpen("__GENERAL_CHATS__", false), nil,
            "a pin of a general chat: its place is a key, no book")
        TestRunner:assertEqual(ChatGPTViewer.bookToOpen(nil, false), nil)
        TestRunner:assertEqual(ChatGPTViewer.bookToOpen("", false), nil)
        -- a book is being read, whatever the caller knew: KOReader's reader holds one book
        reader.instance = {}
        TestRunner:assertEqual(ChatGPTViewer.bookToOpen("/books/one.epub", false), nil, "another book is being read")
        reader.instance = nil
        TestRunner:assertEqual(ChatGPTViewer.bookToOpen("/books/one.epub", false), "/books/one.epub")
    end)
    package.loaded[LFS], package.loaded[READER] = saved_lfs, saved_reader
    if not ok then error(err, 0) end
    -- one button for every kind: the window asks the rule once
    local _a, asks = viewer_src:gsub("ChatGPTViewer%.bookToOpen%(self%._artifact_file, self%._book_open%)", "")
    TestRunner:assertEqual(asks, 1)
    local _b, buttons = viewer_src:gsub('id = "open_book",', "")
    TestRunner:assertEqual(buttons, 1, "one Open Doc button in the window's code")
end)

TestRunner:test("built again from what it was made with: every kind, at its place and in its view", function()
    local UIManager = assert(held(ChatGPTViewer.rebuilderOf, "UIManager"), "the window's own UIManager")
    local saved_show, saved_new = rawget(UIManager, "show"), rawget(ChatGPTViewer, "new")
    local shown, built = {}, {}
    UIManager.show = function(_um, w) shown[#shown + 1] = w end
    ChatGPTViewer.new = function(_cls, o)
        built[#built + 1] = o
        return o
    end
    local ok, err = pcall(function()
        local on_delete = function() end
        -- a window at the start of its init: what its caller handed it, and KOReader's own fields
        local first = { title = "Recap", text = "The story so far.", simple_view = true, on_delete = on_delete,
            _artifact_key = "recap", key_events = {}, ges_events = {}, touch_zone_dg = {}, _zones = {},
            _ordered_touch_zones = {} }
        local again = ChatGPTViewer.rebuilderOf(first)
        -- what the window adds to itself afterwards is not carried
        first.button_table, first.width, first.render_markdown = {}, 900, true
        again({ place = { ratio = 0.5, words = "so far" }, render_markdown = false })
        TestRunner:assertEqual(#built, 1)
        TestRunner:assertTrue(shown[1] == built[1], "the new window is shown")
        local w = built[1]
        TestRunner:assertTrue(w ~= first, "a window of its own")
        TestRunner:assertEqual(w.title, "Recap")
        TestRunner:assertEqual(w.text, "The story so far.")
        TestRunner:assertEqual(w.simple_view, true)
        TestRunner:assertTrue(w.on_delete == on_delete, "the caller's functions go with it")
        TestRunner:assertEqual(w._artifact_key, "recap")
        TestRunner:assertEqual(w.button_table, nil, "nothing the first window built")
        TestRunner:assertEqual(w.width, nil, "its size is worked out again: the screen changed")
        for _idx, field in ipairs({ "key_events", "ges_events", "touch_zone_dg", "_zones", "_ordered_touch_zones" }) do
            TestRunner:assertEqual(w[field], nil, "KOReader's own " .. field .. " is the new window's to make")
        end
        TestRunner:assertEqual(w._initial_place.words, "so far", "where the reader was")
        TestRunner:assertEqual(w.render_markdown_override, false, "the view they had switched to")
        TestRunner:assertEqual(w._recreate_func, nil, "the new window makes its own way back")
        -- a second rebuild starts from the same fields, not from the last window
        again({})
        TestRunner:assertEqual(built[2]._initial_place, nil, "no place: the top")
        TestRunner:assertEqual(built[2].render_markdown_override, nil)
        TestRunner:assertEqual(built[2].title, "Recap")
        again(nil)
        TestRunner:assertEqual(#built, 3, "no state at all still builds")
    end)
    UIManager.show, ChatGPTViewer.new = saved_show, saved_new
    if not ok then error(err, 0) end
    -- every saved result gets it, as the first thing its window does; a chat
    -- window keeps its caller's own (it rebinds the chat)
    local init = assert(viewer_src:match("\nfunction ChatGPTViewer:init%(%)\n(.-)\n  if self%.default_hold_callback == nil then\n"))
    TestRunner:assertTrue(init:find("if self.simple_view and not self._recreate_func then\n"
        .. "    self._recreate_func = ChatGPTViewer.rebuilderOf(self)\n  end", 1, true) ~= nil)
    TestRunner:assertTrue(init:find("self%.[%w_]+ = [^C]") == nil, "nothing is set on the window before its fields are read")
    -- no caller writes a rebuild of its own for a saved result
    for _idx, rel in ipairs({ "main.lua", "koassistant/artifacts/artifact_browser.lua",
            "koassistant/xray/xray_browser.lua" }) do
        TestRunner:assertTrue(source(rel):find("_recreate_func", 1, true) == nil, rel .. " hands a window a rebuild of its own")
    end
end)

TestRunner:test("the question before a result is made again says what the button said", function()
    local from = assert(viewer_src:find('-- "Redo"; a plain Regenerate keeps its own sentence)\n', 1, true))
    local to = assert(viewer_src:find("\n            ok_text = regen_label,", from, true))
    local cut = viewer_src:sub(viewer_src:find("\n", from, true) + 1, to)
    local question = assert(load("local self, regen_label, _, T = ...\nlocal box = {\n" .. cut .. "\n}\nreturn box.text",
        "=chatgptviewer.lua (cut: the Regenerate question)"))
    local function T(text, a, b)
        local args = { a, b }
        return (text:gsub("%%(%d)", function(d) return tostring(args[tonumber(d)]) end))
    end
    local function ask(label, name)
        return question({ regenerate_label = label, cache_type_name = name }, label or "Regenerate",
            function(s) return s end, T)
    end
    TestRunner:assertEqual(ask("Update to 45%", "Recap"), "Update to 45%?\n\nThe current Recap will be replaced.")
    TestRunner:assertEqual(ask("Redo", "Recap"), "Redo?\n\nThe current Recap will be replaced.")
    TestRunner:assertEqual(ask("Regenerate", "AI Wiki"), "Regenerate this AI Wiki?\n\nThe current AI Wiki will be replaced.")
    TestRunner:assertEqual(ask(nil, nil), "Regenerate this summary?\n\nThe current summary will be replaced.")
end)

TestRunner:test("Reasoning and Sources are a saved result's windows, whatever window they were opened from", function()
    local body = assert(viewer_src:match("\nfunction ChatGPTViewer:showToolTextViewer%(.-%)\n(.-)\nend\n"))
    for _idx, flag in ipairs({ "compact_view", "dictionary_view", "minimal_buttons", "translate_view",
            "translate_hide_quote" }) do
        TestRunner:assertTrue(body:find('"' .. flag .. '"', 1, true) ~= nil, "the opener's " .. flag .. " is dropped")
    end
    TestRunner:assertTrue(body:find("sub_config.features[flag] = nil", 1, true) ~= nil)
    TestRunner:assertTrue(body:find("simple_view = true", 1, true) ~= nil)
end)

print("")
print("  [An AI Wiki entry from every door]")

TestRunner:test("an AI Wiki entry has Export and About wherever it is opened", function()
    local entry = { result = "A grafter.", model = "some-model", timestamp = 1700000000 }
    local record = ChatGPTViewer.wikiExport("Gil Rook", "The Orchard", "A. Writer", entry)
    TestRunner:assertEqual(record.cache_type, "wiki")
    TestRunner:assertEqual(record.scope_label, "Gil Rook")
    TestRunner:assertEqual(record.book_title, "The Orchard")
    TestRunner:assertEqual(record.book_author, "A. Writer")
    TestRunner:assertEqual(record.model, "some-model")
    TestRunner:assertEqual(record.timestamp, 1700000000)
    TestRunner:assertEqual(ChatGPTViewer.wikiExport("Gil Rook", nil, nil, nil).cache_type, "wiki", "an entry that cannot be read")
    -- the export's heading and file name say what it is
    local Export = require("koassistant.chat.export")
    local text = Export.formatCacheContent("A grafter.", record, "markdown")
    TestRunner:assertTrue(text:find("# AI Wiki: Gil Rook: The Orchard", 1, true) ~= nil, text)
    TestRunner:assertTrue(Export.getCacheFilename("The Orchard", "wiki", 1700000000):find("The_Orchard_AI-Wiki_", 1, true) ~= nil)
    -- About: the words every saved result's has, without the Source line
    local asked
    local plugin = { cacheInfoText = function(e, progress, no_source)
        asked = { e, progress, no_source }
        return "Model: some-model"
    end }
    TestRunner:assertEqual(ChatGPTViewer.wikiInfo(plugin, entry), "Model: some-model")
    TestRunner:assertTrue(asked[1] == entry and asked[2] == nil and asked[3] == true, "no Source line for an AI Wiki entry")
    TestRunner:assertEqual(ChatGPTViewer.wikiInfo(plugin, nil), nil)
    TestRunner:assertEqual(ChatGPTViewer.wikiInfo(nil, entry), nil)
    TestRunner:assertEqual(ChatGPTViewer.wikiInfo({ cacheInfoText = function() return "" end }, entry), nil,
        "nothing to say: no button")
    -- the three doors: the X-Ray browser, View Artifacts, the action on selected words
    for _idx, rel in ipairs({ "koassistant/xray/xray_browser.lua", "koassistant/artifacts/artifact_browser.lua",
            "koassistant/ui/dialogs.lua" }) do
        local src = source(rel)
        TestRunner:assertTrue(src:find("cache_metadata = ChatGPTViewer.wikiExport(", 1, true) ~= nil, rel .. ": no Export")
        TestRunner:assertTrue(src:find("_info_text = ChatGPTViewer.wikiInfo(", 1, true) ~= nil, rel .. ": no About")
    end
end)

print("")
print("  [Nothing above the heading]")

-- main.lua's builders, cut from the source
local function mainCut()
    local h1 = assert(main_src:find("\nlocal function formatCacheSourceLabel(", 1, true), "the source label's function")
    local h2 = assert(main_src:find("\n--- What the X-Ray browser shows of ONE saved X-Ray", h1, true),
        "the end of the Info text's functions")
    return assert(load(table.concat({
        "local _, T, formatRelativeTime = ...",
        "local AskGPT = {}",
        main_src:sub(h1 + 1, h2),
        "return AskGPT, buildCautionLines, buildInfoPopupText",
    }, "\n"), "=main.lua (cut: the facts)"))(function(text) return text end,
        function(text, a, b)
            local args = { a, b }
            return (text:gsub("%%(%d)", function(d) return tostring(args[tonumber(d)]) end))
        end,
        function() return "just now" end)
end

TestRunner:test("the cautions stand at a result's end, one per line; reasoning and a search are no caution", function()
    local _plugin, cautions = mainCut()
    TestRunner:assertEqual(cautions({}), nil, "nothing to say: the result as it is")
    TestRunner:assertEqual(cautions({ used_reasoning = true, web_search_used = true, model = "m" }), nil,
        "that reasoning or a search was used is a fact for About, never a line in the window")
    TestRunner:assertEqual(cautions({ source_mode = "summary" }), "\n\n*[Based on document summary]*")
    TestRunner:assertEqual(cautions({ source_mode = "ai_knowledge" }), "\n\n*[Based on AI knowledge only]*")
    TestRunner:assertEqual(cautions({ unavailable_data_text = "highlights" }), "\n\n*Response generated without: highlights*")
    TestRunner:assertEqual(cautions({ source_mode = "summary", unavailable_data_text = "highlights, notes" }),
        "\n\n*[Based on document summary]*\n\n*Response generated without: highlights, notes*",
        "a blank line between them: Markdown joins lines that follow one another")
    -- both windows put them after the result, and nothing before it
    TestRunner:assertTrue(main_src:find(
        "text = caution_lines and (cache_info.data.result .. caution_lines) or cache_info.data.result,", 1, true) ~= nil)
    TestRunner:assertTrue(main_src:find(
        "text = caution_lines and (cached_entry.result .. caution_lines) or cached_entry.result,", 1, true) ~= nil)
    TestRunner:assertTrue(main_src:find("buildInlineIndicators", 1, true) == nil, "the line above the heading is gone")
    -- Copy, Export and a chat about the result take the result alone
    local _a, kept = main_src:gsub("\n    _cache_content = cache[%w_%.]+result,\n", "")
    TestRunner:assertEqual(kept, 2, "the result without the cautions, for Copy and Export")
    -- the X-Ray's Full View shows the X-Ray alone
    local full = assert(source("koassistant/xray/xray_browser.lua"):match("\nfunction XrayBrowser:showFullView%(%)\n(.-)\nend\n"))
    TestRunner:assertTrue(full:find("\n        text = markdown,\n", 1, true) ~= nil)
    TestRunner:assertTrue(full:find("_info_text = self.metadata.info_popup_text,", 1, true) ~= nil, "About says the rest")
end)

TestRunner:test("About this result… says how it was made, what was used and what it was made without", function()
    local plugin, _cautions, info = mainCut()
    local entry = { model = "some-model", timestamp = 1700000000, used_reasoning = true, web_search_used = true,
        used_book_text = true, unavailable_data_text = "highlights", progress_decimal = 0.45 }
    local text = info(entry, "45%")
    for _idx, line in ipairs({ "Progress: 45%", "Source: Based on extracted document text", "Model: some-model",
            "Reasoning: Yes", "Web search: Yes", "Made without: highlights" }) do
        TestRunner:assertTrue(text:find(line, 1, true) ~= nil, "no line \"" .. line .. "\" in:\n" .. text)
    end
    TestRunner:assertTrue(text:find("just now", 1, true) ~= nil, "the date with how long ago")
    -- a result up to a place says the place; a whole one does not
    TestRunner:assertTrue(plugin.cacheInfoText(entry):find("Progress: 45%", 1, true) ~= nil, "worked out from the entry")
    TestRunner:assertTrue(plugin.cacheInfoText({ model = "m", progress_decimal = 1.0 }):find("Progress", 1, true) == nil)
    TestRunner:assertTrue(plugin.cacheInfoText({ model = "m" }):find("Progress", 1, true) == nil)
    -- an AI Wiki entry is written from what the AI knows: no Source line, whatever its stamps
    local wiki = plugin.cacheInfoText({ model = "m", used_book_text = true }, nil, true)
    TestRunner:assertTrue(wiki:find("Source", 1, true) == nil, wiki)
    TestRunner:assertEqual(wiki, "Model: m")
    -- (and of no place in the book: it is stored at 0, which is no progress)
    TestRunner:assertEqual(plugin.cacheInfoText({ model = "m", progress_decimal = 0 }, nil, true), "Model: m")
    -- an entry saved without its model's name says nothing about a model
    TestRunner:assertEqual(plugin.cacheInfoText({ model = "", progress_decimal = 0, used_reasoning = true }, nil, true),
        "Reasoning: Yes")
    -- the X-Ray's Full View after a fresh build: the same words, from each opener
    local dialogs = source("koassistant/ui/dialogs.lua")
    local _a, openers = dialogs:gsub("info_popup_text = plugin and plugin%.cacheInfoText\n?%s*and plugin%.cacheInfoText%(", "")
    TestRunner:assertEqual(openers, 3, "the lookup's X-Ray, a section's and the book's")
end)

print("")
print("  [The doors]")

TestRunner:test("Settings: the list's row under Menus & Buttons, its key registered, its door in main.lua", function()
    local Schema = require("koassistant.ui.settings_schema")
    local function find(id, items)
        for _idx, item in ipairs(items or Schema.items) do
            if item.id == id then return item end
            local below = item.items and find(id, item.items)
            if below then return below end
        end
    end
    local screen = find("menus_and_buttons")
    local door = find("result_window_buttons", screen.items)
    TestRunner:assertTrue(door ~= nil, "on the Menus & Buttons screen")
    TestRunner:assertEqual(door.callback, "showArtifactWindowButtons")
    TestRunner:assertEqual(door.keep_menu_open, true)
    local function label(features)
        return door.text_func({ settings = { readSetting = function() return features end } })
    end
    TestRunner:assertEqual(label({}), "Artifact Window Buttons: 9")
    TestRunner:assertEqual(label({ result_window_buttons = { "copy_cache", "close" } }), "Artifact Window Buttons: 3")
    TestRunner:assertTrue(main_src:find("function AskGPT:showArtifactWindowButtons(touchmenu_instance)", 1, true) ~= nil)
    TestRunner:assertTrue(main_src:find('showWindowButtonsManager("result"', 1, true) ~= nil)
    TestRunner:assertTrue(source("koassistant/storage/storage_registry.lua"):find('"result_window_buttons",', 1, true) ~= nil,
        "the list's key is registered")
end)

print("")
print(string.format("Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
