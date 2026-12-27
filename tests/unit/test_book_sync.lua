--[[
Unit tests: koassistant/storage/book_sync.lua (sync between devices, B506): what
becomes of a saved result, an X-Ray, a corrected name that two devices changed
before they synced. Nothing a reader made or paid for goes. (The chats' rule:
test_sync_join.lua. The stores on disk and the whole way: tests/scenarios/s75.)

Run: lua tests/run_tests.lua --unit
]]

do
    local script_path = debug.getinfo(1, "S").source:match("@?(.*)")
    local tests_dir = (script_path:match("(.+)/[^/]+$") or "."):match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({ plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua",
        package.path }, ";")
end
require("mock_koreader")

-- A stand-in that tells one text from another, put back at the end
local saved_sha2 = package.loaded["ffi/sha2"]
package.loaded["ffi/sha2"] = { md5 = function(s)
    local a, b = 7, 11
    for i = 1, #s do
        a = (a * 31 + s:byte(i)) % 4294967291
        b = (b * 131 + s:byte(i)) % 4294967279
    end
    return string.format("%08x%08x%016x", a, b, #s)
end }
local LOADED = { "docsettings", "luasettings", "util", "koassistant.storage.sync_join", "koassistant.storage.book_sync",
    "koassistant.artifacts.action_cache", "koassistant.storage.doc_settings" }
local saved = {}
for _idx, name in ipairs(LOADED) do saved[name], package.loaded[name] = package.loaded[name], nil end
package.loaded["docsettings"], package.loaded["luasettings"], package.loaded["util"] = {}, {}, {}
package.loaded["koassistant.storage.doc_settings"] = {
    resolve = function() return { readSetting = function() return { title = "The Ferry" } end } end,
    effectiveProps = function(props) return props end,
}
local ActionCache = require("koassistant.artifacts.action_cache")
local BookSync = require("koassistant.storage.book_sync")
local results, ahead = BookSync._parts.results, BookSync._parts.ahead

local TestRunner = require("test_runner"):new()
print("")
print("  [sync between devices: what both devices changed]")

local CTX = { path = "/books/ferry.epub", left = {} }
local function only(t)
    local id, record = next(t or {})
    TestRunner:assertEqual(next(t or {}, id), nil, "one record beside")
    return id, record
end

TestRunner:test("a result made twice: the one that reaches further stays, the other becomes a pinned answer", function()
    local mine = { result = "Until the landing.", progress_decimal = 0.4, timestamp = 900 }
    local theirs = { result = "Until the ferry.", progress_decimal = 0.2, timestamp = 950, model = "m", used_book_text = true,
        used_highlights = true }
    for _i, order in ipairs({ { mine, theirs }, { theirs, mine } }) do
        local stays, beside = results.settle(CTX, "r:recap", order[1], order[2])
        TestRunner:assertEqual(stays, mine)
        local id, pin = only(beside)
        TestRunner:assertEqual(id:sub(1, 2), "p:")
        TestRunner:assertEqual(pin.result, "Until the ferry.")
        TestRunner:assertEqual(pin.name, ActionCache.ARTIFACT_NAMES.recap .. " (other version)")
        -- what it was made of goes with it: a later question to an AI asks by it
        TestRunner:assertTrue(pin.used_book_text and pin.used_highlights, "its stamps")
    end
    -- equal reach: the newer one
    theirs.progress_decimal = 0.4
    TestRunner:assertEqual((results.settle(CTX, "r:recap", mine, theirs)), theirs)
end)

TestRunner:test("a section made twice: two sections. A quiz and an AI Wiki entry: the newer one alone", function()
    local a = { result = "A", full_document = true, timestamp = 2, scope_label = "Chapter 1" }
    local b = { result = "B", full_document = true, timestamp = 1, scope_label = "Chapter 1" }
    local key = "r:" .. ActionCache.SECTION_PREFIXES.summary .. "Chapter 1"
    local stays, beside = results.settle(CTX, key, a, b)
    local id, second = only(beside)
    TestRunner:assertEqual(stays, a)
    TestRunner:assertEqual(id:sub(1, #key + 1), key .. "-")
    TestRunner:assertEqual(second.scope_label, "Chapter 1 (other version)")
    TestRunner:assertEqual(b.scope_label, "Chapter 1", "the record itself is untouched")
    for _i, other in ipairs({ "r:quiz", "r:" .. ActionCache.WIKI_PREFIX .. "characters:Ada" }) do
        stays, beside = results.settle(CTX, other, b, a)
        TestRunner:assertEqual(stays, a)
        TestRunner:assertEqual(beside, nil)
    end
end)

TestRunner:test("an X-Ray that replaces this device's own keeps that one among the earlier versions", function()
    local mine = { result = "{}", progress_decimal = 0.3, timestamp = 5 }
    local theirs = { result = "{}", progress_decimal = 0.6, timestamp = 4 }
    local ctx = { path = CTX.path, left = {} }
    TestRunner:assertEqual(results.settle(ctx, "x:xray", mine, theirs), theirs)
    TestRunner:assertEqual(ctx.replaces_own, true)
    ctx = { path = CTX.path, left = {} }
    TestRunner:assertEqual(results.settle(ctx, "x:xray", theirs, mine), theirs)
    TestRunner:assertEqual(ctx.replaces_own, nil)
end)

TestRunner:test("an X-Ray is the same X-Ray whatever the books of a group gave it, and whenever it was written", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local json = require("json")
    local function xray(text, carried, time)
        return { progress_decimal = 0.5, timestamp = time, result = json.encode({ type = "fiction",
            characters = { { name = "Ada", description = text } }, [XrayParser.DORMANT_KEY] = carried }) }
    end
    local a = results.print("x:xray", xray("The ferryman's sister.", nil, 1))
    TestRunner:assertEqual(results.print("x:xray", xray("The ferryman's sister.", { { name = "Bo" } }, 2)), a)
    TestRunner:assertTrue(results.print("x:xray", xray("The keeper of the lamp.", nil, 1)) ~= a, "an entry's text")
    local further = xray("The ferryman's sister.", nil, 1)
    further.progress_decimal = 0.7
    TestRunner:assertTrue(results.print("x:xray", further) ~= a, "how far it reaches")
end)

TestRunner:test("which version built ahead shows is each device's own matter", function()
    local ladder = { { result = "{\"v\":1}", progress_decimal = 0.2, timestamp = 1 },
        { result = "{\"v\":2}", progress_decimal = 0.4, timestamp = 2 } }
    local saved_ladder = ActionCache.getXrayLadder
    ActionCache.getXrayLadder = function() return ladder end
    TestRunner:assertTrue(results.same(CTX, "x:xray", ladder[1], ladder[2]), "both have them all")
    TestRunner:assertEqual(results.same(CTX, "x:xray", ladder[1], { result = "{\"v\":3}", progress_decimal = 0.5, timestamp = 3 }), false)
    TestRunner:assertEqual(results.same(CTX, "x:xray", ladder[1], { result = "{\"v\":9}", progress_decimal = 0.4, timestamp = 9 }), false,
        "one that was corrected since is news")
    TestRunner:assertEqual(results.same(CTX, "r:recap", ladder[1], ladder[2]), false)
    ActionCache.getXrayLadder = saved_ladder
end)

TestRunner:test("two lists of versions built ahead: the one that goes further", function()
    local short = { rungs = { { progress_decimal = 0.2 } } }
    local long = { rungs = { { progress_decimal = 0.2 }, { progress_decimal = 0.6 } } }
    TestRunner:assertEqual(ahead.settle(CTX, "ladder", short, long), long)
    TestRunner:assertEqual(ahead.settle(CTX, "ladder", long, short), long)
end)

TestRunner:test("a name corrected in two places: both corrections, this device's word where one can count", function()
    local both = results.settle(CTX, "n:Ada", { add = { "Miss A" }, capitals = true }, { add = { "Adie", "Miss A" }, capitals = false, ignore = { "Ad" } })
    TestRunner:assertEqual(table.concat(both.add, ","), "Miss A,Adie")
    TestRunner:assertEqual(both.capitals, true)
    TestRunner:assertEqual(both.ignore[1], "Ad")
end)

TestRunner:test("a kind of record this version does not know is left alone", function()
    local store = BookSync.store(BookSync.GENERAL, "results", { parts = {} }, {})
    TestRunner:assertEqual(store.how.leave("p:pin_1"), false)
    TestRunner:assertEqual(store.how.leave("z:from-a-newer-version"), true)
    TestRunner:assertEqual(BookSync.thing("results", "n:Ada"), nil, "and what goes along unnamed is not counted")
end)

for _idx, name in ipairs(LOADED) do package.loaded[name] = saved[name] end
package.loaded["ffi/sha2"] = saved_sha2

TestRunner:summary()
return TestRunner.failed == 0
