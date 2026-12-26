-- The search over saved chats (B724). What is checked:
--   * the words: all of them in one chat, in any order; quotation marks keep
--     words together; what is searched is what the chat's window shows
--   * the work's name helps to find its chats and never finds them alone; the
--     book itself is found by its title
--   * the row: the words around the place, without the marks of Markdown
--   * the way: from every list to the box, the results (a list of chats like
--     the others), a chat of them changed, renamed or deleted, a book's own
--     list and back, nothing found, a cancel, a chat picked to attach
--   * the window of a found chat opens at the words
--
-- Run: lua tests/unit/test_chat_search.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
end
setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

local ChatSearch = require("koassistant.chat.chat_search")
local withLists = require("chat_lists").with
local Recorder = require("ui_recorder")

local function eq(actual, expected, message) TestRunner:assertEqual(actual, expected, message) end
local function yes(value, message) TestRunner:assertTrue(value and true or false, message) end

-- A chat: { id, title, time, questions and answers in turn, … }
local function chat(o)
    local messages = { { role = "user", is_context = true, content = o.hidden or "The text of the book: a lighthouse." } }
    for i, text in ipairs(o.said or { "Who rings it?", "The keeper does." }) do
        messages[#messages + 1] = { role = i % 2 == 1 and "user" or "assistant", content = text }
    end
    return {
        id = o.id or "c1", title = o.title or "A chat", timestamp = o.time or 100, messages = messages,
        tags = o.tags, starred = o.starred, model = "m", launched_from = o.launched_from,
        original_highlighted_text = o.passage, book_title = o.book_title, book_author = o.book_author,
        launch_context = o.launch_context,
    }
end

-- The row's words of a chat for what was typed; false when it is not found
local function line(typed, o) return ChatSearch.matcher(typed)(chat(o)) or false end

-- ── The words ───────────────────────────────────────────────────────────────

print("\n  -- The words --")

TestRunner:test("what is typed becomes words, and what stands in quotation marks one of them", function()
    local function words(typed) return table.concat(ChatSearch.words(typed), "|") end
    eq(words("harbour bell"), "harbour|bell")
    eq(words("  harbour   bell "), "harbour|bell")
    eq(words('the "harbour bell" rings'), "the|harbour bell|rings")
    eq(words("\u{201C}harbour bell\u{201D} rings"), "harbour bell|rings", "typeset marks")
    eq(words("\u{201E}harbour bell\u{201C} \u{00AB}at noon\u{00BB}"), "harbour bell|at noon")
    eq(words('5" of snow'), "5|of|snow", "one mark alone counts for nothing")
    eq(words('"" "  " a'), "a", "nothing between two marks")
    eq(words("**bold** `code`"), "bold|code")
    eq(words("") .. words("   ") .. words('"') .. words(nil), "")
    eq(ChatSearch.matcher("  "), nil, "nothing typed: no search")
end)

TestRunner:test("a chat is found by all of its words, in any order, wherever each stands", function()
    local said = { "Who rings the bell?", "The keeper rings it.", "And at night?", "Nobody. The harbour sleeps." }
    yes(line("bell", { said = said }))
    yes(line("HARBOUR bell", { said = said }), "the last answer and the first question")
    yes(line("harb", { said = said }), "a part of a word")
    eq(line("harbour drum", { said = said }), false, "one of them is not there")
    yes(line('"keeper rings"', { said = said }))
    eq(line('"rings keeper"', { said = said }), false, "side by side, in that order")
    yes(line("keeper's", { said = { "The keeper\u{2019}s bell?", "Yes." } }), "a typeset apostrophe")
end)

TestRunner:test("title, tags and passage are searched; what a message carried along unseen is not", function()
    yes(line("lamp", { title = "Explain: the lamp" }))
    yes(line("later", { tags = { "Later", "maps" } }))
    yes(line("tide", { passage = "The tide had turned." }))
    eq(line("lighthouse", {}), false, "the book's text that went along")
    eq(line("anything", { said = {} }), false)
    yes(line("lamp", { title = "The lamp", said = {} }), "a chat with no answer yet")
end)

TestRunner:test("the work's name helps to find its chats and never finds them alone", function()
    local bell = { book_title = "The Harbour", book_author = "A. Writer", said = { "Who rings the bell?", "Nobody." } }
    local sea = { book_title = "The Harbour", book_author = "A. Writer", said = { "Is the harbour deep?", "Yes." } }
    yes(line("harbour bell", bell), "the book and what the chat is about")
    yes(line("writer bell", bell), "its author too")
    eq(line("harbour", bell), false, "the name alone would find every chat of the book")
    eq(line("the harbour", bell), false, "though the chat has \"the\"")
    yes(line("harbour", sea), "the chat speaks of one")
    -- where a chat keeps the name in other places
    yes(line("harbour bell", { launch_context = { title = "The Harbour", author = "A. Writer" }, said = bell.said }))
    local whole = { passage = "Title: The Harbour. Author: A. Writer.", said = bell.said }
    yes(line("harbour bell", whole), "a chat about the whole work has its name as the passage")
    eq(line("harbour", whole), false)
end)

TestRunner:test("a book is found by its title or author, the general and the library chats never", function()
    local documents = {
        { path = "__GENERAL_CHATS__", title = "General AI Chats" },
        { path = "/b/1.epub", title = "The Harbour", author = "A. Writer" },
        { path = "/b/2.epub", title = "Another", author = "B. Harbour" },
        { path = "/b/3.epub", title = "Third" },
    }
    local function books(typed)
        local out = {}
        for i, doc in ipairs(ChatSearch.books(typed, documents)) do out[i] = doc.path:match("%d") end
        return table.concat(out, ",")
    end
    eq(books("harbour"), "1,2")
    eq(books("harbour writer"), "1")
    eq(books("third"), "3")
    eq(books("chats") .. books("  "), "")
end)

-- ── The row ─────────────────────────────────────────────────────────────────

print("\n  -- The row --")

TestRunner:test("a row shows the words around the place, the sentence first", function()
    eq(line("bell", { said = { "Who?", "The keeper sleeps. Nobody rings the bell at night. It is late." } }),
        "Nobody rings the bell at night. It is late.")
    eq(line("bell", { said = { "Who?", "The keeper sleeps.\n\nNobody rings the bell.\n\n## At night\n\nIt is late." } }),
        "Nobody rings the bell. At night It is late.", "the paragraphs after it run on")
    -- side by side before apart, all of them in one paragraph before one alone
    eq(line("harbour bell", { said = { "A bell in the harbour?", "The harbour bell is old." } }), "The harbour bell is old.")
    eq(line("harbour bell", { said = { "The harbour?", "A bell in the harbour." } }), "A bell in the harbour.")
    eq(line("deep bell", { said = { "How deep?", "A bell." } }), "How deep?", "in two messages: the first word's place")
end)

TestRunner:test("a place far into a long sentence is still on the row", function()
    local long = string.rep("the keeper walked on along the wall ", 12) .. "until the bell rang and he stopped."
    local shown = line("bell", { said = { "And then?", long } })
    yes(shown:find("bell", 1, true), shown)
    yes(shown:find("^\u{2026} "), "it says that it starts in the middle: " .. shown)
    yes(shown:find("bell", 1, true) < 90, "within the two lines, the book's title ahead of it: " .. shown)
end)

TestRunner:test("the marks of Markdown are not on the row, and a mark inside the words hides nothing", function()
    eq(line("bell", { said = { "Who?", "## The keeper\n\n- **Rings** the *bell* `daily`" } }), "Rings the bell daily")
    eq(line('"harbour bell"', { said = { "Which?", "The **harbour** bell." } }), "The harbour bell.")
    eq(line("bell", { said = { "Which?", "| Name | Use |\n|---|---|\n| The bell | It rings |\n| The lamp | Light |" } }):sub(1, 18),
        "The bell, It rings")
    eq(line("bell", { said = { "Which?", "See [the bell](https://a.example/x) there." } }), "See the bell there.")
    eq(line("bell", { said = { "Which?", "> The bell of the *old* tower." } }), "The bell of the old tower.")
    eq(line("snake_case", { said = { "Which?", "Call snake_case here." } }), "Call snake_case here.", "no mark: a name")
end)

TestRunner:test("found by its title or a tag alone, a row shows how the answer begins", function()
    eq(line("lamp", { title = "The lamp", said = { "What is it?", "**A light** on the wall. It burns." } }), "A light on the wall. It burns.")
    eq(line("lamp", { title = "The lamp", said = { "What is it?" } }), "", "no answer yet: nothing")
end)

-- ── What comes back ─────────────────────────────────────────────────────────

print("\n  -- What comes back --")

TestRunner:test("the newest first, and of each chat only what its row needs", function()
    local store = {
        ["/b/1.epub"] = { chat({ id = "old", time = 10, said = { "A bell?", "Yes." } }), chat({ id = "none", time = 90 }) },
        ["__GENERAL_CHATS__"] = { chat({ id = "new", time = 50, said = { "The bell?", "No." }, starred = true }) },
    }
    local found = ChatSearch.find("bell", function(fn)
        for path, chats in pairs(store) do for _idx, c in ipairs(chats) do fn(c, path) end end
    end)
    eq(#found, 2)
    eq(found[1].chat.id .. found[1].document_path .. found[1].words, "new__GENERAL_CHATS__The bell?")
    eq(found[2].chat.id .. found[2].document_path, "old/b/1.epub")
    eq(found[1].chat.starred, true)
    eq(found[1].chat.messages, nil, "the messages stay where they are")
    eq(#ChatSearch.find("", function() error("nothing typed: no chat is read") end), 0)
end)

-- ── The way, from the box to a chat and back ────────────────────────────────

print("\n  -- The way --")

local HARBOUR, LANTERN = "/books/harbour.epub", "/books/lantern.epub"

-- The chats of three places in memory, with what the lists ask of the manager
local function shelf()
    local m = { store = {
        [HARBOUR] = {
            chat({ id = "h1", time = 300, title = "Who rings", book_title = "The Harbour", said = { "Who rings the bell?", "Nobody." } }),
            chat({ id = "h2", time = 200, title = "Tides", book_title = "The Harbour", said = { "And the tides?", "Low." } }),
        },
        [LANTERN] = {
            chat({ id = "l1", time = 400, title = "A lantern", book_title = "The Lantern Road", said = { "Is there a bell?", "One." } }),
        },
        ["__GENERAL_CHATS__"] = { chat({ id = "g1", time = 100, title = "Bells", said = { "How is a bell cast?", "In sand." } }) },
    }, settled = {} }
    local names = { [HARBOUR] = "The Harbour", [LANTERN] = "The Lantern Road", ["__GENERAL_CHATS__"] = "General AI Chats" }
    function m.getChatsUnified(_m, _ui, path) return m.store[path] or {} end
    function m.getChatById(_m, path, id)
        for _idx, c in ipairs(m.store[path] or {}) do if c.id == id then return c end end
    end
    function m.chatPlaces() return { "__GENERAL_CHATS__", HARBOUR, LANTERN } end
    function m.settlePlaces(_m, places) m.settled[#m.settled + 1] = #places end
    function m.eachChat(_m, fn, places)
        for _idx, path in ipairs(places or m.chatPlaces()) do
            for _jdx, c in ipairs(m.store[path] or {}) do if fn(c, path) then return end end
        end
    end
    function m.getAllDocumentsUnified()
        local out = {}
        for _idx, path in ipairs(m.chatPlaces()) do
            local n = #(m.store[path] or {})
            if n > 0 then
                out[#out + 1] = { path = path, title = names[path], count = n, starred = 0,
                    author = path == HARBOUR and "A. Writer" or nil, last_modified = 1000000000 }
            end
        end
        return out
    end
    function m.deleteAllChatsForDocument(_m, path) m.store[path] = nil end
    function m.waitingNote() return "" end
    return m
end

local function drop(m, path, id)
    for i, c in ipairs(m.store[path]) do if c.id == id then table.remove(m.store[path], i) break end end
end

-- A result of the child process comes through a pipe: plain data alone
local function plain(value)
    if type(value) ~= "table" then
        yes(type(value) ~= "function" and type(value) ~= "userdata", "a " .. type(value) .. " came out of the child")
        return
    end
    for k, v in pairs(value) do plain(k) plain(v) end
end

--- fn(CHD, pages, rec, m, walk): the lists on stand-ins, the child process run at once
local function flow(fn)
    local rec = Recorder.install({ "ui/widget/menu" })
    local Waiting = require("koassistant.ui.waiting")
    local had_run, had_trapper = Waiting.runInSubprocess, package.loaded["ui/trapper"]
    local walk = { completed = true, runs = 0 }
    Waiting.runInSubprocess = function(text, task)
        walk.runs, walk.text = walk.runs + 1, text
        if not walk.completed then return false end
        local result = task()
        plain(result)
        return true, result
    end
    package.loaded["ui/trapper"] = { wrap = function(_self, run) return run() end }
    local ok, err = pcall(withLists, function(CHD, pages) fn(CHD, pages, rec, shelf(), walk) end)
    package.loaded["ui/trapper"], Waiting.runInSubprocess = had_trapper, had_run
    rec:restore()
    if not ok then error(err, 0) end
end

local function rowsOf(page)
    local out = {}
    for i, row in ipairs(page.item_table) do out[i] = row.text end
    return table.concat(out, " | ")
end
local function detail(row)
    local r, d = row.list_row.right, row.list_row.detail
    return (type(d) == "function" and d() or d) .. " @ " .. (type(r) == "function" and r() or r)
end
local function day(t) return os.date("%Y-%m-%d", t) end

local HARBOUR_DOC = { path = HARBOUR, title = "The Harbour" }

TestRunner:test("from the first page: the box asks for words, and what is found is a list of chats like the others", function()
    flow(function(CHD, pages, rec, m, walk)
        CHD:showChatHistoryBrowser(nil, nil, m, {}, nil)
        local first = rec:top()
        eq(first.title_bar_left_icon, "appbar.menu")
        first.onLeftButtonTap()
        rec:tap("Search chats\u{2026}")
        local box = rec:top()
        eq(box.title .. " | " .. table.concat(rec:texts(), " | "), "Search chats | Cancel | Search")
        rec:tap("Search")
        eq(rec:top(), box, "nothing typed: the box stays")
        rec:type("bell")
        rec:tap("Search")
        eq(m.settled[1], 3, "a book whose chats lie elsewhere is brought over before the child reads")
        eq(walk.text, "Searching your chats\u{2026} (tap to cancel)")
        eq(pages[1].title, "Search: bell (3)")
        eq(rowsOf(pages[1]), "A lantern | Who rings | Bells", "the newest first")
        eq(detail(pages[1].item_table[2]), "The Harbour \u{00B7} Who rings the bell? @ " .. day(300))
        eq(pages[1].look, "two_lines")
        eq(rec:top(), pages[1])
        -- the menu of the results: the search again, with the words in it
        pages[1].onLeftButtonTap()
        rec:tap("Search chats\u{2026}")
        eq(rec:top().input, "bell")
        rec:tap("Cancel")
        -- up: the page it was opened from
        pages[1].onReturn()
        eq(rec:top().title, "Chat History")
    end)
end)

TestRunner:test("a book of that name stands first, and its list leads back to what was found", function()
    flow(function(CHD, pages, rec, m)
        m.store[HARBOUR][2].messages[3].content = "The harbour is low."
        local ups = 0
        CHD:showSearch(nil, m, {}, nil, { up = function() ups = ups + 1 end })
        rec:type("harbour")
        rec:tap("Search")
        eq(pages[1].title .. ": " .. rowsOf(pages[1]), "Search: harbour (2): The Harbour | Tides",
            "the book, and the chat that speaks of one")
        eq(detail(pages[1].item_table[1]), "A. Writer \u{00B7} " .. day(1000000000) .. " @ 2 chats")
        pages[1].item_table[1].callback()
        eq(pages[2].title .. ": " .. rowsOf(pages[2]), "Chats: The Harbour: Who rings | Tides")
        -- a chat renamed in the book's own list: the results know it
        m.store[HARBOUR][2].title = "High and low"
        pages[2].onReturn()
        eq(rowsOf(pages[3]), "The Harbour | High and low")
        -- all of the book's chats deleted from its list: back to the results,
        -- which have nothing left and give way to the page before them
        pages[3].item_table[1].callback()
        pages[4].onLeftButtonTap()
        rec:tap("Delete all chats for this book")
        rec:tap(rec:texts()[1])
        eq(m.store[HARBOUR], nil)
        eq(ups .. " " .. #pages, "1 4")
    end)
end)

TestRunner:test("from a book's list: this book or all chats, and Enter keeps to the list", function()
    flow(function(CHD, pages, rec, m)
        CHD:showChatsForDocument(nil, HARBOUR_DOC, m, {}, nil)
        pages[1].page = 3
        pages[1].onLeftButtonTap()
        eq(rec:texts()[1], "Search chats\u{2026}")
        rec:tap("Search chats\u{2026}")
        eq(table.concat(rec:texts(), " | "), "Cancel | All chats | This book")
        yes(rec:top().buttons[1][3].is_enter_default)
        rec:type("bell")
        rec:tap("This book")
        eq(m.settled[1], 1, "one place is read")
        eq(pages[2].title .. ": " .. rowsOf(pages[2]), "Search: bell (1): Who rings")
        eq(detail(pages[2].item_table[1]), "Who rings the bell? @ " .. day(300), "one book's: its name is on no row")
        pages[2].onReturn()
        eq(pages[3].title .. " p" .. pages[3].page, "Chats: The Harbour p3", "back in the list, on its page")
        pages[3].onLeftButtonTap()
        rec:tap("Search chats\u{2026}")
        rec:type("bell")
        rec:tap("All chats")
        eq(pages[4].title, "Search: bell (3)")
    end)
end)

TestRunner:test("a narrowed list is searched as it stands: the starred chats, never the rest of their books", function()
    flow(function(CHD, pages, rec, m)
        function m.getStarredChats() return { { chat = m.store[HARBOUR][2], document_path = HARBOUR } } end
        CHD:showStarredChats(nil, m, {}, nil)
        pages[1].onLeftButtonTap()
        yes(rec:has("Search chats\u{2026}") and rec:has("View by Domain \u{2192}") and rec:has("View by Tag \u{2192}"))
        rec:tap("Search chats\u{2026}")
        rec:type("bell")
        rec:tap("Starred")
        -- the bell is in the other chat of that book
        eq(rec:top().title, "None of these chats has \"bell\".")
        eq(table.concat(rec:texts(), " | "), "Search all chats | Close | Change the words")
        rec:tap("Search all chats")
        eq(pages[2].title, "Search: bell (3)")
    end)
end)

TestRunner:test("nothing found: it says so in words, and the box comes back with what was typed", function()
    flow(function(CHD, pages, rec, m)
        CHD:showSearch(nil, m, {}, nil, { up = function() end })
        rec:type("drum")
        rec:tap("Search")
        eq(rec:top().title, "No saved chat has \"drum\".")
        eq(table.concat(rec:texts(), " | "), "Close | Change the words")
        rec:tap("Change the words")
        eq(rec:top().input, "drum")
        rec:type("bell drum")
        rec:tap("Search")
        eq(rec:top().title, "No saved chat has all of these words: bell drum")
        rec:tap("Close")
        eq(rec:top(), nil)
        eq(#pages, 0)
    end)
end)

TestRunner:test("a cancelled search leaves the page as it is", function()
    flow(function(CHD, pages, rec, m, walk)
        walk.completed = false
        CHD:showChatsForDocument(nil, HARBOUR_DOC, m, {}, nil)
        pages[1].onLeftButtonTap()
        rec:tap("Search chats\u{2026}")
        rec:type("bell")
        rec:tap("This book")
        eq(walk.runs, 1)
        eq(#pages, 1)
        eq(rec:top(), pages[1])
    end)
end)

TestRunner:test("a found chat's menu is the one every list opens; a change of it shows the results again, on the same page", function()
    flow(function(CHD, pages, rec, m)
        local came
        CHD.showChatOptions = function(_self, _ui, path, c, _m, _config, book, _nav, changed, words)
            came = { path = path, id = c.id, book = book.title, changed = changed, words = words }
        end
        local ups = 0
        CHD:showSearch(nil, m, {}, nil, { up = function() ups = ups + 1 end })
        rec:type("bell")
        rec:tap("Search")
        pages[1].page = 2
        pages[1].item_table[2].callback()
        eq(came.path .. " " .. came.id .. " " .. came.book .. " " .. came.words, HARBOUR .. " h1 The Harbour Who rings the bell?",
            "its window opens at these words")
        m.store[HARBOUR][1].title, m.store[HARBOUR][1].starred = "The ringer", true
        came.changed()
        eq(rowsOf(pages[2]) .. " p" .. pages[2].page, "A lantern | \u{2605} The ringer | Bells p2")
        eq(#rec.stack, 1, "the page before it is closed")
        drop(m, HARBOUR, "h1")
        pages[2].item_table[2].callback()
        came.changed()
        eq(pages[3].title .. ": " .. rowsOf(pages[3]), "Search: bell (2): A lantern | Bells")
        -- the last ones deleted: the page the search was opened from
        for _idx, gone in ipairs({ { LANTERN, "l1" }, { "__GENERAL_CHATS__", "g1" } }) do
            pages[#pages].item_table[1].callback()
            drop(m, gone[1], gone[2])
            came.changed()
        end
        eq(ups .. " " .. #pages .. " " .. #rec.stack, "1 4 0")
    end)
end)

TestRunner:test("while a chat is picked to attach, the magnifier opens the box and a found chat is handed over whole", function()
    flow(function(CHD, pages, rec, m)
        local got
        local nav = { select_mode = { on_select = function(attachment) got = attachment end } }
        CHD:showChatHistoryBrowser(nil, nil, m, {}, nav)
        eq(rec:top().title_bar_left_icon, "appbar.search")
        rec:top().onLeftButtonTap()
        rec:type("bell")
        rec:tap("Search")
        eq(pages[1].title_bar_left_icon, "appbar.search", "and here too: words can be added")
        pages[1].item_table[2].callback()
        eq(got.type .. " " .. got.title .. " " .. got.book_title, "chat Who rings The Harbour")
        yes(got.text:find("Nobody.", 1, true), "its answers with it")
        eq(#rec.stack, 0)
    end)
end)

TestRunner:test("a group's chats: its books', the ones started from it or about its books alone, and their search", function()
    local BookGroups = require("koassistant.books.book_groups")
    local byId = BookGroups.byId
    BookGroups.byId = function(id) return id == 7 and { id = 7, name = "The Coast", books = { HARBOUR, "/books/unread.epub" } } or nil end
    local ok, err = pcall(flow, function(CHD, pages, rec, m)
        local function about(id, time, metadata)
            local c = chat({ id = id, title = id, time = time, said = { "A bell in both?", "Yes." } })
            c.metadata = metadata
            return c
        end
        m.store["__LIBRARY_CHATS__"] = {
            about("started here", 250, { group_launch = { id = 7 }, books_info = { { file = LANTERN } } }),
            about("its book", 240, { books_info = { { file = HARBOUR } } }),
            about("one more book", 230, { books_info = { { file = HARBOUR }, { file = LANTERN } } }),
            about("no book", 220, {}),
        }
        local places = m.chatPlaces()
        places[#places + 1] = "__LIBRARY_CHATS__"
        function m.chatPlaces() return places end
        function m.findChats(_m, pass, wanted)
            local out = {}
            m:eachChat(function(c, path) if pass(c, path) then out[#out + 1] = { chat = c, document_path = path } end end, wanted)
            table.sort(out, function(a, b) return a.chat.timestamp > b.chat.timestamp end)
            return out
        end
        CHD:showChatsForGroup(nil, 7, m, {})
        eq(pages[1].title .. ": " .. rowsOf(pages[1]), "Chats: The Coast: Who rings | started here | its book | Tides")
        pages[1].onLeftButtonTap()
        eq(table.concat(rec:texts(), " | "), "Search chats\u{2026}")
        rec:tap("Search chats\u{2026}")
        rec:type("bell")
        rec:tap("These chats")
        eq(pages[2].title .. ": " .. rowsOf(pages[2]), "Search: bell (3): Who rings | started here | its book")
        pages[2].onReturn()
        eq(pages[3].title, "Chats: The Coast")
        pages[3].onReturn()
        eq(rec:top(), nil, "the hub lies under the list")
        m.store = {}
        CHD:showChatsForGroup(nil, 7, m, {})
        eq(rec:top().text, "No saved chats about these books yet.")
        CHD:showChatsForGroup(nil, 8, m, {})
        eq(#pages, 3, "a group that is gone")
    end)
    BookGroups.byId = byId
    if not ok then error(err, 0) end
end)

TestRunner:test("the X-Ray browser's own list is searched as it stands, and its menu deletes nothing", function()
    flow(function(CHD, pages, rec, m)
        m.store[HARBOUR][1].launched_from = "xray_chat"
        CHD:showChatsForDocument(nil, HARBOUR_DOC, m, {}, { filter_launched_from = "xray_chat", list_title = "X-Ray chats", close_on_up = true })
        pages[1].onLeftButtonTap()
        eq(table.concat(rec:texts(), " | "), "Search chats\u{2026}")
        rec:tap("Search chats\u{2026}")
        rec:type("low")
        rec:tap("These chats")
        eq(rec:top().title, "None of these chats has \"low\".", "another chat of the book has it")
    end)
end)

-- ── The window of a found chat ──────────────────────────────────────────────

print("\n  -- The window opens at the words --")

local ChatGPTViewer = require("koassistant.ui.chatgptviewer")

TestRunner:test("the place of a row's words in the chat's text, under its Markdown", function()
    local text = string.rep("The keeper walked on along the wall.\n\n", 20) .. "- **Nobody** rings the *bell* at night.\n\nThe end of it all."
    local place = ChatGPTViewer.placeOf("Nobody rings the bell at night. The end", text)
    yes(place.ratio > 0.85 and place.ratio < 1, tostring(place.ratio))
    eq(table.concat(place.words, " "), "Nobody rings the bell at night The end")
    eq(place.anywhere, true)
    yes(ChatGPTViewer.placeOf("\u{2026} rings the bell at night.", text).ratio > 0.85, "a line that starts in the middle")
    eq(ChatGPTViewer.placeOf("Nobody rings the drum at night.", text), nil, "not in the text: the window opens as it always does")
    eq(ChatGPTViewer.placeOf("", text), nil)
end)

TestRunner:summary()
return TestRunner.failed == 0
