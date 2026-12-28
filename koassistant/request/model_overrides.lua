-- Model Overrides — the non-curated layers of capability resolution (agenda item 19).
--
-- Two data layers, both lazy-loaded on first use:
--   USER    <plugin_dir>/custom_models.lua — hand-written grants/denies, reasoning
--           profiles, param constraints, output caps, tier placements (see
--           custom_models.lua.sample). Highest precedence at every
--           koassistant/request/model_constraints.lua chokepoint and in ModelLists.getModelForTier.
--   DERIVED <settings_dir>/koassistant_model_caps.lua — machine-owned cache of
--           provider-reported metadata, per exact model id: `params` (the wire
--           parameters Ollama reports, and those Test Model recorded before
--           v0.27; consulted AFTER the curated lists), `max_output` (learned from
--           a refusal, on the day `max_output_at`), `learned`
--           (what a refusal of a setting taught: ModelOverrides.learned), `stated`
--           (what the provider's own model list states, koassistant/request/
--           model_facts.lua) and `tested` (what Test Model found out by trying,
--           koassistant/api/provider_probe.lua). The last two are used for a model
--           the plugin has not tried, BEFORE any guess from its name:
--           ModelConstraints.statedFacts.
--
-- This module is pure-loadable: no top-level KOReader requires (unit tests run it
-- under plain lua). File IO happens inside pcall on first access; when the KOReader
-- environment is absent everything degrades to "no data".
--
-- prefixMatch is duplicated from koassistant/request/model_constraints.lua (4 lines) so the require
-- direction stays one-way: model_constraints → here, never back.

local ModelOverrides = {}

-- Test seams: inject layers directly (also skips file loading).
ModelOverrides._user = nil     -- parsed custom_models.lua content
ModelOverrides._derived = nil  -- parsed koassistant_model_caps.lua content

-- GUI tier placements (tier GUI, docs/tier_gui_plan.md): the contents of
-- features.tier_overrides, pushed by main.lua's updateConfigFromSettings on
-- every request path — this module stays pure-loadable and never reads
-- settings itself. Precedence inside tierOverride: GUI > custom_models.lua.
ModelOverrides._gui_tiers = nil

function ModelOverrides.setGuiTiers(tbl)
    ModelOverrides._gui_tiers = type(tbl) == "table" and tbl or nil
end

-- Global tier pins (tier GUI phase 2): features.global_tier_models — tier →
-- {provider, model}. A usable pin re-points a tier-invoking request at that
-- provider+model regardless of the active provider; same push contract as
-- _gui_tiers. The key checker is a main.lua closure (isProviderConfigured, so
-- GUI-entered keys count); nil checker (tests / not yet pushed) treats pins as
-- usable. Consulted per walk step by ModelLists.resolveTierTarget.
ModelOverrides._global_tier_pins = nil
ModelOverrides._key_checker = nil

function ModelOverrides.setGlobalTierPins(tbl)
    ModelOverrides._global_tier_pins = type(tbl) == "table" and tbl or nil
end

function ModelOverrides.setKeyChecker(fn)
    ModelOverrides._key_checker = type(fn) == "function" and fn or nil
end

-- Reads what a provider's list states about one model and keeps it, in the
-- background (AskGPT:readStatedFacts, pushed by main.lua like the key checker:
-- the addresses and the keys are its business).
ModelOverrides._facts_reader = nil

function ModelOverrides.setFactsReader(fn)
    ModelOverrides._facts_reader = type(fn) == "function" and fn or nil
end

-- The models asked about in this app run: "<provider>\n<model>" -> true
ModelOverrides._facts_asked = {}

--- A model has just answered well: where nothing is known about it yet, what
--- its provider's list states is read now (B892), so that somebody who chose
--- their provider long ago, and never picks its model again, gets it too.
--- Asks once per model and app run at most, and shows nothing.
--- @param provider string|nil
--- @param model string|nil  the exact id the request went out under
function ModelOverrides.factsWanted(provider, model)
    if not ModelOverrides._facts_reader or type(provider) ~= "string"
            or type(model) ~= "string" or model == "" then
        return
    end
    local key = provider .. "\n" .. model
    if ModelOverrides._facts_asked[key] or ModelOverrides.stated(provider, model) then return end
    ModelOverrides._facts_asked[key] = true
    ModelOverrides._facts_reader(provider, model)
