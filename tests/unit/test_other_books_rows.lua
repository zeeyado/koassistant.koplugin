-- The rows other books of a group add to a list of X-Ray search results
-- (Dialogs.collectPredGroups: the browser's results page, the lookup's list
-- of earlier books). B910: an entry is listed once. A book's carried copy of
-- an entry is left out when the book it was carried from is in the same walk
-- and lists the entry itself; every other row stays.
--
-- Run: lua tests/unit/test_other_books_rows.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        plugin_dir .. "/koassistant/api/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end
setupPaths()
require("mock_koreader")
local Dialogs = require("koassistant.ui.dialogs")
local XrayParser = require("koassistant.xray.xray_parser")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Other books' rows in X-Ray search results (B910)")
print(string.rep("=", 50))

local ONE, TWO = "/b/vol1.epub", "/b/vol2.epub"

-- The first book: the entry itself, and one more person
local function first()
    return XrayParser.parse([[{ "type": "fiction",
        "characters": [
            {"name": "Tove Anker", "aliases": ["the Netmender"], "role": "Netmender",
             "description": "Mends the nets of the harbor."},
            {"name": "Abel Dross", "role": "Rival", "description": "Wants the harbor for himself."}
        ],
        "lexicon": [{"term": "Tove", "definition": "A kind of knot."}],
        "current_state": {"summary": "now"}
    }]])
end

-- The second book: its own people, and carried copies from the first
local function second(ledger)
    local data = XrayParser.parse([[{ "type": "fiction",
        "characters": [{"name": "Zora Finch", "role": "Lead", "description": "This book's lead."}],
        "current_state": {"summary": "now"}
    }]])
    data[XrayParser.DORMANT_KEY] = ledger
    return data
end

-- A walk as ActionCache.groupXrays hands it over: the nearest book first
local function walk(ledger, first_data)
    return {
        { file = TWO, title = "The Series", direction = "earlier", data = second(ledger) },
        { file = ONE, title = "The Series", direction = "earlier", data = first_data or first() },
    }
end

local function names(group)
    local out = {}
    for _idx, row in ipairs(group.rows) do
        out[#out + 1] = row.name .. (row.pred_stub and " (carried)" or "")
    end
    return table.concat(out, "|")
end

local COPY = { name = "Tove Anker", aliases = { "the Netmender" }, role = "Netmender",
    category = "characters", source = "The Series", file = ONE }

TestRunner:test("a carried copy is left out when its own book lists the entry", function()
    local groups = Dialogs.collectPredGroups(walk({ COPY }), "Tove", false)
    TestRunner:assertEqual(#groups, 1, "the second book had nothing but the copy: no heading for it")
    TestRunner:assertEqual(groups[1].file, ONE)
    TestRunner:assertEqual(names(groups[1]), "Tove Anker|Tove", "the entry and the term, each once")
end)

TestRunner:test("the second book keeps its own hits beside a dropped copy", function()
    local preds = walk({ COPY })
    table.insert(preds[1].data.characters, { name = "Tove Finch", role = "Cousin", description = "Zora's cousin." })
    local groups = Dialogs.collectPredGroups(preds, "Tove", false)
    TestRunner:assertEqual(#groups, 2)
    TestRunner:assertEqual(names(groups[1]), "Tove Finch", "its own entry stays, the copy is gone")
    TestRunner:assertEqual(names(groups[2]), "Tove Anker|Tove")
end)

TestRunner:test("a copy found by a name its own book's entry is not found by stays", function()
    -- the reader gave the carried row another name in the second book: the
    -- first book's entry is not among the results, so the copy is the one row
    local copy = { name = "Tove Anker", aliases = { "Old Saltfinger" }, category = "characters",
        source = "The Series", file = ONE }
    local groups = Dialogs.collectPredGroups(walk({ copy }), "Saltfinger", false)
    TestRunner:assertEqual(#groups, 1)
    TestRunner:assertEqual(names(groups[1]), "Tove Anker (carried)")
end)

TestRunner:test("a copy from a book outside the walk stays, and so does one with no recorded file", function()
    local elsewhere = { name = "Tove Anker", category = "characters", source = "A Companion", file = "/x/companion.epub" }
    local groups = Dialogs.collectPredGroups(walk({ elsewhere }), "Tove", false)
    TestRunner:assertEqual(names(groups[1]), "Tove Anker (carried)", "its book is not listed: the copy is the way in")
    -- a title is never the tie: both books of this series carry one title
    local untied = { name = "Tove Anker", category = "characters", source = "The Series" }
    groups = Dialogs.collectPredGroups(walk({ untied }), "Tove", false)
    TestRunner:assertEqual(names(groups[1]), "Tove Anker (carried)", "no file, no guess")
end)

TestRunner:test("the same name in another family is another entry", function()
    -- the second book carries a TERM of the first book, which that book no
    -- longer lists; the first book's person of exactly that name is listed,
    -- and is not the term
    local data = first()
    data.lexicon = nil
    data.characters[1].name = "Tove"
    local term = { name = "Tove", category = "lexicon", source = "The Series", file = ONE }
    local groups = Dialogs.collectPredGroups(walk({ term }, data), "Tove", false)
    TestRunner:assertEqual(#groups, 2)
    TestRunner:assertEqual(names(groups[1]), "Tove (carried)", "a term is no person: it stays")
    TestRunner:assertEqual(names(groups[2]), "Tove")
    -- the control: carried as a person, it is that person
    local person = { name = "Tove", category = "characters", source = "The Series", file = ONE }
    groups = Dialogs.collectPredGroups(walk({ person }, data), "Tove", false)
    TestRunner:assertEqual(#groups, 1, "the same family: the copy is left out")
    TestRunner:assertEqual(names(groups[1]), "Tove")
end)

TestRunner:test("the exact pass keeps every row: the nearest book that holds the name answers", function()
    local groups = Dialogs.collectPredGroups(walk({ COPY }), "Tove Anker", true)
    TestRunner:assertEqual(#groups, 2)
    TestRunner:assertEqual(names(groups[1]), "Tove Anker (carried)")
    TestRunner:assertEqual(names(groups[2]), "Tove Anker")
end)

TestRunner:test("one book alone is listed as it is", function()
    local preds = { walk({ COPY })[1] }
    local groups = Dialogs.collectPredGroups(preds, "Tove", false)
    TestRunner:assertEqual(#groups, 1)
    TestRunner:assertEqual(names(groups[1]), "Tove Anker (carried)")
end)

return TestRunner:summary()
