--[[
Unit tests: Answer in the Book's Language (Settings → AI Language Settings), the
automatic half of issue #2.

With the setting on, a request about a book whose text is in one of Your
Languages is answered in that language, as if the book's AI response language
were set to it. Checked here:

- Languages.fromBookLanguage / findBookLanguageIn: codes with and without a
  region, three-letter codes, names and native names, variants (Chinese,
  Norwegian, Portuguese), "und" and typed text that names no single language
- BookSettings.responseLanguageFor: the precedence (the book's or group's own
  AI response language, then the book's language, then the global primary),
  only Your Languages count, off by default, the book's language read lazily
- BookSettings.bookLanguage: a picked Book text language wins over the
  metadata, Off and From metadata both fall to the metadata, the open book
  read live, another book read from its sidecar's doc_props
- BookSettings.applyResponseLanguageOverride: the instruction's primary,
  {response_language}, no book = untouched, the group's override
- The real request bake (Dialogs._buildUnifiedRequestConfig): the system
  instruction of a highlight request on the open book; a general request
  is untouched; translation and dictionary targets do not move

Run: lua tests/unit/test_book_language_answers.lua  (or lua tests/run_tests.lua --unit)
]]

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
package.loaded["ui/widget/buttondialog"] = package.loaded["ui/widget/buttondialog"] or {}

-- Books "on disk" for the request bake: path -> the DocSettings data KOReader keeps
local SIDECARS = {}
local saved_docsettings = package.loaded["docsettings"]
package.loaded["docsettings"] = {
    open = function(_self, path)
        local data = SIDECARS[path] or {}
        return { data = {}, readSetting = function(_s, k) return data[k] end }
    end,
    findCustomMetadataFile = function() return nil end,
}

local Languages = require("koassistant.core.languages")
local BookSettings = require("koassistant.books.book_settings")
local BookStore = require("koassistant.storage.book_store")
local SystemPrompts = require("koassistant.prompts.system_prompts")
local MessageBuilder = require("koassistant.request.message_builder")
local TestRunner = require("test_runner"):new()

print("Running: test_book_language_answers")
print("")

local KRL = BookSettings.KEY_RESPONSE_LANG
local KTL = BookSettings.KEY_TEXT_LANG

local function fakeDS(map)
    return { readSetting = function(_self, k) return map[k] end }
end

local function list(t) return table.concat(t, "|") end

-- ── Normalizing a recorded language ─────────────────────────────────────────

print("  [fromBookLanguage]")

TestRunner:test("two-letter codes, with and without a region, in either spelling", function()
    TestRunner:assertEqual(list(Languages.fromBookLanguage("de")), "German")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("de-DE")), "German")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("de_DE")), "German")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("EN-us")), "English", "case aside")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("  fr  ")), "French", "trimmed")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("sr-Latn")), "Serbian", "a script subtag")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("de-1901")), "German", "KOReader's hyphenation variant")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("et")), "Estonian", "a language that is no KOReader UI locale")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("la")), "Latin", "a classical language")
end)

TestRunner:test("three-letter codes, bibliographic and terminological", function()
    TestRunner:assertEqual(list(Languages.fromBookLanguage("eng")), "English")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("ger")), "German")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("deu")), "German")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("fre")), "French")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("grc")), "Ancient Greek")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("epo")), "Esperanto", "a fallback language")
end)

TestRunner:test("names: an id, a native name, a fallback name", function()
    TestRunner:assertEqual(list(Languages.fromBookLanguage("English")), "English")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("german")), "German")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("Deutsch")), "German")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("Français")), "French")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("Esperanto")), "Esperanto")
end)

TestRunner:test("variants: every one a candidate, the named one first", function()
    TestRunner:assertEqual(list(Languages.fromBookLanguage("zh")), "Chinese (Simplified)|Chinese (Traditional)")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("zh-TW")), "Chinese (Traditional)|Chinese (Simplified)")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("zh-Hant-HK")), "Chinese (Traditional)|Chinese (Simplified)")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("zh_CN")), "Chinese (Simplified)|Chinese (Traditional)")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("Chinese")), "Chinese (Simplified)|Chinese (Traditional)")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("pt")), "Portuguese|Portuguese (Brazilian)")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("pt-BR")), "Portuguese (Brazilian)|Portuguese")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("por")), "Portuguese|Portuguese (Brazilian)")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("nb")), "Norwegian (Bokmål)|Norwegian (Nynorsk)")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("nn")), "Norwegian (Nynorsk)|Norwegian (Bokmål)")
    TestRunner:assertEqual(list(Languages.fromBookLanguage("no")), "Norwegian (Bokmål)|Norwegian (Nynorsk)")
