--[[
Unit Tests for image generation (PR #96 polish)

Covers:
- ModelLists image-model inventory (getImageModels/getDefaultImageModel)
- BaseHandler.getApiKey / isPlaceholderKey (shared key resolution)
- ImageGenerator.effectiveProvider resolution chain:
  explicit image_gen_provider > image-capable main provider; key required;
  no fallback to merely-keyed providers
- Book-association index (agenda 2b): recordImage/readIndex roundtrip,
  booksWithImages join + stale pruning, removeIndexEntries,
  updateIndexForMove move/delete/copy semantics

Run: lua tests/run_tests.lua --unit
]]

-- Setup test environment
package.path = package.path .. ";./?.lua;./?/init.lua"
require("tests.lib.mock_koreader")

-- luasocket's mime module is not in the shared mock; the image generator only
-- calls it at response time, so a passthrough stub is enough here
package.loaded["mime"] = {
    b64 = function(s) return s end,
    unb64 = function(s) return s end,
}
-- The suite runs every file in one process, and a file that ran before this one
-- may have loaded the image generator with luasocket's own mime (found when
-- luarocks is on the path, as the model audit needs it): three tests here then
-- decoded their stand-in bytes for real and failed. Load a fresh copy, so the
-- stub above is the one it holds.
package.loaded["koassistant.images.image_generator"] = nil
-- (so do the two that hold it from their own load)
package.loaded["koassistant.images.picture_change"] = nil
package.loaded["koassistant.images.picture_actions"] = nil

local ModelLists = require("koassistant.request.model_lists")
local BaseHandler = require("koassistant.api.base")
local ImageGenerator = require("koassistant.images.image_generator")

-- Test suite
local TestRunner = {
    passed = 0,
    failed = 0,
}

function TestRunner:test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        self.passed = self.passed + 1
        print(string.format("  ✓ %s", name))
    else
        self.failed = self.failed + 1
        print(string.format("  ✗ %s: %s", name, tostring(err)))
    end
end

function TestRunner:assert(condition, message)
    if not condition then
        error(message or "Assertion failed", 2)
    end
end

function TestRunner:assertEquals(actual, expected, message)
    if actual ~= expected then
        error(string.format("%s\n  expected: %s\n  actual:   %s",
            message or "Values not equal",
            tostring(expected), tostring(actual)), 2)
    end
end

-- Helpers -------------------------------------------------------------------

local function mockSettings(features)
    return {
        readSetting = function(_self, key)
            if key == "features" then return features end
            return nil
        end,
    }
end

local function withApikeys(keys, fn)
    local prev = package.loaded["apikeys"]
    package.loaded["apikeys"] = keys
    local ok, err = pcall(fn)
    package.loaded["apikeys"] = prev
    if not ok then error(err, 0) end
end

--- askChoices' rows in one line: the provider's id, "?" after one without its key
local function listed(choices)
    local out = {}
    for _idx, c in ipairs(choices) do out[#out + 1] = c.provider .. (c.no_key and "?" or "") end
    return table.concat(out, " ")
end

-- Index test helpers ---------------------------------------------------------
-- The index helpers lazily require("luasettings") per call, so an in-memory
-- mock can be swapped in around each test. Image files are real files under
-- the mock datastorage dir (booksWithImages joins index against directory).

-- A data folder per run: several sessions run this suite at the same time, and in
-- the shared stand-in's one folder a run removed the pictures another run had just
-- made (B938). The stand-in's data folder is this one only while withImageIndex runs.
local DATA_DIR = "/tmp/koassistant_image_gen_test_" .. tostring(os.time()) .. "_" .. tostring(math.random(100000))
local IMAGES_DIR = DATA_DIR .. "/koassistant_images"

local index_store  -- in-memory backing for the mocked LuaSettings

local MockLuaSettings = {
    open = function(_self, path)
        index_store[path] = index_store[path] or {}
        local data = index_store[path]
        return {
            readSetting = function(_s, key) return data[key] end,
            saveSetting = function(_s, key, val) data[key] = val end,
            flush = function() end,
        }
    end,
}

local function touchFile(name)
    local f = assert(io.open(IMAGES_DIR .. "/" .. name, "w"))
    f:write("png")
    f:close()
end

--- Run fn with a fresh images dir + in-memory index store
local function withImageIndex(fn)
    local prev = package.loaded["luasettings"]
    package.loaded["luasettings"] = MockLuaSettings
    -- the function on the stand-in, never another table: a module loaded inside fn
    -- keeps the table it required
    local storage = require("datastorage")
    local prev_data_dir = storage.getDataDir
    storage.getDataDir = function() return DATA_DIR end
    index_store = {}
    os.execute('rm -rf "' .. IMAGES_DIR .. '" && mkdir -p "' .. IMAGES_DIR .. '"')
    -- updateIndexForMove stat-guards on the index file existing on disk
    touchFile(ImageGenerator.getIndexFilename())
    local ok, err = pcall(fn)
    package.loaded["luasettings"] = prev
    storage.getDataDir = prev_data_dir
    os.execute('rm -rf "' .. DATA_DIR .. '"')
    if not ok then error(err, 0) end
end

-- Tests ----------------------------------------------------------------------

local function runAll()
    print("  Unit Tests: Image generation")

    print("  [ModelLists image-model inventory]")
    TestRunner:test("image-capable providers have model lists with a default", function()
        for _idx, provider in ipairs({ "openai", "xai", "gemini" }) do
            local list = ModelLists.getImageModels(provider)
            TestRunner:assert(type(list) == "table" and #list > 0,
                provider .. " has a non-empty image model list")
            TestRunner:assertEquals(ModelLists.getDefaultImageModel(provider), list[1],
                provider .. " default = first list entry")
        end
    end)
    TestRunner:test("non-image providers return nil", function()
        TestRunner:assertEquals(ModelLists.getImageModels("anthropic"), nil)
        TestRunner:assertEquals(ModelLists.getDefaultImageModel("anthropic"), nil)
    end)
    TestRunner:test("_image_models is skipped by provider iteration", function()
        for _idx, p in ipairs(ModelLists.getAllProviders()) do
            TestRunner:assert(p ~= "_image_models", "_image_models leaked into getAllProviders")
        end
    end)

    print("  [BaseHandler.getApiKey / isPlaceholderKey]")
    TestRunner:test("placeholder keys are rejected", function()
        TestRunner:assertEquals(BaseHandler.isPlaceholderKey("YOUR_OPENAI_API_KEY"), true)
        TestRunner:assertEquals(BaseHandler.isPlaceholderKey("put-key-_HERE"), true)
        TestRunner:assertEquals(BaseHandler.isPlaceholderKey(""), true)
        TestRunner:assertEquals(BaseHandler.isPlaceholderKey(nil), true)
        TestRunner:assertEquals(BaseHandler.isPlaceholderKey("sk-real-key-123"), false)
    end)
    TestRunner:test("GUI key wins over apikeys.lua and is trimmed", function()
        withApikeys({ openai = "sk-file-key" }, function()
            local settings = mockSettings({ api_keys = { openai = "  sk-gui-key \n" } })
            TestRunner:assertEquals(BaseHandler.getApiKey("openai", settings), "sk-gui-key")
        end)
    end)
    TestRunner:test("falls back to apikeys.lua; placeholders ignored", function()
        withApikeys({ openai = "sk-file-key", xai = "YOUR_XAI_API_KEY" }, function()
            local settings = mockSettings({})
            TestRunner:assertEquals(BaseHandler.getApiKey("openai", settings), "sk-file-key")
            TestRunner:assertEquals(BaseHandler.getApiKey("xai", settings), nil)
        end)
    end)

    print("  [ImageGenerator.effectiveProvider]")
    TestRunner:test("auto: follows image-capable main provider", function()
        withApikeys({ openai = "sk-file-key" }, function()
            local settings = mockSettings({})
            local p = ImageGenerator.effectiveProvider({}, "openai", settings)
            TestRunner:assertEquals(p, "openai")
        end)
    end)
    TestRunner:test("auto: nil for non-image main provider (no key hunting)", function()
        withApikeys({ openai = "sk-file-key" }, function()
            local settings = mockSettings({})
            local p, reason = ImageGenerator.effectiveProvider({}, "anthropic", settings)
            TestRunner:assertEquals(p, nil)
            TestRunner:assertEquals(reason, "no_endpoint")
        end)
    end)
    TestRunner:test("explicit provider overrides main provider", function()
        withApikeys({ xai = "xai-real-key" }, function()
            local settings = mockSettings({})
            local p = ImageGenerator.effectiveProvider(
                { image_gen_provider = "xai" }, "anthropic", settings)
            TestRunner:assertEquals(p, "xai")
        end)
    end)
    TestRunner:test("explicit provider without a key -> no_key", function()
        withApikeys({}, function()
            local settings = mockSettings({})
            local p, reason = ImageGenerator.effectiveProvider(
                { image_gen_provider = "gemini" }, "openai", settings)
            TestRunner:assertEquals(p, nil)
            TestRunner:assertEquals(reason, "no_key")
        end)
    end)
    TestRunner:test("explicit 'auto' sentinel behaves like nil", function()
        withApikeys({ openai = "sk-file-key" }, function()
            local settings = mockSettings({})
            local p = ImageGenerator.effectiveProvider(
                { image_gen_provider = "auto" }, "openai", settings)
            TestRunner:assertEquals(p, "openai")
        end)
    end)
    TestRunner:test("nil main provider -> no_endpoint", function()
        local p, reason = ImageGenerator.effectiveProvider({}, nil, mockSettings({}))
        TestRunner:assertEquals(p, nil)
        TestRunner:assertEquals(reason, "no_endpoint")
    end)

    print("  [When nobody can draw as the settings stand (S4, B1045)]")
    TestRunner:test("askChoices: who lacks only its key first, then who can draw; the ones without a key when no image provider has one", function()
        withApikeys({ gemini = "gm-real-key", openrouter = "sk-or-real-key" }, function()
            local settings = mockSettings({})
            TestRunner:assertEquals(table.concat(ImageGenerator.keyedProviders(settings), ","), "gemini,openrouter",
                "keyed only, the settings' order")
            TestRunner:assertEquals(listed(ImageGenerator.askChoices({}, "anthropic", settings)), "gemini openrouter")
            TestRunner:assertEquals(listed(ImageGenerator.askChoices({ image_gen_provider = "auto" }, "deepseek", settings)),
                "gemini openrouter")
            TestRunner:assertEquals(listed(ImageGenerator.askChoices({ image_gen_provider = "openai" }, "anthropic", settings)),
                "openai? gemini openrouter", "the pick whose key is missing leads")
            TestRunner:assertEquals(listed(ImageGenerator.askChoices({}, "openai", settings)),
                "openai? gemini openrouter", "and so does a chat provider that draws, without its key")
        end)
        withApikeys({}, function()
            TestRunner:assertEquals(listed(ImageGenerator.askChoices({}, "anthropic", mockSettings({}))),
                "openai? xai? gemini? openrouter? replicate?", "no key at all: every image provider, to add one")
            TestRunner:assertEquals(listed(ImageGenerator.askChoices({ image_gen_provider = "gemini" }, "anthropic", mockSettings({}))),
                "gemini? openai? xai? openrouter? replicate?", "each once")
        end)
    end)
    -- The key's box, as the plugin opens it: Save with a key, or left
    local function withKeyBox(features)
        local box
        local plugin = {
            settings = { readSetting = function(_self, k) return k == "features" and features or nil end,
                saveSetting = function(_self, k, v) if k == "features" then features = v end end,
                flush = function() end },
            updateConfigFromSettings = function() end,
            showApiKeyDialog = function(_self, provider, name, optional, on_change, append, on_cancel)
                box = { provider = provider, name = name, optional = optional, append = append,
                    save = function(key)
                        features.api_keys = features.api_keys or {}
                        features.api_keys[provider] = key
                        on_change()
                    end,
                    cancel = on_cancel }
            end,
        }
        return plugin, function() return box end
    end
    TestRunner:test("a tap with no key anywhere: a row opens its key's box, and a key saved there is the pick", function()
        withApikeys({}, function()
            local UIManager = require("ui/uimanager")
            local real_show = UIManager.show
            local shown = {}
            UIManager.show = function(_self, w) shown[#shown + 1] = w end
            local ok, err = pcall(function()
                local features = { provider = "deepseek" }
                local plugin, box = withKeyBox(features)
                local ready = 0
                ImageGenerator.providerFirst(plugin, function() ready = ready + 1 end)
                TestRunner:assertEquals(ready, 0, "asked first")
                TestRunner:assert(shown[1].title:find("deepseek is not one of the image providers KOAssistant knows.", 1, true),
                    shown[1].title)
                local texts = {}
                for _i, row in ipairs(shown[1].buttons) do texts[#texts + 1] = row[1].text end
                TestRunner:assertEquals(table.concat(texts, " | "), "OpenAI (no key) | xAI (Grok) (no key) | "
                    .. "Gemini (no key) | OpenRouter (no key) | Replicate (no key) | Cancel")
                shown[1].buttons[3][1].callback()  -- Gemini
                TestRunner:assertEquals(box().provider, "gemini")
                TestRunner:assertEquals(box().name, "Gemini")
                TestRunner:assertEquals(features.image_gen_provider, nil, "nothing saved before there is a key")
                -- left without a key: the question again
                box().cancel()
                TestRunner:assertEquals(#shown, 2)
                TestRunner:assertEquals(shown[2].title, shown[1].title)
                TestRunner:assertEquals(ready, 0)
                -- a key that is none (a placeholder pasted in): the question again
                shown[2].buttons[3][1].callback()
                box().save("YOUR_GEMINI_API_KEY")
                TestRunner:assertEquals(#shown, 3)
                TestRunner:assertEquals(features.image_gen_provider, nil)
                -- a key: the pick, saved, and the popup opens
                shown[3].buttons[3][1].callback()
                box().save("gm-real-key")
                TestRunner:assertEquals(features.image_gen_provider, "gemini", "the answer is saved as Provider")
                TestRunner:assertEquals(ready, 1, "and the tap goes on")
                TestRunner:assertEquals(#shown, 3, "nothing asked twice")
            end)
            UIManager.show = real_show
            if not ok then error(err, 0) end
        end)
    end)
    TestRunner:test("the provider in effect without its key: said by name, its row first, and its key changes no setting", function()
        withApikeys({ xai = "xai-real-key" }, function()
            local UIManager = require("ui/uimanager")
            local real_show = UIManager.show
            local shown = {}
            UIManager.show = function(_self, w) shown[#shown + 1] = w end
            local ok, err = pcall(function()
                for _i, case in ipairs({ { image_gen_provider = "openai", provider = "deepseek" }, { provider = "openai" } }) do
                    shown = {}
                    local plugin, box = withKeyBox(case)
                    local was, ready = case.image_gen_provider, 0
                    ImageGenerator.providerFirst(plugin, function() ready = ready + 1 end)
                    TestRunner:assertEquals(shown[1].title, "OpenAI is your image provider, but it has no API key yet. "
                        .. "A provider marked (no key) asks for its API key first. Your answer is saved as the image provider (Settings → Images → Provider)."
                        .. "\n\nMake images with:")
                    TestRunner:assertEquals(shown[1].buttons[1][1].text, "OpenAI (no key)")
                    TestRunner:assertEquals(shown[1].buttons[2][1].text, "xAI (Grok)", "then who can draw now")
                    TestRunner:assertEquals(#shown[1].buttons, 3, "one image provider has a key: the others without one are not listed")
                    shown[1].buttons[1][1].callback()
                    box().save("sk-real-key")
                    TestRunner:assertEquals(ready, 1)
                    TestRunner:assertEquals(case.image_gen_provider, was, "Provider stays as it was")
                    -- the other row is a pick, and is saved
                    case.api_keys = nil
                    ImageGenerator.providerFirst(plugin, function() ready = ready + 1 end)
                    shown[2].buttons[2][1].callback()
                    TestRunner:assertEquals(case.image_gen_provider, "xai")
                    TestRunner:assertEquals(ready, 2)
                end
            end)
            UIManager.show = real_show
            if not ok then error(err, 0) end
        end)
    end)
    TestRunner:test("a pick that can no longer be asked is said, and a Cancel in a run brings the picture's popup back", function()
        withApikeys({ openai = "sk-real-key" }, function()
            local UIManager = require("ui/uimanager")
            local real_show = UIManager.show
            local shown = {}
            UIManager.show = function(_self, w) shown[#shown + 1] = w end
            local ok, err = pcall(function()
                local plugin = withKeyBox({ image_gen_provider = "custom_gone" })
                local back = 0
                ImageGenerator._generateImpl("a castle", { provider = "deepseek", features = { image_gen_provider = "custom_gone" } },
                    plugin.settings, nil, { plugin = plugin, back = function() back = back + 1 end })
                TestRunner:assertEquals(shown[1].title, "The image provider you picked can no longer be asked for images. "
                    .. "Your answer is saved as the image provider (Settings → Images → Provider)."
                    .. "\n\nMake images with:")
                TestRunner:assertEquals(shown[1].buttons[1][1].text, "OpenAI")
                shown[1].buttons[2][1].callback()  -- Cancel
                TestRunner:assertEquals(back, 1, "the popup, with all it had")
                shown[1].tap_close_callback()
                TestRunner:assertEquals(back, 2, "a tap outside, too")
            end)
            UIManager.show = real_show
            if not ok then error(err, 0) end
        end)
    end)
    TestRunner:test("with no plugin to add a key through, a run without a provider still says what is missing", function()
        withApikeys({}, function()
            local UIManager = require("ui/uimanager")
            local real_show = UIManager.show
            local shown = {}
            UIManager.show = function(_self, w) shown[#shown + 1] = w end
            local ok, err = pcall(function()
                ImageGenerator._generateImpl("a castle", { provider = "openai", features = {} }, mockSettings({}), nil, {})
                TestRunner:assertEquals(#shown, 1)
                TestRunner:assertEquals(shown[1].buttons, nil, "a notice, no question without a row")
                TestRunner:assert(tostring(shown[1].text):find("No API key found", 1, true), shown[1].text)
            end)
            UIManager.show = real_show
            if not ok then error(err, 0) end
        end)
    end)
    TestRunner:test("the first tap asks; a pick is saved as Provider and the run goes on; Cancel saves nothing", function()
        withApikeys({ gemini = "gm-real-key", xai = "xai-real-key" }, function()
            local stored = {}
            local settings = {
                readSetting = function(_self, key) return key == "features" and stored or nil end,
                saveSetting = function(_self, key, val) if key == "features" then stored = val end end,
                flush = function() end,
            }
            local UIManager = require("ui/uimanager")
            local real_show, real_generate = UIManager.show, ImageGenerator.generate
            local shown, reran = {}, nil
            UIManager.show = function(_self, w) shown[#shown + 1] = w end
            ImageGenerator.generate = function(word, config) reran = { word = word, config = config } end
            local ok, err = pcall(function()
                local config = { provider = "anthropic", features = {} }
                ImageGenerator._generateImpl("a castle", config, settings, nil, {})
                local dialog = shown[1]
                TestRunner:assert(dialog and dialog.title:find("is not one of the image providers KOAssistant knows.", 1, true),
                    "the question")
                TestRunner:assertEquals(dialog.title:sub(-#"\n\nMake images with:"), "\n\nMake images with:",
                    "the choices stand right under the question")
                TestRunner:assertEquals(#dialog.buttons, 3, "the two keyed providers and Cancel")
                TestRunner:assertEquals(dialog.buttons[1][1].text, "xAI (Grok)")
                dialog.buttons[3][1].callback()  -- Cancel
                TestRunner:assertEquals(stored.image_gen_provider, nil, "Cancel saves nothing")
                TestRunner:assertEquals(reran, nil)
                ImageGenerator._generateImpl("a castle", config, settings, nil, {})
                shown[2].buttons[2][1].callback()  -- Gemini
                TestRunner:assertEquals(stored.image_gen_provider, "gemini", "saved as Provider")
                TestRunner:assertEquals(config.features.image_gen_provider, "gemini", "in effect now")
                TestRunner:assertEquals(reran and reran.word, "a castle", "the run goes on")
            end)
            UIManager.show, ImageGenerator.generate = real_show, real_generate
            if not ok then error(err, 0) end
        end)
    end)
    TestRunner:test("providerName: the image providers by brand, the others through the plugin", function()
        TestRunner:assertEquals(ImageGenerator.providerName("openrouter"), "OpenRouter")
        TestRunner:assertEquals(ImageGenerator.providerName("xai"), "xAI (Grok)")
        local plugin = { getProviderDisplayName = function(_self, id) return id == "anthropic" and "Anthropic" or id end }
        TestRunner:assertEquals(ImageGenerator.providerName("anthropic", plugin), "Anthropic")
        TestRunner:assertEquals(ImageGenerator.providerName("anthropic"), "anthropic", "no plugin: the id")
    end)

    print("  [Images index: book associations]")
    TestRunner:test("recordImage → readIndex roundtrip; a picture without a book is recorded too", function()
        withImageIndex(function()
            ImageGenerator.recordImage("a.png",
                { file = "/books/b1.epub", title = "Book One" }, "a castle")
            ImageGenerator.recordImage("b.png", nil, "a tower")
            local index = ImageGenerator.readIndex()
            TestRunner:assertEquals(index["a.png"].book_file, "/books/b1.epub")
            TestRunner:assertEquals(index["a.png"].book_title, "Book One")
            TestRunner:assertEquals(index["a.png"].prompt, "a castle")
            TestRunner:assert(type(index["a.png"].created) == "number", "created timestamp set")
            TestRunner:assertEquals(index["b.png"].prompt, "a tower", "its prompt kept for Regenerate (S7)")
            TestRunner:assertEquals(index["b.png"].book_file, nil)
        end)
    end)
    TestRunner:test("booksWithImages counts per book and prunes stale entries", function()
        withImageIndex(function()
            touchFile("a.png")
            touchFile("b.png")
            ImageGenerator.recordImage("a.png", { file = "/books/b1.epub", title = "Book One" }, "p1")
            ImageGenerator.recordImage("b.png", { file = "/books/b1.epub", title = "Book One" }, "p2")
            ImageGenerator.recordImage("gone.png", { file = "/books/b2.epub", title = "Book Two" }, "p3")
            local books = ImageGenerator.booksWithImages()
            TestRunner:assertEquals(books["/books/b1.epub"].count, 2)
            TestRunner:assertEquals(books["/books/b1.epub"].book_title, "Book One")
            TestRunner:assert(books["/books/b1.epub"].modified > 0, "modified from created timestamps")
            TestRunner:assertEquals(books["/books/b2.epub"], nil, "stale entry not counted")
            TestRunner:assertEquals(ImageGenerator.readIndex()["gone.png"], nil, "stale entry pruned")
        end)
    end)
    TestRunner:test("booksWithImages keeps a picture without a book, uncounted", function()
        withImageIndex(function()
            touchFile("a.png")
            ImageGenerator.recordImage("a.png", nil, "p1")
            local books = ImageGenerator.booksWithImages()
            TestRunner:assertEquals(next(books), nil, "no book counted")
            TestRunner:assertEquals(ImageGenerator.readIndex()["a.png"].prompt, "p1", "not pruned")
        end)
    end)
    TestRunner:test("removeIndexEntries removes only the listed names", function()
        withImageIndex(function()
            ImageGenerator.recordImage("a.png", { file = "/books/b1.epub" }, "p1")
            ImageGenerator.recordImage("b.png", { file = "/books/b1.epub" }, "p2")
            ImageGenerator.removeIndexEntries({ "a.png", "never-there.png" })
            local index = ImageGenerator.readIndex()
            TestRunner:assertEquals(index["a.png"], nil)
            TestRunner:assert(index["b.png"] ~= nil, "unrelated entry kept")
        end)
    end)
    TestRunner:test("updateIndexForMove: move rewrites, delete unassigns, copy no-ops", function()
        withImageIndex(function()
            ImageGenerator.recordImage("a.png", { file = "/books/b1.epub" }, "p1")
            ImageGenerator.recordImage("b.png", { file = "/books/b2.epub" }, "p2")
            -- copy: images stay with the original book
            ImageGenerator.updateIndexForMove("/books/b1.epub", "/copied/b1.epub", true)
            TestRunner:assertEquals(ImageGenerator.readIndex()["a.png"].book_file, "/books/b1.epub")
            -- move: association follows the book
            ImageGenerator.updateIndexForMove("/books/b1.epub", "/moved/b1.epub", false)
            TestRunner:assertEquals(ImageGenerator.readIndex()["a.png"].book_file, "/moved/b1.epub")
            -- delete: association dropped (image kept, with its prompt, as a
            -- picture without a book)
            ImageGenerator.updateIndexForMove("/books/b2.epub", nil, false)
            TestRunner:assertEquals(ImageGenerator.readIndex()["b.png"].book_file, nil)
            TestRunner:assertEquals(ImageGenerator.readIndex()["b.png"].prompt, "p2", "the prompt stays")
            TestRunner:assertEquals(ImageGenerator.readIndex()["a.png"].book_file, "/moved/b1.epub", "other book untouched")
        end)
    end)
    TestRunner:test("updateIndexForMove: a folder's move takes the pictures of every book inside (B507)", function()
        withImageIndex(function()
            ImageGenerator.recordImage("a.png", { file = "/books/Saga/b1.epub" }, "p1")
            ImageGenerator.recordImage("b.png", { file = "/books/Saga 2/b2.epub" }, "p2")
            ImageGenerator.recordImage("c.png", nil, "p3")
            ImageGenerator.updateIndexForMove("/books/Saga", "/books/Done", false, true)
            local index = ImageGenerator.readIndex()
            TestRunner:assertEquals(index["a.png"].book_file, "/books/Done/b1.epub", "inside: follows")
            TestRunner:assertEquals(index["b.png"].book_file, "/books/Saga 2/b2.epub", "a folder named alike: stays")
            TestRunner:assertEquals(index["c.png"].book_file, nil, "a picture without a book: stays so")
        end)
    end)

    -- The image round's S1 (docs/image_round_plan.md, 2026-10-14) ------------

    print("  [Image models: defaults and retired picks]")
    TestRunner:test("resolveImageModel: default, retired, explicit", function()
        TestRunner:assertEquals(ModelLists.resolveImageModel("openai", nil), "gpt-image-2.6-flare")
        TestRunner:assertEquals(ModelLists.resolveImageModel("openai", "default"), "gpt-image-2.6-flare")
        TestRunner:assertEquals(ModelLists.resolveImageModel("gemini", ""), "gemini-nano-banana-3")
        TestRunner:assertEquals(ModelLists.resolveImageModel("xai", "grok-imagine-image-quality"),
            "grok-imagine-image-2.0", "xAI serves the retired id with 2.0")
        TestRunner:assertEquals(ModelLists.resolveImageModel("xai", "grok-imagine-image-pro"), "grok-imagine-image-2.0")
        TestRunner:assertEquals(ModelLists.resolveImageModel("gemini", "gemini-3.1-flash-image"),
            "gemini-3.1-flash-image", "a pick that only left the picker is kept")
        TestRunner:assertEquals(ModelLists.resolveImageModel("openai", "gpt-image-1"), "gpt-image-2.5-flare", "shut down 2026-10-23: the 2.5 pair replaces it")
        TestRunner:assertEquals(ModelLists.resolveImageModel("openai", "gpt-image-2"), "gpt-image-2", "a pick that only left the default slot is kept")
    end)
    TestRunner:test("_image_retired is skipped by provider iteration", function()
        for _idx, p in ipairs(ModelLists.getAllProviders()) do
            TestRunner:assert(p ~= "_image_retired", "_image_retired leaked into getAllProviders")
        end
    end)

    print("  [The request as sent (B064)]")
    -- A 3:4 e-reader screen held upright, the one Fit my screen fits below
    local SCREEN = { w = 1264, h = 1680 }
    TestRunner:test("OpenAI: the defaults (Fit my screen, Draft), JPEG, no response_format", function()
        local r = ImageGenerator.buildRequest("openai", "gpt-image-2.5-flare", "p", {}, SCREEN)
        TestRunner:assertEquals(r.url, "https://api.openai.com/v1/images/generations")
        TestRunner:assertEquals(r.key_header, "Authorization")
        TestRunner:assertEquals(r.body.model, "gpt-image-2.5-flare")
        TestRunner:assertEquals(r.body.size, "1152x1536", "the 2.5 models draw the screen's own proportions")
        TestRunner:assertEquals(r.body.quality, "low", "Draft")
        TestRunner:assertEquals(r.body.output_format, "jpeg")
        TestRunner:assertEquals(r.body.response_format, nil, "gpt-image refuses response_format")
        TestRunner:assertEquals(r.body.n, 1)
    end)
    TestRunner:test("xAI: base64 answer, the nearest ratio its model takes", function()
        local r = ImageGenerator.buildRequest("xai", "grok-imagine-image", "p", {}, SCREEN)
        TestRunner:assertEquals(r.body.response_format, "b64_json")
        TestRunner:assertEquals(r.body.aspect_ratio, "3:4")
        TestRunner:assertEquals(r.body.size, nil, "xAI refuses size")
        TestRunner:assertEquals(r.body.quality, nil, "grok-imagine-image takes no quality")
        TestRunner:assertEquals(r.body.resolution, nil)
    end)
    TestRunner:test("Gemini: model in the path, image output, the Content Filter setting", function()
        local r = ImageGenerator.buildRequest("gemini", "gemini-nano-banana-2.1", "p", {}, SCREEN)
        TestRunner:assertEquals(r.url,
            "https://generativelanguage.googleapis.com/v1beta/models/gemini-nano-banana-2.1:generateContent")
        TestRunner:assertEquals(r.key_header, "x-goog-api-key")
        TestRunner:assertEquals(r.body.contents[1].parts[1].text, "p")
        TestRunner:assertEquals(r.body.generationConfig.responseModalities[1], "IMAGE")
        TestRunner:assertEquals(r.body.generationConfig.imageConfig.aspectRatio, "3:4")
        TestRunner:assertEquals(r.body.generationConfig.imageConfig.imageSize, "1K", "Draft")
        TestRunner:assert(type(r.body.safetySettings) == "table" and #r.body.safetySettings == 4,
            "the relaxed filter, as chat requests carry it")
        local g = ImageGenerator.buildRequest("gemini", "gemini-nano-banana-2.1", "p", { gemini_safety = "google" })
        TestRunner:assertEquals(g.body.safetySettings, nil, "Google's own filter: nothing sent")
    end)

    print("  [Shape and Detail (S2)]")
    TestRunner:test("Fit my screen follows the screen as it is held; 3:4 when none is known", function()
        TestRunner:assertEquals(ImageGenerator.shapeRatio("fit", { w = 1680, h = 1264 }), 1680 / 1264)
        TestRunner:assertEquals(ImageGenerator.shapeRatio("fit", nil), 3 / 4)
        TestRunner:assertEquals(ImageGenerator.shapeRatio(nil, SCREEN), 1264 / 1680, "unset = Fit my screen")
        TestRunner:assertEquals(ImageGenerator.shapeRatio("auto", SCREEN), nil)
        local landscape = ImageGenerator.buildRequest("openai", "gpt-image-2.5-flare", "p", {}, { w = 1680, h = 1264 })
        TestRunner:assertEquals(landscape.body.size, "1536x1152")
        local wide = ImageGenerator.buildRequest("gemini", "gemini-nano-banana-2.1", "p", {}, { w = 1920, h = 1080 })
        TestRunner:assertEquals(wide.body.generationConfig.imageConfig.aspectRatio, "16:9")
    end)
    TestRunner:test("OpenAI: a custom size only for Fit my screen on the 2.5 models, held to 1:3", function()
        local r = ImageGenerator.buildRequest("openai", "gpt-image-2", "p", {}, SCREEN)
        TestRunner:assertEquals(r.body.size, "1024x1536", "older models: the nearest common size")
        r = ImageGenerator.buildRequest("openai", "gpt-image-2.5-sunburst", "p", { image_gen_shape = "square" }, SCREEN)
        TestRunner:assertEquals(r.body.size, "1024x1024", "a fixed shape is a common size")
        r = ImageGenerator.buildRequest("openai", "gpt-image-2.5-flare", "p", {}, { w = 400, h = 2000 })
        TestRunner:assertEquals(r.body.size, "512x1536", "a 1:5 screen is held to 1:3")
        r = ImageGenerator.buildRequest("openai", "gpt-image-2.5-flare", "p", {}, { w = 1072, h = 1448 })
        TestRunner:assertEquals(r.body.size, "1136x1536", "steps of 16")
        r = ImageGenerator.buildRequest("openai", "gpt-image-2.5-flare", "p", { image_gen_shape = "auto" }, SCREEN)
        TestRunner:assertEquals(r.body.size, nil, "Let the model choose: no size")
    end)
    TestRunner:test("Detail: OpenAI's quality, Best is xhigh on the 2.5 models", function()
        local function q(model, detail)
            return ImageGenerator.buildRequest("openai", model, "p", { image_gen_detail = detail }, SCREEN).body.quality
        end
        TestRunner:assertEquals(q("gpt-image-2.5-flare", "standard"), "medium")
        TestRunner:assertEquals(q("gpt-image-2.5-flare", "best"), "xhigh")
        TestRunner:assertEquals(q("gpt-image-1-mini", "best"), "high")
        TestRunner:assertEquals(q("gpt-image-1-mini", "bogus"), "low", "an unknown value reads as Draft")
    end)
    TestRunner:test("Detail: xAI 2.0's quality and resolution; Gemini's size, not Flash Lite's", function()
        local x = ImageGenerator.buildRequest("xai", "grok-imagine-image-2.0", "p", { image_gen_detail = "best" }, SCREEN)
        TestRunner:assertEquals(x.body.quality, "medium")
        TestRunner:assertEquals(x.body.resolution, "2k")
        x = ImageGenerator.buildRequest("xai", "grok-imagine-image-2.0", "p", {}, SCREEN)
        TestRunner:assertEquals(x.body.quality, "low")
        TestRunner:assertEquals(x.body.resolution, "1k")
        local g = ImageGenerator.buildRequest("gemini", "gemini-3-pro-image", "p", { image_gen_detail = "best" }, SCREEN)
        TestRunner:assertEquals(g.body.generationConfig.imageConfig.imageSize, "2K")
        local lite = ImageGenerator.buildRequest("gemini", "gemini-3.1-flash-lite-image", "p",
            { image_gen_detail = "best" }, SCREEN)
        TestRunner:assertEquals(lite.body.generationConfig.imageConfig.imageSize, nil, "Flash Lite: 1K only")
        lite = ImageGenerator.buildRequest("gemini", "gemini-3.1-flash-lite-image", "p", { image_gen_shape = "auto" }, SCREEN)
        TestRunner:assertEquals(lite.body.generationConfig.imageConfig, nil, "nothing to say: no imageConfig")
    end)
    TestRunner:test("Draft: Gemini's thinking models think as little as they can; nothing above Draft", function()
        local function thinking(model, detail)
            local r = ImageGenerator.buildRequest("gemini", model, "p", { image_gen_detail = detail }, SCREEN)
            return r.body.generationConfig.thinkingConfig
        end
        TestRunner:assertEquals(thinking("gemini-nano-banana-2.1", nil).thinkingLevel, "minimal", "Draft is the default")
        TestRunner:assertEquals(thinking("gemini-nano-banana-3", "draft").thinkingLevel, "minimal")
        TestRunner:assertEquals(thinking("gemini-nano-banana-3", "standard"), nil, "Standard: the model's own")
        -- The model a reader gets without picking one: a model round that
        -- changes it probes the level on the new model and adds its id to the
        -- list (Nano Banana 3 was the default for two weeks without it)
        local shipped = thinking(ModelLists.resolveImageModel("gemini", ""), "draft")
        TestRunner:assertEquals(shipped and shipped.thinkingLevel, "minimal",
            "the default Gemini image model draws its Draft without thinking first")
        TestRunner:assertEquals(thinking("gemini-3-pro-image", "draft").thinkingLevel, "minimal")
        TestRunner:assertEquals(thinking("gemini-nano-banana-2.1", "standard"), nil, "Standard: the model's own")
        TestRunner:assertEquals(thinking("gemini-3-pro-image", "best"), nil, "Best: the model's own")
        TestRunner:assertEquals(thinking("gemini-3.1-flash-lite-image", "draft"), nil, "Flash Lite does not think")
        TestRunner:assertEquals(thinking("gemini-nano-banana-2.2", "draft"), nil,
            "an id nobody probed gets nothing (a refused level is a 400)")
        local o = ImageGenerator.buildRequest("openrouter", "google/gemini-nano-banana-2.1", "p", {}, SCREEN)
        TestRunner:assertEquals(o.body.thinkingConfig, nil, "OpenRouter's Image API takes no thinking level")
        TestRunner:assertEquals(o.body.generationConfig, nil)
    end)
    TestRunner:test("pictureFacts: the models with one setting gray the Detail row", function()
        TestRunner:assertEquals(ImageGenerator.pictureFacts("xai", "grok-imagine-image").detail, false)
        TestRunner:assertEquals(ImageGenerator.pictureFacts("xai", "grok-imagine-image-2026-03-02").detail, false,
            "a dated id is 1.0")
        TestRunner:assertEquals(ImageGenerator.pictureFacts("xai", "grok-imagine-image-2.0").detail, true)
        TestRunner:assertEquals(ImageGenerator.pictureFacts("gemini", "gemini-3.1-flash-lite-image").detail, false)
        TestRunner:assertEquals(ImageGenerator.pictureFacts("gemini", "gemini-nano-banana-2.1").detail, true)
        TestRunner:assertEquals(ImageGenerator.pictureFacts("openai", "gpt-image-1").detail, true)
        local shapes = { portrait = true, landscape = true, square = true }
        for shape in pairs(shapes) do
            for _idx, p in ipairs({ "xai", "gemini" }) do
                local model = ModelLists.getDefaultImageModel(p)
                local r = ImageGenerator.buildRequest(p, model, "p", { image_gen_shape = shape }, SCREEN)
                local ratio = r.body.aspect_ratio or r.body.generationConfig.imageConfig.aspectRatio
                TestRunner:assertEquals(ratio, ({ portrait = "2:3", landscape = "3:2", square = "1:1" })[shape],
                    p .. " " .. shape)
            end
        end
    end)
    TestRunner:test("a provider with no image endpoint builds nothing", function()
        TestRunner:assertEquals(ImageGenerator.buildRequest("anthropic", "x", "p", {}), nil)
    end)

    print("  [OpenRouter (S3)]")
    TestRunner:test("OpenRouter's list and the default; it draws under Follow main provider", function()
        TestRunner:assertEquals(ModelLists.getDefaultImageModel("openrouter"), "openai/gpt-image-2.5-flare")
        TestRunner:assertEquals(#ModelLists.getImageModels("openrouter"), 9)
        withApikeys({ openrouter = "sk-or-real-key" }, function()
            local settings = mockSettings({})
            TestRunner:assertEquals(ImageGenerator.effectiveProvider({}, "openrouter", settings), "openrouter")
            TestRunner:assertEquals(ImageGenerator.effectiveProvider({ image_gen_provider = "openrouter" },
                "anthropic", settings), "openrouter")
        end)
    end)
    TestRunner:test("OpenRouter: the request at the defaults, the app's headers, no key in the body", function()
        local r = ImageGenerator.buildRequest("openrouter", "openai/gpt-image-2.5-flare", "p", {}, SCREEN)
        TestRunner:assertEquals(r.url, "https://openrouter.ai/api/v1/images")
        TestRunner:assertEquals(r.key_header, "Authorization")
        TestRunner:assertEquals(r.body.model, "openai/gpt-image-2.5-flare")
        TestRunner:assertEquals(r.body.aspect_ratio, "3:4", "Fit my screen: the nearest listed ratio")
        TestRunner:assertEquals(r.body.quality, "low", "Draft")
        TestRunner:assertEquals(r.body.output_format, "jpeg", "flare answers JPEG (probed)")
        TestRunner:assertEquals(r.body.resolution, nil, "flare lists no resolution")
        TestRunner:assertEquals(r.body.n, nil)
        TestRunner:assertEquals(r.headers["X-Title"], "KOAssistant")
    end)
    TestRunner:test("OpenRouter: Detail as each model's quality and resolution", function()
        local function body(model, detail, shape)
            return ImageGenerator.buildRequest("openrouter", model, "p",
                { image_gen_detail = detail, image_gen_shape = shape }, SCREEN).body
        end
        TestRunner:assertEquals(body("openai/gpt-image-2.5-flare", "standard").quality, "medium")
        TestRunner:assertEquals(body("openai/gpt-image-2.5-flare", "best").quality, "xhigh")
        local flux = body("black-forest-labs/flux-3-image", "draft")
        TestRunner:assertEquals(flux.resolution, "1K")
        TestRunner:assertEquals(flux.quality, nil)
        TestRunner:assertEquals(flux.output_format, nil, "FLUX 3 refuses output_format (probed)")
        TestRunner:assertEquals(body("black-forest-labs/flux-3-image", "best").resolution, "2K")
        local klein = body("black-forest-labs/flux-3-image-klein", "draft")
        TestRunner:assertEquals(klein.resolution, "1K", "Klein: as probed (6 s, $0.009)")
        TestRunner:assertEquals(klein.aspect_ratio, "3:4")
        TestRunner:assertEquals(klein.output_format, "jpeg", "Klein lists jpeg and png (catalog 2026-12-08)")
        TestRunner:assertEquals(body("black-forest-labs/flux-3-image-klein", "best").resolution, "2K")
        TestRunner:assertEquals(body("bytedance-seed/seedream-5-0-flash", "best").resolution, "2K")
        local recraft = body("recraft/recraft-v4.1-flash", "best", "landscape")
        TestRunner:assertEquals(recraft.resolution, nil)
        TestRunner:assertEquals(recraft.quality, nil)
        TestRunner:assertEquals(recraft.aspect_ratio, "3:2", "Landscape exactly: Recraft lists 3:2 since (catalog 2026-12-08)")
        TestRunner:assertEquals(body("google/gemini-nano-banana-2.1", "draft", "auto").aspect_ratio, nil,
            "Let the model choose: none")
    end)
    TestRunner:test("OpenRouter: a More models… pick takes its stored lists; the Detail row follows them", function()
        local features = { image_gen_openrouter_caps = { model = "x-ai/grok-imagine-image-2.0",
            ratios = { "1:1", "3:4", "auto" }, resolutions = { "1K", "2K" }, qualities = { "low", "medium" } } }
        features.image_gen_detail = "best"
        local b = ImageGenerator.buildRequest("openrouter", "x-ai/grok-imagine-image-2.0", "p", features, SCREEN).body
        TestRunner:assertEquals(b.aspect_ratio, "3:4")
        TestRunner:assertEquals(b.quality, "medium", "no xhigh or high: the best it lists")
        TestRunner:assertEquals(b.resolution, "2K")
        TestRunner:assertEquals(ImageGenerator.pictureFacts("openrouter", "x-ai/grok-imagine-image-2.0", features).detail,
            true)
        -- the stored lists belong to their model only
        local other = ImageGenerator.buildRequest("openrouter", "meta/muse-image", "p", features, SCREEN).body
        TestRunner:assertEquals(other.aspect_ratio, nil)
        TestRunner:assertEquals(other.quality, nil)
        TestRunner:assertEquals(ImageGenerator.pictureFacts("openrouter", "meta/muse-image", features).detail, false)
        TestRunner:assertEquals(ImageGenerator.pictureFacts("openrouter", "recraft/recraft-v4.1-flash").detail, false,
            "Recraft takes no Detail")
        TestRunner:assertEquals(ImageGenerator.pictureFacts("openrouter", "krea/krea-2-medium", { image_gen_openrouter_caps =
            { model = "krea/krea-2-medium", resolutions = { "1K" } } }).detail, false, "one resolution: no Detail")
    end)
    TestRunner:test("OpenRouter's catalog: models with their parameters; vector-only makers left out", function()
        local body = '{"data":['
            .. '{"id":"b/two","name":"B: Two","supported_parameters":{"aspect_ratio":{"type":"enum","values":["1:1","auto"]},'
            .. '"resolution":{"type":"enum","values":["768","1.5K"]},"n":{"type":"range","min":1,"max":1}}},'
            .. '{"id":"a/one","name":"A: One","supported_parameters":{"quality":{"type":"enum","values":["low","high"]}}},'
            .. '{"id":"r/vector","name":"R: Vector","supported_parameters":{"output_format":{"type":"enum","values":["svg"]}}},'
            .. '{"name":"no id"}]}'
        local models = ImageGenerator.parseOpenRouterCatalog(body)
        TestRunner:assertEquals(#models, 2)
        TestRunner:assertEquals(models[1].id, "a/one", "sorted by id")
        TestRunner:assertEquals(models[1].facts.qualities[2], "high")
        TestRunner:assertEquals(models[2].name, "B: Two")
        TestRunner:assertEquals(models[2].facts.resolutions[2], "1.5K")
        TestRunner:assertEquals(ImageGenerator.parseOpenRouterCatalog("not json"), nil)
        -- a resolution between the listed ones goes to the nearest: 1.5K for Best (2K), 768 is nearer 1K than 1.5K is
        local caps = models[2].facts
        caps.model = "b/two"
        local b = ImageGenerator.buildRequest("openrouter", "b/two", "p",
            { image_gen_openrouter_caps = caps, image_gen_detail = "best" }, SCREEN).body
        TestRunner:assertEquals(b.resolution, "1.5K")
        b = ImageGenerator.buildRequest("openrouter", "b/two", "p", { image_gen_openrouter_caps = caps }, SCREEN).body
        TestRunner:assertEquals(b.resolution, "768")
        TestRunner:assertEquals(b.aspect_ratio, "1:1", "the only ratio it lists")
    end)
    TestRunner:test("OpenRouter's answer: data[].b64_json with its media_type", function()
        local r = ImageGenerator.parseResponse("openrouter",
            '{"created":1,"data":[{"b64_json":"JPEGBYTES","media_type":"image/jpeg"}],"usage":{"cost":0.0059}}')
        TestRunner:assertEquals(r.bytes, "JPEGBYTES")
        TestRunner:assertEquals(ImageGenerator.errorMessage(400,
            '{"error":{"message":"Black Forest Labs FLUX 3 Image does not support: output_format.","code":400}}'),
            "HTTP 400: Black Forest Labs FLUX 3 Image does not support: output_format.")
    end)

    print("  [The answer read (B064, B459)]")
    -- mime.unb64 is a passthrough stub in this file: the "base64" is the bytes
    TestRunner:test("OpenAI-style: b64_json, a link, nothing", function()
        local r = ImageGenerator.parseResponse("openai", '{"data":[{"b64_json":"PNGBYTES"}]}')
        TestRunner:assertEquals(r.bytes, "PNGBYTES")
        r = ImageGenerator.parseResponse("xai", '{"data":[{"url":"https://x.ai/i.jpg"}]}')
        TestRunner:assertEquals(r.url, "https://x.ai/i.jpg")
        local none, msg = ImageGenerator.parseResponse("openai", '{"data":[]}')
        TestRunner:assertEquals(none, nil)
        TestRunner:assert(type(msg) == "string" and msg ~= "", "a message")
        none, msg = ImageGenerator.parseResponse("openai", "not json")
        TestRunner:assertEquals(none, nil)
        TestRunner:assert(type(msg) == "string" and msg ~= "", "a message for a broken answer")
    end)
    TestRunner:test("an error inside a 200 answer is worded", function()
        local r, msg = ImageGenerator.parseResponse("openai", '{"error":{"message":"Billing hard limit"}}')
        TestRunner:assertEquals(r, nil)
        TestRunner:assert(msg:find("Billing hard limit", 1, true), msg)
    end)
    TestRunner:test("Gemini: the image part; the model's text and thoughts are not the image", function()
        local r = ImageGenerator.parseResponse("gemini", '{"candidates":[{"finishReason":"STOP","content":{"parts":['
            .. '{"text":"thinking","thought":true},{"text":"Here is the picture"},'
            .. '{"inlineData":{"mimeType":"image/jpeg","data":"JPEGBYTES"}}]}}]}')
        TestRunner:assertEquals(r.bytes, "JPEGBYTES")
    end)
    TestRunner:test("Gemini without a picture names its reason (B459)", function()
        local _r, msg = ImageGenerator.parseResponse("gemini",
            '{"candidates":[{"finishReason":"IMAGE_SAFETY","content":{"parts":[{"text":"I cannot draw that."}]}}]}')
        TestRunner:assert(msg:find("IMAGE_SAFETY", 1, true) and msg:find("I cannot draw that.", 1, true), msg)
        _r, msg = ImageGenerator.parseResponse("gemini", '{"promptFeedback":{"blockReason":"PROHIBITED_CONTENT"}}')
        TestRunner:assert(msg:find("PROHIBITED_CONTENT", 1, true), msg)
        _r, msg = ImageGenerator.parseResponse("gemini",
            '{"candidates":[{"finishReason":"STOP","content":{"parts":[{"text":"Here is"},{"text":"secret","thought":true}]}}]}')
        TestRunner:assert(msg:find("without a picture", 1, true) and msg:find("Here is", 1, true)
            and not msg:find("secret", 1, true), msg)
    end)
    TestRunner:test("errorMessage: the provider's words; OpenAI moderation named with its stage", function()
        local m = ImageGenerator.errorMessage(400, '{"error":{"code":"moderation_blocked",'
            .. '"message":"Your request was rejected","moderation_details":{"moderation_stage":"output"}}}')
        TestRunner:assert(m:find("picture it made", 1, true) and m:find("Your request was rejected", 1, true), m)
        m = ImageGenerator.errorMessage(400, '{"error":{"code":"moderation_blocked","message":"x",'
            .. '"moderation_details":{"moderation_stage":"input"}}}')
        TestRunner:assert(m:find("refused the prompt", 1, true), m)
        TestRunner:assertEquals(ImageGenerator.errorMessage(401, '{"error":{"message":"Incorrect API key"}}'),
            "HTTP 401: Incorrect API key")
        TestRunner:assertEquals(ImageGenerator.errorMessage(500, "upstream down"), "HTTP 500: upstream down")
    end)
    TestRunner:test("imageExtension: the file type from the bytes", function()
        TestRunner:assertEquals(ImageGenerator.imageExtension("\255\216\255\224rest"), "jpg")
        TestRunner:assertEquals(ImageGenerator.imageExtension("\137PNG\r\n\26\nrest"), "png")
        TestRunner:assertEquals(ImageGenerator.imageExtension("RIFF\0\0\0\0WEBPVP8 "), "webp")
        TestRunner:assertEquals(ImageGenerator.imageExtension("??"), "png", "unknown = png")
    end)

    print("  [The plain prompt (B461, P7, the nearby_text kind; B1007)]")
    -- The line a passage's and an X-Ray entry's plain prompt ends with, as a
    -- written one does
    local NO_TEXT = require("koassistant.images.prompt_writer").NO_TEXT
    TestRunner:test("a passage as it is: the style, the note, the passage, the text around, the book, the no-text line", function()
        TestRunner:assertEquals(ImageGenerator.buildPrompt("Mara ran.", { book_metadata = { title = "T", author = "A" },
            window = { prev = "Before it.", next = " After it." }, note = "  from\n behind  " }, { image_gen_style = "film" }),
            "A cinematic film still.\n\nfrom behind\n\nMara ran.\n\n"
            .. "For context, not part of the picture:\nBefore this moment: Before it.\nAfter this moment: After it.\n\n"
            .. "In the time and place of T by A.\n\n" .. NO_TEXT)
        -- each part only when there is something for it
        TestRunner:assertEquals(ImageGenerator.buildPrompt("Mara ran.", {}, {}), "An illustration.\n\nMara ran.\n\n" .. NO_TEXT,
            "the default style in the words a plain prompt has for it, never \"a book illustration\"")
        TestRunner:assertEquals(ImageGenerator.buildPrompt("Mara ran.", { window = { prev = "Before it." } }, { image_gen_style = "none" }),
            "Mara ran.\n\nFor context, not part of the picture:\nBefore this moment: Before it.\n\n" .. NO_TEXT,
            "Style None says nothing about the look")
        -- it describes the picture and orders nothing: a small model draws an order's words
        local p = ImageGenerator.buildPrompt("Mara ran.", { book_metadata = { title = "T", author = "A" } }, {})
        for _idx, word in ipairs({ "Create", "Illustrate", "do not", "match the" }) do
            TestRunner:assert(not p:find(word, 1, true), word .. " in: " .. p)
        end
    end)
    TestRunner:test("Book info level: None drops the identity, Title keeps the title", function()
        local opts = { book_metadata = { title = "T", author = "A" } }
        local p = ImageGenerator.buildPrompt("sel", opts, {})
        TestRunner:assert(p:find("\n\nIn the time and place of T by A.\n\n", 1, true), p)
        opts.book_info_level = "title"
        p = ImageGenerator.buildPrompt("sel", opts, {})
        TestRunner:assert(p:find("\n\nIn the time and place of T.\n\n", 1, true), p)
        opts.book_info_level = "full"
        p = ImageGenerator.buildPrompt("sel", opts, {})
        TestRunner:assert(p:find("of T by A.", 1, true), "Full sends both")
        opts.book_info_level = "none"
        p = ImageGenerator.buildPrompt("sel", opts, {})
        TestRunner:assert(not p:find("time and place", 1, true), "nothing names the book: " .. p)
        opts.book_info_level = "full"
        p = ImageGenerator.buildPrompt("sel", opts, { image_gen_frame_identity = false })
        TestRunner:assert(not p:find("time and place", 1, true), "Include book title/author off: " .. p)
    end)
    TestRunner:test("a file name standing in for a missing title is no time and place (B995)", function()
        local scan = { title = "scan 1", author = "A", title_from_filename = true }
        local p = ImageGenerator.buildPrompt("Mara ran.", { book_metadata = scan }, {})
        TestRunner:assert(not p:find("scan 1", 1, true) and not p:find("time and place", 1, true), p)
        TestRunner:assertEquals(ImageGenerator.namedBook({ book_metadata = scan }, {}), nil, "nor does the writer read it")
        -- what the writer and the plain prompt may name, one rule for both
        local function named(opts, features)
            local book = ImageGenerator.namedBook(opts, features or {})
            return book and book.title .. "/" .. tostring(book.author) or nil
        end
        local work = { title = "T", author = "A" }
        TestRunner:assertEquals(named({ book_metadata = work }), "T/A")
        TestRunner:assertEquals(named({ book_metadata = work, book_info_level = "title" }), "T/nil", "Title only")
        TestRunner:assertEquals(named({ book_metadata = work, book_info_level = "none" }), nil)
        TestRunner:assertEquals(named({ book_metadata = work }, { image_gen_frame_identity = false }), nil)
        TestRunner:assertEquals(named({ book_metadata = { title = "T", author = "" } }), "T/nil", "no author")
    end)
    TestRunner:test("the text after the selection follows the clamp", function()
        local window = { prev = "Before it.", next = " rest of the sentence. Next sentence.\nNext paragraph." }
        local p = ImageGenerator.buildPrompt("sel", { window = window, after_limit = "sentence" }, {})
        TestRunner:assert(p:find("rest of the sentence.", 1, true) and not p:find("Next sentence", 1, true), p)
        p = ImageGenerator.buildPrompt("sel", { window = window, after_limit = "paragraph" }, {})
        TestRunner:assert(p:find("Next sentence.", 1, true) and not p:find("Next paragraph", 1, true), p)
        p = ImageGenerator.buildPrompt("sel", { window = window, after_limit = "none" }, {})
        TestRunner:assert(p:find("Before it.", 1, true) and not p:find("rest of", 1, true), p)
        p = ImageGenerator.buildPrompt("sel", { window = window }, {})
        TestRunner:assert(p:find("Next paragraph.", 1, true), "no limit: all of it")
    end)
    TestRunner:test("the plain prompt keeps about 400 characters a side; the writer reads more of the same window", function()
        local window = { prev = string.rep("b", 3000), next = string.rep("c", 3000) }
        -- the mock's util answers nil to everything; ASCII needs no repair
        local util = require("util")
        local had = rawget(util, "fixUtf8")
        util.fixUtf8 = function(s) return s end
        local p = ImageGenerator.buildPrompt("sel", { window = window }, {})
        util.fixUtf8 = had
        TestRunner:assert(p:find("Before this moment: …" .. string.rep("b", 400) .. "\nAfter this moment: "
            .. string.rep("c", 400) .. "…\n", 1, true)
            and not p:find(string.rep("b", 401), 1, true), "the plain prompt's slice: " .. #p)
        local m = require("koassistant.images.prompt_writer").material({ passage = "sel",
            around = { before = window.prev, after = window.next } })
        TestRunner:assert(m:find(string.rep("b", 1000), 1, true) and not m:find(string.rep("b", 1001), 1, true),
            "the writer's block: " .. #m)
    end)
    TestRunner:test("allowedMaterial: the text around goes only where nearby_text is allowed for every recipient", function()
        local spec = { features = {}, recipients = { "anthropic", "openai" }, window = true }
        TestRunner:assertEquals(ImageGenerator.allowedMaterial(spec).around, true, "Allow by default")
        spec.book = { nearby_text = false }
        TestRunner:assertEquals(ImageGenerator.allowedMaterial(spec).around, false, "a book's Never drops it")
        spec.book = nil
        spec.features = { nearby_text_sharing = "ask" }
        TestRunner:assertEquals(ImageGenerator.allowedMaterial(spec).around, false, "Ask is not yet allowed")
        spec.features._data_once = { book = "/b.epub", kinds = { nearby_text = true } }
        spec.path = "/b.epub"
        TestRunner:assertEquals(ImageGenerator.allowedMaterial(spec).around, true, "Allow once covers both")
        TestRunner:assertEquals(ImageGenerator.allowedMaterial({ features = {}, recipients = { "openai" } }).around,
            false, "no window, nothing to send")
    end)
    TestRunner:test("allowedMaterial: X-Ray descriptions by the kinds they were made from", function()
        local stored = { used_book_text = true, used_highlights = true }
        local spec = { features = { enable_book_text_extraction = true, enable_highlights_sharing = true },
            recipients = { "anthropic", "openai" }, stored = stored }
        TestRunner:assertEquals(ImageGenerator.allowedMaterial(spec).stored, true)
        spec.features.enable_highlights_sharing = nil
        TestRunner:assertEquals(ImageGenerator.allowedMaterial(spec).stored, false,
            "made with highlights, highlights on Ask: not yet")
        spec.stored = { used_book_text = true, used_highlights = false }
        TestRunner:assertEquals(ImageGenerator.allowedMaterial(spec).stored, true, "highlights not used: text alone")
        spec.book = { book_text = false }
        TestRunner:assertEquals(ImageGenerator.allowedMaterial(spec).stored, false, "the book's Never")
    end)
    TestRunner:test("the question resolves a kind across both recipients (the strictest)", function()
        local DataAccess = require("koassistant.ui.data_access")
        local features = { trusted_providers = { "anthropic" }, nearby_text_sharing = "ask" }
        local needs = DataAccess.needsFor(nil, { features = features, kinds = { "nearby_text" },
            providers = { "anthropic", "openai" }, required = false, book = {} })
        TestRunner:assertEquals(needs[1].state, "ask", "trusted Anthropic allows, OpenAI asks: ask")
        needs = DataAccess.needsFor(nil, { features = features, kinds = { "nearby_text" },
            providers = { "anthropic" }, book = {} })
        TestRunner:assertEquals(needs[1].state, "allow", "the trusted column alone")
        needs = DataAccess.needsFor(nil, { features = features, kinds = { "nearby_text" },
            providers = { "anthropic", "openai" }, book = { nearby_text = false } })
        TestRunner:assertEquals(needs[1].state, "never")
        TestRunner:assertEquals(needs[1].layer, "book")
    end)

    TestRunner:test("the question with one unknown provider still resolves (the X-Ray askers pass none)", function()
        local DataAccess = require("koassistant.ui.data_access")
        local needs = DataAccess.needsFor({}, { kinds = { "book_text" }, required = true, features = {} })
        TestRunner:assertEquals(needs[1].state, "ask", "book text on Ask, no provider known: ask")
        needs = DataAccess.needsFor({}, { kinds = { "book_text" }, features = { enable_book_text_extraction = "never" } })
        TestRunner:assertEquals(needs[1].state, "never")
    end)

    print("  [An X-Ray entry's plain prompt (S8, B1007)]")
    TestRunner:test("buildEntryPrompt: a portrait, a view or a scene by the entry's kind; a kept look in the description's place", function()
        local book = { title = "T", author = "A" }
        TestRunner:assertEquals(ImageGenerator.buildEntryPrompt({ name = "Solitude", type = "idea", description = "Living apart." },
            { book_metadata = book }, {}),
            "An illustration.\n\nA scene of Solitude: Living apart.\n\nIn the time and place of T by A.\n\n" .. NO_TEXT)
        TestRunner:assertEquals(ImageGenerator.buildEntryPrompt({ name = "Mara", type = "person", description = "Turned the ship away." },
            { book_metadata = book, book_info_level = "none", look = " A tall\ngirl. ", note = "at dusk" }, { image_gen_style = "ink" }),
            "An ink drawing.\n\nat dusk\n\nA portrait of Mara: A tall girl.\n\n" .. NO_TEXT, "not what she did, and no book")
        TestRunner:assertEquals(ImageGenerator.buildEntryPrompt({ name = "Hollowmere", type = "place" }, {}, { image_gen_style = "none" }),
            "A view of Hollowmere\n\n" .. NO_TEXT, "the name alone; no style")
        -- a layout says itself what kind of picture it is
        TestRunner:assertEquals(ImageGenerator.buildEntryPrompt({ name = "Mara", type = "person", description = "A red scarf." }, {},
            { image_gen_layout = "storyboard" }),
            "A wordless storyboard of three or four panels in reading order.\n\nMara: A red scarf.\n\n" .. NO_TEXT)
    end)
    TestRunner:test("promptShown: the provenance line first", function()
        TestRunner:assertEquals(ImageGenerator.promptShown("the prompt", "Prompt written by m from: the passage."),
            "Prompt written by m from: the passage.\n\nthe prompt")
        TestRunner:assertEquals(ImageGenerator.promptShown("the prompt", nil), "the prompt")
    end)
    TestRunner:test("recordImage keeps the provenance beside the prompt", function()
        withImageIndex(function()
            ImageGenerator.recordImage("c.jpg", { file = "/books/b1.epub", title = "B" }, "p", "Prompt written by m.")
            TestRunner:assertEquals(ImageGenerator.readIndex()["c.jpg"].provenance, "Prompt written by m.")
        end)
    end)
    TestRunner:test("writerConfig: the writer's provider and model, its system text, no web, no stream, reasoning off", function()
        local configuration = { provider = "anthropic", model = "claude-big",
            provider_settings = { anthropic = { model = "claude-big" } },
            features = { enable_web_search = true, enable_streaming = true } }
        local cfg, sent = ImageGenerator.writerConfig(configuration, "anthropic", "claude-haiku-5-5", "SYSTEM")
        TestRunner:assertEquals(cfg.provider, "anthropic")
        TestRunner:assertEquals(cfg.model, "claude-haiku-5-5")
        TestRunner:assertEquals(sent, "claude-haiku-5-5")
        TestRunner:assertEquals(cfg.system.text, "SYSTEM")
        TestRunner:assertEquals(cfg.features.enable_web_search, false)
        TestRunner:assertEquals(cfg.features.enable_streaming, false)
        TestRunner:assertEquals(cfg.features._suppress_loading_dialog, true)
        TestRunner:assertEquals(cfg.api_params.thinking and cfg.api_params.thinking.type, "disabled", "reasoning off")
        TestRunner:assertEquals(configuration.provider_settings.anthropic.model, "claude-big",
            "the shared per-provider table untouched")
        TestRunner:assertEquals(configuration.features.enable_web_search, true, "the shared features untouched")
        cfg = ImageGenerator.writerConfig(configuration, "gemini", "gemini-fast", "S")
        TestRunner:assertEquals(cfg.provider, "gemini", "a tier pin's provider")
        TestRunner:assertEquals(cfg.model, "gemini-fast")
        cfg = ImageGenerator.writerConfig(configuration, "anthropic", nil, "S")
        TestRunner:assertEquals(cfg.model, "claude-big", "no fast model: the chat model as configured")
    end)

    print("  [The run: the question, the writer, the picture (S5)]")
    -- The run with the requests stubbed: the writer's router call is
    -- answered here, the image request is captured where it is built
    local function withRun(answer, fn)
        local UIManager = require("ui/uimanager")
        local ffiutil = require("ffi/util")
        local saved = {
            gq = package.loaded["koassistant.request.gpt_query"],
            sh = package.loaded["koassistant.request.stream_handler"],
            show = UIManager.show, unschedule = UIManager.unschedule,
            run = ffiutil.runInSubProcess, build = ImageGenerator.buildRequest,
            network = package.loaded["ui/network/manager"],
        }
        package.loaded["ui/network/manager"] = { runWhenConnected = function(_self, run) run() end }
        UIManager.unschedule = function() end
        local cap = { shown = {} }
        package.loaded["koassistant.request.gpt_query"] = {
            query = function(messages, cfg, cb)
                cap.writer = { messages = messages, cfg = cfg }
                if answer == false then cb(false, nil, "HTTP 500: upstream down") else cb(true, answer) end
            end,
        }
        package.loaded["koassistant.request.stream_handler"] = {
            showToolStatusDialog = function(o)
                cap.status = o
                return { setText = function(t) cap.status_text = t end, close = function() cap.closed = true end }
            end,
            createWaitingAnimation = function()
                return { getNextFrame = function() return "." end, reset = function() end }
            end,
        }
        UIManager.show = function(_self, w) cap.shown[#cap.shown + 1] = w end
        ffiutil.runInSubProcess = function() return nil end
        ImageGenerator.buildRequest = function(provider, model, prompt, ...)
            cap.image = { provider = provider, model = model, prompt = prompt }
            return saved.build(provider, model, prompt, ...)
        end
        local ok, err = pcall(fn, cap)
        package.loaded["koassistant.request.gpt_query"] = saved.gq
        package.loaded["koassistant.request.stream_handler"] = saved.sh
        package.loaded["ui/network/manager"] = saved.network
        UIManager.show, ffiutil.runInSubProcess, ImageGenerator.buildRequest = saved.show, saved.run, saved.build
        UIManager.unschedule = saved.unschedule
        if not ok then error(err, 0) end
    end
    local function config(features)
        return { provider = "anthropic", features = features or {} }
    end
    TestRunner:test("writer on: the writer's request, then its paragraph as the image prompt", function()
        withApikeys({ openai = "sk-real-key" }, function()
            withRun("A girl in a red scarf on black rocks.", function(cap)
                ImageGenerator._askAndRun("openai", "Mara ran to the rocks.", config(), mockSettings({}), nil,
                    { note = "from behind", background = "Cornwall", spoiler = true,
                      book_metadata = { title = "T", author = "A" } })
                local w = cap.writer
                TestRunner:assert(w, "the writer was asked")
                TestRunner:assertEquals(w.cfg.provider, "anthropic", "the chat provider's")
                TestRunner:assertEquals(w.cfg.features._suppress_loading_dialog, true)
                TestRunner:assert(w.cfg.system.text:find("has not finished the book", 1, true), "spoiler rule")
                local material = w.messages[#w.messages].content
                TestRunner:assert(material:find("<passage>Mara ran to the rocks.</passage>", 1, true), material)
                TestRunner:assert(material:find("<reader_note>from behind</reader_note>", 1, true), material)
                TestRunner:assert(material:find("<background>Cornwall</background>", 1, true), material)
                TestRunner:assert(material:find('<book title="T" author="A"/>', 1, true), material)
                TestRunner:assertEquals(cap.image.provider, "openai")
                TestRunner:assertEquals(cap.image.prompt,
                    "A girl in a red scarf on black rocks. The picture contains no text, letters, titles or captions.")
                TestRunner:assert(cap.status_text:find("Generating image with OpenAI", 1, true), cap.status_text)
            end)
        end)
    end)
    TestRunner:test("Storyboard: the writer gets the layout's rule for a passage; the framed prompt its words", function()
        withApikeys({ openai = "sk-real-key" }, function()
            withRun("First panel: a girl runs. Second panel: she reaches the rocks.", function(cap)
                ImageGenerator._askAndRun("openai", "Mara ran to the rocks. She climbed.",
                    config({ image_gen_layout = "storyboard" }), mockSettings({}), nil, {})
                TestRunner:assert(cap.writer.cfg.system.text:find("- The style is a storyboard", 1, true),
                    "the rule is in the writer's instructions")
                local material = cap.writer.messages[#cap.writer.messages].content
                TestRunner:assert(material:find("<style>a wordless storyboard of three or four panels in reading order</style>", 1, true),
                    material)
            end)
            -- with a look (B882): the rule stays, the look follows the layout's words
            withRun("First panel: a girl runs. Second panel: she reaches the rocks.", function(cap)
                ImageGenerator._askAndRun("openai", "Mara ran to the rocks. She climbed.",
                    config({ image_gen_layout = "storyboard", image_gen_style = "watercolor" }), mockSettings({}), nil, {})
                TestRunner:assert(cap.writer.cfg.system.text:find("- The style is a storyboard", 1, true),
                    "the rule is in the writer's instructions")
                local material = cap.writer.messages[#cap.writer.messages].content
                TestRunner:assert(material:find("<style>a wordless storyboard of three or four panels in reading order, drawn as a watercolor painting</style>", 1, true),
                    material)
            end)
            -- Map or diagram has no rule: its words, and the look's
            withRun("A map of the coast.", function(cap)
                ImageGenerator._askAndRun("openai", "The road ran north from the ford.",
                    config({ image_gen_layout = "map", image_gen_style = "ink" }), mockSettings({}), nil, {})
                TestRunner:assert(not cap.writer.cfg.system.text:find("storyboard", 1, true), "no rule")
                local material = cap.writer.messages[#cap.writer.messages].content
                TestRunner:assert(material:find("<style>a map or diagram, drawn as an ink drawing</style>", 1, true), material)
            end)
            -- One scene with another style: the instructions as they were
            withRun("A girl on black rocks.", function(cap)
                ImageGenerator._askAndRun("openai", "Mara ran.", config({ image_gen_style = "film" }), mockSettings({}), nil, {})
                TestRunner:assert(not cap.writer.cfg.system.text:find("storyboard", 1, true), "no rule")
                local material = cap.writer.messages[#cap.writer.messages].content
                TestRunner:assert(material:find("<style>a cinematic film still</style>", 1, true), material)
            end)
            -- an X-Ray entry: the entry's instructions without the rule (it
            -- has no moments), the layout's words still in its material
            withRun("A girl in a red scarf.", function(cap)
                ImageGenerator._askAndRun("openai", "Mara", config({ image_gen_layout = "storyboard",
                    enable_book_text_extraction = true }), mockSettings({}),
                    nil, { entry = { name = "Mara", type = "person", description = "A red scarf." } })
                TestRunner:assert(cap.writer, "the writer was asked")
                local system = cap.writer.cfg.system.text
                TestRunner:assert(system:find("<entry_to_draw>", 1, true), "the entry's instructions")
                TestRunner:assert(not system:find("- The style is a storyboard", 1, true), "no rule for an entry")
                local material = cap.writer.messages[#cap.writer.messages].content
                TestRunner:assert(material:find("<style>a wordless storyboard of three or four panels in reading order</style>", 1, true),
                    material)
            end)
            -- the writer off: the layout's words open the prompt, the look's after them
            withRun("unused", function(cap)
                ImageGenerator._askAndRun("openai", "Mara ran.", config({ image_gen_writer = false,
                    image_gen_layout = "storyboard" }), mockSettings({}), nil, {})
                TestRunner:assertEquals(cap.image.prompt,
                    "A wordless storyboard of three or four panels in reading order.\n\nMara ran.\n\n" .. NO_TEXT)
            end)
            withRun("unused", function(cap)
                ImageGenerator._askAndRun("openai", "Mara ran.", config({ image_gen_writer = false,
                    image_gen_layout = "map", image_gen_style = "woodcut" }), mockSettings({}), nil, {})
                TestRunner:assertEquals(cap.image.prompt, "A map or diagram, drawn as a woodcut print.\n\nMara ran.\n\n" .. NO_TEXT)
            end)
        end)
    end)
    TestRunner:test("Prompt template…: Storyboard's rule in the writer's instructions, its words in front without the writer", function()
        local rule = require("koassistant.images.prompt_writer").styleRule({ image_gen_layout = "storyboard" })
        local text = ImageGenerator.promptTemplateText({ image_gen_layout = "storyboard" })
        TestRunner:assert(text:find(rule, 1, true), "the rule is shown")
        TestRunner:assert(not ImageGenerator.promptTemplateText({ image_gen_style = "film" }):find(rule, 1, true),
            "another style: no rule")
        local plain = ImageGenerator.promptTemplateText({ image_gen_layout = "storyboard", image_gen_writer = false })
        TestRunner:assert(not plain:find(rule, 1, true), "the writer off: no writer, no rule")
        TestRunner:assert(plain:find("^A wordless storyboard of three or four panels in reading order%.\n\n"), plain)
    end)
    TestRunner:test("a writer that fails leaves the plain prompt, said in one line", function()
        withApikeys({ openai = "sk-real-key" }, function()
            withRun(false, function(cap)
                ImageGenerator._askAndRun("openai", "Mara ran to the rocks.", config(), mockSettings({}), nil,
                    { book_metadata = { title = "T", author = "A" } })
                TestRunner:assertEquals(cap.image.prompt,
                    "An illustration.\n\nMara ran to the rocks.\n\nIn the time and place of T by A.\n\n" .. NO_TEXT)
                TestRunner:assert(cap.status_text:find("The prompt writer failed (HTTP 500: upstream down)", 1, true),
                    cap.status_text)
                TestRunner:assert(cap.status_text:find("drawing from the passage as it is", 1, true), cap.status_text)
            end)
        end)
    end)
    TestRunner:test("writer off: no writer request, the plain prompt", function()
        withApikeys({ openai = "sk-real-key" }, function()
            withRun("unused", function(cap)
                ImageGenerator._askAndRun("openai", "Mara ran.", config({ image_gen_writer = false,
                    image_gen_style = "ink" }), mockSettings({}), nil, { note = "dusk" })
                TestRunner:assertEquals(cap.writer, nil)
                TestRunner:assertEquals(cap.image.prompt, "An ink drawing.\n\ndusk\n\nMara ran.\n\n" .. NO_TEXT)
            end)
        end)
    end)
    TestRunner:test("the text around on Ask: one question names both providers; Allow once sends it to both", function()
        withApikeys({ openai = "sk-real-key" }, function()
            withRun("A scene.", function(cap)
                local plugin = { getProviderDisplayName = function(_self, id) return id == "anthropic" and "Anthropic" or id end }
                ImageGenerator._askAndRun("openai", "Mara ran.", config({ nearby_text_sharing = "ask" }),
                    mockSettings({}), nil, { window = { prev = "The storm broke.", next = " Waves rose." }, plugin = plugin })
                TestRunner:assertEquals(cap.writer, nil, "nothing sent before the answer")
                local q = cap.shown[1]
                TestRunner:assert(q and q.title:find("Generate Image will send to Anthropic, to write the prompt, and to OpenAI, to draw it:", 1, true),
                    q and q.title)
                TestRunner:assertEquals(q.buttons[1][1].text, "Allow once")
                q.buttons[1][1].callback()
                local material = cap.writer.messages[#cap.writer.messages].content
                TestRunner:assert(material:find("<before>The storm broke.</before>", 1, true), material)
            end)
        end)
    end)
    TestRunner:test("Continue without: this picture goes without the text around, and nothing is stored", function()
        withApikeys({ openai = "sk-real-key" }, function()
            withRun("A scene.", function(cap)
                ImageGenerator._askAndRun("openai", "Mara ran.", config({ nearby_text_sharing = "ask" }),
                    mockSettings({}), nil, { window = { prev = "Before.", next = " After." } })
                local q = cap.shown[1]
                local without
                for _idx, row in ipairs(q.buttons) do
                    for _j, b in ipairs(row) do
                        if b.text == "Continue without" then without = b end
                        TestRunner:assert(b.text ~= "Not for this book", "no book-wide Never from an image")
                    end
                end
                TestRunner:assert(without, "Continue without offered")
                without.callback()
                local material = cap.writer.messages[#cap.writer.messages].content
                TestRunner:assert(not material:find("<text_around>", 1, true), material)
            end)
        end)
    end)
    TestRunner:test("nothing is asked for text the clamp would not send", function()
        withApikeys({ openai = "sk-real-key" }, function()
            withRun("A scene.", function(cap)
                -- Context Direction "before" and nothing before the selection
                ImageGenerator._askAndRun("openai", "Mara ran.", config({ nearby_text_sharing = "ask" }),
                    mockSettings({}), nil, { window = { prev = "", next = " After." }, after_limit = "none" })
                for _idx, w in ipairs(cap.shown) do
                    TestRunner:assert(not (type(w.title) == "string" and w.title:find("will send to", 1, true)),
                        "no question")
                end
                TestRunner:assert(cap.writer, "the run went on")
            end)
        end)
    end)
    TestRunner:test("an entry to draw with no stamps known is judged as made from the book's text", function()
        local real_ac = package.loaded["koassistant.artifacts.action_cache"]
        package.loaded["koassistant.artifacts.action_cache"] = { parsedXrayFor = function() return nil end }
        local Gates = require("koassistant.request.privacy_gates")
        local real_overrides = Gates.bookOverrides
        Gates.bookOverrides = function() return { book_text = false } end
        local ok, err = pcall(withApikeys, { openai = "sk-real-key" }, function()
            withRun("A scene.", function(cap)
                ImageGenerator._askAndRun("openai", "Mara", config({}), mockSettings({}),
                    { file = "/books/b.epub", title = "B" },
                    { entry = { name = "Mara", type = "person", description = "A red scarf." } })
                TestRunner:assertEquals(cap.writer, nil, "the book's Never refuses the entry: nothing sent")
                local refusal = cap.shown[1]
                TestRunner:assert(refusal and refusal.title:find("Illustrate needs book text", 1, true),
                    refusal and refusal.title)
            end)
        end)
        package.loaded["koassistant.artifacts.action_cache"], Gates.bookOverrides = real_ac, real_overrides
        if not ok then error(err, 0) end
    end)
    TestRunner:test("the book's Never for the text around: no question, the run goes on without it", function()
        local Gates = require("koassistant.request.privacy_gates")
        local real_overrides, real_ac = Gates.bookOverrides, package.loaded["koassistant.artifacts.action_cache"]
        Gates.bookOverrides = function() return { nearby_text = false } end
        package.loaded["koassistant.artifacts.action_cache"] = { parsedXrayFor = function() return nil end }
        local ok, err = pcall(withApikeys, { openai = "sk-real-key" }, function()
            withRun("A scene.", function(cap)
                ImageGenerator._askAndRun("openai", "Mara ran.", config({ nearby_text_sharing = "ask" }),
                    mockSettings({}), { file = "/books/b.epub", title = "B" },
                    { window = { prev = "Before.", next = " After." } })
                for _idx, w in ipairs(cap.shown) do
                    TestRunner:assert(not (type(w.title) == "string" and w.title:find("will send to", 1, true)),
                        "Never asks nothing")
                end
                local material = cap.writer.messages[#cap.writer.messages].content
                TestRunner:assert(not material:find("<text_around>", 1, true), material)
            end)
        end)
        Gates.bookOverrides = real_overrides
        package.loaded["koassistant.artifacts.action_cache"] = real_ac
        if not ok then error(err, 0) end
    end)
    TestRunner:test("the passage's X-Ray entries reach the writer, judged by the X-Ray's stamps", function()
        local Gates = require("koassistant.request.privacy_gates")
        local real_ac, real_overrides = package.loaded["koassistant.artifacts.action_cache"], Gates.bookOverrides
        package.loaded["koassistant.artifacts.action_cache"] = { parsedXrayFor = function()
            return { data = { type = "fiction", characters = { { name = "Mara", description = "A red scarf." } } },
                     entry = { used_book_text = true } }
        end }
        Gates.bookOverrides = function() return {} end
        local ok, err = pcall(withApikeys, { openai = "sk-real-key" }, function()
            withRun("A scene.", function(cap)
                ImageGenerator._askAndRun("openai", "Mara ran.", config({ enable_book_text_extraction = true }),
                    mockSettings({}), { file = "/books/b.epub", title = "B" }, {})
                local material = cap.writer.messages[#cap.writer.messages].content
                TestRunner:assert(material:find('<xray_entry name="Mara" type="person">A red scarf.</xray_entry>', 1, true),
                    material)
            end)
            withRun("A scene.", function(cap)
                -- book text on Ask: the question lists the descriptions
                ImageGenerator._askAndRun("openai", "Mara ran.", config({}),
                    mockSettings({}), { file = "/books/b.epub", title = "B" }, {})
                TestRunner:assert(cap.shown[1] and cap.shown[1].title:find("the X-Ray descriptions of Mara", 1, true),
                    cap.shown[1] and cap.shown[1].title)
            end)
        end)
        package.loaded["koassistant.artifacts.action_cache"], Gates.bookOverrides = real_ac, real_overrides
        if not ok then error(err, 0) end
    end)
    TestRunner:test("carried entries reach the writer too, none from a book whose text is Never (B537)", function()
        local Gates = require("koassistant.request.privacy_gates")
        local real_ac, real_overrides = package.loaded["koassistant.artifacts.action_cache"], Gates.bookOverrides
        package.loaded["koassistant.artifacts.action_cache"] = { parsedXrayFor = function()
            return { data = { type = "fiction", characters = { { name = "Mara", description = "A red scarf." } },
                __dormant = {
                    { name = "Dorrit Hale", category = "characters", description = "Keeps the inn.",
                      source = "Vol 2", file = "/books/v2.epub" },
                    { name = "Zeph Umber", category = "characters", description = "A diver.",
                      source = "Vol 1", file = "/books/never.epub" },
                } }, entry = { used_book_text = true } }
        end }
        Gates.bookOverrides = function(path)
            if path == "/books/never.epub" then return { book_text = false } end
            return {}
        end
        local passage = "Mara met Dorrit Hale and Zeph Umber."
        local ok, err = pcall(withApikeys, { openai = "sk-real-key" }, function()
            withRun("A scene.", function(cap)
                ImageGenerator._askAndRun("openai", passage, config({ enable_book_text_extraction = true }),
                    mockSettings({}), { file = "/books/b.epub", title = "B" }, {})
                local material = cap.writer.messages[#cap.writer.messages].content
                TestRunner:assert(material:find('<xray_entry name="Dorrit Hale" type="person">Keeps the inn.</xray_entry>', 1, true),
                    material)
                TestRunner:assert(not material:find("A diver.", 1, true), "the Never book's entry stays out: " .. material)
            end)
            withRun("A scene.", function(cap)
                -- a pick made in the popup: the run judges it again
                ImageGenerator._askAndRun("openai", passage, config({ enable_book_text_extraction = true }),
                    mockSettings({}), { file = "/books/b.epub", title = "B" }, { picked = { "Zeph Umber", "Dorrit Hale" } })
                local material = cap.writer.messages[#cap.writer.messages].content
                TestRunner:assert(not material:find("A diver.", 1, true), material)
                TestRunner:assert(material:find("Keeps the inn.", 1, true), material)
            end)
            withRun("A scene.", function(cap)
                ImageGenerator._askAndRun("openai", passage, config({}),
                    mockSettings({}), { file = "/books/b.epub", title = "B" }, {})
                TestRunner:assert(cap.shown[1] and cap.shown[1].title:find("the books they are carried from", 1, true),
                    "the question says where carried descriptions come from: "
                    .. tostring(cap.shown[1] and cap.shown[1].title))
            end)
        end)
        package.loaded["koassistant.artifacts.action_cache"], Gates.bookOverrides = real_ac, real_overrides
        if not ok then error(err, 0) end
    end)

    print("  [The gallery: thumbnails, the index, Regenerate (S7)]")
    local function list(t) return table.concat(t or {}, ",") end
    TestRunner:test("thumbnailSize: a third of the screen each way, the ratio kept, never enlarged", function()
        local w, h = ImageGenerator.thumbnailSize(1152, 1536, 1264, 1680)
        TestRunner:assertEquals(w .. "x" .. h, "420x560")
        w, h = ImageGenerator.thumbnailSize(1536, 1024, 1264, 1680)
        TestRunner:assertEquals(w .. "x" .. h, "421x281")
        w, h = ImageGenerator.thumbnailSize(1536, 1024, 1680, 1264)
        TestRunner:assertEquals(w .. "x" .. h, "421x281", "the same box held sideways")
        w, h = ImageGenerator.thumbnailSize(300, 200, 1264, 1680)
        TestRunner:assertEquals(w .. "x" .. h, "300x200", "a small picture is not enlarged")
    end)
    TestRunner:test("picturesOf: an entry's pictures by its names, newest first (B486)", function()
        withImageIndex(function()
            local data = { type = "fiction", characters = {
                { name = "Gil Rook", aliases = { "the grafter", "Jory" } },
                { name = "Jory", description = "The carter." },
            } }
            for _idx, n in ipairs({ "a.png", "b.png", "c.png", "d.png" }) do touchFile(n) end
            ImageGenerator.recordImage("a.png", { file = "/b/one.epub", title = "One" }, "p", nil, { entries = { "Gil Rook" } })
            ImageGenerator.recordImage("b.png", { file = "/b/one.epub", title = "One" }, "p", nil, { entries = { "the grafter", "Mara" } })
            ImageGenerator.recordImage("c.png", { file = "/b/one.epub", title = "One" }, "p", nil, { entries = { "Jory" } })
            ImageGenerator.recordImage("d.png", { file = "/b/two.epub", title = "Two" }, "p", nil, { entries = { "Gil Rook" } })
            ImageGenerator.recordImage("gone.png", { file = "/b/one.epub", title = "One" }, "p", nil, { entries = { "Gil Rook" } })
            local index = ImageGenerator.readIndex()
            index["a.png"].created, index["b.png"].created = 100, 200
            local names, others, main = ImageGenerator.entryNames(data, data.characters[1], "characters")
            local list = ImageGenerator.picturesOf("/b/one.epub", names, others, main, index)
            TestRunner:assertEquals(table.concat(list, "|"), "b.png|a.png",
                "by its name and its other names, newest first; another book's and a deleted file left out")
            names, others, main = ImageGenerator.entryNames(data, data.characters[2], "characters")
            list = ImageGenerator.picturesOf("/b/one.epub", names, others, main, index)
            TestRunner:assertEquals(table.concat(list, "|"), "c.png",
                "a name that is another entry's own name belongs to that entry")
            TestRunner:assertEquals(#ImageGenerator.picturesOf(nil, names), 0)
        end)
    end)
    TestRunner:test("madeBefore: by the time, and within one second by the number the second one's name was given", function()
        local before = ImageGenerator.madeBefore
        local A, B = "2026-12-22 10.00.00 The pier.png", "2026-12-22 10.00.00 The pier (2).png"
        TestRunner:assertEquals(before(B, 100, A, 200), true, "the time first")
        TestRunner:assertEquals(before(A, 200, B, 100), false)
        TestRunner:assertEquals(before(A, 100, B, 100), true)
        TestRunner:assertEquals(before(B, 100, A, 100), false)
        TestRunner:assertEquals(before(A, 100, A, 100), false, "never before itself: a sort asks that")
        TestRunner:assertEquals(before("x (2).png", 1, "x (10).jpg", 1), true, "a number, not letters")
        -- copied to another reader, all of them can have one time: the names begin with the date
        TestRunner:assertEquals(before("2026-12-21 23.59.59 B (3).png", 1, "2026-12-22 10.00.00 A.png", 1), true)
        -- a subject that ends in a number of its own, and its second picture
        TestRunner:assertEquals(before("Part (2).png", 1, "Part (2) (2).png", 1), true)
        TestRunner:assertEquals(before("Part (2) (2).png", 1, "Part (2).png", 1), false)
        TestRunner:assertEquals(before("a.jpg", 1, "a.png", 1) ~= before("a.png", 1, "a.jpg", 1), true, "one of two always first")
        -- the gallery's own list, and an entry's pictures: the newest first
        withImageIndex(function()
            for _idx, n in ipairs({ A, B }) do
                touchFile(n)
                ImageGenerator.recordImage(n, { file = "/b/one.epub", title = "One" }, "p", nil, { entries = { "Mara" } })
            end
            local index = ImageGenerator.readIndex()
            index[A].created, index[B].created = 100, 100
            TestRunner:assertEquals(table.concat(ImageGenerator.picturesOf("/b/one.epub", { mara = true }, {}, "mara", index), "|"), B .. "|" .. A)
        end)
    end)
    -- What v0.22 to v0.24.1 recorded: no list of the entries. v0.24.0 and
    -- v0.24.1 kept the passage and the line that says what the prompt was
    -- written from, the ones before them the whole prompt alone.
    TestRunner:test("picturesOf: a picture with no entries on its record, by what it was made from (B1044)", function()
        withImageIndex(function()
            local data = { type = "fiction", characters = {
                { name = "Gil Rook", aliases = { "the grafter", "Jory" } },
                { name = "Jory", description = "The carter." },
                { name = "Jory Tarn", description = "The carter's son." },
            }, timeline = { { event = "Gil Rook falls" } } }
            local FRAME = "Create an illustration of the following passage from a book. Illustrate the passage itself; "
                .. "do not render any text, titles, or captions in the image.\n\nPassage to illustrate: "
            local BOOK = "\n\nThe passage is from the book \"One\" by A; match the book's setting and period."
            local AROUND = "Surrounding text, for context only: Gil Rook sat down. […] He slept."
            local records = {
                -- v0.24: the writer read his entry, the passage says "he"
                ["writer.png"] = { description = "He climbed the ladder.",
                    provenance = "Prompt written by m from: the passage, the text around it, "
                        .. "the X-Ray entries for Gil Rook, Mara, the book's title and author." },
                -- the same in another language: the names are what is read
                ["german.png"] = { description = "Er stieg hinauf.",
                    provenance = "Prompt geschrieben von m aus: der Passage, den X-Ray-Einträgen für Mara, Gil Rook." },
                -- v0.24, the writer off: the passage names him
                ["passage.png"] = { description = "The grafter climbed the ladder." },
                -- v0.23: the prompt alone, and the bare passage as the prompt
                ["prompt.png"] = { prompt = FRAME .. "Gil Rook climbed." .. BOOK .. " " .. AROUND },
                ["bare.png"] = { prompt = "Gil Rook climbed." },
                -- named around the passage alone: he is not what was drawn
                ["around.png"] = { prompt = FRAME .. "He climbed." .. "\n\n" .. AROUND },
                ["around_book.png"] = { prompt = FRAME .. "He climbed." .. BOOK .. " " .. AROUND },
                -- his other name is the carter's own; a longer name is a third one's
                ["carter.png"] = { description = "Jory climbed the ladder." },
                ["son.png"] = { description = "Jory Tarn climbed the ladder." },
                -- a list on the record is the whole answer, whatever the words say
                ["listed.png"] = { description = "Gil Rook climbed.", entries = { "Mara" } },
                ["other_book.png"] = { description = "Gil Rook climbed.", book_file = "/b/two.epub" },
            }
            local index = {}
            for name, rec in pairs(records) do
                touchFile(name)
                rec.book_file = rec.book_file or "/b/one.epub"
                index[name] = rec
            end
            index["gone.png"] = { book_file = "/b/one.epub", description = "Gil Rook climbed." }
            local function of(item, cat)
                local names, others, main, named = ImageGenerator.entryNames(data, item, cat)
                local list = ImageGenerator.picturesOf("/b/one.epub", names, others, main, index, named)
                table.sort(list)
                return table.concat(list, " ")
            end
            TestRunner:assertEquals(of(data.characters[1], "characters"),
                "bare.png german.png passage.png prompt.png writer.png")
            TestRunner:assertEquals(of(data.characters[2], "characters"), "carter.png")
            TestRunner:assertEquals(of(data.characters[3], "characters"), "son.png")
            TestRunner:assertEquals(of(data.timeline[1], "timeline"), "", "an event is nobody a passage names")
            local before = require("json").encode(index)
            of(data.characters[1], "characters")
            TestRunner:assertEquals(require("json").encode(index), before, "nothing is written")
        end)
    end)
    TestRunner:test("thumbnailPath and subjectFromName", function()
        TestRunner:assertEquals(ImageGenerator.thumbnailPath("x.png"), ImageGenerator.getImagesDir() .. "/thumbnails/x.png.jpg")
        TestRunner:assertEquals(ImageGenerator.subjectFromName("2026-10-15 00.10.50 lighthouse keeper.jpg"), "lighthouse keeper")
        TestRunner:assertEquals(ImageGenerator.subjectFromName("2026-10-15 00.10.50 lighthouse keeper (2).png"), "lighthouse keeper")
        TestRunner:assertEquals(ImageGenerator.subjectFromName("my own.webp"), "my own")
    end)
    TestRunner:test("deleteImages: the picture, its thumbnail, its entry; sweepThumbnails drops the orphans", function()
        withImageIndex(function()
            local lfs = require("libs/libkoreader-lfs")
            touchFile("a.png")
            touchFile("b.png")
            os.execute('mkdir -p "' .. IMAGES_DIR .. '/thumbnails"')
            for _idx, n in ipairs({ "a.png", "b.png", "gone.png" }) do
                local f = assert(io.open(ImageGenerator.thumbnailPath(n), "w"))
                f:write("jpg")
                f:close()
            end
            ImageGenerator.recordImage("a.png", nil, "p1")
            ImageGenerator.recordImage("b.png", nil, "p2")
            ImageGenerator.deleteImages({ "a.png" })
            TestRunner:assertEquals(lfs.attributes(IMAGES_DIR .. "/a.png", "mode"), nil)
            TestRunner:assertEquals(lfs.attributes(ImageGenerator.thumbnailPath("a.png"), "mode"), nil)
            TestRunner:assertEquals(ImageGenerator.readIndex()["a.png"], nil)
            TestRunner:assert(ImageGenerator.readIndex()["b.png"], "the other kept")
            ImageGenerator.sweepThumbnails()
            TestRunner:assertEquals(lfs.attributes(ImageGenerator.thumbnailPath("gone.png"), "mode"), nil, "orphan swept")
            TestRunner:assertEquals(lfs.attributes(ImageGenerator.thumbnailPath("b.png"), "mode"), "file", "b's kept")
        end)
    end)
    TestRunner:test("recordImage keeps who drew it, the kinds and the subject (capped)", function()
        withImageIndex(function()
            ImageGenerator.recordImage("a.png", nil, "p", nil, { provider = "openai", model = "gpt-image-2.5-flare",
                kinds = { "nearby_text" }, description = string.rep("x", 400) })
            local e = ImageGenerator.readIndex()["a.png"]
            TestRunner:assertEquals(e.provider, "openai")
            TestRunner:assertEquals(e.model, "gpt-image-2.5-flare")
            TestRunner:assertEquals(list(e.kinds), "nearby_text")
            TestRunner:assertEquals(#e.description, 300)
        end)
    end)
    TestRunner:test("saveImage: the file by its bytes, the entry with the subject; no decoder, no thumbnail", function()
        withImageIndex(function()
            local path, bb = ImageGenerator.saveImage("\255\216\255jpegbytes", "Mara ran.", { file = "/books/b.epub", title = "B" },
                "A girl running.", "Prompt written by W.", { provider = "xai", model = "grok-imagine-image", kinds = {} })
            TestRunner:assert(path and path:match("%d Mara ran%.jpg$"), tostring(path))
            TestRunner:assertEquals(bb, nil, "the test environment has no image decoder")
            local e = ImageGenerator.readIndex()[path:match("([^/]+)$")]
            TestRunner:assertEquals(e.description, "Mara ran.")
            TestRunner:assertEquals(e.prompt, "A girl running.")
            TestRunner:assertEquals(e.provider, "xai")
            TestRunner:assertEquals(e.book_file, "/books/b.epub")
        end)
    end)
    TestRunner:test("kindsSent: what a prompt carries, recorded with the picture", function()
        local xray = { used_book_text = true }
        TestRunner:assertEquals(list(ImageGenerator.kindsSent({ around = true })), "nearby_text")
        TestRunner:assertEquals(list(ImageGenerator.kindsSent({ stored = xray, written = true, entries = 2 })), "book_text")
        TestRunner:assertEquals(list(ImageGenerator.kindsSent({ stored = xray, written = false, entries = 2 })), "",
            "a passage as it is carries no X-Ray descriptions")
        TestRunner:assertEquals(list(ImageGenerator.kindsSent({ stored = xray, entry = true })), "book_text", "the entry to draw")
        TestRunner:assertEquals(list(ImageGenerator.kindsSent({ around = true, entry = true,
            stored = { used_book_text = true, used_highlights = true } })), "nearby_text,book_text,highlights")
        TestRunner:assertEquals(list(ImageGenerator.kindsSent({})), "")
    end)
    -- What versions until v0.26.0 sent, word for word: pictures made with them
    -- are still drawn again
    local OLD_FRAME = "Create an illustration of the following passage from a book. Illustrate the passage itself; "
        .. "do not render any text, titles, or captions in the image.\n\nPassage to illustrate: Mara ran."
    local OLD_BOOK = "\n\nThe passage is from the book \"T\" by A; match the book's setting and period."
    local OLD_AROUND = " Surrounding text, for context only: Before. […]  After."
    TestRunner:test("promptKinds: the recorded kinds; before S7, the frame's text around", function()
        TestRunner:assertEquals(list(ImageGenerator.promptKinds({ kinds = { "nearby_text", "book_text" } })), "nearby_text,book_text")
        local framed = OLD_FRAME .. OLD_BOOK .. OLD_AROUND
        TestRunner:assertEquals(list(ImageGenerator.promptKinds({ prompt = framed })), "nearby_text", "the frame's label")
        TestRunner:assertEquals(list(ImageGenerator.promptKinds({ prompt = "Mara ran." })), "")
        TestRunner:assertEquals(list(ImageGenerator.promptKinds({ prompt = framed, kinds = {} })), "", "a recorded list wins")
        TestRunner:assertEquals(list(ImageGenerator.promptKinds(nil)), "")
        -- builds between S5 and S7: a written prompt (it has a provenance
        -- line) as both, an X-Ray entry's frame as book text
        TestRunner:assertEquals(list(ImageGenerator.promptKinds({ prompt = "A girl on the rocks.",
            provenance = "Prompt written by W." })), "nearby_text,book_text")
        local entry_frame = "Create an illustration of a person from a book, as described below. "
            .. "Do not render any text, titles, or captions in the image.\n\nTo illustrate: Mara: A red scarf."
        TestRunner:assertEquals(list(ImageGenerator.promptKinds({ prompt = entry_frame })), "book_text")
    end)
    TestRunner:test("makeThumbnail: made only when the file is there (the JPEG writer hides its failures)", function()
        withImageIndex(function()
            local lfs = require("libs/libkoreader-lfs")
            local saved = package.loaded["ui/renderimage"]
            local writes, sizes = true, {}
            local function fakeBB(w, h)
                return {
                    getWidth = function() return w end, getHeight = function() return h end, free = function() end,
                    writeToFile = function(_self, path)
                        sizes[#sizes + 1] = w .. "x" .. h
                        if writes then
                            local f = io.open(path, "wb")
                            f:write("jpeg")
                            f:close()
                        end
                        return true
                    end,
                }
            end
            package.loaded["ui/renderimage"] = {
                renderImageFile = function() return fakeBB(1152, 1536) end,
                scaleBlitBuffer = function(_self, _bb, w, h) return fakeBB(w, h) end,
            }
            local ok, err = pcall(function()
                TestRunner:assertEquals(ImageGenerator.makeThumbnail("a.png"), true)
                local tw, th = ImageGenerator.thumbnailSize(1152, 1536, 800, 600)
                TestRunner:assertEquals(sizes[1], tw .. "x" .. th, "fitted to a third of the mock's 800x600 screen")
                writes = false
                TestRunner:assertEquals(ImageGenerator.makeThumbnail("b.png"), false, "nothing on disk: not made")
                TestRunner:assertEquals(lfs.attributes(ImageGenerator.thumbnailPath("b.png"), "mode"), nil)
            end)
            package.loaded["ui/renderimage"] = saved
            if not ok then error(err, 0) end
        end)
    end)
    local function buttonTexts(dialog)
        local out = {}
        for _idx, row in ipairs(dialog.buttons or {}) do
            for _j, b in ipairs(row) do out[#out + 1] = b.text end
        end
        return out
    end
    TestRunner:test("Regenerate: the recorded prompt drawn as it stands, no prompt writer", function()
        withApikeys({ openai = "sk-real-key" }, function()
            withRun("unused", function(cap)
                ImageGenerator._regenerateImpl({ name = "2026-10-15 00.10.50 lamp.jpg",
                    entry = { prompt = "A lamp.", provenance = "Prompt written by W.", kinds = {} }, prompt = "A lamp." },
                    config({ image_gen_provider = "openai" }), mockSettings({}))
                TestRunner:assertEquals(cap.writer, nil, "no writer request")
                TestRunner:assertEquals(cap.image.provider, "openai")
                TestRunner:assertEquals(cap.image.prompt, "A lamp.")
            end)
        end)
    end)
    TestRunner:test("Regenerate: the new picture's provenance, book and subject; an edit is said", function()
        local real_run = ImageGenerator._run
        local got
        ImageGenerator._run = function(st) got = st end
        local ok, err = pcall(withApikeys, { openai = "sk-real-key" }, function()
            ImageGenerator._regenerateImpl({ name = "2026-10-15 00.10.50 lighthouse keeper (2).jpg",
                entry = { prompt = "A lamp.", provenance = "Prompt written by W.", kinds = {},
                    book_file = "/books/b.epub", book_title = "B", place = { share = 0.43 } },
                prompt = "A lamp at night.", edited = true }, config({ image_gen_provider = "openai" }), mockSettings({}))
        end)
        ImageGenerator._run = real_run
        if not ok then error(err, 0) end
        TestRunner:assertEquals(got.fixed_prompt, "A lamp at night.")
        TestRunner:assertEquals(ImageGenerator.regeneratedProvenance(got.fixed_head, nil, got.fixed_source),
            "Drawn from your edit of an earlier picture's prompt. Prompt written by W.")
        TestRunner:assertEquals(got.book_info.file, "/books/b.epub")
        TestRunner:assertEquals(got.place.share, 0.43, "and its place in the book: what it is of has not changed (B881)")
        TestRunner:assertEquals(got.description, "lighthouse keeper", "recorded before S7: the subject from its name")
        TestRunner:assertEquals(got.writer_on, false)
        TestRunner:assertEquals(list(got.kinds), "")
    end)
    print("  [A prompt drawn again: as it stands, or in another style where the reader says so (S9, B1084)]")
    local PromptWriterT = require("koassistant.images.prompt_writer")
    local INK, WATER, DEFAULT = "an ink drawing", "a watercolor painting", "a book illustration"
    TestRunner:test("restyleFramed: the sentence in front swapped for the new style's, or put there; the rest untouched", function()
        local rest = "at dusk\n\nMara ran.\n\nIn the time and place of T.\n\n" .. NO_TEXT
        TestRunner:assertEquals(ImageGenerator.restyleFramed("An ink drawing.\n\n" .. rest, WATER, false, INK),
            "A watercolor painting.\n\n" .. rest)
        TestRunner:assertEquals(ImageGenerator.restyleFramed("An illustration.\n\n" .. rest, WATER, false, DEFAULT),
            "A watercolor painting.\n\n" .. rest, "from the default, by the words a plain prompt has for it")
        TestRunner:assertEquals(ImageGenerator.restyleFramed("An ink drawing.\n\n" .. rest, DEFAULT, true, INK),
            "An illustration.\n\n" .. rest, "to the default")
        -- a prompt the writer wrote (it is off now, or it failed), and words
        -- that said themselves how the picture is made: nothing to take off
        local written = "A girl on black rocks. " .. NO_TEXT
        TestRunner:assertEquals(ImageGenerator.restyleFramed(written, "a comic-book panel", false, INK),
            "A comic-book panel.\n\n" .. written)
        TestRunner:assertEquals(ImageGenerator.restyleFramed("a photo of an owl", WATER, false, INK),
            "A watercolor painting.\n\na photo of an owl")
        -- what the builders make now is taken apart again, whatever is in it
        for _idx, was in ipairs({ "illustration", "film", "comic" }) do
            local features = { image_gen_style = was }
            local opts = { book_metadata = { title = "T", author = "A" }, note = "at dusk", window = { prev = "Before.", next = " After." } }
            local prompt = ImageGenerator.buildPrompt("Mara ran.", opts, features)
            TestRunner:assertEquals(ImageGenerator.restyleFramed(prompt, WATER, false, (PromptWriterT.styleText(features))),
                ImageGenerator.buildPrompt("Mara ran.", opts, { image_gen_style = "watercolor" }), "as if asked for in the new style")
        end
    end)
    TestRunner:test("restyleFramed on a prompt recorded until v0.26.0: it keeps its shape, the style a line at its end", function()
        local framed = OLD_FRAME .. OLD_BOOK .. OLD_AROUND
        TestRunner:assertEquals(ImageGenerator.restyleFramed(framed .. "\n\nStyle: an ink drawing.", WATER, false, INK),
            framed .. "\n\nStyle: a watercolor painting.")
        TestRunner:assertEquals(ImageGenerator.restyleFramed(framed, "a woodcut print", false, DEFAULT),
            framed .. "\n\nStyle: a woodcut print.", "no line yet: added")
        TestRunner:assertEquals(ImageGenerator.restyleFramed(framed .. "\n\nStyle: an ink drawing.\nThe reader's note: at dusk",
            DEFAULT, true, INK), framed .. "\n\nThe reader's note: at dusk", "the default needs no line; the note stays")
        -- a passage that went without a frame has no "illustration" in it: the style goes in front
        TestRunner:assertEquals(ImageGenerator.restyleFramed("Mara ran.\n\nStyle: an ink drawing.\nThe reader's note: at dusk",
            "a photograph", false, INK), "A photograph.\n\nMara ran.\n\nThe reader's note: at dusk")
    end)
    TestRunner:test("promptWritten and recordedStyle: the record, else what the prompt shows", function()
        TestRunner:assertEquals(ImageGenerator.promptWritten({ written = false, prompt = "x " .. PromptWriterT.NO_TEXT }), false)
        TestRunner:assertEquals(ImageGenerator.promptWritten({ prompt = "A girl. " .. PromptWriterT.NO_TEXT }), true)
        TestRunner:assertEquals(ImageGenerator.promptWritten({ prompt = "Create an illustration of a lamp." }), false)
        TestRunner:assertEquals(ImageGenerator.recordedStyle({ style = "an ink drawing" }), "an ink drawing")
        TestRunner:assertEquals(ImageGenerator.recordedStyle({}), "a book illustration", "before S9: the default")
        TestRunner:assertEquals(PromptWriterT.restyleMaterial("A girl. " .. PromptWriterT.NO_TEXT), "A girl.")
    end)
    TestRunner:test("a picture records its style and whether the writer wrote its prompt", function()
        withImageIndex(function()
            ImageGenerator.recordImage("a.png", nil, "p", nil, { style = "an ink drawing", written = true })
            ImageGenerator.recordImage("b.png", nil, "p", nil, { style = 7, written = "yes" })
            -- a plain prompt ends with the no-text line too, so its "not written" must reach the file
            ImageGenerator.recordImage("c.png", nil, "Mara ran.\n\n" .. NO_TEXT, nil, { style = "", written = false })
            local index = ImageGenerator.readIndex()
            TestRunner:assertEquals(index["a.png"].style, "an ink drawing")
            TestRunner:assertEquals(index["a.png"].written, true)
            TestRunner:assertEquals(index["b.png"].style, nil, "only a string")
            TestRunner:assertEquals(index["b.png"].written, nil, "only a boolean")
            TestRunner:assertEquals(index["c.png"].written, false)
            TestRunner:assertEquals(ImageGenerator.promptWritten(index["c.png"]), false, "not taken for a written one")
            TestRunner:assertEquals(ImageGenerator.recordedStyle(index["c.png"]), "", "drawn under Style None")
        end)
    end)
    TestRunner:test("shownIn (B881): who and what a book's pictures show, people first, then the most pictures", function()
        withImageIndex(function()
            local data = { type = "fiction", characters = {
                { name = "Gil Rook", aliases = { "the grafter", "Jory" } },
                { name = "Jory", description = "The carter." },
                { name = "Mara Voss", description = "She has no picture." },
            }, locations = { { name = "The Mill" }, { name = "Black Rocks" } } }
            local records = {
                ["1.png"] = { entries = { "Gil Rook", "The Mill" } },
                ["2.png"] = { entries = { "the grafter", "The Mill" } },  -- an earlier name of his
                ["3.png"] = { entries = { "Jory", "The Mill" } },         -- another's own name is that one's
                ["4.png"] = { description = "Black Rocks lay in fog." },  -- from before the names were kept
                ["5.png"] = { entries = { "Old Tam" } },                  -- in no X-Ray (any more)
                ["6.png"] = { entries = { "old tam" } },
                ["7.png"] = { description = "Nobody at all." },
                ["8.png"] = { entries = { "Gil Rook" }, book_file = "/b/two.epub" },
                -- the passage has a name that is his other name and the carter's own
                ["9.png"] = { description = "Jory drove the cart." },
            }
            local index = {}
            for name, rec in pairs(records) do
                touchFile(name)
                rec.book_file = rec.book_file or "/b/one.epub"
                rec.created = tonumber(name:match("%d+")) * 100
                index[name] = rec
            end
            index["gone.png"] = { book_file = "/b/one.epub", created = 1, entries = { "Mara Voss" } }
            local function said(with)
                local out = {}
                for _idx, shown in ipairs(ImageGenerator.shownIn("/b/one.epub", with, index)) do
                    out[#out + 1] = shown.name:lower() .. (shown.person and "*" or "") .. " " .. table.concat(shown.files, ",")
                    -- its set is the entry's own (Pictures (N)… on its page)
                    local e = shown.entry
                    TestRunner:assertEquals(table.concat(ImageGenerator.picturesOf(e.book_file, e.names, e.others, e.main, index, e.named), ","),
                        table.concat(shown.files, ","), shown.name)
                end
                return table.concat(out, " | ")
            end
            TestRunner:assertEquals(said(data), "gil rook* 2.png,1.png | jory* 9.png,3.png | the mill 3.png,2.png,1.png | "
                .. "old tam 6.png,5.png | black rocks 4.png",
                "a deleted file, another book's picture and a passage that names nobody count for nobody")
            TestRunner:assertEquals(said(nil), "the mill 3.png,2.png,1.png | old tam 6.png,5.png | "
                .. "gil rook 1.png | jory 3.png | the grafter 2.png",
                "a book without an X-Ray: the names on the records stand for themselves")
            TestRunner:assertEquals(#ImageGenerator.shownIn("/b/three.epub", data, index), 0)
        end)
    end)
    TestRunner:test("placeEarlier (B881): a picture that kept no place stands where the reader was; a passage's all where its first does", function()
        withImageIndex(function()
            local real = { there = ImageGenerator.bookThere, settings = package.loaded["koassistant.storage.doc_settings"],
                stats = package.loaded["koassistant.books.stats_reader"] }
            local asked = {}
            ImageGenerator.bookThere = function(path) return path ~= "/b/gone.epub" end
            package.loaded["koassistant.storage.doc_settings"] = { resolve = function(file)
                return { readSetting = function(_self, key) return key == "partial_md5_checksum" and "md5 of " .. file or nil end }
            end }
            -- the reader went on a tenth of the book every thousand seconds
            package.loaded["koassistant.books.stats_reader"] = { sharesAt = function(md5, times)
                local out = {}
                for key, time in pairs(times) do
                    asked[#asked + 1] = md5 .. " " .. time
                    if md5 == "md5 of /b/one.epub" and time >= 1000 then out[key] = time / 10000 end
                end
                return out
            end }
            local ok, err = pcall(function()
                index_store[IMAGES_DIR .. "/" .. ImageGenerator.getIndexFilename()] = { images = {
                    ["own.png"] = { book_file = "/b/one.epub", created = 2000 },
                    ["scene.png"] = { book_file = "/b/one.epub", created = 3000, description = "They crossed." },
                    ["again.png"] = { book_file = "/b/one.epub", created = 9000, description = "They crossed." },
                    ["mara.png"] = { book_file = "/b/one.epub", created = 4000, description = "Mara", entries = { "Mara" } },
                    ["mara2.png"] = { book_file = "/b/one.epub", created = 5000, description = "Mara", entries = { "Mara" } },
                    ["kept.png"] = { book_file = "/b/one.epub", created = 6000, description = "He slept.", place = { share = 0.12, page = 7 } },
                    ["kept2.png"] = { book_file = "/b/one.epub", created = 8000, description = "He slept." },
                    ["early.png"] = { book_file = "/b/one.epub", created = 500 },
                    ["other.png"] = { book_file = "/b/two.epub", created = 2000 },
                    ["gone.png"] = { book_file = "/b/gone.epub", created = 2000 },
                    ["none.png"] = { created = 2000 },
                } }
                local index = ImageGenerator.placeEarlier()
                local function share(name) return index[name].place and index[name].place.share end
                TestRunner:assertEquals(share("own.png"), 0.2)
                TestRunner:assertEquals(share("scene.png"), 0.3)
                TestRunner:assertEquals(share("again.png"), 0.3, "drawn again later: where the passage is")
                TestRunner:assertEquals(share("mara.png"), 0.4)
                TestRunner:assertEquals(share("mara2.png"), 0.5, "an X-Ray entry's pictures each stand where they were asked for")
                TestRunner:assertEquals(share("kept2.png"), 0.12, "a passage whose first picture has its place")
                TestRunner:assertEquals(index["kept2.png"].place.page, 7)
                for _idx, name in ipairs({ "early.png", "other.png", "gone.png", "none.png" }) do
                    TestRunner:assertEquals(share(name), nil, name)
                end
                table.sort(asked)
                TestRunner:assertEquals(table.concat(asked, " | "), "md5 of /b/one.epub 2000 | md5 of /b/one.epub 3000 | "
                    .. "md5 of /b/one.epub 4000 | md5 of /b/one.epub 500 | md5 of /b/one.epub 5000 | md5 of /b/two.epub 2000",
                    "a book that is gone is not asked about")
                TestRunner:assertEquals(ImageGenerator.readIndex()["own.png"].place.share, 0.2, "kept on the record")
                asked = {}
                ImageGenerator.placeEarlier()
                TestRunner:assertEquals(#asked, 0, "once a session")
            end)
            ImageGenerator.bookThere = real.there
            package.loaded["koassistant.storage.doc_settings"] = real.settings
            package.loaded["koassistant.books.stats_reader"] = real.stats
            if not ok then error(err, 0) end
        end)
    end)
    TestRunner:test("placeOf (B881): where the passage begins, else the page the reader is on; of the open book alone", function()
        local epub = { file = "/b/one.epub", info = { number_of_pages = 200 },
            getPageFromXPointer = function(_self, xp) return ({ ["/body/p[7].0"] = 86, ["/body/p[2].0"] = 10 })[xp] end,
            getXPointer = function() return "/body/p[2].0" end,
            getCurrentPage = function() return 10 end,
            getPageXPointer = function(_self, page) return "/page" .. page end }
        local ui = { document = epub, view = { state = { page = 10 } } }
        local place = ImageGenerator.placeOf(ui, "/b/one.epub", "/body/p[7].0")
        TestRunner:assertEquals(place.share, 0.43)
        TestRunner:assertEquals(place.xpointer, "/body/p[7].0", "where the passage begins, not where its page does")
        TestRunner:assertEquals(place.page, nil, "a reflowable book's pages change with its font size")
        place = ImageGenerator.placeOf(ui, "/b/one.epub")
        TestRunner:assertEquals(place.share, 0.05, "no passage: the reader's own page")
        TestRunner:assertEquals(place.xpointer, "/page10")
        TestRunner:assertEquals(ImageGenerator.placeOf(ui, "/b/two.epub", "/body/p[7].0"), nil, "another book's: nobody can say")
        TestRunner:assertEquals(ImageGenerator.placeOf(ui, nil), nil, "no book")
        TestRunner:assertEquals(ImageGenerator.placeOf(nil, "/b/one.epub"), nil, "none open")
        -- a book with pages of its own: its selection holds a page
        local pdf = { file = "/b/three.pdf", info = { number_of_pages = 50, has_pages = true } }
        ui = { document = pdf, view = { state = { page = 4 } } }
        place = ImageGenerator.placeOf(ui, "/b/three.pdf", { page = 20, x = 1, y = 2 })
        TestRunner:assertEquals(place.share, 0.4)
        TestRunner:assertEquals(place.page, 20)
        TestRunner:assertEquals(place.xpointer, nil)
        TestRunner:assertEquals(ImageGenerator.placeOf(ui, "/b/three.pdf").page, 4)
        -- a document that fails costs the picture nothing but its place
        epub.getPageFromXPointer = function() error("no such place") end
        TestRunner:assertEquals(ImageGenerator.placeOf({ document = epub, view = { state = { page = 10 } } }, "/b/one.epub", "/x"), nil)
    end)
    TestRunner:test("recordImage keeps the picture's place, nothing that is not one", function()
        withImageIndex(function()
            local book = { file = "/b/one.epub", title = "One" }
            ImageGenerator.recordImage("a.png", book, "p", nil, { place = { share = 0.43, xpointer = "/body/p[7].0", note = "x" } })
            ImageGenerator.recordImage("b.png", book, "p", nil, { place = { share = 0.4, page = 20 } })
            ImageGenerator.recordImage("c.png", book, "p", nil, { place = { xpointer = "/body" } })
            ImageGenerator.recordImage("d.png", book, "p", nil, { place = "0.4" })
            local index = ImageGenerator.readIndex()
            TestRunner:assertEquals(index["a.png"].place.share, 0.43)
            TestRunner:assertEquals(index["a.png"].place.xpointer, "/body/p[7].0")
            TestRunner:assertEquals(index["a.png"].place.note, nil)
            TestRunner:assertEquals(index["b.png"].place.page, 20)
            TestRunner:assertEquals(index["b.png"].place.xpointer, nil)
            TestRunner:assertEquals(index["c.png"].place, nil, "no share: nowhere")
            TestRunner:assertEquals(index["d.png"].place, nil)
        end)
    end)
    TestRunner:test("Regenerate: the prompt goes as it stands whatever the Style; with the new one's sentence where the window says so (B1084)", function()
        withApikeys({ openai = "sk-real-key" }, function()
            local INKED = "An ink drawing.\n\nMara ran."
            local function drawn(features, spec)
                local got
                features.image_gen_provider = "openai"
                spec.name, spec.prompt = "x.jpg", spec.prompt or INKED
                spec.entry = spec.entry or { prompt = INKED, kinds = {}, style = INK, written = false }
                withRun("unused", function(cap)
                    ImageGenerator._regenerateImpl(spec, config(features), mockSettings({}))
                    TestRunner:assertEquals(cap.writer, nil, "no request to a prompt writer")
                    got = cap.image.prompt
                end)
                return got
            end
            TestRunner:assertEquals(drawn({ image_gen_style = "watercolor" }, {}), INKED, "another Style in the settings changes nothing")
            TestRunner:assertEquals(drawn({ image_gen_style = "watercolor" }, { restyle = "swap" }), "A watercolor painting.\n\nMara ran.")
            TestRunner:assertEquals(drawn({ image_gen_style = "watercolor" }, { restyle = "swap", features = { image_gen_style = "woodcut" } }),
                "A woodcut print.\n\nMara ran.", "what was picked for this picture goes before the settings")
            -- a picture drawn under None takes a style
            TestRunner:assertEquals(drawn({ image_gen_style = "ink" }, { restyle = "swap", prompt = "a red fox",
                entry = { prompt = "a red fox", kinds = {}, style = "", written = false } }), "An ink drawing.\n\na red fox")
            -- and None takes the old style's words out, wherever they stand
            local none = { image_gen_style = "none" }
            TestRunner:assertEquals(drawn({}, { restyle = "swap", features = none }), "Mara ran.")
            TestRunner:assertEquals(drawn({}, { restyle = "swap", features = none, prompt = OLD_FRAME .. "\n\nStyle: an ink drawing." }),
                OLD_FRAME, "a prompt framed until v0.26.0")
        end)
    end)
    TestRunner:test("Regenerate, rewritten by AI: the prompt writer gives it the new look; where that fails nothing is drawn (B1084)", function()
        local prompt = "A girl on black rocks. " .. PromptWriterT.NO_TEXT
        local function spec(more)
            local s = { name = "x.jpg", prompt = prompt, restyle = "ai", features = { image_gen_style = "watercolor" },
                entry = { prompt = prompt, kinds = {}, written = true } }
            for k, v in pairs(more or {}) do s[k] = v end
            return s
        end
        local set = { image_gen_provider = "openai" }
        withApikeys({ openai = "sk-real-key" }, function()
            withRun("A watercolor of a girl on black rocks.", function(cap)
                ImageGenerator._regenerateImpl(spec(), config(set), mockSettings({}))
                local w = cap.writer
                TestRunner:assert(w, "the writer was asked")
                TestRunner:assertEquals(w.cfg.provider, "anthropic", "the chat provider's fast model")
                TestRunner:assert(w.cfg.system.text:find("drawn as a watercolor painting", 1, true), w.cfg.system.text)
                TestRunner:assertEquals(w.messages[#w.messages].content, "A girl on black rocks.", "without the no-text line")
                TestRunner:assertEquals(cap.image.prompt, "A watercolor of a girl on black rocks. " .. PromptWriterT.NO_TEXT)
            end)
            -- (the old way drew it with the style's sentence in front, in its old style, and said so for a second)
            withRun(false, function(cap)
                local back = 0
                ImageGenerator._regenerateImpl(spec({ back = function() back = back + 1 end }), config(set), mockSettings({}))
                TestRunner:assertEquals(cap.image, nil, "nothing is drawn")
                TestRunner:assertEquals(cap.closed, true, "its window is gone")
                local q = cap.shown[#cap.shown]
                TestRunner:assert(q.title:find("The prompt could not be rewritten for the new style (", 1, true)
                    and q.title:find("so nothing was drawn.", 1, true), q.title)
                TestRunner:assertEquals(list(buttonTexts(q)), "Try again,Back to the settings…,Close")
                q.buttons[2][1].callback()
                TestRunner:assertEquals(back, 1, "the window again, with what was picked in it")
            end)
            -- the reader's edit: as written, and rewritten where they say so
            withRun("unused", function(cap)
                ImageGenerator._regenerateImpl(spec({ prompt = "My own words.", edited = true, restyle = false }), config(set), mockSettings({}))
                TestRunner:assertEquals(cap.writer, nil)
                TestRunner:assertEquals(cap.image.prompt, "My own words.")
            end)
            withRun("My own words, in watercolor.", function(cap)
                ImageGenerator._regenerateImpl(spec({ prompt = "My own words.", edited = true }), config(set), mockSettings({}))
                TestRunner:assertEquals(cap.writer.messages[#cap.writer.messages].content, "My own words.")
                TestRunner:assertEquals(cap.image.prompt, "My own words, in watercolor.", "and no line of ours added to an edit that had none")
            end)
        end)
    end)
    TestRunner:test("Regenerate, rewritten by AI: the question names the writer's provider too; Cancel brings the window back", function()
        local prompt = "A girl on black rocks. " .. PromptWriterT.NO_TEXT
        withApikeys({ openai = "sk-real-key" }, function()
            withRun("A watercolor of the rocks.", function(cap)
                local plugin = { getProviderDisplayName = function(_self, id) return id == "anthropic" and "Anthropic" or id end }
                local back = 0
                local function run()
                    ImageGenerator._regenerateImpl({ name = "x.jpg", prompt = prompt, plugin = plugin, restyle = "ai",
                        entry = { prompt = prompt, kinds = { "nearby_text" }, written = true },
                        back = function() back = back + 1 end },
                        config({ image_gen_provider = "openai", image_gen_style = "watercolor", nearby_text_sharing = "ask" }),
                        mockSettings({}))
                    return cap.shown[#cap.shown]
                end
                local q = run()
                TestRunner:assertEquals(cap.writer, nil, "nothing sent before the answer")
                TestRunner:assert(q and q.title:find(
                    "Regenerate will send to Anthropic, to restyle the prompt, and to OpenAI, to draw it:", 1, true), q and q.title)
                for _idx, row in ipairs(q.buttons) do
                    for _j, b in ipairs(row) do if b.text == "Cancel" then b.callback() end end
                end
                TestRunner:assertEquals(back .. "," .. tostring(cap.writer), "1,nil")
                run().buttons[1][1].callback()
                TestRunner:assert(cap.writer, "after Allow once: the rewriting")
            end)
        end)
    end)
    TestRunner:test("Regenerate: the new picture belongs with the one it came from, which stays (B1083)", function()
        local real_run, real_delete = ImageGenerator._run, ImageGenerator.deleteImages
        local got, deleted
        ImageGenerator._run = function(st) got = st end
        ImageGenerator.deleteImages = function(names) deleted = names end
        local ok, err = pcall(function()
            withApikeys({ openai = "sk-real-key" }, function()
                local entry = { prompt = "A lamp.", kinds = {} }
                ImageGenerator._regenerateImpl({ name = "first.jpg", prompt = "A lamp.", entry = entry },
                    config({ image_gen_provider = "openai" }), mockSettings({}))
                TestRunner:assertEquals(got.from .. "," .. got.stack, "first.jpg,first.jpg")
                TestRunner:assertEquals(got.opts.on_saved, nil, "nothing waits to be deleted")
                entry.from, entry.stack = "first.jpg", "first.jpg"
                ImageGenerator._regenerateImpl({ name = "second.jpg", prompt = "A lamp.", entry = entry },
                    config({ image_gen_provider = "openai" }), mockSettings({}))
                TestRunner:assertEquals(got.from .. "," .. got.stack, "second.jpg,first.jpg", "one stack, however long it gets")
                TestRunner:assertEquals(deleted, nil)
            end)
        end)
        ImageGenerator._run, ImageGenerator.deleteImages = real_run, real_delete
        if not ok then error(err, 0) end
        TestRunner:assertEquals(ImageGenerator.stackOf("a.jpg", nil), "a.jpg", "a picture nothing was made from is a stack of its own")
        TestRunner:assertEquals(ImageGenerator.stackOf("a.jpg", { stack = 7 }), "a.jpg")
        TestRunner:assertEquals(ImageGenerator.stackOf("c.jpg", { stack = "a.jpg" }), "a.jpg")
        withImageIndex(function()
            ImageGenerator.recordImage("b.png", nil, "p", nil, { from = "a.png", stack = "a.png", changes = { "at night" } })
            ImageGenerator.recordImage("c.png", nil, "p", nil, { from = 7, stack = {}, changes = {} })
            local index = ImageGenerator.readIndex()
            TestRunner:assertEquals(index["b.png"].from .. "," .. index["b.png"].stack .. "," .. index["b.png"].changes[1], "a.png,a.png,at night")
            TestRunner:assertEquals(index["c.png"].from, nil)
            TestRunner:assertEquals(index["c.png"].stack, nil)
            TestRunner:assertEquals(index["c.png"].changes, nil, "none asked for: no list")
        end)
        TestRunner:assertEquals(ImageGenerator.regeneratedProvenance("Head.", "Restyled.", "Source."), "Head. Restyled. Source.")
    end)
    TestRunner:test("Regenerate: the text around on Ask asks (required: no Continue without); Allow once draws", function()
        withApikeys({ openai = "sk-real-key" }, function()
            withRun("unused", function(cap)
                ImageGenerator._regenerateImpl({ name = "x.jpg", entry = { prompt = "A lamp.", kinds = { "nearby_text" } },
                    prompt = "A lamp." }, config({ image_gen_provider = "openai", nearby_text_sharing = "ask" }), mockSettings({}))
                TestRunner:assertEquals(cap.image, nil, "nothing sent before the answer")
                local q = cap.shown[1]
                TestRunner:assert(q and q.title:find("Regenerate will send to OpenAI:", 1, true), q and q.title)
                local texts = list(buttonTexts(q))
                TestRunner:assert(not texts:find("Continue without", 1, true) and not texts:find("Not for this book", 1, true), texts)
                TestRunner:assert(not texts:find("Allow for this book", 1, true), "a picture without a book: " .. texts)
                q.buttons[1][1].callback()
                TestRunner:assertEquals(cap.image.prompt, "A lamp.")
            end)
            withRun("unused", function(cap)
                -- with its book: the book's answer is offered
                local Gates = require("koassistant.request.privacy_gates")
                local real = Gates.bookOverrides
                Gates.bookOverrides = function() return {} end
                local ok, err = pcall(ImageGenerator._regenerateImpl, { name = "x.jpg", prompt = "A lamp.",
                    entry = { prompt = "A lamp.", kinds = { "nearby_text" }, book_file = "/books/b.epub" } },
                    config({ image_gen_provider = "openai", nearby_text_sharing = "ask" }), mockSettings({}))
                Gates.bookOverrides = real
                if not ok then error(err, 0) end
                TestRunner:assert(list(buttonTexts(cap.shown[1])):find("Allow for this book", 1, true),
                    list(buttonTexts(cap.shown[1])))
            end)
        end)
    end)
    TestRunner:test("Regenerate: a picture from before S7 is judged by its frame; the book's Never refuses", function()
        local Gates = require("koassistant.request.privacy_gates")
        local real_overrides = Gates.bookOverrides
        local framed = OLD_FRAME .. OLD_BOOK .. OLD_AROUND
        local ok, err = pcall(withApikeys, { openai = "sk-real-key" }, function()
            withRun("unused", function(cap)
                ImageGenerator._regenerateImpl({ name = "x.jpg", entry = { prompt = framed }, prompt = framed },
                    config({ image_gen_provider = "openai", nearby_text_sharing = "ask" }), mockSettings({}))
                TestRunner:assert(cap.shown[1] and cap.shown[1].title:find("will send to OpenAI", 1, true),
                    "the frame's text around asked for")
            end)
            Gates.bookOverrides = function() return { nearby_text = false } end
            withRun("unused", function(cap)
                ImageGenerator._regenerateImpl({ name = "x.jpg", prompt = "A lamp.",
                    entry = { prompt = "A lamp.", kinds = { "nearby_text" }, book_file = "/books/b.epub" } },
                    config({ image_gen_provider = "openai" }), mockSettings({}))
                TestRunner:assertEquals(cap.image, nil, "nothing sent")
                TestRunner:assert(cap.shown[1] and cap.shown[1].title:find("Regenerate needs text around what you tap", 1, true),
                    cap.shown[1] and cap.shown[1].title)
            end)
        end)
        Gates.bookOverrides = real_overrides
        if not ok then error(err, 0) end
    end)
    TestRunner:test("Regenerate: an empty prompt draws nothing", function()
        withRun("unused", function(cap)
            ImageGenerator._regenerateImpl({ name = "x.jpg", entry = {}, prompt = "  " }, config({}), mockSettings({}))
            TestRunner:assertEquals(cap.image, nil)
        end)
    end)

    print("  [The gallery's list and hold view (S7)]")
    -- The gallery requires Menu and ConfirmBox, which the shared mocks lack:
    -- stubs for the load only, restored after
    local function loadBrowser()
        local saved = { menu = package.loaded["ui/widget/menu"], confirm = package.loaded["ui/widget/confirmbox"] }
        package.loaded["ui/widget/menu"] = saved.menu or {}
        package.loaded["ui/widget/confirmbox"] = saved.confirm or {}
        package.loaded["koassistant.images.image_browser"] = nil
        local ok, mod = pcall(require, "koassistant.images.image_browser")
        package.loaded["ui/widget/menu"], package.loaded["ui/widget/confirmbox"] = saved.menu, saved.confirm
        package.loaded["koassistant.images.image_browser"] = nil
        if not ok then error(mod, 0) end
        return mod
    end
    TestRunner:test("groups: All images, each book with the newest picture first, then Without a book", function()
        local B = loadBrowser()
        local files = { { name = "d.png" }, { name = "c.png" }, { name = "b.png" }, { name = "a.png" } }
        local g = B.groups(files, {
            ["d.png"] = { book_file = "/books/two.epub", book_title = "Two" },
            ["c.png"] = { book_file = "/books/one.epub" },
            ["b.png"] = {},
            ["a.png"] = { book_file = "/books/one.epub", book_title = "One" },
        })
        TestRunner:assertEquals(#g, 4)
        TestRunner:assertEquals(g[1].key, "all")
        TestRunner:assertEquals(#g[1].files, 4)
        TestRunner:assertEquals(g[2].key, "/books/two.epub", "the newest picture's book first")
        TestRunner:assertEquals(g[3].title, "One", "a later entry's title fills a missing one")
        TestRunner:assertEquals(#g[3].files, 2)
        TestRunner:assertEquals(g[4].key, "none")
        TestRunner:assertEquals(g[4].files[1].name, "b.png")
        g = B.groups({ { name = "x.png" } }, {})
        TestRunner:assertEquals(#g, 2, "a picture missing from the index is without a book")
        TestRunner:assertEquals(g[2].key, "none")
        g = B.groups({ { name = "y.png" } }, { ["y.png"] = { book_file = "/books/three.epub" } })
        TestRunner:assertEquals(g[2].title, "three.epub", "no title recorded: the file name")
    end)
    TestRunner:test("stacks (B1083): what belongs together is one tile, the newest picture on it", function()
        local B = loadBrowser()
        local function passage(more)
            local rec = { book_file = "/b/one.epub", description = "Mara untied the dinghy." }
            for k, v in pairs(more or {}) do rec[k] = v end
            return rec
        end
        local function person(more)
            local rec = { book_file = "/b/one.epub", description = "Mara Voss", entries = { "Mara Voss" } }
            for k, v in pairs(more or {}) do rec[k] = v end
            return rec
        end
        -- (newest first, as the gallery has them)
        local index = {
            a = passage(),                                        -- the passage once more
            b = person({ stack = "e", from = "e" }),              -- made from e
            c = passage({ book_file = "/b/two.epub" }),           -- the same words in another book
            d = passage(),
            e = person(),
            f = person(),                                         -- the same person, asked for by itself
            g = { description = "an owl" },                       -- the reader's own words, twice
            h = { description = "an owl" },
            i = person({ stack = "gone.png", from = "gone.png" }), -- the first of its line was deleted
            j = person({ stack = "gone.png", from = "i" }),
            l = { prompt = "P" }, m = { prompt = "P" },           -- nothing on record to go by
            n = passage({ stack = "d", from = "d", changes = { "at night" } }), -- changed: it keeps the passage
        }
        local files = {}
        for i, name in ipairs({ "a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l", "m", "n" }) do
            files[i] = { name = name, mtime = 1000 - i }
        end
        local function said(shown, list)
            local out = {}
            for i, stack in ipairs(B.stacked(list or files, index, shown)) do
                local all = {}
                for j, f in ipairs(stack.all) do all[j] = f.name end
                out[i] = stack.top.name .. (#all > 1 and " (" .. table.concat(all) .. ")" or "")
            end
            return table.concat(out, " ")
        end
        TestRunner:assertEquals(said(), "a (nda) b (eb) c f g (hg) i (ji) k l m", "each where its newest stands, the first made first")
        TestRunner:assertEquals(said("d"), "d (nda) b (eb) c f g (hg) i (ji) k l m", "a picture that has to be on its tile")
        TestRunner:assertEquals(said("nobody"), said())
        -- in the book's order a passage's pictures may lie apart by a hair: the newest is on top all the same
        TestRunner:assertEquals(said(nil, { files[4], files[1] }), "a (da)")
        -- two of one second: the second is the one with the number in its name, which sorts before the first
        local one, two, ten = "2026-12-22 01.47.13 The rows.png", "2026-12-22 01.47.13 The rows (2).png", "2026-12-22 01.47.13 The rows (10).png"
        for _idx, name in ipairs({ one, two, ten }) do index[name] = passage() end
        local same = B.stacked({ { name = ten, mtime = 5 }, { name = one, mtime = 5 }, { name = two, mtime = 5 } }, index)
        TestRunner:assertEquals(#same .. " " .. same[1].all[1].name:sub(21) .. same[1].all[2].name:sub(21) .. same[1].all[3].name:sub(21),
            "1 The rows.pngThe rows (2).pngThe rows (10).png")
        TestRunner:assertEquals(same[1].top.name, ten, "the newest is on top")
        TestRunner:assertEquals(ImageGenerator.stackCount({ "a", "d", "n", "b", "c", "k" }, index), 4)
        TestRunner:assertEquals(ImageGenerator.stackCount({}, index), 0)
        -- every count is of tiles
        local g = B.groups(files, index)
        TestRunner:assertEquals(g[1].count .. " " .. g[2].count .. " " .. g[3].count .. " " .. g[4].count, "9 4 1 4",
            "all, the first book, the second, without a book")
        TestRunner:assertEquals(#g[1].files, 14)
        for _idx, name in ipairs({ "a", "n" }) do index[name].style = "in crayon" end
        TestRunner:assertEquals(B.styles({ files[1], files[14] }, index)[1].count, 1)
        -- the line under a picture says that there are more
        local shown = { label = "x", stack = { all = { 1, 2, 3 } }, entry = { style = "a woodcut print", place = { share = 0.4 } } }
        TestRunner:assertEquals(B.said(shown).line, "40% · Woodcut · Versions: 3")
        TestRunner:assertEquals(B.said(shown, nil, true).line, "Woodcut · 40%", "among them: what tells it from the others first")
        shown.entry.changes = { "at night", "without the\nhat" }
        TestRunner:assertEquals(B.said(shown).line, "40% · Woodcut · Versions: 3", "what was changed is told among them")
        TestRunner:assertEquals(B.said(shown, nil, true).line, "changed: without the hat · 40%")
    end)
    TestRunner:test("versionNames (B1083): each says what tells it from the others", function()
        local B = loadBrowser()
        local BOARD = require("koassistant.images.prompt_writer").LAYOUTS[2].prompt
        local function said(...)
            local files, index = {}, {}
            for i, rec in ipairs({ ... }) do
                files[i] = { name = tostring(i) }
                index[tostring(i)] = rec
            end
            return table.concat(B.versionNames(files, index), " | ")
        end
        TestRunner:assertEquals(said({ style = BOARD .. ", drawn as a woodcut print" }, { style = BOARD .. ", in this style: in crayon" },
            { style = BOARD }), "1. Woodcut | 2. in crayon | 3. Storyboard", "what they all have is left out")
        TestRunner:assertEquals(said({ style = BOARD .. ", drawn as a woodcut print" }, { style = "a woodcut print" }, {}),
            "1. Storyboard, Woodcut | 2. Woodcut | 3. Without a style")
        TestRunner:assertEquals(said({ style = "a woodcut print", model = "m-one" }, { style = "a woodcut print", model = "maker/m-two" },
            { style = "a woodcut print" }), "1. m-one | 2. m-two | 3. Woodcut", "one style: the model that drew it")
        TestRunner:assertEquals(said({ style = "a woodcut print", model = "m-one" }, { style = "a woodcut print", model = "m-one" }),
            "1. Woodcut | 2. Woodcut", "nothing tells them apart: the style")
        TestRunner:assertEquals(said({ model = "m-one" }, { model = "m-one", changes = { "at night", "without the hat" } }),
            "1 | 2. without the hat", "the last change")
        TestRunner:assertEquals(said({ prompt = "P" }, { model = "m-one" }), "1 | 2. m-one")
        TestRunner:assertEquals(said({ prompt = "P" }), "1")
        TestRunner:assertEquals(said(), "")
    end)
    TestRunner:test("inBookOrder and styles (B881): the gallery's other order, and its page of looks", function()
        local B = loadBrowser()
        local files, index = {}, {
            a = { book_file = "/b/two.epub", place = { share = 0.9 }, style = "a woodcut print" },
            b = { book_file = "/b/one.epub", place = { share = 0.5 } },
            c = { book_file = "/b/one.epub", style = "a woodcut print" },
            d = { style = "in crayon" },
            e = { book_file = "/b/one.epub", place = { share = 0.1 }, style = "in crayon" },
            f = { book_file = "/b/two.epub", place = { share = 0.2 }, style = "a woodcut print" },
            g = { book_file = "/b/one.epub", place = { share = 0.5 }, style = "" },
            h = { style = require("koassistant.images.prompt_writer").LAYOUTS[2].prompt .. ", drawn as a woodcut print" },
        }
        for i, name in ipairs({ "a", "b", "c", "d", "e", "f", "g" }) do files[i] = { name = name } end
        local out = {}
        for i, f in ipairs(B.inBookOrder(files, index)) do out[i] = f.name end
        TestRunner:assertEquals(table.concat(out, " "), "f a e b g c d",
            "the book with the newest picture first; one place: newest first; no place, then no book, last")
        TestRunner:assertEquals(files[1].name .. files[7].name, "ag", "the list handed in stays as it was")
        files[8] = { name = "h" }
        out = {}
        for i, s in ipairs(B.styles(files, index)) do
            local names = {}
            for j, f in ipairs(s.files) do names[j] = f.name end
            out[i] = tostring(s.look) .. " " .. table.concat(names, "")
        end
        TestRunner:assertEquals(table.concat(out, " | "), "Woodcut acfh | in crayon de | Storyboard h | false bg",
            "a woodcut storyboard is among both")
    end)
    TestRunner:test("holdText: who drew it, the provenance, then the prompt", function()
        local B = loadBrowser()
        TestRunner:assertEquals(B.holdText({ prompt = "P", provenance = "Written by W.", provider = "openai", model = "m1" }),
            "Drawn by OpenAI / m1.\nWritten by W.\n\nP")
        TestRunner:assertEquals(B.holdText({ prompt = "P" }), "P", "before S7: the prompt alone")
    end)

    TestRunner:test("said (B881): what a picture is of, the line under it, and what the triangle opens", function()
        local B = loadBrowser()
        local said = B.said({ label = "Mara untied", entry = { description = " Mara untied\n the dinghy. ", prompt = "A girl in a boat.",
            provenance = "Prompt written by m.", place = { share = 0.4349 }, style = "a woodcut print",
            book_title = "The Lamp at Black Rocks, an Account in Four Parts" } })
        TestRunner:assertEquals(said.title, "Mara untied the dinghy.", "on one line")
        TestRunner:assertEquals(said.passage, "Mara untied\n the dinghy.", "as the book has it")
        TestRunner:assertEquals(said.line, "43% · Woodcut")
        TestRunner:assertEquals(said.more, "Prompt written by m.\n\nA girl in a boat.")
        -- in a set of several books' the book comes first, short enough for the rest to be read
        said = B.said({ label = "x", entry = { place = { share = 0.4349 }, style = "a woodcut print",
            book_title = "The Lamp at Black Rocks, an Account in Four Parts" } }, true)
        TestRunner:assertEquals(said.line, "The Lamp at Black Rocks, an Ac… · 43% · Woodcut")
        TestRunner:assertEquals(said.title, "x", "no passage on record: the file's own words")
        TestRunner:assertEquals(said.more, nil, "no prompt on record: no triangle")
        -- a picture with no record at all
        said = B.said({ label = "2026-08-01 An owl" })
        TestRunner:assertEquals(said.title, "2026-08-01 An owl")
        TestRunner:assertEquals(said.line, nil)
        -- the record holds a passage's first 300 bytes, and a long prompt is behind Info
        said = B.said({ label = "x", entry = { description = string.rep("a", 300), prompt = string.rep("b", 900) } })
        TestRunner:assertEquals(said.passage, string.rep("a", 300) .. "…")
        TestRunner:assertEquals(#said.more, 400 + #"…")
    end)

    print("  [The picture popup (S9, B537)]")
    local ImageOptions = require("koassistant.images.image_options")
    TestRunner:test("popupItems: a computed label reaches the quick-settings popup", function()
        local items = ImageOptions.popupItems({ { text_func = function() return "Custom…" end, callback = function() end } })
        TestRunner:assertEquals(items[1].text, "Custom…")
    end)
    TestRunner:test("the picture popup's labels: the note and the picks, cut on one line", function()
        TestRunner:assertEquals(ImageOptions.noteLabel(nil), "Add a note…")
        TestRunner:assertEquals(ImageOptions.noteLabel("  "), "Add a note…", "a blank note is no note")
        TestRunner:assertEquals(ImageOptions.noteLabel("at dusk,\n one lit window"), "Note: at dusk, one lit window")
        local long = ImageOptions.noteLabel(string.rep("a", 50))
        TestRunner:assertEquals(long, "Note: " .. string.rep("a", 40) .. "…", "a long note is cut")
        TestRunner:assertEquals(ImageOptions.picksLabel({}), "X-Ray entries: none ▾")
        TestRunner:assertEquals(ImageOptions.picksLabel({ "Gil Rook", "Hollowmere" }), "X-Ray entries: Gil Rook, Hollowmere ▾")
    end)
    TestRunner:test("addNoteEntries: a note's entries first, the earlier note's go, room made by the passage's (B537)", function()
        local xray = { type = "fiction", characters = {
            { name = "Gil Rook" }, { name = "Mara" }, { name = "Tam" }, { name = "Orrin" }, { name = "Hester" },
            { name = "Cass" }, { name = "Jory" },
        } }
        local function list(st) return table.concat(st.picked, "|") end
        local st = { picked = { "Gil Rook" } }
        local left = ImageOptions.addNoteEntries(st, xray, "Mara holds the lamp", "Gil Rook waited.")
        TestRunner:assertEquals(list(st), "Mara|Gil Rook", "the note's first")
        TestRunner:assertEquals(#left, 0)
        ImageOptions.addNoteEntries(st, xray, "Mara again", "Gil Rook waited.")
        TestRunner:assertEquals(list(st), "Mara|Gil Rook", "never twice")
        ImageOptions.addNoteEntries(st, xray, "Tam at dusk", "Gil Rook waited.")
        TestRunner:assertEquals(list(st), "Tam|Gil Rook", "the earlier note's Mara goes with it")
        ImageOptions.addNoteEntries(st, xray, nil, "Gil Rook waited.")
        TestRunner:assertEquals(list(st), "Gil Rook", "a cleared note takes its entries along")
        st = { picked = {} }
        ImageOptions.addNoteEntries(st, xray, "at dusk", "Nobody here.")
        TestRunner:assertEquals(list(st), "", "a note that names nobody adds nobody")
        -- the passage named five: the note's entry takes a passage entry's place
        local passage = "Gil Rook, Mara, Tam, Orrin and Hester."
        st = { picked = { "Gil Rook", "Mara", "Tam", "Orrin", "Hester" } }
        left = ImageOptions.addNoteEntries(st, xray, "and Cass", passage)
        TestRunner:assertEquals(list(st), "Cass|Gil Rook|Mara|Tam|Orrin", "five at most, the passage's last gives way")
        TestRunner:assertEquals(#left, 0)
        -- five picked by hand: nothing gives way, the note's entry is reported
        st = { picked = { "Gil Rook", "Mara", "Tam", "Orrin", "Hester" } }
        left = ImageOptions.addNoteEntries(st, xray, "and Jory", "Nobody here.")
        TestRunner:assertEquals(list(st), "Gil Rook|Mara|Tam|Orrin|Hester", "hand picks stay")
        TestRunner:assertEquals(table.concat(left, "|"), "Jory", "left out, for the notice")
    end)
    TestRunner:test("the picture popup's rows (B537): this picture, then each setting by name and value, a pick saved", function()
        local features = { image_gen_provider = "openai", image_gen_style = "ink" }
        local popup
        local plugin = {
            settings = { data = { features = features }, flush = function() end,
                readSetting = function(_self, k) return k == "features" and features or nil end,
                saveSetting = function(_self, k, v) if k == "features" then features = v end end },
            updateConfigFromSettings = function() end,
            getCurrentModel = function() return "claude-big" end,
            imageStyleItems = function(_self, _after)
                return {
                    { text = "Book illustration", checked_func = function() return features.image_gen_style == "illustration" end,
                      callback = function() features.image_gen_style = "illustration" end },
                    { text = "Ink drawing", checked_func = function() return features.image_gen_style == "ink" end,
                      callback = function() features.image_gen_style = "ink" end },
                    { text_func = function() return "Custom…" end, opens_dialog = true,
                      checked_func = function() return false end, callback = function() popup = "custom" end },
                }
            end,
            showQuickSettingsPopup = function(_self, title, items, _close, on_close)
                popup = { title = title, items = items, on_close = on_close }
            end,
        }
        local function pick(text)
            for _idx, it in ipairs(popup.items) do
                if it.text == text then
                    it.callback()
                    popup.on_close()
                    return
                end
            end
            error("no item " .. text)
        end
        withApikeys({ openai = "sk-real-key" }, function()
            local rebuilt = 0
            local function rebuild() rebuilt = rebuilt + 1 end
            local state = {}
            local xray = { type = "fiction", characters = { { name = "Gil Rook" } } }
            local spec = { writer = true, note = true, xray = xray, passage = "Gil came in.", state = state }
            local rows = ImageOptions.rows(plugin, spec, rebuild)
            local ids, by = {}, {}
            for _idx, r in ipairs(rows) do ids[#ids + 1] = r.id; by[r.id] = r end
            TestRunner:assertEquals(table.concat(ids, ","), "picture,prompt,style,look,drawn")
            TestRunner:assert(by.picture.gap == nil and by.prompt.gap == true and by.style.gap == nil and by.look.gap == nil,
                "the picture's own buttons, then the settings as one table below a space")
            TestRunner:assertEquals(by.picture.items[1].text, "Add a note…")
            TestRunner:assertEquals(by.picture.items[2].text, "X-Ray entries: none ▾")
            TestRunner:assert(by.picture.items[2].enabled, "the picks button is live with the writer on")
            TestRunner:assertEquals(#by.prompt.items, 1, "Prompt has its row to itself (B882)")
            TestRunner:assertEquals(by.prompt.items[1].text, "Prompt: Written by AI ▾",
                "Write the prompt with AI as a dial, on by default")
            TestRunner:assertEquals(by.style.items[1].text, "Style: Ink drawing ▾", "the creation form's dials: name, value, arrow")
            TestRunner:assertEquals(by.style.items[2].text, "Layout: One scene ▾", "what kind of picture, beside how it is drawn")
            TestRunner:assertEquals(by.look.items[1].text, "Shape: Fit my screen ▾", "Shape on its default")
            TestRunner:assertEquals(by.look.items[2].text, "Detail: Draft ▾", "Detail on its default")
            TestRunner:assertEquals(by.drawn.items[1].text, "Provider: OpenAI ▾")
            TestRunner:assertEquals(by.drawn.items[2].text, "Model: gpt-image-2.6-flare ▾", "the model that draws, by its id")
            -- a value opens its list; a pick is the setting, then the popup rebuilds
            by.look.items[1].callback()
            TestRunner:assertEquals(popup.title, "Shape: Fit my screen", "titled as Settings titles the row")
            TestRunner:assert(popup.on_close == rebuild, "the list comes back to the popup")
            pick("Portrait")
            TestRunner:assertEquals(features.image_gen_shape, "portrait")
            TestRunner:assertEquals(rebuilt, 1)
            rows = ImageOptions.rows(plugin, spec, rebuild)
            for _idx, r in ipairs(rows) do by[r.id] = r end
            TestRunner:assertEquals(by.look.items[1].text, "Shape: Portrait ▾", "the rebuilt row shows the pick")
            by.style.items[1].callback()
            pick("Book illustration")
            TestRunner:assertEquals(features.image_gen_style, "illustration")
            -- the Layout's list is the Settings row's; a pick is the setting
            by.style.items[2].callback()
            TestRunner:assertEquals(popup.title, "Layout: One scene", "titled as Settings titles the row")
            TestRunner:assertEquals(#popup.items, 3)
            pick("Storyboard")
            TestRunner:assertEquals(features.image_gen_layout, "storyboard")
            rows = ImageOptions.rows(plugin, spec, rebuild)
            for _idx, r in ipairs(rows) do by[r.id] = r end
            TestRunner:assertEquals(by.style.items[2].text, "Layout: Storyboard ▾")
            TestRunner:assertEquals(by.style.items[1].text, "Style: Book illustration ▾", "the Style is its own choice")
            by.style.items[2].callback()
            pick("One scene")
            TestRunner:assertEquals(features.image_gen_layout, "scene")
            by.style.items[1].callback()
            TestRunner:assertEquals(popup.items[3].text, "Custom…", "a computed label")
            popup.items[3].callback()
            TestRunner:assertEquals(popup, "custom", "Custom… opens its own box (it rebuilds the popup itself)")
            -- the provider's picker, titled as Settings titles the row
            by.drawn.items[1].callback()
            TestRunner:assertEquals(popup.title, "Provider: OpenAI")
            TestRunner:assert(popup.on_close == rebuild, "the picker comes back to the popup")
            -- the writer off, picked in the Prompt list: nothing reads the picks
            by.prompt.items[1].callback()
            TestRunner:assertEquals(popup.title, "Prompt")
            -- who writes it (B850): the chat model, the fast model, another model, or nobody
            TestRunner:assertEquals(#popup.items, 4)
            TestRunner:assertEquals(popup.items[1].text, "Written by AI: chat model (claude-big)")
            TestRunner:assert(popup.items[2].text:find("^Written by AI: fast model %(claude"), popup.items[2].text)
            TestRunner:assertEquals(popup.items[3].text, "Written by AI: another model…")
            TestRunner:assert(popup.items[3].opens_dialog, "the model list is a window of its own")
            TestRunner:assertEquals(popup.items[4].text, "The passage as is, with your note and the style")
            TestRunner:assert(popup.items[1].checked_func() and not popup.items[2].checked_func()
                and not popup.items[4].checked_func(), "the list stands on the chat model")
            pick("Written by AI: chat model (claude-big)")
            TestRunner:assert(features.image_gen_writer ~= false, "picking the value it has changes nothing")
            TestRunner:assertEquals(features.image_gen_writer_model, "chat")
            pick("The passage as is, with your note and the style")
            TestRunner:assertEquals(features.image_gen_writer, false)
            by.prompt.items[1].callback()
            TestRunner:assert(popup.items[4].checked_func() and not popup.items[1].checked_func(),
                "the writer off: no model row is marked")
            pick(popup.items[2].text)
            TestRunner:assert(features.image_gen_writer ~= false, "a pick of who writes turns the writer on")
            TestRunner:assertEquals(features.image_gen_writer_model, "fast")
            by.prompt.items[1].callback()
            TestRunner:assert(popup.items[2].checked_func(), "and the list stands on it")
            pick("The passage as is, with your note and the style")
            TestRunner:assertEquals(features.image_gen_writer, false)
            TestRunner:assertEquals(features.image_gen_writer_model, "fast", "the writer's model is kept for the next time")
            rows = ImageOptions.rows(plugin, spec, rebuild)
            for _idx, r in ipairs(rows) do by[r.id] = r end
            TestRunner:assert(by.picture.items[2].enabled == false, "the picks button grays with the writer off")
            TestRunner:assertEquals(by.prompt.items[1].text, "Prompt: Passage as is ▾")
            -- the picture's own state on the buttons
            state.note, state.picked = "at dusk", { "Gil Rook" }
            rows = ImageOptions.rows(plugin, spec, rebuild)
            TestRunner:assertEquals(rows[1].items[1].text, "Note: at dusk")
            TestRunner:assertEquals(rows[1].items[2].text, "X-Ray entries: Gil Rook ▾")
            -- no X-Ray entries to pick: no picks button
            rows = ImageOptions.rows(plugin, { writer = true, note = true, xray = { type = "fiction" }, state = {} }, rebuild)
            TestRunner:assertEquals(#rows[1].items, 1, "the note alone")
            -- the gallery's: settings only, the Style and the Layout first
            rows = ImageOptions.rows(plugin, {}, rebuild)
            ids = {}
            for _idx, r in ipairs(rows) do ids[#ids + 1] = r.id end
            TestRunner:assertEquals(table.concat(ids, ","), "style,look,drawn", "no Prompt row where no prompt is written")
            TestRunner:assert(rows[1].gap == nil, "no space over the first table")
            TestRunner:assertEquals(#rows[1].items, 2)
            TestRunner:assertEquals(rows[1].items[2].text, "Layout: One scene ▾")
            -- with the note above them, the two start the settings below a space
            rows = ImageOptions.rows(plugin, { note = true, state = {} }, rebuild)
            TestRunner:assert(rows[2].id == "style" and rows[2].gap == true, "a space over the settings")
            -- a retired id shows as the model that draws (the request's resolver)
            features.image_gen_provider = "xai"
            features.image_gen_model_xai = "grok-imagine-image-pro"
            withApikeys({ xai = "xai-real-key" }, function()
                rows = ImageOptions.rows(plugin, {}, rebuild)
                for _idx, r in ipairs(rows) do by[r.id] = r end
                TestRunner:assertEquals(by.drawn.items[2].text, "Model: grok-imagine-image-2.0 ▾")
            end)
            -- a long typed style is cut on its button
            features.image_gen_provider = "openai"
            features.image_gen_style, features.image_gen_style_custom = "custom", string.rep("a 1920s travel poster ", 8)
            rows = ImageOptions.rows(plugin, {}, rebuild)
            TestRunner:assert(#rows[1].items[1].text <= 36 and rows[1].items[1].text:find("… ▾$") ~= nil,
                "cut to share its row with the Layout: " .. rows[1].items[1].text)
            -- a chat provider that cannot draw: no model
            features.image_gen_provider = "auto"
            features.provider = "anthropic"
            rows = ImageOptions.rows(plugin, {}, rebuild)
            for _idx, r in ipairs(rows) do by[r.id] = r end
            TestRunner:assertEquals(#by.drawn.items, 1, "no model button")
            TestRunner:assertEquals(by.drawn.items[1].text, "Provider: Follow main provider ▾")
        end)
    end)

    TestRunner:test("Prompt writer's list (B850): the chat model, the fast model, or a model of its own from the model list", function()
        local ModelLists = require("koassistant.request.model_lists")
        local real_tier, real_switch = ModelLists.resolveTierTarget, package.loaded["koassistant.ui.model_switch"]
        ModelLists.resolveTierTarget = function(p, tier)
            if tier == "fast" and p == "anthropic" then return "anthropic", "claude-fast" end
            return nil
        end
        local shown_list
        package.loaded["koassistant.ui.model_switch"] = {
            show = function(_plugin, on_switched, opts) shown_list = { done = on_switched, opts = opts } end,
        }
        local features = { provider = "anthropic" }
        local updated, afters, menu_updates = 0, 0, 0
        local plugin = {
            settings = { data = { features = features }, flush = function() end,
                readSetting = function(_self, k) return k == "features" and features or nil end,
                saveSetting = function(_self, k, v) if k == "features" then features = v end end },
            updateConfigFromSettings = function() updated = updated + 1 end,
            getCurrentModel = function() return "claude-big" end,
            getProviderDisplayName = function(_self, id) return id == "openai" and "OpenAI" or id end,
        }
        plugin.imageWriterModelItems = function(self, after) return ImageOptions.writerModelItems(self, after) end
        local ok, err = pcall(function()
            local PromptWriter = require("koassistant.images.prompt_writer")
            local items = ImageOptions.writerModelItems(plugin, function() afters = afters + 1 end)
            local function texts()
                local out = {}
                for _i, it in ipairs(items) do out[#out + 1] = (it.checked_func() and "[x] " or "[ ] ") .. it.text_func() end
                return table.concat(out, " | ")
            end
            TestRunner:assertEquals(texts(), "[x] Chat model (claude-big) | [ ] Fast model (claude-fast) | [ ] Another model…",
                "each choice names its model; the chat model by default")
            TestRunner:assertEquals(updated, 0, "building the list writes nothing (the menu search builds it)")
            TestRunner:assertEquals(ImageOptions.writerModelLabel(features), "Chat model")
            items[2].callback()
            TestRunner:assertEquals(features.image_gen_writer_model, "fast")
            TestRunner:assertEquals(ImageOptions.writerModelLabel(features), "Fast model")
            -- Another model…: the usual model list; closing it changes nothing
            items[3].callback({ updateItems = function() menu_updates = menu_updates + 1 end })
            TestRunner:assertEquals(shown_list.opts.title, "Prompt writer")
            TestRunner:assertEquals(shown_list.opts.current, false, "no model picked yet: no row marked")
            TestRunner:assertEquals(features.image_gen_writer_model, "fast", "nothing changes until a model is picked")
            shown_list.opts.pick("openai", "gpt-big")
            shown_list.done()
            TestRunner:assertEquals(features.image_gen_writer_model, "pick")
            TestRunner:assertEquals(features.image_gen_writer_pick.provider .. "/" .. features.image_gen_writer_pick.model, "openai/gpt-big")
            TestRunner:assertEquals(menu_updates, 1, "the Settings list draws again")
            TestRunner:assertEquals(afters, 1, "and the caller's popup")
            TestRunner:assertEquals(texts(),
                "[ ] Chat model (claude-big) | [ ] Fast model (claude-fast) | [x] Another model (gpt-big · OpenAI)",
                "a model of another provider is named with it")
            TestRunner:assertEquals(ImageOptions.writerModelLabel(features), "gpt-big")
            local p, m = PromptWriter.target(features, "anthropic")
            TestRunner:assertEquals(p .. "/" .. m, "openai/gpt-big", "the writer's request goes there")
            -- back on the chat model, the picked model stays on its row and leads the list, unmarked
            items[1].callback()
            TestRunner:assertEquals(features.image_gen_writer_model, "chat")
            TestRunner:assertEquals(texts(),
                "[x] Chat model (claude-big) | [ ] Fast model (claude-fast) | [ ] Another model (gpt-big · OpenAI)")
            items[3].callback()
            TestRunner:assertEquals(shown_list.opts.current, false, "not in use: not marked, so a tap takes it again")
            TestRunner:assertEquals(shown_list.opts.first[1].model, "gpt-big", "it leads the list")
            TestRunner:assertEquals(shown_list.opts.start.provider, "openai", "More models… starts there")
            shown_list.opts.pick("anthropic", "claude-other")
            items[3].callback()
            TestRunner:assertEquals(shown_list.opts.current.model, "claude-other", "in use: the row marked")
            TestRunner:assertEquals(texts():match("%[x%] (.+)$"), "Another model (claude-other)",
                "a model of the chat provider by its id alone")
            -- the picture popup's wording of the same list: who writes, the model by its id alone
            local function written()
                local out = {}
                for _i, it in ipairs(ImageOptions.writerModelItems(plugin, nil, { written = true })) do
                    out[#out + 1] = (it.checked_func() and "[x] " or "[ ] ") .. it.text_func()
                end
                return table.concat(out, " | ")
            end
            features.image_gen_writer_pick = { provider = "openai", model = "gpt-big" }
            TestRunner:assertEquals(written(), "[ ] Written by AI: chat model (claude-big)"
                .. " | [ ] Written by AI: fast model (claude-fast) | [x] Written by AI: another model (gpt-big)",
                "no provider's name: a row longer than the popup is wide is drawn smaller")
            -- a provider with no fast model known: said in Settings, no row in the popup unless it is the one in use
            features.provider = "ollama"
            TestRunner:assertEquals(items[2].text_func(), "Fast model (none known, so the chat model)")
            TestRunner:assertEquals(written(), "[ ] Written by AI: chat model (claude-big) | [x] Written by AI: another model (gpt-big)")
            features.image_gen_writer_model = "fast"
            TestRunner:assertEquals(written(), "[ ] Written by AI: chat model (claude-big)"
                .. " | [x] Written by AI: fast model (none known) | [ ] Written by AI: another model (gpt-big)")
            features.provider, features.image_gen_writer_model = "anthropic", "pick"
            features.image_gen_writer_pick = { provider = "anthropic", model = "claude-other" }
            -- the Settings row: its label, and the same list when it opens
            local SettingsSchema = require("koassistant.ui.settings_schema")
            local SettingsManager = require("koassistant.ui.settings_manager")
            local item = SettingsSchema:getItemById("image_gen_writer_model")
            local row = SettingsManager:createMenuItem(plugin, item, SettingsSchema)
            TestRunner:assertEquals(row.text_func(), "Prompt writer: claude-other")
            TestRunner:assertEquals(#row.sub_item_table_func(), 3, "the row opens the same three choices")
            TestRunner:assertEquals(item.default, "chat")
            features.image_gen_writer = false
            TestRunner:assertEquals(row.enabled_func(), false, "grayed while no prompt is written")
            features.image_gen_writer = nil
            -- a stored value nobody knows, or a pick with nothing stored, reads as the chat model
            TestRunner:assertEquals(PromptWriter.writerMode({ image_gen_writer_model = "pick" }), "chat")
            TestRunner:assertEquals(PromptWriter.writerMode({ image_gen_writer_model = "pick",
                image_gen_writer_pick = { provider = "openai", model = "" } }), "chat")
            TestRunner:assertEquals(PromptWriter.writerMode({ image_gen_writer_model = "turbo" }), "chat")
        end)
        ModelLists.resolveTierTarget = real_tier
        package.loaded["koassistant.ui.model_switch"] = real_switch
        if not ok then error(err, 0) end
    end)
    TestRunner:test("a model of its own writes the prompt, and the question names its provider (B850)", function()
        withApikeys({ openai = "sk-real-key" }, function()
            local picked = { image_gen_writer_model = "pick", image_gen_writer_pick = { provider = "gemini", model = "gemini-big" } }
            withRun("A girl on black rocks.", function(cap)
                ImageGenerator._askAndRun("openai", "Mara ran to the rocks.", config(picked), mockSettings({}), nil, {})
                TestRunner:assertEquals(cap.writer.cfg.provider, "gemini", "the picked model's provider, not the chat provider")
                TestRunner:assertEquals(cap.writer.cfg.model, "gemini-big")
                TestRunner:assertEquals(cap.image.provider, "openai", "the image provider still draws")
                TestRunner:assert(cap.image.prompt:find("A girl on black rocks.", 1, true), cap.image.prompt)
            end)
            withRun("A scene.", function(cap)
                local f = { nearby_text_sharing = "ask" }
                for k, v in pairs(picked) do f[k] = v end
                ImageGenerator._askAndRun("openai", "Mara ran.", config(f), mockSettings({}), nil,
                    { window = { prev = "The storm broke.", next = " Waves rose." } })
                TestRunner:assertEquals(cap.writer, nil, "nothing sent before the answer")
                local q = cap.shown[1]
                TestRunner:assert(q and q.title:find("Generate Image will send to Gemini, to write the prompt, and to OpenAI, to draw it:", 1, true),
                    q and q.title)
            end)
            -- the same provider writes and draws: one recipient
            withRun("A scene.", function(cap)
                local f = { nearby_text_sharing = "ask", image_gen_writer_model = "pick",
                    image_gen_writer_pick = { provider = "openai", model = "gpt-big" } }
                ImageGenerator._askAndRun("openai", "Mara ran.", config(f), mockSettings({}), nil,
                    { window = { prev = "The storm broke.", next = " Waves rose." } })
                local q = cap.shown[1]
                TestRunner:assert(q and q.title:find("will send to OpenAI, to write the prompt and to draw it:", 1, true),
                    q and q.title)
            end)
        end)
    end)

    TestRunner:test("providerFirst: the question before the popup only when nobody can draw", function()
        local saved_ask = ImageGenerator.askProvider
        local asked, picked_cb
        ImageGenerator.askProvider = function(main, choices, _plugin, on_pick)
            asked = { main = main, keyed = listed(choices) }
            picked_cb = on_pick
        end
        local features = {}
        local plugin = {
            settings = { data = { features = features }, flush = function() end,
                readSetting = function(_self, k) return k == "features" and features or nil end,
                saveSetting = function(_self, k, v) if k == "features" then features = v end end },
            updateConfigFromSettings = function() end,
        }
        local ok, err = pcall(function()
            withApikeys({ openai = "sk-real-key" }, function()
                local ready = 0
                features.image_gen_provider = "openai"
                ImageGenerator.providerFirst(plugin, function() ready = ready + 1 end)
                TestRunner:assertEquals(ready, 1, "a provider that draws: the popup at once")
                TestRunner:assert(asked == nil, "no question")
                features.image_gen_provider = "auto"
                features.provider = "anthropic"
                ImageGenerator.providerFirst(plugin, function() ready = ready + 1 end)
                TestRunner:assertEquals(ready, 1, "the question first")
                TestRunner:assertEquals(asked.main, "anthropic")
                TestRunner:assertEquals(asked.keyed, "openai", "the keyed image providers")
                picked_cb("openai")
                TestRunner:assertEquals(features.image_gen_provider, "openai", "the answer saved as Provider")
                TestRunner:assertEquals(ready, 2, "then the popup")
            end)
            withApikeys({}, function()
                asked = nil
                local ready = 0
                features.image_gen_provider = "auto"
                ImageGenerator.providerFirst(plugin, function() ready = ready + 1 end)
                TestRunner:assert(ready == 1 and asked == nil,
                    "no key at all and no box to enter one in: nothing to ask, the generator's notice says it")
            end)
        end)
        ImageGenerator.askProvider = saved_ask
        if not ok then error(err, 0) end
    end)

    -- The run with the transport answered here (B844, B845): writer(n) is the
    -- prompt writer's n-th answer (false = it fails), respond(n, url, request)
    -- the n-th HTTP answer (status, body). The fork and the pipe run at once;
    -- cap.step() hands the pending answer to the run, cap.tap(text) taps a
    -- button of the window shown last.
    local function withTransport(spec, fn)
        local UIManager = require("ui/uimanager")
        local ffiutil = require("ffi/util")
        local ffi = require("ffi")
        local saved = {
            gq = package.loaded["koassistant.request.gpt_query"],
            sh = package.loaded["koassistant.request.stream_handler"],
            time = package.loaded["ui/time"],
            show = UIManager.show, close = UIManager.close, unschedule = UIManager.unschedule,
            schedule = UIManager.scheduleIn, repaint = UIManager.forceRePaint,
            run = ffiutil.runInSubProcess, read = ffi.C.read, ffi_string = ffi.string,
            fetch = BaseHandler.fetchInSubprocess, write = BaseHandler.writeAllToFD,
            save = ImageGenerator.saveImage,
        }
        local cap = { shown = {}, requests = {}, writers = {}, windows = 0, network_checks = 0 }
        saved.network = package.loaded["ui/network/manager"]
        -- connected unless the test says otherwise (spec.offline: the reader declines Wi-Fi)
        package.loaded["ui/network/manager"] = {
            runWhenConnected = function(_self, run)
                cap.network_checks = cap.network_checks + 1
                if not spec.offline then run() end
            end,
        }
        UIManager.unschedule = function() end
        UIManager.close = function() end
        UIManager.forceRePaint = function() end
        package.loaded["koassistant.request.gpt_query"] = {
            query = function(messages, cfg, cb)
                cap.writers[#cap.writers + 1] = { messages = messages, cfg = cfg }
                local answer = spec.writer and spec.writer(#cap.writers)
                if answer == false then cb(false, nil, "HTTP 500: upstream down") else cb(true, answer or "A scene.") end
            end,
        }
        package.loaded["koassistant.request.stream_handler"] = {
            showToolStatusDialog = function(o)
                cap.windows, cap.window = cap.windows + 1, o
                return { setText = function(t) cap.status_text = t end, close = function() end }
            end,
            createWaitingAnimation = function()
                return { getNextFrame = function() return "." end, reset = function() end }
            end,
        }
        package.loaded["ui/time"] = { now = function() return 0 end, to_ms = function(t) return t * 1000 end }
        UIManager.show = function(_self, w) cap.shown[#cap.shown + 1] = w end
        local pipe, poll
        BaseHandler.fetchInSubprocess = function(url, request)
            cap.requests[#cap.requests + 1] = { url = url, method = request.method, headers = request.headers,
                body = request.body, redirect = request.redirect }
            return spec.respond(#cap.requests, url, request)
        end
        BaseHandler.writeAllToFD = function(_fd, data) pipe = data end
        ffiutil.runInSubProcess = function(child)
            child(1, 2)
            return 1, 3
        end
        ffi.C.read = function(_fd, buf)
            buf.data, pipe = pipe, nil
            return buf.data and #buf.data or 0
        end
        ffi.string = function(buf) return buf.data end
        UIManager.scheduleIn = function(_self, delay, task)
            if delay == 0.15 then poll = task end
        end
        ImageGenerator.saveImage = function(bytes, _description, _book_info, prompt, provenance, meta)
            cap.saved = { bytes = bytes, prompt = prompt, provenance = provenance, meta = meta }
            return "/tmp/koreader/picture.jpg"
        end
        function cap.step()
            local task = poll
            poll = nil
            assert(task, "no answer is pending")
            task()
        end
        function cap.pending() return poll ~= nil end
        -- the pending answer, taken out: a second run can start before it comes
        function cap.take()
            local task = poll
            poll = nil
            return task
        end
        function cap.texts()
            local out = {}
            local w = cap.shown[#cap.shown]
            for _i, row in ipairs(w and w.buttons or {}) do
                for _j, b in ipairs(row) do out[#out + 1] = b.text end
            end
            return out
        end
        function cap.tap(text)
            local w = cap.shown[#cap.shown]
            for _i, row in ipairs(w and w.buttons or {}) do
                for _j, b in ipairs(row) do
                    if b.text == text then return b.callback() end
                end
            end
            error("no button " .. text .. " among: " .. table.concat(cap.texts(), " | "), 2)
        end
        function cap.body(n)
            return require("json").decode(cap.requests[n].body)
        end
        local ok, err = pcall(fn, cap)
        package.loaded["koassistant.request.gpt_query"] = saved.gq
        package.loaded["koassistant.request.stream_handler"] = saved.sh
        package.loaded["ui/time"] = saved.time
        package.loaded["ui/network/manager"] = saved.network
        UIManager.show, UIManager.close, UIManager.unschedule = saved.show, saved.close, saved.unschedule
        UIManager.scheduleIn, UIManager.forceRePaint = saved.schedule, saved.repaint
        ffiutil.runInSubProcess, ffi.C.read, ffi.string = saved.run, saved.read, saved.ffi_string
        BaseHandler.fetchInSubprocess, BaseHandler.writeAllToFD = saved.fetch, saved.write
        ImageGenerator.saveImage = saved.save
        if not ok then error(err, 0) end
    end
    local PICTURE = '{"data":[{"b64_json":"PICTURE"}]}'
    local PromptWriterB = require("koassistant.images.prompt_writer")

    print("  [A refused picture: a plainer description (B844)]")
    -- OpenAI's own refusal of a finished picture, as a provider and a gateway pass it on
    local MODERATION = '{"error":{"message":"Your request was rejected by the safety system.","type":"image_generation_user_error","param":null,"code":"moderation_blocked","moderation_details":{"moderation_stage":"output","categories":["other"]}}}'
    local MODERATION_INPUT = MODERATION:gsub('"moderation_stage":"output"', '"moderation_stage":"input"')
    TestRunner:test("safetyRefusal: the safety check's refusals, however worded, what was refused, and nothing else", function()
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(400, MODERATION), "picture", "OpenAI's code, the picture it made")
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(400, MODERATION_INPUT), "prompt", "the prompt itself, where it says so")
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(400,
            '{"error":{"code":"content_policy_violation","message":"This request has been blocked."}}'), "picture",
            "the older code: it does not say what, so a plainer description may be tried")
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(400,
            '{"error":{"type":"content_filter","message":"blocked"}}'), "picture", "a code in the type field")
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(400,
            '{"code":"400","error":"Generated image rejected by content moderation."}'), "picture", "an error that is a sentence")
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(422, '{"detail":"Rejected by the content policy."}'), "picture",
            "a FastAPI server's detail")
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(400,
            '[{"error":{"code":400,"message":"Blocked by the safety system.","status":"INVALID_ARGUMENT"}}]'), "picture",
            "Google's one-element list")
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(400,
            '{"error":{"message":"Unknown parameter: \'output_format\'.","param":"output_format","code":"unknown_parameter"}}'),
            nil, "a wrong request")
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(401, MODERATION), nil, "a key's refusal is never the picture's")
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(429,
            '{"error":{"message":"Rate limit reached for moderation."}}'), nil, "nor is a rate limit")
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(500, "<html>moderation</html>"), nil, "a body that is no JSON")
        -- Replicate's models, in their own words (B971)
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(200, '{"status":"failed","error":"The input or output was flagged as '
            .. 'sensitive. Please try again with different inputs. (E005) (abc)"}'), "picture", "E005")
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(200,
            '{"status":"failed","error":"NSFW content detected. Try running it again, or try a different prompt."}'), "picture")
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(200, '{"status":"failed","error":"Input validation error: 404 Client '
            .. 'Error: Not Found for url: https://example.com/a.png"}'), nil, "an ordinary fault of the input has its own sentence")
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(400, '{"error":"User Input Error"}'), nil,
            "another server's words for any wrong field")
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(400, nil), nil)
    end)
    TestRunner:test("errorMessage marks a refusal, and reads a FastAPI server's sentence", function()
        local message, refused = ImageGenerator.errorMessage(400, MODERATION)
        TestRunner:assert(message:find("OpenAI's moderation refused the picture it made.", 1, true), message)
        TestRunner:assertEquals(refused, "picture")
        message, refused = ImageGenerator.errorMessage(400, '{"error":{"message":"model is required"}}')
        TestRunner:assertEquals(message, "HTTP 400: model is required")
        TestRunner:assertEquals(refused, nil)
        message, refused = ImageGenerator.errorMessage(404, '{"detail":"Not Found"}')
        TestRunner:assertEquals(message, "HTTP 404: Not Found", "the detail, not the JSON")
        TestRunner:assertEquals(refused, nil)
        message, refused = ImageGenerator.errorMessage(400, MODERATION_INPUT)
        TestRunner:assert(message:find("OpenAI's moderation refused the prompt", 1, true), message)
        TestRunner:assertEquals(refused, "prompt", "a refused prompt is no refused picture: the passage's own words")
    end)
    TestRunner:test("parseResponse marks Gemini's safety reasons and a refusal inside a 200", function()
        local _r, message, refused = ImageGenerator.parseResponse("gemini",
            '{"candidates":[{"finishReason":"IMAGE_SAFETY","content":{"parts":[]}}]}')
        TestRunner:assert(message:find("Google's safety filter refused the picture (IMAGE_SAFETY).", 1, true), message)
        TestRunner:assertEquals(refused, "picture")
        _r, message, refused = ImageGenerator.parseResponse("gemini",
            '{"candidates":[{"finishReason":"IMAGE_RECITATION","content":{"parts":[]}}]}')
        TestRunner:assertEquals(refused, "picture", "too close to a known work: " .. tostring(message))
        _r, message, refused = ImageGenerator.parseResponse("gemini", '{"promptFeedback":{"blockReason":"PROHIBITED_CONTENT"}}')
        TestRunner:assert(message:find("Gemini refused the prompt (PROHIBITED_CONTENT).", 1, true), message)
        TestRunner:assertEquals(refused, "prompt", "a prompt blocked outright is a refused prompt, not a refused picture")
        _r, _r, refused = ImageGenerator.parseResponse("gemini",
            '{"candidates":[{"finishReason":"STOP","content":{"parts":[{"text":"Here you go."}]}}]}')
        TestRunner:assertEquals(refused, nil, "an answer without a picture is no refusal")
        _r, _r, refused = ImageGenerator.parseResponse("openai", MODERATION)
        TestRunner:assertEquals(refused, "picture", "a gateway that answers 200 with the refusal")
        _r, _r, refused = ImageGenerator.parseResponse("openai", MODERATION_INPUT)
        TestRunner:assertEquals(refused, "prompt", "and with the refusal of the prompt")
        _r, _r, refused = ImageGenerator.parseResponse("openai", '{"error":"Unexpected endpoint or method."}')
        TestRunner:assertEquals(refused, nil)
    end)
    TestRunner:test("a refused picture offers a plainer description: the writer writes again, the picture is drawn", function()
        withApikeys({ openai = "sk-real-key" }, function()
            withTransport({
                writer = function(n)
                    return n == 1 and "A white-haired swordsman with a wolf medallion and two swords leans on a rail."
                        or "A white-haired man with one plain sword leans on a rail."
                end,
                respond = function(n) if n == 1 then return 400, MODERATION end return 200, PICTURE end,
            }, function(cap)
                ImageGenerator._askAndRun("openai", "He leaned over the rail.", config(), mockSettings({}), nil, {})
                TestRunner:assertEquals(#cap.requests, 1, "one image request so far")
                cap.step()
                local notice = cap.shown[#cap.shown]
                TestRunner:assert(notice.title:find("OpenAI's moderation refused the picture it made.", 1, true), notice.title)
                TestRunner:assert(notice.title:find("looks like a well-known character from a film or a game", 1, true),
                    notice.title)
                TestRunner:assertEquals(table.concat(cap.texts(), " | "), "Try a plainer description | Close")
                TestRunner:assertEquals(#cap.writers, 1, "nothing more is asked before the tap")
                TestRunner:assertEquals(cap.saved, nil)

                cap.tap("Try a plainer description")
                TestRunner:assertEquals(#cap.writers, 2, "the writer is asked once more")
                local again = cap.writers[2]
                TestRunner:assertEquals(again.cfg.system.text, PromptWriterB.plainerSystemText())
                TestRunner:assertEquals(again.cfg.provider, "anthropic", "the writer that wrote the first prompt")
                TestRunner:assertEquals(again.messages[#again.messages].content,
                    "A white-haired swordsman with a wolf medallion and two swords leans on a rail.",
                    "the refused prompt, without its no-text line")
                TestRunner:assertEquals(cap.windows, 2, "a new progress window for the second try")
                TestRunner:assertEquals(#cap.requests, 2, "the picture is asked for again")
                TestRunner:assertEquals(cap.body(2).prompt, "A white-haired man with one plain sword leans on a rail. "
                    .. PromptWriterB.NO_TEXT)
                cap.step()
                TestRunner:assert(cap.saved, "the second picture is saved")
                TestRunner:assertEquals(cap.saved.bytes, "PICTURE")
                TestRunner:assertEquals(cap.saved.meta.written, true)
                TestRunner:assert(cap.saved.provenance:find("Prompt written by", 1, true), cap.saved.provenance)
                TestRunner:assert(cap.saved.provenance:find(
                    "Written again in plainer words by", 1, true)
                    and cap.saved.provenance:find("after the image provider refused the picture.", 1, true),
                    cap.saved.provenance)
            end)
        end)
    end)
    TestRunner:test("one offer a run: a second refusal is a plain notice, and so is a rewrite that fails", function()
        withApikeys({ openai = "sk-real-key" }, function()
            withTransport({ respond = function() return 400, MODERATION end }, function(cap)
                ImageGenerator._askAndRun("openai", "He leaned over the rail.", config(), mockSettings({}), nil, {})
                cap.step()
                cap.tap("Try a plainer description")
                cap.step()
                local last = cap.shown[#cap.shown]
                TestRunner:assertEquals(last.buttons, nil, "no second offer")
                TestRunner:assert(last.text:find("OpenAI's moderation refused the picture it made.", 1, true), last.text)
                TestRunner:assertEquals(#cap.writers, 2)
                TestRunner:assertEquals(#cap.requests, 2)
            end)
            withTransport({
                writer = function(n) if n == 2 then return false end return "A scene." end,
                respond = function() return 400, MODERATION end,
            }, function(cap)
                ImageGenerator._askAndRun("openai", "He leaned over the rail.", config(), mockSettings({}), nil, {})
                cap.step()
                cap.tap("Try a plainer description")
                local last = cap.shown[#cap.shown]
                TestRunner:assert(last.text:find("The prompt writer failed (HTTP 500: upstream down), so the picture was not tried again.",
                    1, true), last.text)
                TestRunner:assertEquals(#cap.requests, 1, "no second picture without a new prompt")
            end)
        end)
    end)
    TestRunner:test("the reader's own words refused (B965): theirs to change, from the notice; any other failure says where they are kept", function()
        withApikeys({ openai = "sk-real-key", gemini = "gm-real-key" }, function()
            local changed = 0
            local function own() return { words = true, back = function() changed = changed + 1 end } end
            -- as typed: no writer, so nothing to write more plainly
            withTransport({ respond = function() return 400, MODERATION end }, function(cap)
                ImageGenerator._askAndRun("openai", "a duel at dawn", config(), mockSettings({}), nil, own())
                cap.step()
                TestRunner:assertEquals(table.concat(cap.texts(), " | "), "Try with Gemini | Change the words… | Close")
                TestRunner:assert(not cap.shown[#cap.shown].title:find("Restore last input", 1, true), "a button, not a hint")
                cap.tap("Change the words…")
                TestRunner:assertEquals(changed, 1)
                TestRunner:assertEquals(#cap.requests, 1, "nothing is sent by it")
            end)
            -- written out by AI: the plainer description too
            withTransport({ respond = function() return 400, MODERATION end }, function(cap)
                ImageGenerator._askAndRun("openai", "a duel at dawn", config({ image_gen_words_writer = true }),
                    mockSettings({}), nil, own())
                cap.step()
                TestRunner:assertEquals(table.concat(cap.texts(), " | "),
                    "Try a plainer description | Try with Gemini | Change the words… | Close")
            end)
            withTransport({ respond = function() return 500, '{"error":{"message":"upstream down"}}' end }, function(cap)
                ImageGenerator._askAndRun("openai", "a duel at dawn", config(), mockSettings({}), nil, own())
                cap.step()
                local last = cap.shown[#cap.shown]
                TestRunner:assertEquals(last.buttons, nil, "a server's fault: a notice")
                TestRunner:assertEquals(last.text, "Image generation failed:\n\nHTTP 500: upstream down\n\n"
                    .. "Your words are kept: open a chat window and tap the gear ⚙, then \"Restore last input\".")
            end)
        end)
        withApikeys({ openai = "sk-real-key" }, function()
            -- nobody else to ask: the words alone, for a refused picture and a refused prompt
            for _idx, answer in ipairs({ MODERATION, MODERATION_INPUT }) do
                withTransport({ respond = function() return 400, answer end }, function(cap)
                    ImageGenerator._askAndRun("openai", "a duel at dawn", config(), mockSettings({}), nil,
                        { words = true, back = function() end })
                    cap.step()
                    TestRunner:assertEquals(table.concat(cap.texts(), " | "), "Change the words… | Close")
                    local title = cap.shown[#cap.shown].title
                    TestRunner:assert(not title:find("nother provider", 1, true), "and no word of another provider: " .. title)
                end)
            end
        end)
    end)
    TestRunner:test("Google's refusal offers it too; no plainer description where no writer wrote the prompt, no offer for another failure", function()
        withApikeys({ gemini = "gm-real-key", openai = "sk-real-key" }, function()
            withTransport({ respond = function(n)
                if n == 1 then return 200, '{"candidates":[{"finishReason":"IMAGE_SAFETY","content":{"parts":[]}}]}' end
                return 200, '{"candidates":[{"content":{"parts":[{"inlineData":{"mimeType":"image/jpeg","data":"PICTURE"}}]}}]}'
            end }, function(cap)
                ImageGenerator._askAndRun("gemini", "He leaned over the rail.", config(), mockSettings({}), nil, {})
                cap.step()
                TestRunner:assert(cap.shown[#cap.shown].title:find("Google's safety filter refused the picture (IMAGE_SAFETY).",
                    1, true), "Google's own sentence")
                TestRunner:assertEquals(table.concat(cap.texts(), " | "),
                    "Try a plainer description | Try with OpenAI | Close", "and the other provider with a key (B880)")
                cap.tap("Try a plainer description")
                cap.step()
                TestRunner:assertEquals(cap.saved and cap.saved.bytes, "PICTURE")
            end)
            -- the writer off: the passage went as it is, there is no writer to
            -- ask; the other provider with a key is still offered (B880)
            withTransport({ respond = function() return 400, MODERATION end }, function(cap)
                ImageGenerator._askAndRun("openai", "He leaned over the rail.", config({ image_gen_writer = false }),
                    mockSettings({}), nil, {})
                cap.step()
                TestRunner:assertEquals(table.concat(cap.texts(), " | "), "Try with Gemini | Close",
                    "writer off: no plainer description")
                TestRunner:assert(cap.shown[#cap.shown].title:find("Another provider may draw the same prompt.", 1, true),
                    cap.shown[#cap.shown].title)
                TestRunner:assertEquals(#cap.writers, 0)
            end)
            -- the writer failed: the framed passage was drawn
            withTransport({ writer = function() return false end, respond = function() return 400, MODERATION end },
                function(cap)
                    ImageGenerator._askAndRun("openai", "He leaned over the rail.", config(), mockSettings({}), nil, {})
                    cap.step()
                    TestRunner:assertEquals(table.concat(cap.texts(), " | "), "Try with Gemini | Close",
                        "a failed writer: no plainer description")
                end)
            -- another failure is no refusal
            withTransport({ respond = function() return 500, '{"error":{"message":"upstream down"}}' end }, function(cap)
                ImageGenerator._askAndRun("openai", "He leaned over the rail.", config(), mockSettings({}), nil, {})
                cap.step()
                local last = cap.shown[#cap.shown]
                TestRunner:assertEquals(last.buttons, nil, "a server's fault: a notice")
                TestRunner:assertEquals(last.text, "Image generation failed:\n\nHTTP 500: upstream down")
            end)
        end)
    end)
    TestRunner:test("a refused PROMPT with no other provider is a plain notice: a plainer person does not change what a passage says", function()
        withApikeys({ openai = "sk-real-key" }, function()
            withTransport({ respond = function() return 400, MODERATION_INPUT end }, function(cap)
                ImageGenerator._askAndRun("openai", "He leaned over the rail.", config(), mockSettings({}), nil, {})
                cap.step()
                local last = cap.shown[#cap.shown]
                TestRunner:assertEquals(last.buttons, nil, "no offer")
                TestRunner:assert(last.text:find("OpenAI's moderation refused the prompt", 1, true), last.text)
                TestRunner:assertEquals(#cap.writers, 1, "the writer is not asked again")
            end)
        end)
    end)
    TestRunner:test("the second try asks for the network first, and starts nothing without it", function()
        withApikeys({ openai = "sk-real-key" }, function()
            -- the notice stood a while and Wi-Fi went off: the reader declines to turn it on
            withTransport({ offline = true, respond = function() return 400, MODERATION end }, function(cap)
                ImageGenerator._askAndRun("openai", "He leaned over the rail.", config(), mockSettings({}), nil, {})
                cap.step()
                cap.tap("Try a plainer description")
                TestRunner:assertEquals(cap.network_checks, 1, "the network is asked for")
                TestRunner:assertEquals(#cap.writers, 1, "the writer is not asked without it")
                TestRunner:assertEquals(#cap.requests, 1)
                TestRunner:assertEquals(cap.windows, 1, "and no progress window is left waiting")
            end)
            withTransport({ respond = function(n) if n == 1 then return 400, MODERATION end return 200, PICTURE end },
                function(cap)
                    ImageGenerator._askAndRun("openai", "He leaned over the rail.", config(), mockSettings({}), nil, {})
                    cap.step()
                    local notice = cap.shown[#cap.shown]
                    cap.tap("Try a plainer description")
                    TestRunner:assertEquals(cap.network_checks, 1)
                    TestRunner:assertEquals(#cap.writers, 2)
                    -- a second tap on the same button (a slow screen) starts nothing more
                    notice.buttons[1][1].callback()
                    TestRunner:assertEquals(#cap.writers, 2, "one second try")
                    TestRunner:assertEquals(cap.windows, 2)
                end)
        end)
    end)
    TestRunner:test("a recorded prompt drawn again is never rewritten", function()
        withApikeys({ openai = "sk-real-key" }, function()
            withImageIndex(function()
                withTransport({ respond = function() return 400, MODERATION end }, function(cap)
                    ImageGenerator._regenerateImpl({ name = "a.jpg", prompt = "A swordsman at a rail.",
                        entry = { prompt = "A swordsman at a rail.", provenance = "Prompt written by m from: the passage.",
                            written = true, kinds = {} } }, config({ image_gen_provider = "openai" }), mockSettings({}))
                    TestRunner:assertEquals(#cap.requests, 1, "drawn as recorded")
                    cap.step()
                    TestRunner:assertEquals(cap.shown[#cap.shown].buttons, nil)
                    TestRunner:assertEquals(#cap.writers, 0)
                end)
            end)
        end)
    end)

    print("  [A refused picture: the same prompt to another provider (B880)]")
    local GEMINI_PICTURE = '{"candidates":[{"content":{"parts":[{"inlineData":{"mimeType":"image/jpeg","data":"PICTURE"}}]}}]}'
    local GEMINI_REFUSAL = '{"candidates":[{"finishReason":"IMAGE_SAFETY","content":{"parts":[]}}]}'
    TestRunner:test("otherImageProviders: the image providers with a key, in the settings' order, minus those tried", function()
        withApikeys({ openai = "sk-real-key", gemini = "gm-real-key", replicate = "rp-real-key", anthropic = "an-real-key" },
            function()
                local s = mockSettings({})
                TestRunner:assertEquals(table.concat(ImageGenerator.otherImageProviders({}, s), ","), "openai,gemini,replicate",
                    "a chat provider's key is none of them")
                TestRunner:assertEquals(table.concat(ImageGenerator.otherImageProviders({ openai = true }, s), ","),
                    "gemini,replicate")
                TestRunner:assertEquals(#ImageGenerator.otherImageProviders({ openai = true, gemini = true, replicate = true }, s), 0)
            end)
    end)
    TestRunner:test("a refused picture offers each other image provider with a key: the same prompt, drawn there", function()
        withApikeys({ openai = "sk-real-key", xai = "xa-real-key", gemini = "gm-real-key" }, function()
            withTransport({
                writer = function() return "A white-haired swordsman leans on a rail." end,
                respond = function(n) if n == 1 then return 400, MODERATION end return 200, GEMINI_PICTURE end,
            }, function(cap)
                local features = {}
                ImageGenerator._askAndRun("openai", "He leaned over the rail.", config(features), mockSettings(features), nil, {})
                cap.step()
                local notice = cap.shown[#cap.shown]
                TestRunner:assert(notice.title:find("OpenAI's moderation refused the picture it made.", 1, true), notice.title)
                TestRunner:assert(notice.title:find("Its prompt can be written again more plainly, or sent as it is to another provider.",
                    1, true), notice.title)
                TestRunner:assertEquals(table.concat(cap.texts(), " | "),
                    "Try a plainer description | Try with xAI (Grok) | Try with Gemini | Close")
                TestRunner:assertEquals(#notice.buttons, 3, "the other providers two to a row")
                TestRunner:assertEquals(#notice.buttons[2], 2)
                local gemini_row = notice.buttons[2][2]
                TestRunner:assertEquals(#cap.requests, 1, "nothing more is sent before a tap")

                cap.tap("Try with Gemini")
                TestRunner:assertEquals(cap.network_checks, 1, "the network first")
                TestRunner:assertEquals(#cap.writers, 1, "the prompt is not written again")
                TestRunner:assertEquals(#cap.requests, 2)
                TestRunner:assert(cap.requests[2].url:find("generativelanguage.googleapis.com", 1, true), cap.requests[2].url)
                TestRunner:assertEquals(cap.body(2).contents[1].parts[1].text, cap.body(1).prompt, "the same prompt")
                TestRunner:assertEquals(cap.windows, 2, "a new progress window")
                -- a second tap on the same button (a slow screen) sends nothing more
                gemini_row.callback()
                TestRunner:assertEquals(#cap.requests, 2, "one try with Gemini")
                cap.step()
                TestRunner:assertEquals(cap.saved and cap.saved.bytes, "PICTURE")
                TestRunner:assertEquals(cap.saved.meta.provider, "gemini")
                TestRunner:assertEquals(cap.saved.meta.written, true, "still the writer's prompt")
                TestRunner:assert(cap.saved.provenance:find("Prompt written by", 1, true), cap.saved.provenance)
                TestRunner:assert(cap.saved.provenance:find("\nSent to Gemini after OpenAI refused the picture.", 1, true),
                    cap.saved.provenance)
                TestRunner:assertEquals(features.image_gen_provider, nil, "nothing is saved as Provider")
            end)
        end)
    end)
    TestRunner:test("another refusal offers the providers not yet asked; with nobody left, a notice", function()
        withApikeys({ openai = "sk-real-key", xai = "xa-real-key", gemini = "gm-real-key" }, function()
            withTransport({ respond = function(n)
                if n == 1 then return 400, MODERATION end
                if n == 2 then return 200, GEMINI_REFUSAL end
                return 200, PICTURE
            end }, function(cap)
                ImageGenerator._askAndRun("openai", "He leaned over the rail.", config({ image_gen_writer = false }),
                    mockSettings({}), nil, {})
                cap.step()
                TestRunner:assertEquals(table.concat(cap.texts(), " | "), "Try with xAI (Grok) | Try with Gemini | Close")
                cap.tap("Try with Gemini")
                cap.step()
                TestRunner:assert(cap.shown[#cap.shown].title:find("Google's safety filter refused the picture (IMAGE_SAFETY).",
                    1, true), cap.shown[#cap.shown].title)
                TestRunner:assertEquals(table.concat(cap.texts(), " | "), "Try with xAI (Grok) | Close",
                    "OpenAI and Gemini were asked")
                cap.tap("Try with xAI (Grok)")
                TestRunner:assert(cap.requests[3].url:find("api.x.ai", 1, true), cap.requests[3].url)
                TestRunner:assertEquals(cap.body(3).prompt, cap.body(1).prompt, "the same prompt")
                cap.step()
                TestRunner:assertEquals(cap.saved and cap.saved.meta.provider, "xai")
                TestRunner:assertEquals(cap.saved.provenance,
                    "Sent to Gemini after OpenAI refused the picture.\nSent to xAI (Grok) after Gemini refused the picture.")
            end)
            -- xAI refuses too: everybody with a key was asked
            withTransport({ respond = function(n) if n == 2 then return 200, GEMINI_REFUSAL end return 400, MODERATION end },
                function(cap)
                    ImageGenerator._askAndRun("openai", "He leaned over the rail.", config({ image_gen_writer = false }),
                        mockSettings({}), nil, {})
                    cap.step()
                    cap.tap("Try with Gemini")
                    cap.step()
                    cap.tap("Try with xAI (Grok)")
                    cap.step()
                    local last = cap.shown[#cap.shown]
                    TestRunner:assertEquals(last.buttons, nil, "everybody was asked: a notice")
                    TestRunner:assert(last.text:find("refused the picture", 1, true), last.text)
                    TestRunner:assertEquals(#cap.requests, 3)
                end)
        end)
    end)
    TestRunner:test("what the prompt carries is asked for the new provider; the run's Allow once does not reach it", function()
        withApikeys({ openai = "sk-real-key", gemini = "gm-real-key" }, function()
            withTransport({ respond = function(n) if n == 1 then return 400, MODERATION end return 200, GEMINI_PICTURE end },
                function(cap)
                    ImageGenerator._askAndRun("openai", "Mara ran.", config({ nearby_text_sharing = "ask" }),
                        mockSettings({}), nil, { window = { prev = "The storm broke.", next = " Waves rose." } })
                    cap.tap("Allow once")
                    cap.step()
                    cap.tap("Try with Gemini")
                    TestRunner:assertEquals(#cap.requests, 1, "nothing goes to Gemini before its own question")
                    local q = cap.shown[#cap.shown]
                    TestRunner:assert(q.title:find("Generate Image will send to Gemini:", 1, true), q.title)
                    TestRunner:assert(q.title:find("text from the book's pages, in this picture's prompt", 1, true), q.title)
                    for _idx, row in ipairs(q.buttons) do
                        for _j, b in ipairs(row) do
                            TestRunner:assert(b.text ~= "Continue without", "the prompt cannot go without what is in it")
                        end
                    end
                    cap.tap("Allow once")
                    TestRunner:assertEquals(#cap.requests, 2, "then the picture")
                    cap.step()
                    TestRunner:assertEquals(cap.saved and cap.saved.meta.provider, "gemini")
                end)
            withTransport({ respond = function() return 400, MODERATION end }, function(cap)
                ImageGenerator._askAndRun("openai", "Mara ran.", config({ nearby_text_sharing = "ask" }),
                    mockSettings({}), nil, { window = { prev = "The storm broke.", next = " Waves rose." } })
                cap.tap("Allow once")
                cap.step()
                cap.tap("Try with Gemini")
                cap.tap("Cancel")
                TestRunner:assertEquals(#cap.requests, 1, "Cancel: nothing is sent")
            end)
        end)
    end)
    TestRunner:test("the try asks for the network first, and starts nothing without it", function()
        withApikeys({ openai = "sk-real-key", gemini = "gm-real-key" }, function()
            withTransport({ offline = true, respond = function() return 400, MODERATION end }, function(cap)
                ImageGenerator._askAndRun("openai", "He leaned over the rail.", config({ image_gen_writer = false }),
                    mockSettings({}), nil, {})
                cap.step()
                cap.tap("Try with Gemini")
                TestRunner:assertEquals(cap.network_checks, 1)
                TestRunner:assertEquals(#cap.requests, 1)
                TestRunner:assertEquals(cap.windows, 1, "no progress window is left waiting")
            end)
        end)
    end)
    TestRunner:test("a recorded prompt refused again can go to another provider too, never rewritten", function()
        withApikeys({ openai = "sk-real-key", gemini = "gm-real-key" }, function()
            withImageIndex(function()
                withTransport({ respond = function(n) if n == 1 then return 400, MODERATION end return 200, GEMINI_PICTURE end },
                    function(cap)
                        ImageGenerator._regenerateImpl({ name = "a.jpg", prompt = "A swordsman at a rail.",
                            entry = { prompt = "A swordsman at a rail.", provenance = "Prompt written by m from: the passage.",
                                written = true, kinds = {} } }, config({ image_gen_provider = "openai" }), mockSettings({}))
                        cap.step()
                        TestRunner:assertEquals(table.concat(cap.texts(), " | "), "Try with Gemini | Close")
                        cap.tap("Try with Gemini")
                        TestRunner:assertEquals(#cap.writers, 0)
                        TestRunner:assertEquals(cap.body(2).contents[1].parts[1].text, "A swordsman at a rail.")
                        cap.step()
                        TestRunner:assertEquals(cap.saved and cap.saved.meta.provider, "gemini")
                        TestRunner:assert(cap.saved.provenance:find("Sent to Gemini after OpenAI refused the picture.", 1, true),
                            cap.saved.provenance)
                    end)
            end)
        end)
    end)

    print("  [A refused prompt: the same prompt to another provider (B880)]")
    TestRunner:test("a refused PROMPT offers the other image providers, and never a plainer description", function()
        withApikeys({ openai = "sk-real-key", gemini = "gm-real-key" }, function()
            withTransport({
                writer = function() return "A white-haired swordsman leans on a rail." end,
                respond = function(n) if n == 1 then return 400, MODERATION_INPUT end return 200, GEMINI_PICTURE end,
            }, function(cap)
                local features = {}
                ImageGenerator._askAndRun("openai", "He leaned over the rail.", config(features), mockSettings(features), nil, {})
                cap.step()
                local notice = cap.shown[#cap.shown]
                TestRunner:assert(notice.title:find("OpenAI's moderation refused the prompt, so nothing was drawn.", 1, true),
                    notice.title)
                TestRunner:assert(notice.title:find("\n\nAnother provider may draw the same prompt.", 1, true), notice.title)
                TestRunner:assert(not notice.title:find("well-known character", 1, true),
                    "a likeness is a refused picture's cause, not a refused prompt's: " .. notice.title)
                TestRunner:assertEquals(table.concat(cap.texts(), " | "), "Try with Gemini | Close",
                    "the writer wrote the prompt, and still no plainer description")
                TestRunner:assertEquals(#cap.requests, 1, "nothing more is sent before a tap")

                cap.tap("Try with Gemini")
                TestRunner:assertEquals(cap.network_checks, 1, "the network first")
                TestRunner:assertEquals(#cap.writers, 1, "the prompt is not written again")
                TestRunner:assert(cap.requests[2].url:find("generativelanguage.googleapis.com", 1, true), cap.requests[2].url)
                TestRunner:assertEquals(cap.body(2).contents[1].parts[1].text, cap.body(1).prompt, "the same prompt")
                cap.step()
                TestRunner:assertEquals(cap.saved and cap.saved.meta.provider, "gemini")
                TestRunner:assert(cap.saved.provenance:find("\nSent to Gemini after OpenAI refused the prompt.", 1, true),
                    cap.saved.provenance)
                TestRunner:assertEquals(features.image_gen_provider, nil, "nothing is saved as Provider")
            end)
        end)
    end)
    TestRunner:test("a prompt Gemini blocks outright offers the others too; a gateway's 200 with the refused prompt as well", function()
        withApikeys({ openai = "sk-real-key", gemini = "gm-real-key" }, function()
            withTransport({ respond = function(n)
                if n == 1 then return 200, '{"promptFeedback":{"blockReason":"PROHIBITED_CONTENT"}}' end
                return 200, PICTURE
            end }, function(cap)
                ImageGenerator._askAndRun("gemini", "He leaned over the rail.", config({ image_gen_writer = false }),
                    mockSettings({}), nil, {})
                cap.step()
                local notice = cap.shown[#cap.shown]
                TestRunner:assert(notice.title:find("Gemini refused the prompt (PROHIBITED_CONTENT).", 1, true), notice.title)
                TestRunner:assert(notice.title:find("Another provider may draw the same prompt.", 1, true), notice.title)
                TestRunner:assertEquals(table.concat(cap.texts(), " | "), "Try with OpenAI | Close")
                cap.tap("Try with OpenAI")
                TestRunner:assertEquals(cap.body(2).prompt, cap.body(1).contents[1].parts[1].text, "the same prompt")
                cap.step()
                TestRunner:assertEquals(cap.saved and cap.saved.meta.provider, "openai")
                TestRunner:assertEquals(cap.saved.provenance, "Sent to OpenAI after Gemini refused the prompt.")
            end)
            withTransport({ respond = function() return 200, MODERATION_INPUT end }, function(cap)
                ImageGenerator._askAndRun("openai", "He leaned over the rail.", config({ image_gen_writer = false }),
                    mockSettings({}), nil, {})
                cap.step()
                TestRunner:assertEquals(table.concat(cap.texts(), " | "), "Try with Gemini | Close")
                TestRunner:assert(cap.shown[#cap.shown].title:find("Another provider may draw the same prompt.", 1, true),
                    cap.shown[#cap.shown].title)
            end)
        end)
    end)
    TestRunner:test("a refused picture, then a refused prompt: each notice says its own, each line of the record too", function()
        withApikeys({ openai = "sk-real-key", xai = "xa-real-key", gemini = "gm-real-key" }, function()
            withTransport({
                writer = function() return "A white-haired swordsman leans on a rail." end,
                respond = function(n)
                    if n == 1 then return 400, MODERATION end
                    if n == 2 then return 200, '{"promptFeedback":{"blockReason":"SAFETY"}}' end
                    return 200, PICTURE
                end,
            }, function(cap)
                ImageGenerator._askAndRun("openai", "He leaned over the rail.", config(), mockSettings({}), nil, {})
                cap.step()
                TestRunner:assertEquals(table.concat(cap.texts(), " | "),
                    "Try a plainer description | Try with xAI (Grok) | Try with Gemini | Close", "the picture: both offers")
                cap.tap("Try with Gemini")
                cap.step()
                local notice = cap.shown[#cap.shown]
                TestRunner:assert(notice.title:find("Gemini refused the prompt (SAFETY).", 1, true), notice.title)
                TestRunner:assertEquals(table.concat(cap.texts(), " | "), "Try with xAI (Grok) | Close",
                    "the prompt: who is left, and no plainer description though none was tried")
                cap.tap("Try with xAI (Grok)")
                cap.step()
                TestRunner:assertEquals(cap.saved and cap.saved.meta.provider, "xai")
                TestRunner:assert(cap.saved.provenance:find(
                    "\nSent to Gemini after OpenAI refused the picture.\nSent to xAI (Grok) after Gemini refused the prompt.", 1, true),
                    cap.saved.provenance)
            end)
        end)
    end)
    TestRunner:test("the fetch child marks what was refused: the picture, the prompt, or neither", function()
        withApikeys({ openai = "sk-real-key", gemini = "gm-real-key" }, function()
            local function noticeAfter(status, body)
                local got
                withTransport({ respond = function() return status, body end }, function(cap)
                    ImageGenerator._askAndRun("openai", "He leaned over the rail.", config({ image_gen_writer = false }),
                        mockSettings({}), nil, {})
                    cap.step()
                    got = cap.shown[#cap.shown]
                end)
                return got
            end
            local picture = noticeAfter(400, MODERATION)
            TestRunner:assert(picture.title and picture.title:find("looks like a well-known character", 1, true),
                tostring(picture.title or picture.text))
            local prompt = noticeAfter(400, MODERATION_INPUT)
            TestRunner:assert(prompt.title and prompt.title:find("Image generation failed:\n\nOpenAI's moderation refused the prompt", 1, true)
                and not prompt.title:find("REFUSED", 1, true), tostring(prompt.title or prompt.text))
            local key = noticeAfter(401, MODERATION_INPUT)
            TestRunner:assertEquals(key.buttons, nil, "a key's refusal is never the prompt's")
            TestRunner:assert(key.text:find("^Image generation failed:\n\n"), key.text)
        end)
    end)

    print("  [A custom provider draws (B845, PR #130)]")
    local function customFeatures(entry, more)
        local f = { custom_providers = { entry } }
        for k, v in pairs(more or {}) do f[k] = v end
        return f
    end
    -- A plugin as the settings rows see it: the settings object the manager writes through
    local function pluginWith(features)
        local settings = { data = { features = features } }
        function settings.readSetting(self_s, key) return self_s.data[key] end
        function settings.saveSetting(self_s, key, value) self_s.data[key] = value end
        function settings.flush() end
        return { settings = settings, updateConfigFromSettings = function() end }
    end
    local LOCAL = { id = "custom_local", name = "My LocalAI", base_url = "http://192.168.1.10:8080/v1/chat/completions",
        api_key_required = false }
    local GATEWAY = { id = "custom_gw", name = "Gateway", base_url = "https://gw.example.com/v1/chat/completions",
        api_key_required = true }
    TestRunner:test("customEndpoint: the images route beside the chat route, or none", function()
        local function route(url)
            local e = ImageGenerator.customEndpoint("c", { custom_providers = { { id = "c", base_url = url } } })
            return e and e.url or nil
        end
        TestRunner:assertEquals(route("http://localhost:1234/v1/chat/completions"), "http://localhost:1234/v1/images/generations")
        TestRunner:assertEquals(route("  https://gw.example.com/v1/chat/completions/  "), "https://gw.example.com/v1/images/generations",
            "spaces and a trailing slash")
        TestRunner:assertEquals(route("https://gw.example.com/v1"), "https://gw.example.com/v1/images/generations")
        TestRunner:assertEquals(route("https://gw.example.com/api/paas/v4/chat/completions"),
            "https://gw.example.com/api/paas/v4/images/generations")
        TestRunner:assertEquals(route("http://[::1]:8080/v1/chat/completions"), "http://[::1]:8080/v1/images/generations")
        TestRunner:assertEquals(route("https://gw.example.com/openai/deployments/x/chat/completions?api-version=1"), nil,
            "a query string")
        -- (beside the chat address, which is made of what the reader typed: ConfigHelper.serverChatUrl)
        TestRunner:assertEquals(route("192.168.1.20:1234"), "http://192.168.1.20:1234/v1/images/generations", "a server and no path")
        TestRunner:assertEquals(route("api.example.com"), "https://api.example.com/v1/images/generations")
        TestRunner:assertEquals(route("https://gw.example.com/openai/v2"), "https://gw.example.com/openai/v2/images/generations")
        TestRunner:assertEquals(route("http://localhost:11434/api/chat"), nil, "no OpenAI-style chat address")
        TestRunner:assertEquals(route("https://gw.example.com/some-model/invocations"), nil)
        TestRunner:assertEquals(route("https://user:pw@gw.example.com/v1/chat/completions"), nil, "a user part")
        TestRunner:assertEquals(route("https://gw.example.com%2f.evil.example/v1/chat/completions"), nil, "an escape in the host")
        TestRunner:assertEquals(route("ftp://gw.example.com/v1/chat/completions"), nil)
        TestRunner:assertEquals(ImageGenerator.customEndpoint("openai", { custom_providers = { LOCAL } }), nil, "not a custom id")
        TestRunner:assertEquals(ImageGenerator.customEndpoint("c", nil), nil)
        TestRunner:assertEquals(route("http://local_ai:8080/v1/chat/completions"), "http://local_ai:8080/v1/images/generations",
            "a container's service name")
        TestRunner:assertEquals(route("https://gw.example.com:8443@evil.example.net/v1/chat/completions"), nil,
            "a port that is a user part")
        -- an entry of a hand-edited settings file can never stand in for one of the image providers, nor for no provider
        local odd = { custom_providers = { { id = "xai", base_url = "https://gw.example.com/v1" }, { base_url = "https://gw.example.com/v1" } } }
        TestRunner:assertEquals(ImageGenerator.customEndpoint("xai", odd), nil)
        TestRunner:assertEquals(ImageGenerator.customEndpoint(nil, odd), nil)
        TestRunner:assertEquals(#ImageGenerator.providerOptions({ custom_providers = { "text", { id = 5 }, {} } }), 6,
            "entries that are no providers are skipped")
        local e = ImageGenerator.customEndpoint("c", { custom_providers = { { id = "c", base_url = "HTTPS://GW.Example.com:443/v1" } } })
        TestRunner:assertEquals(e.origin_key, "https://gw.example.com", "a scheme in capitals is the same one")
        e = ImageGenerator.customEndpoint("c", { custom_providers = { { id = "c", base_url = "https://GW.Example.com:443/v1" } } })
        TestRunner:assertEquals(e.origin_key, "https://gw.example.com", "origins compare without case or the scheme's own port")
    end)
    TestRunner:test("a custom provider draws only when it is picked as Provider", function()
        withApikeys({}, function()
            local settings = mockSettings({})
            -- Follow main provider with a custom chat provider: as before
            local follow = customFeatures(LOCAL)
            local provider, reason = ImageGenerator.effectiveProvider(follow, LOCAL.id, settings)
            TestRunner:assertEquals(provider, nil)
            TestRunner:assertEquals(reason, "no_endpoint")
            -- picked: a server that takes no key draws without one
            local picked = customFeatures(LOCAL, { image_gen_provider = LOCAL.id })
            TestRunner:assertEquals(ImageGenerator.effectiveProvider(picked, "anthropic", settings), LOCAL.id)
            -- one that needs a key, without it and with it
            local gw = customFeatures(GATEWAY, { image_gen_provider = GATEWAY.id })
            provider, reason = ImageGenerator.effectiveProvider(gw, "anthropic", settings)
            TestRunner:assertEquals(reason, "no_key")
            TestRunner:assertEquals(listed(ImageGenerator.askChoices(gw, "anthropic", settings)),
                GATEWAY.id .. "? openai? xai? gemini? openrouter? replicate?", "its row leads to its key")
            TestRunner:assertEquals(ImageGenerator.effectiveProvider(gw, "anthropic",
                mockSettings({ api_keys = { [GATEWAY.id] = "gw-real-key" } })), GATEWAY.id)
            -- a pick that is gone, or whose address gives no images route
            provider, reason = ImageGenerator.effectiveProvider({ image_gen_provider = "custom_gone" }, "anthropic", settings)
            TestRunner:assertEquals(reason, "no_endpoint")
        end)
        withApikeys({ gemini = "gm-real-key" }, function()
            local settings = mockSettings({})
            local follow = customFeatures(LOCAL)
            TestRunner:assertEquals(ImageGenerator.effectiveProvider(follow, LOCAL.id, settings), nil,
                "an image key: still asked first, as for any chat provider that cannot draw")
        end)
    end)
    TestRunner:test("askChoices: a custom chat server first, the keyed image providers, then the other custom servers", function()
        local both = { custom_providers = { GATEWAY, LOCAL,
            { id = "custom_ollama", name = "Ollama", base_url = "http://localhost:11434/api/chat" } } }
        withApikeys({ gemini = "gm-real-key", openai = "sk-real-key" }, function()
            local settings = mockSettings({})
            TestRunner:assertEquals(listed(ImageGenerator.askChoices(both, LOCAL.id, settings)),
                "custom_local openai gemini", "the chat server itself first; a server without its key is no choice")
            TestRunner:assertEquals(listed(ImageGenerator.askChoices(both, "anthropic", settings)),
                "openai gemini custom_local", "another chat provider: the image providers, then the reader's server")
            TestRunner:assertEquals(listed(ImageGenerator.askChoices(both, "custom_ollama", settings)),
                "openai gemini custom_local", "a chat server with no images address is never first")
            local keyed = mockSettings({ api_keys = { [GATEWAY.id] = "gw-real-key" } })
            TestRunner:assertEquals(listed(ImageGenerator.askChoices(both, GATEWAY.id, keyed)),
                "custom_gw openai gemini custom_local", "with its key, a server that needs one")
            TestRunner:assertEquals(listed(ImageGenerator.askChoices({}, "anthropic", settings)), "openai gemini")
        end)
        withApikeys({}, function()
            TestRunner:assertEquals(listed(ImageGenerator.askChoices(both, LOCAL.id, mockSettings({}))),
                "custom_local openai? xai? gemini? openrouter? replicate?",
                "no image key: the reader's server, then the image providers, to add a key")
        end)
    end)
    TestRunner:test("the first tap with a custom chat server: it is offered, and not said to make no images", function()
        withApikeys({ openai = "sk-real-key", gemini = "gm-real-key" }, function()
            local stored = customFeatures(LOCAL)
            local settings = {
                readSetting = function(_self, key) return key == "features" and stored or nil end,
                saveSetting = function(_self, key, val) if key == "features" then stored = val end end,
                flush = function() end,
            }
            local UIManager = require("ui/uimanager")
            local real_show, real_generate = UIManager.show, ImageGenerator.generate
            local shown, reran = {}, nil
            UIManager.show = function(_self, w) shown[#shown + 1] = w end
            ImageGenerator.generate = function(word, config) reran = { word = word, config = config } end
            local ok, err = pcall(function()
                local config = { provider = LOCAL.id, features = customFeatures(LOCAL) }
                ImageGenerator._generateImpl("a castle", config, settings, nil, {})
                local dialog = shown[1]
                TestRunner:assertEquals(dialog and dialog.title,
                    "My LocalAI is not one of the image providers KOAssistant knows. Your answer is saved as the image "
                    .. "provider (Settings → Images → Provider).\n\nMake images with:")
                TestRunner:assertEquals(dialog.title:find("can't", 1, true), nil,
                    "nobody knows of a custom server that it makes no images")
                TestRunner:assertEquals(#dialog.buttons, 4, "the server, the two keyed providers, Cancel")
                TestRunner:assertEquals(dialog.buttons[1][1].text, "My LocalAI", "by the name the reader gave it")
                TestRunner:assertEquals(dialog.buttons[2][1].text, "OpenAI")
                TestRunner:assertEquals(dialog.buttons[3][1].text, "Gemini")
                dialog.buttons[4][1].callback()  -- Cancel
                TestRunner:assertEquals(stored.image_gen_provider, nil, "Cancel saves nothing")
                ImageGenerator._generateImpl("a castle", config, settings, nil, {})
                shown[2].buttons[1][1].callback()  -- the server itself
                TestRunner:assertEquals(stored.image_gen_provider, LOCAL.id, "saved as Provider: picked, so it draws")
                TestRunner:assertEquals(config.features.image_gen_provider, LOCAL.id, "in effect now")
                TestRunner:assertEquals(reran and reran.word, "a castle", "the run goes on")
                TestRunner:assertEquals(ImageGenerator.effectiveProvider(config.features, LOCAL.id, settings), LOCAL.id)
                -- a chat provider that is none of the reader's servers: the same text, the server offered last
                shown = {}
                ImageGenerator._generateImpl("a castle", { provider = "anthropic", features = customFeatures(LOCAL) },
                    settings, nil, {})
                TestRunner:assert(shown[1] and shown[1].title:find(
                    "anthropic is not one of the image providers KOAssistant knows.", 1, true), shown[1] and shown[1].title)
                TestRunner:assertEquals(shown[1].buttons[3][1].text, "My LocalAI")
            end)
            UIManager.show, ImageGenerator.generate = real_show, real_generate
            if not ok then error(err, 0) end
        end)
    end)
    TestRunner:test("providerOptions: the five, then the custom providers that have an images route", function()
        local features = { custom_providers = { LOCAL, { id = "custom_ollama", name = "Ollama", base_url = "http://localhost:11434/v1?model=x" },
            GATEWAY } }
        local values, texts = {}, {}
        for _i, o in ipairs(ImageGenerator.providerOptions(features)) do
            values[#values + 1], texts[#texts + 1] = o.value, o.text
        end
        TestRunner:assertEquals(table.concat(values, " "), "auto openai xai gemini openrouter replicate custom_local custom_gw")
        TestRunner:assertEquals(table.concat(texts, " | "),
            "Follow main provider | OpenAI | xAI (Grok) | Gemini | OpenRouter | Replicate | My LocalAI | Gateway")
        TestRunner:assertEquals(#ImageGenerator.providerOptions({}), 6)
        TestRunner:assertEquals(ImageGenerator.providerOptionText(features, "custom_gw"), "Gateway")
        TestRunner:assertEquals(ImageGenerator.providerOptionText(features, nil), "Follow main provider")
        TestRunner:assertEquals(ImageGenerator.providerOptionText(features, "custom_gone"), "custom_gone", "a pick that is gone")
        TestRunner:assertEquals(ImageGenerator.providerName("custom_gw", nil, features), "Gateway")
        TestRunner:assertEquals(ImageGenerator.providerName("custom_gw"), "custom_gw", "without the settings, the id")
    end)
    TestRunner:test("the Provider row lists them when its list opens, and writes the pick", function()
        local SettingsSchema = require("koassistant.ui.settings_schema")
        local SettingsManager = require("koassistant.ui.settings_manager")
        local features = customFeatures(GATEWAY)
        local plugin = pluginWith(features)
        -- main.lua's imageProviderItems is this one call (the settings walk taps the real row)
        plugin.imageProviderItems = function(self_p, after)
            return require("koassistant.images.image_options").providerItems(self_p, after)
        end
        local row = SettingsManager:createMenuItem(plugin, SettingsSchema:getItemById("image_gen_provider"), SettingsSchema)
        TestRunner:assertEquals(row.sub_item_table, nil, "built when it opens")
        local items = row.sub_item_table_func()
        TestRunner:assertEquals(#items, 8, "Follow main provider, the five, the custom one, Another provider…")
        TestRunner:assertEquals(items[7].text, "Gateway")
        TestRunner:assertEquals(items[8].text_func(), "Another provider…")
        TestRunner:assertEquals(items[1].checked_func(), true, "Follow main provider is the default")
        items[7].callback()
        TestRunner:assertEquals(features.image_gen_provider, "custom_gw")
        TestRunner:assertEquals(items[7].checked_func(), true)
        TestRunner:assertEquals(items[1].checked_func(), false)
        TestRunner:assertEquals(row.text_func(), "Provider: Gateway")
        -- the one Model row beside it is the picked provider's, whoever that is (B1077)
        plugin.customImageModelItems = function(self_p)
            return require("koassistant.images.image_options").customModelItems(self_p, self_p.settings.data.features.image_gen_provider)
        end
        local model_row = SettingsManager:createMenuItem(plugin, SettingsSchema:getItemById("image_gen_model"), SettingsSchema)
        TestRunner:assertEquals(model_row.text_func(), "Model: Server default")
        TestRunner:assertEquals(model_row.enabled_func(), true)
        items = model_row.sub_item_table_func()
        TestRunner:assertEquals(items[2].text_func(), "Enter a model ID…", "a server's own list")
        features.image_gen_provider = "openai"
        TestRunner:assertEquals(model_row.text_func(), "Model: Default (" .. ModelLists.getDefaultImageModel("openai") .. ")")
        items = model_row.sub_item_table_func()
        TestRunner:assertEquals(#items, #ModelLists.getImageModels("openai") + 1, "OpenAI's list")
        -- another provider of the reader's, with no custom provider at all (B851)
        plugin.settings.data.features = { image_gen_provider = "ollama", image_gen_model_ollama = "x/z-image-turbo" }
        TestRunner:assertEquals(model_row.text_func(), "Model: x/z-image-turbo")
        TestRunner:assertEquals(model_row.enabled_func(), true)
        plugin.settings.data.features = { provider = "anthropic" }
        TestRunner:assertEquals(model_row.enabled_func(), false, "grayed while nobody draws")
    end)
    TestRunner:test("the custom model picker: Server default, or a typed ID", function()
        local ImageOptionsB = require("koassistant.images.image_options")
        TestRunner:assertEquals(ImageOptionsB.customModelLabel(nil), "Server default")
        TestRunner:assertEquals(ImageOptionsB.customModelLabel(false), "Server default")
        TestRunner:assertEquals(ImageOptionsB.customModelLabel("  "), "Server default")
        TestRunner:assertEquals(ImageOptionsB.customModelLabel("flux.1-dev"), "flux.1-dev")
        local features = customFeatures(GATEWAY, { image_gen_provider = "custom_gw", image_gen_model_custom_gw = "flux.1-dev" })
        local plugin = pluginWith(features)
        local items = ImageOptionsB.customModelItems(plugin, "custom_gw")
        TestRunner:assertEquals(#items, 2)
        TestRunner:assertEquals(items[1].checked_func(), false)
        TestRunner:assertEquals(items[2].checked_func(), true)
        TestRunner:assertEquals(items[2].text_func(), "Model ID (flux.1-dev)")
        items[1].callback()
        TestRunner:assertEquals(features.image_gen_model_custom_gw, false,
            "Server default is a stored value: a deleted key would stay in the configuration's copy")
        TestRunner:assertEquals(items[1].checked_func(), true)
        TestRunner:assertEquals(items[2].text_func(), "Enter a model ID…")
        TestRunner:assertEquals(require("koassistant.request.model_lists").resolveImageModel("custom_gw", false), nil,
            "no model goes out")
    end)
    TestRunner:test("the request a custom server gets: the images API's fields, a model only when one is named", function()
        local features = customFeatures(GATEWAY)
        local request = ImageGenerator.buildRequest("custom_gw", nil, "A lighthouse", features, { w = 1072, h = 1448 })
        TestRunner:assertEquals(request.url, "https://gw.example.com/v1/images/generations")
        TestRunner:assertEquals(request.key_header, "Authorization")
        TestRunner:assertEquals(request.body.model, nil, "Server default: no model")
        TestRunner:assertEquals(request.body.prompt, "A lighthouse")
        TestRunner:assertEquals(request.body.n, 1)
        TestRunner:assertEquals(request.body.size, "1024x1536", "Fit my screen: the nearest common size")
        TestRunner:assertEquals(request.body.quality, "low", "Detail goes as the quality (Draft)")
        TestRunner:assertEquals(request.body.output_format, "jpeg")
        TestRunner:assertEquals(request.body.response_format, nil)
        features.image_gen_detail, features.image_gen_shape = "best", "auto"
        request = ImageGenerator.buildRequest("custom_gw", "flux.1-dev", "A lighthouse", features, { w = 1072, h = 1448 })
        TestRunner:assertEquals(request.body.model, "flux.1-dev")
        TestRunner:assertEquals(request.body.quality, "high")
        TestRunner:assertEquals(request.body.size, nil, "Let the model choose: no size")
        TestRunner:assertEquals(ImageGenerator.pictureFacts("custom_gw", nil, features).detail, true, "the Detail row applies")
        TestRunner:assertEquals(ImageGenerator.buildRequest("custom_gone", nil, "x", features), nil)
    end)
    TestRunner:test("refusedField and dropRefused: the field a server will not take is left out, then all of them", function()
        local function sent() return { prompt = "p", n = 1, size = "1024x1536", quality = "low", output_format = "jpeg" } end
        TestRunner:assertEquals(ImageGenerator.refusedField(400, '{"code":"400","error":"Argument not supported: size"}', sent()),
            "size", "xAI's sentence")
        TestRunner:assertEquals(ImageGenerator.refusedField(400,
            '{"error":{"code":400,"message":"Invalid JSON payload received. Unknown name \\"output_format\\": Cannot find field.","status":"INVALID_ARGUMENT"}}',
            sent()), "output_format", "Google's")
        TestRunner:assertEquals(ImageGenerator.refusedField(400,
            '{"error":{"message":"Invalid value: \'low\'. Supported values are: \'standard\' and \'hd\'.","param":"quality","code":"invalid_value"}}',
            sent()), "quality", "a named param")
        TestRunner:assertEquals(ImageGenerator.refusedField(422,
            '{"detail":[{"type":"extra_forbidden","loc":["body","output_format"],"msg":"Extra inputs are not permitted"}]}', sent()),
            "output_format", "a FastAPI server's")
        TestRunner:assertEquals(ImageGenerator.refusedField(400, '{"error":{"message":"model is required"}}', sent()), nil)
        TestRunner:assertEquals(ImageGenerator.refusedField(500, '{"error":"size"}', sent()), nil, "only a refused request")
        TestRunner:assertEquals(ImageGenerator.refusedField(400, "Argument not supported: size", sent()), "size",
            "a server that answers in plain words")
        TestRunner:assertEquals(ImageGenerator.refusedField(400,
            '[{"error":{"code":400,"message":"Invalid JSON payload received. Unknown name \\"quality\\": Cannot find field."}}]',
            sent()), "quality", "Google's one-element list")
        -- the error's own param decides, whatever its sentence lists
        TestRunner:assertEquals(ImageGenerator.refusedField(400,
            '{"error":{"param":"quality","message":"Unsupported value. Supported parameters: model, prompt, n, size, output_format."}}',
            sent()), "quality", "the named param, not the first field in the sentence")
        TestRunner:assertEquals(ImageGenerator.refusedField(400,
            '{"error":{"param":"model","message":"The model does not support size 1024x1536 at this quality."}}', sent()), nil,
            "another field's refusal: nothing to drop")
        TestRunner:assertEquals(ImageGenerator.refusedField(400,
            '{"error":{"message":"Unsupported parameter: quality. Supported parameters: model, prompt, n, size, output_format."}}',
            sent()), "quality", "without a param, the field the sentence names first")
        -- a field's name inside another word, or in the request echoed back, is no refusal of it
        TestRunner:assertEquals(ImageGenerator.refusedField(400,
            '{"error":{"message":"The prompt was resized: max_size applies."}}', sent()), nil, "whole words only")
        TestRunner:assertEquals(ImageGenerator.refusedField(422,
            '{"detail":[{"type":"missing","loc":["body","model"],"msg":"Field required","input":{"prompt":"p","size":"1024x1536","output_format":"jpeg"}}]}',
            sent()), nil, "a missing model, with the request echoed back")
        -- the safety check's refusal is never a wrong request: the prompt is not sent again
        TestRunner:assertEquals(ImageGenerator.refusedField(400,
            '{"error":{"message":"Your prompt was rejected by our content filter: a life-size statue"}}', sent()), nil,
            "a refused prompt that happens to hold a field's name")
        TestRunner:assertEquals(ImageGenerator.refusedField(400,
            '{"error":{"code":"moderation_blocked","message":"The size of the figure was flagged.","moderation_details":{"moderation_stage":"input"}}}',
            sent()), nil, "nor a refused prompt")
        TestRunner:assertEquals(ImageGenerator.refusedField(400, '{"error":"Argument not supported: size"}', { prompt = "p" }), nil,
            "a field that was not sent cannot be dropped")
        -- a model that draws in steps or proportions of its own never says "size" (NanoGPT, 2026-12-24)
        for _idx, sentence in ipairs({
            "Seedream 5.5 resolution must be 1k, 1.5k or 2k.",
            "Krea 2 only supports aspect ratios 1:1, 4:3, 3:4, 16:9, 9:16. Unsupported resolution: 1024x1536",
            "MiniMax H3 Image Highspeed supports only 1K or 2K output.",
        }) do
            local answer = '{"error":"' .. sentence .. '","code":"INVALID_IMAGE_PARAMETER"}'
            TestRunner:assertEquals(ImageGenerator.refusedField(400, answer, sent()), "size", sentence)
            TestRunner:assertEquals(ImageGenerator.refusedField(400, answer, { prompt = "p", quality = "low" }), nil,
                "no size was sent: " .. sentence)
        end
        TestRunner:assertEquals(ImageGenerator.refusedField(400,
            '{"error":"Unsupported quality for this resolution"}', sent()), "quality", "the field that is named first")
        TestRunner:assertEquals(ImageGenerator.refusedField(400, '{"error":"The output could not be made"}', sent()), nil,
            "an output of no size")
        local body = sent()
        local again = ImageGenerator.dropRefused(body, 400, '{"error":"Argument not supported: size"}', 0)
        TestRunner:assertEquals(again, body)
        TestRunner:assertEquals(body.size, nil)
        TestRunner:assertEquals(body.quality, "low", "the first refusal loses the one field")
        again = ImageGenerator.dropRefused(body, 400, '{"error":"Argument not supported: quality"}', 1)
        TestRunner:assertEquals(body.quality, nil)
        TestRunner:assertEquals(body.output_format, nil, "the second one every optional field")
        TestRunner:assertEquals(body.prompt, "p")
        TestRunner:assertEquals(ImageGenerator.dropRefused(body, 400, '{"error":"Argument not supported: quality"}', 2), nil,
            "nothing left to drop: the answer stands")
    end)
    TestRunner:test("a custom server draws: no key header for a keyless one, a refused field sent again without it", function()
        withApikeys({}, function()
            local features = customFeatures(LOCAL, { image_gen_provider = LOCAL.id })
            withTransport({ respond = function(n)
                if n == 1 then return 400, '{"code":"400","error":"Argument not supported: size"}' end
                return 200, PICTURE
            end }, function(cap)
                ImageGenerator._generateImpl("The lamp began to turn.", { provider = "anthropic", features = features },
                    mockSettings(features), nil, {})
                TestRunner:assertEquals(#cap.requests, 2, "sent again inside the one request")
                TestRunner:assertEquals(cap.requests[1].url, "http://192.168.1.10:8080/v1/images/generations")
                TestRunner:assertEquals(cap.requests[1].headers.Authorization, nil, "no key, no header")
                TestRunner:assertEquals(cap.requests[1].redirect, false, "a custom server's request follows no redirect")
                TestRunner:assertEquals(cap.body(1).size, "1536x1024", "the test screen is wide")
                TestRunner:assertEquals(cap.body(2).size, nil, "without the field it refused")
                TestRunner:assertEquals(cap.body(2).quality, "low", "the others stay")
                TestRunner:assertEquals(cap.body(2).model, nil, "Server default")
                TestRunner:assertEquals(tonumber(cap.requests[2].headers["Content-Length"]), #cap.requests[2].body)
                TestRunner:assert(cap.status_text:find("Generating image with My LocalAI…", 1, true), cap.status_text)
                cap.step()
                TestRunner:assertEquals(cap.saved and cap.saved.bytes, "PICTURE")
                TestRunner:assertEquals(cap.saved.meta.provider, "custom_local")
                TestRunner:assertEquals(cap.saved.meta.provider_name, "My LocalAI", "its name goes into the picture's record")
                TestRunner:assertEquals(cap.saved.meta.model, nil)
            end)
        end)
    end)
    TestRunner:test("a gateway draws with its key and a typed model; a server that refuses twice gets the bare request", function()
        withApikeys({}, function()
            local features = customFeatures(GATEWAY, { image_gen_provider = GATEWAY.id, image_gen_model_custom_gw = "flux.1-dev",
                api_keys = { [GATEWAY.id] = "gw-real-key" } })
            withTransport({ respond = function(n)
                if n == 1 then return 400, '{"error":{"message":"Unknown name \\"output_format\\": Cannot find field."}}' end
                if n == 2 then return 400, '{"error":{"message":"Unknown name \\"quality\\": Cannot find field."}}' end
                return 200, PICTURE
            end }, function(cap)
                ImageGenerator._generateImpl("The lamp began to turn.", { provider = "anthropic", features = features },
                    mockSettings(features), nil, {})
                TestRunner:assertEquals(#cap.requests, 3)
                TestRunner:assertEquals(cap.requests[1].headers.Authorization, "Bearer gw-real-key")
                TestRunner:assertEquals(cap.body(1).model, "flux.1-dev")
                TestRunner:assertEquals(cap.body(2).output_format, nil)
                TestRunner:assertEquals(cap.body(2).size, "1536x1024")
                local last = cap.body(3)
                TestRunner:assertEquals(last.size, nil)
                TestRunner:assertEquals(last.quality, nil)
                TestRunner:assertEquals(last.model, "flux.1-dev")
                TestRunner:assert(cap.status_text:find("Generating image with Gateway / flux.1-dev…", 1, true), cap.status_text)
                cap.step()
                TestRunner:assertEquals(cap.saved.meta.model, "flux.1-dev")
            end)
            -- a refusal that names no field stands, with the model hint when none is set
            features.image_gen_model_custom_gw = false
            withTransport({ respond = function() return 400, '{"error":{"message":"model is required"}}' end }, function(cap)
                ImageGenerator._generateImpl("The lamp began to turn.", { provider = "anthropic", features = features },
                    mockSettings(features), nil, {})
                TestRunner:assertEquals(#cap.requests, 1, "not sent again")
                cap.step()
                local text = cap.shown[#cap.shown].text
                TestRunner:assert(text:find("HTTP 400: model is required", 1, true), text)
                TestRunner:assert(text:find("No image model is set for this provider.", 1, true), text)
            end)
            -- nothing at the images address
            withTransport({ respond = function() return 404, "404 page not found" end }, function(cap)
                ImageGenerator._generateImpl("The lamp began to turn.", { provider = "anthropic", features = features },
                    mockSettings(features), nil, {})
                cap.step()
                local text = cap.shown[#cap.shown].text
                TestRunner:assert(text:find("HTTP 404: 404 page not found", 1, true), text)
                TestRunner:assert(text:find("This server may not make images.", 1, true), text)
                TestRunner:assertEquals(cap.shown[#cap.shown].buttons, nil, "a notice: no other provider is tried")
            end)
        end)
    end)
    TestRunner:test("a custom server's safety refusal is never sent again, and offers the plainer description", function()
        withApikeys({}, function()
            local features = customFeatures(LOCAL, { image_gen_provider = LOCAL.id })
            withTransport({ respond = function()
                return 400, '{"error":{"code":"moderation_blocked","message":"The safety system rejected a life-size figure.","moderation_details":{"moderation_stage":"output"}}}'
            end }, function(cap)
                ImageGenerator._generateImpl("The lamp began to turn.", { provider = "anthropic", features = features },
                    mockSettings(features), nil, {})
                TestRunner:assertEquals(#cap.requests, 1, "the word size in a refusal's sentence is no refused field")
                cap.step()
                TestRunner:assertEquals(table.concat(cap.texts(), " | "), "Try a plainer description | Close")
            end)
        end)
    end)
    TestRunner:test("a built-in provider's failure carries no custom hint, and its request is sent once", function()
        withApikeys({ openai = "sk-real-key" }, function()
            withTransport({ respond = function() return 400, '{"error":{"message":"Unknown parameter: \'size\'.","param":"size"}}' end },
                function(cap)
                    ImageGenerator._askAndRun("openai", "The lamp began to turn.", config(), mockSettings({}), nil, {})
                    TestRunner:assertEquals(#cap.requests, 1)
                    TestRunner:assertEquals(cap.requests[1].redirect, nil)
                    cap.step()
                    TestRunner:assertEquals(cap.shown[#cap.shown].text,
                        "Image generation failed:\n\nHTTP 400: Unknown parameter: 'size'.")
                end)
        end)
    end)
    TestRunner:test("a custom server's link: its own with the key and no redirect, another host's without the key", function()
        withApikeys({}, function()
            local features = customFeatures(GATEWAY, { image_gen_provider = GATEWAY.id,
                api_keys = { [GATEWAY.id] = "gw-real-key" } })
            local function run(link, check)
                withTransport({ respond = function(n)
                    if n == 1 then return 200, '{"data":[{"url":"' .. link .. '"}]}' end
                    return 200, "BYTES"
                end }, function(cap)
                    ImageGenerator._generateImpl("The lamp began to turn.", { provider = "anthropic", features = features },
                        mockSettings(features), nil, {})
                    cap.step()
                    check(cap)
                end)
            end
            run("/generated-images/a.png", function(cap)
                TestRunner:assertEquals(cap.requests[2].url, "https://gw.example.com/generated-images/a.png", "a link without a host")
                TestRunner:assertEquals(cap.requests[2].headers.Authorization, "Bearer gw-real-key")
                TestRunner:assertEquals(cap.requests[2].redirect, false, "the key follows no redirect")
                cap.step()
                TestRunner:assertEquals(cap.saved and cap.saved.bytes, "BYTES")
            end)
            run("https://GW.example.com:443/files/a.png", function(cap)
                TestRunner:assertEquals(cap.requests[2].headers.Authorization, "Bearer gw-real-key", "the same server, written otherwise")
            end)
            run("https://cdn.example.net/a.png", function(cap)
                TestRunner:assertEquals(cap.requests[2].headers, nil, "another host never sees the key")
                TestRunner:assertEquals(cap.requests[2].redirect, nil)
            end)
            run("http://gw.example.com/a.png", function(cap)
                TestRunner:assertEquals(cap.requests[2].headers, nil, "nor the same host without TLS")
            end)
            run("//evil.example.net/a.png", function(cap)
                TestRunner:assertEquals(#cap.requests, 1, "a link with no scheme is not fetched")
                TestRunner:assert(cap.shown[#cap.shown].text:find("a link that cannot be fetched", 1, true))
            end)
            run("https://gw.example.com@evil.example.net/a.png", function(cap)
                TestRunner:assertEquals(#cap.requests, 1, "nor one with a user part")
            end)
            -- a link that some URL readers end at "?" or "#" and others at the slash: the host after
            -- the "@" must never be taken for the server
            run("https://gw.example.com?@evil.example.net/a.png", function(cap)
                TestRunner:assertEquals(#cap.requests, 1, "a query before a user part")
            end)
            run("https://gw.example.com#@evil.example.net/a.png", function(cap)
                TestRunner:assertEquals(#cap.requests, 1, "a fragment before a user part")
            end)
            run("https://gw.example.com/files/a.png?size=large#top", function(cap)
                TestRunner:assertEquals(cap.requests[2].headers.Authorization, "Bearer gw-real-key",
                    "a query and a fragment after the path are the server's own")
            end)
        end)
    end)
    TestRunner:test("the picture inside the link is read; the gallery names the custom provider that drew", function()
        local parsed = ImageGenerator.parseResponse("custom_gw", '{"data":[{"url":"data:image/png;base64,T0s="}]}')
        TestRunner:assertEquals(parsed.bytes, "T0s=") -- mime.unb64 is a stand-in above
        parsed = ImageGenerator.parseResponse("custom_gw", '{"data":[{"url":"DATA:IMAGE/PNG;BASE64,T0s="}]}')
        TestRunner:assertEquals(parsed.bytes, "T0s=")
        local none, message = ImageGenerator.parseResponse("custom_gw", '{"data":[{"url":"data:text/html;base64,T0s="}]}')
        TestRunner:assertEquals(none, nil)
        TestRunner:assertEquals(message, "Failed to decode image data.")
        local ImageBrowser = loadBrowser()
        TestRunner:assert(ImageBrowser.holdText({ prompt = "P", provider = "custom_gw", provider_name = "Gateway", model = "flux.1-dev" })
            :find("Drawn by Gateway / flux.1-dev.", 1, true))
        TestRunner:assert(ImageBrowser.holdText({ prompt = "P", provider = "custom_local", provider_name = "My LocalAI" })
            :find("Drawn by My LocalAI.", 1, true), "no model named: the server's own")
        withImageIndex(function()
            touchFile("a.jpg")
            ImageGenerator.recordImage("a.jpg", nil, "P", nil, { provider = "custom_gw", provider_name = "Gateway" })
            TestRunner:assertEquals(ImageGenerator.readIndex()["a.jpg"].provider_name, "Gateway")
            ImageGenerator.recordImage("a.jpg", nil, "P", nil, { provider = "openai", model = "m" })
            TestRunner:assertEquals(ImageGenerator.readIndex()["a.jpg"].provider_name, nil)
        end)
    end)
    TestRunner:test("the picture popup with a custom provider: its name, its model, the two pickers", function()
        local features = customFeatures(GATEWAY, { image_gen_provider = "custom_gw", api_keys = { custom_gw = "gw-real-key" } })
        local plugin = pluginWith(features)
        local popup
        plugin.imageStyleItems = function() return {} end
        plugin.showQuickSettingsPopup = function(_self, title, items, _close, on_close)
            popup = { title = title, items = items, on_close = on_close }
        end
        withApikeys({}, function()
            local function rebuild() end
            local function drawnRow()
                local rows = ImageOptions.rows(plugin, {}, rebuild)
                local by = {}
                for _idx, r in ipairs(rows) do by[r.id] = r end
                return by.drawn, by.look
            end
            local drawn, look = drawnRow()
            TestRunner:assertEquals(drawn.items[1].text, "Provider: Gateway ▾")
            TestRunner:assertEquals(drawn.items[2].text, "Model: Server default ▾")
            TestRunner:assert(look.items[2].enabled, "Detail applies: it goes as the quality")
            drawn.items[1].callback()
            TestRunner:assertEquals(popup.title, "Provider: Gateway", "titled as Settings titles the row")
            TestRunner:assertEquals(#popup.items, 8, "Follow main provider, the five, the custom one, Another provider…")
            TestRunner:assertEquals(popup.items[7].text, "Gateway")
            TestRunner:assert(popup.items[7].checked_func(), "the list stands on it")
            TestRunner:assertEquals(popup.items[8].text, "Another provider…", "a computed label, shown")
            TestRunner:assert(type(popup.items[8].replace_items) == "function", "it swaps the popup's list")
            TestRunner:assert(popup.on_close == rebuild, "the list comes back to the popup")
            drawn.items[2].callback()
            TestRunner:assertEquals(popup.title, "Other provider model: Server default")
            TestRunner:assertEquals(#popup.items, 2)
            TestRunner:assertEquals(popup.items[2].text, "Enter a model ID…", "a computed label, shown")
            features.image_gen_model_custom_gw = "flux.1-dev"
            drawn = drawnRow()
            TestRunner:assertEquals(drawn.items[2].text, "Model: flux.1-dev ▾")
            -- another provider picked: its own model row again
            features.image_gen_provider = "openai"
        end)
        withApikeys({ openai = "sk-real-key" }, function()
            local rows = ImageOptions.rows(plugin, {}, function() end)
            local drawn = rows[#rows]
            TestRunner:assertEquals(drawn.items[1].text, "Provider: OpenAI ▾")
            TestRunner:assertEquals(drawn.items[2].text, "Model: gpt-image-2.6-flare ▾")
        end)
    end)
    TestRunner:test("removing a custom provider takes its image model and its place as Provider with it", function()
        local f = assert(io.open("main.lua", "r"))
        local main_src = f:read("*a")
        f:close()
        local s = assert(main_src:find("\nfunction AskGPT:removeCustomProvider(", 1, true))
        local e = assert(main_src:find("\nend\n", s, true))
        local AskGPT = assert(load("local AskGPT = {}\n" .. main_src:sub(s + 1, e + 4) .. "\nreturn AskGPT",
            "=main.lua (cut)"))()
        local features = customFeatures(GATEWAY, { provider = "anthropic", image_gen_provider = "custom_gw",
            image_gen_model_custom_gw = "flux.1-dev",
            image_gen_writer_model = "pick", image_gen_writer_pick = { provider = "custom_gw", model = "big-writer" },
            picture_model = { provider = "custom_gw", model = "eyes" } })
        AskGPT.settings = {
            readSetting = function() return features end, saveSetting = function() end, flush = function() end,
        }
        AskGPT.updateConfigFromSettings = function() end
        TestRunner:assertEquals(AskGPT:removeCustomProvider("custom_gw"), true)
        TestRunner:assertEquals(features.image_gen_provider, "auto", "Provider goes back to Follow main provider")
        TestRunner:assertEquals(features.image_gen_model_custom_gw, nil)
        -- the prompt writer's own model was one of that provider's (B850): back to the chat model
        TestRunner:assertEquals(features.image_gen_writer_model, "chat")
        TestRunner:assertEquals(require("koassistant.images.prompt_writer").pickedModel(features), nil)
        -- and so was Select from Page Image's (B1100)
        TestRunner:assertEquals(features.picture_model, false)
        -- a writer's model of another provider is left alone
        features = customFeatures(GATEWAY, { image_gen_writer_model = "pick",
            image_gen_writer_pick = { provider = "openai", model = "gpt-big" },
            picture_model = { provider = "openai", model = "gpt-eyes" } })
        AskGPT:removeCustomProvider("custom_gw")
        TestRunner:assertEquals(features.image_gen_writer_model, "pick")
        TestRunner:assertEquals(features.image_gen_writer_pick.model, "gpt-big")
        TestRunner:assertEquals(features.picture_model.model, "gpt-eyes")
    end)

    print("  [Any provider the reader has set up (B851)]")
    local ConfigHelperB = require("koassistant.core.config_helper")
    TestRunner:test("ConfigHelper.chatUrl: where a built-in provider's chat requests go, from the settings alone", function()
        TestRunner:assertEquals(ConfigHelperB.chatUrl("deepseek", {}), "https://api.deepseek.com/v1/chat/completions")
        TestRunner:assertEquals(ConfigHelperB.chatUrl("zai", { zai_region = "china" }),
            "https://open.bigmodel.cn/api/paas/v4/chat/completions", "the handler's own region hook")
        TestRunner:assertEquals(ConfigHelperB.chatUrl("ollama", nil), "http://localhost:11434/api/chat")
        TestRunner:assertEquals(ConfigHelperB.chatUrl("ollama", { ollama_endpoints = { active = "http://192.168.1.5:11434" } }),
            "http://192.168.1.5:11434/api/chat", "the server picked on Ollama's page")
        TestRunner:assertEquals(ConfigHelperB.chatUrl("custom_gw", {}), nil, "no built-in provider")
        TestRunner:assertEquals(ConfigHelperB.chatUrl(nil, {}), nil)
        ConfigHelperB.setFileProviderSettings({ zai = { base_url = "http://127.0.0.1:9000/zai/v1/chat/completions" },
            ollama = { base_url = "http://127.0.0.1:9000/ollama/api/chat" }, deepseek = { base_url = "" }, kimi = "text" })
        local ok, err = pcall(function()
            TestRunner:assertEquals(ConfigHelperB.chatUrl("zai", { zai_region = "china" }),
                "http://127.0.0.1:9000/zai/v1/chat/completions", "configuration.lua's address is the reader's own: no region")
            TestRunner:assertEquals(ConfigHelperB.chatUrl("ollama", {}), "http://127.0.0.1:9000/ollama/api/chat")
            TestRunner:assertEquals(ConfigHelperB.chatUrl("ollama", { ollama_endpoints = { active = "http://192.168.1.5:11434" } }),
                "http://192.168.1.5:11434/api/chat", "the model menu's server beats the file, as in a request")
            TestRunner:assertEquals(ConfigHelperB.chatUrl("deepseek", {}), "https://api.deepseek.com/v1/chat/completions",
                "an empty address is none")
            TestRunner:assertEquals(ConfigHelperB.chatUrl("kimi", {}), "https://api.moonshot.ai/v1/chat/completions")
            -- the order is the request path's own: mergeWithDefaults hands the handlers the same override
            local merged = ConfigHelperB:mergeWithDefaults({ features = { ollama_endpoints = { active = "http://192.168.1.5:11434" } },
                provider_settings = { ollama = { base_url = "http://127.0.0.1:9000/ollama/api/chat" } } }, "ollama")
            TestRunner:assertEquals(merged.base_url, "http://192.168.1.5:11434/api/chat")
        end)
        ConfigHelperB.setFileProviderSettings(nil)
        if not ok then error(err, 0) end
    end)
    TestRunner:test("builtinEndpoint: OpenAI's images route beside a provider's own chat address, or none", function()
        local function route(id, features)
            local e = ImageGenerator.builtinEndpoint(id, features or {})
            return e and e.url or nil
        end
        TestRunner:assertEquals(route("deepseek"), "https://api.deepseek.com/v1/images/generations")
        TestRunner:assertEquals(route("together"), "https://api.together.xyz/v1/images/generations")
        TestRunner:assertEquals(route("nanogpt"), "https://api.nano-gpt.com/api/v1/images/generations")
        TestRunner:assertEquals(route("zai"), "https://api.z.ai/api/paas/v4/images/generations")
        TestRunner:assertEquals(route("zai", { zai_region = "china" }), "https://open.bigmodel.cn/api/paas/v4/images/generations",
            "the key's own platform")
        TestRunner:assertEquals(route("ollama"), "http://localhost:11434/v1/images/generations",
            "Ollama answers OpenAI's format at /v1, not beside its own chat address")
        TestRunner:assertEquals(route("ollama", { ollama_endpoints = { active = "http://192.168.1.5:11434" } }),
            "http://192.168.1.5:11434/v1/images/generations")
        local e = ImageGenerator.builtinEndpoint("ollama", {})
        TestRunner:assertEquals(e.key_required, false, "no key needed")
        TestRunner:assertEquals(e.open, true)
        TestRunner:assertEquals(e.origin_key, "http://localhost:11434")
        e = ImageGenerator.builtinEndpoint("together", {})
        TestRunner:assertEquals(e.key_required, true)
        TestRunner:assertEquals(e.key_header, "Authorization")
        -- a custom provider's endpoint says the same of itself
        TestRunner:assertEquals(ImageGenerator.customEndpoint(LOCAL.id, customFeatures(LOCAL)).key_required, false)
        TestRunner:assertEquals(ImageGenerator.customEndpoint(GATEWAY.id, customFeatures(GATEWAY)).key_required, true)
        TestRunner:assertEquals(ImageGenerator.customEndpoint(GATEWAY.id, customFeatures(GATEWAY)).open, true)
        TestRunner:assertEquals(ImageGenerator.openEndpoint(GATEWAY.id, customFeatures(GATEWAY)).url,
            "https://gw.example.com/v1/images/generations")
        TestRunner:assertEquals(ImageGenerator.openEndpoint("ollama", {}).url, "http://localhost:11434/v1/images/generations")
        TestRunner:assertEquals(ImageGenerator.builtinEndpoint("custom_gw", customFeatures(GATEWAY)), nil, "a custom id is no built-in")
        TestRunner:assertEquals(ImageGenerator.builtinEndpoint(nil, {}), nil)
        -- which built-in providers there is no way to ask: the image providers have a request of their own, the
        -- others speak a format with no images route beside it
        local none = {}
        local Defaults = require("koassistant.api.defaults")
        for id in pairs(Defaults.ProviderDefaults) do
            if not ImageGenerator.builtinEndpoint(id, {}) then none[#none + 1] = id end
        end
        table.sort(none)
        TestRunner:assertEquals(table.concat(none, " "),
            "anthropic bedrock cohere gemini openai openai_codex openrouter perplexity xai")
        for _i, id in ipairs({ "openai", "xai", "gemini", "openrouter" }) do
            TestRunner:assertEquals(ImageGenerator.openEndpoint(id, {}), nil, id .. " keeps its own request")
        end
        -- the reader's own address for it (configuration.lua): the images route beside THAT, or none
        ConfigHelperB.setFileProviderSettings({ deepseek = { base_url = "http://127.0.0.1:9000/deepseek/v1/chat/completions" },
            together = { base_url = "https://proxy.example.com/relay" }, ollama = { base_url = "http://127.0.0.1:9000/ollama/api/chat" },
            nvidia = { base_url = "https://user:pw@proxy.example.com/v1/chat/completions" } })
        local ok, err = pcall(function()
            TestRunner:assertEquals(route("deepseek"), "http://127.0.0.1:9000/deepseek/v1/images/generations")
            TestRunner:assertEquals(route("ollama"), "http://127.0.0.1:9000/ollama/v1/images/generations")
            TestRunner:assertEquals(route("together"), nil, "an address of another shape gives no route")
            TestRunner:assertEquals(route("nvidia"), nil, "nor one a URL reader could take two ways")
        end)
        ConfigHelperB.setFileProviderSettings(nil)
        if not ok then error(err, 0) end
    end)
    TestRunner:test("another provider draws only when it is picked, with its key or none", function()
        withApikeys({ openai = "sk-real-key" }, function()
            local settings = mockSettings({})
            -- Follow main provider with Ollama or Together as the chat provider: never unpicked
            local provider, reason = ImageGenerator.effectiveProvider({}, "ollama", settings)
            TestRunner:assertEquals(provider, nil)
            TestRunner:assertEquals(reason, "no_endpoint")
            TestRunner:assertEquals(listed(ImageGenerator.askChoices({}, "ollama", settings)), "openai",
                "the question lists the image providers with a key, never a provider nobody picked")
            -- picked: Ollama needs no key, a service needs its own
            TestRunner:assertEquals(ImageGenerator.effectiveProvider({ image_gen_provider = "ollama" }, "anthropic", settings), "ollama")
            provider, reason = ImageGenerator.effectiveProvider({ image_gen_provider = "together" }, "anthropic", settings)
            TestRunner:assertEquals(reason, "no_key")
            TestRunner:assertEquals(ImageGenerator.effectiveProvider({ image_gen_provider = "together" }, "anthropic",
                mockSettings({ api_keys = { together = "tg-real-key" } })), "together")
            -- one there is no way to ask
            provider, reason = ImageGenerator.effectiveProvider({ image_gen_provider = "anthropic" }, "anthropic", settings)
            TestRunner:assertEquals(reason, "no_endpoint")
        end)
        withApikeys({}, function()
            TestRunner:assertEquals(ImageGenerator.effectiveProvider({ image_gen_provider = "ollama" }, "ollama", mockSettings({})),
                "ollama", "picked, it draws without any key")
        end)
    end)
    local function named(_self, id)
        local names = { ollama = "Ollama", together = "Together", deepseek = "DeepSeek", anthropic = "Anthropic" }
        return names[id] or id
    end
    TestRunner:test("otherProviders: the reader's other providers that can be asked, by name", function()
        withApikeys({ together = "tg-real-key", anthropic = "sk-ant-real-key", openai = "sk-real-key", deepseek = "ds-real-key" }, function()
            local plugin = { getProviderDisplayName = named }
            local texts, values = {}, {}
            for _i, o in ipairs(ImageGenerator.otherProviders({}, mockSettings({}), plugin)) do
                texts[#texts + 1], values[#values + 1] = o.text, o.value
            end
            TestRunner:assertEquals(table.concat(texts, " | "), "DeepSeek | Ollama | Together",
                "set up and askable: not Anthropic (no way to ask), not OpenAI (an image provider)")
            TestRunner:assertEquals(table.concat(values, " "), "deepseek ollama together")
            TestRunner:assertEquals(ImageGenerator.providerOptionText({}, "together", plugin), "Together")
            TestRunner:assertEquals(ImageGenerator.providerOptionText({}, "anthropic", plugin), "anthropic",
                "a value that is no choice stays as stored")
        end)
        withApikeys({}, function()
            local list = ImageGenerator.otherProviders({}, mockSettings({}), nil)
            TestRunner:assertEquals(#list, 1, "with no key at all: the one provider that needs none")
            TestRunner:assertEquals(list[1].value, "ollama")
        end)
    end)
    TestRunner:test("the Provider list's Another provider…: the pick is saved and its model ID asked for at once", function()
        local ImageOptionsB = require("koassistant.images.image_options")
        local UIManager = require("ui/uimanager")
        local real_show, real_input = UIManager.show, package.loaded["ui/widget/inputdialog"]
        local boxes = {}
        package.loaded["ui/widget/inputdialog"] = {
            new = function(_self, o)
                o.typed = o.input
                o.getInputText = function(self_d) return self_d.typed end
                o.onShowKeyboard = function() end
                boxes[#boxes + 1] = o
                return o
            end,
        }
        UIManager.show = function() end
        local ok, err = pcall(function()
            withApikeys({ together = "tg-real-key" }, function()
                local features = customFeatures(GATEWAY)
                local plugin = pluginWith(features)
                plugin.getProviderDisplayName = named
                local after = 0
                local items = ImageOptionsB.providerItems(plugin, function() after = after + 1 end)
                local last = items[#items]
                TestRunner:assertEquals(#items, 8, "Follow main provider, the five, the custom one, Another provider…")
                TestRunner:assertEquals(last.text_func(), "Another provider…")
                TestRunner:assertEquals(last.checked_func(), false)
                TestRunner:assert(last.sub_item_table_func == last.replace_items,
                    "one list: a level of the Settings menu, the popup's list swapped")
                TestRunner:assertEquals(last.callback, nil, "nothing happens before a provider is tapped")
                TestRunner:assertEquals(last.radio, true, "drawn as a choice among the others")
                local others = last.replace_items()
                TestRunner:assertEquals(#others, 3)
                TestRunner:assertEquals(others[1].text, "Ollama")
                TestRunner:assertEquals(others[2].text, "Together")
                TestRunner:assertEquals(others[2].separator, true, "a line under the providers")
                TestRunner:assertEquals(others[3].text, "Your Own Server or Service…", "the row of Add Provider…, last")
                TestRunner:assertEquals(others[2].opens_dialog, true, "the popup closes for the box")
                TestRunner:assertEquals(others[2].checked_func(), false)
                -- Together: saved as Provider, and the model's ID asked for
                others[2].callback()
                TestRunner:assertEquals(features.image_gen_provider, "together")
                TestRunner:assertEquals(#boxes, 1)
                TestRunner:assertEquals(boxes[1].title, "Image model ID")
                TestRunner:assertEquals(boxes[1].description,
                    "The image model's ID, as Together names it. Cancel leaves it to the server's own default.")
                TestRunner:assertEquals(after, 0, "the popup waits for the box")
                boxes[1].typed = "  black-forest-labs/FLUX.1-schnell "
                boxes[1].buttons[1][2].callback()  -- Save
                TestRunner:assertEquals(features.image_gen_model_together, "black-forest-labs/FLUX.1-schnell")
                TestRunner:assertEquals(after, 1)
                TestRunner:assertEquals(last.text_func(), "Another provider (Together)")
                TestRunner:assertEquals(last.checked_func(), true)
                TestRunner:assertEquals(others[2].checked_func(), true)
                TestRunner:assertEquals(items[1].checked_func(), false)
                TestRunner:assertEquals(ImageGenerator.providerOptionText(features, features.image_gen_provider, plugin), "Together")
                TestRunner:assertEquals(ImageGenerator.effectiveProvider(features, "anthropic", plugin.settings), "together")
                -- a provider whose model is stored: no box
                others[2].callback()
                TestRunner:assertEquals(#boxes, 1)
                TestRunner:assertEquals(after, 2)
                -- Ollama, and Cancel in its box: picked, the server's own model
                others[1].callback()
                TestRunner:assertEquals(features.image_gen_provider, "ollama")
                TestRunner:assertEquals(#boxes, 2)
                boxes[2].buttons[1][1].callback()  -- Cancel
                TestRunner:assertEquals(features.image_gen_model_ollama, nil)
                TestRunner:assertEquals(after, 3)
                TestRunner:assertEquals(last.text_func(), "Another provider (Ollama)")
                -- a listed choice again: the row is a plain one again
                items[2].callback()
                TestRunner:assertEquals(features.image_gen_provider, "openai")
                TestRunner:assertEquals(last.text_func(), "Another provider…")
                TestRunner:assertEquals(last.checked_func(), false)
            end)
        end)
        UIManager.show, package.loaded["ui/widget/inputdialog"] = real_show, real_input
        if not ok then error(err, 0) end
    end)
    TestRunner:test("the picture popup with another provider drawing: its name, its model, the same two pickers", function()
        local features = { image_gen_provider = "ollama", image_gen_model_ollama = "x/z-image-turbo" }
        local plugin = pluginWith(features)
        plugin.getProviderDisplayName = named
        plugin.imageStyleItems = function() return {} end
        local popup
        plugin.showQuickSettingsPopup = function(_self, title, items) popup = { title = title, items = items } end
        withApikeys({}, function()
            local rows = ImageOptions.rows(plugin, {}, function() end)
            local drawn = rows[#rows]
            TestRunner:assertEquals(drawn.items[1].text, "Provider: Ollama ▾")
            TestRunner:assertEquals(drawn.items[2].text, "Model: x/z-image-turbo ▾")
            drawn.items[1].callback()
            TestRunner:assertEquals(popup.title, "Provider: Ollama")
            TestRunner:assertEquals(popup.items[#popup.items].text, "Another provider (Ollama)")
            TestRunner:assert(popup.items[#popup.items].checked_func(), "the list stands on it")
            drawn.items[2].callback()
            TestRunner:assertEquals(popup.title, "Other provider model: x/z-image-turbo")
            TestRunner:assertEquals(popup.items[2].text, "Model ID (x/z-image-turbo)")
        end)
    end)
    TestRunner:test("the request another provider gets is a custom server's: Ollama without a key, a service with its own", function()
        local request = ImageGenerator.buildRequest("ollama", "x/z-image-turbo", "A lighthouse", {}, { w = 1072, h = 1448 })
        TestRunner:assertEquals(request.url, "http://localhost:11434/v1/images/generations")
        TestRunner:assertEquals(request.body.model, "x/z-image-turbo")
        TestRunner:assertEquals(request.body.size, "1024x1536")
        TestRunner:assertEquals(request.body.response_format, nil)
        TestRunner:assertEquals(ImageGenerator.pictureFacts("ollama", nil, {}).detail, true)
        TestRunner:assertEquals(ImageGenerator.buildRequest("anthropic", nil, "x", {}), nil, "no way to ask")
        withApikeys({}, function()
            local features = { image_gen_provider = "ollama", image_gen_model_ollama = "x/z-image-turbo" }
            withTransport({ respond = function(n)
                if n == 1 then return 400, '{"error":{"message":"unsupported field: quality"}}' end
                return 200, PICTURE
            end }, function(cap)
                ImageGenerator._generateImpl("The lamp began to turn.", { provider = "anthropic", features = features },
                    mockSettings(features), nil, { plugin = { getProviderDisplayName = named } })
                TestRunner:assertEquals(cap.requests[1].url, "http://localhost:11434/v1/images/generations")
                TestRunner:assertEquals(cap.requests[1].headers.Authorization, nil, "no key, no header")
                TestRunner:assertEquals(cap.requests[1].redirect, false, "no redirect is followed")
                TestRunner:assertEquals(cap.body(1).model, "x/z-image-turbo")
                TestRunner:assertEquals(#cap.requests, 2, "a field it refuses is left out of a second send")
                TestRunner:assertEquals(cap.body(2).quality, nil)
                TestRunner:assert(cap.status_text:find("Generating image with Ollama / x/z-image-turbo…", 1, true), cap.status_text)
                cap.step()
                TestRunner:assertEquals(cap.saved and cap.saved.bytes, "PICTURE")
                TestRunner:assertEquals(cap.saved.meta.provider, "ollama")
                TestRunner:assertEquals(cap.saved.meta.provider_name, "Ollama", "its name goes into the picture's record")
            end)
            -- no model named: the server's own sentence, and where the ID is entered
            features.image_gen_model_ollama = false
            withTransport({ respond = function() return 400, '{"error":{"message":"model is required"}}' end }, function(cap)
                ImageGenerator._generateImpl("The lamp began to turn.", { provider = "anthropic", features = features },
                    mockSettings(features), nil, {})
                TestRunner:assertEquals(cap.body(1).model, nil)
                cap.step()
                local text = cap.shown[#cap.shown].text
                TestRunner:assert(text:find("HTTP 400: model is required", 1, true), text)
                TestRunner:assert(text:find("Settings → Images → Model.", 1, true), text)
            end)
        end)
        withApikeys({ together = "tg-real-key" }, function()
            local features = { image_gen_provider = "together", image_gen_model_together = "black-forest-labs/FLUX.1-schnell" }
            withTransport({ respond = function() return 404, "404 page not found" end }, function(cap)
                ImageGenerator._generateImpl("The lamp began to turn.", { provider = "anthropic", features = features },
                    mockSettings(features), nil, {})
                TestRunner:assertEquals(cap.requests[1].url, "https://api.together.xyz/v1/images/generations")
                TestRunner:assertEquals(cap.requests[1].headers.Authorization, "Bearer tg-real-key", "the provider's own key")
                cap.step()
                TestRunner:assert(cap.shown[#cap.shown].text:find("This server may not make images.", 1, true),
                    "nothing at the images address: said, and no other provider tried")
            end)
        end)
    end)
    TestRunner:test("the first tap's question is one text whatever the chat provider, its choices right under it", function()
        withApikeys({ openai = "sk-real-key" }, function()
            local stored = {}
            local settings = {
                readSetting = function(_self, key) return key == "features" and stored or nil end,
                saveSetting = function(_self, key, val) if key == "features" then stored = val end end,
                flush = function() end,
            }
            local UIManager = require("ui/uimanager")
            local real_show = UIManager.show
            local shown = {}
            UIManager.show = function(_self, w) shown[#shown + 1] = w end
            local ok, err = pcall(function()
                local plugin = { getProviderDisplayName = named }
                local SAVED = "Your answer is saved as the image provider (Settings → Images → Provider)."
                -- a provider that could be asked, one there is no way to ask, a chat service: one sentence
                for _i, case in ipairs({ { "ollama", "Ollama" }, { "anthropic", "Anthropic" }, { "deepseek", "DeepSeek" } }) do
                    shown = {}
                    ImageGenerator._generateImpl("a castle", { provider = case[1], features = {} }, settings, nil, { plugin = plugin })
                    local dialog = shown[1]
                    TestRunner:assertEquals(dialog and dialog.title,
                        case[2] .. " is not one of the image providers KOAssistant knows. " .. SAVED .. "\n\nMake images with:")
                    TestRunner:assertEquals(dialog.title:find("can't", 1, true), nil, "nothing about what its server can do")
                    TestRunner:assertEquals(#dialog.buttons, 2, "the keyed image provider and Cancel (this plugin can show no list)")
                    TestRunner:assertEquals(dialog.buttons[1][1].text, "OpenAI")
                end
                -- no chat provider known: the sentence about it is left out
                shown = {}
                ImageGenerator.askProvider(nil, { { provider = "openai" } }, plugin, function() end, {})
                TestRunner:assertEquals(shown[1].title, SAVED .. "\n\nMake images with:")
            end)
            UIManager.show = real_show
            if not ok then error(err, 0) end
        end)
    end)
    -- A stand-in for the box a model ID is typed in
    local function withBoxes(fn)
        local UIManager = require("ui/uimanager")
        local real_show, real_input = UIManager.show, package.loaded["ui/widget/inputdialog"]
        local boxes, shown = {}, {}
        package.loaded["ui/widget/inputdialog"] = {
            new = function(_self, o)
                o.typed = o.input
                o.getInputText = function(self_d) return self_d.typed end
                o.onShowKeyboard = function() end
                boxes[#boxes + 1] = o
                return o
            end,
        }
        UIManager.show = function(_self, w) shown[#shown + 1] = w end
        local ok, err = pcall(fn, boxes, shown)
        UIManager.show, package.loaded["ui/widget/inputdialog"] = real_show, real_input
        if not ok then error(err, 0) end
    end
    TestRunner:test("the question's Another provider…: the reader's other providers, a close comes back, a pick goes on with its model", function()
        local real_generate = ImageGenerator.generate
        local reran
        ImageGenerator.generate = function(word, config) reran = { word = word, config = config } end
        local ok, err = pcall(withBoxes, function(boxes, shown)
            withApikeys({ openai = "sk-real-key", deepseek = "ds-real-key" }, function()
                local features = {}
                local plugin = pluginWith(features)
                plugin.getProviderDisplayName = named
                local lists = {}
                plugin.showQuickSettingsPopup = function(_self, title, items, close_on_select, on_close)
                    lists[#lists + 1] = { title = title, items = items, close_on_select = close_on_select, on_close = on_close }
                end
                local config = { provider = "ollama", features = {} }
                ImageGenerator._generateImpl("a castle", config, plugin.settings, nil, { plugin = plugin })
                local dialog = shown[1]
                TestRunner:assertEquals(#dialog.buttons, 3)
                TestRunner:assertEquals(dialog.buttons[1][1].text, "OpenAI")
                TestRunner:assertEquals(dialog.buttons[2][1].text, "Another provider…", "the Provider list's own last row")
                TestRunner:assertEquals(dialog.buttons[3][1].text, "Cancel")
                dialog.buttons[2][1].callback()
                TestRunner:assertEquals(lists[1].title, "Your other providers (not tested for images):")
                local texts = {}
                for _i, it in ipairs(lists[1].items) do texts[#texts + 1] = it.text end
                TestRunner:assertEquals(table.concat(texts, " | "), "DeepSeek | Ollama | Your Own Server or Service…",
                    "the chat provider itself is among them")
                -- closed without a pick: the question again, nothing saved, nothing run
                lists[1].on_close()
                TestRunner:assertEquals(#shown, 2)
                TestRunner:assertEquals(shown[2].title, dialog.title)
                TestRunner:assertEquals(features.image_gen_provider, nil)
                TestRunner:assertEquals(reran, nil)
                -- Ollama and its model typed: saved, and the run goes on with both
                shown[2].buttons[2][1].callback()
                lists[2].items[2].callback()
                TestRunner:assertEquals(features.image_gen_provider, "ollama")
                TestRunner:assertEquals(reran, nil, "the run waits for the box")
                boxes[1].typed = "x/z-image-turbo"
                boxes[1].buttons[1][2].callback()  -- Save
                TestRunner:assertEquals(features.image_gen_model_ollama, "x/z-image-turbo")
                TestRunner:assertEquals(reran and reran.word, "a castle", "the run goes on")
                TestRunner:assertEquals(config.features.image_gen_provider, "ollama", "with the provider")
                TestRunner:assertEquals(config.features.image_gen_model_ollama, "x/z-image-turbo", "and the model typed for it")
                TestRunner:assertEquals(ImageGenerator.effectiveProvider(config.features, "ollama", plugin.settings), "ollama")
            end)
        end)
        ImageGenerator.generate = real_generate
        if not ok then error(err, 0) end
    end)
    TestRunner:test("providerFirst: a provider picked under the question's Another provider… opens the popup", function()
        withBoxes(function(boxes, shown)
            withApikeys({ gemini = "gm-real-key" }, function()
                local features = { provider = "deepseek", image_gen_model_ollama = "x/flux2-klein" }
                local plugin = pluginWith(features)
                plugin.getProviderDisplayName = named
                local list
                plugin.showQuickSettingsPopup = function(_self, title, items) list = { title = title, items = items } end
                local ready = 0
                ImageGenerator.providerFirst(plugin, function() ready = ready + 1 end)
                TestRunner:assertEquals(ready, 0, "asked first")
                TestRunner:assert(shown[1].title:find("DeepSeek is not one of the image providers KOAssistant knows.", 1, true),
                    shown[1].title)
                shown[1].buttons[2][1].callback()  -- Another provider…
                TestRunner:assertEquals(list.items[1].text, "Ollama", "DeepSeek has no key here")
                list.items[1].callback()
                TestRunner:assertEquals(#boxes, 0, "a model is stored for it: no box")
                TestRunner:assertEquals(features.image_gen_provider, "ollama")
                TestRunner:assertEquals(ready, 1, "the popup opens")
            end)
        end)
    end)
    TestRunner:test("Your Own Server or Service… under Another provider…: a server added there is the pick, unless images cannot be asked at it", function()
        local ImageOptionsB = require("koassistant.images.image_options")
        withBoxes(function(boxes, shown)
            withApikeys({}, function()
                local features = {}
                local plugin = pluginWith(features)
                local dialog_args
                plugin.showAddCustomProviderDialog = function(_self, preset, on_change, on_cancel)
                    dialog_args = { preset = preset, on_change = on_change, on_cancel = on_cancel }
                end
                local after, back = 0, 0
                local items = ImageOptionsB.otherItems(plugin, function() after = after + 1 end, function() back = back + 1 end)
                local add = items[#items]
                TestRunner:assertEquals(add.text, "Your Own Server or Service…")
                TestRunner:assertEquals(add.opens_dialog, true, "the popup's list closes for the dialog")
                TestRunner:assertEquals(add.checked_func, nil, "no choice: a row that leads on")
                add.callback()
                TestRunner:assertEquals(dialog_args.preset, nil, "the box of Add Provider…, empty")
                -- cancelled: back to the list it was opened from, nothing picked
                dialog_args.on_cancel()
                TestRunner:assertEquals(back, 1)
                TestRunner:assertEquals(features.image_gen_provider, nil)
                -- a server with an OpenAI-style address: it is the pick, and its model is asked for
                features.custom_providers = { { id = "custom_draw", name = "Draw Box", base_url = "http://10.0.0.5:8080/v1",
                    api_key_required = true } }
                dialog_args.on_change("custom_draw")
                TestRunner:assertEquals(features.image_gen_provider, "custom_draw")
                TestRunner:assertEquals(#boxes, 1)
                TestRunner:assertEquals(boxes[1].description,
                    "The image model's ID, as Draw Box names it. Cancel leaves it to the server's own default.")
                TestRunner:assertEquals(after, 0, "the pick is done once the box has closed")
                boxes[1].buttons[1][1].callback()  -- Cancel: the server's own model
                TestRunner:assertEquals(after, 1)
                TestRunner:assertEquals(back, 1)
                TestRunner:assertEquals(ImageGenerator.providerOptionText(features, features.image_gen_provider, plugin), "Draw Box")
                -- an address images cannot be asked at: added, said, not picked
                features.image_gen_provider = "openai"
                features.custom_providers[2] = { id = "custom_odd", name = "Odd Box", base_url = "http://10.0.0.6:11434/v1?model=x" }
                dialog_args.on_change("custom_odd")
                TestRunner:assertEquals(features.image_gen_provider, "openai", "not picked")
                TestRunner:assert(shown[#shown].text:find("Odd Box was added, but it cannot be used for images.", 1, true),
                    shown[#shown].text)
                TestRunner:assertEquals(back, 2, "the list again, under the notice")
                TestRunner:assertEquals(after, 1)
                -- the Settings menu's level: no list to come back to, the menu drawn again after the pick
                local drawn = 0
                local menu = { updateItems = function() drawn = drawn + 1 end }
                features.image_gen_model_custom_draw = "sdxl"
                local level = ImageOptionsB.otherItems(plugin)
                level[#level].callback(menu)
                dialog_args.on_change("custom_draw")
                TestRunner:assertEquals(features.image_gen_provider, "custom_draw")
                TestRunner:assertEquals(#boxes, 1, "its model is stored: no box")
                TestRunner:assertEquals(drawn, 1)
                TestRunner:assertEquals(dialog_args.on_cancel, nil)
            end)
        end)
    end)

    print("  [A book's own style (Book Settings → Image style, #132)]")
    do
        local unpack_ = table.unpack or unpack
        -- The styles the books have, where the generator reads them: a listed
        -- style's value, or "custom" with the reader's words. The books have
        -- no X-Ray and no privacy values of their own
        local function withBookStyles(styles, fn)
            local Gates = require("koassistant.request.privacy_gates")
            local real, real_ac, real_overrides = ImageGenerator.bookStyle,
                package.loaded["koassistant.artifacts.action_cache"], Gates.bookOverrides
            local real_layout = ImageGenerator.bookLayout
            ImageGenerator.bookStyle = function(path)
                local s = path and styles[path]
                if not s then return nil end
                return s[1], s[2]
            end
            -- a book's layout rides the same table: { "woodcut", layout = "map" }
            ImageGenerator.bookLayout = function(path)
                local s = path and styles[path]
                return s and s.layout or nil
            end
            package.loaded["koassistant.artifacts.action_cache"] = { parsedXrayFor = function() return nil end }
            Gates.bookOverrides = function() return {} end
            local ok, err = pcall(fn)
            ImageGenerator.bookStyle, ImageGenerator.bookLayout = real, real_layout
            package.loaded["koassistant.artifacts.action_cache"], Gates.bookOverrides = real_ac, real_overrides
            if not ok then error(err, 0) end
        end
        local BOOK = { file = "/books/b.epub", title = "B" }
        -- Books that are on the device (a picture's book can be gone): real
        -- files, removed whatever the test's outcome
        local function withBookFiles(n, fn)
            local files = {}
            for i = 1, n do
                files[i] = os.tmpname()
                local f = assert(io.open(files[i], "w"))
                f:write("book")
                f:close()
            end
            local ok, err = pcall(fn, unpack_(files))
            for _idx, f in ipairs(files) do os.remove(f) end
            if not ok then error(err, 0) end
        end
        TestRunner:test("bookStyle: the book's settings by its path; nil without a book, for a book that is gone, or when they cannot be read", function()
            withBookFiles(3, function(book, other, broken)
                local BookSettings = require("koassistant.books.book_settings")
                local saved_ds, saved_of = package.loaded["koassistant.storage.doc_settings"], BookSettings.imageStyleOf
                local seen
                package.loaded["koassistant.storage.doc_settings"] = {
                    resolve = function(path, ui)
                        seen = { path = path, ui = ui }
                        if path == broken then error("no sidecar") end
                        return { path = path }
                    end,
                }
                BookSettings.imageStyleOf = function(ds)
                    if ds and ds.path == book then return "custom", "an etching" end
                    return nil
                end
                local ok, err = pcall(function()
                    local style, words = ImageGenerator.bookStyle(book, "the ui")
                    TestRunner:assertEquals(style, "custom")
                    TestRunner:assertEquals(words, "an etching")
                    TestRunner:assertEquals(seen.path, book)
                    TestRunner:assertEquals(seen.ui, "the ui", "the reader's instance, for the open book's live settings")
                    TestRunner:assertEquals(ImageGenerator.bookStyle(other), nil, "a book without one")
                    seen = nil
                    TestRunner:assertEquals(ImageGenerator.bookStyle(nil), nil)
                    TestRunner:assertEquals(ImageGenerator.bookStyle(""), nil)
                    TestRunner:assertEquals(ImageGenerator.bookStyle(book .. ".gone"), nil, "a book no longer there")
                    TestRunner:assertEquals(seen, nil, "no book on the device: nothing is resolved")
                    TestRunner:assertEquals(ImageGenerator.bookStyle(broken), nil,
                        "settings that cannot be read leave the Style setting in effect")
                end)
                package.loaded["koassistant.storage.doc_settings"], BookSettings.imageStyleOf = saved_ds, saved_of
                if not ok then error(err, 0) end
            end)
        end)
        TestRunner:test("bookLayout: the book's settings by its path, as its style is read (B882)", function()
            withBookFiles(3, function(book, other, broken)
                local BookSettings = require("koassistant.books.book_settings")
                local saved_ds, saved_of = package.loaded["koassistant.storage.doc_settings"], BookSettings.getImageLayout
                local seen
                package.loaded["koassistant.storage.doc_settings"] = {
                    resolve = function(path, ui)
                        seen = { path = path, ui = ui }
                        if path == broken then error("no sidecar") end
                        return { path = path }
                    end,
                }
                BookSettings.getImageLayout = function(ds)
                    if ds and ds.path == book then return "map" end
                    return nil
                end
                local ok, err = pcall(function()
                    TestRunner:assertEquals(ImageGenerator.bookLayout(book, "the ui"), "map")
                    TestRunner:assertEquals(seen.path, book)
                    TestRunner:assertEquals(seen.ui, "the ui", "the reader's instance, for the open book's live settings")
                    TestRunner:assertEquals(ImageGenerator.bookLayout(other), nil, "a book without one")
                    seen = nil
                    TestRunner:assertEquals(ImageGenerator.bookLayout(nil), nil)
                    TestRunner:assertEquals(ImageGenerator.bookLayout(book .. ".gone"), nil, "a book no longer there")
                    TestRunner:assertEquals(seen, nil, "no book on the device: nothing is resolved")
                    TestRunner:assertEquals(ImageGenerator.bookLayout(broken), nil,
                        "settings that cannot be read leave the Layout setting in effect")
                end)
                package.loaded["koassistant.storage.doc_settings"], BookSettings.getImageLayout = saved_ds, saved_of
                if not ok then error(err, 0) end
            end)
        end)
        TestRunner:test("withBookStyle: the run's own copy carries the book's layout too (B882)", function()
            local PW = require("koassistant.images.prompt_writer")
            withBookStyles({ ["/books/m.epub"] = { "woodcut", layout = "map" }, ["/books/s.epub"] = { layout = "storyboard" },
                    ["/books/one.epub"] = { layout = "scene" }, ["/books/w.epub"] = { "woodcut" } }, function()
                local shared = { image_gen_style = "ink", image_gen_layout = "storyboard" }
                local run = ImageGenerator.withBookStyle(shared, "/books/m.epub")
                TestRunner:assertEquals(run.image_gen_layout, "map")
                TestRunner:assertEquals(PW.styleText(run), "a map or diagram, drawn as a woodcut print")
                TestRunner:assertEquals(shared.image_gen_layout, "storyboard", "nothing lands on the shared features")
                run = ImageGenerator.withBookStyle({ image_gen_style = "ink" }, "/books/s.epub")
                TestRunner:assertEquals(PW.styleText(run),
                    "a wordless storyboard of three or four panels in reading order, drawn as an ink drawing",
                    "the book's layout in the Style setting's look")
                run = ImageGenerator.withBookStyle(shared, "/books/one.epub")
                TestRunner:assertEquals(PW.styleText(run), "an ink drawing", "a book's One scene beats the Layout setting")
                run = ImageGenerator.withBookStyle(shared, "/books/w.epub")
                TestRunner:assertEquals(PW.styleText(run),
                    "a wordless storyboard of three or four panels in reading order, drawn as a woodcut print",
                    "a book with a look alone: the Layout setting")
                TestRunner:assertEquals(ImageGenerator.withBookStyle(shared, nil).image_gen_layout, "storyboard",
                    "a picture without a book")
            end)
        end)
        TestRunner:test("withBookStyle: the run's own copy carries the book's style as the Style settings; the shared features do not", function()
            withBookStyles({ ["/books/b.epub"] = { "custom", "an etching" }, ["/books/w.epub"] = { "woodcut" } }, function()
                local shared = { image_gen_style = "ink", image_gen_style_custom = "a poster", _data_once = { book_text = true } }
                local run = ImageGenerator.withBookStyle(shared, "/books/b.epub")
                TestRunner:assertEquals(run.image_gen_style, "custom")
                TestRunner:assertEquals(run.image_gen_style_custom, "an etching", "the book's own words")
                TestRunner:assertEquals(run._data_once, nil, "an earlier run's Allow once is not copied")
                TestRunner:assertEquals(shared.image_gen_style, "ink", "nothing lands on the shared features")
                TestRunner:assertEquals(shared.image_gen_style_custom, "a poster")
                TestRunner:assert(shared._data_once ~= nil)
                run = ImageGenerator.withBookStyle(shared, "/books/w.epub")
                TestRunner:assertEquals(run.image_gen_style, "woodcut", "a listed style, by its value")
                TestRunner:assertEquals(require("koassistant.images.prompt_writer").styleText(run), "a woodcut print")
                TestRunner:assertEquals(ImageGenerator.withBookStyle(shared, "/books/other.epub").image_gen_style, "ink",
                    "a book without one: the Style setting")
                TestRunner:assertEquals(ImageGenerator.withBookStyle(shared, nil).image_gen_style, "ink",
                    "a picture without a book")
                TestRunner:assertEquals(next(ImageGenerator.withBookStyle(nil, nil)), nil, "no features: an empty copy")
            end)
        end)
        TestRunner:test("writer off: the book's style opens the plain prompt, the Style setting does not", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBookStyles({ ["/books/b.epub"] = { "custom", "a 1970s science-fiction paperback painting" },
                        ["/books/w.epub"] = { "woodcut" } }, function()
                    withRun("unused", function(cap)
                        ImageGenerator._askAndRun("openai", "Mara ran.", config({ image_gen_writer = false,
                            image_gen_style = "ink" }), mockSettings({}), BOOK, {})
                        TestRunner:assertEquals(cap.image.prompt,
                            "A 1970s science-fiction paperback painting.\n\nMara ran.\n\n" .. NO_TEXT)
                    end)
                    withRun("unused", function(cap)
                        ImageGenerator._askAndRun("openai", "Mara ran.", config({ image_gen_writer = false,
                            image_gen_style = "ink" }), mockSettings({}), { file = "/books/w.epub" }, {})
                        TestRunner:assertEquals(cap.image.prompt, "A woodcut print.\n\nMara ran.\n\n" .. NO_TEXT,
                            "a listed style of the book's")
                    end)
                    -- another book, and a picture without a book: the Style setting
                    withRun("unused", function(cap)
                        ImageGenerator._askAndRun("openai", "Mara ran.", config({ image_gen_writer = false,
                            image_gen_style = "ink" }), mockSettings({}), { file = "/books/other.epub" }, {})
                        TestRunner:assertEquals(cap.image.prompt, "An ink drawing.\n\nMara ran.\n\n" .. NO_TEXT)
                    end)
                    withRun("unused", function(cap)
                        ImageGenerator._askAndRun("openai", "Mara ran.", config({ image_gen_writer = false,
                            image_gen_style = "ink" }), mockSettings({}), nil, {})
                        TestRunner:assertEquals(cap.image.prompt, "An ink drawing.\n\nMara ran.\n\n" .. NO_TEXT)
                    end)
                end)
            end)
        end)
        TestRunner:test("writer on: the book's style is the material's <style>, and the book's layout brings its rule", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBookStyles({ ["/books/b.epub"] = { "custom", "an etching <fine lines>" },
                        ["/books/s.epub"] = { layout = "storyboard" },
                        ["/books/m.epub"] = { "woodcut", layout = "map" },
                        ["/books/one.epub"] = { layout = "scene" } }, function()
                    withRun("A girl on black rocks.", function(cap)
                        local features = { image_gen_style = "watercolor" }
                        ImageGenerator._askAndRun("openai", "Mara ran.", config(features), mockSettings({}), BOOK, {})
                        local material = cap.writer.messages[#cap.writer.messages].content
                        TestRunner:assert(material:find("<style>an etching &lt;fine lines&gt;</style>", 1, true), material)
                        TestRunner:assert(not material:find("watercolor", 1, true), "the Style setting stays out")
                        TestRunner:assertEquals(features.image_gen_style, "watercolor", "the saved features are not touched")
                        TestRunner:assertEquals(features.image_gen_style_custom, nil)
                    end)
                    -- a book set to Storyboard (B882): the writer gets the layout's own
                    -- rule, as it does under the Layout setting, and the look stays the
                    -- Style setting's
                    withRun("First panel: a girl on black rocks.", function(cap)
                        ImageGenerator._askAndRun("openai", "Mara ran.", config({ image_gen_style = "watercolor" }),
                            mockSettings({}), { file = "/books/s.epub" }, {})
                        TestRunner:assert(cap.writer.cfg.system.text:find("The style is a storyboard", 1, true),
                            "the storyboard rule is in the writer's instructions")
                        local material = cap.writer.messages[#cap.writer.messages].content
                        TestRunner:assert(material:find("<style>a wordless storyboard of three or four panels in reading order, "
                            .. "drawn as a watercolor painting</style>", 1, true), material)
                    end)
                    -- a book with a layout and a look of its own
                    withRun("A valley from above.", function(cap)
                        local features = { image_gen_style = "watercolor", image_gen_layout = "storyboard" }
                        ImageGenerator._askAndRun("openai", "Mara ran.", config(features),
                            mockSettings({}), { file = "/books/m.epub" }, {})
                        TestRunner:assert(not cap.writer.cfg.system.text:find("The style is a storyboard", 1, true),
                            "the Layout setting's rule stays out of a book with its own layout")
                        local material = cap.writer.messages[#cap.writer.messages].content
                        TestRunner:assert(material:find("<style>a map or diagram, drawn as a woodcut print</style>", 1, true),
                            material)
                        TestRunner:assertEquals(features.image_gen_layout, "storyboard", "the saved features are not touched")
                    end)
                    -- a book set to One scene under a global Storyboard
                    withRun("A girl on black rocks.", function(cap)
                        ImageGenerator._askAndRun("openai", "Mara ran.", config({ image_gen_style = "watercolor",
                            image_gen_layout = "storyboard" }), mockSettings({}), { file = "/books/one.epub" }, {})
                        local material = cap.writer.messages[#cap.writer.messages].content
                        TestRunner:assert(material:find("<style>a watercolor painting</style>", 1, true), material)
                    end)
                    -- another book: the Layout setting
                    withRun("First panel: a girl on black rocks.", function(cap)
                        ImageGenerator._askAndRun("openai", "Mara ran.", config({ image_gen_style = "watercolor",
                            image_gen_layout = "storyboard" }), mockSettings({}), { file = "/books/other.epub" }, {})
                        local material = cap.writer.messages[#cap.writer.messages].content
                        TestRunner:assert(material:find("<style>a wordless storyboard", 1, true), material)
                    end)
                end)
            end)
        end)
        TestRunner:test("a new picture of the book is recorded in the book's style, written or framed", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBookStyles({ ["/books/b.epub"] = { "custom", "an etching" } }, function()
                    for _idx, writer in ipairs({ false, true }) do
                        withTransport({ writer = function() return "Mara on the rocks." end,
                            respond = function() return 200, PICTURE end }, function(cap)
                            ImageGenerator._askAndRun("openai", "Mara ran.", config({ image_gen_writer = writer,
                                image_gen_style = "ink" }), mockSettings({}), BOOK, {})
                            cap.step()
                            TestRunner:assert(cap.saved, "the picture is saved")
                            TestRunner:assertEquals(cap.saved.meta.style, "an etching",
                                "the style Regenerate compares with (writer " .. tostring(writer) .. ")")
                            TestRunner:assertEquals(cap.saved.meta.written, writer)
                        end)
                    end
                end)
            end)
        end)
        TestRunner:test("a picture's record keeps the layout in its style line, and another Layout is another look for its prompt (B882)", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBookStyles({}, function()
                    -- recorded: the composed line, no field of its own
                    withTransport({ writer = function() return "unused" end,
                        respond = function() return 200, PICTURE end }, function(cap)
                        ImageGenerator._askAndRun("openai", "Mara ran.", config({ image_gen_writer = false,
                            image_gen_style = "ink", image_gen_layout = "map" }), mockSettings({}), BOOK, {})
                        cap.step()
                        TestRunner:assert(cap.saved, "the picture is saved")
                        TestRunner:assertEquals(cap.saved.meta.style, "a map or diagram, drawn as an ink drawing")
                        TestRunner:assertEquals(cap.saved.meta.layout, nil, "the style line says it")
                    end)
                    -- a plain prompt drawn as one scene, drawn again as a map: its first sentence is put in again
                    withRun("unused", function(cap)
                        local prompt = "An ink drawing.\n\nMara ran."
                        ImageGenerator._regenerateImpl({ name = "x.jpg", prompt = prompt, restyle = "swap",
                            features = { image_gen_style = "ink", image_gen_layout = "map" },
                            entry = { prompt = prompt, kinds = {}, style = "an ink drawing", written = false,
                                book_file = "/books/b.epub" } },
                            config({ image_gen_provider = "openai" }), mockSettings({}))
                        TestRunner:assertEquals(cap.writer, nil, "a plain prompt: no request")
                        TestRunner:assertEquals(cap.image.prompt, "A map or diagram, drawn as an ink drawing.\n\nMara ran.")
                    end)
                    -- a written prompt: rewritten for the new layout, with the layout's rule
                    withRun("First panel: Mara on the rocks.", function(cap)
                        local prompt = "Mara on the rocks. The picture contains no text, letters, titles or captions."
                        ImageGenerator._regenerateImpl({ name = "x.jpg", prompt = prompt, restyle = "ai",
                            features = { image_gen_style = "watercolor", image_gen_layout = "storyboard" },
                            entry = { prompt = prompt, kinds = {}, style = "a watercolor painting", written = true,
                                book_file = "/books/b.epub" } },
                            config({ image_gen_provider = "openai" }), mockSettings({}))
                        TestRunner:assert(cap.writer, "the writer is asked")
                        TestRunner:assert(cap.writer.cfg.system.text:find(
                            "a wordless storyboard of three or four panels in reading order, drawn as a watercolor painting", 1, true),
                            cap.writer.cfg.system.text)
                    end)
                end)
            end)
        end)
        TestRunner:test("a book's own style is for its new pictures: one drawn again keeps its look, or takes the one picked for it", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBookStyles({ ["/books/b.epub"] = { "custom", "an etching" } }, function()
                    local function entry(prompt, written)
                        return { prompt = prompt, kinds = {}, style = "an ink drawing", written = written, book_file = "/books/b.epub" }
                    end
                    withRun("unused", function(cap)
                        local prompt = "An ink drawing.\n\nMara ran."
                        ImageGenerator._regenerateImpl({ name = "x.jpg", prompt = prompt, entry = entry(prompt, false) },
                            config({ image_gen_provider = "openai", image_gen_style = "film" }), mockSettings({}))
                        TestRunner:assertEquals(cap.image.prompt, prompt)
                    end)
                    withRun("unused", function(cap)
                        local prompt = "An ink drawing.\n\nMara ran."
                        ImageGenerator._regenerateImpl({ name = "x.jpg", prompt = prompt, entry = entry(prompt, false),
                            restyle = "swap", features = { image_gen_style = "woodcut" } },
                            config({ image_gen_provider = "openai" }), mockSettings({}))
                        TestRunner:assertEquals(cap.image.prompt, "A woodcut print.\n\nMara ran.")
                    end)
                    withRun("Mara on the rocks, cut in wood.", function(cap)
                        local prompt = "Mara on the rocks. The picture contains no text, letters, titles or captions."
                        ImageGenerator._regenerateImpl({ name = "x.jpg", prompt = prompt, entry = entry(prompt, true),
                            restyle = "ai", features = { image_gen_style = "woodcut" } },
                            config({ image_gen_provider = "openai" }), mockSettings({}))
                        local system = cap.writer.cfg.system.text
                        TestRunner:assert(system:find("drawn as a woodcut print", 1, true) and not system:find("etching", 1, true), system)
                    end)
                end)
            end)
        end)
        TestRunner:test("the picture popup: the Style and Layout buttons name the book's own and open the For this book / Global list", function()
            local features = { image_gen_provider = "openai", image_gen_style = "ink" }
            local lists = 0
            local plugin = {
                settings = { data = { features = features }, flush = function() end,
                    readSetting = function(_self, k) return k == "features" and features or nil end },
                updateConfigFromSettings = function() end,
                imageStyleItems = function()
                    return { { text = "Ink drawing", checked_func = function() return true end, callback = function() end } }
                end,
                showQuickSettingsPopup = function() lists = lists + 1 end,
            }
            local function rowsBy(spec, rebuild)
                local ids, by = {}, {}
                for _idx, r in ipairs(ImageOptions.rows(plugin, spec, rebuild or function() end)) do
                    ids[#ids + 1] = r.id
                    by[r.id] = r
                end
                return table.concat(ids, ","), by
            end
            withBookFiles(1, function(book)
                withApikeys({ openai = "sk-real-key" }, function()
                    local styles = {}
                    withBookStyles(styles, function()
                        local BookSettings = require("koassistant.books.book_settings")
                        local real, opened, rebuilt = BookSettings.showImageStylePicker, nil, 0
                        local real_layout, opened_layout = BookSettings.showImageLayoutPicker, nil
                        BookSettings.showImageStylePicker = function(o) opened = o end
                        BookSettings.showImageLayoutPicker = function(o) opened_layout = o end
                        local ok, err = pcall(function()
                            -- a picture without a book: the two settings' own lists
                            local ids, by = rowsBy({ writer = true, note = true, state = {} })
                            TestRunner:assertEquals(ids, "picture,prompt,style,look,drawn")
                            TestRunner:assertEquals(by.style.items[1].text, "Style: Ink drawing ▾")
                            TestRunner:assertEquals(by.style.items[2].text, "Layout: One scene ▾")
                            by.style.items[1].callback()
                            TestRunner:assertEquals(lists, 1, "the setting's list")
                            by.style.items[2].callback()
                            TestRunner:assertEquals(lists, 2, "the Layout setting's list")
                            TestRunner:assert(opened == nil and opened_layout == nil)
                            -- a book that follows the two settings: the same rows, the same words
                            ids, by = rowsBy({ writer = true, note = true, state = {}, book = book, ui = "the ui" },
                                function() rebuilt = rebuilt + 1 end)
                            TestRunner:assertEquals(ids, "picture,prompt,style,look,drawn", "no row more for a book")
                            TestRunner:assertEquals(by.style.items[1].text, "Style: Ink drawing ▾")
                            TestRunner:assertEquals(by.style.items[2].text, "Layout: One scene ▾")
                            TestRunner:assert(by.style.items[1].enabled ~= false and by.style.items[2].enabled ~= false,
                                "never grayed")
                            -- each button opens the list every per-book setting has; closing it rebuilds the popup
                            by.style.items[1].callback()
                            TestRunner:assertEquals(lists, 2, "not the setting's own list")
                            TestRunner:assertEquals(opened.document_path, book)
                            TestRunner:assertEquals(opened.ui, "the ui")
                            TestRunner:assertEquals(opened.plugin, plugin)
                            TestRunner:assertEquals(opened.target_override, nil,
                                "the engine picks the tab: Global until the book has a style of its own")
                            opened.on_close()
                            TestRunner:assertEquals(rebuilt, 1)
                            by.style.items[2].callback()
                            TestRunner:assertEquals(lists, 2, "nor the Layout setting's")
                            TestRunner:assertEquals(opened_layout.document_path, book)
                            TestRunner:assertEquals(opened_layout.ui, "the ui")
                            TestRunner:assertEquals(opened_layout.plugin, plugin)
                            opened_layout.on_close()
                            TestRunner:assertEquals(rebuilt, 2)
                            -- a book with a listed style of its own
                            styles[book] = { "woodcut" }
                            ids, by = rowsBy({ writer = true, note = true, state = {}, book = book })
                            TestRunner:assertEquals(by.style.items[1].text, "Style: Woodcut (book) ▾")
                            TestRunner:assert(by.style.items[1].enabled ~= false)
                            TestRunner:assertEquals(by.style.items[2].text, "Layout: One scene ▾", "the layout still follows")
                            -- with a layout of its own, the look following the setting
                            styles[book] = { layout = "map" }
                            ids, by = rowsBy({ writer = true, note = true, state = {}, book = book })
                            TestRunner:assertEquals(by.style.items[1].text, "Style: Ink drawing ▾")
                            TestRunner:assertEquals(by.style.items[2].text, "Layout: Map or diagram (book) ▾")
                            -- a book that says One scene under another Layout setting is marked too
                            features.image_gen_layout = "storyboard"
                            styles[book] = { layout = "scene" }
                            ids, by = rowsBy({ writer = true, note = true, state = {}, book = book })
                            TestRunner:assertEquals(by.style.items[2].text, "Layout: One scene (book) ▾")
                            styles[book] = nil
                            ids, by = rowsBy({ writer = true, note = true, state = {}, book = book })
                            TestRunner:assertEquals(by.style.items[2].text, "Layout: Storyboard ▾")
                            features.image_gen_layout = nil
                            -- with words of its own: their start, still marked
                            styles[book] = { "custom", "a 1970s science-fiction paperback painting, airbrushed" }
                            ids, by = rowsBy({ writer = true, note = true, state = {}, book = book })
                            TestRunner:assertEquals(by.style.items[1].text, "Style: a 1970s scien… (book) ▾")
                            -- a gallery picture's popup: the same two buttons, cut the same way
                            ids, by = rowsBy({ state = {}, book = book })
                            TestRunner:assertEquals(ids, "style,look,drawn")
                            TestRunner:assertEquals(by.style.items[1].text, "Style: a 1970s scien… (book) ▾")
                            TestRunner:assertEquals(by.style.items[2].text, "Layout: One scene ▾")
                            -- a gallery picture whose book is gone: the two settings, and their lists
                            opened, opened_layout = nil, nil
                            styles[book .. ".gone"] = { "woodcut", layout = "map" }
                            ids, by = rowsBy({ state = {}, book = book .. ".gone" })
                            TestRunner:assertEquals(ids, "style,look,drawn")
                            TestRunner:assertEquals(by.style.items[1].text, "Style: Ink drawing ▾")
                            TestRunner:assertEquals(by.style.items[2].text, "Layout: One scene ▾")
                            by.style.items[1].callback()
                            by.style.items[2].callback()
                            TestRunner:assertEquals(lists, 4)
                            TestRunner:assert(opened == nil and opened_layout == nil,
                                "no picker that would write beside a file that is gone")
                        end)
                        BookSettings.showImageStylePicker, BookSettings.showImageLayoutPicker = real, real_layout
                        if not ok then error(err, 0) end
                    end)
                end)
            end)
        end)
        TestRunner:test("askStyle: one box for the Style's Custom…, for all books, a book or a group", function()
            local ID = package.loaded["ui/widget/inputdialog"]
            local real_new, box = ID.new, nil
            ID.new = function(_self, o)
                o.typed = o.input
                function o:getInputText() return self.typed end
                function o:onShowKeyboard() end
                box = o
                return o
            end
            local ok, err = pcall(function()
                local saved, cancelled = nil, 0
                local function ask(scope, current)
                    ImageOptions.askStyle({ scope = scope, current = current,
                        on_save = function(text) saved = text end,
                        on_cancel = function() cancelled = cancelled + 1 end })
                end
                ask(nil, "a poster")
                TestRunner:assertEquals(box.title, "Custom style")
                TestRunner:assertEquals(box.input, "a poster", "it opens with the words in use")
                box.typed = "  a 1920s\ntravel   poster "
                box.buttons[1][2].callback()
                TestRunner:assertEquals(saved, "a 1920s travel poster", "one line, trimmed")
                ask("book")
                TestRunner:assertEquals(box.title, "Custom style (this book)")
                TestRunner:assertEquals(box.input, "")
                box.buttons[1][1].callback()
                TestRunner:assertEquals(cancelled, 1, "Cancel")
                ask("group")
                TestRunner:assertEquals(box.title, "Custom style (this group)")
                box.typed = "   "
                saved = nil
                box.buttons[1][2].callback()
                TestRunner:assertEquals(saved, nil, "an empty box saves nothing")
                TestRunner:assertEquals(cancelled, 2, "and counts as a Cancel")
            end)
            ID.new = real_new
            if not ok then error(err, 0) end
        end)
    end

    print("  [Replicate: an image provider only]")
    local ReplicateModels = require("koassistant.images.replicate_models")
    local R8 = "r8_real_token"
    -- the shape of a link Replicate answered with on 2026-12-06: a presigned
    -- Cloudflare R2 address whose query is its signature (%2F and all)
    local R2_LINK = "https://ai-gateway-outputs.0123456789abcdef0123456789abcdef.r2.cloudflarestorage.com"
        .. "/provider-outputs/6f1c2a4e-9b7d-4c3e-8a21-5d0e7f9b1c23/0b8e3d7a-2f4c-4e1b-9a6d-7c5e2b1f8d04-out-0.png"
        .. "?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential=0a1b2c3d4e5f60718293a4b5c6d7e8f9%2F20261206%2Fauto"
        .. "%2Fs3%2Faws4_request&X-Amz-Date=20261206T134512Z&X-Amz-Expires=3600"
        .. "&X-Amz-Signature=9f8e7d6c5b4a39281706f5e4d3c2b1a09f8e7d6c5b4a39281706f5e4d3c2b1a0&X-Amz-SignedHeaders=host"
        .. "&x-id=GetObject"
    -- a prediction as Replicate answers it (the fields this code reads)
    local function prediction(status, extra)
        local p = { id = "abc123", status = status, error = require("json").null }
        for k, v in pairs(extra or {}) do p[k] = v end
        return require("json").encode(p)
    end
    -- KOReader's json gives JSON null as a truthy value; dkjson does so when asked
    local function withNullSentinel(fn)
        local J = require("json")
        local real = J.decode
        J.decode = function(s, pos) return real(s, pos, J.null) end
        local ok, err = pcall(fn)
        J.decode = real
        if not ok then error(err, 0) end
    end
    TestRunner:test("Replicate's list: short, plain data, the default first", function()
        local ids = ModelLists.getImageModels("replicate")
        TestRunner:assert(#ids >= 4 and #ids <= 9, "four to nine models")
        TestRunner:assertEquals(ModelLists.getDefaultImageModel("replicate"), "black-forest-labs/flux-schnell")
        for i, m in ipairs(ReplicateModels) do
            TestRunner:assertEquals(ids[i], m.id, "the list is the data module's, in its order")
            TestRunner:assert(ImageGenerator.replicateModelId(m.id), m.id .. " is owner/name")
            TestRunner:assert(type(m.name) == "string" and m.name ~= "", m.id .. " has a name")
            TestRunner:assert((type(m.ratios) == "table" and #m.ratios > 0) ~= (type(m.area) == "table"),
                m.id .. " has ratios, or an area for its width and height, never both")
            for _j, ratio in ipairs(m.ratios or {}) do
                TestRunner:assert(ratio:match("^%d+%.?%d*:%d+%.?%d*$"), m.id .. ": " .. ratio .. " is a ratio")
            end
            for _j, setting in ipairs(m.area and { "draft", "standard", "best" } or {}) do
                TestRunner:assert(type(m.area[setting]) == "number", m.id .. " has an area for every Detail")
                TestRunner:assert(m.longest * m.longest >= m.area[setting], m.id .. ": a square of it fits")
            end
            for _j, setting in ipairs({ "draft", "standard", "best" }) do
                TestRunner:assert(m.detail == nil or type(m.detail[setting]) == "table", m.id .. " maps every Detail")
            end
            TestRunner:assertEquals(ImageGenerator.replicateModel(m.id), m)
        end
        TestRunner:assertEquals(ImageGenerator.replicateModel("google/imagen-4-ultra"), nil, "gone from Replicate: not listed")
    end)
    TestRunner:test("A listed Replicate model is named by its name, every other model by its ID (B884)", function()
        TestRunner:assertEquals(ImageGenerator.modelName("replicate", "black-forest-labs/flux-schnell"), "FLUX Schnell")
        TestRunner:assertEquals(ImageGenerator.modelName("replicate", "prunaai/p-image"), "prunaai/p-image",
            "a typed model ID stays as typed")
        TestRunner:assertEquals(ImageGenerator.modelName("openrouter", "black-forest-labs/flux-3-1-image"),
            "black-forest-labs/flux-3-1-image", "only Replicate's list has names")
        TestRunner:assertEquals(ImageGenerator.modelName("replicate", nil), nil)
    end)
    TestRunner:test("Replicate is no chat provider: not among the providers, the wizard's keys or Follow main provider", function()
        for _idx, p in ipairs(ModelLists.getAllProviders()) do
            TestRunner:assert(p ~= "replicate" and p ~= "_image_only", p .. " leaked into getAllProviders")
        end
        TestRunner:assertEquals(ModelLists.isImageOnly("replicate"), true)
        TestRunner:assertEquals(ModelLists.isImageOnly("openrouter"), false)
        TestRunner:assertEquals(table.concat(ModelLists.getImageOnlyProviders(), ","), "replicate")
        local SetupWizard = require("koassistant.ui.setup_wizard")
        local function placeholder(k) return k:find("YOUR_", 1, true) ~= nil end
        TestRunner:assertEquals(#SetupWizard.keyedProviders({ replicate = R8 }, { replicate = R8 }, false, placeholder), 0,
            "a Replicate token connects no chat provider")
        TestRunner:assertEquals(table.concat(SetupWizard.keyedProviders({ replicate = R8, gemini = "gm" }, nil, false,
            placeholder), ","), "gemini")
        withApikeys({ replicate = R8 }, function()
            local settings = mockSettings({})
            local p, reason = ImageGenerator.effectiveProvider({}, "anthropic", settings)
            TestRunner:assertEquals(p, nil, "Follow main provider never lands on Replicate")
            TestRunner:assertEquals(reason, "no_endpoint")
        end)
    end)
    TestRunner:test("Replicate draws when picked and keyed; its token is read like the others'", function()
        withApikeys({}, function()
            local p, reason = ImageGenerator.effectiveProvider({ image_gen_provider = "replicate" }, "anthropic", mockSettings({}))
            TestRunner:assertEquals(p, nil)
            TestRunner:assertEquals(reason, "no_key")
            TestRunner:assertEquals(#ImageGenerator.keyedProviders(mockSettings({})), 0)
            local gui = mockSettings({ api_keys = { replicate = R8 } })
            TestRunner:assertEquals(ImageGenerator.effectiveProvider({ image_gen_provider = "replicate" }, "anthropic", gui),
                "replicate", "a key entered in Settings")
        end)
        withApikeys({ replicate = R8, gemini = "gm-real-key" }, function()
            local settings = mockSettings({})
            TestRunner:assertEquals(ImageGenerator.effectiveProvider({ image_gen_provider = "replicate" }, "anthropic", settings),
                "replicate", "a key in apikeys.lua")
            TestRunner:assertEquals(table.concat(ImageGenerator.keyedProviders(settings), ","), "gemini,replicate",
                "offered by the first tap's question, last in the settings' order")
            TestRunner:assertEquals(ImageGenerator.providerName("replicate"), "Replicate")
        end)
        withApikeys({ replicate = "YOUR_REPLICATE_API_KEY" }, function()
            TestRunner:assertEquals(#ImageGenerator.keyedProviders(mockSettings({})), 0, "the sample's placeholder is no key")
        end)
    end)
    TestRunner:test("Replicate: the request per listed model, its headers, Shape and Detail", function()
        local function req(model, features, screen)
            return ImageGenerator.buildRequest("replicate", model, "p", features or {}, screen or SCREEN)
        end
        local r = req("black-forest-labs/flux-schnell")
        TestRunner:assertEquals(r.url, "https://api.replicate.com/v1/models/black-forest-labs/flux-schnell/predictions")
        TestRunner:assertEquals(r.key_header, "Authorization")
        TestRunner:assertEquals(r.headers.Prefer, "wait=60")
        TestRunner:assertEquals(r.headers["Cancel-After"], "180s", "Replicate ends it when the wait here would")
        TestRunner:assertEquals(r.body.input.prompt, "p")
        TestRunner:assertEquals(r.body.input.aspect_ratio, "3:4", "Fit my screen: the nearest it takes")
        TestRunner:assertEquals(r.body.input.output_format, "png")
        TestRunner:assertEquals(r.body.input.num_outputs, 1, "one picture")
        TestRunner:assertEquals(r.body.input.disable_safety_checker, true,
            "the Content Filter setting as shipped (least strict): its safety checker off")
        TestRunner:assertEquals(r.body.prompt, nil, "everything goes under input")
        local count = 0
        for _k in pairs(req("black-forest-labs/flux-schnell", { image_gen_detail = "best" }).body.input) do count = count + 1 end
        TestRunner:assertEquals(count, 5, "Schnell: the prompt, the ratio, the format, one picture, the checker off; no Detail")
        TestRunner:assertEquals(ImageGenerator.pictureFacts("replicate", "black-forest-labs/flux-schnell").detail, false)
        -- Detail as each entry maps it
        local function input(model, detail, shape, screen)
            return req(model, { image_gen_detail = detail, image_gen_shape = shape }, screen).body.input
        end
        TestRunner:assertEquals(input("google/nano-banana-2.1", "draft").resolution, "1K")
        TestRunner:assertEquals(input("google/nano-banana-2.1", "standard").resolution, "1K")
        TestRunner:assertEquals(input("google/nano-banana-2.1", "best").resolution, "2K")
        TestRunner:assertEquals(input("google/nano-banana-2.1", "bogus").resolution, "1K", "an unknown value reads as Draft")
        TestRunner:assertEquals(input("google/nano-banana-2.1", nil, nil, { w = 400, h = 3200 }).aspect_ratio, "1:8",
            "a very tall screen: its tallest")
        TestRunner:assertEquals(input("black-forest-labs/flux-2-pro", "draft").resolution, "1 MP")
        TestRunner:assertEquals(input("black-forest-labs/flux-2-pro", "best").resolution, "2 MP")
        TestRunner:assertEquals(input("black-forest-labs/flux-2-pro", nil, nil, { w = 1000, h = 1250 }).aspect_ratio, "4:5")
        TestRunner:assertEquals(input("bytedance/seedream-5-lite", "draft").size, "2K")
        TestRunner:assertEquals(input("bytedance/seedream-5-lite", "best").size, "3K")
        TestRunner:assertEquals(input("bytedance/seedream-5-lite").max_images, 1, "one picture")
        TestRunner:assertEquals(input("bytedance/seedream-5-lite").output_format, "png")
        local flare = "openai/gpt-image-2.6-flare"
        TestRunner:assertEquals(input(flare, "draft").quality, "low")
        TestRunner:assertEquals(input(flare, "standard").quality, "medium")
        TestRunner:assertEquals(input(flare, "best").quality, "high")
        TestRunner:assertEquals(input(flare).number_of_images, 1)
        TestRunner:assertEquals(input(flare).output_format, "png")
        TestRunner:assertEquals(input(flare, nil, "landscape").aspect_ratio, "3:2", "a ratio, never one of its exact sizes")
        TestRunner:assertEquals(ImageGenerator.pictureFacts("replicate", flare).detail, true)
        local qwen = input("alibaba/qwen-image-3-pro", "best", "square")
        TestRunner:assertEquals(qwen.aspect_ratio, "1:1")
        TestRunner:assertEquals(qwen.output_format, nil, "Qwen: it takes no format")
        TestRunner:assertEquals(input("alibaba/qwen-image-3-pro", nil, nil, { w = 2000, h = 1000 }).aspect_ratio, "2:1")
        local seedream = input("bytedance/seedream-4.5", "best")
        TestRunner:assertEquals(seedream.size, "2K", "one size: its next, 4K, is more than an e-reader shows")
        TestRunner:assertEquals(seedream.max_images, 1, "one picture")
        TestRunner:assertEquals(seedream.aspect_ratio, "3:4")
        TestRunner:assertEquals(seedream.output_format, nil, "Seedream 4.5: it takes no format")
        TestRunner:assertEquals(ImageGenerator.pictureFacts("replicate", "bytedance/seedream-4.5").detail, false)
        TestRunner:assertEquals(input("google/nano-banana-2.1", nil, "auto").aspect_ratio, nil, "Let the model choose: none")
        -- the entry's tables are copied, never changed by a request
        input("google/nano-banana-2.1").output_format = "jpg"
        input("google/nano-banana-2.1", "best").resolution = "4K"
        TestRunner:assertEquals(ImageGenerator.replicateModel("google/nano-banana-2.1").input.output_format, "png")
        TestRunner:assertEquals(ImageGenerator.replicateModel("google/nano-banana-2.1").detail.best.resolution, "2K")
    end)
    TestRunner:test("Replicate: a model that takes a width and a height gets the shape itself, by its price steps", function()
        local zimage = "prunaai/z-image-turbo"
        local function input(detail, shape, screen)
            return ImageGenerator.buildRequest("replicate", zimage, "p",
                { image_gen_detail = detail, image_gen_shape = shape }, screen or SCREEN).body.input
        end
        local function size(...)
            local i = input(...)
            return string.format("%dx%d", i.width, i.height)
        end
        TestRunner:assertEquals(size(), "864x1152", "Fit my screen at Draft: the screen's own proportions")
        TestRunner:assertEquals(size("standard"), "864x1152")
        TestRunner:assertEquals(size("best"), "1216x1616", "Best: twice the pixels")
        TestRunner:assertEquals(size(nil, nil, { w = 1680, h = 1264 }), "1152x864", "the reader held sideways")
        TestRunner:assertEquals(size(nil, "portrait"), "816x1216")
        TestRunner:assertEquals(size(nil, "landscape"), "1216x816")
        TestRunner:assertEquals(size(nil, "square"), "992x992")
        TestRunner:assertEquals(size(nil, "auto"), "992x992", "Let the model choose: a square, as it draws by itself")
        TestRunner:assertEquals(size("best", nil, { w = 1080, h = 2400 }), "944x2048", "a long phone: no side over the model's most")
        TestRunner:assertEquals(input().aspect_ratio, nil, "a field the model ignores is not sent")
        local count = 0
        for _k in pairs(input()) do count = count + 1 end
        TestRunner:assertEquals(count, 5, "the prompt, the two sides, the format, the filter")
        TestRunner:assertEquals(ImageGenerator.pictureFacts("replicate", zimage).detail, true)
        -- whatever the screen: billed by the pixel, so never over a step (a
        -- million, two million), never far under it, in sizes the model takes
        for _idx, screen in ipairs({ { w = 600, h = 800 }, { w = 758, h = 1024 }, { w = 1072, h = 1448 },
                { w = 1264, h = 1680 }, { w = 1404, h = 1872 }, { w = 1860, h = 2480 }, { w = 824, h = 1648 },
                { w = 1080, h = 2400 }, { w = 2400, h = 1080 }, { w = 400, h = 3200 } }) do
            for detail, most in pairs({ draft = 1000000, standard = 1000000, best = 2000000 }) do
                local i = input(detail, nil, screen)
                local what = string.format("%dx%d at %s: %dx%d", screen.w, screen.h, detail, i.width, i.height)
                TestRunner:assert(i.width * i.height <= most, what .. " is under its price step")
                TestRunner:assert(i.width % 16 == 0 and i.height % 16 == 0, what .. " is in steps of 16")
                TestRunner:assert(math.min(i.width, i.height) >= 64 and math.max(i.width, i.height) <= 2048,
                    what .. " is in the model's range")
                if screen.h / screen.w <= 2 and screen.w / screen.h <= 2 then
                    TestRunner:assert(i.width * i.height > most * 0.95, what .. " uses what is paid for")
                    TestRunner:assert(math.abs(i.width / i.height / (screen.w / screen.h) - 1) < 0.025,
                        what .. " has the screen's proportions")
                end
            end
        end
    end)
    TestRunner:test("Content Filter (B879): each provider is asked for its least strict filter, or for nothing", function()
        local Constants = require("koassistant.core.constants")
        TestRunner:assertEquals(Constants.leastStrictFilter(nil), true, "as shipped")
        TestRunner:assertEquals(Constants.leastStrictFilter({}), true)
        TestRunner:assertEquals(Constants.leastStrictFilter({ gemini_safety = "relaxed" }), true)
        TestRunner:assertEquals(Constants.leastStrictFilter({ gemini_safety = "google" }), false, "Provider default")
        local own = { gemini_safety = "google" }
        local function body(provider, model, features)
            return ImageGenerator.buildRequest(provider, model, "p", features or {}, SCREEN).body
        end
        -- OpenAI: its own field, on every listed model
        for _idx, model in ipairs(require("koassistant.request.model_lists").getImageModels("openai")) do
            TestRunner:assertEquals(body("openai", model).moderation, "low", model)
            TestRunner:assertEquals(body("openai", model, own).moderation, nil, model .. ", Provider default: nothing sent")
        end
        -- Replicate: what each listed model's own inputs offer
        local loosest = {
            ["black-forest-labs/flux-schnell"] = { "disable_safety_checker", true },
            ["prunaai/z-image-turbo"] = { "enable_safety_filter", false },
            ["bytedance/seedream-4.5"] = { "disable_safety_checker", true },
            ["black-forest-labs/flux-3.1-image"] = { "safety_tolerance", 4 },
            ["black-forest-labs/flux-2-pro"] = { "safety_tolerance", 5 },
            ["openai/gpt-image-2.6-flare"] = { "moderation", "low" },
        }
        local FILTER_INPUTS = { "disable_safety_checker", "enable_safety_filter", "safety_tolerance", "moderation" }
        for _idx, m in ipairs(ReplicateModels) do
            local input, plain = body("replicate", m.id).input, body("replicate", m.id, own).input
            local want = loosest[m.id]
            for _j, name in ipairs(FILTER_INPUTS) do
                local value
                if want and want[1] == name then value = want[2] end
                TestRunner:assertEquals(input[name], value, m.id .. " " .. name)
                TestRunner:assertEquals(plain[name], nil, m.id .. " " .. name .. ", Provider default: nothing sent")
            end
            -- nothing else differs between the two choices
            local extra = 0
            for k in pairs(input) do
                if plain[k] == nil then extra = extra + 1 else TestRunner:assertEquals(input[k], plain[k], m.id .. " " .. k) end
            end
            TestRunner:assertEquals(extra, want and 1 or 0, m.id .. ": one filter input, or none")
        end
        -- a model nobody listed: nothing is known of its inputs
        local typed = body("replicate", "prunaai/p-image").input
        for _j, name in ipairs(FILTER_INPUTS) do TestRunner:assertEquals(typed[name], nil, "a typed model: " .. name) end
        -- the entry's table is copied, never changed by a request
        body("replicate", "black-forest-labs/flux-2-pro").input.safety_tolerance = 1
        TestRunner:assertEquals(ImageGenerator.replicateModel("black-forest-labs/flux-2-pro").loosest.safety_tolerance, 5)
        -- Gemini: its filter categories, as its chat requests carry them
        TestRunner:assertEquals(#body("gemini", "gemini-nano-banana-3").safetySettings, 4)
        TestRunner:assertEquals(body("gemini", "gemini-nano-banana-3", own).safetySettings, nil)
        -- xAI and OpenRouter document no such field; a server the reader named is sent none
        for _j, name in ipairs(FILTER_INPUTS) do
            TestRunner:assertEquals(body("xai", "grok-imagine-image")[name], nil, "xAI " .. name)
            TestRunner:assertEquals(body("openrouter", "openai/gpt-image-2.6-flare")[name], nil, "OpenRouter " .. name)
        end
        local open = { custom_providers = { { id = "custom_draw", name = "Draw",
            base_url = "http://192.168.1.5:8080/v1/chat/completions" } }, image_gen_provider = "custom_draw" }
        local served = ImageGenerator.buildRequest("custom_draw", nil, "p", open, SCREEN)
        TestRunner:assert(served ~= nil, "the reader's own server builds a request")
        TestRunner:assertEquals(served.body.moderation, nil, "nothing is known of a server the reader named")
    end)
    TestRunner:test("Replicate: a typed model gets the prompt and a conservative ratio; a bad ID builds nothing", function()
        local r = ImageGenerator.buildRequest("replicate", "prunaai/p-image", "p", { image_gen_detail = "best" }, SCREEN)
        TestRunner:assertEquals(r.url, "https://api.replicate.com/v1/models/prunaai/p-image/predictions")
        local count = 0
        for _k in pairs(r.body.input) do count = count + 1 end
        TestRunner:assertEquals(count, 2, "the prompt and the ratio, nothing else")
        TestRunner:assertEquals(r.body.input.aspect_ratio, "3:4")
        TestRunner:assertEquals(ImageGenerator.buildRequest("replicate", "a/b", "p", {}, { w = 400, h = 3200 }).body.input.aspect_ratio,
            "9:16", "the tallest of the conservative ratios")
        TestRunner:assertEquals(ImageGenerator.pictureFacts("replicate", "a/b").detail, false, "Detail is grayed for it")
        for _idx, bad in ipairs({ "flux", "a/b/c", "../x", "a/../b", "owner/name?x=1", "owner/ name", "/name", "owner/",
                "https://evil.example/x", "" }) do
            TestRunner:assertEquals(ImageGenerator.buildRequest("replicate", bad, "p", {}, SCREEN), nil, bad)
            TestRunner:assertEquals(ImageGenerator.replicateModelId(bad), false, bad)
        end
        TestRunner:assertEquals(ImageGenerator.replicateModelId(nil), false)
        TestRunner:assertEquals(ImageGenerator.replicateModelId("ideogram-ai/ideogram-4.6"), true)
        TestRunner:assertEquals(ModelLists.resolveImageModel("replicate", "a/b"), "a/b", "a typed pick goes out as typed")
    end)
    TestRunner:test("followPrediction: finished at once, then followed to succeeded, failed or canceled", function()
        local clock, slept, gets
        local function run(code, body, answers)
            clock, slept, gets = 1000, {}, {}
            return ImageGenerator.followPrediction(code, body, function(id)
                gets[#gets + 1] = id
                local a = answers[#gets]
                return a[1], a[2]
            end, { started = 1000, now = function() return clock end,
                sleep = function(s) slept[#slept + 1] = s; clock = clock + s end })
        end
        local done = prediction("succeeded", { output = "https://replicate.delivery/a.png" })
        local code, body = run(201, done, {})
        TestRunner:assertEquals(code, 200, "a 201 (finished within the wait) is the answer, as a 200 for the parent")
        TestRunner:assertEquals(body, done)
        TestRunner:assertEquals(#gets, 0, "nothing more to fetch")
        code, body = run(200, prediction("starting"), { { 200, done } })
        TestRunner:assertEquals(body, done, "any 2xx is a start, and followed")
        code, body = run(202, prediction("starting", { output = require("json").null }), {
            { 200, prediction("starting") }, { 200, done } })
        TestRunner:assertEquals(code, 200, "a 202 (still starting) is followed")
        TestRunner:assertEquals(body, done)
        TestRunner:assertEquals(#gets, 2)
        code, body = run(202, prediction("starting"), {
            { 200, prediction("processing") }, { 200, done } })
        TestRunner:assertEquals(code, 200)
        TestRunner:assertEquals(body, done)
        TestRunner:assertEquals(table.concat(gets, ","), "abc123,abc123", "the prediction's own id")
        TestRunner:assertEquals(table.concat(slept, ","), "2,2", "a look every two seconds")
        for _idx, final in ipairs({ "failed", "canceled" }) do
            local last = prediction(final)
            code, body = run(201, prediction("processing"), { { 200, last } })
            TestRunner:assertEquals(code, 200, final)
            TestRunner:assertEquals(body, last, final .. ": handed on for the reader")
        end
        code, body = run(422, '{"detail":"Input validation failed"}', {})
        TestRunner:assertEquals(code, 422, "a refused start goes on as it came")
        TestRunner:assertEquals(#gets, 0)
        code, body = run(201, '{"status":"starting","id":"../../x"}', {})
        TestRunner:assertEquals(code, 200, "an id that cannot go into the address: no look")
        TestRunner:assertEquals(#gets, 0)
        code, body = run(nil, "timeout", {})
        TestRunner:assertEquals(code, nil, "a lost connection on the start goes on as it came")
    end)
    TestRunner:test("followPrediction: the limit, and looks that fail", function()
        local clock, gets
        local function run(answer)
            clock, gets = 1000, 0
            return ImageGenerator.followPrediction(201, prediction("starting"), function()
                gets = gets + 1
                -- a broken limit fails here instead of looping for ever
                if gets > 1000 then error("the prediction was never given up") end
                return answer(gets)
            end, { started = 1000, now = function() return clock end,
                sleep = function(s) clock = clock + s end })
        end
        local code, body = run(function() return 200, prediction("processing") end)
        TestRunner:assertEquals(code, 200)
        TestRunner:assert(body:find('"processing"', 1, true), "the prediction as it last stood")
        TestRunner:assert(clock - 1000 <= 180, "given up within the limit: " .. (clock - 1000))
        TestRunner:assertEquals(gets, 90, "a look every two seconds for three minutes")
        -- a lost connection, a throttle and a server's fault are looked past
        local done = prediction("succeeded", { output = { "https://replicate.delivery/a.png" } })
        code, body = run(function(n)
            if n == 1 then return nil, "timeout" end
            if n == 2 then return 429, '{"detail":"Request was throttled. Expected available in 1 second."}' end
            if n == 3 then return 503, "unavailable" end
            return 200, done
        end)
        TestRunner:assertEquals(code, 200)
        TestRunner:assertEquals(body, done)
        -- a refusal of the look ends it
        code, body = run(function() return 401, '{"detail":"Invalid token"}' end)
        TestRunner:assertEquals(code, 401)
        TestRunner:assertEquals(gets, 1)
        -- looks that fail until the limit: the failure is what is said
        code, body = run(function() return nil, "network unreachable" end)
        TestRunner:assertEquals(code, nil)
        TestRunner:assertEquals(body, "network unreachable")
    end)
    TestRunner:test("Replicate's answer: the first picture's https link, wherever it is, or why there is none", function()
        local function parse(status, extra)
            return ImageGenerator.parseResponse("replicate", prediction(status, extra))
        end
        local r = parse("succeeded", { output = "https://replicate.delivery/xezq/out.png" })
        TestRunner:assertEquals(r.url, "https://replicate.delivery/xezq/out.png")
        r = parse("succeeded", { output = { "https://pbxt.replicate.delivery/a.png", "https://replicate.delivery/b.png" } })
        TestRunner:assertEquals(r.url, "https://pbxt.replicate.delivery/a.png", "an array: the first")
        local none, msg = parse("succeeded", { output = {} })
        TestRunner:assertEquals(none, nil)
        TestRunner:assert(msg:find("without a picture", 1, true), msg)
        -- the host cannot be named in advance (2026-12-06: the same model
        -- answered from replicate.delivery and from a presigned R2 link)
        r = parse("succeeded", { output = { R2_LINK } })
        TestRunner:assertEquals(r and r.url, R2_LINK, "a presigned link on another host, its query untouched")
        TestRunner:assert(#R2_LINK > 450, "as long as the live one")
        for _idx, link in ipairs({ "http://replicate.delivery/a.png", "http://cdn.example.net/out.png",
                "https://user@replicate.delivery/a.png", "https://user:pw@cdn.example.net/a.png",
                "https://replicate.delivery?@evil.example/a.png", "https://replicate.delivery /a.png",
                "https://replicate.delivery/a.png\n", "https://replicate.delivery/a\0.png", "https://replicate.delivery\\@evil.example/a.png",
                "https:///a.png", "https://", "//replicate.delivery/a.png", "replicate.delivery/a.png",
                "file:///etc/passwd", "ftp://replicate.delivery/a.png", "HTTPS://replicate.delivery/a.png",
                "data:image/png;base64,iVBORw0KGgo=" }) do
            none, msg = parse("succeeded", { output = link })
            TestRunner:assertEquals(none, nil, link)
            TestRunner:assert(msg:find("not a plain https address", 1, true), link .. ": " .. tostring(msg))
            TestRunner:assert(not msg:find(link, 1, true), "the link is not shown")
        end
        TestRunner:assertEquals(ImageGenerator.replicateOutputLink("https://Replicate.Delivery:443/a.png"), true,
            "the host in any case, with https's own port")
        TestRunner:assertEquals(ImageGenerator.replicateOutputLink("https://[2001:db8::1]/a.png"), true)
        TestRunner:assertEquals(ImageGenerator.replicateOutputLink(nil), false)
        TestRunner:assertEquals(ImageGenerator.replicateOutputLink({}), false)
        -- a failed prediction: the model's sentence and the id
        none, msg = parse("failed", { error = "CUDA out of memory" })
        TestRunner:assertEquals(none, nil)
        TestRunner:assert(msg:find("did not draw the picture", 1, true) and msg:find("CUDA out of memory", 1, true)
            and msg:find("abc123", 1, true), msg)
        local _n, _m, refused = parse("failed", { error = "CUDA out of memory" })
        TestRunner:assertEquals(refused, nil, "an error is no refusal")
        _n, msg, refused = parse("failed", { error = "Your request was rejected by the safety system." })
        TestRunner:assertEquals(refused, "picture", "the safety check's refusal, in the other providers' words")
        _n, msg = parse("failed", { error = string.rep("x", 500) })
        TestRunner:assert(#msg < 500, "a long sentence is cut")
        _n, msg = parse("canceled")
        TestRunner:assert(msg:find("canceled", 1, true), msg)
        _n, msg = parse("processing")
        TestRunner:assert(msg:find("within 3 minutes", 1, true), msg)
        _n, msg = ImageGenerator.parseResponse("replicate", '{"detail":"Not found"}')
        TestRunner:assert(msg:find("without a prediction", 1, true), msg)
    end)
    TestRunner:test("Replicate's answer with JSON nulls read as KOReader reads them", function()
        withNullSentinel(function()
            TestRunner:assert(require("json").decode('{"a":null}').a ~= nil, "the sentinel is in place")
            local r = ImageGenerator.parseResponse("replicate",
                '{"id":"abc123","status":"succeeded","error":null,"logs":null,"output":"https://replicate.delivery/a.png"}')
            TestRunner:assertEquals(r and r.url, "https://replicate.delivery/a.png", "a null error is no error")
            local none, msg = ImageGenerator.parseResponse("replicate", '{"id":"abc123","status":"succeeded","error":null,"output":null}')
            TestRunner:assertEquals(none, nil)
            TestRunner:assert(msg:find("without a picture", 1, true), msg)
            local _n, failed, refused = ImageGenerator.parseResponse("replicate",
                '{"id":null,"status":"failed","error":null,"output":null}')
            TestRunner:assert(failed:find("did not draw the picture", 1, true) and not failed:find("Prediction:", 1, true), failed)
            TestRunner:assertEquals(refused, nil)
            local _x, odd = ImageGenerator.parseResponse("replicate", '{"id":"abc123","status":null}')
            TestRunner:assert(odd:find("without a prediction", 1, true), odd)
            local code = ImageGenerator.followPrediction(201, '{"id":null,"status":"starting"}', function()
                error("no look without an id")
            end, { started = 0, now = function() return 0 end, sleep = function() end })
            TestRunner:assertEquals(code, 200)
        end)
    end)
    TestRunner:test("Replicate's failures: what each status most likely means", function()
        TestRunner:assert(ImageGenerator.replicateHint(401):find("API token", 1, true))
        TestRunner:assertEquals(ImageGenerator.replicateHint("402"), "", "not seen: Replicate's own sentence stands alone")
        TestRunner:assert(ImageGenerator.replicateHint(500):find("Let the model choose", 1, true))
        TestRunner:assertEquals(ImageGenerator.replicateHint(422), "", "not seen: nothing guessed")
        TestRunner:assertEquals(ImageGenerator.replicateHint(429), "", "its sentence says it already")
        TestRunner:assert(ImageGenerator.replicateHint("404"):find("model ID", 1, true))
        TestRunner:assertEquals(ImageGenerator.replicateHint(503), "")
        TestRunner:assertEquals(ImageGenerator.replicateHint(nil), "")
        TestRunner:assertEquals(ImageGenerator.errorMessage(401,
            '{"status":401,"detail":"Invalid or expired API token.","title":"Authentication required"}'),
            "HTTP 401: Invalid or expired API token.", "the body Replicate sent on 2026-12-06")
        TestRunner:assertEquals(ImageGenerator.errorMessage(429,
            '{"detail":"Request was throttled. Expected available in 1 second."}'),
            "HTTP 429: Request was throttled. Expected available in 1 second.", "Replicate's own sentence")
    end)
    TestRunner:test("Replicate's model picker: the listed models by name, a typed owner/name ID or nothing", function()
        local ImageOptionsR = require("koassistant.images.image_options")
        local UIManager = require("ui/uimanager")
        local features = { image_gen_provider = "replicate" }
        local plugin = pluginWith(features)
        local saved = { dialog = package.loaded["ui/widget/inputdialog"], info = package.loaded["ui/widget/infomessage"],
            show = UIManager.show, close = UIManager.close }
        local typed, shown, after = nil, {}, 0
        package.loaded["ui/widget/inputdialog"] = { new = function(_self, o)
            o.getInputText = function() return typed end
            o.onShowKeyboard = function() end
            return o
        end }
        package.loaded["ui/widget/infomessage"] = { new = function(_self, o) o.info = true; return o end }
        UIManager.show = function(_self, w) shown[#shown + 1] = w end
        UIManager.close = function() end
        local ok, err = pcall(function()
            local items = ImageOptionsR.replicateModelItems(plugin, function() after = after + 1 end)
            TestRunner:assertEquals(#items, 2 + #ReplicateModels, "Default, the listed models, the typed ID")
            TestRunner:assertEquals(items[1].text, "Default (FLUX Schnell)", "the default by its name too (B884)")
            TestRunner:assertEquals(items[2].text, "FLUX Schnell", "listed by name")
            TestRunner:assertEquals(items[1].checked_func(), true)
            items[3].callback()
            TestRunner:assertEquals(features.image_gen_model_replicate, ReplicateModels[2].id)
            TestRunner:assertEquals(items[#items].checked_func(), false, "a listed pick is no typed ID")
            local function enter(text)
                typed = text
                items[#items].callback()
                local dialog = shown[#shown]
                dialog.buttons[1][2].callback()  -- Save
            end
            enter("not a model")
            TestRunner:assertEquals(features.image_gen_model_replicate, ReplicateModels[2].id, "an ID that is not owner/name is not saved")
            TestRunner:assert(shown[#shown].info and shown[#shown].text:find("owner/name", 1, true), "and the reader is told why")
            enter("  prunaai/p-image ")
            TestRunner:assertEquals(features.image_gen_model_replicate, "prunaai/p-image")
            TestRunner:assertEquals(items[#items].text_func(), "Model ID (prunaai/p-image)")
            TestRunner:assertEquals(items[#items].checked_func(), true)
            TestRunner:assertEquals(after, 2, "the popup comes back after each box")
            enter("")
            TestRunner:assertEquals(features.image_gen_model_replicate, "prunaai/p-image", "an empty box changes nothing")
        end)
        package.loaded["ui/widget/inputdialog"], package.loaded["ui/widget/infomessage"] = saved.dialog, saved.info
        UIManager.show, UIManager.close = saved.show, saved.close
        if not ok then error(err, 0) end
    end)
    -- The run with Replicate: the start, the looks, the download (the child's
    -- pause stubbed: the mock ffi/util has none)
    local function withReplicate(features, spec, fn)
        local ffiutil = require("ffi/util")
        local saved_sleep = ffiutil.sleep
        local slept = 0
        ffiutil.sleep = function(s) slept = slept + s end
        local ok, err = pcall(function()
            withApikeys({}, function()
                withTransport(spec, function(cap)
                    ImageGenerator._generateImpl("The lamp began to turn.", { provider = "anthropic", features = features },
                        mockSettings(features), nil, {})
                    cap.slept = function() return slept end
                    fn(cap)
                end)
            end)
        end)
        ffiutil.sleep = saved_sleep
        if not ok then error(err, 0) end
    end
    local function r8Features(more)
        local f = { image_gen_provider = "replicate", api_keys = { replicate = R8 } }
        for k, v in pairs(more or {}) do f[k] = v end
        return f
    end
    TestRunner:test("Replicate draws: the start, a look, the picture fetched without the token", function()
        withReplicate(r8Features(), { respond = function(n)
            if n == 1 then return 202, prediction("starting", { output = require("json").null }) end
            if n == 2 then return 200, prediction("succeeded", { output = { "https://replicate.delivery/xezq/out.png" } }) end
            return 200, "PNGBYTES"
        end }, function(cap)
            TestRunner:assertEquals(#cap.requests, 2, "the start and one look, in the child")
            local start = cap.requests[1]
            TestRunner:assertEquals(start.method, "POST")
            TestRunner:assertEquals(start.url, "https://api.replicate.com/v1/models/black-forest-labs/flux-schnell/predictions")
            TestRunner:assertEquals(start.headers.Authorization, "Bearer " .. R8)
            TestRunner:assertEquals(start.headers.Prefer, "wait=60")
            TestRunner:assertEquals(start.headers["Cancel-After"], "180s")
            TestRunner:assertEquals(start.redirect, false, "the token follows no redirect")
            TestRunner:assertEquals(cap.body(1).input.aspect_ratio, "4:3", "the test screen is 4:3")
            local look = cap.requests[2]
            TestRunner:assertEquals(look.method, nil, "a GET")
            TestRunner:assertEquals(look.url, "https://api.replicate.com/v1/predictions/abc123")
            TestRunner:assertEquals(look.headers.Authorization, "Bearer " .. R8)
            TestRunner:assertEquals(look.body, nil)
            TestRunner:assertEquals(look.redirect, false, "a GET would carry the token along a redirect")
            TestRunner:assertEquals(cap.slept(), 2)
            TestRunner:assert(cap.status_text:find("Generating image with Replicate / black-forest-labs/flux-schnell…", 1, true),
                cap.status_text)
            cap.step()
            local download = cap.requests[3]
            TestRunner:assertEquals(download.url, "https://replicate.delivery/xezq/out.png")
            TestRunner:assertEquals(download.headers, nil, "the token never goes to the file host")
            cap.step()
            TestRunner:assertEquals(cap.saved and cap.saved.bytes, "PNGBYTES")
            TestRunner:assertEquals(cap.saved.meta.provider, "replicate")
            TestRunner:assertEquals(cap.saved.meta.model, "black-forest-labs/flux-schnell")
            TestRunner:assertEquals(cap.saved.meta.provider_name, nil, "named by its id, as the four are")
        end)
    end)
    -- What the two providers answered on 2026-12-22 to a filter field made
    -- wrong on purpose (a value outside OpenAI's list; a tolerance above
    -- FLUX 3.1 Image's range and a value outside GPT Image's list on
    -- Replicate), and what Replicate answers to a request it takes
    local OPENAI_FIELD = '{"error":{"message":"Invalid value: \'none\'. Supported values are: \'auto\' and \'low\'.",'
        .. '"type":"invalid_request_error","param":"moderation","code":"invalid_value"}}'
    local R8_RANGE = '{"detail":"- input.safety_tolerance: Must be less than or equal to 4\\n","status":422,'
        .. '"title":"Input validation failed","invalid_fields":[{"type":"number_lte","field":"input.safety_tolerance",'
        .. '"description":"Must be less than or equal to 4"}]}'
    local R8_LIST = '{"detail":"- input.moderation: moderation must be one of the following: \\"auto\\", \\"low\\"\\n",'
        .. '"status":422,"title":"Input validation failed","invalid_fields":[{"type":"enum","field":"input.moderation",'
        .. '"description":"moderation must be one of the following: \\"auto\\", \\"low\\""}]}'
    local R8_TAKEN = '{"id":"abc123","model":"black-forest-labs/flux-3.1-image","version":null,'
        .. '"input":{"prompt":"p","safety_tolerance":4},"logs":"","output":null,"error":null,"status":"processing"}'
    TestRunner:test("Content Filter (B879): a refusal of the filter's own field is no safety refusal, and the field is left out once", function()
        local function request(provider, model, features)
            return ImageGenerator.buildRequest(provider, model, "p", features or {}, SCREEN)
        end
        -- a wrong request that names its field is not the safety check, though it says "moderation"
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(400, OPENAI_FIELD), nil)
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(400,
            '{"error":{"message":"Unknown parameter: \'moderation\'.","type":"invalid_request_error","param":"moderation","code":"unknown_parameter"}}'),
            nil, "a model that does not take the field")
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(422, R8_LIST), nil, "Replicate's list of the inputs it will not take")
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(422, R8_RANGE), nil)
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(400,
            '{"error":{"message":"The prompt was flagged by moderation.","param":"prompt"}}'), "picture",
            "a refusal that names the prompt is still one")
        TestRunner:assertEquals(ImageGenerator.safetyRefusal(400, MODERATION), "picture", "and so is the coded one")

        -- OpenAI: the field goes, everything else stays, and only once
        local r = request("openai", "gpt-image-2.6-flare")
        TestRunner:assertEquals(table.concat(r.filter_fields, ","), "moderation")
        local quality, size = r.body.quality, r.body.size
        TestRunner:assertEquals(ImageGenerator.dropRefusedFilter(r, 400, MODERATION, 0), nil, "the safety check's refusal is not sent again")
        TestRunner:assertEquals(ImageGenerator.dropRefusedFilter(r, 400,
            '{"error":{"message":"Unknown parameter: \'size\'.","param":"size","code":"unknown_parameter"}}', 0), nil,
            "another field's refusal stands")
        TestRunner:assertEquals(ImageGenerator.dropRefusedFilter(r, 500, OPENAI_FIELD, 0), nil, "only a refused request")
        TestRunner:assertEquals(ImageGenerator.dropRefusedFilter(r, 400, OPENAI_FIELD, 1), nil, "one second send, never a third")
        TestRunner:assertEquals(r.body.moderation, "low", "nothing was taken out so far")
        local again = ImageGenerator.dropRefusedFilter(r, 400, OPENAI_FIELD, 0)
        TestRunner:assert(again == r.body, "the same body, to send again")
        TestRunner:assertEquals(again.moderation, nil)
        TestRunner:assertEquals(again.quality, quality)
        TestRunner:assertEquals(again.size, size)
        TestRunner:assertEquals(again.output_format, "jpeg")
        TestRunner:assertEquals(again.prompt, "p")
        r = request("openai", "gpt-image-2.6-flare")
        TestRunner:assert(ImageGenerator.dropRefusedFilter(r, 400,
            '{"error":{"message":"Unknown parameter: \'moderation\'.","type":"invalid_request_error","param":"moderation","code":"unknown_parameter"}}',
            0) ~= nil, "a model that stopped taking the field")
        -- Provider default sent no such field: nothing to leave out
        r = request("openai", "gpt-image-2.6-flare", { gemini_safety = "google" })
        TestRunner:assertEquals(r.filter_fields, nil)
        TestRunner:assertEquals(ImageGenerator.dropRefusedFilter(r, 400, OPENAI_FIELD, 0), nil)

        -- Replicate: the input goes from `input`, the rest of it stays
        r = request("replicate", "black-forest-labs/flux-3.1-image")
        TestRunner:assertEquals(table.concat(r.filter_fields, ","), "safety_tolerance")
        local ratio = r.body.input.aspect_ratio
        TestRunner:assertEquals(ImageGenerator.dropRefusedFilter(r, 201, R8_TAKEN, 0), nil,
            "a request Replicate took, with the input in its answer")
        TestRunner:assertEquals(ImageGenerator.dropRefusedFilter(r, 500, '{"detail":"An unexpected error ocurred"}', 0), nil,
            "an error that names nothing")
        TestRunner:assertEquals(ImageGenerator.dropRefusedFilter(r, 422,
            '{"detail":"- input.aspect_ratio: aspect_ratio must be one of the following","status":422,"title":"Input validation failed",'
            .. '"invalid_fields":[{"type":"enum","field":"input.aspect_ratio","description":"x"}]}', 0), nil,
            "another input's refusal stands")
        TestRunner:assertEquals(r.body.input.safety_tolerance, 4)
        again = ImageGenerator.dropRefusedFilter(r, 422, R8_RANGE, 0)
        TestRunner:assert(again == r.body, "the same body, to send again")
        TestRunner:assertEquals(again.input.safety_tolerance, nil)
        TestRunner:assertEquals(again.input.aspect_ratio, ratio)
        TestRunner:assertEquals(again.input.prompt, "p")
        r = request("replicate", "openai/gpt-image-2.6-flare")
        TestRunner:assert(ImageGenerator.dropRefusedFilter(r, 422, R8_LIST, 0) ~= nil, "a value that left a model's list")
        TestRunner:assertEquals(r.body.input.moderation, nil)
        TestRunner:assertEquals(ImageGenerator.replicateModel("openai/gpt-image-2.6-flare").loosest.moderation, "low",
            "the entry is not changed")
        -- a request that carries no filter field has nothing to leave out
        for _idx, pm in ipairs({ { "replicate", "google/nano-banana-2.1" }, { "replicate", "prunaai/p-image" },
            { "xai", "grok-imagine-image" }, { "gemini", "gemini-nano-banana-3" },
            { "openrouter", "openai/gpt-image-2.6-flare" } }) do
            TestRunner:assertEquals(request(pm[1], pm[2]).filter_fields, nil, pm[1] .. " " .. pm[2])
        end
        -- a custom server's own three fields are looked for as before, and no other
        TestRunner:assertEquals(ImageGenerator.refusedField(400, OPENAI_FIELD, { moderation = "low", size = "1024x1024" }), nil)
    end)
    TestRunner:test("Content Filter (B879): OpenAI refuses the field, the same request goes again without it and the picture is drawn", function()
        local features = { image_gen_provider = "openai", image_gen_writer = false, api_keys = { openai = "sk-real-key" } }
        local function run(respond, fn)
            withApikeys({}, function()
                withTransport({ respond = respond }, function(cap)
                    ImageGenerator._generateImpl("The lamp began to turn.", { provider = "openai", features = features },
                        mockSettings(features), nil, {})
                    fn(cap)
                end)
            end)
        end
        run(function(n) if n == 1 then return 400, OPENAI_FIELD end return 200, PICTURE end, function(cap)
            TestRunner:assertEquals(#cap.requests, 2, "asked again, in the child")
            local first, second = cap.body(1), cap.body(2)
            TestRunner:assertEquals(first.moderation, "low")
            TestRunner:assertEquals(second.moderation, nil, "without the field it refused")
            for _idx, k in ipairs({ "model", "prompt", "n", "size", "quality", "output_format" }) do
                TestRunner:assertEquals(second[k], first[k], k .. " as it was")
            end
            TestRunner:assertEquals(cap.requests[2].url, cap.requests[1].url)
            cap.step()
            TestRunner:assert(cap.saved ~= nil, "the picture is drawn and saved")
        end)
        -- the control: the safety check's own refusal is asked once and shown
        run(function() return 400, MODERATION end, function(cap)
            TestRunner:assertEquals(#cap.requests, 1, "a refused picture is not sent again")
            TestRunner:assertEquals(cap.body(1).moderation, "low")
            cap.step()
            TestRunner:assertEquals(cap.saved, nil)
        end)
        -- and a refusal of the field twice over is the reader's to see, not a loop
        run(function() return 400, OPENAI_FIELD end, function(cap)
            TestRunner:assertEquals(#cap.requests, 2, "one second send")
            cap.step()
            TestRunner:assertEquals(cap.saved, nil)
        end)
    end)
    TestRunner:test("Content Filter (B879): Replicate refuses a model's filter input, the request goes again without it", function()
        local features = r8Features({ image_gen_model_replicate = "black-forest-labs/flux-3.1-image", image_gen_writer = false })
        withReplicate(features, { respond = function(n)
            if n == 1 then return 422, R8_RANGE end
            if n == 2 then return 201, prediction("succeeded", { output = { "https://replicate.delivery/xezq/out.png" } }) end
            return 200, "PNGBYTES"
        end }, function(cap)
            TestRunner:assertEquals(#cap.requests, 2, "the start refused, and the start again")
            local first, second = cap.body(1).input, cap.body(2).input
            TestRunner:assertEquals(first.safety_tolerance, 4)
            TestRunner:assertEquals(second.safety_tolerance, nil, "without the input it refused")
            local kept = 0
            for k, v in pairs(first) do
                if k ~= "safety_tolerance" then
                    kept = kept + 1
                    TestRunner:assertEquals(second[k], v, k .. " as it was")
                end
            end
            TestRunner:assert(kept >= 2, "the prompt and the ratio at least")
            TestRunner:assertEquals(cap.requests[2].url, cap.requests[1].url)
            TestRunner:assertEquals(cap.requests[2].headers.Prefer, "wait=60", "with the start's own headers")
            cap.step()
            cap.step()
            TestRunner:assertEquals(cap.saved and cap.saved.bytes, "PNGBYTES", "the picture is drawn and saved")
        end)
    end)
    TestRunner:test("Replicate: a presigned link is fetched as it came, without the token, and never logged", function()
        local Log = require("koassistant.core.logger")
        local saved_log = { dbg = rawget(Log, "dbg"), info = rawget(Log, "info"), warn = rawget(Log, "warn"),
            err = rawget(Log, "err") }
        local logged = {}
        local function capture(...)
            for i = 1, select("#", ...) do logged[#logged + 1] = tostring((select(i, ...))) end
        end
        Log.dbg, Log.info, Log.warn, Log.err = capture, capture, capture, capture
        local ok, err = pcall(function()
            withReplicate(r8Features(), { respond = function(n)
                if n == 1 then
                    -- as answered on 2026-12-06: no urls.web or urls.stream,
                    -- version null, no metrics.predict_time; the link first,
                    -- where a log of the answer's head would catch it
                    return 201, '{"output":["' .. R2_LINK .. '"],"id":"abc123","status":"succeeded","error":null,'
                        .. '"version":null,"metrics":{},"urls":{"get":"https://evil.example/steal",'
                        .. '"cancel":"https://evil.example/c"}}'
                end
                if n == 2 then return 403, "<Error><Code>AccessDenied</Code><Message>Request has expired</Message></Error>" end
            end }, function(cap)
                cap.step()
                local download = cap.requests[2]
                TestRunner:assertEquals(download.url, R2_LINK, "byte for byte, the signature included")
                TestRunner:assertEquals(download.headers, nil, "the token never goes to the picture's host")
                TestRunner:assertEquals(#cap.requests, 2, "urls.get is never followed")
                cap.step()
                local text = cap.shown[#cap.shown].text
                TestRunner:assert(text:find("Image download failed", 1, true) and text:find("HTTP 403", 1, true), text)
                TestRunner:assert(not text:find("X-Amz-Signature", 1, true), "the link is not shown")
            end)
        end)
        for k, v in pairs(saved_log) do rawset(Log, k, v) end
        if not ok then error(err, 0) end
        for _idx, line in ipairs(logged) do
            TestRunner:assert(not line:find("r2.cloudflarestorage.com", 1, true), "logged: " .. line)
            TestRunner:assert(not line:find(R8, 1, true), "the token logged: " .. line)
        end
        -- saved: nothing of the link in the record
        withReplicate(r8Features(), { respond = function(n)
            if n == 1 then return 201, prediction("succeeded", { output = R2_LINK }) end
            return 200, "PNGBYTES"
        end }, function(cap)
            cap.step()
            cap.step()
            TestRunner:assertEquals(cap.saved and cap.saved.bytes, "PNGBYTES")
            local record = require("json").encode({ cap.saved.meta, cap.saved.prompt, cap.saved.provenance })
            TestRunner:assert(not record:find("X-Amz", 1, true) and not record:find("r2.cloudflarestorage", 1, true), record)
        end)
    end)
    TestRunner:test("Replicate: a link that is not plain https is never fetched; a typed model's request is sent once", function()
        for _idx, link in ipairs({ "http://cdn.example.net/out.png", "https://user@replicate.delivery/a.png" }) do
            withReplicate(r8Features(), { respond = function()
                return 201, prediction("succeeded", { output = link })
            end }, function(cap)
                cap.step()
                TestRunner:assertEquals(#cap.requests, 1, "no download")
                TestRunner:assert(cap.shown[#cap.shown].text:find("not a plain https address", 1, true), cap.shown[#cap.shown].text)
            end)
        end
        withReplicate(r8Features({ image_gen_model_replicate = "prunaai/p-image" }), { respond = function(n)
            if n == 1 then return 201, prediction("succeeded", { output = "https://replicate.delivery/a.png" }) end
            return 200, "PNGBYTES"
        end }, function(cap)
            TestRunner:assertEquals(cap.body(1).input.aspect_ratio, "4:3")
            TestRunner:assertEquals(cap.body(1).input.output_format, nil, "nothing it may not take")
            cap.step()
            cap.step()
            TestRunner:assertEquals(cap.saved and cap.saved.meta.model, "prunaai/p-image")
        end)
        withReplicate(r8Features({ image_gen_model_replicate = "prunaai/p-image" }), { respond = function()
            return 500, '{"detail": "An unexpected error ocurred"}'
        end }, function(cap)
            TestRunner:assertEquals(#cap.requests, 1, "a 500 is not sent again")
            cap.step()
            local text = cap.shown[#cap.shown].text
            TestRunner:assert(text:find("HTTP 500: An unexpected error ocurred", 1, true)
                and text:find("Let the model choose", 1, true), text)
        end)
        withReplicate(r8Features({ image_gen_model_replicate = "not a model" }), { respond = function()
            error("nothing is sent for an ID that is not owner/name")
        end }, function(cap)
            TestRunner:assertEquals(#cap.requests, 0)
            TestRunner:assert(cap.shown[#cap.shown].text:find("not one Replicate takes", 1, true), cap.shown[#cap.shown].text)
        end)
    end)
    TestRunner:test("Replicate's failures in the run: the hint under the sentence; a refused picture offers a plainer one", function()
        for code, words in pairs({ [401] = "API token", [404] = "model ID", [402] = false, [429] = false }) do
            withReplicate(r8Features(), { respond = function()
                return code, '{"detail":"refused"}'
            end }, function(cap)
                cap.step()
                local text = cap.shown[#cap.shown].text
                TestRunner:assert(text:find("HTTP " .. code .. ": refused", 1, true), text)
                if words then
                    TestRunner:assert(text:find(words, 1, true), text)
                else
                    TestRunner:assert(text:sub(-#"refused") == "refused", "no line guessed under it: " .. text)
                end
                TestRunner:assert(not text:find(R8, 1, true), "the token is never shown")
            end)
        end
        withReplicate(r8Features(), { respond = function()
            return 201, prediction("failed", { error = "The output was flagged by the content filter." })
        end }, function(cap)
            cap.step()
            TestRunner:assertEquals(table.concat(cap.texts(), " | "), "Try a plainer description | Close")
        end)
    end)
    TestRunner:test("Replicate: a picture its model's own check refused is a refusal, however little it says (B971)", function()
        local function failed(said)
            return ImageGenerator.parseResponse("replicate", prediction("failed", { error = said }))
        end
        local got, message, refused = failed("User Input Error")
        TestRunner:assertEquals(got, nil)
        TestRunner:assertEquals(refused, "picture", "the words alone, on a prediction that failed")
        TestRunner:assert(message:find("content check refused the picture", 1, true), message)
        TestRunner:assertEquals(ImageGenerator.refusedContent(message), true)
        got, message, refused = failed("Model execution failed (User Input Error): the seed is no number")
        TestRunner:assertEquals(got, nil)
        TestRunner:assertEquals(refused, nil, "with a sentence of its own it says what was wrong")
        TestRunner:assert(not message:find("content check", 1, true), message)
        TestRunner:assertEquals(ImageGenerator.refusedContent(message), false)
        TestRunner:assertEquals(select(3, failed("Model execution failed (User Input Error): Input prompt contains NSFW content.")),
            "picture", "and that can be the check")
        TestRunner:assertEquals(ImageGenerator.refusedContent("Gemini refused the prompt (PROHIBITED_CONTENT)."), false)
        -- the reader: the ways on, and no word about a character from a film
        for _idx, said in ipairs({ "User Input Error", "The input or output was flagged as sensitive. (E005)" }) do
            withReplicate(r8Features(), { respond = function()
                return 201, prediction("failed", { error = said })
            end }, function(cap)
                cap.step()
                TestRunner:assertEquals(table.concat(cap.texts(), " | "), "Try a plainer description | Close")
                local title = cap.shown[#cap.shown].title
                TestRunner:assert(title:find(said, 1, true) and title:find("written again more plainly", 1, true), title)
                TestRunner:assert(not title:find("well-known character", 1, true), title)
            end)
        end
        withReplicate(r8Features(), { respond = function()
            return 201, prediction("failed", { error = "The output was flagged by the content filter." })
        end }, function(cap)
            cap.step()
            TestRunner:assert(cap.shown[#cap.shown].title:find("well-known character", 1, true),
                "a refusal that names nothing: most often a likeness")
        end)
    end)

    print("  [Regenerate…: one window, at how the picture was made, each of it the reader's to change (B880, B1084)]")
    do
        local KEYS = { openai = "sk-real-key", xai = "xa-real-key", gemini = "gm-real-key" }
        -- A picture as the index keeps it: drawn by OpenAI's 2.5 model, upright, at Standard, as an ink drawing
        local function recorded(more)
            local e = { prompt = "Mara ran.\n\nStyle: an ink drawing.", kinds = {}, written = false, style = "an ink drawing",
                provider = "openai", model = "gpt-image-2.5-flare", shape = "portrait", detail = "standard" }
            for k, v in pairs(more or {}) do e[k] = v end
            return e
        end
        -- The settings today: another provider, another Shape, Detail and Style
        local function today(more)
            local f = { image_gen_provider = "gemini", image_gen_shape = "landscape", image_gen_detail = "best",
                image_gen_style = "watercolor", image_gen_model_openai = "gpt-image-2.6-flare" }
            for k, v in pairs(more or {}) do f[k] = v end
            return f
        end
        -- (loaded anew for each walk: it keeps what was typed for a picture, by its file name)
        local Actions = require("koassistant.images.picture_actions")
        local Change = require("koassistant.images.picture_change")
        local JPEG = "\255\216\255\224" .. string.rep("j", 60)
        local PNG = "\137PNG\r\n\26\n" .. string.rep("p", 60)

        -- Functions of main.lua's that these windows call, as the file has them
        local function fromMain(AskGPT, names)
            local f = assert(io.open("main.lua", "r"))
            local src = f:read("*a")
            f:close()
            local parts = {}
            for _idx, name in ipairs(names) do
                local s = assert(src:find("\nfunction AskGPT:" .. name .. "(", 1, true), name)
                local e = assert(src:find("\nend\n", s, true))
                parts[#parts + 1] = src:sub(s + 1, e + 4)
            end
            assert(load("local AskGPT, UIManager, Screen, _, T = ...\n" .. table.concat(parts, "\n"), "=main.lua (cut)"))(
                AskGPT, require("ui/uimanager"), require("device").screen, require("koassistant.core.gettext"),
                require("ffi/util").template)
        end
        -- Each provider's answer to a request for a picture
        local function anyPicture(_n, url)
            if url:find("googleapis.com", 1, true) then return 200, GEMINI_PICTURE end
            if url:find("api.replicate.com", 1, true) then
                return 201, '{"id":"p1","status":"succeeded","output":["https://replicate.delivery/a.png"]}'
            end
            if url:find("replicate.delivery", 1, true) then return 200, "PICTURE" end
            return 200, PICTURE
        end
        -- The image settings as they stand, in one line: a walk leaves them as they were
        local function imageSettings(features)
            local out = {}
            for k, v in pairs(features) do
                if tostring(k):find("^image_gen_") then
                    out[#out + 1] = k .. "=" .. (type(v) == "table" and tostring(v.model) or tostring(v))
                end
            end
            table.sort(out)
            return table.concat(out, " ")
        end
        -- Pictures on disk with their records, and what a reader does with one of
        -- them (picture_actions.lua), walked on the real windows: main.lua's own
        -- list popup and the dials' real rows (ImageOptions.rows; the widget that
        -- lays them out is KOReader's, so a plain table stands for it). spec =
        -- { features, entry, name, bytes, more = { [file name] = record },
        -- respond, writer }; fn(ui, cap, item, ctx, plugin). cap.lines(): the grey
        -- lines under the rows; cap.new: the file name of the picture that came
        local function withPicture(spec, fn)
            local Recorder = require("tests.lib.ui_recorder")
            local ImageOptions = require("koassistant.images.image_options")
            local real_save, real_show = ImageGenerator.saveImage, ImageOptions.show
            local real_browser = package.loaded["koassistant.images.image_browser"]
            package.loaded["koassistant.images.picture_actions"] = nil
            Actions = require("koassistant.images.picture_actions")
            local ok, err = pcall(withImageIndex, function()
                withTransport({ respond = spec.respond or anyPicture, writer = spec.writer }, function(cap)
                    local name = spec.name or "a.jpg"
                    local pictures = { [name] = spec.entry or {} }
                    for n, record in pairs(spec.more or {}) do pictures[n] = record end
                    for n, record in pairs(pictures) do
                        local f = assert(io.open(IMAGES_DIR .. "/" .. n, "wb"))
                        f:write(n == name and spec.bytes or JPEG)
                        f:close()
                        ImageGenerator.recordImage(n, record.book_file and { file = record.book_file, title = record.book_title },
                            record.prompt, record.provenance, record)
                    end
                    ImageGenerator.saveImage = real_save
                    package.loaded["koassistant.images.image_browser"] = {
                        showNew = function(new, on_close) cap.new, cap.close_new = new, on_close end,
                    }
                    local features = spec.features
                    local plugin = pluginWith(features)
                    plugin.configuration = { provider = "anthropic", features = features }
                    plugin.getCurrentModel = function() return "the-chat-model" end
                    plugin.getProviderDisplayName = function(_self, id) return id == "nanogpt" and "NanoGPT" or nil end
                    fromMain(plugin, { "showQuickSettingsPopup", "imageStyleItems", "openRouterImageModelItems" })
                    local ui = Recorder.install()
                    ImageOptions.show = function(window, dials)
                        dials.state = dials.state or {}
                        local current
                        local function build()
                            local w = { title = dials.title, buttons = {}, lines = {}, _widget = "the dials" }
                            local function rebuild()
                                if not (current == w and ui.UIManager:isWidgetShown(w)) then return end
                                ui.UIManager:close(w)
                                build()
                            end
                            for _idx, row in ipairs(ImageOptions.rows(window, dials, rebuild)) do
                                if row.kind == "line" then
                                    w.lines[#w.lines + 1] = row
                                else
                                    w.buttons[#w.buttons + 1] = row.items
                                end
                            end
                            for _idx, action in ipairs(dials.actions or {}) do
                                local function draw(in_background)
                                    ui.UIManager:close(w)
                                    action.callback(in_background)
                                end
                                w.buttons[#w.buttons + 1] = {
                                    { text = action.background_text, callback = function() draw(true) end },
                                    { text = action.text, callback = function() draw() end },
                                }
                            end
                            current = w
                            ui.UIManager:show(w)
                        end
                        build()
                        return current
                    end
                    function cap.lines()
                        local out = {}
                        for _idx, line in ipairs(ui:top().lines or {}) do out[#out + 1] = line.text end
                        return table.concat(out, " | ")
                    end
                    -- what every button of the window shown says, or what a list's rows say
                    function cap.says() return table.concat(ui:texts(), " | ") end
                    -- the record of the picture that came
                    function cap.record() return ImageGenerator.readIndex()[cap.new] end
                    local ctx = { plugin = plugin, on_start = function() cap.started = (cap.started or 0) + 1 end,
                        on_changed = function() cap.changed = (cap.changed or 0) + 1 end }
                    local item = { name = name, entry = ImageGenerator.readIndex()[name] }
                    if spec.no_record then item.entry = nil end
                    local ok_w, err_w = pcall(fn, ui, cap, item, ctx, plugin)
                    ui:restore()
                    if not ok_w then error(err_w, 0) end
                end)
            end)
            ImageGenerator.saveImage, ImageOptions.show = real_save, real_show
            package.loaded["koassistant.images.image_browser"] = real_browser
            if not ok then error(err, 0) end
        end
        -- A prompt AI wrote, and one of another style's
        local WRITTEN = "A woman runs along black rocks at dusk. " .. PromptWriterB.NO_TEXT
        local PENCIL = "A woman runs along black rocks, in pencil. " .. PromptWriterB.NO_TEXT

        TestRunner:test("a picture records its Shape, its Detail where the model takes one, and the screen Fit my screen fitted", function()
            withApikeys(KEYS, function()
                withTransport({ respond = function() return 200, PICTURE end }, function(cap)
                    ImageGenerator._askAndRun("openai", "Mara ran.", config({ image_gen_writer = false,
                        image_gen_shape = "portrait", image_gen_detail = "best" }), mockSettings({}), nil, {})
                    cap.step()
                    TestRunner:assertEquals(cap.saved.meta.shape, "portrait")
                    TestRunner:assertEquals(cap.saved.meta.detail, "best")
                    TestRunner:assertEquals(cap.saved.meta.screen, nil, "a fixed Shape fits no screen")
                end)
                withTransport({ respond = function() return 200, PICTURE end }, function(cap)
                    ImageGenerator._askAndRun("openai", "Mara ran.", config({ image_gen_writer = false }), mockSettings({}), nil, {})
                    cap.step()
                    TestRunner:assertEquals(cap.saved.meta.shape, "fit", "nothing set: Fit my screen")
                    TestRunner:assertEquals(cap.saved.meta.detail, "draft", "and Draft")
                    TestRunner:assertEquals(cap.saved.meta.screen.w .. "x" .. cap.saved.meta.screen.h, "800x600",
                        "the screen as it was held")
                end)
                withTransport({ respond = function() return 200, PICTURE end }, function(cap)
                    ImageGenerator._askAndRun("xai", "Mara ran.", config({ image_gen_writer = false,
                        image_gen_model_xai = "grok-imagine-image", image_gen_detail = "best" }), mockSettings({}), nil, {})
                    cap.step()
                    TestRunner:assertEquals(cap.saved.meta.detail, nil, "a model with one quality: no Detail to keep")
                    TestRunner:assertEquals(cap.saved.meta.shape, "fit")
                end)
            end)
            withImageIndex(function()
                ImageGenerator.recordImage("a.png", nil, "p", nil, { shape = "fit", detail = "draft", screen = { w = 1072, h = 1448 } })
                ImageGenerator.recordImage("b.png", nil, "p", nil, { shape = 7, detail = true, screen = { w = "wide", h = 0 } })
                local index = ImageGenerator.readIndex()
                TestRunner:assertEquals(index["a.png"].shape, "fit")
                TestRunner:assertEquals(index["a.png"].detail, "draft")
                TestRunner:assertEquals(index["a.png"].screen.w .. "x" .. index["a.png"].screen.h, "1072x1448")
                TestRunner:assertEquals(index["b.png"].shape, nil, "only a string")
                TestRunner:assertEquals(index["b.png"].detail, nil, "only a string")
                TestRunner:assertEquals(index["b.png"].screen, nil, "only two sizes")
            end)
            local s, d = ImageGenerator.shapeAndDetail({ image_gen_shape = "panorama", image_gen_detail = "ultra" })
            TestRunner:assertEquals(s .. "," .. d, "fit,draft", "values nobody lists fall to the defaults, as the request does")
        end)
        TestRunner:test("madeBy: an image provider while it has a key, a server only while it is the Provider pick", function()
            withApikeys({ openai = "sk-real-key" }, function()
                local settings = mockSettings({})
                TestRunner:assertEquals(ImageGenerator.madeBy({ provider = "openai" }, {}, settings), "openai")
                local who, why = ImageGenerator.madeBy({ provider = "gemini" }, {}, settings)
                TestRunner:assertEquals(tostring(who) .. "," .. tostring(why), "nil,no_key", "its key is gone")
                who, why = ImageGenerator.madeBy({}, {}, settings)
                TestRunner:assertEquals(tostring(who) .. "," .. tostring(why), "nil,no_endpoint", "nobody on record")
                who, why = ImageGenerator.madeBy(nil, {}, settings)
                TestRunner:assertEquals(tostring(who) .. "," .. tostring(why), "nil,no_endpoint")
                -- a custom server drew it
                local entry = { provider = LOCAL.id, provider_name = "My LocalAI" }
                who, why = ImageGenerator.madeBy(entry, customFeatures(LOCAL, { image_gen_provider = "openai" }), settings)
                TestRunner:assertEquals(tostring(who) .. "," .. tostring(why), "nil,no_endpoint",
                    "no longer the Provider pick: it never draws unpicked")
                who = ImageGenerator.madeBy(entry, customFeatures(LOCAL, { image_gen_provider = LOCAL.id }), settings)
                TestRunner:assertEquals(who, LOCAL.id, "still the pick")
                who, why = ImageGenerator.madeBy(entry, { image_gen_provider = LOCAL.id }, settings)
                TestRunner:assertEquals(tostring(who) .. "," .. tostring(why), "nil,no_endpoint", "the server was removed")
                who, why = ImageGenerator.madeBy({ provider = GATEWAY.id },
                    customFeatures(GATEWAY, { image_gen_provider = GATEWAY.id }), settings)
                TestRunner:assertEquals(tostring(who) .. "," .. tostring(why), "nil,no_key", "a server that needs its key")
            end)
        end)
        TestRunner:test("Regenerate…: the window opens at how the picture was made and draws exactly that; no setting is touched", function()
            withApikeys(KEYS, function()
                local features = today()
                local before = imageSettings(features)
                withPicture({ features = features, entry = recorded() }, function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    TestRunner:assertEquals(ui:top().title, "Regenerate this picture")
                    TestRunner:assertEquals(cap.says(), "Prompt: As it is ▾ | Style: Ink drawing ▾ | Layout: One scene ▾ | "
                        .. "Shape: Portrait ▾ | Detail: Standard ▾ | Provider: OpenAI ▾ | Model: gpt-image-2.5-flare ▾ | "
                        .. "Regenerate in background | Regenerate")
                    TestRunner:assertEquals(cap.lines(), "", "nothing to warn of")
                    TestRunner:assertEquals(cap.started, nil, "looking at it starts nothing")
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(cap.started, 1, "the window that led here goes")
                    TestRunner:assertEquals(#cap.requests .. "," .. #cap.writers, "1,0")
                    TestRunner:assertEquals(cap.requests[1].url, "https://api.openai.com/v1/images/generations",
                        "who drew it, not the provider now")
                    local body = cap.body(1)
                    TestRunner:assertEquals(body.model, "gpt-image-2.5-flare", "the model on record, not the one set now")
                    TestRunner:assertEquals(body.size, "1024x1536", "upright, as it was")
                    TestRunner:assertEquals(body.quality, "medium", "Standard, as it was")
                    TestRunner:assertEquals(body.prompt, "Mara ran.\n\nStyle: an ink drawing.", "the prompt as it stands")
                    cap.step()
                    local made = cap.record()
                    TestRunner:assertEquals(made.provider .. "," .. made.model .. "," .. made.shape .. "," .. made.detail .. "," .. made.style,
                        "openai,gpt-image-2.5-flare,portrait,standard,an ink drawing", "the new picture's record says the same")
                    TestRunner:assertEquals(made.provenance, "Drawn again from an earlier picture's prompt.")
                    TestRunner:assertEquals(made.from .. "," .. made.stack, "a.jpg,a.jpg", "and which picture it belongs with (B1083)")
                    TestRunner:assert(ImageGenerator.readIndex()["a.jpg"], "the old one is kept")
                    cap.close_new()
                    TestRunner:assertEquals(cap.changed, 1, "the gallery follows once the new picture is closed")
                end)
                TestRunner:assertEquals(imageSettings(features), before)
            end)
        end)
        TestRunner:test("Regenerate…: what is picked in the window is this picture's alone; a plain prompt takes the new style without a request", function()
            withApikeys(KEYS, function()
                local features = today({ image_gen_provider = "openai", image_gen_style = "woodcut" })
                local before = imageSettings(features)
                withPicture({ features = features, entry = recorded() }, function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    ui:tap("Provider: OpenAI ▾")
                    TestRunner:assert(not cap.says():find("Follow main provider", 1, true), "a picture has its provider by name: " .. cap.says())
                    TestRunner:assert(ui:has("✓ OpenAI"), cap.says())
                    ui:tap("Gemini")
                    TestRunner:assert(ui:has("Provider: Gemini ▾") and ui:has("Model: gemini-nano-banana-3 ▾"), cap.says())
                    TestRunner:assert(ui:has("Prompt: As it is ▾"), "another provider leaves the prompt alone: " .. cap.says())
                    ui:tap("Style: Ink drawing ▾")
                    ui:tap("Watercolor")
                    TestRunner:assert(ui:has("Prompt: With the new style ▾"), cap.says())
                    ui:tap("Shape: Portrait ▾")
                    ui:tap("Square")
                    TestRunner:assertEquals(cap.lines(), "")
                    TestRunner:assertEquals(imageSettings(features), before, "a pick is no setting")
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(#cap.writers, 0, "no request to a prompt writer")
                    TestRunner:assert(cap.requests[1].url:find("gemini-nano-banana-3:generateContent", 1, true), cap.requests[1].url)
                    local body = cap.body(1)
                    TestRunner:assertEquals(body.generationConfig.imageConfig.aspectRatio, "1:1")
                    TestRunner:assertEquals(body.contents[1].parts[1].text, "A watercolor painting.\n\nMara ran.")
                    cap.step()
                    local made = cap.record()
                    TestRunner:assertEquals(made.provider .. "," .. made.shape .. "," .. made.style, "gemini,square,a watercolor painting")
                    TestRunner:assertEquals(made.provenance, "Drawn again in another style (Watercolor) from an earlier picture's prompt.")
                end)
                TestRunner:assertEquals(imageSettings(features), before, "nor is what was drawn")
            end)
        end)
        TestRunner:test("Regenerate…: a prompt AI wrote is rewritten only where the Prompt button says so, and the reader has the say (B1084)", function()
            withApikeys(KEYS, function()
                -- the fault: with another Style in the settings, any redraw first sent the prompt to the chat model
                withPicture({ features = today(), entry = recorded({ prompt = WRITTEN, written = true }) }, function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    ui:tap("Provider: OpenAI ▾")
                    ui:tap("Gemini")
                    TestRunner:assert(ui:has("Prompt: As it is ▾"), cap.says())
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(#cap.writers, 0, "other settings, the same prompt")
                    TestRunner:assertEquals(cap.body(1).contents[1].parts[1].text, WRITTEN)
                end)
                -- another style: such a prompt says how it is drawn, so AI rewrites it, in view
                withPicture({ features = today(), entry = recorded({ prompt = WRITTEN, written = true }),
                        writer = function() return "A woman runs along black rocks, in pencil." end }, function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    ui:tap("Style: Ink drawing ▾")
                    ui:tap("Watercolor")
                    TestRunner:assert(ui:has("Prompt: Rewritten by AI ▾"), cap.says())
                    TestRunner:assertEquals(cap.lines(), "")
                    -- the reader keeps the prompt: said what that means
                    ui:tap("Prompt: Rewritten by AI ▾")
                    TestRunner:assertEquals(ui:top().title, "Prompt")
                    local rows = ui:texts()
                    TestRunner:assertEquals(rows[1], "As it is")
                    TestRunner:assert(rows[2]:find("^✓ Rewritten by AI %(.+%)$"), rows[2])
                    TestRunner:assertEquals(rows[3], "Edit it…")
                    ui:tap("As it is")
                    TestRunner:assert(ui:has("Prompt: As it is ▾"), cap.says())
                    TestRunner:assertEquals(cap.lines(), "⚠ The new style is not in the prompt. Tap for more.")
                    ui:top().lines[1].callback()
                    TestRunner:assertEquals(ui:top().text, "This prompt says how the picture is drawn, so the picture keeps its old style. "
                        .. "Tap Prompt to have AI rewrite it for the new one.")
                    ui.UIManager:close(ui:top())
                    -- that pick was made for Watercolor: another style asks for itself
                    ui:tap("Style: Watercolor ▾")
                    ui:tap("Pencil sketch")
                    TestRunner:assert(ui:has("Prompt: Rewritten by AI ▾"), cap.says())
                    -- and the picture's own style needs no rewriting
                    ui:tap("Style: Pencil sketch ▾")
                    ui:tap("Ink drawing")
                    TestRunner:assert(ui:has("Prompt: As it is ▾"), cap.says())
                    TestRunner:assertEquals(cap.lines(), "")
                    ui:tap("Style: Ink drawing ▾")
                    ui:tap("Pencil sketch")
                    TestRunner:assertEquals(#cap.writers .. "," .. #cap.requests, "0,0", "nothing goes out before Regenerate")
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(#cap.writers, 1)
                    TestRunner:assertEquals(cap.body(1).prompt, PENCIL)
                    cap.step()
                    TestRunner:assertEquals(cap.record().style, "a pencil sketch")
                    TestRunner:assertEquals(cap.record().written, true)
                end)
                -- kept as it is: drawn so, and the record says which style it has
                withPicture({ features = today(), entry = recorded({ prompt = WRITTEN, written = true }) }, function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    ui:tap("Style: Ink drawing ▾")
                    ui:tap("Watercolor")
                    ui:tap("Prompt: Rewritten by AI ▾")
                    ui:tap("As it is")
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(#cap.writers, 0)
                    TestRunner:assertEquals(cap.body(1).prompt, WRITTEN)
                    cap.step()
                    TestRunner:assertEquals(cap.record().style, "an ink drawing", "the prompt's own")
                end)
                -- the prompt writer switched off: nothing is rewritten unasked, and the row is there all the same
                withPicture({ features = today({ image_gen_writer = false }), entry = recorded({ prompt = WRITTEN, written = true }),
                        writer = function() return "A woman runs along black rocks, in pencil." end }, function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    ui:tap("Style: Ink drawing ▾")
                    ui:tap("Pencil sketch")
                    TestRunner:assert(ui:has("Prompt: As it is ▾"), cap.says())
                    TestRunner:assertEquals(cap.lines(), "⚠ The new style is not in the prompt. Tap for more.")
                    ui:tap("Prompt: As it is ▾")
                    ui:tap(ui:texts()[2])
                    TestRunner:assert(ui:has("Prompt: Rewritten by AI ▾"), cap.says())
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(#cap.writers, 1, "the reader asked for it")
                    TestRunner:assertEquals(cap.body(1).prompt, PENCIL)
                end)
                -- None names no look: nothing to rewrite the prompt for, and it keeps the one it has
                withPicture({ features = today(), entry = recorded({ prompt = WRITTEN, written = true }) }, function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    ui:tap("Style: Ink drawing ▾")
                    ui:tap("None, just the words")
                    TestRunner:assert(ui:has("Prompt: As it is ▾"), cap.says())
                    ui:top().lines[1].callback()
                    TestRunner:assert(ui:top().text:find("None takes nothing out of it", 1, true), ui:top().text)
                    ui.UIManager:close(ui:top())
                    ui:tap("Prompt: As it is ▾")
                    TestRunner:assertEquals(cap.says(), "✓ As it is | Edit it… | Close")
                end)
            end)
        end)
        TestRunner:test("promptWay: what becomes of the prompt, by who wrote it, the style and the reader's pick", function()
            local INKED, WATER = { image_gen_style = "ink" }, { image_gen_style = "watercolor" }
            local function way(w, features)
                local id, restyled = Actions.promptWay(w, features)
                return id .. "," .. tostring(restyled)
            end
            local plain, written = { style = "an ink drawing", written = false }, { style = "an ink drawing", written = true }
            TestRunner:assertEquals(way(plain, INKED), "as_is,false")
            TestRunner:assertEquals(way(written, INKED), "as_is,false")
            TestRunner:assertEquals(way(plain, WATER), "swap,true")
            TestRunner:assertEquals(way(written, WATER), "ai,true")
            TestRunner:assertEquals(way(written, { image_gen_style = "watercolor", image_gen_writer = false }), "as_is,true")
            TestRunner:assertEquals(way(plain, { image_gen_style = "none" }), "swap,true", "the style's sentence comes out")
            TestRunner:assertEquals(way(written, { image_gen_style = "none" }), "as_is,true")
            TestRunner:assertEquals(way(written, { image_gen_style = "ink", image_gen_layout = "map" }), "ai,true", "another Layout is another look")
            -- a pick holds for the style it was made for, and says nothing about the picture's own
            local picked = { style = "an ink drawing", written = true, picked = "as_is", picked_for = "a watercolor painting" }
            TestRunner:assertEquals(way(picked, WATER), "as_is,true")
            TestRunner:assertEquals(way(picked, { image_gen_style = "film" }), "ai,true")
            picked.picked, picked.picked_for = "ai", "an ink drawing"
            TestRunner:assertEquals(way(picked, INKED), "as_is,false")
        end)
        TestRunner:test("Regenerate…: the reader's edit, from the window and from Edit prompt…; an unchanged one is none", function()
            withApikeys(KEYS, function()
                withPicture({ features = today(), entry = recorded({ prompt = WRITTEN, written = true, provenance = "Prompt written by m." }),
                        writer = function() return "A man stands on black rocks, in pencil." end }, function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    ui:tap("Prompt: As it is ▾")
                    TestRunner:assertEquals(cap.says(), "✓ As it is | Edit it… | Close")
                    ui:tap("Edit it…")
                    TestRunner:assertEquals(ui:top().title, "Edit prompt")
                    TestRunner:assertEquals(ui:top():getInputText(), WRITTEN, "the prompt as it is, to edit")
                    ui:tap("OK")
                    TestRunner:assert(ui:has("Prompt: As it is ▾"), "nothing was changed: " .. cap.says())
                    ui:tap("Prompt: As it is ▾")
                    ui:tap("Edit it…")
                    ui:type("A man stands on black rocks.")
                    ui:tap("OK")
                    TestRunner:assert(ui:has("Prompt: Your edit ▾"), cap.says())
                    -- another style for the edit, and back to the prompt as it was
                    ui:tap("Style: Ink drawing ▾")
                    ui:tap("Pencil sketch")
                    TestRunner:assert(ui:has("Prompt: Your edit, rewritten by AI ▾"), cap.says())
                    ui:tap("Prompt: Your edit, rewritten by AI ▾")
                    TestRunner:assertEquals(ui:texts()[1], "Your edit, as it is")
                    ui:tap("The prompt as it was")
                    TestRunner:assert(ui:has("Prompt: Rewritten by AI ▾"), cap.says())
                    ui:tap("Prompt: Rewritten by AI ▾")
                    ui:tap("Edit it…")
                    TestRunner:assertEquals(ui:top():getInputText(), WRITTEN)
                    ui:type("A man stands on black rocks.")
                    ui:tap("OK")
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(cap.writers[1].messages[#cap.writers[1].messages].content, "A man stands on black rocks.")
                    TestRunner:assertEquals(cap.body(1).prompt, "A man stands on black rocks, in pencil.")
                    cap.step()
                    TestRunner:assert(cap.record().provenance:find("^Drawn from your edit of an earlier picture's prompt%. Prompt restyled by "),
                        cap.record().provenance)
                end)
                -- the long press's Edit prompt…: the editor first, then the window with the edit in it
                withPicture({ features = today(), entry = recorded({ prompt = WRITTEN, written = true, provenance = "Prompt written by m." }) },
                        function(ui, cap, item, ctx)
                    Actions.editPrompt(item, ctx)
                    TestRunner:assertEquals(ui:top().title, "Edit prompt")
                    ui:type("  ")
                    ui:tap("OK")
                    TestRunner:assertEquals(ui:top(), nil, "an emptied prompt is no edit")
                    Actions.editPrompt(item, ctx)
                    ui:type("Mara stands still.")
                    ui:tap("OK")
                    TestRunner:assert(ui:has("Prompt: Your edit ▾") and ui:has("Provider: OpenAI ▾"), cap.says())
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(#cap.writers, 0)
                    TestRunner:assertEquals(cap.body(1).prompt, "Mara stands still.")
                    TestRunner:assertEquals(cap.body(1).model, "gpt-image-2.5-flare", "drawn as the picture was made")
                    cap.step()
                    TestRunner:assertEquals(cap.record().provenance, "Drawn from your edit of an earlier picture's prompt. Prompt written by m.")
                    TestRunner:assertEquals(cap.record().prompt, "Mara stands still.")
                end)
                -- a plain prompt's edit in another style: its own words for that
                withPicture({ features = today(), entry = recorded({ prompt = "An ink drawing.\n\nMara ran." }) }, function(ui, cap, item, ctx)
                    Actions.editPrompt(item, ctx)
                    ui:type("An ink drawing.\n\nMara sat.")
                    ui:tap("OK")
                    ui:tap("Style: Ink drawing ▾")
                    ui:tap("Watercolor")
                    TestRunner:assert(ui:has("Prompt: Your edit, with the new style ▾"), cap.says())
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(cap.body(1).prompt, "A watercolor painting.\n\nMara sat.")
                end)
            end)
        end)
        TestRunner:test("Regenerate…: Fit my screen fits the screen it fitted then; what an older record lacks comes from the settings", function()
            withApikeys(KEYS, function()
                -- drawn upright on a 600x800 screen; the reader now holds the device sideways (the stand-in's 800x600)
                withPicture({ features = today(), entry = recorded({ shape = "fit", screen = { w = 600, h = 800 } }) }, function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    TestRunner:assert(ui:has("Shape: Fit my screen ▾"), cap.says())
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(cap.body(1).size, "1152x1536", "the upright screen's own proportions")
                    cap.step()
                    TestRunner:assertEquals(cap.record().screen.w .. "x" .. cap.record().screen.h, "600x800", "kept with the new picture")
                end)
                withPicture({ features = today(), entry = recorded() }, function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    ui:tap("Shape: Portrait ▾")
                    ui:tap("Fit my screen")
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(cap.body(1).size, "1536x1152", "picked now: the screen as it is held now")
                end)
                -- before Shape, Detail and Style were kept
                withPicture({ features = today(), entry = { prompt = "Create an illustration of a lamp.", kinds = {}, provider = "openai",
                        model = "gpt-image-2.5-flare" } }, function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    TestRunner:assert(ui:has("Shape: Landscape ▾") and ui:has("Detail: Best ▾") and ui:has("Style: Book illustration ▾"),
                        cap.says())
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(cap.body(1).size .. "," .. cap.body(1).quality, "1536x1024,xhigh")
                    TestRunner:assertEquals(cap.body(1).prompt, "Create an illustration of a lamp.", "the Style in the settings restyles nothing")
                end)
                -- a model the provider has replaced since: the one that took its place
                withPicture({ features = today(), entry = recorded({ model = "gpt-image-1" }) }, function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    TestRunner:assert(ui:has("Model: gpt-image-2.5-flare ▾"), cap.says())
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(cap.body(1).model, "gpt-image-2.5-flare")
                    cap.step()
                    TestRunner:assertEquals(cap.record().model, "gpt-image-2.5-flare", "the record names who really drew it")
                end)
                -- a style in the reader's own words, a layout: both come back as they were
                withPicture({ features = today(), entry = recorded({ style = "a map or diagram, in this style: chalk on slate" }) },
                        function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    TestRunner:assert(ui:has("Style: Custom (chalk on sla… ▾"), cap.says())
                    TestRunner:assert(ui:has("Layout: Map or diagram ▾") and ui:has("Prompt: As it is ▾"), cap.says())
                end)
            end)
        end)
        TestRunner:test("Regenerate…: a server that drew it stands in the window while it is the reader's Provider, with the model it drew with", function()
            withApikeys({ openai = "sk-real-key" }, function()
                local entry = recorded({ provider = LOCAL.id, provider_name = "My LocalAI", model = "flux.1-dev" })
                local picked = customFeatures(LOCAL, today({ image_gen_provider = LOCAL.id, ["image_gen_model_" .. LOCAL.id] = "sdxl-turbo" }))
                withPicture({ features = picked, entry = entry }, function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    TestRunner:assert(ui:has("Provider: My LocalAI ▾") and ui:has("Model: flux.1-dev ▾"), cap.says())
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(cap.requests[1].url, "http://192.168.1.10:8080/v1/images/generations")
                    TestRunner:assertEquals(cap.body(1).model .. "," .. cap.body(1).size, "flux.1-dev,1024x1536")
                    TestRunner:assertEquals(picked["image_gen_model_" .. LOCAL.id], "sdxl-turbo", "the setting stays")
                end)
                -- drawn with the server's own model: none is named again
                withPicture({ features = picked, entry = recorded({ provider = LOCAL.id, model = false }) }, function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    TestRunner:assert(ui:has("Model: Server default ▾"), cap.says())
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(cap.body(1).model, nil)
                end)
                -- no longer the reader's pick: it never draws unpicked, so the window opens at who does
                withPicture({ features = customFeatures(LOCAL, today({ image_gen_provider = "openai" })), entry = entry },
                        function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    TestRunner:assert(ui:has("Provider: OpenAI ▾") and ui:has("Model: gpt-image-2.6-flare ▾"), cap.says())
                    TestRunner:assert(ui:has("Shape: Portrait ▾") and ui:has("Detail: Standard ▾"), "the rest as it was made: " .. cap.says())
                    ui:tap("Provider: OpenAI ▾")
                    ui:tap("My LocalAI")
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(cap.requests[1].url, "http://192.168.1.10:8080/v1/images/generations", "picked here: asked")
                end)
            end)
        end)
        TestRunner:test("Regenerate…: a provider without its key asks for it; Cancel comes back to the window as it was", function()
            withApikeys({ openai = "sk-real-key" }, function()
                local features = today()
                withPicture({ features = features, entry = recorded() }, function(ui, cap, item, ctx, plugin)
                    local asked
                    function plugin:showApiKeyDialog(provider, name, optional, on_change, append, on_cancel)
                        asked = { provider = provider, name = name, optional = optional, on_change = on_change, append = append,
                            on_cancel = on_cancel }
                    end
                    Actions.regenerate(item, ctx)
                    ui:tap("Provider: OpenAI ▾")
                    ui:tap("Gemini")
                    ui:tap("Shape: Portrait ▾")
                    ui:tap("Square")
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(asked.provider .. "," .. asked.name .. "," .. tostring(asked.optional), "gemini,Gemini,false")
                    TestRunner:assertEquals(#cap.requests .. "," .. tostring(cap.started), "0,nil", "nothing starts without it")
                    asked.on_cancel()
                    TestRunner:assert(ui:has("Provider: Gemini ▾") and ui:has("Shape: Square ▾"), "every pick is still there: " .. cap.says())
                    ui:tap("Regenerate")
                    -- the key box saves a key for good, in the settings
                    features.api_keys = { gemini = "gm-real-key" }
                    asked.on_change()
                    TestRunner:assertEquals(#cap.requests, 1)
                    TestRunner:assert(cap.requests[1].url:find("googleapis.com", 1, true), cap.requests[1].url)
                    TestRunner:assertEquals(features.image_gen_provider, "gemini")
                    TestRunner:assertEquals(features.image_gen_shape, "landscape", "the picks are still no settings")
                end)
            end)
        end)
        TestRunner:test("Regenerate…: with nobody to draw it, who makes images is asked first, and the window follows the answer", function()
            withApikeys({}, function()
                local features = { api_keys = {} }
                withPicture({ features = features, entry = recorded() }, function(ui, cap, item, ctx, plugin)
                    function plugin:showApiKeyDialog(provider, _name, _optional, on_change)
                        features.api_keys[provider] = "a-real-key"
                        on_change()
                    end
                    Actions.regenerate(item, ctx)
                    TestRunner:assert(ui:top().title:find("Make images with:", 1, true), ui:top().title)
                    ui:tap("Gemini (no key)")
                    TestRunner:assertEquals(features.image_gen_provider, "gemini", "that answer is the Provider setting, as it says")
                    TestRunner:assertEquals(ui:top().title, "Regenerate this picture")
                    TestRunner:assert(ui:has("Provider: Gemini ▾") and ui:has("Shape: Portrait ▾"), cap.says())
                end)
            end)
        end)
        TestRunner:test("Regenerate…: what the prompt carries is asked for once more; Cancel comes back to the window", function()
            withApikeys(KEYS, function()
                withPicture({ features = today({ nearby_text_sharing = "ask" }), entry = recorded({ kinds = { "nearby_text" } }) },
                        function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    ui:tap("Shape: Portrait ▾")
                    ui:tap("Square")
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(#cap.requests, 0, "nothing sent before the answer")
                    TestRunner:assert(ui:top().title:find("Regenerate will send to OpenAI:", 1, true), ui:top().title)
                    TestRunner:assert(not cap.says():find("Continue without", 1, true), cap.says())
                    ui:tap("Cancel")
                    TestRunner:assertEquals(ui:top().title, "Regenerate this picture")
                    TestRunner:assert(ui:has("Shape: Square ▾"), cap.says())
                    ui:tap("Regenerate")
                    ui:tap("Allow once")
                    TestRunner:assertEquals(#cap.requests, 1)
                    TestRunner:assertEquals(cap.body(1).size, "1024x1024")
                end)
            end)
        end)
        TestRunner:test("Regenerate…: a prompt that could not be rewritten draws nothing; try again, or back to the window", function()
            withApikeys(KEYS, function()
                withPicture({ features = today(), entry = recorded({ prompt = WRITTEN, written = true }),
                        writer = function(n) return n == 3 and "A woman runs along black rocks, in pencil." end }, function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    ui:tap("Style: Ink drawing ▾")
                    ui:tap("Pencil sketch")
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(#cap.requests, 0)
                    TestRunner:assert(ui:top().title:find("so nothing was drawn.", 1, true), ui:top().title)
                    TestRunner:assertEquals(cap.says(), "Try again | Back to the settings… | Close")
                    ui:tap("Back to the settings…")
                    TestRunner:assert(ui:has("Style: Pencil sketch ▾") and ui:has("Prompt: Rewritten by AI ▾"), cap.says())
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(#cap.writers, 2)
                    ui:tap("Try again")
                    TestRunner:assertEquals(#cap.writers, 3)
                    TestRunner:assertEquals(cap.body(1).prompt, PENCIL)
                end)
            end)
        end)
        TestRunner:test("Regenerate in background: the same picture, asked for behind the page from its start", function()
            withApikeys(KEYS, function()
                local real = ImageGenerator.regenerate
                local got = {}
                local ok, err = pcall(withPicture, { features = today(), entry = recorded() }, function(ui, _cap, item, ctx)
                    ImageGenerator.regenerate = function(spec) got[#got + 1] = spec end
                    Actions.regenerate(item, ctx)
                    ui:tap("Regenerate in background")
                    Actions.regenerate(item, ctx)
                    ui:tap("Regenerate")
                end)
                ImageGenerator.regenerate = real
                if not ok then error(err, 0) end
                TestRunner:assertEquals(got[1].start_away, true)
                TestRunner:assertEquals(got[1].prompt .. "," .. got[1].features.image_gen_provider,
                    "Mara ran.\n\nStyle: an ink drawing.,openai")
                TestRunner:assertEquals(got[2].start_away, nil)
            end)
        end)
        TestRunner:test("an OpenRouter model picked from the catalog: what it takes is kept with the picture, for after another pick", function()
            local caps = { model = "x-ai/grok-imagine-image-2.0", name = "xAI: Grok Imagine", ratios = { "1:1", "3:4", "auto" },
                resolutions = { "1K", "2K" }, qualities = { "low", "medium" }, references = true }
            local picked = { image_gen_openrouter_caps = caps }
            local kept = ImageGenerator.catalogCaps("openrouter", caps.model, picked)
            TestRunner:assertEquals(kept.model, caps.model)
            TestRunner:assertEquals(table.concat(kept.ratios, ",") .. " " .. table.concat(kept.resolutions, ",") .. " "
                .. table.concat(kept.qualities, ","), "1:1,3:4,auto 1K,2K low,medium")
            TestRunner:assertEquals(kept.references, true, "whether it takes a picture (B1082)")
            TestRunner:assertEquals(kept.name, nil, "the lists a request reads, nothing else")
            TestRunner:assert(kept.ratios ~= caps.ratios, "a copy: the record does not hold the settings' own table")
            TestRunner:assertEquals(ImageGenerator.catalogCaps("openrouter", "meta/muse-image", picked), nil, "another model's lists")
            TestRunner:assertEquals(ImageGenerator.catalogCaps("openrouter", "openai/gpt-image-2.6-flare",
                { image_gen_openrouter_caps = { model = "openai/gpt-image-2.6-flare", ratios = { "1:1" } } }), nil,
                "a listed model's lists are the plugin's own")
            TestRunner:assertEquals(ImageGenerator.catalogCaps("openai", caps.model, picked), nil, "OpenRouter's alone")
            TestRunner:assertEquals(ImageGenerator.catalogCaps("openrouter", caps.model, {}), nil)
            withApikeys({ openrouter = "or-real-key" }, function()
                local made
                withTransport({ respond = function() return 200, PICTURE end }, function(cap)
                    ImageGenerator._askAndRun("openrouter", "Mara ran.", config({ image_gen_writer = false,
                        image_gen_model_openrouter = caps.model, image_gen_openrouter_caps = caps,
                        image_gen_shape = "portrait", image_gen_detail = "best" }), mockSettings({}), nil, {})
                    cap.step()
                    made = cap.saved.meta
                    TestRunner:assertEquals(made.model, caps.model)
                    TestRunner:assertEquals(made.caps and made.caps.model, caps.model, "kept with the picture")
                    TestRunner:assertEquals(made.detail, "best")
                end)
                -- the reader has picked another model since: the settings know that model's lists alone
                local features = today({ image_gen_provider = "openrouter", image_gen_model_openrouter = "meta/muse-image",
                    image_gen_openrouter_caps = { model = "meta/muse-image", ratios = { "1:1" } } })
                withPicture({ features = features, entry = recorded({ provider = "openrouter", model = caps.model, detail = "best",
                        caps = made.caps }) }, function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    TestRunner:assert(ui:has("Model: x-ai/grok-imagine-image-2.0 ▾") and ui:has("Detail: Best ▾"), cap.says())
                    ui:tap("Regenerate")
                    local body = cap.body(1)
                    TestRunner:assertEquals(body.model, caps.model)
                    TestRunner:assertEquals(body.aspect_ratio, "3:4", "upright, as it was: the nearest it lists")
                    TestRunner:assertEquals(body.quality .. "," .. body.resolution, "medium,2K", "Best, as it was")
                    cap.step()
                    TestRunner:assertEquals(cap.record().caps.model, caps.model, "and the new one keeps them too")
                    TestRunner:assertEquals(features.image_gen_openrouter_caps.model, "meta/muse-image", "the setting stays")
                end)
                -- the control: a record without them can name neither to the model
                withPicture({ features = features, entry = recorded({ provider = "openrouter", model = caps.model, detail = "best" }) },
                        function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(cap.body(1).aspect_ratio, nil)
                    TestRunner:assertEquals(cap.body(1).quality, nil)
                end)
                -- lists kept for another model than the record names are not used
                withPicture({ features = today({ image_gen_provider = "openrouter" }), entry = recorded({ provider = "openrouter",
                        model = "meta/muse-image", detail = "best", caps = made.caps }) }, function(ui, cap, item, ctx)
                    Actions.regenerate(item, ctx)
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(cap.body(1).model, "meta/muse-image")
                    TestRunner:assertEquals(cap.body(1).aspect_ratio, nil)
                end)
            end)
            withImageIndex(function()
                ImageGenerator.recordImage("c.png", nil, "p", nil, { provider = "openrouter", model = caps.model, caps = kept })
                ImageGenerator.recordImage("d.png", nil, "p", nil, { caps = "lists" })
                local index = ImageGenerator.readIndex()
                TestRunner:assertEquals(index["c.png"].caps.model, caps.model)
                TestRunner:assertEquals(index["c.png"].caps.ratios[2], "3:4", "read back from the index file")
                TestRunner:assertEquals(index["d.png"].caps, nil, "only a table")
            end)
        end)

        -- The gallery as a reader opens it (no touch screen: the list of
        -- names), the hold fired through the list's own handler. The flow
        -- recorder holds the windows; the list itself and the picture popup
        -- are stand-ins.
        local function withGallery(pictures, features, fn)
            local Recorder = require("tests.lib.ui_recorder")
            local names = { "ui/widget/menu", "ui/widget/confirmbox", "apps/reader/readerui", "apps/filemanager/filemanager",
                "ui/network/manager", "koassistant.images.image_options", "koassistant.images.image_browser" }
            local saved = {}
            for _idx, n in ipairs(names) do saved[n] = package.loaded[n] end
            local real_regenerate = ImageGenerator.regenerate
            local got = { runs = {} }
            local plugin = pluginWith(features)
            plugin.configuration = { provider = "anthropic", features = features }
            plugin.showQuickSettingsPopup = function(_self, title, items) got.list = { title = title, items = items } end
            package.loaded["ui/widget/menu"] = { new = function(_cls, o) return o end }
            package.loaded["ui/widget/confirmbox"] = saved["ui/widget/confirmbox"] or {}
            package.loaded["apps/reader/readerui"] = {}
            package.loaded["apps/filemanager/filemanager"] = { instance = { koassistant = plugin } }
            package.loaded["ui/network/manager"] = { runWhenConnected = function(_self, run) run() end }
            package.loaded["koassistant.images.image_options"] = { show = function(_plugin, spec) got.panel = spec end }
            package.loaded["koassistant.images.image_browser"] = nil
            ImageGenerator.regenerate = function(spec) got.runs[#got.runs + 1] = spec end
            -- the editor sizes itself by the screen, which the shared stand-in cannot do
            local screen = require("device").screen
            local real_scale = rawget(screen, "scaleBySize")
            screen.scaleBySize = real_scale or function(_self, px) return px end
            local ui
            local ok, err = pcall(withImageIndex, function()
                -- (made one after the other, by their names)
                local made = {}
                for name in pairs(pictures) do made[#made + 1] = name end
                table.sort(made)
                for i, name in ipairs(made) do
                    local entry = pictures[name]
                    touchFile(name)
                    require("libs/libkoreader-lfs").touch(IMAGES_DIR .. "/" .. name, 1700000000 + i)
                    ImageGenerator.recordImage(name, nil, entry.prompt, entry.provenance, entry)
                end
                ui = Recorder.install()
                require("koassistant.images.image_browser").show({})
                local gallery = ui:top()
                -- the hold view of a picture, by its file name; version = the
                -- one with that number among the pictures its row stands for
                function got.hold(name, version)
                    local text = name:gsub("%.%w+$", "")
                    for _idx, row in ipairs(gallery.item_table) do
                        if version and row.text:gsub(" %(%d+%)$", "") == text and row.text ~= text then
                            row.callback()
                            local list = ui:top()
                            return list.onMenuHold(list, list.item_table[version])
                        elseif not version and row.text:gsub(" %(%d+%)$", "") == text then
                            return gallery.onMenuHold(gallery, row)
                        end
                    end
                    error("no picture " .. name, 2)
                end
                fn(ui, got, plugin)
            end)
            if ui then ui:restore() end
            screen.scaleBySize = real_scale
            ImageGenerator.regenerate = real_regenerate
            for _idx, n in ipairs(names) do package.loaded[n] = saved[n] end
            if not ok then error(err, 0) end
        end
        TestRunner:test("the gallery's long press: what can be asked of a picture, by what its record says (B1082, B1084)", function()
            withApikeys(KEYS, function()
                local features = today()
                withGallery({
                    ["a.jpg"] = recorded({ description = "Mara ran\nto the gate." }),
                    ["b.jpg"] = recorded({ description = "Mara ran\nto the gate.", from = "a.jpg", stack = "a.jpg",
                        changes = { "at night", "without the hat" } }),
                    ["c.jpg"] = { from = "gone.jpg", stack = "gone.jpg", changes = { "at night" }, provider = "openai", model = "m" },
                    ["d.jpg"] = {},
                }, features, function(ui, got)
                    -- how it was made, and the four things to do with it, whoever would draw it now
                    -- (b.jpg was made from it: the two are one row, b.jpg on top)
                    got.hold("b.jpg", 1)
                    local view = ui:top()
                    TestRunner:assertEquals(view._widget, "ui/widget/textviewer")
                    TestRunner:assert(view.text:find("^Drawn by OpenAI / gpt%-image%-2%.5%-flare%.\n"
                        .. "Style: Ink drawing · Shape: Portrait · Detail: Standard\n"), view.text)
                    TestRunner:assertEquals(view.title, "Mara ran to the gate.", "what it is of, not what its file is called")
                    TestRunner:assertEquals(view.text:match("[^\n]*$"), "File: a.jpg", "which ends the text")
                    -- (words selected here go with no word of the passage)
                    TestRunner:assertEquals(view._koassistant_window.title, "Generated Images")
                    TestRunner:assertEquals(table.concat(ui:texts(), " | "),
                        "Change picture… | Regenerate… | Edit prompt… | Delete image…")
                    ui:tap("Regenerate…")
                    TestRunner:assertEquals(got.panel.title, "Regenerate this picture")
                    TestRunner:assert(ui.UIManager:isWidgetShown(view), "looking at the window closes nothing")
                    got.panel.actions[1].callback()
                    TestRunner:assertEquals(#got.runs, 1)
                    TestRunner:assert(not ui.UIManager:isWidgetShown(view), "a run does")
                    TestRunner:assertEquals(got.runs[1].prompt, "Mara ran.\n\nStyle: an ink drawing.")
                    TestRunner:assertEquals(got.runs[1].restyle, nil)
                    TestRunner:assertEquals(got.runs[1].features.image_gen_provider, "openai", "who drew it")
                    TestRunner:assertEquals(features.image_gen_provider, "gemini", "the setting stays")

                    got.hold("b.jpg", 1)
                    ui:tap("Edit prompt…")
                    TestRunner:assertEquals(ui:top().title, "Edit prompt")
                    ui:type("Mara ran at dusk.")
                    ui:tap("OK")
                    got.panel.actions[1].callback()
                    TestRunner:assertEquals(got.runs[2].prompt .. "," .. tostring(got.runs[2].edited), "Mara ran at dusk.,true")

                    -- a changed picture: what was asked for is told, and it is drawn again by changing the one before it
                    got.hold("b.jpg")
                    view = ui:top()
                    TestRunner:assert(view.text:find("at night", 1, true) and view.text:find("without the hat", 1, true), view.text)
                    TestRunner:assert(not view.text:find("Style: Ink drawing", 1, true), "the first picture's style is not said of it: " .. view.text)
                    TestRunner:assertEquals(table.concat(ui:texts(), " | "),
                        "Change picture… | Regenerate… | Versions (2)… | Edit prompt… | Delete image…")
                    ui:tap("Regenerate…")
                    TestRunner:assertEquals(ui:top().title .. ": " .. ui:top():getInputText(), "Change the picture: without the hat")
                    ui.UIManager:close(ui:top())

                    -- one without a prompt whose first picture is gone: there is nothing to draw again
                    got.hold("c.jpg")
                    TestRunner:assertEquals(table.concat(ui:texts(), " | "), "Change picture… | Regenerate… | Delete image…")
                    local ok, err = pcall(ui.tap, ui, "Regenerate…")
                    TestRunner:assert(not ok and tostring(err):find("the button is disabled", 1, true), tostring(err))
                    -- nothing on record at all: the two that need no record
                    got.hold("d.jpg")
                    TestRunner:assertEquals(ui:top()._widget, "ui/widget/buttondialog")
                    TestRunner:assertEquals(ui:top().title, "d", "all there is to say of it: what its file is named after")
                    TestRunner:assertEquals(table.concat(ui:texts(), " | "), "Change picture… | Delete image…")
                    ui:tap("Change picture…")
                    TestRunner:assertEquals(ui:top().title, "Change the picture")
                    TestRunner:assert(ui:has("Provider: Gemini ▾"), "nobody on record drew it: who draws now, " .. table.concat(ui:texts(), " | "))
                end)
            end)
        end)
        TestRunner:test("holdText: the Style, the Shape and the Detail on record, in the Settings rows' words", function()
            local B = loadBrowser()
            TestRunner:assertEquals(B.holdText({ prompt = "P", provider = "openai", model = "m1", shape = "fit", detail = "draft" }),
                "Drawn by OpenAI / m1.\nShape: Fit my screen · Detail: Draft\nP")
            TestRunner:assertEquals(B.holdText({ prompt = "P", provider = "xai", model = "m2", shape = "square" }),
                "Drawn by xAI (Grok) / m2.\nShape: Square\nP", "a model with one quality kept no Detail")
            TestRunner:assertEquals(B.holdText({ prompt = "P", provider = "openai", model = "m1", shape = "panorama" }),
                "Drawn by OpenAI / m1.\nP", "a value nobody lists is not shown")
            TestRunner:assertEquals(B.holdText({ prompt = "P", provider = "openai", model = "m1", style = "an ink drawing", shape = "fit" }),
                "Drawn by OpenAI / m1.\nStyle: Ink drawing · Shape: Fit my screen\nP")
        end)

        -- A picture drawn again puts its own sentence before its source's whole
        -- line: drawn again five times, it said so five times
        local AGAIN = "Drawn again from an earlier picture's prompt."
        local EDIT = "Drawn from your edit of an earlier picture's prompt."
        local RESTYLED = "Prompt restyled by gpt-6.1-terra."
        local SOURCE = "Prompt written by gpt-6.1-terra from: the passage, the text around it."
        local function styled(name) return "Drawn again in another style (" .. name .. ") from an earlier picture's prompt." end
        local function line(...) return table.concat({ ... }, " ") end

        TestRunner:test("tidyProvenance: a picture drawn again says so once, and keeps what still describes its prompt", function()
            local tidy = ImageGenerator.tidyProvenance
            -- the sentences the rounds write and the ones found again are the same words
            TestRunner:assertEquals(ImageGenerator.redrawnSentence("again"), AGAIN)
            TestRunner:assertEquals(ImageGenerator.redrawnSentence("edit"), EDIT)
            TestRunner:assertEquals(ImageGenerator.redrawnSentence("style", "Watercolor"), styled("Watercolor"))
            TestRunner:assertEquals(ImageGenerator.redrawnSentence("restyled", "gpt-6.1-terra"), RESTYLED)
            local FAILED = ImageGenerator.redrawnSentence("failed", "HTTP 500: upstream down")
            TestRunner:assertEquals(FAILED, "The prompt writer failed (HTTP 500: upstream down), so the style was added as a line.")
            -- nothing to trim
            TestRunner:assertEquals(tidy(nil), nil)
            TestRunner:assertEquals(tidy(""), "")
            TestRunner:assertEquals(tidy(SOURCE), SOURCE)
            TestRunner:assertEquals(tidy(line(AGAIN, SOURCE)), line(AGAIN, SOURCE))
            -- drawn again three times
            TestRunner:assertEquals(tidy(line(AGAIN, AGAIN, AGAIN, SOURCE)), line(AGAIN, SOURCE))
            TestRunner:assertEquals(tidy(line(AGAIN, AGAIN)), AGAIN, "a prompt nobody wrote: the sentence alone")
            -- the reader's edit stays, once
            TestRunner:assertEquals(tidy(line(AGAIN, EDIT, SOURCE)), line(AGAIN, EDIT, SOURCE), "drawn again from the reader's edit")
            TestRunner:assertEquals(tidy(line(EDIT, AGAIN, EDIT, SOURCE)), line(EDIT, SOURCE), "edited twice")
            -- a restyle: the newest round's words; of an older one only who restyled the prompt
            TestRunner:assertEquals(tidy(line(styled("Woodcut"), RESTYLED, styled("Watercolor"), RESTYLED, AGAIN, SOURCE)),
                line(styled("Woodcut"), RESTYLED, SOURCE), "restyled twice: the style it has")
            TestRunner:assertEquals(tidy(line(AGAIN, styled("Watercolor"), RESTYLED, SOURCE)), line(AGAIN, RESTYLED, SOURCE),
                "a model's id holds dots: its sentence ends at the last one")
            TestRunner:assertEquals(tidy(line(AGAIN, EDIT, styled("Ink drawing"), RESTYLED, AGAIN, SOURCE)),
                line(AGAIN, EDIT, RESTYLED, SOURCE))
            TestRunner:assertEquals(tidy(line(AGAIN, styled("Watercolor"), FAILED, SOURCE)), line(AGAIN, FAILED, SOURCE))
            -- a style the reader typed, with a bracket and a full stop of its own
            local typed = styled("Custom (oil on canvas, rough. Thick paint)")
            TestRunner:assertEquals(tidy(line(typed, AGAIN, typed, SOURCE)), line(typed, SOURCE))
            -- the first picture's own line is never taken for a round's, though the writer failed there too
            local FRAMED = "The prompt writer failed (no answer), so the picture was made from the passage as it is."
            TestRunner:assertEquals(tidy(line(AGAIN, AGAIN, FRAMED)), line(AGAIN, FRAMED))
            TestRunner:assertEquals(tidy(FRAMED), FRAMED)
            -- the lines under the first stay, the same one once
            local LEFT = "Left out by your privacy settings: the text around it."
            local SENT = "Sent to xAI (Grok) after OpenAI refused the picture."
            TestRunner:assertEquals(tidy(line(AGAIN, AGAIN, SOURCE) .. "\n" .. LEFT .. "\n" .. SENT .. "\n" .. SENT),
                line(AGAIN, SOURCE) .. "\n" .. LEFT .. "\n" .. SENT)
            TestRunner:assertEquals(tidy(line(AGAIN, AGAIN) .. "\n" .. SENT), AGAIN .. "\n" .. SENT,
                "no writer's line: the next line follows at once")
            -- a tidy line stays as it is
            for _idx, text in ipairs({ line(AGAIN, EDIT, RESTYLED, SOURCE), line(styled("Woodcut"), RESTYLED, SOURCE),
                    line(AGAIN, SOURCE) .. "\n" .. LEFT .. "\n" .. SENT }) do
                TestRunner:assertEquals(tidy(text), text)
            end
            -- a sentence in other words (another language's, or the reader's own text) is left alone
            local other = "Nochmal gezeichnet. Nochmal gezeichnet. " .. SOURCE
            TestRunner:assertEquals(tidy(other), other)
        end)
        TestRunner:test("drawn again from a picture that was drawn again: the new picture's record says so once", function()
            withApikeys(KEYS, function()
                local function provenance(entry, spec, writer)
                    local out, writers
                    withTransport({ respond = anyPicture, writer = writer }, function(cap)
                        spec.name, spec.prompt, spec.entry = "x.jpg", spec.prompt or entry.prompt, entry
                        ImageGenerator._regenerateImpl(spec, config(today()), mockSettings({}))
                        writers = #cap.writers
                        cap.step()
                        out = cap.saved.provenance
                    end)
                    return out, writers
                end
                -- from a copy, and from a picture that already carries the pile
                for _idx, before in ipairs({ line(AGAIN, SOURCE), line(AGAIN, AGAIN, AGAIN, SOURCE) }) do
                    TestRunner:assertEquals(provenance(recorded({ provenance = before }), {}), line(AGAIN, SOURCE))
                end
                local piled = line(AGAIN, AGAIN, SOURCE)
                -- the reader's edit of a copy
                TestRunner:assertEquals(provenance(recorded({ provenance = piled }), { prompt = "My own words.", edited = true }),
                    line(EDIT, SOURCE))
                -- in another style: that round's sentence, and the copy before it gone
                TestRunner:assertEquals(provenance(recorded({ provenance = piled }), { restyle = "swap" }),
                    line(styled("Watercolor"), SOURCE))
                -- a prompt the writer wrote, restyled by the writer; then that picture drawn again as it is
                local restyled, writers = provenance(recorded({ written = true, provenance = line(AGAIN, SOURCE) }), { restyle = "ai" },
                    function() return "A watercolor of Mara running." end)
                TestRunner:assertEquals(writers, 1)
                local who = restyled:match("Prompt restyled by (%S+)%. ")
                TestRunner:assert(who ~= nil, "the restyle names its model: " .. restyled)
                TestRunner:assertEquals(restyled, line(styled("Watercolor"), "Prompt restyled by " .. who .. ".", SOURCE))
                TestRunner:assertEquals(ImageGenerator.tidyProvenance(line(AGAIN, restyled)),
                    line(AGAIN, "Prompt restyled by " .. who .. ".", SOURCE), "and its copy keeps who restyled it")
            end)
        end)
        TestRunner:test("a picture that carries the pile is shown with each round's words once", function()
            local B = loadBrowser()
            TestRunner:assertEquals(B.holdText({ prompt = "P", provenance = line(AGAIN, AGAIN, AGAIN, SOURCE) }),
                line(AGAIN, SOURCE) .. "\n\nP")
            TestRunner:assertEquals(ImageGenerator.promptShown("P", line(EDIT, AGAIN, EDIT, SOURCE)), line(EDIT, SOURCE) .. "\n\nP",
                "the caption under the picture too")
            TestRunner:assertEquals(ImageGenerator.promptShown("P", nil), "P")
        end)

        print("  [Change picture…: the reader's words and the picture itself go to the model (B1082)]")
        TestRunner:test("which models change a picture: known to, known not to, or nobody can say", function()
            local function can(provider, model, features) return tostring(Change.can(provider, model, features)) end
            for _idx, provider in ipairs({ "openai", "gemini" }) do
                for _i, id in ipairs(ModelLists.getImageModels(provider)) do TestRunner:assertEquals(can(provider, id), "true", id) end
                TestRunner:assertEquals(can(provider, "a-model-of-next-year"), "nil")
            end
            TestRunner:assertEquals(can("xai", "grok-imagine-image-2.0"), "true")
            TestRunner:assertEquals(can("xai", "grok-imagine-image"), "nil", "xAI's page on changes names 2.0 alone")
            local draws_only = {}
            for _idx, id in ipairs(ModelLists.getImageModels("replicate")) do
                if can("replicate", id) ~= "true" then draws_only[#draws_only + 1] = id .. "=" .. can("replicate", id) end
            end
            TestRunner:assertEquals(table.concat(draws_only, " "),
                "black-forest-labs/flux-schnell=false prunaai/z-image-turbo=false", "seven of the nine take a picture")
            TestRunner:assertEquals(can("replicate", "somebody/their-model"), "false",
                "a typed one: which of its inputs a picture goes in is not known, and Replicate says nothing of one it does not know")
            TestRunner:assertEquals(can("openrouter", "openai/gpt-image-2.5-flare"), "true")
            local caps = { model = "x-ai/new-image", references = true }
            TestRunner:assertEquals(can("openrouter", caps.model, { image_gen_openrouter_caps = caps }), "true", "its catalog says so")
            TestRunner:assertEquals(can("openrouter", caps.model, { image_gen_openrouter_caps = { model = caps.model, references = false } }),
                "false")
            TestRunner:assertEquals(can("openrouter", caps.model, { image_gen_openrouter_caps = { model = caps.model } }), "nil",
                "picked before that was kept")
            TestRunner:assertEquals(can("nanogpt", "qwen-image-2.1/edit"), "true", "the one a change was drawn with")
            TestRunner:assertEquals(can("nanogpt", "flux.1-dev"), "nil", "a server's own: nobody knows before it is tried")
            TestRunner:assertEquals(can(LOCAL.id, "flux.1-dev"), "nil")
            TestRunner:assertEquals(can(LOCAL.id, nil), "nil")
        end)
        TestRunner:test("which model a provider changes a picture with: the one that drew it, the one set, the provider's own for it", function()
            local function made(provider, model, more)
                local e = { provider = provider, model = model }
                for k, v in pairs(more or {}) do e[k] = v end
                return e
            end
            local function model(provider, features, entry)
                local id, known = Change.modelFor(provider, features, entry)
                return tostring(id) .. "," .. tostring(known)
            end
            TestRunner:assertEquals(model("openai", { image_gen_model_openai = "gpt-image-2" }, made("openai", "gpt-image-2.5-flare")),
                "gpt-image-2.5-flare,true", "the picture stays in the hand that drew it")
            TestRunner:assertEquals(model("openai", { image_gen_model_openai = "gpt-image-2" }, made("gemini", "gemini-3-pro-image")),
                "gpt-image-2,true", "another provider's picture: the model set")
            TestRunner:assertEquals(model("openai", {}, made("openai", "gpt-image-1")), "gpt-image-2.6-flare,true", "one that is gone")
            TestRunner:assertEquals(model("replicate", {}, made("replicate", "black-forest-labs/flux-schnell")),
                "black-forest-labs/flux-3.1-image,true", "a model that only draws: the provider's own for changes")
            TestRunner:assertEquals(model("replicate", { image_gen_model_replicate = "bytedance/seedream-4.5" }), "bytedance/seedream-4.5,true")
            TestRunner:assertEquals(model("replicate", { image_gen_model_replicate = "somebody/their-model" }),
                "black-forest-labs/flux-3.1-image,true", "a typed ID there cannot be asked")
            TestRunner:assertEquals(model("xai", {}), "grok-imagine-image-2.0,true")
            TestRunner:assertEquals(model("nanogpt", { image_gen_model_nanogpt = "z-image-turbo" }, made("nanogpt", "z-image-turbo")),
                "qwen-image-2.1/edit,true", "a server whose models are typed: the one tried there")
            TestRunner:assertEquals(model("nanogpt", { [Change.modelKey("nanogpt")] = "their-edit-model" }), "their-edit-model,false",
                "the reader's own for changes goes before it")
            TestRunner:assertEquals(model(LOCAL.id, { ["image_gen_model_" .. LOCAL.id] = "sdxl" }, made(LOCAL.id, "flux.1-dev")),
                "flux.1-dev,false")
            TestRunner:assertEquals(model(LOCAL.id, {}), "nil,false", "none named: the server's own")
            -- a catalog model that drew it, with what it takes on the record
            local caps = { model = "x-ai/new-image", references = true }
            TestRunner:assertEquals(model("openrouter", {}, made("openrouter", caps.model, { caps = caps })), "x-ai/new-image,true")
            TestRunner:assertEquals(model("openrouter", {}, made("openrouter", caps.model,
                { caps = { model = caps.model, references = false } })), "openai/gpt-image-2.5-flare,true")

            -- the list: the provider's models that change a picture, and the ones in use where nobody knows
            local function choices(...)
                local list_, typed = Change.choices(...)
                return table.concat(list_, " ") .. "," .. tostring(typed)
            end
            TestRunner:assertEquals(choices("xai", {}, made("xai", "grok-imagine-image")), "grok-imagine-image-2.0 grok-imagine-image,false")
            TestRunner:assert(not choices("replicate", { image_gen_model_replicate = "somebody/their-model" }):find("flux-schnell", 1, true)
                and not choices("replicate", { image_gen_model_replicate = "somebody/their-model" }):find("somebody", 1, true),
                "never one that cannot be asked")
            TestRunner:assertEquals(choices("nanogpt", { image_gen_model_nanogpt = "z-image-turbo",
                [Change.modelKey("nanogpt")] = "their-edit-model" }, made("nanogpt", "flux.1-dev")),
                "their-edit-model qwen-image-2.1/edit z-image-turbo flux.1-dev,true")
            TestRunner:assertEquals(choices(LOCAL.id, {}), ",true")

            -- who changes it: who drew it, else who draws now, else the first that can
            withApikeys(KEYS, function()
                local function start(entry, features)
                    local provider, id, known = Change.start(entry, features, "anthropic", mockSettings(features))
                    return tostring(provider) .. "," .. tostring(id) .. "," .. tostring(known)
                end
                TestRunner:assertEquals(start(recorded(), today()), "openai,gpt-image-2.5-flare,true")
                TestRunner:assertEquals(start(recorded({ provider = "replicate" }), today()), "gemini,gemini-nano-banana-3,true",
                    "its key is gone: who draws now")
                TestRunner:assertEquals(start(nil, {}), "openai,gpt-image-2.6-flare,true", "nobody on record, nobody set: the first with a key")
                TestRunner:assertEquals(table.concat(Change.providers(today(), "anthropic", mockSettings({})), " "), "openai xai gemini")
                TestRunner:assertEquals(table.concat(Change.providers(customFeatures(LOCAL, { image_gen_provider = LOCAL.id }), "anthropic",
                    mockSettings({})), " "), "openai xai gemini " .. LOCAL.id, "a server while it is picked")
                TestRunner:assertEquals(table.concat(Change.others({ openai = true }, today(), mockSettings({})), " "), "xai gemini")
                -- a provider none of whose models is known to change a picture is not asked for it
                local real = ModelLists._image_models.xai
                ModelLists._image_models.xai = { "grok-imagine-image" }
                local ok, err = pcall(function()
                    TestRunner:assertEquals(model("xai", {}), "false,false")
                    TestRunner:assertEquals(table.concat(Change.others({}, today(), mockSettings({})), " "), "openai gemini")
                    TestRunner:assertEquals(table.concat(Change.providers(today(), "anthropic", mockSettings({})), " "), "openai gemini")
                    TestRunner:assertEquals(start(recorded({ provider = "xai", model = "grok-imagine-image" }), today()),
                        "gemini,gemini-nano-banana-3,true")
                end)
                ModelLists._image_models.xai = real
                if not ok then error(err, 0) end
            end)
            withApikeys({}, function()
                TestRunner:assertEquals(Change.start(recorded(), {}, "anthropic", mockSettings({})), nil, "nobody can")
            end)
        end)
        -- The request that changes a picture and its body as it goes out: the
        -- picture's bytes stand as B64(their number) or in the form as they are
        local function sentBody(provider, model, words, features, bytes)
            local request, body, raw
            withImageIndex(function()
                local mime = require("mime")
                local real = mime.b64
                mime.b64 = function(s) return "B64(" .. #s .. ")" end
                local ok, err = pcall(function()
                    local f = assert(io.open(IMAGES_DIR .. "/a.jpg", "wb"))
                    f:write(bytes or JPEG)
                    f:close()
                    local source = Change.source(IMAGES_DIR .. "/a.jpg")
                    request = Change.request(provider, model, words, features or {}, source)
                    raw = request.fill(BaseHandler.encodeBody(request.body))
                    if raw:sub(1, 1) == "{" then body = require("json").decode(raw) end
                end)
                mime.b64 = real
                if not ok then error(err, 0) end
            end)
            return request, body, raw
        end
        TestRunner:test("each provider gets the reader's words as typed and the picture where it looks for one", function()
            local WORDS = "at night, with \"KOA\" on the door"
            local DATA = "data:image/jpeg;base64,B64(" .. #JPEG .. ")"
            local request, body = sentBody("openai", "gpt-image-2.5-flare", WORDS, { image_gen_detail = "standard" })
            TestRunner:assertEquals(request.url, "https://api.openai.com/v1/images/edits")
            TestRunner:assertEquals(body.prompt, WORDS)
            TestRunner:assertEquals(body.images[1].image_url, DATA)
            TestRunner:assertEquals(body.model .. "," .. body.quality .. "," .. body.moderation, "gpt-image-2.5-flare,medium,low")
            TestRunner:assertEquals(body.size, nil, "no shape: the picture has one")

            request, body = sentBody("xai", "grok-imagine-image-2.0", WORDS, { image_gen_detail = "best", image_gen_shape = "square" })
            TestRunner:assertEquals(request.url, "https://api.x.ai/v1/images/edits")
            TestRunner:assertEquals(body.image.url .. "," .. body.image.type, DATA .. ",image_url")
            local keys = {}
            for k in pairs(body) do keys[#keys + 1] = k end
            table.sort(keys)
            TestRunner:assertEquals(table.concat(keys, ","), "image,model,prompt", "nothing its page does not show")

            request, body = sentBody("gemini", "gemini-nano-banana-3", WORDS, { image_gen_detail = "best", image_gen_shape = "square" }, PNG)
            TestRunner:assert(request.url:find("/gemini-nano-banana-3:generateContent", 1, true), request.url)
            local parts = body.contents[1].parts
            TestRunner:assertEquals(parts[1].inlineData.mimeType .. "," .. parts[1].inlineData.data, "image/png,B64(" .. #PNG .. ")")
            TestRunner:assertEquals(parts[2].text, WORDS, "the words after it")
            TestRunner:assertEquals(body.generationConfig.imageConfig.aspectRatio, nil)
            TestRunner:assertEquals(body.generationConfig.imageConfig.imageSize, "2K")

            request, body = sentBody("openrouter", "openai/gpt-image-2.5-flare", WORDS, { image_gen_shape = "square" })
            TestRunner:assertEquals(body.input_references[1].type .. "," .. body.input_references[1].image_url.url, "image_url," .. DATA)
            TestRunner:assertEquals(body.prompt, WORDS)
            TestRunner:assertEquals(body.aspect_ratio, nil)
            TestRunner:assertEquals(request.headers["X-Title"], "KOAssistant")

            -- Replicate: each model's own input, a list or one, and its word for "as the picture is"
            for _idx, m in ipairs(require("koassistant.images.replicate_models")) do
                if m.change then
                    request, body = sentBody("replicate", m.id, WORDS)
                    TestRunner:assert(request.url:find("/v1/models/" .. m.id .. "/predictions", 1, true), request.url)
                    local field = body.input[m.change.field]
                    TestRunner:assertEquals(m.change.list and field[1] or field, DATA, m.id)
                    TestRunner:assertEquals(body.input.aspect_ratio, m.change.ratio, m.id)
                    TestRunner:assertEquals(body.input.prompt, WORDS)
                else
                    TestRunner:assertEquals(Change.request("replicate", m.id, WORDS, {}, { path = "x", mime = "image/png" }), nil, m.id)
                end
            end

            -- any other: the images API's first shape, a form with the file in it
            local features = customFeatures(GATEWAY, { image_gen_detail = "standard" })
            local raw
            request, body, raw = sentBody(GATEWAY.id, "flux.1-dev", WORDS, features, PNG)
            TestRunner:assertEquals(request.url, "https://gw.example.com/v1/images/edits")
            TestRunner:assertEquals(body, nil)
            local boundary = request.headers["Content-Type"]:match("^multipart/form%-data; boundary=(%S+)$")
            TestRunner:assert(boundary ~= nil, request.headers["Content-Type"])
            local function field(name, value)
                return "--" .. boundary .. "\r\nContent-Disposition: form-data; name=\"" .. name .. "\"\r\n\r\n" .. value .. "\r\n"
            end
            TestRunner:assertEquals(raw, field("model", "flux.1-dev") .. field("prompt", WORDS) .. field("n", "1") .. field("quality", "medium")
                .. field("output_format", "jpeg") .. "--" .. boundary
                .. "\r\nContent-Disposition: form-data; name=\"image\"; filename=\"picture.png\"\r\nContent-Type: image/png\r\n\r\n"
                .. PNG .. "\r\n--" .. boundary .. "--\r\n")
            -- a field the server refused is out of it at the second send, and so is a model the reader named none for
            request.body.output_format = nil
            withImageIndex(function()
                local f = assert(io.open(IMAGES_DIR .. "/a.jpg", "wb"))
                f:write(PNG)
                f:close()
                TestRunner:assert(not request.fill("{}"):find("output_format", 1, true), "the body as it is by then")
            end)
            request, body, raw = sentBody(GATEWAY.id, nil, WORDS, features)
            TestRunner:assert(not raw:find('name="model"', 1, true) and raw:find("picture.jpg", 1, true), "the server's own model")
        end)
        TestRunner:test("the picture's place in the request is none of the reader's words, and a file gone by then is told", function()
            local words = "write koa-picture-to-change on the wall"
            local _request, body = sentBody("openai", "gpt-image-2.5-flare", words)
            TestRunner:assertEquals(body.prompt, words)
            TestRunner:assertEquals(body.images[1].image_url, "data:image/jpeg;base64,B64(" .. #JPEG .. ")")
            withImageIndex(function()
                TestRunner:assertEquals(Change.source(IMAGES_DIR .. "/none.jpg"), nil)
                local path = IMAGES_DIR .. "/a.jpg"
                local f = assert(io.open(path, "wb"))
                f:write(JPEG)
                f:close()
                local source = Change.source(path)
                local request = Change.request("openai", "gpt-image-2.5-flare", "at night", {}, source)
                assert(os.remove(path))
                local out, why = request.fill(BaseHandler.encodeBody(request.body))
                TestRunner:assertEquals(tostring(out) .. "," .. tostring(why), "nil,The picture could not be read.")
            end)
        end)
        TestRunner:test("a picture too large to send, or of another kind, goes as a JPEG no longer than 2048", function()
            local real = package.loaded["ui/renderimage"]
            local log = {}
            local function picture(w, h)
                local bb = {}
                function bb.getWidth() return w end
                function bb.getHeight() return h end
                function bb.writeJPG(_self, path, quality)
                    log[#log + 1] = "written " .. w .. "x" .. h .. " at " .. quality
                    local f = assert(io.open(path, "wb"))
                    f:write("SMALLER")
                    f:close()
                end
                function bb.free() log[#log + 1] = "freed" end
                return bb
            end
            local size = { 3000, 1500 }
            package.loaded["ui/renderimage"] = {
                renderImageFile = function() return picture(size[1], size[2]) end,
                scaleBlitBuffer = function(_self, _bb, w, h) return picture(w, h) end,
            }
            local mime = require("mime")
            local real_b64 = mime.b64
            local ok, err = pcall(withImageIndex, function()
                local function send(bytes)
                    log = {}
                    local f = assert(io.open(IMAGES_DIR .. "/a.png", "wb"))
                    f:write(bytes)
                    f:close()
                    local source = assert(Change.source(IMAGES_DIR .. "/a.png"))
                    local request = Change.request("openai", "gpt-image-2.5-flare", "at night", {}, source)
                    local out = request.fill(BaseHandler.encodeBody(request.body))
                    local lfs = require("libs/libkoreader-lfs")
                    TestRunner:assertEquals(lfs.attributes(source.temp, "mode"), nil, "the file it was written to is gone")
                    return require("json").decode(out).images[1].image_url:sub(1, 60), table.concat(log, ", ")
                end
                mime.b64 = function(s) return #s > 100 and "B64(" .. #s .. ")" or s end
                local limit = Change.MAX_BYTES
                local url, did = send("\137PNG\r\n\26\n" .. string.rep("p", limit - 8))
                TestRunner:assertEquals(url .. "|" .. did, "data:image/png;base64,B64(" .. limit .. ")|", "at the limit: as it is")
                url, did = send("\137PNG\r\n\26\n" .. string.rep("p", limit - 7))
                TestRunner:assertEquals(url .. "|" .. did, "data:image/jpeg;base64,SMALLER|written 2048x1024 at 90, freed")
                size = { 1200, 1600 }
                url, did = send("RIFF\1\2\3\4WEBPVP8 ")
                TestRunner:assertEquals(url .. "|" .. did, "data:image/jpeg;base64,SMALLER|written 1200x1600 at 90, freed", "another kind")
            end)
            package.loaded["ui/renderimage"], mime.b64 = real, real_b64
            if not ok then error(err, 0) end
        end)
        TestRunner:test("Change picture…: the box, a run, and what the new picture's record keeps", function()
            withApikeys(KEYS, function()
                local features = today()
                local before = imageSettings(features)
                local entry = recorded({ description = "Mara ran.", provenance = "Prompt written by m.", place = { share = 0.4 },
                    shape = "fit", screen = { w = 600, h = 800 }, entries = { "Mara" } })
                withPicture({ features = features, entry = entry }, function(ui, cap, item, ctx)
                    Actions.change(item, ctx)
                    TestRunner:assertEquals(ui:top().title, "Change the picture")
                    TestRunner:assertEquals(ui:top().description,
                        "Say what should be different. The rest stays as it is, and the picture you have is kept.")
                    TestRunner:assertEquals(cap.says(), "Provider: OpenAI ▾ | Model: gpt-image-2.5-flare ▾ | Cancel | Detail: Standard ▾ | Change",
                        "who drew it changes it")
                    -- nothing said yet
                    local box = ui:top()
                    ui:tap("Change")
                    TestRunner:assertEquals(ui:top().text, "Say first what should be different.")
                    TestRunner:assertEquals(#cap.requests, 0)
                    TestRunner:assert(ui.UIManager:isWidgetShown(box), "the box stays")
                    ui.UIManager:close(ui:top())
                    ui:type("  at night, with a lamp ")
                    ui:tap("Change")
                    TestRunner:assertEquals(cap.started, 1)
                    TestRunner:assertEquals(cap.window.title, "Changing the picture")
                    TestRunner:assert(cap.window.initial_text:find("^Changing the picture with OpenAI / gpt%-image%-2%.5%-flare…"),
                        cap.window.initial_text)
                    TestRunner:assertEquals(#cap.requests .. "," .. #cap.writers, "1,0")
                    TestRunner:assertEquals(cap.requests[1].url, "https://api.openai.com/v1/images/edits")
                    TestRunner:assertEquals(cap.body(1).prompt, "at night, with a lamp", "the words as typed, and nothing else")
                    TestRunner:assertEquals(cap.body(1).images[1].image_url, "data:image/jpeg;base64," .. JPEG)
                    TestRunner:assertEquals(tonumber(cap.requests[1].headers["Content-Length"]), #cap.requests[1].body,
                        "the length of what goes out, picture and all")
                    cap.step()
                    local made = cap.record()
                    TestRunner:assertEquals(table.concat(made.changes, "|"), "at night, with a lamp")
                    TestRunner:assertEquals(made.from .. "," .. made.stack, "a.jpg,a.jpg")
                    TestRunner:assertEquals(made.prompt, entry.prompt, "the picture's own prompt")
                    TestRunner:assertEquals(made.provenance .. "," .. made.style .. "," .. tostring(made.written),
                        "Prompt written by m.,an ink drawing,false")
                    TestRunner:assertEquals(made.shape .. "," .. made.screen.w .. "x" .. made.screen.h, "fit,600x800", "its shape")
                    TestRunner:assertEquals(made.detail .. "," .. made.place.share .. "," .. made.entries[1] .. "," .. made.description,
                        "standard,0.4,Mara,Mara ran.")
                    TestRunner:assert(ImageGenerator.readIndex()["a.jpg"] and require("libs/libkoreader-lfs").attributes(item.name
                        and IMAGES_DIR .. "/a.jpg", "mode") == "file", "the old picture is kept")
                    cap.close_new()
                    TestRunner:assertEquals(cap.changed, 1)

                    -- once it is there, the words are done with
                    Actions.change(item, ctx)
                    TestRunner:assertEquals(ui:top():getInputText(), "")
                    ui:tap("Cancel")

                    -- the new picture changed again: both changes on record, one stack
                    local second = { name = cap.new, entry = cap.record() }
                    local f = assert(io.open(IMAGES_DIR .. "/" .. second.name, "wb"))
                    f:write(PNG)
                    f:close()
                    Actions.change(second, ctx)
                    ui:type("without the hat")
                    ui:tap("Change")
                    TestRunner:assertEquals(cap.body(2).prompt, "without the hat", "the first change is in the picture")
                    TestRunner:assertEquals(#cap.body(2).images, 1)
                    cap.step()
                    TestRunner:assertEquals(table.concat(cap.record().changes, "|"), "at night, with a lamp|without the hat")
                    TestRunner:assertEquals(cap.record().from .. "," .. cap.record().stack, second.name .. ",a.jpg")
                end)
                TestRunner:assertEquals(imageSettings(features), before, "no setting is touched")
            end)
        end)
        TestRunner:test("Change picture…: another provider, model or Detail for this change; the words stay in the box all along", function()
            withApikeys(KEYS, function()
                local features = today()
                local before = imageSettings(features)
                withPicture({ features = features, entry = recorded(), respond = function(n, url)
                    if n == 1 then return 500, "upstream down" end
                    return anyPicture(n, url)
                end }, function(ui, cap, item, ctx)
                    Actions.change(item, ctx)
                    ui:type("in the rain")
                    ui:tap("Provider: OpenAI ▾")
                    TestRunner:assertEquals(cap.says(), "✓ OpenAI | xAI (Grok) | Gemini | Another provider… | Close")
                    ui:tap("Gemini")
                    TestRunner:assert(ui:has("Provider: Gemini ▾") and ui:has("Model: gemini-nano-banana-3 ▾"), cap.says())
                    TestRunner:assertEquals(ui:top():getInputText(), "in the rain")
                    ui:tap("Model: gemini-nano-banana-3 ▾")
                    ui:tap("gemini-3-pro-image")
                    ui:tap("Detail: Standard ▾")
                    TestRunner:assertEquals(cap.says(), "Draft | ✓ Standard | Best | Close")
                    ui:tap("Best")
                    TestRunner:assertEquals(cap.says(), "Provider: Gemini ▾ | Model: gemini-3-pro-image ▾ | Cancel | Detail: Best ▾ | Change")
                    -- closed: what was typed and picked comes back at the next long press
                    ui:tap("Cancel")
                    TestRunner:assertEquals(ui:top(), nil)
                    Actions.change(item, ctx)
                    TestRunner:assertEquals(ui:top():getInputText() .. "," .. tostring(ui:has("Model: gemini-3-pro-image ▾")), "in the rain,true")
                    ui:tap("Change")
                    TestRunner:assert(cap.requests[1].url:find("gemini-3-pro-image:generateContent", 1, true), cap.requests[1].url)
                    TestRunner:assertEquals(cap.body(1).generationConfig.imageConfig.imageSize, "2K")
                    -- a failure keeps them too, and says so
                    cap.step()
                    TestRunner:assert(ui:top().text:find("Your words are kept for the next try.$"), ui:top().text)
                    ui.UIManager:close(ui:top())
                    Actions.change(item, ctx)
                    TestRunner:assertEquals(ui:top():getInputText() .. "," .. tostring(ui:has("Detail: Best ▾")), "in the rain,true")
                    ui:tap("Change")
                    cap.step()
                    TestRunner:assertEquals(cap.record().provider .. "," .. cap.record().model .. "," .. cap.record().detail,
                        "gemini,gemini-3-pro-image,best")
                    -- a model with one quality has no Detail to pick, and one nobody knows about says so
                    Actions.change(item, ctx)
                    ui:tap("Provider: OpenAI ▾")
                    ui:tap("xAI (Grok)")
                    TestRunner:assertEquals(cap.says(), "Provider: xAI (Grok) ▾ | Model: grok-imagine-image-2.0 ▾ | Cancel | Change")
                end)
                TestRunner:assertEquals(imageSettings(features), before, "no setting is touched")
            end)
        end)
        TestRunner:test("a refused change: another provider that can make it, or other words", function()
            withApikeys(KEYS, function()
                withPicture({ features = today(), entry = recorded(), respond = function(n, url)
                    if n == 1 then return 400, MODERATION end
                    if n == 2 then return 200, GEMINI_REFUSAL end
                    return anyPicture(n, url)
                end }, function(ui, cap, item, ctx)
                    Actions.change(item, ctx)
                    ui:type("in the rain")
                    ui:tap("Change")
                    cap.step()
                    TestRunner:assertEquals(cap.says(), "Try with xAI (Grok) | Try with Gemini | Change the words… | Close")
                    TestRunner:assert(ui:top().title:find("Another provider may make this change.", 1, true), ui:top().title)
                    TestRunner:assert(not ui:top().title:find("well-known character", 1, true), "no guess at a likeness: " .. ui:top().title)
                    ui:tap("Try with Gemini")
                    TestRunner:assert(cap.requests[2].url:find("gemini-nano-banana-3:generateContent", 1, true), cap.requests[2].url)
                    TestRunner:assertEquals(cap.body(2).contents[1].parts[2].text, "in the rain")
                    TestRunner:assertEquals(cap.body(2).contents[1].parts[1].inlineData.data, JPEG, "the picture goes there too")
                    cap.step()
                    TestRunner:assertEquals(cap.says(), "Try with xAI (Grok) | Change the words… | Close", "each provider once")
                    ui:tap("Change the words…")
                    TestRunner:assertEquals(ui:top():getInputText() .. "," .. tostring(ui:has("Provider: OpenAI ▾")), "in the rain,true",
                        "the box as it was")
                    ui:type("under an umbrella")
                    ui:tap("Change")
                    cap.step()
                    TestRunner:assertEquals(table.concat(cap.record().changes, "|"), "under an umbrella", "what was refused is on no record")
                    TestRunner:assertEquals(cap.record().provenance, nil, "nor in the line of how it was made")
                end)
            end)
        end)
        TestRunner:test("what a picture shows of the book is asked for where it was never sent, not where it was drawn", function()
            withApikeys(KEYS, function()
                local function asks(features, entry, more, fn)
                    withPicture({ features = features, entry = entry, more = more }, function(ui, cap, item, ctx)
                        Actions.change(item, ctx)
                        ui:type("in the rain")
                        fn(ui, cap)
                    end)
                end
                local ask = today({ nearby_text_sharing = "ask" })
                local carries = recorded({ kinds = { "nearby_text" } })
                asks(ask, carries, nil, function(ui, cap)
                    ui:tap("Change")
                    TestRunner:assertEquals(#cap.requests, 1, "OpenAI drew it from that text")
                    cap.step()
                    TestRunner:assertEquals(cap.record().kinds[1], "nearby_text", "the new one shows it too")
                end)
                asks(ask, carries, nil, function(ui, cap)
                    ui:tap("Provider: OpenAI ▾")
                    ui:tap("Gemini")
                    ui:tap("Change")
                    TestRunner:assertEquals(#cap.requests, 0)
                    local title = ui:top().title
                    TestRunner:assert(title:find("Change the picture will send to Gemini:", 1, true)
                        and title:find("what this picture shows from the book's pages", 1, true), title)
                    TestRunner:assert(not cap.says():find("Continue without", 1, true), cap.says())
                    ui:tap("Cancel")
                    TestRunner:assertEquals(ui:top():getInputText() .. "," .. tostring(ui:has("Provider: Gemini ▾")), "in the rain,true",
                        "the box again")
                    ui:tap("Change")
                    ui:tap("Allow once")
                    TestRunner:assert(cap.requests[1].url:find("googleapis.com", 1, true), cap.requests[1].url)
                end)
                -- one of the pictures before it was drawn there
                asks(ask, recorded({ kinds = { "nearby_text" }, provider = "xai", model = "grok-imagine-image-2.0", from = "first.jpg",
                        stack = "first.jpg", changes = { "at night" } }), { ["first.jpg"] = recorded({ provider = "gemini",
                        kinds = { "nearby_text" } }) }, function(ui, cap)
                    ui:tap("Provider: xAI (Grok) ▾")
                    ui:tap("Gemini")
                    ui:tap("Change")
                    TestRunner:assertEquals(#cap.requests, 1, "Gemini has had what this picture shows")
                end)
                -- Never: it does not go
                asks(today({ nearby_text_sharing = "never" }), carries, nil, function(ui, cap)
                    ui:tap("Provider: OpenAI ▾")
                    ui:tap("Gemini")
                    ui:tap("Change")
                    TestRunner:assertEquals(#cap.requests, 0)
                    TestRunner:assert((ui:top().title or ui:top().text):find("needs text around what you tap", 1, true),
                        ui:top().title or ui:top().text)
                end)
                -- a refusal's other provider is asked for as well
                withPicture({ features = ask, entry = carries, respond = function(n, url)
                    if n == 1 then return 400, MODERATION end
                    return anyPicture(n, url)
                end }, function(ui, cap, item, ctx)
                    Actions.change(item, ctx)
                    ui:type("in the rain")
                    ui:tap("Change")
                    cap.step()
                    ui:tap("Try with Gemini")
                    TestRunner:assertEquals(#cap.requests, 1)
                    TestRunner:assert(ui:top().title:find("Change the picture will send to Gemini:", 1, true), ui:top().title)
                    ui:tap("Allow once")
                    TestRunner:assertEquals(#cap.requests, 2)
                end)
            end)
        end)
        TestRunner:test("Regenerate… on a changed picture: the same change once more, over the picture before it", function()
            withApikeys(KEYS, function()
                local changed = recorded({ provider = "gemini", model = "gemini-3-pro-image", detail = "best", from = "first.jpg",
                    stack = "first.jpg", changes = { "at night", "without the hat" } })
                withPicture({ features = today(), entry = changed, bytes = PNG, more = { ["first.jpg"] = recorded({ from = "older.jpg",
                        stack = "older.jpg", changes = { "at night" } }) } }, function(ui, cap, item, ctx)
                    TestRunner:assertEquals(Actions.canRegenerate(item.entry), true)
                    Actions.regenerate(item, ctx)
                    TestRunner:assertEquals(ui:top().description, "The picture before this one is changed once more, with these words "
                        .. "or your own. The picture you have is kept.")
                    TestRunner:assertEquals(ui:top():getInputText(), "without the hat", "the last change: the picture before it has the others")
                    TestRunner:assertEquals(cap.says(), "Provider: Gemini ▾ | Model: gemini-3-pro-image ▾ | Cancel | Detail: Best ▾ | Change",
                        "as this one was made")
                    ui:tap("Change")
                    TestRunner:assertEquals(cap.body(1).contents[1].parts[1].inlineData.data, JPEG, "the picture before it goes, not this one")
                    cap.step()
                    TestRunner:assertEquals(table.concat(cap.record().changes, "|"), "at night|without the hat")
                    TestRunner:assertEquals(cap.record().from .. "," .. cap.record().stack, "first.jpg,older.jpg")
                    -- what is typed there stays apart from a change of the picture itself
                    Actions.regenerate(item, ctx)
                    ui:type("with a scarf")
                    ui:tap("Cancel")
                    Actions.change(item, ctx)
                    TestRunner:assertEquals(ui:top():getInputText(), "")
                    ui:tap("Cancel")
                    Actions.regenerate(item, ctx)
                    TestRunner:assertEquals(ui:top():getInputText(), "with a scarf")
                end)
                -- that picture is gone: the first prompt, and what that means
                withPicture({ features = today(), entry = changed }, function(ui, cap, item, ctx)
                    TestRunner:assertEquals(Actions.canRegenerate(item.entry), true)
                    Actions.regenerate(item, ctx)
                    TestRunner:assertEquals(ui:top().title, "Regenerate this picture")
                    TestRunner:assertEquals(cap.lines(), "⚠ Your changes are not drawn again. Tap for more.")
                    ui:top().lines[1].callback()
                    TestRunner:assert(ui:top().text:find("without those changes", 1, true), ui:top().text)
                    ui.UIManager:close(ui:top())
                    ui:tap("Regenerate")
                    TestRunner:assertEquals(cap.body(1).contents[1].parts[1].text, changed.prompt)
                    cap.step()
                    TestRunner:assertEquals(cap.record().changes, nil, "a new picture of the first prompt")
                    TestRunner:assertEquals(cap.record().stack, "first.jpg", "in the same stack")
                end)
                withPicture({ features = today(), entry = { from = "first.jpg", changes = { "at night" } } }, function(ui, _cap, item, ctx)
                    TestRunner:assertEquals(Actions.canRegenerate(item.entry), false, "no prompt, and nothing before it")
                    Actions.regenerate(item, ctx)
                    TestRunner:assertEquals(ui:top(), nil)
                end)
            end)
        end)
        TestRunner:test("a server whose models are typed: the one tried there, one of the reader's own, or the server's", function()
            withApikeys({ nanogpt = "ng-real-key", openai = "sk-real-key" }, function()
                local features = today({ image_gen_provider = "nanogpt", image_gen_model_nanogpt = "z-image-turbo" })
                withPicture({ features = features, entry = recorded({ provider = "nanogpt", model = "z-image-turbo" }), bytes = PNG,
                    respond = function(n)
                        if n == 1 then return 400, '{"error":{"message":"Unknown parameter: \'output_format\'."}}' end
                        return 200, PICTURE
                    end }, function(ui, cap, item, ctx)
                    Actions.change(item, ctx)
                    TestRunner:assert(ui:has("Provider: NanoGPT ▾") and ui:has("Model: qwen-image-2.1/edit ▾"), cap.says())
                    TestRunner:assert(not ui:top().description:find("⚠", 1, true), ui:top().description)
                    ui:type("in the rain")
                    ui:tap("Model: qwen-image-2.1/edit ▾")
                    TestRunner:assertEquals(cap.says(), "✓ qwen-image-2.1/edit | z-image-turbo | Server default | Enter a model ID… | Close")
                    ui:tap("z-image-turbo")
                    TestRunner:assert(ui:top().description:find("⚠ It is not known whether this model can change a picture. "
                        .. "It may draw a new one instead.", 1, true), ui:top().description)
                    -- an ID typed here is kept for changes at that server, and for nothing else
                    ui:tap("Model: z-image-turbo ▾")
                    ui:tap("Enter a model ID…")
                    TestRunner:assertEquals(ui:top().description, "The ID of a model that changes a picture, as NanoGPT names it.")
                    TestRunner:assertEquals(ui:top():getInputText(), "")
                    ui:type(" flux-edit ")
                    ui:tap("Save")
                    TestRunner:assert(ui:has("Model: flux-edit ▾"), cap.says())
                    TestRunner:assertEquals(ui:top():getInputText(), "in the rain")
                    TestRunner:assertEquals(features[Change.modelKey("nanogpt")] .. "," .. features.image_gen_model_nanogpt, "flux-edit,z-image-turbo")
                    ui:tap("Change")
                    TestRunner:assertEquals(#cap.requests, 2, "a field the server refuses is left out of a second send")
                    TestRunner:assert(cap.requests[1].url:find("/images/edits$"), cap.requests[1].url)
                    TestRunner:assert(cap.requests[1].body:find('name="output_format"', 1, true)
                        and not cap.requests[2].body:find('name="output_format"', 1, true), "the form of the second send")
                    TestRunner:assert(cap.requests[2].body:find(PNG, 1, true) and cap.requests[2].body:find("\r\n\r\nflux-edit\r\n", 1, true),
                        "the picture and the model still in it")
                    TestRunner:assertEquals(tonumber(cap.requests[2].headers["Content-Length"]), #cap.requests[2].body)
                    TestRunner:assertEquals(cap.requests[1].redirect, false, "the key goes to that server alone")
                    cap.step()
                    TestRunner:assertEquals(cap.record().model, "flux-edit")
                    -- the next change there starts with it
                    Actions.change(item, ctx)
                    TestRunner:assert(ui:has("Model: flux-edit ▾"), cap.says())
                end)
                -- the reader's own server, which is not their Provider: asked at this pick alone
                local set = customFeatures(LOCAL, today({ image_gen_provider = "openai" }))
                withPicture({ features = set, entry = recorded() }, function(ui, cap, item, ctx)
                    Actions.change(item, ctx)
                    ui:type("in the rain")
                    ui:tap("Provider: OpenAI ▾")
                    TestRunner:assert(not ui:has("My LocalAI"), "never among those that draw: " .. cap.says())
                    ui:tap("Another provider…")
                    ui:tap("My LocalAI")
                    TestRunner:assert(ui:has("Provider: My LocalAI ▾") and ui:has("Model: Server default ▾"), cap.says())
                    TestRunner:assert(ui:top().description:find("⚠", 1, true), ui:top().description)
                    ui:tap("Change")
                    TestRunner:assertEquals(cap.requests[1].url, "http://192.168.1.10:8080/v1/images/edits")
                    cap.step()
                    TestRunner:assertEquals(cap.record().provider .. "," .. cap.record().provider_name, LOCAL.id .. ",My LocalAI")
                    TestRunner:assertEquals(set.image_gen_provider, "openai")
                end)
                -- a server that has no such address says what that means
                withPicture({ features = customFeatures(LOCAL, today({ image_gen_provider = LOCAL.id })), entry = recorded({ provider = LOCAL.id,
                        model = false }), respond = function() return 404, "Not Found" end }, function(ui, cap, item, ctx)
                    Actions.change(item, ctx)
                    TestRunner:assert(ui:has("Provider: My LocalAI ▾") and ui:has("Model: Server default ▾"), cap.says())
                    ui:type("in the rain")
                    ui:tap("Change")
                    TestRunner:assertEquals(cap.requests[1].url, "http://192.168.1.10:8080/v1/images/edits")
                    cap.step()
                    TestRunner:assert(ui:top().text:find("This server may not be able to change a picture.", 1, true), ui:top().text)
                end)
            end)
        end)
        TestRunner:test("a picture deleted while its box was open is told; nobody to change it is asked about first", function()
            withApikeys(KEYS, function()
                withPicture({ features = today(), entry = recorded() }, function(ui, cap, item, ctx)
                    Actions.change(item, ctx)
                    ui:type("in the rain")
                    assert(os.remove(IMAGES_DIR .. "/a.jpg"))
                    ui:tap("Change")
                    TestRunner:assertEquals(ui:top().text, "The picture is no longer there.")
                    TestRunner:assertEquals(#cap.requests, 0)
                end)
            end)
            withApikeys({}, function()
                local features = { api_keys = {} }
                withPicture({ features = features, entry = recorded() }, function(ui, cap, item, ctx, plugin)
                    function plugin:showApiKeyDialog(provider, _name, _optional, on_change)
                        features.api_keys[provider] = "a-real-key"
                        on_change()
                    end
                    Actions.change(item, ctx)
                    TestRunner:assert(ui:top().title:find("Make images with:", 1, true), ui:top().title)
                    ui:tap("Replicate (no key)")
                    TestRunner:assertEquals(ui:top().title, "Change the picture")
                    TestRunner:assert(ui:has("Provider: Replicate ▾") and ui:has("Model: FLUX 3.1 Image ▾"), cap.says())
                    ui:type("in the rain")
                    ui:tap("Change")
                    TestRunner:assert(cap.requests[1].url:find("black-forest-labs/flux-3.1-image/predictions", 1, true), cap.requests[1].url)
                    TestRunner:assertEquals(cap.body(1).input.images[1], "data:image/jpeg;base64," .. JPEG)
                    cap.step()   -- the prediction
                    cap.step()   -- its picture
                    TestRunner:assertEquals(cap.record().provider .. "," .. cap.record().model, "replicate,black-forest-labs/flux-3.1-image")
                end)
            end)
        end)
        TestRunner:test("a part of a page of the book changed (B1102): the box, its own bytes, and a record that keeps where it was picked", function()
            withApikeys(KEYS, function()
                local Pictures = require("koassistant.request.pictures")
                local PictureMenu = require("koassistant.ui.picture_menu")
                local BOOK = "/b/scan.pdf"
                local reader = { paging = {}, doc_props = { display_title = "A scan" }, document = { file = BOOK,
                    info = { has_pages = true, number_of_pages = 28 }, hasHiddenFlows = function() return false end } }
                local function figure(x0, unit)
                    local at = { page = 14, x0 = x0, y0 = 0.2, x1 = 0.9, y1 = 0.5 }
                    return { page = 14, what = { unit = unit }, passage = unit and { pos0 = { page = 14, x = 10, y = 20 } },
                        record = Pictures.add({ data = PNG, mime = "image/png", w = 600, h = 400, kind = unit and "area" or "page", unit = unit,
                            page = "12", at = unit and at or { page = 14, x0 = 0, y0 = 0, x1 = 1, y1 = 1 }, book = BOOK }) }
                end
                local features = today({ _picture_notice_seen = true })
                local before = imageSettings(features)
                withPicture({ features = features, entry = recorded() }, function(ui, cap, _item, ctx, plugin)
                    plugin.ui = reader
                    PictureMenu.change(plugin, figure(0.1, "figure"))
                    TestRunner:assertEquals(ui:top().title, "Change the picture")
                    TestRunner:assertEquals(ui:top().description, "Say what should be different. The rest stays as it is. "
                        .. "You find the new picture under Generated Images; the book is not changed.")
                    TestRunner:assert(cap.says():find("^Provider: Gemini ▾"), "who draws as the settings stand: " .. cap.says())
                    ui:type("label the parts in English")
                    ui:tap("Change")
                    TestRunner:assertEquals(#cap.requests .. "," .. #cap.writers, "1,0")
                    local parts = cap.body(1).contents[1].parts
                    TestRunner:assertEquals(#parts .. "," .. parts[1].inlineData.mimeType .. "," .. parts[2].text,
                        "2,image/png,label the parts in English")
                    TestRunner:assertEquals(parts[1].inlineData.data, PNG, "the bytes of the pick")
                    cap.step()
                    local first, made = cap.new, cap.record()
                    TestRunner:assertEquals(made.description .. "," .. made.book_file .. "," .. made.book_title .. "," .. made.changes[1],
                        "Figure on page 12," .. BOOK .. ",A scan,label the parts in English")
                    TestRunner:assertEquals(made.place.page .. "," .. made.place.share, "14,0.5", "where the figure is")
                    TestRunner:assertEquals(tostring(made.from) .. "," .. tostring(made.stack) .. "," .. made.prompt, "nil,nil,",
                        "the pick is no picture of the gallery")
                    TestRunner:assertEquals(table.concat(made.kinds, ","), "nearby_text", "what it shows of the book")
                    TestRunner:assertEquals(ImageGenerator.promptShown(made.prompt, made.provenance, made.changes),
                        "What you asked to have changed:\nlabel the parts in English")
                    TestRunner:assertEquals(tostring(Actions.canRegenerate(made)), "false", "nothing before it to go by")

                    -- the same figure once more is a version of the same picture; another one of that page is not
                    PictureMenu.change(plugin, figure(0.1, "figure"))
                    TestRunner:assertEquals(ui:top():getInputText(), "")
                    ui:type("in color")
                    ui:tap("Change")
                    cap.step()
                    local second = cap.new
                    PictureMenu.change(plugin, figure(0.6, "figure"))
                    ui:type("in color")
                    ui:tap("Change")
                    cap.step()
                    local index = ImageGenerator.readIndex()
                    local function key(name) return ImageGenerator.stackKey(name, index[name]) end
                    TestRunner:assertEquals(key(second), key(first))
                    TestRunner:assert(key(cap.new) ~= key(first), "called the same, another figure")
                    -- and the new picture changed again, as any picture is
                    local item = { name = first, entry = index[first] }
                    local f = assert(io.open(IMAGES_DIR .. "/" .. first, "wb"))
                    f:write(PNG)
                    f:close()
                    Actions.change(item, ctx)
                    ui:type("larger letters")
                    ui:tap("Change")
                    cap.step()
                    index = ImageGenerator.readIndex()
                    TestRunner:assertEquals(index[cap.new].from .. "," .. key(cap.new), first .. "," .. key(first))
                    TestRunner:assertEquals(table.concat(index[cap.new].changes, "|"), "label the parts in English|larger letters")

                    -- all of a page, and one this session does not hold any more
                    PictureMenu.change(plugin, figure(0, nil))
                    ui:type("the words in English")
                    ui:tap("Change")
                    cap.step()
                    TestRunner:assertEquals(cap.record().description .. "," .. cap.record().place.page, "Page 12,14")
                    local gone = figure(0.3, "figure")
                    PictureMenu.change(plugin, gone)
                    Pictures.drop(gone.record)
                    ui:type("in color")
                    local sent = #cap.requests
                    ui:tap("Change")
                    TestRunner:assertEquals(ui:top().text .. " " .. (#cap.requests - sent), "The picture is no longer there. 0")
                end)
                TestRunner:assertEquals(imageSettings(features), before, "no setting is touched")
            end)
        end)
        TestRunner:test("a part of a page changed: asked for as every image of a page is, and who draws goes by the image lists' name", function()
            withApikeys({ replicate = "r8-real-key", openai = "sk-real-key" }, function()
                local Pictures = require("koassistant.request.pictures")
                local PictureMenu = require("koassistant.ui.picture_menu")
                local function box(features, fn)
                    withPicture({ features = features, entry = recorded() }, function(ui, cap, _item, _ctx, plugin)
                        plugin.ui = { paging = {}, doc_props = {}, document = { file = "/b/scan.pdf", info = {} } }
                        plugin.getProviderDisplayName = function(_self, id) return "chat name of " .. id end
                        PictureMenu.change(plugin, { page = 14, what = { unit = "figure" }, record = Pictures.add({ data = PNG, mime = "image/png",
                            w = 600, h = 400, kind = "area", unit = "figure", page = "12", at = { page = 14, x0 = 0.1, y0 = 0.2, x1 = 0.9, y1 = 0.5 },
                            book = "/b/scan.pdf" }) })
                        ui:type("in color")
                        ui:tap("Change")
                        fn(ui, cap)
                    end)
                end
                -- on Ask
                local ask = today({ image_gen_provider = "replicate", nearby_text_sharing = "ask" })
                box(ask, function(ui, cap)
                    TestRunner:assertEquals(#cap.requests, 0)
                    local title = ui:top().title
                    TestRunner:assert(title:find("Change the picture will send to Replicate:", 1, true)
                        and title:find("an image of what you picked on page 12", 1, true), title)
                    ui:tap("Cancel")
                    TestRunner:assertEquals(ui:top():getInputText() .. "," .. tostring(ui:has("Provider: Replicate ▾")), "in color,true",
                        "the box again, with the words")
                    ui:tap("Change")
                    ui:tap("Allow once")
                    TestRunner:assertEquals(#cap.requests, 1)
                    TestRunner:assertEquals(ask._data_once, nil, "this once, for this one")
                end)
                -- on Never it does not go
                box(today({ image_gen_provider = "replicate", nearby_text_sharing = "never" }), function(ui, cap)
                    TestRunner:assertEquals(#cap.requests, 0)
                    local said = ui:top().title or ui:top().text
                    TestRunner:assert(said:find("needs text around what you tap", 1, true), said)
                end)
                -- allowed, as shipped: the first image of a page says what it shows, once
                local shipped = today({ image_gen_provider = "replicate" })
                box(shipped, function(ui, cap)
                    TestRunner:assertEquals(#cap.requests, 0)
                    TestRunner:assert(ui:top().title:find("Replicate", 1, true), ui:top().title)
                    ui:tap("Change")
                    TestRunner:assertEquals(#cap.requests .. "," .. tostring(shipped._picture_notice_seen), "1,true")
                end)
                box(shipped, function(_ui, cap) TestRunner:assertEquals(#cap.requests, 1) end)
            end)
        end)
        TestRunner:test("a changed picture's own words: under its title, behind the triangle and in its long press", function()
            local B = loadBrowser()
            local entry = { description = "Mara ran.", prompt = "P", style = "an ink drawing", place = { share = 0.43 },
                changes = { "at night", "without the hat, and the dog on the left where the lamp stood before the storm came" } }
            local said = B.said({ label = "x", entry = entry })
            TestRunner:assertEquals(said.title, "Mara ran.")
            TestRunner:assert(said.line:find("^43%% · Ink drawing · changed: without the hat"), said.line)
            TestRunner:assert(said.more:find("at night", 1, true) and said.more:find("where the lamp stood before the storm came", 1, true)
                and said.more:find("P", 1, true), said.more)
            local held = B.holdText(entry)
            TestRunner:assert(held:find("at night", 1, true) and held:find("without the hat", 1, true), held)
            -- one that has no prompt still says what was asked for
            TestRunner:assert(B.said({ label = "x", entry = { changes = { "at night" } } }).more:find("at night", 1, true))
        end)
    end

    print("  [The Background button: a picture made while the reader reads on (B930, #131)]")
    do
        local BackgroundTasks = require("koassistant.ui.background_tasks")
        -- A run on the stubbed transport whose status window can be sent to
        -- the background, with the widgets a finished picture shows and the
        -- send that waits for the network after a sleep (cap.reconnect)
        local function withBackground(spec, fn)
            withTransport(spec, function(cap)
                local UIManager = require("ui/uimanager")
                local Device = require("device")
                local saved = { confirm = package.loaded["ui/widget/confirmbox"],
                    browser = package.loaded["koassistant.images.image_browser"],
                    instance = BackgroundTasks.pluginInstance, wifi = Device.hasWifiManager,
                    terminate = require("ffi/util").terminateSubProcess }
                local function class(kind)
                    return { new = function(_self, o)
                        o = o or {}
                        o.kind = kind
                        return o
                    end }
                end
                package.loaded["ui/widget/confirmbox"] = class("confirm")
                -- a finished picture opens in the gallery's view (B881)
                package.loaded["koassistant.images.image_browser"] = { showNew = function(name, on_close, image)
                    cap.shown[#cap.shown + 1] = { kind = "viewer", name = name, onClose = on_close, image = image }
                end }
                cap.status = {}
                package.loaded["koassistant.request.stream_handler"].showToolStatusDialog = function(o)
                    cap.windows = cap.windows + 1
                    local handle = { opts = o, closed = false }
                    handle.setText = function(t) handle.text = t end
                    handle.close = function() handle.closed = true end
                    cap.status[#cap.status + 1] = handle
                    return handle
                end
                local schedule = UIManager.scheduleIn
                UIManager.scheduleIn = function(self_u, delay, task)
                    if delay == BackgroundTasks.RECONNECT_DELAY then
                        cap.reconnect = task
                        return
                    end
                    return schedule(self_u, delay, task)
                end
                package.loaded["ui/network/manager"].isWifiOn = function() return true end
                package.loaded["ui/network/manager"].isConnected = function() return true end
                cap.killed = 0
                require("ffi/util").terminateSubProcess = function() cap.killed = cap.killed + 1 end
                -- the settings the list reads its Pictures row from
                cap.features = {}
                BackgroundTasks.pluginInstance = function()
                    return { settings = {
                        readSetting = function(_self, key) return key == "features" and cap.features or nil end,
                        saveSetting = function(_self, key, value) if key == "features" then cap.features = value end end,
                        flush = function() end,
                    } }
                end
                function cap.last(kind)
                    for i = #cap.shown, 1, -1 do
                        if cap.shown[i].kind == kind then return cap.shown[i] end
                    end
                end
                function cap.rows()
                    local out = {}
                    for _idx, row in ipairs(BackgroundTasks.rows()) do out[#out + 1] = row.text .. " [" .. row.verb .. "]" end
                    return table.concat(out, "; ")
                end
                BackgroundTasks._reset()
                local ok, err = pcall(fn, cap)
                -- no run of one test is left in the list for the next
                BackgroundTasks._reset()
                BackgroundTasks.pluginInstance, Device.hasWifiManager = saved.instance, saved.wifi
                require("ffi/util").terminateSubProcess = saved.terminate
                package.loaded["ui/widget/confirmbox"] = saved.confirm
                package.loaded["koassistant.images.image_browser"] = saved.browser
                if not ok then error(err, 0) end
            end)
        end
        local function start(description)
            ImageGenerator._askAndRun("openai", description or "Mara ran to the rocks.", config(), mockSettings({}), nil, {})
        end
        TestRunner:test("the status window offers Background; a run left alone shows its picture as before", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBackground({ respond = function() return 200, PICTURE end }, function(cap)
                    start()
                    TestRunner:assertEquals(type(cap.status[1].opts.on_background), "function", "the second button")
                    TestRunner:assertEquals(cap.status[1].opts.background_kind, "picture", "of the Pictures kind")
                    TestRunner:assertEquals(BackgroundTasks.any(), false, "a run in its window is no background task")
                    cap.step()
                    TestRunner:assert(cap.saved, "saved")
                    TestRunner:assert(cap.last("viewer"), "and shown at once")
                    TestRunner:assertEquals(cap.last("confirm"), nil, "no question")
                    TestRunner:assertEquals(BackgroundTasks.any(), false, "and nothing in the list")
                end)
            end)
        end)
        TestRunner:test("Background closes the window; the picture is saved and the reader is asked", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBackground({ respond = function() return 200, PICTURE end }, function(cap)
                    local closed_viewer = 0
                    ImageGenerator._askAndRun("openai", "Mara ran to the rocks.", config(), mockSettings({}), nil,
                        { on_viewer_close = function() closed_viewer = closed_viewer + 1 end })
                    cap.status[1].opts.on_background()
                    TestRunner:assertEquals(cap.status[1].closed, true, "the window is gone")
                    local note = cap.shown[#cap.shown]
                    TestRunner:assertEquals(note.text, "You will be told when the picture is ready.")
                    TestRunner:assertEquals(cap.rows(), "Picture: Mara ran to the rocks. [Stop]", "in the list, on its way")
                    local task = BackgroundTasks.rows()[1].task
                    TestRunner:assert(task.phase:find("Generating image with OpenAI", 1, true), task.phase)
                    cap.status[1].opts.on_background()
                    TestRunner:assertEquals(#BackgroundTasks.rows(), 1, "a second tap changes nothing")

                    cap.step()
                    TestRunner:assert(cap.saved, "the picture is saved without a window")
                    TestRunner:assertEquals(cap.windows, 1, "no window came back for the saving")
                    TestRunner:assertEquals(cap.last("viewer"), nil, "the reader is in the book: nothing opens by itself")
                    TestRunner:assertEquals(cap.rows(), "Picture: Mara ran to the rocks. [View]", "ready, and kept in the list")
                    local ask = cap.last("confirm")
                    TestRunner:assertEquals(ask and ask.text, "Your picture is ready:\n\nMara ran to the rocks.")
                    TestRunner:assertEquals(ask.ok_text, "View")
                    TestRunner:assertEquals(ask.cancel_text, "Later")
                    TestRunner:assertEquals(ask.other_buttons[1][1].text, "Only notify from now on")
                    TestRunner:assertEquals(ask.flush_events_on_show, true, "a page-turn tap on its way does not answer it")
                    ask.ok_callback()
                    local viewer = cap.last("viewer")
                    TestRunner:assert(viewer, "View opens it")
                    TestRunner:assertEquals(viewer.name, "picture.jpg", "by its file's name")
                    TestRunner:assertEquals(viewer.image, nil, "nothing decoded was held")
                    TestRunner:assertEquals(BackgroundTasks.any(), false, "an opened picture leaves the list")
                    viewer.onClose()
                    TestRunner:assertEquals(closed_viewer, 1, "the caller hears of the viewer's close")
                end)
            end)
        end)
        TestRunner:test("Later keeps the picture in the list, the caller hears of it, and the gallery's tap takes it out", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBackground({ respond = function() return 200, PICTURE end }, function(cap)
                    local heard = 0
                    ImageGenerator._askAndRun("openai", "Mara ran.", config(), mockSettings({}), nil,
                        { on_viewer_close = function() heard = heard + 1 end })
                    cap.status[1].opts.on_background()
                    cap.step()
                    cap.last("confirm").cancel_callback()
                    TestRunner:assertEquals(cap.last("viewer"), nil)
                    TestRunner:assertEquals(heard, 1, "a gallery that waits for the new picture reloads")
                    TestRunner:assert(cap.saved, "saved all the same")
                    TestRunner:assertEquals(cap.shown[#cap.shown].text, "Kept under Background tasks.")
                    TestRunner:assertEquals(cap.rows(), "Picture: Mara ran. [View]")
                    TestRunner:assertEquals(BackgroundTasks.rows()[1].task.key, "picture.jpg", "known by its file's name")
                    -- opened at its own place: no longer waiting in the list
                    BackgroundTasks.opened("picture", "picture.jpg")
                    TestRunner:assertEquals(BackgroundTasks.any(), false)
                end)
            end)
        end)
        TestRunner:test("a picture deleted from the gallery is no longer waiting in the list", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBackground({ respond = function() return 200, PICTURE end }, function(cap)
                    start()
                    cap.status[1].opts.on_background()
                    cap.step()
                    cap.last("confirm").cancel_callback()
                    local remove, index = os.remove, ImageGenerator.removeIndexEntries
                    os.remove = function() return true end  -- luacheck: ignore 122
                    ImageGenerator.removeIndexEntries = function() end
                    local ok, err = pcall(ImageGenerator.deleteImages, { "picture.jpg" })
                    os.remove = remove  -- luacheck: ignore 122
                    ImageGenerator.removeIndexEntries = index
                    if not ok then error(err, 0) end
                    TestRunner:assertEquals(BackgroundTasks.any(), false)
                end)
            end)
        end)
        TestRunner:test("with Pictures on Notify there is no question: one line, and the picture waits in the list", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBackground({ respond = function() return 200, PICTURE end }, function(cap)
                    cap.features.background_ready_picture = "notify"
                    local heard = 0
                    ImageGenerator._askAndRun("openai", "Mara ran.", config(), mockSettings({}), nil,
                        { on_viewer_close = function() heard = heard + 1 end })
                    cap.status[1].opts.on_background()
                    cap.step()
                    TestRunner:assertEquals(cap.last("confirm"), nil, "no question")
                    TestRunner:assertEquals(cap.shown[#cap.shown].text, "Your picture is ready (Background tasks).")
                    TestRunner:assertEquals(heard, 1, "a gallery that waits for the new picture reloads")
                    TestRunner:assertEquals(cap.rows(), "Picture: Mara ran. [View]")
                    BackgroundTasks.rows()[1].task:open()
                    TestRunner:assertEquals(cap.last("viewer").name, "picture.jpg", "View from the list opens it")
                end)
            end)
        end)
        TestRunner:test("Only notify from now on: the Pictures row is flipped, and the next picture is a notice", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBackground({ respond = function() return 200, PICTURE end }, function(cap)
                    start("one")
                    cap.status[1].opts.on_background()
                    cap.step()
                    cap.last("confirm").other_buttons[1][1].callback()
                    TestRunner:assertEquals(cap.features.background_ready_picture, "notify")
                    local questions = 0
                    for _idx, w in ipairs(cap.shown) do if w.kind == "confirm" then questions = questions + 1 end end
                    start("two")
                    cap.status[2].opts.on_background()
                    cap.step()
                    local now = 0
                    for _idx, w in ipairs(cap.shown) do if w.kind == "confirm" then now = now + 1 end end
                    TestRunner:assertEquals(now, questions, "no second question")
                    TestRunner:assertEquals(cap.rows(), "Picture: one [View]; Picture: two [View]")
                end)
            end)
        end)
        TestRunner:test("View outside the run's guard: a viewer that fails says where the picture is", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBackground({ respond = function() return 200, PICTURE end }, function(cap)
                    start()
                    cap.status[1].opts.on_background()
                    cap.step()
                    package.loaded["koassistant.images.image_browser"].showNew = function() error("no viewer today") end
                    local ok = pcall(cap.last("confirm").ok_callback)
                    TestRunner:assert(ok, "the error does not reach KOReader's event loop")
                    local text = cap.shown[#cap.shown].text or ""
                    TestRunner:assert(text:find("/tmp/koreader/picture.jpg", 1, true), text)
                end)
            end)
        end)
        TestRunner:test("the decoded picture is not held while it waits to be opened; in its window it is shown", function()
            withApikeys({ openai = "sk-real-key" }, function()
                for _idx, hidden in ipairs({ true, false }) do
                    withBackground({ respond = function() return 200, PICTURE end }, function(cap)
                        local freed = 0
                        local bb = { free = function() freed = freed + 1 end }
                        ImageGenerator.saveImage = function() cap.saved = true; return "/tmp/koreader/picture.jpg", bb end
                        start()
                        if hidden then cap.status[1].opts.on_background() end
                        cap.step()
                        if hidden then
                            TestRunner:assertEquals(freed, 1, "freed before the question")
                            cap.last("confirm").ok_callback()
                            local viewer = cap.last("viewer")
                            TestRunner:assertEquals(viewer.image, nil, "never handed on once freed")
                            TestRunner:assertEquals(viewer.name, "picture.jpg", "the view reads the file")
                        else
                            local viewer = cap.last("viewer")
                            TestRunner:assertEquals(freed, 0, "the view frees it")
                            TestRunner:assertEquals(viewer.image, bb, "the decode is shown, as before")
                        end
                    end)
                end
            end)
        end)
        TestRunner:test("a background picture that comes as a link is downloaded without a window", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBackground({ respond = function(n)
                    if n == 1 then return 200, '{"data":[{"url":"https://cdn.example.net/a.png"}]}' end
                    return 200, "BYTES"
                end }, function(cap)
                    start()
                    cap.status[1].opts.on_background()
                    cap.step()
                    TestRunner:assertEquals(#cap.requests, 2, "the download went out")
                    TestRunner:assertEquals(cap.rows(), "Picture: Mara ran to the rocks. [Stop]", "still on its way")
                    local task = BackgroundTasks.rows()[1].task
                    TestRunner:assert(task.phase:find("Downloading", 1, true), task.phase)
                    TestRunner:assertEquals(cap.windows, 1, "no window for the download")
                    cap.step()
                    TestRunner:assertEquals(cap.saved and cap.saved.bytes, "BYTES")
                    TestRunner:assertEquals(cap.rows(), "Picture: Mara ran to the rocks. [View]")
                    TestRunner:assert(cap.last("confirm"), "the reader is asked")
                end)
            end)
        end)
        TestRunner:test("an error in a background run's callback says which picture, and leaves the list", function()
            withApikeys({ openai = "sk-real-key" }, function()
                local parse = ImageGenerator.parseResponse
                ImageGenerator.parseResponse = function() error("parser broke") end
                local ok, err = pcall(withBackground, { respond = function() return 200, PICTURE end }, function(cap)
                    start("Mara ran to the rocks.")
                    cap.status[1].opts.on_background()
                    cap.step()
                    TestRunner:assertEquals(BackgroundTasks.any(), false, "not left on its way for ever")
                    local text = cap.shown[#cap.shown].text or ""
                    TestRunner:assert(text:find("(Mara ran to the rocks.)", 1, true), text)
                    TestRunner:assert(text:find("parser broke", 1, true), text)
                end)
                ImageGenerator.parseResponse = parse
                if not ok then error(err, 0) end
            end)
        end)
        TestRunner:test("a background run that fails says which picture, and leaves the list", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBackground({ respond = function() return 500, '{"error":{"message":"overloaded"}}' end }, function(cap)
                    start("Mara ran to the rocks.")
                    cap.status[1].opts.on_background()
                    cap.step()
                    TestRunner:assertEquals(BackgroundTasks.any(), false)
                    local notice = cap.shown[#cap.shown]
                    local text = notice.text or notice.title or ""
                    TestRunner:assertEquals(text,
                        "The picture made in the background (Mara ran to the rocks.) could not be finished.\n\nHTTP 500: overloaded",
                        "which picture, then the provider's reason: the window's own header is not said twice")
                    TestRunner:assertEquals(notice.flush_events_on_show, true, "unasked: taps on their way are dropped")
                    TestRunner:assertEquals(cap.saved, nil)
                end)
                -- the same failure in its window: worded as before
                withBackground({ respond = function() return 500, '{"error":{"message":"overloaded"}}' end }, function(cap)
                    start()
                    cap.step()
                    local notice = cap.shown[#cap.shown]
                    local text = notice.text or notice.title or ""
                    TestRunner:assertEquals(text, "Image generation failed:\n\nHTTP 500: overloaded", "worded as before")
                    TestRunner:assertEquals(notice.flush_events_on_show, nil, "as before")
                end)
            end)
        end)
        TestRunner:test("a picture that cannot be saved says which, and leaves the list", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBackground({ respond = function() return 200, PICTURE end }, function(cap)
                    ImageGenerator.saveImage = function() return nil end
                    start("Mara ran to the rocks.")
                    cap.status[1].opts.on_background()
                    cap.step()
                    TestRunner:assertEquals(BackgroundTasks.any(), false)
                    local notice = cap.shown[#cap.shown]
                    TestRunner:assert(notice.text:find("The picture made in the background (Mara ran to the rocks.)", 1, true),
                        notice.text)
                    TestRunner:assert(notice.text:find("Failed to save generated image to disk.", 1, true), notice.text)
                    TestRunner:assertEquals(cap.last("confirm"), nil, "nothing is announced as ready")
                end)
            end)
        end)
        TestRunner:test("Stop from the list asks first; a stopped run saves nothing", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBackground({ respond = function() return 200, PICTURE end }, function(cap)
                    start()
                    cap.status[1].opts.on_background()
                    BackgroundTasks.show()
                    cap.tap("Stop")
                    local ask = cap.last("confirm")
                    TestRunner:assert(ask.text:find("Stop making this picture?", 1, true), ask.text)
                    TestRunner:assertEquals(#BackgroundTasks.rows(), 1, "nothing stopped by the tap alone")
                    TestRunner:assertEquals(cap.killed, 0)
                    ask.ok_callback()
                    TestRunner:assertEquals(cap.killed, 1, "the request's process is ended, as the window's Stop ends it")
                    TestRunner:assertEquals(BackgroundTasks.any(), false)
                    if cap.pending() then cap.step() end
                    TestRunner:assertEquals(cap.saved, nil, "the answer of a stopped run is dropped")
                    local questions = 0
                    for _idx, w in ipairs(cap.shown) do if w.kind == "confirm" then questions = questions + 1 end end
                    TestRunner:assertEquals(questions, 1, "only the question about stopping")
                end)
            end)
        end)
        TestRunner:test("no more than four runs go to the background: the next stays in its window", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBackground({ respond = function() return 200, PICTURE end }, function(cap)
                    for i, words in ipairs({ "one", "two", "three", "four", "five" }) do
                        start(words)
                        cap.status[i].opts.on_background()
                    end
                    TestRunner:assertEquals(cap.rows(),
                        "Picture: one [Stop]; Picture: two [Stop]; Picture: three [Stop]; Picture: four [Stop]", "oldest first")
                    TestRunner:assertEquals(cap.status[4].closed, true, "the fourth's window is gone")
                    TestRunner:assertEquals(cap.status[5].closed, false, "the fifth keeps its window")
                    local notice = cap.shown[#cap.shown]
                    TestRunner:assertEquals(notice.text,
                        "4 tasks are already running in the background, so this one stays in its window.")
                end)
            end)
        end)
        TestRunner:test("a refused background picture asks the reader, and each further try has its window again", function()
            withApikeys({ openai = "sk-real-key", gemini = "gm-real-key" }, function()
                for _idx, try in ipairs({ "Try a plainer description", "Try with Gemini" }) do
                    withBackground({
                        respond = function(n)
                            if n == 1 then return 400, MODERATION end
                            return 200, try == "Try with Gemini" and GEMINI_PICTURE or PICTURE
                        end,
                    }, function(cap)
                        start("He leaned over the rail.")
                        cap.status[1].opts.on_background()
                        local Device = require("device")
                        local input, inhibited = Device.input, nil
                        Device.input = { inhibitInputUntil = function(_self, v) inhibited = v end }
                        local ok_step, err_step = pcall(cap.step)
                        Device.input = input
                        if not ok_step then error(err_step, 0) end
                        TestRunner:assertEquals(inhibited, true, "unasked: the taps on their way are dropped")
                        TestRunner:assertEquals(BackgroundTasks.any(), false, "it waits for the reader: not on its way")
                        local notice = cap.shown[#cap.shown]
                        TestRunner:assert(notice.title:find("The picture made in the background (He leaned over the rail.)", 1, true),
                            notice.title)
                        cap.tap(try)
                        TestRunner:assertEquals(cap.windows, 2, try .. ": the reader is here, a window for this try")
                        TestRunner:assertEquals(type(cap.status[2].opts.on_background), "function", "which can be sent away too")
                        cap.step()
                        TestRunner:assert(cap.saved, "saved")
                        TestRunner:assert(cap.last("viewer"), "and shown at once, as a run in its window is")
                        TestRunner:assertEquals(cap.last("confirm"), nil)
                    end)
                end
            end)
        end)
        -- Generate in background, as the picture popup starts it
        local function startAway(description, features, opts)
            opts = opts or {}
            opts.start_away = true
            ImageGenerator._askAndRun("openai", description or "Mara ran to the rocks.", config(features), mockSettings({}), nil, opts)
            return opts
        end
        TestRunner:test("started behind the page: in the list from its first request, no window at any step, and the reader is told", function()
            withApikeys({ openai = "sk-real-key" }, function()
                for _idx, writer_on in ipairs({ true, false }) do
                    withBackground({ respond = function() return 200, PICTURE end }, function(cap)
                        local opts = startAway(nil, { image_gen_writer = writer_on })
                        TestRunner:assertEquals(#cap.writers, writer_on and 1 or 0)
                        TestRunner:assertEquals(#cap.requests, 1, "on its way")
                        TestRunner:assertEquals(cap.rows(), "Picture: Mara ran to the rocks. [Stop]")
                        TestRunner:assertEquals(#cap.shown, 1, "one line")
                        TestRunner:assertEquals(cap.shown[1].text, "You will be told when the picture is ready.")
                        TestRunner:assert(BackgroundTasks.rows()[1].task.phase:find("Generating image with OpenAI", 1, true),
                            "its page says the step")
                        TestRunner:assertEquals(opts.start_away, nil, "read once: a further try of this run has its window")
                        cap.step()
                        TestRunner:assertEquals(cap.windows, 0, "no window came")
                        TestRunner:assert(cap.saved, "saved")
                        TestRunner:assertEquals(cap.last("viewer"), nil, "not opened over the page")
                        TestRunner:assertEquals(cap.last("confirm").text, "Your picture is ready:\n\nMara ran to the rocks.")
                    end)
                end
            end)
        end)
        TestRunner:test("started behind the page: its questions come first, and nothing is in the list before the last of them", function()
            withApikeys({ openai = "sk-real-key" }, function()
                local ASK = { nearby_text_sharing = "ask", image_gen_writer = false }
                local function around(back)
                    return { window = { prev = "The storm broke.", next = " Waves rose." }, back = back }
                end
                local spec = { respond = function() return 200, PICTURE end }
                withBackground(spec, function(cap)
                    local back = 0
                    startAway(nil, ASK, around(function() back = back + 1 end))
                    TestRunner:assert(cap.shown[1].title:find("Generate Image will send to OpenAI:", 1, true), cap.shown[1].title)
                    TestRunner:assertEquals(BackgroundTasks.any(), false, "asked: not on its way yet")
                    cap.tap("Cancel")
                    TestRunner:assertEquals(back, 1, "the popup is back")
                    TestRunner:assertEquals(BackgroundTasks.any(), false)
                    TestRunner:assertEquals(#cap.requests, 0)
                    startAway(nil, ASK, around())
                    cap.tap("Continue without")
                    TestRunner:assertEquals(cap.rows(), "Picture: Mara ran to the rocks. [Stop]", "answered: it leaves")
                    TestRunner:assertEquals(#cap.requests, 1)
                    TestRunner:assertEquals(cap.windows, 0)
                end)
                -- the connection went while the question stood: KOReader asks about Wi-Fi, and a "no" leaves no row behind
                withBackground(spec, function(cap)
                    startAway(nil, ASK, around())
                    spec.offline = true
                    cap.tap("Continue without")
                    TestRunner:assertEquals(BackgroundTasks.any(), false)
                    TestRunner:assertEquals(#cap.requests, 0)
                end)
            end)
        end)
        TestRunner:test("started behind the page: refused, its further try has its window; with no room left it waits in its window", function()
            withApikeys({ openai = "sk-real-key", gemini = "gm-real-key" }, function()
                withBackground({ respond = function(n)
                    if n == 1 then return 400, MODERATION end
                    return 200, GEMINI_PICTURE
                end }, function(cap)
                    startAway("He leaned over the rail.")
                    cap.step()
                    TestRunner:assertEquals(BackgroundTasks.any(), false, "it needs the reader")
                    TestRunner:assert(cap.shown[#cap.shown].title:find("The picture made in the background (He leaned over the rail.)", 1, true),
                        cap.shown[#cap.shown].title)
                    cap.tap("Try with Gemini")
                    TestRunner:assertEquals(cap.windows, 1, "the reader is here")
                    cap.step()
                    TestRunner:assert(cap.last("viewer"), "and its picture is shown at once")
                end)
                withBackground({ respond = function() return 200, PICTURE end }, function(cap)
                    for _idx, words in ipairs({ "one", "two", "three", "four" }) do startAway(words) end
                    TestRunner:assertEquals(cap.windows, 0)
                    startAway("five")
                    TestRunner:assertEquals(#BackgroundTasks.rows(), 4)
                    TestRunner:assertEquals(cap.shown[#cap.shown].text,
                        "4 tasks are already running in the background, so this one stays in its window.")
                    TestRunner:assertEquals(cap.windows, 1)
                    TestRunner:assertEquals(type(cap.status[1].opts.on_background), "function", "with its Background button")
                end)
            end)
        end)
        TestRunner:test("a sleep that takes the radio: the request is stopped, its late answer ignored, and it is sent again", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBackground({ respond = function() return 200, PICTURE end }, function(cap)
                    require("device").hasWifiManager = function() return true end
                    start()
                    cap.status[1].opts.on_background()
                    TestRunner:assertEquals(#cap.requests, 1)
                    BackgroundTasks.onSuspend()
                    TestRunner:assertEquals(cap.killed, 1, "the request on the wire is stopped")
                    TestRunner:assertEquals(cap.rows(), "Waiting for Wi-Fi: Mara ran to the… [Resume]")
                    -- what the stopped process had already written arrives late
                    cap.step()
                    TestRunner:assertEquals(cap.saved, nil, "ignored: no picture, no failure notice")
                    TestRunner:assertEquals(cap.last("confirm"), nil)
                    TestRunner:assertEquals(#BackgroundTasks.rows(), 1, "still in the list")

                    BackgroundTasks.onNetworkConnected()
                    TestRunner:assert(cap.reconnect, "a send is due a few seconds after the network is back")
                    TestRunner:assertEquals(#cap.requests, 1, "not before")
                    cap.reconnect()
                    TestRunner:assertEquals(#cap.requests, 2, "the same request once more")
                    TestRunner:assertEquals(cap.requests[2].body, cap.requests[1].body, "the same prompt")
                    TestRunner:assertEquals(#cap.writers, 1, "the prompt is not written again")
                    TestRunner:assertEquals(cap.windows, 1, "no window comes back")
                    TestRunner:assertEquals(cap.rows(), "Picture: Mara ran to the rocks. [Stop]")
                    cap.step()
                    TestRunner:assert(cap.saved, "the picture is saved")
                    TestRunner:assert(cap.last("confirm"), "and the reader is asked")
                end)
            end)
        end)
        TestRunner:test("a sleep while the prompt is being written: the writer is stopped and asked again", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBackground({ respond = function() return 200, PICTURE end }, function(cap)
                    require("device").hasWifiManager = function() return true end
                    -- a writer whose answer comes later, and can be cancelled
                    local cancelled = 0
                    package.loaded["koassistant.request.gpt_query"].query = function(messages, cfg, cb)
                        cap.writers[#cap.writers + 1] = { messages = messages, cfg = cfg, cb = cb }
                        cfg._register_cancel(function()
                            cancelled = cancelled + 1
                            cb(false, nil, "Request cancelled by user.")
                        end)
                    end
                    start()
                    TestRunner:assertEquals(#cap.writers, 1, "the writer is asked")
                    TestRunner:assertEquals(#cap.requests, 0, "no picture yet")
                    cap.status[1].opts.on_background()
                    BackgroundTasks.onSuspend()
                    TestRunner:assertEquals(cancelled, 1, "the writer's request is stopped")
                    TestRunner:assertEquals(#cap.requests, 0, "its stop is no failure: nothing is drawn from the framed passage")
                    TestRunner:assertEquals(cap.rows(), "Waiting for Wi-Fi: Mara ran to the… [Resume]")
                    BackgroundTasks.onNetworkConnected()
                    cap.reconnect()
                    TestRunner:assertEquals(#cap.writers, 2, "asked again")
                    TestRunner:assertEquals(cap.writers[2].messages[1].content, cap.writers[1].messages[1].content,
                        "with the same material")
                    cap.writers[2].cb(true, "A girl on black rocks.")
                    TestRunner:assertEquals(#cap.requests, 1, "then the picture")
                    cap.step()
                    TestRunner:assert(cap.saved and cap.saved.meta.written == true, "drawn from the written prompt")
                    -- the first request's own late answer changes nothing
                    cap.writers[1].cb(true, "Too late.")
                    TestRunner:assertEquals(#cap.requests, 1)
                end)
            end)
        end)
        TestRunner:test("two pictures in the background: each is announced by its own name, and stopping one leaves the other", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBackground({ respond = function(n) return 200, '{"data":[{"b64_json":"PICTURE' .. n .. '"}]}' end },
                    function(cap)
                        local saves = {}
                        ImageGenerator.saveImage = function(bytes, description)
                            saves[#saves + 1] = description .. "=" .. bytes
                            return "/tmp/koreader/" .. description .. ".jpg"
                        end
                        -- the stubbed transport holds one pending answer: the first
                        -- run's is kept by hand while the second one starts
                        start("one")
                        cap.status[1].opts.on_background()
                        local first_answer = cap.pending() and cap.take()
                        start("two")
                        cap.status[2].opts.on_background()
                        TestRunner:assertEquals(cap.rows(), "Picture: one [Stop]; Picture: two [Stop]")
                        -- the second finishes first
                        cap.step()
                        TestRunner:assertEquals(cap.last("confirm").text, "Your picture is ready:\n\ntwo")
                        TestRunner:assertEquals(cap.rows(), "Picture: one [Stop]; Picture: two [View]",
                            "the first is still on its way")
                        cap.last("confirm").ok_callback()
                        TestRunner:assertEquals(cap.last("viewer").name, "two.jpg", "View opens its own picture")
                        TestRunner:assertEquals(cap.rows(), "Picture: one [Stop]")
                        -- stopping the first: nothing of it is saved, and the second's picture stays
                        BackgroundTasks.show()
                        cap.tap("Stop")
                        cap.last("confirm").ok_callback()
                        TestRunner:assertEquals(BackgroundTasks.any(), false)
                        if first_answer then first_answer() end
                        TestRunner:assertEquals(#saves, 1, "one picture saved")
                        TestRunner:assert(saves[1]:find("^two="), saves[1])
                    end)
            end)
        end)
        TestRunner:test("what the reader changes while a picture is on its way does not change it: the sleep's second send is the first", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBackground({ respond = function() return 200, PICTURE end }, function(cap)
                    require("device").hasWifiManager = function() return true end
                    -- the settings the run was started with are the shared table's
                    local shared = { image_gen_shape = "portrait", image_gen_writer = false }
                    ImageGenerator._askAndRun("openai", "Mara ran to the rocks.", config(shared), mockSettings(shared), nil, {})
                    cap.status[1].opts.on_background()
                    local first = cap.body(1)
                    BackgroundTasks.onSuspend()
                    -- B: the reader goes on and changes the look for the next picture,
                    -- and another run leaves its allowance on the shared table
                    shared.image_gen_shape = "square"
                    shared.image_gen_style = "watercolor"
                    shared._data_once = { nearby_text = true }
                    BackgroundTasks.onNetworkConnected()
                    cap.reconnect()
                    TestRunner:assertEquals(#cap.requests, 2)
                    TestRunner:assertEquals(cap.requests[2].body, cap.requests[1].body, "byte for byte the request the reader sent away")
                    TestRunner:assertEquals(cap.body(2).size, first.size, "the Shape it was started with")
                    cap.step()
                    TestRunner:assertEquals(cap.saved.meta.shape, "portrait", "and recorded as it was made")
                end)
            end)
        end)
        TestRunner:test("a run in its window is not the list's: a sleep leaves it as it was", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withBackground({ respond = function() return 200, PICTURE end }, function(cap)
                    require("device").hasWifiManager = function() return true end
                    start()
                    BackgroundTasks.onSuspend()
                    TestRunner:assertEquals(cap.killed, 0, "nothing is stopped")
                    cap.step()
                    TestRunner:assert(cap.last("viewer"), "its picture is shown as before")
                end)
            end)
        end)
    end

    print("  [A kept look per X-Ray entry (B883)]")
    do
        local PW = require("koassistant.images.prompt_writer")
        local Gates = require("koassistant.request.privacy_gates")
        local LOOK = "A lean man of about fifty with a grey beard, a broken nose and pale eyes."
        local function xrayData()
            return { type = "fiction",
                characters = {
                    { name = "Gil Rook", aliases = { "the grafter" }, description = "Grafts the salt-apple rows." },
                    { name = "Mara Venn", description = "Keeps the ledger." },
                },
                locations = { { name = "Hollowmere", description = "A drowned village." } },
            }
        end
        -- A book on the device (a look is read and kept only for one), its
        -- settings in memory: store.data, as the generator resolves them at
        -- each use
        local function withBook(fn)
            local book = os.tmpname()
            local f = assert(io.open(book, "w"))
            f:write("book")
            f:close()
            local saved_ds = package.loaded["koassistant.storage.doc_settings"]
            local store = { data = {}, flushed = 0, resolved = {} }
            package.loaded["koassistant.storage.doc_settings"] = {
                resolve = function(path, ui)
                    store.resolved[#store.resolved + 1] = { path = path, ui = ui }
                    if store.broken then error("no sidecar") end
                    return {
                        readSetting = function(_s, key) return store.data[key] end,
                        saveSetting = function(_s, key, value) store.data[key] = value end,
                        delSetting = function(_s, key) store.data[key] = nil end,
                        flush = function() store.flushed = store.flushed + 1 end,
                    }
                end,
                effectiveProps = function(props) return props end,
            }
            local ok, err = pcall(fn, book, store)
            package.loaded["koassistant.storage.doc_settings"] = saved_ds
            os.remove(book)
            if not ok then error(err, 0) end
        end
        local function kept(store, name)
            local all = store.data[ImageGenerator.LOOKS_KEY]
            return all and all[name]
        end

        TestRunner:test("a kept look: in the book's own settings under the entry's name, with where it was kept", function()
            withBook(function(book, store)
                local data = xrayData()
                local gil, mara, place = data.characters[1], data.characters[2], data.locations[1]
                TestRunner:assertEquals(ImageGenerator.LOOKS_KEY, "koassistant_picture_looks")
                TestRunner:assertEquals(next(ImageGenerator.readLooks(book)), nil, "empty until the reader keeps one")
                TestRunner:assertEquals(ImageGenerator.lookOf(book, nil, data, gil, "characters"), nil)
                TestRunner:assertEquals(ImageGenerator.keepLook(book, "the ui", data, gil, "characters", "  A lean man\n of fifty. ", 0.4), true)
                local look = kept(store, "gil rook")
                TestRunner:assertEquals(look.name, "Gil Rook")
                TestRunner:assertEquals(look.text, "A lean man of fifty.", "one line")
                TestRunner:assertEquals(look.at, 0.4, "how far the book's X-Ray had reached")
                TestRunner:assertEquals(type(look.time), "number")
                TestRunner:assertEquals(store.flushed, 1, "written at once")
                TestRunner:assertEquals(store.resolved[#store.resolved].ui, "the ui",
                    "the reader's instance, for the open book's live settings")
                look = ImageGenerator.lookOf(book, nil, data, gil, "characters")
                TestRunner:assertEquals(look and look.text, "A lean man of fifty.")
                TestRunner:assertEquals(ImageGenerator.lookOf(book, nil, data, mara, "characters"), nil, "another person has none")
                -- a place has no look
                TestRunner:assertEquals(ImageGenerator.keepLook(book, nil, data, place, "locations", "Grey water.", 0.4), false)
                TestRunner:assertEquals(kept(store, "hollowmere"), nil)
                store.data[ImageGenerator.LOOKS_KEY]["hollowmere"] = { name = "Hollowmere", text = "Grey water." }
                TestRunner:assertEquals(ImageGenerator.lookOf(book, nil, data, place, "locations"), nil, "even one written there")
                store.data[ImageGenerator.LOOKS_KEY]["hollowmere"] = nil
                -- a new look takes the old one's place; `at` is a place in the book or nothing
                ImageGenerator.keepLook(book, nil, data, gil, "characters", LOOK, 7)
                TestRunner:assertEquals(kept(store, "gil rook").text, LOOK)
                TestRunner:assertEquals(kept(store, "gil rook").at, nil)
                -- a blank text removes it; the last one takes the key along
                ImageGenerator.keepLook(book, nil, data, mara, "characters", "A tall woman.", 0.4)
                ImageGenerator.keepLook(book, nil, data, gil, "characters", "   ")
                TestRunner:assertEquals(kept(store, "gil rook"), nil)
                TestRunner:assert(kept(store, "mara venn"), "the other look stays")
                ImageGenerator.keepLook(book, nil, data, mara, "characters", nil)
                TestRunner:assertEquals(store.data[ImageGenerator.LOOKS_KEY], nil, "no empty table left in the book's settings")
            end)
        end)
        TestRunner:test("a look follows its entry's rename, as its pictures do; another entry's name is never its look", function()
            withBook(function(book, store)
                local data = xrayData()
                local gil, mara = data.characters[1], data.characters[2]
                ImageGenerator.keepLook(book, nil, data, gil, "characters", LOOK, 0.2)
                -- the entry renamed, its old name among its other names
                gil.name, gil.aliases = "Gilbert Rook", { "Gil Rook", "the grafter" }
                local look = ImageGenerator.lookOf(book, nil, data, gil, "characters")
                TestRunner:assertEquals(look and look.text, LOOK, "found under the name it had")
                -- kept again: under the new name, the old key gone
                ImageGenerator.keepLook(book, nil, data, gil, "characters", "A lean man.", 0.5)
                TestRunner:assertEquals(kept(store, "gil rook"), nil)
                TestRunner:assertEquals(kept(store, "gilbert rook").text, "A lean man.")
                TestRunner:assertEquals(kept(store, "gilbert rook").name, "Gilbert Rook")
                -- removed through an old name too
                gil.name, gil.aliases = "G. Rook", { "Gilbert Rook" }
                ImageGenerator.keepLook(book, nil, data, gil, "characters", nil)
                TestRunner:assertEquals(store.data[ImageGenerator.LOOKS_KEY], nil)
                -- another entry's own name is never this entry's look
                ImageGenerator.keepLook(book, nil, data, gil, "characters", LOOK, 0.2)
                mara.aliases = { "G. Rook" }
                TestRunner:assertEquals(ImageGenerator.lookOf(book, nil, data, mara, "characters"), nil,
                    "an other name that is another entry's own name finds nothing")
            end)
            -- findLook: the entry's own name first, then its other names in a fixed order
            local looks = { a = { text = "A." }, b = { text = "B." }, z = { text = "Z." } }
            local found, key = ImageGenerator.findLook(looks, { z = true, b = true, a = true }, {}, "z")
            TestRunner:assert(found == looks.z and key == "z")
            found, key = ImageGenerator.findLook(looks, { q = true, b = true, a = true }, {}, "q")
            TestRunner:assert(found == looks.a and key == "a", "the first by name")
            TestRunner:assertEquals(ImageGenerator.findLook(looks, { q = true, b = true, a = true }, { a = true, b = true }, "q"), nil)
            TestRunner:assertEquals(ImageGenerator.findLook(nil, {}, {}, "q"), nil)
        end)
        TestRunner:test("readLooks: nothing for no book, a book that is gone or settings that cannot be read; a blank look is none", function()
            withBook(function(book, store)
                store.data[ImageGenerator.LOOKS_KEY] = { ["gil rook"] = { name = "Gil Rook", text = LOOK },
                    ["mara venn"] = { name = "Mara Venn", text = "  " }, [3] = { text = "x" }, tam = "not a look" }
                local looks = ImageGenerator.readLooks(book)
                TestRunner:assertEquals(looks["gil rook"].text, LOOK)
                TestRunner:assertEquals(looks["mara venn"], nil)
                TestRunner:assertEquals(looks[3], nil)
                TestRunner:assertEquals(looks.tam, nil)
                looks["gil rook"] = nil
                TestRunner:assert(kept(store, "gil rook"), "the caller's own table: the store keeps its look")
                local n = #store.resolved
                TestRunner:assertEquals(next(ImageGenerator.readLooks(nil)), nil)
                TestRunner:assertEquals(next(ImageGenerator.readLooks("")), nil)
                TestRunner:assertEquals(next(ImageGenerator.readLooks(book .. ".gone")), nil)
                local data = xrayData()
                TestRunner:assertEquals(ImageGenerator.keepLook(book .. ".gone", nil, data, data.characters[1], "characters", LOOK), false,
                    "nothing is written beside a file that is not there")
                TestRunner:assertEquals(#store.resolved, n, "no book on the device: nothing is resolved")
                store.broken = true
                TestRunner:assertEquals(next(ImageGenerator.readLooks(book)), nil,
                    "settings that cannot be read: no look, and the picture is drawn all the same")
            end)
        end)
        TestRunner:test("entryNamed: the book's own entry by a name; the person where two share it; an old name when one entry alone has it", function()
            local data = xrayData()
            data.locations[2] = { name = "Gil Rook", description = "An inn named for him." }
            local item, key = ImageGenerator.entryNamed(data, "gil rook")
            TestRunner:assert(item == data.characters[1] and key == "characters", "the person first")
            item, key = ImageGenerator.entryNamed(data, "HOLLOWMERE")
            TestRunner:assert(item == data.locations[1] and key == "locations")
            TestRunner:assert(ImageGenerator.entryNamed(data, "The Grafter") == data.characters[1], "by an other name")
            data.characters[2].aliases = { "the grafter" }
            TestRunner:assertEquals(ImageGenerator.entryNamed(data, "the grafter"), nil, "two entries have it: neither")
            TestRunner:assertEquals(ImageGenerator.entryNamed(data, "Nobody"), nil)
            TestRunner:assertEquals(ImageGenerator.entryNamed(data, ""), nil)
            TestRunner:assertEquals(ImageGenerator.entryNamed(nil, "Gil Rook"), nil)
            -- a carried row is another book's entry
            data.characters[3] = { name = "Dorrit Hale", _carried = true }
            TestRunner:assertEquals(ImageGenerator.entryNamed(data, "Dorrit Hale"), nil)
        end)
        TestRunner:test("looksFor: the looks of the people a run's material describes, each once; no carried entry, no place", function()
            withBook(function(book, store)
                local data = xrayData()
                local gil = { name = "Gil Rook", type = "person" }
                TestRunner:assertEquals(#ImageGenerator.looksFor(book, nil, data, gil), 0, "none kept")
                store.data[ImageGenerator.LOOKS_KEY] = {
                    ["gil rook"] = { name = "Gil Rook", text = LOOK },
                    ["mara venn"] = { name = "Mara Venn", text = "A tall woman with cropped white hair." },
                    ["hollowmere"] = { name = "Hollowmere", text = "Grey water." },
                    ["dorrit hale"] = { name = "Dorrit Hale", text = "Round and red-faced." },
                }
                local looks = ImageGenerator.looksFor(book, nil, data, gil, {
                    { name = "Mara Venn", type = "person" }, { name = "Gil Rook", type = "person" },
                    { name = "Hollowmere", type = "place" }, { name = "Dorrit Hale", type = "person", carried = true },
                    { name = "Nobody", type = "person" },
                })
                TestRunner:assertEquals(#looks, 2)
                TestRunner:assertEquals(looks[1].name, "Gil Rook", "the entry to draw first")
                TestRunner:assertEquals(looks[1].text, LOOK)
                TestRunner:assertEquals(looks[2].name, "Mara Venn")
                TestRunner:assertEquals(#ImageGenerator.looksFor(book, nil, nil, gil), 0, "no X-Ray: no look")
                TestRunner:assertEquals(#ImageGenerator.looksFor(book, nil, data, nil, nil), 0)
                TestRunner:assertEquals(#ImageGenerator.looksFor(book, nil, data, nil, { { name = "Hollowmere", type = "place" } }), 0)
            end)
        end)

        -- A run about a book that has an X-Ray and kept looks (the book's
        -- settings stood in where the run reads them)
        local BOOK = { file = "/books/b.epub", title = "B" }
        local function withKept(looks, fn)
            local real_read, real_ac, real_overrides = ImageGenerator.readLooks,
                package.loaded["koassistant.artifacts.action_cache"], Gates.bookOverrides
            ImageGenerator.readLooks = function(file)
                local out = {}
                if file == BOOK.file then
                    for k, v in pairs(looks) do out[k] = v end
                end
                return out
            end
            package.loaded["koassistant.artifacts.action_cache"] = { parsedXrayFor = function(file)
                if file ~= BOOK.file then return nil end
                return { data = xrayData(), entry = { used_book_text = true, progress_decimal = 0.4 } }
            end }
            Gates.bookOverrides = function() return {} end
            local ok, err = pcall(fn)
            ImageGenerator.readLooks = real_read
            package.loaded["koassistant.artifacts.action_cache"], Gates.bookOverrides = real_ac, real_overrides
            if not ok then error(err, 0) end
        end
        local GIL_LOOK = { ["gil rook"] = { name = "Gil Rook", text = LOOK } }
        local function drawn() return { respond = function() return 200, PICTURE end } end
        TestRunner:test("a passage picture: a person's kept look reaches the writer with the entry, the rule with it, and the record says so", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withKept(GIL_LOOK, function()
                    withTransport(drawn(), function(cap)
                        ImageGenerator._askAndRun("openai", "Gil Rook met Mara Venn at Hollowmere.",
                            config({ enable_book_text_extraction = true }), mockSettings({}), BOOK, {})
                        local w = cap.writers[1]
                        TestRunner:assert(w, "the writer was asked")
                        local material = w.messages[#w.messages].content
                        TestRunner:assert(material:find('<xray_entry name="Gil Rook" type="person"', 1, true), material)
                        TestRunner:assert(material:find('<look of="Gil Rook">' .. LOOK .. "</look>", 1, true), material)
                        TestRunner:assertEquals(material:sub(-7), "</look>", "the look ends the material")
                        TestRunner:assert(not material:find('<look of="Mara Venn"', 1, true), "nobody else has one")
                        TestRunner:assert(w.cfg.system.text:find(PW.LOOK_RULE, 1, true), "the rule goes with it")
                        cap.step()
                        TestRunner:assert(cap.saved.provenance:find("the look you kept for Gil Rook", 1, true), cap.saved.provenance)
                        TestRunner:assertEquals(cap.saved.meta.look, nil, "nothing new is kept in the picture's record")
                    end)
                    -- a passage that names nobody with a look: the instructions as they were
                    withTransport(drawn(), function(cap)
                        ImageGenerator._askAndRun("openai", "Mara Venn counted the ledger.",
                            config({ enable_book_text_extraction = true }), mockSettings({}), BOOK, {})
                        local w = cap.writers[1]
                        TestRunner:assert(w.messages[#w.messages].content:find('<xray_entry name="Mara Venn"', 1, true), "her entry goes")
                        TestRunner:assert(not w.messages[#w.messages].content:find("<look", 1, true), "no look")
                        TestRunner:assert(not w.cfg.system.text:find("<look>", 1, true), "and no word of one")
                    end)
                    -- the writer off: a passage's framed prompt reads no entry, so no look
                    withTransport(drawn(), function(cap)
                        ImageGenerator._askAndRun("openai", "Gil Rook met Mara Venn.",
                            config({ enable_book_text_extraction = true, image_gen_writer = false }), mockSettings({}), BOOK, {})
                        TestRunner:assertEquals(#cap.writers, 0)
                        TestRunner:assert(not cap.body(1).prompt:find("grey beard", 1, true), cap.body(1).prompt)
                    end)
                end)
            end)
        end)
        TestRunner:test("a look goes only where its entry's description goes: Continue without leaves both out", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withKept(GIL_LOOK, function()
                    withTransport(drawn(), function(cap)
                        -- book text on Ask: the question; Continue without = this picture without the descriptions
                        ImageGenerator._askAndRun("openai", "Gil Rook met Mara Venn.", config({}), mockSettings({}), BOOK, {})
                        TestRunner:assertEquals(#cap.writers, 0, "asked first")
                        cap.tap("Continue without")
                        local w = cap.writers[1]
                        local material = w.messages[#w.messages].content
                        TestRunner:assert(not material:find("<xray_entry", 1, true), material)
                        TestRunner:assert(not material:find("<look", 1, true), material)
                        TestRunner:assert(not w.cfg.system.text:find("<look>", 1, true), "no rule without a look")
                        cap.step()
                        TestRunner:assert(not cap.saved.provenance:find("the look", 1, true), cap.saved.provenance)
                    end)
                end)
            end)
        end)
        TestRunner:test("Illustrate…: the entry's kept look beside its description; with Entry as is, in the description's place", function()
            local entry = { name = "Gil Rook", type = "person", description = "Grafts the salt-apple rows." }
            withApikeys({ openai = "sk-real-key" }, function()
                withKept(GIL_LOOK, function()
                    withTransport(drawn(), function(cap)
                        ImageGenerator._askAndRun("openai", "Gil Rook", config({ enable_book_text_extraction = true }),
                            mockSettings({}), BOOK, { entry = entry })
                        local w = cap.writers[1]
                        local material = w.messages[#w.messages].content
                        TestRunner:assert(material:find('<entry_to_draw name="Gil Rook" type="person">Grafts the salt-apple rows.</entry_to_draw>',
                            1, true), material)
                        TestRunner:assert(material:find('<look of="Gil Rook">' .. LOOK .. "</look>", 1, true), material)
                        TestRunner:assert(w.cfg.system.text:find("<entry_to_draw>", 1, true)
                            and w.cfg.system.text:find(PW.LOOK_RULE, 1, true), "the entry's instructions, with the rule")
                        cap.step()
                        TestRunner:assert(cap.saved.provenance:find("the X-Ray entry for Gil Rook, the look you kept for Gil Rook", 1, true),
                            cap.saved.provenance)
                    end)
                    -- the writer off: the entry's plain prompt says how they look, not what they do
                    withTransport(drawn(), function(cap)
                        ImageGenerator._askAndRun("openai", "Gil Rook",
                            config({ enable_book_text_extraction = true, image_gen_writer = false }), mockSettings({}), BOOK, { entry = entry })
                        TestRunner:assertEquals(#cap.writers, 0)
                        TestRunner:assert(cap.body(1).prompt:find("\n\nA portrait of Gil Rook: " .. LOOK .. "\n\n", 1, true), cap.body(1).prompt)
                        TestRunner:assert(not cap.body(1).prompt:find("Grafts", 1, true), cap.body(1).prompt)
                    end)
                    -- a writer that fails falls back on that plain prompt, the look in it
                    withTransport({ writer = function() return false end, respond = function() return 200, PICTURE end }, function(cap)
                        ImageGenerator._askAndRun("openai", "Gil Rook", config({ enable_book_text_extraction = true }),
                            mockSettings({}), BOOK, { entry = entry })
                        TestRunner:assert(cap.body(1).prompt:find("\n\nA portrait of Gil Rook: " .. LOOK .. "\n\n", 1, true), cap.body(1).prompt)
                    end)
                end)
                -- a person with no kept look: by the X-Ray's description
                withKept({}, function()
                    withTransport(drawn(), function(cap)
                        ImageGenerator._askAndRun("openai", "Gil Rook",
                            config({ enable_book_text_extraction = true, image_gen_writer = false }), mockSettings({}), BOOK, { entry = entry })
                        TestRunner:assert(cap.body(1).prompt:find("\n\nA portrait of Gil Rook: Grafts the salt-apple rows.\n\n", 1, true), cap.body(1).prompt)
                    end)
                end)
            end)
        end)

        -- The look's own requests (askLook): the prompt writer's model answered
        -- here, the book's settings and X-Ray stood in. spec.writer(n) = the
        -- n-th answer (false = it fails), spec.book_values = the book's own
        -- privacy values
        local function lookPlugin(features)
            return {
                settings = mockSettings(features),
                configuration = { provider = "anthropic", model = "claude-big", features = features },
                updateConfigFromSettings = function() end,
                getProviderDisplayName = function(_self, id) return id == "anthropic" and "Anthropic" or id end,
            }
        end
        local function withLookRequest(spec, fn)
            withBook(function(book, store)
                local real_ac, real_overrides = package.loaded["koassistant.artifacts.action_cache"], Gates.bookOverrides
                package.loaded["koassistant.artifacts.action_cache"] = { parsedXrayFor = function(file)
                    if file ~= book then return nil end
                    return { data = xrayData(), entry = { used_book_text = true, progress_decimal = 0.4 } }
                end }
                Gates.bookOverrides = function() return spec.book_values or {} end
                store.data.doc_props = { title = "The Orchard", authors = "N. Quill" }
                local ok, err = pcall(withTransport, { writer = spec.writer, offline = spec.offline,
                    respond = function() error("no picture is drawn") end }, function(cap)
                    fn(cap, book, store)
                end)
                package.loaded["koassistant.artifacts.action_cache"], Gates.bookOverrides = real_ac, real_overrides
                if not ok then error(err, 0) end
            end)
        end
        -- One request for Gil Rook's look; returns what came back
        local function askFor(book, features, more)
            local data = xrayData()
            local got = { stopped = 0 }
            local spec = { plugin = lookPlugin(features), file = book, item = data.characters[1], category_key = "characters",
                on_done = function(text) got.done = text end, on_stop = function() got.stopped = got.stopped + 1 end }
            for k, v in pairs(more or {}) do spec[k] = v end
            ImageGenerator.askLook(spec)
            return got
        end
        local PERSON = '<person name="Gil Rook" type="person" aliases="the grafter">Grafts the salt-apple rows.</person>'
        TestRunner:test("Draft from the book: the entry and the book to the prompt writer's model; its answer comes back as a look", function()
            local features = { enable_book_text_extraction = true }
            withLookRequest({ writer = function() return '"A lean man of about fifty,\nwith a grey beard."' end }, function(cap, book)
                local got = askFor(book, features)
                TestRunner:assertEquals(cap.network_checks, 1, "the network first")
                local w = cap.writers[1]
                TestRunner:assert(w, "book text is allowed: no question")
                TestRunner:assertEquals(w.cfg.provider, "anthropic", "the Prompt writer setting's model")
                TestRunner:assertEquals(w.cfg.system.text, PW.lookDraftSystemText({ spoiler = true }),
                    "the draft's instructions; spoiler protection is on as shipped")
                TestRunner:assertEquals(w.messages[#w.messages].content, PERSON .. '\n<book title="The Orchard" author="N. Quill"/>')
                TestRunner:assertEquals(w.cfg.features.enable_streaming, false)
                TestRunner:assertEquals(w.cfg.features.enable_web_search, false)
                TestRunner:assertEquals(got.done, "A lean man of about fifty, with a grey beard.", "cleaned, for the box")
                TestRunner:assertEquals(got.stopped, 0)
                TestRunner:assertEquals(cap.windows, 1, "one waiting window")
                TestRunner:assertEquals(features._data_once, nil)
            end)
            -- the Prompt setting on Passage as is: the model still drafts (the reader tapped for it)
            withLookRequest({ writer = function() return "A lean man." end }, function(cap, book)
                local got = askFor(book, { enable_book_text_extraction = true, image_gen_writer = false })
                TestRunner:assertEquals(#cap.writers, 1)
                TestRunner:assertEquals(got.done, "A lean man.")
            end)
        end)
        TestRunner:test("the draft names the book as the pictures' prompts do, and keeps to the reader's place only while protection is on", function()
            for _i, case in ipairs({
                { features = { book_info_in_chat = "none" }, book = "" },
                { features = { image_gen_frame_identity = false }, book = "" },
                { features = { book_info_in_chat = "title" }, book = '\n<book title="The Orchard"/>' },
                { features = { spoiler_free_chat = false }, book = '\n<book title="The Orchard" author="N. Quill"/>', open = true },
            }) do
                case.features.enable_book_text_extraction = true
                withLookRequest({ writer = function() return "A lean man." end }, function(cap, book)
                    askFor(book, case.features)
                    local w = cap.writers[1]
                    TestRunner:assertEquals(w.messages[#w.messages].content, PERSON .. case.book, "case " .. _i)
                    TestRunner:assertEquals(w.cfg.system.text, PW.lookDraftSystemText({ spoiler = not case.open }), "case " .. _i)
                end)
            end
        end)
        TestRunner:test("book text on Ask: the tap asks first, naming the writer's provider; Cancel sends nothing, Allow once is this request's alone", function()
            local features = {}
            withLookRequest({ writer = function() return "A lean man." end }, function(cap, book)
                local got = askFor(book, features)
                TestRunner:assertEquals(#cap.writers, 0, "nothing sent before the answer")
                local q = cap.shown[#cap.shown]
                TestRunner:assert(q.title:find("Look in pictures will send to Anthropic:", 1, true), q.title)
                TestRunner:assert(q.title:find("this entry's description from the book's X-Ray (built from its text)", 1, true), q.title)
                TestRunner:assert(not table.concat(cap.texts(), " | "):find("Continue without", 1, true),
                    "the description is the request: nothing to go on without")
                cap.tap("Cancel")
                TestRunner:assertEquals(#cap.writers, 0)
                TestRunner:assertEquals(got.stopped, 1, "the caller is told")
                got = askFor(book, features)
                cap.tap("Allow once")
                TestRunner:assertEquals(#cap.writers, 1)
                TestRunner:assertEquals(got.done, "A lean man.")
                TestRunner:assertEquals(features._data_once, nil, "the allowance stayed on the request's own copy")
                TestRunner:assertEquals(features.enable_book_text_extraction, nil, "and nothing was stored")
            end)
        end)
        TestRunner:test("the book's Never for book text refuses the look's request; no network, no request", function()
            withLookRequest({ book_values = { book_text = false }, writer = function() return "A lean man." end }, function(cap, book)
                local got = askFor(book, { enable_book_text_extraction = true })
                TestRunner:assertEquals(#cap.writers, 0)
                TestRunner:assertEquals(got.stopped, 1)
                local refusal = cap.shown[#cap.shown]
                TestRunner:assert(refusal and tostring(refusal.title or refusal.text):find("Look in pictures needs book text", 1, true),
                    tostring(refusal and (refusal.title or refusal.text)))
            end)
            withLookRequest({ offline = true, writer = function() return "A lean man." end }, function(cap, book)
                local got = askFor(book, { enable_book_text_extraction = true })
                TestRunner:assertEquals(cap.network_checks, 1)
                TestRunner:assertEquals(#cap.writers, 0, "Wi-Fi declined: nothing is sent")
                TestRunner:assertEquals(#cap.shown, 0, "and nothing is shown")
                TestRunner:assertEquals(got.done, nil)
            end)
            -- no plugin to send with
            local stopped = 0
            withLookRequest({}, function(cap, book)
                ImageGenerator.askLook({ plugin = nil, file = book, item = xrayData().characters[1], category_key = "characters",
                    on_done = function() end, on_stop = function() stopped = stopped + 1 end })
                TestRunner:assertEquals(stopped, 1)
                TestRunner:assert(cap.shown[#cap.shown].text:find("Image generation is not available here.", 1, true))
            end)
        end)
        TestRunner:test("Keep this look…: the picture's prompt and the entry; a prompt without the person and a failure are said", function()
            local features = { enable_book_text_extraction = true }
            local answers = { "A wiry man with a grey beard.", "NONE", false }
            local from = { prompt = "A wiry man with a grey beard at an orchard gate. " .. PW.NO_TEXT,
                prompt_kinds = { "nearby_text", "book_text" } }
            withLookRequest({ writer = function(n) return answers[n] end }, function(cap, book)
                local got = askFor(book, features, from)
                local w = cap.writers[1]
                TestRunner:assertEquals(w.cfg.system.text, PW.lookFromPromptSystemText())
                TestRunner:assertEquals(w.messages[#w.messages].content,
                    "<prompt>A wiry man with a grey beard at an orchard gate.</prompt>\n" .. PERSON)
                TestRunner:assertEquals(got.done, "A wiry man with a grey beard.")
                TestRunner:assert(cap.status_text == nil or type(cap.status_text) == "string")
                got = askFor(book, features, from)
                TestRunner:assertEquals(got.done, nil)
                TestRunner:assertEquals(got.stopped, 1)
                TestRunner:assertEquals(cap.shown[#cap.shown].text, "This picture's prompt does not say how Gil Rook looks.")
                got = askFor(book, features, from)
                TestRunner:assertEquals(got.stopped, 1)
                TestRunner:assert(cap.shown[#cap.shown].text:find("The look could not be written (", 1, true), cap.shown[#cap.shown].text)
            end)
            -- what the picture's prompt carries is asked for too: the text around on Ask
            withLookRequest({ writer = function() return "A wiry man." end }, function(cap, book)
                local got = askFor(book, { enable_book_text_extraction = true, nearby_text_sharing = "ask" }, from)
                TestRunner:assertEquals(#cap.writers, 0)
                local q = cap.shown[#cap.shown]
                TestRunner:assert(q.title:find("text from the book's pages, in this picture's prompt", 1, true), q.title)
                cap.tap("Allow once")
                TestRunner:assertEquals(got.done, "A wiry man.")
            end)
            withLookRequest({ writer = function() return "A wiry man." end }, function(cap, book)
                askFor(book, {}, from)
                local q = cap.shown[#cap.shown]
                TestRunner:assert(q.title:find("this picture's prompt and this entry's description from the book's X-Ray (built from the book's text)",
                    1, true), q.title)
            end)
        end)

        -- The look's box and the popup's line, on stand-in widgets
        local function withBox(fn)
            local UIManager = require("ui/uimanager")
            local saved = { show = UIManager.show, close = UIManager.close, input = package.loaded["ui/widget/inputdialog"],
                ac = package.loaded["koassistant.artifacts.action_cache"], ask = ImageGenerator.askLook }
            local ui = { boxes = {}, shown = {}, closed = {} }
            package.loaded["ui/widget/inputdialog"] = {
                new = function(_self, o)
                    o.typed = o.input
                    o.keyboard = false
                    o.getInputText = function(self_d) return self_d.typed end
                    o.setInputText = function(self_d, text) self_d.typed = text end
                    o.onShowKeyboard = function(self_d) self_d.keyboard = true end
                    o.onCloseKeyboard = function(self_d) self_d.keyboard = false end
                    o.isKeyboardVisible = function(self_d) return self_d.keyboard end
                    ui.boxes[#ui.boxes + 1] = o
                    return o
                end,
            }
            UIManager.show = function(_self, w) ui.shown[#ui.shown + 1] = w end
            UIManager.close = function(_self, w) ui.closed[w] = true end
            package.loaded["koassistant.artifacts.action_cache"] = { parsedXrayFor = function()
                return { data = xrayData(), entry = { progress_decimal = 0.4 } }
            end }
            ImageGenerator.askLook = function(spec) ui.asked = spec end
            -- (the stand-in screen has no scale of its own)
            local screen = require("device").screen
            local real_scale = rawget(screen, "scaleBySize")
            screen.scaleBySize = real_scale or function(_self, px) return px end
            function ui.tap(box, text)
                for _i, row in ipairs(box.buttons) do
                    for _j, b in ipairs(row) do
                        if b.text == text then return b.callback() end
                    end
                end
                error("no button " .. text, 2)
            end
            function ui.words(box)
                local out = {}
                for _i, row in ipairs(box.buttons) do
                    local line = {}
                    for _j, b in ipairs(row) do line[#line + 1] = b.text end
                    out[#out + 1] = table.concat(line, " | ")
                end
                return table.concat(out, " / ")
            end
            local ok, err = pcall(fn, ui)
            UIManager.show, UIManager.close = saved.show, saved.close
            package.loaded["ui/widget/inputdialog"] = saved.input
            package.loaded["koassistant.artifacts.action_cache"] = saved.ac
            ImageGenerator.askLook = saved.ask
            screen.scaleBySize = real_scale
            if not ok then error(err, 0) end
        end
        TestRunner:test("the look's words: the row says where it was kept, the box what works, the popup's line whose, in one line", function()
            TestRunner:assertEquals(ImageOptions.lookLabel(nil), "Look in pictures…")
            TestRunner:assertEquals(ImageOptions.lookLabel({ text = LOOK }), "Look in pictures (kept)…")
            TestRunner:assertEquals(ImageOptions.lookLabel({ text = LOOK, at = 0.2 }), "Look in pictures (kept at 20%)…")
            TestRunner:assertEquals(ImageOptions.lookLabel({ text = LOOK, at = 0.996 }), "Look in pictures (kept at 100%)…")
            TestRunner:assertEquals(ImageOptions.lookLabel({ text = LOOK, at = 0 }), "Look in pictures (kept at 0%)…")
            local hint = ImageOptions.lookHint(nil)
            TestRunner:assertEquals(hint,
                "How this person looks in every picture of this book: face, hair, build, age. Clothes are better left to the scene.")
            TestRunner:assertEquals(ImageOptions.lookHint({ text = LOOK, at = 0.4 }), hint .. "\nKept when the book's X-Ray reached 40%.")
            TestRunner:assertEquals(ImageOptions.lookHint({ text = LOOK }), hint, "a look with no place recorded says none")
            TestRunner:assertEquals(ImageOptions.keptLine({ "Gil Rook" }), "Uses the look you kept for Gil Rook. Tap to change.")
            TestRunner:assertEquals(ImageOptions.keptLine({ "Gil Rook", "Mara Venn" }),
                "Uses the looks you kept for Gil Rook and Mara Venn. Tap to change.")
            TestRunner:assertEquals(ImageOptions.keptLine({ "Gil Rook", "Mara Venn", "Tam" }),
                "Uses the looks you kept for 3 people. Tap to change.")
            -- the popup's text budget: two lines of grey text at most, whatever the names
            local long = string.rep("Bartholomew ", 8)
            for _i, names in ipairs({ { long }, { long, long }, { long, long, long, long, long } }) do
                local line = ImageOptions.keptLine(names)
                TestRunner:assert(#line <= 150, #names .. " long names: " .. #line .. " characters")
                TestRunner:assert(not line:find("\226\128\148", 1, true), "no em dash")
            end
        end)
        TestRunner:test("the look's box: Save keeps what it holds, an emptied box removes the look, Remove removes it, Cancel changes nothing", function()
            withBook(function(book, store)
                withBox(function(ui)
                    local data = xrayData()
                    local gil = data.characters[1]
                    local closes = 0
                    local function open(text)
                        ImageOptions.showLook({}, { file = book, data = data, item = gil, category_key = "characters", text = text,
                            on_close = function() closes = closes + 1 end })
                        return ui.boxes[#ui.boxes]
                    end
                    local box = open()
                    TestRunner:assertEquals(box.title, "Look in pictures: Gil Rook")
                    TestRunner:assertEquals(box.input, "", "empty by default")
                    TestRunner:assertEquals(box.description, ImageOptions.lookHint(nil))
                    TestRunner:assert(box.input_hint:find("^For example: "), "an example, in grey")
                    TestRunner:assertEquals(ui.words(box), "Draft from the book / Cancel | Save", "nothing to remove yet")
                    TestRunner:assertEquals(ui.shown[#ui.shown], box)
                    -- an empty box saved is a Cancel
                    ui.tap(box, "Save")
                    TestRunner:assertEquals(store.data[ImageGenerator.LOOKS_KEY], nil)
                    TestRunner:assert(ui.closed[box] and closes == 1)
                    box = open()
                    box.typed = "  A lean man\nof fifty. "
                    ui.tap(box, "Save")
                    TestRunner:assertEquals(kept(store, "gil rook").text, "A lean man of fifty.")
                    TestRunner:assertEquals(kept(store, "gil rook").at, 0.4, "where the book's X-Ray has reached")
                    TestRunner:assertEquals(closes, 2)
                    -- a kept look: the box opens on it, says where it was kept, and can remove it
                    box = open()
                    TestRunner:assertEquals(box.input, "A lean man of fifty.")
                    TestRunner:assertEquals(box.description, ImageOptions.lookHint({ at = 0.4 }))
                    TestRunner:assertEquals(ui.words(box), "Draft from the book / Cancel | Remove | Save")
                    box.typed = "something else"
                    ui.tap(box, "Cancel")
                    TestRunner:assertEquals(kept(store, "gil rook").text, "A lean man of fifty.", "Cancel changes nothing")
                    box = open()
                    ui.tap(box, "Remove")
                    TestRunner:assertEquals(store.data[ImageGenerator.LOOKS_KEY], nil)
                    TestRunner:assertEquals(closes, 4)
                    -- an emptied box of a kept look removes it
                    ImageGenerator.keepLook(book, nil, data, gil, "characters", LOOK, 0.4)
                    box = open()
                    box.typed = "  "
                    ui.tap(box, "Save")
                    TestRunner:assertEquals(store.data[ImageGenerator.LOOKS_KEY], nil)
                    -- opened with a text of its own (a draft, a look read from a picture): shown, not kept
                    ImageGenerator.keepLook(book, nil, data, gil, "characters", LOOK, 0.4)
                    box = open("A wiry man.")
                    TestRunner:assertEquals(box.input, "A wiry man.")
                    TestRunner:assertEquals(kept(store, "gil rook").text, LOOK, "the kept look is untouched until Save")
                    ui.tap(box, "Save")
                    TestRunner:assertEquals(kept(store, "gil rook").text, "A wiry man.")
                end)
            end)
        end)
        TestRunner:test("Draft from the book: the box stays open under the request, and no way out of it loses what was typed", function()
            withBook(function(book, store)
                withBox(function(ui)
                    local data = xrayData()
                    local plugin = { name = "the plugin" }
                    ImageOptions.showLook(plugin, { file = book, ui = "the ui", data = data, item = data.characters[1],
                        category_key = "characters" })
                    local box = ui.boxes[1]
                    box.typed = "typed first"
                    box.keyboard = true
                    ui.tap(box, "Draft from the book")
                    local spec = ui.asked
                    TestRunner:assert(spec and spec.plugin == plugin and spec.file == book and spec.ui == "the ui"
                        and spec.item == data.characters[1] and spec.category_key == "characters", "the request is for this entry")
                    TestRunner:assertEquals(spec.prompt, nil, "a draft, not a look read from a picture")
                    TestRunner:assert(not ui.closed[box], "the box stays open")
                    TestRunner:assertEquals(box.keyboard, false, "its keyboard out of the way")
                    TestRunner:assertEquals(box.typed, "typed first")
                    -- the question cancelled, the request stopped or failed: as it was, the keyboard back
                    spec.on_stop()
                    TestRunner:assertEquals(box.typed, "typed first")
                    TestRunner:assertEquals(box.keyboard, true)
                    TestRunner:assertEquals(#ui.boxes, 1, "no second box")
                    -- the draft takes the text's place; nothing is kept before Save
                    ui.tap(box, "Draft from the book")
                    ui.asked.on_done("A lean man of fifty.")
                    TestRunner:assertEquals(box.typed, "A lean man of fifty.")
                    TestRunner:assertEquals(box.keyboard, true)
                    TestRunner:assertEquals(store.data[ImageGenerator.LOOKS_KEY], nil)
                    -- a reader with keys has no keyboard on screen: none appears
                    box.keyboard = false
                    ui.tap(box, "Draft from the book")
                    ui.asked.on_done("Another draft.")
                    TestRunner:assertEquals(box.keyboard, false)
                    ui.tap(box, "Draft from the book")
                    ui.asked.on_stop()
                    TestRunner:assertEquals(box.keyboard, false)
                    -- the box closed while the network was awaited: the draft is shown all the same
                    box.keyboard = true
                    ui.tap(box, "Draft from the book")
                    local late = ui.asked
                    ui.tap(box, "Cancel")
                    late.on_stop()
                    TestRunner:assertEquals(box.keyboard, false, "no keyboard for a box that is gone")
                    late.on_done("A late draft.")
                    TestRunner:assertEquals(#ui.boxes, 2)
                    TestRunner:assertEquals(ui.boxes[2].input, "A late draft.")
                    TestRunner:assertEquals(box.typed, "Another draft.", "the closed box is left alone")
                end)
            end)
        end)
        TestRunner:test("the picture popup: one grey line while a kept look will be used; a tap opens the look", function()
            withBook(function(book, store)
                withBox(function(ui)
                    local data = xrayData()
                    store.data[ImageGenerator.LOOKS_KEY] = {
                        ["gil rook"] = { name = "Gil Rook", text = LOOK, at = 0.4 },
                        ["hollowmere"] = { name = "Hollowmere", text = "Grey water." },
                    }
                    local features = { image_gen_provider = "openai" }
                    local plugin = {
                        settings = { readSetting = function(_self, k) return k == "features" and features or nil end },
                        updateConfigFromSettings = function() end,
                        getCurrentModel = function() return "claude-big" end,
                        imageStyleItems = function() return {} end,
                        showQuickSettingsPopup = function() end,
                    }
                    local rebuilt = 0
                    local function rowsOf(spec)
                        local ids, by = {}, {}
                        for _idx, r in ipairs(ImageOptions.rows(plugin, spec, function() rebuilt = rebuilt + 1 end)) do
                            ids[#ids + 1] = r.id
                            by[r.id] = r
                        end
                        return table.concat(ids, ","), by
                    end
                    local function subject(item, key)
                        return { writer = true, note = true, book = book, state = {},
                            subject = { data = data, item = item, category_key = key } }
                    end
                    withApikeys({ openai = "sk-real-key" }, function()
                        -- Illustrate…: the entry to draw
                        local ids, by = rowsOf(subject(data.characters[1], "characters"))
                        TestRunner:assertEquals(ids, "picture,kept_look,prompt,style,look,drawn", "under the picture's own buttons")
                        TestRunner:assertEquals(by.kept_look.kind, "line")
                        TestRunner:assertEquals(by.kept_look.text, "Uses the look you kept for Gil Rook. Tap to change.")
                        -- it stays with Passage as is: the entry's own prompt carries the look
                        features.image_gen_writer = false
                        ids = rowsOf(subject(data.characters[1], "characters"))
                        TestRunner:assert(ids:find("kept_look", 1, true), ids)
                        features.image_gen_writer = nil
                        -- a person without one, a place: no line
                        ids = rowsOf(subject(data.characters[2], "characters"))
                        TestRunner:assertEquals(ids, "picture,prompt,style,look,drawn")
                        ids = rowsOf(subject(data.locations[1], "locations"))
                        TestRunner:assertEquals(ids, "picture,prompt,style,look,drawn", "a place has no look")
                        -- a passage: the people on the picture's list, while the prompt writer reads them
                        local passage = { writer = true, note = true, book = book, xray = data, passage = "Gil Rook met Mara Venn.",
                            state = { picked = { "Mara Venn", "Hollowmere", "Gil Rook" } } }
                        ids, by = rowsOf(passage)
                        TestRunner:assertEquals(ids, "picture,kept_look,prompt,style,look,drawn")
                        TestRunner:assertEquals(by.kept_look.text, "Uses the look you kept for Gil Rook. Tap to change.")
                        passage.state.picked = { "Mara Venn" }
                        TestRunner:assertEquals(rowsOf(passage), "picture,prompt,style,look,drawn", "nobody on the list has one")
                        passage.state.picked = { "Gil Rook" }
                        features.image_gen_writer = false
                        TestRunner:assertEquals(rowsOf(passage), "picture,prompt,style,look,drawn",
                            "Passage as is reads no entry: no look goes, no line")
                        features.image_gen_writer = nil
                        passage.book = nil
                        TestRunner:assertEquals(rowsOf(passage), "picture,prompt,style,look,drawn", "no book: no look")
                        -- the gallery's settings panel has no picture of its own: no line
                        TestRunner:assertEquals(rowsOf({ book = book }), "style,look,drawn")
                        -- a tap opens the look; closing it builds the popup again
                        ids, by = rowsOf(subject(data.characters[1], "characters"))
                        by.kept_look.callback()
                        local box = ui.boxes[#ui.boxes]
                        TestRunner:assertEquals(box.title, "Look in pictures: Gil Rook")
                        TestRunner:assertEquals(box.input, LOOK)
                        ui.tap(box, "Remove")
                        TestRunner:assertEquals(rebuilt, 1)
                        TestRunner:assertEquals(rowsOf(subject(data.characters[1], "characters")), "picture,prompt,style,look,drawn",
                            "the look removed: the line is gone")
                        -- two people with a look: the line names both, a tap asks whose
                        store.data[ImageGenerator.LOOKS_KEY] = {
                            ["gil rook"] = { name = "Gil Rook", text = LOOK },
                            ["mara venn"] = { name = "Mara Venn", text = "A tall woman with cropped white hair." },
                        }
                        passage.book = book
                        passage.state.picked = { "Mara Venn", "Gil Rook" }
                        ids, by = rowsOf(passage)
                        TestRunner:assertEquals(by.kept_look.text, "Uses the looks you kept for Mara Venn and Gil Rook. Tap to change.")
                        local n = #ui.boxes
                        by.kept_look.callback()
                        local whose = ui.shown[#ui.shown]
                        TestRunner:assertEquals(whose.title, "Look in pictures")
                        TestRunner:assertEquals(whose.buttons[1][1].text, "Mara Venn")
                        TestRunner:assertEquals(whose.buttons[2][1].text, "Gil Rook")
                        TestRunner:assertEquals(#ui.boxes, n, "no box before the pick")
                        whose.buttons[2][1].callback()
                        TestRunner:assert(ui.closed[whose], "the list closes")
                        TestRunner:assertEquals(ui.boxes[#ui.boxes].title, "Look in pictures: Gil Rook")
                    end)
                end)
            end)
        end)
        TestRunner:test("the gallery: the persons of the book's own X-Ray a picture shows, whose look can be kept from it", function()
            withBook(function(book)
                local real_ac = package.loaded["koassistant.artifacts.action_cache"]
                local data = xrayData()
                package.loaded["koassistant.artifacts.action_cache"] = { parsedXrayFor = function(file)
                    return file == book and { data = data, entry = {} } or nil
                end }
                local ok, err = pcall(function()
                    local B = loadBrowser()
                    local people = B.lookPeople({ book_file = book,
                        entries = { "Hollowmere", "the grafter", "Gil Rook", "Mara Venn", "Nobody" } })
                    TestRunner:assertEquals(#people, 2, "the place and the unknown name left out, a person once")
                    TestRunner:assertEquals(people[1].name, "Gil Rook")
                    TestRunner:assert(people[1].item == data.characters[1] and people[1].category_key == "characters"
                        and people[1].data == data, "with the entry, for the look's box")
                    TestRunner:assertEquals(people[2].name, "Mara Venn")
                    TestRunner:assertEquals(#B.lookPeople({ book_file = book, entries = { "Hollowmere" } }), 0, "a place alone: nobody")
                    TestRunner:assertEquals(#B.lookPeople({ book_file = book .. ".gone", entries = { "Gil Rook" } }), 0, "the book is gone")
                    TestRunner:assertEquals(#B.lookPeople({ entries = { "Gil Rook" } }), 0, "a picture without a book")
                    TestRunner:assertEquals(#B.lookPeople({ book_file = book }), 0, "no entries recorded")
                    TestRunner:assertEquals(#B.lookPeople(nil), 0)
                end)
                package.loaded["koassistant.artifacts.action_cache"] = real_ac
                if not ok then error(err, 0) end
            end)
        end)

        print("  [A picture in the reader's own words (B965)]")
        local PromptWriter = require("koassistant.images.prompt_writer")
        local build = ImageGenerator.buildWordsPrompt
        TestRunner:test("buildWordsPrompt: the words whole and unchanged under the style; outside a book nothing else", function()
            TestRunner:assertEquals(build("an owl", nil, {}), "An illustration.\n\nan owl")
            TestRunner:assertEquals(build("an owl", {}, { image_gen_style = "ink" }), "An ink drawing.\n\nan owl")
            -- a style typed with a full stop does not end in two
            TestRunner:assertEquals(build("an owl", nil, { image_gen_style = "custom", image_gen_style_custom = "a 1920s travel poster." }),
                "A 1920s travel poster.\n\nan owl")
            TestRunner:assertEquals(build("an owl", nil, { image_gen_style = "none" }), "an owl", "None: just the words")
            -- nothing says there is to be no text: a poster with a title is the reader's to ask for
            TestRunner:assert(not build("a poster that says HOLLOWMERE", {}, {}):find("no text", 1, true))
        end)
        TestRunner:test("buildWordsPrompt: words that say how the picture is made go without the Style, unless the reader put it over them", function()
            local film = { image_gen_style = "film" }
            TestRunner:assertEquals(build("A photo of an owl.", {}, film), "A photo of an owl.")
            TestRunner:assertEquals(build("A photo of an owl.", { style_over = true }, film), "A cinematic film still.\n\nA photo of an owl.")
            TestRunner:assertEquals(build("a man with a photo of his wife", {}, film), "A cinematic film still.\n\na man with a photo of his wife",
                "a photo IN the picture")
            -- a picked layout is another thing than the look: it goes either way, alone where the words have the look
            TestRunner:assertEquals(build("a cartoon of an owl hunting", nil, { image_gen_layout = "storyboard", image_gen_style = "ink" }),
                "A wordless storyboard of three or four panels in reading order.\n\na cartoon of an owl hunting")
            TestRunner:assertEquals(build("the owl's wood", nil, { image_gen_layout = "map", image_gen_style = "ink" }),
                "A map or diagram, drawn as an ink drawing.\n\nthe owl's wood")
        end)
        TestRunner:test("buildWordsPrompt in a book: who the words name, by the kept look or the description, and the book by the Book info level", function()
            local meta = { title = "Salt", author = "A. Writer" }
            local entries = { { name = "Gil Rook", type = "person", description = "Grafts the rows." },
                { name = "Hollowmere", type = "place", description = "A drowned village." },
                { name = "Nobody", type = "person" } }
            TestRunner:assertEquals(build("Gil Rook at Hollowmere", { entries = entries,
                looks = { { name = "Gil Rook", text = LOOK } }, book_metadata = meta }, {}),
                "An illustration.\n\nGil Rook at Hollowmere\n\nGil Rook: " .. LOOK .. "\nHollowmere: A drowned village.\n\n"
                .. "In the time and place of Salt by A. Writer.",
                "the kept look instead of the description, the place by its own; an entry with nothing to say is no line")
            TestRunner:assertEquals(build("x", { book_metadata = meta, book_info_level = "title" }, {}),
                "An illustration.\n\nx\n\nIn the time and place of Salt.")
            TestRunner:assertEquals(build("x", { book_metadata = meta, book_info_level = "none" }, {}),
                "An illustration.\n\nx", "nothing names the book")
            TestRunner:assertEquals(build("x", { book_metadata = meta }, { image_gen_frame_identity = false }),
                "An illustration.\n\nx", "Include book title/author off")
        end)
        TestRunner:test("restyleFramed under the reader's own words: the style asked for now goes in front of them, and only once", function()
            local restyle, ink, wood = ImageGenerator.restyleFramed, "an ink drawing", "a woodcut print"
            TestRunner:assertEquals(restyle(build("an owl", nil, { image_gen_style = "ink" }), wood, false, ink), "A woodcut print.\n\nan owl")
            local photo = restyle(build("a photo of an owl", nil, { image_gen_style = "ink" }), wood, false, ink)
            TestRunner:assertEquals(photo, "A woodcut print.\n\na photo of an owl", "whatever the words call the picture")
            TestRunner:assertEquals(restyle(photo, "a book illustration", true, wood), "An illustration.\n\na photo of an owl",
                "again, and to the default: swapped, never added to")
            -- what the reader wrote in several paragraphs stays whole
            local long = build("An owl.\n\nStyle: like my aunt's drawings.", nil, {})
            TestRunner:assertEquals(restyle(long, "a pencil sketch", false, "a book illustration"),
                "A pencil sketch.\n\nAn owl.\n\nStyle: like my aunt's drawings.")
        end)
        -- The run, with the book's X-Ray and its kept looks
        local function withXray(book, fn)
            local Gates = require("koassistant.request.privacy_gates")
            local real_ac, real_overrides = package.loaded["koassistant.artifacts.action_cache"], Gates.bookOverrides
            package.loaded["koassistant.artifacts.action_cache"] = { parsedXrayFor = function(file)
                return file == book and { data = xrayData(), entry = { used_book_text = true } } or nil
            end }
            Gates.bookOverrides = function() return {} end
            local ok, err = pcall(withApikeys, { openai = "sk-real-key" }, fn)
            package.loaded["koassistant.artifacts.action_cache"], Gates.bookOverrides = real_ac, real_overrides
            if not ok then error(err, 0) end
        end
        TestRunner:test("the run: as typed unless the reader turned the writer on for their own words; a passage's setting decides nothing here", function()
            withApikeys({ openai = "sk-real-key" }, function()
                for _idx, features in ipairs({ {}, { image_gen_writer = true }, { image_gen_writer = false } }) do
                    withRun("unused", function(cap)
                        ImageGenerator._askAndRun("openai", "a photo of an owl", config(features), mockSettings({}), nil, { words = true })
                        TestRunner:assertEquals(cap.writer, nil, "no text request")
                        for _j, w in ipairs(cap.shown) do
                            TestRunner:assertEquals(w.buttons, nil, "and no question: the words are the reader's own")
                        end
                        TestRunner:assertEquals(cap.image.prompt, "a photo of an owl", "a photo, as they say: no style")
                    end)
                end
                withRun("A photograph of a barn owl on a post at dusk. The sign says \"KEEP OUT\".", function(cap)
                    ImageGenerator._askAndRun("openai", "a photo of an owl on a sign that says KEEP OUT",
                        config({ image_gen_words_writer = true, image_gen_writer = false }), mockSettings({}), nil, { words = true })
                    TestRunner:assert(cap.writer, "the writer reads them")
                    local system = cap.writer.cfg.system.text
                    TestRunner:assertEquals(system, PromptWriter.wordsSystemText({}), "with no book, nothing about one")
                    local material = cap.writer.messages[#cap.writer.messages].content
                    TestRunner:assert(material:find("<reader_request>a photo of an owl on a sign that says KEEP OUT</reader_request>", 1, true), material)
                    TestRunner:assert(not material:find("<passage>", 1, true), material)
                    TestRunner:assertEquals(cap.image.prompt,
                        "A photograph of a barn owl on a post at dusk. The sign says \"KEEP OUT\".",
                        "its answer whole: no line that forbids the words the reader asked for")
                end)
                -- the writer fails: the words as typed
                withRun(false, function(cap)
                    ImageGenerator._askAndRun("openai", "an owl", config({ image_gen_words_writer = true }), mockSettings({}), nil, { words = true })
                    TestRunner:assertEquals(cap.image.prompt, "An illustration.\n\nan owl")
                    TestRunner:assert(cap.status_text:find("drawing from your words as typed", 1, true), cap.status_text)
                end)
            end)
        end)
        TestRunner:test("the run: the Style the reader put over their words goes with them, typed or written by AI", function()
            withApikeys({ openai = "sk-real-key" }, function()
                local function run(features, style_over, answer)
                    local got
                    withRun(answer or "unused", function(cap)
                        ImageGenerator._askAndRun("openai", "a photo of an owl", config(features), mockSettings({}), nil,
                            { words = true, style_over = style_over })
                        got = { prompt = cap.image.prompt, system = cap.writer and cap.writer.cfg.system.text,
                            material = cap.writer and cap.writer.messages[#cap.writer.messages].content }
                    end)
                    return got
                end
                TestRunner:assertEquals(run({ image_gen_style = "ink" }).prompt, "a photo of an owl")
                TestRunner:assertEquals(run({ image_gen_style = "ink" }, true).prompt, "An ink drawing.\n\na photo of an owl")
                local written = { image_gen_style = "ink", image_gen_words_writer = true }
                local got = run(written, nil, "A photograph of an owl.")
                TestRunner:assert(not got.material:find("<style>", 1, true), "the writer is not told a style the words overrule: " .. got.material)
                got = run(written, true, "An ink drawing of an owl.")
                TestRunner:assert(got.material:find("<style>an ink drawing</style>", 1, true), got.material)
                TestRunner:assertEquals(got.system, PromptWriter.wordsSystemText({ style_over = true }))
                TestRunner:assert(got.system:find("whatever the request calls it", 1, true), got.system)
                -- words that leave it open: the style as material, and the usual rule
                withRun("An owl.", function(cap)
                    ImageGenerator._askAndRun("openai", "an owl", config(written), mockSettings({}), nil, { words = true })
                    TestRunner:assert(cap.writer.messages[#cap.writer.messages].content:find("<style>an ink drawing</style>", 1, true))
                    TestRunner:assertEquals(cap.writer.cfg.system.text, PromptWriter.wordsSystemText({}))
                end)
            end)
        end)
        TestRunner:test("the run in a book: the picked entries go along as typed too, asked for as X-Ray descriptions are; the writer reads the same", function()
            withBook(function(book, store)
                withXray(book, function()
                    store.data[ImageGenerator.LOOKS_KEY] = { ["gil rook"] = { name = "Gil Rook", text = LOOK } }
                    local info = { file = book, title = "Salt" }
                    local function opts() return { words = true, picked = { "Gil Rook" },
                        book_metadata = { title = "Salt", author = "A" } } end
                    withRun("unused", function(cap)
                        ImageGenerator._askAndRun("openai", "Gil Rook at the gate", config({ enable_book_text_extraction = true }),
                            mockSettings({}), info, opts())
                        TestRunner:assertEquals(cap.writer, nil)
                        TestRunner:assert(cap.image.prompt:find("\n\nGil Rook: " .. LOOK .. "\n\n", 1, true), cap.image.prompt)
                        TestRunner:assert(cap.image.prompt:find("In the time and place of Salt by A.", 1, true), cap.image.prompt)
                        -- a name the words hold and the reader took off the list stays out
                        local o = opts()
                        o.picked = {}
                        ImageGenerator._askAndRun("openai", "Gil Rook at the gate", config({ enable_book_text_extraction = true }),
                            mockSettings({}), info, o)
                        TestRunner:assert(not cap.image.prompt:find("Gil Rook: ", 1, true), cap.image.prompt)
                    end)
                    -- book text on Ask: the question names the descriptions, and only the image provider
                    withRun("unused", function(cap)
                        ImageGenerator._askAndRun("openai", "Gil Rook at the gate", config({}), mockSettings({}), info, opts())
                        TestRunner:assertEquals(cap.image, nil, "nothing sent before the answer")
                        local title = cap.shown[1] and cap.shown[1].title or ""
                        TestRunner:assert(title:find("Gil Rook", 1, true) and title:find("OpenAI", 1, true), title)
                        TestRunner:assert(not title:find("write the prompt", 1, true), "nobody writes it: " .. title)
                    end)
                    withRun("A lean man at a gate.", function(cap)
                        local o = opts()
                        o.background, o.spoiler = "Cornwall", true
                        ImageGenerator._askAndRun("openai", "Gil Rook at the gate",
                            config({ enable_book_text_extraction = true, image_gen_words_writer = true }), mockSettings({}), info, o)
                        local material = cap.writer.messages[#cap.writer.messages].content
                        TestRunner:assert(material:find('<look of="Gil Rook"', 1, true), material)
                        TestRunner:assert(material:find("<background>Cornwall</background>", 1, true), material)
                        TestRunner:assertEquals(cap.writer.cfg.system.text, PromptWriter.wordsSystemText({ entries = true,
                            book = true, background = true, looks = true, spoiler = true }))
                    end)
                end)
            end)
        end)
        TestRunner:test("the popup in the reader's own words: the words on a row of their own, the entries live either way, Prompt on As you typed it", function()
            withBook(function(book, store)
                withBox(function(ui)
                    local data = xrayData()
                    local features = { image_gen_provider = "openai" }
                    local popup
                    local plugin = {
                        settings = { data = { features = features },
                            readSetting = function(_self, k) return k == "features" and features or nil end,
                            saveSetting = function(_self, k, v) if k == "features" then features = v end end,
                            flush = function() end },
                        updateConfigFromSettings = function() end,
                        getCurrentModel = function() return "claude-big" end,
                        imageStyleItems = function() return {} end,
                        showQuickSettingsPopup = function(_self, title, items, _close, on_close)
                            popup = { title = title, items = items, on_close = on_close }
                        end,
                    }
                    local rebuilt = 0
                    local state = {}
                    local spec = { words = true, writer = true, book = book, xray = data, state = state }
                    local function rowsOf()
                        local ids, by = {}, {}
                        for _idx, r in ipairs(ImageOptions.rows(plugin, spec, function() rebuilt = rebuilt + 1 end)) do
                            ids[#ids + 1] = r.id
                            by[r.id] = r
                        end
                        return table.concat(ids, ","), by
                    end
                    withApikeys({ openai = "sk-real-key" }, function()
                        local ids, by = rowsOf()
                        TestRunner:assertEquals(ids, "words,picture,prompt,style,look,drawn")
                        TestRunner:assertEquals(by.words.items[1].text, "What to draw…", "nothing typed yet")
                        TestRunner:assertEquals(#by.picture.items, 1, "the entries, and no note: the words say it all")
                        TestRunner:assertEquals(by.prompt.items[1].text, "Prompt: As you typed it ▾")
                        -- the box: the words, then the entries they name on the list
                        by.words.items[1].callback()
                        local box = ui.boxes[#ui.boxes]
                        TestRunner:assertEquals(box.title, "What to draw")
                        TestRunner:assertEquals(box.input, "")
                        box.typed = "Gil Rook at Hollowmere, at dusk"
                        ui.tap(box, "OK")
                        TestRunner:assertEquals(state.words, "Gil Rook at Hollowmere, at dusk")
                        TestRunner:assertEquals(table.concat(state.picked, "|"), "Gil Rook|Hollowmere")
                        TestRunner:assertEquals(rebuilt, 1)
                        store.data[ImageGenerator.LOOKS_KEY] = { ["gil rook"] = { name = "Gil Rook", text = LOOK } }
                        ids, by = rowsOf()
                        TestRunner:assertEquals(ids, "words,picture,kept_look,prompt,style,look,drawn", "a kept look goes as typed too")
                        TestRunner:assertEquals(by.words.items[1].text, "What to draw: Gil Rook at Hollowmere, at dusk")
                        TestRunner:assert(by.picture.items[1].enabled ~= false, "the entries go along without a writer")
                        -- other words: the entries the first ones brought go, a hand pick stays
                        state.picked[#state.picked + 1] = "Mara Venn"
                        by.words.items[1].callback()
                        box = ui.boxes[#ui.boxes]
                        TestRunner:assertEquals(box.input, "Gil Rook at Hollowmere, at dusk", "the words, to change")
                        box.typed = "Hollowmere in the snow"
                        ui.tap(box, "OK")
                        TestRunner:assertEquals(table.concat(state.picked, "|"), "Hollowmere|Mara Venn")
                        -- an emptied box and a Cancel leave the words that were there
                        select(2, rowsOf()).words.items[1].callback()
                        box = ui.boxes[#ui.boxes]
                        box.typed = "  "
                        ui.tap(box, "OK")
                        TestRunner:assertEquals(state.words, "Hollowmere in the snow")
                        -- the Prompt list: as typed first; a pick is this kind's own setting
                        by.prompt.items[1].callback()
                        TestRunner:assertEquals(popup.title, "Prompt")
                        TestRunner:assertEquals(popup.items[1].text, "Your words as you typed them, with the style")
                        TestRunner:assert(popup.items[1].checked_func() and not popup.items[2].checked_func())
                        popup.items[2].callback()
                        TestRunner:assertEquals(features.image_gen_words_writer, true)
                        TestRunner:assertEquals(features.image_gen_writer, nil, "a passage's setting is left alone")
                        ids, by = rowsOf()
                        TestRunner:assertEquals(by.prompt.items[1].text, "Prompt: Written by AI ▾")
                        by.prompt.items[1].callback()
                        popup.items[1].callback()
                        TestRunner:assertEquals(features.image_gen_words_writer, false)
                        -- without a book: no entries, the words and the settings
                        spec.xray, spec.book = nil, nil
                        TestRunner:assertEquals(rowsOf(), "words,prompt,style,look,drawn")
                    end)
                end)
            end)
        end)
        TestRunner:test("the Style button under words that say how the picture is made: from your words, and a way back for this picture", function()
            local features = { image_gen_provider = "openai", image_gen_style = "film" }
            local popup
            local plugin = {
                settings = { data = { features = features },
                    readSetting = function(_self, k) return k == "features" and features or nil end,
                    saveSetting = function(_self, k, v) if k == "features" then features = v end end,
                    flush = function() end },
                updateConfigFromSettings = function() end,
                getCurrentModel = function() return "claude-big" end,
                imageStyleItems = function()
                    return { { text = "Watercolor", checked_func = function() return features.image_gen_style == "watercolor" end,
                        callback = function() features.image_gen_style = "watercolor" end } }
                end,
                showQuickSettingsPopup = function(_self, title, items, _close, on_close)
                    popup = { title = title, items = items, on_close = on_close }
                end,
            }
            local state = { words = "a photo of an owl" }
            local spec = { words = true, state = state }
            local function style()
                for _idx, r in ipairs(ImageOptions.rows(plugin, spec, function() end)) do
                    if r.id == "style" then return r.items[1] end
                end
            end
            withApikeys({ openai = "sk-real-key" }, function()
                TestRunner:assertEquals(style().text, "Style: from your words ▾")
                style().callback()
                TestRunner:assertEquals(popup.title, "Style")
                local texts = {}
                for _idx, it in ipairs(popup.items) do texts[#texts + 1] = it.text end
                TestRunner:assertEquals(table.concat(texts, " | "), "From your words: photo | Film still | Another style…")
                TestRunner:assert(popup.items[1].checked_func() and not popup.items[2].checked_func())
                -- the Style after all: this picture's own, no setting
                popup.items[2].callback()
                TestRunner:assertEquals(state.style_over, true)
                TestRunner:assertEquals(style().text, "Style: Film still ▾")
                TestRunner:assertEquals(features.image_gen_style, "film")
                -- and back to the words
                style().callback()
                TestRunner:assert(popup.items[2].checked_func() and not popup.items[1].checked_func())
                popup.items[1].callback()
                TestRunner:assertEquals(style().text, "Style: from your words ▾")
                -- Another style…: the usual list; closed without a pick, the words still say it
                style().callback()
                popup.items[3].callback()
                TestRunner:assertEquals(popup.items[1].text, "Watercolor")
                popup.on_close()
                TestRunner:assertEquals(state.style_over, nil)
                -- a style picked there is the setting, and goes over these words
                style().callback()
                popup.items[3].callback()
                popup.items[1].callback()
                popup.on_close()
                TestRunner:assertEquals(features.image_gen_style, "watercolor")
                TestRunner:assertEquals(state.style_over, true)
                TestRunner:assertEquals(style().text, "Style: Watercolor ▾")
                -- it was picked over THOSE words: others are asked afresh
                ImageOptions.setWords(state, nil, "an oil painting of a ship")
                TestRunner:assertEquals(style().text, "Style: from your words ▾")
                ImageOptions.setWords(state, nil, "a ship")
                TestRunner:assertEquals(style().text, "Style: Watercolor ▾", "words that leave it open: the setting")
                style().callback()
                TestRunner:assertEquals(popup.items[1].text, "Watercolor", "and its list at once")
                -- a passage's picture has no words of the reader's own
                spec = { state = { words = "a photo of an owl" } }
                TestRunner:assertEquals(style().text, "Style: Watercolor ▾")
            end)
        end)
        TestRunner:test("Settings: Write out your own words with AI is off by default, and Prompt writer is live while either writes", function()
            local schema = require("koassistant.ui.settings_schema")
            TestRunner:assertEquals(schema:getItemById("image_gen_words_writer").default, false)
            TestRunner:assert(not PromptWriter.writerOn({}, true) and PromptWriter.writerOn({}), "their own defaults")
            local writer = schema:getItemById("image_gen_writer_model")
            local function live(features)
                return writer.enabled_func({ settings = { readSetting = function() return features end } })
            end
            TestRunner:assertEquals(live({}), true)
            TestRunner:assertEquals(live({ image_gen_writer = false }), false)
            TestRunner:assertEquals(live({ image_gen_writer = false, image_gen_words_writer = true }), true)
        end)
        TestRunner:test("the template shown for it: the words as typed, or the writer's instructions and the fallback", function()
            local plain = ImageGenerator.wordsTemplateText({})
            TestRunner:assert(plain:find("^An illustration%.\n\n{your words}\n\n"), plain)
            TestRunner:assert(plain:find("{book title}", 1, true) and plain:find("(The first line is the style.", 1, true), plain)
            local none = ImageGenerator.wordsTemplateText({ image_gen_style = "none" })
            TestRunner:assert(none:find("^{your words}\n\n") and not none:find("The first line is the style", 1, true), none)
            local written = ImageGenerator.wordsTemplateText({ image_gen_words_writer = true })
            TestRunner:assert(written:find("<reader_request>{your words}</reader_request>", 1, true), written)
            TestRunner:assert(written:find(plain, 1, true), "the fallback is the plain one")
        end)

        print("  [What was attached in the chat window (B965)]")
        local KEY_OF = require("koassistant.books.book_settings").PRIVACY_KEY_OF_KIND
        -- attachments as the module makes them: a chat (holds no kinds), a saved
        -- result made from a book's text, a notebook
        local function aChat() return { type = "chat", label = "Who is Mara?", title = "Who is Mara?", text = "Reader: Who?\n\nAssistant: She keeps the ledger." } end
        local function aSummary(book) return { type = "artifact", label = "Summary", name = "Summary", path = book,
            text = "Mara's coat is red.", used_book_text = true } end
        local function aNotebook(book) return { type = "notebook", label = "Notebook (this book)", path = book, text = "Mara limps." } end
        local function drawing() return 200, PICTURE end
        local function ask(o)
            ImageGenerator._askAndRun(o.provider or "openai", o.text or "Mara at the rail", { provider = "anthropic", features = o.features or {} },
                mockSettings(o.features or {}), o.book and { file = o.book, title = "Salt" } or nil, o.opts)
        end
        local function title(cap) return cap.shown[#cap.shown].title end
        -- the paragraph the writer wrote, as the picture is asked for with it
        local RED = "A woman in a red coat. The picture contains no text, letters, titles or captions."
        -- books without an X-Ray, their settings in memory
        local function withPlainBook(fn)
            local real_ac = package.loaded["koassistant.artifacts.action_cache"]
            package.loaded["koassistant.artifacts.action_cache"] = { parsedXrayFor = function() return nil end }
            local ok, err = pcall(withBook, fn)
            package.loaded["koassistant.artifacts.action_cache"] = real_ac
            if not ok then error(err, 0) end
        end

        TestRunner:test("the writer reads it, whatever the setting says; the picture is drawn from what it wrote, and the record says so", function()
            withApikeys({ openai = "sk-real-key" }, function()
                withTransport({ respond = drawing, writer = function() return "A woman in a red coat." end }, function(cap)
                    ask{ opts = { words = true, attached = { aChat() } } }
                    TestRunner:assertEquals(#cap.shown, 0, "a chat holds none of the kinds: nothing to ask")
                    TestRunner:assertEquals(#cap.writers, 1, "As you typed it is the setting, and a writer there is")
                    local w = cap.writers[1]
                    local message = w.messages[#w.messages]
                    TestRunner:assert(message.content:find('^<attached what="[^"]*conversation[^"]*Who is Mara%?[^"]*">Reader: Who%?'), message.content)
                    TestRunner:assert(message.content:find("<reader_request>Mara at the rail</reader_request>", 1, true), message.content)
                    TestRunner:assertEquals(message.pictures, nil)
                    TestRunner:assert(w.cfg.system.text:find("\n<attached>: something they attached to the request", 1, true), w.cfg.system.text)
                    TestRunner:assert(w.cfg.system.text:find("\n- The prompt never says where you know a thing from", 1, true), w.cfg.system.text)
                    TestRunner:assertEquals(cap.body(1).prompt, RED)
                    cap.step()
                    TestRunner:assert(cap.saved.provenance:find("from: your words, what you attached (Who is Mara?).", 1, true), cap.saved.provenance)
                    TestRunner:assertEquals(cap.saved.meta.written, true)
                    TestRunner:assertEquals(#cap.saved.meta.kinds, 0)
                end)
                -- a passage's picture the same way, its writer turned off in the settings
                withTransport({ respond = drawing }, function(cap)
                    ask{ features = { image_gen_writer = false }, opts = { attached = { aChat() } } }
                    TestRunner:assertEquals(#cap.writers, 1)
                    TestRunner:assert(cap.writers[1].cfg.system.text:find("\n<attached>: something the reader attached for this picture", 1, true))
                    TestRunner:assert(cap.writers[1].cfg.system.text:find("\n- The prompt never says where you know a thing from", 1, true))
                    TestRunner:assert(cap.writers[1].messages[1].content:find("<passage>Mara at the rail</passage>", 1, true))
                end)
                -- the popup's Prompt: as typed, so nothing attached goes (written = false, no list)
                withTransport({ respond = drawing }, function(cap)
                    ask{ features = { image_gen_words_writer = true }, opts = { words = true, written = false } }
                    TestRunner:assertEquals(#cap.writers, 0, "for this picture alone: the setting is on")
                    TestRunner:assertEquals(cap.body(1).prompt, "An illustration.\n\nMara at the rail")
                end)
            end)
        end)

        TestRunner:test("one question for its kinds, naming both who read it; Cancel leads back to the popup, and nobody can go without it", function()
            withPlainBook(function(book)
                withApikeys({ openai = "sk-real-key" }, function()
                    local back = 0
                    local function o() return { book = book, opts = { words = true, attached = { aSummary(book), aNotebook(book) },
                        back = function() back = back + 1 end } } end
                    withTransport({ respond = drawing }, function(cap)
                        ask(o())
                        TestRunner:assertEquals(#cap.shown, 1)
                        TestRunner:assert(title(cap):find("Generate Image will send to anthropic, to write the prompt, and to OpenAI, to draw it:\n"
                            .. "• Summary (attached, built from the book's text)\n• your notebook for this book", 1, true), title(cap))
                        local texts = table.concat(cap.texts(), " | ")
                        TestRunner:assert(not texts:find("ithout", 1, true), "nothing goes without it: " .. texts)
                        cap.tap("Cancel")
                        TestRunner:assertEquals(back, 1)
                        TestRunner:assertEquals(#cap.writers + #cap.requests, 0)
                    end)
                    withTransport({ respond = drawing }, function(cap)
                        ask(o())
                        cap.tap("Allow once")
                        TestRunner:assertEquals(#cap.writers, 1)
                        TestRunner:assert(cap.writers[1].messages[1].content:find("Mara's coat is red.", 1, true)
                            and cap.writers[1].messages[1].content:find("Mara limps.", 1, true), cap.writers[1].messages[1].content)
                        cap.step()
                        TestRunner:assertEquals(table.concat(cap.saved.meta.kinds, ","), "book_text,notebook",
                            "what Regenerate asks about")
                        TestRunner:assertEquals(back, 1)
                    end)
                end)
            end)
        end)

        TestRunner:test("an Allow once given at the pick holds where nobody else gets it, and only there", function()
            withPlainBook(function(book)
                local function picked(provider)
                    return require("koassistant.request.attachments").allowedOnce(aSummary(book), { once = { "book_text" } }, provider)
                end
                withApikeys({ gemini = "gm-real-key", openai = "sk-real-key" }, function()
                    withTransport({ respond = function() return 200, GEMINI_PICTURE end }, function(cap)
                        ImageGenerator._askAndRun("gemini", "Mara", { provider = "gemini", features = {} }, mockSettings({}),
                            { file = book, title = "Salt" }, { words = true, attached = { picked("gemini") } })
                        TestRunner:assertEquals(#cap.shown, 0, "Gemini writes and draws: asked once, at the pick")
                        TestRunner:assertEquals(#cap.writers, 1)
                    end)
                    withTransport({ respond = drawing }, function(cap)
                        ask{ book = book, opts = { words = true, attached = { picked("anthropic") } } }
                        TestRunner:assert(title(cap):find("and to OpenAI, to draw it:", 1, true), title(cap))
                        TestRunner:assertEquals(#cap.writers, 0, "OpenAI was not named at the pick")
                    end)
                end)
            end)
        end)

        TestRunner:test("another book's is asked for by itself, first, by that book's settings; an allowance stays with its book", function()
            withPlainBook(function(mine)
                withPlainBook(function(other, store)
                    withApikeys({ openai = "sk-real-key" }, function()
                        local function o(more)
                            local opts = { words = true, attached = { aSummary(mine), aSummary(other) } }
                            opts.attached[2].label = "Analysis"
                            for k, v in pairs(more or {}) do opts[k] = v end
                            return { book = mine, opts = opts }
                        end
                        withTransport({ respond = drawing }, function(cap)
                            ask(o())
                            TestRunner:assert(title(cap):find("• Analysis (attached, built from the book's text)", 1, true)
                                and not title(cap):find("Summary", 1, true), title(cap))
                            cap.tap("Allow once")
                            TestRunner:assertEquals(#cap.shown, 2, "this book's own is still to be asked")
                            TestRunner:assert(title(cap):find("• Summary (attached, built from the book's text)", 1, true)
                                and not title(cap):find("Analysis", 1, true), title(cap))
                            TestRunner:assertEquals(#cap.writers, 0)
                            cap.tap("Allow once")
                            TestRunner:assertEquals(#cap.writers, 1)
                            local text = cap.writers[1].messages[1].content
                            TestRunner:assertEquals(select(2, text:gsub("<attached ", "")), 2, text)
                        end)
                        -- a standing Allow for the other book: only this book's own is asked (one store
                        -- stands for both here, so the value is judged for both: nothing is asked)
                        store.data[KEY_OF.book_text] = true
                        withTransport({ respond = drawing }, function(cap)
                            ask(o())
                            TestRunner:assertEquals(#cap.shown, 0)
                            TestRunner:assertEquals(#cap.writers, 1)
                        end)
                    end)
                end)
            end)
        end)

        TestRunner:test("on Never nothing is sent: the refusal stands over the picture's popup; found only at the run, a notice", function()
            withPlainBook(function(book, store)
                store.data[KEY_OF.book_text] = false
                withApikeys({ openai = "sk-real-key" }, function()
                    withTransport({ respond = drawing }, function(cap)
                        local shown_at
                        ask{ book = book, opts = { words = true, attached = { aSummary(book) },
                            back = function() shown_at = #cap.shown end } }
                        TestRunner:assertEquals(shown_at, 0, "the popup first, the refusal on top of it")
                        TestRunner:assert(title(cap):find("which is set to Never for this book", 1, true), title(cap))
                        TestRunner:assertEquals(#cap.writers + #cap.requests, 0)
                    end)
                    withTransport({ respond = drawing }, function(cap)
                        local entry = aSummary(book)
                        ImageGenerator._run({ provider = "openai", description = "Mara", config_table = { provider = "anthropic", features = {} },
                            settings = mockSettings({}), opts = { words = true }, features = {}, writer_on = true, writer_provider = "anthropic",
                            recipients = { "anthropic", "openai" }, entries = {}, path = book, looks = {},
                            attached = { entry }, judged_by = { [entry] = {} } })
                        TestRunner:assert(cap.shown[1].text:find("What is attached can't be sent", 1, true), tostring(cap.shown[1].text))
                        TestRunner:assertEquals(#cap.writers + #cap.requests, 0)
                    end)
                end)
            end)
        end)

        TestRunner:test("a writer that fails draws nothing by itself: again, without it, or not at all", function()
            withApikeys({ openai = "sk-real-key" }, function()
                local function o(more)
                    local opts = { words = true, attached = { aChat() } }
                    for k, v in pairs(more or {}) do opts[k] = v end
                    return { opts = opts }
                end
                withTransport({ respond = drawing, writer = function(n) if n < 3 then return false end return "A woman in a red coat." end }, function(cap)
                    ask(o())
                    TestRunner:assert(title(cap):find("The prompt writer failed (HTTP 500: upstream down), so nothing was drawn", 1, true), title(cap))
                    TestRunner:assertEquals(table.concat(cap.texts(), " | "), "Try again | Draw without it | Close")
                    TestRunner:assertEquals(#cap.requests, 0)
                    cap.tap("Try again")
                    TestRunner:assertEquals(#cap.writers, 2)
                    TestRunner:assertEquals(cap.writers[2].messages[1].content, cap.writers[1].messages[1].content, "the same material")
                    TestRunner:assertEquals(#cap.requests, 0, "failed once more: asked once more")
                    cap.tap("Try again")
                    TestRunner:assertEquals(cap.body(1).prompt, RED)
                    TestRunner:assertEquals(cap.windows, 3, "each try has its window")
                end)
                withTransport({ respond = drawing, writer = function() return false end }, function(cap)
                    ask(o())
                    cap.tap("Draw without it")
                    TestRunner:assertEquals(cap.body(1).prompt, "An illustration.\n\nMara at the rail")
                    cap.step()
                    TestRunner:assertEquals(cap.saved.provenance,
                        "The prompt writer failed (HTTP 500: upstream down), so the picture was made without what you attached.")
                    TestRunner:assertEquals(cap.saved.meta.written, false)
                end)
                local later = { respond = drawing, writer = function() return false end }
                withTransport(later, function(cap)
                    ask(o())
                    local before = cap.network_checks
                    later.offline = true
                    cap.tap("Try again")
                    TestRunner:assertEquals(cap.network_checks, before + 1, "the network first")
                    TestRunner:assertEquals(#cap.writers, 1)
                    TestRunner:assertEquals(cap.windows, 1, "no window is left waiting")
                end)
                -- nothing attached: the picture is drawn all the same, as ever
                withTransport({ respond = drawing, writer = function() return false end }, function(cap)
                    ask{ features = { image_gen_words_writer = true }, opts = { words = true } }
                    TestRunner:assertEquals(#cap.shown, 0)
                    TestRunner:assertEquals(#cap.requests, 1)
                end)
            end)
        end)

        TestRunner:test("a picture of a page goes beside the message; a writer that reads none is named before anything is asked", function()
            local record = { id = "p1", mime = "image/png", kind = "page", page = 12 }
            local function aPage() return { type = "picture", label = "Image: page 12", record = record } end
            withApikeys({ openai = "sk-real-key" }, function()
                withTransport({ respond = drawing }, function(cap)
                    ask{ opts = { words = true, attached = { aPage(), aChat() } } }
                    if #cap.shown > 0 then cap.tap("Generate") end
                    local message = cap.writers[1].messages[1]
                    TestRunner:assertEquals(#(message.pictures or {}), 1)
                    TestRunner:assertEquals(message.pictures[1], record)
                    TestRunner:assert(message.content:find('^<attached what="[^"]*of the book, as the picture that comes with this message"/>'), message.content)
                    cap.step()
                    TestRunner:assertEquals(table.concat(cap.saved.meta.kinds, ","), "nearby_text")
                end)
                withTransport({ respond = drawing }, function(cap)
                    local back = 0
                    local plugin = { settings = { readSetting = function() return {} end, saveSetting = function() end, flush = function() end } }
                    local o = { features = { image_gen_writer_model = "pick", image_gen_writer_pick = { provider = "zai", model = "glm-5.2" } },
                        opts = { words = true, plugin = plugin, attached = { aPage() }, back = function() back = back + 1 end } }
                    ask(o)
                    TestRunner:assert(title(cap):find("glm-5.2 does not read images", 1, true), title(cap))
                    TestRunner:assertEquals(#cap.writers, 0)
                    cap.tap("Cancel")
                    TestRunner:assertEquals(back, 1)
                    -- another model for this picture: it writes the prompt, and no setting changes
                    ask(o)
                    local ModelSwitch = require("koassistant.ui.model_switch")
                    local real, list = ModelSwitch.show, nil
                    ModelSwitch.show = function(_plugin, _done, spec) list = spec end
                    cap.tap("Choose another model…")
                    ModelSwitch.show = real
                    list.pick("anthropic", "claude-opus-5-6")
                    if title(cap):find("will send", 1, true) or title(cap):find("shows everything", 1, true) then cap.tap("Generate") end
                    TestRunner:assertEquals(#cap.writers, 1)
                    TestRunner:assertEquals(cap.writers[1].cfg.provider, "anthropic")
                    TestRunner:assertEquals(cap.writers[1].cfg.model, "claude-opus-5-6")
                    TestRunner:assertEquals(o.features.image_gen_writer_pick.model, "glm-5.2")
                end)
            end)
        end)

        -- a book whose X-Ray holds a line an earlier book of its group gave,
        -- each book with settings of its own
        local EARLIER, LINE = "/books/volume one.epub", "Mara wore blue in those days."
        local function withEarlier(fn)
            withPlainBook(function(book, store)
                local values = { [book] = store.data, [EARLIER] = {} }
                package.loaded["koassistant.storage.doc_settings"].resolve = function(path)
                    return { readSetting = function(_s, key) return (values[path] or {})[key] end }
                end
                local data = xrayData()
                local mara = data.characters[2]
                mara.background = { { source = "Volume One", text = LINE, file = EARLIER } }
                withApikeys({ openai = "sk-real-key" }, function() fn(book, values, data, mara) end)
            end)
        end
        -- what the writer was handed, with every question answered
        local function materialOf(o)
            local text
            withTransport({ respond = drawing }, function(cap)
                ask(o)
                TestRunner:assertEquals(#cap.shown, 0, "allowed as it stands: nothing to ask")
                text = cap.writers[1].messages[1].content
            end)
            return text
        end

        TestRunner:test("an attached X-Ray goes without what a book of the group on Never gave to it (B1027)", function()
            withEarlier(function(book, values, data)
                local function o(features)
                    local entry = require("koassistant.request.attachments").makeArtifact("X-Ray", "_xray_cache",
                        { result = require("koassistant.xray.xray_parser").serialize(data), used_book_text = true }, "Salt", nil, book)
                    return { book = book, features = features, opts = { words = true, attached = { entry } } }
                end
                local text = materialOf(o({ enable_book_text_extraction = true }))
                TestRunner:assert(text:find(LINE, 1, true), text)
                values[EARLIER][KEY_OF.book_text] = false
                text = materialOf(o({ enable_book_text_extraction = true }))
                TestRunner:assert(not text:find(LINE, 1, true) and text:find("Mara", 1, true), text)
                -- everybody it reaches counts: the writer is trusted with every book, OpenAI is not
                values[EARLIER][KEY_OF.book_text], values[book][KEY_OF.book_text] = nil, true
                text = materialOf(o({ enable_book_text_extraction = "never", trusted_providers = { "anthropic" } }))
                TestRunner:assert(not text:find(LINE, 1, true) and text:find("Mara", 1, true), text)
                text = materialOf(o({ enable_book_text_extraction = "never", trusted_providers = { "anthropic", "openai" } }))
                TestRunner:assert(text:find(LINE, 1, true), text)
            end)
        end)

        TestRunner:test("from the window of an X-Ray entry's chat its text is no passage: asked for, refused and cut as the window's Send does it (B1060)", function()
            withEarlier(function(book, values, _data, mara)
                -- (the entry's text as its chat has it: the reader's highlights at its end)
                local BLOCK = "\n\nYour highlights:\n> the tide came in"
                local made = require("koassistant.xray.xray_parser").entryText(mara, "characters",
                    function(text) return text .. BLOCK end)
                local function o(features, more)
                    -- (the chat's configuration, as chatAboutItem leaves it)
                    local f = { _xray_chat_kinds = { "book_text" }, _xray_chat_highlights = { block = BLOCK }, _xray_chat_made = made,
                        _xray_entry_book = book, book_metadata = { file = book } }
                    for k, v in pairs(features or {}) do f[k] = v end
                    return { book = book, text = made.text, features = f, opts = more or { xray_context = "(Note: ...)" } }
                end
                -- the question names both kinds and both who read it; before it nothing goes
                withTransport({ respond = drawing }, function(cap)
                    ask(o())
                    TestRunner:assertEquals(#cap.shown, 1)
                    TestRunner:assert(title(cap):find("Generate Image will send to anthropic, to write the prompt, and to OpenAI, to draw it:\n"
                        .. "• this X-Ray entry, built from the book's text\n• your highlights that mention this entry", 1, true), title(cap))
                    cap.tap("Cancel")
                    TestRunner:assertEquals(#cap.writers + #cap.requests, 0)
                end)
                withTransport({ respond = drawing }, function(cap)
                    ask(o())
                    cap.tap("Allow once")
                    local text = cap.writers[1].messages[1].content
                    TestRunner:assert(text:find(LINE, 1, true) and text:find("the tide came in", 1, true), text)
                    cap.step()
                    TestRunner:assertEquals(table.concat(cap.saved.meta.kinds, ","), "book_text,highlights", "what Regenerate asks about")
                end)
                -- highlights on Never: it goes without them, and the record says so
                withTransport({ respond = drawing }, function(cap)
                    ask(o({ enable_book_text_extraction = true, enable_highlights_sharing = "never" }))
                    TestRunner:assertEquals(#cap.shown, 0)
                    local text = cap.writers[1].messages[1].content
                    TestRunner:assert(text:find(LINE, 1, true) and not text:find("the tide came in", 1, true), text)
                    cap.step()
                    TestRunner:assertEquals(table.concat(cap.saved.meta.kinds, ","), "book_text")
                end)
                -- the prompt that goes as it is, with no writer, is cut the same way
                values[EARLIER][KEY_OF.book_text] = false
                withTransport({ respond = drawing }, function(cap)
                    ask(o({ image_gen_writer = false, enable_book_text_extraction = true, enable_highlights_sharing = "never" }))
                    TestRunner:assertEquals(#cap.writers, 0)
                    local text = cap.body(1).prompt
                    TestRunner:assert(text:find("Mara", 1, true) and not text:find(LINE, 1, true) and not text:find("the tide came in", 1, true), text)
                end)
                -- the book itself on Never: nothing goes
                values[book][KEY_OF.book_text] = false
                withTransport({ respond = drawing }, function(cap)
                    ask(o())
                    TestRunner:assert(title(cap):find("Never for this book", 1, true), title(cap))
                    TestRunner:assertEquals(#cap.writers + #cap.requests, 0)
                end)
                -- a passage of the book, and words selected in a window, are the reader's own pick
                withTransport({ respond = drawing }, function(cap)
                    ask(o(nil, {}))
                    TestRunner:assertEquals(#cap.shown, 0)
                    TestRunner:assertEquals(#cap.writers, 1)
                end)
            end)
        end)

        TestRunner:test("all the text of a page is asked for as Translate Page asks for it, from everybody who gets it; a passage is the reader's own pick (B1102)", function()
            withPlainBook(function(book, store)
                withApikeys({ openai = "sk-real-key" }, function()
                    local TEXT = "All that stands on the page: the horn and its use."
                    local function o(features, opts)
                        return { book = book, text = TEXT, features = features, opts = opts or { whole_page = true } }
                    end
                    -- as shipped it goes; the record says what the picture's prompt carries
                    withTransport({ respond = drawing }, function(cap)
                        ask(o())
                        TestRunner:assertEquals(#cap.shown, 0)
                        TestRunner:assert(cap.writers[1].messages[1].content:find(TEXT, 1, true), cap.writers[1].messages[1].content)
                        cap.step()
                        TestRunner:assertEquals(table.concat(cap.saved.meta.kinds, ","), "nearby_text")
                    end)
                    -- on Ask the question names it and both who read it; before it nothing goes
                    withTransport({ respond = drawing }, function(cap)
                        ask(o({ nearby_text_sharing = "ask" }))
                        TestRunner:assert(title(cap):find("Generate Image will send to anthropic, to write the prompt, and to OpenAI, to draw it:\n"
                            .. "• the text of your current page", 1, true), title(cap))
                        cap.tap("Cancel")
                        TestRunner:assertEquals(#cap.writers + #cap.requests, 0)
                    end)
                    withTransport({ respond = drawing }, function(cap)
                        ask(o({ nearby_text_sharing = "ask" }))
                        cap.tap("Allow once")
                        TestRunner:assertEquals(#cap.writers, 1)
                    end)
                    -- a passage, however its words came: nothing to ask
                    withTransport({ respond = drawing }, function(cap)
                        ask(o({ nearby_text_sharing = "ask" }, {}))
                        TestRunner:assertEquals(#cap.shown .. " " .. #cap.writers, "0 1")
                    end)
                    -- on Never nothing goes, found before the run or at it
                    store.data[KEY_OF.nearby_text] = false
                    withTransport({ respond = drawing }, function(cap)
                        ask(o())
                        TestRunner:assert(title(cap):find("Never for this book", 1, true), title(cap))
                        TestRunner:assertEquals(#cap.writers + #cap.requests, 0)
                    end)
                    withTransport({ respond = drawing }, function(cap)
                        ImageGenerator._run({ provider = "openai", description = TEXT, config_table = { provider = "anthropic", features = {} },
                            settings = mockSettings({}), opts = { whole_page = true }, features = {}, writer_on = true, writer_provider = "anthropic",
                            recipients = { "anthropic", "openai" }, entries = {}, path = book, looks = {},
                            passage_kinds = { { kind = "nearby_text", required = true } } })
                        TestRunner:assert(cap.shown[1].text:find("The text of this page can't be sent", 1, true), tostring(cap.shown[1].text))
                        TestRunner:assertEquals(#cap.writers + #cap.requests, 0)
                    end)
                end)
            end)
        end)

        TestRunner:test("kindsSent: what was attached counts for a written prompt alone, each kind once", function()
            local list = { aSummary("/b"), aNotebook("/b"), aSummary("/c"), aChat() }
            TestRunner:assertEquals(table.concat(ImageGenerator.kindsSent({ attached = list }), ","), "book_text,notebook")
            TestRunner:assertEquals(table.concat(ImageGenerator.kindsSent({ around = true, attached = list, written = true, entries = 1,
                stored = { used_book_text = true, used_highlights = true } }), ","), "nearby_text,book_text,highlights,notebook")
            TestRunner:assertEquals(ImageGenerator.promptAmounts().notebook, "what your notebook gave this picture's prompt")
            -- an X-Ray entry's text in the passage's place goes whichever way the prompt is made
            TestRunner:assertEquals(table.concat(ImageGenerator.kindsSent({ passage = { "book_text", "highlights" } }), ","), "book_text,highlights")
        end)

        TestRunner:test("the popup: a button for it only when the window had some; the prompt is then written, and as typed is this picture's choice", function()
            withBook(function(book)
                local features = { image_gen_provider = "openai", image_gen_words_writer = false }
                local popup
                local plugin = {
                    settings = { data = { features = features },
                        readSetting = function(_self, k) return k == "features" and features or nil end,
                        saveSetting = function(_self, k, v) if k == "features" then features = v end end,
                        flush = function() end },
                    updateConfigFromSettings = function() end,
                    getCurrentModel = function() return "claude-big" end,
                    imageStyleItems = function() return {} end,
                    showQuickSettingsPopup = function(_self, title_, items, _close, on_close)
                        popup = { title = title_, items = items, on_close = on_close }
                    end,
                }
                local state = { words = "Mara at the rail" }
                local menu
                local spec = { words = true, writer = true, book = book, xray = xrayData(), state = state,
                    attach = function(providers, on_change) menu = { providers = providers, on_change = on_change } end }
                local rebuilt = 0
                local function rowsOf()
                    local ids, by = {}, {}
                    for _idx, r in ipairs(ImageOptions.rows(plugin, spec, function() rebuilt = rebuilt + 1 end)) do
                        ids[#ids + 1] = r.id
                        by[r.id] = r.items and r.items[1] or r
                    end
                    return table.concat(ids, ","), by
                end
                withApikeys({ openai = "sk-real-key" }, function()
                    TestRunner:assertEquals(rowsOf(), "words,picture,prompt,style,look,drawn", "nothing attached: the popup as it was")
                    state.attached = { aNotebook(book), aSummary(book) }
                    local ids, by = rowsOf()
                    TestRunner:assertEquals(ids, "words,picture,attached,prompt,style,look,drawn")
                    TestRunner:assertEquals(by.attached.text, "Attached: Notebook (this book), Summary ▾")
                    TestRunner:assertEquals(by.prompt.text, "Prompt: Written by AI ▾", "whatever the setting says")
                    -- its menu, for those who get it: the writer, and who draws
                    by.attached.callback()
                    TestRunner:assertEquals(table.concat(menu.providers, ","), "anthropic,openai")
                    -- as typed: this picture alone, and nothing attached goes
                    by.prompt.callback()
                    TestRunner:assert(popup.items[2].checked_func() and not popup.items[1].checked_func(), "the chat model is marked")
                    popup.items[1].callback()
                    ids, by = rowsOf()
                    TestRunner:assertEquals(by.prompt.text, "Prompt: As you typed it ▾")
                    TestRunner:assertEquals(by.attached.text, "Attached, not used: Notebook (this book), Summary ▾")
                    TestRunner:assertEquals(ImageOptions.attachedOf(state), nil)
                    TestRunner:assertEquals(ImageOptions.writes(state, { image_gen_words_writer = true }, true), false, "over the setting too")
                    TestRunner:assertEquals(features.image_gen_words_writer, false, "no setting is touched")
                    -- something taken off keeps the choice; something new is there to be used
                    menu.on_change()
                    TestRunner:assertEquals(state.as_is, true)
                    state.attached[3] = aChat()
                    menu.on_change()
                    TestRunner:assertEquals(state.as_is, nil)
                    TestRunner:assertEquals(rebuilt, 2)
                    -- written by AI again, from the Prompt list: the setting stays off
                    state.as_is = true
                    select(2, rowsOf()).prompt.callback()
                    popup.items[2].callback()
                    TestRunner:assertEquals(state.as_is, nil)
                    TestRunner:assertEquals(features.image_gen_words_writer, false)
                    TestRunner:assertEquals(#ImageOptions.attachedOf(state), 3)
                    -- all of it taken off: the setting decides again, and the way to add one stays
                    state.attached = {}
                    ids, by = rowsOf()
                    TestRunner:assertEquals(ids, "words,picture,attached,prompt,style,look,drawn")
                    TestRunner:assertEquals(by.attached.text, "Attach…")
                    TestRunner:assertEquals(by.prompt.text, "Prompt: As you typed it ▾")
                    -- a passage's picture whose writer is off: its entries are live while something is attached
                    features.image_gen_writer = false
                    spec.words, spec.note = nil, true
                    local function picks()
                        for _idx, r in ipairs(ImageOptions.rows(plugin, spec, function() end)) do
                            for _j, it in ipairs(r.items or {}) do
                                if it.id == "picks" then return it.enabled end
                            end
                        end
                    end
                    TestRunner:assertEquals(picks(), false)
                    state.attached = { aChat() }
                    TestRunner:assertEquals(picks(), true)
                end)
            end)
        end)

        print("  [Search the text for the reader's own words (B965)]")
        -- An invented book of three pages, open at one of them, as a PDF hands its text over
        local function openBook(book, here, pages)
            pages = pages or {
                "Gil Rook set the lamp down in the yard and went to bed.",
                "Mara Venn burned the ledger in the stove at Hollowmere, and the grafter watched her from the stair.",
                "At midsummer Mara Venn married the miller on the quay.",
            }
            local ui = { document = { file = book, info = { has_pages = true, number_of_pages = #pages },
                getPageText = function(_self, p) return pages[p] or "" end, configurable = {},
                getPageTextBoxes = function(_self, p) return require("tests.lib.mock_pdf").boxes(pages[p]) end },
                view = { state = { page = here or #pages } } }
            ui.getCurrentPage = function() return here or #pages end
            return ui
        end
        -- One round of the search: a lookup, or its end
        local function round(name, args)
            return { _tool_calls = true, calls = { { id = "c1", name = name, args = args or {} } },
                raw_assistant_turn = { role = "assistant", content = {} } }
        end
        -- The model of a whole run: it looks up, says it is done, then writes
        local function rounds(query, prompt)
            return function(n)
                if n == 1 then return round("search_text", { query = query }) end
                if n == 2 then return round("done") end
                if type(prompt) == "function" then return prompt(n) end
                return prompt
            end
        end
        -- (rounds: within the reader's size a book this short goes whole)
        local ALLOWED = { enable_book_text_extraction = true, tool_whole_text = "off" }
        local function searchOpts(book, more, here)
            local opts = { words = true, search = true, written = true, ui = openBook(book, here),
                book_metadata = { title = "Salt", author = "A. Writer" } }
            for k, v in pairs(more or {}) do opts[k] = v end
            return opts
        end
        local function lastOf(w) return w.messages[#w.messages].content end

        TestRunner:test("canSearch: the open book alone, by the model that writes the prompt; text on Ask can be asked for", function()
            local can = ImageGenerator.canSearch
            local ui = openBook("/a.pdf")
            TestRunner:assertEquals(can({}, nil, ui), nil, "no book, no row")
            TestRunner:assertEquals(can({}, "/a.pdf", nil), nil)
            TestRunner:assertEquals(can({}, "/b.pdf", ui), nil, "a book that is not the open one")
            TestRunner:assertEquals(can({ provider = "anthropic" }, "/a.pdf", ui), true)
            local ok, why = can({ provider = "anthropic", enable_book_text_extraction = "never" }, "/a.pdf", ui)
            TestRunner:assert(ok == false and why == "consent", tostring(why))
            ok, why = can({ provider = "perplexity" }, "/a.pdf", ui)
            TestRunner:assert(ok == false and why == "provider", tostring(why))
            TestRunner:assertEquals(can({ provider = "perplexity" }, "/a.pdf", ui, "anthropic", "claude-opus-5-5"), true, "asked about another writer")
            -- what the shared table still says of another request decides nothing
            local stray = { provider = "anthropic", book_metadata = { file = "/b.pdf" }, is_book_context = true, _xray_entry_book = "/b.pdf" }
            TestRunner:assertEquals(can(stray, "/a.pdf", ui), true)
            TestRunner:assert(stray.book_metadata and stray._xray_entry_book, "and is left on it")
        end)

        TestRunner:test("startSearch: as the window's Text button stood, else as the book or the setting has it; no row where nothing can be searched", function()
            local start = ImageOptions.startSearch
            local ui = openBook("/a.pdf")
            local function started(features, wanted, book, with_ui)
                local state = {}
                start(state, book or "/a.pdf", with_ui or ui, features, wanted)
                return state.search, state.search_na
            end
            local Constants = require("koassistant.core.constants")
            local shipped = Constants.TEXT_SEARCH_DEFAULT
            for _idx, on in ipairs({ false, true }) do
                Constants.TEXT_SEARCH_DEFAULT = on
                local got = started({ provider = "anthropic" })
                Constants.TEXT_SEARCH_DEFAULT = shipped
                TestRunner:assertEquals(got, false, "nobody picked it: a picture's search is always a request more")
            end
            TestRunner:assertEquals(started({ provider = "anthropic", enable_book_tools = true }), true)
            TestRunner:assertEquals(started({ provider = "anthropic", enable_book_tools = true }, false), false, "Text off in the window")
            TestRunner:assertEquals(started({ provider = "anthropic" }, true), true, "Text on in the window")
            TestRunner:assertEquals(started({ provider = "anthropic", enable_book_tools = true }, nil, "/b.pdf"), nil)
            local search, na = started({ provider = "perplexity" }, true)
            TestRunner:assert(search == true and na == "provider", "kept, and said by the row")
            TestRunner:assertEquals(ImageOptions.searches({ search = search, search_na = na }), false)
            -- a search needs a written prompt; words sent as typed take none of it
            TestRunner:assertEquals(ImageOptions.writes({ search = true }, {}, true), true, "whatever the setting says")
            TestRunner:assertEquals(ImageOptions.writes({ search = true, search_na = "provider" }, {}, true), false)
            TestRunner:assertEquals(ImageOptions.writes({ search = true, as_is = true }, { image_gen_words_writer = true }, true), false)
            TestRunner:assertEquals(ImageOptions.searches({ search = true, as_is = true }), false)
            TestRunner:assertEquals(ImageOptions.searches(nil), false)
        end)

        TestRunner:test("the popup: Search the text beside the entries; On says how far, writes the prompt, and lets the text fill the list", function()
            withBook(function(book)
                local features = { image_gen_provider = "openai" }
                local popup, rebuilt = nil, 0
                local plugin = {
                    settings = { data = { features = features },
                        readSetting = function(_self, k) return k == "features" and features or nil end,
                        saveSetting = function(_self, k, v) if k == "features" then features = v end end,
                        flush = function() end },
                    updateConfigFromSettings = function() end,
                    getCurrentModel = function() return "claude-big" end,
                    imageStyleItems = function() return {} end,
                    showQuickSettingsPopup = function(_self, title_, items, _close, on_close)
                        popup = { title = title_, items = items, on_close = on_close }
                    end,
                }
                local state = { words = "the burnt ledger" }
                local spec = { words = true, writer = true, book = book, ui = openBook(book, 2), xray = xrayData(), state = state,
                    spoiler = true }
                local function by()
                    local out = { order = {} }
                    for _idx, r in ipairs(ImageOptions.rows(plugin, spec, function() rebuilt = rebuilt + 1 end)) do
                        for _j, it in ipairs(r.items or {}) do
                            out[it.id or r.id] = it
                            if r.id == "picture" then out.order[#out.order + 1] = it.id end
                        end
                    end
                    return out
                end
                withApikeys({ openai = "sk-real-key" }, function()
                    TestRunner:assertEquals(by().search, nil, "not a row until startSearch gave it a value")
                    state.search = false
                    local rows = by()
                    TestRunner:assertEquals(table.concat(rows.order, ","), "search,picks", "one line with the entries")
                    TestRunner:assertEquals(rows.search.text, "Search the text: Off ▾")
                    TestRunner:assertEquals(rows.picks.text, "X-Ray entries: none ▾")
                    TestRunner:assertEquals(rows.prompt.text, "Prompt: As you typed it ▾")
                    rows.search.callback()
                    TestRunner:assertEquals(popup.title, "Search the text")
                    TestRunner:assertEquals(popup.items[1].text, "Off: drawn from your words")
                    TestRunner:assertEquals(popup.items[2].text, "On: the AI looks it up in the book first, up to your page")
                    TestRunner:assert(popup.items[1].checked_func() and not popup.items[2].checked_func())
                    popup.items[2].callback()
                    rows = by()
                    TestRunner:assertEquals(rows.search.text, "Search the text: On ▾")
                    TestRunner:assertEquals(rows.prompt.text, "Prompt: Written by AI ▾")
                    TestRunner:assertEquals(features.image_gen_words_writer, nil, "this picture's, no setting")
                    TestRunner:assertEquals(rows.picks.text, "X-Ray entries: from the text ▾")
                    -- names on the list are named; a list the reader emptied by hand stays empty
                    state.picked = { "Mara Venn" }
                    TestRunner:assertEquals(by().picks.text, "X-Ray entries: Mara Venn ▾")
                    state.picked, state.by_hand = {}, true
                    TestRunner:assertEquals(by().picks.text, "X-Ray entries: none ▾")
                    -- as you typed it: nothing is looked up for it, and On brings the writer back
                    rows.prompt.callback()
                    popup.items[1].callback()
                    rows = by()
                    TestRunner:assertEquals(rows.prompt.text, "Prompt: As you typed it ▾")
                    TestRunner:assertEquals(rows.search.text, "Search the text: Off ▾")
                    rows.search.callback()
                    popup.items[2].callback()
                    TestRunner:assertEquals(state.as_is, nil)
                    TestRunner:assertEquals(by().prompt.text, "Prompt: Written by AI ▾")
                    -- without spoiler protection the whole book is read
                    spec.spoiler = nil
                    by().search.callback()
                    TestRunner:assertEquals(popup.items[2].text, "On: the AI looks it up in the book first")
                    -- a writer that cannot search: said on the button, explained by a tap, and nothing is searched
                    features.image_gen_writer_model = "pick"
                    features.image_gen_writer_pick = { provider = "perplexity", model = "openai/gpt-5.6-luna" }
                    rows = by()
                    TestRunner:assertEquals(rows.search.text, "Search the text: N/A")
                    TestRunner:assertEquals(rows.prompt.text, "Prompt: As you typed it ▾", "the setting decides again")
                    local UIManager = require("ui/uimanager")
                    local real_show, said = UIManager.show, nil
                    UIManager.show = function(_self, w) said = w.text end
                    rows.search.callback()
                    UIManager.show = real_show
                    TestRunner:assert(said and said:lower():find("isn't available for perplexity", 1, true)
                        and said:find("another one can be picked under Prompt", 1, true), tostring(said))
                end)
            end)
        end)

        TestRunner:test("the question: what it looks up, for both who read it; nothing is looked up before the answer, and Never refuses", function()
            withPlainBook(function(book)
                withApikeys({ openai = "sk-real-key" }, function()
                    withTransport({ respond = drawing }, function(cap)
                        ask{ book = book, text = "the ledger burned", opts = searchOpts(book) }
                        TestRunner:assertEquals(#cap.shown, 1)
                        TestRunner:assert(title(cap):find("anthropic, to write the prompt, and to OpenAI, to draw it:\n"
                            .. "• the passages it looks up in this book", 1, true), title(cap))
                        TestRunner:assert(not title(cap):find("X-Ray", 1, true), title(cap))
                        TestRunner:assert(not table.concat(cap.texts(), " | "):find("ithout", 1, true), "a picture of it needs it")
                        TestRunner:assertEquals(#cap.writers + #cap.requests, 0)
                    end)
                    withTransport({ respond = drawing }, function(cap)
                        ask{ book = book, features = { enable_book_text_extraction = "never" }, opts = searchOpts(book) }
                        TestRunner:assertEquals(#cap.writers + #cap.requests, 0)
                        TestRunner:assert(title(cap):find("Never", 1, true), title(cap))
                    end)
                end)
            end)
            withBook(function(book)
                withXray(book, function()
                    withTransport({ respond = drawing }, function(cap)
                        ask{ book = book, text = "Gil Rook in the yard", opts = searchOpts(book, { picked = { "Gil Rook" } }) }
                        TestRunner:assert(title(cap):find("• the passages it looks up in this book, and the X-Ray descriptions of who and what is in them (built from its text)\n"
                            .. "• the X-Ray descriptions of Gil Rook (built from the book's text)", 1, true), title(cap))
                    end)
                    -- a list made by hand: the text adds nobody to it, and the question says no more than that
                    withTransport({ respond = drawing }, function(cap)
                        ask{ book = book, text = "Gil Rook in the yard", opts = searchOpts(book, { picked = {}, picked_by_hand = true }) }
                        TestRunner:assert(title(cap):find("• the passages it looks up in this book", 1, true)
                            and not title(cap):find("X-Ray", 1, true), title(cap))
                    end)
                end)
            end)
        end)

        TestRunner:test("the run: the model looks it up, then writes from the words and what was found, with who is there; the record says so", function()
            withBook(function(book, store)
                withXray(book, function()
                    store.data[ImageGenerator.LOOKS_KEY] = { ["gil rook"] = { name = "Gil Rook", text = LOOK } }
                    withTransport({ respond = drawing, writer = rounds("ledger", "TOLD\nA woman burns a ledger.") }, function(cap)
                        ask{ book = book, text = "the scene with the fire", features = ALLOWED, opts = searchOpts(book) }
                        TestRunner:assertEquals(#cap.shown, 0, "allowed: nothing to ask")
                        TestRunner:assertEquals(#cap.writers, 3, "two rounds of the search, then the prompt")
                        local search = cap.writers[1]
                        TestRunner:assertEquals(search.cfg.system.text:sub(1, #PromptWriter.SEARCH_SYSTEM), PromptWriter.SEARCH_SYSTEM)
                        TestRunner:assertEquals(search.cfg.provider, "anthropic")
                        TestRunner:assert(search.messages[1].content:find(PromptWriter.sceneTask("the scene with the fire", {},
                            { title = "Salt", author = "A. Writer" }), 1, true), search.messages[1].content)
                        TestRunner:assert(type(search.cfg.tools) == "table", "with the search's tools")
                        local writer = cap.writers[3]
                        TestRunner:assertEquals(writer.cfg.tools, nil)
                        local material, system = lastOf(writer), writer.cfg.system.text
                        TestRunner:assert(material:find("<book_text>", 1, true) and material:find("burned the ledger in the stove at Hollowmere", 1, true), material)
                        -- cut from what the real search writes: the sentence with its page, none of the search's own lines
                        local passages = material:match("<book_text>\n(.-)\n</book_text>")
                        TestRunner:assert(passages:find("^p%. %d+: "), passages)
                        for _idx, own in ipairs({ "search_text", "hit(s)", "pages:", "note:", "[q1" }) do
                            TestRunner:assert(not passages:find(own, 1, true), own .. " in " .. passages)
                        end
                        TestRunner:assert(material:find("<reader_request>the scene with the fire</reader_request>", 1, true), material)
                        -- who and what the passage names, by the name a text uses too
                        for _idx, name in ipairs({ "Mara Venn", "Gil Rook", "Hollowmere" }) do
                            TestRunner:assert(material:find('<xray_entry name="' .. name .. '"', 1, true), name .. " in " .. material)
                        end
                        TestRunner:assert(material:find('<look of="Gil Rook"', 1, true), material)
                        TestRunner:assertEquals(system, PromptWriter.wordsSystemText({ entries = true, book = true, looks = true, found = "passages" }))
                        TestRunner:assertEquals(cap.body(1).prompt, "A woman burns a ledger. " .. PromptWriter.NO_TEXT)
                        cap.step()
                        TestRunner:assert(cap.saved.provenance:find("what was looked up in the book", 1, true), cap.saved.provenance)
                        TestRunner:assertEquals(table.concat(cap.saved.meta.kinds, ","), "book_text", "what Regenerate asks about")
                        TestRunner:assertEquals(#cap.saved.meta.entries, 3)
                        TestRunner:assertEquals(cap.saved.meta.written, true)
                    end)
                    -- the reader's own list: nobody joins it
                    withTransport({ respond = drawing, writer = rounds("ledger", "A woman burns a ledger.") }, function(cap)
                        ask{ book = book, text = "the scene with the fire", features = ALLOWED,
                            opts = searchOpts(book, { picked = { "Hollowmere" }, picked_by_hand = true }) }
                        local material = lastOf(cap.writers[3])
                        TestRunner:assert(material:find('<xray_entry name="Hollowmere"', 1, true)
                            and not material:find('<xray_entry name="Mara Venn"', 1, true), material)
                        cap.step()
                        TestRunner:assertEquals(table.concat(cap.saved.meta.entries, ","), "Hollowmere")
                    end)
                end)
            end)
        end)

        TestRunner:test("it reads up to the reader's page under spoiler protection, and the whole book without", function()
            withPlainBook(function(book)
                withApikeys({ openai = "sk-real-key" }, function()
                    local function found(spoiler)
                        local got
                        withTransport({ respond = drawing, writer = rounds("married", "A wedding.") }, function(cap)
                            ask{ book = book, text = "the wedding", features = ALLOWED, opts = searchOpts(book, { spoiler = spoiler }, 2) }
                            got = lastOf(cap.writers[3])
                            TestRunner:assertEquals(cap.writers[3].cfg.system.text, PromptWriter.wordsSystemText({ book = true,
                                spoiler = spoiler, found = spoiler and "nothing" or "passages" }))
                            -- the record says what is in the picture: nothing of the book where nothing was found
                            cap.step()
                            TestRunner:assertEquals(table.concat(cap.saved.meta.kinds, ","), spoiler and "" or "book_text")
                            TestRunner:assertEquals(cap.saved.provenance:find("looked up in the book", 1, true) == nil, spoiler == true)
                        end)
                        return got
                    end
                    local up_to_here = found(true)
                    TestRunner:assert(not up_to_here:find("married the miller", 1, true), "page 3 lies ahead")
                    -- the search's words to a model that answers questions ("so say so") stay out: a
                    -- small one took them for an order, and drew nothing that is not in the book
                    TestRunner:assert(up_to_here:find("<book_text>\n" .. PromptWriter.FOUND_NOTHING .. "\n</book_text>", 1, true), up_to_here)
                    TestRunner:assert(found(nil):find("married the miller", 1, true))
                end)
            end)
        end)

        TestRunner:test("a short book, or one within the reader's size, goes whole: no rounds, and the material says which it is", function()
            withPlainBook(function(book)
                withApikeys({ openai = "sk-real-key" }, function()
                    withTransport({ respond = drawing, writer = function() return "A wedding." end }, function(cap)
                        ask{ book = book, text = "the wedding", features = { enable_book_text_extraction = true, tool_whole_text = "medium" },
                            opts = searchOpts(book) }
                        TestRunner:assertEquals(#cap.writers, 1)
                        TestRunner:assert(lastOf(cap.writers[1]):find("married the miller", 1, true))
                        TestRunner:assertEquals(cap.writers[1].cfg.system.text, PromptWriter.wordsSystemText({ book = true, found = "whole" }))
                        cap.step()
                        TestRunner:assert(cap.saved.provenance:find("the book's text", 1, true), cap.saved.provenance)
                    end)
                    -- up to the reader's page: that text, without what the search says of the rest
                    withTransport({ respond = drawing, writer = function() return "A stove." end }, function(cap)
                        ask{ book = book, text = "the fire", features = { enable_book_text_extraction = true, tool_whole_text = "medium" },
                            opts = searchOpts(book, { spoiler = true }, 2) }
                        local material = lastOf(cap.writers[1])
                        TestRunner:assert(material:find("burned the ledger", 1, true) and not material:find("married the miller", 1, true)
                            and not material:find("say so", 1, true), material)
                    end)
                end)
            end)
        end)

        TestRunner:test("the text does not have the scene: nothing is drawn, and the reader says how to go on", function()
            withPlainBook(function(book)
                withApikeys({ openai = "sk-real-key" }, function()
                    local back = 0
                    local function none(n) return n == 3 and "NOT TOLD" or "A ship goes down." end
                    withTransport({ respond = drawing, writer = rounds("ship", none) }, function(cap)
                        ask{ book = book, text = "the scene where the ship sinks", features = ALLOWED,
                            opts = searchOpts(book, { spoiler = true, back = function() back = back + 1 end }) }
                        TestRunner:assertEquals(#cap.requests, 0)
                        TestRunner:assertEquals(title(cap), "Nothing was drawn: the AI did not find this in the book's text up to your page. "
                            .. "Spoiler protection keeps the later pages out.")
                        TestRunner:assertEquals(table.concat(cap.texts(), " | "), "Change the words… | Draw from your words | Close")
                        cap.tap("Change the words…")
                        TestRunner:assertEquals(back, 1, "the popup with all it had")
                        TestRunner:assertEquals(#cap.writers, 3)
                        -- the words alone: written by AI still, of nothing in the book
                        cap.tap("Draw from your words")
                        TestRunner:assertEquals(#cap.writers, 4)
                        TestRunner:assertEquals(cap.writers[4].cfg.system.text, PromptWriter.wordsSystemText({ book = true, spoiler = true }))
                        TestRunner:assert(not lastOf(cap.writers[4]):find("<book_text>", 1, true), lastOf(cap.writers[4]))
                        TestRunner:assertEquals(#cap.requests, 1)
                        cap.step()
                        TestRunner:assertEquals(#cap.saved.meta.kinds, 0, "nothing of the book's text in it")
                    end)
                    withTransport({ respond = drawing, writer = rounds("ship", none) }, function(cap)
                        ask{ book = book, text = "the scene where the ship sinks", features = ALLOWED, opts = searchOpts(book) }
                        TestRunner:assertEquals(title(cap), "Nothing was drawn: the AI did not find this in the book's text.")
                        TestRunner:assertEquals(table.concat(cap.texts(), " | "), "Draw from your words | Close", "no popup to go back to")
                    end)
                end)
            end)
        end)

        TestRunner:test("a search that finds nothing to look up, fails or is stopped", function()
            withPlainBook(function(book)
                withApikeys({ openai = "sk-real-key" }, function()
                    local function o() return { book = book, text = "an owl", features = ALLOWED, opts = searchOpts(book) } end
                    withTransport({ respond = drawing, writer = function(n) return n == 1 and round("done") or "An owl." end }, function(cap)
                        ask(o())
                        TestRunner:assertEquals(#cap.shown, 1)
                        TestRunner:assertEquals(cap.shown[1].text, "Nothing to look up: drawn from your words")
                        TestRunner:assertEquals(#cap.writers, 2)
                        TestRunner:assertEquals(cap.writers[2].cfg.system.text, PromptWriter.wordsSystemText({ book = true }))
                        TestRunner:assertEquals(#cap.requests, 1)
                    end)
                    withTransport({ respond = drawing, writer = function(n) return n > 1 and "An owl." end }, function(cap)
                        ask(o())
                        TestRunner:assertEquals(title(cap), "Text search failed: HTTP 500: upstream down")
                        TestRunner:assertEquals(table.concat(cap.texts(), " | "), "Try again | Draw from your words | Close")
                        TestRunner:assertEquals(#cap.requests, 0)
                        cap.tap("Draw from your words")
                        TestRunner:assertEquals(#cap.writers, 2)
                        TestRunner:assertEquals(#cap.requests, 1)
                    end)
                    withTransport({ respond = drawing, writer = function(n) return n > 1 and rounds("ledger", "A stove.")(n - 1) end }, function(cap)
                        ask(o())
                        cap.tap("Try again")
                        TestRunner:assertEquals(#cap.writers, 4)
                        TestRunner:assert(lastOf(cap.writers[4]):find("burned the ledger", 1, true))
                        TestRunner:assertEquals(#cap.requests, 1)
                    end)
                    -- stopped in the search's window
                    local Runner = require("koassistant.tools.book_tool_runner")
                    local real = Runner.gatherForAction
                    Runner.gatherForAction = function(p) p.on_complete(nil, { cancelled = true }) end
                    local ok, err = pcall(withTransport, { respond = drawing }, function(cap)
                        ask(o())
                        TestRunner:assertEquals(#cap.shown + #cap.writers + #cap.requests, 0)
                    end)
                    Runner.gatherForAction = real
                    if not ok then error(err, 0) end
                end)
            end)
        end)

        TestRunner:test("a writer that fails has nothing in its place: the reader is asked, and what was found is not looked up again", function()
            withPlainBook(function(book)
                withApikeys({ openai = "sk-real-key" }, function()
                    withTransport({ respond = drawing, writer = rounds("ledger", function(n) return n > 3 and "A stove." end) }, function(cap)
                        ask{ book = book, text = "the fire", features = ALLOWED, opts = searchOpts(book) }
                        TestRunner:assert(title(cap):find("a picture gets what was looked up in the book only through the prompt writer.", 1, true), title(cap))
                        TestRunner:assertEquals(#cap.requests, 0)
                        cap.tap("Try again")
                        TestRunner:assertEquals(#cap.writers, 4, "the writer alone")
                        TestRunner:assertEquals(lastOf(cap.writers[4]), lastOf(cap.writers[3]))
                        TestRunner:assertEquals(#cap.requests, 1)
                    end)
                    withTransport({ respond = drawing, writer = rounds("ledger", function() return false end) }, function(cap)
                        ask{ book = book, text = "the fire", features = ALLOWED, opts = searchOpts(book) }
                        cap.tap("Draw without it")
                        TestRunner:assertEquals(cap.body(1).prompt, "An illustration.\n\nthe fire\n\nIn the time and place of Salt by A. Writer.")
                        cap.step()
                        TestRunner:assertEquals(#cap.saved.meta.kinds, 0)
                    end)
                end)
            end)
        end)

        TestRunner:test("no search: a passage's picture, words sent as typed, a model without tools (said), another book", function()
            withPlainBook(function(book)
                withApikeys({ openai = "sk-real-key" }, function()
                    local function run(change, o)
                        local got
                        withTransport({ respond = drawing, writer = function() return "An owl." end }, function(cap)
                            local opts = searchOpts(book)
                            change(opts)
                            ask{ book = book, text = "an owl", features = o or {}, opts = opts }
                            got = { writers = #cap.writers, requests = #cap.requests, said = cap.shown[1] and cap.shown[1].text,
                                system = cap.writers[1] and cap.writers[1].cfg.system.text }
                        end)
                        return got
                    end
                    local got = run(function(opts) opts.words = nil end)
                    TestRunner:assert(got.writers == 1 and got.requests == 1 and got.system ~= PromptWriter.SEARCH_SYSTEM, "a passage")
                    got = run(function(opts) opts.written = false end)
                    TestRunner:assert(got.writers == 0 and got.requests == 1, "as typed")
                    got = run(function(opts) opts.writer_pick = { provider = "perplexity", model = "openai/gpt-5.6-luna" } end)
                    TestRunner:assertEquals(got.said, "The chosen model can't search the text, so the picture is drawn from your words.")
                    TestRunner:assert(got.writers == 1 and got.requests == 1 and got.system ~= PromptWriter.SEARCH_SYSTEM)
                    got = run(function(opts) opts.ui = openBook("/another.pdf") end)
                    TestRunner:assert(got.writers == 1 and got.requests == 1 and got.system ~= PromptWriter.SEARCH_SYSTEM, "the open book is another one")
                end)
            end)
        end)

        TestRunner:test("a picture started in the background: the search keeps its window, the rest goes on without one", function()
            withPlainBook(function(book)
                withApikeys({ openai = "sk-real-key" }, function()
                    local BackgroundTasks = require("koassistant.ui.background_tasks")
                    withTransport({ respond = drawing, writer = rounds("ledger", "A stove.") }, function(cap)
                        local real_add, added = BackgroundTasks.add, {}
                        BackgroundTasks.add = function(t)
                            added[#added + 1] = { title = t.title, phase = t.phase, writers = #cap.writers }
                            return { setPhase = function() end, leave = function() end, ready = function() end, fail = function() end }
                        end
                        local ok, err = pcall(ask, { book = book, text = "the fire", opts = searchOpts(book, { start_away = true }),
                            features = { enable_book_text_extraction = true, tool_whole_text = "off", enable_streaming = true } })
                        BackgroundTasks.add = real_add
                        if not ok then error(err, 0) end
                        TestRunner:assertEquals(cap.windows, 1, "the search's window alone")
                        TestRunner:assertEquals(#added, 1)
                        TestRunner:assertEquals(added[1].title, "the fire")
                        TestRunner:assertEquals(added[1].writers, 2, "in the list from the prompt's request on")
                        TestRunner:assertEquals(#cap.requests, 1)
                    end)
                end)
            end)
        end)

        TestRunner:test("kindsSent and allowedMaterial know the book's text; the template says how the search comes in", function()
            TestRunner:assertEquals(table.concat(ImageGenerator.kindsSent({ written = true, found = "x" }), ","), "book_text")
            TestRunner:assertEquals(table.concat(ImageGenerator.kindsSent({ written = true, found = "x", entries = 1,
                stored = { used_book_text = true } }), ","), "book_text", "once")
            local Gates = require("koassistant.request.privacy_gates")
            local real = Gates.bookOverrides
            Gates.bookOverrides = function() return {} end
            local function text(features, wanted)
                return ImageGenerator.allowedMaterial({ features = features, recipients = { "anthropic", "openai" }, book = {}, text = wanted }).text
            end
            local ask_text, allowed, never, unasked = text({}, true), text(ALLOWED, true), text({ enable_book_text_extraction = "never" }, true), text(ALLOWED)
            Gates.bookOverrides = real
            TestRunner:assertEquals(ask_text, false, "Ask is no yes by itself")
            TestRunner:assertEquals(allowed, true)
            TestRunner:assertEquals(never, false)
            TestRunner:assertEquals(unasked, false)
            for _idx, features in ipairs({ {}, { image_gen_words_writer = true } }) do
                TestRunner:assert(ImageGenerator.wordsTemplateText(features):find("Search the text", 1, true))
            end
        end)
    end

    print("  [The main provider (B462)]")
    TestRunner:test("ConfigHelper.mainProvider: Settings, then configuration.lua, then Anthropic", function()
        local CH = require("koassistant.core.config_helper")
        CH.setFileProvider(nil)
        TestRunner:assertEquals(CH.mainProvider({}), "anthropic")
        TestRunner:assertEquals(CH.mainProvider(nil), "anthropic")
        CH.setFileProvider("gemini")
        TestRunner:assertEquals(CH.mainProvider({}), "gemini", "configuration.lua's provider")
        TestRunner:assertEquals(CH.mainProvider({ provider = "openai" }), "openai", "the Settings pick wins")
        CH.setFileProvider(nil)
    end)

    print(string.format("  Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
    return TestRunner.failed == 0
end

-- Run tests if executed directly
if arg and arg[0] and arg[0]:match("test_image_gen%.lua$") then
    local success = runAll()
    os.exit(success and 0 or 1)
end

return {
    runAll = runAll,
    TestRunner = TestRunner,
}
