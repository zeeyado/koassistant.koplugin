--[[
Unit tests: ActionCache set() / saveCache() / loadCache field parity (real round-trip)

Guards the documented gotcha (CLAUDE.md "Cache Field Parity"; audit v0.20.0 finding C3):
the manual field-by-field serializer means a field can exist in set()'s entry table but
be silently dropped on disk (or never enter the entry at all — the used_highlights bug).
These tests write an entry with EVERY documented metadata field through the REAL module
into a real temp sidecar dir, reload it from disk, and diff.

Run: lua tests/unit/test_action_cache_parity.lua  (auto-discovered by run_tests.lua --unit)
]]

-- Setup test environment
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

-- Real temp sidecar dir for the round-trip
local TMP_ROOT = "/tmp/koassistant_parity_test_" .. tostring(os.time()) .. "_" .. tostring(math.random(10000))
local SIDECAR_DIR = TMP_ROOT .. "/book.sdr"
local DOC_PATH = TMP_ROOT .. "/book.epub"
os.execute(string.format("mkdir -p %q", SIDECAR_DIR))

-- Module cache reset BEFORE installing mocks (matters when run via run_tests.lua)
package.loaded["koassistant.artifacts.action_cache"] = nil
package.loaded["koassistant.core.gettext"] = nil
package.loaded["docsettings"] = nil
package.loaded["util"] = nil
package.loaded["luasettings"] = nil

require("mock_koreader")

-- Minimal mocks the module needs (installed after mock_koreader so they win)
_G.G_reader_settings = {
    _store = {},
    readSetting = function(self, key, default)
        if key == "document_metadata_folder" then return "doc" end
        local v = self._store[key]
        if v == nil then return default end
        return v
    end,
    saveSetting = function(self, key, value) self._store[key] = value end,
    flush = function() end,
}
package.loaded["docsettings"] = {
    getSidecarDir = function(_self, _doc_path, _force_location) return SIDECAR_DIR end,
    isHashLocationEnabled = function() return false end,
}
package.loaded["util"] = {
    makePath = function(dir) os.execute(string.format("mkdir -p %q", dir)) end,
}
package.loaded["luasettings"] = {
    open = function() return { readSetting = function() return nil end, close = function() end } end,
}

local ActionCache = require("koassistant.artifacts.action_cache")
local TestRunner = require("test_runner"):new()

print("Running: test_action_cache_parity")
print("")
print("  [ActionCache set/save/load round-trip parity]")

-- Every metadata field set() documents/stores. If you add a field to set(),
-- add it here — the parity tests below will then force you to wire saveCache() too.
local FULL_METADATA = {
    model = "test-model-1",
    used_highlights = true,
    used_annotations = true,
    used_book_text = true,
    used_notebook = true,
    provider = "anthropic",
    previous_progress_decimal = 0.25,
    flow_visible_pages = 310,
    progress_page = 123,
    -- Where that page starts in the text (B503)
    progress_xpointer = "/body/DocFragment[12]/body/p[34]/text().56",
    full_document = true,
    used_reasoning = true,
    web_search_used = true,
    tokens_in = 120000,
    tokens_out = 9500,
    tokens_reasoning = 3000,
    used_research_mode = true,
    updated_by_auto = true,
    -- 50(f) FULL-posture ahead-install stamp (revert provenance)
    posture_promoted = true,
    -- B1078: how far the reader had read when they installed an older version, and when
    passed_over = 0.77,
    passed_at = 1790000000,
    source_mode = "full_text",
    merged_from_sections = 3,
    merged_to_main = 1753600000,
    unavailable_data_text = "highlights (sharing off)",
    intro = true,
    scope_label = "Chapter 3",
    scope_start_page = 40,
    scope_end_page = 60,
    scope_start_xpointer = "/body/DocFragment[5]/body/p[1]",
    scope_end_xpointer = "/body/DocFragment[5]/body/p[99]",
    scope_heading = "Chapter 3: The \"Lamp\"",
    scope_next_heading = "Chapter 4",
    scope_page_summary = "pages 40-60",
    -- Timeline slice 1 (xray_ecosystem_plan.md item 37)
    coverage_spans = "1-40,60-80",
    producer = "manual",
    base_timestamp = 1753600123,
    -- Cross-book merge provenance (item 43)
    merged_from_books = "First Book; Second Book",
    -- Category stamp (presets v0.21): lineage's built categories, csv of group ids
    xray_categories = "people,events",
    xray_depth = "light",
    xray_status = "off",
    -- The reader's own instructions as its last request read them (B979)
    xray_instructions = "Names in \"Arabic\" too.\nLeave out ]] titles.",
    edited_at = 1787000000,
    -- Groups round (D): the dated fold ledger behind that display string.
    -- Second record is the transitive/legacy shape — title only.
    merged_from = {
        { title = "First Book", file = "/books/one.epub", at = 1753600200, source_ts = 1753600100 },
        { title = "Second Book", at = 1753600300 },
    },
}

