--[[
The page of one model in words (koassistant/ui/model_page.lua): a value for each thing and who
says so. What the values are is test_model_about.lua's; how a test's results get here, main.lua's
part included, test_flow_provider_tools.lua's.

- every model we list, and an unknown one at every provider: each row has its words, and so has
  the message behind a tap
- whole pages, one for each kind of source
- the words on top, after a test too
- the page as it is used: a tap on a row, its ☰, its list read again, what a failed test offers

Run: lua tests/unit/test_model_page.lua  (or lua tests/run_tests.lua --unit)
]]

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
end
setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()
local function eq(got, want, what) TestRunner:assertEqual(got, want, what) end
local function ok(cond, what) TestRunner:assertTrue(cond, what) end

print("")
print(string.rep("=", 50))
print("  The page of a model")
print(string.rep("=", 50))

-- ------------------------------------------------------- what it stands in for
-- (the plugin's modules that earlier files loaded hold those files' windows)
local kept_modules = {}
for name, module in pairs(package.loaded) do
    if type(name) == "string" and name:find("^koassistant%.") then kept_modules[name] = module end
end
for name in pairs(kept_modules) do package.loaded[name] = nil end
-- (a screen of its own: the device an earlier file left behind may know no width)
local kept_device = package.loaded["device"]
package.loaded["device"] = { screen = { getWidth = function() return 600 end, getHeight = function() return 800 end } }
-- A full page as far as this one asks for it: its title, its rows, its words, its ☰
local UIManager = require("ui/uimanager")
package.loaded["koassistant.ui.list_rows"] = { page = function(o)
    local menu = { spec = o, title = o.title, subtitle = o.subtitle, item_table = o.items }
    function menu:switchItemTable(title, items, at)
        assert(title == nil and at == -1, "the title and the page it is on stay")
        self.item_table = items
    end
    UIManager:show(menu)
    return menu
end }
package.loaded["koassistant.ui.full_page"] = { describe = function(menu, text) menu.described = text end }
package.loaded["koassistant.ui.page_picker"] = { NAME = "Select from Page Image" }
local ui = require("ui_recorder").install()
local kept_in = rawget(UIManager, "scheduleIn")
UIManager.scheduleIn = function(_um, _seconds, run) run() end

local ModelAbout = require("koassistant.request.model_about")
local ModelLists = require("koassistant.request.model_lists")
local ModelOverrides = require("koassistant.request.model_overrides")
local ModelPage = require("koassistant.ui.model_page")

-- With this known (custom_models.lua's content, the machine's own record), run fn
local function knowing(user, derived, fn)
    ModelOverrides._setUserForTests(user or false)
    ModelOverrides._setDerivedForTests(derived or false)
    local good, err = pcall(fn)
    ModelOverrides._setUserForTests(false)
    ModelOverrides._setDerivedForTests(false)
    if not good then error(err, 0) end
end
knowing(nil, nil, function() end)

local NOON = os.time{ year = 2026, month = 12, day = 24, hour = 12 }
local LATER = os.time{ year = 2026, month = 12, day = 27, hour = 12 }
local TODAY = os.date("%Y-%m-%d")

-- A page's rows, one line each
local function lines(rows)
    local out = {}
    for i, row in ipairs(rows) do out[i] = row.name .. " · " .. row.value .. " | " .. row.source end
    return table.concat(out, "\n")
end
local function pageOf(provider, model, name, features, report)
    return ModelPage.rows(ModelAbout.of(provider, model, features or {}), name, report)
end
local function messageOf(rows, id)
    for _idx, row in ipairs(rows) do if row.id == id then return row.more() end end
end

-- ------------------------------------------------------------------ the words
print("\n  [every model]")

local function hasWords(text, what)
    ok(type(text) == "string" and text ~= "", what .. ": nothing")
    ok(not text:find("%%%d") and not text:find("nil", 1, true) and not text:find("table: ", 1, true), what .. ": " .. text)
    ok(not text:find("\u{2014}", 1, true) and not text:find("  ", 1, true), what .. ": " .. text)
