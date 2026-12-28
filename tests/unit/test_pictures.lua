--[[
A picture that goes with a message (B085), from the message to the wire.

- the store: a record travels, the data stays (koassistant/request/pictures.lua)
- every built-in provider's handler puts the picture into its request in that
  provider's own shape, as a marker; a request without a picture is unchanged
- the last step puts the data in place of the marker, in both senders, and a
  body printed, decoded and encoded again on the way still gets it
- a picture that is gone, or a model known to read none, leaves a line of text
- which models read pictures (ModelConstraints.readsPictures): the layers, the
  table of names, and every model the plugin lists has an answer
- a provider's refusal of a picture is told from every other refusal and kept
- the size sums count a picture, the check for a cut prompt does not
- the model the reader keeps for what is picked from a page, and which runs it does

Run: lua tests/unit/test_pictures.lua  (or lua tests/run_tests.lua --unit)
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
local Pictures = require("koassistant.request.pictures")
local ModelConstraints = require("koassistant.request.model_constraints")
local ModelOverrides = require("koassistant.request.model_overrides")
local ModelLists = require("koassistant.request.model_lists")
local MessageHistory = require("koassistant.request.message_history")
local RateLimits = require("koassistant.request.rate_limits")
local BaseHandler = require("koassistant.api.base")
local Defaults = require("koassistant.api.defaults")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Pictures in a request (B085)")
print(string.rep("=", 50))

local saved_user, saved_derived = ModelOverrides._user, ModelOverrides._derived
ModelOverrides._setUserForTests(false)
ModelOverrides._setDerivedForTests(false)

-- LuaSocket's encoder is not on this Lua: one of our own, the same contract
local saved_mime = package.loaded["mime"]
local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function b64(data)
    local out = {}
    for i = 1, #data, 3 do
        local a, b, c = data:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local function at(shift)
            local k = math.floor(n / shift) % 64
            return ALPHABET:sub(k + 1, k + 1)
        end
        out[#out + 1] = at(262144) .. at(4096) .. (b and at(64) or "=") .. (c and at(1) or "=")
    end
    return table.concat(out)
end
package.loaded["mime"] = { b64 = b64 }

-- Bytes that would be trouble anywhere but in base64: quotes, percent signs,
-- a zero, bytes over 0x7F
local DATA = "\137PNG\r\n\26\n\0\"%1%%\\\255\254 picture data"
local WORDS = "What does the diagram show?"

local function picture(extra)
    local p = { data = DATA, mime = "image/png", w = 640, h = 480, kind = "area", page = 12 }
    for k, v in pairs(extra or {}) do p[k] = v end
    return assert(Pictures.add(p))
end

local function count(text, needle)
    local n, from = 0, 1
    while true do
        local a, b = text:find(needle, from, true)
        if not a then return n end
        n, from = n + 1, b + 1
    end
end

-- ── The store ───────────────────────────────────────────────────────────────

print("  [the store]")

TestRunner:test("a record says what the picture is and holds none of its data", function()
    local record = picture()
    TestRunner:assertEqual(record.mime, "image/png", "format")
    TestRunner:assertEqual(record.w .. "x" .. record.h, "640x480", "pixels")
    TestRunner:assertEqual(record.size, #DATA, "bytes")
    TestRunner:assertEqual(record.kind, "area", "what was picked")
    TestRunner:assertEqual(record.page, 12, "the page")
    for name, value in pairs(record) do
        TestRunner:assertTrue(type(value) == "string" or type(value) == "number", name .. " is a plain value")
        TestRunner:assertTrue(value ~= DATA, name .. " is not the data")
    end
    TestRunner:assertEqual(Pictures.get(record), DATA, "the data is here")
    TestRunner:assertEqual(Pictures.get({ id = "1x2-1" }), nil, "another session's id finds nothing")
    Pictures.drop(record)
    TestRunner:assertFalse(Pictures.has(record), "dropped")
    Pictures.drop(record)  -- twice is fine
end)

-- What a model is told of a pick (B1038, B1040, B1149). The words for a word in its lines
-- are the ones that were measured (docs/vision_plan.md 16.5 and 18.3): they are pinned whole.
local function pickedRecord(o)
    o.id, o.kind = "x", o.kind or "area"
    return o
end

TestRunner:test("a word in its lines: what stands in for it, and the note, as they were measured", function()
    local r = pickedRecord{ unit = "word", words = 1, lines = 1 }
    local stand_in, headword = Pictures.standIn(r)
    TestRunner:assertEqual(stand_in, "[the word in the box in the attached picture]")
    TestRunner:assertEqual(headword, "[that word, as it is printed]")
    TestRunner:assertEqual(Pictures.passageNote(r), "The reader picked a word of the text they are reading. "
        .. "The attached picture shows the lines it stands in, with a box drawn around it. "
        .. "Only what is in the box is the passage this request speaks of. "
        .. "The other lines are its surrounding context: use them only to inform your response, do not quote, translate or explain them. "
        .. "The reader sees the word marked on their own page, so speak of the word itself, never of a box or a picture. "
        .. "If it cannot be read, say so and do not guess.")
    -- a run that writes the word out
    TestRunner:assertEqual(Pictures.passageNote(r, true), "The reader picked a word of the text they are reading. "
        .. "The lines it stands in are attached as a picture, with a box drawn around it, and the word in the box is "
        .. "the passage this request speaks of. Read it as it is drawn: its words, tables, figures and formulas. "
        .. "If something in it cannot be read, say so and do not guess.")
    TestRunner:assertEqual(Pictures.LINES, "[the lines in the attached picture]")
end)

-- Measured on four models, 169 answers: each began so (docs/vision_plan.md 19.3)
TestRunner:test("an answer about a word or a few is asked to begin with them, where nothing else asks it", function()
    local word, few, many = pickedRecord{ unit = "word", words = 1, lines = 1 }, pickedRecord{ words = 3 }, pickedRecord{ words = 6 }
    TestRunner:assertEqual(Pictures.passageNote(word, nil, true), Pictures.passageNote(word)
        .. " Begin your answer with the word exactly as it is printed, in bold, on a line of its own.")
    TestRunner:assertEqual(Pictures.passageNote(few, nil, true), Pictures.passageNote(few)
        .. " Begin your answer with the words exactly as they are printed, in bold, on a line of their own.")
    local Actions = require("koassistant.prompts.actions")
    local function first(record, id) return Pictures.wordsFirst(record, id and Actions.getById(id)) and true or false end
    for _idx, id in ipairs({ "translate", "explain", "quick_explain", "grammar", "wiki" }) do
        TestRunner:assertTrue(first(word, id) and first(few, id), id)
        TestRunner:assertFalse(first(many, id), id .. " on a passage")
        TestRunner:assertFalse(first(pickedRecord{ unit = "formula" }, id), id .. " on a formula")
    end
    -- a dictionary's prompt has the word at its start by itself, Read as Text's answer is the words
    for _idx, id in ipairs({ "quick_define", "dictionary", "deep", "read_as_text" }) do
        TestRunner:assertFalse(first(word, id), id)
    end
    TestRunner:assertFalse(first(word, nil), "a message the reader typed")
    -- (from two lines small models write a line of bold for each, or the first alone)
    local broken = { words = 3, broken = true }
    TestRunner:assertFalse(first(pickedRecord(broken), "translate"), "over the end of a line")
    broken.lines = 2
    TestRunner:assertFalse(first(pickedRecord(broken), "translate"), "in the lines they stand in")
    TestRunner:assertTrue(Pictures.wordsFirst(word, { prompt = "Say it as a child would: {highlighted_text}" }), "the reader's own action")
    TestRunner:assertTrue(Pictures.wordsFirst(word, { template = "x" }), "one with no prompt of its own")
end)

TestRunner:test("and without that line: what a note under those words holds", function()
    local word = { words = 1 }
    TestRunner:assertEqual(Pictures.withoutWords(word, "**horn**\n\ncorne"), "corne")
    TestRunner:assertEqual(Pictures.withoutWords(word, "\n# **horn,**:  \nle cor\n\n**cor** ou corne"), "le cor\n\n**cor** ou corne")
    TestRunner:assertEqual(Pictures.withoutWords(word, "**الشِّبَاكِ**،\nla fenêtre"), "**الشِّبَاكِ**،\nla fenêtre", "more on that line")
    TestRunner:assertEqual(Pictures.withoutWords(word, "**الشِّبَاكِ**\nla fenêtre"), "la fenêtre")
    for _idx, same in ipairs({ "**horn** /hɔːn/, noun\nthe hard stuff", "corne", "**horn**", "**horn**\n\n", "**hor[?]**\nI cannot read it." }) do
        TestRunner:assertEqual(Pictures.withoutWords(word, same), same)
    end
    TestRunner:assertEqual(Pictures.withoutWords({ words = 30 }, "**In short**\nIt is a horn."), "**In short**\nIt is a horn.")
end)

TestRunner:test("each other pick by its name, with a box, with several, and with none", function()
    local function said(o)
        local r = pickedRecord(o)
        local stand_in, headword = Pictures.standIn(r)
        local note = Pictures.passageNote(r)
        local speak = note:match("so (speak of .-), never of a box or a picture%.")
        local reading = Pictures.passageNote(r, true)
        return stand_in .. " | " .. tostring(headword) .. " | " .. note:match("^The reader picked (.-) of the text")
            .. " | " .. note:match("reading%. (.-) this request speaks of%.") .. (speak and " | " .. speak or "")
            .. (reading ~= note and " | " .. reading:match("reading%. (.-) this request speaks of%.") or "")
    end
    for _idx, case in ipairs({
        { { unit = "word", words = 1 }, "[the word in the attached picture] | [that word, as it is printed] | a word"
            .. " | It is attached as a picture, and that picture is the passage" },
        { { words = 3 }, "[the words in the attached picture] | [those words, as they are printed] | a few words"
            .. " | It is attached as a picture, and that picture is the passage" },
        { { words = 3, lines = 1 }, "[the words in the box in the attached picture] | [those words, as they are printed] | a few words"
            .. " | The attached picture shows the lines they stand in, with a box drawn around them. Only what is in the box is the passage"
            .. " | speak of the words themselves"
            .. " | The lines they stand in are attached as a picture, with a box drawn around them, and the words in the box are the passage" },
        { { words = 4, lines = 2 }, "[the words in the boxes in the attached picture] | [those words, as they are printed] | a few words"
            .. " | The attached picture shows the lines they stand in, with a box drawn around each line of them. Only what is in the boxes is the passage"
            .. " | speak of the words themselves"
            .. " | The lines they stand in are attached as a picture, with a box drawn around each line of them, and the words in the boxes are the passage" },
        { { unit = "line", words = 9, lines = 1 }, "[the line in the box in the attached picture] | nil | a line"
            .. " | The attached picture shows the lines it stands in, with a box drawn around it. Only what is in the box is the passage"
            .. " | speak of the line itself"
            .. " | The lines it stands in are attached as a picture, with a box drawn around it, and the line in the box is the passage" },
        { { words = 20, lines = 3 }, "[the passage in the boxes in the attached picture] | nil | a passage"
            .. " | The attached picture shows the lines it stands in, with a box drawn around each line of it. Only what is in the boxes is the passage"
            .. " | speak of the passage itself"
            .. " | The lines it stands in are attached as a picture, with a box drawn around each line of it, and the text in the boxes is the passage" },
        { { unit = "paragraph", words = 60 }, "[the attached picture] | nil | a paragraph"
            .. " | It is attached as a picture, and that picture is the passage" },
        { { unit = "formula" }, "[the attached picture] | nil | a formula"
            .. " | It is attached as a picture, and that picture is the passage" },
        { { unit = "formula", lines = 1 }, "[the formula in the box in the attached picture] | nil | a formula"
            .. " | The lines it stands between are attached as a picture, with a box drawn around it, and the formula in the box is the passage" },
        { { unit = "figure" }, "[the attached picture] | nil | a part of a page"
            .. " | It is attached as a picture, and that picture is the passage" },
        { { kind = "page" }, "[the attached picture] | nil | a whole page"
            .. " | It is attached as a picture, and that picture is the passage" },
    }) do
        TestRunner:assertEqual(said(case[1]), case[2])
    end
    TestRunner:assertEqual(Pictures.what(nil), "a picture")
    TestRunner:assertFalse(Pictures.isFewWords(nil))
    TestRunner:assertFalse(Pictures.isFewWords({ kind = "area" }), "a frame around anything")
    TestRunner:assertTrue(Pictures.isFewWords({ words = Pictures.FEW }))
    TestRunner:assertFalse(Pictures.isFewWords({ words = Pictures.FEW + 1 }))
end)

TestRunner:test("the word a picture shows, as a dictionary's answer writes it", function()
    local word, passage = { words = 1 }, { words = 30 }
    TestRunner:assertEqual(Pictures.headword(word, "**horn** /hɔːn/, noun"), "horn")
    TestRunner:assertEqual(Pictures.headword(word, "\n## **\226\128\156horn\226\128\157**\nnoun"), "horn")
    TestRunner:assertEqual(Pictures.headword(word, "**horn,** noun"), "horn")
    TestRunner:assertEqual(Pictures.headword(word, "**hor[?]** noun"), nil, "half a word is none")
    TestRunner:assertEqual(Pictures.headword(word, "**الشِّبَاكِ** اسم"), "الشِّبَاكِ", "with its marks")
    TestRunner:assertEqual(Pictures.headword(word, "**«الشِّبَاكِ»،** اسم"), "الشِّبَاكِ", "and none of the sentence's")
    TestRunner:assertEqual(Pictures.headword(word, "The word is **horn**."), nil, "an answer that begins otherwise")
    TestRunner:assertEqual(Pictures.headword(word, "**" .. string.rep("x", 200) .. "**"), nil, "a sentence in bold")
    TestRunner:assertEqual(Pictures.headword(word, "**...**"), nil)
    TestRunner:assertEqual(Pictures.headword(word, nil), nil)
    TestRunner:assertEqual(Pictures.headword(passage, "**horn** noun"), nil, "a picture of more than a few words")
    -- all of the picked words, or none
    local two = { words = 2 }
    TestRunner:assertEqual(Pictures.headword(two, "**the horn**\ncorne"), "the horn")
    TestRunner:assertEqual(Pictures.headword(two, "**the**\n**horn**\n\ncorne"), nil, "a line of bold for each")
    TestRunner:assertEqual(Pictures.withoutWords(two, "**the**\n**horn**\n\ncorne"), "**the**\n**horn**\n\ncorne")
    TestRunner:assertEqual(Pictures.headword(word, "**to blow a horn**, phrase"), "to blow a horn", "more than the word is the dictionary's own")
end)

TestRunner:test("what a model wrote out of a picture, as the text of a highlight: the words without its Markdown", function()
    local word, passage, formula = { words = 1 }, { words = 30 }, { unit = "formula" }
    TestRunner:assertEqual(Pictures.asPassage(word, " **horn,**\n"), "horn", "a word as a dictionary takes it")
    TestRunner:assertEqual(Pictures.asPassage(word, "hor[?]"), nil)
    TestRunner:assertEqual(Pictures.asPassage({ words = Pictures.FEW }, "a horn of plenty,"), "a horn of plenty")
    TestRunner:assertEqual(Pictures.asPassage({ words = Pictures.FEW }, "a horn \nof plenty."), "a horn of plenty", "from two lines of the page")
    TestRunner:assertEqual(Pictures.asPassage(passage, "\n## The Horn\n\nIt is **blown** at *dawn*, and\n**twice** at night.\n"),
        "The Horn\n\nIt is blown at dawn, and\ntwice at night.")
    TestRunner:assertEqual(Pictures.asPassage(passage, "It costs 3 * 4 * 5, see [?] and #7."), "It costs 3 * 4 * 5, see [?] and #7.",
        "signs that are the text's own stay, and what could not be read is seen")
    TestRunner:assertEqual(Pictures.asPassage(formula, "$E = mc^2$"), "$E = mc^2$")
    for _i, none in ipairs({ "", " \n ", "****", "[?]", " [?]\n[?] " }) do TestRunner:assertEqual(Pictures.asPassage(passage, none), nil) end
    TestRunner:assertEqual(Pictures.asPassage(passage, nil), nil)
end)

TestRunner:test("the model kept for what is picked from a page: a provider and a model, or none", function()
    local function kept(value)
        local k = Pictures.keptModel({ picture_model = value })
        return k and k.provider .. "/" .. k.model
    end
    TestRunner:assertEqual(kept({ provider = "anthropic", model = "m-small" }), "anthropic/m-small")
    for _i, value in ipairs({ false, true, "m-small", {}, { provider = "anthropic" }, { model = "m-small" },
            { provider = "", model = "m" }, { provider = "anthropic", model = "" } }) do
        TestRunner:assertEqual(kept(value), nil)
    end
    TestRunner:assertEqual(kept(nil), nil, "nothing chosen yet")
    TestRunner:assertEqual(Pictures.keptModel(nil), nil)
end)

TestRunner:test("which runs that model does: the ones about a pick, unless another was picked for the chat or the action", function()
    local KEPT = { provider = "anthropic", model = "m-small" }
    local function run(more, action, picked)
        local features = { picture_model = KEPT, _picture = { record = {} } }
        for k, v in pairs(more or {}) do
            if v == "none" then features[k] = nil else features[k] = v end
        end
        local m = Pictures.modelFor(features, action, picked)
        return m and m.provider .. "/" .. m.model
    end
    TestRunner:assertEqual(run(), "anthropic/m-small", "a typed question")
    TestRunner:assertEqual(run(nil, { id = "explain" }), "anthropic/m-small", "an action")
    TestRunner:assertEqual(run({ picture_model = false }), nil, "none kept")
    TestRunner:assertEqual(run({ _picture = "none" }, { id = "explain" }), nil, "a run about words")
    TestRunner:assertEqual(run({ _picture = "none" }, { id = "explain" }, true), "anthropic/m-small", "a menu that has no run yet")
    TestRunner:assertEqual(run({ _session_model = { provider = "openai", model = "m" } }), nil, "a model picked for this chat")
    TestRunner:assertEqual(run({ _session_model = { follow = true } }), nil, "or the reader's, picked for it")
    TestRunner:assertEqual(run({ _model_override_active = { provider = "openai", model = "m" } }), nil)
    -- an action's own model keeps its action, except one known to read no pictures
    TestRunner:assertEqual(run(nil, { id = "x", provider = "openai", model = "gpt-6.3-astra" }), nil)
    TestRunner:assertEqual(run(nil, { id = "x", provider = "openai", model = "nobody-knows-1" }), nil, "one nobody described too")
    TestRunner:assertEqual(run(nil, { id = "x", provider = "groq", model = "openai/gpt-oss-120b" }), "anthropic/m-small")
end)

TestRunner:test("what is no picture is refused", function()
    local r, err = Pictures.add({ data = "", mime = "image/png" })
    TestRunner:assertEqual(r, nil, "no data")
    TestRunner:assertEqual(err, "empty", "no data")
    r, err = Pictures.add({ data = "x", mime = "image/webp" })
    TestRunner:assertEqual(r, nil, "a format no provider is promised")
    TestRunner:assertEqual(err, "format", "format")
    r, err = Pictures.add({ data = string.rep("x", Pictures.MAX_BYTES + 1), mime = "image/png" })
    TestRunner:assertEqual(r, nil, "over the limit")
    TestRunner:assertEqual(err, "too_large", "too large")
end)

TestRunner:test("the oldest picture goes when the session holds too much, the newest never", function()
    Pictures._reset()
    local saved = Pictures.HELD_BYTES
    Pictures.HELD_BYTES = 100
    local a = picture({ data = string.rep("a", 60) })
    local b = picture({ data = string.rep("b", 30) })
    TestRunner:assertTrue(Pictures.has(a) and Pictures.has(b), "both fit")
    local c = picture({ data = string.rep("c", 40) })
    TestRunner:assertFalse(Pictures.has(a), "the oldest went")
    TestRunner:assertTrue(Pictures.has(b) and Pictures.has(c), "the others stay")
    local big = picture({ data = string.rep("d", 500) })
    TestRunner:assertTrue(Pictures.has(big), "the newest stays, whatever its size")
    TestRunner:assertFalse(Pictures.has(b) or Pictures.has(c), "and the others made room")
    Pictures.HELD_BYTES = saved
    Pictures._reset()
end)

-- ── Every provider's request ────────────────────────────────────────────────

print("  [every provider's request]")

-- Where each provider's format holds the picture of a user message
local function chatShape(body)
    local parts = body.messages[#body.messages].content
    TestRunner:assertEqual(parts[1].type, "text", "the text first")
    TestRunner:assertEqual(parts[1].text, WORDS, "the text")
    TestRunner:assertEqual(parts[2].type, "image_url", "then the picture")
    return parts[2].image_url.url:match("^data:image/png;base64,(.+)$")
end
local function responsesShape(body)
    local parts = body.input[#body.input].content
    TestRunner:assertEqual(parts[1].type, "input_text", "the text first")
    TestRunner:assertEqual(parts[1].text, WORDS, "the text")
    TestRunner:assertEqual(parts[2].type, "input_image", "then the picture")
    -- a plain string here, never the chat format's table
    return parts[2].image_url:match("^data:image/png;base64,(.+)$")
end
local SHAPES = {
    anthropic = function(body)
        local parts = body.messages[1].content
        TestRunner:assertEqual(parts[1].type, "image", "the picture first")
        TestRunner:assertEqual(parts[1].source.type, "base64", "its data in the request")
        TestRunner:assertEqual(parts[1].source.media_type, "image/png", "its format")
        TestRunner:assertEqual(parts[2].type, "text", "then the text")
        TestRunner:assertEqual(parts[2].text, WORDS, "the text")
        return parts[1].source.data
    end,
    gemini = function(body)
        local parts = body.contents[1].parts
        TestRunner:assertEqual(parts[1].inline_data.mime_type, "image/png", "the picture first, its format")
        TestRunner:assertEqual(parts[2].text, WORDS, "then the text")
        return parts[1].inline_data.data
    end,
    bedrock = function(body)
        local parts = body.messages[1].content
        TestRunner:assertEqual(parts[1].image.format, "png", "the picture first, its format")
        TestRunner:assertEqual(parts[2].text, WORDS, "then the text")
        return parts[1].image.source.bytes
    end,
    ollama = function(body)
        local msg = body.messages[#body.messages]
        TestRunner:assertEqual(msg.content, WORDS, "the text stays a string")
        return msg.images[1]
    end,
    openai_codex = responsesShape,
    perplexity = responsesShape,
}

local function makeConfig(provider, model, extra)
    local config = {
        provider = provider, model = model, api_key = "test-key",
        system = { text = "sys" },
        oauth = { chatgpt_account_id = "acc" },
        api_params = { temperature = 0.7, num_ctx = 8192 },
        features = { enable_streaming = false },
    }
    for k, v in pairs(extra or {}) do config[k] = v end
    return config
end

local function sortedProviders()
    local ids = {}
    for provider in pairs(Defaults.ProviderDefaults) do ids[#ids + 1] = provider end
    table.sort(ids)
    return ids
end

local function eachProvider(fn)
    for _idx, provider in ipairs(sortedProviders()) do
        local ok, err = pcall(fn, provider, require("koassistant.api." .. provider))
        if not ok then error(provider .. ": " .. tostring(err), 0) end
    end
end

-- A name nobody knows: it is sent the picture
local MODEL = "sweep/model"

TestRunner:test("each one carries the picture in its own shape", function()
    local record = picture()
    local checked = 0
    eachProvider(function(provider, handler)
        local messages = { { role = "user", content = WORDS, pictures = { record } } }
        local body = handler:buildRequestBody(messages, makeConfig(provider, MODEL)).body
        local where = (SHAPES[provider] or chatShape)(body)
        TestRunner:assertEqual(where, Pictures.marker(record), "a marker where the data belongs")
        local encoded = BaseHandler.encodeBody(body)
        TestRunner:assertEqual(count(encoded, Pictures.marker(record)), 1, "once")
        TestRunner:assertFalse(encoded:find("picture data", 1, true), "no data in the body")
        checked = checked + 1
    end)
    TestRunner:assertTrue(checked >= 25, "the built-in providers: " .. checked)
end)

TestRunner:test("OpenAI and xAI: the Responses route has its own shape", function()
    local record = picture()
    local messages = { { role = "user", content = WORDS, pictures = { record } } }
    for provider, model in pairs({ openai = "gpt-6-luna", xai = "grok-4.6" }) do
        local handler = require("koassistant.api." .. provider)
        local built = handler:buildRequestBody(messages, makeConfig(provider, model, { enable_web_search = true }))
        TestRunner:assertTrue(built.url:find("/responses", 1, true) ~= nil, provider .. " went to Responses")
        TestRunner:assertEqual(responsesShape(built.body), Pictures.marker(record), provider)
        built = handler:buildRequestBody(messages, makeConfig(provider, model, { enable_web_search = false }))
        TestRunner:assertTrue(built.url:find("/chat/completions", 1, true) ~= nil, provider .. " went to chat")
        TestRunner:assertEqual(chatShape(built.body), Pictures.marker(record), provider)
    end
end)

TestRunner:test("a request without a picture is the same as before, byte for byte", function()
    eachProvider(function(provider, handler)
        local function body(message)
            return json.encode(handler:buildRequestBody({ message, { role = "assistant", content = "a" },
                { role = "user", content = "more" } }, makeConfig(provider, MODEL)).body)
        end
        local plain = body({ role = "user", content = WORDS })
        TestRunner:assertEqual(body({ role = "user", content = WORDS, pictures = {} }), plain, "an empty list")
        TestRunner:assertFalse(plain:find("image", 1, true), "nothing about pictures")
    end)
end)

-- The body each handler hands to the sender, streamed and not (Ollama and Cohere
-- build it a second time there, the streaming ones decode and encode it again)
local function sentBody(provider, handler, messages, streaming)
    local own = rawget(handler, "backgroundRequest")
    local sent
    rawset(handler, "backgroundRequest", function(_self, _url, headers, body)
        sent = { body = body, headers = headers }
        return function() end
    end)
    local ok, err = pcall(handler.query, handler, messages,
        makeConfig(provider, MODEL, { features = { enable_streaming = streaming } }))
    rawset(handler, "backgroundRequest", own)
    if not ok then error(err, 0) end
    return sent
end

TestRunner:test("the marker is still there when the body is handed over, streamed and not", function()
    local record = picture()
    eachProvider(function(provider, handler)
        for _idx, streaming in ipairs({ true, false }) do
            -- the Subscription collects a stream by itself when nothing is streamed
            if streaming or provider ~= "openai_codex" then
                local sent = sentBody(provider, handler,
                    { { role = "user", content = WORDS, pictures = { record } } }, streaming)
                TestRunner:assertTrue(sent ~= nil, "a request was made")
                TestRunner:assertEqual(count(sent.body, Pictures.marker(record)), 1,
                    streaming and "streamed" or "not streamed")
            end
        end
    end)
end)

TestRunner:test("a picture that is gone, or that the model does not read, leaves a line", function()
    local gone = picture()
    Pictures.drop(gone)
    local here = picture()
    eachProvider(function(provider, handler)
        local function text(record, model)
            return json.encode(handler:buildRequestBody(
                { { role = "user", content = WORDS, pictures = { record } } }, makeConfig(provider, model)).body)
        end
        local body = text(gone, MODEL)
        TestRunner:assertFalse(Pictures.hasMarker(body), "gone: no marker")
        TestRunner:assertEqual(count(body, "It is no longer available."), 1, "gone: the model is told")
        TestRunner:assertEqual(count(body, WORDS), 1, "gone: the words go out")
        ModelOverrides._setUserForTests({ capabilities = { [provider] = { pictures = { [MODEL] = false } } } })
        local ok, err = pcall(function()
            body = text(here, MODEL)
            TestRunner:assertFalse(Pictures.hasMarker(body), "reads none: no marker")
            TestRunner:assertEqual(count(body, "this model does not read pictures"), 1, "reads none: it is told")
        end)
        ModelOverrides._setUserForTests(false)
        if not ok then error(err, 0) end
    end)
end)

TestRunner:test("two pictures, one of them gone: the other goes out", function()
    local gone, here = picture(), picture({ mime = "image/jpeg" })
    Pictures.drop(gone)
    local parts = Pictures.content({ role = "user", content = WORDS, pictures = { gone, here } },
        "anthropic", "anthropic", "claude-haiku-5-5")
    TestRunner:assertEqual(#parts, 2, "one picture and the text")
    TestRunner:assertEqual(parts[1].source.media_type, "image/jpeg", "the one that is here")
    TestRunner:assertEqual(parts[2].text, WORDS .. "\n\n" .. Pictures.GONE, "and a line for the other")
end)

TestRunner:test("an answer to a tool call and the turns around it keep their shape", function()
    local record = picture()
    local messages = {
        { role = "user", content = WORDS, pictures = { record } },
        { role = "assistant", tool_calls = { { id = "c1", type = "function", ["function"] = { name = "toc", arguments = "{}" } } } },
        { role = "tool", tool_call_id = "c1", content = "chapters" },
    }
    local body = require("koassistant.api.groq"):buildRequestBody(messages, makeConfig("groq", "qwen/qwen3.8-27b")).body
    TestRunner:assertEqual(#body.messages, 4, "the system text and the three turns")
    TestRunner:assertEqual(body.messages[4].content, "chapters", "the tool's answer is a string")
    TestRunner:assertEqual(body.messages[2].content[2].type, "image_url", "the picture on the first turn")
end)

-- ── The last step ───────────────────────────────────────────────────────────

print("  [the last step]")

TestRunner:test("the data goes in where the marker stood, and the length is stated anew", function()
    local record = picture()
    local body = json.encode({ messages = { { role = "user", content = Pictures.content(
        { content = WORDS, pictures = { record } }, "chat", "groq", MODEL) } } })
    -- as a streaming handler does on the way
    local again = json.decode(body)
    again.stream = true
    body = json.encode(again)
    local headers = { ["Content-Type"] = "application/json", ["Content-Length"] = tostring(#body) }
    local out_headers, out = Pictures.outgoing(headers, body)
    TestRunner:assertFalse(Pictures.hasMarker(out), "no marker left")
    TestRunner:assertEqual(out_headers["Content-Length"], tostring(#out), "the real length")
    TestRunner:assertEqual(headers["Content-Length"], tostring(#body), "the caller's headers are untouched")
    TestRunner:assertEqual(out_headers["Content-Type"], "application/json", "the other headers are kept")
    local url = json.decode(out).messages[1].content[2].image_url.url
    TestRunner:assertEqual(url, "data:image/png;base64," .. b64(DATA), "the picture's own data")
end)

TestRunner:test("a body without a picture is sent as it is", function()
    local headers, body = { a = "b" }, '{"messages":[{"role":"user","content":"a koa-word"}]}'
    local h, b = Pictures.outgoing(headers, body)
    TestRunner:assertTrue(h == headers and b == body, "the same table and the same string")
    h, b = Pictures.outgoing(nil, nil)
    TestRunner:assertTrue(h == nil and b == nil, "nothing at all")
end)

TestRunner:test("a picture lost between the body and the wire is an error, never an empty picture", function()
    local record = picture()
    local body = '{"x":"' .. Pictures.marker(record) .. '"}'
    Pictures.drop(record)
    local ok, err = pcall(Pictures.fill, body)
    TestRunner:assertFalse(ok, "refused")
    TestRunner:assertEqual(err, "The picture is no longer available.", "in words")
end)

-- Runs fn with nothing of the network real: `sent` is what a sender handed over
local function withSenders(fn)
    local http, socket = require("socket.http"), require("socket")
    local ltn12, ffi = require("ltn12"), require("ffi")
    local saved = { request = http.request, skip = socket.skip, os = ffi.os,
        sink_file = ltn12.sink.file, source_string = ltn12.source.string,
        connect = BaseHandler.connectSSLInSubprocess, resolve = BaseHandler.resolveForSubprocess }
    local sent = {}
    ltn12.sink.file = function() return function() return 1 end end
    ltn12.source.string = function(s) return s end
    http.request = function(request)
        sent.body, sent.length = request.source, request.headers["Content-Length"]
        return 1, 200, {}, "HTTP/1.1 200 OK"
    end
    socket.skip = function(_n, _one, ...) return ... end
    BaseHandler.resolveForSubprocess = function() return ffi.os == "OSX" and "127.0.0.1" or nil end
    BaseHandler.connectSSLInSubprocess = function()
        local lines = { "HTTP/1.1 200 OK", "" }
        return {
            send = function(_self, text)
                if not sent.length then sent.length = text:match("Content%-Length: (%d+)") else sent.body = text end
            end,
            receive = function() return table.remove(lines, 1), #lines == 0 and "closed" or nil end,
            close = function() end,
        }
    end
    local ok, err = pcall(fn, sent, ffi)
    http.request, socket.skip, ffi.os = saved.request, saved.skip, saved.os
    ltn12.sink.file, ltn12.source.string = saved.sink_file, saved.source_string
    BaseHandler.connectSSLInSubprocess, BaseHandler.resolveForSubprocess = saved.connect, saved.resolve
    if not ok then error(err, 0) end
end

TestRunner:test("both senders put the data in, on a reader and on a Mac", function()
    withSenders(function(sent, ffi)
        local record = picture()
        local body = '{"x":"' .. Pictures.marker(record) .. '"}'
        local want = '{"x":"' .. b64(DATA) .. '"}'
        local headers = { ["Content-Length"] = tostring(#body) }
        for _idx, case in ipairs({
            { "http", nil, "http://127.0.0.1:1/v1" },
            { "https on a Mac", "OSX", "https://127.0.0.1:1/v1" },
        }) do
            ffi.os = case[2]
            for _i, sender in ipairs({ "collecting", "background" }) do
                sent.body, sent.length = nil, nil
                if sender == "collecting" then
                    BaseHandler.fetchInSubprocess(case[3], { method = "POST", body = body, headers = headers,
                        resolved_ip = BaseHandler.resolveForSubprocess(case[3]) })
                else
                    BaseHandler:backgroundRequest(case[3], headers, body)(1, 1)
                end
                local label = sender .. ", " .. case[1]
                TestRunner:assertEqual(sent.body, want, label .. ": the body")
                TestRunner:assertEqual(sent.length, tostring(#want), label .. ": its length")
            end
        end
    end)
end)

-- ── The conversation ────────────────────────────────────────────────────────

print("  [the conversation]")

TestRunner:test("a message keeps its pictures beside its text, and is never without text", function()
    local record = picture()
    local history = MessageHistory:new()
    history:addUserMessage(WORDS, true, { record })
    history:addUserMessage("  ", false, { record })
    history:addUserMessage("plain", false, {})
    history:addUserMessage("plain")
    local messages = history:getMessages()
    TestRunner:assertEqual(messages[1].content, WORDS, "the text")
    TestRunner:assertEqual(messages[1].pictures[1], record, "the picture")
    TestRunner:assertEqual(messages[2].content, Pictures.WORDLESS, "no words: a stand-in")
    TestRunner:assertEqual(messages[3].pictures, nil, "an empty list is no list")
    TestRunner:assertEqual(messages[4].pictures, nil, "nor is nothing")
    TestRunner:assertEqual(#Pictures.ofMessages(messages), 2, "the pictures that would go out")
    -- the shown copy of the first question is left out of a reply, its picture is not
    history:clear()
    history:addUserMessage("[User Question]\n" .. WORDS, true, { record })
    history:addUserMessage(WORDS)
    history:addAssistantMessage("answer")
    history:addUserMessage("and this?")
    local wire = MessageHistory.wireMessages(history:getMessages())
    TestRunner:assertEqual(#wire, 3, "the shown copy is left out")
    TestRunner:assertEqual(wire[1].pictures[1], record, "the picture goes out again with a reply")
    -- a chat read back from its file holds the records, not the data
    local saved = MessageHistory:fromSavedMessages(json.decode(json.encode(history:getMessages())), "m", "id")
    TestRunner:assertEqual(saved:getMessages()[1].pictures[1].id, record.id, "the record is kept with the chat")
    TestRunner:assertEqual(#Pictures.ofMessages(saved:getMessages()), 1, "and finds its data while this session holds it")
end)

TestRunner:test("the size sums count a picture, and give the text alone beside it", function()
    local record = picture({ w = 750, h = 1000 })
    TestRunner:assertEqual(Pictures.tokens(record), 1000, "pixels / 750")
    TestRunner:assertEqual(Pictures.tokens({ w = 9000, h = 9000 }), 5000, "a large picture is made smaller there")
    TestRunner:assertEqual(Pictures.tokens({}), 1500, "a size nobody noted")
    local total, text = RateLimits.promptChars("sys", { { role = "user", content = "hello", pictures = { record } } })
    TestRunner:assertEqual(text, 8, "the text alone")
    TestRunner:assertEqual(total, 8 + 1000 * RateLimits.BYTES_PER_TOKEN, "with the picture")
    TestRunner:assertEqual(RateLimits.estimateTokens(total), 1000 + 3, "as many tokens again")
    -- the router hands the text alone to the check for a cut prompt: a small local
    -- model reads a picture in 256 tokens
    local source = assert(io.open("koassistant/request/gpt_query.lua")):read("*a")
    TestRunner:assertTrue(source:find("local prompt_chars, text_chars = RateLimits.promptChars", 1, true) ~= nil, "both read")
    TestRunner:assertTrue(source:find("prompt_chars = text_chars,", 1, true) ~= nil, "the stream gets the text's")
end)

-- ── Which models read pictures ──────────────────────────────────────────────

print("  [which models read pictures]")

TestRunner:test("by name, wherever the model is served and however it is written", function()
    local expect = {
        { "anthropic", "claude-haiku-5-5", true },
        { "bedrock", "us.anthropic.claude-haiku-4-5-20251001-v1:0", true },
        { "bedrock", "amazon.nova-micro-v1:0", false },
        { "bedrock", "amazon.nova-2-lite-v1:0", true },
        { "bedrock", "deepseek.v3.2", false },
        { "bedrock", "meta.llama3-3-70b-instruct-v1:0", false },
        { "bedrock", "meta.llama4-maverick-17b-instruct-v1:0", true },
        { "deepseek", "deepseek-flash", true },
        { "deepseek", "deepseek-v4-pro", false },
        { "opencode", "deepseek-v4-pro", true },  -- with eyes there, and there alone
        { "opencode_go", "deepseek-v4-pro", false },
        { "nanogpt", "anthropic/claude-sonnet-5.6", false },  -- refused there, and there alone
        { "openrouter", "anthropic/claude-sonnet-5.6", true },
        { "nanogpt", "anthropic/claude-haiku-5.5", true },
        { "nanogpt", "z-ai/glm-5.3-flash", true },
        { "fireworks", "accounts/fireworks/models/deepseek-v4p1-flash", true },
        { "fireworks", "accounts/fireworks/models/glm-5p3", false },
        { "fireworks", "accounts/fireworks/models/glm-5p3-flash", true },
        { "fireworks", "accounts/fireworks/models/minimax-m3", true },
        { "minimax", "MiniMax-M3", true },
        { "together", "deepseek-ai/DeepSeek-V4.1-Flash-1017", true },
        { "openrouter", "deepseek/deepseek-v4-flash-vision-exp", true },
        { "openrouter", "z-ai/glm-5.3:free", false },
        { "groq", "openai/gpt-oss-120b", false },
        { "openai", "gpt-6.3-astra", true },
        { "openai", "gpt-5.3-codex-spark", false },
        { "ollama", "llama3.2:3b", false },
        { "ollama", "llama3.2-vision:11b", true },
        { "ollama", "qwen2.5vl:7b", true },
        { "custom_lab", "llava-v1.6-34b", true },
        { "custom_lab", "Llama-3.3-70B-Instruct-AWQ", false },
    }
    for _idx, row in ipairs(expect) do
        TestRunner:assertEqual(ModelConstraints.readsPictures(row[1], row[2]), row[3], row[1] .. " " .. row[2])
    end
end)

TestRunner:test("a model nobody described is unknown, never declared to read none", function()
    for _idx, id in ipairs({ "glm-5.3v", "glm-6", "deepseek-v5", "gpt-oss2", "minimax-m5", "newlab/brand-new-1",
            "llama3.4", "kimi-k2x", "default" }) do
        TestRunner:assertEqual(ModelConstraints.readsPictures("openrouter", id), nil, id)
    end
    TestRunner:assertEqual(ModelConstraints.readsPictures("openrouter", nil), nil, "no model")
    TestRunner:assertEqual(ModelConstraints.readsPictures("openrouter", ""), nil, "an empty one")
    TestRunner:assertEqual(ModelConstraints.readsPictures(nil, "gemini-4-neon"), true, "no provider: the name")
end)

TestRunner:test("the reader's file, then a lesson, then the provider's list, then the name", function()
    local function reads(id) return ModelConstraints.readsPictures("openrouter", id or "lab/glm-5.3") end
    TestRunner:assertEqual(reads(), false, "the name")
    ModelOverrides._setDerivedForTests({ version = 1, openrouter = { ["lab/glm-5.3"] =
        { fetched = 0, params = {}, stated = { pictures = true } } } })
    TestRunner:assertEqual(reads(), true, "what the provider's list states")
    ModelOverrides._setDerivedForTests({ version = 1, openrouter = { ["lab/glm-5.3"] =
        { fetched = 0, params = {}, stated = { pictures = true }, learned = { pictures = false } } } })
    TestRunner:assertEqual(reads(), false, "what a refusal taught")
    ModelOverrides._setUserForTests({ capabilities = { openrouter = { pictures = { ["lab/glm-5.3"] = true } } } })
    TestRunner:assertEqual(reads(), true, "the reader's own file")
    ModelOverrides._setUserForTests(false)
    -- a listed model keeps the plugin's word over the provider's list, not over a lesson
    ModelOverrides._setDerivedForTests({ version = 1, openrouter = { ["z-ai/glm-5.3"] =
        { fetched = 0, params = {}, stated = { pictures = true } } } })
    TestRunner:assertEqual(reads("z-ai/glm-5.3"), false, "a listed model")
    ModelOverrides._setDerivedForTests({ version = 1, openrouter = { ["z-ai/glm-5.3"] =
        { fetched = 0, params = {}, learned = { pictures = true } } } })
    TestRunner:assertEqual(reads("z-ai/glm-5.3"), true, "the reader said to send it all the same")
    ModelOverrides._setDerivedForTests(false)
end)

TestRunner:test("Ollama's own word about a model on the server", function()
    local function record(params, fetched)
        ModelOverrides._setDerivedForTests({ version = 1, ollama = { ["mine:latest"] =
            { fetched = fetched or 1766400000, params = params } } })
        local answer = ModelConstraints.readsPictures("ollama", "mine:latest")
        ModelOverrides._setDerivedForTests(false)
        return answer
    end
    TestRunner:assertEqual(record({ completion = true, vision = true, tools = true }), true, "it names vision")
    TestRunner:assertEqual(record({ completion = true, tools = true }), false, "it names everything but vision")
    TestRunner:assertEqual(record({ tools = true }), nil, "a record of Test Model says nothing of pictures")
    TestRunner:assertEqual(record({ completion = true }, 0), nil, "nor does one that was never fetched")
end)

TestRunner:test("every model the plugin lists has an answer, but for those named here", function()
    -- Asked of the probe (tests/model_audit.lua --vision); sent the picture until then.
    -- Ollama's names stand for whatever the reader's server holds: it is asked itself.
    local UNKNOWN = {
        ["nvidia/nvidia/nemotron-3.5-bolt-e4b"] = true,
        ["ollama/mistral"] = true,
    }
    local missing, stale, seen = {}, {}, {}
    for _idx, provider in ipairs(ModelLists.getAllProviders()) do
        for _i, id in ipairs(ModelLists[provider] or {}) do
            local key = provider .. "/" .. id
            seen[key] = true
            local known = ModelConstraints.readsPictures(provider, id) ~= nil
            if not known and not UNKNOWN[key] then missing[#missing + 1] = key end
            if known and UNKNOWN[key] then stale[#stale + 1] = key end
        end
    end
    for key in pairs(UNKNOWN) do if not seen[key] then stale[#stale + 1] = key end end
    TestRunner:assertEqual(table.concat(missing, ", "), "", "no answer (add the name to picture_models)")
    TestRunner:assertEqual(table.concat(stale, ", "), "", "no longer unknown, or no longer listed")
end)

TestRunner:test("every provider has a listed model that reads pictures", function()
    for _idx, provider in ipairs(ModelLists.getAllProviders()) do
        local any = false
        for _i, id in ipairs(ModelLists[provider] or {}) do
            if ModelConstraints.readsPictures(provider, id) ~= false then any = true end
        end
        if #(ModelLists[provider] or {}) > 0 then
            TestRunner:assertEqual(any, true, provider)
        end
    end
end)

-- ── A refusal ───────────────────────────────────────────────────────────────

print("  [a refusal]")

local REFUSED = {
    "HTTP 404: No endpoints found that support image input",
    "HTTP 400: Invalid content type. image_url is only supported by certain models.",
    "HTTP 400: Failed to deserialize the JSON body into the target type: messages[1]: unknown variant `image_url`, expected `text` at line 1 column 90",
    "Error: HTTP 400: 'messages.1' : for 'role:user' the following must be satisfied[('messages.1.content' : value must be a string)]",
    "HTTP 400: This model doesn't support the image field. Remove image and try again.",
    "HTTP 422: Image input is not enabled for this model",
    "HTTP 400: model 'command-r7b-12-2024' does not support image input",
    "HTTP 400: This model is missing data required for image input",
    "HTTP 500: image input is not supported - hint: if this is unexpected, you may need to provide the mmproj",
    "HTTP 500: Failed to create new sequence: failed to process inputs: this model is missing data required for image input",
    "HTTP 501: This server does not support multimodal",
    "HTTP 400: At most 0 image(s) may be provided in one request.",
    "HTTP 400: lab/x-1 is not a multimodal model",
    -- (the pilot of 2026-12-23: Z.AI's and Fireworks' own words)
    "HTTP 400: messages.content.type is invalid, allowed values: ['text']",
    "HTTP 400: Invalid image or video input",
}
local OTHER = {
    "HTTP 400: Image dimensions 3x3 are too small. Both width and height must be at least 8 pixels.",
    "HTTP 400: image exceeds 5 MB maximum: 6291456 bytes > 5242880 bytes",
    "HTTP 400: Could not process image",
    "HTTP 400: The image format is not supported: image/tiff",
    "HTTP 400: Invalid image: the data is not a picture",
    "HTTP 500: Invalid image or video input",
    "HTTP 400: tool_choice is invalid, allowed values: ['text']",
    "HTTP 401: Invalid API key. This key cannot access image models.",
    "HTTP 429: You exceeded your current quota for image input",
    "HTTP 500: The image service is not available at the moment. Try again later.",
    "HTTP 500: messages.1.content must be a string",
    "HTTP 503: image input is not supported while the model loads",
    "HTTP 400: Unsupported parameter: 'temperature' is not supported with this model.",
    "HTTP 400: max_tokens is too large: 32768. This model supports at most 16384 completion tokens",
    "Request cancelled by user.",
    "",
}

TestRunner:test("a refused picture is told from every other error", function()
    for _idx, err in ipairs(REFUSED) do
        TestRunner:assertTrue(ModelConstraints.refusesPicture(err, "lab", "x-1"), err)
        TestRunner:assertTrue(ModelConstraints.refusesPicture("lab/x-1: " .. err, "lab", "x-1"), "named: " .. err)
    end
    for _idx, err in ipairs(OTHER) do
        TestRunner:assertFalse(ModelConstraints.refusesPicture(err, "lab", "x-1"), err)
    end
    TestRunner:assertFalse(ModelConstraints.refusesPicture(nil), "no error")
    -- a model whose own name speaks of vision, refused for something else
    TestRunner:assertFalse(ModelConstraints.refusesPicture(
        "lab/llama-3.2-vision: HTTP 400: tools are not supported by llama-3.2-vision", "lab", "llama-3.2-vision"),
        "the model's name is no word of the sentence")
end)

TestRunner:test("it is kept for that model alone, and the error says what to do", function()
    local saved = package.loaded["datastorage"]
    local dir = string.format("%s/koa_pictures_%d_%d", os.getenv("TMPDIR") or "/tmp", os.time(), math.random(1, 1e9))
    os.execute('mkdir -p "' .. dir .. '"')
    package.loaded["datastorage"] = { getSettingsDir = function() return dir end }
    ModelOverrides._setDerivedForTests({ version = 1 })
    local ok, err = pcall(function()
        TestRunner:assertEqual(ModelConstraints.readsPictures("groq", "lab/new-1"), nil, "unknown before")
        local text, refused = ModelConstraints.pictureRefusal(REFUSED[1], "groq", "lab/new-1")
        TestRunner:assertTrue(refused, "a refusal")
        TestRunner:assertTrue(text:find(REFUSED[1], 1, true) == 1, "the provider's own words first")
        TestRunner:assertEqual(count(text, ModelConstraints.HINT_HEADS.picture), 1, "then the tip")
        text = ModelConstraints.pictureRefusal(text, "groq", "lab/new-1")
        TestRunner:assertEqual(count(text, ModelConstraints.HINT_HEADS.picture), 1, "once")
        ModelOverrides._setDerivedForTests(nil)  -- forget: the next read loads the file
        TestRunner:assertEqual(ModelConstraints.readsPictures("groq", "lab/new-1"), false, "kept in its file")
        TestRunner:assertEqual(ModelConstraints.readsPictures("groq", "lab/new-1b"), nil, "for that id alone")
        local other, same = ModelConstraints.pictureRefusal(OTHER[3], "groq", "lab/new-2")
        TestRunner:assertEqual(other, OTHER[3], "another error is handed back as it came")
        TestRunner:assertFalse(same, "and teaches nothing")
        ModelOverrides.recordLearned("groq", "lab/new-1", { pictures = true })
        TestRunner:assertEqual(ModelConstraints.readsPictures("groq", "lab/new-1"), true, "the reader's word replaces it")
        ModelOverrides.forgetLearned("groq", { "lab/new-1" })
        TestRunner:assertEqual(ModelConstraints.readsPictures("groq", "lab/new-1"), nil, "forgotten")
    end)
    os.remove(dir .. "/koassistant_model_caps.lua")
    os.remove(dir)
    package.loaded["datastorage"] = saved
    ModelOverrides._setDerivedForTests(false)
    if not ok then error(err, 0) end
end)

Pictures._reset()
package.loaded["mime"] = saved_mime
ModelOverrides._setUserForTests(saved_user)
ModelOverrides._setDerivedForTests(saved_derived)

return TestRunner:summary()
