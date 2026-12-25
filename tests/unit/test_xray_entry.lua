-- Unit tests for koassistant/xray/xray_entry.lua: how an X-Ray that is updated
-- entry by entry is stored (B1004). What a reader sees stays one text; the
-- private part beside it never decides against that text.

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

local XrayEntry = require("koassistant.xray.xray_entry")
local XrayParser = require("koassistant.xray.xray_parser")

local TestRunner = { passed = 0, failed = 0 }
function TestRunner:suite(name) print(string.format("\n  [%s]", name)) end
function TestRunner:test(name, fn)
    local ok, err = pcall(fn)
    if ok then self.passed = self.passed + 1; print("    ✓ " .. name)
    else self.failed = self.failed + 1; print("    ✗ " .. name); print("      Error: " .. tostring(err)) end
end
local function eq(a, b, msg)
    if a ~= b then error(string.format("%s: expected %q, got %q", msg or "eq", tostring(b), tostring(a)), 2) end
end
local function ok(v, msg) if not v then error(msg or "not true", 2) end end

-- A first build's answer, invented
local function answer()
    return {
        type = "fiction",
        characters = {
            { name = "Mara Venn", identity = "The ferry keeper's daughter, who tells the story.",
                aliases = { "Mara" }, role = "Protagonist", description = "She keeps the ledger of the crossing.",
                connections = { "Old Venn (father)", "Tobin (friend)" } },
            { name = "Old Venn", identity = "The keeper of the ferry", aliases = { "Venn" }, role = "Supporting",
                description = "He is ill.", connections = { "Mara Venn (daughter)", "Aunt Oda (sister)" } },
            { name = "Tobin", aliases = {}, role = "Supporting", description = "He mends the ferry's hull." },
        },
        locations = {
            { name = "The Crossing", identity = "The ferry landing where the story is set.",
                description = "A river landing.", significance = "Home.", references = { "Mara Venn", "the mill" } },
        },
        lexicon = { { term = "sweep", definition = "A long oar." } },
        timeline = { { event = "The ferry breaks its line.", chapter = "1", characters = { "Tobin" } } },
        current_state = { summary = "The river is rising." },
    }
end

-- Any X-Ray as one string, keys in order: two that print the same are the same
local function show(v)
    if type(v) ~= "table" then return type(v) == "string" and string.format("%q", v) or tostring(v) end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local out = {}
    for i, k in ipairs(keys) do out[i] = tostring(k) .. "=" .. show(v[k]) end
    return "{" .. table.concat(out, ",") .. "}"
end

local function byName(X, name)
    local E = XrayEntry.byName(X, name)
    ok(E, "no entry " .. name)
    return E
end

TestRunner:suite("the first build becomes the stored shape")
TestRunner:test("an entry's text opens with its sentence, and the field it came in is gone", function()
    local d = XrayEntry.begin(answer(), 10)
    eq(d.characters[1].description, "The ferry keeper's daughter, who tells the story. She keeps the ledger of the crossing.")
    eq(d.characters[1].identity, nil)
    eq(d.characters[2].description, "The keeper of the ferry. He is ill.", "a missing stop is added")
    eq(d.characters[3].description, "He mends the ferry's hull.", "without the sentence the text is as it was")
    eq(d.lexicon[1].definition, "A long oar.")
    ok(XrayEntry.isByEntry(d))
    ok(not XrayEntry.isByEntry(answer()))
end)
TestRunner:test("ids go on in the order of the lists, and the parts are found again", function()
    local d = XrayEntry.begin(answer(), 10)
    eq(XrayEntry.idOf(d.characters[1]), 1)
    eq(XrayEntry.idOf(d.characters[3]), 3)
    eq(XrayEntry.idOf(d.lexicon[1]), 5)
    eq(d.__entries.next, 6)
    local p = XrayEntry.parts(d.characters[1], "characters")
    eq(p.opening, "The ferry keeper's daughter, who tells the story.")
    eq(p.description, "She keeps the ledger of the crossing.")
    eq(p.at, 10)
    ok(p.fits)
end)
TestRunner:test("everything else of the answer stays as it was", function()
    local d = XrayEntry.begin(answer(), 10)
    eq(d.locations[1].significance, "Home.")
    eq(show(d.timeline), show(answer().timeline))
    eq(show(d.current_state), show(answer().current_state))
    eq(show(d.characters[2].connections), show({ "Mara Venn (daughter)", "Aunt Oda (sister)" }))
    eq(show(d.locations[1].references), show({ "Mara Venn", "the mill" }))
    eq(show(d.characters[3].aliases), show({}))
    eq(d.characters[3].connections, nil)
end)
TestRunner:test("private parts a model wrote itself are not taken over", function()
    local a = answer()
    a.__entries = { v = 1, next = 90, pairs = { ["1-2"] = "apart" } }
    a.characters[1]._e = "77;5;1;3;50;;"
    local d = XrayEntry.begin(a, 10)
    eq(XrayEntry.idOf(d.characters[1]), 1)
    eq(d.__entries.next, 6)
    eq(d.__entries.pairs, nil)
end)

TestRunner:suite("an opening sentence and the text after it")
local settle = XrayEntry.settleOpening
TestRunner:test("a description that says the sentence again loses it", function()
    local o, d = settle("The keeper of the ferry.", "The keeper of the ferry. He is ill.")
    eq(o, "The keeper of the ferry."); eq(d, "He is ill.")
    o, d = settle("The keeper of the ferry", "The Keeper of the ferry.\" He is ill.")
    eq(o, "The keeper of the ferry."); eq(d, "He is ill.")
    o, d = settle("The keeper of the ferry.", "The keeper of the ferry.")
    eq(o, "The keeper of the ferry."); eq(d, "")
end)
TestRunner:test("one that begins with the same words and says more stays, and so does the sentence", function()
    local o, d = settle("The keeper of the ferry.", "The keeper of the ferry and Mara's father. He is ill.")
    eq(o, "The keeper of the ferry."); eq(d, "The keeper of the ferry and Mara's father. He is ill.")
    o, d = settle("The keeper of the ferry at the lower landing, a widower.",
        "The keeper of the ferry at the lower landing, whom all call Old Venn. He is ill.")
    eq(o, "The keeper of the ferry at the lower landing, a widower.")
    eq(d, "The keeper of the ferry at the lower landing, whom all call Old Venn. He is ill.")
end)
TestRunner:test("a text that only starts with the same word is left alone", function()
    local o, d = settle("A boy.", "A boy from the lower town steals the boat. He is caught.")
    eq(o, "A boy."); eq(d, "A boy from the lower town steals the boat. He is caught.")
    o, d = settle("The keeper of the ferry.", "The river is his whole world.")
    eq(o, "The keeper of the ferry."); eq(d, "The river is his whole world.")
end)
TestRunner:test("a short sentence is one; a word that says nothing is none", function()
    eq(XrayEntry.sentence(" A\n boy. "), "A boy.")
    eq(XrayEntry.sentence("馬"), "馬")
    for _i, nothing in ipairs({ "", "  ", "-", "...", "Placeholder", "placeholder.", "N/A", "NA", "\"identity\"", "None.",
        "null", "nil", "(unknown)", "TBD", "Same." }) do
        eq(XrayEntry.sentence(nothing), "", nothing)
    end
    eq(XrayEntry.sentence(nil), ""); eq(XrayEntry.sentence(7), "")
    eq(XrayEntry.sentence("An unknown sailor."), "An unknown sailor.", "the word inside a sentence is one")
    local d = XrayEntry.begin({ characters = { { name = "Sela", identity = "placeholder", description = "She sells eels." },
        { name = "Dov", identity = "A boy.", description = "He runs." } } }, 10)
    eq(d.characters[1].description, "She sells eels."); eq(d.characters[2].description, "A boy. He runs.")
end)
TestRunner:test("said again: a text without an opening loses its first sentence to the new one, no more", function()
    local E = { opening = "", description = "The housekeeper of Mr. Hale at the weir. She is kind." }
    XrayEntry.setOpening(E, "Ilse's aunt, who keeps Mr. Hale's house")
    eq(E.opening, "Ilse's aunt, who keeps Mr. Hale's house."); eq(E.description, "She is kind.")
    E = { opening = "", description = "A stranger in a grey coat" }
    XrayEntry.setOpening(E, "The miller of the upper weir.")
    eq(E.opening, "The miller of the upper weir."); eq(E.description, "", "its one sentence was who he is")
    E = { opening = "A stranger.", description = "He pays in silver." }
    XrayEntry.setOpening(E, "The miller of the upper weir.")
    eq(E.opening, "The miller of the upper weir."); eq(E.description, "He pays in silver.")
end)

