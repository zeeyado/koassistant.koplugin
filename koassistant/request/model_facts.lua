--[[--
What a provider's own model list states about one model (B953).

A provider that lists its models often says, per model, what the plugin would
otherwise guess from the model's name: whether reasoning can be turned off, the
effort levels, whether tools are taken, the longest answer. One reader per list
format turns one model's entry into the same few facts whatever the provider.
The facts are kept per exact model id (ModelOverrides.recordStated) and used
for a model the plugin does not list itself (ModelConstraints.statedFacts):
after the reader's own custom_models.lua and the plugin's own rows, before any
guess from the name's start.

A reader states only what its list states. A field the list leaves out stays
nil ("nothing said"), which is never a "no".

Facts (every field optional):
  reasoning       true: the model reasons and a request can say how;
                  false: it has no reasoning
  can_disable     whether reasoning can be turned off
  off             the thinking mode that stands for off where the usual one is
                  refused (Anthropic: "between_tools")
  default_on      whether it reasons with nothing sent
  efforts         its effort levels, lowest first, the names the plugin knows
  default_effort  the level used when reasoning is on and none is named
  tools           whether it takes tool declarations
  forced_tool     whether a forced tool call is accepted
  temperature     whether a temperature is taken
  pictures        whether it reads a picture in a message
  max_output      the longest answer, in tokens
  context         the input window, in tokens
  retires         the day the provider stops serving it ("YYYY-MM-DD")

Pure: no KOReader requires, no network, no file.

@module model_facts
]]

local ModelFacts = {}

-- The effort levels the plugin knows, lowest first: the order every reasoning
-- profile lists its levels in. A level outside it is never offered or sent.
ModelFacts.EFFORT_ORDER = { "minimal", "low", "medium", "high", "xhigh", "max" }

local EFFORT_RANK = {}
for rank, name in ipairs(ModelFacts.EFFORT_ORDER) do EFFORT_RANK[name] = rank end

-- KOReader's JSON decoder gives `null` as a function, so every level is
-- type-checked: a table or nothing, a whole positive number or nothing.
local function tbl(v)
    return type(v) == "table" and v or nil
end

local function count(v)
    if type(v) == "number" and v > 0 and v == math.floor(v) then return v end
    return nil
end

local function day(v)
    return type(v) == "string" and v:match("^%d%d%d%d%-%d%d%-%d%d") or nil
end

-- t[key].supported as true, false or nil
local function supported(t, key)
    local v = tbl(t) and tbl(t[key])
    if not v or type(v.supported) ~= "boolean" then return nil end
    return v.supported
end

