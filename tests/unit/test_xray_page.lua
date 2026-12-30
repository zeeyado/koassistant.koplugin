-- An X-Ray's pages drawn like the chat windows (B718): an entry, where things
-- stand, a step of an entry's history, a name carried from an earlier book.
-- koassistant/xray/xray_page.lua makes the page out of blocks and shows it;
-- the chat window's `full_page` draws it over the whole screen.
--
--   * the page for the Markdown view: bare tags (the direction pass gives a
--     block its direction only where it carries no attribute), an entry's
--     words as written and never read as Markdown
--   * the page as text, for Plain Text and for a chat about words selected
--   * the news of later updates: their place in the book is a label (B987)
--   * one block for each other book of the group, never two
--   * the names of other entries in its running text are links: which entry a
--     name means (or none, when there is no telling), a person's first or last
--     name alone too, each one once, to the letter; none where a tap on a link
--     does nothing (a link itself, its dotted line and a tap on it:
--     tests/unit/test_name_links.lua)
--   * a page of events (B1158): each line's names, what an event means close
--     under it, style rules of its own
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
local WordForms = require("koassistant.xray.word_forms")
local NameLinks = require("koassistant.xray.name_links")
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

-- A name as a link in the page's HTML: word by word
local function a(n, text)
    local n_word = 0
    return (text:gsub("%S+", function(word)
        n_word = n_word + 1
        return '<a href="koaentry://' .. n .. "." .. n_word .. '" style="color:#000000; text-decoration:none">' .. word .. "</a>"
    end))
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
    eq(XrayPage.html(blocks), "<h1>Mira Fenn</h1><h6>Ferryman</h6><h6>Other names: the Ferryman, Fenn</h6>"
        .. "<p>Rows by night.</p><p>Since the flood she takes *no* fares &amp; asks &lt;nothing&gt;.</p>"
        .. "<h3>In other books of the group</h3><h4>Volume One</h4><p>Kept the light.</p>")
    eq(XrayPage.text(blocks), "Mira Fenn (Ferryman)\n\nOther names: the Ferryman, Fenn\n\n"
        .. "Rows by night.\n\nSince the flood she takes *no* fares & asks <nothing>.\n\n"
        .. "In other books of the group:\nVolume One: Kept the light.")
end)

