-- Unit tests for koassistant/books/book_settings.lua
-- Tests the pure per-book AI title/author override helpers (no UI, no API).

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

require("mock_koreader")
-- Stub UI widgets the module requires at load time (not exercised by these tests)
package.loaded["ui/widget/buttondialog"] = package.loaded["ui/widget/buttondialog"] or {}

local BookSettings = require("koassistant.books.book_settings")
local MessageBuilder = require("koassistant.request.message_builder")

-- Simple test framework (matches the other unit tests)
local TestRunner = { passed = 0, failed = 0 }
function TestRunner:suite(name) print(string.format("\n  [%s]", name)) end
function TestRunner:test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        self.passed = self.passed + 1
        print(string.format("    ✓ %s", name))
    else
        self.failed = self.failed + 1
        print(string.format("    ✗ %s", name))
        print(string.format("      Error: %s", tostring(err)))
    end
end
function TestRunner:assertEqual(actual, expected, msg)
    if actual ~= expected then
        error(string.format("%s: expected %q, got %q", msg or "assertEqual",
            tostring(expected), tostring(actual)))
    end
end
function TestRunner:assertNil(value, msg)
    if value ~= nil then
        error(string.format("%s: expected nil, got %q", msg or "assertNil", tostring(value)))
    end
end
function TestRunner:assertContains(str, needle, msg)
    if not str or not str:find(needle, 1, true) then
        error(string.format("%s: expected to contain %q", msg or "assertContains", tostring(needle)))
    end
end
function TestRunner:assertNotContains(str, needle, msg)
    if str and str:find(needle, 1, true) then
        error(string.format("%s: expected NOT to contain %q", msg or "assertNotContains", tostring(needle)))
    end
end

-- Mock DocSettings: only readSetting is exercised
local function makeDocSettings(map)
    return { readSetting = function(_self, k) return map[k] end }
end
local KT = BookSettings.KEY_AI_TITLE
local KA = BookSettings.KEY_AI_AUTHOR

TestRunner:suite("getMetadataOverride")

TestRunner:test("nil doc_settings → nil, nil", function()
    local t, a = BookSettings.getMetadataOverride(nil)
    TestRunner:assertNil(t); TestRunner:assertNil(a)
end)

TestRunner:test("empty string = send-empty override (NOT unset)", function()
    local t, a = BookSettings.getMetadataOverride(makeDocSettings({ [KT] = "", [KA] = "" }))
    TestRunner:assertEqual(t, ""); TestRunner:assertEqual(a, "")
end)

TestRunner:test("returns set values", function()
    local t, a = BookSettings.getMetadataOverride(makeDocSettings({ [KT] = "IJ", [KA] = "DFW" }))
    TestRunner:assertEqual(t, "IJ"); TestRunner:assertEqual(a, "DFW")
end)

TestRunner:suite("applyMetadataOverride")

TestRunner:test("no override → returns the SAME table unchanged", function()
    local meta = { title = "Real", author = "Auth", author_clause = " by Auth" }
    local out = BookSettings.applyMetadataOverride(meta, makeDocSettings({}))
    TestRunner:assertEqual(out, meta, "should be identity when no override")
end)

TestRunner:test("nil doc_settings → input unchanged", function()
    local meta = { title = "Real" }
    TestRunner:assertEqual(BookSettings.applyMetadataOverride(meta, nil), meta)
end)

TestRunner:test("title override → new table, title replaced, author kept", function()
    local meta = { title = "Real", author = "Auth", author_clause = " by Auth", file = "/x.epub" }
    local out = BookSettings.applyMetadataOverride(meta, makeDocSettings({ [KT] = "Override" }))
    TestRunner:assertEqual(out.title, "Override")
    TestRunner:assertEqual(out.author, "Auth")
    TestRunner:assertEqual(out.author_clause, " by Auth")
    TestRunner:assertEqual(out.file, "/x.epub", "other fields copied")
    -- input not mutated
    TestRunner:assertEqual(meta.title, "Real", "input must not be mutated")
end)

TestRunner:test("author override → author + author_clause rebuilt", function()
    local meta = { title = "Real", author = "Auth", author_clause = " by Auth" }
    local out = BookSettings.applyMetadataOverride(meta, makeDocSettings({ [KA] = "New Author" }))
    TestRunner:assertEqual(out.title, "Real")
    TestRunner:assertEqual(out.author, "New Author")
    TestRunner:assertEqual(out.author_clause, " by New Author")
end)

TestRunner:test("both overrides applied", function()
    local out = BookSettings.applyMetadataOverride(
        { title = "Real", author = "Auth" },
        makeDocSettings({ [KT] = "T2", [KA] = "A2" }))
    TestRunner:assertEqual(out.title, "T2")
    TestRunner:assertEqual(out.author, "A2")
    TestRunner:assertEqual(out.author_clause, " by A2")
end)

TestRunner:test("nil metadata + override → fresh table", function()
    local out = BookSettings.applyMetadataOverride(nil, makeDocSettings({ [KT] = "Only" }))
    TestRunner:assertEqual(out.title, "Only")
end)

TestRunner:test("empty-string override → field emptied, author_clause cleared", function()
    local out = BookSettings.applyMetadataOverride(
        { title = "Real", author = "Auth", author_clause = " by Auth" },
        makeDocSettings({ [KA] = "" }))  -- author = send empty; title untouched
    TestRunner:assertEqual(out.author, "")
    TestRunner:assertEqual(out.author_clause, "")
    TestRunner:assertEqual(out.title, "Real", "nil title override leaves title")
end)

-- End-to-end: the override must actually reach the prompt the AI sees, and the
-- real title/author must be suppressed when overridden.
TestRunner:suite("integration: override reaches the prompt, original suppressed")

local REAL = { title = "Real Title", author = "Real Author", author_clause = " by Real Author" }
local function buildBookPrompt(meta)
    return MessageBuilder.build({
        prompt = { prompt = 'Discuss "{title}"{author_clause}.' },
        context = "book",
        data = { book_metadata = meta },
    })
end

TestRunner:test("book context: fake title+author sent; original NOT sent", function()
    local meta = BookSettings.applyMetadataOverride(REAL, makeDocSettings({ [KT] = "Fake Title", [KA] = "Fake Author" }))
    local result = buildBookPrompt(meta)
    TestRunner:assertContains(result, "Fake Title", "fake title in prompt")
    TestRunner:assertContains(result, "Fake Author", "fake author in prompt")
    TestRunner:assertNotContains(result, "Real Title", "original title suppressed")
    TestRunner:assertNotContains(result, "Real Author", "original author suppressed")
end)

TestRunner:test("no override → real metadata reaches the prompt", function()
    local meta = BookSettings.applyMetadataOverride(REAL, makeDocSettings({}))
    local result = buildBookPrompt(meta)
    TestRunner:assertContains(result, "Real Title")
    TestRunner:assertContains(result, "Real Author")
end)

TestRunner:test("title-only override: fake title, real author retained", function()
    local meta = BookSettings.applyMetadataOverride(REAL, makeDocSettings({ [KT] = "Fake Title" }))
    local result = buildBookPrompt(meta)
    TestRunner:assertContains(result, "Fake Title")
    TestRunner:assertContains(result, "Real Author")
    TestRunner:assertNotContains(result, "Real Title")
end)

TestRunner:test("send-empty author: real title kept, author fully suppressed", function()
    local meta = BookSettings.applyMetadataOverride(REAL, makeDocSettings({ [KA] = "" }))
    local result = buildBookPrompt(meta)
    TestRunner:assertContains(result, "Real Title")
    TestRunner:assertNotContains(result, "Real Author")
    TestRunner:assertNotContains(result, " by ", "no author clause when author is empty")
end)

-- Book-info level: resolution + gating of the generic [Context] auto-block
TestRunner:suite("resolveBookInfoLevel")

local KBI = "koassistant_book_info_level"
TestRunner:test("per-book override wins over global", function()
    TestRunner:assertEqual(
        BookSettings.resolveBookInfoLevel(makeDocSettings({ [KBI] = "none" }), { book_info_in_chat = "full" }), "none")
end)
TestRunner:test("falls back to global when no per-book", function()
    TestRunner:assertEqual(
        BookSettings.resolveBookInfoLevel(makeDocSettings({}), { book_info_in_chat = "full" }), "full")
end)
TestRunner:test("defaults to basic when neither set", function()
    TestRunner:assertEqual(BookSettings.resolveBookInfoLevel(makeDocSettings({}), {}), "basic")
end)

-- Spoiler-free resolution (drives the tool reading scope): per-book true/false wins over global
TestRunner:suite("resolveSpoilerFree")

local KSF = "koassistant_book_spoiler_free"
TestRunner:test("per-book true wins over global off", function()
    TestRunner:assertEqual(
        BookSettings.resolveSpoilerFree(makeDocSettings({ [KSF] = true }), { spoiler_free_chat = false }), true)
end)
TestRunner:test("per-book false overrides global on", function()
    TestRunner:assertEqual(
        BookSettings.resolveSpoilerFree(makeDocSettings({ [KSF] = false }), { spoiler_free_chat = true }), false)
end)
TestRunner:test("nil per-book follows global on", function()
    TestRunner:assertEqual(
        BookSettings.resolveSpoilerFree(makeDocSettings({}), { spoiler_free_chat = true }), true)
end)
TestRunner:test("defaults to PROTECTED when neither set (the §4.3 flip)", function()
    TestRunner:assertEqual(BookSettings.resolveSpoilerFree(makeDocSettings({}), {}), true)
end)
TestRunner:test("nil doc_settings follows global", function()
    TestRunner:assertEqual(BookSettings.resolveSpoilerFree(nil, { spoiler_free_chat = false }), false)
    TestRunner:assertEqual(BookSettings.resolveSpoilerFree(nil, {}), true)
end)
TestRunner:test("research mode disables protection (the §2 unification consequence)", function()
    -- The request layer now consults research like the X-Ray posture always did:
    -- the chat nudge and the tool reading clamp stand down for a researched book.
    TestRunner:assertEqual(
        BookSettings.resolveSpoilerFree(
            makeDocSettings({ koassistant_book_research_mode = true }),
            { spoiler_free_chat = true }),
        false)
    -- ... even over an explicit per-book spoiler override (the 50(g) rule)
    TestRunner:assertEqual(
        BookSettings.resolveSpoilerFree(
            makeDocSettings({ [KSF] = true, koassistant_book_research_mode = true }), {}),
        false)
    -- Escape hatch: book research OFF re-enables the spoiler layers
    TestRunner:assertEqual(
        BookSettings.resolveSpoilerFree(
            makeDocSettings({ [KSF] = true, koassistant_book_research_mode = false }),
            { research_mode = true }),
        true)
end)

TestRunner:suite("book-info level gates the [Context] auto-block")

TestRunner:test("none (book): drops the Title: line and the title in the prompt (B500)", function()
    local result = MessageBuilder.build({
        prompt = { prompt = 'About "{title}"{author_clause}.{doi_clause} By {author}.' }, context = "book",
        data = { book_metadata = { title = "T", author = "A", author_clause = " by A",
            doi_clause = " (DOI 10.1/x)" }, _book_info_level = "none" },
    })
    TestRunner:assertNotContains(result, 'Title: "T"', "auto-block suppressed")
    TestRunner:assertContains(result, "About this text.", "the quoted title reads this text")
    TestRunner:assertNotContains(result, '"T"', "no title")
    TestRunner:assertNotContains(result, "by A", "no author clause")
    TestRunner:assertNotContains(result, "10.1/x", "no DOI")
end)
TestRunner:test("none (highlight): a {title} in the prompt reads this text (B500)", function()
    local result = MessageBuilder.build({
        prompt = { prompt = 'Explain, from "{title}"{author_clause}.' }, context = "highlight",
        data = { book_title = "T", book_author = "A", highlighted_text = "the passage", _book_info_level = "none" },
    })
    TestRunner:assertContains(result, "Explain, from this text.")
    TestRunner:assertNotContains(result, '"T"')
    TestRunner:assertContains(result, "the passage")
end)
TestRunner:test("basic (book): keeps Title: line", function()
    local result = MessageBuilder.build({
        prompt = { prompt = 'About "{title}".' }, context = "book",
        data = { book_metadata = { title = "T", author = "A" }, _book_info_level = "basic" },
    })
    TestRunner:assertContains(result, 'Title: "T" by A')
end)
TestRunner:test("no level set: keeps Title: line (back-compat default = basic)", function()
    local result = MessageBuilder.build({
        prompt = { prompt = 'x' }, context = "book",
        data = { book_metadata = { title = "T", author = "A" } },
    })
    TestRunner:assertContains(result, 'Title: "T" by A')
end)
TestRunner:test("none (highlight): drops From line, keeps selected text", function()
    local result = MessageBuilder.build({
        prompt = { prompt = "Explain." }, context = "highlight",
        data = { book_title = "T", book_author = "A", highlighted_text = "the passage", _book_info_level = "none" },
    })
    TestRunner:assertNotContains(result, 'From "T"')
    TestRunner:assertContains(result, "the passage")
end)
TestRunner:test("basic (highlight): keeps From line + selected text", function()
    local result = MessageBuilder.build({
        prompt = { prompt = "Explain." }, context = "highlight",
        data = { book_title = "T", book_author = "A", highlighted_text = "the passage", _book_info_level = "basic" },
    })
    TestRunner:assertContains(result, 'From "T" by A')
    TestRunner:assertContains(result, "the passage")
end)

TestRunner:test("full (book): appends progress/chapter/page after Title: line", function()
    local result = MessageBuilder.build({
        prompt = { prompt = "x" }, context = "book",
        data = { book_metadata = { title = "T", author = "A" }, _book_info_level = "full",
                 reading_progress = "62%", chapter_title = "Ch 3", page_number = "484" },
    })
    TestRunner:assertContains(result, 'Title: "T" by A')
    TestRunner:assertContains(result, "Reading progress: 62%")
    TestRunner:assertContains(result, "Current chapter: Ch 3")
    TestRunner:assertContains(result, "Page: 484")
end)
TestRunner:test("full degrades gracefully when position data absent (no stats)", function()
    local result = MessageBuilder.build({
        prompt = { prompt = "x" }, context = "book",
        data = { book_metadata = { title = "T", author = "A" }, _book_info_level = "full" },
    })
    TestRunner:assertContains(result, 'Title: "T" by A')
    TestRunner:assertNotContains(result, "Reading progress:")
end)
TestRunner:test("basic does NOT append position even if present", function()
    local result = MessageBuilder.build({
        prompt = { prompt = "x" }, context = "book",
        data = { book_metadata = { title = "T" }, _book_info_level = "basic", reading_progress = "62%" },
    })
    TestRunner:assertNotContains(result, "Reading progress:")
end)

-- Composition: book-info level × AI title/author override
TestRunner:suite("interaction: override + book-info level")

TestRunner:test("full + custom title/author: custom values AND position; original gone", function()
    local meta = BookSettings.applyMetadataOverride(REAL, makeDocSettings({ [KT] = "Fake T", [KA] = "Fake A" }))
    local result = MessageBuilder.build({
        prompt = { prompt = 'About "{title}"{author_clause}.' }, context = "book",
        data = { book_metadata = meta, _book_info_level = "full",
                 reading_progress = "62%", chapter_title = "Ch 3", page_number = "484" },
    })
    TestRunner:assertContains(result, 'Title: "Fake T" by Fake A', "custom in auto-block")
    TestRunner:assertContains(result, "Reading progress: 62%", "position present")
    TestRunner:assertContains(result, 'About "Fake T" by Fake A', "{title}/{author_clause} also custom")
    TestRunner:assertNotContains(result, "Real Title", "original suppressed")
    TestRunner:assertNotContains(result, "Real Author")
end)

TestRunner:test("none + custom title: nothing names the book, the custom title included (B500)", function()
    local meta = BookSettings.applyMetadataOverride(REAL, makeDocSettings({ [KT] = "Fake T" }))
    local result = MessageBuilder.build({
        prompt = { prompt = 'Create an X-Ray for "{title}".' }, context = "book",
        data = { book_metadata = meta, _book_info_level = "none" },
    })
    TestRunner:assertNotContains(result, 'Title: "', "generic auto-block suppressed")
    TestRunner:assertContains(result, "X-Ray for this text.", "{title} reads this text")
    TestRunner:assertNotContains(result, "Fake T", "the custom title is not sent either")
    TestRunner:assertNotContains(result, "Real Title", "original never appears")
end)

TestRunner:test("the Quick preset has no say over the book info (its switch was removed 2026-10-20)", function()
    local ds = makeDocSettings({ koassistant_book_info_level = "full" })
    TestRunner:assertEqual(BookSettings.resolveBookInfoLevel(ds,
        { book_info_in_chat = "basic", quick_preset_book_info_off = true, _quick_answer_active = true,
          _session_quick_answer = true }), "full", "a stale switch value and a Quick chat change nothing")
end)

TestRunner:test("the hold menu's Without / With book information for one run (B345, 2026-10-19)", function()
    local ds = makeDocSettings({ koassistant_book_info_level = "full" })
    TestRunner:assertEqual(BookSettings.resolveBookInfoLevel(ds,
        { book_info_in_chat = "basic", _run_book_info = "none" }), "none", "Without, after the bake")
    TestRunner:assertEqual(BookSettings.resolveBookInfoLevel(ds,
        { book_info_in_chat = "basic", _run_variant = { book_info = "none" } }), "none", "Without, before the bake (the funnel)")
    local none_ds = makeDocSettings({ koassistant_book_info_level = "none" })
    TestRunner:assertEqual(BookSettings.resolveBookInfoLevel(none_ds,
        { book_info_in_chat = "basic", _run_book_info = "on" }), "basic", "With where the book says None: Title & author")
    TestRunner:assertEqual(BookSettings.resolveBookInfoLevel(ds,
        { book_info_in_chat = "basic", _run_variant = { quick = true } }), "full", "a variant without the facet changes nothing")
    -- the dialog's Send book information switch: under a run option, over Quick and the standing level
    TestRunner:assertEqual(BookSettings.resolveBookInfoLevel(ds,
        { book_info_in_chat = "basic", _session_book_info = false }), "none", "switched off for this chat")
    TestRunner:assertEqual(BookSettings.resolveBookInfoLevel(none_ds,
        { book_info_in_chat = "basic", _session_book_info = true }), "basic", "switched on where the book says None")
    TestRunner:assertEqual(BookSettings.resolveBookInfoLevel(ds,
        { book_info_in_chat = "basic", _session_book_info = false, _run_book_info = "on" }), "full",
        "a run option beats the chat's switch")
end)

-- Per-book quiz overrides: per-book field > global > built-in default
TestRunner:suite("resolveQuiz")

local KQ = BookSettings.KEY_QUIZ

TestRunner:test("no per-book, no globals → built-in defaults", function()
    local q = BookSettings.resolveQuiz(makeDocSettings({}), {})
    TestRunner:assertEqual(q.count, 8)
    TestRunner:assertEqual(q.difficulty, "medium")
    TestRunner:assertEqual(q.mc, true)
    TestRunner:assertEqual(q.sa, true)
    TestRunner:assertEqual(q.essay, true)
    TestRunner:assertEqual(q.chapter_depth, 2)
    TestRunner:assertNil(q.enabled, "enabled raw (suppress-only) defaults nil")
    TestRunner:assertEqual(q.min_pages, 5, "gate active out of the box (schema default, not 0)")
    TestRunner:assertEqual(q.min_minutes, 3, "time gate active out of the box (schema default, not 0)")
end)

TestRunner:test("nil doc_settings → globals/defaults only", function()
    local q = BookSettings.resolveQuiz(nil, { quiz_question_count = 5 })
    TestRunner:assertEqual(q.count, 5)
    TestRunner:assertEqual(q.difficulty, "medium")
end)

TestRunner:test("globals win when no per-book table", function()
    local q = BookSettings.resolveQuiz(makeDocSettings({}), {
        quiz_question_count = 12, quiz_difficulty = "hard",
        quiz_mc_enabled = false, quiz_chapter_depth = 2, quiz_min_chapter_pages = 5,
    })
    TestRunner:assertEqual(q.count, 12)
    TestRunner:assertEqual(q.difficulty, "hard")
    TestRunner:assertEqual(q.mc, false, "global mc=false respected")
    TestRunner:assertEqual(q.chapter_depth, 2)
    TestRunner:assertEqual(q.min_pages, 5)
end)

TestRunner:test("per-book overrides each field", function()
    local q = BookSettings.resolveQuiz(makeDocSettings({ [KQ] = {
        count = 4, difficulty = "easy", mc = false, sa = false, essay = true,
        chapter_depth = 1, enabled = false, min_pages = 7,
    } }), {
        quiz_question_count = 12, quiz_difficulty = "hard",
        quiz_mc_enabled = true, quiz_chapter_depth = "toc_filter", quiz_min_chapter_pages = 5,
    })
    TestRunner:assertEqual(q.count, 4)
    TestRunner:assertEqual(q.difficulty, "easy")
    TestRunner:assertEqual(q.mc, false)
    TestRunner:assertEqual(q.sa, false)
    TestRunner:assertEqual(q.essay, true)
    TestRunner:assertEqual(q.chapter_depth, 1)
    TestRunner:assertEqual(q.enabled, false, "suppress-only flag carried raw")
    TestRunner:assertEqual(q.min_pages, 7)
end)

TestRunner:test("partial per-book: only count overridden; rest follow global", function()
    local q = BookSettings.resolveQuiz(makeDocSettings({ [KQ] = { count = 3 } }), {
        quiz_question_count = 12, quiz_difficulty = "hard", quiz_mc_enabled = false,
    })
    TestRunner:assertEqual(q.count, 3, "per-book count wins")
    TestRunner:assertEqual(q.difficulty, "hard", "difficulty follows global")
    TestRunner:assertEqual(q.mc, false, "mc follows global")
end)

TestRunner:test("per-book boolean false overrides a true global", function()
    local q = BookSettings.resolveQuiz(makeDocSettings({ [KQ] = { essay = false } }),
        { quiz_essay_enabled = true })
    TestRunner:assertEqual(q.essay, false)
end)

TestRunner:test("per-book boolean true overrides a false global", function()
    local q = BookSettings.resolveQuiz(makeDocSettings({ [KQ] = { mc = true } }),
        { quiz_mc_enabled = false })
    TestRunner:assertEqual(q.mc, true)
end)

TestRunner:test("per-book min_pages = 0 overrides a non-zero global (this book: no gate)", function()
    local q = BookSettings.resolveQuiz(makeDocSettings({ [KQ] = { min_pages = 0 } }),
        { quiz_min_chapter_pages = 5 })
    TestRunner:assertEqual(q.min_pages, 0)
end)

-- Per-book translation/dictionary language overrides
TestRunner:suite("applyLanguageOverride")

local SystemPrompts = require("koassistant.prompts.system_prompts")
local KTL = BookSettings.KEY_TRANSLATION_LANG
local KDL = BookSettings.KEY_DICTIONARY_LANG

TestRunner:test("nil doc_settings → identity", function()
    local cfg = { translation_language = "x" }
    TestRunner:assertEqual(BookSettings.applyLanguageOverride(cfg, nil), cfg)
end)

TestRunner:test("no per-book keys → identity (same table)", function()
    local cfg = { translation_language = "x" }
    TestRunner:assertEqual(BookSettings.applyLanguageOverride(cfg, makeDocSettings({})), cfg)
end)

