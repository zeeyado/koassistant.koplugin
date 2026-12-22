-- An X-Ray's pages drawn like the chat windows (B718): an entry, where things
-- stand, a step of an entry's history, a name carried from an earlier book.
-- koassistant/xray/xray_page.lua makes the page out of blocks and shows it;
-- the chat window's `full_page` draws it over the whole screen.
--
--   * the page for the Markdown view: bare tags (the direction pass gives a
--     block its direction only where it carries no attribute), an entry's
--     words as written and never read as Markdown
--   * the page as text, for Plain Text and for a chat about words selected
--   * one block for each other book of the group, never two
--   * the window: its text's ends lead to the page before and after, its
--     keys, its gear, the mouse wheel, a turned screen
-- What a screen shows of it: tests/scenarios/s28_xray_pages.lua.
--
-- Run: lua tests/unit/test_xray_page.lua  (or lua tests/run_tests.lua --unit)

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
local XrayPage = require("koassistant.xray.xray_page")
local XrayParser = require("koassistant.xray.xray_parser")
local ChatGPTViewer = require("koassistant.ui.chatgptviewer")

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
-- Runs `fn` with fields of some tables replaced, and puts them back
local function with(changes, fn)
    local before = {}
    for i, c in ipairs(changes) do
        before[i] = rawget(c[1], c[2])
        c[1][c[2]] = c[3]
    end
    local ok, err = pcall(fn)
    for i = #changes, 1, -1 do rawset(changes[i][1], changes[i][2], before[i]) end
    if not ok then error(err, 0) end
end
local function eq(got, want, what) TestRunner:assertEqual(got, want, what) end
local function has(text, part, what)
    TestRunner:assertTrue(text:find(part, 1, true) ~= nil, (what and what .. ": " or "") .. part .. " in: " .. text)
end

