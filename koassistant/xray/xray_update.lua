--[[--
The update of an X-Ray that is updated entry by entry (B1004). Pure: text and
tables in, text and tables out (the shape on disk is xray_entry.lua's).

Today's other way hands the model the whole X-Ray and takes back every entry
it rewrites. This one hands it a list of the entries, each with a number (its
id), and in full only the ones the new text names; it takes back what is NEW:
new entries, news of listed ones, ties, names. The program puts that where it
belongs. An entry's opening sentence says who or what it is and stays; news
stands under the text as dated lines until a few have gathered, then the
program asks for that entry's text to be written again. In an X-Ray from
before there were such sentences it asks for them, for the people the new
text names: their text stays, whole, under the sentence.

  begin(data, at)                     a first X-Ray, or one from before there
                                      was this way, into one updated this way
  request(data, update_prompt, opts)  one step: the prompt, the block that takes
                                      the previous analysis's place, what is asked
  askAgain(step, delta)               is this answer worth a second request
  merge(step, delta, reader)          the answer into the X-Ray

The words were measured on seven books and three models (the plan:
docs/xray_new_updates_plan.md; the design: docs/xray_knowledge_picture.md
13.23): a change to them is a change to what every update brings, and is
measured before it ships. The answer's keys are read by
XrayParser.parseUpdate.
]]

local XrayEntry = require("koassistant.xray.xray_entry")

local XrayUpdate = {}

-- When an entry's text is written again, and how much one step asks for
XrayUpdate.DESCRIBE_AFTER = 3      -- lines gathered since it was written
XrayUpdate.DESCRIBE_STALE = 2      -- ... or this many on a text this old:
XrayUpdate.STALE_POINTS = 20       -- in percent points of the book
XrayUpdate.DESCRIBE_MOST = 6       -- entries in one step
XrayUpdate.DESCRIBE_LAST = 14      -- ... in the step that reaches the end
XrayUpdate.PAIRS_MOST = 8          -- pairs put to the model in one step
XrayUpdate.PAIRS_TIMES = 2         -- steps one pair is asked about
XrayUpdate.OPENINGS_MOST = 40      -- missing opening sentences asked for in one step
XrayUpdate.BEGINS_SO = 1 / 3       -- a sentence with this share of its words in the text's own first one adds none
XrayUpdate.ROLE_HOLDS = 0.8        -- a role stays when a new sentence of who they are says this share of it
local LAST_EVENTS = 6              -- events of the record the request shows
local SHORT_TEXT = 40              -- bytes under which a text written again is none
local SHORT_SENTENCE = 12          -- ... and a sentence that would replace one

local STATUS_KEYS = { "current_state", "current_position", "conclusion" }
local EVENT_KEYS = { "timeline", "argument_development" }
local OWN_LISTS = {
    fiction = { "characters", "locations", "themes", "lexicon" },
    nonfiction = { "key_figures", "locations", "core_concepts", "arguments", "terminology" },
}

local function parser() return require("koassistant.xray.xray_parser") end
local function trim(s) return (s:match("^%s*(.-)%s*$")) end
local oneLine = XrayEntry.oneLine

local function typeOf(data)
    return parser().isFiction(data) and "fiction" or "nonfiction"
end

--- The lists an X-Ray keeps: those its categories name, else all of its type.
--- @param data table
--- @param keys table|nil JSON keys (Actions.xrayCategoryKeysFor), nil or empty = all
--- @return table lists (named entries, in the type's order), string|nil events key
local function listsOf(data, keys)
    local kind = typeOf(data)
    local events = kind == "fiction" and "timeline" or "argument_development"
    if type(keys) ~= "table" or #keys == 0 then return OWN_LISTS[kind], events end
    local set = {}
    for _idx, key in ipairs(keys) do set[key] = true end
    local lists = {}
    for _idx, key in ipairs(OWN_LISTS[kind]) do
        if set[key] then lists[#lists + 1] = key end
    end
    return lists, set[events] and events or nil
end

-- ── The words ─────────────────────────────────────────────────────────────

local CONTEXT_HEAD = "The X-Ray so far. Every entry has an id in square brackets. A line gives an entry's names, its role and its identity sentence (who or what it is). The entries the new content names are given in full after the lists, with what has been recorded since their description was written (\"since\") and their links."

local CARRIED_HEAD = "Names carried from related books that the new content mentions (they have no entry in this X-Ray yet, and no id): "

local HEAD = [[Output ONLY what the new content adds or changes, as ONE JSON object with the keys below. Leave a key out when it has nothing to say. A program merges your output, so follow the shapes exactly. Every listed entry has a number in square brackets: its id. Refer to a listed entry by its id, never by its name. Refer to an entry you add in this answer by the number you give it.]]

local STATUS_LINE = [[- "%s": ALWAYS present, and first. The status at the new position, in the same shape as in the previous analysis, written fresh for where the reader now is.]]

local NEW_LINE = [[- "new": entries for what the new content brings that is NOT listed above: an object with the X-Ray's own category keys, for example <<EXAMPLE>>. Every new entry begins with "id", a number you give it yourself: the numbers go on from <<NEXT>>, each used once. <<BREADTH>> <<WHO>> has "identity", right after its name: ONE sentence that says who or what this is, written so that it stays true as the book goes on: what they are to the story or the subject (a family tie, an office, a trade, a side), never what has just happened to them. No event, no "now", no "so far" (a death, a marriage or a move is never an identity). The description then goes on from it without repeating it.<<ROLES>>]]
local ROLE_OF_NEW = [[ A new person's "role" stands beside the name in every list: two to six words that say what they are for good (an office, a trade, a family tie, a people or a house they belong to, their part in the subject as a whole), never a feeling, a stand or a deed of this moment, which the book may still change: "cousin of the founder" or "chief of the town", not "fierce opponent of the new teaching".]]

local WHO_WITH_TEXT = 'Every new entry that has a "description" also'
local WHO_LIGHT = 'At this depth the identity sentence is the whole text of most entries: give a "description", one sentence, only to the central few, and leave the field out of the others. Every new entry but a term'

local PASSING = " (a name that is only mentioned in passing gets no entry)"
local BREADTH = {
    fiction = [[Cover what the previous analysis covers, as thoroughly as it does: every person who is named and does or says something in the new content, however minor<<PASSING>>; a place when the story goes there or dwells on it; a theme only when the new content really opens a new one (most steps add none); and for the word list the dialect words, archaic or foreign terms and references a reader of today would stumble on, about as many for this stretch of the book as the previous analysis holds for a stretch of its length.]],
    nonfiction = [[Cover what the previous analysis covers, as thoroughly as it does: every person, group or institution the new content names and says something about<<PASSING>>; a place when the account goes there or dwells on it; a concept or an argument only when the new content really introduces one; and for the terms the specialised words a reader would stumble on, about as many for this stretch of the book as the previous analysis holds for a stretch of its length.]],
}
local BREADTH_LIGHT = {
    fiction = [[This X-Ray is kept light. A new person gets an entry when they return or when what they do shapes what happens; a figure who appears once and carries nothing forward gets none. A place only when something that matters happens there; a theme only when the new content really opens one the story keeps returning to (most steps add none); a term only when the reader cannot follow the text without it.]],
    nonfiction = [[This X-Ray is kept light. A person, group or institution gets an entry when the account returns to them or when their work or deeds shape it; a name cited once in passing gets none. A place only when its role in the subject matters; a concept or an argument only when the new content really introduces one the work depends on; a term only when the reader cannot follow the text without it.]],
}

local NEWS_LINE = [[- "developments": for listed entries, when the new content changes their situation or reveals something about them: a list of {"id": the entry's id, "now": one or two sentences}. "now" says what the new content adds about them: a death, a marriage, a departure, a changed allegiance, a turning point, a revealed fact about who they are. Do not repeat what their identity, their description or their "since" lines already say. An entry that only appears again, or only acts in a scene, has no development: leave it out.]]

local CHANGED_LINE = [[- "changed": now that "developments" is written, those of the people in it who are no longer who the lists say they are, for good: a list of {"id": the entry's id, "kind": one word, "role": <<ROLE_IS>>, "identity": one sentence}. "kind" is "side" when they have gone over to another side, party or faith; "office" when they have got or lost an office, a rank or a trade; "family" when they have married or have joined another family; "revealed" when it has come out who they really are. "role" and "identity" take the place of what the lists say of them, both true from here on, about who they are for good and not about this news alone. A journey, a fight, a wound, a quarrel, a loss or a death changes nothing of this: whoever has only such news does not belong here. An empty list when there is nobody.]]

local LINKS_LINE = [[- "links": ties between two LISTED entries that the new content states or plainly shows and that are not among the entries' links yet, and a tie that has changed (the new words replace the old ones), each written ONCE: a list of {"id": a number, "is": a word, "of": a number, "who_is": a word}, read as a sentence in the same way: {"id": 12, "is": "father", "of": 40, "who_is": "son"} says "12 is the father of 40, who is the son"; "teacher" and "pupil"; "killer" and "victim"; "friend" and "friend". A tie helps the reader follow the work: two entries appearing together is not a tie. The words name the lasting tie between the two, never one episode. A new entry's own ties stand in its "ties", not here.]]

local ADD_LINE = [[- "add": other names the text now uses for a listed entry: a list of {"id": the entry's id, "aliases": [...]}, only what is new.]]

local DESCRIBE_ASK = [[the program asks you to write these entries again, because several lines have gathered since their description was written: ids <<IDS>>. A list of {"id": the entry's id, "identity": the identity sentence written again<<ROLE_KEY>>, "description": the description written again}. "identity": ONE sentence that says who or what this is, written anew from ALL the reader knows by now: their family and whom they married, their office or trade, their side or faith, their part in the story, each as it stands after the "since" lines and the new content, and nothing that is over. It must stay true as the book goes on: no event, no "now", no "so far".<<ROLE_SAID>> "description": their story up to this point in a few sentences, and where they stand now, written from the old description, the "since" lines and the new content. It is shown right after the identity sentence: it starts where that sentence ends and never says again who they are. It must stand on its own for a reader at this position: no "so far" or "not yet told", nothing left out that the old description says about them. <<LENGTH>> Write only the ids named here.]]
local DESCRIBE_NONE = "not asked for at this step: leave this key out."
local LENGTH = "At most about 120 words."
local LENGTH_LIGHT = "At most two sentences."

local IDENTITY_LINE = [[- "identity": ONLY when the new content shows that a listed entry's identity sentence is wrong about who or what the entry IS (a revealed identity, a mistaken first impression): a list of {"id": the entry's id, "identity": the sentence written again}. Rare. What happens to someone is a development, never a new identity.]]

-- The same key in a step that asks for sentences: people of an X-Ray from
-- before there were any
local OPENINGS_LINE = [[- "identity": ALWAYS present at this step. The program asks for the identity sentence of these entries, which have none yet, because their description was written before entries had one: ids <<IDS>>. A list of {"id": the entry's id, "identity": the sentence}, one for EVERY id named here. In the lists above, the line of each shows how its description begins. When that beginning says who or what the entry is (their family, their office or trade, their side, their part in the story or the subject), give it back word for word, as far as it says this. When it does not, but tells what happened to them, what they do in a scene or where they stand now, write ONE sentence that says who or what this is, from ALL the reader knows by now, written so that it stays true as the book goes on: no event, no "now", no "so far". The program puts it before their description, which stays as it is. Any other listed entry ONLY when the new content shows that its identity sentence is wrong about who or what the entry IS (a revealed identity, a mistaken first impression); that is rare, and what happens to someone is a development, never a new identity.]]

local RENAME_LINE = [[- "rename": when a listed entry's main name should change: a list of {"id": the entry's id, "name": the new main name}. The main name of a person is their own name as the book gives it, not a title, a married form or a description they were first met under; once the text gives it, rename. The program keeps the old main name as another name.]]

local SAME_LINE = [=[- "same": when two listed entries are one person or thing (the text says so, or it has become plain): a list of pairs of ids [[id to keep, the other id]].]=]

local APART_LINE = [[- "apart": when two listed entries that share a name are NOT the same person or thing: a list of pairs of ids. ]]
local PAIRS_ASK = [[The program asks about these pairs, whose entries share a name: <<PAIRS>>. Put each in "same" or in "apart" when the text has shown which it is; leave a pair out when it has not.]]
local PAIRS_NONE = "Only when the text has shown it."

local EVENTS_LINE = [[- "%s": the significant events of the new content, in the shape %s. They are appended as they are: never send an event that is already on record.]]
local EVENTS_SHOWN = "of the events shown above"
local EVENT_SHAPES = {
    timeline = [[{"event", "chapter", "significance", "characters"}]],
    argument_development = [[{"event", "chapter", "significance", "references"}]],
}

local WHO_IS_NEW = [[Who is new and who is not:
- Before you add someone as new, look for them in the lists, and read the identity sentence, not only the name. A person the text shows to be someone already listed is NOT new, whatever name the new content uses: a woman now called by her married name, a child who is the listed adult of the frame story, a nickname. Give their news under that entry's id.
- A name can belong to more than one person. Someone who bears a listed entry's name but is a different person IS new: give them the name as the book writes it, put the id of the listed entry they are NOT in the field "not" of the new entry, and let the identity sentence say who this one is. The program keeps the two apart, so do not invent a fuller name to tell them apart. News of the new bearer goes under the new entry, never under the first bearer's id.
- When you cannot tell which it is, add them as new and put the id of the listed entry they might be in a field "maybe" of the new entry.]]

local CARRIED_LINE = [[- A name carried from a related book (listed after the entries) is no entry of this X-Ray. When an entry you add is the same person, place or thing, put that carried name among its "aliases"; when a listed entry is, send the name in "add".]]

local SHAPES = {
    characters = [[{"id", "name", "identity", "aliases", "role", "description", "ties"}]],
    key_figures = [[{"id", "name", "identity", "aliases", "role", "description", "ties"}]],
    locations = [[{"id", "name", "identity", "aliases", "description", "significance", "references"}]],
    themes = [[{"id", "name", "identity", "description", "references"}]],
    core_concepts = [[{"id", "name", "identity", "description", "significance", "references"}]],
    arguments = [[{"id", "name", "identity", "description", "evidence", "references"}]],
    lexicon = [[{"id", "term", "definition"}]],
    terminology = [[{"id", "term", "definition"}]],
}

local TIES_LINE = [[- "ties" of a new person: what this person is to others, a list of {"is": a word, "of": a number, "who_is": a word}. Read each one as a sentence about the new person: {"is": "father", "of": 12, "who_is": "son"} says "this new person is the father of 12, who is the son". "of" is always a number you can already see: the id of a listed entry, or the "id" of a new entry you have written before this one (a tie between two new entries stands in the later of the two). Give every tie the new content states or plainly shows: family, marriage, service, office, side, friendship, enmity. The words name the lasting tie between the two, never one episode ("father", "employer", "rival"; not "the one who found him that night"). Nearly every person has at least one: the tie that brings them into the book. Someone whose ties the text does not tell at all still gets an entry, with an empty list.]]

--- What an alias is: the update's own rule, and the closing's in place of the
--- shorter one every other X-Ray prompt carries.
XrayUpdate.ALIAS_RULE = [[An alias is a NAME the text uses for the entry: a nickname, a short form, a spelling, a title with the name. A description of someone ("the maid", "my landlord", "the old servant") and a word of address several people share ("papa", "the master", "sir") are not aliases.]]
local ALIAS_RULE_BEFORE = "Aliases are other names for the same entry (a nickname, title, short form or spelling), never pronouns."

local LAST_LINE = [[- Never output a listed entry again in "new", and never write a description in "developments".]]

-- After it, only where the new text names nobody of the X-Ray. Such pages can be ones nobody can
-- read, and a small model then makes up news of a book it knows (measured: nine answers of ten,
-- with this line none; pages about new people bring as many entries as without it)
local UNREADABLE_LINE = [[- When you cannot read the new content (a failed scan, broken characters), output only an empty JSON object: {}. This holds even when you know this work well: never write news of it from memory.]]

-- A placeholder's value put in as it is (no pattern, no % rule)
local function fill(text, name, value)
    local s, e = text:find("<<" .. name .. ">>", 1, true)
    if not s then return text end
    return text:sub(1, s - 1) .. value .. text:sub(e + 1)
end

-- ── JSON as the request shows it ──────────────────────────────────────────

local ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
local function quoted(s)
    return '"' .. s:gsub('[%c"\\]', function(c)
        return ESCAPES[c] or string.format("\\u%04x", c:byte())
    end) .. '"'
end

-- The keys a request shows first, in this order; any other after them, sorted
local KEY_ORDER = {}
for i, key in ipairs({ "id", "name", "term", "aliases", "role", "identity", "event", "chapter", "summary",
    "conflicts", "questions", "questions_addressed", "building_toward", "resolutions", "themes_resolved",
    "key_findings", "implications", "description", "definition", "significance", "importance", "details",
    "evidence", "characters", "references", "since", "links" }) do
    KEY_ORDER[key] = i
end

local function encode(v)
    local kind = type(v)
    if kind == "string" then return quoted(v) end
    if kind == "number" or kind == "boolean" then return tostring(v) end
    if kind ~= "table" then return "null" end
    local out = {}
    if #v > 0 or next(v) == nil then
        for i, x in ipairs(v) do out[i] = encode(x) end
        return "[" .. table.concat(out, ",") .. "]"
    end
    local keys = {}
    for k in pairs(v) do
        if type(k) == "string" and k:sub(1, 1) ~= "_" then keys[#keys + 1] = k end
    end
    table.sort(keys, function(a, b)
        local ka, kb = KEY_ORDER[a] or 99, KEY_ORDER[b] or 99
        if ka ~= kb then return ka < kb end
        return a < b
    end)
    for i, k in ipairs(keys) do out[i] = quoted(k) .. ":" .. encode(v[k]) end
    return "{" .. table.concat(out, ",") .. "}"
end
XrayUpdate._encode = encode

-- ── What one step asks for ────────────────────────────────────────────────

--- Who an entry is, in one sentence: its opening, else the start of its text.
local function whoIs(E)
    if E.opening ~= "" then return E.opening end
    local text = oneLine(E.description)
    local cut = parser().sentenceEnd(text)
    if cut then text = text:sub(1, cut) end
    if #text <= 220 then return text end
    return trim(require("koassistant.request.scope_resolver").utf8Head(text, 220)) .. "…"
end

--- The entries whose text this step has written again, the ones with the most
--- lines first. `E.at` below zero marks one that is due whatever its lines.
local function pickDescribe(X, stands_at, last_step)
    local rows = {}
    for i, E in ipairs(X.entries) do
        if not XrayEntry.isTerms(E.cat) then
            local n = #E.lines
            if E.at < 0 then n = math.max(n, XrayUpdate.DESCRIBE_AFTER) end
            if n >= XrayUpdate.DESCRIBE_AFTER
                    or (n >= XrayUpdate.DESCRIBE_STALE and stands_at - E.at >= XrayUpdate.STALE_POINTS)
                    or (last_step and n >= 1) then
                rows[#rows + 1] = { n = n, i = i, E = E }
            end
        end
    end
    table.sort(rows, function(a, b)
        if a.n ~= b.n then return a.n > b.n end
        return a.i < b.i
    end)
    local out = {}
    for i = 1, math.min(#rows, last_step and XrayUpdate.DESCRIBE_LAST or XrayUpdate.DESCRIBE_MOST) do
        out[i] = rows[i].E
    end
    return out
end

--- The people the new text names whose text has no opening sentence: this step
--- asks for the sentence alone. (Of a place or a theme the text itself begins
--- by saying what it is; one that no longer fits its private part may well
--- begin with its sentence.)
local function pickOpenings(X, picked)
    local out, skip = {}, {}
    for _idx, E in ipairs(picked) do skip[E] = true end
    for _idx, E in ipairs(X.entries) do
        if E.named and E.fits and E.opening == "" and XrayEntry.isPeople(E.cat) and not skip[E]
                and #out < XrayUpdate.OPENINGS_MOST then
            out[#out + 1] = E
        end
    end
    return out
end

-- The reader's pairs of names that are never one ("Never" in the duplicate
-- review), whatever the two are called by now, as a test of two opened entries
local function neverTest(data, never_pairs)
    local set = {}
    for _idx, pair in ipairs(parser().neverPairsNow(data, never_pairs)) do
        local a, b = XrayEntry.fold(pair[1]), XrayEntry.fold(pair[2])
        if a > b then a, b = b, a end
        set[a .. "\0" .. b] = true
    end
    return function(A, B)
        local a, b = XrayEntry.nameKeys(A), XrayEntry.nameKeys(B)
        if a > b then a, b = b, a end
        return set[a .. "\0" .. b] == true
    end
end

-- Two lists hold the same kind of thing (a place is never a person)
local function kindOf(cat)
    if XrayEntry.isPeople(cat) then return "people" end
    if XrayEntry.isTerms(cat) then return "terms" end
    return cat
end

--- Pairs of entries that may be one: those a model or the merge was in doubt
--- about, and any two of a kind where one bears the other's main name. Left
--- out: two known to be two, two that are tied (who is tied to somebody is
--- not that somebody), a pair the reader marked, and one asked about twice.
local function pickPairs(X, never)
    local out, seen = {}, {}
    local function consider(A, B)
        if not A or not B or A == B then return end
        local key = XrayEntry.pairKey(A.id, B.id)
        if seen[key] then return end
        seen[key] = true
        local state = X.pairs[key]
        if state == "apart" or (tonumber(state) or 0) >= XrayUpdate.PAIRS_TIMES
                or XrayEntry.tied(A, B) or never(A, B) then
            return
        end
        if A.id > B.id then A, B = B, A end
        out[#out + 1] = { A, B }
    end
    local doubts = {}
    for key, state in pairs(X.pairs) do
        if type(state) == "number" then
            local a, b = key:match("^(%d+)%-(%d+)$")
            doubts[#doubts + 1] = { tonumber(a), tonumber(b) }
        end
    end
    table.sort(doubts, function(p, q)
        if p[1] ~= q[1] then return p[1] < q[1] end
        return p[2] < q[2]
    end)
    for _idx, p in ipairs(doubts) do consider(X.by_id[p[1]], X.by_id[p[2]]) end
    local mains = {}
    for _idx, E in ipairs(X.entries) do
        if not XrayEntry.isTerms(E.cat) then
            local bare = XrayEntry.fold(XrayEntry.bare(XrayEntry.nameOf(E.item)))
            if #bare >= 3 then
                local key = kindOf(E.cat) .. "\0" .. bare
                mains[key] = mains[key] or {}
                table.insert(mains[key], E)
            end
        end
    end
    for _idx, E in ipairs(X.entries) do
        if not XrayEntry.isTerms(E.cat) then
            local names = XrayEntry.aliasesOf(E.item)
            table.insert(names, 1, XrayEntry.nameOf(E.item))
            for _j, n in ipairs(names) do
                local key = kindOf(E.cat) .. "\0" .. XrayEntry.fold(XrayEntry.bare(n))
                for _k, other in ipairs(mains[key] or {}) do consider(E, other) end
            end
        end
    end
    while #out > XrayUpdate.PAIRS_MOST do out[#out] = nil end
    return out
end

--- Which entries a text names: a test of one opened entry against it.
local function namedIn(text)
    local XrayParser = parser()
    if type(text) ~= "string" or text == "" then return function() return false end end
    local probe, hay = XrayParser._textNameProbe(text)
    return function(E)
        local names = XrayEntry.aliasesOf(E.item)
        names[#names + 1] = XrayEntry.nameOf(E.item)
        for _idx, n in ipairs(names) do
            n = XrayEntry.bare(n)
            if probe(n) and #XrayParser._collectMatchSpans(hay, XrayEntry.fold(n)) > 0 then return true end
        end
        return false
    end
end

-- ── The request ───────────────────────────────────────────────────────────

local function withId(E, word)
    return "[" .. E.id .. "] " .. XrayEntry.nameOf(E.item) .. (word and " (" .. word .. ")" or "")
end

-- One entry in full, as the request shows it
local ROW_FIELDS = { "significance", "importance", "details", "evidence" }
local function fullRow(X, E, named_by, asked_for)
    local item = E.item
    local row = { id = E.id, name = XrayEntry.nameOf(item), identity = whoIs(E), description = E.description }
    if asked_for then
        -- (its text stands whole: the sentence is what the step asks for)
        row.identity = nil
    elseif E.opening == "" and row.identity == row.description then
        row.description = ""
    end
    local aliases = XrayEntry.aliasesOf(item)
    if #aliases > 0 then row.aliases = aliases end
    if type(item.role) == "string" and item.role ~= "" then row.role = item.role end
    for _idx, f in ipairs(ROW_FIELDS) do
        if type(item[f]) == "string" and item[f] ~= "" then row[f] = item[f] end
    end
    if #E.lines > 0 then
        row.since = {}
        for i, line in ipairs(E.lines) do row.since[i] = "at " .. line.at .. "%: " .. line.text end
    end
    local links, refs, own = {}, {}, {}
    for _idx, tie in ipairs(E.ties) do
        local other = tie.id and X.by_id[tie.id]
        -- two people without a word for it: left out, the answer may give one
        if tie.word or not (other and XrayEntry.isPeople(E.cat) and XrayEntry.isPeople(other.cat)) then
            if other then own[other] = true end
            if tie.word or XrayEntry.isPeople(E.cat) then
                links[#links + 1] = other and withId(other, tie.word)
                    or tie.name .. (tie.word and " (" .. tie.word .. ")" or "")
            else
                refs[#refs + 1] = other and XrayEntry.nameOf(other.item) or tie.name
            end
        end
    end
    for _idx, from in ipairs(named_by[E] or {}) do
        if from.word and not own[from.E] then
            links[#links + 1] = withId(from.E, "to them, this entry is: " .. from.word)
        end
    end
    if #refs > 0 then row.references = refs end
    if #links > 0 then row.links = links end
    return encode(row)
end

--- The X-Ray so far as the request shows it.
--- @return string block, number named (entries the new text names)
local function contextBlock(X, o, picked, asked_pairs, openings)
    local lines = { CONTEXT_HEAD, "" }
    for _idx, key in ipairs(STATUS_KEYS) do
        if o.status ~= "off" and type(X.data[key]) == "table" then
            lines[#lines + 1] = "Status" .. (o.from and " at " .. o.from .. "%" or "") .. ": " .. encode(X.data[key])
        end
    end
    local want = {}
    for _idx, E in ipairs(picked) do want[E] = true end
    for _idx, p in ipairs(asked_pairs) do want[p[1]], want[p[2]] = true, true end
    local asked_for = {}
    for _idx, E in ipairs(openings) do asked_for[E] = true end
    local full, named, cat = {}, 0, nil
    for _idx, E in ipairs(X.entries) do
        if E.cat ~= cat then
            cat = E.cat
            lines[#lines + 1] = ""
            lines[#lines + 1] = cat .. ":"
        end
        local aliases = XrayEntry.aliasesOf(E.item)
        local line = withId(E) .. (#aliases > 0 and " (also: " .. table.concat(aliases, "; ") .. ")" or "")
        if not XrayEntry.isTerms(cat) then
            if type(E.item.role) == "string" and E.item.role ~= "" then line = line .. " [" .. E.item.role .. "]" end
            line = line .. ". " .. whoIs(E)
            if E.named then named = named + 1 end
            if E.named or want[E] then full[#full + 1] = E end
        end
        lines[#lines + 1] = line
    end
    if o.events and type(X.data[o.events]) == "table" and #X.data[o.events] > 0 then
        local events = X.data[o.events]
        lines[#lines + 1] = ""
        lines[#lines + 1] = o.events .. " (the last events on record; " .. math.max(0, #events - LAST_EVENTS)
            .. " earlier ones are kept by the program):"
        for i = math.max(1, #events - LAST_EVENTS + 1), #events do lines[#lines + 1] = encode(events[i]) end
    end
    local named_by = {}
    for _idx, E in ipairs(X.entries) do
        for _j, tie in ipairs(E.ties) do
            local other = tie.id and X.by_id[tie.id]
            if other then
                named_by[other] = named_by[other] or {}
                table.insert(named_by[other], { E = E, word = tie.word })
            end
        end
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "In full (" .. #full .. " of the entries above):"
    for _idx, E in ipairs(full) do lines[#lines + 1] = fullRow(X, E, named_by, asked_for[E]) end
    if o.carried and o.carried ~= "" then
        lines[#lines + 1] = ""
        lines[#lines + 1] = CARRIED_HEAD .. o.carried
    end
    return table.concat(lines, "\n"), named
end

--- What the model is told to answer.
local function instructions(X, o, picked, asked_pairs, openings)
    local lists, light = o.lists, o.depth == "light"
    local people, terms
    for _idx, key in ipairs(lists) do
        if XrayEntry.isPeople(key) then people = key elseif XrayEntry.isTerms(key) then terms = key end
    end
    local first = people or lists[1]
    local example = '{"' .. first .. '": [...]' .. (terms and terms ~= first and ', "' .. terms .. '": [...]' or "") .. "}"
    local breadth
    if light then
        breadth = BREADTH_LIGHT[o.kind]
    else
        breadth = fill(BREADTH[o.kind], "PASSING", o.depth == "deep" and "" or PASSING)
    end
    local new_line = fill(fill(NEW_LINE, "EXAMPLE", example), "NEXT", tostring(X.next))
    new_line = fill(fill(new_line, "BREADTH", breadth), "WHO", light and WHO_LIGHT or WHO_WITH_TEXT)
    new_line = fill(new_line, "ROLES", people == "key_figures" and ROLE_OF_NEW or "")
    local describe = DESCRIBE_NONE
    if #picked > 0 then
        local ids = {}
        for i, E in ipairs(picked) do ids[i] = tostring(E.id) end
        describe = fill(fill(DESCRIBE_ASK, "IDS", table.concat(ids, ", ")), "LENGTH", light and LENGTH_LIGHT or LENGTH)
        local person = false
        for _idx, E in ipairs(picked) do person = person or XrayEntry.isPeople(E.cat) end
        describe = fill(fill(describe, "ROLE_KEY", person and [[, "role": the role written again]] or ""), "ROLE_SAID", person and fill([[ "role": the few words beside the name, <<ROLE_IS>>, written anew in the same way.]], "ROLE_IS", o.kind == "fiction" and "in one of the words the lists use for it" or "in two to six words") or "")
    end
    local identity = IDENTITY_LINE
    if #openings > 0 then
        local ids = {}
        for i, E in ipairs(openings) do ids[i] = tostring(E.id) end
        identity = fill(OPENINGS_LINE, "IDS", table.concat(ids, ", "))
    end
    local which = PAIRS_NONE
    if #asked_pairs > 0 then
        local list = {}
        for i, p in ipairs(asked_pairs) do list[i] = "[" .. p[1].id .. ", " .. p[2].id .. "]" end
        which = fill(PAIRS_ASK, "PAIRS", table.concat(list, ", "))
    end
    local status = o.status_line
    if not status then
        status = STATUS_LINE:format(o.kind == "fiction" and "current_state" or "current_position")
    end
    local changed_line = fill(CHANGED_LINE, "ROLE_IS", o.kind == "fiction" and "in one of the words the lists use for it" or "in two to six words")
    local news = #openings == 0 and NEWS_LINE .. "\n" .. changed_line or NEWS_LINE
    local out = { HEAD, "", status, new_line, news, LINKS_LINE, ADD_LINE, '- "describe": ' .. describe,
        identity, RENAME_LINE, SAME_LINE, APART_LINE .. which }
    if o.events then
        local shown = type(X.data[o.events]) == "table" and #X.data[o.events] > 0
        out[#out + 1] = EVENTS_LINE:format(o.events, shown and EVENTS_SHOWN or EVENT_SHAPES[o.events])
    end
    out[#out + 1] = ""
    out[#out + 1] = WHO_IS_NEW
    if o.carried and o.carried ~= "" then out[#out + 1] = CARRIED_LINE end
    out[#out + 1] = ""
    out[#out + 1] = "Guidelines:"
    local shapes = {}
    for i, key in ipairs(lists) do shapes[i] = key .. ": " .. SHAPES[key] end
    out[#out + 1] = "- The fields of a new entry, per category: " .. table.concat(shapes, "; ") .. "."
    if people then out[#out + 1] = TIES_LINE end
    out[#out + 1] = "- " .. XrayUpdate.ALIAS_RULE
    out[#out + 1] = LAST_LINE
    if o.names_nobody then out[#out + 1] = UNREADABLE_LINE end
    return table.concat(out, "\n")
end

-- Where the action's update prompt is taken apart: its head and its closing
-- (with every clause added after it) stay, what stands between is ours
local AT_INDEX = "\n\n{entity_index}"
local AT_ASK = "Output ONLY the new or changed entries"
local AT_CLOSING = "\nCRITICAL: "

--- The action's update prompt with this way's instructions in it (nil when it
--- is no prompt of ours to take apart).
local function splice(update_prompt, ask)
    if type(update_prompt) ~= "string" then return nil end
    local s, e = update_prompt:find(AT_INDEX, 1, true)
    if s then update_prompt = update_prompt:sub(1, s - 1) .. update_prompt:sub(e + 1) end
    local from = update_prompt:find(AT_ASK, 1, true)
    local to = from and update_prompt:find(AT_CLOSING, from, true)
    if not to then return nil end
    local closing = update_prompt:sub(to)
    local a, b = closing:find(ALIAS_RULE_BEFORE, 1, true)
    if a then closing = closing:sub(1, a - 1) .. XrayUpdate.ALIAS_RULE .. closing:sub(b + 1) end
    return update_prompt:sub(1, from - 1) .. ask .. "\n" .. closing
end

--- One update's request. An X-Ray from before there was this way joins it here:
--- its lists settled as a new one's are, every entry with a number, no word
--- of a text changed. (It is stored so by the update that succeeds, alone.)
--- @param data table The parsed X-Ray (changed in place, unless nil comes back)
--- @param update_prompt string The action's update prompt, with every clause
---   added to it that follows its closing (the kept categories, the depth)
--- @param opts table {
---   at = the position this update reaches, in whole percents
---   from = the position the X-Ray stands at (nil: not said)
---   text = the new text (nil or "" when it is not sent)
---   status = nil | "off" (the X-Ray keeps no status) | "end" (this update
---     reaches the end of the work), with status_line = the words for either
---   last_step = this update reaches the end of the work (said by status "end" too)
---   depth = nil | "light" | "deep"
---   categories = the JSON keys the X-Ray keeps (nil = all of its type)
---   never_pairs = the reader's pairs of names that are never one
---   exclude_files = books whose carried names stay out }
--- @return table|nil step { prompt, context (it takes {cached_result}'s place),
---   X (the opened X-Ray), asked = { describe = ids, openings = ids, pairs, named }, opts };
---   nil, and `data` as it was, for what is not updated this way: a research
---   paper's X-Ray, one that keeps events alone, a prompt that is none of ours
function XrayUpdate.request(data, update_prompt, opts)
    local o = { from = opts.from, text = opts.text, status = opts.status, status_line = opts.status_line,
        depth = opts.depth, kind = typeOf(data) }
    o.lists, o.events = listsOf(data, opts.categories)
    if parser().isAcademic(data) or #o.lists == 0 or not splice(update_prompt, "") then return nil end
    if not XrayEntry.isByEntry(data) then
        parser().settleLists(data)
        XrayUpdate.begin(data, opts.from or opts.at)
    end
    local X = XrayEntry.open(data)
    o.carried = parser().carriedIndex(data, { text = opts.text, exclude_files = opts.exclude_files })
    local names = namedIn(opts.text)
    o.names_nobody = true
    for _idx, E in ipairs(X.entries) do
        E.named = not XrayEntry.isTerms(E.cat) and names(E)
        if E.named then o.names_nobody = nil end
    end
    local picked = pickDescribe(X, opts.from or opts.at, opts.status == "end" or opts.last_step)
    local openings = pickOpenings(X, picked)
    local asked_pairs = pickPairs(X, neverTest(data, opts.never_pairs))
    local prompt = splice(update_prompt, instructions(X, o, picked, asked_pairs, openings))
    local context, named = contextBlock(X, o, picked, asked_pairs, openings)
    local asked = { describe = {}, openings = {}, pairs = {}, named = named }
    for i, E in ipairs(picked) do asked.describe[i] = E.id end
    for i, E in ipairs(openings) do asked.openings[i] = E.id end
    for i, p in ipairs(asked_pairs) do asked.pairs[i] = { p[1].id, p[2].id } end
    return { prompt = prompt, context = context, X = X, asked = asked, opts = opts }
end

-- ── The answer ────────────────────────────────────────────────────────────

local function saysSomething(v)
    -- (KOReader's decoder reads null as a function)
    if type(v) == "function" then return false end
    if type(v) == "table" then
        for _k, x in pairs(v) do
            if saysSomething(x) then return true end
        end
        return false
    end
    return v ~= nil and v ~= false and v ~= ""
end

--- An answer that brings nothing for the entries: the status alone, or empty.
function XrayUpdate.bringsNothing(delta)
    for key, v in pairs(delta) do
        local status = key == "type"
        for _idx, k in ipairs(STATUS_KEYS) do status = status or k == key end
        if not status and saysSomething(v) then return false end
    end
    return true
end

--- Is an answer worth a second request: one that cannot be read, or one that
--- brings nothing though the new text names entries. (An error the model
--- states is its answer.)
--- @param step table request()'s
--- @param delta table|nil The read answer
function XrayUpdate.askAgain(step, delta)
    if type(delta) ~= "table" then return true end
    return not delta.error and step.asked.named > 0 and XrayUpdate.bringsNothing(delta)
end

--- The number a model wrote as a reference (a string or brackets around it
--- included, "[3] the name" as the request writes it, the first of a list), or nil.
local function asNumber(ref)
    if type(ref) == "table" then ref = ref[1] end
    if type(ref) == "number" then return ref == math.floor(ref) and ref or nil end
    if type(ref) ~= "string" then return nil end
    return tonumber(ref:match("^%s*%[?#?(%d+)%]?%s*$") or ref:match("^%s*%[#?(%d+)%]"))
end

local function list(v) return type(v) == "table" and v or {} end

-- "Name (the same name in another script)": the name stays, the form in
-- brackets becomes another name. Only Latin letters outside and none inside.
local function letters(s)
    local latin, other = false, false
    for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        local b, b2 = ch:byte(1, 2)
        if #ch == 1 then
            latin = latin or ch:find("%a") ~= nil
        elseif b >= 0xC3 and (b < 0xCA or b == 0xCA and b2 < 0xB0) or b == 0xE1 and b2 >= 0xB8 and b2 < 0xBC then
            -- U+00C0 to U+02AF, U+1E00 to U+1EFF: Latin letters with their marks
            latin = true
        elseif b > 0xCD and b ~= 0xE2 or b == 0xCD and b2 >= 0xB0 or b == 0xE2 and b2 > 0x81 then
            -- (what is left is no letter: punctuation, a mark on a letter,
            -- the signs of a transliteration as in "ʿAlī")
            other = true
        end
    end
    return latin, other
end
local function unbracketScript(item)
    if type(item.name) ~= "string" then return false end
    local outer, inner = item.name:match("^(.*%S)%s*%(([^()]+)%)%s*$")
    if not outer then return false end
    local ol, oo = letters(outer)
    local il, io = letters(inner)
    if not (ol and not oo and io and not il) then return false end
    item.name = outer
    item.aliases = XrayEntry.unionNames(XrayEntry.aliasesOf(item), { inner })
    return true
end

--- What a text about an entry says that the entry does not: its sentences that
--- bring something, "" when none does. (An entry sent again as new mostly says
--- again who it is.)
local function newsIn(E, text)
    local known = { E.opening, E.description }
    for _idx, line in ipairs(E.lines) do known[#known + 1] = line.text end
    for _idx, f in ipairs(ROW_FIELDS) do known[#known + 1] = oneLine(E.item[f]) end
    known = table.concat(known, " ")
    local have = XrayEntry.words(known)
    local out, rest = "", oneLine(text)
    while rest ~= "" do
        local cut = parser().sentenceEnd(rest) or #rest
        local sentence = trim(rest:sub(1, cut))
        rest = trim(rest:sub(cut + 1))
        local said, n = XrayEntry.words(sentence)
        local old = 0
        for w in pairs(said) do
            if have[w] then old = old + 1 end
        end
        -- (a short sentence brings something only when all of it is new; one
        -- of short words alone, "He is ill.", when it is not there as it is)
        if n >= 4 and old < 0.6 * n or n > 0 and old == 0
                or n == 0 and sentence:find("%S%s+%S") and not known:find(sentence, 1, true) then
            out = XrayEntry.follow(out, sentence)
        end
    end
    return out
end

--- Does a text without an opening sentence begin with what this one says of
--- the entry? (Both together say it twice in a row.)
local function beginsSo(E, sentence)
    local cut = parser().sentenceEnd(E.description)
    return XrayEntry.says(cut and E.description:sub(1, cut) or E.description, sentence, XrayUpdate.BEGINS_SO)
end

-- A story's labels as its prompt names them, for the first time one is given
local FIXED_ROLES = { protagonist = "Protagonist", supporting = "Supporting", antagonist = "Antagonist", minor = "Minor" }

-- The label of a story that an answer means: one this X-Ray has beside a name,
-- in its language and as it is written there, else a fixed one, else none
local function storyRole(X, given)
    local key = XrayEntry.fold(given)
    if key == "" then return nil end
    for _idx, E in ipairs(X.entries) do
        if E.cat == "characters" and XrayEntry.fold(E.item.role) == key then return E.item.role end
    end
    return FIXED_ROLES[key]
end

--- The short role beside somebody's name, once another sentence says who they
--- are: the one the answer gives, else the old one where the new sentence still
--- says it, else none. In an account of real people it is a few words the model
--- wrote when they first came up ("Loyal friend of the king"), and no update
--- asks for it again: it would go on saying what somebody was then. A story's
--- is one of a few words that stand beside its names ("Protagonist", in the
--- X-Ray's language) and that no sentence gives: it stays until the answer gives
--- another of them.
--- @return boolean whether the old one went and none came
local function settleRole(X, E, given)
    given = oneLine(given)
    if E.cat == "characters" then given = storyRole(X, given) or "" end
    if given ~= "" and XrayEntry.isPeople(E.cat) then
        E.item.role = given
        return false
    end
    local role = E.item.role
    if E.cat ~= "key_figures" or type(role) ~= "string" or role == ""
        or XrayEntry.says(E.opening, role, XrayUpdate.ROLE_HOLDS) then return false end
    E.item.role = nil
    return true
end

-- The text of a model's entry as one line of news
local function toldOf(E) return oneLine(XrayEntry.follow(E.opening, E.description)) end

local function addLine(E, at, text)
    text = oneLine(text)
    local last = E.lines[#E.lines]
    if last and XrayEntry.fold(last.text) == XrayEntry.fold(text) then return end
    E.lines[#E.lines + 1] = { at = at, text = text }
end

-- Is a mention somebody's name? The main name is, and a part of it. Another
-- name they go by is one where its last word has a capital inside the
-- sentence ("the Prophet"): "the captain" and "her sister" are said of others
-- as well. (German writes every noun with a capital: `capitals` false.)
local function saysName(item, mention, at_start, capitals)
    local XrayParser = parser()
    local function words(s) return XrayParser.finePieces(XrayParser.matchNormalize(s)) end
    local main, part = {}, true
    for _idx, piece in ipairs(words(XrayEntry.nameOf(item))) do main[piece.text] = true end
    for _idx, piece in ipairs(words(mention)) do part = part and main[piece.text] end
    if part then return true end
    local before, last = mention:match("^(.-)(%S+)$")
    return capitals and XrayParser.startsUpper(last) and not (at_start and before == "")
end

--- The sentence that says who somebody is names the people they belong to
--- ("The maid Emma dismissed"), and an answer often leaves the tie itself
--- out. It is written here, without a word: the sentence says which it is.
--- @param X table an X-Ray whose pieces have been written back (its texts are
---   read, for how it writes a name)
--- @param written table { [opened entry] = true }: whose sentence is new
--- @return number how many
local function tieNamed(X, written)
    local XrayParser = parser()
    local of, openings, n = {}, {}, 0
    for _idx, E in ipairs(X.entries) do
        of[E.item] = E
        openings[#openings + 1] = E.opening
    end
    local capitals = not XrayParser.nounsHaveCapitals(table.concat(openings, "\n"))
    for _idx, E in ipairs(X.entries) do
        if written[E] and XrayEntry.isPeople(E.cat) and E.opening ~= "" then
            local linked = {}
            for _j, tie in ipairs(E.ties) do
                local other = tie.id and X.by_id[tie.id]
                if other then linked[other.item] = true end
            end
            local find = XrayParser.nameFinder(X.data, E.opening, { own = E.item, linked = linked })
            for _j, hit in ipairs(find and find(E.opening) or {}) do
                local other = of[hit.item]
                if other and XrayEntry.isPeople(other.cat) and not XrayEntry.tieOf(E, other.id)
                        and not XrayEntry.tieOf(other, E.id)
                        -- (two that may be one are asked about, not tied)
                        and type(X.pairs[XrayEntry.pairKey(E.id, other.id)]) ~= "number"
                        and saysName(other.item, hit.name, hit.s == 1, capitals) then
                    XrayEntry.addTie(E, nil, other)
                    n = n + 1
                end
            end
        end
    end
    return n
end

--- b is a: its names, text, lines and ties go to a, which is written again at
--- the next step. Its id answers for a from here on.
local function join(X, A, B, at)
    XrayEntry.setNames(X, A, nil, XrayEntry.unionNames(XrayEntry.aliasesOf(A.item),
        { XrayEntry.nameOf(B.item) }, XrayEntry.aliasesOf(B.item)))
    local told = toldOf(B)
    for _idx, f in ipairs(ROW_FIELDS) do
        local theirs = oneLine(B.item[f])
        if theirs ~= "" and oneLine(A.item[f]) == "" then
            A.item[f] = B.item[f]
        elseif theirs ~= "" then
            told = XrayEntry.follow(told, theirs)
        end
    end
    told = newsIn(A, told)
    for _idx, line in ipairs(B.lines) do A.lines[#A.lines + 1] = line end
    -- by position; lines of one position keep their order, after what b was
    for i, line in ipairs(A.lines) do line.i = i end
    if told ~= "" then A.lines[#A.lines + 1] = { at = at, text = told, i = 0 } end
    table.sort(A.lines, function(p, q)
        if p.at ~= q.at then return p.at < q.at end
        return p.i < q.i
    end)
    for _idx, line in ipairs(A.lines) do line.i = nil end
    if type(A.item.role) ~= "string" or A.item.role == "" then A.item.role = B.item.role end
    if type(B.item.background) == "table" then
        A.item.background = parser().mergeBackground(A.item.background, B.item.background)
    end
    for _idx, E in ipairs(X.entries) do
        if E ~= A and E ~= B then
            local to_b, to_a = XrayEntry.tieOf(E, B.id), XrayEntry.tieOf(E, A.id)
            if to_b and to_a then
                to_a.word = to_a.word or to_b.word
                for i, tie in ipairs(E.ties) do
                    if tie == to_b then table.remove(E.ties, i) break end
                end
            elseif to_b then
                to_b.id = A.id
            end
        end
    end
    for _idx, tie in ipairs(B.ties) do
        if tie.id ~= A.id then
            local mine = XrayEntry.tieOf(A, tie.id, tie.name)
            if not mine then
                A.ties[#A.ties + 1] = tie
            elseif not mine.word then
                mine.word, mine.raw = tie.word, nil
            end
        end
    end
    for i = #A.ties, 1, -1 do
        if A.ties[i].id == B.id then table.remove(A.ties, i) end
    end
    local moved = {}
    for key, state in pairs(X.pairs) do
        local a, b = key:match("^(%d+)%-(%d+)$")
        a, b = tonumber(a), tonumber(b)
        if a == B.id or b == B.id then
            local other = a == B.id and b or a
            moved[key] = other ~= A.id and { XrayEntry.pairKey(A.id, other), state } or {}
        end
    end
    for key, to in pairs(moved) do
        X.pairs[key] = nil
        if to[1] and X.pairs[to[1]] ~= "apart" then
            X.pairs[to[1]] = to[2] == "apart" and "apart"
                or math.max(tonumber(X.pairs[to[1]]) or 0, tonumber(to[2]) or 0)
        end
    end
    XrayEntry.remove(X, B)
    A.at = -1
end

-- The other type's list for the same kind of thing (a model that mixes the
-- two schemas writes the one where the X-Ray keeps the other)
local SIBLINGS = { characters = "key_figures", key_figures = "characters", lexicon = "terminology",
    terminology = "lexicon", themes = "core_concepts", core_concepts = "themes",
    timeline = "argument_development", argument_development = "timeline" }

--- Merge an update's answer.
--- @param step table request()'s; its X-Ray is worked on in place
--- @param delta table The read answer (XrayParser.parseUpdate); used up
--- @param reader table|nil What the reader decided about names
---   (ActionCache.updateMergeOptions): {
---   never_pairs = pairs of names that are never one
---   reader_names = { [main name lower] = { [name lower] = true } }, the names
---     they gave an entry, by the main name it had then
---   reader_named = { [main name lower] = true }, the entries they renamed }
--- @return table data The X-Ray in its stored shape
--- @return table notes What the program had to decide, "kind:detail" (the
---   detail names entries: never logged, count the kinds with countNotes)
function XrayUpdate.merge(step, delta, reader)
    local XrayParser = parser()
    reader = type(reader) == "table" and reader or {}
    local X, opts, asked = step.X, step.opts, step.asked
    local data, at = X.data, opts.at
    local lists, events_key = listsOf(data, opts.categories)
    local allowed = {}
    for _idx, key in ipairs(lists) do allowed[key] = true end
    local notes = {}
    local function note(kind, detail) notes[#notes + 1] = detail and kind .. ":" .. tostring(detail) or kind end
    local never = neverTest(data, reader.never_pairs or opts.never_pairs)
    local reader_named = type(reader.reader_named) == "table" and reader.reader_named or {}
    local owners = XrayParser.ownersOf(data, reader.reader_names)
    local function readerGave(E, name)
        for _idx, kept_as in ipairs(owners[E.item] or {}) do
            if reader.reader_names[kept_as][name:lower()] then return true end
        end
        return false
    end

    -- The status (of the other type's name, it is this one's)
    if opts.status ~= "off" then
        local wrote = false
        local own, other = STATUS_KEYS[1], STATUS_KEYS[2]
        if typeOf(data) == "nonfiction" then own, other = other, own end
        if delta[own] == nil then delta[own], delta[other] = delta[other], nil end
        for _idx, key in ipairs(STATUS_KEYS) do
            if type(delta[key]) == "table" and next(delta[key]) ~= nil then
                data[key] = delta[key]
                wrote = true
            end
        end
        if not wrote then note("no_status") end
    end

    -- Events: appended, one with the words of one on record left out
    local new = type(delta.new) == "table" and delta.new or {}
    local known_events
    local new_events = {}
    local function addEvents(got)
        for _idx, ev in ipairs(list(got)) do
            if type(ev) == "table" and type(ev.event) == "string" and ev.event ~= "" then
                if not events_key then
                    note("category_not_tracked", "events")
                    return
                end
                if type(data[events_key]) ~= "table" then data[events_key] = {} end
                if not known_events then
                    known_events = {}
                    for _j, old in ipairs(data[events_key]) do
                        if type(old) == "table" then known_events[XrayEntry.fold(old.event)] = true end
                    end
                end
                local key = XrayEntry.fold(ev.event)
                if known_events[key] then
                    note("event_on_record")
                else
                    known_events[key] = true
                    ev.id = nil
                    data[events_key][#data[events_key] + 1] = ev
                    new_events[#new_events + 1] = ev
                end
            end
        end
    end
    for _idx, key in ipairs(EVENT_KEYS) do
        addEvents(delta[key])
        addEvents(new[key])
    end

    -- A number is a listed entry's id, or the one this answer gave an entry
    -- of its own, or nobody's; it is never looked up among the ids the
    -- program hands to the new entries. (`doubled`: a listed entry's id that
    -- the answer gave a new one as well)
    local listed, mine, fresh, doubled = {}, {}, {}, {}
    for _idx, E in ipairs(X.entries) do listed[E.id] = true end
    local gone = {}
    local function refOf(ref)
        local n = asNumber(ref)
        if n then
            if listed[n] then
                while gone[n] do n = gone[n] end
                return X.by_id[n], "id"
            end
            if mine[n] then return mine[n].gone_to or mine[n], "own" end
            return nil, "unknown_id"
        end
        if type(ref) == "table" then ref = ref[1] end
        if type(ref) ~= "string" or trim(ref) == "" then return nil, "empty" end
        local own = fresh[XrayEntry.fold(ref)]
        if own then return own.gone_to or own, "new" end
        local E, why = XrayEntry.byName(X, ref)
        if E then return E, "name" end
        return nil, why
    end

    -- Whose sentence of who they are this answer writes
    local introduced = {}

    -- The names this answer gives to listed entries ("rename", below): what it
    -- sends as new under one of them is that listed entry once more
    local renamed = {}
    for _idx, r in ipairs(list(delta.rename)) do
        local E = type(r) == "table" and type(r.name) == "string" and refOf(r.id)
        if E then
            local key = kindOf(E.cat) .. "\0" .. XrayEntry.fold(trim(r.name))
            if renamed[key] == nil or renamed[key] == E then renamed[key] = E else renamed[key] = false end
        end
    end
    -- ... unless something says that the two are two: the reader, a tie between
    -- them (a daughter who has her mother's married name), the answer's "apart"
    local function saidTwo(E, item, own, ties, strings)
        local held = XrayEntry.tieOf(E, nil, XrayEntry.nameOf(item))
        if held and held.word or never(E, { item = item }) then return true end
        for _idx, ways in ipairs({ ties, strings }) do
            for _j, t in ipairs(ways) do
                local tie = type(t) == "string" and XrayEntry.readTie(X, t)
                if tie and tie.id == E.id then return true end
                for _k, ref in ipairs(type(t) == "table" and (type(t.of) == "table" and t.of or { t.of }) or {}) do
                    if refOf(ref) == E then return true end
                end
            end
        end
        for _idx, L in ipairs(own and list(delta.links) or {}) do
            local a, b = type(L) == "table" and asNumber(L.id), type(L) == "table" and asNumber(L.of)
            if a == own and refOf(b) == E or b == own and refOf(a) == E then return true end
        end
        for _idx, p in ipairs(own and list(delta.apart) or {}) do
            local mine_there, theirs_there = false, false
            for _j, ref in pairs(list(p)) do
                mine_there = mine_there or asNumber(ref) == own
                theirs_there = theirs_there or refOf(ref) == E
            end
            if mine_there and theirs_there then return true end
        end
        return false
    end

    -- New entries
    local later = {}     -- their ties, once every entry of the answer is there
    local at_start = {}
    for i, E in ipairs(X.entries) do at_start[i] = E end
    local function bearersOf(kind, key)
        local out = {}
        for _idx, E in ipairs(X.entries) do
            if kindOf(E.cat) == kind and XrayEntry.nameKeys(E) == key then out[#out + 1] = E end
        end
        return out
    end
    local function addNew(cat, item)
        if type(item) ~= "table" then return end
        if cat ~= "lexicon" and cat ~= "terminology" and item.name == nil and type(item.term) == "string" then
            item.name, item.term = item.term, nil
        end
        if XrayEntry.nameOf(item) == "" then return end
        local own, not_ref, maybe_ref = asNumber(item.id), item["not"], item.maybe
        local own_taken = own and listed[own] and own or nil
        if own and (listed[own] or mine[own]) then
            note("own_number_taken", own)
            own = nil
        end
        local ties, strings = list(item.ties), {}
        if #ties == 0 and (ties.of ~= nil or ties.is ~= nil) then ties = { ties } end
        if type(item.ties) == "string" then strings[1] = item.ties end
        for _j, s in ipairs(list(item.connections)) do strings[#strings + 1] = s end
        for _j, s in ipairs(list(item.references)) do strings[#strings + 1] = s end
        item.id, item["not"], item.maybe, item.ties, item.links = nil, nil, nil, nil, nil
        -- (the lines from related books are the program's own)
        item.connections, item.references, item.background = nil, nil, nil
        -- a name and nothing about it is no entry (as XrayParser.sanitizeEntries)
        local says = #ties > 0 or #strings > 0
        for _j, field in ipairs({ "identity", "description", "definition", "role", "significance", "importance",
            "details", "evidence" }) do
            says = says or XrayEntry.sentence(item[field]) ~= ""
        end
        if not says then
            note("entry_without_text", XrayEntry.nameOf(item))
            return
        end
        if unbracketScript(item) then note("script_form_out_of_name", item.name) end
        local name, kind = XrayEntry.nameOf(item), kindOf(cat)
        local key = XrayEntry.fold(name)
        local not_E = not_ref ~= nil and refOf(not_ref) or nil
        local maybe_E = maybe_ref ~= nil and refOf(maybe_ref) or nil
        -- who bears this very name already
        local twins = bearersOf(kind, key)
        local target, how, shares
        if #twins == 1 and twins[1] ~= not_E and twins[1] ~= maybe_E then
            target, how = twins[1], "new_but_listed"
        elseif #twins > 1 and not not_E then
            note("new_among_namesakes", name)
        elseif #twins == 0 then
            local E = renamed[kind .. "\0" .. key]
            if E and E ~= not_E and E ~= maybe_E and not saidTwo(E, item, own, ties, strings) then
                target, how = E, "new_is_renamed"
            end
        end
        -- a name the reader took from an entry, or gave it, is that entry's
        -- (what they set for two of one name says it of neither)
        if not target and #twins == 0 then
            local hits = {}
            for _j, E in ipairs(at_start) do
                if kindOf(E.cat) == kind and E ~= not_E and X.by_id[E.id] == E and readerGave(E, name) then
                    hits[#hits + 1] = E
                end
            end
            if #hits == 1 then target, how = hits[1], "readers_name" end
        end
        if not target then
            for _j, alias in ipairs(XrayEntry.aliasesOf(item)) do
                local hits = bearersOf(kind, XrayEntry.fold(alias))
                if #hits == 1 and hits[1] ~= not_E then
                    if kind == "terms" then
                        target, how = hits[1], "bridge"
                    else
                        -- two people can bear one first name: the new entry
                        -- stays its own, and the pair is asked about
                        shares = hits[1]
                    end
                    break
                end
            end
        end
        if target then
            -- Sent as new, and it is listed: its names are taken, its text
            -- only when it says something the entry does not
            local sent = {}
            sent.opening, sent.description = XrayEntry.settleOpening(XrayEntry.sentence(item.identity),
                XrayEntry.parts(item, cat).description)
            XrayEntry.setNames(X, target, nil, XrayEntry.unionNames(XrayEntry.aliasesOf(target.item),
                { name }, XrayEntry.aliasesOf(item)))
            local told = toldOf(sent)
            local news = newsIn(target, told)
            if news ~= "" then
                addLine(target, at, news)
            elseif told ~= "" then
                note("resent_text_dropped", name)
            end
            later[#later + 1] = { E = target, ties = ties, strings = strings }
            if not fresh[key] then fresh[key] = target end
            if own then mine[own] = target end
            if own_taken then doubled[own_taken] = target end
            note(how, name)
            return
        end
        if kind ~= "terms" and XrayEntry.sentence(item.identity) == "" then note("identity_missing", name) end
        for _j, E in ipairs(X.entries) do
            local _main, others = XrayEntry.nameKeys(E)
            if kindOf(E.cat) == kind and others[key] then
                note("new_shares_alias", name)
                break
            end
        end
        local E = XrayEntry.add(X, cat, item, at)
        introduced[E] = true
        XrayEntry.setNames(X, E, nil, XrayEntry.aliasesOf(item))
        if not_E then
            XrayEntry.setApart(X, E, not_E)
            note("not", name .. "~" .. not_E.id)
        elseif not_ref ~= nil and asNumber(not_ref) then
            note("not_unknown", name)
        end
        if maybe_E and maybe_E ~= not_E then
            X.pairs[XrayEntry.pairKey(E.id, maybe_E.id)] = 0
            note("maybe", name)
        elseif shares and not not_E then
            X.pairs[XrayEntry.pairKey(E.id, shares.id)] = 0
            note("alias_is_listed_name", name)
        end
        later[#later + 1] = { E = E, ties = ties, strings = strings, is_new = true }
        if not fresh[key] then fresh[key] = E end
        if own then mine[own] = E end
        if own_taken then doubled[own_taken] = E end
    end
    for _idx, cat in ipairs(XrayEntry.ORDER) do
        for _j, source in ipairs({ new, delta }) do
            if type(source[cat]) == "table" and #source[cat] > 0 then
                local own_cat = allowed[cat] and cat or allowed[SIBLINGS[cat]] and SIBLINGS[cat] or nil
                if source == delta then note("category_outside_new", cat) end
                if not own_cat then
                    note("category_not_tracked", cat)
                else
                    for _k, item in ipairs(source[cat]) do addNew(own_cat, item) end
                end
            end
        end
    end

    -- Ties. A string names an entry, or is its number
    local function readString(s)
        local tie = XrayEntry.readTie(X, s, nil)
        local numbered = not (tie and tie.id) and asNumber(s) and refOf(s)
        if not numbered then return tie, tie and tie.id and X.by_id[tie.id] end
        return XrayEntry.readTie(X, s:gsub("^%s*%[?#?%d+%]?%s*", ""), numbered.id) or {}, numbered
    end
    local function tieString(E, s)
        if type(s) ~= "string" or oneLine(s) == "" then return end
        local tie, other = readString(s)
        if other ~= E then XrayEntry.addTie(E, nil, other, tie.word, tie.name) end
    end
    local function tieBetween(E, is, ref, who_is, kind, beside)
        if type(ref) == "table" and #ref > 1 then
            for _idx, one in ipairs(ref) do tieBetween(E, is, one, who_is, kind, beside) end
            return
        end
        local other, why = refOf(ref)
        if other and kind == "tie" and doubled[asNumber(ref)] then
            note("tie_to_doubled_number")
        elseif other then
            if not XrayEntry.addTie(E, is, other, who_is, nil, beside) then note("link_to_itself") end
        elseif type(ref) == "string" and not asNumber(ref) and oneLine(ref) ~= "" then
            note("link_end_without_entry")
            XrayEntry.addTie(E, is, nil, who_is, ref, beside)
        else
            note(kind .. "_" .. tostring(why))
        end
    end
    for _idx, one in ipairs(later) do
        for _j, s in ipairs(one.strings) do tieString(one.E, s) end
        for _j, t in ipairs(one.ties) do
            if type(t) == "table" then
                tieBetween(one.E, t.is, t.of, t.who_is, "tie", one.is_new)
            else
                tieString(one.E, t)
            end
        end
    end

    -- An event names its people: a number there is its entry's name
    for _idx, ev in ipairs(new_events) do
        for _j, field in ipairs({ "characters", "references" }) do
            for k, s in ipairs(list(ev[field])) do
                local _tie, other = readString(s)
                if other and asNumber(s) then ev[field][k] = XrayEntry.nameOf(other.item) end
            end
        end
    end

    -- News of listed entries
    local with_news, has_news = list(delta.changed), {}
    for _idx, d in ipairs(list(delta.developments)) do
        if type(d) == "table" and type(d.now) == "string" and #oneLine(d.now) >= 8 then
            local ref = d.id
            if ref == nil then ref = d.name end
            local E, how = refOf(ref)
            local twin = doubled[asNumber(ref)]
            if twin and twin ~= E then
                local names = namedIn(d.now)
                if names(twin) and not names(E) then E = twin end
            end
            if E then
                if how ~= "id" then note("development_by_" .. how) end
                addLine(E, at, d.now)
                has_news[E] = true
            else
                note("development_" .. how)
            end
        end
    end

    -- Who an entry is, said again, or for the first time: then it stands
    -- before the text, of which nothing goes, unless that begins with it
    local missing = {}
    for _idx, id in ipairs(list(asked.openings)) do missing[id] = true end
    local said_again = {}
    for _idx, d in ipairs(list(delta.identity)) do said_again[#said_again + 1] = d end
    -- Who somebody is changes by what happens to them: taken for whoever has news in this answer
    for _idx, d in ipairs(with_news) do
        local E = type(d) == "table" and refOf(d.id)
        if E and has_news[E] then
            said_again[#said_again + 1] = d
        elseif E then
            note("changed_without_news", XrayEntry.nameOf(E.item))
        end
    end
    for _idx, d in ipairs(said_again) do
        if type(d) == "table" and type(d.identity) ~= "string" and oneLine(d.role) ~= "" then
            local E = refOf(d.id)
            if E then settleRole(X, E, d.role); E.at = -1 end
        elseif type(d) == "table" and type(d.identity) == "string" then
            local E, how = refOf(d.id)
            local first = E and missing[E.id] and E.opening == ""
            if not E then
                note("identity_" .. how)
            elseif #XrayEntry.sentence(d.identity) < SHORT_SENTENCE then
                note("identity_refused_short", XrayEntry.nameOf(E.item))
            elseif first and beginsSo(E, d.identity) then
                XrayEntry.takeOpening(E)
                note("opening_stands", XrayEntry.nameOf(E.item))
            else
                if first then
                    E.opening, E.description = XrayEntry.settleOpening(d.identity, E.description)
                else
                    XrayEntry.setOpening(E, d.identity)
                    if settleRole(X, E, d.role) then note("role_gone", XrayEntry.nameOf(E.item)) end
                end
                introduced[E] = true
                note(first and "opening" or "identity", XrayEntry.nameOf(E.item))
            end
        end
    end

    -- Texts the program asked for
    local may = {}
    for _idx, id in ipairs(list(asked.describe)) do may[id] = true end
    for _idx, d in ipairs(list(delta.describe)) do
        if type(d) == "table" and type(d.description) == "string" then
            local E, how = refOf(d.id)
            local text = trim(d.description)
            if not E then
                note("describe_" .. how)
            elseif not may[E.id] then
                note("describe_unasked", XrayEntry.nameOf(E.item))
            elseif #text < SHORT_TEXT or (#E.description >= 200 and #text * 4 < #E.description) then
                note("describe_refused_short", XrayEntry.nameOf(E.item))
            else
                local opening, again, other = E.opening, XrayEntry.sentence(d.identity), false
                if again ~= "" and XrayEntry.fold(again) ~= XrayEntry.fold(opening) then
                    if #again < SHORT_SENTENCE and opening ~= "" then
                        note("identity_refused_short", XrayEntry.nameOf(E.item))
                    else
                        other = opening ~= ""
                        opening = again
                        introduced[E] = true
                        note("identity_with_description", XrayEntry.nameOf(E.item))
                    end
                end
                E.opening, E.description = XrayEntry.settleOpening(opening, text)
                if (other or oneLine(d.role) ~= "") and settleRole(X, E, d.role) then note("role_gone", XrayEntry.nameOf(E.item)) end
                E.at, E.lines = at, {}
                note("described", XrayEntry.nameOf(E.item))
            end
        end
    end

    -- Which entries are one, and which are two (three ids: every two of them).
    -- After the texts: what the one that goes was, its new lines with it,
    -- comes along as lines under whatever the other's text says by now
    local function pairsOf(said)
        local out = {}
        for _idx, p in ipairs(list(said)) do
            p = list(p)
            local ids = #p > 0 and p or { p.a, p.b }
            for i = 1, math.max(1, #ids - 1) do
                for j = i + 1, math.max(2, #ids) do
                    local a, b = ids[i], ids[j]
                    out[#out + 1] = { a ~= nil and a or false, b ~= nil and b or false }
                end
            end
        end
        return out
    end
    local is_new = {}
    for _idx, E in ipairs(X.entries) do is_new[E] = not listed[E.id] end
    for _idx, p in ipairs(pairsOf(delta.same)) do
        local A, B = refOf(p[1]), refOf(p[2])
        if A and A == B then -- luacheck: ignore 542
            -- (joined by the pair before)
        elseif not A or not B then
            note("same_unresolved")
        elseif kindOf(A.cat) ~= kindOf(B.cat) then
            note("same_refused_kind")
        elseif XrayEntry.isApart(X, A, B) or never(A, B) then
            note("same_refused_apart")
        elseif XrayEntry.tied(A, B) then
            -- who is tied to somebody is not that somebody
            note("same_refused_tied")
        else
            if is_new[A] and not is_new[B] then A, B = B, A end
            -- an entry the reader named keeps its place
            if reader_named[XrayEntry.nameOf(B.item):lower()] and not reader_named[XrayEntry.nameOf(A.item):lower()] then
                A, B = B, A
            end
            note("same", XrayEntry.nameOf(A.item) .. "<-" .. XrayEntry.nameOf(B.item))
            join(X, A, B, at)
            gone[B.id], B.gone_to = A.id, A
        end
    end
    for _idx, p in ipairs(pairsOf(delta.apart)) do
        local A, B = refOf(p[1]), refOf(p[2])
        if not A or not B or A == B then
            note("apart_unresolved")
        else
            XrayEntry.setApart(X, A, B)
            note("apart", A.id .. "~" .. B.id)
        end
    end

    -- Names
    for _idx, r in ipairs(list(delta.rename)) do
        if type(r) == "table" and type(r.name) == "string" and trim(r.name) ~= "" then
            local E, how = refOf(r.id)
            local wanted = trim(r.name)
            if not E then
                note("rename_" .. how)
            else
                local old, key = XrayEntry.nameOf(E.item), XrayEntry.fold(wanted)
                local taken = false
                for _j, other in ipairs(bearersOf(kindOf(E.cat), key)) do taken = taken or other ~= E end
                if key == XrayEntry.nameKeys(E) then -- luacheck: ignore 542
                    -- it is its name already
                elseif reader_named[old:lower()] then
                    -- the reader's name stands; the book's becomes another one
                    XrayEntry.setNames(X, E, nil, XrayEntry.unionNames(XrayEntry.aliasesOf(E.item), { wanted }))
                    note("rename_refused_reader", old)
                elseif taken then
                    note("rename_refused_taken", old)
                else
                    XrayEntry.setNames(X, E, wanted, XrayEntry.unionNames({ old }, XrayEntry.aliasesOf(E.item)))
                    note("rename", old .. "->" .. wanted)
                end
            end
        end
    end
    for _idx, d in ipairs(list(delta.add)) do
        if type(d) == "table" then
            local ref = d.id
            if ref == nil then ref = d.name end
            local E, how = refOf(ref)
            if not E then
                note("add_" .. how)
            else
                local names = type(d.aliases) == "string" and { d.aliases } or list(d.aliases)
                XrayEntry.setNames(X, E, nil, XrayEntry.unionNames(XrayEntry.aliasesOf(E.item), names))
                for _j, s in ipairs(list(d.references)) do tieString(E, s) end
                for _j, s in ipairs(list(d.connections)) do tieString(E, s) end
            end
        end
    end

    -- Ties between listed entries
    for _idx, L in ipairs(list(delta.links)) do
        if type(L) == "table" then
            local E, how = refOf(L.id)
            if E then
                tieBetween(E, L.is, L.of, L.who_is, "link")
            else
                note("link_" .. how)
            end
        end
    end

    -- A tie to a name goes to the entry that has come to bear it
    for _idx, E in ipairs(X.entries) do
        for i = #E.ties, 1, -1 do
            local tie = E.ties[i]
            local other = not tie.id and XrayEntry.byName(X, tie.name)
            if other then
                local held = XrayEntry.tieOf(E, other.id)
                if held then
                    -- (the entry's own word is the newer one)
                    if not held.word then held.word, held.raw = tie.word, nil end
                    table.remove(E.ties, i)
                elseif other == E then
                    table.remove(E.ties, i)
                else
                    E.ties[i] = { id = other.id, word = tie.word }
                end
            end
        end
    end

    -- How often each pair has been asked about
    for _idx, p in ipairs(list(asked.pairs)) do
        local a, b = p[1], p[2]
        while gone[a] do a = gone[a] end
        while gone[b] do b = gone[b] end
        if a ~= b and X.by_id[a] and X.by_id[b] then
            local key = XrayEntry.pairKey(a, b)
            if X.pairs[key] ~= "apart" then X.pairs[key] = (tonumber(X.pairs[key]) or 0) + 1 end
        end
    end
    if not data.type then data.type = XrayParser.isFiction(data) and "fiction" or "nonfiction" end
    local out = XrayEntry.close(X)
    local named = tieNamed(X, introduced)
    if named > 0 then
        note("ties_from_identity", named)
        out = XrayEntry.close(X)
    end
    return out, notes
end

--- Turn an X-Ray into one that is updated this way (XrayEntry.begin), with the
--- ties its opening sentences say, as after every update: a model's first one,
--- or one from before there was this way, of which no text and no name changes.
--- @param data table Parsed X-Ray (changed in place)
--- @param at number The position it reaches, in whole percents
--- @param first boolean|nil a model's first one: a name in another script that
---   it wrote behind a main name joins the other names, as a new entry's does
--- @return table data
function XrayUpdate.begin(data, at, first)
    local X, all = XrayEntry.open(XrayEntry.begin(data, at)), {}
    local renamed = false
    for _idx, E in ipairs(X.entries) do
        all[E] = true
        -- (only now: the ties, read above, name it as the answer wrote it)
        if first and unbracketScript(E.item) then
            XrayEntry.setNames(X, E, nil, XrayEntry.aliasesOf(E.item))
            renamed = true
        end
    end
    if tieNamed(X, all) > 0 or renamed then XrayEntry.close(X) end
    return data
end

--- The merge's notes as counts by kind, for the log (no name in it).
function XrayUpdate.countNotes(notes)
    local count, order = {}, {}
    for _idx, n in ipairs(notes) do
        local kind = n:match("^[^:]+")
        if not count[kind] then order[#order + 1] = kind end
        count[kind] = (count[kind] or 0) + 1
    end
    table.sort(order)
    local out = {}
    for i, kind in ipairs(order) do out[i] = kind .. " " .. count[kind] end
    return table.concat(out, ", ")
end

return XrayUpdate
