-- Unit tests for koassistant/xray/xray_update.lua: the update of an X-Ray entry
-- by entry (B1004): what a step asks, how its answer is read (XrayParser.
-- parseUpdate) and what the program does with it. The cases of the measured
-- trial stand here with invented people.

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

local Actions = require("koassistant.prompts.actions")
local XrayEntry = require("koassistant.xray.xray_entry")
local XrayParser = require("koassistant.xray.xray_parser")
local XrayUpdate = require("koassistant.xray.xray_update")

local TestRunner = { passed = 0, failed = 0 }
function TestRunner:suite(name) print(string.format("\n  [%s]", name)) end
function TestRunner:test(name, fn)
    local ok, err = pcall(fn)
    if ok then self.passed = self.passed + 1; print("    ✓ " .. name)
    else self.failed = self.failed + 1; print("    ✗ " .. name); print("      Error: " .. tostring(err)) end
end
local function eq(a, b, msg)
    if a ~= b then error(string.format("%s: expected %q, got %q", msg or "eq", tostring(b), tostring(a)), 2) end
end
local function ok(v, msg) if not v then error(msg or "not true", 2) end end
local function has(text, part, msg)
    if not text:find(part, 1, true) then error((msg or "missing") .. ": " .. part, 2) end
end
local function hasNot(text, part, msg)
    if text:find(part, 1, true) then error((msg or "there") .. ": " .. part, 2) end
end

