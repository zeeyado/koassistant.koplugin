--[[--
X-Ray entity dedup flow (xray_ecosystem_plan.md §6 slice 4, ref #90).

"Find duplicate entities" over the live main X-Ray: a local heuristic scan
(exact name / shared alias / contained name) proposes pairs; the reader
resolves each as Merge (deterministic alias absorb), AI merge (one cheap
request for a combined description), or Never (persistent never-merge pair —
consulted by this scan AND injected into the section-merge prompts).

Merge mechanics (§5 design substance): the kept entry absorbs the dropped
entry's name + aliases BOTH into the stored artifact (so update-prompt entity
indexes steer the model to the kept entry) and into the user-aliases sidecar
(so the absorb survives a from-scratch regeneration via mergeUserAliases).
The dropped entry is removed from the stored JSON; the pre-dedup version is
ring-archived once per dedup session.

WIRE-SAFETY: entity names/descriptions are artifact content — the AI-merge
prompt carries only the @@KOA_MERGE_INPUTS@@ sentinel; the text rides
config.features._merge_payload → XrayMerge.injectPayload after
MessageBuilder.build (never action.prompt).
]]

-- Widget requires stay lazy (inside the UI functions): the pure halves are
-- unit-tested under mock_koreader, which does not stub the dialog widgets.
local UIManager = require("ui/uimanager")
local logger = require("koassistant.core.logger")
local XrayEntry = require("koassistant.xray.xray_entry")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")

local XrayDedup = {}

