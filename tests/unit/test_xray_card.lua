-- Unit tests for koassistant/xray/xray_card.lua pure helpers (firstSentence /
-- sentenceEnd: the entity card's identification line).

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

local XrayCard = require("koassistant.xray.xray_card")

local TestRunner = { passed = 0, failed = 0 }
function TestRunner:suite(name) print(string.format("\n  [%s]", name)) end
function TestRunner:test(name, fn)
    local ok, err = pcall(fn)
    if ok then self.passed = self.passed + 1; print("    ✓ " .. name)
    else self.failed = self.failed + 1; print("    ✗ " .. name); print("      Error: " .. tostring(err)) end
end
function TestRunner:eq(a, b, msg)
    if a ~= b then error(string.format("%s: expected %q, got %q", msg or "eq", tostring(b), tostring(a))) end
end

local fs = XrayCard.firstSentence

TestRunner:suite("firstSentence - plain sentences")
TestRunner:test("cuts at the first real terminator", function()
    TestRunner:eq(fs("Johnny is a boy. He lives in town."), "Johnny is a boy.")
    TestRunner:eq(fs("Who is he? Nobody knows."), "Who is he?")
    TestRunner:eq(fs("Run! Now."), "Run!")
end)
TestRunner:test("single sentence returns whole", function()
    TestRunner:eq(fs("  Just one sentence.  "), "Just one sentence.")
    TestRunner:eq(fs("no terminator at all"), "no terminator at all")
end)
TestRunner:test("empty / non-string", function()
    TestRunner:eq(fs(nil), "")
    TestRunner:eq(fs("   "), "")
end)

TestRunner:suite("firstSentence - abbreviations are not sentence ends")
TestRunner:test("initial chains (the reported H.S. case)", function()
    TestRunner:eq(fs("Johnny met Sally at Valleys H.S. a few years ago. They married."),
        "Johnny met Sally at Valleys H.S. a few years ago.")
    TestRunner:eq(fs("Born in the U.S.A. in 1950. Died later."), "Born in the U.S.A. in 1950.")
end)
TestRunner:test("single initials and titles", function()
    TestRunner:eq(fs("J. R. Ewing owns the ranch. He is rich."), "J. R. Ewing owns the ranch.")
    TestRunner:eq(fs("Mr. Smith teaches. Mrs. Smith paints."), "Mr. Smith teaches.")
    TestRunner:eq(fs("Dr. Who arrives. Then leaves."), "Dr. Who arrives.")
    TestRunner:eq(fs("D.B. Cooper vanished. Never found."), "D.B. Cooper vanished.")
end)
TestRunner:test("lowercase continuation after a period", function()
    TestRunner:eq(fs("Works at Acme Corp. as a clerk. Quiet."), "Works at Acme Corp. as a clerk.")
end)
TestRunner:test("listed abbreviation followed by uppercase still continues", function()
    TestRunner:eq(fs("Loves cats, dogs, etc. Hates rain."), "Loves cats, dogs, etc. Hates rain.")
end)
TestRunner:test("a possessive, an accented word and an ellipsis are no abbreviations (B1075)", function()
    TestRunner:eq(fs("The boat was nobody else's. He sold it."), "The boat was nobody else's.")
    TestRunner:eq(fs("Vive en Le\195\179n. Pinta."), "Vive en Le\195\179n.")
    TestRunner:eq(fs("He waits... and waits. Then he goes."), "He waits... and waits.")
end)
TestRunner:test("? and ! never count as abbreviations", function()
    TestRunner:eq(fs("Mr. who? Nobody."), "Mr. who?")
end)

TestRunner:suite("firstSentence - Arabic marks and cap")
TestRunner:test("Arabic question mark keeps the whole 2-byte mark", function()
    TestRunner:eq(fs("من هو؟ لا أحد."), "من هو؟")
end)
TestRunner:test("220-char cap on a boundary with ellipsis", function()
    local long = string.rep("word ", 60) .. "end"
    local out = fs(long)
    assert(#out <= 224, "capped")
    assert(out:sub(-3) == "…", "ellipsis")
end)

TestRunner:test("the card's sentence is whole up to 400 bytes, a longer one is cut as a text without an end (B1188)", function()
    local function sentence(bytes) return ("Osric " .. string.rep("rows and ", 60)):sub(1, bytes - 5) .. "ends." end
    local function onCard(text)
        return XrayCard._cardContent({ query = "Osric Dunmere", name = "Osric Dunmere", category_key = "characters",
            item = { name = "Osric Dunmere", role = "Supporting", description = text } }).body
    end
    for _idx, bytes in ipairs({ 250, 400 }) do
        TestRunner:eq(onCard(sentence(bytes) .. " He keeps a secret."), sentence(bytes), bytes .. " bytes, whole")
        TestRunner:eq(onCard(sentence(bytes)), sentence(bytes), bytes .. " bytes, the text's only sentence")
    end
    for _idx, text in ipairs({ sentence(401) .. " He keeps a secret.", string.rep("word ", 60) .. "end" }) do
        local cut = onCard(text)
        assert(#cut <= 223 and cut:sub(-3) == "…", "cut (" .. #cut .. ")")
    end
    -- whoever asks for a first sentence elsewhere keeps the cap
    assert(#fs(sentence(250)) <= 223, "the cap for the others")
end)

TestRunner:suite("firstSentence - boundaries that used to render the whole entry (2026-09-07)")
TestRunner:test("non-breaking space after the period still ends the sentence", function()
    TestRunner:eq(fs("He is the captain.\194\160He betrays the crew later."), "He is the captain.",
        "NBSP normalized before the scan")
end)
TestRunner:test("a lowercase name after an ordinary word does not hold the sentence open", function()
    TestRunner:eq(fs("The house was built in 1892. van Gogh later owned it."), "The house was built in 1892.",
        "digits before the period are not an abbreviation")
    TestRunner:eq(fs("She left the village. de Vries stayed behind."), "She left the village.",
        "a long ordinary word before the period is not an abbreviation")
end)
TestRunner:test("a short abbreviation before a lowercase word still holds", function()
    TestRunner:eq(fs("They argued Smith vs. the board for years. Nobody won."),
        "They argued Smith vs. the board for years.", "vs. stays inside the sentence")
end)

TestRunner:suite("firstSentence - CJK (ref #90)")
TestRunner:test("full-width stop ends the sentence without a space", function()
    TestRunner:eq(fs("彼は町の医者だ。妻と二人で暮らす。"), "彼は町の医者だ。")
end)
TestRunner:test("full-width question mark ends the sentence", function()
    TestRunner:eq(fs("誰？知らない。"), "誰？")
end)
TestRunner:test("cap never splits a multibyte character", function()
    local long = string.rep("字", 120)  -- 360 bytes, no spaces, no stops
    local out = fs(long)
    assert(#out <= 224, "capped")
    assert(out:sub(-3) == "…", "ellipsis")
    local body = out:sub(1, -4)
    assert(#body % 3 == 0, "whole 3-byte characters only")
end)

TestRunner:suite("staged ahead card (B269, #120)")
local function aheadHit(query)
    return { source = "ahead", query = query, name = "Osric Dunmere", category_key = "characters",
        category_label = "Character", ahead_progress = 0.5,
        item = { name = "Osric Dunmere", role = "Supporting",
            description = "A ferryman of the marsh. He keeps a secret." } }
end
TestRunner:test("the name stage shows the tapped word and offers the one line, a nickname included", function()
    for _idx, q in ipairs({ "Osric", "the Ferryman" }) do
        local c = XrayCard._cardContent(aheadHit(q))
        TestRunner:eq(c.name, q, "the tapped word is the name line")
        TestRunner:eq(c.body, "", "no description yet")
        TestRunner:eq(c.next_stage, "sentence", "the one line is one tap away for " .. q)
        TestRunner:eq(c.kind, "Character", "the category alone, no role")
        assert(c.warn and c.line and c.line:find("50%", 1, true), "the next-checkpoint warning")
    end
end)
TestRunner:test("the sentence stage adds the role and the first sentence; the next tap is the full entry", function()
    local c = XrayCard._cardContent(aheadHit("the Ferryman"), { stage = "sentence" })
    TestRunner:eq(c.body, "A ferryman of the marsh.", "the first sentence")
    TestRunner:eq(c.kind, "Character (Supporting)", "the role shows at the sentence stage")
    TestRunner:eq(c.next_stage, nil, "the next tap is the full entry")
    TestRunner:eq(c.hint, "Tap for the full entry", "the hint says so")
end)
-- A card that already shows the whole entry said "Tap for the full entry"
-- under it (B868; the maintainer, 2026-12-08: "tap to reveal full shouldn't be
-- there when it is literally the full one"). Its tap opens the entry's page.
TestRunner:test("the hint under a card says where its tap leads: the full entry, or the entry's page when the card shows it all", function()
    local hit = { source = "live", name = "Mira Fenn", category_key = "characters", category_label = "Cast",
        item = { name = "Mira Fenn", role = "Supporting", description = "Rows the ferry. Knows the marsh.", } }
    local short = XrayCard._cardContent(hit, {})
    TestRunner:eq(short.body, "Rows the ferry.", "the first sentence")
    TestRunner:eq(short.hint, "Tap for the full entry", "one sentence shown: the full entry is a tap away")
    local full = XrayCard._cardContent(hit, { card_length = "full" })
    assert(full.body:find("Knows the marsh.", 1, true), "the whole entry: " .. tostring(full.body))
    TestRunner:eq(full.hint, "Tap for the entry's page", "the whole entry shown: the tap leads to its page")
    -- a carried entry and an earlier book's follow the same rule
    for _i, source in ipairs({ "carried", "predecessor" }) do
        local other = { source = source, name = "Mira Fenn", category_key = "characters", source_title = "Vol 1", item = hit.item }
        TestRunner:eq(XrayCard._cardContent(other, {}).hint, "Tap for the full entry", source)
        TestRunner:eq(XrayCard._cardContent(other, { card_length = "full" }).hint, "Tap for the entry's page", source .. ", full")
    end
    -- an upcoming entry stays staged whatever the card's length: its full entry is behind a confirm
    local ahead = XrayCard._cardContent(aheadHit("the Ferryman"), { stage = "sentence", card_length = "full" })
    TestRunner:eq(ahead.hint, "Tap for the full entry", "an upcoming entry's sentence stage")
end)
TestRunner:test("Upcoming Entity Cards set to the first sentence start there, a nickname included", function()
    local c = XrayCard._cardContent(aheadHit("the Ferryman"), { ahead_card = "entry" })
    TestRunner:eq(c.body, "A ferryman of the marsh.", "starts at the sentence stage")
end)

-- What a look ahead can give away is how it all ends. An X-Ray of the whole
-- book, made in one request, is one version at 100%: for a reader near the
-- start "the next checkpoint" was the end of the book, and its first sentence
-- one tap away (B1006; the maintainer, 2026-12-25).
TestRunner:test("from a version far ahead: the name and its category alone, however the card is set, and its tap asks for the entry", function()
    local hit = aheadHit("the Ferryman")
    hit.ahead_progress, hit.far = 1, true
    for label, opts in pairs({ ["as shipped"] = {}, ["the first sentence right away"] = { ahead_card = "entry" },
            ["the whole entry"] = { card_length = "full", ahead_card = "entry" }, ["one step on"] = { stage = "sentence" } }) do
        local c = XrayCard._cardContent(hit, opts)
        TestRunner:eq(c.name .. "/" .. c.kind .. "/" .. c.body .. "/" .. tostring(c.role), "the Ferryman/Character//nil", label)
        TestRunner:eq(c.next_stage, "entry", label .. ": no step between")
        for _idx, text in ipairs({ XrayCard._popupText(c), XrayCard._popupPage(c, {}) }) do
            assert(text:find("(to 100%)", 1, true), label .. ": how far ahead it is from: " .. text)
            assert(text:find("Tap for the full entry", 1, true), label .. ": what a tap does: " .. text)
            assert(not text:find("marsh", 1, true) and not text:find("Supporting", 1, true), label .. ": " .. text)
        end
    end
end)

TestRunner:test("the reveal box and the full entry both open the names list (structural, #120)", function()
    local here = debug.getinfo(1, "S").source:match("@?(.*)")
    local root = here:gsub("/?tests/unit/[^/]+$", "")
    if root == "" then root = "." end
    local f = assert(io.open(root .. "/main.lua", "r"))
    local src = f:read("*all"); f:close()
    local at = assert(src:find('ok_text = _("Reveal")', 1, true), "the ahead confirm")
    local block = src:sub(math.max(1, at - 1800), at + 400)
    assert(block:find('other_buttons = {{{ text = _("Matching…"), callback = function() matching(true) end }}}', 1, true),
        "the box's Matching… row: the tapped name alone (B590)")
    assert(block:find('buttons = {{{ text = _("Matching…"), callback = function() matching(false) end }}}', 1, true),
        "the full entry's Matching… row: every name")
    assert(block:find("showUpcomingNames(h, file, tapped and { tapped = true } or nil)", 1, true),
        "both open the names list, the box's on the tapped name")
end)

-- ---- resolve-order tests (S1, ref #90): real ActionCache under the
-- docsettings shim (test_xray_auto.lua pattern) — the card requires it
-- lazily inside resolve, so the shim installs before the first call.
TestRunner:suite("resolve — carried tier ordering (S1, ref #90)")
local TMP_ROOT = "/tmp/koassistant_xray_card_test_" .. tostring(os.time()) .. "_" .. tostring(math.random(10000))
local SIDECAR_DIR = TMP_ROOT .. "/book.sdr"
os.execute(string.format("mkdir -p %q", SIDECAR_DIR))
package.loaded["koassistant.artifacts.action_cache"] = nil
package.loaded["docsettings"] = nil
package.loaded["util"] = nil
package.loaded["luasettings"] = nil
_G.G_reader_settings = {
    _store = {},
    readSetting = function(self, key, default)
        local v = self._store[key]
        if v == nil then return default end
        return v
    end,
    saveSetting = function(self, key, value) self._store[key] = value end,
    flush = function() end,
}
package.loaded["docsettings"] = {
    getSidecarDir = function(_self, _doc_path, _force) return SIDECAR_DIR end,
    isHashLocationEnabled = function() return false end,
}
package.loaded["util"] = {
    makePath = function(dir) os.execute(string.format("mkdir -p %q", dir)) end,
}
package.loaded["luasettings"] = {
    open = function() return { readSetting = function() return nil end, close = function() end } end,
}
local ActionCache = require("koassistant.artifacts.action_cache")
local DOC = TMP_ROOT .. "/book.epub"

local LIVE_JSON = '{"characters":[{"name":"Tamsin Vael","description":"Keeps the light. Stubborn."}],'
    .. '"__dormant":[{"name":"Orrin Blackwood","category":"characters","description":"Ferry master. Never asks twice.","source":"Vol 2","file":"/b/v2.epub"},'
    .. '{"name":"Vex","aliases":["the grey cat"],"category":"characters","description":"A cat.","source":"Vol 2","file":"/b/v2.epub"}]}'
local RUNG_JSON = '{"characters":[{"name":"Tamsin Vael","description":"Still here."},'
    .. '{"name":"Orrin Blackwood","description":"Arrives inland."},'
    .. '{"name":"Hester Lune","description":"Walks the salt line."}]}'
assert(ActionCache.set(DOC, "xray", LIVE_JSON, 0.4, { model = "m", used_book_text = true }))
assert(ActionCache.setXrayCache(DOC, LIVE_JSON, 0.4, { model = "m", used_book_text = true }))
assert(ActionCache.pushXrayLadderRung(DOC, {
    result = RUNG_JSON, progress_decimal = 0.7, timestamp = 1700000700 }))

TestRunner:test("live beats carried; carried beats ahead; ahead still reachable", function()
    local hit = XrayCard.resolve(DOC, "Tamsin Vael", { position = 0.5 })
    TestRunner:eq(hit and hit.source, "live", "live tier first")
    hit = XrayCard.resolve(DOC, "Orrin Blackwood", { position = 0.5 })
    TestRunner:eq(hit and hit.source, "carried", "stub outranks the built-ahead rung (D1)")
    TestRunner:eq(hit.source_title, "Vol 2", "provenance rides the hit")
    TestRunner:eq(hit.stub_idx, 1, "ledger index rides the hit")
    hit = XrayCard.resolve(DOC, "Hester Lune", { position = 0.5 })
    TestRunner:eq(hit and hit.source, "ahead", "rung-only entity keeps the peek")
end)
TestRunner:test("a version is far ahead when it reaches more than a third of the book past the reader's page (B1006)", function()
    local function far(position) return XrayCard.resolve(DOC, "Hester Lune", { position = position }).far end
    TestRunner:eq(far(0.5), nil, "a fifth of the book")
    TestRunner:eq(far(0.4), nil, "three tenths")
    TestRunner:eq(far(0.3), true, "four tenths")
    TestRunner:eq(XrayCard.resolve(DOC, "Tamsin Vael", { position = 0.1 }).far, nil, "whom the reader's own X-Ray has is never asked for")
end)
TestRunner:test("Q8: include_ahead=false keeps the carried tier, kills the peek", function()
    local hit = XrayCard.resolve(DOC, "the grey cat", { include_ahead = false })
    TestRunner:eq(hit and hit.source, "carried", "alias hit through the ledger")
    TestRunner:eq(hit.name, "Vex", "stub identity, not the tapped alias")
    TestRunner:eq(XrayCard.resolve(DOC, "Hester Lune", { include_ahead = false }), nil,
        "peek stood down")
end)
TestRunner:test("B329: a section hit names its section on the card", function()
    assert(ActionCache.set(DOC, "_xray_section:Ch. 3",
        '{"characters":[{"name":"Mira Fenn","description":"Rows the night ferry. Hums."}]}',
        0.4, { model = "m", used_book_text = true, scope_label = "Ch. 3" }))
    local hit = XrayCard.resolve(DOC, "Mira Fenn", { include_ahead = false })
    TestRunner:eq(hit and hit.source, "section", "section tier")
    TestRunner:eq(hit.section_label, "Ch. 3", "the section's label rides the hit")
    TestRunner:eq(XrayCard._cardContent(hit, {}).line, "From the section X-Ray: Ch. 3", "provenance line")
    hit.also_in = { { title = "Vol 2" } }
    TestRunner:eq(XrayCard._cardContent(hit, {}).line,
        "From the section X-Ray: Ch. 3 \u{00B7} Also in Vol 2's X-Ray", "joined with the group line")
    local live = XrayCard.resolve(DOC, "Tamsin Vael", { include_ahead = false })
    TestRunner:eq(XrayCard._cardContent(live, {}).line, nil, "a live hit has no provenance line")
end)

-- The card of a name that several entries hold showed the first of them, and
-- nothing said that there was another (B012; the maintainer, 2026-08-18: a
-- nickname of two people "always opens the FIRST exact hit"). It shows who can
-- be meant, each in one line, and a tap on one of them opens that one (B1049).
-- Who stands first: test_xray_who.lua; the drawn card: the headless
-- s41_xray_shared_name.
TestRunner:suite("a name several entries hold (B012, B1049)")
local XrayParser = require("koassistant.xray.xray_parser")
local function put(data)
    local text = assert(XrayParser.serialize(data))
    assert(ActionCache.set(DOC, "xray", text, 0.4, { model = "m", used_book_text = true }))
    assert(ActionCache.setXrayCache(DOC, text, 0.4, { model = "m", used_book_text = true }))
end
local function cardOf(words, opts)
    local hit = assert(XrayCard.resolve(DOC, words, opts or { include_ahead = false }), "no card for " .. words)
    return hit, XrayCard._cardContent(hit, {})
end
local OLD = { name = "Old Marsh", aliases = { "the Keeper" }, role = "Lamp keeper", description = "Sat alone with the lamp. Says little." }
local ELIAS = { name = "Elias Marsh", aliases = { "the Keeper" }, role = "Toll keeper", description = "Keeps the toll box." }
local function carried(e, from)
    return { name = e.name, aliases = e.aliases, category = "characters", role = e.role, description = e.description, source = from or "Vol 2" }
end
-- What a card of several says of each: its name, kind, where it is from, text
local function told(c)
    local out = {}
    for i, e in ipairs(c.parts or {}) do
        out[i] = e.name .. " · " .. e.kind .. (e.line and " [" .. e.line .. "]" or "") .. ": " .. e.body
    end
    return table.concat(out, " | ")
end
TestRunner:test("everybody who has the name, a line each, in both styles and in Plain Text", function()
    put({ characters = { OLD, ELIAS } })
    local hit, c = cardOf("the Keeper")
    TestRunner:eq(#hit.choices .. " " .. tostring(hit.one_thing), "2 nil")
    TestRunner:eq(hit.choices[2].name .. "/" .. hit.choices[2].query .. "/" .. hit.choices[2].source, "Elias Marsh/Elias Marsh/live",
        "each is a hit of its own, asked for by its main name")
    TestRunner:eq(told(c), "Old Marsh · Cast (Lamp keeper): Sat alone with the lamp. | Elias Marsh · Cast (Toll keeper): Keeps the toll box.")
    TestRunner:eq(told(XrayCard._cardContent(hit, { card_length = "full" })), told(c), "in short, whatever Card Shows says")
    local small = '<p><span style="font-size:80%; color:#555555">'
    local function part(name, kind, text)
        return '<p style="margin-bottom:0"><strong>' .. name .. "</strong> · " .. kind
            .. '</p><p style="margin-top:0"><span style="font-size:85%">' .. text .. "</span></p>"
    end
    TestRunner:eq(XrayCard._popupPage(c), small .. '"the Keeper" can be one of these. Tap to choose.</span></p>'
        .. part("Old Marsh", "Cast (Lamp keeper)", "Sat alone with the lamp.")
        .. part("Elias Marsh", "Cast (Toll keeper)", "Keeps the toll box."), "the popup")
    TestRunner:eq(XrayCard._popupText(c), '"the Keeper" can be one of these. Tap to choose.\n\n'
        .. "**Old Marsh** · Cast (Lamp keeper)\nSat alone with the lamp.\n\n"
        .. "**Elias Marsh** · Cast (Toll keeper)\nKeeps the toll box.", "its Plain Text view")
    TestRunner:eq((XrayCard._footnotePage(c, {})), '<div class="koa-over">"the Keeper" can be one of these. Tap to choose.</div>'
        .. '<div class="koa-part"><b>Old Marsh</b> · Cast (Lamp keeper)</div><div class="koa-who">Sat alone with the lamp.</div>'
        .. '<div class="koa-part"><b>Elias Marsh</b> · Cast (Toll keeper)</div><div class="koa-who">Keeps the toll box.</div>', "the panel")
    -- a name of one of them alone
    hit, c = cardOf("Elias Marsh")
    TestRunner:eq(hit.choices, nil)
    TestRunner:eq(c.parts, nil)
    TestRunner:eq(c.hint, "Tap for the full entry")
end)
TestRunner:test("what is said of each: a role of a whole line, or else the first sentence, no more than about two small lines", function()
    local role = "Daughter of the old toll keeper, sister of the surveyor and mother of two"
    local words = string.rep("over the hill and ", 20)
    local arabic = string.rep("\216\179\217\132\217\133\217\137 ", 60)
    put({ characters = {
        { name = "Ilse Marsh", aliases = { "the Keeper" }, role = role, description = "Trusts nobody." },
        { name = "Jory Marsh", aliases = { "the Keeper" }, description = "Went " .. words .. "home. Slept." },
        { name = "Omar Marsh", aliases = { "the Keeper" }, description = arabic },
        { name = "Nan Marsh", aliases = { "the Keeper" } },
    } })
    local hit, c = cardOf("the Keeper")
    TestRunner:eq(c.parts[1].kind .. ": " .. c.parts[1].body, "Cast: " .. role)
    local cut = c.parts[2].body
    TestRunner:eq(cut:sub(1, 22) .. " " .. cut:sub(-3), "Went over the hill and …")
    assert(#cut > 120 and #cut <= 143 and ("Went " .. words):find(cut:sub(1, -4) .. " ", 1, true) == 1, "cut at a word: " .. cut)
    local _all, letters = c.parts[3].body:gsub("[^\128-\191]", "")
    assert(letters > 100 and letters <= 141, "letters, not bytes: " .. letters)
    c = XrayCard._cardContent(hit, {}, { shown = 4 })
    TestRunner:eq(told({ parts = { c.parts[4] } }), "Nan Marsh · Cast: ", "somebody of whom nothing is written")
end)
TestRunner:test("three at most, the others counted", function()
    local people = {}
    for i = 1, 6 do people[i] = { name = "King " .. i, aliases = { "the king" }, description = "Rules." } end
    put({ characters = people })
    local hit, c = cardOf("the king")
    TestRunner:eq(#hit.choices, 6)
    TestRunner:eq(#c.parts .. " and " .. c.more, "3 and 3")
    assert(XrayCard._popupPage(c):find('and 3 more…</span></p>$'), XrayCard._popupPage(c))
    assert(XrayCard._popupText(c):find("\n\nand 3 more…$"), XrayCard._popupText(c))
    assert(XrayCard._footnotePage(c, {}):find('<div class="koa%-meta">and 3 more…</div>$'), (XrayCard._footnotePage(c, {})))
end)
TestRunner:test("one thing listed in two categories: its card, the other listing named, and nothing to choose", function()
    put({ characters = { OLD }, locations = { { name = "Salt Road", description = "The low road. It floods." } },
        lexicon = { { term = "salt road", definition = "Any road the sea has been on." } } })
    local hit, c = cardOf("Salt Road")
    TestRunner:eq(tostring(hit.one_thing) .. " " .. #hit.choices, "true 2")
    TestRunner:eq(c.parts, nil)
    TestRunner:eq(XrayCard._popupText(c), "**Salt Road** · World\n\nAlso under Lexicon\n\nThe low road.")
    TestRunner:eq(c.hint, "Tap for the full entry")
    -- two people of the very same name are two, and so are a person and a place with a name of its own
    put({ characters = { { name = "The Warden", description = "Walks the wall at night." }, { name = "The Warden", description = "His brother." } } })
    hit, c = cardOf("the Warden")
    TestRunner:eq(tostring(hit.one_thing) .. " " .. told(c), "nil The Warden · Cast: Walks the wall at night. | The Warden · Cast: His brother.")
    put({ characters = { { name = "Hale", aliases = { "the Warden" }, description = "Is called so in jest." } },
        locations = { { name = "Gatehouse", aliases = { "the Warden" }, description = "Stands in the north wall." } } })
    hit, c = cardOf("the Warden")
    TestRunner:eq(tostring(hit.one_thing) .. " " .. told(c), "nil Hale · Cast: Is called so in jest. | Gatehouse · World: Stands in the north wall.")
end)
TestRunner:test("people carried from an earlier book: said of each, or once where all of them are", function()
    put({ characters = { OLD }, __dormant = { carried(ELIAS) } })
    local hit, c = cardOf("the Keeper")
    TestRunner:eq(hit.choices[1].source .. " " .. hit.choices[2].source, "live carried")
    TestRunner:eq(c.line, nil)
    TestRunner:eq(told(c), "Old Marsh · Cast (Lamp keeper): Sat alone with the lamp. | "
        .. "Elias Marsh · Cast (Toll keeper) [Carried from Vol 2]: Keeps the toll box.")
    assert(XrayCard._popupText(c):find("**Elias Marsh** · Cast (Toll keeper)\nCarried from Vol 2\nKeeps the toll box.", 1, true), XrayCard._popupText(c))
    assert(XrayCard._popupPage(c):find('</p><p style="margin:0"><span style="font-size:80%; color:#555555">Carried from Vol 2</span></p>'
        .. '<p style="margin-top:0">', 1, true), XrayCard._popupPage(c))
    assert(XrayCard._footnotePage(c, {}):find('</div><div class="koa-over">Carried from Vol 2</div><div class="koa-who">Keeps', 1, true),
        (XrayCard._footnotePage(c, {})))
    put({ characters = { { name = "Tamsin Vael", description = "Minds the orchard." } }, __dormant = { carried(OLD), carried(ELIAS) } })
    hit, c = cardOf("the Keeper")
    TestRunner:eq(hit.source .. " " .. hit.choices[2].stub_idx, "carried 2")
    TestRunner:eq(c.line, "Carried from Vol 2")
    TestRunner:eq(told(c), "Old Marsh · Cast (Lamp keeper): Sat alone with the lamp. | Elias Marsh · Cast (Toll keeper): Keeps the toll box.")
    assert(XrayCard._popupText(c):find("Tap to choose.\n\nCarried from Vol 2\n\n**Old Marsh**", 1, true), XrayCard._popupText(c))
    assert(XrayCard._footnotePage(c, {}):find('choose.</div><div class="koa-over">Carried from Vol 2</div><div class="koa-part">', 1, true),
        (XrayCard._footnotePage(c, {})))
end)
TestRunner:test("two in a section's X-Ray", function()
    assert(ActionCache.set(DOC, "_xray_section:Ch. 3", XrayParser.serialize({ characters = { OLD, ELIAS } }),
        0.4, { model = "m", used_book_text = true, scope_label = "Ch. 3" }))
    put({ characters = { { name = "Tamsin Vael", description = "Minds the orchard." } } })
    local hit, c = cardOf("the Keeper")
    TestRunner:eq(hit.source, "section")
    TestRunner:eq(c.line, "From the section X-Ray: Ch. 3")
    TestRunner:eq(told(c), "Old Marsh · Cast (Lamp keeper): Sat alone with the lamp. | Elias Marsh · Cast (Toll keeper): Keeps the toll box.")
    ActionCache.clear(DOC, "_xray_section:Ch. 3")
end)
TestRunner:test("an upcoming entry says nothing of another: who else will be called that is ahead as well", function()
    put({ characters = { { name = "Tamsin Vael", description = "Minds the orchard." } } })
    assert(ActionCache.pushXrayLadderRung(DOC, { result = XrayParser.serialize({ characters = { OLD, ELIAS } }),
        progress_decimal = 0.6, timestamp = 1700000650 }))
    local hit = cardOf("the Keeper", { position = 0.5 })
    TestRunner:eq(hit.source .. " " .. tostring(hit.choices), "ahead nil")
    for _idx, stage in ipairs({ "name", "sentence" }) do
        local c = XrayCard._cardContent(hit, { stage = stage })
        assert(c.parts == nil and c.also_under == nil and not XrayCard._popupText(c):find("Elias", 1, true), stage)
    end
end)
TestRunner:test("a chat about words selected on it gets the text of each, under the name tapped", function()
    put({ characters = { OLD, ELIAS }, __dormant = { carried({ name = "Vex Marsh", aliases = { "the Keeper" }, description = "Barks." }) } })
    local hit, c = cardOf("the Keeper")
    local window = XrayCard._windowFor(hit, c)
    TestRunner:eq(window.entry.name, "the Keeper")
    assert(window.text:find("Sat alone with the lamp. Says little.", 1, true) and window.text:find("Keeps the toll box.", 1, true), window.text)
    assert(not window.text:find("Barks", 1, true), "never another book's")
    TestRunner:eq(table.concat(window.kinds, ","), "book_text")
end)
TestRunner:test("the rows of a choice: what each is, and where two would read alike how their texts begin", function()
    local texts = XrayCard.choiceTexts({
        { name = "Old Marsh", what = "Cast", item = OLD },
        { name = "Gil Rook", what = "Cast", item = { name = "Gil Rook", description = "Grafts the salt-apple rows and says little of it to anybody." } },
        { name = "Gil Rook", what = "Cast", item = { name = "Gil Rook", description = "The grafter's son." } },
        { name = "Gil Rook", what = "Carried from Vol 2", item = { name = "Gil Rook", description = "Somebody else." } },
    })
    TestRunner:eq(table.concat(texts, " | "), "Old Marsh  \u{00B7}  Cast"
        .. " | Gil Rook  \u{00B7}  Grafts the salt-apple rows and says…"
        .. " | Gil Rook  \u{00B7}  The grafter's son"
        .. " | Gil Rook  \u{00B7}  Carried from Vol 2")
    -- (nothing written of them: the category stays)
    texts = XrayCard.choiceTexts({ { name = "Gil Rook", what = "Cast", item = {} }, { name = "Gil Rook", what = "Cast", item = {} } })
    TestRunner:eq(texts[1], "Gil Rook  \u{00B7}  Cast")
    -- (an Arabic text has two bytes to a letter: as many letters, not half)
    texts = XrayCard.choiceTexts({
        { name = "عمر", what = "Cast", item = { description = "حارس المنارة القديمة الذي لا ينام أبدا ولا يكلم أحدا في المدينة" } },
        { name = "عمر", what = "Cast", item = { description = "ابنه" } },
    })
    local _s, letters = texts[1]:gsub("[^\128-\191]", "")
    assert(letters > 30, texts[1])
end)

-- "Card Shows: Full entry" showed the description alone: the Significance of
-- a place, an idea or an argument, its details and its other names never
-- reached the card (the maintainer, 2026-11-21: "it stops after the first
-- paragraph? e.g. the 'significance' section ... isnt included").
TestRunner:suite("Card Shows: Full entry is the entry, not its description alone")
local function has(text, needle) return type(text) == "string" and text:find(needle, 1, true) ~= nil end
TestRunner:test("a place: description, details and significance, its other names in their own line; no name line, no connections", function()
    local hit = { source = "live", name = "The Toll House", category_key = "locations", category_label = "World",
        item = { name = "The Toll House", description = "A stone house on the east road. Travellers pay there.",
            details = "Two floors and a cellar.", significance = "Where the ledger was kept.",
            aliases = { "the House" }, references = { "Captain Orsk", "Mira Tolland" } } }
    local c = XrayCard._cardContent(hit, { card_length = "full" })
    local body = c.body
    assert(has(body, "A stone house on the east road. Travellers pay there."), "the whole description: " .. body)
    assert(has(body, "Details: Two floors and a cellar."), "the details")
    assert(has(body, "Significance: Where the ledger was kept."), "the significance")
    TestRunner:eq(c.names, "Also known as: the House", "the other names")
    assert(not has(body, "Also known as"), "said once: " .. body)
    assert(not has(body, "References:") and not has(body, "Captain Orsk"), "no connections: they are buttons on the entry's page")
    assert(body:sub(1, 13) == "A stone house", "it starts with the description, not with the name the head carries: " .. body:sub(1, 30))
    TestRunner:eq(XrayCard._cardContent(hit, {}).body, "A stone house on the east road.", "First sentence is still one sentence")
    TestRunner:eq(XrayCard._cardContent(hit, { card_length = "sentence" }).body, "A stone house on the east road.", "said outright too")
end)
TestRunner:test("an idea: its evidence and significance; a person: other names and the description", function()
    local idea = { source = "live", name = "Debt", category_key = "themes", category_label = "Ideas",
        item = { name = "Debt", description = "What is owed, and to whom.", evidence = "The ledger's missing page.",
            significance = "It drives the ferryman." } }
    local body = XrayCard._cardContent(idea, { card_length = "full" }).body
    assert(has(body, "What is owed, and to whom.") and has(body, "Evidence: The ledger's missing page.")
        and has(body, "Significance: It drives the ferryman."), body)
    local person = { source = "live", name = "Mira Fenn", category_key = "characters", category_label = "Cast",
        item = { name = "Mira Fenn", role = "Ferrywoman", aliases = { "the night rower" },
            description = "Rows the night ferry. Hums.", connections = { "Captain Orsk (her captain)" } } }
    local c = XrayCard._cardContent(person, { card_length = "full" })
    body = c.body
    TestRunner:eq(c.names, "Also known as: the night rower")
    TestRunner:eq(body, "Rows the night ferry. Hums.", "no other names, no connections and no name line")
end)
TestRunner:test("a word of the lexicon is its definition; what another book adds comes along", function()
    local word = { source = "live", name = "toll", category_key = "lexicon", category_label = "Lexicon",
        item = { term = "toll", definition = "The fee paid at the House.",
            background = { { source = "Book One", text = "It was a penny then." } } } }
    local body = XrayCard._cardContent(word, { card_length = "full" }).body
    assert(has(body, "The fee paid at the House."), body)
    assert(has(body, "Book One") and has(body, "It was a penny then."), "the background line: " .. body)
end)
TestRunner:test("a carried entry and an earlier book's entry take the same text; a kind the formatter does not know keeps its plain text", function()
    local carried = { source = "carried", name = "Vex", category_key = "characters", category_label = "Cast",
        source_title = "Vol 1", item = { name = "Vex", description = "A grey cat. It watches.", aliases = { "the grey cat" } } }
    local c = XrayCard._cardContent(carried, { card_length = "full" })
    TestRunner:eq(c.body, "A grey cat. It watches.")
    TestRunner:eq(c.names, "Also known as: the grey cat")
    local odd = { source = "live", name = "Thing", category_key = "no_such_category", category_label = "?",
        item = { name = "Thing", description = "First part. Second part.", aliases = { "It" } } }
    TestRunner:eq(XrayCard._cardContent(odd, { card_length = "full" }).body, "First part. Second part.", "the plain text")
    TestRunner:eq(XrayCard._fullBody({ item = nil }), "", "nothing to show")
end)
TestRunner:test("an upcoming entity never shows more than its sentence, whatever the card is set to", function()
    local ahead = { source = "ahead", name = "Hester Lune", query = "Hester Lune", category_key = "locations",
        category_label = "World", ahead_progress = 0.6,
        item = { name = "Hester Lune", description = "A lighthouse. It falls in the storm.", significance = "The ending turns on it." } }
    local c = XrayCard._cardContent(ahead, { card_length = "full", stage = "sentence" })
    TestRunner:eq(c.body, "A lighthouse.", "one sentence")
    TestRunner:eq(XrayCard._cardContent(ahead, { card_length = "full" }).body, "", "and at first the name alone")
end)

-- A role too long to stand beside the category was left out, so the card of a
-- person whose description starts elsewhere never said who they are (B1046, the
-- maintainer, 2026-12-24: "explanatory line should be in the pop up/footnote,
-- also when long. truncate?").
TestRunner:suite("who somebody is, however many words it takes")
local LONG_ROLE = "Son of Edric Fenn, elder brother of the ferryman & ancestor of the marsh families"
local function fenn(more)
    local hit = { source = "live", name = "Osric Fenn", query = "Fenn", category_key = "key_figures",
        category_label = "Key Figures", item = { name = "Osric Fenn", role = LONG_ROLE,
            description = "The harbor rolls name him twice. He sold the mill." } }
    for k, v in pairs(more or {}) do hit[k] = v end
    return hit
end
local function order(text, first, second)
    local a, b = text:find(first, 1, true), text:find(second, 1, true)
    assert(a and b and a < b, first .. " before " .. second .. ": " .. text)
end
TestRunner:test("a short role stands beside the category; a long one has a line under the name, in every drawing", function()
    local short = fenn({ item = { name = "Osric Fenn", role = " Toll keeper. ", description = "Keeps the box." } })
    local c = XrayCard._cardContent(short, {})
    TestRunner:eq(c.kind, "Key Figures (Toll keeper)", "beside the category")
    TestRunner:eq(c.role, nil, "and no line of its own")
    c = XrayCard._cardContent(fenn(), {})
    TestRunner:eq(c.kind, "Key Figures", "the category alone")
    TestRunner:eq(c.role, LONG_ROLE, "the role in full")
    local escaped = LONG_ROLE:gsub("&", "&amp;")
    local page = XrayCard._popupPage(c, {})
    assert(page:find('<p><span style="font-size:85%">' .. escaped .. "</span></p>", 1, true), "the popup: " .. page)
    order(page, "Osric Fenn", escaped)
    order(page, escaped, "The harbor rolls")
    local text = XrayCard._popupText(c)
    assert(text:find("\n\n" .. LONG_ROLE .. "\n\n", 1, true), "the Plain Text view: " .. text)
    local html, css = XrayCard._footnotePage(c, {})
    assert(html:find('<div class="koa-role">' .. escaped .. "</div>", 1, true), "the panel: " .. html)
    order(html, escaped, "The harbor rolls")
    assert(css:find(".koa-role", 1, true), "with its rule: " .. css)
end)
TestRunner:test("a role of a paragraph is cut at a word; the card of the whole entry has it whole, on one line", function()
    local role = string.rep("keeper of the third gate and ", 14) .. "nothing\nmore"
    local c = XrayCard._cardContent(fenn({ item = { name = "Osric Fenn", role = role, description = "Kept gates." } }), {})
    assert(#c.role <= 243 and c.role:sub(-3) == "…" and role:sub(1, #c.role - 3) == c.role:sub(1, -4), "cut: " .. c.role)
    assert(role:sub(#c.role - 2, #c.role - 2) == " ", "at the end of a word")
    c = XrayCard._cardContent(fenn({ item = { name = "Osric Fenn", role = role, description = "Kept gates." } }),
        { card_length = "full" })
    TestRunner:eq(c.role, (role:gsub("\n", " ")), "whole")
end)
TestRunner:test("a carried entry, an earlier book's and a section's have the line too, above where they come from", function()
    for _i, more in ipairs({
        { source = "carried", source_title = "Vol 1" }, { source = "predecessor", source_title = "Vol 1" },
        { source = "section", section_label = "Part One" },
    }) do
        local c = XrayCard._cardContent(fenn(more), {})
        TestRunner:eq(c.role, LONG_ROLE, more.source)
        order(XrayCard._popupText(c), LONG_ROLE, c.line)
        order(XrayCard._popupText(c), c.line, "The harbor rolls")
    end
end)
TestRunner:test("an upcoming entry: nothing of it with the name alone, then under the warning, never past the cut", function()
    local ahead = fenn({ source = "ahead", ahead_progress = 0.5 })
    local c = XrayCard._cardContent(ahead, {})
    TestRunner:eq(c.role, nil, "the name stage tells no role")
    assert(not XrayCard._popupText(c):find("Edric", 1, true), "not in its text")
    c = XrayCard._cardContent(ahead, { stage = "sentence" })
    TestRunner:eq(c.role, LONG_ROLE, "the sentence stage does")
    order(XrayCard._popupText(c), c.line, LONG_ROLE)
    ahead.item = { name = "Osric Fenn", role = string.rep("keeper of the gate ", 40), description = "Kept gates." }
    c = XrayCard._cardContent(ahead, { stage = "sentence", card_length = "full" })
    assert(#c.role <= 243, "a card set to the whole entry stays staged for an upcoming one: " .. #c.role)
end)

-- The names on a card were words like any other: who somebody's father is took
-- the full entry, his page, and the way back (B1047; the maintainer,
-- 2026-12-24: "links/underlines, connections etc in the popups and footnotes").
TestRunner:suite("the names on a card lead on (B1047)")
local NameLinks = require("koassistant.xray.name_links")
-- A name as a link in a card's HTML
local function a(n, text)
    local n_word = 0
    return (text:gsub("%S+", function(word)
        n_word = n_word + 1
        return '<a href="koaentry://' .. n .. "." .. n_word .. '" style="color:#000000; text-decoration:none">' .. word .. "</a>"
    end))
end
-- Runs `fn` on a touch screen (or a reader with keys alone), KOReader's
-- settings as given
local function touched(fn, settings, keys_alone)
    local Device, UIManager = require("device"), require("ui/uimanager")
    local saved = { Device.isTouchDevice, _G.G_reader_settings, Device.screen, UIManager.close }
    Device.isTouchDevice = function() return not keys_alone end
    Device.screen = { scaleByDPI = function(_s, n) return n end }
    _G.G_reader_settings = setmetatable({
        isFalse = function(_s, k) return settings and settings[k] == false or false end,
        isTrue = function(_s, k) return settings and settings[k] == true or false end,
    }, { __index = saved[2] })
    local ok, err = pcall(fn)
    Device.isTouchDevice, _G.G_reader_settings, Device.screen, UIManager.close = saved[1], saved[2], saved[3], saved[4]
    if not ok then error(err, 0) end
end
local function person(name, role, description, connections, aliases)
    return { name = name, role = role, description = description, connections = connections, aliases = aliases }
end
local function ferryTown()
    put({ characters = {
        person("Osric Fenn", "Son of Edric Fenn", "Keeps the gate with Mira Dunmere & a dog. He sold the mill to Hollis.",
            { "Edric Fenn (father)", "Hollis (rival <now>)", "Nobody Known (friend)" }),
        person("Edric Fenn", "Toll keeper", "Dead since the flood."),
        person("Mira Dunmere", "Ferryman", "Rows by night.", { "Osric Fenn (owes him a crossing)" }),
        person("Hollis", "Miller", "Grinds for the town."),
    } })
end

TestRunner:test("who the entry's role and text name, and who it is connected with, in both styles; a line of words in Plain Text", function()
    ferryTown()
    touched(function()
        local hit, c = cardOf("Osric Fenn")
        local links = XrayCard._linksOf(hit, c)
        TestRunner:eq(XrayCard._popupPage(c, {}, links), "<p><strong>Osric Fenn</strong> · Cast (Son of " .. a(1, "Edric Fenn") .. ")</p>"
            .. "<p>Keeps the gate with " .. a(2, "Mira Dunmere") .. " &amp; a dog.</p>"
            .. '<p><span style="font-size:85%">Connections: ' .. a(3, "Edric Fenn") .. " (father), " .. a(4, "Hollis")
            .. " (rival &lt;now&gt;), " .. a(5, "Mira Dunmere") .. "</span></p>",
            "the entry's own ties with what they are, then who names it")
        local panel = XrayCard._footnotePage(c, {}, XrayCard._linksOf(hit, c))
        assert(panel:find("Cast (Son of " .. a(1, "Edric Fenn") .. ")</div>", 1, true), panel)
        assert(panel:find('<div class="koa-line">Keeps the gate with ' .. a(2, "Mira Dunmere") .. " &amp; a dog.</div>"
            .. '<div class="koa-role">Connections: ' .. a(3, "Edric Fenn") .. " (father), ", 1, true), panel)
        assert(panel:find('<div class="koa-meta">Tap for the full entry</div>', 1, true), "and the hint last: " .. panel)
        TestRunner:eq(XrayCard._popupText(c), "**Osric Fenn** · Cast (Son of Edric Fenn)\n\nKeeps the gate with Mira Dunmere & a dog."
            .. "\n\nConnections: Edric Fenn (father), Hollis (rival <now>), Mira Dunmere")
        -- the card of the whole entry: its later lines too
        c = XrayCard._cardContent(hit, { card_length = "full" })
        assert(XrayCard._popupPage(c, {}, XrayCard._linksOf(hit, c)):find("He sold the mill to " .. a(3, "Hollis") .. ".</p>", 1, true),
            "the text's second sentence")
        -- nobody named and nobody tied to: no line
        TestRunner:eq(select(2, cardOf("Edric Fenn")).connections and "a line" or "none", "a line", "somebody names him")
        put({ characters = { person("Hollis", "Miller", "Grinds for the town.") } })
        hit, c = cardOf("Hollis")
        TestRunner:eq(c.connections, nil)
        assert(not XrayCard._linksOf(hit, c):any(), "and no link")
    end)
end)

TestRunner:test("connections as far as two small lines go: whole names, the first however long, the rest counted", function()
    local ties, people = {}, {}
    for i, word in ipairs({ "Aldwin", "Bertram", "Cuthwin", "Dunstan", "Eadgar", "Frithu", "Godric", "Hereward", "Ingram", "Joscelin" }) do
        people[i] = person(word .. " Marsh", nil, "Of the marsh.")
        ties[i] = word .. " Marsh (cousin)"
    end
    table.insert(people, 1, person("Osric Fenn", nil, "Keeps the gate.", ties))
    put({ characters = people })
    local _hit, c = cardOf("Osric Fenn")
    local line = XrayCard._popupText(c):match("Connections: (.*)$")
    TestRunner:eq(#c.connections, 10)
    TestRunner:eq(line, "Aldwin Marsh (cousin), Bertram Marsh (cousin), Cuthwin Marsh (cousin), Dunstan Marsh (cousin), Eadgar Marsh (cousin) and 5 more")
    -- a tie as long as a paragraph
    local tie = string.rep("keeper of the third gate and ", 9) .. "friend"
    put({ characters = { person("Osric Fenn", nil, "Keeps the gate.", { "Aldwin Marsh (" .. tie .. ")", "Bertram Marsh" }), people[2], people[3] } })
    _hit, c = cardOf("Osric Fenn")
    line = XrayCard._popupText(c):match("Connections: (.*)$")
    TestRunner:eq(line, "Aldwin Marsh (" .. tie:sub(1, 77) .. "…), Bertram Marsh", "cut at a word")
end)

-- The two small lines a reader can have always, with the full entry alone, or
-- never: they take room, on a card of one sentence above all.
local function markingFeatures(features)
    local card
    local saved = XrayCard.show
    XrayCard.show = function(hit, opts) card = { hit = hit, opts = opts } end
    local ok, err = pcall(XrayCard.open, assert(XrayCard.resolve(DOC, "Osric Fenn", { include_ahead = false })), { features = features })
    XrayCard.show = saved
    if not ok then error(err, 0) end
    return card.hit, card.opts
end

TestRunner:test("connections and other names: always, with the full entry alone, or never, as the reader set it", function()
    ferryTown()
    local item = person("Osric Fenn", "Son of Edric Fenn", "Keeps the gate. He sold the mill.", { "Edric Fenn (father)" }, { "the Gatekeeper", "Os" })
    put({ characters = { item, person("Edric Fenn", "Toll keeper", "Dead since the flood.") } })
    -- which of the two stand on the card of one sentence, then on the whole one
    local function lines(features)
        local out = {}
        for i, length in ipairs({ "sentence", "full" }) do
            features.xray_card_length = length
            local hit, opts = markingFeatures(features)
            local c = XrayCard._cardContent(hit, opts)
            local text = XrayCard._popupText(c)
            for _idx, page in ipairs({ XrayCard._popupPage(c, {}), (XrayCard._footnotePage(c, {})) }) do
                for _j, line in ipairs({ "Also known as: the Gatekeeper, Os", "Connections: Edric Fenn (father)" }) do
                    TestRunner:eq(page:find(line, 1, true) ~= nil, text:find(line, 1, true) ~= nil, "every drawing says the same: " .. line)
                end
            end
            out[i] = (text:find("Also known as: the Gatekeeper, Os", 1, true) and "names" or "-")
                .. " " .. (text:find("Connections: Edric Fenn (father)", 1, true) and "ties" or "-")
            assert(text:find("Keeps the gate.", 1, true) and text:find("Son of Edric Fenn", 1, true), "the rest is as it was: " .. text)
        end
        return table.concat(out, " | ")
    end
    TestRunner:eq(lines({}), "- ties | names ties", "as shipped")
    TestRunner:eq(lines({ xray_card_connections = "full", xray_card_names = "always" }), "names - | names ties")
    TestRunner:eq(lines({ xray_card_connections = "never", xray_card_names = "never" }), "- - | - -")
end)

TestRunner:test("... the other names under who somebody is, above where the entry comes from; as many as two lines hold on a card of one sentence", function()
    local many = {}
    for i = 1, 12 do many[i] = "the Keeper of Gate " .. i end
    local hit = { source = "predecessor", source_title = "Vol 1", name = "Osric Fenn", query = "Osric Fenn", category_key = "characters",
        category_label = "Cast", item = person("Osric Fenn", LONG_ROLE, "Keeps the gate.", nil, many) }
    local c = XrayCard._cardContent(hit, { other_names = "always" })
    TestRunner:eq(c.names, "Also known as: the Keeper of Gate 1, the Keeper of Gate 2, the Keeper of Gate 3, the Keeper of Gate 4, "
        .. "the Keeper of Gate 5, the Keeper of Gate 6 and 6 more")
    local text = XrayCard._popupText(c)
    order(text, LONG_ROLE, "Also known as")
    order(text, "Also known as", c.line)
    order(text, c.line, "Keeps the gate.")
    TestRunner:eq(XrayCard._cardContent(hit, { other_names = "always", card_length = "full" }).names, "Also known as: " .. table.concat(many, ", "))
    -- one very long name is shown all the same; no other name, no line
    hit.item.aliases = { string.rep("Fenn ", 40) .. "Fenn", "Os" }
    TestRunner:eq(XrayCard._cardContent(hit, { other_names = "always" }).names, "Also known as: " .. hit.item.aliases[1] .. " and 1 more")
    hit.item.aliases = {}
    TestRunner:eq(XrayCard._cardContent(hit, { other_names = "always" }).names, nil)
    -- an upcoming entry's other names can say more than its reader knows
    hit.source, hit.item.aliases = "ahead", { "Edric's son" }
    TestRunner:eq(XrayCard._cardContent(hit, { other_names = "always", stage = "sentence" }).names, nil)
end)

-- The widget a card is drawn in, as far as its links need it, and a finger on
-- the link of number n
local function linkBox()
    local box = { page_number = 1, dimen = { x = 0, y = 0 }, paintTo = function() end }
    box.document = { openPage = function()
        local out = {}
        for n = 1, 9 do out[n] = { uri = "koaentry://" .. n, x0 = 0, y0 = n * 100, x1 = 50, y1 = n * 100 + 20 } end
        return { close = function() end, getPageLinks = function() return out end, getPageText = function() return out end }
    end }
    -- a finger at a height of the page: whether it was on a link
    function box.touch(y)
        local link = box:getLinkByPosition({ x = 10, y = y })
        if link then box.html_link_tapped_callback(link) end
        return link ~= nil
    end
    function box.tap(n) assert(box.touch(n * 100 + 10), "no link " .. n) end
    return box
end
-- One card after the other in the style named: what each shows, and its taps.
-- `pages(html)` = how many its text takes, one unless said; a card that was
-- laid out and not shown is `gone`
local function cards(style, go, pages)
    local MODULES = { "koassistant.ui.minimal_popup", "ui/widget/footnotewidget", "koassistant.ui.chatgptviewer" }
    local saved = {}
    for i, name in ipairs(MODULES) do saved[i] = package.loaded[name] end
    local now, closed, laid = nil, 0, {}
    local UIManager = require("ui/uimanager")
    local show, close = UIManager.show, UIManager.close
    package.loaded[MODULES[3]] = { hasDominantRTL = function() return false end }
    package.loaded[MODULES[1]] = {
        windowBehind = function() return {}, function() end end,
        showForResponse = function(spec)
            local popup = {}
            function popup.hasOverflow() return pages ~= nil and pages(spec.html) > 1 end
            function popup.release() popup.gone = true end
            assert(spec.unshown, "shown by the card, once it fits")
            laid[popup] = { widget = popup, html = spec.html, text = spec.text, box = linkBox(), full = spec.on_expand, spec = spec }
            if spec.dress then spec.dress(laid[popup].box) end
            return true, popup
        end,
    }
    package.loaded[MODULES[2]] = { new = function(_class, params)
        local box = linkBox()
        box.page_count = pages and pages(params.html) or 1
        local panel = { htmlwidget = { htmlbox_widget = box, setTapScrollEnabled = function() end } }
        function panel.free() panel.gone = true end
        laid[panel] = { widget = panel, html = params.html, box = box, full = params.follow_callback, params = params }
        return panel
    end }
    UIManager.show = function(_self, w)
        now = assert(laid[w], "a card")
        for other, card in pairs(laid) do
            assert((w == other) == not other.gone, "the one shown is whole, every other let go: " .. card.html)
        end
        laid = {}
    end
    UIManager.close = function(_self, w)
        TestRunner:eq(w, now.widget, "the card on the screen is the one that closes")
        closed = closed + 1
    end
    local ok, err = pcall(go, style, function() return now end, function() return closed end)
    for i, name in ipairs(MODULES) do package.loaded[name] = saved[i] end
    UIManager.show, UIManager.close = show, close
    if not ok then error(style .. ": " .. err, 0) end
end

TestRunner:test("a tap on a name: that entry's card in this one's place, the full entry that card's own, and ← the way back", function()
    ferryTown()
    local function walk(style, now, closed)
        local full = {}
        local hit = assert(XrayCard.resolve(DOC, "Osric Fenn", { include_ahead = false }))
        XrayCard.show(hit, { style = style, features = {}, on_full = function(h) full[#full + 1] = h end })
        assert(not now().html:find("\u{2190}", 1, true), "the first card has no way back")
        now().box.tap(1)
        TestRunner:eq(closed(), 1)
        assert(now().html:find(">Edric Fenn<", 1, true) and now().html:find("Dead since the flood.", 1, true), now().html)
        assert(now().html:find("^<[^>]*><?[^>]*>?" .. a(1, "\u{2190} Osric Fenn"):gsub("%p", "%%%0")), "first, back to who led here: " .. now().html)
        -- his own connection is who names him
        assert(now().html:find("Connections: " .. a(2, "Osric Fenn"), 1, true), now().html)
        now().box.tap(2)
        assert(now().html:find(a(1, "\u{2190} Edric Fenn"), 1, true), "a step further on")
        now().box.tap(1)
        assert(now().html:find("Dead since the flood.", 1, true) and now().html:find(a(1, "\u{2190} Osric Fenn"), 1, true),
            "back at Edric's, whose own way back is still there")
        now().full()
        TestRunner:eq(#full, 1)
        TestRunner:eq(full[1].name .. "/" .. full[1].query .. "/" .. full[1].source, "Edric Fenn/Edric Fenn/live")
        TestRunner:eq(full[1].category_key .. " " .. tostring(full[1].choices), "characters nil")
        assert(type(full[1].built_from) == "table", "what the X-Ray was built from goes with it")
    end
    touched(function()
        cards("popup", walk)
        cards("footnote", walk)
    end)
end)

TestRunner:test("on a card with a way back all of it over the name in bold goes back, never to the full entry (B1143)", function()
    ferryTown()
    local function walk(style, now, closed)
        local full = {}
        local hit = assert(XrayCard.resolve(DOC, "Osric Fenn", { include_ahead = false }))
        local function second()
            XrayCard.show(hit, { style = style, features = {}, on_full = function(h) full[#full + 1] = h.name end })
            now().box.tap(1)
            assert(now().html:find(a(1, "\u{2190} Osric Fenn"), 1, true), "the card a name led to: " .. now().html)
        end
        local function isFirst(what) assert(not now().html:find("\u{2190}", 1, true) and now().html:find("Osric Fenn", 1, true), what) end
        second()
        TestRunner:eq(now().box.touch(3), true, "over the line")
        isFirst("over the line: " .. now().html)
        second()
        TestRunner:eq(now().box.touch(190), true, "under it, over the name")
        isFirst("under the line: " .. now().html)
        -- what KOReader does not hand the text: the card asks before it takes the tap
        second()
        TestRunner:eq(now().box:tapBesideText({ x = -8, y = 110 }), true)
        isFirst("beside the arrow: " .. now().html)
        second()
        TestRunner:eq(now().box:tapBesideText({ x = 10, y = 450 }), false, "beside the text itself")
        if style == "footnote" then
            local panel = now().widget
            panel.container = { dimen = {} }
            local shut = closed()
            panel:onTapClose(nil, { pos = { x = 10, y = -4, notIntersectWith = function() return false end } })
            isFirst("over the text, inside the panel: " .. now().html)
            TestRunner:eq(closed(), shut + 1, "closed once")
            second()
            panel = now().widget
            panel.container = { dimen = {} }
            panel:onTapClose(nil, { pos = { x = 10, y = 450, notIntersectWith = function() return false end } })
            TestRunner:eq(table.concat(full, ","), "Edric Fenn", "on its text: the full entry, as ever")
        end
    end
    touched(function()
        cards("popup", walk)
        cards("footnote", walk)
    end)
end)

TestRunner:test("the card of several: a tap anywhere on one of them opens that one, on the line that counts the rest asks, and so does one above", function()
    local people = {}
    for i = 1, 5 do people[i] = person("King " .. i, "Ruler", "Rules with King 1 & a dog.", { "King 1 (heir)" }, { "the king" }) end
    put({ characters = people })
    local function walk(style, now, closed)
        local full
        local hit = assert(XrayCard.resolve(DOC, "the king", { include_ahead = false }))
        local function show() full = nil XrayCard.show(hit, { style = style, features = {}, on_full = function(h) full = h end }) end
        show()
        assert(now().html:find('"the king" can be one of these. Tap the one you mean.', 1, true), now().html)
        TestRunner:eq(select(2, now().html:gsub("<a ", "")), 9, "links: the three names and the last line, a word each")
        assert(not now().html:find("Connections", 1, true), "no connections among several")
        now().box.tap(2)
        TestRunner:eq(full.name .. "/" .. full.query .. "/" .. tostring(full.choices) .. " " .. closed(), "King 2/King 2/nil 1")
        show()
        now().box.touch(290)
        TestRunner:eq(full.name, "King 2", "a finger on the text under his name")
        show()
        now().box.tap(4)
        TestRunner:eq(full.query .. " " .. #full.choices, "the king 5", "and 2 more: which of the five")
        show()
        TestRunner:eq(now().box.touch(50), false, "above the first name: the card's own tap")
        now().full()
        TestRunner:eq(full.query .. " " .. #full.choices, "the king 5")
    end
    touched(function()
        cards("popup", walk)
        cards("footnote", walk)
    end)
end)

-- In a text of ours (a card, an X-Ray's page) a name several entries have led
-- to one of them, the one whose own name it was, or nowhere, while a tap on it
-- in the book showed everybody (the maintainer, 2026-12-28: "shared name
-- marking, still goes to the old one, not a picker between those sharing the
-- alias ... the marking/tapping etc rules should be shared, in book and in
-- browser"). The finder's part: test_xray_page.lua.
local function sharedRow(words, data, sharers)
    local row = { name = words, sharing = {} }
    for i, o in ipairs(sharers) do
        row.sharing[i] = o.stub and { item = o.stub, stub = o.stub, stub_idx = o.stub_idx, category_key = "characters",
                category_label = "Cast", source_title = o.stub.source }
            or { item = o[1], category_key = o[2], category_label = XrayParser.categoryLabel(data, o[2]) }
    end
    for k, v in pairs(row.sharing[1]) do row[k] = v end
    return row
end
TestRunner:test("the hit of a name several have, from the rows at hand: everybody in the rows' order, one thing as one", function()
    local data = { type = "fiction", characters = { OLD, ELIAS }, locations = { { name = "Salt Road", description = "The low road. It floods." } },
        lexicon = { { term = "salt road", definition = "Any road the sea has been on." } } }
    local stub = carried({ name = "Vex Marsh", aliases = { "the Keeper" }, description = "Barks." })
    local at = { query = "The Keeper", entry = { used_book_text = true }, file = DOC, data = data }
    local hit = XrayCard.hitOf(sharedRow("The Keeper", data, { { ELIAS, "characters" }, { OLD, "characters" }, { stub = stub, stub_idx = 1 } }), at)
    TestRunner:eq(hit.query .. " " .. #hit.choices .. " " .. tostring(hit.one_thing), "The Keeper 3 nil", "asked for as it is written")
    local said = {}
    for i, h in ipairs(hit.choices) do said[i] = h.name .. "/" .. h.query .. "/" .. h.source .. "/" .. tostring(h.stub_idx) end
    TestRunner:eq(table.concat(said, " "), "Elias Marsh/Elias Marsh/live/nil Old Marsh/Old Marsh/live/nil Vex Marsh/Vex Marsh/carried/1",
        "each a hit of its own, in the order given: no page of the book says who is likelier here")
    TestRunner:eq(told(XrayCard._cardContent(hit, {})), "Elias Marsh · Cast (Toll keeper): Keeps the toll box. | "
        .. "Old Marsh · Cast (Lamp keeper): Sat alone with the lamp. | Vex Marsh · Cast [Carried from Vol 2]: Barks.")
    assert(hit.choices[1].within and hit.choices[1].within.data == data, "the names on one's own card lead on")
    -- one thing the X-Ray lists twice
    hit = XrayCard.hitOf(sharedRow("Salt Road", data, { { data.locations[1], "locations" }, { data.lexicon[1], "lexicon" } }), at)
    TestRunner:eq(tostring(hit.one_thing) .. " " .. #hit.choices .. " " .. hit.name .. "/" .. hit.category_key, "true 2 Salt Road/locations")
    local c = XrayCard._cardContent(hit, {})
    TestRunner:eq(tostring(c.parts) .. " " .. c.also_under[1].category_label, "nil Lexicon")
end)

TestRunner:test("a name on a card that several have: the card of them all in this one's place, each a tap away, and the way back", function()
    put({ characters = { OLD, ELIAS, person("Tamsin Vael", "Orchard warden", "Asks the Keeper for the ledger. Then asks Elias Marsh.") } })
    local function walk(style, now, closed)
        local full
        local hit = assert(XrayCard.resolve(DOC, "Tamsin Vael", { include_ahead = false }))
        local function show() full = nil XrayCard.show(hit, { style = style, features = {}, card_length = "full",
            on_full = function(h) full = h end }) end
        show()
        assert(now().html:find("Asks " .. a(1, "the Keeper") .. " for the ledger. Then asks " .. a(2, "Elias Marsh") .. ".", 1, true),
            "the name two have is a link, and so is a name of one's own after it: " .. now().html)
        now().box.tap(1)
        TestRunner:eq(closed(), 1)
        assert(now().html:find('"the Keeper" can be one of these. Tap the one you mean.', 1, true), now().html)
        assert(now().html:find(a(1, "\u{2190} Tamsin Vael"), 1, true), "the way back: " .. now().html)
        assert(now().html:find(a(2, "Old Marsh"), 1, true) and now().html:find(a(3, "Elias Marsh"), 1, true), "as the X-Ray lists them: " .. now().html)
        now().box.tap(3)
        TestRunner:eq(full.name .. "/" .. full.query .. "/" .. tostring(full.choices), "Elias Marsh/Elias Marsh/nil", "one of them: that one")
        show()
        now().box.tap(1)
        now().full()
        TestRunner:eq(full.query .. " " .. #full.choices, "the Keeper 2", "a tap that names nobody: the question")
        show()
        now().box.tap(1)
        now().box.tap(1)
        assert(now().html:find("Asks " .. a(1, "the Keeper"), 1, true), "and back at the card it came from")
    end
    touched(function()
        cards("popup", walk)
        cards("footnote", walk)
    end)
end)

TestRunner:test("the question which of them: a row each as the lookup has it, and the one picked is opened", function()
    local data = { type = "fiction", characters = { OLD, ELIAS } }
    local stub = carried({ name = "Vex Marsh", aliases = { "the Keeper" }, description = "Barks." })
    local hit = XrayCard.hitOf(sharedRow("the Keeper", data, { { ELIAS, "characters" }, { OLD, "characters" }, { stub = stub, stub_idx = 1 } }),
        { query = "the Keeper", entry = { used_book_text = true }, data = data })
    local ui = require("ui_recorder").install()
    local ok, err = pcall(function()
        local picked
        XrayCard.askWhichOf(hit, function(h) picked = h end)
        TestRunner:eq(ui:top().title, '"the Keeper" matches 3 entries')
        TestRunner:eq(table.concat(ui:texts(), " | "),
            "Elias Marsh  \u{00B7}  Cast | Old Marsh  \u{00B7}  Cast | Vex Marsh  \u{00B7}  Carried from Vol 2")
        ui:tap("Vex Marsh  \u{00B7}  Carried from Vol 2")
        TestRunner:eq(picked.name .. " " .. picked.stub_idx .. " " .. #ui.stack, "Vex Marsh 1 0", "the window is closed first")
        -- with a row under them, which closes it too
        local more
        XrayCard.askWhich("Which?", { { name = "Old Marsh", what = "Cast", item = OLD, open = function() end } },
            { text = "Full search results…", callback = function() more = true end })
        TestRunner:eq(table.concat(ui:texts(), " | "), "Old Marsh  \u{00B7}  Cast | Full search results…")
        ui:tap("Full search results…")
        TestRunner:eq(tostring(more) .. " " .. #ui.stack, "true 0")
    end)
    ui:restore()
    if not ok then error(err, 0) end
end)

TestRunner:test("the panel: as many of them as stand on its one page, the others counted", function()
    put({ characters = { OLD, ELIAS, person("Nan Marsh", nil, "Mends nets.", nil, { "the Keeper" }) } })
    touched(function()
        for room, says in pairs({ [3] = "Old Elias Nan ", [2] = "Old Elias and 1 more…", [0] = "Old and 2 more…" }) do
            local built = 0
            cards("footnote", function(style, now)
                XrayCard.show(assert(XrayCard.resolve(DOC, "the Keeper", { include_ahead = false })), { style = style, features = {} })
                local text = now().html:gsub("<[^>]*>", " ")
                local out = ""
                for _idx, name in ipairs({ "Old", "Elias", "Nan" }) do if text:find(name .. "%s+Marsh") then out = out .. name .. " " end end
                TestRunner:eq(out .. (text:match("and%s+%d%s+more…") or ""):gsub("%s+", " "), says)
                TestRunner:eq(built, room == 3 and 1 or room == 2 and 2 or 3, "built until it fits, or shows one")
            end, function(html)
                built = built + 1
                return select(2, html:gsub("koa%-part", "")) > room and 2 or 1
            end)
        end
    end)
end)

TestRunner:test("KOReader's switch for the book's font in its panels: a PDF has none to name, nor has a closed book (B1140)", function()
    put({ characters = { OLD } })
    local store, CRE = _G.G_reader_settings._store, "document/credocument"
    local saved = package.loaded[CRE]
    package.loaded[CRE] = { default_font = "Noto Serif" }
    local function font(ui, on)
        local got
        touched(function()
            cards("footnote", function(style, now)
                XrayCard.show(assert(XrayCard.resolve(DOC, "Old Marsh", { include_ahead = false })), { style = style, features = {}, ui = ui })
                got = now().params.doc_font_name
            end)
        end, { footnote_popup_use_book_font = on })
        return tostring(got)
    end
    local pdf = { paging = {}, document = {} }
    local ok, err = pcall(function()
        TestRunner:eq(font(pdf, true) .. ", " .. font(nil, true), "Noto Serif, Noto Serif", "KOReader's own")
        store.cre_font = "Literata"
        TestRunner:eq(font(pdf, true) .. ", " .. font(nil, true), "Literata, Literata", "the reader's for new books")
        TestRunner:eq(font({ rolling = {}, document = {}, font = { font_face = "Bitter" } }, true), "Bitter", "an EPUB's is its own")
        TestRunner:eq(font(pdf, false), "nil", "not asked for: the panel's font")
    end)
    package.loaded[CRE], store.cre_font = saved, nil
    if not ok then error(err, 0) end
end)

TestRunner:test("a card too tall for its room: the names of its connections alone, then none; one whose text alone is too long keeps them all", function()
    ferryTown()
    local WHOLE = "Connections: Edric Fenn (father), Hollis (rival "
    -- what of its connections a card shows, and how often it was laid out
    local function shown(style, room, length)
        local says, built, linked = nil, 0, nil
        cards(style, function(_style, now)
            local full
            local hit = assert(XrayCard.resolve(DOC, "Osric Fenn", { include_ahead = false }))
            XrayCard.show(hit, { style = style, features = {}, card_length = length, on_full = function(h) full = h end })
            local text = now().html:gsub("<[^>]*>", "")
            says = text:find(WHOLE, 1, true) and "all" or text:find("Connections: Edric Fenn, Hollis, ", 1, true) and "names"
                or not text:find("Connections", 1, true) and "none" or text
            assert(text:find("Keeps the gate", 1, true), "never less of its own text: " .. text)
            if now().text then
                TestRunner:eq(now().text:find(WHOLE, 1, true) ~= nil, says == "all", "the popup's plain text says the same")
                TestRunner:eq(now().text:find("Connections", 1, true) ~= nil, says ~= "none")
            end
            linked = select(2, now().html:gsub("<a ", ""))
            now().full()
            TestRunner:eq(full.name, "Osric Fenn", "a tap on it opens the entry, whichever was shown")
        end, function(html)
            built = built + 1
            local tall = html:find("(father)", 1, true) and 3 or html:find("Connections", 1, true) and 2 or 1
            return tall > room and 2 or 1
        end)
        return says .. " " .. built, linked
    end
    touched(function()
        for _idx, style in ipairs({ "popup", "footnote" }) do
            TestRunner:eq(shown(style, 3), "all 1", style .. ": room for all of it")
            TestRunner:eq(shown(style, 2), "names 3", style)
            local says, linked = shown(style, 1)
            TestRunner:eq(says, "none 3", style)
            assert(linked > 0, style .. ": the names in its text still lead on")
            TestRunner:eq(shown(style, 0), "all 2", style .. ": it scrolls whatever is left out")
            TestRunner:eq(shown(style, 1, "full"), "all 1", style .. ": one set to the whole entry leaves out nothing")
        end
    end)
end)

TestRunner:test("one thing in two categories: the line under its name leads to the other listing and back, and a tap opens the one shown", function()
    put({ characters = { OLD }, locations = { person("Salt Road", nil, "The low road.") },
        lexicon = { { term = "Salt road", definition = "Any road the sea has been on." } } })
    local function walk(style, now)
        local full
        XrayCard.show(assert(XrayCard.resolve(DOC, "salt road", { include_ahead = false })),
            { style = style, features = {}, on_full = function(h) full = h end })
        assert(now().html:find("Also under " .. a(1, "Lexicon"), 1, true), now().html)
        now().full()
        TestRunner:eq(full.category_key .. " " .. tostring(full.choices), "locations nil", "nothing to choose")
        now().box.tap(1)
        assert(now().html:find("Any road the sea has been on.", 1, true) and not now().html:find("Also under", 1, true), now().html)
        now().full()
        TestRunner:eq(full.category_key, "lexicon")
        now().box.tap(1)
        assert(now().html:find("The low road.", 1, true) and now().html:find("Also under", 1, true), "and back: " .. now().html)
    end
    touched(function()
        cards("popup", walk)
        cards("footnote", walk)
    end)
end)

TestRunner:test("a first name alone leads to the person by the full name; a term to its own card", function()
    put({ characters = {
        person("Osric Fenn", nil, "Quarrels with Mira over the salt road."),
        person("Mira Dunmere", nil, "She is tired. Mira rows by night, and so does Mira."),
    }, lexicon = { { term = "Salt road", definition = "The way to the weir." } } })
    touched(function()
        local hit, c = cardOf("Osric Fenn")
        assert(XrayCard._popupPage(c, {}, XrayCard._linksOf(hit, c)):find(a(1, "Mira") .. " over the " .. a(2, "salt road") .. ".", 1, true),
            "both are named")
        cards("popup", function(style, now)
            local full
            XrayCard.show(hit, { style = style, features = {}, on_full = function(h) full = h end })
            now().box.tap(1)
            now().full()
            TestRunner:eq(full.query, "Mira Dunmere", "looked up by the name the entry has, not by the word tapped")
            XrayCard.show(hit, { style = style, features = {}, on_full = function(h) full = h end })
            now().box.tap(2)
            now().full()
            TestRunner:eq(full.name .. "/" .. full.category_key .. "/" .. full.category_label, "Salt road/lexicon/Lexicon")
        end)
    end)
end)

TestRunner:test("somebody known from an earlier book alone: a link too, to the carried card", function()
    ferryTown()
    put({ characters = { person("Osric Fenn", nil, "Keeps the gate as Orrin did.") },
        __dormant = {
            { name = "Sluice", category = "lexicon", source = "The Lantern", description = "The gate that Orrin Blackwood built." },
            { name = "Orrin Blackwood", category = "characters", source = "The Lantern", description = "Shut the sluice, as Orrin would." },
        } })
    touched(function()
        cards("footnote", function(style, now)
            local full
            XrayCard.show(assert(XrayCard.resolve(DOC, "Osric Fenn", { include_ahead = false })),
                { style = style, features = {}, on_full = function(h) full = h end })
            assert(now().html:find("Keeps the gate as " .. a(1, "Orrin") .. " did.", 1, true), now().html)
            now().box.tap(1)
            assert(now().html:find("Carried from The Lantern", 1, true), "the card a carried name has: " .. now().html)
            now().full()
            TestRunner:eq(table.concat({ full.name, full.query, full.source, full.source_title, full.stub_idx, full.category_label }, "/"),
                "Orrin Blackwood/Orrin Blackwood/carried/The Lantern/2/Cast")
            -- and on from there, to a word of an earlier book's (the first link is the way back)
            now().box.tap(2)
            now().full()
            TestRunner:eq(full.name .. "/" .. full.query .. "/" .. full.stub_idx .. "/" .. full.category_label, "Sluice/Sluice/1/Lexicon")
        end)
    end)
end)

TestRunner:test("an upcoming entry's card leads nowhere; a carried one's and a section's lead into their X-Ray", function()
    ferryTown()
    touched(function()
        local hit, c
        -- carried from an earlier book: the names in its text are this book's
        put({ characters = { person("Osric Fenn", nil, "Keeps the gate.") },
            __dormant = { carried(person("Orrin Blackwood", nil, "Taught Osric Fenn the knots.")) } })
        hit, c = cardOf("Orrin Blackwood")
        TestRunner:eq(hit.source, "carried")
        assert(XrayCard._popupPage(c, {}, XrayCard._linksOf(hit, c)):find("Taught " .. a(1, "Osric Fenn") .. " the knots.", 1, true))
        local other = hit.within.other({ item = hit.within.data.characters[1], category_key = "characters", category_label = "Cast" })
        TestRunner:eq(other.source .. " " .. other.name, "live Osric Fenn")
        -- a section's X-Ray: its own entries, and the section said on each card
        assert(ActionCache.set(DOC, "_xray_section:Ch. 4", assert(XrayParser.serialize({ characters = {
            person("Petra Lund", nil, "Hums with Jory Wick."), person("Jory Wick", nil, "Whistles.") } })),
            0.4, { model = "m", used_book_text = true, scope_label = "Ch. 4" }))
        hit = assert(XrayCard.resolve(DOC, "Petra Lund", { include_ahead = false }))
        other = hit.within.other({ item = hit.within.data.characters[2], category_key = "characters", category_label = "Cast" })
        TestRunner:eq(XrayCard._cardContent(other, {}).line, "From the section X-Ray: Ch. 4")
        TestRunner:eq(#other.within.data.characters, 2, "and from there on")
    end)
end)

TestRunner:test("an upcoming entry: nothing on its card leads on; its full entry does, to whom this book's X-Ray has, as the reader set it", function()
    ferryTown()
    local SDS, XrayPage = require("koassistant.storage.doc_settings"), require("koassistant.xray.xray_page")
    local saved = { SDS.resolve, XrayPage.show, XrayCard.show, ActionCache.getXrayLadder(DOC) }
    assert(ActionCache.saveXrayLadder(DOC, { { progress_decimal = 0.7, timestamp = 1700000700, result = assert(XrayParser.serialize({
        characters = { person("Hester Lune", "Cousin of Hollis", "Walks the salt line with Mira Dunmere and Ketil Roe.", { "Osric Fenn (debtor)" }),
            person("Ketil Roe", nil, "Counts the boats.") } })) } }))
    local ok, err = pcall(touched, function()
        local hit = assert(XrayCard.resolve(DOC, "Hester Lune", { position = 0.5 }))
        TestRunner:eq(hit.source, "ahead")
        local c = XrayCard._cardContent(hit, { stage = "sentence" })
        TestRunner:eq(c.connections, nil, "no connections before the reader asked for the entry")
        TestRunner:eq(XrayCard._linksOf(hit, c), nil, "and no link")
        local page, card, full
        SDS.resolve = function() return nil end
        XrayPage.show = function(opts) page = opts return {} end
        XrayCard.show = function(h, opts) card = { hit = h, opts = opts } end
        local features = {}
        XrayCard.showFullDetail(hit, { document_path = DOC, plugin = { settings = { readSetting = function() return features end } },
            on_full = function(h) full = h end })
        local html = XrayPage.html(page.blocks, NameLinks.new(page.names(XrayPage.text(page.blocks))))
        assert(html:find("with " .. a(1, "Mira Dunmere") .. " and Ketil Roe.", 1, true), "whom this X-Ray does not know is no link: " .. html)
        assert(html:find(a(2, "Osric Fenn"), 1, true), "whom she is connected with: " .. html)
        local function tap() card, full = nil, nil page.on_name({ item = hit.within.data.characters[3], category_key = "characters", category_label = "Cast" }, { x = 1 }) end
        tap()
        TestRunner:eq(card.hit.name .. "/" .. card.hit.source .. "/" .. card.opts.style, "Mira Dunmere/live/footnote")
        TestRunner:eq(card.opts.word_boxes[1].x, 1)
        card.opts.on_full(card.hit)
        TestRunner:eq(full.name, "Mira Dunmere", "and its full entry is the caller's")
        features = { xray_card_style = "popup", xray_card_length = "full" }
        tap()
        TestRunner:eq(card.opts.style .. "/" .. tostring(card.opts.card_length), "popup/full")
        features = { xray_card_landing = false }
        tap()
        assert(card == nil and full.name == "Mira Dunmere", "names open the full entry: at once")
        -- a caller that opens no other entry has no links
        XrayCard.showFullDetail(hit, { document_path = DOC })
        TestRunner:eq(page.names, nil)
    end)
    SDS.resolve, XrayPage.show, XrayCard.show = saved[1], saved[2], saved[3]
    ActionCache.saveXrayLadder(DOC, saved[4])
    if not ok then error(err, 0) end
end)

-- (proposed with B1067, on the list the maintainer said "ok carry on" to on 2026-12-25)
TestRunner:test("the popup's corner menu: how much this card shows, where that is a choice, and the picker its other doors open (B1106)", function()
    local BookSettings = require("koassistant.books.book_settings")
    local picker, saved = nil, BookSettings.showXrayMarkingPicker
    BookSettings.showXrayMarkingPicker = function(opts) picker = opts end
    local rungs = ActionCache.getXrayLadder(DOC)
    local ok, err = pcall(touched, function()
        cards("popup", function(style, now)
            local plugin, ui = {}, {}
            local function menu(name, more, position)
                local opts = { style = style, features = {}, plugin = plugin, ui = ui, document_path = DOC }
                for k, v in pairs(more or {}) do opts[k] = v end
                XrayCard.show(assert(XrayCard.resolve(DOC, name, { position = position, include_ahead = position ~= nil })), opts)
                local spec = now().spec
                TestRunner:eq(tostring(spec.kind) .. " " .. tostring(spec.own_shape) .. " " .. tostring(spec.keep), "xray true nil")
                local m, again = spec.menu(), function() end
                local rows = m.settings(again)
                if #rows == 0 then return m.title .. ": -" end
                TestRunner:eq(#rows .. " " .. #rows[1], "1 1")
                picker = nil
                rows[1][1].callback()
                assert(picker.plugin == plugin and picker.ui == ui and picker.document_path == DOC and picker.on_pick == again,
                    "of the card's book, and a pick shows the card again")
                return m.title .. ": " .. rows[1][1].text .. " (" .. picker.kind .. ")"
            end
            ferryTown()
            TestRunner:eq(menu("Osric Fenn"), "Osric Fenn: Card Shows: First sentence ▾ (card_length)")
            TestRunner:eq(menu("Osric Fenn", { card_length = "full" }), "Osric Fenn: Card Shows: Full entry ▾ (card_length)")
            TestRunner:eq(menu("Osric Fenn", { plugin = false }), "Osric Fenn: -", "nothing to write a setting with")
            -- a checkpoint past the reader's place: its cards have a setting of their own
            assert(ActionCache.saveXrayLadder(DOC, { { progress_decimal = 0.7, timestamp = 1700000700,
                result = assert(XrayParser.serialize({ characters = { person("Hester Lune", nil, "Walks the salt line.") } })) } }))
            TestRunner:eq(menu("Hester Lune", nil, 0.5), "Hester Lune: Upcoming Entity Cards: Name only, tap to show ▾ (ahead_card)")
            TestRunner:eq(menu("Hester Lune", { ahead_card = "entry" }, 0.5), "Hester Lune: Upcoming Entity Cards: First sentence ▾ (ahead_card)")
            TestRunner:eq(menu("Hester Lune", nil, 0.1), "Hester Lune: -", "far ahead: the name alone, however the card is set")
            put({ characters = { OLD, ELIAS } })
            TestRunner:eq(menu("the Keeper"), "the Keeper: -", "several, each in short, whatever is set")
        end)
    end)
    BookSettings.showXrayMarkingPicker = saved
    ActionCache.saveXrayLadder(DOC, rungs)
    if not ok then error(err, 0) end
end)

TestRunner:test("shown again after a change there: a card opened by a name through that name, any other as the entry it was, on the way it was (B1106)", function()
    local rungs, open = ActionCache.getXrayLadder(DOC), XrayCard.open
    local let_go, renewed, opened = 0, 0, nil
    XrayCard.open = function(hit, opts) opened = hit.name .. " " .. (opts.back and "after " .. opts.back.hit.name or opts.stage or "") end
    local ok, err = pcall(touched, function()
        cards("popup", function(style, now)
            ferryTown()
            local MinimalPopup = require("koassistant.ui.minimal_popup")
            MinimalPopup.windowBehind = function() return {}, function() let_go = let_go + 1 end end
            local function again()
                opened, let_go = nil, 0
                now().spec.again()
                TestRunner:eq(let_go, 1, "the window behind the old card goes")
                return tostring(opened) .. " / " .. renewed
            end
            XrayCard.show(assert(XrayCard.resolve(DOC, "Osric Fenn", { include_ahead = false })), { style = style, features = {},
                again = function() renewed = renewed + 1 end })
            TestRunner:eq(again(), "nil / 1", "looked up again")
            -- Edric's card, by his name on Osric's
            now().box.tap(1)
            TestRunner:eq(again(), "Edric Fenn after Osric Fenn / 1", "nobody tapped his name in the book")
            -- one that needs no lookup: a name in an entry's page
            XrayCard.show(assert(XrayCard.resolve(DOC, "Hollis", { include_ahead = false })), { style = style, features = {} })
            TestRunner:eq(again(), "Hollis  / 1")
            -- an upcoming entry whose first sentence was asked for keeps it
            assert(ActionCache.saveXrayLadder(DOC, { { progress_decimal = 0.7, timestamp = 1700000700,
                result = assert(XrayParser.serialize({ characters = { person("Hester Lune", nil, "Walks the salt line.") } })) } }))
            XrayCard.show(assert(XrayCard.resolve(DOC, "Hester Lune", { position = 0.5 })), { style = style, features = {},
                ahead_card = "name", again = function() renewed = renewed + 1 end })
            assert(not now().html:find("salt line", 1, true), now().html)
            now().full()
            assert(now().html:find("salt line", 1, true), now().html)
            TestRunner:eq(again(), "Hester Lune sentence / 1")
        end)
    end)
    XrayCard.open = open
    ActionCache.saveXrayLadder(DOC, rungs)
    if not ok then error(err, 0) end
end)

TestRunner:test("where a tap on a link does nothing no name looks like one; who it is connected with is still said", function()
    ferryTown()
    touched(function()
        local hit, c = cardOf("Osric Fenn")
        TestRunner:eq(XrayCard._linksOf(hit, c), nil)
        local page = XrayCard._popupPage(c, {}, nil)
        assert(not page:find("<a", 1, true) and page:find("Connections: Edric Fenn (father), Hollis (rival &lt;now&gt;), Mira Dunmere</span>", 1, true), page)
    end, { tap_to_follow_links = false })
    touched(function() TestRunner:eq(NameLinks.followed(), false, "nor on a reader with keys alone") end, nil, true)
end)

-- The footnote panel is KOReader's own widget: its page got none of the faces
-- the plugin's windows give Arabic, Hebrew and Devanagari text, and KOReader
-- hands MuPDF no folder to read a face from (the maintainer, 2026-11-21:
-- "arabic font not showing in the footnote popup, it is still the old fallback").
TestRunner:suite("the footnote panel's page takes the script faces")
local SF = require("koassistant.ui.script_fonts")
TestRunner:test("a card in a script the panel's font has is the plain page: no spans, no rules, no folder", function()
    local html, css, dir = XrayCard._footnotePage(
        { name = "Mira Fenn", kind = "Cast", body = "Rows the ferry.\n\nSignificance: She knows.", hint = "Tap for the full entry" }, {})
    assert(not has(html, "koa-arab") and not has(css, "@font-face") and dir == nil, "untouched")
    assert(has(html, "<b>Mira Fenn</b>"), html)
    assert(has(html, '<div class="koa-line">Rows the ferry.</div><div class="koa-line">Significance: She knows.</div>'),
        "each paragraph of the body is a block of its own: " .. html)
    local _h, _c, _d = XrayCard._footnotePage({ name = "Mira Fenn", kind = "Cast", body = "", hint = "Tap" }, {})
    assert(not has(_h, "koa-line"), "an empty body adds no block")
    _h = XrayCard._footnotePage({ name = "N", kind = "", body = "One line\nand its second line.", hint = "Tap" }, {})
    assert(has(_h, '<div class="koa-line">One line<br/>and its second line.</div>'), "a single line break stays inside its block: " .. _h)
end)
TestRunner:test("Arabic in the name and the text: the runs are marked, the face's rules join the style sheet, the folder is handed on", function()
    local saved_css = SF.css
    local asked
    SF.css = function(features, html)
        asked = { features = features, html = html }
        return "\n@font-face { font-family: 'KOA RTL'; src: url('naskh.ttf') }\n.koa-arab { font-family: 'KOA RTL', 'Noto Sans' }\n",
            "/fake/koassistant_fonts"
    end
    local features = { rtl_font = "Amiri" }
    local ok, html, css, dir = pcall(XrayCard._footnotePage,
        { name = "\216\185\217\132\217\138", kind = "Cast", line = nil,
          body = "\216\167\217\132\216\174\217\132\217\138\217\129\216\169 the fourth caliph.", hint = "Tap for the full entry" }, features)
    SF.css = saved_css
    assert(ok, tostring(html))
    assert(has(html, '<b><span class="koa-arab">\216\185\217\132\217\138</span></b>'), "the name's run is marked: " .. html)
    assert(has(html, '<span class="koa-arab">\216\167\217\132\216\174\217\132\217\138\217\129\216\169</span> the fourth caliph.'),
        "the text's run is marked and the English beside it is not")
    assert(has(css, ".koa-meta") and has(css, "@font-face") and has(css, ".koa-arab"), "the card's rules and the face's")
    TestRunner:eq(dir, "/fake/koassistant_fonts", "the folder MuPDF reads the face from")
    assert(asked and asked.features == features, "the reader's Arabic font is asked for with the reader's settings")
    assert(has(asked.html, "koa-arab"), "and with the marked page, so only the faces it uses are declared")
end)
TestRunner:test("with no face to give (the font set to None, a file gone) the page stays as it was", function()
    local saved_css = SF.css
    SF.css = function() return "", nil end
    local ok, html, css, dir = pcall(XrayCard._footnotePage,
        { name = "\216\185\217\132\217\138", kind = "Cast", body = "", hint = "Tap" }, { rtl_font = false })
    SF.css = saved_css
    assert(ok, tostring(html))
    assert(not has(html, "koa-arab") and not has(css, "@font-face") and dir == nil, "no span without a rule for it")
end)
-- KOReader justifies its footnote popup unless its own switch is off: every
-- card came out stretched to both edges, an Arabic one laid out from the left
-- (B1017, the maintainer, 2026-12-22: "should auto align left or right
-- depending on script"). The drawn page is in the headless s20_xray_card_popup.
TestRunner:suite("the card follows the reader's Alignment setting")
local AR = "\216\179\217\132\217\133\217\137"            -- one Arabic word
local AR3 = AR .. " " .. AR .. " " .. AR
TestRunner:test("the panel as shipped: the left side for English, the right side for each Arabic line", function()
    local html, css = XrayCard._footnotePage({ name = "Mira Fenn", kind = "Cast", line = "From The Salt Road",
        body = "Rows the ferry.", hint = "Tap" }, {})
    assert(has(css, "body { text-align: left; }"), css)
    assert(not has(html, "dir="), "an English card names no direction: " .. html)
    TestRunner:eq(select(2, XrayCard._footnotePage({ name = "N", kind = "", body = "B", hint = "H" }, nil)), css,
        "no settings at hand: as shipped")
    html, css = XrayCard._footnotePage({ name = AR, kind = "Cast", line = "From The Salt Road",
        body = AR3 .. ".\n\nSignificance: " .. AR3, hint = "Tap" }, { rtl_font = false })
    assert(has(css, "body { text-align: left; }"), css)
    assert(has(html, '<div dir="rtl"><b>' .. AR .. "</b> · Cast</div>"), "the name: " .. html)
    assert(has(html, '<div class="koa-line" dir="rtl">' .. AR3 .. ".</div>"), "the text: " .. html)
    assert(has(html, '<div class="koa-meta">From The Salt Road</div>') and has(html, '<div class="koa-meta">Tap</div>'),
        "the lines in the language of the menus stay at the left: " .. html)
end)
TestRunner:test("the reader's own pick: the page's rule, and the other keyword on a right-to-left line", function()
    local c = { name = AR, kind = "", body = AR3, hint = "Tap" }
    for pick, on_rtl in pairs({ left = "right", right = "left" }) do
        local html, css = XrayCard._footnotePage(c, { text_align = pick, rtl_font = false })
        assert(has(css, "body { text-align: " .. pick .. "; }"), css)
        assert(has(html, '<div class="koa-line" dir="rtl" style="text-align: ' .. on_rtl .. ';">'), pick .. ": " .. html)
    end
    local html, css = XrayCard._footnotePage(c, { text_align = "justify", rtl_font = false })
    assert(has(css, "body { text-align: justify; }") and has(html, '<div class="koa-line" dir="rtl">'), html)
end)
TestRunner:test("an Arabic name over an English entry stays on the entry's side, in both styles", function()
    local c = { name = AR3, kind = "Cast (Orchard warden)", body = "Guards the orchard by the sea.", hint = "Tap" }
    local line = AR3 .. "</%a+> · Cast %(Orchard warden%)"
    assert(XrayCard._footnotePage(c, { rtl_font = false }):find('^<div dir="ltr"><b>' .. line), "the panel")
    assert(XrayCard._popupPage(c, {}):find('^<p dir="ltr"><strong>' .. line), "the popup")
    c.body = AR3
    assert(XrayCard._popupPage(c, {}):find('^<p dir="rtl"><strong>' .. line), "over an Arabic entry: from the right")
    c.body = ""
    assert(XrayCard._popupPage(c, {}):find('^<p dir="rtl"><strong>' .. line), "a name alone: by the name")
    c.name, c.body = "Mira Fenn", AR3
    assert(XrayCard._popupPage(c, { text_align = "left" }):find('^<p dir="rtl" style="text%-align: right;">'),
        "a Latin name over an Arabic entry too, with the reader's own pick")
end)

TestRunner:suite("the panel's font folder")
TestRunner:test("the folder reaches the page widget the panel builds, and the widget's class is left as it was", function()
    local MOD = "ui/widget/scrollhtmlwidget"
    local saved_mod = package.loaded[MOD]
    local Base = { new = function(_class, o) return o or {} end }
    local Page = setmetatable({}, { __index = Base })
    package.loaded[MOD] = Page
    local built
    local ok, result = XrayCard._withFontFolder("/fake/koassistant_fonts", function()
        built = Page:new{ html_body = "x" }             -- as KOReader's FootnoteWidget builds its page
        return "the panel"
    end)
    assert(ok and result == "the panel", "the build's result comes back")
    TestRunner:eq(built.html_resource_directory, "/fake/koassistant_fonts", "the page got the folder")
    assert(rawget(Page, "new") == nil, "the class has no constructor of its own again")
    TestRunner:eq(Page:new{}.html_resource_directory, nil, "and a page built afterwards gets none")
    -- a widget that names its own folder keeps it
    XrayCard._withFontFolder("/fake/koassistant_fonts", function()
        built = Page:new{ html_body = "x", html_resource_directory = "/its/own" }
    end)
    TestRunner:eq(built.html_resource_directory, "/its/own", "a folder the widget set itself is not replaced")
    -- a build that fails still leaves the class as it was
    local ok2 = XrayCard._withFontFolder("/fake/koassistant_fonts", function() error("no panel") end)
    assert(ok2 == false and rawget(Page, "new") == nil, "restored after a failure")
    -- no folder: the class is not touched at all
    local touched = false
    setmetatable(Page, { __index = Base, __newindex = function(t, k, v) touched = true; rawset(t, k, v) end })
    local ok3, r3 = XrayCard._withFontFolder(nil, function() return 7 end)
    assert(ok3 and r3 == 7 and not touched, "nothing is wrapped when there is no folder")
    package.loaded[MOD] = saved_mod
end)

-- The popup style's card (B905): the same lines twice, as text for the Plain
-- Text view and as paragraphs for the Markdown view of the chat window that
-- draws it. An entry's words are data: read as Markdown, an underscore inside
-- a term set half a line in italics, a line that opens with a number became a
-- list, and a "<" swallowed what came after it.
TestRunner:suite("the popup style's card: an entry's words as written")
TestRunner:test("the name in bold with its kind, the line above the text, each line of the text a paragraph", function()
    local c = { name = "Mira Fenn", kind = "Cast (Ferrywoman)", line = "Carried from The Salt Road",
        body = "Rows the ferry.\n\nSignificance: She knows.\nA second line.", hint = "Tap for the full entry" }
    TestRunner:eq(XrayCard._popupPage(c),
        "<p><strong>Mira Fenn</strong> · Cast (Ferrywoman)</p>"
        .. '<p><span style="font-size:80%; color:#555555">Carried from The Salt Road</span></p>'
        .. "<p>Rows the ferry.</p><p>Significance: She knows.</p><p>A second line.</p>", "the page")
    TestRunner:eq(XrayCard._popupText(c),
        "**Mira Fenn** · Cast (Ferrywoman)\n\nCarried from The Salt Road\n\nRows the ferry.\n\nSignificance: She knows.\nA second line.",
        "the text")
    -- no kind, no line, no text
    TestRunner:eq(XrayCard._popupPage({ name = "Mira Fenn", kind = "", body = "", hint = "Tap" }), "<p><strong>Mira Fenn</strong></p>")
    TestRunner:eq(XrayCard._popupText({ name = "Mira Fenn", kind = "", body = "", hint = "Tap" }), "**Mira Fenn**")
end)
TestRunner:test("only bare paragraphs: the chat window's direction pass reads no other", function()
    local page = XrayCard._popupPage({ name = "N", kind = "K", line = "L", body = "One.\nTwo.", hint = "H", next_stage = "sentence" })
    local _all, opened = page:gsub("<p[ >]", "")
    local _bare, bare = page:gsub("<p>", "")
    assert(opened == 5 and bare == 5, "five paragraphs, none with an attribute: " .. page)
end)
TestRunner:test("marks that Markdown or HTML would read are shown as the entry has them", function()
    local c = { name = "max_tokens & <b>", kind = "Terms", body = "1. The max_tokens and min_tokens fields.\n# of *them*: a < b > c", hint = "Tap" }
    local page = XrayCard._popupPage(c)
    assert(has(page, "<strong>max_tokens &amp; &lt;b&gt;</strong>"), page)
    assert(has(page, "<p>1. The max_tokens and min_tokens fields.</p>"), "no list, no italics: " .. page)
    assert(has(page, "<p># of *them*: a &lt; b &gt; c</p>"), "no heading, no tag of the entry's making: " .. page)
    assert(not has(page, "<em>") and not has(page, "<ol>") and not has(page, "<h1>"), page)
end)
TestRunner:test("an upcoming entry: the triangle on the name line, and the staged card says what a tap does", function()
    local c = { name = "Hester", kind = "Cast", warn = true, line = "\u{26A0} From the next checkpoint (to 40%), may contain spoilers",
        body = "", hint = "Tap to show a one-line description", next_stage = "sentence" }
    local page = XrayCard._popupPage(c)
    assert(has(page, "<p>\u{26A0} <strong>Hester</strong> · Cast</p>"), page)
    assert(has(page, '#555555">Tap to show a one-line description</span></p>'), "the hint, small and grey: " .. page)
    assert(has(XrayCard._popupText(c), "\n\nTap to show a one-line description"), "and in the text")
    -- a card that is not staged carries no hint: the popup's own way to more is the tap itself
    c.next_stage = nil
    assert(not has(XrayCard._popupPage(c), "Tap to show"), "no hint")
    assert(not has(XrayCard._popupText(c), "Tap to show"), "no hint in the text")
end)

-- The line under a name in the X-Ray browser's lists (B906, B977): the start
-- of the entry's text as it runs on past its first sentence, and an own name
-- at its start is not said twice.
local ll = XrayCard.listLine
TestRunner:suite("listLine - the line under a name in the browser's lists")
TestRunner:test("the start of whatever text the entry has, past its first sentence", function()
    TestRunner:eq(ll({ description = "A crossing on the old road. It floods." }, "The Ford"),
        "A crossing on the old road. It floods.")
    TestRunner:eq(ll({ definition = "Reading knots as writing. Rare." }, "Runecraft"), "Reading knots as writing. Rare.")
    TestRunner:eq(ll({ significance = "Nobody can cross. The town waits." }, "The ford floods"),
        "Nobody can cross. The town waits.")
    TestRunner:eq(ll({ summary = "It is spent slowly. And never won back." }, "Trust"),
        "It is spent slowly. And never won back.")
end)
TestRunner:test("a first sentence of a few words does not end the line: the row still says who the entry is (B977)", function()
    TestRunner:eq(ll({ description = "Old Marn is now dead. He kept the ferry for forty years and taught Zora the knots." }, "Old Marn"),
        "\226\128\166 is now dead. He kept the ferry for forty years and taught Zora the knots.")
end)
TestRunner:test("one line holds no line break, and ends at a whole word where no row shows more", function()
    TestRunner:eq(ll({ description = "A crossing.\nIt floods.\n\nNobody minds." }, "The Ford"),
        "A crossing. It floods. Nobody minds.")
    TestRunner:eq(ll({ description = "A crossing.\194\160It floods." }, "The Ford"), "A crossing. It floods.")
    local long = string.rep("orchard ", 100)
    local line = ll({ description = long }, "X")
    TestRunner:eq(#line <= 220 + #"\226\128\166", true, "capped: " .. #line)
    TestRunner:eq(#line > 180, true, "and filled up to the cap: " .. #line)
    TestRunner:eq(line:sub(-(#"orchard\226\128\166")), "orchard\226\128\166")
end)
TestRunner:test("an entry with no text has no line", function()
    TestRunner:eq(ll({ name = "Zora" }, "Zora"), "")
    TestRunner:eq(ll({ description = "   " }, "Zora"), "")
    TestRunner:eq(ll(nil, "Zora"), "")
    TestRunner:eq(ll("not an entry", "Zora"), "")
end)
TestRunner:test("the entry's own name and a space at the start: the line starts after it, the cut marked", function()
    TestRunner:eq(ll({ description = "Tamsin Vael has come inland to mind the orchard. She is new." }, "Tamsin Vael"),
        "… has come inland to mind the orchard. She is new.")
    TestRunner:eq(ll({ description = "Zora  leads the crossing." }, "Zora"), "… leads the crossing.",
        "any run of spaces after the name goes with it")
end)
TestRunner:test("the capitals of A to Z aside", function()
    TestRunner:eq(ll({ description = "The Warden inspects the manifests." }, "the Warden"), "… inspects the manifests.")
    TestRunner:eq(ll({ description = "the warden inspects the manifests." }, "The Warden"), "… inspects the manifests.")
end)
TestRunner:test("only before a space: nothing is guessed about what follows a name", function()
    TestRunner:eq(ll({ description = "Vex, the grey cat, boards the warmest boat." }, "Vex"),
        "Vex, the grey cat, boards the warmest boat.", "a comma")
    TestRunner:eq(ll({ description = "Zora's crossing is the last." }, "Zora"), "Zora's crossing is the last.", "a possessive")
    TestRunner:eq(ll({ description = "Zora: the lead." }, "Zora"), "Zora: the lead.", "a colon")
    TestRunner:eq(ll({ description = "Zoran keeps the ford." }, "Zora"), "Zoran keeps the ford.", "a longer name")
    TestRunner:eq(ll({ description = "Runecraft (also knotwork) is reading knots." }, "Runecraft"),
        "… (also knotwork) is reading knots.", "a bracket after the space still reads on from the name")
end)
TestRunner:test("only the name as the row shows it", function()
    TestRunner:eq(ll({ description = "Jory drives the cart.", aliases = { "Jory" } }, "Jory Pell"),
        "Jory drives the cart.", "a shorter form of the name is another word")
    TestRunner:eq(ll({ description = "She leads. Zora is tired." }, "Zora"), "She leads. Zora is tired.",
        "a name later in the text")
    TestRunner:eq(ll({ description = "Zora leads." }, nil), "Zora leads.", "no name to compare")
    TestRunner:eq(ll({ description = "Zora leads." }, ""), "Zora leads.")
end)
TestRunner:test("a text that is the name and nothing more stays whole", function()
    TestRunner:eq(ll({ description = "Zora" }, "Zora"), "Zora")
    TestRunner:eq(ll({ description = "Zora " }, "Zora"), "Zora")
end)
TestRunner:test("names in other scripts: compared byte for byte, cut on a whole letter", function()
    -- an Arabic name, then a space
    local name = "\217\133\216\173\217\133\216\175"
    TestRunner:eq(ll({ description = name .. " \217\136\217\132\216\175." }, name),
        "… \217\136\217\132\216\175.")
    -- an accented capital is another letter to this rule: nothing is skipped
    TestRunner:eq(ll({ description = "\195\137lise sings." }, "\195\169lise"), "\195\137lise sings.")
    -- a name written without spaces after it (Japanese) is left alone
    local jp = "\233\171\152\230\169\139"
    TestRunner:eq(ll({ description = jp .. "\227\129\175\230\155\184\232\168\152\227\128\130" }, jp),
        jp .. "\227\129\175\230\155\184\232\168\152\227\128\130")
end)

TestRunner:test("a row that shows two lines: the text runs on past its first sentence", function()
    local item = { description = "Tamsin Vael has come inland to mind the orchard. She is new.\nNobody asked her." }
    TestRunner:eq(ll(item, "Tamsin Vael", 2), "… has come inland to mind the orchard. She is new.\nNobody asked her.")
    TestRunner:eq(ll(item, "Tamsin Vael", 1), ll(item, "Tamsin Vael"), "one line: as without a count")
    TestRunner:eq(ll(item, "Tamsin Vael", 1), "… has come inland to mind the orchard. She is new. Nobody asked her.",
        "one line: the same text, its line break a space")
    TestRunner:eq(ll({ description = "A crossing.\194\160It floods." }, "The Ford", 2), "A crossing. It floods.")
    TestRunner:eq(ll({ name = "Zora" }, "Zora", 2), "")
    -- cut where no row of two lines shows more, at a whole word, the cut marked
    local long = string.rep("orchard ", 100)
    local line = ll({ description = long }, "X", 2)
    TestRunner:eq(#line <= 520 + #"…", true, "capped: " .. #line)
    TestRunner:eq(#line > 400, true, "well past one sentence's cap")
    TestRunner:eq(line:sub(-(#"orchard…")), "orchard…")
end)
TestRunner:test("later news are paragraphs of their own: no empty line in a row of two", function()
    local item = { description = "The ferryman of the old crossing.\n\n45%: He sells the boat.\n\n60%: It sinks." }
    TestRunner:eq(ll(item, "Marn", 2), "The ferryman of the old crossing.\n45%: He sells the boat.\n60%: It sinks.")
    TestRunner:eq(ll(item, "Marn"), "The ferryman of the old crossing. 45%: He sells the boat. 60%: It sinks.")
    TestRunner:eq(XrayCard.matchLine(item, "Marn", require("koassistant.xray.xray_parser").searchMatcher("sinks"), 2),
        "60%: It sinks.", "a search's hit shows when it was")
end)

-- The line under a name in a list of search results (B906): the sentence
-- that holds the match, found by the search's own rule.
local ml = XrayCard.matchLine
local function holds(query) return require("koassistant.xray.xray_parser").searchMatcher(query) end
TestRunner:suite("matchLine - the line under a name in a list of search results")
TestRunner:test("a match near the start of the first sentence: the line every list shows", function()
    local item = { description = "Tamsin Vael has come inland to mind the orchard. She keeps bees." }
    TestRunner:eq(ml(item, "Tamsin Vael", holds("inland")), "… has come inland to mind the orchard. She keeps bees.")
    TestRunner:eq(ml(item, "Tamsin Vael", holds("inland")), ll(item, "Tamsin Vael"))
end)
TestRunner:test("a match in a later sentence: the line starts at that sentence and runs on", function()
    local item = { description = "Tamsin Vael has come inland to mind the orchard. She keeps bees. Nobody asks why." }
    TestRunner:eq(ml(item, "Tamsin Vael", holds("bees")), "She keeps bees. Nobody asks why.")
    TestRunner:eq(ml(item, "Tamsin Vael", holds("NOBODY")), "Nobody asks why.")
    -- a later sentence that opens with the name keeps it: only the first one stands under the name
    TestRunner:eq(ml({ description = "A warden. Tamsin Vael keeps bees." }, "Tamsin Vael", holds("bees")),
        "Tamsin Vael keeps bees.")
end)
TestRunner:test("a match far into a long sentence: the line starts a few words before it, the cut marked", function()
    local item = { description = "The warden of the northern orchard, who had kept its ledgers through three bad winters and one flood, sold the bees to a stranger from the coast. Nobody asked." }
    TestRunner:eq(ml(item, "The Warden", holds("stranger")),
        "… one flood, sold the bees to a stranger from the coast. Nobody asked.")
    -- a match of several words starts where its first word starts
    TestRunner:eq(ml(item, "The Warden", holds("bad winters")),
        "… its ledgers through three bad winters and one flood, sold the bees to a stranger from the coast. Nobody asked.")
    -- a match that ends within what a row shows starts at the sentence's start
    TestRunner:eq(ml(item, "The Warden", holds("northern")), ll(item, "The Warden"))
end)
TestRunner:test("the search's own folds find the sentence", function()
    local item = { description = "A ferryman. He was called O\226\128\153Brien by the crew." }
    TestRunner:eq(ml(item, "Fen", holds("o'brien")), "He was called O\226\128\153Brien by the crew.")
end)
TestRunner:test("no single sentence holds the match: the line every list shows", function()
    local item = { description = "She keeps bees. Nobody asks why." }
    TestRunner:eq(ml(item, "Tamsin", holds("bees. nobody")), "She keeps bees. Nobody asks why.")
end)
TestRunner:test("a sentence written without spaces is cut between letters, never inside one", function()
    local letter, name = "\230\151\165", "\233\171\152\230\169\139"
    local item = { description = string.rep(letter, 40) .. name .. "\227\128\130" }
    TestRunner:eq(ml(item, "X", holds(name)), "… " .. string.rep(letter, 10) .. name .. "\227\128\130")
end)
TestRunner:test("a row that shows two lines: the text runs on from the sentence that holds the match", function()
    local item = { description = "Tamsin Vael has come inland to mind the orchard. She keeps bees. Nobody asks why." }
    TestRunner:eq(ml(item, "Tamsin Vael", holds("inland"), 2),
        "… has come inland to mind the orchard. She keeps bees. Nobody asks why.")
    TestRunner:eq(ml(item, "Tamsin Vael", holds("bees"), 2), "She keeps bees. Nobody asks why.")
    TestRunner:eq(ml(item, "Tamsin Vael", holds("bees"), 1), "She keeps bees. Nobody asks why.",
        "one line: from the same sentence, as far as the row shows")
    -- a match that one line would lose is still in view in two, from the sentence's start
    local far = { description = "The warden of the northern orchard, who had kept its ledgers through three bad winters and one flood, sold the bees to a stranger from the coast. Nobody asked." }
    TestRunner:eq(ml(far, "X", holds("bad winters"), 2), far.description)
    TestRunner:eq(ml(far, "X", holds("bad winters"), 1),
        "… its ledgers through three bad winters and one flood, sold the bees to a stranger from the coast. Nobody asked.")
    -- and one further in than two lines hold starts a few words before it and runs on
    local deep = { description = string.rep("word ", 40) .. "then the stranger came. Nobody asked." }
    TestRunner:eq(ml(deep, "X", holds("stranger"), 2), "… word word word word then the stranger came. Nobody asked.")
    -- no rule to ask: as listLine with the same lines
    TestRunner:eq(ml({ description = "A crossing. It floods." }, "The Ford", nil, 2), "A crossing. It floods.")
end)
TestRunner:test("no text, or no rule to ask: as listLine", function()
    TestRunner:eq(ml({ name = "Zora" }, "Zora", holds("z")), "")
    TestRunner:eq(ml({ description = "A crossing. It floods." }, "The Ford", nil), "A crossing. It floods.")
    TestRunner:eq(ml({ description = "The Ford is a crossing. It floods." }, "The Ford"), "… is a crossing. It floods.")
end)
os.execute(string.format("rm -rf %q", TMP_ROOT))

print(string.format("\n  Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
