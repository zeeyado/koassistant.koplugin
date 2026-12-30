-- The filter of a list of chats (B724). What is checked:
--   * what a dial offers: the values the list's chats have, with their numbers
--     under the other dials' picks; no pick that can be made ends in an empty
--     list; a dial that could not narrow the list is grey
--   * a light chat (out of a child process) reads as the whole one does
--   * the window: the dials, a pick, the number on the button, Cancel
--   * the way: from a list, from the first page over all chats, from what a
--     search found; the list says what it shows; a chat changed or deleted in
--     it; the search from it; the row that deletes all is not there
--
-- Run: lua tests/unit/test_chat_filter.lua  (or lua tests/run_tests.lua --unit)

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
-- (the rows are read by their words)
local CONFIG = { features = require("plain_words")() }
local TestRunner = require("test_runner"):new()

local ChatFilter = require("koassistant.chat.chat_filter")
local ChatList = require("koassistant.chat.chat_list")
local Lists = require("chat_lists")
local chat, rowsOf, detail, drop = Lists.chat, Lists.rowsOf, Lists.detail, Lists.drop
local HARBOUR, LANTERN, HARBOUR_DOC = Lists.HARBOUR, Lists.LANTERN, Lists.HARBOUR_DOC

local function eq(actual, expected, message) TestRunner:assertEqual(actual, expected, message) end
local function yes(value, message) TestRunner:assertTrue(value and true or false, message) end

local NOW, DAY = 1000 * 86400, 86400
local LONG = { "And then?", "The tide turns.", "And now?", "It is low." }

-- A list of six chats
local function entries()
    local out = {}
    for i, o in ipairs({
        { id = "a", action = "Explain", model = "opus", time = NOW - 2 * DAY, starred = true, tags = { "sea" } },
        { id = "b", action = "Explain", model = "terra", time = NOW - 20 * DAY, said = LONG },
        { id = "c", action = "Recap", model = "opus", time = NOW - 100 * DAY },
        { id = "d", model = "opus", time = NOW - 300 * DAY, said = LONG, tags = { "sea", "night" } },
        { id = "e", model = "haiku", time = NOW - 400 * DAY },
        { id = "f", action = "Explain", model = "opus", time = NOW - 500 * DAY },
    }) do
        out[i] = { chat = chat(o), document_path = "/b.epub" }
    end
    return out
end
local function ids(list)
    local out = {}
    for i, entry in ipairs(list) do out[i] = entry.chat.id end
    return table.concat(out)
end
local function offers(filter, dial, picks)
    local out = {}
    for i, option in ipairs(filter:options(dial, picks or {})) do out[i] = option.text .. " " .. option.count end
    return table.concat(out, ", ")
end

-- ── What a dial offers ──────────────────────────────────────────────────────

print("\n  -- What a dial offers --")

TestRunner:test("what the list's chats have, the most first; times and lengths in their own order", function()
    local filter = ChatFilter.new(entries(), NOW)
    eq(offers(filter, "action"), "Explain 3, Typed question 2, Recap 1")
    eq(offers(filter, "model"), "opus 4, haiku 1, terra 1", "as many: by name")
    eq(offers(filter, "date"), "Last 7 days 1, Last 30 days 2, Last 12 months 4, More than 30 days ago 4, "
        .. "More than 6 months ago 3, More than a year ago 2")
    eq(offers(filter, "length"), "One answer 4, Two or more answers 2")
    eq(offers(filter, "star"), "Yes 1, No 5")
    eq(offers(filter, "tag"), "None 4, #sea 2, #night 1")
end)

TestRunner:test("the picks of the other dials count, a dial's own does not", function()
    local filter = ChatFilter.new(entries(), NOW)
    eq(offers(filter, "model", { action = "Explain" }), "opus 2, terra 1")
    eq(offers(filter, "action", { action = "Explain" }), "Explain 3, Typed question 2, Recap 1", "another action can be picked")
    eq(offers(filter, "tag", { action = "", length = "more" }), "#night 1, #sea 1")
    eq(ids(filter:left({})), "abcdef", "the list's own order")
    eq(ids(filter:left({ action = "Explain", model = "opus" })), "af")
    eq(ids(filter:left({ date = "over182" })), "def")
    eq(ids(filter:left({ date = "in30", star = "no" })), "b")
    eq(ids(filter:left({ tag = "" })), "bcef")
end)

