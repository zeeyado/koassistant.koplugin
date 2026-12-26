-- Unit tests for koassistant/xray/xray_parser.lua JSON extraction + shared unescaped-quote repair.

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
    return plugin_dir
end
local PLUGIN_DIR = setupPaths()
require("mock_koreader")

local XrayParser = require("koassistant.xray.xray_parser")

local TestRunner = { passed = 0, failed = 0 }
function TestRunner:suite(name) print(string.format("\n  [%s]", name)) end
function TestRunner:test(name, fn)
    local ok, err = pcall(fn)
    if ok then self.passed = self.passed + 1; print("    ✓ " .. name)
    else self.failed = self.failed + 1; print("    ✗ " .. name); print("      Error: " .. tostring(err)) end
end
function TestRunner:ok(v, msg) if not v then error(msg or "expected truthy") end end
function TestRunner:eq(a, b, msg)
    if a ~= b then error(string.format("%s: expected %q, got %q", msg or "eq", tostring(b), tostring(a))) end
end

TestRunner:suite("XrayParser.parse — well-formed")
TestRunner:test("raw fiction JSON", function()
    local d = XrayParser.parse('{"characters":[{"name":"Jack","description":"a man"}]}')
    TestRunner:ok(d); TestRunner:ok(d.characters)
end)
TestRunner:test("fenced JSON", function()
    local d = XrayParser.parse('```json\n{"characters":[{"name":"Wendy","description":"his wife"}]}\n```')
    TestRunner:ok(d); TestRunner:ok(d.characters)
end)
TestRunner:test("JSON with leading thinking text + trailing prose", function()
    local d = XrayParser.parse('Here is the X-Ray:\n```json\n{"characters":[{"name":"Danny","description":"the son"}]}\n```\nHope that helps.')
    TestRunner:ok(d); TestRunner:ok(d.characters)
end)

TestRunner:suite("XrayParser.parse — unescaped inner quotes (shared repair)")
TestRunner:test("raw double quotes in a description are recovered", function()
    local txt = '```json\n{"characters":[{"name":"Jack","description":"He says "all work and no play" repeatedly, echoing the "spirit" of the hotel."}]}\n```'
    local d, e = XrayParser.parse(txt)
    TestRunner:ok(d, "should recover via repair: " .. tostring(e))
    TestRunner:ok(d.characters)
    TestRunner:ok(d.characters[1].description:find("all work and no play"), "description content preserved")
end)
TestRunner:test("repair does not corrupt valid X-Ray", function()
    local d = XrayParser.parse('{"key_figures":[{"name":"Kant","description":"a philosopher"}],"core_concepts":[]}')
    TestRunner:ok(d); TestRunner:ok(d.key_figures)
end)