TestRunner:test("what stands first in a text can be its opening as it is", function()
    local function taken(description, opening)
        local E = { opening = opening or "", description = description }
        XrayEntry.takeOpening(E)
        return E.opening .. "|" .. E.description
    end
    eq(taken("The miller of the upper weir. He is ill. His sister nurses him."),
        "The miller of the upper weir.|He is ill. His sister nurses him.")
    eq(taken("Mr. Hale's housekeeper. She has left."), "Mr. Hale's housekeeper.|She has left.", "no sentence ends at a title")
    eq(taken("The miller of the upper weir"), "The miller of the upper weir.|", "a text of one sentence")
    eq(taken("He is ill.", "The miller of the upper weir."), "The miller of the upper weir.|He is ill.", "one that has one keeps it")
    eq(taken(""), "|", "nothing to take")
end)
TestRunner:test("a sentence ends at its own script's mark, never at an abbreviation", function()
    local ends = XrayParser.sentenceEnd
    local function first(s) local cut = ends(s) return cut and s:sub(1, cut) end
    eq(first("Mr. Hale's cook, J. B. Rook. She is kind."), "Mr. Hale's cook, J. B. Rook.")
    eq(first("वह नाव चलाता है। वह बूढ़ा है।"), "वह नाव चलाता है।")
    eq(first("Նա նավավար է։ Նա ծեր է։"), "Նա նավավար է։")
    eq(first("ጀልባ ቀዛፊ ነው። አርጅቷል።"), "ጀልባ ቀዛፊ ነው።")
    eq(first("هو حارس العبّارة؟ نعم."), "هو حارس العبّارة؟")
    eq(first("渡し守の娘。帳簿をつけている。"), "渡し守の娘。")
    eq(first("one sentence without another after it."), nil)
    eq(first("Who is K? A clerk."), "Who is K?"); eq(first("Not J! He left."), "Not J!")
    eq(XrayEntry.settleOpening("वह नाव चलाता है।", "वह बूढ़ा है।"), "वह नाव चलाता है।", "no second stop")
end)
TestRunner:test("Chinese and Japanese take their own stop and no space; Thai takes none", function()
    local a = { characters = { { name = "ミラ", identity = "渡し守の娘", description = "帳簿をつけている。" } } }
    local d = XrayEntry.begin(a, 10)
    eq(d.characters[1].description, "渡し守の娘。帳簿をつけている。")
    local p = XrayEntry.parts(d.characters[1], "characters")
    eq(p.opening, "渡し守の娘。"); eq(p.description, "帳簿をつけている。")
    eq((settle("ลูกสาวคนเฝ้าเรือ", "เธอ")), "ลูกสาวคนเฝ้าเรือ")
    eq((settle("ابنة حارس العبّارة", "هي")), "ابنة حارس العبّارة.")
    eq((settle("من هي؟", "هي")), "من هي؟")
end)

TestRunner:test("a text whose nouns all have capitals is told by its small words, each of them enough", function()
    for _i, s in ipairs({ "Mara und Tobin", "eine Fähre", "ein Fluss im Tal", "Tobin ist alt" }) do
        ok(XrayParser.nounsHaveCapitals(s), s)
    end
    ok(not XrayParser.nounsHaveCapitals("Mara and Tobin, a ferry in the valley, is old"))
end)

TestRunner:suite("dated lines")
local function withLines()
    local X = XrayEntry.open(XrayEntry.begin(answer(), 10))
    local mara = byName(X, "Mara Venn")
    mara.lines[1] = { at = 45, text = "She takes over the ferry." }
    mara.lines[2] = { at = 50, text = "Her father dies." }
    return XrayEntry.close(X)
