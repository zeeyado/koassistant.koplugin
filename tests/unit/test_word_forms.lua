--[[
Unit tests for Russian names in the X-Ray: found in every case, opened from
any of them, and joined across the books of a series.

Run: lua tests/run_tests.lua --unit
]]

package.path = package.path .. ";./?.lua;./?/init.lua"
require("tests.lib.mock_koreader")
-- KOReader's utf8proc, which the unit suite has not: Russian capitals too
local UPPER, LOWER = {}, {}
for low, up in ("аА бБ вВ гГ дД еЕ ёЁ жЖ зЗ иИ йЙ кК лЛ мМ нН оО пП рР сС тТ уУ фФ хХ цЦ чЧ шШ щЩ ъЪ ыЫ ьЬ эЭ юЮ яЯ")
    :gmatch("([\208\209].)([\208\209].)") do UPPER[low], LOWER[up] = up, low end
local function lower(t) return (t:lower():gsub("[\208\209].", LOWER)) end
package.loaded["ffi/utf8proc"] = { lowercase = lower, lowercase_dumb = lower,
    uppercase_dumb = function(t) return (t:upper():gsub("[\208\209].", UPPER)) end }
package.loaded["koassistant.xray.xray_parser"] = nil

local WordForms = require("koassistant.xray.word_forms")
local XrayParser = require("koassistant.xray.xray_parser")
local XrayMerge = require("koassistant.xray.xray_merge")

local T = { passed = 0, failed = 0 }
function T:test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        self.passed = self.passed + 1
        print("  \226\156\147 " .. name)
    else
        self.failed = self.failed + 1
        print("  \226\156\151 " .. name .. ": " .. tostring(err))
    end
