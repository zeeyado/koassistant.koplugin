-- Unit tests for koassistant/storage/migrations.lua — the one-time settings upgrade chain
-- (extracted verbatim from AskGPT:initSettings, 2026-08-10; release_prep_v0.21 C0).
--
-- The chain had ZERO coverage while guarding every user's upgrade path. These are
-- fixture tests: synthetic on-disk feature tables (a real v0.20.0 shape, a fresh
-- install seed, deliberate-choice shapes) run through Migrations.run, asserting
-- key outcomes AND idempotence (a second run must change nothing — the class of
-- bug where a migration re-fires per launch and re-materializes keys).
--
-- The v0.20.0 stamp set below is verified against tag 9a303f1 (grep for
-- `features.* = true` stamps in that revision's main.lua).
-- No API calls.
--
-- Run: lua tests/run_tests.lua --unit   (or: lua tests/unit/test_migrations.lua)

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

    return plugin_dir, tests_dir
end

setupPaths()

require("mock_koreader")

local Migrations = require("koassistant.storage.migrations")
local Constants = require("koassistant.core.constants")

local TestRunner = {
    passed = 0,
    failed = 0,
    current_suite = "",
}

function TestRunner:suite(name)
    self.current_suite = name
    print(string.format("\n  [%s]", name))
end

function TestRunner:test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        self.passed = self.passed + 1
        print(string.format("    \226\156\147 %s", name))
    else
        self.failed = self.failed + 1
        print(string.format("    \226\156\151 %s", name))
        print(string.format("      Error: %s", tostring(err)))
    end
end

function TestRunner:assertEqual(actual, expected, msg)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", msg or "Assertion failed",
            tostring(expected), tostring(actual)))
    end
end

function TestRunner:assertTrue(value, msg)
    if not value then
        error(string.format("%s: expected true", msg or "Assertion failed"))
    end
end

function TestRunner:summary()
    print("")
    print(string.rep("-", 50))
    local total = self.passed + self.failed
    if self.failed == 0 then
        print(string.format("  All %d tests passed!", total))
    else
        print(string.format("  %d/%d tests passed, %d failed", self.passed, total, self.failed))
    end
    return self.failed == 0
end

-- Deep compare (tables by structure, everything else by equality).
local function deepEqual(a, b, path)
    path = path or "root"
    if type(a) ~= type(b) then
        return false, path .. ": type " .. type(a) .. " != " .. type(b)
    end
    if type(a) ~= "table" then
        if a ~= b then
            return false, path .. ": " .. tostring(a) .. " != " .. tostring(b)
        end
        return true
    end
    for k, v in pairs(a) do
        local ok, why = deepEqual(v, b[k], path .. "." .. tostring(k))
        if not ok then return false, why end
    end
    for k in pairs(b) do
        if a[k] == nil then
            return false, path .. "." .. tostring(k) .. ": missing in first"
        end
    end
    return true
end

local function assertDeepEqual(actual, expected, msg)
    local ok, why = deepEqual(actual, expected)
    if not ok then
        error((msg or "deep-equal failed") .. " (" .. why .. ")")
    end
end