-- Small prose output; sampling like conversational actions. The budget must
-- survive always-on reasoning models (an explicit max_tokens suppresses the
-- handlers' reasoning bump, and reasoning shares it) — hence 8192 for what is
-- a paragraph of output, plus reasoning off where the model allows it.
XrayDedup.API_PARAMS = { temperature = 0.7, max_tokens = 8192 }

-- Cap on proposed pairs per scan (the list dialog must stay navigable;
-- resolving pairs frees slots on the next scan)
XrayDedup.MAX_PAIRS = 30

-- Events and the status block are left out: their "names" are descriptive
-- sentences, not entity identifiers — pair proposals there are noise
local function takes(cat_key)
    return require("koassistant.xray.xray_parser").kindOf(cat_key) == "entry"
end

-- Contained-name heuristic ("Jack" ⊂ "Jack Torrance") only where names are
-- proper nouns; concept/term categories legitimately nest ("inflation" vs
-- "grade inflation")
local NAME_CONTAIN_CATEGORIES = {
    characters = true,
    key_figures = true,
    locations = true,
}

-- AI combined-description merge only where `description` is the content field
local AI_MERGE_CATEGORIES = {
    characters = true,
    key_figures = true,
    locations = true,
}

-- English like every model-facing prompt. {title}/{author_clause} are the
-- standard safe placeholders; ALL artifact-derived text rides the sentinel.
XrayDedup.MERGE_PROMPT = [[A reading-companion X-Ray for "{title}"{author_clause} lists the same entity under two entries. Write ONE combined description that unifies the knowledge of both entries below, keeping the same language as the entries' own text.

@@KOA_MERGE_INPUTS@@

Rules:
- Use ONLY the two entries below — add no facts from outside knowledge, even if you recognize the work
- Combine complementary details; drop exact repetition
- Keep roughly the length of the longer of the two descriptions
- EXCEPTION: if the two entries clearly describe DIFFERENT people, places, or things — similar or echoing names, but not the same entity — do NOT merge. Reply with exactly DIFFERENT ENTITIES on the first line, then one short sentence naming the difference
- Output ONLY the combined description text — no preamble, no headings, no JSON, no quotation marks]]

--- Lowercase, trim, collapse inner whitespace. nil for empty/non-strings.
local function normalizeName(name)
    if type(name) ~= "string" then return nil end
    local n = name:lower()
    -- Separator-insensitive (#90, 2026-09-09): the katakana middle dot, the
    -- Chinese middle dot, the Japanese double hyphen, "_" and "-" all read
    -- as a space, so a model's "_" spelling pairs with the source text's
    -- "・" and a CJK multi-part name tokenizes for the contained-name rule
    n = n:gsub("\227\131\187", " "):gsub("\194\183", " "):gsub("\239\188\157", " ")
    n = n:gsub("[_%-]", " ")
    n = n:gsub("%s+", " ")
    n = n:match("^%s*(.-)%s*$")
    if n == "" then return nil end
    return n
end

--- Entity name for dedup purposes. Deliberately NOT XrayParser.getItemName:
--- its translated "Unknown" fallback would make every unnamed item an exact
--- duplicate of every other.
local function rawName(item)
    local name = item and (item.name or item.term)
    if type(name) ~= "string" or name == "" then return nil end
    return name
end

local function aliasArray(item)
    local aliases = item and item.aliases
    if type(aliases) == "string" then return { aliases } end
    if type(aliases) == "table" then return aliases end
    return {}
end

--- Unordered, case-insensitive pair identity (never-merge list matching).
function XrayDedup.pairKey(name_a, name_b)
    local na = normalizeName(name_a) or ""
    local nb = normalizeName(name_b) or ""
    if na > nb then na, nb = nb, na end
    return na .. "\n" .. nb
end

--- Normalized search-term set for one item: name + aliases ≥3 chars (the
--- countItemOccurrences noise threshold).
local function termSet(item, norm_name)
    local set = {}
    if norm_name then set[norm_name] = true end
    for _idx, alias in ipairs(aliasArray(item)) do
        local a = normalizeName(alias)
        if a and #a > 2 then set[a] = true end
    end
    return set
end

local function tokenize(norm_name)
    local toks = {}
    for raw_tok in norm_name:gmatch("%S+") do
        local tok = raw_tok:gsub("^%p+", ""):gsub("%p+$", "")
        if tok ~= "" then toks[#toks + 1] = tok end
    end
    return toks
end

--- Contained-name heuristic: the shorter name's token sequence is a strict
--- prefix or suffix of the longer's ("Jack" / "Jack Torrance", "The Overlook"
--- / "The Overlook Hotel"). Equal token counts never match (too noisy).
local function containedName(norm_a, norm_b)
    local ta, tb = tokenize(norm_a), tokenize(norm_b)
    if #ta == 0 or #tb == 0 or #ta == #tb then return false end
    local short, long = ta, tb
    if #short > #long then short, long = long, short end
    local short_len = 0
    for _idx, tok in ipairs(short) do short_len = short_len + #tok end
    if short_len < 3 then return false end
    local prefix = true
    for i = 1, #short do
        if short[i] ~= long[i] then
            prefix = false
            break
        end
    end
    if prefix then return true end
    local offset = #long - #short
    for i = 1, #short do
        if short[i] ~= long[offset + i] then return false end
    end
    return true
end

-- A name or alias more rows than this share, or a short name more longer
-- names than this start or end with, is a word (a title, a family name), not
-- an identity: it proposes nothing
local COMMON_TERM_ROWS = 3

local REASON_STRENGTH = { exact = 3, alias = 2, name = 1 }

--- Scan parsed X-Ray data for likely duplicate pairs (same category only).
--- Reasons: "exact" (same normalized name), "alias" (name/alias term overlap),
--- "name" (contained name, proper-noun categories only; not between two entries
--- the X-Ray itself links to each other: a wife, a brother, a village's church).
--- Pairs on the never-merge list are skipped. Pure.
--- @param data table Parsed X-Ray data (user aliases already merged in for
---   full alias visibility)
--- @param never_pairs table|nil ActionCache.getNeverMergePairs output
--- @param opts table|nil { all = true } = not cut at MAX_PAIRS
--- @return table pairs Array of { cat_key, cat_label, name_a, name_b,
---   item_a, item_b, reason }, the strongest reason first, in the X-Ray's order
---   within one
--- @return boolean truncated True when more than MAX_PAIRS were found
--- @return number total how many there are
function XrayDedup.findDuplicates(data, never_pairs, opts)
    local XrayParser = require("koassistant.xray.xray_parser")
    local never = {}
    for _idx, pair in ipairs(XrayParser.neverPairsNow(data, never_pairs)) do
        never[XrayDedup.pairKey(pair[1], pair[2])] = true
    end
    -- Two entries the text has shown to be two (they may bear one name): never
    -- offered; the reader still merges them from an entry's own page
    local apart = {}
    for _idx, pair in ipairs(XrayEntry.apartPairs(data) or {}) do
        for side = 1, 2 do
            local one, other = pair[side], pair[3 - side]
            apart[one] = apart[one] or {}
            apart[one][other] = true
        end
    end
    local index, links = nil, {}
    local function linked(cat_key, one, other)
        if not links[one] then
            index = index or XrayParser.linkIndex(data)
            links[one] = {}
            for _idx, row in ipairs(XrayParser.connectionsOf(data, one, cat_key, index)) do
                links[one][row.item] = true
            end
        end
        return links[one][other] == true
    end
    local found, inside = {}, {}
    for _idx, cat in ipairs(XrayParser.getCategories(data or {})) do
        if takes(cat.key) and type(cat.items) == "table" and #cat.items > 1 then
            local infos, holders = {}, {}
            for i, item in ipairs(cat.items) do
                local raw = rawName(item)
                local norm = normalizeName(raw)
                if norm then
                    infos[i] = { item = item, name = raw, norm = norm, terms = termSet(item, norm) }
                    for term in pairs(infos[i].terms) do holders[term] = (holders[term] or 0) + 1 end
                else
                    infos[i] = false
                end
            end
            for i = 1, #cat.items - 1 do
                local a = infos[i]
                if a then
                    for j = i + 1, #cat.items do
                        local b = infos[j]
                        if b then
                            local reason, short
                            if a.norm == b.norm then
                                reason = "exact"
                            else
                                for term in pairs(a.terms) do
                                    if b.terms[term] and holders[term] <= COMMON_TERM_ROWS then
                                        reason = "alias"
                                        break
                                    end
                                end
                                if not reason and NAME_CONTAIN_CATEGORIES[cat.key]
                                    and containedName(a.norm, b.norm) then
                                    reason = "name"
                                    short = cat.key .. "\0" .. (#a.norm < #b.norm and a.norm or b.norm)
                                    inside[short] = (inside[short] or 0) + 1
                                end
                            end
                            if reason and not never[XrayDedup.pairKey(a.name, b.name)]
                                    and not (apart[a.item] and apart[a.item][b.item]) then
                                found[#found + 1] = {
                                    cat_key = cat.key,
                                    cat_label = cat.label,
                                    name_a = a.name,
                                    name_b = b.name,
                                    item_a = a.item,
                                    item_b = b.item,
                                    -- positional identity: with repeated
                                    -- names, a name-only lookup could act
                                    -- on entries the reader never saw
                                    idx_a = i,
                                    idx_b = j,
                                    reason = reason,
                                    short = short,
                                }
                            end
                        end
                    end
                end
            end
        end
    end
    local by_strength = { {}, {}, {} }
    for _idx, pair in ipairs(found) do
        if not pair.short or (inside[pair.short] <= COMMON_TERM_ROWS
                and not linked(pair.cat_key, pair.item_a, pair.item_b)) then
            pair.short = nil
            local list = by_strength[REASON_STRENGTH[pair.reason]]
            list[#list + 1] = pair
        end
    end
    local results, total = {}, 0
    for strength = #by_strength, 1, -1 do
        for _idx, pair in ipairs(by_strength[strength]) do
            total = total + 1
            if (opts and opts.all) or total <= XrayDedup.MAX_PAIRS then results[#results + 1] = pair end
        end
    end
    return results, total > #results, total
end

-- Where one name inside another is evidence: proper nouns only, the families
-- of NAME_CONTAIN_CATEGORIES
local CONTAIN_FAMILIES = { people = true, places = true }

--- Likely matches for the carried list (B314; docs/xray_knowledge_picture.md
--- 10.5): the pairs the free carry leaves unlinked because the names differ,
--- for the reader to judge. A pair is one carried row and either an entry of
--- this book or another carried row, in the same category family. Reasons:
--- "exact" (the same name once case, spacing and separators are ignored),
--- "alias" (a shared name or alias), "name" (one name or alias is the start
--- or the end of the other, people and places only: "Jory" / "Jory Pell").
--- An alias counts from two characters and three bytes (a one-character CJK
--- alias is shared between people). Pairs on the never-merge list are
--- skipped. Two entries of this book are never a pair here: that is
--- findDuplicates. Linear in the names (one index of every name and alias,
--- then lookups), since a long series carries thousands of rows. Pure.
--- @param data table Parsed X-Ray (user aliases merged in)
--- @param never_pairs table|nil ActionCache.getNeverMergePairs output
--- @return table pairs Array of { kind, reason, stub, stub_idx } plus, for
---   kind "entry", { cat_key, cat_label, item, item_name } (this book's
---   entry) and, for kind "carried", { other, other_idx } (the second
---   carried row). Entry pairs first, then by name.
function XrayDedup.findCarriedMatches(data, never_pairs)
    local XrayParser = require("koassistant.xray.xray_parser")
    local results = {}
    local ledger = type(data) == "table" and data[XrayParser.DORMANT_KEY]
    if type(ledger) ~= "table" or #ledger == 0 then return results end
    local never = {}
    for _idx, pair in ipairs(XrayParser.neverPairsNow(data, never_pairs)) do
        if not pair.entries_only then never[XrayDedup.pairKey(pair[1], pair[2])] = true end
    end
    local function familyOf(cat_key)
        return XrayParser.CATEGORY_FAMILY[cat_key] or cat_key
    end

    -- Every row that can be one side of a pair, with its terms: the name
    -- and the aliases, each as its tokens joined by one space
    local rows = {}
    local function addRow(row, name, aliases)
        local terms, seen = {}, {}
        local function term(text, is_name)
            local norm = normalizeName(text)
            local toks = norm and tokenize(norm) or {}
            if #toks == 0 then return end
            local key = table.concat(toks, " ")
            if seen[key] then return end
            if not is_name then
                local _stripped, chars = key:gsub("[^\128-\191]", "")
                if #key < 3 or chars < 2 then return end
            end
            seen[key] = true
            terms[#terms + 1] = { key = key, toks = toks, is_name = is_name }
        end
        term(name, true)
        if #terms == 0 then return end
        for _idx, alias in ipairs(aliases) do term(alias, false) end
        row.name, row.terms, row.id = name, terms, #rows + 1
        rows[#rows + 1] = row
    end
    for _idx, cat in ipairs(XrayParser.getCategories(data)) do
        if takes(cat.key) and type(cat.items) == "table" then
            for _i, item in ipairs(cat.items) do
                local name = type(item) == "table" and rawName(item) or nil
                -- The link addresses the entry by the name its page shows
                if name and XrayParser.getItemName(item, cat.key) == name then
                    addRow({ kind = "entry", family = familyOf(cat.key), cat_key = cat.key,
                        cat_label = cat.label, item = item }, name, aliasArray(item))
                end
            end
        end
    end
    local n_entries = #rows
    for i, stub in ipairs(ledger) do
        if type(stub) == "table" and type(stub.name) == "string" and stub.name ~= "" then
            -- A row with no category recorded reads as a person (the fold's rule)
            local cat = type(stub.category) == "string" and stub.category ~= ""
                and stub.category or "characters"
            addRow({ kind = "carried", family = familyOf(cat), stub = stub, idx = i },
                stub.name, aliasArray(stub))
        end
    end
    if #rows == n_entries then return results end

    local by_term = {}
    for _idx, row in ipairs(rows) do
        for _t, t in ipairs(row.terms) do
            local key = row.family .. "\0" .. t.key
            local list = by_term[key]
            if not list then
                list = {}
                by_term[key] = list
            end
            list[#list + 1] = { row = row, is_name = t.is_name }
        end
    end

    local found, order = {}, {}
    local function note(a, b, reason)
        if a == b or (a.kind == "entry" and b.kind == "entry") then return end
        if never[XrayDedup.pairKey(a.name, b.name)] then return end
        local lo, hi = a.id, b.id
        if lo > hi then lo, hi = hi, lo end
        local key = lo .. ":" .. hi
        local rec = found[key]
        if rec then
            if REASON_STRENGTH[reason] > REASON_STRENGTH[rec.reason] then rec.reason = reason end
            return
        end
        found[key] = { a = rows[lo], b = rows[hi], reason = reason }
        order[#order + 1] = key
    end

    -- The same term on two rows
    for _key, list in pairs(by_term) do
        if #list > 1 and #list <= COMMON_TERM_ROWS then
            for i = 1, #list - 1 do
                for j = i + 1, #list do
                    note(list[i].row, list[j].row,
                        (list[i].is_name and list[j].is_name) and "exact" or "alias")
                end
            end
        end
    end

    -- One term at the start or the end of another: every shorter head and
    -- tail of a term, looked up as a whole term of another row
    local inside = {}
    for _idx, row in ipairs(rows) do
        if CONTAIN_FAMILIES[row.family] then
            for _t, t in ipairs(row.terms) do
                local n = #t.toks
                for k = 1, n - 1 do
                    local head = table.concat(t.toks, " ", 1, k)
                    local tail = table.concat(t.toks, " ", n - k + 1, n)
                    for _s, short in ipairs(head ~= tail and { head, tail } or { head }) do
                        local key = row.family .. "\0" .. short
                        -- At least three bytes of letters, as findDuplicates asks
                        if by_term[key] and #short - (k - 1) >= 3 then
                            local holders = inside[key]
                            if not holders then
                                holders = { seen = {}, rows = {} }
                                inside[key] = holders
                            end
                            if not holders.seen[row.id] then
                                holders.seen[row.id] = true
                                holders.rows[#holders.rows + 1] = row
                            end
                        end
                    end
                end
            end
        end
    end
    for key, holders in pairs(inside) do
        local list = by_term[key]
        if #holders.rows <= COMMON_TERM_ROWS and #list <= COMMON_TERM_ROWS then
            for _l, hit in ipairs(list) do
                for _h, row in ipairs(holders.rows) do note(hit.row, row, "name") end
            end
        end
    end

    for _idx, key in ipairs(order) do
        local rec = found[key]
        -- Entries were indexed first, so an entry is always the lower id
        if rec.a.kind == "entry" then
            results[#results + 1] = { kind = "entry", reason = rec.reason,
                stub = rec.b.stub, stub_idx = rec.b.idx,
                cat_key = rec.a.cat_key, cat_label = rec.a.cat_label,
                item = rec.a.item, item_name = rec.a.name }
        else
            results[#results + 1] = { kind = "carried", reason = rec.reason,
                stub = rec.a.stub, stub_idx = rec.a.idx,
                other = rec.b.stub, other_idx = rec.b.idx }
        end
    end
    local function otherName(p) return p.item_name or p.other.name end
    table.sort(results, function(p, q)
        if p.kind ~= q.kind then return p.kind == "entry" end
        local pn, qn = p.stub.name:lower(), q.stub.name:lower()
        if pn ~= qn then return pn < qn end
        if p.stub_idx ~= q.stub_idx then return p.stub_idx < q.stub_idx end
        local po, qo = otherName(p), otherName(q)
        if po ~= qo then return po < qo end
        return (p.other_idx or 0) < (q.other_idx or 0)
    end)
    return results
end

--- Resolve one entity by position (verified against the expected name) with
--- a name-scan fallback ONLY when the name is unambiguous in the category —
--- with repeated names, first-match-wins would act on entries the reader
--- never saw (gate finding, 2026-07-26).
local function findByIndexOrName(items, idx, norm)
    if idx and items[idx] and normalizeName(rawName(items[idx])) == norm then
        return items[idx], idx
    end
    local found_item, found_idx, count = nil, nil, 0
    for i, item in ipairs(items) do
        if normalizeName(rawName(item)) == norm then
            count = count + 1
            if not found_item then found_item, found_idx = item, i end
        end
    end
    if count == 1 then return found_item, found_idx end
    return nil, nil
end

--- Apply one entity merge to parsed X-Ray data (mutates in place): the kept
--- entry absorbs the dropped entry's name + aliases (baked into the stored
--- artifact so update-prompt entity indexes steer the model to the kept
--- entry), the dropped entry is removed. Positional identity (keep_idx /
--- drop_idx from the scan) disambiguates repeated names; when the disk
--- changed underneath AND the name is ambiguous, the merge refuses. Pure.
--- @param merged_description string|nil AI-combined description (nil keeps
---   the kept entry's own)
--- @param keep_idx number|nil Scan-time index of the kept entry
--- @param drop_idx_hint number|nil Scan-time index of the dropped entry
--- @return boolean changed
--- @return table|nil dropped_item The removed entry (for the sidecar absorb)
--- @return table|nil kept_item The entry that stays
function XrayDedup.applyMergeToData(data, cat_key, keep_name, drop_name, merged_description, keep_idx, drop_idx_hint)
    local XrayParser = require("koassistant.xray.xray_parser")
    local keep_norm = normalizeName(keep_name)
    local drop_norm = normalizeName(drop_name)
    if not keep_norm or not drop_norm then return false, nil end
    for _idx, cat in ipairs(XrayParser.getCategories(data or {})) do
        if cat.key == cat_key and type(cat.items) == "table" then
            local keep_item = findByIndexOrName(cat.items, keep_idx, keep_norm)
            local drop_item, drop_idx = findByIndexOrName(cat.items, drop_idx_hint, drop_norm)
            if not keep_item or not drop_idx or keep_item == drop_item then
                return false, nil
            end
            local existing = {}
            local seen = { [keep_norm] = true }
            for _idx2, alias in ipairs(aliasArray(keep_item)) do
                local n = normalizeName(alias)
                if n and not seen[n] then
                    existing[#existing + 1] = alias
                    seen[n] = true
                end
            end
            local function addAlias(alias)
                local n = normalizeName(alias)
                if n and not seen[n] then
                    existing[#existing + 1] = alias
                    seen[n] = true
                end
            end
            addAlias(drop_name)
            for _idx2, alias in ipairs(aliasArray(drop_item)) do
                addAlias(alias)
            end
            keep_item.aliases = existing
            if type(merged_description) == "string" and merged_description ~= "" then
                keep_item.description = merged_description
                XrayEntry.markStale(keep_item)
            end
            -- What ties the dropped entry to others ties the kept one to them
            XrayEntry.takeTies(keep_item, drop_item, cat_key)
            -- Cross-book background (item 44) survives the absorb: the
            -- dropped entry's background moves over, deduped by source book
            if type(drop_item.background) == "table" and #drop_item.background > 0 then
                keep_item.background = XrayParser.mergeBackground(
                    keep_item.background, drop_item.background)
            end
            table.remove(cat.items, drop_idx)
            return true, drop_item, keep_item
        end
    end
    return false, nil
end

--- Absorb the dropped entity into the kept one's user-aliases sidecar entry
--- (mutates user_aliases in place; caller saves): dropped name + its AI
--- aliases (so the absorb survives a from-scratch regeneration, where the
--- baked artifact aliases are rebuilt without them) + its own user-added
--- terms. Terms the reader explicitly ignored on either entry stay ignored.
--- @param user_aliases table ActionCache.getUserAliases output (normalized)
--- @param kept_as table|nil Under which names the kept entry's records are kept
---   (XrayParser.ownersOf, B579; without a word of it, under its name), and
--- @param dropped_as table|nil the dropped one's
--- @param shared table|nil The names, of those, that a third entry bears: what
---   is kept under one is that entry's too. So it stays when the dropped one
---   goes, and the kept one's gains no name (its artifact entry lists them)
--- @return table user_aliases
function XrayDedup.absorbAliases(user_aliases, keep_name, drop_name, drop_item, kept_as, dropped_as, shared)
    local XrayParser = require("koassistant.xray.xray_parser")
    shared = shared or {}
    kept_as, dropped_as = kept_as or { keep_name }, dropped_as or { drop_name }
    local entry = user_aliases[kept_as[1]] or {}
    entry.add = entry.add or {}
    entry.ignore = entry.ignore or {}
    local keep_norm = normalizeName(keep_name)
    local seen = {}
    if keep_norm then seen[keep_norm] = true end
    local set = XrayParser.joinRecords(user_aliases, kept_as) or entry
    for _idx, list_key in ipairs({ "add", "ignore" }) do
        for _idx2, alias in ipairs(set[list_key] or {}) do
            local n = normalizeName(alias)
            if n then seen[n] = true end
        end
    end
    local function add(alias)
        local n = normalizeName(alias)
        if n and not seen[n] and not shared[kept_as[1]] then
            entry.add[#entry.add + 1] = alias
            seen[n] = true
        end
    end
    local drop_entry = XrayParser.joinRecords(user_aliases, dropped_as)
    local off = {}
    for _idx, alias in ipairs(drop_entry and drop_entry.ignore or {}) do
        off[normalizeName(alias) or ""] = true
    end
    add(drop_name)
    for _idx, alias in ipairs(aliasArray(drop_item)) do
        if not off[normalizeName(alias)] then add(alias) end
    end
    -- Fold the dropped entity's own user record across, then retire it — an
    -- orphaned record would re-pair the two names as "shared alias" forever
    -- once a regeneration recreates the dropped entity (gate finding)
    if drop_entry ~= entry and type(drop_entry) == "table" then
        for _idx, alias in ipairs(type(drop_entry.add) == "table" and drop_entry.add or {}) do
            add(alias)
        end
        -- Terms the reader rejected on the dropped entity stay rejected on
        -- the kept one — unless they're deliberately among its add terms
        for _idx, alias in ipairs(type(drop_entry.ignore) == "table" and drop_entry.ignore or {}) do
            local n = normalizeName(alias)
            if n then
                local in_add, in_ignore = false, false
                for _idx2, a in ipairs(entry.add) do
                    if normalizeName(a) == n then in_add = true break end
                end
                for _idx2, a in ipairs(entry.ignore) do
                    if normalizeName(a) == n then in_ignore = true break end
                end
                if not in_add and not in_ignore then
                    entry.ignore[#entry.ignore + 1] = alias
                end
            end
        end
        -- Names set to capitals only stay so on the kept one (B533 S2)
        if type(drop_entry.case) == "table" then
            entry.case = type(entry.case) == "table" and entry.case or {}
            for term, how in pairs(drop_entry.case) do
                if entry.case[term] == nil then entry.case[term] = how end
            end
        end
        for _idx, name in ipairs(dropped_as) do
            if not shared[name] then user_aliases[name] = nil end
        end
    end
    user_aliases[kept_as[1]] = entry
    return user_aliases
end

--- AI-merge prompt + sentinel payload for one pair. The kept entry leads the
--- block; names/roles/descriptions all ride the payload. Side-based ("a"|"b")
--- so equal-name exact pairs stay unambiguous. Pure.
--- @param keep_side string "a" or "b" — which pair member is kept
--- @return string prompt, table payload (XrayMerge.injectPayload shape)
function XrayDedup.buildAiMergePrompt(pair, keep_side)
    local keep_item, keep_label, drop_item, drop_label
    if keep_side == "b" then
        keep_item, keep_label = pair.item_b, pair.name_b
        drop_item, drop_label = pair.item_a, pair.name_a
    else
        keep_item, keep_label = pair.item_a, pair.name_a
        drop_item, drop_label = pair.item_b, pair.name_b
    end
    local function block(label, item, heading)
        local role = type(item.role) == "string" and item.role ~= ""
            and (" (" .. item.role .. ")") or ""
        -- one text to combine: later news without the "45%:" they start with
        local text = XrayEntry.plainText(item, pair.cat_key)
        return heading .. ' — "' .. label .. '"' .. role .. ":\n"
            .. (type(text) == "string" and text or "")
    end
    local inputs = block(keep_label, keep_item, "Entry to KEEP")
        .. "\n\n"
        .. block(drop_label, drop_item, "Entry being merged into it")
    return XrayDedup.MERGE_PROMPT, { inputs = inputs }
end

--- Did the AI merge refuse with the DIFFERENT ENTITIES verdict (first-line
--- marker; round 18 — a live test merged two echo-named DISTINCT characters
--- because the prompt forced a combination)? Pure.
--- @return boolean refused, string|nil reason (text after the marker line)
function XrayDedup.isDifferentEntitiesVerdict(text)
    if type(text) ~= "string" then return false, nil end
    local first = text:match("^%s*([^\n]*)") or ""
    if not first:upper():find("DIFFERENT ENTITIES", 1, true) then
        return false, nil
    end
    local reason = text:match("^%s*[^\n]*\n+%s*(.-)%s*$")
    if reason == "" then reason = nil end
    return true, reason
end

--- The lossless keep-both description: survivor's own text with the other
--- entry's appended as a labeled block (the next update's replace pass
--- consolidates). nil = plain absorb (both sides empty). Pure.
function XrayDedup.keepBothText(keep_d, drop_d, drop_name)
    keep_d = type(keep_d) == "string" and keep_d or ""
    drop_d = type(drop_d) == "string" and drop_d or ""
    if keep_d ~= "" and drop_d ~= "" then
        return keep_d .. "\n\n" .. T(_("[Merged from \"%1\"]: %2"), drop_name, drop_d)
    elseif keep_d ~= "" or drop_d ~= "" then
        return keep_d ~= "" and keep_d or drop_d
    end
    return nil
end

--- Trim + unwrap a model reply into a usable description; nil when the shape
--- is unusable (empty, or JSON despite instructions). Pure.
function XrayDedup.cleanDescription(text)
    if type(text) ~= "string" then return nil end
    local t = text:match("^%s*(.-)%s*$") or ""
    local unquoted = t:match('^"(.*)"$')
    if unquoted then t = unquoted end
    if t == "" or t:sub(1, 1) == "{" or t:sub(1, 1) == "[" then return nil end
    return t
end

--- Ladder sweep (round 18): replay an identity merge into built-but-not-
--- installed rungs so a later install does not resurrect the split. IDENTITY
--- ONLY and lossless: each rung folds with ITS OWN two texts (keep-both
--- form) — never the live/AI combined text, which may describe coverage the
--- rung has not reached. Rungs holding only one of the two are left alone
--- (nothing to fold; the aliases sidecar bridges lookups either way); an
--- update built into a rung may have named either anew (B579).
--- Pure over the loaded rung array (caller persists via saveXrayLadder);
--- timestamps/progress untouched — rung identity survives.
--- @param rungs table getXrayLadder output (mutated in place)
--- @param keep_who table|nil XrayParser.whoIs' of the kept entry (another one
---   may bear its name: the two may be of one name themselves)
--- @param drop_who table|nil the dropped entry's
--- @return number changed How many rungs were rewritten
function XrayDedup.applyMergeToRungs(rungs, cat_key, keep_name, drop_name, keep_who, drop_who)
    local XrayParser = require("koassistant.xray.xray_parser")
    local json = require("json")
    if not normalizeName(keep_name) or not normalizeName(drop_name) then return 0 end
    -- Where a checkpoint has one of the two: the entry of its number, where both
    -- count alike; else the only one so called; else the one whose name it is
    -- there (ownersOf). Nowhere when two of the live X-Ray bear the name
    local function placeOf(data, items, name, who)
        local at, known = XrayParser.placeById(data, cat_key, who)
        if at or known or (who and who.shared) then return at end
        local norm, n = normalizeName(name), 0
        for i, item in ipairs(items) do
            if normalizeName(rawName(item)) == norm then at, n = i, n + 1 end
        end
        if n > 0 then return n == 1 and at or nil end
        local owners = XrayParser.ownersOf(data, { [name] = true })
        for i, item in ipairs(items) do
            if owners[item] then return i end
        end
    end
    local changed = 0
    for _idx, rung in ipairs(rungs or {}) do
        if type(rung) == "table" and type(rung.result) == "string"
            and not rung.intro and XrayParser.isJSON(rung.result) then
            local data = XrayParser.parse(rung.result)
            local items = data and not data.error
                and type(data[cat_key]) == "table" and data[cat_key]
            if items then
                local keep_at = placeOf(data, items, keep_name, keep_who)
                local drop_at = placeOf(data, items, drop_name, drop_who)
                if keep_at and drop_at and keep_at ~= drop_at then
                    local combined = XrayDedup.keepBothText(
                        items[keep_at].description, items[drop_at].description, drop_name)
                    local ok_apply = XrayDedup.applyMergeToData(
                        data, cat_key, rawName(items[keep_at]), rawName(items[drop_at]), combined, keep_at, drop_at)
                    if ok_apply then
                        local okj, encoded = pcall(json.encode, data, { pretty = true, indent = true })
                        if okj and type(encoded) == "string" then
                            rung.result = encoded
                            -- Mark the rung as reader-modified. The sweep is
                            -- text-lossless (keepBothText carries both
                            -- descriptions) but it is not the build any more,
                            -- and it is not reversible — so it must at least
                            -- be visible in "All versions".
                            rung.edited_at = os.time()
                            changed = changed + 1
                        end
                    end
                end
            end
        end
    end
    return changed
end

-- ============================ execution ============================

--- One entity merge against DISK truth: fresh parse → applyMergeToData
--- (positional identity) → re-encode → commitXray (ring-archives the
--- pre-dedup version once per session — per-pair archiving would flood the
--- ring) → sidecar absorb (only AFTER a successful write: an absorbed-but-
--- unwritten state would re-pair the entries as "shared alias").
--- @param state table { archived } session flag (mutated)
--- @param keep_side string "a" or "b" — which pair member is kept
--- @return boolean ok, string|nil err
local function commitEntityMerge(opts, state, pair, keep_side, merged_description)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local XrayParser = require("koassistant.xray.xray_parser")

    local keep_name = keep_side == "b" and pair.name_b or pair.name_a
    local drop_name = keep_side == "b" and pair.name_a or pair.name_b
    local keep_idx = keep_side == "b" and pair.idx_b or pair.idx_a
    local drop_idx = keep_side == "b" and pair.idx_a or pair.idx_b

    local entry = ActionCache.getXrayCache(opts.file)
    if not entry or not entry.result then
        return false, _("No main X-Ray found on disk.")
    end
    local data = XrayParser.parse(entry.result)
    if not data or data.error then
        return false, _("The stored X-Ray could not be parsed.")
    end
    local items = type(data[pair.cat_key]) == "table" and data[pair.cat_key] or {}
    local keep_who = XrayParser.whoIs(data, pair.cat_key, items[keep_idx])
    local drop_who = XrayParser.whoIs(data, pair.cat_key, items[drop_idx])
    local kept_apart = ActionCache.neverPairsBetween(opts.file, data, { keep_name }, { drop_name })
    local owners = XrayParser.ownersOf(data, ActionCache.getUserAliases(opts.file))
    local changed, dropped_item, kept_item = XrayDedup.applyMergeToData(
        data, pair.cat_key, keep_name, drop_name, merged_description, keep_idx, drop_idx)
    if not changed then
        return false, _("These entries changed on disk. Reopen the duplicate scan.")
    end

    local json = require("json")
    local okj, cache_json = pcall(json.encode, data, { pretty = true, indent = true })
    if not okj or type(cache_json) ~= "string" then
        return false, _("Failed to serialize the updated X-Ray.")
    end

    -- Carry the entry's own metadata through unchanged (coverage and
    -- permission flags are untouched by a dedup); the fresh timestamp marks
    -- the modification — and honestly breaks ladder-rung identity if the live
    -- main was a promoted rung (it is now a reader-modified variant)
    local meta = {}
    for k, v in pairs(entry) do meta[k] = v end
    meta.result = nil
    meta.timestamp = nil
    meta.progress_decimal = nil

    local plugin_ref = opts.plugin
    local file = opts.file
    local ok = WriteBack.commitXray(opts.file, cache_json, entry.progress_decimal or 0, meta, {
        prev = entry,  -- already read fresh above — skips a full cache reload
        limit = state.archived and 0 or nil,
        features = (opts.configuration and opts.configuration.features) or {},
        refresh_fn = function()
            if plugin_ref then
                plugin_ref._file_dialog_row_cache = { file = nil, rows = nil }
                if plugin_ref._refreshXrayAutoState and plugin_ref.ui
                    and plugin_ref.ui.document and plugin_ref.ui.document.file == file then
                    plugin_ref:_refreshXrayAutoState()
                end
            end
        end,
    })
    if not ok then
        return false, _("Could not save the X-Ray.")
    end
    state.archived = true

    -- Exact-duplicate merges (equal names) have nothing to absorb — writing
    -- the duplicate's AI aliases to the sidecar would just pollute it
    if normalizeName(keep_name) ~= normalizeName(drop_name) then
        local user_aliases = ActionCache.getUserAliases(opts.file)
        local kept_as = owners[kept_item] or { keep_name }
        local dropped_as = owners[dropped_item] or { drop_name }
        local names, shared = {}, {}
        for _idx, list in ipairs({ kept_as, dropped_as }) do
            for _idx2, name in ipairs(list) do names[name] = true end
        end
        for item, its in pairs(XrayParser.ownersOf(data, names)) do
            for _idx, name in ipairs(item ~= kept_item and its or {}) do shared[name] = true end
        end
        XrayDedup.absorbAliases(user_aliases, keep_name, drop_name, dropped_item, kept_as, dropped_as, shared)
        ActionCache.setUserAliases(opts.file, user_aliases)
    end
    -- Merged after all: an earlier Never for the two no longer holds
    ActionCache.removeNeverMergePairs(opts.file, kept_apart)

    logger.info("KOAssistant XrayDedup: merged two entries of", pair.cat_key, "for", file)

    -- Ladder sweep (round 18): built-but-uninstalled rungs replay the
    -- identity merge so a later install does not resurrect the split. Never
    -- fails the already-committed live merge — pcall + best effort.
    pcall(function()
        local rungs = ActionCache.getXrayLadder(opts.file)
        if #rungs == 0 then return end
        local swept = XrayDedup.applyMergeToRungs(rungs, pair.cat_key, keep_name, drop_name, keep_who, drop_who)
        if swept > 0 and ActionCache.saveXrayLadder(opts.file, rungs) then
            logger.info("KOAssistant XrayDedup: swept", swept, "ladder rung(s) for the merge")
        end
    end)
    return true, nil
end

--- Headless AI merge request (combined description), then the same commit.
--- on_finished(ok, merged, why): merged = the entries were merged (a declined
--- merge is ok without it); why = what the caller tells the reader when
--- nothing came of it.
local function runAiMerge(opts, state, pair, keep_side, on_finished)
    local Dialogs = require("koassistant.ui.dialogs")
    local XrayMerge = require("koassistant.xray.xray_merge")
    local Notification = require("ui/widget/notification")

    local keep_name = keep_side == "b" and pair.name_b or pair.name_a
    local drop_name = keep_side == "b" and pair.name_a or pair.name_b

    -- Per-request settings refresh (XrayMerge.execute parity — the flow-open
    -- refresh can be several merges old by now)
    if opts.plugin and opts.plugin.updateConfigFromSettings then
        opts.plugin:updateConfigFromSettings()
    end

    local prompt_text, payload = XrayDedup.buildAiMergePrompt(pair, keep_side)
    -- Synthetic internal action: no extraction, no web, no chat storage, no
    -- response-side caching (the write below is owned by commitEntityMerge)
    local action = {
        id = "xray_dedup_merge",
        text = _("Merge X-Ray entities"),
        context = "book",
        prompt = prompt_text,
        storage_key = "__SKIP__",
        whole_answer = true,  -- the answer becomes the entry's text (B1029)
        enable_web_search = false,
        skip_spoiler = true,  -- mechanical two-description rewrite; no posture nudge
        -- its prompt keeps the entries' own language: no line naming another (B891)
        skip_language_line = true,
        reasoning_config = "off",  -- a two-description rewrite needs no reasoning
        api_params = XrayDedup.API_PARAMS,
        builtin = true,
    }
    local config, bm = XrayMerge.buildHeadlessConfig(opts, payload)
    UIManager:show(Notification:new{ text = _("Merging entries…"), timeout = 2 })
    Dialogs.executeActionForResult(action, "", opts.ui, config, opts.plugin, bm,
        function(result, meta_or_err)
            if not result then
                on_finished(false, nil, T(_("AI merge failed: %1"), tostring(meta_or_err or "no response")))
                return
            end
            -- Refusal escape (round 18): the model may object that the pair
            -- is two DIFFERENT entities (echo-named characters) instead of
            -- being forced into a merge — turn that into a Never suggestion
            local refused, reason = XrayDedup.isDifferentEntitiesVerdict(result)
            if refused then
                local ActionCache = require("koassistant.artifacts.action_cache")
                local ConfirmBox = require("ui/widget/confirmbox")
                UIManager:show(ConfirmBox:new{
                    text = T(_("The AI thinks \"%1\" and \"%2\" are different entities and declined to merge them."),
                            pair.name_a, pair.name_b)
                        .. (reason and ("\n\n" .. reason) or "")
                        .. "\n\n" .. _("Mark the pair as never-merge?"),
                    ok_text = _("Never merge"),
                    ok_callback = function()
                        ActionCache.addNeverMergePair(opts.file, pair.name_a, pair.name_b, true)
                        UIManager:show(Notification:new{
                            text = T(_("\"%1\" and \"%2\" will stay separate"), pair.name_a, pair.name_b),
                        })
                        on_finished(true)
                    end,
                    cancel_text = _("Not now"),
                    cancel_callback = function()
                        on_finished(true)
                    end,
                })
                return
            end
            local desc = XrayDedup.cleanDescription(result)
            if not desc then
                on_finished(false, nil, _("AI merge failed: the model did not return a plain description."))
                return
            end
            local ok, err = commitEntityMerge(opts, state, pair, keep_side, desc)
            if ok then
                UIManager:show(Notification:new{
                    text = T(_("Merged \"%1\" into \"%2\""), drop_name, keep_name),
                })
            end
            on_finished(ok, ok, err)
        end)
end

-- ============================ UI flow ============================

local function reasonLabel(reason)
    if reason == "exact" then return _("same name") end
    if reason == "alias" then return _("shared alias") end
    if reason == "manual" then return _("picked manually") end
    return _("contained name")
end
-- The carried list's review (the X-Ray browser) names its reasons the same way
XrayDedup.reasonLabel = reasonLabel

--- Byte-safe snippet for pair previews (whitespace-collapsed, UTF-8 boundary
--- respected on the cut).
local function snippet(item)
    local d = type(item.description) == "string" and item.description or ""
    d = d:gsub("%s+", " ")
    if #d > 120 then
        d = d:sub(1, 117)
        -- back off a partial UTF-8 sequence at the cut
        while #d > 0 and d:byte(#d) >= 0x80 and d:byte(#d) < 0xC0 do
            d = d:sub(1, #d - 1)
        end
        if #d > 0 and d:byte(#d) >= 0xC0 then d = d:sub(1, #d - 1) end
        d = d .. "…"
    end
    return d
end
XrayDedup.snippet = snippet

--- Entry point: scan → pair list → per-pair Merge / AI merge / Never.
--- Operates on DISK truth. The X-Ray it is started from stays open under it:
--- its page is drawn anew after each merge (XrayBrowser:redrawLive; seeded
--- from an entry, on_merged does it).
--- @param opts table { file (required), ui, plugin, configuration (required),
---   title, author, manual_seed = { cat_key, name, id = its
---   number (XrayEntry.idOf; two entries may bear one name) },
---   on_merged(keep_name) = a seeded merge landed,
---   only = { [pairKey] = true }: the list begins with these pairs alone, the
---   ones the question that opened it counted, and has a row for all of them }
function XrayDedup.startFlow(opts)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local XrayParser = require("koassistant.xray.xray_parser")
    local InfoMessage = require("ui/widget/infomessage")
    local Notification = require("ui/widget/notification")
    local ButtonDialog = require("ui/widget/buttondialog")

    -- Cross-instance staleness: the AI-merge consent gate must see CURRENT
    -- settings (revoking text extraction in the other instance must bite here)
    if opts.plugin and opts.plugin.updateConfigFromSettings then
        opts.plugin:updateConfigFromSettings()
    end

    local state = { archived = false, only = opts.only }

    local function scan()
        local entry = ActionCache.getXrayCache(opts.file)
        if not entry or not entry.result then
            return { err = _("No main X-Ray found for this book.") }
        end
        local data = XrayParser.parse(entry.result)
        if not data or data.error then
            return { err = _("The main X-Ray is not in structured form. The duplicate scan needs a JSON X-Ray.") }
        end
        -- One sidecar read serves both the alias merge and the never list
        local user_aliases = ActionCache.getUserAliases(opts.file)
        if next(user_aliases) then
            XrayParser.mergeUserAliases(data, user_aliases)
        end
        local never = ActionCache.neverMergePairsFrom(user_aliases)
        local all, _cut, total = XrayDedup.findDuplicates(data, never, { all = true })
        local found = {}
        for _idx, pair in ipairs(state.only and all or {}) do
            if state.only[XrayDedup.pairKey(pair.name_a, pair.name_b)] then found[#found + 1] = pair end
        end
        if #found == 0 then state.only, found = nil, all end
        local count = #found
        for i = count, XrayDedup.MAX_PAIRS + 1, -1 do found[i] = nil end
        -- what the entries were made from, for words selected in their window
        state.kinds = require("koassistant.request.privacy_gates").stampedList(entry)
        -- data included for the manual-pair picker (T13)
        return { found = found, count = count, total = total, never = never, data = data }
    end

    local showList, showPairOptions, showNeverList, showManualPick  -- forward decls (mutually recursive)

    showPairOptions = function(pair)
        local XrayMerge = require("koassistant.xray.xray_merge")
        local dialog
        local rows = {}
        -- Merged: the review goes on in the list, an X-Ray open under it
        -- shows what is left. A Manage-seeded one-off ends here (the reader
        -- was never in the scan list, 2026-08-09): the entry page under the
        -- pick shows the kept entry
        local function landed(keep_name)
            if opts.manual_seed then
                if opts.on_merged then opts.on_merged(keep_name) end
                return
            end
            require("koassistant.xray.xray_browser"):redrawLive(opts.file)
            showList(true)
        end
        -- Nothing was merged: the list again (the pair is still in it; a
        -- seeded pick has its entry's page), and the reason over it until it
        -- is tapped
        local function failed(why)
            if not opts.manual_seed then showList(false) end
            require("koassistant.ui.dialogs").showRequestError(why)
        end
        local function afterCommit(ok, err, success_text, keep_name)
            if not ok then return failed(err) end
            UIManager:show(Notification:new{ text = success_text })
            landed(keep_name)
        end
        -- Back = where the pair came from: the seeded pick, or the list
        local function back()
            if opts.manual_seed then showManualPick(opts.manual_seed) else showList(false) end
        end
        local function mergeRow(keep_side)
            local keep_name = keep_side == "b" and pair.name_b or pair.name_a
            local drop_name = keep_side == "b" and pair.name_a or pair.name_b
            return {{
                text = T(_("Merge: keep \"%1\""), keep_name),
                align = "left",
                callback = function()
                    UIManager:close(dialog)
                    local ok, err = commitEntityMerge(opts, state, pair, keep_side, nil)
                    afterCommit(ok, err, T(_("Merged \"%1\" into \"%2\""), drop_name, keep_name), keep_name)
                end,
            }}
        end
        -- Deciding needs the WHOLE text — the title snippets clip at ~120
        -- chars (device ask 2026-08-14). Viewer opens ON TOP so Close lands
        -- back on this dialog.
        rows[#rows + 1] = {{
            text = _("Full descriptions…"),
            align = "left",
            callback = function()
                local TextViewer = require("ui/widget/textviewer")
                local function fullText(item)
                    for _i, f in ipairs({ "description", "definition", "significance", "summary" }) do
                        if type(item[f]) == "string" and item[f] ~= "" then return item[f] end
                    end
                    return _("(no description)")
                end
                local function block(name, item)
                    local head = name
                    if type(item.role) == "string" and item.role ~= "" then
                        head = head .. " (" .. item.role .. ")"
                    end
                    if type(item.aliases) == "table" and #item.aliases > 0 then
                        head = head .. "\n" .. T(_("Also known as: %1"), table.concat(item.aliases, ", "))
                    end
                    return head .. "\n\n" .. fullText(item)
                end
                local title = T(_("%1 ↔ %2"), pair.name_a, pair.name_b)
                local text = block(pair.name_a, pair.item_a)
                    .. "\n\n――――――――\n\n"
                    .. block(pair.name_b, pair.item_b)
                    -- Provenance is uniform by construction: the scan reads
                    -- only the installed X-Ray, never checkpoints/sections
                    .. "\n\n" .. _("Both entries are from your installed X-Ray.")
                UIManager:show(TextViewer:new{
                    title = title,
                    text = text,
                    _koassistant_window = { kind = "viewer", title = title, text = text, kinds = state.kinds },
                    justified = false,
                })
            end,
        }}
        -- Lossless mechanical merge (device ask 2026-08-14): the survivor
        -- keeps its own text with the other entry's appended as a labeled
        -- block — nothing paid, nothing lost; the next update's replace pass
        -- consolidates the prose
        local function mergeBothRow(keep_side, label)
            local keep_name = keep_side == "b" and pair.name_b or pair.name_a
            local drop_name = keep_side == "b" and pair.name_a or pair.name_b
            local keep_item = keep_side == "b" and pair.item_b or pair.item_a
            local drop_item = keep_side == "b" and pair.item_a or pair.item_b
            return {{
                text = label or T(_("Merge, keep both texts: \"%1\" first"), keep_name),
                align = "left",
                callback = function()
                    UIManager:close(dialog)
                    local combined = XrayDedup.keepBothText(
                        keep_item.description, drop_item.description, drop_name)
                    local ok, err = commitEntityMerge(opts, state, pair, keep_side, combined)
                    afterCommit(ok, err, T(_("Merged \"%1\" into \"%2\", both texts kept"), drop_name, keep_name), keep_name)
                end,
            }}
        end
        if pair.reason == "exact" then
            -- Identical names: two "keep X" rows would be indistinguishable —
            -- one row, keep-first (side "a" = the earlier entry)
            rows[#rows + 1] = {{
                text = _("Merge duplicates (keep the first entry)"),
                align = "left",
                callback = function()
                    UIManager:close(dialog)
                    local ok, err = commitEntityMerge(opts, state, pair, "a", nil)
                    afterCommit(ok, err, T(_("Merged duplicate \"%1\""), pair.name_a), pair.name_a)
                end,
            }}
            if AI_MERGE_CATEGORIES[pair.cat_key] then
                rows[#rows + 1] = mergeBothRow("a", _("Merge duplicates, keep both texts"))
            end
        else
            rows[#rows + 1] = mergeRow("a")
            rows[#rows + 1] = mergeRow("b")
            if AI_MERGE_CATEGORIES[pair.cat_key] then
                rows[#rows + 1] = mergeBothRow("a")
                rows[#rows + 1] = mergeBothRow("b")
            end
        end
        if AI_MERGE_CATEGORIES[pair.cat_key] then
            rows[#rows + 1] = {{
                text = T(_("AI merge: combined description, keep \"%1\""), pair.name_a),
                align = "left",
                callback = function()
                    UIManager:close(dialog)
                    -- Read-gate parity with the section merge: re-sending
                    -- text-derived artifact content needs extraction consent —
                    -- checked against CURRENT settings (the flow-open refresh
                    -- can be several merges old by now)
                    if opts.plugin and opts.plugin.updateConfigFromSettings then
                        opts.plugin:updateConfigFromSettings()
                    end
                    local entry = ActionCache.getXrayCache(opts.file)
                    -- The question before the request (B395 slice 5): the kinds
                    -- this X-Ray was built from, once for the review session; a
                    -- Never refuses with the door
                    XrayMerge.withDataAccess(opts,
                        { { file = opts.file, title = opts.title, entry = entry or {} } },
                        _("AI merge"), function(run_cfg)
                            opts.configuration = run_cfg
                            runAiMerge(opts, state, pair, "a", function(ok, merged, why)
                                if not ok then return failed(why) end
                                if merged then return landed(pair.name_a) end
                                if not opts.manual_seed then showList(true) end
                            end)
                        end, function() showPairOptions(pair) end)
                end,
            }}
        end
        rows[#rows + 1] = {{
            text = _("Never suggest this pair"),
            align = "left",
            callback = function()
                UIManager:close(dialog)
                -- Confirmed: the pair persists across regenerations and also
                -- steers the section-merge prompts
                local ConfirmBox = require("ui/widget/confirmbox")
                UIManager:show(ConfirmBox:new{
                    text = T(_("Never suggest merging \"%1\" and \"%2\"?\n\nThis is remembered for this book (you can undo it under \"Never-merge pairs\" in the duplicates list)."),
                        pair.name_a, pair.name_b),
                    ok_text = _("Never merge"),
                    ok_callback = function()
                        ActionCache.addNeverMergePair(opts.file, pair.name_a, pair.name_b, true)
                        UIManager:show(Notification:new{
                            text = T(_("\"%1\" and \"%2\" will stay separate"), pair.name_a, pair.name_b),
                        })
                        if not opts.manual_seed then showList(true) end
                    end,
                    cancel_callback = function()
                        showPairOptions(pair)
                    end,
                })
            end,
        }}
        rows[#rows + 1] = {{
            text = _("Back"),
            callback = function()
                UIManager:close(dialog)
                back()
            end,
        }}
        dialog = ButtonDialog:new{
            title = T(_("%1: %2"), pair.cat_label, reasonLabel(pair.reason)) .. "\n\n"
                .. pair.name_a .. ": " .. snippet(pair.item_a) .. "\n\n"
                .. pair.name_b .. ": " .. snippet(pair.item_b),
            buttons = rows,
            -- A tap outside is Back (B360)
            tap_close_callback = back,
        }
        UIManager:show(dialog)
    end

    -- Stored never-merge pairs: view + undo (a "Never" tap must not be
    -- permanent-with-no-recourse — gate finding)
    showNeverList = function(never)
        local dialog
        local rows = {}
        for _idx, pair in ipairs(never) do
            local captured = pair
            rows[#rows + 1] = {{
                text = T(_("%1 ↔ %2"), captured[1], captured[2]),
                align = "left",
                callback = function()
                    UIManager:close(dialog)
                    local ConfirmBox = require("ui/widget/confirmbox")
                    UIManager:show(ConfirmBox:new{
                        text = T(_("Allow suggesting \"%1\" and \"%2\" as duplicates again?"),
                            captured[1], captured[2]),
                        ok_text = _("Allow again"),
                        ok_callback = function()
                            ActionCache.removeNeverMergePair(opts.file, captured[1], captured[2])
                            showList(false)
                        end,
                        cancel_callback = function()
                            showList(false)
                        end,
                    })
                end,
            }}
        end
        rows[#rows + 1] = {{
            text = _("Back"),
            callback = function()
                UIManager:close(dialog)
                showList(false)
            end,
        }}
        dialog = ButtonDialog:new{
            title = _("Never-merge pairs: tap one to allow it again"),
            buttons = rows,
            tap_close_callback = function() showList(false) end,
        }
        UIManager:show(dialog)
    end

    -- Manual pairing (§7.4 T13): the scan heuristics are deliberately
    -- conservative ("Bob" vs "Robert" is invisible to them) — let the reader
    -- pick the two entries; the pair rides the normal Merge / AI merge / Never
    -- options with reason "manual". Category → entry A → entry B.
    -- seed (2026-08-09, Manage ▸ "Merge with another entry…"): {cat_key, name}
    -- pre-picks the category and entry A, jumping straight to the pair pick.
    showManualPick = function(seed)
        local res = scan()
        if res.err then
            UIManager:show(InfoMessage:new{ text = res.err, timeout = 4 })
            return
        end
        local cats = {}
        for _idx, cat in ipairs(XrayParser.getCategories(res.data or {})) do
            if takes(cat.key) and type(cat.items) == "table" then
                local named = 0
                for _i, item in ipairs(cat.items) do
                    if rawName(item) then named = named + 1 end
                end
                if named >= 2 then cats[#cats + 1] = cat end
            end
        end
        if #cats == 0 then
            UIManager:show(InfoMessage:new{
                text = _("No category has two named entries to merge."), timeout = 3 })
            return
        end
        local function pickEntry(cat, title, exclude_idx, on_pick)
            local dialog
            local rows = {}
            for i, item in ipairs(cat.items) do
                local nm = rawName(item)
                if i ~= exclude_idx and nm then
                    local ci, citem, cname = i, item, nm
                    rows[#rows + 1] = {{ text = cname, align = "left",
                        callback = function()
                            UIManager:close(dialog)
                            on_pick(ci, citem, cname)
                        end }}
                end
            end
            rows[#rows + 1] = {{ text = _("Cancel"),
                callback = function() UIManager:close(dialog) end }}
            dialog = ButtonDialog:new{ title = title, buttons = rows }
            UIManager:show(dialog)
        end
        if seed then
            local scat
            for _idx, cat in ipairs(cats) do
                if cat.key == seed.cat_key then
                    scat = cat
                    break
                end
            end
            if not scat then
                UIManager:show(InfoMessage:new{
                    text = _("No other named entries in this category to merge with."),
                    timeout = 3 })
                return
            end
            local sidx, sitem, seen_n = nil, nil, 0
            for i, it in ipairs(scat.items) do
                if rawName(it) == seed.name and (not seed.id or XrayEntry.idOf(it) == seed.id) then
                    seen_n = seen_n + 1
                    sidx, sitem = i, it
                end
            end
            if seen_n == 1 then
                pickEntry(scat, T(_("Pick the entry to pair with \"%1\""), seed.name), sidx,
                    function(ib, item_b, name_b)
                        showPairOptions({
                            cat_key = scat.key,
                            cat_label = scat.label or scat.key,
                            name_a = seed.name, name_b = name_b,
                            item_a = sitem, item_b = item_b,
                            idx_a = sidx, idx_b = ib,
                            reason = "manual",
                        })
                    end)
                return
            end
            -- Seed missing or ambiguous on disk — fall through to the full picker
        end
        local catdlg
        local cat_rows = {}
        for _idx, cat in ipairs(cats) do
            local ccat = cat
            cat_rows[#cat_rows + 1] = {{ text = ccat.label or ccat.key, align = "left",
                callback = function()
                    UIManager:close(catdlg)
                    pickEntry(ccat, _("Pick the entry to KEEP or merge into"), nil,
                        function(ia, item_a, name_a)
                            pickEntry(ccat, T(_("Pick the entry to pair with \"%1\""), name_a), ia,
                                function(ib, item_b, name_b)
                                    showPairOptions({
                                        cat_key = ccat.key,
                                        cat_label = ccat.label or ccat.key,
                                        name_a = name_a, name_b = name_b,
                                        item_a = item_a, item_b = item_b,
                                        idx_a = ia, idx_b = ib,
                                        reason = "manual",
                                    })
                                end)
                        end)
                end }}
        end
        cat_rows[#cat_rows + 1] = {{ text = _("Cancel"),
            callback = function() UIManager:close(catdlg) end }}
        catdlg = ButtonDialog:new{
            title = _("Merge entities manually: pick a category"),
            buttons = cat_rows,
        }
        UIManager:show(catdlg)
    end

    showList = function(after_change)
        local res = scan()
        if res.err then
            UIManager:show(InfoMessage:new{ text = res.err, timeout = 4 })
            return
        end
        local found = res.found
        if #found == 0 and #res.never == 0 then
            -- Not a bare InfoMessage: offer the manual picker right where the
            -- scan came up empty (T13)
            local empty
            empty = ButtonDialog:new{
                title = after_change and _("No more likely duplicates.")
                    or _("No likely duplicates found."),
                buttons = {
                    {{ text = _("Merge two entities manually…"),
                        callback = function()
                            UIManager:close(empty)
                            showManualPick()
                        end }},
                    {{ text = _("Close"),
                        callback = function() UIManager:close(empty) end }},
                },
            }
            UIManager:show(empty)
            return
        end
        local dialog
        local rows = {}
        for _idx, pair in ipairs(found) do
            local captured = pair
            rows[#rows + 1] = {{
                text = T(_("%1 ↔ %2 (%3)"), captured.name_a, captured.name_b,
                    reasonLabel(captured.reason)),
                align = "left",
                callback = function()
                    UIManager:close(dialog)
                    showPairOptions(captured)
                end,
            }}
        end
        if #found == 0 then
            rows[#rows + 1] = {{
                text = after_change and _("No more likely duplicates.")
                    or _("No likely duplicates found."),
                enabled = false,
            }}
        end
        if res.count > #found then
            rows[#rows + 1] = {{
                text = T(_("Showing the first %1: resolve some to see more"), #found),
                enabled = false,
            }}
        end
        if state.only and res.total > res.count then
            rows[#rows + 1] = {{
                text = T(_("All possible duplicates (%1)…"), res.total),
                align = "left",
                callback = function()
                    UIManager:close(dialog)
                    state.only = nil
                    showList(false)
                end,
            }}
        end
        if #res.never > 0 then
            rows[#rows + 1] = {{
                text = T(_("Never-merge pairs (%1)…"), #res.never),
                align = "left",
                callback = function()
                    UIManager:close(dialog)
                    showNeverList(res.never)
                end,
            }}
        end
        rows[#rows + 1] = {{
            text = _("Merge two entities manually…"), align = "left",
            callback = function()
                UIManager:close(dialog)
                showManualPick()
            end,
        }}
        rows[#rows + 1] = {{
            text = _("Close"),
            callback = function() UIManager:close(dialog) end,
        }}
        dialog = ButtonDialog:new{
            title = T(state.only and _("New possible duplicates (%1)") or _("Possible duplicate entities (%1)"), res.count),
            buttons = rows,
        }
        UIManager:show(dialog)
    end

    if opts.manual_seed then
        -- Manage ▸ "Merge with another entry…" — straight to the seeded pick
        showManualPick(opts.manual_seed)
    else
        showList(false)
    end
    logger.dbg("KOAssistant XrayDedup: scan started for", opts.file)
end

return XrayDedup
