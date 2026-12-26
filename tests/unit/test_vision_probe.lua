--[[
The measurement of which models read a picture (B085), without a request:

- tests/lib/vision_probe.lua: the drawn word is a real PNG that holds what it
  says; an answer that did not see it is told from one that did; a page's text
  and the facts asked for are judged
- tests/model_audit.lua --vision: what a provider's list states, the verdicts
  and what they say of the plugin's table, the price before a run, and both runs
  of one worker through the real request builders against a made-up provider

Run: lua tests/unit/test_vision_probe.lua  (or lua tests/run_tests.lua --unit)
]]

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

local json = require("json")
local ModelAudit = require("model_audit")
local ModelConstraints = require("koassistant.request.model_constraints")
local ModelOverrides = require("koassistant.request.model_overrides")
local ModelLists = require("koassistant.request.model_lists")
local VisionProbe = require("vision_probe")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  The picture probe (B085)")
print(string.rep("=", 50))

local saved_user, saved_derived = ModelOverrides._user, ModelOverrides._derived
ModelOverrides._setUserForTests(false)
ModelOverrides._setDerivedForTests(false)

-- ── The drawn word ──────────────────────────────────────────────────────────

print("  [the drawn word]")

local function u32(s, i)
    local a, b, c, d = s:byte(i, i + 3)
    return ((a * 256 + b) * 256 + c) * 256 + d
end

