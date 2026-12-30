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
word (`unset`), else false. A prompt of the reader's stands in place of the
shipped one, whole, and beside it (`prompt_from`) a digest of the shipped text
it was made from: a later release that changes that text can then be told from
one that does not. On an action as it runs `prompt_from` marks that its text is
the reader's.

Two things take several fields at once: what an action does about the book's
text (bookText, setBookText), and what follows from a new prompt (followPrompt).

Pure: no KOReader, no settings, no words for the screen.
]]

local ActionFields = {}

--- `enable_web_search` has four values: nil = the reader's setting (the chat's, the
--- book's, the one for all books), true = always, false = never, and this one, which
--- some built-ins ship with: never, but where ActionService.webRule says that a run
--- follows the reader's setting. A false always holds, so a Never the reader picks is
--- another value than that (B1198).
ActionFields.WEB_AUTOMATIC = "automatic"

local FIELDS = {
    -- What only an action of the reader's own can change
    { id = "text", own = true },
    { id = "description", own = true, words = true },
    { id = "context", own = true },
    -- What the model is asked (a built-in's: layPrompt, below)
    { id = "prompt" },
    -- What the model is told beside the prompt
    -- (with a text of the reader's own nothing is stored over a shipped
    -- behavior: the text replaces it; never a word such as "global" for
    -- "none of its own": a behavior file of the reader's may have that name)
    { id = "behavior_variant", unless = "behavior_override" },
    { id = "behavior_override", words = true },
    { id = "domain", unset = "global" },
    { id = "skip_domain", flag = true },
    { id = "skip_background", flag = true },                -- the book's Background note stays out
    { id = "skip_language_instruction", flag = true },
    { id = "skip_spoiler", flag = true },                   -- the app's line about spoilers stays out
    { id = "include_book_context", flag = true },
    -- Who answers, and how
    { id = "provider" },
    { id = "model" },
    { id = "model_tier", unset = "none" },
    { id = "temperature", api = true },
    { id = "reasoning_config", unset = "global" },
    { id = "extended_thinking" },                           -- the two from before reasoning_config
    { id = "thinking_budget" },
    { id = "enable_web_search", unset = "global" },         -- four values: WEB_AUTOMATIC, above
    { id = "accept_quick_answer", flag = true },
    -- What of the book and of the reader's data goes along (`by_prompt`: no row
    -- of the page is for it, the prompt's placeholders say it: followPrompt)
    { id = "use_surrounding_context", unset = "global" },   -- nil = as Surrounding Context is set
    { id = "use_book_text", flag = true },
    { id = "source_selection", flag = true },               -- a tap asks what of the text to take (bookText)
    { id = "smart_retrieval", flag = true },                -- a search of it can be picked there
    { id = "use_page_text", flag = true, by_prompt = true },
    { id = "use_xray_cache", flag = true, by_prompt = true },
    { id = "use_analyze_cache", flag = true, by_prompt = true },
    { id = "use_summary_cache", flag = true, by_prompt = true },
    { id = "use_highlights", flag = true },
    { id = "use_annotations", flag = true },
    { id = "use_reading_progress", flag = true, by_prompt = true },
    { id = "use_reading_stats", flag = true, by_prompt = true },
    { id = "use_advanced_stats", flag = true },
    { id = "use_notebook", flag = true },
    { id = "use_library", flag = true },
    -- An action about one word: what goes along and how its answer is kept
    { id = "dictionary_action", flag = true },
    -- How the answer is shown
    { id = "translate_view", flag = true },
    { id = "compact_view", flag = true },
    { id = "dictionary_view", flag = true },
    { id = "minimal_buttons", flag = true },
    -- Shown by no editor: they stay in the record, and a copy takes them along
    { id = "requires", hidden = true },
    { id = "blocked_hint", hidden = true },
    { id = "text_places", hidden = true },                  -- a copy of Recap or of the quiz asks for no pages either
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

--- Whether a built-in's prompt is not one text that could be written anew: the
--- X-Ray's is put together from its settings, and a button of the plugin's own
--- sends none.
function ActionFields.promptIsFixed(action)
    return action.cache_as_xray == true or action.local_handler ~= nil
        or ActionFields.promptText(action) == nil
end

--- A text's length and a number made from its bytes: two texts with the same
--- digest are taken for the same one.
function ActionFields.digest(text)
    local h = 0
    for i = 1, #text do h = (h * 31 + text:byte(i)) % 4294967296 end
    return string.format("%d:%.0f", #text, h)
end

-- How a shipped prompt says that the answer keeps to the reader's place
local KEEPS_TO_PLACE = "beyond {reading_progress}"

-- A text of the reader's in place of the one a built-in ships with. It is the
-- only text the action has then: the second one that some ship with for
-- research papers is not sent, and the one that brings a saved result up to
-- date is a frame around the reader's. What goes along because of the shipped
-- text's own words is looked at anew: the app's line about spoilers was left
-- out for the rule the text had, and the line that names the answer's language
-- stays only while the text names none itself.
local function layPrompt(action, text, from)
    local shipped = ActionFields.promptText(action)
    if type(text) ~= "string" or text == shipped or ActionFields.promptIsFixed(action) then return end
    action.prompt, action.template, action.doi_prompt = text, nil, nil
    action.prompt_from = from or ActionFields.digest(shipped)
    if action.update_prompt then
        action.update_prompt = require("koassistant.prompts.actions").updateAround(text)
    end
    if action.skip_spoiler and (text:find("{spoiler_free_nudge}", 1, true)
            or shipped:find(KEEPS_TO_PLACE, 1, true) and not text:find(KEEPS_TO_PLACE, 1, true)) then
        action.skip_spoiler = nil
    end
    if require("koassistant.core.languages").speaksOfMore(text, shipped) then action.skip_language_line = true end
end

-- ------------------------------------------------------------ the book's text

-- What a prompt's placeholders ask for, each by its flag
local function askedFor(text)
    return require("koassistant.prompts.actions").inferOpenBookFlags(text)
end

--- What an action does about the book's text: "no", "yes" (it goes along), or
--- "pick" (a tap asks which part of it, and whether to send it or search it).
function ActionFields.bookText(state)
    if not state.use_book_text then return "no" end
    return state.source_selection and "pick" or "yes"
end

--- Sets it, in place: the switch, the popup, and what the popup offers beside
--- the text. A built-in that ships with the popup gets its own values back; one
--- whose result is saved keeps it with "no" too: the part of the book is picked
--- there.
--- @param state table a state, or an action
--- @param how string "no" | "yes" | "pick"
--- @param action table the action, or the built-in as it ships
function ActionFields.setBookText(state, how, action)
    local shipped = action.source_selection and action or nil
    local pick = how == "pick"
    state.use_book_text = how ~= "no" or nil
    state.source_selection = (pick or (how == "no" and shipped and action.use_response_caching)) and true or nil
    if pick and shipped then
        state.smart_retrieval, state.use_summary_cache = shipped.smart_retrieval, shipped.use_summary_cache
        return
    end
    -- (the search is a passage's: a run on the book itself has no row for it)
    state.smart_retrieval = pick and require("koassistant.core.constants")
        .contextIncludes(state.context or action.context, "highlight") or nil
    -- (a prompt can also ask for the summary itself)
    state.use_summary_cache = pick or (askedFor(ActionFields.promptText(state)).use_summary_cache
        and state.use_summary_cache) or nil
end

-- ------------------------------------------------- what follows from a new text

-- A built-in's fields as they are with this text in its prompt's place
local function withText(shipped, text)
    local action = {}
    for k, v in pairs(shipped) do action[k] = v end
    layPrompt(action, text)
    return ActionFields.read(action)
end

--- A prompt was written: what it asks for by its placeholders and the text
--- before it did not may go along from now on (B577), so that its section is not
--- left empty without a word; what they take off again stays off. What no row of
--- the page is for goes again with its placeholder, and so does Always for the
--- text around the selection (it would be put at the prompt's end instead).
--- @param state table the state, with the new prompt in it
--- @param before string|nil the text it had
--- @param shipped table|nil the built-in as it ships; nil = the reader's own action
--- @return table the ids of the fields that were switched on, in the list's order
function ActionFields.followPrompt(state, before, shipped)
    local asked, asks, on = askedFor(before), askedFor(state.prompt), {}
    for _idx, f in ipairs(FIELDS) do
        local new = asks[f.id] and not asked[f.id]
        if new and f.flag and not state[f.id] then
            state[f.id] = true
            on[#on + 1] = f.id
        elseif new and state[f.id] == false then
            -- (three values: Never gives way, the placeholder does the rest)
            state[f.id] = nil
            on[#on + 1] = f.id
        elseif asked[f.id] and not asks[f.id] and not (shipped and shipped[f.id])
                and (f.by_prompt or f.unset and state[f.id] == true)
                and not (f.id == "use_summary_cache" and ActionFields.bookText(state) == "pick") then
            state[f.id] = nil
        end
    end
    -- (the app's line about spoilers, as layPrompt has it for either text,
    -- unless the reader set it)
    if shipped and state.skip_spoiler == withText(shipped, before).skip_spoiler then
        state.skip_spoiler = withText(shipped, state.prompt).skip_spoiler
    end
    return on
end

--- What an editor opens with.
--- @param action table an action as the service holds it, or as it ships
function ActionFields.read(action)
    local state = { prompt_from = action.prompt_from }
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

-- What an own action cannot do without, of what it still takes: a copy keeps the
-- built-in's list, and a kind the reader took off is none it would be refused for
local TAKEN_BY = { book_text = { "use_book_text" }, highlights = { "use_highlights", "use_annotations" },
    library = { "use_library" } }
local function stillRequired(requires, state)
    if type(requires) ~= "table" then return requires end
    local out = {}
    for _idx, kind in ipairs(requires) do
        local taken = TAKEN_BY[kind] == nil
        for _j, field in ipairs(TAKEN_BY[kind] or {}) do taken = taken or state[field] == true end
        if taken then out[#out + 1] = kind end
    end
    return #out > 0 and out or nil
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
    record.requires = stillRequired(record.requires, state)
    record.enabled = true
    return record
end

--- A built-in's fields while the reader has changed none of them: as it ships, and
--- what follows from a prompt of theirs, which is no edit.
--- @param state table with the prompt it has now
function ActionFields.default(shipped, state)
    local base = ActionFields.read(shipped)
    base.skip_spoiler = withText(shipped, state.prompt).skip_spoiler
    return base
end

--- What a built-in's Save stores: all that differs from the action as it
--- ships, or nil when nothing does (a value equal to the shipped one would
--- stop following releases).
--- @param stored table|nil the edits stored now: a key that is not in the list stays
function ActionFields.edits(state, shipped, stored)
    local base, out = ActionFields.default(shipped, state), {}
    for k, v in pairs(stored or {}) do
        if not EDITS[k] then out[k] = v end
    end
    for id, f in pairs(EDITS) do
        local now = state[id]
        if not same(now, base[id]) then
            if now ~= nil then
                out[id] = deep(now)
            elseif id ~= "prompt" and not (f.unless and state[f.unless] ~= nil) then
                out[id] = f.unset or false
            end
        end
    end
    -- (taken away from the state by whoever puts a new text into it)
    out.prompt_from = out.prompt and (state.prompt_from or ActionFields.digest(base.prompt)) or nil
    return next(out) ~= nil and out or nil
end

--- Lays a built-in's stored edits over it, in place.
function ActionFields.applyEdits(action, edits)
    -- (the text first: what follows from it gives way to what the reader set)
    layPrompt(action, edits.prompt, edits.prompt_from)
    local text_off = edits.use_book_text == false and { source_selection = action.source_selection,
        use_response_caching = action.use_response_caching, context = action.context } or nil
    for id, f in pairs(EDITS) do
        local v = edits[id]
        if id ~= "prompt" and v ~= nil then
            -- (a switch, and a field with a word of its own, may BE false)
            if v == f.unset or (v == false and not f.flag and not f.unset) then v = nil end
            put(action, f, deep(v))
        end
    end
    -- (stored by a release that had one box for it: No is all that goes with it.
    -- An action that cannot do without the text is refused by this very false)
    if text_off then
        ActionFields.setBookText(action, "no", text_off)
        action.use_book_text = false
    end
end

--- A built-in's stored edits without the ones that change nothing: until v0.25
--- its Save kept the shipped values beside the reader's own. They mark the action
--- as changed, and hold back what a later release ships. (What ships as Automatic
--- shipped as Never then: a Never beside it is that value, and nobody's pick.)
--- @return table|nil nil when nothing is left
function ActionFields.tidy(edits, shipped)
    if edits.enable_web_search == false and shipped.enable_web_search == ActionFields.WEB_AUTOMATIC then
        local others = {}
        for id, value in pairs(edits) do others[id] = value end
        others.enable_web_search = nil
        edits = others
    end
    local function with(some)
        local action = deep(shipped)
        ActionFields.applyEdits(action, some)
        local state = ActionFields.read(action)
        -- (the two from before reasoning_config count only where that says nothing)
        if state.reasoning_config ~= nil then state.extended_thinking, state.thinking_budget = nil, nil end
        return state
    end
    local out, now = {}, with(edits)
    for id, value in pairs(edits) do out[id] = value end
    for id, value in pairs(edits) do
        if EDITS[id] and id ~= "prompt" then
            out[id] = nil
            if not same(with(out), now) then out[id] = value end
        end
    end
    return next(out) ~= nil and out or nil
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
        -- (of its exceptions a copy has the one of the popup alone: with none it is a Never)
        if v == ActionFields.WEB_AUTOMATIC and not action.source_selection then v = false end
        put(record, f, deep(v))
    end
    record.context = record.context or "highlight"
    return record
end

return ActionFields