end)

TestRunner:test("nothing for no language: nil, empty, und, mul, typed text, unknown codes", function()
    TestRunner:assertEqual(#Languages.fromBookLanguage(nil), 0, "nil")
    TestRunner:assertEqual(#Languages.fromBookLanguage(""), 0, "empty")
    TestRunner:assertEqual(#Languages.fromBookLanguage("  "), 0, "blank")
    TestRunner:assertEqual(#Languages.fromBookLanguage("und"), 0, "undetermined")
    TestRunner:assertEqual(#Languages.fromBookLanguage("mul"), 0, "multiple")
    TestRunner:assertEqual(#Languages.fromBookLanguage("German and Latin"), 0, "typed text naming two")
    TestRunner:assertEqual(#Languages.fromBookLanguage("xx"), 0, "an unknown code")
    TestRunner:assertEqual(#Languages.fromBookLanguage("de--"), 0, "a malformed tag")
    TestRunner:assertEqual(#Languages.fromBookLanguage(42), 0, "not a string")
end)

print("  [findBookLanguageIn]")

TestRunner:test("finds the reader's own entry, spelled as the reader spells it", function()
    TestRunner:assertEqual(Languages.findBookLanguageIn("de-DE", { "English", "German" }), "German")
    TestRunner:assertEqual(Languages.findBookLanguageIn("de", { "English", "Deutsch" }), "Deutsch", "a typed native name")
    TestRunner:assertEqual(Languages.findBookLanguageIn("he", { "English", "Hebrew" }), "Hebrew", "a custom language with a code")
    TestRunner:assertEqual(Languages.findBookLanguageIn("Klingon", { "English", "klingon" }), "klingon",
        "a typed language with no code: the same words")
end)

TestRunner:test("a variant the reader did not list falls to one they did", function()
    TestRunner:assertEqual(Languages.findBookLanguageIn("pt-PT", { "Portuguese (Brazilian)" }), "Portuguese (Brazilian)")
    TestRunner:assertEqual(Languages.findBookLanguageIn("pt-BR", { "Portuguese", "Portuguese (Brazilian)" }),
        "Portuguese (Brazilian)", "both listed: the book's own")
    TestRunner:assertEqual(Languages.findBookLanguageIn("zh", { "English", "Chinese (Traditional)" }), "Chinese (Traditional)")
end)

TestRunner:test("nothing when the language is not the reader's, or none", function()
    TestRunner:assertEqual(Languages.findBookLanguageIn("fr", { "English", "German" }), nil)
    TestRunner:assertEqual(Languages.findBookLanguageIn("und", { "English", "German" }), nil)
    TestRunner:assertEqual(Languages.findBookLanguageIn(nil, { "English" }), nil)
    TestRunner:assertEqual(Languages.findBookLanguageIn("de", nil), nil)
    TestRunner:assertEqual(Languages.findBookLanguageIn("el", { "Ancient Greek" }), nil, "Greek is not Ancient Greek")
end)

-- ── The precedence ──────────────────────────────────────────────────────────

print("  [responseLanguageFor]")

local OWN = { "English", "German", "French" }

TestRunner:test("off by default: nil and false both keep the global primary", function()
    TestRunner:assertEqual(BookSettings.responseLanguageFor(nil, nil, "de", OWN), nil, "never set")
    TestRunner:assertEqual(BookSettings.responseLanguageFor(nil, false, "de", OWN), nil, "off")
end)

TestRunner:test("on: the book's language when it is one of Your Languages", function()
    local lang, from_book = BookSettings.responseLanguageFor(nil, true, "de-DE", OWN)
    TestRunner:assertEqual(lang, "German")
    TestRunner:assertEqual(from_book, true, "decided by the book")
    TestRunner:assertEqual(BookSettings.responseLanguageFor(nil, true, "eng", OWN), "English")
    TestRunner:assertEqual(BookSettings.responseLanguageFor(nil, true, "Français", OWN), "French")
end)

TestRunner:test("only Your Languages count: an unlisted or Additional language keeps the primary", function()
    -- Additional Languages are a separate setting that is never passed here; a
    -- language only listed there is simply not among Your Languages.
    TestRunner:assertEqual(BookSettings.responseLanguageFor(nil, true, "es", OWN), nil, "Spanish, not listed")
    TestRunner:assertEqual(BookSettings.responseLanguageFor(nil, true, "la", OWN), nil, "Latin as an Additional Language")
end)

TestRunner:test("unknown, missing or unusable book language keeps the primary", function()
    TestRunner:assertEqual(BookSettings.responseLanguageFor(nil, true, nil, OWN), nil, "no metadata")
    TestRunner:assertEqual(BookSettings.responseLanguageFor(nil, true, "", OWN), nil, "empty")
    TestRunner:assertEqual(BookSettings.responseLanguageFor(nil, true, "und", OWN), nil, "undetermined")
    TestRunner:assertEqual(BookSettings.responseLanguageFor(nil, true, "German and Latin", OWN), nil, "typed text")
    TestRunner:assertEqual(BookSettings.responseLanguageFor(nil, true, "de", nil), nil, "no languages configured")
    TestRunner:assertEqual(BookSettings.responseLanguageFor(nil, true, "de", {}), nil, "an empty list")
end)

TestRunner:test("the book's own AI response language wins over the book's language", function()
    local lang, from_book = BookSettings.responseLanguageFor("Spanish", true, "de", OWN)
    TestRunner:assertEqual(lang, "Spanish", "the override")
    TestRunner:assertEqual(from_book, false, "not decided by the book")
    TestRunner:assertEqual(BookSettings.responseLanguageFor("Spanish", false, "de", OWN), "Spanish",
        "the override needs no setting")
    TestRunner:assertEqual(BookSettings.responseLanguageFor("", true, "de", OWN), "German", "an empty override follows")
end)

TestRunner:test("the old comma-string list is read too", function()
    TestRunner:assertEqual(BookSettings.responseLanguageFor(nil, true, "de", "English, German"), "German")
end)

TestRunner:test("the book's language is read only when it decides the answer", function()
    local calls = 0
    local function lazy() calls = calls + 1; return "de" end
    BookSettings.responseLanguageFor(nil, false, lazy, OWN)
    BookSettings.responseLanguageFor(nil, nil, lazy, OWN)
    BookSettings.responseLanguageFor("Spanish", true, lazy, OWN)
    TestRunner:assertEqual(calls, 0, "off, or overridden: never read")
    TestRunner:assertEqual(BookSettings.responseLanguageFor(nil, true, lazy, OWN), "German")
    TestRunner:assertEqual(calls, 1, "read once when on")
end)

-- ── The book's language ─────────────────────────────────────────────────────

print("  [bookLanguage]")

TestRunner:test("a Book text language the reader picked or typed is the book's language", function()
    local ds = fakeDS({ [KTL] = "French", doc_props = { language = "de" } })
    TestRunner:assertEqual(BookSettings.bookLanguage(ds, "/books/other.epub", nil), "French")
    ds = fakeDS({ [KTL] = "German and Latin", doc_props = { language = "de" } })
    TestRunner:assertEqual(BookSettings.bookLanguage(ds, "/books/other.epub", nil), "German and Latin", "typed, as typed")
end)

TestRunner:test("Off and From metadata both fall to what the book records (the switch is not read)", function()
    for _idx, v in ipairs({ "off", "metadata", "" }) do
        local ds = fakeDS({ [KTL] = v, doc_props = { language = "de" } })
        TestRunner:assertEqual(BookSettings.bookLanguage(ds, "/books/other.epub", nil), "de", "per-book " .. v)
    end
    TestRunner:assertEqual(BookSettings.bookLanguage(fakeDS({ doc_props = { language = "de" } }), "/books/other.epub", nil),
        "de", "nothing set")
end)

TestRunner:test("a book that is not open: its sidecar's doc_props, trimmed; none recorded = nil", function()
    TestRunner:assertEqual(BookSettings.bookLanguage(fakeDS({ doc_props = { language = " pt-BR " } }), "/b.epub", nil), "pt-BR")
    TestRunner:assertEqual(BookSettings.bookLanguage(fakeDS({ doc_props = { language = "" } }), "/b.epub", nil), nil)
    TestRunner:assertEqual(BookSettings.bookLanguage(fakeDS({ doc_props = {} }), "/b.epub", nil), nil)
    TestRunner:assertEqual(BookSettings.bookLanguage(fakeDS({}), "/b.epub", nil), nil, "never opened")
    TestRunner:assertEqual(BookSettings.bookLanguage(nil, "/b.epub", nil), nil, "no settings")
end)

TestRunner:test("the open book is read live: metadata, then the document, then Typography", function()
    local ui = { document = { file = "/books/open.epub" }, doc_props = { language = "de" } }
    local stale = fakeDS({ doc_props = { language = "fr" } })
    TestRunner:assertEqual(BookSettings.bookLanguage(stale, "/books/open.epub", ui), "de", "the live props")
    ui = { document = { file = "/books/open.epub" }, doc_props = { language = "und" },
        typography = { text_lang_tag = "en-US" } }
    TestRunner:assertEqual(BookSettings.bookLanguage(stale, "/books/open.epub", ui), "en-US",
        "und falls to the Typography language")
    TestRunner:assertEqual(BookSettings.bookLanguage(stale, "/books/another.epub", ui), "fr",
        "a book that is not the open one: its own sidecar")
end)

-- ── Folding it into the request's language fields ───────────────────────────

print("  [applyResponseLanguageOverride]")

local function fields(follow)
    return { interaction_languages = { "English", "German", "French" }, primary_language = "English",
        answer_in_book_language = follow }
end

TestRunner:test("on, a German book: German becomes the primary, the list keeps its order", function()
    local cfg = fields(true)
    local out = BookSettings.applyResponseLanguageOverride(cfg, fakeDS({}), "de")
    TestRunner:assertEqual(out.primary_language, "German")
    TestRunner:assertEqual(list(out.interaction_languages), "English|German|French", "same list")
    TestRunner:assertEqual(cfg.primary_language, "English", "the input is not changed")
    local instr = SystemPrompts.buildLanguageInstruction(out.interaction_languages, out.primary_language)
    TestRunner:assertTrue(instr:find("Always respond in German.", 1, true) ~= nil, "the instruction's primary")
    TestRunner:assertTrue(instr:find("The user understands: English, German, French.", 1, true) ~= nil,
        "the reader's languages as before")
    TestRunner:assertTrue(instr:find("writes their own question or comment in another language from this list", 1, true) ~= nil,
        "switching on the reader's own language is unchanged")
end)

TestRunner:test("off (the default): the same table back, whatever the book", function()
    local cfg = fields(nil)
    TestRunner:assertEqual(BookSettings.applyResponseLanguageOverride(cfg, fakeDS({}), "de"), cfg, "never set")
    cfg = fields(false)
    TestRunner:assertEqual(BookSettings.applyResponseLanguageOverride(cfg, fakeDS({}), "de"), cfg, "off")
end)

TestRunner:test("no book: untouched even when on", function()
    local cfg = fields(true)
    TestRunner:assertEqual(BookSettings.applyResponseLanguageOverride(cfg, nil, "de"), cfg)
    TestRunner:assertEqual(BookSettings.applyResponseLanguageOverride(cfg, fakeDS({}), nil), cfg,
        "a book whose language is not known")
end)

TestRunner:test("the book's own AI response language wins, prepended as before", function()
    local out = BookSettings.applyResponseLanguageOverride(fields(true), fakeDS({ [KRL] = "Spanish" }), "de")
    TestRunner:assertEqual(out.primary_language, "Spanish")
    TestRunner:assertEqual(list(out.interaction_languages), "Spanish|English|German|French")
end)

TestRunner:test("a group's AI response language wins the same way (it reaches readSetting as the book's)", function()
    -- A book that follows its group holds a marker; readSetting returns the
    -- group's value (BookStore's Store:readSetting), which is all this reads.
    local groups = { g1 = { [KRL] = "Italian" } }
    local data = { [KRL] = BookStore.marker("g1") }
    local following = { readSetting = function(_self, k)
        local v = data[k]
        if BookStore.isMarker(v) then return groups[v.follow_group][k] end
        return v
    end }
    local out = BookSettings.applyResponseLanguageOverride(fields(true), following, "de")
    TestRunner:assertEqual(out.primary_language, "Italian", "the group's language, not the book's")
    groups.g1[KRL] = nil
    out = BookSettings.applyResponseLanguageOverride(fields(true), following, "de")
    TestRunner:assertEqual(out.primary_language, "German", "a group that sets none: the book's language")
end)

TestRunner:test("{response_language} names the primary in effect", function()
    local out = BookSettings.applyResponseLanguageOverride(fields(true), fakeDS({}), "de")
    local response_language = SystemPrompts.parseUserLanguages(out.interaction_languages, out.primary_language)
    TestRunner:assertEqual(response_language, "German")
    local prompt = MessageBuilder.build({
        prompt = { prompt = "Write the values in {response_language}." },
        context = "book",
        data = { book_metadata = { title = "T", author = "A", author_clause = " by A" },
            response_language = response_language },
    })
    TestRunner:assertTrue(prompt:find("Write the values in German.", 1, true) ~= nil, "substituted")
    local off = BookSettings.applyResponseLanguageOverride(fields(false), fakeDS({}), "de")
    TestRunner:assertEqual(SystemPrompts.parseUserLanguages(off.interaction_languages, off.primary_language),
        "English", "off: the global primary")
end)

TestRunner:test("translation and dictionary targets follow the global primary, not the book", function()
    -- buildConsolidatedMessage resolves them from the global fields and the
    -- book's own translation/dictionary overrides only (applyLanguageOverride).
    local cfg = BookSettings.applyLanguageOverride({
        translation_use_primary = true, dictionary_language = "__FOLLOW_TRANSLATION__",
        interaction_languages = { "English", "German" }, primary_language = "English",
        answer_in_book_language = true,
    }, fakeDS({}))
    TestRunner:assertEqual(SystemPrompts.getEffectiveTranslationLanguage(cfg), "English", "Follow Primary")
    TestRunner:assertEqual(SystemPrompts.getEffectiveDictionaryLanguage(cfg), "English", "Follow Translation")
end)

-- ── The Book Settings row ───────────────────────────────────────────────────

print("  [Book Settings → Languages]")

-- The screen's first row, as its ButtonDialog receives it
local function responseRow(features, ds, scope)
    local BD = package.loaded["ui/widget/buttondialog"]
    local saved_new, shown = BD.new, nil
    BD.new = function(_self, o) shown = o; return o end
    local ok, err = pcall(BookSettings.showLanguageConfig, {
        plugin = { settings = { readSetting = function(_s, k) if k == "features" then return features end end } },
        doc_settings = ds, document_path = "/books/roman.epub", scope = scope,
    })
    BD.new = saved_new
    assert(ok, err)
    return shown and shown.buttons[1][1].text or ""
end

TestRunner:test("Follow global names the book's language when the setting is on", function()
    local features = { interaction_languages = { "English", "German" }, primary_language = "English" }
    local ds = fakeDS({ doc_props = { language = "de" } })
    TestRunner:assertTrue(responseRow(features, ds):find("(English)", 1, true) ~= nil, "off: the primary")
    features.answer_in_book_language = true
    local row = responseRow(features, ds)
    TestRunner:assertTrue(row:find("(Deutsch)", 1, true) ~= nil, "on: the book's language, " .. row)
    row = responseRow(features, fakeDS({ doc_props = { language = "es" } }))
    TestRunner:assertTrue(row:find("(English)", 1, true) ~= nil, "a language not listed: the primary, " .. row)
    row = responseRow(features, ds, "group")
    TestRunner:assertTrue(row:find("English", 1, true) ~= nil and row:find("Deutsch", 1, true) == nil,
        "a group: the primary, " .. row)
end)

-- ── The real request bake ───────────────────────────────────────────────────

print("  [the request bake]")

local Dialogs = require("koassistant.ui.dialogs")

local function bake(features, plugin)
    local cfg = { provider = "anthropic", model = "claude-sonnet-5-5", provider_settings = {},
        features = features, api_key = "test" }
    Dialogs._buildUnifiedRequestConfig(cfg, nil, nil, plugin)
    return cfg.system and cfg.system.text or ""
end

local function readerOn(file, language)
    return { ui = { document = { file = file }, doc_props = { language = language } } }
end

TestRunner:test("a highlight on the open German book: the instruction says German", function()
    local text = bake({ interaction_languages = { "English", "German" }, primary_language = "English",
        answer_in_book_language = true }, readerOn("/books/roman.epub", "de"))
    TestRunner:assertTrue(text:find("Always respond in German.", 1, true) ~= nil, "German: " .. text:sub(-300))
end)

TestRunner:test("the same request with the setting off says the primary", function()
    local text = bake({ interaction_languages = { "English", "German" }, primary_language = "English" },
        readerOn("/books/roman.epub", "de"))
    TestRunner:assertTrue(text:find("Always respond in English.", 1, true) ~= nil, "English: " .. text:sub(-300))
end)

TestRunner:test("a general chat beside the open German book keeps the primary", function()
    local text = bake({ interaction_languages = { "English", "German" }, primary_language = "English",
        answer_in_book_language = true, is_general_context = true }, readerOn("/books/roman.epub", "de"))
    TestRunner:assertTrue(text:find("Always respond in English.", 1, true) ~= nil, "English: " .. text:sub(-300))
end)

TestRunner:test("a book from the file browser is read from its sidecar", function()
    SIDECARS["/books/closed.epub"] = { doc_props = { language = "fr-FR" } }
    local text = bake({ interaction_languages = { "English", "French" }, primary_language = "English",
        answer_in_book_language = true, is_book_context = true,
        book_metadata = { file = "/books/closed.epub", title = "T" } }, readerOn("/books/roman.epub", "de"))
    TestRunner:assertTrue(text:find("Always respond in French.", 1, true) ~= nil, "French: " .. text:sub(-300))
end)

package.loaded["docsettings"] = saved_docsettings

return TestRunner:summary()