TestRunner:test("no pick that is offered leaves an empty list, and each leaves as many chats as it says", function()
    local filter = ChatFilter.new(entries(), NOW)
    local dials = { "action", "model", "date", "length", "star", "tag" }
    local walked = 0
    local function walk(picks, from)
        for i = from, #dials do
            for _idx, option in ipairs(filter:options(dials[i], picks)) do
                picks[dials[i]] = option.value
                eq(#filter:left(picks), option.count)
                yes(option.count > 0)
                walked = walked + 1
                walk(picks, i + 1)
                picks[dials[i]] = nil
            end
        end
    end
    walk({}, 1)
    yes(walked > 100, tostring(walked))
end)

TestRunner:test("a dial that could not narrow the list says so", function()
    local filter = ChatFilter.new(entries(), NOW)
    for _idx, id in ipairs({ "action", "model", "date", "length", "star", "tag" }) do yes(filter:narrows(id), id) end
    local two = { { chat = chat({ time = NOW, action = "Recap" }) }, { chat = chat({ time = NOW, action = "Recap" }) } }
    filter = ChatFilter.new(two, NOW)
    for _idx, id in ipairs({ "action", "model", "date", "length", "star", "tag" }) do eq(filter:narrows(id), false, id) end
    two[2].chat.starred = true
    yes(ChatFilter.new(two, NOW):narrows("star"))
    -- a chat with no answer belongs to no model
    two[2].chat = chat({ time = NOW, said = { "Hello?" } })
    filter = ChatFilter.new(two, NOW)
    eq(offers(filter, "model"), "m 1")
    yes(filter:narrows("model"))
    eq(offers(filter, "length"), "One answer 2")
end)

TestRunner:test("the page's line names each pick, also where the dial said its name", function()
    eq(ChatFilter.line({}), nil)
    eq(ChatFilter.line({ tag = "sea", action = "Explain", star = "no", date = "over365", length = "one", model = "opus" }),
        "Explain \u{00B7} opus \u{00B7} More than a year ago \u{00B7} One answer \u{00B7} Not starred \u{00B7} #sea")
    eq(ChatFilter.line({ action = "", star = "yes", tag = "" }), "Typed question \u{00B7} Starred \u{00B7} No tag")
end)

TestRunner:test("a light chat reads as the whole one: its row and every dial", function()
    local whole, light = entries(), {}
    whole[2].chat.messages[3]._debug_info = { model = "older", provider = "p" }
    for i, entry in ipairs(whole) do
        light[i] = { chat = ChatList.light(entry.chat), document_path = entry.document_path }
        eq(light[i].chat.messages, nil)
        eq(detail(ChatList.row(light[i].chat, { document_path = entry.document_path })),
            detail(ChatList.row(entry.chat, { document_path = entry.document_path })))
        eq(ChatList.row(light[i].chat).text, ChatList.row(entry.chat).text)
    end
    local a, b = ChatFilter.new(whole, NOW), ChatFilter.new(light, NOW)
    for _idx, id in ipairs({ "action", "model", "date", "length", "star", "tag" }) do eq(offers(b, id), offers(a, id)) end
    eq(detail(ChatList.row(light[2].chat)):match("terra, older @ 4$"), "terra, older @ 4")
end)

-- ── The window ──────────────────────────────────────────────────────────────

print("\n  -- The window --")

-- The plugin as the window sees it: a dial's list is handed over, and a pick
-- closes it and draws the window again
local function pluginOf()
    local plugin = {}
    function plugin.showQuickSettingsPopup(_self, title, rows, close_on_select, on_close, anchor)
        yes(close_on_select == true and type(anchor) == "function", "a pick closes the list, which hangs from its dial")
        plugin.list = { title = title, texts = {} }
        for i, row in ipairs(rows) do
            plugin.list.texts[i] = (row.checked_func() and "\u{2713} " or "") .. row.text
        end
        function plugin.pick(text)
            for _idx, row in ipairs(rows) do
                if row.text == text then row.callback() on_close() return end
            end
            error("no row \"" .. text .. "\" in " .. table.concat(plugin.list.texts, " | "), 0)
        end
    end
    return plugin
end
local function dials(rec)
    local out = {}
    for _idx, row in ipairs(rec:top().buttons) do
        for _jdx, button in ipairs(row) do
            out[#out + 1] = (button.enabled == false and "(" .. button.text .. ")" or button.text)
        end
    end
    return table.concat(out, " | ")
end

TestRunner:test("six dials, a pick shows at once, and the button says how many chats are left", function()
    Lists.flow(function(_CHD, _pages, rec)
        local plugin, came = pluginOf(), nil
        ChatFilter.show(plugin, ChatFilter.new(entries(), NOW), {}, function(picks) came = picks end)
        eq(rec:top().title, "Filter chats")
        eq(dials(rec), "Action: Any \u{25BE} | Model: Any \u{25BE} | Date: Any \u{25BE} | Length: Any \u{25BE} | "
            .. "Starred: Any \u{25BE} | Tag: Any \u{25BE} | Cancel | Show 6 chats")
        rec:tap("Action: Any \u{25BE}")
        eq(plugin.list.title .. ": " .. table.concat(plugin.list.texts, " | "),
            "Action: \u{2713} Any | Explain (3) | Typed question (2) | Recap (1)")
        plugin.pick("Explain (3)")
        rec:tap("Length: Any \u{25BE}")
        eq(table.concat(plugin.list.texts, " | "), "\u{2713} Any | One answer (2) | Two or more answers (1)")
        plugin.pick("Two or more answers (1)")
        eq(dials(rec), "Action: Explain \u{25BE} | Model: Any \u{25BE} | Date: Any \u{25BE} | Length: Two or more answers \u{25BE} | "
            .. "Starred: Any \u{25BE} | Tag: Any \u{25BE} | Cancel | Show 1 chat")
        eq(#rec.stack, 1, "one window, drawn again")
        rec:tap("Length: Two or more answers \u{25BE}")
        eq(plugin.list.texts[3], "\u{2713} Two or more answers (1)")
        plugin.pick("Any")
        rec:tap("Show 3 chats")
        eq(came.action, "Explain")
        eq(came.length, nil)
        eq(#rec.stack, 0)
    end)
end)

TestRunner:test("Cancel changes nothing, a dial with nothing to choose is grey, a long value is cut on it", function()
    Lists.flow(function(_CHD, _pages, rec)
        local plugin, came = pluginOf(), false
        local list = {
            { chat = chat({ id = "1", time = NOW, action = "A very long name for an action" }) },
            { chat = chat({ id = "2", time = NOW }) },
        }
        local picks = { action = "A very long name for an action" }
        ChatFilter.show(plugin, ChatFilter.new(list, NOW), picks, function() came = true end)
        eq(dials(rec), "Action: A very long name for a\u{2026} \u{25BE} | (Model: Any \u{25BE}) | (Date: Any \u{25BE}) | "
            .. "(Length: Any \u{25BE}) | (Starred: Any \u{25BE}) | (Tag: Any \u{25BE}) | Cancel | Show 1 chat")
        rec:tap(rec:texts()[1])
        plugin.pick("Any")
        rec:tap("Cancel")
        eq(picks.action, "A very long name for an action", "the caller's own table is as it was")
        eq(came, false)
        eq(#rec.stack, 0)
    end)
end)

-- ── The way ─────────────────────────────────────────────────────────────────

print("\n  -- The way --")

-- fn(CHD, pages, rec, m, plugin, ui, came, walk): the shelf's Harbour chats
-- have three, two of them with one answer; came = what a tapped chat's menu
-- was handed
local function flow(fn)
    Lists.flow(function(CHD, pages, rec, m, walk)
        local now = os.time()
        for _path, chats in pairs(m.store) do for i, c in ipairs(chats) do c.timestamp = now - i * 60 end end
        table.insert(m.store[HARBOUR], chat({ id = "h3", title = "The long one", time = now - 400 * DAY, said = LONG,
            action = "Recap", book_title = "The Harbour" }))
        local plugin, came = pluginOf(), {}
        CHD.showChatOptions = function(_self, _ui, path, c, _m, _config, _book, _nav, changed)
            came.id, came.path, came.changed = c.id, path, changed
        end
        fn(CHD, pages, rec, m, plugin, { koassistant = plugin }, came, walk)
    end)
end

TestRunner:test("from a book's list: the page says what it shows, and the way back to all of them is in the menu", function()
    flow(function(CHD, pages, rec, m, plugin, ui, came)
        CHD:showChatsForDocument(ui, HARBOUR_DOC, m, CONFIG, nil)
        eq(pages[1].title .. " / " .. pages[1].subtitle, "Chats (3) / The Harbour", "whose chats they are")
        pages[1].onLeftButtonTap()
        eq(table.concat(rec:texts(), " | "), "Search chats\u{2026} | Filter chats\u{2026} | Delete all chats for this book")
        rec:tap("Filter chats\u{2026}")
        rec:tap("Length: Any \u{25BE}")
        plugin.pick("One answer (2)")
        rec:tap("Show 2 chats")
        eq(pages[2].title .. " / " .. pages[2].subtitle .. ": " .. rowsOf(pages[2]),
            "Chats (3) / One answer (2 of 3) \u{00B7} The Harbour: Who rings | Tides")
        eq(#rec.stack, 1, "in the list's place")
        -- the menu: no row that would delete the ones out of sight too
        pages[2].onLeftButtonTap()
        eq(table.concat(rec:texts(), " | "), "Search chats\u{2026} | Filter chats\u{2026} | Show all 3 chats")
        -- the search from here keeps to what is shown
        rec:tap("Search chats\u{2026}")
        eq(table.concat(rec:texts(), " | "), "Cancel | All chats | These chats")
        rec:type("tide")
        rec:tap("These chats")
        eq(rowsOf(pages[3]), "Tides", "the long one has the word too")
        pages[3].onReturn()
        eq(pages[4].subtitle, "One answer (2 of 3) \u{00B7} The Harbour", "the way back is the filtered list")
        -- a chat of it renamed: the same list, on its page
        pages[4].page = 3
        pages[4].item_table[1].callback()
        m.store[HARBOUR][1].title = "The ringer"
        came.changed()
        eq(rowsOf(pages[5]) .. " p" .. pages[5].page .. " / " .. pages[5].subtitle, "The ringer | Tides p3 / One answer (2 of 3) \u{00B7} The Harbour")
        pages[5].onLeftButtonTap()
        rec:tap("Show all 3 chats")
        eq(rowsOf(pages[6]) .. " / " .. pages[6].subtitle, "The ringer | Tides | The long one / The Harbour")
        pages[6].item_table[1].callback()
        came.changed()
        eq(pages[7].subtitle, "The Harbour", "and all of them it stays")
        -- the arrow leads where it led
        pages[7].onReturn()
        eq(rec:top().title, "Chat History")
    end)
end)

TestRunner:test("the last chat a filter shows is deleted: all the others are there, and it is said", function()
    flow(function(CHD, pages, rec, m, plugin, ui, came)
        CHD:showChatsForDocument(ui, HARBOUR_DOC, m, CONFIG, nil)
        pages[1].onLeftButtonTap()
        rec:tap("Filter chats\u{2026}")
        rec:tap("Date: Any \u{25BE}")
        plugin.pick("More than a year ago (1)")
        rec:tap("Show 1 chat")
        eq(rowsOf(pages[2]), "The long one")
        pages[2].item_table[1].callback()
        eq(came.id, "h3")
        drop(m, HARBOUR, "h3")
        came.changed()
        eq(rowsOf(pages[3]) .. " / " .. pages[3].subtitle, "Who rings | Tides / The Harbour")
        local said
        for _idx, w in ipairs(rec.shown or rec.stack) do said = said or (w.text and w.text:find("The filter shows no chat any more", 1, true)) end
        yes(said, "a notice")
    end)
end)

TestRunner:test("from the first page: every chat there is, read in a child process, and back", function()
    flow(function(CHD, pages, rec, m, plugin, ui, came, walk)
        CHD:showChatHistoryBrowser(ui, nil, m, CONFIG, nil)
        rec:top().onLeftButtonTap()
        rec:tap("Filter chats\u{2026}")
        eq(walk.runs .. " " .. walk.text, "1 Reading your chats\u{2026} (tap to cancel)")
        eq(m.settled[1], 3, "a book whose chats lie elsewhere is brought over before the child reads")
        eq(#pages, 0, "the window stands over the first page")
        rec:tap("Show 5 chats")
        eq(pages[1].title .. " / " .. tostring(pages[1].subtitle), "All chats (5) / nil")
        yes(detail(pages[1].item_table[5]):find("The Harbour \u{00B7} m @ 4", 1, true), "each row names its book")
        pages[1].onLeftButtonTap()
        rec:tap("Filter chats\u{2026}")
        rec:tap("Action: Any \u{25BE}")
        eq(table.concat(plugin.list.texts, " | "), "\u{2713} Any | Typed question (4) | Recap (1)")
        plugin.pick("Typed question (4)")
        rec:tap("Show 4 chats")
        eq(walk.runs, 1, "nothing is read again")
        eq(pages[2].subtitle, "Typed question (4 of 5)")
        -- one of them deleted from here: read anew in its place alone
        for _idx, row in ipairs(pages[2].item_table) do if row.text == "A lantern" then row.callback() end end
        eq(came.path, LANTERN)
        m.store[LANTERN] = {}
        came.changed()
        eq(pages[3].title .. " / " .. pages[3].subtitle, "All chats (4) / Typed question (3 of 4)")
        eq(walk.runs, 1)
        -- the search from it: these, or all
        pages[3].onLeftButtonTap()
        rec:tap("Search chats\u{2026}")
        eq(table.concat(rec:texts(), " | "), "Cancel | All chats | These chats")
        rec:tap("Cancel")
        pages[3].onLeftButtonTap()
        rec:tap("Show all 4 chats")
        pages[4].onLeftButtonTap()
        rec:tap("Search chats\u{2026}")
        eq(table.concat(rec:texts(), " | "), "Cancel | Search", "nothing narrows the list: one button")
        rec:tap("Cancel")
        pages[4].onReturn()
        eq(rec:top().title, "Chat History")
    end)
end)

TestRunner:test("a wait that is ended, and a window that is cancelled, leave the first page as it is", function()
    flow(function(CHD, pages, rec, m, _plugin, ui, _came, walk)
        CHD:showChatHistoryBrowser(ui, nil, m, CONFIG, nil)
        local first = rec:top()
        walk.completed = false
        first.onLeftButtonTap()
        rec:tap("Filter chats\u{2026}")
        eq(rec:top(), first)
        walk.completed = true
        first.onLeftButtonTap()
        rec:tap("Filter chats\u{2026}")
        rec:tap("Cancel")
        eq(rec:top(), first)
        eq(#pages, 0)
    end)
end)

TestRunner:test("what a search found can be filtered; the books on top are no chats and stay away then", function()
    flow(function(CHD, pages, rec, m, plugin, ui)
        m.store[HARBOUR][2].messages[3].content = "The harbour is low."
        m.store[LANTERN][1].messages[3].content = "By the harbour."
        m.store[LANTERN][1].starred = true
        CHD:showSearch(ui, m, CONFIG, nil, { up = function() end })
        rec:type("harbour")
        rec:tap("Search")
        eq(pages[1].title .. " / " .. pages[1].subtitle .. ": " .. rowsOf(pages[1]),
            "Search results (3) / Query: harbour: The Harbour | \u{2605} A lantern | Tides")
        pages[1].onLeftButtonTap()
        rec:tap("Filter chats\u{2026}")
        rec:tap("Starred: Any \u{25BE}")
        plugin.pick("No (1)")
        rec:tap("Show 1 chat")
        eq(pages[2].subtitle .. ": " .. rowsOf(pages[2]), "Not starred (1 of 2) \u{00B7} Query: harbour: Tides")
        eq(pages[2].look, "two_lines")
        pages[2].onLeftButtonTap()
        rec:tap("Show all 2 chats")
        eq(rowsOf(pages[3]), "The Harbour | \u{2605} A lantern | Tides")
    end)
end)

TestRunner:test("a chat that was deleted meanwhile: a tap on its row says so, and the list is there without it", function()
    Lists.flow(function(CHD, pages, rec, m)
        local ui = { koassistant = pluginOf() }
        CHD:showChatHistoryBrowser(ui, nil, m, CONFIG, nil)
        rec:top().onLeftButtonTap()
        rec:tap("Filter chats\u{2026}")
        rec:tap("Show 4 chats")
        eq(rowsOf(pages[1]), "A lantern | Who rings | Tides | Bells")
        drop(m, HARBOUR, "h1")
        pages[1].item_table[2].callback()
        eq(pages[2].title .. ": " .. rowsOf(pages[2]), "All chats (3): A lantern | Tides | Bells")
        local said
        for _idx, w in ipairs(rec.stack) do said = said or w.text end
        eq(said, "This chat is no longer there.")
        eq(#pages, 2, "no menu, and one new page")
    end)
end)

TestRunner:test("a list of one chat has nothing to filter", function()
    flow(function(CHD, pages, rec, m, _plugin, ui)
        CHD:showChatsForDocument(ui, { path = LANTERN, title = "The Lantern Road" }, m, CONFIG, nil)
        pages[1].onLeftButtonTap()
        eq(rec:top().buttons[2][1].text, "Filter chats\u{2026}")
        eq(rec:top().buttons[2][1].enabled, false)
    end)
end)

TestRunner:summary()
return TestRunner.failed == 0
