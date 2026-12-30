--- X-Ray JSON parser and renderer
--- Pure data module: no UI dependencies.
--- Handles JSON parsing, markdown rendering, character search, and chapter matching.

local json = require("json")
local logger = require("koassistant.core.logger")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template
local JsonRepair = require("koassistant.core.json_repair")
local XrayEntry = require("koassistant.xray.xray_entry")
local WordForms = require("koassistant.xray.word_forms")

local XrayParser = {}

-- Arabic diacritics normalization constants (built once)
-- All use string.char() for Lua 5.1 compatibility (no \xNN escapes)
local ARABIC_QUICK_CHECK_D8 = string.char(0xD8)
local ARABIC_QUICK_CHECK_D9 = string.char(0xD9)
local ARABIC_QUICK_CHECK_DB = string.char(0xDB)
-- Tashkeel: U+064B-U+065F (fathah, dammah, kasrah, shadda, sukun, etc.)
local TASHKEEL_PAT = string.char(0xD9) .. "[" .. string.char(0x8B) .. "-" .. string.char(0x9F) .. "]"
-- Quranic annotation signs: U+0610-U+061A
local SIGN_PAT = string.char(0xD8) .. "[" .. string.char(0x90) .. "-" .. string.char(0x9A) .. "]"
-- Quranic marks: U+06D6-U+06DC
local QURAN_MARK_PAT1 = string.char(0xDB) .. "[" .. string.char(0x96) .. "-" .. string.char(0x9C) .. "]"
-- Extended Quranic marks: U+06DE-U+06ED (includes U+06E1 small sukun)
local QURAN_MARK_PAT2 = string.char(0xDB) .. "[" .. string.char(0x9E) .. "-" .. string.char(0xAD) .. "]"
-- Individual characters to strip/replace
local SUPERSCRIPT_ALEF = string.char(0xD9, 0xB0)  -- U+0670 (dagger alef → regular alef)
local TATWEEL          = string.char(0xD9, 0x80)   -- U+0640
local WORD_JOINER      = string.char(0xE2, 0x81, 0xA0) -- U+2060
-- Alef normalization: variants → regular alef (U+0627)
local ALEF             = string.char(0xD8, 0xA7)   -- U+0627 regular alef
local ALEF_WASLA       = string.char(0xD9, 0xB1)   -- U+0671
local ALEF_MADDA       = string.char(0xD8, 0xA2)   -- U+0622
local ALEF_HAMZA_ABOVE = string.char(0xD8, 0xA3)   -- U+0623
local ALEF_HAMZA_BELOW = string.char(0xD8, 0xA5)   -- U+0625
-- Tanwin fathah + alef: accusative ending ًا — strip before tashkeel removal
local TANWIN_FATHAH_ALEF = string.char(0xD9, 0x8B, 0xD8, 0xA7) -- U+064B + U+0627

--- Normalize Arabic text for fuzzy matching.
--- Strips diacritical marks (tashkeel), Quranic annotation marks,
--- and normalizes alef variants to regular alef.
--- No-op on non-Arabic text (fast byte check).
--- @param str string Input string (typically already lowered)
--- @return string Normalized string
function XrayParser.normalizeArabic(str)
    if not str or str == "" then return str end
    -- Quick check: skip if no Arabic-range leading bytes present
    if not str:find(ARABIC_QUICK_CHECK_D8, 1, true)
        and not str:find(ARABIC_QUICK_CHECK_D9, 1, true)
        and not str:find(ARABIC_QUICK_CHECK_DB, 1, true) then
        return str
    end
    -- Strip tanwin fathah + alef (accusative ending ًا) before tashkeel removal,
    -- so "نَارًا" normalizes to "نار" not "نارا"
    str = str:gsub(TANWIN_FATHAH_ALEF, "")
    -- Strip combining marks
    str = str:gsub(TASHKEEL_PAT, "")
    str = str:gsub(SIGN_PAT, "")
    str = str:gsub(QURAN_MARK_PAT1, "")
    str = str:gsub(QURAN_MARK_PAT2, "")
    str = str:gsub(SUPERSCRIPT_ALEF, ALEF)
    str = str:gsub(TATWEEL, "")
    str = str:gsub(WORD_JOINER, "")
    -- Normalize alef variants to regular alef
    str = str:gsub(ALEF_WASLA, ALEF)
    str = str:gsub(ALEF_MADDA, ALEF)
    str = str:gsub(ALEF_HAMZA_ABOVE, ALEF)
    str = str:gsub(ALEF_HAMZA_BELOW, ALEF)
    return str
end

--- Check whether a string contains Arabic script characters.
--- @param str string
--- @return boolean
function XrayParser.containsArabic(str)
    if not str then return false end
    -- Arabic block leading bytes: 0xD8 covers U+0600-U+063F, 0xD9 covers U+0640-U+067F
    return str:find(ARABIC_QUICK_CHECK_D8, 1, true) ~= nil
        or str:find(ARABIC_QUICK_CHECK_D9, 1, true) ~= nil
end

-- SRELL optional combining marks class: tashkeel + superscript alef +
-- Quranic signs + Quranic marks + tatweel + ZWJ/ZWNJ + word joiner
local SRELL_OPT_MARKS = "[\\u064B-\\u065F\\u0670\\u0610-\\u061A\\u06D6-\\u06ED\\u0640\\u200C-\\u200D\\u2060]*"
-- Alef variants: match any alef form in the document
local SRELL_ALEF_CLASS = "[\\u0627\\u0671\\u0622\\u0623\\u0625]"
-- Arabic definite article ال (UTF-8)
local AL_PREFIX = string.char(0xD8, 0xA7, 0xD9, 0x84)
local AL_PREFIX_LEN = #AL_PREFIX

