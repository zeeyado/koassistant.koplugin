-- Action Service for KOAssistant
-- Coordinates actions, templates, and system prompts
--
-- Architecture:
--   - Actions: UI buttons with behavior control & API parameters (koassistant/prompts/actions.lua)
--   - Templates: User prompt text (koassistant/prompts/templates.lua)
--   - System prompts: AI behavior variants (koassistant/prompts/system_prompts.lua)
--
-- Request structure:
--   System array: behavior (from variant/override/none) + domain [CACHED]
--   User message: context data + action prompt + runtime input
--
-- Key features:
--   - Per-action behavior control (variant, override, or none)
--   - Per-action API parameters (temperature, max_tokens, thinking)
--   - Prompt caching support for Anthropic

local logger = require("koassistant.core.logger")
local Constants = require("koassistant.core.constants")

local ActionService = {}

-- ONE membership-first comparator for the six ordered-list builders (test-suite
-- audit 2026-08-17 real-bug finding): members sort by their stored position,
-- members precede non-members, and non-members fall back alphabetically
-- CASE-INSENSITIVE. Four of the six hand copies compared case-sensitively, so a
-- lowercase-titled custom action sank below every uppercase built-in in some
-- managers but not others.
local function membershipFirstComparator(flag_field, pos_field)
    return function(a, b)
        if a[flag_field] and b[flag_field] then
            return a[pos_field] < b[pos_field]
        elseif a[flag_field] then
            return true
        elseif b[flag_field] then
            return false
        else
            return (a.action.text or ""):lower() < (b.action.text or ""):lower()
        end
    end
end
ActionService._membershipFirstComparator = membershipFirstComparator  -- test seam

function ActionService:new(settings)
    local o = {
        settings = settings,
        actions_cache = nil,
        -- Modules loaded lazily
        SystemPrompts = nil,
        Actions = nil,
        Templates = nil,
    }
    setmetatable(o, self)
    self.__index = self
    return o
end

function ActionService:init()
    -- Load modules
    local ok, SystemPrompts = pcall(require, "koassistant.prompts.system_prompts")
    if ok then
        self.SystemPrompts = SystemPrompts
        logger.dbg("ActionService: Loaded system_prompts module")
    else
        logger.err("ActionService: Failed to load koassistant/prompts/system_prompts.lua: " .. tostring(SystemPrompts))
    end

    local ok2, Actions = pcall(require, "koassistant.prompts.actions")
    if ok2 then
        self.Actions = Actions
        logger.dbg("ActionService: Loaded actions module")
    else
        logger.err("ActionService: Failed to load koassistant/prompts/actions.lua: " .. tostring(Actions))
    end

    local ok3, Templates = pcall(require, "koassistant.prompts.templates")
    if ok3 then
        self.Templates = Templates
        logger.dbg("ActionService: Loaded templates module")
    else
        logger.err("ActionService: Failed to load koassistant/prompts/templates.lua: " .. tostring(Templates))
    end
end

-- Get all actions for a specific context
-- @param context: "highlight", "book", "library", "general"
-- @param include_disabled: Include disabled actions
-- @param has_open_book: Whether a book is currently open (for filtering requires_open_book actions)
-- @return table: Array of action definitions
function ActionService:getAllActions(context, include_disabled, has_open_book)
    if not self.actions_cache then
        self:loadActions()
    end

    local actions = {}
    local context_actions = self.actions_cache[context] or {}
    local metadata = { has_open_book = has_open_book }

    for _, action in ipairs(context_actions) do
        -- (an action of the picture menu alone is found by its id, getAction)
        if (include_disabled or action.enabled) and not action.picture_only then
            -- Filter actions that require an open book when no book is open
            if self.Actions.checkRequirements(action, metadata) then
                table.insert(actions, action)
            end
        end
    end

    -- Sort alphabetically by action text (case-insensitive) for predictable ordering
    table.sort(actions, function(a, b)
        return (a.text or ""):lower() < (b.text or ""):lower()
    end)

    return actions
end

-- Get a specific action by ID
-- @param context: Context to search in (or nil for all)
-- @param action_id: The action's unique identifier
-- @return table or nil: Action definition if found
function ActionService:getAction(context, action_id)
    if not self.actions_cache then
        self:loadActions()
    end

    if context then
        local context_actions = self.actions_cache[context] or {}
        for _, action in ipairs(context_actions) do
            if action.id == action_id then
                return action
            end
        end
    else
        -- Search all contexts
        for _, ctx in ipairs(Constants.getAllContexts()) do
            local context_actions = self.actions_cache[ctx] or {}
            for _, action in ipairs(context_actions) do
                if action.id == action_id then
                    return action
                end
            end
        end
    end

    return nil
end