end

--- Usable global pin for a tier: shape-checked, then key-checked. A pin whose
--- provider has no usable key is invisible (the ladder applies) — a tier hint
--- must never fail a request over a revoked key.
--- @return string|nil provider, string|nil model
function ModelOverrides.globalTierPin(tier)
    local pins = ModelOverrides._global_tier_pins
    local p = type(pins) == "table" and pins[tier] or nil
    if type(p) ~= "table" then return nil end
    if type(p.provider) ~= "string" or p.provider == "" then return nil end
    if type(p.model) ~= "string" or p.model == "" then return nil end
    if ModelOverrides._key_checker and not ModelOverrides._key_checker(p.provider) then
        return nil
    end
    return p.provider, p.model
end

local function prefixMatch(model, pattern)
    if not model or not pattern then return false end
    -- every pattern character escaped: a "." in "gpt-5.6" used to match any character (B478)
    return model == pattern or model:match("^" .. pattern:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")) ~= nil
end

local function pluginDir()
    return require("koassistant.core.paths").ROOT
end

local function settingsCapsPath()
    local ok, DataStorage = pcall(require, "datastorage")
    if not ok then return nil end
    return DataStorage:getSettingsDir() .. "/koassistant_model_caps.lua"
end

local function loadLuaFile(path)
    if not path then return nil end
    local f = io.open(path, "r")
    if not f then return nil end
    f:close()
    local ok, data = pcall(dofile, path)
    if ok and type(data) == "table" then return data end
    return nil
end

local function ensureUser()
    if ModelOverrides._user == nil then
        ModelOverrides._user = loadLuaFile(pluginDir() .. "custom_models.lua") or false
    end
    return ModelOverrides._user or nil
end

local function ensureDerived()
    if ModelOverrides._derived == nil then
        ModelOverrides._derived = loadLuaFile(settingsCapsPath()) or false
    end
    return ModelOverrides._derived or nil
end

--- User capability grant/deny for a provider/model. Longest matching prefix wins;
--- "" matches every model of the provider (lowest priority).
--- @return boolean|nil true=grant, false=deny, nil=no opinion
function ModelOverrides.capabilityOverride(provider, model, capability)
    local user = ensureUser()
    local map = user and user.capabilities and user.capabilities[provider]
    map = map and map[capability]
    if type(map) ~= "table" then return nil end
    local best, best_len
    for prefix, granted in pairs(map) do
        if type(prefix) == "string" and prefixMatch(model, prefix) then
            if not best_len or #prefix > best_len then
                best, best_len = granted, #prefix
            end
        end
    end
    if best == nil then return nil end
    return best and true or false
end

--- custom_models.lua tier placement only (item 18b) — the layer BELOW the GUI.
--- Exposed separately because the tier GUI's "Default (X)" row needs the
--- resolution a cleared override falls back to.
--- @return string|nil model id, nil = no opinion
function ModelOverrides.userTierOverride(provider, tier)
    local user = ensureUser()
    local map = user and user.tiers and user.tiers[provider]
    local model = type(map) == "table" and map[tier] or nil
    if type(model) == "string" and model ~= "" then return model end
    return nil
end

--- User tier placement: GUI (features.tier_overrides) first, then
--- custom_models.lua (item 18b). Exact keys, no prefix matching — a tier names
--- one concrete model. This is also how custom providers (id "custom_<slug>")
--- get tiers at all.
--- @return string|nil model id, nil = no opinion (curated _tiers applies)
function ModelOverrides.tierOverride(provider, tier)
    local gmap = ModelOverrides._gui_tiers and ModelOverrides._gui_tiers[provider]
    local gmodel = type(gmap) == "table" and gmap[tier] or nil
    if type(gmodel) == "string" and gmodel ~= "" then return gmodel end
    return ModelOverrides.userTierOverride(provider, tier)
end

--- First user reasoning profile matching the model (array order = user's order).
--- @return table|nil profile (builtin shape, optionally + `wire` for custom providers)
function ModelOverrides.findProfile(provider, model)
    local user = ensureUser()
    local list = user and user.reasoning_profiles and user.reasoning_profiles[provider]
    if type(list) ~= "table" then return nil end
    for _idx, p in ipairs(list) do
        if type(p) == "table" and p.match and prefixMatch(model, p.match) then
            return p
        end
    end
    return nil
end

--- User param constraints for a provider/model (like ModelConstraints[provider]
--- entries: { temperature = 1.0, ... }). Longest matching prefix wins.
--- @return table|nil
function ModelOverrides.constraintsFor(provider, model)
    local user = ensureUser()
    local map = user and user.constraints and user.constraints[provider]
    if type(map) ~= "table" then return nil end
    local best, best_len
    for prefix, values in pairs(map) do
        if type(prefix) == "string" and type(values) == "table"
                and prefixMatch(model, prefix) then
            if not best_len or #prefix > best_len then
                best, best_len = values, #prefix
            end
        end
    end
    return best
end

--- User output-token ceiling for a provider/model. Longest matching prefix wins.
--- @return number|nil
function ModelOverrides.maxOutputTokens(provider, model)
    local user = ensureUser()
    local map = user and user.max_output_tokens and user.max_output_tokens[provider]
    if type(map) ~= "table" then return nil end
    local best, best_len
    for prefix, cap in pairs(map) do
        if type(prefix) == "string" and type(cap) == "number"
                and prefixMatch(model, prefix) then
            if not best_len or #prefix > best_len then
                best, best_len = cap, #prefix
            end
        end
    end
    return best
end

--- Derived (provider-reported) support for a wire parameter, e.g. "tools",
--- "reasoning". Exact model id only — derived data is never prefix-matched.
--- @return boolean|nil true/false when metadata exists for the model, nil when not
function ModelOverrides.derivedParam(provider, model, param)
    local derived = ensureDerived()
    local entry = derived and derived[provider] and derived[provider][model]
    -- an entry written by the max_tokens self-heal alone (fetched = 0) holds
    -- no opinion on the wire params: its empty params read as "none
    -- supported" and took the catch-all profile away (the sweep of
    -- 2026-11-06; files already written heal the same way)
    if not entry or (entry.fetched or 0) == 0 or type(entry.params) ~= "table" then return nil end
    return entry.params[param] == true
end

--- Learned/derived max-output ceiling for a model, or nil. Written by the
--- max_tokens self-heal (a provider 400 stating its real limit) — empirical
--- ground truth, consulted between the user layer and the curated table.
--- Exact model id only — derived data is never prefix-matched.
--- @return number|nil
function ModelOverrides.derivedMaxOutput(provider, model)
    local derived = ensureDerived()
    local entry = derived and derived[provider] and derived[provider][model]
    local n = entry and entry.max_output
    return type(n) == "number" and n or nil
end

--- When the longest answer above was learned, and when an Ollama server was last asked
--- what its model can do (nil: never, or before the day was kept).
--- @return number|nil learned_at, number|nil fetched_at
function ModelOverrides.derivedDays(provider, model)
    local derived = ensureDerived()
    local entry = derived and derived[provider] and derived[provider][model]
    if type(entry) ~= "table" then return nil end
    return entry.max_output_at, (entry.fetched or 0) > 0 and entry.fetched or nil
end

--- What the provider's own model list states for this exact id (B953), as
--- ModelFacts read it, plus `at` (when it was read). Exact model id only.
--- Whether it applies is ModelConstraints.statedFacts' question (a model the
--- plugin lists itself keeps its own rows).
--- @return table|nil
function ModelOverrides.stated(provider, model)
    local derived = ensureDerived()
    local entry = derived and derived[provider] and derived[provider][model]
    local stated = type(entry) == "table" and entry.stated or nil
    return type(stated) == "table" and stated or nil
