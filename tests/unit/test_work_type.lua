--[[
What a text is: its Type (B973). The list and its words
(koassistant/books/work_type.lua), who decides it and what follows from it
(BookSettings.resolveType, resolveXrayType, resolveResearch, typeWithoutSpoilers),
the picker for a text, a group, a folder and all of them, and what a request says.

- the list: every Type has its name, its word and its sentences; a typed word
- the order: the text, the group it follows, the nearest folder, all texts, a sign
  in the file (which signs there are: test_type_signs.lua), and the order of those
- what a reader had set before (Research Mode, the type of new X-Rays) keeps its
  effect until a Type is picked at that place
- a new X-Ray: fiction or nonfiction by itself, a paper's only where somebody set it
- spoiler protection: off for a Type with nothing to spoil that was picked; for a
  paper or an article by its sign too, until the reader turns it on for the text
- a pick: what it writes and what it ends; a group's brings its books along
- the words of a request: the naming line, {type}, the short reminder; the reader's
  place stays home where "Reading position" is off (cut from dialogs.lua)
- a list that names texts: each Type's emoji, read when the row is drawn

Run: lua tests/unit/test_work_type.lua  (or lua tests/run_tests.lua --unit)
]]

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
local plugin_dir = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()
local Recorder = require("ui_recorder")
local function test(name, fn) TestRunner:test(name, fn) end
local function eq(got, want, msg) TestRunner:assertEqual(got, want, msg) end
local function ok(value, msg) TestRunner:assertTrue(value, msg) end

print("Running: test_work_type")

-- ------------------------------------------------------------------ stand-ins
-- One Lua process runs every test file: everything replaced here goes back.
local saved = {}
local function stub(name, value)
    saved[#saved + 1] = { name = name, value = package.loaded[name] }
    package.loaded[name] = value
end

local TMP = os.tmpname()
os.remove(TMP)
TMP = TMP .. "_koa_work_type"
os.execute('mkdir -p "' .. TMP .. '"')
stub("datastorage", { getSettingsDir = function() return TMP end, getDataDir = function() return TMP end })

-- The disk: books by path, the plugin's per-book files as tables; metadata = what
-- KOReader's own file of a book holds
local files, stores, metadata = {}, {}, {}
stub("libs/libkoreader-lfs", {
    attributes = function(path, what)
        local mode = (files[path] or stores[path]) and "file" or nil
        if what == "mode" then return mode end
        return mode and { mode = mode, modification = 1, size = 1 } or nil
    end,
    dir = function() return function() end end,
})
stub("luasettings", { open = function(_cls, path)
    local data = stores[path] or {}
    return {
        readSetting = function(_ls, key) return data[key] end,
        saveSetting = function(_ls, key, value) data[key] = value end,
        flush = function() stores[path] = data end,
    }
end })
stub("docsettings", {
    getSidecarDir = function(_cls, doc) return doc .. ".sdr" end,
    isHashLocationEnabled = function() return false end,
    open = function(_cls, path)
        local own = metadata[path] or {}
        return { data = { doc_path = path }, readSetting = function(_ds, key) return key == "doc_path" and path or own[key] end,
            saveSetting = function() end, delSetting = function() end, flush = function() end }
    end,
})
local saved_grs = rawget(_G, "G_reader_settings")
_G.G_reader_settings = { readSetting = function() end, saveSetting = function() end, flush = function() end }
-- (a PDF is a book of pages, anything else a text that flows)
stub("document/documentregistry", { getProvider = function(_reg, path)
    return { provider = path:find("%.pdf$") and "mupdf" or "crengine" }
end })

for _idx, name in ipairs({ "koassistant.storage.book_store", "koassistant.storage.doc_settings",
    "koassistant.books.folder_settings", "koassistant.books.folder_settings_ui", "koassistant.books.book_groups",
    "koassistant.books.book_groups_ui", "koassistant.books.group_settings", "koassistant.books.book_settings",
    "koassistant.books.work_type", "koassistant.request.privacy_gates", "koassistant.storage.storage_registry" }) do
    stub(name, nil)
end
local UIManager = require("ui/uimanager")
local saved_tick = rawget(UIManager, "nextTick")
UIManager.nextTick = function() end
local ui = Recorder.install()
-- the open book's X-Ray, as far as the offer to rebuild it reads one
local built_type
stub("koassistant.artifacts.action_cache", {
    get = function() end, getXrayLadder = function() end, isStoryGuide = function() return false end,
    parsedXrayFor = function() return built_type and { data = { type = built_type } } or nil end,
})

local BookStore = require("koassistant.storage.book_store")
local SafeDocSettings = require("koassistant.storage.doc_settings")
local FolderSettings = require("koassistant.books.folder_settings")
local BookGroups = require("koassistant.books.book_groups")
local WorkType = require("koassistant.books.work_type")
local BS = require("koassistant.books.book_settings")
local GroupSettings = require("koassistant.books.group_settings")
local MessageBuilder = require("koassistant.request.message_builder")
local Templates = require("koassistant.prompts.templates")
local normalizeXrayType = require("koassistant.prompts.actions").normalizeXrayType

local TYPE, RESEARCH, XRAY_TYPE, SPOILER = BS.KEY_TYPE, BS.KEY_RESEARCH, BS.KEY_XRAY_TYPE, BS.KEY_SPOILER_FREE
local A, B, LONG, PDF = "/lib/Papers/a.epub", "/lib/Papers/b.epub", "/lib/Papers/long.epub", "/lib/Papers/c.pdf"
local DOI, ARXIV = "10.1000/182", "10.48550/arXiv.2201.11903"
local WIKIPEDIA, ISBN = "wikipedia_en_342342_1261111111", "calibre:12\nISBN:9780141439600"

local features, plugin, ticks
local function fresh(folder_values)
    for _idx, t in ipairs({ files, stores, metadata }) do for k in pairs(t) do t[k] = nil end end
    for _idx, path in ipairs({ A, B, LONG, PDF }) do files[path] = true end
    local groups_mem = {}
    BookGroups._setStoreForTests({ readSetting = function(_s, key) return groups_mem[key] end,
        saveSetting = function(_s, key, value) groups_mem[key] = value end, flush = function() end })
    BookStore._resetForTests()
    FolderSettings._setForTests({ folders = folder_values or {} })
    features = {}
    ticks = 0
    plugin = { settings = { readSetting = function() return features end, saveSetting = function() end,
        flush = function() end }, updateConfigFromSettings = function() end,
        _scheduleXrayLadderPromotion = function() ticks = ticks + 1 end }
    built_type = nil
    for i = #ui.stack, 1, -1 do ui.stack[i] = nil end
    ui.shown = {}
end
local function bookOf(path) return SafeDocSettings.resolve(path or A) end
-- What a text's file is known to hold: a DOI (kept with the text), its pages (nil = it was
-- never opened), what its first page said, KOReader's identifiers of it
local function given(path, doi, pages, first_page, identifiers)
    metadata[path] = { doc_pages = pages, doc_props = { identifiers = identifiers } }
    bookOf(path):saveSetting("koassistant_doi", doi)
    bookOf(path):saveSetting("koassistant_first_page", first_page)