TestRunner:suite("bare-key repair (2026-08-25 large-text bench failure)")
TestRunner:test("a key missing its opening quote is recovered", function()
    local txt = '{\n  "characters": [\n    {"name": "Alice", "description": "a girl"}\n  ],\n  "conclusion": {\n    themes_resolved": ["pride"]\n  }\n}'
    local d, e = XrayParser.parse(txt)
    TestRunner:ok(d, "should recover via bare-key repair: " .. tostring(e))
    TestRunner:ok(d and d.conclusion and d.conclusion.themes_resolved, "the repaired key is present")
end)
TestRunner:test("a fully unquoted key before a structural value is recovered", function()
    local txt = '{\n  characters: [\n    {"name": "Alice", "description": "a girl"}\n  ]\n}'
    local d = XrayParser.parse(txt)
    TestRunner:ok(d and d.characters and d.characters[1].name == "Alice")
end)
TestRunner:test("a list's dash in front of a key goes, whatever the key's own quotes", function()
    local txt = '{\n  - "key_figures": [\n    {\n      "id": 41,\n      - "name": "Alice",\n      "identity": "A girl - no more."\n    }\n  ],'
        .. '\n  -locations: [\n    {"name": "The Hall"}\n  ],\n  "terminology": [\n    {\n      "term": "Chess",\n      -definition: "A game.",'
        .. '\n      - references": ["I", "II"]\n    }\n  ]\n}'
    local d, e = XrayParser.parse(txt)
    TestRunner:ok(d, "should recover via bare-key repair: " .. tostring(e))
    TestRunner:eq(d and d.key_figures[1].name, "Alice")
    TestRunner:eq(d and d.key_figures[1].identity, "A girl - no more.")
    TestRunner:eq(d and d.locations[1].name, "The Hall")
    TestRunner:eq(d and d.terminology[1].definition, "A game.")
    TestRunner:eq(d and #d.terminology[1].references, 2)
end)
TestRunner:test("a backslash in front of a key, a dash behind a comma, letters or a quote on an id's number", function()
    local d, e = XrayParser.parse('{"key_figures":[{"id":7,"name":"Alice","description":"A girl."}],\\"terminology":[{"id":8,"term":"Chess"}]}')
    TestRunner:ok(d, "a backslash: " .. tostring(e))
    TestRunner:eq(d and d.terminology[1].term, "Chess")
    d, e = XrayParser.parse('{\n  "key_figures": [\n    {\n      "id": 7,\n      "name": "Alice",-\n      "description": "A girl."\n    }\n  ]\n}')
    TestRunner:ok(d, "a dash: " .. tostring(e))
    TestRunner:eq(d and d.key_figures[1].description, "A girl.")
    d, e = XrayParser.parseUpdate('{"developments": [{"id": 4", "now": "She leaves."}, {"id": 10ji, "now": "He stays."}, {"id": 3jis}]}')
    TestRunner:ok(d, "the ids: " .. tostring(e))
    TestRunner:eq(d and d.developments[1].id, 4)
    TestRunner:eq(d and d.developments[2].id, 10)
    TestRunner:eq(d and d.developments[3].id, 3)
end)
TestRunner:test("... and nothing of that is touched where it is right", function()
    local JsonRepair = require("koassistant.core.json_repair")
    local s = '{"id": 4, "ids": ["4", 5], "text": "He wrote {\\"a\\": 1,\\"b\\": 2} - and,- so on", "of": {"id": "4b"}}'
    TestRunner:eq(JsonRepair.quoteBareKeys(s), s)
end)
TestRunner:test("a dash that belongs to a value stays", function()
    local JsonRepair = require("koassistant.core.json_repair")
    local s = '{\n  "list": [\n    -1,\n    -2\n  ],\n  "text": "one\n- two\n- three"\n}'
    TestRunner:eq(JsonRepair.quoteBareKeys(s), s)
end)
TestRunner:test("line-anchored: identifiers inside string values are untouched", function()
    local JsonRepair = require("koassistant.core.json_repair")
    local s = '{"characters":[{"name":"Alice","description":"she said\nquote\": no"}]}'
    TestRunner:eq(JsonRepair.quoteBareKeys('{"a": 1}'), '{"a": 1}')
    -- A bare word at line start followed by `":` IS the defect shape; inside a
    -- value it can only appear after a newline the model put in the string,
    -- which strict parsing already rejects. Valid JSON is never changed:
    local valid = '{\n  "name": "x",\n  "list": ["a", "b"]\n}'
    TestRunner:eq(JsonRepair.quoteBareKeys(valid), valid)
    TestRunner:ok(#JsonRepair.quoteBareKeys(s) >= #s)
end)

TestRunner:suite("round 28 — parse-time shape normalization (#90 field report)")
TestRunner:test("timeline of plain strings becomes {event} objects (fixes 'Unknown' rows)", function()
    local d = XrayParser.parse('{"characters":[{"name":"Jack"}],"timeline":["Jack arrives","The snow falls"]}')
    TestRunner:ok(d)
    TestRunner:eq(d.timeline[1].event, "Jack arrives")
    TestRunner:eq(XrayParser.getItemName(d.timeline[2], "timeline"), "The snow falls")
end)
TestRunner:test("connection objects coerce to 'Name (relationship)' strings", function()
    local d = XrayParser.parse('{"characters":[{"name":"Jack","connections":[{"name":"Wendy","relationship":"wife"},"Danny (son)"]}]}')
    TestRunner:ok(d)
    TestRunner:eq(d.characters[1].connections[1], "Wendy (wife)")
    TestRunner:eq(d.characters[1].connections[2], "Danny (son)")
end)
TestRunner:test("alias objects and numeric fields coerce; render survives (crash.log shape)", function()
    local d = XrayParser.parse('{"characters":[{"name":"Jack","role":{"description":"Protagonist"},"aliases":[{"name":"The Caretaker"}]}],"current_state":{"summary":{"text":"Deep winter"},"conflicts":[{"name":"Cabin fever"}]}}')
    TestRunner:ok(d)
    TestRunner:eq(d.characters[1].role, "Protagonist")
    TestRunner:eq(d.characters[1].aliases[1], "The Caretaker")
    TestRunner:eq(d.current_state.summary, "Deep winter")
    TestRunner:eq(d.current_state.conflicts[1], "Cabin fever")
    local ok, md = pcall(XrayParser.renderToMarkdown, d, "The Overlook", "35%")
    TestRunner:ok(ok, "render must not crash: " .. tostring(md))
    TestRunner:ok(md:find("The Caretaker", 1, true), "alias rendered")
end)
TestRunner:test("map-instead-of-array category salvaged, keys become names", function()
    local d = XrayParser.parse('{"characters":{"Jack":{"role":"Protagonist"},"Wendy":{"role":"Supporting"}}}')
    TestRunner:ok(d)
    TestRunner:eq(#d.characters, 2)
    TestRunner:eq(d.characters[1].name, "Jack") -- sorted for stability
end)
TestRunner:test("a category that is no list holds no entry: a word, a number, null", function()
    local d = XrayParser.parse('{"type":"fiction","characters":[{"name":"Jack"}],"locations":"","themes":"none","lexicon":3,"timeline":true}')
    TestRunner:ok(d)
    for _i, cat in ipairs(XrayParser.getCategories(d)) do
        TestRunner:eq(type(cat.items) == "table" and #cat.items, cat.key == "characters" and 1 or 0, cat.key)
    end
    TestRunner:eq(XrayParser.buildEntityIndex(d), "characters: Jack")
end)
TestRunner:test("string current_state becomes {summary}; background arrays keep their shape", function()
    local d = XrayParser.parse('{"characters":[{"name":"Jack","background":[{"source":"Vol 1","text":"He was a teacher.","file":"/books/v1.epub"},{"bogus":true}]}],"current_state":"All is calm."}')
    TestRunner:ok(d)
    TestRunner:eq(d.current_state.summary, "All is calm.")
    TestRunner:eq(#d.characters[1].background, 1, "malformed background line dropped")
    TestRunner:eq(d.characters[1].background[1].file, "/books/v1.epub")
end)

TestRunner:suite("round 28 — hasEntityContent / dropModelBackground / merge belt")
TestRunner:test("hasEntityContent: lone current_state is NOT a usable create", function()
    local d = XrayParser.parse('{"current_state":{"summary":"Nine years past, at the northern front..."}}')
    TestRunner:ok(d, "current_state-only still parses")
    TestRunner:ok(not XrayParser.hasEntityContent(d), "but holds no entity content")
    local d2 = XrayParser.parse('{"characters":[{"name":"Almark"}]}')
    TestRunner:ok(XrayParser.hasEntityContent(d2))
end)
TestRunner:test("dropModelBackground strips echoed background from a response", function()
    local d = XrayParser.parse('{"characters":[{"name":"Jack","background":[{"source":"Vol 4","text":"echoed junk"}]}]}')
    XrayParser.dropModelBackground(d)
    TestRunner:eq(d.characters[1].background, nil)
end)
TestRunner:test("merge: a rewrite carrying background NEVER replaces the stored lines", function()
    local old = XrayParser.parse('{"characters":[{"name":"Jack","description":"old","background":[{"source":"Vol 1","text":"mechanical truth"}]}]}')
    local new = XrayParser.parse('{"characters":[{"name":"Jack","description":"new","background":[{"source":"Vol 4","text":"model echo"}]}]}')
    local merged = XrayParser.merge(old, new)
    TestRunner:eq(merged.characters[1].description, "new", "rewrite lands")
    TestRunner:eq(#merged.characters[1].background, 1)
    TestRunner:eq(merged.characters[1].background[1].text, "mechanical truth")
end)

TestRunner:suite("rename fold — reverse-alias bridge (device case 2026-08-14)")
TestRunner:test("new entry bridging an old primary name folds as a rename", function()
    local old = XrayParser.parse('{"characters":[{"name":"Mara Ellison","role":"Supporting","description":"old text","connections":["Tomas Cole (husband)"],"background":[{"source":"Vol 1","text":"kept"}]}]}')
    local new = XrayParser.parse('{"characters":[{"name":"Mara Cole","aliases":["Mara Ellison"],"description":"new text","connections":["Jules Renn (lover)"]}]}')
    local merged = XrayParser.merge(old, new)
    TestRunner:eq(#merged.characters, 1, "one entity, not a split")
    TestRunner:eq(merged.characters[1].name, "Mara Cole", "new name is primary")
    TestRunner:eq(merged.characters[1].description, "new text")
    local aliases = table.concat(merged.characters[1].aliases or {}, "|")
    TestRunner:ok(aliases:find("Mara Ellison", 1, true) ~= nil, "old name rides in aliases")
    local conns = table.concat(merged.characters[1].connections or {}, "|")
    TestRunner:ok(conns:find("Tomas Cole", 1, true) ~= nil, "old connections union in")
    TestRunner:ok(conns:find("Jules Renn", 1, true) ~= nil, "new connections lead")
    TestRunner:eq(merged.characters[1].background[1].text, "kept", "stored background survives the fold")
end)
TestRunner:test("fold union: bare connection yields to the annotated variant", function()
    local old = XrayParser.parse('{"characters":[{"name":"Mara Ellison","connections":["Tomas Cole (husband)"]}]}')
    local new = XrayParser.parse('{"characters":[{"name":"Mara Cole","aliases":["Mara Ellison"],"connections":["Tomas Cole","Jules Renn"]}]}')
    local merged = XrayParser.merge(old, new)
    local conns = merged.characters[1].connections
    TestRunner:eq(#conns, 2, "bare duplicate dropped")
    local joined = table.concat(conns, "|")
    TestRunner:ok(joined:find("Tomas Cole (husband)", 1, true) ~= nil, "annotated variant survives")
    TestRunner:ok(joined:find("Jules Renn", 1, true) ~= nil)
end)
TestRunner:test("single-word bridge does NOT fold (short-form collision guard)", function()
    local old = XrayParser.parse('{"characters":[{"name":"Zed","description":"a porter"}]}')
    local new = XrayParser.parse('{"characters":[{"name":"Zed Amari","aliases":["Zed"],"description":"a general"}]}')
    local merged = XrayParser.merge(old, new)
    TestRunner:eq(#merged.characters, 2, "appended, dedup-scan material")
end)
TestRunner:test("ambiguous bridge (two old entries matched) does NOT fold", function()
    local old = XrayParser.parse('{"characters":[{"name":"Mara Ellison"},{"name":"Mara Quinn"}]}')
    local new = XrayParser.parse('{"characters":[{"name":"Mara Cole","aliases":["Mara Ellison","Mara Quinn"]}]}')
    local merged = XrayParser.merge(old, new)
    TestRunner:eq(#merged.characters, 3, "appended on ambiguity")
end)
TestRunner:test("never-merge pair blocks the fold", function()
    local old = XrayParser.parse('{"characters":[{"name":"Mara Ellison"}]}')
    local new = XrayParser.parse('{"characters":[{"name":"Mara Cole","aliases":["Mara Ellison"]}]}')
    local merged = XrayParser.merge(old, new,
        { never_pairs = { { "Mara Cole", "Mara Ellison" } } })
    TestRunner:eq(#merged.characters, 2, "reader ruling wins over the bridge")
end)
TestRunner:test("forward alias match still wins over the rename fold", function()
    -- Delta re-emits a stored alias as its main name: identity stays the
    -- old entry's (the 2026-08-09 rule), rename fold must not interfere
    local old = XrayParser.parse('{"characters":[{"name":"Mara Cole","aliases":["Mara Ellison"],"description":"kept identity"}]}')
    local new = XrayParser.parse('{"characters":[{"name":"Mara Ellison","description":"rewrite"}]}')
    local merged = XrayParser.merge(old, new)
    TestRunner:eq(#merged.characters, 1)
    TestRunner:eq(merged.characters[1].name, "Mara Cole", "primary name preserved")
end)

TestRunner:suite("round 28 — mergeBackground file identity")
TestRunner:test("same file under two drifted labels collapses to one line", function()
    local merged = XrayParser.mergeBackground(
        { { source = "アルマーク４　武術大会編", text = "old", file = "/b/v4.epub" } },
        { { source = "アルマーク 04 武術大会編 (MFブックス)", text = "new", file = "/b/v4.epub" } })
    TestRunner:eq(#merged, 1)
    TestRunner:eq(merged[1].text, "new")
end)
TestRunner:test("legacy line gains the file key from its successor; label-only still dedupes", function()
    local merged = XrayParser.mergeBackground(
        { { source = "Vol 1", text = "old" } },
        { { source = "Vol 1", text = "new", file = "/b/v1.epub" } })
    TestRunner:eq(#merged, 1)
    TestRunner:eq(merged[1].file, "/b/v1.epub")
    TestRunner:eq(merged[1].text, "new")
end)
TestRunner:test("two DIFFERENT files sharing one label stay separate", function()
    local merged = XrayParser.mergeBackground(
        { { source = "Collected", text = "a", file = "/b/one.epub" } },
        { { source = "Collected", text = "b", file = "/b/two.epub" } })
    TestRunner:eq(#merged, 2)
end)

TestRunner:suite("round 28 — isEmptyDelta (no-overlap merges are an ANSWER)")
TestRunner:test("content-free JSON is recognized, in every shape a model emits", function()
    for _idx, s in ipairs({ "{}", '{"background_updates": []}', '{"characters": []}',
        '```json\n{"background_updates": []}\n```', '{"background_updates": [], "characters": []}' }) do
        TestRunner:ok(XrayParser.isEmptyDelta(s), "empty: " .. s:gsub("\n", "\\n"))
    end
end)
TestRunner:test("anything with real content is NOT empty", function()
    for _idx, s in ipairs({ '{"background_updates": [{"name":"X","background":"y"}]}',
        '{"characters":[{"name":"Jack"}]}', '{"error":"I cannot do this"}',
        "These two books share nothing.", "" }) do
        TestRunner:ok(not XrayParser.isEmptyDelta(s), "not empty: " .. s)
    end
end)
TestRunner:test("the empty delta the merge prompt asks for still PARSES as valid data", function()
    -- Both facts matter: parse() accepts it (so a merge that returns it is not
    -- an error), and isEmptyDelta flags it (so the caller reports "no overlap")
    local d = XrayParser.parse('{"background_updates": []}')
    TestRunner:ok(d, "parses")
    TestRunner:ok(XrayParser.isEmptyDelta('{"background_updates": []}'), "and is flagged empty")
end)

TestRunner:suite("an answer with two faults, and one that is no X-Ray")
TestRunner:test("a bracket or a key's quote gone, and quotes inside a text", function()
    local text = '"characters": [{"name": "Mara", "description": "She says "no" and rows."}]'
    for _i, s in ipairs({ '{"type": "fiction", ' .. text, '{"type": "fiction", ' .. text .. "}}",
            '{\n"type": "fiction",\n' .. text:sub(2) .. "}" }) do
        TestRunner:eq((XrayParser.parse(s) or { characters = { {} } }).characters[1].description, 'She says "no" and rows.')
    end
end)
TestRunner:test("another object is none, whatever had to be mended to read it", function()
    for _i, s in ipairs({ '{"foo": [{"bar": 1}]}', '{"foo": [{"bar": 1}]', '{"foo": [{"bar": 1}]}}', '{\nfoo": [{"bar": 1}]\n}' }) do
        TestRunner:eq(XrayParser.parse(s), nil)
    end
end)

TestRunner:suite("round 28 — stripForPromptJSON")
TestRunner:test("background and dormant stripped; entities and state kept", function()
    local src = '{"characters":[{"name":"Jack","description":"kept","background":[{"source":"Vol 1","text":"hidden"}]}],"current_state":{"summary":"kept"},"__dormant":[{"name":"Ghost","category":"characters"}]}'
    local out = XrayParser.stripForPromptJSON(src)
    TestRunner:ok(not out:find("hidden", 1, true), "background gone")
    TestRunner:ok(not out:find("__dormant", 1, true), "ledger gone")
    TestRunner:ok(out:find("kept", 1, true), "content kept")
end)
TestRunner:test("prose and background-free JSON pass through untouched", function()
    local prose = "This recap has a background section in prose."
    TestRunner:eq(XrayParser.stripForPromptJSON(prose), prose)
    local plain = '{"characters":[{"name":"Jack"}]}'
    TestRunner:eq(XrayParser.stripForPromptJSON(plain), plain)
end)

TestRunner:suite("2026-08-09 — alias-aware delta merge (rename/dedup hardening)")
TestRunner:test("delta re-emitting an alias folds into the entry, identity kept", function()
    local old = { characters = { { name = "Andrew", aliases = { "Andy" },
        description = "old", background = { { source = "Vol 1", text = "b" } } } } }
    local new = { characters = { { name = "Andy", description = "new" } } }
    local merged = XrayParser.merge(old, new)
    TestRunner:eq(#merged.characters, 1, "no duplicate created")
    TestRunner:eq(merged.characters[1].name, "Andrew", "main name preserved")
    TestRunner:eq(merged.characters[1].description, "new", "content updated")
    TestRunner:ok(merged.characters[1].background, "background carried")
    TestRunner:eq(merged.characters[1].aliases[1], "Andy", "alias set survives")
end)
TestRunner:test("a main name always beats another entry's alias", function()
    local old = { characters = {
        { name = "Bob", description = "1" },
        { name = "Carl", aliases = { "Bob" }, description = "2" } } }
    local new = { characters = { { name = "Bob", description = "upd" } } }
    local merged = XrayParser.merge(old, new)
    TestRunner:eq(#merged.characters, 2, "both entries live")
    TestRunner:eq(merged.characters[1].description, "upd", "real Bob updated")
    TestRunner:eq(merged.characters[2].description, "2", "Carl untouched")
end)
TestRunner:test("stored aliases survive a rewrite that drops them", function()
    local old = { characters = { { name = "Ana", aliases = { "The Girl" }, description = "o" } } }
    local new = { characters = { { name = "Ana", description = "n" } } }
    local merged = XrayParser.merge(old, new)
    TestRunner:eq(merged.characters[1].aliases[1], "The Girl", "absorbed alias kept")
end)
TestRunner:test("an unknown name still appends", function()
    local old = { characters = { { name = "Ana", description = "o" } } }
    local new = { characters = { { name = "Zed", description = "z" } } }
    local merged = XrayParser.merge(old, new)
    TestRunner:eq(#merged.characters, 2, "appended")
end)

TestRunner:suite("2026-08-09 — renameItem (Manage ▸ Rename)")
TestRunner:test("renames and pushes the old name onto the front of aliases", function()
    local data = { characters = { { name = "Andy", aliases = { "kid" }, description = "d" } } }
    TestRunner:ok(XrayParser.renameItem(data, "characters", "Andy", "Andrew"))
    TestRunner:eq(data.characters[1].name, "Andrew")
    TestRunner:eq(data.characters[1].aliases[1], "Andy")
    TestRunner:eq(data.characters[1].aliases[2], "kid")
end)
TestRunner:test("the new name stops being an alias of itself", function()
    local data = { characters = { { name = "Andy", aliases = { "Andrew" } } } }
    TestRunner:ok(XrayParser.renameItem(data, "characters", "Andy", "Andrew"))
    TestRunner:eq(data.characters[1].name, "Andrew")
    TestRunner:eq(#data.characters[1].aliases, 1)
    TestRunner:eq(data.characters[1].aliases[1], "Andy")
end)
TestRunner:test("ambiguous names are refused", function()
    local data = { characters = { { name = "Andy" }, { name = "Andy" } } }
    TestRunner:ok(not XrayParser.renameItem(data, "characters", "Andy", "Andrew"))
end)
TestRunner:test("missing name / same name are refused", function()
    local data = { characters = { { name = "Andy" } } }
    TestRunner:ok(not XrayParser.renameItem(data, "characters", "Nobody", "X"))
    TestRunner:ok(not XrayParser.renameItem(data, "characters", "Andy", "Andy"))
end)
TestRunner:test("term-named categories rename their term field", function()
    local data = { technical_terms = { { term = "Grok", description = "d" } } }
    TestRunner:ok(XrayParser.renameItem(data, "technical_terms", "Grok", "Grokking"))
    TestRunner:eq(data.technical_terms[1].term, "Grokking")
    TestRunner:eq(data.technical_terms[1].aliases[1], "Grok")
end)

TestRunner:suite("2026-08-09 — addItemAliases (Manage ▸ Link)")
TestRunner:test("adds missing handles, dedupes case-insensitively, skips own name", function()
    local data = { characters = { { name = "Mira", aliases = { "The Keeper" } } } }
    TestRunner:ok(XrayParser.addItemAliases(data, "characters", "Mira",
        { "the keeper", "Mira", "Mira Alvsund" }))
    TestRunner:eq(#data.characters[1].aliases, 2)
    TestRunner:eq(data.characters[1].aliases[2], "Mira Alvsund")
end)
TestRunner:test("found-but-nothing-new still reports ok (link already recorded)", function()
    local data = { characters = { { name = "Mira", aliases = { "The Keeper" } } } }
    TestRunner:ok(XrayParser.addItemAliases(data, "characters", "Mira", { "The Keeper" }))
    TestRunner:eq(#data.characters[1].aliases, 1)
end)
TestRunner:test("ambiguous and missing names are refused", function()
    local data = { characters = { { name = "Ana" }, { name = "Ana" } } }
    TestRunner:ok(not XrayParser.addItemAliases(data, "characters", "Ana", { "X" }))
    TestRunner:ok(not XrayParser.addItemAliases(data, "characters", "Nobody", { "X" }))
end)

TestRunner:suite("slice 2 — foldExactHandles / matchExactHandle (route index)")
TestRunner:test("name and alias hit, case-insensitive; substrings do not", function()
    local data = { characters = { { name = "Elena Voss", aliases = { "The Master" } } } }
    local set = {}
    XrayParser.foldExactHandles(data, set)
    TestRunner:ok(XrayParser.matchExactHandle(set, "elena voss"))
    TestRunner:ok(XrayParser.matchExactHandle(set, "THE MASTER"))
    TestRunner:ok(not XrayParser.matchExactHandle(set, "Voss"))
    TestRunner:ok(not XrayParser.matchExactHandle(set, "of"))
    TestRunner:ok(not XrayParser.matchExactHandle(set, ""))
end)
TestRunner:test("singleton categories are skipped", function()
    local data = { current_state = { { name = "Reading chapter 3" } } }
    local set = {}
    XrayParser.foldExactHandles(data, set)
    TestRunner:ok(not XrayParser.matchExactHandle(set, "Reading chapter 3"))
end)
TestRunner:test("parenthetical-stripped variant folds (marked text = selectable text)", function()
    -- Device 2026-08-14: "Signal fire (beacon)" was marked as
    -- "Poison container" (collectSearchTerms strips the parenthetical) but
    -- selecting those words missed the raw-handle-only route index
    local data = { locations = { { name = "Signal fire (beacon)" } } }
    local set = {}
    XrayParser.foldExactHandles(data, set)
    TestRunner:ok(XrayParser.matchExactHandle(set, "signal fire"))
    TestRunner:ok(XrayParser.matchExactHandle(set, "Signal fire (beacon)"))
    TestRunner:ok(XrayParser.matchExactHandle(set, "  signal   fire "))
    TestRunner:ok(not XrayParser.matchExactHandle(set, "beacon"))
end)
TestRunner:test("Arabic: article-stripped QUERY matches unstripped handle (searchAll parity)", function()
    local data = { characters = { { name = "نجمة" } } }
    local set = {}
    XrayParser.foldExactHandles(data, set)
    -- query "النجمة" strips to "نجمة" (query side only, like searchAll exact)
    TestRunner:ok(XrayParser.matchExactHandle(set, "النجمة"))
    -- handle side is never stripped: handle "النار" does not match query "نار"
    local set2 = {}
    XrayParser.foldExactHandles({ characters = { { name = "النار" } } }, set2)
    TestRunner:ok(not XrayParser.matchExactHandle(set2, "نار"))
end)

TestRunner:suite("B338 — exact search reads the names the marks underline")
TestRunner:test("a bracketed name answers to its bracket-less form", function()
    -- Device 2026-09-28: the underline sends "الله", the entry is named with
    -- a same-script gloss in brackets; the card's exact search missed it
    local data = { characters = { { name = "الله (رب السماوات والأرض)" } } }
    local r = XrayParser.searchAll(data, "الله", { exact = true })
    TestRunner:eq(#r, 1, "one hit")
    TestRunner:eq(r[1].match_field, "name")
    TestRunner:eq(#XrayParser.searchAll(data, "الله (رب السماوات والأرض)", { exact = true }), 1,
        "the full name still hits")
    TestRunner:eq(#XrayParser.searchAll(data, "رب السماوات والأرض", { exact = true }), 0,
        "a same-script bracketed part is a gloss, never a name")
end)
TestRunner:test("a bracketed part in another script is a name (Tokyo (東京))", function()
    local data = { locations = { { name = "Tokyo (東京)" } } }
    TestRunner:eq(#XrayParser.searchAll(data, "東京", { exact = true }), 1)
    TestRunner:eq(#XrayParser.searchAll(data, "tokyo", { exact = true }), 1)
    TestRunner:eq(#XrayParser.searchAll(data, "Signal", { exact = true }), 0)
    local set = {}
    XrayParser.foldExactHandles(data, set)
    TestRunner:ok(XrayParser.matchExactHandle(set, "東京"), "the route index agrees")
end)
TestRunner:test("aliases fold the same way and report as aliases", function()
    local data = { characters = { { name = "Maryam", aliases = { "Umm Isa (أم عيسى)" } } } }
    local r = XrayParser.searchAll(data, "أم عيسى", { exact = true })
    TestRunner:eq(#r, 1)
    TestRunner:eq(r[1].match_field, "alias")
    TestRunner:eq(#XrayParser.searchAll(data, "umm isa", { exact = true }), 1)
end)
TestRunner:test("two entries sharing a bracket-less name both hit (the chooser gets both)", function()
    local data = { characters = { { name = "Anna (the elder)" }, { name = "Anna (the younger)" } } }
    TestRunner:eq(#XrayParser.searchAll(data, "Anna", { exact = true }), 2)
end)
TestRunner:test("the carried list folds the same forms", function()
    local data = { [XrayParser.DORMANT_KEY] = {
        { name = "الله (رب السماوات والأرض)", category = "characters" },
        { name = "Maryam", aliases = { "Tokyo (東京)" }, category = "characters" },
    } }
    local s = XrayParser.searchLedger(data, "الله", { exact = true })
    TestRunner:eq(#s, 1)
    TestRunner:eq(s[1].match_field, "name")
    local a = XrayParser.searchLedger(data, "東京", { exact = true })
    TestRunner:eq(#a, 1)
    TestRunner:eq(a[1].match_field, "alias")
    local set = {}
    XrayParser.foldLedgerHandles(data, set)
    TestRunner:ok(XrayParser.matchExactHandle(set, "東京"))
end)
TestRunner:test("every underline's tap text opens its own entry (marks = card)", function()
    -- What a tap sends is matchTermSet's source for the matched form; the
    -- card resolves it with searchAll exact. Every source must find its entry.
    local data = { characters = {
        { name = "الله (رب السماوات والأرض)", aliases = { "الرحمن" } },
        { name = "Tokyo (東京)" },
        { name = "The Wise Old Man", aliases = { "Anna (the elder)" } },
        { name = "Signal fire (beacon)" },
    } }
    for _i, item in ipairs(data.characters) do
        local set = XrayParser.matchTermSet(item)
        TestRunner:ok(set, "term set for " .. item.name)
        for _form, text in pairs(set.source) do
            local found = false
            for _k, r in ipairs(XrayParser.searchAll(data, text, { exact = true })) do
                if r.item == item then found = true end
            end
            TestRunner:ok(found, "tap text '" .. text .. "' opens " .. item.name)
        end
    end
end)

TestRunner:suite("B266 — cross-entity containment")
local B266_DATA = {
    characters = {
        { name = "Stanley Kubrick", aliases = { "Kubrick" } },
        { name = "Vivian Kubrick" },
        { name = "Christiane Kubrick", aliases = { "Mrs. Kubrick" } },
        { name = "Jack" },
    },
    timeline = { { event = "Kubrick Estate sale" } }, -- excluded category
}
TestRunner:test("containingMatchHandles: other entities' longer names, own forms excluded", function()
    local h = XrayParser.containingMatchHandles(B266_DATA, B266_DATA.characters[1])
    local set = {}
    for _i, x in ipairs(h) do set[x] = true end
    TestRunner:ok(set["vivian kubrick"])
    TestRunner:ok(set["christiane kubrick"])
    TestRunner:ok(set["mrs. kubrick"])
    TestRunner:ok(not set["stanley kubrick"]) -- own long form
    TestRunner:ok(not set["kubrick estate sale"]) -- timeline never counts
    TestRunner:eq(XrayParser.containingMatchHandles(B266_DATA, B266_DATA.characters[4]), nil)
end)
TestRunner:test("countItemOccurrences: hits inside a longer handle are the other entity's", function()
    local text = "kubrick spoke. vivian kubrick filmed it, and christiane kubrick painted. kubrick left."
    local item = B266_DATA.characters[1]
    TestRunner:eq(XrayParser.countItemOccurrences(item, text), 4)
    TestRunner:eq(XrayParser.countItemOccurrences(item, text,
        XrayParser.containingMatchHandles(B266_DATA, item)), 2)
    -- The longer entity keeps its own count
    TestRunner:eq(XrayParser.countItemOccurrences(B266_DATA.characters[2], text), 1)
end)
TestRunner:suite("slice 2 — collectSearchTerms / buildMarkEntities")
TestRunner:test("terms: parenthetical strip, dedupe, substring-minimal set", function()
    local terms, dropped = XrayParser.collectSearchTerms({
        name = "Jean Valjean", aliases = { "Valjean", "Theosis (Deification)" } })
    local texts = {}
    for _i, t in ipairs(terms) do texts[t.text] = true end
    TestRunner:ok(texts["Valjean"])
    TestRunner:ok(not texts["Jean Valjean"]) -- contains "Valjean", dropped
    TestRunner:ok(texts["Theosis"])
    -- The dropped longer variant rides the second return (for span painting)
    TestRunner:eq(#dropped, 1)
    TestRunner:eq(dropped[1].text, "Jean Valjean")
end)
TestRunner:test("mark entities: dropped long variants included, longest-first", function()
    -- A short alias contained in the full name: counting keeps only the
    -- short form, but the MARKS term set must carry the full name first so
    -- the widest form present at an occurrence is the one that paints
    local data = {
        characters = { { name = "Corvan Aldous Merek", aliases = { "Aldous" } } },
    }
    local ents = XrayParser.buildMarkEntities(data)
    TestRunner:eq(#ents, 1)
    local texts = {}
    for _i, t in ipairs(ents[1].terms) do texts[#texts + 1] = t.text end
    TestRunner:eq(#texts, 2)
    TestRunner:eq(texts[1], "Corvan Aldous Merek")
    TestRunner:eq(texts[2], "Aldous")
    -- Long variant carries a presence-check norm like every other term
    TestRunner:eq(ents[1].terms[1].norm, "corvan aldous merek")
end)
TestRunner:test("suggestAliasTargets: word overlap ranks, excluded cats out (ref #63)", function()
    local data = {
        characters = { { name = "Mara Ellison", aliases = { "Mara" } }, { name = "Tomas Cole" } },
        timeline = { { event = "Mara arrives" } },
    }
    local s = XrayParser.suggestAliasTargets(data, "Mara Cole", 6)
    TestRunner:eq(#s, 2)
    TestRunner:eq(s[1].item.name, "Mara Ellison") -- shared given name ranks first
    TestRunner:eq(s[2].item.name, "Tomas Cole")   -- shared surname second
    -- The timeline event containing "Mara" is never a target
    -- A fully novel single-word handle gives no signal
    TestRunner:eq(#XrayParser.suggestAliasTargets(data, "Quorra"), 0)
end)
TestRunner:test("mark entities: families mapped, excluded categories out, norms present", function()
    local data = {
        characters = { { name = "Mira", description = "d" } },
        locations = { { name = "Oslo" } },
        timeline = { { event = "Mira arrives in Oslo" } },
    }
    local ents = XrayParser.buildMarkEntities(data)
    local by_name = {}
    for _i, e in ipairs(ents) do by_name[e.name] = e end
    TestRunner:ok(by_name["Mira"] and by_name["Mira"].family == "people")
    TestRunner:ok(by_name["Oslo"] and by_name["Oslo"].family == "places")
    TestRunner:ok(not by_name["Mira arrives in Oslo"]) -- timeline excluded
    TestRunner:eq(by_name["Mira"].terms[1].norm, "mira")
end)

TestRunner:suite("sanitizeEntries — weak-model schema garbage (2026-08-15 A0)")
TestRunner:test("foreign-schema/no-content entries dropped, legit sparse entries kept", function()
    local d = {
        characters = {
            { name = "Jack", description = "a man" },                       -- keep: content
            { name = "Wendy", role = "his wife" },                          -- keep: role counts
            { name = "GHOST_A", relationships = {}, current_position = "hall",
              current_state = "fiction" },                                  -- drop: zero content fields
            { name = "Hollow", aliases = { "H" } },                         -- drop: aliases don't count
        },
        locations = {
            { name = "Overlook", significance = "the hotel" },              -- keep
            { name = "BARE_PLACE" },                                        -- drop: name only
        },
    }
    local dropped = XrayParser.sanitizeEntries(d)
    TestRunner:eq(dropped, 3, "dropped count")
    TestRunner:eq(#d.characters, 2, "characters kept")
    TestRunner:eq(d.characters[1].name, "Jack", "order preserved 1")
    TestRunner:eq(d.characters[2].name, "Wendy", "order preserved 2")
    TestRunner:eq(#d.locations, 1, "locations kept")
end)
TestRunner:test("missing/empty name field drops regardless of content", function()
    local d = { characters = {
        { description = "orphaned description with no name" },
        { name = "", description = "empty name" },
        { name = "Danny", description = "the son" },
    } }
    TestRunner:eq(XrayParser.sanitizeEntries(d), 2, "two dropped")
    TestRunner:eq(#d.characters, 1, "one kept")
end)
TestRunner:test("event lists keep name-only entries; term categories use their fields", function()
    local d = {
        type = "fiction",  -- classify: lexicon/timeline are fiction categories
        timeline = { { event = "The family arrives", chapter = "1" } },     -- keep: event IS content
        lexicon = {
            { term = "shining", definition = "the gift" },                  -- keep
            { term = "bare_term" },                                         -- drop: no definition/content
        },
    }
    TestRunner:eq(XrayParser.sanitizeEntries(d), 1, "one dropped")
    TestRunner:eq(#d.timeline, 1, "timeline untouched")
    TestRunner:eq(#d.lexicon, 1, "lexicon garbage dropped")
end)
TestRunner:test("connections-only entries count as content; arrays checked non-empty", function()
    local d = { characters = {
        { name = "Linked", connections = { "Jack" } },                      -- keep: array content
        { name = "Empty", connections = {} },                               -- drop: empty array
    } }
    TestRunner:eq(XrayParser.sanitizeEntries(d), 1, "one dropped")
    TestRunner:eq(d.characters[1].name, "Linked", "connections-only kept")
end)
TestRunner:test("singletons and the dormant ledger are untouched", function()
    local d = {
        characters = { { name = "Jack", description = "a man" } },
        current_state = { summary = "mid-book" },
        conclusion = { summary = "the end" },
        [XrayParser.DORMANT_KEY] = { { name = "Carried", category = "characters" } },
    }
    TestRunner:eq(XrayParser.sanitizeEntries(d), 0, "nothing dropped")
    TestRunner:ok(d.current_state and d.current_state.summary == "mid-book", "current_state intact")
    TestRunner:ok(d.conclusion and d.conclusion.summary == "the end", "conclusion intact")
    TestRunner:eq(#d[XrayParser.DORMANT_KEY], 1, "dormant ledger intact")
end)

TestRunner:suite("merge — direct-name-match relational union (staleness F2a)")
TestRunner:test("re-emit under the SAME name unions connections and keeps references", function()
    local old = XrayParser.parse('{"characters":[{"name":"Mara Cole","description":"old text","connections":["Tomas Cole (husband)"],"references":["Doc 1"]}]}')
    local new = XrayParser.parse('{"characters":[{"name":"Mara Cole","description":"revised: now leads the expedition","connections":["Jules Renn (rival)"]}]}')
    local merged = XrayParser.merge(old, new)
    local c = merged.characters[1]
    TestRunner:eq(c.description, "revised: now leads the expedition", "new description wins")
    local joined = table.concat(c.connections, "|")
    TestRunner:ok(joined:find("Tomas Cole", 1, true), "old connection survives the rewrite")
    TestRunner:ok(joined:find("Jules Renn", 1, true), "new connection added")
    TestRunner:ok(c.references and c.references[1] == "Doc 1", "references survive when the delta omits the key")
end)
TestRunner:test("union dedupes an identical connection string", function()
    local old = XrayParser.parse('{"characters":[{"name":"Mara Cole","description":"old","connections":["Tomas Cole (husband)"]}]}')
    local new = XrayParser.parse('{"characters":[{"name":"Mara Cole","description":"new","connections":["Tomas Cole (husband)"]}]}')
    local merged = XrayParser.merge(old, new)
    TestRunner:eq(#merged.characters[1].connections, 1, "no doubling on echo")
end)
TestRunner:test("delta omitting connections leaves the old array intact", function()
    local old = XrayParser.parse('{"characters":[{"name":"Mara Cole","description":"old","connections":["Tomas Cole (husband)","Jules Renn (rival)"]}]}')
    local new = XrayParser.parse('{"characters":[{"name":"Mara Cole","description":"status changed: injured"}]}')
    local merged = XrayParser.merge(old, new)
    local c = merged.characters[1]
    TestRunner:eq(c.description, "status changed: injured", "revision applied")
    TestRunner:eq(#c.connections, 2, "connections kept whole")
end)

print("")
print("\n  [dropExtraClosers - stray-closer repair (state.lua:81 class)]")

TestRunner:test("doubled final closer is dropped and the result parses", function()
    local JR = require("koassistant.core.json_repair")
    TestRunner:eq(JR.dropExtraClosers('{"characters":[{"name":"A","description":"d"}]}}'),
        '{"characters":[{"name":"A","description":"d"}]}', "final stray } dropped")
    local parsed = XrayParser.parse('```json\n{"characters":[{"name":"A","description":"d"}]}}\n```')
    TestRunner:eq(parsed ~= nil, true, "parse recovers via the stray-closer repair")
    TestRunner:eq(parsed.characters[1].name, "A", "content intact")
end)

TestRunner:test("stray closer mid-document is dropped", function()
    local JR = require("koassistant.core.json_repair")
    local fixed = JR.dropExtraClosers('{"a":[{"x":1}]],"b":[2]}')
    TestRunner:eq(fixed, '{"a":[{"x":1}],"b":[2]}', "mismatched ] dropped where it appears")
end)

TestRunner:test("closers inside strings and escapes are untouched", function()
    local JR = require("koassistant.core.json_repair")
    local text = '{"name":"A }] \\" x","d":"]] }"}'
    TestRunner:eq(JR.dropExtraClosers(text), text, "string content never counts as structure")
end)

TestRunner:test("an outer object closed too early is read on to its real end (B931)", function()
    local JR = require("koassistant.core.json_repair")
    TestRunner:eq(JR.dropExtraClosers('{"a":[1],"type":"x"},"b":[2],"type":"x"}'),
        '{"a":[1],"type":"x","b":[2],"type":"x"}', "the early } is the stray one, the last one closes the object")
    TestRunner:eq(JR.dropExtraClosers('{"a":[1]} ,\n "b" : [2]}'), '{"a":[1] ,\n "b" : [2]}',
        "whitespace around the comma, the key and the colon")
    TestRunner:eq(JR.dropExtraClosers('{"a":[1]},"k\\"}":[2]}'), '{"a":[1],"k\\"}":[2]}', "an escaped quote inside the key")
    local inner = '{"a":{"x":1},"b":[2]}'
    TestRunner:eq(JR.dropExtraClosers(inner), inner, "an inner object closing before a member is not the outer one")
    local two = '{"a":[1]},{"b":[2]}'
    TestRunner:eq(JR.dropExtraClosers(two), two, "two objects in a row are left alone")
    local words = '{"a":[1]}, "and so on"'
    TestRunner:eq(JR.dropExtraClosers(words), words, "a comma and a string that is no key are left alone")
    local parsed = XrayParser.parse('```json\n{"terminology":[{"name":"T","description":"d"}],"type":"nonfiction"},'
        .. '"key_figures":[{"name":"A","description":"d"}],"type":"nonfiction"}\n```')
    TestRunner:eq(parsed ~= nil, true, "parse reads the answer")
    TestRunner:eq(parsed.key_figures ~= nil and parsed.key_figures[1].name, "A", "the members after the early close are read")
    TestRunner:eq(parsed.terminology[1].name, "T", "and the ones before it")
end)

TestRunner:test("the suite's JSON decoder refuses text after the first value, as KOReader's does (B931)", function()
    local json = require("json")
    local ok = pcall(json.decode, '{"a":[1]},"b":[2]}')
    TestRunner:eq(ok, false, "an object closed early is no readable document")
    ok = pcall(json.decode, '{"a":[1]}}')
    TestRunner:eq(ok, false, "nor is one with a closer too many")
    local ok2, data = pcall(json.decode, '{"a":[1]}\n  ')
    TestRunner:eq(ok2 and type(data) == "table" and data.a[1], 1, "whitespace after the value is fine")
end)

TestRunner:test("balanced input is byte-identical; missing closers are not papered over", function()
    local JR = require("koassistant.core.json_repair")
    local good = '{"characters":[{"name":"A"}]}'
    TestRunner:eq(JR.dropExtraClosers(good), good, "no-op on balanced input")
    local truncated = '{"characters":[{"name":"A"}]'
    TestRunner:eq(JR.dropExtraClosers(truncated), truncated, "truncation left for the caller to see")
end)


print("\n  [closeUnclosed - under-closed complete document]")

TestRunner:test("complete document missing its final brace recovers", function()
    local JR = require("koassistant.core.json_repair")
    local txt = '{"type":"fiction","characters":[{"name":"A","description":"d"}],"current_state":{"summary":"s","questions":["q?"]}'
    TestRunner:eq(JR.closeUnclosed(txt), txt .. "}", "one missing } appended")
    local parsed = XrayParser.parse(txt)
    TestRunner:eq(parsed ~= nil, true, "parse recovers the under-closed response")
    TestRunner:eq(parsed.characters[1].name, "A", "content intact")
end)

TestRunner:test("several missing closers append innermost first", function()
    local JR = require("koassistant.core.json_repair")
    TestRunner:eq(JR.closeUnclosed('{"a":[{"x":"y"}'), '{"a":[{"x":"y"}]}', "]} appended in order")
end)

TestRunner:test("true truncation still fails: mid-string, after comma, after colon, mid-number", function()
    local JR = require("koassistant.core.json_repair")
    for _i, cut in ipairs({
        '{"characters":[{"name":"A","description":"cut mid sent',
        '{"characters":[{"name":"A"},',
        '{"characters":[{"name":',
        '{"count": 12',
    }) do
        TestRunner:eq(JR.closeUnclosed(cut), cut, "not papered over: " .. cut:sub(1, 30))
    end
end)

TestRunner:test("balanced input untouched", function()
    local JR = require("koassistant.core.json_repair")
    local good = '{"characters":[{"name":"A"}]}'
    TestRunner:eq(JR.closeUnclosed(good), good, "no-op when nothing is open")
end)

TestRunner:suite("Links: resolveConnection, connectionResolver, connectionsOf")
local LINKS_JSON = '{"type":"fiction","characters":['
    .. '{"name":"Tamsin Vael","aliases":["the ferryman\'s daughter"],"description":"d","connections":["Orrin Blackwood (father)","Vex","Tamsin Vael (herself)"]},'
    .. '{"name":"Orrin Blackwood","description":"d"},'
    .. '{"name":"Vex","description":"d","connections":["Tamsin Vael (keeper)"]},'
    .. '{"name":"John Jackson (the black)","description":"d"},'
    .. '{"name":"John Jackson (the white)","description":"d","connections":["John Jackson (the black) (rival)"]},'
    .. '{"name":"Ilse Marrow","description":"d","connections":["the ferryman\'s daughter (friend)","Tamsin Vael (friend, later)","Nobody Here (stranger)"]}],'
    .. '"locations":[{"name":"Saltmere","description":"d","references":["Orrin Blackwood"]}],'
    .. '"timeline":[{"event":"The ferry sinks","chapter":"1","characters":["Orrin Blackwood","Tamsin Vael"]}]}'
local function linkNames(rows)
    local out = {}
    for _i, row in ipairs(rows) do
        out[#out + 1] = row.name .. (row.reverse and " <" or " >")
    end
    return table.concat(out, " | ")
end

TestRunner:test("resolveConnection: the name, its own bracket, an alias, a part of a name, nobody", function()
    local data = XrayParser.parse(LINKS_JSON)
    local r = XrayParser.resolveConnection(data, "Orrin Blackwood (father)")
    TestRunner:eq(r.item.name, "Orrin Blackwood", "the name before the bracket")
    TestRunner:eq(r.name_portion, "Orrin Blackwood", "its name part")
    TestRunner:eq(r.relationship, "father", "the bracket is the relationship")
    TestRunner:eq(r.category_key, "characters", "its category")
    r = XrayParser.resolveConnection(data, "John Jackson (the black) (rival)")
    TestRunner:eq(r.item.name, "John Jackson (the black)", "a name that carries a bracket of its own")
    TestRunner:eq(r.relationship, "rival", "only the last bracket is the relationship")
    r = XrayParser.resolveConnection(data, "John Jackson (the white)")
    TestRunner:eq(r.item.name, "John Jackson (the white)", "the whole string as a name beats the shared short name")
    TestRunner:eq(r.relationship, nil, "and then there is no relationship")
    r = XrayParser.resolveConnection(data, "the ferryman's daughter (friend)")
    TestRunner:eq(r.item.name, "Tamsin Vael", "another name of an entry")
    TestRunner:eq(r.relationship, "friend", "with its relationship")
    r = XrayParser.resolveConnection(data, "Orrin")
    TestRunner:eq(r.item.name, "Orrin Blackwood", "a part of a name finds the first entry that holds it")
    r = XrayParser.resolveConnection(data, "Saltmere")
    TestRunner:eq(r.category_key, "locations", "any category is searched")
    TestRunner:eq(XrayParser.resolveConnection(data, "Nobody Here (stranger)"), nil, "nobody's name")
    TestRunner:eq(XrayParser.resolveConnection(data, ""), nil, "an empty string")
    TestRunner:eq(XrayParser.resolveConnection(data, nil), nil, "no string")
end)

TestRunner:test("connectionResolver: asked many times it answers as resolveConnection does for each string", function()
    local data = XrayParser.parse(LINKS_JSON)
    local resolve = XrayParser.connectionResolver(data)
    local strings = { "Orrin Blackwood (father)", "Vex", "John Jackson (the black) (rival)", "John Jackson (the white)",
        "the ferryman's daughter (friend)", "Orrin", "Saltmere", "Nobody Here (stranger)", "The ferry sinks",
        "Tamsin Vael (friend, later)", "Jackson" }
    for round = 1, 2 do
        for _i, text in ipairs(strings) do
            local one, many = XrayParser.resolveConnection(data, text), resolve(text)
            TestRunner:eq(many and many.item, one and one.item, "round " .. round .. ", the same entry: " .. text)
            TestRunner:eq(many and many.name_portion, one and one.name_portion, "the same name part: " .. text)
            TestRunner:eq(many and many.relationship, one and one.relationship, "the same relationship: " .. text)
        end
    end
end)

TestRunner:test("connectionsOf: an entry's own links, then the entries that name it and that it does not name", function()
    local data = XrayParser.parse(LINKS_JSON)
    local tamsin, orrin, vex = data.characters[1], data.characters[2], data.characters[3]
    -- The father's entry holds no link at all: his daughter's entry and the town's name him
    local rows = XrayParser.connectionsOf(data, orrin, "characters")
    TestRunner:eq(linkNames(rows), "Tamsin Vael < | Saltmere <", "both come back, people before places, no event")
    TestRunner:eq(rows[1].reverse, true, "marked as held by the other entry")
    TestRunner:eq(rows[1].their_relationship, "father", "what the OTHER entry says of this one")
    TestRunner:eq(rows[1].relationship, nil, "this entry says nothing itself")
    TestRunner:eq(rows[1].raw, nil, "and holds no string for it")
    TestRunner:eq(rows[1].button_text, "Tamsin Vael", "the other entry's name on the button")
    TestRunner:eq(rows[1].category_key, "characters", "with its category")
    TestRunner:eq(rows[2].category_key, "locations", "a place that refers to the person")
    TestRunner:eq(rows[2].their_relationship, nil, "a bare name carries no relationship")
    -- The daughter: her own two links in her order (herself left out), then who names her
    rows = XrayParser.connectionsOf(data, tamsin, "characters")
    TestRunner:eq(linkNames(rows), "Orrin Blackwood > | Vex > | Ilse Marrow <", "own links first, then the one-sided ones")
    TestRunner:eq(rows[1].relationship, "father", "her own word for him")
    TestRunner:eq(rows[1].raw, "Orrin Blackwood (father)", "the string as stored")
    TestRunner:eq(rows[1].links_back, nil, "he does not link back")
    TestRunner:eq(rows[2].links_back, true, "the cat links back")
    TestRunner:eq(rows[2].their_relationship, "keeper", "and calls her its keeper")
    TestRunner:eq(rows[2].reverse, nil, "a link she holds herself is no reverse row")
    TestRunner:eq(rows[3].their_relationship, "friend", "two strings to one entry count once, the first one's word")
    -- The cat's one link is held on both sides: no row twice
    rows = XrayParser.connectionsOf(data, vex, "characters")
    TestRunner:eq(linkNames(rows), "Tamsin Vael >", "one row for a tie both entries hold")
    TestRunner:eq(rows[1].links_back, true, "marked as held by both")
    TestRunner:eq(rows[1].their_relationship, nil, "she names it bare")
end)

TestRunner:test("connectionsOf: a kept index gives the same rows; an entry of another table gets its own links only", function()
    local data = XrayParser.parse(LINKS_JSON)
    local index = XrayParser.linkIndex(data)
    for _i, item in ipairs(data.characters) do
        TestRunner:eq(linkNames(XrayParser.connectionsOf(data, item, "characters", index)),
            linkNames(XrayParser.connectionsOf(data, item, "characters")), "the same rows for " .. item.name)
    end
    local rows = XrayParser.connectionsOf(data, data.locations[1], "locations", index)
    TestRunner:eq(linkNames(rows), "Orrin Blackwood >", "a place's links are its references")
    local stranger = { name = "A Stranger", connections = { "Vex (pet)", "Saltmere" } }
    rows = XrayParser.connectionsOf(data, stranger, "characters", index)
    TestRunner:eq(linkNames(rows), "Vex > | Saltmere >", "its own links resolve against the X-Ray")
    -- The rows are the caller's: changing one changes nothing for the next ask
    rows = XrayParser.connectionsOf(data, data.characters[1], "characters", index)
    rows[1].relationship = "changed"
    TestRunner:eq(XrayParser.connectionsOf(data, data.characters[1], "characters", index)[1].relationship, "father", "rows are copies")
    TestRunner:eq(XrayParser.linkNamesOf({ connections = "Vex" }, "characters")[1], "Vex", "one name as a string is a list of one")
    TestRunner:eq(XrayParser.linkNamesOf({ references = { "Vex" }, connections = { "Orrin" } }, "locations")[1], "Vex",
        "every category but people and works keeps its links in references")
    TestRunner:eq(XrayParser.linkNamesOf({}, "characters"), nil, "no links")
end)

TestRunner:suite("S1 — searchLedger / addStubAlias / ledger folds (ref #90)")
local LEDGER_JSON = '{"characters":[{"name":"Tamsin Vael"}],"__dormant":['
    .. '{"name":"Orrin Blackwood","category":"characters","description":"Runs the night ferry. Knows every sandbar.","source":"Vol 2","file":"/b/v2.epub"},'
    .. '{"name":"Vex","aliases":["the grey cat"],"category":"characters","description":"A cat.","source":"Vol 2","file":"/b/v2.epub"},'
    .. '{"name":"Saltmere","category":"locations","description":"Drowned town.","source":"Vol 1","file":"/b/v1.epub"}]}'
TestRunner:test("searchLedger: exact by name/alias, substring, description gate", function()
    local d = XrayParser.parse(LEDGER_JSON)
    TestRunner:ok(d, "fixture parses")
    local ex = XrayParser.searchLedger(d, "orrin blackwood", { exact = true })
    TestRunner:eq(#ex, 1, "exact name hit")
    TestRunner:eq(ex[1].stub.name, "Orrin Blackwood")
    TestRunner:eq(ex[1].source_title, "Vol 2")
    TestRunner:eq(#XrayParser.searchLedger(d, "Orrin", { exact = true }), 0, "exact means equality")
    local al = XrayParser.searchLedger(d, "THE GREY CAT", { exact = true })
    TestRunner:eq(#al, 1, "exact alias hit")
    TestRunner:eq(al[1].match_field, "alias")
    TestRunner:eq(#XrayParser.searchLedger(d, "ferry", { skip_description = true }), 0,
        "skip_description holds")
    local sub = XrayParser.searchLedger(d, "ferry")
    TestRunner:eq(#sub, 1, "description substring hit")
    TestRunner:eq(sub[1].match_field, "description")
    TestRunner:eq(XrayParser.searchLedger(d, "salt")[1].category_key, "locations")
end)
TestRunner:test("addStubAlias: adds, no-ops on known, refuses missing; resolves after", function()
    local d = XrayParser.parse(LEDGER_JSON)
    TestRunner:ok(XrayParser.addStubAlias(d, "Orrin Blackwood", "the ferry master"))
    TestRunner:eq(d.__dormant[1].aliases[1], "the ferry master")
    TestRunner:ok(XrayParser.addStubAlias(d, "Orrin Blackwood", "THE FERRY MASTER"),
        "known alias = no-op success")
    TestRunner:eq(#d.__dormant[1].aliases, 1)
    TestRunner:ok(not XrayParser.addStubAlias(d, "Nobody", "x"), "missing stub refused")
    TestRunner:eq(#XrayParser.searchLedger(d, "the ferry master", { exact = true }), 1,
        "the new alias resolves")
end)
TestRunner:test("linkStubs: two carried rows become one, both books' names and texts kept (B314)", function()
    local json = '{"characters":[{"name":"Tamsin Vael"}],"__dormant":['
        .. '{"name":"Dorrit","category":"characters","description":"Kept the inn.","source":"Vol 1","file":"/b/v1.epub"},'
        .. '{"name":"Dorrit Hale","aliases":["the innkeeper"],"category":"characters","description":"Keeps the ferry inn.","source":"Vol 2","file":"/b/v2.epub"},'
        .. '{"name":"Saltmere","category":"locations","description":"Drowned town.","source":"Vol 1","file":"/b/v1.epub"}]}'
    local d = XrayParser.parse(json)
    TestRunner:ok(XrayParser.linkStubs(d, 1, "Dorrit", 2, "Dorrit Hale"))
    TestRunner:eq(#d.__dormant, 2, "one row for the two")
    -- Which row keeps the name is the fold's rule (the nearest book's)
    local row = d.__dormant[1]
    local names = { [row.name] = true }
    for _i, a in ipairs(row.aliases or {}) do names[a] = true end
    TestRunner:ok(names["Dorrit"] and names["Dorrit Hale"] and names["the innkeeper"],
        "both names and the alias on the one row")
    local texts = { row.description }
    for _i, b in ipairs(row.background or {}) do texts[#texts + 1] = b.text end
    table.sort(texts)
    TestRunner:eq(table.concat(texts, "|"), "Keeps the ferry inn.|Kept the inn.", "both books' texts")
    TestRunner:eq(XrayParser.foldLedger(d), 0, "nothing left to fold: a re-seed finds it settled")
    -- A row that moved is found by its name; a missing one and another kind
    -- of thing are refused and nothing changes
    d = XrayParser.parse(json)
    TestRunner:ok(XrayParser.linkStubs(d, 3, "Dorrit", 1, "Dorrit Hale"), "indices off, names right")
    d = XrayParser.parse(json)
    TestRunner:ok(not XrayParser.linkStubs(d, 1, "Dorrit", 2, "Nobody"), "a row that is gone")
    TestRunner:ok(not XrayParser.linkStubs(d, 1, "Dorrit", 1, "Dorrit"), "a row with itself")
    TestRunner:ok(not XrayParser.linkStubs(d, 1, "Dorrit", 3, "Saltmere"), "a person and a place")
    TestRunner:eq(#d.__dormant, 3)
    TestRunner:eq(d.__dormant[1].aliases, nil, "a refused link leaves the row as it was")
end)
TestRunner:test("foldLedgerHandles: stub handles join the exact route set", function()
    local d = XrayParser.parse(LEDGER_JSON)
    local set = {}
    XrayParser.foldExactHandles(d, set)
    TestRunner:ok(not XrayParser.matchExactHandle(set, "Vex"), "actives only before the fold")
    XrayParser.foldLedgerHandles(d, set)
    TestRunner:ok(XrayParser.matchExactHandle(set, "vex"), "stub name folds")
    TestRunner:ok(XrayParser.matchExactHandle(set, "The Grey Cat"), "stub alias folds")
    TestRunner:ok(XrayParser.matchExactHandle(set, "Tamsin Vael"), "live handles kept")
    TestRunner:ok(not XrayParser.matchExactHandle(set, "grey"), "exact only")
end)
TestRunner:test("buildLedgerMarkEntities: mark shape, carried flag, families", function()
    local d = XrayParser.parse(LEDGER_JSON)
    local ents = XrayParser.buildLedgerMarkEntities(d)
    TestRunner:eq(#ents, 3, "every stub marks")
    TestRunner:eq(ents[1].name, "Orrin Blackwood")
    TestRunner:ok(ents[1].carried, "carried flag set")
    TestRunner:ok(ents[1].terms[1].norm, "terms normalized like buildMarkEntities")
    TestRunner:eq(ents[1].family, XrayParser.CATEGORY_FAMILY["characters"])
    local found_alias = false
    for _idx, tm in ipairs(ents[2].terms) do
        if tm.text == "the grey cat" then found_alias = true end
    end
    TestRunner:ok(found_alias, "stub aliases become mark terms")
end)
TestRunner:test("categoryLabel: own type, cross-type fallback, unknown key", function()
    local d = XrayParser.parse(LEDGER_JSON)
    TestRunner:ok(XrayParser.categoryLabel(d, "characters") ~= "characters",
        "fiction label resolves")
    TestRunner:ok(XrayParser.categoryLabel(d, "key_figures") ~= "", "cross-type key labels")
    TestRunner:eq(XrayParser.categoryLabel(d, "bogus_cat"), "bogus_cat")
end)

TestRunner:suite("type inference — schema-unique keys decide (2026-09-02)")

TestRunner:test("typeless nonfiction JSON with an empty locations list parses as nonfiction", function()
    local d = XrayParser.parse('{"key_figures":[{"name":"A","role":"R","description":"d"}],'
        .. '"locations":[],"core_concepts":[],"terminology":[{"term":"t","definition":"x"}]}')
    TestRunner:eq(d and d.type, "nonfiction")
    local counts = {}
    for _idx, c in ipairs(XrayParser.getCategories(d)) do counts[c.key] = #(c.items or {}) end
    TestRunner:eq(counts.key_figures, 1, "the nonfiction categories render")
    TestRunner:eq(counts.terminology, 1)
end)

TestRunner:test("fiction and academic still infer from their own keys; an explicit type wins", function()
    TestRunner:eq(XrayParser.parse('{"characters":[],"locations":[]}').type, "fiction")
    TestRunner:eq(XrayParser.parse('{"key_concepts":[],"locations":[]}').type, "academic")
    TestRunner:eq(XrayParser.parse('{"type":"fiction","key_figures":[]}').type, "fiction",
        "explicit type is never overridden")
end)

TestRunner:test("shared keys alone still validate, on the pre-existing first-match order", function()
    local d = XrayParser.parse('{"locations":[{"name":"Harbor","description":"d"}]}')
    TestRunner:ok(d and not d.error, "valid")
    TestRunner:eq(d.type, "fiction")
end)

print(string.rep("-", 50))print(string.rep("-", 50))
TestRunner:suite("CJK separators + carried-list fold (#90, 2026-09-09)")

TestRunner:test("repairName: '_' and '-' between kana become the middle dot; Latin and Han untouched", function()
    TestRunner:eq(XrayParser.repairName("カイ_ロ_サン"), "カイ・ロ・サン", "double underscore")
    TestRunner:eq(XrayParser.repairName("ミラ_エル-ソーン"), "ミラ・エル・ソーン", "mixed _ and -")
    TestRunner:eq(XrayParser.repairName("ミラ・エル_ソーン"), "ミラ・エル・ソーン", "mixed dot and _")
    TestRunner:eq(XrayParser.repairName("snake_case"), "snake_case", "Latin untouched")
    TestRunner:eq(XrayParser.repairName("Anne-Marie"), "Anne-Marie", "Latin hyphen untouched")
    TestRunner:eq(XrayParser.repairName("山田_花子"), "山田_花子", "Han-only untouched")
    TestRunner:eq(XrayParser.repairName("ア_1"), "ア_1", "kana beside a digit untouched")
    TestRunner:eq(XrayParser.repairName(XrayParser.repairName("ア_イ_ウ")), "ア・イ・ウ", "idempotent")
    TestRunner:eq(XrayParser.repairName(nil), nil, "nil passes through")
end)

TestRunner:test("parse repairs names, aliases, connections and carried stubs; aliases dedupe and drop the name", function()
    local d = XrayParser.parse([[{"type":"fiction","characters":[
        {"name":"カイ_ロ_サン","aliases":["カイ","カイ・ロ・サン","カイ_ロ_サン","カイ"],
         "connections":["ミラ_エル_ソーン (friend)"]}],
        "__dormant":[{"name":"ナオ_ハル_ケイン","aliases":["ナオ","ナオ_ハル_ケイン"],"category":"characters"}]}]])
    TestRunner:ok(d and not d.error, "parsed")
    local c = d.characters[1]
    TestRunner:eq(c.name, "カイ・ロ・サン", "name repaired")
    TestRunner:eq(#c.aliases, 1, "repaired duplicates and the name itself dropped")
    TestRunner:eq(c.aliases[1], "カイ", "bare alias kept")
    TestRunner:eq(c.connections[1], "ミラ・エル・ソーン (friend)", "connection repaired")
    local s = d.__dormant[1]
    TestRunner:eq(s.name, "ナオ・ハル・ケイン", "stub name repaired")
    TestRunner:eq(#s.aliases, 1, "stub alias equal to its name dropped")
    TestRunner:eq(s.aliases[1], "ナオ", "stub bare alias kept")
end)

TestRunner:test("foldLedger: name-in-alias folds either way, same family only, never-merge honored, idempotent", function()
    local d = { type = "fiction", characters = {}, __dormant = {
        { name = "ミラ", aliases = { "ミラ・エル・ソーン" }, category = "characters", source = "Vol 3a",
          file = "/a", description = "young mage", role = "Supporting",
          background = { { source = "Vol 1", text = "first seen", file = "/1" } } },
        { name = "ナオ", category = "characters", source = "Vol 3a" },
        { name = "ミラ・エル・ソーン", aliases = { "ミラ" }, category = "characters", source = "Vol 3b",
          file = "/b", description = "now a master" },
        { name = "リオ", aliases = { "リー" }, category = "characters", source = "Vol 3a" },
        { name = "リオ・マーク", aliases = { "リオ" }, category = "key_figures", source = "Vol 3b" },
        { name = "ミラ", category = "lexicon", source = "Vol 3a" },
        { name = "ナオ・ハル・ケイン", aliases = { "ナオ" }, category = "characters", source = "Vol 3b" },
    } }
    local folded = XrayParser.foldLedger(d, { { "リオ", "リオ・マーク" } })
    TestRunner:eq(folded, 2, "two pairs folded; the never pair and the term stay")
    local L = d.__dormant
    TestRunner:eq(#L, 5, "five rows remain")
    TestRunner:eq(L[1].name, "ミラ", "earlier row keeps its name")
    TestRunner:eq(L[1].source, "Vol 3a", "earlier row keeps its source")
    TestRunner:eq(L[1].description, "young mage", "earlier row keeps its description")
    TestRunner:eq(#L[1].aliases, 1, "alias list not duplicated")
    TestRunner:eq(#L[1].background, 2, "dropped description became a carried line")
    TestRunner:eq(L[1].background[2].source, "Vol 3b", "under its own source")
    TestRunner:eq(L[1].background[2].text, "now a master", "with its text")
    TestRunner:eq(L[2].name, "ナオ", "second entity kept its position")
    TestRunner:eq(L[2].aliases[1], "ナオ・ハル・ケイン", "full name joined the aliases")
    TestRunner:eq(L[3].name, "リオ", "never-merge pair untouched")
    TestRunner:eq(L[4].name, "リオ・マーク", "never-merge pair untouched (2)")
    TestRunner:eq(L[5].category, "lexicon", "the term with the same name stays")
    TestRunner:eq(XrayParser.foldLedger(d, { { "リオ", "リオ・マーク" } }), 0, "idempotent")
    TestRunner:eq(XrayParser.foldLedger(d), 0, "a read that knows no pair leaves the two rows alone too")
end)

TestRunner:test("foldLedger: a chain folds to one across a family bridge; fewer than two stubs is a no-op", function()
    local d = { type = "fiction", characters = {}, __dormant = {
        { name = "A", aliases = { "B" }, category = "characters" },
        { name = "B", aliases = { "C" }, category = "characters" },
        { name = "C", category = "key_figures" },
    } }
    TestRunner:eq(XrayParser.foldLedger(d), 2, "A~B, then C matches B's alias now on A")
    TestRunner:eq(#d.__dormant, 1, "one row")
    TestRunner:eq(d.__dormant[1].aliases[2], "C", "C joined the aliases")
    TestRunner:eq(XrayParser.foldLedger({ __dormant = { { name = "X" } } }), 0, "single stub no-op")
    TestRunner:eq(XrayParser.foldLedger(nil), 0, "nil no-op")
end)

TestRunner:test("foldLedger: with a rank the nearer book's row leads and keeps the earlier slot", function()
    local d = { type = "fiction", characters = {}, __dormant = {
        { name = "ミラ", aliases = { "ミラ・エル・ソーン" }, category = "characters", source = "Vol 1", file = "/1",
          description = "young mage" },
        { name = "ナオ", category = "characters", source = "Vol 1", file = "/1" },
        { name = "ミラ・エル・ソーン", aliases = { "ミラ" }, category = "characters", source = "Vol 2", file = "/2",
          description = "now a master" },
    } }
    local rank = { ["/1"] = 1, ["/2"] = 2 }
    XrayParser.setStubRankResolver(function(stub) return rank[stub.file] end)
    local folded = XrayParser.foldLedger(d)
    XrayParser.setStubRankResolver(nil)
    TestRunner:eq(folded, 1, "one fold")
    local L = d.__dormant
    TestRunner:eq(L[1].name, "ミラ・エル・ソーン", "the nearer book's name leads, in the earlier slot")
    TestRunner:eq(L[1].source, "Vol 2", "its source")
    TestRunner:eq(L[1].description, "now a master", "its description")
    TestRunner:eq(L[1].aliases[1], "ミラ", "the short name is an alias")
    TestRunner:eq(L[1].background[1].source, "Vol 1", "the farther book's description became a line")
    TestRunner:eq(L[2].name, "ナオ", "the other row keeps its slot")
end)

TestRunner:test("foldLedger: the book whose list it is goes along to the rank (B419)", function()
    local d = { type = "fiction", characters = {}, __dormant = {
        { name = "Mira", category = "characters", source = "A Guide", file = "/guide", description = "of the guide" },
        { name = "Mira Thorn", aliases = { "Mira" }, category = "characters", source = "Vol 1", file = "/1", description = "of the series" },
    } }
    -- (a series' book has a rank in the lists of its series alone)
    XrayParser.setStubRankResolver(function(stub, target_file)
        return target_file == "/2" and stub.file == "/1" and 1 or nil
    end)
    local saved = require("json").encode(d)
    XrayParser.foldLedger(d, nil, "/2")
    local elsewhere = require("json").decode(saved)
    XrayParser.foldLedger(elsewhere, nil, "/other")
    XrayParser.setStubRankResolver(nil)
    TestRunner:eq(#d.__dormant .. d.__dormant[1].description, "1of the series", "in a list of its series the series' row stands")
    TestRunner:eq(#elsewhere.__dormant .. elsewhere.__dormant[1].description, "1of the guide", "in another book's the first row does")
end)

TestRunner:test("foldLedger: a text stays with the book it is from, and a row does not say it twice", function()
    local function told(rows)
        local d = { type = "fiction", characters = {}, __dormant = rows }
        XrayParser.foldLedger(d)
        local out = {}
        for i, s in ipairs(d.__dormant) do
            local bg = {}
            for k, b in ipairs(s.background or {}) do bg[k] = b.source .. "=" .. b.text end
            out[i] = s.name .. "/" .. tostring(s.source) .. tostring(s.file) .. "=" .. tostring(s.description) .. " [" .. table.concat(bg, ", ") .. "]"
        end
        return table.concat(out, " ")
    end
    -- the first row has lines alone (its entry left with a rebuild): the other's text brings its book along
    TestRunner:eq(told({
        { name = "Mira", category = "characters", source = "Vol 2", file = "/2", background = {
            { source = "Vol 1", text = "seen", file = "/1" }, { source = "Vol 2", text = "taught", file = "/2" } } },
        { name = "Mira Thorn", aliases = { "Mira" }, category = "characters", source = "Vol 3", file = "/3", description = "master" },
    }), "Mira/Vol 3/3=master [Vol 1=seen, Vol 2=taught]")
    -- the other row has a line of the first one's own book
    TestRunner:eq(told({
        { name = "Mira", category = "characters", source = "Vol 1", file = "/1", description = "young mage" },
        { name = "Mira Thorn", aliases = { "Mira" }, category = "characters", source = "Vol 2", file = "/2", description = "master",
          background = { { source = "Vol 1", text = "young mage", file = "/1" }, { source = "Vol 1", text = "of another book so called", file = "/x" } } },
    }), "Mira/Vol 1/1=young mage [Vol 2=master, Vol 1=of another book so called]")
    -- a row filed under one of its lines' books, then that book's own row, which adds no line
    TestRunner:eq(told({
        { name = "Mira", category = "characters", source = "Vol 2", file = "/2", background = {
            { source = "Vol 2", text = "master", file = "/2" } } },
        { name = "Mira Thorn", aliases = { "Mira" }, category = "characters", source = "Vol 2", file = "/2", description = "master" },
    }), "Mira/Vol 2/2=master []")
end)

TestRunner:test("parse folds the carried list on read: two stored rows show as one, ranked when a resolver is installed", function()
    local json = [[{"type":"fiction","characters":[{"name":"Hero"}],"__dormant":[
        {"name":"ミラ","aliases":["ミラ・エル・ソーン"],"category":"characters","source":"Vol 1","file":"/1","description":"young mage"},
        {"name":"ナオ","category":"characters","source":"Vol 1","file":"/1"},
        {"name":"ミラ_エル_ソーン","aliases":["ミラ"],"category":"characters","source":"Vol 2","file":"/2","description":"now a master"}]}]]
    local d = XrayParser.parse(json)
    TestRunner:eq(#d.__dormant, 2, "one row per person without a resolver")
    TestRunner:eq(d.__dormant[1].name, "ミラ", "earlier row wins without a resolver")
    local rank = { ["/1"] = 1, ["/2"] = 2 }
    XrayParser.setStubRankResolver(function(stub) return rank[stub.file] end)
    local d2 = XrayParser.parse(json)
    XrayParser.setStubRankResolver(nil)
    TestRunner:eq(#d2.__dormant, 2, "one row per person with a resolver")
    TestRunner:eq(d2.__dormant[1].name, "ミラ・エル・ソーン", "the nearer book's dotted name leads, repaired")
    TestRunner:eq(d2.__dormant[1].source, "Vol 2", "carried from the nearer book")
    TestRunner:eq(d2.__dormant[1].background[1].text, "young mage", "the farther book's description is its line")
end)

TestRunner:test("wakeDormant folds first: one entity under two carried names wakes once", function()
    local d = { type = "fiction",
        characters = { { name = "ミラ", description = "here" } },
        __dormant = {
            { name = "ミラ", aliases = { "ミラ・エル・ソーン" }, category = "characters", source = "Vol 3a",
              background = { { source = "Vol 1", text = "seen", file = "/1" } } },
            { name = "ミラ・エル・ソーン", aliases = { "ミラ" }, category = "characters", source = "Vol 3b",
              description = "master" },
        } }
    local woken = XrayParser.wakeDormant(d)
    TestRunner:eq(#woken, 1, "woke once")
    TestRunner:ok(d.__dormant == nil, "ledger emptied")
    local c = d.characters[1]
    TestRunner:eq(c.aliases[1], "ミラ・エル・ソーン", "full name rides in as an alias")
    TestRunner:eq(#c.background, 2, "both carried lines arrived")
end)

TestRunner:test("search: a query in the underscore spelling finds the dotted entry, live and carried", function()
    local d = XrayParser.parse([[{"type":"fiction","characters":[{"name":"カイ・ロ・サン"}],
        "__dormant":[{"name":"ナオ・ハル・ケイン","category":"characters"}]}]])
    TestRunner:eq(#XrayParser.searchAll(d, "カイ_ロ_サン", { exact = true }), 1, "live exact")
    TestRunner:eq(#XrayParser.searchAll(d, "カイ_ロ", { skip_description = true }), 1, "live substring")
    TestRunner:eq(#XrayParser.searchLedger(d, "ナオ_ハル_ケイン", { exact = true }), 1, "carried exact")
    local set = {}
    XrayParser.foldLedgerHandles(d, set)
    TestRunner:ok(XrayParser.matchExactHandle(set, "ナオ_ハル_ケイン"), "exact handle route")
end)

TestRunner:test("trimEdgePunctuation: ASCII and CJK stops, quotes and brackets fall off both edges; the dot inside stays", function()
    TestRunner:eq(XrayParser.trimEdgePunctuation("リオ."), "リオ", "ASCII period")
    TestRunner:eq(XrayParser.trimEdgePunctuation("リオ。"), "リオ", "CJK full stop")
    TestRunner:eq(XrayParser.trimEdgePunctuation("「カイ・ロ・サン」、"), "カイ・ロ・サン", "brackets and comma; inner dot kept")
    TestRunner:eq(XrayParser.trimEdgePunctuation("  Jack  Torrance's, "), "Jack Torrance's", "collapsed, inner apostrophe kept")
    TestRunner:eq(XrayParser.trimEdgePunctuation("(Jack)"), "Jack", "ASCII brackets")
    TestRunner:eq(XrayParser.trimEdgePunctuation("الْقَرْنِ،"), "الْقَرْنِ", "Arabic comma; the word's own marks stay")
    TestRunner:eq(XrayParser.trimEdgePunctuation("«القرن»؟"), "القرن", "quotes and Arabic question mark")
    TestRunner:eq(XrayParser.trimEdgePunctuation("﴿القرن﴾ ۔"), "القرن", "the brackets of a verse, a full stop")
    TestRunner:eq(XrayParser.trimEdgePunctuation("¿Mara?"), "Mara", "Spanish")
    TestRunner:eq(XrayParser.trimEdgePunctuation("„Mara“,"), "Mara", "German")
    TestRunner:eq(XrayParser.trimEdgePunctuation("राम।"), "राम", "danda")
    TestRunner:eq(XrayParser.trimEdgePunctuation("…"), "", "only marks becomes empty")
    TestRunner:eq(XrayParser.trimEdgePunctuation(nil), nil, "nil passes through")
end)

TestRunner:test("merge: a dotted full-name alias bridges a rename (CJK rename fold)", function()
    local old = { type = "fiction", characters = { { name = "ミラ・エル・ソーン", description = "d" } } }
    local new = { type = "fiction", characters = { { name = "ソーン導師", aliases = { "ミラ・エル・ソーン" }, description = "d2" } } }
    XrayParser.merge(old, new)
    TestRunner:eq(#old.characters, 1, "folded, not duplicated")
    TestRunner:eq(old.characters[1].name, "ソーン導師", "new name is primary")
end)

print("")
TestRunner:suite("two names the reader keeps apart (\"Never\") are never joined (B580)")

-- What a row or an entry holds, on one line: names, then the lines from other books
local function told(thing)
    local lines = {}
    for _i, b in ipairs(thing.background or {}) do lines[#lines + 1] = b.source .. ": " .. b.text end
    return thing.name .. " [" .. table.concat(thing.aliases or {}, ", ") .. "]"
        .. (#lines > 0 and " " .. table.concat(lines, " / ") or "")
end
local function rowsTold(d)
    local out = {}
    for i, s in ipairs(d.__dormant or {}) do out[i] = s.name end
    return table.concat(out, "|")
end

TestRunner:test("two carried rows kept apart stay two, at later reads that know no pair too, and a third row never bridges them", function()
    local never = { { "Brannock Sedge", "brannock" } }
    local d = { type = "fiction", characters = { { name = "Mira" } }, __dormant = {
        { name = "Brannock", category = "characters", source = "Vol 1", file = "/1", description = "The old lockkeeper." },
        { name = "Brannock Sedge", aliases = { "Brannock" }, category = "characters", source = "Vol 2", file = "/2",
          description = "His grandson." },
    } }
    TestRunner:eq(XrayParser.foldLedger(d, never), 0, "the write that has the pair joins nothing")
    local read = XrayParser.parse(XrayParser.serialize(d))
    TestRunner:eq(rowsTold(read), "Brannock|Brannock Sedge", "nor does a read of what was written")
    table.insert(read.__dormant, { name = "The Smith", aliases = { "Brannock", "Brannock Sedge" },
        category = "characters", source = "Vol 3", file = "/3" })
    TestRunner:eq(XrayParser.foldLedger(read), 1, "a row that names both is joined to one of them")
    TestRunner:eq(rowsTold(read), "Brannock|Brannock Sedge", "and the two stay two")
    TestRunner:eq(XrayParser.foldLedger(read, never), 0, "settled")
    TestRunner:eq(XrayParser.foldLedger(read, {}), 1, "allowed again, they join like any others")
end)

TestRunner:test("rows of one name are always one row, whatever the reader keeps them apart from", function()
    local d = { type = "fiction", characters = { { name = "Keeper" } }, __dormant = {
        { name = "Keeper", category = "characters", source = "Vol 1", file = "/1" },
        { name = "Keeper", category = "characters", source = "Vol 2", file = "/2" },
    } }
    TestRunner:eq(XrayParser.foldLedger(d, { { "Keeper", "Keeper" } }), 1)
end)

TestRunner:test("an entry never takes a carried row the reader keeps it apart from: a shared name, its own name, the same name", function()
    local d = { type = "fiction", characters = {
        { name = "Elias Marsh", aliases = { "the Captain" } }, { name = "Jory" }, { name = "Keeper" }, { name = "Mira" },
    }, __dormant = {
        { name = "Captain Voss", aliases = { "the Captain", "Old Voss" }, category = "characters", source = "Vol 1",
          file = "/1", description = "Sank the first ferry." },
        { name = "Jory Pell", aliases = { "Jory" }, category = "characters", source = "Vol 1", file = "/1",
          description = "Keeps the inn." },
        { name = "Keeper", category = "characters", source = "Vol 1", file = "/1", description = "Kept the gate." },
        { name = "Mira", category = "characters", source = "Vol 1", file = "/1", description = "A child then." },
    } }
    local woken = XrayParser.wakeDormant(d, { never_pairs = {
        { "Captain Voss", "Elias Marsh" }, { "Jory", "Jory Pell" }, { "Keeper", "Keeper" } } })
    TestRunner:eq(#woken, 1, "only the one nobody keeps apart")
    TestRunner:eq(rowsTold(d), "Captain Voss|Jory Pell|Keeper", "the others stay on the carried list")
    TestRunner:eq(told(d.characters[1]), "Elias Marsh [the Captain]")
    TestRunner:eq(told(d.characters[2]), "Jory []")
    TestRunner:eq(told(d.characters[3]), "Keeper []")
    TestRunner:eq(told(d.characters[4]), "Mira [] Vol 1: A child then.")
end)

TestRunner:test("a row kept apart from one entry still finds its own under its next name", function()
    local d = { type = "fiction", characters = {
        { name = "Elias Marsh", aliases = { "the Captain" } }, { name = "The Drowned Man" } },
        __dormant = { { name = "Captain Voss", aliases = { "the Captain", "The Drowned Man" }, category = "characters",
            source = "Vol 1", file = "/1", description = "Sank the first ferry." } } }
    TestRunner:eq(#XrayParser.wakeDormant(d, { never_pairs = { { "Captain Voss", "Elias Marsh" } } }), 1)
    TestRunner:eq(told(d.characters[1]), "Elias Marsh [the Captain]")
    TestRunner:eq(told(d.characters[2]), "The Drowned Man [Captain Voss] Vol 1: Sank the first ferry.")
end)

TestRunner:test("a pair goes with a thing to its new name; an old name two things list is nobody's", function()
    local never = { { "Jory", "Jory Pell" } }
    -- An update named the boy in full, his old name is among his names now
    local d = { type = "fiction", characters = { { name = "Jory Tallow", aliases = { "Jory" } } },
        __dormant = { { name = "Jory Pell", aliases = { "Jory" }, category = "characters", source = "Vol 1", file = "/1",
            description = "Keeps the inn." } } }
    local now = XrayParser.neverPairsNow(d, never)
    TestRunner:eq(#now, 2)
    TestRunner:eq(now[1][1] .. "|" .. now[1][2], "Jory|Jory Pell", "the pair as it is stored")
    TestRunner:eq(now[2][1] .. "|" .. now[2][2], "Jory Tallow|Jory Pell", "and as the two are called now")
    TestRunner:eq(now[2].stored, never[1], "with the stored pair it stands for")
    TestRunner:eq(#XrayParser.wakeDormant(d, { never_pairs = never }), 0, "so the renamed entry does not take the row")
    -- The row too can come back under another name, from a nearer book
    d.__dormant = { { name = "Innkeeper Pell", aliases = { "Jory Pell", "Jory" }, category = "characters" } }
    now = XrayParser.neverPairsNow(d, never)
    TestRunner:eq(now[2][1] .. "|" .. now[2][2], "Jory Tallow|Innkeeper Pell")
    -- Two people here list the old name: which of them it was is not known
    d.characters[2] = { name = "Jory Fenn", aliases = { "Jory" } }
    now = XrayParser.neverPairsNow(d, never)
    TestRunner:eq(now[2][1] .. "|" .. now[2][2], "Jory|Innkeeper Pell")
    TestRunner:eq(#XrayParser.neverPairsNow(d, nil), 0)
    TestRunner:eq(#XrayParser.neverPairsNow(nil, never), 1, "without an X-Ray: the pairs as stored")
end)

TestRunner:test("a Never said of two of one name holds when one of them, or both, get another", function()
    local two, row = { { "Tobin", "tobin", entries = true } }, { { "Tobin", "tobin" } }
    local function now(d, never)
        local out = {}
        for i, p in ipairs(XrayParser.neverPairsNow(d, never)) do
            out[i] = p[1] .. "~" .. p[2] .. (p.entries_only and " entries" or "")
        end
        return table.concat(out, " | ")
    end
    local d = { type = "fiction", characters = { { name = "Tobin" }, { name = "Tobin" }, { name = "Toby", aliases = { "Tobin" } } } }
    TestRunner:eq(now(d, two), "Tobin~tobin entries", "while two have it: those two, and nobody who only lists it")
    d.characters = { { name = "Tobin" }, { name = "Miller Hale", aliases = { "Tobin" } } }
    TestRunner:eq(now(d, two), "Tobin~tobin entries | Miller Hale~Tobin entries")
    d.characters[1] = { name = "Tobin Reyl", aliases = { "TOBIN" } }
    TestRunner:eq(now(d, two), "Tobin~tobin entries | Miller Hale~Tobin Reyl entries")
    d.locations = { { name = "Tobin" }, { name = "Tobin Weir", aliases = { "Tobin" } } }
    TestRunner:eq(now(d, two), "Tobin~tobin entries | Miller Hale~Tobin Reyl entries | Tobin~Tobin Weir entries", "each kind by itself")
    d.locations = nil
    -- a carried row of the name is neither of the two: it comes back to its entry
    local carried = { name = "Tobin", aliases = { "the Boy" }, category = "characters", source = "Vol 1", file = "/1", description = "A boy then." }
    d.characters, d.__dormant = { { name = "Tobin Reyl", aliases = { "Tobin" } } }, { carried }
    TestRunner:eq(now(d, two), "Tobin~tobin entries")
    TestRunner:eq(XrayParser.namesKeptApart(d, two, { "Tobin Reyl", "Tobin" }), nil)
    TestRunner:eq(#XrayParser.wakeDormant(d, { never_pairs = two }), 1)
    TestRunner:eq(told(d.characters[1]), "Tobin Reyl [Tobin, the Boy] Vol 1: A boy then.")
    -- said of the row and the entry it holds between them, whatever the entry is called since
    d = { type = "fiction", characters = { { name = "Tobin Reyl", aliases = { "Tobin" } } }, __dormant = { carried } }
    TestRunner:eq(now(d, row), "Tobin~tobin | Tobin~Tobin Reyl")
    TestRunner:eq(#XrayParser.wakeDormant(d, { never_pairs = row }), 0)
    TestRunner:eq(told(d.characters[1]), "Tobin Reyl [Tobin]")
    local apart = XrayParser.namesKeptApart(d, row, { "Tobin Reyl", "Tobin" })
    TestRunner:eq(apart and apart["the boy"], true, "in another X-Ray too")
end)

TestRunner:test("an update's rename bridge does not join two people kept apart, under a new name either", function()
    local never = { { "Elias Marsh", "Captain Voss" } }
    local old = { type = "fiction", characters = { { name = "Commander Marsh", aliases = { "Elias Marsh" }, description = "Promoted." } } }
    XrayParser.merge(old, { characters = { { name = "Captain Voss", aliases = { "Commander Marsh" }, description = "Drowned." } } },
        { never_pairs = never })
    TestRunner:eq(#old.characters, 2)
    TestRunner:eq(told(old.characters[1]), "Commander Marsh [Elias Marsh]")
end)

TestRunner:test("what an entry took from the row before the reader said Never goes back: the lines, and the names that came with it", function()
    local never = { { "Captain Voss", "Elias Marsh" } }
    local function joined()
        return { type = "fiction", characters = {
            { name = "Elias Marsh", aliases = { "the Captain", "the Old Man", "Captain Voss", "Old Voss", "Lt Marsh" },
              background = {
                { source = "Vol 1", file = "/1", text = "Sank the first ferry." },
                { source = "Vol 2", file = "/2", text = "A cadet." } } },
            { name = "Mira", aliases = { "the child" }, background = { { source = "Vol 1", file = "/1", text = "A child then." } } },
        }, __dormant = {
            { name = "Captain Voss", aliases = { "the Captain", "the Old Man", "Old Voss" }, category = "characters",
              source = "Vol 1", file = "/1", description = "Sank the first ferry." },
        } }
    end
    local d = joined()
    TestRunner:eq(#XrayParser.wakeDormant(d, { never_pairs = never }), 0)
    TestRunner:eq(told(d.characters[1]), "Elias Marsh [the Captain, the Old Man, Lt Marsh] Vol 2: A cadet.",
        "the names the two really share were the entry's own")
    TestRunner:eq(told(d.characters[2]), "Mira [the child] Vol 1: A child then.", "nobody else loses anything")
    TestRunner:eq(rowsTold(d), "Captain Voss")
    d = joined()
    TestRunner:eq(XrayParser.giveBack(d, never), 1, "one entry changed")
    TestRunner:eq(XrayParser.giveBack(d, never), 0, "a second time there is nothing left")
    -- Both people are in the same earlier book: his own line from it was there
    -- first, so only the names came over
    d = joined()
    d.characters[1].background = { { source = "Vol 1", file = "/1", text = "A lieutenant then." } }
    XrayParser.giveBack(d, never)
    TestRunner:eq(told(d.characters[1]), "Elias Marsh [the Captain, the Old Man, Lt Marsh] Vol 1: A lieutenant then.")
end)

TestRunner:test("a name that is the entry's own is never taken for one that came with the row", function()
    -- The short name is what joined the two; "the Boy" came with the row
    local never = { { "Jory", "Jory Pell" } }
    local function short(background)
        return { type = "fiction", characters = { { name = "Jory Pell", aliases = { "Jory", "the Boy" }, background = background } },
            __dormant = { { name = "Jory", aliases = { "the Boy" }, category = "characters", source = "Vol 1", file = "/1",
                description = "Fetches water." } } }
    end
    local d = short({ { source = "Vol 1", file = "/1", text = "Fetches water." } })
    TestRunner:eq(XrayParser.giveBack(d, never), 1)
    TestRunner:eq(told(d.characters[1]), "Jory Pell [Jory]")
    -- Nothing says the row was ever joined: nothing is touched
    d = short(nil)
    TestRunner:eq(XrayParser.giveBack(d, never), 0)
    TestRunner:eq(told(d.characters[1]), "Jory Pell [Jory, the Boy]")
    -- The two met on the entry's own main name: every name of the row's came with it
    d = { type = "fiction", characters = { { name = "Jory", aliases = { "Jory Tallow", "Jory Pell", "the Innkeeper" } } },
        __dormant = { { name = "Jory Pell", aliases = { "Jory", "the Innkeeper" }, category = "characters" } } }
    TestRunner:eq(XrayParser.giveBack(d, never), 1)
    TestRunner:eq(told(d.characters[1]), "Jory [Jory Tallow]")
end)

TestRunner:test("in another X-Ray too, who the reader keeps apart is not found under a name the two share", function()
    local never = { { "Captain Voss", "Elias Marsh" } }
    -- This book: an update has renamed him, and a nearer book's row the captain
    local here = { type = "fiction", characters = { { name = "Commander Marsh", aliases = { "Elias Marsh", "the Captain" } } },
        __dormant = { { name = "Tobias Voss", aliases = { "Captain Voss", "Old Voss", "the Captain" }, category = "characters" } } }
    local his = { "Commander Marsh", "Elias Marsh", "the Captain" }
    local apart = XrayParser.namesKeptApart(here, never, his)
    local set = {}
    for name in pairs(apart) do set[#set + 1] = name end
    table.sort(set)
    TestRunner:eq(table.concat(set, "|"), "captain voss|old voss|tobias voss", "every name of the captain's but the shared one")
    TestRunner:eq(XrayParser.namesKeptApart(here, never, { "Mira" }), nil, "nothing is kept apart from her")
    TestRunner:eq(XrayParser.namesKeptApart(here, {}, his), nil)
    TestRunner:eq(XrayParser.namesKeptApart(nil, never, { "Elias Marsh" })["captain voss"], true, "without an X-Ray: by the pair as stored")
    local function found(data, names, set_apart)
        local item = XrayParser.findByIdentity(data, names, "characters", set_apart)
        return item and item.name
    end
    -- Another book, which knows the captain by yet another main name
    local there = { type = "fiction", characters = {
        { name = "The Drowned Man", aliases = { "Old Voss", "the Captain" } },
        { name = "The Cabin Boy", aliases = { "the Captain" } } } }
    TestRunner:eq(found(there, his), "The Drowned Man", "by the shared name alone, the first who has it")
    TestRunner:eq(found(there, his, apart), "The Cabin Boy", "kept apart: the next")
    -- An entry of his own main name is him, whatever else it lists
    local joined = { type = "fiction", characters = { { name = "Commander Marsh", aliases = { "Old Voss" } } } }
    TestRunner:eq(found(joined, his, apart), "Commander Marsh")
    -- The other way round: is the captain of that book in this one?
    local captain = { "The Drowned Man", "Old Voss", "Captain Voss", "the Captain" }
    TestRunner:eq(found(here, captain), "Commander Marsh")
    TestRunner:eq(found(here, { "Tobias Voss", "the Captain" }, XrayParser.namesKeptApart(here, never,
        { "Tobias Voss", "the Captain" })), nil, "no: he is on the carried list")
end)

TestRunner:test("the reader's link has the last word over two rows kept apart before", function()
    local d = { type = "fiction", characters = {}, __dormant = {
        { name = "Brannock", category = "characters", source = "Vol 1", file = "/1" },
        { name = "Brannock Sedge", category = "characters", source = "Vol 2", file = "/2" },
        { name = "Odalys", category = "characters", source = "Vol 2", file = "/2" },
    } }
    XrayParser.foldLedger(d, { { "Brannock", "Brannock Sedge" }, { "Brannock", "Odalys" } })
    TestRunner:eq(XrayParser.linkStubs(d, 1, "Brannock", 2, "Brannock Sedge"), true)
    TestRunner:eq(rowsTold(d), "Brannock|Odalys", "the two are one row")
    d = XrayParser.parse(XrayParser.serialize(d))
    d.__dormant[1].aliases = { "Brannock Sedge", "Odalys" }
    TestRunner:eq(XrayParser.foldLedger(d), 0, "what else the row is kept apart from stays")
end)

TestRunner:suite("B596: typeset apostrophes and hyphens read as typed")
TestRunner:test("matchNormalize folds the curly apostrophes and the typeset hyphens; the capitals copy the same", function()
    TestRunner:eq(XrayParser.matchNormalize("King\u{2019}s Landing"), "king's landing", "U+2019")
    TestRunner:eq(XrayParser.matchNormalize("\u{2018}O\u{2019}Brien\u{2019}"), "'o'brien'", "U+2018 too")
    TestRunner:eq(XrayParser.matchNormalize("O\u{02BC}Brien"), "o'brien", "the modifier letter apostrophe")
    TestRunner:eq(XrayParser.matchNormalize("Mary\u{2010}Jane and Mary\u{2011}Jane"), "mary-jane and mary-jane",
        "the hyphen and the non-breaking hyphen")
    TestRunner:eq(XrayParser.matchNormalizeKeepCase("King\u{2019}s Landing"), "King's Landing")
    TestRunner:eq(XrayParser.matchNormalize("King's Landing"), "king's landing", "the typed ones as they were")
end)
TestRunner:test("a name the AI wrote with a straight apostrophe or hyphen is found in a typeset text", function()
    local text = "They rode to King\u{2019}s Landing, where O\u{2019}Brien met Mary\u{2011}Jane and the Others\u{2019} guard."
    local norm, keep = XrayParser.matchNormalize(text), XrayParser.matchNormalizeKeepCase(text)
    local function hits(item)
        local set = XrayParser.matchTermSet(item)
        local out = {}
        for _idx, o in ipairs(XrayParser.occurrencesIn(norm, set, nil, keep)) do
            out[#out + 1] = keep:sub(o[1], o[2])
        end
        return table.concat(out, "|")
    end
    TestRunner:eq(hits({ name = "King's Landing" }), "King's Landing", "the span reads back from the capitals copy")
    TestRunner:eq(hits({ name = "O'Brien" }), "O'Brien")
    TestRunner:eq(hits({ name = "Mary-Jane" }), "Mary-Jane")
    TestRunner:eq(hits({ name = "the Others" }), "the Others", "a possessive's apostrophe stays outside the span")
end)
TestRunner:test("the exact keys agree, so a selection from the book opens the AI's entry", function()
    TestRunner:eq(XrayParser.exactQueryKeys("King\u{2019}s Landing")[1], XrayParser.exactKeys("King's Landing")[1])
    TestRunner:eq(XrayParser.exactQueryKeys("Mary\u{2011}Jane")[1], XrayParser.exactKeys("Mary-Jane")[1])
    TestRunner:eq(XrayParser.normalizeHandle("O\u{2019}Brien"), XrayParser.normalizeHandle("O'Brien"), "the containment layer too")
end)
TestRunner:test("the case-sensitive search pattern takes the book's apostrophe and hyphen too", function()
    TestRunner:eq(XrayParser.caseSearchRegex("O'Brien", 1), "O['\\u2019\\u2018\\u02BC][bB][rR][iI][eE][nN]")
    TestRunner:eq(XrayParser.caseSearchRegex("Mary-Jane", 0), "[mM][aA][rR][yY][-\\u2010\\u2011][jJ][aA][nN][eE]")
end)

TestRunner:test("alignedKeepCase: a character the fold shortens takes its folded bytes, the capitals after it stay readable (B598)", function()
    -- the unit harness has no utf8proc: a fold that shortens the fi ligature stands in
    local real_fold = XrayParser.foldCase
    XrayParser.foldCase = function(s) return (s:gsub("\239\172\129", "fi")):lower() end
    local text = "The \239\172\129rst time, past the drowned trees, the Drowned lit fires."
    local norm = (XrayParser.matchNormalize(text):gsub("\239\172\129", "fi"))
    local plain = XrayParser.matchNormalizeKeepCase(text)
    TestRunner:eq(#plain, #norm + 1, "the plain copy is one byte longer than the folded text")
    local keep = XrayParser.alignedKeepCase(text, norm)
    TestRunner:eq(keep, "The first time, past the drowned trees, the Drowned lit fires.", "aligned: the ligature folded, the capitals kept")
    TestRunner:eq(#keep, #norm)
    local set = XrayParser.matchTermSet({ name = "The Drowned", _caps = { ["the drowned"] = true } })
    TestRunner:eq(#XrayParser.occurrencesIn(norm, set, nil, plain), 2, "the shifted copy passed both as unreadable")
    local occ = XrayParser.occurrencesIn(norm, set, nil, keep)
    TestRunner:eq(#occ, 1, "aligned: the lowercase one is left out")
    TestRunner:eq(keep:sub(occ[1][1], occ[1][2]), "the Drowned")
    TestRunner:ok(XrayParser.spanCapsOk(norm, keep, occ[1][1], occ[1][2], 2))
    -- the lengths agree already: the copy as it is, nothing rebuilt
    local same = "Past the drowned trees, the Drowned lit fires."
    TestRunner:eq(XrayParser.alignedKeepCase(same, XrayParser.matchNormalize(same)), XrayParser.matchNormalizeKeepCase(same))
    -- a fold the rebuild cannot follow (a character dropped): the plain copy, as before
    local odd = "Caf\195\169 \239\172\129ne"
    TestRunner:eq(XrayParser.alignedKeepCase(odd, "cafe fine"), XrayParser.matchNormalizeKeepCase(odd), "a length nothing reaches: unchanged")
    XrayParser.foldCase = real_fold
end)
TestRunner:test("the chapter finders and the index scan read the aligned copy", function()
    local src = assert(io.open(PLUGIN_DIR .. "/koassistant/xray/xray_parser.lua", "r")):read("*a")
    local _, n = src:gsub("XrayParser%.alignedKeepCase%(chapter_text, text_lower%)", "")
    TestRunner:eq(n, 2, "findItemsInChapter and findCharactersInChapter")
    TestRunner:ok(src:find("local kept = XrayParser.alignedKeepCase(text, folded)", 1, true) ~= nil, "the search's capitals copy")
    local idx = assert(io.open(PLUGIN_DIR .. "/koassistant/xray/xray_index.lua", "r")):read("*a")
    TestRunner:ok(idx:find("keep = keep or XrayParser.alignedKeepCase(text, norm)", 1, true) ~= nil, "the index scan")
end)
TestRunner:test("exactLookupHits: the lookup's exact filter reads not matched and capitals only (B601)", function()
    local data = { type = "fiction", characters = {
        { name = "Mike", aliases = { "Michael" }, description = "a man" },
        { name = "Mikey", description = "a boy" },
        { name = "The Others", description = "a faction" },
    } }
    XrayParser.mergeUserAliases(data, {
        ["Mike"] = { ignore = { "Mike" } },
        ["The Others"] = { case = { ["the others"] = "capitals" } },
    })
    TestRunner:ok(data.characters[1]._name_off, "Mike set to not matched")
    local function names(hits)
        local out = {}
        for _idx, r in ipairs(hits) do out[#out + 1] = r.item.name end
        return table.concat(out, ",")
    end
    local results = XrayParser.searchAll(data, "mike", { skip_description = true })
    TestRunner:eq(names(results), "Mike,Mikey", "the substring search lists both")
    TestRunner:eq(names(XrayParser.exactLookupHits(results, "mike")), "", "not matched: no exact hit; Mikey is not exact")
    results = XrayParser.searchAll(data, "michael", { skip_description = true })
    TestRunner:eq(names(XrayParser.exactLookupHits(results, "Michael")), "Mike", "the alias still opens the entry")
    results = XrayParser.searchAll(data, "the others", { skip_description = true })
    TestRunner:eq(names(results), "The Others")
    TestRunner:eq(names(XrayParser.exactLookupHits(results, "the others")), "", "capitals only: the lowercase query opens nothing")
    TestRunner:eq(names(XrayParser.exactLookupHits(results, "The Others")), "The Others")
    TestRunner:eq(names(XrayParser.exactLookupHits(results, "THE OTHERS")), "The Others", "capitals pass")
    TestRunner:eq(#XrayParser.exactLookupHits(results, ""), 0)
    local plain = { type = "fiction", characters = { { name = "Mike" } } }
    results = XrayParser.searchAll(plain, "MIKE", { skip_description = true })
    TestRunner:eq(names(XrayParser.exactLookupHits(results, "MIKE")), "Mike", "no record: any case, as before")
    local src = assert(io.open(PLUGIN_DIR .. "/koassistant/ui/dialogs.lua", "r")):read("*a")
    TestRunner:ok(src:find("local exact = XrayParser.exactLookupHits(results, query)", 1, true) ~= nil, "the lookup's fast path uses it")
    TestRunner:ok(src:find("normalizeArabic(h:lower()) == query_exact", 1, true) == nil, "the raw comparison is gone")
end)

-- (table.sort alone shuffles rows that are equal: a search listed people and
-- places mixed, in another order than the X-Ray's)
TestRunner:test("rows that match equally well keep the X-Ray's own order (B012)", function()
    local data = { type = "fiction", characters = {}, locations = {} }
    for i = 1, 9 do
        data.characters[i] = { name = "Keeper " .. i, aliases = { "the ferryman" }, description = "d" }
        data.locations[i] = { name = "Landing " .. i, aliases = { "the ferryman" }, description = "d" }
    end
    data.characters[10] = { name = "The Ferryman", description = "d" }
    local function names(rows)
        local out = {}
        for i, r in ipairs(rows) do out[i] = r.item.name end
        return table.concat(out, ",")
    end
    local own = {}
    for i = 1, 9 do own[i] = "Keeper " .. i end
    for i = 1, 9 do own[9 + i] = "Landing " .. i end
    own = table.concat(own, ",")
    TestRunner:eq(names(XrayParser.searchAll(data, "the ferryman")), "The Ferryman," .. own,
        "a main name first, then everybody of that nickname as the X-Ray lists them")
    TestRunner:eq(names(XrayParser.searchAll(data, "the ferryman", { exact = true })), "The Ferryman," .. own)
    -- Mentions: by count, and equal counts in the X-Ray's order
    local text = {}
    for i = 1, 9 do text[i] = "Keeper " .. i .. " spoke. Landing " .. i .. " lay still." end
    text[10] = "Landing 5 again."
    TestRunner:eq(names(XrayParser.findItemsInChapter(data, table.concat(text, " "))),
        "Landing 5," .. (own:gsub(",Landing 5", "")))
end)

TestRunner:suite("the sweep of 2026-11-06: one case fold for every search; the chapter finders count cheap first")

TestRunner:test("the exact route, searchAll and searchCharacters fold case through XrayParser.foldCase", function()
    -- a toy fold standing in for utf8proc's (the unit suite has none): three
    -- Cyrillic capitals; everything else as string.lower
    local saved = XrayParser.foldCase
    local MAP = { ["А"] = "а", ["Н"] = "н", ["Д"] = "д", ["Е"] = "е" }
    XrayParser.foldCase = function(text)
        return (text:lower():gsub("[\208\209][\128-\191]", function(c) return MAP[c] or c end))
    end
    local data = { type = "fiction", characters = {
        { name = "Анна", aliases = { "дед" }, description = "x" },
        { name = "Anna", description = "z" } } }
    local set = {}
    XrayParser.foldExactHandles(data, set)
    TestRunner:ok(XrayParser.matchExactHandle(set, "АННА"), "the route: capitals")
    TestRunner:ok(XrayParser.matchExactHandle(set, "анна"), "the route: lowercase")
    TestRunner:ok(XrayParser.matchExactHandle(set, "Дед"), "an alias")
    TestRunner:ok(not XrayParser.matchExactHandle(set, "Никто"), "a miss stays a miss")
    TestRunner:eq(#XrayParser.searchAll(data, "АННА"), 1, "fuzzy search, capitals")
    TestRunner:eq(#XrayParser.searchAll(data, "Дед", { exact = true }), 1, "exact search, an alias")
    TestRunner:eq(#XrayParser.searchCharacters(data, "АННА"), 1, "searchCharacters")
    TestRunner:eq(XrayParser.normalizeHandle("АННА"), "анна", "normalizeHandle")
    local with_ledger = { [XrayParser.DORMANT_KEY] = { { name = "Данна", category = "characters", description = "d" } } }
    TestRunner:eq(#XrayParser.searchLedger(with_ledger, "ДАННА"), 1, "searchLedger")
    XrayParser.foldCase = saved
end)

TestRunner:test("the chapter finders count without the containing handles first, then with them", function()
    local data = XrayParser.parse('{"characters":[{"name":"Vivian Kubrick","description":"a"},{"name":"Kubrick","description":"b"},{"name":"Nobody","description":"c"}]}')
    local text = "Vivian Kubrick came in. Kubrick left. Vivian Kubrick again."
    local items = XrayParser.findItemsInChapter(data, text)
    local by = {}
    for _i, r in ipairs(items) do by[r.item.name] = r.count end
    TestRunner:eq(by["Vivian Kubrick"], 2)
    TestRunner:eq(by["Kubrick"], 1, "the inner hits inside the longer name are not his")
    TestRunner:eq(by["Nobody"], nil, "a name the text lacks is not listed")
    local chars = XrayParser.findCharactersInChapter(data, text)
    local byc = {}
    for _i, r in ipairs(chars) do byc[r.item.name] = r.count end
    TestRunner:eq(byc["Kubrick"], 1)
    TestRunner:eq(byc["Vivian Kubrick"], 2)
    -- the same as the handles-always count
    local norm = XrayParser.matchNormalize(text)
    local keep = XrayParser.alignedKeepCase(text, norm)
    local k = data.characters[2]
    TestRunner:eq(XrayParser.countItemOccurrences(k, norm, XrayParser.containingMatchHandles(data, k), keep), 1)
end)

-- Audit 2026-11-12 (the matching reviewer). What needs KOReader's own fold
-- (invalid bytes in it, a capital whose fold changes length) is checked on
-- the real runtime by tests/scenarios/s11_matching_runtime.lua; here the
-- parts that are plain byte logic.
TestRunner:test("audit: the marks of Armenian and Ethiopic end a word, so a name before them matches", function()
    local function hits(text, name)
        local set = XrayParser.matchTermSet({ name = name }, "all")
        return #XrayParser.occurrencesIn(XrayParser.matchNormalize(text), set)
    end
    local ARM = "\212\177\214\128\214\130\213\189\213\181\213\161\213\175"
    TestRunner:eq(hits(ARM .. "\214\137 " .. ARM .. "\213\157 " .. ARM, ARM), 3)
    local ETH = "\225\138\160\225\137\160\225\137\160"
    TestRunner:eq(hits(ETH .. "\225\141\163 " .. ETH .. "\225\141\162 " .. ETH, ETH), 3)
    -- a longer word of the script is still no hit
    TestRunner:eq(hits(ARM .. "\213\171\214\129", ARM), 0)
end)

TestRunner:test("audit: a lookup folds typeset apostrophes and hyphens on its substring path too", function()
    local data = { characters = { { name = "O'Brannagh", description = "A pilot." },
        { name = "R2\226\128\145D9", description = "A machine." } } }
    TestRunner:eq(#XrayParser.searchAll(data, "O\226\128\153Brannagh", { skip_description = true }), 1)
    TestRunner:eq(#XrayParser.searchAll(data, "R2-D9", { skip_description = true }), 1)
    TestRunner:eq(#XrayParser.searchAll(data, "Nobody", { skip_description = true }), 0)
end)

TestRunner:test("audit: no text reaches KOReader's utf8proc without its invalid bytes masked", function()
    local SR = require("koassistant.request.scope_resolver")
    TestRunner:eq(SR.utf8Mask("Ann\255a"), "Ann?a")
    TestRunner:eq(SR.utf8Mask("caf\195"), "caf?")
    TestRunner:eq(SR.utf8Mask("a\237\160\189b"), "a???b")
    TestRunner:eq(SR.utf8Mask("\192\175"), "??")
    local clean = "caf\195\169 \228\184\173 \240\159\148\141"
    TestRunner:ok(SR.utf8Mask(clean) == clean)
    TestRunner:eq(#SR.utf8Mask("x\255\254y\128"), 5)
    -- every call of the wrapper's two NULL-returning functions is behind the mask
    local function read(rel)
        local here = debug.getinfo(1, "S").source:match("@?(.*)")
        local root = here:match("(.+)/tests/unit/[^/]+$") or "."
        local f = assert(io.open(root .. "/" .. rel, "r"))
        local text = f:read("*a")
        f:close()
        return text
    end
    -- (the book search folds through matchNormalize: it has no call of its own)
    TestRunner:ok(not read("koassistant/tools/book_tools.lua"):find("utf8proc", 1, true))
    for _i, rel in ipairs({ "koassistant/xray/xray_parser.lua" }) do
        local src = read(rel)
        local calls, guarded = 0, 0
        for line_start in src:gmatch("()pcall%(Utf8Proc%.[%w_]+, text") do
            local call = src:sub(line_start, line_start + 60)
            if call:find("Utf8Proc.lowercase, text", 1, true) or call:find("Utf8Proc.normalize_NFC, text", 1, true) then
                calls = calls + 1
                local before = src:sub(math.max(1, line_start - 260), line_start)
                if before:find('utf8Mask(text)', 1, true) then guarded = guarded + 1 end
            end
        end
        TestRunner:ok(calls > 0 and guarded == calls)
    end
end)

TestRunner:suite("formatItemDetail: who an event involves")
TestRunner:test("a story's event lists its characters, an argument's step its references, each under its own word", function()
    local story = XrayParser.formatItemDetail(
        { event = "The bridge falls", chapter = "Chapter 4", significance = "The road north is cut.",
            characters = { "Sella Varn", "Old Brask" } }, "timeline")
    TestRunner:ok(story:find("Characters: Sella Varn, Old Brask", 1, true), "a timeline event names its characters")
    local step = XrayParser.formatItemDetail(
        { event = "The second objection", chapter = "Part II", significance = "The first reply no longer holds.",
            references = { "Deferred cost", "Halden" } }, "argument_development")
    TestRunner:ok(step:find("References: Deferred cost, Halden", 1, true), "an argument's step names its references")
    TestRunner:ok(not step:find("Characters:", 1, true), "and never calls concepts characters")
    -- an empty characters list does not hide the references
    local mixed = XrayParser.formatItemDetail(
        { event = "A turn", characters = {}, references = { "Deferred cost" } }, "argument_development")
    TestRunner:ok(mixed:find("References: Deferred cost", 1, true), "an empty list is no list")
end)
TestRunner:test("the browser's page leaves the line out: the names are its buttons and its list", function()
    for _idx, case in ipairs({
        { key = "timeline", item = { event = "The bridge falls", significance = "Cut off.", characters = { "Sella Varn" } } },
        { key = "argument_development", item = { event = "The second objection", significance = "A turn.",
            references = { "Deferred cost" } } },
    }) do
        local page = XrayParser.formatItemDetail(case.item, case.key, { omit_connections = true })
        TestRunner:ok(not page:find("Characters:", 1, true) and not page:find("References:", 1, true),
            case.key .. ": no names line on the page")
        TestRunner:ok(page:find(case.item.significance, 1, true), case.key .. ": the text stays")
        -- what a chat about the entry sends keeps them
        local sent = XrayParser.formatItemDetail(case.item, case.key)
        TestRunner:ok(sent:find((case.item.characters or case.item.references)[1], 1, true), case.key .. ": the chat's text keeps the names")
    end
end)

print("  [what the entries of a list are (B1043)]")
TestRunner:test("every list of the three types is an entry's, an event's or the status block's", function()
    local kinds = { entry = {}, event = {}, status = {} }
    for _idx, data in ipairs({
        { type = "fiction", characters = {}, current_state = {} }, { type = "fiction", characters = {}, conclusion = {} },
        { type = "nonfiction", key_figures = {}, current_position = {} }, { type = "academic", key_concepts = {} },
    }) do
        for _idx2, cat in ipairs(XrayParser.getCategories(data)) do kinds[XrayParser.kindOf(cat.key)][cat.key] = true end
    end
    local function list(of)
        local keys = {}
        for key in pairs(of) do keys[#keys + 1] = key end
        table.sort(keys)
        return table.concat(keys, " ")
    end
    TestRunner:eq(list(kinds.event), "argument_development timeline")
    TestRunner:eq(list(kinds.status), "conclusion current_position current_state")
    TestRunner:eq(list(kinds.entry), "arguments characters core_concepts figures_data findings foundations"
        .. " key_concepts key_figures lexicon locations methodology referenced_works technical_terms terminology themes")
end)

print(string.format("  Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