--- A list of level names as the plugin orders them.
--- @param list any  the provider's list of levels (any order, may hold "none")
--- @return table|nil levels  the known names among them, lowest first; nil when none
--- @return boolean has_none  whether "none" was among them
function ModelFacts.sortEfforts(list)
    if type(list) ~= "table" then return nil, false end
    local seen, has_none = {}, false
    for _idx, name in ipairs(list) do
        if name == "none" then
            has_none = true
        elseif type(name) == "string" and EFFORT_RANK[name] then
            seen[name] = true
        end
    end
    local levels = {}
    for _idx, name in ipairs(ModelFacts.EFFORT_ORDER) do
        if seen[name] then levels[#levels + 1] = name end
    end
    if #levels == 0 then return nil, has_none end
    return levels, has_none
end

local function knownEffort(v)
    return type(v) == "string" and EFFORT_RANK[v] and v or nil
end

-- Whether a list of input kinds names pictures ("image", "image/png"); nil
-- where there is no such list
local function takesPictures(kinds)
    if type(kinds) ~= "table" or #kinds == 0 then return nil end
    for _idx, kind in ipairs(kinds) do
        if type(kind) == "string" and kind:match("^image") then return true end
    end
    return false
end

local READERS = {}

-- Anthropic, GET /v1/models and /v1/models/{id}: `capabilities.thinking.types`
-- names each thinking mode with `supported`, `capabilities.effort` each level.
-- Only a model that takes adaptive thinking is read for its reasoning: the
-- older budget mode is another request shape, which the plugin's own rows
-- cover for the models that still have it.
function READERS.anthropic(entry)
    local facts = {
        max_output = count(entry.max_tokens),
        context = count(entry.max_input_tokens),
        retires = day(entry.retires_at),
    }
    local caps = tbl(entry.capabilities)
    facts.pictures = supported(caps, "image_input")
    local thinking = caps and tbl(caps.thinking)
    if not thinking then return facts end
    if thinking.supported == false then
        facts.reasoning = false
        return facts
    end
    local types = tbl(thinking.types)
    if supported(types, "adaptive") ~= true then return facts end
    facts.reasoning = true
    if supported(types, "disabled") == true then
        facts.can_disable = true
    elseif supported(types, "between_tools") == true then
        -- Sonnet 5.5: "disabled" is refused, this mode is its off
        facts.can_disable = true
        facts.off = "between_tools"
    elseif supported(types, "disabled") == false then
        facts.can_disable = false
    end
    local effort = tbl(caps.effort)
    if effort and effort.supported == true then
        local levels = {}
        for _idx, name in ipairs(ModelFacts.EFFORT_ORDER) do
            if supported(effort, name) == true then levels[#levels + 1] = name end
        end
        if #levels > 0 then facts.efforts = levels end
    end
    return facts
end

-- OpenRouter, GET /api/v1/models and /api/v1/model/{author}/{slug}:
-- `supported_parameters` (the union over the model's endpoints) and, for a
-- model that reasons, `reasoning`: `mandatory` (true = it cannot be turned off
-- and effort "none" is refused), `supported_efforts` (null = no limit, so no
-- levels are read from it), `default_effort` (the level used when reasoning is
-- on and none is named), `default_enabled`. A model with no `reasoning` object
-- that still names the parameter is a router: it reasons, and nothing more is
-- said. `tool_choice` among the parameters says nothing about a forced call
-- (it is named for models that refuse one).
function READERS.openrouter(entry)
    local facts = {}
    local params = tbl(entry.supported_parameters)
    local has
    if params then
        has = {}
        for _idx, name in ipairs(params) do
            if type(name) == "string" then has[name] = true end
        end
        facts.tools = has.tools == true
        facts.temperature = has.temperature == true
    end
    local reasoning = tbl(entry.reasoning)
    if reasoning then
        facts.reasoning = true
        if type(reasoning.mandatory) == "boolean" then
            facts.can_disable = not reasoning.mandatory
        end
        if type(reasoning.default_enabled) == "boolean" then
            facts.default_on = reasoning.default_enabled
        end
        local levels, has_none = ModelFacts.sortEfforts(reasoning.supported_efforts)
        facts.efforts = levels
        if facts.can_disable == nil and has_none then facts.can_disable = true end
        facts.default_effort = knownEffort(reasoning.default_effort)
    elseif has then
        facts.reasoning = has.reasoning == true
    end
    local architecture = tbl(entry.architecture)
    facts.pictures = architecture and takesPictures(architecture.input_modalities)
    local top = tbl(entry.top_provider)
    facts.max_output = top and count(top.max_completion_tokens) or nil
    facts.context = count(entry.context_length)
    facts.retires = day(entry.expiration_date)
    return facts
end

-- OpenCode Zen and Go, GET /zen/v1/models and /zen/go/v1/models (no address
-- for one model): `capabilities.reasoning` has `toggle` only where the model
-- can be turned off, and "none" among `effort` says the same; a model with
-- neither is read as one that cannot (GLM 5.3, which refuses "none"). The tool
-- choices are stated per door: the chat door's are read, the one door the
-- plugin speaks here. They are cautious (only "auto" for models that took a
-- forced call when probed), so a missing "required" costs a forced first
-- search, never a refusal.
function READERS.opencode(entry)
    local facts = {}
    local caps = tbl(entry.capabilities)
    if caps then
        local tools = supported(caps, "tools")
        if tools ~= nil then facts.tools = tools end
        if type(caps.temperature) == "boolean" then facts.temperature = caps.temperature end
        local reasoning = tbl(caps.reasoning)
        if reasoning and type(reasoning.supported) == "boolean" then
            facts.reasoning = reasoning.supported
            if reasoning.supported then
                local levels, has_none = ModelFacts.sortEfforts(reasoning.effort)
                facts.efforts = levels
                facts.can_disable = reasoning.toggle == true or has_none
                local default = tbl(reasoning.default)
                if default and default.type == "effort" then
                    facts.default_effort = knownEffort(default.value)
                end
            end
        end
    end
    local modalities = tbl(entry.modalities)
    facts.pictures = modalities and takesPictures(modalities.input)
    local limit = tbl(entry.limit)
    if limit then
        facts.max_output = count(limit.output)
        -- `input` where the provider states the input alone
        facts.context = count(limit.input) or count(limit.context)
    end
    local api = tbl(entry.api)
    local chat = api and tbl(api["chat-completions"])
    local chat_caps = chat and tbl(chat.capabilities)
    local chat_tools = chat_caps and tbl(chat_caps.tools)
    local choice = chat_tools and tbl(chat_tools.choice)
    if choice then
        local forced = false
        for _idx, name in ipairs(choice) do
            if name == "required" then forced = true end
        end
        facts.forced_tool = forced
    end
    return facts
end
READERS.opencode_go = READERS.opencode

--- Whether this provider's list has a reader.
--- @param provider string|nil
--- @return boolean
function ModelFacts.hasReader(provider)
    return type(provider) == "string" and READERS[provider] ~= nil
end

--- What one entry of a provider's list states.
--- @param provider string
--- @param entry table  one model's entry, decoded
--- @return table|nil facts  nil when there is no reader or the entry states nothing
function ModelFacts.read(provider, entry)
    local reader = type(provider) == "string" and READERS[provider]
    if not reader or type(entry) ~= "table" then return nil end
    local facts = reader(entry)
    if type(facts) ~= "table" or next(facts) == nil then return nil end
    return facts
end

-- The rows of a decoded list answer: a named field, `data`, or the answer itself.
local function rowsOf(decoded, list_field)
    if type(decoded) ~= "table" then return {} end
    if list_field then return tbl(decoded[list_field]) or {} end
    return tbl(decoded.data) or decoded
end

--- What a whole list states, per model.
--- @param provider string
--- @param decoded table  the decoded answer of the provider's list
--- @param list_field string|nil  the field that holds the rows (default `data`)
--- @param name_field string|nil  the field that holds a row's id (default `id`)
--- @return table|nil  id -> facts; nil when the provider has no reader
function ModelFacts.fromList(provider, decoded, list_field, name_field)
    if not ModelFacts.hasReader(provider) then return nil end
    local by_id = {}
    for _idx, row in ipairs(rowsOf(decoded, list_field)) do
        local id = type(row) == "table" and row[name_field or "id"]
        if type(id) == "string" and id ~= "" then
            by_id[id] = ModelFacts.read(provider, row)
        end
    end
    return by_id
end

--- One model's entry in a decoded answer: the answer of a single-model address
--- (the entry itself, or under `data`; an alias answers with its dated id, so
--- the id is not compared there), or the model's row in a list.
--- @param decoded table
--- @param model string
--- @param list_field string|nil
--- @param name_field string|nil
--- @return table|nil entry
function ModelFacts.entryFor(decoded, model, list_field, name_field)
    if type(decoded) ~= "table" or type(model) ~= "string" then return nil end
    local key = name_field or "id"
    if type(decoded[key]) == "string" then return decoded end
    local data = not list_field and tbl(decoded.data)
    if data and type(data[key]) == "string" then return data end
    for _idx, row in ipairs(rowsOf(decoded, list_field)) do
        if type(row) == "table" and row[key] == model then return row end
    end
    return nil
end

-- A model id as part of an address: everything but the characters ids are
-- made of is escaped (an id typed by hand may hold anything).
local function pathSafe(id)
    return (id:gsub("[^%w%._~:/@%-]", function(c)
        return string.format("%%%02X", c:byte())
    end))
end

-- Where a provider answers for ONE model with the entry its list holds.
local ONE_MODEL = {
    anthropic = function(list_url, id) return list_url .. "/" .. id end,
    -- singular "model"; the list itself is close to a megabyte
    openrouter = function(list_url, id) return (list_url:gsub("/models$", "/model/")) .. id end,
}

--- The address of one model's entry, for a provider that has one.
--- @param provider string
--- @param list_url string  the address of the provider's list
--- @param model string
--- @return string|nil  nil = read the list (ModelFacts.entryFor finds the row)
function ModelFacts.oneModelUrl(provider, list_url, model)
    local build = type(provider) == "string" and ONE_MODEL[provider]
    if not build or type(list_url) ~= "string" or type(model) ~= "string" or model == "" then
        return nil
    end
    -- no model id holds "..": such a path could name another address of the host
    if model:find("..", 1, true) then return nil end
    return build((list_url:gsub("%?.*$", "")), pathSafe(model))
end

return ModelFacts