end

TestRunner:test("each row has a value, a source and a message, for every model we list and one we know nothing of", function()
    local n, longest_value = 0, ""
    local function look(provider, model, features)
        local rows = pageOf(provider, model, ModelLists.providerName(provider), features)
        n = n + 1
        eq(#rows, 7, provider .. " " .. model)
        for _idx, row in ipairs(rows) do
            local what = provider .. " " .. model .. ", " .. tostring(row.name)
            hasWords(row.name, what)
            hasWords(row.value, what)
            hasWords(row.source, what)
            local message = row.more()
            hasWords(message, what)
            ok(message:sub(1, #row.name + 2) == row.name .. ": ", what .. ": it begins with the row: " .. message)
            if #row.value > #longest_value then longest_value = row.value end
        end
    end
    for _idx, provider in ipairs(ModelLists.getAllProviders()) do
        for _i, model in ipairs(ModelLists[provider] or {}) do look(provider, model) end
        look(provider, "lab/nobody-knows-1")
    end
    look("custom_lab", "m1")
    ok(n > 230, "models were there: " .. n)
    -- (beside its name it stands on one line of a page: the look is a live scenario's)
    ok(#longest_value <= 40, longest_value)
end)

print("\n  [whole pages]")

TestRunner:test("a model we tried ourselves", function()
    knowing(nil, nil, function()
        eq(lines(pageOf("anthropic", "claude-sonnet-5-6", "Anthropic")), table.concat({
            "Context Window · 1M tokens | KOAssistant's own list",
            "Longest Answer · 128K tokens | KOAssistant's own list",
            "Reasoning · Low to Max; always on | tested by KOAssistant",
            "Text Search · works | tested by KOAssistant",
            "Images · reads them | KOAssistant's own list",
            "Temperature · not accepted | tested by KOAssistant",
            "Web Search · works | tested by KOAssistant",
        }, "\n"))
        eq(lines(pageOf("kimi", "kimi-k3", "Kimi")), table.concat({
            "Context Window · not known | KOAssistant cannot warn before a text that is too long",
            "Longest Answer · not known | KOAssistant asks for 16K tokens",
            "Reasoning · can be turned off | tested by KOAssistant",
            "Text Search · looks things up before the answer | tested by KOAssistant",
            "Images · reads them | KOAssistant's own list",
            "Temperature · fixed at 1.0 | tested by KOAssistant",
            "Web Search · not available | KOAssistant has no web search at Kimi",
        }, "\n"))
    end)
end)

TestRunner:test("one that nobody tried: what is assumed, and what follows from what is not known", function()
    knowing(nil, nil, function()
        eq(lines(pageOf("custom_lab", "m1", "Home")), table.concat({
            "Context Window · not known | KOAssistant cannot warn before a text that is too long",
            "Longest Answer · not known | KOAssistant asks for 16K tokens",
            "Reasoning · not known | KOAssistant's requests say nothing about it",
            "Text Search · not known | KOAssistant leaves it off until a test finds that it works",
            "Images · not known | KOAssistant sends an image all the same; a refusal is remembered",
            "Temperature · accepted | assumed; a refusal is remembered",
            "Web Search · not available | KOAssistant has no web search at Home",
        }, "\n"))
        -- a model of a family we know, newer than our table
        eq(lines(pageOf("anthropic", "claude-opus-9-1", "Anthropic")), table.concat({
            "Context Window · 200K tokens | assumed from similar models",
            "Longest Answer · not known | KOAssistant asks for 16K tokens",
            "Reasoning · Low to Max; always on | assumed from similar models",
            "Text Search · works | assumed from similar models",
            "Images · reads them | assumed from similar models",
            "Temperature · not accepted | assumed from similar models",
            "Web Search · works | assumed from similar models",
        }, "\n"))
    end)
end)

TestRunner:test("a list, a test, a refused request and the reader's own file, each with its day; the one that counts comes first", function()
    local record = { openrouter = { ["lab/new-9"] = {
        stated = { at = NOON, context = 1048576, max_output = 262144, reasoning = true, can_disable = true,
            efforts = { "low", "medium", "high", "xhigh" }, tools = true, pictures = false, temperature = true },
        tested = { at = LATER, pictures = true, tools = true, days = { pictures = LATER, tools = LATER } },
        learned = { at = LATER, context = 131072, days = { context = LATER } },
    } } }
    knowing({ capabilities = { openrouter = { tools = { ["lab/new-9"] = false } } } }, record, function()
        eq(lines(pageOf("openrouter", "lab/new-9", "OpenRouter")), table.concat({
            "Context Window · 131K tokens | learned from a refused request, 2026-12-27; OpenRouter's model list: 1M tokens",
            "Longest Answer · 262K tokens | OpenRouter's model list, 2026-12-24",
            "Reasoning · Low to Extra High; can be turned off | OpenRouter's model list, 2026-12-24",
            "Text Search · does not work | set in custom_models.lua; your test: works",
            "Images · reads them | your test, 2026-12-27; OpenRouter's model list: does not read them",
            "Temperature · accepted | OpenRouter's model list, 2026-12-24",
            "Web Search · works | assumed from similar models",
        }, "\n"))
    end)
end)

TestRunner:test("what is assumed beside a list's or a test's word is said, and which part behind the tap", function()
    local record = { openrouter = { ["lab/new-9"] = { stated = { at = NOON, reasoning = true, can_disable = true } } },
        custom_lab = { m1 = { stated = { at = NOON, reasoning = true, context = 1050000 },
            tested = { at = LATER, context = 1048576 } } } }
    knowing(nil, record, function()
        local rows = pageOf("openrouter", "lab/new-9", "OpenRouter")
        eq(rows[3].value .. " | " .. rows[3].source, "Low, Medium, High; can be turned off | OpenRouter's model list, 2026-12-24; partly assumed")
        ok(messageOf(rows, "reasoning"):find("Nobody names its levels: these are the usual ones. What you", 1, true) ~= nil, messageOf(rows, "reasoning"))
        rows = pageOf("custom_lab", "m1", "Home")
        eq(rows[3].value .. " | " .. rows[3].source, "can be turned off | Home's model list, 2026-12-24; partly assumed")
        ok(messageOf(rows, "reasoning"):find("Nobody says whether it can be turned off: KOAssistant tries", 1, true) ~= nil, messageOf(rows, "reasoning"))
        -- two sizes that read the same are one word
        eq(rows[1].value .. " | " .. rows[1].source, "1M tokens | your test, 2026-12-27")
    end)
    record = { custom_lab = { m1 = { stated = { at = NOON, reasoning = true, efforts = { "low", "high" } },
        tested = { at = LATER, reasoning = true, default_on = true, can_disable = false, wire = "effort", efforts = { "low", "high", "max" } } } } }
    knowing(nil, record, function()
        local rows = pageOf("custom_lab", "m1", "Home")
        eq(rows[3].value .. " | " .. rows[3].source, "Low, High, Max; always on | your test, 2026-12-27; Home's model list: Low, High")
    end)
end)

TestRunner:test("Ollama: the window is the reader's setting or what the server gave, counted as its own row counts it", function()
    knowing(nil, { ollama = { ["llama3.2"] = { fetched = NOON, params = { tools = true } } } }, function()
        local rows = pageOf("ollama", "llama3.2", "Ollama", { ollama_num_ctx = 131072 })
        eq(rows[1].value .. " | " .. rows[1].source, "up to 128K tokens | your setting for Ollama")
        eq(rows[2].value .. " | " .. rows[2].source, "not known | KOAssistant asks for no length")
        eq(rows[4].value .. " | " .. rows[4].source, "works | Ollama's model list, 2026-12-24")
        local message = messageOf(rows, "context")
        ok(message:find("Your server decides it, or you do in Settings → Model & Keys → ", 1, true) ~= nil, message)
        rows = pageOf("ollama", "llama3.2", "Ollama", {})
        eq(rows[1].value .. " | " .. rows[1].source, "not known | your server decides it")
        message = messageOf(rows, "context")
        ok(select(2, message:gsub("[Yy]our server decides it", "")) == 1, "said once: " .. message)
    end)
end)

-- ------------------------------------------------------------------ a message
print("\n  [behind a tap]")

TestRunner:test("a row's message: the whole number, what it is about, and whom it is from", function()
    knowing(nil, nil, function()
        local rows = pageOf("anthropic", "claude-sonnet-5-6", "Anthropic")
        eq(messageOf(rows, "context"), "Context Window: 1M tokens (1,000,000)\n\n"
            .. "How much the model takes in at once: the text it is sent, the chat so far and its answer. "
            .. "KOAssistant warns before it sends a longer text.\n\nSource: KOAssistant's own list")
        eq(messageOf(rows, "reasoning"), "Reasoning: Low to Max; always on\n\n"
            .. "Whether the model thinks before it answers, and the levels it has. Its levels: Low, Medium, High, Extra High, Max. "
            .. "What you want from it is set in Settings → How the AI Answers → Reasoning → Per-model reasoning.\n\nSource: tested by KOAssistant")
        -- where nobody names a value, what KOAssistant does then, once
        eq(messageOf(pageOf("custom_lab", "m1", "Home"), "max_output"), "Longest Answer: not known\n\n"
            .. "The longest answer the model can write at once, with what it thinks before it. "
            .. "KOAssistant asks for up to 16,384 tokens, unless an action asks for another number.")
        eq(messageOf(pageOf("custom_lab", "m1", "Home"), "search"), "Text Search: not known\n\n"
            .. "Whether the model can look things up in the open book.\n\nKOAssistant leaves it off until a test finds that it works")
    end)
end)

-- ------------------------------------------------------------------ a test
print("\n  [after a test]")

local function told(...) return { answered = true, results = { { id = "answers", label = "Answers", ok = true, detail = '"145"' }, ... } } end
local SEARCHES = { id = "search", label = "Text Search", ok = true }

TestRunner:test("what a test found stands in the rows by itself; what it could not tell is behind a tap", function()
    knowing(nil, { custom_lab = { m1 = { tested = { at = NOON, tools = true, days = { tools = NOON } } } } }, function()
        local rows = pageOf("custom_lab", "m1", "Home", nil, told(SEARCHES, { id = "reasoning", label = "Reasoning", detail = "none seen" }))
        eq(rows[4].value .. " | " .. rows[4].source, "works | your test, 2026-12-24")
        eq(rows[3].value, "not known")
        ok(messageOf(rows, "reasoning"):find("\n\nYour test just now: none seen", 1, true) ~= nil, messageOf(rows, "reasoning"))
        ok(messageOf(rows, "search"):find("just now", 1, true) == nil, "a part that has nothing to add")
    end)
end)

TestRunner:test("a length that the test took from the provider's list is not called the test's", function()
    knowing(nil, { custom_lab = { m1 = { stated = { at = NOON, max_output = 32000 } } } }, function()
        local rows = pageOf("custom_lab", "m1", "Home", nil,
            told({ id = "longest", label = "Longest Answer", ok = true, detail = "32,000 tokens", listed = true }))
        eq(rows[2].source, "Home's model list, 2026-12-24")
        ok(messageOf(rows, "max_output"):find("just now", 1, true) == nil, messageOf(rows, "max_output"))
    end)
end)

TestRunner:test("a model we tried keeps our word, and the test is named beside it", function()
    knowing(nil, nil, function()
        local rows = pageOf("anthropic", "claude-sonnet-5-6", "Anthropic", nil, told(SEARCHES))
        eq(rows[4].value .. " | " .. rows[4].source, "works | tested by KOAssistant; your test, " .. TODAY)
        rows = pageOf("anthropic", "claude-sonnet-5-6", "Anthropic", nil,
            told({ id = "search", label = "Text Search", ok = false, detail = "it was told to use a tool and did not" }))
        eq(rows[4].value .. " | " .. rows[4].source, "works | tested by KOAssistant; your test just now failed")
        ok(messageOf(rows, "search"):find("Your test just now: it was told to use a tool and did not", 1, true) ~= nil, messageOf(rows, "search"))
        -- (a part that could not be told says nothing against it)
        rows = pageOf("anthropic", "claude-sonnet-5-6", "Anthropic", nil, told({ id = "search", label = "Text Search", detail = "the server is busy" }))
        eq(rows[4].source, "tested by KOAssistant")
    end)
end)

print("\n  [on top of the page]")

TestRunner:test("what the page is; that a model was never tested; which model takes a retired one's place", function()
    knowing(nil, { custom_lab = { m2 = { tested = { at = NOON, tools = true, days = { tools = NOON } } } } }, function()
        local function top(provider, model) return ModelPage.top(ModelAbout.of(provider, model, {})) end
        eq(top("anthropic", "claude-sonnet-5-6"), "What KOAssistant knows about this model and goes by. Tap a row for more.")
        eq(top("custom_lab", "m2"), "What KOAssistant knows about this model and goes by. Tap a row for more.", "tested by the reader")
        eq(top("custom_lab", "m1"), "Not tested. What KOAssistant knows about this model and goes by. Test Model (☰) finds out more.")
        local old, new = next(ModelLists._retired.anthropic)
        ok(top("anthropic", old):find(old .. " is no longer served, so requests go to " .. new .. ".\nWhat KOAssistant knows", 1, true) == 1,
            top("anthropic", old))
    end)
end)

TestRunner:test("how a test went, in the order a reader asks", function()
    knowing(nil, nil, function()
        local nobodys, ours = ModelAbout.of("custom_lab", "m1", {}), ModelAbout.of("anthropic", "claude-sonnet-5-6", {})
        local function top(about, report, marks)
            for name, value in pairs(marks or {}) do report[name] = value end
            return ModelPage.top(about, report)
        end
        local NO_STREAM = { id = "streaming", label = "Streaming", ok = false, detail = "the answer came in one piece" }
        eq(top(nobodys, told(SEARCHES)), "Tested just now: it answers, and Text Search works.")
        eq(top(nobodys, told({ id = "search", label = "Text Search", ok = false, detail = "it takes no tools" })),
            "Tested just now: it answers, but Text Search does not work.", "the reason is behind a tap on its row")
        eq(top(nobodys, told()), "Tested just now: it answers.", "a test that asks nothing of it")
        eq(top(nobodys, told(NO_STREAM, SEARCHES)), "Tested just now: it answers, and Text Search works.\nStreaming: the answer came in one piece",
            "what has no row of its own is said here")
        eq(top(nobodys, { results = { { id = "answers", label = "Answers", ok = true, odd = true, detail = "answered without a word" } } }),
            "Tested just now: it answers.\nAnswers: answered without a word")
        eq(top(nobodys, told(SEARCHES, { id = "reasoning", label = "Reasoning" }, { id = "longest", label = "Longest Answer" })),
            "Tested just now: it answers, and Text Search works.\nIt could not tell: Reasoning, Longest Answer. Tap a row for more.")
        eq(top(nobodys, told(), { stopped = true }), "Tested just now: it answers.\nYou stopped it here: the rest was not tried.")
        eq(top(nobodys, told(SEARCHES), { unsaved = true }), "Tested just now: it answers, and Text Search works.\n"
            .. "It could not be saved: KOAssistant goes by it until you close KOReader.")
        eq(top(ours, told(SEARCHES)), "Tested just now: it answers, and Text Search works.", "nothing follows from it for one we tried")
        eq(top(ours, told({ id = "search", label = "Text Search", ok = false, detail = "it was told to use a tool and did not" })),
            "Tested just now: it answers, but Text Search does not work.\nText Search: it was told to use a tool and did not\n"
            .. "KOAssistant knows this model: its settings for it stay as they are.")
        ok(top(nobodys, told({ id = "pictures", label = "Images", ok = false, fault = true, detail = "test error: x" })):find("Images: test error: x", 1, true),
            "a fault of our own is said")
    end)
end)

-- ------------------------------------------------------------------ the page, used
print("\n  [the page, used]")

local SETTINGS = { readSetting = function() return {} end }
-- The plugin's instance, as far as the page asks it; what it was asked
local function plugin(o)
    local p = { settings = SETTINGS, asked = {} }
    function p.getProviderDisplayName(_self, id) return id == "custom_lab" and "Home" or ModelLists.providerName(id) end
    function p.pickableModels(_self, provider, stored) return { provider, stored } end
    for _idx, name in ipairs({ "testModel", "fetchModelListAsync", "keepStatedFacts", "fetchDerivedModelCaps", "showApiKeyDialog" }) do
        p[name] = function(_self, ...)
            p.asked[#p.asked + 1] = { name, ... }
            return o and o[name] and o[name](...)
        end
    end
    return p
end
local function clear()
    for i = #ui.stack, 1, -1 do ui.stack[i] = nil end
    for i = #ui.shown, 1, -1 do ui.shown[i] = nil end
end
local function menuRows(page)
    local out = {}
    for i, row in ipairs(page.menu.spec.rows()) do out[i] = row.text end
    return table.concat(out, " | ")
end
local function menuTap(page, text)
    for _idx, row in ipairs(page.menu.spec.rows()) do if row.text == text then return row.callback() end end
    error("no row " .. text .. " in: " .. menuRows(page), 0)
end

TestRunner:test("the model on top, its provider under it; a tap on a row explains it, and so does a long press", function()
    clear()
    knowing(nil, nil, function()
        local p, closed = plugin(), 0
        local page = ModelPage.show(p, "anthropic", "claude-sonnet-5-6", { on_close = function() closed = closed + 1 end })
        eq(page.menu.title .. " / " .. page.menu.subtitle, "claude-sonnet-5-6 / at Anthropic")
        eq(page.menu.described, "What KOAssistant knows about this model and goes by. Tap a row for more.")
        local row = page.menu.item_table[5]
        eq(row.text .. " · " .. row.list_row.beside .. " | " .. row.list_row.detail, "Images · reads them | KOAssistant's own list")
        row.callback()
        local message = ui:top()
        ok(message._widget == "ui/widget/infomessage" and message.timeout == nil and message.show_icon == false, "it stays until it is tapped")
        ok(message.text:find("^Images: reads them\n\nWhether the model reads images%. Select from Page Image needs one that does%.") ~= nil, message.text)
        UIManager:close(message)
        page.menu.spec.on_hold(row)
        ok(ui:top().text:find("^Images: ") ~= nil, "a long press tells the same")
        page.menu.spec.on_close()
        eq(closed, 1)
        eq(#p.asked, 0, "nothing is asked of anybody")
    end)
end)

TestRunner:test("its ☰: the test everywhere; its provider's list only where that says something of a model we have not tried", function()
    clear()
    knowing(nil, nil, function()
        local p = plugin()
        eq(menuRows(ModelPage.show(p, "anthropic", "claude-sonnet-5-6")), "Test Model", "one we tried")
        eq(menuRows(ModelPage.show(p, "openrouter", "lab/new-9")), "Test Model | Update from OpenRouter's Model List")
        eq(menuRows(ModelPage.show(p, "custom_lab", "m1")), "Test Model | Update from Home's Model List")
        eq(menuRows(ModelPage.show(p, "ollama", "a-model-of-theirs")), "Test Model | Update from Ollama's Model List")
        eq(menuRows(ModelPage.show(p, "openai_codex", ModelLists.openai_codex[1])), "Test Model", "no list is read there")
        -- the test is told of the page, which will show what it finds
        local page = ModelPage.show(p, "custom_lab", "m1")
        menuTap(page, "Test Model")
        local asked = p.asked[#p.asked]
        eq(asked[1] .. " " .. asked[2] .. " " .. asked[3], "testModel custom_lab m1")
        ok(asked[4].page == page, "the page that is open")
        -- a retired id: the model that is asked in its place
        local old, new = next(ModelLists._retired.anthropic)
        page = ModelPage.show(p, "anthropic", old)
        eq(page.menu.title, new)
        menuTap(page, "Test Model")
        eq(p.asked[#p.asked][3], new)
    end)
end)

TestRunner:test("its provider's list read again: the page has what it says, and one that says nothing is said", function()
    clear()
    local facts = { m1 = { context = 65536 } }
    local kept = {}
    local p
    p = plugin({
        fetchModelListAsync = function(_provider, done) done({ "m1", "m2" }, facts) end,
        keepStatedFacts = function(_provider, given, models)
            kept[#kept + 1] = models
            if models[1] == "m1" and given.m1 then
                ModelOverrides._setDerivedForTests({ custom_lab = { m1 = { stated = { at = NOON, context = given.m1.context } } } })
                return true
            end
            return false
        end,
    })
    knowing(nil, nil, function()
        local page = ModelPage.show(p, "custom_lab", "m1")
        menuTap(page, "Update from Home's Model List")
        eq(kept[1][1] .. " " .. tostring(kept[1][2]), "custom_lab true", "what it says of the reader's other models is kept too")
        eq(kept[2][1], "m1")
        local row = page.menu.item_table[1]
        eq(row.list_row.beside .. " | " .. row.list_row.detail, "65K tokens | Home's model list, 2026-12-24", "the open page has it")
        eq(ui:top().text, "Updated from Home's model list")
    end)
    knowing(nil, nil, function()
        clear()
        facts = {}
        menuTap(ModelPage.show(p, "custom_lab", "m1"), "Update from Home's Model List")
        eq(ui:top().text, "Home's model list says nothing about this model.")
        clear()
        p.fetchModelListAsync = function(_self, _provider, done) done(nil, "HTTP 401") end
        menuTap(ModelPage.show(p, "custom_lab", "m1"), "Update from Home's Model List")
        eq(ui:top().text, "Could not read Home's model list: HTTP 401")
        clear()
        p.fetchModelListAsync = function(_self, _provider, done) done(nil) end
        menuTap(ModelPage.show(p, "custom_lab", "m1"), "Update from Home's Model List")
        eq(ui:top().text, "Could not read Home's model list: unknown error")
    end)
end)

TestRunner:test("Ollama is asked about the one model", function()
    clear()
    knowing(nil, nil, function()
        local there = true
        local p = plugin({ fetchDerivedModelCaps = function() return there end })
        local page = ModelPage.show(p, "ollama", "a-model-of-theirs")
        menuTap(page, "Update from Ollama's Model List")
        eq(p.asked[1][1] .. " " .. p.asked[1][2] .. " " .. p.asked[1][3], "fetchDerivedModelCaps ollama a-model-of-theirs")
        eq(#p.asked, 1)
        eq(ui:top().text, "Updated from Ollama's model list")
        there = nil
        menuTap(page, "Update from Ollama's Model List")
        eq(ui:top().text, "Ollama says nothing about this model. Is its server running?")
    end)
end)

TestRunner:test("a test is over: the page that is open shows it, and where none is, one opens", function()
    clear()
    knowing(nil, nil, function()
        local p, closed = plugin(), 0
        local function close() closed = closed + 1 end
        local page = ModelPage.show(p, "custom_lab", "m1")
        ModelOverrides._setDerivedForTests({ custom_lab = { m1 = { tested = { at = NOON, tools = true, days = { tools = NOON } } } } })
        ModelPage.tested(p, "custom_lab", "m1", told(SEARCHES), { page = page })
        eq(#ui.stack, 1, "no second page")
        eq(page.menu.described, "Tested just now: it answers, and Text Search works.")
        eq(page.menu.item_table[4].list_row.beside .. " | " .. page.menu.item_table[4].list_row.detail, "works | your test, 2026-12-24")
        clear()
        ModelPage.tested(p, "custom_lab", "m1", told(SEARCHES), { on_close = close })
        eq(ui:top().title .. " / " .. ui:top().described, "m1 / Tested just now: it answers, and Text Search works.")
        eq(closed, 0)
        ui:top().spec.on_close()
        eq(closed, 1, "closed, the window the test was started from is back")
    end)
end)

TestRunner:test("a model that did not answer: why, and what can be done about it", function()
    clear()
    knowing(nil, nil, function()
        local p, closed = plugin(), 0
        local opts = { on_close = function() closed = closed + 1 end }
        local refused = { key = true, results = { { id = "answers", label = "Answers", ok = false, key = true,
            detail = "auth failed (HTTP 401) - check the API key" } } }
        local function failed(provider, report)
            clear()
            ModelPage.tested(p, provider, "m1", report, opts)
            return ui:top().title .. " | " .. table.concat(ui:texts(), " | ")
        end
        eq(failed("groq", refused), "m1 at Groq did not answer:\nauth failed (HTTP 401) - check the API key | Change Key… | Try Again | Cancel")
        -- its key: the box says nothing itself, a saved key is tried at once, Cancel leads back here
        ui:tap("Change Key…")
        eq(#ui.stack, 0, "the message makes room")
        local asked = p.asked[#p.asked]
        eq(asked[1] .. " " .. asked[2] .. " " .. asked[3], "showApiKeyDialog groq Groq")
        ok(asked[4] == false and asked[6] == false and asked[8] == true, "a key it needs, put in the place of the other, without a notice")
        asked[5]()
        asked = p.asked[#p.asked]
        eq(asked[1] .. " " .. asked[2] .. " " .. asked[3], "testModel groq m1")
        ok(asked[4] == opts, "as it was started")
        p.asked[#p.asked - 1][7]()
        ok(ui:has("Change Key…"), "Cancel in the box: this message again")
        eq(closed, 0)
        ui:tap("Try Again")
        eq(p.asked[#p.asked][1], "testModel")
        failed("groq", refused)
        ui:tap("Cancel")
        eq(#ui.stack .. " " .. closed, "0 1", "the window it was started from is back")
        failed("groq", refused)
        ui:tapOutside()
        eq(closed, 2, "a tap beside it does the same")
        -- a server that was sent no key and wants one
        local wants_one = { results = refused.results }
        eq(failed("custom_lab", wants_one), "m1 at Home did not answer:\nauth failed (HTTP 401) - check the API key | Add Key… | Try Again | Cancel")
        ui:tap("Add Key…")
        eq(p.asked[#p.asked][4], true, "it may do without one")
        -- anything else: a key is worth a look only where one was sent
        local gone = { results = { { id = "answers", label = "Answers", ok = false, detail = "connection refused" } } }
        eq(failed("custom_lab", gone), "m1 at Home did not answer:\nconnection refused | Try Again | Cancel")
        gone.key = true
        eq(failed("custom_lab", gone), "m1 at Home did not answer:\nconnection refused | Change Key… | Try Again | Cancel")
        for _idx, provider in ipairs({ "ollama", "openai_codex" }) do
            ok(failed(provider, refused):find("Key…", 1, true) == nil, provider .. " has no key to change")
        end
    end)
end)

-- everything replaced goes back: one Lua process runs the whole suite
UIManager.scheduleIn = kept_in
ui:restore()
for name in pairs(package.loaded) do
    if type(name) == "string" and name:find("^koassistant%.") then package.loaded[name] = nil end
end
for name, module in pairs(kept_modules) do package.loaded[name] = module end
package.loaded["device"] = kept_device

return TestRunner:summary()
