-- What the reader said about an entry holds when an update gives the entry
-- another main name (B579): the names they added, the ones they set to not
-- matched or to capitals only, the title they typed, the AI Wiki, the
-- hand-added mark. All of it is kept under the main name the entry had then,
-- and an update that names the entry anew leaves the old name among its
-- aliases. Whose a kept name is: XrayParser.ownersOf, the one rule.
--
-- Run: lua tests/unit/test_names_follow_rename.lua  (or lua tests/run_tests.lua --unit)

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
end
setupPaths()

-- The cache keeps its files in a real scratch folder, one per run. What this
-- file puts in place it takes out again (the suite runs every file in one
-- process).
local TMP_ROOT = "/tmp/koassistant_names_follow_" .. tostring(os.time()) .. "_" .. tostring(math.random(100000))
os.execute(string.format("mkdir -p %q", TMP_ROOT .. "/book.sdr"))
local RELOAD = { "koassistant.artifacts.action_cache", "koassistant.xray.xray_dedup", "koassistant.xray.xray_merge",
    "koassistant.xray.artifact_writeback", "koassistant.images.image_generator", "docsettings", "util", "luasettings",
    "mime" }
local saved_modules = {}
for _idx, name in ipairs(RELOAD) do
    saved_modules[name] = package.loaded[name]
    package.loaded[name] = nil
