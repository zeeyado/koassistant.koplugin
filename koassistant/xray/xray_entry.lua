--[[--
How an X-Ray that is updated entry by entry is stored (B1004). Pure.

What a reader sees of an entry stays ONE text in the field it always was in
(`description`, a term's `definition`): the opening sentence (who or what this
is), the description after it, and under them each later piece of news as a
paragraph of its own ("45%: ..."). Its ties stay strings, "Name (what that one
is to this entry)". So every page, list, search, export and request reads such
an X-Ray as any other, and so does an older version of the plugin.

What the update needs beside that is private, small, and never shown or sent:

- in each entry `_e`, one string "id;n;i;t;at;lines;ties": the entry's id, the
  bytes of its whole text, of its opening sentence and of what stands before
  its dated lines, the position the description was written at (whole
  percents; -1 = to be written again), the lines' positions, and for each tie
  the id of the entry it names (0 = nobody's);
- at the top `__entries` = { v, next = the next free id, line = who got the
  ids, pairs = { ["3-9"] = "apart" (they are two), or how often the two were put
  to the model } }.

The ids are given out once and kept by every later version, but not everywhere
the same id is the same entry: an X-Ray built anew counts from the start, and an
update made from an earlier version gives the next ids to others. `line` says how
far two versions go together: a stamp for every time ids were given out, "<a sum
of who got them>.<the next free id>" (numberIn).

WHAT IS VISIBLE WINS. A text that no longer fits its private part (a merge of
duplicates, an edit, an older version of the plugin wrote it) is the
description, whole, and a tie's id counts only while the string names that
entry. So whatever else writes an entry needs to know nothing of this file.

`open` hands the X-Ray out in pieces (xray_update.lua works on those), `close`
puts the pieces back into the shape above.
]]

local XrayEntry = {}

XrayEntry.KEY = "_e"
XrayEntry.TOP = "__entries"
XrayEntry.VERSION = 1

--- The lists of named entries, in the order every request names them.
XrayEntry.ORDER = { "characters", "key_figures", "locations", "themes", "core_concepts",
    "arguments", "lexicon", "terminology" }

local PEOPLE = { characters = true, key_figures = true }
local TERMS = { lexicon = true, terminology = true }

-- The parser holds the text rules (folding, sentence ends); it requires this
-- file at its top, so it is asked for at the call
local function parser() return require("koassistant.xray.xray_parser") end

local function trim(s) return (s:match("^%s*(.-)%s*$")) end

--- One line of text: every run of white space a space, none at the ends.
local function oneLine(s)
    if type(s) ~= "string" then return "" end
    return trim((s:gsub("%s+", " ")))
end
XrayEntry.oneLine = oneLine

--- A name as it is compared: without regard to capitals, spacing, typeset
--- apostrophes, invisible characters and Arabic marks.
function XrayEntry.fold(s)
    if type(s) ~= "string" then return "" end
    return trim(parser().matchNormalize(s))
end

function XrayEntry.isPeople(cat) return PEOPLE[cat] == true end
function XrayEntry.isTerms(cat) return TERMS[cat] == true end

--- Was this X-Ray begun as one that is updated entry by entry?
function XrayEntry.isByEntry(data)
    return type(data) == "table" and type(data[XrayEntry.TOP]) == "table"
end

--- Who got this X-Ray's ids (nil: it has none).
function XrayEntry.lineOf(data)
    local line = XrayEntry.isByEntry(data) and data[XrayEntry.TOP].line
    return type(line) == "string" and line or nil
end

--- What an entry's id says in another X-Ray of the book.
--- @param id number|nil
--- @param line string|nil lineOf the X-Ray that holds the entry
--- @param other string|nil lineOf the other one
--- @return string|nil "same": it is that entry's there too, and when nobody has
---   it there, the entry was made one with another since; "later": that one is
---   an earlier version, from before the entry; nil: it says nothing there
function XrayEntry.numberIn(id, line, other)
    if not (id and line and other) then return nil end
    local below = 1 -- the ids below this one are the same entries in both
    local mine, theirs = line:gmatch("%S+"), other:gmatch("%S+")
    while true do
        local a, b = mine(), theirs()
        if a ~= b or not b then
            return id < below and "same" or not b and "later" or nil
        end
        below = tonumber(b:match("%.(%d+)$")) or below
    end
end

--- An entry's main name ("" when it has none).
function XrayEntry.nameOf(item)
    if type(item) ~= "table" then return "" end
    local v = item.name
    if type(v) ~= "string" or v == "" then v = item.term end
    return type(v) == "string" and trim(v) or ""
end

--- The field that holds the entry's text.
local function textField(item, cat)
    if type(item.description) == "string" then return "description" end
    if type(item.definition) == "string" then return "definition" end
    return TERMS[cat] and "definition" or "description"
end

