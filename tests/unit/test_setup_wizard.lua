-- Unit tests for koassistant/ui/setup_wizard.lua pure helpers (2026-08-11).
--
-- The wizard's UI steps are device-tested; these pin the decision logic the
-- steps stand on: the font install dir rule (maintainer 2026-08-11: the user
-- koreader folder everywhere, desktop the lone exception), the
-- font_ui_fallbacks append semantics (position 1, cap 4, never evict, never
-- duplicate), and the completer probes (respect what is already set).
-- No API calls.
--
-- Run: lua tests/run_tests.lua --unit   (or: lua tests/unit/test_setup_wizard.lua)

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

local PLUGIN_DIR = setupPaths()

require("mock_koreader")

local SetupWizard = require("koassistant.ui.setup_wizard")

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

function TestRunner:assertFalse(value, msg)
    if value then
        error(string.format("%s: expected false/nil, got %s",
            msg or "Assertion failed", tostring(value)))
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

print("\nSetup wizard pure helpers")

--=== resolveFontDir ===--

TestRunner:suite("resolveFontDir — the koreader folder everywhere, desktop excepted")

TestRunner:test("e-ink (non-desktop): data_dir/fonts", function()
    local dir = SetupWizard.resolveFontDir({
        is_desktop = false, data_dir = ".", user_font_path = nil,
    })
    TestRunner:assertEqual(dir, "./fonts")
end)

TestRunner:test("android (non-desktop, external-storage data dir): data_dir/fonts", function()
    local dir = SetupWizard.resolveFontDir({
        is_desktop = false, data_dir = "/sdcard/koreader",
        user_font_path = "/sdcard/fonts;/sdcard/koreader/fonts",
    })
    TestRunner:assertEqual(dir, "/sdcard/koreader/fonts")
end)

TestRunner:test("desktop: first getPath() entry wins", function()
    local dir = SetupWizard.resolveFontDir({
        is_desktop = true,
        data_dir = "/Users/x/Library/Application Support/koreader",
        user_font_path = "/Users/x/Library/fonts;/Library/fonts",
    })
    TestRunner:assertEqual(dir, "/Users/x/Library/fonts")
end)

TestRunner:test("desktop with nil getPath(): falls back to data_dir/fonts", function()
    local dir = SetupWizard.resolveFontDir({
        is_desktop = true, data_dir = "/home/x/.config/koreader",
        user_font_path = nil,
    })
    TestRunner:assertEqual(dir, "/home/x/.config/koreader/fonts")
end)

TestRunner:test("desktop with empty getPath(): falls back to data_dir/fonts", function()
    local dir = SetupWizard.resolveFontDir({
        is_desktop = true, data_dir = "/d", user_font_path = "",
    })
    TestRunner:assertEqual(dir, "/d/fonts")
end)

--=== appendFallback ===--

TestRunner:suite("appendFallback — position 1, cap, dedupe, no mutation")

