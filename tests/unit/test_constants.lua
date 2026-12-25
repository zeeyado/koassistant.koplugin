--[[
Unit Tests for koassistant/core/constants.lua

Tests the centralized constants module to ensure:
- Context lists are correct
- Context expansion works properly
- Validation functions behave correctly
- GitHub URLs are defined

Run: lua tests/run_tests.lua --unit
]]

-- Setup test environment
package.path = package.path .. ";./?.lua;./?/init.lua"
require("tests.lib.mock_koreader")

local Constants = require("koassistant.core.constants")

-- Test suite
local TestConstants = {
    passed = 0,
    failed = 0,
}

function TestConstants:test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        self.passed = self.passed + 1
        print(string.format("  ✓ %s", name))
    else
        self.failed = self.failed + 1
        print(string.format("  ✗ %s: %s", name, tostring(err)))
    end
end

function TestConstants:assert(condition, message)
    if not condition then
        error(message or "Assertion failed", 2)
    end
end

function TestConstants:assertEquals(actual, expected, message)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s",
            message or "Values not equal",
            tostring(expected),
            tostring(actual)), 2)
    end
end

function TestConstants:runAll()
    print("\n=== Testing koassistant/core/constants.lua ===\n")

    -- Test context constants
    self:test("CONTEXTS constants are strings", function()
        self:assertEquals(type(Constants.CONTEXTS.HIGHLIGHT), "string")
        self:assertEquals(type(Constants.CONTEXTS.BOOK), "string")
        self:assertEquals(type(Constants.CONTEXTS.LIBRARY), "string")
        self:assertEquals(type(Constants.CONTEXTS.GENERAL), "string")
    end)

    self:test("CONTEXTS have expected values", function()
        self:assertEquals(Constants.CONTEXTS.HIGHLIGHT, "highlight")
        self:assertEquals(Constants.CONTEXTS.BOOK, "book")
        self:assertEquals(Constants.CONTEXTS.LIBRARY, "library")
        self:assertEquals(Constants.CONTEXTS.GENERAL, "general")
    end)

    self:test("COMPOUND_CONTEXTS are defined", function()
        self:assertEquals(Constants.COMPOUND_CONTEXTS.BOTH, "both")
        self:assertEquals(Constants.COMPOUND_CONTEXTS.HIGHLIGHT_GENERAL, "highlight+general")
        self:assertEquals(Constants.COMPOUND_CONTEXTS.BOOK_GENERAL, "book+general")
        self:assertEquals(Constants.COMPOUND_CONTEXTS.BOTH_GENERAL, "both+general")
    end)

    -- Test getAllContexts
    self:test("getAllContexts returns array", function()
        local contexts = Constants.getAllContexts()
        self:assertEquals(type(contexts), "table")
        self:assert(#contexts == 4, "Should return 4 contexts")
    end)

    self:test("getAllContexts returns correct order", function()
        local contexts = Constants.getAllContexts()
        self:assertEquals(contexts[1], "highlight")
        self:assertEquals(contexts[2], "book")
        self:assertEquals(contexts[3], "library")
        self:assertEquals(contexts[4], "general")
    end)

    -- Test expandContext
    self:test("expandContext handles BOTH", function()
        local expanded = Constants.expandContext("both")
        self:assertEquals(#expanded, 2)
        self:assertEquals(expanded[1], "highlight")
        self:assertEquals(expanded[2], "book")
    end)

    self:test("expandContext handles highlight+general", function()
        local expanded = Constants.expandContext("highlight+general")
        self:assertEquals(#expanded, 2)
        self:assertEquals(expanded[1], "highlight")
        self:assertEquals(expanded[2], "general")
    end)

    self:test("expandContext handles book+general", function()
        local expanded = Constants.expandContext("book+general")
        self:assertEquals(#expanded, 2)
        self:assertEquals(expanded[1], "book")
        self:assertEquals(expanded[2], "general")
    end)

    self:test("expandContext handles both+general", function()
        local expanded = Constants.expandContext("both+general")
        self:assertEquals(#expanded, 3)
        self:assertEquals(expanded[1], "highlight")
        self:assertEquals(expanded[2], "book")
        self:assertEquals(expanded[3], "general")
    end)

    self:test("expandContext handles standard context", function()
        local expanded = Constants.expandContext("highlight")
        self:assertEquals(#expanded, 1)
        self:assertEquals(expanded[1], "highlight")
    end)

    -- Test isValidContext
    self:test("isValidContext accepts standard contexts", function()
        self:assert(Constants.isValidContext("highlight"), "highlight should be valid")
        self:assert(Constants.isValidContext("book"), "book should be valid")
        self:assert(Constants.isValidContext("library"), "library should be valid")
        self:assert(Constants.isValidContext("general"), "general should be valid")
    end)

    self:test("isValidContext accepts compound contexts", function()
        self:assert(Constants.isValidContext("both"), "both should be valid")
        self:assert(Constants.isValidContext("highlight+general"), "highlight+general should be valid")
        self:assert(Constants.isValidContext("book+general"), "book+general should be valid")
        self:assert(Constants.isValidContext("both+general"), "both+general should be valid")
    end)

    self:test("isValidContext rejects invalid contexts", function()
        self:assert(not Constants.isValidContext("invalid"), "invalid should be rejected")
        self:assert(not Constants.isValidContext(""), "empty string should be rejected")
        self:assert(not Constants.isValidContext(nil), "nil should be rejected")
    end)

    self:test("isValidContext rejects removed 'all' context", function()
        self:assert(not Constants.isValidContext("all"), "'all' should no longer be valid")
    end)

    self:test("COMPOUND_CONTEXTS.ALL is nil (removed)", function()
        self:assertEquals(Constants.COMPOUND_CONTEXTS.ALL, nil, "ALL should not exist")
    end)

    self:test("expandContext treats 'all' as unknown (single-item)", function()
        local expanded = Constants.expandContext("all")
        self:assertEquals(#expanded, 1, "Should return single-item array")
        self:assertEquals(expanded[1], "all", "Should pass through as-is")
    end)

    self:test("expandContext handles each standard context", function()
        for _, ctx in ipairs({"highlight", "book", "library", "general"}) do
            local expanded = Constants.expandContext(ctx)
            self:assertEquals(#expanded, 1, ctx .. " should return 1")
            self:assertEquals(expanded[1], ctx)
        end
    end)

    -- Test GitHub constants
    self:test("GitHub constants are defined", function()
        self:assertEquals(type(Constants.GITHUB), "table")
        self:assertEquals(type(Constants.GITHUB.REPO_OWNER), "string")
        self:assertEquals(type(Constants.GITHUB.REPO_NAME), "string")
        self:assertEquals(type(Constants.GITHUB.URL), "string")
        self:assertEquals(type(Constants.GITHUB.API_URL), "string")
    end)

    self:test("GitHub URLs are well-formed", function()
        self:assert(Constants.GITHUB.URL:match("^https://github.com/"),
            "URL should start with https://github.com/")
        self:assert(Constants.GITHUB.API_URL:match("^https://api.github.com/"),
            "API_URL should start with https://api.github.com/")
    end)

    self:test("GitHub URLs contain repo name", function()
        self:assert(Constants.GITHUB.URL:find(Constants.GITHUB.REPO_NAME),
            "URL should contain repo name")
        self:assert(Constants.GITHUB.API_URL:find(Constants.GITHUB.REPO_NAME),
            "API_URL should contain repo name")
    end)

    -- The "(KOA)" mark, one choice of three per surface (B348, B875)
    self:test("koaLabel: as shipped only names KOReader has too; every button and never where the reader picked them", function()
        local translate = { id = "translate", text = "Translate" }
        self:assertEquals(Constants.KOA_MARK_DEFAULT, Constants.KOA_SAME_NAME, "the shipped choice (2026-12-09)")
        self:assertEquals(Constants.koaLabel("Explain", "highlight", nil), "Explain", "no features: as shipped")
        self:assertEquals(Constants.koaLabel("Explain", "highlight", {}), "Explain", "unset: as shipped")
        self:assertEquals(Constants.koaLabel("Translate", "highlight", {}, translate), "Translate (KOA)",
            "a name KOReader has too keeps it as shipped")
        self:assertEquals(Constants.koaLabel("Explain", "highlight", { show_koa_suffix_in_highlight = true }),
            "Explain (KOA)", "the old switch's on = every button")
        local f = { show_koa_suffix_in_highlight = false }
        self:assertEquals(Constants.koaLabel("Explain", "highlight", f), "Explain", "never")
        self:assertEquals(Constants.koaLabel("Translate", "highlight", f, translate), "Translate", "never is never")
        self:assertEquals(Constants.koaLabel("Dictionary", "dictionary", f, { id = "dictionary", text = "Dictionary" }),
            "Dictionary (KOA)", "another surface follows its own setting")
        self:assertEquals(Constants.koaLabel("Notebook", "file_browser",
            { show_koa_suffix_in_file_browser = false }), "Notebook", "file browser")
        -- a caller that names no surface (the selection menu inside a window,
        -- which marks a row only where another row has its name) always marks
        self:assertEquals(Constants.koaLabel("Dictionary"), "Dictionary (KOA)")
        self:assertEquals(Constants.koaLabel("Dictionary", nil, { show_koa_suffix_in_highlight = false,
            show_koa_suffix_in_dictionary = false, show_koa_suffix_in_file_browser = false }), "Dictionary (KOA)",
            "and no surface's setting reaches it")
    end)

    self:test("koaMode: the stored values of the old switch read as every button and never; one more for the middle", function()
        self:assertEquals(Constants.KOA_SAME_NAME, "same_name")
        self:assertEquals(Constants.koaMode("highlight", nil), "same_name", "as shipped")
        self:assertEquals(Constants.koaMode("highlight", {}), "same_name", "as shipped")
        self:assertEquals(Constants.koaMode("highlight", { show_koa_suffix_in_highlight = true }), "all")
        self:assertEquals(Constants.koaMode("highlight", { show_koa_suffix_in_highlight = false }), "none")
        self:assertEquals(Constants.koaMode("highlight", { show_koa_suffix_in_highlight = "same_name" }), "same_name")
        self:assertEquals(Constants.koaMode("highlight", { show_koa_suffix_in_highlight = "something else" }), "same_name",
            "an unknown value is the default")
        self:assertEquals(Constants.koaMode("dictionary", { show_koa_suffix_in_highlight = true }), "same_name",
            "each surface has its own")
        self:assertEquals(Constants.koaMode("file_browser", { show_koa_suffix_in_highlight = false,
            show_koa_suffix_in_dictionary = true }), "same_name", "each surface has its own")
        self:assertEquals(Constants.koaMode("somewhere", { show_koa_suffix_in_highlight = false }), "all",
            "a surface with no setting")
    end)

    self:test("koaLabel, only names KOReader has too: Translate and Dictionary keep the mark, Explain and +Note lose it, Chat keeps it by its own word", function()
        local f = { show_koa_suffix_in_highlight = "same_name", show_koa_suffix_in_dictionary = "same_name",
            show_koa_suffix_in_file_browser = "same_name" }
        -- (the unit mocks' KOReader translates nothing: its names are the source's own)
        self:assertEquals(Constants.koaLabel("Translate", "highlight", f, { id = "translate", text = "Translate" }),
            "Translate (KOA)")
        self:assertEquals(Constants.koaLabel("Dictionary", "highlight", f, { id = "dictionary", text = "Dictionary" }),
            "Dictionary (KOA)")
        self:assertEquals(Constants.koaLabel("Dictionary", "dictionary", f, { id = "dictionary", text = "Dictionary" }),
            "Dictionary (KOA)", "in KOReader's lookup window too")
        self:assertEquals(Constants.koaLabel("Explain", "highlight", f, { id = "explain", text = "Explain" }), "Explain")
        self:assertEquals(Constants.koaLabel("Quick Define", "dictionary", f, { id = "quick_define", text = "Quick Define" }),
            "Quick Define")
        -- a button that is no action is named by its label
        self:assertEquals(Constants.koaLabel("Chat/Action", "highlight", f), "Chat/Action")
        self:assertEquals(Constants.koaLabel("+Note", "dictionary", f), "+Note")
        self:assertEquals(Constants.koaLabel("Chat History", "file_browser", f), "Chat History")
        -- the name is the action's own, whatever indicators its label carries
        self:assertEquals(Constants.koaLabel("Translate 🌐", "highlight", f, { id = "translate", text = "Translate" }),
            "Translate 🌐 (KOA)", "the label's indicators are not part of the name")
        self:assertEquals(Constants.koaLabel("Explain 📄", "highlight", f, { id = "x", text = "Explain" }), "Explain 📄")
        -- capitals and blanks around a name do not tell two names apart
        self:assertEquals(Constants.koaLabel("  translate ", "highlight", f), "  translate  (KOA)")
        -- a reader's own action named like one of KOReader's buttons
        self:assertEquals(Constants.koaLabel("Wikipedia", "highlight", f, { id = "config_2", text = "Wikipedia" }),
            "Wikipedia (KOA)")
        self:assertEquals(Constants.koaLabel("Search", "file_browser", f, { id = "config_3", text = "Search" }), "Search (KOA)")
        -- the Chat button says so itself: it stands among KOReader's own buttons
        local Actions = require("koassistant.prompts.actions")
        local chat = Actions.getById("lookup_chat")
        self:assert(chat and chat.keeps_koa_mark == true, "the Chat button of KOReader's lookup windows keeps its mark")
        self:assertEquals(Constants.koaLabel(chat.text, "dictionary", f, chat), "Chat (KOA)")
        self:assertEquals(Constants.koaLabel("Chat", "dictionary", f, { id = "config_9", text = "Chat" }), "Chat",
            "another button named Chat is judged by its name")
        self:assertEquals(Constants.koaLabel(chat.text, "dictionary", { show_koa_suffix_in_dictionary = false }, chat),
            "Chat", "never is never, for the Chat button too")
        -- About in the file browser: a name that alone reads as KOReader's own
        -- (beside its Book information), so it keeps its mark by its own word
        local about = Actions.getById("book_info")
        self:assert(about and about.keeps_koa_mark == true, "About keeps its mark")
        self:assertEquals(Constants.koaLabel(about.text, "file_browser", f, about), "About (KOA)")
        self:assertEquals(Constants.koaLabel(about.text, "file_browser", {}, about), "About (KOA)", "as shipped")
        self:assertEquals(Constants.koaLabel(about.text, "file_browser", { show_koa_suffix_in_file_browser = false },
            about), "About", "never is never")
        -- no other built-in action keeps the mark by its own word
        local keepers = {}
        for _group, list in pairs(Actions) do
            if type(list) == "table" then
                for id, action in pairs(list) do
                    if type(action) == "table" and action.keeps_koa_mark then keepers[#keepers + 1] = tostring(id) end
                end
            end
        end
        table.sort(keepers)
        self:assertEquals(table.concat(keepers, ","), "book_info,lookup_chat")
    end)

    self:test("the file browser's long press: Book Settings, Book Hub and a folder's two buttons keep the mark, unless it is on Never", function()
        self:assertEquals(Constants.koaLabel("Book Settings", "file_browser", {}, Constants.KOA_KEEP), "Book Settings (KOA)",
            "as shipped")
        self:assertEquals(Constants.koaLabel("Book Settings", "file_browser", { show_koa_suffix_in_file_browser = false },
            Constants.KOA_KEEP), "Book Settings", "never is never")
        -- a folder's row, built by main.lua's own function (cut from the source)
        local handle = assert(io.open("main.lua", "r"))
        local main_src = handle:read("*a")
        handle:close()
        local from = assert(main_src:find("\nfunction AskGPT:_folderDialogRows(", 1, true))
        local to = assert(main_src:find("\nend\n", from, true))
        local modules = {
            ["libs/libkoreader-lfs"] = { attributes = function() return "directory" end },
            ["koassistant.books.folder_settings_ui"] = { rowLabel = function() return "Folder Settings (3)" end },
            ["koassistant.books.book_groups_ui"] = { folderRowLabel = function() return "New group from folder…" end },
        }
        local AskGPT = assert(load("local Constants, UIManager, require = ...\nlocal AskGPT = {}\n"
            .. main_src:sub(from + 1, to + 4) .. "\nreturn AskGPT", "=main.lua (cut)"))(Constants, {},
            function(name) return assert(modules[name], name) end)
        local function rows(features)
            local texts = {}
            local plugin = setmetatable({ settings = { readSetting = function() return features end } }, { __index = AskGPT })
            for _idx, row in ipairs(plugin:_folderDialogRows("/lib/papers") or {}) do
                for _idx2, button in ipairs(row) do texts[#texts + 1] = button.text end
            end
            return table.concat(texts, " | ")
        end
        self:assertEquals(rows({}), "Folder Settings (3) (KOA) | New group from folder… (KOA)", "as shipped")
        self:assertEquals(rows({ show_koa_suffix_in_file_browser = false }), "Folder Settings (3) | New group from folder…",
            "never is never")
        self:assertEquals(rows({ show_folder_buttons_in_file_browser = false }), "", "and the switch still hides them")
        -- a book's two (tests/live runs the whole menu)
        for _idx, call in ipairs({ 'pageName(), "file_browser", features, Constants.KOA_KEEP)',
                '_("Book Settings"), "file_browser", features, Constants.KOA_KEEP)' }) do
            self:assert(main_src:find(call, 1, true), "main.lua no longer hands koaLabel the word: " .. call)
        end
    end)

    self:test("KOReader's button names are compared as KOReader shows them, in its own language", function()
        local german = { Translate = "Übersetzen", Dictionary = "Wörterbuch", Copy = "Kopieren" }
        local contexts = {}
        local names = Constants.koreaderButtonNames(function(name, context)
            if context then contexts[#contexts + 1] = context .. ":" .. name end
            return german[name] or name
        end)
        self:assert(Constants.isKoreaderButtonName("Übersetzen", names), "the translated name is KOReader's")
        self:assert(not Constants.isKoreaderButtonName("Translate", names),
            "the English one is not: the reader sees two different names")
        self:assert(Constants.isKoreaderButtonName("Wörterbuch", names))
        self:assert(Constants.isKoreaderButtonName("kopieren", names), "ASCII capitals aside")
        self:assert(Constants.isKoreaderButtonName("Wikipedia", names), "a name with no translation stays as it is")
        self:assert(not Constants.isKoreaderButtonName("", names) and not Constants.isKoreaderButtonName(nil, names))
        table.sort(contexts)
        self:assertEquals(table.concat(contexts, " "), "File:Copy File:Paste Text:Copy Wikipedia:Full article",
            "a name KOReader gives a context is asked for with it")
        -- the default set (the mocks' KOReader translates nothing)
        self:assert(Constants.isKoreaderButtonName("Translate") and Constants.isKoreaderButtonName("Dictionary"))
        self:assert(not Constants.isKoreaderButtonName("Explain") and not Constants.isKoreaderButtonName("Chat"))
    end)

    self:test("every name on the list is a button of the installed KOReader", function()
        local base = "/Applications/KOReader.app/Contents/koreader/frontend/"
        local sources = {}
        for _idx, rel in ipairs({ "apps/reader/modules/readerhighlight.lua", "ui/widget/dictquicklookup.lua",
                "apps/filemanager/filemanager.lua", "apps/filemanager/filemanagerutil.lua" }) do
            local fh = io.open(base .. rel, "r")
            if fh then
                sources[#sources + 1] = fh:read("*a")
                fh:close()
            end
        end
        if #sources == 0 then
            print("      (no KOReader app at /Applications/KOReader.app: its button names are not read)")
            return
        end
        local all = table.concat(sources, "\n")
        local missing = {}
        for _idx, entry in ipairs(Constants.KOREADER_BUTTON_NAMES) do
            local needle
            if type(entry) == "table" then
                needle = 'C_("' .. entry[1] .. '", "' .. entry[2] .. '")'
            else
                needle = '_("' .. entry .. '")'
            end
            if not all:find(needle, 1, true) then missing[#missing + 1] = needle end
        end
        self:assertEquals(table.concat(missing, " "), "",
            "KOReader no longer names a button so (take the name off Constants.KOREADER_BUTTON_NAMES, or spell it as KOReader does now)")
        self:assert(#Constants.KOREADER_BUTTON_NAMES >= 20, "the three menus' names are listed")
    end)

    self:test("the three settings are one list of three, the switch's two values kept", function()
        local Schema = require("koassistant.ui.settings_schema")
        local options
        for _surface, key in pairs(Constants.KOA_SUFFIX_KEYS) do
            local row = Schema:getItemById(key)
            self:assert(row ~= nil, key .. " is a settings row")
            self:assertEquals(row.type, "dropdown", key)
            self:assertEquals(row.default, Constants.KOA_MARK_DEFAULT,
                key .. ": the shipped choice is the one constant koaMode reads")
            self:assertEquals(row.path, "features." .. key)
            options = options or row.options
            self:assert(row.options == options, key .. " shares the one list")
        end
        local values = {}
        for _idx, option in ipairs(options or {}) do values[#values + 1] = tostring(option.value) end
        self:assertEquals(table.concat(values, " "), "true same_name false")
    end)

    self:test("every (KOA) label goes through koaLabel (so the checkboxes reach it)", function()
        local offenders, scanned = {}, 0
        for _idx, cmd in ipairs({ 'ls ./*.lua', 'find ./koassistant -name "*.lua" | sort' }) do
            local handle = io.popen(cmd .. ' 2>/dev/null')
            if handle then
                for path in handle:lines() do
                    if not path:find("koassistant/core/constants%.lua$") then
                        local fh = io.open(path, "r")
                        if fh then
                            scanned = scanned + 1
                            local n = 0
                            for line in fh:lines() do
                                n = n + 1
                                if line:find('" (KOA)"', 1, true) and not line:find("^%s*%-%-") then
                                    offenders[#offenders + 1] = path .. ":" .. n
                                end
                            end
                            fh:close()
                        end
                    end
                end
                handle:close()
            end
        end
        self:assert(scanned > 20, "source listing failed (" .. scanned .. " files)")
        self:assert(#offenders == 0, "raw \" (KOA)\" labels (use Constants.koaLabel): "
            .. table.concat(offenders, ", "))
    end)

    -- What a copy, a note or a saved file holds: one copy of the names
    self:test("contentLabel: the whole chat is named for what it is, the last answer per window", function()
        self:assertEquals(Constants.contentLabel("full"), "Whole chat + metadata")
        self:assertEquals(Constants.contentLabel("qa"), "Whole chat", "every typed message and every answer, not one of each")
        self:assertEquals(Constants.contentLabel("response"), "Last response only")
        self:assertEquals(Constants.contentLabel("response", "translate"), "Translation only")
        self:assertEquals(Constants.contentLabel("response", "dictionary"), "Definition only (Recommended)")
        self:assertEquals(Constants.contentLabel("everything"), "Everything (debug)")
        self:assertEquals(Constants.contentLabel("something else"), "something else")
    end)

    self:test("no list spells the whole chat's two names itself (the settings, the long-press lists, the chat history)", function()
        local offenders, scanned, notebook_rows = {}, 0, 0
        for _idx, cmd in ipairs({ 'ls ./*.lua', 'find ./koassistant -name "*.lua" | sort' }) do
            local handle = io.popen(cmd .. ' 2>/dev/null')
            if handle then
                for path in handle:lines() do
                    if not path:find("koassistant/core/constants%.lua$") then
                        local fh = io.open(path, "r")
                        if fh then
                            scanned = scanned + 1
                            local n = 0
                            for line in fh:lines() do
                                n = n + 1
                                if not line:find("^%s*%-%-") then
                                    if line:find('_("Whole chat', 1, true) or line:find('"Full (metadata + chat)"', 1, true) then
                                        offenders[#offenders + 1] = path .. ":" .. n
                                    end
                                    -- one list keeps the old name, rightly: a notebook entry IS the chat's
                                    -- first question and its latest answer
                                    if line:find('_("Question + Response")', 1, true) then
                                        notebook_rows = notebook_rows + 1
                                        if not path:find("koassistant/ui/chatgptviewer%.lua$") then
                                            offenders[#offenders + 1] = path .. ":" .. n
                                        end
                                    end
                                end
                            end
                            fh:close()
                        end
                    end
                end
                handle:close()
            end
        end
        self:assert(scanned > 20, "source listing failed (" .. scanned .. " files)")
        self:assert(#offenders == 0, "content names typed outside Constants.contentLabel: " .. table.concat(offenders, ", "))
        self:assertEquals(notebook_rows, 1, "the notebook's own format row")
    end)

    self:test("a sign stands one space from its text, one of KOReader's narrower icons in the middle of an emoji's place; with icons off neither", function()
        for _idx, emoji in ipairs({ "\u{1F50D}", "\u{26A1}", "\u{1F6E1}\u{FE0F}" }) do
            self:assertEquals(Constants.getEmojiText(emoji, "Text", true), emoji .. " Text")
        end
        local signs = { "\u{F0EC}" }  -- (that font's icons lie in two rows of the code, this is one of the second)
        for _name, sign in pairs(Constants.SIGNS) do signs[#signs + 1] = sign end
        for _idx, sign in ipairs(signs) do
            self:assertEquals(Constants.getEmojiText(sign, "Text", true), "\u{2009}" .. sign .. "\u{2009} Text")
            self:assertEquals(Constants.getEmojiText(sign, "Text", false), "Text")
        end
    end)

    -- The emoji font draws every one of these as a black box, the only ones
    -- among its line drawings; Constants.SIGNS has an icon for what they say
    self:test("no sign is one of the arrow emojis", function()
        local offenders, scanned = {}, 0
        local handle = assert(io.popen("ls main.lua; find koassistant -name '*.lua'"))
        for path in handle:lines() do
            scanned = scanned + 1
            local fh = assert(io.open(path, "r"))
            local source = fh:read("*a")
            fh:close()
            for _idx, code in ipairs({ 0x1F500, 0x1F501, 0x1F502, 0x1F503, 0x1F504, 0x23E9, 0x23EA, 0x21A9 }) do
                if source:find(utf8.char(code), 1, true) or source:lower():find("\\u{" .. ("%x"):format(code) .. "}", 1, true) then
                    offenders[#offenders + 1] = ("%s: U+%X"):format(path, code)
                end
            end
        end
        handle:close()
        self:assert(scanned > 20, "source listing failed (" .. scanned .. " files)")
        self:assert(#offenders == 0, table.concat(offenders, ", "))
    end)

    self:test("a page has one sign wherever it is named: the Settings menu, Quick Settings, Quick Actions", function()
        local fh = assert(io.open("main.lua", "r"))
        local source = fh:read("*a")
        fh:close()
        local function value(expression)
            return assert(load("local Constants = ... return " .. expression))(Constants)
        end
        -- the first argument of a tile's E(sign, text), and of a line of the actions panel's map
        local function tile(id)
            local at = assert(source:find('button_defs["' .. id .. '"] = {', 1, true), "no tile " .. id)
            return value(assert(source:match("E%(([^,]+),", at), id))
        end
        local function utility(id)
            local map = assert(source:match("local qa_emoji_map = (%b{})"))
            return value(assert(map:match("\n%s+" .. id .. " = ([^,]+),"), id))
        end
        local menu = {}
        for _idx, item in ipairs(require("koassistant.ui.settings_schema").items) do menu[item.id] = item.emoji end
        for _idx, page in ipairs({
            { "chat_about_book", nil, "new_book_chat" },
            { "book_hub", nil, "book_overview" },
            { "new_general_chat", "general_chat", "general_chat" },
            { "library_actions", "library_actions" },
            { "chat_history", "chat_history", "chat_history" },
            { "browse_notebooks", "browse_notebooks", "notebook" },
            { "browse_artifacts", "browse_artifacts", "view_caches" },
            { "book_groups", "book_groups", "book_group" },
            { "ai_language_settings", "language" },
            { "translate_settings", "translation_language" },
            { "dictionary_settings", "dictionary_language" },
            { "minimal_popup_settings", "minimal_popup" },
        }) do
            local sign = menu[page[1]]
            self:assert(type(sign) == "string" and sign ~= "", page[1] .. " has a sign in the Settings menu")
            if page[2] then self:assertEquals(tile(page[2]), sign, page[1] .. " on Quick Settings") end
            if page[3] then self:assertEquals(utility(page[3]), sign, page[1] .. " on Quick Actions") end
        end
        self:assertEquals(tile("continue_last_chat"), utility("continue_last_chat"))
        self:assertEquals(tile("h_bypass"), tile("d_bypass"))
        -- from one panel to the other: a pair of arrows on both doors, no page's own sign
        self:assertEquals(tile("quick_actions"), Constants.SIGNS.other_panel)
        self:assertEquals(utility("ai_quick_settings"), Constants.SIGNS.other_panel)
        self:assert(tile("language") ~= tile("translation_language") and tile("language") ~= tile("dictionary_language")
            and tile("translation_language") ~= tile("dictionary_language"), "language, translation and dictionary each have their own")
    end)

    -- Summary
    print(string.format("\nResults: %d passed, %d failed\n", self.passed, self.failed))
    return self.failed == 0
end

-- Run tests if executed directly
if arg and arg[0] and arg[0]:match("test_constants%.lua$") then
    local success = TestConstants:runAll()
    os.exit(success and 0 or 1)
end

return TestConstants
