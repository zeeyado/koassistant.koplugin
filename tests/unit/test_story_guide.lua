-- A story guide file read, lined up with a copy of its book, and shown as far as a reader has
-- read (koassistant/xray/story_guide.lua, B840).
--
-- The fixture (tests/fixtures/story_guide/) is an invented text of four chapters and a guide
-- for it, written by tests/tools/make_story_guide_fixture.py: a second reading of the file
-- format in Python, so the letters, the fingerprints and the places the module is held against
-- here were not made by the module. What a reader may see at each chapter's end is written out
-- by hand below.
--
-- Letters beyond ASCII need the app's utf8proc, a packed file its zlib: those cases run where
-- the module says it has them (KOReader's LuaJIT) and are skipped in a plain Lua, where the
-- module must say so itself.
--
-- Run: lua tests/unit/test_story_guide.lua  (or lua tests/run_tests.lua --unit)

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
local StoryGuide = require("koassistant.xray.story_guide")
local json = require("json")

local function readFile(name)
    local f = assert(io.open(plugin_dir .. "/tests/fixtures/story_guide/" .. name, "rb"))
    local content = f:read("*a")
    f:close()
    return content
end

local BOOK = readFile("book.txt")
local GUIDE_JSON = readFile("guide.json")
local RAW = json.decode(GUIDE_JSON)
local PLACES = RAW.fixture.places -- name -> { spot, letters }
local VECTORS = json.decode(readFile("vectors.json"))

local function guide()
    return assert(StoryGuide.read(GUIDE_JSON))
end

-- the book's chapters as the fixture's generator cuts them: a "## " line opens one
local function chapters(book)
    local out = {}
    for line in book:gmatch("[^\n]*\n") do
        if line:sub(1, 3) == "## " then out[#out + 1] = "" end
        out[#out] = out[#out] .. line
    end
    return out
end
local CHAPTERS = chapters(BOOK)

local function scanned(g, text, cut)
    local scan = StoryGuide.newScan(g)
    cut = cut or #text
    local at = 1
    while at <= #text do
        -- never inside a character: a piece ends before a lead byte or an ASCII byte
        local stop = math.min(at + cut - 1, #text)
        while stop < #text and text:byte(stop + 1) >= 0x80 and text:byte(stop + 1) < 0xC0 do stop = stop + 1 end
        scan:feed(text:sub(at, stop))
        at = stop + 1
    end
    return scan:finish()
end

local function names(items, key)
    local out = {}
    for i, item in ipairs(items or {}) do out[i] = item[key or "name"] end
    return table.concat(out, " | ")
end

local function byName(items, name, key)
    for _i, item in ipairs(items or {}) do
        if item[key or "name"] == name then return item end
    end
end

-- ------------------------------------------------------------------ the letters and the hashes

TestRunner:test("letters: the fixture's ASCII vectors, letter for letter", function()
    local checked = 0
    for _i, v in ipairs(VECTORS) do
        if not v.text:find("[\128-\255]") then
            local got = StoryGuide.letters(v.text)
            TestRunner:assertEqual(table.concat(got, ","), table.concat(v.letters, ","), "letters of: " .. v.text:sub(1, 30))
            checked = checked + 1
        end
    end
    TestRunner:assertTrue(checked >= 1, "an ASCII vector is in the fixture")
end)

TestRunner:test("letters: punctuation of other scripts counts for nothing, with or without utf8proc", function()
    local got = StoryGuide.letters("a — “b” … c’d")
    TestRunner:assertEqual(table.concat(got, ","), "97,98,99,100", "dash, quotes, ellipsis and apostrophe are skipped")
end)

TestRunner:test("letters: other scripts, where the app's utf8proc is there", function()
    if not StoryGuide.foldsUnicode() then
        TestRunner:assertFalse(StoryGuide.foldsUnicode(), "a plain Lua says it folds no other script")
        return
    end
    for _i, v in ipairs(VECTORS) do
        local got = StoryGuide.letters(v.text)
        TestRunner:assertEqual(table.concat(got, ","), table.concat(v.letters, ","), "letters of: " .. v.text:sub(1, 30))
    end
end)

TestRunner:test("the whole book: as many letters as the guide says, whatever the pieces it is fed in", function()
    local g = guide()
    for _i, cut in ipairs({ #BOOK, 1, 7, 64, 333 }) do
        local fit = scanned(g, BOOK, cut)
        TestRunner:assertEqual(fit.letters, RAW.book.letters, "letters, fed in pieces of " .. cut)
        TestRunner:assertEqual(fit.found, #RAW.fixture.landmarks, "every landmark found, pieces of " .. cut)
    end
end)

TestRunner:test("landmarks: each found where the guide has it, in the same text", function()
    local fit = scanned(guide(), BOOK, 50)
    TestRunner:assertEqual(fit.fit, "fits", "the same text fits")
    TestRunner:assertEqual(fit.share, 1, "every stretch located")
    for i, anchor in ipairs(fit.anchors) do
        TestRunner:assertEqual(anchor.guide, RAW.fixture.landmarks[i], "landmark " .. i .. " is the guide's")
        TestRunner:assertEqual(anchor.copy, anchor.guide, "landmark " .. i .. " at the same place")
    end
end)

-- ------------------------------------------------------------------ reading a file

TestRunner:test("read: the file's facts", function()
    local g = guide()
    TestRunner:assertEqual(g.book.title, "The Lantern at Oslet", "title")
    TestRunner:assertEqual(g.book.authors[1], "A. Fixture", "author")
    TestRunner:assertEqual(g.book.letters, RAW.book.letters, "letters")
    TestRunner:assertEqual(#g.chapters, 4, "the story's chapters, not the edition's own pages")
    TestRunner:assertEqual(g.chapters[1].from, RAW.fixture.first_pages, "the story starts after the edition's pages")
    TestRunner:assertEqual(g.spots, 14, "places")
    TestRunner:assertEqual(g.spot_pos[0], PLACES.mara.letters, "places are counted from 0")
    TestRunner:assertEqual(g.spot_pos[13], PLACES.end4.letters, "the last place")
    TestRunner:assertEqual(#g.marks, #RAW.fixture.landmarks, "landmarks")
    TestRunner:assertEqual(g.made.careful, "careful-model", "who wrote it")
    TestRunner:assertEqual(g.fixes, 0, "no corrections in the file")
end)

TestRunner:test("read: what is refused, and why", function()
    local function changed(edit)
        local copy = json.decode(GUIDE_JSON)
        edit(copy)
        return json.encode(copy)
    end
    local _g, why = StoryGuide.read("")
    TestRunner:assertEqual(why, "unreadable", "an empty file")
    _g, why = StoryGuide.read("{ not json")
    TestRunner:assertEqual(why, "damaged", "not JSON")
    _g, why = StoryGuide.read(changed(function(c) c.format = "something-else" end))
    TestRunner:assertEqual(why, "not_a_guide", "another format")
    _g, why = StoryGuide.read(changed(function(c) c.minReader = 2 end))
    TestRunner:assertEqual(why, "newer", "a file for a newer reader")
    _g, why = StoryGuide.read(changed(function(c) c.text.fold = 2 end))
    TestRunner:assertEqual(why, "newer", "another letter rule")
    _g, why = StoryGuide.read(changed(function(c) c.text.marks = "AAAA" end))
    TestRunner:assertEqual(why, "damaged", "a landmark list cut short")
    _g, why = StoryGuide.read(changed(function(c) c.guide.entities = nil end))
    TestRunner:assertEqual(why, "damaged", "no entities")
    _g, why = StoryGuide.read(string.rep(" ", StoryGuide.MAX_UNPACKED + 1))
    TestRunner:assertEqual(why, "too_large", "plain JSON over the size cap")
    -- a newer file with fields this code does not know is read
    local g = StoryGuide.read(changed(function(c)
        c.version = 3
        c.somethingNew = { 1, 2 }
        c.guide.entities[1].mood = "calm"
    end))
    TestRunner:assertTrue(g ~= nil, "unknown fields are ignored")
end)

TestRunner:test("read: a packed file goes through the unpacker, and its refusal is the file's", function()
    local packed = "\31\139" .. string.rep("x", 30)
    local g = StoryGuide.read(packed, { gunzip = function() return GUIDE_JSON end })
    TestRunner:assertTrue(g ~= nil and g.book.title == "The Lantern at Oslet", "unpacked and read")
    local _g, why = StoryGuide.read(packed, { gunzip = function() return nil, "damaged" end })
    TestRunner:assertEqual(why, "damaged", "a damaged packed file")
    _g, why = StoryGuide.read(packed, { gunzip = function() return nil, "too_large" end })
    TestRunner:assertEqual(why, "too_large", "a packed file that unpacks past the cap")
    _g, why = StoryGuide.read("\31\139" .. string.rep("x", StoryGuide.MAX_PACKED), { gunzip = function() return GUIDE_JSON end })
    TestRunner:assertEqual(why, "too_large", "a packed file over the packed cap is not unpacked at all")
    if not StoryGuide.gunzip("\31\139", 10) then
        local _out, reason = StoryGuide.gunzip("\31\139" .. string.rep("x", 30), 100)
        TestRunner:assertTrue(reason == "no_zlib" or reason == "damaged", "no zlib here, or zlib's own refusal")
    end
end)

-- ------------------------------------------------------------------ a copy that differs

TestRunner:test("another file of the same edition: other first pages, every place found, moved alike", function()
    local g = guide()
    local copy = "## A Note\n\nSet again for this printing, with a longer note than before, and a list of thanks.\n\n"
        .. table.concat(CHAPTERS, "", 2)
    local fit = scanned(g, copy, 40)
    TestRunner:assertEqual(fit.fit, "fits", "it fits")
    TestRunner:assertEqual(fit.found, #RAW.fixture.landmarks, "every landmark")
    local shift = fit.anchors[1].copy - fit.anchors[1].guide
    TestRunner:assertTrue(shift ~= 0, "the first pages differ in length")
    for _i, name in ipairs({ "end1", "teodor", "end3", "grey" }) do
        TestRunner:assertEqual(StoryGuide.mapPosition(fit, PLACES[name].letters), PLACES[name].letters + shift,
            name .. " is moved by the first pages' difference")
    end
    TestRunner:assertEqual(StoryGuide.mapPosition(fit, RAW.book.letters), fit.letters, "the end is the copy's end")
    TestRunner:assertEqual(StoryGuide.mapPosition(fit, 0), 0, "the start is the start")
end)

TestRunner:test("a copy without one chapter: it fits in part, and the chapters after it are found", function()
    local g = guide()
    local copy = CHAPTERS[1] .. CHAPTERS[2] .. CHAPTERS[3] .. CHAPTERS[5]
    local fit = scanned(g, copy, 90)
    TestRunner:assertEqual(fit.fit, "partly", "partly, though every stretch of five landmarks has one found")
    TestRunner:assertEqual(fit.chapters, 4, "the guide's chapters that hold a landmark")
    TestRunner:assertEqual(fit.chapters_found, 3, "one chapter has none in the copy")
    TestRunner:assertTrue(fit.found < #RAW.fixture.landmarks and fit.found > 0, "some landmarks are missing")
    local gone = PLACES.end3.letters - PLACES.end2.letters
    TestRunner:assertEqual(StoryGuide.mapPosition(fit, PLACES.grey.letters), PLACES.grey.letters - gone,
        "a place in the last chapter is where the copy has it")
    TestRunner:assertEqual(StoryGuide.mapPosition(fit, PLACES.end1.letters), PLACES.end1.letters, "the first chapter is untouched")
    local lost = StoryGuide.mapPosition(fit, PLACES.teodor.letters)
    TestRunner:assertTrue(lost >= PLACES.end2.letters - 60 and lost <= PLACES.end2.letters + 60,
        "a place of the missing chapter falls where that chapter would be: " .. lost)
end)

TestRunner:test("a passage the copy has twice places nothing, and a moved one does not bend the map", function()
    local g = guide()
    local twice = CHAPTERS[1] .. CHAPTERS[2] .. CHAPTERS[2] .. CHAPTERS[3] .. CHAPTERS[4] .. CHAPTERS[5]
    local fit = scanned(g, twice, 128)
    local seen_twice = 0
    for _i, anchor in ipairs(fit.anchors) do
        if anchor.guide >= PLACES.mara.letters and anchor.guide < PLACES.end1.letters - 60 then seen_twice = seen_twice + 1 end
    end
    TestRunner:assertEqual(seen_twice, 0, "no anchor from the chapter that is there twice")
    -- the last chapter first: its landmarks are found, but lower in the copy than those before it
    local moved = CHAPTERS[1] .. CHAPTERS[5] .. CHAPTERS[2] .. CHAPTERS[3] .. CHAPTERS[4]
    fit = scanned(g, moved, 128)
    local last = -1
    for _i, anchor in ipairs(fit.anchors) do
        TestRunner:assertTrue(anchor.copy > last, "anchors rise in the copy")
        last = anchor.copy
    end
    TestRunner:assertTrue(fit.found < #RAW.fixture.landmarks, "the moved chapter's landmarks are left out")
end)

TestRunner:test("another text: nothing lines up, and a place is its share of the book", function()
    local g = guide()
    local other = string.rep("Quite another story, told in other words, about nobody the guide has heard of. ", 30)
    local fit = scanned(g, other, 200)
    TestRunner:assertEqual(fit.fit, "apart", "another text")
    TestRunner:assertEqual(fit.found, 0, "no landmark")
    local half = math.floor(RAW.book.letters / 2)
    local got = StoryGuide.mapPosition(fit, half)
    TestRunner:assertTrue(math.abs(got - fit.letters / 2) <= 1, "the middle maps to the middle: " .. got)
end)

TestRunner:test("pageOf: the first page that starts at or after a place", function()
    local before = { 0, 100, 250, 250, 400 } -- page 4 is empty: it starts where page 3 ends
    TestRunner:assertEqual(StoryGuide.pageOf(before, 0), 1, "the start")
    TestRunner:assertEqual(StoryGuide.pageOf(before, 100), 2, "a place where a page starts: that page")
    TestRunner:assertEqual(StoryGuide.pageOf(before, 101), 3, "a place inside page 2: passed from page 3")
    TestRunner:assertEqual(StoryGuide.pageOf(before, 250), 3, "the first of two pages that start there")
    TestRunner:assertEqual(StoryGuide.pageOf(before, 401), nil, "a place on the last page: no page starts after it")
end)

TestRunner:test("chapterEnds: where the guide's dates change", function()
    local ends = StoryGuide.chapterEnds(guide())
    TestRunner:assertEqual(#ends, 4, "four")
    TestRunner:assertEqual(ends[1].to, PLACES.end1.letters, "the first chapter's end")
    TestRunner:assertEqual(ends[4].to, RAW.book.letters, "the last one is the book's end")
    TestRunner:assertTrue(ends[2].share > ends[1].share and ends[4].share == 1, "shares rise to 1")
end)

-- ------------------------------------------------------------------ a copy read page by page

local Doc = require("paged_text_doc")
local TEXT = table.concat(CHAPTERS)

-- pages of a text that start at the given bytes (0 = the text's start)
local function pagesAt(text, cuts)
    return function(page) return text:sub(cuts[page] + 1, cuts[page + 1] or #text) end, #cuts
end
-- the bytes before part n of the fixture's book (part 1 = the edition's own pages)
local function partStart(n)
    local bytes = 0
    for i = 1, n - 1 do bytes = bytes + #CHAPTERS[i] end
    return bytes
end

TestRunner:test("lineUp: the letters before every page, and a chapter's end on the page that starts there", function()
    local g = guide()
    local cuts = Doc.cuts(TEXT, { 0, partStart(2), partStart(3), partStart(4), partStart(5) }, 150)
    local text_of, pages = pagesAt(TEXT, cuts)
    TestRunner:assertTrue(pages > 8, "the book is cut into several pages a chapter (" .. pages .. ")")
    local fit = StoryGuide.lineUp(g, pages, text_of)
    TestRunner:assertEqual(fit.fit, "fits", "the same text")
    TestRunner:assertEqual(fit.pages, pages, "the pages")
    TestRunner:assertEqual(#fit.before, pages + 1, "a count for every page and one for the end")
    for page = 1, pages do
        TestRunner:assertEqual(fit.before[page], #StoryGuide.letters(TEXT:sub(1, cuts[page])), "letters before page " .. page)
    end
    TestRunner:assertEqual(fit.before[pages + 1], RAW.book.letters, "the last count is the whole book")

    local ends = StoryGuide.chapterPages(g, fit)
    TestRunner:assertEqual(#ends, 4, "the guide's four chapters")
    for i = 1, 3 do
        -- the guide's chapter i is the book's part i + 1, and it ends where part i + 2 starts
        TestRunner:assertEqual(ends[i].pos, ends[i].to, "the same text: the same place (chapter " .. i .. ")")
        TestRunner:assertEqual(cuts[ends[i].page], partStart(i + 2), "passed from the page the next chapter opens (chapter " .. i .. ")")
        TestRunner:assertTrue(ends[i].exact, "that page starts right there")
    end
    TestRunner:assertEqual(ends[4].page, nil, "the last chapter ends with the book: no page starts after it")
    TestRunner:assertFalse(ends[4].exact, "and nothing starts there")
end)

TestRunner:test("chapterPages: a chapter that ends inside a page is passed from the next page on, never early", function()
    local g = guide()
    local cuts = Doc.cuts(TEXT, { 0 }, 200) -- pages cut by length alone: chapters run on
    local text_of, pages = pagesAt(TEXT, cuts)
    local fit = StoryGuide.lineUp(g, pages, text_of)
    TestRunner:assertEqual(fit.fit, "fits", "the same text")
    local inside = 0
    for i, chapter in ipairs(StoryGuide.chapterPages(g, fit)) do
        if i < 4 then
            local page = chapter.page
            TestRunner:assertTrue(page ~= nil, "a page for chapter " .. i)
            TestRunner:assertTrue(fit.before[page] >= chapter.pos, "the page starts at or after the end (chapter " .. i .. ")")
            TestRunner:assertTrue(fit.before[page - 1] < chapter.pos, "and the page before it does not (chapter " .. i .. ")")
            if not chapter.exact then inside = inside + 1 end
        end
    end
    TestRunner:assertTrue(inside >= 2, "chapters end inside pages in this layout (" .. inside .. ")")
end)

TestRunner:test("chapterPages: in another text a chapter's end is its share of the book", function()
    local g = guide()
    local other = ("Nothing of that book stands in this copy, word for word. "):rep(30)
    local text_of, pages = pagesAt(other, Doc.cuts(other, { 0 }, 200))
    local fit = StoryGuide.lineUp(g, pages, text_of)
    TestRunner:assertEqual(fit.fit, "apart", "another text")
    local ends = StoryGuide.chapterPages(g, fit)
    TestRunner:assertEqual(ends[2].pos, math.floor(ends[2].to * fit.letters / RAW.book.letters), "by its share")
    TestRunner:assertEqual(ends[2].page, StoryGuide.pageOf(fit.before, ends[2].pos), "and the first page that starts after that")
    TestRunner:assertEqual(ends[4].page, nil, "the last one ends with the book")
end)

-- ------------------------------------------------------------------ what a reader may see

TestRunner:test("view: before the book has used a name, nothing of it", function()
    local data, counts = StoryGuide.viewAt(guide(), PLACES.mara.letters - 1)
    TestRunner:assertEqual(data.characters, nil, "nobody yet")
    TestRunner:assertEqual(counts.named, 0, "no name passed")
end)

TestRunner:test("view: an entry goes by the first name the book uses until it has used its own", function()
    -- inside chapter one, before "Mara Venn": no line is passed yet, so nothing is listed
    local data, counts = StoryGuide.viewAt(guide(), PLACES.oslet.letters)
    TestRunner:assertEqual(counts.listed, 0, "names alone are not listed")
    TestRunner:assertEqual(counts.named, 2, "two names passed (the pilot, the town)")
    TestRunner:assertEqual(data.characters, nil, "no entry without a line")
end)

TestRunner:test("view at the first chapter's end", function()
    local data, counts = StoryGuide.viewAt(guide(), PLACES.end1.letters)
    TestRunner:assertEqual(data.type, "fiction", "the fiction shape")
    TestRunner:assertEqual(names(data.characters), "Mara Venn | the ferryman", "the pilot, and the ferryman as an entry of his own")
    local mara = byName(data.characters, "Mara Venn")
    TestRunner:assertEqual(table.concat(mara.aliases, ","), "Mara", "her other name")
    TestRunner:assertEqual(mara.description, "A river pilot, new to the town.", "her first line")
    TestRunner:assertEqual(table.concat(mara.connections, ";"), "the ferryman (friend of Mara Venn)", "the tie, from her side")
    local ferryman = byName(data.characters, "the ferryman")
    TestRunner:assertEqual(ferryman.description, "A man who mends nets by the river.", "his own line")
    TestRunner:assertEqual(table.concat(ferryman.connections, ";"), "Mara Venn (friend of)", "the tie, from his side")
    TestRunner:assertEqual(ferryman.aliases, nil, "no other name")
    TestRunner:assertEqual(names(data.locations), "Oslet", "the town")
    TestRunner:assertEqual(data.lexicon, nil, "no term yet")
    TestRunner:assertEqual(names(data.timeline, "event"), "One: The Pilot", "one summary, under its chapter's title")
    TestRunner:assertEqual(data.timeline[1].significance, "A pilot arrives in a river town and meets the ferryman.", "its text")
    TestRunner:assertEqual(counts.people, 2, "people")
    TestRunner:assertEqual(counts.places, 1, "places")
    -- a tie to somebody who is not in the file is left out
    TestRunner:assertEqual(#mara.connections, 1, "nothing of the tie to a missing entry")
end)

TestRunner:test("view at the second chapter's end: a longer description, a group, a term, a bare name left out", function()
    local data = StoryGuide.viewAt(guide(), PLACES.end2.letters)
    TestRunner:assertEqual(names(data.characters), "Mara Venn | the ferryman | Harbour Watch", "a group stands with the people")
    local mara = byName(data.characters, "Mara Venn")
    TestRunner:assertEqual(mara.description,
        "A river pilot, new to the town.\n\nSix winters on the northern reaches. Works for the watch.",
        "the line, then the longer description")
    TestRunner:assertEqual(table.concat(mara.connections, ";"),
        "the ferryman (friend of Mara Venn);Harbour Watch (works for)", "both ties")
    TestRunner:assertEqual(table.concat(byName(data.characters, "Harbour Watch").connections, ";"),
        "Mara Venn (works for Harbour Watch)", "the group's side says who works for whom")
    TestRunner:assertEqual(names(data.lexicon, "term"), "brass lantern", "an object is a term")
    TestRunner:assertEqual(data.lexicon[1].definition, "A cracked lantern found lit on an empty barge.", "its line")
    TestRunner:assertEqual(byName(data.characters, "Ilse Dorn"), nil, "a name with nothing written about it")
    TestRunner:assertEqual(byName(data.characters, "Captain Ilse Dorn"), nil, "under neither name")
    TestRunner:assertEqual(#data.timeline, 2, "two summaries")
end)

TestRunner:test("view: an entry that turns out to be somebody is its own until the book says so", function()
    local g = guide()
    local before = StoryGuide.viewAt(g, PLACES.teodor.letters - 1)
    TestRunner:assertTrue(byName(before.characters, "the ferryman") ~= nil, "the ferryman still stands alone")
    TestRunner:assertEqual(byName(before.characters, "Teodor Brask"), nil, "and the name is not shown before the book uses it")
    for _i, entry in ipairs(before.characters) do
        TestRunner:assertFalse((entry.description .. table.concat(entry.connections or {}, " ")):find("Teodor") ~= nil,
            "nothing names him early: " .. entry.name)
    end

    local after = StoryGuide.viewAt(g, PLACES.end3.letters)
    TestRunner:assertEqual(names(after.characters), "Mara Venn | Teodor Brask | Harbour Watch", "one entry for the two")
    local teodor = byName(after.characters, "Teodor Brask")
    TestRunner:assertEqual(table.concat(teodor.aliases, ","), "the ferryman,Teodor", "his names, by where the book uses them")
    TestRunner:assertEqual(teodor.description, "The pilot said to have drowned with the barge.", "his own line now")
    TestRunner:assertEqual(table.concat(teodor.connections, ";"), "Mara Venn (friend of);brass lantern (owns)",
        "the ferryman's tie is his, and his own")
    TestRunner:assertEqual(table.concat(byName(after.characters, "Mara Venn").connections, ";"),
        "Teodor Brask (friend of Mara Venn);Harbour Watch (works for)", "her side names him as he is known now")
    TestRunner:assertEqual(byName(after.characters, "Mara Venn").description:match("^[^\n]+"),
        "A river pilot who has learned who the ferryman is.", "her newer line replaced the first")
end)

TestRunner:test("view of the whole guide: a kind this code does not know is a term, a long chapter's two summaries", function()
    local g = guide()
    local data, counts = StoryGuide.viewAt(g, nil)
    TestRunner:assertEqual(names(data.locations), "Oslet | Greywater", "places")
    TestRunner:assertEqual(names(data.lexicon, "term"), "brass lantern | the flood", "an unknown kind is listed as a term")
    TestRunner:assertEqual(byName(data.lexicon, "brass lantern", "term").definition,
        "The lantern that is put out after the crossing.", "the last line passed")
    TestRunner:assertEqual(names(data.timeline, "event"),
        "One: The Pilot | Two: The Lantern | Three: The Ferryman | Four: The Crossing | Four: The Crossing (part 2)",
        "a chapter with two summaries")
    TestRunner:assertEqual(counts.people, 3, "people")
    TestRunner:assertEqual(counts.places, 2, "places")
    TestRunner:assertEqual(counts.terms, 2, "terms")
    TestRunner:assertEqual(counts.summaries, 5, "summaries")
    TestRunner:assertEqual(counts.named, 8, "every entry with a name, the bare one included")
    local same = StoryGuide.viewAt(g, PLACES.end4.letters)
    TestRunner:assertEqual(json.encode(same), json.encode(data), "the last chapter's end is the whole guide")
end)

TestRunner:test("view: nothing in an earlier view comes from later in the book", function()
    local g = guide()
    local later = { end1 = { "Harbour Watch", "lantern", "Teodor", "Greywater", "flood" },
        end2 = { "Teodor", "Greywater", "flood" }, end3 = { "Greywater", "flood" } }
    for name, words in pairs(later) do
        local encoded = json.encode((StoryGuide.viewAt(g, PLACES[name].letters)))
        for _i, word in ipairs(words) do
            TestRunner:assertFalse(encoded:find(word, 1, true) ~= nil, name .. " does not hold: " .. word)
        end
    end
end)

TestRunner:test("view: whoever the guide says most about so far comes first, and the book's order among equals", function()
    -- the invented novel's guide: a person gets a line at the end of every chapter they are in
    local novel = json.decode(readFile("novel_guide.json"))
    local g = assert(StoryGuide.read(json.encode(novel)))
    local ends = StoryGuide.chapterEnds(g)
    -- what the file itself says of each person up to a place: lines, profiles, ties (counted
    -- here from the file, not through the code under test)
    local function weights(limit_spot_pos)
        local spot_at = {}
        for name, place in pairs(novel.fixture.places) do spot_at[place.spot] = place.letters end
        local function passed(spot) return spot_at[spot] ~= nil and spot_at[spot] <= limit_spot_pos end
        local out, order = {}, {}
        for at, e in ipairs(novel.guide.entities) do
            local n = 0
            for _i, line in ipairs(e.lines) do if passed(line.through) then n = n + 1 end end
            for _i, profile in ipairs(e.profiles) do if passed(profile.through) then n = n + 1 end end
            for _i, tie in ipairs(novel.guide.ties) do
                if (tie.a == e.key or tie.b == e.key) and passed(tie.quotes[1]) then n = n + 1 end
            end
            out[e.name], order[e.name] = n, at
        end
        return out, order
    end
    for _i, chapter in ipairs({ 2, #ends }) do
        local limit = ends[chapter].to
        local data = StoryGuide.viewAt(g, limit)
        local w, file_order = weights(limit)
        local listed = {}
        for at, person in ipairs(data.characters) do
            listed[at] = person.name .. "=" .. tostring(w[person.name])
            TestRunner:assertEqual(person._weight, nil, "nothing of the ordering is left on an entry")
            local before = data.characters[at - 1]
            if before then
                local more = w[before.name] > w[person.name]
                local same_in_book_order = w[before.name] == w[person.name] and file_order[before.name] < file_order[person.name]
                TestRunner:assertTrue(more or same_in_book_order,
                    "after chapter " .. chapter .. ": " .. before.name .. " (" .. w[before.name] .. ") stands before "
                        .. person.name .. " (" .. w[person.name] .. ")")
            end
        end
        TestRunner:assertTrue(#data.characters >= 2, "after chapter " .. chapter .. " there is an order to hold ("
            .. table.concat(listed, ", ") .. ")")
    end
    -- and the order is not the file's: the person the file lists first, with one line left to
    -- them (a name from an edition's opening pages), no longer leads the list
    local thin = json.decode(readFile("novel_guide.json"))
    local first = thin.guide.entities[1]
    first.lines = { first.lines[1] }
    first.profiles = {}
    thin.guide.ties = {}
    local g2 = assert(StoryGuide.read(json.encode(thin)))
    local data = StoryGuide.viewAt(g2, StoryGuide.chapterEnds(g2)[#ends].to)
    TestRunner:assertTrue(data.characters[1].name ~= first.name,
        "the file's first person, with the least said, does not lead (" .. data.characters[1].name .. " does)")
    TestRunner:assertEqual(data.characters[#data.characters].name, first.name, "and stands last")
end)

TestRunner:test("describe: what the import message is told", function()
    local d = StoryGuide.describe(guide())
    TestRunner:assertEqual(d.title, "The Lantern at Oslet", "the guide's book")
    TestRunner:assertEqual(d.people, 3, "people with something written")
    TestRunner:assertEqual(d.places, 2, "places")
    TestRunner:assertEqual(d.terms, 2, "terms")
    TestRunner:assertEqual(d.summaries, 5, "summaries")
    TestRunner:assertEqual(d.chapters, 4, "chapters")
    TestRunner:assertEqual(d.app, "fixture", "the app that wrote it")
end)

return TestRunner:summary()
