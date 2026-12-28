--[[--
What is known about one model, row by row: its value, who says so and since when.

The page of a model (koassistant/ui/model_page.lua) shows what requests go by, so no value is
worked out here: each is the answer of the resolver a request asks, through its twin that also
names the layer it is from (ModelConstraints.capabilityFrom, where the layers are listed).
tests/unit/test_model_about.lua holds the two against each other, for every model we list and
for a made-up one of each layer.

Pure: no KOReader requires, no words for the screen, no request, nothing stored.

@module model_about
]]

local ModelConstraints = require("koassistant.request.model_constraints")
local ModelLists = require("koassistant.request.model_lists")
local ModelOverrides = require("koassistant.request.model_overrides")

local ModelAbout = {}

--- A number of tokens as a screen says it, never more than there are: 131072 -> "131K",
--- 1048576 -> "1M", 1310720 -> "1.3M", 512 -> "512".
--- @param n number
--- @return string
function ModelAbout.tokens(n)
    if n >= 1000000 then return (string.format("%.1f", math.floor(n / 100000) / 10):gsub("%.0$", "")) .. "M" end
    if n >= 1000 then return string.format("%dK", math.floor(n / 1000)) end
    return string.format("%d", math.floor(n))
end

--- The same to the last digit: 131072 -> "131,072".
--- @param n number
--- @return string
function ModelAbout.exactTokens(n)
    local digits = string.format("%d", math.floor(n))
    return (digits:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

-- The resolvers, one for each row: the value and its layer. No value: nobody says any, or a
-- request goes out as if nobody had (the page says what follows from that).
local READ = {}

-- How much it takes in at once, in tokens. For a model on the reader's own server that is what
-- the server gives it: for Ollama's the layers are "setting" and "seen" (OllamaHandler.knownWindow)
function READ.context(m)
    local tokens, layer = ModelConstraints.contextWindowFrom(m.provider, m.model)
    if layer == "learned" then return tokens, layer end
    local own, room, said = ModelConstraints.ownServerRoom(m.provider, m.model, m.features)
    if own then return room, said end
    return tokens, layer
end

-- The longest answer it can write, in tokens
function READ.max_output(m)
    return ModelConstraints.maxOutputFrom(m.provider, m.model)
end

-- { how = "none" (it has none), "always" (it cannot be stopped), "can_stop" (on unless a request
-- stops it) or "asked" (off unless a request asks), levels = a list or nil, assumed_levels =
-- nobody named them, only that it takes one, assumed_off = nobody said that it can be stopped }
function READ.reasoning(m)
    local profile, layer = ModelConstraints.reasoningFrom(m.provider, m.model)
    if profile.unknown and not layer then return nil end
    if profile.axis == "none" then
        return { how = profile.default_state == "on" and "always" or "none" }, layer
    end
    local levels = profile.axis ~= "binary" and type(profile.options) == "table"
        and #profile.options > 0 and profile.options or nil
    local how = profile.default_state == "off" and "asked" or profile.can_disable and "can_stop" or "always"
    return {
        how = how, levels = levels, assumed_levels = levels and profile.assumed_options or nil,
        assumed_off = how == "can_stop" and profile.assumed_off or nil,
    }, layer
end

-- "works", "before" (it looks things up, but before its answer and not on the way), "no"
function READ.search(m)
    if not require("koassistant.api.tool_wire").hasAdapter(m.provider) then return nil, "nowhere" end
    local takes, layer = ModelConstraints.capabilityFrom(m.provider, m.model, "tools")
    if not takes then return layer and "no" or nil, layer end
    return ModelConstraints.canLookUpWhileAnswering(m.provider, m.model, false) and "works" or "before", layer
end

-- Whether it reads images
function READ.pictures(m)
    return ModelConstraints.picturesFrom(m.provider, m.model)
end

-- { mode = "free", "forced" or "rejected", value, max, temp_1_when_reasoning }
function READ.temperature(m)
    local mode, info, layer = ModelConstraints.temperatureFrom(m.provider, m.model)
    info.mode = mode
    return info, layer
end

-- Whether it can search the web
function READ.web(m)
    local there
    for _idx, entry in ipairs(ModelConstraints._web_search_providers) do
        there = there or entry.id == m.provider
    end
    if not there then return nil, "nowhere" end
    local searches, layer = ModelConstraints.webSearchFrom(m.provider, m.model)
    if not searches and not layer then return nil end
    return searches, layer
end

-- The rows in their order, each with the fields of a record it is made of (for its day)
local ROWS = {
    { "context", "context" }, { "max_output", "max_output" },
    { "reasoning", "reasoning", "can_disable", "reasoning_param", "efforts", "no_efforts" },
    { "search", "tools" }, { "pictures", "pictures" }, { "temperature", "temperature" }, { "web" },
}

-- When a value was found out, or nil where that is not kept
local function dayOf(m, row, layer)
    local learned_at, fetched_at = ModelOverrides.derivedDays(m.provider, m.model)
    if layer == "server" then return fetched_at end
    if layer == "stated" then return (ModelOverrides.stated(m.provider, m.model) or {}).at end
    if layer == "learned" and row[1] == "max_output" then return learned_at end
    if layer ~= "learned" and layer ~= "tested" then return nil end
    local record, newest = ModelOverrides[layer](m.provider, m.model), nil
    for index = 2, #row do
        local at = ModelOverrides.dayOf(record, row[index])
        if at and (not newest or at > newest) then newest = at end
    end
    return newest
end

-- Whom the reader is told a value is from:
--   file      their own custom_models.lua
--   refusal   a request that was refused
--   test      their own Test Model
--   list      what the provider's own list of models says
--   server    what their Ollama server says of the model
--   setting   the window they set for Ollama
--   seen      what Ollama gave the model when it was last asked
--   tried     KOAssistant's own tests
--   ours      KOAssistant's own table: a size, and whether a model of its lists reads images
--   docs      the provider's documentation (KOAssistant never asked it)
--   assumed   nobody tried it: what similar models do, or what is usual
--   unproven  KOAssistant tried the model and has no proof that this works
--   nobody    nobody says anything
--   nowhere   KOAssistant has nothing of the kind at this provider
local SAID = { user = "file", learned = "refusal", tested = "test", stated = "list", family = "assumed",
    setting = "setting", seen = "seen", nowhere = "nowhere" }
local OURS = { context = true, max_output = true, pictures = true }

local function saidBy(m, id, value, layer)
    -- (another provider's record of what a model takes is of before v0.27: its list's)
    if layer == "server" then return m.provider == "ollama" and "server" or "list" end
    if SAID[layer] then return SAID[layer] end
    if layer == "row" then
        if m.tried or m.listed and id == "pictures" then return OURS[id] and "ours" or "tried" end
        return m.listed and "docs" or "assumed"
    end
    if id == "temperature" then return m.tried and "tried" or "assumed" end
    return value == nil and m.tried and (id == "search" or id == "web") and "unproven" or "nobody"
end

-- A row without what a higher layer hides
local function read(m, row)
    local value, layer = READ[row[1]](m)
    return { id = row[1], value = value, layer = layer, from = saidBy(m, row[1], value, layer),
        at = dayOf(m, row, layer) }
end

local function alike(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for key, value in pairs(a) do if not alike(value, b[key]) then return false end end
    for key in pairs(b) do if a[key] == nil then return false end end
    return true
end

-- What a lower word says that the one that counts does not, or nil. On reasoning only what it
-- says itself: a list that names no levels does not contradict a test that found some
local function otherWord(id, lower, upper)
    if lower == nil or alike(lower, upper) then return nil end
    if id ~= "reasoning" then return lower end
    local levels = not lower.assumed_levels and lower.levels or nil
    if (lower.how == upper.how or lower.assumed_off and upper.how ~= "none")
            and (not levels or alike(levels, upper.levels)) then
        return nil
    end
    return { how = not (lower.assumed_off and levels) and lower.how or nil, levels = levels }
end

-- Whose word is worth naming beside the one that counts
local WORTH = { refusal = true, test = true, list = true, server = true, tried = true, ours = true, docs = true }

-- Their handlers send no length for the answer
local NAMES_NO_LENGTH = { openai_codex = true, ollama = true }

--- What is known about a model.
--- @param provider string
--- @param model string  an id its provider retired is read as the one its requests go to
--- @param features table|nil  the settings
--- @return table  { provider, model, named = the retired id it was asked by or nil,
---   tried = whether KOAssistant tried the model itself, tested_at = when the reader's newest
---   test of it was or nil, rows = an array of { id, value, layer, from, at, hides },
---   context, max_output, ... = the same rows by their id }
---   `at` = os.time() of the finding, where it is known; `hides` = { value, from, at }, the next
---   word on it where that is another one (on reasoning `how` is nil where it names levels
---   alone). The row max_output has `asks`, the length a request asks for (nil: it names none).
function ModelAbout.of(provider, model, features)
    local replacement = ModelLists.retiredReplacement(provider, model)
    local m = { provider = provider, model = replacement or model, features = features }
    m.tried = ModelConstraints.isProbed(provider, m.model)
    m.listed = ModelConstraints.isListed(provider, m.model)
    local about = { provider = provider, model = m.model, named = replacement and model or nil,
        tried = m.tried, rows = {} }
    local tested = not m.tried and ModelOverrides.tested(provider, m.model)
    about.tested_at = tested and tested.at or nil

    for index, fields in ipairs(ROWS) do
        local row = read(m, fields)
        if row.layer == "user" or row.layer == "learned" or row.layer == "tested" then
            local below = ModelOverrides.withoutFound(provider, m.model, function() return read(m, fields) end, row.layer)
            local other = WORTH[below.from] and otherWord(row.id, below.value, row.value)
            if other or other == false then row.hides = { value = other, from = below.from, at = below.at } end
        end
        about.rows[index], about[row.id] = row, row
    end

    if not NAMES_NO_LENGTH[provider] then
        about.max_output.asks = require("koassistant.core.config_helper").answerBudget(provider, m.model, features)
    end
    return about
end

return ModelAbout