TestRunner:test("what later updates brought: under a heading of its own, each line's place in the book a label as bold as any other", function()
    local XrayEntry = require("koassistant.xray.xray_entry")
    local X = XrayEntry.open(XrayEntry.begin({ type = "fiction", characters = { { name = "Mira Fenn", role = "Ferryman",
            identity = "She keeps the ferry.", description = "She rows by night." }, { name = "Osric" } },
        lexicon = { { term = "The sweep", identity = "A long oar.", definition = "30%: of its length is under water." } } }, 10))
    local mira, osric, sweep = X.entries[1], X.entries[2], X.entries[3]
    mira.lines = { { at = 45, text = "She sells <half> the boat." }, { at = 50, text = "Her father dies." } }
    osric.lines = { { at = 20, text = "He crosses the river." } }
    sweep.lines = { { at = 45, text = "It breaks." } }
    local data = XrayEntry.close(X)
    local blocks = blocksOf(data.characters[1], "characters")
    eq(XrayPage.html(blocks), "<h1>Mira Fenn</h1><h6>Ferryman</h6><p>She keeps the ferry. She rows by night.</p><h3>Added later</h3>"
        .. "<p><b>45%:</b> She sells &lt;half&gt; the boat.</p><p><b>50%:</b> Her father dies.</p>")
    -- the page's text has the heading too; the entry's own text, for a
    -- request, says what it always said
    local before, after = "Mira Fenn (Ferryman)\n\nShe keeps the ferry. She rows by night.\n\n",
        "45%: She sells <half> the boat.\n\n50%: Her father dies."
    eq(XrayPage.text(blocks), before .. "Added later\n\n" .. after)
    eq((XrayParser.formatItemDetail(data.characters[1], "characters"):gsub("%s+$", "")), before .. after)
    -- an entry that has nothing but news has nothing they came after
    eq(XrayPage.html(blocksOf(data.characters[2], "characters")), "<h1>Osric</h1><p><b>20%:</b> He crosses the river.</p>")
    -- a percent the text itself opens a sentence with is no place in the book
    eq(XrayPage.html(blocksOf(data.lexicon[1], "lexicon")), "<h1>The sweep</h1>"
        .. "<p>A long oar. 30%: of its length is under water.</p><h3>Added later</h3><p><b>45%:</b> It breaks.</p>")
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

TestRunner:test("a page of events: what one means belongs to it, close under it in either view (B1158)", function()
    local events = { { kind = "heading", text = "The Weir" }, { kind = "text", text = "The boat burns." },
        { kind = "quiet", text = "The crossing ends.", of_above = true }, { kind = "text", text = "Hale swims." } }
    eq(XrayPage.html(events), "<h3>The Weir</h3><p>The boat burns.</p><h6>The crossing ends.</h6><p>Hale swims.</p>",
        "the blocks every page is made of")
    eq(XrayPage.text(events), "The Weir\n\nThe boat burns.\nThe crossing ends.\n\nHale swims.")
    events[3].of_above = nil
    eq(XrayPage.text(events), "The Weir\n\nThe boat burns.\n\nThe crossing ends.\n\nHale swims.", "any other quiet line")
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
print("  [the names in the text]")

-- An X-Ray of the invented ferry: who is named how
local function ferry()
    return { characters = {
        { name = "Mira Fenn", aliases = { "the Ferryman", "Fenn" }, description = "Rows by night." },
        { name = "Osric Dunmere", aliases = { "Osric" }, description = "Keeps the weir." },
        { name = "Hale", description = "A dog." },
    }, locations = {
        { name = "The Weir", description = "Loud." },
        { name = "The Weir Cottage", aliases = { "cottage" }, description = "Damp." },
    }, lexicon = {
        { term = "Tallow-wick", definition = "A lamp." },
    }, timeline = {
        { event = "The flood", description = "It rose." },
    } }
end
-- What the lines of a page name: "words>entry", and that the words are the
-- line's own bytes
local function named(data, lines, opts)
    local find = XrayParser.nameFinder(data, table.concat(lines, "\n"), opts)
    if not find then return nil end
    local out = {}
    for i, line in ipairs(lines) do
        local at = 0
        for _idx, n in ipairs(find(line)) do
            eq(line:sub(n.s, n.e), n.name)
            TestRunner:assertTrue(n.s > at, "in order, none over another")
            at = n.e
            TestRunner:assertTrue(n.category_key ~= nil and n.category_label ~= nil)
            out[#out + 1] = i .. ":" .. n.name .. ">"
                .. (n.stub and "carried " .. n.stub.name or XrayParser.getItemName(n.item, n.category_key))
        end
    end
    return table.concat(out, " | ")
end

TestRunner:test("each other entry where the page first names it, to the letter, by any of its names", function()
    local data = ferry()
    local mira = data.characters[1]
    eq(named(data, { "She owes Osric’s boat, and Osric, a crossing.", "(Osric Dunmere) lit a “tallow‑wick”, Hale." }, { own = mira }),
        "1:Osric>Osric Dunmere | 2:tallow‑wick>Tallow-wick | 2:Hale>Hale")
    -- her own names are never links, and a page that names nobody else has no finder
    eq(named(data, { "Mira Fenn, the Ferryman." }, { own = mira }), nil)
    eq(named(data, { "Mira Fenn, the Ferryman." }), "1:Mira Fenn>Mira Fenn")
    -- an event's name is a sentence: not looked for, as in the book
    eq(named(data, { "After the flood she waited." }, { own = mira }), nil)
    -- a word is a whole word
    eq(named(data, { "Exhale, inhaled." }, { own = mira }), "")
end)

TestRunner:test("a page of events: every line's names, within one line still once each (B1158)", function()
    local data = ferry()
    local lines = { "Hale barks at Mira Fenn; Hale is let in.", "Mira Fenn waits for Osric.", "Hale sleeps." }
    eq(named(data, lines), "1:Hale>Hale | 1:Mira Fenn>Mira Fenn | 2:Osric>Osric Dunmere", "an entry's page: each name once")
    eq(named(data, lines, { each_line = true }), "1:Hale>Hale | 1:Mira Fenn>Mira Fenn"
        .. " | 2:Mira Fenn>Mira Fenn | 2:Osric>Osric Dunmere | 3:Hale>Hale")
    -- by another of its names in the same line it is still one entry
    eq(named(data, { "Mira Fenn, the Ferryman, rows.", "Fenn sleeps." }, { each_line = true }),
        "1:Mira Fenn>Mira Fenn | 2:Fenn>Mira Fenn")
end)

TestRunner:test("a long page: a line is asked only for the names that can be in it (B1194)", function()
    -- a page of events of a long book: every name stands somewhere on it, and
    -- a line has one or two of them
    local data, lines = { characters = {}, timeline = {} }, {}
    for i = 1, 200 do
        local name = ("Q%dx"):format(i * 7919 % 100000) .. (i % 2 == 0 and (" V%dy"):format(i * 6101 % 100000) or "")
        data.characters[i] = { name = name, aliases = i % 5 == 0 and { "Old " .. name } or nil }
        lines[i] = "The cart of " .. name .. " goes over the ice."
    end
    local asked = 0
    local real = XrayParser.occurrencesIn
    XrayParser.occurrencesIn = function(...)
        asked = asked + 1
        return real(...)
    end
    local ok, err = pcall(function()
        local find = XrayParser.nameFinder(data, table.concat(lines, "\n"), { each_line = true })
        TestRunner:assertEqual(asked, 0, "the making asks no name of the text one by one")
        for i, line in ipairs(lines) do
            local rows = find(line)
            TestRunner:assertEqual(#rows, 1, line)
            TestRunner:assertEqual(rows[1].item, data.characters[i], line)
        end
    end)
    XrayParser.occurrencesIn = real
    if not ok then error(err, 0) end
    TestRunner:assertTrue(asked < 200 * 4, "not each of 200 lines for each of 200 names: " .. asked)
end)

TestRunner:test("whether a name stands in a text is answered as a plain search of it answers (B1194)", function()
    -- few letters, so that parts of a name stand everywhere and twice in it
    local seed = 99
    local function rnd(n)
        seed = (seed * 1103515245 + 12345) % 2147483648
        return math.floor(seed / 65536) % n + 1
    end
    local LETTERS = { "a", "a", "b", " ", "é", "ш", "山", "ل" }
    local function made(n, few)
        local out = {}
        for i = 1, n do out[i] = LETTERS[rnd(few and 3 or #LETTERS)] end
        return table.concat(out)
    end
    local there, not_there = 0, 0
    for round = 1, 60 do
        local text = made(40 + rnd(200), round % 2 == 0)
        local probe, hay = XrayParser._textNameProbe(text)
        for _i = 1, 60 do
            local name = made(1 + rnd(9), round % 2 == 0)
            local form = XrayParser.matchNormalize(name):match("^%s*(.-)%s*$")
            -- (a Russian name is asked for by what its case forms have in common)
            local want = #form > 2 and hay:find(WordForms.anchor(form), 1, true) ~= nil
            TestRunner:assertEqual(probe(name), want, "[" .. name .. "] in [" .. text .. "]")
            if want then there = there + 1 else not_there = not_there + 1 end
        end
    end
    TestRunner:assertTrue(there > 500 and not_there > 500, there .. " there, " .. not_there .. " not")
end)

TestRunner:test("a name inside a longer one is the longer one's", function()
    local data = ferry()
    eq(named(data, { "From the Weir Cottage to the weir." }, { own = data.characters[1] }),
        "1:the Weir Cottage>The Weir Cottage | 1:the weir>The Weir")
    -- also where the longer one is the page's own, which is no link
    eq(named(data, { "The Weir Cottage leaks." }, { own = data.locations[2] }), "")
end)

TestRunner:test("a name that can mean two entries: whose own name it is, else the connected one, else neither", function()
    local data = { characters = {
        { name = "Anne Tarr", aliases = { "Annie" }, description = "The mother." },
        { name = "Mrs. Loom", aliases = { "Anne" }, description = "The daughter." },
        { name = "Gil Rook", description = "." },
        { name = "Joan Rook", aliases = { "Rook" }, description = "." },
        { name = "Piers Rook", aliases = { "Rook" }, description = "." },
        { name = "Rook", description = "A bird." },
    } }
    local anne, loom, gil, joan, piers, bird = data.characters[1], data.characters[2], data.characters[3],
        data.characters[4], data.characters[5], data.characters[6]
    local lines = { "Anne and Rook left." }
    -- "Rook" is the bird's own name and a second name of two others
    eq(named(data, lines, { own = gil, linked = { [loom] = true, [joan] = true } }), "1:Anne>Mrs. Loom | 1:Rook>Rook")
    table.remove(data.characters, 6)
    eq(named(data, lines, { own = loom, linked = { [joan] = true } }), "1:Rook>Joan Rook", "the one she is connected with")
    eq(named(data, lines, { own = loom, linked = { [joan] = true, [piers] = true } }), "", "both: no telling")
    eq(named(data, lines, { own = loom }), "", "neither: no telling")
    eq(named(data, lines, { own = joan }), "1:Anne>Mrs. Loom", "a name the page's own entry has too is no link")
    -- "Anne" is Mrs. Loom's other name and part of the full name of the one
    -- this page is connected with: it may be either
    eq(named(data, { "Anne left." }, { own = gil, linked = { [anne] = true } }), "")
    eq(named(data, { "Anne left." }, { own = anne }), "", "or of the page's own entry")
    eq(named(data, { "Anne left." }, { own = gil, linked = { [anne] = true, [loom] = true } }), "1:Anne>Mrs. Loom")
    TestRunner:assertTrue(bird ~= nil)
end)

-- The same for a caller that can show several (a card): "words>first+second"
-- where several have the name
local function namedAll(data, lines, opts)
    local all = { shared = true }
    for k, v in pairs(opts or {}) do all[k] = v end
    local find = XrayParser.nameFinder(data, table.concat(lines, "\n"), all)
    if not find then return nil end
    local out = {}
    for i, line in ipairs(lines) do
        for _idx, n in ipairs(find(line)) do
            local who = {}
            for j, o in ipairs(n.sharing or { n }) do
                who[j] = o.stub and "carried " .. o.stub.name or XrayParser.getItemName(o.item, o.category_key)
                TestRunner:assertTrue(o.category_key ~= nil and o.category_label ~= nil)
            end
            if n.sharing then
                TestRunner:assertTrue(n.sharing[1].item == n.item and #n.sharing > 1, "the row is the first one's")
                eq(tostring(n.sharing[1].name) .. tostring(n.sharing[1].s), "nilnil", "who shares it has none of the line's words")
            end
            eq(line:sub(n.s, n.e), n.name)
            out[#out + 1] = i .. ":" .. n.name .. ">" .. table.concat(who, "+")
        end
    end
    return table.concat(out, " | ")
end

TestRunner:test("for a card, which can show several: a name several have is everybody's, as a tap on it in the book finds them", function()
    local data = { characters = {
        { name = "Anne Tarr", aliases = { "Annie" }, description = "The mother." },
        { name = "Mrs. Loom", aliases = { "Anne" }, description = "The daughter." },
        { name = "Gil Rook", description = "." },
        { name = "Joan Rook", aliases = { "Rook" }, description = "." },
        { name = "Piers Rook", aliases = { "Rook" }, description = "." },
        { name = "Rook", description = "A bird." },
    } }
    local anne, loom, gil, joan, piers = data.characters[1], data.characters[2], data.characters[3],
        data.characters[4], data.characters[5]
    local lines = { "Anne and Rook left." }
    -- whose own name it is decides nothing: the bird stands where the X-Ray has it
    eq(namedAll(data, lines, { own = gil }), "1:Anne>Mrs. Loom | 1:Rook>Joan Rook+Piers Rook+Rook")
    -- whoever the page's entry is connected with first
    eq(namedAll(data, lines, { own = gil, linked = { [piers] = true } }), "1:Anne>Mrs. Loom | 1:Rook>Piers Rook+Joan Rook+Rook")
    eq(namedAll(data, lines, { own = gil, linked = { [piers] = true, [joan] = true, [loom] = true } }),
        "1:Anne>Mrs. Loom | 1:Rook>Joan Rook+Piers Rook+Rook")
    -- a name the page's own entry has too is no link, as before
    eq(namedAll(data, lines, { own = joan }), "1:Anne>Mrs. Loom")
    -- once on a page; a name of one's own is that one's link as ever, before it or after
    eq(namedAll(data, { "Rook came. Rook left with Joan Rook.", "Rook was back." }, { own = gil }),
        "1:Rook>Joan Rook+Piers Rook+Rook | 1:Joan Rook>Joan Rook")
    eq(namedAll(data, { "Joan Rook came, then Rook." }, { own = gil }), "1:Joan Rook>Joan Rook | 1:Rook>Joan Rook+Piers Rook+Rook")
    -- what one alone lists is decided as before: part of a connected entry's full name is nobody's
    eq(namedAll(data, { "Anne left." }, { own = gil, linked = { [anne] = true } }), "")
    eq(namedAll(data, { "Anne left." }, { own = gil, linked = { [anne] = true, [loom] = true } }), "1:Anne>Mrs. Loom")
    -- one thing the X-Ray lists twice is a link now, with both listings
    local twice = { characters = { { name = "Hale", description = "A dog." } },
        locations = { { name = "Salt Road", description = "Floods." } },
        lexicon = { { term = "salt road", definition = "Any road the sea has been on." } } }
    eq(named(twice, { "Down the Salt Road." }, { own = twice.characters[1] }), "", "for a caller that shows one: no telling")
    local row = XrayParser.nameFinder(twice, "Down the Salt Road.", { own = twice.characters[1], shared = true })("Down the Salt Road.")[1]
    eq(row.name .. ">" .. row.sharing[1].category_key .. "+" .. row.sharing[2].category_key, "Salt Road>locations+lexicon")
end)

-- A novel's X-Ray that lists its people by their full names only
local function weir()
    return { characters = {
        { name = "Mira Fenn", description = "Rows by night, for Osric mostly." },
        { name = "Osric Dunmere", description = "Keeps the weir with Mira, against Tarr." },
        { name = "Mr. Hollis Tarr", aliases = { "Captain Tarr" }, description = "Buys boats from Dunmere." },
    }, locations = {
        { name = "Ashford Mill", description = "Burnt down." },
    } }
end

TestRunner:test("a person by the first or the last name alone, where the text writes it by itself", function()
    local data = weir()
    local mill = data.locations[1]
    local function says(line, opts) return named(data, { line }, opts or { own = mill }) end
    eq(says("It was Osric's; later Mira’s, and Tarr burnt it."),
        "1:Osric>Osric Dunmere | 1:Mira>Mira Fenn | 1:Tarr>Mr. Hollis Tarr")
    eq(says("Once Osric Dunmere’s. Dunmere sold it, and Osric wept."), "1:Osric Dunmere>Osric Dunmere", "each once")
    -- a sentence's first word has its capital anyway: a name when the X-Ray
    -- writes it so inside a sentence, on this page or in another entry
    eq(says("Osric's sister lives there."), "1:Osric>Osric Dunmere")
    eq(says("Hollis's sister lives there."), nil)
    eq(says("Hollis's sister lives there, near Hollis."), "1:Hollis>Mr. Hollis Tarr")
    -- part of more: somebody else's name, a family's, a thing of theirs
    for _idx, line in ipairs({ "Sold to Miss Dunmere.", "Sold to Osric Vale.", "Sold by the Dunmere boys.", "By Dunmere-Vale.",
        "Sold to Mrs. Tarr.", "Sold to J. Tarr.", "A mira, an osric.", "Among the Miras." }) do
        eq(says(line) or "", "", line)
    end
    eq(says("From Vale. Tarr bought it, (Osric) said: “Mira…”"), "1:Tarr>Mr. Hollis Tarr | 1:Osric>Osric Dunmere | 1:Mira>Mira Fenn")
    -- the page's own person is none, and a place's name is never cut short
    eq(says("He and Mira of Ashford.", { own = data.characters[2] }), "1:Mira>Mira Fenn")
    eq(says("Osric keeps it, and Dunmere sells it.", { own = data.characters[2] }), nil)
end)

TestRunner:test("a first name two people have: whose own it is, else nobody; no connection decides it", function()
    local data = weir()
    local mill = data.locations[1]
    local mira, osric = data.characters[1], data.characters[2]
    local function says(line, opts) return named(data, { line }, opts or { own = mill }) or "" end
    -- the daughter has it as another name only
    data.characters[4] = { name = "Mrs. Tarr", aliases = { "Mira Tarr" }, description = "Her daughter." }
    eq(says("The ghost of Mira."), "1:Mira>Mira Fenn")
    eq(says("The ghost of Mira.", { own = mill, linked = { [data.characters[4]] = true } }), "1:Mira>Mira Fenn",
        "also where the page's entry is connected with the other one")
    eq(says("The ghost of Mira.", { own = data.characters[4] }), "", "nor on the page of the other one")
    -- both have it as their own
    data.characters[4].name = "Mira Tarr"
    eq(says("The ghost of Mira."), "")
    eq(says("The ghost of Mira.", { own = mill, linked = { [mira] = true } }), "")
    -- a last name of several is a family's
    eq(says("It passed to Tarr."), "")
    -- a bracketed part tells entries apart: it names nobody and takes no name away
    data.characters[4] = { name = "The clerk (Dane)", description = "." }
    data.characters[5] = { name = "Widow (Osric Hale)", description = "." }
    eq(says("With a Dane, a Hale and Osric."), "1:Osric>Osric Dunmere")
    eq(says("It passed to Dunmere.", { own = mill }), "1:Dunmere>Osric Dunmere")
    data.characters[5].name = "Widow (Ann Dunmere)"
    eq(says("It passed to Dunmere."), "", "but it leaves a last name in doubt")
    -- a word an entry lists as its name is that entry's, as before
    data.characters[5] = { name = "Osric", description = "A mule." }
    eq(says("With Osric."), "1:Osric>Osric")
    TestRunner:assertTrue(osric ~= nil)
end)

TestRunner:test("a first name alone is found the same for a card: one who has it, and of two nobody", function()
    local people = weir()
    local mill = people.locations[1]
    eq(namedAll(people, { "It was Osric's; later Mira’s." }, { own = mill }), "1:Osric>Osric Dunmere | 1:Mira>Mira Fenn")
    people.characters[4] = { name = "Mira Tarr", description = "Her daughter." }
    eq(namedAll(people, { "The ghost of Mira." }, { own = mill }) or "", "")
end)

TestRunner:test("no first or last name in a description, after a small word, in capitals, or where the reader switched it off", function()
    local mill = { name = "Ashford Mill", description = "." }
    local function says(name, line, off)
        local data = { characters = { { name = name, description = "." } }, locations = { mill } }
        data.characters[1]._name_off = off
        return named(data, { line }, { own = mill }) or ""
    end
    eq(says("The Harbour Clerk", "It fell to Harbour and Clerk."), "")
    eq(says("Osric's Father", "It fell to Osric and Father."), "")
    eq(says("Mira of Ashdown", "It fell to Mira of Ashdown."), "1:Mira of Ashdown>Mira of Ashdown")
    eq(says("Mira of Ashdown", "It fell to Ashdown and Mira."), "1:Mira>Mira of Ashdown", "a place's name is no last name")
    eq(says("Ibn Tarr", "It fell to Tarr."), "")
    eq(says("Gil abu Tarr", "It fell to Tarr."), "")
    eq(says("Mira VIII", "In part VIII of it."), "")
    eq(says("Mira Fenn", "It fell to Mira."), "1:Mira>Mira Fenn")
    eq(says("Mira Fenn", "It fell to Mira.", true), "")
    -- a name with a hyphen, and one with an accent, are whole words
    eq(says("Anne-Lise Bégin", "It fell to Anne-Lise."), "1:Anne-Lise>Anne-Lise Bégin")
    eq(says("Lise Bégin", "It fell to Zoé-Lise and Bégin."), "1:Bégin>Lise Bégin")
end)

TestRunner:test("the names carried from earlier books, when asked for: where no entry here has the name", function()
    local data = ferry()
    data.characters = {
        { name = "Mira Fenn", aliases = { "Fenn" }, description = "Rows by night, for Osric mostly." },
        { name = "Osric Dunmere", description = "Keeps the weir." },
    }
    local ledger = {
        { name = "Hollis Fenn", category = "characters", source = "The Lantern", description = "Mira's father." },
        { name = "Osric Vale", aliases = { "Dunmere" }, category = "characters", source = "The Lantern", description = "A cousin." },
        { name = "Loom", aliases = { "Tarr" }, description = "." },
        { name = "Anne Tarr", aliases = { "Tarr" }, category = "characters", description = "." },
        { name = "Sluice", category = "lexicon", source = "The Lantern", description = "A gate." },
        { name = "The Weir Cottage Garden", category = "locations", description = "Herbs." },
    }
    data[XrayParser.DORMANT_KEY] = ledger
    local mira = data.characters[1]
    local carried = { own = mira, carried = true }
    local lines = { "Hollis Fenn shut the sluice; near Osric Vale, Loom slept." }
    eq(named(data, lines, { own = mira }), "", "not asked for: as before")
    eq(named(data, lines, carried), "1:Hollis Fenn>carried Hollis Fenn | 1:sluice>carried Sluice"
        .. " | 1:Osric Vale>carried Osric Vale | 1:Loom>carried Loom")
    -- a name an entry here has is that entry's: a first or last name alone,
    -- one a carried person lists, one the page's own entry has
    eq(named(data, { "She saw Osric, and Dunmere waved, and Fenn." }, carried), "1:Osric>Osric Dunmere")
    eq(named(data, { "She saw Dunmere wave." }, carried), "1:Dunmere>Osric Dunmere")
    -- nobody here has it: the carried one by the first name; of two who share
    -- a name neither
    eq(named(data, { "She saw Hollis, and Tarr." }, carried), "1:Hollis>carried Hollis Fenn")
    -- (for a card both of them, and an entry with a carried one that has its name)
    eq(namedAll(data, { "She saw Hollis, and Tarr." }, carried), "1:Hollis>carried Hollis Fenn | 1:Tarr>carried Loom+carried Anne Tarr")
    data.characters[3] = { name = "Gil Rook", aliases = { "Loom" }, description = "A weaver." }
    eq(named(data, { "Loom slept." }, carried), "1:Loom>Gil Rook", "what two share is the entry's")
    eq(namedAll(data, { "Loom slept." }, carried), "1:Loom>Gil Rook+carried Loom")
    eq(namedAll(data, { "Loom slept." }, { own = mira, carried = true, linked = { [ledger[3]] = true } }), "1:Loom>carried Loom+Gil Rook")
    data.characters[3] = nil
    -- the longer name is the longer one's, whoever has it
    eq(named(data, { "From the Weir Cottage garden to the weir." }, carried),
        "1:the Weir Cottage garden>carried The Weir Cottage Garden | 1:the weir>The Weir")
    -- a carried person's own page: the names of others, their own never, also
    -- where somebody here goes by it
    eq(named(data, { "Osric Vale, or Osric, or Dunmere, knew Hollis Fenn and Mira." }, { own = ledger[2], carried = true }),
        "1:Hollis Fenn>carried Hollis Fenn | 1:Mira>Mira Fenn")
    -- what a card needs of a carried one
    local row = XrayParser.nameFinder(data, "The sluice.", { carried = true })("The sluice.")[1]
    eq(row.stub_idx .. "/" .. row.category_key .. "/" .. row.category_label .. "/" .. row.source_title, "5/lexicon/Lexicon/The Lantern")
    TestRunner:assertTrue(row.stub == ledger[5] and row.item == ledger[5])
    row = XrayParser.nameFinder(data, "The weir.", { carried = true })("The weir.")[1]
    eq(tostring(row.stub) .. tostring(row.stub_idx) .. tostring(row.source_title), "nilnilnil", "an entry's row has none of it")
end)

TestRunner:test("nonfiction: last names alone, for a group's first word is a word like any other", function()
    local data = { key_figures = {
        { name = "Hollis Tarr", description = "." }, { name = "Northern League", description = "." },
        { name = "Lord Vale", description = "." }, { name = "Vale Moran", description = "." },
    }, locations = { { name = "Ashford Mill", description = "." } } }
    local own = { own = data.locations[1] }
    eq(named(data, { "By Northern law, says Tarr." }, own), "1:Tarr>Hollis Tarr")
    eq(named(data, { "By a law, says Hollis, or Vale." }, own), nil, "and a first name leaves a last name in doubt")
end)

TestRunner:test("German writes every noun with a capital: there names are links as listed only", function()
    local data = { characters = { { name = "Alter Diener", aliases = { "Osric" }, description = "." },
        { name = "Mira Fenn", description = "." } }, locations = { { name = "Mühle", description = "." } } }
    eq(named(data, { "Im Alter von 16 Jahren kam Mira, und Osric blieb." }, { own = data.locations[1] }), "1:Osric>Alter Diener")
    eq(named(data, { "Eine Frau, die im Alter kam: Mira Fenn." }, { own = data.locations[1] }), "1:Mira Fenn>Mira Fenn")
end)

TestRunner:test("the reader's own rules for a name hold: switched off, capitals only", function()
    local data = ferry()
    local hale = data.characters[3]
    hale._caps = { hale = true }
    eq(named(data, { "A hale man and Hale." }), "1:Hale>Hale")
    eq(named(data, { "A hale man." }), "")
    hale._name_off = true
    eq(named(data, { "A hale man and Hale." }), nil)
end)

TestRunner:test("Arabic by the whole word it is written in, Chinese by its characters", function()
    local data = { characters = { { name = "سلمى", description = "." }, { name = "李明", description = "." },
        { name = "Mira Fenn", description = "." } } }
    eq(named(data, { "جاءت وسلمى إلى الوادي", "昨天李明去了学校。" }), "1:وسلمى>سلمى | 2:李明>李明")
end)

TestRunner:test("the fine pieces are the text: every byte in one of them, a broken one too", function()
    for _idx, text in ipairs({ "Osric’s  boat,\tno.", "李明abc، سلمى\194\160x", "", "a\255\200b", "\226\128" }) do
        local out, at = {}, 1
        for _idx2, p in ipairs(XrayParser.finePieces(text)) do
            eq(p.at, at)
            out[#out + 1] = p.text
            at = at + #p.text
        end
        eq(table.concat(out), text)
        -- and the matcher reads the same in them as in the whole text
        if not text:find("[\200\255]") then
            eq((XrayParser.normalizePieces(XrayParser.finePieces(text))), (XrayParser.matchNormalize(text):gsub("^ ", "")))
        end
    end
end)

TestRunner:test("the page: links in running text, a list and other books' words, never in a heading or a quiet line", function()
    local asked = {}
    local function find(line)
        asked[#asked + 1] = line
        local s, e = line:find("Osric", 1, true)
        return s and { { s = s, e = e } } or {}
    end
    eq(XrayPage.html({
        { kind = "title", text = "Osric 1" }, { kind = "name", text = "Osric 2", note = "Osric 3" },
        { kind = "quiet", text = "Osric 4" }, { kind = "text", text = "<Osric> & co.\n\nNobody." },
        { kind = "labelled", label = "Osric 5:", text = "by Osric" }, { kind = "list", label = "Osric 6:", items = { "Osric", "b < c" } },
        { kind = "heading", text = "Osric 7" }, { kind = "book", title = "Osric 8", text = "Osric!" },
    }, NameLinks.new(find)), "<h1>Osric 1</h1><h3>Osric 2</h3><h6>Osric 3</h6><h6>Osric 4</h6>"
        .. "<p>&lt;" .. a(1, "Osric") .. "&gt; &amp; co.</p><p>Nobody.</p>"
        .. "<p><b>Osric 5:</b> by " .. a(2, "Osric") .. "</p>"
        .. "<h3>Osric 6</h3><ul><li>" .. a(3, "Osric") .. "</li><li>b &lt; c</li></ul>"
        .. "<h3>Osric 7</h3><h4>Osric 8</h4><p>" .. a(4, "Osric") .. "!</p>")
    eq(table.concat(asked, "|"), "<Osric> & co.|Nobody.|by Osric|Osric|b < c|Osric!", "the lines in the page's order")
end)

TestRunner:test("a tapped name is handed over with its place on the screen; no links where a tap does nothing", function()
    local data = ferry()
    local touch, follow = true, nil
    local tapped, shown = {}, nil
    with({ { package.loaded, "koassistant.ui.chatgptviewer", { new = function(_self, o) shown = o return o end } },
        { require("ui/uimanager"), "show", function() end },
        { require("device"), "isTouchDevice", function() return touch end },
        { _G, "G_reader_settings", { isFalse = function(_self, k) return k == "tap_to_follow_links" and follow == false end } },
    }, function()
        local opts = {
            title = "Cast", buttons = {},
            blocks = { { kind = "name", text = "Mira Fenn" }, { kind = "text", text = "Osric waits at the weir." } },
            names = function(text)
                eq(text, "Mira Fenn\n\nOsric waits at the weir.")
                return XrayParser.nameFinder(data, text, { own = data.characters[1] })
            end,
            on_name = function(name, box) tapped = { name, box } end,
            place = { ratio = 0.5 },
        }
        XrayPage.show(opts)
        local html = shown.full_page.html
        has(html, a(1, "Osric") .. " waits at " .. a(2, "the weir") .. ".")
        eq(shown._initial_place.ratio, 0.5, "opened where the reader left it")
        -- the widget that shows the page, as far as its links need it
        local box = { page_number = 1, dimen = { x = 100, y = 200 }, paintTo = function() end,
            document = { openPage = function() return { close = function() end, getPageLinks = function()
                return { { uri = "koaentry://1", x0 = 5, y0 = 10, x1 = 25, y1 = 30 }, { uri = "koaentry://2", x0 = 60, y0 = 10, x1 = 100, y1 = 30 } }
            end } end } }
        shown.full_page.dress(box)
        with({ { require("device"), "screen", { scaleByDPI = function(_self, n) return n end } },
            { _G, "G_reader_settings", { isTrue = function() return false end } } }, function()
            box.html_link_tapped_callback(box:getLinkByPosition({ x = 70, y = 20 }))
        end)
        eq(tapped[1].name .. ">" .. tapped[1].item.name, "the weir>The Weir")
        eq(table.concat({ tapped[2].x, tapped[2].y, tapped[2].w, tapped[2].h }, " "), "160 210 40 23")
        -- KOReader's "Tap to follow links" off; a reader with keys alone; nobody named; nobody to tell
        follow = false
        XrayPage.show(opts)
        TestRunner:assertTrue(shown.full_page.html:find("<a", 1, true) == nil and shown.full_page.dress == nil)
        follow, touch = nil, false
        XrayPage.show(opts)
        TestRunner:assertTrue(shown.full_page.html:find("<a", 1, true) == nil and shown.full_page.dress == nil)
        touch, opts.names = true, function() return nil end
        XrayPage.show(opts)
        eq(shown.full_page.dress, nil)
        opts.names, opts.on_name = function() error("not asked") end, nil
        XrayPage.show(opts)
        eq(shown.full_page.dress, nil)
    end)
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

TestRunner:test("the widget that shows a page is handed to the page (its names as links); an answer's is KOReader's own", function()
    local widget = held(ChatGPTViewer._htmlWidget, "ScrollHtmlWidget")
    local function made(_self, o)
        o.htmlbox_widget = { own = true }
        return o
    end
    with({ { widget, "new", made },
        { held(ChatGPTViewer._htmlWidget, "Screen"), "scaleBySize", function(_self, n) return n end },
        { package.loaded, "koassistant.ui.html_selection", { install = function() end } } }, function()
        local dressed = {}
        local page = { css = "", dress = function(box) dressed[#dressed + 1] = box end }
        local w = window({ full_page = page, markdown_font_size = 20, text_align = "auto" })
        local box = w:_htmlWidget("<p>x</p>", 100, 100).htmlbox_widget
        TestRunner:assertTrue(#dressed == 1 and dressed[1] == box)
        w:_htmlWidget("<p>x</p>", 100, 100, {})
        eq(#dressed, 1, "not an answer drawn for another window")
        page.dress = nil
        w:_htmlWidget("<p>x</p>", 100, 100)
        w.full_page = nil
        w:_htmlWidget("<p>x</p>", 100, 100)
        eq(#dressed, 1, "nor a page that names nobody, nor a chat's answer")
    end)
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
    has(result, "Quick Settings | = | Font Size: 20 | Alignment: Auto | Reset to Defaults | = | Window Size: ")
    has(result, " | = | Show Debug")
    -- a window with a row of the reader's own: how it shows its text and the list of its buttons, with its size
    local with_row = window(copy())
    with_row._plugin = { settings = {} }
    with_row._row_buttons = { name = "result", on_row = { toggle_markdown = true }, defs = {
        toggle_markdown = { id = "toggle_markdown", text = "MD ON", callback = function() end } } }
    with_row.render_markdown = true
    local texts = rowsOf(with_row)
    has(texts, "Reset to Defaults | = | View: Markdown | Window Size: ")
    has(texts, " | Artifact Window Buttons… | = | Show Debug")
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
        eq(first.full_page.css, XrayPage.CSS)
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
        -- a page with gaps of its own: its rules after the pages' own, on a turned screen too
        local events = XrayPage.show{ title = "Story Arc (1)", blocks = { { kind = "text", text = "The boat burns." } },
            buttons = {}, css = XrayPage.EVENTS_CSS }
        eq(events.full_page.css, XrayPage.CSS .. XrayPage.EVENTS_CSS)
        events._recreate_func({})
        eq(windows[#windows].full_page.css, XrayPage.CSS .. XrayPage.EVENTS_CSS)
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
