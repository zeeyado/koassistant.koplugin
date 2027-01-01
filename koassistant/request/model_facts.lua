--[[--
What a provider's own model list states about one model (B953).

A provider that lists its models often says, per model, what the plugin would
otherwise guess from the model's name: whether reasoning can be turned off, the
effort levels, whether tools are taken, the longest answer. A reader turns one
model's entry into the same few facts whatever the provider: a few lists have a
reader of their own, and one general reader goes by the names of the fields, for
the servers a person adds and for the providers the plugin ships from their
documentation alone (B892). The facts are kept per exact model id
(ModelOverrides.recordStated) and used for a model the plugin has not tried
itself (ModelConstraints.statedFacts): after the reader's own custom_models.lua
and the plugin's own rows, before any guess from the name's start.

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
  open_efforts    true: it takes a level, and the list does not say which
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

-- The value at a path of field names ("limits.max_context_length"), or nil
local function at(entry, path)
    local v = entry
    for name in path:gmatch("[^%.]+") do
        if type(v) ~= "table" then return nil end
        v = v[name]
    end
    return v
end

-- The first of these paths that `take` reads something from
local function firstOf(entry, paths, take)
    for _idx, path in ipairs(paths) do
        local v = take(at(entry, path))
        if v ~= nil then return v, path end
    end
    return nil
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

-- The general reader. A server that speaks OpenAI's chat format lists its models
-- in OpenAI's shape, and what it adds beside the id goes by a few names, whoever
-- runs it. Written from the lists of Cerebras, Chutes, DeepInfra, Featherless,
-- Novita, Requesty, SambaNova, Vercel and four gateways (2026-12-27) and the
-- fields vLLM, llama.cpp, LM Studio and ByteDance's Ark document.
-- A list's silence is never a "no": gateways leave out words for things their
-- models take (one named the temperature for a fifth of them).
local WINDOW_NAMES = {
    -- what a local server gave the model, before what the model could have
    "loaded_context_length", "meta.n_ctx",
    -- the input alone, where it is stated
    "max_input_tokens", "limit.input",
    "context_length", "context_window", "context_size", "max_model_len", "max_context_length",
    "limit.context", "limits.max_context_length", "token_limits.context_window",
    "top_provider.context_length", "metadata.context_length", "inputTokenLimit",
}
local ANSWER_NAMES = {
    "max_output_tokens", "max_completion_tokens", "max_output_length", "limit.output",
    "limits.max_completion_tokens", "token_limits.max_output_token_length",
    "top_provider.max_completion_tokens", "config.max_output_length", "outputTokenLimit",
}
-- Where the words for what a model can do stand: a list of them ("tools",
-- "function-calling"), or fields that say yes or no
local WORD_PLACES = {
    "supported_features", "features", "features.tools", "capabilities", "supported_parameters",
    "tags", "metadata.tags",
}
local WORDS = {
    tools = { "tools", "tool_use", "tool_calling", "tool_call", "function_calling", "function_call",
        "supports_tools", "supports_tool_use", "supports_tool_calling", "supports_function_calling" },
    reasoning = { "reasoning", "thinking", "reasoning_effort", "include_reasoning",
        "supports_reasoning", "supports_thinking" },
    pictures = { "vision", "vlm", "image_input", "supports_vision", "supports_image_input", "supports_image_in" },
    temperature = { "temperature", "supports_temperature" },
}
local INPUT_KIND_NAMES = {
    "input_modalities", "modalities.input", "modalities.input_modalities", "architecture.input_modalities",
}
local LEVEL_NAMES = {
    "reasoning.supported_efforts", "reasoning.efforts", "reasoning.effort.valid", "reasoning.effort.values",
    "reasoning.effort", "reasoning_efforts", "supported_reasoning_efforts",
    "capabilities.reasoning.effort", "capabilities.reasoning_effort", "effort.supported_levels",
}
local DEFAULT_LEVEL_NAMES = {
    "reasoning.default_effort", "reasoning.effort.default", "default_reasoning_effort",
    "capabilities.default_reasoning_effort", "effort.default_level",
}
local RETIRES_NAMES = { "expiration_date", "retires_at", "retires", "deprecation_date", "deprecated_at", "shutdown_date" }

local function size(v)
    if type(v) == "string" then v = tonumber((v:match("^%d+$"))) end
    return count(v)
end

local function text(v)
    return type(v) == "string" and v or nil
end

-- Every word an entry says of its model: word -> true or false ("tool-use" and
-- "tool_use" are one word; a yes in one place counts over a no in another).
local function wordsOf(entry)
    local said = {}
    local function say(word, yes)
        if type(word) ~= "string" then return end
        word = word:lower():gsub("[%s%-]+", "_")
        if yes or said[word] == nil then said[word] = yes end
    end
    local function take(place)
        if type(place) ~= "table" then return end
        for key, value in pairs(place) do
            if type(key) == "number" then
                say(value, true)
            elseif type(value) == "boolean" then
                say(key, value)
            elseif type(value) == "table" and type(value.supported) == "boolean" then
                say(key, value.supported)
            end
        end
    end
    take(entry)
    for _idx, path in ipairs(WORD_PLACES) do take(at(entry, path)) end
    say(entry.type, true)  -- LM Studio: "vlm"
    return said
end

-- What a set of words answers: true where one is said, false where one is
-- denied and none said, nil where the entry has none of them
local function answerOf(said, words)
    local answer
    for _idx, word in ipairs(words) do
        if said[word] == true then return true end
        if said[word] == false then answer = false end
    end
    return answer
end

local function general(entry)
    local said = wordsOf(entry)
    local facts = {
        context = firstOf(entry, WINDOW_NAMES, size),
        max_output = firstOf(entry, ANSWER_NAMES, size),
        retires = firstOf(entry, RETIRES_NAMES, day),
        tools = answerOf(said, WORDS.tools),
        temperature = answerOf(said, WORDS.temperature),
        pictures = firstOf(entry, INPUT_KIND_NAMES, takesPictures),
    }
    -- `max_tokens` is the longest answer in one list and the window in the
    -- next: it counts as the answer where it is shorter than a stated window
    local spare = size(entry.max_tokens)
    if not facts.max_output and spare and facts.context and spare < facts.context then
        facts.max_output = spare
    end
    if facts.pictures == nil then facts.pictures = answerOf(said, WORDS.pictures) end
    if said.tool_choice == false then facts.forced_tool = false end

    local levels, has_none, toggles
    firstOf(entry, LEVEL_NAMES, function(list)
        local names, none = ModelFacts.sortEfforts(list)
        if not names and not none then return nil end
        levels, has_none = names, none
        return true
    end)
    -- (Vercel, in models.dev's words: one entry per way to steer it)
    local ways = tbl(entry.reasoning_options)
    for _idx, way in ipairs(ways or {}) do
        if type(way) == "table" and way.type == "toggle" then toggles = true end
        if type(way) == "table" and way.type == "effort" and not levels then
            levels, has_none = ModelFacts.sortEfforts(way.values)
        end
    end
    if at(entry, "reasoning.toggle") == true or at(entry, "capabilities.reasoning.toggle") == true then
        toggles = true
    end
    facts.reasoning = answerOf(said, WORDS.reasoning)
    if levels or has_none or toggles or (ways and #ways > 0) or type(at(entry, "reasoning.mandatory")) == "boolean" then
        facts.reasoning = true
    end
    if not facts.reasoning then return facts end

    facts.efforts = levels
    if not levels and said.reasoning_effort then facts.open_efforts = true end
    local mandatory = at(entry, "reasoning.mandatory")
    if type(mandatory) == "boolean" then
        facts.can_disable = not mandatory
    elseif has_none or toggles then
        facts.can_disable = true
    end
    -- (levels without a "none" say nothing about off: DeepSeek's list names low, high
    -- and max for a model that "none" stops. offByList below for the lists where they do)
    local default = firstOf(entry, DEFAULT_LEVEL_NAMES, text)
    facts.default_effort = knownEffort(default)
    local default_on = at(entry, "reasoning.default_enabled")
    if type(default_on) == "boolean" then
        facts.default_on = default_on
    elseif default == "none" then
        facts.default_on = false
    end
    return facts
end

-- For the lists that name every way to steer a model: where "none" and a switch
-- are missing, off is not taken (so for each of their models that was tried
-- elsewhere: Vercel's and Requesty's, 2026-12-27)
local function offByList(facts, entry)
    if facts.reasoning and facts.can_disable == nil
            and (facts.efforts or #(tbl(entry.reasoning_options) or {}) > 0) then
        facts.can_disable = false
    end
    return facts
end

-- Vercel: `max_tokens` is the longest answer, also where it equals the window
function READERS.vercel(entry)
    local facts = offByList(general(entry), entry)
    facts.max_output = size(entry.max_tokens) or facts.max_output
    return facts
end

function READERS.requesty(entry)
    return offByList(general(entry), entry)
end

-- The reader of a provider's list: its own; the general one for a server a
-- person added and for a provider the plugin has from its documentation alone
-- (Bedrock speaks another API); nil for the providers whose models were tried
-- (their rows come first, and what their lists add is not compared yet).
local function readerOf(provider)
    if type(provider) ~= "string" then return nil end
    if READERS[provider] then return READERS[provider] end
    if provider ~= "bedrock" and require("koassistant.request.model_lists").isUntried(provider) then
        return general
    end
    return nil
end

--- Whether this provider's list has a reader.
--- @param provider string|nil
--- @return boolean
function ModelFacts.hasReader(provider)
    return readerOf(provider) ~= nil
end

--- What one entry of a provider's list states.
--- @param provider string
--- @param entry table  one model's entry, decoded
--- @return table|nil facts  nil when there is no reader or the entry states nothing
function ModelFacts.read(provider, entry)
    local reader = readerOf(provider)
    if not reader or type(entry) ~= "table" then return nil end
    local facts = reader(entry)
    if type(facts) ~= "table" or next(facts) == nil then return nil end
    return facts
end

--- The rows of a decoded list answer: a named field, `data`, `models`, or the
--- answer itself.
--- @param decoded any
--- @param list_field string|nil
--- @return table
function ModelFacts.rowsOf(decoded, list_field)
    if type(decoded) ~= "table" then return {} end
    if list_field then return tbl(decoded[list_field]) or {} end
    return tbl(decoded.data) or tbl(decoded.models) or decoded
end
local rowsOf = ModelFacts.rowsOf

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

-- OpenAI's own format has an address for one model, under the list's
local function underTheList(list_url, id) return list_url .. "/" .. id end

-- Where a provider answers for ONE model with the entry its list holds; false =
-- nowhere (each asked, 2026-12-27).
local ONE_MODEL = {
    anthropic = underTheList,
    -- singular "model"; the list itself is close to a megabyte
    openrouter = function(list_url, id) return (list_url:gsub("/models$", "/model/")) .. id end,
    cerebras = underTheList,
    featherless = underTheList,
    novita = underTheList,
    quicksilverpro = underTheList,
    sambanova = underTheList,
    vercel = underTheList,
    chutes = false,
    deepinfra = false,
    requesty = false,
    trustedrouter = false,
}

--- The address of one model's entry, for a provider that has one.
--- @param provider string
--- @param list_url string  the address of the provider's list
--- @param model string
--- @return string|nil url  nil = read the list (ModelFacts.entryFor finds the row)
--- @return boolean|nil unsure  true: nobody has asked this server, which may have no
---         such address (404) or say nothing there; its list is read then
function ModelFacts.oneModelUrl(provider, list_url, model)
    local reader = readerOf(provider)
    local build = ONE_MODEL[provider]
    local unsure = build == nil and reader == general
    if unsure then build = underTheList end
    if not reader or not build or type(list_url) ~= "string" or type(model) ~= "string" or model == "" then
        return nil
    end
    -- no model id holds "..": such a path could name another address of the host
    if model:find("..", 1, true) then return nil end
    return build((list_url:gsub("%?.*$", "")), pathSafe(model)), unsure or nil
end

return ModelFacts