end
require("mock_koreader")
package.loaded["docsettings"] = {
    getSidecarDir = function() return TMP_ROOT .. "/book.sdr" end,
    isHashLocationEnabled = function() return false end,
}
-- (in the suite another file has loaded the shared stand-ins already, and that
-- require puts nothing back)
package.loaded["util"] = { makePath = function(dir) os.execute(string.format("mkdir -p %q", dir)) end }
package.loaded["luasettings"] = {
    open = function() return { readSetting = function() end, close = function() end } end,
}
-- (luasocket's, which the image generator calls only at a response)
package.loaded["mime"] = { b64 = function(s) return s end, unb64 = function(s) return s end }
local had_settings = _G.G_reader_settings
_G.G_reader_settings = {
    readSetting = function(_self, _key, default) return default end,
    saveSetting = function() end,
    flush = function() end,
}

local XrayParser = require("koassistant.xray.xray_parser")
local ActionCache = require("koassistant.artifacts.action_cache")
local WriteBack = require("koassistant.xray.artifact_writeback")
local XrayDedup = require("koassistant.xray.xray_dedup")
local TestRunner = require("test_runner"):new()
local DOC = "/mock/orchard.epub"

print("")
print(string.rep("=", 50))
print("  Unit Tests: the reader's names after an update's rename")
print(string.rep("=", 50))

local function characters(list, more)
    local data = { type = "fiction", characters = list }
    for k, v in pairs(more or {}) do data[k] = v end
    return data
end
local function entry(data, name)
    for _idx, e in ipairs(data.characters or {}) do
        if e.name == name then return e end
    end
end
local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end
-- What a page's words are looked for by: the forms of an entry in the view
local function forms(data, name)
    local set = XrayParser.matchTermSet(entry(data, name))
    return set and table.concat(set.all, "|") or ""
end
-- The X-Ray an update leaves that calls an entry by another name: its merge,
-- as the reading-along update runs it
local function updated(old, new_entry, records)
    local all = records or {}
    return XrayParser.merge(old, { characters = { new_entry } },
        { alias_needs_bridge = true, reader_names = ActionCache.readerNamesFrom(all) })
end
local function orchard()
    return characters({
        { name = "The Grey Grafter", aliases = { "the tall man" }, description = "A man seen at the orchard wall." },
        { name = "Jory", aliases = { "the ferry boy" }, description = "The ferry boy.",
            connections = { "The Grey Grafter (his uncle)" } },
    })
end
local GIL = { name = "Gil Rook", aliases = { "The Grey Grafter" }, description = "The grafter, named at last." }

print("")
print("  [the view]")

TestRunner:test("the names added, not matched and set to capitals hold when an update names the entry anew", function()
    local records = { ["The Grey Grafter"] = { add = { "Rook's man" }, ignore = { "the tall man" },
        case = { ["the grey grafter"] = "capitals" } } }
    local data = updated(orchard(), copy(GIL), records)
    TestRunner:assertTrue(entry(data, "Gil Rook") ~= nil and entry(data, "The Grey Grafter") == nil, "the update renamed him")
    XrayParser.mergeUserAliases(data, records)
    local gil = entry(data, "Gil Rook")
    TestRunner:assertEqual(table.concat(gil.aliases, "|"), "The Grey Grafter|Rook's man",
        "the added name is there, the one not matched is not")
    TestRunner:assertEqual(XrayParser.matchTermSet(gil).caps and XrayParser.matchTermSet(gil).caps["the grey grafter"], 6,
        "and his old name still asks for its capitals")
end)

TestRunner:test("an old main name that was not matched stays so; the new one is matched", function()
    local records = { ["The Grey Grafter"] = { add = {}, ignore = { "The Grey Grafter" } } }
    local data = updated(orchard(), copy(GIL), records)
    XrayParser.mergeUserAliases(data, records)
    TestRunner:assertEqual(forms(data, "Gil Rook"), "the tall man|gil rook|tall man", "every form but the old name's")
    TestRunner:assertEqual(#XrayParser.searchAll(data, "The Grey Grafter", { exact = true }), 0, "no hit on the old name")
end)

TestRunner:test("a main name that only gains a bracketed part is the same word: the choice about it holds", function()
    -- a rebuild calls "Lady" by a longer name, once without the short one
    -- among the aliases and once with it
    for _idx, aliases in ipairs({ {}, { "Lady" } }) do
        local lady = { name = "Lady (direwolf)", aliases = aliases, description = "A direwolf." }
        local caps = characters({ copy(lady) })
        XrayParser.mergeUserAliases(caps, { ["Lady"] = { case = { ["lady"] = "capitals" } } })
        TestRunner:assertEqual((XrayParser.matchTermSet(caps.characters[1]).caps or {})["lady"], 1,
            "capitals only, " .. #aliases .. " alias(es)")
        local off = characters({ copy(lady) })
        XrayParser.mergeUserAliases(off, { ["Lady"] = { ignore = { "Lady" } } })
        TestRunner:assertEqual(forms(off, "Lady (direwolf)"), "", "not matched, " .. #aliases .. " alias(es)")
        -- Any case keeps the book's automatic capitals off the name
        local any = characters({ copy(lady) })
        XrayParser.mergeUserAliases(any, { ["Lady"] = { case = { ["lady"] = "any" } },
            [XrayParser.AUTO_CAPS_KEY] = { ["lady"] = true, ["lady (direwolf)"] = true } })
        TestRunner:assertEqual(XrayParser.matchTermSet(any.characters[1]).caps, nil, "any case, " .. #aliases .. " alias(es)")
    end
end)

TestRunner:test("a kept name is the entry's whose main name it is, else the only one's that lists it", function()
    local records = { ["The Grey Grafter"] = { add = { "Rook's man" } } }
    local function holders(data)
        XrayParser.mergeUserAliases(data, records)
        local out = {}
        for _idx, e in ipairs(data.characters) do
            for _j, a in ipairs(e.aliases or {}) do if a == "Rook's man" then out[#out + 1] = e.name end end
        end
        return table.concat(out, "|")
    end
    TestRunner:assertEqual(holders(characters({ copy(GIL), { name = "The Grey Grafter" } })), "The Grey Grafter",
        "somebody is called that: his alone")
    TestRunner:assertEqual(holders(characters({ copy(GIL), { name = "Jory", aliases = { "The Grey Grafter" } } })), "",
        "two list it: not known, so nobody's")
    TestRunner:assertEqual(holders(characters({ { name = "The Grey Grafter" }, { name = "The Grey Grafter" } })),
        "The Grey Grafter|The Grey Grafter", "two of one name: both, as ever")
    TestRunner:assertEqual(holders(characters({ { name = "Jory" } }, { __dormant = { { name = "Abel", category = "characters",
        aliases = { "The Grey Grafter" } } } })), "", "a carried row holds nothing")
end)

TestRunner:test("a record made under the new name and the one under the old hold together", function()
    local records = {
        ["The Grey Grafter"] = { add = { "Rook's man" }, ignore = { "the tall man" }, case = { ["gil rook"] = "any" } },
        ["Gil Rook"] = { add = { "Gilly", "Rook's man" }, case = { ["gil rook"] = "capitals" } },
    }
    local before = copy(records)
    local data = characters({ { name = "Gil Rook", aliases = { "The Grey Grafter", "the tall man" } } })
    XrayParser.mergeUserAliases(data, records)
    TestRunner:assertEqual(table.concat(data.characters[1].aliases, "|"), "The Grey Grafter|Gilly|Rook's man")
    TestRunner:assertEqual(XrayParser.matchTermSet(data.characters[1]).caps["gil rook"], 2, "the later choice, made under his name now")
    TestRunner:assertEqual(#records["Gil Rook"].add + #records["The Grey Grafter"].add, #before["Gil Rook"].add + 1,
        "the reader's own records are read, never changed")
end)

TestRunner:test("the overlay put on a second time changes nothing (the picker for a new name does that)", function()
    local records = { ["The Grey Grafter"] = { add = { "Rook's man" }, ignore = { "The Grey Grafter" },
        case = { ["gil rook"] = "capitals" } } }
    local data = updated(orchard(), copy(GIL), records)
    XrayParser.mergeUserAliases(data, records)
    local first = table.concat(entry(data, "Gil Rook").aliases, "|") .. "/" .. forms(data, "Gil Rook")
    records["The Grey Grafter"].add[2] = "old Rook"
    XrayParser.mergeUserAliases(data, records)
    TestRunner:assertEqual(first, "the tall man|Rook's man/the tall man|rook's man|gil rook|tall man")
    TestRunner:assertEqual(table.concat(entry(data, "Gil Rook").aliases, "|"), "the tall man|Rook's man|old Rook",
        "the name added since, and the old one still not matched")
    TestRunner:assertEqual(XrayParser.matchTermSet(entry(data, "Gil Rook")).caps["gil rook"], 2)
end)

print("")
print("  [who an entry is: a name not matched still says so]")

TestRunner:test("a connection, another version and another book find the entry by a name that is not matched", function()
    local records = { ["The Grey Grafter"] = { ignore = { "The Grey Grafter" } } }
    local data = updated(orchard(), copy(GIL), records)
    XrayParser.mergeUserAliases(data, records)
    local gil = entry(data, "Gil Rook")
    local link = XrayParser.resolveConnection(data, "The Grey Grafter (his uncle)")
    TestRunner:assertTrue(link ~= nil and link.item == gil, "Jory's connection still leads to him")
    TestRunner:assertTrue(XrayParser.findByIdentity(data, { "The Grey Grafter" }, "characters") == gil,
        "a jump from a book that knows him under the old name")
    local ImageGenerator = require("koassistant.images.image_generator")
    local names = ImageGenerator.entryNames(data, gil, "characters")
    TestRunner:assertTrue(names["the grey grafter"] == true, "the pictures and the look kept under it")
    TestRunner:assertTrue(ImageGenerator.entryNamed(data, "The Grey Grafter") == gil)
end)

TestRunner:test("a connection by a name two entries list leads to the one it is matched for", function()
    local records = { ["Abel"] = { ignore = { "the boy" } } }
    local data = characters({ { name = "Abel", aliases = { "the boy" } }, { name = "Jory", aliases = { "the boy" } } })
    XrayParser.mergeUserAliases(data, records)
    TestRunner:assertEqual(XrayParser.resolveConnection(data, "the boy (carries the lamp)").item.name, "Jory",
        "Abel stands first, but the reader said the name is not his")
end)

print("")
print("  [updates]")

TestRunner:test("a name folded into the entry before the rename still folds after it", function()
    -- the reader merged "the wall man" into the grafter; the model lists him again
    local records = { ["The Grey Grafter"] = { add = { "the wall man" } } }
    local data = updated(orchard(), copy(GIL), records)
    entry(data, "Gil Rook").aliases[3] = "the wall man"
    data = updated(data, { name = "the wall man", description = "Seen again at the orchard wall, in the first snow of that year." },
        records)
    TestRunner:assertEqual(#data.characters, 2, "no second entry for him")
    TestRunner:assertTrue(entry(data, "Gil Rook").description:find("first snow", 1, true) ~= nil)
end)

TestRunner:test("a title the reader typed stays the title when an update names the entry anew", function()
    local records = { ["Uncle Gil"] = { ai_name = "The Grey Grafter", typed = { "Uncle Gil" } } }
    local old = orchard()
    TestRunner:assertTrue(XrayParser.renameItem(old, "characters", "The Grey Grafter", "Uncle Gil"))
    local data = updated(old, { name = "Gil Rook", aliases = { "Uncle Gil" }, description = "Named at last." }, records)
    TestRunner:assertTrue(entry(data, "Gil Rook") ~= nil, "the update's own name for him")
    TestRunner:assertEqual(XrayParser.keepRenames(data, records), 1)
    local gil = entry(data, "Uncle Gil")
    TestRunner:assertTrue(gil ~= nil, "the reader's title again")
    TestRunner:assertEqual(table.concat(gil.aliases, "|"), "Gil Rook|The Grey Grafter|the tall man",
        "the new name beside the others")
    TestRunner:assertEqual(XrayParser.keepRenames(data, records), 0, "once is enough")
    -- somebody else is called what the AI called him then: he is the one who goes by both names
    local other = characters({ { name = "The Grey Grafter", description = "Another grafter." },
        { name = "Gil Rook", aliases = { "Uncle Gil", "The Grey Grafter" } } })
    TestRunner:assertEqual(XrayParser.keepRenames(other, records), 1)
    TestRunner:assertTrue(entry(other, "The Grey Grafter").description == "Another grafter." and entry(other, "Uncle Gil") ~= nil
        and entry(other, "Gil Rook") == nil, "the other one keeps his name")
    -- two that list it, or a title the reader gave the entry since: left alone
    local two = characters({ { name = "Gil Rook", aliases = { "Uncle Gil" } }, { name = "Abel", aliases = { "Uncle Gil" } } })
    TestRunner:assertEqual(XrayParser.keepRenames(two, records), 0, "two list it: not known")
    local since = characters({ { name = "Rook the Elder", aliases = { "Gil Rook", "Uncle Gil" } } })
    TestRunner:assertEqual(XrayParser.keepRenames(since, { ["Uncle Gil"] = records["Uncle Gil"],
        ["Rook the Elder"] = { ai_name = "Gil Rook", typed = { "Rook the Elder" } } }), 0, "the reader's later title")
end)

print("")
print("  [the reader's file]")

local function onDisk(records)
    ActionCache.setUserAliases(DOC, copy(records))
    return function() return ActionCache.getUserAliases(DOC) end
end

TestRunner:test("Add as alias of an entry the update renamed: into the record the entry has", function()
    local read = onDisk({ ["The Grey Grafter"] = { add = { "Rook's man" }, ignore = { "the tall man" } } })
    local data = updated(orchard(), copy(GIL), read())
    XrayParser.mergeUserAliases(data, read())
    TestRunner:assertTrue(ActionCache.addUserAlias(DOC, "Gil Rook", "the tall man", entry(data, "Gil Rook")))
    local all = read()
    TestRunner:assertEqual(all["Gil Rook"], nil, "one record, as before")
    TestRunner:assertEqual(table.concat(all["The Grey Grafter"].add, "|"), "Rook's man|the tall man")
    TestRunner:assertEqual(#(all["The Grey Grafter"].ignore or {}), 0, "adding a name outranks an old Not matched")
end)

TestRunner:test("two entries merged after the update's rename: what is set on either is kept", function()
    -- (the review's own commit, with its records handed over: test_flow_xray_entry.lua)
    local records = {
        ["The Grey Grafter"] = { add = { "Rook's man" }, ignore = { "the tall man" } },
        ["the wall man"] = { add = { "the snow man" }, ignore = { "the stranger" } },
    }
    local data = characters({
        { name = "Gil Rook", aliases = { "The Grey Grafter", "the tall man" }, description = "The grafter." },
        { name = "Abel Winter", aliases = { "the wall man", "the tall man", "the stranger" }, description = "Seen at the wall." },
    })
    local owners = XrayParser.ownersOf(data, records)
    local changed, dropped, kept = XrayDedup.applyMergeToData(data, "characters", "Gil Rook", "Abel Winter")
    TestRunner:assertTrue(changed and kept == data.characters[1], "merged, and the entry that stays is told")
    XrayDedup.absorbAliases(records, "Gil Rook", "Abel Winter", dropped, owners[kept], owners[dropped])
    TestRunner:assertTrue(records["The Grey Grafter"] ~= nil and records["Gil Rook"] == nil and records["the wall man"] == nil,
        "one record, where the kept entry had its own")
    XrayParser.mergeUserAliases(data, records)
    TestRunner:assertEqual(#data.characters, 1)
    local names = "|" .. table.concat(data.characters[1].aliases, "|") .. "|"
    for _idx, there in ipairs({ "Rook's man", "the snow man", "Abel Winter", "the wall man" }) do
        TestRunner:assertTrue(names:find("|" .. there .. "|", 1, true) ~= nil, there .. " is one of his names: " .. names)
    end
    for _idx, off in ipairs({ "the tall man", "the stranger" }) do
        TestRunner:assertTrue(names:find("|" .. off .. "|", 1, true) == nil, off .. " stays not matched: " .. names)
    end
end)

TestRunner:test("an AI Wiki made under the old name is the entry's still", function()
    local data = updated(orchard(), copy(GIL))
    data.characters[3] = { name = "Abel", aliases = { "the ferry boy" } }
    ActionCache.setWikiEntry(DOC, "characters", "The Grey Grafter", "Grafting is an old craft.", { model = "m" })
    ActionCache.setWikiEntry(DOC, "characters", "the ferry boy", "Ferries.", { model = "m" })
    local wiki, kept_as = ActionCache.getWikiEntry(DOC, "characters", "Gil Rook", data, entry(data, "Gil Rook"))
    TestRunner:assertEqual(wiki and wiki.result, "Grafting is an old craft.")
    TestRunner:assertEqual(kept_as, "The Grey Grafter", "and the name it is kept under")
    TestRunner:assertEqual(ActionCache.getWikiEntry(DOC, "characters", "Jory", data, entry(data, "Jory")), nil,
        "a name two entries list is nobody's")
    ActionCache.setWikiEntry(DOC, "characters", "Gil Rook", "Newer.", { model = "m" })
    TestRunner:assertEqual(ActionCache.getWikiEntry(DOC, "characters", "Gil Rook", data, entry(data, "Gil Rook")).result, "Newer.",
        "one under its own name comes first")
    for _idx, n in ipairs({ "The Grey Grafter", "the ferry boy", "Gil Rook" }) do ActionCache.clearWikiEntry(DOC, "characters", n) end
end)

print("")
print("  [checkpoints built ahead]")

TestRunner:test("the reader's rename reaches a checkpoint in which the update had already named the entry anew", function()
    local ahead = updated(orchard(), copy(GIL))
    local rungs = { { result = XrayParser.serialize(ahead), progress_decimal = 0.5, timestamp = 1 } }
    TestRunner:assertEqual(WriteBack.applyToRungs(rungs, WriteBack.renameEdit("characters", "The Grey Grafter", "Uncle Gil")), 1)
    local data = XrayParser.parse(rungs[1].result)
    TestRunner:assertTrue(entry(data, "Uncle Gil") ~= nil and entry(data, "Gil Rook") == nil, "his title there too")
    -- a link and a deleted name find him as well
    TestRunner:assertEqual(WriteBack.applyToRungs(rungs, WriteBack.aliasEdit("characters", "The Grey Grafter", { "Rook of Vol 1" })), 1)
    TestRunner:assertEqual(WriteBack.applyToRungs(rungs, WriteBack.dropAliasesEdit("characters", "The Grey Grafter", { "the tall man" })), 1)
    data = XrayParser.parse(rungs[1].result)
    TestRunner:assertEqual(table.concat(entry(data, "Uncle Gil").aliases, "|"), "Gil Rook|The Grey Grafter|Rook of Vol 1")
    -- somebody who only shares a name with another is not taken for him
    local shared = characters({ { name = "Gil Rook", aliases = { "the boy" } }, { name = "Jory", aliases = { "the boy" } } })
    rungs = { { result = XrayParser.serialize(shared), progress_decimal = 0.5, timestamp = 1 } }
    TestRunner:assertEqual(WriteBack.applyToRungs(rungs, WriteBack.renameEdit("characters", "the boy", "Tam")), 0)
end)

TestRunner:test("a merge of two entries reaches a checkpoint in which an update had already named one anew", function()
    local rungs = { { progress_decimal = 0.5, timestamp = 1, result = XrayParser.serialize(characters({
        { name = "Gilbert Rook", aliases = { "Gil Rook" }, description = "The grafter." },
        { name = "Abel Winter", description = "Seen at the wall." },
        { name = "Jory", description = "The ferry boy." },
    })) } }
    TestRunner:assertEqual(XrayDedup.applyMergeToRungs(rungs, "characters", "Gil Rook", "Abel Winter"), 1)
    local data = XrayParser.parse(rungs[1].result)
    TestRunner:assertEqual(#data.characters, 2)
    TestRunner:assertEqual(table.concat(entry(data, "Gilbert Rook").aliases, "|"), "Gil Rook|Abel Winter")
    -- a checkpoint in which the model had made one entry of the two: nothing to merge
    rungs = { { progress_decimal = 0.5, timestamp = 1, result = XrayParser.serialize(characters({
        { name = "Gilbert Rook", aliases = { "Gil Rook", "Abel Winter" }, description = "The grafter." } })) } }
    local was = rungs[1].result
    TestRunner:assertEqual(XrayDedup.applyMergeToRungs(rungs, "characters", "Gil Rook", "Abel Winter"), 0)
    TestRunner:assertEqual(rungs[1].result, was)
end)

TestRunner:test("an AI merge into the book's X-Ray holds the title the reader typed", function()
    onDisk({ ["Uncle Gil"] = { ai_name = "The Grey Grafter", typed = { "Uncle Gil" } } })
    local live = orchard()
    XrayParser.renameItem(live, "characters", "The Grey Grafter", "Uncle Gil")
    ActionCache.setXrayCache(DOC, XrayParser.serialize(live), 0.4, { model = "m", used_book_text = true })
    local ok, err = WriteBack.applyXray({
        document_path = DOC,
        base = ActionCache.getXrayCache(DOC),
        answer = XrayParser.serialize({ characters = {
            { name = "Gil Rook", aliases = { "Uncle Gil" }, description = "Named in the part merged in." } } }),
        progress_decimal = 0.4,
    })
    TestRunner:assertTrue(ok, tostring(err))
    local data = XrayParser.parse(ActionCache.getXrayCache(DOC).result)
    local gil = entry(data, "Uncle Gil")
    TestRunner:assertTrue(gil ~= nil and gil.description == "Named in the part merged in.")
    TestRunner:assertEqual(table.concat(gil.aliases, "|"), "Gil Rook|The Grey Grafter|the tall man")
    ActionCache.clearXrayCheckpoints(DOC)
    ActionCache.clearXrayCache(DOC)
    onDisk({})
end)

TestRunner:test("a checkpoint installed over the reader's rename: their title, their names and their choices", function()
    ActionCache.clearXrayLadder(DOC)
    ActionCache.clearXrayCache(DOC)
    local read = onDisk({ ["Uncle Gil"] = { add = { "Rook's man" }, ignore = { "the tall man" },
        ai_name = "The Grey Grafter", typed = { "Uncle Gil" } } })
    local live = orchard()
    XrayParser.renameItem(live, "characters", "The Grey Grafter", "Uncle Gil")
    ActionCache.setXrayCache(DOC, XrayParser.serialize(live), 0.4, { model = "m", used_book_text = true, progress_page = 40 })
    -- built on the reader's own X-Ray by a version that let the new name win
    local ahead = updated(copy(live), { name = "Gil Rook", aliases = { "Uncle Gil" }, description = "Named at last." }, read())
    ActionCache.pushXrayLadderRung(DOC, { result = XrayParser.serialize(ahead), progress_decimal = 0.6, progress_page = 60,
        timestamp = 1700000099, used_book_text = true, model = "m" })
    TestRunner:assertTrue(ActionCache.promoteXrayLadderRung(DOC, ActionCache.getXrayLadder(DOC)[1], 5), "installed")
    local data = XrayParser.parse(ActionCache.getXrayCache(DOC).result)
    XrayParser.mergeUserAliases(data, read())
    local gil = entry(data, "Uncle Gil")
    TestRunner:assertTrue(gil ~= nil, "the title")
    TestRunner:assertEqual(gil.description, "Named at last.", "with the checkpoint's text")
    TestRunner:assertEqual(table.concat(gil.aliases, "|"), "Gil Rook|The Grey Grafter|Rook's man", "the names, and what is not matched")
    ActionCache.clearXrayLadder(DOC)
    ActionCache.clearXrayCheckpoints(DOC)
    ActionCache.clearXrayCache(DOC)
    onDisk({})
end)

print("")
print("  [entries with numbers (B1004): two of one name, and a name given anew]")

-- An X-Ray whose entries have numbers, in their order (1, 2, ...), as one
-- built since then holds them
local XrayEntry = require("koassistant.xray.xray_entry")
local function numbered(list)
    return XrayEntry.begin(characters(copy(list)), 10)
end
-- The entry of a number
local function byId(data, id)
    for _idx, e in ipairs(data.characters or {}) do
        if XrayEntry.idOf(e) == id then return e end
    end
end
local function who(data, id)
    return XrayParser.whoIs(data, "characters", byId(data, id))
end
local function rungOf(data)
    return { { result = XrayParser.serialize(data), progress_decimal = 0.5, timestamp = 1 } }
end
local function read(rungs) return XrayParser.parse(rungs[1].result) end
local TWO = {
    { name = "Gil Rook", aliases = { "the elder" }, description = "The grafter of the high orchard." },
    { name = "Gil Rook", aliases = { "the boy" }, description = "The grafter's son, who rows the ferry." },
    { name = "Jory", description = "The ferry boy." },
}

TestRunner:test("a rename, a link and a deleted name reach the right one in a checkpoint that names him anew", function()
    local live = numbered({ { name = "The Grey Grafter", description = "A man at the wall." }, { name = "Jory" }, { name = "Abel" } })
    -- the checkpoint calls him by his name, and Abel goes by the old one there as well
    local ahead = copy(live)
    ahead.characters[1].name, ahead.characters[1].aliases = "Gil Rook", { "The Grey Grafter", "the tall man" }
    ahead.characters[3].aliases = { "The Grey Grafter" }
    local rungs = rungOf(ahead)
    TestRunner:assertEqual(WriteBack.applyToRungs(rungs, WriteBack.renameEdit("characters", "The Grey Grafter", "Uncle Gil")), 0,
        "by the names alone: two go by it, so nobody")
    TestRunner:assertEqual(WriteBack.applyToRungs(rungs,
        WriteBack.renameEdit("characters", "The Grey Grafter", "Uncle Gil", who(live, 1))), 1, "by his number")
    TestRunner:assertEqual(byId(read(rungs), 1).name, "Uncle Gil")
    TestRunner:assertEqual(byId(read(rungs), 3).name, "Abel", "and nobody else")
    TestRunner:assertEqual(WriteBack.applyToRungs(rungs,
        WriteBack.aliasEdit("characters", "The Grey Grafter", { "Rook of Vol 1" }, who(live, 1))), 1)
    TestRunner:assertEqual(WriteBack.applyToRungs(rungs,
        WriteBack.dropAliasesEdit("characters", "The Grey Grafter", { "the tall man" }, who(live, 1))), 1)
    TestRunner:assertEqual(table.concat(byId(read(rungs), 1).aliases, "|"), "Gil Rook|The Grey Grafter|Rook of Vol 1")
    TestRunner:assertEqual(table.concat(byId(read(rungs), 3).aliases, "|"), "The Grey Grafter")
end)

TestRunner:test("one of two of a name: his number finds him; a checkpoint without it is left alone", function()
    local live = numbered(TWO)
    local son = who(live, 2)
    TestRunner:assertEqual(son.shared, true)
    local rungs = rungOf(live)
    TestRunner:assertEqual(WriteBack.applyToRungs(rungs, WriteBack.renameEdit("characters", "Gil Rook", "Gil the Younger", son)), 1)
    TestRunner:assertEqual(byId(read(rungs), 1).name .. "|" .. byId(read(rungs), 2).name, "Gil Rook|Gil the Younger")
    -- built anew: it counts from the start, so its second is somebody else, and
    -- which of the live two its one Gil Rook is nothing says
    local anew = numbered({ { name = "Abel" }, { name = "Jory" }, { name = "Gil Rook", description = "The grafter." } })
    for _idx, edit in ipairs({
        WriteBack.renameEdit("characters", "Gil Rook", "Gil the Younger", son),
        WriteBack.aliasEdit("characters", "Gil Rook", { "Gilly" }, son),
        WriteBack.dropAliasesEdit("characters", "Gil Rook", { "the boy" }, son),
    }) do
        rungs = rungOf(anew)
        local was = rungs[1].result
        TestRunner:assertEqual(WriteBack.applyToRungs(rungs, edit), 0, "edit " .. _idx)
        TestRunner:assertEqual(rungs[1].result, was)
    end
    -- the only one of his name in the live X-Ray is the one of that name there,
    -- whatever number it has
    rungs = rungOf(anew)
    TestRunner:assertEqual(WriteBack.applyToRungs(rungs, WriteBack.renameEdit("characters", "Jory", "Jory of the ferry", who(live, 3))), 1)
    TestRunner:assertEqual(byId(read(rungs), 2).name, "Jory of the ferry")
end)

TestRunner:test("a merge by hand reaches a checkpoint by the numbers: one of the two named anew there, or of one name", function()
    local live = numbered({ { name = "Gil Rook" }, { name = "Abel Winter" }, { name = "Jory" } })
    local ahead = copy(live)
    ahead.characters[1].name, ahead.characters[1].aliases = "Gilbert Rook", { "Gil Rook" }
    ahead.characters[3].aliases = { "Gil Rook" }
    local rungs = rungOf(ahead)
    TestRunner:assertEqual(XrayDedup.applyMergeToRungs(rungs, "characters", "Gil Rook", "Abel Winter"), 0, "by the names: two go by one")
    TestRunner:assertEqual(XrayDedup.applyMergeToRungs(rungs, "characters", "Gil Rook", "Abel Winter", who(live, 1), who(live, 2)), 1)
    local data = read(rungs)
    TestRunner:assertEqual(#data.characters, 2)
    TestRunner:assertEqual(table.concat(byId(data, 1).aliases, "|"), "Gil Rook|Abel Winter")
    -- the two of one name themselves
    live = numbered(TWO)
    rungs = rungOf(live)
    TestRunner:assertEqual(XrayDedup.applyMergeToRungs(rungs, "characters", "Gil Rook", "Gil Rook", who(live, 1), who(live, 2)), 1)
    data = read(rungs)
    TestRunner:assertTrue(#data.characters == 2 and byId(data, 2) == nil and byId(data, 1).description:find("rows the ferry", 1, true) ~= nil,
        "the son's text is in the father's entry")
    -- and where the numbers say nothing, neither
    rungs = rungOf(numbered({ { name = "Jory" }, { name = "Abel" }, { name = "Mara" }, { name = "Gil Rook" } }))
    TestRunner:assertEqual(XrayDedup.applyMergeToRungs(rungs, "characters", "Gil Rook", "Abel", who(live, 2), nil), 0)
end)

TestRunner:test("what is set for a name two entries bear stays when one of them is merged away", function()
    local function merged(shared)
        local records = {
            ["Gil Rook"] = { add = { "the ferryman" }, ignore = { "the boy" } },
            ["Jory"] = { add = { "Jo" } },
        }
        -- the son is merged into Jory; his father is called Gil Rook as well
        XrayDedup.absorbAliases(records, "Jory", "Gil Rook", { name = "Gil Rook", aliases = { "the boy" } },
            { "Jory" }, { "Gil Rook" }, shared)
        return records
    end
    local alone = merged(nil)
    TestRunner:assertEqual(alone["Gil Rook"], nil, "one of that name: his record goes along")
    TestRunner:assertEqual(table.concat(alone["Jory"].add, "|"), "Jo|Gil Rook|the ferryman")
    local two = merged({ ["Gil Rook"] = true })
    TestRunner:assertTrue(two["Gil Rook"] ~= nil and two["Gil Rook"].add[1] == "the ferryman", "his father's record too: it stays")
    TestRunner:assertEqual(table.concat(two["Jory"].add, "|"), "Jo|Gil Rook|the ferryman", "and Jory has the names all the same")
    -- the other way about: Jory is merged into the son
    local records = { ["Gil Rook"] = { add = { "the ferryman" } }, ["Jory"] = { add = { "Jo" } } }
    XrayDedup.absorbAliases(records, "Gil Rook", "Jory", { name = "Jory", aliases = {} }, { "Gil Rook" }, { "Jory" },
        { ["Gil Rook"] = true })
    TestRunner:assertEqual(table.concat(records["Gil Rook"].add, "|"), "the ferryman", "the father is not called Jory for it")
    TestRunner:assertEqual(records["Jory"], nil)
end)

TestRunner:test("the title given to one of two of a name holds: by the title, by the outgoing X-Ray, else not", function()
    local records = { ["Gil the Younger"] = { ai_name = "Gil Rook", ai_shared = true, typed = { "Gil the Younger" } } }
    local before = numbered(TWO)
    TestRunner:assertTrue(XrayParser.renameItem(before, "characters", "Gil Rook", "Gil the Younger", who(before, 2)))
    -- the X-Ray that comes in lists the title: that one, whatever it is called
    local data = numbered(TWO)
    data.characters[2].name, data.characters[2].aliases = "Gilbert", { "Gil the Younger" }
    TestRunner:assertEqual(XrayParser.keepRenames(data, records), 1)
    TestRunner:assertEqual(byId(data, 1).name .. "|" .. byId(data, 2).name, "Gil Rook|Gil the Younger")
    -- nobody lists it: the one of his number in a version of the same X-Ray
    data = numbered(TWO)
    TestRunner:assertEqual(XrayParser.keepRenames(data, records, before), 1)
    TestRunner:assertEqual(byId(data, 1).name .. "|" .. byId(data, 2).name, "Gil Rook|Gil the Younger")
    -- built anew, the son first: the text that is nearest says it
    data = numbered({ TWO[3], TWO[2], TWO[1] })
    TestRunner:assertEqual(XrayParser.keepRenames(data, records, before), 1)
    TestRunner:assertEqual(byId(data, 2).name .. "|" .. byId(data, 3).name, "Gil the Younger|Gil Rook")
    -- one man of that name only, the father by his text; and no version before it
    data = numbered({ TWO[1], TWO[3] })
    TestRunner:assertEqual(XrayParser.keepRenames(data, records, before), 0, "his father is not renamed")
    TestRunner:assertEqual(byId(data, 1).name, "Gil Rook")
    TestRunner:assertEqual(XrayParser.keepRenames(numbered(TWO), records), 0, "nothing says which")
end)

TestRunner:test("two records of one entry read as one still say that the AI's name was shared", function()
    local records = { ["Gil the Younger"] = { ai_name = "Gil Rook", ai_shared = true, typed = { "Gil the Younger" } },
        ["Gilly"] = { add = { "the ferryman" } } }
    local rec = XrayParser.joinRecords(records, { "Gil the Younger", "Gilly" })
    TestRunner:assertTrue(rec.ai_name == "Gil Rook" and rec.ai_shared == true and rec.add[1] == "the ferryman")
    TestRunner:assertEqual(records["Gil the Younger"].add, nil, "the records themselves are as they were")
end)

TestRunner:test("which entry of another version one is: by number under any name, and not by one of an X-Ray built anew", function()
    local before = numbered(TWO)
    local after = copy(before)
    after.characters[2].name, after.characters[2].aliases = "Gilbert", { "Gil Rook", "the boy" }
    after.characters[1].aliases = { "the elder", "the boy" }
    TestRunner:assertTrue(XrayParser.counterpart(before, after, "characters", byId(before, 2)) == byId(after, 2),
        "the update's new name for the son")
    TestRunner:assertTrue(XrayParser.counterpart(before, after, "characters", byId(before, 1)) == byId(after, 1))
    -- (the other way about: an older version is asked with the newer name)
    TestRunner:assertTrue(XrayParser.counterpart(after, before, "characters", byId(after, 2)) == byId(before, 2))
    -- his number is somebody else's in an X-Ray built anew
    local anew = numbered({ { name = "Abel", description = "The miller." }, { name = "Mara", description = "The miller's daughter." } })
    TestRunner:assertEqual(XrayParser.counterpart(before, anew, "characters", byId(before, 2)), nil)
end)

TestRunner:test("a connection by a name the reader set to not matched still says who it is of two", function()
    local data = numbered({ TWO[1], TWO[2], { name = "Jory", connections = { "the boy (his friend)" } } })
    -- both go by it; the reader does not want the word marked for the son
    data.characters[1].aliases = { "the elder", "the boy" }
    data.characters[2].name = "Gil the Younger"
    XrayParser.mergeUserAliases(data, { ["Gil the Younger"] = { ignore = { "the boy" } } })
    local names, word = XrayEntry.tieNames(byId(data, 2), "the boy (his friend)")
    TestRunner:assertTrue(names == true and word == "his friend", "the name is his all the same")
    TestRunner:assertEqual(XrayEntry.tieNames(byId(data, 2), "the elder (his friend)"), false)
end)

os.execute(string.format("rm -rf %q", TMP_ROOT))
for _idx, name in ipairs(RELOAD) do package.loaded[name] = saved_modules[name] end
_G.G_reader_settings = had_settings

return TestRunner:summary()