end
local function eq(actual, expected, what)
    if actual ~= expected then
        error((what or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
    end
end

-- name = its forms in a text; "!" before a word that is not one
local FORMS = {
    ["путь мага огня"] = "пути мага огня, путем мага огня, путями мага огня, !путь мага, !путевка мага огня",
    ["михаил"] = "михаила, михаилу, михаилом, михаиле, !михаилович",
    ["ян"] = "яна, яну, яном, яне, !янтарь, !обезьян, !янка",
    ["инна"] = "инны, инне, инну, инной, !инн, !иннокентий",
    ["саня"] = "сани, сане, саню, саней, !санный",
    ["мария"] = "марии, марию, марией, !маринад",
    ["цой"] = "цоя, цою, цоем, цое, !цо",
    ["соловей"] = "соловья, соловью, соловьем, соловьи, !солома",
    ["павел"] = "павла, павлу, павлом, !павлин",
    ["огонь"] = "огня, огню, огнем, огни, !огнетушитель",
    ["боец света"] = "бойца света, бойцы света, !бойница света",
    ["клинок"] = "клинка, клинком, клинки, !клин",
    ["светлана"] = "светланы, светлане, светлану, светланой, !свет",
    ["света"] = "светы, свете, свету, светой, !свет, !светом",
    ["эпический посох"] = "эпического посоха, эпическим посохом, эпические посохи",
    ["ночная тень"] = "ночной тени, ночную тень, ночною тенью",
    ["легендарный дворник кармы"] = "легендарного дворника кармы, легендарному дворнику кармы",
    ["умение"] = "умения, умением, умений, !умен",
    ["кольцо-хранилище"] = "кольца-хранилища, кольцом-хранилищем, !кольцо, !хранилище",
    ["перо"] = "пера, перу, пером, !перец",
    ["кристаллы навыка"] = "кристалл навыка, кристалла навыка, кристаллов навыка",
    ["перчатка мороза"] = "перчаток мороза, перчатки мороза, перчаткой мороза",
    ["почта"] = "почты, почте, почтой, !почти",
    ["семя"] = "семени, семена, !семь",
    ["миша"] = "миши, мише, мишу, мишей, миш, !мишка",
    ["духи"] = "дух, духа, духов, духам",
    ["лиси"] = "!лис, !лиса, !лисой",
    ["горожанин"] = "горожане, горожан, горожанина, горожанам",
    ["проклятие"] = "проклятия, проклятий, !проклятый, !проклятого",
    ["пламя"] = "пламени, пламенем, !пламенный",
    ["аванпост-13 торнадо"] = "аванпоста-13 торнадо, аванпосту-13 торнадо, !аванпост-14 торнадо",
}

print("\n=== Testing Russian name forms ===\n")

T:test("a name is found in each of its cases and in no other word", function()
    for name, forms in pairs(FORMS) do
        for part in forms:gmatch("[^,]+") do
            local form = part:match("^%s*(.-)%s*$")
            local other = form:match("^!(.+)")
            local text = "и вот " .. (other or form) .. ", потом"
            eq(XrayParser._countOccurrences(text, name), other and 0 or 1, name .. " / " .. form)
            eq(WordForms.same(name, other or form), not other, "same: " .. name .. " / " .. form)
        end
        eq(XrayParser._countOccurrences("(" .. name .. ")", name), 1, "as written: " .. name)
    end
end)

T:test("a span covers the declined words, bytes and all", function()
    local text = "он шел путем мага огня."
    local sp = XrayParser._collectMatchSpans(text, "путь мага огня")
    eq(#sp, 1)
    eq(text:sub(sp[1][1], sp[1][2]), "путем мага огня")
end)

T:test("other languages are left alone", function()
    for _i, name in ipairs({ "gandalf", "київ", "24", "東京", "honda gold wing" }) do
        eq(WordForms.compile(name), false, name)
        eq(WordForms.anchor(name), name)
    end
    eq(XrayParser._countOccurrences("anna annas", "anna"), 1)
    -- one Kazakh letter, and no part of the word is read as a Russian one
    eq(WordForms.compile("алқа"), false)
    eq(XrayParser._countOccurrences("алақ там", "алқ"), 0)
end)

T:test("ё and е are one letter", function()
    local item = { name = "лёха" }
    local set = XrayParser.matchTermSet(item)
    eq(#XrayParser.occurrencesIn(XrayParser.matchNormalize("леха и лёха, лёхе"), set), 3)
end)

T:test("an entry's mention inside a longer name in any case is the longer one's", function()
    local maga = { term = "маг", definition = "x" }
    local data = { type = "fiction", lexicon = { maga, { term = "путь мага огня", definition = "y" } } }
    local handles = XrayParser.containingMatchHandles(data, maga)
    local norm = XrayParser.matchNormalize("маги шли путем мага огня, маг")
    eq(XrayParser.countItemOccurrences(maga, norm, handles), 2)
    -- a case form is not a longer name
    eq(XrayParser.handleContainsWord("михаила", "михаил"), false)
end)

T:test("a tapped form opens its entry; a name of its own wins over a form", function()
    local data = { type = "fiction", characters = {
        { name = "александр", description = "a" }, { name = "александра", description = "b" },
        { name = "михаил", description = "c" } } }
    local function names(q)
        local out = {}
        for _i, r in ipairs(XrayParser.searchAll(data, q, { exact = true })) do out[#out + 1] = r.item.name end
        return table.concat(out, ",")
    end
    eq(names("михаилом"), "михаил")
    eq(names("александром"), "александр")
    eq(names("александра"), "александра")
    eq(names("миха"), "")
    local set = {}
    XrayParser.foldExactHandles(data, set)
    eq(XrayParser.matchExactHandle(set, "михаилу"), true)
    eq(XrayParser.matchExactHandle(set, "миха"), false)
end)

T:test("a link joins the forms of a term, never two people", function()
    local function same(a, b, cat) return XrayParser.linkKey(a, cat) == XrayParser.linkKey(b, cat) end
    eq(same("путь мага огня", "пути мага огня", "lexicon"), true)
    eq(same("эпического посоха", "эпический посох", "lexicon"), true)
    eq(same("дар мага", "дар магов", "lexicon"), false)
    eq(same("маг огня", "магия огня", "lexicon"), false)
    eq(same("александр орлов", "александра орлова", "characters"), false)
    eq(same("маг", "мага", "lexicon"), false)
end)

local function carry(source, target)
    XrayMerge.populateDormant(target, nil, source, "Том 1", "/1.epub", "Том 2", "/2.epub", nil, true)
    return target
end

T:test("a carried term keeps its definition", function()
    local out = carry({ type = "fiction", lexicon = { { term = "мороз", definition = "замораживает" } } },
        { type = "fiction", lexicon = {} })
    eq(#out.__dormant, 1)
    eq(out.__dormant[1].description, "замораживает")
end)

T:test("a term the next book writes in another form is the same term", function()
    local out = carry({ type = "fiction", lexicon = { { term = "путь мага огня", definition = "старое" } } },
        { type = "fiction", lexicon = { { term = "пути мага огня", definition = "новое" } } })
    eq(out.__dormant and #out.__dormant or 0, 0, "carried")
    eq(out.lexicon[1].background[1].text, "старое")
    eq(out.lexicon[1].definition, "новое")
end)

T:test("two terms of one book are never folded for a word form", function()
    local data = { __dormant = {
        { name = "кольцо силы", category = "lexicon", source = "Том 1", description = "a" },
        { name = "кольца силы", category = "lexicon", source = "Том 1", description = "b" } } }
    eq(XrayParser.foldLedger(data), 0)
    data.__dormant[2].source = "Том 2"
    eq(XrayParser.foldLedger(data), 1)
    eq(#data.__dormant, 1)
    -- nor through a third book's row, whichever stands first
    local function row(name, source, text)
        return { name = name, category = "lexicon", source = source, description = text }
    end
    data = { __dormant = { row("кольца силы", "Том 2", "c"), row("кольцо силы", "Том 1", "a"),
        row("кольцу силы", "Том 1", "b") } }
    eq(XrayParser.foldLedger(data), 1)
    eq(#data.__dormant, 2)
    eq(data.__dormant[2].description, "b")
end)

T:test("two terms of one book never wake into one entry: neither text is lost", function()
    local function row(name, text)
        return { name = name, category = "lexicon", source = "Том 1", description = text }
    end
    local data = { type = "fiction", lexicon = { { term = "кольцо силы", definition = "new" } },
        __dormant = { row("кольцо силы", "a"), row("кольца силы", "b") } }
    XrayParser.wakeDormant(data)
    eq(data.lexicon[1].background[1].text, "a")
    eq(#data.__dormant, 1)
    eq(data.__dormant[1].description, "b")
    -- alone, the other form wakes
    data = { type = "fiction", lexicon = { { term = "кольцо силы", definition = "new" } },
        __dormant = { row("кольца силы", "b") } }
    XrayParser.wakeDormant(data)
    eq(data.lexicon[1].background[1].text, "b")
end)

T:test("KOReader's search gets every case, the book's hyphen and ё", function()
    local function has(pattern, part)
        if not pattern:find(part, 1, true) then error(part .. " is not in " .. pattern, 2) end
    end
    eq(XrayParser.buildSearchRegex("Gandalf"), nil)
    local any = XrayParser.buildSearchRegex("Кольцо-хранилище")
    has(any, "кольц(?:а|у|ом")
    has(any, ")[-\\u2010\\u2011](") -- a typeset hyphen, as the plain search has it
    local cased = XrayParser.caseSearchRegex("Ёлкин", 1)
    has(cased, "[ЕЁ][\\u043B\\u041B]") -- the capital it requires, either letter
    has(cased, "(?:а|у|ом|")
    has(cased, "|А|У|ОМ|") -- a heading in capitals
end)

T:test("a term that differs in its capitals alone is the same term", function()
    local out = carry({ type = "fiction", lexicon = { { term = "Путь Мага Огня", definition = "старое" } } },
        { type = "fiction", lexicon = { { term = "Путь мага огня", definition = "новое" } } })
    eq(out.__dormant and #out.__dormant or 0, 0, "carried")
    eq(out.lexicon[1].background[1].text, "старое")
end)

T:test("an entry's page finds the names in its text in any case", function()
    local data = { type = "fiction", characters = {
        { name = "Иван", description = "Он нашел Михаила." },
        { name = "Михаил Орлов", description = "x" },
        { name = "Александр", description = "x" },
        { name = "Александра", description = "x" } },
        lexicon = { { term = "Путь мага", definition = "x" } } }
    local function named(line)
        local find, out = XrayParser.nameFinder(data, line, { own = data.characters[1] }), {}
        for _i, row in ipairs(find and find(line) or {}) do
            out[#out + 1] = row.name .. ">" .. (row.item.name or row.item.term)
        end
        return table.concat(out, " | ")
    end
    eq(named("Потом он сошел с пути мага."), "пути мага>Путь мага")
    eq(named("Он говорил с Михаилом Орловым."), "Михаилом Орловым>Михаил Орлов")
    eq(named("Он пошел за Михаилом."), "Михаилом>Михаил Орлов", "a first name alone")
    eq(named("С ним была Александра."), "Александра>Александра", "her name, not a case of his")
    eq(named("Он ждал с Александром."), "Александром>Александр")
end)

T:test("the marks know a name that stands in a longer one in another case", function()
    local ents = XrayParser.buildMarkEntities({ type = "fiction", lexicon = {
        { term = "маг", definition = "x" }, { term = "путь мага огня", definition = "x" },
        { term = "магия", definition = "x" }, { term = "vip-маг", definition = "x" },
        { term = "орден vip-мага", definition = "x" } } })
    for _i, e in ipairs(ents) do e.longer, e.handles = nil, nil end
    require("koassistant.xray.xray_marks")._containment(ents, XrayParser)
    eq(table.concat(ents[1].longer or {}, ","), "2,4,5", "маг")
    eq(ents[3].longer, nil, "магия")
    eq(table.concat(ents[4].longer or {}, ","), "5", "vip-маг")
end)

print(string.format("\n  %d passed, %d failed", T.passed, T.failed))
return T.failed == 0