end
local function typeOf(path) return BS.resolveType(bookOf(path), features) end
local function rows() return table.concat(ui:texts(), " | ") end
local function marked()
    local out = {}
    for _idx, text in ipairs(ui:texts()) do
        out[#out + 1] = text:match("^● (.*)$") or text:match("^%[(.*)%]$")
    end
    return table.concat(out, " / ")
end
local function open(target, more)
    local opts = { plugin = plugin, document_path = A, target_override = target or "book" }
    for k, v in pairs(more or {}) do opts[k] = v end
    BS.showTypePicker(opts)
end
-- A group of these books, whose members follow it for a key it sets
local function groupOf(values, ...)
    local g = BookGroups.create("Course")
    for _idx, path in ipairs({ ... }) do BookGroups.addBook(g.id, path) end
    for key, value in pairs(values) do
        BookGroups.setSetting(g.id, key, value)
        for _idx, path in ipairs({ ... }) do bookOf(path):saveSetting(key, BookStore.marker(g.id)) end
    end
    return g
end

-- ------------------------------------------------------------------ the list
print("\n  [the list]")

test("every Type has its name, its word and its two or three sentences", function()
    local seen = {}
    for _idx, t in ipairs(WorkType.LIST) do
        ok(not seen[t.id], "twice: " .. t.id)
        seen[t.id] = true
        ok(WorkType.label(t.id) ~= WorkType.label(WorkType.AUTO), "its own name: " .. t.id)
        ok(type(t.word) == "string" and t.word == t.word:lower(), "a word that stands inside a sentence: " .. t.id)
        eq(normalizeXrayType(t.xray), t.xray, "a shape an X-Ray knows: " .. t.id)
        eq(WorkType.clean(t.id), t.id)
        local about = WorkType.about(t.id)
        ok(#about < 330 and not about:find("\226\128\148", 1, true), t.id .. ": " .. about)
        eq(about:find("Spoiler protection is off.", 1, true) ~= nil, WorkType.nothingToSpoil(t.id), t.id)
        eq(about:find("research", 1, true) ~= nil, WorkType.isResearch(t.id), t.id)
    end
    eq(WorkType.word("fiction"), "book", "a novel is named as what it is to anybody")
    eq(WorkType.word("nonfiction"), "book")
    eq(WorkType.word("academic_book"), "academic book")
    eq(WorkType.heading("academic book"), "Academic book")
    eq(WorkType.word(nil), nil); eq(WorkType.heading(nil), nil)
    eq(WorkType.label(nil), "Automatic"); eq(WorkType.word(WorkType.AUTO), nil)
    ok(WorkType.about(nil):find("The AI is told the title alone", 1, true), WorkType.about(nil))
end)

test("Automatic says which sign it goes by, and what follows from it", function()
    local cases = {
        { { found = "doi", type = "paper", nothing_to_spoil = true }, "has a DOI or an arXiv number", "that this is a paper", true },
        { { found = "doi", type = "paper" }, "has a DOI or an arXiv number", "that this is a paper", false },
        { { found = "doi", type = "academic_book" }, "is long and has a DOI", "that this is an academic book", false },
        { { found = "page", type = "paper", nothing_to_spoil = true }, "The first page looks like a paper's", "that this is one", true },
        { { found = "web", type = "article", nothing_to_spoil = true }, "It was saved from the web", "that this is an article", true },
        { { found = "number", type = "book" }, "has the number of a book or belongs to a series", "that this is a book", false },
    }
    for _idx, c in ipairs(cases) do
        local about = WorkType.about(WorkType.AUTO, c[1])
        ok(about:find(c[2], 1, true) and about:find(c[3], 1, true), about)
        eq(about:find("Spoiler protection is off, unless you turn it on for this text.", 1, true) ~= nil, c[4], about)
        eq(about:find("For the X-Ray made for papers, pick Paper.", 1, true) ~= nil, c[1].type == "paper", about)
        eq(about:find("the AI decides", 1, true) ~= nil, c[1].type ~= "paper", about)
        ok(#about < 330 and not about:find("\226\128\148", 1, true), about)
    end
end)

test("a typed word: one line, no quotes and no braces, cut between two letters; a listed name is that Type", function()
    eq(WorkType.fromWord("Sermon"), "own:Sermon")
    eq(WorkType.fromWord("  lecture\n notes: "), "own:lecture notes")
    eq(WorkType.fromWord('a "{title}" thing'), "own:a title thing")
    eq(WorkType.fromWord("Paper"), "paper"); eq(WorkType.fromWord("academic book"), "academic_book")
    eq(WorkType.fromWord("Automatic"), WorkType.AUTO)
    eq(WorkType.fromWord(" \n "), nil); eq(WorkType.fromWord(""), nil); eq(WorkType.fromWord(7), nil)
    eq(WorkType.fromWord("bad \xff byte"), nil, "bytes that are no text")
    local long = WorkType.fromWord(string.rep("ä", 100))
    ok(#long <= WorkType.MAX_WORD + #WorkType.OWN and #long % 2 == #WorkType.OWN % 2, "whole letters: " .. #long)
    local own = WorkType.fromWord("Sermon")
    eq(WorkType.word(own), "Sermon"); eq(WorkType.label(own), "Sermon"); eq(WorkType.heading("sermon"), "Sermon")
    eq(WorkType.xrayShape(own), nil); eq(WorkType.nothingToSpoil(own), false); eq(WorkType.isResearch(own), false)
    ok(WorkType.about(own):find("The AI is told what it is: Sermon.", 1, true), WorkType.about(own))
end)

test("a stored value of no version this one knows counts as nothing set", function()
    eq(WorkType.clean("poem"), nil); eq(WorkType.clean(true), nil); eq(WorkType.clean(nil), nil)
    eq(WorkType.clean("own:"), nil); eq(WorkType.clean("own:Poem"), "own:Poem")
    fresh()
    bookOf():saveSetting(TYPE, "a kind of later")
    features.work_type = "article"
    eq(typeOf().type, "article")
end)

test("the reader's words: the newest first, each once whatever its case, taken out again", function()
    local f = {}
    f.own_work_types = WorkType.withOwn(f, "own:Sermon")
    f.own_work_types = WorkType.withOwn(f, "own:Comic")
    f.own_work_types = WorkType.withOwn(f, "own:sermon")
    eq(table.concat(f.own_work_types, " "), "sermon Comic")
    f.own_work_types = WorkType.withOwn(f, "own:sermon", true)
    eq(table.concat(WorkType.ownValues(f), " "), "own:Comic")
    eq(#WorkType.ownValues({ own_work_types = "damaged" }), 0); eq(#WorkType.ownValues(nil), 0)
end)

-- ------------------------------------------------------------------ who decides
print("\n  [who decides]")

test("the text, the group it follows, the nearest folder, the folders above, all texts, then a sign", function()
    fresh({ ["/lib"] = { [TYPE] = "manual" }, ["/lib/Papers"] = { [TYPE] = "article" } })
    features.work_type = "textbook"
    given(A, DOI)
    local g = groupOf({ [TYPE] = "fiction" }, A)
    local ds = bookOf()
    ds:saveSetting(TYPE, "own:Sermon")
    local t = typeOf()
    eq(t.type, "own:Sermon"); eq(t.layer, "own")
    ds:saveSetting(TYPE, BookStore.marker(g.id))
    t = typeOf()
    eq(t.type, "fiction"); eq(t.layer, "group"); eq(t.source, g.id)
    ds:delSetting(TYPE)
    t = typeOf()
    eq(t.type, "article"); eq(t.layer, "folder"); eq(t.source, "/lib/Papers")
    FolderSettings.set("/lib/Papers", { [TYPE] = FolderSettings.UNSET })
    eq(typeOf().type, "manual", "the folder above")
    FolderSettings.set("/lib", { [TYPE] = FolderSettings.UNSET })
    t = typeOf()
    eq(t.type, "textbook"); eq(t.layer, "global")
    features.work_type = nil
    t = typeOf()
    eq(t.type, "paper"); eq(t.found, "doi"); eq(t.layer, nil)
end)

test("Automatic picked near wins over a Type set farther away, and the sign counts again", function()
    fresh()
    features.work_type = "book"
    given(A, DOI)
    eq(typeOf().type, "book", "for all texts: a book, whatever its file says")
    bookOf():saveSetting(TYPE, WorkType.AUTO)
    local t = typeOf()
    eq(t.type, "paper"); eq(t.found, "doi"); eq(t.value, WorkType.AUTO)
    eq(typeOf(B).type, "book")
end)

test("the signs in their order: a DOI, a paper's first page, where it was saved from, a book's number", function()
    fresh()
    local function signs(...)
        given(A, ...)
        local t = typeOf()
        return tostring(t.type) .. " by " .. tostring(t.found)
    end
    eq(signs(DOI, 30, "paper", WIKIPEDIA .. "\n" .. ISBN), "paper by doi")
    eq(signs(false, 30, "paper", WIKIPEDIA .. "\n" .. ISBN), "paper by page")
    eq(signs(false, 30, false, WIKIPEDIA .. "\n" .. ISBN), "article by web")
    eq(signs(false, 30, false, ISBN), "book by number")
    eq(signs(false, 30, false, "calibre:12"), "nil by nil")
    -- a first page like a paper's in front of a whole book (a thesis, a collection) makes no paper of it
    eq(signs(false, 400, "paper", nil), "nil by nil"); eq(signs(false, 400, "paper", ISBN), "book by number")
    eq(signs(false, nil, "paper", nil), "nil by nil", "nor in one nobody has counted the pages of")
    eq(signs(ARXIV, 400), "paper by doi", "arXiv's own are papers, whatever their length")
    metadata[A] = { doc_props = { series = "The Crossing" } }
    bookOf():saveSetting("koassistant_doi", false)
    eq(typeOf().type, "book"); eq(typeOf().found, "number")
    -- a file nobody opened is known by its name alone
    files["/lib/[w-id_12] Tolls.epub"], files["/lib/2201.11903v6.pdf"] = true, true
    eq(typeOf("/lib/[w-id_12] Tolls.epub").type, "article")
    eq(typeOf("/lib/2201.11903v6.pdf").type, "paper")
    eq(bookOf("/lib/2201.11903v6.pdf"):readSetting("koassistant_doi"), nil, "and nothing is kept for it")
    -- and what somebody set stands over all of them
    given(A, DOI, 30, "paper", ISBN)
    features.work_type = "manual"
    local t = typeOf()
    eq(t.type, "manual"); eq(t.found, nil); eq(t.nothing_to_spoil, true)
end)

test("the open text's own file is looked at the first time anybody asks, whoever that is", function()
    local READER = "apps/reader/readerui"
    local before = package.loaded[READER]
    local function readerWith(line)
        local reads = 0
        package.loaded[READER] = { instance = { doc_settings = bookOf(PDF), document = { file = PDF,
            info = { has_pages = true, number_of_pages = 12 },
            getPageText = function() reads = reads + 1; return line end } } }
        return function() return reads end
    end
    local good, err = pcall(function()
        for name, ask in pairs({
            ["its Type"] = function() return typeOf(PDF).type == "paper" end,
            ["the word for the AI"] = function() return BS.typeWord(bookOf(PDF), features) == "paper" end,
            ["research"] = function() return BS.resolveResearch(bookOf(PDF), features) end,
            ["spoiler protection"] = function() return not BS.resolveSpoilerPosture(bookOf(PDF), features).protected end,
        }) do
            fresh()
            metadata[PDF] = { doc_pages = 12 }
            local reads = readerWith("doi:10.1234/on-the-page")
            ok(ask(), name); ok(ask(), name)
            eq(reads(), 1, name .. ": one look")
            eq(typeOf(A).type, nil, "another text is not opened")
        end
        -- a Type somebody picked needs no look
        fresh()
        metadata[PDF] = { doc_pages = 12 }
        bookOf(PDF):saveSetting(TYPE, "manual")
        local reads = readerWith("doi:10.1234/on-the-page")
        eq(typeOf(PDF).type, "manual"); eq(reads(), 0)
    end)
    package.loaded[READER] = before
    if not good then error(err, 0) end
end)

test("a DOI: a paper, and an academic book where the text is long", function()
    fresh()
    eq(typeOf().type, nil, "no sign")
    given(A, false)
    eq(typeOf().type, nil, "looked for and not found")
    given(A, DOI, 120)
    eq(typeOf().type, "paper", "120 screens of a text that flows")
    given(LONG, DOI, 150)
    eq(typeOf(LONG).type, "academic_book")
    given(PDF, DOI, 99)
    eq(typeOf(PDF).type, "paper")
    given(PDF, DOI, 100)
    eq(typeOf(PDF).type, "academic_book", "100 pages of a PDF")
    -- one the request knows before the book's settings do
    eq(BS.resolveType(bookOf(B), features, { doi = DOI }).type, "paper")
    eq(BS.typeWord(bookOf(B), features, { doi = DOI }), "paper"); eq(BS.typeWord(bookOf(B), features), nil)
end)

-- ------------------------------------------------------------------ what was set before
print("\n  [what a reader had set before]")

test("Research Mode: On is a paper, Off is Automatic under which nothing is taken for one, at every place", function()
    local places = {
        { "a text", function(v) bookOf():saveSetting(RESEARCH, v) end },
        { "a group", function(v) groupOf({ [RESEARCH] = v }, A) end },
        { "a folder", function(v) FolderSettings.set("/lib/Papers", { [RESEARCH] = v }) end },
        { "all texts", function(v) features.research_mode = v end },
    }
    for _idx, place in ipairs(places) do
        fresh()
        given(A, DOI, 400)
        place[2](true)
        local t = typeOf()
        eq(t.type, "paper", place[1]); eq(t.older, true, place[1])
        eq(BS.resolveResearch(bookOf(), features), true, place[1])
        eq((BS.resolveXrayType(bookOf(), features)), "academic", place[1] .. ": its X-Ray too")
        eq(BS.resolveSpoilerPosture(bookOf(), features).protected, false, place[1])
        fresh()
        given(A, DOI)
        place[2](false)
        -- (Off for all texts, as shipped, never kept a DOI from counting)
        local off = place[1] ~= "all texts"
        eq(typeOf().type, not off and "paper" or nil, place[1])
        eq(BS.resolveResearch(bookOf(), features), not off, place[1])
        given(A, false, 30, "paper", WIKIPEDIA)
        eq(typeOf().type, off and "article" or "paper", place[1] .. ": the signs of anything else count all the same")
    end
end)

test("the nearest place that says something decides; in one place a Type stands over the older setting", function()
    fresh({ ["/lib"] = { [TYPE] = "article" }, ["/lib/Papers"] = { [RESEARCH] = true } })
    eq(typeOf().type, "paper", "Research Mode of the nearer folder")
    bookOf():saveSetting(TYPE, "manual")
    eq(typeOf().type, "manual")
    bookOf():saveSetting(RESEARCH, true)
    eq(typeOf().type, "manual", "in one place the Type")
    bookOf():delSetting(TYPE)
    eq(typeOf().type, "paper")
end)

test("the type of new X-Rays as set before: the X-Ray's alone, until a Type stands as near", function()
    fresh()
    local ds = bookOf()
    ds:saveSetting(XRAY_TYPE, "nonfiction")
    local shape, layer, older = BS.resolveXrayType(ds, features)
    eq(shape, "nonfiction"); eq(layer, "book"); eq(older, true)
    eq(typeOf().type, nil, "it says nothing about the text")
    features.work_type = "fiction"
    eq((BS.resolveXrayType(ds, features)), "nonfiction", "a Type for all texts is farther away")
    ds:saveSetting(TYPE, "fiction")
    shape, layer, older = BS.resolveXrayType(ds, features)
    eq(shape, "fiction"); eq(layer, "book"); eq(older, false)
    -- "auto" there left it to the AI, and to Research Mode
    fresh()
    features.xray_default_type = "nonfiction"
    ds = bookOf()
    ds:saveSetting(XRAY_TYPE, "auto")
    eq((BS.resolveXrayType(ds, features)), nil)
    ds:saveSetting(RESEARCH, true)
    eq((BS.resolveXrayType(ds, features)), "academic")
end)

-- ------------------------------------------------------------------ what follows from it
print("\n  [what follows from it]")

test("a new X-Ray: the Type's shape; by itself fiction or nonfiction, never a paper's", function()
    fresh()
    local want = { book = false, fiction = "fiction", nonfiction = "nonfiction", academic_book = "nonfiction",
        textbook = "nonfiction", paper = "academic", article = "nonfiction", manual = "nonfiction" }
    for _idx, t in ipairs(WorkType.LIST) do
        bookOf():saveSetting(TYPE, t.id)
        eq((BS.resolveXrayType(bookOf(), features)), want[t.id] or nil, t.id)
    end
    fresh()
    given(A, DOI)
    local shape, layer = BS.resolveXrayType(bookOf(), features)
    eq(shape, nil, "a DOI: the AI tells fiction from nonfiction"); eq(layer, nil)
end)

test("research: a paper, picked or by its sign, and a text with a DOI whose Type nobody set", function()
    fresh()
    for _idx, t in ipairs(WorkType.LIST) do
        bookOf():saveSetting(TYPE, t.id)
        eq(BS.resolveResearch(bookOf(), features), t.id == "paper", t.id)
    end
    given(LONG, DOI, 400)
    eq(BS.resolveResearch(bookOf(LONG), features), true, "an academic book by its sign, as before")
    bookOf(LONG):saveSetting(TYPE, "academic_book")
    eq(BS.resolveResearch(bookOf(LONG), features), false, "picked: it keeps people and arguments, no paper's handling")
    given(B, false, 30, "paper")
    eq(BS.resolveResearch(bookOf(B), features), true, "a paper by its first page")
    given(B, false, 30, false, WIKIPEDIA)
    eq(BS.resolveResearch(bookOf(B), features), false); eq(typeOf(B).type, "article")
end)

test("spoiler protection: off for a picked Type with nothing to spoil, over the text's own row", function()
    fresh()
    local off = { academic_book = true, textbook = true, paper = true, article = true, manual = true }
    for _idx, t in ipairs(WorkType.LIST) do
        local ds = bookOf()
        ds:saveSetting(TYPE, t.id)
        ds:saveSetting(SPOILER, true)
        local p = BS.resolveSpoilerPosture(ds, features)
        eq(p.protected, not off[t.id], t.id)
        eq(p.reason, off[t.id] and "type" or "book", t.id)
        eq(p.type, off[t.id] and t.id or nil, t.id)
        eq(BS.resolveSpoilerPosture(ds, features, { session = true }).protected, true, "a chat's own chip wins")
        eq((BS.resolveXrayPosture(ds, features)), off[t.id] and "full" or "track", t.id)
        -- the row says why, and keeps showing the text's own value
        eq(BS.spoilerRowText(ds, features), off[t.id]
            and "Spoiler protection: On (off: Type is " .. WorkType.label(t.id) .. ")" or "Spoiler protection: On")
    end
    metadata[B] = { summary = { status = "complete" } }
    eq(BS.spoilerRowText(bookOf(B), features), "Spoiler protection: Follow global (On) (off: book finished)")
    bookOf(B):saveSetting(SPOILER, true)
    eq(BS.spoilerRowText(bookOf(B), features), "Spoiler protection: On", "On for the book itself counts, finished or not")
    bookOf(B):saveSetting(TYPE, "paper")
    eq(BS.resolveSpoilerPosture(bookOf(B), features).reason, "type", "a Type with nothing to spoil still stands over both")
end)

test("spoiler protection by a sign: off for an article and for a paper that is one, never for whatever has a DOI", function()
    local cases = {
        { true, nil, "no sign" },
        { true, "paper", "a DOI, and nobody has counted the pages", DOI },
        { true, "academic_book", "a DOI and a book's length: a university press prints novels too", DOI, 400 },
        { false, "paper", "a DOI, and short", DOI, 30 },
        { false, "paper", "arXiv's, short or long", ARXIV, 400 },
        { false, "paper", "arXiv's by its name, never opened", ARXIV },
        { false, "paper", "a paper's first page", false, 30, "paper" },
        { false, "article", "saved from the web", false, 9, false, WIKIPEDIA },
        { true, "book", "a book's number", false, 400, false, ISBN },
    }
    for _idx, c in ipairs(cases) do
        fresh()
        given(A, c[4], c[5], c[6], c[7])
        local ds = bookOf()
        local p = BS.resolveSpoilerPosture(ds, features)
        eq(typeOf().type, c[2], c[3]); eq(p.protected, c[1], c[3])
        eq(BS.typeWithoutSpoilers(ds, features), not c[1] and c[2] or nil, c[3])
        eq((BS.resolveXrayPosture(ds, features)), c[1] and "track" or "full", c[3])
        if not c[1] then
            eq(p.reason, "type"); ok(p.found, c[3])
            eq(BS.spoilerRowText(ds, features), "Spoiler protection: Follow global (On) (off: Type is " .. WorkType.label(c[2]) .. ")")
            local note = BS.spoilerSpec().note({ doc_settings = ds, features = features })
            ok(note:find("Off here by itself: the Type is " .. WorkType.label(c[2]) .. ",", 1, true), note)
            -- (nobody picked that Type: what is set for the text stands over it, a chat's own button over both)
            ds:saveSetting(SPOILER, true)
            p = BS.resolveSpoilerPosture(ds, features)
            eq(p.protected, true, c[3]); eq(p.reason, "book")
            eq((BS.resolveXrayPosture(ds, features)), "track", c[3])
            eq(BS.spoilerRowText(ds, features), "Spoiler protection: On")
            eq(BS.resolveSpoilerPosture(ds, features, { session = false }).protected, false)
            ds:delSetting(SPOILER)
            features.spoiler_free_chat = true
            eq(BS.resolveSpoilerPosture(ds, features).protected, false, c[3] .. ": the value for all texts is no pick for this one")
        end
    end
    -- On for a folder or a group is somebody's pick too
    fresh({ ["/lib/Papers"] = { [SPOILER] = true } })
    given(A, DOI, 30)
    eq(BS.resolveSpoilerPosture(bookOf(), features).protected, true)
    fresh()
    given(A, DOI, 30)
    groupOf({ [SPOILER] = true }, A)
    eq(BS.resolveSpoilerPosture(bookOf(), features).protected, true)
end)

-- ------------------------------------------------------------------ the picker
print("\n  [the picker]")

test("for a text: every Type, what the picked one does, and what a pick ends", function()
    fresh()
    given(A, DOI)
    local ds = bookOf()
    ds:saveSetting(RESEARCH, false); ds:saveSetting(XRAY_TYPE, "fiction")
    open()
    eq(rows(), "[For this book] | Global | ○ Follow global (Automatic) | ● Automatic (Paper) | ○ Book | ○ Fiction | ○ Nonfiction"
        .. " | ○ Academic book | ○ Textbook | ○ Paper | ○ Article | ○ Manual | Your own word… | Close")
    ok(ui:top().title:find("Research Mode was turned off before, so that does not count", 1, true), ui:top().title)
    ok(ui:top().title:find("New X-Rays: Fiction, set before.", 1, true), ui:top().title)
    ui:tap("○ Article")
    eq(ds:readRaw(TYPE), "article"); eq(ds:readRaw(RESEARCH), nil); eq(ds:readRaw(XRAY_TYPE), nil)
    eq(ticks, 1, "a checkpoint that waited may show now")
    eq(BS.typeLabel(ds, features), "Article")
    eq(BS.xrayTypeRowLabel(ds, features), "Nonfiction (Type: Article)")
    open()
    ok(ui:top().title:find("Type\nThe AI is told that it is an article.", 1, true) == 1, ui:top().title)
    eq(marked(), "For this book / Article")
    ui:tap("○ Automatic (Paper)")
    eq(ds:readRaw(TYPE), WorkType.AUTO)
    eq(BS.typeLabel(ds, features), "Automatic (Paper)", "the sign counts again")
    open()
    ui:tap("○ Follow global (Automatic)")
    eq(ds:readRaw(TYPE), nil)
end)

test("for a text a sign knows: the picker says which, and a pick stands over it", function()
    fresh()
    given(A, false, 9, false, WIKIPEDIA)
    open()
    ok(rows():find("● Follow global (Automatic) | ○ Automatic (Article)", 1, true), rows())
    ok(ui:top().title:find("Type\nIt was saved from the web, so the AI is told that this is an article.", 1, true) == 1, ui:top().title)
    ok(ui:top().title:find("Spoiler protection is off, unless you turn it on for this text.", 1, true), ui:top().title)
    ui:tap("○ Fiction")
    eq(BS.typeLabel(bookOf(), features), "Fiction")
    eq(BS.resolveSpoilerPosture(bookOf(), features).protected, true, "a story saved from the web")
    -- (Research Mode off from before keeps only a paper's signs from counting: nothing to explain)
    fresh()
    given(A, false, 9, false, WIKIPEDIA)
    bookOf():saveSetting(RESEARCH, false)
    open()
    ok(ui:top().title:find("It was saved from the web", 1, true), ui:top().title)
end)

test("for all texts: the older two end with it, and a text that follows says so", function()
    fresh()
    features.research_mode, features.xray_default_type = true, "nonfiction"
    open("global")
    eq(marked(), "Global / Paper", "Research Mode for all texts is Paper for all")
    ui:tap("○ Article")
    eq(features.work_type, "article")
    eq(features.research_mode, false, "a key taken out would stay in the running configuration")
    eq(features.xray_default_type, "auto")
    eq(typeOf().type, "article"); eq((BS.resolveXrayType(bookOf(), features)), "nonfiction")
    eq(BS.typeLabel(bookOf(), features), "Follow global (Article)")
    fresh()
    open("global")
    ui:tap("○ Manual")
    eq(features.research_mode, nil, "nothing is written that was never set"); eq(features.xray_default_type, nil)
end)

test("a word of the reader's own: typed once, in the list from then on, taken out by a long press", function()
    fresh()
    open()
    ui:tap("Your own word…")
    ui:type("Sermon")
    ui:tap("Save")
    eq(bookOf():readRaw(TYPE), "own:Sermon")
    eq(table.concat(features.own_work_types, "|"), "Sermon")
    open("book", { document_path = B })
    ok(ui:has("○ Sermon"), rows())
    ui:tap("Your own word…")
    ui:type("Paper")
    ui:tap("Save")
    eq(bookOf(B):readRaw(TYPE), "paper", "a listed name is that Type")
    eq(table.concat(features.own_work_types, "|"), "Sermon", "and no word of the reader's own")
    open("book", { document_path = B })
    local own_row
    for _idx, r in ipairs(ui:top().buttons) do
        for _j, b in ipairs(r) do if b.text == "○ Sermon" then own_row = b end end
    end
    own_row.hold_callback()
    ui:tap("Take out")
    eq(#features.own_work_types, 0)
    ok(not ui:has("○ Sermon"), "the picker again, without it: " .. rows())
    ui:tap("Close")
    open()
    ok(marked():find("Sermon", 1, true), "a text that has it keeps it, and its list shows it: " .. marked())
    ui:tap("Your own word…")
    ui:tap("Cancel")
    ok(marked():find("Sermon", 1, true), "Cancel leads back")
end)

test("a folder's and a group's: what a text follows, and Follow global that passes the folder by", function()
    fresh({ ["/lib/Papers"] = { [RESEARCH] = true } })
    open()
    ok(rows():find("○ Follow global (Automatic) | ● Follow folder Papers (Paper)", 1, true), rows())
    eq(BS.typeLabel(bookOf(), features), "Follow folder Papers (Paper)")
    ui:tap("○ Follow global (Automatic)")
    ok(BookStore.isGlobalMarker(bookOf():readRaw(TYPE)))
    eq(typeOf().type, nil)
    FolderSettings.set("/lib/Papers", { [TYPE] = "article", [RESEARCH] = FolderSettings.UNSET })
    eq(typeOf().type, nil, "a Type the folder gets later is passed by too")
    -- the folder's own pick ends its older settings
    fresh({ ["/lib/Papers"] = { [RESEARCH] = true, [XRAY_TYPE] = "fiction" } })
    BS.showTypePicker({ plugin = plugin, scope = "folder", target_override = "book",
        doc_settings = FolderSettings.facade("/lib/Papers") })
    ui:tap("○ Article")
    eq(FolderSettings.get("/lib/Papers", TYPE), "article")
    eq(FolderSettings.get("/lib/Papers", RESEARCH), nil); eq(FolderSettings.get("/lib/Papers", XRAY_TYPE), nil)
end)

test("a group's pick: the books that followed it for Research Mode follow it for the Type; a text's own value stays", function()
    fresh()
    local g = groupOf({ [RESEARCH] = true }, A, B)
    bookOf(B):saveSetting(RESEARCH, false)  -- B has its own
    local facade = GroupSettings.facade(g.id, { plugin = plugin })
    BS.showTypePicker({ plugin = plugin, scope = "group", target_override = "book", doc_settings = facade })
    ok(marked():find("Paper", 1, true), marked())
    ui:tap("○ Article")
    eq(BookGroups.getSetting(g.id, TYPE), "article"); eq(BookGroups.getSetting(g.id, RESEARCH), nil)
    eq(typeOf(A).type, "article"); eq(typeOf(A).layer, "group")
    eq(bookOf(A):readRaw(RESEARCH), nil)
    eq(bookOf(B):readRaw(RESEARCH), false); eq(typeOf(B).type, nil)
    local out = GroupSettings.outOfSync(g.id)
    eq(#out, 1); eq(out[1].file, B)
    -- applied to every book: B's older value goes too
    GroupSettings.apply(g.id, { TYPE }, nil, { plugin = plugin })
    eq(typeOf(B).type, "article"); eq(bookOf(B):readRaw(RESEARCH), nil)
    eq(#GroupSettings.outOfSync(g.id), 0)
end)

test("the open text's X-Ray of another shape: the rebuild is offered, from a pick for that text alone", function()
    local later
    local function pick(file, opts)
        fresh()
        later = nil
        built_type = "fiction"
        UIManager.nextTick = function(_um, fn) later = fn end
        plugin.ui = { document = { file = A }, doc_settings = bookOf() }
        opts.plugin, opts.document_path, opts.target_override = plugin, file, opts.target_override or "book"
        BS.showTypePicker(opts)
        ui:tap("○ Manual")
        if later then later() end
        UIManager.nextTick = function() end
        return ui:top() and ui:top().text
    end
    ok(tostring(pick(A, {})):find("was built as Fiction. Rebuild it as Nonfiction?", 1, true))
    eq(pick(B, {}), nil, "another text's pick says nothing about this one")
    eq(pick(A, { target_override = "global" }), nil, "nor does a pick for all texts, from its own screen either")
    eq(pick(A, { no_rebuild_offer = true }), nil, "the form that builds one asks nothing")
end)

-- ------------------------------------------------------------------ the words of a request
print("\n  [the words of a request]")

test("the line that names a text says what it is, at every Book info level that names one", function()
    local work = { title = "T", author = "A" }
    eq(MessageBuilder.nameLine(work, "basic", false, "paper"), 'Paper: "T" by A')
    eq(MessageBuilder.nameLine(work, "title", false, "academic book"), 'Academic book: "T"')
    eq(MessageBuilder.nameLine(work, "full", true, "manual"), 'From the manual "T" by A')
    eq(MessageBuilder.nameLine(work, "basic", true, "Sermon"), 'From the Sermon "T" by A')
    local file = { title = "2201.11903", author = "", title_from_filename = true }
    eq(MessageBuilder.nameLine(file, "basic", false, "paper"),
        'Paper: no title in its metadata (file name "2201.11903", not the title)')
    eq(MessageBuilder.nameLine(file, "basic", true, "paper"),
        'From the paper with no title in its metadata (file name "2201.11903")')
end)

local function request(context, level, data)
    data._book_info_level = level
    data.book_metadata = data.book_metadata or { title = "T", author = "A", author_clause = " by A" }
    data.book_title, data.book_author = data.book_metadata.title, data.book_metadata.author
    data.book_title_from_filename = data.book_metadata.title_from_filename
    data.highlighted_text = context == "highlight" and "a passage" or nil
    return MessageBuilder.build({ prompt = { prompt = 'About "{title}", this {type}.' }, context = context,
        using_new_format = true, data = data })
end

test("an action's request: the word where the text is named, and {type} in the reader's own words", function()
    for _idx, context in ipairs({ "book", "highlight" }) do
        local out = request(context, "basic", { work_word = "manual" })
        ok(out:find(context == "book" and 'Manual: "T" by A' or 'From the manual "T" by A', 1, true), out)
        ok(out:find('About "T", this manual.', 1, true), out)
        out = request(context, "basic", {})
        ok(out:find(context == "book" and 'Title: "T" by A' or 'From "T" by A', 1, true), "nothing known: " .. out)
        ok(out:find('About "T", this text.', 1, true), out)
        -- (at Book info None the bake hands no word: nothing names the text)
        out = request(context, "none", {})
        ok(out:find("About this text, this text.", 1, true), out)
        out = request(context, "basic", { work_word = "paper",
            book_metadata = { title = "2201.11903", author = "", title_from_filename = true } })
        ok(out:find("About this paper, this paper.", 1, true), "the word stands in for a missing title: " .. out)
    end
    local out = MessageBuilder.build({ prompt = { prompt = "One {type}." }, context = "general", data = {} })
    ok(out:find("One text.", 1, true), out)
end)

test("the reminder: the long one while protection holds, a short one where the Type has nothing to spoil", function()
    eq(Templates.spoilerLine(true, "42%"), (Templates.SPOILER_FREE_NUDGE:gsub("{reading_progress}", function() return "42%" end)))
    eq(Templates.spoilerLine(true, nil), Templates.SPOILER_FREE_NUDGE_NO_PROGRESS)
    eq(Templates.spoilerLine(true, "0%"), Templates.SPOILER_FREE_NUDGE_NO_PROGRESS)
    eq(Templates.spoilerLine(false, "42%"),
        "The reader is currently at 42% of this text. There is nothing in it to spoil: answer about all of it.")
    eq(Templates.spoilerLine(false, ""), "There is nothing in this text to spoil: answer about all of it.")
    local function nudge(data)
        data.book_metadata = { title = "T" }
        return (MessageBuilder.build({ prompt = { prompt = "X{spoiler_free_nudge}" }, context = "book",
            using_new_format = true, data = data }):match("X.*$"))
    end
    eq(nudge({ nothing_to_spoil = true }), "X" .. Templates.NOTHING_TO_SPOIL_NUDGE_NO_PROGRESS)
    eq(nudge({ spoiler_free = true, reading_progress = "42%" }), "X" .. Templates.spoilerLine(true, "42%"))
    eq(nudge({ reading_progress = "42%" }), "X", "protection off for another reason: nothing is said")
end)

-- The bake's own lines, cut from dialogs.lua and run: which reminder a run's
-- prompt gets, and whether the reader's place may stand in it
local bake
do
    local f = assert(io.open(plugin_dir .. "/koassistant/ui/dialogs.lua", "r"))
    local src = f:read("*a")
    f:close()
    local a = assert(src:find('\n    if context ~= "general" and context ~= "library"\n            and not (prompt and prompt.skip_spoiler == true)',
        1, true), "the bake's spoiler block")
    local b = assert(src:find("\n    -- Build and add the consolidated message\n", a, true))
    bake = assert((loadstring or load)("local context, prompt, config, temp_config, per_book_ds, message_data,"
        .. " effective_provider, ui, is_file_browser_target, BookSettings = ...\n" .. src:sub(a, b)))
end
-- @return what the run's own words say in {spoiler_free_nudge}'s place
local function reminder(book, all_books, known)
    fresh()
    for key, value in pairs(book) do bookOf():saveSetting(key, value) end
    for key, value in pairs(all_books or {}) do features[key] = value end
    stub("koassistant.request.context_extractor", { new = function()
        return { getReadingProgress = function() return { formatted = "42%" } end }
    end })
    local data = { book_metadata = { title = "T", reading_progress = known } }
    bake("book", { prompt = "X{spoiler_free_nudge}" }, { features = features }, { features = features }, bookOf(), data,
        "anthropic", { document = { file = A } }, false, BS)
    local last = table.remove(saved)
    package.loaded[last.name] = last.value
    return (MessageBuilder.build({ prompt = { prompt = "X{spoiler_free_nudge}" }, context = "book",
        using_new_format = true, data = data }):match("X(.*)$"))
end

test("an action's own reminder: protection, a Type with nothing to spoil, protection switched off", function()
    eq(reminder({}), Templates.spoilerLine(true, "42%"))
    eq(reminder({}, nil, "40%"), Templates.spoilerLine(true, "40%"), "the place the launcher read")
    eq(reminder({ [TYPE] = "manual" }), Templates.spoilerLine(false, "42%"))
    eq(reminder({ [SPOILER] = false }), "", "off in a novel: nothing is said, as before")
end)

test("with Reading position off, no action names the reader's place, whatever its own words ask for", function()
    local off = { enable_basic_stats = false }
    eq(reminder({}, off), Templates.SPOILER_FREE_NUDGE_NO_PROGRESS)
    eq(reminder({}, off, "40%"), Templates.SPOILER_FREE_NUDGE_NO_PROGRESS)
    eq(reminder({ [TYPE] = "manual" }, off, "40%"), Templates.NOTHING_TO_SPOIL_NUDGE_NO_PROGRESS)
end)

-- ------------------------------------------------------------------ in a list
print("\n  [in a list]")

test("each Type has an emoji of its own; what is a book, or not known, has a book's", function()
    local seen = {}
    for _idx, t in ipairs(WorkType.LIST) do
        local emoji = WorkType.emoji(t.id)
        eq(emoji == "📖", t.word == "book", t.id)
        ok(emoji == "📖" or not seen[emoji], "twice: " .. emoji)
        seen[emoji] = true
    end
    ok(not seen[WorkType.emoji("own:Sermon")], "a typed word has one too")
    for _idx, value in ipairs({ "auto", "sculpture" }) do eq(WorkType.emoji(value), "📖", value) end
    eq(WorkType.emoji(nil), "📖")
end)

test("a row's emoji is read when the row is drawn, never for the rows of the other pages", function()
    fresh({ ["/lib/Papers"] = { [TYPE] = "article" } })
    files["/elsewhere/novel.epub"] = true
    local opened = 0
    local DocSettings = package.loaded["docsettings"]
    local open_file = DocSettings.open
    DocSettings.open = function(...) opened = opened + 1 return open_file(...) end
    local function row(path, icons)
        return BS.withTypeEmoji({ text = "A Name", mandatory = "3" }, path, { features = features, enable_emoji = icons })
    end
    local plain = row(A, false)
    ok(plain.text == "A Name" and plain.text_func == nil, "without icons the row is the name")
    local inside, outside = row(A, true), row("/elsewhere/novel.epub", true)
    eq(inside.text, "📖 A Name", "what KOReader measures every row by")
    eq(opened, 0, "building the list opens no file")
    eq(inside.text_func(), "📰 A Name", "its folder says so")
    eq(outside.text_func(), "📖 A Name", "nobody said anything")
    bookOf():saveSetting(TYPE, "own:Sermon")
    eq(inside.text_func(), WorkType.emoji("own:Sermon") .. " A Name", "a pick made since, at the next draw")
    given(B, DOI, 12)
    bookOf(B):saveSetting(TYPE, "auto")
    eq(row(B, true).text_func(), "🔬 A Name", "a sign in the file")
    DocSettings.open = function() error("cannot be read") end
    eq(outside.text_func(), "📖 A Name", "a file that cannot be read costs its emoji alone")
    DocSettings.open = open_file
end)

test("every list that names texts asks for the emoji: a book's stands nowhere before a name by hand", function()
    local found = {}
    local p = assert(io.popen('cd "' .. plugin_dir .. '" && find main.lua koassistant -name "*.lua"'))
    for path in p:lines() do
        local f = assert(io.open(plugin_dir .. "/" .. path, "r"))
        for line in f:lines() do
            local at = line:find('%f[%w]getEmojiText%("📖"') or line:find('%f[%w]E%("📖"')
                or line:find('%f[%w]getEmojiText%("\\u{1F4D6}"') or line:find('%f[%w]E%("\\u{1F4D6}"')
            if at then found[#found + 1] = path .. ": " .. line end
        end
        f:close()
    end
    p:close()
    eq(#found, 1, table.concat(found, "\n"))
    ok(found[1]:find("book_page.lua", 1, true) and found[1]:find('_("Open Book")', 1, true), found[1])
end)

-- ------------------------------------------------------------------ restore everything
FolderSettings._setForTests(nil)
BookGroups._setStoreForTests(nil)
ui:restore()
UIManager.nextTick = saved_tick
_G.G_reader_settings = saved_grs
for i = #saved, 1, -1 do package.loaded[saved[i].name] = saved[i].value end
os.remove(TMP .. "/" .. FolderSettings.FILE)
os.remove(TMP)

return TestRunner:summary()