end

-- The fields of a `stated` record and their kinds: the serializer writes these
-- and nothing else (a new fact of ModelFacts is added here and in the test).
local STATED_FIELDS = {
    { "at", "number" }, { "reasoning", "boolean" }, { "can_disable", "boolean" },
    { "off", "string" }, { "default_on", "boolean" }, { "efforts", "list" },
    { "open_efforts", "boolean" },
    { "default_effort", "string" }, { "tools", "boolean" }, { "forced_tool", "boolean" },
    { "temperature", "boolean" }, { "max_output", "number" }, { "context", "number" },
    { "retires", "string" }, { "pictures", "boolean" },
}

-- The fields of a `tested` record: the same ones, found by trying, and those
-- that only a trial can tell.
--   wire         how a request says to reason or not (api/openai_compatible.lua)
--   token_field  the name the length of the answer has here, where it is not max_tokens
--   tools_end_thinking  true: tools are taken only while it does not reason
--   thinking_back  true: the turn that asked for a tool is refused without the
--                thinking it came with
--   tools_streamed  false: it asks for a tool in a whole answer alone; in a stream
--                nothing that can be read says so
--   days         when each field older than the newest finding (`at`) was found
--                (ModelOverrides.dayOf reads both)
local TESTED_FIELDS = {
    { "days", "days" }, { "wire", "string" }, { "token_field", "string" },
    { "tools_end_thinking", "boolean" }, { "thinking_back", "boolean" }, { "tools_streamed", "boolean" },
}
for _idx, field in ipairs(STATED_FIELDS) do TESTED_FIELDS[#TESTED_FIELDS + 1] = field end

-- What is said about reasoning is one thing: levels or an "off" of one source
-- never go with the way to ask of another
local REASONING_FIELDS = {
    "reasoning", "can_disable", "off", "default_on", "efforts", "open_efforts", "default_effort", "wire",
}

--- What was found out about a model later, laid over what was known: a new table.
--- @param known table|nil, later table|nil  records of these fields
--- @return table
function ModelOverrides.layOver(known, later)
    local out = {}
    for name, value in pairs(known or {}) do out[name] = value end
    if later and later.reasoning ~= nil then
        for _idx, name in ipairs(REASONING_FIELDS) do out[name] = nil end
    end
    for name, value in pairs(later or {}) do out[name] = value end
    return out
end

-- What this device learned from a provider's own refusals of a setting, for
-- one exact id (B953): each field is one lesson, and lessons add up.
--   can_disable = false      an explicit "reasoning off" was refused
--   reasoning_param = false  the reasoning parameter itself was refused
--   efforts                  the levels a refusal named as the ones it takes
--   no_efforts               levels refused with no such list
--   forced_tool = false      a forced tool call was refused
--   temperature = false      a temperature was refused
--   tools = false            tools were refused: no Text Search
--   pictures = false         a picture was refused; true = the reader said to
--                            send it pictures all the same
--   thinking_count = false   a running count of the thinking was refused (Anthropic's beta)
--   thinking_back = true     the turn that asked for a lookup was refused without
--                            the thinking it came with: it goes back with it
--   context                  the window a refused length named: the text and the answer
--                            together have to fit in it (tokens)
--   context_now = true       ...at a server the reader runs, where the window is a
--                            setting of theirs: it holds until KOReader closes, and
--                            neither of the two is written
--   at                       when the newest lesson was learned
--   days                     when the older ones were (ModelOverrides.dayOf)
local LEARNED_FIELDS = {
    { "at", "number" }, { "days", "days" }, { "can_disable", "boolean" }, { "reasoning_param", "boolean" },
    { "efforts", "list" }, { "no_efforts", "list" }, { "forced_tool", "boolean" },
    { "temperature", "boolean" }, { "pictures", "boolean" }, { "thinking_count", "boolean" },
    { "tools", "boolean" }, { "thinking_back", "boolean" }, { "context", "number" },
}

-- What of the lessons outlives this run of the app
local function lasting(learned)
    if type(learned) ~= "table" or not learned.context_now then return learned end
    local out, any = {}, false
    for name, value in pairs(learned) do
        if name ~= "context" and name ~= "context_now" then
            out[name] = value
            any = any or (name ~= "at" and name ~= "days")
        end
    end
    return any and out or nil
end

-- The days of what stays in a record from before while `found` is written into it:
-- its `at` is then the day of the new findings alone
local function olderDays(before, record, found)
    local days
    for name in pairs(before or {}) do
        if name ~= "at" and name ~= "days" and record[name] ~= nil and found[name] == nil then
            days = days or {}
            days[name] = ModelOverrides.dayOf(before, name)
        end
    end
    return days
end

--- When a field of a `tested` or `learned` record was found out.
--- @return number|nil  os.time()
function ModelOverrides.dayOf(record, name)
    if type(record) ~= "table" or record[name] == nil then return nil end
    return type(record.days) == "table" and record.days[name] or record.at
end

-- One record of an entry as text: ` <key> = { ... },`, or "" when it holds
-- nothing its field list names.
local function serializeRecord(key, record, fields)
    if type(record) ~= "table" then return "" end
    local parts = {}
    for _idx, field in ipairs(fields) do
        local name, kind = field[1], field[2]
        local v = record[name]
        if kind == "list" then
            if type(v) == "table" then
                local items = {}
                for _i, item in ipairs(v) do
                    if type(item) == "string" then items[#items + 1] = string.format("%q", item) end
                end
                parts[#parts + 1] = string.format("%s = { %s }", name, table.concat(items, ", "))
            end
        elseif kind == "days" then
            local items = {}
            for _i, other in ipairs(type(v) == "table" and fields or {}) do
                if type(v[other[1]]) == "number" and record[other[1]] ~= nil then
                    items[#items + 1] = string.format("%s = %d", other[1], math.floor(v[other[1]]))
                end
            end
            if #items > 0 then parts[#parts + 1] = "days = { " .. table.concat(items, ", ") .. " }" end
        elseif type(v) == kind then
            if kind == "number" then
                parts[#parts + 1] = string.format("%s = %d", name, math.floor(v))
            elseif kind == "boolean" then
                parts[#parts + 1] = string.format("%s = %s", name, tostring(v))
            else
                parts[#parts + 1] = string.format("%s = %q", name, v)
            end
        end
    end
    if #parts == 0 then return "" end
    return string.format(" %s = { %s },", key, table.concat(parts, ", "))
end

-- Flat serializer for the derived cache (shape: provider -> model ->
-- {fetched, params, max_output, stated, tested, learned}). ⚠ Manual field-by-field, same
-- convention as ActionCache: a new entry field must ALSO be written here or it
-- silently vanishes on the next load.
local function serializeDerived(data)
    local out = { "-- Auto-generated by KOAssistant (provider model metadata cache).",
                  "-- Safe to delete; re-fetched via the custom-models menu (learned",
                  "-- output ceilings are re-learned on the next max_tokens rejection).",
                  "return {", string.format("    version = %d,", data.version or 1) }
    for provider, models in pairs(data) do
        if type(models) == "table" and provider ~= "version" then
            out[#out + 1] = string.format("    [%q] = {", provider)
            for model, entry in pairs(models) do
                local params = {}
                for p, v in pairs(entry.params or {}) do
                    if v == true then params[#params + 1] = string.format("[%q]=true", p) end
                end
                table.sort(params)
                local max_output = type(entry.max_output) == "number"
                    and string.format(" max_output = %d,", entry.max_output)
                        .. (type(entry.max_output_at) == "number"
                            and string.format(" max_output_at = %d,", entry.max_output_at) or "") or ""
                out[#out + 1] = string.format("        [%q] = { fetched = %d,%s%s%s%s params = { %s } },",
                    model, entry.fetched or 0, max_output,
                    serializeRecord("stated", entry.stated, STATED_FIELDS),
                    serializeRecord("tested", entry.tested, TESTED_FIELDS),
                    serializeRecord("learned", lasting(entry.learned), LEARNED_FIELDS),
                    table.concat(params, ", "))
            end
            out[#out + 1] = "    },"
        end
    end
    out[#out + 1] = "}"
    return table.concat(out, "\n")
end

local function persistDerived(derived)
    ModelOverrides._derived = derived
    local path = settingsCapsPath()
    if not path then return false end
    local f = io.open(path, "w")
    if not f then return false end
    f:write(serializeDerived(derived))
    f:close()
    return true
end

--- Record fetched metadata for a model and persist the cache. MERGES into an
--- existing entry: a params refetch must not drop a learned max_output or what
--- the provider's list states.
--- @param provider string e.g. "openrouter"
--- @param model string exact model id
--- @param params table set-table of supported wire params ({ tools = true, ... })
--- @return boolean persisted
function ModelOverrides.recordDerived(provider, model, params)
    local derived = ensureDerived() or { version = 1 }
    derived[provider] = derived[provider] or {}
    local prev = derived[provider][model]
    derived[provider][model] = {
        fetched = os.time(),
        params = params or {},
        max_output = prev and prev.max_output or nil,
        max_output_at = prev and prev.max_output_at or nil,
        stated = prev and prev.stated or nil,
        tested = prev and prev.tested or nil,
        learned = prev and prev.learned or nil,
    }
    return persistDerived(derived)
end

--- Record what a provider's own model list states, for one model or several,
--- and persist once. Each record replaces the model's earlier one whole (a
--- fact the list no longer states is gone) and keeps the entry's other fields.
--- @param provider string
--- @param facts_by_model table  exact model id -> facts (ModelFacts' shape)
--- @return boolean persisted (false too when nothing was given)
function ModelOverrides.recordStated(provider, facts_by_model)
    if type(provider) ~= "string" or type(facts_by_model) ~= "table" then return false end
    local derived = ensureDerived() or { version = 1 }
    local models = derived[provider] or {}
    local now, any = os.time(), false
    for model, facts in pairs(facts_by_model) do
        if type(model) == "string" and model ~= "" and type(facts) == "table" then
            local record = {}
            for name, value in pairs(facts) do record[name] = value end
            record.at = now
            local entry = models[model] or { fetched = 0, params = {} }
            entry.stated = record
            models[model] = entry
            any = true
        end
    end
    if not any then return false end
    derived[provider] = models
    return persistDerived(derived)
end

--- What Test Model found out about this exact id by trying (the fields:
--- TESTED_FIELDS above), or nil. Whether it applies: ModelConstraints.statedFacts.
--- @return table|nil
function ModelOverrides.tested(provider, model)
    local derived = ensureDerived()
    local entry = derived and derived[provider] and derived[provider][model]
    local tested = type(entry) == "table" and entry.tested or nil
    return type(tested) == "table" and tested or nil
end

-- A record of lessons without some of them, or nil where none is left
local function without(learned, names)
    local kept, any = {}, false
    for name, value in pairs(learned) do kept[name] = value end
    for _idx, name in ipairs(names) do
        kept[name] = nil
        if name == "context" then kept.context_now = nil end
    end
    for name in pairs(kept) do any = any or (name ~= "at" and name ~= "days" and name ~= "context_now") end
    return any and kept or nil
end

--- Keep what a test found out about a model, and persist. What this one could
--- not tell (a busy server) stays as an earlier test found it. The lessons it
--- tried again go: a refusal after the test teaches anew. The reader's own word
--- that a model is to be sent pictures stays.
--- @param provider string
--- @param model string  exact model id
--- @param found table  fields of TESTED_FIELDS (never `at`), and `levels_untold` = true where
---   its levels were asked for and the server did not answer
--- @return boolean persisted
function ModelOverrides.recordTested(provider, model, found)
    if type(provider) ~= "string" or type(model) ~= "string" or model == ""
            or type(found) ~= "table" or next(found) == nil then
        return false
    end
    local derived = ensureDerived() or { version = 1 }
    derived[provider] = derived[provider] or {}
    local entry = derived[provider][model] or { fetched = 0, params = {} }
    local before = entry.tested
    -- Reasoning is one finding (layOver), but where this test saw the model reason as the one
    -- before did, that one's levels and its way to stop it still hold if this one got no answer
    local kept = {}
    if before and before.reasoning and found.reasoning and before.default_on == found.default_on then
        if found.levels_untold then kept.efforts = before.efforts end
        if found.can_disable == nil then kept.can_disable, kept.wire = before.can_disable, before.wire end
    end
    local told = {}
    for name, value in pairs(found) do
        if name ~= "levels_untold" and kept[name] == nil then told[name] = value end
    end
    entry.tested = ModelOverrides.layOver(before, told)
    for name, value in pairs(kept) do entry.tested[name] = value end
    entry.tested.at, entry.tested.days = os.time(), olderDays(before, entry.tested, told)
    if found.max_output then entry.max_output, entry.max_output_at = nil, nil end
    if type(entry.learned) == "table" then
        local gone = {}
        if found.reasoning ~= nil then
            gone = { "can_disable", "reasoning_param", "efforts", "no_efforts" }
        end
        for _idx, name in ipairs({ "tools", "forced_tool", "temperature", "thinking_back", "context" }) do
            if found[name] ~= nil then gone[#gone + 1] = name end
        end
        if found.pictures ~= nil and entry.learned.pictures == false then gone[#gone + 1] = "pictures" end
        entry.learned = without(entry.learned, gone)
    end
    derived[provider][model] = entry
    return persistDerived(derived)
end

--- Runs `fn` as if nothing had been found out about this model yet (its list, a
--- test, a refusal); the reader's own custom_models.lua still counts. Test
--- Model builds its requests in here, so that it sends what it means to try.
--- @param layer string|nil  "user", "learned", "tested" or "stated": as if this one
---   alone had nothing to say (what would count without it: model_about.lua)
--- @return any what fn returns (its first value)
function ModelOverrides.withoutFound(provider, model, fn, layer)
    local user, derived = ensureUser(), ensureDerived()
    local models = derived and derived[provider]
    local entry = type(models) == "table" and models[model] or nil
    if layer == "user" then
        ModelOverrides._user = false
    elseif entry then
        local rest
        if layer then
            rest = {}
            for name, value in pairs(entry) do rest[name] = value end
            rest[layer] = nil
            if layer == "learned" then rest.max_output = nil end
        end
        models[model] = rest
    end
    local ok, result = pcall(fn)
    ModelOverrides._user = user or false
    if entry then models[model] = entry end
    if not ok then error(result, 0) end
    return result
end

--- What this device learned from the provider's refusals of a setting, for
--- this exact id (B953; the fields: LEARNED_FIELDS above). It counts for every
--- model, the plugin's listed ones included (a provider changes a model's rules
--- after a release), and only the reader's own custom_models.lua comes before it.
--- @return table|nil
function ModelOverrides.learned(provider, model)
    local derived = ensureDerived()
    local entry = derived and derived[provider] and derived[provider][model]
    local learned = type(entry) == "table" and entry.learned or nil
    return type(learned) == "table" and learned or nil
end

--- Add one lesson (or several) to what was learned about a model, and persist.
--- A boolean replaces the earlier one, `efforts` replaces the earlier list (the
--- newest refusal's is the provider's word), `no_efforts` adds its names.
--- The lesson holds in this session even where the file cannot be written.
--- @param provider string
--- @param model string  exact model id
--- @param lesson table  fields of LEARNED_FIELDS (never `at`)
--- @return boolean recorded
function ModelOverrides.recordLearned(provider, model, lesson)
    if type(provider) ~= "string" or type(model) ~= "string" or model == ""
            or type(lesson) ~= "table" or next(lesson) == nil then
        return false
    end
    local derived = ensureDerived() or { version = 1 }
    derived[provider] = derived[provider] or {}
    local entry = derived[provider][model] or { fetched = 0, params = {} }
    local record = {}
    for name, value in pairs(type(entry.learned) == "table" and entry.learned or {}) do
        record[name] = value
    end
    for name, value in pairs(lesson) do
        if name == "no_efforts" and type(value) == "table" then
            local names, seen = {}, {}
            for _idx, list in ipairs({ record.no_efforts or {}, value }) do
                for _i, level in ipairs(list) do
                    if type(level) == "string" and not seen[level] then
                        seen[level] = true
                        names[#names + 1] = level
                    end
                end
            end
            record.no_efforts = names
        elseif name ~= "at" then
            record[name] = value
        end
    end
    record.at, record.days = os.time(), olderDays(entry.learned, record, lesson)
    entry.learned = record
    derived[provider][model] = entry
    persistDerived(derived)
    return true
end

--- An answer came whose text and length together are longer than the window a refusal
--- had named: the model has a larger one by now, and that lesson goes.
--- @param tokens number|nil  what the provider counted for both
--- @return boolean forgotten
function ModelOverrides.outgrewWindow(provider, model, tokens)
    local learned = ModelOverrides.learned(provider, model)
    if not (learned and type(learned.context) == "number" and type(tokens) == "number"
            and tokens > learned.context) then
        return false
    end
    local derived = ensureDerived()
    derived[provider][model].learned = without(learned, { "context" })
    persistDerived(derived)
    return true
end

--- Every model of this provider that a refusal taught something about, in the
--- order of their ids: { { model = <exact id>, learned = <its record> }, ... }
--- (empty when there is none).
function ModelOverrides.learnedModels(provider)
    local derived = ensureDerived()
    local entries = derived and derived[provider]
    local list = {}
    if type(entries) ~= "table" then return list end
    for model, entry in pairs(entries) do
        if type(entry) == "table" and type(entry.learned) == "table" then
            list[#list + 1] = { model = model, learned = entry.learned }
        end
    end
    table.sort(list, function(a, b) return tostring(a.model) < tostring(b.model) end)
    return list
end

--- Forget what was learned about a provider's models (a fresh start: the next
--- refusal teaches again). @param models table|nil  array of exact model ids;
--- nil = every model of the provider
--- @return number how many had something to forget
function ModelOverrides.forgetLearned(provider, models)
    local derived = ensureDerived()
    local entries = derived and derived[provider]
    if type(entries) ~= "table" then return 0 end
    if models == nil then
        models = {}
        for model in pairs(entries) do models[#models + 1] = model end
    end
    if type(models) ~= "table" then return 0 end
    local n = 0
    for _idx, model in ipairs(models) do
        if type(entries[model]) == "table" and entries[model].learned ~= nil then
            entries[model].learned = nil
            n = n + 1
        end
    end
    if n > 0 then persistDerived(derived) end
    return n
end

--- Record a max-output ceiling learned from a provider rejection, preserving
--- any fetched params. @return boolean persisted
function ModelOverrides.recordDerivedMaxOutput(provider, model, max_output)
    if type(max_output) ~= "number" then return false end
    local derived = ensureDerived() or { version = 1 }
    derived[provider] = derived[provider] or {}
    local entry = derived[provider][model] or { fetched = 0, params = {} }
    entry.max_output, entry.max_output_at = max_output, os.time()
    derived[provider][model] = entry
    return persistDerived(derived)
end

--- Test seams / reload hooks. nil re-arms lazy file loading; false = "loaded,
--- nothing there" (same sentinel the lazy loader stores for a missing file).
function ModelOverrides._setUserForTests(tbl)
    ModelOverrides._user = tbl
end
function ModelOverrides._setDerivedForTests(tbl)
    ModelOverrides._derived = tbl
end

return ModelOverrides