TestRunner:test("empty-string overrides are treated as follow-global (identity)", function()
    local cfg = { translation_language = "x" }
    TestRunner:assertEqual(BookSettings.applyLanguageOverride(cfg, makeDocSettings({ [KTL] = "", [KDL] = "" })), cfg)
end)

TestRunner:test("translation override → new table, forces use_primary=false", function()
    local cfg = { translation_use_primary = true, translation_language = "english" }
    local out = BookSettings.applyLanguageOverride(cfg, makeDocSettings({ [KTL] = "spanish" }))
    TestRunner:assertEqual(out.translation_language, "spanish")
    TestRunner:assertEqual(out.translation_use_primary, false)
    TestRunner:assertEqual(cfg.translation_use_primary, true, "input not mutated")
    TestRunner:assertEqual(cfg.translation_language, "english", "input not mutated")
end)

TestRunner:test("dictionary override → dictionary_language set, translation untouched", function()
    local out = BookSettings.applyLanguageOverride(
        { dictionary_language = "english", translation_language = "english", translation_use_primary = true },
        makeDocSettings({ [KDL] = "french" }))
    TestRunner:assertEqual(out.dictionary_language, "french")
    TestRunner:assertEqual(out.translation_use_primary, true, "dict override leaves translation alone")
end)

TestRunner:test("both overrides applied", function()
    local out = BookSettings.applyLanguageOverride(
        { translation_use_primary = true }, makeDocSettings({ [KTL] = "german", [KDL] = "italian" }))
    TestRunner:assertEqual(out.translation_language, "german")
    TestRunner:assertEqual(out.translation_use_primary, false)
    TestRunner:assertEqual(out.dictionary_language, "italian")
end)

-- End-to-end: the override must actually change the resolved language, even when the
-- global is set to "use primary" (which would otherwise ignore translation_language).
TestRunner:suite("integration: per-book language reaches the resolver")

TestRunner:test("book translation language wins over global use-primary", function()
    local base = {
        translation_use_primary = true,  -- global would use primary
        primary_language = "english",
        translation_language = "english",
    }
    local cfg = BookSettings.applyLanguageOverride(base, makeDocSettings({ [KTL] = "spanish" }))
    TestRunner:assertEqual(SystemPrompts.getEffectiveTranslationLanguage(cfg), "spanish")
    -- Without the override the global resolves to the primary. The resolver returns the
    -- primary as a display name ("English"); the override returns the raw id ("spanish"),
    -- exactly as the global translation_language picker does — the point is they differ.
    TestRunner:assertEqual(SystemPrompts.getEffectiveTranslationLanguage(base), "English")
end)

TestRunner:test("book dictionary language wins over global follow-translation", function()
    local base = {
        dictionary_language = "__FOLLOW_TRANSLATION__",
        translation_use_primary = true, primary_language = "english", translation_language = "english",
    }
    local cfg = BookSettings.applyLanguageOverride(base, makeDocSettings({ [KDL] = "japanese" }))
    TestRunner:assertEqual(SystemPrompts.getEffectiveDictionaryLanguage(cfg), "japanese")
end)

-- Per-book MAIN AI response language (the "Always respond in X" directive)
TestRunner:suite("applyResponseLanguageOverride")

local KRL = BookSettings.KEY_RESPONSE_LANG

TestRunner:test("nil doc_settings / no key / empty → identity", function()
    local cfg = { interaction_languages = { "english" } }
    TestRunner:assertEqual(BookSettings.applyResponseLanguageOverride(cfg, nil), cfg)
    TestRunner:assertEqual(BookSettings.applyResponseLanguageOverride(cfg, makeDocSettings({})), cfg)
    TestRunner:assertEqual(BookSettings.applyResponseLanguageOverride(cfg, makeDocSettings({ [KRL] = "" })), cfg)
end)