local MIRA = {
    name = "Mira Fenn", role = "Ferryman", aliases = { "the Ferryman", "Fenn" },
    description = "Rows by night.\n\nSince the flood she takes *no* fares & asks <nothing>.",
    connections = { "Osric Dunmere (owes her a crossing)" },
    background = { { source = "Volume One", text = "Kept the light.", file = "/b/vol1.epub" } },
}
local function blocksOf(item, category, also)
    local _text, pieces = XrayParser.itemDetail(item, category, { omit_connections = true })
    local own, books = XrayPage.splitBooks(pieces, also, "In other books of the group:")
    for _idx, b in ipairs(books) do own[#own + 1] = b end
    return own
end

print("")
print("  [the page]")

TestRunner:test("an entry: the name the heading, its role and other names quiet, its words as written", function()
    local blocks = blocksOf(MIRA, "characters")
    eq(XrayPage.html(blocks), "<h1>Mira Fenn</h1><h6>Ferryman</h6><h6>Also known as: the Ferryman, Fenn</h6>"
        .. "<p>Rows by night.</p><p>Since the flood she takes *no* fares &amp; asks &lt;nothing&gt;.</p>"
        .. "<h3>In other books of the group</h3><h4>Volume One</h4><p>Kept the light.</p>")
    eq(XrayPage.text(blocks), "Mira Fenn (Ferryman)\n\nAlso known as: the Ferryman, Fenn\n\n"
        .. "Rows by night.\n\nSince the flood she takes *no* fares & asks <nothing>.\n\n"
        .. "In other books of the group:\nVolume One: Kept the light.")
end)

TestRunner:test("where things stand: a heading and a list for each label, without its colon", function()
    local blocks = blocksOf({ summary = "The ferry is gone.", conflicts = { "The toll", "1. The flood" }, questions = { "Who cut the rope?" } },
        "current_state")
    table.insert(blocks, 1, { kind = "quiet", text = "As of 40%" })
    local html = XrayPage.html(blocks)
    has(html, "<h6>As of 40%</h6><p>The ferry is gone.</p>")
    has(html, "<ul><li>The toll</li><li>1. The flood</li></ul>")
    for heading in html:gmatch("<h3>(.-)</h3>") do
        TestRunner:assertTrue(not heading:find(":%s*$"), heading)
    end
    local text = XrayPage.text(blocks)
    has(text, ":\n- The toll\n- 1. The flood", "the text keeps the label as it was")
    -- the label's colon in the ways languages write it
    eq(XrayPage._asHeading("Conflicts:"), "Conflicts")
    eq(XrayPage._asHeading("Conflits\194\160: "), "Conflits")
    eq(XrayPage._asHeading("冲突："), "冲突")
    eq(XrayPage._asHeading("Conflicts"), "Conflicts")
end)

TestRunner:test("a name that is a sentence, and a name on a page with a title of its own, are smaller headings", function()
    local event = { event = "Mira Fenn ties the last boat up at the weir and tells nobody but the lamp keeper.", chapter = "The Weir",
        significance = "The crossing ends." }
    has(XrayPage.html(blocksOf(event, "timeline")), "<h3>Mira Fenn ties the last boat")
    has(XrayPage.html(blocksOf(event, "timeline")), "</h3><h6>The Weir</h6><p>The crossing ends.</p>", "its chapter quiet under it")
    has(XrayPage.html(blocksOf({ event = "The boat burns.", chapter = "The Weir" }, "timeline")), "<h1>The boat burns.</h1>")
    -- letters are counted, not bytes: forty of a script with three bytes a letter
    has(XrayPage.html({ { kind = "name", text = string.rep("\230\157\177", 40) } }), "<h1>")
    local step = { { kind = "title", text = "Up to 40%" }, { kind = "quiet", text = "Your X-Ray shows this now." },
        { kind = "name", text = "Mira Fenn", line = "Mira Fenn" } }
    eq(XrayPage.html(step), "<h1>Up to 40%</h1><h6>Your X-Ray shows this now.</h6><h3>Mira Fenn</h3>")
    eq(XrayPage.text(step), "Up to 40%\nYour X-Ray shows this now.\n\nMira Fenn")
end)

TestRunner:test("the page's text and the entry's text say the same", function()
    -- (Chat about this and a chat about selected words both carry an entry's
    -- text: one is the parser's, the other the page's)
    for _idx, c in ipairs({ { MIRA, "characters" }, { { term = "Weir", definition = "A low dam." }, "lexicon" },
            { { name = "Tolls", description = "Who pays.", evidence = "The ledger.", significance = "Everything turns on it." }, "themes" } }) do
        local item = {}
        for k, v in pairs(c[1]) do if k ~= "background" then item[k] = v end end
        eq(XrayPage.text(blocksOf(item, c[2])), (XrayParser.formatItemDetail(item, c[2], { omit_connections = true }):gsub("%s+$", "")), c[2])
    end
end)

print("")
print("  [one block for each other book]")

TestRunner:test("a book that handed over a line and has the entry too says one thing: the line", function()
    local also = {
        { file = "/b/vol1.epub", title = "Volume One", text = "The start of her entry there." },
        { file = "/b/vol2.epub", title = "Volume Two", label = "Volume Two (later in the series)", text = "Rows for the king." },
        { file = "/b/vol0.epub", title = "Volume Zero" },
    }
    local own, books = XrayPage.splitBooks(select(2, XrayParser.itemDetail(MIRA, "characters")), also, "In other books of the group:")
    for _idx, b in ipairs(own) do TestRunner:assertTrue(b.kind ~= "book" and b.kind ~= "heading", b.kind) end
    eq(XrayPage.text(books), "In other books of the group:\nVolume One: Kept the light.\n"
        .. "Volume Two (later in the series): Rows for the king.\nVolume Zero")
    has(XrayPage.html(books), "<h4>Volume Zero</h4>", "a book with no text of it: its title alone")
    TestRunner:assertTrue(XrayPage.html(books):find("<p></p>", 1, true) == nil)
end)

TestRunner:test("a line from before the file was kept knows its book by the title", function()
    local pieces = { { kind = "name", text = "Mira Fenn" }, { kind = "book", title = "Volume One", text = "Kept the light." } }
    local _own, books = XrayPage.splitBooks(pieces, { { file = "/b/vol1.epub", title = " volume one ", text = "Her entry." },
        { file = "/b/vol2.epub", title = "Volume Two", text = "Rows on." } }, "In other books:")
    eq(XrayPage.text(books), "In other books:\nVolume One: Kept the light.\nVolume Two: Rows on.")
    -- two books of one title (two editions): each is told by its file
    pieces[2].file = "/b/vol1.epub"
    _own, books = XrayPage.splitBooks(pieces, { { file = "/b/other.epub", title = "Volume One", text = "Another edition." } }, "In other books:")
    eq(XrayPage.text(books), "In other books:\nVolume One: Kept the light.\nVolume One: Another edition.")
end)

TestRunner:test("an entry no other book speaks of has no such block, heading and all", function()
    local own, books = XrayPage.splitBooks({ { kind = "name", text = "Mira Fenn" } }, {}, "In other books:")
    eq(#own, 1)
    eq(#books, 0)
    own, books = XrayPage.splitBooks({ { kind = "name", text = "Mira Fenn" } }, nil, "In other books:")
    eq(#own + #books, 1)
end)

print("")
print("  [the window]")

-- A window as far as its drawing needs it: the class's own functions
local function window(fields)
    fields.configuration = fields.configuration or { features = {} }
    return setmetatable(fields, { __index = ChatGPTViewer })
end

TestRunner:test("the Markdown view draws the page's own HTML: each block in its direction, the first one flush", function()
    local blocks = { { kind = "name", text = "سلمى", note = "حارسة البستان" }, { kind = "text", text = "جاءت سلمى إلى الوادي.\nShe keeps the count." } }
    local w = window({ text = "سلمى", full_page = { html = XrayPage.html(blocks), css = XrayPage.CSS } })
    local html = w:_markdownHtml("**never read**")
    TestRunner:assertTrue(html:find("never read", 1, true) == nil, "the text is not read as Markdown")
    TestRunner:assertTrue(html:match('^<h1[^>]*dir="rtl"[^>]*>') ~= nil, html)
    TestRunner:assertTrue(html:match('^<h1[^>]*margin%-top:0') ~= nil, "no margin over the first block: " .. html)
    TestRunner:assertTrue(html:match('<h6[^>]*dir="rtl"') ~= nil, "the quiet line too: " .. html)
    TestRunner:assertTrue(html:match('<p[^>]*dir="rtl"[^>]*>') ~= nil, html)
    has(html, "<p>She keeps the count.</p>", "a line of the other direction keeps its own")
    -- the words of an entry stay words
    w.full_page.html = XrayPage.html({ { kind = "text", text = "1. a *b* _c_ `d` $e$ <i>" } })
    has(w:_markdownHtml(""), ">1. a *b* _c_ `d` $e$ &lt;i&gt;</p>")
end)

TestRunner:test("Plain Text shows the page's text as written, in the reader's Font Size", function()
    local w = window({ full_page = { html = "" }, strip_markdown_in_text_mode = true, markdown_font_size = 26 })
    eq(w:_plainText("1. **a** _b_ # c"), "1. **a** _b_ # c", "an entry's words are no Markdown")
    w.full_page = nil
    TestRunner:assertTrue(w:_plainText("**a** b") ~= "**a** b", "an answer's marks are taken out, as before")
    -- the text widget: a page's at Font Size, a chat's at the view's fixed one
    local made
    local widget = held(ChatGPTViewer._plainWidget, "ScrollTextWidget")
    local font = held(ChatGPTViewer._plainWidget, "Font")
    with({ { widget, "new", function(_self, o) made = o return o end },
        { font, "getFace", function(_self, name, size) return name .. " " .. tostring(size) end } }, function()
        w.text_face = "the view's own"
        w:_plainWidget("x", 100, 100)
        eq(made.face, "the view's own")
        w.full_page = {}
        w:_plainWidget("x", 100, 100)
        eq(made.face, "x_smallinfofont 26")
    end)
end)

TestRunner:test("at the text's ends a page key, or a tap there, leads to the page before or after", function()
    for _idx, view in ipairs({ "_htmlWidget", "_plainWidget" }) do
        local widget = held(ChatGPTViewer[view], view == "_htmlWidget" and "ScrollHtmlWidget" or "ScrollTextWidget")
        local at, went = 1, {}
        local function made(_self, o)
            o.htmlbox_widget = {}
            -- (KOReader's two widgets: true when they scrolled, nothing at an end)
            function o:onScrollUp() if at > 1 then at = at - 1 return true end end
            function o:onScrollDown() if at < 3 then at = at + 1 return true end end
            return o
        end
        local font = held(ChatGPTViewer._plainWidget, "Font")
        with({ { widget, "new", made }, { font, "getFace", function() return "face" end },
            { held(ChatGPTViewer._htmlWidget, "Screen"), "scaleBySize", function(_self, n) return n end },
            { package.loaded, "koassistant.ui.html_selection", { install = function() end } } }, function()
            local page = { css = "h9 {}", prev = function() went[#went + 1] = "prev" end, next = function() went[#went + 1] = "next" end }
            local w = window({ full_page = page, markdown_font_size = 20, text_align = "auto" })
            local shown = w[view](w, "<p>x</p>", 100, 100)
            if view == "_htmlWidget" then has(shown.css, "h9 {}", "the page's rules after the window's own") end
            eq(shown:onScrollUp(), true, view)
            eq(table.concat(went, " "), "prev", "at the top: the one before")
            shown:onScrollDown()
            shown:onScrollDown()
            eq(at, 3)
            eq(table.concat(went, " "), "prev", "in the text it scrolls")
            eq(shown:onScrollDown(), true)
            eq(table.concat(went, " "), "prev next", "at the end: the next one")
            -- a page with nothing before or after it (Current State) leaves the ends alone
            at = 1
            page.prev, page.next = nil, nil
            shown = w[view](w, "<p>x</p>", 100, 100)
            eq(shown:onScrollUp(), nil)
            -- a chat window is as it was, and so is an answer drawn for another window
            w.full_page = nil
            page.prev = function() went[#went + 1] = "never" end
            shown = w[view](w, "<p>x</p>", 100, 100)
            eq(shown:onScrollUp(), nil)
            w.full_page = page
            shown = w[view](w, "<p>x</p>", 100, 100, {})
            eq(shown:onScrollUp(), nil, "drawn for another window: that window's keys")
            eq(table.concat(went, " "), "prev next")
        end)
    end
end)

TestRunner:test("its keys: Menu opens the gear's menu, a page key with Shift goes on from anywhere", function()
    local device = held(ChatGPTViewer._fullPageKeys, "Device")
    local keys
    local function keysOf(has_kb, has_screen_kb)
        with({ { device, "input", { group = { PgBack = { "Back1" }, PgFwd = { "Fwd1" } } } },
            { device, "hasKeyboard", function() return has_kb end },
            { device, "hasScreenKB", function() return has_screen_kb end } }, function()
            local w = window({ key_events = {} })
            w:_fullPageKeys()
            keys = w.key_events
        end)
        return keys
    end
    eq(keysOf(true, false).FullPageNext[1][1], "Shift")
    eq(keys.FullPageNext[1][2][1], "Fwd1")
    eq(keys.FullPageNext.event .. " " .. keys.FullPageNext.args .. " " .. keys.FullPagePrev.args, "FullPageTurn next prev")
    eq(keys.FullPageMenu[1][1], "Menu")
    eq(keysOf(false, true).FullPagePrev[1][1], "ScreenKB", "a Kindle's own")
    eq(keysOf(false, false).FullPagePrev, nil, "a device with page keys alone: Menu, and the text's ends")
    TestRunner:assertTrue(keys.FullPageMenu ~= nil)
    local went, opened = {}, 0
    local w = window({ full_page = { next = function() went[#went + 1] = "next" end }, showViewerSettings = function() opened = opened + 1 end })
    eq(w:onFullPageTurn("next"), true)
    eq(w:onFullPageTurn("prev"), true, "nothing that way: nothing happens")
    eq(table.concat(went, " "), "next")
    eq(w:onFullPageMenu(), true)
    eq(opened, 1)
end)

TestRunner:test("the gear: the page's settings, Quick Settings, then how its text looks; nothing of a chat window's size", function()
    local dialog = held(ChatGPTViewer.showViewerSettings, "ButtonDialog")
    local ui = held(ChatGPTViewer.showViewerSettings, "UIManager")
    local shown, closed
    local function rowsOf(w)
        shown, closed = nil, 0
        local out = {}
        with({ { dialog, "new", function(_self, o) return o end }, { ui, "show", function(_self, o) shown = o end },
            { ui, "close", function() closed = closed + 1 end } }, function()
            w:showViewerSettings()
            for _idx, row in ipairs(shown.buttons) do
                local texts = {}
                for _j, b in ipairs(row) do texts[#texts + 1] = b.text or b.text_func() end
                out[#out + 1] = #row == 0 and "=" or table.concat(texts, " + ")
            end
        end)
        return table.concat(out, " | ")
    end
    local tapped
    local fields = { simple_view = true, markdown_font_size = 20, text_align = "auto",
        chatGearRows = function() return { { { text = "Quick Settings" } } } end }
    local function copy() local o = {} for k, v in pairs(fields) do o[k] = v end return o end
    local page = window(copy())
    page.full_page = { gear_rows = function(close) return { { { text = "X-Ray Settings…", callback = function() close() tapped = true end } } } end }
    eq(rowsOf(page), "X-Ray Settings… | Quick Settings | = | Font Size: 20 | Alignment: Auto | Reset to Defaults")
    with({ { ui, "close", function() closed = closed + 1 end } }, function() shown.buttons[1][1].callback() end)
    TestRunner:assertTrue(tapped and closed == 1, "the menu closes, then the panel opens")
    -- a saved result's gear is as it was
    local result = rowsOf(window(copy()))
    has(result, "Quick Settings | = | Font Size: 20 | Alignment: Auto | Reset to Defaults | Window Size: ")
    has(result, "Show Debug")
end)

TestRunner:test("the mouse wheel scrolls every chat window (a computer); a finger's lift is the window's, as before", function()
    local scrolled, lifted = {}, 0
    local w = window({ scroll_text_w = { scrollText = function(_self, n) scrolled[#scrolled + 1] = n end },
        movable = { onMovablePanRelease = function() lifted = lifted + 1 return "moved" end } })
    eq(w:onForwardingPanRelease(nil, { from_mousewheel = true, relative = { x = 0, y = -20 } }), true)
    eq(w:onForwardingPanRelease(nil, { from_mousewheel = true, relative = { x = 0, y = 20 } }), true)
    eq(w:onForwardingPanRelease(nil, { from_mousewheel = true, relative = { x = 20, y = 0 } }), true, "a wheel turned sideways: nothing")
    eq(table.concat(scrolled, " "), "1 -1", "towards the reader is on")
    eq(lifted, 0)
    eq(w:onForwardingPanRelease(nil, { relative = { x = 0, y = 20 } }), "moved")
    eq(lifted, 1)
end)

TestRunner:test("⇱ and ⇲ in either view; at the top already the first one asks for no refresh", function()
    local did = {}
    local function note(what) return function(_self, n) did[#did + 1] = what .. (n and " " .. n or "") end end
    local html = { htmlbox_widget = { page_number = 1 }, scrollToRatio = note("ratio") }
    local w = window({ scroll_text_w = html })
    w:scrollToEdge(false)
    eq(#did, 0)
    w:scrollToEdge(true)
    html.htmlbox_widget.page_number = 3
    w:scrollToEdge(false)
    eq(table.concat(did, ", "), "ratio 1, ratio 0")
    did = {}
    w.scroll_text_w = { scrollToTop = note("top"), scrollToBottom = note("bottom") }
    w:scrollToEdge(false)
    w:scrollToEdge(true)
    eq(table.concat(did, ", "), "top, bottom")
end)

print("")
print("  [showing one]")

TestRunner:test("a page is a chat window over the whole screen, built again on a turned screen where the reader was", function()
    local UIManager = require("ui/uimanager")
    local windows, on_screen, asked, opened = {}, {}, 0, {}
    with({ { package.loaded, "koassistant.ui.chatgptviewer", { new = function(_self, o) windows[#windows + 1] = o return o end } },
        { UIManager, "show", function(_self, o) on_screen[#on_screen + 1] = o end } }, function()
        local next_page, config = function() end, { features = {} }
        local first = XrayPage.show{
            title = "Cast · 1 of 7", blocks = blocksOf(MIRA, "characters"), next = next_page, configuration = config,
            buttons = function() asked = asked + 1 return { { { text = "Close " .. asked } } } end,
            file = "/b/vol2.epub", book_title = "Volume Two",
            on_open = function(w) opened[#opened + 1] = w end,
        }
        eq(#windows, 1)
        TestRunner:assertTrue(first == windows[1] and on_screen[1] == first and opened[1] == first)
        eq(first.title, "Cast · 1 of 7")
        eq(first.text, XrayPage.text(blocksOf(MIRA, "characters")))
        eq(first.full_page.html, XrayPage.html(blocksOf(MIRA, "characters")))
        TestRunner:assertTrue(first.simple_view == true and first.full_page.next == next_page and first.full_page.prev == nil)
        TestRunner:assertTrue(first.configuration == config and first._artifact_file == "/b/vol2.epub"
            and first._artifact_book_title == "Volume Two", "it is its own book's, whatever book is open")
        eq(first.full_page.gear_rows, nil, "no settings to open without the plugin")
        -- the window builds itself again: the place it showed, buttons for the new width
        first._recreate_func({ place = { ratio = 0.5 }, render_markdown = false })
        eq(#windows, 2)
        local again = windows[2]
        TestRunner:assertTrue(opened[2] == again and on_screen[2] == again, "who keeps the window hears of the new one")
        eq(again._initial_place.ratio, 0.5)
        eq(again.render_markdown_override, false, "in the view it was in")
        eq(again.buttons_table[1][1].text, "Close 2")
        eq(again.title .. again.text, first.title .. first.text)
        TestRunner:assertTrue(again._recreate_func == first._recreate_func)
    end)
end)

TestRunner:test("every page has the X-Ray's settings in its gear, for the X-Ray's own book", function()
    local seen
    local plugin = { settings = {}, showFeaturePanel = function(_self, id, opts) seen = { id = id, opts = opts } end }
    local closed, after = 0, function() end
    local w
    with({ { package.loaded, "koassistant.ui.chatgptviewer", { new = function(_self, o) return o end } },
        { require("ui/uimanager"), "show", function() end } }, function()
        w = XrayPage.show{ title = "Cast", blocks = {}, buttons = {}, plugin = plugin, file = "/b/vol2.epub", after_settings = after }
    end)
    local rows = w.full_page.gear_rows(function() closed = closed + 1 end)
    eq(#rows, 1)
    eq(rows[1][1].text, "X-Ray Settings…")
    rows[1][1].callback()
    eq(closed, 1)
    eq(seen.id, "xray_settings_menu")
    TestRunner:assertTrue(seen.opts.file == "/b/vol2.epub" and seen.opts.on_close == after)
end)

return TestRunner:summary()