-- Any X-Ray as one string, keys in order: two that print the same are the same
local function show(v)
    if type(v) ~= "table" then return type(v) == "string" and string.format("%q", v) or tostring(v) end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local out = {}
    for _i, k in ipairs(keys) do out[#out + 1] = tostring(k) .. "=" .. show(v[k]) end
    return "{" .. table.concat(out, ",") .. "}"
end

local PROMPT = Actions.book.xray.update_prompt

-- The X-Ray of a first build at 10%, stored: 1 Mara Venn, 2 Old Venn, 3 Tobin,
-- 4 The Crossing, 5 the river, 6 sweep
local function begun(at)
    local data = XrayParser.parse([=[{"type": "fiction",
     "characters": [
      {"name": "Mara Venn", "identity": "The ferry keeper's daughter, who tells the story.", "aliases": ["Mara"],
       "role": "Protagonist", "description": "She keeps the ledger of the crossing.",
       "connections": ["Old Venn (father)", "Tobin (friend)"]},
      {"name": "Old Venn", "aliases": ["Venn"], "role": "Supporting", "description": "The ferry keeper. He is ill.",
       "connections": ["Mara Venn (daughter)"]},
      {"name": "Tobin", "identity": "A boatwright's apprentice at the lower landing.", "aliases": [],
       "role": "Supporting", "description": "He mends the ferry's hull."}],
     "locations": [{"name": "The Crossing", "identity": "The ferry landing where the story is set.",
       "description": "A river landing.", "significance": "Home.", "references": ["Mara Venn"]}],
     "themes": [{"name": "The river", "identity": "What gives and takes in every life here.",
       "description": "It rises early.", "references": ["The Crossing"]}],
     "lexicon": [{"term": "sweep", "definition": "A long oar."}],
     "timeline": [{"event": "The ferry breaks its line.", "chapter": "1"}],
     "current_state": {"summary": "The river is rising."}}]=])
    return XrayEntry.begin(data, at or 10)
end

local SLICE = "Tobin went up to the mill. Old Venn slept. A stranger named Tobin, a miller, came."

local function request(data, opts)
    opts = opts or {}
    opts.at = opts.at or 20
    opts.text = opts.text or SLICE
    return XrayUpdate.request(data, opts.prompt or PROMPT, opts)
end

-- One whole step: the request, the answer as text, the merge (into a copy: a
-- merge works on the tables it is handed)
local function step(data, answer, opts)
    opts = opts or {}
    data = XrayParser.parse(XrayParser.serialize(data))
    local req = request(data, opts)
    local delta = assert(XrayParser.parseUpdate(answer))
    req.asked = opts.asked or req.asked
    local out, notes = XrayUpdate.merge(req, delta, {
        never_pairs = opts.never_pairs, reader_names = opts.reader_names, reader_named = opts.reader_named })
    -- what is stored is what is read back
    return assert(XrayParser.parse(XrayParser.serialize(out))), notes, req
end

local function entry(data, name, nth)
    for _i, cat in ipairs(XrayEntry.ORDER) do
        for _j, item in ipairs(data[cat] or {}) do
            if XrayEntry.nameOf(item) == name then
                nth = (nth or 1) - 1
                if nth == 0 then return item, cat end
            end
        end
    end
    return nil
end
local function count(data, name)
    local n = 0
    while entry(data, name, n + 1) do n = n + 1 end
    return n
end
local function noted(notes, kind)
    for _i, n in ipairs(notes) do
        if n == kind or n:match("^[^:]+") == kind then return true end
    end
    return false
end
local function tieTo(item, name)
    for _i, s in ipairs(item.connections or item.references or {}) do
        local n, word = s:match("^(.-)%s*%((.*)%)$")
        if (n or s) == name then return word or "" end
    end
    return nil
end
local function whole(data)
    for _i, cat in ipairs(XrayEntry.ORDER) do
        for _j, item in ipairs(data[cat] or {}) do
            local p = XrayEntry.parts(item, cat)
            if not p.fits then error("the private part of " .. XrayEntry.nameOf(item) .. " does not fit", 2) end
        end
    end
end

-- ── The request ──────────────────────────────────────────────────────────
TestRunner:suite("the request")

TestRunner:test("every entry stands on a line with its id, its names, its role and who it is", function()
    local c = request(begun()).context
    has(c, "[1] Mara Venn (also: Mara) [Protagonist]. The ferry keeper's daughter, who tells the story.\n")
    has(c, "[2] Old Venn (also: Venn) [Supporting]. The ferry keeper.\n", "no opening sentence: the start of the text")
    has(c, "\n\nlexicon:\n[6] sweep\n", "a term is its name alone")
end)

TestRunner:test("only the entries the new text names are given in full, with their links from both sides", function()
    local req = request(begun())
    has(req.context, 'In full (2 of the entries above):\n{"id":2,"name":"Old Venn"')
    has(req.context, '{"id":3,"name":"Tobin","role":"Supporting","identity":"A boatwright\'s apprentice at the lower landing."')
    has(req.context, '"links":["[1] Mara Venn (to them, this entry is: friend)"]')
    hasNot(req.context, '{"id":1,')
    eq(req.asked.named, 2)
    hasNot(request(begun(), { text = "The Tobinsons came by." }).context, '{"id":3,', "a name inside a longer word")
end)

TestRunner:test("what stands on record is said with its position, and the private parts are not in it", function()
    local data = begun()
    data.characters[1].background = { { source = "Another book", text = "She was a child then." } }
    data = step(data, '{"developments": [{"id": 1, "now": "She takes over the ferry."}]}', { at = 20 })
    local c = request(data, { at = 30, from = 20, text = "Mara rows." }).context
    has(c, "Status at 20%: {\"summary\":\"The river is rising.\"}")
    has(c, '"since":["at 20%: She takes over the ferry."]')
    has(c, "timeline (the last events on record; 0 earlier ones are kept by the program):\n{\"event\":\"The ferry breaks its line.\",\"chapter\":\"1\"}")
    for _i, private in ipairs({ '"_e"', "__entries", "background", "Another book" }) do hasNot(c, private) end
end)

TestRunner:test("the instructions name the X-Ray's own lists and take the old ones' place; the closing and what follows it stay", function()
    local clause = "\n\nThis X-Ray deliberately tracks ONLY these entry categories: characters, locations, lexicon."
    local req = request(begun(), { prompt = PROMPT .. clause })
    has(req.prompt, 'for example {"characters": [...], "lexicon": [...]}')
    has(req.prompt, '- "timeline": the significant events of the new content, in the shape of the events shown above.')
    has(req.prompt, "the numbers go on from 7, each used once")
    has(req.prompt, "{cached_result}\n\nNew content since then")
    eq(req.prompt:sub(-#clause), clause, "the clauses added to the prompt")
    has(req.prompt, "CRITICAL: This must remain spoiler-free up to {reading_progress}.")
    for _i, old in ipairs({ "{entity_index}", "Output ONLY the new or changed entries", "REPLACES the old one",
        "never pronouns", "<<" }) do hasNot(req.prompt, old) end
    local _s, twice = req.prompt:gsub("An alias is a NAME the text uses", "")
    eq(twice, 2, "the alias rule stands in the guidelines and in the closing")
end)

TestRunner:test("no combination of type, depth, status and categories leaves a hole in the words", function()
    local other = XrayParser.parse([=[{"type": "nonfiction", "key_figures": [{"name": "Ada Roe", "description": "A surveyor."}],
        "core_concepts": [{"name": "Datum", "description": "A level all heights are read from."}],
        "current_position": {"summary": "The survey begins."}}]=])
    for _i, data in ipairs({ begun(), XrayEntry.begin(other, 10) }) do
        local kind = data.type
        for _j, depth in ipairs({ "standard", "light", "deep" }) do
            for _k, status in ipairs({ "on", "off", "end" }) do
                for _l, cats in ipairs({ "full", "people", "places,terms", "events", "ideas" }) do
                    local keys = cats ~= "full" and Actions.xrayCategoryKeysFor(cats, kind) or nil
                    local where = table.concat({ kind, depth, status, cats }, " ")
                    local req = request(data, { depth = depth ~= "standard" and depth or nil, categories = keys,
                        status = status ~= "on" and status or nil,
                        status_line = Actions.xrayUpdateStatusLine(status, kind) })
                    if cats == "events" then
                        -- a list of events alone has no entry to go by: today's way
                        ok(req == nil, where)
                    else
                        hasNot(req.prompt .. req.context, "<<", where)
                        hasNot(req.prompt, "%s", where)
                        hasNot(req.prompt, "nil", where)
                        eq(req.prompt:find('"ties" of a new person', 1, true) ~= nil,
                            cats == "full" or cats == "people", where .. ": the ties' rule goes with people")
                        eq(req.prompt:find("the significant events", 1, true) ~= nil, cats == "full", where .. ": events")
                        eq(req.prompt:find("in the shape of the events shown above", 1, true) ~= nil,
                            cats == "full" and kind == "fiction", where .. ": events on record give the shape")
                    end
                end
            end
        end
    end
end)

TestRunner:test("how many get an entry follows the depth", function()
    local passing = "a name that is only mentioned in passing gets no entry"
    has(request(begun()).prompt, passing)
    hasNot(request(begun(), { depth = "deep" }).prompt, passing, "an X-Ray kept deep leaves nobody out")
    local light = request(begun(), { depth = "light" }).prompt
    has(light, "This X-Ray is kept light.")
    has(light, "leave the field out of the others")
    hasNot(light, "however minor")
end)

TestRunner:test("the status: written, kept out, or the Conclusion at the end of the work", function()
    has(request(begun()).prompt, '- "current_state": ALWAYS present, and first.')
    local off = request(begun(), { status = "off", status_line = Actions.xrayUpdateStatusLine("off") })
    has(off.prompt, "This X-Ray keeps no status object")
    hasNot(off.prompt, "ALWAYS present, and first")
    hasNot(off.context, "The river is rising.")
    local done = request(begun(), { status = "end", status_line = Actions.xrayUpdateStatusLine("end", "fiction") })
    has(done.prompt, 'This update reaches the END of the work')
    has(done.prompt, '"conclusion"')
    hasNot(done.prompt, "ALWAYS present, and first")
end)

TestRunner:test("a prompt of another shape is not taken apart (the caller goes today's way)", function()
    ok(request(begun(), { prompt = "Update this X-Ray: {cached_result}" }) == nil)
    ok(request(XrayEntry.begin(XrayParser.parse('{"type":"academic","findings":[{"name":"A"}]}'), 5)) == nil, "nor a research paper's X-Ray")
    ok(request(begun(), { categories = { "timeline" } }) == nil, "nor one that keeps its events alone")
end)

TestRunner:test("names carried from other books: the ones the new text mentions, and the rule for them", function()
    local data = begun()
    data.__dormant = { { name = "Sela Marsh", aliases = { "Sela" }, source = "Book One" },
        { name = "Bran", aliases = {}, source = "Book One" } }
    local req = request(data, { text = "Sela rows with Tobin." })
    has(req.context, "\n\nNames carried from related books that the new content mentions")
    has(req.context, "Sela Marsh (Sela)")
    hasNot(req.context, "Bran")
    has(req.prompt, "A name carried from a related book")
    hasNot(request(data, { text = "Tobin rows." }).prompt, "A name carried from a related book")
end)

-- ── What a step asks for ─────────────────────────────────────────────────
TestRunner:suite("what a step asks for")

local function withLines(data, id, ...)
    local X = XrayEntry.open(data)
    for _i, at in ipairs({ ... }) do
        table.insert(X.by_id[id].lines, { at = at, text = "Something new at " .. at .. "." })
    end
    return XrayEntry.close(X)
end

TestRunner:test("a text is written again after three lines, or after two on a text twenty points old", function()
    local data = withLines(withLines(withLines(begun(), 1, 11, 12, 13), 2, 12, 13), 3, 12)
    eq(table.concat(request(data, { at = 15 }).asked.describe, ","), "1", "three lines")
    eq(table.concat(request(data, { at = 30 }).asked.describe, ","), "1,2", "two lines, twenty points on")
    has(request(data, { at = 30 }).prompt, "write these entries again, because several lines have gathered since their description was written: ids 1, 2.")
    eq(table.concat(request(data, { at = 100, status = "end", status_line = "- x" }).asked.describe, ","), "1,2,3", "the last step")
    has(request(data, { at = 15 }).context, '{"id":1,', "an entry asked for is given in full though the text does not name it")
    has(request(begun()).prompt, '- "describe": not asked for at this step: leave this key out.')
end)

TestRunner:test("an entry nothing is known of beside its text is not due before it has news", function()
    local data = begun()
    data.characters[3]._e = nil
    eq(#request(data, { at = 40 }).asked.describe, 0)
end)

TestRunner:test("at most six in one step, the ones with the most lines first; fourteen in the last", function()
    local data = begun()
    local X = XrayEntry.open(data)
    for i = 1, 20 do
        local E = XrayEntry.add(X, "characters", { name = "Hand " .. i, description = "A hand on the ferry." }, 10)
        for k = 1, i <= 10 and 3 or 5 do E.lines[k] = { at = 11, text = "News " .. k .. "." } end
    end
    data = XrayEntry.close(X)
    local req = request(data, { at = 12 })
    eq(#req.asked.describe, 6)
    eq(XrayEntry.nameOf(req.X.by_id[req.asked.describe[1]].item), "Hand 11")
    eq(#request(data, { at = 100, last_step = true }).asked.describe, 14)
end)

TestRunner:test("two that share a name are asked about, twice at most, and never when it is known", function()
    local data = begun()
    local X = XrayEntry.open(data)
    local miller = XrayEntry.add(X, "characters", { name = "Tobin", identity = "The miller.", description = "He grinds." }, 20)
    data = XrayEntry.close(X)
    local pair = "3-" .. miller.id
    local function asked(d, opts)
        local out = {}
        for i, p in ipairs(request(d, opts).asked.pairs) do out[i] = p[1] .. "-" .. p[2] end
        return table.concat(out, " ")
    end
    eq(asked(data), pair)
    has(request(data).prompt, "The program asks about these pairs, whose entries share a name: [3, " .. miller.id .. "].")
    eq(asked(data, { never_pairs = { { "tobin", "tobin" } } }), "", "the reader has said they are two")
    data = step(data, "{}", { at = 30 })
    eq(asked(data), pair, "asked once")
    data = step(data, "{}", { at = 40 })
    eq(asked(data), "", "asked twice")
    local apart = step(data, '{"apart": [[3, ' .. miller.id .. ']]}', { at = 50 })
    eq(asked(apart), "")
    eq(#XrayEntry.apartPairs(apart), 1)
end)

TestRunner:test("... the older one first, whichever of them the shared name is written in, and a short name counts", function()
    local X = XrayEntry.open(begun())
    XrayEntry.add(X, "characters", { name = "Ann", description = "A maid." }, 10)
    XrayEntry.add(X, "characters", { name = "Mrs Reed", aliases = { "Ann" }, description = "She keeps the inn." }, 10)
    local data = XrayEntry.close(X)
    has(request(data).prompt, "whose entries share a name: [7, 8]. Put each")
    -- the reader's word, whichever of the two it names first
    eq(#request(data, { never_pairs = { { "Ann", "Mrs Reed" } } }).asked.pairs, 0)
    eq(#request(data, { never_pairs = { { "Mrs Reed", "Ann" } } }).asked.pairs, 0)
    -- a doubt about somebody who is gone since (the duplicate review)
    data.__entries.pairs = { ["7-8"] = "apart", ["3-40"] = 0 }
    eq(#request(data).asked.pairs, 0)
end)

-- ── The answer ───────────────────────────────────────────────────────────
TestRunner:suite("new entries")

TestRunner:test("a second bearer of a listed name gets an entry of its own, set apart from the first", function()
    local data, notes = step(begun(), [=[{"new": {"characters": [{"id": 7, "name": "Tobin", "not": 3, "role": "Minor",
        "identity": "The miller at the upper weir, a stranger to the crossing.", "description": "He owns the mill.",
        "ties": [{"is": "namesake", "of": 3, "who_is": "namesake"}]}]}}]=])
    eq(count(data, "Tobin"), 2)
    ok(noted(notes, "not"))
    eq(#XrayEntry.apartPairs(data), 1)
    eq(entry(data, "Tobin", 2).description, "The miller at the upper weir, a stranger to the crossing. He owns the mill.")
    eq(entry(data, "Tobin").description, "A boatwright's apprentice at the lower landing. He mends the ferry's hull.")
    whole(data)
end)

TestRunner:test("each of two entries of one name is opened by the tie that means it", function()
    local data = step(begun(), [=[{"new": {"characters": [
        {"id": 7, "name": "Tobin", "not": 3, "identity": "The miller at the upper weir.", "description": "He owns the mill.", "ties": []},
        {"id": 8, "name": "Ilse", "identity": "The miller's wife.", "description": "She pays the toll.",
         "ties": [{"is": "wife", "of": 7, "who_is": "husband"}]}]}}]=])
    local ilse, first, second = entry(data, "Ilse"), entry(data, "Tobin"), entry(data, "Tobin", 2)
    eq(ilse.connections[1], "Tobin (husband)")
    local rows = XrayParser.connectionsOf(data, ilse, "characters")
    ok(rows[1].item == second, "her husband is the miller")
    eq(rows[1].relationship, "husband")
    eq(rows[1].button_text, "Tobin")
    rows = XrayParser.connectionsOf(data, entry(data, "Mara Venn"), "characters")
    ok(rows[2].item == first, "the narrator's friend is the apprentice")
    for _i, row in ipairs(XrayParser.connectionsOf(data, first, "characters")) do
        ok(row.item ~= ilse, "the apprentice has no wife")
    end
end)

TestRunner:test("an entry sent again as new stays the listed one: its names are taken, its text only as news", function()
    local data, notes = step(begun(), [=[{"new": {"characters": [{"id": 7, "name": "Old Venn", "identity": "The ferry keeper.",
        "aliases": ["the old man of the river"], "description": "He has taken to his bed and hands the ledger over to Mara for good."}]}}]=])
    eq(count(data, "Old Venn"), 1)
    ok(noted(notes, "new_but_listed"))
    eq(entry(data, "Old Venn").description, "The ferry keeper. He is ill.\n\n20%: He has taken to his bed and hands the ledger over to Mara for good.",
        "who he is stands there already")
    eq(entry(data, "Old Venn").aliases[2], "the old man of the river")
    data, notes = step(begun(), [=[{"new": {"characters": [{"id": 7, "name": "Old Venn", "identity": "The ferry keeper.",
        "description": "The ferry keeper, who is ill."}]}}]=])
    eq(entry(data, "Old Venn").description, "The ferry keeper. He is ill.", "it only says again who he is")
    ok(noted(notes, "resent_text_dropped"))
end)

TestRunner:test("a new entry that lists a listed main name among its names stays its own, and the pair is asked about", function()
    local data, notes = step(begun(), [=[{"new": {"characters": [{"id": 7, "name": "Ferryman Venn", "aliases": ["Old Venn"],
        "identity": "The keeper of the ferry.", "description": "He hands Mara the ledger."}]}}]=])
    ok(entry(data, "Ferryman Venn") and entry(data, "Old Venn"))
    ok(noted(notes, "alias_is_listed_name"))
    eq(table.concat(request(data).asked.pairs[1], "-"), "2-7")
end)

TestRunner:test("sent again with one new fact: that sentence is the news", function()
    local data = step(begun(), [=[{"new": {"characters": [{"id": 7, "name": "Tobin", "identity": "A boatwright's apprentice at the lower landing.",
        "description": "He mends the ferry's hull. He drowns at the weir."}]}}]=])
    eq(entry(data, "Tobin").description,
        "A boatwright's apprentice at the lower landing. He mends the ferry's hull.\n\n20%: He drowns at the weir.")
end)

TestRunner:test("a term sent with a listed term among its names is that term", function()
    local data = step(begun(), '{"new": {"lexicon": [{"id": 7, "term": "sweeps", "aliases": ["sweep"], "definition": "Long oars."}]}}')
    eq(#data.lexicon, 1)
    eq(data.lexicon[1].aliases[1], "sweeps")
end)

TestRunner:test("a doubt (\"maybe\") is put to the model as a pair", function()
    local data = step(begun(), [=[{"new": {"characters": [{"id": 7, "name": "The Stranger", "maybe": 3,
        "identity": "A traveller who gives no name.", "description": "He pays in silver."}]}}]=])
    eq(table.concat(request(data).asked.pairs[1], "-"), "3-7")
    -- ... under the very name of the listed one too: two entries until it is known
    data = step(begun(), [=[{"new": {"characters": [{"id": 7, "name": "Tobin", "maybe": 3,
        "identity": "A miller who gives his name as Tobin.", "description": "He pays in silver."}]}}]=])
    eq(count(data, "Tobin"), 2)
    eq(entry(data, "Tobin").description, "A boatwright's apprentice at the lower landing. He mends the ferry's hull.")
    eq(table.concat(request(data).asked.pairs[1], "-"), "3-7")
end)

TestRunner:test("\"not\" and \"maybe\" as a list are read like the number in it", function()
    local data = step(begun(), [=[{"new": {"characters": [
        {"id": 7, "name": "Tobin", "not": [3], "identity": "The miller at the weir.", "description": "He owns the mill."},
        {"id": 8, "name": "The Stranger", "maybe": [2], "identity": "A traveller who gives no name.", "description": "He pays."}]}}]=])
    eq(#XrayEntry.apartPairs(data), 1)
    eq(table.concat(request(data).asked.pairs[1], "-"), "2-8")
end)

TestRunner:test("a new entry without an opening sentence is counted, and its text stands as it is", function()
    local data, notes = step(begun(), '{"new": {"characters": [{"id": 7, "name": "Sela", "description": "A girl who sells eels."}]}}')
    ok(noted(notes, "identity_missing"))
    eq(entry(data, "Sela").description, "A girl who sells eels.")
    has(request(data).context, "[7] Sela. A girl who sells eels.\n")
end)

TestRunner:test("a name's form in another script leaves the main name and becomes another name", function()
    local data = step(begun(), '{"new": {"characters": [{"id": 7, "name": "Sarai (\216\179\216\167\216\177\216\169)", '
        .. '"identity": "A weaver of the lower town.", "description": "She crosses weekly."},'
        .. '{"id": 8, "name": "Ada (of the weir)", "identity": "The weir\'s keeper.", "description": "She waves."}]}}')
    eq(entry(data, "Sarai").aliases[1], "\216\179\216\167\216\177\216\169")
    ok(entry(data, "Ada (of the weir)"), "a note in brackets stays")
end)

TestRunner:test("a list the X-Ray does not keep is left out; the other type's list goes to its own", function()
    local data, notes = step(begun(), [=[{"new": {
        "terminology": [{"id": 7, "term": "weir", "definition": "A low dam."}],
        "key_figures": [{"id": 8, "name": "Sela", "identity": "An eel seller.", "description": "She shouts."}],
        "arguments": [{"id": 9, "name": "That the river owns all", "description": "Said twice."}]},
        "argument_development": [{"event": "The river floods."}]}]=])
    eq(data.lexicon[2].term, "weir")
    ok(entry(data, "Sela"))
    eq(data.timeline[2].event, "The river floods.")
    ok(data.terminology == nil and data.key_figures == nil and data.argument_development == nil and data.arguments == nil)
    ok(noted(notes, "category_not_tracked"))
    data = step(begun(), '{"new": {"locations": [{"id": 7, "name": "The Mill", "description": "Upstream."}]}}',
        { categories = { "characters", "timeline" } })
    eq(#data.locations, 1, "the reader keeps no places")
end)

TestRunner:test("an answer that numbers its own entries from 1: a number is the listed entry's, unless the news names the other", function()
    local data, notes = step(begun(), [=[{"new": {"characters": [
        {"id": 1, "name": "Sela", "identity": "An eel seller of the lower town.", "description": "She shouts.", "ties": []},
        {"id": 2, "name": "Dov", "identity": "A smuggler from the coast.", "description": "He rows by night.",
         "ties": [{"is": "brother", "of": 1, "who_is": "sister"}]}]},
        "developments": [{"id": 1, "now": "Sela sells her boat."}, {"id": 2, "now": "Old Venn loses his voice."},
            {"id": 1, "now": "She is alone at the landing now."}]}]=])
    ok(noted(notes, "own_number_taken") and noted(notes, "tie_to_doubled_number"))
    eq(entry(data, "Sela").description, "An eel seller of the lower town. She shouts.\n\n20%: Sela sells her boat.")
    has(entry(data, "Old Venn").description, "\n\n20%: Old Venn loses his voice.")
    has(entry(data, "Mara Venn").description, "\n\n20%: She is alone at the landing now.", "nobody named: the listed one")
    eq(tieTo(entry(data, "Dov"), "Mara Venn"), nil, "whose brother he is cannot be told")
    whole(data)
    -- the same for a listed one sent again as new, under another one's number
    data = step(begun(), [=[{"new": {"characters": [{"id": 2, "name": "Mara Venn", "identity": "The ferry keeper's daughter."}]},
        "developments": [{"id": 2, "now": "Mara rows alone."}, {"id": 2, "now": "He gets up again."}]}]=])
    has(entry(data, "Mara Venn").description, "20%: Mara rows alone.")
    has(entry(data, "Old Venn").description, "20%: He gets up again.")
end)

TestRunner:suite("ties")

TestRunner:test("a new person's ties stand the right way round, to a listed entry and to one of the same answer", function()
    local data, notes = step(begun(), [=[{"new": {"characters": [
        {"id": 12, "name": "Hale", "identity": "The miller of the upper weir, Tobin's master.", "description": "He takes Tobin on.",
         "ties": [{"is": "master", "of": 3, "who_is": "apprentice"}, {"is": "husband", "of": 16, "who_is": "wife"},
                  {"is": "uncle", "of": 8, "who_is": "niece"}]},
        {"id": 16, "name": "Ilse", "identity": "The miller's wife, who keeps the accounts.", "description": "She pays the toll.", "ties": []}]},
        "links": [{"id": 2, "is": "father", "of": 1, "who_is": "eldest daughter"}, {"id": 3, "is": "friend", "of": 777, "who_is": "friend"}],
        "developments": [{"id": 16, "now": "She shuts the weir for the winter."}]}]=])
    local hale, ilse = entry(data, "Hale"), entry(data, "Ilse")
    eq(tieTo(hale, "Tobin"), "apprentice")
    eq(tieTo(entry(data, "Tobin"), "Hale"), "master")
    eq(tieTo(hale, "Ilse"), "wife")
    eq(tieTo(ilse, "Hale"), "husband")
    eq(#hale.connections, 2, "a number nobody gave is dropped, though the program hands that very number out")
    eq(XrayEntry.idOf(ilse), 8)
    ok(noted(notes, "tie_unknown_id") and noted(notes, "link_unknown_id"))
    eq(tieTo(entry(data, "Old Venn"), "Mara Venn"), "eldest daughter", "new words replace the old ones")
    eq(tieTo(entry(data, "Mara Venn"), "Old Venn"), "father")
    has(ilse.description, "\n\n20%: She shuts the weir for the winter.", "news under the answer's own number")
end)

TestRunner:test("a tie to somebody without an entry is kept by name, and finds its entry when there is one", function()
    local data = step(begun(), [=[{"new": {"characters": [{"id": 7, "name": "Hale", "identity": "The miller of the weir.",
        "description": "He grinds.", "ties": [{"is": "nephew", "of": "Aunt Oda", "who_is": "aunt"}]}]}}]=])
    eq(tieTo(entry(data, "Hale"), "Aunt Oda"), "aunt")
    data = step(data, [=[{"new": {"characters": [{"id": 8, "name": "Aunt Oda", "identity": "The oldest woman of the crossing.",
        "description": "She remembers the bridge."}]}}]=], { at = 30 })
    local rows = XrayParser.connectionsOf(data, entry(data, "Aunt Oda"), "characters")
    ok(#rows == 1 and rows[1].item == entry(data, "Hale"), "seen from her page too")
    whole(data)
end)

TestRunner:test("... under another name of that entry as well, with the word it had", function()
    local data = step(begun(), [=[{"new": {"characters": [{"id": 7, "name": "Hale", "identity": "The miller of the weir.",
        "description": "He grinds.", "ties": [{"is": "nephew", "of": "Aunt Oda", "who_is": "aunt"}]}]}}]=])
    data = step(data, [=[{"new": {"characters": [{"id": 8, "name": "Oda Reyl", "aliases": ["Aunt Oda"],
        "identity": "The oldest woman of the crossing.", "description": "She remembers the bridge."}]}}]=], { at = 30 })
    eq(tieTo(entry(data, "Hale"), "Oda Reyl"), "aunt")
    -- a rename does it too; a word the tie to the entry has already is the newer one
    data = step(begun(), [=[{"new": {"characters": [
        {"id": 7, "name": "The Old Woman", "identity": "Who sits at the bridge.", "description": "She hums.", "ties": []},
        {"id": 8, "name": "Hale", "identity": "The miller of the weir.", "description": "He grinds.",
         "ties": [{"is": "nephew", "of": "Aunt Oda", "who_is": "aunt"}, {"is": "lodger", "of": 7, "who_is": "landlady"}]}]}}]=])
    data = step(data, '{"rename": [{"id": 7, "name": "Aunt Oda"}]}', { at = 30 })
    eq(tieTo(entry(data, "Hale"), "Aunt Oda"), "landlady")
    eq(#entry(data, "Hale").connections, 1)
end)

TestRunner:test("two ties to one person in one answer stand beside each other; one tie to several stands with each", function()
    local data = step(begun(), [=[{"new": {"characters": [{"id": 7, "name": "Hale", "identity": "The miller of the weir.",
        "description": "He grinds.", "ties": [{"is": "uncle", "of": 1, "who_is": "niece"}, {"is": "creditor", "of": 1, "who_is": "debtor"},
            {"is": "master", "of": [2, 3], "who_is": "man"}]}]}}]=])
    local hale = entry(data, "Hale")
    eq(tieTo(hale, "Mara Venn"), "niece; debtor"); eq(tieTo(entry(data, "Mara Venn"), "Hale"), "uncle; creditor")
    eq(tieTo(hale, "Old Venn"), "man"); eq(tieTo(hale, "Tobin"), "man"); eq(tieTo(entry(data, "Tobin"), "Hale"), "master")
end)

TestRunner:test("a tie between a person and a place stands with both", function()
    local data = step(begun(), '{"links": [{"id": 3, "is": "boatwright", "of": 4, "who_is": "workplace"}]}')
    eq(tieTo(entry(data, "Tobin"), "The Crossing"), "workplace")
    eq(tieTo(entry(data, "The Crossing"), "Tobin"), "boatwright")
    has(request(data, { text = "The Crossing lay still." }).context, '"references":["Mara Venn"],"links":["[3] Tobin (boatwright)"]')
end)

TestRunner:suite("who the opening sentence names")

-- One new person at 20%, with that sentence; the ties the answer gave are none
local function newPerson(data, identity, more)
    return step(data, '{"new": {"characters": [{"id": 90, "name": "Sela", "identity": "' .. identity
        .. '", "description": "She shouts.", "ties": []' .. (more or "") .. "}]}}")
end

TestRunner:test("a person it names is tied to its entry, without a word, and seen from both pages", function()
    local data, notes = newPerson(begun(), "The eel seller who hides Tobin from the law.")
    eq(tieTo(entry(data, "Sela"), "Tobin"), ""); ok(noted(notes, "ties_from_identity"))
    local rows = XrayParser.connectionsOf(data, entry(data, "Tobin"), "characters")
    local seen = false
    for _i, row in ipairs(rows) do seen = seen or row.item == entry(data, "Sela") end
    ok(seen, "Tobin's page has her")
    eq(tieTo(entry(data, "Tobin"), "Sela"), nil, "it stands once"); whole(data)
    data = newPerson(begun(), "An eel seller in Venn's debt.")
    eq(tieTo(entry(data, "Sela"), "Old Venn"), "", "a part of the main name is a name")
    data = newPerson(begun(), "An eel seller of the lower town.")
    eq(#(entry(data, "Sela").connections or {}), 0); eq(tieTo(entry(data, "Sela"), "The Crossing"), nil)
end)

TestRunner:test("a family name that a tie of theirs bears as well says nothing", function()
    local function build()
        return XrayEntry.begin(XrayParser.parse(XrayParser.serialize({ type = "fiction", characters = {
            { name = "Rolf Brand", aliases = { "Brand" }, identity = "A smith.", description = "He is loud." },
            { name = "Ada Brand", identity = "A weaver.", description = "She is quiet." } } })), 10)
    end
    local ties = ', "ties": [{"is": "servant", "of": 2, "who_is": "mistress"}]'
    local function sela(identity, more)
        return entry(step(build(), '{"new": {"characters": [{"id": 90, "name": "Sela", "identity": "' .. identity
            .. '", "description": "She shouts."' .. (more or "") .. "}]}}"), "Sela")
    end
    eq(tieTo(sela("The servant whom Brand pays."), "Rolf Brand"), "", "it is his name in this X-Ray")
    local item = sela("The servant whom Brand pays.", ties)
    eq(#item.connections, 1, "with Ada her mistress it may be either"); eq(tieTo(item, "Ada Brand"), "mistress")
end)

TestRunner:test("a tie the answer gives itself is left as it is", function()
    local data = step(begun(), [=[{"new": {"characters": [{"id": 90, "name": "Sela", "identity": "The eel seller, Tobin's sister.",
        "description": "She shouts.", "ties": [{"is": "sister", "of": 3, "who_is": "brother"}]}]}}]=])
    eq(#entry(data, "Sela").connections, 1); eq(tieTo(entry(data, "Sela"), "Tobin"), "brother")
    -- given by the other side in the same answer
    data = step(begun(), [=[{"new": {"characters": [{"id": 90, "name": "Sela", "identity": "The eel seller who hides Tobin.",
        "description": "She shouts.", "ties": []}]}, "links": [{"id": 90, "is": "aunt", "of": 3, "who_is": "nephew"}]}]=])
    eq(#entry(data, "Sela").connections, 1); eq(tieTo(entry(data, "Sela"), "Tobin"), "nephew")
end)

TestRunner:test("what is said of others as well is no name; a title with a capital inside the sentence is one", function()
    local function crossing(aliases)
        local data = begun()
        data.characters[2].aliases = aliases
        return data
    end
    for sentence, tied in pairs({
        ["The cook of the captain of the guard."] = false,
        ["Captain of the night boat, a widow."] = false,
        ["The captain's cook, who shouts."] = false,
        ["The cook who fed the Captain in the war."] = true,
        ["The Captain's cook, who shouts."] = true,
    }) do
        local data = newPerson(crossing({ "the captain", "Captain" }), sentence)
        eq(tieTo(entry(data, "Sela"), "Old Venn"), tied and "" or nil, sentence)
    end
end)

TestRunner:test("German, whose every noun has a capital, and scripts without any: only a name that is part of the main one", function()
    local function build(people) return XrayEntry.begin(XrayParser.parse(XrayParser.serialize({ type = "fiction", characters = people })), 10) end
    local function sela(data, identity)
        return entry(newPerson(data, identity), "Sela")
    end
    local german = { { name = "Hannes Vogt", aliases = { "Wirt", "Hannes" }, identity = "Der Wirt am Fluss, ein Witwer und Vater." },
        { name = "Grete", identity = "Eine Magd im Haus." } }
    eq(tieTo(sela(build(german), "Die Köchin, die für den Wirt und eine Tante kocht."), "Hannes Vogt"), nil)
    eq(tieTo(sela(build(german), "Die Köchin, die Hannes und eine Tante versorgt."), "Hannes Vogt"), "")
    local arabic = { { name = "سليم بن داود", aliases = { "التاجر", "سليم" }, identity = "تاجر من أهل المدينة." } }
    eq(tieTo(sela(build(arabic), "حارسة بيت التاجر."), "سليم بن داود"), nil)
    eq(tieTo(sela(build(arabic), "حارسة بيت سليم."), "سليم بن داود"), "")
end)

TestRunner:test("two that may be one are asked about, not tied", function()
    local data = newPerson(begun(), "A traveller who says her name is Tobin.", ', "maybe": 3')
    eq(#(entry(data, "Sela").connections or {}), 0)
    eq(table.concat(request(data).asked.pairs[1], "-"), "3-7")
end)

TestRunner:test("a tie without a word: not shown to the model as one, no hindrance to a join, and a later link gives its word", function()
    local data = newPerson(begun(), "The eel seller who hides Tobin from the law.")
    local full = request(data, { text = "Sela came." }).context
    has(full, '{"id":7,"name":"Sela"'); hasNot(full, '"links":["[3] Tobin')
    has(request(data, { text = "Mara came." }).context, '"links":["[2] Old Venn (father)","[3] Tobin (friend)"]', "one with a word is")
    local linked = step(data, '{"links": [{"id": 7, "is": "aunt", "of": 3, "who_is": "nephew"}]}', { at = 30 })
    eq(tieTo(entry(linked, "Sela"), "Tobin"), "nephew"); eq(tieTo(entry(linked, "Tobin"), "Sela"), "aunt")
    eq(#entry(linked, "Sela").connections, 1)
    local joined, notes = step(data, '{"same": [[3, 7]]}', { at = 30 })
    ok(noted(notes, "same") and entry(joined, "Sela") == nil)
    for _i, s in ipairs(entry(joined, "Tobin").connections or {}) do hasNot(s, "Tobin", "no tie to himself") end
    whole(joined)
end)

TestRunner:test("a first X-Ray's sentences too: the ties its answer left out", function()
    local function first(tobin)
        return XrayUpdate.begin(XrayParser.parse([=[{"type": "fiction", "characters": [
          {"name": "Mara Venn", "identity": "The ferry keeper's daughter, a friend of Tobin.", "connections": ["Old Venn (father)"]},
          {"name": "Old Venn", "identity": "The ferry keeper, Mara Venn's father."},
          {"name": "Tobin", "identity": "]=] .. tobin .. [=["},
          {"name": "Sela", "description": "Old Venn owes her for the eels."}],
         "locations": [{"name": "The mill", "identity": "Where Tobin sleeps."}]}]=]), 10)
    end
    local data = first("A boatwright at the lower landing.")
    eq(table.concat(entry(data, "Mara Venn").connections, "|"), "Old Venn (father)|Tobin", "her own words first, then the one left out")
    eq(entry(data, "Old Venn").connections, nil, "it stands with her, in her words")
    eq(entry(data, "Tobin").connections, nil, "once"); eq(entry(data, "Sela").connections, nil, "a text is no such sentence")
    eq(entry(data, "The mill").references, nil, "between people alone")
    whole(data)
    eq(show(XrayParser.parse(XrayParser.serialize(data))), show(data), "what is stored is what is read back")
    -- named by both: one tie
    data = first("A boatwright, in love with Mara Venn.")
    eq(#entry(data, "Mara Venn").connections + #(entry(data, "Tobin").connections or {}), 2)
    -- nothing to add: as XrayEntry.begin leaves it
    local plain = [=[{"type": "fiction", "characters": [{"name": "Tobin", "identity": "A boatwright.", "connections": ["Mara (friend)"]}]}]=]
    eq(show(XrayUpdate.begin(XrayParser.parse(plain), 10)), show(XrayEntry.begin(XrayParser.parse(plain), 10)))
end)

TestRunner:test("a sentence written again names people too", function()
    local data = step(begun(), '{"identity": [{"id": 3, "identity": "The lost heir of the mill, brought up by Old Venn."}]}')
    eq(tieTo(entry(data, "Tobin"), "Old Venn"), "")
    data = withLines(begun(), 3, 12, 13, 14)
    data = step(data, [=[{"describe": [{"id": 3, "identity": "The lost heir of the mill, brought up by Old Venn.",
        "description": "He mends the hull of the ferry and is told who his mother was."}]}]=])
    eq(tieTo(entry(data, "Tobin"), "Old Venn"), "")
    -- a development is no such sentence
    data = step(begun(), '{"developments": [{"id": 3, "now": "He quarrels with Old Venn."}]}')
    eq(tieTo(entry(data, "Tobin"), "Old Venn"), nil)
end)

TestRunner:suite("listed entries")

TestRunner:test("news is a dated line under its id; an unknown id is dropped and counted", function()
    local data, notes = step(begun(), [=[{"developments": [{"id": 1, "now": "She takes over the ferry."}, {"id": "[1]", "now": "She takes over the ferry."},
        {"id": 999, "now": "Nobody is here."}, {"id": 2, "now": "ill"}]}]=])
    eq(entry(data, "Mara Venn").description,
        "The ferry keeper's daughter, who tells the story. She keeps the ledger of the crossing.\n\n20%: She takes over the ferry.")
    ok(noted(notes, "development_unknown_id"))
    eq(entry(data, "Old Venn").description, "The ferry keeper. He is ill.")
    whole(data)
end)

TestRunner:test("a text the program asked for is written again and its lines go; one nobody asked for is not", function()
    local data = withLines(begun(), 1, 12, 13, 14)
    local answer = [=[{"describe": [
        {"id": 1, "identity": "The ferry's keeper, once its keeper's daughter, who tells the story.",
         "description": "She has the ledger and the line from her father and runs the crossing alone."},
        {"id": 2, "description": "He lies in the back room and listens for the bell of the ferry."}]}]=]
    local out, notes = step(data, answer)
    eq(entry(out, "Mara Venn").description, "The ferry's keeper, once its keeper's daughter, who tells the story. "
        .. "She has the ledger and the line from her father and runs the crossing alone.")
    eq(XrayEntry.parts(entry(out, "Mara Venn"), "characters").at, 20)
    eq(entry(out, "Old Venn").description, "The ferry keeper. He is ill.")
    ok(noted(notes, "described") and noted(notes, "identity_with_description") and noted(notes, "describe_unasked"))
end)

TestRunner:test("a stub in place of a text is refused, of the opening sentence too", function()
    local data = withLines(begun(), 1, 12, 13, 14)
    local before = entry(data, "Mara Venn").description
    local out, notes = step(data, '{"describe": [{"id": 1, "description": "She rows."}], "identity": [{"id": 3, "identity": "x"}]}')
    eq(entry(out, "Mara Venn").description, before)
    ok(noted(notes, "describe_refused_short") and noted(notes, "identity_refused_short"))
end)

TestRunner:test("how much shorter a text may get when it is written again", function()
    local function again(old, new)
        local data = withLines(begun(), 3, 12, 13, 14)
        local X = XrayEntry.open(data)
        X.by_id[3].description = ("He mends the hull. "):rep(20):sub(1, old)
        data = XrayEntry.close(X)
        local text = ("They say he owns the mill now. "):rep(20):sub(1, new)
        local out = step(data, '{"describe": [{"id": 3, "description": "' .. text .. '"}]}')
        return entry(out, "Tobin").description:find("owns the mill", 1, true) ~= nil
    end
    eq(again(300, 200), true, "a long text gives way to another one")
    eq(again(300, 60), false, "... never to less than a quarter of it")
    eq(again(190, 45), true, "a short one to any that is a text")
    eq(again(190, 38), false)
    -- one without the text itself changes nothing
    local data = withLines(begun(), 1, 12, 13, 14)
    local out = step(data, '{"describe": [{"id": 1, "identity": "The keeper of the ferry since her father died."}]}')
    eq(entry(out, "Mara Venn").description, entry(data, "Mara Venn").description)
end)

TestRunner:test("the opening sentence alone is written again by its own item, and the rest stays", function()
    local data = step(begun(), [=[{"identity": [{"id": 3, "identity": "The lost heir of the upper mill, who passes for an apprentice"}],
        "developments": [{"id": 3, "now": "He is told who his mother was."}]}]=])
    eq(entry(data, "Tobin").description, "The lost heir of the upper mill, who passes for an apprentice. He mends the ferry's hull."
        .. "\n\n20%: He is told who his mother was.")
end)

TestRunner:test("... of a text the program did not put together itself: its first sentence is the one said again", function()
    -- (the duplicate review joined two texts: the parts no longer fit)
    local data = begun()
    entry(data, "Tobin").description = "A boatwright's apprentice at the lower landing. He mends the ferry's hull. He sings."
    data = step(data, '{"identity": [{"id": 3, "identity": "The lost heir of the upper mill."}]}')
    eq(entry(data, "Tobin").description, "The lost heir of the upper mill. He mends the ferry's hull. He sings.")
    whole(data)
end)

-- An account of real people: a role there is a few words of the model's own
local function account()
    return XrayEntry.begin(XrayParser.parse([=[{"type": "nonfiction",
     "key_figures": [
      {"name": "Ines Rault", "identity": "A glassmaker of the lower town and the guild's fiercest rival.", "aliases": [],
       "role": "Fierce rival of the guild", "description": "She sells without its mark."},
      {"name": "Piet Holm", "aliases": [], "role": "Trusted clerk", "description": "He keeps the books of the guild. He is young."}],
     "current_state": {"summary": "The guild holds the market."}}]=]), 10)
end

TestRunner:test("the role beside a name in an account of real people goes once the new sentence no longer says it", function()
    local out, notes = step(account(), '{"identity": [{"id": 1, "identity": "A glassmaker of the lower town who comes to lead the guild."}]}')
    eq(entry(out, "Ines Rault").role, nil)
    ok(noted(notes, "role_gone"))
    -- (a sentence that says the most of it holds it)
    out, notes = step(account(), '{"identity": [{"id": 1, "identity": "A glassmaker, for thirty years the fierce rival of the guild, whose house she buys."}]}')
    eq(entry(out, "Ines Rault").role, "Fierce rival of the guild")
    ok(not noted(notes, "role_gone"))
    -- (one the answer gives takes its place, said again or not)
    out, notes = step(account(), '{"identity": [{"id": 1, "identity": "A glassmaker who comes to lead the guild.", "role": " Head of\\nthe guild "}]}')
    eq(entry(out, "Ines Rault").role, "Head of the guild")
    ok(not noted(notes, "role_gone"))
    -- (news alone changes nothing of who somebody is)
    eq(entry(step(account(), '{"developments": [{"id": 1, "now": "She is made head of the guild."}]}'), "Ines Rault").role,
        "Fierce rival of the guild")
end)

TestRunner:test("... with a text that is written again too, when that says who they are anew", function()
    local text = "She buys the guild's house and opens its doors to every maker of the town."
    local function again(who)
        local out, notes = step(withLines(account(), 1, 12, 13, 14),
            '{"describe": [{"id": 1, ' .. who .. '"description": "' .. text .. '"}]}')
        ok(noted(notes, "described"))
        return entry(out, "Ines Rault").role
    end
    eq(again('"identity": "The glassmaker who leads the guild.", '), nil)
    eq(again('"identity": "The glassmaker who leads the guild.", "role": "Head of the guild", '), "Head of the guild")
    eq(again(""), "Fierce rival of the guild", "the text alone")
    eq(again('"identity": "A glassmaker of the lower town and the guild\'s fiercest rival.", "role": "Thorn in the guild\'s side", '),
        "Thorn in the guild's side", "a new label beside the same sentence")
    eq(again('"identity": "A glassmaker of the lower town and the guild\'s fiercest rival.", '), "Fierce rival of the guild",
        "the same sentence once more")
end)

TestRunner:test("... never at the first sentence somebody gets, and never in a story, whose roles are fixed words", function()
    local out = step(account(), '{"identity": [{"id": 2, "identity": "The second son of a chandler of the harbour quarter."}]}',
        { asked = { openings = { 2 } } })
    eq(entry(out, "Piet Holm").role, "Trusted clerk")
    eq(entry(out, "Piet Holm").description,
        "The second son of a chandler of the harbour quarter. He keeps the books of the guild. He is young.")
    out = step(begun(), '{"identity": [{"id": 1, "identity": "The keeper of the ferry since her father died."}]}')
    eq(entry(out, "Mara Venn").role, "Protagonist")
end)

TestRunner:test("a new main name keeps the old one as another name, in every tie too", function()
    local data = step(begun(), '{"rename": [{"id": 2, "name": "Aldous Venn"}]}')
    local venn = entry(data, "Aldous Venn")
    eq(venn.aliases[1], "Old Venn")
    eq(tieTo(entry(data, "Mara Venn"), "Aldous Venn"), "father")
    local out, notes = step(begun(), '{"rename": [{"id": 2, "name": "Tobin"}]}')
    ok(entry(out, "Old Venn") and noted(notes, "rename_refused_taken"), "a name somebody else bears")
end)

TestRunner:test("the reader's own names stand", function()
    -- the reader renamed the ferry keeper; the model offers another main name
    local data, notes = step(begun(), '{"rename": [{"id": 2, "name": "Aldous Venn"}]}',
        { reader_named = { ["old venn"] = true } })
    ok(entry(data, "Old Venn") and noted(notes, "rename_refused_reader"))
    eq(entry(data, "Old Venn").aliases[2], "Aldous Venn", "it is found under that name too")
    -- the reader gave Tobin the name "Tob the Wright": an entry sent under it is him
    data = step(begun(), [=[{"new": {"characters": [{"id": 7, "name": "Tob the Wright", "identity": "A wright of the landing.",
        "description": "He has built a second hull, wide and tarred, for the winter crossing."}]}}]=],
        { reader_names = { tobin = { ["tob the wright"] = true } } })
    ok(entry(data, "Tob the Wright") == nil)
    has(entry(data, "Tobin").description, "\n\n20%: He has built a second hull, wide and tarred, for the winter crossing.")
end)

TestRunner:test("the reader's \"Never\" stays when the model renames one of the two", function()
    local never = { { "tobin", "old venn" } }
    local data = step(begun(), '{"rename": [{"id": 3, "name": "Tobias Reyl"}]}', { never_pairs = never })
    -- (a doubt about the two from before is what they are asked about for)
    local X = XrayEntry.open(data)
    X.pairs["2-3"] = 1
    data = XrayEntry.close(X)
    eq(#request(data, { at = 30, never_pairs = never }).asked.pairs, 0, "not asked about under the new name either")
    local out, notes = step(data, '{"same": [[2, 3]]}', { at = 30, never_pairs = never })
    ok(noted(notes, "same_refused_apart") and entry(out, "Tobias Reyl") and entry(out, "Old Venn"))
    -- The pair is the reader's to take back: nothing else holds the two apart
    eq(#request(data, { at = 30 }).asked.pairs, 1)
    out, notes = step(data, '{"same": [[2, 3]]}', { at = 30 })
    ok(noted(notes, "same") and not (entry(out, "Tobias Reyl") and entry(out, "Old Venn")))
end)
TestRunner:test("... and when it was said of two of one name, before the model named one in full", function()
    local never = { { "Tobin", "Tobin", entries = true } }
    local X = XrayEntry.open(begun())
    local miller = XrayEntry.add(X, "characters", { name = "Tobin", identity = "The miller.", description = "He grinds." }, 20).id
    local data = step(XrayEntry.close(X), '{"rename": [{"id": ' .. miller .. ', "name": "Tobin Hale"}]}', { at = 30, never_pairs = never })
    ok(entry(data, "Tobin Hale") and entry(data, "Tobin"))
    eq(#request(data, { at = 40 }).asked.pairs, 1, "they share a name, so without the reader's word they are asked about")
    eq(#request(data, { at = 40, never_pairs = never }).asked.pairs, 0)
    local out, notes = step(data, '{"same": [[3, ' .. miller .. ']]}', { at = 40, never_pairs = never })
    ok(noted(notes, "same_refused_apart") and entry(out, "Tobin Hale") and entry(out, "Tobin"))
end)

TestRunner:test("other names are added, never the main one, and never twice", function()
    local data = step(begun(), '{"add": [{"id": 1, "aliases": ["mara", "Ferry Girl", "MARA VENN"]}, {"id": 3, "aliases": "Tob"}]}')
    eq(table.concat(entry(data, "Mara Venn").aliases, "|"), "Mara|Ferry Girl")
    eq(entry(data, "Tobin").aliases[1], "Tob")
end)

TestRunner:suite("one or two")

TestRunner:test("a join of two that are tied to each other is refused, and of two known to be two", function()
    local data, notes = step(begun(), '{"same": [[1, 2]]}')
    ok(entry(data, "Mara Venn") and entry(data, "Old Venn") and noted(notes, "same_refused_tied"))
    data = step(begun(), '{"apart": [[2, 3]]}')
    data, notes = step(data, '{"same": [[2, 3]]}', { at = 30 })
    ok(entry(data, "Tobin") and noted(notes, "same_refused_apart"))
    data, notes = step(begun(), '{"same": [[2, 3]]}', { never_pairs = { { "old venn", "tobin" } } })
    ok(entry(data, "Tobin") and noted(notes, "same_refused_apart"), "the reader's Never")
    data, notes = step(begun(), '{"same": [[2, 4]]}')
    ok(entry(data, "The Crossing") and noted(notes, "same_refused_kind"), "a person is no place")
end)

TestRunner:test("a join keeps the older entry, takes the other's names, news and ties, and is written again", function()
    local data = step(begun(), [=[{"new": {"characters": [
        {"id": 7, "name": "The Stranger", "identity": "A traveller who pays in silver.", "description": "He sleeps in the hayloft.",
         "ties": [{"is": "lodger", "of": 2, "who_is": "host"}]},
        {"id": 8, "name": "Sela", "identity": "An eel seller.", "description": "She shouts.",
         "ties": [{"is": "sister", "of": 7, "who_is": "brother"}]}]},
        "developments": [{"id": 3, "now": "He is gone for a week."}]}]=])
    data = step(data, '{"developments": [{"id": 7, "now": "He leaves at night."}]}', { at = 30 })
    local out, notes = step(data, '{"same": [[7, 3]], "developments": [{"id": 7, "now": "He is Tobin in a grey coat."}]}', { at = 40 })
    ok(noted(notes, "same"))
    ok(entry(out, "Tobin") == nil and entry(out, "The Stranger"), "the first of the pair is the one to keep")
    -- the older of the two, whatever its place in the pair, when the other came with this very answer
    out, notes = step(data, [=[{"new": {"characters": [{"id": 9, "name": "Grey Coat", "identity": "A man in a grey coat on the weir.",
        "description": "He waves the ferry off.", "ties": [{"is": "brother", "of": 8, "who_is": "sister"}]}]}, "same": [[9, 7]],
        "developments": [{"id": 9, "now": "He takes the coat off."}]}]=], { at = 40 })
    ok(noted(notes, "same") and entry(out, "Grey Coat") == nil)
    local kept = entry(out, "The Stranger")
    eq(kept.aliases[1], "Grey Coat")
    eq(kept.description, "A traveller who pays in silver. He sleeps in the hayloft.\n\n30%: He leaves at night."
        .. "\n\n40%: A man in a grey coat on the weir. He waves the ferry off.\n\n40%: He takes the coat off.")
    eq(tieTo(entry(out, "Sela"), "The Stranger"), "brother")
    eq(#entry(out, "Sela").connections, 1)
    eq(tieTo(kept, "Sela"), "sister")
    eq(XrayEntry.parts(kept, "characters").at, -1)
    eq(table.concat(request(out, { at = 50 }).asked.describe, ","), "7", "the next step has it written again")
    whole(out)
end)

TestRunner:test("joined and written again in one answer: what the other one was stands under the new text", function()
    local data = step(begun(), [=[{"new": {"characters": [{"id": 7, "name": "The Stranger", "identity": "A traveller who pays in silver.",
        "description": "He sleeps in the hayloft."}]}}]=])
    data = withLines(data, 3, 21, 22, 23)
    local out, notes = step(data, [=[{"same": [[3, 7]], "developments": [{"id": 7, "now": "He takes off the grey coat."}],
        "describe": [{"id": 3, "identity": "A boatwright's apprentice at the lower landing, gone and come back.",
        "description": "He mends hulls by day and rows for the smugglers by night."}]}]=], { at = 40 })
    ok(noted(notes, "same") and noted(notes, "described"))
    eq(entry(out, "Tobin").description, "A boatwright's apprentice at the lower landing, gone and come back. "
        .. "He mends hulls by day and rows for the smugglers by night.\n\n40%: A traveller who pays in silver. He sleeps in the hayloft."
        .. "\n\n40%: He takes off the grey coat.")
    eq(XrayEntry.parts(entry(out, "Tobin"), "characters").at, -1, "and it is due to be written as one")
    whole(out)
end)

TestRunner:test("two places joined: what the other one meant comes along, in its field or as news", function()
    local mill = [=[{"new": {"locations": [{"id": 7, "name": "The Landing", "identity": "The lower landing of the town.",
        "description": "Boats tie up here.", "significance": "Here the ferryman was killed."}]}}]=]
    local data = step(step(begun(), mill), '{"same": [[4, 7]]}', { at = 30 })
    local place = entry(data, "The Crossing")
    eq(place.significance, "Home."); has(place.description, "Here the ferryman was killed.")
    data = begun()
    data.locations[1].significance = nil
    data = step(step(data, mill), '{"same": [[4, 7]]}', { at = 30 })
    eq(entry(data, "The Crossing").significance, "Here the ferryman was killed.")
end)

TestRunner:test("three numbers in one group: every two of them; a pair as an object", function()
    local data = step(begun(), [=[{"new": {"characters": [{"id": 7, "name": "Grey Coat", "identity": "A man on the weir.", "description": "He waves."},
        {"id": 8, "name": "The Lodger", "identity": "A guest in the hayloft.", "description": "He pays."}]}}]=])
    local out = step(data, '{"same": [[3, 7, 8]]}', { at = 30 })
    ok(entry(out, "Tobin") and not entry(out, "Grey Coat") and not entry(out, "The Lodger"))
    eq(#entry(out, "Tobin").aliases, 2)
    out = step(data, '{"same": [{"a": 3, "b": 7}], "apart": [[3, 8]]}', { at = 30 })
    ok(not entry(out, "Grey Coat") and entry(out, "The Lodger")); eq(#XrayEntry.apartPairs(out), 1)
end)

TestRunner:test("what other books say of either goes with the join", function()
    local data = begun()
    data.characters[3].background = { { source = "Book One", text = "He was a boy." } }
    data = step(data, [=[{"new": {"characters": [{"id": 7, "name": "Wright", "identity": "A man at the hull.", "description": "He hammers."}]}}]=])
    data = step(data, '{"same": [[7, 3]]}', { at = 30 })
    eq(entry(data, "Wright").background[1].text, "He was a boy.")
end)

TestRunner:suite("status, events, reading")

TestRunner:test("the status and the events: the one replaced, the others added once", function()
    local data, notes = step(begun(), [=[{"current_state": {"summary": "Flood."},
        "timeline": [{"id": 4, "event": "The river floods.", "chapter": "2"}, {"event": "The ferry breaks its line.", "chapter": "1"}]}]=])
    eq(data.current_state.summary, "Flood.")
    eq(#data.timeline, 2)
    eq(data.timeline[2].id, nil)
    ok(noted(notes, "event_on_record") and not noted(notes, "no_status"))
    data = step(begun(), '{"current_state": {"summary": "Flood."}}', { status = "off", status_line = "- none" })
    eq(data.current_state.summary, "The river is rising.", "an X-Ray without a status takes none")
end)

TestRunner:test("an answer with the status alone is told from one that brings something", function()
    ok(XrayUpdate.bringsNothing(XrayParser.parseUpdate('{"current_state": {"summary": "x"}, "new": {"characters": []}, "developments": []}')))
    ok(XrayUpdate.bringsNothing(XrayParser.parseUpdate("{}")))
    ok(XrayUpdate.bringsNothing(XrayParser.parseUpdate('{"type": "fiction", "links": [{}], "new": {"characters": [[]]}}')), "empty shells")
    ok(not XrayUpdate.bringsNothing(XrayParser.parseUpdate('{"developments": [{"id": 1, "now": "He leaves."}]}')))
    ok(not XrayUpdate.bringsNothing(XrayParser.parseUpdate('{"new": {"lexicon": [{"term": "weir"}]}}')))
end)

TestRunner:test("a second request: for an answer nobody can read, or one that brings nothing where the text names entries", function()
    local req = request(begun())
    ok(req.asked.named > 0)
    ok(XrayUpdate.askAgain(req, nil), "not readable")
    ok(XrayUpdate.askAgain(req, XrayParser.parseUpdate('{"current_state": {"summary": "x"}}')), "the status alone")
    ok(XrayUpdate.askAgain(req, XrayParser.parseUpdate("{}")), "nothing at all")
    ok(not XrayUpdate.askAgain(req, XrayParser.parseUpdate('{"add": [{"id": 1, "aliases": ["Miss Venn"]}]}')), "one name is something")
    ok(not XrayUpdate.askAgain(req, XrayParser.parseUpdate('{"error": "I do not know this work."}')), "an error said is an answer")
    local quiet = request(begun(), { text = "Rain fell on the reeds until the evening." })
    eq(quiet.asked.named, 0)
    ok(not XrayUpdate.askAgain(quiet, XrayParser.parseUpdate('{"current_state": {"summary": "x"}}')), "a text about nobody may bring nothing")
    ok(XrayUpdate.askAgain(quiet, nil))
end)

TestRunner:test("a name and nothing about it is no entry; lines from other books are never the model's to write", function()
    local data, notes = step(begun(), [=[{"new": {"characters": [
        {"id": 7, "name": "Sela"},
        {"id": 8, "name": "Corin", "ties": [{"is": "brother", "of": 1, "who_is": "sister"}]},
        {"id": 9, "name": "Dov", "identity": "The miller of the upper weir.", "background": ["In Book One he was a soldier."]}],
        "lexicon": [{"term": "weir"}, {"term": "thwart", "definition": "A rower's bench."}]}}]=])
    eq(entry(data, "Sela"), nil)
    eq(entry(data, "weir"), nil)
    ok(noted(notes, "entry_without_text"))
    eq(tieTo(entry(data, "Corin"), "Mara Venn"), "sister", "a tie says something about somebody")
    eq(entry(data, "Dov").background, nil)
    ok(entry(data, "thwart"))
end)

TestRunner:test("a new term under \"name\" and a person under \"term\" are read as what they are", function()
    local data = step(begun(), [=[{"new": {"characters": [{"term": "Dov", "identity": "The miller of the upper weir."}],
        "lexicon": [{"name": "thwart", "definition": "A rower's bench."}]}}]=])
    ok(entry(data, "Dov").name == "Dov" and entry(data, "Dov").term == nil)
    ok(entry(data, "thwart"))
end)

TestRunner:test("odd shapes of an answer are read", function()
    local function read(s) return XrayParser.parseUpdate(s) end
    eq(#read('```json\n{"developments": [{"id": 1, "now": "He leaves."}]}\n```').developments, 1, "in a fence")
    eq(#read('Here it is:\n{" new": {"characters": [{"name": "A"}]}}')["new"].characters, 1, "a space before a key")
    eq(#read('{"developments": {"id": 1, "now": "He leaves."}}').developments, 1, "one object where a list belongs")
    eq(table.concat(read('{"same": [3, 9]}').same[1], "-"), "3-9", "one pair where a list of pairs belongs")
    eq(#read('{"new": [{"characters": [{"name": "A"}]}, {"characters": [{"name": "B"}]}]}').new.characters, 2, "a list of parts")
    eq(read('{"links": "none", "new": {"characters": [{"name": "A", "identity": ["An", "x"]}]}}').links, nil)
    eq(read('{"title": "no answer"}'), nil, "none of the keys")
    eq(read("The new text brings nothing."), nil)
    eq(read('{"error": "I do not know this work."}').error, "I do not know this work.")
    ok(read('{"developments": [{"id": 1, "now": "He says "no" and leaves."}]}'), "a quote inside a text")
end)

TestRunner:test("a bracket left out after the status or after \"new\" loses nothing of what follows", function()
    local d = XrayParser.parseUpdate('{"current_state": {"summary": "Flood.", "new": {"characters": [{"id": 7, "name": "Sela"}]}, '
        .. '"developments": [{"id": 1, "now": "She leaves."}], "timeline": [{"event": "The weir breaks."}]}')
    eq(d.current_state.summary, "Flood."); eq(#d.new.characters, 1); eq(#d.developments, 1); eq(#d.timeline, 1)
    eq(d.current_state.developments, nil); eq(d.current_state.timeline, nil)
    d = XrayParser.parseUpdate('{"current_state": {"summary": "Flood."}, "new": {"characters": [{"id": 7, "name": "Sela"}], '
        .. '"developments": [{"id": 1, "now": "She leaves."}], "links": [{"id": 1, "is": "a", "of": 2, "who_is": "b"}]}')
    eq(#d.new.characters, 1); eq(#d.developments, 1); eq(#d.links, 1); eq(d.new.developments, nil)
    -- the status inside "new"; a list that stands in both places is not lifted over the other
    d = XrayParser.parseUpdate('{"new": {"characters": [{"id": 7, "name": "Sela"}], "current_state": {"summary": "Flood."}}}')
    eq(d.current_state.summary, "Flood.")
    d = XrayParser.parseUpdate('{"developments": [{"id": 1, "now": "First."}], "new": {"developments": [{"id": 2, "now": "Second."}]}}')
    eq(d.developments[1].now, "First.")
    -- names a status lists are the status's own, and so is a list of no kind we know
    d = XrayParser.parseUpdate('{"current_state": {"summary": "Flood.", "characters": ["Mara"], "losses": [{"what": "the weir"}]}}')
    eq(d.current_state.characters[1], "Mara"); eq(d.characters, nil); eq(d.losses, nil)
end)

TestRunner:test("two brackets where one belongs are one", function()
    local news = '"developments": [{"id": 3, "now": "He leaves the landing."}]'
    for _i, answer in ipairs({ "{{" .. news .. "}", "{\n  {" .. news .. "}}", "```json\n{{" .. news .. "}}\n```",
        '{"add": [{{"id": 1, "aliases": ["May"]}], ' .. news .. "}" }) do
        eq(XrayParser.parseUpdate(answer).developments[1].now, "He leaves the landing.", answer)
    end
    eq(next(XrayParser.parseUpdate("{}")), nil, "an empty answer is one"); eq(XrayParser.parseUpdate(nil), nil)
end)

TestRunner:test("maps from the ids, lists of sentences, entries that name their category", function()
    local d = XrayParser.parseUpdate([=[{"developments": {"12": "He leaves.", "3": ["She stays.", "She rows."]},
        "rename": {"[2]": "Aldous Venn"}, "add": {"1": ["Miss Venn"]}, "identity": {"3": {"identity": "The heir."}},
        "describe": [{"id": 1, "identity": ["The keeper", "of the ferry."], "description": ["She rows.", "She sings."]}]}]=])
    eq(d.developments[1].id .. d.developments[1].now, "3She stays. She rows."); eq(d.developments[2].id, "12")
    eq(d.rename[1].name, "Aldous Venn"); eq(d.add[1].aliases[1], "Miss Venn"); eq(d.identity[1].identity, "The heir.")
    eq(d.describe[1].identity, "The keeper of the ferry."); eq(d.describe[1].description, "She rows. She sings.")
    d = XrayParser.parseUpdate([=[{"new": [{"id": 7, "name": "Sela", "category": "character", "identity": "An eel seller."},
        {"id": 8, "term": "weir", "list": "lexicon", "definition": "A low dam."}, {"id": 9, "name": "Lost"},
        {"id": 10, "name": "The Mill", "type": "locations"}]}]=])
    eq(d.new.characters[1].name, "Sela"); eq(d.new.characters[1].category, nil); eq(d.new.lexicon[1].term, "weir")
    eq(d.new.locations[1].name, "The Mill")
    d = XrayParser.parseUpdate('{"new": {"id": 7, "name": "Sela", "category": "characters", "identity": "An eel seller."}}')
    eq(d.new.characters[1].name, "Sela", "one entry where the lists belong")
    d = XrayParser.parseUpdate('{"new": [{"locations": {"id": 7, "name": "The Mill"}}, {"lexicon": {"id": 8, "term": "weir", "definition": "A dam."}}]}')
    eq(d.new.locations[1].name .. " " .. d.new.lexicon[1].term, "The Mill weir")
    d = XrayParser.parseUpdate('{"new": {"lexicon": {"id": 8, "term": "weir", "definition": "A dam."}}}')
    eq(#d.new.lexicon .. " " .. d.new.lexicon[1].term, "1 weir")
    d = XrayParser.parseUpdate('{"new": [{"characters": 5, "themes": "none"}, 3], "developments": [{}]}')
    eq(#(d.new.characters or {}) + #(d.new.themes or {}) + #d.developments, 0, "nothing in them")
    d = XrayParser.parseUpdate('{"new": {"locations": {"id": 7, "name": "The Mill"}}}')
    eq(d.new.locations[1].name, "The Mill", "one entry where the list belongs")
    eq(XrayParser.parseUpdate('{"error": "", "developments": [{"id": 1, "now": "x"}]}').error, nil, "an empty error is none")
end)

TestRunner:test("a tie in the shape the X-Ray keeps, its name behind the number the request shows", function()
    local data = step(begun(), [=[{"new": {"characters": [{"id": 9, "name": "Sela", "identity": "An eel seller.",
        "connections": ["[3] Tobin (brother)", "Old Venn (landlord)", "[2]"]}]}}]=])
    eq(tieTo(entry(data, "Sela"), "Tobin"), "brother"); eq(tieTo(entry(data, "Sela"), "Old Venn"), "landlord")
    eq(#entry(data, "Sela").connections, 2)
end)

TestRunner:test("numbers written as names, and names behind their number, are the entries they mean", function()
    local data = step(begun(), [=[{"new": {"characters": [{"id": 7, "name": "Hale", "identity": "The miller of the weir.", "description": "He grinds.",
        "ties": [{"is": "master", "of": "[3] Tobin", "who_is": "apprentice"}], "references": ["[4] The Crossing"]},
        {"id": 8, "name": "Ilse", "identity": "A weaver.", "description": "She sews.", "ties": {"is": "wife", "of": 7, "who_is": "husband"}},
        {"id": 9, "name": "Dov", "identity": "A smuggler.", "description": "He hides.", "ties": "Old Venn (enemy)"}]},
        "developments": [{"id": "[2] Old Venn", "now": "He loses his voice."}],
        "timeline": [{"event": "The weir breaks.", "characters": [3, "[1]", "Hale", 777]}]}]=])
    eq(tieTo(entry(data, "Hale"), "Tobin"), "apprentice"); eq(tieTo(entry(data, "Hale"), "The Crossing"), "")
    eq(tieTo(entry(data, "Ilse"), "Hale"), "husband"); eq(tieTo(entry(data, "Dov"), "Old Venn"), "enemy")
    has(entry(data, "Old Venn").description, "\n\n20%: He loses his voice.")
    eq(table.concat(data.timeline[2].characters, "|"), "Tobin|Mara Venn|Hale|777")
end)

TestRunner:test("an answer's words are never read as a pattern or a private part", function()
    local data = step(begun(), [=[{"__entries": {"v": 9}, "new": {"characters": [{"id": 7, "name": "Mr. 100%", "_e": "1;1;1;1;1;;",
        "identity": "A banker (retired) of the upper town.", "description": "He lends at 100% and [says] so.",
        "ties": [{"is": "creditor (hard)", "of": 2, "who_is": "debtor"}]}]}}]=])
    local banker = entry(data, "Mr. 100%")
    eq(XrayEntry.idOf(banker), 7)
    eq(tieTo(entry(data, "Old Venn"), "Mr. 100%"), "creditor (hard)")
    eq(XrayParser.connectionsOf(data, entry(data, "Old Venn"), "characters")[2].relationship, "creditor (hard)")
    has(request(data, { text = "Mr. 100% came." }).context, '"links":["[2] Old Venn (debtor)"]')
end)

TestRunner:test("the counts for the log hold no name", function()
    local _data, notes = step(begun(), '{"new": {"characters": [{"id": 7, "name": "Sela", "description": "A girl."}]}, "rename": [{"id": 2, "name": "Aldous"}]}')
    local line = XrayUpdate.countNotes(notes)
    has(line, "identity_missing 1")
    for _i, name in ipairs({ "Sela", "Venn", "Aldous" }) do hasNot(line, name) end
end)

-- ── The first build ──────────────────────────────────────────────────────
TestRunner:suite("the first build's lists")

TestRunner:test("a build that writes the other type's lists: they go where this type's readers look", function()
    local data = { type = "nonfiction",
        characters = { { name = "Mara", role = "Weaver" } }, key_figures = {},
        lexicon = { { term = "weft" } }, themes = { { name = "Craft" } }, timeline = { { event = "The strike" } },
        current_position = { summary = "x" } }
    eq(XrayParser.settleLists(data), 4)
    eq(data.key_figures[1].name, "Mara")
    eq(data.terminology[1].term, "weft")
    eq(data.core_concepts[1].name, "Craft")
    eq(data.argument_development[1].event, "The strike")
    for _i, key in ipairs({ "characters", "lexicon", "themes", "timeline" }) do eq(data[key], nil, key) end
    -- a list of its own that holds something is never written over
    data = { type = "fiction", characters = { { name = "Mara" } }, key_figures = { { name = "Dov" } } }
    eq(XrayParser.settleLists(data), 0)
    eq(data.characters[1].name .. data.key_figures[1].name, "MaraDov")
    -- a research paper's lists are its own, and one that says no type is left as it is
    eq(XrayParser.settleLists({ type = "academic", themes = { { name = "Craft" } } }), 0)
    eq(XrayParser.settleLists({ themes = { { name = "Craft" } } }), 0)
    -- one that is in order stays as it is
    local fine = begun()
    local before = show(fine)
    XrayParser.settleLists(fine)
    eq(show(fine), before)
end)

-- ── Other scripts ────────────────────────────────────────────────────────
TestRunner:suite("names and sentences in other scripts")

-- One step on two or three invented people; the text names all but the last
local function inScript(people, text, answer)
    local data = XrayEntry.begin(XrayParser.parse(XrayParser.serialize({ type = "fiction", characters = people })), 10)
    local full = request(data, { text = text }).context:match("\nIn full.*$")
    for i, person in ipairs(people) do
        (i < #people and has or hasNot)(full, '"name":"' .. person.name .. '"')
    end
    local out = step(data, answer, { text = text })
    whole(out)
    return out.characters
end

TestRunner:test("Arabic: a name behind \"and\" or \"to\" is found; a sentence before another one is closed", function()
    local c = inScript({
        { name = "سليم بن داود", aliases = { "سليم" }, identity = "تاجر من أهل المدينة.", description = "يسافر كل عام." },
        { name = "ليلى", identity = "ابنة سليم", description = "تحفظ الدفاتر" },
        { name = "حمزة", identity = "حارس الباب.", description = "ينام قليلا." },
    }, "ثم خرج القوم وسليم معهم، فقال لليلى إن الطريق طويل.", [=[{"new": {"characters": [
        {"id": 4, "name": "Khalid (خالد)", "identity": "دليل القافلة", "description": "يعرف كل بئر.",
         "ties": [{"is": "دليل", "of": 1, "who_is": "مسافر"}]}]},
        "developments": [{"id": 1, "now": "يترك المدينة"}]}]=])
    eq(c[1].description, "تاجر من أهل المدينة. يسافر كل عام.\n\n20%: يترك المدينة")
    eq(XrayEntry.plainText(c[1], "characters"), "تاجر من أهل المدينة. يسافر كل عام. يترك المدينة")
    eq(c[2].description, "ابنة سليم. تحفظ الدفاتر")
    eq(c[4].name, "Khalid")
    eq(show(c[4].aliases), show({ "خالد" }), "the form in the other script becomes another name")
    eq(tieTo(c[1], "Khalid"), "دليل"); eq(tieTo(c[4], "سليم بن داود"), "مسافر")
end)

TestRunner:test("Chinese: no space after a full-width stop, and names inside running text", function()
    local c = inScript({
        { name = "林秋", aliases = { "小秋" }, identity = "镇上药铺的女儿", description = "她认得每一种草药。" },
        { name = "老周", identity = "渡口的船夫。", description = "他欠药铺的钱。" },
        { name = "陈先生", identity = "从省城来的教员。" },
    }, "第二天清早，小秋跟着老周过了河。", '{"developments": [{"id": 1, "now": "她第一次离开镇子"}]}')
    eq(c[1].description, "镇上药铺的女儿。她认得每一种草药。\n\n20%: 她第一次离开镇子")
    eq(XrayEntry.plainText(c[1], "characters"), "镇上药铺的女儿。她认得每一种草药。她第一次离开镇子")
end)

TestRunner:test("Russian: a listed entry's other name finds it, and its tie stands on both sides", function()
    local c = inScript({
        { name = "Вера Лаврова", aliases = { "Вера" }, identity = "Дочь лесника.", description = "Она знает все тропы." },
        { name = "Егор", identity = "Паромщик у брода.", description = "Он должен городу." },
        { name = "Тихон", identity = "Сторож мельницы." },
    }, "Утром Вера ушла к броду, а Егор ждал её у парома.",
        '{"developments": [{"id": 2, "now": "Он перевозит Веру бесплатно"}], "links": [{"id": 1, "is": "попутчица", "of": 2, "who_is": "паромщик"}]}')
    eq(c[2].description, "Паромщик у брода. Он должен городу.\n\n20%: Он перевозит Веру бесплатно")
    eq(tieTo(c[1], "Егор"), "паромщик"); eq(tieTo(c[2], "Вера Лаврова"), "попутчица")
end)

-- ── Many steps ───────────────────────────────────────────────────────────
-- ── The edges ────────────────────────────────────────────────────────────
TestRunner:suite("two made one, the edges")

-- Two more people: 7 Tobin Reyl, a miller; 8 Sela Dorn, who employs him
local function fuller()
    return step(begun(), [=[{"new": {"characters": [
        {"id": 7, "name": "Tobin Reyl", "identity": "A miller at the upper weir.", "aliases": ["Reyl"], "role": "Minor",
         "description": "He mends the ferry's hull. He grinds for three villages.", "ties": []},
        {"id": 8, "name": "Sela Dorn", "identity": "An eel seller on the quay.", "aliases": [], "description": "She shouts.",
         "ties": [{"is": "employer", "of": 7, "who_is": "clerk"}]}]}}]=])
end
local function reopened(data, change)
    local X = XrayEntry.open(data)
    change(X)
    return XrayEntry.close(X)
end
local function pairsIn(data)
    local out = {}
    for key, state in pairs(data.__entries.pairs or {}) do out[#out + 1] = key .. " " .. tostring(state) end
    table.sort(out)
    return table.concat(out, ", ")
end

TestRunner:test("what the one that goes had comes along: names, role, ties; what both say stands once", function()
    local data = fuller()
    data.characters[3].role = nil
    local out = step(data, '{"same": [[3, 7]]}', { at = 30 })
    local tobin = entry(out, "Tobin")
    eq(table.concat(tobin.aliases, "|"), "Tobin Reyl|Reyl"); eq(tobin.role, "Minor")
    eq(tobin.description, "A boatwright's apprentice at the lower landing. He mends the ferry's hull."
        .. "\n\n30%: A miller at the upper weir. He grinds for three villages.")
    eq(tieTo(tobin, "Sela Dorn"), "employer"); eq(XrayEntry.tieIds(tobin)[1], 8)
    eq(tieTo(entry(out, "Sela Dorn"), "Tobin"), "clerk"); eq(XrayEntry.tieIds(entry(out, "Sela Dorn"))[1], 3)
    -- its own role stays
    eq(entry(step(fuller(), '{"same": [[3, 7]]}', { at = 30 }), "Tobin").role, "Supporting")
end)

TestRunner:test("a tie of both to one, or of one to both: one tie, with the word there is", function()
    local data = reopened(fuller(), function(X)
        table.insert(X.by_id[3].ties, { id = 8 })                      -- 3 and 8 without a word, beside 7 and 8 with one
        table.insert(X.by_id[8].ties, 1, { id = 3 })
    end)
    data = step(data, '{"same": [[3, 7]]}', { at = 30 })
    eq(show(entry(data, "Tobin").connections), show({ "Sela Dorn (employer)" }))
    eq(show(entry(data, "Sela Dorn").connections), show({ "Tobin (clerk)" }))
    -- a word it has already stays
    data = reopened(fuller(), function(X)
        XrayEntry.addTie(X.by_id[3], "cousin", X.by_id[8], "aunt")
    end)
    data = step(data, '{"same": [[3, 7]]}', { at = 30 })
    eq(show(entry(data, "Tobin").connections), show({ "Sela Dorn (aunt)" }))
    eq(show(entry(data, "Sela Dorn").connections), show({ "Tobin (cousin)" }))
    whole(data)
end)

TestRunner:test("a tie to one of two of a name goes where that one goes, not to the other of the name", function()
    local data = step(begun(), [=[{"new": {"characters": [
        {"id": 7, "name": "Tobin", "not": 3, "identity": "The miller of the upper weir.", "description": "He grinds."},
        {"id": 8, "name": "Old Reyl", "identity": "A widower at the weir.", "description": "He fishes."}]},
        "links": []}]=])
    data = step(data, '{"links": [{"id": 1, "is": "lodger", "of": 7, "who_is": "landlord"}, {"id": 8, "is": "neighbour", "of": 7, "who_is": "neighbour"}]}')
    data = step(data, '{"same": [[8, 7]]}', { at = 30 })
    local mara = entry(data, "Mara Venn")
    eq(count(data, "Tobin"), 2, "two that are tied are never one: refused")
    data = step(reopened(data, function(X) X.by_id[8].ties, X.by_id[7].ties = {}, { X.by_id[7].ties[1] } end), '{"same": [[8, 7]]}', { at = 40 })
    mara = entry(data, "Mara Venn")
    eq(count(data, "Tobin"), 1)
    eq(tieTo(mara, "Old Reyl"), "landlord"); eq(tieTo(mara, "Tobin"), "friend")
    eq(tieTo(entry(data, "Old Reyl"), "Mara Venn"), "lodger")
end)

TestRunner:test("what is known of a pair goes along: two known to be two stay two, and how often it was asked", function()
    local data = fuller()
    data.__entries.pairs = { ["2-7"] = "apart", ["7-8"] = 1, ["3-8"] = 0, ["3-7"] = 1, ["1-2"] = 1 }
    local out = step(data, '{"same": [[3, 7]]}', { at = 30, asked = { describe = {}, pairs = {}, named = 0 } })
    eq(pairsIn(out), "1-2 1, 2-3 apart, 3-8 1", "the most it was asked")
    out = step(data, '{"same": [[3, 7]]}', { at = 30, asked = { describe = {}, pairs = { { 7, 8 }, { 3, 7 }, { 1, 2 } }, named = 0 } })
    eq(pairsIn(out), "1-2 2, 2-3 apart, 3-8 2", "and this step's question counts for the one that stays")
    data.__entries.pairs = { ["2-7"] = 1, ["2-3"] = "apart" }
    out = step(data, '{"same": [[3, 7]]}', { at = 30, asked = { describe = {}, pairs = {}, named = 0 } })
    eq(pairsIn(out), "2-3 apart", "a doubt does not undo it")
    data.__entries.pairs = { ["7-8"] = 1 }
    out = step(data, '{"same": [[3, 7]]}', { at = 30, asked = { describe = {}, pairs = {}, named = 0 } })
    eq(pairsIn(out), "3-8 1", "a doubt about the one that went is one about the one that stays")
end)

TestRunner:test("a tie without a word between the two that are made one is no tie to itself", function()
    local data = reopened(fuller(), function(X) XrayEntry.addTie(X.by_id[3], nil, X.by_id[7]) end)
    eq(tieTo(entry(data, "Tobin"), "Tobin Reyl"), "")
    data = step(data, '{"same": [[3, 7]]}', { at = 30 })
    eq(count(data, "Tobin Reyl"), 0); eq(tieTo(entry(data, "Tobin"), "Tobin"), nil); eq(tieTo(entry(data, "Tobin"), "Tobin Reyl"), nil)
end)

TestRunner:test("in the rest of the answer the number of the one that went means the one that stayed", function()
    local data = step(fuller(), [=[{"same": [[3, 7]], "links": [{"id": 7, "is": "suitor", "of": 2, "who_is": "guest"}],
        "add": [{"id": 7, "aliases": ["the weir man"]}], "rename": [{"id": 7, "name": "Tobin Hale"}]}]=], { at = 30 })
    local tobin = entry(data, "Tobin Hale")
    eq(XrayEntry.idOf(tobin), 3); eq(table.concat(tobin.aliases, "|"), "Tobin|Tobin Reyl|Reyl|the weir man")
    eq(tieTo(tobin, "Old Venn"), "guest"); eq(tieTo(entry(data, "Old Venn"), "Tobin Hale"), "suitor")
    -- ... one of this very answer too
    data = step(fuller(), [=[{"new": {"characters": [{"id": 9, "name": "Grey Coat", "identity": "A man in a grey coat.", "description": "He waves."}]},
        "same": [[3, 9]], "links": [{"id": 9, "is": "suitor", "of": 2, "who_is": "guest"}]}]=], { at = 30 })
    eq(tieTo(entry(data, "Tobin"), "Old Venn"), "guest"); eq(entry(data, "Grey Coat"), nil)
end)

TestRunner:test("an entry the reader named stays; of two they named the answer's first; a pair that names nobody is none", function()
    local out = step(fuller(), '{"same": [[3, 7]]}', { at = 30, reader_named = { ["tobin reyl"] = true } })
    eq(entry(out, "Tobin"), nil); eq(XrayEntry.idOf(entry(out, "Tobin Reyl")), 7)
    out = step(fuller(), '{"same": [[3, 7]]}', { at = 30, reader_named = { ["tobin reyl"] = true, ["tobin"] = true } })
    eq(XrayEntry.idOf(entry(out, "Tobin")), 3); eq(entry(out, "Tobin Reyl"), nil)
    local notes
    out, notes = step(begun(), '{"same": [[1, 99], [2], "x"], "apart": [[1, 99], [2, 2]]}')
    ok(noted(notes, "same_unresolved") and noted(notes, "apart_unresolved")); eq(pairsIn(out), "")
    eq(#out.characters, 3)
end)

TestRunner:test("the reader's Never that the request knows holds in the merge as well", function()
    local data = begun()
    local req = request(data, { never_pairs = { { "old venn", "tobin" } } })
    local _out, notes = XrayUpdate.merge(req, XrayParser.parseUpdate('{"same": [[2, 3]]}'))
    ok(noted(notes, "same_refused_apart"))
end)

TestRunner:suite("the answer, the edges")

TestRunner:test("a status under the other type's name is this one's; an empty one is none", function()
    local data, notes = step(begun(), '{"current_position": {"summary": "Flood."}}')
    eq(data.current_state.summary, "Flood."); eq(data.current_position, nil); ok(not noted(notes, "no_status"))
    data, notes = step(begun(), '{"current_state": {}, "add": [{"id": 1, "aliases": ["Miss Venn"]}]}')
    eq(data.current_state.summary, "The river is rising."); ok(noted(notes, "no_status"))
    local other = XrayEntry.begin(XrayParser.parse([=[{"type": "nonfiction", "key_figures": [{"name": "Ada Roe",
        "description": "A surveyor."}], "current_position": {"summary": "The survey begins."}}]=]), 10)
    data = step(other, '{"current_state": {"summary": "The survey ends."}}')
    eq(data.current_position.summary, "The survey ends."); eq(data.current_state, nil)
end)

TestRunner:test("events: a list that was not there begins, one said twice stands once, and shells are left out", function()
    local data = begun()
    data.timeline = nil
    local out, notes = step(data, [=[{"timeline": [{"event": "The mill burns.", "chapter": "2"}, {"event": "the  mill burns."},
        {"event": ""}, {"chapter": "3"}, []], "new": {"timeline": [{"event": "The bridge falls."}]}}]=])
    eq(#out.timeline, 2); eq(out.timeline[1].event, "The mill burns."); eq(out.timeline[2].event, "The bridge falls.")
    ok(noted(notes, "event_on_record"))
    out, notes = step(begun(), '{"timeline": [{"event": "The mill burns."}]}', { categories = { "characters" } })
    eq(#out.timeline, 1); ok(noted(notes, "category_not_tracked"), "an X-Ray that keeps no events")
end)

TestRunner:test("a new entry is stored without what the answer said to the program", function()
    local data = step(begun(), [=[{"new": {"characters": [
        {"id": 7, "name": "Hale", "identity": "The miller of the weir.", "description": "He grinds.", "maybe": 3, "links": [], "_e": "1;2;3",
         "ties": [{"is": "uncle", "of": 1, "who_is": "niece"}], "background": [{"source": "x", "text": "y"}]},
        {"id": 8, "name": "Oda", "not": 2, "identity": "The oldest woman of the crossing.", "ties": "Hale (nephew)"},
        {"identity": "A man at the door."}, "a line of text"],
        "locations": [{"id": 9, "name": "The Weir", "identity": "Where the river is held back.",
         "references": ["Hale (miller)", "Tobin"], "connections": ["Oda"]}]}}]=])
    local keys = {}
    for _i, name in ipairs({ "Hale", "Oda", "The Weir" }) do
        for k in pairs((entry(data, name))) do keys[k] = true end
    end
    local list = {}
    for k in pairs(keys) do list[#list + 1] = k end
    table.sort(list)
    eq(table.concat(list, " "), "_e connections description name references")
    eq(#data.characters, 5); eq(tieTo(entry(data, "Oda"), "Hale"), "nephew")
    eq(show(entry(data, "The Weir").references), show({ "Oda", "Hale (miller)", "Tobin" }))
end)

TestRunner:test("one number given to two new entries means the first", function()
    local data, notes = step(begun(), [=[{"new": {"characters": [
        {"id": 9, "name": "Sela", "identity": "An eel seller on the quay."}, {"id": 9, "name": "Dorn", "identity": "A man at the weir."},
        {"id": 10, "name": "Ines", "identity": "A girl who carries water.", "ties": [{"is": "niece", "of": 9, "who_is": "aunt"}]}]}}]=])
    ok(noted(notes, "own_number_taken"))
    eq(show(entry(data, "Ines").connections), show({ "Sela (aunt)" })); eq(entry(data, "Dorn").connections, nil)
end)

TestRunner:test("a listed entry sent again as new: its ties count, and the number the answer gave it is its own", function()
    local data = step(begun(), [=[{"new": {"characters": [
        {"id": 9, "name": "Mara Venn", "identity": "The ferry keeper's daughter.", "connections": ["Tobin (helper)", "Aunt Oda"],
         "ties": [{"is": "pupil", "of": 2, "who_is": "teacher"}]},
        {"id": 10, "name": "Sela", "identity": "An eel seller on the quay.", "ties": [{"is": "cousin", "of": 9, "who_is": "cousin"}]}]}}]=])
    local mara = entry(data, "Mara Venn")
    eq(count(data, "Mara Venn"), 1)
    eq(show(mara.connections), show({ "Old Venn (teacher)", "Tobin (helper)", "Aunt Oda", "Sela (cousin)" }))
    eq(tieTo(entry(data, "Old Venn"), "Mara Venn"), "pupil"); eq(tieTo(entry(data, "Sela"), "Mara Venn"), "cousin")
end)

TestRunner:test("a name in place of a number: the answer's own new entry before a listed one of the name", function()
    local data = step(begun(), [=[{"new": {"characters": [
        {"id": 9, "name": "Tobin", "not": 3, "identity": "The miller of the upper weir.", "description": "He grinds."},
        {"id": 10, "name": "Sela", "identity": "An eel seller on the quay.", "ties": [{"is": "wife", "of": "Tobin", "who_is": "husband"}]}]},
        "developments": [{"name": "Old Venn", "now": "He gets up again."}, {"id": ["Mara"], "now": "She rows alone."}],
        "add": [{"name": "Old Venn", "aliases": "the keeper"}]}]=])
    eq(XrayEntry.tieIds(entry(data, "Sela"))[1], 7, "her husband is the miller"); eq(tieTo(entry(data, "Tobin", 2), "Sela"), "wife")
    has(entry(data, "Old Venn").description, "20%: He gets up again."); eq(entry(data, "Old Venn").aliases[2], "the keeper")
    has(entry(data, "Mara Venn").description, "20%: She rows alone.")
end)

TestRunner:test("a tie to a number nobody has, to nobody or to oneself is none; a name nobody bears is kept", function()
    local before = show(begun().characters[1].connections)
    local data, notes = step(begun(), [=[{"links": [{"id": 1, "is": "x", "of": "99", "who_is": "y"}, {"id": 1, "is": "x", "of": "", "who_is": "y"},
        {"id": 1, "is": "x", "of": 1, "who_is": "y"}, {"id": 1, "is": "x", "who_is": "y"}, {"id": 98, "is": "x", "of": 1, "who_is": "y"}]}]=])
    eq(show(entry(data, "Mara Venn").connections), before)
    for _i, kind in ipairs({ "link_unknown_id", "link_empty", "link_to_itself" }) do ok(noted(notes, kind), kind) end
    data, notes = step(begun(), '{"links": [{"id": 1, "is": "niece", "of": "Aunt Oda", "who_is": "aunt"}]}')
    eq(tieTo(entry(data, "Mara Venn"), "Aunt Oda"), "aunt"); ok(not noted(notes, "link_to_itself"))
end)

TestRunner:test("a new entry with a name of the very one it is not: nothing is left to ask", function()
    local data = step(begun(), [=[{"new": {"characters": [{"id": 9, "name": "Venn the younger", "aliases": ["Old Venn"], "not": 2,
        "identity": "The keeper's grandson."}]}}]=])
    eq(pairsIn(data), "2-7 apart")
end)

TestRunner:test("a name without letters is no new name; a sentence too short does not replace one", function()
    local data = step(begun(), '{"rename": [{"id": 3, "name": "  "}, {"id": 3, "name": 5}, {"id": 3}]}')
    eq(XrayEntry.nameOf(data.characters[3]), "Tobin"); eq(#XrayEntry.aliasesOf(data.characters[3]), 0)
    local notes
    data, notes = step(withLines(begun(), 3, 11, 12, 13), [=[{"describe": [{"id": 3, "identity": "A man.",
        "description": "He mends hulls by day and rows for the smugglers by night."}]}]=])
    eq(entry(data, "Tobin").description, "A boatwright's apprentice at the lower landing. He mends hulls by day and rows for the smugglers by night.")
    ok(noted(notes, "identity_refused_short"))
end)

TestRunner:test("a tie to a name gives its word to the tie without one, once the name is an entry's", function()
    local data = reopened(fuller(), function(X)
        table.insert(X.by_id[1].ties, { id = 8 }); table.insert(X.by_id[1].ties, { name = "the widow Dorn", word = "aunt" })
    end)
    data = step(data, '{"add": [{"id": 8, "aliases": ["the widow Dorn"]}]}', { at = 30 })
    eq(show(entry(data, "Mara Venn").connections), show({ "Old Venn (father)", "Tobin (friend)", "Sela Dorn (aunt)" }))
end)

TestRunner:test("only the sentences an answer writes are looked at for people, not the ones that stood", function()
    local data = reopened(begun(), function(X) X.by_id[2].opening = "The ferry keeper, whom Tobin serves." end)
    eq(tieTo(entry(step(data, '{"developments": [{"id": 2, "now": "He gets up again."}]}'), "Old Venn"), "Tobin"), nil)
    data = step(data, '{"identity": [{"id": 2, "identity": "The ferry keeper, whom Tobin serves and robs."}]}')
    eq(tieTo(entry(data, "Old Venn"), "Tobin"), "")
end)

TestRunner:test("a sentence a dated line has said already is no news when the entry is sent again", function()
    local data = step(begun(), '{"developments": [{"id": 3, "now": "He burns the old barge at the lower landing."}]}')
    data = step(data, [=[{"new": {"characters": [{"id": 9, "name": "Tobin", "identity": "A boatwright's apprentice.",
        "description": "He burns the old barge at the lower landing. A sister in the hills writes him letters."}]}}]=], { at = 30 })
    has(entry(data, "Tobin").description, "\n\n30%: A sister in the hills writes him letters.")
    -- nor is what a field beside the text says
    data = step(begun(), [=[{"new": {"locations": [{"id": 9, "name": "The Crossing", "description":
        "Whoever holds the landing holds the salt road."}]}}]=])
    has(entry(data, "The Crossing").description, "20%: Whoever holds the landing holds the salt road.")
    data = begun()
    entry(data, "The Crossing").significance = "Whoever holds the landing holds the salt road."
    data = step(data, [=[{"new": {"locations": [{"id": 9, "name": "The Crossing", "description":
        "Whoever holds the landing holds the salt road. A toll house burns there."}]}}]=])
    hasNot(entry(data, "The Crossing").description, "salt road"); has(entry(data, "The Crossing").description, "20%: A toll house burns there.")
end)

TestRunner:test("sent again: a sentence is news while most of its words are new", function()
    local function told(sentence)
        local data = step(begun(), '{"new": {"characters": [{"id": 9, "name": "Tobin", "description": "' .. sentence .. '"}]}}')
        return entry(data, "Tobin").description:match("\n\n20%%: (.*)$")
    end
    -- (known of him: a boatwright's apprentice, the lower landing, mends the ferry's hull)
    eq(told("He mends the broken wheel beside the lower weir."), "He mends the broken wheel beside the lower weir.", "two of six known")
    eq(told("He mends lower wheels beside her."), "He mends lower wheels beside her.", "two of four")
    eq(told("He mends the hull at the lower landing."), nil, "all of it known")
    -- the shortest news is often the one that matters
    eq(told("He dies."), "He dies."); eq(told("He is ill."), "He is ill.", "short words alone")
    eq(told("The apprentice."), nil, "nothing new in it"); eq(told("Dr."), nil, "one word is no sentence")
    eq(told("He mends the hull at the lower landing. He is dead."), "He is dead.", "that sentence alone")
    -- ... and said again it is none
    local ill = step(begun(), '{"developments": [{"id": 3, "now": "He is ill."}]}')
    ill = step(ill, '{"new": {"characters": [{"id": 9, "name": "Tobin", "description": "He is ill. He wed Oda."}]}}', { at = 30 })
    has(entry(ill, "Tobin").description, "20%: He is ill.\n\n30%: He wed Oda.")
    -- a script without spaces between its sentences: the second loses nothing
    local data = XrayEntry.begin({ type = "fiction", characters = { { name = "林秋", identity = "镇上药铺的女儿。" } } }, 10)
    data = step(data, '{"new": {"characters": [{"id": 9, "name": "林秋", "description": "她学会了写信。山里来了一封回信。"}]}}')
    has(data.characters[1].description, "20%: 她学会了写信。山里来了一封回信。")
end)

TestRunner:test("news with an empty line in it is one line of news", function()
    local data = step(begun(), '{"developments": [{"id": 3, "now": "He leaves the landing.\\n\\nHe comes back by night."}]}')
    has(entry(data, "Tobin").description, "\n\n20%: He leaves the landing. He comes back by night."); whole(data)
    data = step(data, '{"developments": [{"id": 3, "now": "He is caught at last."}]}', { at = 30 })
    eq(#XrayEntry.parts(entry(data, "Tobin"), "characters").lines, 2)
end)

TestRunner:test("a form in another script leaves the name whatever its Latin letters look like", function()
    local function read(name)
        local data = step(begun(), '{"new": {"characters": [{"id": 9, "name": "' .. name .. '", "identity": "A guest at the inn."}]}}')
        local item = data.characters[4]
        return item.name .. "|" .. table.concat(item.aliases or {}, "|")
    end
    eq(read("José Müller (خوسيه)"), "José Müller|خوسيه")
    eq(read("O’Brien (オブライエン)"), "O’Brien|オブライエン")
    eq(read("Łukasz (Лукаш)"), "Łukasz|Лукаш")
    eq(read("Mu\204\128sa (موسى)"), "Mu\204\128sa|موسى", "a mark that joins the letter before it")
    eq(read("Ḥasan al-Ṭabarī (حسن الطبري)"), "Ḥasan al-Ṭabarī|حسن الطبري", "a scholar's way of writing it")
    eq(read("ʿAlī (علي)"), "ʿAlī|علي", "... with its signs that are no letters")
    eq(read("Nguyễn Du (阮攸)"), "Nguyễn Du|阮攸"); eq(read("Məmməd (Мәммәд)"), "Məmməd|Мәммәд")
    eq(read("Achilles (Ἀχιλλεύς)"), "Achilles|Ἀχιλλεύς"); eq(read("Tamar (თამარი)"), "Tamar|თამარი")
    eq(read("Mara (Ḥawwāʾ)"), "Mara (Ḥawwāʾ)|", "Latin letters in the brackets")
    eq(read("Χλόη (Χλόη)"), "Χλόη (Χλόη)|"); eq(read("Mara (ʾʿ)"), "Mara (ʾʿ)|", "nothing in them that is a letter")
    eq(read("Mara (Ægir)"), "Mara (Ægir)|", "Latin letters in the brackets")
    eq(read("موسى (Musa)"), "موسى (Musa)|", "the other way about it stays")
    eq(read("Mara (1)"), "Mara (1)|")
end)

TestRunner:test("an X-Ray that lost its type gets it back", function()
    local data = begun()
    data.type = nil
    eq(XrayUpdate.merge(request(data), {}).type, "fiction")
end)

TestRunner:test("what KOReader's decoder makes of null says nothing", function()
    local null = function() end
    ok(XrayUpdate.bringsNothing({ new = null, developments = { null }, links = false, add = "", ["type"] = "fiction" }))
    ok(not XrayUpdate.bringsNothing({ developments = "He leaves." })); ok(not XrayUpdate.bringsNothing({ add = 5 }))
end)

TestRunner:suite("the request, the edges")

TestRunner:test("the values as JSON: what a control character becomes, and no key of the program's own", function()
    eq(XrayUpdate._encode({ name = "a\1b\"c\\d\n\t", _e = "1;2;3", zeta = true, alpha = 1.5, list = {}, none = function() end }),
        '{"name":"a\\u0001b\\"c\\\\d\\n\\t","alpha":1.5,"list":[],"none":null,"zeta":true}')
end)

TestRunner:test("no new text at all, and no event on record yet", function()
    local data = begun()
    data.timeline = {}
    local req = XrayUpdate.request(data, PROMPT, { at = 20 })
    eq(req.asked.named, 0); has(req.context, "In full (0 of the entries above):")
    hasNot(req.context, "timeline (the last events on record")
    has(req.prompt, 'in the shape {"event", "chapter", "significance", "characters"}. They are appended')
    has(request(begun()).prompt, "in the shape of the events shown above.")
    eq(XrayUpdate.request(begun(), nil, { at = 20 }), nil)
end)

TestRunner:test("without new text no entry is given in full, and only those asked for", function()
    local req = request(withLines(begun(), 1, 11, 12, 13), { text = "" })
    eq(req.asked.named, 0); has(req.context, 'In full (1 of the entries above):\n{"id":1,')
end)

TestRunner:test("an entry whose text is due is asked for whatever its lines", function()
    local data = begun()
    XrayEntry.markStale(data.characters[2])
    eq(table.concat(request(data, { at = 12 }).asked.describe, ","), "2")
end)

TestRunner:test("a name with a note in brackets is found in the text without the note", function()
    local data = begun()
    data = step(data, '{"new": {"characters": [{"id": 7, "name": "Sela (the eel seller)", "identity": "A loud woman on the quay."}]}}')
    has(request(data, { text = "Sela came by." }).context, 'In full (1 of the entries above):\n{"id":7,')
end)

TestRunner:test("pairs in doubt come in the order of their numbers, the lower one first, eight at most", function()
    local data = begun()
    local X = XrayEntry.open(data)
    for i = 1, 9 do XrayEntry.add(X, "characters", { name = "Hand " .. i, description = "A hand on the ferry." }, 10) end
    data = XrayEntry.close(X)
    data.__entries.pairs = { ["9-12"] = 0, ["3-9"] = 1, ["3-7"] = 0, ["2-10"] = 0 }
    local function asked()
        local out = {}
        for i, p in ipairs(request(data).asked.pairs) do out[i] = p[1] .. "-" .. p[2] end
        return table.concat(out, " ")
    end
    eq(asked(), "2-10 3-7 3-9 9-12")
    for i = 8, 13 do data.__entries.pairs["1-" .. i] = 0 end
    eq(asked(), "1-8 1-9 1-10 1-11 1-12 1-13 2-10 3-7")
    has(request(data).context, '{"id":1,"name":"Mara Venn"', "both of a pair are given in full"); has(request(data).context, '{"id":13,')
end)

TestRunner:test("an X-Ray that keeps some lists, events among them", function()
    local req = request(begun(), { categories = { "timeline", "characters" } })
    has(req.prompt, '- "timeline": the significant events'); hasNot(req.prompt, "locations: {")
    hasNot(request(begun(), { categories = { "characters" } }).prompt, '- "timeline"')
end)

-- The words and the shape of the request are the ones that were measured (seven
-- books, three models). A test that fails here says: a word has changed. That
-- changes what every update brings, so it is measured first, then the sums below
-- are written new.
local function sum(text)
    local h = 5381
    for i = 1, #text do h = (h * 33 + text:byte(i)) % 4294967296 end
    return #text .. ":" .. string.format("%.0f", h)
end
-- The line a request has where its text names nobody of the X-Ray (its own test is below)
local UNREADABLE = "\n- When you cannot read the new content (a failed scan, broken characters), output only an empty JSON object: {}. "
    .. "This holds even when you know this work well: never write news of it from memory."
local function without(text, line)
    local s, e = text:find(line, 1, true)
    return s and text:sub(1, s - 1) .. text:sub(e + 1) or text
end
local OWN_PROMPT = "HEAD\n\n{entity_index}\n\nOutput ONLY the new or changed entries of old.\nCRITICAL: Aliases are other names for "
    .. "the same entry (a nickname, title, short form or spelling), never pronouns. TAIL"
TestRunner:test("the words are the measured ones", function()
    local data = withLines(begun(), 1, 11, 12, 13)
    data.__entries.pairs = { ["2-3"] = 0 }
    data.__dormant = { { name = "Sela Marsh", aliases = { "Sela" }, source = "Book One" } }
    local other = XrayEntry.begin(XrayParser.parse([=[{"type": "nonfiction", "key_figures": [{"name": "Ada Roe", "description": "A surveyor."}],
        "arguments": [{"name": "Datum", "description": "A level all heights are read from."}]}]=]), 10)
    local got = {}
    for _i, one in ipairs({ { data }, { data, "light" }, { data, "deep" }, { other }, { other, "light" }, { other, "deep" } }) do
        local prompt = request(one[1], { depth = one[2], prompt = OWN_PROMPT, text = "Sela rows with Tobin." }).prompt
        ok(prompt:sub(1, 5) == "HEAD\n" and prompt:sub(-5) == " TAIL", "its head and its end stay")
        ok((prompt:find(UNREADABLE, 1, true) ~= nil) == (one[1] == other), "the one line more where the text names nobody")
        got[#got + 1] = sum(without(prompt, UNREADABLE))
    end
    eq(table.concat(got, " "), "9687:763933636 9673:1737661177 9630:1828638961 8565:2521476669 8603:392115469 8508:1513084618")
end)

-- Where the new text names nobody of the X-Ray it may be one nobody can read (a failed scan): a
-- small model then made up news of a book it knows. Measured too (docs/xray_pdf_plan.md, 3e)
TestRunner:test("a new text that names nobody of the X-Ray: one line more, about a text nobody can read", function()
    local NOBODY = "The rain fell on the weir."
    has(request(begun(), { text = NOBODY }).prompt, UNREADABLE .. "\n")
    -- a word of the book's own (a term) is nobody, a place is somebody; a text nobody can read names none
    has(request(begun(), { text = "He took the sweep." }).prompt, UNREADABLE)
    hasNot(request(begun(), { text = "Tobin waits." }).prompt, "never write news")
    hasNot(request(begun(), { text = "At The Crossing nobody waits." }).prompt, UNREADABLE)
    has(request(begun(), { text = ("\239\191\189"):rep(40) }).prompt, UNREADABLE)
    -- what such an answer is: nothing new, never a reason to ask again
    local delta = assert(XrayParser.parseUpdate("{}"))
    eq(XrayUpdate.askAgain(request(begun(), { text = NOBODY }), delta), false)
    eq(entry(step(begun(), "{}", { text = NOBODY }), "Tobin").description, entry(begun(), "Tobin").description)
end)

TestRunner:test("the whole list, as the request shows it", function()
    local data = withLines(begun(), 1, 11, 12)
    data.characters[2].role = ""
    data.characters[3].details, data.characters[3].evidence = "Left-handed.", ""
    data.themes[1].references = { "The Crossing", "the sea" }
    data.locations[1].description = "A river landing."       -- one sentence, written by somebody else
    data.timeline = {}
    for i = 1, 8 do data.timeline[i] = { event = "Event " .. i .. ".", chapter = tostring(i), characters = { "Tobin" } } end
    data = reopened(data, function(X)
        table.insert(X.by_id[3].ties, { id = 1 }); table.insert(X.by_id[3].ties, { name = "Aunt Oda", word = "aunt" })
        table.insert(X.by_id[3].ties, { name = "the smith" })
        X.pairs["4-5"] = 0
    end)
    local want = [==[The X-Ray so far. Every entry has an id in square brackets. A line gives an entry's names, its role and its identity sentence (who or what it is). The entries the new content names are given in full after the lists, with what has been recorded since their description was written ("since") and their links.

Status at 13%: {"summary":"The river is rising."}

characters:
[1] Mara Venn (also: Mara) [Protagonist]. The ferry keeper's daughter, who tells the story.
[2] Old Venn (also: Venn). The ferry keeper.
[3] Tobin [Supporting]. A boatwright's apprentice at the lower landing.

locations:
[4] The Crossing. A river landing.

themes:
[5] The river. What gives and takes in every life here.

lexicon:
[6] sweep

timeline (the last events on record; 2 earlier ones are kept by the program):
{"event":"Event 3.","chapter":"3","characters":["Tobin"]}
{"event":"Event 4.","chapter":"4","characters":["Tobin"]}
{"event":"Event 5.","chapter":"5","characters":["Tobin"]}
{"event":"Event 6.","chapter":"6","characters":["Tobin"]}
{"event":"Event 7.","chapter":"7","characters":["Tobin"]}
{"event":"Event 8.","chapter":"8","characters":["Tobin"]}

In full (5 of the entries above):
{"id":1,"name":"Mara Venn","aliases":["Mara"],"role":"Protagonist","identity":"The ferry keeper's daughter, who tells the story.","description":"She keeps the ledger of the crossing.","since":["at 11%: Something new at 11.","at 12%: Something new at 12."],"links":["[2] Old Venn (father)","[3] Tobin (friend)"]}
{"id":2,"name":"Old Venn","aliases":["Venn"],"description":"The ferry keeper. He is ill.","links":["[1] Mara Venn (daughter)"]}
{"id":3,"name":"Tobin","role":"Supporting","identity":"A boatwright's apprentice at the lower landing.","description":"He mends the ferry's hull.","details":"Left-handed.","links":["Aunt Oda (aunt)","the smith","[1] Mara Venn (to them, this entry is: friend)"]}
{"id":4,"name":"The Crossing","identity":"A river landing.","description":"","significance":"Home.","references":["Mara Venn"]}
{"id":5,"name":"The river","identity":"What gives and takes in every life here.","description":"It rises early.","references":["The Crossing","the sea"]}]==]
    local got = request(data, { at = 20, from = 13, text = "Mara and Tobin. Old Venn slept." }).context
    for i = 1, math.max(#want, #got) do
        if want:byte(i) ~= got:byte(i) then
            error("differs at " .. i .. ": ..." .. got:sub(math.max(1, i - 40), i + 60), 2)
        end
    end
end)

-- ── An X-Ray from before there was this way (B1053) ──────────────────────
TestRunner:suite("an X-Ray from before there was this way")

-- As the older way left it at 40%: 1 Mara Venn, whose text begins by saying who
-- she is, 2 Old Venn and 3 Tobin, whose texts begin with their news, 4 The
-- Crossing, 5 The river, 6 sweep
local OLDER = [=[{"type": "fiction",
 "characters": [
  {"name": "Mara Venn", "aliases": ["Mara"], "role": "Protagonist",
   "description": "The ferry keeper's daughter and the teller of the story. She has taken over the ledger.",
   "connections": ["Old Venn (father)", "Tobin (friend)"]},
  {"name": "Old Venn", "aliases": ["Venn"], "role": "Supporting",
   "description": "Old Venn is dead, two days after the flood. Mara buries him above the landing.",
   "connections": ["Mara Venn (daughter)"]},
  {"name": "Tobin", "aliases": [], "role": "Supporting",
   "description": "He is now a prisoner at the upper mill. Nobody at the landing knows it.\n\nHis mother asks for him."}],
 "locations": [{"name": "The Crossing", "description": "The ferry landing where the story is set. Flooded since spring.",
   "significance": "Home.", "references": ["Mara Venn"]}],
 "themes": [{"name": "The river", "description": "It gives and takes in every life here.", "references": ["The Crossing"]}],
 "lexicon": [{"term": "sweep", "definition": "A long oar."}],
 "current_state": {"summary": "The river is falling."}}]=]
local function older(at) return XrayUpdate.begin(XrayParser.parse(OLDER), at or 40) end
local MET = "Mara and Tobin cross the river below The Crossing."

TestRunner:test("it joins at its next update's request, with every text, name, role and connection as they were", function()
    local was, data = XrayParser.parse(OLDER), XrayParser.parse(OLDER)
    local req = request(data, { at = 50, from = 40, text = MET })
    ok(not XrayEntry.isByEntry(was) and XrayEntry.isByEntry(data) and req.X.data == data)
    eq(show(data), show(older(40)), "each text stands from the place the X-Ray is at")
    eq(req.prompt .. req.context, (function(r) return r.prompt .. r.context end)(request(older(40), { at = 50, from = 40, text = MET })))
    whole(data)
    for _i, cat in ipairs(XrayEntry.ORDER) do
        for j, item in ipairs(was[cat] or {}) do
            local now = data[cat][j]
            for _k, field in ipairs({ "name", "term", "role", "description", "definition", "significance" }) do
                eq(now[field], item[field], field)
            end
            for _k, field in ipairs({ "aliases", "connections", "references" }) do
                eq(table.concat(now[field] or {}, "|"), table.concat(item[field] or {}, "|"), field)
            end
        end
    end
    eq(show(data.current_state), show(was.current_state))
end)

TestRunner:test("... its lists under its own type's keys, as a new one's are", function()
    local data = XrayParser.parse([=[{"type": "nonfiction", "key_figures": [{"name": "Ada Roe", "description": "A surveyor."}],
        "lexicon": [{"term": "datum", "definition": "A level all heights are read from."}]}]=])
    has(request(data, { at = 50, from = 40, text = "Ada Roe levels the marsh." }).context, "\n\nterminology:\n[2] datum\n")
    eq(data.lexicon, nil)
end)

TestRunner:test("what is not updated this way is left as it is stored", function()
    local function left(json_text, opts, why)
        local data = XrayParser.parse(json_text)
        eq(request(data, opts), nil, why)
        eq(show(data), show(XrayParser.parse(json_text)), why)
    end
    left(OLDER, { prompt = "Update this X-Ray: {cached_result}" }, "a prompt of the reader's own")
    left(OLDER, { categories = { "timeline" } }, "events alone")
    left('{"type":"academic","key_concepts":[{"name":"Datum","description":"A level."}],"lexicon":[{"term":"weft"}]}', {}, "a research paper's")
end)

TestRunner:test("the people the new text names are asked for who they are, nobody else", function()
    local req = request(older(), { at = 50, text = MET })
    eq(table.concat(req.asked.openings, ","), "1,3", "no place, no theme, and nobody the text does not name")
    has(req.prompt, "because their description was written before entries had one: ids 1, 3. A list of")
    hasNot(req.prompt, "<<")
    has(req.context, "[3] Tobin [Supporting]. He is now a prisoner at the upper mill.\n", "the lists show how the text begins")
    has(req.context, [[{"id":3,"name":"Tobin","role":"Supporting","description":"He is now a prisoner at the upper mill. Nobody at the landing knows it.\n\nHis mother asks for him.",]],
        "in full it is the text alone")
    has(req.context, [[{"id":4,"name":"The Crossing","identity":"The ferry landing where the story is set.",]], "a place as ever")
    -- one whose whole text is asked for gets both from there
    local lines = withLines(older(), 3, 41, 42, 43)
    req = request(lines, { at = 50, text = MET })
    eq(table.concat(req.asked.describe, ",") .. " " .. table.concat(req.asked.openings, ","), "3 1")
end)

TestRunner:test("a step that names nobody without a sentence has the words of every other X-Ray", function()
    local req = request(older(), { at = 50, text = "The river is quiet." })
    eq(#req.asked.openings, 0)
    has(req.prompt, '- "identity": ONLY when the new content shows that a listed entry\'s identity sentence is wrong')
    local all_have = step(begun(), '{"identity": [{"id": 2, "identity": "The keeper of the ferry, Mara\'s father."}]}')
    eq(#request(all_have, { at = 30 }).asked.openings, 0)
end)

TestRunner:test("forty at most in one step, in the X-Ray's order", function()
    local data = reopened(older(), function(X)
        for i = 1, 45 do XrayEntry.add(X, "characters", { name = "Hand " .. i, description = "A hand on the ferry." }, 40) end
    end)
    local names = {}
    for i = 1, 45 do names[i] = "Hand " .. i end
    local req = request(data, { at = 50, text = table.concat(names, ", ") .. "." })
    eq(#req.asked.openings, 40)
    eq(XrayEntry.nameOf(req.X.by_id[req.asked.openings[1]].item), "Hand 1")
end)

TestRunner:test("the sentence stands before the text, of which nothing goes", function()
    local data, notes = step(older(), '{"identity": [{"id": 3, "identity": "A boatwright\'s apprentice, the friend of Mara Venn"}]}',
        { at = 50, text = MET })
    eq(entry(data, "Tobin").description, "A boatwright's apprentice, the friend of Mara Venn. He is now a prisoner at the upper mill."
        .. " Nobody at the landing knows it.\n\nHis mother asks for him.")
    eq(XrayEntry.parts(entry(data, "Tobin"), "characters").opening, "A boatwright's apprentice, the friend of Mara Venn.")
    ok(noted(notes, "opening") and not noted(notes, "identity")); whole(data)
    -- the next step asks for hers alone, which this answer left out
    eq(table.concat(request(data, { at = 60, text = MET }).asked.openings, ","), "1")
    -- ... and news goes under it as for everybody
    data = step(data, '{"developments": [{"id": 3, "now": "He is let go."}]}', { at = 60, text = MET })
    eq(entry(data, "Tobin").description:sub(-20), "\n\n60%: He is let go.")
end)

TestRunner:test("a text that begins with what the sentence says stays as it is", function()
    local data, notes = step(older(), '{"identity": [{"id": 1, "identity": "The ferry keeper\'s daughter, who tells the story."}]}',
        { at = 50, text = MET })
    eq(entry(data, "Mara Venn").description, "The ferry keeper's daughter and the teller of the story. She has taken over the ledger.")
    eq(XrayEntry.parts(entry(data, "Mara Venn"), "characters").opening, "The ferry keeper's daughter and the teller of the story.")
    ok(noted(notes, "opening_stands") and not noted(notes, "opening")); whole(data)
    eq(table.concat(request(data, { at = 60, text = MET }).asked.openings, ","), "3", "she is not asked for again")
end)

TestRunner:test("... which is so when a third of its words stand there", function()
    local function tobin(sentence)
        return entry(step(older(), '{"identity": [{"id": 3, "identity": "' .. sentence .. '"}]}', { at = 50, text = MET }), "Tobin").description
    end
    -- (there: prisoner, upper, mill)
    eq(tobin("A prisoner nobody visits."):sub(1, 9), "He is now", "one of three")
    eq(tobin("A prisoner whom everybody fears."):sub(1, 32), "A prisoner whom everybody fears.", "one of four")
    eq(tobin("He is an odd one."):sub(1, 17), "He is an odd one.", "short words alone")
    -- a script without spaces between its words
    local function zh(text, sentence)
        local data = XrayUpdate.begin({ type = "fiction", characters = { { name = "林秋", description = text } } }, 40)
        return step(data, '{"identity": [{"id": 1, "identity": "' .. sentence .. '"}]}', { at = 50, text = "林秋来了。" }).characters[1].description
    end
    eq(zh("镇上药铺的女儿，爱唱歌。她走了。", "镇上药铺的女儿。"), "镇上药铺的女儿，爱唱歌。她走了。")
    eq(zh("去年冬天病死了。", "镇上药铺的女儿。"), "镇上药铺的女儿。去年冬天病死了。")
end)

TestRunner:test("a sentence that says nothing leaves the text, and is asked for again", function()
    local data, notes = step(older(), '{"identity": [{"id": 3, "identity": "x"}, {"id": 1}, {"id": 99, "identity": "Somebody the list does not have."}]}',
        { at = 50, text = MET })
    eq(entry(data, "Tobin").description, XrayParser.parse(OLDER).characters[3].description)
    ok(noted(notes, "identity_refused_short") and noted(notes, "identity_unknown_id"))
    eq(table.concat(request(data, { at = 60, text = MET }).asked.openings, ","), "1,3")
end)

TestRunner:test("said without being asked, it takes the first sentence's place as in every X-Ray", function()
    local data = step(older(), '{"identity": [{"id": 4, "identity": "The old quay below the weir, not the ferry\'s."}]}', { at = 50, text = MET })
    eq(entry(data, "The Crossing").description, "The old quay below the weir, not the ferry's. Flooded since spring.")
end)

TestRunner:test("the words of that request are the measured ones", function()
    eq(sum(request(older(), { at = 50, prompt = OWN_PROMPT, text = MET }).prompt), "8108:3629097470")
end)

-- ── One person sent twice: renamed, and new under the new name ───────────
TestRunner:suite("a listed entry the same answer renames and sends as new")

local RENAMED = [=[{"rename": [{"id": 2, "name": "Aldous Venn"}], "new": {"characters": [
    {"id": 7, "name": "Aldous Venn", %s"identity": "The keeper of the ferry and Mara's father.", "aliases": ["the old man"],
     "description": "He was a soldier in the northern war.", "ties": [%s]}]},
    "developments": [{"id": 7, "now": "He sells the second boat."}]%s}]=]

TestRunner:test("... is that one entry, under the new name, with what the new one said that it did not", function()
    local data, notes = step(begun(), RENAMED:format("", '{"is": "father", "of": 1, "who_is": "daughter"}', ""))
    eq(count(data, "Aldous Venn"), 1); eq(entry(data, "Old Venn"), nil); eq(#data.characters, 3)
    local venn = entry(data, "Aldous Venn")
    eq(table.concat(venn.aliases, "|"), "Old Venn|Venn|the old man")
    has(venn.description, "20%: "); has(venn.description, "He was a soldier in the northern war.")
    has(venn.description, "He sells the second boat.", "its number in the answer is the listed one's")
    eq(tieTo(entry(data, "Mara Venn"), "Aldous Venn"), "father")
    ok(noted(notes, "new_is_renamed") and noted(notes, "rename") and not noted(notes, "rename_refused_taken")); whole(data)
end)

TestRunner:test("... but never where anything says that the two are two", function()
    local function two(answer, opts, why)
        local data, notes = step(begun(), answer, opts)
        ok(not noted(notes, "new_is_renamed"), why)
        eq(#data.characters, 4, why); whole(data)
        return data
    end
    two(RENAMED:format('"not": 2, ', "", ""), nil, "the new one's own word")
    two(RENAMED:format('"maybe": 2, ', "", ""), nil, "a doubt is asked about")
    two(RENAMED:format("", '{"is": "daughter", "of": 2, "who_is": "mother"}', ""), nil, "a daughter who has her mother's married name")
    two(RENAMED:format("", '{"is": "son", "of": [1, 2], "who_is": "parents"}', ""), nil, "a tie to several")
    two(RENAMED:format("", '"Old Venn (father)"', ""), nil, "a tie as words")
    two(RENAMED:format("", "", ', "links": [{"id": 7, "is": "son", "of": 2, "who_is": "father"}]'), nil, "a tie in the links")
    two(RENAMED:format("", "", ', "links": [{"id": 2, "is": "father", "of": 7, "who_is": "son"}]'), nil, "... the other way round")
    two(RENAMED:format("", "", ', "apart": [[2, 7]]'), nil, "the answer's own apart")
    two(RENAMED:format("", "", ""), { never_pairs = { { "old venn", "aldous venn" } } }, "the reader's Never")
    -- a listed entry already tied to somebody of the new name
    local tied = reopened(begun(), function(X) table.insert(X.by_id[2].ties, { name = "Aldous Venn", word = "brother" }) end)
    local data, notes = step(tied, RENAMED:format("", "", ""))
    ok(not noted(notes, "new_is_renamed")); eq(#data.characters, 4)
end)

TestRunner:test("... nor when the name is given to two, to another kind of thing, or somebody has it", function()
    local data, notes = step(begun(), [=[{"rename": [{"id": 2, "name": "Aldous Venn"}, {"id": 3, "name": "Aldous Venn"}],
        "new": {"characters": [{"id": 7, "name": "Aldous Venn", "identity": "A stranger from the hills."}]}}]=])
    ok(not noted(notes, "new_is_renamed")); eq(#data.characters, 4)
    data, notes = step(begun(), [=[{"rename": [{"id": 4, "name": "Venn's Landing"}],
        "new": {"characters": [{"id": 7, "name": "Venn's Landing", "identity": "The nickname of a stranger from the hills."}]}}]=])
    ok(not noted(notes, "new_is_renamed")); eq(#data.characters, 4)
    data, notes = step(begun(), [=[{"rename": [{"id": 2, "name": "Tobin"}],
        "new": {"characters": [{"id": 7, "name": "Tobin", "identity": "He mends the ferry's hull."}]}}]=])
    ok(noted(notes, "new_but_listed") and noted(notes, "rename_refused_taken")); eq(#data.characters, 3)
end)

-- ── Somebody who is no longer who the lists say ───────────────────────────
TestRunner:suite("who somebody is, once they have changed for good")

local FOR_NEW = "A new person's \"role\" stands beside the name in every list"

TestRunner:test("asked right behind the news, in the words the lists have for a role; not where opening sentences are asked for", function()
    local story = request(begun(), { text = "Tobin went up to the mill." }).prompt
    local true_story = request(account(), { text = "Ines Rault sells her house." }).prompt
    for _i, prompt in ipairs({ story, true_story }) do
        local news = prompt:match('\n%- "developments": [^\n]*\n([^\n]*)\n')
        eq(news and news:sub(1, 13), '- "changed": ')
        eq(select(2, prompt:gsub('\n%- "changed": ', "")), 1)
    end
    has(story, '"role": in one of the words the lists use for it, "identity": one sentence}. "kind" is "side"')
    has(true_story, '"role": in two to six words, "identity": one sentence}. "kind" is "side"')
    -- the step in which an X-Ray from before joins, and any other that asks for opening sentences, stays as it was
    for _i, step_of in ipairs({ request(older(), { at = 50, text = MET }), request(begun(), { text = "Old Venn slept." }) }) do
        ok(#step_of.asked.openings > 0)
        hasNot(step_of.prompt, '"changed"')
    end
end)

TestRunner:test("what a new person's label is: said where the people are real ones, and nowhere else", function()
    has(request(account()).prompt, FOR_NEW)
    hasNot(request(begun()).prompt, FOR_NEW)
    local no_people = XrayEntry.begin(XrayParser.parse([=[{"type": "nonfiction", "key_figures": [{"name": "Ada Roe", "description": "A surveyor."}],
        "core_concepts": [{"name": "Datum", "description": "A level all heights are read from."}]}]=]), 10)
    hasNot(request(no_people, { categories = { "core_concepts" } }).prompt, FOR_NEW, "an X-Ray that keeps no people")
end)

TestRunner:test("a text written again brings the label along where a person is among those asked for", function()
    local function line(data, opts) return request(data, opts).prompt:match('\n(%- "describe": [^\n]*)\n') end
    local again, said = '"role": the role written again', '"role": the few words beside the name, '
    local story = line(withLines(begun(), 1, 11, 12, 13))
    has(story, again); has(story, said .. "in one of the words the lists use for it, written anew in the same way.")
    has(line(withLines(account(), 1, 11, 12, 13)), said .. "in two to six words, written anew in the same way.")
    -- (a place beside the person changes nothing of it; places and themes alone have no label)
    has(line(withLines(withLines(begun(), 1, 11, 12, 13), 4, 11, 12, 13)), again)
    local place = line(withLines(withLines(begun(), 4, 11, 12, 13), 5, 11, 12, 13))
    has(place, "ids 4, 5."); hasNot(place, '"role"')
end)

local OVER = '{"id": 1, "kind": "side", "role": "Head of the guild", "identity": "The glassmaker who leads the guild she fought."}'
local HER_NEWS = '"developments": [{"id": 1, "now": "She goes over to the guild and is made its head."}]'

TestRunner:test("taken with news of the same entry: the label and the first sentence are the new ones, the rest stays", function()
    for _i, answer in ipairs({ "{" .. HER_NEWS .. ', "changed": [' .. OVER .. "]}", '{"changed": [' .. OVER .. "], " .. HER_NEWS .. "}" }) do
        local data, notes = step(account(), answer)
        local ines = entry(data, "Ines Rault")
        eq(ines.role, "Head of the guild")
        eq(ines.description, "The glassmaker who leads the guild she fought. She sells without its mark."
            .. "\n\n20%: She goes over to the guild and is made its head.")
        ok(noted(notes, "identity") and not noted(notes, "changed_without_news") and not noted(notes, "role_gone")); whole(data)
        eq(entry(data, "Piet Holm").role, "Trusted clerk")
    end
    -- without a label the old one goes when the new sentence no longer says it, as after any new sentence
    eq(entry(step(account(), "{" .. HER_NEWS .. ', "changed": [{"id": "[1]", "identity": "The glassmaker who leads the guild she fought."}]}'),
        "Ines Rault").role, nil)
end)

TestRunner:test("without news of that entry nothing changes, whoever else has some", function()
    for _i, news in ipairs({ "", ', "developments": []', ', "developments": [{"id": 2, "now": "He finds a second set of books."}]',
        ', "developments": [{"id": 1, "now": "ill"}]' }) do
        local data, notes = step(account(), '{"changed": [' .. OVER .. "]" .. news .. "}")
        eq(show(entry(data, "Ines Rault")), show(entry(account(), "Ines Rault")), news)
        ok(noted(notes, "changed_without_news"), news); whole(data)
    end
end)

TestRunner:test("a label without a sentence is taken, and the next update asks for the sentence", function()
    local data = step(account(), "{" .. HER_NEWS .. ', "changed": [{"id": 1, "kind": "office", "role": "Head of the guild"}]}')
    local ines = entry(data, "Ines Rault")
    eq(ines.role, "Head of the guild")
    has(ines.description, "A glassmaker of the lower town and the guild's fiercest rival. She sells without its mark."); whole(data)
    local req = request(data, { at = 30 })
    eq(table.concat(req.asked.describe, ","), "1")
    has(req.prompt, "since their description was written: ids 1.")
    eq(#request(account(), { at = 30 }).asked.describe, 0, "... for that alone")
    data = step(data, [=[{"describe": [{"id": 1, "identity": "The glassmaker who leads the guild she fought.", "role": "Head of the guild",
        "description": "She sold without its mark for years, until the guild offered her its chair."}]}]=], { at = 30 })
    eq(entry(data, "Ines Rault").description, "The glassmaker who leads the guild she fought. "
        .. "She sold without its mark for years, until the guild offered her its chair.")
    eq(#request(data, { at = 40 }).asked.describe, 0)
end)

TestRunner:test("in a story a label is one of its four fixed words, or stays as it is", function()
    local news = '{"developments": [{"id": 3, "now": "He opens the gate to the raiders."}], "changed": [{"id": 3, "kind": "side"%s}]}'
    local sentence = ', "identity": "The apprentice who opened the gate to the raiders."'
    local function role(said) return entry(step(begun(), news:format(said)), "Tobin").role end
    eq(role(sentence .. ', "role": "Antagonist"'), "Antagonist")
    eq(role(sentence .. ', "role": "Traitor to the ferry"'), "Supporting", "another word")
    eq(role(', "role": "Traitor to the ferry"'), "Supporting", "... nor by itself")
    eq(role(sentence), "Supporting", "none")
    has(entry(step(begun(), news:format(sentence .. ', "role": "Traitor to the ferry"')), "Tobin").description,
        "The apprentice who opened the gate to the raiders. He mends the ferry's hull.")
    -- a place has no label
    local crossing = entry(step(begun(), [=[{"developments": [{"id": 4, "now": "The landing burns down."}],
        "changed": [{"id": 4, "role": "Ruin", "identity": "The burnt landing where the ferry used to lie."}]}]=]), "The Crossing")
    eq(crossing.role, nil); has(crossing.description, "The burnt landing where the ferry used to lie.")
end)

TestRunner:test("in a story a label is one this X-Ray has beside a name, in its language and its spelling (B1184)", function()
    local function told(labels, said, more)
        local data = begun()
        for i, label in ipairs(labels) do data.characters[i].role = label end
        return entry(step(data, '{"developments": [{"id": 3, "now": "He opens the gate to the raiders."}], "changed": [{"id": 3, "kind": "side", "role": "'
            .. said .. '", "identity": "The apprentice who opened the gate to the raiders."}]' .. (more or "") .. "}"), "Tobin").role
    end
    local german = { "Protagonistin", "Gegenspieler", "Nebenfigur" }
    eq(told(german, "Gegenspieler"), "Gegenspieler")
    eq(told(german, "gegenspieler"), "Gegenspieler", "written small in the answer")
    eq(told(german, "nebenfigur"), "Nebenfigur", "the one it has already")
    eq(told(german, "Verräter"), "Nebenfigur", "a word this X-Ray does not have: the old one stays")
    eq(told(german, "antagonist"), "Antagonist", "a fixed one nobody has yet: with a capital")
    eq(told({ "Protagonist", "Supporting", "Supporting" }, "antagonist"), "Antagonist", "... in English too")
    eq(told({ "protagonist", "antagonist", "supporting" }, "Antagonist"), "antagonist", "an X-Ray that writes them small")
    eq(told({ "Protagonist / Narrator", "Mara’s rival", "Supporting" }, "Mara's rival"), "Mara’s rival", "folded as the texts are")
    eq(told({ "Protagoniste", "Secondaire", "Secondaire" }, "antagoniste",
        ', "new": {"characters": [{"id": 7, "name": "Rask", "identity": "The raiders\' captain, who wants the ferry.", "role": "Antagoniste", "description": "He leads the raiders over the river."}]}'),
        "Antagoniste", "one that came with this very answer")
    -- another list's label is none of a story's
    local data = begun()
    data.locations[1].role = "Ruin"
    eq(entry(step(data, '{"developments": [{"id": 3, "now": "He opens the gate."}], "changed": [{"id": 3, "role": "ruin"}]}'), "Tobin").role, "Supporting")
    -- a text written anew brings its label the same way
    data = begun()
    data.characters[1].role, data.characters[2].role, data.characters[3].role = "Protagonistin", "Gegenspieler", "Nebenfigur"
    eq(entry(step(data, [=[{"describe": [{"id": 3, "identity": "The apprentice who opened the gate to the raiders.", "role": "gegenspieler",
        "description": "He mended the ferry's hull until the night he let the raiders in."}]}]=], { asked = { describe = { 3 } } }), "Tobin").role, "Gegenspieler")
end)

TestRunner:test("an id nobody has, what is no entry's and an empty list change nothing", function()
    local plain = show(step(account(), "{" .. HER_NEWS .. "}"))
    for _i, said in ipairs({ '[{"id": 99, "role": "Head of the guild", "identity": "The glassmaker who leads the guild."}]', "[]", '"nobody"', "null",
        '[1, "Ines Rault", null, [1, 2]]', '[{"id": 1}]', '[{"id": 1, "kind": "side", "role": "", "identity": null}]', '[{"id": 1, "identity": "x"}]',
        '[{"role": "Head of the guild", "identity": "The glassmaker who leads the guild."}]' }) do
        eq(show(step(account(), "{" .. HER_NEWS .. ', "changed": ' .. said .. "}")), plain, said)
    end
end)

TestRunner:test("read as the other lists are: a map from the ids, one object, a bracket left out, by itself", function()
    local d = XrayParser.parseUpdate([=[{"changed": {"2": {"role": "Head clerk", "identity": ["The clerk", "who runs the guild."]},
        "[1]": "The glassmaker who leads the guild."}}]=])
    eq(d.changed[1].id .. d.changed[1].identity, "[1]The glassmaker who leads the guild.")
    eq(d.changed[2].id .. d.changed[2].role .. ": " .. d.changed[2].identity, "2Head clerk: The clerk who runs the guild.")
    eq(#XrayParser.parseUpdate('{"changed": ' .. OVER .. "}").changed, 1, "one object where a list belongs")
    eq(#XrayParser.parseUpdate('{"changed": []}').changed, 0, "an update's answer by this key alone")
    -- the bracket of the status, and the one of "new"
    for _i, before in ipairs({ '"current_position": {"summary": "The guild has a new head."', '"new": {"key_figures": [{"id": 7, "name": "Anke Doorn"}]' }) do
        d = assert(XrayParser.parseUpdate("{" .. before .. ", " .. HER_NEWS .. ', "changed": [' .. OVER .. "]}"))
        eq(#d.developments .. " " .. d.changed[1].role, "1 Head of the guild", before)
        eq((d.current_position or d.new).changed, nil)
    end
    -- ... and what is read so is taken
    local data = step(account(), "{" .. HER_NEWS .. ', "changed": {"1": "The glassmaker who leads the guild she fought."}}')
    has(entry(data, "Ines Rault").description, "The glassmaker who leads the guild she fought. She sells")
end)

TestRunner:suite("many steps")

TestRunner:test("after any steps every text fits its private part, every tie has its entry, no id is given twice", function()
    local json = require("json")
    for seed = 1, 12 do
        -- (dice of its own: the shared random numbers name other tests' scratch folders)
        local state = seed
        local function pick(a, b)
            if not b then a, b = 1, a end
            state = state * 16807 % 2147483647
            return a + state % (b - a + 1)
        end
        -- (every second one goes on from an X-Ray of the older shape)
        local data, made = seed % 2 == 0 and older(10) or begun(), 6
        for n = 2, 9 do
            local ids = {}
            for _i, cat in ipairs(XrayEntry.ORDER) do
                for _j, item in ipairs(data[cat] or {}) do ids[#ids + 1] = XrayEntry.idOf(item) end
            end
            local function any() return ids[pick(#ids)] end
            local answer = { current_state = { summary = "Step " .. n }, new = { characters = {}, locations = {} },
                developments = {}, changed = {}, links = {}, add = {}, describe = {}, rename = {}, same = {}, apart = {} }
            for i = 1, pick(0, 4) do
                made = made + 1
                table.insert(answer.new[pick(3) == 1 and "locations" or "characters"], { id = 900 + i,
                    name = pick(6) == 1 and "Tobin" or ("Person " .. made), ["not"] = pick(4) == 1 and any() or nil,
                    identity = "One of the river's people, number " .. made, description = "Seen at the landing in year " .. made .. ".",
                    ties = { { is = "kin", of = pick(2) == 1 and any() or 900 + pick(i), who_is = "kin" } } })
            end
            for _i = 1, pick(0, 6) do
                table.insert(answer.developments, { id = any(), now = "Something happens to them in step " .. n .. "." })
                table.insert(answer.links, { id = any(), is = "word " .. pick(9), of = any(), who_is = pick(3) > 1 and "word " .. pick(9) or nil })
            end
            for _i = 1, pick(0, 2) do
                local told = pick(3) > 1 and answer.developments[1]
                table.insert(answer.changed, { id = told and told.id or any(), kind = "side", role = pick(2) == 1 and "Antagonist" or nil,
                    identity = pick(3) > 1 and "One who has gone over to the other bank in step " .. n or nil })
            end
            if pick(3) == 1 then table.insert(answer.same, { any(), any() }) end
            if pick(3) == 1 then table.insert(answer.apart, { any(), any() }) end
            if pick(3) == 1 then table.insert(answer.rename, { id = any(), name = "Renamed " .. n }) end
            if pick(2) == 1 then table.insert(answer.add, { id = any(), aliases = { "Other " .. n } }) end
            answer.identity = {}
            for _i, id in ipairs(request(data, { at = n * 10 }).asked.openings) do
                if pick(3) > 1 then
                    table.insert(answer.identity, { id = id, identity = pick(2) == 1 and "Somebody of the river's people, said late, number " .. id
                        or "He is now a prisoner at the upper mill" })
                end
            end
            for _i, id in ipairs(request(data, { at = n * 10 }).asked.describe) do
                table.insert(answer.describe, { id = id, identity = "Written again at step " .. n .. " for " .. id,
                    description = "All that is known of them up to this point, in one or two sentences." })
            end
            data = step(data, json.encode(answer), { at = n * 10 })
            whole(data)
            local X, seen = XrayEntry.open(data), {}
            for _i, E in ipairs(X.entries) do
                ok(not seen[E.id] and E.id < X.next, "an id given twice")
                seen[E.id] = true
                for _j, tie in ipairs(E.ties) do
                    ok(tie.id ~= E.id, "a tie to itself")
                    ok(tie.id == nil or X.by_id[tie.id], "a tie to nobody")
                end
            end
            local before = show(data)
            eq(show(XrayEntry.close(XrayEntry.open(data))), before, "opened and closed it is the same")
        end
    end
end)

print(string.format("\n  Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
