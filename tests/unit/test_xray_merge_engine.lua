--[[
Unit tests: X-Ray merge engine pure halves (koassistant/xray/xray_merge.lua)
— xray_ecosystem_plan.md §6 slice 3. (test_xray_merge.lua covers the PARSER's
programmatic merge; this file covers the ENGINE: prompts, unions, scope, gate.)

Prompt builders (coverage-tagged inputs block, complete + delta contracts),
input-metadata union, combined-section scope, consent gate. Execution/UI are
device territory.

Run: lua tests/unit/test_xray_merge_engine.lua  (auto-discovered by run_tests.lua --unit)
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

-- sectionKeyFor lazily requires koassistant_action_cache (for the section
-- prefix constant) — give it the same minimal mocks the disk-round-trip
-- test files use
_G.G_reader_settings = _G.G_reader_settings or {
    _store = {},
    readSetting = function(self, key, default)
        local v = self._store[key]
        if v == nil then return default end
        return v
    end,
    saveSetting = function(self, key, value) self._store[key] = value end,
    flush = function() end,
}
package.loaded["docsettings"] = package.loaded["docsettings"] or {
    getSidecarDir = function(_self, _doc_path, _force) return "/tmp" end,
    isHashLocationEnabled = function() return false end,
}
package.loaded["util"] = package.loaded["util"] or {
    makePath = function() end,
}
package.loaded["luasettings"] = package.loaded["luasettings"] or {
    open = function() return { readSetting = function() return nil end, close = function() end } end,
}

local XrayMerge = require("koassistant.xray.xray_merge")
local TestRunner = require("test_runner"):new()

print("Running: test_xray_merge_engine")
print("")
print("  [inputs block + prompt builders]")

local SECTIONS = {
    { key = "_xray_section:Ch. 1", label = "Ch. 1",
      data = { result = '{"characters":[{"name":"Jack","description":"a caretaker"}]}',
               scope_page_summary = "pp 1–20", scope_start_page = 1, scope_end_page = 20,
               used_book_text = true, used_highlights = false } },
    { key = "_xray_section:Ch. 3", label = "Ch. 3",
      data = { result = '{"characters":[{"name":"Jack","description":"unraveling"}]}',
               scope_page_summary = "pp 61–80", scope_start_page = 61, scope_end_page = 80,
               used_book_text = true } },
}

TestRunner:test("buildInputsBlock: reading order, coverage tags, raw JSON embedded", function()
    local block = XrayMerge.buildInputsBlock(SECTIONS)
    local pos1 = block:find('Section 1 — "Ch. 1" (pp 1–20):', 1, true)
    local pos2 = block:find('Section 2 — "Ch. 3" (pp 61–80):', 1, true)
    TestRunner:assertTrue(pos1 ~= nil, "section 1 header with coverage tag")
    TestRunner:assertTrue(pos2 ~= nil and pos2 > pos1, "section 2 follows in order")
    TestRunner:assertTrue(block:find('"a caretaker"', 1, true) ~= nil, "JSON embedded verbatim")
end)

TestRunner:test("complete prompt: count filled, JSON rides the sentinel PAYLOAD not the prompt", function()
    local p, payload = XrayMerge.buildCompletePrompt(SECTIONS)
    TestRunner:assertTrue(p:find("Merge these 2 section X-Rays", 1, true) ~= nil, "count filled")
    TestRunner:assertTrue(p:find("{title}", 1, true) ~= nil, "identity stays a standard placeholder")
    TestRunner:assertTrue(p:find("@@KOA_MERGE_INPUTS@@", 1, true) ~= nil,
        "inputs ride the sentinel token")
    -- WIRE-SAFETY INVARIANT: artifact JSON must never be in action.prompt
    TestRunner:assertTrue(p:find("a caretaker", 1, true) == nil, "no JSON in the prompt itself")
    TestRunner:assertTrue(payload.inputs:find('"a caretaker"', 1, true) ~= nil, "JSON in the payload")
    TestRunner:assertTrue(p:find("appears exactly ONCE", 1, true) ~= nil, "dedup contract")
    TestRunner:assertTrue(p:find("from the LAST section only", 1, true) ~= nil, "singleton rule")
    TestRunner:assertTrue(p:find("Output ONLY valid JSON", 1, true) ~= nil, "JSON-only contract")
    TestRunner:assertTrue(p:find("%COUNT%", 1, true) == nil, "no unfilled markers")
end)

TestRunner:test("delta prompt: sentinels carry main/index; coverage filled; contract lines present", function()
    local main_entry = { result = '{"characters":[{"name":"Jack","description":"main v1"}]}',
        progress_decimal = 0.42 }
    local p, payload = XrayMerge.buildDeltaPrompt(SECTIONS, main_entry, "Characters: Jack")
    TestRunner:assertTrue(p:find("covers up to 42% of the book", 1, true) ~= nil, "coverage filled in prompt")
    TestRunner:assertTrue(p:find("@@KOA_MERGE_MAIN@@", 1, true) ~= nil
        and p:find("@@KOA_MERGE_INDEX@@", 1, true) ~= nil
        and p:find("@@KOA_MERGE_INPUTS@@", 1, true) ~= nil, "all sentinels present in prompt")
    TestRunner:assertTrue(p:find("main v1", 1, true) == nil, "no JSON in the prompt itself")
    TestRunner:assertEqual(payload.main, main_entry.result, "main JSON in payload")
    TestRunner:assertEqual(payload.index, "Characters: Jack", "entity index in payload")
    TestRunner:assertTrue(p:find("ONLY the new or changed entries", 1, true) ~= nil, "delta contract")
    TestRunner:assertTrue(p:find("ONLY if the sections extend past", 1, true) ~= nil,
        "singleton regression guard (current_state not forced)")
    TestRunner:assertTrue(p:find("may OVERLAP", 1, true) ~= nil, "overlap guidance")
end)

TestRunner:test("injectPayload: post-build injection, framing, single-pass safety", function()
    local built = "[Context]\nBook: \"T\"\n\n[Request]\nPrevious:\n@@KOA_MERGE_MAIN@@\n\n@@KOA_MERGE_INDEX@@\n\nSections:\n@@KOA_MERGE_INPUTS@@"
    local out = XrayMerge.injectPayload(built, {
        -- hostile content: placeholder literals AND a sentinel token inside the JSON
        main = '{"c":[{"name":"Ada","description":"In context, Ada uses {title} and @@KOA_MERGE_INPUTS@@"}]}',
        index = "Characters: Ada",
        inputs = 'Section 1 — "Ch. 1":\n{"c":[]}',
    })
    TestRunner:assertTrue(out:find("In context, Ada uses {title}", 1, true) ~= nil,
        "hostile JSON survives verbatim (nothing rescans after injection)")
    TestRunner:assertTrue(out:find("Existing entities in previous analysis:\nCharacters: Ada", 1, true) ~= nil,
        "index framed like the update path")
    -- The token INSIDE the main payload must not be re-replaced by the inputs pass
    local first_inputs = out:find('Section 1 — "Ch. 1"', 1, true)
    local token_in_main = out:find("@@KOA_MERGE_INPUTS@@", 1, true)
    TestRunner:assertTrue(token_in_main ~= nil, "token inside injected content left alone (single pass)")
    TestRunner:assertTrue(first_inputs ~= nil, "real token replaced with inputs")
    local out_empty = XrayMerge.injectPayload("A @@KOA_MERGE_INDEX@@ B", { index = "" })
    TestRunner:assertEqual(out_empty, "A  B", "empty index → empty block")
end)


TestRunner:test("coversWholeBook: the complete track or a main at 100% (B518)", function()
    TestRunner:assertTrue(XrayMerge.coversWholeBook({ full_document = true }), "the complete track")
    TestRunner:assertTrue(XrayMerge.coversWholeBook({ progress_decimal = 1.0 }), "100% reached")
    TestRunner:assertTrue(XrayMerge.coversWholeBook({ progress_decimal = "1" }), "a string 1")
    TestRunner:assertFalse(XrayMerge.coversWholeBook({ progress_decimal = 0.98 }), "98%")
    TestRunner:assertFalse(XrayMerge.coversWholeBook({}), "no claim")
    TestRunner:assertFalse(XrayMerge.coversWholeBook(nil), "no main")
end)
TestRunner:test("coverage phrasing: percent, full-document, unknown bases", function()
    TestRunner:assertEqual(XrayMerge.coveragePhrase({ progress_decimal = 0.42 }),
        "42% of the book", "percent phrasing")
    TestRunner:assertEqual(XrayMerge.coveragePhrase({ full_document = true }),
        "the entire book", "full-document phrasing")
    TestRunner:assertEqual(XrayMerge.coveragePhrase({}),
        "an earlier reading position", "unknown phrasing")
end)

TestRunner:test("sectionKeyFor: sanitized like the manual section writer", function()
    local key = XrayMerge.sectionKeyFor("Ch 3: The Fall")
    TestRunner:assertTrue(key:find(":", 15, true) == nil or key:sub(1, 14) == "_xray_section:",
        "no colons beyond the prefix separator")
    TestRunner:assertEqual(key, "_xray_section:Ch 3- The Fall", "colon replaced (manual-writer parity)")
    local long = string.rep("x", 200)
    TestRunner:assertTrue(#XrayMerge.sectionKeyFor(long) <= #"_xray_section:" + 80, "80-char cap")
end)

print("")
print("  [metadata union + combined scope + consent]")

TestRunner:test("unionInputMeta: any true wins; nil beats explicit false (conservative)", function()
    local u = XrayMerge.unionInputMeta({
        { used_book_text = true, used_highlights = false },
        { used_book_text = false },  -- highlights nil here
    })
    TestRunner:assertEqual(u.used_book_text, true, "any true -> true")
    TestRunner:assertEqual(u.used_highlights, nil, "nil (legacy/unknown) survives over false")
    local u2 = XrayMerge.unionInputMeta({
        { used_book_text = false, used_highlights = false },
        { used_book_text = false, used_highlights = false },
    })
    TestRunner:assertEqual(u2.used_book_text, false, "all explicit false -> false")
end)

TestRunner:test("combinedScope: union range, composite label, xpointers from ends", function()
    local secs = {
        { label = "Ch. 1", data = { scope_start_page = 1, scope_end_page = 20,
            scope_start_xpointer = "xp-start", scope_end_xpointer = "xp-mid" } },
        { label = "Ch. 3", data = { scope_start_page = 61, scope_end_page = 80,
            scope_start_xpointer = "xp-mid2", scope_end_xpointer = "xp-end" } },
    }
    local scope = XrayMerge.combinedScope(secs)
    TestRunner:assertEqual(scope.label, "Ch. 1 – Ch. 3", "composite label (range-picker precedent)")
    TestRunner:assertEqual(scope.start_page, 1, "start from first")
    TestRunner:assertEqual(scope.end_page, 80, "end from last")
    TestRunner:assertEqual(scope.start_xpointer, "xp-start", "start xpointer from first")
    TestRunner:assertEqual(scope.end_xpointer, "xp-end", "end xpointer from last")
    TestRunner:assertTrue(scope.page_summary ~= nil, "page summary built")
    TestRunner:assertEqual(XrayMerge.combinedScope({ secs[1] }).label, "Ch. 1", "single input keeps its label")
end)

TestRunner:test("consentOk: text-derived inputs gate on extraction consent + trusted bypass", function()
    local text_inputs = { { used_book_text = true } }
    TestRunner:assertEqual(XrayMerge.consentOk(text_inputs, { enable_book_text_extraction = true }, "openai"),
        true, "consent on -> allowed")
    TestRunner:assertEqual(XrayMerge.consentOk(text_inputs, {}, "openai"),
        false, "consent off -> blocked")
    TestRunner:assertEqual(XrayMerge.consentOk(text_inputs,
        { trusted_providers = { "openai" } }, "openai"), true, "trusted provider bypasses")
    TestRunner:assertEqual(XrayMerge.consentOk({ { used_book_text = nil } }, {}, "openai"),
        false, "nil/legacy flag treated as text-derived (conservative)")
    TestRunner:assertEqual(XrayMerge.consentOk({ { used_book_text = false } }, {}, "openai"),
        true, "explicit non-text inputs need no consent")
end)

print("")
print("  [cross-book merge (item 43, #90 v1)]")

local function has(haystack, needle)
    return type(haystack) == "string" and haystack:find(needle, 1, true) ~= nil
end

TestRunner:test("buildCrossBookInputsBlock labels by book, carries the JSON", function()
    local block = XrayMerge.buildCrossBookInputsBlock({
        title = "First Book", author = "A. Author",
        entry = { result = '{"characters": []}' },
    })
    TestRunner:assertTrue(has(block, 'Related book — "First Book" by A. Author:'), "book label")
    TestRunner:assertTrue(has(block, '{"characters": []}'), "carries the JSON")
    local no_author = XrayMerge.buildCrossBookInputsBlock({
        title = "Solo", entry = { result = "{}" } })
    TestRunner:assertTrue(has(no_author, 'Related book — "Solo":'), "author-less label")
end)

TestRunner:test("buildCrossBookPrompt: sentinels present, coverage phrased, no raw braces from data", function()
    local prompt, payload = XrayMerge.buildCrossBookPrompt(
        { result = '{"x":1}', progress_decimal = 0.62 },
        "- Said (character)",
        { { "Said", "Saeed" } },
        { title = "Book One", author = "", entry = { result = '{"y":2}' } })
    TestRunner:assertTrue(has(prompt, "@@KOA_MERGE_MAIN@@"), "main sentinel")
    TestRunner:assertTrue(has(prompt, "@@KOA_MERGE_INDEX@@"), "index sentinel")
    TestRunner:assertTrue(has(prompt, "@@KOA_MERGE_INPUTS@@"), "inputs sentinel")
    TestRunner:assertTrue(has(prompt, "@@KOA_MERGE_NEVER@@"), "never sentinel")
    TestRunner:assertTrue(has(prompt, "62% of the book"), "coverage phrase")
    TestRunner:assertTrue(has(prompt, "{response_language}"), "language named locally (round 29)")
    TestRunner:assertTrue(not has(prompt, '{"y":2}'),
        "artifact JSON rides the payload, never the prompt")
    TestRunner:assertEqual(payload.main, '{"x":1}', "payload main")
    TestRunner:assertTrue(has(payload.inputs, '{"y":2}'), "payload inputs")
    TestRunner:assertTrue(has(XrayMerge.neverLines({ { "Said", "Saeed" } }), "Said"), "never lines")
    -- "Tobin" of another book is not this book's (B1026): said to a merge with
    -- that book; to one of this book's own sections it would part their Tobin
    local pairs_said = { { "Tobin", "tobin" }, { "Mara", "Mara", entries = true }, { "Said", "Saeed" } }
    local _p, across = XrayMerge.buildCrossBookPrompt({ result = "{}" }, "", pairs_said, { title = "One", entry = { result = "{}" } })
    TestRunner:assertEqual(across.never, '- "Tobin" and "tobin"\n- "Mara" and "Mara"\n- "Said" and "Saeed"')
    local _p2, own = XrayMerge.buildDeltaPrompt({}, { result = "{}" }, "", pairs_said)
    TestRunner:assertEqual(own.never, '- "Mara" and "Mara"\n- "Said" and "Saeed"')
    local _p3, whole = XrayMerge.buildCompletePrompt({}, pairs_said)
    TestRunner:assertEqual(whole.never, own.never)
    -- The timeline stays the target book's: the prompt must say so
    TestRunner:assertTrue(has(prompt, "NEVER include them"), "timeline protection")
    -- Item 44: recurring entities ride the mechanical background channel
    TestRunner:assertTrue(has(prompt, "background_updates"), "background_updates contract")
    TestRunner:assertTrue(has(prompt, "NEVER repeat an existing entity"), "no-rewrite rule")
end)

TestRunner:test("appendMergedFrom accumulates and dedups, provenanceString displays", function()
    local led = XrayMerge.appendMergedFrom(nil, { title = "Book One", at = 100 })
    TestRunner:assertEqual(XrayMerge.provenanceString(led), "Book One")
    XrayMerge.appendMergedFrom(led, { title = "Book Two", at = 100 })
    TestRunner:assertEqual(XrayMerge.provenanceString(led), "Book One; Book Two")
    XrayMerge.appendMergedFrom(led, { title = "Book One", at = 200 })
    TestRunner:assertEqual(XrayMerge.provenanceString(led), "Book One; Book Two",
        "exact re-merge does not duplicate")
    TestRunner:assertEqual(#led, 2, "still two records")
    TestRunner:assertEqual(XrayMerge.provenanceString(nil), "", "empty ledger displays empty")
end)

TestRunner:test("appendMergedFrom: same book by FILE dedups across a title change", function()
    local led = XrayMerge.appendMergedFrom(nil,
        { file = "/b/one.epub", title = "Book One", at = 100, source_ts = 50 })
    XrayMerge.appendMergedFrom(led,
        { file = "/b/one.epub", title = "Book One (2nd ed.)", at = 200, source_ts = 150 })
    TestRunner:assertEqual(#led, 1, "file identity wins over the changed title")
    TestRunner:assertEqual(led[1].source_ts, 150, "newer source version recorded")
    TestRunner:assertEqual(led[1].at, 200, "and when we took it")
end)

TestRunner:test("ledgerOf: legacy merged_from_books string reads as title-only records", function()
    local led = XrayMerge.ledgerOf({ merged_from_books = "Vol 1; Vol 2 " })
    TestRunner:assertEqual(#led, 2, "both titles")
    TestRunner:assertEqual(led[1].title, "Vol 1")
    TestRunner:assertEqual(led[2].title, "Vol 2", "trimmed")
    TestRunner:assertTrue(led[1].source_ts == nil, "legacy records carry no version")
    TestRunner:assertEqual(#XrayMerge.ledgerOf(nil), 0, "nil entry safe")
    TestRunner:assertEqual(#XrayMerge.ledgerOf({}), 0, "no provenance = empty ledger")
end)

TestRunner:test("foldStatus: current / stale / unknown / none", function()
    local entry = { merged_from = {
        { file = "/b/one.epub", title = "Vol 1", at = 200, source_ts = 150 },
        { title = "Vol 0" },   -- transitively carried: no version
    } }
    TestRunner:assertEqual(XrayMerge.foldStatus(entry,
        { title = "Vol 1", file = "/b/one.epub", timestamp = 150 }), "current",
        "source unchanged since the fold")
    TestRunner:assertEqual(XrayMerge.foldStatus(entry,
        { title = "Vol 1", file = "/b/one.epub", timestamp = 900 }), "stale",
        "source rebuilt since the fold")
    TestRunner:assertEqual(XrayMerge.foldStatus(entry,
        { title = "Vol 1", file = "/b/one.epub" }), "unknown",
        "caller could not say which version exists now")
    TestRunner:assertEqual(XrayMerge.foldStatus(entry,
        { title = "Vol 0", timestamp = 900 }), "unknown",
        "a record with no version is never called stale")
    TestRunner:assertEqual(XrayMerge.foldStatus(entry,
        { title = "Vol 9", timestamp = 900 }), "none")
    TestRunner:assertEqual(XrayMerge.foldStatus(nil, { title = "Vol 1" }), "none",
        "nil entry safe")
    TestRunner:assertEqual(XrayMerge.foldStatus({ merged_from_books = "Vol 1" },
        { title = "Vol 1", timestamp = 900 }), "unknown",
        "LEGACY entries never read as stale — no silent paid re-folds")
end)

print("")
print("  [cross-book mechanical background (item 44)]")

local BASE_JSON = [[{
  "type": "fiction",
  "characters": [
    {"name": "John Smith", "aliases": ["Johnny"], "role": "Supporting",
     "description": "A farmer's son from the northern village."}
  ],
  "locations": [
    {"name": "Northern Village", "description": "A small farming settlement."}
  ],
  "timeline": [
    {"event": "John arrives", "chapter": "Ch 1"}
  ]
}]]

TestRunner:test("applyBackgroundUpdates: attaches by name or alias, never touches the description", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local data = XrayParser.parse(BASE_JSON)
    local applied, unmatched = XrayMerge.applyBackgroundUpdates(data, {
        { name = "Johnny", background = "Grew up on his father's farm.",
          aliases = { "The Farmer's Son", "Johnny" } },
        { name = "Nobody Known", background = "Should not land." },
    }, "First Book")
    TestRunner:assertEqual(applied, 1, "one applied")
    TestRunner:assertEqual(unmatched, 1, "one unmatched")
    local john = data.characters[1]
    TestRunner:assertEqual(john.description, "A farmer's son from the northern village.",
        "description untouched")
    TestRunner:assertEqual(john.background[1].source, "First Book", "background source")
    TestRunner:assertEqual(john.background[1].text, "Grew up on his father's farm.", "background text")
    local alias_set = table.concat(john.aliases, "|")
    TestRunner:assertTrue(has(alias_set, "The Farmer's Son"), "new alias unioned")
    TestRunner:assertEqual(#john.aliases, 2, "existing alias not duplicated")
end)

TestRunner:test("crossBookTransform: rewrite dropped (aliases salvaged), timeline stripped, new entity lands", function()
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local delta = [[{
      "background_updates": [
        {"name": "John Smith", "background": "Left the farm after the fire."}
      ],
      "characters": [
        {"name": "Johnny", "aliases": ["J.S."], "description": "REWRITE ATTEMPT: teammate of protagonist."},
        {"name": "New Guy", "description": "Carried over from the related book."}
      ],
      "timeline": [
        {"event": "Other book's event", "chapter": "Elsewhere"}
      ]
    }]]
    local parsed, err = WriteBack.parseXrayAnswer(delta, BASE_JSON,
        XrayMerge.crossBookTransform("First Book"))
    TestRunner:assertTrue(parsed ~= nil, "merge parses: " .. tostring(err))
    local john
    for _idx, c in ipairs(parsed.characters) do
        if c.name == "John Smith" then john = c end
    end
    TestRunner:assertEqual(john.description, "A farmer's son from the northern village.",
        "disobedient rewrite must not replace the entry")
    TestRunner:assertEqual(john.background[1].text, "Left the farm after the fire.",
        "background applied")
    TestRunner:assertTrue(has(table.concat(john.aliases, "|"), "J.S."),
        "rewrite's aliases salvaged")
    TestRunner:assertEqual(#parsed.characters, 2, "new entity appended, rewrite dropped")
    TestRunner:assertEqual(parsed.characters[2].name, "New Guy", "carry-over entity lands")
    TestRunner:assertEqual(#parsed.timeline, 1, "related book's events stripped")
    TestRunner:assertEqual(parsed.timeline[1].event, "John arrives", "target timeline intact")
end)

TestRunner:test("re-merging the same book replaces its background instead of duplicating", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local data = XrayParser.parse(BASE_JSON)
    XrayMerge.applyBackgroundUpdates(data,
        { { name = "John Smith", background = "Old text." } }, "First Book")
    XrayMerge.applyBackgroundUpdates(data,
        { { name = "John Smith", background = "Updated text." } }, "First Book")
    XrayMerge.applyBackgroundUpdates(data,
        { { name = "John Smith", background = "Companion note." } }, "Second Book")
    local bg = data.characters[1].background
    TestRunner:assertEqual(#bg, 2, "one entry per source book")
    TestRunner:assertEqual(bg[1].text, "Updated text.", "same-source re-merge replaces")
    TestRunner:assertEqual(bg[2].source, "Second Book", "second source appends")
end)

TestRunner:test("a background_updates-only delta parses (no category key needed)", function()
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local delta = [[{"background_updates": [
      {"name": "Northern Village", "background": "Founded by settlers in the first book."}
    ]}]]
    local parsed, err = WriteBack.parseXrayAnswer(delta, BASE_JSON,
        XrayMerge.crossBookTransform("First Book"))
    TestRunner:assertTrue(parsed ~= nil, "parses: " .. tostring(err))
    TestRunner:assertEqual(parsed.locations[1].background[1].text,
        "Founded by settlers in the first book.", "location background applied")
    TestRunner:assertEqual(#parsed.characters, 1, "characters untouched")
end)

print("")
print("  [transitive background carry (item 49)]")

TestRunner:test("transitive carry: ancestor labels ride a chained merge, self-label filtered", function()
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local XrayParser = require("koassistant.xray.xray_parser")
    local source_parsed = XrayParser.parse([[{
      "type": "fiction",
      "characters": [
        {"name": "John Smith", "description": "The second book's John.",
         "background": [
           {"source": "Vol 1", "text": "A farmer's son who saved the hero."},
           {"source": "Target Book", "text": "self-label must be skipped"}
         ]},
        {"name": "New Guy", "description": "Second-book newcomer.",
         "background": [{"source": "Vol 1", "text": "Briefly seen at the fair."}]}
      ]
    }]])
    local delta = [[{
      "background_updates": [
        {"name": "John Smith", "background": "Joined the expedition."}
      ],
      "characters": [
        {"name": "New Guy", "description": "Carried over from the second book."}
      ]
    }]]
    local meta = { merged_from_books = "Second Book" }
    local parsed, err = WriteBack.parseXrayAnswer(delta, BASE_JSON,
        XrayMerge.crossBookTransform("Second Book", source_parsed, "Target Book", meta))
    TestRunner:assertTrue(parsed ~= nil, "merge parses: " .. tostring(err))
    local john, new_guy
    for _idx, c in ipairs(parsed.characters) do
        if c.name == "John Smith" then john = c end
        if c.name == "New Guy" then new_guy = c end
    end
    local labels = {}
    for _idx, b in ipairs(john.background) do labels[b.source] = b.text end
    TestRunner:assertEqual(labels["Second Book"], "Joined the expedition.",
        "picked-source line lands")
    TestRunner:assertEqual(labels["Vol 1"], "A farmer's son who saved the hero.",
        "ancestor line carried with its original label")
    TestRunner:assertTrue(labels["Target Book"] == nil, "self-label filtered")
    TestRunner:assertTrue(new_guy ~= nil and type(new_guy.background) == "table",
        "carry-over entry receives its ancestor background")
    TestRunner:assertEqual(new_guy.background[1].source, "Vol 1",
        "carry-over entry keeps the ancestor label")
    TestRunner:assertTrue(has(meta.merged_from_books, "Vol 1"),
        "carried label recorded in merged_from_books")
    TestRunner:assertEqual(XrayMerge.foldStatus(meta, { title = "Vol 1", timestamp = 999 }),
        "unknown", "and in the ledger, versionless (we never read Vol 1 ourselves)")
end)

TestRunner:test("transitive carry never overwrites a fresher direct merge of the same ancestor", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local base = XrayParser.parse(BASE_JSON)
    base.characters[1].background = { { source = "Vol 1", text = "Fresh direct line." } }
    local source_parsed = XrayParser.parse([[{
      "type": "fiction",
      "characters": [
        {"name": "John Smith", "description": "x",
         "background": [{"source": "Vol 1", "text": "Stale chained copy."}]}
      ]
    }]])
    local carried = XrayMerge.carrySourceBackground(base, nil, source_parsed, "Target Book")
    TestRunner:assertEqual(#carried, 0, "nothing carried when the label already exists")
    TestRunner:assertEqual(base.characters[1].background[1].text, "Fresh direct line.",
        "direct line intact")
end)

TestRunner:test("transitive carry matches by alias and reports the carried label", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local base = XrayParser.parse(BASE_JSON)
    local source_parsed = XrayParser.parse([[{
      "type": "fiction",
      "characters": [
        {"name": "J. Smith", "aliases": ["John Smith"], "description": "x",
         "background": [{"source": "Vol 1", "text": "Alias-matched line."}]}
      ]
    }]])
    local carried = XrayMerge.carrySourceBackground(base, nil, source_parsed, nil)
    TestRunner:assertEqual(#carried, 1, "one label carried")
    TestRunner:assertEqual(carried[1], "Vol 1", "label reported")
    TestRunner:assertEqual(base.characters[1].background[1].source, "Vol 1",
        "landed on the alias-matched entity")
end)

TestRunner:test("transitive carry: a shared nickname brings nobody's lines, nor does a term of a person's name (B1026)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local function linesFor(category, item)
        local base = XrayParser.parse(BASE_JSON)
        item.background = { { source = "Vol 1", text = "Of somebody else." } }
        local carried = XrayMerge.carrySourceBackground(base, nil, { type = "fiction", [category] = { item } }, nil)
        return #carried .. "/" .. #(base.characters[1].background or {})
    end
    TestRunner:assertEqual(linesFor("characters", { name = "John Smith", description = "x" }), "1/1", "the same man: his")
    TestRunner:assertEqual(linesFor("characters", { name = "Jack Smith", aliases = { "Johnny" }, description = "x" }), "0/0",
        "another who is called Johnny")
    TestRunner:assertEqual(linesFor("lexicon", { term = "Johnny", definition = "x" }), "0/0", "a word")
end)

TestRunner:test("transitive carry self-label filter is normalized (case/whitespace drift)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local base = XrayParser.parse(BASE_JSON)
    local source_parsed = XrayParser.parse([[{
      "type": "fiction",
      "characters": [
        {"name": "John Smith", "description": "x",
         "background": [
           {"source": "target book ", "text": "self-label with drifted casing/space"},
           {"source": "Vol 1", "text": "Real ancestor line."}
         ]}
      ]
    }]])
    local carried = XrayMerge.carrySourceBackground(base, nil, source_parsed, "Target Book")
    TestRunner:assertEqual(#carried, 1, "only the real ancestor carried")
    TestRunner:assertEqual(carried[1], "Vol 1", "drifted self-label filtered")
end)

print("")
print("  [dormant carry ledger (item 49 layers 1-2)]")

TestRunner:test("populateDormant: unmatched source actives go dormant; matched do not; protected skipped", function()
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local XrayParser = require("koassistant.xray.xray_parser")
    local source_parsed = XrayParser.parse([[{
      "type": "fiction",
      "characters": [
        {"name": "John Smith", "description": "Matched: carried by background, never stubbed."},
        {"name": "Ines Vardo", "aliases": ["Vardo"], "description": "The island doctor.",
         "background": [{"source": "Vol 0", "text": "Trained on the mainland."}]}
      ],
      "timeline": [ {"event": "protected, skip me", "chapter": "x"} ]
    }]])
    local delta = [[{"background_updates": [
      {"name": "John Smith", "background": "Kept the light."}
    ]}]]
    local parsed, err = WriteBack.parseXrayAnswer(delta, BASE_JSON,
        XrayMerge.crossBookTransform("The Lamp", source_parsed, "Target Book"))
    TestRunner:assertTrue(parsed ~= nil, "parses: " .. tostring(err))
    local ledger = parsed[XrayParser.DORMANT_KEY]
    TestRunner:assertTrue(type(ledger) == "table", "ledger exists")
    TestRunner:assertEqual(#ledger, 1, "only the unmatched active goes dormant")
    TestRunner:assertEqual(ledger[1].name, "Ines Vardo", "stub name")
    TestRunner:assertEqual(ledger[1].source, "The Lamp", "stub provenance")
    TestRunner:assertEqual(ledger[1].category, "characters", "stub category")
    TestRunner:assertEqual(ledger[1].background[1].source, "Vol 0", "carried lines ride the stub")
end)

TestRunner:test("wake-pass: an arriving entity promotes its stub (description + carried lines, alias fold)", function()
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local XrayParser = require("koassistant.xray.xray_parser")
    local json = require("json")
    local base = XrayParser.parse(BASE_JSON)
    base[XrayParser.DORMANT_KEY] = {
        { name = "Ines Vardo", aliases = { "Vardo" }, category = "characters",
          description = "The island doctor.", source = "The Lamp",
          background = { { source = "Vol 0", text = "Trained on the mainland." } } },
    }
    local base_json = json.encode(base, { pretty = true, indent = true })
    -- The new slice introduces her under the alias only
    local delta = [[{"characters": [
      {"name": "Vardo", "description": "A sharp-eyed newcomer to the story."}
    ]}]]
    local parsed, err = WriteBack.parseXrayAnswer(delta, base_json)
    TestRunner:assertTrue(parsed ~= nil, "parses: " .. tostring(err))
    TestRunner:assertEqual(parsed[XrayParser.DORMANT_KEY], nil, "ledger emptied after wake")
    local vardo
    for _idx, c in ipairs(parsed.characters) do
        if c.name == "Vardo" then vardo = c end
    end
    TestRunner:assertTrue(vardo ~= nil, "entity present")
    TestRunner:assertEqual(#vardo.background, 2, "description + carried line attached")
    TestRunner:assertEqual(vardo.background[1].source, "The Lamp", "stub description becomes a source line")
    TestRunner:assertEqual(vardo.background[1].text, "The island doctor.", "stub description text")
    TestRunner:assertEqual(vardo.background[2].source, "Vol 0", "stub's own carried line attached")
    TestRunner:assertTrue(has(table.concat(vardo.aliases or {}, "|"), "Ines Vardo"),
        "the stub's primary name folds in as an alias")
end)

TestRunner:test("model-emitted __dormant dropped (delta AND complete); base ledger survives unrelated updates", function()
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local XrayParser = require("koassistant.xray.xray_parser")
    local json = require("json")
    local base = XrayParser.parse(BASE_JSON)
    base[XrayParser.DORMANT_KEY] = {
        { name = "Sleeper", category = "characters", description = "Waits.", source = "Vol 0" },
    }
    local base_json = json.encode(base, { pretty = true, indent = true })
    local delta = [[{
      "characters": [ {"name": "Unrelated Newcomer", "description": "No stub match."} ],
      "__dormant": [ {"name": "Forgery", "source": "Model", "description": "must be dropped"} ]
    }]]
    local parsed, err = WriteBack.parseXrayAnswer(delta, base_json)
    TestRunner:assertTrue(parsed ~= nil, "parses: " .. tostring(err))
    local ledger = parsed[XrayParser.DORMANT_KEY]
    TestRunner:assertEqual(#ledger, 1, "base ledger intact, forgery dropped")
    TestRunner:assertEqual(ledger[1].name, "Sleeper", "real stub survives")
    local complete = WriteBack.parseXrayAnswer(
        [[{"type":"fiction","characters":[{"name":"A","description":"b"}],
           "__dormant":[{"name":"Forgery"}]}]], nil)
    TestRunner:assertEqual(complete[XrayParser.DORMANT_KEY], nil,
        "complete mode never keeps a model-authored ledger")
end)

TestRunner:test("transitive skip-volume: the source's own ledger rides along and wakes on match", function()
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local XrayParser = require("koassistant.xray.xray_parser")
    local source_parsed = XrayParser.parse([[{
      "type": "fiction",
      "characters": [
        {"name": "Gull Keeper", "description": "Vol 2 newcomer."}
      ]
    }]])
    source_parsed[XrayParser.DORMANT_KEY] = {
        { name = "John Smith", category = "characters",
          description = "Vol 1: a farmer's son.", source = "Vol 1" },
        { name = "Never Seen", category = "characters",
          description = "Still absent.", source = "Vol 1" },
    }
    local delta = [[{"background_updates": []}]]
    local parsed, err = WriteBack.parseXrayAnswer(delta, BASE_JSON,
        XrayMerge.crossBookTransform("Vol 2", source_parsed, "Target Book"))
    TestRunner:assertTrue(parsed ~= nil, "parses: " .. tostring(err))
    TestRunner:assertEqual(parsed.characters[1].background[1].source, "Vol 1",
        "a source dormant matching a target active wakes in the same write")
    local ledger = parsed[XrayParser.DORMANT_KEY]
    TestRunner:assertEqual(#ledger, 2, "unmatched active + transitive stub stay dormant")
end)

TestRunner:test("stripDormantJSON: ledger removed for prompts; no-op without one; prose safe", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local json = require("json")
    local base = XrayParser.parse(BASE_JSON)
    base[XrayParser.DORMANT_KEY] = { { name = "Sleeper", source = "Vol 0" } }
    local with_ledger = json.encode(base, { pretty = true, indent = true })
    local stripped = XrayParser.stripDormantJSON(with_ledger)
    TestRunner:assertTrue(not stripped:find("__dormant", 1, true), "ledger gone from the prompt copy")
    TestRunner:assertTrue(stripped:find("John Smith", 1, true) ~= nil, "actives intact")
    TestRunner:assertEqual(XrayParser.stripDormantJSON(BASE_JSON), BASE_JSON, "no ledger = unchanged string")
    TestRunner:assertEqual(XrayParser.stripDormantJSON("plain prose"), "plain prose", "prose unchanged")
end)

TestRunner:test("dormant-index bridge: entity index lists dormant IDENTITY HANDLES only", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local base = XrayParser.parse(BASE_JSON)
    base[XrayParser.DORMANT_KEY] = {
        { name = "Keeper of the Rock", aliases = { "the Keeper" }, category = "characters",
          description = "SECRET-CONTENT-MUST-NOT-LEAK", source = "The Lamp",
          background = { { source = "Vol 0", text = "ALSO-SECRET" } } },
    }
    local index = XrayParser.buildEntityIndex(base)
    TestRunner:assertTrue(index:find("dormant", 1, true) ~= nil, "dormant line present")
    TestRunner:assertTrue(index:find("Keeper of the Rock", 1, true) ~= nil, "stub name listed")
    TestRunner:assertTrue(index:find("the Keeper", 1, true) ~= nil, "stub alias listed")
    TestRunner:assertTrue(not index:find("SECRET", 1, true),
        "descriptions/background NEVER ride the index")
    local clean = XrayParser.parse(BASE_JSON)
    TestRunner:assertTrue(not XrayParser.buildEntityIndex(clean):find("dormant", 1, true),
        "no ledger, no dormant line")
end)

TestRunner:test("bridge end-to-end: model lists a dormant name as alias -> wake connects the drifted names", function()
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local XrayParser = require("koassistant.xray.xray_parser")
    local json = require("json")
    local base = XrayParser.parse(BASE_JSON)
    base[XrayParser.DORMANT_KEY] = {
        { name = "Keeper of the Rock", category = "characters",
          description = "Kept the light for eleven winters.", source = "The Lamp" },
    }
    local base_json = json.encode(base, { pretty = true, indent = true })
    -- The update introduces her under the NEW book's name; the model, seeing
    -- the dormant line in the index, bridges by alias
    local delta = [[{"characters": [
      {"name": "Mira Alvsund", "aliases": ["Keeper of the Rock"],
       "description": "A weathered woman new to this volume."}
    ]}]]
    local parsed, err = WriteBack.parseXrayAnswer(delta, base_json)
    TestRunner:assertTrue(parsed ~= nil, "parses: " .. tostring(err))
    TestRunner:assertEqual(parsed[XrayParser.DORMANT_KEY], nil, "stub woken and gone")
    local mira
    for _idx, c in ipairs(parsed.characters) do
        if c.name == "Mira Alvsund" then mira = c end
    end
    TestRunner:assertEqual(mira.background[1].source, "The Lamp",
        "carried knowledge lands on the drifted-name entity")
    TestRunner:assertEqual(mira.description, "A weathered woman new to this volume.",
        "this book's description untouched")
end)

TestRunner:test("ledger dedup: a re-merge refreshes the stub and unions carried lines", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local base = XrayParser.parse(BASE_JSON)
    base[XrayParser.DORMANT_KEY] = {
        { name = "Ines Vardo", category = "characters", description = "Old description.",
          source = "Vol 1", background = { { source = "Vol 0", text = "Oldest line." } } },
    }
    local source_parsed = XrayParser.parse([[{
      "type": "fiction",
      "characters": [
        {"name": "Ines Vardo", "description": "Newer description.",
         "background": [{"source": "Vol 1", "text": "Watched the harbor."}]}
      ]
    }]])
    local added = XrayMerge.populateDormant(base, nil, source_parsed, "Vol 2")
    TestRunner:assertEqual(added, 0, "refresh, not a new stub")
    local stub = base[XrayParser.DORMANT_KEY][1]
    TestRunner:assertEqual(stub.description, "Newer description.", "newer source refreshes the stub")
    TestRunner:assertEqual(stub.source, "Vol 2", "provenance follows the newer source")
    TestRunner:assertEqual(#stub.background, 2, "carried lines unioned")
end)

TestRunner:test("a carried row says an entry's later news without that book's percents", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local XrayEntry = require("koassistant.xray.xray_entry")
    local X = XrayEntry.open(XrayEntry.begin(XrayParser.parse([[{ "type": "fiction", "characters": [
        {"name": "Ines Vardo", "identity": "The island doctor.", "description": "She came late."}] }]]), 10))
    X.entries[1].lines[1] = { at = 45, text = "She leaves the island." }
    local base = XrayParser.parse(BASE_JSON)
    XrayMerge.populateDormant(base, nil, XrayEntry.close(X), "Vol 1")
    TestRunner:assertEqual(base[XrayParser.DORMANT_KEY][1].description,
        "The island doctor. She came late. She leaves the island.")
end)

TestRunner:test("two entries of one name in the other book: one carried row that says both (B1004)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local XrayEntry = require("koassistant.xray.xray_entry")
    local source = XrayEntry.begin(XrayParser.parse([[{ "type": "fiction", "characters": [
        {"name": "Tobin", "identity": "The boatwright.", "aliases": ["Tob"], "background": [{"source": "Vol 0", "text": "A boy."}]},
        {"name": "Ines Vardo", "identity": "The island doctor."},
        {"name": "Tobin", "identity": "The miller.", "aliases": ["Hale", "tob"], "background": [{"source": "Vol 00", "text": "A singer."}]}] }]]), 10)
    local base = XrayParser.parse(BASE_JSON)
    local added = XrayMerge.populateDormant(base, nil, source, "Vol 1")
    local ledger = base[XrayParser.DORMANT_KEY]
    TestRunner:assertEqual(added, 2)
    TestRunner:assertEqual(#ledger, 2)
    TestRunner:assertEqual(ledger[1].name .. ": " .. ledger[1].description, "Tobin: The boatwright.\n\nThe miller.")
    TestRunner:assertEqual(table.concat(ledger[1].aliases, "|"), "Tob|Hale")
    TestRunner:assertEqual(#ledger[1].background, 2, "what earlier books say of either")
    -- again: nothing new
    TestRunner:assertEqual((XrayMerge.populateDormant(base, nil, source, "Vol 1")), 0)
    TestRunner:assertEqual(base[XrayParser.DORMANT_KEY][1].description, "The boatwright.\n\nThe miller.")
end)

print("")
print("  [carry layer 3: create-time seed + provenance gap]")

TestRunner:test("unionMergedFrom: chained merges record transitive sources", function()
    -- vol 3 folds vol 2, which itself carries vol 1: all three are included
    local out = XrayMerge.unionMergedFrom(nil,
        { title = "Gullstone", source_ts = 10 },
        XrayMerge.ledgerOf({ merged_from_books = "The Lamp" }))
    TestRunner:assertEqual(XrayMerge.provenanceString(out), "Gullstone; The Lamp",
        "source's own provenance rides")
    TestRunner:assertTrue(out[2].source_ts == nil,
        "a transitively carried ancestor claims no version — we hold it second-hand")
    out = XrayMerge.unionMergedFrom(out,
        { title = "What Vardo Knew", source_ts = 20 },
        XrayMerge.ledgerOf({ merged_from_books = "The Lamp; Gullstone" }))
    TestRunner:assertEqual(XrayMerge.provenanceString(out),
        "Gullstone; The Lamp; What Vardo Knew",
        "re-listed ancestors dedup by exact title")
    TestRunner:assertEqual(#XrayMerge.provenanceGap({ "The Lamp", "Gullstone" }, out), 0,
        "a chained volume no longer reads as gap-ridden")
end)

TestRunner:test("provenanceGap: exact-title identity over the ledger", function()
    local missing = XrayMerge.provenanceGap({ "The Lamp", "Gullstone" },
        XrayMerge.ledgerOf({ merged_from_books = "The Lamplighter; Gullstone" }))
    TestRunner:assertEqual(#missing, 1, "substring must not match")
    TestRunner:assertEqual(missing[1], "The Lamp", "the unfolded title is named")
    TestRunner:assertEqual(#XrayMerge.provenanceGap({ "A", "B" }, nil), 2,
        "no provenance at all -> everything missing")
    TestRunner:assertEqual(#XrayMerge.provenanceGap({ "A", "B" },
        XrayMerge.ledgerOf({ merged_from_books = " A ;B" })), 0,
        "whitespace-tolerant, all present -> none missing")
end)

-- The real groups over a store in memory: a series for each book that has books
-- before it, and whatever `more(BookGroups)` makes beside them
local function withSeedStubs(preds_by_file, caches_by_file, fn, more)
    local orig_groups = package.loaded["koassistant.books.book_groups"]
    package.loaded["koassistant.books.book_groups"] = nil
    local BookGroups = require("koassistant.books.book_groups")
    local mem = {}
    BookGroups._setStoreForTests({
        readSetting = function(_self, key) return mem[key] end,
        saveSetting = function(_self, key, value) mem[key] = value end,
        flush = function() end,
    })
    BookGroups.fileExists = function() return true end
    BookGroups.displayTitle = function(file) return file:match("([^/]+)%.epub$") or file end
    for file, preds in pairs(preds_by_file) do
        local id = BookGroups.create("Series of " .. file).id
        for _idx, p in ipairs(preds) do BookGroups.addBook(id, p) end
        BookGroups.addBook(id, file)
    end
    if more then more(BookGroups) end
    local ActionCache = require("koassistant.artifacts.action_cache")
    local orig_get = ActionCache.getXrayCache
    ActionCache.getXrayCache = function(file) return caches_by_file[file] end
    local ok_run, err = pcall(fn)
    ActionCache.getXrayCache = orig_get
    package.loaded["koassistant.books.book_groups"] = orig_groups
    if not ok_run then error(err, 0) end
end

local SEED_FRESH_JSON = [[{
  "type": "fiction",
  "characters": [
    {"name": "Mira Alvsund", "description": "The keeper in this volume."}
  ]
}]]

TestRunner:test("seedDormant: nearest X-Rayed predecessor seeds, its ledger rides", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local vol2_result = [[{
      "type": "fiction",
      "characters": [
        {"name": "Mira Alvsund", "description": "Vol 2 Mira."},
        {"name": "Kell Damsgard", "description": "The harbormaster."}
      ],
      "__dormant": [
        {"name": "Old Tove", "category": "characters", "description": "A netmender.",
         "source": "vol1", "background": [{"source": "vol1", "text": "Mended the nets."}]}
      ]
    }]]
    withSeedStubs(
        { ["/b/vol3.epub"] = { "/b/vol1.epub", "/b/vol2.epub" } },
        { ["/b/vol2.epub"] = { result = vol2_result, used_book_text = false } },
        function()
            local parsed = XrayParser.parse(SEED_FRESH_JSON)
            local added, src = XrayMerge.seedDormant("/b/vol3.epub", parsed, {}, nil, nil)
            TestRunner:assertEqual(src, "vol2", "nearest X-Rayed predecessor is the source")
            TestRunner:assertEqual(added, 2, "unmatched active + riding ledger stub")
            local names = {}
            for _i, s in ipairs(parsed[XrayParser.DORMANT_KEY]) do names[s.name] = s end
            TestRunner:assertTrue(names["Kell Damsgard"] ~= nil, "unmatched active stubbed")
            TestRunner:assertTrue(names["Old Tove"] ~= nil, "predecessor's own ledger rides (transitive)")
            TestRunner:assertTrue(names["Mira Alvsund"] == nil, "an entry this book already holds is not parked")
            -- B394 slice 3: it gets the earlier book's description as a line instead
            local mira = parsed.characters[1]
            TestRunner:assertEqual(#(mira.background or {}), 1, "one line from the earlier book")
            TestRunner:assertEqual(mira.background[1].source, "vol2")
            TestRunner:assertEqual(mira.background[1].file, "/b/vol2.epub", "keyed by the source's file")
            TestRunner:assertEqual(mira.background[1].text, "Vol 2 Mira.")
            TestRunner:assertEqual(mira.description, "The keeper in this volume.", "this book's own description untouched")
        end)
end)

TestRunner:test("seed enrichment: a second seed is quiet and an AI merge's line is never replaced", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local base = XrayParser.parse([[{ "type": "fiction", "characters": [
        {"name": "Mira", "description": "This book's Mira."},
        {"name": "Kell", "description": "This book's Kell.",
         "background": [{"source": "Vol 2", "file": "/b/v2.epub", "text": "What the model wrote at a merge."}]}
    ] }]])
    local source = XrayParser.parse([[{ "type": "fiction", "characters": [
        {"name": "Mira", "aliases": ["the Keeper"], "description": "Vol 2 Mira."},
        {"name": "Kell", "description": "Vol 2 Kell, verbatim."},
        {"name": "Tove", "description": "Only in vol 2."}
    ] }]])
    local a1, r1 = XrayMerge.populateDormant(base, nil, source, "Vol 2", "/b/v2.epub", nil, "/b/v3.epub", nil, true)
    TestRunner:assertEqual(a1, 1, "the absent entry is parked")
    TestRunner:assertEqual(r1, 1, "one entry here gained something (Mira); Kell already had that book's line")
    TestRunner:assertEqual(base.characters[1].background[1].text, "Vol 2 Mira.")
    TestRunner:assertEqual(base.characters[1].aliases[1], "the Keeper", "the earlier book's name for her joins as an alias")
    TestRunner:assertEqual(#base.characters[2].background, 1, "still one line for Kell")
    TestRunner:assertEqual(base.characters[2].background[1].text, "What the model wrote at a merge.",
        "fill-gaps per source: the merge's line stays")
    local a2, r2 = XrayMerge.populateDormant(base, nil, source, "Vol 2", "/b/v2.epub", nil, "/b/v3.epub", nil, true)
    TestRunner:assertEqual(a2 + r2, 0, "a re-seed changes nothing, so the automatic re-seed writes nothing")
    TestRunner:assertEqual(#base.characters[1].background, 1, "no duplicate line")
end)

TestRunner:test("seed enrichment: off by default (the AI merge path), family-scoped, never alias to alias", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local function base()
        return XrayParser.parse([[{ "type": "fiction",
            "characters": [{"name": "Bob Jones", "aliases": ["Bob"], "description": "This book's Bob."}],
            "lexicon": [{"term": "Keeper", "definition": "An office."}] }]])
    end
    local source = XrayParser.parse([[{ "type": "fiction", "characters": [
        {"name": "Bob Smith", "aliases": ["Bob"], "description": "Another man called Bob."},
        {"name": "Keeper", "description": "A person nicknamed Keeper."},
        {"name": "Bob Jones", "description": "The same man, earlier."}
    ] }]])
    local plain = base()
    XrayMerge.populateDormant(plain, nil, source, "Vol 1", "/b/v1.epub", nil, "/b/v2.epub")
    TestRunner:assertEqual(plain.characters[1].background, nil, "without the flag nothing is attached (the model writes merge lines)")
    local b = base()
    XrayMerge.populateDormant(b, nil, source, "Vol 1", "/b/v1.epub", nil, "/b/v2.epub", nil, true)
    TestRunner:assertEqual(#b.characters[1].background, 1, "only the same-named entry's line")
    TestRunner:assertEqual(b.characters[1].background[1].text, "The same man, earlier.",
        "two men sharing the alias Bob are not one man")
    TestRunner:assertEqual(b.lexicon[1].background, nil, "a person never enriches a term of the same name")
end)

TestRunner:test("the free carry goes by the reader's Never pairs: such an entry is carried beside this book's, never into it (B580)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local function base()
        return XrayParser.parse([[{ "type": "fiction", "characters": [
            {"name": "Elias Marsh", "aliases": ["the Captain"], "description": "A lieutenant."},
            {"name": "Jory", "description": "A stable boy."}
        ] }]])
    end
    local source = XrayParser.parse([[{ "type": "fiction", "characters": [
        {"name": "Captain Voss", "aliases": ["the Captain"], "description": "Drowned with the ferry."},
        {"name": "Jory Pell", "aliases": ["Jory"], "description": "Keeps the inn."}
    ] }]])
    local never = { { "Captain Voss", "Elias Marsh" }, { "Jory", "Jory Pell" } }
    local b = base()
    local added, refreshed = XrayMerge.populateDormant(b, nil, source, "Vol 1", "/b/v1.epub", nil, "/b/v2.epub", nil, true, never)
    TestRunner:assertEqual(added, 2, "both are on the carried list")
    TestRunner:assertEqual(refreshed, 0)
    TestRunner:assertEqual(b.__dormant[1].name .. "|" .. b.__dormant[2].name, "Captain Voss|Jory Pell")
    TestRunner:assertEqual(#(b.characters[2].aliases or {}), 0, "the boy did not get the innkeeper's name")
    TestRunner:assertEqual(b.characters[2].background, nil, "nor his history")
    added, refreshed = XrayMerge.populateDormant(b, nil, source, "Vol 1", "/b/v1.epub", nil, "/b/v2.epub", nil, true, never)
    TestRunner:assertEqual(added + refreshed, 0, "a second run changes nothing, so nothing is written")
    -- Without a pair the two of one first name are one person, as before
    b = base()
    XrayMerge.populateDormant(b, nil, source, "Vol 1", "/b/v1.epub", nil, "/b/v2.epub", nil, true)
    TestRunner:assertEqual(b.characters[2].background[1].text, "Keeps the inn.")
end)

TestRunner:test("two carried rows kept apart stay two when their book gives one the other's name (B580)", function()
    local base = { type = "fiction", characters = { { name = "Mira", description = "m" } }, __dormant = {
        { name = "Brannock", category = "characters", source = "Vol 1", file = "/b/v1.epub", description = "The old lockkeeper." },
        { name = "Brannock Sedge", category = "characters", source = "Vol 2", file = "/b/v2.epub", description = "His grandson." },
    } }
    local vol2 = { type = "fiction", characters = {
        { name = "Brannock Sedge", aliases = { "Brannock" }, description = "His grandson, called Brannock too." } } }
    local never = { { "Brannock", "Brannock Sedge" } }
    local _added, refreshed = XrayMerge.populateDormant(base, nil, vol2, "Vol 2", "/b/v2.epub", nil, "/b/v3.epub", nil, true, never)
    TestRunner:assertEqual(refreshed, 1, "the grandson's row follows his book")
    TestRunner:assertEqual(#base.__dormant, 2)
    TestRunner:assertEqual(base.__dormant[2].aliases[1], "Brannock")
    local XrayParser = require("koassistant.xray.xray_parser")
    TestRunner:assertEqual(#XrayParser.parse(XrayParser.serialize(base)).__dormant, 2, "at the next read too")
end)

TestRunner:test("seedDormant: a new X-Ray's free carry asks the book for its Never pairs (B580)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local ActionCache = require("koassistant.artifacts.action_cache")
    local orig_pairs = ActionCache.getNeverMergePairs
    local asked
    ActionCache.getNeverMergePairs = function(file)
        asked = file
        return { { "Mira Alvsund", "Mira" } }
    end
    local ok, err = pcall(withSeedStubs, { ["/b/vol2.epub"] = { "/b/vol1.epub" } },
        { ["/b/vol1.epub"] = { result = [[{ "type": "fiction", "characters": [
            {"name": "Mira", "aliases": ["Mira Alvsund"], "description": "Her grandmother."} ] }]], used_book_text = false } },
        function()
            local parsed = XrayParser.parse(SEED_FRESH_JSON)
            XrayMerge.seedDormant("/b/vol2.epub", parsed, {}, nil, nil)
            TestRunner:assertEqual(asked, "/b/vol2.epub")
            TestRunner:assertEqual(parsed.characters[1].background, nil)
            TestRunner:assertEqual(#parsed.__dormant, 1, "the grandmother is carried under her own name")
        end)
    ActionCache.getNeverMergePairs = orig_pairs
    if not ok then error(err, 0) end
end)

TestRunner:test("populateDormant: another book's row of the same name keeps its description as a line", function()
    -- A project seeds from every member: two members both hold an entry this book lacks
    local base = { type = "nonfiction", key_figures = { { name = "Own", description = "o" } } }
    local src_a = { type = "nonfiction", key_figures = { { name = "Varden", description = "A's account of Varden." } } }
    local src_b = { type = "nonfiction", key_figures = { { name = "Varden", description = "B's account of Varden." } } }
    local function run()
        local a1, r1 = XrayMerge.populateDormant(base, nil, src_a, "Book A", "/a", nil, "/t", nil, true)
        local a2, r2 = XrayMerge.populateDormant(base, nil, src_b, "Book B", "/b", nil, "/t", nil, true)
        return a1 + r1 + a2 + r2
    end
    TestRunner:assertTrue(run() > 0, "the first run fills the list")
    local L = base.__dormant
    TestRunner:assertEqual(#L, 1, "one row")
    TestRunner:assertEqual(L[1].source, "Book B", "the last source owns the row")
    TestRunner:assertEqual(L[1].description, "B's account of Varden.")
    TestRunner:assertEqual(#L[1].background, 1, "and the other book's description is kept as its line")
    TestRunner:assertEqual(L[1].background[1].source, "Book A")
    TestRunner:assertEqual(L[1].background[1].text, "A's account of Varden.")
    run()
    local snapshot = L[1].source .. "|" .. L[1].description .. "|" .. #L[1].background
        .. "|" .. L[1].background[1].source .. "|" .. L[1].background[1].text
    run()
    TestRunner:assertEqual(base.__dormant[1].source .. "|" .. base.__dormant[1].description .. "|"
        .. #base.__dormant[1].background .. "|" .. base.__dormant[1].background[1].source .. "|"
        .. base.__dormant[1].background[1].text, snapshot, "the two books taking turns settle on one content")
    TestRunner:assertEqual(#base.__dormant, 1, "still one row")
end)

TestRunner:test("seedDormant: walks past X-Ray-less predecessors and those whose text is Never; Ask seeds", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local vol1_result = [[{
      "type": "fiction",
      "characters": [{"name": "Ines Vardo", "description": "Kept the third watch."}]
    }]]
    withSeedStubs(
        { ["/b/vol4.epub"] = { "/b/vol1.epub", "/b/vol2.epub", "/b/vol3.epub" } },
        {
            -- vol3: no X-Ray at all; vol2: text-built; vol1: built without text
            ["/b/vol2.epub"] = { result = vol1_result, used_book_text = true },
            ["/b/vol1.epub"] = { result = vol1_result, used_book_text = false },
        },
        function()
            -- Never for book text: the text-built vol2 contributes nothing, vol1 seeds
            local parsed = XrayParser.parse(SEED_FRESH_JSON)
            local added, src = XrayMerge.seedDormant("/b/vol4.epub", parsed,
                { enable_book_text_extraction = "never" }, "openai", nil)
            TestRunner:assertEqual(src, "vol1", "a Never book is skipped, the farther one seeds")
            TestRunner:assertEqual(added, 1, "its actives stubbed")
            -- Ask (every reader after the upgrade): the carry is local and free,
            -- so the nearest X-Rayed book seeds (B395 slice 5, the carry's rule)
            parsed = XrayParser.parse(SEED_FRESH_JSON)
            added, src = XrayMerge.seedDormant("/b/vol4.epub", parsed, {}, "openai", nil)
            TestRunner:assertEqual(src, "vol2", "Ask does not block the free carry")
            TestRunner:assertEqual(added, 1)
        end)
end)

-- A series of two volumes and a guide to them, in one project
local function volumesAndGuide(BookGroups)
    local id = BookGroups.create("All of it").id
    BookGroups.setKind(id, BookGroups.KIND_PROJECT)
    for _idx, p in ipairs({ "/b/vol1.epub", "/b/vol2.epub", "/b/guide.epub" }) do BookGroups.addBook(id, p) end
end

local function carriedTold(parsed)
    local out = {}
    for i, s in ipairs(parsed[require("koassistant.xray.xray_parser").DORMANT_KEY] or {}) do
        out[i] = s.name .. " (" .. tostring(s.source) .. "): " .. tostring(s.description)
    end
    return table.concat(out, " | ")
end

TestRunner:test("seedDormant: a new X-Ray takes from its series and from every project, each person from the book they are of, and nothing of a later volume (B419)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local guide = [[{ "type": "nonfiction",
      "key_figures": [{"name": "Editor Holt", "description": "Made the guide."}, {"name": "Kell", "description": "Kell, says the guide."}],
      "__dormant": [
        {"name": "Kell", "category": "characters", "description": "An old text of vol 1.", "source": "vol1", "file": "/b/vol1.epub"},
        {"name": "Tove", "category": "characters", "description": "Dies in vol 2.", "source": "vol2", "file": "/b/vol2.epub"} ] }]]
    local caches = {
        ["/b/vol1.epub"] = { result = [[{ "type": "fiction", "characters": [{"name": "Kell", "description": "The harbormaster."}] }]] },
        ["/b/vol2.epub"] = { result = [[{ "type": "fiction", "characters": [{"name": "Tove", "description": "Dies."}] }]] },
        ["/b/guide.epub"] = { result = guide },
    }
    withSeedStubs({ ["/b/vol2.epub"] = { "/b/vol1.epub" } }, caches, function()
        local parsed = XrayParser.parse(SEED_FRESH_JSON)
        local _added, src = XrayMerge.seedDormant("/b/vol2.epub", parsed, {}, nil, nil)
        TestRunner:assertEqual(src, "guide, vol1", "the project's book first, so that the volume's word stands")
        TestRunner:assertEqual(carriedTold(parsed), "Editor Holt (guide): Made the guide. | Kell (vol1): The harbormaster.")
        parsed = XrayParser.parse(SEED_FRESH_JSON)
        _added, src = XrayMerge.seedDormant("/b/vol1.epub", parsed, {}, nil, nil)
        TestRunner:assertEqual(src, "guide")
        TestRunner:assertEqual(carriedTold(parsed), "Editor Holt (guide): Made the guide. | Kell (guide): Kell, says the guide.",
            "vol 1 hears nothing of vol 2, which the guide carries from")
    end, volumesAndGuide)
end)

TestRunner:test("the naming canon goes along the series: whom an earlier volume has from a project alone stays out of it (B419)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local vol2 = [[{ "type": "fiction", "characters": [{"name": "Tove", "description": "Dies."}], "__dormant": [
        {"name": "Kell", "category": "characters", "source": "vol1", "file": "/b/vol1.epub"},
        {"name": "Editor Holt", "category": "characters", "source": "guide", "file": "/b/guide.epub"},
        {"name": "Aunt Bree", "category": "characters", "source": "aside", "file": "/b/aside.epub"},
        {"name": "Of No Group", "category": "characters", "source": "loose", "file": "/b/loose.epub"},
        {"name": "Of No File", "category": "characters", "source": "gone"} ] }]]
    local caches = {
        ["/b/vol2.epub"] = { result = vol2, merged_from = { { file = "/b/aside.epub", title = "aside", at = 1 } } },
    }
    withSeedStubs({ ["/b/vol3.epub"] = { "/b/vol1.epub", "/b/vol2.epub" } }, caches, function()
        local src = XrayMerge.seedSource("/b/vol3.epub", {}, nil, nil)
        local function left(features)
            local out = {}
            for file in pairs(XrayMerge.canonLeavesOut("/b/vol3.epub", src, features, nil, nil)) do out[#out + 1] = file end
            table.sort(out)
            return table.concat(out, " ")
        end
        TestRunner:assertEqual(left({}), "/b/guide.epub",
            "an earlier volume, a book AI merged into it and one of no group stay")
        TestRunner:assertEqual(left({ enable_book_text_extraction = "never" }),
            "/b/aside.epub /b/guide.epub /b/loose.epub /b/vol1.epub", "and a Never book's names stay out as before")
        local canon = XrayMerge.namingCanonBlock(src.parsed, "vol2", XrayMerge.canonLeavesOut("/b/vol3.epub", src, {}, nil, nil))
        TestRunner:assertTrue(canon:find("Kell", 1, true) and canon:find("Aunt Bree", 1, true) and not canon:find("Editor Holt", 1, true))
        TestRunner:assertTrue(XrayParser.parse(vol2).__dormant[2].name == "Editor Holt", "the list itself keeps them")
    end, function(BookGroups)
        for _idx, books in ipairs({ { "/b/vol2.epub", "/b/guide.epub" }, { "/b/aside.epub", "/b/else.epub" } }) do
            local id = BookGroups.create("Project " .. books[2]).id
            BookGroups.setKind(id, BookGroups.KIND_PROJECT)
            for _i, p in ipairs(books) do BookGroups.addBook(id, p) end
        end
    end)
end)

TestRunner:test("withoutBooks: an X-Ray without what some books gave to it, as a copy; one they gave nothing is itself (B419)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    withSeedStubs({}, {}, function()
        local data = XrayParser.parse([[{ "type": "fiction",
          "characters": [{"name": "Mira", "description": "Here.", "background": [
            {"source": "vol1", "text": "Before.", "file": "/b/vol1.epub"}, {"source": "vol3", "text": "After.", "file": "/b/vol3.epub"},
            {"source": "vol3", "text": "After, from before files were kept."}]}],
          "__dormant": [
            {"name": "Tove", "category": "characters", "description": "Later.", "source": "vol3", "file": "/b/vol3.epub"},
            {"name": "Kell", "category": "characters", "description": "Before.", "source": "vol1", "file": "/b/vol1.epub",
             "background": [{"source": "vol3", "text": "Later.", "file": "/b/vol3.epub"}]} ] }]])
        TestRunner:assertTrue(XrayMerge.withoutBooks(data, { ["/b/other.epub"] = true }) == data)
        local without = XrayMerge.withoutBooks(data, { ["/b/vol3.epub"] = true })
        TestRunner:assertEqual(carriedTold(without), "Kell (vol1): Before.")
        TestRunner:assertEqual(without.__dormant[1].background, nil)
        TestRunner:assertEqual(#without.characters[1].background .. without.characters[1].background[1].text, "1Before.")
        TestRunner:assertEqual(#data.__dormant .. #data.characters[1].background, "23", "the parse is everybody's: untouched")
    end)
end)

TestRunner:test("a row that says nothing of its own keeps the line of the book it is filed under (a refresh of it)", function()
    local base = { type = "fiction", characters = { { name = "Mira", description = "m" } }, __dormant = {
        { name = "Kell", category = "characters", source = "vol1", file = "/b/vol1.epub", background = {
            { source = "vol1", text = "Kept the harbor.", file = "/b/vol1.epub" } } } } }
    -- vol 2 lost its own entry of him in a rebuild: its row is lines alone (carryActiveBackground)
    local vol2 = { type = "fiction", characters = { { name = "Tove", description = "t" } }, __dormant = {
        { name = "Kell", category = "characters", source = "vol1", file = "/b/vol1.epub", background = {
            { source = "vol1", text = "Kept the harbor.", file = "/b/vol1.epub" } } } } }
    XrayMerge.populateDormant(base, nil, vol2, "vol2", "/b/vol2.epub", nil, "/b/vol3.epub", nil, true)
    TestRunner:assertEqual(#(base.__dormant[1].background or {}), 1)
    TestRunner:assertEqual(base.__dormant[1].background[1].text, "Kept the harbor.")
end)

TestRunner:test("carryOk: the carry's rule is not-Never; consentOk's is Allow", function()
    local text = { used_book_text = true }
    TestRunner:assertTrue(XrayMerge.carryOk(text, {}, "openai", "/b/x.epub", nil), "Ask carries")
    TestRunner:assertFalse(XrayMerge.carryOk(text, { enable_book_text_extraction = "never" }, "openai", "/b/x.epub", nil),
        "Never does not")
    TestRunner:assertTrue(XrayMerge.carryOk({ used_book_text = false }, { enable_book_text_extraction = "never" },
        "openai", "/b/x.epub", nil), "no text stamp: nothing to refuse")
    TestRunner:assertFalse(XrayMerge.consentOk({ text }, {}, "openai", "/b/x.epub", nil), "a send still needs Allow")
end)

TestRunner:test("neverSourceFiles: a Never book's carried names stay off the entity index and the naming canon", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local parsed = XrayParser.parse([[{ "type": "fiction",
      "characters": [{"name": "Mira", "description": "Here."}],
      "__dormant": [
        {"name": "Old Tove", "category": "characters", "source": "vol1", "file": "/b/vol1.epub"},
        {"name": "Kell", "category": "characters", "source": "vol2", "file": "/b/vol2.epub"} ] }]])
    local none = XrayMerge.neverSourceFiles(parsed, {}, "openai", nil)
    TestRunner:assertEqual(next(none), nil, "Ask: nothing excluded")
    local all = XrayMerge.neverSourceFiles(parsed, { enable_book_text_extraction = "never" }, "openai", nil)
    TestRunner:assertTrue(all["/b/vol1.epub"] == true and all["/b/vol2.epub"] == true, "Never: every source excluded")
    local index = XrayParser.buildEntityIndex(parsed, { exclude_files = { ["/b/vol1.epub"] = true } })
    TestRunner:assertTrue(index:find("Kell", 1, true) ~= nil, "the other source is listed")
    TestRunner:assertTrue(index:find("Old Tove", 1, true) == nil, "the excluded source's name is not")
    local canon = XrayMerge.namingCanonBlock(parsed, "vol3", { ["/b/vol2.epub"] = true })
    TestRunner:assertTrue(canon:find("Old Tove", 1, true) ~= nil and canon:find("Kell", 1, true) == nil,
        "the canon drops the excluded source's carried names")
    -- a book that only added a line, to an entry of this book or to a carried row, counts too (B546)
    parsed = XrayParser.parse([[{ "type": "fiction",
      "characters": [{"name": "Mira", "description": "Here.",
        "background": [{"source": "vol0", "text": "Was there.", "file": "/b/vol0.epub"}]}],
      "__dormant": [{"name": "Kell", "category": "characters", "source": "vol2", "file": "/b/vol2.epub",
        "background": [{"source": "vol1", "text": "Too.", "file": "/b/vol1.epub"}]}] }]])
    all = XrayMerge.neverSourceFiles(parsed, { enable_book_text_extraction = "never" }, "openai", nil)
    TestRunner:assertTrue(all["/b/vol0.epub"] and all["/b/vol1.epub"] and all["/b/vol2.epub"])
    TestRunner:assertEqual(next(XrayMerge.neverSourceFiles(nil, {}, "openai", nil)), nil)
end)

TestRunner:test("unionStamps: one entry stamped with every kind its inputs were built from", function()
    local u = XrayMerge.unionStamps({ { used_book_text = false }, { used_book_text = true, used_highlights = true } })
    TestRunner:assertEqual(u.used_book_text, true)
    TestRunner:assertEqual(u.used_highlights, true)
    local none = XrayMerge.unionStamps({ { used_book_text = false } })
    TestRunner:assertEqual(none.used_book_text, false, "no text anywhere stays false (nil would read as text)")
end)

TestRunner:test("seedDormant: no group -> zero, artifact untouched", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    withSeedStubs({}, {}, function()
        local parsed = XrayParser.parse(SEED_FRESH_JSON)
        local added, src = XrayMerge.seedDormant("/b/solo.epub", parsed, {}, nil, nil)
        TestRunner:assertEqual(added, 0, "nothing seeded")
        TestRunner:assertEqual(src, nil, "no source")
        TestRunner:assertTrue(parsed[XrayParser.DORMANT_KEY] == nil, "no ledger key created")
    end)
end)

TestRunner:test("seedDormant + wake: a skip-volume stub wakes on the fresh book's actives", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local vol2_result = [[{
      "type": "fiction",
      "characters": [{"name": "Kell Damsgard", "description": "The harbormaster."}],
      "__dormant": [
        {"name": "Mira Alvsund", "category": "characters",
         "description": "Kept the Greenlight through the long dark.",
         "source": "vol1", "background": [{"source": "vol1", "text": "Raised the boy at the light."}]}
      ]
    }]]
    withSeedStubs(
        { ["/b/vol3.epub"] = { "/b/vol1.epub", "/b/vol2.epub" } },
        { ["/b/vol2.epub"] = { result = vol2_result, used_book_text = false } },
        function()
            local parsed = XrayParser.parse(SEED_FRESH_JSON)
            XrayMerge.seedDormant("/b/vol3.epub", parsed, {}, nil, nil)
            local woken = XrayParser.wakeDormant(parsed)
            TestRunner:assertEqual(#woken, 1, "the skip-volume stub wakes at create time")
            local mira = parsed.characters[1]
            TestRunner:assertTrue(type(mira.background) == "table" and #mira.background == 1,
                "carried history attached (per-source replace: description wins its source slot)")
            TestRunner:assertEqual(mira.background[1].source, "vol1",
                "background line carries the original label")
            TestRunner:assertEqual(mira.background[1].text,
                "Kept the Greenlight through the long dark.",
                "the stub description is the promoted line")
            TestRunner:assertEqual(mira.description, "The keeper in this volume.",
                "the fresh book's own description untouched")
        end)
end)

-- Two earlier volumes with an X-Ray each: the case in which the question
-- before a new X-Ray used to show, with all three of its choices
local SERIES_PREDS = { ["/b/vol3.epub"] = { "/b/vol1.epub", "/b/vol2.epub" } }
local SERIES_CACHES = {
    ["/b/vol1.epub"] = { result = [[{"type":"fiction","characters":[{"name":"A","description":"a"}]}]] },
    ["/b/vol2.epub"] = { result = [[{"type":"fiction","characters":[{"name":"B","description":"b"}]}]] },
}

TestRunner:test("no question before a new X-Ray in a series: the paid merge is not offered by the app (B770)", function()
    TestRunner:assertEqual(XrayMerge.ASK_BEFORE_CREATE, false, "the question is off as shipped")
    local BD = package.loaded["ui/widget/buttondialog"]
    local orig_new = BD.new
    local built, answered, asked = 0, 0, nil
    BD.new = function(_self, o) built = built + 1; return o end
    local ok_run, err = pcall(withSeedStubs, SERIES_PREDS, SERIES_CACHES, function()
        asked = XrayMerge.preCreateFoldAsk({ file = "/b/vol3.epub" }, function() answered = answered + 1 end)
    end)
    BD.new = orig_new
    if not ok_run then error(err, 0) end
    TestRunner:assertEqual(asked, false, "no dialog applies, so the caller goes straight on to the request")
    TestRunner:assertEqual(built, 0, "no dialog is built")
    TestRunner:assertEqual(answered, 0, "and no answer is invented for the reader")
end)

TestRunner:test("after such a create nothing is shown, and a previous book without an X-Ray still gets its note", function()
    -- With no question asked, the create's completion calls the gap note for
    -- every later book of a series: it must stay silent when the previous
    -- book has an X-Ray (the free carry already took what it knows)
    local UIManager = require("ui/uimanager")
    local orig_show = UIManager.show
    local shown = {}
    UIManager.show = function(_self, widget) shown[#shown + 1] = widget end
    local ok_run, err = pcall(function()
        withSeedStubs(SERIES_PREDS, SERIES_CACHES, function()
            XrayMerge.maybeNotePredecessorGap({ file = "/b/vol3.epub" })
        end)
        TestRunner:assertEqual(#shown, 0, "the previous book has an X-Ray: no note, no question")
        withSeedStubs(SERIES_PREDS, { ["/b/vol1.epub"] = SERIES_CACHES["/b/vol1.epub"] }, function()
            XrayMerge.maybeNotePredecessorGap({ file = "/b/vol3.epub" })
        end)
        TestRunner:assertEqual(#shown, 1, "the previous book has none: one note")
        TestRunner:assertTrue(tostring(shown[1].text):find("has no X-Ray yet", 1, true) ~= nil,
            "which says so (" .. tostring(shown[1].text) .. ")")
    end)
    UIManager.show = orig_show
    if not ok_run then error(err, 0) end
end)

TestRunner:test("preCreateFoldAsk: the free choice leads and the paid ones name their cost (B394 slice 3)", function()
    local BD = package.loaded["ui/widget/buttondialog"]
    local orig_new = BD.new
    local captured
    BD.new = function(_self, o) captured = o; return o end
    local modes = {}
    -- The question is off as shipped (B770); the dialog itself is kept and
    -- covered here for the day it returns
    XrayMerge.ASK_BEFORE_CREATE = true
    local ok_run, err = pcall(withSeedStubs,
        { ["/b/vol3.epub"] = { "/b/vol1.epub", "/b/vol2.epub" } },
        {
            ["/b/vol1.epub"] = { result = [[{"type":"fiction","characters":[{"name":"A","description":"a"}]}]] },
            ["/b/vol2.epub"] = { result = [[{"type":"fiction","characters":[{"name":"B","description":"b"}]}]] },
        },
        function()
            local asked = XrayMerge.preCreateFoldAsk({ file = "/b/vol3.epub" }, function(mode)
                modes[#modes + 1] = mode == nil and "none" or mode
            end)
            TestRunner:assertEqual(asked, true, "the previous book has an X-Ray: the ask shows")
        end)
    BD.new = orig_new
    XrayMerge.ASK_BEFORE_CREATE = false
    if not ok_run then error(err, 0) end
    TestRunner:assertTrue(captured.title:find("carried into this book's X-Ray on its own", 1, true) ~= nil,
        "the dialog says the carry is automatic")
    TestRunner:assertTrue(captured.title:find("\226\128\148", 1, true) == nil, "no em dash in the text")
    local labels = {}
    for i, row in ipairs(captured.buttons) do
        labels[i] = row[1].text
        row[1].callback()
    end
    TestRunner:assertEqual(labels[1], "Just this book", "the free choice is first")
    TestRunner:assertEqual(labels[2], "Also AI merge when done (1 request)")
    TestRunner:assertEqual(labels[3], "AI merge the series (2 requests)",
        "vol2 never merged vol1, so the chain is offered with its request count")
    TestRunner:assertEqual(labels[4], "Cancel")
    TestRunner:assertEqual(table.concat(modes, ","), "none,single,chain,cancel", "each button's answer")
    TestRunner:assertEqual(captured.dismissable, false, "a tap outside never abandons the create silently")
end)

TestRunner:test("the naming canon rides every fresh create, whatever the ask's answer (B394 slice 3)", function()
    local info = debug.getinfo(1, "S")
    local root = info.source:match("@?(.*)/tests/unit/[^/]+$") or "."
    local f = assert(io.open(root .. "/koassistant/ui/dialogs.lua", "r"))
    local src = f:read("*a")
    f:close()
    -- The ask's callback: every answer but Cancel injects, then sends
    TestRunner:assertTrue(src:find('if mode == "cancel" then return end\n'
        .. '                message_data._precreate_fold_asked = true\n'
        .. '                if mode then message_data._fold_after_create = mode end\n'
        .. '                injectNamingCanon()\n'
        .. '                runPreSendWarnings()', 1, true) ~= nil,
        "accepting or declining the merge, the canon is injected before the send")
    -- No ask (the nearest book has no X-Ray but an earlier one does): still injected
    TestRunner:assertTrue(src:find("if asked then return nil end -- continuation via the ask's callback\n"
        .. "        injectNamingCanon()", 1, true) ~= nil, "and when no dialog applies")
    -- One copy: the background branch calls the same function
    local _first, count = src:gsub("XrayMerge%.namingCanonBlock%(", "")
    TestRunner:assertEqual(count, 1, "one injection site, shared by the attended and the background create")
end)

print("")
print("  [series-identity round: prompt hardening + naming canon + manual wake]")

TestRunner:test("cross-book prompt carries the identity-matching instruction", function()
    TestRunner:assertTrue(
        XrayMerge.CROSS_BOOK_DELTA_PROMPT:find("Entity matching is the core", 1, true) ~= nil,
        "the resolution task is stated, not just the delta format")
    TestRunner:assertTrue(
        XrayMerge.CROSS_BOOK_DELTA_PROMPT:find("prefer the alias bridge", 1, true) ~= nil,
        "ambiguity guidance present")
end)

TestRunner:test("namingCanonBlock: identity handles only, canon categories only", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local source = XrayParser.parse([[{
      "type": "fiction",
      "characters": [
        {"name": "Mira Alvsund", "aliases": ["the Keeper", "Alvsund", "Mira"],
         "description": "SECRET-DESCRIPTION"},
        {"name": "The boy", "description": "A curious child."}
      ],
      "themes": [{"name": "Isolation and Duty", "description": "Excluded label."}],
      "lexicon": [{"term": "Greenlight", "definition": "A flare."}],
      "__dormant": [
        {"name": "Old Tove", "category": "characters", "source": "vol0"},
        {"name": "Story Arc Thing", "category": "timeline", "source": "vol0"}
      ]
    }]])
    local block = XrayMerge.namingCanonBlock(source, "The Lamp")
    TestRunner:assertTrue(block:find("The Lamp", 1, true) ~= nil, "source book named")
    TestRunner:assertTrue(block:find("ALIAS BRIDGE", 1, true) ~= nil, "framing present")
    -- The entry's NAME comes from this book; the earlier name is a link, not a
    -- title (2026-08-07 maintainer: an X-Ray is a companion to THIS book)
    TestRunner:assertTrue(block:find("way THIS book names it", 1, true) ~= nil,
        "names come from the book being read")
    TestRunner:assertTrue(block:find("Never rename an entry", 1, true) ~= nil,
        "renaming to match the earlier book is forbidden outright")
    TestRunner:assertTrue(block:find("aliases", 1, true) ~= nil,
        "the earlier name lands in aliases, which is what wake/merge match on")
    TestRunner:assertTrue(block:find("Mira Alvsund (the Keeper, Alvsund)", 1, true) ~= nil,
        "name + first two aliases, third dropped")
    TestRunner:assertTrue(block:find("The boy", 1, true) ~= nil, "unnamed-handle entity listed")
    TestRunner:assertTrue(block:find("Greenlight", 1, true) ~= nil, "lexicon terms listed")
    TestRunner:assertTrue(block:find("Old Tove", 1, true) ~= nil,
        "the predecessor's own dormant handles ride (transitive)")
    TestRunner:assertTrue(block:find("Isolation and Duty", 1, true) == nil,
        "themes never steer another book's naming")
    TestRunner:assertTrue(block:find("Story Arc Thing", 1, true) == nil,
        "non-canon dormant categories excluded")
    TestRunner:assertTrue(block:find("SECRET%-DESCRIPTION") == nil,
        "identity handles only — never content")
    TestRunner:assertTrue(XrayMerge.namingCanonBlock({ type = "fiction" }, "X") == nil,
        "nothing to list -> nil, no empty frame")
    -- Book info on None names no book: the earlier volume's title would name
    -- the series (B1003)
    local unnamed = XrayMerge.namingCanonBlock(source, nil)
    TestRunner:assertTrue(unnamed:find("part of the same series as another book, whose X-Ray already exists", 1, true) ~= nil,
        "no title: another book")
    TestRunner:assertTrue(unnamed:find("The Lamp", 1, true) == nil and unnamed:find("Mira Alvsund", 1, true) ~= nil,
        "the names still ride")
    local f = assert(io.open("koassistant/ui/dialogs.lua", "r"))
    local dialogs = f:read("*a")
    f:close()
    TestRunner:assertTrue(dialogs:find("namingCanonBlock(src.parsed,\n            message_data._book_info_level ~= \"none\" and src.title or nil,", 1, true) ~= nil,
        "the request hands the title over only where a book may be named")
end)

local MANUAL_WAKE_JSON = [[{
  "type": "fiction",
  "characters": [
    {"name": "Tobias Renn", "aliases": ["Toby"], "description": "Found the gullstone."},
    {"name": "Kell Damsgard", "description": "The harbormaster."}
  ],
  "lexicon": [{"term": "Turning", "definition": "The sea deciding something."}],
  "__dormant": [
    {"name": "The boy", "category": "characters",
     "description": "A curious child at the light.", "source": "The Lamp",
     "background": [{"source": "The Lamp", "text": "Asked about everything."}]},
    {"name": "Greenlight", "category": "lexicon",
     "description": "A green flare, neither warning nor invitation.", "source": "The Lamp"}
  ]
}]]

TestRunner:test("removeStub: positional identity, name-verified, ambiguity refused", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local data = XrayParser.parse(MANUAL_WAKE_JSON)
    local stub = XrayParser.removeStub(data, 1, "The boy")
    TestRunner:assertEqual(stub and stub.name, "The boy", "index+name match removes")
    TestRunner:assertEqual(#data[XrayParser.DORMANT_KEY], 1, "one stub left")
    TestRunner:assertTrue(XrayParser.removeStub(data, 5, "Nobody") == nil, "unknown name refused")
    local stub2 = XrayParser.removeStub(data, 9, "Greenlight")
    TestRunner:assertEqual(stub2 and stub2.name, "Greenlight",
        "stale index falls back to the unambiguous name scan")
    TestRunner:assertTrue(data[XrayParser.DORMANT_KEY] == nil, "empty ledger key dropped")
end)

TestRunner:test("wakeStubInto: reader-asserted identity — background + aliases fold in", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local data = XrayParser.parse(MANUAL_WAKE_JSON)
    local ok2 = XrayParser.wakeStubInto(data, 1, "The boy", "characters", "Tobias Renn")
    TestRunner:assertTrue(ok2, "wake into existing entry succeeds")
    local toby = data.characters[1]
    TestRunner:assertEqual(toby.description, "Found the gullstone.", "native description untouched")
    TestRunner:assertTrue(type(toby.background) == "table" and #toby.background == 1,
        "carried history attached (per-source, description wins the slot)")
    TestRunner:assertEqual(toby.background[1].source, "The Lamp", "source label kept")
    local has_alias = false
    for _i, a in ipairs(toby.aliases) do
        if a == "The boy" then has_alias = true end
    end
    TestRunner:assertTrue(has_alias, "the stub name becomes an alias — mentions now match")
    TestRunner:assertEqual(#data[XrayParser.DORMANT_KEY], 1, "stub left the ledger")
    TestRunner:assertTrue(
        not XrayParser.wakeStubInto(data, 1, "Greenlight", "characters", "Nobody Here"),
        "unknown target refused, stub kept")
    TestRunner:assertEqual(#data[XrayParser.DORMANT_KEY], 1, "refusal keeps the ledger intact")
end)

TestRunner:test("promoteStub: stub becomes a visible entry in its own category", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local data = XrayParser.parse(MANUAL_WAKE_JSON)
    TestRunner:assertTrue(XrayParser.promoteStub(data, 1, "The boy"), "character promotes")
    TestRunner:assertEqual(#data.characters, 3, "new visible entry")
    local boy = data.characters[3]
    TestRunner:assertEqual(boy.name, "The boy", "name kept")
    TestRunner:assertEqual(boy.description, "A curious child at the light.", "description verbatim")
    TestRunner:assertTrue(type(boy.background) == "table" and boy.background[1].source == "The Lamp",
        "ancestor lines keep their labels")
    TestRunner:assertTrue(XrayParser.promoteStub(data, 1, "Greenlight"), "lexicon stub promotes")
    local term = data.lexicon[2]
    TestRunner:assertEqual(term.term, "Greenlight", "lexicon shape: term, not name")
    TestRunner:assertEqual(term.definition, "A green flare, neither warning nor invitation.",
        "lexicon shape: definition")
    TestRunner:assertTrue(data[XrayParser.DORMANT_KEY] == nil, "ledger emptied and dropped")
end)

print("")
print("  [round 25: cross-book identity resolution for group navigation]")

local GROUP_NAV_JSON = [[{
  "type": "fiction",
  "characters": [
    {"name": "Alvsund", "aliases": ["The Keeper", "Mira"], "description": "Kept the light."},
    {"name": "Kell Damsgard", "description": "The harbormaster."}
  ],
  "locations": [{"name": "Saltrest", "description": "A coastal town."}],
  "lexicon": [{"term": "Turning", "definition": "The sea deciding something."}],
  "conclusion": {"summary": "It ends."},
  "__dormant": [
    {"name": "Tobias Renn", "aliases": ["Toby"], "category": "characters",
     "description": "Found the gullstone.", "source": "Gullstone"}
  ]
}]]

TestRunner:test("findByIdentity: matches by alias, across the categories of one family", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local data = XrayParser.parse(GROUP_NAV_JSON)
    local item, cat, idx = XrayParser.findByIdentity(data, { "Mira Alvsund", "the keeper" }, "characters")
    TestRunner:assertEqual(item and item.name, "Alvsund", "alias bridges the drifted name")
    TestRunner:assertEqual(cat, "characters", "owning category returned")
    TestRunner:assertEqual(idx, 1, "index returned for nav context")
    -- Category drift inside a family: a key figure elsewhere is this book's character
    local item1, cat1 = XrayParser.findByIdentity(data, { "Kell Damsgard" }, "key_figures")
    TestRunner:assertEqual(item1 and item1.name, "Kell Damsgard", "found in the family's other category")
    TestRunner:assertEqual(cat1, "characters", "reports where it actually lives")
    -- Another family is another entry (the wake-pass's rule, round 26): a
    -- person called "Saltrest" is not the town
    TestRunner:assertTrue(XrayParser.findByIdentity(data, { "Saltrest" }, "characters") == nil,
        "not across families")
    local item2, cat2 = XrayParser.findByIdentity(data, { "Saltrest" }, nil)
    TestRunner:assertEqual(item2 and item2.name, "Saltrest", "with no category: every category")
    TestRunner:assertEqual(cat2, "locations")
    TestRunner:assertTrue(XrayParser.findByIdentity(data, { "the Turning", "Turning" }, "characters") == nil,
        "a character's alias is not this book's term")
    -- Lexicon uses term, not name
    local item3, cat3 = XrayParser.findByIdentity(data, { "Turning" }, nil)
    TestRunner:assertEqual(cat3, "lexicon", "term-keyed categories match too")
    TestRunner:assertTrue(item3 ~= nil, "lexicon item returned")
    TestRunner:assertTrue(XrayParser.findByIdentity(data, { "Nobody At All" }, nil) == nil,
        "no match -> nil (caller falls back a level)")
    TestRunner:assertTrue(XrayParser.findByIdentity(data, {}, nil) == nil, "no handles -> nil")
end)

TestRunner:test("findByIdentity: singleton categories never match", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local data = XrayParser.parse(GROUP_NAV_JSON)
    -- "conclusion" is a singleton (no navigable entity list) — a stray handle
    -- must not land the reader on it
    TestRunner:assertTrue(XrayParser.findByIdentity(data, { "Conclusion" }, nil) == nil,
        "singletons excluded from identity matching")
end)

TestRunner:test("findDormantByIdentity: carried entity is the honest landing", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local data = XrayParser.parse(GROUP_NAV_JSON)
    local stub, idx = XrayParser.findDormantByIdentity(data, { "Toby" })
    TestRunner:assertEqual(stub and stub.name, "Tobias Renn", "matched by alias in the ledger")
    TestRunner:assertEqual(idx, 1, "ledger index returned for the detail view")
    TestRunner:assertTrue(XrayParser.findDormantByIdentity(data, { "Kell Damsgard" }) == nil,
        "an ACTIVE entity is not a dormant hit")
    TestRunner:assertTrue(
        XrayParser.findDormantByIdentity({ type = "fiction" }, { "Toby" }) == nil,
        "no ledger -> nil")
    TestRunner:assertEqual((XrayParser.findDormantByIdentity(data, { "Toby" }, "key_figures") or {}).name,
        "Tobias Renn", "a category of the row's family finds it")
    TestRunner:assertTrue(XrayParser.findDormantByIdentity(data, { "Toby" }, "lexicon") == nil,
        "another family's category does not")
end)

-- Two people of one book can go by one name: the strongest claim decides who
-- is meant, not who stands first (B1033)
local SHARED = { "Elias Marsh", "the Captain" }

TestRunner:test("findByIdentity: of several who share a name, the one who is meant", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local data = { type = "fiction", characters = {
        { name = "Tobias Voss", aliases = { "the Captain", "the Ferryman" } },
        { name = "Old Marsh", aliases = { "the Captain" } },
        { name = "Elias Marsh", aliases = { "the Captain" } },
    } }
    local function found(names)
        local item, _key, at = XrayParser.findByIdentity(data, names, "characters")
        return item and item.name .. " " .. at
    end
    TestRunner:assertEqual(found(SHARED), "Elias Marsh 3", "his own main name, though two above share the other")
    TestRunner:assertEqual(found({ "The Pilot", "the Captain", "Elias Marsh" }), "Elias Marsh 3",
        "a main name that is one of his other names")
    TestRunner:assertEqual(found({ "The Ferryman", "the Captain" }), "Tobias Voss 1", "the one who lists his main name")
    TestRunner:assertEqual(found({ "Nobody Here", "the Captain" }), "Tobias Voss 1",
        "the shared name alone: the first who has it")
    -- The carried list
    local ledger = { type = "fiction", characters = {}, __dormant = {
        { name = "Tobias Voss", aliases = { "the Captain" }, category = "characters" },
        { name = "Elias Marsh", aliases = { "the Captain" }, category = "characters" },
    } }
    local stub, at = XrayParser.findDormantByIdentity(ledger, SHARED, "characters")
    TestRunner:assertEqual(stub and stub.name .. " " .. at, "Elias Marsh 2")
end)

TestRunner:test("findByIdentity: who is somebody else in the X-Ray the search is from is not him", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local there = { type = "fiction", characters = { { name = "Tobias Voss", aliases = { "the Captain" } } } }
    local asked
    local function found(data, names, ...)
        local own = { type = "fiction", characters = { ... }, lexicon = { { term = "Tobias Voss" } } }
        asked = 0
        local item = XrayParser.findByIdentity(data, names, "characters", nil, function()
            asked = asked + 1
            return own
        end)
        return item and item.name
    end
    local marsh = { name = "Elias Marsh", aliases = { "the Captain" } }
    local voss = { name = "Tobias Voss", aliases = { "the Captain" } }
    TestRunner:assertEqual(found(there, SHARED, marsh, voss), nil, "the only captain there is the other man of this one")
    TestRunner:assertEqual(found(there, { "Tobias Voss", "the Captain" }, marsh, voss), "Tobias Voss")
    TestRunner:assertEqual(asked, 0, "the same main name: this one's X-Ray is not even read")
    -- He has another main name by now, and lists the old one
    local renamed = { name = "Captain Voss", aliases = { "Tobias Voss", "the Captain" } }
    TestRunner:assertEqual(found(there, SHARED, marsh, renamed), nil)
    TestRunner:assertEqual(found(there, { "Captain Voss", "Tobias Voss", "the Captain" }, marsh, renamed), "Tobias Voss")
    -- Nobody here has a stronger claim on him (a term of that name is no person)
    TestRunner:assertEqual(found(there, SHARED, marsh), "Tobias Voss", "the shared name stands")
    TestRunner:assertEqual(found(there, SHARED, marsh, { name = "Old Marsh", aliases = { "the Captain" } }),
        "Tobias Voss", "an equal claim is no stronger one")
    -- The next who shares the name, when the first is somebody else
    local two = { type = "fiction", characters = { there.characters[1], { name = "The Pilot", aliases = { "the Captain" } } } }
    TestRunner:assertEqual(found(two, SHARED, marsh, voss), "The Pilot")
    TestRunner:assertEqual((XrayParser.findByIdentity(there, SHARED, "characters", nil, function() return false end)
        or {}).name, "Tobias Voss", "no X-Ray of its own to ask")
end)

TestRunner:test("wakeDormant, enrichFromStubs: an earlier book's text goes to the one who is meant (B1033)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    -- Above him stands one who goes by the shared name, and by his
    local function book(row)
        return { type = "fiction", characters = {
            { name = "Tobias Voss", aliases = { "the Captain", "Elias Marsh" } },
            { name = "Elias Marsh", aliases = { "the Captain" } } },
            __dormant = { row } }
    end
    local function row(name, ...)
        return { name = name, aliases = { ... }, category = "characters", source = "Vol 1", file = "/1",
            description = "Learned to row." }
    end
    local function told(data)
        local out = {}
        for _idx, item in ipairs(data.characters) do
            if item.background then out[#out + 1] = item.name .. ": " .. item.background[1].text end
        end
        return table.concat(out, " | ")
    end
    for _idx, r in ipairs({ row("Elias Marsh", "the Captain"), row("The Cabin Boy", "the Captain", "Elias Marsh") }) do
        local data = book(r)
        TestRunner:assertEqual(#XrayParser.wakeDormant(data), 1)
        TestRunner:assertEqual(told(data), "Elias Marsh: Learned to row.", "the carry, for " .. r.name)
        data = book()
        TestRunner:assertEqual(XrayParser.enrichFromStubs(data, { r }), 1)
        TestRunner:assertEqual(told(data), "Elias Marsh: Learned to row.", "the first seed, for " .. r.name)
    end
    -- The shared name alone is nobody's, at the carry as at the seed (B1026)
    local data = book(row("The Pilot", "the Captain"))
    TestRunner:assertEqual(#XrayParser.wakeDormant(data), 0)
    TestRunner:assertEqual(told(data), "")
    data = book()
    TestRunner:assertEqual(XrayParser.enrichFromStubs(data, { row("The Pilot", "the Captain") }), 0)
end)

-- Which entry of this book a carried row is: one rule for the carry, the seed
-- and what counts as already here (B1026)
local function whoIs(data, rows, arriving)
    local XrayParser = require("koassistant.xray.xray_parser")
    local whose = XrayParser.entriesOfRows(data, rows, arriving)
    local out = {}
    for i, row in ipairs(rows) do
        out[i] = row.name .. ": " .. (whose[i] and (whose[i].name or whose[i].term) .. (whose[i].tag or "") or "nobody")
    end
    return table.concat(out, ", ")
end
local function person(name, ...) return { name = name, aliases = { ... } } end
local function rowOf(book, name, ...)
    return { name = name, aliases = { ... }, category = "characters", description = "Of " .. name .. ".",
        source = "Vol " .. book, file = "/" .. book }
end

TestRunner:test("entriesOfRows: a main name on one side is him, a nickname the two share is nobody (B1026)", function()
    local data = { type = "fiction", characters = { person("Elias Marsh", "the Captain") } }
    TestRunner:assertEqual(whoIs(data, { rowOf(1, "Tobias Voss", "the Captain") }), "Tobias Voss: nobody")
    TestRunner:assertEqual(whoIs(data, { rowOf(1, "ELIAS MARSH") }), "ELIAS MARSH: Elias Marsh", "the same main name")
    TestRunner:assertEqual(whoIs(data, { rowOf(1, "The Captain") }), "The Captain: Elias Marsh", "a name he has here")
    TestRunner:assertEqual(whoIs(data, { rowOf(1, "The Pilot", "Elias Marsh") }), "The Pilot: Elias Marsh",
        "his name is one the other goes by there")
    TestRunner:assertEqual(whoIs(data, { rowOf(1, "Nobody Here") }), "Nobody Here: nobody")
end)

TestRunner:test("entriesOfRows: where two fit alike it is the one who has that book's history, else nobody (B1026)", function()
    local function mishal(tag, book)
        return { name = "Mishal", tag = tag, background = book and { { source = "Vol " .. book, file = "/" .. book, text = "x" } } }
    end
    local function here(a, b) return { type = "fiction", characters = { a, b } } end
    TestRunner:assertEqual(whoIs(here(mishal(" the first"), mishal(" the second")), { rowOf(1, "Mishal") }),
        "Mishal: nobody", "two of one name")
    TestRunner:assertEqual(whoIs(here(mishal(" the first"), mishal(" the second", 1)), { rowOf(1, "Mishal") }),
        "Mishal: Mishal the second")
    TestRunner:assertEqual(whoIs(here(mishal(" the first"), mishal(" the second", 2)), { rowOf(1, "Mishal") }),
        "Mishal: nobody", "another book's history says nothing of this one")
    -- Two who list the row's name; two whose names the row lists
    TestRunner:assertEqual(whoIs(here(person("Tobias Voss", "the Captain"), person("Elias Marsh", "the Captain")),
        { rowOf(1, "The Captain") }), "The Captain: nobody")
    TestRunner:assertEqual(whoIs(here(person("Tobias Voss"), person("Elias Marsh")),
        { rowOf(1, "The Pilot", "Tobias Voss", "Elias Marsh") }), "The Pilot: nobody")
    -- (one name said twice is one)
    TestRunner:assertEqual(whoIs(here(person("Tobias Voss"), person("Elias Marsh")),
        { rowOf(1, "The Pilot", "Tobias Voss", "tobias voss") }), "The Pilot: Tobias Voss")
end)

TestRunner:test("entriesOfRows: a main name here that two of one book go by is neither of them (B1026)", function()
    local function captain(line)
        return { type = "fiction", characters = { { name = "The Captain", background = line and { line } } } }
    end
    local voss, marsh = rowOf(1, "Tobias Voss", "the Captain"), rowOf(1, "Elias Marsh", "the Captain")
    TestRunner:assertEqual(whoIs(captain(), { voss }), "Tobias Voss: The Captain", "that book's only captain")
    TestRunner:assertEqual(whoIs(captain(), { voss, marsh }), "Tobias Voss: nobody, Elias Marsh: nobody")
    TestRunner:assertEqual(whoIs(captain(), { voss, rowOf(1, "The Captain") }), "Tobias Voss: nobody, The Captain: The Captain",
        "that book has a captain of the name itself")
    TestRunner:assertEqual(whoIs(captain(), { voss, rowOf(2, "Elias Marsh", "the Captain") }),
        "Tobias Voss: The Captain, Elias Marsh: The Captain", "each book's only captain: two books may name him apart")
    -- The one who was joined before the other came
    TestRunner:assertEqual(whoIs(captain({ source = "Vol 1", file = "/1", text = "Of Elias Marsh." }), { voss }),
        "Tobias Voss: nobody", "the entry has another of that book's people already")
    TestRunner:assertEqual(whoIs(captain({ source = "Vol 1", file = "/1", text = "Of Tobias Voss." }), { voss }),
        "Tobias Voss: The Captain", "or him: a second run finds him again")
    TestRunner:assertEqual(whoIs(captain({ source = "Vol 2", file = "/2", text = "Of Elias Marsh." }), { voss }),
        "Tobias Voss: The Captain")
end)

TestRunner:test("entriesOfRows: families, a row of no category, a Never pair, entries on their way in (B1026)", function()
    local data = { type = "fiction", characters = { person("Tobias Voss", "the Captain"), person("Elias Marsh", "the Pilot") },
        lexicon = { { term = "Warden" } } }
    local warden = rowOf(1, "the Warden", "Warden")
    TestRunner:assertEqual(whoIs(data, { warden }), "the Warden: nobody", "a person is not this book's word")
    warden.category = "lexicon"
    TestRunner:assertEqual(whoIs(data, { warden }), "the Warden: Warden")
    warden.category = nil
    TestRunner:assertEqual(whoIs(data, { warden, rowOf(1, "Elias Marsh") }), "the Warden: Warden, Elias Marsh: Elias Marsh",
        "a row from before categories were kept meets every entry")
    local figure = rowOf(1, "Elias Marsh")
    figure.category = "key_figures"
    TestRunner:assertEqual(whoIs(data, { figure }), "Elias Marsh: Elias Marsh", "one family under two names")
    local both = rowOf(1, "The Cabin Boy", "Tobias Voss", "Elias Marsh")
    both.never_with = { "Tobias Voss" }
    TestRunner:assertEqual(whoIs(data, { both }), "The Cabin Boy: Elias Marsh", "kept apart from the one: the other")
    TestRunner:assertEqual(whoIs(data, { rowOf(1, "Petra Lund") }, { characters = { person("Petra Lund") } }),
        "Petra Lund: Petra Lund", "one who arrives in this very answer is here")
    TestRunner:assertEqual(whoIs({ type = "fiction" }, {}), "")
end)

TestRunner:test("populateDormant: whoever is not joined stands on the carried list, and a second run changes nothing (B1026)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local source = { type = "fiction", characters = {
        { name = "Captain Voss", aliases = { "the Captain" }, description = "Drowned." },
        { name = "Petra Lund", description = "Kept the orchard." } } }
    for _idx, enrich in ipairs({ true, false }) do
        local base = { type = "fiction", characters = { person("Elias Marsh", "the Captain"), person("Petra Lund") } }
        local function carried()
            local out = {}
            for i, row in ipairs(base[XrayParser.DORMANT_KEY] or {}) do out[i] = row.name end
            return table.concat(out, ", ")
        end
        local added, changed = XrayMerge.populateDormant(base, nil, source, "Vol 1", "/1", nil, nil, nil, enrich)
        TestRunner:assertEqual(added .. "/" .. changed, enrich and "1/1" or "1/0")
        TestRunner:assertEqual(carried(), "Captain Voss", "neither joined nor lost")
        TestRunner:assertEqual(base.characters[1].background, nil, "nothing of his on the other captain's page")
        TestRunner:assertEqual((base.characters[2].background or {})[1] ~= nil, enrich, "who is here gets what that book says")
        added, changed = XrayMerge.populateDormant(base, nil, source, "Vol 1", "/1", nil, nil, nil, enrich)
        TestRunner:assertEqual(added .. "/" .. changed, "0/0")
    end
end)

TestRunner:test("findByIdentity, findDormantByIdentity: whether the two are surely one (B1026)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local data = { type = "fiction", characters = { person("Tobias Voss", "the Captain"), person("Elias Marsh", "the Captain") },
        __dormant = { rowOf(1, "The Pilot", "the Steersman") } }
    local function found(...)
        local item, _key, _at, unsure = XrayParser.findByIdentity(data, { ... }, "characters")
        return (item and item.name or "nobody") .. (unsure and "?" or "")
    end
    TestRunner:assertEqual(found("Elias Marsh", "the Captain"), "Elias Marsh")
    TestRunner:assertEqual(found("Old Marsh", "Elias Marsh"), "Elias Marsh", "his main name, one of the other's")
    TestRunner:assertEqual(found("The Boatswain", "the Captain"), "Tobias Voss?", "a nickname they share")
    TestRunner:assertEqual(found("The Captain"), "Tobias Voss?", "two who go by it")
    TestRunner:assertEqual(found("The Boatswain", "Tobias Voss", "Elias Marsh"), "Tobias Voss", "both names are his own")
    local function carried(...)
        local row, _at, unsure = XrayParser.findDormantByIdentity(data, { ... }, "characters")
        return (row and row.name or "nobody") .. (unsure and "?" or "")
    end
    TestRunner:assertEqual(carried("The Steersman"), "The Pilot")
    TestRunner:assertEqual(carried("The Boatswain", "the Steersman"), "The Pilot?")
end)

TestRunner:test("populateDormant: a source entry is already here only as an entry of its family", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local XrayMerge = require("koassistant.xray.xray_merge")
    -- the device fixture's pair: this book's term "Warden", the earlier
    -- book's character "the Warden" (alias "Warden")
    local base = XrayParser.parse([[{
      "type": "fiction",
      "characters": [{"name": "Gil Rook", "description": "Grafts the rows."}],
      "lexicon": [{"term": "Warden", "definition": "The keeper of a flooded grove."}]
    }]])
    local source = XrayParser.parse([[{
      "type": "fiction",
      "characters": [
        {"name": "the Warden", "aliases": ["Warden"], "description": "Inspects the ferry manifests."},
        {"name": "Gil", "aliases": ["Gil Rook"], "description": "A grafter."}
      ]
    }]])
    XrayMerge.populateDormant(base, nil, source, "Vol 2", "/b/v2.epub", nil, "/b/v3.epub")
    local names = {}
    for _idx, s in ipairs(base[XrayParser.DORMANT_KEY] or {}) do names[s.name] = s.category end
    TestRunner:assertEqual(names["the Warden"], "characters", "carried beside the term it is not")
    TestRunner:assertTrue(names["Gil"] == nil, "a person already here as a person stays out")
end)

print("")
print("  [round 27: the carry ledger holds everything that can carry]")

TestRunner:test("populateDormant: analysis carries too, only append/singleton stays out", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local base = XrayParser.parse([[{
      "type": "fiction",
      "characters": [{"name": "Sanne Damsgard", "description": "Took her father's rounds."}],
      "themes": [{"name": "The Sea Decides", "description": "This book's own reading."}]
    }]])
    local source = XrayParser.parse([[{
      "type": "fiction",
      "characters": [{"name": "Kell Damsgard", "description": "The harbormaster."}],
      "locations": [{"name": "Blue Kettle", "description": "The inn."}],
      "lexicon": [{"term": "Gullstone", "definition": "A green-black stone."}],
      "themes": [
        {"name": "Myth versus Reality", "description": "That book's reading of itself."},
        {"name": "Uncovering Concealed Truths", "description": "Also that book's."}
      ],
      "timeline": [{"event": "The lamp fails", "description": "An append entry."}],
      "current_state": {"description": "Where that book's reader stands."}
    }]])
    local added = XrayMerge.populateDormant(base, nil, source, "Gullstone")
    local names = {}
    for _i, s in ipairs(base[XrayParser.DORMANT_KEY] or {}) do names[s.name] = s.category end
    TestRunner:assertEqual(added, 5, "entities AND analysis carry (round 27 full inclusion)")
    TestRunner:assertEqual(names["Kell Damsgard"], "characters", "character carried")
    TestRunner:assertEqual(names["Blue Kettle"], "locations", "location carried")
    TestRunner:assertEqual(names["Gullstone"], "lexicon", "lexicon term carried")
    TestRunner:assertEqual(names["Myth versus Reality"], "themes",
        "a theme carries as reading material — the reader asked to see it")
    TestRunner:assertEqual(names["Uncovering Concealed Truths"], "themes", "and this one")
    TestRunner:assertTrue(names["The lamp fails"] == nil,
        "timeline is an APPEND list of events: carrying every book's would pile up forever")
end)

TestRunner:test("populateDormant: existing and transitive analysis stubs are kept, not pruned", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    -- A ledger written before the filter existed, plus a source whose OWN
    -- ledger carries theme stubs down the chain
    local base = XrayParser.parse([[{
      "type": "fiction",
      "characters": [{"name": "Mira", "description": "The keeper."}],
      "__dormant": [
        {"name": "Isolation and Duty", "category": "themes", "source": "The Lamp"},
        {"name": "Old Tove", "category": "characters", "source": "The Lamp"},
        {"name": "Unclassified Relic", "source": "The Lamp"}
      ]
    }]])
    local source = XrayParser.parse([[{
      "type": "fiction",
      "characters": [{"name": "Ines Vardo", "description": "The doctor."}],
      "__dormant": [
        {"name": "Observation versus Interpretation", "category": "themes", "source": "Gullstone"},
        {"name": "Tobias Renn", "category": "characters", "source": "Gullstone"}
      ]
    }]])
    XrayMerge.populateDormant(base, nil, source, "What Vardo Knew")
    local names = {}
    for _i, s in ipairs(base[XrayParser.DORMANT_KEY] or {}) do names[s.name] = true end
    TestRunner:assertTrue(names["Isolation and Duty"], "existing theme stub survives")
    TestRunner:assertTrue(names["Observation versus Interpretation"],
        "the source's theme stub propagates down the chain like any other")
    TestRunner:assertTrue(names["Old Tove"], "existing entity stub kept")
    TestRunner:assertTrue(names["Tobias Renn"], "transitive entity stub carried")
    TestRunner:assertTrue(names["Ines Vardo"], "source active carried")
    TestRunner:assertTrue(names["Unclassified Relic"],
        "a stub with no category recorded is kept — never destroy what we cannot classify")
end)

TestRunner:test("wakeDormant: a carried character never wakes a same-named term", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    -- The device case: a dormant CHARACTER "Keeper" woke into a LEXICON entry
    -- "Keeper", so a glossary term absorbed a person's history and the actual
    -- person (Mira, aliased "The Keeper") got nothing.
    local data = XrayParser.parse([[{
      "type": "fiction",
      "characters": [{"name": "Mira", "aliases": ["The Keeper"], "description": "Kept the light."}],
      "lexicon": [{"term": "Keeper", "definition": "A formal role tending the lamp."}],
      "__dormant": [
        {"name": "Keeper", "category": "characters", "source": "Gullstone",
         "description": "Said nothing is ever found under the Rock."}
      ]
    }]])
    local woken = XrayParser.wakeDormant(data)
    TestRunner:assertEqual(#woken, 0, "no cross-family wake")
    TestRunner:assertTrue(data.lexicon[1].background == nil,
        "the glossary term did NOT absorb a person's history")
    TestRunner:assertEqual(#data[XrayParser.DORMANT_KEY], 1,
        "the stub stays carried, honestly, until a real person matches it")
end)

TestRunner:test("promoteStub / demoteToStub: the round trip is lossless", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local data = XrayParser.parse([[{
      "type": "fiction",
      "characters": [{"name": "Mira", "description": "The keeper."}],
      "__dormant": [
        {"name": "Tobias Renn", "aliases": ["Toby"], "category": "characters",
         "source": "The Lamp", "description": "The boy who watched the harbor.",
         "background": [{"source": "The Lamp", "text": "Rowed out every evening."}]}
      ]
    }]])
    TestRunner:assertTrue(XrayParser.promoteStub(data, 1, "Tobias Renn"), "promote ok")
    TestRunner:assertEqual(#data.characters, 2, "now a visible entry")
    TestRunner:assertEqual(#(data[XrayParser.DORMANT_KEY] or {}), 0, "and gone from the ledger")
    TestRunner:assertTrue(XrayParser.demoteToStub(data, "characters", "Tobias Renn"), "demote ok")
    TestRunner:assertEqual(#data.characters, 1, "removed from the category again")
    local back = (data[XrayParser.DORMANT_KEY] or {})[1]
    TestRunner:assertTrue(back ~= nil, "back in the ledger")
    TestRunner:assertEqual(back.name, "Tobias Renn", "same identity")
    TestRunner:assertEqual(back.aliases[1], "Toby", "aliases survive the round trip")
    TestRunner:assertEqual(back.source, "The Lamp",
        "source read back off the background, so the row reads as it did before")
    TestRunner:assertEqual(back.background[1].text, "Rowed out every evening.",
        "the earlier book's history is kept")
    -- A native entry of THIS book has no cross-book background: refused, since
    -- the carried list would mislabel it (the UI gate mirrors this)
    TestRunner:assertEqual(XrayParser.demoteToStub(data, "characters", "Mira"), false,
        "an entry with no carried background is not demotable")
end)

TestRunner:test("wakeDormant: an unmapped category is its own family (round 27)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    -- Full inclusion puts themes in the ledger, and themes have no family
    -- entry — without the fallback they would drop to the FLAT lookup and wake
    -- onto anything sharing the name, which is the "Keeper" bug all over again
    local data = XrayParser.parse([[{
      "type": "fiction",
      "characters": [{"name": "Mercy", "description": "A ship's cook."}],
      "themes": [{"name": "Exile", "description": "This book's reading."}],
      "__dormant": [
        {"name": "Mercy", "category": "themes", "source": "Book One",
         "description": "What the first book kept asking about."},
        {"name": "Exile", "category": "themes", "source": "Book One",
         "background": [{"source": "Book One", "text": "Ran through the whole voyage."}]}
      ]
    }]])
    local woken = XrayParser.wakeDormant(data)
    TestRunner:assertEqual(#woken, 1, "only the same-category match wakes")
    TestRunner:assertTrue(data.characters[1].background == nil,
        "a carried THEME never wakes onto a character that happens to share its name")
    TestRunner:assertTrue(data.themes[1].background ~= nil,
        "the theme that recurs by name does wake, onto the theme")
    TestRunner:assertEqual(#data[XrayParser.DORMANT_KEY], 1, "the unmatched stub stays carried")
end)

TestRunner:test("wakeDormant: drift WITHIN a family still bridges", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local data = XrayParser.parse([[{
      "type": "academic",
      "key_concepts": [],
      "foundations": [],
      "methodology": [],
      "findings": [],
      "referenced_works": [],
      "technical_terms": [{"term": "Gullstone", "definition": "A stone."}],
      "figures_data": [],
      "__dormant": [
        {"name": "Gullstone", "category": "lexicon", "source": "Gullstone",
         "description": "Green-black, warm on one face."}
      ]
    }]])
    local woken = XrayParser.wakeDormant(data)
    TestRunner:assertEqual(#woken, 1, "lexicon -> technical_terms is the same family")
    TestRunner:assertTrue(type(data.technical_terms[1].background) == "table",
        "carried history landed on the term")
end)

TestRunner:test("populateDormant folds one entity carried under two names; a re-seed is a no-op (#90, 2026-09-09)", function()
    local base = { type = "fiction", characters = { { name = "Hero", description = "h" } } }
    local src_a = { type = "fiction", characters = {
        { name = "ミラ", aliases = { "ミラ・エル・ソーン" }, description = "young mage" } } }
    local src_b = { type = "fiction", characters = {
        { name = "ミラ・エル・ソーン", aliases = { "ミラ" }, description = "now a master" } } }
    local a1 = XrayMerge.populateDormant(base, nil, src_a, "Vol 3a", "/a", nil, "/target")
    local a2, r2 = XrayMerge.populateDormant(base, nil, src_b, "Vol 3b", "/b", nil, "/target")
    TestRunner:assertEqual(a1, 1, "first source adds the stub")
    TestRunner:assertTrue(a2 + r2 > 0, "second source reports a change (the fold)")
    local L = base.__dormant
    TestRunner:assertEqual(#L, 1, "one carried row")
    TestRunner:assertEqual(L[1].name, "ミラ", "nearest source's name kept")
    TestRunner:assertEqual(L[1].aliases[1], "ミラ・エル・ソーン", "full name is an alias")
    TestRunner:assertEqual(L[1].background[1].source, "Vol 3b", "the other volume's description carried as a line")
    local a3, r3 = XrayMerge.populateDormant(base, nil, src_b, "Vol 3b", "/b", nil, "/target")
    TestRunner:assertEqual(a3 + r3, 0, "re-seeding the same source changes nothing (dry-run stays quiet)")
    TestRunner:assertEqual(#base.__dormant, 1, "still one row")
end)

TestRunner:test("unionLedger: outgoing-only stubs join the incoming ledger (F1, B278)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local prev = XrayParser.parse([[{
      "type": "fiction",
      "characters": [{"name": "Tamsin", "description": "live"}],
      "__dormant": [
        {"name": "Dorrit", "category": "characters", "source": "Vol 2", "file": "/b/vol2.epub",
         "description": "A ferry clerk.", "aliases": ["the clerk"]},
        {"name": "Saltmere", "category": "locations", "source": "Vol 2", "description": "A port."}
      ]
    }]])
    local rung = XrayParser.parse([[{
      "type": "fiction",
      "characters": [{"name": "Tamsin", "description": "rung"}],
      "__dormant": [
        {"name": "Saltmere", "category": "locations", "source": "Vol 2", "description": "A port."}
      ]
    }]])
    local added, refreshed = XrayMerge.unionLedger(prev, rung)
    TestRunner:assertEqual(added, 1, "the fold-after-build stub joins")
    TestRunner:assertEqual(refreshed, 1, "the stub present in both is refreshed")
    local ledger = rung[XrayParser.DORMANT_KEY]
    TestRunner:assertEqual(#ledger, 2, "no duplicates")
    local dorrit
    for _i, s in ipairs(ledger) do if s.name == "Dorrit" then dorrit = s end end
    TestRunner:assertTrue(dorrit ~= nil, "the outgoing-only stub is in the incoming ledger")
    TestRunner:assertEqual(dorrit.description, "A ferry clerk.", "stub content intact")
    TestRunner:assertEqual(dorrit.aliases[1], "the clerk", "aliases intact")
    TestRunner:assertEqual(dorrit.file, "/b/vol2.epub", "identity key intact")
end)

TestRunner:test("unionLedger: a stub in both takes the outgoing version, aliases and background unioned", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local prev = XrayParser.parse([[{
      "type": "fiction",
      "characters": [{"name": "Tamsin", "description": "live"}],
      "__dormant": [
        {"name": "Elias", "category": "characters", "source": "Vol 2", "description": "NEWER text.",
         "aliases": ["the ferryman"],
         "background": [{"source": "Vol 1", "text": "from vol 1"}]}
      ]
    }]])
    local rung = XrayParser.parse([[{
      "type": "fiction",
      "characters": [{"name": "Tamsin", "description": "rung"}],
      "__dormant": [
        {"name": "elias", "category": "characters", "source": "Vol 2", "description": "older text.",
         "aliases": ["Eli"],
         "background": [{"source": "Vol 0", "text": "from vol 0"}]}
      ]
    }]])
    local added, refreshed = XrayMerge.unionLedger(prev, rung)
    TestRunner:assertEqual(added, 0, "nothing new")
    TestRunner:assertEqual(refreshed, 1, "case-insensitive name match refreshes")
    local s = rung[XrayParser.DORMANT_KEY][1]
    TestRunner:assertEqual(s.name, "Elias", "outgoing spelling wins")
    TestRunner:assertEqual(s.description, "NEWER text.", "outgoing description wins")
    TestRunner:assertEqual(#s.aliases, 2, "aliases unioned")
    TestRunner:assertEqual(s.aliases[1], "the ferryman", "the reader's alias edit leads")
    TestRunner:assertEqual(s.aliases[2], "Eli", "the rung's alias kept")
    TestRunner:assertEqual(#s.background, 2, "background lines from both sources")
end)

TestRunner:test("unionLedger: no outgoing ledger is a no-op; the wake-pass after it is idempotent", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local prev0 = XrayParser.parse('{"type":"fiction","characters":[{"name":"A","description":"x"}]}')
    local rung0 = XrayParser.parse('{"type":"fiction","characters":[{"name":"A","description":"y"}]}')
    local a, r = XrayMerge.unionLedger(prev0, rung0)
    TestRunner:assertEqual(a + r, 0, "nothing to union")
    TestRunner:assertEqual(rung0[XrayParser.DORMANT_KEY], nil, "no ledger conjured")
    -- The rung already NAMED (and woke) a stub the outgoing live still carries:
    -- the union re-adds it, the wake-pass folds it again with fill-gaps-only
    -- background — one line, no duplicate, stub gone
    local prev = XrayParser.parse([[{
      "type": "fiction",
      "characters": [{"name": "Tamsin", "description": "live"}],
      "__dormant": [{"name": "Orrin", "category": "characters", "source": "Vol 2",
        "description": "A smuggler."}]
    }]])
    local rung = XrayParser.parse([[{
      "type": "fiction",
      "characters": [{"name": "Orrin", "description": "This book's read.",
        "background": [{"source": "Vol 2", "text": "A smuggler."}]}]
    }]])
    XrayMerge.unionLedger(prev, rung)
    TestRunner:assertEqual(#rung[XrayParser.DORMANT_KEY], 1, "re-added before the wake-pass")
    local woken = XrayParser.wakeDormant(rung)
    TestRunner:assertEqual(#woken, 1, "woken again")
    TestRunner:assertEqual(rung[XrayParser.DORMANT_KEY], nil, "and gone from the ledger")
    TestRunner:assertEqual(#rung.characters[1].background, 1, "no duplicate background line")
    TestRunner:assertEqual(rung.characters[1].description, "This book's read.", "description untouched")
end)

TestRunner:test("carryActiveBackground: a rebuild keeps folded background", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local prev = XrayParser.parse([[{
      "type": "fiction",
      "characters": [
        {"name": "Ines", "aliases": ["Dr. Ines Vardo"], "description": "OLD description.",
         "background": [{"source": "What Vardo Knew", "text": "A physician at Saltrest."}]},
        {"name": "Sister", "description": "No background, not carried."}
      ],
      "themes": [{"name": "Duty", "description": "x",
        "background": [{"source": "The Lamp", "text": "analysis never travels"}]}]
    }]])
    local fresh = XrayParser.parse([[{
      "type": "fiction",
      "characters": [{"name": "Ines", "description": "FRESH read of this book."}]
    }]])
    local added = XrayMerge.carryActiveBackground(prev, fresh)
    TestRunner:assertEqual(added, 2,
        "everything WITH background carries — round 27: a theme that gained cross-book "
        .. "background must survive a rebuild too")
    local woken = XrayParser.wakeDormant(fresh)
    TestRunner:assertEqual(#woken, 1, "the wake-pass restores it onto the fresh read")
    local ines = fresh.characters[1]
    TestRunner:assertEqual(ines.description, "FRESH read of this book.",
        "the new read owns the description — only background is carried")
    TestRunner:assertEqual(ines.background[1].source, "What Vardo Knew",
        "the folded background survived the rebuild")
    local has_alias = false
    for _i, a in ipairs(ines.aliases or {}) do
        if a == "Dr. Ines Vardo" then has_alias = true end
    end
    TestRunner:assertTrue(has_alias, "the outgoing aliases came back with it")
    local left = fresh[XrayParser.DORMANT_KEY] or {}
    TestRunner:assertEqual(#left, 1, "the theme the fresh read dropped stays carried")
    TestRunner:assertEqual(left[1].name, "Duty", "and it is that theme")
end)

-- Two people of one name in an X-Ray whose entries have numbers (B1004)
local function twoOfAName(...)
    local XrayParser = require("koassistant.xray.xray_parser")
    local people = {}
    for i, text in ipairs({ ... }) do people[i] = { name = "Tobin", identity = text } end
    return require("koassistant.xray.xray_entry").begin(XrayParser.parse(XrayParser.serialize({ type = "fiction",
        characters = people })), 10)
end
-- ... and as an update leaves it that met one more
local function andOneMore(data, text)
    local XrayParser = require("koassistant.xray.xray_parser")
    local XrayEntry = require("koassistant.xray.xray_entry")
    local X = XrayEntry.open(XrayParser.parse(XrayParser.serialize(data)))
    XrayEntry.add(X, "characters", { name = "Tobin", identity = text }, 20)
    return XrayEntry.close(X)
end
local function line(text) return { { source = "Vol 1", file = "/b/v1.epub", text = text } } end

TestRunner:test("carryActiveBackground: of two entries of one name each keeps its own lines (B1004)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local early = twoOfAName("The boatwright of the lower landing.")
    local prev = andOneMore(early, "The miller of the upper weir, a widower.")
    local install = XrayParser.parse(XrayParser.serialize(prev))
    prev.characters[1].background = line("He was a boy.")
    prev.characters[2].background = line("He burned his mill.")
    -- a version of the same X-Ray: by their numbers, whatever their texts say by then
    install.characters[1].description, install.characters[2].description = "A miller's friend.", "A boatwright's friend."
    TestRunner:assertEqual(XrayMerge.carryActiveBackground(prev, install), 2)
    TestRunner:assertEqual(install.characters[1].background[1].text, "He was a boy.")
    TestRunner:assertEqual(install.characters[2].background[1].text, "He burned his mill.")
    TestRunner:assertEqual(install[XrayParser.DORMANT_KEY], nil, "nothing is parked")
    -- one from before the second of them: his lines wait, under a name nobody
    -- there has, so that they never come to the other
    TestRunner:assertEqual(XrayMerge.carryActiveBackground(prev, early), 2)
    TestRunner:assertEqual(#early.characters[1].background, 1)
    TestRunner:assertEqual(early.characters[1].background[1].text, "He was a boy.")
    local row = early[XrayParser.DORMANT_KEY][1]
    TestRunner:assertEqual(#early[XrayParser.DORMANT_KEY] .. " " .. row.name .. ": " .. row.background[1].text .. " " .. row.source,
        "1 Tobin (Vol 1): He burned his mill. Vol 1")
    TestRunner:assertEqual(#XrayParser.wakeDormant(early), 0, "it waits")
    TestRunner:assertEqual(#early.characters[1].background, 1)
    -- (an install again: the row is there and nothing is new)
    TestRunner:assertEqual(XrayMerge.carryActiveBackground(prev, early), 0)
    TestRunner:assertEqual(#early[XrayParser.DORMANT_KEY] .. " " .. #early[XrayParser.DORMANT_KEY][1].background, "1 1")
    -- ... nor to one there who only lists the name
    early = twoOfAName("The boatwright of the lower landing.")
    prev = andOneMore(early, "The miller of the upper weir, a widower.")
    prev.characters[2].background = line("He burned his mill.")
    early.characters[1].name, early.characters[1].aliases = "Old Tobin", { "Tobin" }
    XrayMerge.carryActiveBackground(prev, early)
    TestRunner:assertEqual(#XrayParser.wakeDormant(early), 0)
    TestRunner:assertEqual(early[XrayParser.DORMANT_KEY][1].name, "Tobin (Vol 1)")
    prev.characters[1].background = line("He was a boy.")
    -- built anew, in another order and with new numbers: the nearest text
    local fresh = twoOfAName("A miller at the weir, long a widower.", "A boatwright who works at the landing.")
    XrayMerge.carryActiveBackground(prev, fresh)
    TestRunner:assertEqual(fresh.characters[1].background[1].text, "He burned his mill.")
    TestRunner:assertEqual(fresh.characters[2].background[1].text, "He was a boy.")
    -- built anew with one of them: he gets his own lines, and the other's wait
    fresh = twoOfAName("A miller at the weir, long a widower.")
    XrayMerge.carryActiveBackground(prev, fresh)
    TestRunner:assertEqual(#fresh.characters[1].background, 1)
    TestRunner:assertEqual(fresh.characters[1].background[1].text, "He burned his mill.")
    TestRunner:assertEqual(#fresh[XrayParser.DORMANT_KEY] .. " " .. fresh[XrayParser.DORMANT_KEY][1].name, "1 Tobin (Vol 1)")
end)

TestRunner:test("carryActiveBackground: lines of one that was made one with another since go to that one (B1004)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local prev = andOneMore(twoOfAName("The boatwright of the lower landing."), "The miller of the upper weir, a widower.")
    prev.characters[2].background = line("He burned his mill.")
    -- an update found out that the two are one man
    local install = XrayParser.parse(XrayParser.serialize(prev))
    install.characters[2] = nil
    TestRunner:assertEqual(XrayMerge.carryActiveBackground(prev, install), 1)
    TestRunner:assertEqual(install.characters[1].background[1].text, "He burned his mill.")
    TestRunner:assertEqual(install[XrayParser.DORMANT_KEY], nil)
end)

TestRunner:test("carryActiveBackground: a row parked for a renamed one does not bring another's name along (B1004)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local install = twoOfAName("The boatwright of the lower landing.")
    local prev = andOneMore(install, "The miller of the upper weir, a widower.")
    XrayParser.renameItem(prev, "characters", "Tobin", "Miller Hale",
        XrayParser.whoIs(prev, "characters", prev.characters[2]))
    prev.characters[2].aliases[2] = "Hale"
    prev.characters[2].background = line("He burned his mill.")
    TestRunner:assertEqual(XrayMerge.carryActiveBackground(prev, install), 1)
    local row = install[XrayParser.DORMANT_KEY][1]
    TestRunner:assertEqual(row.name .. ": " .. table.concat(row.aliases, "|"), "Miller Hale: Hale")
    TestRunner:assertEqual(#XrayParser.wakeDormant(install), 0, "it waits")
    TestRunner:assertEqual(install.characters[1].background, nil)
    -- (one who bears the main name there: the row goes by another name of his)
    install = twoOfAName("The boatwright of the lower landing.")
    install.characters[1].aliases = { "Miller Hale" }
    XrayMerge.carryActiveBackground(prev, install)
    row = install[XrayParser.DORMANT_KEY][1]
    TestRunner:assertEqual(row.name .. " " .. tostring(row.aliases), "Hale nil")
    -- a rebuild that holds him under the AI's name: straight to him
    local fresh = twoOfAName("The boatwright of the landing.", "A miller, a widower, who lives at the weir.")
    TestRunner:assertEqual(XrayMerge.carryActiveBackground(prev, fresh), 1)
    TestRunner:assertEqual(fresh.characters[2].background[1].text, "He burned his mill.")
    TestRunner:assertEqual(fresh.characters[1].background, nil)
    -- the same again: nothing is new, and an install then writes the checkpoint as it is
    TestRunner:assertEqual(XrayMerge.carryActiveBackground(prev, fresh), 0)
end)

TestRunner:test("carryActiveBackground: a renamed entity stays carried, not lost", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local prev = XrayParser.parse([[{
      "type": "fiction",
      "characters": [{"name": "Ines", "aliases": ["the doctor"], "description": "old",
        "background": [{"source": "What Vardo Knew", "text": "A physician at Saltrest."}]}]
    }]])
    -- The fresh read names her differently enough that no handle matches
    local fresh = XrayParser.parse([[{
      "type": "fiction",
      "characters": [{"name": "Ines Vardo", "description": "FRESH read."}]
    }]])
    XrayMerge.carryActiveBackground(prev, fresh)
    local woken = XrayParser.wakeDormant(fresh)
    TestRunner:assertEqual(#woken, 0, "no false bridge on a near-miss name")
    TestRunner:assertEqual(#fresh[XrayParser.DORMANT_KEY], 1,
        "the history survives as carried — visible in \"Carried from earlier books\", one tap from the manual link")
    TestRunner:assertEqual(fresh[XrayParser.DORMANT_KEY][1].background[1].source, "What Vardo Knew",
        "with its source label intact")
end)

TestRunner:test("carryActiveBackground: a re-parked row names its source and keeps a role (B394 slice 3)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local prev = XrayParser.parse([[{
      "type": "fiction",
      "characters": [{"name": "Ines", "role": "Physician", "description": "old",
        "background": [{"source": "Vol 1", "file": "/b/v1.epub", "text": "Arrived at Saltrest."},
                       {"source": "Vol 2", "file": "/b/v2.epub", "text": "Ran the infirmary."}]}]
    }]])
    local fresh = XrayParser.parse([[{ "type": "fiction",
      "characters": [{"name": "Someone Else", "description": "FRESH read."}] }]])
    XrayMerge.carryActiveBackground(prev, fresh)
    local stub = fresh[XrayParser.DORMANT_KEY][1]
    TestRunner:assertEqual(stub.source, "Vol 2", "the book of the last line (the nearest one)")
    TestRunner:assertEqual(stub.file, "/b/v2.epub")
    TestRunner:assertEqual(stub.role, "Physician", "the row can be recognized")
    TestRunner:assertEqual(stub.description, nil, "no description: the lines hold the knowledge")
    -- Waking it later restores exactly the two lines, no duplicate
    fresh.characters[#fresh.characters + 1] = { name = "Ines", description = "back" }
    XrayParser.wakeDormant(fresh)
    TestRunner:assertEqual(#fresh.characters[2].background, 2, "both lines came back, none doubled")
end)

print("  [round 28: hop skip + self-filter + file identity]")

TestRunner:test("hasFolded: provenance-listed source counts as done, others don't", function()
    local entry = { merged_from_books = "Vol 1; Vol 2" }  -- legacy string shape
    TestRunner:assertTrue(XrayMerge.hasFolded(entry, "Vol 1"), "Vol 1 folded")
    TestRunner:assertTrue(XrayMerge.hasFolded(entry, "Vol 2"), "Vol 2 folded")
    TestRunner:assertTrue(not XrayMerge.hasFolded(entry, "Vol 3"), "Vol 3 not folded")
    TestRunner:assertTrue(not XrayMerge.hasFolded({}, "Vol 1"), "no provenance = not folded")
    TestRunner:assertTrue(not XrayMerge.hasFolded(nil, "Vol 1"), "nil entry safe")
end)

TestRunner:test("populateDormant: the target's own lines never ride back in (self-filter)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local base = XrayParser.parse([[{ "type": "fiction", "characters": [{"name": "Almark"}] }]])
    -- Vol 3's X-Ray holds a character whose background includes a line
    -- labeled/keyed with VOL 4 — the very book we are merging INTO (an
    -- out-of-order merge left it there)
    local source = XrayParser.parse([[{
      "type": "fiction",
      "characters": [{"name": "Morgen", "description": "A roommate.",
        "background": [
          {"source": "Vol 1", "text": "Fishing enthusiast.", "file": "/b/v1.epub"},
          {"source": "Vol 4", "text": "SELF line by path.", "file": "/b/v4.epub"},
          {"source": "vol 4 ", "text": "SELF line by label drift."}
        ]}]
    }]])
    XrayMerge.populateDormant(base, nil, source, "Vol 3", "/b/v3.epub", "Vol 4", "/b/v4.epub")
    local ledger = base[XrayParser.DORMANT_KEY]
    TestRunner:assertEqual(#ledger, 1, "one stub")
    TestRunner:assertEqual(ledger[1].file, "/b/v3.epub", "stub carries its source book's path")
    TestRunner:assertEqual(#ledger[1].background, 1, "both self lines filtered")
    TestRunner:assertEqual(ledger[1].background[1].file, "/b/v1.epub", "ancestor file key rides")
end)

TestRunner:test("populateDormant: a transitive stub that IS the target stays out", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local base = XrayParser.parse([[{ "type": "fiction", "characters": [{"name": "Almark"}] }]])
    local source = XrayParser.parse([[{ "type": "fiction", "characters": [{"name": "Koruen"}] }]])
    source[XrayParser.DORMANT_KEY] = {
        { name = "Ghost", category = "characters", source = "Vol 1", file = "/b/v1.epub" },
        { name = "Echo", category = "characters", source = "Vol 4", file = "/b/v4.epub" },
    }
    XrayMerge.populateDormant(base, nil, source, "Vol 3", "/b/v3.epub", "Vol 4", "/b/v4.epub")
    local names = {}
    for _idx, stub in ipairs(base[XrayParser.DORMANT_KEY] or {}) do names[stub.name] = true end
    TestRunner:assertTrue(names["Ghost"], "the genuine ancestor stub carried")
    TestRunner:assertTrue(names["Koruen"], "the source's own active carried")
    TestRunner:assertTrue(not names["Echo"], "the target's own stub did not round-trip")
end)

TestRunner:test("applyBackgroundUpdates: file identity rides the sanctioned channel", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local base = XrayParser.parse([[{ "type": "fiction", "characters": [{"name": "Almark"}] }]])
    XrayMerge.applyBackgroundUpdates(base,
        { { name = "Almark", background = "The lead of the earlier volume." } },
        "Vol 3", "/b/v3.epub")
    TestRunner:assertEqual(base.characters[1].background[1].file, "/b/v3.epub")
    TestRunner:assertEqual(base.characters[1].background[1].source, "Vol 3")
end)

TestRunner:test("ledgerByCategory: stubs file under this X-Ray's categories by family, name order (#116)", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local data = XrayParser.parse([[{ "type": "fiction",
        "characters": [{"name": "Own Hero", "description": "x"}],
        "timeline": [{"event": "Something happens", "chapter": "1"}],
        "current_state": {"summary": "now"} }]])
    data[XrayParser.DORMANT_KEY] = {
        { name = "zed", category = "characters", source = "Vol 1" },
        { name = "Brandt", category = "key_figures", source = "A companion" },
        { name = "Alma", category = "characters", source = "Vol 2" },
        { name = "The Ford", category = "locations", source = "Vol 1" },
        { name = "Runecraft", category = "terminology", source = "A companion" },
        { name = "Duty", category = "themes", source = "Vol 1" },
        { name = "Emergence", category = "core_concepts", source = "A companion" },
        { name = "No Category", source = "Vol 1" },
        { name = "", category = "characters" },
        "junk",
    }
    local by_key, other, total = XrayParser.ledgerByCategory(data)
    local function names(rows)
        local out = {}
        for _i, r in ipairs(rows or {}) do out[#out + 1] = r.stub.name end
        return table.concat(out, ",")
    end
    TestRunner:assertEqual(names(by_key.characters), "Alma,Brandt,No Category,zed",
        "people of both types and the category-less stub, case-insensitive name order")
    TestRunner:assertEqual(names(by_key.locations), "The Ford")
    TestRunner:assertEqual(names(by_key.lexicon), "Runecraft", "a nonfiction term lands in Lexicon")
    TestRunner:assertEqual(names(by_key.themes), "Duty", "an unmapped category is its own family")
    TestRunner:assertEqual(names(other), "Emergence", "a concept has no category in a fiction X-Ray")
    TestRunner:assertEqual(total, 8, "empty names and junk rows are not counted")
    TestRunner:assertEqual(by_key.timeline, nil, "event lists never host a carried entry")
    TestRunner:assertEqual(by_key.current_state, nil, "status blocks never host one")
    -- The raw ledger index rides along for the edit ops
    TestRunner:assertEqual(by_key.characters[1].idx, 3, "Alma is ledger row 3")
    TestRunner:assertEqual(by_key.characters[4].idx, 1, "zed is ledger row 1")
end)

TestRunner:test("ledgerByCategory: a nonfiction X-Ray files people under Key Figures; no ledger is empty", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local data = XrayParser.parse([[{ "type": "nonfiction",
        "key_figures": [{"name": "Own Author", "description": "x"}] }]])
    data[XrayParser.DORMANT_KEY] = {
        { name = "A Character", category = "characters", source = "A novel" },
        { name = "A Theme", category = "themes", source = "A novel" },
        { name = "A Concept", category = "key_concepts", source = "A paper" },
    }
    local by_key, other, total = XrayParser.ledgerByCategory(data)
    TestRunner:assertEqual(by_key.key_figures[1].stub.name, "A Character")
    TestRunner:assertEqual(by_key.core_concepts[1].stub.name, "A Concept", "concepts bridge key_concepts and core_concepts")
    TestRunner:assertEqual(other[1].stub.name, "A Theme", "themes have no nonfiction category")
    TestRunner:assertEqual(total, 3)
    local e_by, e_other, e_total = XrayParser.ledgerByCategory({ type = "fiction" })
    TestRunner:assertEqual(next(e_by), nil); TestRunner:assertEqual(#e_other, 0); TestRunner:assertEqual(e_total, 0)
end)

print("")
print("  [what a confirm says about undoing an AI merge]")

-- B771: a merge is undone by restoring the version archived before it. With
-- X-Ray Versions to Keep at 0 nothing is archived (WriteBack.commitXray), and
-- the three confirms promised the undo all the same.
TestRunner:test("confirmUndoText: with versions kept, each confirm says where the undo is", function()
    for _idx, features in ipairs({ {}, { xray_versions_kept = 5 }, { xray_versions_kept = 1 } }) do
        TestRunner:assertTrue(XrayMerge.confirmUndoText("pair", features)
            :find("so this can be undone from All versions.", 1, true) ~= nil, "one book into another")
        TestRunner:assertTrue(XrayMerge.confirmUndoText("chain", features)
            :find("so every step can be undone from that book's version list.", 1, true) ~= nil, "a series")
    end
    TestRunner:assertEqual(XrayMerge.confirmUndoText("project", { xray_versions_kept = 5 }, true),
        "Each step archives this X-Ray first, so the run can be undone from All versions.")
end)

TestRunner:test("confirmUndoText: with archiving off no confirm promises an undo", function()
    local off = { xray_versions_kept = 0 }
    for _idx, kind in ipairs({ "pair", "chain", "project" }) do
        local text = XrayMerge.confirmUndoText(kind, off, false)
        TestRunner:assertTrue(text:find("Version archiving is off", 1, true) ~= nil, kind .. ": says archiving is off")
        TestRunner:assertTrue(text:find("archived first", 1, true) == nil, kind .. ": names no archive")
        TestRunner:assertTrue(text:find("archives this", 1, true) == nil, kind .. ": names no archive at a step")
        TestRunner:assertTrue(text:find("can be undone from", 1, true) == nil, kind .. ": promises no undo")
    end
    -- what the confirm says besides the undo stays
    TestRunner:assertTrue(XrayMerge.confirmUndoText("pair", off)
        :find("One request: the two X-Rays are sent, not the books.", 1, true) == 1)
    TestRunner:assertTrue(XrayMerge.confirmUndoText("chain", off)
        :find("Every book ends up carrying what the books before it know", 1, true) == 1)
end)

TestRunner:test("confirmUndoText: a merge of several books into one warns when the version from before it drops out", function()
    local note = XrayMerge.confirmUndoText("project", { xray_versions_kept = 3 }, false)
    TestRunner:assertTrue(note:find("only 3 versions are kept", 1, true) ~= nil, note)
    TestRunner:assertTrue(note:find("can be undone from", 1, true) == nil, "and promises no undo")
    TestRunner:assertTrue(XrayMerge.confirmUndoText("project", { xray_versions_kept = 3 }, true)
        :find("so the run can be undone from All versions.", 1, true) ~= nil, "it stays: the promise")
end)

TestRunner:test("mainRowText: a replaced main X-Ray is said to be archived only when it is (B1005)", function()
    local raw, off = { result = "no JSON" }, { xray_versions_kept = 0 }
    TestRunner:assertEqual(XrayMerge.mainRowText(false, raw, {}), "Replace main X-Ray (old version is archived)")
    TestRunner:assertEqual(XrayMerge.mainRowText(false, raw, nil), "Replace main X-Ray (old version is archived)")
    TestRunner:assertEqual(XrayMerge.mainRowText(false, raw, off), "Replace main X-Ray (version archiving is off)")
    TestRunner:assertEqual(XrayMerge.mainRowText(true, { result = "{}" }, off), "Merge into main X-Ray")
    TestRunner:assertEqual(XrayMerge.mainRowText(false, nil, off), "Create main X-Ray from sections")
end)

TestRunner:test("the three confirms take their undo paragraph from confirmUndoText", function()
    local f = assert(io.open("koassistant/xray/xray_merge.lua", "r"))
    local src = f:read("*a")
    f:close()
    for _idx, kind in ipairs({ "pair", "chain", "project" }) do
        local _s, calls = src:gsub('XrayMerge%.confirmUndoText%("' .. kind .. '", features', "")
        TestRunner:assertEqual(calls, 1, kind .. ": one confirm asks")
    end
    -- the project's by the rule that trims the list, with the run's own steps (B1010)
    TestRunner:assertTrue(src:find('confirmUndoText("project", features,\n        ActionCache.staysArchived(opts.file, main_entry, ActionCache.checkpointLimitFromFeatures(features), #mates))', 1, true) ~= nil,
        "the project's confirm asks what its steps leave in the list")
    -- each promise is written once, inside that function
    for _idx, promise in ipairs({
        "so this can be undone from All versions.",
        "so every step can be undone from that book's version list.",
        "so the run can be undone from All versions.",
    }) do
        local _s, n = src:gsub(promise:gsub("%p", "%%%0"), "")
        TestRunner:assertEqual(n, 1, "written once: " .. promise)
    end
end)

local ok = TestRunner:summary()
return ok