local RESULT_TEXT = "Line one\nLine two with \"quotes\" and ]] brackets and ]=] tricky closer"

TestRunner:test("set() with every documented field survives a disk reload", function()
    assert(ActionCache.set(DOC_PATH, "xray", RESULT_TEXT, 0.5, FULL_METADATA),
        "set() should succeed")
    -- Force a genuine disk read (loadCache dofile's the file; no in-memory cache)
    local entry = ActionCache.get(DOC_PATH, "xray")
    assert(entry, "entry should reload from disk")
    TestRunner:assertEqual(entry.result, RESULT_TEXT, "result")
    TestRunner:assertEqual(entry.progress_decimal, 0.5, "progress_decimal")
    for field, expected in pairs(FULL_METADATA) do
        if type(expected) == "table" then
            -- Array-of-records fields (merged_from) need their own writer in
            -- saveCache; compare record by record so a dropped sub-field fails
            local got = entry[field]
            TestRunner:assertTrue(type(got) == "table", "table field lost: " .. field)
            TestRunner:assertEqual(#got, #expected, "record count: " .. field)
            for i, rec in ipairs(expected) do
                for k, v in pairs(rec) do
                    TestRunner:assertEqual(got[i] and got[i][k], v,
                        "sub-field lost in round-trip: " .. field .. "[" .. i .. "]." .. k)
                end
            end
        else
            TestRunner:assertEqual(entry[field], expected, "field lost in round-trip: " .. field)
        end
    end
end)

TestRunner:test("no undocumented keys appear on disk", function()
    local entry = ActionCache.get(DOC_PATH, "xray")
    local allowed = { progress_decimal = true, timestamp = true, version = true, result = true, quiz_state = true }
    for field in pairs(FULL_METADATA) do allowed[field] = true end
    for k in pairs(entry) do
        TestRunner:assertTrue(allowed[k], "unexpected key on disk (update FULL_METADATA?): " .. tostring(k))
    end
end)

TestRunner:test("permission flags: explicit false round-trips as false, not nil", function()
    -- nil vs false is load-bearing for the read gate (nil/legacy = permission required,
    -- false = data not used, no permission needed). Regression for audit finding C3.
    assert(ActionCache.set(DOC_PATH, "book_info", "AI-knowledge only", 1.0, {
        model = "m", used_highlights = false, used_annotations = false, used_book_text = false,
    }))
    local entry = ActionCache.get(DOC_PATH, "book_info")
    TestRunner:assertEqual(entry.used_highlights, false, "used_highlights false must persist")
    TestRunner:assertEqual(entry.used_annotations, false, "used_annotations false must persist")
    TestRunner:assertEqual(entry.used_book_text, false, "used_book_text false must persist")
end)

TestRunner:test("C3 regression: used_highlights=true persists (highlight revocation gate)", function()
    assert(ActionCache.setXrayCache(DOC_PATH, "xray with reader_engagement", 0.4, {
        model = "m", used_highlights = true, used_book_text = true,
    }))
    local entry = ActionCache.getXrayCache(DOC_PATH)
    TestRunner:assertEqual(entry.used_highlights, true,
        "used_highlights dropped -> highlight-derived cache readable after consent revoked")
end)

TestRunner:test("omitted metadata fields stay nil (no accidental defaults)", function()
    assert(ActionCache.set(DOC_PATH, "recap", "recap text", 0.3, { model = "m" }))
    local entry = ActionCache.get(DOC_PATH, "recap")
    TestRunner:assertEqual(entry.used_highlights, nil, "used_highlights should be nil when not passed")
    TestRunner:assertEqual(entry.used_book_text, nil, "used_book_text should be nil when not passed")
end)

TestRunner:test("updateField(quiz_state) round-trips nested tables", function()
    assert(ActionCache.set(DOC_PATH, "quiz", '{"questions":[]}', 1.0, { model = "m" }))
    assert(ActionCache.updateField(DOC_PATH, "quiz", "quiz_state", {
        answers = { [1] = "B", [3] = "A" },
        revealed = { [1] = true },
        correct = { [1] = true, [3] = false },
        current_index = 3,
        phase = "review",
    }))
    local entry = ActionCache.get(DOC_PATH, "quiz")
    assert(entry.quiz_state, "quiz_state should persist")
    TestRunner:assertEqual(entry.quiz_state.answers[1], "B", "answers[1]")
    TestRunner:assertEqual(entry.quiz_state.answers[3], "A", "answers[3]")
    TestRunner:assertEqual(entry.quiz_state.revealed[1], true, "revealed[1]")
    TestRunner:assertEqual(entry.quiz_state.correct[3], false, "correct[3]")
    TestRunner:assertEqual(entry.quiz_state.current_index, 3, "current_index")
    TestRunner:assertEqual(entry.quiz_state.phase, "review", "phase")
end)

TestRunner:test("updateField for the entry that was read: another result under its name by now gets nothing of it", function()
    assert(ActionCache.set(DOC_PATH, "quiz", '{"questions":["mine"]}', 1.0, { model = "m" }))
    local mine = ActionCache.get(DOC_PATH, "quiz")
    assert(ActionCache.updateField(DOC_PATH, "quiz", "quiz_state", { current_index = 2 }, mine))
    TestRunner:assertEqual(ActionCache.get(DOC_PATH, "quiz").quiz_state.current_index, 2)
    -- (a sync brought another device's, while this one's window was open)
    assert(ActionCache.set(DOC_PATH, "quiz", '{"questions":["another"]}', 1.0, { model = "m" }))
    TestRunner:assertEqual(ActionCache.updateField(DOC_PATH, "quiz", "quiz_state", { current_index = 3 }, mine), false)
    TestRunner:assertEqual(ActionCache.get(DOC_PATH, "quiz").quiz_state, nil)
end)

TestRunner:test("the saved page's position rides a checkpoint, a promotion, the archive and a restore (B503)", function()
    local XP = "/body/DocFragment[7]/body/p[3]/text().0"
    assert(ActionCache.pushXrayLadderRung(DOC_PATH, { result = '{"rung": 1}', progress_decimal = 0.4,
        progress_page = 80, progress_xpointer = XP, timestamp = 1790000000 }))
    local ladder = ActionCache.getXrayLadder(DOC_PATH)
    TestRunner:assertEqual(ladder[1].progress_xpointer, XP, "a built checkpoint keeps its position")
    assert(ActionCache.promoteXrayLadderRung(DOC_PATH, ladder[1], 0, { manual = true }))
    TestRunner:assertEqual(ActionCache.getXrayCache(DOC_PATH).progress_xpointer, XP, "an install carries it")
    TestRunner:assertEqual(ActionCache.get(DOC_PATH, "xray").progress_xpointer, XP, "on both cache keys")
    assert(ActionCache.pushXrayCheckpoint(DOC_PATH, ActionCache.getXrayCache(DOC_PATH), 5))
    TestRunner:assertEqual(ActionCache.getXrayCheckpoints(DOC_PATH)[1].progress_xpointer, XP,
        "an archived version keeps it")
    assert(ActionCache.setXrayCache(DOC_PATH, '{"later": 1}', 0.6, { progress_page = 120 }))
    assert(ActionCache.restoreXrayCheckpoint(DOC_PATH, 1))
    TestRunner:assertEqual(ActionCache.getXrayCache(DOC_PATH).progress_xpointer, XP, "a restore brings it back")
end)

TestRunner:test("a section saved with an empty position keeps its saved pages (B878)", function()
    -- The engine gives a page with nothing on it an empty position, and reads that one as page 1
    local doc = { info = { number_of_pages = 300 } }
    function doc:getPageFromXPointer(xp) return tonumber(xp:match("^at (%d+)$")) or 1 end
    local key = ActionCache.SECTION_XRAY_PREFIX .. "Nine"
    local function pages(start_xp, end_xp)
        assert(ActionCache.set(DOC_PATH, key, '{"x": 1}', 1.0, {
            scope_label = "Nine", scope_start_page = 40, scope_end_page = 60, scope_page_summary = "saved: 40 to 60",
            scope_start_xpointer = start_xp, scope_end_xpointer = end_xp,
        }))
        local data = ActionCache.get(DOC_PATH, key)
        local from, to = ActionCache.getSectionPageRange(data, doc)
        return from .. " to " .. to .. ", " .. ActionCache.reconvertPageSummary(data, doc)
    end
    TestRunner:assertEqual(pages("at 44", "at 67"), "44 to 66, pp 44–66", "both positions: this layout's pages")
    TestRunner:assertEqual(pages("at 44", nil), "44 to 300, pp 44–300", "the last section runs to the end")
    TestRunner:assertEqual(pages("at 44", ""), "40 to 60, saved: 40 to 60", "the page after it held nothing")
    TestRunner:assertEqual(pages("", "at 67"), "40 to 60, saved: 40 to 60", "its first page held nothing")
end)

-- Cleanup
os.execute(string.format("rm -rf %q", TMP_ROOT))

local ok = TestRunner:summary()
return ok