-- The grey rows of a stored PNG, read back by hand
local function rowsOf(png)
    TestRunner:assertEqual(png:sub(1, 8), "\137PNG\r\n\26\n", "a PNG")
    local w, h = u32(png, 17), u32(png, 21)
    local i, raw = 9, {}
    while i <= #png do
        local n, kind = u32(png, i), png:sub(i + 4, i + 7)
        TestRunner:assertEqual(u32(png, i + 8 + n), VisionProbe._crc32(png:sub(i + 4, i + 7 + n)), kind .. " its sum")
        if kind == "IDAT" then
            local z, at = png:sub(i + 8, i + 7 + n), 3
            repeat
                local last = z:byte(at)
                local size = z:byte(at + 1) + z:byte(at + 2) * 256
                raw[#raw + 1] = z:sub(at + 5, at + 4 + size)
                at = at + 5 + size
            until last == 1
        end
        i = i + 12 + n
    end
    raw = table.concat(raw)
    TestRunner:assertEqual(#raw, h * (w + 1), "every row")
    local rows = {}
    for y = 1, h do rows[y] = raw:sub((y - 1) * (w + 1) + 2, y * (w + 1)) end
    return rows, w, h
end

TestRunner:test("the sums are the standard ones", function()
    TestRunner:assertEqual(VisionProbe._crc32("123456789"), 0xCBF43926, "CRC-32")
    TestRunner:assertEqual(VisionProbe._adler32("Wikipedia"), 0x11E60398, "Adler-32")
end)

TestRunner:test("the picture is a PNG with the letters in it, large enough for every provider", function()
    local png, w, h = VisionProbe.draw("HE 47", 6)
    local rows, pw, ph = rowsOf(png)
    TestRunner:assertEqual(pw .. "x" .. ph, w .. "x" .. h, "the size it says")
    local real_w, real_h = ModelAudit.imageDimensions(png)
    TestRunner:assertEqual(real_w .. "x" .. real_h, w .. "x" .. h, "and the one a reader finds")
    TestRunner:assertTrue(w >= 8 and h >= 8 and w * h >= 512, "xAI refuses a smaller one")
    -- the H, dot by dot (24 pixels of margin, dots of 6)
    local seen = {}
    for row = 0, 6 do
        local line = ""
        for x = 0, 4 do
            line = line .. (rows[24 + row * 6 + 3]:byte(24 + x * 6 + 3) == 0 and "#" or ".")
        end
        seen[#seen + 1] = line
    end
    TestRunner:assertEqual(table.concat(seen, " "), "#...# #...# #...# ##### #...# #...# #...#", "an H")
    TestRunner:assertEqual(rows[1], string.rep("\255", w), "a white margin")
    -- longer than one stored block
    rowsOf((VisionProbe.draw("KAMEX 4739", 12)))
end)

TestRunner:test("a new word every time, of letters no one confuses", function()
    local n = 0
    local word, number = VisionProbe.newWord(function(max) n = n + 1; return (n - 1) % max + 1 end)
    TestRunner:assertEqual(word .. " " .. number, "FEKAN 3467", "from the numbers drawn")
    for _i = 1, 50 do
        word, number = VisionProbe.newWord()
        TestRunner:assertTrue(word:match("^[FHKMNPRTX][AEU][FHKMNPRTX][AEU][FHKMNPRTX]$") ~= nil, word)
        TestRunner:assertTrue(number:match("^[34679][34679][34679][34679]$") ~= nil, number)
        VisionProbe.draw(word .. " " .. number, 1)  -- every letter can be drawn
    end
end)

TestRunner:test("seen: the word or the number, or both with a letter or two wrong", function()
    local function seen(answer) return VisionProbe.seen(answer, "KAMEX", "4739") end
    for _idx, answer in ipairs({ "KAMEX 4739", "The picture says: **Kamex, 4739**.", "KAMEK 4739", "KAMEX 4139",
            "K A M E X", "HAMEX 4789" }) do
        TestRunner:assertTrue(seen(answer), answer)
    end
    for _idx, answer in ipairs({ "I can't see any picture. Please attach it.", "HELLO 1234", "", "4", "KAMAX",
            "The word is LANTERN and the number is 42." }) do
        TestRunner:assertFalse(seen(answer), answer)
    end
    TestRunner:assertFalse((seen(nil)), "no answer")
    TestRunner:assertEqual(select(2, seen("KAMEX 4739")), true, "both right")
    TestRunner:assertEqual(select(2, seen("KAMEK 4739")), false, "not both")
end)

-- ── The judge ───────────────────────────────────────────────────────────────

print("  [the judge]")

TestRunner:test("a page's text: line ends, quotes, Markdown and the order of marks are no faults", function()
    local case = { expect = "He said “no” — and the lantern keeper went on.¹" }
    local right, note = VisionProbe.judge(case, "He said \"no\" - and the **lantern\nkeeper** went on.<sup>1</sup>")
    TestRunner:assertEqual(right, 1, note)
    right = VisionProbe.judge({ expect = "the harbour" }, "the har-\nbour")
    TestRunner:assertEqual(right, 1, "a word cut at a line's end")
    right, note = VisionProbe.judge({ expect = "0123456789" }, "01234X6789")
    TestRunner:assertEqual(string.format("%.2f", right), "0.90", "one letter of ten")
    TestRunner:assertEqual(note, "10.0% of the letters wrong", "in words")
    TestRunner:assertEqual(VisionProbe.judge(case, nil), 0, "no answer")
    TestRunner:assertEqual(VisionProbe.judge({ expect = "ab" }, string.rep("x", 90)), 0, "never below nothing")
    -- seen + shadda + fatha against seen + fatha + shadda; then without any marks
    local arabic = { expect = "\216\179\217\145\217\142" .. "\216\177\217\143" }
    right, note = VisionProbe.judge(arabic, "\216\179\217\142\217\145" .. "\216\177\217\143")
    TestRunner:assertEqual(right, 1, "the marks in either order: " .. note)
    right, note = VisionProbe.judge(arabic, "\216\179\216\177")
    TestRunner:assertEqual(string.format("%.1f", right), "0.4", "the marks missing")
    TestRunner:assertEqual(note, "60.0% of the letters wrong, 0.0% without the marks", "and that they alone are wrong")
    right, note = VisionProbe.judge({ expect = "x \\leftarrow h(t)" }, "x \\leftarrow h\\left(t\\right)")
    TestRunner:assertEqual(right, 1, "a formula's brackets in either writing: " .. note)
end)

TestRunner:test("facts: each one present in any of its spellings", function()
    local case = { facts = { "905", { "3.9", "3,9" }, "\\sqrt{g d}" } }
    TestRunner:assertEqual(VisionProbe.judge(case, "Third week: 3,9 m and 905 baskets; $v = \\sqrt{gd}$"), 1, "all")
    local right, note = VisionProbe.judge(case, "Third week: 3,9 m and 950 baskets")
    TestRunner:assertEqual(string.format("%.2f", right), "0.33", "one of three")
    TestRunner:assertEqual(note, "lacks 905; \\sqrt{g d}", "which ones")
end)

-- ── The lists and the verdicts ──────────────────────────────────────────────

print("  [the lists and the verdicts]")

TestRunner:test("what each provider's list states about pictures", function()
    local expect = {
        { "anthropic", { capabilities = { image_input = { supported = true } } }, true },
        { "anthropic", { capabilities = {} }, nil },
        { "openrouter", { architecture = { input_modalities = { "text", "image" } } }, true },
        { "openrouter", { architecture = { input_modalities = { "text" } } }, false },
        { "openrouter", {}, nil },
        { "opencode", { type = "chat", modalities = { input = { "text", "image" } } }, true },
        { "opencode_go", { type = "chat", modalities = { input = { "text" } } }, false },
        { "opencode", { type = "embedding", modalities = { input = { "text" } } }, nil },
        { "cohere", { features = { "tools", "vision" } }, true },
        { "cohere", { features = { "tools" } }, false },
        { "deepseek", { input_modalities = { "text", "image" } }, true },
        { "groq", { input_modalities = { "text" } }, false },
        { "kimi", { supports_image_in = true }, true },
        { "fireworks", { supports_chat = true, supports_image_input = false }, false },
        { "mistral", { capabilities = { vision = true } }, true },
        { "openai", { id = "gpt-6-luna" }, nil },
    }
    for _idx, row in ipairs(expect) do
        TestRunner:assertEqual(ModelAudit.statedPictures(row[1], row[2]), row[3], row[1] .. " " .. json.encode(row[2]))
    end
    TestRunner:assertEqual(ModelAudit.statedPictures("anthropic", nil), nil, "no entry")
end)

TestRunner:test("a list against the table: right, wrong, and no answer here", function()
    local function entry(reads) return { architecture = { input_modalities = reads and { "text", "image" } or { "text" } } } end
    local d = ModelAudit.pictureDrift("openrouter", {
        ["anthropic/claude-haiku-5.5"] = entry(true),
        ["z-ai/glm-5.3"] = entry(true),
        ["newlab/one"] = entry(false),
        ["newlab/two"] = entry(true),
        ["newlab/silent"] = {},
    }, { "anthropic/claude-haiku-5.5", "newlab/two" })
    TestRunner:assertEqual(d.stated, 4, "stated")
    TestRunner:assertEqual(d.right, 1, "as the table says")
    TestRunner:assertEqual(#d.wrong == 1 and d.wrong[1].id, "z-ai/glm-5.3", "wrong")
    TestRunner:assertEqual(#d.unknown == 1 and d.unknown[1].id, "newlab/one", "no answer, not listed")
    TestRunner:assertEqual(#d.listed_unknown == 1 and d.listed_unknown[1].id, "newlab/two", "no answer, listed")
    -- a list a picture has disproved is no fault of the table; the same word of another provider is
    local text_alone = { supports_chat = true, supports_image_input = false }
    d = ModelAudit.pictureDrift("fireworks", { ["accounts/fireworks/models/minimax-m3"] = text_alone,
        ["accounts/fireworks/models/kimi-k3"] = text_alone }, {})
    TestRunner:assertEqual(d.right, 1, "disproved")
    TestRunner:assertEqual(#d.wrong == 1 and d.wrong[1].id, "accounts/fireworks/models/kimi-k3", "said again")
end)

TestRunner:test("a reply is graded, and says what it means for the table", function()
    local function grade(code, err, answer, seen, plan)
        return ModelAudit.visionVerdict(code, err, answer, seen, "lab", "x-1", plan)
    end
    TestRunner:assertEqual(grade(200, nil, "KAMEX 4739", true), "reads")
    TestRunner:assertEqual(grade(200, nil, "I see no picture.", false), "unseen")
    TestRunner:assertEqual(grade(200, nil, nil, false), "empty")
    TestRunner:assertEqual(grade(404, "No endpoints found that support image input"), "refused")
    TestRunner:assertEqual(grade(404, "The model x-1 does not exist"), "model")
    TestRunner:assertEqual(grade(401, "Invalid API key"), "key")
    TestRunner:assertEqual(grade(429, "slow down", nil, false, "x-ratelimit-limit-req-minute"), "plan")
    TestRunner:assertEqual(grade(400, "Something about the request"), "error")
    local expect = { { "reads", true, "right" }, { "reads", false, "wrong" }, { "reads", nil, "new" },
        { "refused", false, "right" }, { "refused", true, "wrong" }, { "unseen", true, "wrong" },
        { "unseen", nil, "new" }, { "empty", true, nil }, { "credits", nil, nil }, { "error", true, nil } }
    for _idx, row in ipairs(expect) do
        TestRunner:assertEqual(ModelAudit.visionAgainst(row[1], row[2]), row[3], row[1] .. " " .. tostring(row[2]))
    end
end)

TestRunner:test("the price of a run, before it", function()
    local catalog = { ["anthropic/claude-haiku-5.5"] = { pricing = { prompt = "0.000001", completion = "0.000005" } } }
    local jobs = {
        { provider = "anthropic", model = "claude-haiku-5-5", tin = 1000, tin_most = 2000, tout = 100, tout_most = 1000 },
        { provider = "lab", model = "nobody-prices-this", tin = 1000, tin_most = 1000, tout = 0, tout_most = 0 },
        { provider = "lab", model = "nobody-prices-this", tin = 1000, tin_most = 1000, tout = 0, tout_most = 0 },
    }
    local price = ModelAudit.visionPrice(jobs, catalog)
    TestRunner:assertEqual(price.requests, 3, "requests")
    TestRunner:assertEqual(string.format("%.6f", price.by.anthropic.about), "0.001500", "likely")
    TestRunner:assertEqual(string.format("%.6f", price.by.anthropic.most), "0.007000", "at most")
    TestRunner:assertEqual(string.format("%.6f", price.about), "0.007500", "an unpriced model at a standard one's price")
    TestRunner:assertEqual(price.unpriced, 1, "one model without a price")
    -- every listed model of the providers with a key; never Ollama or the Subscription
    local all = ModelAudit.visionJobs({ "anthropic", "ollama", "openai_codex", "groq" }, function(p) return p ~= "groq" end)
    TestRunner:assertEqual(#all, #ModelLists.anthropic, "Anthropic's list alone")
    -- the models named, whatever providers stand beside them, and none without a key
    local named = ModelAudit.visionJobs({ "anthropic" }, function(p) return p ~= "groq" end,
        { { provider = "openrouter", model = "lab/one" }, { provider = "groq", model = "x" },
            { provider = "openrouter", model = "lab/two" } })
    TestRunner:assertEqual(#named, 2, "these alone")
    TestRunner:assertEqual(named[1].provider .. " " .. named[1].model, "openrouter lab/one", "in their order")
    TestRunner:assertEqual(named[2].model, "lab/two", "both of one provider")
end)

-- ── One worker's run ────────────────────────────────────────────────────────

print("  [one worker's run]")

-- A provider that is made up: `reply(body, picture)` gives the status and the answer
local function withProvider(reply, fn)
    local https, ltn12 = require("ssl.https"), require("ltn12")
    local saved = { request = https.request, sink = ltn12.sink.table, source = ltn12.source and ltn12.source.string,
        mime = package.loaded["mime"], socket = package.loaded["socket"], print = print }
    local lines, sent = {}, {}
    package.loaded["mime"] = { b64 = function(data) return "b64" .. #data end }
    ltn12.sink.table = function(t) return function(chunk) if chunk then t[#t + 1] = chunk end return 1 end, t end
    ltn12.source = ltn12.source or {}
    ltn12.source.string = function(s) return s end
    package.loaded["socket"] = setmetatable({ gettime = function() return 0 end }, { __index = saved.socket })
    https.request = function(request)
        local body = json.decode(request.source)
        sent[#sent + 1] = { url = request.url, body = body, raw = request.source, headers = request.headers }
        local code, answer = reply(body, #sent)
        request.sink(json.encode(answer))
        return 1, code, {}
    end
    print = function(...) lines[#lines + 1] = table.concat({ ... }, "\t") end  -- luacheck: ignore
    local ok, err = pcall(fn, sent, lines)
    print = saved.print  -- luacheck: ignore
    https.request, ltn12.sink.table, ltn12.source.string = saved.request, saved.sink, saved.source
    package.loaded["mime"], package.loaded["socket"] = saved.mime, saved.socket
    if not ok then error(err, 0) end
end

TestRunner:test("the words: each model through its provider's own builder, whatever the table says", function()
    local drawn = {}
    local draw = VisionProbe.draw
    VisionProbe.draw = function(text, dot) drawn[#drawn + 1] = text; return draw(text, dot) end
    local ok, err = pcall(withProvider, function(_body, n)
        if n == 1 then return 200, { choices = { { message = { content = drawn[1] } } }, usage = { prompt_tokens = 300, completion_tokens = 9 } } end
        if n == 2 then return 400, { error = { message = "This model doesn't support the image field. Remove image and try again." } } end
        return 200, { choices = { { message = { content = "I cannot see a picture." } } } }
    end, function(sent)
        local rows = ModelAudit._visionWords("groq", { "openai/gpt-oss-120b", "qwen/qwen3.8-27b", "lab/new" }, "key")
        TestRunner:assertEqual(#rows, 3, "a row each")
        TestRunner:assertEqual(rows[1].verdict .. "/" .. rows[1].against, "reads/wrong", "the table said text alone")
        TestRunner:assertEqual(rows[1].tin, 300, "its tokens")
        TestRunner:assertEqual(rows[2].verdict .. "/" .. rows[2].against, "refused/wrong", "the table said it reads")
        TestRunner:assertEqual(rows[3].verdict .. "/" .. rows[3].against, "unseen/new", "nobody had said")
        for i, request in ipairs(sent) do
            local content = request.body.messages[#request.body.messages].content
            TestRunner:assertEqual(type(content), "table", i .. ": the picture goes out, the table's no set aside")
            TestRunner:assertTrue(content[2].image_url.url:match("^data:image/png;base64,b64%d+$") ~= nil, i .. ": with its data")
            TestRunner:assertEqual(request.headers["Content-Length"], tostring(#request.raw), i .. ": and its length")
            TestRunner:assertTrue(request.body.max_tokens == 1024 or request.body.max_completion_tokens == 1024,
                i .. ": a bounded answer")
        end
        TestRunner:assertTrue(drawn[1] ~= drawn[2] and drawn[2] ~= drawn[3], "a new word each time")
    end)
    -- an answer without words says what came instead
    if ok then
        ok, err = pcall(withProvider, function()
            return 200, { choices = { { message = { content = { { type = "odd", value = "x" } } } } } }
        end, function()
            local rows = ModelAudit._visionWords("groq", { "lab/new" }, "key")
            TestRunner:assertEqual(rows[1].verdict, "empty", "no words")
            TestRunner:assertTrue(rows[1].err:find('no text in the answer: ', 1, true) == 1
                and rows[1].err:find('"odd"', 1, true) ~= nil, "and what came: " .. tostring(rows[1].err))
        end)
    end
    VisionProbe.draw = draw
    if not ok then error(err, 0) end
    TestRunner:assertEqual(ModelConstraints.readsPictures("groq", "openai/gpt-oss-120b"), false, "the table is as it was")
end)

TestRunner:test("where the answers are kept is known before anything is sent", function()
    local dir = string.format("%s/koa_vision_out_%d_%d", os.getenv("TMPDIR") or "/tmp", os.time(), math.random(1, 1e9))
    local file, path = ModelAudit.answersFile(dir, "pages")
    TestRunner:assertEqual(file, nil, "a folder that is not there: the run stops")
    TestRunner:assertEqual(path, dir .. "/koassistant_vision_pages.json", "and names the file")
    os.execute('mkdir -p "' .. dir .. '"')
    file, path = ModelAudit.answersFile(dir .. "/", "pages")
    TestRunner:assertTrue(file ~= nil, "a folder that is there")
    if file then file:close() end
    os.remove(path)
    os.remove(dir)
end)

TestRunner:test("the pages: every picture of the folder, judged", function()
    local dir = string.format("%s/koa_vision_probe_%d_%d", os.getenv("TMPDIR") or "/tmp", os.time(), math.random(1, 1e9))
    os.execute('mkdir -p "' .. dir .. '"')
    for _idx, name in ipairs({ "a.png", "b.png" }) do
        local f = assert(io.open(dir .. "/" .. name, "wb"))
        f:write((VisionProbe.draw("KAMEX")))
        f:close()
    end
    local cases = {
        { id = "table", ask = "Which week has the most boats?", facts = { "third", "64" },
            pictures = { { size = "small", file = "a.png" }, { size = "large", file = "b.png" } } },
        { id = "both", ask = "What do they show?", facts = { "week" }, most = 700,
            pictures = { { size = "two", file = "a.png", also = "b.png" } } },
    }
    local ok, err = pcall(withProvider, function(_body, n)
        return 200, { content = { { type = "text", text = n == 1 and "The third week, with 64." or "The first week." } },
            usage = { input_tokens = 500, output_tokens = 20 }, stop_reason = "end_turn" }
    end, function(sent)
        local rows = ModelAudit._visionPages("anthropic", "claude-haiku-5-5", "key", dir, cases)
        TestRunner:assertEqual(#rows, 3, "a row for each picture")
        TestRunner:assertEqual(rows[1].size, "small", "in the folder's order")
        TestRunner:assertEqual(rows[1].right, 1, "every fact")
        TestRunner:assertEqual(rows[2].size, "large", "in the folder's order")
        TestRunner:assertEqual(rows[2].right, 0, "none")
        TestRunner:assertEqual(rows[2].note, "lacks third; 64", "which")
        TestRunner:assertEqual(sent[1].body.messages[1].content[1].type, "image", "Anthropic's own shape")
        TestRunner:assertEqual(sent[1].body.messages[1].content[2].text, cases[1].ask, "and the question")
        -- a second file goes in the same message, and a case can bound its answer
        local both = sent[3].body.messages[1].content
        TestRunner:assertEqual(both[1].type .. " " .. both[2].type .. " " .. both[3].text, "image image " .. cases[2].ask,
            "two pictures, then the question")
        TestRunner:assertEqual(rows[3].bytes, rows[1].bytes + rows[2].bytes, "both counted")
        TestRunner:assertEqual(sent[3].body.max_tokens, 700, "the case's own answer size")
        TestRunner:assertTrue(sent[1].body.max_tokens > 700, "the others keep the run's")
    end)
    os.remove(dir .. "/a.png")
    os.remove(dir .. "/b.png")
    os.remove(dir)
    if not ok then error(err, 0) end
end)

TestRunner:test("a worker's spend joins the run's", function()
    local tally = {}
    ModelAudit.tallyAdd(tally, "groq", "a", 10, 1)
    ModelAudit.tallyMerge(tally, {
        groq = { requests = 2, input = 5, output = 6, searches = 0, models = { a = { input = 5, output = 6 } } },
        zai = { requests = 1, input = 7, output = 8, searches = 0, models = { b = { input = 7, output = 8 } } },
    })
    TestRunner:assertEqual(tally.groq.requests, 3, "requests")
    TestRunner:assertEqual(tally.groq.models.a.input, 15, "tokens of the same model")
    TestRunner:assertEqual(tally.zai.output, 8, "another provider")
end)

ModelOverrides._setUserForTests(saved_user)
ModelOverrides._setDerivedForTests(saved_derived)

return TestRunner:summary()
