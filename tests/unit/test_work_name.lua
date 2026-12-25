-- How a request names the work it is about (B995), and where the metadata a DOI
-- is read from comes from (B996).
--
-- ONE function writes the naming line (MessageBuilder.nameLine): an action's
-- request, a typed question and a chat about a saved result say the same, and a
-- file name that stands in for a missing title is said to be a file name (what
-- a picture's prompt does with one: test_image_gen.lua).
--
-- Each test runs the real function, or cuts the send site's own code from the
-- source and runs it, so a guard can never pass while the code beside it says
-- something else.
--
-- Run: lua tests/unit/test_work_name.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
    return plugin_dir
end
local plugin_dir = setupPaths()
require("mock_koreader")
local Dialogs = require("koassistant.ui.dialogs")
local MessageBuilder = require("koassistant.request.message_builder")
local TestRunner = require("test_runner"):new()

local function source(rel)
    local f = assert(io.open(plugin_dir .. "/" .. rel, "r"))
    local s = f:read("*a")
    f:close()
    return s
end
local dialogs_src = source("koassistant/ui/dialogs.lua")
local main_src = source("main.lua")

-- The code from one text of a source to the end of another
local function cut(src, from, to)
    local a = src:find(from, 1, true)
    assert(a, "not in the source: " .. from)
    local _s, b = src:find(to, a, true)
    assert(b, "not in the source: " .. to)
    return src:sub(a, b)
end

local FILE_NAMED = { title = "2201.11903", author = "", title_from_filename = true }
local NO_TITLE = 'Title: none in its metadata (file name "2201.11903", not the title)'
local NO_TITLE_PASSAGE = 'From a text with no title in its metadata (file name "2201.11903")'

print("\n  [the naming line]")

TestRunner:test("a title is a title, with or without its author", function()
    local work = { title = "T", author = "A" }
    TestRunner:assertEqual(MessageBuilder.nameLine(work, "basic"), 'Title: "T" by A')
    TestRunner:assertEqual(MessageBuilder.nameLine(work, "title"), 'Title: "T"', "Title only leaves the author out")
    TestRunner:assertEqual(MessageBuilder.nameLine(work, "full", true), 'From "T" by A', "above a passage")
    TestRunner:assertEqual(MessageBuilder.nameLine({ title = "T", author = "" }, "basic"), 'Title: "T"', "no author, no by")
    TestRunner:assertEqual(MessageBuilder.nameLine({}, "basic"), 'Title: "Unknown"', "nothing known")
end)

TestRunner:test("a file name is said to be a file name, never the title", function()
    TestRunner:assertEqual(MessageBuilder.nameLine(FILE_NAMED, "basic"), NO_TITLE)
    TestRunner:assertEqual(MessageBuilder.nameLine(FILE_NAMED, "basic", true), NO_TITLE_PASSAGE)
    TestRunner:assertEqual(MessageBuilder.nameLine({ title = "scan 1", author = "A", title_from_filename = true }, "basic"),
        'Title: none in its metadata (file name "scan 1", not the title) by A', "the author it has is named")
end)

-- Told that a paper, an article or a manual is a book, a model answers that it is
-- none, or that it knows no such book (B973): what the plugin itself writes around
-- a request says "text" and "title", at every Book info level
TestRunner:test("nothing around a request calls the work a book, at any Book info level", function()
    local said = {}
    for _idx, level in ipairs({ "none", "title", "basic", "full" }) do
        for _idx2, work in ipairs({ { title = "T", author = "A", author_clause = " by A" }, FILE_NAMED }) do
            for _idx3, context in ipairs({ "book", "highlight" }) do
                local out = MessageBuilder.build({
                    prompt = { prompt = 'About "{title}"{author_clause}, and {title} once more.\n{book_text_section}\n{spoiler_free_nudge}' },
                    context = context,
                    using_new_format = true,
                    data = {
                        _book_info_level = level, book_metadata = work,
                        book_title = work.title, book_author = work.author,
                        book_title_from_filename = work.title_from_filename,
                        highlighted_text = context == "highlight" and "a passage" or nil,
                        book_text = "words", reading_progress = "42%", spoiler_free = true,
                    },
                })
                TestRunner:assertTrue(out:find("The text so far:", 1, true) ~= nil, "the request is whole: " .. out)
                TestRunner:assertTrue(out:find("at 42% of this text", 1, true) ~= nil, "the reminder too: " .. out)
                -- (the reminder names a textbook as one of the kinds)
                if out:lower():gsub("textbook", ""):find("book", 1, true) then said[#said + 1] = context .. " " .. level .. ": " .. out end
                if level == "none" then
                    TestRunner:assertTrue(out:find("About this text, and this text once more.", 1, true) ~= nil, out)
                end
            end
        end
    end
    TestRunner:assertEqual(#said, 0, table.concat(said, " | "))
end)

TestRunner:test("nobody else writes the line for a model", function()
    -- (an export writes a book line of its own, for the reader)
    local offenders = {}
    local handle = assert(io.popen('grep -rnE "\'(Title: |Book: |From )\\"%s\\"" --include="*.lua" "' .. plugin_dir .. '/koassistant" "'
        .. plugin_dir .. '/main.lua"'))
    for line in handle:lines() do
        if not line:find("/request/message_builder.lua:", 1, true) and not line:find("/chat/export.lua:", 1, true) then
            offenders[#offenders + 1] = line
        end
    end
    handle:close()
    TestRunner:assertEqual(#offenders, 0, "through MessageBuilder.nameLine: " .. table.concat(offenders, " | "))
end)

print("\n  [a typed question]")

-- The Send's own lines, cut from the source: what goes into the message for a
-- question about the whole work, and for one about a passage of it
local function typed(from, to, work, level)
    local parts = {}
    assert(load("local ai_book_metadata, book_info_level, parts, highlighted_text, appendSendPosition = ...\n"
        .. cut(dialogs_src, from, to), "typed"))(work, level, parts, "words", function() end)
    return table.concat(parts, "\n")
end
local function aboutTheWork(work, level)
    return typed("if ai_book_metadata then\n", "table.insert(parts, highlighted_text)\n                            end", work, level)
end
local function aboutAPassage(work, level)
    return typed('if ai_book_metadata and ai_book_metadata.title and book_info_level ~= "none" then\n',
        'table.insert(parts, "")\n                        end', work, level)
end

TestRunner:test("a question about the whole work names a file as a file, as an action does", function()
    TestRunner:assertEqual(aboutTheWork(FILE_NAMED, "basic"), NO_TITLE)
    TestRunner:assertEqual(aboutTheWork({ title = "T", author = "A" }, "basic"), 'Title: "T" by A', "a title as before")
    TestRunner:assertEqual(aboutTheWork({ title = "T", author = "A" }, "title"), 'Title: "T"')
end)

TestRunner:test("a question about a passage does too", function()
    TestRunner:assertEqual(aboutAPassage(FILE_NAMED, "basic"), NO_TITLE_PASSAGE .. "\n")
    TestRunner:assertEqual(aboutAPassage({ title = "T", author = "A" }, "basic"), 'From "T" by A\n', "a title as before")
    TestRunner:assertEqual(aboutAPassage({ title = "T", author = "A" }, "none"), "", "Book info None names nothing")
end)

print("\n  [a chat about a saved result]")

-- Stand-ins this file installs, put back at the end. Taken from
-- launchArtifactChat's own upvalues: the module may hold another table than a
-- fresh require gives.
local function upvalue(fn, name)
    local i = 1
    while true do
        local n, v = debug.getupvalue(fn, i)
        if not n then return nil end
        if n == name then return v end
        i = i + 1
    end
end
local UIManager = upvalue(Dialogs.launchArtifactChat, "UIManager") or require("ui/uimanager")
local BTR = upvalue(Dialogs.launchArtifactChat, "BookToolRunner") or require("koassistant.tools.book_tool_runner")
local SDS = upvalue(Dialogs.launchArtifactChat, "SafeDocSettings") or require("koassistant.storage.doc_settings")
local saved = { show = UIManager.show, queryWith = BTR.queryWith, resolve = SDS.resolve }

-- props: the metadata the book's settings hold; overrides: the reader's own
-- title for the AI
local function resultChat(props, name, overrides)
    local message
    UIManager.show = function() end
    BTR.queryWith = function(_query_fn, messages)
        for _idx, m in ipairs(messages) do
            if m.role == "user" then message = message or m.content end
        end
    end
    local values = { doc_props = props }
    for k, v in pairs(overrides or {}) do values[k] = v end
    SDS.resolve = function()
        return { readSetting = function(_self, key) return values[key] end, has = function(_self, key) return values[key] ~= nil end,
            saveSetting = function() end, flush = function() end, _koa_facade = true }, false
    end
    local cfg = { provider = "ollama", model = "m", provider_settings = {}, features = { trusted_providers = { "ollama" } } }
    Dialogs.launchArtifactChat("Why?", "summary text", "Summary", nil, cfg, nil,
        { file = "/books/2201.11903.pdf", title = name, author = "" }, {})
    return message or ""
end

TestRunner:test("the name its window shows is a file's when the metadata has no title", function()
    local out = resultChat({ authors = nil }, "2201.11903")
    TestRunner:assertTrue(out:find(NO_TITLE_PASSAGE, 1, true) ~= nil, "said to be one: " .. out:sub(1, 200))
    out = resultChat({ title = "T" }, "T")
    TestRunner:assertTrue(out:find('From "T"', 1, true) ~= nil, "a title as before: " .. out:sub(1, 200))
    out = resultChat(nil, "T")
    TestRunner:assertTrue(out:find('From "T"', 1, true) ~= nil, "no metadata at hand: the name as it came")
    local key = require("koassistant.books.book_settings").KEY_AI_TITLE
    out = resultChat({}, "2201.11903", { [key] = "My title" })
    TestRunner:assertTrue(out:find('From "My title"', 1, true) ~= nil, "the reader's own title for the AI is a title: " .. out:sub(1, 200))
end)

UIManager.show, BTR.queryWith, SDS.resolve = saved.show, saved.queryWith, saved.resolve

print("\n  [the metadata a DOI is read from (B996)]")

-- KOReader puts an opened book's metadata into its live settings at once and
-- writes them to disk at the first save or at the close: at a first opening the
-- file has none yet. main.lua's own reader, cut from the source, on a stand-in
-- for an open book whose settings file is still empty.
TestRunner:test("the open book's metadata is read from its live settings, at its first opening too", function()
    local getRawDocProps = assert(load(cut(main_src, "local function getRawDocProps(file)", "\nend\n")
        .. "return getRawDocProps", "getRawDocProps"))()

    local names = { "docsettings", "apps/reader/readerui", "koassistant.storage.doc_settings" }
    local before = {}
    for _idx, name in ipairs(names) do before[name] = package.loaded[name] end
    local function settings(data)
        return { data = data, readSetting = function(self, key) return self.data[key] end,
            has = function(self, key) return self.data[key] ~= nil end,
            saveSetting = function(self, key, v) self.data[key] = v end, flush = function() end }
    end
    local opened = {}
    package.loaded["docsettings"] = { open = function(_self, path)
        opened[#opened + 1] = path
        return settings(path == "/books/closed.epub" and { doc_props = { identifiers = "doi:10.1000/closed" } } or {})
    end }
    package.loaded["apps/reader/readerui"] = { instance = {
        document = { file = "/books/open.epub" },
        doc_settings = settings({ doc_props = { identifiers = "doi:10.1000/open" } }),
    } }
    package.loaded["koassistant.storage.doc_settings"] = nil
    local ok, err = pcall(function()
        local props = getRawDocProps("/books/open.epub")
        TestRunner:assertEqual(props and props.identifiers, "doi:10.1000/open", "the live settings, not the empty file")
        props = getRawDocProps("/books/closed.epub")
        TestRunner:assertEqual(props and props.identifiers, "doi:10.1000/closed", "a closed book's from its file")
        TestRunner:assertEqual(getRawDocProps("/books/never.epub"), nil, "a book that was never opened has none")
        TestRunner:assertEqual(getRawDocProps(nil), nil)
    end)
    for _idx, name in ipairs(names) do package.loaded[name] = before[name] end
    if not ok then error(err, 0) end
end)

return TestRunner:summary()