local function deepCopy(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for k, v in pairs(t) do out[k] = deepCopy(v) end
    return out
end

local CANONICAL_CHIPS = { "domain", "web_search", "book_tools", "quick", "scope", "attach", "spoiler" }

-- A v0.20.0 install's features table (stamps verified against tag 9a303f1) plus
-- era-plausible user state that the post-0.20.0 migrations must transform, and an
-- interim-build key (xray_auto_update: the old auto-X-Ray master shipped and was
-- replaced between releases — the chain must still honor any pre-migration disk).
local function v020Fixture()
    return {
        -- stamps a v0.20.0 install already carries
        behavior_migrated = true,
        languages_migrated = true,
        _reasoning_v2_migrated = true,
        _quiz_chapter_level_reset = true,
        _language_prompt_shown = true,
        ui_language = "auto",
        interaction_languages = { "English" },
        additional_languages = {},
        -- v0.20.0-era user state the newer migrations transform
        show_spoiler_toggle = true,
        enable_tool_workflows = false,
        web_search_max_uses = 2,
        dictionary_context_mode = "sentence",
        dictionary_context_chars = 300,
        dictionary_bypass_action = "dictionary",
        -- interim dev builds: old auto-X-Ray master ON (per-book boolean opt-ins era)
        xray_auto_update = true,
        -- ordinary settings that must ride through untouched
        translation_language = "German",
        enable_book_text_extraction = true,
    }
end

print("")
print(string.rep("=", 50))
print("  Unit Tests: Settings Migrations (upgrade chain)")
print(string.rep("=", 50))

--------------------------------------------------------------------------------
TestRunner:suite("v0.20.0 upgrade fixture")

TestRunner:test("chain reports changes and stamps every post-0.20.0 guard", function()
    local f = v020Fixture()
    local needs_save = Migrations.run(f)
    TestRunner:assertTrue(needs_save, "needs_save must be true on a v0.20.0 table")
    for _idx, stamp in ipairs({
        "_xray_auto_v2_migrated", "_tools_posture_migrated",
        "_tools_binary_migrated",
        "_session_chips_migrated", "_session_chips_scope_v2",
        "_session_chips_attach_v1", "_session_chips_quick_v1",
        "_web_search_effort_migrated", "_dict_bypass_default_migrated",
        "_highlight_context_migrated", "_session_chips_registry_v1",
        "_privacy_ask_migrated", "_stream_autoscroll_off_migrated",
        "_minimal_popup_always_migrated", "_highlight_context_sentence_migrated",
        "_koa_mark_same_name_migrated", "_old_text_limits_migrated",
        "_minimal_popup_simplify_migrated", "_text_search_on_migrated",
        "_emojis_on_migrated",
    }) do
        TestRunner:assertEqual(f[stamp], true, stamp)
    end
end)

TestRunner:test("the Ask reset (B395): a switch that was on becomes Ask, position and per-book values stay, the notice is owed", function()
    local f = v020Fixture()
    f.enable_highlights_sharing = true
    f.enable_notebook_sharing = false
    f.enable_basic_stats = false
    f.trusted_providers = { "ollama" }
    Migrations.run(f)
    TestRunner:assertEqual(f.enable_book_text_extraction, nil, "text: on becomes Ask")
    TestRunner:assertEqual(f.enable_highlights_sharing, nil, "highlights: on becomes Ask")
    TestRunner:assertEqual(f.enable_notebook_sharing, nil, "notebook: off reads as Ask already")
    TestRunner:assertEqual(f.enable_basic_stats, false, "reading position keeps its own two values")
    TestRunner:assertEqual(f.trusted_providers[1], "ollama", "the trusted list is kept")
    TestRunner:assertEqual(f._privacy_notice_pending, true, "the notice is owed")
    TestRunner:assertEqual(f._privacy_ask_migrated, true, "stamped")
end)

TestRunner:test("the Ask reset owes no notice when nothing was decided", function()
    local f = { behavior_migrated = true, _tools_posture_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(f._privacy_ask_migrated, true, "stamped")
    TestRunner:assertEqual(f._privacy_notice_pending, nil, "no notice")
end)

TestRunner:test("legacy auto-X-Ray master ON -> one-way grant recorded, master OFF", function()
    local f = v020Fixture()
    Migrations.run(f)
    TestRunner:assertEqual(f._xray_auto_legacy_optin, true, "legacy grant")
    TestRunner:assertEqual(f.xray_auto_update, false, "master must switch off (new all-books meaning stays opt-in)")
end)

TestRunner:test("enable_tool_workflows=false -> chains to off, which the new default clears; old keys removed", function()
    -- Three hops in one launch: old bool -> posture "manual" -> binary false -> nothing
    -- stored, so what it ships as holds (B1073)
    local f = v020Fixture()
    Migrations.run(f)
    TestRunner:assertEqual(f.enable_book_tools, nil, "nobody picked it: the old default, written down by the chain")
    TestRunner:assertEqual(f.tools_posture, nil, "intermediate posture key consumed")
    TestRunner:assertEqual(f.enable_tool_workflows, nil, "old bool removed")
end)

TestRunner:test("enable_tool_workflows=true -> chains to enable_book_tools=true", function()
    local f = v020Fixture()
    f.enable_tool_workflows = true
    Migrations.run(f)
    TestRunner:assertEqual(f.enable_book_tools, true)
    TestRunner:assertEqual(f.tools_posture, nil, "intermediate posture key consumed")
end)

TestRunner:test("binary collapse maps every posture; nil stays nil (schema default true reachable)", function()
    for posture, expect in pairs({ auto = true, manual = false, off = false }) do
        -- (this hop alone: the one after it clears an off)
        local f = { _tools_posture_migrated = true, tools_posture = posture, _text_search_on_migrated = true }
        Migrations.run(f)
        TestRunner:assertEqual(f.enable_book_tools, expect, "posture " .. posture)
        TestRunner:assertEqual(f.tools_posture, nil, "posture key consumed for " .. posture)
    end
    local f = { _tools_posture_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(f.enable_book_tools, nil, "nil posture -> no explicit value baked")
    TestRunner:assertEqual(f._tools_binary_migrated, true, "stamped even with nothing to do")
end)

TestRunner:test("session chips seeded then rebuilt to canonical 7; spoiler toggle retired", function()
    local f = v020Fixture()
    Migrations.run(f)
    assertDeepEqual(f.session_chips, CANONICAL_CHIPS, "session_chips")
    TestRunner:assertEqual(f.show_spoiler_toggle, nil, "show_spoiler_toggle retired")
    TestRunner:assertEqual(f._dismissed_session_chips, nil, "full membership -> no dismissal seed")
end)

TestRunner:test("a chip added after the registry move is never seeded as dismissed", function()
    local f = v020Fixture()
    Migrations.run(f)
    -- the migration's list is frozen at the seven ids of its time: a chip
    -- appended to SESSION_CHIP_IDS later is injected for an upgrader, never
    -- seeded as dismissed (the id list is the guard; today's list is the same seven)
    local dismissed = {}
    for _idx, id in ipairs(f._dismissed_session_chips or {}) do dismissed[id] = true end
    TestRunner:assertEqual(next(dismissed), nil, "nothing seeded as dismissed")
    local Constants = require("koassistant.core.constants")
    local shown = {}
    for _idx, id in ipairs(Constants.resolveSessionChips(f.session_chips, f._dismissed_session_chips)) do
        shown[id] = true
    end
    for _idx, id in ipairs(Constants.SESSION_CHIP_IDS) do
        TestRunner:assertTrue(shown[id], id .. " rendered for an upgrader")
    end
end)

TestRunner:test("web_search_max_uses maps to the effort dial and is removed", function()
    local cases = { [2] = "light", [8] = "thorough", [5] = nil }  -- 4-7 = standard = nil
    for old_uses, effort in pairs(cases) do
        local f = v020Fixture()
        f.web_search_max_uses = old_uses
        Migrations.run(f)
        TestRunner:assertEqual(f.web_search_effort, effort, "uses=" .. old_uses)
        TestRunner:assertEqual(f.web_search_max_uses, nil, "old spinner key removed")
    end
end)

TestRunner:test("highlight context seeded from tuned dictionary context", function()
    local f = v020Fixture()
    Migrations.run(f)
    TestRunner:assertEqual(f.highlight_context_mode, "sentence")
    TestRunner:assertEqual(f.highlight_context_chars, 300)
    TestRunner:assertEqual(f.dictionary_context_mode, "sentence", "dictionary settings stay")
end)

TestRunner:test("highlight context NOT seeded from 'none' dictionary mode", function()
    local f = v020Fixture()
    f.dictionary_context_mode = "none"
    Migrations.run(f)
    TestRunner:assertEqual(f.highlight_context_mode, nil, "nothing is copied: the shipped value holds")
end)

TestRunner:test("stored 'dictionary' bypass pick cleared to follow the new default", function()
    local f = v020Fixture()
    Migrations.run(f)
    TestRunner:assertEqual(f.dictionary_bypass_action, nil)
end)

TestRunner:test("unrelated settings ride through untouched", function()
    local f = v020Fixture()
    Migrations.run(f)
    TestRunner:assertEqual(f.translation_language, "German")
    TestRunner:assertEqual(f.ui_language, "auto")
    TestRunner:assertEqual(f._language_prompt_shown, true)
end)

--------------------------------------------------------------------------------
TestRunner:suite("Idempotence (second run is a no-op)")

TestRunner:test("v0.20.0 fixture: second run changes nothing", function()
    local f = v020Fixture()
    Migrations.run(f)
    local snapshot = deepCopy(f)
    local needs_save = Migrations.run(f)
    TestRunner:assertEqual(needs_save, false, "second run must not report changes")
    assertDeepEqual(f, snapshot, "second run must not mutate the table")
end)

TestRunner:test("fresh seed: second run changes nothing", function()
    local f = { behavior_migrated = true, _tools_posture_migrated = true }
    Migrations.run(f)
    local snapshot = deepCopy(f)
    local needs_save = Migrations.run(f)
    TestRunner:assertEqual(needs_save, false)
    assertDeepEqual(f, snapshot)
end)

--------------------------------------------------------------------------------
TestRunner:suite("Fresh-install seed (initSettings' virgin-table stamps)")

-- initSettings seeds ONLY these two stamps on a virgin table (defaults sweep M5):
-- without them the behavior migration would assign "full" (schema default is
-- "standard") and tools_posture would bake "manual" (schema default "auto"
-- unreachable). The rest of the chain is expected to fire harmlessly.
TestRunner:test("tools_posture stays nil (schema default 'auto' reachable)", function()
    local f = { behavior_migrated = true, _tools_posture_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(f.tools_posture, nil)
end)

TestRunner:test("selected_behavior stays nil (read-through default)", function()
    local f = { behavior_migrated = true, _tools_posture_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(f.selected_behavior, nil)
end)

TestRunner:test("no legacy X-Ray grant on fresh installs", function()
    local f = { behavior_migrated = true, _tools_posture_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(f._xray_auto_legacy_optin, nil, "grant is upgrade-only")
    TestRunner:assertEqual(f._xray_auto_v2_migrated, true)
end)

TestRunner:test("chips seed to canonical 7; ui_language defaults to auto", function()
    local f = { behavior_migrated = true, _tools_posture_migrated = true }
    Migrations.run(f)
    assertDeepEqual(f.session_chips, CANONICAL_CHIPS)
    TestRunner:assertEqual(f.ui_language, "auto")
    TestRunner:assertEqual(f.web_search_effort, nil, "no old spinner -> standard default")
end)

--------------------------------------------------------------------------------
TestRunner:suite("Deliberate user choices survive")

TestRunner:test("legacy auto-X-Ray master OFF -> no grant, master untouched", function()
    local f = v020Fixture()
    f.xray_auto_update = false
    Migrations.run(f)
    TestRunner:assertEqual(f._xray_auto_legacy_optin, nil)
    TestRunner:assertEqual(f.xray_auto_update, false)
end)

TestRunner:test("deliberately removed chips seed the dismissal list, membership kept", function()
    local f = v020Fixture()
    f.session_chips = { "domain", "web_search" }
    f._session_chips_migrated = true
    f._session_chips_scope_v2 = true
    f._session_chips_attach_v1 = true
    f._session_chips_quick_v1 = true
    Migrations.run(f)
    assertDeepEqual(f.session_chips, { "domain", "web_search" },
        "membership must not be re-expanded")
    -- the canonical ids as of the registry migration (frozen there: a chip
    -- added later is injected, never seeded as dismissed)
    local expected = {}
    for _idx, id in ipairs(CANONICAL_CHIPS) do
        if id ~= "domain" and id ~= "web_search" then
            table.insert(expected, id)
        end
    end
    assertDeepEqual(f._dismissed_session_chips, expected,
        "dismissals = canonical ids minus membership (auto-injection must not resurrect)")
end)

TestRunner:test("re-picked dictionary bypass after the one-time clear sticks", function()
    local f = v020Fixture()
    Migrations.run(f)             -- clears the stored "dictionary", stamps the guard
    f.dictionary_bypass_action = "dictionary"  -- user re-picks it deliberately
    Migrations.run(f)
    TestRunner:assertEqual(f.dictionary_bypass_action, "dictionary",
        "guarded migration must not re-clear a deliberate re-pick")
end)

--------------------------------------------------------------------------------
TestRunner:suite("Prehistoric key cleanup")

TestRunner:test("translate_to migrates; stray transient view flags removed", function()
    local f = v020Fixture()
    f.translation_language = nil
    f.translate_to = "French"
    f.use_new_request_format = true
    f.compact_view = true
    f.dictionary_view = true
    f.minimal_buttons = true
    Migrations.run(f)
    TestRunner:assertEqual(f.translation_language, "French")
    TestRunner:assertEqual(f.translate_to, nil)
    TestRunner:assertEqual(f.use_new_request_format, nil)
    TestRunner:assertEqual(f.compact_view, nil)
    TestRunner:assertEqual(f.dictionary_view, nil)
    TestRunner:assertEqual(f.minimal_buttons, nil)
end)

-- B1162. Until v0.16.0 the table a run wrote on was the stored one: the file of a
-- reader from then still has one run in it.
local function oneRunLeft()
    local f = v020Fixture()
    for _idx, k in ipairs(Migrations.RUN_STATE) do f[k] = true end
    f.dictionary_context = "An old sentence of another book with >>>word<<< in it."
    f.book_metadata = { title = "Another Book", author = "A. Writer" }
    f.storage_key = "__SKIP__"
    -- settings whose names stand beside them
    f.dictionary_context_mode, f.dictionary_context_chars = "paragraph", 80
    f.auto_save_all_chats, f.auto_save_chats = false, true
    f.hide_highlighted_text = true
    return f
end

TestRunner:test("what one run of an old version left in the settings goes, the settings beside it stay", function()
    local f = oneRunLeft()
    Migrations.run(f)
    for _idx, k in ipairs(Migrations.RUN_STATE) do
        TestRunner:assertEqual(f[k], nil, k .. " is taken out")
    end
    TestRunner:assertEqual(f.dictionary_context_mode, "paragraph")
    TestRunner:assertEqual(f.dictionary_context_chars, 80)
    TestRunner:assertEqual(f.auto_save_all_chats, false)
    TestRunner:assertEqual(f.auto_save_chats, true)
    TestRunner:assertEqual(f.hide_highlighted_text, true)
    TestRunner:assertEqual(Migrations.run(f), false, "a second start finds nothing to do")
    -- one key alone is written back too, with every stamp there already
    f.chat_saved = true
    TestRunner:assertEqual(Migrations.run(f), true, "the file is written")
    TestRunner:assertEqual(f.chat_saved, nil)
end)

-- (the hand-off as it runs: the start's clean-up, then main.lua's merge of the settings into
-- what a run goes by)
TestRunner:test("an old settings file: no sentence and no 'saved' of an old run reaches the next one", function()
    local fh = assert(io.open("main.lua", "r"))
    local main = fh:read("*a")
    fh:close()
    local from = assert(main:find("\nlocal function putSettings(into, features)\n", 1, true), "the one merge of the settings")
    local upto = assert(main:find("\nend\n", from, true))
    local putSettings = assert((loadstring or load)("local config_file_defaults = { features = {} }\n"
        .. main:sub(from + 1, upto + 4) .. "return putSettings"))()
    local function start(clean)
        local f, into = oneRunLeft(), {}
        if clean then Migrations.run(f) end
        putSettings(into, f)
        return into
    end
    -- (the control: without the clean-up the merge takes them along)
    TestRunner:assertEqual(start(false).chat_saved, true, "the merge alone lets it through")
    local into = start(true)
    for _idx, k in ipairs(Migrations.RUN_STATE) do
        TestRunner:assertEqual(into[k], nil, k .. " does not reach a run")
    end
    TestRunner:assertEqual(into.auto_save_all_chats, false, "a setting does")
end)

TestRunner:test("the list of what is no setting: all the merge leaves alone is on it, and nothing the settings have", function()
    local function source(path)
        local fh = assert(io.open(path, "r"))
        local text = fh:read("*a")
        fh:close()
        return text
    end
    local on = {}
    for _idx, k in ipairs(Migrations.RUN_STATE) do on[k] = true end
    local block = assert(source("main.lua"):match("\n  local runtime_only_keys = (%b{})"), "the merge's list")
    local count = 0
    for k in block:gmatch("([%w_]+) = true") do
        count = count + 1
        TestRunner:assertTrue(on[k], k .. ", which the merge never takes from the settings, is cleared from them")
    end
    TestRunner:assertTrue(count >= 11, "the merge's list was read")
    -- (the merge does take these along, and a run reads them: a word's sentence, whether a chat is saved)
    for _idx, k in ipairs({ "dictionary_context", "_original_context", "chat_saved", "storage_key", "expanded_from_skip" }) do
        TestRunner:assertTrue(on[k], k .. " is cleared from the settings")
    end
    local schema = source("koassistant/ui/settings_schema.lua")
    for k in pairs(on) do
        TestRunner:assertEqual(schema:find("[\"%.]" .. k .. "\""), nil, k .. " is no setting")
    end
end)

TestRunner:test("translate_to never clobbers an existing translation_language", function()
    local f = v020Fixture()
    f.translate_to = "French"  -- fixture already has translation_language = "German"
    Migrations.run(f)
    TestRunner:assertEqual(f.translation_language, "German")
    TestRunner:assertEqual(f.translate_to, nil)
end)

--------------------------------------------------------------------------------
TestRunner:suite("Image Shape and Detail (image round S2)")

TestRunner:test("OpenAI's size and quality become Shape and Detail while OpenAI draws", function()
    local f = { image_gen_provider = "openai", image_gen_size = "1536x1024", image_gen_quality = "high" }
    TestRunner:assertTrue(Migrations.run(f))
    TestRunner:assertEqual(f.image_gen_shape, "landscape")
    TestRunner:assertEqual(f.image_gen_detail, "best")
    TestRunner:assertEqual(f.image_gen_size, nil)
    TestRunner:assertEqual(f.image_gen_quality, nil)
end)

TestRunner:test("the drawing provider's row first; OpenAI's quality stays OpenAI's", function()
    local f = { provider = "xai", image_gen_size = "1024x1024", image_gen_aspect = "9:16",
                image_gen_quality = "high" }
    Migrations.run(f)
    TestRunner:assertEqual(f.image_gen_shape, "portrait", "xAI draws: its aspect ratio wins")
    TestRunner:assertEqual(f.image_gen_detail, nil, "no other provider starts drawing at Best")
    TestRunner:assertEqual(f.image_gen_aspect, nil)
    TestRunner:assertEqual(f.image_gen_quality, nil)
end)

TestRunner:test("Default takes the new defaults; a Shape already set is kept", function()
    local f = { provider = "openai", image_gen_size = "default", image_gen_quality = "default" }
    Migrations.run(f)
    TestRunner:assertEqual(f.image_gen_shape, nil, "nil = Fit my screen")
    TestRunner:assertEqual(f.image_gen_detail, nil, "nil = Draft")
    TestRunner:assertEqual(f.image_gen_size, nil)
    f = { image_gen_shape = "square", image_gen_aspect = "16:9" }
    Migrations.run(f)
    TestRunner:assertEqual(f.image_gen_shape, "square")
    TestRunner:assertEqual(Migrations.run(f), false, "the old keys are gone: nothing runs again")
end)

TestRunner:suite("Storyboard and Map or diagram move from Style to Layout (B882)")

TestRunner:test("a Style set to Storyboard or Map becomes that Layout, and the Style its default", function()
    for _idx, value in ipairs({ "storyboard", "map" }) do
        local f = { image_gen_style = value, image_gen_style_custom = "a poster" }
        TestRunner:assertTrue(Migrations.run(f))
        TestRunner:assertEqual(f.image_gen_layout, value)
        TestRunner:assertEqual(f.image_gen_style, nil, "nil = Book illustration, the look both had")
        TestRunner:assertEqual(f.image_gen_style_custom, "a poster", "typed words stay for the day Custom is picked again")
        local PromptWriter = require("koassistant.images.prompt_writer")
        local before = PromptWriter.listedLayout(value).prompt
        TestRunner:assertEqual((PromptWriter.styleText(f)), before, "the pictures stay what they were")
        TestRunner:assertEqual(Migrations.run(f), false, "the old value is gone: nothing runs again")
        TestRunner:assertEqual(f.image_gen_layout, value)
    end
end)

TestRunner:test("a Layout already set is kept; every other Style is left alone", function()
    local f = { image_gen_style = "storyboard", image_gen_layout = "map" }
    Migrations.run(f)
    TestRunner:assertEqual(f.image_gen_layout, "map", "the newer choice wins")
    TestRunner:assertEqual(f.image_gen_style, nil)
    for _idx, value in ipairs({ "watercolor", "comic", "custom", "illustration" }) do
        f = { image_gen_style = value }
        Migrations.run(f)
        TestRunner:assertEqual(f.image_gen_style, value)
        TestRunner:assertEqual(f.image_gen_layout, nil, "no layout is written for a look")
    end
    f = {}
    Migrations.run(f)
    TestRunner:assertEqual(f.image_gen_layout, nil, "a file without a Style: nothing to move")
    -- a look picked after the move stays beside the layout
    f = { image_gen_style = "ink", image_gen_layout = "storyboard" }
    Migrations.run(f)
    TestRunner:assertEqual(f.image_gen_style, "ink")
    TestRunner:assertEqual(f.image_gen_layout, "storyboard")
end)

TestRunner:suite("The right-to-left plain-text switches (B621)")

TestRunner:test("the three switches are cleared whatever their value; nothing without them", function()
    local f = { rtl_chat_text_mode = true, rtl_translate_text_mode = false, rtl_dictionary_text_mode = true,
                render_markdown = false, _privacy_ask_migrated = true, _reasoning_v2_migrated = true }
    TestRunner:assertTrue(Migrations.run(f), "a change")
    TestRunner:assertEqual(f.rtl_chat_text_mode, nil)
    TestRunner:assertEqual(f.rtl_translate_text_mode, nil)
    TestRunner:assertEqual(f.rtl_dictionary_text_mode, nil)
    TestRunner:assertEqual(f.render_markdown, false, "the reader's own View Mode is kept")
    local before = {}
    for k, v in pairs(f) do before[k] = v end
    Migrations.run(f)
    for k, v in pairs(before) do TestRunner:assertEqual(f[k], v, k .. " unchanged on the second run") end
end)

TestRunner:suite("Auto-scroll Streaming's new default, off (B752)")

TestRunner:test("a stored on is cleared once; turned on again afterwards, it stays on", function()
    local f = { stream_auto_scroll = true, _privacy_ask_migrated = true }
    TestRunner:assertTrue(Migrations.run(f), "a change")
    TestRunner:assertEqual(f.stream_auto_scroll, nil, "the old default leaves the file: the reader follows the new one")
    TestRunner:assertEqual(f._stream_autoscroll_off_migrated, true, "stamped")
    f.stream_auto_scroll = true   -- the reader turns it on in Settings
    Migrations.run(f)
    TestRunner:assertEqual(f.stream_auto_scroll, true, "the reader's own on is kept")
end)

TestRunner:test("a stored off and a file without the key are left as they are", function()
    local f = { stream_auto_scroll = false, _privacy_ask_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(f.stream_auto_scroll, false, "off stays off")
    f = { _privacy_ask_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(f.stream_auto_scroll, nil, "nothing written")
    TestRunner:assertEqual(f._stream_autoscroll_off_migrated, true, "stamped all the same")
end)

TestRunner:test("the default and both readers agree: off unless the reader turned it on", function()
    local Schema = require("koassistant.ui.settings_schema")
    TestRunner:assertEqual(Schema.getDefaults()["features.stream_auto_scroll"], false, "the schema's default")
    local function read(path)
        local fh = assert(io.open(path, "r"))
        local src = fh:read("*a")
        fh:close()
        return src
    end
    local router = read("koassistant/request/gpt_query.lua")
    TestRunner:assertTrue(router:find("config.features.stream_auto_scroll == true", 1, true) ~= nil,
        "the router reads it as off unless true")
    TestRunner:assertTrue(not router:find("stream_auto_scroll ~= false", 1, true), "and nowhere as on unless false")
    local window = read("koassistant/request/stream_handler.lua")
    TestRunner:assertTrue(window:find("settings.stream_auto_scroll == true", 1, true) ~= nil,
        "the stream window reads it the same way")
    TestRunner:assertTrue(not window:find("stream_auto_scroll ~= false", 1, true), "and nowhere as on unless false")
    -- a build whose answer is data is followed whatever the setting
    TestRunner:assertTrue(router:find("or config.features.plain_streaming == true", 1, true) ~= nil,
        "an answer that is data is followed")
end)

TestRunner:suite("The Minimal Popup's new default view, Always (B809)")

TestRunner:test("a stored When it fits is cleared once; picked again afterwards, it stays", function()
    local Constants = require("koassistant.core.constants")
    local f = { minimal_popup_mode = "short", _privacy_ask_migrated = true }
    TestRunner:assertTrue(Migrations.run(f), "a change")
    TestRunner:assertEqual(f.minimal_popup_mode, nil, "the old default leaves the file: the reader follows the new one")
    TestRunner:assertEqual(Constants.minimalPopupMode(f), "always", "which is Always")
    TestRunner:assertEqual(f._minimal_popup_always_migrated, true, "stamped")
    f.minimal_popup_mode = "short"   -- the reader picks When it fits in Settings
    Migrations.run(f)
    TestRunner:assertEqual(f.minimal_popup_mode, "short", "the reader's own pick is kept")
end)

TestRunner:test("the popup turned off stays off, and its tile turns it on as Always; Always and an unset view are left", function()
    local Constants = require("koassistant.core.constants")
    local f = { minimal_popup_mode = "off", _minimal_popup_prev_mode = "short", _privacy_ask_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(f.minimal_popup_mode, "off", "off stays off")
    TestRunner:assertEqual(f._minimal_popup_prev_mode, nil, "the view remembered for the tile's On goes with the old default")
    f = { minimal_popup_mode = "always", _privacy_ask_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(f.minimal_popup_mode, "always")
    f = { _privacy_ask_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(f.minimal_popup_mode, nil, "nothing written")
    TestRunner:assertEqual(f._minimal_popup_always_migrated, true, "stamped all the same")
    TestRunner:assertEqual(Constants.minimalPopupMode(f), "always")
end)

TestRunner:test("the view's default is written once: the schema, the one read, and nobody else", function()
    local Constants = require("koassistant.core.constants")
    local Schema = require("koassistant.ui.settings_schema")
    TestRunner:assertEqual(Constants.DEFAULT_MINIMAL_POPUP_MODE, "always")
    TestRunner:assertEqual(Schema.getDefaults()["features.minimal_popup_mode"], Constants.DEFAULT_MINIMAL_POPUP_MODE,
        "the schema's default is the constant")
    TestRunner:assertEqual(Constants.minimalPopupMode(nil), "always")
    TestRunner:assertEqual(Constants.minimalPopupMode({ minimal_popup_mode = "off" }), "off")
    TestRunner:assertEqual(Constants.minimalPopupMode({ minimal_popup_mode = "short" }), "short")
    TestRunner:assertEqual(Constants.minimalPopupMode({ minimal_popup_mode = "something else" }), "always", "an unknown value is the default")
    -- no file spells a default of its own beside a read of the key
    local list = io.popen("git ls-files '*.lua'")
    local files = {}
    for line in list:lines() do files[#files + 1] = line end
    list:close()
    TestRunner:assertTrue(#files > 100, "the tracked files were listed")
    local readers = 0
    for _idx, path in ipairs(files) do
        if not path:find("^tests/") and not path:find("^docs/") then
            local fh = io.open(path, "r")
            if fh then
                local src = fh:read("*a")
                fh:close()
                TestRunner:assertTrue(not src:find('minimal_popup_mode or "', 1, true),
                    path .. " reads the view with a default of its own: ask Constants.minimalPopupMode")
                -- (a read of the view, or of the rule built on it: is the popup on for this action)
                local _s, n = src:gsub("minimalPopupMode%(", "")
                local _t, m = src:gsub("answersInPopup%(", "")
                if path ~= "koassistant/core/constants.lua" then readers = readers + n + m end
            end
        end
    end
    TestRunner:assertTrue(readers >= 6, "the dispatch, the response window (twice), the tile (twice) and the editors ask the one function (" .. readers .. ")")
    -- the fresh-install seed carries the stamp, or a new install's configuration.lua value would be cleared
    local fh = assert(io.open("main.lua", "r"))
    local main = fh:read("*a")
    fh:close()
    TestRunner:assertTrue(main:find("_minimal_popup_always_migrated = true,", 1, true) ~= nil, "seeded on a fresh install")
end)

TestRunner:suite("Surrounding Context's new default, the sentence (B876)")

TestRunner:test("a stored None is cleared once; picked again afterwards, it stays", function()
    local BookSettings = require("koassistant.books.book_settings")
    local f = { highlight_context_mode = "none", _privacy_ask_migrated = true }
    TestRunner:assertTrue(Migrations.run(f), "a change")
    TestRunner:assertEqual(f.highlight_context_mode, nil, "the old default leaves the file: the reader follows the new one")
    TestRunner:assertEqual(BookSettings.resolveHighlightContext(nil, f), "sentence", "which is the sentence")
    TestRunner:assertEqual(f._highlight_context_sentence_migrated, true, "stamped")
    f.highlight_context_mode = "none"   -- the reader picks None in Settings
    Migrations.run(f)
    TestRunner:assertEqual(f.highlight_context_mode, "none", "the reader's own pick is kept")
    TestRunner:assertEqual(BookSettings.resolveHighlightContext(nil, f), "none")
end)

TestRunner:test("a stored sentence, paragraph or characters is the reader's own; an unset one is left unset", function()
    for _idx, mode in ipairs({ "sentence", "paragraph", "characters" }) do
        local f = { highlight_context_mode = mode, _privacy_ask_migrated = true }
        Migrations.run(f)
        TestRunner:assertEqual(f.highlight_context_mode, mode, mode .. " stays")
        TestRunner:assertEqual(f._highlight_context_sentence_migrated, true, "stamped all the same")
    end
    local f = { _privacy_ask_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(f.highlight_context_mode, nil, "nothing written")
    TestRunner:assertEqual(f._highlight_context_sentence_migrated, true)
    -- an install from before the dictionary's and the highlight's context were two settings, with
    -- the dictionary's on None: nothing was copied, and the stored None of neither is the highlight's
    f = { dictionary_context_mode = "none", _privacy_ask_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(f.highlight_context_mode, nil)
    TestRunner:assertEqual(f.dictionary_context_mode, "none", "the dictionary's own setting is not touched")
end)

TestRunner:test("the shipped value is written once: the schema, the one resolver, and nobody else", function()
    local Constants = require("koassistant.core.constants")
    local Schema = require("koassistant.ui.settings_schema")
    TestRunner:assertEqual(Constants.DEFAULT_HIGHLIGHT_CONTEXT_MODE, "sentence")
    TestRunner:assertEqual(Schema.getDefaults()["features.highlight_context_mode"], Constants.DEFAULT_HIGHLIGHT_CONTEXT_MODE,
        "the schema's default is the constant")
    -- no file spells a default of its own beside a read of the key
    local list = io.popen("git ls-files '*.lua'")
    local files = {}
    for line in list:lines() do files[#files + 1] = line end
    list:close()
    TestRunner:assertTrue(#files > 100, "the tracked files were listed")
    local readers = 0
    for _idx, path in ipairs(files) do
        if not path:find("^tests/") and not path:find("^docs/") then
            local fh = io.open(path, "r")
            if fh then
                local src = fh:read("*a")
                fh:close()
                TestRunner:assertTrue(not src:find('highlight_context_mode or "', 1, true),
                    path .. " reads Surrounding Context with a default of its own: ask BookSettings.resolveHighlightContext or the constant")
                local _s, n = src:gsub("DEFAULT_HIGHLIGHT_CONTEXT_MODE", "")
                if path ~= "koassistant/core/constants.lua" then readers = readers + n end
            end
        end
    end
    TestRunner:assertTrue(readers >= 4, "the schema, the resolver and its two labels read the one constant (" .. readers .. ")")
    -- the fresh-install seed carries the stamp, or a new install's configuration.lua value would be cleared
    local fh = assert(io.open("main.lua", "r"))
    local main = fh:read("*a")
    fh:close()
    TestRunner:assertTrue(main:find("_highlight_context_sentence_migrated = true,", 1, true) ~= nil, "seeded on a fresh install")
    -- and the stamp is one of the registry's
    fh = assert(io.open("koassistant/storage/storage_registry.lua", "r"))
    local registry = fh:read("*a")
    fh:close()
    TestRunner:assertTrue(registry:find('"_highlight_context_sentence_migrated"', 1, true) ~= nil, "registered")
end)

TestRunner:test("which built-in actions take the sentence now, and which keep their own rule", function()
    local Actions = require("koassistant.prompts.actions")
    local Constants = require("koassistant.core.constants")
    local shipped = Constants.DEFAULT_HIGHLIGHT_CONTEXT_MODE
    local follows = {}
    for id, action in pairs(Actions.highlight) do
        if Actions.effectiveSurroundingContextMode(action, {}, shipped) == shipped
                and Actions.effectiveSurroundingContextMode(action, {}, "none") == nil then
            follows[#follows + 1] = id
        end
    end
    table.sort(follows)
    TestRunner:assertEqual(table.concat(follows, " "),
        "connect connect_with_notes counterpoint current_context elaborate eli5 explain fact_check grammar quick_explain simplify summarize wiki",
        "the actions that follow the setting (a new one: say so in the release notes and the wiki)")
    -- a typed question about a selection follows it too
    TestRunner:assertEqual(Actions.effectiveSurroundingContextMode(nil, {}, shipped), shipped)
    -- not touched by the new default: Translate (its own switch), the dictionary family (its own setting)
    TestRunner:assertEqual(Actions.effectiveSurroundingContextMode(Actions.getById("translate"), {}, shipped), nil)
    for _idx, id in ipairs({ "quick_define", "dictionary", "dictionary_deep" }) do
        TestRunner:assertEqual(Actions.effectiveSurroundingContextMode(Actions.getById(id), {}, shipped), nil, id)
    end
end)

TestRunner:suite("The (KOA) mark's new default, only names KOReader has too (2026-12-09)")

TestRunner:test("a stored every button is cleared once in each menu; picked again afterwards, it stays", function()
    local Constants = require("koassistant.core.constants")
    local f = { show_koa_suffix_in_highlight = true, show_koa_suffix_in_dictionary = true,
        show_koa_suffix_in_file_browser = true, _privacy_ask_migrated = true }
    TestRunner:assertTrue(Migrations.run(f), "a change")
    for surface, key in pairs(Constants.KOA_SUFFIX_KEYS) do
        TestRunner:assertEqual(f[key], nil, key .. ": the old default leaves the file")
        TestRunner:assertEqual(Constants.koaMode(surface, f), "same_name", surface .. " follows the new one")
    end
    TestRunner:assertEqual(f._koa_mark_same_name_migrated, true, "stamped")
    f.show_koa_suffix_in_highlight = true   -- the reader picks Every KOAssistant button in Settings
    Migrations.run(f)
    TestRunner:assertEqual(f.show_koa_suffix_in_highlight, true, "the reader's own pick is kept")
    TestRunner:assertEqual(Constants.koaMode("highlight", f), "all")
end)

TestRunner:test("a stored Never and a stored middle choice are the reader's own; an unset one is left unset", function()
    local Constants = require("koassistant.core.constants")
    local f = { show_koa_suffix_in_highlight = false, show_koa_suffix_in_dictionary = Constants.KOA_SAME_NAME,
        _privacy_ask_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(f.show_koa_suffix_in_highlight, false, "Never stays")
    TestRunner:assertEqual(Constants.koaMode("highlight", f), "none")
    TestRunner:assertEqual(f.show_koa_suffix_in_dictionary, Constants.KOA_SAME_NAME, "the middle choice stays")
    TestRunner:assertEqual(f.show_koa_suffix_in_file_browser, nil, "nothing written")
    TestRunner:assertEqual(Constants.koaMode("file_browser", f), "same_name")
    TestRunner:assertEqual(f._koa_mark_same_name_migrated, true, "stamped all the same")
end)

TestRunner:test("the shipped choice is written once; the fresh install and the registry carry the stamp", function()
    local Constants = require("koassistant.core.constants")
    local Schema = require("koassistant.ui.settings_schema")
    TestRunner:assertEqual(Constants.KOA_MARK_DEFAULT, Constants.KOA_SAME_NAME)
    for _surface, key in pairs(Constants.KOA_SUFFIX_KEYS) do
        TestRunner:assertEqual(Schema.getDefaults()["features." .. key], Constants.KOA_MARK_DEFAULT,
            key .. ": the schema's default is the constant")
    end
    local fh = assert(io.open("main.lua", "r"))
    local main = fh:read("*a")
    fh:close()
    TestRunner:assertTrue(main:find("_koa_mark_same_name_migrated = true,", 1, true) ~= nil, "seeded on a fresh install")
    fh = assert(io.open("koassistant/storage/storage_registry.lua", "r"))
    local registry = fh:read("*a")
    fh:close()
    TestRunner:assertTrue(registry:find('"_koa_mark_same_name_migrated"', 1, true) ~= nil, "registered")
end)

TestRunner:suite("The limits on a book's text that earlier releases shipped (B1058)")

-- The defaults by release: v0.13.0 and v0.14.0, v0.15.0 to v0.16.1, v0.17.0 to v0.17.3
local SHIPPED_LIMITS = { { 50000, 250 }, { 250000, 250 }, { 1000000, 500 } }

TestRunner:test("a stored earlier default is cleared once, so today's holds; picked again afterwards, it stays", function()
    for _idx, pair in ipairs(SHIPPED_LIMITS) do
        local name = pair[1] .. " characters, " .. pair[2] .. " pages"
        local f = { max_book_text_chars = pair[1], max_pdf_pages = pair[2], _privacy_ask_migrated = true }
        TestRunner:assertTrue(Migrations.run(f), name .. ": a change")
        TestRunner:assertEqual(f.max_book_text_chars, nil, name .. ": the characters leave the file")
        TestRunner:assertEqual(f.max_pdf_pages, nil, name .. ": the pages too")
        TestRunner:assertEqual(f._old_text_limits_migrated, true, "stamped")
        f.max_book_text_chars, f.max_pdf_pages = pair[1], pair[2]   -- the reader picks them in Settings
        Migrations.run(f)
        TestRunner:assertEqual(f.max_book_text_chars, pair[1], name .. ": the reader's own pick is kept")
        TestRunner:assertEqual(f.max_pdf_pages, pair[2])
    end
    -- one of the two alone: the other was set back to today's, or picked
    local f = { max_pdf_pages = 500, _privacy_ask_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(f.max_pdf_pages, nil, "500 pages alone")
    f = { max_pdf_pages = 500, max_book_text_chars = 4000000, _privacy_ask_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(f.max_pdf_pages, nil)
    TestRunner:assertEqual(f.max_book_text_chars, 4000000, "today's own number is not touched")
    f = { max_book_text_chars = 250000, max_pdf_pages = 1000, _privacy_ask_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(f.max_book_text_chars, nil)
    TestRunner:assertEqual(f.max_pdf_pages, 1000, "a number no release shipped is the reader's own")
end)

TestRunner:test("any other number is the reader's own; unset ones are left unset", function()
    for _idx, pair in ipairs({ { 100000, 100 }, { 500000, 1000 }, { 2000000, 2000 }, { 10000000, 5000 },
            -- 1,000,000 characters without the 500 pages they came with: a number a reader picks
            { 1000000, nil }, { 1000000, 2000 }, { 1000000, 250 } }) do
        local f = { max_book_text_chars = pair[1], max_pdf_pages = pair[2], _privacy_ask_migrated = true }
        Migrations.run(f)
        TestRunner:assertEqual(f.max_book_text_chars, pair[1], pair[1] .. " characters stay")
        local pages = pair[2]
        if pages == 250 then pages = nil end   -- (an earlier default by itself)
        TestRunner:assertEqual(f.max_pdf_pages, pages, "with " .. tostring(pair[2]) .. " pages")
        TestRunner:assertEqual(f._old_text_limits_migrated, true, "stamped all the same")
    end
    local f = { _privacy_ask_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(f.max_book_text_chars, nil, "nothing written")
    TestRunner:assertEqual(f.max_pdf_pages, nil)
    TestRunner:assertEqual(f._old_text_limits_migrated, true)
end)

TestRunner:test("today's limits are none of the earlier ones; the fresh install and the registry carry the stamp", function()
    local now = require("koassistant.core.constants").EXTRACTION_DEFAULTS
    for _idx, pair in ipairs(SHIPPED_LIMITS) do
        TestRunner:assertTrue(now.MAX_BOOK_TEXT_CHARS > pair[1], "characters: more than " .. pair[1])
        TestRunner:assertTrue(now.MAX_PDF_PAGES > pair[2], "pages: more than " .. pair[2])
    end
    local fh = assert(io.open("main.lua", "r"))
    local main = fh:read("*a")
    fh:close()
    TestRunner:assertTrue(main:find("_old_text_limits_migrated = true,", 1, true) ~= nil, "seeded on a fresh install")
    fh = assert(io.open("koassistant/storage/storage_registry.lua", "r"))
    local registry = fh:read("*a")
    fh:close()
    TestRunner:assertTrue(registry:find('"_old_text_limits_migrated"', 1, true) ~= nil, "registered")
end)

TestRunner:suite("Simplify joins a list of the Minimal Popup's actions the reader changed before it existed (B301)")

local function listed(list, id)
    local n = 0
    for _idx, one in ipairs(list or {}) do
        if one == id then n = n + 1 end
    end
    return n
end

TestRunner:test("a changed list gets it once: its answers open in the popup, and the menu inside a window offers it", function()
    local Constants = require("koassistant.core.constants")
    local f = { minimal_popup_actions = { "dictionary", "quick_define", "quick_explain", "translate" }, _privacy_ask_migrated = true }
    TestRunner:assertEqual(Constants.answersInPopup(f, "simplify"), false, "the control: before the step it opens the full window")
    TestRunner:assertTrue(Migrations.run(f), "a change")
    TestRunner:assertEqual(#f.minimal_popup_actions, 5, "one more")
    TestRunner:assertEqual(listed(f.minimal_popup_actions, "dictionary"), 1, "the reader's own tick stays")
    TestRunner:assertEqual(Constants.answersInPopup(f, "simplify"), true, "in the popup")
    local menu, following = Constants.resolveSelectionMenuList(nil, f.minimal_popup_actions)
    TestRunner:assertTrue(following and listed(menu, "simplify") == 1, "and in the menu that follows the list")
    TestRunner:assertEqual(f._minimal_popup_simplify_migrated, true, "stamped")
    -- the reader takes it off (AskGPT:_toggleActionList stores the rest)
    f.minimal_popup_actions = { "dictionary", "quick_define", "quick_explain", "translate" }
    Migrations.run(f)
    TestRunner:assertEqual(listed(f.minimal_popup_actions, "simplify"), 0, "taken off afterwards it stays off")
end)

TestRunner:test("an empty list stays empty, none stored stays none, and one that has it is left as it is", function()
    local f = { minimal_popup_actions = {}, _privacy_ask_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(#f.minimal_popup_actions, 0, "no answer in the popup is the reader's own choice")
    TestRunner:assertEqual(f._minimal_popup_simplify_migrated, true, "stamped all the same")
    f = { _privacy_ask_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(f.minimal_popup_actions, nil, "nothing written: the defaults are read through")
    f = { minimal_popup_actions = { "simplify", "translate" }, _privacy_ask_migrated = true }
    Migrations.run(f)
    TestRunner:assertEqual(#f.minimal_popup_actions, 2, "never twice")
end)

TestRunner:test("every action that joined the popup's defaults after v0.26 has such a step; the fresh install and the registry carry its stamp", function()
    local function source(path)
        local fh = assert(io.open(path, "r"))
        local text = fh:read("*a")
        fh:close()
        return text
    end
    local chain = source("koassistant/storage/migrations.lua")
    local shipped = { translate = true, quick_define = true, quick_explain = true }   -- v0.26's
    for _idx, id in ipairs(require("koassistant.core.constants").DEFAULT_MINIMAL_POPUP_ACTIONS) do
        TestRunner:assertTrue(shipped[id] or chain:find('list[#list + 1] = "' .. id .. '"', 1, true) ~= nil,
            id .. " joins the lists stored before it")
    end
    TestRunner:assertTrue(source("main.lua"):find("_minimal_popup_simplify_migrated = true,", 1, true) ~= nil, "seeded on a fresh install")
    TestRunner:assertTrue(source("koassistant/storage/storage_registry.lua"):find('"_minimal_popup_simplify_migrated"', 1, true) ~= nil, "registered")
end)

TestRunner:suite("Text Search's new default, on (B1073)")

-- A file of v0.21 to v0.26: the switch came with the two steps before it, so whoever has the
-- one has the stamps of the others
local function before(value)
    return { enable_book_tools = value, _tools_posture_migrated = true, _tools_binary_migrated = true,
        _privacy_ask_migrated = true }
end

TestRunner:test("a stored off is cleared once; turned off again afterwards, it stays off", function()
    local BookSettings = require("koassistant.books.book_settings")
    local f = before(false)
    local on, chosen = BookSettings.resolveBookTools(nil, f)
    TestRunner:assertEqual(on, false, "the control: before the step it is off")
    TestRunner:assertEqual(chosen, true, "as if somebody had picked that")
    TestRunner:assertTrue(Migrations.run(f), "a change")
    TestRunner:assertEqual(f.enable_book_tools, nil, "the old default leaves the file")
    TestRunner:assertEqual(f._text_search_on_migrated, true, "stamped")
    on, chosen = BookSettings.resolveBookTools(nil, f)
    TestRunner:assertEqual(on, true, "so what it ships as holds")
    TestRunner:assertEqual(chosen, false, "and it is nobody's pick: on where it costs no request of its own")
    f.enable_book_tools = false   -- the reader turns it off
    Migrations.run(f)
    TestRunner:assertEqual(f.enable_book_tools, false, "their own off is kept")
end)

TestRunner:test("a stored on is the reader's own; an unset one is left unset; a book keeps its own value", function()
    local f = before(true)
    Migrations.run(f)
    TestRunner:assertEqual(f.enable_book_tools, true, "picked: on in two steps too")
    TestRunner:assertEqual(f._text_search_on_migrated, true, "stamped all the same")
    f = before(nil)
    Migrations.run(f)
    TestRunner:assertEqual(f.enable_book_tools, nil, "nothing written")
    TestRunner:assertEqual(f._text_search_on_migrated, true)
    -- (a book's own off was only ever somebody's pick for that book: no step touches it)
    local BookSettings = require("koassistant.books.book_settings")
    local book = { readSetting = function(_self, key) if key == BookSettings.KEY_TOOLS then return false end end }
    TestRunner:assertEqual(BookSettings.resolveBookTools(book, f), false)
end)

TestRunner:test("a settings reset leaves it as it ships: the default is not written down as somebody's pick", function()
    local Schema = require("koassistant.ui.settings_schema")
    local BookSettings = require("koassistant.books.book_settings")
    for _idx, value in ipairs({ true, false }) do
        local fresh = Schema.applyDefaults({ enable_book_tools = value, tool_whole_text = "large" }, {})
        TestRunner:assertEqual(fresh.enable_book_tools, nil, "not in the file")
        TestRunner:assertEqual(fresh.tool_whole_text, true, "(the row beside it is written as ever)")
        local on, chosen = BookSettings.resolveBookTools(nil, fresh)
        TestRunner:assertEqual(on, true)
        TestRunner:assertEqual(chosen, false)
    end
    -- one of five rows of that kind (the Setup Wizard asks about the automatic backup, B1128,
    -- and about the emojis, B1196, while nothing is stored): every other default is written as
    -- before
    local defaults, unset = Schema.getDefaults()
    local left = {}
    for key in pairs(unset) do left[#left + 1] = key end
    table.sort(left)
    TestRunner:assertEqual(table.concat(left, " "), "features.auto_backup features.enable_book_tools"
        .. " features.enable_data_access_indicators features.enable_emoji_icons features.enable_emoji_panel_icons")
    TestRunner:assertEqual(defaults["features.enable_book_tools"], true, "the settings screen still knows it")
end)

TestRunner:test("what it ships as is written once; the fresh install and the registry carry the stamp", function()
    local function source(path)
        local fh = assert(io.open(path, "r"))
        local text = fh:read("*a")
        fh:close()
        return text
    end
    local Constants = require("koassistant.core.constants")
    TestRunner:assertEqual(Constants.TEXT_SEARCH_DEFAULT, true)
    TestRunner:assertTrue(source("koassistant/ui/settings_schema.lua"):find("default = Constants.TEXT_SEARCH_DEFAULT,", 1, true) ~= nil,
        "the settings screen reads the same value")
    TestRunner:assertTrue(source("main.lua"):find("_text_search_on_migrated = true,", 1, true) ~= nil, "seeded on a fresh install")
    TestRunner:assertTrue(source("koassistant/storage/storage_registry.lua"):find('"_text_search_on_migrated"', 1, true) ~= nil, "registered")
end)

TestRunner:suite("The emojis are on by default (B1196)")

local EMOJI_KEYS = { "enable_emoji_icons", "enable_emoji_panel_icons", "enable_data_access_indicators" }
local function switches(f)
    local out = {}
    for i, key in ipairs(EMOJI_KEYS) do out[i] = tostring(f[key]) end
    return table.concat(out, " ")
end

TestRunner:test("whoever never touched the switches has them on; whoever set one keeps all three as they were", function()
    local Constants = require("koassistant.core.constants")
    local f = { behavior_migrated = true }
    TestRunner:assertTrue(Migrations.run(f), "a change")
    TestRunner:assertEqual(switches(f), "nil nil nil", "nothing written")
    TestRunner:assertTrue(Constants.anyEmojis(f), "so the default holds")
    -- the wizard's No, the panels' alone, and all of them
    for _idx, case in ipairs({ { "false false false", false }, { "false true false", true }, { "true true true", true } }) do
        local want, any = case[1], case[2]
        f = { behavior_migrated = true }
        local i = 0
        for word in want:gmatch("%S+") do
            i = i + 1
            -- (one that was never stored was off)
            if word == "true" or want == "false false false" then f[EMOJI_KEYS[i]] = word == "true" end
        end
        Migrations.run(f)
        TestRunner:assertEqual(switches(f), want)
        TestRunner:assertEqual(Constants.anyEmojis(f), any, want)
    end
    -- once: what is unset afterwards (a settings reset) follows the default
    f.enable_emoji_icons = nil
    Migrations.run(f)
    TestRunner:assertEqual(switches(f), "nil true true")
end)

TestRunner:test("the settings screen says on, and a fresh install and the registry carry the stamp", function()
    local Schema = require("koassistant.ui.settings_schema")
    for _idx, key in ipairs(EMOJI_KEYS) do TestRunner:assertEqual(Schema:getItemById(key).default, true, key) end
    for path, words in pairs({ ["main.lua"] = "_emojis_on_migrated = true,",
        ["koassistant/storage/storage_registry.lua"] = '"_emojis_on_migrated"' }) do
        local fh = assert(io.open(path, "r"))
        local text = fh:read("*a")
        fh:close()
        TestRunner:assertTrue(text:find(words, 1, true) ~= nil, path)
    end
    -- a place that takes an unset switch for off would hide the emojis of everybody who never touched it.
    -- (The streaming window is handed a yes or a no: gpt_query.lua's stream_settings)
    local MAY = { "^%s*[~=]= false", "^%s*~= nil" }
    local p = assert(io.popen("git grep -nE '[.]enable_(emoji_icons|emoji_panel_icons|data_access_indicators)' -- main.lua koassistant"))
    local seen, wrong = 0, {}
    for line in p:lines() do
        for _idx, key in ipairs(EMOJI_KEYS) do
            for after in line:gmatch("%." .. key .. "(.*)$") do
                local fine = line:find("settings and settings." .. key, 1, true)
                    or line:find(key .. " = saved_features." .. key .. ",", 1, true)
                    or line:find(" = on, on, on$") or line:find('path = "features.', 1, true)
                for _j, pattern in ipairs(MAY) do fine = fine or after:find(pattern) end
                seen = seen + 1
                if not fine then wrong[#wrong + 1] = line end
            end
        end
    end
    p:close()
    TestRunner:assertTrue(seen > 30, "the places are found: " .. seen)
    TestRunner:assertEqual(table.concat(wrong, "\n"), "", "every reader of the switches takes an unset one for on")
end)

-- (the home the headless scenarios start in is written by hand, in tests/scenarios/boot.lua: with one
-- stamp left out every scenario and every wiki picture had the behavior of an install from before v0.6)
TestRunner:suite("The headless scenarios start as a new reader does")

TestRunner:test("after the first start their settings hold what a fresh install's hold", function()
    local function words(value)
        if type(value) ~= "table" then return tostring(value) end
        local parts = {}
        for key, part in pairs(value) do parts[#parts + 1] = tostring(key) .. "=" .. words(part) end
        table.sort(parts)
        return "{" .. table.concat(parts, ",") .. "}"
    end
    -- the settings a file writes for a new home, as the first start leaves them
    local function started(path, head)
        local fh = assert(io.open(path, "r"))
        local text = fh:read("*a")
        fh:close()
        local features = assert(load("return " .. assert(text:match(head .. "(%b{})"), path)))()
        local data = { features = features }
        Migrations.runAll({
            readSetting = function(_self, key) return data[key] end,
            saveSetting = function(_self, key, value) data[key] = value end,
            delSetting = function(_self, key) data[key] = nil end,
            has = function(_self, key) return data[key] ~= nil end,
        }, function() return false end)
        for key in pairs(features) do   -- the plugin's own marks
            if key:sub(1, 1) == "_" then features[key] = nil end
        end
        return features
    end
    local fresh = started("main.lua", "\n    local seed = ")
    local home = started("tests/scenarios/boot.lua", "\nS%.features%(")
    TestRunner:assertEqual(home.auto_check_updates, false, "no scenario looks for updates")
    home.auto_check_updates = nil
    TestRunner:assertEqual(words(home), words(fresh))
end)

-- What the two do to each reader's lists: test_action_service. Here, that they run once
TestRunner:suite("the Background note by itself, and the highlight menu's new order (B1181, B1199)")
TestRunner:test("each once; what is picked afterwards stays", function()
    local BEFORE = { "model_switch", "translate", "explain", "quick_explain", "summarize", "quick_define", "dictionary",
        "xray_lookup", "image_gen", "selection_chat" }
    local function copy(list) return { (table.unpack or unpack)(list) } end
    local data = { features = {}, highlight_menu_actions = copy(BEFORE),
        custom_actions = { { id = "ui_1", text = "Mine", context = "highlight", prompt = "x", skip_domain = true } } }
    local settings = {
        readSetting = function(_self, key) return data[key] end,
        saveSetting = function(_self, key, value) data[key] = value end,
        delSetting = function(_self, key) data[key] = nil end,
        has = function(_self, key) return data[key] ~= nil end,
    }
    local function run() Migrations.runAll(settings, function() return false end) end
    run()
    TestRunner:assertEqual(data.custom_actions[1].skip_background, true, "it went without the note, and says so now")
    TestRunner:assertEqual(data.highlight_menu_actions[5], "simplify", "a menu nobody had changed")
    TestRunner:assertTrue(data.features._background_note_migrated and data.features._highlight_menu_order_migrated)
    data.custom_actions[1].skip_background = nil
    data.highlight_menu_actions = copy(BEFORE)
    run()
    TestRunner:assertEqual(data.custom_actions[1].skip_background, nil)
    TestRunner:assertEqual(table.concat(data.highlight_menu_actions, " "), table.concat(BEFORE, " "))
    local Registry = require("koassistant.storage.storage_registry")
    for _idx, stamp in ipairs({ "_background_note_migrated", "_highlight_menu_order_migrated" }) do
        local known = false
        for _j, key in ipairs(Registry.SETTINGS_SUBKEYS.internal) do known = known or key == stamp end
        TestRunner:assertTrue(known, stamp .. " is registered")
    end
end)

return TestRunner:summary()