-- Load all actions into cache
function ActionService:loadActions()
    logger.dbg("ActionService: Loading all actions")

    self.actions_cache = {
        highlight = {},
        book = {},
        library = {},
        general = {},
    }

    local disabled_actions = self.settings:readSetting("disabled_actions") or {}
    local builtin_overrides = self.settings:readSetting("builtin_action_overrides") or {}

    -- 1. Load built-in actions from koassistant/prompts/actions.lua
    if self.Actions then
        for _, context in ipairs(Constants.getAllContexts()) do
            local builtin_actions = self.Actions.getForContext(context)
            for _, action in ipairs(builtin_actions) do
                local key = context .. ":" .. action.id
                local action_data = self:copyAction(action)
                action_data.enabled = not disabled_actions[key]
                action_data.source = "builtin"
                -- Preserve original context for compound contexts (both)
                action_data.original_context = action.context

                -- Apply user overrides for built-in actions
                local override = builtin_overrides[key]
                if override then
                    action_data.has_override = true
                    -- Apply each override field
                    -- false = "Global (use setting)" picked over a behavior the
                    -- built-in ships (B914): the action follows the global one
                    if override.behavior_variant ~= nil then
                        action_data.behavior_variant = override.behavior_variant or nil
                    end
                    if override.behavior_override then
                        action_data.behavior_override = override.behavior_override
                    end
                    if override.temperature then
                        action_data.temperature = override.temperature
                    end
                    if override.extended_thinking then
                        action_data.extended_thinking = override.extended_thinking
                    end
                    if override.thinking_budget then
                        action_data.thinking_budget = override.thinking_budget
                    end
                    if override.provider then
                        action_data.provider = override.provider
                    end
                    if override.model then
                        action_data.model = override.model
                    end
                    -- Reasoning (2026-08-18): "global" CLEARS a built-in's pin
                    -- (nil in the merged action = follow the global stance).
                    -- nil cannot be stored in the override table, so without a
                    -- sentinel an action whose built-in pins reasoning_config
                    -- (xray, quiz, recap, summarize...) could never be set back
                    -- to Global from the GUI. model_tier "none" precedent.
                    if override.reasoning_config ~= nil then
                        if override.reasoning_config == "global" then
                            action_data.reasoning_config = nil
                        else
                            action_data.reasoning_config = override.reasoning_config
                        end
                    end
                    if override.skip_language_instruction ~= nil then
                        action_data.skip_language_instruction = override.skip_language_instruction
                    end
                    if override.skip_domain ~= nil then
                        action_data.skip_domain = override.skip_domain
                    end
                    -- Model tier override (item 18e): a tier name/"fastest" sets the
                    -- hint; "none" CLEARS a built-in's default hint (nil in the
                    -- override table can't be told apart from "absent" — same
                    -- sentinel shape as skip_background/domain below)
                    if override.model_tier ~= nil then
                        if override.model_tier == "none" then
                            action_data.model_tier = nil
                        else
                            action_data.model_tier = override.model_tier
                        end
                    end
                    -- Background override (tri-state: true/false/"domain" sentinel —
                    -- a nil in the override table can't be told apart from "absent",
                    -- same shape as the web-search override above)
                    if override.skip_background ~= nil then
                        if override.skip_background == "domain" then
                            action_data.skip_background = nil  -- Reset to follow skip_domain
                        else
                            action_data.skip_background = override.skip_background
                        end
                    end
                    if override.domain ~= nil then
                        if override.domain == "global" then
                            action_data.domain = nil
                        else
                            action_data.domain = override.domain
                        end
                    end
                    if override.include_book_context ~= nil then
                        action_data.include_book_context = override.include_book_context
                    end
                    -- Takes the Quick preset (R6, 2026-10-20): the editor's checkbox
                    if override.accept_quick_answer ~= nil then
                        action_data.accept_quick_answer = override.accept_quick_answer
                    end
                    -- Context extraction flag overrides
                    if override.use_book_text ~= nil then
                        action_data.use_book_text = override.use_book_text
                    end
                    if override.use_highlights ~= nil then
                        action_data.use_highlights = override.use_highlights
                    end
                    if override.use_annotations ~= nil then
                        action_data.use_annotations = override.use_annotations
                    end
                    if override.use_reading_progress ~= nil then
                        action_data.use_reading_progress = override.use_reading_progress
                    end
                    if override.use_reading_stats ~= nil then
                        action_data.use_reading_stats = override.use_reading_stats
                    end
                    if override.use_advanced_stats ~= nil then
                        action_data.use_advanced_stats = override.use_advanced_stats
                    end
                    if override.use_notebook ~= nil then
                        action_data.use_notebook = override.use_notebook
                    end
                    if override.use_library ~= nil then
                        action_data.use_library = override.use_library
                    end
                    -- Web search override (tri-state: true/false/"global")
                    if override.enable_web_search ~= nil then
                        if override.enable_web_search == "global" then
                            action_data.enable_web_search = nil  -- Reset to follow global
                        else
                            action_data.enable_web_search = override.enable_web_search
                        end
                    end
                    -- View mode overrides
                    if override.compact_view ~= nil then
                        action_data.compact_view = override.compact_view
                    end
                    if override.dictionary_view ~= nil then
                        action_data.dictionary_view = override.dictionary_view
                    end
                    if override.translate_view ~= nil then
                        action_data.translate_view = override.translate_view
                    end
                    if override.minimal_buttons ~= nil then
                        action_data.minimal_buttons = override.minimal_buttons
                    end
                end

                table.insert(self.actions_cache[context], action_data)
            end
        end
    end

    -- 2. Load custom actions from custom_actions.lua. A file that fails to
    -- load (a syntax error, a runtime error, no list returned) is recorded
    -- (B607): the list readers keep its actions' menu placements that round
    -- instead of pruning them for good, and the first interaction says so
    -- (main.lua ensureInitialized reads customActionsError).
    self.custom_actions_error = nil
    local custom_actions_path = self:getCustomActionsPath()
    if custom_actions_path then
        local ok, custom_actions = pcall(dofile, custom_actions_path)
        if ok and type(custom_actions) == "table" then
            logger.dbg("ActionService: Loading custom actions from custom_actions.lua")
            local ids = ActionService.fileIds(custom_actions, function(name)
                for _idx, context in ipairs(Constants.getAllContexts()) do
                    if self.Actions and self.Actions[context] and self.Actions[context][name] then return true end
                end
                return (self.Actions and self.Actions.special and self.Actions.special[name]) ~= nil
            end)
            for i, action in ipairs(custom_actions) do
                self:addCustomAction(ids[i], action, "config", disabled_actions)
            end
        elseif ok then
            self.custom_actions_error = { kind = "nolist" }
            logger.warn("ActionService: custom_actions.lua returned no list of actions")
        else
            -- the error names the file by its full path: the file name is enough
            local detail = (tostring(custom_actions):gsub("^.-custom_actions%.lua:", "custom_actions.lua:"))
            self.custom_actions_error = { kind = "load", detail = detail }
            logger.warn("ActionService: custom_actions.lua was not loaded: " .. detail)
        end
    end

    -- 2.5. Migrate custom actions (infer open book flags from prompt text)
    -- This ensures actions created before flag inference was added get their flags set
    self:migrateCustomActionsOpenBookFlags()

    -- 3. Load UI-created actions from settings. Each is known by the id kept
    -- in its own record (B576), never by its place in the list
    local ui_actions = self:storedUserActions()
    logger.dbg("ActionService: Loading " .. #ui_actions .. " UI-created actions")
    for _idx, action in ipairs(ui_actions) do
        if type(action) == "table" then
            self:addCustomAction(action.id, action, "ui", disabled_actions)
        end
    end

    -- Log summary
    self:logLoadSummary()
end

-- Copy action with all fields
function ActionService:copyAction(action)
    local copy = {}
    for k, v in pairs(action) do
        if type(v) == "table" then
            copy[k] = {}
            for k2, v2 in pairs(v) do
                copy[k][k2] = v2
            end
        else
            copy[k] = v
        end
    end
    return copy
end

-- Add a custom action to the cache
function ActionService:addCustomAction(id, action, source, disabled_actions)
    -- No context field (B522): expandContexts(nil) yields nothing, so the loop
    -- below ran zero times and the action vanished without a word
    if action.context == nil then
        logger.warn("ActionService: custom action " .. tostring(action.text or id)
            .. " skipped: no context field (highlight, book, library or general)")
        return
    end
    local contexts = self:expandContexts(action.context)

    for _idx, context in ipairs(contexts) do
        if not self.actions_cache[context] then
            -- An unknown context (the old sample documented "all") used to stop
            -- every action from loading (B422); the action is skipped instead.
            logger.warn("ActionService: custom action " .. tostring(action.text or id)
                .. " skipped: unknown context " .. tostring(context))
        else
            local key = context .. ":" .. id
            local action_data = self:copyAction(action)
            action_data.id = id
            action_data.enabled = not disabled_actions[key]
            action_data.source = source
            action_data.builtin = false
            -- Preserve original context for compound contexts (both)
            action_data.original_context = action.context
            table.insert(self.actions_cache[context], action_data)
        end
    end
end

-- Expand context specifiers to array
-- Delegates to Constants.expandContext() for single source of truth
function ActionService:expandContexts(context)
    return Constants.expandContext(context)
end

-- Log summary of loaded actions
function ActionService:logLoadSummary()
    local counts = {}
    for context, actions in pairs(self.actions_cache) do
        counts[context] = #actions
    end
    logger.dbg(string.format(
        "ActionService: Loaded %d highlight, %d book, %d library, %d general actions",
        counts.highlight or 0,
        counts.book or 0,
        counts.library or 0,
        counts.general or 0
    ))
end

-- Migrate custom actions to infer open book flags from prompt text
-- This runs once per session to fix actions created before flag inference was added
-- SECURITY: Never infers double-gated flags - those require explicit user checkbox
-- @return boolean: true if any actions were migrated
function ActionService:migrateCustomActionsOpenBookFlags()
    if not self.Actions or not self.Actions.inferOpenBookFlags then
        return false
    end

    local custom_actions = self.settings:readSetting("custom_actions") or {}
    if #custom_actions == 0 then
        return false
    end

    local migrated_count = 0
    local open_book_flags = self.Actions.OPEN_BOOK_FLAGS or {}

    -- Build lookup table for double-gated flags (must never be auto-inferred)
    local double_gated = {}
    for _, flag in ipairs(self.Actions.DOUBLE_GATED_FLAGS or {}) do
        double_gated[flag] = true
    end

    for _idx, action in ipairs(custom_actions) do
        -- Check if action already has any open book flags set
        local has_existing_flags = false
        for _, flag in ipairs(open_book_flags) do
            if action[flag] then
                has_existing_flags = true
                break
            end
        end

        -- If no existing flags, try to infer from prompt text
        -- But SKIP double-gated flags - those require explicit user consent
        if not has_existing_flags and action.prompt then
            local inferred = self.Actions.inferOpenBookFlags(action.prompt)
            local flags_added = false
            for flag, value in pairs(inferred) do
                -- Only set non-sensitive flags (e.g., use_reading_progress, use_reading_stats)
                if value and not double_gated[flag] then
                    action[flag] = true
                    flags_added = true
                end
            end
            if flags_added then
                migrated_count = migrated_count + 1
            end
        end
    end

    if migrated_count > 0 then
        self.settings:saveSetting("custom_actions", custom_actions)
        self.settings:flush()
        logger.info("ActionService: Migrated " .. migrated_count .. " custom action(s) with inferred open book flags")
    end

    return migrated_count > 0
end

-- Set action enabled state
-- Handles compound contexts (all, both) by expanding to individual contexts
function ActionService:setActionEnabled(context, action_id, enabled)
    local disabled_actions = self.settings:readSetting("disabled_actions") or {}

    -- Expand compound contexts to individual contexts
    local contexts = self:expandContexts(context)

    for _, ctx in ipairs(contexts) do
        local key = ctx .. ":" .. action_id
        if enabled then
            disabled_actions[key] = nil
        else
            disabled_actions[key] = true
        end
    end

    self.settings:saveSetting("disabled_actions", disabled_actions)
    self.settings:flush()

    -- Invalidate cache
    self.actions_cache = nil
end

-- ============================================================
-- The ids of the reader's own actions (B576)
-- ============================================================
-- An action made in the app keeps its id in its own record. The id used to
-- be the action's place in the list ("ui_<n>"), so deleting one handed the
-- next one's menu placements, on/off state and gestures to another action.
-- Nothing that names an action by its id had to change for this: an action
-- from before keeps "ui_<n>" for good, as a name and no longer as a place,
-- and a new one gets the time and a random number, as a chat's and a pin's
-- id is, so that two devices never make the same one.

--- Whether a stored record's id is one of ours.
local function usableId(id)
    return type(id) == "string" and id:match("^ui_[%w_]+$") ~= nil
end
ActionService.usableId = usableId

--- An id for a new app-made action. `taken` = a set of ids in use.
function ActionService.mintId(taken)
    local id
    repeat
        id = "ui_" .. os.time() .. "_" .. math.random(100000, 999999)
    until not (taken and taken[id])
    return id
end

--- Gives every record of the stored list an id of its own, in the record,
--- and returns true when one changed (the caller saves). A list in which no
--- record has an id is from before ids were kept (an update, an older backup
--- restored): each record gets the id its place gave it until then, the one
--- every menu list, gesture and saved result names it by. In a list that has
--- ids, a record without one, or with one an earlier record holds, is a
--- newcomer and gets a new id: it never takes over what names another action.
function ActionService.ensureIds(list)
    if type(list) ~= "table" then return false end
    local changed, any = false, false
    for _idx, record in ipairs(list) do
        if type(record) == "table" and usableId(record.id) then
            any = true
            break
        end
    end
    if not any then
        for i, record in ipairs(list) do
            if type(record) == "table" then
                record.id = "ui_" .. i
                changed = true
            end
        end
        return changed
    end
    local taken = {}
    for _idx, record in ipairs(list) do
        if type(record) == "table" and usableId(record.id) then taken[record.id] = true end
    end
    local seen = {}
    for _idx, record in ipairs(list) do
        if type(record) == "table" then
            if not usableId(record.id) or seen[record.id] then
                record.id = ActionService.mintId(taken)
                taken[record.id] = true
                changed = true
            end
            seen[record.id] = true
        end
    end
    return changed
end

--- The ids of custom_actions.lua's actions, in the file's order. An action
--- that names itself there (`id = "news"`) is "config_news" wherever it
--- stands in the file. One that does not is "config_<its position>", as
--- every action of the file was before: reordering the file hands that id to
--- another action. A name is letters, digits and underscores and starts with
--- a letter (so it is never a position). One that is not a name, one an
--- earlier action of the file holds, and one that is a built-in action's id
--- (the line left in a copied definition, which never counted) is ignored:
--- that action keeps its position id.
--- @param is_builtin function|nil name -> true when a built-in action has that id
function ActionService.fileIds(list, is_builtin)
    local ids, named = {}, {}
    for i, action in ipairs(list) do
        local id = "config_" .. i
        local name = type(action) == "table" and action.id or nil
        if name ~= nil then
            if type(name) ~= "string" or #name > 40 or not name:match("^%a[%w_]*$") then
                logger.warn("ActionService: custom_actions.lua, action " .. i
                    .. ": its id is not a name (letters, digits, underscores, a letter first); it keeps its position id")
            elseif named[name] then
                logger.warn("ActionService: custom_actions.lua, action " .. i
                    .. ": an earlier action has the same id; it keeps its position id")
            elseif is_builtin and is_builtin(name) then
                logger.dbg("ActionService: custom_actions.lua, action " .. i
                    .. ": its id is a built-in action's; it keeps its position id")
            else
                named[name] = true
                id = "config_" .. name
            end
        end
        ids[i] = id
    end
    return ids
end

--- Whether an id is only a place in custom_actions.lua ("config_<n>", the
--- id of a file action that names none of its own). It comes to mean
--- another action when the file changes, so a stored record that kept one
--- is read by the action's name beside it.
function ActionService.isFilePlace(id)
    return type(id) == "string" and id:match("^config_%d+$") ~= nil
end

--- The stored list of app-made actions, every record with its id. A record
--- that had none is given one and the list is saved at once: an id that is
--- not on disk would be a position again at the next start.
function ActionService:storedUserActions()
    local list = self.settings:readSetting("custom_actions")
    if type(list) ~= "table" then return {} end
    if ActionService.ensureIds(list) then
        self.settings:saveSetting("custom_actions", list)
        self.settings:flush()
    end
    return list
end

--- The stored record of one app-made action (the record itself, not the
--- registry's copy), or nil.
function ActionService:getUserAction(id)
    for _idx, record in ipairs(self:storedUserActions()) do
        if type(record) == "table" and record.id == id then return record end
    end
    return nil
end

--- Add an app-made action. Returns the id it was given.
function ActionService:addUserAction(action_data)
    local custom_actions = self:storedUserActions()
    local taken = {}
    for _idx, record in ipairs(custom_actions) do
        if type(record) == "table" then taken[record.id] = true end
    end
    action_data.id = ActionService.mintId(taken)
    table.insert(custom_actions, action_data)
    self.settings:saveSetting("custom_actions", custom_actions)
    self.settings:flush()
    self.actions_cache = nil
    return action_data.id
end

--- Replace the stored record of the app-made action with that id (the id
--- stays). Returns false when no action has it.
function ActionService:updateUserAction(id, action_data)
    local custom_actions = self:storedUserActions()
    for i, record in ipairs(custom_actions) do
        if type(record) == "table" and record.id == id then
            action_data.id = id
            custom_actions[i] = action_data
            self.settings:saveSetting("custom_actions", custom_actions)
            self.settings:flush()
            self.actions_cache = nil
            return true
        end
    end
    return false
end

-- The settings lists that name actions by id, beside the input windows' own
-- (ActionService.getInputContextKeys): a deleted action is taken out of each
local ID_LIST_KEYS = {
    "highlight_menu_actions", "_dismissed_highlight_menu_actions",
    "dictionary_popup_actions", "_dismissed_dictionary_popup_actions",
    "general_menu_actions", "_dismissed_general_menu_actions",
    "quick_actions_list", "_dismissed_quick_actions",
    "file_browser_actions", "_dismissed_file_browser_actions",
}
local ID_LIST_FEATURES = {
    "minimal_popup_actions", "auto_note_actions", "anki_export_actions",
    "selection_menu_actions", "selection_menu_order",
}

--- Takes everything that names a deleted action by its id out of the
--- settings: its on/off state, its gesture-menu entries and its place in
--- every menu list. Nothing of another action is touched. Returns the
--- gesture-menu keys dropped ("<context>:<id>"), so the caller can take
--- KOReader's own bindings to their dispatcher ids down too (B609). The
--- caller flushes.
function ActionService:forgetId(id)
    local suffix = ":" .. id
    local function namesIt(key)
        return type(key) == "string" and key:sub(-#suffix) == suffix
    end
    -- a list of ids, or of "<context>:<id>" keys: the entry goes, in place
    local function dropFrom(list, matches)
        if type(list) ~= "table" then return false end
        local changed = false
        for i = #list, 1, -1 do
            if matches(list[i]) then
                table.remove(list, i)
                changed = true
            end
        end
        return changed
    end
    local function isIt(entry) return entry == id end

    local disabled = self.settings:readSetting("disabled_actions")
    if type(disabled) == "table" then
        local gone = {}
        for key in pairs(disabled) do
            if namesIt(key) then gone[#gone + 1] = key end
        end
        for _idx, key in ipairs(gone) do disabled[key] = nil end
        if #gone > 0 then self.settings:saveSetting("disabled_actions", disabled) end
    end

    local keys = {}
    for _idx, key in ipairs(ID_LIST_KEYS) do keys[#keys + 1] = key end
    for _idx, key in ipairs(ActionService.getInputContextKeys()) do keys[#keys + 1] = key end
    for _idx, key in ipairs(keys) do
        local list = self.settings:readSetting(key)
        if dropFrom(list, isIt) then self.settings:saveSetting(key, list) end
    end
    local dismissed_gestures = self.settings:readSetting("_dismissed_gesture_actions")
    if dropFrom(dismissed_gestures, namesIt) then
        self.settings:saveSetting("_dismissed_gesture_actions", dismissed_gestures)
    end

    local dropped = {}
    local features = self.settings:readSetting("features")
    if type(features) == "table" then
        local changed = false
        if type(features.gesture_actions) == "table" then
            for key in pairs(features.gesture_actions) do
                if namesIt(key) then dropped[#dropped + 1] = key end
            end
            table.sort(dropped)
            for _idx, key in ipairs(dropped) do
                features.gesture_actions[key] = nil
            end
            changed = #dropped > 0
        end
        for _idx, key in ipairs(ID_LIST_FEATURES) do
            if dropFrom(features[key], isIt) then changed = true end
        end
        -- (what a tap on it took of the text, for all books: kept_source.lua)
        if type(features.action_sources) == "table" and features.action_sources[id] ~= nil then
            features.action_sources[id] = nil
            changed = true
        end
        if changed then self.settings:saveSetting("features", features) end
    end
    return dropped
end

--- Delete the app-made action with that id, and everything that names it
--- (forgetId). The other actions keep their ids, so nothing of theirs moves
--- (B576). Returns the record removed and the gesture-menu keys dropped; nil
--- when no action has the id.
function ActionService:deleteUserAction(id)
    local custom_actions = self:storedUserActions()
    local index
    for i, record in ipairs(custom_actions) do
        if type(record) == "table" and record.id == id then
            index = i
            break
        end
    end
    if not index then return nil end
    local removed = table.remove(custom_actions, index)
    self.settings:saveSetting("custom_actions", custom_actions)
    local dropped = self:forgetId(id)
    self.settings:flush()
    self.actions_cache = nil
    return removed, dropped
end

-- Get the behavior variant setting
function ActionService:getBehaviorVariant()
    local features = self.settings:readSetting("features") or {}
    return features.selected_behavior or "standard"
end

-- Build user message for an action
-- @param action: Action definition
-- @param context_type: "highlight", "book", "library", "general"
-- @param data: Context data for variable substitution
-- @return string: Rendered user message
function ActionService:buildUserMessage(action, context_type, data)
    -- Custom actions have prompt directly
    local prompt_text = action.prompt
    if prompt_text then
        if self.Templates then
            local variables = self.Templates.buildVariables(context_type, data)
            return self.Templates.substitute(prompt_text, variables)
        else
            return prompt_text
        end
    end

    -- Built-in actions use template reference
    if action.template and self.Templates then
        return self.Templates.renderForAction(action, context_type, data)
    end

    return ""
end

-- Build system prompts for Anthropic (structured array)
--
-- NEW ARCHITECTURE (v0.5):
--   System array contains only: behavior (or none) + domain [CACHED]
--   Action can override behavior via behavior_variant or behavior_override
--
-- @param config: {
--   action: Action definition (optional),
--   domain_context: Domain context string (optional),
-- }
-- @return table: Array of content blocks for Anthropic system parameter
function ActionService:buildAnthropicSystem(config)
    config = config or {}

    if not self.SystemPrompts then
        -- Fallback if module not loaded
        return {{
            type = "text",
            text = "You are a helpful assistant.",
        }}
    end

    -- Get behavior settings from action (if any) or use global
    local behavior_variant = nil
    local behavior_override = nil

    if config.action then
        behavior_variant = config.action.behavior_variant
        behavior_override = config.action.behavior_override
    end

    -- Get global setting as fallback
    local global_variant = self:getBehaviorVariant()

    -- Get language settings (auto-detects from KOReader when empty)
    local features = self.settings:readSetting("features") or {}
    local interaction_languages = features.interaction_languages  -- New array format
    local user_languages = features.user_languages or ""  -- Old string format (backward compat)
    local primary_language = features.primary_language  -- Optional override
    local custom_ai_behavior = features.custom_ai_behavior  -- Custom behavior text

    return self.SystemPrompts.buildAnthropicSystemArray({
        behavior_variant = behavior_variant,
        behavior_override = behavior_override,
        global_variant = global_variant,
        domain_context = config.domain_context,
        enable_caching = true,
        interaction_languages = interaction_languages,
        user_languages = user_languages,
        primary_language = primary_language,
        custom_ai_behavior = custom_ai_behavior,
    })
end

-- Build flattened system prompt for non-Anthropic providers
--
-- NEW ARCHITECTURE (v0.5):
--   Only includes behavior (or none) + domain
--   Action can override behavior via behavior_variant or behavior_override
--
-- @param config: Same as buildAnthropicSystem
-- @return string: Combined system prompt
function ActionService:buildFlattenedSystem(config)
    config = config or {}

    if not self.SystemPrompts then
        return "You are a helpful assistant."
    end

    -- Get behavior settings from action (if any) or use global
    local behavior_variant = nil
    local behavior_override = nil

    if config.action then
        behavior_variant = config.action.behavior_variant
        behavior_override = config.action.behavior_override
    end

    -- Get global setting as fallback
    local global_variant = self:getBehaviorVariant()

    -- Get language settings (auto-detects from KOReader when empty)
    local features = self.settings:readSetting("features") or {}
    local interaction_languages = features.interaction_languages  -- New array format
    local user_languages = features.user_languages or ""  -- Old string format (backward compat)
    local primary_language = features.primary_language  -- Optional override
    local custom_ai_behavior = features.custom_ai_behavior  -- Custom behavior text

    return self.SystemPrompts.buildFlattenedPrompt({
        behavior_variant = behavior_variant,
        behavior_override = behavior_override,
        global_variant = global_variant,
        domain_context = config.domain_context,
        interaction_languages = interaction_languages,
        user_languages = user_languages,
        primary_language = primary_language,
        custom_ai_behavior = custom_ai_behavior,
    })
end

-- Get API parameters for an action
-- @param action: Action definition
-- @param defaults: Default parameters from config
-- @return table: Merged API parameters
function ActionService:getApiParams(action, defaults)
    defaults = defaults or {}
    local params = {}

    -- Start with defaults
    for k, v in pairs(defaults) do
        params[k] = v
    end

    -- Override with action-specific params
    if action and action.api_params then
        for k, v in pairs(action.api_params) do
            params[k] = v
        end
    end

    return params
end

-- Check if action requirements are met
function ActionService:checkRequirements(action, metadata)
    if self.Actions then
        return self.Actions.checkRequirements(action, metadata)
    end

    -- Fallback: no requirements to check
    return true
end

-- Path helpers
function ActionService:getPluginDir()
    return require("koassistant.core.paths").ROOT
end

function ActionService:getCustomActionsPath()
    local plugin_dir = self:getPluginDir()
    local path = plugin_dir .. "custom_actions.lua"

    local f = io.open(path, "r")
    if f then
        f:close()
        return path
    end
    return nil
end

--- Why custom_actions.lua did not load at the last load (B607), or nil:
--- { kind = "load", detail = "custom_actions.lua:12: …" } | { kind = "nolist" }
function ActionService:customActionsError()
    if not self.actions_cache then
        self:loadActions()
    end
    return self.custom_actions_error
end

-- Initialize the service
function ActionService:initialize()
    self:init()
end

-- Get template text for a template ID
function ActionService:getTemplateText(template_id)
    if self.Templates and self.Templates.get then
        return self.Templates.get(template_id)
    end
    return nil
end

-- Adapter: getAllPrompts -> getAllActions (used by dialogs.lua, prompts_manager.lua)
-- @param has_open_book: Whether a book is currently open (for filtering requires_open_book actions)
function ActionService:getAllPrompts(context, include_disabled, has_open_book)
    return self:getAllActions(context, include_disabled, has_open_book)
end

-- Adapter: getPrompt -> getAction (used by dialogs.lua)
function ActionService:getPrompt(context, prompt_id)
    return self:getAction(context, prompt_id)
end

-- ============================================================
-- Highlight Menu Quick Actions
-- ============================================================

-- Build default action list from flags on action definitions
-- Scans highlight (and special) actions for the given flag field
-- Flag value is a number used for sort order
local function buildDefaultFromFlags(actions_module, flag_field)
    local result = {}
    if not actions_module then return result end
    -- Scan highlight actions
    if actions_module.highlight then
        for _id, action in pairs(actions_module.highlight) do
            if action[flag_field] then
                table.insert(result, { id = action.id, order = action[flag_field] })
            end
        end
    end
    -- Scan special actions (translate, etc.)
    if actions_module.special then
        for _id, action in pairs(actions_module.special) do
            if action[flag_field] then
                table.insert(result, { id = action.id, order = action[flag_field] })
            end
        end
    end
    table.sort(result, function(a, b) return a.order < b.order end)
    local ids = {}
    for _i, item in ipairs(result) do
        table.insert(ids, item.id)
    end
    return ids
end

-- An id of a file-defined action while custom_actions.lua failed to load
-- (B607): every list reader keeps it that round, so a syntax error in the
-- file does not strip its actions from every menu for good
local function keptWhileFileBroken(service, id)
    return service.custom_actions_error ~= nil and type(id) == "string" and id:match("^config_[%w_]+$") ~= nil
end

--- Where an action goes that is added at the end of a menu's list: after the
--- others, before the buttons that stand after the actions (`after_actions`:
--- Chat/Action last, Add to Notebook before it) as far as those still are last.
--- @param actions table  the list's actions, in their order
--- @param action table|nil  the one that is added
--- @return number its place
function ActionService.endPlace(actions, action)
    local rank = action and action.after_actions or 0
    local at = #actions + 1
    while at > 1 and (actions[at - 1].after_actions or 0) > rank do at = at - 1 end
    return at
end

local function endPlaceOf(service, ids, action)
    local actions = {}
    for i, id in ipairs(ids) do actions[i] = service:getAction("highlight", id) or {} end
    return ActionService.endPlace(actions, action)
end

-- Process a saved action list: prune stale IDs and inject new flagged defaults
-- Returns the processed list (may be modified) and whether changes were made
local function processActionList(service, saved, flag_field, dismissed_key)
    local dismissed = service.settings:readSetting(dismissed_key) or {}
    local dismissed_set = {}
    for _i, id in ipairs(dismissed) do dismissed_set[id] = true end

    -- Prune stale IDs (actions that no longer exist)
    local pruned = {}
    for _i, id in ipairs(saved) do
        if service:getAction("highlight", id) or keptWhileFileBroken(service, id) then
            table.insert(pruned, id)
        end
    end

    -- Build set of current IDs for quick lookup
    local current_set = {}
    for _i, id in ipairs(pruned) do current_set[id] = true end

    -- Inject new flagged defaults not in list and not dismissed
    local defaults = buildDefaultFromFlags(service.Actions, flag_field)
    for _i, id in ipairs(defaults) do
        if not current_set[id] and not dismissed_set[id] then
            local action = service:getAction("highlight", id)
            local last = endPlaceOf(service, pruned, action)
            table.insert(pruned, math.min(action and action[flag_field] or last, last), id)
            current_set[id] = true
        end
    end

    return pruned
end

-- Add an id to a menu list: the model button goes first, among KOAssistant's
-- buttons, the Quick Answer button after it (first where the model button is
-- not in the list); everything else goes to the end (endPlace)
local function insertMember(service, list, action_id)
    local action = service:getAction("highlight", action_id)
    if action and action.goes_first then
        table.insert(list, 1, action_id)
    elseif action and action.goes_after then
        local at = 0
        for i, id in ipairs(list) do
            if id == action.goes_after then at = i end
        end
        table.insert(list, at + 1, action_id)
    else
        table.insert(list, endPlaceOf(service, list, action), action_id)
    end
end

--- Chat/Action and Add to Notebook had switches of their own until v0.27 (Show
--- Chat/Action button, Show Add to Notebook button) and stood after the list's
--- buttons. Their one move into the list (B1037): what the reader had switched
--- on is in it, at the place it had, and what they had off is not. Nobody's
--- menu changes by it. Main.lua's initSettings runs it once.
--- @param settings table  the plugin's settings (the lists are keys of their own there)
--- @param features table  the stored features; the two switches are taken out
function ActionService.adoptHighlightButtons(settings, features)
    local chat = features.show_koassistant_in_highlight ~= false
    local notebook = features.show_notebook_in_highlight == true
    features.show_koassistant_in_highlight, features.show_notebook_in_highlight = nil, nil
    -- As shipped: a list as shipped has it so already, a stored one gets
    -- Chat/Action at its end as it gets any new default (processActionList)
    if chat and not notebook then return end
    local list = settings:readSetting("highlight_menu_actions")
        or buildDefaultFromFlags(require("koassistant.prompts.actions"), "in_highlight_menu")
    for i = #list, 1, -1 do
        if list[i] == "selection_chat" or list[i] == "add_to_notebook" then table.remove(list, i) end
    end
    if notebook then list[#list + 1] = "add_to_notebook" end
    if chat then
        list[#list + 1] = "selection_chat"
    else
        local dismissed = settings:readSetting("_dismissed_highlight_menu_actions") or {}
        dismissed[#dismissed + 1] = "selection_chat"
        settings:saveSetting("_dismissed_highlight_menu_actions", dismissed)
    end
    settings:saveSetting("highlight_menu_actions", list)
end

-- Get ordered list of highlight menu action IDs
function ActionService:getHighlightMenuActions()
    local saved = self.settings:readSetting("highlight_menu_actions")
    if not saved then
        return buildDefaultFromFlags(self.Actions, "in_highlight_menu")
    end
    local processed = processActionList(self, saved, "in_highlight_menu", "_dismissed_highlight_menu_actions")
    -- Always save processed list (handles prune and inject)
    self.settings:saveSetting("highlight_menu_actions", processed)
    return processed
end

-- Check if action is in highlight menu
function ActionService:isInHighlightMenu(action_id)
    local actions = self:getHighlightMenuActions()
    for _, id in ipairs(actions) do
        if id == action_id then return true end
    end
    return false
end

-- Add action to highlight menu (at the end, before Chat/Action; the model
-- button goes first, the Quick Answer button after it)
function ActionService:addToHighlightMenu(action_id)
    local actions = self:getHighlightMenuActions()
    -- Don't add duplicates
    if not self:isInHighlightMenu(action_id) then
        insertMember(self, actions, action_id)
        self.settings:saveSetting("highlight_menu_actions", actions)
        -- Remove from dismissed list if present
        local dismissed = self.settings:readSetting("_dismissed_highlight_menu_actions") or {}
        for i, id in ipairs(dismissed) do
            if id == action_id then
                table.remove(dismissed, i)
                self.settings:saveSetting("_dismissed_highlight_menu_actions", dismissed)
                break
            end
        end
        self.settings:flush()
    end
end

-- Remove action from highlight menu
function ActionService:removeFromHighlightMenu(action_id)
    local actions = self:getHighlightMenuActions()
    for i, id in ipairs(actions) do
        if id == action_id then
            table.remove(actions, i)
            self.settings:saveSetting("highlight_menu_actions", actions)
            -- Add to dismissed list so it won't be auto-injected again
            local dismissed = self.settings:readSetting("_dismissed_highlight_menu_actions") or {}
            table.insert(dismissed, action_id)
            self.settings:saveSetting("_dismissed_highlight_menu_actions", dismissed)
            self.settings:flush()
            return
        end
    end
end

-- Move action in highlight menu order
function ActionService:moveHighlightMenuAction(action_id, direction)
    local actions = self:getHighlightMenuActions()
    for i, id in ipairs(actions) do
        if id == action_id then
            local new_index = direction == "up" and i - 1 or i + 1
            if new_index >= 1 and new_index <= #actions then
                actions[i], actions[new_index] = actions[new_index], actions[i]
                self.settings:saveSetting("highlight_menu_actions", actions)
                self.settings:flush()
            end
            return
        end
    end
end

-- Get full action objects for highlight menu (resolved, in order)
-- @param has_open_book: boolean indicating if a book is currently open (for filtering)
-- @param document_path: optional string path to check cache requirements
function ActionService:getHighlightMenuActionObjects(has_open_book, document_path)
    local action_ids = self:getHighlightMenuActions()
    local result = {}
    local metadata = { has_open_book = has_open_book }
    for _, id in ipairs(action_ids) do
        local action = self:getAction("highlight", id)
        if action and action.enabled and self.Actions.checkRequirements(action, metadata) then
            local include = true
            if action.requires_xray_cache and document_path then
                local ActionCache = require("koassistant.artifacts.action_cache")
                if not ActionCache.hasAnyXray(document_path) then
                    include = false
                end
            end
            if include then
                table.insert(result, action)
            end
        end
    end
    return result
end

-- Get all highlight context actions with their menu inclusion state
-- Returns array of { action, in_menu, menu_position }
-- Used by the highlight menu manager UI
function ActionService:getAllHighlightActionsWithMenuState()
    -- Get all highlight-context actions (including from 'both' contexts)
    local all_actions = self:getAllActions("highlight", true)  -- Include disabled
    local menu_ids = self:getHighlightMenuActions()

    -- Create lookup for menu positions
    local menu_positions = {}
    for i, id in ipairs(menu_ids) do
        menu_positions[id] = i
    end

    local result = {}
    for _, action in ipairs(all_actions) do
        -- (a button of the dictionary popup alone is no member of this menu)
        if not action.popup_only then
            table.insert(result, {
                action = action,
                in_menu = menu_positions[action.id] ~= nil,
                menu_position = menu_positions[action.id],
            })
        end
    end

    -- Sort: menu items first (by position), then non-menu items (alphabetically)
    table.sort(result, membershipFirstComparator("in_menu", "menu_position"))

    return result
end

-- Toggle action inclusion in highlight menu
-- Returns: true if now in menu, false if removed from menu
function ActionService:toggleHighlightMenuAction(action_id)
    if self:isInHighlightMenu(action_id) then
        self:removeFromHighlightMenu(action_id)
        return false
    else
        self:addToHighlightMenu(action_id)
        return true
    end
end

-- ============================================================
-- Selection Menu Actions (B824): the action rows of the menu that text
-- selected inside a window gets. One list, read here and by the menu itself
-- (ChatGPTViewer.selectionActionRows); `features.selection_menu_actions`,
-- nil = the menu follows the Minimal Popup's list (Translate first) or,
-- with `features.selection_menu_follows = "highlight"`, the highlight
-- menu's list in its order (B904).
-- ============================================================

-- Whether an action can be a row of that menu: a highlight action that is a
-- request and runs on the selected text alone (nothing to type, no button
-- that is no action)
function ActionService.fitsSelectionMenu(action)
    return type(action) == "table" and action.id ~= nil
        and (action.original_context or action.context) == "highlight"
        and not action.local_handler and not action.requires_input
        and not action.menu_button
end

--- Whether an action of the highlight menu can run on a picture of the page
--- (B085) as it runs on a selection. The dictionary family and the AI Wiki are
--- about a word or a term: on a picture of just that.
--- @param record table|nil  the picture's (pictures.lua)
function ActionService.takesPicture(action, record)
    if not ActionService.fitsSelectionMenu(action) then return false end
    if not (action.compact_view or action.dictionary_view or action.id == "wiki") then return true end
    return require("koassistant.request.pictures").isFewWords(record)
end

-- The menu's action ids in their order, and what the list follows: "popup"
-- (the Minimal Popup's actions, as shipped), "highlight" (the highlight
-- menu's, B904) or false (the reader's own list). The Minimal Popup's list
-- is followed as Translate, then the popup's other actions by name; the
-- highlight menu's as its actions that can be a row here, in its order.
-- Either way the reader may have moved rows: the order is then theirs
-- (`features.selection_menu_order`) and the list still follows (B858: what
-- is in the menu and where it stands are two things).
function ActionService:getSelectionMenuActions()
    local f = self.settings:readSetting("features") or {}
    local list, following = Constants.resolveSelectionMenuList(f.selection_menu_actions, f.minimal_popup_actions)
    if following then following = f.selection_menu_follows == "highlight" and "highlight" or "popup" end
    if following == "highlight" then
        -- (a list of its own: the highlight menu's is the settings' table)
        list = {}
        for _idx, id in ipairs(self:getHighlightMenuActions()) do
            if ActionService.fitsSelectionMenu(self:getAction("highlight", id)) then
                list[#list + 1] = id
            end
        end
    elseif following and #list > 2 then
        local names, rest = {}, {}
        for i = 2, #list do
            local action = self:getAction("highlight", list[i])
            names[list[i]] = ((action and action.text) or list[i]):lower()
            rest[#rest + 1] = list[i]
        end
        table.sort(rest, function(a, b)
            if names[a] == names[b] then return a < b end
            return names[a] < names[b]
        end)
        for i, id in ipairs(rest) do list[i + 1] = id end
    end
    if following and type(f.selection_menu_order) == "table" then
        -- ("Chat/Action" stands where the reader's order puts it)
        for _idx, id in ipairs(f.selection_menu_order) do
            if id == Constants.SELECTION_MENU_CHAT_ID then
                list[#list + 1] = id
                break
            end
        end
        list = Constants.orderedBy(list, f.selection_menu_order)
    end
    -- "Chat/Action" (step 3): there unless its own switch is off, where
    -- the reader's list puts it, else last
    local chat_id, at = Constants.SELECTION_MENU_CHAT_ID, nil
    for i, id in ipairs(list) do
        if id == chat_id then at = i break end
    end
    if f.selection_menu_chat == false then
        if at then table.remove(list, at) end
    elseif not at then
        list[#list + 1] = chat_id
    end
    return list, following
end

-- Whether an action has a row in the menu now
function ActionService:isInSelectionMenu(action_id)
    for _idx, id in ipairs((self:getSelectionMenuActions())) do
        if id == action_id then return true end
    end
    return false
end

-- The row "Chat/Action" as the manager lists it (no action: a row of the
-- menu that opens the input window on the selection; the manager and the
-- menu word it)
function ActionService.selectionMenuChatRow()
    return { id = Constants.SELECTION_MENU_CHAT_ID, menu_row = true }
end

-- Every action that can be a row, with its place in the menu
-- Returns array of { action, in_menu, menu_position }, and whether the list follows
function ActionService:getAllHighlightActionsWithSelectionMenuState()
    local menu_ids, following = self:getSelectionMenuActions()
    local positions = {}
    for i, id in ipairs(menu_ids) do positions[id] = i end
    local result = {}
    for _idx, action in ipairs(self:getAllActions("highlight", true) or {}) do
        if ActionService.fitsSelectionMenu(action) then
            table.insert(result, {
                action = action,
                in_menu = positions[action.id] ~= nil,
                menu_position = positions[action.id],
            })
        end
    end
    local chat_id = Constants.SELECTION_MENU_CHAT_ID
    table.insert(result, {
        action = ActionService.selectionMenuChatRow(),
        in_menu = positions[chat_id] ~= nil,
        menu_position = positions[chat_id],
    })
    table.sort(result, membershipFirstComparator("in_menu", "menu_position"))
    -- positions as the manager shows them: 1..n over the rows that exist
    local n = 0
    for _idx, item in ipairs(result) do
        if item.in_menu then
            n = n + 1
            item.menu_position = n
        end
    end
    return result, following
end

-- "Chat/Action" is stored only where the reader moved it: at the end it
-- stands there anyway, and an action added later goes before it.
local function withoutLastChatRow(list)
    if type(list) == "table" and list[#list] == Constants.SELECTION_MENU_CHAT_ID then
        local kept = {}
        for i = 1, #list - 1 do kept[i] = list[i] end
        return kept
    end
    return list
end

-- Write the reader's own list (nil = follow the Minimal Popup's again, in
-- its own order: the shipped state). An own list carries its order, so an
-- order kept for a followed list goes with either; and an own list
-- follows nothing.
function ActionService:setSelectionMenuActions(list)
    local f = self.settings:readSetting("features") or {}
    f.selection_menu_actions = withoutLastChatRow(list)
    f.selection_menu_order = nil
    f.selection_menu_follows = nil
    self.settings:saveSetting("features", f)
    self.settings:flush()
end

-- Follow one of the two lists (B904): "highlight" = the highlight menu's
-- actions in its order, anything else = the Minimal Popup's. The reader's
-- own list and order for this menu go: the menu is the followed list.
function ActionService:setSelectionMenuFollows(which)
    self:setSelectionMenuActions(nil)
    if which == "highlight" then
        local f = self.settings:readSetting("features") or {}
        f.selection_menu_follows = "highlight"
        self.settings:saveSetting("features", f)
        self.settings:flush()
    end
end

-- Write the reader's own ORDER for a list that keeps following the Minimal
-- Popup's or the highlight menu's (B858): rows moved, none added or removed.
function ActionService:setSelectionMenuOrder(list)
    local f = self.settings:readSetting("features") or {}
    f.selection_menu_order = withoutLastChatRow(list)
    self.settings:saveSetting("features", f)
    self.settings:flush()
end

-- Toggle an action's row. A followed list becomes the reader's own at the
-- first change, starting from what the menu shows.
-- Returns: true if now in the menu, false if removed
function ActionService:toggleSelectionMenuAction(action_id)
    -- "Chat/Action" has a switch of its own: the list, and whether it
    -- follows the Minimal Popup's, stay as they are
    if action_id == Constants.SELECTION_MENU_CHAT_ID then
        local f = self.settings:readSetting("features") or {}
        local was_off = f.selection_menu_chat == false
        if was_off then
            f.selection_menu_chat = nil   -- on is the default: nothing stored
        else
            f.selection_menu_chat = false
        end
        self.settings:saveSetting("features", f)
        self.settings:flush()
        return was_off
    end
    local list = self:getSelectionMenuActions()
    for i, id in ipairs(list) do
        if id == action_id then
            table.remove(list, i)
            self:setSelectionMenuActions(list)
            return false
        end
    end
    -- (before "Chat/Action" where that still stands last)
    if list[#list] == Constants.SELECTION_MENU_CHAT_ID then
        table.insert(list, #list, action_id)
    else
        list[#list + 1] = action_id
    end
    self:setSelectionMenuActions(list)
    return true
end

-- Move an action's row up or down among the rows the manager shows (an id
-- whose action is gone keeps its place in the stored list and is stepped over).
-- A list that follows another one keeps following: only its order is
-- stored (the maintainer, 2026-12-08: "should follow minimal popup stay
-- checked even if you reorganize them, as long as you dont remove or add?").
function ActionService:moveSelectionMenuAction(action_id, direction)
    local list, following = self:getSelectionMenuActions()
    local shown = {}
    for i, id in ipairs(list) do
        if id == Constants.SELECTION_MENU_CHAT_ID
            or ActionService.fitsSelectionMenu(self:getAction("highlight", id)) then
            shown[#shown + 1] = i
        end
    end
    for k, i in ipairs(shown) do
        if list[i] == action_id then
            local j = shown[direction == "up" and k - 1 or k + 1]
            if j then
                list[i], list[j] = list[j], list[i]
                if following then
                    self:setSelectionMenuOrder(list)
                else
                    self:setSelectionMenuActions(list)
                end
            end
            return
        end
    end
end

-- ============================================================
-- Dictionary Popup Actions (similar to highlight menu)
-- ============================================================

-- Get ordered list of dictionary popup action IDs
function ActionService:getDictionaryPopupActions()
    local saved = self.settings:readSetting("dictionary_popup_actions")
    if not saved then
        return buildDefaultFromFlags(self.Actions, "in_dictionary_popup")
    end
    local processed = processActionList(self, saved, "in_dictionary_popup", "_dismissed_dictionary_popup_actions")
    -- Always save processed list (handles prune and inject)
    self.settings:saveSetting("dictionary_popup_actions", processed)
    return processed
end

-- Check if action is in dictionary popup
function ActionService:isInDictionaryPopup(action_id)
    local actions = self:getDictionaryPopupActions()
    for _i, id in ipairs(actions) do
        if id == action_id then
            return true
        end
    end
    return false
end

-- Add action to dictionary popup (appends to end; the model button goes first)
function ActionService:addToDictionaryPopup(action_id)
    local actions = self:getDictionaryPopupActions()
    -- Don't add duplicates
    if not self:isInDictionaryPopup(action_id) then
        insertMember(self, actions, action_id)
        self.settings:saveSetting("dictionary_popup_actions", actions)
        -- Remove from dismissed list if present
        local dismissed = self.settings:readSetting("_dismissed_dictionary_popup_actions") or {}
        for i, id in ipairs(dismissed) do
            if id == action_id then
                table.remove(dismissed, i)
                self.settings:saveSetting("_dismissed_dictionary_popup_actions", dismissed)
                break
            end
        end
        self.settings:flush()
    end
end

-- Remove action from dictionary popup
function ActionService:removeFromDictionaryPopup(action_id)
    local actions = self:getDictionaryPopupActions()
    for i, id in ipairs(actions) do
        if id == action_id then
            table.remove(actions, i)
            self.settings:saveSetting("dictionary_popup_actions", actions)
            -- Add to dismissed list so it won't be auto-injected again
            local dismissed = self.settings:readSetting("_dismissed_dictionary_popup_actions") or {}
            table.insert(dismissed, action_id)
            self.settings:saveSetting("_dismissed_dictionary_popup_actions", dismissed)
            self.settings:flush()
            return
        end
    end
end

-- Move action in dictionary popup order
function ActionService:moveDictionaryPopupAction(action_id, direction)
    local actions = self:getDictionaryPopupActions()
    for i, id in ipairs(actions) do
        if id == action_id then
            local new_index = direction == "up" and i - 1 or i + 1
            if new_index >= 1 and new_index <= #actions then
                actions[i], actions[new_index] = actions[new_index], actions[i]
                self.settings:saveSetting("dictionary_popup_actions", actions)
                self.settings:flush()
            end
            return
        end
    end
end

-- Get full action objects for dictionary popup (resolved, in order)
-- @param has_open_book: boolean indicating if a book is currently open (for filtering)
-- @param document_path: optional string path to check cache requirements
function ActionService:getDictionaryPopupActionObjects(has_open_book, document_path)
    local action_ids = self:getDictionaryPopupActions()
    local result = {}
    local metadata = { has_open_book = has_open_book }
    for _i, id in ipairs(action_ids) do
        local action = self:getAction("highlight", id)
        if action and action.enabled and self.Actions.checkRequirements(action, metadata) then
            local include = true
            if action.requires_xray_cache and document_path then
                local ActionCache = require("koassistant.artifacts.action_cache")
                if not ActionCache.hasAnyXray(document_path) then
                    include = false
                end
            end
            if include then
                table.insert(result, action)
            end
        end
    end
    return result
end

-- Get all highlight context actions with their dictionary popup inclusion state
-- Returns array of { action, in_popup, popup_position }
-- Used by the dictionary popup manager UI
function ActionService:getAllHighlightActionsWithPopupState()
    -- Get all highlight-context actions (including from 'both' contexts)
    local all_actions = self:getAllActions("highlight", true)  -- Include disabled
    local popup_ids = self:getDictionaryPopupActions()

    -- Create lookup for popup positions
    local popup_positions = {}
    for i, id in ipairs(popup_ids) do
        popup_positions[id] = i
    end

    local result = {}
    for _i, action in ipairs(all_actions) do
        -- (a button of the highlight menu alone is no member of this popup)
        if not action.menu_only then
            table.insert(result, {
                action = action,
                in_popup = popup_positions[action.id] ~= nil,
                popup_position = popup_positions[action.id],
            })
        end
    end

    -- Sort: popup items first (by position), then non-popup items (alphabetically)
    table.sort(result, membershipFirstComparator("in_popup", "popup_position"))

    return result
end

-- Toggle action inclusion in dictionary popup
-- Returns: true if now in popup, false if removed from popup
function ActionService:toggleDictionaryPopupAction(action_id)
    if self:isInDictionaryPopup(action_id) then
        self:removeFromDictionaryPopup(action_id)
        return false
    else
        self:addToDictionaryPopup(action_id)
        return true
    end
end

-- ============================================================
-- General Menu Actions (for general context chat input dialog)
-- ============================================================

-- Build default general menu list from in_general_menu flag
local function buildDefaultGeneralMenuFlags(actions_module)
    local result = {}
    if not actions_module then return result end
    -- Scan general actions
    if actions_module.general then
        for _id, action in pairs(actions_module.general) do
            if action.in_general_menu then
                table.insert(result, { id = action.id, order = action.in_general_menu })
            end
        end
    end
    table.sort(result, function(a, b) return a.order < b.order end)
    local ids = {}
    for _i, item in ipairs(result) do
        table.insert(ids, item.id)
    end
    return ids
end

-- Process general menu list: prune stale IDs and inject new flagged defaults
local function processGeneralMenuList(service, saved)
    local dismissed = service.settings:readSetting("_dismissed_general_menu_actions") or {}
    local dismissed_set = {}
    for _i, id in ipairs(dismissed) do dismissed_set[id] = true end

    -- Prune stale IDs (actions that no longer exist)
    local pruned = {}
    for _i, id in ipairs(saved) do
        if service:getAction("general", id) or keptWhileFileBroken(service, id) then
            table.insert(pruned, id)
        end
    end

    -- Build set of current IDs for quick lookup
    local current_set = {}
    for _i, id in ipairs(pruned) do current_set[id] = true end

    -- Inject new flagged defaults not in list and not dismissed
    local defaults = buildDefaultGeneralMenuFlags(service.Actions)
    for _i, id in ipairs(defaults) do
        if not current_set[id] and not dismissed_set[id] then
            local action = service:getAction("general", id)
            local pos = action and action.in_general_menu or (#pruned + 1)
            pos = math.min(pos, #pruned + 1)
            table.insert(pruned, pos, id)
            current_set[id] = true
        end
    end

    return pruned
end

-- Get ordered list of general menu action IDs
function ActionService:getGeneralMenuActions()
    local saved = self.settings:readSetting("general_menu_actions")
    if not saved then
        return buildDefaultGeneralMenuFlags(self.Actions)
    end
    local processed = processGeneralMenuList(self, saved)
    -- Always save processed list (handles prune and inject)
    self.settings:saveSetting("general_menu_actions", processed)
    return processed
end

-- Check if action is in general menu
function ActionService:isInGeneralMenu(action_id)
    local actions = self:getGeneralMenuActions()
    for _, id in ipairs(actions) do
        if id == action_id then return true end
    end
    return false
end

-- Add action to general menu (appends to end)
function ActionService:addToGeneralMenu(action_id)
    local actions = self:getGeneralMenuActions()
    -- Don't add duplicates
    if not self:isInGeneralMenu(action_id) then
        table.insert(actions, action_id)
        self.settings:saveSetting("general_menu_actions", actions)
        -- Remove from dismissed list if present
        local dismissed = self.settings:readSetting("_dismissed_general_menu_actions") or {}
        for i, id in ipairs(dismissed) do
            if id == action_id then
                table.remove(dismissed, i)
                self.settings:saveSetting("_dismissed_general_menu_actions", dismissed)
                break
            end
        end
        self.settings:flush()
    end
end

-- Remove action from general menu
function ActionService:removeFromGeneralMenu(action_id)
    local actions = self:getGeneralMenuActions()
    for i, id in ipairs(actions) do
        if id == action_id then
            table.remove(actions, i)
            self.settings:saveSetting("general_menu_actions", actions)
            -- Add to dismissed list so it won't be auto-injected again
            local dismissed = self.settings:readSetting("_dismissed_general_menu_actions") or {}
            table.insert(dismissed, action_id)
            self.settings:saveSetting("_dismissed_general_menu_actions", dismissed)
            self.settings:flush()
            return
        end
    end
end

-- Toggle action inclusion in general menu
-- Returns: true if now in menu, false if removed from menu
function ActionService:toggleGeneralMenuAction(action_id)
    if self:isInGeneralMenu(action_id) then
        self:removeFromGeneralMenu(action_id)
        return false
    else
        self:addToGeneralMenu(action_id)
        return true
    end
end

-- Get full action objects for general menu (resolved, in order)
function ActionService:getGeneralMenuActionObjects()
    local action_ids = self:getGeneralMenuActions()
    local result = {}
    for _, id in ipairs(action_ids) do
        local action = self:getAction("general", id)
        if action and action.enabled then
            table.insert(result, action)
        end
    end
    return result
end

-- Get all general context actions with their menu inclusion state
-- Returns array of { action, in_menu, menu_position }
-- Used by the prompts manager UI
function ActionService:getAllGeneralActionsWithMenuState()
    local all_actions = self:getAllActions("general", true)  -- Include disabled
    local menu_ids = self:getGeneralMenuActions()

    -- Create lookup for menu positions
    local menu_positions = {}
    for i, id in ipairs(menu_ids) do
        menu_positions[id] = i
    end

    local result = {}
    for _, action in ipairs(all_actions) do
        table.insert(result, {
            action = action,
            in_menu = menu_positions[action.id] ~= nil,
            menu_position = menu_positions[action.id],
        })
    end

    -- Sort: menu items first (by position), then non-menu items (alphabetically)
    table.sort(result, membershipFirstComparator("in_menu", "menu_position"))

    return result
end


-- ============================================================
-- Quick Actions Menu Support
-- ============================================================

-- Build default quick actions list from in_quick_actions flag (book context)
local function buildQuickActionsDefaults(actions_module)
    local result = {}
    if not actions_module or not actions_module.book then return result end
    for _id, action in pairs(actions_module.book) do
        if action.in_quick_actions then
            table.insert(result, { id = action.id, order = action.in_quick_actions })
        end
    end
    table.sort(result, function(a, b) return a.order < b.order end)
    local ids = {}
    for _i, item in ipairs(result) do
        table.insert(ids, item.id)
    end
    return ids
end

-- Process a saved quick actions list: prune stale IDs and inject new flagged defaults
local function processQuickActionsList(service, saved, dismissed_key)
    local dismissed = service.settings:readSetting(dismissed_key) or {}
    local dismissed_set = {}
    for _i, id in ipairs(dismissed) do dismissed_set[id] = true end

    -- Prune stale IDs (actions that no longer exist)
    local pruned = {}
    for _i, id in ipairs(saved) do
        if service:getAction("book", id) or keptWhileFileBroken(service, id) then
            table.insert(pruned, id)
        end
    end

    -- Build set of current IDs for quick lookup
    local current_set = {}
    for _i, id in ipairs(pruned) do current_set[id] = true end

    -- Inject new flagged defaults not in list and not dismissed
    local defaults = buildQuickActionsDefaults(service.Actions)
    for _i, id in ipairs(defaults) do
        if not current_set[id] and not dismissed_set[id] then
            local action = service:getAction("book", id)
            local pos = action and action.in_quick_actions or (#pruned + 1)
            pos = math.min(pos, #pruned + 1)
            table.insert(pruned, pos, id)
            current_set[id] = true
        end
    end

    return pruned
end

-- Get ordered list of quick action IDs
-- Returns array of action IDs (strings), includes both built-in defaults and user-added
-- Preserves user-defined order (sortable via Quick Actions Settings)
function ActionService:getQuickActions()
    local saved = self.settings:readSetting("quick_actions_list")
    if not saved then
        -- No saved list yet, build defaults sorted by in_quick_actions flag
        local defaults = buildQuickActionsDefaults(self.Actions)
        return defaults
    end
    local processed = processQuickActionsList(self, saved, "_dismissed_quick_actions")
    -- Always save processed list (handles prune and inject)
    self.settings:saveSetting("quick_actions_list", processed)
    return processed
end

-- Check if action is in quick actions
function ActionService:isInQuickActions(action_id)
    local actions = self:getQuickActions()
    for _i, id in ipairs(actions) do
        if id == action_id then
            return true
        end
    end
    return false
end

-- Add action to quick actions (appends to end)
function ActionService:addToQuickActions(action_id)
    local actions = self:getQuickActions()
    -- Don't add duplicates
    if not self:isInQuickActions(action_id) then
        table.insert(actions, action_id)
        self.settings:saveSetting("quick_actions_list", actions)
        -- Remove from dismissed list if present
        local dismissed = self.settings:readSetting("_dismissed_quick_actions") or {}
        for i, id in ipairs(dismissed) do
            if id == action_id then
                table.remove(dismissed, i)
                self.settings:saveSetting("_dismissed_quick_actions", dismissed)
                break
            end
        end
        self.settings:flush()
    end
end

-- Remove action from quick actions
function ActionService:removeFromQuickActions(action_id)
    local actions = self:getQuickActions()
    for i, id in ipairs(actions) do
        if id == action_id then
            table.remove(actions, i)
            self.settings:saveSetting("quick_actions_list", actions)
            -- Add to dismissed list so it won't be auto-injected again
            local dismissed = self.settings:readSetting("_dismissed_quick_actions") or {}
            table.insert(dismissed, action_id)
            self.settings:saveSetting("_dismissed_quick_actions", dismissed)
            self.settings:flush()
            return
        end
    end
end

-- Toggle action inclusion in quick actions
-- Returns: true if now in quick actions, false if removed
function ActionService:toggleQuickAction(action_id)
    if self:isInQuickActions(action_id) then
        self:removeFromQuickActions(action_id)
        return false
    else
        self:addToQuickActions(action_id)
        return true
    end
end

-- Move action in quick actions order
function ActionService:moveQuickAction(action_id, direction)
    local actions = self:getQuickActions()
    for i, id in ipairs(actions) do
        if id == action_id then
            local new_index = direction == "up" and i - 1 or i + 1
            if new_index >= 1 and new_index <= #actions then
                actions[i], actions[new_index] = actions[new_index], actions[i]
                self.settings:saveSetting("quick_actions_list", actions)
                self.settings:flush()
            end
            return
        end
    end
end

-- Get all book actions with their quick actions inclusion state
-- Returns array of { action, in_quick_actions, quick_actions_position }
-- Used by the quick actions manager UI
function ActionService:getAllBookActionsWithQuickActionsState()
    -- Get all book-context actions (including from 'both' contexts)
    local all_actions = self:getAllActions("book", true)  -- Include disabled
    local quick_ids = self:getQuickActions()

    -- Create lookup for quick actions positions
    local quick_positions = {}
    for i, id in ipairs(quick_ids) do
        quick_positions[id] = i
    end

    local result = {}
    for _i, action in ipairs(all_actions) do
        table.insert(result, {
            action = action,
            in_quick_actions = quick_positions[action.id] ~= nil,
            quick_actions_position = quick_positions[action.id],
        })
    end

    -- Sort: quick action items first (by position), then non-quick items (alphabetically)
    table.sort(result, membershipFirstComparator("in_quick_actions", "quick_actions_position"))

    return result
end

-- Legacy method for backwards compatibility - now just calls getQuickActions
function ActionService:getUserQuickActions()
    return self:getQuickActions()
end

-- ============================================================
-- Generic Ordered List Processing
-- ============================================================
-- Shared by QA utilities ordering and QS items ordering.
-- Prunes stale IDs, deduplicates, and appends new valid IDs.

local function processOrderedList(stored_order, valid_ids)
    local valid_set = {}
    for _i, id in ipairs(valid_ids) do valid_set[id] = true end

    local result = {}
    local seen = {}
    -- Keep stored items that are still valid
    for _i, id in ipairs(stored_order) do
        if valid_set[id] and not seen[id] then
            table.insert(result, id)
            seen[id] = true
        end
    end
    -- Append new valid IDs not in stored order
    for _i, id in ipairs(valid_ids) do
        if not seen[id] then
            table.insert(result, id)
        end
    end

    return result
end

-- ============================================================
-- QA Utilities Ordering
-- ============================================================

-- Get default QA utility IDs from Constants
local function getQaUtilitiesDefaultOrder()
    local ids = {}
    for _i, util in ipairs(Constants.QUICK_ACTION_UTILITIES) do
        table.insert(ids, util.id)
    end
    return ids
end

-- Get ordered list of QA utility IDs
function ActionService:getQaUtilitiesOrder()
    local saved = self.settings:readSetting("qa_utilities_order")
    if not saved then
        return getQaUtilitiesDefaultOrder()
    end
    local processed = processOrderedList(saved, getQaUtilitiesDefaultOrder())
    self.settings:saveSetting("qa_utilities_order", processed)
    return processed
end

-- Move QA utility in order
function ActionService:moveQaUtility(util_id, direction)
    local order = self:getQaUtilitiesOrder()
    for i, id in ipairs(order) do
        if id == util_id then
            local new_index = direction == "up" and i - 1 or i + 1
            if new_index >= 1 and new_index <= #order then
                order[i], order[new_index] = order[new_index], order[i]
                self.settings:saveSetting("qa_utilities_order", order)
                self.settings:flush()
            end
            return
        end
    end
end

-- ============================================================
-- QS Items Ordering
-- ============================================================

-- Get ordered list of QS item IDs
function ActionService:getQsItemsOrder()
    local saved = self.settings:readSetting("qs_items_order")
    if not saved then
        -- Return a copy to avoid callers mutating the constant
        local copy = {}
        for _i, id in ipairs(Constants.QS_ITEMS_DEFAULT_ORDER) do
            copy[#copy + 1] = id
        end
        return copy
    end
    local processed = processOrderedList(saved, Constants.QS_ITEMS_DEFAULT_ORDER)
    -- 2026-08-09 QS layout: … Web Search · Book Tools · Text Extraction · Quick
    -- Answer (replaces the 2026-07-11 after-dictionary_language home for
    -- text_extraction). ONE-TIME relocations, gated by features._qs_layout_v2
    -- (registry internal bucket): with text_extraction moved out,
    -- dictionary_language and chat_history sit adjacent, so its retired slot (right
    -- after dictionary_language) is indistinguishable from a deliberate manual
    -- return to it — a standing positional rule (the previous approach here) would
    -- bounce that placement forever. Under the marker every later position is
    -- manual and survives.
    local f = self.settings:readSetting("features") or {}
    if not f._qs_layout_v2 then
        -- quick_answer: processOrderedList APPENDS ids a saved order has never
        -- seen, so pre-add orders get it at the tail — move it after book_tools.
        -- Runs first; the text_extraction rule places relative to quick_answer.
        local qa_idx, bt_idx
        for i, id in ipairs(processed) do
            if id == "quick_answer" then qa_idx = i end
            if id == "book_tools" then bt_idx = i end
        end
        if qa_idx and bt_idx and qa_idx ~= bt_idx + 1 then
            table.remove(processed, qa_idx)
            -- Re-find book_tools after removal (index may have shifted)
            for i, id in ipairs(processed) do
                if id == "book_tools" then
                    table.insert(processed, i + 1, "quick_answer")
                    break
                end
            end
        end
        -- text_extraction: rescue from the retired positions (after
        -- dictionary_language, pre-2026-07-11 spots before it, or the old
        -- appended-at-end placement past chat_history) to right before
        -- quick_answer.
        local te_idx, dl_idx, ch_idx
        qa_idx = nil -- re-find; the block above may have moved it
        for i, id in ipairs(processed) do
            if id == "text_extraction" then te_idx = i end
            if id == "dictionary_language" then dl_idx = i end
            if id == "chat_history" then ch_idx = i end
            if id == "quick_answer" then qa_idx = i end
        end
        if te_idx and dl_idx and qa_idx and te_idx ~= qa_idx - 1
            and (te_idx == dl_idx + 1 or te_idx < dl_idx or (ch_idx and te_idx > ch_idx)) then
            table.remove(processed, te_idx)
            -- Re-find quick_answer after removal (index may have shifted)
            for i, id in ipairs(processed) do
                if id == "quick_answer" then
                    table.insert(processed, i, "text_extraction")
                    break
                end
            end
        end
        f._qs_layout_v2 = true
        self.settings:saveSetting("features", f)
    end
    self.settings:saveSetting("qs_items_order", processed)
    return processed
end

-- Move QS item in order
function ActionService:moveQsItem(item_id, direction)
    local order = self:getQsItemsOrder()
    for i, id in ipairs(order) do
        if id == item_id then
            local new_index = direction == "up" and i - 1 or i + 1
            if new_index >= 1 and new_index <= #order then
                order[i], order[new_index] = order[new_index], order[i]
                self.settings:saveSetting("qs_items_order", order)
                self.settings:flush()
            end
            return
        end
    end
end

-- ============================================================
-- File Browser Actions Support
-- ============================================================
-- Users can pin non-reading book actions directly to the file browser
-- long-press menu for quick access without opening the action selector.
-- Storage: {id, text} pairs (text stored at add-time since ActionService
-- may not be initialized when generateFileDialogRows() renders buttons).

-- Build default file browser actions list from in_file_browser flag (book context)
local function buildFileBrowserDefaults(actions_module)
    local result = {}
    if not actions_module or not actions_module.book then return result end
    for _id, action in pairs(actions_module.book) do
        if action.in_file_browser then
            table.insert(result, { id = action.id, text = action.text, order = action.in_file_browser })
        end
    end
    table.sort(result, function(a, b) return a.order < b.order end)
    local items = {}
    for _i, item in ipairs(result) do
        table.insert(items, { id = item.id, text = item.text })
    end
    return items
end

-- Process a saved file browser actions list: prune stale IDs and inject new flagged defaults
local function processFileBrowserList(service, saved, dismissed_key)
    local dismissed = service.settings:readSetting(dismissed_key) or {}
    local dismissed_set = {}
    for _i, id in ipairs(dismissed) do dismissed_set[id] = true end

    -- Prune stale IDs (actions that no longer exist)
    local pruned = {}
    for _i, item in ipairs(saved) do
        if service:getAction("book", item.id) or keptWhileFileBroken(service, item.id) then
            table.insert(pruned, item)
        end
    end

    -- Build set of current IDs for quick lookup
    local current_set = {}
    for _i, item in ipairs(pruned) do current_set[item.id] = true end

    -- Inject new flagged defaults not in list and not dismissed
    local defaults = buildFileBrowserDefaults(service.Actions)
    for _i, item in ipairs(defaults) do
        if not current_set[item.id] and not dismissed_set[item.id] then
            table.insert(pruned, item)
            current_set[item.id] = true
        end
    end

    return pruned
end

-- Get ordered list of file browser action {id, text} pairs
function ActionService:getFileBrowserActions()
    local saved = self.settings:readSetting("file_browser_actions")
    if not saved then
        local defaults = buildFileBrowserDefaults(self.Actions)
        return defaults
    end
    local processed = processFileBrowserList(self, saved, "_dismissed_file_browser_actions")
    self.settings:saveSetting("file_browser_actions", processed)
    return processed
end

-- Check if action is in file browser actions
function ActionService:isInFileBrowser(action_id)
    local actions = self:getFileBrowserActions()
    for _i, item in ipairs(actions) do
        if item.id == action_id then
            return true
        end
    end
    return false
end

-- Add action to file browser actions (appends to end)
function ActionService:addToFileBrowser(action_id)
    if self:isInFileBrowser(action_id) then return end
    local actions = self:getFileBrowserActions()
    -- Look up display text from the action object
    local action = self:getAction("book", action_id)
    local text = action and action.text or action_id
    table.insert(actions, { id = action_id, text = text })
    self.settings:saveSetting("file_browser_actions", actions)
    -- Remove from dismissed list if present
    local dismissed = self.settings:readSetting("_dismissed_file_browser_actions") or {}
    for i, id in ipairs(dismissed) do
        if id == action_id then
            table.remove(dismissed, i)
            self.settings:saveSetting("_dismissed_file_browser_actions", dismissed)
            break
        end
    end
    self.settings:flush()
end

-- Remove action from file browser actions
function ActionService:removeFromFileBrowser(action_id)
    local actions = self:getFileBrowserActions()
    for i, item in ipairs(actions) do
        if item.id == action_id then
            table.remove(actions, i)
            self.settings:saveSetting("file_browser_actions", actions)
            -- Add to dismissed list so it won't be auto-injected again
            local dismissed = self.settings:readSetting("_dismissed_file_browser_actions") or {}
            table.insert(dismissed, action_id)
            self.settings:saveSetting("_dismissed_file_browser_actions", dismissed)
            self.settings:flush()
            return
        end
    end
end

-- Toggle action inclusion in file browser actions
-- Returns: true if now in file browser, false if removed
function ActionService:toggleFileBrowserAction(action_id)
    if self:isInFileBrowser(action_id) then
        self:removeFromFileBrowser(action_id)
        return false
    else
        self:addToFileBrowser(action_id)
        return true
    end
end

-- Move action in file browser actions order
function ActionService:moveFileBrowserAction(action_id, direction)
    local actions = self:getFileBrowserActions()
    for i, item in ipairs(actions) do
        if item.id == action_id then
            local new_index = direction == "up" and i - 1 or i + 1
            if new_index >= 1 and new_index <= #actions then
                actions[i], actions[new_index] = actions[new_index], actions[i]
                self.settings:saveSetting("file_browser_actions", actions)
                self.settings:flush()
            end
            return
        end
    end
end

-- Get all eligible book actions with their file browser inclusion state
-- Returns array of { action, in_file_browser, file_browser_position }
-- Only includes non-reading actions (eligible for file browser pinning)
function ActionService:getAllBookActionsWithFileBrowserState()
    local Actions = require("koassistant.prompts.actions")
    local all_actions = self:getAllActions("book", true)  -- include disabled
    local fb_list = self:getFileBrowserActions()

    -- Build position lookup from {id, text} pairs
    local fb_positions = {}
    for i, item in ipairs(fb_list) do
        fb_positions[item.id] = i
    end

    local result = {}
    for _i, action in ipairs(all_actions) do
        -- Only include non-reading actions (eligible for file browser)
        if not Actions.requiresOpenBook(action) then
            table.insert(result, {
                action = action,
                in_file_browser = fb_positions[action.id] ~= nil,
                file_browser_position = fb_positions[action.id],
            })
        end
    end

    -- Sort: file browser items first (by position), then non-FB items (alphabetically)
    table.sort(result, membershipFirstComparator("in_file_browser", "file_browser_position"))

    return result
end

-- ============================================================
-- Action Duplication
-- ============================================================

-- Create a duplicate of an action as data for a new custom action
-- Generate a unique name for a duplicate action
-- If "Name Copy" exists, tries "Name Copy (2)", "Name Copy (3)", etc.
function ActionService:generateUniqueDuplicateName(base_name)
    -- Must check ALL contexts since actions can have different contexts
    local all_names = {}
    for _i, context in ipairs(Constants.getAllContexts()) do
        local actions = self:getAllActions(context, true)  -- include_disabled = true
        for _j, action in ipairs(actions) do
            all_names[action.text] = true
        end
    end
    local candidate = base_name .. " Copy"

    -- Check if candidate exists
    local function nameExists(name)
        return all_names[name] == true
    end

    if not nameExists(candidate) then
        return candidate
    end

    -- Try with incrementing numbers
    local counter = 2
    while counter <= 100 do  -- Safety limit
        local numbered = base_name .. " Copy (" .. counter .. ")"
        if not nameExists(numbered) then
            return numbered
        end
        counter = counter + 1
    end

    -- Fallback with timestamp
    return base_name .. " Copy (" .. os.time() .. ")"
end

-- Returns a table suitable for the wizard state (NOT saved yet)
-- @param action: The action to duplicate
-- @return table: Duplicate action data
function ActionService:createDuplicateAction(action)
    local duplicate = {
        text = self:generateUniqueDuplicateName(action.text or "Action"),
        context = action.context or "highlight",
        behavior_variant = action.behavior_variant,
        behavior_override = action.behavior_override,
        extended_thinking = action.extended_thinking,
        thinking_budget = action.thinking_budget,
        reasoning_config = action.reasoning_config,
        provider = action.provider,
        model = action.model,
        model_tier = action.model_tier,  -- 18e speed hint
        include_book_context = action.include_book_context,
        skip_language_instruction = action.skip_language_instruction,
        skip_domain = action.skip_domain,
        skip_background = action.skip_background,
        -- the action's own domain is a setting of the action like the rest (B575)
        domain = action.domain,
        -- Web search override (tri-state: true/false/nil)
        enable_web_search = action.enable_web_search,
        -- The three pins a copy used to drop (the Quick audit, finding 16)
        accept_quick_answer = action.accept_quick_answer,
        skip_spoiler = action.skip_spoiler,
        use_surrounding_context = action.use_surrounding_context,
        -- Context extraction flags
        use_book_text = action.use_book_text,
        use_highlights = action.use_highlights,
        use_annotations = action.use_annotations,
        use_reading_progress = action.use_reading_progress,
        use_reading_stats = action.use_reading_stats,
        use_advanced_stats = action.use_advanced_stats,
        use_notebook = action.use_notebook,
        use_library = action.use_library,
        -- NOT copying artifact flags: use_response_caching, cache_as_*, use_*_cache,
        -- update_prompt, storage_key, source_selection (tightly coupled system)
        -- Requirements & blocking
        blocked_hint = action.blocked_hint,
        -- View mode flags
        translate_view = action.translate_view,
        compact_view = action.compact_view,
        dictionary_view = action.dictionary_view,
        minimal_buttons = action.minimal_buttons,
        -- Description
        description = action.description,
        -- NOT copying: id (auto-generated), source (will be "ui"), enabled (default true)
        -- NOT copying: requires_open_book (dynamically inferred from flags above)
        -- NOT copying: menu placement (in_dictionary_popup, in_highlight_menu, etc.)
    }

    -- Handle requires array (shallow copy to avoid shared reference)
    if action.requires then
        duplicate.requires = {}
        for _idx, req in ipairs(action.requires) do
            duplicate.requires[_idx] = req
        end
    end

    -- Handle prompt: copy directly if exists, or resolve from template
    if action.prompt then
        duplicate.prompt = action.prompt
    elseif action.template then
        -- For builtin actions with templates, resolve the template to prompt text
        local ok, Templates = pcall(require, "koassistant.prompts.templates")
        if ok and Templates and Templates.get then
            duplicate.prompt = Templates.get(action.template)
        end
    end

    -- Handle temperature: check both top-level (from prompt entries) and api_params (from raw actions)
    if action.temperature then
        duplicate.temperature = action.temperature
    elseif action.api_params and action.api_params.temperature then
        duplicate.temperature = action.api_params.temperature
    end

    -- Handle max_tokens from api_params if present
    if action.api_params and action.api_params.max_tokens then
        duplicate.max_tokens = action.api_params.max_tokens
    end

    return duplicate
end

-- ============================================================
-- Gesture Menu Actions (Default Injection)
-- ============================================================

-- Build default gesture actions from in_gesture_menu flags
-- Scans all contexts for actions with in_gesture_menu = true
-- Returns map of "context:action_id" -> true
local function buildDefaultGestureActions(actions_module)
    local result = {}
    if not actions_module then return result end

    -- Contexts that support gesture menu (book and general only)
    local gesture_contexts = { "book", "general" }

    for _, context in ipairs(gesture_contexts) do
        if actions_module[context] then
            for _id, action in pairs(actions_module[context]) do
                if action.in_gesture_menu then
                    local key = context .. ":" .. action.id
                    result[key] = true
                end
            end
        end
    end

    return result
end

-- A gesture default the reader removed stays removed (B581: the toggle
-- deleted its key and the next read injected it again): the dismissed
-- record the six action lists keep, here for the gesture menu
local function dismissedGestureSet(service)
    local out = {}
    for _idx, key in ipairs(service.settings:readSetting("_dismissed_gesture_actions") or {}) do
        if type(key) == "string" then out[key] = true end
    end
    return out
end

--- Record that the reader removed (or put back) a gesture-menu entry, so a
--- default is not injected again (B581).
function ActionService:setGestureDismissed(key, dismissed)
    if type(key) ~= "string" then return end
    local list = self.settings:readSetting("_dismissed_gesture_actions") or {}
    local kept = {}
    for _idx, k in ipairs(list) do
        if k ~= key then kept[#kept + 1] = k end
    end
    if dismissed then kept[#kept + 1] = key end
    self.settings:saveSetting("_dismissed_gesture_actions", kept)
end

--- Get processed gesture actions map (with defaults injected)
--- This should be called instead of directly reading features.gesture_actions
--- @return table: Map of "context:action_id" -> true
function ActionService:getGestureActions()
    local features = self.settings:readSetting("features") or {}
    local saved = features.gesture_actions
    local dismissed = dismissedGestureSet(self)

    -- If no saved settings, inject defaults
    if not saved then
        local defaults = buildDefaultGestureActions(self.Actions)
        for key in pairs(dismissed) do defaults[key] = nil end
        -- Save defaults to settings
        features.gesture_actions = defaults
        self.settings:saveSetting("features", features)
        self.settings:flush()
        return defaults
    end

    -- Check if we need to inject new defaults (actions added since last save)
    local defaults = buildDefaultGestureActions(self.Actions)
    local changed = false

    for key, _val in pairs(defaults) do
        if saved[key] == nil and not dismissed[key] then
            -- New default action not in saved settings - add it
            saved[key] = true
            changed = true
        end
    end

    if changed then
        features.gesture_actions = saved
        self.settings:saveSetting("features", features)
        self.settings:flush()
    end

    return saved
end

--- The name of a bypass action for a Settings row (B610): a built-in or one
--- of the reader's own through the service, else a special action; nil when
--- the id resolves to nothing (the row then says it no longer exists).
function ActionService.bypassActionName(plugin, context, action_id)
    local service = plugin and plugin.action_service
    local action = service and service.getAction and service:getAction(context, action_id)
    if action and action.text then return action.text end
    local ok, Actions = pcall(require, "koassistant.prompts.actions")
    local special = ok and Actions.special and Actions.special[action_id]
    if special and special.text then return special.text end
    return nil
end

-- ============================================================
-- Display Text with Action Indicators (the setting: Emoji Action Indicators)
-- ============================================================

-- The marks after an action's name (the setting: Emoji Action Indicators;
-- its key, enable_data_access_indicators, keeps the marks' first name).
--
-- ONE RULE: a mark says one thing a tap on that button will use, with the
-- reader's settings as they are now. What a tap does not use has no mark. The
-- same action has the same marks in every menu and every list; the chat
-- window's own chips alone change them, for that window. One look: no mark in
-- parentheses.
--
--   the book:
--     📄  the tap sends the book's text, or a saved summary, analysis or X-Ray
--         made from it (use_book_text, use_xray_cache, use_analyze_cache,
--         use_summary_cache)
--     🔍  it searches the book (Text Search: the model looks up the passages
--         it needs; ActionService.offersBookSearch where opts.book_search, any
--         other action flagged smart_retrieval where opts.book_gather)
--     📄🔍 the tap opens the scope and source popup (asksSource) and either can
--         be picked in it. A tap that runs without asking shows the one it takes:
--         the source the reader keeps for the action (kept_source below)
--   what it reads of the reader's:
--     🔖  highlights (use_highlights; and use_annotations where notes are
--         held back and highlights are not)
--     📝  highlights with their notes (use_annotations)
--     📓  the notebook (use_notebook)
--     📚  the library list (use_library)
--     📊  reading habits (use_advanced_stats)
--   how it answers:
--     🌐  the request can search the web: the action always asks for it, or
--         it follows the reader's web search value and that is on
--     ⚡  the action takes the Quick preset and this tap runs with it
--
-- A mark CROSSED OUT says the action needs the thing and cannot have it here
-- (B920; koassistant/ui/mark_font.lua draws them). Two cases, both rare:
--   the tap is refused   the action needs a kind of data that is on Never,
--                        or that is switched off for this action: that kind
--                        crossed out, and no other mark
--   it cannot            the action always searches the web, and nothing here
--                        can
-- Nothing else is crossed out, whatever is switched on. A chip that an action
-- does not take has no mark on its button (crossed out there, the marks were
-- most of what the window showed as soon as two chips were on); what the
-- Quick preset turns off has none beside the preset's own; a kind the action
-- merely uses, on Never, has none either: the run goes without it. What an
-- action takes of the chips is told in words by its long-press menu
-- (ActionHold.chipFacts), from the same functions.
--
-- What decides "as they are now" is handed in by the place (opts):
--   usable              { kind = false } for a kind Privacy & Data holds back
--                       (Never) for this book and provider: no mark for it
--                       (ActionService.usableKinds). On Ask the run asks
--                       first, so the mark stays
--   book_search         a run started here can search the book: the scope
--                       and source popup offers the search and opens with it
--                       picked, and a run with nothing to pick searches
--                       (B974: one rule at every door, Dialogs.defaultSource)
--   book_gather         a tap here gathers passages before its request with
--                       no question: the book's text is on Allow (the silent
--                       gather of an action flagged smart_retrieval that has
--                       no scope and source popup, Dialogs.executeDirectAction).
--                       tapIndicatorOpts alone hands it: the input window
--                       never gathers for such an action
--   effective_web_search the web search value a tap here runs with (nil =
--                       the setting for all books)
--   web_supported       false where the reader's provider or model cannot
--                       search: no web mark, an action's own included (but
--                       an action that names a provider, a model or a tier of
--                       its own is not judged by the reader's: its mark
--                       follows its flag, as before; the resolver per action
--                       is B920's next step)
--   quick_on            Quick is on for a tap here
--   quick_web_strip, quick_tools_strip   the Quick preset turns that off
--                       for an action that takes it
--   research            what the book says about Research Mode (researchOf):
--                       an action that never searches follows the web search
--                       value in it when it says so (webRule)
--   can_pick_source     the scope and source popup can open for a tap here (the
--                       buttons are about the open book; asksSource): it offers
--                       the text and the search, so both have their mark; where
--                       the book's text is on Never it opens with AI knowledge
--                       picked, and such a run follows the web search value too
--   kept_source         function(action): the source a tap here takes with no
--                       popup, where the reader keeps one for the action and it
--                       can run (KeptSource.tapSource, the doors' own decision)
-- Every place hands them in: the input window its chips, any other place where
-- a tap runs the action tapIndicatorOpts, and a list that only names actions
-- (the managers, a picker of which action a hold runs) listIndicatorOpts, the
-- same state as the menus'. A place that hands none says why on the line
-- above, `-- static-marks: <reason>` (tests/unit/test_action_display_text.lua).

--- The marks themselves, by what they stand for: a mark is changed here and
--- nowhere else (the wiki's legend and the setting's description name them).
ActionService.MARKS = {
    book_text = "\u{1F4C4}",    -- 📄
    book_search = "\u{1F50D}",  -- 🔍 (the Tools chip's)
    highlights = "\u{1F516}",   -- 🔖
    notes = "\u{1F4DD}",        -- 📝
    notebook = "\u{1F4D3}",     -- 📓
    library = "\u{1F4DA}",      -- 📚
    habits = "\u{1F4CA}",       -- 📊
    web = "\u{1F310}",          -- 🌐 (the Web chip's)
    quick = "\u{26A1}",         -- ⚡ (the Quick chip's)
}

--- Whether an action cannot do without the book's text.
function ActionService.requiresBookText(action)
    for _idx, r in ipairs(action.requires or {}) do
        if r == "book_text" then return true end
    end
    return false
end
local requiresBookText = ActionService.requiresBookText

--- Whether the search of the book is one of this action's sources (B974): an
--- action of a passage with the scope and source popup (`source_selection`)
--- that is flagged `smart_retrieval` and does not require the whole text. THE
--- action's half of "does this run search": the popup's Smart retrieval row,
--- the default a run takes when nobody picked (Dialogs.defaultSource), the
--- marks and the hold menu's line all ask here. Whether a run of it CAN
--- search where it is started (the model, the open book, the book's text not
--- on Never) is the place's half: BookToolRunner.smartRetrievalAllowed. Pure.
--- (Any other action flagged `smart_retrieval`, one of custom_actions.lua
--- about the whole book or the library, has no row to pick the search in: a
--- direct tap gathers for it silently, Dialogs.executeDirectAction.)
--- @param action table|nil
--- @return boolean
function ActionService.offersBookSearch(action)
    if type(action) ~= "table" or action.smart_retrieval ~= true then return false end
    if action.source_selection ~= true then return false end
    local context = action.original_context or action.context
    if context ~= "highlight" and context ~= "both" then return false end
    return not requiresBookText(action)
end

--- Whether an action takes the Quick preset: it says so, and it saves no
--- result (the bake refuses the preset for one that does, whatever the flag:
--- RunOptions.isModelOnly). THE answer of the marks and of the hold menu's line.
--- @param action table|nil
--- @return boolean
function ActionService.takesQuick(action)
    return type(action) == "table" and action.accept_quick_answer == true
        and not require("koassistant.request.run_options").isModelOnly(action)
end

--- Whether a run of an action is in Research Mode. THE rule of the request
--- (Dialogs, handlePredefinedPrompt) and of the marks. In this order: the type
--- set for X-Rays, for a run that builds one (Academic is the research one);
--- the action's own value; the book's. Pure.
--- @param action table|nil
--- @param run table { research = BookSettings.resolveResearch's answer for the
---   run's book, false for a run about no book (B420); xray_type = the type set
---   for the book's X-Rays, for a run that builds one alone }
--- @return boolean
function ActionService.runsInResearch(action, run)
    if run.xray_type then return run.xray_type == "academic" end
    if type(action) == "table" and type(action.research_mode) == "boolean" then
        return action.research_mode
    end
    return run.research == true
end

--- What a run of an action does about the web: "always", "follows" (the
--- reader's web search value) or "never". The action's own flag says it
--- (enable_web_search), and a "never" becomes "follows" for two kinds of run:
---   research   Research Mode is on for it and the action says so
---              (doi_web_override): a paper gains from the web
---   source     it answers from AI knowledge, with none of the book's text to
---              hold on to (the source popup's pick)
--- THE rule of the request (handlePredefinedPrompt) and of the marks. Pure.
--- @param action table
--- @param run table|nil { research = runsInResearch's answer, source = the
---   run's source ("ai_knowledge", ...) }
--- @return string
function ActionService.webRule(action, run)
    if action.enable_web_search == true then return "always" end
    if action.enable_web_search ~= false then return "follows" end
    if run and ((run.research == true and action.doi_web_override == true)
            or run.source == "ai_knowledge") then
        return "follows"
    end
    return "never"
end

--- What a book says about Research Mode, for the marks (opts.research).
--- @param ds table|nil the book's settings
--- @param features table
--- @param doi string|nil the book's DOI where it is known: a run on the book
---   itself reads it, a passage's run does not
--- @return table { passage = boolean, book = boolean, xray_type = string|nil }
function ActionService.researchOf(ds, features, doi)
    local BookSettings = require("koassistant.books.book_settings")
    return {
        passage = BookSettings.resolveResearch(ds, features),
        book = BookSettings.resolveResearch(ds, features, { doi = doi or nil }),
        xray_type = (BookSettings.resolveXrayType(ds, features)),
    }
end

-- Whether a tap on this action opens the scope and source popup, from the
-- place's state (for a passage's action Dialogs.opensSourcePicker's answer).
-- kept = the source it takes without asking (opts.kept_source's answer)
local function asksSource(action, opts, kept)
    return opts ~= nil and opts.can_pick_source == true and action.source_selection == true and kept == nil
end

-- The run a tap starts, as far as the web rule reads it (webRule's `run`),
-- from the place's state. nil = no state handed in
local function runFor(action, opts, no_text, kept)
    if not opts then return nil end
    local on_book = (action.original_context or action.context) == "book"
    local book = opts.research or {}
    local run = { research = ActionService.runsInResearch(action, {
        research = (on_book and book.book) or (not on_book and book.passage) or false,
        xray_type = action.id == "xray" and action.cache_as_xray and book.xray_type or nil,
    }) }
    -- The source popup opens with AI knowledge picked where the book's text
    -- may not go and the action can do without it
    run.source = kept
    if no_text and asksSource(action, opts, kept) and not requiresBookText(action) then
        run.source = "ai_knowledge"
    end
    return run
end

-- The marks of what a tap is refused for: a kind of data the action names in
-- its `requires` that is on Never here, or whose switch the action itself has
-- off (the rule of AskGPT:_checkRequirements, which then says so in words)
local function refusedFor(action, may)
    local marks = {}
    for _idx, r in ipairs(action.requires or {}) do
        if r == "book_text" then
            if action.use_book_text == false or not may("book_text") then marks[#marks + 1] = "book_text" end
        elseif r == "highlights" then
            if not (action.use_highlights or action.use_annotations) or not may("highlights") then
                marks[#marks + 1] = "highlights"
            end
        elseif r == "library" then
            if action.use_library == false or not may("book_list") then marks[#marks + 1] = "library" end
        end
    end
    return marks
end

--- The action's name with its marks: what the tap uses, then what the action
--- needs and cannot have, crossed out (none where KOReader cannot draw them).
local function withMarks(text, used, crossed)
    local parts = {}
    for _idx, mark in ipairs(used) do parts[#parts + 1] = mark end
    if #crossed > 0 then
        local MarkFont = require("koassistant.ui.mark_font")
        for _idx, name in ipairs(crossed) do parts[#parts + 1] = MarkFont.crossed(name) end
    end
    if #parts == 0 then return text end
    return text .. " " .. table.concat(parts)
end

-- @param action: Action definition table (needs flag fields)
-- @param features: Features settings table (needs enable_data_access_indicators, enable_web_search)
-- @param opts: optional, the place's state (above)
-- @return string: Display text with optional emoji suffix
function ActionService.getActionDisplayText(action, features, opts)
    local text = action.text or action.id
    if not features or features.enable_data_access_indicators ~= true then
        return text
    end

    local M = ActionService.MARKS
    local usable = opts and opts.usable or nil
    local function may(kind) return not (usable and usable[kind] == false) end
    local takes_quick = ActionService.takesQuick(action)
    local indicators = {}
    local crossed = opts and refusedFor(action, may) or {}
    if #crossed > 0 then return withMarks(text, indicators, crossed) end

    -- The book: its text and a search of it, both where the tap opens the
    -- scope and source popup and the reader picks one of them there; where it
    -- runs without asking, the one it takes: the one the reader keeps for the
    -- action, whatever else is on, or the search where a run can search (one
    -- rule at every door: Dialogs.defaultSource, B974). The Quick preset turns
    -- that search off for an action that takes the preset.
    local kept = action.source_selection == true and opts and opts.kept_source and opts.kept_source(action) or nil
    local searches = kept == "smart_retrieval"
    if kept == nil and opts ~= nil and not (opts.quick_tools_strip and takes_quick) then
        if ActionService.offersBookSearch(action) then
            searches = opts.book_search == true
        elseif action.smart_retrieval == true and action.source_selection ~= true then
            -- flagged, with no popup to pick the search in: a direct tap
            -- gathers silently where the book's text is on Allow
            searches = opts.book_gather == true
        end
    end
    if (not searches or asksSource(action, opts, kept)) and kept ~= "ai_knowledge"
            and (action.use_book_text or action.use_xray_cache
                or action.use_analyze_cache or action.use_summary_cache) and may("book_text") then
        table.insert(indicators, M.book_text)
    end
    if searches then
        table.insert(indicators, M.book_search)
    end
    -- Highlights with their notes; highlights alone where the notes are held
    -- back (the request then carries the highlights without them)
    if action.use_annotations and may("annotations") then
        table.insert(indicators, M.notes)
    elseif (action.use_highlights or action.use_annotations) and may("highlights") then
        table.insert(indicators, M.highlights)
    end
    if action.use_notebook and may("notebook") then
        table.insert(indicators, M.notebook)
    end
    if action.use_library and may("book_list") then
        table.insert(indicators, M.library)
    end
    -- (engagement groups)
    if action.use_advanced_stats and may("habits") then
        table.insert(indicators, M.habits)
    end
    -- Web search: the action's own flag, else the value a tap here runs with
    -- (the input window's Web chip, a book's own value, the setting for all
    -- books), which the Quick preset turns off for an action that takes it;
    -- and only where the provider and model can search
    local effective_web = features.enable_web_search == true
    if opts and opts.effective_web_search ~= nil then
        effective_web = opts.effective_web_search == true
    end
    local own_target = action.provider ~= nil or action.model ~= nil or action.model_tier ~= nil
    local web_rule = ActionService.webRule(action, runFor(action, opts, not may("book_text"), kept))
    if action.local_handler then
        -- Runs a handler of its own (Generate Image, the X-Ray lookup): no search is sent
    elseif opts and opts.web_supported == false and not own_target then
        -- Nothing can search here (the Web chip reads "N/A"). An action with a
        -- provider, a model or a tier of its own goes elsewhere: not judged here
        if web_rule == "always" then table.insert(crossed, "web") end
    elseif web_rule == "always" or (web_rule == "follows" and effective_web
            and not (opts and opts.quick_web_strip and takes_quick)) then
        table.insert(indicators, M.web)
    end
    if opts and opts.quick_on and takes_quick then
        table.insert(indicators, M.quick)
    end

    return withMarks(text, indicators, crossed)
end

--- Which kinds of the reader's data Privacy & Data lets a request carry, for
--- the marks: everything but Never (on Ask the run asks first). Judged for
--- the reader's main provider, as the marks' web search is.
--- @param features table the settings' features
--- @param provider string|nil the provider id (its trusted column)
--- @param book table|nil { ds = , path = , ui = } naming the book the buttons
---   are about (Gates.context's opts); nil = no book (a library or a general chat)
--- @return table { book_text, highlights, annotations, notebook, book_list, habits = boolean }
function ActionService.usableKinds(features, provider, book)
    local Gates = require("koassistant.request.privacy_gates")
    local ctx = Gates.context(features, provider, book or {})
    local out = {}
    for _idx, kind in ipairs({ "book_text", "highlights", "annotations", "notebook", "book_list", "habits" }) do
        out[kind] = Gates.usable(kind, ctx)
    end
    return out
end

--- The marks' state for an action's button OUTSIDE the chat input window (the
--- highlight menu, KOReader's lookup windows, the dictionary popup, Quick
--- Actions, the file browser's buttons): what a tap there runs with. Such a
--- tap has no chips, so it is the book's own values over the defaults, as a
--- direct entry resolves them:
---   web search   the book's own value, then the setting for all books, then
---                Perplexity's own search; and only where the reader's provider
---                can search (where the Web chip reads "N/A", no mark)
---   Quick        Quick Answer On by Default for this book, with what the
---                preset then turns off for an action that takes it
---   book search  whether a run started there can search the book: the book
---                open, a model with tools, the book's text not on Never (on
---                Ask the run asks first and then searches, B974; until then
---                it asked and sent the text)
---   book gather  whether a tap there gathers with no question (the same,
---                with the book's text on Allow): an action flagged for the
---                search that has no popup
---   research     what the book says about Research Mode (a DOI found by an
---                earlier run included)
---   source popup whether the scope and source popup can open there, and the
---                source a tap takes without it (the reader's own for an action)
---   usable       the kinds Privacy & Data does not hold back for this book
---                (usableKinds)
--- Until B920's first step only the input window handed its state in: every
--- other place showed the global web switch alone and never the Quick mark.
--- nil while the marks are off: nothing is read. Build it ONCE for a menu,
--- never per button (for a book that is not open it reads that book's
--- settings from disk).
--- @param plugin table the AskGPT instance (ui, configuration)
--- @param features table the settings' own features (no run state on it)
--- @param document_path string|nil the book the buttons are about (nil = the open book)
--- @param as_in_a_book boolean|nil with no book open, what a tap in one would find
---   (listIndicatorOpts)
--- @return table|nil opts for getActionDisplayText
function ActionService.tapIndicatorOpts(plugin, features, document_path, as_in_a_book)
    if type(features) ~= "table" or features.enable_data_access_indicators ~= true then
        return nil
    end
    local ui = plugin and plugin.ui
    local BookSettings = require("koassistant.books.book_settings")
    local ConfigHelper = require("koassistant.core.config_helper")
    local SafeDocSettings = require("koassistant.storage.doc_settings")
    local Dialogs = require("koassistant.ui.dialogs")
    -- the run's configuration with the settings' own features, and the
    -- provider and model read from them as every entry reads them
    -- (updateConfigFromSettings): the shared table may be a provider switch
    -- behind, made in KOReader's other instance since the last run
    local probe = {}
    for k, v in pairs(plugin and plugin.configuration or {}) do probe[k] = v end
    probe.features = features
    probe.provider = ConfigHelper.mainProvider(features)
    probe.model = features.model or probe.model
    local ds = SafeDocSettings.resolve(document_path, ui)
    local can_search = ConfigHelper:supportsWebSearch(probe) == true
    local web = BookSettings.resolveWebSearch(ds, features, ConfigHelper:getProvider(probe))
    if web then web = can_search end
    local quick_on = BookSettings.resolveQuickAnswerDefault(ds, features) == true
    -- (a direct entry drops a window's touch marks before the preset is read:
    -- the rule is asked with the preset's two switches alone)
    local preset = { quick_preset_web_off = features.quick_preset_web_off,
        quick_preset_tools_off = features.quick_preset_tools_off }
    -- the tools search the open book: buttons about another book get no mark
    local open_file = ui and ui.document and ui.document.file
    local about_open = open_file ~= nil
        and (document_path == nil or SafeDocSettings.samePath(open_file, document_path))
    local in_a_book = as_in_a_book == true and open_file == nil and document_path == nil
    local function canSearch(offer)
        if not (about_open or in_a_book) then return false end
        local can, why = require("koassistant.tools.book_tool_runner").smartRetrievalAllowed(probe, ui, offer)
        -- (an open book is the last thing it asks for)
        return can == true or (in_a_book and why == "no_book")
    end
    local book_search = canSearch({ offer = true })
    local function keptSource(action)
        local KeptSource = require("koassistant.ui.kept_source")
        if about_open then
            return KeptSource.tapSource({ action = action, config = probe, ui = ui, plugin = plugin })
        end
        -- (no book open: what is kept for all of them)
        local source = KeptSource.parse(KeptSource.forAll(features, action))
        if source ~= "smart_retrieval" or book_search then return source end
    end
    return {
        effective_web_search = web == true,
        web_supported = can_search,
        quick_on = quick_on,
        quick_web_strip = Dialogs.quickPresetForces("web", quick_on, preset),
        quick_tools_strip = Dialogs.quickPresetForces("tools", quick_on, preset),
        book_search = book_search,
        research = ActionService.researchOf(ds, features, ds and ds:readSetting("koassistant_doi")),
        can_pick_source = about_open or in_a_book,
        kept_source = (about_open or in_a_book) and keptSource or nil,
        book_gather = canSearch(),
        usable = ActionService.usableKinds(features, probe.provider, { ds = ds, path = document_path }),
    }
end

--- The marks' state for a LIST that names actions and runs none (the managers,
--- the pickers of which action a hold runs): the menus' own, so that an action
--- has the same marks wherever it is named. With no book open it is judged as
--- in an open one: the menus it is listed for are a book's.
--- @param plugin table the AskGPT instance
--- @param features table the settings' own features
--- @return table|nil opts for getActionDisplayText
function ActionService.listIndicatorOpts(plugin, features)
    return ActionService.tapIndicatorOpts(plugin, features, nil, true)
end

-- ============================================================
-- Input Dialog Per-Context Action Ordering (Generic)
-- ============================================================
-- Parameterized system for 4 input dialog contexts:
-- book, book_filebrowser, highlight, xray_chat
-- Each context has its own ordered list of actions stored in settings.

local INPUT_CONTEXTS = {
    book = {
        settings_key = "input_book_actions",
        dismissed_key = "_dismissed_input_book_actions",
        action_context = "book",
        has_open_book = true,
        -- Curated defaults: conversational actions for asking about a book.
        -- xray_simple left 2026-08-17 (A9 follow-up, maintainer: heavy artifact
        -- actions don't belong under a typed-input popup; it stays pickable)
        -- image_words closes it (B965): what is typed in this window is what
        -- to draw; hidden while nobody can draw
        default_ids = {"book_info", "similar_books", "key_arguments",
            "counterarguments", "extract_insights", "discussion_questions", "explain_author",
            "book_reviews", "image_words"},
    },
    book_filebrowser = {
        settings_key = "input_book_fb_actions",
        dismissed_key = "_dismissed_input_book_fb_actions",
        action_context = "book",
        has_open_book = false,  -- filters out requiresOpenBook actions
        -- Curated defaults: non-open-book actions suitable for file browser context
        -- Includes the sidecar-powered analyze_highlights (reads DocSettings);
        -- xray_simple left 2026-08-17 (A9 follow-up, same call as the book list)
        -- and returned last 2026-09-30 (maintainer: it was the ONE action the
        -- "Show More Actions" button revealed here; the open-book list keeps
        -- eleven behind its button and stays as it is). Existing lists get it
        -- appended by _processInputList unless the reader dismissed it.
        -- image_words after it, as in the open book's list (B965)
        default_ids = {"book_info", "similar_books", "analyze_highlights", "related_thinkers", "explain_author", "historical_context", "book_reviews", "suggest_from_library", "xray_simple", "image_words"},
    },
    highlight = {
        settings_key = "input_highlight_actions",
        dismissed_key = "_dismissed_input_highlight_actions",
        action_context = "highlight",
        has_open_book = true,
        -- Curated defaults, COMPLEMENT order since the A9 sitting 2026-08-17
        -- (maintainer): the pared highlight MENU covers translate/explain/
        -- summarize with one tap, so the input dialog leads with the actions
        -- that are NOT in that menu; the menu trio closes the list. wiki
        -- joined the same day (it left the menu defaults).
        default_ids = {"eli5", "elaborate", "connect", "fact_check", "wiki",
            "counterpoint", "explain_in_context", "translate", "explain", "summarize"},
    },
    xray_chat = {
        settings_key = "input_xray_chat_actions",
        dismissed_key = "_dismissed_input_xray_chat_actions",
        action_context = "highlight",
        has_open_book = true,
        -- Curated defaults: core actions for discussing X-Ray items
        -- Excludes actions needing document text (explain_in_context, thematic_connection)
        -- since X-Ray chat may operate without an open book
        default_ids = {"explain", "elaborate", "eli5", "fact_check", "connect"},
    },
    library = {
        settings_key = "input_library_actions",
        dismissed_key = "_dismissed_input_library_actions",
        action_context = "library",
        has_open_book = false,
        -- All library actions as defaults: scan-based first, then selection-based
        default_ids = {"next_from_library", "discover_books", "analyze_library",
            "challenge_my_taste", "compare_books", "common_themes", "collection_summary",
            "quick_summaries", "reading_order", "recommend_books",
            "cross_book_notes"},
    },
}

-- Settings/dismissed key pairs for every input context. Reset flows iterate this
-- instead of hand-listing contexts — the library context was once missed exactly
-- that way (flags audit 2026-07-16, I1).
function ActionService.getInputContextKeys()
    local keys = {}
    for _ctx, def in pairs(INPUT_CONTEXTS) do
        table.insert(keys, def.settings_key)
        table.insert(keys, def.dismissed_key)
    end
    return keys
end

-- Get all eligible action IDs for an input context (respects enabled state and open book filtering)
-- X-Ray chat rides the highlight context, but its "selection" is an X-Ray
-- entry, not document text: smart-retrieval actions (explain/analyze in
-- context) would gather around nothing, so they leave the eligible pool
-- entirely — defaults AND the manager's pickable list (A9 follow-up
-- 2026-08-17; revisit if X-Ray chat ever gains document access). A
-- menu_button (the model button, the Quick Answer button, Select from Page,
-- Chat/Action, Add to Notebook) is no action: never in an input dialog.
local function excludedFromInputCtx(ctx_name, action)
    return action.menu_button == true
        or (ctx_name == "xray_chat" and action.smart_retrieval == true)
end

function ActionService:_getEligibleInputActionIds(ctx_name)
    local ctx = INPUT_CONTEXTS[ctx_name]
    if not ctx then return {} end
    local all = self:getAllActions(ctx.action_context, false, ctx.has_open_book)
    local ids = {}
    for _, action in ipairs(all) do
        if action.id and not excludedFromInputCtx(ctx_name, action) then
            table.insert(ids, action.id)
        end
    end
    return ids
end

-- Build default ordered list for an input context
function ActionService:_buildInputDefaults(ctx_name)
    local ctx = INPUT_CONTEXTS[ctx_name]
    if not ctx then return {} end
    if ctx.default_ids then
        -- Curated defaults: filter to only those that actually exist and are eligible
        local eligible_set = {}
        for _, id in ipairs(self:_getEligibleInputActionIds(ctx_name)) do
            eligible_set[id] = true
        end
        local result = {}
        for _, id in ipairs(ctx.default_ids) do
            if eligible_set[id] then
                table.insert(result, id)
            end
        end
        return result
    else
        -- Default all: return all eligible actions
        return self:_getEligibleInputActionIds(ctx_name)
    end
end

-- Process a saved input action list: prune stale, inject new defaults (respecting dismissals)
function ActionService:_processInputList(ctx_name, saved)
    local ctx = INPUT_CONTEXTS[ctx_name]
    if not ctx then return saved end

    local dismissed = self.settings:readSetting(ctx.dismissed_key) or {}
    local dismissed_set = {}
    for _, id in ipairs(dismissed) do dismissed_set[id] = true end

    -- Build set of all eligible IDs
    local eligible_ids = self:_getEligibleInputActionIds(ctx_name)
    local eligible_set = {}
    for _, id in ipairs(eligible_ids) do eligible_set[id] = true end

    -- Prune stale IDs (actions that no longer exist or aren't eligible)
    local pruned = {}
    for _, id in ipairs(saved) do
        if eligible_set[id] or keptWhileFileBroken(self, id) then
            table.insert(pruned, id)
        end
    end

    -- Inject unseen actions so new defaults reach existing users (defaults sweep F2,
    -- 2026-07-25). Non-curated contexts inject every eligible action; curated contexts
    -- inject only ids from their default_ids list. Safe without a migration: dismissal
    -- tracking shipped with this feature (e3d6e1b), so an undismissed gap can only be a
    -- default added after the user's list was saved — removals are always in dismissed.
    local current_set = {}
    for _, id in ipairs(pruned) do current_set[id] = true end
    local inject_from = ctx.default_ids or eligible_ids
    for _, id in ipairs(inject_from) do
        if eligible_set[id] and not current_set[id] and not dismissed_set[id] then
            table.insert(pruned, id)
        end
    end

    return pruned
end

-- Get ordered list of action IDs for an input context
function ActionService:getInputActions(ctx_name)
    local ctx = INPUT_CONTEXTS[ctx_name]
    if not ctx then return {} end
    local saved = self.settings:readSetting(ctx.settings_key)
    if not saved then
        return self:_buildInputDefaults(ctx_name)
    end
    local processed = self:_processInputList(ctx_name, saved)
    self.settings:saveSetting(ctx.settings_key, processed)
    return processed
end

-- Get ordered action objects for an input context (resolved, enabled only)
-- @param document_path: optional path — hides requires_xray_cache actions when
-- that book has no X-Ray (same gate as the highlight/dictionary getters)
function ActionService:getInputActionObjects(ctx_name, document_path)
    local action_ids = self:getInputActions(ctx_name)
    local result = {}
    for _, id in ipairs(action_ids) do
        -- Search across contexts since "both" actions appear in highlight and book
        local action = self:getAction(nil, id)
        if action and action.enabled then
            local include = true
            if action.requires_xray_cache and document_path then
                local ActionCache = require("koassistant.artifacts.action_cache")
                if not ActionCache.hasAnyXray(document_path) then
                    include = false
                end
            end
            if include then
                table.insert(result, action)
            end
        end
    end
    return result
end

-- Check if action is in input context
function ActionService:isInInput(ctx_name, action_id)
    local actions = self:getInputActions(ctx_name)
    for _, id in ipairs(actions) do
        if id == action_id then return true end
    end
    return false
end

-- Add action to input context (appends to end)
function ActionService:addToInput(ctx_name, action_id)
    local ctx = INPUT_CONTEXTS[ctx_name]
    if not ctx then return end
    if self:isInInput(ctx_name, action_id) then return end
    local actions = self:getInputActions(ctx_name)
    table.insert(actions, action_id)
    self.settings:saveSetting(ctx.settings_key, actions)
    -- Remove from dismissed list if present
    local dismissed = self.settings:readSetting(ctx.dismissed_key) or {}
    for i, id in ipairs(dismissed) do
        if id == action_id then
            table.remove(dismissed, i)
            self.settings:saveSetting(ctx.dismissed_key, dismissed)
            break
        end
    end
    self.settings:flush()
end

-- Remove action from input context
function ActionService:removeFromInput(ctx_name, action_id)
    local ctx = INPUT_CONTEXTS[ctx_name]
    if not ctx then return end
    local actions = self:getInputActions(ctx_name)
    for i, id in ipairs(actions) do
        if id == action_id then
            table.remove(actions, i)
            self.settings:saveSetting(ctx.settings_key, actions)
            -- Add to dismissed list so it won't be auto-injected again
            local dismissed = self.settings:readSetting(ctx.dismissed_key) or {}
            table.insert(dismissed, action_id)
            self.settings:saveSetting(ctx.dismissed_key, dismissed)
            self.settings:flush()
            return
        end
    end
end

-- Toggle action in input context
-- Returns: true if now in context, false if removed
function ActionService:toggleInputAction(ctx_name, action_id)
    if self:isInInput(ctx_name, action_id) then
        self:removeFromInput(ctx_name, action_id)
        return false
    else
        self:addToInput(ctx_name, action_id)
        return true
    end
end

-- Move action within input context (reorder)
function ActionService:moveInputAction(ctx_name, action_id, direction)
    local ctx = INPUT_CONTEXTS[ctx_name]
    if not ctx then return end
    local actions = self:getInputActions(ctx_name)
    for i, id in ipairs(actions) do
        if id == action_id then
            local new_index = direction == "up" and i - 1 or i + 1
            if new_index >= 1 and new_index <= #actions then
                actions[i], actions[new_index] = actions[new_index], actions[i]
                self.settings:saveSetting(ctx.settings_key, actions)
                self.settings:flush()
            end
            return
        end
    end
end

-- Get all eligible actions with input membership info (for sorting manager UI)
-- Returns array of { action, in_input, input_position }
function ActionService:getAllActionsWithInputState(ctx_name)
    local ctx = INPUT_CONTEXTS[ctx_name]
    if not ctx then return {} end
    local input_ids = self:getInputActions(ctx_name)

    -- Create position lookup
    local input_positions = {}
    for i, id in ipairs(input_ids) do
        input_positions[id] = i
    end

    local all_actions = self:getAllActions(ctx.action_context, true, ctx.has_open_book)
    local result = {}
    for _, action in ipairs(all_actions) do
        if action.id and not excludedFromInputCtx(ctx_name, action) then
            table.insert(result, {
                action = action,
                in_input = input_positions[action.id] ~= nil,
                input_position = input_positions[action.id],
            })
        end
    end

    -- Sort: input items first (by position), then non-input items (alphabetically)
    table.sort(result, membershipFirstComparator("in_input", "input_position"))

    return result
end

-- Reset input context to defaults
function ActionService:resetInputActions(ctx_name)
    local ctx = INPUT_CONTEXTS[ctx_name]
    if not ctx then return end
    self.settings:delSetting(ctx.settings_key)
    self.settings:delSetting(ctx.dismissed_key)
    self.settings:flush()
end

-- Get the input context name for an action based on its context type
-- Returns ctx_name or nil if action doesn't belong to any input context
function ActionService.getInputContextForAction(action)
    if not action or action.menu_button then return nil end
    local context = action.context
    if context == "book" then
        return "book"
    elseif context == "highlight" or context == "both" then
        return "highlight"
    elseif context == "library" then
        return "library"
    end
    -- general context actions use the existing general menu system, not input contexts
    return nil
end

return ActionService