end
TestRunner:test("each stands under the text as a paragraph of its own", function()
    local d = withLines()
    eq(d.characters[1].description, "The ferry keeper's daughter, who tells the story. She keeps the ledger of the crossing."
        .. "\n\n45%: She takes over the ferry.\n\n50%: Her father dies.")
    local p = XrayEntry.parts(d.characters[1], "characters")
    eq(#p.lines, 2); eq(p.lines[1].at, 45); eq(p.lines[2].text, "Her father dies.")
    eq(p.description, "She keeps the ledger of the crossing.")
end)
TestRunner:test("an entry without any text takes a line too", function()
    local X = XrayEntry.open(XrayEntry.begin({ characters = { { name = "Sela", connections = { "Mara (cousin)" } } } }, 10))
    X.entries[1].lines[1] = { at = 20, text = "She crosses the river." }
    local d = XrayEntry.close(X)
    eq(d.characters[1].description, "20%: She crosses the river.")
    local p = XrayEntry.parts(d.characters[1], "characters")
    ok(p.fits); eq(p.lines[1].text, "She crosses the river."); eq(p.description, "")
end)
TestRunner:test("outside this book the text stands without the positions", function()
    local d = withLines()
    eq(XrayEntry.plainText(d.characters[1], "characters"), "The ferry keeper's daughter, who tells the story. "
        .. "She keeps the ledger of the crossing. She takes over the ferry. Her father dies.")
    eq(XrayEntry.plainText(d.characters[3], "characters"), "He mends the ferry's hull.")
    eq(XrayEntry.plainText({ name = "x" }, "characters"), nil)
end)

TestRunner:suite("what a text says that the one before it did not")
TestRunner:test("a sentence whose words stood there is not new, however it is put; one with other words is", function()
    local before = "Mara Venn keeps the ledger of the crossing.\n\n45%: She takes over the ferry."
    eq(table.concat(XrayEntry.newSentences("At the crossing she keeps the ledger. She takes over the ferry after her father. "
        .. "He is buried on the far bank.", before, { "Mara Venn", "Mara" }), "|"), "He is buried on the far bank.")
    eq(#XrayEntry.newSentences("Mara Venn keeps the ledger of the crossing.", before, { "Mara Venn" }), 0)
    eq(#XrayEntry.newSentences("", before, {}), 0)
end)
TestRunner:test("the entry's own names count for nothing, and a sentence of small words is told once", function()
    local before = "Mara Venn rows. Tobin helps Mara Venn."
    eq(table.concat(XrayEntry.newSentences("Mara Venn is dead.", before, { "Mara Venn" }), "|"), "Mara Venn is dead.")
    eq(#XrayEntry.newSentences("He is ill.", "He is ill. So is she.", { "Venn" }), 0, "it stands there as it is")
    eq(#XrayEntry.newSentences("He is ill.", "He is old.", { "Venn" }), 1)
end)
TestRunner:test("a script without spaces is compared by its pairs, one with other stops sentence by sentence", function()
    local before = "她在河边管理渡船。"
    eq(table.concat(XrayEntry.newSentences("她在河边管理渡船。父亲秋天去世了。", before, {}), "|"), "父亲秋天去世了。")
    eq(#XrayEntry.newSentences("她在河边管理渡船多年。", before, {}), 0)
    eq(table.concat(XrayEntry.newSentences("تدير مارا العبّارة. مات أبوها في الخريف؟", "مارا تدير العبارة.", {}), "|"), "مات أبوها في الخريف؟")
end)

TestRunner:suite("opened and closed again")
TestRunner:test("nothing changes, however often", function()
    local d = withLines()
    local before = show(d)
    for _i = 1, 3 do d = XrayEntry.close(XrayEntry.open(d)) end
    eq(show(d), before)
end)
TestRunner:test("it survives being written and read as JSON", function()
    local json = require("json")
    local first = XrayParser.parse(json.encode(withLines()))
    ok(first, "not read back")
    local before = show(first)
    eq(show(XrayEntry.parts(first.characters[1], "characters")), show(XrayEntry.parts(withLines().characters[1], "characters")))
    local again = XrayParser.parse(json.encode(XrayEntry.close(XrayEntry.open(first))))
    eq(show(again), before)
end)

TestRunner:suite("what is visible wins")
TestRunner:test("a text somebody else wrote is the description, whole", function()
    local d = withLines()
    d.characters[1].description = d.characters[1].description .. "\n\n[Merged from \"The girl\"]: She rows."
    local p = XrayEntry.parts(d.characters[1], "characters")
    ok(not p.fits); eq(p.opening, ""); eq(#p.lines, 0)
    eq(p.description, d.characters[1].description)
    eq(p.id, 1, "the entry is still the same one")
    local text = d.characters[1].description
    d = XrayEntry.close(XrayEntry.open(d))
    eq(d.characters[1].description, text, "and it is written back as it stands")
    ok(XrayEntry.parts(d.characters[1], "characters").fits)
end)
TestRunner:test("so is one of the same length whose borders are elsewhere", function()
    local d = withLines()
    local n = #d.characters[1].description
    d.characters[1].description = string.rep("x", n)
    local p = XrayEntry.parts(d.characters[1], "characters")
    ok(not p.fits); eq(p.description, string.rep("x", n))
end)
TestRunner:test("a private part that is damaged counts for nothing", function()
    for _i, bad in ipairs({ "", "x", "1;2;3", "1;9999;1;1;1;;", 7, "3;-1;0;0;0;;" }) do
        local item = { name = "A", description = "A keeper. He rows.", _e = bad }
        local p = XrayEntry.parts(item, "characters")
        ok(not p.fits); eq(p.description, "A keeper. He rows.")
    end
end)
TestRunner:test("an id that two entries carry, or that nobody was given, is no id", function()
    local d = XrayEntry.begin(answer(), 10)
    d.characters[4] = { name = "Echo", description = "Sent back by an older version's model.", _e = d.characters[1]._e }
    d.characters[5] = { name = "Far", description = "Invented.", _e = "900;9;0;9;10;;" }
    d = XrayEntry.close(XrayEntry.open(d))
    eq(XrayEntry.idOf(d.characters[1]), 1)
    eq(XrayEntry.idOf(d.characters[4]), 6)
    eq(XrayEntry.idOf(d.characters[5]), 7)
    eq(d.__entries.next, 8)
end)

TestRunner:suite("ties")
TestRunner:test("a name becomes its entry, and a name nobody bears stays as written", function()
    local X = XrayEntry.open(XrayEntry.begin(answer(), 10))
    local mara, venn = byName(X, "Mara Venn"), byName(X, "Old Venn")
    eq(XrayEntry.tieOf(mara, venn.id).word, "father")
    eq(XrayEntry.tieOf(venn, mara.id).word, "daughter")
    eq(XrayEntry.tieOf(venn, nil, "aunt oda").word, "sister")
    ok(XrayEntry.tied(mara, byName(X, "Tobin")))
    ok(not XrayEntry.tied(venn, byName(X, "Tobin")))
    eq(show(XrayEntry.close(X).characters[2].connections), show({ "Mara Venn (daughter)", "Aunt Oda (sister)" }))
end)
TestRunner:test("a renamed entry is renamed in every tie to it", function()
    local d = XrayEntry.begin(answer(), 10)
    ok(XrayParser.renameItem(d, "characters", "Old Venn", "Aldous Venn"))
    d = XrayEntry.close(XrayEntry.open(d))
    eq(show(d.characters[1].connections), show({ "Aldous Venn (father)", "Tobin (friend)" }))
end)
TestRunner:test("a tie somebody rewrote to name another entry names that one", function()
    local d = XrayEntry.begin(answer(), 10)
    d.characters[1].connections[1] = "Tobin (stepfather)"
    local X = XrayEntry.open(d)
    local mara, tobin = byName(X, "Mara Venn"), byName(X, "Tobin")
    eq(XrayEntry.tieOf(mara, tobin.id).word, "stepfather; friend", "both strings are about Tobin now")
    eq(XrayEntry.tieOf(mara, byName(X, "Old Venn").id), nil)
end)
TestRunner:test("two entries of one name: the id says which one is meant", function()
    local d = XrayEntry.begin(answer(), 10)
    local X = XrayEntry.open(d)
    local miller = XrayEntry.add(X, "characters", { name = "Tobin", identity = "The miller of the upper weir.",
        description = "A stranger." }, 20)
    XrayEntry.setApart(X, miller, byName(X, "Mara Venn"))
    XrayEntry.addTie(miller, "landlord", byName(X, "Old Venn"), "tenant")
    d = XrayEntry.close(X)
    eq(show(d.characters[2].connections), show({ "Mara Venn (daughter)", "Aunt Oda (sister)", "Tobin (landlord)" }))
    X = XrayEntry.open(d)
    eq(XrayEntry.tieOf(X.by_id[2], 6).word, "landlord")
    eq(XrayEntry.tieOf(X.by_id[2], 3), nil)
    eq(XrayEntry.tieOf(X.by_id[1], 3).word, "friend", "the first Tobin is still the friend")
    local E, why = XrayEntry.byName(X, "Tobin")
    eq(E, nil); eq(why, "ambiguous")
end)
TestRunner:test("a name with brackets of its own is read whole", function()
    local X = XrayEntry.open(XrayEntry.begin({ characters = {
        { name = "John Hale (the elder)", description = "A miller." },
        { name = "John Hale (the younger)", description = "His son." },
        { name = "Ilse", description = "A weaver.", connections = {
            "John Hale (the elder) (father)", "John Hale (the younger)", "John Hale (someone)" } },
    } }, 10))
    local ilse = byName(X, "Ilse")
    eq(XrayEntry.tieOf(ilse, 1).word, "father")
    eq(XrayEntry.tieOf(ilse, 2).word, nil)
    eq(XrayEntry.tieOf(ilse, nil, "John Hale").word, "someone")
    eq(show(XrayEntry.close(X).characters[3].connections),
        show({ "John Hale (the elder) (father)", "John Hale (the younger)", "John Hale (someone)" }))
end)
TestRunner:test("a name nobody bore becomes the entry that comes to bear it", function()
    local X = XrayEntry.open(XrayEntry.begin(answer(), 10))
    XrayEntry.add(X, "characters", { name = "Aunt Oda", identity = "The ferry keeper's sister.", description = "She sews." }, 20)
    X = XrayEntry.open(XrayEntry.close(X))
    eq(XrayEntry.tieOf(byName(X, "Old Venn"), byName(X, "Aunt Oda").id).word, "sister")
end)
TestRunner:test("each side holds the other one's word", function()
    local X = XrayEntry.open(XrayEntry.begin(answer(), 10))
    local tobin, venn, place = byName(X, "Tobin"), byName(X, "Old Venn"), byName(X, "The Crossing")
    ok(XrayEntry.addTie(tobin, "apprentice", venn, "master"))
    ok(XrayEntry.addTie(venn, "keeper", place, nil))
    ok(XrayEntry.addTie(tobin, nil, place, nil))
    ok(not XrayEntry.addTie(tobin, "friend", tobin, "friend"), "nobody is tied to himself")
    ok(XrayEntry.addTie(tobin, nil, nil, "aunt", "Aunt Oda"))
    local d = XrayEntry.close(X)
    eq(show(d.characters[3].connections), show({ "Old Venn (master)", "The Crossing", "Aunt Oda (aunt)" }))
    eq(show(d.characters[2].connections), show({ "Mara Venn (daughter)", "Aunt Oda (sister)", "Tobin (apprentice)" }))
    eq(show(d.locations[1].references), show({ "Mara Venn", "the mill", "Old Venn (keeper)" }))
end)
TestRunner:test("new words take the place of the old ones, and a missing one is filled in", function()
    local X = XrayEntry.open(XrayEntry.begin(answer(), 10))
    local mara, tobin = byName(X, "Mara Venn"), byName(X, "Tobin")
    XrayEntry.addTie(tobin, "husband", mara, "wife")
    local d = XrayEntry.close(X)
    eq(show(d.characters[1].connections), show({ "Old Venn (father)", "Tobin (husband)" }))
    eq(show(d.characters[3].connections), show({ "Mara Venn (wife)" }))
end)
TestRunner:test("a tie proves two entries two only when it says what one is to the other", function()
    local X = XrayEntry.open(XrayEntry.begin(answer(), 10))
    local tobin, venn, mara = byName(X, "Tobin"), byName(X, "Old Venn"), byName(X, "Mara Venn")
    XrayEntry.addTie(tobin, nil, venn, nil)
    eq(XrayEntry.tieOf(tobin, venn.id).word, nil)
    ok(not XrayEntry.tied(tobin, venn) and not XrayEntry.tied(venn, tobin), "the two are only seen together")
    ok(XrayEntry.tied(tobin, mara) and XrayEntry.tied(mara, tobin), "from either side")
    XrayEntry.addTie(venn, "master", tobin, nil)
    ok(XrayEntry.tied(tobin, venn), "a word that comes later")
end)
TestRunner:test("a second tie of the same two in one answer stands beside the first", function()
    local X = XrayEntry.open(XrayEntry.begin({ characters = { { name = "Sela" }, { name = "Dov" } } }, 10))
    local sela, dov = X.entries[1], X.entries[2]
    XrayEntry.addTie(sela, "sister", dov, "brother", nil, true)
    XrayEntry.addTie(sela, "creditor", dov, "debtor", nil, true)
    XrayEntry.addTie(sela, "sister", dov, "brother", nil, true)
    eq(XrayEntry.tieOf(sela, dov.id).word, "brother; debtor"); eq(XrayEntry.tieOf(dov, sela.id).word, "sister; creditor")
    XrayEntry.addTie(sela, "wife", dov, "husband")
    eq(XrayEntry.tieOf(dov, sela.id).word, "wife", "a later answer's words replace them")
end)
TestRunner:test("a word is short text without loose brackets", function()
    eq(XrayEntry.cleanWord(" the one\nwho rows "), "the one who rows")
    eq(XrayEntry.cleanWord("friend (once)"), "friend (once)")
    eq(XrayEntry.cleanWord("friend (once"), "friend once")
    eq(XrayEntry.cleanWord(")friend("), "friend")
    eq(XrayEntry.cleanWord("  "), nil)
    eq(XrayEntry.cleanWord(nil), nil)
end)

TestRunner:suite("taking an entry out, the pairs, the strip")
TestRunner:test("a removed entry is gone, and a tie to it is a name again", function()
    local X = XrayEntry.open(XrayEntry.begin(answer(), 10))
    XrayEntry.remove(X, byName(X, "Tobin"))
    local d = XrayEntry.close(X)
    eq(#d.characters, 2)
    eq(show(d.characters[1].connections), show({ "Old Venn (father)", "Tobin (friend)" }))
    eq(d.characters[1]._e:match(";([%d,]*)$"), "2,0")
end)
TestRunner:test("two that are known to be two are kept as a pair", function()
    local X = XrayEntry.open(XrayEntry.begin(answer(), 10))
    XrayEntry.setApart(X, byName(X, "Tobin"), byName(X, "Mara Venn"))
    X.pairs["1-2"] = 1
    local d = XrayEntry.close(X)
    eq(show(d.__entries.pairs), show({ ["1-3"] = "apart", ["1-2"] = 1 }))
    local found = XrayEntry.apartPairs(d)
    eq(#found, 1); eq(found[1][1].name, "Mara Venn"); eq(found[1][2].name, "Tobin")
    eq(XrayEntry.apartPairs(answer()), nil)
end)
TestRunner:test("the strip leaves no private part and changes nothing a reader sees", function()
    local d = withLines()
    local json = require("json")
    ok(XrayEntry.inJSON(json.encode(d)))
    ok(XrayEntry.strip(d))
    ok(not XrayEntry.inJSON(json.encode(d)))
    ok(d.characters[1].description:find("45%: She takes over", 1, true))
    ok(not XrayEntry.strip(d), "nothing left to take out")
end)

TestRunner:suite("an entry rewritten whole (an AI merge, an older version of the plugin)")
local function rewriteMara(d)
    XrayParser.merge(d, { characters = {
        { name = "Mara Venn", aliases = { "Mara" }, role = "Protagonist", description = "She now runs the ferry alone, her father being dead.",
            connections = { "Old Venn (late father)" } },
        { name = "Hale", description = "A miller." } }, current_state = { summary = "Later." } }, {})
    return d
end
TestRunner:test("its text is taken whole, it keeps its number, and the rest keeps its parts", function()
    local d = rewriteMara(withLines())
    ok(XrayEntry.isByEntry(d), "the top part is still there")
    local X = XrayEntry.open(d)
    local mara = byName(X, "Mara Venn")
    eq(mara.id, 1)
    eq(mara.opening, ""); eq(#mara.lines, 0)
    eq(mara.description, "She now runs the ferry alone, her father being dead.")
    eq(XrayEntry.tieOf(mara, 2) and XrayEntry.tieOf(mara, 2).word, "late father")
    eq(byName(X, "Old Venn").opening, "The keeper of the ferry.")
    eq(XrayEntry.tieOf(byName(X, "Old Venn"), 1).word, "daughter", "the ties others hold to it still mean it")
    eq(byName(X, "Hale").id, 6, "a new entry gets the next free id")
end)
TestRunner:test("what a chat or a merge is sent holds none, with a carried list beside it and without", function()
    for _i, strip in ipairs({ XrayParser.stripDormantJSON, XrayParser.stripForPromptJSON }) do
        for _j, rows in ipairs({ {}, { { name = "Dov", category = "characters", source = "An earlier book" } } }) do
            local d = XrayEntry.begin(answer(), 10)
            d.__dormant = #rows > 0 and rows or nil
            local sent = strip(XrayParser.serialize(d))
            ok(not sent:find('"_e"', 1, true) and not sent:find("__entries", 1, true) and not sent:find("Dov", 1, true), sent)
            eq(XrayParser.parse(sent).characters[1].description, d.characters[1].description)
        end
        local plain = XrayParser.serialize(answer())
        eq(strip(plain), plain, "an X-Ray that has none goes as it is")
        -- to the byte, and so does what is no X-Ray at all
        for _j, s in ipairs({ '{ "type" : "fiction", "characters" : [] }', '{ "_e": broken', '{ "error" : "no", "_e" : "1" }' }) do
            eq(strip(s), s)
        end
        eq(strip(nil), nil)
    end
end)
TestRunner:test("an older version of the plugin drops the private part: a new number, nothing else lost", function()
    local d = rewriteMara(withLines())
    d.characters[1]._e = nil
    local X = XrayEntry.open(d)
    local mara = byName(X, "Mara Venn")
    eq(mara.id, 6); eq(byName(X, "Hale").id, 7)
    eq(XrayEntry.tieOf(byName(X, "Old Venn"), 6).word, "daughter", "found again by the name in the string")
end)
TestRunner:test("another text of the very same length is taken whole too", function()
    local d = XrayEntry.begin(answer(), 10)
    local item = d.characters[1]
    local i = #"The ferry keeper's daughter, who tells the story."
    -- as long as the old text, with a space right where its opening ended
    local other = ("She rows and rows across the river until the rain "):rep(3):sub(1, i) .. " and then the rest of it"
    other = other .. ("."):rep(#item.description - #other)
    eq(#other, #item.description); eq(other:sub(i + 1, i + 1), " ")
    item.description = other
    local p = XrayEntry.parts(item, "characters")
    ok(not p.fits); eq(p.opening, ""); eq(p.description, other); eq(p.id, 1)
end)

TestRunner:suite("two entries made one outside an update")
TestRunner:test("the ties of the one that goes come along with their ids; a tie between the two is none", function()
    local d = answer()
    d.characters[4] = { name = "Aunt Oda", aliases = { "Oda" }, description = "She lives upstream.",
        connections = { "Mara Venn (niece)", "Old Venn (brother)", "Tobin (lodger)", "a miller (debtor)" } }
    XrayEntry.begin(d, 10)
    local mara, oda = d.characters[1], d.characters[4]
    mara.aliases[#mara.aliases + 1] = "Aunt Oda"
    XrayEntry.takeTies(mara, oda, "characters")
    eq(show(mara.connections), show({ "Old Venn (father)", "Tobin (friend)", "Old Venn (brother)", "Tobin (lodger)", "a miller (debtor)" }))
    eq(show(XrayEntry.tieIds(mara)), show({ 2, 3, 2, 3, 0 }))
    ok(XrayEntry.parts(mara, "characters").fits, "its own text still stands in its parts")
    table.remove(d.characters, 4)
    local X = XrayEntry.open(d)
    eq(XrayEntry.tieOf(byName(X, "Mara Venn"), 3).word, "friend; lodger", "two words about one person are one tie")
    eq(#byName(X, "Mara Venn").ties, 3)
end)
TestRunner:test("the one that stays held the tie: it goes too, and one to a namesake stays", function()
    local d = answer()
    d.characters[4] = { name = "Tobin", identity = "A miller at the upper bridge.", description = "",
        connections = { "Mara Venn (customer)", "Tobin (cousin)" } }
    XrayEntry.begin(d, 10)
    local miller = d.characters[4]
    -- the miller's "Tobin" is the ferry's hand: that is what its number says
    miller[XrayEntry.KEY] = miller[XrayEntry.KEY]:gsub("[^;]*$", "1,3")
    -- Mara and her friend made one: her tie to him goes, her father's stays
    local mara = d.characters[1]
    mara.aliases[#mara.aliases + 1] = "Tobin"
    XrayEntry.takeTies(mara, d.characters[3], "characters")
    eq(show(mara.connections), show({ "Old Venn (father)" })); eq(show(XrayEntry.tieIds(mara)), show({ 2 }))
    -- the miller made one with her father: his tie to the other Tobin is no tie to himself
    local venn = d.characters[2]
    venn.aliases[#venn.aliases + 1] = "Tobin"
    XrayEntry.takeTies(venn, miller, "characters")
    eq(show(venn.connections), show({ "Mara Venn (daughter)", "Aunt Oda (sister)", "Mara Venn (customer)", "Tobin (cousin)" }))
    eq(show(XrayEntry.tieIds(venn)), show({ 1, 0, 1, 3 }))
end)
TestRunner:test("in any other X-Ray the strings alone come along", function()
    local keep = { name = "A", connections = { "C (friend)" } }
    XrayEntry.takeTies(keep, { name = "B", connections = { "c (friend)", "A (rival)", "D (son)" } }, "characters")
    eq(show(keep), show({ name = "A", connections = { "C (friend)", "D (son)" } }))
    local place = { name = "The mill" }
    XrayEntry.takeTies(place, { name = "Mill", references = { "Tobin" } }, "locations")
    eq(show(place.references), show({ "Tobin" }))
    XrayEntry.takeTies(place, { name = "Mill" }, "locations")
    eq(#place.references, 1)
    local a = { name = "A", aliases = { "B" }, connections = { "B (rival)", "C (friend)" } }
    XrayEntry.takeTies(a, { name = "B" }, "characters")
    eq(show(a.connections), show({ "C (friend)" }), "a tie the one that stays held to the one that goes")
    local bare = { name = "A" }
    XrayEntry.takeTies(bare, { name = "B", connections = { "A (rival)" } }, "characters")
    eq(show(bare), show({ name = "A" }), "no list where none was")
end)
TestRunner:test("its text is due to be written again; an entry of any other X-Ray is left as it is", function()
    local d = XrayEntry.begin(answer(), 10)
    XrayEntry.markStale(d.characters[1])
    local p = XrayEntry.parts(d.characters[1], "characters")
    eq(p.at, -1); ok(p.fits)
    local plain = { name = "A", description = "Text." }
    XrayEntry.markStale(plain)
    eq(show(plain), show({ name = "A", description = "Text." }))
end)
TestRunner:test("a pair is forgotten when one of the two is gone", function()
    local X = XrayEntry.open(XrayEntry.begin(answer(), 10))
    XrayEntry.setApart(X, byName(X, "Tobin"), byName(X, "Mara Venn"))
    X.pairs["1-2"] = 1
    local d = XrayEntry.close(X)
    table.remove(d.characters, 3)
    d = XrayEntry.close(XrayEntry.open(d))
    eq(show(d.__entries.pairs), show({ ["1-2"] = 1 }))
end)

TestRunner:suite("whose a number is in another version")
-- An update of an X-Ray that meets these people: each gets the next number
local function grown(data, people)
    local X = XrayEntry.open(data)
    for _idx, item in ipairs(people) do XrayEntry.add(X, "characters", item, 10) end
    return XrayEntry.close(X)
end
local function copyOf(data) return XrayParser.parse(XrayParser.serialize(data)) end
TestRunner:test("the ids two versions share, and those each gave to somebody else", function()
    local first = XrayEntry.begin(answer(), 5) -- 1 to 5
    local line = XrayEntry.lineOf(first)
    local forty = grown(copyOf(first), { { name = "Oren" }, { name = "Sela" } }) -- 6, 7
    local sixty = grown(copyOf(forty), { { name = "Hale" } }) -- 8
    local says = XrayEntry.numberIn
    local l40, l60 = XrayEntry.lineOf(forty), XrayEntry.lineOf(sixty)
    eq(says(3, l60, line), "same"); eq(says(3, line, l60), "same"); eq(says(7, l40, l60), "same")
    eq(says(6, l40, line), "later", "it is from before that one")
    eq(says(8, l60, l40), "later"); eq(says(7, l60, l40), "same")
    -- from the first version another way: the next ids went to others
    local other = XrayEntry.lineOf(grown(copyOf(first), { { name = "Dov" }, { name = "Sela" } }))
    eq(says(5, l60, other), "same"); eq(says(6, l60, other), nil); eq(says(7, other, l60), nil)
    eq(says(8, l60, other), nil, "nor one the other has not given out yet")
    -- ... and to the same ones: then it is as if one version
    eq(XrayEntry.lineOf(grown(copyOf(first), { { name = "Oren" }, { name = "Sela" } })), l40)
    -- a name is not enough: his first sentence is another one
    eq(says(6, l40, XrayEntry.lineOf(grown(copyOf(first), { { name = "Oren", identity = "A smith." }, { name = "Sela" } }))), nil)
    -- built anew: nothing in common
    local anew = answer()
    table.remove(anew.characters, 1)
    eq(says(1, line, XrayEntry.lineOf(XrayEntry.begin(anew, 5))), nil)
    -- an update that met nobody changes nothing here; nor do edits
    local quiet = grown(copyOf(forty), {})
    eq(XrayEntry.lineOf(quiet), l40)
    quiet.characters[1].name, quiet.characters[2].description = "Mara of the Crossing", "Gone."
    eq(XrayEntry.lineOf(XrayEntry.close(XrayEntry.open(quiet))), l40)
    -- nothing to go by
    eq(says(nil, line, line), nil); eq(says(1, nil, line), nil); eq(says(1, line, nil), nil)
    eq(XrayEntry.lineOf(answer()), nil); eq(XrayEntry.lineOf(nil), nil)
    eq(XrayEntry.lineOf(XrayEntry.begin({ type = "fiction", characters = {} }, 5)), nil, "nobody has a number")
end)
TestRunner:test("an entry put in by hand has its number from the next update on, and the versions part there", function()
    local live = XrayEntry.begin(answer(), 5)
    local ahead = grown(copyOf(live), { { name = "Oren" } })
    table.insert(live.characters, { name = "Dov", description = "From the carried list." })
    eq(XrayParser.whoIs(live, "characters", live.characters[4]), nil)
    XrayEntry.close(XrayEntry.open(live))
    local dov = XrayParser.whoIs(live, "characters", live.characters[4])
    eq(dov.id, 6)
    local at, known = XrayParser.placeById(ahead, "characters", dov)
    eq(at, nil, "6 is Oren there"); eq(known, nil)
end)

TestRunner:suite("a reader's edit on one of two entries of one name")
-- A grandfather (3) and his grandson (6), whom an update met later
local function namesakes(from)
    local d = grown(from or XrayEntry.begin(answer(), 5), { { name = "Tobin", identity = "The old hull-mender's grandson.",
        aliases = { "Toby" }, description = "He sings." } })
    eq(XrayEntry.idOf(d.characters[3]), 3)
    return d
end
local function who(d, i, name) return XrayParser.whoIs(d, "characters", d.characters[i], name) end
TestRunner:test("the name alone is refused, the entry's number means it", function()
    local d = namesakes()
    local function said(w) return w and w.id .. (w.shared and " shared" or "") .. (w.line == XrayEntry.lineOf(d) and "" or " ?") end
    eq(said(who(d, 1)), "1", "nobody shares her name")
    eq(said(who(d, 4)), "6 shared")
    eq(said(who(d, 1, "Tobin")), "1 shared", "a name she is to get")
    eq(said(who(d, 4, "Toby Venn")), "6")
    eq(who(answer(), 1), nil, "an X-Ray that gives no numbers")
    eq(XrayParser.whoIs(d, "characters", nil), nil); eq(XrayParser.whoIs(d, "themes", d.characters[1]), nil)
    ok(not XrayParser.renameItem(d, "characters", "Tobin", "Toby Venn"), "which of the two is not said")
    ok(XrayParser.renameItem(d, "characters", "Tobin", "Toby Venn", who(d, 4)))
    eq(d.characters[3].name, "Tobin"); eq(d.characters[4].name, "Toby Venn")
    eq(show(d.characters[4].aliases), show({ "Tobin", "Toby" }))
    eq(said(who(d, 3)), "3", "the other one's name is its own now")
end)
TestRunner:test("where an entry stands: by its number, else by a name that is one entry's; never a guess", function()
    local d = namesakes()
    local function at(name, id, shared, line)
        return XrayParser.placeOf(d, "characters", name, id and { id = id, shared = shared, line = line or XrayEntry.lineOf(d) })
    end
    eq(at("Tobin"), nil); eq(at("Tobin", 6, true), 4); eq(at("Tobin", 3), 3); eq(at("Mara Venn"), 1)
    eq(at("Mara Venn", 3), nil, "the one meant has another name here"); eq(at("Nobody", 6), nil)
    eq(at("Mara Venn", 9), nil, "the one meant is not here yet")
    -- the number of another numbering: the name's one entry
    eq(at("Mara Venn", 3, nil, "1f.9"), 1); eq(at("Tobin", 3, nil, "1f.9"), nil)
    eq(at("Mara Venn", 3, true, "1f.9"), nil, "... but the one meant was one of two")
    -- the one of the number was made one with another since
    table.remove(d.characters, 3)
    eq(at("Mara Venn", 3), 1); eq(at("Tobin", 3), 3); eq(at("Tobin", 3, true), nil)
    eq(XrayParser.placeOf(nil, "characters", "Tobin"), nil)
end)
TestRunner:test("names added, names taken away, back to the carried list", function()
    local d = namesakes()
    ok(not XrayParser.addItemAliases(d, "characters", "Tobin", { "the singer" }))
    ok(XrayParser.addItemAliases(d, "characters", "Tobin", { "the singer" }, who(d, 4)))
    eq(show(d.characters[4].aliases), show({ "Toby", "the singer" })); eq(#d.characters[3].aliases, 0)
    ok(XrayParser.dropAliases(d, "characters", "Tobin", { "toby" }, who(d, 4)))
    eq(show(d.characters[4].aliases), show({ "the singer" }))
    d.characters[4].background = { { source = "An earlier book", text = "He was a boy." } }
    ok(not XrayParser.demoteToStub(d, "characters", "Tobin", { id = 9, line = XrayEntry.lineOf(d) }), "no entry of that number")
    ok(XrayParser.demoteToStub(d, "characters", "Tobin", who(d, 4)))
    eq(#d.characters, 3); eq(d.__dormant[1].description, "The old hull-mender's grandson. He sings.")
end)
TestRunner:test("a carried row linked by hand goes to the one the reader stands on", function()
    local d = namesakes()
    d.__dormant = { { name = "Tobin Hale", category = "characters", source = "Book One", description = "A singer of the fair." } }
    ok(not XrayParser.wakeStubInto(d, 1, "Tobin Hale", "characters", "Tobin"))
    ok(XrayParser.wakeStubInto(d, 1, "Tobin Hale", "characters", "Tobin", who(d, 4)))
    eq(d.characters[4].background[1].text, "A singer of the fair."); eq(d.characters[3].background, nil)
    eq(show(d.characters[4].aliases), show({ "Toby", "Tobin Hale" })); eq(#(d.__dormant or {}), 0)
end)
TestRunner:test("the edits replayed into checkpoints: one without that entry is left alone", function()
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local ahead, before = namesakes(), XrayEntry.begin(answer(), 5)
    local son = who(ahead, 4)
    local rename = WriteBack.renameEdit("characters", "Tobin", "Toby Venn", son)
    ok(rename(ahead)); eq(ahead.characters[4].name, "Toby Venn"); eq(ahead.characters[3].name, "Tobin")
    ok(not rename(before), "its one Tobin is the grandfather"); eq(before.characters[3].name, "Tobin")
    ahead, before = namesakes(), XrayEntry.begin(answer(), 5)
    local alias = WriteBack.aliasEdit("characters", "Tobin", { "the singer" }, son)
    ok(alias(ahead)); ok(not alias(ahead), "nothing new the second time"); ok(not alias(before))
    ok(WriteBack.dropAliasesEdit("characters", "Tobin", { "the singer" }, son)(ahead))
    eq(show(ahead.characters[4].aliases), show({ "Toby" }))
    -- renamed when he was the only Tobin here, and before the checkpoint met him:
    -- its Tobin is the grandfather all the same
    son.shared = nil
    ok(not WriteBack.renameEdit("characters", "Tobin", "Toby Venn", son)(before)); eq(before.characters[3].name, "Tobin")
end)
TestRunner:test("... renamed while he was the only one: the checkpoint that holds two takes it for him", function()
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local live, ahead = XrayEntry.begin(answer(), 5), namesakes()
    local rename = WriteBack.renameEdit("characters", "Tobin", "Old Tobin", who(live, 3))
    ok(rename(ahead)); eq(ahead.characters[3].name, "Old Tobin"); eq(ahead.characters[4].name, "Tobin")
    -- the new name is another entry's there: the numbers keep the two apart
    ahead = namesakes()
    rename = WriteBack.renameEdit("characters", "Mara Venn", "Tobin", who(live, 1))
    ok(rename(ahead)); eq(ahead.characters[1].name, "Tobin"); eq(#ahead.characters, 4)
    -- (an X-Ray without numbers never gets a second entry of a name)
    ok(not WriteBack.renameEdit("characters", "Mara Venn", "Tobin")(answer()))
end)
TestRunner:test("... two versions that went on by themselves: a number only one of them gave to him", function()
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local live = namesakes()
    -- the checkpoint, from the same earlier version, met somebody else first
    local ahead = namesakes(grown(XrayEntry.begin(answer(), 5), { { name = "Oren", description = "A drover." } }))
    eq(XrayEntry.idOf(ahead.characters[4]), 6); eq(ahead.characters[4].name, "Oren")
    ok(not WriteBack.renameEdit("characters", "Tobin", "Toby Venn", who(live, 4))(ahead), "which of its two is not said")
    ok(not WriteBack.aliasEdit("characters", "Tobin", { "the singer" }, who(live, 4))(ahead))
    eq(ahead.characters[4].name, "Oren", "and it is not Oren")
    -- the grandfather had his number before they parted
    ok(WriteBack.renameEdit("characters", "Tobin", "Old Tobin", who(live, 3))(ahead)); eq(ahead.characters[3].name, "Old Tobin")
    -- somebody nobody shares a name with is found by it
    local oren = who(ahead, 4)
    live = grown(live, { { name = "Oren" } })
    ok(WriteBack.renameEdit("characters", "Oren", "Oren Hale", oren)(live)); eq(live.characters[5].name, "Oren Hale")
end)
TestRunner:test("which entry of another version one is: by its number, or by its name and what is said of it", function()
    local d = namesakes()
    local mender, singer = d.characters[3], d.characters[4]
    local function there(after, item)
        local twin, another = XrayParser.counterpart(d, after, "characters", item)
        return (twin and XrayEntry.idOf(twin) or "none") .. (another and ", another one is there" or "")
    end
    eq(there(namesakes(), mender) .. " " .. there(namesakes(), singer), "3 6")
    -- a version from before the second one: its Tobin is the first
    local early = XrayEntry.begin(answer(), 5)
    eq(there(early, mender), "3"); eq(there(early, singer), "none, another one is there")
    -- renamed here since, by the reader; and named anew there, by an update
    XrayParser.renameItem(d, "characters", "Tobin", "Toby Venn", who(d, 4))
    eq(there(namesakes(), singer), "6"); eq(there(early, singer), "none, another one is there")
    local ahead = grown(namesakes(), { { name = "Tobin", identity = "A third one, a drover." } })
    ahead.characters[4].name, ahead.characters[4].aliases = "Tobiah", {}
    eq(there(ahead, singer), "6", "under any name")
    -- made one with another since: the one that goes by his name
    table.remove(ahead.characters, 4)
    ahead.characters[2].aliases = { "Venn", "Toby Venn" }
    eq(there(ahead, singer), "2"); ahead.characters[2].aliases = {}
    eq(there(ahead, singer), "3", "by another name of his; of two the nearest text, else the first")
    ahead.characters[3].name, ahead.characters[4].name = "Somebody", "Someone"
    eq(there(ahead, singer), "none")
    -- the number is another entry's there (each version went on by itself): the name says it
    local other = namesakes(grown(XrayEntry.begin(answer(), 5), { { name = "Oren", description = "A singer at the fair, a grandson." } }))
    eq(there(other, singer), "7"); eq(there(other, mender), "3")
    -- built anew: numbers say nothing, the texts tell the two apart
    local fresh = XrayEntry.begin(XrayParser.parse(XrayParser.serialize({ type = "fiction", characters = {
        { name = "Tobin", identity = "He mends the hull of the ferry." },
        { name = "Mara Venn", identity = "She keeps the ledger." },
        { name = "Tobin", identity = "A singer at the fair, the hull-mender's grandson." } } })), 5)
    fresh.characters[1], fresh.characters[3] = fresh.characters[3], fresh.characters[1]
    eq(there(fresh, singer) .. " " .. there(fresh, mender), "3 1", "the singer came first there")
    -- built anew with one of them: he is the one his text is of, and never the other
    table.remove(fresh.characters, 1)
    eq(there(fresh, mender), "1"); eq(there(fresh, singer), "none, another one is there")
    -- nobody of that name
    fresh.characters[2].name = "Somebody else"
    eq(there(fresh, mender), "none")
    eq(there({}, mender), "none", "no such list there")
    d.characters[2].aliases = { "the smuggler" }
    fresh.characters[2].name = "Tobin"
    eq(there(fresh, d.characters[2]), "none", "by another name of his neither")
    table.insert(fresh.characters, 1, "a word where an entry belongs")
    eq(there(fresh, d.characters[2]), "none")
    -- among versions of one X-Ray the number stands, whatever the texts say by then
    early.characters[3].description = singer.description
    eq(there(early, singer), "none, another one is there"); eq(there(early, mender), "3")
end)
TestRunner:test("what one holds from other books goes along to another version, but for a name that is somebody's there", function()
    local d = XrayEntry.begin({ type = "fiction", characters = { { name = "Mara", aliases = { "the rower" } }, { name = "Tobin" } } }, 10)
    local mara, known = d.characters[1], XrayParser.knownNames(d)
    eq(show(known), show({ mara = true, tobin = true, ["the rower"] = true }))
    ok(XrayParser.takeCarried(mara, { aliases = { "Miss Venn", "tobin", "THE ROWER", "miss venn" } }, known), "a name alone is something")
    eq(show(mara.aliases), show({ "the rower", "Miss Venn" }))
    ok(not XrayParser.takeCarried(mara, { aliases = { "Miss Venn" } }, known), "nothing the second time")
    ok(not XrayParser.takeCarried(d.characters[2], {}, known)); eq(d.characters[2].aliases, nil)
end)
TestRunner:test("a rebuild or another checkpoint gets the reader's name back on the one that was renamed", function()
    -- the AI named two of them Tobin and the reader renamed the singer
    local names = { ["Toby Venn"] = { ai_name = "Tobin", ai_shared = true, typed = { "Toby Venn", "the singer" } } }
    local live = namesakes()
    XrayParser.renameItem(live, "characters", "Tobin", "Toby Venn", who(live, 4))
    local d = namesakes()
    eq(XrayParser.keepRenames(d, names, live), 1)
    eq(d.characters[4].name, "Toby Venn"); eq(d.characters[3].name, "Tobin")
    eq(show(d.characters[4].aliases), show({ "Tobin", "Toby", "the singer" }))
    eq(XrayParser.keepRenames(d, names, live), 0, "it has the name already")
    local before = XrayEntry.begin(answer(), 5)
    eq(XrayParser.keepRenames(before, names, live), 0, "its one Tobin is the grandfather")
    eq(before.characters[3].name, "Tobin")
    eq(XrayParser.keepRenames(namesakes(), names, before), 0, "the outgoing one does not hold him either: no guess")
    eq(XrayParser.keepRenames(namesakes(), names), 0, "nor without one")
    -- a rebuild counts anew, and may name him otherwise
    local function anew()
        return XrayEntry.begin(XrayParser.parse(XrayParser.serialize({ type = "fiction", characters = {
            { name = "Toby", identity = "A singer at the fair, the hull-mender's grandson." },
            { name = "Mara Venn", identity = "She keeps the ledger." },
            { name = "Tobin", identity = "He mends the hull of the ferry." } } })), 5)
    end
    local fresh = anew()
    eq(XrayParser.keepRenames(fresh, names, live), 1)
    eq(fresh.characters[1].name, "Toby Venn"); eq(fresh.characters[3].name, "Tobin")
    eq(show(fresh.characters[1].aliases), show({ "Toby", "the singer" }))
    -- renamed before the second Tobin came: nothing says that the name was
    -- shared, and by his number he is found all the same
    names["Toby Venn"].ai_shared = nil
    d = namesakes()
    eq(XrayParser.keepRenames(d, names, live), 1); eq(d.characters[4].name .. "|" .. d.characters[3].name, "Toby Venn|Tobin")
    before = answer()
    eq(XrayParser.keepRenames(before, names), 1, "a name that is one entry's"); eq(before.characters[3].name, "Toby Venn")
    -- both renamed: two titles for one name of the AI's, each to its own, here and in one built anew
    names["Old Tobin"] = { ai_name = "Tobin", typed = { "Old Tobin" } }
    XrayParser.renameItem(live, "characters", "Tobin", "Old Tobin", who(live, 3))
    d = namesakes()
    eq(XrayParser.keepRenames(d, names, live), 2); eq(d.characters[3].name .. "|" .. d.characters[4].name, "Old Tobin|Toby Venn")
    before = XrayEntry.begin(answer(), 5)
    eq(XrayParser.keepRenames(before, names, live), 1); eq(before.characters[3].name, "Old Tobin", "one from before the second")
    fresh = anew()
    eq(XrayParser.keepRenames(fresh, names, live), 2); eq(fresh.characters[1].name .. "|" .. fresh.characters[3].name, "Toby Venn|Old Tobin")
    eq(XrayParser.keepRenames(namesakes(), names), 0, "and without the outgoing one nobody can say")
end)
TestRunner:test("where only the texts can tell, the one that shares the most words is meant", function()
    local d = namesakes()
    local both = { 3, 4 }
    eq(XrayEntry.nearest(d.characters, both, { description = "The hull-mender's grandson, who sings at the fair." }), 4)
    eq(XrayEntry.nearest(d.characters, both, { description = "He mends the ferry and its hull." }), 3)
    eq(XrayEntry.nearest(d.characters, both, { name = "Tobin" }), 3, "nothing said: the first")
    -- an entry rewritten whole (an AI merge) goes to that one, with the number and the ties it had
    XrayParser.merge(d, { characters = { { name = "Tobin", description = "The grandson, who sings at the fair and sails." } } }, {})
    eq(d.characters[3].description, "He mends the ferry's hull.")
    eq(d.characters[4].description, "The grandson, who sings at the fair and sails."); eq(XrayEntry.idOf(d.characters[4]), 6)
    XrayParser.merge(d, { characters = { { name = "Tobin", description = "He mends the ferry, its hull and its oars." } } }, {})
    eq(d.characters[3].description, "He mends the ferry, its hull and its oars.", "the first of the two, too")
    -- terms have their text in another field
    local terms = { { term = "sweep", definition = "A long oar at the stern." }, { term = "sweep", definition = "A bend of the river." } }
    eq(XrayEntry.nearest(terms, both and { 1, 2 }, { term = "sweep", definition = "Where the river has its bend." }), 2)
    eq(XrayEntry.nearest(terms, { 1, 2 }, { term = "sweep" }), 1)
    -- an X-Ray of the way before: the last of two of a name, as ever
    local before = { type = "fiction", characters = { { name = "Tobin", description = "He mends the ferry's hull." },
        { name = "Tobin", description = "A singer at the fair." } } }
    XrayParser.merge(before, { characters = { { name = "Tobin", description = "He mends the ferry's hull and oars." } } }, {})
    eq(before.characters[1].description, "He mends the ferry's hull.")
    eq(before.characters[2].description, "He mends the ferry's hull and oars.")
    local _w, n = XrayEntry.words("The old hull, the OLD hull-mender")
    eq(n, 2, "words of four letters and more, each once")
    _w, n = XrayEntry.words("渡し守")
    eq(n, 2, "a script without spaces: every pair of characters")
end)

TestRunner:suite("the edges of all this")
-- An X-Ray of these people, begun at 10 percent
local function of(people, extra)
    local data = extra or {}
    data.type, data.characters = "fiction", people
    return XrayEntry.begin(data, 10)
end
local function strings(item) return table.concat(item.connections or {}, " | ") end
local function reopened(d) return XrayEntry.close(XrayEntry.open(d)) end

TestRunner:test("a sentence that ends in a quote, or in a bracket, has its stop", function()
    local function opening(sentence, rest) return (XrayEntry.settleOpening(sentence, rest or "")) end
    eq(opening("She said \"no.\""), "She said \"no.\"")
    eq(opening("She came back (or so they say)"), "She came back (or so they say).")
    eq(opening("Who is she?\226\128\157"), "Who is she?\226\128\157")
    local _o, rest = XrayEntry.settleOpening("She said \"no.\"", "She said \"no.\" She left.")
    eq(rest, "She left.")
    _o, rest = XrayEntry.settleOpening("She is ill.", "She is ill.. She left.")
    eq(rest, "She left.")
    _o, rest = XrayEntry.settleOpening("A maid of the house.", "a maid of the house")
    eq(rest, "", "the same without its stop")
    _o, rest = XrayEntry.settleOpening("", "... and so she left.")
    eq(rest, "... and so she left.", "no sentence: nothing to take away")
end)
TestRunner:test("a sentence's last character says how it ends and what follows it", function()
    local function text(opening, rest)
        return of({ { name = "X", identity = opening, description = rest } }).characters[1].description
    end
    eq(text("渡し守の娘！", "帳簿をつける。"), "渡し守の娘！帳簿をつける。")
    eq(text("𠀀𠀁", "帳簿をつける。"), "𠀀𠀁。帳簿をつける。", "a character above U+FFFF")
    eq(text("She laughs 😀", "She rows."), "She laughs 😀. She rows.", "... where pictures stand as well")
    eq(text("កូនស្រីអ្នកចម្លង", "នាងចែវ"), "កូនស្រីអ្នកចម្លង នាងចែវ", "Khmer has no mark for it")
    eq(text("ကူးတို့သမား၏သမီး", "သူမလှော်သည်"), "ကူးတို့သမား၏သမီး သူမလှော်သည်", "nor has Burmese")
    eq((XrayEntry.settleOpening("\128\129", "")), "\128\129.", "broken bytes break nothing")
end)
TestRunner:test("an entry's text in the other field, or no text at all", function()
    eq(XrayEntry.parts({ term = "sweep", description = "A long oar." }, "lexicon").description, "A long oar.")
    eq(XrayEntry.parts({ name = "Mara", definition = "She rows." }, "characters").description, "She rows.")
    eq(XrayEntry.parts({ name = "Mara", description = 5 }, "characters").description, "")
    eq(XrayEntry.nameOf(5), ""); eq(XrayEntry.fold(nil), ""); eq(XrayEntry.bare(nil), "")
    eq(XrayEntry.tieNames(nil, "Mara"), false); eq(XrayEntry.tieNames({ name = "Mara" }, 5), false)
    -- what an entry never had it does not get
    local d = of({ { name = "Mara" } })
    eq(show(d.characters[1]), show({ name = "Mara", _e = "1;0;0;0;10;;" }))
    local X = XrayEntry.open(d)
    XrayEntry.setNames(X, X.entries[1], "Mara Venn", {})
    eq(X.entries[1].item.aliases, nil)
end)
TestRunner:test("a word with a hyphen or brackets said again is the same word", function()
    local X = XrayEntry.open(of({ { name = "Sela" }, { name = "Dov" } }))
    for _i = 1, 2 do XrayEntry.addTie(X.entries[1], "half-sister", X.entries[2], "half-brother (by marriage)", nil, true) end
    eq(XrayEntry.tieOf(X.entries[1], 2).word, "half-brother (by marriage)"); eq(XrayEntry.tieOf(X.entries[2], 1).word, "half-sister")
end)
TestRunner:test("Japanese: what follows a sentence follows at once, and loses nothing", function()
    local first, second = "渡し守の娘。", "帳簿をつける。"
    local opening, rest = XrayEntry.settleOpening(first, first .. second)
    eq(opening, first); eq(rest, second)
    local d = of({ { name = "マラ", description = first .. second } })
    local X = XrayEntry.open(d)
    XrayEntry.setOpening(X.entries[1], "渡し守の姪。")
    eq(XrayEntry.close(X).characters[1].description, "渡し守の姪。" .. second)
    eq(XrayEntry.parts(d.characters[1], "characters").description, second)
end)
TestRunner:test("names: blank ones and doubles go, brackets alone are a name", function()
    eq(show(XrayEntry.unionNames({ "Tob", " tob ", "" }, nil, { "TOB", "Toby" })), show({ "Tob", "Toby" }))
    eq(show(XrayEntry.aliasesOf({ aliases = { "", "  ", false, " Tob " } })), show({ "Tob" }))
    eq(XrayEntry.bare("Mara Venn (the ferry keeper)"), "Mara Venn"); eq(XrayEntry.bare("(unnamed)"), "(unnamed)")
    -- a term's main name stays in its own field
    local d = XrayEntry.begin(answer(), 10)
    local X = XrayEntry.open(d)
    XrayEntry.setNames(X, byName(X, "sweep"), "sweep oar", { "sweep" })
    XrayEntry.close(X)
    eq(d.lexicon[1].term, "sweep oar"); eq(d.lexicon[1].name, nil); eq(d.lexicon[1].aliases[1], "sweep")
end)
TestRunner:test("another name that two of them have is nobody's", function()
    local X = XrayEntry.open(of({ { name = "Oda", aliases = { "the widow" } }, { name = "Sela", aliases = { "The Widow" } } }))
    local E, why = XrayEntry.byName(X, "the widow")
    eq(E, nil); eq(why, "ambiguous")
    E, why = XrayEntry.byName(X, "the widower")
    eq(E, nil); eq(why, "unknown")
end)
TestRunner:test("a tie without a word to one of two of a name keeps to that one", function()
    local d = of({ { name = "Mara" }, { name = "Tobin" }, { name = "Tobin" } })
    local X = XrayEntry.open(d)
    ok(XrayEntry.addTie(X.by_id[1], nil, X.by_id[3], nil))
    XrayEntry.close(X)
    eq(strings(d.characters[1]), "Tobin"); eq(XrayEntry.tieIds(d.characters[1])[1], 3)
    reopened(d)
    eq(XrayEntry.tieIds(d.characters[1])[1], 3, "and is still his when it is read again")
    d.characters[1].connections[1] = "Tobin(friend)"
    d.characters[1].description = "Somebody else wrote this text."
    reopened(d)
    eq(strings(d.characters[1]), "Tobin (friend)"); eq(XrayEntry.tieIds(d.characters[1])[1], 3, "whoever wrote the text since")
end)
TestRunner:test("dated news whose position somebody changed by hand is text, whole", function()
    local d = of({ { name = "Mara", identity = "The ferry keeper's daughter.", description = "She rows." } })
    local X = XrayEntry.open(d)
    X.entries[1].lines[1] = { at = 45, text = "She leaves." }
    XrayEntry.close(X)
    local text = d.characters[1].description
    ok(text:find("45%", 1, true), text)
    for _i, changed in ipairs({ (text:gsub("45%%", "46%%")), text .. " Nobody sees her." }) do
        d.characters[1].description = changed
        local p = XrayEntry.parts(d.characters[1], "characters")
        eq(p.fits, false); eq(#p.lines, 0); eq(p.description, changed)
    end
end)
TestRunner:test("ties said twice, to oneself, or to nobody", function()
    local d = of({
        { name = "Mara", connections = { "Tobin", "Tobin (friend)", "tobin", "Mara (herself)", "", "  ",
            "Sela (aunt)", "Dorn(uncle)", "Sela", "Oda (aunt) (by marriage)" } },
        { name = "Tobin" }, { name = "Oda" } })
    eq(strings(d.characters[1]), "Tobin (friend) | Sela (aunt) | Dorn(uncle) | Oda (aunt; by marriage)")
    eq(show(XrayEntry.tieIds(d.characters[1])), show({ 2, 0, 0, 3 }))
    -- a word without its space still belongs to the entry its number names
    d.characters[1].connections[1] = "Tobin(friend)"
    reopened(d)
    eq(XrayEntry.tieIds(d.characters[1])[1], 2); eq(d.characters[1].connections[1], "Tobin (friend)")
    -- the one string some models send in place of a list
    local one = { { name = "Mara", connections = "Tobin (friend)" }, { name = "Tobin" } }
    eq(strings(of(one).characters[1]), "Tobin (friend)")
end)
TestRunner:test("an answer that repeats a tie without its word takes no word away", function()
    local d = of({ { name = "Mara" }, { name = "Tobin" } })
    local X = XrayEntry.open(d)
    local mara, tobin = X.by_id[1], X.by_id[2]
    XrayEntry.addTie(mara, "sister", tobin, "brother")
    XrayEntry.addTie(mara, nil, tobin, nil)
    XrayEntry.addTie(mara, nil, tobin, nil, nil, true)
    eq(mara.ties[1].word, "brother"); eq(tobin.ties[1].word, "sister")
    XrayEntry.addTie(mara, nil, tobin, "brother (elder")
    eq(mara.ties[1].word, "brother elder", "a loose bracket would break the string")
    eq(XrayEntry.addTie(mara, nil, nil, "aunt", " "), false); eq(XrayEntry.addTie(mara, nil, nil, "aunt"), false)
    eq(#mara.ties, 1)
end)
TestRunner:test("an entry put in or taken out is found, or not, at once", function()
    local d = of({ { name = "Mara" }, { name = "Tobin" } })
    local X = XrayEntry.open(d)
    eq((XrayEntry.byName(X, "The Mill")), nil)
    local mill = XrayEntry.add(X, "locations", { name = "The Mill", identity = "The mill at the weir.", _e = "1;2;3" }, 20)
    eq(XrayEntry.byName(X, "the mill"), mill); eq(mill.id, 3); eq(mill.at, 20)
    XrayEntry.setApart(X, X.by_id[1], X.by_id[2]); XrayEntry.setApart(X, X.by_id[2], mill)
    XrayEntry.remove(X, mill)
    eq((XrayEntry.byName(X, "the mill")), nil); eq(X.by_id[3], nil)
    eq(show(XrayEntry.close(X).__entries.pairs), show({ ["1-2"] = "apart" }))
    eq(#d.locations, 0)
    -- a number once given is not given again
    X = XrayEntry.open(d)
    eq(XrayEntry.add(X, "locations", { name = "The Weir" }, 30).id, 4)
end)
TestRunner:test("two made one: a tie between them is none, whichever number it names", function()
    local d = of({ { name = "Mara" }, { name = "Tobin" }, { name = "Toby", connections = { "Mara (friend)" } } })
    local X = XrayEntry.open(d)
    XrayEntry.addTie(X.by_id[2], nil, X.by_id[3], "the same?"); XrayEntry.addTie(X.by_id[2], nil, X.by_id[1], "friend")
    XrayEntry.close(X)
    eq(strings(d.characters[2]), "Toby (the same?) | Mara (friend)")
    XrayEntry.takeTies(d.characters[2], d.characters[3], "characters")
    eq(strings(d.characters[2]), "Mara (friend)"); eq(show(XrayEntry.tieIds(d.characters[2])), show({ 1 }))
end)
TestRunner:test("what else a damaged private part could say", function()
    local function first(own, top)
        local d = of({ { name = "Mara", identity = "The ferry keeper's daughter.", description = "She rows." }, { name = "Tobin" } })
        d.characters[1]._e = own or d.characters[1]._e
        d.__entries = top or d.__entries
        return d
    end
    local d = first()
    local good = d.characters[1]._e
    local id, n, i = good:match("^(%d+);(%d+);(%d+);")
    eq(id, "1"); eq(tonumber(n), #d.characters[1].description)
    ok(XrayEntry.parts(d.characters[1], "characters").fits)
    for _k, own in ipairs({ ("1;%s;%s;%d;10;;"):format(n, i, i - 1), ("1;%s;%s;%d;10;;"):format(n, i, n + 1),
        ("1;%s;%s;%d;10;;"):format(n, i, n - 4) }) do
        local p = XrayEntry.parts(first(own).characters[1], "characters")
        eq(p.fits, false, own); eq(p.description, d.characters[1].description); eq(p.id, 1); eq(p.at, 10)
    end
    eq(XrayEntry.parts({ name = "Mara", description = "One.Two.", _e = "1;8;4;8;10;;" }, "characters").fits, false, "no space there")
    -- a number nobody was given yet, or none
    for _k, bad in ipairs({ "0", "3" }) do
        d = reopened(first((good:gsub("^1", bad))))
        eq(XrayEntry.idOf(d.characters[1]), 3); eq(d.__entries.next, 4)
    end
    -- the pairs: only what a pair is
    d = first(nil, { v = 1, next = 3, pairs = { ["1-2"] = "apart", ["2-1x"] = "apart", foo = 1, ["1-3"] = 2 } })
    eq(#XrayEntry.apartPairs(d), 1)
    eq(show(reopened(d).__entries.pairs), show({ ["1-2"] = "apart" }))
    d.__entries.pairs = { ["1-2"] = "asked" }
    eq(XrayEntry.apartPairs(d), nil); eq(reopened(d).__entries.pairs, nil)
    d.__entries.pairs = { ["1-9"] = "apart" }
    eq(XrayEntry.apartPairs(d), nil, "one of the two is not there")
end)
TestRunner:test("a look for private parts, and taking them out, sees either kind", function()
    ok(XrayEntry.inJSON('{"characters":[{"name":"Mara","_e":"1;0;0;0;0;;"}]}')); ok(XrayEntry.inJSON('{"__entries":{"v":1}}'))
    eq(XrayEntry.inJSON('{"characters":[{"name":"Mara"}]}'), false); eq(XrayEntry.inJSON(nil), false)
    eq(XrayEntry.strip({ characters = { { name = "Mara", _e = "1;0;0;0;0;;" } } }), true)
    eq(XrayEntry.strip({ __entries = {}, characters = { { name = "Mara" } } }), true)
    eq(XrayEntry.strip({ characters = { { name = "Mara" } } }), false); eq(XrayEntry.strip("text"), false)
end)

TestRunner:suite("what a row on another book's list says")
TestRunner:test("the entry's text as running prose, without this book's percents", function()
    local d = withLines()
    d.characters[1].background = { { source = "An earlier book", text = "She was small." } }
    ok(XrayParser.demoteToStub(d, "characters", "Mara Venn"))
    eq(d.__dormant[1].description, "The ferry keeper's daughter, who tells the story. She keeps the ledger of the crossing. "
        .. "She takes over the ferry. Her father dies.")
end)

TestRunner:test("the carried names an update is shown: those its text names, each with two others at most", function()
    local d = { type = "fiction", __dormant = {
        { name = "Tobin Hale", category = "characters", aliases = { "Hale", "the singer", "Toby", "Bertin" } },
        { name = "Ines Vardo", category = "characters", aliases = { "the doctor" } } } }
    eq(XrayParser.carriedIndex(d, { text = "Toby sings." }), "Tobin Hale (Toby, Hale)")
    eq(XrayParser.carriedIndex(d, { text = "Nobody comes." }), nil)
    eq(XrayParser.carriedIndex(d), "Tobin Hale (Hale, the singer); Ines Vardo (the doctor)")
end)

TestRunner:suite("the text view")
TestRunner:test("an argument's evidence and weight stand after its text, and after dated news as paragraphs", function()
    local d = { type = "nonfiction", arguments = { { name = "The ferry made the town", description = "The town grew at the crossing.",
        evidence = "The tax rolls.", significance = "It explains the upper mill." } } }
    local text = XrayParser.renderToMarkdown(d, "Book", "10%")
    ok(text:find("**The ferry made the town**: The town grew at the crossing. The tax rolls. It explains the upper mill.\n", 1, true), text)
    local X = XrayEntry.open(XrayEntry.begin(d, 10))
    X.entries[1].lines[1] = { at = 45, text = "The rolls are forged." }
    text = XrayParser.renderToMarkdown(XrayEntry.close(X), "Book", "45%")
    ok(text:find("45%: The rolls are forged.\n\nThe tax rolls.\n\nIt explains the upper mill.\n", 1, true), text)
end)
TestRunner:test("a field after dated news starts a paragraph of its own", function()
    local X = XrayEntry.open(XrayEntry.begin(answer(), 10))
    byName(X, "The Crossing").lines[1] = { at = 45, text = "The landing burns." }
    local text = XrayParser.renderToMarkdown(XrayEntry.close(X), "Book", "45%")
    ok(text:find("A river landing.\n\n45%: The landing burns.\n\nHome.", 1, true), text)
    ok(not text:find("_e", 1, true) and not text:find("__entries", 1, true))
    local plain = XrayParser.renderToMarkdown(XrayEntry.begin(answer(), 10), "Book", "10%")
    ok(plain:find("A river landing.. Home.", 1, true), "one that has none reads as ever")
end)
TestRunner:test("the names under dated news stand apart from the last of them", function()
    local X = XrayEntry.open(XrayEntry.begin(answer(), 10))
    byName(X, "Mara Venn").lines[1] = { at = 45, text = "She rows." }
    byName(X, "The Crossing").lines[1] = { at = 45, text = "It burns." }
    local text = XrayParser.renderToMarkdown(XrayEntry.close(X), "Book", "45%")
    ok(text:find("\n\n45%: She rows.\n\n*(Also known as: Mara)*\n\n*Connections: Old Venn (father), Tobin (friend)*\n", 1, true), text)
    ok(text:find("Home.\n\n*References: Mara Venn, the mill*\n", 1, true), text)
    ok(text:find("He is ill.\n*(Also known as: Venn)*\n*Connections: ", 1, true), "one that has none reads as ever: " .. text)
end)

print(string.format("\n  Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
