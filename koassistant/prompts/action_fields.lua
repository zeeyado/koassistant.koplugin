--[[
The settings of an action, in ONE list (B571), and all that is done with them:
read out of an action into an editor, stored in an action of the reader's own,
stored as the edits of a built-in and laid over it again, handed to a copy.
What is not in the list belongs to the action alone (how its result is saved,
its places in the menus, its handler): no editor changes it, and a copy does
not take it along.

An editor's state is flat, one value per field, nil where the action says
nothing; every table in it is the state's own. In a record and in an action a
field marked `api` stands in `api_params`.

The edits of a built-in hold only what differs from the action as it ships.
"Nothing" over a shipped value cannot be stored as nil: it is the field's own
word (`unset`), else false.

Pure: no KOReader, no settings, no words for the screen.
]]

local ActionFields = {}

local FIELDS = {
    -- What only an action of the reader's own can change
    { id = "text", own = true },
    { id = "description", own = true, words = true },
    { id = "context", own = true },
    { id = "prompt", own = true },
    -- What the model is told beside the prompt
    -- (with a text of the reader's own nothing is stored over a shipped
    -- behavior: the text replaces it; never a word such as "global" for
    -- "none of its own": a behavior file of the reader's may have that name)
    { id = "behavior_variant", unless = "behavior_override" },
    { id = "behavior_override", words = true },
    { id = "domain", unset = "global" },
    { id = "skip_domain", flag = true },
    { id = "skip_background", unset = "domain" },           -- nil = as the domain, true = never, false = always
    { id = "skip_language_instruction", flag = true },
    { id = "include_book_context", flag = true },
    -- Who answers, and how
    { id = "provider" },
    { id = "model" },
    { id = "model_tier", unset = "none" },
    { id = "temperature", api = true },
    { id = "reasoning_config", unset = "global" },
    { id = "extended_thinking" },                           -- the two from before reasoning_config
    { id = "thinking_budget" },
    { id = "enable_web_search", unset = "global" },         -- nil = the chat's, the book's, the global one
    { id = "accept_quick_answer", flag = true },
    -- What of the book and of the reader's data goes along
    { id = "use_book_text", flag = true },
    { id = "use_highlights", flag = true },
    { id = "use_annotations", flag = true },
    { id = "use_reading_progress", flag = true },
    { id = "use_reading_stats", flag = true },
    { id = "use_advanced_stats", flag = true },
    { id = "use_notebook", flag = true },
    { id = "use_library", flag = true },
    -- How the answer is shown
    { id = "translate_view", flag = true },
    { id = "compact_view", flag = true },
    { id = "dictionary_view", flag = true },
    { id = "minimal_buttons", flag = true },
    -- Shown by no editor: they stay in the record, and a copy takes them along
    { id = "skip_spoiler", hidden = true },
    { id = "use_surrounding_context", hidden = true },
    { id = "requires", hidden = true },
    { id = "blocked_hint", hidden = true },
    { id = "max_tokens", api = true, hidden = true },
}
ActionFields.LIST = FIELDS

-- The fields a built-in's stored edits can hold
local EDITS = {}
for _idx, f in ipairs(FIELDS) do
    if not f.own and not f.hidden then EDITS[f.id] = f end
end

local function deep(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = deep(x) end
    return out
end

local function same(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for k, v in pairs(a) do
        if not same(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end

-- A field's value written into a record or an action, where it stands there
local function put(holder, field, value)
    if not field.api then
        holder[field.id] = value
        return
    end
    local api = deep(type(holder.api_params) == "table" and holder.api_params or {})
    api[field.id] = value
    holder.api_params = next(api) ~= nil and api or nil
    holder[field.id] = nil
end

--- An action's temperature: in api_params, or at the top as an action of
--- custom_actions.lua may write it. nil = the global one.
function ActionFields.temperature(action)
    return action.temperature or (type(action.api_params) == "table" and action.api_params.temperature) or nil
end

--- An action's prompt: its text, or the template a built-in names.
function ActionFields.promptText(action)
    if action.prompt then return action.prompt end
    if action.template then
        local ok, Templates = pcall(require, "koassistant.prompts.templates")
        if ok and Templates and Templates.get then return Templates.get(action.template) end
    end
    return nil
end

--- What an editor opens with.
--- @param action table an action as the service holds it, or as it ships
function ActionFields.read(action)
    local state = {}
    for _idx, f in ipairs(FIELDS) do
        if not f.hidden then
            local v
            if f.id == "prompt" then
                v = ActionFields.promptText(action)
            elseif f.id == "temperature" then
                v = ActionFields.temperature(action)
            else
                v = action[f.id]
            end
            if (f.flag and v == false) or (f.words and v == "") then v = nil end
            state[f.id] = deep(v)
        end
    end
    return state
end

--- The record an own action is stored as: `stored` (the record as it is saved
--- now, nil for a new action) with the fields the reader changed in this
--- editor written over it, so that what no editor knows is kept (B575).
--- @param loaded table|nil the state the editor opened with; nil = every field counts
function ActionFields.merge(stored, state, loaded)
    local record = {}
    for k, v in pairs(stored or {}) do record[k] = v end
    for _idx, f in ipairs(FIELDS) do
        if not f.hidden and not (loaded and same(state[f.id], loaded[f.id])) then
            put(record, f, deep(state[f.id]))
        end
    end
    record.enabled = true
    return record
end

--- What a built-in's Save stores: all that differs from the action as it
--- ships, or nil when nothing does (a value equal to the shipped one would
--- stop following releases).
--- @param stored table|nil the edits stored now: a key that is not in the list stays
function ActionFields.edits(state, shipped, stored)
    local base, out = ActionFields.read(shipped), {}
    for k, v in pairs(stored or {}) do
        if not EDITS[k] then out[k] = v end
    end
    for id, f in pairs(EDITS) do
        local now = state[id]
        if not same(now, base[id]) then
            if now ~= nil then
                out[id] = deep(now)
            elseif not (f.unless and state[f.unless] ~= nil) then
                out[id] = f.unset or false
            end
        end
    end
    return next(out) ~= nil and out or nil
end

--- Lays a built-in's stored edits over it, in place.
function ActionFields.applyEdits(action, edits)
    for id, f in pairs(EDITS) do
        local v = edits[id]
        if v ~= nil then
            -- (a switch, and a field with a word of its own, may BE false)
            if v == f.unset or (v == false and not f.flag and not f.unset) then v = nil end
            put(action, f, deep(v))
        end
    end
end

--- The record of a copy: the fields as the action has them.
function ActionFields.copy(action)
    local record = {}
    local api = type(action.api_params) == "table" and action.api_params or {}
    for _idx, f in ipairs(FIELDS) do
        local v
        if f.id == "prompt" then
            v = ActionFields.promptText(action) or ""
        elseif f.id == "temperature" then
            v = ActionFields.temperature(action)
        elseif f.api then
            v = api[f.id]
        else
            v = action[f.id]
        end
        put(record, f, deep(v))
    end
    record.context = record.context or "highlight"
    return record
end

return ActionFields