--- The field that holds its ties.
local function tieField(cat)
    return PEOPLE[cat] and "connections" or "references"
end

-- ── Sentences ─────────────────────────────────────────────────────────────

local CLOSING_MARKS = { '"', "'", ")", "]", "\226\128\157", "\226\128\153", "\194\187",
    "\227\128\141", "\227\128\143", "\239\188\137", "\227\128\145" }          -- ” ’ » 」 』 ） 】
local STOPS = { ".", "!", "?", "\226\128\166", "\227\128\130", "\239\188\129", "\239\188\159",
    "\239\188\142", "\216\159", "\219\148", "\224\165\164", "\224\165\165", "\225\141\162", "\214\137" }
    -- … 。 ！ ？ ． ؟ ۔ । ॥ ። ։

local function endsWithOne(s, marks)
    for _idx, m in ipairs(marks) do
        if #s >= #m and s:sub(-#m) == m then return m end
    end
    return nil
end

local function startsWithOne(s, marks)
    for _idx, m in ipairs(marks) do
        if s:sub(1, #m) == m then return m end
    end
    return nil
end

--- The code point of the last character (nil for an empty string).
local function lastCodepoint(s)
    local i = #s
    while i > 0 and s:byte(i) >= 0x80 and s:byte(i) < 0xC0 do i = i - 1 end
    if i < 1 then return nil end
    local b = s:byte(i)
    if b < 0x80 then return b end
    local b2, b3 = s:byte(i + 1), s:byte(i + 2)
    -- (of the rare ones above U+FFFF the block is enough)
    if b >= 0xF0 then return (b - 0xF0) * 0x40000 + ((b2 or 0x80) - 0x80) * 0x1000 end
    if b >= 0xE0 then return (b - 0xE0) * 4096 + ((b2 or 0x80) - 0x80) * 64 + ((b3 or 0x80) - 0x80) end
    return (b - 0xC0) * 64 + ((b2 or 0x80) - 0x80)
end

-- Chinese and Japanese: a full-width stop, and no space after it
local function isWideScript(cp)
    return cp ~= nil and ((cp >= 0x3000 and cp <= 0x9FFF) or (cp >= 0xF900 and cp <= 0xFAFF)
        or (cp >= 0xFF00 and cp <= 0xFFEF) or (cp >= 0x20000 and cp < 0x40000))
end
-- Scripts that end no sentence with a mark (Thai, Lao, Khmer, Myanmar, Tibetan)
local function hasNoStop(cp)
    return cp ~= nil and ((cp >= 0x0E00 and cp <= 0x0FFF) or (cp >= 0x1000 and cp <= 0x109F)
        or (cp >= 0x1780 and cp <= 0x17FF))
end

--- The sentence without its stop, and its stop with any closing quote.
local function splitStop(s)
    local body = s
    while true do
        local m = endsWithOne(body, CLOSING_MARKS)
        if not m then break end
        body = body:sub(1, -#m - 1)
    end
    if not endsWithOne(body, STOPS) then return s, "" end
    local bare = body
    while true do
        local m = endsWithOne(bare, STOPS)
        if not m then break end
        bare = bare:sub(1, -#m - 1)
    end
    if bare == "" then return s, "" end
    return bare, s:sub(#bare + 1)
end

--- A sentence with a stop at its end, whatever the model left out.
local function withStop(s)
    if s == "" then return s end
    local _bare, stop = splitStop(s)
    if stop ~= "" then return s end
    local cp = lastCodepoint(s)
    if hasNoStop(cp) then return s end
    return s .. (isWideScript(cp) and "\227\128\130" or ".")
end
XrayEntry.withStop = withStop

--- What stands between a sentence and the one that follows it.
local function jointAfter(sentence)
    return isWideScript(lastCodepoint(sentence)) and "" or " "
end

--- Two pieces of running text as one.
local function follow(a, b)
    if a == "" or b == "" then return a .. b end
    return a .. jointAfter(a) .. b
end
XrayEntry.follow = follow

-- What a model writes where it has nothing to say
local SAYS_NOTHING = { placeholder = true, ["n/a"] = true, na = true, none = true, null = true, ["nil"] = true,
    unknown = true, tbd = true, identity = true, same = true }

--- A model's sentence of who or what an entry is, in one line: "" when it
--- says nothing ("placeholder", "-").
function XrayEntry.sentence(s)
    s = oneLine(s)
    local bare = s:gsub("^%p+", ""):gsub("%p+$", ""):lower()
    if bare == "" or SAYS_NOTHING[bare] then return "" end
    return s
end

--- An opening sentence and the description after it: a description that begins
--- with the very sentence loses it.
--- @return string opening, string description
function XrayEntry.settleOpening(opening, description)
    opening = withStop(oneLine(opening))
    description = type(description) == "string" and trim(description) or ""
    if opening == "" or description == "" then return opening, description end
    local bare = splitStop(opening)
    if description:sub(1, #bare):lower() ~= bare:lower() then return opening, description end
    local rest = description:sub(#bare + 1)
    if rest == "" then return opening, "" end
    local ended = false
    -- (its stop, with a second one or a closing quote)
    while true do
        local mark = startsWithOne(rest, STOPS) or ended and startsWithOne(rest, CLOSING_MARKS)
        if not mark then break end
        ended = true
        rest = rest:sub(#mark + 1)
    end
    -- (a longer sentence that begins the same way says more: both stay)
    if not ended then return opening, description end
    return opening, trim(rest)
end

--- Who an opened entry is, said again because it was wrong. A text without an
--- opening of its own (its first sentence is what the request shows for one)
--- loses that sentence to the new one.
function XrayEntry.setOpening(E, sentence)
    local description = E.description
    if E.opening == "" then
        local cut = parser().sentenceEnd(description)
        description = cut and description:sub(cut + 1) or ""
    end
    E.opening, E.description = XrayEntry.settleOpening(sentence, description)
end

--- What stands first in a text without an opening sentence says who the entry
--- is: that is its opening from here on. A reader sees the same text.
function XrayEntry.takeOpening(E)
    if E.opening ~= "" then return end
    local cut = parser().sentenceEnd(E.description)
    E.opening, E.description = XrayEntry.settleOpening(cut and E.description:sub(1, cut) or E.description,
        cut and E.description:sub(cut + 1) or "")
end

--- The words of a text that carry its content: of four letters and more, and
--- of a script written without spaces every pair of characters.
--- @return table set, number how many
function XrayEntry.words(s)
    local XrayParser = parser()
    local out, n = {}, 0
    local function add(w)
        if not out[w] then
            out[w] = true
            n = n + 1
        end
    end
    for token in XrayParser.matchNormalize(s):gmatch("[%w\128-\255']+") do
        if XrayParser._skipBoundaryCheck(token) and not XrayParser.containsArabic(token) then
            local last
            for ch in token:gmatch("[\194-\244][\128-\191]*") do
                if last then add(last .. ch) end
                last = ch
            end
        else
            local _s, chars = token:gsub("[^\128-\191]", "")
            if chars >= 4 then add(token) end
        end
    end
    return out, n
end

--- Does a text say this? True when this share of its words that carry content
--- stands in the text (words alone: a text that denies a thing says it too).
function XrayEntry.says(text, what, share)
    local have = XrayEntry.words(text)
    local said, n = XrayEntry.words(what)
    local there = 0
    for w in pairs(said) do
        if have[w] then there = there + 1 end
    end
    return n > 0 and there >= share * n
end

--- A sentence says nothing new when at least this share of its words that
--- carry content stood in the text before.
XrayEntry.SAID_BEFORE = 0.6

--- The sentences of a text that say something the text before it did not (a
--- description written again says the old news in other words, and the newest
--- for the first time).
--- @param text string
--- @param before string the entry's whole text in the version before
--- @param names table the entry's own names: they are said in every text, so
---   they count for nothing ("X is the king" is news)
--- @return table sentences
function XrayEntry.newSentences(text, before, names)
    local out = {}
    local rest, was = oneLine(text), oneLine(before)
    local have, own = XrayEntry.words(was), XrayEntry.words(table.concat(names, " "))
    while rest ~= "" do
        local cut = parser().sentenceEnd(rest)
        local sentence = trim(cut and rest:sub(1, cut) or rest)
        rest = cut and trim(rest:sub(cut + 1)) or ""
        local n, there = 0, 0
        for w in pairs((XrayEntry.words(sentence))) do
            if not own[w] then
                n = n + 1
                if have[w] then there = there + 1 end
            end
        end
        if (n == 0 or there < XrayEntry.SAID_BEFORE * n) and not was:find(sentence, 1, true) then
            out[#out + 1] = sentence
        end
    end
    return out
end

-- ── An entry's text and its pieces ────────────────────────────────────────

local function lineHead(at, first)
    return (first and "" or "\n\n") .. at .. "%: "
end

--- The text a reader sees, from its pieces.
--- @return string text, number i (bytes of the opening), number t (bytes before the lines)
local function compose(opening, description, lines)
    local body = follow(opening, description)
    local parts, t = { body }, #body
    for k, line in ipairs(lines) do
        parts[#parts + 1] = lineHead(line.at, k == 1 and t == 0) .. line.text
    end
    return table.concat(parts), #opening, t
end

local function numbers(s)
    local out = {}
    for n in s:gmatch("%d+") do out[#out + 1] = tonumber(n) end
    return out
end

local function readPrivate(item)
    local raw = item[XrayEntry.KEY]
    if type(raw) ~= "string" then return nil end
    local id, n, i, t, at, lines, ties = raw:match("^(%d+);(%d+);(%d+);(%d+);(%-?%d+);([%d,]*);([%d,]*)$")
    if not id then return nil end
    return { id = tonumber(id), n = tonumber(n), i = tonumber(i), t = tonumber(t),
        at = tonumber(at), lines = numbers(lines), ties = numbers(ties) }
end

local function writePrivate(item, p)
    item[XrayEntry.KEY] = table.concat({ p.id, p.n, p.i, p.t, p.at, table.concat(p.lines, ","),
        table.concat(p.ties, ",") }, ";")
end

--- The pieces of an entry's text, as they stand in it.
--- @param item table The entry
--- @param cat string|nil Its category key
--- @return table { id, at, opening, description, lines = { { at, text } },
---   before = the text up to those lines, ties = the ids beside its tie
---   strings, fits = false when the text is not the one the private part
---   describes (then it is the description, whole) }
function XrayEntry.parts(item, cat)
    local text = type(item) == "table" and item[textField(item, cat)] or ""
    if type(text) ~= "string" then text = "" end
    local p = type(item) == "table" and readPrivate(item) or nil
    local whole = { id = p and p.id, at = p and p.at or 0, ties = p and p.ties or {},
        opening = "", description = trim(text), lines = {}, fits = false }
    if not p or p.n ~= #text or p.i > p.t or p.t > p.n then return whole end
    local opening, description = text:sub(1, p.i), text:sub(p.i + 1, p.t)
    -- (another text of the very same length: its first p.i bytes end anywhere)
    if withStop(opening) ~= opening then return whole end
    if opening ~= "" and description ~= "" then
        local joint = jointAfter(opening)
        if description:sub(1, #joint) ~= joint then return whole end
        description = description:sub(#joint + 1)
    end
    local lines, pos = {}, p.t + 1
    for k, at in ipairs(p.lines) do
        local head = lineHead(at, k == 1 and p.t == 0)
        if text:sub(pos, pos + #head - 1) ~= head then return whole end
        local stop = text:find("\n\n", pos + #head, true)
        lines[k] = { at = at, text = text:sub(pos + #head, stop and stop - 1 or #text) }
        pos = stop or #text + 1
    end
    if pos <= #text then return whole end
    return { id = p.id, at = p.at, ties = p.ties, opening = opening, description = description,
        before = text:sub(1, p.t), lines = lines, fits = true }
end

--- The entry's text as running prose, without the positions of its later
--- lines: what is said of it in another book, where this book's percents mean
--- nothing.
function XrayEntry.plainText(item, cat)
    local p = XrayEntry.parts(item, cat)
    if #p.lines == 0 then return type(item) == "table" and item[textField(item, cat)] or nil end
    local text = follow(p.opening, p.description)
    for _idx, line in ipairs(p.lines) do text = follow(text, line.text) end
    return text
end

--- Which of several entries (of one name) another version of an entry is of:
--- the one whose text shares the most words with it, the first of equals.
--- @param items table Their list
--- @param places table Where they stand in it
--- @param item table The other version
--- @return number place
function XrayEntry.nearest(items, places, item)
    if #places < 2 then return places[1] end
    local function textOf(it) return type(it.description) == "string" and it.description or it.definition or "" end
    local said = XrayEntry.words(textOf(item))
    local best, most = places[1], -1
    for _idx, place in ipairs(places) do
        local shared = 0
        for w in pairs(XrayEntry.words(textOf(items[place]))) do
            if said[w] then shared = shared + 1 end
        end
        if shared > most then best, most = place, shared end
    end
    return best
end

-- ── Names ─────────────────────────────────────────────────────────────────

--- A name without a note in brackets after it.
function XrayEntry.bare(name)
    if type(name) ~= "string" then return "" end
    local out = trim((name:gsub("%s*%([^()]*%)", "")))
    return out ~= "" and out or trim(name)
end

local function aliasesOf(item)
    local out = {}
    local function take(list)
        for _idx, a in ipairs(type(list) == "table" and list or {}) do
            if type(a) == "string" and trim(a) ~= "" then out[#out + 1] = trim(a) end
        end
    end
    take(item.aliases)
    -- (in a view, the ones the reader set to not matched: XrayParser.overlayEntry)
    take(item._aside)
    return out
end
XrayEntry.aliasesOf = aliasesOf

--- Names in their first spelling, each once.
function XrayEntry.unionNames(...)
    local out, seen = {}, {}
    for i = 1, select("#", ...) do
        local list = select(i, ...)
        for _idx, n in ipairs(type(list) == "table" and list or {}) do
            local key = XrayEntry.fold(n)
            if key ~= "" and not seen[key] then
                seen[key] = true
                out[#out + 1] = trim(n)
            end
        end
    end
    return out
end

--- An opened entry's names, folded: the main one, and the set of the others.
--- Kept until setNames changes them.
local function nameKeys(E)
    if not E.name_key then
        E.name_key = XrayEntry.fold(XrayEntry.nameOf(E.item))
        E.alias_keys = {}
        for _idx, a in ipairs(aliasesOf(E.item)) do E.alias_keys[XrayEntry.fold(a)] = true end
    end
    return E.name_key, E.alias_keys
end
XrayEntry.nameKeys = nameKeys

--- Its names as they are written, the longest first.
local function namesByLength(E)
    if not E.by_length then
        local names = aliasesOf(E.item)
        names[#names + 1] = XrayEntry.nameOf(E.item)
        table.sort(names, function(a, b) return #a > #b end)
        E.by_length = names
    end
    return E.by_length
end

--- Give an opened entry these names (the main one is never among the others).
function XrayEntry.setNames(X, E, main, others)
    local item = E.item
    if type(main) == "string" and trim(main) ~= "" then
        if item.name == nil and item.term ~= nil then item.term = trim(main) else item.name = trim(main) end
    end
    local key, kept = XrayEntry.fold(XrayEntry.nameOf(item)), {}
    for _idx, a in ipairs(XrayEntry.unionNames(others)) do
        if XrayEntry.fold(a) ~= key then kept[#kept + 1] = a end
    end
    -- an empty list stays one (the shape every entry of a build has)
    item.aliases = (#kept > 0 or item.aliases ~= nil) and kept or nil
    E.name_key, E.alias_keys, E.by_length = nil, nil, nil
    X.index = nil
end

-- ── Ties ──────────────────────────────────────────────────────────────────

--- A tie's word: short text for the brackets after a name.
function XrayEntry.cleanWord(w)
    if type(w) ~= "string" then return nil end
    w = oneLine(w)
    local depth, ok = 0, true
    for c in w:gmatch("[()]") do
        depth = depth + (c == "(" and 1 or -1)
        if depth < 0 then ok = false end
    end
    if not ok or depth ~= 0 then w = oneLine((w:gsub("[()]", " "))) end
    return w ~= "" and w or nil
end

--- The readings of "Name (word)", the longest name first: a name may carry
--- brackets of its own.
local function readings(s)
    local out = { { name = s } }
    local head, group = s:match("^(.-)%s*(%b())%s*$")
    if head and head ~= "" then out[#out + 1] = { name = head, word = group:sub(2, -2) } end
    local short, rest = s:match("^(.-)%s*(%(.*%))%s*$")
    if short and short ~= "" and short ~= head then
        out[#out + 1] = { name = short, word = (rest:sub(2, -2):gsub("%)%s*%(", "; ")) }
    end
    return out
end

-- Who bears a name, over all entries: the one entry, or false for several
local function nameIndex(X)
    if not X.index then
        local mains, others = {}, {}
        for _idx, E in ipairs(X.entries) do
            local main, keys = nameKeys(E)
            if mains[main] == nil then mains[main] = E else mains[main] = false end
            for key in pairs(keys) do
                if others[key] == nil then others[key] = E else others[key] = false end
            end
        end
        X.index = { mains = mains, others = others }
    end
    return X.index
end

--- The one opened entry that bears a name: as its main name, else as another
--- one. nil when nobody or more than one does.
--- @return table|nil E, string|nil why ("unknown" | "ambiguous")
function XrayEntry.byName(X, name)
    local key = XrayEntry.fold(name)
    if key == "" then return nil, "unknown" end
    local index = nameIndex(X)
    local E = index.mains[key]
    if E == nil then E = index.others[key] end
    if E then return E end
    return nil, E == false and "ambiguous" or "unknown"
end

--- What a tie string says of the entry its id names: the word (nil without
--- one), or false when the string does not name that entry.
local function wordFor(E, s)
    local low = s:lower()
    for _idx, n in ipairs(namesByLength(E)) do
        if n ~= "" and low:sub(1, #n) == n:lower() then
            local rest = trim(s:sub(#n + 1))
            if rest == "" then return nil end
            local group = rest:match("^(%b())$")
            if group then return XrayEntry.cleanWord(group:sub(2, -2)) end
        end
    end
    return false
end

--- Read one tie string: { id, word } for an entry, { name, word, raw } for a
--- name nobody bears.
function XrayEntry.readTie(X, s, id)
    s = oneLine(s)
    if s == "" then return nil end
    local E = id and id > 0 and X.by_id[id]
    if E then
        local word = wordFor(E, s)
        if word ~= false then return { id = E.id, word = word } end
    end
    local ways = readings(s)
    for _idx, way in ipairs(ways) do
        E = XrayEntry.byName(X, way.name)
        if E then return { id = E.id, word = XrayEntry.cleanWord(way.word) } end
    end
    local way = ways[2] or ways[1]
    return { name = way.name, word = XrayEntry.cleanWord(way.word), raw = s }
end

local function sameEnd(tie, id, name)
    if id then return tie.id == id end
    return tie.id == nil and XrayEntry.fold(tie.name) == XrayEntry.fold(name)
end

--- The tie an entry holds to another (its id, or a name nobody bears).
function XrayEntry.tieOf(E, id, name)
    for _idx, tie in ipairs(E.ties) do
        if sameEnd(tie, id, name) then return tie end
    end
    return nil
end

--- Has either of two opened entries a word for what the other is to it? (A tie
--- without one says only that the two belong together: they may be one.)
function XrayEntry.tied(A, B)
    local a, b = XrayEntry.tieOf(A, B.id), XrayEntry.tieOf(B, A.id)
    return (a ~= nil and a.word ~= nil) or (b ~= nil and b.word ~= nil)
end

-- A tie's word with another one beside it, each once
local function moreWord(tie, word)
    if not word then return end
    if not tie.word then
        tie.word, tie.raw = word, nil
    elseif not tie.word:lower():find(word:lower(), 1, true) then
        tie.word, tie.raw = tie.word .. "; " .. word, nil
    end
end

--- Write a tie: `a_is` = what a is to b (it stands with b), `b_is` = what b is
--- to a (it stands with a). `b` may be a name nobody bears. New words replace
--- the old ones, or stand beside them (`beside`: a second tie of the same two
--- in one answer); a tie without any word stands with `a` alone.
--- @return boolean false when the two ends are one
function XrayEntry.addTie(A, a_is, B, b_is, name, beside)
    if B == nil and (type(name) ~= "string" or oneLine(name) == "") then return false end
    if B == A then return false end
    a_is, b_is = XrayEntry.cleanWord(a_is), XrayEntry.cleanWord(b_is)
    local function say(tie, word)
        if beside then
            moreWord(tie, word)
        elseif word and tie.word ~= word then
            tie.word, tie.raw = word, nil
        end
    end
    local id = B and B.id or nil
    local mine, theirs = XrayEntry.tieOf(A, id, name), B and XrayEntry.tieOf(B, A.id)
    if mine then
        say(mine, b_is)
    elseif b_is or (not a_is and not theirs) or not B then
        A.ties[#A.ties + 1] = { id = id, name = not B and oneLine(name) or nil, word = b_is }
    end
    if theirs then
        say(theirs, a_is)
    elseif B and a_is then
        B.ties[#B.ties + 1] = { id = A.id, word = a_is }
    end
    return true
end

-- One tie per other end: a second string about the same one adds its word
local function keepTie(ties, tie, own_id)
    if not tie or (tie.id and tie.id == own_id) then return end
    for _idx, t in ipairs(ties) do
        if sameEnd(t, tie.id, tie.name) then
            moreWord(t, tie.word)
            return
        end
    end
    ties[#ties + 1] = tie
end

--- The ids beside an entry's tie strings, in their order (nil without any):
--- so that a page opens the right one of two entries of one name.
function XrayEntry.tieIds(item)
    local p = type(item) == "table" and readPrivate(item) or nil
    return p and p.ties or nil
end

--- Does this tie string name this entry? The word it says of it, else false.
function XrayEntry.tieNames(item, s)
    if type(item) ~= "table" or type(s) ~= "string" then return false end
    local word = wordFor({ item = item }, oneLine(s))
    if word == false then return false end
    return true, word
end

--- An entry's id (nil for an entry of any other X-Ray).
function XrayEntry.idOf(item)
    local raw = type(item) == "table" and item[XrayEntry.KEY]
    if type(raw) ~= "string" then return nil end
    -- (readPrivate's pattern, its lists left unread: this is asked of many)
    return tonumber((raw:match("^(%d+);%d+;%d+;%d+;%-?%d+;[%d,]*;[%d,]*$")))
end

--- Have an entry's text written again at the next update: two entries were
--- made one outside an update (the duplicate review). Nothing for an entry of
--- any other X-Ray.
function XrayEntry.markStale(item)
    local p = type(item) == "table" and readPrivate(item) or nil
    if not p then return end
    p.at = -1
    writePrivate(item, p)
end

--- Two entries were made one outside an update: the ties of the one that goes
--- come along to the one that stays, each with the id it names; a tie between
--- the two is none, whichever of them held it. (For any X-Ray; the names of
--- the one that goes are the other's by now.)
--- @param item table The entry that stays
--- @param gone table The entry that goes
--- @param cat string Their category key
function XrayEntry.takeTies(item, gone, cat)
    local field = tieField(cat)
    local mine = type(item[field]) == "table" and item[field] or {}
    local theirs = type(gone[field]) == "table" and gone[field] or {}
    if #mine == 0 and #theirs == 0 then return end
    local p, q = readPrivate(item), readPrivate(gone)
    local out, ids, seen = {}, {}, {}
    local function take(list, private, once)
        for k, s in ipairs(list) do
            local id = private and private.ties[k] or 0
            local said = type(s) == "string" and s:lower() or nil
            local between
            if id > 0 then
                between = (p ~= nil and id == p.id) or (q ~= nil and id == q.id)
            else
                between = said ~= nil and XrayEntry.tieNames(item, s)
            end
            if not between and not (once and said and seen[said]) then
                if said then seen[said] = true end
                out[#out + 1] = s
                ids[#out] = id
            end
        end
    end
    take(mine, p)
    take(theirs, q, true)
    if #out > 0 or item[field] ~= nil then item[field] = out end
    if p then
        p.ties = ids
        writePrivate(item, p)
    end
end

-- ── Pairs of entries that share a name ────────────────────────────────────

local function pairKey(a, b)
    if a > b then a, b = b, a end
    return a .. "-" .. b
end
XrayEntry.pairKey = pairKey

function XrayEntry.setApart(X, A, B) X.pairs[pairKey(A.id, B.id)] = "apart" end
function XrayEntry.isApart(X, A, B) return X.pairs[pairKey(A.id, B.id)] == "apart" end

--- The pairs of an X-Ray that are known to be two, as { item, item } (nil
--- without any): the duplicate review does not offer them.
function XrayEntry.apartPairs(data)
    if not XrayEntry.isByEntry(data) or type(data[XrayEntry.TOP].pairs) ~= "table" then return nil end
    local by_id, out = nil, {}
    for key, state in pairs(data[XrayEntry.TOP].pairs) do
        local a, b = tostring(key):match("^(%d+)%-(%d+)$")
        if state == "apart" and a then
            if not by_id then
                by_id = {}
                for _idx, cat in ipairs(XrayEntry.ORDER) do
                    for _j, item in ipairs(type(data[cat]) == "table" and data[cat] or {}) do
                        local id = XrayEntry.idOf(item)
                        if id then by_id[id] = item end
                    end
                end
            end
            local one, two = by_id[tonumber(a)], by_id[tonumber(b)]
            if one and two then out[#out + 1] = { one, two } end
        end
    end
    return #out > 0 and out or nil
end

-- ── The whole X-Ray ───────────────────────────────────────────────────────

--- One entry in pieces. `identity` is the field a model's answer carries the
--- opening sentence in; it never stays on an entry.
local function openItem(item, cat)
    local p = XrayEntry.parts(item, cat)
    local E = { cat = cat, item = item, own_id = p.id, at = p.at, fits = p.fits,
        opening = p.opening, description = p.description, lines = p.lines, tie_ids = p.ties, ties = {} }
    if item.identity ~= nil then
        local said = XrayEntry.sentence(item.identity)
        item.identity = nil
        if said ~= "" then E.opening, E.description = XrayEntry.settleOpening(said, E.description) end
    end
    return E
end

local function readTies(X, E)
    local list = E.item[tieField(E.cat)]
    if type(list) == "string" then list = { list } end
    for k, s in ipairs(type(list) == "table" and list or {}) do
        if type(s) == "string" then
            keepTie(E.ties, XrayEntry.readTie(X, s, E.tie_ids and E.tie_ids[k]), E.id)
        end
    end
    E.tie_ids = nil
end

--- An X-Ray in pieces: { data, entries = { E }, by_id, next, pairs }, each E
--- = { id, cat, item, opening, description, lines, at, ties }. The tables of
--- `data` are worked on in place; `close` writes the pieces back.
function XrayEntry.open(data)
    local top = type(data[XrayEntry.TOP]) == "table" and data[XrayEntry.TOP] or {}
    local X = { data = data, entries = {}, by_id = {}, pairs = {}, next = tonumber(top.next) or 1,
        line = XrayEntry.lineOf(data) }
    for key, state in pairs(type(top.pairs) == "table" and top.pairs or {}) do
        if type(key) == "string" and key:match("^%d+%-%d+$") and (state == "apart" or type(state) == "number") then
            X.pairs[key] = state
        end
    end
    for _idx, cat in ipairs(XrayEntry.ORDER) do
        for _j, item in ipairs(type(data[cat]) == "table" and data[cat] or {}) do
            if XrayEntry.nameOf(item) ~= "" then
                local E = openItem(item, cat)
                -- an id nobody was given yet, or one that two entries carry,
                -- is no id (an older version's model sent it back)
                if E.own_id and E.own_id > 0 and E.own_id < X.next and not X.by_id[E.own_id] then
                    E.id = E.own_id
                    X.by_id[E.id] = E
                end
                X.entries[#X.entries + 1] = E
            end
        end
    end
    for _idx, E in ipairs(X.entries) do
        if not E.id then
            E.id = X.next
            X.next = X.next + 1
            X.by_id[E.id] = E
        end
    end
    for _idx, E in ipairs(X.entries) do readTies(X, E) end
    return X
end

--- Put a model's new entry into an opened X-Ray (its ties are the caller's).
function XrayEntry.add(X, cat, item, at)
    item[XrayEntry.KEY] = nil
    local E = openItem(item, cat)
    E.id, E.at, E.ties = X.next, at, {}
    E.item[tieField(cat)] = nil
    X.next = X.next + 1
    X.by_id[E.id] = E
    X.entries[#X.entries + 1] = E
    X.index = nil
    if type(X.data[cat]) ~= "table" then X.data[cat] = {} end
    X.data[cat][#X.data[cat] + 1] = item
    return E
end

--- Take an entry out of an opened X-Ray. A tie to it stays, as a name.
function XrayEntry.remove(X, E)
    for _idx, other in ipairs(X.entries) do
        for _j, tie in ipairs(other.ties) do
            if tie.id == E.id then tie.id, tie.name = nil, XrayEntry.nameOf(E.item) end
        end
    end
    for i, item in ipairs(X.data[E.cat] or {}) do
        if item == E.item then
            table.remove(X.data[E.cat], i)
            break
        end
    end
    for i, one in ipairs(X.entries) do
        if one == E then
            table.remove(X.entries, i)
            break
        end
    end
    X.by_id[E.id] = nil
    X.index = nil
end

-- The line of an opened X-Ray, with a stamp for the ids given out since the
-- last one: a sum over each id with its entry's name and first sentence.
local function lineNow(X)
    local from = tonumber((X.line or ""):match("%.(%d+)$")) or 1
    if X.next <= from then return X.line end
    local sum = 0
    for id = from, X.next - 1 do
        local E = X.by_id[id]
        local s = id .. ":" .. (E and XrayEntry.nameOf(E.item) .. ":" .. E.opening or "")
        for i = 1, #s do sum = (sum * 31 + s:byte(i)) % 2147483647 end
    end
    return (X.line and X.line .. " " or "") .. string.format("%x.%d", sum, X.next)
end

--- The pieces back into the stored shape.
--- @return table data
function XrayEntry.close(X)
    for _idx, E in ipairs(X.entries) do
        local item = E.item
        local text, i, t = compose(E.opening, E.description, E.lines)
        local field = textField(item, E.cat)
        if text ~= "" or item[field] ~= nil then item[field] = text end
        local strings, ids = {}, {}
        for _j, tie in ipairs(E.ties) do
            local other = tie.id and X.by_id[tie.id]
            local s, name = tie.raw, other and XrayEntry.nameOf(other.item) or tie.name
            if other or not s then
                s = name and name ~= "" and name .. (tie.word and (" (" .. tie.word .. ")") or "")
            end
            if s then
                strings[#strings + 1] = s
                ids[#ids + 1] = other and other.id or 0
            end
        end
        local ties = tieField(E.cat)
        -- an empty list stays one (the shape every entry of a build has)
        item[ties] = (#strings > 0 or item[ties] ~= nil) and strings or nil
        local at = {}
        for k, line in ipairs(E.lines) do at[k] = line.at end
        writePrivate(item, { id = E.id, n = #text, i = i, t = t, at = E.at, lines = at, ties = ids })
    end
    -- (a pair whose one side is gone says nothing any more)
    local kept = {}
    for key, state in pairs(X.pairs) do
        local a, b = key:match("^(%d+)%-(%d+)$")
        if X.by_id[tonumber(a)] and X.by_id[tonumber(b)] then kept[key] = state end
    end
    X.line = lineNow(X)
    X.data[XrayEntry.TOP] = { v = XrayEntry.VERSION, next = X.next, line = X.line,
        pairs = next(kept) ~= nil and kept or nil }
    return X.data
end

--- Turn a model's first X-Ray (its opening sentences in `identity`) into one
--- that is updated entry by entry.
--- @param data table Parsed, freshly answered X-Ray (changed in place)
--- @param at number The position it reaches, in whole percents
function XrayEntry.begin(data, at)
    XrayEntry.strip(data)
    local X = XrayEntry.open(data)
    for _idx, E in ipairs(X.entries) do E.at = at end
    return XrayEntry.close(X)
end

--- Take the private parts out: of a model's answer (it never writes them), and
--- of a copy that goes into a request.
--- @return boolean changed
function XrayEntry.strip(data)
    if type(data) ~= "table" then return false end
    local changed = data[XrayEntry.TOP] ~= nil
    data[XrayEntry.TOP] = nil
    for _key, list in pairs(data) do
        if type(list) == "table" then
            for _idx, item in ipairs(list) do
                if type(item) == "table" and item[XrayEntry.KEY] ~= nil then
                    item[XrayEntry.KEY] = nil
                    changed = true
                end
            end
        end
    end
    return changed
end

--- Does this JSON text hold private parts? (A cheap look before a decode.)
function XrayEntry.inJSON(json_str)
    return type(json_str) == "string"
        and (json_str:find('"__entries"', 1, true) ~= nil or json_str:find('"_e"', 1, true) ~= nil)
end

return XrayEntry
