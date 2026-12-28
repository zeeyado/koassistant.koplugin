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

TestRunner:test("two lists of versions built ahead: the longer one, and what the other has before and after it", function()
    local function list(who, ...)
        local rungs = {}
        for i, at in ipairs({ ... }) do rungs[i] = { progress_decimal = at, result = who .. at, timestamp = 1 } end
        return { rungs = rungs }
    end
    -- Both devices come to the same one, whichever is asked
    local function joined(a, b)
        local out = {}
        for i, pair in ipairs({ { a, b }, { b, a } }) do
            local names = {}
            for _idx, rung in ipairs(ahead.settle(CTX, "ladder", pair[1], pair[2]).rungs) do names[#names + 1] = rung.result end
            out[i] = table.concat(names, " ")
        end
        TestRunner:assertEqual(out[1], out[2])
        return out[1]
    end
    TestRunner:assertEqual(joined(list("a", 0.2), list("b", 0.2, 0.6)), "b0.2 b0.6")
    TestRunner:assertEqual(joined(list("a", 0.3, 0.4, 0.5), list("b", 0.2, 0.6)), "b0.2 a0.3 a0.4 a0.5 b0.6")
    TestRunner:assertEqual(joined(list("a", 0.2, 0.4), list("b", 0.3, 0.6)), "a0.2 b0.3 b0.6", "as many: the one that goes further")
    TestRunner:assertEqual(joined(list("a", 0.2, 0.4), list("b", 0.201, 0.404)), "b0.201 b0.404", "one at the same place is no other one")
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

-- ── A backup's books on this device (BookSync.find) ─────────────────────────

local ROOT = os.tmpname()
os.remove(ROOT)
ROOT = ROOT .. "_find"
os.execute("mkdir -p '" .. ROOT .. "/deep'")
local function file(name, text)
    local f = assert(io.open(ROOT .. "/" .. name, "w"))
    f:write(text)
    f:close()
    return ROOT .. "/" .. name
end
local books, codeOf, saved_settings, time = BookSync.books, BookSync.codeOf, _G.G_reader_settings, os.time
local saved_scanner = package.loaded["koassistant.books.library_scanner"]
local known, read, home, walk = {}, {}, ROOT, nil
BookSync.books = function() return known end
BookSync.codeOf = function(path)
    read[#read + 1] = path:match("[^/]+$")
    local f = assert(io.open(path))
    local text = f:read("*a")
    f:close()
    return "code of " .. text
end
_G.G_reader_settings = { readSetting = function(_self, key) return key == "home_dir" and home or nil end }
package.loaded["koassistant.books.library_scanner"] = { scanFolder = function(folder, files, _seen, _exclude, _depth, opts)
    return walk(folder, files, opts)
end }
local function find(wanted)
    read = {}
    return BookSync.find(wanted)
end

TestRunner:test("a backup's books here: the file it was made of, opened here or not, under whatever name", function()
    local same, opened = file("Same place.epub", "aaaa"), file("Opened.epub", "bbbb")
    local copied, other = file("deep/Under another name.epub", "cccccc"), file("Of the same size.epub", "dddddd")
    local longer = file("Longer.epub", "eeeeeeeeee")
    known = { opened }
    walk = function(folder, files)
        TestRunner:assertEqual(folder, ROOT)
        for _idx, path in ipairs({ same, opened, longer, other, copied }) do files[#files + 1] = path end
        return true
    end
    local found = find({
        [same] = { code = "code of aaaa", size = 4 },
        ["/there/Opened.epub"] = { code = "code of bbbb", size = 4 },
        ["/there/Copied.epub"] = { code = "code of cccccc", size = 6 },
        ["/there/A copy of it.epub"] = { code = "code of cccccc", size = 6 },
        ["/there/Not here.epub"] = { code = "code of ffffff", size = 6 },
        ["/there/Not here either.epub"] = { code = "code of ggg", size = 3 },
    })
    TestRunner:assertEqual(found[same], same)
    TestRunner:assertEqual(found["/there/Opened.epub"], opened)
    TestRunner:assertEqual(found["/there/Copied.epub"], copied)
    TestRunner:assertEqual(found["/there/A copy of it.epub"], copied, "two there that are one file")
    TestRunner:assertEqual(found["/there/Not here.epub"], nil)
    TestRunner:assertEqual(found["/there/Not here either.epub"], nil)
    TestRunner:assertEqual(table.concat(read, "|"), "Same place.epub|Opened.epub|Of the same size.epub|Under another name.epub",
        "of all the files only the ones of a wanted size are read")
end)

TestRunner:test("nothing is looked through when every book is known, or when the backup is an older one", function()
    walk = function() error("no walk") end
    local opened = ROOT .. "/Opened.epub"
    known = { opened }
    TestRunner:assertEqual(find({ ["/there/Opened.epub"] = { code = "code of bbbb", size = 4 } })["/there/Opened.epub"], opened)
    -- (it has the paths alone)
    known = {}
    local found = find({ [opened] = {}, ["/there/Opened.epub"] = {} })
    TestRunner:assertEqual(found[opened], opened)
    TestRunner:assertEqual(found["/there/Opened.epub"], nil)
    TestRunner:assertEqual(#read, 0)
end)

TestRunner:test("a large folder is looked through for a minute at the most; what was found until then counts", function()
    local now = 1000
    os.time = function() return now end -- luacheck: ignore 122
    walk = function(_folder, files, opts)
        TestRunner:assertEqual(opts.stop(), false)
        files[1] = ROOT .. "/deep/Under another name.epub"
        now = now + 61
        TestRunner:assertEqual(opts.stop(), true)
        return true
    end
    local found = find({ ["/there/Copied.epub"] = { code = "code of cccccc", size = 6 } })
    os.time = time -- luacheck: ignore 122
    TestRunner:assertEqual(found["/there/Copied.epub"], ROOT .. "/deep/Under another name.epub")
end)

-- ── What a file sync puts aside (takeCopies; the join itself: tests/scenarios/s82) ──

TestRunner:test("a file sync's copies are known by the names those apps give; no other file is one", function()
    os.execute("mkdir -p '" .. ROOT .. "/book.sdr'")
    local dir = ROOT .. "/book.sdr/"
    local names = {
        "koassistant_chats.lua", "koassistant_cache.lua",
        "koassistant_chats.sync-conflict-20261228-170312-ABCDEFG.lua",  -- Syncthing
        "koassistant_chats (conflicted copy 2026-12-28 170312).lua",  -- Nextcloud
        "koassistant_chats_conflict-20261228-170312.lua",  -- ownCloud, older
        "koassistant_chats (Reader's conflicted copy 2026-12-28).lua",  -- Dropbox
        "koassistant_chats (In Konflikt stehende Kopie 2026-12-28).lua",
        "koassistant_chats (Copie en conflit 2026-12-28).lua",
        -- a reader's own copy, a file being written, KOReader's own file: none of them is one
        "koassistant_chats copy.lua", "koassistant_chats.lua.old",
        "koassistant_chats.sync-conflict-20261228-170312-ABCDEFG.lua.tmp",
        "metadata.epub.sync-conflict-20261228-170312-ABCDEFG.lua",
    }
    for _idx, name in ipairs(names) do file("book.sdr/" .. name, "return {}") end
    local copies = BookSync._copiesOf({ dir .. "koassistant_chats.lua", dir .. "koassistant_cache.lua",
        dir .. "koassistant_pinned.lua" })
    local got = {}
    for _idx, copy in ipairs(copies[dir .. "koassistant_chats.lua"]) do got[copy:sub(#dir + 1)] = true end
    for i, name in ipairs(names) do TestRunner:assertEqual(got[name], (i >= 3 and i <= 8) or nil, name) end
    TestRunner:assertEqual(copies[dir .. "koassistant_cache.lua"], nil)
    TestRunner:assertEqual(next(BookSync._copiesOf({ ROOT .. "/none.sdr/koassistant_chats.lua" })), nil, "a book without a folder")
end)

os.execute("rm -rf '" .. ROOT .. "'")
os.time = time -- luacheck: ignore 122
BookSync.books, BookSync.codeOf, _G.G_reader_settings = books, codeOf, saved_settings
package.loaded["koassistant.books.library_scanner"] = saved_scanner

for _idx, name in ipairs(LOADED) do package.loaded[name] = saved[name] end
package.loaded["ffi/sha2"] = saved_sha2

TestRunner:summary()
return TestRunner.failed == 0
