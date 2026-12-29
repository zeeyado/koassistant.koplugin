--[[
The X-Ray of a whole group (B1056), on KOReader's own widgets: the page the
Group Hub opens, with everybody and everything of a series' books so far, or
of a project's. How entries are joined and which books are in it, on
stand-ins: tests/unit/test_series_xray.lua.

  1. The hub: the row that opens it stands first, and each book's row says how
     far its X-Ray goes (a row of an older index once it was looked at).
  2. From the third book, open: the first three are in it, its list of people
     says who is in which, an entry's page has a block for each book.
  3. ◀ ▶ and the end of a page walk the list; ← leads back one level, to the
     page of the list the reader was on.
  4. A book's own X-Ray opened from an entry's page, on that entry; closing it
     comes back to the page, which says what was changed there.
  5. Where each book stands; what happens, book by book, the chapter in bold
     and the event under it (B1158); the search, by a name, another name and a
     text.
  6. The screen turned: the same level, its rows as many as fit.
  7. From the first book, with the rest unread: that book alone, the second
     offered by its title and nothing else; a search that finds nothing offers it
     too; asked, then in, for this visit.
  8. A project, from the file browser: both books, with no order between them;
     a plain list has no such page.
  9. How the lists look, changed from the page's menu.
 10. Words selected on an entry's page: they go alone, never what the other
     books say there. Another book opened over the page.
 11. A project of books made here: none with an X-Ray yet; five with one, read
     after a word that says so, and one without, named in a row; the only X-Ray
     that has a kind deleted from its own window, with that kind's list and
     entry under it.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Screen, UIManager = S.Screen, S.UIManager
local ActionCache = require("koassistant.artifacts.action_cache")
local BookGroups = require("koassistant.books.book_groups")
local GroupPage = require("koassistant.books.group_page")
local SeriesPage = require("koassistant.books.series_page")
local XrayBrowser = require("koassistant.xray.xray_browser")

local V1, V3 = S.book("Mock Series 1"), S.book("Mock Series 3")
local function groupNamed(name)
    for _idx, g in ipairs(BookGroups.all()) do if g.name == name then return g end end
end
local SERIES, PROJECT, SHELF = groupNamed("Mock Series"), groupNamed("Mock Project"), groupNamed("Mock Shelf")

-- ── Reading the screen ──────────────────────────────────────────────────────
local function rowOf(menu, head)
    for _idx, it in ipairs(menu and menu.item_table or {}) do
        if it.text:find(head, 1, true) == 1 then return it end
    end
end
local function endOf(menu, head)
    local row = rowOf(menu, head)
    return row and (row.list_row and row.list_row.right or row.mandatory)
end
local function list() return SeriesPage._menu end
local function title() return list().title_bar.title_widget and list().title_bar.title_widget.text or list().title_bar.title end
local function under() return list().title_bar.subtitle_widget and list().title_bar.subtitle_widget.text end
-- the page of text on top (nil when something else is)
local function page()
    local top = S.top()
    return type(top) == "table" and top.full_page and top or nil
end
local function has(text) return page() ~= nil and page().text:find(text, 1, true) ~= nil end
local function back() list():onReturn() S.settle() UIManager:forceRePaint() end
-- a finger on the page an HTML widget shows: from one word to another, held
local function gesture(kind, x, y)
    UIManager:sendEvent(Event:new("Gesture", { ges = kind,
        pos = Geom:new{ x = x, y = y, w = 0, h = 0 }, time = require("ui/time").now() }))
    S.settle(1)
end
local function selectWords(html, from, to)
    local at = {}
    local shown = html.document:openPage(html.page_number)
    local lines = shown:getPageText()
    shown:close()
    for _idx, line in ipairs(lines) do
        for _j, w in ipairs(line) do
            if type(w) == "table" and w.word and not at[w.word] then
                at[w.word] = { html.dimen.x + math.floor((w.x0 + w.x1) / 2), html.dimen.y + math.floor((w.y0 + w.y1) / 2) }
            end
        end
    end
    assert(at[from] and at[to], "not on the page: " .. from .. ", " .. to)
    gesture("hold", at[from][1], at[from][2])
    gesture("hold_pan", at[to][1], at[to][2])
    gesture("hold_release", at[to][1], at[to][2])
    S.settle()
    UIManager:forceRePaint()
end
-- the messages shown while `fn` runs
local function messagesOf(fn)
    local told, show = {}, UIManager.show
    UIManager.show = function(self, widget, ...)
        if type(widget) == "table" and widget.text and not widget.item_table and not widget.full_page then
            told[#told + 1] = widget.text
        end
        return show(self, widget, ...)
    end
    fn()
    UIManager.show = show
    return table.concat(told, "\n--\n")
end
local function hub(id, front)
    GroupPage.show({ group_id = id, plugin = S.plugin, ui = S.plugin.ui, front = front })
    S.settle(4)
    UIManager:forceRePaint()
end

-- ── 1. The hub ──────────────────────────────────────────────────────────────
local ui = S.open("Mock Series 3")
do
    -- (an event of the first book says where it stands and what it means)
    local first, meta = ActionCache.getXrayCache(V1), {}
    for k, v in pairs(first) do meta[k] = v end
    meta.result = nil
    ActionCache.setXrayCache(V1, (first.result:gsub('{"event": "Tamsin finds the cracked lens"}',
        '{"event": "Tamsin finds the cracked lens", "chapter": "2. Glass", "significance": "The light has a flaw."}')),
        first.progress_decimal, meta)
end
-- (one row of the index is from before it kept how far an X-Ray goes)
G_reader_settings:readSetting("koassistant_artifact_index")[V1] = { modified = 1, count = 1 }
hub(SERIES.id)
local rows = GroupPage._menu.item_table
S.check(rows[1].text == "Series X-Ray…", "the hub's first row: " .. rows[1].text)
S.check(rows[2].text == "Series Chat/Action…" and rows[3].text == "Chat History…" and rows[4].text:find("Group Settings", 1, true),
    "then the chat, the saved chats and the settings: " .. rows[2].text .. " | " .. rows[3].text .. " | " .. rows[4].text)
S.check(endOf(GroupPage._menu, "1. ") == "X-Ray", "a whole book's X-Ray, learned a moment later: "
    .. tostring(endOf(GroupPage._menu, "1. ")))
S.check(endOf(GroupPage._menu, "2. ") == "X-Ray", "and of a book whose results the index did not know: "
    .. tostring(endOf(GroupPage._menu, "2. ")))
S.check(endOf(GroupPage._menu, "3. ") == "open · X-Ray 40%", "the open one's: " .. tostring(endOf(GroupPage._menu, "3. ")))
S.check(endOf(GroupPage._menu, "4. ") == nil, "a book without one says nothing")
S.shot("1_hub")

-- ── 2. The first level, a list of people, an entry ──────────────────────────
S.tap("Series X-Ray…")
S.check(list() and title() == "Mock Series", "the page is up: " .. tostring(list() and title()))
S.check(under() == "Series X-Ray · Books 1–3 of 4", "and says which books are in it: " .. tostring(under()))
S.shot("2_root")
local cast = tonumber(endOf(list(), "Cast"))
S.tap("Cast")
S.check(title() == "Cast (" .. cast .. ")" and under() == "Mock Series · Series X-Ray", title() .. " / " .. tostring(under()))
S.check(list().item_table[1].text == "Tamsin Vael" and endOf(list(), "Tamsin Vael") == "Books 1–3",
    "who is in every book comes first: " .. list().item_table[1].text)
S.shot("3_cast")
S.tap("Tamsin Vael")
S.check(S.pageName() == "Tamsin Vael" and page().title:find("Cast · 1 of " .. cast, 1, true), page().title)
S.check(has("Book 1 · ") and has("Book 2 · ") and has("(40%)"), "a block for each book, and how far the third goes")
S.shot("4_entry")

-- ── 3. Walking the list ─────────────────────────────────────────────────────
S.tap("▶")
local second = S.pageName()
S.check(second == list().item_table[2].text, "▶ shows the next one: " .. second)
S.tap("◀")
S.check(S.pageName() == "Tamsin Vael", "◀ the one before")
S.tap({ "^← Cast" })
S.check(S.top() == list() and title():find("Cast", 1, true) == 1, "← leads to the list")
list():onNextPage()
S.settle()
local at = list().page
S.tap(list().item_table[(at - 1) * list().perpage + 1].text)
S.tap({ "^← Cast" })
S.check(at == 2 and list().page == at, "to the page of it the reader was on: " .. list().page)
back()
S.check(title() == "Mock Series", "and one level up from there")

-- ── 4. A book's own X-Ray ───────────────────────────────────────────────────
S.tap("Cast")
S.tap("Tamsin Vael")
S.tap("Open in a book's X-Ray…")
S.shot("5_open_in")
S.tap({ "^Book 1 · " })
S.check(XrayBrowser.menu and XrayBrowser.metadata.book_file == V1 and page() ~= SeriesPage._window
    and S.pageName():find("Tamsin Vael", 1, true) == 1, "the first book's X-Ray is up, on the same entry: " .. page().title)
S.shot("6_in_book_1")
-- what a reader changes there
ActionCache.addUserAlias(V1, "Tamsin Vael", "the Lamplighter")
page():onClose()
UIManager:close(XrayBrowser.menu)
S.settle()
UIManager:forceRePaint()
S.settle()
S.check(page() and page() == SeriesPage._window and S.pageName() == "Tamsin Vael", "closed: the page is back")
S.check(has("the Lamplighter"), "with the name that was added there")
S.tap({ "^← Cast" })
back()

-- ── 5. Where each book stands, and the search ───────────────────────────────
S.tap("Current State")
S.check(has("Book 1 · ") and has("Book 3 · "), "each book's state under its name")
S.shot("7_current_state")
S.tap({ "^← Series" })
S.tap("Story Arc")
S.check(list().item_table[1].text:find("Book 1 · ", 1, true) == 1 and rowOf(list(), "Book 3 · "),
    "what happens, book by book: " .. list().item_table[1].text)
local event, bare = list().item_table[2], list().item_table[3]
S.check(event.text == "2. Glass" and event.list_row.detail == "Tamsin finds the cracked lens" and event.list_row.right == nil,
    "an event's chapter, and the event under it: " .. event.text .. " / " .. tostring(event.list_row.detail))
S.check(bare.text == "Cass hides the tide ledger", "one that names no chapter goes by the event: " .. bare.text)
S.check(list().list_rows_look == "two_lines", "in rows of two lines (" .. tostring(list().list_rows_look) .. ")")
S.shot("8_story_arc")
S.tap(list().item_table[2].text)
S.check(page() and page().title:find("Story Arc · 1 of", 1, true) and has("Book 1 · "), "an event's page names its book")
S.tap({ "^← Story" })
back()
local function search(words)
    S.tap("Search the series…")
    -- (the keyboard is over the box)
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if type(w.setInputText) == "function" then w:setInputText(words) break end
    end
    S.tap("Search")
end
search("lamplighter")
S.check(title() == 'Results for "lamplighter" (1)' and list().item_table[1].text == "Tamsin Vael",
    "found by another name: " .. title())
back()
search("harbor")
S.check(#list().item_table > 1, "found by their texts: " .. title())
S.shot("9_search")
S.tap(list().item_table[1].text)
S.check(page() and page().title:find("Search results", 1, true), "a hit opens the entry's page: " .. tostring(page() and page().title))
S.tap({ "^← Search" })

-- ── 6. A turned screen ──────────────────────────────────────────────────────
local upright = list().perpage
local w, h = Screen:getWidth(), Screen:getHeight()
Screen.bb:rotate(90)
Screen.getWidth = function() return h end
Screen.getHeight = function() return w end
UIManager:broadcastEvent(Event:new("SetDimensions", require("ui/geometry"):new{ w = h, h = w }))
UIManager:broadcastEvent(Event:new("ScreenResize", require("ui/geometry"):new{ w = h, h = w }))
S.settle()
UIManager:forceRePaint()
S.check(title():find('Results for "harbor"', 1, true) == 1 and list().dimen.w == h, "turned: the same level over the whole screen")
S.check(list().perpage < upright, "with as many rows as fit: " .. upright .. " -> " .. list().perpage)
Screen.bb:rotate(-90)
Screen.getWidth, Screen.getHeight = nil, nil
UIManager:broadcastEvent(Event:new("ScreenResize", require("ui/geometry"):new{ w = w, h = h }))
S.settle()
back()
back()
S.check(not list() and S.top() == GroupPage._menu, "← on the first level leads to the hub")
S.closeAll()

-- ── 7. From the first book ──────────────────────────────────────────────────
ui = S.open("Mock Series 1")
hub(SERIES.id)
S.tap("Series X-Ray…")
S.check(under() == "Series X-Ray · Book 1 of 4", "the first book alone: " .. tostring(under()))
local offer = rowOf(list(), "Include Book 2: ")
S.check(offer and offer.mandatory == "may contain spoilers", "the second is offered by its title")
local all = table.concat(S.texts(list()), "\n")
S.check(not all:find("Orrin", 1, true), "and nothing it holds shows")
S.shot("10_first_book")
search("Orrin")
S.check(title() == 'Results for "Orrin" (0)' and list().item_table[1].text == "Nothing in these books",
    "searched for by name: nothing, and nothing said of the others: " .. title())
S.shot("11_nothing_found")
S.tap({ "^Include Book 2: " })
S.shot("12_ask")
S.check(list().item_table[1].text == "Nothing in these books", "not before the reader said yes")
S.tap("Include it")
S.check(title():find('Results for "Orrin" (', 1, true) == 1 and list().item_table[1].text == "Orrin Blackwood",
    "then the same search finds what the second has: " .. title())
back()
S.check(under() == "Series X-Ray · Books 1, 2 of 4", "it is in: " .. tostring(under()))
S.check(rowOf(list(), "Include Book 3: "), "and the third is offered")
S.tap("Cast")
S.check(rowOf(list(), "Orrin Blackwood") ~= nil, "whom only the second book has is listed")
SeriesPage.close()
S.tap("Series X-Ray…")
S.check(under() == "Series X-Ray · Book 1 of 4", "the next visit asks again")
S.closeAll()
S.close()

-- ── 8. A project, a plain list ──────────────────────────────────────────────
S.fileManager(S.BOOKS)
hub(PROJECT.id)
S.check(GroupPage._menu.item_table[1].text == "Project X-Ray…", GroupPage._menu.item_table[1].text)
S.tap("Project X-Ray…")
S.check(under() == "Project X-Ray · 2 of 2 books", "a project's books, with no order: " .. tostring(under()))
S.tap("Key Figures")
S.check(endOf(list(), "Ivo Larsen") == "2 books", "who is in both: " .. tostring(endOf(list(), "Ivo Larsen")))
S.shot("13_project")
S.closeAll()
hub(SHELF.id, true)
S.check(not rowOf(GroupPage._menu, "Series X-Ray") and not rowOf(GroupPage._menu, "Project X-Ray"),
    "a plain list has no such page")
S.closeAll()

-- ── 9. How the lists look ───────────────────────────────────────────────────
S.open("Mock Series 3")
hub(SERIES.id)
S.tap("Series X-Ray…")
S.tap("Cast")
S.check(list().item_table[1].list_row ~= nil, "each entry has a line under its name")
local roomy = list().perpage
list().onLeftButtonTap()
S.settle()
S.shot("14_menu")
S.tap("X-Ray Settings…")
S.tap("Lists & Entry Pages…")
S.tap({ "^Entry Lists: " })
S.tap({ "^○ Names only" })
S.shot("15_panel")
S.tap("Back")
S.tap("Close")
S.check(title() == "Cast (" .. cast .. ")" and list().item_table[1].list_row == nil
    and list().item_table[1].mandatory == "Books 1–3", "names alone from there, the books beside them: " .. title())
S.check(list().perpage > roomy, "more of them on a page: " .. roomy .. " -> " .. list().perpage)
S.shot("16_names_alone")

-- ── 10. Words selected; another book opens ──────────────────────────────────
S.tap("Tamsin Vael")
local sent
local runner = require("koassistant.tools.book_tool_runner")
local real = runner.queryWith
runner.queryWith = function(_query, messages, _config, done)
    local text = {}
    for i, m in ipairs(messages) do text[i] = tostring(m.content) end
    sent = table.concat(text, "\n")
    done(true, "An answer.")
end
local NetworkMgr = require("ui/network/manager")
for _idx, name in ipairs({ "runWhenConnected", "runWhenOnline" }) do
    NetworkMgr[name] = function(_self, fn) fn() end
end
for _idx, name in ipairs({ "isConnected", "isOnline", "isWifiOn" }) do NetworkMgr[name] = function() return true end end
S.check(has("harbor lantern") and has("distrusts the quiet"), "the first book's words and the third's on one page")
selectWords(page().scroll_text_w.htmlbox_widget, "keeps", "lantern")
S.shot("17_selected")
S.tap({ "Quick Explain" })
S.check(sent and sent:find("keeps the harbor lantern", 1, true), "the words went: " .. (sent and #sent or 0) .. " bytes")
S.check(sent and not sent:find("distrusts the quiet", 1, true) and not sent:find("ferry route", 1, true),
    "and nothing else of the page")
S.check(sent and sent:find('what the X-Rays of several works say about "Tamsin Vael" (Cast)', 1, true), "with where they stand")
runner.queryWith = real
S.closeAll()
hub(SERIES.id)
S.tap("Series X-Ray…")
S.tap("Cast")
S.tap("Tamsin Vael")
S.plugin:onShowingReader()
S.check(not list() and not SeriesPage._window and not GroupPage._menu, "another book opens: nothing of it is left over the page")
S.closeAll()
S.close()

-- ── 11. Books made here ─────────────────────────────────────────────────────
local TIDES, tides = S.BOOKS .. "/Tides", {}
for i = 1, 6 do
    local name = "Tide Tables " .. i
    tides[i] = S.makeEpub(TIDES, "tide_tables_" .. i, name, { "<h1>" .. name .. "</h1><p>High water at noon.</p>" })
end
local made = BookGroups.create("Tide Tables")
BookGroups.setKind(made.id, "project")
BookGroups.addBooks(made.id, tides)
S.fileManager(TIDES)
hub(made.id)
local told = messagesOf(function() S.tap("Project X-Ray…") end)
S.check(told:find("None of these books has an X-Ray yet", 1, true) == 1 and not list(), "none has one: " .. told)
S.closeAll()
local function written(i, extra)
    ActionCache.setXrayCache(tides[i], '{"type":"fiction","characters":[{"name":"Keeper ' .. i .. '","role":"keeper",'
        .. '"description":"Reads table ' .. i .. '."}]' .. (extra or "") .. "}", 1, { model = "fixture", used_book_text = true })
end
-- (as files that came with the books: nothing has read them yet)
ActionCache.suppress_write_hook = true
for i = 1, 5 do
    written(i, i == 5 and ',"locations":[{"name":"The Weir","description":"Where the tables are nailed up."}]' or nil)
end
ActionCache.suppress_write_hook = nil
hub(made.id)
told = messagesOf(function() S.tap("Project X-Ray…") end)
S.check(told:find("Reading the X-Rays", 1, true) == 1, "five to read: it is said first: " .. told)
S.check(S.top() == list() and under() == "Project X-Ray · 5 of 6 books", "and gone once they are: " .. tostring(under()))
S.check(rowOf(list(), "No X-Ray yet: Tide Tables 6"), "the one without an X-Ray is named")
S.shot("18_one_without")
told = messagesOf(function() S.tap("No X-Ray yet: Tide Tables 6") end)
S.check(told:find("Tide Tables 6 has no X-Ray yet", 1, true) and told:find("while its book is open", 1, true),
    "and a tap says why: " .. told)
S.shot("19_why")
UIManager:close(S.top())
S.settle()
S.tap("World")
S.tap("The Weir")
S.tap({ "^Open in Tide Tables 5" })
S.check(S.pageName():find("The Weir", 1, true) == 1 and page() ~= SeriesPage._window, "its own X-Ray is up")
ActionCache.deleteXray(tides[5])
if page() and page() ~= SeriesPage._window then page():onClose() end
if XrayBrowser.menu then UIManager:close(XrayBrowser.menu) end
S.settle()
UIManager:forceRePaint()
S.settle()
S.check(S.top() == list() and not SeriesPage._window, "deleted there: the entry's page is gone with it")
S.check(title() == "Tide Tables" and under() == "Project X-Ray · 4 of 6 books" and not rowOf(list(), "World"),
    "and the list is on its first level, without that kind: " .. title() .. " / " .. tostring(under()))
told = messagesOf(function() S.tap("No X-Ray yet: 2 books") end)
S.check(told:find("These books have no X-Ray yet", 1, true) and told:find("\nTide Tables 5\nTide Tables 6", 1, true),
    "two without one now, by their titles: " .. told)
UIManager:close(S.top())
S.shot("20_kind_gone")

S.finish()