--- Convert a normalized Arabic string to a SRELL regex with optional combining marks.
--- @param normalized string Already-normalized Arabic text
--- @return string regex SRELL regex pattern
local function arabicToRegex(normalized)
    local parts = {}
    local i = 1
    local len = #normalized

    while i <= len do
        local b = normalized:byte(i)
        if b < 128 then
            if b == 0x20 then
                parts[#parts + 1] = "\\s+"
            else
                local ch = normalized:sub(i, i)
                if ch:match("[%.%+%*%?%[%]%^%$%(%)%{%}%|\\]") then
                    parts[#parts + 1] = "\\" .. ch
                else
                    parts[#parts + 1] = ch
                end
            end
            i = i + 1
        elseif b >= 0xC0 and b < 0xE0 then
            local b2 = normalized:byte(i + 1)
            if not b2 then break end
            local cp = (b - 0xC0) * 64 + (b2 - 0x80)
            if cp >= 0x0600 and cp <= 0x06FF then
                if cp == 0x0627 then
                    -- Alef: optional group — dagger alef (U+0670) in Quranic text
                    -- is consumed by preceding OPT_MARKS, so the full alef letter
                    -- may be absent. Making it optional lets "الغاشية" match "ٱلۡغَٰشِيَةِ".
                    parts[#parts + 1] = "(?:" .. SRELL_ALEF_CLASS .. SRELL_OPT_MARKS .. ")?"
                else
                    parts[#parts + 1] = string.format("\\u%04X", cp) .. SRELL_OPT_MARKS
                end
            else
                parts[#parts + 1] = string.format("\\u%04X", cp)
            end
            i = i + 2
        elseif b >= 0xE0 and b < 0xF0 then
            local b2, b3 = normalized:byte(i + 1), normalized:byte(i + 2)
            if not b2 or not b3 then break end
            local cp = (b - 0xE0) * 4096 + (b2 - 0x80) * 64 + (b3 - 0x80)
            parts[#parts + 1] = string.format("\\u%04X", cp)
            i = i + 3
        elseif b >= 0xF0 then
            i = i + 4
        else
            i = i + 1
        end
    end

    return table.concat(parts)
end

--- Strip Arabic definite article ال from the beginning and after spaces.
--- @param normalized string Already-normalized Arabic text
--- @return string stripped Text with ال removed, or original if no ال found
local function stripArabicArticle(normalized)
    local stripped = normalized
    if stripped:sub(1, AL_PREFIX_LEN) == AL_PREFIX then
        stripped = stripped:sub(AL_PREFIX_LEN + 1)
    end
    stripped = stripped:gsub(" " .. AL_PREFIX, " ")
    return stripped
end

--- Build a diacritics-tolerant regex for searching Arabic text.
--- Converts an Arabic search term into a SRELL-compatible regex where each
--- Arabic letter is followed by an optional combining marks class, so that
--- "الفلق" matches "ٱلْفَلَقِ" in diacritized text.
--- Also includes an ال-stripped alternative so "النادي" matches "نَادِيَهُۥ".
--- Returns nil for non-Arabic terms (caller should use plain search).
--- @param term string The search term
--- @return string|nil regex SRELL regex pattern, or nil if not Arabic
function XrayParser.buildArabicSearchRegex(term)
    if not term or term == "" then return nil end
    if not XrayParser.containsArabic(term) then return nil end

    local normalized = XrayParser.normalizeArabic(term:lower())
    local regex = arabicToRegex(normalized)

    -- Also match without ال (definite article) on each word
    local stripped = stripArabicArticle(normalized)
    if stripped ~= normalized and #stripped > 4 then
        regex = regex .. "|" .. arabicToRegex(stripped)
    end

    return regex
end

-- AI responses sometimes return strings for array fields. Normalize to table.
local function ensure_array(val)
    if type(val) == "table" then return val end
    if type(val) == "string" and val ~= "" then return { val } end
    return nil
end

--- Detect whether a cache result string is JSON or legacy markdown
--- Checks for raw JSON, code-fenced JSON, and JSON preceded by text
--- @param result string The cached result text
--- @return boolean is_json True if result appears to be JSON
function XrayParser.isJSON(result)
    if type(result) ~= "string" then return false end
    -- Raw JSON starting with {
    if result:match("^%s*{") then return true end
    -- Code-fenced JSON (```json ... ``` or ``` { ... ```)
    if result:match("```json%s*{") or result:match("```%s*{") then return true end
    -- JSON embedded after some preamble text (look for { within first 200 chars)
    local first_brace = result:find("{")
    if first_brace and first_brace <= 200 then return true end
    return false
end

-- Known category keys for validating parsed X-Ray data
local FICTION_KEYS = { "characters", "locations", "themes", "lexicon", "timeline", "current_state", "conclusion" }
local NONFICTION_KEYS = { "key_figures", "locations", "core_concepts", "arguments", "terminology", "argument_development", "current_position", "conclusion" }
local ACADEMIC_KEYS = { "key_concepts", "foundations", "methodology", "findings", "referenced_works", "technical_terms", "figures_data", "current_position", "conclusion" }

-- Type inference order when the JSON carries no `type`: fiction, academic
-- (its unique keys come before nonfiction's), nonfiction — the original
-- first-match order. Keys present in MORE than one schema (`locations`,
-- `conclusion`, `current_position`) make the data valid but never decide
-- the type on their own: a nonfiction X-Ray without a type field used to
-- read as FICTION on its (empty) locations list alone, and every real
-- category then rendered empty (2026-09-02, the mock project pair).
local SCHEMA_KEYS = {
    { type = "fiction", keys = FICTION_KEYS },
    { type = "academic", keys = ACADEMIC_KEYS },
    { type = "nonfiction", keys = NONFICTION_KEYS },
}
local SHARED_KEYS = {}
do
    local seen = {}
    for _idx, spec in ipairs(SCHEMA_KEYS) do
        for _k, key in ipairs(spec.keys) do
            if seen[key] then SHARED_KEYS[key] = true end
            seen[key] = true
        end
    end
end

-- Build normalized key → canonical key map for fuzzy matching.
-- Normalizing = lowercase + strip separators (_, -, spaces).
-- Catches all variants: camelCase, PascalCase, kebab-case, concatenated, etc.
local CANONICAL_KEY_MAP = {}
local function normalizeKeyString(key)
    return key:lower():gsub("[_%- ]", "")
end
for _idx, key in ipairs(FICTION_KEYS) do
    CANONICAL_KEY_MAP[normalizeKeyString(key)] = key
end
for _idx, key in ipairs(NONFICTION_KEYS) do
    CANONICAL_KEY_MAP[normalizeKeyString(key)] = key
end
for _idx, key in ipairs(ACADEMIC_KEYS) do
    CANONICAL_KEY_MAP[normalizeKeyString(key)] = key
end

--- Normalize AI-hallucinated key variants to canonical names in-place.
--- Uses normalize-based matching: lowercase + strip separators → match canonical.
--- Unknown keys that don't match any canonical key are silently ignored.
--- @param data table Candidate parsed data
local function normalizeKeyAliases(data)
    if type(data) ~= "table" then return end
    local to_rename = {}
    for key, value in pairs(data) do
        if type(key) == "string" then
            local canonical = CANONICAL_KEY_MAP[normalizeKeyString(key)]
            if canonical and canonical ~= key and not data[canonical] then
                to_rename[key] = { canonical = canonical, value = value }
            end
        end
    end
    for old_key, info in pairs(to_rename) do
        data[info.canonical] = info.value
        data[old_key] = nil
    end
end

-- ============== Parse-time shape normalization (#90 field report) ==============
-- Weak models emit structurally creative JSON: objects where strings belong
-- ({"name": "X", "relationship": "friend"} inside connections), bare strings
-- where objects belong (a timeline of plain strings rendered every Story Arc
-- row as "Unknown"), maps where arrays belong, numbers for strings. Downstream
-- code concatenates these; a single table element crashed renderToMarkdown in
-- an update's on_complete — losing the merged result AND taking KOReader down
-- (issue #90 crash.log 2026-08-07). Normalize once at parse so every consumer
-- (render, browser rows, search, entity index) sees canonical shapes.
-- Well-formed data passes through unchanged; stored artifacts heal on read.

-- Best-effort string coercion for a value that should have been a string.
local function coerceText(val)
    if type(val) == "string" then return val end
    if type(val) == "number" then return tostring(val) end
    if type(val) == "table" then
        -- Objects: prefer the identity fields models actually emit
        local name
        for _idx, f in ipairs({ "name", "term", "event", "text", "title" }) do
            if type(val[f]) == "string" and val[f] ~= "" then
                name = val[f]
                break
            end
        end
        if name then
            local rel = type(val.relationship) == "string" and val.relationship ~= ""
                and val.relationship
                or type(val.role) == "string" and val.role ~= "" and val.role
            if rel then
                return name .. " (" .. rel .. ")"
            end
            return name
        end
        if type(val.description) == "string" and val.description ~= "" then
            return val.description
        end
        -- Last resort: join the object's string values (sorted — pairs order
        -- is nondeterministic and this must be stable across re-parses)
        local parts = {}
        for _k, v in pairs(val) do
            if type(v) == "string" and v ~= "" then parts[#parts + 1] = v end
        end
        table.sort(parts)
        if #parts > 0 then return table.concat(parts, " — ") end
    end
    return nil
end

-- Coerce a should-be-array-of-strings; nil when nothing survives.
local function coerceStringArray(val)
    if type(val) == "string" then
        return val ~= "" and { val } or nil
    end
    if type(val) ~= "table" then return nil end
    local out = {}
    for _idx, v in ipairs(val) do
        local s = coerceText(v)
        if s and s ~= "" then out[#out + 1] = s end
    end
    return #out > 0 and out or nil
end

-- Keep only well-formed background lines ({ source, text [, file] } — the
-- code-owned cross-book shape). Malformed lines are dropped, never coerced.
local function sanitizeBackground(val)
    if type(val) ~= "table" then return nil end
    local out = {}
    for _idx, b in ipairs(val) do
        if type(b) == "table" and type(b.text) == "string" and b.text ~= "" then
            out[#out + 1] = {
                source = type(b.source) == "string" and b.source ~= "" and b.source or "?",
                text = b.text,
                file = type(b.file) == "string" and b.file ~= "" and b.file or nil,
            }
        end
    end
    return #out > 0 and out or nil
end

-- Fields normalized on every entity/event item
local ITEM_STRING_FIELDS = { "name", "term", "event", "role", "identity", "description",
    "significance", "importance", "details", "definition", "evidence", "chapter" }
local ITEM_ARRAY_FIELDS = { "aliases", "connections", "references", "characters" }
-- Categories keyed by something other than `name`
local ENTITY_NAME_FIELD = {
    lexicon = "term", terminology = "term", technical_terms = "term",
    timeline = "event", argument_development = "event",
}
local SINGLETON_KEYS = { current_state = true, current_position = true, conclusion = true }
local SINGLETON_ARRAY_FIELDS = { "conflicts", "questions", "questions_addressed",
    "building_toward", "resolutions", "themes_resolved", "key_findings", "implications" }

-- Japanese separators (#90, 2026-09-09): the source text writes the parts of
-- a foreign name with the katakana middle dot (ミラ・エル・ソーン); models
-- sometimes emit "_" or "-" in its place, even mixing the two inside one
-- name, so one person lands under two spellings no exact key reconciles. An
-- underscore or hyphen BETWEEN two kana is never source spelling, so it is
-- restored to the dot at the parse chokepoint (names, terms, aliases,
-- connections, carried stubs) and every exact-name key downstream agrees.
-- Han-only names stay untouched: the right separator differs between
-- Japanese (・) and Chinese (·) text. Idempotent.
local KANA = "\227[\129-\131][\128-\191]" -- U+3041..U+30FF, hiragana + katakana
local KANA_SEPARATOR = "(" .. KANA .. ")[_%-](" .. KANA .. ")"
local function repairSeparators(s)
    if type(s) ~= "string" or not s:find("[_%-]") then return s end
    local out, n = s, 0
    repeat
        out, n = out:gsub(KANA_SEPARATOR, "%1\227\131\187%2")
    until n == 0
    return out
end
XrayParser.repairName = repairSeparators

-- Repaired aliases dedupe case-insensitively (four "_" spellings collapse
-- onto one dotted form) and drop the entry's own name (a model habit that
-- read "Other names: <the name itself>")
local function repairAliases(name, aliases)
    if type(aliases) ~= "table" then return aliases end
    local out, seen = {}, {}
    if type(name) == "string" then seen[name:lower()] = true end
    for _idx, a in ipairs(aliases) do
        if type(a) == "string" then
            a = repairSeparators(a)
            local k = a:lower()
            if a ~= "" and not seen[k] then
                seen[k] = true
                out[#out + 1] = a
            end
        end
    end
    return out
end

-- Edge punctuation a selection drags along. CJK text puts no space before
-- its stops, so a selected name usually arrives as "name。" or "name." and
-- the lookup then searched for the stop too (#90 device round 2026-09-09).
-- A word of a PDF, and one a model read from a picture of a page, bring the
-- mark that touches them in any script: "القرن،" (B1040).
-- ASCII %p plus the common CJK / typographic marks; never "・" (part of names).
local EDGE_MARKS = {
    "\227\128\130", "\227\128\129", "\227\128\140", "\227\128\141", "\227\128\142", "\227\128\143",
    "\227\128\144", "\227\128\145", "\239\188\129", "\239\188\159", "\239\188\136", "\239\188\137",
    "\239\188\140", "\239\188\154", "\239\188\155", "\226\128\166", "\226\128\156", "\226\128\157",
    "\226\128\152", "\226\128\153", "\226\128\147", "\226\128\148",
    "\194\171", "\194\187", "\226\128\185", "\226\128\186", "\226\128\158", "\226\128\154",  -- « » ‹ › „ ‚
    "\194\161", "\194\191",                                                                -- ¡ ¿
    "\216\140", "\216\155", "\216\159", "\219\148", "\239\180\190", "\239\180\191",        -- ، ؛ ؟ ۔ ﴾ ﴿
    "\224\165\164", "\224\165\165",                                                        -- । ॥
}
function XrayParser.trimEdgePunctuation(s)
    if type(s) ~= "string" then return s end
    s = s:gsub("%s+", " ")
    s = s:match("^%s*(.-)%s*$") or ""
    local changed = true
    while changed and s ~= "" do
        changed = false
        local stripped = s:gsub("^%p+", ""):gsub("%p+$", "")
        if stripped ~= s then s, changed = stripped, true end
        for _idx, m in ipairs(EDGE_MARKS) do
            while s:sub(1, #m) == m do s, changed = s:sub(#m + 1), true end
            while #s >= #m and s:sub(-#m) == m do s, changed = s:sub(1, -#m - 1), true end
        end
        s = s:match("^%s*(.-)%s*$") or ""
    end
    return s
end

local function normalizeItem(item, name_field)
    if type(item) == "string" then
        if item == "" then return nil end
        return { [name_field] = item }
    end
    if type(item) ~= "table" then return nil end
    for _idx, f in ipairs(ITEM_STRING_FIELDS) do
        if item[f] ~= nil and type(item[f]) ~= "string" then
            item[f] = coerceText(item[f])
        end
    end
    for _idx, f in ipairs(ITEM_ARRAY_FIELDS) do
        if item[f] ~= nil then
            item[f] = coerceStringArray(item[f])
        end
    end
    if item.background ~= nil then
        item.background = sanitizeBackground(item.background)
    end
    item.name = repairSeparators(item.name)
    item.term = repairSeparators(item.term)
    if type(item.connections) == "table" then
        for i, v in ipairs(item.connections) do item.connections[i] = repairSeparators(v) end
    end
    item.aliases = repairAliases(item[name_field], item.aliases)
    return item
end

--- Normalize category shapes in-place. Idempotent; runs on every successful
--- parse (fresh responses AND stored artifacts). `__dormant` is deliberately
--- untouched — it is code-owned and never model-shaped.
--- @param data table Parsed X-Ray data (mutated)
local function normalizeShapes(data)
    if type(data) ~= "table" then return end
    -- reader_engagement is REMOVED as a feature (maintainer 2026-08-18): the
    -- X-Ray no longer requests, stores, or shows the section. Legacy artifacts
    -- still carry it; stripping at the parse chokepoint makes every consumer
    -- blind to it at once, and the next write persists the removal.
    data.reader_engagement = nil
    local seen = {}
    for _i, list in ipairs({ FICTION_KEYS, NONFICTION_KEYS, ACADEMIC_KEYS }) do
        for _j, key in ipairs(list) do
            if not seen[key] then
                seen[key] = true
                local val = data[key]
                if SINGLETON_KEYS[key] then
                    if type(val) == "string" and val ~= "" then
                        val = { summary = val }
                        data[key] = val
                    end
                    if type(val) == "table" then
                        if val.summary ~= nil and type(val.summary) ~= "string" then
                            val.summary = coerceText(val.summary)
                        end
                        for _k, f in ipairs(SINGLETON_ARRAY_FIELDS) do
                            if val[f] ~= nil then val[f] = coerceStringArray(val[f]) end
                        end
                    end
                elseif type(val) == "table" then
                    -- Entity/event array category
                    local name_field = ENTITY_NAME_FIELD[key] or "name"
                    -- (one entry where the list belongs)
                    if #val == 0 and (type(val[name_field]) == "string" or type(val.name) == "string") then
                        val = { val }
                    end
                    local out = {}
                    for _n, item in ipairs(val) do
                        local norm = normalizeItem(item, name_field)
                        if norm then out[#out + 1] = norm end
                    end
                    -- Map-instead-of-array salvage ({"Name": {...}, ...}):
                    -- entries keyed by entity name, no array part at all
                    if #out == 0 and next(val) ~= nil then
                        local names = {}
                        for k, v in pairs(val) do
                            if type(k) == "string" and k ~= "" and type(v) == "table" then
                                names[#names + 1] = k
                            end
                        end
                        table.sort(names)
                        for _n, k in ipairs(names) do
                            local v = val[k]
                            if type(v[name_field]) ~= "string" or v[name_field] == "" then
                                v[name_field] = k
                            end
                            local norm = normalizeItem(v, name_field)
                            if norm then out[#out + 1] = norm end
                        end
                    end
                    data[key] = out
                else
                    -- ("none", null: what is no list holds no entry)
                    data[key] = nil
                end
            end
        end
    end
    -- Cross-book merge deltas: background_updates pairs
    if type(data.background_updates) == "table" then
        local out = {}
        for _n, upd in ipairs(data.background_updates) do
            if type(upd) == "table" then
                if upd.name ~= nil and type(upd.name) ~= "string" then
                    upd.name = coerceText(upd.name)
                end
                if upd.background ~= nil and type(upd.background) ~= "string" then
                    upd.background = coerceText(upd.background)
                end
                if upd.aliases ~= nil then
                    upd.aliases = coerceStringArray(upd.aliases)
                end
                out[#out + 1] = upd
            end
        end
        data.background_updates = out
    end
    -- Carried stubs: the shape stays code-owned, but their names came from
    -- other books' model output and get the same separator repair
    local ledger = data["__dormant"]
    if type(ledger) == "table" then
        for _n, stub in ipairs(ledger) do
            if type(stub) == "table" then
                stub.name = repairSeparators(stub.name)
                stub.aliases = repairAliases(stub.name, stub.aliases)
            end
        end
        -- One row per carried entity on every READ (device 2026-09-09: a
        -- write-time-only fold left the list wrong until something wrote)
        XrayParser.foldLedger(data)
    end
end

--- The error a model states, as a text ("error": null or "" is none).
local function errorOf(data)
    local said = coerceText(data.error)
    data.error = said ~= "" and said or nil
    return data.error
end

--- Check if a table looks like valid X-Ray data (has at least one recognized category key)
--- Also infers and sets the type field if missing.
--- @param data table Candidate parsed data
--- @return boolean valid True if data has recognized X-Ray structure
local function isValidXrayData(data)
    if type(data) ~= "table" then return false end
    -- Check for error response
    if errorOf(data) then return true end
    -- Normalize common key variants before checking
    normalizeKeyAliases(data)
    -- Cross-book merge deltas (item 44) may carry ONLY mechanical background
    -- updates — recognize them so such a delta parses without a category key
    if type(data.background_updates) == "table" then return true end
    -- Schema-unique keys decide the type; shared keys only count as
    -- structure (see SCHEMA_KEYS / SHARED_KEYS)
    local inferred
    for _pass = 1, 2 do
        for _idx, spec in ipairs(SCHEMA_KEYS) do
            for _k, key in ipairs(spec.keys) do
                if data[key] and (_pass == 2 or not SHARED_KEYS[key]) then
                    inferred = spec.type
                    break
                end
            end
            if inferred then break end
        end
        if inferred then break end
    end
    if not inferred then return false end
    if not data.type then data.type = inferred end
    return true
end

--- Attempt to extract valid JSON from a potentially wrapped response
--- Tries: raw decode, code fence stripping, first-brace-to-last-brace extraction
--- @param text string The raw AI response
--- @param isValid function Whether a decoded table is what the caller asked for
--- @return table|nil data Parsed Lua table, or nil on failure
--- @return string|nil err Error message if all attempts failed
local function decodeAnswer(text, isValid)
    if type(text) ~= "string" or text == "" then
        return nil, "empty input"
    end

    -- Attempt 1: direct decode.
    -- `decode_err` carries the LAST decode failure so callers can say WHY a
    -- response was rejected. Three checkpoint builds died on "not valid JSON"
    -- with no further detail on 2026-08-18, and the message conflates two very
    -- different failures: a genuine syntax error, and a decode that SUCCEEDED
    -- whose object carried no recognized X-Ray key (isValidXrayData).
    local decode_err
    local ok, data = pcall(json.decode, text)
    if ok and isValid(data) then
        return data, nil
    end
    decode_err = (not ok) and tostring(data)
        or "decoded, but no recognized X-Ray key (isValidXrayData)"

    -- Attempt 2: strip markdown code fences (find-based to cross newlines)
    local fence_open = text:find("```json%s*\n") or text:find("```%s*\n")
    local content_start
    if fence_open then
        content_start = text:find("\n", fence_open) + 1
        -- Find the LAST ``` after the opening fence (handles trailing text after fence)
        local fence_close
        local search_pos = content_start
        while true do
            local pos = text:find("\n%s*```", search_pos)
            if pos then
                fence_close = pos
                search_pos = pos + 4
            else
                break
            end
        end
        if fence_close then
            local stripped = text:sub(content_start, fence_close - 1)
            ok, data = pcall(json.decode, stripped)
            if ok and isValid(data) then
                return data, nil
            end
            decode_err = (not ok) and ("fenced: " .. tostring(data))
                or "fenced: decoded, but no recognized X-Ray key"
        end
    end

    -- Attempt 3: extract from first { to last }
    -- If code fence was found, start after it (skip thinking text braces before fence)
    local first_brace = text:find("{", content_start or 1)
    -- Scan backwards (Lua's .* doesn't cross newlines)
    local last_brace
    for i = #text, 1, -1 do
        if text:byte(i) == 125 then -- }
            last_brace = i
            break
        end
    end
    local extracted
    if first_brace and last_brace and last_brace > first_brace then
        extracted = text:sub(first_brace, last_brace)
        ok, data = pcall(json.decode, extracted)
        if ok and isValid(data) then
            return data, nil
        end
    end

    -- Attempt 4: repair unescaped inner double quotes (a model can leave a raw " inside a
    -- description or alias), then retry the best candidate. Only reached after strict parsing
    -- failed, so it can't make a parseable response worse.
    local candidate = extracted or text
    ok, data = pcall(json.decode, JsonRepair.escapeInnerQuotes(candidate))
    if ok and isValid(data) then
        logger.dbg("XrayParser: parsed via unescaped-quote repair")
        return data, nil
    end

    -- Attempt 4b: a key missing its opening quote (`themes_resolved": [`), a
    -- one-character defect that failed a whole 166K-token build on 2026-08-25.
    -- Line-anchored, so it never touches string contents; layered with the
    -- quote repair for responses carrying both.
    local keyed = JsonRepair.quoteBareKeys(candidate)
    if keyed ~= candidate then
        ok, data = pcall(json.decode, keyed)
        if not (ok and isValid(data)) then
            ok, data = pcall(json.decode, JsonRepair.escapeInnerQuotes(keyed))
        end
        if ok and isValid(data) then
            logger.dbg("XrayParser: parsed via bare-key repair")
            return data, nil
        end
        candidate = keyed
    end

    -- Attempt 5: drop stray closing braces/brackets (2026-08-18, from a live
    -- rejected checkpoint rung): one extra `}`/`]` in an otherwise-valid
    -- response crashes the bundled decoder with the state.lua:81 'active'
    -- error rather than a syntax message. Same only-after-strict-failure rule
    -- as attempt 4; the quote repair is layered on top for responses carrying
    -- both defects.
    local rebalanced = JsonRepair.dropExtraClosers(candidate)
    if rebalanced == candidate then
        -- Not over-closed; try the mirror defect (complete document, closers
        -- missing at the end — the "Unclosed elements present" class).
        rebalanced = JsonRepair.closeUnclosed(candidate)
    end
    if rebalanced ~= candidate then
        ok, data = pcall(json.decode, rebalanced)
        if not (ok and isValid(data)) then
            ok, data = pcall(json.decode, JsonRepair.escapeInnerQuotes(rebalanced))
        end
        if ok and isValid(data) then
            logger.dbg("XrayParser: parsed via bracket-balance repair")
            return data, nil
        end
    end

    return nil, decode_err or "failed to parse JSON from response"
end

--- Read a whole X-Ray (an answer or a stored one).
--- Accepts any table with recognized X-Ray category keys (type field inferred if missing).
--- @param text string
--- @return table|nil data Parsed Lua table, or nil on failure
--- @return string|nil err Error message if all attempts failed
function XrayParser.parse(text)
    local data, err = decodeAnswer(text, isValidXrayData)
    if data then normalizeShapes(data) end
    return data, err
end

-- The keys of an update's answer (xray_update.lua asks for them) beside the
-- X-Ray's own
local UPDATE_KEYS = {}
for _idx, key in ipairs({ "new", "developments", "changed", "links", "add", "describe", "identity",
    "rename", "same", "apart" }) do
    UPDATE_KEYS[key] = true
end

--- Is a decoded table an update's answer? An empty object is one: nothing new.
local function isUpdateAnswer(data)
    if type(data) ~= "table" then return false end
    -- A key with a space beside it is the key without it
    local spaced = {}
    for key in pairs(data) do
        if type(key) == "string" and (key:find("^%s") or key:find("%s$")) then spaced[#spaced + 1] = key end
    end
    for _idx, key in ipairs(spaced) do
        local bare = key:match("^%s*(.-)%s*$")
        if data[bare] == nil then data[bare] = data[key] end
        data[key] = nil
    end
    if errorOf(data) or next(data) == nil then return true end
    normalizeKeyAliases(data)
    for key in pairs(data) do
        if UPDATE_KEYS[key] or key == "type" then return true end
        for _idx, spec in ipairs(SCHEMA_KEYS) do
            for _k, known in ipairs(spec.keys) do
                if key == known then return true end
            end
        end
    end
    return false
end

-- What an update's list says of an entry, where a model gives it as a map
-- from the ids ("developments": {"3": "..."})
local UPDATE_FIELD = { developments = "now", changed = "identity", describe = "description",
    identity = "identity", rename = "name", add = "aliases" }
-- ... and the texts that may come as a list of sentences
local UPDATE_TEXTS = { "now", "identity", "description" }

--- A bracket left out after the status or after "new" leaves the keys that
--- follow inside it (the repair closes it at the answer's end): they come out.
local function liftNested(delta)
    local function lift(from, belongs)
        local inside = type(delta[from]) == "table" and #delta[from] == 0 and delta[from] or {}
        local found = {}
        for key, v in pairs(inside) do
            if type(v) == "table" and delta[key] == nil and belongs(key, v) then found[#found + 1] = key end
        end
        for _idx, key in ipairs(found) do delta[key], inside[key] = inside[key], nil end
    end
    for status in pairs(SINGLETON_KEYS) do
        lift(status, function(key, v)
            return UPDATE_KEYS[key] or type(v[1]) == "table" and CANONICAL_KEY_MAP[normalizeKeyString(tostring(key))]
        end)
    end
    lift("new", function(key) return UPDATE_KEYS[key] or SINGLETON_KEYS[key] end)
end

--- "developments": {"3": "..."} as the list it stands for (nil for an object
--- that is no such map).
local function listFromMap(map, field)
    local ids = {}
    for key in pairs(map) do
        if type(key) ~= "string" or not key:find("^%s*%[?%d+%]?%s*$") then return nil end
        ids[#ids + 1] = key
    end
    table.sort(ids, function(a, b) return tonumber(a:match("%d+")) < tonumber(b:match("%d+")) end)
    local out = {}
    for _idx, id in ipairs(ids) do
        local v = map[id]
        if type(v) ~= "table" or #v > 0 then v = field and { [field] = v } or {} end
        if v.id == nil then v.id = id end
        out[#out + 1] = v
    end
    return out
end

--- Is a table an entry, not a holder of entries?
local function isEntry(v) return type(v.name) == "string" or type(v.term) == "string" end

--- "new" as a list: of such objects, or of the entries themselves, each with
--- its category in a field.
local function newFromList(list)
    local whole = {}
    local function put(key, item)
        whole[key] = whole[key] or {}
        table.insert(whole[key], item)
    end
    for _idx, part in ipairs(list) do
        part = type(part) == "table" and part or {}
        if isEntry(part) then
            local cat = part.category or part.list or part.type
            local key = type(cat) == "string" and (CANONICAL_KEY_MAP[normalizeKeyString(cat)]
                or CANONICAL_KEY_MAP[normalizeKeyString(cat) .. "s"])
            part.category, part.list, part.type = nil, nil, nil
            if key then put(key, part) end
        else
            for key, items in pairs(part) do
                if type(items) == "table" and isEntry(items) then items = { items } end
                for _k, item in ipairs(type(items) == "table" and items or {}) do put(key, item) end
            end
        end
    end
    return whole
end

--- Read an update's answer (xray_update.lua): what is new, what changed, by
--- the entries' ids. The lists of new entries get every parse's repairs, so do
--- the status and the events; what models make of the asked shapes (a single
--- object or a map from the ids where a list belongs, a list of sentences for
--- a text) is brought into them here.
--- @param text string The raw answer
--- @return table|nil delta, string|nil err
function XrayParser.parseUpdate(text)
    local delta, err = decodeAnswer(text, isUpdateAnswer)
    -- Two brackets where one belongs (of an answer that begins with them the
    -- decoder makes an empty object)
    if type(text) == "string" and (not delta or next(delta) == nil) and text:find("{%s*{") then
        delta = decodeAnswer((text:gsub("{%s*{", "{", 1)), isUpdateAnswer) or delta
    end
    if not delta then return nil, err end
    XrayEntry.strip(delta)
    if type(delta.new) == "table" then
        if isEntry(delta.new) then delta.new = { delta.new } end
        if #delta.new > 0 then delta.new = newFromList(delta.new) end
    end
    liftNested(delta)
    for key in pairs(UPDATE_KEYS) do
        local v = delta[key]
        if type(v) ~= "table" then
            delta[key] = nil
        elseif key == "same" or key == "apart" then
            if next(v) ~= nil and type(v[1]) ~= "table" then delta[key] = { v } end
        elseif key ~= "new" and next(v) ~= nil then
            local whole = {}
            for _idx, item in ipairs(#v > 0 and v or { v }) do
                for _j, one in ipairs(type(item) == "table" and (listFromMap(item, UPDATE_FIELD[key]) or { item }) or {}) do
                    for _k, field in ipairs(UPDATE_TEXTS) do
                        if type(one[field]) == "table" then
                            local said = coerceStringArray(one[field])
                            one[field] = said and table.concat(said, " ") or nil
                        end
                    end
                    whole[#whole + 1] = one
                end
            end
            delta[key] = whole
        end
    end
    if type(delta.new) == "table" then
        normalizeKeyAliases(delta.new)
        normalizeShapes(delta.new)
    end
    normalizeShapes(delta)
    return delta
end

--- True when a model response is well-formed JSON that carries NO X-Ray
--- content — `{}`, `{"background_updates": []}`, `{"characters": []}`, or any
--- object whose every value is an empty table/string. Round 28 (#90 device
--- report: merging two unrelated books reported "response is not a valid
--- X-Ray JSON structure"): for the cross-book merge an empty delta is the
--- CORRECT answer for books that share nothing, but `{}` fails
--- isValidXrayData (no recognized key) and so was indistinguishable from
--- garbage. Callers use this to tell "nothing to merge" from "bad response".
--- @param text string Raw model output
--- @return boolean
function XrayParser.isEmptyDelta(text)
    if type(text) ~= "string" or text == "" then return false end
    local candidate = text
    -- Same fence tolerance as parse()
    local fence_open = text:find("```json%s*\n") or text:find("```%s*\n")
    if fence_open then
        local content_start = text:find("\n", fence_open)
        if content_start then
            local rest = text:sub(content_start + 1)
            local fence_close = rest:find("```")
            candidate = fence_close and rest:sub(1, fence_close - 1) or rest
        end
    end
    local first_brace = candidate:find("{")
    local last_brace
    for i = #candidate, 1, -1 do
        if candidate:byte(i) == 125 then last_brace = i break end
    end
    if not (first_brace and last_brace and last_brace > first_brace) then return false end
    local ok, data = pcall(json.decode, candidate:sub(first_brace, last_brace))
    if not ok or type(data) ~= "table" then return false end
    for _key, value in pairs(data) do
        if type(value) == "table" then
            if next(value) ~= nil then return false end
        elseif type(value) == "string" then
            if value ~= "" then return false end
        elseif value ~= nil then
            return false
        end
    end
    return true
end

--- Check if X-Ray data is fiction type
--- Falls back to key-based detection if type field is missing
--- @param data table Parsed X-Ray data
--- @return boolean
function XrayParser.isFiction(data)
    if data.type then return data.type == "fiction" end
    -- Infer from keys: fiction has "characters", nonfiction has "key_figures"
    return data.characters ~= nil
end

--- Check if X-Ray data is academic type
--- Falls back to key-based detection if type field is missing
--- @param data table Parsed X-Ray data
--- @return boolean
function XrayParser.isAcademic(data)
    if data.type then return data.type == "academic" end
    -- Infer from keys: academic has "key_concepts" and "methodology"
    return data.key_concepts ~= nil and data.methodology ~= nil
end

--- Get the key used for characters/figures in this X-Ray type
--- @param data table Parsed X-Ray data
--- @return string key "characters" for fiction, "key_figures" for non-fiction
function XrayParser.getCharacterKey(data)
    return XrayParser.isFiction(data) and "characters" or "key_figures"
end

--- Get characters/figures array from X-Ray data
--- @param data table Parsed X-Ray data
--- @return table characters Array of character/figure entries
function XrayParser.getCharacters(data)
    local key = XrayParser.getCharacterKey(data)
    return data[key] or {}
end

local category_label_cache
--- Localized label for a category key ("characters" -> Cast). Scans this
--- artifact's own type first, then the other type maps (a carried stub can
--- hold a category from another book type — project groups bridge fiction
--- and non-fiction); falls back to the key itself. (S1, ref #90.)
--- @param data table|nil Parsed X-Ray data (for the type-local label)
--- @param key string Category key
--- @return string label
function XrayParser.categoryLabel(data, key)
    if type(key) ~= "string" or key == "" then return "" end
    if type(data) == "table" then
        for _idx, cat in ipairs(XrayParser.getCategories(data) or {}) do
            if cat.key == key then return cat.label end
        end
    end
    if not category_label_cache then
        category_label_cache = {}
        for _idx, shape in ipairs({ { type = "fiction" }, { type = "nonfiction" }, { type = "academic" } }) do
            for _idx2, cat in ipairs(XrayParser.getCategories(shape) or {}) do
                if category_label_cache[cat.key] == nil then
                    category_label_cache[cat.key] = cat.label
                end
            end
        end
    end
    return category_label_cache[key] or key
end

--- Get the searchable name for an item (name, term, or event depending on type)
--- @param item table An X-Ray item entry
--- @return string|nil name The name to search for, or nil
local function getItemSearchName(item)
    return item.name or item.term or item.event
end

--- The other names of an entry, for asking who it is. A view's `aliases` are
--- the ones looked for in the text; a name the reader set to not matched
--- stands beside them (`_aside`, overlayEntry) and is the entry's all the same:
--- its connections, its history, its pictures and other books know it by it.
--- @param item table
--- @return table names
function XrayParser.otherNames(item)
    local out = {}
    local function take(list)
        for _idx, name in ipairs(list or {}) do
            if type(name) == "string" and name ~= "" then out[#out + 1] = name end
        end
    end
    take(ensure_array(item.aliases))
    take(item._aside)
    return out
end

--- Count occurrences of a single item (name + aliases) in normalized text.
--- The one matcher (matchTermSet + occurrencesIn): spans of every form,
--- overlapping ones merged (union semantics, same as regex OR), hits inside
--- another entity's longer form dropped.
--- @param item table An X-Ray item entry (must have name/term/event and optionally aliases)
--- @param text_lower string matchNormalize'd text (plain lowered text works for Latin)
--- @param exclude_handles table|nil XrayParser.containingMatchHandles output: spans inside an
---   occurrence of another entity's longer handle are not counted (B266)
--- @param keep string|nil the text through matchNormalizeKeepCase (capitals only, B533 S2)
--- @return number count Unique match count across name and all aliases (0 if not found or name ≤2 chars)
function XrayParser.countItemOccurrences(item, text_lower, exclude_handles, keep)
    if type(text_lower) ~= "string" or text_lower == "" then return 0 end
    local set = XrayParser.matchTermSet(item)
    if not set then return 0 end
    return #XrayParser.occurrencesIn(text_lower, set, exclude_handles, keep)
end

--- Singleton categories not useful for chapter text matching
local SINGLETON_CATEGORIES = {
    current_state = true,
    current_position = true,
    reader_engagement = true,
    conclusion = true,
}

--- Categories excluded from chapter text matching
--- Event-based categories have descriptive phrases as "names" (not searchable entity names),
--- which produces misleading counts (e.g., "Chapter 5 describes..." matching common words)
local TEXT_MATCH_EXCLUDED = {
    current_state = true,
    current_position = true,
    reader_engagement = true,
    conclusion = true,
    arguments = true,
    argument_development = true,
    timeline = true,
    findings = true,
    figures_data = true,
}
-- Exported: the marks scan's rebuild diagnostics tally what this gate
-- skipped (slice 2 round 5)
XrayParser.TEXT_MATCH_EXCLUDED = TEXT_MATCH_EXCLUDED

--- The reading of a connection/reference string over one X-Ray, as a function
--- that can be asked many times: the names are folded once, so resolving every
--- link of every entry (linkIndex) costs one pass over the X-Ray and not one per
--- string. resolveConnection is this resolver built for a single string; the
--- rule itself lives here alone.
--- In an X-Ray that is updated entry by entry (xray_entry.lua) a string has the
--- id of the entry it means beside it: handed that id, the resolver finds the
--- right one of two entries of one name (as long as the string names it).
--- @param data table Parsed X-Ray data
--- @return function resolve(connection_string, id) -> { item, category_key, name_portion, relationship } | nil
function XrayParser.connectionResolver(data)
    local normalize = XrayParser.normalizeArabic

    -- Every item of every category but the singletons (current_state,
    -- current_position, reader_engagement, conclusion), in the categories' order:
    -- the first entry that fits wins, at every step below.
    local searchable = {}
    for _idx, cat in ipairs(XrayParser.getCategories(data)) do
        if not SINGLETON_CATEGORIES[cat.key] then
            for _idx2, item in ipairs(cat.items) do
                searchable[#searchable + 1] = { item = item, category_key = cat.key }
            end
        end
    end

    -- A name is folded when a walk first reaches it and kept for the next walk.
    local names, folded_to = {}, 0
    local function foldedName(n)
        if n > folded_to then
            local item_name = getItemSearchName(searchable[n].item)
            names[n] = type(item_name) == "string" and normalize(item_name:lower()) or false
            folded_to = n
        end
        return names[n]
    end

    -- The entry of a folded name. A resolver asked once walks the names, folding
    -- only as far as it gets (most links name one of the first entries); asked
    -- again, it builds a lookup table and every later string is one lookup.
    local asked, by_name = 0, nil
    local function nameOwner(key)
        if asked < 2 then
            for n = 1, #searchable do
                if foldedName(n) == key then return searchable[n] end
            end
            return nil
        end
        if not by_name then
            by_name = {}
            for n = 1, #searchable do
                local folded = foldedName(n)
                if folded and by_name[folded] == nil then by_name[folded] = searchable[n] end
            end
        end
        return by_name[key]
    end

    -- Aliases are folded only when a string reaches them (no name fitted).
    local by_alias
    local function aliasOwner(key)
        if not by_alias then
            by_alias = {}
            -- (a name set to not matched is still the entry's: after every
            -- name that is matched)
            for _idx, field in ipairs({ "aliases", "_aside" }) do
                for _idx2, entry in ipairs(searchable) do
                    for _idx3, alias in ipairs(ensure_array(entry.item[field]) or {}) do
                        if type(alias) == "string" then
                            local folded = normalize(alias:lower())
                            if by_alias[folded] == nil then by_alias[folded] = entry end
                        end
                    end
                end
            end
        end
        return by_alias[key]
    end

    local by_id
    local function idOwner(id)
        if not by_id then
            by_id = {}
            for _idx, entry in ipairs(searchable) do
                local own = XrayEntry.idOf(entry.item)
                if own and by_id[own] == nil then by_id[own] = entry end
            end
        end
        return by_id[id]
    end

    local function trim(v) return v and (v:match("^%s*(.-)%s*$")) or v end

    return function(connection_string, id)
        if type(connection_string) ~= "string" or connection_string == "" then return nil end
        if #searchable == 0 then return nil end
        asked = asked + 1

        local meant = id and id > 0 and idOwner(id)
        if meant then
            local named, word = XrayEntry.tieNames(meant.item, connection_string)
            if named then
                return { item = meant.item, category_key = meant.category_key, relationship = word,
                    name_portion = trim(word and connection_string:match("^(.-)%s*%b()%s*$") or connection_string) }
            end
        end

        -- A connection is written "Name (relationship)", but a NAME may itself
        -- carry a disambiguating parenthetical: one artifact holds both
        -- "John Jackson (the black)" and "John Jackson (the white)", another both
        -- "Ayesha (of Titlipur)" and "Ayesha (wife of Mahound)". So the string is
        -- ambiguous on its face and we try three readings, longest first, each as
        -- a (handle, annotation) pair:
        --   1. the WHOLE string is the name          -- "John Jackson (the black)"
        --   2. all but the LAST group is the name    -- "John Jackson (the black)" + "killed by Yumas"
        --   3. up to the FIRST group is the name     -- "John Jackson" + "the black"
        -- Reading 3 alone (the original) reduced every such connection to the
        -- shared handle, which the exact pass missed and the substring pass then
        -- resolved to whichever entry sorted first — so half the buttons opened
        -- the wrong character, and the name's own qualifier was displayed as if it
        -- were the relationship.
        local last_group = connection_string:match("(%b())%s*$")
        local candidates = {
            { handle = trim(connection_string) },
        }
        if last_group then
            local without_last = trim(connection_string:match("^(.*)%s*%b()%s*$"))
            if without_last and without_last ~= "" then
                candidates[#candidates + 1] = {
                    handle = without_last, relationship = last_group:sub(2, -2),
                }
            end
        end
        local first_group = connection_string:match("%((.-)%)")
        local short_handle = trim(connection_string:match("^(.-)%s*%("))
        if short_handle and short_handle ~= "" then
            candidates[#candidates + 1] = { handle = short_handle, relationship = first_group }
        end

        -- De-duplicate identical handles, keeping the FIRST (longest) reading
        local seen_handle, ordered = {}, {}
        for _idx, c in ipairs(candidates) do
            if c.handle and c.handle ~= "" and not seen_handle[c.handle] then
                seen_handle[c.handle] = true
                ordered[#ordered + 1] = c
            end
        end
        if #ordered == 0 then return nil end

        local function hit(entry, c)
            return { item = entry.item, category_key = entry.category_key,
                     name_portion = c.handle, relationship = c.relationship }
        end

        -- Exact name (name, term or event), longest reading first: a name carrying
        -- its own parenthetical beats the ambiguous shared handle
        local last, name_lower = ordered[#ordered], nil
        for _ci, c in ipairs(ordered) do
            name_lower = normalize(c.handle:lower())
            local entry = nameOwner(name_lower)
            if entry then return hit(entry, c) end
        end

        -- An alias, for the shortest reading
        local owner = aliasOwner(name_lower)
        if owner then return hit(owner, last) end

        -- The shortest reading inside a name ("Elizabeth" finds "Elizabeth Bennet")
        for n, entry in ipairs(searchable) do
            local folded = foldedName(n)
            if folded and folded:find(name_lower, 1, true) then
                return hit(entry, last)
            end
        end

        return nil
    end
end

--- Resolve a connection/reference string to any X-Ray item
--- Searches all categories: characters, locations, concepts, themes, etc.
--- Connection strings follow the format "Name (relationship)" or just "Name"
--- @param data table Parsed X-Ray data
--- @param connection_string string e.g. "Elizabeth Bennet (love interest)" or "Constantinople"
--- @return table|nil result { item, category_key, name_portion, relationship } or nil if not found
function XrayParser.resolveConnection(data, connection_string)
    if not connection_string or connection_string == "" then return nil end
    return XrayParser.connectionResolver(data)(connection_string)
end

-- The lists of events (the story's arc, an argument's development): an event that
-- names somebody is no entry about them, so it gives no link back (linkIndex).
local EVENT_LISTS = { timeline = true, argument_development = true }

--- The field that holds an entry's links to other entries, as a list: people and
--- works keep "connections", every other category "references" (or "characters").
--- @param item table
--- @param category_key string
--- @return table|nil strings
function XrayParser.linkNamesOf(item, category_key)
    if type(item) ~= "table" then return nil end
    if category_key == "characters" or category_key == "key_figures" or category_key == "referenced_works" then
        return ensure_array(item.connections)
    end
    return ensure_array(item.references or item.characters)
end

local function linkRows(resolve, item, category_key)
    local rows, seen = {}, {}
    local ids = XrayEntry.tieIds(item)
    for i, raw in ipairs(XrayParser.linkNamesOf(item, category_key) or {}) do
        local resolved = type(raw) == "string" and resolve(raw, ids and ids[i])
        -- One row per TARGET, not per string (an update restates a relationship by
        -- extending its annotation, so several strings can name one entry), and
        -- never the entry itself.
        if resolved and resolved.item ~= item and not seen[resolved.item] then
            seen[resolved.item] = true
            rows[#rows + 1] = {
                item = resolved.item,
                category_key = resolved.category_key,
                name = getItemSearchName(resolved.item) or _("Details"),
                button_text = resolved.name_portion,
                relationship = resolved.relationship,
                raw = raw,
            }
        end
    end
    return rows
end

--- Every link of an X-Ray, resolved once: for each entry its own links (`own`)
--- and the entries that name it among theirs (`back`), both keyed by the entry's
--- table. Good only while the data is unchanged: build it again after an edit.
--- Hand it to connectionsOf when several entries of the same data are shown.
--- @param data table Parsed X-Ray data
--- @return table index { own = { [item] = rows }, back = { [item] = rows }, resolve = function }
function XrayParser.linkIndex(data)
    local resolve = XrayParser.connectionResolver(data)
    local own, back = {}, {}
    for _idx, cat in ipairs(XrayParser.getCategories(data)) do
        if not SINGLETON_CATEGORIES[cat.key] then
            for _idx2, item in ipairs(cat.items) do
                local rows = linkRows(resolve, item, cat.key)
                own[item] = rows
                if not EVENT_LISTS[cat.key] then
                    for _idx3, row in ipairs(rows) do
                        local list = back[row.item]
                        if not list then
                            list = {}
                            back[row.item] = list
                        end
                        list[#list + 1] = { item = item, category_key = cat.key, relationship = row.relationship }
                    end
                end
            end
        end
    end
    return { own = own, back = back, resolve = resolve }
end

--- An entry's links as ONE resolved list, seen from both sides: its own links in
--- their order, then the entries that name it among THEIR links and that it does
--- not name itself (many ties are written in one of the two entries only).
--- A row: { item, category_key, name, button_text, relationship, raw } for a
--- link of the entry's own, where `relationship` is what THIS entry says of the
--- other; plus `their_relationship` when the other entry links back (what the
--- OTHER entry says of this one, which may be nil: a bare name). A row the
--- entry does not hold itself has `reverse = true`, no `relationship` and no
--- `raw`, and `their_relationship` likewise. Rows from the lists of events are
--- not added (an event that names somebody is no entry about them).
--- @param data table Parsed X-Ray data
--- @param item table The entry
--- @param category_key string The entry's category
--- @param index table|nil XrayParser.linkIndex(data), when the caller keeps one
--- @return table rows
function XrayParser.connectionsOf(data, item, category_key, index)
    index = index or XrayParser.linkIndex(data)
    local rows, at = {}, {}
    for _idx, row in ipairs(index.own[item] or linkRows(index.resolve, item, category_key)) do
        local copy = {}
        for k, v in pairs(row) do copy[k] = v end
        rows[#rows + 1] = copy
        at[row.item] = copy
    end
    for _idx, from in ipairs(index.back[item] or {}) do
        local mine = at[from.item]
        if mine then
            if not mine.links_back then
                mine.links_back = true
                mine.their_relationship = from.relationship
            end
        else
            local name = getItemSearchName(from.item) or _("Details")
            local row = {
                item = from.item,
                category_key = from.category_key,
                name = name,
                button_text = name,
                their_relationship = from.relationship,
                reverse = true,
            }
            rows[#rows + 1] = row
            at[from.item] = row
        end
    end
    return rows
end

--- Get category definitions for building menus
--- @param data table Parsed X-Ray data
--- @return table categories Array of {key, label, items, singular_label}
function XrayParser.getCategories(data)
    if XrayParser.isAcademic(data) then
        local cats = {
            { key = "key_concepts",     label = _("Key Concepts"),     items = data.key_concepts or {} },
            { key = "foundations",       label = _("Foundations"),      items = data.foundations or {} },
            { key = "methodology",      label = _("Methodology"),      items = data.methodology or {} },
            { key = "findings",         label = _("Findings"),         items = data.findings or {} },
            { key = "referenced_works", label = _("Referenced Works"), items = data.referenced_works or {} },
            { key = "technical_terms",  label = _("Technical Terms"),  items = data.technical_terms or {} },
            { key = "figures_data",     label = _("Figures & Data"),   items = data.figures_data or {} },
        }
        if data.conclusion then
            table.insert(cats, { key = "conclusion", label = _("Conclusion"), items = { data.conclusion } })
        elseif data.current_position then
            table.insert(cats, { key = "current_position", label = _("Current Position"), items = { data.current_position } })
        end
        return cats
    elseif XrayParser.isFiction(data) then
        local cats = {
            { key = "characters",    label = _("Cast"),          items = data.characters or {} },
            { key = "locations",     label = _("World"),         items = data.locations or {} },
            { key = "themes",        label = _("Ideas"),         items = data.themes or {} },
            { key = "lexicon",       label = _("Lexicon"),       items = data.lexicon or {} },
            { key = "timeline",      label = _("Story Arc"),     items = data.timeline or {} },
        }
        -- Complete X-Ray uses conclusion; incremental uses current_state
        if data.conclusion then
            table.insert(cats, { key = "conclusion", label = _("Conclusion"), items = { data.conclusion } })
        elseif data.current_state then
            table.insert(cats, { key = "current_state", label = _("Current State"), items = { data.current_state } })
        end
        return cats
    else
        local cats = {
            { key = "key_figures",          label = _("Key Figures"),          items = data.key_figures or {} },
            { key = "locations",            label = _("Locations"),            items = data.locations or {} },
            { key = "core_concepts",        label = _("Core Concepts"),        items = data.core_concepts or {} },
            { key = "arguments",            label = _("Key Points"),           items = data.arguments or {} },
            { key = "terminology",          label = _("Terminology"),          items = data.terminology or {} },
            { key = "argument_development", label = _("Key Developments"),     items = data.argument_development or {} },
        }
        -- Complete X-Ray uses conclusion; incremental uses current_position
        if data.conclusion then
            table.insert(cats, { key = "conclusion", label = _("Conclusion"), items = { data.conclusion } })
        elseif data.current_position then
            table.insert(cats, { key = "current_position", label = _("Current Position"), items = { data.current_position } })
        end
        return cats
    end
end

--- Is a model answer an EMPTY JSON object, bare or inside a code fence (B271)?
--- What an update of an X-Ray without a status block answers when its slice
--- adds nothing: an empty delta, which parse() rightly rejects as "no X-Ray
--- key" for every other caller.
--- @param text any
--- @return boolean
function XrayParser.isEmptyObject(text)
    if type(text) ~= "string" then return false end
    local body = text:gsub("^%s*```%w*%s*", ""):gsub("%s*```%s*$", "")
    return body:match("^%s*{%s*}%s*$") ~= nil
end

-- Categories that never count as browsable X-Ray content
local NON_ENTITY_KEYS = {
    current_state = true, current_position = true,
    conclusion = true, reader_engagement = true,
}

--- True when parsed data holds at least one entry in any entity/event
--- category. A response that parses but fails this (e.g. a lone
--- current_state, seen from weak models — #90 field report) is not a usable
--- X-Ray CREATE and must not become the artifact. Round 28.
--- @param data table Parsed X-Ray data
--- @return boolean
function XrayParser.hasEntityContent(data)
    if type(data) ~= "table" then return false end
    for _idx, cat in ipairs(XrayParser.getCategories(data)) do
        if not NON_ENTITY_KEYS[cat.key] and type(cat.items) == "table" and #cat.items > 0 then
            return true
        end
    end
    return false
end

-- The lists of the two schemas that hold the same kind of thing
local SAME_KIND = {
    { fiction = "characters", nonfiction = "key_figures" },
    { fiction = "themes", nonfiction = "core_concepts" },
    { fiction = "lexicon", nonfiction = "terminology" },
    { fiction = "timeline", nonfiction = "argument_development" },
    { fiction = "current_state", nonfiction = "current_position" },
}

--- A first X-Ray whose lists are not the ones of the type it states: a weak
--- model writes "nonfiction" and then fills "themes", "lexicon" and "timeline",
--- and every surface shows a type's own lists only. Each such list goes to its
--- own key, when that one is empty. For a whole new X-Ray alone: an update's
--- answer may state the wrong type beside the right lists.
--- @param data table Parsed X-Ray (changed in place)
--- @return number moved
function XrayParser.settleLists(data)
    if type(data) ~= "table" or (data.type ~= "fiction" and data.type ~= "nonfiction") then return 0 end
    local other, moved = data.type == "fiction" and "nonfiction" or "fiction", 0
    for _idx, kind in ipairs(SAME_KIND) do
        local own, stray = data[kind[data.type]], data[kind[other]]
        if type(stray) == "table" and next(stray) ~= nil and (type(own) ~= "table" or next(own) == nil) then
            data[kind[data.type]], data[kind[other]] = stray, nil
            moved = moved + 1
        end
    end
    return moved
end

--- Round 28 (#90): background is code-owned end-to-end — attached by the
--- cross-book machinery, never model-authored. A model that has SEEN the
--- lines (any prompt carrying artifact JSON) can echo them back mangled or
--- self-labeled, and a rewrite carrying a background field replaces the
--- mechanical one in the merge. Strip every background field from a parsed
--- MODEL RESPONSE before it meets a merge. Never run on stored artifacts.
--- @param data table Freshly parsed model response (mutated)
function XrayParser.dropModelBackground(data)
    if type(data) ~= "table" then return end
    for _idx, cat in ipairs(XrayParser.getCategories(data)) do
        if type(cat.items) == "table" then
            for _idx2, item in ipairs(cat.items) do
                if type(item) == "table" then item.background = nil end
            end
        end
    end
end

-- Fields whose presence makes an entry worth keeping: identity alone (name/
-- term/event, aliases, chapter) is not an entry. Mirrors the schema vocabulary
-- in koassistant/prompts/actions.lua across all three tracks.
local SANITIZE_CONTENT_FIELDS = { "role", "description", "significance",
    "importance", "details", "definition", "evidence" }
local SANITIZE_CONTENT_ARRAYS = { "connections", "references", "characters" }

--- 2026-08-15 (device round, A0): weak models can emit foreign-schema entries
--- (e.g. {relationships={}, current_position=..., current_state=...} carrying
--- no description at all) that parse fine and merge verbatim into the live
--- artifact. Drop entries that lack their name field or carry ZERO known
--- content fields, and say so in the log (one warn per affected category —
--- background/ladder builds surface it there). Same contract as
--- dropModelBackground above: runs ONLY on freshly parsed MODEL responses
--- before a merge/write, never on stored artifacts (their sparse legacy
--- entries keep displaying). Append/event lists (timeline,
--- argument_development) keep name-only entries — the event text IS the
--- content. `__dormant` is untouched by construction (getCategories never
--- yields it); parse/normalizeItem stay permissive so shape-healing
--- (arrays-as-maps, string items) keeps working upstream of this gate.
--- @param data table Freshly parsed model response (mutated)
--- @return number dropped Total entries dropped
function XrayParser.sanitizeEntries(data)
    if type(data) ~= "table" then return 0 end
    local total = 0
    for _idx, cat in ipairs(XrayParser.getCategories(data)) do
        local list = data[cat.key]
        if not NON_ENTITY_KEYS[cat.key] and type(list) == "table" then
            local name_field = ENTITY_NAME_FIELD[cat.key] or "name"
            local event_list = name_field == "event"
            local kept, dropped = {}, 0
            for _idx2, item in ipairs(list) do
                local ok = false
                if type(item) == "table" then
                    local id = item[name_field]
                    if type(id) == "string" and id ~= "" then
                        if event_list then
                            ok = true
                        else
                            for _idx3, f in ipairs(SANITIZE_CONTENT_FIELDS) do
                                local v = item[f]
                                if type(v) == "string" and v ~= "" then
                                    ok = true
                                    break
                                end
                            end
                            if not ok then
                                for _idx3, f in ipairs(SANITIZE_CONTENT_ARRAYS) do
                                    local v = item[f]
                                    if type(v) == "table" and #v > 0 then
                                        ok = true
                                        break
                                    end
                                end
                            end
                        end
                    end
                end
                if ok then
                    kept[#kept + 1] = item
                else
                    dropped = dropped + 1
                end
            end
            if dropped > 0 then
                for i = #list, 1, -1 do list[i] = nil end
                for i, it in ipairs(kept) do list[i] = it end
                total = total + dropped
                logger.warn("KOAssistant XrayParser: dropped", dropped,
                    "malformed entr(y/ies) from", cat.key, "(foreign schema or no content)")
            end
        end
    end
    return total
end

--- Get the display name for an item depending on category
--- @param item table The item entry
--- @param category_key string The category key
--- @return string name The display name
function XrayParser.getItemName(item, category_key)
    if category_key == "lexicon" or category_key == "terminology" or category_key == "technical_terms" then
        return item.term or _("Unknown")
    end
    if category_key == "timeline" or category_key == "argument_development" then
        return item.event or _("Unknown")
    end
    if category_key == "conclusion" then
        return _("Conclusion")
    end
    return item.name or _("Unknown")
end

-- The names of a list that match with their capitals only: the reader's pick
-- (`pick`, casePick), else the book's own usage (`auto`, lowered names)
local function capsFor(names, pick, auto)
    local caps
    for _idx, n in ipairs(names) do
        if type(n) == "string" then
            local how, low = pick and pick(n), n:lower()
            if how == "capitals" or (not how and auto and auto[low]) then
                caps = caps or {}
                caps[low] = true
            end
        end
    end
    return caps
end

--- What the reader set about one entry's names, put on the entry as a view
--- holds it: the names they added, the ones not matched (out of `aliases`, kept
--- in `_aside`; `_name_off` for the main name, which stays the entry's title)
--- and the ones matched with their capitals only (`_caps`, by the name as
--- written, lowered; the book's automatic ones too). matchTermSet,
--- collectSearchTerms and the exact lookups read these; marks of the view
--- alone: merged data is never written back. A choice about a name holds for
--- every name of the same word (nameWord). The names as the X-Ray lists them
--- stay beside (`_listed`), so it can be put on again whenever the record has
--- changed.
--- @param item table
--- @param name string its main name
--- @param rec table|nil the reader's record of it (recordOf; {} = none any more)
--- @param auto table|nil the names the book's own usage sets to capitals only,
---   lowered (B533 S3, ActionCache.autoCaps)
function XrayParser.overlayEntry(item, name, rec, auto)
    if rec then
        item._listed = item._listed or ensure_array(item.aliases) or {}
        local off = {}
        for _idx, ignored in ipairs(rec.ignore or {}) do off[XrayParser.nameWord(ignored)] = true end
        local kept, aside, seen = {}, {}, { [name:lower()] = true }
        local function take(list, whatever_is_off)
            for _idx, alias in ipairs(list) do
                if next(off) and not whatever_is_off and off[XrayParser.nameWord(alias)] then
                    aside[#aside + 1] = alias
                elseif not seen[alias:lower()] then
                    seen[alias:lower()] = true
                    kept[#kept + 1] = alias
                end
            end
        end
        take(item._listed)
        take(rec.add or {}, true)
        item.aliases, item._aside = kept, #aside > 0 and aside or nil
        item._name_off = off[XrayParser.nameWord(name)]
    end
    local names = { name }
    for _idx, a in ipairs(ensure_array(item.aliases) or {}) do names[#names + 1] = a end
    item._caps = capsFor(names, XrayParser.casePick(rec and rec.case), auto)
end

--- Merge user-defined aliases into parsed X-Ray data (mutates in place)
--- @param data table Parsed X-Ray data
--- @param user_aliases table The reader's records, each under the name its entry
---   had then (whose it is now: ownersOf), and under AUTO_CAPS_KEY the names the
---   book's own usage sets to capitals only (B533 S3, ActionCache.matchOverlay)
--- @return table data The mutated data (for chaining). An entry with a record
---   says under which names it is kept (`_records`), for whoever edits it
function XrayParser.mergeUserAliases(data, user_aliases)
    if not user_aliases or not next(user_aliases) then
        return data
    end
    if not data or type(data) ~= "table" then
        return data
    end
    local AUTO = XrayParser.AUTO_CAPS_KEY
    local auto = type(user_aliases[AUTO]) == "table" and next(user_aliases[AUTO]) and user_aliases[AUTO] or nil
    local owners = XrayParser.ownersOf(data, user_aliases)
    if not next(owners) and not auto then return data end

    for _idx, cat in ipairs(XrayParser.getCategories(data)) do
        for _idx2, item in ipairs(cat.items) do
            item._records = owners[item]
            local rec = owners[item] and XrayParser.joinRecords(user_aliases, owners[item])
                or item._listed and {} or nil -- (its record is gone since the last time)
            if rec or auto then
                XrayParser.overlayEntry(item, XrayParser.getItemName(item, cat.key), rec, auto)
            end
        end
    end
    -- Carried rows take the automatic rule too (their names are judged on
    -- this book's text); the reader's overlay never applies to them
    if auto and type(data[XrayParser.DORMANT_KEY]) == "table" then
        for _idx, stub in ipairs(data[XrayParser.DORMANT_KEY]) do
            if type(stub) == "table" and type(stub.name) == "string" then
                local names = { stub.name }
                for _idx2, a in ipairs(ensure_array(stub.aliases) or {}) do names[#names + 1] = a end
                stub._caps = capsFor(names, nil, auto)
            end
        end
    end

    return data
end

--- Get the secondary text for an item (used as subtitle or mandatory text)
--- @param item table The item entry
--- @param category_key string The category key
--- @return string secondary The secondary display text
function XrayParser.getItemSecondary(item, category_key)
    if category_key == "characters" or category_key == "key_figures" or category_key == "referenced_works" then
        return item.role or ""
    end
    if category_key == "timeline" or category_key == "argument_development" then
        return item.chapter or ""
    end
    if category_key == "lexicon" or category_key == "terminology" or category_key == "technical_terms" then
        return ""
    end
    return ""
end

--- The line with an entry's other names, nil when it has none.
--- @param item table an entry, or a row of the carried list
--- @param room number|nil whole names up to about so many letters, one at
---   least, and how many more there are
function XrayParser.namesLine(item, room)
    local names = type(item) == "table" and ensure_array(item.aliases)
    if not names or #names == 0 then return nil end
    local shown = #names
    if room then
        shown = 1
        for i, name in ipairs(names) do
            room = room - select(2, tostring(name):gsub("[^\128-\191]", "")) - 2
            if room < 0 then break end
            shown = i
        end
    end
    local list = table.concat(names, ", ", 1, shown)
    if shown < #names then list = T(_("%1 and %2 more"), list, #names - shown) end
    return _("Other names:") .. " " .. list
end

--- What an entry says, in order: as text, and as the pieces that text is made
--- of, so that a page can give a name, a quiet line, running text and a list
--- each its own look (koassistant/xray/xray_page.lua). One walk writes both,
--- so the two never say different things. A piece:
---   { kind = "name", text, note = the role, or the chapter of an event,
---     line = name and note as the text prints them }
---   { kind = "quiet", text }              a line about the entry (other names)
---   { kind = "text", text }               running text, its paragraphs as written
---   { kind = "labelled", label, text }    "Details: ..."; `at` on a later
---     piece of news, whose label is its place in the book ("45%:"), under
---     { kind = "heading", text } of its own
---   { kind = "list", label, items }       "Active conflicts:" and its lines
---   { kind = "book", title, text, file }  what an earlier book of the group says
--- @param item table The item entry
--- @param category_key string The category key
--- @param opts table|nil { omit_connections = true } — the browser's entity
---   page renders connections as tappable buttons plus a list, so repeating
---   them as a comma-joined wall of prose (one real entity ran past 1500
---   characters) pushed the description off the screen. Model-facing callers
---   (AI Wiki context) and the card's full-detail view, which have no buttons,
---   pass nothing and keep them. { omit_names = true }: without the line of
---   other names (the card has one of its own).
--- @return string detail Formatted detail text
--- @return table pieces
function XrayParser.itemDetail(item, category_key, opts)
    local lines, pieces = {}, {}
    local omit_connections = opts and opts.omit_connections
    local other_names = not (opts and opts.omit_names) and XrayParser.namesLine(item) or nil
    -- (a blank line follows a statement unless `last` says it stands alone)
    local function add(piece, line, last)
        pieces[#pieces + 1] = piece
        lines[#lines + 1] = line
        if not last then lines[#lines + 1] = "" end
    end
    local function addText(text)
        if text and text ~= "" then add({ kind = "text", text = text }, text) end
    end
    -- (the entry's own text: the news later updates brought stand in it as lines
    -- that open with their place in the book, "45%: ..."; to a page that place is
    -- a label. A percent the text itself begins with is none: XrayEntry.parts)
    local function addOwnText(text, last)
        if not text or text == "" then return end
        local p = XrayEntry.parts(item, category_key)
        add({ kind = "text", text = #p.lines > 0 and p.before or text }, text, last)
        if #p.lines == 0 then return end
        -- (under a heading of their own: what stands above was written first)
        if p.before == "" then
            pieces[#pieces] = nil
        else
            pieces[#pieces + 1] = { kind = "heading", text = _("Added later") }
        end
        for _idx, line in ipairs(p.lines) do
            pieces[#pieces + 1] = { kind = "labelled", label = line.at .. "%:", text = line.text, at = line.at }
        end
    end
    local function addLabelled(label, text, last)
        if text and text ~= "" then
            add({ kind = "labelled", label = label, text = text }, label .. " " .. text, last)
        end
    end
    -- (names in one line under their label: connections, references)
    local function addNames(label, names)
        addLabelled(label, table.concat(names, ", "), true)
    end
    local function addList(label, value, last)
        local list = ensure_array(value)
        if not list or #list == 0 then return end
        local out = { label }
        for _idx, line in ipairs(list) do out[#out + 1] = "- " .. line end
        add({ kind = "list", label = label, items = list }, table.concat(out, "\n"), last)
    end

    if category_key == "characters" or category_key == "key_figures" or category_key == "referenced_works" then
        local name = item.name or _("Unknown")
        local role = item.role or ""
        local head = role ~= "" and (name .. " (" .. role .. ")") or name
        add({ kind = "name", text = name, note = role ~= "" and role or nil, line = head }, head)

        if other_names then add({ kind = "quiet", text = other_names }, other_names) end

        addOwnText(item.description)

        local connections = not omit_connections and ensure_array(item.connections)
        if connections and #connections > 0 then addNames(_("Connections:"), connections) end

    elseif category_key == "locations" or category_key == "core_concepts"
        or category_key == "key_concepts" or category_key == "foundations"
        or category_key == "methodology" or category_key == "figures_data" then
        local name = item.name or _("Unknown")
        add({ kind = "name", text = name, line = name }, name)
        addOwnText(item.description)
        addLabelled(_("Details:"), item.details)
        addLabelled(_("Significance:"), item.significance or item.importance)
        local refs = not omit_connections and ensure_array(item.references)
        if refs and #refs > 0 then addNames(_("Connections:"), refs) end

    elseif category_key == "themes" or category_key == "arguments" or category_key == "findings" then
        local name = item.name or _("Unknown")
        add({ kind = "name", text = name, line = name }, name)
        addOwnText(item.description)
        addLabelled(_("Evidence:"), item.evidence)
        addLabelled(_("Significance:"), item.significance)
        local refs = not omit_connections and ensure_array(item.references)
        if refs and #refs > 0 then addNames(_("Connections:"), refs) end

    elseif category_key == "lexicon" or category_key == "terminology" or category_key == "technical_terms" then
        local name = item.term or _("Unknown")
        add({ kind = "name", text = name, line = name }, name)
        addOwnText(item.definition, true)

    elseif category_key == "timeline" or category_key == "argument_development" then
        local event = item.event or _("Unknown")
        local chapter = item.chapter or ""
        local head = chapter ~= "" and (chapter .. ": " .. event) or event
        add({ kind = "name", text = event, note = chapter ~= "" and chapter or nil, line = head }, head)
        addText(item.significance)
        -- Who or what the event involves: people in a story's timeline
        -- ("characters"), key figures and concepts in a nonfiction work's
        -- argument development ("references"), each under its own word. On
        -- the browser's page they are buttons and a list, as connections are.
        local characters = not omit_connections and ensure_array(item.characters)
        local refs = not omit_connections and not (characters and #characters > 0)
            and ensure_array(item.references)
        if characters and #characters > 0 then
            addNames(_("Connections:"), characters)
        elseif refs and #refs > 0 then
            addNames(_("Connections:"), refs)
        end

    elseif category_key == "current_state" or category_key == "current_position" then
        addText(item.summary)
        addList(_("Active conflicts:"), item.conflicts)
        addList(category_key == "current_position" and _("Questions addressed:") or _("Unanswered questions:"),
            ensure_array(item.questions) or item.questions_addressed)
        addList(_("Building toward:"), item.building_toward, true)

    elseif category_key == "conclusion" then
        addText(item.summary)
        -- Fiction fields
        addList(_("Resolutions:"), item.resolutions)
        addList(_("Themes resolved:"), item.themes_resolved)
        -- Non-fiction fields
        addList(_("Key findings:"), item.key_findings)
        addList(_("Implications:"), item.implications)
    end

    -- Other names for any category that has them (people, key figures and
    -- works have them above). The text ends with them; the pieces have them
    -- under the name, where a page shows them for every category
    if other_names and category_key ~= "characters" and category_key ~= "key_figures"
        and category_key ~= "referenced_works" then
        lines[#lines + 1] = ""
        lines[#lines + 1] = other_names
        local first = pieces[1]
        table.insert(pieces, first and first.kind == "name" and 2 or #pieces + 1, { kind = "quiet", text = other_names })
    end

    -- Cross-book background (item 44): attached mechanically by the merge,
    -- shown for any category that carries it
    if type(item.background) == "table" then
        for _idx, b in ipairs(item.background) do
            if type(b) == "table" and type(b.text) == "string" and b.text ~= "" then
                if #lines > 0 and lines[#lines] ~= "" then lines[#lines + 1] = "" end
                add({ kind = "book", title = b.source or "?", text = b.text, file = b.file },
                    T(_("From %1: %2"), b.source or "?", b.text), true)
            end
        end
    end

    return table.concat(lines, "\n"), pieces
end

--- An entry's text alone (itemDetail).
--- @return string detail
function XrayParser.formatItemDetail(item, category_key, opts)
    return (XrayParser.itemDetail(item, category_key, opts))
end

--- An entry without the background lines these books gave it: the entry itself
--- where nothing changes, else a copy. Pure.
--- @param files table|nil set of the books' paths
--- @param unnamed string|nil what the lines that stay call their book by, in
---   place of its title (a request that names no book)
function XrayParser.withoutLinesFrom(item, files, unnamed)
    if type(item) ~= "table" or type(item.background) ~= "table" then return item end
    local kept, changed = {}, false
    for _idx, b in ipairs(item.background) do
        if files and type(b) == "table" and b.file and files[b.file] then
            changed = true
        elseif unnamed and type(b) == "table" then
            kept[#kept + 1] = { source = unnamed, text = b.text, file = b.file }
            changed = true
        else
            kept[#kept + 1] = b
        end
    end
    if not changed then return item end
    local copy = {}
    for k, v in pairs(item) do copy[k] = v end
    copy.background = #kept > 0 and kept or nil
    return copy
end

--- The books an entry (or a carried row) holds a background line of. Pure.
--- @param into table|nil a set to add them to
--- @return table set of the books' paths
function XrayParser.lineBooks(item, into)
    local out = into or {}
    local lines = type(item) == "table" and type(item.background) == "table" and item.background or {}
    for _idx, b in ipairs(lines) do
        if type(b) == "table" and type(b.file) == "string" and b.file ~= "" then out[b.file] = true end
    end
    return out
end

--- The books a whole X-Ray's entries hold such a line of. Pure.
--- @return table set of the books' paths
function XrayParser.allLineBooks(data)
    local out = {}
    for _idx, cat in ipairs(type(data) == "table" and XrayParser.getCategories(data) or {}) do
        for _j, item in ipairs(type(cat.items) == "table" and cat.items or {}) do XrayParser.lineBooks(item, out) end
    end
    return out
end

--- A whole X-Ray with withoutLinesFrom done to each of its entries: the X-Ray
--- itself where nothing changes, else a copy. Its carried rows stay. Pure.
function XrayParser.withoutBooks(data, files, unnamed)
    if type(data) ~= "table" then return data end
    local copy
    for _idx, cat in ipairs(XrayParser.getCategories(data)) do
        local items = data[cat.key]
        -- (where things stand is one block, not a list)
        local list = type(items) == "table" and #items > 0
        local was = list and items or (type(items) == "table" and { items }) or {}
        local out, changed = {}, false
        for i, item in ipairs(was) do
            out[i] = XrayParser.withoutLinesFrom(item, files, unnamed)
            changed = changed or out[i] ~= item
        end
        if changed then
            if not copy then
                copy = {}
                for k, v in pairs(data) do copy[k] = v end
            end
            copy[cat.key] = list and out or out[1]
        end
    end
    return copy or data
end

--- A text for a request, with what other books of the group gave to it (B1027):
---   text     the text
---   books    whose words stand in it: path -> true
---   without  function(files, unnamed): the text without these books' words,
---            the others called by `unnamed` where that is given
--- Which of them have to stay out is privacy_gates.lua's to say, for the
--- provider the text goes to (Gates.sendable); what the reader sees keeps them.
--- @param make function(what) the text of an entry, or of an X-Ray
--- @return table
local function withBooks(what, books, without, make)
    return {
        text = make(what), books = books,
        without = function(files, unnamed) return make(without(what, files, unnamed)) end,
    }
end

--- An entry's text (itemDetail) as such a text.
--- @param finish function|nil what the caller makes of the text
--- @return table { text, books, without }
function XrayParser.entryText(item, category_key, finish)
    return withBooks(item, XrayParser.lineBooks(item), XrayParser.withoutLinesFrom, function(it)
        local text = XrayParser.formatItemDetail(it, category_key)
        return finish and finish(text) or text
    end)
end

--- Several such texts as one, a blank line between them.
--- @param list table of { text, books, without }
--- @return table { text, books, without }
function XrayParser.joinTexts(list)
    local books = {}
    for _idx, one in ipairs(list) do
        for path, how in pairs(one.books) do
            -- (a list of kinds is the stricter of the two: Gates.heldBack)
            if type(books[path]) ~= "table" then books[path] = how end
        end
    end
    local function joined(textOf)
        local out = {}
        for i, one in ipairs(list) do out[i] = textOf(one) end
        return table.concat(out, "\n\n")
    end
    return {
        text = joined(function(one) return one.text end), books = books,
        without = function(files, unnamed)
            return joined(function(one) return one.without(files, unnamed) end)
        end,
    }
end

--- A whole X-Ray's text (renderToMarkdown) as such a text.
--- @return table { text, books, without }
function XrayParser.fullText(data, title, progress)
    return withBooks(data, XrayParser.allLineBooks(data), XrayParser.withoutBooks, function(d)
        return XrayParser.renderToMarkdown(d, title, progress)
    end)
end

--- Append machine-facing background lines (cross-book merge, item 44) for one
--- item to a markdown line buffer. English labels like the rest of the render.
local function insertBackgroundLines(lines, item)
    if type(item.background) ~= "table" then return end
    for _idx, b in ipairs(item.background) do
        if type(b) == "table" and type(b.text) == "string" and b.text ~= "" then
            table.insert(lines, "*From \"" .. (b.source or "?") .. "\": " .. b.text .. "*")
        end
    end
end

-- What stands between an entry's text and its next field: after a text whose
-- later news are paragraphs of their own ("45%: ...") the field is one too
local function jointAfterText(text, joint)
    return type(text) == "string" and text:find("\n\n", 1, true) and "\n\n" or joint
end
-- ... and so are the names under it: on the next line of the Markdown they
-- would read on in the last news
local function addNamesLine(lines, text, line)
    if jointAfterText(text, "") ~= "" and lines[#lines] ~= "" then lines[#lines + 1] = "" end
    lines[#lines + 1] = line
end

--- Render structured X-Ray data to readable markdown
--- Produces output matching the established X-Ray style for display in chat and {xray_cache_section}
--- @param data table Parsed X-Ray JSON
--- @param title string Book title (optional, for header)
--- @param progress string Reading progress e.g. "42%" (optional, for header)
--- @return string markdown Rendered markdown text
function XrayParser.renderToMarkdown(data, title, progress)
    local lines = {}

    -- Header
    local header = "# Reader's Companion"
    if title and title ~= "" then
        header = header .. ": " .. title
    end
    if progress and progress ~= "" then
        if progress == "Complete" or progress == "100%" then
            header = header .. " (Complete)"
        else
            header = header .. " (Through " .. progress .. ")"
        end
    end
    table.insert(lines, header)
    table.insert(lines, "")

    local type_label
    if XrayParser.isAcademic(data) then
        type_label = "ACADEMIC"
    elseif XrayParser.isFiction(data) then
        type_label = "FICTION"
    else
        type_label = "NON-FICTION"
    end
    table.insert(lines, "**Type: " .. type_label .. "**")
    table.insert(lines, "")

    local categories = XrayParser.getCategories(data)
    for _idx, cat in ipairs(categories) do
        if cat.items and #cat.items > 0 then
            table.insert(lines, "## " .. cat.label)

            if cat.key == "current_state" or cat.key == "current_position" or cat.key == "conclusion" then
                -- Current state / conclusion: render inline
                local state = cat.items[1]
                if state.summary and state.summary ~= "" then
                    table.insert(lines, state.summary)
                    table.insert(lines, "")
                end
                -- current_state fields
                local s_conflicts = ensure_array(state.conflicts)
                if s_conflicts and #s_conflicts > 0 then
                    for _idx2, c in ipairs(s_conflicts) do
                        table.insert(lines, "- " .. c)
                    end
                    table.insert(lines, "")
                end
                local s_questions = ensure_array(state.questions) or ensure_array(state.questions_addressed)
                if s_questions and #s_questions > 0 then
                    for _idx2, q in ipairs(s_questions) do
                        table.insert(lines, "- " .. q)
                    end
                    table.insert(lines, "")
                end
                local s_building = ensure_array(state.building_toward)
                if s_building and #s_building > 0 then
                    for _idx2, b in ipairs(s_building) do
                        table.insert(lines, "- " .. b)
                    end
                    table.insert(lines, "")
                end
                -- conclusion fields (fiction)
                local s_resolutions = ensure_array(state.resolutions)
                if s_resolutions and #s_resolutions > 0 then
                    for _idx2, r in ipairs(s_resolutions) do
                        table.insert(lines, "- " .. r)
                    end
                    table.insert(lines, "")
                end
                local s_themes = ensure_array(state.themes_resolved)
                if s_themes and #s_themes > 0 then
                    for _idx2, t in ipairs(s_themes) do
                        table.insert(lines, "- " .. t)
                    end
                    table.insert(lines, "")
                end
                -- conclusion fields (non-fiction)
                local s_findings = ensure_array(state.key_findings)
                if s_findings and #s_findings > 0 then
                    for _idx2, f in ipairs(s_findings) do
                        table.insert(lines, "- " .. f)
                    end
                    table.insert(lines, "")
                end
                local s_implications = ensure_array(state.implications)
                if s_implications and #s_implications > 0 then
                    for _idx2, i in ipairs(s_implications) do
                        table.insert(lines, "- " .. i)
                    end
                    table.insert(lines, "")
                end
            elseif cat.key == "characters" or cat.key == "key_figures" or cat.key == "referenced_works" then
                for _idx2, char in ipairs(cat.items) do
                    local entry = "**" .. (char.name or "Unknown") .. "**"
                    local desc_parts = {}
                    if char.role and char.role ~= "" then
                        table.insert(desc_parts, char.role)
                    end
                    if char.description and char.description ~= "" then
                        table.insert(desc_parts, char.description)
                    end
                    if #desc_parts > 0 then
                        entry = entry .. ": " .. table.concat(desc_parts, ". ")
                    end
                    table.insert(lines, entry)

                    local c_aliases = ensure_array(char.aliases)
                    if c_aliases and #c_aliases > 0 then
                        addNamesLine(lines, char.description, "*(Other names: " .. table.concat(c_aliases, ", ") .. ")*")
                    end
                    local c_connections = ensure_array(char.connections)
                    if c_connections and #c_connections > 0 then
                        addNamesLine(lines, char.description, "*Connections: " .. table.concat(c_connections, ", ") .. "*")
                    end
                    insertBackgroundLines(lines, char)
                    table.insert(lines, "")
                end
            elseif cat.key == "locations" or cat.key == "core_concepts"
                or cat.key == "key_concepts" or cat.key == "foundations"
                or cat.key == "methodology" or cat.key == "figures_data" then
                for _idx2, loc in ipairs(cat.items) do
                    local entry = "**" .. (loc.name or "Unknown") .. "**"
                    local desc = loc.description or ""
                    local sig = loc.significance or loc.importance or ""
                    local detail_parts = {}
                    if desc ~= "" then table.insert(detail_parts, desc) end
                    if loc.details and loc.details ~= "" then table.insert(detail_parts, loc.details) end
                    if sig ~= "" then table.insert(detail_parts, sig) end
                    if #detail_parts > 0 then
                        entry = entry .. ": " .. table.concat(detail_parts, jointAfterText(desc, ". "))
                    end
                    table.insert(lines, entry)
                    local l_refs = ensure_array(loc.references)
                    if l_refs and #l_refs > 0 then
                        addNamesLine(lines, desc, "*Connections: " .. table.concat(l_refs, ", ") .. "*")
                    end
                    insertBackgroundLines(lines, loc)
                    table.insert(lines, "")
                end
            elseif cat.key == "themes" or cat.key == "arguments" or cat.key == "findings" then
                for _idx2, theme in ipairs(cat.items) do
                    local entry = "**" .. (theme.name or "Unknown") .. "**"
                    if theme.description and theme.description ~= "" then
                        entry = entry .. ": " .. theme.description
                    end
                    local joint = jointAfterText(theme.description, " ")
                    if theme.evidence and theme.evidence ~= "" then
                        entry = entry .. joint .. theme.evidence
                    end
                    if theme.significance and theme.significance ~= "" then
                        entry = entry .. joint .. theme.significance
                    end
                    table.insert(lines, entry)
                    local t_refs = ensure_array(theme.references)
                    if t_refs and #t_refs > 0 then
                        addNamesLine(lines, theme.description, "*Connections: " .. table.concat(t_refs, ", ") .. "*")
                    end
                    insertBackgroundLines(lines, theme)
                    table.insert(lines, "")
                end
            elseif cat.key == "lexicon" or cat.key == "terminology" or cat.key == "technical_terms" then
                for _idx2, term in ipairs(cat.items) do
                    local entry = "**" .. (term.term or "Unknown") .. "**"
                    if term.definition and term.definition ~= "" then
                        entry = entry .. ": " .. term.definition
                    end
                    table.insert(lines, entry)
                    insertBackgroundLines(lines, term)
                    table.insert(lines, "")
                end
            elseif cat.key == "timeline" or cat.key == "argument_development" then
                for _idx2, event in ipairs(cat.items) do
                    local prefix = ""
                    if event.chapter and event.chapter ~= "" then
                        prefix = "**" .. event.chapter .. ":** "
                    else
                        prefix = "- "
                    end
                    local entry = prefix .. (event.event or "Unknown")
                    if event.significance and event.significance ~= "" then
                        entry = entry .. ": " .. event.significance
                    end
                    local e_characters = ensure_array(event.characters) or ensure_array(event.references)
                    if e_characters and #e_characters > 0 then
                        entry = entry .. " [" .. table.concat(e_characters, ", ") .. "]"
                    end
                    table.insert(lines, "- " .. entry)
                end
                table.insert(lines, "")
            end
        end
    end

    -- Belt over the parse-time normalization: a non-string line (unforeseen
    -- shape reaching a raw insert) must cost that line, never the render —
    -- a table here crashed table.concat mid-response (#90 crash.log)
    for i, v in ipairs(lines) do
        if type(v) ~= "string" then lines[i] = "" end
    end
    return table.concat(lines, "\n")
end

--- Search characters/figures by query string
--- Matches against name, aliases, and description (case-insensitive)
--- @param data table Parsed X-Ray data
--- @param query string Search term
--- @return table results Array of {item, match_field} sorted by match quality
function XrayParser.searchCharacters(data, query)
    if not query or query == "" then return {} end

    local characters = XrayParser.getCharacters(data)
    if not characters or #characters == 0 then return {} end

    local query_lower = XrayParser.normalizeArabic(XrayParser.foldCase(repairSeparators(query)))
    local results = {}

    local normalize = XrayParser.normalizeArabic
    for _idx, char in ipairs(characters) do
        local match_field = nil

        -- Check name (highest priority)
        if char.name and normalize(XrayParser.foldCase(char.name)):find(query_lower, 1, true) then
            match_field = "name"
        end

        -- Check aliases
        local s_aliases = ensure_array(char.aliases)
        if not match_field and s_aliases then
            for _idx2, alias in ipairs(s_aliases) do
                if normalize(XrayParser.foldCase(alias)):find(query_lower, 1, true) then
                    match_field = "alias"
                    break
                end
            end
        end

        -- Check description (lowest priority)
        if not match_field and char.description then
            if normalize(XrayParser.foldCase(char.description)):find(query_lower, 1, true) then
                match_field = "description"
            end
        end

        if match_field then
            table.insert(results, { item = char, match_field = match_field })
        end
    end

    -- Sort: name matches first, then alias, then description
    local priority = { name = 1, alias = 2, description = 3 }
    table.sort(results, function(a, b)
        return (priority[a.match_field] or 9) < (priority[b.match_field] or 9)
    end)

    return results
end

-- A list put in order, its equal rows left as they were found: in the X-Ray's
-- own order (table.sort alone shuffles them)
local function sortKeepingEquals(list, before)
    local place = {}
    for i, r in ipairs(list) do place[r] = i end
    table.sort(list, function(a, b)
        if before(a, b) then return true end
        if before(b, a) then return false end
        return place[a] < place[b]
    end)
end

--- The substring search's rule as a function of a text: whether `text`
--- holds the query, with capitals, typeset apostrophes and hyphens and the
--- Arabic forms folded on both sides (and, for an Arabic query, without its
--- article too: "النار" finds "نار"). searchAll's substring branch asks it
--- for every name, alias and description; a list of results asks it again to
--- find the sentence that holds the match (XrayCard.matchLine), and the search
--- over saved chats compares its words by it too.
--- @param query string|table A list = a text holds every one of them, wherever each stands
--- @return function holds(text) -> boolean
function XrayParser.searchMatcher(query)
    local wanted = {}
    for i, q in ipairs(type(query) == "table" and query or { query }) do
        -- A pasted "_" spelling finds the dotted entry (#90)
        -- Typeset apostrophes and hyphens fold like the plain ones on both sides
        -- (B596 did it for the exact lookups and the marks; this substring path
        -- still said "No results" for a word the page underlines, audit 2026-11-12)
        local lower = XrayParser.normalizeArabic(XrayParser.foldCase(
            XrayParser.foldPunctuation(repairSeparators(q))))
        wanted[i] = { lower = lower }
        -- Arabic: also try ال-stripped query so "النار" finds "نار" and vice versa
        if XrayParser.containsArabic(lower) then
            local s = stripArabicArticle(lower)
            if s ~= lower and #s > 4 then wanted[i].stripped = s end
        end
    end
    return function(text)
        if type(text) ~= "string" or text == "" then return false end
        local t = XrayParser.normalizeArabic(XrayParser.foldPunctuation(XrayParser.foldCase(text)))
        for _idx, w in ipairs(wanted) do
            if not t:find(w.lower, 1, true) and not (w.stripped and t:find(w.stripped, 1, true)) then
                return false
            end
        end
        return true
    end
end

--- Search across all categories (name, term, event, description, etc.)
--- @param data table Parsed X-Ray data
--- @param query string Search query
--- @param opts table|nil Options: skip_description (bool) to search name+alias only
--- @return table results Array of {item, category_key, category_label, match_field}
function XrayParser.searchAll(data, query, opts)
    if not query or query == "" then return {} end
    local skip_description = opts and opts.skip_description
    -- exact: a handle must BE the query, not merely contain it — the #63
    -- conditional bypass gate ("of" substring-hits inside names, and a
    -- bypass that steals every word from the dictionary is broken); implies
    -- descriptions never match
    local exact = opts and opts.exact
    if exact then skip_description = true end
    -- One exact rule with the route index and the marks (B338): a bracketed
    -- name answers to the name without its gloss and to a bracketed name in
    -- another script
    local qkeys = exact and XrayParser.exactQueryKeys(query)
    local function capsHit(item, h)
        local req, words = XrayParser.handleCaps(h, item._caps)
        return not req or XrayParser.textCapsOk(query, req, words)
    end

    local categories = XrayParser.getCategories(data)
    -- The substring rule (one copy: searchMatcher)
    local holds = not exact and XrayParser.searchMatcher(query)
    local results = {}

    for _idx, cat in ipairs(categories) do
        -- Skip singleton categories (not useful in search)
        if cat.key ~= "current_state" and cat.key ~= "current_position"
            and cat.key ~= "reader_engagement" and cat.key ~= "conclusion" then
            for _idx2, item in ipairs(cat.items) do
                local match_field = nil
                -- Check primary name/term/event
                local name = item.name or item.term or item.event or ""
                if name ~= "" then
                    if exact then
                        -- a main name set to not matched gives no direct hit
                        -- (B533); the substring search below still lists it.
                        -- One set to capitals only hits with its capitals (S2)
                        if not item._name_off and XrayParser.exactHandleHit(name, qkeys)
                                and capsHit(item, name) then
                            match_field = "name"
                        end
                    elseif holds(name) then
                        match_field = "name"
                    end
                end
                -- Check aliases
                local i_aliases = ensure_array(item.aliases)
                if not match_field and i_aliases then
                    for _idx3, alias in ipairs(i_aliases) do
                        if exact then
                            if XrayParser.exactHandleHit(alias, qkeys) and capsHit(item, alias) then
                                match_field = "alias"
                                break
                            end
                        elseif holds(alias) then
                            match_field = "alias"
                            break
                        end
                    end
                end
                -- Check description/definition/significance
                if not match_field and not skip_description then
                    local desc = item.description or item.definition or item.significance or ""
                    if holds(desc) then
                        match_field = "description"
                    end
                end
                if match_field then
                    table.insert(results, {
                        item = item,
                        category_key = cat.key,
                        category_label = cat.label,
                        match_field = match_field,
                    })
                end
            end
        end
    end

    -- Sort: name matches first, then alias, then description
    local priority = { name = 1, alias = 2, description = 3 }
    sortKeepingEquals(results, function(a, b)
        return (priority[a.match_field] or 9) < (priority[b.match_field] or 9)
    end)

    return exact and XrayParser._preferAsWritten(results, qkeys) or results
end

--- Search the dormant ledger ("Carried from earlier books") the way
--- searchAll searches the live categories (S1, ref #90): name, then
--- aliases, then description (skipped under skip_description / exact);
--- Arabic normalization plus the ال-stripped query variant; exact = handle
--- equality, mirroring searchAll's exact mode. Read-only.
--- @param data table Parsed X-Ray data
--- @param query string
--- @param opts table|nil { exact, skip_description }
--- @return table Array of { stub, stub_idx, match_field, category_key,
---   source_title }, sorted name > alias > description
function XrayParser.searchLedger(data, query, opts)
    if type(data) ~= "table" or type(query) ~= "string" or query == "" then return {} end
    local ledger = data[XrayParser.DORMANT_KEY]
    if type(ledger) ~= "table" then return {} end
    local skip_description = opts and opts.skip_description
    local exact = opts and opts.exact
    if exact then skip_description = true end
    local normalize = XrayParser.normalizeArabic
    local query_lower = normalize(XrayParser.foldCase(repairSeparators(query)))
    local query_stripped = nil
    if XrayParser.containsArabic(query_lower) then
        local s = stripArabicArticle(query_lower)
        if s ~= query_lower and #s > 4 then query_stripped = s end
    end
    local qkeys = exact and XrayParser.exactQueryKeys(query)
    -- a direct hit holds the capitals of a name set to capitals only (the
    -- automatic rule reaches carried rows, B533 S3), as searchAll's does
    local function matches(text, stub)
        if type(text) ~= "string" or text == "" then return false end
        if exact then
            if not XrayParser.exactHandleHit(text, qkeys) then return false end
            local req, words = XrayParser.handleCaps(text, stub._caps)
            return not req or XrayParser.textCapsOk(query, req, words)
        end
        local t = normalize(XrayParser.foldCase(text))
        if t:find(query_lower, 1, true) then return true end
        return (query_stripped and t:find(query_stripped, 1, true)) and true or false
    end
    local results = {}
    for i, stub in ipairs(ledger) do
        if type(stub) == "table" and type(stub.name) == "string" and stub.name ~= "" then
            local match_field
            if matches(stub.name, stub) then
                match_field = "name"
            else
                local aliases = ensure_array(stub.aliases)
                if aliases then
                    for _idx, a in ipairs(aliases) do
                        if matches(a, stub) then
                            match_field = "alias"
                            break
                        end
                    end
                end
            end
            if not match_field and not skip_description and matches(stub.description) then
                match_field = "description"
            end
            if match_field then
                results[#results + 1] = {
                    stub = stub,
                    stub_idx = i,
                    match_field = match_field,
                    category_key = type(stub.category) == "string" and stub.category or "characters",
                    source_title = (type(stub.source) == "string" and stub.source ~= "")
                        and stub.source or nil,
                }
            end
        end
    end
    local priority = { name = 1, alias = 2, description = 3 }
    table.sort(results, function(a, b)
        if a.match_field ~= b.match_field then
            return (priority[a.match_field] or 9) < (priority[b.match_field] or 9)
        end
        return a.stub_idx < b.stub_idx
    end)
    return results
end

-- Typeset punctuation folded to the typed kind (B596): a book's curly
-- apostrophe (U+2019, U+2018; U+02BC in some texts) is the model's straight
-- one, its hyphen or non-breaking hyphen (U+2010, U+2011) the keyboard's.
-- The same substitution runs in every normalization the matching reads
-- (both match copies, the exact keys, the handles), so a span keeps its
-- bytes on each side; KOReader's own search folds the same way
-- (FOLD_APOSTROPHES, FOLD_HYPHENS). The Russian ё is folded to е here too: books
-- print either for the same name (Лёха, Леха), and both are two bytes.
local function foldPunctuation(s)
    if s:find("[\208\209][\129\145]") then
        s = s:gsub("\209\145", "\208\181"):gsub("\208\129", "\208\149")
    end
    return (s:gsub("\226\128[\152\153]", "'"):gsub("\202\188", "'"):gsub("\226\128[\144\145]", "-"))
end
XrayParser.foldPunctuation = foldPunctuation

-- One normalization for handle-vs-selection equality: lower + Arabic
-- normalize + whitespace collapse + trim (selections and JSON handles both
-- carry stray spacing), typeset apostrophes and hyphens as typed (B596).
local function exactKey(s)
    -- (the case fold is XrayParser.foldCase, looked up late: it is set at
    -- module load, below; "АННА" and "анна" route to "Анна", the sweep of
    -- 2026-11-06)
    s = XrayParser.normalizeArabic(XrayParser.foldCase(foldPunctuation(repairSeparators(s)))):gsub("\194\160", " "):gsub("%s+", " ")
    return s:match("^%s*(.-)%s*$") or s
end

-- The handles of a foldExactHandles set that decline (word_forms.lua), as
-- { key, required, words }: read only when no key equals the query. The key
-- of the list holds a byte no normalized name has.
local DECLINED_KEY = "\1declined"
local function foldDeclined(set, k, req, words)
    if WordForms.compile(k) then
        set[DECLINED_KEY] = set[DECLINED_KEY] or {}
        table.insert(set[DECLINED_KEY], { k, req, words })
    end
end

--- Fold every exact-matchable handle (name/term/event + aliases) of data's
--- entities into `set`. Each handle folds its exactKeys: the raw form, the
--- form without its bracketed gloss and a bracketed name in another script,
--- the names the marks match, so anything the marks layer underlines is
--- reachable by selecting exactly the underlined words (device 2026-08-14:
--- a parenthetical-suffixed entity was marked via its stripped form but the
--- raw-handle-only set refused the selection). Skips the
--- singleton categories searchAll skips. Feeds the memoized route index
--- behind the selection intercept (slice 2, ref #63).
--- A handle set to capitals only (B533 S2) folds { required, words } pairs
--- instead of true: a selection then routes only with those capitals, so a
--- long-press on the everyday word opens the dictionary, not the entry.
--- @param data table Parsed X-Ray data (user aliases already merged)
--- @param set table Accumulator: normalized handle -> true | { {required, words}, ... }
function XrayParser.foldExactHandles(data, set)
    local function fold(h, caps_on)
        local req, words = XrayParser.handleCaps(h, caps_on)
        for _i, k in ipairs(XrayParser.exactKeys(h)) do
            if not req then
                set[k] = true
            elseif set[k] ~= true then
                set[k] = set[k] or {}
                table.insert(set[k], { req, words })
            end
            foldDeclined(set, k, req, words)
        end
    end
    for _idx, cat in ipairs(XrayParser.getCategories(data) or {}) do
        if cat.key ~= "current_state" and cat.key ~= "current_position"
            and cat.key ~= "reader_engagement" and cat.key ~= "conclusion" then
            for _idx2, item in ipairs(cat.items) do
                local caps_on = type(item._caps) == "table" and item._caps or nil
                if not item._name_off then fold(item.name or item.term or item.event, caps_on) end
                local aliases = ensure_array(item.aliases)
                if aliases then
                    for _idx3, a in ipairs(aliases) do
                        fold(a, caps_on)
                    end
                end
            end
        end
    end
end

--- The query-side mirror against a foldExactHandles set: normalized
--- equality, plus the ال-stripped query variant for Arabic (query side only
--- — the handle side is never article-stripped, matching searchAll's exact
--- mode).
--- @param set table foldExactHandles accumulator
--- @param query string Raw query text
--- @return boolean
function XrayParser.matchExactHandle(set, query)
    for _i, k in ipairs(XrayParser.exactQueryKeys(query)) do
        local v = set[k]
        if v == true then return true end
        if type(v) == "table" then
            for _j, c in ipairs(v) do
                if XrayParser.textCapsOk(query, c[1], c[2]) then return true end
            end
        end
        -- The tapped word is a name in another case ("Михаилу")
        for _j, d in ipairs(set[DECLINED_KEY] or {}) do
            if WordForms.same(d[1], k)
                and (not d[2] or XrayParser.textCapsOk(query, d[2], d[3])) then return true end
        end
    end
    return false
end

--- Fold the dormant ledger's stub handles (name + aliases) into a
--- foldExactHandles set (S1, ref #90): carried entities join the exact
--- route index UNCONDITIONALLY — Names from Later Pages gates only
--- the ahead peek (Q8); an earlier book in the reading order is already-read
--- content. Same fold rules (raw + parenthetical-stripped forms).
--- @param data table Parsed X-Ray data
--- @param set table Accumulator: normalized handle -> true
function XrayParser.foldLedgerHandles(data, set)
    local ledger = type(data) == "table" and data[XrayParser.DORMANT_KEY]
    if type(ledger) ~= "table" then return end
    -- a carried name set to capitals only by the automatic rule (B533 S3)
    -- routes only with its capitals, as foldExactHandles folds an entry's
    local function fold(h, caps_on)
        local req, words = XrayParser.handleCaps(h, caps_on)
        for _i, k in ipairs(XrayParser.exactKeys(h)) do
            if not req then
                set[k] = true
            elseif set[k] ~= true then
                set[k] = set[k] or {}
                table.insert(set[k], { req, words })
            end
            foldDeclined(set, k, req, words)
        end
    end
    for _idx, stub in ipairs(ledger) do
        if type(stub) == "table" then
            local caps_on = type(stub._caps) == "table" and stub._caps or nil
            fold(stub.name, caps_on)
            local aliases = ensure_array(stub.aliases)
            if aliases then
                for _idx2, a in ipairs(aliases) do fold(a, caps_on) end
            end
        end
    end
end

--- Entity name + aliases as search terms: array of { text, regex } — regex =
--- the Arabic diacritics-tolerant pattern where applicable (EPUB engine
--- only). Rules: parenthetical strip, >2 chars, case-insensitive dedupe,
--- substring-minimal set (a term containing another term is dropped — the
--- short form already finds every occurrence of the long one, and keeping
--- both would double-count the same physical mention). Moved here from the
--- browser (slice 2) so the mention lists, the native-search launches AND
--- ambient marking share one term truth. The dropped longer variants come
--- back as a SECOND return for callers that paint spans rather than count
--- mentions (buildMarkEntities) — counting callers must keep ignoring it.
--- @param item table X-Ray entity item
--- @param item_title string|nil Fallback title when the item has no name
--- @return table terms Array of { text, regex? } (substring-minimal)
--- @return table dropped Longer variants removed by minimization
function XrayParser.collectSearchTerms(item, item_title)
    local terms, seen = {}, {}
    local caps_on = type(item._caps) == "table" and item._caps or nil
    local function add(t)
        if type(t) ~= "string" then return end
        local capitals = caps_on and caps_on[t:lower()]
        -- Strip parenthetical: "Theosis (Deification)" → "Theosis"
        t = t:gsub("%s*%(.-%)%s*", " ")
        t = t:match("^%s*(.-)%s*$") or ""
        if #t > 2 then
            local k = t:lower()
            if not seen[k] then
                seen[k] = true
                local term = {
                    text = t,
                    regex = XrayParser.buildSearchRegex(t),
                }
                -- B533 S2: a name set to capitals only carries what it
                -- requires (the PDF pass and KOReader's search session)
                if capitals then
                    local kept = XrayParser.matchNormalizeKeepCase(t)
                    local req = XrayParser.capsRequired(kept, true)
                    if req > 0 then
                        local n = 0
                        for _w in kept:gmatch("[^ ]+") do n = n + 1 end
                        term.caps, term.words = req, n
                    end
                end
                table.insert(terms, term)
            end
        end
    end
    if not item._name_off then add(item.name or item.term or item.event or item_title) end
    local aliases = item.aliases
    if type(aliases) == "string" then aliases = { aliases } end
    if type(aliases) == "table" then
        for _idx, a in ipairs(aliases) do add(a) end
    end
    local minimal, dropped = {}, {}
    for i, t in ipairs(terms) do
        local contains_other = false
        local t_lower = t.text:lower()
        for j, u in ipairs(terms) do
            if i ~= j and #u.text < #t.text
                and t_lower:find(u.text:lower(), 1, true) then
                contains_other = true
                break
            end
        end
        table.insert(contains_other and dropped or minimal, t)
    end
    return minimal, dropped
end

--- Ambient-marking entity list (slice 2, ref #78): one entry per markable
--- entity with its collectSearchTerms terms, its CATEGORY_FAMILY family
--- (unmapped categories are their own family) and a normalized variant of
--- each term for the cheap page-presence pre-check. Category gate =
--- TEXT_MATCH_EXCLUDED, the same truth countItemOccurrences uses.
--- Unlike the counting surfaces, the term set here INCLUDES the longer
--- variants the minimizer dropped, sorted longest-first: the widest form
--- present at an occurrence is the one that paints (device 2026-08-14: a
--- one-word alias contained in the entity's full three-word name marked
--- only the middle word of the full name). Zero steady-state cost — the
--- scan's presence pre-check already gates each term's one-time search on
--- the term actually appearing in the page text, so pages showing only the
--- short form never pay for the long one.
--- @param data table Parsed X-Ray data (user aliases already merged)
--- @return table entities Array of { name, category_key, family, terms }
function XrayParser.buildMarkEntities(data)
    local out = {}
    for _idx, cat in ipairs(XrayParser.getCategories(data) or {}) do
        if not TEXT_MATCH_EXCLUDED[cat.key] then
            for _idx2, item in ipairs(cat.items) do
                local terms, long_variants = XrayParser.collectSearchTerms(item, nil)
                for _idx3, lv in ipairs(long_variants) do
                    table.insert(terms, lv)
                end
                table.sort(terms, function(a, b) return #a.text > #b.text end)
                if #terms > 0 then
                    for _idx3, t in ipairs(terms) do
                        -- Whitespace-collapsed (NBSP too) to match the
                        -- layout-text haystack the marks scan collapses the
                        -- same way (line wraps arrive as newlines there)
                        t.norm = XrayParser.normalizeArabic(t.text:lower())
                            :gsub("\194\160", " "):gsub("%s+", " ")
                    end
                    table.insert(out, {
                        name = XrayParser.getItemName(item, cat.key),
                        category_key = cat.key,
                        family = XrayParser.CATEGORY_FAMILY[cat.key] or cat.key,
                        terms = terms,
                        -- The page matcher's forms (round 4): what the
                        -- marks match and paint; `terms` stays the
                        -- identity key for the cross-source claim
                        set = XrayParser.matchTermSet(item),
                    })
                end
            end
        end
    end
    return out
end

--- Mark-entity rows for the dormant ledger's stubs (S1, ref #90): the same
--- shape as buildMarkEntities, so carried entities paint and tap like live
--- ones (Q1: dotted — the identity is known and spoiler-safe; dashes stay
--- "ahead / identification-only"). TEXT_MATCH_EXCLUDED categories never
--- mark, mirroring the live rule.
--- @param data table Parsed X-Ray data
--- @return table Array of { name, category_key, family, terms, carried = true }
function XrayParser.buildLedgerMarkEntities(data)
    local out = {}
    local ledger = type(data) == "table" and data[XrayParser.DORMANT_KEY]
    if type(ledger) ~= "table" then return out end
    for _idx, stub in ipairs(ledger) do
        if type(stub) == "table" and type(stub.name) == "string" and stub.name ~= "" then
            local cat_key = type(stub.category) == "string" and stub.category or "characters"
            if not TEXT_MATCH_EXCLUDED[cat_key] then
                local terms, long_variants = XrayParser.collectSearchTerms(stub, nil)
                for _idx2, lv in ipairs(long_variants) do
                    table.insert(terms, lv)
                end
                table.sort(terms, function(a, b) return #a.text > #b.text end)
                if #terms > 0 then
                    for _idx2, tm in ipairs(terms) do
                        tm.norm = XrayParser.normalizeArabic(tm.text:lower())
                            :gsub("\194\160", " "):gsub("%s+", " ")
                    end
                    table.insert(out, {
                        name = stub.name,
                        category_key = cat_key,
                        family = XrayParser.CATEGORY_FAMILY[cat_key] or cat_key,
                        terms = terms,
                        set = XrayParser.matchTermSet(stub),
                        carried = true,
                    })
                end
            end
        end
    end
    return out
end

--- Rank likely alias-target entities for a handle the X-Ray does NOT know
--- (the no-hits "Add as alias of…" offer, ref #63): per-word substring
--- search over names+aliases, first-hit order, capped. A shared word is
--- the usual identity signal — a character reintroduced under a changed
--- name tends to keep part of it — while a fully novel handle yields
--- nothing and the caller falls back to the manual category pick.
--- TEXT_MATCH_EXCLUDED categories are never targets: user aliases exist to
--- mark and match text, which those never do.
--- @param data table Parsed X-Ray data (user aliases already merged)
--- @param query string The unknown handle
--- @param cap number|nil Max suggestions (default 6)
--- @return table results searchAll-shaped { item, category_key, category_label }
function XrayParser.suggestAliasTargets(data, query, cap)
    cap = cap or 6
    if not data or type(query) ~= "string" then return {} end
    local out, seen = {}, {}
    local words = {}
    for w in query:gmatch("%S+") do
        if #w > 2 then words[#words + 1] = w end
    end
    for _w, w in ipairs(words) do
        for _r, r in ipairs(XrayParser.searchAll(data, w, { skip_description = true })) do
            if not TEXT_MATCH_EXCLUDED[r.category_key] then
                local nm = XrayParser.getItemName(r.item, r.category_key)
                local k = nm and (r.category_key .. "\0" .. nm:lower()) or nil
                if k and not seen[k] then
                    seen[k] = true
                    out[#out + 1] = r
                    if #out >= cap then return out end
                end
            end
        end
    end
    return out
end

--- Find all X-Ray items appearing in chapter text
--- @param data table Parsed X-Ray data
--- @param chapter_text string The chapter text content
--- Counts honor cross-entity containment (B266): the exclusion list is
--- built per item from the same data.
--- @return table results Array of {item, category_key, category_label, count} sorted by count desc
function XrayParser.findItemsInChapter(data, chapter_text)
    if not chapter_text or chapter_text == "" then return {} end

    local categories = XrayParser.getCategories(data)
    if not categories or #categories == 0 then return {} end

    local text_lower = XrayParser.matchNormalize(chapter_text)
    local keep = XrayParser.alignedKeepCase(chapter_text, text_lower)
    local results = {}

    for _idx, cat in ipairs(categories) do
        if not TEXT_MATCH_EXCLUDED[cat.key] then
            for _idx2, item in ipairs(cat.items) do
                -- the containing handles (the costly part) only for a name
                -- the text holds at all: they only remove spans (the sweep
                -- of 2026-11-06)
                local count = XrayParser.countItemOccurrences(item, text_lower, nil, keep)
                if count > 0 then
                    local handles = XrayParser.containingMatchHandles(data, item)
                    if handles then
                        count = XrayParser.countItemOccurrences(item, text_lower, handles, keep)
                    end
                end
                if count > 0 then
                    table.insert(results, {
                        item = item,
                        category_key = cat.key,
                        category_label = cat.label,
                        count = count,
                    })
                end
            end
        end
    end

    -- Sort by mention count descending
    sortKeepingEquals(results, function(a, b) return a.count > b.count end)

    return results
end

--- Find characters appearing in chapter text using fuzzy name+alias matching
--- @param data table Parsed X-Ray data
--- @param chapter_text string The chapter text content
--- @return table results Array of {item, count} sorted by mention frequency (descending)
function XrayParser.findCharactersInChapter(data, chapter_text)
    if not chapter_text or chapter_text == "" then return {} end

    local characters = XrayParser.getCharacters(data)
    if not characters or #characters == 0 then return {} end

    local text_lower = XrayParser.matchNormalize(chapter_text)
    local keep = XrayParser.alignedKeepCase(chapter_text, text_lower)
    local results = {}

    for _idx, char in ipairs(characters) do
        local best_count = XrayParser.countItemOccurrences(char, text_lower, nil, keep)
        if best_count > 0 then
            local handles = XrayParser.containingMatchHandles(data, char)
            if handles then
                best_count = XrayParser.countItemOccurrences(char, text_lower, handles, keep)
            end
        end
        if best_count > 0 then
            table.insert(results, { item = char, count = best_count })
        end
    end

    -- Sort by mention count descending
    table.sort(results, function(a, b)
        return a.count > b.count
    end)

    return results
end

--- Check if an ASCII byte is a word character (letter or digit).
--- @param b number Byte value (must be < 128)
--- @return boolean
local function isAsciiWordByte(b)
    if b >= 48 and b <= 57 then return true end   -- 0-9
    if b >= 65 and b <= 90 then return true end   -- A-Z
    if b >= 97 and b <= 122 then return true end  -- a-z
    return false
end

--- Check if the character at a text position is a word character for boundary detection.
--- For ASCII bytes: checks letters and digits.
--- For multi-byte UTF-8: decodes the codepoint and checks known non-word ranges
--- (General Punctuation, Latin-1 symbols, CJK symbols, etc.).
--- @param text string The text
--- @param pos number Byte position to check
--- @param scan_back boolean If true, pos may be a continuation byte (last byte of preceding
---   character); scans back up to 3 bytes to find the leading byte and decode.
--- @return boolean true if it's a word character
local function isWordCharAt(text, pos, scan_back)
    local b = text:byte(pos)
    if not b then return false end

    -- ASCII: simple byte check
    if b < 128 then return isAsciiWordByte(b) end

    -- Multi-byte UTF-8: find the leading byte
    local lead_pos = pos
    if scan_back and b < 0xC0 then
        -- Continuation byte (0x80-0xBF): scan back to find leading byte
        for i = 1, 3 do
            local p = pos - i
            if p < 1 then return true end  -- Can't decode, assume word
            local pb = text:byte(p)
            if pb >= 0xC0 then lead_pos = p; break end
            if pb < 0x80 then return true end  -- Hit ASCII, malformed; assume word
        end
    end

    -- Decode codepoint from leading byte
    local lb = text:byte(lead_pos)
    if not lb or lb < 0xC0 then return true end  -- Can't decode, assume word
    local cp
    if lb < 0xE0 then
        -- 2-byte: U+0080-U+07FF (Latin Extended, Cyrillic, Arabic, etc.)
        local b2 = text:byte(lead_pos + 1)
        if not b2 then return true end
        cp = (lb - 0xC0) * 64 + (b2 - 0x80)
    elseif lb < 0xF0 then
        -- 3-byte: U+0800-U+FFFF (CJK, General Punctuation, symbols, etc.)
        local b2, b3 = text:byte(lead_pos + 1), text:byte(lead_pos + 2)
        if not b2 or not b3 then return true end
        cp = (lb - 0xE0) * 4096 + (b2 - 0x80) * 64 + (b3 - 0x80)
    else
        -- 4-byte: emoji/supplementary — treat as non-word boundary
        return false
    end

    -- Check known non-word Unicode ranges (punctuation, symbols, spaces)
    if cp >= 0x2000 and cp <= 0x206F then return false end  -- General Punctuation (smart quotes, dashes, ellipsis)
    if cp >= 0x00A0 and cp <= 0x00BF then return false end  -- Latin-1 symbols (guillemets, ©, etc.)
    if cp >= 0x2E00 and cp <= 0x2E7F then return false end  -- Supplemental Punctuation
    if cp >= 0x3000 and cp <= 0x303F then return false end  -- CJK Symbols and Punctuation
    -- the dandas (Devanagari and the other Indic scripts) and the Hebrew
    -- maqaf, paseq, sof pasuq, geresh and gershayim (the sweep of 2026-11-06)
    if cp == 0x0964 or cp == 0x0965 then return false end
    if cp == 0x05BE or cp == 0x05C0 or cp == 0x05C3 or cp == 0x05F3 or cp == 0x05F4 then return false end
    -- the Armenian marks (apostrophe to abbreviation mark, the full stop and
    -- the hyphen), the Ethiopic ones (wordspace to paragraph separator) and
    -- the Georgian paragraph separator: once these scripts took the boundary
    -- check (the sweep of 2026-11-06), a name before its script's own comma
    -- or full stop no longer matched (audit 2026-11-12)
    if (cp >= 0x055A and cp <= 0x055F) or cp == 0x0589 or cp == 0x058A then return false end
    if cp >= 0x1361 and cp <= 0x1368 then return false end
    if cp == 0x10FB then return false end

    -- Everything else (accented letters, Cyrillic, Greek, etc.): word character
    return true
end

--- Check if needle should skip word-boundary checking: the scripts where a
--- byte boundary is no word boundary, judged by code point (the sweep of
--- 2026-11-06: every 3-byte script skipped it, so a Vietnamese, Devanagari
--- or Hebrew name counted inside a longer word).
--- - Arabic and Syriac: the Arabic branch's own prefix rule takes over
--- - the scripts written without spaces between words: Thai, Lao, Tibetan,
---   Myanmar, Khmer, Hangul, kana and CJK with their compatibility and
---   fullwidth forms, and every 4-byte character (CJK extension B and on)
--- Latin (Vietnamese included), Cyrillic, Greek, Armenian, Hebrew, Georgian
--- and the Indic scripts keep the boundary check.
--- @param str string Text to check
--- @return boolean
local function skipBoundaryCheck(str)
    local i, n = 1, #str
    while i <= n do
        local b = str:byte(i)
        if b < 0x80 then
            i = i + 1
        elseif b >= 0xF0 then
            return true
        elseif b >= 0xE0 then
            local b2, b3 = str:byte(i + 1), str:byte(i + 2)
            if not (b2 and b3) then return true end
            local cp = (b - 0xE0) * 4096 + (b2 - 0x80) * 64 + (b3 - 0x80)
            if (cp >= 0x0E00 and cp <= 0x0EFF)      -- Thai, Lao
                or (cp >= 0x0F00 and cp <= 0x0FFF)  -- Tibetan
                or (cp >= 0x1000 and cp <= 0x109F)  -- Myanmar
                or (cp >= 0x1100 and cp <= 0x11FF)  -- Hangul jamo
                or (cp >= 0x1780 and cp <= 0x17FF)  -- Khmer
                or (cp >= 0x2E80 and cp <= 0x9FFF)  -- CJK radicals, kana, Hangul compatibility, CJK unified
                or (cp >= 0xA960 and cp <= 0xA97F)  -- Hangul jamo extended A
                or (cp >= 0xAC00 and cp <= 0xD7FF)  -- Hangul syllables, jamo extended B
                or (cp >= 0xF900 and cp <= 0xFAFF)  -- CJK compatibility ideographs
                or (cp >= 0xFF00 and cp <= 0xFFEF) then  -- halfwidth and fullwidth forms
                return true
            end
            i = i + 3
        elseif b >= 0xC0 then
            local b2 = str:byte(i + 1)
            if not b2 then return true end
            local cp = (b - 0xC0) * 64 + (b2 - 0x80)
            if cp >= 0x0600 and cp <= 0x074F then return true end  -- Arabic, Syriac
            i = i + 2
        else
            i = i + 1  -- a stray continuation byte
        end
    end
    return false
end

--- True when the two bytes at p are an Arabic letter (marks, digits and
--- punctuation are not: the matcher's text has its marks stripped).
local function isArabicLetterAt(t, p)
    local b1, b2 = t:byte(p, p + 1)
    if not b1 or b1 < 0xD8 or b1 > 0xDB or not b2 then return false end
    local cp = (b1 - 0xC0) * 64 + (b2 - 0x80)
    return (cp >= 0x0620 and cp <= 0x064A) or (cp >= 0x066E and cp <= 0x06D3)
end

--- The Arabic letters in s (0 for text in any other script).
local function arabicLetterCount(s)
    local n = 0
    for p = 1, #s - 1 do
        if isArabicLetterAt(s, p) then n = n + 1 end
    end
    return n
end

-- What an Arabic word may carry before a name, in order: the question alef,
-- a conjunction (و ف), a preposition or the future marker (ب ك ل س), the
-- article (ال, written لل after ل). Skeleton letters, alef forms unified.
local ARABIC_PREFIXES = {}
do
    local ALIF, LAM = "\216\167", "\217\132"
    for _i, q in ipairs({ "", ALIF }) do
        for _j, c in ipairs({ "", "\217\136", "\217\129" }) do
            for _k, p in ipairs({ "", "\216\168", "\217\131", "\216\179", LAM }) do
                for _m, a in ipairs({ "", ALIF .. LAM }) do
                    if p == LAM and a ~= "" then
                        ARABIC_PREFIXES[q .. c .. LAM .. LAM] = true
                    else
                        ARABIC_PREFIXES[q .. c .. p .. a] = true
                    end
                end
            end
        end
    end
end
-- Letters a word may carry after a name: a pronoun or a plural ending
local MAX_ARABIC_SUFFIX = 3

--- An Arabic match counts where a word starts (after its allowed prefixes)
--- and ends within MAX_ARABIC_SUFFIX letters of the word's end (B339: "رض"
--- from "الأرض" matched inside "معرضون").
local function arabicWordMatch(text, s, e)
    local ws = s
    while ws > 2 and isArabicLetterAt(text, ws - 2) do ws = ws - 2 end
    if not ARABIC_PREFIXES[text:sub(ws, s - 1)] then return false end
    local we, letters = e, 0
    while isArabicLetterAt(text, we + 1) do
        we = we + 2
        letters = letters + 1
        if letters > MAX_ARABIC_SUFFIX then return false end
    end
    return true
end

--- Collect match spans of a substring in text (plain search).
--- For Latin/Cyrillic/Greek: uses word-boundary matching to prevent false positives.
--- For Arabic: the start of a word, allowed prefixes and short endings (arabicWordMatch).
--- For CJK/Thai: skips boundary matching (see skipBoundaryCheck).
--- @param text string Haystack (already lowered)
--- @param needle string Needle (already lowered)
--- @return table spans Array of {start, end_pos} pairs
function XrayParser._collectMatchSpans(text, needle)
    -- A Russian name matches in every case (word_forms.lua)
    local declined = WordForms.compile(needle)
    if declined then return WordForms.spans(text, declined, isWordCharAt) end
    local spans = {}
    local pos = 1
    local needle_len = #needle
    local text_len = #text
    local skip_boundaries = skipBoundaryCheck(needle)
    local arabic = skip_boundaries and XrayParser.containsArabic(needle)
    while true do
        local start = text:find(needle, pos, true)
        if not start then break end
        local end_pos = start + needle_len - 1
        if arabic then
            if arabicWordMatch(text, start, end_pos) then
                spans[#spans + 1] = {start, end_pos}
            end
        elseif skip_boundaries then
            spans[#spans + 1] = {start, end_pos}
        else
            -- Check word boundaries: character before/after must be non-word
            local before_ok = (start == 1) or not isWordCharAt(text, start - 1, true)
            local after_ok = (end_pos >= text_len) or not isWordCharAt(text, end_pos + 1, false)
            if before_ok and after_ok then
                spans[#spans + 1] = {start, end_pos}
            end
        end
        pos = start + needle_len
    end
    return spans
end

--- Count occurrences of a substring in text (convenience wrapper).
--- @param text string Haystack (already lowered)
--- @param needle string Needle (already lowered)
--- @return number count
function XrayParser._countOccurrences(text, needle)
    return #XrayParser._collectMatchSpans(text, needle)
end

-- ── The one text matcher (docs/xray_marks_freeze_plan.md, round 4) ─────────
-- The marks, the Mentions view, Mentions by Chapter and the per-book name
-- index (koassistant_xray_index.lua) all match X-Ray names against book text
-- through matchNormalize + matchTermSet + _collectMatchSpans, so an
-- underline, a count and a mention list agree. Latin, Cyrillic and Greek
-- names match whole words; CJK and Thai match substrings (particles,
-- no spaces between words). Arabic names match where a word starts, after
-- the prefixes a word carries (و ف ب ك ل س, the article), with at most three
-- letters after them (B339): every combining mark of the text is optional,
-- the dagger alef included (Uthmani spelling writes a long vowel as a mark),
-- an alef inside a word of the name is optional, the article may drop, and
-- a form needs three letters.

-- Case fold: KOReader's utf8proc NFKC case fold (Cyrillic, Greek and
-- accented Latin fold like ASCII; ligatures, superscripts and presentation
-- forms become plain characters; format characters drop) when it loads,
-- string.lower otherwise (unit tests). Only pure ASCII takes the cheap path:
-- the fold must not depend on what else is in the string, or a page read
-- whole (the index) and word by word (the marks) would disagree ("adam¹").
local foldCase = string.lower
do
    local ok, Utf8Proc = pcall(require, "ffi/utf8proc")
    if ok and type(Utf8Proc) == "table" and type(Utf8Proc.lowercase) == "function" then
        foldCase = function(text)
            if not text:find("[\128-\255]") then return text:lower() end
            -- never invalid UTF-8 into utf8proc: it ends the app (utf8Mask)
            text = require("koassistant.request.scope_resolver").utf8Mask(text)
            local folded_ok, folded = pcall(Utf8Proc.lowercase, text, true)
            if folded_ok and type(folded) == "string" then return folded end
            return text:lower()
        end
    end
end

--- Arabic for matching: marks stripped (the dagger alef too, unlike
--- normalizeArabic, which keeps it as a letter for exact-name identity),
--- tatweel dropped, alef forms unified.
local function arabicMatchSkeleton(str)
    if not str:find(ARABIC_QUICK_CHECK_D8, 1, true)
        and not str:find(ARABIC_QUICK_CHECK_D9, 1, true)
        and not str:find(ARABIC_QUICK_CHECK_DB, 1, true) then
        return str
    end
    str = str:gsub(TANWIN_FATHAH_ALEF, "")
    str = str:gsub(TASHKEEL_PAT, "")
    str = str:gsub(SIGN_PAT, "")
    str = str:gsub(QURAN_MARK_PAT1, "")
    str = str:gsub(QURAN_MARK_PAT2, "")
    str = str:gsub(SUPERSCRIPT_ALEF, "")
    str = str:gsub(TATWEEL, "")
    str = str:gsub(ALEF_WASLA, ALEF)
    str = str:gsub(ALEF_MADDA, ALEF)
    str = str:gsub(ALEF_HAMZA_ABOVE, ALEF)
    str = str:gsub(ALEF_HAMZA_BELOW, ALEF)
    return str
end

--- Normalize text for matching: page text, chapter text and names alike.
--- Case folded, invisible format characters dropped (soft hyphen, zero-width
--- space/joiners, direction marks, word joiner, BOM), Arabic skeleton, every
--- whitespace run (no-break space included) one space, a typeset apostrophe
--- or hyphen as the typed one (B596).
--- @param s string
--- @return string
function XrayParser.matchNormalize(s)
    if type(s) ~= "string" or s == "" then return "" end
    s = foldCase(s)
    s = s:gsub("\194\173", ""):gsub("\226\128[\139-\143]", "")
        :gsub("\226\129\160", ""):gsub("\239\187\191", "")
    s = foldPunctuation(s)
    s = arabicMatchSkeleton(s)
    return (s:gsub("\194\160", " "):gsub("%s+", " "))
end

-- ── Capitals only (B533 S2, docs/xray_names_matching_plan.md 4.5) ─────────
-- A name set to capitals only matches where every word of it that starts
-- with a capital starts with one in the text too. The first word of a name
-- of two words or more is free ("the Drowned" mid-sentence), all-caps text
-- passes, and a word in a script without case counts as capitalized. The
-- matcher finds a span in folded text; the capitals are read at the same
-- bytes of the text normalized WITHOUT the fold (alignedKeepCase: a
-- character the fold changes in length takes its folded bytes, so the
-- bytes after it still line up, B598), and a span whose bytes do not fold
-- back to the match counts as capitalized: as before, never a mention lost.

-- Composition only (the fold also composes, so decomposed accents keep
-- their length on both sides); identity in unit tests
local composeNFC = function(s) return s end
local upperChar, lowerChar = string.upper, string.lower
do
    local ok, Utf8Proc = pcall(require, "ffi/utf8proc")
    if ok and type(Utf8Proc) == "table" then
        if type(Utf8Proc.normalize_NFC) == "function" then
            composeNFC = function(text)
                if not text:find("[\128-\255]") then return text end
                text = require("koassistant.request.scope_resolver").utf8Mask(text)
                local nok, out = pcall(Utf8Proc.normalize_NFC, text)
                if nok and type(out) == "string" then return out end
                return text
            end
        end
        if type(Utf8Proc.uppercase_dumb) == "function" and type(Utf8Proc.lowercase_dumb) == "function" then
            upperChar = function(ch)
                if #ch == 1 then return ch:upper() end
                local cok, out = pcall(Utf8Proc.uppercase_dumb, ch)
                return cok and out or ch
            end
            lowerChar = function(ch)
                if #ch == 1 then return ch:lower() end
                local cok, out = pcall(Utf8Proc.lowercase_dumb, ch)
                return cok and out or ch
            end
        end
    end
end

--- matchNormalize without the case fold: the same bytes wherever folding
--- keeps a character's length, so a span found in the folded text reads here
--- with its capitals.
function XrayParser.matchNormalizeKeepCase(s)
    if type(s) ~= "string" or s == "" then return "" end
    s = composeNFC(s)
    s = s:gsub("\194\173", ""):gsub("\226\128[\139-\143]", "")
        :gsub("\226\129\160", ""):gsub("\239\187\191", "")
    s = foldPunctuation(s)
    s = arabicMatchSkeleton(s)
    return (s:gsub("\194\160", " "):gsub("%s+", " "))
end

XrayParser.foldCase = foldCase
-- Seams for the marks' containment pass (koassistant/xray/xray_marks.lua)
-- and its test: the word test and the scripts without word boundaries
XrayParser._isWordCharAt = isWordCharAt
XrayParser._skipBoundaryCheck = skipBoundaryCheck

-- The start of the character at or after byte i (a continuation byte is
-- skipped)
local function charStart(s, i)
    while i <= #s do
        local b = s:byte(i)
        if b < 0x80 or b >= 0xC0 then return i end
        i = i + 1
    end
    return #s + 1
end

-- A run of non-ASCII text aligned to its fold: a piece whose fold keeps
-- its length is copied; one that changes is split at the character nearest
-- its middle, down to the one character, which takes its folded bytes
-- (O(k log n) folds for k such characters in a run of n)
local function alignRun(piece, out)
    local folded = XrayParser.foldCase(piece)
    if #folded == #piece then
        out[#out + 1] = piece
        return
    end
    local mid = charStart(piece, math.floor(#piece / 2) + 1)
    if mid <= 1 or mid > #piece then
        -- One character whose fold changes its length. A capital keeps its
        -- capital: the fold with its first letter upper-cased, when that has
        -- the fold's length and folds back to it (the dotted capital I
        -- becomes "I" and the combining dot, a full-width capital its plain
        -- capital). Taking the fold as it is read every such capital as
        -- lowercase: a name set to capitals only stopped matching wherever
        -- its first letter was one, and the automatic rule counted its
        -- capitalized uses as lowercase (audit 2026-11-12).
        if lowerChar(piece) ~= piece then
            local c = folded:byte(1)
            local n = c and (c < 0x80 and 1 or c < 0xE0 and 2 or c < 0xF0 and 3 or 4) or 0
            if n > 0 then
                local capital = upperChar(folded:sub(1, n)) .. folded:sub(n + 1)
                if #capital == #folded and capital ~= folded and XrayParser.foldCase(capital) == folded then
                    out[#out + 1] = capital
                    return
                end
            end
        end
        out[#out + 1] = folded
        return
    end
    alignRun(piece:sub(1, mid - 1), out)
    alignRun(piece:sub(mid), out)
end

--- matchNormalizeKeepCase aligned byte for byte to `norm`, the same text
--- through matchNormalize: a character the fold changes in length (a
--- ligature, a superscript, a full-width mark, a dotted capital I, a
--- fraction) takes its folded bytes, so a span found in `norm` after it
--- still reads its capitals at the right bytes (B598: one such character
--- used to shift the copy for the rest of the page, and every later
--- occurrence passed the capitals test as unreadable). The copy as it is
--- when the lengths agree already, or when the rebuilt copy still differs
--- (a fold that merges or splits characters).
function XrayParser.alignedKeepCase(text, norm)
    local keep = XrayParser.matchNormalizeKeepCase(text)
    if type(norm) ~= "string" or #keep == #norm or not keep:find("[\128-\255]") then return keep end
    local out, last = {}, 1
    for s, e in keep:gmatch("()[\128-\255]+()") do
        if s > last then out[#out + 1] = keep:sub(last, s - 1) end
        alignRun(keep:sub(s, e - 1), out)
        last = e
    end
    if last <= #keep then out[#out + 1] = keep:sub(last) end
    local aligned = table.concat(out)
    if #aligned == #norm then return aligned end
    return keep
end

local function firstChar(word)
    local c = word:byte(1)
    if not c then return "" end
    local n = c < 0x80 and 1 or c < 0xE0 and 2 or c < 0xF0 and 3 or 4
    return word:sub(1, n)
end

-- A word that starts with a letter which has an uppercase form other than
-- itself (a lowercase letter); and one that starts with an uppercase letter
local function startsLower(word)
    local ch = firstChar(word)
    return ch ~= "" and upperChar(ch) ~= ch
end
local function startsUpper(word)
    local ch = firstChar(word)
    return ch ~= "" and lowerChar(ch) ~= ch
end
-- Exported: the picture popup's entry suggestions read capitals too (B537)
XrayParser.startsUpper = startsUpper

--- Which words of a span start with a capital: bit k (from 0) for word k+1,
--- set unless that word starts with a lowercase letter.
--- @param span string matchNormalizeKeepCase text (single spaces)
function XrayParser.capsMask(span)
    local mask, bit = 0, 1
    for word in span:gmatch("[^ ]+") do
        if not startsLower(word) then mask = mask + bit end
        bit = bit * 2
    end
    return mask
end

--- The capitals a form of a name requires: bit k for its word k+1 when that
--- word starts with a capital; the first word free when `first_free` and the
--- form has two words or more. 0 = nothing to require.
--- @param kept string the form as written, matchNormalizeKeepCase'd
function XrayParser.capsRequired(kept, first_free)
    local words = {}
    for word in kept:gmatch("[^ ]+") do words[#words + 1] = word end
    local mask, bit = 0, 1
    for i, word in ipairs(words) do
        if not (first_free and i == 1 and #words > 1) and startsUpper(word) then
            mask = mask + bit
        end
        bit = bit * 2
    end
    return mask
end

--- Whether a span's capitals hold every capital the form requires.
function XrayParser.capsPass(mask, required)
    while required > 0 do
        if required % 2 == 1 and mask % 2 == 0 then return false end
        required = math.floor(required / 2)
        mask = math.floor(mask / 2)
    end
    return true
end

--- Whether the span [s, e] of folded text `norm` holds the required capitals,
--- read in its unfolded twin `keep`. A span whose bytes do not fold back to
--- the match is unreadable and passes.
function XrayParser.spanCapsOk(norm, keep, s, e, required)
    local seg = keep:sub(s, e)
    if foldCase(seg) ~= norm:sub(s, e) then return true end
    return XrayParser.capsPass(XrayParser.capsMask(seg), required)
end

--- Whether a text (a hit as the book has it, a selection) holds the capitals
--- `required` asks of a form of `words` words; a text of another word count
--- is unreadable and passes.
function XrayParser.textCapsOk(text, required, words)
    local kept = (XrayParser.matchNormalizeKeepCase(text):match("^%s*(.-)%s*$")) or ""
    local n = 0
    for _w in kept:gmatch("[^ ]+") do n = n + 1 end
    if words and n ~= words then return true end
    return XrayParser.capsPass(XrayParser.capsMask(kept), required)
end

--- The capitals-only label's example pair for a name: as the text writes it
--- mid-sentence (a leading "The" lowercased) and all lowercase; nil when the
--- name has no capital to require.
function XrayParser.capsExample(name)
    if type(name) ~= "string" or name == "" then return nil end
    local kept = XrayParser.matchNormalizeKeepCase(name):match("^%s*(.-)%s*$") or ""
    if XrayParser.capsRequired(kept, true) == 0 then return nil end
    local shown = kept:gsub("^The (%S)", "the %1")
    return shown, foldCase(kept)
end

-- ── Automatic capitals (B533 S3, docs/xray_names_matching_plan.md 4.6) ─────
-- A name the reader left to the book is set to capitals only when the book
-- writes it both ways and the capitalized way is no stray: at least 3
-- occurrences mid-sentence with its capitals (P), at least 1 with none of
-- them (L), and P at least a quarter of P + L (the calibration of
-- 2026-10-22, docs/caps_calibration_2026-10-22.md). A sentence start and
-- text in capitals prove nothing. The name index records what each
-- occurrence shows (xray_index.lua); the matchers read the result through
-- the overlay (mergeUserAliases, AUTO_CAPS_KEY).

XrayParser.AUTO_CAPS = { min_p = 3, min_l = 1, share = 0.25 }
-- The overlay's key for the automatic choices (ActionCache.matchOverlay);
-- never written to the sidecar
XrayParser.AUTO_CAPS_KEY = "__auto_caps"

-- The marks around a sentence start: what may open it (quotes of every
-- tradition, the guillemets both ways, the low German quotes, a bracket,
-- the inverted Spanish marks, a dash, spaces) and what may close the
-- sentence before it (B599)
local OPENERS = { " ", "\"", "'", "(", "[", "\226\128\156", "\226\128\152", "\226\128\148", "\226\128\147",
    "\194\171", "\194\187", "\226\128\185", "\226\128\186", "\226\128\158", "\226\128\154", "\194\191", "\194\161" }
local CLOSERS = { "\"", "'", ")", "]", "\226\128\157", "\226\128\153",
    "\194\187", "\194\171", "\226\128\186", "\226\128\185", "\226\128\156" }
local function stripTail(s, marks)
    local changed = true
    while changed and s ~= "" do
        changed = false
        for _idx, m in ipairs(marks) do
            if s:sub(-#m) == m then
                s = s:sub(1, -#m - 1)
                changed = true
            end
        end
    end
    return s
end

--- Whether a word starts a sentence, from the text before it in its
--- paragraph: nothing but opening marks, or a sentence end before them
--- (. ! ? … : and their closing marks). A period after a listed
--- abbreviation or a single letter may or may not end one ("No. 5", "the
--- summer of No. 5. Summer came"): it counts as a start, which proves
--- nothing about the capital after it (B599: read as mid-sentence, three
--- "No. Summer" switched a name on).
--- @param before string the paragraph's text before the word (matchNormalizeKeepCase)
function XrayParser.startsSentence(before)
    if type(before) ~= "string" then return true end
    before = stripTail(before, OPENERS)
    if before == "" then return true end
    before = stripTail(before, CLOSERS)
    local last = before:sub(-1)
    if before:sub(-3) == "\226\128\166" or last == "!" or last == "?" or last == ":" then return true end
    if last ~= "." then return false end
    return true
end

--- Position of the first sentence terminator that really ends a sentence,
--- or nil. A period ends one where ScopeResolver.stopEnds says so (never after
--- "Mr.", "H.S.", "etc."); "?"/"!" and the marks of
--- other scripts (Arabic, Hindi, Armenian, Ethiopic) always end one.
function XrayParser.sentenceEnd(s)
    local stopEnds = require("koassistant.request.scope_resolver").stopEnds
    local pos = 1
    while true do
        local cut = s:find("[%.!%?]%s", pos)
        local acut, last
        for _idx, mark in ipairs({ "؟", "۔", "।", "॥", "։", "።" }) do
            local c = s:find(mark .. "%s", pos)
            if c and (not acut or c < acut) then acut, last = c, c + #mark - 1 end
        end
        if acut and (not cut or acut < cut) then return last end
        -- CJK full-width stops carry no following space (2026-08-25, ref #90:
        -- a CJK description never found a sentence end and fell to the cap)
        local ccut
        for _idx, mark in ipairs({ "。", "！", "？" }) do  -- plain finds: a [] class would match bytes
            local c = s:find(mark, pos, true)
            if c and (not ccut or c < ccut) then ccut = c end
        end
        if ccut and (not cut or ccut < cut) then return ccut + 2 end
        if not cut then return nil end
        if s:sub(cut, cut) ~= "." or stopEnds(s, cut) then return cut end
        pos = cut + 1
    end
end

--- Whether a span is written in capitals: no lowercase letter and at least
--- two capitals ("THE DROWNED", not "A" or "Gil").
function XrayParser.allCaps(span)
    local upper = 0
    for ch in tostring(span):gmatch("[\1-\127\194-\244][\128-\191]*") do
        if upperChar(ch) ~= ch then return false end
        if lowerChar(ch) ~= ch then upper = upper + 1 end
    end
    return upper >= 2
end

--- What one occurrence says about a name (B533 S3): "P" = mid-sentence with
--- every capital the name requires, "L" = with none of them, nil = it proves
--- nothing (a sentence start where only the first word's capital is
--- required, text in capitals, some capitals but not all).
--- @param required number capsRequired of the form
--- @param mask number capsMask of the occurrence
--- @param initial boolean the occurrence starts a sentence
--- @param upper boolean the occurrence is written in capitals
function XrayParser.capsEvidence(required, mask, initial, upper)
    local evidence = required or 0
    if initial and evidence % 2 == 1 then evidence = evidence - 1 end
    if evidence == 0 or upper then return nil end
    if XrayParser.capsPass(mask, evidence) then return "P" end
    local m, e = mask, evidence
    while e > 0 do
        if e % 2 == 1 and m % 2 == 1 then return nil end
        e, m = math.floor(e / 2), math.floor(m / 2)
    end
    return "L"
end

--- The automatic rule's switch: both ways, and the capitalized way no stray.
function XrayParser.autoCapsSwitch(p, l)
    local rule = XrayParser.AUTO_CAPS
    return (p or 0) >= rule.min_p and (l or 0) >= rule.min_l and p >= rule.share * (p + l)
end

-- One character as a regex atom for crengine's search (SRELL, which reads
-- code points: the Arabic pattern's \uXXXX convention): ASCII escaped where
-- special, other BMP characters as \uXXXX
local function regexAtom(ch)
    if #ch == 1 then return (ch:gsub("([%.%+%*%?%[%]%^%$%(%)%{%}%|\\])", "\\%1")) end
    local c = ch:byte(1)
    local len = #ch
    local cp = c % (len == 4 and 8 or len == 3 and 16 or 32)
    for k = 2, len do cp = cp * 64 + ch:byte(k) % 64 end
    if cp > 0xFFFF then return ch end
    return string.format("\\u%04X", cp)
end

-- The typed apostrophe or hyphen, or the book's typeset one (B596: the plain
-- search folds them itself, a regex does not); nil for any other character
local function typesetAtom(ch)
    return ch == "'" and "['" .. regexAtom("\226\128\153") .. regexAtom("\226\128\152") .. regexAtom("\202\188") .. "]"
        or ch == "-" and "[-" .. regexAtom("\226\128\144") .. regexAtom("\226\128\145") .. "]" or nil
end

-- The matcher's text has е for ё (foldPunctuation): each finds both
local YE, YO = WordForms.YE, WordForms.YO

--- WordForms.regex of a name as written; nil when it does not decline.
local function declinedRegex(text, emit, upper)
    return WordForms.regex(XrayParser.matchNormalize(text):match("^%s*(.-)%s*$"), emit, upper)
end

--- The pattern a name needs in KOReader's search: the Arabic one, or a
--- Russian name in every case; nil when plain text finds it.
function XrayParser.buildSearchRegex(text)
    return XrayParser.buildArabicSearchRegex(text)
        or declinedRegex(text, function(s)
            return (s:gsub("[%.%+%*%?%[%]%^%$%(%)%{%}%|\\'%-]", function(ch)
                return typesetAtom(ch) or "\\" .. ch
            end):gsub(" ", "\\s+"):gsub(YE, "[" .. YE .. YO .. "]"))
        end)
end

--- KOReader's search pattern for one name, for a case-sensitive session, as
--- the matcher reads it: the first letter of each word `required` names
--- exact, every other letter in either case (B533: prev/next then stops where
--- the counts do).
--- @param text string the name as written (brackets stripped)
--- @param required number|nil capsRequired of the name (nil/0 = any case)
function XrayParser.caseSearchRegex(text, required)
    local function upper(s) return (s:gsub("[\208\209][\128-\191]", upperChar)) end
    local declined = declinedRegex(text, function(s, word)
        local out = {}
        for ch in s:gmatch("[\1-\127\194-\244][\128-\191]*") do
            local up, low = upperChar(ch), lowerChar(ch)
            local exact = word and #out == 0 and math.floor((required or 0) / 2 ^ (word - 1)) % 2 == 1
            if ch == " " then
                out[#out + 1] = "\\s+"
            elseif ch == YE then
                out[#out + 1] = "[" .. (exact and "" or YE .. YO) .. upper(YE .. YO) .. "]"
            elseif exact or up == low then
                out[#out + 1] = typesetAtom(ch) or regexAtom(up)
            else
                out[#out + 1] = "[" .. regexAtom(low) .. regexAtom(up) .. "]"
            end
        end
        return table.concat(out)
    end, upper)
    if declined then return declined end
    local out, word, at_word_start, req = {}, 0, true, required or 0
    local i, n = 1, #text
    while i <= n do
        local c = text:byte(i)
        local len = c < 0x80 and 1 or c < 0xE0 and 2 or c < 0xF0 and 3 or 4
        local ch = text:sub(i, i + len - 1)
        if ch:find("^%s$") then
            out[#out + 1] = "\\s+"
            while text:sub(i + 1, i + 1):find("^%s$") do i = i + 1 end
            at_word_start = true
        else
            if at_word_start then word = word + 1 end
            local exact = at_word_start and math.floor(req / 2 ^ (word - 1)) % 2 == 1
            local up, low = upperChar(ch), lowerChar(ch)
            if typesetAtom(ch) then
                out[#out + 1] = typesetAtom(ch)
            elseif exact or up == low then
                out[#out + 1] = regexAtom(ch)
            else
                out[#out + 1] = "[" .. regexAtom(low) .. regexAtom(up) .. "]"
            end
            at_word_start = false
        end
        i = i + len
    end
    return table.concat(out)
end

-- Alef-optional forms of an Arabic name: each alef inside a word kept or
-- dropped (Uthmani spelling writes a long vowel as a dagger alef, which the
-- skeleton drops). A word's first alef is always written, so it stays (B339:
-- "رض" from "الأرض" matched inside other words). More alefs than this keep
-- only the all-kept and all-dropped forms (16 forms at most).
local ALEF_VARIANT_CAP = 4
local function alefVariants(term)
    local positions = {}
    local from = 1
    while true do
        local s = term:find(ALEF, from, true)
        if not s then break end
        if s > 1 and term:byte(s - 1) ~= 32 then positions[#positions + 1] = s end
        from = s + #ALEF
    end
    if #positions == 0 then return { term } end
    if #positions > ALEF_VARIANT_CAP then
        local parts, last = {}, 1
        for _k, pos in ipairs(positions) do
            parts[#parts + 1] = term:sub(last, pos - 1)
            last = pos + #ALEF
        end
        parts[#parts + 1] = term:sub(last)
        return { term, table.concat(parts) }
    end
    local out = {}
    for mask = 0, 2 ^ #positions - 1 do
        local parts, last, m = {}, 1, mask
        for _k, pos in ipairs(positions) do
            if m % 2 == 1 then
                parts[#parts + 1] = term:sub(last, pos - 1)
                last = pos + #ALEF
            end
            m = math.floor(m / 2)
        end
        parts[#parts + 1] = term:sub(last)
        out[#out + 1] = table.concat(parts)
    end
    return out
end

local function trimSpaces(s)
    return s:match("^%s*(.-)%s*$") or s
end

-- The writing system of a letter, coarse (Latin-1 and Latin Extended count
-- as Latin; the Indic scripts share one entry). Digits, punctuation and
-- symbols belong to none.
local LETTER_SCRIPTS = {
    { 0x00C0, 0x024F, "latin" }, { 0x1E00, 0x1EFF, "latin" },
    { 0x0370, 0x03FF, "greek" }, { 0x1F00, 0x1FFF, "greek" },
    { 0x0400, 0x052F, "cyrillic" }, { 0x0531, 0x058A, "armenian" },
    { 0x0620, 0x065F, "arabic" }, { 0x066E, 0x06D5, "arabic" }, { 0x06FA, 0x06FF, "arabic" },
    { 0x0750, 0x077F, "arabic" }, { 0x08A0, 0x08FF, "arabic" },
    { 0xFB50, 0xFDFF, "arabic" }, { 0xFE70, 0xFEFF, "arabic" },
    { 0x0900, 0x0DFF, "indic" }, { 0x0E00, 0x0EFF, "thai" },
    { 0x0F00, 0x0FFF, "tibetan" }, { 0x1000, 0x109F, "myanmar" },
    { 0x10A0, 0x10FF, "georgian" }, { 0x1200, 0x139F, "ethiopic" },
    { 0x1780, 0x17FF, "khmer" },
    { 0x1100, 0x11FF, "hangul" }, { 0x3130, 0x318F, "hangul" }, { 0xAC00, 0xD7AF, "hangul" },
    { 0x3041, 0x30FF, "kana" }, { 0x31F0, 0x31FF, "kana" },
    { 0x3400, 0x4DBF, "han" }, { 0x4E00, 0x9FFF, "han" }, { 0xF900, 0xFAFF, "han" },
    { 0x20000, 0x3FFFF, "han" },
}

--- The scripts a text's letters are written in: { latin = true, ... }.
local function letterScripts(s)
    local out = {}
    local i, n = 1, #s
    while i <= n do
        local c = s:byte(i)
        if c < 0x80 then
            if (c >= 65 and c <= 90) or (c >= 97 and c <= 122) then out.latin = true end
            i = i + 1
        else
            local len = c >= 0xF0 and 4 or c >= 0xE0 and 3 or c >= 0xC0 and 2 or 1
            local cp = c % (len == 4 and 8 or len == 3 and 16 or 32)
            for k = 1, len - 1 do cp = cp * 64 + (s:byte(i + k) or 0x80) % 64 end
            for _r, r in ipairs(LETTER_SCRIPTS) do
                if cp >= r[1] and cp <= r[2] then
                    out[r[3]] = true
                    break
                end
            end
            i = i + len
        end
    end
    return out
end

--- The names one name or alias stands for: the text without its bracketed
--- parts, plus each bracketed part that is the name in another script. A
--- bracketed part tells entries apart ("Anna (the elder)", "(archetype)",
--- "(Norse tale)") and would match every use of its words; other names are
--- aliases. It is a name only when every letter is in a script the rest of
--- the name does not use ("The Old City (<Arabic>)", "Tokyo (東京)", an Arabic
--- name followed by its transliteration).
--- @param t string a name or alias as written
--- @return table names, the bracket-less one first (trimmed, not normalized)
local function handleNames(t)
    local outside = trimSpaces((t:gsub("%s*%(.-%)%s*", " ")))
    local names = { outside }
    if not t:find("(", 1, true) then return names end
    local own = letterScripts(outside)
    for inner in t:gmatch("%((.-)%)") do
        local scripts = letterScripts(inner)
        local other = next(scripts) ~= nil
        for s in pairs(scripts) do
            if own[s] then
                other = false
                break
            end
        end
        if other then names[#names + 1] = trimSpaces(inner) end
    end
    return names
end

--- What a name stands for in the text: without its bracketed part, folded as
--- the matcher folds it. Two names of one word are looked for in the same
--- places ("Lady", and "Lady (direwolf)" as a rebuild calls her), so what the
--- reader chose for the one holds for the other too.
--- @param name string
--- @return string
function XrayParser.nameWord(name)
    local word = trimSpaces(XrayParser.matchNormalize(handleNames(name)[1]))
    return word ~= "" and word or name:lower()
end

--- How the reader set the capitals of an entry's names (a record's `case`), to
--- be asked name by name: the name's own pick, else the one of a name of the
--- same word (two that differ: "any", as a form two names share is matched).
--- @param case table|nil { [name lowered] = "capitals" | "any" }
--- @return function|nil pick(name) -> "capitals" | "any" | nil; nil when nothing is set
function XrayParser.casePick(case)
    local by_word
    for term, how in pairs(type(case) == "table" and case or {}) do
        if type(term) == "string" and (how == "capitals" or how == "any") then
            by_word = by_word or {}
            local word = XrayParser.nameWord(term)
            if by_word[word] ~= "any" then by_word[word] = how end
        end
    end
    return by_word and function(name)
        return case[name:lower()] or by_word[XrayParser.nameWord(name)]
    end or nil
end

--- The exact-lookup keys of one name or alias: the text as written and each
--- of its names (handleNames), through the one exactKey rule. Exact search,
--- the route index and the carried list read the same keys, so a tap on
--- anything the marks underline finds its entry (B338).
--- @param h string
--- @return table keys, deduplicated and non-empty
function XrayParser.exactKeys(h)
    local keys, seen = {}, {}
    if type(h) ~= "string" or h == "" then return keys end
    local function add(s)
        local k = exactKey(s)
        if k ~= "" and not seen[k] then
            seen[k] = true
            keys[#keys + 1] = k
        end
    end
    add(h)
    for _i, n in ipairs(handleNames(h)) do add(n) end
    return keys
end

--- The query side of exact matching: the query's key, plus the ال-stripped
--- variant for Arabic (query side only: a handle is never article-stripped).
--- @param query string
--- @return table keys (empty for an empty query)
--- The results of a substring search (searchAll) whose entry IS the query by
--- one of its names: the one exact rule (exactHandleHit, so a bracketed
--- name answers to its name alone), a main name set to not matched giving
--- no hit, a capitals-only name hit only with its capitals, as searchAll's
--- own exact mode reads them (B601: the lookup's fast path compared the raw
--- names and opened an entry from either).
function XrayParser.exactLookupHits(results, query)
    local out = {}
    local qkeys = XrayParser.exactQueryKeys(query)
    if #qkeys == 0 then return out end
    for _idx, r in ipairs(results or {}) do
        local item = type(r) == "table" and r.item
        if type(item) == "table" then
            local handles = { { XrayParser.getItemName(item, r.category_key), item._name_off } }
            for _idx2, a in ipairs(ensure_array(item.aliases) or {}) do handles[#handles + 1] = { a } end
            for _idx2, h in ipairs(handles) do
                local name, off = h[1], h[2]
                if type(name) == "string" and not off and XrayParser.exactHandleHit(name, qkeys) then
                    local req, words = XrayParser.handleCaps(name, item._caps)
                    if not req or XrayParser.textCapsOk(query, req, words) then
                        out[#out + 1] = r
                        break
                    end
                end
            end
        end
    end
    return XrayParser._preferAsWritten(out, qkeys)
end

function XrayParser.exactQueryKeys(query)
    if type(query) ~= "string" or query == "" then return {} end
    local q = exactKey(query)
    if q == "" then return {} end
    local keys = { q }
    if XrayParser.containsArabic(q) then
        local s = stripArabicArticle(q)
        if s ~= q and #s > 4 then keys[2] = s end
    end
    return keys
end

--- True when one of a handle's exact keys is one of the query's keys.
--- @param h string a name or alias as written
--- @param qkeys table XrayParser.exactQueryKeys(query)
--- @param as_written boolean|nil the name itself only, none of its case forms
function XrayParser.exactHandleHit(h, qkeys, as_written)
    for _i, k in ipairs(XrayParser.exactKeys(h)) do
        for _j, q in ipairs(qkeys) do
            if k == q or (not as_written and WordForms.same(k, q)) then return true end
        end
    end
    return false
end

--- Exact results without those that are the query only in another case, when
--- one of them is the query as written: "Александра" opens Александра, not
--- Александр too.
local function preferAsWritten(results, qkeys)
    local kept = {}
    for _idx, r in ipairs(results) do
        local item = r.item
        local hit = XrayParser.exactHandleHit(item.name or item.term or item.event or "", qkeys, true)
        for _idx2, a in ipairs(ensure_array(item.aliases) or {}) do
            hit = hit or (type(a) == "string" and XrayParser.exactHandleHit(a, qkeys, true))
        end
        if hit then kept[#kept + 1] = r end
    end
    return #kept > 0 and kept or results
end
XrayParser._preferAsWritten = preferAsWritten

--- What a handle set to capitals only requires (B533 S2), read from its name
--- without brackets: required, word count; nil when it is not set to
--- capitals only (`caps_on` = an entry's `_caps`) or requires nothing.
function XrayParser.handleCaps(h, caps_on)
    if not (caps_on and type(h) == "string" and caps_on[h:lower()]) then return nil end
    local kept = trimSpaces(XrayParser.matchNormalizeKeepCase(handleNames(h)[1]))
    local req = XrayParser.capsRequired(kept, true)
    if req == 0 then return nil end
    local n = 0
    for _w in kept:gmatch("[^ ]+") do n = n + 1 end
    return req, n
end

-- matchTermSet memo: the same item table asks many times per view (every
-- other entity's containment check), keyed weakly with a name+aliases
-- signature so an alias edited in place is never served stale
local term_set_memo = setmetatable({}, { __mode = "k" })

--- The match forms of one entity: its name, a bracketed part of it written
--- in another script (the name in the book's other language), and every
--- alias, normalized, plus the article-dropped (Arabic; English "the" while
--- two words remain) and Arabic alef-optional forms. `all` is longest first (the widest form present paints), `minimal`
--- the forms that contain no other form, `source` maps each form to the name
--- or alias as written (what a tap on it opens), `caps` the forms of a name
--- set to capitals only with the capitals each requires (capsRequired; nil
--- when none), `anchors` what every case form of a form starts with. nil when
--- the name is two bytes or shorter (the counting rule since the Mentions view
--- shipped).
--- @param item table X-Ray entry
--- @param item_title string|nil name fallback
--- @return table|nil { all, minimal, source, caps, anchors }
function XrayParser.matchTermSet(item, item_title)
    if type(item) ~= "table" then return nil end
    local name = getItemSearchName(item) or item_title
    if type(name) ~= "string" or #name <= 2 then return nil end
    local aliases = ensure_array(item.aliases)
    -- B533 S2: the names set to capitals only (the reader's record, merged
    -- by mergeUserAliases as `_caps`, keyed by the name as written, lowered)
    local caps_on = type(item._caps) == "table" and next(item._caps) and item._caps or nil
    local caps_sig = ""
    if caps_on then
        local ks = {}
        for k in pairs(caps_on) do ks[#ks + 1] = k end
        table.sort(ks)
        caps_sig = "\0caps\0" .. table.concat(ks, "\0")
    end
    local sig = name .. "\0" .. (aliases and table.concat(aliases, "\0") or "")
        .. (item._name_off and "\0off" or "") .. caps_sig
    local memo = term_set_memo[item]
    if memo and memo.sig == sig then return memo.set end

    local all, seen, source, caps, anycase = {}, {}, {}, {}, {}
    local function addForm(text, capitals)
        local norm = trimSpaces(XrayParser.matchNormalize(text))
        if #norm <= 2 then return end
        -- The capitals each form requires (the article-dropped form keeps
        -- every capital of what remains: its free word was the article)
        local req_full, req_rest
        if capitals then
            local kept = trimSpaces(XrayParser.matchNormalizeKeepCase(text))
            if foldCase(kept) == norm then
                req_full = XrayParser.capsRequired(kept, true)
                local kept_rest = kept:match("^%S+ (.+)$")
                req_rest = kept_rest and XrayParser.capsRequired(kept_rest, false)
            end
        end
        local forms, reqs = { norm }, { req_full }
        if XrayParser.containsArabic(norm) then
            local stripped = trimSpaces(stripArabicArticle(norm))
            if stripped ~= norm and #stripped > 4 then forms[2] = stripped end
            -- li- + al- drops the article's alef ("للأرض"), and three lams
            -- in a row are written as two ("لله", "لليل"). B339: the first
            -- alef of a word is otherwise never optional.
            if norm:sub(1, AL_PREFIX_LEN) == AL_PREFIX then
                local lil = "\217\132" .. norm:sub(#ALEF + 1)
                if lil:sub(1, 6) == "\217\132\217\132\217\132" then lil = lil:sub(3) end
                forms[#forms + 1] = lil
            end
        else
            -- A leading English article: "The Wise Old Man" is as often "a
            -- wise old man" or "this wise old man". The phrase without it
            -- matches too while two words or more remain ("The Sun" keeps
            -- its article: "sun" alone would match every sun).
            local rest = norm:match("^the (.+)$")
            if rest and rest:find(" ", 1, true) then
                forms[#forms + 1] = rest
                reqs[#forms] = req_rest
            end
        end
        for f_idx, form in ipairs(forms) do
            local req = reqs[f_idx]
            for _v, v in ipairs(alefVariants(form)) do
                v = trimSpaces(v)
                -- An Arabic form of two letters sits inside countless words
                -- (a pronoun, a dropped-alef skeleton): three letters at least
                local letters = arabicLetterCount(v)
                if #v > 2 and (letters == 0 or letters >= 3) then
                    if not seen[v] then
                        seen[v] = true
                        all[#all + 1] = v
                        source[v] = text
                    end
                    if not capitals then
                        -- a name in any case shares the form: any case wins
                        anycase[v] = true
                        caps[v] = nil
                    elseif not anycase[v] and not caps[v] and req and req > 0 then
                        caps[v] = req
                    end
                end
            end
        end
    end
    local function addName(t)
        if type(t) ~= "string" then return end
        local capitals = caps_on and caps_on[t:lower()] or nil
        for _i, n in ipairs(handleNames(t)) do addForm(n, capitals) end
    end
    -- B533: a main name set to not matched matches nothing; the aliases still do
    if not item._name_off then addName(name) end
    if aliases then
        for _idx, a in ipairs(aliases) do addName(a) end
    end
    local set
    if #all > 0 then
        table.sort(all, function(a, b)
            if #a ~= #b then return #a > #b end
            return a < b
        end)
        local minimal = {}
        for i, t in ipairs(all) do
            local contains = false
            for j, u in ipairs(all) do
                if i ~= j and XrayParser.handleContainsWord(t, u) then
                    contains = true
                    break
                end
            end
            if not contains then minimal[#minimal + 1] = t end
        end
        local anchors = {}
        for _idx, t in ipairs(all) do anchors[t] = WordForms.anchor(t) end
        set = { all = all, minimal = minimal, source = source, caps = next(caps) and caps or nil,
            anchors = anchors }
    end
    term_set_memo[item] = { sig = sig, set = set }
    return set
end

--- Cross-entity containment for the matcher (B266): the forms of OTHER
--- entries that contain one of this entry's forms ("vivian kubrick" for the
--- entry "Kubrick"). An occurrence inside one of them is that entry's
--- mention. Minimized: a form containing another listed form is dropped.
--- @param data table Parsed X-Ray data
--- @param item table The entry
--- @return table|nil forms (normalized strings), nil when none
function XrayParser.containingMatchHandles(data, item)
    local own_set = XrayParser.matchTermSet(item)
    if not (data and own_set) then return nil end
    local own = {}
    for _idx, t in ipairs(own_set.all) do own[t] = true end
    local found, seen = {}, {}
    for _idx, cat in ipairs(XrayParser.getCategories(data) or {}) do
        if not TEXT_MATCH_EXCLUDED[cat.key] then
            for _idx2, other in ipairs(cat.items) do
                local oset = other ~= item and XrayParser.matchTermSet(other)
                if oset then
                    for _idx3, h in ipairs(oset.all) do
                        if not own[h] and not seen[h] then
                            for _idx4, t in ipairs(own_set.minimal) do
                                if XrayParser.handleContainsWord(h, t) then
                                    seen[h] = true
                                    found[#found + 1] = h
                                    break
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    if #found == 0 then return nil end
    local minimal = {}
    for i, h in ipairs(found) do
        local contains_other = false
        for j, u in ipairs(found) do
            if i ~= j and XrayParser.handleContainsWord(h, u) then
                contains_other = true
                break
            end
        end
        if not contains_other then minimal[#minimal + 1] = h end
    end
    return minimal
end

--- Occurrences of one entity in a normalized text: the spans of every form,
--- minus those inside an occurrence of a containing form (B266), merged so a
--- longer form covering a shorter one is one occurrence. Each occurrence
--- keeps its widest form (`form`) for the tap text. With `keep` (the same
--- text through matchNormalizeKeepCase, or a piece builder's twin) a form
--- of a name set to capitals only counts only where the text has its
--- capitals (B533 S2); without it every form matches in any case.
--- @param norm string matchNormalize output
--- @param set table matchTermSet output
--- @param handles table|nil containing forms
--- @param keep string|nil the unfolded twin of norm
--- @return table array of { s, e, form = string } in text order
function XrayParser.occurrencesIn(norm, set, handles, keep)
    local spans = {}
    for _idx, t in ipairs(set.all) do
        if norm:find(set.anchors and set.anchors[t] or WordForms.anchor(t), 1, true) then
            local req = keep and set.caps and set.caps[t]
            for _idx2, sp in ipairs(XrayParser._collectMatchSpans(norm, t)) do
                if not req or XrayParser.spanCapsOk(norm, keep, sp[1], sp[2], req) then
                    spans[#spans + 1] = { sp[1], sp[2], t }
                end
            end
        end
    end
    if #spans == 0 then return spans end
    if handles and #handles > 0 then
        local ex = {}
        for _idx, h in ipairs(handles) do
            if norm:find(WordForms.anchor(h), 1, true) then
                for _idx2, sp in ipairs(XrayParser._collectMatchSpans(norm, h)) do
                    ex[#ex + 1] = sp
                end
            end
        end
        if #ex > 0 then
            local kept = {}
            for _idx, sp in ipairs(spans) do
                local inside = false
                for _idx2, x in ipairs(ex) do
                    if sp[1] >= x[1] and sp[2] <= x[2] then
                        inside = true
                        break
                    end
                end
                if not inside then kept[#kept + 1] = sp end
            end
            spans = kept
        end
    end
    return XrayParser.mergeSpans(spans)
end

--- Merge overlapping { s, e, form } spans into occurrences (the union rule
--- countItemOccurrences has always used), keeping each one's widest form.
function XrayParser.mergeSpans(spans)
    table.sort(spans, function(a, b)
        if a[1] ~= b[1] then return a[1] < b[1] end
        return a[2] > b[2]
    end)
    local out, cur = {}, nil
    for _idx, sp in ipairs(spans) do
        if cur and sp[1] <= cur[2] then
            if sp[2] > cur[2] then cur[2] = sp[2] end
            if sp[2] - sp[1] > cur.width then
                cur.width = sp[2] - sp[1]
                cur.form = sp[3]
            end
        else
            cur = { sp[1], sp[2], form = sp[3], width = sp[2] - sp[1] }
            out[#out + 1] = cur
        end
    end
    return out
end

--- Incremental builder of one normalized match string over a run of text
--- pieces (the words of a page with the separators the book has after or
--- before them), recording each piece's byte range in it, so a span found in
--- the string maps back to whole words. Whitespace runs collapse across
--- pieces exactly as matchNormalize collapses them in one string.
--- @param keep_case boolean|nil build the unfolded twin instead (B533 S2):
---   the same bytes wherever the fold keeps a piece's length; a piece it
---   does not is filled with bytes that never fold back, so a span over it
---   reads as unknown and passes
--- @return table builder: add(text, sep) → { first, last } or false (the
---   piece normalizes to nothing, e.g. a lone Quranic sign); len; result()
function XrayParser.newPieceNormalizer(keep_case)
    local b = { out = {}, len = 0, ends_space = true }
    local function push(chunk)
        if chunk == "" then return end
        if b.ends_space and chunk:byte(1) == 32 then chunk = chunk:sub(2) end
        if chunk == "" then return end
        b.out[#b.out + 1] = chunk
        b.len = b.len + #chunk
        b.ends_space = chunk:byte(-1) == 32
    end
    function b.add(text, sep)
        if sep and sep ~= "" then
            if sep:find("^%s+$") then push(" ") else push(XrayParser.matchNormalize(sep)) end
        end
        text = text or ""
        -- Fast path: ASCII (most pieces of Latin-script books)
        if not text:find("[\128-\255]") then
            if keep_case then
                text = text:gsub("%s+", " ")
            else
                text = text:lower():gsub("%s+", " ")
            end
        else
            local folded = XrayParser.matchNormalize(text)
            if keep_case then
                local kept = XrayParser.alignedKeepCase(text, folded)
                if #kept == #folded and foldCase(kept) == folded then
                    folded = kept
                else
                    folded = folded:gsub("[^ ]", "\1")
                end
            end
            text = folded
        end
        local before = b.len
        push(text)
        return b.len > before and { before + 1, b.len } or false
    end
    function b.result()
        return table.concat(b.out)
    end
    return b
end

--- One normalized match string over a run of text pieces, with each piece's
--- byte range in it (see newPieceNormalizer). The separators are the book's
--- own: none between CJK characters, an apostrophe inside "friend’s".
--- @param pieces array of { text = word (and the separator after it),
---   sep = text before it (optional) }
--- @param keep_case boolean|nil the unfolded twin instead (newPieceNormalizer)
--- @return string norm, table ranges
function XrayParser.normalizePieces(pieces, keep_case)
    local b = XrayParser.newPieceNormalizer(keep_case)
    local ranges = {}
    for i, p in ipairs(pieces) do ranges[i] = b.add(p.text, p.sep) end
    return b.result(), ranges
end

-- The bytes of the character that starts with byte `c`, and whether it is a
-- piece of its own: CJK, kana, Hangul and Thai (written without spaces)
local function charAt(c)
    local n = c < 0x80 and 1 or c < 0xE0 and 2 or c < 0xF0 and 3 or 4
    return n, n >= 3 and (c == 0xE0 or (c >= 0xE3 and c <= 0xED) or c == 0xEF)
end

--- Pieces of a raw text the way crengine walks it, for the matcher and the
--- mention snippets: a word with the whitespace after it, and CJK, kana,
--- Hangul and Thai one character each (the scripts written without spaces).
--- @param text string
--- @return table array of { text }
function XrayParser.textPieces(text)
    local pieces = {}
    for token, ws in text:gmatch("(%S+)(%s*)") do
        if not token:find("[\224\227-\237\239]") then
            pieces[#pieces + 1] = { text = token .. ws }
        else
            -- One piece per CJK/Thai character; runs of anything else stay whole
            local run = {}
            local i, len = 1, #token
            while i <= len do
                local n, alone = charAt(token:byte(i))
                local ch = token:sub(i, i + n - 1)
                if alone then
                    if #run > 0 then
                        pieces[#pieces + 1] = { text = table.concat(run) }
                        run = {}
                    end
                    pieces[#pieces + 1] = { text = ch }
                else
                    run[#run + 1] = ch
                end
                i = i + n
            end
            if #run > 0 then pieces[#pieces + 1] = { text = table.concat(run) } end
            pieces[#pieces].text = pieces[#pieces].text .. ws
        end
    end
    return pieces
end

--- A mention snippet around pieces [f, l]: up to `budget` bytes of context
--- each side, whitespace runs as single spaces.
--- @return string before, string match, string after
function XrayParser.snippetFromPieces(pieces, f, l, budget)
    budget = budget or 80
    local a, used = f, 0
    while a > 1 and used < budget do
        a = a - 1
        used = used + #pieces[a].text
    end
    local b = l
    used = 0
    while b < #pieces and used < budget do
        b = b + 1
        used = used + #pieces[b].text
    end
    local parts = {}
    for i = a, f - 1 do parts[#parts + 1] = pieces[i].text end
    local before = table.concat(parts)
    parts = {}
    for i = f, l do parts[#parts + 1] = pieces[i].text end
    -- The match's own trailing whitespace goes after the bold
    local match, match_ws = table.concat(parts):match("^(.-)(%s*)$")
    parts = { match_ws }
    for i = l + 1, b do parts[#parts + 1] = pieces[i].text end
    local after = table.concat(parts)
    return (before:gsub("%s+", " ")), (match:gsub("%s+", " ")), (after:gsub("%s+", " "))
end

--- The pieces an occurrence covers: first and last piece index whose range
--- overlaps [s, e], or nil when it covers none (text between pieces only).
function XrayParser.piecesForSpan(ranges, s, e)
    local first, last
    for i, r in ipairs(ranges) do
        if r then
            if r[2] >= s and r[1] <= e then
                first = first or i
                last = i
            elseif r[1] > e then
                break
            end
        end
    end
    return first, last
end

--- Pieces of a raw text cut finer than textPieces, for a name marked to the
--- letter ("Ann" in "Ann's,"): a run of letters and digits is one piece and
--- every other character one of its own, the space included. Each piece knows
--- the byte it starts at; together they are the text.
--- @param text string
--- @return table array of { text, at }
function XrayParser.finePieces(text)
    local pieces, from = {}, nil
    local i, len = 1, #text
    local function add(first, last)
        pieces[#pieces + 1] = { text = text:sub(first, last), at = first }
    end
    while i <= len do
        local n, alone = charAt(text:byte(i))
        if not alone and isWordCharAt(text, i) then
            from = from or i
        else
            if from then add(from, i - 1) end
            from = nil
            add(i, i + n - 1)
        end
        i = i + n
    end
    if from then add(from, len) end
    return pieces
end

-- Words after which a capitalized word is not somebody's own name: an
-- article ("the Rook lands", "les Rook", "The Captain"), and the words that
-- name a person after another one ("Ibn Rook", "Abu Rook")
local NO_NAME_AFTER = {}
for word in ("the le la les el los las il lo gli ibn bin bint abu abi umm banu"):gmatch("%a+") do
    NO_NAME_AFTER[word] = true
end

local short_names_memo = setmetatable({}, { __mode = "k" })

--- A person's first and last name, by which a text calls them without the
--- X-Ray listing it ("Gil" and "Rook" for "Mr. Gil Rook"): of the entry's own
--- name and of its other names. Of a description there are none ("The
--- Captain", "Gil's father"), nor a last name after a small word ("Gil of
--- Rook": the place's name).
--- @param item table a person's entry
--- @param set table its matchTermSet (what the answer is kept under)
--- @param firsts boolean first names count, as in a novel. In nonfiction the
---   people are called by their last names, and among them are groups, whose
---   first word is a word like any other ("Northern League")
--- @return table [folded word] = { word = as written, first = the first name
---   of the entry's own name, doubt = names nobody by itself: a first name in
---   nonfiction, a word of a bracketed part (it tells entries apart) }
local function shortNames(item, set, firsts)
    local out = short_names_memo[set]
    if out then return out end
    out = {}
    local function add(word, own_first, doubt)
        if #word <= 2 or not startsUpper(word) or XrayParser.allCaps(word) then return end
        local form = trimSpaces(XrayParser.matchNormalize(word))
        local had = out[form]
        if had then
            had.first, had.doubt = had.first or own_first, had.doubt and doubt
        else
            out[form] = { word = word, first = own_first, doubt = doubt }
        end
    end
    local function read(name, own, bracket)
        local words, names = {}, {}
        for word in name:gmatch("%S+") do words[#words + 1] = word end
        if #words < 2 and not bracket or NO_NAME_AFTER[foldCase(words[1] or "")] then return end
        for i, word in ipairs(words) do
            if XrayParser.matchNormalize(word):find("'s?$") then return end
            -- (a title or an initial with its period is no name)
            if not word:find("%.$") then
                names[#names + 1] = { word = word:gsub("^%p+", ""):gsub("%p+$", ""), at = i }
            end
        end
        local first, last = names[1], names[#names]
        if not first then return end
        if first ~= last or bracket then add(first.word, own and firsts, bracket or not firsts) end
        local before = (words[last.at - 1] or ""):gsub("^%p+", "")
        if startsUpper(before) and not NO_NAME_AFTER[foldCase(before)] then add(last.word, false, bracket) end
    end
    local function readAll(name, own)
        if type(name) ~= "string" then return end
        read(name:gsub("%s*%(.-%)%s*", " "), own)
        for inner in name:gmatch("%((.-)%)") do read(inner, false, true) end
    end
    if not item._name_off then readAll(getItemSearchName(item), true) end
    for _idx, alias in ipairs(ensure_array(item.aliases) or {}) do readAll(alias) end
    short_names_memo[set] = out
    return out
end

--- How a text writes the capitalized word at [s, e]: nil when it is part of
--- more there (another capitalized word beside it, a hyphen, an article:
--- "Miss Rook", "Gil Tarr", "the Rook lands"), else by itself, "first" in
--- its sentence, where a capital proves nothing, or "inside" it.
local function standsAlone(text, s, e)
    local before, after = text:sub(math.max(1, s - 60), s - 1), text:sub(e + 1, e + 40)
    if before:find("[%w\128-\255]%-$") or after:find("^%-[%w\128-\255]") then return nil end
    if startsUpper(after:match("^%s+%p*(%S+)") or "") then return nil end
    local prev = before:match("(%S+)%s+$")
    if prev then
        prev = prev:gsub("^%p+", "")
        if NO_NAME_AFTER[foldCase(prev)] then return nil end
        if startsUpper(prev) then
            local title = prev:match("^(.-)%.$")
            if title and (#title == 1
                or require("koassistant.request.scope_resolver").ABBREVIATIONS[foldCase(title)]) then return nil end
            -- (a comma or a sentence's end between them parts the two)
            if isWordCharAt(prev, #prev, true) then return nil end
        end
    end
    return XrayParser.startsSentence(before) and "first" or "inside"
end

--- Is this a text whose every noun has a capital ("im Alter"), so that one
--- marks no name? German, told by its small words.
--- @param text string|table the text, or its words as a set
function XrayParser.nounsHaveCapitals(text)
    local words = text
    if type(text) == "string" then
        words = {}
        for _idx, piece in ipairs(XrayParser.finePieces(XrayParser.matchNormalize(text))) do words[piece.text] = true end
    end
    return (words["und"] or words["eine"] or words["ein"] or words["ist"]) == true
end

-- The four bytes of `s` from `at` on, as one number
local function gramAt(s, at)
    local a, b, c, d = s:byte(at, at + 3)
    return ((a * 256 + b) * 256 + c) * 256 + d
end

--- Every four bytes in a row that a text holds, with the place each first
--- stands at: all of a name's are there, or the name is not.
--- @param s string
--- @return table { [gramAt] = at }
local function gramsOf(s)
    local first_at = {}
    local b1, b2, b3 = 0, 0, 0
    local byte = string.byte
    for i = 1, #s do
        local b = byte(s, i)
        if i >= 4 then
            local gram = ((b1 * 256 + b2) * 256 + b3) * 256 + b
            first_at[gram] = first_at[gram] or i - 3
        end
        b1, b2, b3 = b2, b3, b
    end
    return first_at
end

--- "Does this stand in the text?" for many names against one text. The same
--- answer as hay:find(form, 1, true) (inside a word too: no word boundaries),
--- for one pass over the text: a name is searched for only when each four
--- bytes of it are there, and from the first place where all of them can be.
--- (A Russian name is asked for by what its case forms have in common.)
--- @param hay string a text as the matcher reads it (matchNormalize), as `form` is
--- @return function has(form) -> boolean
local function formProbe(hay)
    local first_at = gramsOf(hay)
    return function(form)
        form = WordForms.anchor(form)
        local from = 1
        for i = 1, #form - 3 do
            local at = first_at[gramAt(form, i)]
            if not at then return false end
            from = math.max(from, at - i + 1)
        end
        return hay:find(form, from, true) ~= nil
    end
end

--- Finds the entries of an X-Ray that a page of text names, each where the
--- page first names it: an entry's page shows those names as links. Names
--- match as in the book (the one matcher, with the reader's own names and
--- capitals), and a name inside a longer one is the longer one's, as the marks
--- have it. Events and arguments are left out as there: their names are
--- sentences. A name that can mean two entries is found for the one whose own
--- name it is, else for the one the page's entry is connected with, else not
--- at all: "Anne" is another name of one Anne and part of the full name of
--- the other, and a link to the wrong one is worse than none.
--- A caller that can show several (opts.shared: a card, as a tap on the name
--- in the book opens one) gets a name several have for all of them, as a
--- lookup in the book finds them: each in `sharing`, whoever the page's entry
--- is connected with first. Nobody decides there for the reader.
--- A person is found by the first or last name alone too (shortNames), where
--- the text writes it by itself (standsAlone) and the X-Ray does so inside a
--- sentence somewhere. It means the only one who has it, else the one whose
--- own first name it is, else nobody. A connection does not decide here: of
--- two people with one first name the page's entry is as often connected with
--- the other one (measured: docs/xray_panel_plan.md).
--- A name carried from an earlier book is found where no entry of this X-Ray
--- has it: what two share is the entry's.
--- @param data table Parsed X-Ray data
--- @param text string the whole page as text: only the entries it names are
---   looked for in its lines
--- @param opts table|nil { own = the entry the page is about: never found, nor
---   is another entry in one of its names; linked = { [entry] = true }, the
---   entries it is connected with; carried = true: the names carried from
---   earlier books too; shared = true: a name several have is found for all
---   of them; each_line = true: every line's names, not each name once on the
---   page (a page of events: whoever reads one line has not read the others) }
--- @return function|nil find(line) → array of { s, e (its bytes in the line),
---   item, category_key, category_label, name = as written there; a carried
---   name's also has searchLedger's stub, stub_idx and source_title; a name
---   several have (opts.shared) is the first one's, with `sharing` = a row
---   for each of them, without s, e and name }, in order; to be asked for the
---   page's lines from first to last. nil when the page names no other entry
function XrayParser.nameFinder(data, text, opts)
    local own = opts and opts.own
    local linked = opts and opts.linked or {}
    local hay = XrayParser.matchNormalize(text)
    local has = formProbe(hay)
    local words = {}
    for _idx, piece in ipairs(XrayParser.finePieces(hay)) do words[piece.text] = true end
    -- German texts are left at the names listed
    local german = XrayParser.nounsHaveCapitals(words)
    local categories = XrayParser.getCategories(data)
    local named, capitals, others = {}, false, false
    local bearers = {} -- (words of the page: who has it as first or last name)
    local listed_as = {} -- (every form of those named: 1 = an entry's, 0 = a carried name's alone)
    local listed = 0 -- (how many the X-Ray lists so far: an entry's place in it)
    local function look(item, key, label, stub_idx)
        local set = not TEXT_MATCH_EXCLUDED[key] and XrayParser.matchTermSet(item)
        if not set then return end
        listed = listed + 1
        local who = { item = item, set = set, category_key = key, category_label = label, stub_idx = stub_idx,
            n = listed }
        for _idx, form in ipairs(set.all) do
            if has(form) then
                named[#named + 1] = who
                capitals = capitals or set.caps ~= nil
                others = others or item ~= own
                for _idx2, one in ipairs(set.all) do
                    listed_as[one] = math.max(listed_as[one] or 0, stub_idx and 0 or 1)
                end
                break
            end
        end
        if german or key ~= "characters" and key ~= "key_figures" then return end
        for form, short in pairs(shortNames(item, set, key == "characters")) do
            if words[form] or (form:find("%p") or WordForms.compile(form)) and has(form) then
                bearers[form] = bearers[form] or {}
                table.insert(bearers[form], { who = who, short = short })
            end
        end
    end
    for _idx, cat in ipairs(categories) do
        for _idx2, item in ipairs(cat.items) do look(item, cat.key, cat.label) end
    end
    for i, stub in ipairs(opts and opts.carried and ensure_array(data[XrayParser.DORMANT_KEY]) or {}) do
        if type(stub) == "table" then
            local key = type(stub.category) == "string" and stub.category or "characters"
            look(stub, key, XrayParser.categoryLabel(data, key), i)
        end
    end

    -- Of those who share a name the ones it can mean: nobody when one is the
    -- page's own entry, and the carried only among themselves
    local function heirs(list)
        local entries = {}
        for _idx, o in ipairs(list) do
            if o.who.item == own then return {} end
            if not o.who.stub_idx then entries[#entries + 1] = o end
        end
        return #entries > 0 and entries or list
    end
    -- Whom a first or last name alone means (nil: no telling, or an entry
    -- lists it and the names above decide)
    local function bearerOf(form, list)
        list = heirs(list)
        if #list == 0 then return nil end
        local first
        for _idx, b in ipairs(list) do
            if b.short.first then first = first == nil and b or false end
        end
        if listed_as[form] == 1 or listed_as[form] and list[1].who.stub_idx then return nil end
        if #list == 1 then return not list[1].short.doubt and list[1] or nil end
        return first or nil
    end
    -- Whether the X-Ray writes a word as a name: with its capital inside a
    -- sentence, on this page or in another entry ("Will he come?" says nothing)
    local function writtenAsName(word)
        local function inside(t)
            for _idx, sp in ipairs(t:find(WordForms.anchor(word), 1, true)
                    and XrayParser._collectMatchSpans(t, word) or {}) do
                if standsAlone(t, sp[1], sp[2]) == "inside" then return true end
            end
        end
        if inside(text) then return true end
        for _idx, cat in ipairs(categories) do
            for _idx2, item in ipairs(cat.items) do
                for _key, value in pairs(type(item) == "table" and item or {}) do
                    if type(value) == "string" and inside(value) then return true end
                end
            end
        end
        return false
    end
    -- What the lines are asked for: the names listed, then the words that stand
    -- by themselves (`word`), with whom each means
    local asked = {}
    for i, who in ipairs(named) do asked[i] = { who = who, set = who.set } end
    for form, list in pairs(bearers) do
        local b = bearerOf(form, list)
        if b then
            asked[#asked + 1] = { who = b.who, set = { all = { form }, caps = { [form] = 1 } }, word = b.short.word }
        end
    end
    -- (that reads every entry: asked once, and only of a word a line has by
    -- itself, for most last names of a page stand in full names alone)
    local function isName(a)
        if a.is_name == nil then a.is_name = writtenAsName(a.word) end
        return a.is_name
    end
    for i = #named + 1, #asked do others = others or isName(asked[i]) end
    if not others then return nil end
    capitals = capitals or #asked > #named
    -- ... each under what its forms begin with, so that a line is asked only
    -- for those that can be in it (a form of three bytes: every line)
    local by_start, always = {}, {}
    for i, a in ipairs(asked) do
        for _idx, form in ipairs(a.set.all) do
            local list = always
            form = WordForms.anchor(form)
            if #form >= 4 then
                local start = gramAt(form, 1)
                by_start[start] = by_start[start] or {}
                list = by_start[start]
            end
            list[#list + 1] = i
        end
    end
    local function askedOf(norm)
        local out, seen = {}, {}
        local function take(list)
            for _idx, i in ipairs(list or {}) do
                if not seen[i] then
                    seen[i] = true
                    out[#out + 1] = i
                end
            end
        end
        take(always)
        for gram in pairs(gramsOf(norm)) do take(by_start[gram]) end
        table.sort(out) -- (in the order they were read, whatever pairs says)
        return out
    end

    -- Whether a form is part of the full name of the page's own entry or of
    -- one it is connected with
    local full_names
    local function inFullName(form)
        if not full_names then
            full_names = {}
            for item in pairs(linked) do full_names[#full_names + 1] = getItemSearchName(item) end
            full_names[#full_names + 1] = own and getItemSearchName(own)
            for i, name in ipairs(full_names) do full_names[i] = XrayParser.matchNormalize(name) end
        end
        for _idx, name in ipairs(full_names) do
            if XrayParser.handleContainsWord(name, form) then return true end
        end
        return false
    end

    -- Everybody a mention can mean (opts.shared): the entries and the carried
    -- names that have it, whoever the page's entry is connected with first,
    -- then as the X-Ray lists them. Nil where one of them is the page's own
    -- entry, and where one alone has it
    local function everybody(sharing)
        local out, seen = {}, {}
        for _idx, o in ipairs(sharing) do
            local item = o.who.item
            if item == own then return nil end
            if not seen[item] then
                seen[item] = true
                out[#out + 1] = o
            end
        end
        if #out < 2 then return nil end
        table.sort(out, function(a, b)
            local near_a, near_b = linked[a.who.item] ~= nil, linked[b.who.item] ~= nil
            if near_a ~= near_b then return near_a end
            return a.who.n < b.who.n
        end)
        return out
    end

    -- Which of the entries that share a mention it means (nil: no telling),
    -- and with opts.shared everybody it can mean, where that is several
    local function meant(sharing, mention)
        local all = sharing
        sharing = heirs(sharing)
        if sharing[1] and sharing[1].alone then return sharing[1] end
        all = opts and opts.shared and everybody(all)
        if all then return all[1], all end
        local keys = XrayParser.exactQueryKeys(mention)
        local by_name, near
        for _idx, o in ipairs(sharing) do
            if linked[o.who.item] then near = near == nil and o or false end
        end
        for _idx, as_written in ipairs({ true, false }) do
            for _idx2, o in ipairs(by_name == nil and sharing or {}) do
                if XrayParser.exactHandleHit(getItemSearchName(o.who.item), keys, as_written) then
                    by_name = by_name == nil and o or false
                end
            end
        end
        if by_name or near then return by_name or near end
        return #sharing == 1 and not inFullName(sharing[1].form) and sharing[1] or nil
    end

    -- An entry as a row of what is found
    local function rowOf(who)
        return { item = who.item, category_key = who.category_key, category_label = who.category_label,
            stub = who.stub_idx and who.item, stub_idx = who.stub_idx,
            source_title = who.stub_idx and who.item.source }
    end

    local done = {} -- (once each: an entry, and a name several have)
    return function(line)
        if opts and opts.each_line then done = {} end
        local pieces = XrayParser.finePieces(line)
        local norm, ranges = XrayParser.normalizePieces(pieces)
        local keep = capitals and XrayParser.normalizePieces(pieces, true) or nil
        local found = {}
        for _idx, i in ipairs(askedOf(norm)) do
            local a = asked[i]
            for _idx2, o in ipairs(XrayParser.occurrencesIn(norm, a.set, nil, keep)) do
                if not a.word or standsAlone(keep, o[1], o[2]) and isName(a) then
                    o.who, o.alone = a.who, a.word and true
                    found[#found + 1] = o
                end
            end
        end
        table.sort(found, function(a, b)
            if a[1] ~= b[1] then return a[1] < b[1] end
            return a[2] > b[2]
        end)
        local out = {}
        local i, taken = 1, 0 -- (taken: as far as a name found so far reaches)
        while found[i] do
            local s, e = found[i][1], found[i][2]
            local sharing = {}
            while found[i] and found[i][1] == s and found[i][2] == e do
                sharing[#sharing + 1] = found[i]
                i = i + 1
            end
            local f, l = XrayParser.piecesForSpan(ranges, s, e)
            if f and s > taken then
                local first, last = pieces[f].at, pieces[l].at + #pieces[l].text - 1
                local name = line:sub(first, last)
                local o, all = meant(sharing, name)
                local once = all and norm:sub(s, e) or o and o.who.item
                if o and not done[once] then
                    done[once] = true
                    local row = rowOf(o.who)
                    row.s, row.e, row.name = first, last, name
                    if all then
                        row.sharing = {}
                        for n, other in ipairs(all) do row.sharing[n] = rowOf(other.who) end
                    end
                    out[#out + 1] = row
                end
            end
            taken = math.max(taken, e)
        end
        return out
    end
end

--- Handle normalization shared by the cross-entity containment layer (B266):
--- lowercase, Arabic-folded, NBSP and whitespace runs collapsed, trimmed,
--- typeset apostrophes and hyphens as typed (B596).
function XrayParser.normalizeHandle(s)
    if type(s) ~= "string" then return "" end
    local h = XrayParser.normalizeArabic(foldPunctuation(XrayParser.foldCase(s)))
    h = h:gsub("\194\160", " "):gsub("%s+", " ")
    return h:match("^%s*(.-)%s*$") or ""
end

--- Does normalized handle `h` contain normalized term `t` as whole words?
function XrayParser.handleContainsWord(h, t)
    if not (h and t) or #t == 0 or #t >= #h then return false end
    for _idx, sp in ipairs(XrayParser._collectMatchSpans(h, t)) do
        -- all of h is t in another case, not a longer name around it
        if sp[1] > 1 or sp[2] < #h then return true end
    end
    return false
end

--- Build a compact entity index listing existing names per category.
--- Used in update prompts so the AI uses exact matching strings for existing entities.
--- @param data table Parsed X-Ray data
--- @return string index Multi-line string: "category: Name1 (alias1, alias2); Name2\n..."
--- Append-only categories carry EVENTS, not named entities: the merge routes
--- them to appendCategory (no name matching at all), and getItemSearchName
--- falls through to item.event, so indexing them emitted every event's full
--- sentence as an "existing entity name" -- 80-87% of the index on a real
--- book.
local INDEX_EXCLUDED_CATEGORIES = {
    timeline = true,
    argument_development = true,
}

-- How many carried names the index lists at most: the backstop behind the
-- occurrence filter below (B394 slice 4).
local DORMANT_INDEX_CAP = 300

--- "Can this name occur in the text?" for many names against one text (B394
--- slice 4): the text is normalized once, and a name as it is asked for
--- (formProbe). Thousands of carried names against a book-sized slice cost
--- one pass over the text plus a handful of searches. A plain substring test
--- (no word boundaries): a few names too many in the index are harmless, a
--- missing one loses its bridge.
--- @param text string
--- @return function probe(name) -> boolean
--- @return string hay The text as the matcher reads it
local function textNameProbe(text)
    local hay = XrayParser.matchNormalize(text)
    local has = formProbe(hay)
    return function(name)
        if type(name) ~= "string" or name == "" then return false end
        local norm
        if not name:find("[\128-\255]") then
            norm = trimSpaces((name:lower():gsub("%s+", " ")))
        else
            norm = trimSpaces(XrayParser.matchNormalize(name))
        end
        -- The matcher's own floor: a name of two bytes or fewer never matches
        return #norm > 2 and has(norm)
    end, hay
end
XrayParser._textNameProbe = textNameProbe

--- Dormant-index alias bridge (item 49 layer 2.5): the ledger's IDENTITY
--- HANDLES (names + up to 2 aliases — never descriptions or background) go
--- into a request so the model can bridge naming drift wherever it already
--- runs (updates, merges): it lists a dormant name among an entity's aliases,
--- and the mechanical wake-pass connects them in the same write.
--- B394 slice 4: the bridge used to list EVERY carried name in every update
--- and merge request (about 50 KB per checkpoint step at 2,000 carried
--- entries, growing with each volume). A name the request's text never
--- mentions cannot be bridged there, so only the mentioned ones are listed,
--- each with the aliases that occur shown first; the cap is the backstop (a
--- merge's input can mention most of them).
--- @param data table
--- @param opts table|nil As buildEntityIndex's
--- @return string|nil "Name (alias, alias); Name", nil when there is none
function XrayParser.carriedIndex(data, opts)
    local ledger = data[XrayParser.DORMANT_KEY]
    if type(ledger) ~= "table" or #ledger == 0 then return nil end
    local text = opts and opts.text
    local probe = type(text) == "string" and text ~= "" and textNameProbe(text) or nil
    local names, total, mentioned = {}, 0, 0
    -- opts.exclude_files: books whose text is Never contribute nothing
    -- (B395 slice 5): their carried names stay off the bridge
    local excluded = opts and opts.exclude_files
    for _idx, stub in ipairs(ledger) do
        if type(stub) == "table" and type(stub.name) == "string" and stub.name ~= ""
                and not (excluded and stub.file and excluded[stub.file]) then
            total = total + 1
            local stub_aliases = ensure_array(stub.aliases) or {}
            local shown = {}
            local listed = true
            if probe then
                local rest = {}
                for _a, alias in ipairs(stub_aliases) do
                    if probe(alias) then
                        if #shown < 2 then shown[#shown + 1] = alias end
                    else
                        rest[#rest + 1] = alias
                    end
                end
                listed = #shown > 0 or probe(stub.name)
                for _a, alias in ipairs(rest) do
                    if #shown >= 2 then break end
                    shown[#shown + 1] = alias
                end
            else
                for i = 1, math.min(2, #stub_aliases) do
                    shown[i] = stub_aliases[i]
                end
            end
            if listed then
                mentioned = mentioned + 1
                if #names < DORMANT_INDEX_CAP then
                    local name = stub.name
                    if #shown > 0 then
                        name = name .. " (" .. table.concat(shown, ", ") .. ")"
                    end
                    names[#names + 1] = name
                end
            end
        end
    end
    if #names < total then
        logger.dbg("KOAssistant XrayParser: entity index lists", #names, "of", total,
            "carried names (", mentioned, probe and "mentioned in the text )" or "in all )")
    end
    return #names > 0 and table.concat(names, "; ") or nil
end

--- @param opts table|nil { text = string }: the text the request sends beside
---   this index (an update's new slice, a merge's input X-Rays). With it, the
---   carried names listed are only the ones that text mentions, by name or
---   by any alias: a carried name the text never mentions cannot be bridged
---   in that request. Without it every carried name is listed (up to the cap).
function XrayParser.buildEntityIndex(data, opts)
    local categories = XrayParser.getCategories(data)
    if not categories or #categories == 0 then return "" end

    local lines = {}
    for _idx, cat in ipairs(categories) do
        if not SINGLETON_CATEGORIES[cat.key] and not INDEX_EXCLUDED_CATEGORIES[cat.key]
            and cat.items and #cat.items > 0 then
            local names = {}
            for _idx2, item in ipairs(cat.items) do
                local name = getItemSearchName(item)
                if name then
                    local item_aliases = ensure_array(item.aliases)
                    if item_aliases and #item_aliases > 0 then
                        local shown = {}
                        for i = 1, math.min(2, #item_aliases) do
                            shown[i] = item_aliases[i]
                        end
                        name = name .. " (" .. table.concat(shown, ", ") .. ")"
                    end
                    names[#names + 1] = name
                end
            end
            if #names > 0 then
                lines[#lines + 1] = cat.key .. ": " .. table.concat(names, "; ")
            end
        end
    end
    local carried = XrayParser.carriedIndex(data, opts)
    if carried then
        lines[#lines + 1] = "dormant (from related books, not yet in this one): " .. carried
    end
    return table.concat(lines, "\n")
end

--- Categories where items use descriptive phrases as names (not stable identifiers).
--- These use pure append during merge instead of name-based matching.
local APPEND_CATEGORIES = {
    timeline = true,
    argument_development = true,
}

--- What the entries of a list are, for what can be done with one:
---   "entry"   somebody or something with a name (a person, a place, a term, an
---             idea, an argument): it can go by other names, be joined with
---             another entry, be known to the group's other books
---   "event"   a step of the story or of the argument: its title says what
---             happened, nobody is called by it
---   "status"  where things stand, or how it ended: one block, with no name
--- @param category_key string
--- @return string
function XrayParser.kindOf(category_key)
    if SINGLETON_CATEGORIES[category_key] then return "status" end
    if APPEND_CATEGORIES[category_key] then return "event" end
    return "entry"
end

--- Merge cross-book background entries (arrays of { source, text }): an
--- addition REPLACES an existing entry from the same source (re-merging an
--- updated book never duplicates) and appends otherwise. Returns a NEW array,
--- nil when nothing valid remains. Pure.
--- @param existing table|nil The item's current background array
--- @param additions table|nil Entries to fold in
--- @return table|nil
function XrayParser.mergeBackground(existing, additions)
    local merged = {}
    -- Round 28 (#90): identity is the source book's FILE PATH when known —
    -- title strings drift (doc_props.title vs display_title vs override gave
    -- the same volume two different labels on one device, so per-source
    -- replace silently duplicated). The label stays display-only. A file-keyed
    -- line also registers its source string, so a legacy line and its
    -- path-keyed successor still collapse to one.
    local by_file = {}
    local by_source = {}
    local function add(entry)
        if type(entry) ~= "table" then return end
        local text = entry.text
        if type(text) ~= "string" or text == "" then return end
        local source = type(entry.source) == "string" and entry.source ~= ""
            and entry.source or "?"
        local file = type(entry.file) == "string" and entry.file ~= ""
            and entry.file or nil
        local line = { source = source, text = text, file = file }
        local idx = file and by_file[file]
        if not idx then
            local sidx = by_source[source]
            if sidx then
                local occ = merged[sidx]
                -- Same source string but two DIFFERENT known files = a real
                -- title collision — keep both lines rather than merge them
                if not (occ.file and file and occ.file ~= file) then
                    idx = sidx
                    -- A replacement never LOSES an identity the slot had
                    line.file = file or occ.file
                end
            end
        end
        if idx then
            merged[idx] = line
        else
            merged[#merged + 1] = line
            idx = #merged
        end
        if line.file then by_file[line.file] = idx end
        by_source[source] = idx
    end
    if type(existing) == "table" then
        for _idx, entry in ipairs(existing) do add(entry) end
    end
    if type(additions) == "table" then
        for _idx, entry in ipairs(additions) do add(entry) end
    end
    if #merged == 0 then return nil end
    return merged
end

--- Merge array category items by name matching (case-insensitive).
--- Matching items are replaced in-place; new items are appended.
--- @param old_items table Existing items array (mutated)
--- @param new_items table New items to merge in
--- @return table old_items The merged array
--- Case-insensitive alias union: keep's aliases first, then new ones not
--- already present. nil when both sides are empty.
local function unionAliases(keep_aliases, new_aliases)
    local out, seen = {}, {}
    -- NOT ipairs({a, b}): a nil first side makes ipairs stop at slot 1 and
    -- silently drop the other list (latent since 2026-08-09 — a rewrite
    -- adding first-ever aliases to an alias-less entry lost them; exposed by
    -- the rename-fold tests 2026-08-14)
    local function addAll(list)
        if type(list) ~= "table" then return end
        for _i, alias in ipairs(list) do
            if type(alias) == "string" and alias ~= "" and not seen[alias:lower()] then
                seen[alias:lower()] = true
                out[#out + 1] = alias
            end
        end
    end
    addAll(keep_aliases)
    addAll(new_aliases)
    return #out > 0 and out or nil
end

--- Case-insensitive union of two string arrays (connections/references),
--- new side first (the fresh read leads); tolerates a bare string on either
--- side. nil when both are empty.
local function unionStringArrays(new_list, keep_list)
    if type(new_list) == "string" then new_list = { new_list } end
    if type(keep_list) == "string" then keep_list = { keep_list } end
    local out, seen = {}, {}
    -- Explicit adds, never ipairs({a, b}) — see unionAliases
    local function addAll(list)
        if type(list) ~= "table" then return end
        for _i, s in ipairs(list) do
            if type(s) == "string" and s ~= "" and not seen[s:lower()] then
                seen[s:lower()] = true
                out[#out + 1] = s
            end
        end
    end
    addAll(new_list)
    addAll(keep_list)
    -- Connection strings carry relationship annotations — "Anna Reyes
    -- (sister)" — so a bare mention and an annotated one of the same person
    -- survive exact-string dedupe as a pair (observed on the first live fold).
    -- A bare "X" yields to any "X (role)" variant; distinct annotations both
    -- stay (they say different things).
    local function baseKey(s)
        return (s:gsub("%s*%b()%s*$", ""):lower():gsub("^%s+", ""):gsub("%s+$", ""))
    end
    -- ONE survivor per TARGET (2026-08-18). A revision re-states a
    -- relationship by extending its own annotation -- "Tobin (a)" becomes
    -- "Tobin (a; b)" -- so keeping every distinct parenthetical accumulated a
    -- fresh copy of the same link at every update, compounding down a ladder
    -- (device: 47 connections resolving to 23 people). Annotated still beats
    -- bare; among annotated the earliest in `out` wins, and `out` leads with
    -- the new side, so the freshest phrasing is the one kept.
    local annotated = {}
    for _i, s in ipairs(out) do
        if s:match("%b()%s*$") then annotated[baseKey(s)] = true end
    end
    local filtered, taken = {}, {}
    for _i, s in ipairs(out) do
        local key = baseKey(s)
        if not taken[key] and (s:match("%b()%s*$") or not annotated[key]) then
            taken[key] = true
            filtered[#filtered + 1] = s
        end
    end
    return #filtered > 0 and filtered or nil
end

--- Reverse-alias rename detection (2026-08-14, a married-name
--- reintroduction caught on device): the delta protocol has no rename verb —
--- a character whose primary name changes can only arrive as a NEW entry
--- carrying the old primary name among its aliases (the model's explicit
--- identity bridge). Find the old entry that bridge points at. Guards: the
--- bridging alias must be MULTI-WORD (short forms — a bare first name —
--- routinely collide with unrelated minor characters; those stay dedup-scan
--- material), must match exactly ONE existing entry's primary name
--- (ambiguity → append, the scan's case), and the pair must not be on the
--- reader's never-merge list.
--- @return number|nil index into old_items
local function renameTarget(new_item, lookup, never_set, new_key)
    if type(new_item) ~= "table" or type(new_item.aliases) ~= "table" then return nil end
    local target, bridge
    for _ai, alias in ipairs(new_item.aliases) do
        -- A multi-part name: whitespace-joined, or "・"-joined in Japanese
        -- (#90, 2026-09-09: CJK full names carry no spaces, so the bridge
        -- never fired for them)
        if type(alias) == "string"
                and (alias:find("%s") or alias:find("\227\131\187", 1, true)) then
            local idx = lookup[alias:lower()]
            if idx then
                if target and target ~= idx then return nil end -- ambiguous
                target, bridge = idx, alias
            end
        end
    end
    if target and never_set and new_key and bridge then
        local a, b = new_key, bridge:lower()
        if a > b then a, b = b, a end
        if never_set[a .. "\0" .. b] then return nil end
    end
    return target
end

--- B732: whether an incoming entry that carries only an ALIAS of a stored
--- entry as its name is that entry. An alias is a weaker claim than a name:
--- two people of one name are the common case (a maid with her mistress's
--- first name, a grandfather with the title and surname his grandson was
--- first met under), and folding them replaced one person's entry with the
--- other's, silently. The fold stands when the update itself joins the two
--- names (the stored main name among the incoming aliases, the bridge the
--- prompt asks for at a rename), or when the alias is the READER's on that
--- entry (a name they renamed away from, a name the duplicate review folded
--- in, a name they added: `reader_names`, sets of ActionCache.readerNamesFrom).
--- Otherwise the incoming entry is its own entry; a true duplicate is then
--- two visible entries that share a name, which the duplicate review finds.
local function aliasIsSameEntry(keep, new_item, key, reader_names)
    local keep_name = getItemSearchName(keep)
    local keep_key = keep_name and keep_name:lower()
    if not keep_key then return false end
    if type(new_item.aliases) == "table" then
        for _ai, alias in ipairs(new_item.aliases) do
            if type(alias) == "string" and alias:lower() == keep_key then return true end
        end
    end
    for _idx, names in ipairs(reader_names or {}) do
        if names[key] then return true end
    end
    return false
end

--- B733: a re-emitted text that is no description: missing, blank, or a
--- small fraction of a long stored one (an update wrote two words of
--- housekeeping over an entry's description, and seven later updates left it
--- so). Such a text never replaces the stored one.
local STUB_MIN_STORED = 200   -- bytes of stored text from which a fraction is judged
local STUB_PERCENT = 15       -- a new text under this share of the stored one is a stub
local function isStubOf(new_text, old_text)
    if type(old_text) ~= "string" or old_text:match("^%s*$") then return false end
    if type(new_text) ~= "string" or new_text:match("^%s*$") then return true end
    return #old_text >= STUB_MIN_STORED and #new_text * 100 < #old_text * STUB_PERCENT
end

--- @param reader_names table|nil The model update's own rule for an entry whose
---   name is only an alias of a stored one (B732, aliasIsSameEntry): the names
---   the reader gave each stored entry, { [entry] = { set, ... } }
local function mergeArrayCategory(old_items, new_items, never_set, reader_names)
    -- (by place: an entry folded in below stands where the stored one stood)
    local theirs = {}
    for i, item in ipairs(reader_names and old_items or {}) do theirs[i] = reader_names[item] end
    local lookup = {}
    -- Two entries of one name (xray_entry.lua): their places, the name's own
    local namesakes = {}
    for i, item in ipairs(old_items) do
        local name = getItemSearchName(item)
        if name then
            local key = name:lower()
            if lookup[key] and XrayEntry.idOf(item) then
                namesakes[key] = namesakes[key] or { lookup[key] }
                table.insert(namesakes[key], i)
            end
            lookup[key] = i
        end
    end
    -- Aliases match too, at LOWER priority than main names (2026-08-09
    -- rename/merge hardening): a delta that re-emits a dedup-dropped or
    -- pre-rename name as its main name must fold into the surviving entry,
    -- not re-create the duplicate. A main name always wins the key; an alias
    -- never shadows another entry's actual name.
    local alias_of = {}
    for i, item in ipairs(old_items) do
        if type(item) == "table" and type(item.aliases) == "table" then
            for _ai, alias in ipairs(item.aliases) do
                if type(alias) == "string" and alias ~= "" then
                    local key = alias:lower()
                    if lookup[key] == nil and alias_of[key] == nil then
                        alias_of[key] = i
                    end
                end
            end
        end
    end
    for _idx, new_item in ipairs(new_items) do
        local name = getItemSearchName(new_item)
        local key = name and name:lower()
        local idx = key and lookup[key]
        -- (of two it is the one whose text the new one was written from)
        if idx and namesakes[key] then idx = XrayEntry.nearest(old_items, namesakes[key], new_item) end
        local via_alias = false
        if not idx and key then
            idx = alias_of[key]
            via_alias = idx ~= nil
            if via_alias and reader_names
                    and not aliasIsSameEntry(old_items[idx], new_item, key, theirs[idx]) then
                -- another holder of the name: its own entry (B732)
                idx, via_alias = nil, false
                logger.info("KOAssistant: X-Ray merge kept an entry apart from the one that lists its name as an alias")
            end
        end
        local via_rename = false
        if not idx and key then
            idx = renameTarget(new_item, lookup, never_set, key)
            via_rename = idx ~= nil
        end
        if idx then
            local keep = old_items[idx]
            -- background is attached mechanically (cross-book merge, item 44)
            -- and never part of the model schema — a rewrite must not shed OR
            -- replace it (round 28: the stored lines always win; model echoes
            -- are dropped at parse, this is the belt for any path that skipped
            -- dropModelBackground)
            new_item.background = keep.background
            -- Nor may a rewrite shed the entry's number and the ids beside its
            -- ties; its new text is read whole (xray_entry.lua)
            new_item[XrayEntry.KEY] = keep[XrayEntry.KEY]
            if via_alias then
                -- The delta used a secondary name: identity stays the entry's
                -- (a rewrite must not resurrect a renamed/absorbed name as
                -- the main one)
                local keep_name = getItemSearchName(keep)
                if new_item.name ~= nil then new_item.name = keep_name
                elseif new_item.term ~= nil then new_item.term = keep_name
                elseif new_item.event ~= nil then new_item.event = keep_name end
            end
            -- Stored aliases survive the rewrite (dedup absorbs and renames
            -- live there; a model echo that drops them must not shed them)
            new_item.aliases = unionAliases(keep.aliases, new_item.aliases)
            -- Relational data survives EVERY rewrite, not just rename folds
            -- (staleness F2a, 2026-08-17): replace-on-match made re-emitting
            -- an entry the riskiest move available — a status revision that
            -- omitted connections shed them — which taught the model to leave
            -- stale descriptions alone. Union is safe here: short name
            -- strings, nil when both sides are empty, dedup absorbs overlap.
            new_item.connections = unionStringArrays(new_item.connections, keep.connections)
            new_item.references = unionStringArrays(new_item.references, keep.references)
            -- A stub never replaces a description (B733)
            for _fi, field in ipairs({ "description", "definition" }) do
                if isStubOf(new_item[field], keep[field]) then
                    logger.info("KOAssistant: X-Ray merge kept a stored " .. field .. " of " .. #keep[field]
                        .. " bytes; the update's was " .. (type(new_item[field]) == "string" and #new_item[field] or 0))
                    new_item[field] = keep[field]
                end
            end
            if via_rename then
                -- Rename fold: the new name IS the point — it stays primary
                -- (the old one rides in aliases, it is the bridge we matched on)
                lookup[key] = idx
                logger.info("KOAssistant: X-Ray merge folded a rename, a name of "
                    .. #tostring(getItemSearchName(keep)) .. " bytes into one of " .. #tostring(name))
            end
            old_items[idx] = new_item
        else
            old_items[#old_items + 1] = new_item
        end
    end
    return old_items
end

--- Append new items to old items without deduplication.
--- Used for timeline/argument_development where names are full sentences.
--- @param old_items table Existing items array (mutated)
--- @param new_items table New items to append
--- @return table old_items The extended array
local function appendCategory(old_items, new_items)
    for _idx, item in ipairs(new_items) do
        old_items[#old_items + 1] = item
    end
    return old_items
end

-- ============== Dormant background ledger (item 49, layers 1-2) ==============
-- A reserved top-level key inside the artifact JSON holding entities CARRIED
-- from related books that have not appeared in THIS book yet — compact stubs
-- { name, aliases, category, description, source, background }. LOCAL-ONLY:
-- stripped from every prompt (zero token cost), invisible to display/search
-- (getCategories never yields it), never authored by the model (write-back
-- drops model-emitted imitations), and it survives XrayParser.merge untouched
-- because merge iterates a fixed key list. The wake-pass below promotes a
-- stub's knowledge into any active entity that matches it.
XrayParser.DORMANT_KEY = "__dormant"

-- What KIND of thing a category holds. Carried knowledge may bridge category
-- drift inside a family (the same figure is `characters` in a novel and
-- `key_figures` in a companion volume) but never across one: a person and a
-- glossary term that share a name are not the same thing (round 26 — a
-- dormant "Keeper" character woke into a "Keeper" lexicon entry on device).
XrayParser.CATEGORY_FAMILY = {
    characters = "people",
    key_figures = "people",
    locations = "places",
    lexicon = "terms",
    terminology = "terms",
    technical_terms = "terms",
    core_concepts = "concepts",
    key_concepts = "concepts",
}

local DECLINED_FAMILIES = { places = true, terms = true, concepts = true }
local link_memo, link_memo_n, LINK_MEMO_MAX = { [true] = {}, [false] = {} }, 0, 6000

--- The key a name is looked up by when two books' entries are joined and no
--- name is equal byte for byte: the exact-lookup normalization (string.lower
--- leaves Cyrillic capitals, "Путь Мага Огня" and "Путь мага огня" stayed two
--- entries) and, for a place or a term of several words, the case forms of a
--- Russian name as one. Never for people: "Александра Орлова" is no form of
--- "Александр Орлов". Starts with a byte no lowered name starts with, so both
--- kinds of key share one map.
--- @param name string as written
--- @param category string|nil category key or family
function XrayParser.linkKey(name, category)
    -- (string.lower is all an ASCII name needs: foldLedger asks at every parse)
    if not name:find("[\128-\255]") then return "\1" .. name:lower() end
    local declines = DECLINED_FAMILIES[XrayParser.CATEGORY_FAMILY[category] or category] or false
    local memo = link_memo[declines]
    local k = memo[name]
    if not k then
        k = exactKey(name)
        k = "\1" .. (declines and WordForms.linkKey(k) or k)
        if link_memo_n >= LINK_MEMO_MAX then
            link_memo, link_memo_n = { [true] = {}, [false] = {} }, 0
            memo = link_memo[declines]
        end
        memo[name], link_memo_n = k, link_memo_n + 1
    end
    return k
end

--- Bind a name into a lookup under both its keys; the first entry wins.
function XrayParser.linkBind(map, name, category, entry)
    local raw, key = name:lower(), XrayParser.linkKey(name, category)
    if map[raw] == nil then map[raw] = entry end
    if map[key] == nil then map[key] = entry end
end

--- The entry a lookup holds for a name: as written first, then by linkKey.
function XrayParser.linkFind(map, name, category)
    local hit = map[name:lower()]
    if hit ~= nil then return hit end
    return map[XrayParser.linkKey(name, category)]
end

--- Canonical parsed→text serialization (the strip helpers' idiom, shared so
--- install-time carries write the same shape the create path caches).
--- @param data table Parsed X-Ray
--- @return string|nil nil on encode failure (callers keep their original text)
function XrayParser.serialize(data)
    local ok, out = pcall(json.encode, data, { pretty = true, indent = true })
    if ok and type(out) == "string" then return out end
    return nil
end

-- The paths in an X-Ray's background lines (which of the reader's files a line
-- came from: for the code alone) taken out. Returns whether there were any.
local function dropLinePaths(data)
    local found = false
    for _idx, cat in ipairs(XrayParser.getCategories(data)) do
        for _idx2, item in ipairs(type(cat.items) == "table" and cat.items or {}) do
            local background = type(item) == "table" and type(item.background) == "table" and item.background or {}
            for _idx3, b in ipairs(background) do
                if type(b) == "table" and b.file ~= nil then
                    b.file = nil
                    found = true
                end
            end
        end
    end
    return found
end

--- Prompt-safe copy of an artifact JSON string: the dormant ledger removed,
--- the private parts of an X-Ray that is updated entry by entry (xray_entry.lua)
--- and the paths in its background lines.
--- Returns the input unchanged when it holds none of them (cheap find guard) or
--- when anything about the round-trip fails — a strip failure must never cost
--- the caller the artifact itself. Safe on non-X-Ray strings (prose caches).
--- @param json_str string|nil
--- @param cut function|nil cut(data) → the parsed X-Ray without what has to stay
---   out of this request (context_extractor.lua); a failure after it gives "",
---   never the uncut text
--- @return string|nil
function XrayParser.stripDormantJSON(json_str, cut)
    if type(json_str) ~= "string"
        or (not json_str:find('"__dormant"', 1, true)
            and not json_str:find('"background"', 1, true)
            and not XrayEntry.inJSON(json_str)) then
        return json_str
    end
    local data = XrayParser.parse(json_str)
    if type(data) ~= "table" or data.error then return json_str end
    local changed = XrayEntry.strip(data) or data[XrayParser.DORMANT_KEY] ~= nil
    data[XrayParser.DORMANT_KEY] = nil
    local sent = cut and cut(data) or data
    changed = dropLinePaths(sent) or changed or sent ~= data
    if not changed then return json_str end
    return XrayParser.serialize(sent) or (cut and "" or json_str)
end

--- Prompt-safe copy for UPDATE/MERGE requests (round 28, #90): the dormant
--- ledger AND every mechanical background line removed. Background is
--- code-owned — the model can neither use nor legitimately return it, it
--- inflates dense-script prompts (each folded volume adds paragraphs per
--- entity, compounding through a series), and prompt-visible lines invited
--- the echoes this round dropped. Chat contexts ({xray_cache}) deliberately
--- KEEP background — there it is read-only knowledge for the assistant.
--- Same never-fail contract as stripDormantJSON.
--- @param json_str string|nil
--- @return string|nil
function XrayParser.stripForPromptJSON(json_str)
    if type(json_str) ~= "string"
        or (not json_str:find('"__dormant"', 1, true)
            and not json_str:find('"background"', 1, true)
            and not XrayEntry.inJSON(json_str)) then
        return json_str
    end
    local data = XrayParser.parse(json_str)
    if type(data) ~= "table" or data.error then
        return json_str
    end
    data[XrayParser.DORMANT_KEY] = nil
    XrayEntry.strip(data)
    XrayParser.dropModelBackground(data)
    local ok, out = pcall(json.encode, data, { pretty = true, indent = true })
    if ok and type(out) == "string" then return out end
    return json_str
end

--- Background lines a stub contributes to an entity that doesn't already
--- carry lines from those source books (fill-gaps-only — an existing entry
--- from the same source book wins, same rule as the transitive carry).
--- Shared by the automatic wake-pass and the manual wake (browser). Pure.
local function stubBackgroundAdditions(stub, existing_background)
    -- Fill-gaps keys: file path when known (round 28 identity), label always
    local existing_sources = {}
    if type(existing_background) == "table" then
        for _idx, b in ipairs(existing_background) do
            if type(b) == "table" then
                if type(b.source) == "string" then existing_sources[b.source] = true end
                if type(b.file) == "string" then existing_sources[b.file] = true end
            end
        end
    end
    local additions = {}
    local function seen(source, file)
        return existing_sources[source] or (file and existing_sources[file])
    end
    local function mark(source, file)
        existing_sources[source] = true
        if file then existing_sources[file] = true end
    end
    if type(stub.description) == "string" and stub.description ~= ""
        and type(stub.source) == "string" and stub.source ~= ""
        and not seen(stub.source, stub.file) then
        additions[#additions + 1] = { source = stub.source, text = stub.description,
            file = type(stub.file) == "string" and stub.file or nil }
        mark(stub.source, stub.file)
    end
    if type(stub.background) == "table" then
        for _idx, b in ipairs(stub.background) do
            if type(b) == "table" and type(b.text) == "string" and b.text ~= ""
                and type(b.source) == "string" and b.source ~= ""
                and not seen(b.source, b.file) then
                additions[#additions + 1] = { source = b.source, text = b.text,
                    file = type(b.file) == "string" and b.file or nil }
                mark(b.source, b.file)
            end
        end
    end
    return additions
end

--- Whose each kept name is now (B579). What the reader keeps about an entry is
--- kept under the main name the entry had then: its record (names added, not
--- matched, capitals), its AI Wiki, the hand-added mark. An update can give the
--- entry another main name and leaves the old one among its aliases. So a name
--- is the entry's whose main name it is (of two called that, both); when it is
--- nobody's, the only entry's that the X-Ray lists it for, or whose main name
--- is that name with a bracketed part behind it (two of those: not known, so
--- nobody's). A carried row holds nothing here. Nothing is moved for it: the
--- X-Ray's earlier versions, which know the entry under the old name, find it
--- too. Pure.
--- @param data table Parsed X-Ray, as stored or a view
--- @param kept table|nil Anything keyed by name ("__" keys are passed over)
--- @return table owners { [entry] = { name, ... } }: the names as they are
---   kept, that of its own main name first
function XrayParser.ownersOf(data, kept)
    local owners, names, holders = {}, {}, {}
    if type(data) ~= "table" or type(kept) ~= "table" then return owners end
    for name in pairs(kept) do
        if type(name) == "string" and name:sub(1, 2) ~= "__" then
            -- Names stored before the separator repair keep attaching (#90)
            local low = repairSeparators(name):lower()
            names[#names + 1] = { name = name, low = low }
            holders[low] = {}
        end
    end
    if #names == 0 then return owners end
    table.sort(names, function(a, b) return a.name < b.name end)

    local entries = {}
    for _idx, cat in ipairs(XrayParser.getCategories(data)) do
        for _idx2, item in ipairs(type(cat.items) == "table" and cat.items or {}) do
            local name = type(item) == "table" and XrayParser.getItemName(item, cat.key)
            if type(name) == "string" then
                entries[#entries + 1] = { item = item, name = name }
                local called = holders[name:lower()]
                if called then called[#called + 1] = item end
            end
        end
    end
    -- The names that are nobody's main name: who lists them
    local listed = {}
    for low, called in pairs(holders) do
        if #called == 0 then listed[low] = {} end
    end
    if next(listed) then
        local function lists(item, name)
            local by = listed[name:lower()]
            if by then by[item] = true end
        end
        for _idx, e in ipairs(entries) do
            for _idx2, alias in ipairs(e.item._listed or ensure_array(e.item.aliases) or {}) do
                if type(alias) == "string" then lists(e.item, alias) end
            end
            if e.name:find("(", 1, true) then lists(e.item, handleNames(e.name)[1]) end
        end
        for low, by in pairs(listed) do
            local item = next(by)
            if item and next(by, item) == nil then holders[low][1] = item end
        end
    end
    for _idx, by_alias in ipairs({ false, true }) do
        for _idx2, n in ipairs(names) do
            if (listed[n.low] ~= nil) == by_alias then
                for _idx3, item in ipairs(holders[n.low]) do
                    owners[item] = owners[item] or {}
                    table.insert(owners[item], n.name)
                end
            end
        end
    end
    return owners
end

--- One record of the reader's about an entry's names taken into another of the
--- same entry: the names added, not matched and typed that are not there yet,
--- and a capitals pick where there is none.
--- @param into table mutated
--- @param from table
function XrayParser.foldRecord(into, from)
    if type(from.case) == "table" then
        into.case = type(into.case) == "table" and into.case or {}
        for term, how in pairs(from.case) do
            if into.case[term] == nil then into.case[term] = how end
        end
    end
    for _idx, list_key in ipairs({ "add", "ignore", "typed" }) do
        if type(from[list_key]) == "table" then
            local list, seen = into[list_key] or {}, {}
            into[list_key] = list
            for _i, name in ipairs(list) do
                if type(name) == "string" then seen[name:lower()] = true end
            end
            for _i, name in ipairs(from[list_key]) do
                if type(name) == "string" and not seen[name:lower()] then
                    seen[name:lower()] = true
                    list[#list + 1] = name
                end
            end
        end
    end
end

--- The reader's record of one entry, read from the ones kept under `names`
--- (ownersOf's, an entry's `_records`): the one, or several joined on a copy,
--- the first one's choices first.
--- @param records table ActionCache.getUserAliases output
--- @param names table
--- @return table|nil
function XrayParser.joinRecords(records, names)
    local found, joined
    for _idx, name in ipairs(names) do
        local rec = records[name]
        if type(rec) == "table" then
            if found and not joined then
                joined = { ai_name = found.ai_name, ai_shared = found.ai_shared }
                XrayParser.foldRecord(joined, found)
                found = joined
            end
            if found then XrayParser.foldRecord(found, rec) else found = rec end
        end
    end
    return found
end

--- The reader's record of an entry of a view, nil when there is none.
--- @param records table ActionCache.getUserAliases output
--- @param item table|nil The entry (mergeUserAliases said under which names its
---   records are kept; without that word, under its main name)
--- @param name string its main name
function XrayParser.recordOf(records, item, name)
    return XrayParser.joinRecords(records, item and item._records or { name })
end

-- The family of a carried row: one with no category recorded reads as a person
local function rowFamily(stub)
    local cat = type(stub.category) == "string" and stub.category ~= ""
        and stub.category or "characters"
    return XrayParser.CATEGORY_FAMILY[cat] or cat
end

--- The reader's "Never" pairs as the two things of each are called now
--- (B580). A pair is stored under the names they had when the reader said it.
--- An update can give an entry a new main name, a nearer book's row a carried
--- one, and both keep the old name among their aliases: the pair goes along.
--- A name is the thing's whose main name it is; when it is nobody's, the only
--- thing's that lists it (two that do: not known, so nobody's). Things of one
--- main name count as one. A pair of one name (said of two that both had it)
--- holds between each two that go by the name, once one of them has another
--- main name. Pure.
--- @param data table|nil Parsed X-Ray
--- @param never_pairs table|nil ActionCache.getNeverMergePairs output
--- @param arriving table|nil Rows on their way into the carried list
--- @return table pairs Array of { name_a, name_b, stored = the pair as it is
---   kept, entries_only = true: it was said of two entries of one name, and
---   says nothing of a carried row that has the name too }: first every pair as
---   it is kept, then those under other names now
function XrayParser.neverPairsNow(data, never_pairs, arriving)
    local out, wanted, seen = {}, {}, {}
    local function keyOf(la, lb)
        return la < lb and la .. "\0" .. lb or lb .. "\0" .. la
    end
    local function add(a, b, stored)
        local key = keyOf(a:lower(), b:lower())
        if seen[key] then return end
        seen[key] = true
        out[#out + 1] = { a, b, stored = stored,
            entries_only = stored.entries and stored[1]:lower() == stored[2]:lower() or nil }
    end
    for _idx, pair in ipairs(type(never_pairs) == "table" and never_pairs or {}) do
        if type(pair) == "table" and type(pair[1]) == "string" and type(pair[2]) == "string" then
            add(pair[1], pair[2], pair)
            wanted[pair[1]:lower()], wanted[pair[2]:lower()] = true, true
        end
    end
    if #out == 0 or type(data) ~= "table" then return out end
    -- Per family: which of the pairs' names are a main name (of how many
    -- entries and rows), and the main names of the things that list one as an
    -- alias
    local families, by_family = {}, {}
    local function learn(family, name, aliases, is_row)
        if type(name) ~= "string" or name == "" then return end
        local f = by_family[family]
        if not f then
            f = { main = {}, listed = {}, entries = {}, rows = {} }
            by_family[family] = f
            families[#families + 1] = f
        end
        local low = name:lower()
        if wanted[low] then f.main[low] = name end
        local n = is_row and f.rows or f.entries
        n[low] = (n[low] or 0) + 1
        for _idx, alias in ipairs(ensure_array(aliases) or {}) do
            local key = type(alias) == "string" and alias:lower()
            if key and wanted[key] then
                f.listed[key] = f.listed[key] or {}
                f.listed[key][low] = name
            end
        end
    end
    for _idx, cat in ipairs(XrayParser.getCategories(data)) do
        for _idx2, item in ipairs(type(cat.items) == "table" and cat.items or {}) do
            if type(item) == "table" then
                learn(XrayParser.CATEGORY_FAMILY[cat.key] or cat.key,
                    XrayParser.getItemName(item, cat.key), XrayParser.otherNames(item))
            end
        end
    end
    for _idx, rows in ipairs({ data[XrayParser.DORMANT_KEY] or {}, arriving or {} }) do
        for _idx2, stub in ipairs(rows) do
            if type(stub) == "table" then learn(rowFamily(stub), stub.name, stub.aliases, true) end
        end
    end
    -- A pair of one name, once fewer than two have it as their main name
    local function amongAll(f, low, pair)
        local rows = pair.entries_only and {} or f.rows
        local n = (f.entries[low] or 0) + (rows[low] or 0)
        local names = { n > 0 and f.main[low] or nil }
        for main, name in pairs(n < 2 and f.listed[low] or {}) do
            if main ~= low and (f.entries[main] or rows[main]) then names[#names + 1] = name end
        end
        table.sort(names)
        for i = 1, #names - 1 do
            for j = i + 1, #names do add(names[i], names[j], pair.stored) end
        end
    end
    -- `other`: the main name of the pair's other side, never this side's
    -- thing. Nor is one that a pair keeps apart from this very name.
    local function holder(f, low, other)
        if f.main[low] then return f.main[low] end
        local found
        for main, name in pairs(f.listed[low] or {}) do
            if main ~= other and not seen[keyOf(low, main)] then
                if found then return nil end
                found = name
            end
        end
        return found
    end
    for i = 1, #out do
        local pair = out[i]
        local a, b = pair[1]:lower(), pair[2]:lower()
        for _idx, f in ipairs(families) do
            if a == b then
                amongAll(f, a, pair)
            else
                local now_a = holder(f, a)
                local now_b = holder(f, b, now_a and now_a:lower())
                -- Both list the name: whoever is the other side is not this one
                if now_b and not now_a then now_a = holder(f, a, now_b:lower()) end
                if now_a or now_b then
                    now_a, now_b = now_a or pair[1], now_b or pair[2]
                    if now_a:lower() ~= now_b:lower() then add(now_a, now_b, pair.stored) end
                end
            end
        end
    end
    return out
end

--- What goes by any name of a thing the reader keeps apart from one entry of
--- this book (B580): for a search of that entry in another X-Ray, where the
--- two may meet on a name they share. A shared name is not among them, it
--- tells nobody apart. Pure.
--- @param data table The parsed X-Ray the pairs belong to
--- @param never_pairs table ActionCache.getNeverMergePairs output
--- @param names table The entry's names, its main name first
--- @return table|nil set Lowercased names; nil: nothing is kept apart from it
--- @return table|nil mains Their main names, one that the entry has too among
---   them (B1026: the Mishal of another book is not this one): whose main name
---   it is in another book is not it
function XrayParser.namesKeptApart(data, never_pairs, names)
    local main = type(names) == "table" and type(names[1]) == "string" and names[1]:lower()
    if not main then return nil end
    local others = {}
    for _idx, pair in ipairs(XrayParser.neverPairsNow(data, never_pairs)) do
        local a, b = pair[1]:lower(), pair[2]:lower()
        local other = a == main and b or b == main and a
        if other then others[other] = others[other] or not pair.entries_only end
    end
    if next(others) == nil then return nil end
    local set, mains = {}, {}
    for name, of_a_row in pairs(others) do
        set[name] = true
        mains[name] = of_a_row or nil
    end
    -- (a row of the name is kept apart too, unless the pair is of two entries)
    local function learn(name, aliases, is_row)
        if type(name) ~= "string" then return end
        local apart = others[name:lower()]
        if apart == nil or (is_row and not apart) then return end
        for _idx, a in ipairs(ensure_array(aliases) or {}) do
            if type(a) == "string" then set[a:lower()] = true end
        end
    end
    if type(data) == "table" then
        for _idx, cat in ipairs(XrayParser.getCategories(data)) do
            for _idx2, item in ipairs(type(cat.items) == "table" and cat.items or {}) do
                if type(item) == "table" then
                    learn(XrayParser.getItemName(item, cat.key), XrayParser.otherNames(item))
                end
            end
        end
        for _idx, stub in ipairs(data[XrayParser.DORMANT_KEY] or {}) do
            if type(stub) == "table" then learn(stub.name, stub.aliases, true) end
        end
    end
    for _idx, name in ipairs(names) do
        if type(name) == "string" then set[name:lower()] = nil end
    end
    return next(set) ~= nil and set or nil, next(mains) ~= nil and mains or nil
end

-- Whether a carried row is kept apart from the thing of this main name
local function keptApart(stub, name)
    if type(stub.never_with) ~= "table" or type(name) ~= "string" then return false end
    local low = name:lower()
    for _idx, other in ipairs(stub.never_with) do
        if type(other) == "string" and other:lower() == low then return true end
    end
    return false
end

--- Write on each carried row whom the reader keeps it apart from
--- (`never_with`, main names): a read folds the list and knows no pairs, so
--- the rows have to say it themselves (B580). Without a list of pairs nothing
--- is known and the rows keep what they say; an empty list clears it. The
--- field is the ledger's own: no prompt and no page carries it.
--- @param arriving table|nil Rows on their way in, marked too
function XrayParser.markNever(data, never_pairs, arriving)
    if type(data) ~= "table" or type(never_pairs) ~= "table" then return end
    local with = {}
    for _idx, pair in ipairs(XrayParser.neverPairsNow(data, never_pairs, arriving)) do
        for side = 1, pair.entries_only and 0 or 2 do
            local low = pair[side]:lower()
            with[low] = with[low] or {}
            table.insert(with[low], pair[3 - side])
        end
    end
    for _idx, rows in ipairs({ data[XrayParser.DORMANT_KEY] or {}, arriving or {} }) do
        for _idx2, stub in ipairs(rows) do
            if type(stub) == "table" and type(stub.name) == "string" then
                stub.never_with = with[stub.name:lower()]
            end
        end
    end
end

--- What an entry took from a carried row before the reader said the two are
--- not one (B580). The names meet first, an update gives an entry a name the
--- row has and the wake-pass joins them; the reader sees it afterwards. Given
--- back: the lines that are the row's own texts, and the names that came with
--- it. The wake-pass puts those at the end of the entry's own, the row's main
--- name first, so what stands before it was the entry's. Without the row's
--- main name there, only a line tells that the two were joined, and the first
--- name they share is the one they met on: that one stays. No sign of a join:
--- nothing is touched. Mutates the entries only.
--- @param data table Parsed X-Ray
--- @param never_pairs table|nil The book's pairs; nil = what the rows say
--- @return number changed Entries that gave something back
function XrayParser.giveBack(data, never_pairs)
    if type(data) ~= "table" then return 0 end
    XrayParser.markNever(data, never_pairs)
    local ledger = data[XrayParser.DORMANT_KEY]
    local by_name
    local function entriesOf(family, name)
        if not by_name then
            by_name = {}
            for _idx, cat in ipairs(XrayParser.getCategories(data)) do
                for _idx2, item in ipairs(type(cat.items) == "table" and cat.items or {}) do
                    local main = type(item) == "table" and XrayParser.getItemName(item, cat.key)
                    if type(main) == "string" then
                        local key = (XrayParser.CATEGORY_FAMILY[cat.key] or cat.key) .. "\0" .. main:lower()
                        by_name[key] = by_name[key] or {}
                        table.insert(by_name[key], item)
                    end
                end
            end
        end
        return by_name[family .. "\0" .. name:lower()] or {}
    end
    local function takeBack(item, main, stub)
        local texts = { { text = stub.description, source = stub.source, file = stub.file } }
        for _idx, b in ipairs(ensure_array(stub.background) or {}) do texts[#texts + 1] = b end
        local lines, kept = 0, {}
        for _idx, b in ipairs(ensure_array(item.background) or {}) do
            local from_row = false
            for _idx2, t in ipairs(texts) do
                if type(b) == "table" and type(t) == "table" and b.text ~= nil and b.text == t.text
                        and (b.source == t.source or (b.file ~= nil and b.file == t.file)) then
                    from_row = true
                    break
                end
            end
            if from_row then lines = lines + 1 else kept[#kept + 1] = b end
        end
        local row_main = stub.name:lower()
        local row_names = { [row_main] = true }
        for _idx, a in ipairs(ensure_array(stub.aliases) or {}) do
            if type(a) == "string" then row_names[a:lower()] = true end
        end
        local aliases = ensure_array(item.aliases) or {}
        local first, own
        for i, a in ipairs(aliases) do
            if type(a) == "string" and row_names[a:lower()] then
                first = first or i
                if a:lower() == row_main then own = own or i end
            end
        end
        local met_on_main = row_names[main:lower()]
        local from
        if own and (met_on_main or first < own) then
            from = own
        elseif lines > 0 and first then
            from = met_on_main and first or first + 1
        end
        local names = {}
        for i, a in ipairs(aliases) do
            if not (from and i >= from and type(a) == "string" and row_names[a:lower()]) then
                names[#names + 1] = a
            end
        end
        if lines == 0 and #names == #aliases then return 0 end
        item.background = #kept > 0 and kept or nil
        item.aliases = #names > 0 and names or nil
        return 1
    end
    local changed = 0
    for _idx, stub in ipairs(type(ledger) == "table" and ledger or {}) do
        if type(stub) == "table" and type(stub.name) == "string" and type(stub.never_with) == "table" then
            for _idx2, other in ipairs(stub.never_with) do
                for _idx3, item in ipairs(entriesOf(rowFamily(stub), other)) do
                    changed = changed + takeBack(item, other, stub)
                end
            end
        end
    end
    return changed
end

--- Whom an entry's lines from other books are of, as carried rows made from
--- those lines (B1026: "Not the same as in another book…"). Who a line is of
--- is looked up in the X-Ray it was taken from as that is now: the one whose
--- text it is, else (the text has changed since, or an AI merge worded the
--- line) who goes by this entry's names there. Where that says nobody, the
--- line goes by this entry's own name. One row a name: the first line of that
--- name is what the row says, the others and what came along with them (lines
--- the one there has from books before it) stand behind it. Pure.
--- @param item table The entry
--- @param cat_key string Its category
--- @param xray_of function(file) -> that book's X-Ray, parsed, or nil
--- @return table rows Array of { name, aliases, category, role, source, file,
---   description, background }, in the order of the lines
function XrayParser.rowsOfLines(item, cat_key, xray_of)
    local own_name = XrayParser.getItemName(item, cat_key)
    local names, lines = { own_name }, {}
    for _idx, a in ipairs(XrayParser.otherNames(item)) do names[#names + 1] = a end
    for _idx, b in ipairs(ensure_array(item.background) or {}) do
        if type(b) == "table" and type(b.text) == "string" and b.text ~= ""
                and type(b.source) == "string" and b.source ~= "" then
            lines[#lines + 1] = b
        end
    end
    local function whoseLine(line)
        local there = line.file and xray_of(line.file)
        if type(there) ~= "table" then return nil end
        local family = XrayParser.CATEGORY_FAMILY[cat_key] or cat_key
        for _idx, cat in ipairs(XrayParser.getCategories(there)) do
            local of_family = (XrayParser.CATEGORY_FAMILY[cat.key] or cat.key) == family
            for _idx2, other in ipairs(of_family and type(cat.items) == "table" and cat.items or {}) do
                if type(other) == "table" and XrayEntry.plainText(other, cat.key) == line.text then
                    return other, cat.key
                end
            end
        end
        return XrayParser.findByIdentity(there, names, cat_key)
    end
    local rows, of_name = {}, {}
    local function addLine(row, line)
        if row.first == line then return end
        for _idx, b in ipairs(row.background or {}) do
            if b == line then return end
        end
        row.background = row.background or {}
        row.background[#row.background + 1] = line
    end
    for _idx, line in ipairs(lines) do
        local other, other_key = whoseLine(line)
        local name = other and XrayParser.getItemName(other, other_key) or own_name
        local row = of_name[name:lower()]
        if row then
            addLine(row, line)
        else
            row = { name = name, category = other and other_key or cat_key, source = line.source,
                file = line.file, description = line.text, first = line }
            of_name[name:lower()] = row
            rows[#rows + 1] = row
        end
        if other then
            row.role = row.role or type(other.role) == "string" and other.role ~= "" and other.role or nil
            local has = { [name:lower()] = true }
            for _idx2, a in ipairs(row.aliases or {}) do has[a:lower()] = true end
            for _idx2, a in ipairs(XrayParser.otherNames(other)) do
                if not has[a:lower()] then
                    has[a:lower()] = true
                    row.aliases = row.aliases or {}
                    row.aliases[#row.aliases + 1] = a
                end
            end
            for _idx2, b in ipairs(ensure_array(other.background) or {}) do
                for _idx3, l in ipairs(lines) do
                    if type(b) == "table" and b.text == l.text
                            and (b.source == l.source or (b.file ~= nil and b.file == l.file)) then
                        addLine(row, l)
                    end
                end
            end
        end
    end
    for _idx, row in ipairs(rows) do row.first = nil end
    return rows
end

--- The reader says that an entry is not who some of its lines from other
--- books are of (B1026): that one goes on the carried list, a row of its own
--- again, and the entry gives back what came with it (giveBack). A row of the
--- name that is there already keeps its own words and takes the lines of the
--- books it says nothing of. Mutates.
--- @param data table Parsed X-Ray
--- @param row table One of rowsOfLines'
--- @param never_pairs table The book's Never pairs, the two among them
--- @return boolean changed False: the entry had nothing of that row (any more)
function XrayParser.partFrom(data, row, never_pairs)
    if type(data) ~= "table" or type(row) ~= "table" then return false end
    local ledger = data[XrayParser.DORMANT_KEY]
    if type(ledger) ~= "table" then
        ledger = {}
        data[XrayParser.DORMANT_KEY] = ledger
    end
    local at = #ledger + 1
    for i, stub in ipairs(ledger) do
        if type(stub) == "table" and type(stub.name) == "string" and stub.name:lower() == row.name:lower()
                and rowFamily(stub) == rowFamily(row) then
            at = i
            break
        end
    end
    local there = ledger[at]
    ledger[at] = row
    local changed = XrayParser.giveBack(data, never_pairs) > 0
    if there then
        local has = { { source = there.source, file = there.file } }
        for _idx, b in ipairs(ensure_array(there.background) or {}) do has[#has + 1] = b end
        there.background = XrayParser.mergeBackground(there.background, stubBackgroundAdditions(row, has))
        there.never_with = row.never_with
        ledger[at] = there
    end
    return changed
end

--- Fold carried stubs that are one entity under two names (#90, 2026-09-09):
--- two source books naming a person differently, each listing the other's
--- name as an alias, arrived as two stubs because every ledger writer keys by
--- exact name. Identity = one stub's NAME equals the other's name or one of
--- its aliases (never alias-to-alias: single-character CJK aliases are shared
--- between people), same category family. Two rows the reader keeps apart
--- never become one, by a third row that names both neither; rows of one name
--- always do (the ledger holds one row a name). The
--- row from the NEAREST earlier book wins (the installed rank resolver;
--- rows accumulate across re-seeds, so position alone says nothing about
--- nearness) and otherwise the earlier row: it keeps
--- the position, name, source and description; the other row's name and
--- aliases join its aliases, its description becomes a carried line under
--- its own source, its background lines union in, its role fills a gap.
--- Chains fold to one. Idempotent. Pure.
--- Runs at PARSE (every read shows one row at once) and at every write
--- (the fold persists). Nearness comes from the installed resolver.
--- @param data table Parsed X-Ray (mutated)
--- @param never_pairs table|nil The book's Never pairs, written on the rows
---   first (markNever); nil = a read, which goes by what the rows say
--- @param target_file string|nil The book this X-Ray is of, where it is known:
---   a row of its series then beats one a project gave (B419)
--- @return number folded
local stub_rank_resolver = nil
--- Install the nearness rank the fold uses (main.lua at plugin init):
--- (stub, target_file|nil) -> number|nil, higher = nearer. Every carried stub
--- of a series comes from a book BEFORE the reader's, so the stub's book index
--- in it orders them. nil = unknown (pure callers, tests, no series): the
--- earlier row wins.
function XrayParser.setStubRankResolver(fn)
    stub_rank_resolver = type(fn) == "function" and fn or nil
end
local function stubRank(stub, target_file)
    if not stub_rank_resolver then return nil end
    local ok, r = pcall(stub_rank_resolver, stub, target_file)
    return ok and tonumber(r) or nil
end
function XrayParser.foldLedger(data, never_pairs, target_file)
    if type(data) ~= "table" then return 0 end
    local ledger = data[XrayParser.DORMANT_KEY]
    XrayParser.markNever(data, never_pairs)
    if type(ledger) ~= "table" or #ledger < 2 then return 0 end
    -- Linear (this runs on every parse): family-scoped name map, then one
    -- pass over every stub's aliases finds each alias-equals-a-name link in
    -- both directions; union-find groups the links (chains included), and
    -- each group folds into its winner. The ledger table is mutated in
    -- place: callers hold the reference.
    local n = #ledger
    local keys, any_never = {}, false
    for i = 1, n do
        local stub = ledger[i]
        if type(stub) == "table" and type(stub.name) == "string" and stub.name ~= "" then
            local fam = rowFamily(stub)
            local aliases, link_aliases = {}, {}
            for _idx, a in ipairs(ensure_array(stub.aliases) or {}) do
                if type(a) == "string" and a ~= "" then
                    aliases[#aliases + 1] = a:lower()
                    link_aliases[#link_aliases + 1] = XrayParser.linkKey(a, fam)
                end
            end
            keys[i] = { name = stub.name:lower(), fam = fam .. "\0", aliases = aliases,
                link = XrayParser.linkKey(stub.name, fam), link_aliases = link_aliases }
            any_never = any_never or stub.never_with ~= nil
        else
            keys[i] = false
        end
    end
    local parent = {}
    for i = 1, n do parent[i] = i end
    local function find(x)
        while parent[x] ~= x do
            parent[x] = parent[parent[x]]
            x = parent[x]
        end
        return x
    end
    -- Each group's rows, kept only where the reader keeps some row apart:
    -- two groups never join when that would join two such rows
    local members = {}
    if any_never then
        for i = 1, n do members[i] = { i } end
    end
    local function groupsApart(ri, rj)
        for _idx, i in ipairs(members[ri]) do
            for _idx2, j in ipairs(members[rj]) do
                if keptApart(ledger[i], ledger[j].name) or keptApart(ledger[j], ledger[i].name) then
                    return true
                end
            end
        end
        return false
    end
    local function union(i, j, same_name)
        local ri, rj = find(i), find(j)
        if ri == rj or (any_never and not same_name and groupsApart(ri, rj)) then return end
        if rj < ri then ri, rj = rj, ri end
        parent[rj] = ri
        if any_never then
            for _idx, k in ipairs(members[rj]) do table.insert(members[ri], k) end
        end
    end
    local by_name = {}
    for i = 1, n do
        local k = keys[i]
        if k then
            local nk = k.fam .. k.name
            if by_name[nk] then union(by_name[nk], i, true) else by_name[nk] = i end
        end
    end
    for j = 1, n do
        local k = keys[j]
        if k then
            for _idx, a in ipairs(k.aliases) do
                local i = by_name[k.fam .. a]
                if i and i ~= j then union(i, j) end
            end
        end
    end
    -- The same by linkKey, across books only: two rows of ONE book that differ
    -- in a case or number form were told apart there, and the fold keeps one
    -- description per source. So no two groups that share a book are joined,
    -- not through a third book's row either
    local books = {}
    for i = 1, n do
        if keys[i] then
            local r = find(i)
            books[r] = books[r] or {}
            books[r][ledger[i].source or ""] = true
        end
    end
    local function unionAcross(i, j)
        local ri, rj = find(i), find(j)
        if ri == rj then return end
        for book in pairs(books[rj]) do
            if books[ri][book] then return end
        end
        union(ri, rj)
        local r = find(ri)
        if r ~= find(rj) then return end -- (the reader keeps them apart)
        for book in pairs(books[r == ri and rj or ri]) do books[r][book] = true end
    end
    local by_link = {}
    for i = 1, n do
        local k = keys[i]
        if k then
            local nk = k.fam .. k.link
            if by_link[nk] then unionAcross(by_link[nk], i) else by_link[nk] = i end
        end
    end
    for j = 1, n do
        local k = keys[j]
        if k then
            for _idx, a in ipairs(k.link_aliases) do
                local i = by_link[k.fam .. a]
                if i then unionAcross(i, j) end
            end
        end
    end
    local groups, order = {}, {}
    for i = 1, n do
        if keys[i] then
            local r = find(i)
            if not groups[r] then
                groups[r] = {}
                order[#order + 1] = r
            end
            local g = groups[r]
            g[#g + 1] = i
        end
    end
    local removed = {}
    local folded = 0
    for _idx, r in ipairs(order) do
        local g = groups[r]
        if #g > 1 then
            -- Winner: the nearest book's row (highest rank); ties and no
            -- ranks → the earliest row
            local win, win_rank = g[1], stubRank(ledger[g[1]], target_file)
            if stub_rank_resolver then
                for gi = 2, #g do
                    local rk = stubRank(ledger[g[gi]], target_file)
                    if rk and (not win_rank or rk > win_rank) then win, win_rank = g[gi], rk end
                end
            end
            local keep, kk = ledger[win], keys[win]
            local aliases = ensure_array(keep.aliases) or {}
            local seen = { [kk.name] = true }
            for _a, a in ipairs(aliases) do
                if type(a) == "string" then seen[a:lower()] = true end
            end
            local function addAlias(a)
                if type(a) ~= "string" or a == "" or seen[a:lower()] then return end
                seen[a:lower()] = true
                aliases[#aliases + 1] = a
            end
            local additions = {}
            for _g, gi in ipairs(g) do
                if gi ~= win then
                    local drop = ledger[gi]
                    addAlias(drop.name)
                    for _a, a in ipairs(ensure_array(drop.aliases) or {}) do addAlias(a) end
                    if type(drop.description) == "string" and drop.description ~= "" then
                        if type(keep.description) ~= "string" or keep.description == "" then
                            -- (a text stays with the book it is from)
                            keep.description = drop.description
                            keep.source, keep.file = drop.source or keep.source, drop.file or keep.file
                        elseif type(drop.source) == "string" and drop.source ~= ""
                                and drop.source ~= keep.source then
                            additions[#additions + 1] = { source = drop.source,
                                text = drop.description, file = drop.file }
                        end
                    end
                    for _b, b in ipairs(ensure_array(drop.background) or {}) do
                        additions[#additions + 1] = b
                    end
                    keep.role = keep.role or drop.role
                    keep.source = keep.source or drop.source
                    keep.file = keep.file or drop.file
                    -- B536: a row the reader carried by hand stays theirs
                    keep.by_hand = keep.by_hand or drop.by_hand
                    -- B580: whom either was kept apart from, the one row is
                    if drop.never_with then
                        local both = {}
                        for _n, other in ipairs(keep.never_with or {}) do both[#both + 1] = other end
                        for _n, other in ipairs(drop.never_with) do
                            if not keptApart(keep, other) then both[#both + 1] = other end
                        end
                        keep.never_with = both
                    end
                    folded = folded + 1
                end
            end
            if #aliases > 0 then keep.aliases = aliases end
            if #additions > 0 then
                keep.background = XrayParser.mergeBackground(keep.background, additions)
            end
            -- What its own book says is the row's text, not a line too
            if keep.description and keep.background then
                local others = {}
                for _b, b in ipairs(ensure_array(keep.background) or {}) do
                    local own = b.source == keep.source
                    if b.file and keep.file then own = b.file == keep.file end
                    if not own then others[#others + 1] = b end
                end
                keep.background = #others > 0 and others or nil
            end
            -- The winner takes the group's earliest slot; the rest go
            ledger[g[1]] = keep
            for gi = 2, #g do removed[g[gi]] = true end
        end
    end
    if folded > 0 then
        local out = {}
        for i = 1, n do
            if not removed[i] then out[#out + 1] = ledger[i] end
        end
        for i = 1, n do ledger[i] = out[i] end
    end
    return folded
end

--- The entries of another book's X-Ray as rows for entriesOfRows, when only the
--- names are asked about: all of them, since one may be who another merely
--- shares a nickname with (hence a text and a source for each: one book). Pure.
--- @param data table That X-Ray, parsed
--- @return table rows Array of { name, aliases, category, item = the entry, ... }
function XrayParser.entriesAsRows(data)
    local rows = {}
    for _idx, cat in ipairs(XrayParser.getCategories(data)) do
        if XrayParser.kindOf(cat.key) == "entry" then
            for _idx2, item in ipairs(type(cat.items) == "table" and cat.items or {}) do
                if type(item) == "table" then
                    rows[#rows + 1] = { name = XrayParser.getItemName(item, cat.key),
                        aliases = XrayParser.otherNames(item), category = cat.key,
                        description = "-", source = "-", item = item }
                end
            end
        end
    end
    return rows
end

--- Whom of an X-Ray's entries each carried row is, by their names (B1026):
--- THE one decision, for the wake-pass, for the free seed and for what counts
--- as already here. A wrong join tells a reader something false about a person,
--- a missing one costs a tap: the carried list offers the pairs it leaves
--- (XrayDedup.findCarriedMatches). So a MAIN name has to be on one side, the
--- row's or the entry's; a nickname the two merely share joins nobody. The
--- strongest claim decides, not who stands first (B1033): the entry of the
--- row's own name, then one that lists it, then one whose main name is a
--- nickname of the row. Where two entries fit alike it is the one that has
--- history from the row's book already, else nobody. And the last claim holds
--- only while the row's book knows nobody else who is that entry, or may be
--- ("the Captain" here, two men called so there): another of its rows, or the
--- one whose history the entry has.
--- Rows stay in their family (round 26: a dormant CHARACTER woke into a LEXICON
--- entry that merely shared its name, "Keeper"; the synonyms still bridge,
--- `characters` in a novel and `key_figures` in a companion volume), a category
--- of no family is its own (round 27: a theme meets themes alone). A name is
--- looked up as written first, then by linkKey (capitals of any script, and the
--- case forms of a Russian term or place). A row
--- with no category recorded (from before the ledger kept them) meets every
--- entry. One the reader keeps a row apart from is nobody for it (B580). Pure.
--- @param data table Parsed X-Ray
--- @param rows table Array of carried rows
--- @param arriving table|nil Entries on their way into it, asked too:
---   { [category_key] = { entry, ... } }
--- @return table whose { [i] = the entry the i-th row is }; none: nobody
--- @return table known { [every name of an entry, lowercased] = true }
function XrayParser.entriesOfRows(data, rows, arriving)
    local ANY = {} -- (what a row with no category looks in: every family)
    local function familyOf(row)
        local cat = type(row.category) == "string" and row.category ~= "" and row.category
        return cat and (XrayParser.CATEGORY_FAMILY[cat] or cat) or ANY
    end
    local anywhere = false
    for _idx, row in ipairs(rows) do
        anywhere = anywhere or type(row) == "table" and familyOf(row) == ANY
    end
    local mains, others, main_of, known = {}, {}, {}, {}
    local function learn(index, family, name, item)
        if type(name) ~= "string" or name == "" then return end
        local low = name:lower()
        known[low] = true
        for _idx, key in ipairs(anywhere and { family, ANY } or { family }) do
            index[key] = index[key] or {}
            for _idx2, written in ipairs({ low, XrayParser.linkKey(name, key) }) do
                local holders = index[key][written] or {}
                index[key][written] = holders
                if holders[#holders] ~= item then holders[#holders + 1] = item end
            end
        end
    end
    local function learnAll(cat_key, items)
        local family = XrayParser.CATEGORY_FAMILY[cat_key] or cat_key
        for _idx, item in ipairs(type(items) == "table" and items or {}) do
            if type(item) == "table" then
                main_of[item] = XrayParser.getItemName(item, cat_key)
                learn(mains, family, main_of[item], item)
                for _idx2, alias in ipairs(type(item.aliases) == "table" and item.aliases or {}) do
                    learn(others, family, alias, item)
                end
            end
        end
    end
    for _idx, cat in ipairs(XrayParser.getCategories(data)) do learnAll(cat.key, cat.items) end
    for cat_key, items in pairs(arriving or {}) do learnAll(cat_key, items) end

    -- What an entry has from the book a row is filed under
    local function lineFrom(item, row)
        for _idx, b in ipairs(type(item.background) == "table" and item.background or {}) do
            if type(b) == "table" and (b.file ~= nil and b.file == row.file
                    or b.source ~= nil and b.source == row.source) then
                return b
            end
        end
    end
    -- The book a row is an entry of (one that says nothing of its own is none:
    -- XrayMerge.carryActiveBackground)
    local function bookOf(row)
        return type(row.description) == "string" and row.description ~= "" and (row.file or row.source) or nil
    end
    -- By the row's own name: known at once. By a nickname of it or by another
    -- form of its name: only once every row has been asked, `claims` = how many of a book an entry may be
    local whose, may_be, claims = {}, {}, {}
    for i, row in ipairs(rows) do
        if type(row) == "table" then
            local family = familyOf(row)
            local function find(index, name, link)
                local found = {}
                local key = type(name) == "string" and index[family]
                    and (link and XrayParser.linkKey(name, family) or name:lower())
                for _idx, item in ipairs(key and index[family][key] or {}) do
                    if not keptApart(row, main_of[item]) then found[#found + 1] = item end
                end
                for _idx, item in ipairs(#found > 1 and found or {}) do
                    if lineFrom(item, row) then return { item } end
                end
                return found
            end
            local fits = find(mains, row.name)
            if #fits == 0 then fits = find(others, row.name) end
            local linked = #fits == 0
            if linked then
                fits = find(mains, row.name, true)
                if #fits == 0 then fits = find(others, row.name, true) end
            end
            if #fits == 1 then
                -- (another form of the name is as weak a claim as a nickname:
                -- a book may have both forms, as two entries)
                if linked then may_be[i] = fits[1] else whose[i] = fits[1] end
            elseif #fits == 0 then
                local listed = {}
                for _idx, alias in ipairs(type(row.aliases) == "table" and row.aliases or {}) do
                    local named = find(mains, alias)
                    if #named == 0 then named = find(mains, alias, true) end
                    for _idx2, item in ipairs(named) do
                        if not listed[item] then
                            listed[item] = true
                            fits[#fits + 1] = item
                        end
                    end
                end
                if #fits == 1 then may_be[i] = fits[1] end
            end
            local book = bookOf(row)
            for _idx, item in ipairs(book and fits or {}) do
                claims[item] = claims[item] or {}
                claims[item][book] = (claims[item][book] or 0) + 1
            end
        end
    end
    for i, item in pairs(may_be) do
        local row = rows[i]
        local book = bookOf(row)
        local line = book and lineFrom(item, row)
        if not book or claims[item][book] == 1 and (not line or line.text == row.description) then
            whose[i] = item
        end
    end
    return whose, known
end

--- Fold carried stubs onto the ACTIVE entities they are (entriesOfRows): the
--- shared middle of the wake-pass and of the seed's enrichment of entries
--- already in this book. Fill-gaps-only background (an existing line from the
--- same source book wins), the stub's names join the entity's aliases.
--- Mutates the entities only, never the ledger. Pure.
--- @param data table Parsed X-Ray
--- @param stubs table Array of stubs
--- @return table woken Array of { name, source }
--- @return table remaining The stubs that are nobody here
--- @return number changed Entities that actually gained a line or a name
local function wakeStubsOnto(data, stubs)
    local woken, remaining, changed = {}, {}, 0
    local whose, known = XrayParser.entriesOfRows(data, stubs)
    for i, stub in ipairs(stubs) do
        local hit = whose[i]
        if hit then
            local gained = false
            local additions = stubBackgroundAdditions(stub, hit.background)
            if #additions > 0 then
                hit.background = XrayParser.mergeBackground(hit.background, additions)
                gained = true
            end
            -- A stub matched by alias brings the other book's names along
            local function foldAlias(name)
                if type(name) ~= "string" or name == "" then return end
                local norm = name:lower()
                if known[norm] then return end -- (this or another entity's)
                local arr = ensure_array(hit.aliases) or {}
                arr[#arr + 1] = name
                hit.aliases = arr
                known[norm] = true
                gained = true
            end
            foldAlias(stub.name)
            if type(stub.aliases) == "table" then
                for _idx2, a in ipairs(stub.aliases) do foldAlias(a) end
            end
            if gained then changed = changed + 1 end
            woken[#woken + 1] = { name = stub.name, source = stub.source }
        else
            remaining[#remaining + 1] = stub
        end
    end
    return woken, remaining, changed
end

--- Wake-pass (carry layer 2): any ledger stub whose name/alias matches an
--- ACTIVE entity folds its carried knowledge into that entity's background —
--- fill-gaps-only, an existing entry from the same source book wins (same
--- rule as the transitive carry) — brings its names along as aliases, and
--- leaves the ledger. Runs on EVERY write-back (merge, incremental update,
--- deepen), so an entity entering by any route wakes its history. Mutates
--- data in place. Pure.
--- @param data table Parsed X-Ray
--- @param opts table|nil { never_pairs = the book's Never pairs }: what they
---   keep apart stays on the ledger, and an entry gives back what it took
---   from such a row before the reader said so (B580). Every writer that
---   knows the book passes them.
--- @return table woken Array of { name, source } for logging/toasts
function XrayParser.wakeDormant(data, opts)
    if type(data) ~= "table" then return {} end
    local ledger = data[XrayParser.DORMANT_KEY]
    if type(ledger) ~= "table" or #ledger == 0 then
        if ledger ~= nil and (type(ledger) ~= "table" or #ledger == 0) then
            data[XrayParser.DORMANT_KEY] = nil
        end
        return {}
    end
    -- One entity under two carried names folds before it can wake twice
    XrayParser.foldLedger(data, opts and opts.never_pairs)
    XrayParser.giveBack(data)
    local woken, remaining = wakeStubsOnto(data, data[XrayParser.DORMANT_KEY])
    data[XrayParser.DORMANT_KEY] = #remaining > 0 and remaining or nil
    return woken
end

--- The free carry for entries ALREADY in this book (B394 slice 3): what an
--- earlier book says about an entity this book holds too is attached as a
--- labeled background line, exactly as the wake-pass does for an entity that
--- arrives later. `stubs` are transient rows in the ledger's shape.
--- Fill-gaps-only per source book, so a re-seed adds nothing and a line an
--- AI merge wrote for that book is never replaced. Pure.
--- @param data table Parsed X-Ray (its entities are mutated)
--- @param stubs table Array of { name, aliases, category, description, source, file, background }
--- @return number changed Entities that gained a line or a name
--- @return table remaining The rows that are nobody here (the seed carries them)
function XrayParser.enrichFromStubs(data, stubs)
    if type(data) ~= "table" or type(stubs) ~= "table" or #stubs == 0 then return 0, {} end
    local _woken, remaining, changed = wakeStubsOnto(data, stubs)
    return changed, remaining
end

--- The carried ledger grouped under THIS X-Ray's own categories (#116, B393):
--- what the category pages and the carried list's category rows show. A stub
--- is filed by category FAMILY (characters / key_figures = people, lexicon /
--- terminology / technical_terms = terms, ...), so volumes of different types
--- still land their people in this X-Ray's people category. A stub whose
--- family has no category in this X-Ray's type (a nonfiction concept in a
--- fiction X-Ray, a person in an academic one) is `other`. Rows are in name
--- order and keep their raw ledger index for the edit ops. Event lists and
--- status blocks never host a stub (none is ever carried there). Pure.
--- @param data table Parsed X-Ray
--- @return table by_key { [category_key] = { { idx, stub }, ... } }
--- @return table other Rows with no category in this X-Ray's type
--- @return number total Rows in all
function XrayParser.ledgerByCategory(data)
    local by_key, other, total = {}, {}, 0
    local ledger = type(data) == "table" and data[XrayParser.DORMANT_KEY]
    if type(ledger) ~= "table" then return by_key, other, total end
    local home = {}
    for _idx, cat in ipairs(XrayParser.getCategories(data)) do
        if not SINGLETON_CATEGORIES[cat.key] and not APPEND_CATEGORIES[cat.key] then
            local family = XrayParser.CATEGORY_FAMILY[cat.key] or cat.key
            if home[family] == nil then home[family] = cat.key end
        end
    end
    for i, stub in ipairs(ledger) do
        if type(stub) == "table" and type(stub.name) == "string" and stub.name ~= "" then
            -- A stub with no category recorded reads as a person, the rule
            -- the fold and the marks already use
            local cat = type(stub.category) == "string" and stub.category ~= ""
                and stub.category or "characters"
            local key = home[XrayParser.CATEGORY_FAMILY[cat] or cat]
            local list = other
            if key then
                by_key[key] = by_key[key] or {}
                list = by_key[key]
            end
            list[#list + 1] = { idx = i, stub = stub }
            total = total + 1
        end
    end
    local function byName(a, b)
        local an, bn = a.stub.name:lower(), b.stub.name:lower()
        if an ~= bn then return an < bn end
        if a.stub.name ~= b.stub.name then return a.stub.name < b.stub.name end
        return a.idx < b.idx
    end
    for _key, list in pairs(by_key) do table.sort(list, byName) end
    table.sort(other, byName)
    return by_key, other, total
end

--- How strongly an entry's names say that it is who is looked for. Two people
--- of one book can share a name ("the Captain"), so the strongest claim decides
--- and not who stands first in the list (B1033), as in an update's merge, where
--- an alias never stands for another entry's own name.
--- @param wanted table Set of the names looked for, lowercased
--- @param main string|nil The first of them, the main name, lowercased
--- @return number|nil 1 = the same main name; 2 = the main name of one is another
---   name of the other; 3 = another name they share; nil = none
--- @return boolean|nil theirs Of a claim of 2: the other name is the entry's
local function nameClaim(wanted, main, name, aliases)
    local own = type(name) == "string" and name:lower() or nil
    if own and own == main then return 1 end
    if own and wanted[own] then return 2 end
    local claim
    for _idx, alias in ipairs(type(aliases) == "table" and aliases or {}) do
        local low = type(alias) == "string" and alias:lower() or nil
        if low and low == main then return 2, true end
        if low and wanted[low] then claim = 3 end
    end
    return claim
end

--- Whether the one found in another X-Ray is somebody else: in the X-Ray the
--- names are from, another entry of its kind has the stronger claim on it.
--- @param home table|nil|false That X-Ray, parsed (none: nobody else is known)
--- @param main string|nil The main name looked for, lowercased
--- @param claim number The claim it was found by (nameClaim)
--- @param name string The main name of the one found; `aliases` its others
local function isAnothers(home, main, claim, name, aliases, cat_key)
    if type(home) ~= "table" then return false end
    local its, its_main = {}, type(name) == "string" and name:lower() or nil
    if its_main then its[its_main] = true end
    for _idx, alias in ipairs(aliases) do its[alias:lower()] = true end
    local family = XrayParser.CATEGORY_FAMILY[cat_key] or cat_key
    for _idx, cat in ipairs(XrayParser.getCategories(home)) do
        local here = (XrayParser.CATEGORY_FAMILY[cat.key] or cat.key) == family and cat.items
        for _idx2, item in ipairs(type(here) == "table" and here or {}) do
            if type(item) == "table" then
                local own = XrayParser.getItemName(item, cat.key)
                if type(own) == "string" and own:lower() ~= main
                        and (nameClaim(its, its_main, own, XrayParser.otherNames(item)) or claim) < claim then
                    return true
                end
            end
        end
    end
    return false
end

--- Find an ACTIVE entity by any of several identity handles (round 25, cross-
--- book group navigation): the same person can be "Mira Alvsund" in one volume
--- and "the Keeper" in the next, and can drift category between volumes, so
--- match on name AND aliases, the strongest claim first (nameClaim) and, of
--- equal ones, the preferred category before the rest of its
--- family (characters and key_figures are one; an unmapped category is its
--- own), the wake-pass's rule (round 26): the character "the Warden" (alias
--- "Warden") is not the term "Warden". With no category given, every category.
--- Pure.
--- @param data table Parsed X-Ray
--- @param names table Identity handles to try (name + aliases of the source
---   item, its main name first)
--- @param preferred_category string|nil Category key to search first
--- @param apart table|nil Names of what the reader keeps apart from the source
---   item ("Never", ActionCache.namesKeptApart; B580): who goes by one of them
---   is not it, whatever name the two share, unless its main name is the same
--- @param home function|nil Returns the X-Ray the source item is in, parsed: who
---   is somebody else there is not it either (isAnothers). Asked only where the
---   main names differ
--- @param apart_mains table|nil Their main names (namesKeptApart's second
---   value), for a search in another book: whose main name one of them is is
---   not it, though it is the source item's own (B1026)
--- @return table|nil item, string|nil category_key, number|nil index
--- @return boolean|nil unsure True when the two merely share a nickname, or when
---   another one here fits as well (the first is returned): a place to go to,
---   but whoever says that the two are one, or shows the text of the one as
---   the other's, leaves it out (B1026: entriesOfRows' rule)
function XrayParser.findByIdentity(data, names, preferred_category, apart, home, apart_mains)
    if type(data) ~= "table" or type(names) ~= "table" or #names == 0 then return nil end
    local wanted = {}
    for _idx, n in ipairs(names) do
        if type(n) == "string" and n ~= "" then wanted[n:lower()] = true end
    end
    if not next(wanted) then return nil end
    local main = type(names[1]) == "string" and names[1]:lower() or nil
    local found, found_key, found_at, claim, way, unsure
    local function isElse(this, name, aliases, cat_key)
        if apart_mains and type(name) == "string" and apart_mains[name:lower()] then return true end
        return this ~= 1 and (apart and nameClaim(apart, nil, name, aliases)
            or home and isAnothers(home(), main, this, name, aliases, cat_key))
    end
    local function scan(cat)
        if SINGLETON_CATEGORIES[cat.key] or type(cat.items) ~= "table" then return end
        for i, item in ipairs(cat.items) do
            if type(item) == "table" then
                local name, aliases = XrayParser.getItemName(item, cat.key), XrayParser.otherNames(item)
                local this, theirs = nameClaim(wanted, main, name, aliases)
                -- (two whose names the search lists are both its own)
                local alike = this and this == claim and (this == 1 or theirs and way) and not unsure
                if this and (this < (claim or 4) or alike) and not isElse(this, name, aliases, cat.key) then
                    if alike then
                        unsure = true
                    else
                        found, found_key, found_at, claim, way = item, cat.key, i, this, theirs
                        unsure = this == 3 or nil
                    end
                end
            end
        end
    end
    local categories = XrayParser.getCategories(data)
    if preferred_category then
        for _idx, cat in ipairs(categories) do
            if cat.key == preferred_category then
                scan(cat)
                break
            end
        end
    end
    local family = preferred_category
        and (XrayParser.CATEGORY_FAMILY[preferred_category] or preferred_category) or nil
    for _idx, cat in ipairs(categories) do
        if cat.key ~= preferred_category
                and (not family or (XrayParser.CATEGORY_FAMILY[cat.key] or cat.key) == family) then
            scan(cat)
        end
    end
    return found, found_key, found_at, unsure
end

--- Same identity match against the DORMANT ledger: an entity absent from this
--- book's visible entries may still be carried here from an earlier volume,
--- which is a more honest landing than "not found". The strongest claim, as
--- there. With a category, only
--- carried rows of its family (a row with no category recorded reads as a
--- person, as ledgerByCategory files it). Pure.
--- @param data table Parsed X-Ray
--- @param names table Identity handles to try
--- @param category_key string|nil the entity's category
--- @return table|nil stub, number|nil index
--- @return boolean|nil unsure True when the two merely share a nickname
function XrayParser.findDormantByIdentity(data, names, category_key)
    if type(data) ~= "table" or type(names) ~= "table" then return nil end
    local ledger = data[XrayParser.DORMANT_KEY]
    if type(ledger) ~= "table" then return nil end
    local wanted = {}
    for _idx, n in ipairs(names) do
        if type(n) == "string" and n ~= "" then wanted[n:lower()] = true end
    end
    if not next(wanted) then return nil end
    local main = type(names[1]) == "string" and names[1]:lower() or nil
    local family = category_key and (XrayParser.CATEGORY_FAMILY[category_key] or category_key) or nil
    local found, found_at, claim
    for i, stub in ipairs(ledger) do
        local cat = type(stub) == "table" and type(stub.category) == "string" and stub.category ~= ""
            and stub.category or "characters"
        if type(stub) == "table" and (not family or (XrayParser.CATEGORY_FAMILY[cat] or cat) == family) then
            local this = nameClaim(wanted, main, stub.name, stub.aliases)
            if this and this < (claim or 4) then found, found_at, claim = stub, i, this end
        end
    end
    return found, found_at, claim == 3 or nil
end

--- Remove one ledger stub, positional identity verified by name (the dedup
--- rule: never act on an entry the reader did not see). Falls back to a
--- name scan ONLY when the name is unambiguous in the ledger. Mutates data.
--- @param data table Parsed X-Ray
--- @param stub_idx number Ledger index at scan time
--- @param stub_name string Expected stub name
--- @return table|nil stub The removed stub (nil = not found / ambiguous)
--- Drop carried entries whose name is in `skip` (a lowercased-name set — the
--- reader's removals, S4 tombstones). Pure.
--- @return number dropped
function XrayParser.dropStubs(data, skip)
    if type(data) ~= "table" or type(skip) ~= "table" or not next(skip) then return 0 end
    local ledger = data[XrayParser.DORMANT_KEY]
    if type(ledger) ~= "table" then return 0 end
    local kept, dropped = {}, 0
    for _idx, stub in ipairs(ledger) do
        if type(stub) == "table" and type(stub.name) == "string" and skip[stub.name:lower()] then
            dropped = dropped + 1
        else
            kept[#kept + 1] = stub
        end
    end
    if dropped > 0 then data[XrayParser.DORMANT_KEY] = #kept > 0 and kept or nil end
    return dropped
end

function XrayParser.removeStub(data, stub_idx, stub_name)
    if type(data) ~= "table" or type(stub_name) ~= "string" then return nil end
    local ledger = data[XrayParser.DORMANT_KEY]
    if type(ledger) ~= "table" then return nil end
    local stub = ledger[stub_idx]
    if not (type(stub) == "table" and stub.name == stub_name) then
        stub = nil
        for i, s in ipairs(ledger) do
            if type(s) == "table" and s.name == stub_name then
                if stub then return nil end -- ambiguous — refuse
                stub, stub_idx = s, i
            end
        end
        if not stub then return nil end
    end
    table.remove(ledger, stub_idx)
    if #ledger == 0 then data[XrayParser.DORMANT_KEY] = nil end
    return stub
end

--- Add an alias onto a CARRIED stub (S1, ref #90; D6/Q3: the write goes on
--- the ledger stub, NOT the user-aliases sidecar — that store attaches by a
--- live entry's primary name and would dangle for a stub; the wake-pass
--- folds stub aliases onto the entity when it arrives). Dedupe against the
--- stub's own name and aliases, case-insensitive; an already-known alias is
--- a no-op success; ambiguous names refused (addItemAliases' guard family).
--- Mutates data.
--- @param data table Parsed X-Ray
--- @param stub_name string The stub's exact name
--- @param alias string The alias to add
--- @return boolean ok
function XrayParser.addStubAlias(data, stub_name, alias)
    if type(data) ~= "table" or type(stub_name) ~= "string" or stub_name == ""
        or type(alias) ~= "string" then
        return false
    end
    alias = alias:match("^%s*(.-)%s*$") or ""
    if alias == "" then return false end
    local ledger = data[XrayParser.DORMANT_KEY]
    if type(ledger) ~= "table" then return false end
    local at
    for i, s in ipairs(ledger) do
        if type(s) == "table" and s.name == stub_name then
            if at then return false end -- ambiguous name — refuse
            at = i
        end
    end
    if not at then return false end
    local stub = ledger[at]
    local aliases = ensure_array(stub.aliases) or {}
    local seen = { [stub_name:lower()] = true }
    for _idx, a in ipairs(aliases) do
        if type(a) == "string" then seen[a:lower()] = true end
    end
    if seen[alias:lower()] then return true end
    aliases[#aliases + 1] = alias
    stub.aliases = aliases
    return true
end

--- Link two carried rows the reader says are one thing (B314, the review of
--- likely matches): the second row's name becomes an alias of the first, and
--- the ledger fold makes them one row, exactly as it does for two source
--- books that name each other. The nearest book's row keeps the name; the
--- other's name and aliases join it and its description stays as that book's
--- line. An alias on a row survives every re-seed, so the link holds.
--- Positional identity verified by name; a row that moved is found by name
--- only when the name is unambiguous. Mutates data.
--- @param data table Parsed X-Ray
--- @param idx_a number Ledger index of the first row at scan time
--- @param name_a string Its expected name
--- @param idx_b number Ledger index of the second row at scan time
--- @param name_b string Its expected name
--- @return boolean ok False = a row is gone, or the two cannot be one row
---   (different kinds of thing)
function XrayParser.linkStubs(data, idx_a, name_a, idx_b, name_b)
    if type(data) ~= "table" then return false end
    local ledger = data[XrayParser.DORMANT_KEY]
    if type(ledger) ~= "table" then return false end
    local function locate(idx, name)
        local stub = ledger[idx]
        if type(stub) == "table" and stub.name == name then return stub end
        local found
        for _idx, s in ipairs(ledger) do
            if type(s) == "table" and s.name == name then
                if found then return nil end -- ambiguous name: refuse
                found = s
            end
        end
        return found
    end
    local a, b = locate(idx_a, name_a), locate(idx_b, name_b)
    if not a or not b or a == b then return false end
    -- The fold never joins two kinds of thing: say so before touching a row
    if rowFamily(a) ~= rowFamily(b) then return false end
    -- A pair allowed again is off the book's list and may still stand on the
    -- rows: the reader's link is the later word
    for _idx, side in ipairs({ { a, b.name }, { b, a.name } }) do
        local others = {}
        for _idx2, other in ipairs(side[1].never_with or {}) do
            if other:lower() ~= side[2]:lower() then others[#others + 1] = other end
        end
        side[1].never_with = #others > 0 and others or nil
    end
    local aliases = ensure_array(a.aliases) or {}
    aliases[#aliases + 1] = b.name
    a.aliases = aliases
    return XrayParser.foldLedger(data) > 0
end

--- Manual wake INTO an existing entity (series-identity round, 2026-08-06):
--- reader-asserted identity — the chosen ACTIVE item gains the stub's carried
--- background (fill-gaps-only per source) and its names as aliases; the stub
--- leaves the ledger. The manual counterpart of the wake-pass hit branch,
--- and the zero-token fix for cross-volume naming drift the model missed
--- ("the boy" IS Tobias Renn). Target resolved by category + name, ambiguity
--- refused. Mutates data.
--- @param data table Parsed X-Ray
--- @param stub_idx number Ledger index at scan time
--- @param stub_name string Expected stub name
--- @param cat_key string Target item's category key
--- @param item_name string Target item's name (getItemName form)
--- @param who table|nil whoIs'
--- @return boolean ok
function XrayParser.wakeStubInto(data, stub_idx, stub_name, cat_key, item_name, who)
    if type(data) ~= "table" then return false end
    local target
    for _idx, cat in ipairs(XrayParser.getCategories(data)) do
        if cat.key == cat_key then
            local at = XrayParser.placeOf(data, cat_key, item_name, who)
            target = at and cat.items[at]
        end
    end
    if not target then return false end
    local stub = XrayParser.removeStub(data, stub_idx, stub_name)
    if not stub then return false end
    local additions = stubBackgroundAdditions(stub, target.background)
    if #additions > 0 then
        target.background = XrayParser.mergeBackground(target.background, additions)
    end
    local aliases = ensure_array(target.aliases) or {}
    local seen = {}
    if type(target.name) == "string" then seen[target.name:lower()] = true end
    if type(target.term) == "string" then seen[target.term:lower()] = true end
    for _idx, a in ipairs(aliases) do
        if type(a) == "string" then seen[a:lower()] = true end
    end
    local function foldAlias(name)
        if type(name) == "string" and name ~= "" and not seen[name:lower()] then
            aliases[#aliases + 1] = name
            seen[name:lower()] = true
        end
    end
    foldAlias(stub.name)
    if type(stub.aliases) == "table" then
        for _idx, a in ipairs(stub.aliases) do foldAlias(a) end
    end
    if #aliases > 0 then target.aliases = aliases end
    return true
end

--- Every name an entry of an X-Ray goes by, main or other. Pure.
--- @return table { [lowercased name] = true }
function XrayParser.knownNames(data)
    local known = {}
    for _idx, cat in ipairs(XrayParser.getCategories(data)) do
        for _j, item in ipairs(type(cat.items) == "table" and cat.items or {}) do
            if type(item) == "table" then
                local names = XrayParser.otherNames(item)
                names[#names + 1] = XrayParser.getItemName(item, cat.key)
                for _k, name in ipairs(names) do known[name:lower()] = true end
            end
        end
    end
    return known
end

--- What an entry holds from other books, given to the one it is in another
--- version (counterparts; carryActiveBackground): the lines of the books that
--- one has none from, and the names that came with them, save those another
--- entry there bears. The wake-pass's rule. Pure.
--- @param item table That version's entry (mutated)
--- @param from table The entry
--- @param known table That version's knownNames (the names given are added)
--- @return boolean changed
function XrayParser.takeCarried(item, from, known)
    local additions = stubBackgroundAdditions({ background = from.background }, item.background)
    local changed = #additions > 0
    if changed then item.background = XrayParser.mergeBackground(item.background, additions) end
    local aliases = ensure_array(item.aliases) or {}
    for _idx, a in ipairs(type(from.aliases) == "table" and from.aliases or {}) do
        if type(a) == "string" and a ~= "" and not known[a:lower()] then
            known[a:lower()] = true
            aliases[#aliases + 1] = a
            changed = true
        end
    end
    if #aliases > 0 then item.aliases = aliases end
    return changed
end

--- Manual wake as a NEW visible entry: the stub becomes a full item in its
--- own category — description verbatim, ancestor background lines kept with
--- their labels. Refused when the artifact's type has no such category
--- (cross-type series). Mutates data.
--- @param data table Parsed X-Ray
--- @param stub_idx number Ledger index at scan time
--- @param stub_name string Expected stub name
--- @return boolean ok
function XrayParser.promoteStub(data, stub_idx, stub_name)
    if type(data) ~= "table" then return false end
    local ledger = data[XrayParser.DORMANT_KEY]
    local probe = type(ledger) == "table" and ledger[stub_idx] or nil
    local cat_key
    if type(probe) == "table" and probe.name == stub_name then
        cat_key = probe.category
    else
        for _idx, s in ipairs(type(ledger) == "table" and ledger or {}) do
            if type(s) == "table" and s.name == stub_name then cat_key = s.category end
        end
    end
    if type(cat_key) ~= "string" then return false end
    local valid = false
    for _idx, cat in ipairs(XrayParser.getCategories(data)) do
        if cat.key == cat_key then valid = true break end
    end
    if not valid then return false end
    local stub = XrayParser.removeStub(data, stub_idx, stub_name)
    if not stub then return false end
    local item
    if cat_key == "lexicon" or cat_key == "terminology" or cat_key == "technical_terms" then
        item = { term = stub.name, definition = stub.description or "" }
    else
        item = { name = stub.name, description = stub.description or "" }
    end
    if type(stub.aliases) == "table" and #stub.aliases > 0 then item.aliases = stub.aliases end
    if type(stub.role) == "string" and stub.role ~= "" then item.role = stub.role end
    if type(stub.background) == "table" and #stub.background > 0 then item.background = stub.background end
    -- S4 (Q13): keep the earlier book's text as a background line as well, so
    -- a checkpoint install re-stubs the entry (carryActiveBackground) instead
    -- of dropping it when the checkpoint does not know the entity
    if not item.background and type(stub.description) == "string" and stub.description ~= ""
        and type(stub.source) == "string" and stub.source ~= "" then
        item.background = { { source = stub.source, text = stub.description,
            file = type(stub.file) == "string" and stub.file or nil } }
    end
    local arr = data[cat_key]
    if type(arr) ~= "table" then
        arr = {}
        data[cat_key] = arr
    end
    arr[#arr + 1] = item
    return true
end

--- The reader's "Add as a new entry" holds across a checkpoint install and a
--- rebuild (B400). Either one replaces the entries with what the model built
--- from the text, so a hand-added entry is parked on the carried list again
--- by the carry; this puts it back. Runs AFTER the wake-pass: a row still on
--- the list is one the incoming X-Ray does not name by itself (an entity it
--- does name woke already and is left alone). The entry is rebuilt from the
--- carried row, the earlier book's own text, never copied from the outgoing
--- X-Ray, so an install that moves BACK to an earlier checkpoint cannot
--- bring a later description with it. A kept name that matches a row's alias
--- (the reader renamed the entry after adding it) keeps the reader's name.
--- Pure.
--- @param data table Parsed X-Ray, after its wake-pass (mutated)
--- @param keep table Lowercased name -> stored spelling (ActionCache.getPromotedStubs)
--- @return number kept
function XrayParser.keepPromoted(data, keep)
    if type(data) ~= "table" or type(keep) ~= "table" or next(keep) == nil then return 0 end
    local ledger = data[XrayParser.DORMANT_KEY]
    if type(ledger) ~= "table" then return 0 end
    local wanted = {}
    for _idx, stub in ipairs(ledger) do
        if type(stub) == "table" and type(stub.name) == "string" and stub.name ~= "" then
            local spelling = keep[stub.name:lower()]
            if not spelling and type(stub.aliases) == "table" then
                for _idx2, a in ipairs(stub.aliases) do
                    if type(a) == "string" and keep[a:lower()] then
                        spelling = keep[a:lower()]
                        break
                    end
                end
            end
            if spelling then
                wanted[#wanted + 1] = { name = stub.name, category = stub.category, spelling = spelling }
            end
        end
    end
    local kept = 0
    for _idx, w in ipairs(wanted) do
        -- Index 0 matches no row, so promoteStub finds this one by its name
        -- (and refuses a name two rows share, as every ledger edit does)
        if XrayParser.promoteStub(data, 0, w.name) then
            kept = kept + 1
            if type(w.spelling) == "string" and w.spelling ~= ""
                    and w.spelling:lower() ~= w.name:lower() then
                XrayParser.renameItem(data, w.category, w.name, w.spelling)
            end
        end
    end
    return kept
end

--- Which entry an edit means. Two entries of one X-Ray may bear one name
--- (xray_entry.lua), and a checkpoint may hold two where the live one holds
--- one, or the other way about. The edits below take it.
--- @param data table Parsed X-Ray that holds the entry
--- @param name string|nil A name the entry is to get (default: the one it has)
--- @return table|nil { id = its number, line = who got the numbers here
---   (XrayEntry.lineOf), shared = true when another entry here bears the name };
---   nil in an X-Ray that gives no numbers
function XrayParser.whoIs(data, cat_key, item, name)
    local arr = type(data) == "table" and data[cat_key]
    local id = XrayEntry.idOf(item)
    if type(arr) ~= "table" or not id then return nil end
    name = name or XrayParser.getItemName(item, cat_key)
    local who = { id = id, line = XrayEntry.lineOf(data) }
    for _idx, other in ipairs(arr) do
        if type(other) == "table" and XrayEntry.idOf(other) ~= id
                and XrayParser.getItemName(other, cat_key) == name then
            who.shared = true
        end
    end
    return who
end

--- Where the entry of this number stands, whatever it is called here.
--- @param who table|nil whoIs'
--- @return number|nil at
--- @return boolean|nil known True when the number says it: where the entry is, or
---   (no place) that this X-Ray is from before it. Else its names have to say it
function XrayParser.placeById(data, cat_key, who)
    local says = who and XrayEntry.numberIn(who.id, who.line, XrayEntry.lineOf(data))
    for i, item in ipairs(says == "same" and type(data[cat_key]) == "table" and data[cat_key] or {}) do
        if type(item) == "table" and XrayEntry.idOf(item) == who.id then return i, true end
    end
    return nil, says == "later" or nil
end

--- Where the entry of a name stands in its list: the one of its number (`who`,
--- whoIs), when that one has the name; where the number says nothing, the name's
--- one entry. Nothing when several bear the name, or when the one here is the
--- other of two: never a guess.
--- @return number|nil
function XrayParser.placeOf(data, cat_key, item_name, who)
    local items = type(data) == "table" and type(data[cat_key]) == "table" and data[cat_key] or {}
    local at, known = XrayParser.placeById(data, cat_key, who)
    if at then return XrayParser.getItemName(items[at], cat_key) == item_name and at or nil end
    if known or (who and who.shared) then return nil end
    for i, item in ipairs(items) do
        if type(item) == "table" and XrayParser.getItemName(item, cat_key) == item_name then
            if at then return nil end
            at = i
        end
    end
    return at
end

--- Which entry of another version of this book's X-Ray each of its entries is:
--- the one of its number (XrayEntry.numberIn), or, when that one was made one
--- with another since, the one that goes by its name. Where the number says
--- nothing the names do: of two that go by a name, the one whose text is
--- nearest, unless that one's text is nearer to the other's here. Pure.
--- @param before table Parsed X-Ray that holds the entries
--- @param after table The other version, parsed
--- @return function(cat_key, item): item = an entry of `before`. Returns the
---   entry it is there, or nil and true when none is while another entry there
---   has a name of its
function XrayParser.counterparts(before, after)
    local line, line_there = XrayEntry.lineOf(before), XrayEntry.lineOf(after)
    -- A list of a version: where each number stands, where each main name, and
    -- where each name of an entry
    local function indexOf(data)
        local by_cat = {}
        return function(cat_key)
            local ix = by_cat[cat_key]
            if ix then return ix end
            ix = { items = type(data[cat_key]) == "table" and data[cat_key] or {}, by_id = {}, called = {}, goes_by = {} }
            by_cat[cat_key] = ix
            for i, it in ipairs(ix.items) do
                if type(it) == "table" then
                    local id = XrayEntry.idOf(it)
                    if id and not ix.by_id[id] then ix.by_id[id] = i end
                    local name = XrayParser.getItemName(it, cat_key)
                    ix.called[name] = ix.called[name] or {}
                    table.insert(ix.called[name], i)
                    local names, seen = XrayParser.otherNames(it), {}
                    names[#names + 1] = name
                    for _idx, one in ipairs(names) do
                        if not seen[one] then
                            seen[one] = true
                            ix.goes_by[one] = ix.goes_by[one] or {}
                            table.insert(ix.goes_by[one], i)
                        end
                    end
                end
            end
            return ix
        end
    end
    local here_of, there_of = indexOf(before), indexOf(after)
    return function(cat_key, item)
        local there, id = there_of(cat_key), XrayEntry.idOf(item)
        local says = XrayEntry.numberIn(id, line, line_there)
        local at = says == "same" and there.by_id[id]
        if at then return there.items[at] end
        local names = XrayParser.otherNames(item)
        table.insert(names, 1, XrayParser.getItemName(item, cat_key))
        if says then
            -- Made one with another since: its names say with whom. In a version
            -- from before the entry, whoever goes by one of them is another
            for _idx, name in ipairs(names) do
                local with = there.goes_by[name]
                if with and says == "later" then return nil, true end
                if with then return there.items[XrayEntry.nearest(there.items, with, item)] end
            end
            return nil
        end
        -- Who there is called by one of its names
        local places, seen = {}, {}
        for _idx, name in ipairs(names) do
            for _j, i in ipairs(not seen[name] and there.called[name] or {}) do places[#places + 1] = i end
            seen[name] = true
        end
        if #places == 0 then return nil end
        table.sort(places)
        local twin = there.items[XrayEntry.nearest(there.items, places, item)]
        local here = here_of(cat_key)
        local rivals = here.goes_by[XrayParser.getItemName(twin, cat_key)]
        if not rivals or here.items[XrayEntry.nearest(here.items, rivals, twin)] ~= item then return nil, true end
        return twin
    end
end

--- Which entry of another version of this book's X-Ray one entry is
--- (counterparts).
--- @param item table The entry
--- @return table|nil entry The one it is there
--- @return boolean|nil another True when none is, and one that bears its name is
---   another entry
function XrayParser.counterpart(before, after, cat_key, item)
    return XrayParser.counterparts(before, after)(cat_key, item)
end

--- The inverse of promoteStub: a visible entry goes back to the carried list.
--- Round 27 (maintainer: "Add as its own entry could easily be done by accident
--- and there is no way back"). Restricted by its CALLERS to entries that carry
--- cross-book background — those honestly belong to an earlier book, so the
--- carried list is an honest home for them; a native entry of THIS book would
--- be mislabeled there, and a destructive "delete entry" is a separate
--- question. Nothing is marked on promote, so nothing leaks into a prompt:
--- the round trip is inferred from the data itself.
--- @param data table Parsed X-Ray (mutated)
--- @param cat_key string Category holding the entry
--- @param item_name string Entry name
--- @param who table|nil whoIs' (a name two entries bear is refused without it)
--- @return boolean ok
--- Add identity handles to an entry's aliases (Manage ▸ Link, 2026-08-09):
--- case-insensitive dedupe against the main name and existing aliases. Same
--- exact-name find + ambiguity guard as renameItem. Returns true when the
--- entry was found — even if every name was already present (the link is
--- then already recorded). Pure.
--- @param data table Parsed X-Ray
--- @param cat_key string Category key
--- @param item_name string Main name (exact)
--- @param names table Identity handles to add
--- @param who table|nil whoIs'
--- @return boolean ok
function XrayParser.addItemAliases(data, cat_key, item_name, names, who)
    if type(data) ~= "table" or type(cat_key) ~= "string"
        or type(item_name) ~= "string" or item_name == ""
        or type(names) ~= "table" then
        return false
    end
    local arr = data[cat_key]
    local at = XrayParser.placeOf(data, cat_key, item_name, who)
    if not at then return false end
    local item = arr[at]
    local aliases = ensure_array(item.aliases) or {}
    local seen = { [item_name:lower()] = true }
    for _idx, a in ipairs(aliases) do
        if type(a) == "string" then seen[a:lower()] = true end
    end
    for _idx, n in ipairs(names) do
        if type(n) == "string" and n ~= "" and not seen[n:lower()] then
            seen[n:lower()] = true
            aliases[#aliases + 1] = n
        end
    end
    item.aliases = #aliases > 0 and aliases or nil
    return true
end

--- Rename an entry's main name (Manage ▸ Rename, 2026-08-09). The old name is
--- pushed onto the FRONT of aliases so the model keeps the mapping
--- ({entity_index} shows "New (old, …)", {cached_result} carries the full
--- array) and the alias-aware delta-merge folds late deltas that still use
--- it. Refuses ambiguous names (same guard as demoteToStub). Side stores
--- keyed by the old name are the caller's job (ActionCache.renameEntityKeys).
--- @param data table Parsed X-Ray
--- @param cat_key string Category key
--- @param old_name string Current main name (exact)
--- @param new_name string Replacement main name
--- @param who table|nil whoIs'
--- @return boolean ok
function XrayParser.renameItem(data, cat_key, old_name, new_name, who)
    if type(data) ~= "table" or type(cat_key) ~= "string"
        or type(old_name) ~= "string" or old_name == ""
        or type(new_name) ~= "string" or new_name == ""
        or old_name == new_name then
        return false
    end
    local arr = data[cat_key]
    local at = XrayParser.placeOf(data, cat_key, old_name, who)
    if not at then return false end
    local item = arr[at]
    if item.name ~= nil then item.name = new_name
    elseif item.term ~= nil then item.term = new_name
    elseif item.event ~= nil then item.event = new_name
    else return false end
    -- Old name → front of aliases; the new name stops being an alias if it
    -- was one (it is the main name now)
    local aliases = { old_name }
    local seen = { [old_name:lower()] = true, [new_name:lower()] = true }
    for _idx, alias in ipairs(type(item.aliases) == "table" and item.aliases or {}) do
        if type(alias) == "string" and alias ~= "" and not seen[alias:lower()] then
            seen[alias:lower()] = true
            aliases[#aliases + 1] = alias
        end
    end
    item.aliases = aliases
    return true
end

--- Take names out of an entry's aliases (B533: a name the reader typed, at
--- Delete or at Reset), compared without case. Pure.
--- @param who table|nil whoIs'
--- @return boolean changed
function XrayParser.dropAliases(data, cat_key, item_name, names, who)
    if type(data) ~= "table" or type(data[cat_key]) ~= "table" or type(names) ~= "table" then return false end
    local drop = {}
    for _idx, n in ipairs(names) do
        if type(n) == "string" and n ~= "" then drop[n:lower()] = true end
    end
    if not next(drop) then return false end
    local at = who and XrayParser.placeOf(data, cat_key, item_name, who)
    for i, item in ipairs(data[cat_key]) do
        if type(item) == "table" and XrayParser.getItemName(item, cat_key) == item_name
                and (not who or i == at) then
            if type(item.aliases) ~= "table" then return false end
            local kept = {}
            for _j, a in ipairs(item.aliases) do
                if not (type(a) == "string" and drop[a:lower()]) then kept[#kept + 1] = a end
            end
            if #kept == #item.aliases then return false end
            item.aliases = #kept > 0 and kept or nil
            return true
        end
    end
    return false
end

--- The reader's titles held (B533, B579): an entry they renamed keeps their
--- name for it, whatever the model calls it next. A create or a checkpoint may
--- name it as the AI did (a record's `ai_name`); an update may give it a new
--- name and leave the reader's among the aliases (ownersOf). It takes the
--- reader's name again, the model's stays as an alias, and the reader's other
--- typed names join the aliases. At every create, update and install, before
--- the entries meet the carried list (a Never pair holds the reader's name,
--- B580). Which entry it is, the outgoing version says where its number holds
--- here. Else the AI's name does; and where the AI called two entries that
--- (`ai_shared`: another one bore the name when the reader renamed this one;
--- two titles for one name of the AI's; two here; another one in the outgoing
--- version), what the outgoing version says of it (counterparts). Nothing
--- happens when an entry of the reader's name is there, when no one entry can
--- be told, or when that entry has a later title of theirs. Pure on parsed
--- data.
--- @param user_aliases table ActionCache.getUserAliases output
--- @param before table|nil The outgoing X-Ray, parsed
--- @return number renamed
function XrayParser.keepRenames(data, user_aliases, before)
    if type(data) ~= "table" or type(user_aliases) ~= "table" then return 0 end
    -- What the AI called the entry the reader titled `name`
    local function aiName(name)
        local rec = user_aliases[name]
        local ai = type(rec) == "table" and rec.ai_name
        return type(ai) == "string" and ai ~= "" and ai ~= name and ai or nil
    end
    local titles, of_name = {}, {}
    for title in pairs(user_aliases) do
        local ai = type(title) == "string" and title:sub(1, 2) ~= "__" and aiName(title)
        if ai then
            titles[#titles + 1] = title
            of_name[ai] = (of_name[ai] or 0) + 1
        end
    end
    if #titles == 0 then return 0 end
    table.sort(titles)
    -- The outgoing version's entries, by their main names
    local called_before
    local function calledBefore(name)
        if not called_before then
            called_before = {}
            for _idx, cat in ipairs(type(before) == "table" and XrayParser.getCategories(before) or {}) do
                for _j, item in ipairs(cat.items or {}) do
                    local n = XrayParser.getItemName(item, cat.key)
                    called_before[n] = called_before[n] or {}
                    table.insert(called_before[n], { cat.key, item })
                end
            end
        end
        return called_before[name] or {}
    end
    local twin
    local renamed = 0
    for _t, title in ipairs(titles) do
        local rec, ai = user_aliases[title], aiName(title)
        local owners = XrayParser.ownersOf(data, { [title] = true })
        local low = repairSeparators(title):lower()
        local taken, called_ai, hits, lists, both = false, nil, 0, nil, false
        for _idx, cat in ipairs(XrayParser.getCategories(data) or {}) do
            for _j, item in ipairs(cat.items or {}) do
                local name = XrayParser.getItemName(item, cat.key)
                if name == ai then
                    called_ai = { cat.key, item }
                    hits = hits + 1
                end
                if name:lower() == low then
                    taken = true
                elseif owners[item] and not aiName(name) then
                    lists = { cat.key, item }
                    -- Known by both names: it is this one, whoever else
                    -- is called what the AI called it then
                    for _k, other in ipairs(XrayParser.otherNames(item)) do
                        if other:lower() == ai:lower() then both = true end
                    end
                end
            end
        end
        if not taken then
            local was = calledBefore(title)[1]
            local function itIs()
                if not was then return nil end
                twin = twin or XrayParser.counterparts(before, data)
                local hit = twin(was[1], was[2])
                return hit and { was[1], hit } or nil
            end
            local at
            if was and XrayEntry.numberIn(XrayEntry.idOf(was[2]), XrayEntry.lineOf(before), XrayEntry.lineOf(data)) then
                at = itIs() or lists
            else
                local shared = rec.ai_shared or of_name[ai] > 1 or hits > 1 or (was and calledBefore(ai)[1])
                at = not shared and not both and called_ai or lists or (shared and itIs() or nil)
            end
            local name = at and XrayParser.getItemName(at[2], at[1])
            if name and not aiName(name) and XrayParser.renameItem(data, at[1], name, title,
                    XrayParser.whoIs(data, at[1], at[2])) then
                local others = {}
                for _k, t in ipairs(type(rec.typed) == "table" and rec.typed or {}) do
                    if type(t) == "string" and t ~= title then others[#others + 1] = t end
                end
                if #others > 0 then XrayParser.addItemAliases(data, at[1], title, others) end
                renamed = renamed + 1
            end
        end
    end
    return renamed
end

function XrayParser.demoteToStub(data, cat_key, item_name, who)
    if type(data) ~= "table" or type(cat_key) ~= "string" or type(item_name) ~= "string" then
        return false
    end
    local arr = data[cat_key]
    local at = XrayParser.placeOf(data, cat_key, item_name, who)
    if not at then return false end
    local item = arr[at]
    -- Source: the earliest book that contributed background, so the row reads
    -- "carried from <that book>" exactly as it did before it was promoted
    local source
    if type(item.background) == "table" then
        for _idx, b in ipairs(item.background) do
            if type(b) == "table" and type(b.source) == "string" and b.source ~= "" then
                source = b.source
                break
            end
        end
    end
    if not source then return false end
    local stub = {
        name = item_name,
        category = cat_key,
        role = type(item.role) == "string" and item.role ~= "" and item.role or nil,
        source = source,
        description = type(item.description) == "string" and item.description ~= ""
            and XrayEntry.plainText(item, cat_key) or nil,
        background = item.background,
    }
    if type(item.aliases) == "table" and #item.aliases > 0 then
        stub.aliases = {}
        for _idx, a in ipairs(item.aliases) do stub.aliases[#stub.aliases + 1] = a end
    end
    table.remove(arr, at)
    local ledger = data[XrayParser.DORMANT_KEY]
    if type(ledger) ~= "table" then
        ledger = {}
        data[XrayParser.DORMANT_KEY] = ledger
    end
    ledger[#ledger + 1] = stub
    return true
end

--- Merge partial X-Ray update into existing data.
--- The AI outputs only new/changed entries; this merges them into the full dataset.
--- @param old_data table Complete existing X-Ray data (mutated in place)
--- @param new_data table Partial update from AI
--- @param opts table|nil { never_pairs = ActionCache.getNeverMergePairs output,
---   alias_needs_bridge = bool, reader_names = ActionCache.readerNamesFrom output
---   (by the main name an entry had then; whose each is now: ownersOf) }:
---   the last two are the reading-along update's (ActionCache.updateMergeOptions,
---   B732); a merge of two books' X-Rays leaves them out, since the same person
---   under a shorter name in another book is what such a merge is for
---   — reader-ruled non-identical pairs the rename fold must not merge
--- @return table old_data The merged result
function XrayParser.merge(old_data, new_data, opts)
    if not new_data or type(new_data) ~= "table" then return old_data end
    if not old_data or type(old_data) ~= "table" then return new_data end

    local never_set
    if opts and type(opts.never_pairs) == "table" then
        never_set = {}
        for _idx, pair in ipairs(XrayParser.neverPairsNow(old_data, opts.never_pairs)) do
            local a, b = pair[1]:lower(), pair[2]:lower()
            if a > b then a, b = b, a end
            never_set[a .. "\0" .. b] = true
        end
    end

    local reader_names
    if opts and opts.alias_needs_bridge then
        reader_names = {}
        for item, kept_as in pairs(XrayParser.ownersOf(old_data, opts.reader_names)) do
            reader_names[item] = {}
            for i, name in ipairs(kept_as) do reader_names[item][i] = opts.reader_names[name] end
        end
    end

    old_data.type = old_data.type or new_data.type

    local keys
    if XrayParser.isAcademic(old_data) then
        keys = ACADEMIC_KEYS
    elseif XrayParser.isFiction(old_data) then
        keys = FICTION_KEYS
    else
        keys = NONFICTION_KEYS
    end
    for _idx, key in ipairs(keys) do
        if new_data[key] ~= nil then
            if SINGLETON_CATEGORIES[key] then
                old_data[key] = new_data[key]
            elseif APPEND_CATEGORIES[key] then
                if type(new_data[key]) == "table" and #new_data[key] > 0 then
                    old_data[key] = appendCategory(old_data[key] or {}, new_data[key])
                end
            else
                if type(new_data[key]) == "table" then
                    old_data[key] = mergeArrayCategory(old_data[key] or {}, new_data[key], never_set, reader_names)
                end
            end
        end
    end

    return old_data
end

return XrayParser