TestRunner:test("nil list: creates one-entry list", function()
    local list = SetupWizard.appendFallback(nil, "/f/NotoEmoji-Regular.ttf", 4)
    TestRunner:assertEqual(#list, 1)
    TestRunner:assertEqual(list[1], "/f/NotoEmoji-Regular.ttf")
end)

TestRunner:test("inserts at position 1, preserves existing order, input unmutated", function()
    local existing = { "/a/NotoSansHebrew-Regular.ttf", "/b/NotoSansThai-Regular.ttf" }
    local list = SetupWizard.appendFallback(existing, "/f/NotoEmoji-Regular.ttf", 4)
    TestRunner:assertEqual(#list, 3)
    TestRunner:assertEqual(list[1], "/f/NotoEmoji-Regular.ttf")
    TestRunner:assertEqual(list[2], "/a/NotoSansHebrew-Regular.ttf")
    TestRunner:assertEqual(list[3], "/b/NotoSansThai-Regular.ttf")
    TestRunner:assertEqual(#existing, 2, "input list must not be mutated")
end)

TestRunner:test("same basename in another dir: nil + 'present'", function()
    local list, reason = SetupWizard.appendFallback(
        { "/elsewhere/NotoEmoji-Regular.ttf" }, "/f/NotoEmoji-Regular.ttf", 4)
    TestRunner:assertFalse(list)
    TestRunner:assertEqual(reason, "present")
end)

TestRunner:test("full list (cap 4): nil + 'cap', never evicts", function()
    local four = { "/1/a.ttf", "/2/b.ttf", "/3/c.ttf", "/4/d.ttf" }
    local list, reason = SetupWizard.appendFallback(four, "/f/NotoEmoji-Regular.ttf", 4)
    TestRunner:assertFalse(list)
    TestRunner:assertEqual(reason, "cap")
    TestRunner:assertEqual(#four, 4)
end)

TestRunner:test("findEmojiFallback: matches by basename, nil when absent", function()
    TestRunner:assertEqual(
        SetupWizard.findEmojiFallback({ "/x/a.ttf", "/y/NotoEmoji-Regular.ttf" }),
        "/y/NotoEmoji-Regular.ttf")
    TestRunner:assertFalse(SetupWizard.findEmojiFallback({ "/x/a.ttf" }))
    TestRunner:assertFalse(SetupWizard.findEmojiFallback(nil))
end)

--=== probes ===--

TestRunner:suite("completer probes — respect what is already set")

TestRunner:test("language: unset / new format / legacy format", function()
    TestRunner:assertFalse(SetupWizard.probeLanguageF({}))
    local ok, detail = SetupWizard.probeLanguageF({ interaction_languages = { "German" } })
    TestRunner:assertTrue(ok)
    TestRunner:assertEqual(detail, "German")
    TestRunner:assertFalse(SetupWizard.probeLanguageF({ user_languages = "" }))
    TestRunner:assertTrue(SetupWizard.probeLanguageF({ user_languages = "Arabic" }))
end)

TestRunner:test("privacy: nil keys = untouched; explicit false IS a decision; the detail is the preset", function()
    TestRunner:assertFalse(SetupWizard.probePrivacyF({}))
    TestRunner:assertTrue(SetupWizard.probePrivacyF({ enable_basic_stats = false }))
    TestRunner:assertTrue(SetupWizard.probePrivacyF({ enable_book_text_extraction = true }))
    TestRunner:assertFalse(SetupWizard.probePrivacyF({ unrelated_key = true }))
    local ok, detail = SetupWizard.probePrivacyF({ enable_book_text_extraction = true })
    TestRunner:assertTrue(ok)
    TestRunner:assertEqual(detail, "Custom")
end)

TestRunner:test("privacy: Default (Ask) clears every key, so a preset pick stamps _privacy_decided", function()
    local Gates = require("koassistant.request.privacy_gates")
    local f = Gates.applyPreset({ enable_book_text_extraction = true, trusted_book_text = true }, "default")
    TestRunner:assertFalse(SetupWizard.probePrivacyF(f), "the keys alone cannot tell Default (Ask) from untouched")
    f._privacy_decided = true
    local ok, detail = SetupWizard.probePrivacyF(f)
    TestRunner:assertTrue(ok)
    TestRunner:assertEqual(detail, "Default (Ask)")
    local ok2, detail2 = SetupWizard.probePrivacyF(Gates.applyPreset({}, "full"))
    TestRunner:assertTrue(ok2, "Allow everything sets every key")
    TestRunner:assertEqual(detail2, "Allow everything")
    local ok3, detail3 = SetupWizard.probePrivacyF(Gates.applyPreset({}, "minimal"))
    TestRunner:assertTrue(ok3)
    TestRunner:assertEqual(detail3, "Block everything")
end)

local function fakePlaceholder(key)
    return key == "" or key:find("YOUR_", 1, true) ~= nil
end

TestRunner:test("provider: placeholder-only keys do not count", function()
    TestRunner:assertFalse(SetupWizard.probeProviderF(
        { anthropic = "YOUR_KEY" }, { openai = "YOUR_OPENAI_KEY" }, false, fakePlaceholder))
end)

TestRunner:test("provider: GUI key / file key / oauth each satisfy", function()
    TestRunner:assertTrue(SetupWizard.probeProviderF(
        { anthropic = "sk-real" }, nil, false, fakePlaceholder))
    TestRunner:assertTrue(SetupWizard.probeProviderF(
        nil, { gemini = "AIza-real" }, false, fakePlaceholder))
    TestRunner:assertTrue(SetupWizard.probeProviderF(nil, nil, true, fakePlaceholder))
    TestRunner:assertFalse(SetupWizard.probeProviderF(nil, nil, false, fakePlaceholder))
end)

TestRunner:test("provider: the keyed list and the detail name the main provider, then how many more", function()
    local names = { anthropic = "Anthropic", deepseek = "DeepSeek", openai_codex = "OpenAI Subscription" }
    local function name(id) return names[id] or id end
    TestRunner:assertEqual(#SetupWizard.keyedProviders({ anthropic = "YOUR_KEY" }, nil, false, fakePlaceholder), 0)
    local keyed = SetupWizard.keyedProviders({ deepseek = "sk-d", anthropic = { "sk-a", "sk-b" } }, { deepseek = "sk-file" }, true, fakePlaceholder)
    TestRunner:assertEqual(table.concat(keyed, ","), "anthropic,deepseek,openai_codex", "sorted, deduped, a multi-key entry counts, the subscription too")
    local ok, detail = SetupWizard.probeProviderF({ anthropic = "sk-real" }, nil, false, fakePlaceholder, { main = "anthropic", name = name })
    TestRunner:assertTrue(ok)
    TestRunner:assertEqual(detail, "Anthropic")
    ok, detail = SetupWizard.probeProviderF({ anthropic = "sk-a", deepseek = "sk-d" }, nil, false, fakePlaceholder, { main = "deepseek", name = name })
    TestRunner:assertEqual(detail, "DeepSeek and 1 more", "the main provider first when it has a key")
    ok, detail = SetupWizard.probeProviderF({ anthropic = "sk-a", deepseek = "sk-d" }, nil, true, fakePlaceholder, { main = "gemini", name = name })
    TestRunner:assertEqual(detail, "Anthropic and 2 more", "the main provider without a key: the first keyed")
    ok, detail = SetupWizard.probeProviderF(nil, nil, true, fakePlaceholder)
    TestRunner:assertEqual(detail, "Openai_codex", "without a name function the id, capitalized")
end)

TestRunner:test("scanGestures: finds koassistant bindings in both sections", function()
    local count, first = SetupWizard.scanGestures({
        gesture_reader = {
            tap_right_bottom_corner = { koassistant_quick_actions = true },
        },
        gesture_fm = {
            tap_left_bottom_corner = { koassistant_ai_settings = true, settings = { order = {} } },
        },
    })
    TestRunner:assertEqual(count, 2)
    TestRunner:assertTrue(first ~= nil)
end)

TestRunner:test("scanGestures: foreign actions and settings subtables ignored", function()
    local count = SetupWizard.scanGestures({
        gesture_reader = {
            tap_right_bottom_corner = { toggle_frontlight = true },
            tap_left_bottom_corner = { settings = { order = {} } },
        },
    })
    TestRunner:assertEqual(count, 0)
    TestRunner:assertEqual(SetupWizard.scanGestures({}), 0)
    TestRunner:assertEqual(SetupWizard.scanGestures(nil), 0)
end)

TestRunner:test("slotState: nil/empty free, entries counted without 'settings'", function()
    TestRunner:assertEqual(SetupWizard.slotState(nil), "free")
    TestRunner:assertEqual(SetupWizard.slotState({}), "free")
    local state, n = SetupWizard.slotState({ toggle_frontlight = true })
    TestRunner:assertEqual(state, "taken")
    TestRunner:assertEqual(n, 1)
    local state2, n2 = SetupWizard.slotState({ a = true, b = true, settings = { order = {} } })
    TestRunner:assertEqual(state2, "taken")
    TestRunner:assertEqual(n2, 2)
end)

--=== static tables ===--

TestRunner:suite("static tables")

TestRunner:test("provider choices: unique non-empty ids", function()
    local seen = {}
    for _idx, choice in ipairs(SetupWizard.PROVIDER_CHOICES) do
        TestRunner:assertTrue(type(choice.id) == "string" and choice.id ~= "")
        TestRunner:assertFalse(seen[choice.id], "duplicate provider id " .. choice.id)
        seen[choice.id] = true
    end
    TestRunner:assertTrue(seen.anthropic and seen.openai and seen.ollama)
end)

TestRunner:suite("the two faces (2026-10-19)")

TestRunner:test("baseVersion drops the -dev suffix", function()
    TestRunner:assertEqual(SetupWizard.baseVersion("0.24.0-dev"), "0.24.0")
    TestRunner:assertEqual(SetupWizard.baseVersion("0.24.0"), "0.24.0")
    TestRunner:assertEqual(SetupWizard.baseVersion(nil), "")
end)

TestRunner:test("faceFor: fresh, the update check once per listed release, else none", function()
    local steps = { ["0.24.0"] = { "privacy" } }
    TestRunner:assertEqual(SetupWizard.faceFor(false, false, nil, "0.24.0-dev", steps), "fresh", "nothing set up")
    TestRunner:assertEqual(SetupWizard.faceFor(true, false, nil, "0.24.0", steps), "update", "the old wizard's completion, no stamp")
    TestRunner:assertEqual(SetupWizard.faceFor(false, true, nil, "0.24.0", steps), "update", "a provider set up without any wizard")
    TestRunner:assertEqual(SetupWizard.faceFor(true, true, "0.24.0", "0.24.0-dev", steps), "none", "stamped: once per release")
    TestRunner:assertEqual(SetupWizard.faceFor(true, true, "0.23.0", "0.25.0", steps), "update",
        "a release with no step of its own still asks what a skipped release asked (B947)")
    TestRunner:assertEqual(SetupWizard.faceFor(true, true, "0.24.0", "0.25.0", steps), "none", "nothing listed since the last check")
    TestRunner:assertEqual(SetupWizard.faceFor(true, true, "0.23.0", "0.24.0", {}), "none", "no steps at all")
    TestRunner:assertEqual(#(SetupWizard.UPDATE_STEPS["0.24.0"] or {}), 3, "this release lists three steps")
end)

-- B1063: a reader who put a key into apikeys.lua before the first start was
-- told that KOAssistant "was updated", and never saw the welcome
TestRunner:test("faceFor: a new install gets the welcome with a key in the file too, until a wizard has run there", function()
    local steps = { ["0.24.0"] = { "privacy" } }
    TestRunner:assertEqual(SetupWizard.faceFor(false, true, nil, "0.24.0", steps, nil, true), "fresh", "new, its key in the file")
    TestRunner:assertEqual(SetupWizard.faceFor(false, false, nil, "0.24.0", steps, nil, true), "fresh", "new, no key")
    TestRunner:assertEqual(SetupWizard.faceFor(true, true, "0.24.0", "0.24.0", steps, nil, true), "none", "the wizard has run")
    TestRunner:assertEqual(SetupWizard.faceFor(false, true, nil, "0.24.0", steps, nil, false), "update",
        "an install from before the mark, set up without a wizard: as before")
end)

TestRunner:test("tryLine: what to do first, by what there is", function()
    local none, book, files = SetupWizard.tryLine(false, true), SetupWizard.tryLine(true, true), SetupWizard.tryLine(true, false)
    TestRunner:assertTrue(none:find("Nothing answers yet: connect an AI provider", 1, true) == 1, none)
    TestRunner:assertEqual(SetupWizard.tryLine(false, false), none, "no provider: the same in a book and out of it")
    TestRunner:assertTrue(book:find("on the page", 1, true) ~= nil and book:find("open a book", 1, true) == nil, book)
    TestRunner:assertTrue(files:find("open a book", 1, true) ~= nil, files)
    for _i, line in ipairs({ none, book, files }) do
        TestRunner:assertTrue(line:find("\u{2014}", 1, true) == nil, "no em dash")
    end
end)

-- Where a key is made (ModelLists.keyAddress): the key box names it, and
-- apikeys.lua.sample says the same to a reader at a computer
TestRunner:test("keyAddress: every provider that takes a key has one, as it is typed, and the sample file names the same", function()
    local ModelLists = require("koassistant.request.model_lists")
    local f = assert(io.open(PLUGIN_DIR .. "/apikeys.lua.sample", "r"))
    local sample = f:read("*a")
    f:close()
    -- the sample's addresses: the first "Get from:" above each provider's line
    local from, pending = {}, nil
    for line in sample:gmatch("[^\n]*") do
        local url = line:match("Get from: (https://%S+)")
        if url and not pending then pending = url end
        local id = line:match('^%s+([%w_]+) = "YOUR_') or line:match('^%s+%-%-%s*([%w_]+) = "YOUR_')
        if id then
            from[id] = pending
            pending = nil
        end
    end
    local KEYLESS = { ollama = true, openai_codex = true }
    local missing, differ, seen = {}, {}, 0
    for _i, id in ipairs(ModelLists.getAllProviders()) do
        local address = ModelLists.keyAddress(id)
        if KEYLESS[id] then
            TestRunner:assertEqual(address, nil, id .. " takes no key")
        elseif not address then
            missing[#missing + 1] = id
        else
            seen = seen + 1
            TestRunner:assertTrue(address:find("://", 1, true) == nil and address:sub(-1) ~= "/" and address:sub(1, 4) ~= "www.",
                id .. ": as a reader types it: " .. address)
            if from[id] then
                local plain = from[id]:gsub("^https://", ""):gsub("^www%.", ""):gsub("/$", "")
                if plain ~= address then differ[#differ + 1] = id .. " (" .. address .. ", the sample says " .. plain .. ")" end
            end
        end
    end
    TestRunner:assertEqual(table.concat(missing, ", "), "", "providers whose key box names no address")
    TestRunner:assertEqual(table.concat(differ, ", "), "", "providers the sample sends elsewhere")
    TestRunner:assertTrue(seen >= 30, seen .. " providers read")
    -- a key that only draws pictures has its place too, a provider of the reader's own has none
    TestRunner:assertEqual(ModelLists.keyAddress("replicate"), "replicate.com")
    TestRunner:assertEqual(ModelLists.keyAddress("custom_mine"), nil)
    -- a key belongs to the region it was made in
    TestRunner:assertEqual(ModelLists.keyAddress("kimi", { kimi_region = "china" }), "platform.moonshot.cn")
    TestRunner:assertEqual(ModelLists.keyAddress("qwen", { qwen_region = "china" }), "dashscope.console.aliyun.com")
    TestRunner:assertEqual(ModelLists.keyAddress("qwen", { qwen_region = "international" }), ModelLists.keyAddress("qwen"))
end)

-- B947: the update check of v0.24.0 never reached a reader who went from
-- v0.23 to v0.24.1 or v0.25.0, and a point release after v0.26.0 would have
-- shown no note to everyone coming from v0.25.0: only the installed version's
-- own entry was read.
TestRunner:test("updateStepsFor: the steps of every listed release since the last check, up to this version", function()
    local steps = {
        ["0.24.0"] = { "privacy", "icons", "gestures" },
        ["0.26.0"] = { "selection" },
        ["0.28.0"] = { "icons", "marks" },
    }
    local function due(last, this)
        return table.concat(SetupWizard.updateStepsFor(last, this, steps), ",")
    end
    TestRunner:assertEqual(due("0.25.0", "0.26.0"), "selection", "the release that lists the step")
    TestRunner:assertEqual(due("0.25.0", "0.26.1"), "selection", "a point release asks what the skipped release asked")
    TestRunner:assertEqual(due("0.25.0", "0.27.0-dev"), "selection", "as does a development version")
    TestRunner:assertEqual(due("0.26.0", "0.26.1"), "", "asked already: not again")
    TestRunner:assertEqual(due("0.26.0", "0.27.0"), "", "nothing listed since the last check")
    TestRunner:assertEqual(due("0.23.0", "0.26.1"), "privacy,icons,gestures,selection", "two skipped releases, the older one's steps first")
    TestRunner:assertEqual(due(nil, "0.26.1"), "privacy,icons,gestures,selection", "no stamp: every listed release up to this version")
    TestRunner:assertEqual(due("not a version", "0.26.1"), "privacy,icons,gestures,selection", "a stamp that reads as no version counts as none")
    TestRunner:assertEqual(due("0.23.0", "0.28.1"), "privacy,icons,gestures,selection,marks", "a step two releases list is asked once")
    TestRunner:assertEqual(due("0.25.0", "0.27.0"), "selection", "a release newer than this version is not asked yet")
    TestRunner:assertEqual(due("0.28.0", "0.26.0"), "", "an older version put back asks nothing")
    TestRunner:assertEqual(due("0.25.0", "abc"), "", "this version unreadable: nothing")
    TestRunner:assertEqual(#SetupWizard.updateStepsFor("0.25.0", "0.26.0", nil), 0, "no table at all")
    TestRunner:assertEqual(table.concat(SetupWizard.updateStepsFor("0.25.0", "0.26.1", SetupWizard.UPDATE_STEPS), ","), "selection",
        "the shipped table: v0.25.0 to a v0.26.1")
end)

TestRunner:test("iconsPlan: by the icons and the font", function()
    TestRunner:assertEqual(SetupWizard.iconsPlan(false, "missing"), "offer")
    TestRunner:assertEqual(SetupWizard.iconsPlan(false, "installed"), "offer")
    TestRunner:assertEqual(SetupWizard.iconsPlan(true, "installed"), "test")
    TestRunner:assertEqual(SetupWizard.iconsPlan(true, "restart"), "restart")
    TestRunner:assertEqual(SetupWizard.iconsPlan(true, "missing"), "install")
end)

TestRunner:test("shouldRun: the update check runs the listed steps forced and the unset ones", function()
    local upd = { update = true, only = { privacy = true } }
    local run, forced = SetupWizard.shouldRun("privacy", upd, true)
    TestRunner:assertTrue(run and forced, "listed: forced")
    run, forced = SetupWizard.shouldRun("provider", upd, false)
    TestRunner:assertTrue(run and not forced, "not set: runs on its own probe")
    run = SetupWizard.shouldRun("language", upd, true)
    TestRunner:assertFalse(run, "set and unlisted: skipped")
    run = SetupWizard.shouldRun("welcome", upd, false)
    TestRunner:assertFalse(run, "the welcome is the fresh face's")
    run = SetupWizard.shouldRun("finish", upd, false)
    TestRunner:assertTrue(run, "finish always")
    run, forced = SetupWizard.shouldRun("privacy", { force = true }, true)
    TestRunner:assertTrue(run and forced, "a forced chain")
    run, forced = SetupWizard.shouldRun("privacy", {}, true)
    TestRunner:assertTrue(run and not forced, "the fresh chain: the step decides")
end)

TestRunner:test("shouldRun: button marks and text selection wait until a reader has met what they are about", function()
    for _i, key in ipairs({ "marks", "selection" }) do
        TestRunner:assertFalse(SetupWizard.shouldRun(key, {}, false), key .. ": not in the first setup")
        local run, forced = SetupWizard.shouldRun(key, { force = true }, false)
        TestRunner:assertTrue(run and forced, key .. ": Run everything asks it")
        run, forced = SetupWizard.shouldRun(key, { update = true, only = {} }, false)
        TestRunner:assertTrue(run and not forced, key .. ": a later update check asks what is not set")
        TestRunner:assertFalse(SetupWizard.shouldRun(key, { update = true, only = {} }, true), key .. ": once")
    end
    for _i, key in ipairs({ "provider", "privacy", "language", "dictionary", "gestures", "backup", "icons" }) do
        TestRunner:assertTrue(SetupWizard.shouldRun(key, {}, false), key .. ": one of the seven")
    end
end)

--=== the Emoji Font row (B397) ===--

TestRunner:suite("fontState / fontRowLabel — the Emoji Font row in Settings")

TestRunner:test("not registered: missing", function()
    TestRunner:assertEqual(SetupWizard.fontState(nil, false, false), "missing")
end)

TestRunner:test("registered but the file is gone: missing (the install copies it again)", function()
    TestRunner:assertEqual(SetupWizard.fontState("/fonts/NotoEmoji-Regular.ttf", false, false), "missing")
end)

TestRunner:test("registered, present, not loaded yet: restart", function()
    TestRunner:assertEqual(SetupWizard.fontState("/fonts/NotoEmoji-Regular.ttf", true, false), "restart")
end)

TestRunner:test("registered, present, loaded: installed", function()
    TestRunner:assertEqual(SetupWizard.fontState("/fonts/NotoEmoji-Regular.ttf", true, true), "installed")
end)

TestRunner:test("the icons are drawn and ours is not registered: installed too (a font of the reader's own)", function()
    TestRunner:assertEqual(SetupWizard.fontState(nil, false, true), "installed")
    TestRunner:assertEqual(SetupWizard.fontState("/fonts/NotoEmoji-Regular.ttf", false, true), "installed")
end)

TestRunner:test("every state has its own label, all under the static head", function()
    local seen = {}
    for _idx, state in ipairs({ "missing", "restart", "installed" }) do
        local label = SetupWizard.fontRowLabel(state)
        TestRunner:assertTrue(label:find("^Emoji Font: ") ~= nil, state .. " label starts with the head")
        TestRunner:assertFalse(seen[label], "label reused for " .. state)
        seen[label] = true
    end
end)

--------------------------------------------------------------------------
-- Button marks (B511): the (KOA) mark's probe and its place in the wizard
--------------------------------------------------------------------------

TestRunner:test("marks: untouched boxes read as the shipped choice but not decided; any explicit key decides; the detail says where", function()
    local ok, detail = SetupWizard.probeMarksF({})
    TestRunner:assertFalse(ok, "untouched boxes are not a decision")
    TestRunner:assertEqual(detail, "shown only on names KOReader has too",
        "as shipped (2026-12-09) the mark shows only on names KOReader has too")
    local ok2, detail2 = SetupWizard.probeMarksF({ show_koa_suffix_in_highlight = true,
        show_koa_suffix_in_dictionary = true, show_koa_suffix_in_file_browser = true })
    TestRunner:assertTrue(ok2, "Mark every button writes true: a kept default reads as decided")
    TestRunner:assertEqual(detail2, "shown")
    local ok3, detail3 = SetupWizard.probeMarksF({ show_koa_suffix_in_highlight = false,
        show_koa_suffix_in_dictionary = false, show_koa_suffix_in_file_browser = false })
    TestRunner:assertTrue(ok3)
    TestRunner:assertEqual(detail3, "hidden")
    local ok4, detail4 = SetupWizard.probeMarksF({ show_koa_suffix_in_file_browser = false })
    TestRunner:assertTrue(ok4, "one menu changed by hand is a decision")
    TestRunner:assertEqual(detail4, "set menu by menu")
    -- the middle choice (B875): only the names KOReader has too
    local ok5, detail5 = SetupWizard.probeMarksF({ show_koa_suffix_in_highlight = "same_name",
        show_koa_suffix_in_dictionary = "same_name", show_koa_suffix_in_file_browser = "same_name" })
    TestRunner:assertTrue(ok5)
    TestRunner:assertEqual(detail5, "shown only on names KOReader has too")
    local ok6, detail6 = SetupWizard.probeMarksF({ show_koa_suffix_in_highlight = "same_name" })
    TestRunner:assertTrue(ok6)
    TestRunner:assertEqual(detail6, "shown only on names KOReader has too",
        "one menu on the middle choice and two as shipped read the same")
    local ok7, detail7 = SetupWizard.probeMarksF({ show_koa_suffix_in_highlight = true })
    TestRunner:assertTrue(ok7)
    TestRunner:assertEqual(detail7, "set menu by menu", "one menu on every button, two as shipped")
end)

TestRunner:test("marks: the step offers the three answers, one to a row, and each writes all three menus", function()
    local f = assert(io.open(PLUGIN_DIR .. "/koassistant/ui/setup_wizard.lua", "r"))
    local src = f:read("*a")
    f:close()
    local s0 = assert(src:find("function SetupWizard.stepMarks", 1, true), "the step")
    local s1 = assert(src:find("\nend\n", s0, true), "its end")
    local body = src:sub(s0, s1)
    local order = {}
    for value, label in body:gmatch('{ pick%(draft, "([%w_]+)", _%("([^"]+)"%)%) }') do
        order[#order + 1] = label .. " = " .. tostring(body:match("STORED = {[^}]*" .. value .. " = ([%w_.]+)"))
    end
    TestRunner:assertEqual(table.concat(order, " | "),
        "Only names KOReader has too: Translate (KOA) = Constants.KOA_SAME_NAME | Every button: Explain (KOA) = true | No mark = false",
        "the shipped choice first, each with a name as it then reads")
    TestRunner:assertTrue(body:find("for _surface, key in pairs(Constants.KOA_SUFFIX_KEYS) do f[key] = STORED[draft.value] end", 1, true) ~= nil,
        "one answer writes the three keys")
    TestRunner:assertTrue(body:find('if draft.value ~= "mixed" then', 1, true) ~= nil, "menus set one by one can stay as they are")
    -- which of the three is marked as set now: what the three menus agree on
    local Constants = require("koassistant.core.constants")
    local function mode(value)
        local features = {}
        for _surface, key in pairs(Constants.KOA_SUFFIX_KEYS) do features[key] = value end
        return SetupWizard.marksMode(features)
    end
    TestRunner:assertEqual(mode(nil), "same_name", "as shipped")
    TestRunner:assertEqual(mode(Constants.KOA_SAME_NAME), "same_name")
    TestRunner:assertEqual(mode(true), "all")
    TestRunner:assertEqual(mode(false), "none")
    local _surface, one = next(Constants.KOA_SUFFIX_KEYS)
    TestRunner:assertEqual(SetupWizard.marksMode({ [one] = true }), nil, "set menu by menu: none of the three")
end)

TestRunner:test("marks: the step sits in the chain, the topic menu, the probes and the inspector", function()
    local f = assert(io.open(PLUGIN_DIR .. "/koassistant/ui/setup_wizard.lua", "r"))
    local src = f:read("*a")
    f:close()
    local n = select(2, src:gsub('key = "marks"', ""))
    TestRunner:assertEqual(n, 1, "CHAIN lists the step, and the topic menu is made from it")
    TestRunner:assertTrue(src:find("marks = true", 1, true) ~= nil, "PROBED lists it")
    TestRunner:assertTrue(src:find('"dictionary", "selection", "marks", "gestures", "backup", "icons"', 1, true) ~= nil, "the probe inspector lists it")
    TestRunner:assertTrue(src:find('elseif name == "marks" then', 1, true) ~= nil, "probeRaw answers it")
end)

TestRunner:test("provider probe: a keyless main provider counts; the chain resumes after a font restart", function()
    local function ph(k) return k == "YOUR_KEY" end
    local function name(id) return id end
    local ok, detail = SetupWizard.probeProviderF(nil, nil, false, ph, { main = "ollama", keyless_main = true, name = name })
    TestRunner:assertTrue(ok, "Ollama as the main provider counts as connected")
    TestRunner:assertEqual(detail, "ollama")
    TestRunner:assertFalse(SetupWizard.probeProviderF(nil, nil, false, ph, { main = "anthropic", keyless_main = false, name = name }))
    local f = assert(io.open(PLUGIN_DIR .. "/koassistant/ui/setup_wizard.lua", "r"))
    local src = f:read("*a"); f:close()
    TestRunner:assertTrue(src:find("_wizard_resume", 1, true) ~= nil, "Restart now records the resume")
    TestRunner:assertTrue(src:find("opts.from", 1, true) ~= nil, "runChain resumes at a step")
    TestRunner:assertTrue(src:find("function SetupWizard.resumePending", 1, true) ~= nil, "the resume entry exists")
    local m = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    local main_src = m:read("*a"); m:close()
    TestRunner:assertTrue(main_src:find("SetupWizard.resumePending(self)", 1, true) ~= nil, "the entry point resumes first")
    local r = assert(io.open(PLUGIN_DIR .. "/koassistant/storage/storage_registry.lua", "r"))
    local reg = r:read("*a"); r:close()
    TestRunner:assertTrue(reg:find('"_wizard_resume"', 1, true) ~= nil, "the resume key is registered")
end)

TestRunner:test("whatever a gesture of ours opens first brings what the wizard left for this start (B980)", function()
    -- The glyph test after the font's restart, a chain the restart cut and
    -- the update note come with ensureInitialized, which every door calls
    local m = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    local src = m:read("*a"); m:close()
    local function body(name)
        return src:match("\nfunction AskGPT:" .. name .. "%(.-%)\n(.-)\nend\n") or ""
    end
    -- the two switches open nothing: they flip and say so in one line
    local SWITCHES = { KOAssistantToggleDictionaryBypass = true, KOAssistantToggleHighlightBypass = true }
    -- a door whose next function holds the call
    local THROUGH = { KOAssistantBookChat = "showKOAssistantDialogForFile", KOAssistantLibraryActions = "openLibraryDialog",
        KOAssistantContinueLast = "_continueLast", KOAssistantContinueLastOpened = "_continueLast" }
    -- the panels are shown by their own file, which makes the same call
    local p = assert(io.open(PLUGIN_DIR .. "/koassistant/ui/panels.lua", "r"))
    local panels = p:read("*a"); p:close()
    TestRunner:assertTrue((panels:match("\nfunction Panels%.show%(.-%)\n(.-)\nend\n") or ""):find("plugin:ensureInitialized()", 1, true) ~= nil,
        "a panel brings it")
    local tiles = assert(io.open(PLUGIN_DIR .. "/koassistant/ui/panel_tiles.lua", "r"))
    local run_tile = (tiles:read("*a"):match("\nfunction PanelTiles%.run%(.-%)\n(.-)\nend\n") or "")
    tiles:close()
    TestRunner:assertTrue(run_tile:find("plugin:ensureInitialized()", 1, true) ~= nil, "a tile's own gesture brings it")
    TestRunner:assertTrue(body("onKOAssistantTile"):find('require("koassistant.ui.panel_tiles").run(self, ', 1, true) ~= nil)
    local events = { "KOAssistantPanel" }
    for _idx, target in ipairs(require("koassistant.ui.gesture_targets").FIXED) do events[#events + 1] = target.event end
    local doors, missing = 0, {}
    for _idx, event in ipairs(events) do
        if not SWITCHES[event] then
            doors = doors + 1
            local run = body("on" .. event)
            local through = THROUGH[event]
            if through then
                TestRunner:assertTrue(run:find("self:" .. through .. "(", 1, true) ~= nil, event .. " runs " .. through)
                run = body(through)
            end
            if not (run:find("\n?%s*self:ensureInitialized%(%)")
                    or run:find('require("koassistant.ui.panels").show(self, ', 1, true)
                    or run:find('require("koassistant.ui.panel_tiles").run(self, ', 1, true)) then
                missing[#missing + 1] = event
            end
        end
    end
    TestRunner:assertTrue(doors >= 13, doors .. " gestures read")
    TestRunner:assertEqual(table.concat(missing, ", "), "", "gestures that never bring it")
    TestRunner:assertTrue(body("actionGestureEvent"):find("self_ref:ensureInitialized()", 1, true) ~= nil, "nor an action's own gesture")
end)

return TestRunner:summary()