TestRunner:test("override prepends (deduped) and sets primary; input not mutated", function()
    local cfg = { interaction_languages = { "english", "french" }, primary_language = "english" }
    local out = BookSettings.applyResponseLanguageOverride(cfg, makeDocSettings({ [KRL] = "spanish" }))
    TestRunner:assertEqual(out.interaction_languages[1], "spanish", "book lang first")
    TestRunner:assertEqual(out.interaction_languages[2], "english")
    TestRunner:assertEqual(out.interaction_languages[3], "french")
    TestRunner:assertEqual(out.primary_language, "spanish")
    TestRunner:assertEqual(#cfg.interaction_languages, 2, "input list not mutated")
end)

TestRunner:test("override dedups when already present", function()
    local out = BookSettings.applyResponseLanguageOverride(
        { interaction_languages = { "english", "spanish" } }, makeDocSettings({ [KRL] = "spanish" }))
    TestRunner:assertEqual(out.interaction_languages[1], "spanish")
    TestRunner:assertEqual(out.interaction_languages[2], "english")
    TestRunner:assertEqual(#out.interaction_languages, 2, "no duplicate spanish")
end)

TestRunner:test("override parses the legacy comma-string list", function()
    local out = BookSettings.applyResponseLanguageOverride(
        { user_languages = "english, french" }, makeDocSettings({ [KRL] = "german" }))
    TestRunner:assertEqual(out.interaction_languages[1], "german")
    TestRunner:assertEqual(out.interaction_languages[2], "english")
    TestRunner:assertEqual(out.interaction_languages[3], "french")
end)

TestRunner:test("end-to-end: the response-language instruction switches to the book language", function()
    local cfg = BookSettings.applyResponseLanguageOverride(
        { interaction_languages = { "english" }, primary_language = "english" },
        makeDocSettings({ [KRL] = "spanish" }))
    local instr = SystemPrompts.buildLanguageInstruction(cfg.interaction_languages, cfg.primary_language)
    -- the book's language joins the reader's: two languages, the switch first (B893)
    TestRunner:assertContains(instr, "holds no words of their own, respond in spanish.")
    -- without the override the instruction would say english
    local base = SystemPrompts.buildLanguageInstruction({ "english" }, "english")
    TestRunner:assertContains(base, "Always respond in english")
end)

-- End-to-end quiz wiring: a per-book sidecar → resolveQuiz → the emitted instructions.
-- This is the path the quiz-instruction builder runs in handlePredefinedPrompt.
TestRunner:suite("quiz override reaches the emitted instructions")

local QuizPrompt = require("koassistant.quiz.quiz_prompt")

TestRunner:test("defaults (no override): 8 questions, medium, all three types", function()
    local instr = QuizPrompt.build(BookSettings.resolveQuiz(makeDocSettings({}), {}))
    TestRunner:assertContains(instr, "Generate exactly 8 questions")
    TestRunner:assertContains(instr, "Difficulty: Medium")
    TestRunner:assertContains(instr, "multiple_choice")
    TestRunner:assertContains(instr, "short_answer")
    TestRunner:assertContains(instr, "essay")
end)

TestRunner:test("per-book count+difficulty+types flow through to instructions", function()
    local ds = makeDocSettings({ [KQ] = { count = 4, difficulty = "hard", mc = true, sa = false, essay = false } })
    local instr = QuizPrompt.build(BookSettings.resolveQuiz(ds, {
        quiz_question_count = 12, quiz_difficulty = "easy",  -- globals that must be overridden
    }))
    TestRunner:assertContains(instr, "Generate exactly 4 questions", "per-book count wins")
    TestRunner:assertContains(instr, "Difficulty: Hard", "per-book difficulty wins")
    TestRunner:assertContains(instr, 'All 4 questions must be type "multiple_choice"', "single enabled type")
    TestRunner:assertNotContains(instr, "short_answer", "disabled type absent")
    TestRunner:assertNotContains(instr, "Generate exactly 12", "global count overridden")
end)

TestRunner:test("all types disabled per-book → falls back to multiple choice", function()
    local ds = makeDocSettings({ [KQ] = { mc = false, sa = false, essay = false } })
    local instr = QuizPrompt.build(BookSettings.resolveQuiz(ds, {}))
    TestRunner:assertContains(instr, "multiple_choice")
end)

-- Customized-count indicator + reset
TestRunner:suite("countCustomized + resetBook")

local function makeMutableDocSettings(map)
    return {
        _data = map or {},
        readSetting = function(self, k) return self._data[k] end,
        saveSetting = function(self, k, v) self._data[k] = v end,
        flush = function() end,
    }
end

TestRunner:test("nil / empty → 0 customized", function()
    TestRunner:assertEqual(BookSettings.countCustomized(nil), 0)
    TestRunner:assertEqual(BookSettings.countCustomized(makeDocSettings({})), 0)
end)

TestRunner:test('counts each non-nil key, including send-empty ("")', function()
    local ds = makeDocSettings({
        koassistant_book_domain = "philosophy",
        [KQ] = { count = 4 },
        [KT] = "",  -- send-empty title IS a customization
    })
    TestRunner:assertEqual(BookSettings.countCustomized(ds), 3)
end)

TestRunner:test("resetBook clears every owned key", function()
    local ds = makeMutableDocSettings({
        koassistant_book_domain = "philosophy",
        koassistant_book_research_mode = true,
        [KQ] = { count = 4 },
        [KT] = "IJ",
        [KTL] = "spanish",
    })
    TestRunner:assertEqual(BookSettings.countCustomized(ds), 5)
    BookSettings.resetBook(ds)
    TestRunner:assertEqual(BookSettings.countCustomized(ds), 0)
end)

TestRunner:test("setQuizField sets a field on an empty book (the popup's disable path)", function()
    local ds = makeMutableDocSettings({})
    BookSettings.setQuizField(ds, "enabled", false)
    TestRunner:assertEqual(BookSettings.resolveQuiz(ds, {}).enabled, false, "enabled=false persisted")
    TestRunner:assertEqual(ds._data[KQ].enabled, false)
end)
TestRunner:test("setQuizField merges without clobbering other fields", function()
    local ds = makeMutableDocSettings({ [KQ] = { count = 4 } })
    BookSettings.setQuizField(ds, "enabled", false)
    TestRunner:assertEqual(ds._data[KQ].count, 4, "existing field kept")
    TestRunner:assertEqual(ds._data[KQ].enabled, false)
end)
TestRunner:test("setQuizField clearing the only field drops the table", function()
    local ds = makeMutableDocSettings({ [KQ] = { enabled = false } })
    BookSettings.setQuizField(ds, "enabled", nil)
    TestRunner:assertNil(ds._data[KQ], "emptied table cleared")
end)
TestRunner:test("setQuizField nil doc_settings is a no-op", function()
    BookSettings.setQuizField(nil, "enabled", false)  -- must not error
end)

TestRunner:test("SIDECAR_KEYS covers all KEY_ constants", function()
    local present = {}
    for _i, k in ipairs(BookSettings.SIDECAR_KEYS) do present[k] = true end
    for _i, k in ipairs({ BookSettings.KEY_SPOILER_FREE, BookSettings.KEY_BOOK_INFO,
        BookSettings.KEY_AI_TITLE, BookSettings.KEY_AI_AUTHOR, BookSettings.KEY_QUIZ,
        BookSettings.KEY_TRANSLATION_LANG, BookSettings.KEY_DICTIONARY_LANG,
        BookSettings.KEY_RESPONSE_LANG }) do
        if not present[k] then error("SIDECAR_KEYS missing " .. tostring(k)) end
    end
end)

-- Reading-time gate (pass 2): resolveQuiz min_minutes + getReadingTimeInRange fail-open
TestRunner:suite("resolveQuiz min_minutes")

TestRunner:test("default 3 when nothing set (gate active out of the box)", function()
    TestRunner:assertEqual(BookSettings.resolveQuiz(makeDocSettings({}), {}).min_minutes, 3)
end)
TestRunner:test("falls back to global", function()
    TestRunner:assertEqual(
        BookSettings.resolveQuiz(makeDocSettings({}), { quiz_min_chapter_time = 3 }).min_minutes, 3)
end)
TestRunner:test("per-book wins over global", function()
    TestRunner:assertEqual(
        BookSettings.resolveQuiz(makeDocSettings({ [KQ] = { min_minutes = 10 } }),
            { quiz_min_chapter_time = 3 }).min_minutes, 10)
end)
TestRunner:test("per-book 0 overrides a non-zero global", function()
    TestRunner:assertEqual(
        BookSettings.resolveQuiz(makeDocSettings({ [KQ] = { min_minutes = 0 } }),
            { quiz_min_chapter_time = 3 }).min_minutes, 0)
end)

TestRunner:suite("getReadingTimeInRange fail-open")

local StatsReader = require("koassistant.books.stats_reader")
TestRunner:test("non-number args → nil", function()
    TestRunner:assertNil(StatsReader.getReadingTimeInRange("x", 1, 5))
    TestRunner:assertNil(StatsReader.getReadingTimeInRange(1, nil, 5))
end)
TestRunner:test("no stats DB available → nil (caller fails open)", function()
    TestRunner:assertNil(StatsReader.getReadingTimeInRange(1, 1, 5))
end)

TestRunner:suite("AI Book Tools posture (tools_ux_plan.md §1)")

local function fakeDocSettings(values)
    return { readSetting = function(_self, key) return values[key] end }
end

TestRunner:test("resolveBookTools: per-book override > global > what it ships as (on, B1073)", function()
    TestRunner:assertEqual(BookSettings.resolveBookTools(nil, nil), true,
        "no book, no features → on (must match the schema default)")
    TestRunner:assertEqual(BookSettings.resolveBookTools(nil, { enable_book_tools = false }), false,
        "global off, no book override")
    local ds = fakeDocSettings({ koassistant_book_tools = false })
    TestRunner:assertEqual(BookSettings.resolveBookTools(ds, { enable_book_tools = true }), false,
        "per-book off wins over global on")
    ds = fakeDocSettings({ koassistant_book_tools = true })
    TestRunner:assertEqual(BookSettings.resolveBookTools(ds, { enable_book_tools = false }), true,
        "per-book on wins over global off")
end)

TestRunner:test("resolveBookTools: legacy posture strings keep resolving (sidecars never mass-migrate)", function()
    local ds = fakeDocSettings({ koassistant_book_tools = "auto" })
    TestRunner:assertEqual(BookSettings.resolveBookTools(ds, { enable_book_tools = false }), true,
        "legacy per-book auto → on")
    ds = fakeDocSettings({ koassistant_book_tools = "manual" })
    TestRunner:assertEqual(BookSettings.resolveBookTools(ds, { enable_book_tools = true }), false,
        "legacy per-book manual → off")
    ds = fakeDocSettings({ koassistant_book_tools = "off" })
    TestRunner:assertEqual(BookSettings.resolveBookTools(ds, { enable_book_tools = true }), false,
        "legacy per-book off → off (default only — no hard kill anymore)")
    TestRunner:assertEqual(BookSettings.resolveBookTools(nil, { tools_posture = "manual" }), false,
        "unmigrated legacy global manual → off")
    TestRunner:assertEqual(BookSettings.resolveBookTools(nil, { tools_posture = "auto" }), true,
        "unmigrated legacy global auto → on")
    TestRunner:assertEqual(BookSettings.resolveBookTools(nil,
        { enable_book_tools = true, tools_posture = "off" }), true,
        "new key wins over stale legacy key")
end)

TestRunner:test("resolveBookTools: unknown values fall through, never wedge", function()
    local ds = fakeDocSettings({ koassistant_book_tools = "banana" })
    TestRunner:assertEqual(BookSettings.resolveBookTools(ds, { enable_book_tools = false }), false,
        "corrupt sidecar value falls through to the global")
    TestRunner:assertEqual(BookSettings.resolveBookTools(nil, { tools_posture = 42 }), true,
        "corrupt legacy global falls through to what it ships as (on)")
end)

TestRunner:test("KEY_TOOLS is registered in SIDECAR_KEYS (reset/count coverage)", function()
    local found = false
    for _i, key in ipairs(BookSettings.SIDECAR_KEYS) do
        if key == BookSettings.KEY_TOOLS then found = true end
    end
    TestRunner:assertEqual(found, true, "koassistant_book_tools missing from SIDECAR_KEYS")
end)

TestRunner:test("resolveBookTextLanguage: off by default, metadata when set, per-book beats global", function()
    local R = BookSettings.resolveBookTextLanguage
    TestRunner:assertNil(R(nil, nil, "ar"), "no settings at all → off")
    TestRunner:assertNil(R(fakeDocSettings({}), { book_text_language = "off" }, "ar"), "global off")
    TestRunner:assertEqual(R(fakeDocSettings({}), { book_text_language = "metadata" }, "ar"), "ar", "global metadata → recorded language")
    TestRunner:assertNil(R(fakeDocSettings({}), { book_text_language = "metadata" }, nil), "metadata unknown → nothing, never 'unknown'")
    TestRunner:assertNil(R(fakeDocSettings({}), { book_text_language = "metadata" }, ""), "empty metadata → nothing")
    TestRunner:assertNil(R(fakeDocSettings({ koassistant_book_text_language = "off" }), { book_text_language = "metadata" }, "ar"), "per-book off beats global metadata")
    TestRunner:assertEqual(R(fakeDocSettings({ koassistant_book_text_language = "metadata" }), { book_text_language = "off" }, "ar"), "ar", "per-book metadata beats global off")
    TestRunner:assertEqual(R(fakeDocSettings({ koassistant_book_text_language = "French" }), nil, nil), "French", "a picked language rides by its English name (ids are English; the native display is UI only)")
    TestRunner:assertEqual(R(fakeDocSettings({ koassistant_book_text_language = "German and Latin" }), nil, nil), "German and Latin", "typed text rides as is")
    TestRunner:assertEqual(BookSettings.textLanguageLabel("metadata", "ar"), "From metadata (ar)", "label with the recorded language")
    TestRunner:assertEqual(BookSettings.textLanguageLabel("metadata", nil), "From metadata (not recorded)", "label without")
    TestRunner:assertEqual(BookSettings.textLanguageLabel("off"), "Off", "off label")
    local found = false
    for _i, key in ipairs(BookSettings.SIDECAR_KEYS) do
        if key == BookSettings.KEY_TEXT_LANG then found = true end
    end
    TestRunner:assertEqual(found, true, "koassistant_book_text_language registered in SIDECAR_KEYS")
end)

TestRunner:suite("Web search per-book layer (book_scoped_controls_plan.md §5)")

TestRunner:test("webSearchOverride: tri-state raw override", function()
    TestRunner:assertNil(BookSettings.webSearchOverride(nil), "no book → nil")
    TestRunner:assertNil(BookSettings.webSearchOverride(fakeDocSettings({})), "no override → nil")
    TestRunner:assertEqual(BookSettings.webSearchOverride(
        fakeDocSettings({ koassistant_book_web_search = true })), true, "explicit on")
    TestRunner:assertEqual(BookSettings.webSearchOverride(
        fakeDocSettings({ koassistant_book_web_search = false })), false, "explicit off")
end)

TestRunner:test("resolveWebSearch: per-book override > global (opt-in, default false)", function()
    TestRunner:assertEqual(BookSettings.resolveWebSearch(nil, nil), false,
        "no book, no features → false (matches schema default)")
    TestRunner:assertEqual(BookSettings.resolveWebSearch(nil, { enable_web_search = true }), true,
        "global on, no book")
    local ds = fakeDocSettings({ koassistant_book_web_search = false })
    TestRunner:assertEqual(BookSettings.resolveWebSearch(ds, { enable_web_search = true }), false,
        "per-book off wins over global on")
    ds = fakeDocSettings({ koassistant_book_web_search = true })
    TestRunner:assertEqual(BookSettings.resolveWebSearch(ds, { enable_web_search = false }), true,
        "per-book on wins over global off")
    ds = fakeDocSettings({})
    TestRunner:assertEqual(BookSettings.resolveWebSearch(ds, {}), false,
        "no layers set → off")
end)

TestRunner:suite("Effort dials per-book layer (T1: chip-hold effort surfacing)")

TestRunner:test("resolveToolEffort: per-book override > global > standard", function()
    TestRunner:assertEqual(BookSettings.resolveToolEffort(nil, nil), "standard",
        "no book, no features → standard (schema default)")
    TestRunner:assertEqual(BookSettings.resolveToolEffort(nil, { tool_lookup_effort = "thorough" }), "thorough",
        "global used when no book override")
    local ds = fakeDocSettings({ koassistant_book_tool_effort = "quick" })
    TestRunner:assertEqual(BookSettings.resolveToolEffort(ds, { tool_lookup_effort = "thorough" }), "quick",
        "per-book wins over global")
    TestRunner:assertEqual(BookSettings.resolveToolEffort(
        fakeDocSettings({ koassistant_book_tool_effort = "bogus" }), { tool_lookup_effort = "thorough" }), "thorough",
        "invalid per-book falls through to global")
    TestRunner:assertEqual(BookSettings.resolveToolEffort(fakeDocSettings({}), { tool_lookup_effort = "nonsense" }),
        "standard", "invalid global falls through to standard")
end)

TestRunner:test("resolveWebEffort: per-book override > global > standard", function()
    TestRunner:assertEqual(BookSettings.resolveWebEffort(nil, nil), "standard",
        "no book, no features → standard")
    TestRunner:assertEqual(BookSettings.resolveWebEffort(nil, { web_search_effort = "light" }), "light",
        "global used when no book override")
    local ds = fakeDocSettings({ koassistant_book_web_effort = "thorough" })
    TestRunner:assertEqual(BookSettings.resolveWebEffort(ds, { web_search_effort = "light" }), "thorough",
        "per-book wins over global")
    TestRunner:assertEqual(BookSettings.resolveWebEffort(
        fakeDocSettings({ koassistant_book_web_effort = "quick" }), { web_search_effort = "light" }), "light",
        "invalid per-book (quick is tools-only) falls through to global")
end)

TestRunner:test("effort labels map values (standard is the fallback)", function()
    TestRunner:assertEqual(BookSettings.toolEffortLabel("quick"), "Light", "tool quick")
    TestRunner:assertEqual(BookSettings.toolEffortLabel("thorough"), "Thorough", "tool thorough")
    TestRunner:assertEqual(BookSettings.toolEffortLabel(nil), "Standard", "tool nil → Standard")
    TestRunner:assertEqual(BookSettings.webEffortLabel("light"), "Light", "web light")
    TestRunner:assertEqual(BookSettings.webEffortLabel("thorough"), "Thorough", "web thorough")
    TestRunner:assertEqual(BookSettings.webEffortLabel(nil), "Standard", "web nil → Standard")
end)

TestRunner:test("KEY_TOOL_EFFORT and KEY_WEB_EFFORT are in SIDECAR_KEYS (reset/count coverage)", function()
    local have = {}
    for _i, key in ipairs(BookSettings.SIDECAR_KEYS) do have[key] = true end
    TestRunner:assertEqual(have[BookSettings.KEY_TOOL_EFFORT], true, "tool effort key registered")
    TestRunner:assertEqual(have[BookSettings.KEY_WEB_EFFORT], true, "web effort key registered")
    TestRunner:assertEqual(have[BookSettings.KEY_TOOL_WHOLE_TEXT], true, "read-whole size key registered")
end)

TestRunner:test("resolveToolWholeText: per-book override > global > Medium; Off is a pick (B402)", function()
    TestRunner:assertEqual(BookSettings.resolveToolWholeText(nil, nil), true,
        "nothing set → Medium (true, the schema default)")
    TestRunner:assertEqual(BookSettings.resolveToolWholeText(nil, { tool_whole_text = "small" }), "small",
        "the global when the book sets nothing")
    TestRunner:assertEqual(BookSettings.resolveToolWholeText(nil, { tool_whole_text = false }), false,
        "a global Off stays Off")
    TestRunner:assertEqual(BookSettings.resolveToolWholeText(
        fakeDocSettings({ koassistant_book_tool_whole_text = false }), { tool_whole_text = "large" }), false,
        "the book's Off beats a global Large")
    TestRunner:assertEqual(BookSettings.resolveToolWholeText(
        fakeDocSettings({ koassistant_book_tool_whole_text = "large" }), { tool_whole_text = false }), "large",
        "the book's Large beats a global Off")
    TestRunner:assertEqual(BookSettings.wholeTextLabel(false), "Off", "label Off")
    TestRunner:assertEqual(BookSettings.wholeTextLabel("small"), "Small", "label Small")
    TestRunner:assertEqual(BookSettings.wholeTextLabel(true), "Medium", "label Medium")
    TestRunner:assertEqual(BookSettings.wholeTextLabel(nil), "Medium", "label for nothing set")
    TestRunner:assertEqual(BookSettings.wholeTextLabel("large"), "Large", "label Large")
end)

TestRunner:test("KEY_WEB_SEARCH, KEY_DOMAIN, KEY_TYPE and KEY_RESEARCH are in SIDECAR_KEYS", function()
    local found = {}
    for _i, key in ipairs(BookSettings.SIDECAR_KEYS) do found[key] = true end
    TestRunner:assertEqual(found[BookSettings.KEY_WEB_SEARCH] == true, true,
        "koassistant_book_web_search missing from SIDECAR_KEYS")
    TestRunner:assertEqual(found["koassistant_book_domain"] == true, true,
        "KEY_DOMAIN constant must keep the original key string")
    TestRunner:assertEqual(found["koassistant_book_type"] == true, true, "KEY_TYPE")
    TestRunner:assertEqual(found["koassistant_book_research_mode"] == true, true,
        "KEY_RESEARCH constant must keep the original key string")
    TestRunner:assertEqual(found[BookSettings.KEY_HIGHLIGHT_CONTEXT] == true, true,
        "koassistant_book_highlight_context missing from SIDECAR_KEYS")
    TestRunner:assertEqual(found[BookSettings.KEY_DICTIONARY_CONTEXT] == true, true,
        "koassistant_book_dictionary_context missing from SIDECAR_KEYS")
    TestRunner:assertEqual(found[BookSettings.KEY_XRAY_AUTO] == true, true,
        "koassistant_book_xray_auto missing from SIDECAR_KEYS")
    TestRunner:assertEqual(found[BookSettings.KEY_QUICK_ANSWER] == true, true,
        "koassistant_book_quick_answer missing from SIDECAR_KEYS")
    TestRunner:assertEqual(found[BookSettings.KEY_TOOL_EFFORT] == true, true,
        "koassistant_book_tool_effort missing from SIDECAR_KEYS")
    TestRunner:assertEqual(found[BookSettings.KEY_WEB_EFFORT] == true, true,
        "koassistant_book_web_effort missing from SIDECAR_KEYS")
    TestRunner:assertEqual(found[BookSettings.KEY_XRAY_GOAL] == true, true,
        "koassistant_book_xray_goal missing from SIDECAR_KEYS (round 21)")
    TestRunner:assertEqual(found[BookSettings.KEY_BACKGROUND] == true, true,
        "koassistant_book_background missing from SIDECAR_KEYS (book_background_plan.md)")
    TestRunner:assertEqual(found[BookSettings.KEY_XRAY_SPACING] == true, true,
        "koassistant_book_xray_spacing missing from SIDECAR_KEYS (spacing slice)")
    TestRunner:assertEqual(found[BookSettings.KEY_TEXT_ALONG] == true, true,
        "koassistant_book_text_along missing from SIDECAR_KEYS (B1072)")
    TestRunner:assertEqual(found[BookSettings.KEY_SYNC] == true, true,
        "koassistant_book_sync missing from SIDECAR_KEYS (B1129)")
    TestRunner:assertEqual(found[BookSettings.KEY_XRAY_INSTRUCTIONS] == true, true,
        "koassistant_book_xray_instructions missing from SIDECAR_KEYS (B979)")
    TestRunner:assertEqual(#BookSettings.SIDECAR_KEYS, 51, "51 per-book keys expected (the reader's own instructions for the X-Ray, B979, 2026-12-29; whether the book is synced, B1129, 2026-12-28; what goes along with every request, B1072, 2026-12-26; what the text is, B973, 2026-12-26; Read Pages as Images, B1039, 2026-12-24; the image layout, B882, 2026-12-22; the image style, #132, 2026-12-07; who translates, B785, 2026-11-30; the text around what you tap, B395 slice 2, 2026-10-14; the read-whole size, B402, 2026-10-03; carried entries, #116 / B393, and the status block, B271, 2026-10-03; incl. 5 privacy values + xray promotion hold + checkpoint spacing + 9 marking & lookup overrides incl. upcoming-entities, intercept, card, card length, ahead card (B269) + xray categories + xray depth (2026-08-25) + book text language (2026-09-10) + xray type (B337c, 2026-09-29); xray highlights removed with reader engagement 2026-08-18)")
end)

TestRunner:suite("resolveXrayMarking (2026-08-15: popup edits the book layer)")
TestRunner:test("nothing set: schema defaults, no override", function()
    local m = BookSettings.resolveXrayMarking(makeDocSettings({}), {})
    TestRunner:assertEqual(m.enabled, true, "marking default ON")
    TestRunner:assertEqual(m.density, "10", "density default")
    TestRunner:assertEqual(m.families, "all", "families default")
    TestRunner:assertEqual(m.tap, true, "tap default ON")
    TestRunner:assertEqual(m.has_override, false, "no override")
end)
TestRunner:test("globals flow through when book layer empty", function()
    local m = BookSettings.resolveXrayMarking(makeDocSettings({}),
        { xray_marking = false, xray_marking_density = "all", xray_marking_families = "people" })
    TestRunner:assertEqual(m.enabled, false, "global off honored")
    TestRunner:assertEqual(m.density, "all", "global density")
    TestRunner:assertEqual(m.families, "people", "global families")
    TestRunner:assertEqual(m.has_override, false, "still no book override")
end)
TestRunner:test("book layer beats globals both directions", function()
    local m = BookSettings.resolveXrayMarking(makeDocSettings({
        [BookSettings.KEY_XRAY_MARKING] = true,
        [BookSettings.KEY_XRAY_MARKING_DENSITY] = "once",
        [BookSettings.KEY_XRAY_MARKING_TAP] = false,
    }), { xray_marking = false, xray_marking_density = "all", xray_marking_tap = true })
    TestRunner:assertEqual(m.enabled, true, "book ON beats global off")
    TestRunner:assertEqual(m.density, "once", "book density wins")
    TestRunner:assertEqual(m.tap, false, "book tap-off beats global on")
    TestRunner:assertEqual(m.families, "all", "unset family follows global default chain")
    TestRunner:assertEqual(m.has_override, true, "override flagged")
end)
TestRunner:test("nil doc_settings = global-only resolution", function()
    local m = BookSettings.resolveXrayMarking(nil, { xray_marking_density = "25" })
    TestRunner:assertEqual(m.density, "25", "globals only")
    TestRunner:assertEqual(m.has_override, false, "no ds, no override")
end)
TestRunner:test("intercept + card (round 5): defaults, book layer beats the global pair", function()
    local m = BookSettings.resolveXrayMarking(makeDocSettings({}), {})
    TestRunner:assertEqual(m.intercept, true, "intercept default ON")
    TestRunner:assertEqual(m.card, "footnote", "card default footnote")
    m = BookSettings.resolveXrayMarking(makeDocSettings({}),
        { xray_selection_intercept = false, xray_card_landing = false })
    TestRunner:assertEqual(m.intercept, false, "global intercept off honored")
    TestRunner:assertEqual(m.card, "full", "global landing-off maps to full")
    m = BookSettings.resolveXrayMarking(makeDocSettings({}),
        { xray_card_style = "popup" })
    TestRunner:assertEqual(m.card, "popup", "global style popup maps through")
    m = BookSettings.resolveXrayMarking(makeDocSettings({
        [BookSettings.KEY_XRAY_INTERCEPT] = false,
        [BookSettings.KEY_XRAY_CARD] = "popup",
    }), { xray_card_landing = false })
    TestRunner:assertEqual(m.intercept, false, "book intercept-off beats default-on global")
    TestRunner:assertEqual(m.card, "popup", "book card beats the global pair")
    TestRunner:assertEqual(m.has_override, true, "override flagged")
    m = BookSettings.resolveXrayMarking(makeDocSettings({
        [BookSettings.KEY_XRAY_CARD] = "bogus",
    }), {})
    TestRunner:assertEqual(m.card, "footnote", "junk book card value falls to the global chain")
end)

TestRunner:test("the card's two small lines: one value for all books, each with its own default", function()
    local function two(features)
        local m = BookSettings.resolveXrayMarking(makeDocSettings({}), features)
        TestRunner:assertEqual(m.has_override, false, "no book has its own")
        return BookSettings.xrayCardLineLabel(m.card_connections) .. ", " .. BookSettings.xrayCardLineLabel(m.card_names)
    end
    TestRunner:assertEqual(two({}), "Always, With the whole entry")
    TestRunner:assertEqual(two({ xray_card_connections = "never", xray_card_names = "always" }), "Never, Always")
end)

TestRunner:test("ahead (Names from Later Pages): default ON, tri-state book layer beats global", function()
    local m = BookSettings.resolveXrayMarking(makeDocSettings({}), {})
    TestRunner:assertEqual(m.ahead, true, "ahead default ON")
    m = BookSettings.resolveXrayMarking(makeDocSettings({}),
        { xray_show_ahead_entities = false })
    TestRunner:assertEqual(m.ahead, false, "global off honored")
    TestRunner:assertEqual(m.has_override, false, "global off is not a book override")
    m = BookSettings.resolveXrayMarking(makeDocSettings({
        [BookSettings.KEY_XRAY_AHEAD] = true,
    }), { xray_show_ahead_entities = false })
    TestRunner:assertEqual(m.ahead, true, "book ON beats global off")
    TestRunner:assertEqual(m.has_override, true, "override flagged")
    m = BookSettings.resolveXrayMarking(makeDocSettings({
        [BookSettings.KEY_XRAY_AHEAD] = false,
    }), {})
    TestRunner:assertEqual(m.ahead, false, "book OFF beats default-on global")
end)

TestRunner:test("xraySpacingOverride: valid ratio passes, junk and out-of-range are nil", function()
    local function ds_with(v)
        return { readSetting = function(_, key)
            if key == BookSettings.KEY_XRAY_SPACING then return v end
        end }
    end
    TestRunner:assertEqual(BookSettings.xraySpacingOverride(ds_with(0.05)), 0.05, "5% override")
    TestRunner:assertEqual(BookSettings.xraySpacingOverride(ds_with(0.025)), 0.025, "2.5% override")
    TestRunner:assertEqual(BookSettings.xraySpacingOverride(ds_with(nil)), nil, "unset = formula")
    TestRunner:assertEqual(BookSettings.xraySpacingOverride(ds_with(0)), nil, "zero rejected")
    TestRunner:assertEqual(BookSettings.xraySpacingOverride(ds_with(0.9)), nil, "above half rejected")
    TestRunner:assertEqual(BookSettings.xraySpacingOverride(ds_with("junk")), nil, "junk rejected")
    TestRunner:assertEqual(BookSettings.xraySpacingOverride(nil), nil, "no doc_settings")
end)

TestRunner:suite("Quick Answer default (controls_parity_plan.md §8c.7)")

TestRunner:test("resolveQuickAnswerDefault: per-book override > global (opt-in, default false)", function()
    local ds_on = { readSetting = function(_, key)
        if key == BookSettings.KEY_QUICK_ANSWER then return true end
    end }
    local ds_off = { readSetting = function(_, key)
        if key == BookSettings.KEY_QUICK_ANSWER then return false end
    end }
    local ds_nil = { readSetting = function() return nil end }
    TestRunner:assertEqual(BookSettings.resolveQuickAnswerDefault(ds_on, { quick_answer_default = false }), true,
        "per-book true beats global false")
    TestRunner:assertEqual(BookSettings.resolveQuickAnswerDefault(ds_off, { quick_answer_default = true }), false,
        "per-book false beats global true")
    TestRunner:assertEqual(BookSettings.resolveQuickAnswerDefault(ds_nil, { quick_answer_default = true }), true,
        "nil override follows global true")
    TestRunner:assertEqual(BookSettings.resolveQuickAnswerDefault(nil, {}), false,
        "no book, unset global = off (opt-in default)")
end)

-- The Quick Settings tile and the highlight menu's button are one switch (B1051)
-- (whose value a tap turns over, for every such switch: test_folder_settings.lua)
TestRunner:test("the Quick Answer switch: its words, and a tap, which says where it could change nothing", function()
    local own, layer = {}, nil
    local ds = {
        readSetting = function(_, key) return own[key] end,
        saveSetting = function(_, key, value) own[key] = value end,
        flush = function() end,
    }
    local function label(global) return BookSettings.quickAnswerLabel(ds, { quick_answer_default = global }) end
    TestRunner:assertEqual(label(nil), "Quick Answer: Off")
    TestRunner:assertEqual(label(true), "Quick Answer: On")
    TestRunner:assertEqual(BookSettings.quickAnswerLabel(nil, { quick_answer_default = true }), "Quick Answer: On", "no book open")
    own[BookSettings.KEY_QUICK_ANSWER] = false
    TestRunner:assertEqual(label(true), "Quick Answer: Off (book)", "the value in effect, and whose it is")

    local features, saved = {}, 0
    local plugin = {
        settings = { readSetting = function() return features end, saveSetting = function() end,
            flush = function() saved = saved + 1 end },
        updateConfigFromSettings = function() saved = saved + 1 end,
    }
    own = {}
    TestRunner:assertEqual(BookSettings.toggleQuickAnswer(plugin, ds), true)
    TestRunner:assertEqual(features.quick_answer_default, true, "never set: on")
    BookSettings.toggleQuickAnswer(plugin, nil)
    TestRunner:assertEqual(features.quick_answer_default, false, "and off again")
    TestRunner:assertEqual(saved, 4, "written, and handed on, each time")
    own = { [BookSettings.KEY_QUICK_ANSWER] = false }
    TestRunner:assertEqual(BookSettings.toggleQuickAnswer(plugin, ds), true)
    TestRunner:assertEqual(own[BookSettings.KEY_QUICK_ANSWER], true, "a book with its own value: that one, which the button shows")
    TestRunner:assertEqual(features.quick_answer_default, false, "the one for all books is not touched")
    TestRunner:assertEqual(label(false), "Quick Answer: On (book)")
    -- (its group's or its folder's: the button opens its window)
    ds.lookup = function(_, key) return own[key], layer end
    for _idx, one in ipairs({ "group", "folder" }) do
        layer = one
        TestRunner:assertEqual(BookSettings.toggleQuickAnswer(plugin, ds), false)
        TestRunner:assertEqual(own[BookSettings.KEY_QUICK_ANSWER], true)
        TestRunner:assertEqual(label(false), "Quick Answer: On (" .. one .. ")")
    end
end)

TestRunner:suite("Surrounding-context per-book layer (surrounding_context_plan.md §2)")

TestRunner:test("resolveHighlightContext: per-book override > global > the shipped value, the sentence (B876)", function()
    local ds = fakeDocSettings({ [BookSettings.KEY_HIGHLIGHT_CONTEXT] = "paragraph" })
    TestRunner:assertEqual(BookSettings.resolveHighlightContext(ds, { highlight_context_mode = "sentence" }),
        "paragraph", "per-book wins over global")
    ds = fakeDocSettings({ [BookSettings.KEY_HIGHLIGHT_CONTEXT] = "none" })
    TestRunner:assertEqual(BookSettings.resolveHighlightContext(ds, { highlight_context_mode = "sentence" }),
        "none", "per-book none silences a global mode")
    ds = fakeDocSettings({})
    TestRunner:assertEqual(BookSettings.resolveHighlightContext(ds, { highlight_context_mode = "sentence" }),
        "sentence", "no override → global")
    TestRunner:assertEqual(BookSettings.resolveHighlightContext(ds, {}),
        "sentence", "nothing set → the shipped value, the sentence (it was none until B876)")
    TestRunner:assertEqual(BookSettings.resolveHighlightContext(nil, nil),
        "sentence", "nil-safe")
    TestRunner:assertEqual(BookSettings.resolveHighlightContext(ds, { highlight_context_mode = "none" }),
        "none", "None picked for all books is none")
    TestRunner:assertEqual(BookSettings.resolveHighlightContext(ds, { highlight_context_mode = "bogus" }),
        "sentence", "an unknown stored value is the shipped one")
    ds = fakeDocSettings({ [BookSettings.KEY_HIGHLIGHT_CONTEXT] = "bogus" })
    TestRunner:assertEqual(BookSettings.resolveHighlightContext(ds, { highlight_context_mode = "sentence" }),
        "sentence", "unknown stored value falls through to global")
end)

TestRunner:test("resolveDictionaryContext: per-book override > global > sentence", function()
    local ds = fakeDocSettings({ [BookSettings.KEY_DICTIONARY_CONTEXT] = "characters" })
    TestRunner:assertEqual(BookSettings.resolveDictionaryContext(ds, { dictionary_context_mode = "none" }),
        "characters", "per-book wins over global")
    ds = fakeDocSettings({ [BookSettings.KEY_DICTIONARY_CONTEXT] = "none" })
    TestRunner:assertEqual(BookSettings.resolveDictionaryContext(ds, { dictionary_context_mode = "sentence" }),
        "none", "per-book none silences a global mode")
    ds = fakeDocSettings({})
    TestRunner:assertEqual(BookSettings.resolveDictionaryContext(ds, { dictionary_context_mode = "paragraph" }),
        "paragraph", "no override → global")
    TestRunner:assertEqual(BookSettings.resolveDictionaryContext(ds, { dictionary_context_mode = "none" }),
        "none", "explicit global none is honored")
    TestRunner:assertEqual(BookSettings.resolveDictionaryContext(ds, {}),
        "sentence", "nothing set → sentence (defaults sweep D1)")
    TestRunner:assertEqual(BookSettings.resolveDictionaryContext(nil, nil),
        "sentence", "nil-safe")
end)

TestRunner:suite("D3 smart retrieval — {document_context_section} (tools_ux_plan.md §4)")

TestRunner:test("smart_retrieval mode labels the bundle as retrieved passages", function()
    local result = MessageBuilder.build({
        prompt = { prompt = "Q\n\n{document_context_section}\n\n{text_fallback_nudge}" },
        context = "highlight",
        data = { _source_mode = "smart_retrieval", full_document = "PASSAGE-A\n\nPASSAGE-B" },
    })
    TestRunner:assertContains(result, "Passages retrieved from the text", "bundle label present")
    TestRunner:assertContains(result, "PASSAGE-A", "bundle content present")
    TestRunner:assertNotContains(result, "Full document:", "not mislabeled as full text")
    TestRunner:assertNotContains(result, "No document text was provided", "fallback nudge absent")
end)

TestRunner:test("zero-gather smart retrieval resolves empty and fires the fallback nudge", function()
    local result = MessageBuilder.build({
        prompt = { prompt = "Q\n\n{document_context_section}\n\n{text_fallback_nudge}" },
        context = "highlight",
        data = { _source_mode = "smart_retrieval" },
    })
    TestRunner:assertNotContains(result, "Passages retrieved", "no bundle label without a bundle")
    TestRunner:assertContains(result, "No document text was provided", "fallback nudge fires")
end)

TestRunner:suite("Automatic X-Ray tri-state (xray_ecosystem_plan.md §7 P1)")

TestRunner:test("xrayAutoOverride: strings win; legacy true needs the migration grant", function()
    local function ds(v) return { readSetting = function(_, key)
        if key == BookSettings.KEY_XRAY_AUTO then return v end
    end } end
    TestRunner:assertEqual(BookSettings.xrayAutoOverride(ds("on"), {}), "on", "string on")
    TestRunner:assertEqual(BookSettings.xrayAutoOverride(ds("off"), {}), "off", "string off")
    TestRunner:assertEqual(BookSettings.xrayAutoOverride(ds(nil), {}), nil, "unset = follow")
    -- Legacy boolean true: honored ONLY with the migration's master-was-on grant
    TestRunner:assertEqual(BookSettings.xrayAutoOverride(ds(true), { _xray_auto_legacy_optin = true }), "on",
        "legacy opt-in honored when the old master was on")
    TestRunner:assertEqual(BookSettings.xrayAutoOverride(ds(true), {}), nil,
        "legacy opt-in inert without the grant (old master was off)")
    TestRunner:assertEqual(BookSettings.xrayAutoOverride(nil, {}), nil, "no doc_settings = follow")
end)

TestRunner:test("resolveXrayAuto: per-book On bundles the first build; follow-global only continues", function()
    local function ds(v) return { readSetting = function(_, key)
        if key == BookSettings.KEY_XRAY_AUTO then return v end
    end } end
    local auto, create = BookSettings.resolveXrayAuto(ds("on"), {})
    TestRunner:assertEqual(auto, true, "per-book On is standalone (global off)")
    TestRunner:assertEqual(create, true, "per-book On bundles the first build")
    auto, create = BookSettings.resolveXrayAuto(ds("off"), { xray_auto_update = true })
    TestRunner:assertEqual(auto, false, "per-book Off beats global on")
    TestRunner:assertEqual(create, false, "per-book Off kills create too")
    auto, create = BookSettings.resolveXrayAuto(ds(nil), { xray_auto_update = true })
    TestRunner:assertEqual(auto, true, "follow-global inherits the all-books master")
    TestRunner:assertEqual(create, false, "follow-global never starts an X-Ray")
    -- The retired sub-toggle left in an old settings file changes nothing
    auto, create = BookSettings.resolveXrayAuto(ds(nil), { xray_auto_update = true, xray_auto_create = true })
    TestRunner:assertEqual(create, false, "stale xray_auto_create is inert (retired 2026-09-04)")
    auto = BookSettings.resolveXrayAuto(ds(nil), {})
    TestRunner:assertEqual(auto, false, "everything unset = off (schema default)")
end)

TestRunner:suite("Per-book Background (book_background_plan.md)")

local function bgDs(v)
    return { readSetting = function(_, key)
        if key == BookSettings.KEY_BACKGROUND then return v end
    end }
end

TestRunner:test("getBackground: unset / blank / non-string → nil", function()
    TestRunner:assertNil(BookSettings.getBackground(nil), "no doc_settings")
    TestRunner:assertNil(BookSettings.getBackground(bgDs(nil)), "unset")
    TestRunner:assertNil(BookSettings.getBackground(bgDs("")), "empty string")
    TestRunner:assertNil(BookSettings.getBackground(bgDs("   \n  ")), "whitespace only")
    TestRunner:assertNil(BookSettings.getBackground(bgDs(true)), "non-string value")
end)

TestRunner:test("getBackground: trims surrounding whitespace", function()
    TestRunner:assertEqual(BookSettings.getBackground(bgDs("  reading this critically \n")),
        "reading this critically", "trimmed")
end)

TestRunner:test("getBackground: caps over-long text in characters, not bytes (B441)", function()
    local MAX = BookSettings.BACKGROUND_MAX_CHARS
    local SR = require("koassistant.request.scope_resolver")
    local out = BookSettings.getBackground(bgDs(string.rep("a", MAX + 500)))
    TestRunner:assertEqual(#out, MAX, "capped to the max")
    -- a non-Latin note keeps MAX characters (it used to be cut by bytes, about half as early)
    local out2 = BookSettings.getBackground(bgDs(string.rep("é", MAX + 100)))  -- 2 bytes each
    TestRunner:assertEqual(SR.utf8Len(out2), MAX, "characters, not bytes")
    TestRunner:assertEqual(#out2, MAX * 2, "no half codepoint at the tail")
    TestRunner:assertEqual(BookSettings.getBackground(bgDs(string.rep("é", MAX))), string.rep("é", MAX),
        "at the limit, untouched")
end)

TestRunner:test("backgroundRowLabel: 'not set' when empty, preview when set", function()
    TestRunner:assertEqual(BookSettings.backgroundRowLabel(bgDs(nil)), "not set", "unset label")
    TestRunner:assertEqual(BookSettings.backgroundRowLabel(bgDs("short note")), "short note", "short preview")
    local label = BookSettings.backgroundRowLabel(bgDs(string.rep("x", 100)))
    TestRunner:assertEqual(#label < 40, true, "long value is previewed, not dumped")
    TestRunner:assertEqual(BookSettings.backgroundRowLabel(bgDs("two\nlines here")), "two lines here",
        "newlines collapsed for the row")
end)

TestRunner:test("the Background editor says how much of the note is sent (B457)", function()
    local shown
    local saved_input = package.loaded["ui/widget/inputdialog"]
    local screen = package.loaded["device"].screen
    local saved_scale = screen.scaleBySize
    package.loaded["ui/widget/inputdialog"] = {
        new = function(_self, o) shown = o; o.onShowKeyboard = function() end; return o end,
    }
    screen.scaleBySize = function(_self, n) return n end
    local ds = { readSetting = function() return nil end, saveSetting = function() end, flush = function() end }
    local ok, err = pcall(function()
        for _idx, scope in ipairs({ "book", "group" }) do
            shown = nil
            BookSettings.showBackgroundEditor({ doc_settings = ds, scope = scope == "group" and "group" or nil })
            TestRunner:assertEqual(type(shown and shown.description), "string", scope .. ": the editor opened")
            TestRunner:assertEqual(shown.description:find("Only the first " .. BookSettings.BACKGROUND_MAX_CHARS
                .. " characters are sent.", 1, true) ~= nil, true, scope .. ": the cap is in the description")
        end
    end)
    package.loaded["ui/widget/inputdialog"] = saved_input
    screen.scaleBySize = saved_scale
    if not ok then error(err, 0) end
end)

--==========================================================================
TestRunner:suite("Per-book privacy overrides (effectivePrivacyOverrides)")

local function privDs(store)
    return { readSetting = function(_self, key) return store[key] end }
end

TestRunner:test("no overrides: everything nil (follow global)", function()
    local out = BookSettings.effectivePrivacyOverrides(privDs({}))
    TestRunner:assertNil(out.highlights, "highlights")
    TestRunner:assertNil(out.annotations, "annotations")
    TestRunner:assertNil(out.notebook, "notebook")
    TestRunner:assertNil(out.book_text, "book_text")
    TestRunner:assertNil(out.nearby_text, "nearby_text")
    local none = BookSettings.effectivePrivacyOverrides(nil)
    TestRunner:assertNil(none.highlights, "nil doc_settings tolerated")
end)

TestRunner:test("the text around what you tap has its own per-book value, independent of book text", function()
    local out = BookSettings.effectivePrivacyOverrides(privDs({
        [BookSettings.KEY_NEARBY_TEXT] = false,
        [BookSettings.KEY_TEXT_EXTRACTION] = true,
    }))
    TestRunner:assertEqual(out.nearby_text, false, "nearby never")
    TestRunner:assertEqual(out.book_text, true, "text allow")
    TestRunner:assertEqual(BookSettings.PRIVACY_KEY_OF_KIND.nearby_text, BookSettings.KEY_NEARBY_TEXT, "the kind's key")
    local n = 0
    for _kind in pairs(BookSettings.PRIVACY_KEY_OF_KIND) do n = n + 1 end
    TestRunner:assertEqual(n, 5, "five kinds a book can hold")
end)

TestRunner:test("allow annotations implies allow highlights", function()
    local out = BookSettings.effectivePrivacyOverrides(privDs({
        [BookSettings.KEY_ANNOTATIONS_SHARING] = true,
    }))
    TestRunner:assertEqual(out.annotations, true, "annotations allowed")
    TestRunner:assertEqual(out.highlights, true, "highlights implied")
end)

TestRunner:test("deny highlights implies deny annotations (deny wins over stored allow)", function()
    local out = BookSettings.effectivePrivacyOverrides(privDs({
        [BookSettings.KEY_HIGHLIGHTS_SHARING] = false,
        [BookSettings.KEY_ANNOTATIONS_SHARING] = true,
    }))
    TestRunner:assertEqual(out.highlights, false, "highlights denied")
    TestRunner:assertEqual(out.annotations, false, "annotations denied by implication")
end)

TestRunner:test("corrupt non-boolean sidecar values read as follow-global (fail-closed)", function()
    local out = BookSettings.effectivePrivacyOverrides(privDs({
        [BookSettings.KEY_TEXT_EXTRACTION] = "off",
        [BookSettings.KEY_NOTEBOOK_SHARING] = 1,
    }))
    TestRunner:assertNil(out.book_text, "string value must not grant or deny")
    TestRunner:assertNil(out.notebook, "number value must not grant or deny")
end)

TestRunner:test("notebook and book_text pass through in both directions", function()
    local allow = BookSettings.effectivePrivacyOverrides(privDs({
        [BookSettings.KEY_NOTEBOOK_SHARING] = true,
        [BookSettings.KEY_TEXT_EXTRACTION] = true,
    }))
    TestRunner:assertEqual(allow.notebook, true, "notebook allow")
    TestRunner:assertEqual(allow.book_text, true, "book_text allow")
    local deny = BookSettings.effectivePrivacyOverrides(privDs({
        [BookSettings.KEY_NOTEBOOK_SHARING] = false,
        [BookSettings.KEY_TEXT_EXTRACTION] = false,
    }))
    TestRunner:assertEqual(deny.notebook, false, "notebook deny")
    TestRunner:assertEqual(deny.book_text, false, "book_text deny")
end)

TestRunner:test("privacy keys are in SIDECAR_KEYS (reset/count/registry coverage)", function()
    local want = {
        [BookSettings.KEY_HIGHLIGHTS_SHARING] = true,
        [BookSettings.KEY_ANNOTATIONS_SHARING] = true,
        [BookSettings.KEY_NOTEBOOK_SHARING] = true,
        [BookSettings.KEY_TEXT_EXTRACTION] = true,
        [BookSettings.KEY_NEARBY_TEXT] = true,
    }
    for _i, key in ipairs(BookSettings.SIDECAR_KEYS) do
        want[key] = nil
    end
    TestRunner:assertNil(next(want), "all five privacy keys registered")
end)

TestRunner:suite("X-Ray spoiler posture (xray_ecosystem_plan.md 50(f)+(g))")

TestRunner:test("resolveXrayPosture: default (nothing set) is TRACK (the §4.3 flip)", function()
    local posture, reason = BookSettings.resolveXrayPosture(nil, nil)
    TestRunner:assertEqual(posture, "track", "no settings anywhere -> track")
    TestRunner:assertEqual(reason, "global", "reason is the global layer")
    posture = BookSettings.resolveXrayPosture(fakeDocSettings({}), {})
    TestRunner:assertEqual(posture, "track", "empty book + empty features -> track")
    -- The opt-out: explicit global false restores newest-first installs
    posture = BookSettings.resolveXrayPosture(fakeDocSettings({}), { spoiler_free_chat = false })
    TestRunner:assertEqual(posture, "full", "explicit global off -> full")
end)

TestRunner:test("resolveXrayPosture: global spoiler_free_chat -> track", function()
    local posture, reason = BookSettings.resolveXrayPosture(
        fakeDocSettings({}), { spoiler_free_chat = true })
    TestRunner:assertEqual(posture, "track", "global spoiler protection -> track")
    TestRunner:assertEqual(reason, "global", "global layer")
end)

TestRunner:test("xrayPromotionHold: the reader's pick, or an older version they installed by hand (B1078)", function()
    TestRunner:assertEqual(BookSettings.xrayPromotionHold(nil), false, "no ds -> no hold")
    TestRunner:assertEqual(BookSettings.xrayPromotionHold(fakeDocSettings({})), false, "unset -> no hold")
    TestRunner:assertEqual(BookSettings.xrayPromotionHold(
        fakeDocSettings({ koassistant_book_xray_promotion = "position" })), true, "position -> hold")
    TestRunner:assertEqual(BookSettings.xrayPromotionHold(
        fakeDocSettings({ koassistant_book_xray_promotion = true })), false, "other values -> no hold")
    local function both(value)
        local hold, by_install = BookSettings.xrayPromotionHold(fakeDocSettings({ koassistant_book_xray_promotion = value }))
        return tostring(hold) .. " " .. tostring(by_install)
    end
    TestRunner:assertEqual(both("position"), "true false", "their own pick")
    TestRunner:assertEqual(both("installed"), "true true", "an install, which ends by itself")
    TestRunner:assertEqual(both(nil), "false false")
end)

-- this file's runner has no assertTrue
local function truthy(value, msg)
    TestRunner:assertEqual(value and true or false, true, msg)
end

TestRunner:test("xraySmallModelNote: the form names a fast model only where the ask is big (B747)", function()
    local note = BookSettings.xraySmallModelNote
    -- a model that is not one of its provider's small ones: nothing, whatever the pick
    TestRunner:assertEqual(note(false, "checkpoints", "deep", "m"), nil, "no small model, in checkpoints at Deep")
    -- a small model in one request at Standard or Light depth: nothing (it kept the cast apart there)
    TestRunner:assertEqual(note(true, nil, nil, "m"), nil, "one request, Standard")
    TestRunner:assertEqual(note(true, "one_bg", "light", "m"), nil, "one background request, Light")
    -- checkpoints, either row, at any depth
    for _i, delivery in ipairs({ "checkpoints", "follow" }) do
        local text, case = note(true, delivery, nil, "small-model")
        TestRunner:assertEqual(case, "checkpoints", delivery)
        truthy(text:find("small-model", 1, true) ~= nil, "it names the model")
        truthy(text:find("share a name", 1, true) ~= nil, "and says what was measured")
    end
    -- one request at Deep depth
    local text, case = note(true, nil, "deep", "small-model")
    TestRunner:assertEqual(case, "deep")
    truthy(text:find("Deep depth", 1, true) ~= nil)
    -- checkpoints outrank the depth: one sentence, never two
    local _t, both = note(true, "checkpoints", "deep", "m")
    TestRunner:assertEqual(both, "checkpoints")
    -- no em dash in a sentence a reader sees
    for _i, s in ipairs({ text, (note(true, "follow", nil, "m")) }) do
        truthy(not s:find("\226\128\148", 1, true), "no em dash")
    end
end)

-- The warning is one line of the form's grey text at an e-reader's width
local WARN_LINE_MAX = 60

TestRunner:test("xraySmallModelWarning: the form's own call, the model the X-Ray action runs on", function()
    local saved = package.loaded["koassistant.request.run_options"]
    local base = { provider = "anthropic", model = nil }
    package.loaded["koassistant.request.run_options"] = { stateFor = function() return { base = base } end }
    local ModelLists = require("koassistant.request.model_lists")
    local fast = ModelLists.getModelForTier("anthropic", "fast")
    local standard = ModelLists.getModelForTier("anthropic", "standard")
    local plugin = {
        getCurrentProvider = function() return "anthropic" end,
        getCurrentModel = function() return fast end,
        settings = { readSetting = function() return {} end },
    }
    local warning = BookSettings.xraySmallModelWarning
    base.model = fast
    local w = warning(plugin, {}, "checkpoints", nil)
    truthy(w and w.case == "checkpoints" and w.text:find(fast, 1, true) ~= nil,
        "the provider's fast model in checkpoints: a warning that names the model")
    truthy(w and #w.line <= WARN_LINE_MAX and w.line:find("^\226\154\160 Fast model and checkpoints") ~= nil,
        "its grey line is short and starts with the warning sign, the sentence is a tap away: " .. tostring(w and w.line))
    truthy(w and w.title == nil, "no button title: a warning is a line of the form, not a button among the dials")
    TestRunner:assertEqual(warning(plugin, {}, nil, nil), nil, "in one request at the standing depth: nothing")
    -- a plain update continues its X-Ray's own depth, whatever the standing pick
    w = warning(plugin, {}, nil, { xray_depth = "deep" })
    truthy(w and w.case == "deep" and w.line:find("Deep depth", 1, true) ~= nil and #w.line <= WARN_LINE_MAX,
        "an update of a Deep X-Ray in one request")
    plugin.settings.readSetting = function() return { xray_default_depth = "deep" } end
    TestRunner:assertEqual(warning(plugin, {}, nil, { xray_depth = "light" }), nil,
        "an update of a Light X-Ray, though new ones would be Deep")
    truthy(warning(plugin, {}, nil, nil) ~= nil, "a new X-Ray at the standing Deep")
    base.model = standard
    TestRunner:assertEqual(warning(plugin, {}, "checkpoints", nil), nil, "the standard model: nothing")
    -- a provider without curated tiers (a router, a custom one) is never called fast
    base.provider, base.model = "openrouter", "anything/small"
    TestRunner:assertEqual(warning(plugin, {}, "checkpoints", nil), nil, "no tier, no warning")
    -- a plugin the form's tests build without the model helpers: nothing, no error
    TestRunner:assertEqual(warning({}, {}, "checkpoints", nil), nil)
    package.loaded["koassistant.request.run_options"] = saved
    -- and the form asks for it where its rows are built
    local fh = assert(io.open("main.lua", "r"))
    local src = fh:read("*a")
    fh:close()
    truthy(src:find('xraySmallModelWarning(self_ref, action, cr.delivery,\n      (mode == "extend" and not pick_rebuild and not force_rebuild) and base_entry or nil)', 1, true) ~= nil,
        "the creation form builds its warning from it")
    truthy(src:find("tapLine(model_warning.line, function()", 1, true) ~= nil,
        "as a grey line of the form that takes a tap")
    -- every such line is built one way, by the one helper (the picture popup's
    -- kept-look line too): grey text with a tap of its own
    truthy(src:find('table.insert(vgroup, require("koassistant.ui.tap_line").new{', 1, true) ~= nil,
        "the form's lines come from the shared helper")
    local lh = assert(io.open("koassistant/ui/tap_line.lua", "r"))
    local line_src = lh:read("*a")
    lh:close()
    truthy(line_src:find("fgcolor = Blitbuffer.COLOR_DARK_GRAY,\n        },\n    }\n    line.ges_events = { TapLine = {", 1, true) ~= nil,
        "the line is grey text with a tap of its own")
    truthy(not src:find("about_row", 1, true) and not src:find('"\226\154\160 " ..', 1, true),
        "and no button of the dials carries help or a warning")
end)

-- The form's text budget. The maintainer, 2026-11-20: "too much information,
-- causing you to have to scroll. explanatory text is too long, must be more
-- concise"; and 2026-11-21, of the cut that left one sentence and put the
-- rest behind an info icon: "did we move too much info to the info box? ...
-- we can leave the explanation text under each item when selected like
-- before (it wasnt taking too much space)". So: under the Build rows, what
-- the picked way gives in two or three sentences; the protection case and a
-- fast model's warning each on one line of their own; no info icon until its
-- shape is decided for every window (B763). The real-app run measures the
-- form on an e-reader's screen; these numbers keep a new sentence honest.
local HINT_PICK_MAX = 170        -- what one way to build gives: three lines of the form at an e-reader's width
local HINT_WORST_MAX = 330       -- with every fact at once: a section's name, a rebuild
local PROTECTION_LINE_MAX = 130  -- two lines

TestRunner:test("xrayFormHint: every pick says what it gives, in at most three lines", function()
    local hint = BookSettings.xrayFormHint
    for _i, delivery in ipairs({ "follow", "checkpoints", "one_bg", "now" }) do
        for _j, coverage in ipairs({ "whole", "position", "target" }) do
            for _k, extend in ipairs({ false, true }) do
                local text = hint({ delivery = delivery ~= "now" and delivery or nil, coverage = coverage, extend = extend })
                local where = delivery .. "/" .. coverage .. (extend and "/extend" or "")
                truthy(type(text) == "string" and #text > 20, where .. ": a sentence")
                truthy(#text <= HINT_PICK_MAX, where .. ": " .. #text .. " characters, at most " .. HINT_PICK_MAX .. ": " .. text)
                truthy(not text:find("\226\128\148", 1, true), "no em dash: " .. text)
                local _t, sentences = text:gsub("[%.!?]%s", "")
                truthy(sentences + 1 <= 3, where .. ": at most three sentences (" .. (sentences + 1) .. ")")
                truthy(not text:find("Spoiler protection", 1, true), where .. ": the protection case is a line of its own")
            end
        end
    end
    local idle = hint({ delivery = "follow", coverage = "whole", idle = true })
    truthy(#idle <= HINT_PICK_MAX and idle:find("caught up", 1, true) ~= nil, "automatic building on and caught up says so")
    -- the picks that differ in what they do differ in what they say
    truthy(hint({ coverage = "whole" }) ~= hint({ coverage = "position" }), "the whole book and up to the position")
    truthy(hint({ coverage = "whole" }) ~= hint({ coverage = "whole", extend = true }), "a new X-Ray and an update")
    truthy(hint({ delivery = "checkpoints", coverage = "whole" }) ~= hint({ delivery = "follow", coverage = "whole" }),
        "checkpoints now and as I read")
    -- what a reader picks by, said under the row itself
    local whole = hint({ coverage = "whole" })
    truthy(whole:find("cheapest", 1, true) ~= nil and whole:find("ending", 1, true) ~= nil,
        "the whole book in one request: the cheapest, and it holds the ending")
    truthy(hint({ coverage = "position" }):find("update it later", 1, true) ~= nil, "up to the position: it can be updated later")
    truthy(hint({ coverage = "position" }):find("automatically", 1, true) ~= nil, "in both ways")
    local now = hint({ delivery = "checkpoints", coverage = "whole" })
    truthy(now:find("more requests", 1, true) ~= nil and now:find("minor names", 1, true) ~= nil
        and now:find("each a version up to its own position", 1, true) ~= nil, "checkpoints now: what they are, what they find, what they cost")
    truthy(hint({ delivery = "follow", coverage = "whole" }):find("ahead of you", 1, true) ~= nil, "as I read: the next one is ready ahead")
    truthy(hint({ delivery = "one_bg", coverage = "whole" }):find("stay open", 1, true) ~= nil, "a background request names its condition")
    truthy(hint({ delivery = "checkpoints", coverage = "whole", extend = true }):find("where your X%-Ray ends") ~= nil,
        "an update in checkpoints continues")
end)

TestRunner:test("xrayFormHint: a pick that replaces the X-Ray says that one is safe meanwhile; every fact at once still fits", function()
    local hint = BookSettings.xrayFormHint
    local plain = hint({ coverage = "whole" })
    local rebuild = hint({ coverage = "whole", rebuild = true })
    truthy(rebuild:sub(1, #plain) == plain, "what the pick gives comes first")
    TestRunner:assertEqual(rebuild:sub(#plain + 1), " The X-Ray you have stays until the new one is there.",
        "then one sentence that is true whether versions are archived or not")
    truthy(not rebuild:find("earlier version", 1, true) and not rebuild:find("All versions", 1, true),
        "it promises no earlier version: the rebuild's own confirm says what happens to the X-Ray from before, by the setting for them")
    truthy(not plain:find("stays until", 1, true), "a first build says nothing of an X-Ray that is not there")
    -- a rebuild's hint stays within the pick's four lines plus that one
    for _i, delivery in ipairs({ "follow", "checkpoints", "one_bg", "now" }) do
        local text = hint({ delivery = delivery ~= "now" and delivery or nil, coverage = "whole", rebuild = true })
        truthy(#text <= HINT_PICK_MAX + 55, delivery .. ", a rebuild: " .. #text .. " characters")
    end
    -- every fact at once: a section's name, a rebuild
    local worst = hint({ delivery = "follow", coverage = "target", target_label = string.rep("A long chapter title ", 3),
        rebuild = true })
    truthy(#worst <= HINT_WORST_MAX, "the worst case: " .. #worst .. " characters, at most " .. HINT_WORST_MAX)
    -- an update to the position with a checkpoint already built ahead is a paid request: said, with the number
    local ahead = hint({ coverage = "position", extend = true, built_ahead_pct = 60 })
    truthy(ahead:find("new AI request", 1, true) ~= nil and ahead:find("60%", 1, true) ~= nil, "the new request is named")
    truthy(#ahead <= HINT_PICK_MAX, "and it fits: " .. #ahead)
    -- the two confirms of a rebuild say what happens to the X-Ray from before, and neither promises to keep it when none are kept
    local fh = assert(io.open("main.lua", "r"))
    local src = fh:read("*a")
    fh:close()
    local _s, promised = src:gsub('_%("[^"\n]*first checkpoint of the new one is there%. It is then kept as an earlier version%."%)', "")
    local _s2, honest = src:gsub("first checkpoint of the new one is there%. It is then gone, because no earlier versions are kept%.", "")
    TestRunner:assertEqual(promised, 1, "the checkpoint rebuild's confirm promises an earlier version in one sentence")
    TestRunner:assertEqual(honest, 1, "and has the other sentence for when none are kept")
    truthy(src:find("state_line = ActionCache.checkpointLimitFromFeatures(features) ~= 0\n        and _(\"Rebuilds your X-Ray from the beginning.", 1, true) ~= nil,
        "chosen by the setting for earlier versions")
    truthy(src:find("stays until the new one is there. It is then gone, because no earlier versions are kept.", 1, true) ~= nil,
        "as the one-request rebuild's confirm does")
end)

TestRunner:test("xrayProtectionLine: the protection case is one line of its own, a tap from the setting", function()
    local seen = {}
    for _i, case in ipairs({
        { fakeDocSettings({}), {}, "follows" },
        { fakeDocSettings({}), { spoiler_free_chat = false }, "newest" },
        { fakeDocSettings({ koassistant_book_xray_promotion = "position" }), { spoiler_free_chat = false }, "held" },
    }) do
        local line, which = BookSettings.xrayProtectionLine(case[1], case[2])
        local note = (BookSettings.xrayCheckpointNote(case[1], case[2]))
        TestRunner:assertEqual(which, case[3], "the case the installs follow")
        truthy(line:sub(1, #note) == note, "it opens with what protection does with the checkpoints: " .. line)
        truthy(line:sub(-15) == " Tap to change.", "and says a tap changes it")
        truthy(#line <= PROTECTION_LINE_MAX, case[3] .. ": " .. #line .. " characters, at most " .. PROTECTION_LINE_MAX)
        truthy(not seen[line], "each case in its own words")
        seen[line] = true
    end
    -- the form: under a checkpoint row alone, built as the warning line is, opening the book's own picker
    local fh = assert(io.open("main.lua", "r"))
    local src = fh:read("*a")
    fh:close()
    truthy(src:find('if cr.delivery == "follow" or cr.delivery == "checkpoints" then\n      tapLine((BookSettings.xrayProtectionLine(', 1, true) ~= nil,
        "the form shows it under the two checkpoint rows, as a line that takes a tap")
    truthy(src:find('BookSettings.showSpoilerFree({\n          ui = self_ref.ui, plugin = self_ref, target_override = "book",\n          on_close = function() buildAndShow() end,', 1, true) ~= nil,
        "the tap opens the book's Spoiler Protection picker, and the form comes back with the new case")
    truthy(src:find("BookSettings.xrayFormHint({", 1, true) ~= nil, "the form's hint is xrayFormHint's")
    truthy(not src:find("checkpoint_note", 1, true), "and no longer carries the protection sentence")
    -- the info icon is suspended (B763): no icon in the form's title bar, no text behind it
    truthy(not src:find("xrayFormAbout", 1, true) and BookSettings.xrayFormAbout == nil, "the info text is gone")
    local form = src:match("function AskGPT:_showXrayCreationChooser.-\nfunction AskGPT:") or ""
    truthy(#form > 1000, "the form's source was found")
    truthy(not form:find('left_icon = "info"', 1, true), "and the form's title bar has no info icon")
    truthy(not src:find("bounded background steps", 1, true), "the old long sentences stay out of the form's source")
    -- a rebuild's form: still no grey line above its rows
    truthy(not src:find("Building here replaces it", 1, true), "the rebuild's state lines stay out")
    truthy(src:find('if mode == "extend" and not force_rebuild then', 1, true) ~= nil, "the state line is an update's alone")
end)

TestRunner:test("xrayCheckpointNote: the creation form's sentence follows the installs' own rule (B717)", function()
    -- the same two reads the engine's installs make: the posture, then the hold
    local text, case = BookSettings.xrayCheckpointNote(fakeDocSettings({}), {})
    TestRunner:assertEqual(case, "follows", "protection on by default: the X-Ray follows the position")
    TestRunner:assertEqual(text:find("when you reach it", 1, true) ~= nil, true, "and the sentence says so")
    text, case = BookSettings.xrayCheckpointNote(fakeDocSettings({}), { spoiler_free_chat = false })
    TestRunner:assertEqual(case, "newest", "protection off: the newest checkpoint is shown")
    TestRunner:assertEqual(text:find("ahead of you", 1, true) ~= nil, true, "the sentence names the consequence")
    local _text, book_case = BookSettings.xrayCheckpointNote(
        fakeDocSettings({ koassistant_book_spoiler_free = false }), { spoiler_free_chat = true })
    TestRunner:assertEqual(book_case, "newest", "the book's own Off counts, over the global On")
    _text, book_case = BookSettings.xrayCheckpointNote(
        fakeDocSettings({ koassistant_book_research_mode = true }), { spoiler_free_chat = true })
    TestRunner:assertEqual(book_case, "newest", "research stands protection down for the installs too")
    text, case = BookSettings.xrayCheckpointNote(
        fakeDocSettings({ koassistant_book_xray_promotion = "position" }), { spoiler_free_chat = false })
    TestRunner:assertEqual(case, "held", "protection off with X-Ray updates on Follow my position")
    TestRunner:assertEqual(text:find("follow your position", 1, true) ~= nil, true, "which the sentence names")
    -- an older version installed by hand holds the X-Ray back only until the build this form starts
    local _held, by_install = BookSettings.xrayCheckpointNote(
        fakeDocSettings({ koassistant_book_xray_promotion = "installed" }), { spoiler_free_chat = false })
    TestRunner:assertEqual(by_install, "newest", "what the form builds is shown as soon as it is built")
    -- the hold means nothing while protection is on (the posture already follows)
    _text, book_case = BookSettings.xrayCheckpointNote(
        fakeDocSettings({ koassistant_book_xray_promotion = "position" }), { spoiler_free_chat = true })
    TestRunner:assertEqual(book_case, "follows", "with protection on the hold changes nothing")
    -- every case is one sentence of its own, none of them an em dash
    for _idx, s in ipairs({ text, (BookSettings.xrayCheckpointNote(fakeDocSettings({}), {})),
            (BookSettings.xrayCheckpointNote(fakeDocSettings({}), { spoiler_free_chat = false })) }) do
        TestRunner:assertEqual(s:find("\226\128\148", 1, true) == nil, true, "no em dash")
    end
end)

TestRunner:test("resolveXrayPosture: per-book spoiler override wins both ways", function()
    local ds_on = fakeDocSettings({ koassistant_book_spoiler_free = true })
    local ds_off = fakeDocSettings({ koassistant_book_spoiler_free = false })
    local posture, reason = BookSettings.resolveXrayPosture(ds_on, { spoiler_free_chat = false })
    TestRunner:assertEqual(posture, "track", "book true -> track over explicit global-off")
    TestRunner:assertEqual(reason, "book", "book layer")
    posture = BookSettings.resolveXrayPosture(ds_off, { spoiler_free_chat = true })
    TestRunner:assertEqual(posture, "full", "book false -> full over global-on")
end)

TestRunner:test("resolveXrayPosture: a text with nothing to spoil has no spoiler gating (Research Mode set before, too)", function()
    local posture, reason, work_type = BookSettings.resolveXrayPosture(
        fakeDocSettings({ koassistant_book_type = "manual" }), { spoiler_free_chat = true })
    TestRunner:assertEqual(posture, "full", "a manual")
    TestRunner:assertEqual(reason, "type", "the Type named for labels")
    TestRunner:assertEqual(work_type, "manual", "and which")
    posture, reason, work_type = BookSettings.resolveXrayPosture(
        fakeDocSettings({ koassistant_book_research_mode = true }), { spoiler_free_chat = true })
    TestRunner:assertEqual(posture, "full", "book research beats global spoiler protection")
    TestRunner:assertEqual(reason, "type"); TestRunner:assertEqual(work_type, "paper", "it reads as Paper")
    posture = BookSettings.resolveXrayPosture(
        fakeDocSettings({}), { research_mode = true, spoiler_free_chat = true })
    TestRunner:assertEqual(posture, "full", "global research beats global spoiler protection")
    posture = BookSettings.resolveXrayPosture(
        fakeDocSettings({ koassistant_book_research_mode = false }),
        { research_mode = true, spoiler_free_chat = true })
    TestRunner:assertEqual(posture, "track", "book research OFF re-enables the global spoiler layer")
end)

TestRunner:test("resolveXrayPosture: a paper beats even an explicit per-book spoiler (50(g) rule)", function()
    local ds = fakeDocSettings({
        koassistant_book_spoiler_free = true,
        koassistant_book_research_mode = true,
    })
    local posture, reason = BookSettings.resolveXrayPosture(ds, {})
    TestRunner:assertEqual(posture, "full", "active research disables spoiler gating outright")
    TestRunner:assertEqual(reason, "type", "the Type's layer")
    -- The escape hatch: book research OFF re-enables the spoiler layers
    posture = BookSettings.resolveXrayPosture(fakeDocSettings({
        koassistant_book_spoiler_free = true,
        koassistant_book_research_mode = false,
    }), { research_mode = true })
    TestRunner:assertEqual(posture, "track", "book research=false falls through to the spoiler layers")
end)

TestRunner:suite("resolveSpoilerPosture (spoiler_posture_plan.md §2 — one resolver, two layers)")

TestRunner:test("request layer: session chip beats everything, both ways", function()
    local p = BookSettings.resolveSpoilerPosture(
        fakeDocSettings({ koassistant_book_spoiler_free = true }),
        { spoiler_free_chat = true }, { session = false })
    TestRunner:assertEqual(p.protected, false, "chip off un-protects over book+global on")
    TestRunner:assertEqual(p.reason, "session")
    TestRunner:assertEqual(p.layer, "request", "request is the default layer")
    p = BookSettings.resolveSpoilerPosture(
        fakeDocSettings({ koassistant_book_research_mode = true }), {}, { session = true })
    TestRunner:assertEqual(p.protected, true,
        "chip on protects even over research — an explicit per-chat ask")
    TestRunner:assertEqual(p.reason, "session")
end)

TestRunner:test("mechanical layer ignores the session chip by design", function()
    -- A per-chat toggle must never silently reinstall a different X-Ray version.
    local p = BookSettings.resolveSpoilerPosture(
        fakeDocSettings({}), { spoiler_free_chat = true },
        { layer = "mechanical", session = false })
    TestRunner:assertEqual(p.protected, true, "global protection holds; chip not consulted")
    TestRunner:assertEqual(p.reason, "global")
    TestRunner:assertEqual(p.layer, "mechanical")
end)

TestRunner:test("the Type > book > global; book research OFF is the escape hatch", function()
    local p = BookSettings.resolveSpoilerPosture(fakeDocSettings({
        koassistant_book_spoiler_free = true,
        koassistant_book_research_mode = true,
    }), {})
    TestRunner:assertEqual(p.protected, false, "research disables outright, even over book spoiler on")
    TestRunner:assertEqual(p.reason, "type"); TestRunner:assertEqual(p.type, "paper")
    p = BookSettings.resolveSpoilerPosture(
        fakeDocSettings({ koassistant_book_spoiler_free = false }), { spoiler_free_chat = true })
    TestRunner:assertEqual(p.protected, false, "book off beats global on")
    TestRunner:assertEqual(p.reason, "book")
    p = BookSettings.resolveSpoilerPosture(
        fakeDocSettings({ koassistant_book_research_mode = false }),
        { research_mode = true, spoiler_free_chat = true })
    TestRunner:assertEqual(p.protected, true, "book research OFF re-enables the global spoiler layer")
    TestRunner:assertEqual(p.reason, "global")
end)

TestRunner:test("finished book stands protection down (2026-08-11)", function()
    local p = BookSettings.resolveSpoilerPosture(
        fakeDocSettings({ summary = { status = "complete" } }), { spoiler_free_chat = true })
    TestRunner:assertEqual(p.protected, false, "finished disables it, even over global on")
    TestRunner:assertEqual(p.reason, "finished")
    p = BookSettings.resolveSpoilerPosture(fakeDocSettings({
        summary = { status = "complete" },
        koassistant_book_spoiler_free = false,
    }), { spoiler_free_chat = true })
    TestRunner:assertEqual(p.protected, false)
    TestRunner:assertEqual(p.reason, "finished", "Off for the book itself changes nothing about it")
    -- On, set for the book itself, stands over it (B1176), in both layers
    local again = fakeDocSettings({ summary = { status = "complete" }, koassistant_book_spoiler_free = true })
    p = BookSettings.resolveSpoilerPosture(again, { spoiler_free_chat = false })
    TestRunner:assertEqual(p.protected, true, "somebody who reads it again wants it protected")
    TestRunner:assertEqual(p.reason, "book")
    TestRunner:assertEqual((BookSettings.resolveXrayPosture(again, {})), "track", "the X-Ray follows the reader's place")
    TestRunner:assertEqual(BookSettings.resolveSpoilerPosture(again, {}, { session = false }).protected, false,
        "a chat's own chip still wins")
    -- The session chip is an explicit per-chat ask — honored even when finished
    p = BookSettings.resolveSpoilerPosture(
        fakeDocSettings({ summary = { status = "complete" } }), {}, { session = true })
    TestRunner:assertEqual(p.protected, true, "chip on protects over finished")
    TestRunner:assertEqual(p.reason, "session")
    -- The Type sits above finished in the chain (both stand down; label order)
    p = BookSettings.resolveSpoilerPosture(fakeDocSettings({
        summary = { status = "complete" },
        koassistant_book_research_mode = true,
    }), {})
    TestRunner:assertEqual(p.reason, "type")
    -- Un-finishing restores whatever was stored
    p = BookSettings.resolveSpoilerPosture(
        fakeDocSettings({ summary = { status = "reading" } }), {})
    TestRunner:assertEqual(p.protected, true, "a reading status changes nothing")
    TestRunner:assertEqual(p.reason, "default")
    -- Mechanical layer: finished flips the X-Ray posture to full
    local posture, reason = BookSettings.resolveXrayPosture(
        fakeDocSettings({ summary = { status = "complete" } }), {})
    TestRunner:assertEqual(posture, "full")
    TestRunner:assertEqual(reason, "finished")
end)

TestRunner:test("explicit global vs nothing-set stay distinct (the §4.3 flip seam)", function()
    local p = BookSettings.resolveSpoilerPosture(fakeDocSettings({}), { spoiler_free_chat = false })
    TestRunner:assertEqual(p.protected, false)
    TestRunner:assertEqual(p.reason, "global", "explicit false is a global decision — the opt-out")
    p = BookSettings.resolveSpoilerPosture(fakeDocSettings({}), {})
    TestRunner:assertEqual(p.protected, true, "schema default: protection ON (flipped 2026-08-11)")
    TestRunner:assertEqual(p.reason, "default", "nothing set anywhere = the flipped branch")
    p = BookSettings.resolveSpoilerPosture(nil, nil)
    TestRunner:assertEqual(p.protected, true, "no ds, no features: fail protected")
    TestRunner:assertEqual(p.reason, "default")
end)

TestRunner:suite("clearXrayLineageState (B272, 2026-09-04: deleted = quiet, the override is pinned off unconditionally)")

TestRunner:test("every delete pins the per-book automation off and clears the lineage stamps", function()
    local function mutableDs(map)
        local ds = { _data = map, flushed = 0 }
        function ds:readSetting(k) return self._data[k] end
        function ds:saveSetting(k, v) self._data[k] = v end
        function ds:delSetting(k) self._data[k] = nil end
        function ds:flush() self.flushed = self.flushed + 1 end
        return ds
    end
    local A = BookSettings.KEY_XRAY_AUTO
    -- per-book on under a global off: pinned off
    local ds = mutableDs({ [A] = "on", [BookSettings.KEY_XRAY_PROMOTION] = "position" })
    BookSettings.clearXrayLineageState(ds, { xray_auto_update = false })
    TestRunner:assertEqual(ds._data[A], "off", "override pinned off")
    TestRunner:assertEqual(BookSettings.xrayAutoOverride(ds, {}), "off")
    TestRunner:assertEqual(ds._data[BookSettings.KEY_XRAY_PROMOTION], nil, "hold cleared")
    TestRunner:assertEqual(ds.flushed, 1)
    -- follow-global under the all-books master: pinned off, resolves off
    ds = mutableDs({})
    local g = { xray_auto_update = true }
    BookSettings.clearXrayLineageState(ds, g)
    TestRunner:assertEqual(ds._data[A], "off", "explicit off under the master")
    TestRunner:assertEqual(BookSettings.resolveXrayAuto(ds, g), false)
    TestRunner:assertEqual(ds.flushed, 1)
    -- per-book on under the master: same outcome
    ds = mutableDs({ [A] = "on" })
    BookSettings.clearXrayLineageState(ds, g)
    TestRunner:assertEqual(ds._data[A], "off")
    -- nothing set, global off: still pinned off (the 2026-09-04 device case,
    -- where the retired on-open offer re-asked after every delete)
    ds = mutableDs({})
    BookSettings.clearXrayLineageState(ds, {})
    TestRunner:assertEqual(ds._data[A], "off", "pinned even when no layer said on")
    TestRunner:assertEqual(ds.flushed, 1)
    ds = mutableDs({})
    BookSettings.clearXrayLineageState(ds, nil)
    TestRunner:assertEqual(ds._data[A], "off", "nil features: same pin")
    TestRunner:assertEqual(ds.flushed, 1)
end)

TestRunner:suite("resolveDomain / resolveResearch (consolidation round P1)")

TestRunner:test("resolveDomain: book override wins, layer book", function()
    local ds = makeDocSettings({ [BookSettings.KEY_DOMAIN] = "history" })
    local id, layer = BookSettings.resolveDomain(ds, { selected_domain = "science" })
    TestRunner:assertEqual(id, "history")
    TestRunner:assertEqual(layer, "book")
end)

TestRunner:test("resolveDomain: _none sentinel blocks global, layer book", function()
    local ds = makeDocSettings({ [BookSettings.KEY_DOMAIN] = "_none" })
    local id, layer = BookSettings.resolveDomain(ds, { selected_domain = "science" })
    TestRunner:assertNil(id, "_none = explicit no-domain")
    TestRunner:assertEqual(layer, "book", "the override is still book-sourced")
end)

TestRunner:test("resolveDomain: global fallthrough, layer global", function()
    local id, layer = BookSettings.resolveDomain(makeDocSettings({}), { selected_domain = "science" })
    TestRunner:assertEqual(id, "science")
    TestRunner:assertEqual(layer, "global")
end)

TestRunner:test("resolveDomain: nothing set / nil inputs → nil, nil", function()
    local id, layer = BookSettings.resolveDomain(nil, nil)
    TestRunner:assertNil(id); TestRunner:assertNil(layer)
    id, layer = BookSettings.resolveDomain(makeDocSettings({}), {})
    TestRunner:assertNil(id); TestRunner:assertNil(layer)
end)

TestRunner:test("resolveResearch: explicit book false beats DOI and global", function()
    local ds = makeDocSettings({ [BookSettings.KEY_RESEARCH] = false })
    TestRunner:assertEqual(
        BookSettings.resolveResearch(ds, { research_mode = true }, { doi = "10.1000/x" }),
        false, "book-level off pins the chain")
end)

TestRunner:test("resolveResearch: book true wins without DOI or global", function()
    local ds = makeDocSettings({ [BookSettings.KEY_RESEARCH] = true })
    TestRunner:assertEqual(BookSettings.resolveResearch(ds, {}), true)
end)

TestRunner:test("resolveResearch: DOI layer sits between book and global", function()
    TestRunner:assertEqual(
        BookSettings.resolveResearch(makeDocSettings({}), {}, { doi = "10.1000/x" }),
        true, "DOI turns research on when the book says nothing")
    TestRunner:assertEqual(
        BookSettings.resolveResearch(makeDocSettings({}), { research_mode = true }),
        true, "global fallthrough without DOI")
    TestRunner:assertEqual(
        BookSettings.resolveResearch(nil, nil), false, "nothing set = off")
end)

TestRunner:suite("resolveXrayDepth (book > global default > standard)")
TestRunner:test("nothing set = standard, no layer", function()
    local d, layer = BookSettings.resolveXrayDepth(makeDocSettings({}), {})
    TestRunner:assertEqual(d, nil, "depth"); TestRunner:assertEqual(layer, nil, "layer")
end)
TestRunner:test("global light applies when the book is unset", function()
    local d, layer = BookSettings.resolveXrayDepth(makeDocSettings({}), { xray_default_depth = "light" })
    TestRunner:assertEqual(d, "light", "depth"); TestRunner:assertEqual(layer, "global", "layer")
end)
TestRunner:test("book deep beats global light; explicit book standard pins standard", function()
    local d, layer = BookSettings.resolveXrayDepth(
        makeDocSettings({ [BookSettings.KEY_XRAY_DEPTH] = "deep" }), { xray_default_depth = "light" })
    TestRunner:assertEqual(d, "deep", "depth"); TestRunner:assertEqual(layer, "book", "layer")
    d, layer = BookSettings.resolveXrayDepth(
        makeDocSettings({ [BookSettings.KEY_XRAY_DEPTH] = "standard" }), { xray_default_depth = "light" })
    TestRunner:assertEqual(d, nil, "pinned standard"); TestRunner:assertEqual(layer, "book", "layer")
end)
TestRunner:test("junk values fall through; nil doc settings still honours the global", function()
    local d = BookSettings.resolveXrayDepth(makeDocSettings({ [BookSettings.KEY_XRAY_DEPTH] = "huge" }), { xray_default_depth = "bogus" })
    TestRunner:assertEqual(d, nil, "junk")
    local d2, layer2 = BookSettings.resolveXrayDepth(nil, { xray_default_depth = "deep" })
    TestRunner:assertEqual(d2, "deep", "nil ds"); TestRunner:assertEqual(layer2, "global", "layer")
    TestRunner:assertEqual(BookSettings.xrayDepthLabel(nil), "Standard", "label")
end)

TestRunner:suite("resolveXrayCarried (#116, B393: book > global > in their categories)")
TestRunner:test("nothing set = in their categories; global and book picks; junk falls through", function()
    local v, layer = BookSettings.resolveXrayCarried(makeDocSettings({}), {})
    TestRunner:assertEqual(v, "categories", "default"); TestRunner:assertEqual(layer, nil, "no layer")
    v, layer = BookSettings.resolveXrayCarried(nil, nil)
    TestRunner:assertEqual(v, "categories", "no book and no settings: still the default")
    v, layer = BookSettings.resolveXrayCarried(makeDocSettings({}), { xray_carried_entries = "list" })
    TestRunner:assertEqual(v, "list", "a global pick turns it off"); TestRunner:assertEqual(layer, "global", "layer")
    v, layer = BookSettings.resolveXrayCarried(makeDocSettings({}), { xray_carried_entries = "categories" })
    TestRunner:assertEqual(v, "categories", "global"); TestRunner:assertEqual(layer, "global", "layer")
    v, layer = BookSettings.resolveXrayCarried(
        makeDocSettings({ [BookSettings.KEY_XRAY_CARRIED] = "list" }), { xray_carried_entries = "categories" })
    TestRunner:assertEqual(v, "list", "a book pick beats the global one"); TestRunner:assertEqual(layer, "book", "layer")
    v, layer = BookSettings.resolveXrayCarried(
        makeDocSettings({ [BookSettings.KEY_XRAY_CARRIED] = "categories" }), {})
    TestRunner:assertEqual(v, "categories", "book"); TestRunner:assertEqual(layer, "book", "layer")
    v = BookSettings.resolveXrayCarried(
        makeDocSettings({ [BookSettings.KEY_XRAY_CARRIED] = true }), { xray_carried_entries = "bogus" })
    TestRunner:assertEqual(v, "categories", "junk on both layers")
    v, layer = BookSettings.resolveXrayCarried(nil, { xray_carried_entries = "categories" })
    TestRunner:assertEqual(v, "categories", "nil doc settings still honours the global")
    -- Both names say the carried list itself stays
    TestRunner:assertEqual(BookSettings.xrayCarriedLabel("categories"), "In their categories too", "label")
    TestRunner:assertEqual(BookSettings.xrayCarriedLabel("list"), "Separate list only", "label")
    TestRunner:assertEqual(BookSettings.xrayCarriedLabel(nil), "In their categories too", "nothing set reads as the default")
end)
TestRunner:test("the key is a per-book key and a group key", function()
    local have = {}
    for _i, key in ipairs(BookSettings.SIDECAR_KEYS) do have[key] = true end
    TestRunner:assertEqual(have["koassistant_book_xray_carried"], true, "in SIDECAR_KEYS (reset, count, registry)")
    local group_keys = {}
    for _i, key in ipairs(require("koassistant.books.group_settings").keys()) do group_keys[key] = true end
    TestRunner:assertEqual(group_keys[BookSettings.KEY_XRAY_CARRIED], true, "a group can set it (the #116 ask)")
    TestRunner:assertEqual(require("koassistant.books.group_settings").keyLabel(BookSettings.KEY_XRAY_CARRIED),
        "Entries from other books", "named in confirms and toasts")
end)

TestRunner:suite("resolveXrayStatus (B271: book > global > on)")
TestRunner:test("on by default; off and on at either layer; a book's on beats a global off", function()
    local s, layer = BookSettings.resolveXrayStatus(makeDocSettings({}), {})
    TestRunner:assertEqual(s, nil, "on is nil, the shipped prompt"); TestRunner:assertEqual(layer, nil, "no layer")
    s, layer = BookSettings.resolveXrayStatus(makeDocSettings({}), { xray_default_status = "off" })
    TestRunner:assertEqual(s, "off", "global off"); TestRunner:assertEqual(layer, "global", "layer")
    s, layer = BookSettings.resolveXrayStatus(
        makeDocSettings({ [BookSettings.KEY_XRAY_STATUS] = "on" }), { xray_default_status = "off" })
    TestRunner:assertEqual(s, nil, "the book keeps it"); TestRunner:assertEqual(layer, "book", "layer")
    s, layer = BookSettings.resolveXrayStatus(makeDocSettings({ [BookSettings.KEY_XRAY_STATUS] = "off" }), {})
    TestRunner:assertEqual(s, "off", "book off"); TestRunner:assertEqual(layer, "book", "layer")
    s = BookSettings.resolveXrayStatus(makeDocSettings({ [BookSettings.KEY_XRAY_STATUS] = "junk" }), { xray_default_status = 7 })
    TestRunner:assertEqual(s, nil, "junk on both layers is on")
    -- the reader's name for the section is the browser's own row, Current State (B757)
    TestRunner:assertEqual(BookSettings.xrayTrackLabel("people", "off"), "People, no Current State", "label")
    TestRunner:assertEqual(BookSettings.xrayTrackLabel("people", nil), "People", "label, status on")
    -- the categories label lists what is ticked and never borrows a preset's name (B757)
    local label = BookSettings.xrayCategoriesLabel
    TestRunner:assertEqual(label("people,places,ideas,terms"), "People, Places, Ideas, Terms", "the default four, by name")
    TestRunner:assertEqual(label("people,events"), "People, Timeline", "two, by name")
    TestRunner:assertEqual(label(nil), "All categories", "all five")
    TestRunner:assertEqual(label("full"), "All categories", "the explicit sentinel too")
    -- a button's label: three or more are counted, so it fits half a row
    TestRunner:assertEqual(label("people,places,ideas,terms", true), "4 of 5", "a button counts four")
    TestRunner:assertEqual(label("people,events", true), "People, Timeline", "and still names two")
    TestRunner:assertEqual(label(nil, true), "All", "all five on a button")
    TestRunner:assertEqual(BookSettings.xrayTrackLabel("people,places,ideas", "off", true), "3 of 5, no Current State",
        "the Custom preset's words on the form's button")
    for _i, p in ipairs(BookSettings.XRAY_PRESETS) do
        for _j, value in ipairs({ p.categories, nil }) do
            for _k, short in ipairs({ false, true }) do
                TestRunner:assertEqual(label(value, short) ~= p.label, true,
                    "no categories label is the preset name " .. p.label)
            end
        end
        TestRunner:assertEqual(p.desc:find("status block", 1, true), nil,
            p.label .. ": its row says Current State, not status block")
    end
    local group_keys = {}
    for _i, key in ipairs(require("koassistant.books.group_settings").keys()) do group_keys[key] = true end
    TestRunner:assertEqual(group_keys[BookSettings.KEY_XRAY_STATUS], true, "a group can set it")
    TestRunner:assertEqual(group_keys[BookSettings.KEY_XRAY_SPACING], true, "and the checkpoint spacing (B394 slice 5)")
    TestRunner:assertEqual(BookSettings.xraySpacingLabel(0.05), "every 5%", "spacing label")
    TestRunner:assertEqual(BookSettings.xraySpacingLabel(0.025), "every 2.5%", "half percent kept")
end)

TestRunner:suite("X-Ray presets are macros over the dials (B383)")

local function presetTrue(value, msg)
    if not value then error(msg or "expected truthy", 2) end
end

local function presetDs(map)
    local ds = { _data = map or {}, deleted = {} }
    function ds:readSetting(k) return self._data[k] end
    ds.readRaw = ds.readSetting
    function ds:saveSetting(k, v) self._data[k] = v end
    function ds:delSetting(k) self._data[k] = nil; self.deleted[#self.deleted + 1] = k end
    function ds:flush() end
    return ds
end
local function presetPlugin(features)
    return {
        settings = {
            readSetting = function() return features end,
            saveSetting = function(_self, _k, v) features = v end,
            flush = function() end,
        },
        updateConfigFromSettings = function() end,
        features = function() return features end,
    }
end
-- Open the picker and hand back its dialog (the mock ButtonDialog returns its spec)
local function openPresetPicker(opts)
    local BD = package.loaded["ui/widget/buttondialog"]
    local orig_new, captured = BD.new, nil
    BD.new = function(_self, o) captured = o; return o end
    local ok, err = pcall(BookSettings.showXrayPresetPicker, opts)
    BD.new = orig_new
    if not ok then error(err, 0) end
    return captured
end
local function tapRow(dialog, needle)
    for _i, row in ipairs(dialog.buttons) do
        for _j, btn in ipairs(row) do
            if btn.text and btn.text:find(needle, 1, true) then
                btn.callback()
                return btn.text
            end
        end
    end
    error("no row holding " .. needle, 0)
end

TestRunner:test("a page-based book: the open one by its document, another one by its own format", function()
    local DR = "document/documentregistry"
    local saved = package.loaded[DR]
    package.loaded[DR] = { getProvider = function(_self, file)
        return { provider = file:find("%.pdf$") and "mupdf" or "crengine" }
    end }
    local ok, err = pcall(function()
        local open_pdf = { document = { file = "/b/open.pdf", info = { has_pages = true } } }
        local open_epub = { document = { file = "/b/open.epub", info = {} } }
        TestRunner:assertEqual(BookSettings.isPageBased(open_pdf, "/b/open.pdf"), true)
        TestRunner:assertEqual(BookSettings.isPageBased(open_pdf, nil), true, "no path: the open book")
        TestRunner:assertEqual(BookSettings.isPageBased(open_epub, "/b/open.epub"), false)
        -- a screen about another book than the open one (the Book Hub's, a list's)
        TestRunner:assertEqual(BookSettings.isPageBased(open_pdf, "/b/other.epub"), false,
            "never the open book's answer for another book")
        TestRunner:assertEqual(BookSettings.isPageBased(open_epub, "/b/other.pdf"), true)
        TestRunner:assertEqual(BookSettings.isPageBased(nil, "/b/other.pdf"), true, "with no book open")
        TestRunner:assertEqual(BookSettings.isPageBased(nil, nil), false)
    end)
    package.loaded[DR] = saved
    if not ok then error(err, 0) end
end)

TestRunner:test("X-Ray updates: the row says what holds now, and one picker keeps the pick (B942)", function()
    local HOLD = BookSettings.KEY_XRAY_PROMOTION
    -- the row's value: the pick, or who decides in its place
    local off = { spoiler_free_chat = false }
    TestRunner:assertEqual(BookSettings.xrayUpdatesLabel(presetDs({}), off), "Newest first")
    TestRunner:assertEqual(BookSettings.xrayUpdatesLabel(presetDs({ [HOLD] = "position" }), off), "Follow my position")
    TestRunner:assertEqual(BookSettings.xrayUpdatesLabel(presetDs({}), {}), "Follow my position (protected)",
        "protection is on unless switched off: it decides, and the row says so")
    TestRunner:assertEqual(BookSettings.xrayUpdatesLabel(presetDs({ [HOLD] = "position" }), {}),
        "Follow my position (protected)")
    TestRunner:assertEqual(BookSettings.xrayUpdatesLabel(presetDs({ koassistant_book_spoiler_free = false }), {}),
        "Newest first", "the book's own Off: the pick shows again")
    TestRunner:assertEqual(BookSettings.xrayUpdatesLabel(presetDs({ koassistant_book_research_mode = true }), {}),
        "Newest first", "research mode stands protection down")
    -- the picker: one for Book Settings' X-Ray screen and the X-Ray Settings panel
    local BD = package.loaded["ui/widget/buttondialog"]
    local orig_new = BD.new
    BD.new = function(_self, o) return o end
    local ok, err = pcall(function()
        local ds, closed, promoted = presetDs({}), 0, 0
        local plugin = presetPlugin({ spoiler_free_chat = false })
        plugin._scheduleXrayLadderPromotion = function() promoted = promoted + 1 end
        local function open()
            return BookSettings.showXrayUpdatesPicker({ doc_settings = ds, plugin = plugin,
                on_close = function() closed = closed + 1 end })
        end
        local picker = open()
        TestRunner:assertEqual(picker.title,
            "X-Ray updates (this book)\nNewest first shows each checkpoint as soon as it is built.",
            "one line under the title, about the default; none about protection while it is off")
        TestRunner:assertEqual(picker.buttons[1][1].text, "\u{25CF} Newest first (default)")
        -- a row wider than the popup is drawn in a smaller font than its
        -- neighbours: every row stays short (letters counted, not bytes)
        for _idx, row in ipairs(picker.buttons) do
            local letters = select(2, row[1].text:gsub("[^\128-\191]", ""))
            presetTrue(letters <= 32, row[1].text .. " (" .. letters .. " letters)")
        end
        tapRow(picker, "Follow my position")
        TestRunner:assertEqual(ds._data[HOLD], "position", "the pick is the book's")
        TestRunner:assertEqual(closed, 1, "a pick tells the screen that opened the picker")
        TestRunner:assertEqual(promoted, 1, "and an open book's X-Ray takes it now")
        picker = open()
        presetTrue(picker.buttons[2][1].text:find("\u{25CF} Follow my position", 1, true) ~= nil,
            picker.buttons[2][1].text)
        tapRow(picker, "Cancel")
        TestRunner:assertEqual(closed, 2, "Cancel goes back too")
        picker.tap_close_callback()
        TestRunner:assertEqual(closed, 3, "and so does a tap outside")
        TestRunner:assertEqual(ds._data[HOLD], "position", "neither changes the pick")
        tapRow(open(), "Newest first")
        TestRunner:assertEqual(ds._data[HOLD], nil, "the default is no stored value")
        TestRunner:assertEqual(ds.deleted[#ds.deleted], HOLD)
        -- under protection the title says that the pick waits
        picker = BookSettings.showXrayUpdatesPicker({ doc_settings = ds, plugin = presetPlugin({}) })
        TestRunner:assertEqual(picker.title, "X-Ray updates (this book)\n"
            .. "Spoiler protection is on: updates follow your position regardless of this pick.",
            "still one line under the title: what the pick does waits while protection decides")
    end)
    BD.new = orig_new
    if not ok then error(err, 0) end
end)

TestRunner:test("every preset is recognized from its own values; anything else is Custom", function()
    for _i, p in ipairs(BookSettings.XRAY_PRESETS) do
        local found = BookSettings.xrayPresetFor(p.categories ~= "full" and p.categories or nil,
            p.status == "off" and "off" or nil, p.depth ~= "standard" and p.depth or nil)
        TestRunner:assertEqual(found and found.id, p.id, p.id .. " maps to itself")
    end
    TestRunner:assertEqual(#BookSettings.XRAY_PRESETS, 7, "seven built-in presets")
    local who = BookSettings.xrayPresetFor("people", "off", "light")
    TestRunner:assertEqual(who and who.id, "whoswho", "people only at Light depth with no status block is Who's who (B747)")
    TestRunner:assertEqual(BookSettings.xrayPresetFor("people", "off", nil).id, "characters", "at Standard depth it is Characters only")
    TestRunner:assertEqual(BookSettings.xrayPresetFor("people", nil, nil), nil,
        "characters with the status block on is no preset")
    TestRunner:assertEqual(BookSettings.xrayPresetFor("people,places", "off", "deep"), nil, "a mix is Custom")
    TestRunner:assertEqual(BookSettings.xrayPresetLabel(nil), "Custom", "label")
end)

TestRunner:test("nothing set anywhere is Reference, and the book owns nothing", function()
    local p, own = BookSettings.resolveXrayPreset(presetDs({}), {})
    TestRunner:assertEqual(p.id, "reference", "the shipped defaults are the Reference preset")
    TestRunner:assertEqual(own, false, "the book follows global")
    p, own = BookSettings.resolveXrayPreset(presetDs({ [BookSettings.KEY_XRAY_DEPTH] = "deep" }), {})
    TestRunner:assertEqual(p, nil, "Reference at Deep is Custom")
    TestRunner:assertEqual(own, true, "the book sets a dial itself")
    p = BookSettings.resolveXrayPreset(nil, { xray_default_categories = "people",
        xray_default_status = "off" })
    TestRunner:assertEqual(p.id, "characters", "the global dials name their preset too")
end)

TestRunner:test("a pick on the book tab writes the three dials; Follow global clears them", function()
    local ds = presetDs({})
    local plugin = presetPlugin({})
    local dialog = openPresetPicker({ doc_settings = ds, plugin = plugin, target_override = "book" })
    presetTrue(dialog.title:find("Preset for new X-Rays", 1, true) ~= nil, "title")
    tapRow(dialog, "Characters only")
    TestRunner:assertEqual(ds._data[BookSettings.KEY_XRAY_CATEGORIES], "people")
    TestRunner:assertEqual(ds._data[BookSettings.KEY_XRAY_STATUS], "off")
    TestRunner:assertEqual(ds._data[BookSettings.KEY_XRAY_DEPTH], "standard", "an explicit Standard pins it under any global")
    TestRunner:assertEqual(BookSettings.resolveXrayPreset(ds, {}).id, "characters", "and reads back as the preset")
    dialog = openPresetPicker({ doc_settings = ds, plugin = plugin, target_override = "book" })
    local marked
    for _i, row in ipairs(dialog.buttons) do
        if row[1].text:find("● ", 1, true) and row[1].text:find("Characters only", 1, true) then marked = true end
    end
    TestRunner:assertEqual(marked, true, "the picked preset is the dotted row")
    tapRow(dialog, "Everything")
    TestRunner:assertEqual(ds._data[BookSettings.KEY_XRAY_CATEGORIES], "full", "all five = the explicit sentinel")
    TestRunner:assertEqual(ds._data[BookSettings.KEY_XRAY_STATUS], "on")
    dialog = openPresetPicker({ doc_settings = ds, plugin = plugin, target_override = "book" })
    tapRow(dialog, "Follow global")
    TestRunner:assertEqual(next(ds._data), nil, "back to following global on all three")
    TestRunner:assertEqual(#ds.deleted, 3, "three keys cleared")
end)

TestRunner:test("a pick on the Global tab writes the three global defaults", function()
    local features = {}
    local plugin = presetPlugin(features)
    local dialog = openPresetPicker({ doc_settings = presetDs({}), plugin = plugin, target_override = "global" })
    tapRow(dialog, "Deep study")
    local f = plugin.features()
    TestRunner:assertEqual(f.xray_default_categories, "full")
    TestRunner:assertEqual(f.xray_default_status, "on")
    TestRunner:assertEqual(f.xray_default_depth, "deep")
    TestRunner:assertEqual(BookSettings.resolveXrayPreset(nil, f).id, "deep")
    dialog = openPresetPicker({ doc_settings = presetDs({}), plugin = plugin, target_override = "global" })
    tapRow(dialog, "Light companion")
    f = plugin.features()
    TestRunner:assertEqual(f.xray_default_categories, "people,places")
    TestRunner:assertEqual(f.xray_default_status, "off")
    TestRunner:assertEqual(f.xray_default_depth, "light")
end)

TestRunner:test("a group takes a preset as one write: one confirm for the three keys", function()
    local calls = {}
    local facade = presetDs({})
    facade._koa_group_facade = true
    function facade:saveSettings(values, label) calls[#calls + 1] = { values = values, label = label } end
    local dialog = openPresetPicker({ doc_settings = facade, plugin = presetPlugin({}), scope = "group",
        target_override = "book" })
    tapRow(dialog, "Characters and story")
    TestRunner:assertEqual(#calls, 1, "one call")
    TestRunner:assertEqual(calls[1].values[BookSettings.KEY_XRAY_CATEGORIES], "people,events")
    TestRunner:assertEqual(calls[1].values[BookSettings.KEY_XRAY_STATUS], "on")
    TestRunner:assertEqual(calls[1].values[BookSettings.KEY_XRAY_DEPTH], "standard")
    presetTrue(calls[1].label:find("Characters and story", 1, true) ~= nil, "the confirm names the preset")
end)

TestRunner:test("dials that match no preset say so", function()
    local ds = presetDs({ [BookSettings.KEY_XRAY_CATEGORIES] = "people", [BookSettings.KEY_XRAY_STATUS] = "on" })
    local dialog = openPresetPicker({ doc_settings = ds, plugin = presetPlugin({}), target_override = "book" })
    presetTrue(dialog.title:find("Now: Custom", 1, true) ~= nil, "the title names the state")
    for _i, row in ipairs(dialog.buttons) do
        presetTrue(not row[1].text:find("● ", 1, true) or row[1].text:find("For this book", 1, true) ~= nil,
            "no preset row is dotted: " .. row[1].text)
    end
end)

TestRunner:test("the categories picker is one checkbox per category plus the status block (B404)", function()
    local BD = package.loaded["ui/widget/buttondialog"]
    local orig_new, captured = BD.new, nil
    BD.new = function(_self, o) captured = o; return o end
    local ds = presetDs({})
    local opts = { doc_settings = ds, plugin = presetPlugin({}) }
    local ok, err = pcall(BookSettings.showXrayCategoriesPicker, opts)
    BD.new = orig_new
    if not ok then error(err, 0) end
    local texts, checks = {}, 0
    for _i, row in ipairs(captured.buttons) do
        texts[#texts + 1] = row[1].text
        if row[1].text:find("^\u{2713} ") or row[1].text:find("^\u{2717} ") then checks = checks + 1 end
    end
    local all = table.concat(texts, "\n")
    -- The ready-made sets are the presets' job since B383; two lists of the
    -- same names made this picker sixteen rows long
    presetTrue(not all:find("Category sets", 1, true), "no sets header")
    presetTrue(not all:find("Characters and story", 1, true), "no set rows")
    presetTrue(not all:find("Pick one by one", 1, true), "no second header")
    TestRunner:assertEqual(checks, 6, "five categories and Current State")
    TestRunner:assertEqual(#captured.buttons, 9, "layer tabs, Follow global, six checkboxes, Done")
    presetTrue(texts[2]:find("\u{25CF} Follow global (People, Places, Ideas, Terms)", 1, true) ~= nil,
        "a book with no pick of its own follows global: " .. texts[2])
    -- A checkbox still writes the book's own pick: Reference plus the timeline is all five
    tapRow(captured, "Timeline")
    TestRunner:assertEqual(ds._data[BookSettings.KEY_XRAY_CATEGORIES], "full", "all five checked = the explicit sentinel")
    tapRow(captured, "Current State")
    TestRunner:assertEqual(ds._data[BookSettings.KEY_XRAY_STATUS], "off", "the status block is its own key")
end)

-- (what the text's Type gives, and how it stands to these: test_work_type.lua)
TestRunner:suite("resolveXrayType, as it was set before texts had a Type (B337c: book > global default > auto)")
TestRunner:test("nothing set = auto, no layer; global and book picks; explicit book auto pins auto", function()
    local t, layer = BookSettings.resolveXrayType(makeDocSettings({}), {})
    TestRunner:assertEqual(t, nil, "auto"); TestRunner:assertEqual(layer, nil, "layer")
    t, layer = BookSettings.resolveXrayType(makeDocSettings({}), { xray_default_type = "nonfiction" })
    TestRunner:assertEqual(t, "nonfiction", "global"); TestRunner:assertEqual(layer, "global", "layer")
    t, layer = BookSettings.resolveXrayType(
        makeDocSettings({ [BookSettings.KEY_XRAY_TYPE] = "fiction" }), { xray_default_type = "nonfiction" })
    TestRunner:assertEqual(t, "fiction", "book beats global"); TestRunner:assertEqual(layer, "book", "layer")
    t, layer = BookSettings.resolveXrayType(
        makeDocSettings({ [BookSettings.KEY_XRAY_TYPE] = "auto" }), { xray_default_type = "academic" })
    TestRunner:assertEqual(t, nil, "pinned auto"); TestRunner:assertEqual(layer, "book", "layer")
    t = BookSettings.resolveXrayType(makeDocSettings({ [BookSettings.KEY_XRAY_TYPE] = "poetry" }), { xray_default_type = "bogus" })
    TestRunner:assertEqual(t, nil, "junk falls through to auto")
    TestRunner:assertEqual(BookSettings.xrayTypeLabel(nil), "Automatic", "label")
    TestRunner:assertEqual(BookSettings.xrayTypeLabel("academic"), "Academic", "label")
end)

TestRunner:suite("resolveXrayCategories (book > global default > Reference)")

local KXC = BookSettings.KEY_XRAY_CATEGORIES

TestRunner:test("nothing set = the shipped Reference default, no layer", function()
    local sel, layer = BookSettings.resolveXrayCategories(makeDocSettings({}), {})
    TestRunner:assertEqual(sel, "people,places,ideas,terms"); TestRunner:assertNil(layer)
end)

TestRunner:test("global 'full' sentinel = All, global layer", function()
    local sel, layer = BookSettings.resolveXrayCategories(
        makeDocSettings({}), { xray_default_categories = "full" })
    TestRunner:assertNil(sel, "explicit All = nil selection")
    TestRunner:assertEqual(layer, "global")
end)

TestRunner:test("junk global falls through to the shipped default", function()
    local sel, layer = BookSettings.resolveXrayCategories(
        makeDocSettings({}), { xray_default_categories = "bogus" })
    TestRunner:assertEqual(sel, "people,places,ideas,terms"); TestRunner:assertNil(layer)
end)

TestRunner:test("book csv beats a different global", function()
    local sel, layer = BookSettings.resolveXrayCategories(
        makeDocSettings({ [KXC] = "people" }),
        { xray_default_categories = "events" })
    TestRunner:assertEqual(sel, "people")
    TestRunner:assertEqual(layer, "book")
end)

TestRunner:test("book 'full' sentinel beats a narrowed global", function()
    local sel, layer = BookSettings.resolveXrayCategories(
        makeDocSettings({ [KXC] = "full" }),
        { xray_default_categories = "people" })
    TestRunner:assertNil(sel, "explicit full = nil selection")
    TestRunner:assertEqual(layer, "book")
end)

TestRunner:test("unset book follows the global default", function()
    local sel, layer = BookSettings.resolveXrayCategories(
        makeDocSettings({}), { xray_default_categories = "people,places" })
    TestRunner:assertEqual(sel, "people,places")
    TestRunner:assertEqual(layer, "global")
end)

TestRunner:test("nil doc_settings still applies the global (no-book create path)", function()
    local sel, layer = BookSettings.resolveXrayCategories(
        nil, { xray_default_categories = "people" })
    TestRunner:assertEqual(sel, "people")
    TestRunner:assertEqual(layer, "global")
end)

TestRunner:test("junk book value falls through; full-set global folds to full", function()
    local sel, layer = BookSettings.resolveXrayCategories(
        makeDocSettings({ [KXC] = "bogus" }),
        { xray_default_categories = "people,places,ideas,terms,events" })
    TestRunner:assertNil(sel, "full-set csv normalizes to nil = full")
    TestRunner:assertEqual(layer, "global")
end)

TestRunner:suite("Send with Every Request (B1072)")

local KTA = BookSettings.KEY_TEXT_ALONG
TestRunner:test("nothing as shipped; the book's own value over the one for all books; an unknown value counts for nothing", function()
    local function of(book, global) return BookSettings.resolveTextAlong(makeDocSettings({ [KTA] = book }), { text_along = global }) end
    TestRunner:assertEqual(BookSettings.resolveTextAlong(nil, nil), "none")
    TestRunner:assertEqual(of(nil, nil), "none")
    TestRunner:assertEqual(of(nil, "full"), "full")
    TestRunner:assertEqual(of("chapter", "full"), "chapter")
    TestRunner:assertEqual(of("none", "full"), "none", "Nothing for this book alone")
    TestRunner:assertEqual(of("bogus", "to_position"), "to_position")
    TestRunner:assertEqual(of(nil, "bogus"), "none")
    -- the schema's default is what an unset value reads as
    local Schema = require("koassistant.ui.settings_schema")
    local found
    local function walk(items)
        for _i, item in ipairs(items or {}) do
            if item.path == "features.text_along" then found = item end
            walk(item.items)
        end
    end
    walk(Schema.items)
    TestRunner:assertEqual(found and found.default, "none")
    local values = {}
    for _i, option in ipairs(found.options) do
        values[#values + 1] = option.value
        TestRunner:assertEqual(option.text, BookSettings.textAlongLabel(option.value), "one name at every door")
    end
    TestRunner:assertEqual(table.concat(values, " "), "none chapter to_position full")
end)

TestRunner:test("a group can hold one: its key, its name and its value's words", function()
    local GroupSettings = require("koassistant.books.group_settings")
    local found = false
    for _i, key in ipairs(GroupSettings.keys()) do
        if key == KTA then found = true end
    end
    TestRunner:assertEqual(found, true)
    TestRunner:assertEqual(GroupSettings.keyLabel(KTA), "Send with every request")
    TestRunner:assertEqual(GroupSettings.valueLabel(KTA, "to_position", {}), "Up to current position")
    TestRunner:assertEqual(GroupSettings.valueLabel(KTA, "none", {}), "Nothing", "a value of its own, not an empty one")
    TestRunner:assertEqual(GroupSettings.valueLabel(KTA, nil, {}), "not set")
end)

-- The picker: what the open text makes of the value is said there
TestRunner:test("the picker says where a chapter ends and that a text without contents has none", function()
    local spec = BookSettings.textAlongSpec()
    local CE = require("koassistant.request.context_extractor")
    local kept = CE.contents
    local headings = { { title = "One" } }
    CE.contents = function() return headings end
    local ui = { document = { file = "/books/one.epub" } }
    local function note(value, features, more)
        local ctx = { ui = ui, features = features or {}, doc_settings = makeDocSettings({ [KTA] = value }) }
        for k, v in pairs(more or {}) do ctx[k] = v end
        return spec.note(ctx)
    end
    local ok, err = pcall(function()
        local ends = "Spoiler protection is on: the %s goes along only up to your position."
        TestRunner:assertEqual(note("chapter"), ends:format("chapter"))
        TestRunner:assertEqual(note("full"), ends:format("text"))
        TestRunner:assertNil(note("to_position"), "that is what it says itself")
        TestRunner:assertNil(note(nil), "nothing goes along")
        TestRunner:assertNil(note("full", { spoiler_free_chat = false }), "protection off: whole")
        headings = {}
        TestRunner:assertEqual(note("chapter"), "This text has no table of contents: there is no chapter to send.")
        TestRunner:assertNil(note("chapter", nil, { document_path = "/books/two.epub" }), "another book's screen: not known")
        TestRunner:assertNil(note("chapter", nil, { scope = "group" }), "a group's: many texts")
    end)
    CE.contents = kept
    if not ok then error(err, 0) end
end)

TestRunner:test("the picker, for a book and for all: a pick, Follow global and what it follows", function()
    local ds = presetDs({})
    local plugin = presetPlugin({ text_along = "to_position" })
    local BD = package.loaded["ui/widget/buttondialog"]
    local orig_new, captured = BD.new, nil
    local orig_ds_mod = package.loaded["koassistant.storage.doc_settings"]
    BD.new = function(_self, o) captured = o; return o end
    package.loaded["koassistant.storage.doc_settings"] = { resolve = function() return ds end }
    local ok, err = pcall(function()
        BookSettings.showTextAlong({ plugin = plugin, target_override = "book" })
        presetTrue(captured.title:find("Send with Every Request", 1, true) ~= nil, captured.title)
        TestRunner:assertEqual(tapRow(captured, "Follow global"), "\u{25CF} Follow global (Up to current position)")
        BookSettings.showTextAlong({ plugin = plugin, target_override = "book" })
        tapRow(captured, "Full document")
        TestRunner:assertEqual(ds._data[KTA], "full")
        BookSettings.showTextAlong({ plugin = plugin, target_override = "book" })
        tapRow(captured, "Nothing")
        TestRunner:assertEqual(ds._data[KTA], "none", "Nothing is the book's own pick")
        TestRunner:assertEqual(BookSettings.resolveTextAlong(ds, plugin.features()), "none")
        BookSettings.showTextAlong({ plugin = plugin, target_override = "global" })
        tapRow(captured, "Current chapter")
        TestRunner:assertEqual(plugin.features().text_along, "chapter")
    end)
    BD.new = orig_new
    package.loaded["koassistant.storage.doc_settings"] = orig_ds_mod
    if not ok then error(err, 0) end
end)

TestRunner:suite("Read short texts whole from the Tools picker (B402)")

-- The AI Book Tools picker (Tools chip hold, Quick Settings tile) carries the size row
-- under Search Depth; its sub-picker edits the tab it was opened from.
TestRunner:test("the Tools picker's size row opens the size picker on the same tab", function()
    local ds = presetDs({})
    local plugin = presetPlugin({ tool_whole_text = "small" })
    local BD = package.loaded["ui/widget/buttondialog"]
    local orig_new, captured = BD.new, nil
    local orig_ds_mod = package.loaded["koassistant.storage.doc_settings"]
    BD.new = function(_self, o) captured = o; return o end
    package.loaded["koassistant.storage.doc_settings"] = { resolve = function() return ds end }
    local ok, err = pcall(function()
        BookSettings.showToolsPosture({ plugin = plugin, target_override = "book" })
        TestRunner:assertEqual(tapRow(captured, "Read Short Texts Whole:"),
            "Read Short Texts Whole: Follow global (Small) ▾", "the book follows the global's Small")
        presetTrue(captured.title:find("Read Short Texts Whole", 1, true) ~= nil, "the size picker opened")
        tapRow(captured, "Large (128,000 characters)")
        TestRunner:assertEqual(ds._data[BookSettings.KEY_TOOL_WHOLE_TEXT], "large", "a pick on the book tab is the book's")

        BookSettings.showToolsPosture({ plugin = plugin, target_override = "book" })
        tapRow(captured, "Read Short Texts Whole: Large")
        tapRow(captured, "○ Off")
        TestRunner:assertEqual(ds._data[BookSettings.KEY_TOOL_WHOLE_TEXT], false, "Off is the book's own pick")
        TestRunner:assertEqual(BookSettings.resolveToolWholeText(ds, plugin.features()), false,
            "and beats the global Small")

        BookSettings.showToolsPosture({ plugin = plugin, target_override = "global" })
        TestRunner:assertEqual(tapRow(captured, "Read Short Texts Whole:"), "Read Short Texts Whole: Small ▾",
            "the global tab names the global")
        tapRow(captured, "Medium (64,000 characters)")
        TestRunner:assertEqual(plugin.features().tool_whole_text, true,
            "Medium is stored as true, the settings row's own value")
    end)
    BD.new = orig_new
    package.loaded["koassistant.storage.doc_settings"] = orig_ds_mod
    if not ok then error(err, 0) end
end)

print("")
print(string.rep("-", 50))
TestRunner:test("a long press on Domain names the Type with who decides, a stored Off of Research Mode too (the sweep of 2026-11-06)", function()
    local BD = package.loaded["ui/widget/buttondialog"]
    local orig_new, captured = BD.new, nil
    BD.new = function(_self, o) captured = o; return o end
    -- the row that opens the Type's own picker
    local function row(held, target)
        BookSettings.showLayeredPicker(BookSettings.domainSpecs(), { plugin = presetPlugin({ research_mode = true }),
            target_override = target, doc_settings = presetDs(held), document_path = "/b/x.epub" })
        TestRunner:assertEqual(captured.title, "Domain")
        local out = {}
        for _idx, r in ipairs(captured.buttons) do
            if r[1].text:find("Type: ", 1, true) == 1 then out[#out + 1] = r[1].text end
        end
        return table.concat(out, " / ")
    end
    local ok, err = pcall(function()
        TestRunner:assertEqual(row({ [BookSettings.KEY_RESEARCH] = false }), "Type: Automatic ▾",
            "a stored false is the book's own pick, not nothing")
        TestRunner:assertEqual(row({ [BookSettings.KEY_RESEARCH] = true }), "Type: Paper ▾")
        TestRunner:assertEqual(row({}), "Type: Follow global (Paper) ▾")
        TestRunner:assertEqual(row({ [BookSettings.KEY_TYPE] = "article" }), "Type: Article ▾")
        TestRunner:assertEqual(row({ [BookSettings.KEY_TYPE] = "article" }, "global"), "Type: Paper ▾", "the global tab")
    end)
    BD.new = orig_new
    if not ok then error(err, 0) end
end)

TestRunner:suite("Image style (a book's or a group's own, in place of the global Style; #132)")

local KIS = BookSettings.KEY_IMAGE_STYLE
local StyleWriter = require("koassistant.images.prompt_writer")

TestRunner:test("getImageStyle: one line, trimmed; nil when unset or blank", function()
    TestRunner:assertEqual(KIS, "koassistant_book_image_style", "the key string")
    TestRunner:assertNil(BookSettings.getImageStyle(nil))
    TestRunner:assertNil(BookSettings.getImageStyle(makeDocSettings({})))
    TestRunner:assertNil(BookSettings.getImageStyle(makeDocSettings({ [KIS] = "  \n " })), "blank is unset")
    TestRunner:assertNil(BookSettings.getImageStyle(makeDocSettings({ [KIS] = true })), "only a string")
    TestRunner:assertEqual(BookSettings.getImageStyle(makeDocSettings({ [KIS] = "  copperplate\n engraving,  fine lines " })),
        "copperplate engraving, fine lines")
end)
TestRunner:test("getImageStyle: capped in characters, not bytes, as the Style setting's Custom is", function()
    local max = StyleWriter.STYLE_MAX_CHARS
    local SR = require("koassistant.request.scope_resolver")
    local long = string.rep("ä", max + 50)
    local got = BookSettings.getImageStyle(makeDocSettings({ [KIS] = long }))
    TestRunner:assertEqual(SR.utf8Len(got), max, "cut at the cap, on a character")
    TestRunner:assertEqual(#got, 2 * max, "two bytes a character: none cut in half")
    local exact = string.rep("ä", max)
    TestRunner:assertEqual(BookSettings.getImageStyle(makeDocSettings({ [KIS] = exact })), exact, "at the cap: whole")
    TestRunner:assertEqual(StyleWriter.styleText({ image_gen_style = "custom", image_gen_style_custom = long }), got,
        "the global Custom is cut the same way")
end)
TestRunner:test("imageStyleOf: a listed style by its value, anything else as the reader's words", function()
    TestRunner:assertNil(BookSettings.imageStyleOf(nil))
    TestRunner:assertNil(BookSettings.imageStyleOf(makeDocSettings({})))
    for _i, s in ipairs(StyleWriter.STYLES) do
        local style, words = BookSettings.imageStyleOf(makeDocSettings({ [KIS] = s.value }))
        TestRunner:assertEqual(style, s.value, s.value .. " is itself")
        TestRunner:assertNil(words, "a listed style has no words of the reader's")
    end
    local style, words = BookSettings.imageStyleOf(makeDocSettings({ [KIS] = "a 1970s science-fiction paperback painting" }))
    TestRunner:assertEqual(style, "custom")
    TestRunner:assertEqual(words, "a 1970s science-fiction paperback painting",
        "a style typed in the contributor's build (free text under the same key) carries over as it is")
    style, words = BookSettings.imageStyleOf(makeDocSettings({ [KIS] = "Woodcut" }))
    TestRunner:assertEqual(style, "custom", "a typed word is the reader's, whatever it resembles")
    TestRunner:assertEqual(words, "Woodcut")
end)
TestRunner:test("the image style is a per-book key: counted, and removed by the reset", function()
    local found = false
    for _i, key in ipairs(BookSettings.SIDECAR_KEYS) do
        if key == KIS then found = true end
    end
    TestRunner:assertEqual(found, true, "koassistant_book_image_style missing from SIDECAR_KEYS")
    local ds = makeMutableDocSettings({ [KIS] = "an etching" })
    TestRunner:assertEqual(BookSettings.countCustomized(ds), 1, "counted as customized")
    BookSettings.resetBook(ds)
    TestRunner:assertNil(BookSettings.getImageStyle(ds), "the reset removes it")
end)
TestRunner:test("globalImageStyle: the Style setting as a value, by the prompt's own rule", function()
    TestRunner:assertEqual(BookSettings.globalImageStyle(nil), "illustration")
    TestRunner:assertEqual(BookSettings.globalImageStyle({}), "illustration")
    TestRunner:assertEqual(BookSettings.globalImageStyle({ image_gen_style = "woodcut" }), "woodcut")
    TestRunner:assertEqual(BookSettings.globalImageStyle({ image_gen_style = "bogus" }), "illustration")
    TestRunner:assertEqual(BookSettings.globalImageStyle({ image_gen_style = "custom", image_gen_style_custom = "a poster" }), "custom")
    TestRunner:assertEqual(BookSettings.globalImageStyle({ image_gen_style = "custom", image_gen_style_custom = "  " }),
        "illustration", "Custom with no words is the default, as the prompt reads it")
end)
TestRunner:test("the labels: a listed style's name, the global Custom with its words, own words cut short", function()
    TestRunner:assertEqual(BookSettings.imageStyleLabel("woodcut"), "Woodcut")
    TestRunner:assertEqual(BookSettings.imageStyleLabel(nil, {}), "Book illustration")
    TestRunner:assertEqual(BookSettings.imageStyleLabel("custom", { image_gen_style_custom = "a poster" }), "Custom (a poster)")
    TestRunner:assertEqual(BookSettings.imageStyleLabel("an etching"), "an etching")
    local long = BookSettings.imageStyleLabel("a 1970s science-fiction paperback painting")
    TestRunner:assertEqual(long:sub(-3), "…", "a long one is cut: " .. long)
    TestRunner:assertEqual(long:sub(1, 7), "a 1970s")
    -- the Book Settings row
    TestRunner:assertEqual(BookSettings.imageStyleRowLabel(makeDocSettings({}), {}), "Follow global (Book illustration)")
    TestRunner:assertEqual(BookSettings.imageStyleRowLabel(makeDocSettings({}), { image_gen_style = "woodcut" }),
        "Follow global (Woodcut)")
    TestRunner:assertEqual(BookSettings.imageStyleRowLabel(makeDocSettings({}), nil), "Follow global (Book illustration)",
        "no features: the default")
    TestRunner:assertEqual(BookSettings.imageStyleRowLabel(makeDocSettings({}),
        { image_gen_style = "custom", image_gen_style_custom = "a poster" }), "Follow global (Custom (a poster))")
    TestRunner:assertEqual(BookSettings.imageStyleRowLabel(makeDocSettings({ [KIS] = "film" }), {}), "Film still")
    TestRunner:assertEqual(BookSettings.imageStyleRowLabel(makeDocSettings({ [KIS] = "an etching" }), {}), "an etching")
end)
TestRunner:test("a group can hold one: its key, its name and its value's words", function()
    local GroupSettings = require("koassistant.books.group_settings")
    local found = false
    for _i, key in ipairs(GroupSettings.keys()) do
        if key == KIS then found = true end
    end
    TestRunner:assertEqual(found, true, "the image style is one of a group's settings")
    TestRunner:assertEqual(GroupSettings.keyLabel(KIS), "Image style")
    TestRunner:assertEqual(GroupSettings.valueLabel(KIS, "woodcut", {}), "Woodcut")
    TestRunner:assertEqual(GroupSettings.valueLabel(KIS, "an etching", {}), "an etching")
    TestRunner:assertEqual(GroupSettings.valueLabel(KIS, nil, {}), "not set")
end)

-- Every picker and box the flow shows, in order (the mock widgets return their spec)
local function withStyleDialogs(fn)
    local BD, ID = package.loaded["ui/widget/buttondialog"], package.loaded["ui/widget/inputdialog"]
    local bd_new, id_new = BD.new, ID.new
    local seen = { pickers = {}, boxes = {} }
    BD.new = function(_self, o) seen.pickers[#seen.pickers + 1] = o; return o end
    ID.new = function(_self, o)
        o.typed = o.input
        function o:getInputText() return self.typed end
        function o:onShowKeyboard() end
        seen.boxes[#seen.boxes + 1] = o
        return o
    end
    local ok, err = pcall(fn, seen)
    BD.new, ID.new = bd_new, id_new
    if not ok then error(err, 0) end
end
local function rowTexts(dialog)
    local out = {}
    for _i, row in ipairs(dialog.buttons) do
        local cells = {}
        for _j, btn in ipairs(row) do cells[#cells + 1] = require("ui_recorder").words(btn) end
        out[#out + 1] = table.concat(cells, " | ")
    end
    return out
end

TestRunner:test("the picker's book tab: Follow global, every listed style, Custom…; a pick is the book's", function()
    withStyleDialogs(function(seen)
        local ds = presetDs({})
        local plugin = presetPlugin({ image_gen_style = "watercolor" })
        local closed = 0
        local opts = { doc_settings = ds, plugin = plugin, target_override = "book",
            on_close = function() closed = closed + 1 end }
        BookSettings.showImageStylePicker(opts)
        local dialog = seen.pickers[#seen.pickers]
        TestRunner:assertEqual(dialog.title, "Image style")
        local texts = rowTexts(dialog)
        TestRunner:assertEqual(texts[1], "[For this book] | Global", "the tabs every per-book setting has")
        TestRunner:assertEqual(texts[2], "● Follow global (Watercolor)")
        TestRunner:assertEqual(texts[3], "○ Book illustration")
        TestRunner:assertEqual(texts[1 + #StyleWriter.STYLES], "○ Comic", "every listed style, in the list's order")
        TestRunner:assertEqual(texts[2 + #StyleWriter.STYLES], "○ None, just the words", "None by its longer name")
        TestRunner:assertEqual(texts[3 + #StyleWriter.STYLES], "○ Custom…")
        TestRunner:assertEqual(texts[#texts], "Close")
        TestRunner:assertEqual(#texts, 4 + #StyleWriter.STYLES, "nothing else")

        tapRow(dialog, "Woodcut")
        TestRunner:assertEqual(ds._data[KIS], "woodcut", "a listed style is stored by its value")
        TestRunner:assertEqual(closed, 1, "and the picker hands back to whoever opened it")
        TestRunner:assertEqual(plugin.features().image_gen_style, "watercolor", "the Style setting is not touched")

        BookSettings.showImageStylePicker(opts)
        texts = rowTexts(seen.pickers[#seen.pickers])
        TestRunner:assertEqual(texts[2], "○ Follow global (Watercolor)")
        TestRunner:assertEqual(texts[7], "● Woodcut", "the book's pick is the dotted row")

        -- Custom…: the reader's own words, typed in a box
        tapRow(seen.pickers[#seen.pickers], "Custom…")
        local box = seen.boxes[#seen.boxes]
        TestRunner:assertEqual(box.title, "Custom style (this book)")
        TestRunner:assertEqual(box.input, "", "nothing typed yet")
        box.typed = "  an etching,\n fine lines "
        box.buttons[1][2].callback()
        TestRunner:assertEqual(ds._data[KIS], "an etching, fine lines", "one line, trimmed")
        TestRunner:assertEqual(closed, 2)

        BookSettings.showImageStylePicker(opts)
        dialog = seen.pickers[#seen.pickers]
        texts = rowTexts(dialog)
        TestRunner:assertEqual(texts[3 + #StyleWriter.STYLES], "● Custom (an etching, fine lines)")
        for i = 3, 2 + #StyleWriter.STYLES do
            TestRunner:assertEqual(texts[i]:sub(1, #"○ "), "○ ", "no listed style is dotted: " .. texts[i])
        end
        -- the box opens with the words; Cancel comes back to the list and changes nothing
        local before = #seen.pickers
        tapRow(dialog, "Custom (an etching")
        box = seen.boxes[#seen.boxes]
        TestRunner:assertEqual(box.input, "an etching, fine lines")
        box.buttons[1][1].callback()
        TestRunner:assertEqual(#seen.pickers, before + 1, "the list again")
        TestRunner:assertEqual(rowTexts(seen.pickers[#seen.pickers])[1], "[For this book] | Global", "on the same tab")
        TestRunner:assertEqual(ds._data[KIS], "an etching, fine lines")
        TestRunner:assertEqual(closed, 2)
        -- an emptied box saved is a Cancel: Follow global is the row for that
        tapRow(seen.pickers[#seen.pickers], "Custom (an etching")
        box = seen.boxes[#seen.boxes]
        box.typed = "   "
        box.buttons[1][2].callback()
        TestRunner:assertEqual(ds._data[KIS], "an etching, fine lines")

        tapRow(seen.pickers[#seen.pickers], "Follow global")
        TestRunner:assertNil(ds._data[KIS], "back to following the Style setting")
    end)
end)

TestRunner:test("the picker's Global tab is the Style setting; it opens there for a book with no style", function()
    withStyleDialogs(function(seen)
        local ds = presetDs({})
        local plugin = presetPlugin({ image_gen_style = "watercolor" })
        local opts = { doc_settings = ds, plugin = plugin }
        BookSettings.showImageStylePicker(opts)
        local dialog = seen.pickers[#seen.pickers]
        local texts = rowTexts(dialog)
        TestRunner:assertEqual(texts[1], "For this book | [Global]", "no style of its own: the Global tab, as before the book had one")
        TestRunner:assertEqual(texts[3], "● Watercolor")
        tapRow(dialog, "Ink drawing")
        TestRunner:assertEqual(plugin.features().image_gen_style, "ink")
        TestRunner:assertNil(ds._data[KIS], "the book still follows")

        BookSettings.showImageStylePicker(opts)
        tapRow(seen.pickers[#seen.pickers], "Custom…")
        local box = seen.boxes[#seen.boxes]
        TestRunner:assertEqual(box.title, "Custom style")
        box.typed = "a 1920s travel poster"
        box.buttons[1][2].callback()
        TestRunner:assertEqual(plugin.features().image_gen_style, "custom")
        TestRunner:assertEqual(plugin.features().image_gen_style_custom, "a 1920s travel poster")
        BookSettings.showImageStylePicker(opts)
        texts = rowTexts(seen.pickers[#seen.pickers])
        TestRunner:assertEqual(texts[2 + #StyleWriter.STYLES], "● Custom (a 1920s travel poster)")

        -- a book with a style of its own opens on its tab, and names what it follows
        ds._data[KIS] = "film"
        BookSettings.showImageStylePicker(opts)
        texts = rowTexts(seen.pickers[#seen.pickers])
        TestRunner:assertEqual(texts[1], "[For this book] | Global")
        TestRunner:assertEqual(texts[2], "○ Follow global (Custom (a 1920s travel poster))")

        -- no book in scope: the setting's list alone, no tabs
        BookSettings.showImageStylePicker({ plugin = plugin })
        texts = rowTexts(seen.pickers[#seen.pickers])
        TestRunner:assertEqual(texts[1], "○ Book illustration", "no tab row")
    end)
end)

TestRunner:test("a group's picker: Not set, the styles, Custom… for the group", function()
    withStyleDialogs(function(seen)
        local ds = presetDs({})
        local plugin = presetPlugin({})
        BookSettings.showImageStylePicker({ doc_settings = ds, plugin = plugin, scope = "group", target_override = "book" })
        local dialog = seen.pickers[#seen.pickers]
        local texts = rowTexts(dialog)
        TestRunner:assertEqual(texts[1], "[For this group] | Global")
        TestRunner:assertEqual(texts[2], "● Not set (books follow global: Book illustration)")
        tapRow(dialog, "Custom…")
        local box = seen.boxes[#seen.boxes]
        TestRunner:assertEqual(box.title, "Custom style (this group)")
        box.typed = "an etching"
        box.buttons[1][2].callback()
        TestRunner:assertEqual(ds._data[KIS], "an etching")
        BookSettings.showImageStylePicker({ doc_settings = ds, plugin = plugin, scope = "group", target_override = "book" })
        texts = rowTexts(seen.pickers[#seen.pickers])
        TestRunner:assertEqual(texts[3 + #StyleWriter.STYLES], "● Custom (an etching)")
    end)
end)

TestRunner:suite("Image layout (a book's or a group's own, beside the style; B882)")

local KIL = BookSettings.KEY_IMAGE_LAYOUT

TestRunner:test("getImageLayout: a listed layout's value, nil for anything else", function()
    TestRunner:assertEqual(KIL, "koassistant_book_image_layout", "the key string")
    TestRunner:assertNil(BookSettings.getImageLayout(nil))
    TestRunner:assertNil(BookSettings.getImageLayout(makeDocSettings({})))
    for _i, l in ipairs(StyleWriter.LAYOUTS) do
        TestRunner:assertEqual(BookSettings.getImageLayout(makeDocSettings({ [KIL] = l.value })), l.value)
    end
    TestRunner:assertNil(BookSettings.getImageLayout(makeDocSettings({ [KIL] = "a triptych" })), "only a listed layout")
    TestRunner:assertNil(BookSettings.getImageLayout(makeDocSettings({ [KIL] = true })))
end)
TestRunner:test("a style stored while Storyboard and Map were styles reads as that layout, and as no style", function()
    for _i, old in ipairs({ "storyboard", "map" }) do
        local ds = makeDocSettings({ [KIS] = old })
        TestRunner:assertEqual(BookSettings.getImageLayout(ds), old, old .. " is the book's layout")
        TestRunner:assertNil(BookSettings.getImageStyle(ds), old .. " is no look of the book's own")
        TestRunner:assertNil(BookSettings.imageStyleOf(ds), "so its pictures follow the Style setting")
    end
    TestRunner:assertEqual(BookSettings.getImageLayout(makeDocSettings({ [KIS] = "storyboard", [KIL] = "scene" })), "scene",
        "a layout picked since wins over the older value")
    TestRunner:assertNil(BookSettings.getImageLayout(makeDocSettings({ [KIS] = "woodcut" })), "a look is no layout")
    TestRunner:assertNil(BookSettings.getImageLayout(makeDocSettings({ [KIS] = "scene" })),
        "the default layout's value was never a style: typed words stay the reader's style")
    TestRunner:assertEqual(BookSettings.getImageStyle(makeDocSettings({ [KIS] = "scene" })), "scene")
    -- the rows say it the same way
    TestRunner:assertEqual(BookSettings.imageStyleRowLabel(makeDocSettings({ [KIS] = "map" }), { image_gen_style = "ink" }),
        "Follow global (Ink drawing)")
    TestRunner:assertEqual(BookSettings.imageLayoutRowLabel(makeDocSettings({ [KIS] = "map" }), {}), "Map or diagram")
    TestRunner:assertEqual(BookSettings.imageStyleLabel("storyboard", { image_gen_style = "ink" }), "Ink drawing",
        "a group's older value in a Follow group row names the look it really gives")
end)
TestRunner:test("the image layout is a per-book key: counted, and removed by the reset", function()
    local found = false
    for _i, key in ipairs(BookSettings.SIDECAR_KEYS) do
        if key == KIL then found = true end
    end
    TestRunner:assertEqual(found, true, "koassistant_book_image_layout missing from SIDECAR_KEYS")
    local ds = makeMutableDocSettings({ [KIL] = "map" })
    TestRunner:assertEqual(BookSettings.countCustomized(ds), 1, "counted as customized")
    BookSettings.resetBook(ds)
    TestRunner:assertNil(BookSettings.getImageLayout(ds), "the reset removes it")
end)
TestRunner:test("globalImageLayout and the labels", function()
    TestRunner:assertEqual(BookSettings.globalImageLayout(nil), "scene")
    TestRunner:assertEqual(BookSettings.globalImageLayout({}), "scene")
    TestRunner:assertEqual(BookSettings.globalImageLayout({ image_gen_layout = "map" }), "map")
    TestRunner:assertEqual(BookSettings.globalImageLayout({ image_gen_layout = "bogus" }), "scene")
    TestRunner:assertEqual(BookSettings.imageLayoutLabel("storyboard"), "Storyboard")
    TestRunner:assertEqual(BookSettings.imageLayoutLabel(nil), "One scene")
    TestRunner:assertEqual(BookSettings.imageLayoutRowLabel(makeDocSettings({}), {}), "Follow global (One scene)")
    TestRunner:assertEqual(BookSettings.imageLayoutRowLabel(makeDocSettings({}), { image_gen_layout = "storyboard" }),
        "Follow global (Storyboard)")
    TestRunner:assertEqual(BookSettings.imageLayoutRowLabel(makeDocSettings({}), nil), "Follow global (One scene)")
    TestRunner:assertEqual(BookSettings.imageLayoutRowLabel(makeDocSettings({ [KIL] = "map" }), {}), "Map or diagram")
end)
TestRunner:test("a group can hold a layout: its key, its name and its value's words", function()
    local GroupSettings = require("koassistant.books.group_settings")
    local found = false
    for _i, key in ipairs(GroupSettings.keys()) do
        if key == KIL then found = true end
    end
    TestRunner:assertEqual(found, true, "the image layout is one of a group's settings")
    TestRunner:assertEqual(GroupSettings.keyLabel(KIL), "Image layout")
    TestRunner:assertEqual(GroupSettings.valueLabel(KIL, "map", {}), "Map or diagram")
    TestRunner:assertEqual(GroupSettings.valueLabel(KIL, nil, {}), "not set")
    -- a group's older style: its rows read it as the layout it stood for
    local facade = makeDocSettings({ [KIS] = "storyboard" })
    TestRunner:assertEqual(GroupSettings.valueLabel(KIS, "storyboard", {}, facade), "not set")
    TestRunner:assertEqual(GroupSettings.valueLabel(KIL, nil, {}, facade), "Storyboard")
end)
TestRunner:test("the layout picker's book tab: Follow global and the three layouts; a pick is the book's", function()
    withStyleDialogs(function(seen)
        local ds = presetDs({})
        local plugin = presetPlugin({ image_gen_layout = "storyboard" })
        local closed = 0
        local opts = { doc_settings = ds, plugin = plugin, target_override = "book",
            on_close = function() closed = closed + 1 end }
        BookSettings.showImageLayoutPicker(opts)
        local dialog = seen.pickers[#seen.pickers]
        TestRunner:assertEqual(dialog.title, "Image layout")
        local texts = rowTexts(dialog)
        TestRunner:assertEqual(texts[1], "[For this book] | Global")
        TestRunner:assertEqual(texts[2], "● Follow global (Storyboard)")
        TestRunner:assertEqual(texts[3], "○ One scene")
        TestRunner:assertEqual(texts[4], "○ Storyboard")
        TestRunner:assertEqual(texts[5], "○ Map or diagram")
        TestRunner:assertEqual(texts[6], "Close")
        TestRunner:assertEqual(#texts, 6, "nothing else: a layout is never typed")

        tapRow(dialog, "Map or diagram")
        TestRunner:assertEqual(ds._data[KIL], "map", "stored by its value")
        TestRunner:assertEqual(closed, 1)
        TestRunner:assertEqual(plugin.features().image_gen_layout, "storyboard", "the Layout setting is not touched")
        TestRunner:assertNil(ds._data[KIS], "nor the book's style")

        BookSettings.showImageLayoutPicker(opts)
        texts = rowTexts(seen.pickers[#seen.pickers])
        TestRunner:assertEqual(texts[2], "○ Follow global (Storyboard)")
        TestRunner:assertEqual(texts[5], "● Map or diagram")
        tapRow(seen.pickers[#seen.pickers], "Follow global")
        TestRunner:assertNil(ds._data[KIL], "back to following the Layout setting")
    end)
end)
TestRunner:test("the layout picker's Global tab is the Layout setting", function()
    withStyleDialogs(function(seen)
        local ds = presetDs({})
        local plugin = presetPlugin({})
        BookSettings.showImageLayoutPicker({ doc_settings = ds, plugin = plugin })
        local dialog = seen.pickers[#seen.pickers]
        local texts = rowTexts(dialog)
        TestRunner:assertEqual(texts[1], "For this book | [Global]", "no layout of its own: the Global tab")
        TestRunner:assertEqual(texts[2], "● One scene", "One scene until one is picked")
        tapRow(dialog, "Storyboard")
        TestRunner:assertEqual(plugin.features().image_gen_layout, "storyboard")
        TestRunner:assertNil(ds._data[KIL], "the book still follows")
        -- no book in scope: the setting's list alone
        BookSettings.showImageLayoutPicker({ plugin = plugin })
        texts = rowTexts(seen.pickers[#seen.pickers])
        TestRunner:assertEqual(texts[1], "○ One scene", "no tab row")
        TestRunner:assertEqual(texts[2], "● Storyboard")
    end)
end)
TestRunner:test("a pick in either list, with an older Storyboard style stored: the other choice is kept", function()
    withStyleDialogs(function(seen)
        -- the style list: its Follow global row is the marked one, and a pick keeps the layout
        local ds = presetDs({ [KIS] = "storyboard" })
        local plugin = presetPlugin({})
        local opts = { doc_settings = ds, plugin = plugin, target_override = "book" }
        BookSettings.showImageStylePicker(opts)
        local texts = rowTexts(seen.pickers[#seen.pickers])
        TestRunner:assertEqual(texts[2], "● Follow global (Book illustration)", "the older value is no style of the book's")
        tapRow(seen.pickers[#seen.pickers], "Watercolor")
        TestRunner:assertEqual(ds._data[KIS], "watercolor")
        TestRunner:assertEqual(ds._data[KIL], "storyboard", "the layout the older value stood for is written first")
        TestRunner:assertEqual(BookSettings.getImageLayout(ds), "storyboard")

        -- the same through Custom…
        ds = presetDs({ [KIS] = "map" })
        opts.doc_settings = ds
        BookSettings.showImageStylePicker(opts)
        tapRow(seen.pickers[#seen.pickers], "Custom…")
        local box = seen.boxes[#seen.boxes]
        box.typed = "an etching"
        box.buttons[1][2].callback()
        TestRunner:assertEqual(ds._data[KIS], "an etching")
        TestRunner:assertEqual(ds._data[KIL], "map")

        -- the layout list: the older value is its marked row; Follow global clears it for good
        ds = presetDs({ [KIS] = "storyboard" })
        opts.doc_settings = ds
        BookSettings.showImageLayoutPicker(opts)
        texts = rowTexts(seen.pickers[#seen.pickers])
        TestRunner:assertEqual(texts[1], "[For this book] | Global")
        TestRunner:assertEqual(texts[2], "○ Follow global (One scene)", "one marked row: the book has a layout")
        TestRunner:assertEqual(texts[4], "● Storyboard")
        tapRow(seen.pickers[#seen.pickers], "Follow global")
        TestRunner:assertNil(ds._data[KIL])
        TestRunner:assertNil(ds._data[KIS], "or the book would keep the storyboard")
        TestRunner:assertNil(BookSettings.getImageLayout(ds))

        -- another layout picked: its own key decides from then on
        ds = presetDs({ [KIS] = "storyboard" })
        opts.doc_settings = ds
        BookSettings.showImageLayoutPicker(opts)
        tapRow(seen.pickers[#seen.pickers], "○ One scene")
        TestRunner:assertEqual(ds._data[KIL], "scene")
        TestRunner:assertEqual(BookSettings.getImageLayout(ds), "scene")
        TestRunner:assertNil(BookSettings.getImageStyle(ds))
    end)
end)
TestRunner:test("a book that follows a group's older Storyboard style: one marked row, and each pick does what it says", function()
    withStyleDialogs(function(seen)
        -- the book holds a follow-group mark under the style; the group's value is the older "storyboard"
        local function following()
            local ds = presetDs({ [KIS] = { follows = "g1" } })
            function ds:readRaw(k) return self._data[k] end
            function ds:readSetting(k)
                local v = self._data[k]
                if type(v) == "table" then return k == KIS and "storyboard" or nil end
                return v
            end
            return ds
        end
        local ds = following()
        TestRunner:assertEqual(BookSettings.getImageLayout(ds), "storyboard", "the group's older value is the book's layout")
        TestRunner:assertNil(BookSettings.getImageStyle(ds))
        local opts = { doc_settings = ds, plugin = presetPlugin({}), target_override = "book" }
        BookSettings.showImageLayoutPicker(opts)
        local texts = rowTexts(seen.pickers[#seen.pickers])
        TestRunner:assertEqual(texts[2], "○ Follow global (One scene)")
        TestRunner:assertEqual(texts[4], "● Storyboard")
        -- Follow global: the book stops following the group's older value, or it would keep the storyboard
        tapRow(seen.pickers[#seen.pickers], "Follow global")
        TestRunner:assertNil(ds._data[KIS])
        TestRunner:assertNil(ds._data[KIL])
        TestRunner:assertNil(BookSettings.getImageLayout(ds))
        -- a look picked instead: the layout the book had is kept as its own
        ds = following()
        BookSettings.writeImageStyle(ds, "ink")
        TestRunner:assertEqual(ds._data[KIS], "ink")
        TestRunner:assertEqual(ds._data[KIL], "storyboard")
        -- a layout of its own already: a look is written alone
        ds = following()
        ds._data[KIL] = "map"
        BookSettings.writeImageStyle(ds, "ink")
        TestRunner:assertEqual(ds._data[KIL], "map")
    end)
end)
TestRunner:test("a group with an older Storyboard style: a style pick asks once about both", function()
    local ds = presetDs({ [KIS] = "storyboard" })
    local asked = {}
    function ds:saveSettings(values, label)
        for k, v in pairs(values) do self._data[k] = v end
        asked[#asked + 1] = label
    end
    BookSettings.writeImageStyle(ds, "ink")
    TestRunner:assertEqual(ds._data[KIS], "ink")
    TestRunner:assertEqual(ds._data[KIL], "storyboard")
    TestRunner:assertEqual(#asked, 1, "one write of the two, so one question")
    TestRunner:assertEqual(asked[1], "the image style and layout")
    -- nothing older stored: the plain write
    ds = presetDs({ [KIS] = "woodcut" })
    function ds:saveSettings() error("not for one value") end
    BookSettings.writeImageStyle(ds, "ink")
    TestRunner:assertEqual(ds._data[KIS], "ink")
    TestRunner:assertNil(ds._data[KIL])
end)

TestRunner:suite("Read Pages as Images (B1039)")
local KPH = BookSettings.KEY_PAGE_HOLD
TestRunner:test("the book's own choice, else the one for all books; off until somebody picks", function()
    local function resolved(own, global)
        local value, layer = BookSettings.resolvePageHold(own ~= nil and makeDocSettings({ [KPH] = own }) or nil, global)
        return value .. " " .. layer
    end
    TestRunner:assertEqual(KPH, "koassistant_book_page_hold", "the key string")
    TestRunner:assertEqual(resolved(nil, nil), "off global")
    TestRunner:assertEqual(resolved(nil, {}), "off global")
    TestRunner:assertEqual(resolved(nil, { page_hold = "no_text" }), "no_text global")
    TestRunner:assertEqual(resolved("always", { page_hold = "no_text" }), "always book")
    TestRunner:assertEqual(resolved("off", { page_hold = "always" }), "off book", "a book can be left out of it")
    -- what is no choice of ours counts as none
    TestRunner:assertEqual(resolved(true, { page_hold = "no_text" }), "no_text global")
    TestRunner:assertEqual(resolved("sometimes", { page_hold = true }), "off global")
end)
TestRunner:test("its row says the book's choice, or the one it follows", function()
    TestRunner:assertEqual(BookSettings.pageHoldRowLabel(makeDocSettings({}), {}), "Follow global (Off)")
    TestRunner:assertEqual(BookSettings.pageHoldRowLabel(makeDocSettings({}), { page_hold = "no_text" }),
        "Follow global (Pages without text)")
    TestRunner:assertEqual(BookSettings.pageHoldRowLabel(makeDocSettings({ [KPH] = "always" }), {}), "Every page")
    local ds = makeMutableDocSettings({ [KPH] = "no_text" })
    TestRunner:assertEqual(BookSettings.countCustomized(ds), 1, "counted as customized")
    BookSettings.resetBook(ds)
    TestRunner:assertEqual(BookSettings.resolvePageHold(ds, nil), "off", "the reset removes it")
end)
-- a book whose value comes from `layer` ("group", "folder"), as its store says it
local function givenBy(layer, source, value)
    return {
        readSetting = function(_self, key) return key == KPH and value or nil end,
        readRaw = function() return nil end,
        lookup = function(_self, key) if key == KPH then return value, layer, source end end,
    }
end
TestRunner:test("a group's or a folder's choice counts for its books, before the one for all (B108)", function()
    local value, layer, source = BookSettings.resolvePageHold(givenBy("folder", "/books/Scans", "no_text"), { page_hold = "always" })
    TestRunner:assertEqual(value .. " " .. layer .. " " .. source, "no_text folder /books/Scans")
    TestRunner:assertEqual(BookSettings.pageHoldRowLabel(givenBy("folder", "/books/Scans", "no_text"), {}),
        "Follow folder Scans (Pages without text)")
    local BookGroups = require("koassistant.books.book_groups")
    local saved = BookGroups.byId
    BookGroups.byId = function(id) return { id = id, name = "Comics", books = {} } end
    local ok, label = pcall(BookSettings.pageHoldRowLabel, givenBy("group", "g1", "off"), { page_hold = "always" })
    BookGroups.byId = saved
    TestRunner:assertEqual(ok and label, "Follow group Comics (Off)", "off for a group while it is on for all")
end)
TestRunner:test("a group and a folder can hold it: its key, its name and its value's words", function()
    local GroupSettings = require("koassistant.books.group_settings")
    local found = false
    for _i, key in ipairs(GroupSettings.keys()) do found = found or key == KPH end
    TestRunner:assertEqual(found, true)
    TestRunner:assertEqual(GroupSettings.keyLabel(KPH), "Read pages as images")
    TestRunner:assertEqual(GroupSettings.valueLabel(KPH, "always", {}), "Every page")
    TestRunner:assertEqual(GroupSettings.valueLabel(KPH, nil, {}), "not set")
end)
TestRunner:test("its list, for the book and for all: turned on, KOReader's own setting is asked about before the list goes back", function()
    withStyleDialogs(function(seen)
        local ds = presetDs({})
        local plugin, order = presetPlugin({}), {}
        function plugin.warnIfLongPressBlocks(_self, kind, after)
            order[#order + 1] = "asked " .. kind
            after()
        end
        local opts = { doc_settings = ds, plugin = plugin, target_override = "book",
            on_close = function() order[#order + 1] = "back" end }
        local function open() BookSettings.showPageHoldPicker(opts) return seen.pickers[#seen.pickers] end
        local dialog = open()
        TestRunner:assertEqual(dialog.title:match("^(.-)\n"), "Read Pages as Images")
        TestRunner:assertEqual(table.concat(rowTexts(dialog), " / "),
            "[For this book] | Global / ● Follow global (Off) / ○ Off / ○ Pages without text / ○ Every page / Close")
        tapRow(dialog, "Pages without text")
        TestRunner:assertEqual(ds._data[KPH], "no_text")
        TestRunner:assertEqual(table.concat(order, ", "), "asked page, back")
        TestRunner:assertNil(plugin.features().page_hold, "the choice for all books is as it was")
        -- off, following again and a look: nothing to ask
        order = {}
        tapRow(open(), "○ Off")
        TestRunner:assertEqual(ds._data[KPH], "off")
        tapRow(open(), "Follow global")
        TestRunner:assertNil(ds._data[KPH])
        tapRow(open(), "Close")
        TestRunner:assertEqual(table.concat(order, ", "), "back, back, back")
        -- the other tab: for all books, with the same question
        order = {}
        tapRow(open(), "Global")
        tapRow(seen.pickers[#seen.pickers], "Every page")
        TestRunner:assertEqual(plugin.features().page_hold, "always")
        TestRunner:assertNil(ds._data[KPH])
        TestRunner:assertEqual(table.concat(order, ", "), "asked page, back")
    end)
end)
TestRunner:test("Book Settings has its row for a book of fixed pages, and none for one whose text flows", function()
    local SDS = require("koassistant.storage.doc_settings")
    local saved_resolve = SDS.resolve
    local ds = presetDs({ [KPH] = "no_text" })
    SDS.resolve = function() return ds end
    local ok, err = pcall(withStyleDialogs, function(seen)
        local function rowOf(info)
            local ui = { document = { file = "/b/some.book", info = info } }
            BookSettings.show({ plugin = presetPlugin({ page_hold = "always" }), ui = ui })
            for _i, text in ipairs(rowTexts(seen.pickers[#seen.pickers])) do
                if text:find("Read pages as images", 1, true) then return text end
            end
            return "none"
        end
        TestRunner:assertEqual(rowOf({ has_pages = true }), "Read pages as images: Pages without text")
        TestRunner:assertEqual(rowOf({}), "none")
        ds._data[KPH] = nil
        TestRunner:assertEqual(rowOf({ has_pages = true }), "Read pages as images: Follow global (Every page)")
        tapRow(seen.pickers[#seen.pickers], "Read pages as images")
        TestRunner:assertEqual(rowTexts(seen.pickers[#seen.pickers])[1], "[For this book] | Global", "its list, on the book's tab")
    end)
    SDS.resolve = saved_resolve
    if not ok then error(err, 0) end
end)

print(string.format("  Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
print(string.rep("-", 50))


return TestRunner.failed == 0
