--[[
Unit tests: S2 predecessor tier (ref #90) — ActionCache.nearestGroupXray
walk + memo, the route index's predecessor fold (no-cache books included),
XrayCard.resolve's predecessor ordering (transitive source titles, the Q6
also_ahead hint), XrayMerge.carryOne, and the S3 whole-chain walk + carried-entry roles.

Real ActionCache + BookGroups under the docsettings shim (per-doc sidecar
dirs — the multi-book variant of test_xray_card's harness).

Run: lua tests/unit/test_xray_predecessor.lua  (auto-discovered by run_tests.lua --unit)
]]

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."

    package.path = table.concat({
        plugin_dir .. "/?.lua",
        plugin_dir .. "/?/init.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end
setupPaths()
require("mock_koreader")

local TestRunner = require("test_runner"):new()
-- Per-file sugar (test_xray_parser/test_xray_card precedent)
function TestRunner:suite(name) print(string.format("\n  [%s]", name)) end
function TestRunner:eq(a, b, msg)
    self:assertEqual(a, b, msg)
end
function TestRunner:ok(v, msg)
    self:assertTrue(not not v, msg)
end
print("Running: test_xray_predecessor")
print("")

-- ---------------------------------------------------------------- harness
local TMP_ROOT = "/tmp/koassistant_xray_pred_test_" .. tostring(os.time())
    .. "_" .. tostring(math.random(10000))
os.execute(string.format("mkdir -p %q", TMP_ROOT))

local VOL1 = TMP_ROOT .. "/vol1.epub"
local VOL2 = TMP_ROOT .. "/vol2.epub"
local VOL3 = TMP_ROOT .. "/vol3.epub"
for _idx, doc in ipairs({ VOL1, VOL2, VOL3 }) do
    os.execute(string.format("mkdir -p %q", doc .. ".sdr"))
end

package.loaded["koassistant.artifacts.action_cache"] = nil
package.loaded["koassistant.books.book_groups"] = nil
package.loaded["koassistant.xray.xray_card"] = nil
package.loaded["docsettings"] = nil
package.loaded["util"] = nil
-- BookGroups' store needs real read/save/flush semantics, and the runner
-- shares one Lua state: an earlier test file (test_xray_card) leaves a
-- nil-returning luasettings stub behind. Install a functional in-memory
-- one for this file; the original is restored at the end.
local prior_luasettings = package.loaded["luasettings"]
package.loaded["luasettings"] = {
    open = function(_path)
        local store = {}
        local inst
        inst = {
            readSetting = function(_self, key, default)
                local v = store[key]
                if v == nil then return default end
                return v
            end,
            saveSetting = function(_self, key, value)
                store[key] = value
                return inst
            end,
            delSetting = function(_self, key)
                store[key] = nil
                return inst
            end,
            flush = function() end,
            close = function() end,
        }
        return inst
    end,
}
_G.G_reader_settings = {
    _store = {},
    readSetting = function(self, key, default)
        local v = self._store[key]
        if v == nil then return default end
        return v
    end,
    saveSetting = function(self, key, value) self._store[key] = value end,
    flush = function() end,
}
package.loaded["docsettings"] = {
    -- Per-doc sidecars: the multi-book point of this harness
    getSidecarDir = function(_self, doc_path, _force) return doc_path .. ".sdr" end,
    isHashLocationEnabled = function() return false end,
    open = function() return { readSetting = function() end, close = function() end } end,
}
package.loaded["util"] = {
    makePath = function(dir) os.execute(string.format("mkdir -p %q", dir)) end,
}
local ActionCache = require("koassistant.artifacts.action_cache")
local BookGroups = require("koassistant.books.book_groups")
local XrayParser = require("koassistant.xray.xray_parser")

local VOL1_JSON = '{"characters":[{"name":"Zara Flint","description":"Dives for bells and never says who pays."}]}'
local VOL2_JSON = '{"characters":[{"name":"Petra Lund","role":"Innkeeper","description":"Keeps the crossing inn and hears everything twice."}],'
    .. '"lexicon":[{"term":"salt road","definition":"The low road that shows only at ebb."}],'
    .. '"__dormant":[{"name":"Wick","category":"characters","description":"Lights the pier lamps.","source":"Volume One","file":"' .. VOL1 .. '"}]}'
local VOL3_LIVE_JSON = '{"characters":[{"name":"Mira Voss","description":"Minds the orchard."}]}'
local VOL3_RUNG_JSON = '{"characters":[{"name":"Hester Vane","description":"Walks the salt line."},'
    .. '{"name":"Petra Lund","description":"Arrives inland with the inn sign."}]}'

local group = BookGroups.create("Pred Walk Test Series")
BookGroups.addBook(group.id, VOL1)
BookGroups.addBook(group.id, VOL2)
BookGroups.addBook(group.id, VOL3)

TestRunner:suite("nearestGroupXray — walk, memo, more count")

TestRunner:test("walks past non-X-Rayed books; memo re-picks when a nearer X-Ray appears", function()
    -- Live X-Ray = BOTH keys: per-action "xray" AND doc-level _xray_cache
    -- (getXrayCache reads the latter — the gen.lua two-key lesson)
    assert(ActionCache.set(VOL1, "xray", VOL1_JSON, 1.0, { model = "m", used_book_text = true }))
    assert(ActionCache.setXrayCache(VOL1, VOL1_JSON, 1.0, { model = "m", used_book_text = true }))
    local pred = ActionCache.nearestGroupXray(VOL3)
    TestRunner:ok(pred, "vol1-only: a predecessor resolves")
    TestRunner:eq(pred.file, VOL1, "vol2 has no X-Ray, the walk lands on vol1")
    TestRunner:eq(pred.more, 0, "nothing X-Rayed beyond the pick")
    TestRunner:ok(type(pred.title) == "string" and pred.title ~= "", "title resolves")
    -- A nearer book gains an X-Ray: the stamp changes, the memo re-picks
    assert(ActionCache.set(VOL2, "xray", VOL2_JSON, 1.0, { model = "m", used_book_text = true }))
    assert(ActionCache.setXrayCache(VOL2, VOL2_JSON, 1.0, { model = "m", used_book_text = true }))
    pred = ActionCache.nearestGroupXray(VOL3)
    TestRunner:eq(pred.file, VOL2, "nearest X-Rayed book wins")
    TestRunner:eq(pred.more, 1, "vol1's cache file counts as a further book to sweep")
    TestRunner:ok(pred.data and pred.data.characters, "parsed data rides the result")
end)

TestRunner:test("first book, unordered groups, ungrouped books: no predecessor", function()
    TestRunner:eq(ActionCache.nearestGroupXray(VOL1), nil, "book 1 has no earlier books")
    BookGroups.setOrdered(group.id, false)
    TestRunner:eq(ActionCache.nearestGroupXray(VOL3), nil,
        "unordered group: predecessorsOf stands down (Q5, series only)")
    BookGroups.setOrdered(group.id, true)
    TestRunner:eq(ActionCache.nearestGroupXray(TMP_ROOT .. "/lone.epub"), nil, "ungrouped book")
end)

TestRunner:suite("route index — predecessor fold (S2 Q4)")

TestRunner:test("pred handles route from a book with NO cache file of its own", function()
    TestRunner:eq(ActionCache.matchAnyXrayExact(VOL3, "Petra Lund"), true, "pred active routes")
    TestRunner:eq(ActionCache.matchAnyXrayExact(VOL3, "salt road"), true, "pred term routes")
    TestRunner:eq(ActionCache.matchAnyXrayExact(VOL3, "wick"), true, "pred ledger stub routes (transitive)")
    TestRunner:eq(ActionCache.matchAnyXrayExact(VOL3, "Nobody Here"), false, "miss stays a miss")
end)

TestRunner:suite("card resolve — predecessor tier (D1 order, Q6 hint)")

local XrayCard = require("koassistant.xray.xray_card")

TestRunner:test("live > predecessor > ahead; transitive stubs keep the original source", function()
    assert(ActionCache.set(VOL3, "xray", VOL3_LIVE_JSON, 0.4, { model = "m", used_book_text = true }))
    assert(ActionCache.setXrayCache(VOL3, VOL3_LIVE_JSON, 0.4, { model = "m", used_book_text = true }))
    assert(ActionCache.pushXrayLadderRung(VOL3, {
        result = VOL3_RUNG_JSON, progress_decimal = 0.7, timestamp = 1700000900 }))
    local hit = XrayCard.resolve(VOL3, "Mira Voss", { position = 0.5 })
    TestRunner:eq(hit and hit.source, "live", "live tier first")
    hit = XrayCard.resolve(VOL3, "Petra Lund", { position = 0.5 })
    TestRunner:eq(hit and hit.source, "predecessor", "pred beats the built-ahead rung")
    TestRunner:eq(hit.pred_file, VOL2, "pred file rides the hit")
    TestRunner:eq(hit.source_title, hit.pred_title, "active hit: provenance is the predecessor")
    TestRunner:eq(hit.also_ahead, 0.7, "Q6: the next checkpoint also knows the name")
    hit = XrayCard.resolve(VOL3, "Wick", { position = 0.5 })
    TestRunner:eq(hit and hit.source, "predecessor", "pred's own ledger answers (transitive)")
    TestRunner:eq(hit.pred_stub, true, "stub flag rides")
    TestRunner:eq(hit.source_title, "Volume One", "transitive hit reports the ORIGINAL book")
    TestRunner:eq(hit.also_ahead, nil, "no hint when the rung lacks the name")
    hit = XrayCard.resolve(VOL3, "Hester Vane", { position = 0.5 })
    TestRunner:eq(hit and hit.source, "ahead", "rung-only entity keeps the peek")
end)

TestRunner:test("Upcoming Entities off: pred tier stays, hint and peek stand down", function()
    local hit = XrayCard.resolve(VOL3, "Petra Lund", { include_ahead = false, position = 0.5 })
    TestRunner:eq(hit and hit.source, "predecessor", "pred is already-read content, not a peek")
    TestRunner:eq(hit.also_ahead, nil, "hint respects the toggle")
    TestRunner:eq(XrayCard.resolve(VOL3, "Hester Vane", { include_ahead = false, position = 0.5 }),
        nil, "peek stood down")
end)

TestRunner:test("a name that several entries of the earlier book hold: the card shows them all, and where they are from once (B012, B1049)", function()
    local function told(hit)
        local c, out = XrayCard._cardContent(hit, {}), {}
        for i, e in ipairs(c.parts or {}) do out[i] = e.name .. (e.line and " [" .. e.line .. "]" or "") end
        return table.concat(out, ", ") .. " / " .. tostring(c.line)
    end
    local two = '{"characters":[{"name":"Petra Lund","role":"Innkeeper","description":"Keeps the crossing inn and hears everything twice."},'
        .. '{"name":"Old Lund","aliases":["Petra Lund"],"description":"Her mother, of the same name."}],'
        .. '"lexicon":[{"term":"salt road","definition":"The low road that shows only at ebb."}],'
        .. '"__dormant":[{"name":"Wick","aliases":["the lamplighter"],"category":"characters","description":"Lights the pier lamps.","source":"Volume One","file":"' .. VOL1 .. '"},'
        .. '{"name":"Dell","aliases":["the lamplighter"],"category":"characters","description":"Trims them.","source":"Volume One","file":"' .. VOL1 .. '"}]}'
    assert(ActionCache.setXrayCache(VOL2, two, 1.0, { model = "m", used_book_text = true, timestamp = 1700001000 }))
    local hit = XrayCard.resolve(VOL3, "Petra Lund", { position = 0.5 })
    TestRunner:eq(hit and hit.source, "predecessor")
    TestRunner:eq(hit.name, "Petra Lund", "her own name before a nickname of another")
    TestRunner:eq(told(hit), "Petra Lund, Old Lund / From " .. hit.pred_title .. "'s X-Ray")
    TestRunner:eq(hit.choices[2].pred_file .. " " .. hit.choices[2].source, VOL2 .. " predecessor", "each opens as that book's")
    hit = XrayCard.resolve(VOL3, "the lamplighter", { position = 0.5 })
    TestRunner:eq(hit and hit.pred_stub, true)
    TestRunner:eq(told(hit), "Wick, Dell / Carried from Volume One")
    TestRunner:eq(XrayCard.resolve(VOL3, "salt road", { position = 0.5 }).choices, nil, "a name of one alone")
    assert(ActionCache.setXrayCache(VOL2, VOL2_JSON, 1.0, { model = "m", used_book_text = true }))
end)

TestRunner:test("an entry of another book is told one way, whatever list it comes from: its book, and what its names lead into", function()
    local g = ActionCache.groupXrays(VOL3)[1]
    TestRunner:eq(g.file, VOL2)
    local hit = XrayCard.memberHit(g, XrayParser.searchAll(g.data, "crossing", {})[1])
    TestRunner:eq(table.concat({ hit.name, hit.source, hit.match_field, hit.category_label, tostring(hit.pred_stub) }, "|"),
        "Petra Lund|predecessor|description|Cast|nil")
    TestRunner:eq(hit.pred_file .. hit.pred_title .. hit.source_title .. hit.direction, VOL2 .. g.title .. g.title .. "earlier")
    -- one on that book's own carried list, asked for by a name on the first one's page
    local stub = XrayCard.memberHit(g, XrayParser.searchLedger(g.data, "Wick", { exact = true })[1], "Wick")
    TestRunner:eq(table.concat({ stub.name, stub.category_label, stub.source_title, stub.query, tostring(stub.pred_stub) }, "|"),
        "Wick|Cast|Volume One|Wick|true")
    TestRunner:eq(XrayCard.memberHit(g, { stub = { name = "Dell" }, category_key = "characters" }).source_title, g.title,
        "with no book named on it: the one whose list it is on")
    TestRunner:eq(stub.within.other({ stub = { name = "Sluice" }, category_key = "lexicon", source_title = "The Weir" }).query, "Sluice",
        "a name on that book's own carried list, by its name")
    local road = stub.within.other({ item = g.data.lexicon[1], category_key = "lexicon", category_label = "Lexicon" })
    TestRunner:eq(road.name .. "/" .. road.source .. "/" .. road.pred_file, "salt road/predecessor/" .. VOL2)
    TestRunner:ok(road.within.data == g.data, "and from there on")
end)

TestRunner:suite("carryOne — the manual single-entity seed (Q2)")

TestRunner:test("carries actives and term-keyed entries; refreshes by name", function()
    local XrayMerge = require("koassistant.xray.xray_merge")
    local parsed = XrayParser.parse(VOL3_LIVE_JSON)
    local petra = { name = "Petra Lund", role = "Innkeeper", aliases = { "the innkeeper" },
        description = "Keeps the crossing inn." }
    TestRunner:ok(XrayMerge.carryOne(parsed, petra, "characters",
        { source = "Volume Two", file = VOL2 }), "carry succeeds")
    local DK = XrayParser.DORMANT_KEY
    TestRunner:eq(#parsed[DK], 1, "one stub")
    TestRunner:eq(parsed[DK][1].name, "Petra Lund")
    TestRunner:eq(parsed[DK][1].source, "Volume Two")
    TestRunner:eq(parsed[DK][1].aliases[1], "the innkeeper", "aliases copy")
    TestRunner:ok(XrayMerge.carryOne(parsed, petra, "characters",
        { source = "Volume Two", file = VOL2 }), "re-carry ok")
    TestRunner:eq(#parsed[DK], 1, "refreshed by name, never duplicated")
    local term = { term = "salt road", definition = "The low road at ebb." }
    TestRunner:ok(XrayMerge.carryOne(parsed, term, "lexicon", { source = "Volume Two", file = VOL2 }))
    TestRunner:eq(parsed[DK][2].name, "salt road", "term-keyed name resolves")
    TestRunner:eq(parsed[DK][2].description, "The low road at ebb.", "definition becomes the stub text")
    TestRunner:ok(not XrayMerge.carryOne(parsed, { role = "x" }, "characters", nil),
        "nameless item refused")
    -- The carried stub resolves through the S1 machinery immediately
    TestRunner:eq(#XrayParser.searchLedger(parsed, "the innkeeper", { exact = true }), 1,
        "stub alias searchable after carry")
end)

TestRunner:suite("S3 — whole-chain walk, parsed memo, role on carried entries")

TestRunner:test("groupXrays: every earlier X-Rayed book nearest first; parsedXrayFor memoizes", function()
    local chain = ActionCache.groupXrays(VOL3)
    TestRunner:eq(#chain, 2, "two earlier X-Rayed books")
    TestRunner:eq(chain[1].file, VOL2, "nearest first")
    TestRunner:eq(chain[2].file, VOL1, "then the book before it")
    TestRunner:ok(chain[1].data and chain[1].entry and chain[1].title, "parsed data, entry and title ride")
    TestRunner:eq(#ActionCache.groupXrays(VOL1), 0, "first book: nothing earlier")
    TestRunner:eq(#ActionCache.groupXrays(TMP_ROOT .. "/lone.epub"), 0, "ungrouped book")
    TestRunner:eq(ActionCache.parsedXrayFor(TMP_ROOT .. "/nope.epub"), nil, "no cache file = nil")
    local a = ActionCache.parsedXrayFor(VOL2)
    TestRunner:ok(a ~= nil and a == ActionCache.parsedXrayFor(VOL2), "unchanged stamp = the memoized table")
    TestRunner:ok(ActionCache.nearestGroupXray(VOL3).data == a.data, "nearest shares the same parse")
end)

TestRunner:test("role rides on carried entries: carryOne, the seed, JSON round trip, promote and demote", function()
    local XrayMerge = require("koassistant.xray.xray_merge")
    local DK = XrayParser.DORMANT_KEY
    local parsed = XrayParser.parse(VOL3_LIVE_JSON)
    TestRunner:ok(XrayMerge.carryOne(parsed, { name = "Petra Lund", role = "Innkeeper", description = "d" },
        "characters", { source = "Volume Two", file = VOL2 }))
    TestRunner:eq(parsed[DK][1].role, "Innkeeper", "carryOne copies the role")
    local base = XrayParser.parse(VOL3_LIVE_JSON)
    XrayMerge.populateDormant(base, nil, XrayParser.parse(VOL2_JSON), "Volume Two", VOL2,
        "Volume Three", VOL3)
    local stub = XrayParser.findDormantByIdentity(base, { "Petra Lund" })
    TestRunner:eq(stub and stub.role, "Innkeeper", "the create-time seed copies the role")
    local again = XrayParser.parse(XrayParser.serialize(base))
    local st2, idx = XrayParser.findDormantByIdentity(again, { "Petra Lund" })
    TestRunner:eq(st2 and st2.role, "Innkeeper", "role survives the JSON round trip")
    TestRunner:ok(XrayParser.promoteStub(again, idx, "Petra Lund"), "promote")
    local item = XrayParser.findByIdentity(again, { "Petra Lund" }, "characters")
    TestRunner:eq(item and item.role, "Innkeeper", "promote restores the role onto the entry")
    item.background = { { source = "Volume Two", text = "Kept the inn.", file = VOL2 } }
    TestRunner:ok(XrayParser.demoteToStub(again, "characters", "Petra Lund"), "demote")
    local st3 = XrayParser.findDormantByIdentity(again, { "Petra Lund" })
    TestRunner:eq(st3 and st3.role, "Innkeeper", "demote keeps the role")
end)

TestRunner:suite("S4 — direction rule, tombstones, alias-safe seed, automatic reseed")

TestRunner:test("lookupBooksFor: ordered = earlier (then later when both ways); project = all; plain = none", function()
    local rows = BookGroups.lookupBooksFor(VOL2, false)
    TestRunner:eq(#rows, 1, "protected: earlier only")
    TestRunner:eq(rows[1].file, VOL1)
    TestRunner:eq(rows[1].direction, "earlier")
    rows = BookGroups.lookupBooksFor(VOL2, true)
    TestRunner:eq(#rows, 2, "unprotected: both directions")
    TestRunner:eq(rows[1].file, VOL1, "earlier first")
    TestRunner:eq(rows[2].file, VOL3, "then later")
    TestRunner:eq(rows[2].direction, "later")
    BookGroups.setKind(group.id, BookGroups.KIND_PROJECT)
    rows = BookGroups.lookupBooksFor(VOL2, false)
    TestRunner:eq(#rows, 2, "project: every other member, direction-free")
    TestRunner:eq(rows[1].direction, nil)
    BookGroups.setKind(group.id, BookGroups.KIND_PLAIN)
    TestRunner:eq(#BookGroups.lookupBooksFor(VOL2, true), 0, "plain: nothing, even both ways")
    BookGroups.setKind(group.id, BookGroups.KIND_SERIES)
end)

TestRunner:test("groupXrays + the card follow the injected chain resolver", function()
    local both = false
    ActionCache.setLookupChainResolver(function(_file) return both end)
    local list, stamp = ActionCache.groupXrays(VOL2)
    TestRunner:eq(#list, 1, "protected: the earlier book only")
    TestRunner:ok(stamp:find("held:" .. VOL3 .. "|", 1, true) == 1, "the stamp names what is held back")
    both = true
    local list2, stamp2 = ActionCache.groupXrays(VOL2)
    TestRunner:eq(#list2, 2, "unprotected: vol 1 and vol 3")
    TestRunner:eq(list2[2].direction, "later")
    TestRunner:ok(stamp2 ~= stamp, "a protection flip changes the memo key")
    -- Vol 3's own live entity answers a vol-2 lookup only while unprotected,
    -- and then ranks as a later-book hit
    local hit = XrayCard.resolve(VOL2, "Mira Voss", { position = 0.5 })
    TestRunner:eq(hit and hit.source, "predecessor", "later book answers")
    TestRunner:eq(hit and hit.direction, "later")
    both = false
    TestRunner:eq(XrayCard.resolve(VOL2, "Mira Voss", { position = 0.5 }), nil,
        "protected: later books stay silent")
    TestRunner:eq(ActionCache.matchAnyXrayExact(VOL2, "Mira Voss"), false, "route agrees")
    both = true
    TestRunner:eq(ActionCache.matchAnyXrayExact(VOL2, "Mira Voss"), true, "route follows the flip")
    ActionCache.setLookupChainResolver(nil)
end)

TestRunner:test("tombstones: removed entries stay out of the seed and the install union; adding by hand clears", function()
    local XrayMerge = require("koassistant.xray.xray_merge")
    TestRunner:ok(ActionCache.addRemovedStub(VOL3, "Wick"), "record a removal")
    TestRunner:ok(ActionCache.getRemovedStubs(VOL3)["wick"], "lowercased set")
    TestRunner:ok(ActionCache.getUserAliases(VOL3)[ActionCache.REMOVED_STUBS_KEY], "lives in the aliases sidecar")
    local skip = ActionCache.getRemovedStubs(VOL3)
    local base = XrayParser.parse(VOL3_LIVE_JSON)
    XrayMerge.populateDormant(base, nil, XrayParser.parse(VOL2_JSON), "Volume Two", VOL2,
        "Volume Three", VOL3, skip)
    TestRunner:eq(XrayParser.findDormantByIdentity(base, { "Wick" }), nil, "seed skips the removed name")
    TestRunner:ok(XrayParser.findDormantByIdentity(base, { "Petra Lund" }), "others still seed")
    local rung = XrayParser.parse(VOL3_LIVE_JSON)
    local prev = XrayParser.parse(VOL2_JSON) -- its ledger holds Wick
    XrayMerge.unionLedger(prev, rung, skip)
    TestRunner:eq(XrayParser.findDormantByIdentity(rung, { "Wick" }), nil, "install union skips it too")
    local holder = XrayParser.parse(VOL2_JSON)
    TestRunner:eq(XrayParser.dropStubs(holder, skip), 1, "dropStubs removes the rung's own copy")
    TestRunner:ok(ActionCache.clearRemovedStub(VOL3, "wick"), "clear (case-insensitive)")
    TestRunner:eq(next(ActionCache.getRemovedStubs(VOL3)), nil, "gone")
end)

TestRunner:test("re-seed keeps a reader-added alias and reports refreshed only on change", function()
    local XrayMerge = require("koassistant.xray.xray_merge")
    local base = XrayParser.parse(VOL3_LIVE_JSON)
    local src = XrayParser.parse(VOL2_JSON)
    local added = XrayMerge.populateDormant(base, nil, src, "Volume Two", VOL2, "Volume Three", VOL3)
    TestRunner:ok(added >= 1, "first seed adds")
    TestRunner:ok(XrayParser.addStubAlias(base, "Petra Lund", "the innkeeper"), "reader alias")
    local added2, refreshed2 = XrayMerge.populateDormant(base, nil, src, "Volume Two", VOL2, "Volume Three", VOL3)
    TestRunner:eq(added2, 0, "nothing new")
    TestRunner:eq(refreshed2, 0, "unchanged copy: no refresh reported")
    local stub = XrayParser.findDormantByIdentity(base, { "the innkeeper" })
    TestRunner:eq(stub and stub.name, "Petra Lund", "the alias survived the re-seed")
    src.characters[1].description = "Sold the inn."
    local _a3, refreshed3 = XrayMerge.populateDormant(base, nil, src, "Volume Two", VOL2, "Volume Three", VOL3)
    TestRunner:eq(refreshed3, 1, "a changed source copy counts as a refresh")
    TestRunner:eq(XrayParser.findDormantByIdentity(base, { "Petra Lund" }).description, "Sold the inn.")
    -- a role the book itself no longer has goes from its row; another book's fills in
    src.characters[1].role = nil
    local _a4, refreshed4 = XrayMerge.populateDormant(base, nil, src, "Volume Two", VOL2, "Volume Three", VOL3)
    TestRunner:eq(refreshed4, 1, "that is a change")
    TestRunner:eq(XrayParser.findDormantByIdentity(base, { "Petra Lund" }).role, nil)
    XrayParser.findDormantByIdentity(base, { "Petra Lund" }).role = "Innkeeper"
    XrayMerge.populateDormant(base, nil, src, "Volume Two and a half", TMP_ROOT .. "/v2b.epub", "Volume Three", VOL3)
    TestRunner:eq(XrayParser.findDormantByIdentity(base, { "Petra Lund" }).role, "Innkeeper")
end)

TestRunner:test("promoteStub keeps the earlier book's text as a background line (survives an install)", function()
    local base = XrayParser.parse(VOL2_JSON) -- ledger: Wick from Volume One
    local stub, idx = XrayParser.findDormantByIdentity(base, { "Wick" })
    TestRunner:ok(stub, "stub present")
    TestRunner:ok(XrayParser.promoteStub(base, idx, "Wick"), "promote")
    local item = XrayParser.findByIdentity(base, { "Wick" }, "characters")
    TestRunner:eq(item and item.background and item.background[1].source, "Volume One",
        "background line from the stub's own text")
    local XrayMerge = require("koassistant.xray.xray_merge")
    local incoming = XrayParser.parse(VOL3_LIVE_JSON)
    TestRunner:eq(XrayMerge.carryActiveBackground(base, incoming), 1,
        "an install re-stubs it instead of dropping it")
    TestRunner:ok(XrayParser.findDormantByIdentity(incoming, { "Wick" }), "back on the carried list")
end)

TestRunner:test("hand-added entries: the record lives in the aliases sidecar beside the removals (B400)", function()
    TestRunner:ok(ActionCache.addRemovedStub(VOL3, "Brask"), "a removal")
    TestRunner:ok(ActionCache.addPromotedStub(VOL3, "Wick"), "record a hand-added entry")
    TestRunner:ok(ActionCache.addPromotedStub(VOL3, "wick"), "the same name again is a no-op")
    TestRunner:eq(ActionCache.getPromotedStubs(VOL3)["wick"], "Wick", "lowercased key, stored spelling")
    TestRunner:eq(#ActionCache.getUserAliases(VOL3)[ActionCache.PROMOTED_STUBS_KEY], 1, "one row in the sidecar")
    TestRunner:ok(ActionCache.getRemovedStubs(VOL3)["brask"], "the removal list is untouched")
    TestRunner:eq(ActionCache.getRemovedStubs(VOL3)["wick"], nil, "and holds no hand-added name")
    -- A search term on an entry of the same book round-trips beside both lists
    TestRunner:ok(ActionCache.addUserAlias(VOL3, "Mira Voss", "the warden"), "an alias record")
    TestRunner:eq(ActionCache.getPromotedStubs(VOL3)["wick"], "Wick", "the list survived the rewrite")
    TestRunner:eq(ActionCache.getUserAliases(VOL3)["Mira Voss"].add[1], "the warden", "so did the alias record")
    -- The mark follows a rename of the entry
    ActionCache.renameEntityKeys(VOL3, "characters", "Wick", "Wick the Lamplighter")
    TestRunner:eq(ActionCache.getPromotedStubs(VOL3)["wick"], nil, "old name gone")
    TestRunner:eq(ActionCache.getPromotedStubs(VOL3)["wick the lamplighter"], "Wick the Lamplighter",
        "the new name is the kept one")
    TestRunner:ok(ActionCache.clearPromotedStub(VOL3, "wick the lamplighter"), "clear (case-insensitive)")
    TestRunner:eq(next(ActionCache.getPromotedStubs(VOL3)), nil, "gone")
    ActionCache.clearRemovedStub(VOL3, "Brask")
    ActionCache.setUserAliases(VOL3, {})
end)

TestRunner:test("keepPromoted: a hand-added entry comes back after the carry parked it (B400)", function()
    local XrayMerge = require("koassistant.xray.xray_merge")
    -- The outgoing X-Ray: the reader added Wick as an entry
    local prev = XrayParser.parse(VOL2_JSON)
    local _stub, idx = XrayParser.findDormantByIdentity(prev, { "Wick" })
    TestRunner:ok(XrayParser.promoteStub(prev, idx, "Wick"), "promote")
    -- The incoming version was built from the text: no Wick, its own copy of the row
    local incoming = XrayParser.parse(VOL2_JSON)
    XrayMerge.unionLedger(prev, incoming)
    XrayMerge.carryActiveBackground(prev, incoming)
    XrayParser.wakeDormant(incoming)
    TestRunner:ok(XrayParser.findDormantByIdentity(incoming, { "Wick" }), "the carry parked it again")
    TestRunner:eq(XrayParser.keepPromoted(incoming, {}), 0, "no record: it stays carried (the old behaviour)")
    TestRunner:eq(XrayParser.keepPromoted(incoming, { wick = "Wick" }), 1, "with the record it is kept")
    local item = XrayParser.findByIdentity(incoming, { "Wick" }, "characters")
    TestRunner:eq(item and item.description, "Lights the pier lamps.", "the earlier book's text, as before")
    TestRunner:eq(item and item.background and item.background[1].source, "Volume One", "its line kept")
    TestRunner:eq(XrayParser.findDormantByIdentity(incoming, { "Wick" }), nil, "and it left the carried list")
    TestRunner:eq(XrayParser.keepPromoted(incoming, { wick = "Wick" }), 0, "a second run changes nothing")
end)

TestRunner:test("keepPromoted: an entity the incoming X-Ray names itself is left alone; a renamed one keeps the reader's name", function()
    -- Petra is carried here and the checkpoint names her: the wake owns that
    local incoming = XrayParser.parse('{"characters":[{"name":"Petra Lund","description":"Arrives inland."}],'
        .. '"__dormant":[{"name":"Petra Lund","category":"characters","description":"Keeps the inn.","source":"Volume Two"},'
        .. '{"name":"Wick","aliases":["Old Wick"],"category":"characters","description":"Lights the pier lamps.","source":"Volume One"}]}')
    XrayParser.wakeDormant(incoming)
    TestRunner:eq(XrayParser.keepPromoted(incoming, { ["petra lund"] = "Petra Lund" }), 0,
        "woken onto the checkpoint's own entry: nothing to keep")
    TestRunner:eq(#incoming.characters, 1, "no second Petra")
    TestRunner:eq(incoming.characters[1].description, "Arrives inland.", "the checkpoint's text stands")
    -- The reader renamed the hand-added entry to "Old Wick": the row matches by alias
    TestRunner:eq(XrayParser.keepPromoted(incoming, { ["old wick"] = "Old Wick" }), 1, "matched through the alias")
    local item = XrayParser.findByIdentity(incoming, { "Old Wick" }, "characters")
    TestRunner:eq(item and item.name, "Old Wick", "the reader's name is the entry's name")
    TestRunner:eq(item and item.aliases and item.aliases[1], "Wick", "the row's name is kept as an alias")
    -- A row whose category this X-Ray's type does not have is refused, not looped on
    local odd = XrayParser.parse('{"characters":[{"name":"Mira Voss","description":"Minds the orchard."}],'
        .. '"__dormant":[{"name":"Tidal Commons","category":"core_concepts","description":"Shared ground.","source":"A"}]}')
    TestRunner:eq(XrayParser.keepPromoted(odd, { ["tidal commons"] = "Tidal Commons" }), 0, "refused")
    TestRunner:ok(XrayParser.findDormantByIdentity(odd, { "Tidal Commons" }), "still carried")
end)

TestRunner:test("reseedGroup: seeds every member in order, writes only on change, idempotent", function()
    local XrayMerge = require("koassistant.xray.xray_merge")
    local features = { enable_book_text_extraction = true }
    local written, checked = XrayMerge.reseedGroup(group, features, nil, nil)
    TestRunner:ok(checked >= 2, "vol 2 and vol 3 have sources")
    TestRunner:ok(written >= 1, "at least one list written")
    local v3 = XrayParser.parse(ActionCache.getXrayCache(VOL3).result)
    TestRunner:ok(XrayParser.findDormantByIdentity(v3, { "Petra Lund" }) or
        XrayParser.findByIdentity(v3, { "Petra Lund" }, "characters"),
        "vol 3 knows vol 2's innkeeper (carried, or woken onto a live entry)")
    TestRunner:ok(XrayParser.findDormantByIdentity(v3, { "Zara Flint" }),
        "vol 1's diver reaches vol 3 through vol 2's list (chain in one run)")
    local written2 = XrayMerge.reseedGroup(group, features, nil, nil)
    TestRunner:eq(written2, 0, "second run: nothing to write")
    TestRunner:eq(XrayMerge.reseedGroup(group, {}, nil, nil), 0, "no consent: nothing written")
end)

TestRunner:suite("S5 — later books stay behind a confirm (ref #90)")

TestRunner:test("groupXrays include_later walks past the rule; heldBackLaterXrays counts what it holds back", function()
    ActionCache.setLookupChainResolver(function(_file) return false end)
    TestRunner:eq(#ActionCache.groupXrays(VOL2), 1, "protected: the earlier book only")
    local all, stamp = ActionCache.groupXrays(VOL2, { include_later = true })
    TestRunner:eq(#all, 2, "the confirmed reveal walks both directions")
    TestRunner:eq(all[1].direction, "earlier")
    TestRunner:eq(all[2].direction, "later")
    TestRunner:ok(stamp:find("^held:|"), "and holds nothing back")
    TestRunner:eq(ActionCache.heldBackLaterXrays(VOL1), 2, "first volume: both later X-Rays held back")
    TestRunner:eq(ActionCache.heldBackLaterXrays(VOL2), 1, "middle volume: one")
    TestRunner:eq(ActionCache.heldBackLaterXrays(VOL3), 0, "last volume: nothing later")
    TestRunner:eq(ActionCache.heldBackLaterXrays(TMP_ROOT .. "/lone.epub"), 0, "ungrouped: nothing")
    ActionCache.setLookupChainResolver(function(_file) return true end)
    TestRunner:eq(ActionCache.heldBackLaterXrays(VOL2), 0, "unprotected: the walk already reaches them")
    ActionCache.setLookupChainResolver(nil)
    TestRunner:eq(ActionCache.heldBackLaterXrays(VOL2), 1, "no resolver = protected")
    BookGroups.setKind(group.id, BookGroups.KIND_PROJECT)
    TestRunner:eq(ActionCache.heldBackLaterXrays(VOL2), 0, "project: every member answers, nothing held back")
    BookGroups.setKind(group.id, BookGroups.KIND_SERIES)
end)

TestRunner:suite("S6 — the chain: later volumes open one read book at a time (ref #90)")

TestRunner:test("a later volume answers only when every book before it is read or unprotected", function()
    local open = {}
    ActionCache.setLookupChainResolver(function(file) return open[file] == true end)
    TestRunner:eq(#ActionCache.groupXrays(VOL1), 0, "vol 1 unread and protected: nothing later")
    TestRunner:eq(ActionCache.heldBackLaterXrays(VOL1), 2, "both later X-Rays held back")
    open[VOL1] = true
    local list, stamp = ActionCache.groupXrays(VOL1)
    TestRunner:eq(#list, 1, "vol 1 read: vol 2 answers")
    TestRunner:eq(list[1].file, VOL2)
    TestRunner:eq(list[1].direction, "later")
    TestRunner:ok(stamp:find("held:" .. VOL3 .. "|", 1, true) == 1, "the stamp names what is held back")
    TestRunner:eq(ActionCache.heldBackLaterXrays(VOL1), 1, "vol 3 still behind unread vol 2")
    open[VOL3] = true
    TestRunner:eq(#ActionCache.groupXrays(VOL1), 1, "vol 3's own state never opens it")
    open[VOL2] = true
    local list2, stamp2 = ActionCache.groupXrays(VOL1)
    TestRunner:eq(#list2, 2, "vol 2 read too: vol 3 answers")
    TestRunner:eq(list2[2].file, VOL3)
    TestRunner:ok(stamp2 ~= stamp, "the reach changes the memo key")
    TestRunner:eq(ActionCache.heldBackLaterXrays(VOL1), 0, "nothing held back")
    open[VOL1] = nil
    TestRunner:eq(#ActionCache.groupXrays(VOL1), 0, "the current book blocks first, whatever the others say")
    TestRunner:eq(#ActionCache.groupXrays(VOL1, { include_later = true }), 2, "the confirmed reveal ignores the chain")
    -- From the middle: earlier books never need clearing
    open[VOL2] = nil
    TestRunner:eq(#ActionCache.groupXrays(VOL2), 1, "vol 2 unread: vol 1 only")
    open[VOL2] = true
    TestRunner:eq(#ActionCache.groupXrays(VOL2), 2, "vol 2 read: vol 1 and vol 3")
    ActionCache.setLookupChainResolver(nil)
end)

TestRunner:test("S7: the confirmed reveal opens one X-Rayed later book per confirm, past the chain", function()
    local open = {}
    ActionCache.setLookupChainResolver(function(file) return open[file] == true end)
    local one = ActionCache.groupXrays(VOL1, { reveal = 1 })
    TestRunner:eq(#one, 1, "one reveal from unread vol 1: vol 2")
    TestRunner:eq(one[1].file, VOL2)
    TestRunner:eq(one[1].revealed, true, "flagged as revealed")
    TestRunner:eq(#ActionCache.groupXrays(VOL1, { reveal = 2 }), 2, "two reveals: vol 3 too")
    TestRunner:eq(ActionCache.heldBackLaterXrays(VOL1, 1), 1, "one reveal in: vol 3 still held back")
    TestRunner:eq(ActionCache.nextHeldBackLaterXray(VOL1, 0).file, VOL2, "the next reveal is vol 2")
    TestRunner:eq(ActionCache.nextHeldBackLaterXray(VOL1, 1).file, VOL3, "then vol 3")
    TestRunner:eq(ActionCache.nextHeldBackLaterXray(VOL1, 2), nil, "then nothing")
    open[VOL1] = true
    TestRunner:eq(ActionCache.nextHeldBackLaterXray(VOL1, 0).file, VOL3,
        "vol 1 read: the chain shows vol 2, the reveal starts at vol 3")
    local mixed = ActionCache.groupXrays(VOL1, { reveal = 1 })
    TestRunner:eq(#mixed, 2, "chain plus one reveal")
    TestRunner:eq(mixed[1].revealed, nil, "the chain-reached book is not a reveal")
    TestRunner:eq(mixed[2].revealed, true)
    ActionCache.setLookupChainResolver(nil)
end)

TestRunner:suite("G2 — group hub: held-back set, the chain walk on a HIT (group_hub_plan.md)")

TestRunner:test("heldBackLaterFiles: the X-Rayed later books the chain holds back, as a set", function()
    local open = {}
    ActionCache.setLookupChainResolver(function(file) return open[file] == true end)
    local held = ActionCache.heldBackLaterFiles(VOL1)
    TestRunner:eq(held[VOL2] ~= nil, true, "vol 2 held back from unread vol 1")
    TestRunner:eq(held[VOL3] ~= nil, true, "vol 3 held back too")
    TestRunner:eq(held[VOL1], nil, "never the book itself")
    open[VOL1] = true
    held = ActionCache.heldBackLaterFiles(VOL1)
    TestRunner:eq(held[VOL2], nil, "vol 1 read: vol 2 reachable")
    TestRunner:eq(held[VOL3] ~= nil, true, "vol 3 still behind unread vol 2")
    open[VOL2] = true
    TestRunner:eq(next(ActionCache.heldBackLaterFiles(VOL1)), nil, "both read: nothing held back")
    TestRunner:eq(next(ActionCache.heldBackLaterFiles(VOL3)), nil, "the last volume holds nothing back")
end)

TestRunner:test("a plain list above the series changes none of it: lookups, the carried list's sources, the held-back books (B419)", function()
    local XrayMerge = require("koassistant.xray.xray_merge")
    local features = { enable_book_text_extraction = true }
    local open = {}
    ActionCache.setLookupChainResolver(function(file) return open[file] == true end)
    local list = BookGroups.create("A to read")
    BookGroups.setKind(list.id, BookGroups.KIND_PLAIN)
    for _idx, p in ipairs({ VOL1, VOL2, VOL3 }) do BookGroups.addBook(list.id, p) end
    BookGroups.moveGroupTo(list.id, 1)
    TestRunner:eq(BookGroups.groupsFor(VOL2)[1].id, list.id, "the list stands first")
    TestRunner:eq(#ActionCache.groupXrays(VOL2), 1, "the earlier book still answers a lookup")
    TestRunner:eq(#ActionCache.groupXrays(VOL3), 2)
    TestRunner:eq(ActionCache.nextHeldBackLaterXray(VOL1, 0).file, VOL2, "and the search still offers the next book")
    local sources = XrayMerge.seedSources(VOL3, features, nil, nil)
    TestRunner:eq(#sources, 1, "the carried list keeps its source")
    TestRunner:eq(sources[1] and sources[1].file, VOL2)
    local held = ActionCache.heldBackLaterFiles(VOL1)
    TestRunner:ok(held[VOL2] and held[VOL3], "both later books are held back from unread vol 1")
    open[VOL1] = true
    held = ActionCache.heldBackLaterFiles(VOL1)
    TestRunner:eq(held[VOL2], nil, "vol 1 read: vol 2 opens")
    TestRunner:ok(held[VOL3], "vol 3 is still behind unread vol 2")
    BookGroups.remove(list.id)
    ActionCache.setLookupChainResolver(nil)
end)

TestRunner:test("heldBackLaterFiles asks every series the book is in, not the first group alone (B419)", function()
    ActionCache.setLookupChainResolver(function(_file) return false end)
    -- another series above, which has vol 1 and a book of its own
    local other = BookGroups.create("Another series")
    BookGroups.addBook(other.id, VOL1); BookGroups.addBook(other.id, TMP_ROOT .. "/own.epub")
    BookGroups.moveGroupTo(other.id, 1)
    local held = ActionCache.heldBackLaterFiles(VOL1)
    TestRunner:ok(held[VOL2] and held[VOL3], "the second series' later books are held back too")
    -- a project above: it shares both ways, and the series still says what is later
    BookGroups.setKind(other.id, BookGroups.KIND_PROJECT)
    BookGroups.addBook(other.id, VOL2)
    held = ActionCache.heldBackLaterFiles(VOL1)
    TestRunner:ok(held[VOL2] and held[VOL3], "a project above the series does not open them either")
    -- a series above that tells two of the books the other way round decides for those two
    BookGroups.setKind(other.id, BookGroups.KIND_SERIES)
    BookGroups.setOrder(other.id, { VOL2, VOL1 })
    held = ActionCache.heldBackLaterFiles(VOL1)
    TestRunner:eq(held[VOL2], nil, "vol 2 comes before vol 1 there: not later")
    TestRunner:ok(held[VOL3], "vol 3 is in the second series alone")
    BookGroups.remove(other.id)
    ActionCache.setLookupChainResolver(nil)
end)

-- A guide to the three volumes, in one project with them: it has a line of
-- vol 3 on an entry of its own and on a row it carries from vol 2, and a row
-- from vol 3 that says only the title
local GUIDE = TMP_ROOT .. "/guide.epub"
os.execute(string.format("mkdir -p %q", GUIDE .. ".sdr"))
local GUIDE_JSON = '{"characters":[{"name":"Zara Flint","description":"As the guide has her.","background":['
    .. '{"source":"Volume One","text":"Dives.","file":"' .. VOL1 .. '"},{"source":"Volume Three","text":"Buried inland.","file":"' .. VOL3 .. '"}]}],'
    .. '"__dormant":[{"name":"Petra Lund","category":"characters","description":"Keeps the inn.","source":"Volume Two","file":"' .. VOL2 .. '",'
    .. '"background":[{"source":"Volume Three","text":"Moved inland.","file":"' .. VOL3 .. '"}]},'
    .. '{"name":"Mira Voss","category":"characters","description":"Minds the orchard.","source":"vol3"}]}'
local function plantGuide()
    assert(ActionCache.set(GUIDE, "xray", GUIDE_JSON, 1.0, { model = "m", used_book_text = true }))
    assert(ActionCache.setXrayCache(GUIDE, GUIDE_JSON, 1.0, { model = "m", used_book_text = true }))
end
local function projectWithGuide()
    plantGuide()
    local project = BookGroups.create("All of it")
    BookGroups.setKind(project.id, BookGroups.KIND_PROJECT)
    for _idx, p in ipairs({ VOL1, GUIDE, VOL2, VOL3 }) do BookGroups.addBook(project.id, p) end
    return BookGroups.byId(project.id)
end
local function filesOf(list)
    local out = {}
    for i, g in ipairs(list) do out[i] = g.file:match("([^/]+)%.epub$") end
    return table.concat(out, " ")
end

TestRunner:test("a later volume waits inside a project too, with all it gave to the other books there; one reveal opens both (B419)", function()
    local open = {}
    ActionCache.setLookupChainResolver(function(file) return open[file] == true end)
    local project = projectWithGuide()
    -- What the guide says, as each look has it: its entry with its lines' books, its rows with theirs
    local function told(list)
        for _idx, g in ipairs(list) do
            if g.file == GUIDE then
                local out = {}
                for _j, key in ipairs({ "characters", XrayParser.DORMANT_KEY }) do
                    for _k, it in ipairs(g.data[key] or {}) do
                        local lines = {}
                        for l, line in ipairs(it.background or {}) do lines[l] = line.source end
                        out[#out + 1] = it.name .. "(" .. table.concat(lines, ", ") .. ")"
                    end
                end
                return table.concat(out, " ")
            end
        end
    end
    local list, stamp = ActionCache.groupXrays(VOL1)
    TestRunner:eq(filesOf(list), "guide", "vol 1 unread: the project does not open the later volumes")
    TestRunner:eq(list[1].direction, nil)
    TestRunner:eq(told(list), "Zara Flint(Volume One)", "nor by what they gave to the guide")
    TestRunner:ok(ActionCache.groupXrays(VOL1)[1].data == list[1].data, "made once while the same books wait")
    TestRunner:eq(ActionCache.heldBackLaterXrays(VOL1), 2)
    TestRunner:eq(filesOf(ActionCache.groupXrays(VOL1, { group = project })), "guide", "the project's own page the same")
    TestRunner:eq(filesOf(ActionCache.groupXrays(VOL1, { group = group })), "", "the series' page has nothing yet")
    -- One confirm: vol 2, and what it gave
    TestRunner:eq(ActionCache.nextHeldBackLaterXray(VOL1, 0).file, VOL2)
    list = ActionCache.groupXrays(VOL1, { reveal = 1 })
    TestRunner:eq(filesOf(list), "guide vol2")
    TestRunner:eq(told(list), "Zara Flint(Volume One) Petra Lund()", "vol 3's line and row still wait")
    TestRunner:eq(tostring(list[1].revealed) .. " " .. tostring(list[2].revealed), "nil true")
    -- Read: everything
    open[VOL1], open[VOL2] = true, true
    local all, stamp2 = ActionCache.groupXrays(VOL1)
    TestRunner:eq(filesOf(all), "guide vol2 vol3")
    TestRunner:eq(told(all), "Zara Flint(Volume One, Volume Three) Petra Lund(Volume Three) Mira Voss()")
    TestRunner:ok(all[1].data == ActionCache.parsedXrayFor(GUIDE).data, "the parse itself, which no look has changed")
    TestRunner:ok(stamp ~= stamp2, "and the name index follows")
    -- From vol 2, and from the guide, which comes before and after nobody
    open = {}
    list = ActionCache.groupXrays(VOL2)
    TestRunner:eq(filesOf(list), "vol1 guide", "the series' earlier book first")
    TestRunner:eq(told(list), "Zara Flint(Volume One) Petra Lund()")
    list = ActionCache.groupXrays(GUIDE)
    TestRunner:eq(filesOf(list), "vol1 vol2 vol3", "a book in the project alone reads them all")
    TestRunner:eq(ActionCache.heldBackLaterXrays(GUIDE), 0)
    BookGroups.remove(project.id)
    ActionCache.setLookupChainResolver(nil)
end)

TestRunner:test("the carried list is filled by every project and by the series, whichever stands first; nothing from a later volume (B419)", function()
    local XrayMerge = require("koassistant.xray.xray_merge")
    local features = { enable_book_text_extraction = true }
    local project = projectWithGuide()
    local function sources(file) return filesOf(XrayMerge.seedSources(file, features, nil, nil)) end
    TestRunner:eq(sources(VOL3), "guide vol1 vol2",
        "a volume the project holds too is read first hand; the series' nearest earlier book last: its row stands")
    TestRunner:eq(sources(VOL2), "guide vol1")
    TestRunner:eq(sources(VOL1), "guide", "no later volume")
    TestRunner:eq(sources(GUIDE), "vol1 vol2 vol3", "in the project alone: every other book")
    BookGroups.moveGroupTo(project.id, 1)
    TestRunner:eq(sources(VOL3), "guide vol1 vol2", "the project first in the list changes nothing")
    -- A second project adds its books, a book of both counts once
    local ATLAS = TMP_ROOT .. "/atlas.epub"
    os.execute(string.format("mkdir -p %q", ATLAS .. ".sdr"))
    local js = '{"characters":[{"name":"Dell","description":"Draws the coast."}]}'
    assert(ActionCache.set(ATLAS, "xray", js, 1.0, { model = "m", used_book_text = true }))
    assert(ActionCache.setXrayCache(ATLAS, js, 1.0, { model = "m", used_book_text = true }))
    local second = BookGroups.create("Maps")
    BookGroups.setKind(second.id, BookGroups.KIND_PROJECT)
    for _idx, p in ipairs({ GUIDE, ATLAS, VOL3 }) do BookGroups.addBook(second.id, p) end
    TestRunner:eq(sources(VOL3), "guide atlas vol1 vol2")
    -- The lists as a refresh of the project leaves them
    local function rows(file)
        local out = {}
        for i, stub in ipairs(XrayParser.parse(ActionCache.getXrayCache(file).result)[XrayParser.DORMANT_KEY] or {}) do
            out[i] = stub.name .. ":" .. tostring(stub.file and stub.file:match("([^/]+)%.epub$"))
        end
        table.sort(out)
        return table.concat(out, " ")
    end
    TestRunner:ok((XrayMerge.reseedGroup(BookGroups.byId(project.id), features, nil, nil)) >= 3)
    TestRunner:eq(rows(VOL1), "", "vol 1 holds nobody of the later volumes, not even through the guide")
    TestRunner:eq(rows(VOL3), "Dell:atlas Petra Lund:vol2 Wick:vol1 Zara Flint:vol1 salt road:vol2",
        "each from the book it is of, the series before the guide")
    -- (vol 1 came before the guide in that run: what the guide has from the
    -- second project reaches it with the next one)
    XrayMerge.reseedGroup(BookGroups.byId(project.id), features, nil, nil)
    TestRunner:eq(rows(VOL1), "Dell:atlas")
    TestRunner:eq((XrayMerge.reseedGroup(BookGroups.byId(project.id), features, nil, nil)), 0, "and then nothing is written")
    -- (the X-Rays of the project's four books and the atlas: each parsed once, whoever reads them)
    local parses, parse = 0, XrayParser.parse
    XrayParser.parse = function(...) parses = parses + 1 return parse(...) end
    local ok, written = pcall(XrayMerge.reseedGroup, BookGroups.byId(project.id), features, nil, nil)
    XrayParser.parse = parse
    TestRunner:ok(ok, tostring(written))
    TestRunner:eq(parses, 5, "one parse a book")
    BookGroups.remove(second.id)
    BookGroups.remove(project.id)
end)

TestRunner:test("alsoInGroup: active entries in the allowed books only; stubs never; later books as the chain allows", function()
    local open = {}
    ActionCache.setLookupChainResolver(function(file) return open[file] == true end)
    local also = ActionCache.alsoInGroup(VOL3, { "Petra Lund" }, "characters")
    TestRunner:eq(#also, 1, "earlier book's entry found from vol 3")
    TestRunner:eq(also[1].file, VOL2)
    TestRunner:eq(also[1].direction, "earlier")
    TestRunner:eq(also[1].item.name, "Petra Lund")
    TestRunner:ok(type(also[1].entry) == "table" and also[1].entry.result ~= nil,
        "with that book's X-Ray as saved: what it was made from decides where its words may go (B1027)")
    TestRunner:eq(#ActionCache.alsoInGroup(VOL3, { "Wick" }, "characters"), 0, "a carried stub is not an entry")
    TestRunner:eq(#ActionCache.alsoInGroup(VOL3, { "Mira Voss" }, "characters"), 0, "only in this book")
    TestRunner:eq(#ActionCache.alsoInGroup(VOL1, { "Petra Lund" }, "characters"), 0,
        "unread vol 1: the later book's entry is hidden, existence included")
    open[VOL1] = true
    also = ActionCache.alsoInGroup(VOL1, { "Petra Lund" }, "characters")
    TestRunner:eq(#also, 1, "vol 1 read: vol 2 answers")
    TestRunner:eq(also[1].direction, "later")
    TestRunner:eq(#ActionCache.alsoInGroup(VOL1, { "Mira Voss" }, "characters"), 0, "vol 3 still behind unread vol 2")
    open[VOL2] = true
    TestRunner:eq(#ActionCache.alsoInGroup(VOL1, { "Mira Voss" }, "characters"), 1, "both read: vol 3 answers")
    TestRunner:eq(#ActionCache.alsoInGroup(VOL1, {}, "characters"), 0, "no handles, no walk")
end)

TestRunner:test("alsoInGroup: nothing where two there fit alike, nor of the one the reader keeps apart (B580, B1026)", function()
    local V1, V2 = TMP_ROOT .. "/kept1.epub", TMP_ROOT .. "/kept2.epub"
    for _idx, doc in ipairs({ V1, V2 }) do os.execute(string.format("mkdir -p %q", doc .. ".sdr")) end
    local meta = { model = "m", used_book_text = true }
    local function plant(file, json)
        assert(ActionCache.set(file, "xray", json, 0.5, meta))
        assert(ActionCache.setXrayCache(file, json, 0.5, meta))
    end
    plant(V1, '{"characters":[{"name":"Captain Voss","aliases":["Elias Marsh","Commander Marsh"],"description":"Drowned."},'
        .. '{"name":"The Cabin Boy","aliases":["Elias Marsh","Commander Marsh"],"description":"Mocked with that name."}]}')
    plant(V2, '{"characters":[{"name":"Elias Marsh","aliases":["the Captain"],"description":"Commands the ferry."}]}')
    local series = BookGroups.create("Kept apart")
    BookGroups.addBook(series.id, V1); BookGroups.addBook(series.id, V2)
    local names = { "Elias Marsh", "the Captain" }
    local function said()
        local out = {}
        for _idx, b in ipairs(ActionCache.alsoInGroup(V2, names, "characters")) do out[#out + 1] = b.item.name end
        return table.concat(out, ", ")
    end
    TestRunner:eq(said(), "", "two there go by his name: which of them he is, nobody knows")
    ActionCache.addNeverMergePair(V2, "Captain Voss", "Elias Marsh")
    TestRunner:eq(said(), "The Cabin Boy", "kept apart from the one: the other")
    local hit = XrayCard.resolve(V2, "Elias Marsh", { position = 0.5 })
    TestRunner:eq(hit and hit.also_in and hit.also_in[1].item.name, "The Cabin Boy", "and on the card")
    -- an update gives him a new main name: the pair goes along
    plant(V2, '{"characters":[{"name":"Commander Marsh","aliases":["Elias Marsh","the Captain"]}]}')
    names = { "Commander Marsh", "Elias Marsh", "the Captain" }
    TestRunner:eq(said(), "The Cabin Boy")
    plant(V1, '{"characters":[{"name":"Captain Voss","aliases":["Commander Marsh"],"description":"Drowned."}]}')
    TestRunner:eq(said(), "", "nobody else there: nothing is said")
    BookGroups.remove(series.id)
end)

TestRunner:test("alsoInGroup: of two who share a name, each has what the other book says of him (B1033)", function()
    local V1, V2 = TMP_ROOT .. "/two1.epub", TMP_ROOT .. "/two2.epub"
    for _idx, doc in ipairs({ V1, V2 }) do os.execute(string.format("mkdir -p %q", doc .. ".sdr")) end
    local meta = { model = "m", used_book_text = true }
    local function plant(file, json)
        assert(ActionCache.set(file, "xray", json, 0.5, meta))
        assert(ActionCache.setXrayCache(file, json, 0.5, meta))
    end
    local venn = '{"name":"Tobias Voss","aliases":["the Captain"],"description":"Lost the ferry."}'
    local marsh = '{"name":"Elias Marsh","aliases":["the Captain"],"description":"Learned to row."}'
    plant(V1, '{"characters":[' .. venn .. "," .. marsh .. "]}")
    plant(V2, '{"characters":[' .. marsh .. "," .. venn .. "]}")
    local series = BookGroups.create("Two captains")
    BookGroups.addBook(series.id, V1); BookGroups.addBook(series.id, V2)
    local function said(...)
        local out = {}
        for _idx, b in ipairs(ActionCache.alsoInGroup(V2, { ... }, "characters")) do out[#out + 1] = b.item.name end
        return table.concat(out, ", ")
    end
    TestRunner:eq(said("Elias Marsh", "the Captain"), "Elias Marsh", "not the captain who stands above him there")
    TestRunner:eq(said("Tobias Voss", "the Captain"), "Tobias Voss")
    -- The earlier book knows one of the two alone
    plant(V1, '{"characters":[' .. venn .. "]}")
    TestRunner:eq(said("Elias Marsh", "the Captain"), "", "its only captain is the other man of this book")
    TestRunner:eq(said("Tobias Voss", "the Captain"), "Tobias Voss")
    local hit = XrayCard.resolve(V2, "Elias Marsh", { position = 0.5 })
    TestRunner:ok(hit and hit.also_in == nil, "nor on his card")
    -- Nobody here is that captain by a name of his own: the shared one says nothing (B1026)
    plant(V2, '{"characters":[' .. marsh .. "]}")
    TestRunner:eq(said("Elias Marsh", "the Captain"), "")
    BookGroups.remove(series.id)
end)

TestRunner:test("card: a live hit carries also_in as far as the chain reaches", function()
    local open = {}
    ActionCache.setLookupChainResolver(function(file) return open[file] == true end)
    -- vol 1 now also knows the orchard girl, so the same name is active in two volumes
    local vol1_two = '{"characters":[{"name":"Zara Flint","description":"Dives for bells and never says who pays."},'
        .. '{"name":"Mira Voss","description":"A girl seen once at the orchard gate."}]}'
    assert(ActionCache.set(VOL1, "xray", vol1_two, 0.5, { model = "m", used_book_text = true }))
    assert(ActionCache.setXrayCache(VOL1, vol1_two, 0.5, { model = "m", used_book_text = true }))
    local hit = XrayCard.resolve(VOL3, "Mira Voss", { position = 0.5 })
    TestRunner:eq(hit and hit.source, "live", "vol 3's own entry")
    TestRunner:eq(hit.also_in and #hit.also_in, 1, "the earlier book's entry rides")
    TestRunner:eq(hit.also_in[1].file, VOL1)
    TestRunner:eq(hit.also_in[1].direction, "earlier")
    hit = XrayCard.resolve(VOL1, "Mira Voss", { position = 0.5 })
    TestRunner:eq(hit and hit.source, "live", "vol 1's own entry")
    TestRunner:eq(hit.also_in, nil, "unread vol 1: nothing about later books, not even that one exists")
    open[VOL1] = true
    open[VOL2] = true
    hit = XrayCard.resolve(VOL1, "Mira Voss", { position = 0.5 })
    TestRunner:eq(hit.also_in and #hit.also_in, 1, "both read: the later book's entry rides")
    TestRunner:eq(hit.also_in[1].file, VOL3)
    TestRunner:eq(hit.also_in[1].direction, "later")
end)

-- ---------------------------------------------------------------- cleanup
BookGroups.remove(group.id)
os.execute(string.format("rm -rf %q", TMP_ROOT))
TestRunner:suite("S4 device round — project seeding between typeless nonfiction X-Rays")

TestRunner:test("reseedGroup carries between nonfiction members that declare no type", function()
    local XrayMerge = require("koassistant.xray.xray_merge")
    local PA = TMP_ROOT .. "/proj_a.epub"
    local PB = TMP_ROOT .. "/proj_b.epub"
    for _idx, doc in ipairs({ PA, PB }) do
        os.execute(string.format("mkdir -p %q", doc .. ".sdr"))
    end
    -- No "type" field and an empty locations list, like the mock project pair
    -- on device: the shared key used to make both read as fiction, with every
    -- real category empty and nothing to carry
    local A_JSON = '{"key_figures":[{"name":"Maren Kessler","role":"Marine ecologist","description":"Coined the term."}],'
        .. '"locations":[],"arguments":[{"name":"Commons outlast owners","description":"Deeds do not."}],'
        .. '"terminology":[{"term":"slack water","definition":"The pause between tides."}]}'
    local B_JSON = '{"key_figures":[{"name":"Ivo Larsen","role":"Harbor historian","description":"Writes the ledgers."}],'
        .. '"locations":[],"terminology":[{"term":"salt road","definition":"A low-tide cart route."}],'
        .. '"__dormant":[{"name":"Maren Kessler","category":"key_figures","description":"Coined the term.",'
        .. '"source":"Project A","file":"' .. PA .. '"}]}'
    TestRunner:eq(XrayParser.parse(A_JSON).type, "nonfiction", "typeless nonfiction JSON infers nonfiction")
    for _idx, pair in ipairs({ { PA, A_JSON }, { PB, B_JSON } }) do
        assert(ActionCache.set(pair[1], "xray", pair[2], 1.0, { model = "m", used_book_text = true }))
        assert(ActionCache.setXrayCache(pair[1], pair[2], 1.0, { model = "m", used_book_text = true }))
    end
    local pgroup = BookGroups.create("Pred Project Test")
    BookGroups.addBook(pgroup.id, PA)
    BookGroups.addBook(pgroup.id, PB)
    BookGroups.setKind(pgroup.id, BookGroups.KIND_PROJECT)
    pgroup = BookGroups.byId(pgroup.id)
    local features = { enable_book_text_extraction = true }
    local written, checked = XrayMerge.reseedGroup(pgroup, features, nil, nil)
    TestRunner:eq(checked, 2, "both members have a source")
    TestRunner:eq(written, 2, "both carried lists change")
    local a = XrayParser.parse(ActionCache.getXrayCache(PA).result)
    TestRunner:ok(XrayParser.findDormantByIdentity(a, { "salt road" }), "A carries B's term")
    TestRunner:eq(XrayParser.findDormantByIdentity(a, { "Maren Kessler" }), nil,
        "B's stub of A's own figure never rides back into A")
    local b = XrayParser.parse(ActionCache.getXrayCache(PB).result)
    TestRunner:ok(XrayParser.findDormantByIdentity(b, { "Commons outlast owners" }), "B carries A's argument")
    TestRunner:eq(XrayParser.findDormantByIdentity(b, { "Maren Kessler" }).role, "Marine ecologist",
        "the existing stub gained the role")
    TestRunner:eq(XrayMerge.reseedGroup(pgroup, features, nil, nil), 0, "idempotent")
end)

TestRunner:suite("the sweep of 2026-11-06: a stub gains the source's later aliases; the memo holds a whole group")

TestRunner:test("a carried row seeded without aliases takes the ones a re-seed brings", function()
    local XrayMerge = require("koassistant.xray.xray_merge")
    local json = require("json")
    local DK = XrayParser.DORMANT_KEY
    local function src(aliases)
        return XrayParser.parse(json.encode({ type = "fiction", characters = {
            { name = "Zed Quill", aliases = aliases, description = "a person", role = "lead" } } }))
    end
    local function find(base)
        for _i, st in ipairs(base[DK] or {}) do if st.name == "Zed Quill" then return st end end
    end
    local base = XrayParser.parse(json.encode({ type = "fiction", characters = { { name = "Other One", description = "x" } } }))
    XrayMerge.populateDormant(base, nil, src(nil), "Src", TMP_ROOT .. "/s.epub", "Tgt", TMP_ROOT .. "/t.epub")
    TestRunner:eq(find(base) and find(base).aliases, nil, "seeded without aliases")
    local _added, refreshed = XrayMerge.populateDormant(base, nil, src({ "Zed" }), "Src", TMP_ROOT .. "/s.epub", "Tgt", TMP_ROOT .. "/t.epub")
    local st = find(base)
    TestRunner:eq(st and st.aliases and table.concat(st.aliases, ","), "Zed", "the re-seed's alias is held")
    TestRunner:ok((refreshed or 0) >= 1, "counted as refreshed")
end)

TestRunner:test("thirteen or more earlier books: two walks parse each book once", function()
    local g2 = BookGroups.create("Memo Floor Series")
    local files = {}
    local NB = 14
    for i = 1, NB + 1 do
        local f = TMP_ROOT .. "/memo" .. i .. ".epub"
        os.execute(string.format("mkdir -p %q", f .. ".sdr"))
        files[i] = f
        BookGroups.addBook(g2.id, f)
        if i <= NB then
            local js = '{"characters":[{"name":"Name' .. i .. ' Person","description":"d"}]}'
            assert(ActionCache.set(f, "xray", js, 1.0, { model = "m", used_book_text = true }))
            assert(ActionCache.setXrayCache(f, js, 1.0, { model = "m", used_book_text = true }))
        end
    end
    local open = files[NB + 1]
    local parses = 0
    local orig = XrayParser.parse
    XrayParser.parse = function(...) parses = parses + 1 return orig(...) end
    local first = ActionCache.groupXrays(open)
    ActionCache.groupXrays(open)
    ActionCache.groupXrays(open)
    XrayParser.parse = orig
    TestRunner:eq(#first, NB, "every earlier book listed")
    TestRunner:eq(parses, NB, "parsed once each over three walks (the memo was wiped at 12 before)")
end)

package.loaded["luasettings"] = prior_luasettings
package.loaded["koassistant.books.book_groups"] = nil
package.loaded["koassistant.artifacts.action_cache"] = nil

print("")
print(string.rep("-", 50))
print(string.format("  Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
