local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template
local logger = require("koassistant.core.logger")
local DataStorage = require("datastorage")
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local FullPage = require("koassistant.ui.full_page")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local ConfirmBox = require("ui/widget/confirmbox")
local InputDialog = require("ui/widget/inputdialog")
local ButtonDialog = require("ui/widget/buttondialog")
local TextViewer = require("ui/widget/textviewer")
local UIConstants = require("koassistant.ui.constants")
local ModelConstraints = require("koassistant.request.model_constraints")
local SystemPrompts = require("koassistant.prompts.system_prompts")
local Actions = require("koassistant.prompts.actions")
local ActionService = require("koassistant.prompts.action_service")
local DomainLoader = require("koassistant.prompts.domain_loader")
local Constants = require("koassistant.core.constants")

local PromptsManager = {}

-- Helper: Get built-in behavior options for action editing
-- Returns array of { id, text, desc } for radio button display
local function getBuiltinBehaviorOptions(custom_behaviors)
    local options = {}
    -- ALL behaviors: built-ins, user behaviors/ folder files ("(file)") and
    -- UI-created ones ("(custom)"), in the global picker's order (builtins,
    -- folder, ui, specialized last). Was builtin-only, which made user
    -- behaviors unpickable on every per-action selector (#100 discussion).
    local behaviors = SystemPrompts.getSortedBehaviors(custom_behaviors)

    for _idx,behavior in ipairs(behaviors) do
        -- Estimate tokens from text length (rough: chars/4)
        local tokens = behavior.text and math.floor(#behavior.text / 4) or 0
        table.insert(options, {
            id = behavior.id,
            text = behavior.display_name or behavior.name,
            desc = T(_("~%1 tokens"), tokens),
        })
    end

    return options
end

-- Helper: manager-row suffix for conditionally-visible actions (A9 sitting
-- 2026-08-17, maintainer): X-Ray lookup renders only when the book has an
-- X-Ray — the label explains a registered-but-absent menu row. Managers only;
-- the real menus never show it (they simply omit the row).
local function dynamicSuffix(action)
    if action and action.requires_xray_cache then
        return " " .. _("(dynamic)")
    end
    return ""
end

-- Helper: Check if a behavior_variant resolves to a known behavior (builtin,
-- user behaviors/ folder, or UI-created — the per-action pickers list all
-- three, so current-selection detection must accept all three)
local function isBuiltinBehavior(variant, custom_behaviors)
    if not variant then return false end
    return SystemPrompts.getBehaviorById(variant, custom_behaviors) ~= nil
end

-- Helper: Get domain display text from state
-- Returns "Global", "None", or the domain's display name
local function getDomainDisplayText(state, custom_domains)
    if state.skip_domain then
        return _("None")
    elseif state.domain then
        local domain = DomainLoader.getDomainById(state.domain, custom_domains or {})
        if domain then
            return domain.display_name or domain.name
        end
        return state.domain  -- Fallback to ID
    else
        return _("Global")
    end
end

-- ─── What an editor's Save stores (B575) ────────────────────────────────────
-- Every editor of an action used to rebuild the whole stored record from the
-- fields its own state happened to hold: a field it never loaded, or never
-- knew (the spoiler and surrounding-text settings, requires, max_tokens, the
-- description), left the record at the next Save, changed or not. The rule
-- now, one copy for the editors of a custom action: the stored record stays,
-- and a Save writes over it the fields the reader changed in THAT editor.

local function sameValue(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for k, v in pairs(a) do
        if not sameValue(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end

--- An action's temperature wherever its holder keeps it: this manager's list
--- entries carry it at the top, the service's actions and the stored records
--- in api_params
local function actionTemperature(action)
    if not action then return nil end
    return action.temperature or (type(action.api_params) == "table" and action.api_params.temperature) or nil
end

--- An action's prompt wherever its holder keeps it: this manager's list
--- entries and a custom action carry the text, a built-in as the service
--- holds it may name a template
local function actionPromptText(action)
    if not action then return nil end
    if action.prompt then return action.prompt end
    if action.template then
        local ok, Templates = pcall(require, "koassistant.prompts.templates")
        if ok and Templates and Templates.get then
            return Templates.get(action.template)
        end
    end
    return nil
end

-- The stored record's fields an editor's state stands for, in a fixed order
-- (a nil value has no place in a table walked with pairs)
local RECORD_FIELDS = {
    "text", "behavior_variant", "behavior_override", "prompt", "context",
    "include_book_context", "skip_language_instruction", "skip_domain", "skip_background",
    "domain", "temperature", "reasoning_config", "extended_thinking", "thinking_budget",
    "provider", "model", "model_tier",
    "use_book_text", "use_highlights", "use_annotations", "use_reading_progress",
    "use_reading_stats", "use_advanced_stats", "use_notebook", "use_library",
    "accept_quick_answer", "translate_view", "compact_view", "dictionary_view",
    "minimal_buttons", "enable_web_search",
}

--- An editor's state as the stored record writes it. `temperature` is the one
--- field that is not a field of the record itself (it lives in api_params).
local function recordView(state)
    return {
        text = state.name,
        behavior_variant = state.behavior_variant,
        behavior_override = (state.behavior_override and state.behavior_override ~= "") and state.behavior_override or nil,
        prompt = state.prompt,
        context = state.context,
        include_book_context = state.include_book_context or nil,
        skip_language_instruction = state.skip_language_instruction or nil,
        skip_domain = state.skip_domain or nil,
        -- Tri-state: no `or nil` (false means "always include" and must survive)
        skip_background = state.skip_background,
        domain = state.domain,
        temperature = state.temperature,
        reasoning_config = state.reasoning_config,  -- nil = global, "off" = force off, table = per-provider
        -- Legacy fields (backward compatibility)
        extended_thinking = state.extended_thinking,
        thinking_budget = state.thinking_budget,
        provider = state.provider,  -- nil = use global
        model = state.model,        -- nil = use global
        model_tier = state.model_tier,  -- 18e speed hint (nil = none)
        -- Context extraction flags (off by default)
        use_book_text = state.use_book_text or nil,
        use_highlights = state.use_highlights or nil,
        use_annotations = state.use_annotations or nil,
        use_reading_progress = state.use_reading_progress or nil,
        use_reading_stats = state.use_reading_stats or nil,
        use_advanced_stats = state.use_advanced_stats or nil,
        use_notebook = state.use_notebook or nil,
        use_library = state.use_library or nil,
        accept_quick_answer = state.accept_quick_answer or nil,
        -- View mode flags
        translate_view = state.translate_view or nil,
        compact_view = state.compact_view or nil,
        dictionary_view = state.dictionary_view or nil,
        minimal_buttons = state.minimal_buttons or nil,
        -- Web search (tri-state: nil/true/false, nil means follow global)
        enable_web_search = state.enable_web_search,
    }
end

--- An editor remembers what it opened with, so its Save can tell what the
--- reader changed. Called once, right after the state is filled.
function PromptsManager.rememberLoaded(state)
    state._loaded = recordView(state)
    return state
end

--- The record a Save stores: `stored` (the record as it is saved now) with the
--- fields the reader changed in this editor written over it. A state that
--- remembers nothing (a caller that built one by hand) writes every field it
--- holds, still over the stored record, so what no editor knows is kept.
function PromptsManager.mergeEdit(stored, state)
    local data = {}
    for k, v in pairs(type(stored) == "table" and stored or {}) do data[k] = v end
    local now, was = recordView(state), state._loaded
    for _idx, name in ipairs(RECORD_FIELDS) do
        if not was or not sameValue(now[name], was[name]) then
            if name == "temperature" then
                local api = {}
                for k, v in pairs(type(data.api_params) == "table" and data.api_params or {}) do api[k] = v end
                api.temperature = now.temperature
                data.api_params = next(api) ~= nil and api or nil
            else
                data[name] = now[name]
            end
        end
    end
    data.enabled = true
    return data
end

function PromptsManager:new(plugin)
    local o = {
        plugin = plugin,
        width = UIConstants.DIALOG_WIDTH(),
        height = UIConstants.DIALOG_HEIGHT(),
    }
    setmetatable(o, self)
    self.__index = self
    return o
end

-- Helper: Get display text for reasoning config (handles both legacy and new format)
-- Works with both action prompts and edit state objects
function PromptsManager:getReasoningDisplayText(obj)
    -- New format: reasoning_config
    if obj.reasoning_config ~= nil then
        if obj.reasoning_config == "off" then
            return _("Force OFF")
        elseif type(obj.reasoning_config) == "table" then
            -- Per-provider config
            local parts = {}
            if obj.reasoning_config.anthropic then
                if type(obj.reasoning_config.anthropic) == "table" then
                    if obj.reasoning_config.anthropic.effort then
                        table.insert(parts, "A:" .. obj.reasoning_config.anthropic.effort:sub(1,1):upper())
                    end
                    if obj.reasoning_config.anthropic.budget then
                        table.insert(parts, string.format("A:%d", obj.reasoning_config.anthropic.budget))
                    end
                end
            end
            if obj.reasoning_config.openai then
                if type(obj.reasoning_config.openai) == "table" and obj.reasoning_config.openai.effort then
                    table.insert(parts, "O:" .. obj.reasoning_config.openai.effort:sub(1,1):upper())
                end
            end
            if obj.reasoning_config.gemini then
                if type(obj.reasoning_config.gemini) == "table" then
                    if obj.reasoning_config.gemini.level then
                        table.insert(parts, "G:" .. obj.reasoning_config.gemini.level:sub(1,1):upper())
                    end
                    if obj.reasoning_config.gemini.budget then
                        table.insert(parts, "G:" .. obj.reasoning_config.gemini.budget:sub(1,1):upper())
                    end
                elseif obj.reasoning_config.gemini == false then
                    table.insert(parts, "G:OFF")
                end
            end
            -- Binary toggle providers
            local binary_providers = { { key = "zai", label = "Z" }, { key = "deepseek", label = "DS" }, { key = "sambanova", label = "SN" } }
            for _idx, p in ipairs(binary_providers) do
                local val = obj.reasoning_config[p.key]
                if val == true then
                    table.insert(parts, p.label .. ":ON")
                elseif val == false then
                    table.insert(parts, p.label .. ":OFF")
                end
            end
            -- Effort-based providers
            local effort_providers = {
                { key = "openrouter", label = "OR" }, { key = "groq", label = "GQ" },
                { key = "requesty", label = "RQ" },
                { key = "together", label = "TG" }, { key = "fireworks", label = "FW" },
                { key = "opencode", label = "OC" }, { key = "opencode_go", label = "OG" },
                { key = "a2agent", label = "A2" }, { key = "nanogpt", label = "NG" },
                { key = "xai", label = "X" }, { key = "perplexity", label = "PX" },
            }
            for _idx, p in ipairs(effort_providers) do
                local val = obj.reasoning_config[p.key]
                if val == false then
                    table.insert(parts, p.label .. ":OFF")
                elseif type(val) == "table" and val.effort then
                    table.insert(parts, p.label .. ":" .. val.effort:sub(1,1):upper())
                elseif val == true then
                    table.insert(parts, p.label .. ":ON")
                end
            end
            -- A table-level default is what every provider the table does not
            -- name gets (ModelConstraints.parseActionReasoning). With no
            -- provider named it IS the action's reasoning, so it reads as the
            -- plain choice does, never "Configured" (B915)
            local default = obj.reasoning_config.default
            local default_text
            if default == "off" or default == false then
                default_text = "OFF"
            elseif default == "on" or default == true then
                default_text = "ON"
            end
            if #parts == 0 then
                if default_text == "OFF" then return _("Force OFF") end
                if default_text == "ON" then return _("Force ON") end
                return _("Configured")
            end
            if default_text then
                table.insert(parts, "others:" .. default_text)
            end
            return table.concat(parts, ", ")
        end
    end

    -- Legacy format: extended_thinking
    if obj.extended_thinking == "on" then
        local budget = obj.thinking_budget or ModelConstraints.reasoning_defaults.anthropic.budget
        return T(_("On (%1 tokens)"), budget)
    elseif obj.extended_thinking == "off" then
        return _("Force OFF")
    end

    return _("Global")
end

-- Alias for backward compatibility (same function, different name)
function PromptsManager:getStateReasoningDisplayText(state)
    return self:getReasoningDisplayText(state)
end

-- Check if a context is gesture-compatible (can be registered as a gesture)
-- Only book and general contexts are compatible - highlight requires text selection,
-- library requires file browser multi-select
function PromptsManager:isGestureCompatibleContext(context)
    return context == "book" or context == "general" or context == "book+general"
end

-- Check if an action is registered as a gesture
function PromptsManager:isGestureEnabled(prompt)
    if not self:isGestureCompatibleContext(prompt.context) then
        return false
    end
    local features = self.plugin.settings:readSetting("features") or {}
    local gesture_actions = features.gesture_actions or {}
    local key = prompt.context .. ":" .. prompt.id
    return gesture_actions[key] == true
end

-- Toggle gesture registration for an action
function PromptsManager:setGestureEnabled(prompt, enabled)
    if not self:isGestureCompatibleContext(prompt.context) then
        return
    end
    local features = self.plugin.settings:readSetting("features") or {}
    local gesture_actions = features.gesture_actions or {}
    local key = prompt.context .. ":" .. prompt.id
    if enabled then
        gesture_actions[key] = true
    else
        gesture_actions[key] = nil
    end
    features.gesture_actions = gesture_actions
    self.plugin.settings:saveSetting("features", features)
    -- a removed default stays removed (B581)
    if self.plugin.action_service and self.plugin.action_service.setGestureDismissed then
        self.plugin.action_service:setGestureDismissed(key, not enabled)
    end
    self.plugin.settings:flush()
end

function PromptsManager:show()
    self:loadPrompts()
    self:showPromptsMenu()
end

function PromptsManager:loadPrompts()
    self.prompts = {}

    local service = self.plugin.action_service
    if not service then
        logger.warn("PromptsManager: No prompt service available")
        return
    end

    -- Load all prompts from all contexts
    local highlight_prompts = service:getAllPrompts("highlight", true)
    local book_prompts = service:getAllPrompts("book", true)
    local library_prompts = service:getAllPrompts("library", true)
    local general_prompts = service:getAllPrompts("general", true)

    -- Load builtin action overrides
    local builtin_overrides = self.plugin.settings:readSetting("builtin_action_overrides") or {}

    -- Helper to add prompt with new field names
    -- Preserves compound contexts (both) from original_context
    local function addPromptEntry(prompt, context_override)
        -- Use original context if it's a compound context (both)
        local context = prompt.original_context
        if context == "both" then
            -- Keep compound context as-is
        else
            -- Use the override for simple contexts
            context = context_override or prompt.original_context or "highlight"
        end

        -- Extract temperature from api_params if present
        local temperature = prompt.api_params and prompt.api_params.temperature or nil

        -- Resolve template to prompt text if needed (for built-in actions)
        local prompt_text = actionPromptText(prompt)

        -- Build the entry
        local entry = {
            text = prompt.text,
            behavior_variant = prompt.behavior_variant,
            behavior_override = prompt.behavior_override,
            prompt = prompt_text,
            context = context,
            source = prompt.source,
            enabled = prompt.enabled,
            description = prompt.description,
            id = prompt.id,
            include_book_context = prompt.include_book_context,
            accept_quick_answer = prompt.accept_quick_answer,
            -- the scope and source popup, and the reader's switch for it (B974)
            source_selection = prompt.source_selection,
            skip_source_popup = prompt.skip_source_popup,
            skip_language_instruction = prompt.skip_language_instruction,
            skip_domain = prompt.skip_domain,
            skip_background = prompt.skip_background,
            temperature = temperature,
            extended_thinking = prompt.extended_thinking,
            thinking_budget = prompt.thinking_budget,
            reasoning_config = prompt.reasoning_config,
            provider = prompt.provider,
            model = prompt.model,
            model_tier = prompt.model_tier,
            has_override = false,
            -- Context extraction flags
            use_book_text = prompt.use_book_text,
            use_highlights = prompt.use_highlights,
            use_annotations = prompt.use_annotations,
            use_reading_progress = prompt.use_reading_progress,
            use_reading_stats = prompt.use_reading_stats,
            use_advanced_stats = prompt.use_advanced_stats,
            use_notebook = prompt.use_notebook,
            use_library = prompt.use_library,
            -- Document cache reference flags
            use_xray_cache = prompt.use_xray_cache,
            use_analyze_cache = prompt.use_analyze_cache,
            use_summary_cache = prompt.use_summary_cache,
            -- Requirement flags
            requires_open_book = prompt.requires_open_book,
            -- View mode flags
            translate_view = prompt.translate_view,
            compact_view = prompt.compact_view,
            dictionary_view = prompt.dictionary_view,
            minimal_buttons = prompt.minimal_buttons,
            -- Duplication control
            no_duplicate = prompt.no_duplicate,
            -- Local handler (no AI call)
            local_handler = prompt.local_handler,
            -- Menu flags
            in_quick_actions = prompt.in_quick_actions,
            in_reading_features = prompt.in_reading_features,
            in_highlight_menu = prompt.in_highlight_menu,
            in_dictionary_popup = prompt.in_dictionary_popup,
            -- Web search
            enable_web_search = prompt.enable_web_search,
        }
        -- The rest of the action as the service holds it (B575): an editor or
        -- Duplicate opened from this list reads its entry, so a field the
        -- entry did not carry (the domain, the spoiler and surrounding-text
        -- settings, requires, api_params) was a field they dropped
        for k, v in pairs(prompt) do
            if entry[k] == nil then entry[k] = v end
        end

        -- Apply builtin action overrides if this is a builtin action
        if prompt.source == "builtin" and prompt.id then
            local override_key = context_override .. ":" .. prompt.id
            local override = builtin_overrides[override_key]
            if override then
                entry.has_override = true
                -- Merge override fields
                if override.temperature then entry.temperature = override.temperature end
                if override.extended_thinking then entry.extended_thinking = override.extended_thinking end
                if override.thinking_budget then entry.thinking_budget = override.thinking_budget end
                if override.provider then entry.provider = override.provider end
                if override.model then entry.model = override.model end
                -- Model tier (item 18e): "none" sentinel clears a built-in's hint
                if override.model_tier ~= nil then
                    if override.model_tier == "none" then
                        entry.model_tier = nil
                    else
                        entry.model_tier = override.model_tier
                    end
                end
                -- false = "Global (use setting)" over a shipped behavior (B914)
                if override.behavior_variant ~= nil then
                    entry.behavior_variant = override.behavior_variant or nil
                end
                if override.behavior_override then entry.behavior_override = override.behavior_override end
                -- "global" sentinel clears a built-in's pin (see action_service)
                if override.reasoning_config ~= nil then
                    if override.reasoning_config == "global" then
                        entry.reasoning_config = nil
                    else
                        entry.reasoning_config = override.reasoning_config
                    end
                end
                if override.skip_language_instruction ~= nil then entry.skip_language_instruction = override.skip_language_instruction end
                if override.skip_domain ~= nil then entry.skip_domain = override.skip_domain end
                -- Tri-state: "domain" sentinel means "follow skip_domain" (nil). Written
                -- out longhand — `x and false or nil` collapses false to nil in Lua.
                if override.skip_background ~= nil then
                    if override.skip_background == "domain" then
                        entry.skip_background = nil
                    else
                        entry.skip_background = override.skip_background
                    end
                end
                if override.include_book_context ~= nil then entry.include_book_context = override.include_book_context end
                if override.accept_quick_answer ~= nil then entry.accept_quick_answer = override.accept_quick_answer end
                if override.skip_source_popup ~= nil then entry.skip_source_popup = override.skip_source_popup end
                -- Context extraction flag overrides
                if override.use_book_text ~= nil then entry.use_book_text = override.use_book_text end
                if override.use_highlights ~= nil then entry.use_highlights = override.use_highlights end
                if override.use_annotations ~= nil then entry.use_annotations = override.use_annotations end
                if override.use_reading_progress ~= nil then entry.use_reading_progress = override.use_reading_progress end
                if override.use_reading_stats ~= nil then entry.use_reading_stats = override.use_reading_stats end
                if override.use_advanced_stats ~= nil then entry.use_advanced_stats = override.use_advanced_stats end
                if override.use_notebook ~= nil then entry.use_notebook = override.use_notebook end
                if override.use_library ~= nil then entry.use_library = override.use_library end
                -- View mode flag overrides
                if override.translate_view ~= nil then entry.translate_view = override.translate_view end
                if override.compact_view ~= nil then entry.compact_view = override.compact_view end
                if override.dictionary_view ~= nil then entry.dictionary_view = override.dictionary_view end
                if override.minimal_buttons ~= nil then entry.minimal_buttons = override.minimal_buttons end
            end
        end

        return entry
    end

    -- Track seen prompts to avoid duplicates from compound contexts. An
    -- action is its id (B576): two actions that share a name are two rows
    -- (by name, the second of two app-made actions was hidden, and so was the
    -- library's Analyze Notes behind the book's)
    local seen = {}
    local function rowKey(prompt)
        return tostring(prompt.id or prompt.text) .. "|" .. (prompt.source or "")
    end

    -- Add highlight prompts
    for _idx,prompt in ipairs(highlight_prompts) do
        local key = rowKey(prompt)
        if not seen[key] then
            table.insert(self.prompts, addPromptEntry(prompt, "highlight"))
            seen[key] = true
        end
    end

    -- Add book prompts (avoid duplicates for "both" context)
    for _idx,prompt in ipairs(book_prompts) do
        local key = rowKey(prompt)
        if not seen[key] then
            -- Check if this prompt already exists in highlight context
            local exists = false
            for _j,existing in ipairs(self.prompts) do
                if existing.id == prompt.id and existing.source == prompt.source then
                    -- Change context to "both" (unless it's already a compound)
                    if existing.context ~= "both" then
                        existing.context = "both"
                    end
                    exists = true
                    break
                end
            end

            if not exists then
                table.insert(self.prompts, addPromptEntry(prompt, "book"))
            end
            seen[key] = true
        end
    end

    -- Add library prompts
    for _idx,prompt in ipairs(library_prompts) do
        local key = rowKey(prompt)
        if not seen[key] then
            table.insert(self.prompts, addPromptEntry(prompt, "library"))
            seen[key] = true
        end
    end

    -- Add general prompts
    for _idx,prompt in ipairs(general_prompts) do
        local key = rowKey(prompt)
        if not seen[key] then
            -- Check if this prompt already exists in other contexts
            local exists = false
            for _j,existing in ipairs(self.prompts) do
                if existing.id == prompt.id and existing.source == prompt.source then
                    -- Update context to include general (unless it's already a compound)
                    if existing.context == "highlight" then
                        existing.context = "highlight+general"
                    elseif existing.context == "book" then
                        existing.context = "book+general"
                    elseif existing.context == "both" then
                        existing.context = "both+general"
                    end
                    exists = true
                    break
                end
            end

            if not exists then
                table.insert(self.prompts, addPromptEntry(prompt, "general"))
            end
            seen[key] = true
        end
    end

    logger.dbg("PromptsManager: Total prompts loaded: " .. #self.prompts)
end

function PromptsManager:setPromptEnabled(action_id, context, enabled)
    if self.plugin.action_service then
        self.plugin.action_service:setActionEnabled(context, action_id, enabled)
    end
end

function PromptsManager:_buildActionManagerItems()
    local menu_items = {}

    -- Add help text at the top
    table.insert(menu_items, {
        text = _("Tap to toggle • Hold for details • ★ = custom • ⚙ = modified • [gesture] = in gesture menu"),
        dim = true,
        enabled = false,
    })

    -- Add "Add New Prompt" item
    table.insert(menu_items, {
        text = _("+ Add Action"),
        callback = function()
            UIManager:close(self.prompts_menu)
            self:showPromptEditor(nil)  -- nil = new prompt
        end,
    })

    -- Group prompts by context
    local contexts = {
        { id = "highlight", text = _("Highlight Context") },
        { id = "book", text = _("Book Context") },
        { id = "library", text = _("Library Context") },
        { id = "general", text = _("General Context") },
        { id = "both", text = _("Highlight & Book") },
        { id = "highlight+general", text = _("Highlight & General") },
        { id = "book+general", text = _("Book & General") },
        { id = "both+general", text = _("Highlight, Book & General") },
    }

    local features = self.plugin.settings:readSetting("features") or {}
    -- (every list here shows the marks the menus show: listIndicatorOpts)
    local marks = ActionService.listIndicatorOpts(self.plugin, features)

    for _idx,context_info in ipairs(contexts) do
        local context_prompts = {}
        for _j,prompt in ipairs(self.prompts) do
            if prompt.context == context_info.id then
                table.insert(context_prompts, prompt)
            end
        end

        if #context_prompts > 0 then
            -- Add context header with spacing
            table.insert(menu_items, {
                text = "▶ " .. context_info.text:upper(),
                enabled = false,
                dim = false,
                bold = true,
            })

            -- Add prompts for this context
            for _k,prompt in ipairs(context_prompts) do
                local item_text = ActionService.getActionDisplayText(prompt, features, marks)

                -- Add source indicator
                if prompt.source == "ui" then
                    item_text = "★ " .. item_text
                elseif prompt.source == "config" then
                    item_text = "★ " .. item_text .. " (file)"
                elseif prompt.source == "builtin" and prompt.has_override then
                    item_text = "⚙ " .. item_text
                end

                -- Add open book indicator
                if prompt.context ~= "highlight" and Actions.requiresOpenBook(prompt) then
                    item_text = item_text .. " [reading]"
                end

                -- Add gesture indicator
                if self:isGestureEnabled(prompt) then
                    item_text = item_text .. " [gesture]"
                end

                -- Add checkbox with better spacing
                local checkbox = prompt.enabled and "☑" or "☐"
                item_text = checkbox .. "  " .. item_text

                table.insert(menu_items, {
                    text = item_text,
                    prompt = prompt,  -- Store reference to prompt
                    callback = function()
                        -- Toggle enabled state and flip local copy for instant refresh
                        self:setPromptEnabled(prompt.id, prompt.context, not prompt.enabled)
                        prompt.enabled = not prompt.enabled
                        self:_refreshActionManagerMenu()
                    end,
                    hold_callback = function()
                        self:showPromptDetails(prompt)
                    end,
                })
            end
        end
    end

    return menu_items
end

function PromptsManager:_refreshActionManagerMenu()
    if not self.prompts_menu then return end
    local menu_items = self:_buildActionManagerItems()
    self.prompts_menu:switchItemTable(_("Manage Actions"), menu_items, -1)
end

function PromptsManager:showPromptsMenu()
    if not self.prompts then
        self:loadPrompts()
    end
    local menu_items = self:_buildActionManagerItems()
    
    -- Create footer buttons
    local buttons = {
        {
            {
                text = _("Import"),
                enabled = false,
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = _("Import feature coming soon..."),
                    })
                end,
            },
            {
                text = _("Export"),
                enabled = false,
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = _("Export feature coming soon..."),
                    })
                end,
            },
            {
                text = _("Restore Defaults"),
                callback = function()
                    UIManager:show(ConfirmBox:new{
                        text = _("This will remove the custom actions made in the app (custom_actions.lua is kept) and reset all action settings. Continue?"),
                        ok_callback = function()
                            if self.plugin.restoreDefaultPrompts then
                                self.plugin:restoreDefaultPrompts()
                            end
                            self:refreshMenu()
                        end,
                    })
                end,
            },
        },
    }
    
    local self_ref = self
    self.prompts_menu = Menu:new{
        title = _("Manage Actions"),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            self_ref:showMenuOptions()
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        is_borderless = true,
        is_popout = false,
        onMenuSelect = function(_, item)
            if item and item.callback then
                item.callback()
            end
        end,
        onMenuHold = function(_, item)
            if item and item.hold_callback then
                item.hold_callback()
            end
        end,
        close_callback = function()
            UIManager:close(self.prompts_menu)
        end,
        buttons_table = buttons,
    }

    UIManager:show(self.prompts_menu)
end

-- Hamburger menu options for Manage Actions
function PromptsManager:showMenuOptions()
    local self_ref = self
    local from = "prompts_menu"
    local buttons = self:_managerNavButtons(from)
    table.insert(buttons,
        {{ text = _("Reset custom actions"), align = "left", callback = function()
            if self_ref._anchored_menu then UIManager:close(self_ref._anchored_menu) end
            UIManager:show(ConfirmBox:new{
                text = _("Delete all custom actions?\n\nThis removes actions you created.\n\nBuilt-in actions and their edits are preserved."),
                ok_callback = function()
                    self_ref.plugin:resetCustomActions()
                    self_ref.plugin.action_service:loadActions()
                    self_ref:refreshMenu()
                end,
            })
        end }})
    table.insert(buttons,
        {{ text = _("Reset action edits"), align = "left", callback = function()
            if self_ref._anchored_menu then UIManager:close(self_ref._anchored_menu) end
            UIManager:show(ConfirmBox:new{
                text = _("Reset all action edits?\n\nThis reverts any changes you made to built-in actions and re-enables disabled actions.\n\nCustom actions are preserved."),
                ok_callback = function()
                    self_ref.plugin:resetActionEdits()
                    self_ref.plugin.action_service:loadActions()
                    self_ref:refreshMenu()
                end,
            })
        end }})
    table.insert(buttons,
        {{ text = _("Reset action menus…"), align = "left", callback = function()
            if self_ref._anchored_menu then UIManager:close(self_ref._anchored_menu) end
            self_ref:showResetMenusDialog()
        end }})
    self:_showAnchoredMenu(self.prompts_menu, buttons)
end

-- Sub-popup for resetting individual action menus
function PromptsManager:showResetMenusDialog()
    local self_ref = self
    local dialog
    dialog = ButtonDialog:new{
        title = _("Reset Action Menus"),
        buttons = {
            {{ text = _("Reset Highlight Menu"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset highlight menu actions to defaults?"),
                    ok_callback = function()
                        self_ref.plugin:resetHighlightMenuActions()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset Dictionary Popup"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset dictionary popup actions to defaults?"),
                    ok_callback = function()
                        self_ref.plugin:resetDictionaryPopupActions()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset Selection Menu"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset the selection menu's actions to defaults?\n\nThe menu then follows the Minimal Popup's actions again, with Translate first."),
                    ok_callback = function()
                        self_ref.plugin:resetSelectionMenuActions()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset Quick Actions"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset Quick Actions panel to defaults?"),
                    ok_callback = function()
                        self_ref.plugin:resetQuickActions()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset File Browser Actions"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset file browser actions to defaults?"),
                    ok_callback = function()
                        self_ref.plugin:resetFileBrowserActions()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset QA Utilities"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset QA panel utilities to defaults?"),
                    ok_callback = function()
                        self_ref.plugin:resetQaUtilities()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset QS Panel Items"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset QS panel items to defaults?"),
                    ok_callback = function()
                        self_ref.plugin:resetQsItems()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset Input Dialog Actions"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset input dialog actions to defaults for every input dialog but the general one?"),
                    ok_callback = function()
                        self_ref.plugin:resetInputDialogActions()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset All Menus"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset ALL action menu configurations?\n\nThis resets ordering and selection in all menus back to defaults.\n\nYour actions (custom and built-in) are preserved."),
                    ok_callback = function()
                        self_ref.plugin:resetActionMenus()
                        self_ref.plugin:resetQaUtilities()
                        self_ref.plugin:resetQsItems()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
        },
    }
    UIManager:show(dialog)
end

function PromptsManager:refreshMenu()
    -- Full reload: re-read prompts from action service and refresh in-place
    if self.prompts_menu then
        self:loadPrompts()
        local menu_items = self:_buildActionManagerItems()
        self.prompts_menu:switchItemTable(_("Manage Actions"), menu_items, -1)
    end
end

function PromptsManager:showPromptDetails(prompt)
    local source_text
    if prompt.source == "builtin" then
        source_text = _("Built-in")
    elseif prompt.source == "config" then
        source_text = _("Custom (custom_actions.lua)")
    elseif prompt.source == "ui" then
        source_text = _("User-defined (UI)")
    else
        source_text = prompt.source or _("Unknown")
    end

    -- Determine behavior display text
    local behavior_text
    if prompt.behavior_override and prompt.behavior_override ~= "" then
        behavior_text = _("Custom: ") .. prompt.behavior_override
    elseif prompt.behavior_variant == "none" then
        behavior_text = _("None (disabled)")
    elseif prompt.behavior_variant then
        -- Look up the behavior name from built-ins
        local behavior = SystemPrompts.getBehaviorById(prompt.behavior_variant,
            (self.plugin.settings:readSetting("features") or {}).custom_behaviors)
        if behavior then
            behavior_text = behavior.name
        else
            behavior_text = prompt.behavior_variant  -- Fallback to ID
        end
    else
        behavior_text = _("Global")
    end

    -- Temperature display. This window opens on a list entry of this manager
    -- and, from an action's long-press menu, on the action as the service
    -- holds it: the temperature and the prompt are read wherever each keeps
    -- them, so that both doors show one window (B915)
    local temperature = actionTemperature(prompt)
    local temp_text = temperature and string.format("%.1f", temperature) or _("Global")
    local prompt_text = actionPromptText(prompt)

    -- Reasoning display (handles both legacy and new format)
    local thinking_text = self:getReasoningDisplayText(prompt)

    -- Provider/model display: the editors' own words, the tier included
    local provider_text = prompt.provider or _("Global")
    local model_text = self:modelDisplayText(prompt)

    -- Build info text with organized sections
    -- Basic info
    local info_text = prompt.text

    -- Description (if available)
    if prompt.description and prompt.description ~= "" then
        info_text = info_text .. "\n\n" .. prompt.description
    end

    -- Note about open book requirement (shown prominently at top)
    -- Uses dynamic inference from flags, not just explicit requires_open_book
    if Actions.requiresOpenBook(prompt) then
        info_text = info_text .. "\n\n" .. _("(Only available when reading, not from file browser)")
    end

    info_text = info_text .. string.format(
        "\n\n%s: %s\n%s: %s\n%s: %s",
        _("Context"), self:getContextDisplayName(prompt.context),
        _("Source"), source_text,
        _("Status"), prompt.enabled and _("Enabled") or _("Disabled")
    )

    if prompt.local_handler then
        -- Local handler actions bypass the chat pipeline — skip chat flags, AI
        -- settings and prompt sections. local_note lets an action say what it
        -- actually does (image_gen DOES make an API call — the generic line
        -- was misleading, device 2026-08-13)
        info_text = info_text .. "\n\n"
            .. (prompt.local_note or _("This is a local action: no AI call is made."))
        if prompt.id == "image_gen" or prompt.id == "image_words" then
            -- The REAL prompt template, rendered through the live builder with
            -- the current framing toggles — display can never drift from wire
            local ImageGenerator = require("koassistant.images.image_generator")
            local feats = self.plugin.settings:readSetting("features") or {}
            local own_words = prompt.id == "image_words"
            info_text = info_text .. "\n\n" .. _("─── Image Prompt ───")
                .. "\n" .. (own_words and ImageGenerator.wordsTemplateText(feats)
                    or ImageGenerator.promptTemplateText(feats))
                .. "\n\n" .. (own_words and _("The lines about the book are there only when you ask from a book.")
                    or _("Book title/author and surrounding text are included only when available for the request."))
        end
    else
        -- Flags section (grouped together)
        info_text = info_text .. "\n\n" .. _("─── Flags ───")

        -- Skip language/domain
        local skip_lang_text = prompt.skip_language_instruction and _("Yes") or _("No")
        -- An action that names no domain takes the book's first, then the
        -- global one (buildUnifiedRequestConfig): never plain "Global" (B915)
        local domain_text
        if prompt.skip_domain or prompt.domain then
            domain_text = getDomainDisplayText(prompt,
                (self.plugin.settings:readSetting("features") or {}).custom_domains)
        else
            domain_text = _("Follows the book's, then the global one")
        end
        info_text = info_text .. "\n" .. _("Skip Language") .. ": " .. skip_lang_text
        info_text = info_text .. "\n" .. _("Domain") .. ": " .. domain_text

        -- Per-book Background gate — shown resolved, so the read-through on Domain is
        -- visible rather than a surprise (book_background_plan.md §3)
        local background_text
        if prompt.skip_background == true then
            background_text = _("Never")
        elseif prompt.skip_background == false then
            background_text = _("Always")
        elseif prompt.skip_domain then
            background_text = _("No (follows Domain)")
        else
            background_text = _("Yes (follows Domain)")
        end
        info_text = info_text .. "\n" .. _("Book Background") .. ": " .. background_text

        -- Include book info (for highlight contexts)
        if self:contextIncludesHighlight(prompt.context) then
            local book_context_text = prompt.include_book_context and _("Yes") or _("No")
            info_text = info_text .. "\n" .. _("Include Book Info") .. ": " .. book_context_text
        end
        -- Takes the Quick preset (R6, 2026-10-20); never an action that saves a result
        local quick_text
        if require("koassistant.request.run_options").isModelOnly(prompt) then
            quick_text = _("Never (it saves a result)")
        else
            quick_text = prompt.accept_quick_answer == true and _("Yes") or _("No")
        end
        info_text = info_text .. "\n" .. _("Takes the Quick preset") .. ": " .. quick_text
        -- The scope and source popup of a passage's action (B974): it opens
        -- wherever the action is tapped, unless the reader skips it here
        if prompt.source_selection == true and self:contextIncludesHighlight(prompt.context) then
            info_text = info_text .. "\n" .. _("Scope and source popup") .. ": "
                .. (prompt.skip_source_popup == true
                    and _("Skipped (runs with what it would pre-select)") or _("Opens at every tap"))
        end

        -- Book text extraction (for contexts that can run in reading mode)
        -- Note: Lightweight data (progress, highlights, annotations, stats) is always available
        if self:canUseTextExtraction(prompt) then
            local book_text_status = prompt.use_book_text and _("Yes") or _("No")
            info_text = info_text .. "\n" .. _("Allow text extraction") .. ": " .. book_text_status
        end

        -- Web search override
        local web_search_text
        if prompt.enable_web_search == true then
            web_search_text = _("Always")
        elseif prompt.enable_web_search == false then
            web_search_text = _("Never")
        else
            -- (the order of the request's own layers: the chat's chip, the
            -- book's value, the global setting; B915: it read "Global")
            web_search_text = _("Follows the Web chip, then the book's setting, then the global one")
        end
        info_text = info_text .. "\n" .. _("Web Search") .. ": " .. web_search_text

        -- AI Settings section
        info_text = info_text .. "\n\n" .. _("─── AI Settings ───")
        info_text = info_text .. "\n" .. _("Temperature") .. ": " .. temp_text
        -- The action's own cap on the answer's length (a handler never sends
        -- more than the model takes: clampMaxTokens)
        local max_tokens = tonumber(prompt.max_tokens)
            or (type(prompt.api_params) == "table" and tonumber(prompt.api_params.max_tokens)) or nil
        if max_tokens then
            info_text = info_text .. "\n" .. _("Max tokens") .. ": "
                .. T(_("%1 (or the model's limit, if lower)"), max_tokens)
        end
        info_text = info_text .. "\n" .. _("Reasoning") .. ": " .. thinking_text
        info_text = info_text .. "\n" .. _("Provider/Model") .. ": " .. provider_text .. " / " .. model_text
        info_text = info_text .. "\n" .. _("AI Behavior") .. ": " .. behavior_text

        -- Prompt section (at the end since it's longest)
        info_text = info_text .. "\n\n" .. _("─── Action Prompt ───") .. "\n" .. (prompt_text or _("(None)"))

    end

    local buttons = {}

    -- Duplicate button (reused across source types)
    local duplicate_btn
    if self.plugin.action_service and not prompt.no_duplicate then
        duplicate_btn = {
            text = _("Duplicate"),
            callback = function()
                UIManager:close(self.details_dialog)
                self:duplicateAction(prompt)
            end,
        }
    end

    -- Top rows: Edit/Quick Edit + Duplicate (or Delete for UI-created)
    if prompt.source == "ui" then
        -- Row 1: [Quick Edit] [Duplicate]
        local row = {
            {
                text = _("Quick Edit"),
                callback = function()
                    if self.details_dialog then
                        UIManager:close(self.details_dialog)
                    end
                    self:showCustomQuickSettings(prompt)
                end,
            },
        }
        if duplicate_btn then table.insert(row, duplicate_btn) end
        table.insert(buttons, row)
    elseif prompt.source == "config" then
        -- Row 1: [Edit file] [Duplicate]
        local row = {
            {
                text = _("Edit file"),
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = _("This action is defined in custom_actions.lua.\nPlease edit that file directly to modify it."),
                    })
                end,
            },
        }
        if duplicate_btn then table.insert(row, duplicate_btn) end
        table.insert(buttons, row)
    elseif prompt.source == "builtin" and not prompt.local_handler then
        -- Row 1: [Edit Settings] [Duplicate]
        local row = {
            {
                text = _("Edit Settings"),
                callback = function()
                    if self.details_dialog then
                        UIManager:close(self.details_dialog)
                    end
                    self:showBuiltinSettingsEditor(prompt)
                end,
            },
        }
        if duplicate_btn then table.insert(row, duplicate_btn) end
        table.insert(buttons, row)
        -- Optional: [Reset to Default] row if overrides exist
        if prompt.has_override then
            table.insert(buttons, {
                {
                    text = _("Reset to Default"),
                    callback = function()
                        UIManager:show(ConfirmBox:new{
                            text = _("Reset this action to default settings?"),
                            ok_callback = function()
                                self:resetBuiltinOverride(prompt)
                                if self.details_dialog then
                                    UIManager:close(self.details_dialog)
                                end
                                self:refreshMenu()
                            end,
                        })
                    end,
                },
            })
        end
    elseif duplicate_btn then
        -- Other sources (e.g., builtin local_handler): just Duplicate
        table.insert(buttons, { duplicate_btn })
    end

    -- Collect menu/toggle buttons, then pair them 2 per row to save space
    local toggle_buttons = {}
    local is_highlight_context = self:contextIncludesHighlight(prompt.context)
    local requires_input = prompt.id == "ask" or (prompt_text and prompt_text:find("{user_input}"))

    -- Highlight menu toggle (a button of one of the two lists alone has no
    -- place in the other)
    if is_highlight_context and not requires_input and not prompt.popup_only and self.plugin.action_service then
        local in_menu = self.plugin.action_service:isInHighlightMenu(prompt.id)
        table.insert(toggle_buttons, {
            text = in_menu and _("✓ Highlight Menu") or _("+ Highlight Menu"),
            callback = function()
                local now_in_menu = self.plugin.action_service:toggleHighlightMenuAction(prompt.id)
                UIManager:close(self.details_dialog)
                UIManager:show(InfoMessage:new{
                    text = now_in_menu
                        and _("Added to highlight menu.\nTakes effect the next time the menu opens.")
                        or _("Removed from highlight menu.\nTakes effect the next time the menu opens."),
                    timeout = 3,
                })
            end,
        })
    end

    -- Dictionary popup toggle
    if is_highlight_context and not requires_input and not prompt.menu_only and self.plugin.action_service then
        local in_popup = self.plugin.action_service:isInDictionaryPopup(prompt.id)
        table.insert(toggle_buttons, {
            text = in_popup and _("✓ Dict. Popup") or _("+ Dict. Popup"),
            callback = function()
                local now_in_popup = self.plugin.action_service:toggleDictionaryPopupAction(prompt.id)
                UIManager:close(self.details_dialog)
                UIManager:show(InfoMessage:new{
                    text = now_in_popup and _("Added to dictionary popup.") or _("Removed from dictionary popup."),
                    timeout = 2,
                })
            end,
        })
    end

    -- Quick Actions toggle (book context only)
    if prompt.context == "book" and prompt.enabled and self.plugin.action_service then
        local in_quick_actions = self.plugin.action_service:isInQuickActions(prompt.id)
        table.insert(toggle_buttons, {
            text = in_quick_actions and _("✓ Quick Actions") or _("+ Quick Actions"),
            callback = function()
                local self_ref = self
                self.plugin.action_service:toggleQuickAction(prompt.id)
                UIManager:close(self_ref.details_dialog)
                UIManager:show(InfoMessage:new{
                    text = in_quick_actions
                        and _("Removed from Quick Actions.")
                        or _("Added to Quick Actions."),
                    timeout = 2,
                })
                self_ref:refreshMenu()
            end,
        })
    end

    -- Input Dialog toggle (book and highlight contexts)
    if self.plugin.action_service then
        local input_ctx = ActionService.getInputContextForAction(prompt)
        if input_ctx and prompt.enabled then
            local in_input = self.plugin.action_service:isInInput(input_ctx, prompt.id)
            table.insert(toggle_buttons, {
                text = in_input and _("✓ Input Dialog") or _("+ Input Dialog"),
                callback = function()
                    local self_ref = self
                    self.plugin.action_service:toggleInputAction(input_ctx, prompt.id)
                    UIManager:close(self_ref.details_dialog)
                    UIManager:show(InfoMessage:new{
                        text = in_input
                            and _("Removed from input dialog.")
                            or _("Added to input dialog."),
                        timeout = 2,
                    })
                    self_ref:refreshMenu()
                end,
            })
        end
    end

    -- General Input toggle (general context only)
    if prompt.context == "general" and prompt.enabled and self.plugin.action_service then
        local in_general_menu = self.plugin.action_service:isInGeneralMenu(prompt.id)
        table.insert(toggle_buttons, {
            text = in_general_menu and _("✓ General Input") or _("+ General Input"),
            callback = function()
                local self_ref = self
                self.plugin.action_service:toggleGeneralMenuAction(prompt.id)
                UIManager:close(self_ref.details_dialog)
                UIManager:show(InfoMessage:new{
                    text = in_general_menu
                        and _("Removed from general input dialog.")
                        or _("Added to general input dialog."),
                    timeout = 2,
                })
                self_ref:refreshMenu()
            end,
        })
    end

    -- File Browser toggle (book-context, non-reading actions)
    local is_book_eligible = self:contextIncludesBook(prompt.context)
    if is_book_eligible and prompt.enabled and not Actions.requiresOpenBook(prompt) and self.plugin.action_service then
        local in_file_browser = self.plugin.action_service:isInFileBrowser(prompt.id)
        table.insert(toggle_buttons, {
            text = in_file_browser and _("✓ File Browser") or _("+ File Browser"),
            callback = function()
                local self_ref = self
                self.plugin.action_service:toggleFileBrowserAction(prompt.id)
                UIManager:close(self_ref.details_dialog)
                UIManager:show(InfoMessage:new{
                    text = in_file_browser
                        and _("Removed from file browser.")
                        or _("Added to file browser."),
                    timeout = 2,
                })
                self_ref:refreshMenu()
            end,
        })
    end

    -- Gesture menu toggle (last among feature toggles)
    if self:isGestureCompatibleContext(prompt.context) and prompt.enabled then
        local in_gesture = self:isGestureEnabled(prompt)
        table.insert(toggle_buttons, {
            text = in_gesture and _("✓ Gesture Menu") or _("+ Gesture Menu"),
            callback = function()
                local self_ref = self
                self_ref:setGestureEnabled(prompt, not in_gesture)
                UIManager:close(self_ref.details_dialog)
                UIManager:show(InfoMessage:new{
                    text = in_gesture
                        and _("Removed from gesture menu.\nRestart KOReader to apply.")
                        or _("Added to gesture menu.\nRestart KOReader to apply."),
                    timeout = 3,
                })
                self_ref:refreshMenu()
            end,
        })
    end

    -- Pair toggle buttons into rows of 2
    for i = 1, #toggle_buttons, 2 do
        if toggle_buttons[i + 1] then
            table.insert(buttons, { toggle_buttons[i], toggle_buttons[i + 1] })
        else
            table.insert(buttons, { toggle_buttons[i] })
        end
    end

    -- Delete button at the bottom for UI-created actions
    if prompt.source == "ui" then
        table.insert(buttons, {
            {
                text = _("Delete"),
                callback = function()
                    UIManager:show(ConfirmBox:new{
                        text = _("Delete this action?"),
                        ok_callback = function()
                            self:deletePrompt(prompt)
                            if self.details_dialog then
                                UIManager:close(self.details_dialog)
                            end
                            self:refreshMenu()
                        end,
                    })
                end,
            },
        })
    end

    self.details_dialog = TextViewer:new{
        title = _("Action Details"),
        text = info_text,
        buttons_table = buttons,
        width = self.width * 0.9,
        height = self.height * 0.8,
    }
    UIManager:show(self.details_dialog)
end

-- Duplicate an action and save immediately as a new custom action
function PromptsManager:duplicateAction(action)
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{
            text = _("Action service not available."),
        })
        return
    end

    -- Get duplicate data from action service
    local duplicate = self.plugin.action_service:createDuplicateAction(action)

    -- Build action data for saving
    local action_data = {
        text = duplicate.text,
        context = duplicate.context,
        prompt = duplicate.prompt or "",
        behavior_variant = duplicate.behavior_variant,
        behavior_override = duplicate.behavior_override,
        include_book_context = duplicate.include_book_context,
        accept_quick_answer = duplicate.accept_quick_answer,
        skip_spoiler = duplicate.skip_spoiler,
        use_surrounding_context = duplicate.use_surrounding_context,
        skip_language_instruction = duplicate.skip_language_instruction,
        skip_domain = duplicate.skip_domain,
        skip_background = duplicate.skip_background,
        domain = duplicate.domain,
        enable_web_search = duplicate.enable_web_search,
        reasoning_config = duplicate.reasoning_config,
        extended_thinking = duplicate.extended_thinking,
        thinking_budget = duplicate.thinking_budget,
        provider = duplicate.provider,
        model = duplicate.model,
        model_tier = duplicate.model_tier,
        -- Context extraction flags (for reading-only actions)
        use_book_text = duplicate.use_book_text,
        use_highlights = duplicate.use_highlights,
        use_annotations = duplicate.use_annotations,
        use_reading_progress = duplicate.use_reading_progress,
        use_reading_stats = duplicate.use_reading_stats,
        use_advanced_stats = duplicate.use_advanced_stats,
        use_notebook = duplicate.use_notebook,
        use_library = duplicate.use_library,
        -- NOT copying artifact flags (tightly coupled system)
        -- Requirements & blocking
        requires = duplicate.requires,
        blocked_hint = duplicate.blocked_hint,
        -- View mode flags
        translate_view = duplicate.translate_view,
        compact_view = duplicate.compact_view,
        dictionary_view = duplicate.dictionary_view,
        minimal_buttons = duplicate.minimal_buttons,
        -- Description
        description = duplicate.description,
    }

    -- Add api_params if set
    if duplicate.temperature or duplicate.max_tokens then
        action_data.api_params = {}
        if duplicate.temperature then
            action_data.api_params.temperature = duplicate.temperature
        end
        if duplicate.max_tokens then
            action_data.api_params.max_tokens = duplicate.max_tokens
        end
    end

    -- Save immediately as a new custom action (will have star icon as source = "ui")
    self.plugin.action_service:addUserAction(action_data)

    -- Show success notification
    UIManager:show(InfoMessage:new{
        text = T(_("Created: %1"), duplicate.text),
        timeout = 2,
    })

    -- Refresh in-place (preserves current page)
    self:refreshMenu()
end

-- Wizard Step 1: Enter prompt name and select context
function PromptsManager:showPromptEditor(existing_prompt)
    local is_edit = existing_prompt ~= nil

    -- Initialize wizard state
    local state = {
        name = existing_prompt and existing_prompt.text or "",
        behavior_variant = existing_prompt and existing_prompt.behavior_variant or nil,  -- nil = use global
        behavior_override = existing_prompt and existing_prompt.behavior_override or "",
        prompt = existing_prompt and existing_prompt.prompt or "",
        context = existing_prompt and existing_prompt.context or nil,
        include_book_context = existing_prompt and existing_prompt.include_book_context or (not existing_prompt and true) or false,
        accept_quick_answer = existing_prompt and existing_prompt.accept_quick_answer == true or false,
        skip_language_instruction = existing_prompt and existing_prompt.skip_language_instruction or false,
        skip_domain = existing_prompt and existing_prompt.skip_domain or false,
        -- Background gate (tri-state: nil = follow domain / true / false) — no `or nil`,
        -- that would collapse an explicit false into "follow domain"
        skip_background = existing_prompt and existing_prompt.skip_background,
        domain = existing_prompt and existing_prompt.domain or nil,
        temperature = actionTemperature(existing_prompt),  -- nil = use global
        -- New format: reasoning_config (nil = global, "off" = force off, table = per-provider)
        reasoning_config = existing_prompt and existing_prompt.reasoning_config or nil,
        -- Legacy format (for backward compatibility)
        extended_thinking = existing_prompt and existing_prompt.extended_thinking or nil,
        thinking_budget = existing_prompt and existing_prompt.thinking_budget or nil,
        provider = existing_prompt and existing_prompt.provider or nil,  -- nil = use global
        model = existing_prompt and existing_prompt.model or nil,  -- nil = use global
        model_tier = existing_prompt and existing_prompt.model_tier or nil,  -- nil = no speed hint (18e)
        -- Context extraction flags (off by default for custom actions)
        use_book_text = existing_prompt and existing_prompt.use_book_text or false,
        use_highlights = existing_prompt and existing_prompt.use_highlights or false,
        use_annotations = existing_prompt and existing_prompt.use_annotations or false,
        use_reading_progress = existing_prompt and existing_prompt.use_reading_progress or false,
        use_reading_stats = existing_prompt and existing_prompt.use_reading_stats or false,
        use_advanced_stats = existing_prompt and existing_prompt.use_advanced_stats or false,
        use_notebook = existing_prompt and existing_prompt.use_notebook or false,
        use_library = existing_prompt and existing_prompt.use_library or false,
        -- View mode flags
        translate_view = existing_prompt and existing_prompt.translate_view or false,
        compact_view = existing_prompt and existing_prompt.compact_view or false,
        dictionary_view = existing_prompt and existing_prompt.dictionary_view or false,
        minimal_buttons = existing_prompt and existing_prompt.minimal_buttons or false,
        -- Web search (tri-state: nil/true/false). No `or nil`: it turned an
        -- action's Never (false) into Follow global (B575)
        enable_web_search = existing_prompt and existing_prompt.enable_web_search,
        existing_prompt = existing_prompt,
    }
    if is_edit then PromptsManager.rememberLoaded(state) end

    self:showStep1_NameAndContext(state)
end

-- Step 1: Name and Context selection
function PromptsManager:showStep1_NameAndContext(state)
    local is_edit = state.existing_prompt ~= nil

    -- Build button rows
    local button_rows = {}

    -- Row 1: Cancel, Context, Next
    table.insert(button_rows, {
        {
            text = _("Cancel"),
            id = "close",
            callback = function()
                UIManager:close(self.step1_dialog)
                self:show()
            end,
        },
        {
            text = _("Context: ") .. (state.context and self:getContextDisplayName(state.context) or _("Not set")),
            callback = function()
                state.name = self.step1_dialog:getInputText()
                UIManager:close(self.step1_dialog)
                self:showContextSelectorWizard(state)
            end,
        },
        {
            text = _("Next →"),
            callback = function()
                local name = self.step1_dialog:getInputText()
                if name == "" then
                    UIManager:show(InfoMessage:new{
                        text = _("Please enter a prompt name"),
                    })
                    return
                end
                if not state.context then
                    UIManager:show(InfoMessage:new{
                        text = _("Please select a context first"),
                    })
                    return
                end
                state.name = name
                UIManager:close(self.step1_dialog)
                self:showStep2_ActionPrompt(state)
            end,
        },
    })

    -- Row 2: Add to Highlight Menu | Add to Dictionary Popup (highlight contexts only)
    if state.context and self:contextIncludesHighlight(state.context) then
        local highlight_checkbox = state.add_to_highlight_menu and "☑ " or "☐ "
        local dict_checkbox = state.add_to_dictionary_popup and "☑ " or "☐ "
        table.insert(button_rows, {
            {
                text = highlight_checkbox .. _("Highlight Menu"),
                callback = function()
                    state.name = self.step1_dialog:getInputText()
                    state.add_to_highlight_menu = not state.add_to_highlight_menu
                    UIManager:close(self.step1_dialog)
                    self:showStep1_NameAndContext(state)
                end,
            },
            {
                text = dict_checkbox .. _("Dictionary Popup"),
                callback = function()
                    state.name = self.step1_dialog:getInputText()
                    state.add_to_dictionary_popup = not state.add_to_dictionary_popup
                    UIManager:close(self.step1_dialog)
                    self:showStep1_NameAndContext(state)
                end,
            },
        })
    end

    -- Build description based on context
    local description = _("Example: 'Summarize', 'Explain Simply', 'Find Themes'")
    if state.context then
        local info = self:getContextInfo(state.context, state.include_book_context)
        if info and info.includes then
            description = description .. "\n\n" .. info.includes
        end
    end

    self.step1_dialog = InputDialog:new{
        title = is_edit and _("Edit Action - Name") or _("Step 1/3: Name & Context"),
        input = state.name,
        input_hint = _("Enter a short name (shown as button)"),
        description = description,
        buttons = button_rows,
    }

    UIManager:show(self.step1_dialog)
    self.step1_dialog:onShowKeyboard()
end

-- Get context info including what data is available
function PromptsManager:getContextInfo(context_value, include_book_context)
    local context_info = {
        highlight = {
            text = _("Highlight"),
            desc = _("When text is selected in a book"),
            -- Note: book info can be optionally included via include_book_context flag
            includes = include_book_context
                and _("Includes: selected text + book title, author")
                or _("Includes: selected text only"),
        },
        book = {
            text = _("Book"),
            desc = _("File browser selection or 'New Book Chat/Action' gesture"),
            includes = _("Includes: book title, author (automatic)"),
        },
        library = {
            text = _("Library"),
            desc = _("When multiple books are selected"),
            includes = _("Includes: list of books with titles/authors, count"),
        },
        general = {
            text = _("General"),
            desc = _("General chat, no specific context"),
            includes = _("Available: translation language"),
        },
        both = {
            text = _("Highlight & Book"),
            desc = _("Both highlight and book contexts"),
            includes = _("Highlight: selected text; Book: title/author"),
        },
        all = {
            text = _("All Contexts"),
            desc = _("Available everywhere"),
            includes = _("Varies by trigger"),
        },
    }
    return context_info[context_value]
end

-- Check if a context includes highlight context (where include_book_context applies)
function PromptsManager:contextIncludesHighlight(context)
    return context == "highlight" or context == "both" or context == "both+general" or context == "highlight+general"
end

-- Check if a context includes book context (where context extraction flags apply)
function PromptsManager:contextIncludesBook(context)
    return context == "book" or context == "both" or context == "both+general" or context == "book+general"
end

-- Check if a context can use per-book data (annotations, notebook)
-- These are single-book contexts where per-book data gates make sense
function PromptsManager:canUsePerBookData(context)
    return context == "highlight" or context == "book" or context == "both"
        or context == "both+general" or context == "highlight+general" or context == "book+general"
end

-- Determine if an action can use text extraction (runs in reading mode)
-- Used to show/hide the "Allow text extraction" toggle in action settings
-- @param action_or_context: Action table, state table, or context string
-- @param is_new_action: boolean, true if creating a new action (more permissive)
-- @return boolean: true if text extraction toggle should be shown
function PromptsManager:canUseTextExtraction(action_or_context, is_new_action)
    local context, action
    if type(action_or_context) == "table" then
        context = action_or_context.context
        action = action_or_context
    else
        context = action_or_context
        action = nil
    end

    -- Highlight context: always in reading mode (can't highlight without open book)
    if context == "highlight" or context == "highlight+general" then
        return true
    end

    -- "both" context: includes highlight, always in reading mode
    if context == "both" or context == "both+general" then
        return true
    end

    -- Book context: depends on whether action requires open book
    if context == "book" or context == "book+general" then
        if is_new_action then
            -- New custom actions: show toggle (user may add text placeholders)
            return true
        elseif action then
            -- Existing actions: only if it requires reading mode
            return Actions.requiresOpenBook(action)
        end
        return false
    end

    -- "library", "general": cannot reliably extract text
    return false
end

-- Get default system prompt for a context
-- For compound contexts (both), returns nil since the actual default varies by trigger
function PromptsManager:getDefaultSystemPrompt(context)
    local defaults = {
        highlight = "You are a helpful reading assistant. The user has highlighted text from a book and wants help understanding or exploring it.",
        book = "You are an AI assistant helping with questions about books. The user has selected a book from their library and wants to know more about it.",
        library = "You are an AI assistant helping analyze and compare books. The user has selected multiple books from their library and wants insights about the collection.",
        general = "You are a helpful AI assistant ready to engage in conversation, answer questions, and help with various tasks.",
        -- Compound contexts don't have a single default - it varies by how the prompt is triggered
        both = nil,
        all = nil,
    }
    return defaults[context]
end

-- Context selector for wizard
function PromptsManager:showContextSelectorWizard(state)
    local context_options = {
        { value = "highlight" },
        { value = "book" },
        { value = "library" },
        { value = "general" },
    }

    local buttons = {}

    for _idx,option in ipairs(context_options) do
        local info = self:getContextInfo(option.value, state.include_book_context)
        local prefix = (state.context == option.value) and "● " or "○ "
        table.insert(buttons, {
            {
                text = prefix .. info.text,
                callback = function()
                    state.context = option.value
                    UIManager:close(self.context_dialog)
                    self:showStep1_NameAndContext(state)
                end,
            },
        })
    end

    -- Info button
    table.insert(buttons, {
        {
            text = "ⓘ " .. _("Info"),
            callback = function()
                local InfoMessage = require("ui/widget/infomessage")
                UIManager:show(InfoMessage:new{
                    text = _("Context determines when your action appears and what data is available:") .. "\n\n" ..
                           "• " .. _("Highlight") .. ": " .. _("When text is selected. Gets: selected text, optionally book info") .. "\n\n" ..
                           "• " .. _("Book") .. ": " .. _("File browser or 'New Book Chat/Action'. Gets: title, author") .. "\n\n" ..
                           "• " .. _("Library") .. ": " .. _("Multiple books selected. Gets: the picked books' titles, with their count") .. "\n\n" ..
                           "• " .. _("General") .. ": " .. _("Standalone chat. No automatic context"),
                })
            end,
        },
    })

    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.context_dialog)
                self:showStep1_NameAndContext(state)
            end,
        },
    })

    self.context_dialog = ButtonDialog:new{
        title = _("Select Context"),
        buttons = buttons,
        -- A tap outside is Cancel: back to the step it came from (B360)
        tap_close_callback = function() self:showStep1_NameAndContext(state) end,
    }

    UIManager:show(self.context_dialog)
end

-- Behavior selector for wizard Step 3 (returns to Step 3 Settings)
function PromptsManager:showWizardBehaviorSelector(state)
    local custom_behaviors = (self.plugin.settings:readSetting("features") or {}).custom_behaviors
    -- Determine current selection for radio button display
    local current_selection = "global"
    if state.behavior_override and state.behavior_override ~= "" then
        current_selection = "custom"
    elseif state.behavior_variant == "none" then
        current_selection = "none"
    elseif isBuiltinBehavior(state.behavior_variant, custom_behaviors) then
        current_selection = state.behavior_variant
    end

    -- Build behavior options dynamically (built-in + file + UI-created)
    local behavior_options = {
        { id = "global", text = _("Global (use setting)") },
    }

    local builtin_options = getBuiltinBehaviorOptions(custom_behaviors)
    for _idx,opt in ipairs(builtin_options) do
        table.insert(behavior_options, { id = opt.id, text = opt.text .. " (" .. opt.desc .. ")" })
    end

    table.insert(behavior_options, { id = "none", text = _("None (no behavior)") })
    table.insert(behavior_options, { id = "custom", text = _("Custom...") })

    local buttons = {}
    for _idx,option in ipairs(behavior_options) do
        local prefix = (current_selection == option.id) and "● " or "○ "
        table.insert(buttons, {
            {
                text = prefix .. option.text,
                callback = function()
                    UIManager:close(self.wizard_behavior_dialog)
                    if option.id == "custom" then
                        self:showWizardCustomBehaviorInput(state)
                    else
                        if option.id == "global" then
                            state.behavior_variant = nil
                            state.behavior_override = ""
                        elseif option.id == "none" then
                            state.behavior_variant = "none"
                            state.behavior_override = ""
                        else
                            state.behavior_variant = option.id
                            state.behavior_override = ""
                        end
                        self:showStep3_Settings(state)
                    end
                end,
            },
        })
    end

    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.wizard_behavior_dialog)
                self:showStep3_Settings(state)
            end,
        },
    })

    self.wizard_behavior_dialog = ButtonDialog:new{
        title = _("AI Behavior"),
        buttons = buttons,
        tap_close_callback = function() self:showStep3_Settings(state) end,
    }

    UIManager:show(self.wizard_behavior_dialog)
end

-- Custom behavior input for wizard (returns to Step 3 Settings)
function PromptsManager:showWizardCustomBehaviorInput(state)
    local dialog
    dialog = InputDialog:new{
        title = _("Custom Behavior"),
        input = state.behavior_override or "",
        input_hint = _("Describe how the AI should behave"),
        fullscreen = true,
        allow_newline = true,
        buttons = {
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(dialog)
                        self:showWizardBehaviorSelector(state)
                    end,
                },
                {
                    text = _("OK"),
                    callback = function()
                        local text = dialog:getInputText()
                        if text and text ~= "" then
                            state.behavior_override = text
                            state.behavior_variant = nil
                        end
                        UIManager:close(dialog)
                        self:showStep3_Settings(state)
                    end,
                },
            },
        },
    }

    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Step 2: Action Prompt (required, fullscreen with Insert button)
function PromptsManager:showStep2_ActionPrompt(state)
    local is_edit = state.existing_prompt ~= nil

    local dialog
    dialog = InputDialog:new{
        title = is_edit and _("Edit Action - Action Prompt") or _("Step 2/3: Action Prompt"),
        input = state.prompt or "",
        input_hint = _("What should the AI do?"),
        description = _("Write the AI instruction. Tap 'Help' for tips, 'Insert...' for placeholders."),
        fullscreen = true,
        allow_newline = true,
        buttons = {
            {
                {
                    text = _("← Back"),
                    callback = function()
                        state.prompt = dialog:getInputText()
                        UIManager:close(dialog)
                        self:showStep1_NameAndContext(state)
                    end,
                },
                {
                    text = _("Help"),
                    callback = function()
                        UIManager:show(InfoMessage:new{
                            text = _([[Writing Action Prompts

• Use 'Insert...' to add placeholders like {title}, {author}, {highlighted_text}

• Tip: When using this action, there's an input field for optional additional context

• Reading-mode placeholders ({reading_progress}, {book_text}, {highlights}, {annotations}) auto-hide this action in File Browser — it only appears when reading

• Test actions with the web inspector: 'lua tests/inspect.lua --web' from the plugin folder

• See README for full placeholder list and examples]]),
                        })
                    end,
                },
                {
                    text = _("Insert..."),
                    callback = function()
                        state.prompt = dialog:getInputText()
                        UIManager:close(dialog)
                        self:showPlaceholderSelectorWizard(state)
                    end,
                },
                {
                    text = _("Next →"),
                    callback = function()
                        local prompt_text = dialog:getInputText()
                        if prompt_text == "" then
                            UIManager:show(InfoMessage:new{
                                text = _("Action prompt cannot be empty"),
                            })
                            return
                        end
                        state.prompt = prompt_text
                        UIManager:close(dialog)
                        self:showStep3_Settings(state)
                    end,
                },
            },
        },
    }

    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Step 3: Unified Settings (replaces old Step 2 Behavior + Step 4 Advanced + Step 1 checkboxes)
function PromptsManager:showStep3_Settings(state)
    local is_edit = state.existing_prompt ~= nil

    -- Behavior display
    local behavior_display
    if state.behavior_override and state.behavior_override ~= "" then
        behavior_display = _("Custom")
    elseif state.behavior_variant == "none" then
        behavior_display = _("None")
    elseif state.behavior_variant then
        local behavior = SystemPrompts.getBehaviorById(state.behavior_variant,
            (self.plugin.settings:readSetting("features") or {}).custom_behaviors)
        if behavior then
            behavior_display = behavior.name
        else
            behavior_display = state.behavior_variant
        end
    else
        behavior_display = _("Global")
    end

    -- Domain display
    local custom_domains = (self.plugin.settings:readSetting("features") or {}).custom_domains or {}
    local domain_display = getDomainDisplayText(state, custom_domains)

    -- Temperature display
    local temp_display = state.temperature and string.format("%.1f", state.temperature) or _("Global")

    -- Reasoning display
    local thinking_display = self:getStateReasoningDisplayText(state)

    -- Provider/model display
    local provider_display = state.provider or _("Global")
    local model_display = self:modelDisplayText(state)

    -- Collect items, lay out 2 per row (same order as edit dialogs)
    local items = {}

    -- Row 1: Provider | Model
    table.insert(items, {
        text = _("Provider: ") .. provider_display,
        callback = function()
            self:showProviderSelector(state)
        end,
    })

    table.insert(items, {
        text = _("Model: ") .. model_display,
        callback = function()
            if not state.provider then
                UIManager:show(InfoMessage:new{
                    text = _("Please select a provider first"),
                })
                return
            end
            self:showModelSelector(state)
        end,
    })

    -- Row 2: Behavior | Domain
    table.insert(items, {
        text = _("Behavior: ") .. behavior_display,
        callback = function()
            UIManager:close(self.step3_dialog)
            self:showWizardBehaviorSelector(state)
        end,
    })

    table.insert(items, {
        text = _("Domain: ") .. domain_display,
        callback = function()
            UIManager:close(self.step3_dialog)
            self:showDomainSelector(state, function()
                self:showStep3_Settings(state)
            end)
        end,
    })

    -- Row 3: Temperature | Reasoning
    table.insert(items, {
        text = _("Temp: ") .. temp_display,
        callback = function()
            self:showTemperatureSelector(state)
        end,
    })

    table.insert(items, {
        text = _("Reasoning: ") .. thinking_display,
        callback = function()
            self:showThinkingSelector(state)
        end,
    })

    -- Row 4: Tier | Web
    table.insert(items, {
        text = _("Tier: ") .. self:getModelTierDisplayText(state),
        callback = function()
            self:showModelTierSelector(state, function()
                UIManager:close(self.step3_dialog)
                self:showStep3_Settings(state)
            end)
        end,
    })

    local web_display = state.enable_web_search == true and _("Always")
        or state.enable_web_search == false and _("Never")
        or _("Global")
    table.insert(items, {
        text = _("Web: ") .. web_display,
        callback = function()
            self:showWebSearchSelector(state, function()
                UIManager:close(self.step3_dialog)
                self:showStep3_Settings(state)
            end)
        end,
    })

    table.insert(items, {
        text = _("Background: ") .. self:getBackgroundDisplayText(state),
        callback = function()
            self:showBackgroundSelector(state, function()
                UIManager:close(self.step3_dialog)
                self:showStep3_Settings(state)
            end)
        end,
    })

    if state.context and self:contextIncludesHighlight(state.context) then
        table.insert(items, {
            text = _("View: ") .. self:getViewModeDisplayText(state),
            callback = function()
                self:showViewModeSelector(state, function()
                    UIManager:close(self.step3_dialog)
                    self:showStep3_Settings(state)
                end)
            end,
        })
    end

    -- Checkboxes
    table.insert(items, {
        text = (state.skip_language_instruction and "☑ " or "☐ ") .. _("Skip language"),
        callback = function()
            state.skip_language_instruction = not state.skip_language_instruction
            UIManager:close(self.step3_dialog)
            self:showStep3_Settings(state)
        end,
    })

    if state.context and self:contextIncludesHighlight(state.context) then
        table.insert(items, {
            text = (state.include_book_context and "☑ " or "☐ ") .. _("Include book info"),
            callback = function()
                state.include_book_context = not state.include_book_context
                UIManager:close(self.step3_dialog)
                self:showStep3_Settings(state)
            end,
        })
    end

    -- Takes the Quick preset (R6, 2026-10-20): the ⚡ chip, an action's Quick
    -- answer and the Quick default reach only the actions with this on. Never
    -- an action that saves a result: a short answer would break what it saves.
    if require("koassistant.request.run_options").isModelOnly(state) then
        table.insert(items, { text = _("Takes the Quick preset: never (it saves a result)"), enabled = false })
    else
        table.insert(items, {
            text = (state.accept_quick_answer and "☑ " or "☐ ") .. _("Takes the Quick preset"),
            callback = function()
                state.accept_quick_answer = not state.accept_quick_answer
                UIManager:close(self.step3_dialog)
                self:showStep3_Settings(state)
            end,
        })
    end

    if state.context and self:canUseTextExtraction(state, true) then
        table.insert(items, {
            text = (state.use_book_text and "☑ " or "☐ ") .. _("Allow text extraction"),
            callback = function()
                state.use_book_text = not state.use_book_text
                if state.use_book_text then
                    local features = self.plugin.settings:readSetting("features") or {}
                    if require("koassistant.request.privacy_gates").summary({ features = features }).book_text.state == "never" then
                        UIManager:show(InfoMessage:new{
                            text = _("Text extraction enabled. Note: book text is set to Never for all books (Settings → Privacy & Data → Text Extraction), so this action is refused until that changes."),
                            timeout = 4,
                        })
                    end
                end
                UIManager:close(self.step3_dialog)
                self:showStep3_Settings(state)
            end,
        })
    end

    if state.context and self:canUsePerBookData(state.context) then
        local hl_locked = state.use_annotations == true
        local hl_checkbox = hl_locked and "☑ " or (state.use_highlights and "☑ " or "☐ ")
        local hl_suffix = hl_locked and " ←" or ""
        table.insert(items, {
            text = hl_checkbox .. _("Allow highlight use") .. hl_suffix,
            callback = function()
                if hl_locked then
                    UIManager:show(InfoMessage:new{
                        text = _("Highlights are always on when annotations are enabled."),
                        timeout = 3,
                    })
                    return
                end
                state.use_highlights = not state.use_highlights
                if state.use_highlights then
                    local features = self.plugin.settings:readSetting("features") or {}
                    if require("koassistant.request.privacy_gates").summary({ features = features }).highlights.state == "never" then
                        UIManager:show(InfoMessage:new{
                            text = _("Highlight use enabled. Note: highlights are set to Never for all books (Settings → Privacy & Data), so none are sent until that changes."),
                            timeout = 4,
                        })
                    end
                end
                UIManager:close(self.step3_dialog)
                self:showStep3_Settings(state)
            end,
        })
        table.insert(items, {
            text = (state.use_annotations and "☑ " or "☐ ") .. _("Allow annotation use (notes)"),
            callback = function()
                state.use_annotations = not state.use_annotations
                if state.use_annotations then
                    state.use_highlights = true
                    local features = self.plugin.settings:readSetting("features") or {}
                    if require("koassistant.request.privacy_gates").summary({ features = features }).annotations.state == "never" then
                        UIManager:show(InfoMessage:new{
                            text = _("Annotation use enabled. Note: annotation notes are set to Never for all books (Settings → Privacy & Data), so none are sent until that changes."),
                            timeout = 4,
                        })
                    end
                end
                UIManager:close(self.step3_dialog)
                self:showStep3_Settings(state)
            end,
        })
        table.insert(items, {
            text = (state.use_notebook and "☑ " or "☐ ") .. _("Allow notebook use"),
            callback = function()
                state.use_notebook = not state.use_notebook
                if state.use_notebook then
                    local features = self.plugin.settings:readSetting("features") or {}
                    if require("koassistant.request.privacy_gates").summary({ features = features }).notebook.state == "never" then
                        UIManager:show(InfoMessage:new{
                            text = _("Notebook use enabled. Note: the notebook is set to Never for all books (Settings → Privacy & Data), so it is not sent until that changes."),
                            timeout = 4,
                        })
                    end
                end
                UIManager:close(self.step3_dialog)
                self:showStep3_Settings(state)
            end,
        })
    end

    -- Library Scan and reading habits (library-level, not per-book): the
    -- habits are read from the library's books, so their box shows once
    -- Library Scan is ticked, and goes off with it
    if state.context then
        table.insert(items, {
            text = (state.use_library and "☑ " or "☐ ") .. _("Allow Library Scan"),
            callback = function()
                state.use_library = not state.use_library
                if state.use_library then
                    local features = self.plugin.settings:readSetting("features") or {}
                    if require("koassistant.request.privacy_gates").summary({ features = features }).book_list.state == "never" then
                        UIManager:show(InfoMessage:new{
                            text = _("Library Scan enabled for this action. Note: Library Scan is set to Never (Settings → Privacy & Data), so it is not sent until that changes."),
                            timeout = 4,
                        })
                    end
                else
                    state.use_advanced_stats = false
                end
                UIManager:close(self.step3_dialog)
                self:showStep3_Settings(state)
            end,
        })
    end
    if state.context and state.use_library then
        table.insert(items, {
            text = (state.use_advanced_stats and "☑ " or "☐ ") .. _("Allow reading habits"),
            callback = function()
                state.use_advanced_stats = not state.use_advanced_stats
                if state.use_advanced_stats then
                    local features = self.plugin.settings:readSetting("features") or {}
                    if require("koassistant.request.privacy_gates").summary({ features = features }).habits.state == "never" then
                        UIManager:show(InfoMessage:new{
                            text = _("Reading habits enabled for this action. Note: reading habits are set to Never (Settings → Privacy & Data), so they are not sent until that changes."),
                            timeout = 4,
                        })
                    end
                end
                UIManager:close(self.step3_dialog)
                self:showStep3_Settings(state)
            end,
        })
    end

    -- Lay out items 2 per row
    local buttons = {}
    for i = 1, #items, 2 do
        if items[i + 1] then
            table.insert(buttons, { items[i], items[i + 1] })
        else
            table.insert(buttons, { items[i] })
        end
    end

    -- Back / Save row
    table.insert(buttons, {
        {
            text = _("← Back"),
            callback = function()
                UIManager:close(self.step3_dialog)
                self:showStep2_ActionPrompt(state)
            end,
        },
        {
            text = is_edit and _("Save") or _("Create"),
            callback = function()
                UIManager:close(self.step3_dialog)

                -- Save the action
                if is_edit then
                    self:updatePrompt(state.existing_prompt, state)
                else
                    self:addPrompt(state)
                end

                -- Refresh prompts menu
                if self.prompts_menu then
                    UIManager:close(self.prompts_menu)
                end
                self:show()
            end,
        },
    })

    self.step3_dialog = ButtonDialog:new{
        title = is_edit and _("Edit Action - Settings") or _("Step 3/3: Settings"),
        buttons = buttons,
        tap_close_callback = function()
            self:show()
        end,
    }

    UIManager:show(self.step3_dialog)
end

-- Temperature selector dialog
function PromptsManager:showTemperatureSelector(state)
    local SpinWidget = require("ui/widget/spinwidget")

    -- Current value or default to 0.7
    local current_temp = state.temperature or 0.7

    -- Build value table for 0.0 to 2.0 in 0.1 increments
    local value_table = {}
    for i = 0, 20 do
        table.insert(value_table, i / 10)
    end

    -- Find current index in table
    local value_index = math.floor(current_temp * 10) + 1
    if value_index < 1 then value_index = 1 end
    if value_index > 21 then value_index = 21 end

    local spin_widget = SpinWidget:new{
        title_text = _("Temperature"),
        info_text = _("Range: 0.0-2.0 (Anthropic max 1.0)\nLower = focused, deterministic\nHigher = creative, varied"),
        value_table = value_table,
        value_index = value_index,
        default_value = 8,  -- Index for 0.7
        extra_text = _("Global"),
        extra_callback = function()
            state.temperature = nil
            UIManager:close(self.step3_dialog)
            self:showStep3_Settings(state)
        end,
        callback = function(spin)
            state.temperature = spin.value
            UIManager:close(self.step3_dialog)
            self:showStep3_Settings(state)
        end,
    }

    UIManager:show(spin_widget)
end

-- View-route honesty (A7b): is this action in the Minimal Popup registry with
-- the feature on? Then eligible sends open as the popup FIRST and the view
-- flag serves the expanded / doesn't-fit path — the editor must say so
-- instead of implying the flag decides alone.
function PromptsManager:_minimalPopupRegistered(state)
    -- The three editors carry the action under different keys: wizard =
    -- existing_prompt (state.prompt there is the prompt TEXT), builtin
    -- editor = prompt (table), custom quick settings = prompt_ref.
    local ref = state.existing_prompt or state.prompt_ref
        or (type(state.prompt) == "table" and state.prompt or nil)
    local id = ref and ref.id
    if not id then return false end
    return Constants.answersInPopup(self.plugin.settings:readSetting("features") or {}, id)
end

-- Get display text for current view mode
function PromptsManager:getViewModeDisplayText(state)
    local base
    if state.translate_view then
        base = _("Translate")
    elseif state.dictionary_view then
        base = _("Dictionary")
    elseif state.compact_view then
        base = _("Dictionary Compact")
    else
        base = _("Standard")
    end
    if self:_minimalPopupRegistered(state) then
        return T(_("%1 · opens as Minimal Popup first"), base)
    end
    return base
end

-- View mode selector dialog
-- @param state: Action state being edited
-- @param refresh_callback: Callback to refresh the parent dialog after selection
function PromptsManager:showViewModeSelector(state, refresh_callback)
    local view_modes = {
        { id = "standard", text = _("Standard"), desc = _("Full dialog with all buttons") },
        { id = "dictionary", text = _("Dictionary"), desc = _("Full-size with dictionary buttons") },
        { id = "compact", text = _("Dictionary Compact"), desc = _("Compact with language buttons") },
        { id = "translate", text = _("Translate"), desc = _("With language switch and original toggle") },
    }

    -- Determine current selection
    local current = "standard"
    if state.translate_view then
        current = "translate"
    elseif state.dictionary_view then
        current = "dictionary"
    elseif state.compact_view then
        current = "compact"
    end

    local buttons = {}

    for _idx, mode in ipairs(view_modes) do
        local prefix = (current == mode.id) and "● " or "○ "
        table.insert(buttons, {
            {
                text = prefix .. mode.text,
                callback = function()
                    UIManager:close(self.view_mode_dialog)
                    -- Reset all view flags
                    state.translate_view = false
                    state.compact_view = false
                    state.dictionary_view = false
                    state.minimal_buttons = false
                    -- Set based on selection
                    if mode.id == "dictionary" then
                        state.dictionary_view = true
                        state.minimal_buttons = true
                    elseif mode.id == "compact" then
                        state.compact_view = true
                        state.minimal_buttons = true
                    elseif mode.id == "translate" then
                        state.translate_view = true
                    end
                    -- Refresh parent dialog
                    if refresh_callback then
                        refresh_callback()
                    end
                end,
            },
        })
    end

    -- Info button
    table.insert(buttons, {
        {
            text = "ⓘ " .. _("Info"),
            callback = function()
                local InfoMessage = require("ui/widget/infomessage")
                UIManager:show(InfoMessage:new{
                    text = _("View modes control how results are displayed:") .. "\n\n" ..
                           "• " .. _("Standard") .. ": " .. _("Full dialog with all response action buttons") .. "\n\n" ..
                           "• " .. _("Dictionary") .. ": " .. _("Full-size dialog with dictionary buttons (language, context, action switcher). Expands to full chat via → Chat button") .. "\n\n" ..
                           "• " .. _("Dictionary Compact") .. ": " .. _("Smaller dialog for quick lookups, with the same dictionary buttons. Grows to fit a longer answer. Expands to full chat via → Chat button") .. "\n\n" ..
                           "• " .. _("Translate") .. ": " .. _("Translation view with language switch button and toggle to show/hide the original text"),
                })
            end,
        },
    })

    -- Cancel button
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.view_mode_dialog)
                -- Restore parent dialog with keyboard
                if refresh_callback then
                    refresh_callback()
                end
            end,
        },
    })

    local vm_title = _("View Mode")
    if self:_minimalPopupRegistered(state) then
        vm_title = vm_title .. "\n"
            .. _("This action is in the Minimal Popup list: it opens there first, and the view below applies when it expands or doesn't fit.")
    end
    self.view_mode_dialog = ButtonDialog:new{
        title = vm_title,
        buttons = buttons,
    }

    UIManager:show(self.view_mode_dialog)
end

-- Web search selector dialog (shared between builtin and custom editors)
-- @param state: Action state being edited (state.enable_web_search: nil/true/false)
-- @param refresh_callback: Callback to refresh the parent dialog
function PromptsManager:showWebSearchSelector(state, refresh_callback)
    local options = {
        { value = "global", text = _("Global (use setting)"), desc = _("Uses the global web search setting") },
        { value = true, text = _("Always use web search"), desc = _("Force web search on, even if global setting is off") },
        { value = false, text = _("Never use web search"), desc = _("Force web search off, even if global setting is on") },
    }

    -- Map current state to option value
    local current
    if state.enable_web_search == true then
        current = true
    elseif state.enable_web_search == false then
        current = false
    else
        current = "global"
    end

    local buttons = {}

    for _idx, opt in ipairs(options) do
        local is_selected = current == opt.value
        table.insert(buttons, {
            {
                text = (is_selected and "● " or "○ ") .. opt.text,
                callback = function()
                    -- Convert back to tri-state
                    if opt.value == "global" then
                        state.enable_web_search = nil
                    else
                        state.enable_web_search = opt.value
                    end
                    UIManager:close(self.web_search_dialog)
                    if refresh_callback then
                        refresh_callback()
                    end
                end,
            },
        })
    end

    -- Cancel button
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.web_search_dialog)
                if refresh_callback then
                    refresh_callback()
                end
            end,
        },
    })

    self.web_search_dialog = ButtonDialog:new{
        title = _("Web Search"),
        buttons = buttons,
    }

    UIManager:show(self.web_search_dialog)
end

-- Per-book Background selector (book_background_plan.md §3) — tri-state gate for the
-- reader's standing note about the book. Default follows the Domain setting, because
-- the actions that skip the domain (translate, dictionary, wiki…) are the same ones a
-- standing note would only distract. Exposed because picking Domain: None would
-- otherwise silently drop the Background too.
-- @param state: Action state being edited (state.skip_background: nil/true/false)
-- @param refresh_callback: Callback to refresh the parent dialog
function PromptsManager:showBackgroundSelector(state, refresh_callback)
    -- (No `desc` field: this dialog renders option text only)
    local options = {
        { value = "domain", text = _("Follow domain (default)") },
        { value = false, text = _("Always include") },
        { value = true, text = _("Never include") },
    }

    local current = "domain"
    if state.skip_background == true then
        current = true
    elseif state.skip_background == false then
        current = false
    end

    local buttons = {}
    for _idx, opt in ipairs(options) do
        local is_selected = current == opt.value
        table.insert(buttons, {
            {
                text = (is_selected and "● " or "○ ") .. opt.text,
                callback = function()
                    if opt.value == "domain" then
                        state.skip_background = nil
                    else
                        state.skip_background = opt.value
                    end
                    UIManager:close(self.background_dialog)
                    if refresh_callback then
                        refresh_callback()
                    end
                end,
            },
        })
    end

    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.background_dialog)
                if refresh_callback then
                    refresh_callback()
                end
            end,
        },
    })

    self.background_dialog = ButtonDialog:new{
        title = _("Book Background"),
        buttons = buttons,
    }

    UIManager:show(self.background_dialog)
end

-- Row label for the Background gate (shared by the three settings screens)
function PromptsManager:getBackgroundDisplayText(state)
    if state.skip_background == true then return _("Never") end
    if state.skip_background == false then return _("Always") end
    return _("Follow domain")
end

-- Row label for the model tier hint (item 18e; shared by the three settings screens)
function PromptsManager:getModelTierDisplayText(state)
    local labels = {
        fastest = _("Fastest"),
        ultrafast = _("Ultrafast"),
        fast = _("Fast"),
        standard = _("Standard"),
        flagship = _("Flagship"),
        frontier = _("Frontier"),
    }
    -- Hand-edited values outside the picker's set (custom_actions.lua) must not
    -- display as "None" while the hint is actually live — show them verbatim.
    local label
    if state.model_tier and not labels[state.model_tier] then
        label = state.model_tier
    else
        label = labels[state.model_tier]
    end
    if not label then return _("None") end
    -- Precedence made visible (maintainer 2026-08-09): a concrete model pin
    -- always beats the tier hint — say so, instead of two live-looking rows
    -- silently fighting.
    if state.model then
        return T(_("%1 (unused: model set)"), label)
    end
    return label
end

-- Model tier selector (item 18e): a speed hint — the action uses a faster model
-- of the current provider (unless Advanced → "Faster Models for Quick Actions"
-- is turned off). Model only; prompt/reasoning unchanged. Explicit
-- provider/model pins on the action (and ⚡ session picks) win over the hint.
-- @param state: Action state being edited (state.model_tier: nil/"fastest"/tier name)
-- @param refresh_callback: Callback to refresh the parent dialog
function PromptsManager:showModelTierSelector(state, refresh_callback)
    local options = {
        { value = nil, text = _("None (use configured model)") },
        { value = "fastest", text = _("Fastest available") },
        { value = "ultrafast", text = _("Ultrafast") },
        { value = "fast", text = _("Fast") },
        { value = "standard", text = _("Standard") },
    }
    local buttons = {}
    for _idx, opt in ipairs(options) do
        local is_selected = state.model_tier == opt.value
        table.insert(buttons, {
            {
                text = (is_selected and "● " or "○ ") .. opt.text,
                callback = function()
                    state.model_tier = opt.value
                    UIManager:close(self.model_tier_dialog)
                    if refresh_callback then
                        refresh_callback()
                    end
                end,
            },
        })
    end
    self.model_tier_dialog = ButtonDialog:new{
        title = _("Model Tier (speed hint)"),
        buttons = buttons,
    }
    UIManager:show(self.model_tier_dialog)
end

-- Extended thinking selector dialog
-- @param state: Action state being edited
-- @param refresh_callback: Optional callback to refresh the parent dialog (for builtin actions)
function PromptsManager:showThinkingSelector(state, refresh_callback)
    -- Determine refresh behavior
    local function refreshParent()
        if refresh_callback then
            refresh_callback()
        elseif state.prompt and state.prompt.source then
            -- Builtin action: has prompt reference with source field
            UIManager:close(self.builtin_settings_dialog)
            self:showBuiltinSettingsDialog(state)
        else
            -- Custom action wizard: refresh step 3
            UIManager:close(self.step3_dialog)
            self:showStep3_Settings(state)
        end
    end

    local buttons = {
        {
            {
                text = _("Global (use setting)"),
                callback = function()
                    state.reasoning_config = nil  -- Use per-provider global settings
                    UIManager:close(self.thinking_dialog)
                    refreshParent()
                end,
            },
        },
        {
            {
                text = _("Force OFF for all providers"),
                callback = function()
                    state.reasoning_config = "off"  -- Disable for all
                    UIManager:close(self.thinking_dialog)
                    refreshParent()
                end,
            },
        },
        {
            {
                text = _("Configure per-provider..."),
                callback = function()
                    UIManager:close(self.thinking_dialog)
                    self:showPerProviderReasoningMenu(state, refresh_callback)
                end,
            },
        },
        {
            {
                text = _("Cancel"),
                callback = function()
                    UIManager:close(self.thinking_dialog)
                end,
            },
        },
    }

    self.thinking_dialog = ButtonDialog:new{
        title = _("Reasoning/Thinking"),
        info_text = _([[Reasoning enables complex thinking for supported models.

• Global: no action override — uses your per-model preferences and global stance (Settings → Advanced → Reasoning)
• Force OFF: never use reasoning for this action
• Configure: set a per-provider override just for this action (effort/budget level)

May force temperature to 1.0 for some models.]]),
        buttons = buttons,
    }

    UIManager:show(self.thinking_dialog)
end

-- Per-provider reasoning configuration menu
-- @param state: Action state being edited
-- @param refresh_callback: Optional callback to refresh the parent dialog
function PromptsManager:showPerProviderReasoningMenu(state, refresh_callback)
    -- Store refresh callback in state for use by sub-dialogs
    state._refresh_callback = refresh_callback

    -- Initialize reasoning_config if needed
    if type(state.reasoning_config) ~= "table" then
        state.reasoning_config = {
            anthropic = nil,  -- nil = use global, false = off, { budget = N } = on
            openai = nil,     -- nil = use global, false = off, { effort = "..." } = on
            gemini = nil,     -- nil = use global, false = off, { level = "..." } = on
            zai = nil,        -- nil = use global, false = off, true = on
            deepseek = nil,   -- nil = use global, false = off, true = on
            openrouter = nil, -- nil = use global, false = off, { effort = "..." } = on
            requesty = nil,   -- nil = use global, false = off, { effort = "..." } = on
            groq = nil,
            together = nil,
            fireworks = nil,
            opencode = nil,   -- nil = use global, false = off, { effort = "..." } = on
            opencode_go = nil,
            a2agent = nil,    -- nil = use global, false = off, { effort = "..." } = on
            nanogpt = nil,    -- nil = use global, false = off, { effort = "..." } = on
            sambanova = nil,  -- nil = use global, false = off, true = on
            xai = nil,
            perplexity = nil,
        }
    end

    local function getStatusText(provider)
        local cfg = state.reasoning_config[provider]
        if cfg == nil then return _("(global)") end
        if cfg == false then return _("OFF") end
        if provider == "anthropic" then
            local status_parts = {}
            if cfg.effort then
                table.insert(status_parts, _("adaptive: ") .. cfg.effort)
            end
            if cfg.budget then
                table.insert(status_parts, T(_("%1 tokens"), cfg.budget))
            end
            if #status_parts > 0 then
                return _("ON (") .. table.concat(status_parts, ", ") .. ")"
            end
            return _("ON")
        elseif provider == "openai" and type(cfg) == "table" and cfg.effort then
            return _("ON (") .. cfg.effort .. ")"
        elseif provider == "gemini" then
            if type(cfg) == "table" then
                if cfg.level and cfg.budget then
                    return _("ON (") .. cfg.level .. ", " .. cfg.budget .. ")"
                elseif cfg.level then
                    return _("ON (") .. cfg.level .. ")"
                elseif cfg.budget then
                    return _("ON (") .. cfg.budget .. ")"
                end
            end
        elseif type(cfg) == "table" and cfg.effort then
            -- Effort-based providers (openrouter, groq, together, fireworks, xai, perplexity)
            return _("ON (") .. cfg.effort .. ")"
        end
        return _("ON")
    end

    -- Determine refresh behavior for Done button
    local function refreshParent()
        if refresh_callback then
            refresh_callback()
        elseif state.prompt and state.prompt.source then
            -- Builtin action: has prompt reference with source field
            UIManager:close(self.builtin_settings_dialog)
            self:showBuiltinSettingsDialog(state)
        else
            -- Custom action wizard: refresh step 3
            UIManager:close(self.step3_dialog)
            self:showStep3_Settings(state)
        end
    end

    -- Helper to create a binary config dialog (Global/OFF/ON)
    local function showBinaryConfig(provider, title)
        local function setAndClose(value)
            state.reasoning_config[provider] = value
            UIManager:close(self.binary_dialog)
            self:showPerProviderReasoningMenu(state)
        end
        self.binary_dialog = ButtonDialog:new{
            title = title,
            buttons = {
                { { text = _("Global (use setting)"), callback = function() setAndClose(nil) end } },
                { { text = _("OFF"), callback = function() setAndClose(false) end } },
                { { text = _("ON"), callback = function() setAndClose(true) end } },
                { { text = _("Cancel"), callback = function()
                    UIManager:close(self.binary_dialog)
                    self:showPerProviderReasoningMenu(state)
                end } },
            },
            tap_close_callback = function() self:showPerProviderReasoningMenu(state) end,
        }
        UIManager:show(self.binary_dialog)
    end

    -- Helper to create an effort config dialog (Global/OFF/effort levels)
    -- For toggleable providers (can turn reasoning off)
    local function showEffortConfig(provider, title, effort_options)
        local function setAndClose(value)
            state.reasoning_config[provider] = value
            UIManager:close(self.effort_dialog)
            self:showPerProviderReasoningMenu(state)
        end
        local btns = {
            { { text = _("Global (use setting)"), callback = function() setAndClose(nil) end } },
            { { text = _("OFF"), callback = function() setAndClose(false) end } },
        }
        for _idx, effort in ipairs(effort_options) do
            local label = effort:sub(1,1):upper() .. effort:sub(2) .. _(" effort")
            table.insert(btns, { { text = label, callback = function()
                setAndClose({ effort = effort })
            end } })
        end
        table.insert(btns, { { text = _("Cancel"), callback = function()
            UIManager:close(self.effort_dialog)
            self:showPerProviderReasoningMenu(state)
        end } })
        self.effort_dialog = ButtonDialog:new{
            title = title,
            buttons = btns,
            tap_close_callback = function() self:showPerProviderReasoningMenu(state) end,
        }
        UIManager:show(self.effort_dialog)
    end

    -- Helper for always-on providers (Global/effort levels, no OFF option)
    local function showAlwaysOnEffortConfig(provider, title, effort_options)
        local function setAndClose(value)
            state.reasoning_config[provider] = value
            UIManager:close(self.effort_dialog)
            self:showPerProviderReasoningMenu(state)
        end
        local btns = {
            { { text = _("Global (use setting)"), callback = function() setAndClose(nil) end } },
        }
        for _idx, effort in ipairs(effort_options) do
            local label = effort:sub(1,1):upper() .. effort:sub(2) .. _(" effort")
            table.insert(btns, { { text = label, callback = function()
                setAndClose({ effort = effort })
            end } })
        end
        table.insert(btns, { { text = _("Cancel"), callback = function()
            UIManager:close(self.effort_dialog)
            self:showPerProviderReasoningMenu(state)
        end } })
        self.effort_dialog = ButtonDialog:new{
            title = title,
            buttons = btns,
            tap_close_callback = function() self:showPerProviderReasoningMenu(state) end,
        }
        UIManager:show(self.effort_dialog)
    end

    local rd = ModelConstraints.reasoning_defaults

    local buttons = {
        {
            {
                text = _("Anthropic: ") .. getStatusText("anthropic"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    self:showAnthropicReasoningConfig(state)
                end,
            },
        },
        {
            {
                text = _("OpenAI: ") .. getStatusText("openai"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    self:showOpenAIReasoningConfig(state)
                end,
            },
        },
        {
            {
                text = _("Gemini: ") .. getStatusText("gemini"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    self:showGeminiReasoningConfig(state)
                end,
            },
        },
        {
            {
                text = _("DeepSeek: ") .. getStatusText("deepseek"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    showBinaryConfig("deepseek", _("DeepSeek Thinking"))
                end,
            },
            {
                text = _("Z.AI: ") .. getStatusText("zai"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    showBinaryConfig("zai", _("Z.AI Thinking"))
                end,
            },
        },
        {
            {
                text = _("OpenRouter: ") .. getStatusText("openrouter"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    showEffortConfig("openrouter", _("OpenRouter Reasoning"), rd.openrouter.effort_options)
                end,
            },
            {
                text = _("Requesty: ") .. getStatusText("requesty"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    showEffortConfig("requesty", _("Requesty Reasoning"), rd.requesty.effort_options)
                end,
            },
            {
                text = _("SambaNova: ") .. getStatusText("sambanova"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    showBinaryConfig("sambanova", _("SambaNova Thinking"))
                end,
            },
        },
        -- Always-on providers: effort level only (no OFF option)
        {
            {
                text = _("xAI: ") .. getStatusText("xai"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    showAlwaysOnEffortConfig("xai", _("xAI Reasoning Effort"), rd.xai.effort_options)
                end,
            },
            {
                text = _("Perplexity: ") .. getStatusText("perplexity"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    showAlwaysOnEffortConfig("perplexity", _("Perplexity Reasoning Effort"), rd.perplexity.effort_options)
                end,
            },
        },
        {
            {
                text = _("Groq: ") .. getStatusText("groq"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    showAlwaysOnEffortConfig("groq", _("Groq Reasoning Effort"), rd.groq.effort_options)
                end,
            },
            {
                text = _("Together: ") .. getStatusText("together"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    showAlwaysOnEffortConfig("together", _("Together Reasoning Effort"), rd.together.effort_options)
                end,
            },
        },
        {
            {
                text = _("Fireworks: ") .. getStatusText("fireworks"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    showAlwaysOnEffortConfig("fireworks", _("Fireworks Reasoning Effort"), rd.fireworks.effort_options)
                end,
            },
            {
                text = _("A2Agent: ") .. getStatusText("a2agent"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    showEffortConfig("a2agent", _("A2Agent Reasoning"), rd.a2agent.effort_options)
                end,
            },
        },
        {
            {
                text = _("OpenCode Zen: ") .. getStatusText("opencode"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    showEffortConfig("opencode", _("OpenCode Zen Reasoning"), rd.opencode.effort_options)
                end,
            },
            {
                text = _("OpenCode Go: ") .. getStatusText("opencode_go"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    showEffortConfig("opencode_go", _("OpenCode Go Reasoning"), rd.opencode_go.effort_options)
                end,
            },
        },
        {
            {
                text = _("NanoGPT: ") .. getStatusText("nanogpt"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    showEffortConfig("nanogpt", _("NanoGPT Reasoning"), rd.nanogpt.effort_options)
                end,
            },
        },
        {
            {
                text = _("Done"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    refreshParent()
                end,
            },
        },
    }

    self.per_provider_dialog = ButtonDialog:new{
        title = _("Per-Provider Reasoning"),
        info_text = _("Configure reasoning per provider.\nToggleable providers: Global/OFF/ON.\nAlways-on providers: effort level only (cannot be turned off)."),
        buttons = buttons,
        -- A tap outside is Done: the screen below shows the new values (B360)
        tap_close_callback = function() refreshParent() end,
    }

    UIManager:show(self.per_provider_dialog)
end

-- Anthropic reasoning config
function PromptsManager:showAnthropicReasoningConfig(state)
    local buttons = {
        {
            {
                text = _("Global (use setting)"),
                callback = function()
                    state.reasoning_config.anthropic = nil
                    UIManager:close(self.anthropic_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
        {
            {
                text = _("OFF"),
                callback = function()
                    state.reasoning_config.anthropic = false
                    UIManager:close(self.anthropic_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
        {
            {
                text = _("Adaptive (set effort)..."),
                callback = function()
                    UIManager:close(self.anthropic_dialog)
                    self:showAnthropicEffortSelector(state)
                end,
            },
        },
        {
            {
                text = _("Extended (set budget)..."),
                callback = function()
                    UIManager:close(self.anthropic_dialog)
                    self:showAnthropicBudgetSelector(state)
                end,
            },
        },
        {
            {
                text = _("Cancel"),
                callback = function()
                    UIManager:close(self.anthropic_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
    }

    self.anthropic_dialog = ButtonDialog:new{
        title = _("Anthropic Reasoning"),
        info_text = _("Adaptive thinking (4.6): Claude decides when to think.\nExtended thinking (4.5): Manual budget mode.\n\nBoth can coexist: effort for 4.6, budget for 4.5 models."),
        buttons = buttons,
        tap_close_callback = function() self:showPerProviderReasoningMenu(state) end,
    }

    UIManager:show(self.anthropic_dialog)
end

-- Anthropic budget selector
function PromptsManager:showAnthropicBudgetSelector(state)
    local SpinWidget = require("ui/widget/spinwidget")
    local defaults = ModelConstraints.reasoning_defaults.anthropic

    local current = state.reasoning_config.anthropic
    local current_budget = (type(current) == "table" and current.budget) or defaults.budget

    local spin_widget = SpinWidget:new{
        title_text = _("Thinking Budget"),
        info_text = T(_("Token budget for extended thinking.\nHigher = more complex reasoning.\nRange: %1 - %2"),
            defaults.budget_min, defaults.budget_max),
        value = current_budget,
        value_min = defaults.budget_min,
        value_max = defaults.budget_max,
        value_step = defaults.budget_step,
        default_value = defaults.budget,
        ok_always_enabled = true,
        callback = function(spin)
            -- Preserve existing effort if set
            local existing = state.reasoning_config.anthropic
            local new_config = { budget = spin.value }
            if type(existing) == "table" and existing.effort then
                new_config.effort = existing.effort
            end
            state.reasoning_config.anthropic = new_config
        end,
        -- Every way out (Set, Cancel, a tap outside) returns to the menu:
        -- SpinWidget runs close_callback on each close, after the button's
        -- callback (B360; Cancel used to leave the reader with no menu)
        close_callback = function() self:showPerProviderReasoningMenu(state) end,
    }

    UIManager:show(spin_widget)
end

-- Anthropic effort selector (adaptive thinking 4.6)
function PromptsManager:showAnthropicEffortSelector(state)
    local defaults = ModelConstraints.reasoning_defaults.anthropic_adaptive

    local current = state.reasoning_config.anthropic
    local current_effort = (type(current) == "table" and current.effort) or defaults.effort

    local buttons = {
        {
            {
                text = _("Global (use setting)"),
                callback = function()
                    -- Remove effort from config, preserve budget if set
                    local existing = state.reasoning_config.anthropic
                    if type(existing) == "table" and existing.budget then
                        existing.effort = nil
                        -- If only budget remains, keep it
                    else
                        state.reasoning_config.anthropic = nil
                    end
                    UIManager:close(self.anthropic_effort_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
    }

    -- Build effort option buttons
    -- Use opus options (includes "max") — the handler validates model support
    for _idx, effort in ipairs(defaults.effort_options_opus) do
        local label = effort:sub(1,1):upper() .. effort:sub(2)
        if effort == defaults.effort then
            label = label .. _(" (default)")
        elseif effort == "max" or effort == "xhigh" then
            label = label .. _(" (top-tier models only)")
        end
        local is_current = (effort == current_effort)
        if is_current then
            label = label .. " *"
        end
        table.insert(buttons, {
            {
                text = label,
                callback = function()
                    -- Preserve existing budget if set
                    local existing = state.reasoning_config.anthropic
                    local new_config = { effort = effort }
                    if type(existing) == "table" and existing.budget then
                        new_config.budget = existing.budget
                    end
                    state.reasoning_config.anthropic = new_config
                    UIManager:close(self.anthropic_effort_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        })
    end

    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.anthropic_effort_dialog)
                self:showPerProviderReasoningMenu(state)
            end,
        },
    })

    self.anthropic_effort_dialog = ButtonDialog:new{
        title = _("Adaptive Thinking Effort"),
        info_text = _("For Claude models with adaptive thinking. Claude decides when and how much to think.\n\nLow = may skip thinking\nMedium = balanced\nHigh = almost always thinks\nXHigh / Max = deepest thinking (top-tier models only)"),
        buttons = buttons,
        tap_close_callback = function() self:showPerProviderReasoningMenu(state) end,
    }

    UIManager:show(self.anthropic_effort_dialog)
end

-- OpenAI reasoning config
function PromptsManager:showOpenAIReasoningConfig(state)
    local buttons = {
        {
            {
                text = _("Global (use setting)"),
                callback = function()
                    state.reasoning_config.openai = nil
                    UIManager:close(self.openai_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
        {
            {
                text = _("OFF"),
                callback = function()
                    state.reasoning_config.openai = false
                    UIManager:close(self.openai_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
        {
            {
                text = _("Low effort"),
                callback = function()
                    state.reasoning_config.openai = { effort = "low" }
                    UIManager:close(self.openai_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
        {
            {
                text = _("Medium effort"),
                callback = function()
                    state.reasoning_config.openai = { effort = "medium" }
                    UIManager:close(self.openai_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
        {
            {
                text = _("High effort"),
                callback = function()
                    state.reasoning_config.openai = { effort = "high" }
                    UIManager:close(self.openai_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
        {
            {
                text = _("Extra High effort (5.2+)"),
                callback = function()
                    state.reasoning_config.openai = { effort = "xhigh" }
                    UIManager:close(self.openai_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
        {
            {
                text = _("Cancel"),
                callback = function()
                    UIManager:close(self.openai_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
    }

    self.openai_dialog = ButtonDialog:new{
        title = _("OpenAI Reasoning"),
        info_text = _("Reasoning effort for per-action override.\nGlobal toggle affects GPT-5.1+ only.\nOther models (o3, GPT-5) always reason at factory defaults."),
        buttons = buttons,
        tap_close_callback = function() self:showPerProviderReasoningMenu(state) end,
    }

    UIManager:show(self.openai_dialog)
end

-- Gemini reasoning config
function PromptsManager:showGeminiReasoningConfig(state)
    local function setAndClose(value)
        state.reasoning_config.gemini = value
        UIManager:close(self.gemini_dialog)
        self:showPerProviderReasoningMenu(state)
    end

    local buttons = {
        {
            { text = _("Global (use setting)"), callback = function() setAndClose(nil) end },
        },
        {
            { text = _("OFF (disable thinking)"), callback = function() setAndClose(false) end },
        },
        -- Gemini 3: thinking level
        {
            { text = _("Level: Low"), callback = function() setAndClose({ level = "low" }) end },
            { text = _("Level: Medium"), callback = function() setAndClose({ level = "medium" }) end },
        },
        {
            { text = _("Level: High"), callback = function() setAndClose({ level = "high" }) end },
        },
        -- Gemini 2.5: thinking budget
        {
            { text = _("Budget: Dynamic"), callback = function() setAndClose({ budget = "dynamic" }) end },
            { text = _("Budget: Low"), callback = function() setAndClose({ budget = "low" }) end },
        },
        {
            { text = _("Budget: Medium"), callback = function() setAndClose({ budget = "medium" }) end },
            { text = _("Budget: High"), callback = function() setAndClose({ budget = "high" }) end },
        },
        {
            { text = _("Budget: Max"), callback = function() setAndClose({ budget = "max" }) end },
        },
        {
            { text = _("Cancel"), callback = function()
                UIManager:close(self.gemini_dialog)
                self:showPerProviderReasoningMenu(state)
            end },
        },
    }

    self.gemini_dialog = ButtonDialog:new{
        title = _("Gemini Thinking"),
        info_text = _("Level options: Gemini 3 models (thinkingLevel).\nBudget options: Gemini 2.5 models (thinkingBudget).\nOFF disables thinking for both."),
        buttons = buttons,
        tap_close_callback = function() self:showPerProviderReasoningMenu(state) end,
    }

    UIManager:show(self.gemini_dialog)
end

-- Legacy: Thinking budget selector (for backward compatibility)
function PromptsManager:showThinkingBudgetSelector(state)
    local SpinWidget = require("ui/widget/spinwidget")
    local defaults = ModelConstraints.reasoning_defaults.anthropic

    local current_budget = state.thinking_budget or defaults.budget

    local spin_widget = SpinWidget:new{
        title_text = _("Thinking Budget"),
        info_text = T(_("Token budget for reasoning (Anthropic).\nHigher = more complex reasoning.\nRange: %1 - %2"),
            defaults.budget_min, defaults.budget_max),
        value = current_budget,
        value_min = defaults.budget_min,
        value_max = defaults.budget_max,
        value_step = defaults.budget_step,
        default_value = defaults.budget,
        ok_always_enabled = true,
        callback = function(spin)
            -- Convert to new format
            state.reasoning_config = {
                anthropic = { budget = spin.value },
            }
            UIManager:close(self.step3_dialog)
            self:showStep3_Settings(state)
        end,
    }

    UIManager:show(spin_widget)
end

-- The action's tier hint resolved within the pinned provider (maintainer
-- 2026-08-09) — mirrors the bake's provider-pinned tier branch in
-- buildUnifiedRequestConfig (ladder only, kill switch respected). This variant
-- ignores any currently picked model: it answers "what would run on Provider
-- default", which the model selectors' preview row needs.
function PromptsManager:pinnedTierModelForPick(state)
    local tier = state.model_tier
    if not state.provider or not tier or tier == "none" then return nil end
    local f = self.plugin and self.plugin.settings
        and self.plugin.settings:readSetting("features") or {}
    if f.use_action_tiers == false then return nil end
    return require("koassistant.request.model_lists").resolveTierModel(state.provider, tier)
end

-- Effective model for the CURRENT state: nil when a concrete model is pinned
-- (the pin wins; no tier applies) — drives the "Auto: <model>" displays.
function PromptsManager:pinnedTierModelFor(state)
    if state.model then return nil end
    return self:pinnedTierModelForPick(state)
end

-- Visual sibling for the UNPINNED shape (maintainer 2026-08-14): no
-- provider/model pin but a live tier hint — the Model display must not read
-- bare "Global" when the hint will re-pick the model at dispatch. The model
-- resolves against whatever provider is ACTIVE then, so this answers "is the
-- hint live", not "which model" (kill switch respected, like the pinned mirror).
function PromptsManager:globalTierHintLive(state)
    if state.provider or state.model then return nil end
    local tier = state.model_tier
    if not tier or tier == "none" then return nil end
    local f = self.plugin and self.plugin.settings
        and self.plugin.settings:readSetting("features") or {}
    if f.use_action_tiers == false then return nil end
    return tier
end

--- The Model row's words for an action, in the three editors and in Action
--- Details: the pinned model; the tier's model inside a pinned provider
--- ("Auto: …"); "Provider default"; a live tier hint with no pin ("Global
--- (tier: Fast)"); or "Global". One copy, so that no screen reads bare
--- "Global" for an action the tier moves to another model (B915).
--- @param state table an editor's state, or an action as a list holds it
function PromptsManager:modelDisplayText(state)
    local pinned_tier_model = self:pinnedTierModelFor(state)
    return state.model
        or (pinned_tier_model and T(_("Auto: %1"), pinned_tier_model))
        or (state.provider and _("Provider default"))
        or (self:globalTierHintLive(state)
            and T(_("Global (tier: %1)"), self:getModelTierDisplayText(state)))
        or _("Global")
end

-- Provider selector dialog
function PromptsManager:showProviderSelector(state, show_all)
    local ModelLists = require("koassistant.request.model_lists")

    local providers = ModelLists.getAllProviders()

    local buttons = {
        -- Use global option
        {
            {
                text = _("Global (use setting)"),
                callback = function()
                    state.provider = nil
                    state.model = nil  -- Clear model when clearing provider
                    UIManager:close(self.provider_dialog)
                    UIManager:close(self.step3_dialog)
                    self:showStep3_Settings(state)
                end,
            },
        },
    }

    -- Add provider options. Key-filtering (controls parity): show configured
    -- providers (+ the current override, marked); "Show all" reveals the rest.
    -- Disarmed while no real key exists. Display-only — never touches the override.
    local has_real_key = self.plugin:hasAnyRealApiKey()
    local hidden_count = 0
    for _idx,provider in ipairs(providers) do
        local configured = not has_real_key or self.plugin:isProviderConfigured(provider)
        if configured or show_all or state.provider == provider then
            local prefix = (state.provider == provider) and "● " or "○ "
            local model_count = ModelLists[provider] and #ModelLists[provider] or 0
            local display = self.plugin:getProviderDisplayName(provider)
            local label = prefix .. display .. " (" .. model_count .. " models)"
            if not configured then
                label = T(_("%1 (no key)"), label)
            end
            table.insert(buttons, {
                {
                    text = label,
                    callback = function()
                        state.provider = provider
                        -- Provider-only pin (maintainer 2026-08-09): the model
                        -- stays unpinned — the request follows this provider's
                        -- configured/default model as it changes, instead of
                        -- freezing today's array head. Pick a specific model
                        -- via the Model row if wanted.
                        state.model = nil
                        UIManager:close(self.provider_dialog)
                        UIManager:close(self.step3_dialog)
                        self:showStep3_Settings(state)
                    end,
                },
            })
        else
            hidden_count = hidden_count + 1
        end
    end
    if hidden_count > 0 then
        table.insert(buttons, {
            {
                text = T(_("Show all providers (%1 more)…"), hidden_count),
                callback = function()
                    UIManager:close(self.provider_dialog)
                    self:showProviderSelector(state, true)
                end,
            },
        })
    end

    -- Cancel button
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.provider_dialog)
            end,
        },
    })

    self.provider_dialog = ButtonDialog:new{
        title = _("Select Provider"),
        buttons = buttons,
    }

    UIManager:show(self.provider_dialog)
end

-- Model selector dialog
function PromptsManager:showModelSelector(state)
    local ModelLists = require("koassistant.request.model_lists")

    local models = ModelLists[state.provider] or {}

    local buttons = {}

    -- Provider default (no model pin): the action follows the pinned provider's
    -- configured/default model, instead of freezing one id
    table.insert(buttons, {
        {
            text = ((state.model == nil) and "● " or "○ ")
                .. (self:pinnedTierModelForPick(state)
                    and T(_("Provider default (tier: %1)"), self:pinnedTierModelForPick(state))
                    or _("Provider default")),
            callback = function()
                state.model = nil
                UIManager:close(self.model_dialog)
                UIManager:close(self.step3_dialog)
                self:showStep3_Settings(state)
            end,
        },
    })

    -- Add model options (♥ = favorite; a long-press adds or removes it, B345)
    local RunOptions = require("koassistant.request.run_options")
    local fav_features = self.plugin and self.plugin.settings:readSetting("features") or {}
    for _idx,model in ipairs(models) do
        local prefix = (state.model == model) and "● " or "○ "
        table.insert(buttons, {
            {
                text = prefix .. RunOptions.favoriteMark(fav_features, state.provider, model) .. model,
                callback = function()
                    state.model = model
                    UIManager:close(self.model_dialog)
                    UIManager:close(self.step3_dialog)
                    self:showStep3_Settings(state)
                end,
                hold_callback = self.plugin and function()
                    UIManager:close(self.model_dialog)
                    RunOptions.toggleFavorite(self.plugin, state.provider, model)
                    self:showModelSelector(state)
                end or nil,
            },
        })
    end

    -- Custom model option
    table.insert(buttons, {
        {
            text = _("Custom model..."),
            callback = function()
                UIManager:close(self.model_dialog)
                self:showCustomModelInput(state)
            end,
        },
    })

    -- Cancel button
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.model_dialog)
            end,
        },
    })

    self.model_dialog = ButtonDialog:new{
        title = _("Select Model for ") .. state.provider,
        buttons = buttons,
    }

    UIManager:show(self.model_dialog)
end

-- Custom model input dialog
function PromptsManager:showCustomModelInput(state)
    local dialog
    dialog = InputDialog:new{
        title = _("Custom Model"),
        input = state.model or "",
        input_hint = _("Enter model ID"),
        description = _("Enter the exact model ID for ") .. state.provider,
        buttons = {
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(dialog)
                        UIManager:close(self.step3_dialog)
                        self:showStep3_Settings(state)
                    end,
                },
                {
                    text = _("OK"),
                    callback = function()
                        local model = dialog:getInputText()
                        if model and model ~= "" then
                            state.model = model
                        end
                        UIManager:close(dialog)
                        UIManager:close(self.step3_dialog)
                        self:showStep3_Settings(state)
                    end,
                },
            },
        },
    }

    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Built-in action settings editor
-- Shows a combined dialog with behavior + advanced settings
function PromptsManager:showBuiltinSettingsEditor(prompt)
    -- Get base action values (from Actions.lua, without overrides)
    -- Actions is already required at file top
    local base_action = Actions.getById(prompt.id)
    local base_skip_lang = base_action and base_action.skip_language_instruction or false
    local base_skip_domain = base_action and base_action.skip_domain or false
    local base_domain = base_action and base_action.domain or nil
    local base_include_book_context = base_action and base_action.include_book_context or false

    -- Get base action extraction flags for comparison
    local base_use_book_text = base_action and base_action.use_book_text or false
    local base_use_highlights = base_action and base_action.use_highlights or false
    local base_use_annotations = base_action and base_action.use_annotations or false
    local base_use_reading_progress = base_action and base_action.use_reading_progress or false
    local base_use_reading_stats = base_action and base_action.use_reading_stats or false
    local base_use_advanced_stats = base_action and base_action.use_advanced_stats or false
    local base_use_library = base_action and base_action.use_library or false
    local base_use_notebook = base_action and base_action.use_notebook or false

    -- Get base view mode flags for comparison
    local base_translate_view = base_action and base_action.translate_view or false
    local base_compact_view = base_action and base_action.compact_view or false
    local base_dictionary_view = base_action and base_action.dictionary_view or false
    local base_minimal_buttons = base_action and base_action.minimal_buttons or false

    -- Get base web search setting (tri-state: nil/true/false)
    local base_enable_web_search = base_action and base_action.enable_web_search

    -- Initialize state from current prompt values
    local state = {
        prompt = prompt,  -- Reference to the original prompt
        behavior_variant = prompt.behavior_variant,
        behavior_override = prompt.behavior_override or "",
        temperature = actionTemperature(prompt),
        skip_language_instruction = prompt.skip_language_instruction or false,
        skip_language_instruction_base = base_skip_lang,  -- Track base for comparison on save
        skip_domain = prompt.skip_domain or false,
        skip_domain_base = base_skip_domain,  -- Track base for comparison on save
        -- Background gate (tri-state: nil/true/false — nil = follow domain)
        skip_background = prompt.skip_background,
        skip_background_base = base_action and base_action.skip_background,
        domain = prompt.domain,  -- nil = global
        domain_base = base_domain,  -- Track base for comparison on save
        include_book_context = prompt.include_book_context or false,
        include_book_context_base = base_include_book_context,
        accept_quick_answer = prompt.accept_quick_answer == true,
        accept_quick_answer_base = base_action and base_action.accept_quick_answer == true or false,
        -- Skip the source popup (B974): a passage's action that has it
        has_source_popup = (base_action and base_action.source_selection == true
            and self:contextIncludesHighlight(prompt.context)) or false,
        skip_source_popup = prompt.skip_source_popup == true,
        skip_source_popup_base = base_action and base_action.skip_source_popup == true or false,
        -- New format: reasoning_config
        reasoning_config = prompt.reasoning_config,
        -- Legacy format (backward compatibility)
        extended_thinking = prompt.extended_thinking,
        thinking_budget = prompt.thinking_budget,
        provider = prompt.provider,
        model = prompt.model,
        -- Model tier hint (item 18e; nil = none / "fastest" / tier name)
        model_tier = prompt.model_tier,
        model_tier_base = base_action and base_action.model_tier,
        -- Context extraction flags
        use_book_text = prompt.use_book_text or false,
        use_book_text_base = base_use_book_text,
        use_highlights = prompt.use_highlights or false,
        use_highlights_base = base_use_highlights,
        use_annotations = prompt.use_annotations or false,
        use_annotations_base = base_use_annotations,
        use_reading_progress = prompt.use_reading_progress or false,
        use_reading_progress_base = base_use_reading_progress,
        use_reading_stats = prompt.use_reading_stats or false,
        use_reading_stats_base = base_use_reading_stats,
        use_advanced_stats = prompt.use_advanced_stats or false,
        use_advanced_stats_base = base_use_advanced_stats,
        use_library = prompt.use_library or false,
        use_library_base = base_use_library,
        use_notebook = prompt.use_notebook or false,
        use_notebook_base = base_use_notebook,
        -- View mode flags
        translate_view = prompt.translate_view or false,
        translate_view_base = base_translate_view,
        compact_view = prompt.compact_view or false,
        compact_view_base = base_compact_view,
        dictionary_view = prompt.dictionary_view or false,
        dictionary_view_base = base_dictionary_view,
        minimal_buttons = prompt.minimal_buttons or false,
        minimal_buttons_base = base_minimal_buttons,
        -- Web search (tri-state: nil/true/false)
        enable_web_search = prompt.enable_web_search,
        enable_web_search_base = base_enable_web_search,
    }

    self:showBuiltinSettingsDialog(state)
end

-- The actual dialog for builtin settings
function PromptsManager:showBuiltinSettingsDialog(state)
    local prompt = state.prompt

    -- Behavior display
    local behavior_display
    if state.behavior_override and state.behavior_override ~= "" then
        behavior_display = _("Custom")
    elseif state.behavior_variant == "none" then
        behavior_display = _("None")
    elseif state.behavior_variant then
        -- Look up the behavior name from built-ins
        local behavior = SystemPrompts.getBehaviorById(state.behavior_variant,
            (self.plugin.settings:readSetting("features") or {}).custom_behaviors)
        if behavior then
            behavior_display = behavior.name
        else
            behavior_display = state.behavior_variant  -- Fallback to ID
        end
    else
        behavior_display = _("Global")
    end

    -- Temperature display
    local temp_display = state.temperature and string.format("%.1f", state.temperature) or _("Global")

    -- Reasoning display (handles both legacy and new format)
    local thinking_display = self:getStateReasoningDisplayText(state)

    -- Provider/model display
    local provider_display = state.provider or _("Global")
    local model_display = self:modelDisplayText(state)

    local buttons = {}

    -- Collect all items, then lay out 2 per row
    -- Selectors first, then checkboxes
    local items = {}

    -- Domain display
    local custom_domains = (self.plugin.settings:readSetting("features") or {}).custom_domains or {}
    local domain_display = getDomainDisplayText(state, custom_domains)

    -- Row 1: Provider | Model
    table.insert(items, {
        text = _("Provider: ") .. provider_display,
        callback = function()
            self:showBuiltinProviderSelector(state)
        end,
    })

    table.insert(items, {
        text = _("Model: ") .. model_display,
        callback = function()
            if not state.provider then
                UIManager:show(InfoMessage:new{
                    text = _("Please select a provider first"),
                })
                return
            end
            self:showBuiltinModelSelector(state)
        end,
    })

    -- Row 2: Behavior | Domain
    table.insert(items, {
        text = _("Behavior: ") .. behavior_display,
        callback = function()
            UIManager:close(self.builtin_settings_dialog)
            self:showBuiltinBehaviorSelector(state)
        end,
    })

    table.insert(items, {
        text = _("Domain: ") .. domain_display,
        callback = function()
            UIManager:close(self.builtin_settings_dialog)
            self:showDomainSelector(state, function()
                self:showBuiltinSettingsDialog(state)
            end)
        end,
    })

    -- Row 3: Temperature | Reasoning
    table.insert(items, {
        text = _("Temp: ") .. temp_display,
        callback = function()
            self:showBuiltinTemperatureSelector(state)
        end,
    })

    table.insert(items, {
        text = _("Reasoning: ") .. thinking_display,
        callback = function()
            self:showThinkingSelector(state)  -- Use shared dialog
        end,
    })

    -- Row 4: Tier | Web
    table.insert(items, {
        text = _("Tier: ") .. self:getModelTierDisplayText(state),
        callback = function()
            self:showModelTierSelector(state, function()
                UIManager:close(self.builtin_settings_dialog)
                self:showBuiltinSettingsDialog(state)
            end)
        end,
    })

    local web_display = state.enable_web_search == true and _("Always")
        or state.enable_web_search == false and _("Never")
        or _("Global")
    table.insert(items, {
        text = _("Web: ") .. web_display,
        callback = function()
            self:showWebSearchSelector(state, function()
                UIManager:close(self.builtin_settings_dialog)
                self:showBuiltinSettingsDialog(state)
            end)
        end,
    })

    table.insert(items, {
        text = _("Background: ") .. self:getBackgroundDisplayText(state),
        callback = function()
            self:showBackgroundSelector(state, function()
                UIManager:close(self.builtin_settings_dialog)
                self:showBuiltinSettingsDialog(state)
            end)
        end,
    })

    if self:contextIncludesHighlight(prompt.context) then
        table.insert(items, {
            text = _("View: ") .. self:getViewModeDisplayText(state),
            callback = function()
                self:showViewModeSelector(state, function()
                    UIManager:close(self.builtin_settings_dialog)
                    self:showBuiltinSettingsDialog(state)
                end)
            end,
        })
    end

    -- Checkboxes
    table.insert(items, {
        text = (state.skip_language_instruction and "☑ " or "☐ ") .. _("Skip language"),
        callback = function()
            state.skip_language_instruction = not state.skip_language_instruction
            UIManager:close(self.builtin_settings_dialog)
            self:showBuiltinSettingsDialog(state)
        end,
    })

    if self:contextIncludesHighlight(prompt.context) then
        table.insert(items, {
            text = (state.include_book_context and "☑ " or "☐ ") .. _("Include book info"),
            callback = function()
                state.include_book_context = not state.include_book_context
                UIManager:close(self.builtin_settings_dialog)
                self:showBuiltinSettingsDialog(state)
            end,
        })
    end

    -- Takes the Quick preset (R6, 2026-10-20): the ⚡ chip, an action's Quick
    -- answer and the Quick default reach only the actions with this on. Never
    -- an action that saves a result: a short answer would break what it saves.
    if require("koassistant.request.run_options").isModelOnly(prompt) then
        table.insert(items, { text = _("Takes the Quick preset: never (it saves a result)"), enabled = false })
    else
        table.insert(items, {
            text = (state.accept_quick_answer and "☑ " or "☐ ") .. _("Takes the Quick preset"),
            callback = function()
                state.accept_quick_answer = not state.accept_quick_answer
                UIManager:close(self.builtin_settings_dialog)
                self:showBuiltinSettingsDialog(state)
            end,
        })
    end

    -- Skip the source popup (B974): the scope and source popup opens wherever
    -- a passage's action is tapped; with this on a tap runs at once, with what
    -- the popup would have opened with (Dialogs.defaultSource). Off as shipped.
    -- (The label is short on purpose: a row here is half the dialog's width.)
    if state.has_source_popup then
        table.insert(items, {
            text = (state.skip_source_popup and "☑ " or "☐ ") .. _("Skip the source popup"),
            callback = function()
                state.skip_source_popup = not state.skip_source_popup
                if state.skip_source_popup then
                    UIManager:show(InfoMessage:new{
                        text = _("A tap on this action will run at once, wherever you tap it, with what the popup would pre-select: Search the text where the model can search, otherwise Send the text (up to your reading position while spoiler protection is on)."),
                    })
                end
                UIManager:close(self.builtin_settings_dialog)
                self:showBuiltinSettingsDialog(state)
            end,
        })
    end

    if self:canUseTextExtraction(prompt) then
        table.insert(items, {
            text = (state.use_book_text and "☑ " or "☐ ") .. _("Allow text extraction"),
            callback = function()
                state.use_book_text = not state.use_book_text
                if state.use_book_text then
                    local features = self.plugin.settings:readSetting("features") or {}
                    if require("koassistant.request.privacy_gates").summary({ features = features }).book_text.state == "never" then
                        UIManager:show(InfoMessage:new{
                            text = _("Text extraction enabled. Note: book text is set to Never for all books (Settings → Privacy & Data → Text Extraction), so this action is refused until that changes."),
                            timeout = 4,
                        })
                    else
                        UIManager:show(Notification:new{
                            text = _("Text extraction enabled for this action."),
                            timeout = 2,
                        })
                    end
                end
                UIManager:close(self.builtin_settings_dialog)
                self:showBuiltinSettingsDialog(state)
            end,
        })
    end

    if prompt.context and self:canUsePerBookData(prompt.context) then
        local hl_locked = state.use_annotations == true
        local hl_checkbox = hl_locked and "☑ " or (state.use_highlights and "☑ " or "☐ ")
        local hl_suffix = hl_locked and " ←" or ""
        table.insert(items, {
            text = hl_checkbox .. _("Allow highlight use") .. hl_suffix,
            callback = function()
                if hl_locked then
                    UIManager:show(InfoMessage:new{
                        text = _("Highlights are always on when annotations are enabled."),
                        timeout = 3,
                    })
                    return
                end
                state.use_highlights = not state.use_highlights
                if state.use_highlights then
                    local features = self.plugin.settings:readSetting("features") or {}
                    if require("koassistant.request.privacy_gates").summary({ features = features }).highlights.state == "never" then
                        UIManager:show(InfoMessage:new{
                            text = _("Highlight use enabled. Note: highlights are set to Never for all books (Settings → Privacy & Data), so none are sent until that changes."),
                            timeout = 4,
                        })
                    end
                end
                UIManager:close(self.builtin_settings_dialog)
                self:showBuiltinSettingsDialog(state)
            end,
        })
        table.insert(items, {
            text = (state.use_annotations and "☑ " or "☐ ") .. _("Allow annotation use (notes)"),
            callback = function()
                state.use_annotations = not state.use_annotations
                if state.use_annotations then
                    state.use_highlights = true
                    local features = self.plugin.settings:readSetting("features") or {}
                    if require("koassistant.request.privacy_gates").summary({ features = features }).annotations.state == "never" then
                        UIManager:show(InfoMessage:new{
                            text = _("Annotation use enabled. Note: annotation notes are set to Never for all books (Settings → Privacy & Data), so none are sent until that changes."),
                            timeout = 4,
                        })
                    end
                end
                UIManager:close(self.builtin_settings_dialog)
                self:showBuiltinSettingsDialog(state)
            end,
        })

        table.insert(items, {
            text = (state.use_notebook and "☑ " or "☐ ") .. _("Allow notebook use"),
            callback = function()
                state.use_notebook = not state.use_notebook
                if state.use_notebook then
                    local features = self.plugin.settings:readSetting("features") or {}
                    if require("koassistant.request.privacy_gates").summary({ features = features }).notebook.state == "never" then
                        UIManager:show(InfoMessage:new{
                            text = _("Notebook use enabled. Note: the notebook is set to Never for all books (Settings → Privacy & Data), so it is not sent until that changes."),
                            timeout = 4,
                        })
                    else
                        UIManager:show(Notification:new{
                            text = _("Notebook use enabled for this action."),
                            timeout = 2,
                        })
                    end
                end
                UIManager:close(self.builtin_settings_dialog)
                self:showBuiltinSettingsDialog(state)
            end,
        })
    end

    -- Library Scan and reading habits (library-level, not per-book): the
    -- habits are read from the library's books, so their box shows once
    -- Library Scan is ticked, and goes off with it
    if state.use_library_base then
        table.insert(items, {
            text = (state.use_library and "☑ " or "☐ ") .. _("Allow Library Scan"),
            callback = function()
                state.use_library = not state.use_library
                if state.use_library then
                    local features = self.plugin.settings:readSetting("features") or {}
                    if require("koassistant.request.privacy_gates").summary({ features = features }).book_list.state == "never" then
                        UIManager:show(InfoMessage:new{
                            text = _("Library Scan enabled for this action. Note: Library Scan is set to Never (Settings → Privacy & Data), so it is not sent until that changes."),
                            timeout = 4,
                        })
                    end
                else
                    state.use_advanced_stats = false
                end
                UIManager:close(self.builtin_settings_dialog)
                self:showBuiltinSettingsDialog(state)
            end,
        })
    end
    if state.use_library_base and state.use_library then
        table.insert(items, {
            text = (state.use_advanced_stats and "☑ " or "☐ ") .. _("Allow reading habits"),
            callback = function()
                state.use_advanced_stats = not state.use_advanced_stats
                if state.use_advanced_stats then
                    local features = self.plugin.settings:readSetting("features") or {}
                    if require("koassistant.request.privacy_gates").summary({ features = features }).habits.state == "never" then
                        UIManager:show(InfoMessage:new{
                            text = _("Reading habits enabled for this action. Note: reading habits are set to Never (Settings → Privacy & Data), so they are not sent until that changes."),
                            timeout = 4,
                        })
                    end
                end
                UIManager:close(self.builtin_settings_dialog)
                self:showBuiltinSettingsDialog(state)
            end,
        })
    end

    -- Add items in rows of 2
    for i = 1, #items, 2 do
        if items[i + 1] then
            table.insert(buttons, { items[i], items[i + 1] })
        else
            table.insert(buttons, { items[i] })
        end
    end

    -- Cancel / Help / Save row
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.builtin_settings_dialog)
            end,
        },
        {
            text = _("Help"),
            callback = function()
                UIManager:show(InfoMessage:new{
                    text = _([[These settings override the defaults for this built-in action.

Set to "Global" to use the default setting.

Tip: To edit the action prompt, use 'Duplicate' to create a custom copy.]]),
                })
            end,
        },
        {
            text = _("Save"),
            callback = function()
                UIManager:close(self.builtin_settings_dialog)
                self:saveBuiltinOverride(prompt, state)
                self:refreshMenu()
            end,
        },
    })

    self.builtin_settings_dialog = ButtonDialog:new{
        title = T(_("Edit Built-in: %1"), prompt.text),
        buttons = buttons,
    }

    UIManager:show(self.builtin_settings_dialog)
end

-- Behavior selector for builtin actions
function PromptsManager:showBuiltinBehaviorSelector(state)
    local custom_behaviors = (self.plugin.settings:readSetting("features") or {}).custom_behaviors
    -- Determine current selection
    local current_selection = "global"
    if state.behavior_override and state.behavior_override ~= "" then
        current_selection = "custom"
    elseif state.behavior_variant == "none" then
        current_selection = "none"
    elseif isBuiltinBehavior(state.behavior_variant, custom_behaviors) then
        current_selection = state.behavior_variant
    end

    -- Build behavior options dynamically (built-in + file + UI-created)
    local behavior_options = {
        { id = "global", text = _("Global (use setting)") },
    }

    -- Add all behaviors
    local builtin_options = getBuiltinBehaviorOptions(custom_behaviors)
    for _idx,opt in ipairs(builtin_options) do
        table.insert(behavior_options, { id = opt.id, text = opt.text .. " (" .. opt.desc .. ")" })
    end

    -- Add none and custom options
    table.insert(behavior_options, { id = "none", text = _("None (no behavior)") })
    table.insert(behavior_options, { id = "custom", text = _("Custom...") })

    local buttons = {}
    for _idx,option in ipairs(behavior_options) do
        local prefix = (current_selection == option.id) and "● " or "○ "
        table.insert(buttons, {
            {
                text = prefix .. option.text,
                callback = function()
                    UIManager:close(self.builtin_behavior_dialog)
                    if option.id == "custom" then
                        self:showBuiltinCustomBehaviorInput(state)
                    else
                        if option.id == "global" then
                            state.behavior_variant = nil
                            state.behavior_override = ""
                        elseif option.id == "none" then
                            state.behavior_variant = "none"
                            state.behavior_override = ""
                        else
                            state.behavior_variant = option.id
                            state.behavior_override = ""
                        end
                        self:showBuiltinSettingsDialog(state)
                    end
                end,
            },
        })
    end

    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.builtin_behavior_dialog)
                self:showBuiltinSettingsDialog(state)
            end,
        },
    })

    self.builtin_behavior_dialog = ButtonDialog:new{
        title = _("AI Behavior"),
        buttons = buttons,
        tap_close_callback = function() self:showBuiltinSettingsDialog(state) end,
    }

    UIManager:show(self.builtin_behavior_dialog)
end

-- Custom behavior input for builtin actions
function PromptsManager:showBuiltinCustomBehaviorInput(state)
    local dialog
    dialog = InputDialog:new{
        title = _("Custom Behavior"),
        input = state.behavior_override or "",
        input_hint = _("Describe how the AI should behave"),
        fullscreen = true,
        allow_newline = true,
        buttons = {
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(dialog)
                        self:showBuiltinBehaviorSelector(state)
                    end,
                },
                {
                    text = _("OK"),
                    callback = function()
                        local text = dialog:getInputText()
                        if text and text ~= "" then
                            state.behavior_override = text
                            state.behavior_variant = nil
                        end
                        UIManager:close(dialog)
                        self:showBuiltinSettingsDialog(state)
                    end,
                },
            },
        },
    }

    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Shared domain selector (used by builtin settings, custom quick settings, and wizard)
function PromptsManager:showDomainSelector(state, return_callback)
    local custom_domains = {}
    local features = self.plugin.settings:readSetting("features") or {}
    custom_domains = features.custom_domains or {}

    -- Determine current selection
    local current_selection = "global"
    if state.skip_domain then
        current_selection = "none"
    elseif state.domain then
        current_selection = state.domain
    end

    -- Build domain options
    local domain_options = {
        { id = "global", text = _("Global (use setting)") },
    }

    -- Add all available domains
    local sorted = DomainLoader.getSortedDomains(custom_domains)
    for _idx, domain in ipairs(sorted) do
        local tokens = domain.context and math.floor(#domain.context / 4) or 0
        table.insert(domain_options, {
            id = domain.id,
            text = (domain.display_name or domain.name) .. " (" .. T(_("~%1 tokens"), tokens) .. ")",
        })
    end

    -- Add none option
    table.insert(domain_options, { id = "none", text = _("None (no domain)") })

    local buttons = {}
    for _idx, option in ipairs(domain_options) do
        local prefix = (current_selection == option.id) and "● " or "○ "
        table.insert(buttons, {
            {
                text = prefix .. option.text,
                callback = function()
                    UIManager:close(self.domain_selector_dialog)
                    if option.id == "global" then
                        state.domain = nil
                        state.skip_domain = nil
                    elseif option.id == "none" then
                        state.domain = nil
                        state.skip_domain = true
                    else
                        state.domain = option.id
                        state.skip_domain = nil
                    end
                    if return_callback then return_callback() end
                end,
            },
        })
    end

    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.domain_selector_dialog)
                if return_callback then return_callback() end
            end,
        },
    })

    self.domain_selector_dialog = ButtonDialog:new{
        title = _("Domain"),
        buttons = buttons,
        tap_close_callback = function()
            if return_callback then return_callback() end
        end,
    }

    UIManager:show(self.domain_selector_dialog)
end

-- Temperature selector for builtin actions
function PromptsManager:showBuiltinTemperatureSelector(state)
    local SpinWidget = require("ui/widget/spinwidget")

    local current_temp = state.temperature or 0.7

    local value_table = {}
    for i = 0, 20 do
        table.insert(value_table, i / 10)
    end

    local value_index = math.floor(current_temp * 10) + 1
    if value_index < 1 then value_index = 1 end
    if value_index > 21 then value_index = 21 end

    local spin_widget = SpinWidget:new{
        title_text = _("Temperature"),
        info_text = _("Range: 0.0-2.0 (Anthropic max 1.0)\nLower = focused\nHigher = creative"),
        value_table = value_table,
        value_index = value_index,
        default_value = 8,
        extra_text = _("Global"),
        extra_callback = function()
            state.temperature = nil
            UIManager:close(self.builtin_settings_dialog)
            self:showBuiltinSettingsDialog(state)
        end,
        callback = function(spin)
            state.temperature = spin.value
            UIManager:close(self.builtin_settings_dialog)
            self:showBuiltinSettingsDialog(state)
        end,
    }

    UIManager:show(spin_widget)
end

-- Provider selector for builtin actions
function PromptsManager:showBuiltinProviderSelector(state, show_all)
    local ModelLists = require("koassistant.request.model_lists")

    local providers = ModelLists.getAllProviders()

    local buttons = {
        {
            {
                text = _("Global (use setting)"),
                callback = function()
                    state.provider = nil
                    state.model = nil
                    UIManager:close(self.builtin_provider_dialog)
                    UIManager:close(self.builtin_settings_dialog)
                    self:showBuiltinSettingsDialog(state)
                end,
            },
        },
    }

    -- Key-filtering (controls parity): same rules as showProviderSelector
    local has_real_key = self.plugin:hasAnyRealApiKey()
    local hidden_count = 0
    for _idx,provider in ipairs(providers) do
        local configured = not has_real_key or self.plugin:isProviderConfigured(provider)
        if configured or show_all or state.provider == provider then
            local prefix = (state.provider == provider) and "● " or "○ "
            local model_count = ModelLists[provider] and #ModelLists[provider] or 0
            local display = self.plugin:getProviderDisplayName(provider)
            local label = prefix .. display .. " (" .. model_count .. " models)"
            if not configured then
                label = T(_("%1 (no key)"), label)
            end
            table.insert(buttons, {
                {
                    text = label,
                    callback = function()
                        state.provider = provider
                        -- Provider-only pin (maintainer 2026-08-09): model stays
                        -- unpinned — defers to the provider's default, or its
                        -- tier pick when the action carries a model_tier hint
                        state.model = nil
                        UIManager:close(self.builtin_provider_dialog)
                        UIManager:close(self.builtin_settings_dialog)
                        self:showBuiltinSettingsDialog(state)
                    end,
                },
            })
        else
            hidden_count = hidden_count + 1
        end
    end
    if hidden_count > 0 then
        table.insert(buttons, {
            {
                text = T(_("Show all providers (%1 more)…"), hidden_count),
                callback = function()
                    UIManager:close(self.builtin_provider_dialog)
                    self:showBuiltinProviderSelector(state, true)
                end,
            },
        })
    end

    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.builtin_provider_dialog)
            end,
        },
    })

    self.builtin_provider_dialog = ButtonDialog:new{
        title = _("Select Provider"),
        buttons = buttons,
    }

    UIManager:show(self.builtin_provider_dialog)
end

-- Model selector for builtin actions
function PromptsManager:showBuiltinModelSelector(state)
    local ModelLists = require("koassistant.request.model_lists")

    local models = ModelLists[state.provider] or {}

    local buttons = {}

    -- Provider default (no model pin): defers to the provider's default, or its
    -- tier pick when the action carries a model_tier hint
    table.insert(buttons, {
        {
            text = ((state.model == nil) and "● " or "○ ")
                .. (self:pinnedTierModelForPick(state)
                    and T(_("Provider default (tier: %1)"), self:pinnedTierModelForPick(state))
                    or _("Provider default")),
            callback = function()
                state.model = nil
                UIManager:close(self.builtin_model_dialog)
                UIManager:close(self.builtin_settings_dialog)
                self:showBuiltinSettingsDialog(state)
            end,
        },
    })

    -- ♥ = favorite; a long-press adds or removes it (B345)
    local RunOptions = require("koassistant.request.run_options")
    local fav_features = self.plugin and self.plugin.settings:readSetting("features") or {}
    for _idx,model in ipairs(models) do
        local prefix = (state.model == model) and "● " or "○ "
        table.insert(buttons, {
            {
                text = prefix .. RunOptions.favoriteMark(fav_features, state.provider, model) .. model,
                callback = function()
                    state.model = model
                    UIManager:close(self.builtin_model_dialog)
                    UIManager:close(self.builtin_settings_dialog)
                    self:showBuiltinSettingsDialog(state)
                end,
                hold_callback = self.plugin and function()
                    UIManager:close(self.builtin_model_dialog)
                    RunOptions.toggleFavorite(self.plugin, state.provider, model)
                    self:showBuiltinModelSelector(state)
                end or nil,
            },
        })
    end

    table.insert(buttons, {
        {
            text = _("Custom model..."),
            callback = function()
                UIManager:close(self.builtin_model_dialog)
                self:showBuiltinCustomModelInput(state)
            end,
        },
    })

    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.builtin_model_dialog)
            end,
        },
    })

    self.builtin_model_dialog = ButtonDialog:new{
        title = _("Select Model for ") .. state.provider,
        buttons = buttons,
    }

    UIManager:show(self.builtin_model_dialog)
end

-- Custom model input for builtin actions
function PromptsManager:showBuiltinCustomModelInput(state)
    local dialog
    dialog = InputDialog:new{
        title = _("Custom Model"),
        input = state.model or "",
        input_hint = _("Enter model ID"),
        description = _("Enter the exact model ID for ") .. state.provider,
        buttons = {
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(dialog)
                        UIManager:close(self.builtin_settings_dialog)
                        self:showBuiltinSettingsDialog(state)
                    end,
                },
                {
                    text = _("OK"),
                    callback = function()
                        local model = dialog:getInputText()
                        if model and model ~= "" then
                            state.model = model
                        end
                        UIManager:close(dialog)
                        UIManager:close(self.builtin_settings_dialog)
                        self:showBuiltinSettingsDialog(state)
                    end,
                },
            },
        },
    }

    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Save builtin action override
function PromptsManager:saveBuiltinOverride(prompt, state)
    local all_overrides = self.plugin.settings:readSetting("builtin_action_overrides") or {}
    local key = prompt.context .. ":" .. prompt.id

    -- Build override object with only non-nil/non-global values
    local override = {}
    local has_any = false

    -- A value equal to the shipped one is no override (B575: an editor saved
    -- with nothing changed stored the shipped temperature, reasoning and
    -- behavior, the row showed the override mark and those values stopped
    -- following releases). The RAW built-in, not `prompt`, which already has
    -- the stored override applied.
    local base = Actions.getById(prompt.id) or {}
    if state.temperature and state.temperature ~= actionTemperature(base) then
        override.temperature = state.temperature
        has_any = true
    end
    -- New format: reasoning_config. A built-in may PIN reasoning; nil cannot be
    -- stored, so an explicit "Global (use setting)" over a pin rides the
    -- "global" sentinel or the pin would be unclearable.
    if state.reasoning_config then
        if not sameValue(state.reasoning_config, base.reasoning_config) then
            override.reasoning_config = state.reasoning_config
            has_any = true
        end
    elseif base.reasoning_config ~= nil then
        override.reasoning_config = "global"
        has_any = true
    end
    -- Legacy format (backward compatibility)
    if state.extended_thinking and state.extended_thinking ~= base.extended_thinking then
        override.extended_thinking = state.extended_thinking
        has_any = true
    end
    if state.thinking_budget and state.thinking_budget ~= base.thinking_budget then
        override.thinking_budget = state.thinking_budget
        has_any = true
    end
    if state.provider and state.provider ~= base.provider then
        override.provider = state.provider
        has_any = true
    end
    if state.model and state.model ~= base.model then
        override.model = state.model
        has_any = true
    end
    -- "Global (use setting)" over a built-in that ships a behavior of its own
    -- (Translate, the dictionary actions): the picker clears the variant to
    -- nil, and a nil written into a table is no entry, so the pick was dropped
    -- and the action kept its shipped behavior behind a row that read Global
    -- until the settings were opened again (B914). Stored as false, which both
    -- readers of the override take as "no behavior of its own" (skip_domain's
    -- false below is the same case). Never a word such as "global": a behavior
    -- file of the reader's may have that name. With a text of the reader's own
    -- nothing is needed: the text replaces the variant.
    if state.behavior_variant then
        if state.behavior_variant ~= base.behavior_variant then
            override.behavior_variant = state.behavior_variant
            has_any = true
        end
    elseif base.behavior_variant ~= nil
            and not (state.behavior_override and state.behavior_override ~= "") then
        override.behavior_variant = false
        has_any = true
    end
    if state.behavior_override and state.behavior_override ~= ""
            and state.behavior_override ~= base.behavior_override then
        override.behavior_override = state.behavior_override
        has_any = true
    end
    -- Save skip_language_instruction if it differs from the base action's default
    local base_skip_lang = state.skip_language_instruction_base or false
    if state.skip_language_instruction ~= base_skip_lang then
        override.skip_language_instruction = state.skip_language_instruction
        has_any = true
    end
    -- Save skip_domain if it differs from the base action's default. The Domain
    -- picker clears it to nil for "Global" and for a named domain, and a nil
    -- written into a table is no entry: a built-in that ships with the domain
    -- left out (Translate, Fact Check, ...) kept leaving it out whatever was
    -- picked, behind a row that read "Domain: Global" until the editor was
    -- opened again (B762). Stored as false, which both readers of the override
    -- take as "use the domain".
    local base_skip_domain = state.skip_domain_base or false
    local skip_domain = state.skip_domain and true or false
    if skip_domain ~= base_skip_domain then
        override.skip_domain = skip_domain
        has_any = true
    end
    -- Save domain if it differs from the base action's default
    local base_domain = state.domain_base  -- nil for most builtins
    if state.domain ~= base_domain then
        if state.domain == nil then
            override.domain = "global"  -- Sentinel: reset to global (no per-action domain)
        else
            override.domain = state.domain
        end
        has_any = true
    end
    -- Save include_book_context if it differs from the base action's default
    local base_include_book_context = state.include_book_context_base or false
    if state.include_book_context ~= base_include_book_context then
        override.include_book_context = state.include_book_context
        has_any = true
    end

    -- Save context extraction flags if they differ from base
    if state.use_book_text ~= (state.use_book_text_base or false) then
        override.use_book_text = state.use_book_text
        has_any = true
    end
    if state.use_highlights ~= (state.use_highlights_base or false) then
        override.use_highlights = state.use_highlights
        has_any = true
    end
    if state.use_annotations ~= (state.use_annotations_base or false) then
        override.use_annotations = state.use_annotations
        has_any = true
    end
    if state.use_reading_progress ~= (state.use_reading_progress_base or false) then
        override.use_reading_progress = state.use_reading_progress
        has_any = true
    end
    if state.use_reading_stats ~= (state.use_reading_stats_base or false) then
        override.use_reading_stats = state.use_reading_stats
        has_any = true
    end
    if state.use_advanced_stats ~= (state.use_advanced_stats_base or false) then
        override.use_advanced_stats = state.use_advanced_stats
        has_any = true
    end
    if state.use_library ~= (state.use_library_base or false) then
        override.use_library = state.use_library
        has_any = true
    end
    if state.use_notebook ~= (state.use_notebook_base or false) then
        override.use_notebook = state.use_notebook
        has_any = true
    end
    -- Takes the Quick preset (R6, 2026-10-20)
    if state.accept_quick_answer ~= (state.accept_quick_answer_base or false) then
        override.accept_quick_answer = state.accept_quick_answer
        has_any = true
    end
    -- Skip the source popup (B974)
    if (state.skip_source_popup or false) ~= (state.skip_source_popup_base or false) then
        override.skip_source_popup = state.skip_source_popup or false
        has_any = true
    end

    -- Save enable_web_search if it differs from base (tri-state: nil/true/false)
    -- Use "global" sentinel to represent overriding to nil (follow global)
    if state.enable_web_search ~= state.enable_web_search_base then
        if state.enable_web_search == nil then
            override.enable_web_search = "global"  -- Sentinel: reset to follow global
        else
            override.enable_web_search = state.enable_web_search
        end
        has_any = true
    end

    -- Save skip_background if it differs from base (tri-state: nil/true/false).
    -- "domain" sentinel = overriding back to nil (follow skip_domain).
    if state.skip_background ~= state.skip_background_base then
        if state.skip_background == nil then
            override.skip_background = "domain"
        else
            override.skip_background = state.skip_background
        end
        has_any = true
    end

    -- Save model_tier if it differs from base (item 18e).
    -- "none" sentinel = clearing a built-in's default hint back to nil.
    if state.model_tier ~= state.model_tier_base then
        if state.model_tier == nil then
            override.model_tier = "none"
        else
            override.model_tier = state.model_tier
        end
        has_any = true
    end

    -- Save view mode flags if they differ from base
    if state.translate_view ~= (state.translate_view_base or false) then
        override.translate_view = state.translate_view
        has_any = true
    end
    if state.compact_view ~= (state.compact_view_base or false) then
        override.compact_view = state.compact_view
        has_any = true
    end
    if state.dictionary_view ~= (state.dictionary_view_base or false) then
        override.dictionary_view = state.dictionary_view
        has_any = true
    end
    if state.minimal_buttons ~= (state.minimal_buttons_base or false) then
        override.minimal_buttons = state.minimal_buttons
        has_any = true
    end

    if has_any then
        all_overrides[key] = override
    else
        all_overrides[key] = nil  -- Remove if no overrides
    end

    self.plugin.settings:saveSetting("builtin_action_overrides", all_overrides)
    self.plugin.settings:flush()

    -- Invalidate action_service cache so it reloads with new overrides
    if self.plugin.action_service then
        self.plugin.action_service.actions_cache = nil
    end

    UIManager:show(InfoMessage:new{
        text = has_any and _("Settings saved") or _("Settings reset to default"),
    })
end

-- Quick settings editor for custom (UI-created) actions
-- Shows a single dialog for quick edits, with option to go to full wizard
function PromptsManager:showCustomQuickSettings(prompt)
    -- Initialize state from current prompt values
    local state = {
        prompt_ref = prompt,  -- Reference to the original prompt
        name = prompt.text or "",
        behavior_variant = prompt.behavior_variant,
        behavior_override = prompt.behavior_override or "",
        prompt = prompt.prompt or "",
        context = prompt.context,
        include_book_context = prompt.include_book_context or false,
        skip_language_instruction = prompt.skip_language_instruction or false,
        skip_domain = prompt.skip_domain or false,
        -- Background gate (tri-state: nil/true/false — nil = follow domain)
        skip_background = prompt.skip_background,
        domain = prompt.domain,
        temperature = actionTemperature(prompt),
        -- shown on this screen (Takes the Quick preset) and never read: the
        -- box was always empty and a Save cleared the switch (B575)
        accept_quick_answer = prompt.accept_quick_answer == true,
        reasoning_config = prompt.reasoning_config,
        extended_thinking = prompt.extended_thinking,
        thinking_budget = prompt.thinking_budget,
        provider = prompt.provider,
        model = prompt.model,
        model_tier = prompt.model_tier,  -- 18e speed hint (nil = none)
        use_book_text = prompt.use_book_text or false,
        use_highlights = prompt.use_highlights or false,
        use_annotations = prompt.use_annotations or false,
        use_reading_progress = prompt.use_reading_progress or false,
        use_reading_stats = prompt.use_reading_stats or false,
        use_advanced_stats = prompt.use_advanced_stats or false,
        use_notebook = prompt.use_notebook or false,
        -- read back, or the save (updatePrompt) would drop it
        use_library = prompt.use_library or false,
        -- View mode flags
        translate_view = prompt.translate_view or false,
        compact_view = prompt.compact_view or false,
        dictionary_view = prompt.dictionary_view or false,
        minimal_buttons = prompt.minimal_buttons or false,
        -- Web search (tri-state: nil/true/false)
        enable_web_search = prompt.enable_web_search,
        existing_prompt = prompt,  -- For updatePrompt compatibility
    }
    PromptsManager.rememberLoaded(state)

    self:showCustomQuickSettingsDialog(state)
end

-- The actual dialog for custom action quick settings
function PromptsManager:showCustomQuickSettingsDialog(state)
    local prompt = state.prompt_ref

    -- Behavior display
    local behavior_display
    if state.behavior_override and state.behavior_override ~= "" then
        behavior_display = _("Custom")
    elseif state.behavior_variant == "none" then
        behavior_display = _("None")
    elseif state.behavior_variant then
        local behavior = SystemPrompts.getBehaviorById(state.behavior_variant,
            (self.plugin.settings:readSetting("features") or {}).custom_behaviors)
        if behavior then
            behavior_display = behavior.name
        else
            behavior_display = state.behavior_variant
        end
    else
        behavior_display = _("Global")
    end

    -- Temperature display
    local temp_display = state.temperature and string.format("%.1f", state.temperature) or _("Global")

    -- Reasoning display
    local thinking_display = self:getStateReasoningDisplayText(state)

    -- Provider/model display (custom providers store an id — show their name)
    local provider_display = state.provider and self.plugin:getProviderDisplayName(state.provider) or _("Global")
    local model_display = self:modelDisplayText(state)

    local buttons = {
        -- Name (editable, full width)
        {
            {
                text = _("Name: ") .. state.name,
                callback = function()
                    UIManager:close(self.custom_quick_dialog)
                    self:showCustomNameEditor(state)
                end,
            },
        },
    }

    -- Collect all items after Name, then lay out 2 per row
    -- Selectors first, then checkboxes
    local items = {}

    -- Domain display
    local custom_domains = (self.plugin.settings:readSetting("features") or {}).custom_domains or {}
    local domain_display = getDomainDisplayText(state, custom_domains)

    -- Row 1: Provider | Model
    table.insert(items, {
        text = _("Provider: ") .. provider_display,
        callback = function()
            self:showCustomProviderSelector(state)
        end,
    })

    table.insert(items, {
        text = _("Model: ") .. model_display,
        callback = function()
            if not state.provider then
                UIManager:show(InfoMessage:new{
                    text = _("Please select a provider first"),
                })
                return
            end
            self:showCustomModelSelector(state)
        end,
    })

    -- Row 2: Behavior | Domain
    table.insert(items, {
        text = _("Behavior: ") .. behavior_display,
        callback = function()
            UIManager:close(self.custom_quick_dialog)
            self:showCustomBehaviorQuickSelector(state)
        end,
    })

    table.insert(items, {
        text = _("Domain: ") .. domain_display,
        callback = function()
            UIManager:close(self.custom_quick_dialog)
            self:showDomainSelector(state, function()
                self:showCustomQuickSettingsDialog(state)
            end)
        end,
    })

    -- Row 3: Temperature | Reasoning
    table.insert(items, {
        text = _("Temp: ") .. temp_display,
        callback = function()
            self:showCustomTemperatureSelector(state)
        end,
    })

    table.insert(items, {
        text = _("Reasoning: ") .. thinking_display,
        callback = function()
            self:showThinkingSelector(state, function()
                UIManager:close(self.custom_quick_dialog)
                self:showCustomQuickSettingsDialog(state)
            end)
        end,
    })

    -- Row 4: Tier | Web
    table.insert(items, {
        text = _("Tier: ") .. self:getModelTierDisplayText(state),
        callback = function()
            self:showModelTierSelector(state, function()
                UIManager:close(self.custom_quick_dialog)
                self:showCustomQuickSettingsDialog(state)
            end)
        end,
    })

    local custom_web_display = state.enable_web_search == true and _("Always")
        or state.enable_web_search == false and _("Never")
        or _("Global")
    table.insert(items, {
        text = _("Web: ") .. custom_web_display,
        callback = function()
            self:showWebSearchSelector(state, function()
                UIManager:close(self.custom_quick_dialog)
                self:showCustomQuickSettingsDialog(state)
            end)
        end,
    })

    table.insert(items, {
        text = _("Background: ") .. self:getBackgroundDisplayText(state),
        callback = function()
            self:showBackgroundSelector(state, function()
                UIManager:close(self.custom_quick_dialog)
                self:showCustomQuickSettingsDialog(state)
            end)
        end,
    })

    if self:contextIncludesHighlight(state.context) then
        table.insert(items, {
            text = _("View: ") .. self:getViewModeDisplayText(state),
            callback = function()
                self:showViewModeSelector(state, function()
                    UIManager:close(self.custom_quick_dialog)
                    self:showCustomQuickSettingsDialog(state)
                end)
            end,
        })
    end

    -- Checkboxes
    table.insert(items, {
        text = (state.skip_language_instruction and "☑ " or "☐ ") .. _("Skip language"),
        callback = function()
            state.skip_language_instruction = not state.skip_language_instruction
            UIManager:close(self.custom_quick_dialog)
            self:showCustomQuickSettingsDialog(state)
        end,
    })

    if self:contextIncludesHighlight(state.context) then
        table.insert(items, {
            text = (state.include_book_context and "☑ " or "☐ ") .. _("Include book info"),
            callback = function()
                state.include_book_context = not state.include_book_context
                UIManager:close(self.custom_quick_dialog)
                self:showCustomQuickSettingsDialog(state)
            end,
        })
    end

    -- Takes the Quick preset (R6, 2026-10-20): the ⚡ chip, an action's Quick
    -- answer and the Quick default reach only the actions with this on. Never
    -- an action that saves a result: a short answer would break what it saves.
    if require("koassistant.request.run_options").isModelOnly(state) then
        table.insert(items, { text = _("Takes the Quick preset: never (it saves a result)"), enabled = false })
    else
        table.insert(items, {
            text = (state.accept_quick_answer and "☑ " or "☐ ") .. _("Takes the Quick preset"),
            callback = function()
                state.accept_quick_answer = not state.accept_quick_answer
                UIManager:close(self.custom_quick_dialog)
                self:showCustomQuickSettingsDialog(state)
            end,
        })
    end

    if self:canUseTextExtraction(state) then
        table.insert(items, {
            text = (state.use_book_text and "☑ " or "☐ ") .. _("Allow text extraction"),
            callback = function()
                state.use_book_text = not state.use_book_text
                if state.use_book_text then
                    local features = self.plugin.settings:readSetting("features") or {}
                    if require("koassistant.request.privacy_gates").summary({ features = features }).book_text.state == "never" then
                        UIManager:show(InfoMessage:new{
                            text = _("Text extraction enabled. Note: book text is set to Never for all books (Settings → Privacy & Data → Text Extraction), so this action is refused until that changes."),
                            timeout = 4,
                        })
                    else
                        UIManager:show(Notification:new{
                            text = _("Text extraction enabled for this action."),
                            timeout = 2,
                        })
                    end
                end
                UIManager:close(self.custom_quick_dialog)
                self:showCustomQuickSettingsDialog(state)
            end,
        })
    end

    if state.context and self:canUsePerBookData(state.context) then
        local hl_locked = state.use_annotations == true
        local hl_checkbox = hl_locked and "☑ " or (state.use_highlights and "☑ " or "☐ ")
        local hl_suffix = hl_locked and " ←" or ""
        table.insert(items, {
            text = hl_checkbox .. _("Allow highlight use") .. hl_suffix,
            callback = function()
                if hl_locked then
                    UIManager:show(InfoMessage:new{
                        text = _("Highlights are always on when annotations are enabled."),
                        timeout = 3,
                    })
                    return
                end
                state.use_highlights = not state.use_highlights
                if state.use_highlights then
                    local features = self.plugin.settings:readSetting("features") or {}
                    if require("koassistant.request.privacy_gates").summary({ features = features }).highlights.state == "never" then
                        UIManager:show(InfoMessage:new{
                            text = _("Highlight use enabled. Note: highlights are set to Never for all books (Settings → Privacy & Data), so none are sent until that changes."),
                            timeout = 4,
                        })
                    end
                end
                UIManager:close(self.custom_quick_dialog)
                self:showCustomQuickSettingsDialog(state)
            end,
        })
        table.insert(items, {
            text = (state.use_annotations and "☑ " or "☐ ") .. _("Allow annotation use (notes)"),
            callback = function()
                state.use_annotations = not state.use_annotations
                if state.use_annotations then
                    state.use_highlights = true
                    local features = self.plugin.settings:readSetting("features") or {}
                    if require("koassistant.request.privacy_gates").summary({ features = features }).annotations.state == "never" then
                        UIManager:show(InfoMessage:new{
                            text = _("Annotation use enabled. Note: annotation notes are set to Never for all books (Settings → Privacy & Data), so none are sent until that changes."),
                            timeout = 4,
                        })
                    end
                end
                UIManager:close(self.custom_quick_dialog)
                self:showCustomQuickSettingsDialog(state)
            end,
        })

        table.insert(items, {
            text = (state.use_notebook and "☑ " or "☐ ") .. _("Allow notebook use"),
            callback = function()
                state.use_notebook = not state.use_notebook
                if state.use_notebook then
                    local features = self.plugin.settings:readSetting("features") or {}
                    if require("koassistant.request.privacy_gates").summary({ features = features }).notebook.state == "never" then
                        UIManager:show(InfoMessage:new{
                            text = _("Notebook use enabled. Note: the notebook is set to Never for all books (Settings → Privacy & Data), so it is not sent until that changes."),
                            timeout = 4,
                        })
                    else
                        UIManager:show(Notification:new{
                            text = _("Notebook use enabled for this action."),
                            timeout = 2,
                        })
                    end
                end
                UIManager:close(self.custom_quick_dialog)
                self:showCustomQuickSettingsDialog(state)
            end,
        })
    end

    -- Library Scan and reading habits (library-level, not per-book): the
    -- habits are read from the library's books, so their box shows once
    -- Library Scan is ticked, and goes off with it
    if state.context then
        table.insert(items, {
            text = (state.use_library and "☑ " or "☐ ") .. _("Allow Library Scan"),
            callback = function()
                state.use_library = not state.use_library
                if state.use_library then
                    local features = self.plugin.settings:readSetting("features") or {}
                    if require("koassistant.request.privacy_gates").summary({ features = features }).book_list.state == "never" then
                        UIManager:show(InfoMessage:new{
                            text = _("Library Scan enabled for this action. Note: Library Scan is set to Never (Settings → Privacy & Data), so it is not sent until that changes."),
                            timeout = 4,
                        })
                    end
                else
                    state.use_advanced_stats = false
                end
                UIManager:close(self.custom_quick_dialog)
                self:showCustomQuickSettingsDialog(state)
            end,
        })
    end
    if state.context and state.use_library then
        table.insert(items, {
            text = (state.use_advanced_stats and "☑ " or "☐ ") .. _("Allow reading habits"),
            callback = function()
                state.use_advanced_stats = not state.use_advanced_stats
                if state.use_advanced_stats then
                    local features = self.plugin.settings:readSetting("features") or {}
                    if require("koassistant.request.privacy_gates").summary({ features = features }).habits.state == "never" then
                        UIManager:show(InfoMessage:new{
                            text = _("Reading habits enabled for this action. Note: reading habits are set to Never (Settings → Privacy & Data), so they are not sent until that changes."),
                            timeout = 4,
                        })
                    end
                end
                UIManager:close(self.custom_quick_dialog)
                self:showCustomQuickSettingsDialog(state)
            end,
        })
    end

    -- Add items in rows of 2
    for i = 1, #items, 2 do
        if items[i + 1] then
            table.insert(buttons, { items[i], items[i + 1] })
        else
            table.insert(buttons, { items[i] })
        end
    end

    -- Action row: Cancel | Full Editor | Save
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.custom_quick_dialog)
            end,
        },
        {
            text = _("Full Editor"),
            callback = function()
                UIManager:close(self.custom_quick_dialog)
                -- Go to full wizard with current state
                self:showPromptEditor(state.existing_prompt)
            end,
        },
        {
            text = _("Save"),
            callback = function()
                UIManager:close(self.custom_quick_dialog)
                self:updatePrompt(state.existing_prompt, state)
                self:refreshMenu()
            end,
        },
    })

    local info = T(_([[Quick edit: %1

For name, context, or prompt text changes, use Full Editor.]]), state.name)

    self.custom_quick_dialog = ButtonDialog:new{
        title = _("Edit Custom Action"),
        info_text = info,
        buttons = buttons,
    }

    UIManager:show(self.custom_quick_dialog)
end

-- Name editor for custom quick settings
function PromptsManager:showCustomNameEditor(state)
    local dialog
    dialog = InputDialog:new{
        title = _("Action Name"),
        input = state.name,
        input_hint = _("Enter action name"),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                        self:showCustomQuickSettingsDialog(state)
                    end,
                },
                {
                    text = _("OK"),
                    callback = function()
                        local name = dialog:getInputText()
                        if name and name ~= "" then
                            state.name = name
                        end
                        UIManager:close(dialog)
                        self:showCustomQuickSettingsDialog(state)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Behavior selector for custom quick settings (reuses builtin behavior logic)
function PromptsManager:showCustomBehaviorQuickSelector(state)
    local custom_behaviors = (self.plugin.settings:readSetting("features") or {}).custom_behaviors
    -- Reuse the builtin behavior selector, just change the return path
    local current_selection = "global"
    if state.behavior_override and state.behavior_override ~= "" then
        current_selection = "custom"
    elseif state.behavior_variant == "none" then
        current_selection = "none"
    elseif isBuiltinBehavior(state.behavior_variant, custom_behaviors) then
        current_selection = state.behavior_variant
    end

    local buttons = {}

    -- Global option
    table.insert(buttons, {
        {
            text = (current_selection == "global" and "● " or "○ ") .. _("Global (use setting)"),
            callback = function()
                state.behavior_variant = nil
                state.behavior_override = ""
                UIManager:close(self.custom_behavior_dialog)
                self:showCustomQuickSettingsDialog(state)
            end,
        },
    })

    -- None option
    table.insert(buttons, {
        {
            text = (current_selection == "none" and "● " or "○ ") .. _("None (no behavior)"),
            callback = function()
                state.behavior_variant = "none"
                state.behavior_override = ""
                UIManager:close(self.custom_behavior_dialog)
                self:showCustomQuickSettingsDialog(state)
            end,
        },
    })

    -- All behaviors (built-in + file + UI-created)
    local builtin_options = getBuiltinBehaviorOptions(custom_behaviors)
    for _idx, opt in ipairs(builtin_options) do
        local is_selected = current_selection == opt.id
        table.insert(buttons, {
            {
                text = (is_selected and "● " or "○ ") .. opt.text .. " (" .. opt.desc .. ")",
                callback = function()
                    state.behavior_variant = opt.id
                    state.behavior_override = ""
                    UIManager:close(self.custom_behavior_dialog)
                    self:showCustomQuickSettingsDialog(state)
                end,
            },
        })
    end

    -- Custom option
    table.insert(buttons, {
        {
            text = (current_selection == "custom" and "● " or "○ ") .. _("Custom behavior..."),
            callback = function()
                UIManager:close(self.custom_behavior_dialog)
                self:showCustomBehaviorQuickInput(state)
            end,
        },
    })

    -- Cancel
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.custom_behavior_dialog)
                self:showCustomQuickSettingsDialog(state)
            end,
        },
    })

    self.custom_behavior_dialog = ButtonDialog:new{
        title = _("Select AI Behavior"),
        buttons = buttons,
        tap_close_callback = function() self:showCustomQuickSettingsDialog(state) end,
    }
    UIManager:show(self.custom_behavior_dialog)
end

-- Custom behavior input for custom quick settings
function PromptsManager:showCustomBehaviorQuickInput(state)
    local dialog
    dialog = InputDialog:new{
        title = _("Custom AI Behavior"),
        input = state.behavior_override or "",
        input_hint = _("Enter custom behavior instructions..."),
        input_type = "text",
        allow_newline = true,
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                        self:showCustomBehaviorQuickSelector(state)
                    end,
                },
                {
                    text = _("OK"),
                    callback = function()
                        local text = dialog:getInputText()
                        if text and text ~= "" then
                            state.behavior_override = text
                            state.behavior_variant = nil
                        end
                        UIManager:close(dialog)
                        self:showCustomQuickSettingsDialog(state)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Temperature selector for custom quick settings
function PromptsManager:showCustomTemperatureSelector(state)
    local buttons = {}

    -- Global option
    table.insert(buttons, {
        {
            text = (state.temperature == nil and "● " or "○ ") .. _("Global (use setting)"),
            callback = function()
                state.temperature = nil
                UIManager:close(self.custom_temp_dialog)
                UIManager:close(self.custom_quick_dialog)
                self:showCustomQuickSettingsDialog(state)
            end,
        },
    })

    -- Temperature presets
    local temps = { 0.0, 0.3, 0.5, 0.7, 1.0 }
    for _idx, temp in ipairs(temps) do
        local is_selected = state.temperature == temp
        table.insert(buttons, {
            {
                text = (is_selected and "● " or "○ ") .. string.format("%.1f", temp),
                callback = function()
                    state.temperature = temp
                    UIManager:close(self.custom_temp_dialog)
                    UIManager:close(self.custom_quick_dialog)
                    self:showCustomQuickSettingsDialog(state)
                end,
            },
        })
    end

    -- Cancel
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.custom_temp_dialog)
            end,
        },
    })

    self.custom_temp_dialog = ButtonDialog:new{
        title = _("Select Temperature"),
        buttons = buttons,
    }
    UIManager:show(self.custom_temp_dialog)
end

-- Provider selector for custom quick settings
function PromptsManager:showCustomProviderSelector(state, show_all)
    local ModelLists = require("koassistant.request.model_lists")
    local plugin = self.plugin
    local buttons = {}

    -- Global option
    table.insert(buttons, {
        {
            text = (state.provider == nil and "● " or "○ ") .. _("Global (use setting)"),
            callback = function()
                state.provider = nil
                state.model = nil
                UIManager:close(self.custom_provider_dialog)
                UIManager:close(self.custom_quick_dialog)
                self:showCustomQuickSettingsDialog(state)
            end,
        },
    })

    -- Provider list: built-ins + custom providers, sorted by display name
    -- (mirrors buildProviderMenu)
    local all_providers = {}
    for _idx, provider in ipairs(ModelLists.getAllProviders()) do
        table.insert(all_providers, { id = provider, name = provider:gsub("^%l", string.upper) })
    end
    for _idx, cp in ipairs(plugin:getCustomProviders()) do
        if cp.id then
            table.insert(all_providers, { id = cp.id, name = cp.name or cp.id, is_custom = true, config = cp })
        end
    end
    table.sort(all_providers, function(a, b) return a.name:lower() < b.name:lower() end)

    -- Key-filtering (controls parity): show configured providers (+ the current
    -- override, marked); "Show all" reveals the rest. Disarmed while no real key
    -- exists. Display-only — the stored override is never touched.
    local has_real_key = plugin:hasAnyRealApiKey()
    local hidden_count = 0
    for _idx, prov in ipairs(all_providers) do
        local configured = not has_real_key or plugin:isProviderConfigured(prov.id, prov.config)
        if configured or show_all or state.provider == prov.id then
            local label = (state.provider == prov.id and "● " or "○ ")
                .. (prov.is_custom and ("★ " .. prov.name) or prov.name)
            if not configured then
                label = T(_("%1 (no key)"), label)
            end
            local prov_id = prov.id
            table.insert(buttons, {
                {
                    text = label,
                    callback = function()
                        state.provider = prov_id
                        state.model = nil  -- Reset model when provider changes
                        UIManager:close(self.custom_provider_dialog)
                        UIManager:close(self.custom_quick_dialog)
                        self:showCustomQuickSettingsDialog(state)
                    end,
                },
            })
        else
            hidden_count = hidden_count + 1
        end
    end
    if hidden_count > 0 then
        table.insert(buttons, {
            {
                text = T(_("Show all providers (%1 more)…"), hidden_count),
                callback = function()
                    UIManager:close(self.custom_provider_dialog)
                    self:showCustomProviderSelector(state, true)
                end,
            },
        })
    end

    -- Cancel
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.custom_provider_dialog)
            end,
        },
    })

    self.custom_provider_dialog = ButtonDialog:new{
        title = _("Select Provider"),
        buttons = buttons,
    }
    UIManager:show(self.custom_provider_dialog)
end

-- Model selector for custom quick settings
function PromptsManager:showCustomModelSelector(state)
    local ModelLists = require("koassistant.request.model_lists")
    local plugin = self.plugin
    local buttons = {}

    -- Get models for selected provider: built-in list, or for custom providers
    -- their default model + any user-saved custom models
    local models
    local custom_provider = plugin:getCustomProvider(state.provider)
    if custom_provider then
        models = {}
        if custom_provider.default_model and custom_provider.default_model ~= "" then
            table.insert(models, custom_provider.default_model)
        end
        for _idx, m in ipairs(plugin:getCustomModels(state.provider)) do
            if m ~= custom_provider.default_model then
                table.insert(models, m)
            end
        end
    else
        models = ModelLists[state.provider] or {}
    end

    -- Provider default (no model pin): defers to the provider's default, or its
    -- tier pick when the action carries a model_tier hint
    table.insert(buttons, {
        {
            text = ((state.model == nil) and "● " or "○ ")
                .. (self:pinnedTierModelForPick(state)
                    and T(_("Provider default (tier: %1)"), self:pinnedTierModelForPick(state))
                    or _("Provider default")),
            callback = function()
                state.model = nil
                UIManager:close(self.custom_model_dialog)
                UIManager:close(self.custom_quick_dialog)
                self:showCustomQuickSettingsDialog(state)
            end,
        },
    })

    -- ♥ = favorite; a long-press adds or removes it (B345)
    local RunOptions = require("koassistant.request.run_options")
    local fav_features = self.plugin and self.plugin.settings:readSetting("features") or {}
    for _idx, model in ipairs(models) do
        local is_selected = state.model == model
        table.insert(buttons, {
            {
                text = (is_selected and "● " or "○ ")
                    .. RunOptions.favoriteMark(fav_features, state.provider, model) .. model,
                callback = function()
                    state.model = model
                    UIManager:close(self.custom_model_dialog)
                    UIManager:close(self.custom_quick_dialog)
                    self:showCustomQuickSettingsDialog(state)
                end,
                hold_callback = self.plugin and function()
                    UIManager:close(self.custom_model_dialog)
                    RunOptions.toggleFavorite(self.plugin, state.provider, model)
                    self:showCustomModelSelector(state)
                end or nil,
            },
        })
    end

    -- Custom model option
    table.insert(buttons, {
        {
            text = _("Custom model..."),
            callback = function()
                UIManager:close(self.custom_model_dialog)
                self:showCustomModelQuickInput(state)
            end,
        },
    })

    -- Cancel
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.custom_model_dialog)
            end,
        },
    })

    self.custom_model_dialog = ButtonDialog:new{
        title = _("Select Model"),
        buttons = buttons,
    }
    UIManager:show(self.custom_model_dialog)
end

-- Custom model input for custom quick settings
function PromptsManager:showCustomModelQuickInput(state)
    local dialog
    dialog = InputDialog:new{
        title = _("Custom Model"),
        input = state.model or "",
        input_hint = _("Enter model name"),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                        self:showCustomModelSelector(state)
                    end,
                },
                {
                    text = _("OK"),
                    callback = function()
                        local model = dialog:getInputText()
                        if model and model ~= "" then
                            state.model = model
                        end
                        UIManager:close(dialog)
                        UIManager:close(self.custom_quick_dialog)
                        self:showCustomQuickSettingsDialog(state)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Reset builtin action override
function PromptsManager:resetBuiltinOverride(prompt)
    local all_overrides = self.plugin.settings:readSetting("builtin_action_overrides") or {}
    local key = prompt.context .. ":" .. prompt.id

    all_overrides[key] = nil

    self.plugin.settings:saveSetting("builtin_action_overrides", all_overrides)
    self.plugin.settings:flush()

    -- Invalidate action_service cache
    if self.plugin.action_service then
        self.plugin.action_service.actions_cache = nil
    end

    UIManager:show(InfoMessage:new{
        text = _("Settings reset to default"),
    })
end

-- Get placeholders available for a given context
function PromptsManager:getPlaceholdersForContext(context)
    local all_placeholders = {
        -- Basic placeholders
        { value = "{highlighted_text}", text = _("Selected Text"), contexts = {"highlight", "both"} },
        { value = "{user_input}", text = _("Typed Input"), contexts = {"highlight", "book", "both", "general", "library"} },
        { value = "{title}", text = _("Book Title"), contexts = {"highlight", "book", "both"} },
        { value = "{author}", text = _("Author Name"), contexts = {"highlight", "book", "both"} },
        { value = "{author_clause}", text = _("Author Clause"), contexts = {"highlight", "book", "both"} },
        { value = "{count}", text = _("Book Count"), contexts = {"library"} },
        { value = "{books_list}", text = _("Books List"), contexts = {"library"} },
        { value = "{translation_language}", text = _("Translation Language"), contexts = {"highlight", "book", "library", "general", "both"} },
        -- Context extraction placeholders (require extraction flags + global settings)
        { value = "{reading_progress}", text = _("Reading Progress (%)"), contexts = {"highlight", "book", "both"} },
        { value = "{progress_decimal}", text = _("Progress (0.0-1.0)"), contexts = {"highlight", "book", "both"} },
        { value = "{page_number}", text = _("Page Number"), contexts = {"highlight", "book", "both"} },
        { value = "{page_text_section}", text = _("Current Page Text (with label)"), contexts = {"highlight", "book", "both"} },
        { value = "{page_text}", text = _("Current Page Text (raw)"), contexts = {"highlight", "book", "both"} },
        { value = "{book_text_section}", text = _("Book Text (with label)"), contexts = {"highlight", "book", "both"} },
        { value = "{book_text}", text = _("Book Text (raw)"), contexts = {"highlight", "book", "both"} },
        { value = "{highlights_section}", text = _("Highlights (with label)"), contexts = {"highlight", "book", "both"} },
        { value = "{highlights}", text = _("Highlights (raw)"), contexts = {"highlight", "book", "both"} },
        { value = "{annotations_section}", text = _("Annotations (with label)"), contexts = {"highlight", "book", "both"} },
        { value = "{annotations}", text = _("Annotations (raw)"), contexts = {"highlight", "book", "both"} },
        { value = "{chapter_title}", text = _("Current Chapter"), contexts = {"highlight", "book", "both"} },
        { value = "{chapters_read}", text = _("Chapters Read Count"), contexts = {"highlight", "book", "both"} },
        { value = "{time_since_last_read}", text = _("Time Since Last Read"), contexts = {"highlight", "book", "both"} },
        { value = "{notebook_section}", text = _("Notebook (with label)"), contexts = {"highlight", "book", "both"} },
        { value = "{notebook}", text = _("Notebook (raw)"), contexts = {"highlight", "book", "both"} },
        -- Full document placeholders
        { value = "{full_document_section}", text = _("Full Document (with label)"), contexts = {"highlight", "book", "both"} },
        { value = "{full_document}", text = _("Full Document (raw)"), contexts = {"highlight", "book", "both"} },
        -- Document cache placeholders (require text extraction + cache to exist)
        { value = "{xray_cache_section}", text = _("X-Ray Cache (with label)"), contexts = {"book", "both"} },
        { value = "{xray_cache}", text = _("X-Ray Cache (raw)"), contexts = {"book", "both"} },
        { value = "{analyze_cache_section}", text = _("Analysis Cache (with label)"), contexts = {"book", "both"} },
        { value = "{analyze_cache}", text = _("Analysis Cache (raw)"), contexts = {"book", "both"} },
        { value = "{summary_cache_section}", text = _("Summary Cache (with label)"), contexts = {"book", "both"} },
        { value = "{summary_cache}", text = _("Summary Cache (raw)"), contexts = {"book", "both"} },
        -- Surrounding context placeholder (for highlight actions)
        { value = "{surrounding_context_section}", text = _("Surrounding Context (with label)"), contexts = {"highlight", "both"} },
        { value = "{surrounding_context}", text = _("Surrounding Context (raw)"), contexts = {"highlight", "both"} },
        -- Action-scoped history stopgap (action_history_plan.md v0.5):
        -- this action's own recent saved results (needs saved chats)
        { value = "{previous_results_section}", text = _("Previous Results of This Action (with label)"), contexts = {"general"} },
        { value = "{previous_results}", text = _("Previous Results of This Action (raw)"), contexts = {"general"} },
    }

    local result = {}
    for _idx,p in ipairs(all_placeholders) do
        for _j,ctx in ipairs(p.contexts) do
            if ctx == context then
                table.insert(result, p)
                break
            end
        end
    end

    -- For general context, show a note
    if context == "general" and #result == 0 then
        table.insert(result, { value = "", text = _("(No placeholders for general context)") })
    end

    return result
end

-- Placeholder selector for wizard
function PromptsManager:showPlaceholderSelectorWizard(state)
    local placeholders = self:getPlaceholdersForContext(state.context)

    local buttons = {}

    for _idx,placeholder in ipairs(placeholders) do
        if placeholder.value ~= "" then
            table.insert(buttons, {
                {
                    text = placeholder.text .. "  →  " .. placeholder.value,
                    callback = function()
                        UIManager:close(self.placeholder_dialog)
                        -- Append placeholder to action prompt
                        state.prompt = (state.prompt or "") .. placeholder.value
                        self:showStep2_ActionPrompt(state)
                    end,
                },
            })
        end
    end

    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.placeholder_dialog)
                self:showStep2_ActionPrompt(state)
            end,
        },
    })

    self.placeholder_dialog = ButtonDialog:new{
        title = _("Insert Placeholder"),
        buttons = buttons,
        tap_close_callback = function()
            self:showStep2_ActionPrompt(state)
        end,
    }

    UIManager:show(self.placeholder_dialog)
end

function PromptsManager:addPrompt(state)
    local service = self.plugin.action_service
    if service then
        -- the record as every editor writes it (one copy: mergeEdit); the
        -- service gives it its id (B576)
        local new_action_id = service:addUserAction(PromptsManager.mergeEdit(nil, state))

        -- Add to highlight menu if requested (only for highlight-compatible contexts)
        local added_to_highlight_menu = false
        if state.add_to_highlight_menu and self:contextIncludesHighlight(state.context) then
            service:addToHighlightMenu(new_action_id)
            added_to_highlight_menu = true
        end

        -- Add to dictionary popup if requested (only for highlight-compatible contexts)
        if state.add_to_dictionary_popup and self:contextIncludesHighlight(state.context) then
            service:addToDictionaryPopup(new_action_id)
        end

        local msg = _("Action added successfully")
        if added_to_highlight_menu then
            msg = msg .. "\n" .. _("Added to the highlight menu (shows the next time it opens).")
        end
        UIManager:show(InfoMessage:new{
            text = msg,
        })
    end
end

function PromptsManager:updatePrompt(existing_prompt, state)
    local service = self.plugin.action_service
    if service then
        if existing_prompt.source == "ui" then
            -- The stored record with what the reader changed in this editor
            -- written over it (mergeEdit, B575): never a record rebuilt from
            -- the editor's own fields. The record is found by the action's
            -- id, never by its place in the list or its name (B576)
            local stored = service:getUserAction(existing_prompt.id)
            if stored and service:updateUserAction(existing_prompt.id, PromptsManager.mergeEdit(stored, state)) then
                UIManager:show(InfoMessage:new{
                    text = _("Action updated successfully"),
                })
            else
                UIManager:show(InfoMessage:new{
                    text = _("This action no longer exists, so nothing was saved."),
                })
            end
        elseif existing_prompt.source == "config" then
            -- Prompts from custom_actions.lua cannot be edited via UI
            UIManager:show(InfoMessage:new{
                text = _("This action is defined in custom_actions.lua.\nPlease edit that file directly to modify it."),
            })
        end
    end
end

function PromptsManager:deletePrompt(prompt)
    if self.plugin.action_service and prompt.source == "ui" then
        -- The action tapped, by its id (B576): never the last one of that
        -- name, and the others keep their ids, so nothing of theirs moves
        local gone = prompt.id
        local removed, dropped = self.plugin.action_service:deleteUserAction(gone)
        if not removed then return end
        -- a bypass that pointed at it is cleared (B610): the fallback
        -- would run KOReader's dictionary or menu with a one-line notice
        local f = self.plugin.settings:readSetting("features") or {}
        local cleared = false
        for _idx, key in ipairs({ "dictionary_bypass_action", "highlight_bypass_action" }) do
            if f[key] == gone then
                f[key] = nil
                cleared = true
            end
        end
        if cleared then
            self.plugin.settings:saveSetting("features", f)
            self.plugin.settings:flush()
        end
        -- Its gestures go with it (B609): the gesture-menu entries
        -- (dropped above) and KOReader's own bindings to its dispatcher
        -- ids, which would otherwise read "Unknown item"
        local gestures = 0
        local GesturePicker = require("koassistant.ui.gesture_picker")
        for _idx, key in ipairs(dropped or {}) do
            local context = key:match("^([^:]+):")
            if context then
                gestures = gestures + GesturePicker.forget(self.plugin,
                    "koassistant_action_" .. context .. "_" .. gone)
            end
        end
        UIManager:show(InfoMessage:new{
            text = gestures > 0 and _("Action deleted, with its gestures.")
                or _("Action deleted successfully"),
        })
    end
end

function PromptsManager:getContextDisplayName(context)
    if context == "highlight" then
        return _("Highlight")
    elseif context == "book" then
        return _("Book")
    elseif context == "library" then
        return _("Library")
    elseif context == "general" then
        return _("General")
    elseif context == "both" then
        return _("Highlight & Book")
    elseif context == "highlight+general" then
        return _("Highlight & General")
    elseif context == "book+general" then
        return _("Book & General")
    elseif context == "both+general" then
        return _("Highlight, Book & General")
    else
        return context
    end
end

-- Sorting menus should NOT auto-close on item tap.
-- KOReader's Menu:onMenuSelect() calls close_callback after each tap,
-- which is wrong for multi-toggle sorting managers. Override to skip that.
local function _sortingMenuOnSelect(this, item)
    if item.sub_item_table == nil then
        if item.select_enabled == false then return true end
        if item.select_enabled_func and not item.select_enabled_func() then return true end
        this:onMenuChoice(item)
    else
        item.table.title = this.title
        table.insert(this.item_table_stack, this.item_table)
        this:switchItemTable(item.text, item.sub_item_table)
    end
    return true
end

-- ============================================================
-- Shared anchored hamburger menu helpers
-- ============================================================

-- Show an anchored dropdown menu at the hamburger button of the given menu widget
function PromptsManager:_showAnchoredMenu(menu_widget, buttons)
    if self._anchored_menu then UIManager:close(self._anchored_menu) end
    self._anchored_menu = ButtonDialog:new{
        buttons = buttons,
        shrink_unneeded_width = true,
        anchor = function()
            return menu_widget.title_bar.left_button.image.dimen, true
        end,
    }
    UIManager:show(self._anchored_menu)
end

-- Smooth cross-navigation: close anchored menu + current window, open target in nextTick.
-- A list of buttons opened from one of our windows has something to do when
-- the reader leaves the lists (`koa_leave`: the window shows its new row): the
-- next list of buttons takes it along (`hands_on`), any other list ends it here
function PromptsManager:_navigateToManager(from_field, show_fn, hands_on)
    if self._anchored_menu then UIManager:close(self._anchored_menu) end
    local menu_to_close = self[from_field]
    self[from_field] = nil
    UIManager:nextTick(function()
        if menu_to_close then UIManager:close(menu_to_close) end
        local leave = menu_to_close and menu_to_close.koa_leave
        if leave and not hands_on then
            leave()
            leave = nil
        end
        show_fn(leave)
    end)
end

-- Build a single navigation button row for an anchored menu
function PromptsManager:_makeNavButton(text, from_field, show_fn, hands_on)
    return {
        { text = text, align = "left", callback = function()
            self:_navigateToManager(from_field, show_fn, hands_on)
        end },
    }
end

-- Full nav loop for the ordering managers' hamburgers (A7b): every manager
-- lists ALL the others, skipping itself via from_field — the QS/QA panel
-- managers used to be islands that only linked each other. Input Dialog
-- Actions joined the carousel in the A9 follow-up 2026-08-17 (maintainer:
-- it was gear-only): the row opens a small context chooser since the
-- managers themselves need a context argument.
function PromptsManager:_managerNavButtons(from)
    local self_ref = self
    -- Grouped by surface family (maintainer picks 2026-08-13): the action
    -- library | reader popups | our own windows (what the input window offers,
    -- its toolbar, the buttons under an answer) | the panels (QA Panel Actions
    -- IS the QA panel's action list, so it sits beside its utilities) | file
    -- browser. The empty {} rows render as ButtonTable's double-rule group
    -- breaks; " →" marks navigate-away rows. The CURRENT manager stays in its
    -- place, greyed and without the arrow — every hamburger shows the
    -- identical carousel, so row positions are memorizable. A trailing {}
    -- separates the carousel from the view-local rows (Reset etc.) that every
    -- call site appends.
    local destinations = {
        { group = 1, field = "prompts_menu", label = _("Manage Actions"), show = function() self_ref:showPromptsMenu() end },
        { group = 2, field = "highlight_menu_manager", label = _("Highlight Menu"), show = function() self_ref:showHighlightMenuManager() end },
        { group = 2, field = "dictionary_popup_menu", label = _("Dictionary Popup"), show = function() self_ref:showDictionaryPopupManager() end },
        { group = 2, field = "selection_menu_manager", label = _("Selection Menu"), show = function() self_ref:showSelectionMenuManager() end },
        { group = 3, label = _("Input Dialog Actions"), choose = function() self_ref:showInputActionsChooser({ anchor_field = from }) end },
        { group = 3, field = "toolbar_buttons_menu", label = _("Toolbar Buttons"), hands_on = true,
          show = function(leave) self_ref:showToolbarButtonsManager(leave) end },
        { group = 3, label = _("Window Buttons"), choose = function() self_ref:showWindowButtonsChooser({ anchor_field = from }) end },
        { group = 4, field = "quick_actions_menu", label = _("QA Panel Actions"), show = function() self_ref:showQuickActionsManager() end },
        { group = 4, field = "qa_utilities_menu", label = _("QA Panel Utilities"), show = function() self_ref:showQaUtilitiesManager() end },
        { group = 4, field = "qs_items_menu", label = _("QS Panel Items"), show = function() self_ref:showQsItemsManager() end },
        { group = 5, field = "file_browser_menu", label = _("File Browser Items"), show = function() self_ref:showFileBrowserActionsManager() end },
    }
    local buttons = {}
    local last_group
    for _idx, dest in ipairs(destinations) do
        if last_group and dest.group ~= last_group then
            table.insert(buttons, {})
        end
        last_group = dest.group
        if dest.choose then
            -- Input Dialog Actions and Window Buttons are FAMILIES, not one
            -- manager (rounds 2+3 2026-08-17): from EVERY carousel — their own
            -- managers' included — the row opens the family's chooser as a
            -- submenu anchored at the current manager's hamburger, and
            -- navigation happens only once one is picked (tap-outside leaves
            -- the host manager open; the old path closed the host first and
            -- left a centered chooser floating over nothing). The chooser
            -- greys the one that is open.
            table.insert(buttons, {
                { text = dest.label .. " →", align = "left", callback = dest.choose },
            })
        elseif dest.field == from then
            table.insert(buttons, {
                { text = dest.label, align = "left", enabled = false,
                  callback = function() end },
            })
        else
            table.insert(buttons, self:_makeNavButton(dest.label .. " →", from, dest.show, dest.hands_on))
        end
    end
    table.insert(buttons, {})
    return buttons
end

-- Confirm and execute a reset action, then reopen the manager via nextTick
function PromptsManager:_confirmAndReset(confirm_text, reset_fn, menu_field, reshow_fn)
    if self._anchored_menu then UIManager:close(self._anchored_menu) end
    UIManager:show(ConfirmBox:new{
        text = confirm_text,
        ok_callback = function()
            reset_fn()
            local menu_to_close = self[menu_field]
            self[menu_field] = nil
            UIManager:nextTick(function()
                if menu_to_close then UIManager:close(menu_to_close) end
                reshow_fn()
            end)
        end,
    })
end

-- ============================================================
-- Highlight Menu Actions Manager
-- ============================================================

function PromptsManager:_buildHighlightMenuItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local marks = ActionService.listIndicatorOpts(self.plugin, features)
    local all_actions = self.plugin.action_service:getAllHighlightActionsWithMenuState()
    local menu_count = 0
    local menu_items = {}

    table.insert(menu_items, {
        text = _("✓ = in menu | Tap = toggle | Hold = move | ☰ = navigate"),
        dim = true,
        callback = function() end,
    })

    for _idx, item in ipairs(all_actions) do
        local action = item.action
        if item.in_menu then menu_count = menu_count + 1 end
        local prefix = item.in_menu and "✓ " or "  "
        local position = item.in_menu and string.format("[%d] ", item.menu_position) or ""
        local source_indicator = ""
        if action.source == "ui" then source_indicator = " ★"
        elseif action.source == "config" then source_indicator = " ◆" end

        table.insert(menu_items, {
            text = prefix .. position .. ActionService.getActionDisplayText(action, features, marks) .. source_indicator .. dynamicSuffix(action),
            action = action,
            in_menu = item.in_menu,
            menu_position = item.menu_position,
            bold = (item.in_menu and action.id == bold_id),
            callback = function()
                self.plugin.action_service:toggleHighlightMenuAction(action.id)
                UIManager:nextTick(function() self:_refreshHighlightMenu() end)
            end,
        })
    end
    return menu_items, menu_count
end

function PromptsManager:_refreshHighlightMenu(bold_id)
    if not self.highlight_menu_manager then return end
    local menu_items, menu_count = self:_buildHighlightMenuItems(bold_id)
    self.highlight_menu_manager:switchItemTable(
        T(_("Highlight Menu (%1 enabled)"), menu_count), menu_items, -1)
end

--- @param on_close function|nil  the screen it was opened from comes back
function PromptsManager:showHighlightMenuManager(on_close)
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{ text = _("Action service not available.") })
        return
    end

    local all_actions = self.plugin.action_service:getAllHighlightActionsWithMenuState()
    if #all_actions == 0 then
        UIManager:show(InfoMessage:new{ text = _("No highlight actions available.") })
        return
    end

    local menu_items, menu_count = self:_buildHighlightMenuItems()
    local self_ref = self
    self.highlight_menu_manager = Menu:new{
        title = T(_("Highlight Menu (%1 enabled)"), menu_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "highlight_menu_manager"
            local buttons = self_ref:_managerNavButtons(from)
            table.insert(buttons,
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset highlight menu actions to defaults?\n\nThis restores the default ordering and selection.\n\nYour actions (custom and built-in) are preserved."),
                        function() self_ref.plugin:resetHighlightMenuActions() end,
                        from, function() self_ref:showHighlightMenuManager(on_close) end)
                end }})
            self_ref:_showAnchoredMenu(self_ref.highlight_menu_manager, buttons)
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        close_callback = on_close,
        onMenuHold = function(_menu_widget, menu_item)
            if menu_item and menu_item.action then
                if menu_item.in_menu then
                    self_ref:_refreshHighlightMenu(menu_item.action.id)
                    local move_fn = function(id, dir) self_ref.plugin.action_service:moveHighlightMenuAction(id, dir) end
                    local function find_pos(target_id)
                        local all = self_ref.plugin.action_service:getAllHighlightActionsWithMenuState()
                        local total, pos = 0, nil
                        for _i, a in ipairs(all) do
                            if a.in_menu then
                                total = total + 1
                                if a.action.id == target_id then pos = a.menu_position end
                            end
                        end
                        return pos, total
                    end
                    local function reshow(moved_id)
                        self_ref:_refreshHighlightMenu(moved_id)
                        local pos, total = find_pos(moved_id)
                        if pos then
                            self_ref:showOrderItemOptions(moved_id, pos, total,
                                move_fn, reshow, function() self_ref:_refreshHighlightMenu() end)
                        end
                    end
                    local pos, total = find_pos(menu_item.action.id)
                    if pos then
                        self_ref:showOrderItemOptions(menu_item.action.id, pos, total,
                            move_fn, reshow, function() self_ref:_refreshHighlightMenu() end)
                    end
                else
                    UIManager:show(InfoMessage:new{
                        text = string.format("%s\n\nSource: %s\n\nTap to add to highlight menu.",
                            menu_item.action.text or menu_item.action.id,
                            menu_item.action.source or "builtin"),
                        timeout = 3,
                    })
                end
            end
        end,
    }
    self.highlight_menu_manager.onMenuSelect = _sortingMenuOnSelect
    UIManager:show(self.highlight_menu_manager)
end

-- ============================================================
-- Selection Menu Actions Manager (B824): the action rows of the menu that
-- text selected inside a window gets. The highlight menu manager's shape,
-- with one row more: until the reader changes the list it follows the
-- Minimal Popup's actions (Translate first), and that row says so and takes
-- the list back to following.
-- ============================================================

function PromptsManager:_buildSelectionMenuItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local marks = ActionService.listIndicatorOpts(self.plugin, features)
    local all_actions, following = self.plugin.action_service:getAllHighlightActionsWithSelectionMenuState()
    local menu_count = 0
    local menu_items = {}

    table.insert(menu_items, {
        text = _("✓ = in menu | Tap = toggle | Hold = move | ☰ = navigate"),
        dim = true,
        callback = function() end,
    })
    -- What the list follows (B904): the Minimal Popup's actions (as shipped),
    -- the highlight menu's, or neither row ticked: the menu's own list
    local function followRow(which, text)
        table.insert(menu_items, {
            text = (following == which and "✓ " or "  ") .. text,
            follow_row = which,
            callback = function()
                if following == which then
                    -- the same rows, as the reader's own list from here on
                    local list = self.plugin.action_service:getSelectionMenuActions()
                    self.plugin.action_service:setSelectionMenuActions(list)
                    self:_selectionMenuChanged()
                else
                    self:_followForSelectionMenu(which)
                end
            end,
        })
    end
    followRow("popup", _("Follow the Minimal Popup's actions"))
    followRow("highlight", _("Follow the highlight menu's actions"))

    for _idx, item in ipairs(all_actions) do
        local action = item.action
        if item.in_menu then menu_count = menu_count + 1 end
        local prefix = item.in_menu and "✓ " or "  "
        local position = item.in_menu and string.format("[%d] ", item.menu_position) or ""
        local source_indicator = ""
        if action.source == "ui" then source_indicator = " ★"
        elseif action.source == "config" then source_indicator = " ◆" end
        -- "Chat/Action" is a row of the menu, no action: it opens the
        -- input window on the selection. Its tick is its own switch.
        local name = action.menu_row and _("Chat/Action")
            or (ActionService.getActionDisplayText(action, features, marks) .. source_indicator .. dynamicSuffix(action))
        if action.menu_row then action.text = name end

        table.insert(menu_items, {
            text = prefix .. position .. name,
            action = action,
            in_menu = item.in_menu,
            menu_position = item.menu_position,
            bold = (item.in_menu and action.id == bold_id),
            callback = function()
                self.plugin.action_service:toggleSelectionMenuAction(action.id)
                self:_selectionMenuChanged()
            end,
        })
    end
    return menu_items, menu_count
end

-- After a write: the plugin's configuration follows, the list is drawn again
function PromptsManager:_selectionMenuChanged(bold_id)
    if self.plugin.updateConfigFromSettings then self.plugin:updateConfigFromSettings() end
    UIManager:nextTick(function() self:_refreshSelectionMenu(bold_id) end)
end

-- A tap on a follow row that is not ticked (B904). Where the reader has a
-- list or an order of their own for this menu it goes, so it asks first;
-- from one followed list to the other with nothing of theirs to drop, it
-- switches at once.
function PromptsManager:_followForSelectionMenu(which)
    local service = self.plugin.action_service
    local features = self.plugin.settings:readSetting("features") or {}
    local _list, following = service:getSelectionMenuActions()
    if following and type(features.selection_menu_order) ~= "table" then
        service:setSelectionMenuFollows(which)
        self:_selectionMenuChanged()
        return
    end
    if which ~= "highlight" then return self:_followPopupForSelectionMenu() end
    local self_ref = self
    self:_confirmAndReset(
        _("Follow the highlight menu's actions?\n\nThe selection menu then offers the highlight menu's actions in its order, whatever that list holds. Your own selection and order for this menu are dropped."),
        function()
            service:setSelectionMenuFollows("highlight")
            if self_ref.plugin.updateConfigFromSettings then self_ref.plugin:updateConfigFromSettings() end
        end,
        "selection_menu_manager", function() self_ref:showSelectionMenuManager() end)
end

-- Back to following the Minimal Popup's actions: the reader's own list and
-- its order go, so it asks first
function PromptsManager:_followPopupForSelectionMenu()
    local self_ref = self
    self:_confirmAndReset(
        _("Follow the Minimal Popup's actions again?\n\nThe selection menu then offers Translate and the actions of the Minimal Popup's list, whatever that list holds. Your own selection and order for this menu are dropped."),
        function()
            self_ref.plugin.action_service:setSelectionMenuActions(nil)
            if self_ref.plugin.updateConfigFromSettings then self_ref.plugin:updateConfigFromSettings() end
        end,
        "selection_menu_manager", function() self_ref:showSelectionMenuManager() end)
end

function PromptsManager:_refreshSelectionMenu(bold_id)
    if not self.selection_menu_manager then return end
    local menu_items, menu_count = self:_buildSelectionMenuItems(bold_id)
    self.selection_menu_manager:switchItemTable(
        T(_("Selection Menu (%1 enabled)"), menu_count), menu_items, -1)
end

function PromptsManager:showSelectionMenuManager()
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{ text = _("Action service not available.") })
        return
    end

    local menu_items, menu_count = self:_buildSelectionMenuItems()
    local self_ref = self
    self.selection_menu_manager = Menu:new{
        title = T(_("Selection Menu (%1 enabled)"), menu_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "selection_menu_manager"
            local buttons = self_ref:_managerNavButtons(from)
            table.insert(buttons,
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_followPopupForSelectionMenu()
                end }})
            self_ref:_showAnchoredMenu(self_ref.selection_menu_manager, buttons)
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            if not menu_item then return end
            if menu_item.follow_row then
                UIManager:show(InfoMessage:new{
                    text = menu_item.follow_row == "highlight"
                        and _("While this is ticked, the selection menu offers the highlight menu's actions in its order, whatever that list holds. Left out: Switch model and the other buttons that are no actions, Generate Image and actions that need something typed. Look up in X-Ray keeps its own row in this menu. Moving a row keeps it ticked: the order is yours. Adding or removing an action makes the list this menu's own.")
                        or _("While this is ticked, the selection menu offers Translate and whatever the Minimal Popup's own list holds. Moving a row keeps it ticked: the order is yours. Adding or removing an action makes the list this menu's own."),
                })
                return
            end
            if not menu_item.action then return end
            if menu_item.in_menu then
                self_ref:_refreshSelectionMenu(menu_item.action.id)
                local service = self_ref.plugin.action_service
                local move_fn = function(id, dir)
                    service:moveSelectionMenuAction(id, dir)
                    if self_ref.plugin.updateConfigFromSettings then self_ref.plugin:updateConfigFromSettings() end
                end
                local function find_pos(target_id)
                    local total, pos = 0, nil
                    for _i, a in ipairs((service:getAllHighlightActionsWithSelectionMenuState())) do
                        if a.in_menu then
                            total = total + 1
                            if a.action.id == target_id then pos = a.menu_position end
                        end
                    end
                    return pos, total
                end
                local function reshow(moved_id)
                    self_ref:_refreshSelectionMenu(moved_id)
                    local pos, total = find_pos(moved_id)
                    if pos then
                        self_ref:showOrderItemOptions(moved_id, pos, total,
                            move_fn, reshow, function() self_ref:_refreshSelectionMenu() end)
                    end
                end
                local pos, total = find_pos(menu_item.action.id)
                if pos then
                    self_ref:showOrderItemOptions(menu_item.action.id, pos, total,
                        move_fn, reshow, function() self_ref:_refreshSelectionMenu() end)
                end
            else
                if menu_item.action.menu_row then
                    UIManager:show(InfoMessage:new{
                        text = _("Chat/Action\n\nOpens the input window on the selected text: type a question or pick an action. The chat is saved with the book the window belongs to.\n\nTap to add it to the selection menu."),
                        timeout = 5,
                    })
                    return
                end
                UIManager:show(InfoMessage:new{
                    text = string.format("%s\n\nSource: %s\n\nTap to add to the selection menu.",
                        menu_item.action.text or menu_item.action.id,
                        menu_item.action.source or "builtin"),
                    timeout = 3,
                })
            end
        end,
    }
    UIManager:show(self.selection_menu_manager)
end

-- ============================================================
-- Quick Actions Panel Manager
-- ============================================================

function PromptsManager:_buildQuickActionsItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local marks = ActionService.listIndicatorOpts(self.plugin, features)
    local all_actions = self.plugin.action_service:getAllBookActionsWithQuickActionsState()
    local quick_count = 0
    local menu_items = {}

    table.insert(menu_items, {
        text = _("✓ = in panel | Tap = toggle | Hold = move | ☰ = navigate"),
        dim = true,
        callback = function() end,
    })

    for _idx, item in ipairs(all_actions) do
        local action = item.action
        if item.in_quick_actions then quick_count = quick_count + 1 end
        local prefix = item.in_quick_actions and "✓ " or "  "
        local position = item.in_quick_actions and string.format("[%d] ", item.quick_actions_position) or ""
        local source_indicator = ""
        if action.source == "ui" then source_indicator = " ★"
        elseif action.source == "config" then source_indicator = " ◆" end

        table.insert(menu_items, {
            text = prefix .. position .. ActionService.getActionDisplayText(action, features, marks) .. source_indicator .. dynamicSuffix(action),
            action = action,
            in_quick_actions = item.in_quick_actions,
            quick_actions_position = item.quick_actions_position,
            bold = (item.in_quick_actions and action.id == bold_id),
            callback = function()
                self.plugin.action_service:toggleQuickAction(action.id)
                UIManager:nextTick(function() self:_refreshQuickActionsMenu() end)
            end,
        })
    end
    return menu_items, quick_count
end

function PromptsManager:_refreshQuickActionsMenu(bold_id)
    if not self.quick_actions_menu then return end
    local menu_items, quick_count = self:_buildQuickActionsItems(bold_id)
    self.quick_actions_menu:switchItemTable(
        T(_("QA Panel Actions (%1 enabled)"), quick_count), menu_items, -1)
end

function PromptsManager:showQuickActionsManager(on_close_callback)
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{ text = _("Action service not available.") })
        return
    end

    local all_actions = self.plugin.action_service:getAllBookActionsWithQuickActionsState()
    if #all_actions == 0 then
        UIManager:show(InfoMessage:new{ text = _("No book actions available.") })
        return
    end

    local menu_items, quick_count = self:_buildQuickActionsItems()
    local self_ref = self
    self.quick_actions_menu = Menu:new{
        title = T(_("QA Panel Actions (%1 enabled)"), quick_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "quick_actions_menu"
            local buttons = self_ref:_managerNavButtons(from)
            table.insert(buttons,
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset Quick Actions panel?\n\nThis restores the default actions shown in the Quick Actions menu.\n\nYour actions (custom and built-in) are preserved."),
                        function() self_ref.plugin:resetQuickActions() end,
                        from, function() self_ref:showQuickActionsManager(on_close_callback) end)
                end }})
            self_ref:_showAnchoredMenu(self_ref.quick_actions_menu, buttons)
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            if menu_item and menu_item.action then
                if menu_item.in_quick_actions then
                    self_ref:_refreshQuickActionsMenu(menu_item.action.id)
                    local move_fn = function(id, dir) self_ref.plugin.action_service:moveQuickAction(id, dir) end
                    local function find_pos(target_id)
                        local all = self_ref.plugin.action_service:getAllBookActionsWithQuickActionsState()
                        local total, pos = 0, nil
                        for _i, a in ipairs(all) do
                            if a.in_quick_actions then
                                total = total + 1
                                if a.action.id == target_id then pos = a.quick_actions_position end
                            end
                        end
                        return pos, total
                    end
                    local function reshow(moved_id)
                        self_ref:_refreshQuickActionsMenu(moved_id)
                        local pos, total = find_pos(moved_id)
                        if pos then
                            self_ref:showOrderItemOptions(moved_id, pos, total,
                                move_fn, reshow, function() self_ref:_refreshQuickActionsMenu() end)
                        end
                    end
                    local pos, total = find_pos(menu_item.action.id)
                    if pos then
                        self_ref:showOrderItemOptions(menu_item.action.id, pos, total,
                            move_fn, reshow, function() self_ref:_refreshQuickActionsMenu() end)
                    end
                else
                    UIManager:show(InfoMessage:new{
                        text = string.format("%s\n\nSource: %s\n\nTap to add to Quick Actions panel.",
                            menu_item.action.text or menu_item.action.id,
                            menu_item.action.source or "builtin"),
                        timeout = 3,
                    })
                end
            end
        end,
        close_callback = on_close_callback,
    }
    self.quick_actions_menu.onMenuSelect = _sortingMenuOnSelect
    UIManager:show(self.quick_actions_menu)
end

-- ============================================================
-- QA Utilities Manager
-- ============================================================

function PromptsManager:_buildQaUtilitiesItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local order = self.plugin.action_service:getQaUtilitiesOrder()
    local enabled_count = 0
    local menu_items = {}

    table.insert(menu_items, {
        text = _("✓ = visible | Tap = toggle | Hold = move | ☰ = navigate"),
        dim = true,
        callback = function() end,
    })

    for pos, util_id in ipairs(order) do
        local enabled = features["qa_show_" .. util_id]
        if enabled == nil then
            for _i, u in ipairs(Constants.QUICK_ACTION_UTILITIES) do
                if u.id == util_id then enabled = u.default; break end
            end
        end
        if enabled then enabled_count = enabled_count + 1 end

        local prefix = enabled and "✓ " or "  "
        local position = string.format("[%d] ", pos)
        local display_text = Constants.getQuickActionUtilityText(util_id, _) or util_id

        table.insert(menu_items, {
            text = prefix .. position .. display_text,
            util_id = util_id,
            position = pos,
            enabled = enabled,
            bold = (util_id == bold_id),
            callback = function()
                local f = self.plugin.settings:readSetting("features") or {}
                f["qa_show_" .. util_id] = not enabled
                self.plugin.settings:saveSetting("features", f)
                self.plugin.settings:flush()
                UIManager:nextTick(function() self:_refreshQaUtilitiesMenu() end)
            end,
        })
    end
    return menu_items, enabled_count
end

function PromptsManager:_refreshQaUtilitiesMenu(bold_id)
    if not self.qa_utilities_menu then return end
    local menu_items, enabled_count = self:_buildQaUtilitiesItems(bold_id)
    self.qa_utilities_menu:switchItemTable(
        T(_("QA Panel Utilities (%1 visible)"), enabled_count), menu_items, -1)
end

function PromptsManager:showQaUtilitiesManager(restore_page, on_close_callback)
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{ text = _("Action service not available.") })
        return
    end

    local menu_items, enabled_count = self:_buildQaUtilitiesItems()
    local self_ref = self
    self.qa_utilities_menu = Menu:new{
        title = T(_("QA Panel Utilities (%1 visible)"), enabled_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "qa_utilities_menu"
            local buttons = self_ref:_managerNavButtons(from)
            table.insert(buttons,
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset QA panel utilities to defaults?\n\nThis restores the default order and visibility of utility buttons."),
                        function() self_ref.plugin:resetQaUtilities() end,
                        from, function() self_ref:showQaUtilitiesManager(nil, on_close_callback) end)
                end }})
            self_ref:_showAnchoredMenu(self_ref.qa_utilities_menu, buttons)
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            if menu_item and menu_item.util_id then
                self_ref:_refreshQaUtilitiesMenu(menu_item.util_id)
                local move_fn = function(id, dir) self_ref.plugin.action_service:moveQaUtility(id, dir) end
                local function reshow(moved_id)
                    self_ref:_refreshQaUtilitiesMenu(moved_id)
                    local new_order = self_ref.plugin.action_service:getQaUtilitiesOrder()
                    for i, id in ipairs(new_order) do
                        if id == moved_id then
                            self_ref:showOrderItemOptions(moved_id, i, #new_order,
                                move_fn, reshow, function() self_ref:_refreshQaUtilitiesMenu() end)
                            break
                        end
                    end
                end
                local cur_order = self_ref.plugin.action_service:getQaUtilitiesOrder()
                self_ref:showOrderItemOptions(
                    menu_item.util_id, menu_item.position, #cur_order,
                    move_fn, reshow, function() self_ref:_refreshQaUtilitiesMenu() end)
            end
        end,
        close_callback = on_close_callback,
    }
    self.qa_utilities_menu.onMenuSelect = _sortingMenuOnSelect
    UIManager:show(self.qa_utilities_menu)
    if restore_page and restore_page > 1 then
        self.qa_utilities_menu:onGotoPage(restore_page)
    end
end

-- ============================================================
-- QS Items Manager
-- ============================================================

-- Build the item table for QS Items Manager.
-- bold_id: optional item_id to render bold (currently being moved).
function PromptsManager:_buildQsMenuItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local order = self.plugin.action_service:getQsItemsOrder()

    local enabled_count = 0
    local menu_items = {}

    -- Help text item
    table.insert(menu_items, {
        text = _("✓ = visible | Tap = toggle | Hold = move | ☰ = navigate"),
        dim = true,
        callback = function() end,
    })

    for pos, item_id in ipairs(order) do
        local enabled = features["qs_show_" .. item_id]
        if enabled == nil then enabled = true end
        if enabled then enabled_count = enabled_count + 1 end

        local prefix = enabled and "✓ " or "  "
        local position = string.format("[%d] ", pos)
        local display_text = Constants.getQsItemText(item_id, _)
        local dynamic = Constants.QS_DYNAMIC_ITEMS[item_id]
        if dynamic then
            display_text = display_text .. " " .. _("(dynamic)")
        end

        table.insert(menu_items, {
            text = prefix .. position .. display_text,
            item_id = item_id,
            position = pos,
            enabled = enabled,
            bold = (item_id == bold_id),
            callback = function()
                -- Toggle visibility
                local f = self.plugin.settings:readSetting("features") or {}
                f["qs_show_" .. item_id] = not enabled
                self.plugin.settings:saveSetting("features", f)
                self.plugin.settings:flush()
                -- Defer: switchItemTable from within a MenuItem tap handler
                -- destroys the MenuItem while it's still processing the event.
                UIManager:nextTick(function()
                    self:_refreshQsItemsMenu()
                end)
            end,
        })
    end

    return menu_items, enabled_count
end

-- Refresh the QS Items menu in-place (no close/reopen).
-- bold_id: optional item_id to render bold.
function PromptsManager:_refreshQsItemsMenu(bold_id)
    if not self.qs_items_menu then return end
    local menu_items, enabled_count = self:_buildQsMenuItems(bold_id)
    -- itemnumber=-1 preserves current page (bypasses page-setting logic)
    self.qs_items_menu:switchItemTable(
        T(_("QS Panel Items (%1 visible)"), enabled_count),
        menu_items, -1)
end

function PromptsManager:showQsItemsManager(restore_page, on_close_callback)
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{
            text = _("Action service not available."),
        })
        return
    end

    local menu_items, enabled_count = self:_buildQsMenuItems()

    local self_ref = self
    self.qs_items_menu = Menu:new{
        title = T(_("QS Panel Items (%1 visible)"), enabled_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "qs_items_menu"
            local buttons = self_ref:_managerNavButtons(from)
            table.insert(buttons,
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset QS panel items to defaults?\n\nThis restores the default order and visibility of Quick Settings items."),
                        function() self_ref.plugin:resetQsItems() end,
                        from, function() self_ref:showQsItemsManager(nil, on_close_callback) end)
                end }})
            self_ref:_showAnchoredMenu(self_ref.qs_items_menu, buttons)
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            if menu_item and menu_item.item_id then
                -- Bold the held item immediately
                self_ref:_refreshQsItemsMenu(menu_item.item_id)
                local current_order = self_ref.plugin.action_service:getQsItemsOrder()
                local move_fn = function(id, direction) self_ref.plugin.action_service:moveQsItem(id, direction) end
                local function reshow(moved_id)
                    self_ref:_refreshQsItemsMenu(moved_id)
                    local new_order = self_ref.plugin.action_service:getQsItemsOrder()
                    for i, id in ipairs(new_order) do
                        if id == moved_id then
                            self_ref:showOrderItemOptions(moved_id, i, #new_order,
                                move_fn, reshow, function() self_ref:_refreshQsItemsMenu() end)
                            break
                        end
                    end
                end
                local dismiss_fn = function() self_ref:_refreshQsItemsMenu() end
                self_ref:showOrderItemOptions(
                    menu_item.item_id, menu_item.position, #current_order,
                    move_fn, reshow, dismiss_fn)
            end
        end,
        close_callback = on_close_callback,
    }
    self.qs_items_menu.onMenuSelect = _sortingMenuOnSelect
    UIManager:show(self.qs_items_menu)
    if restore_page and restore_page > 1 then
        self.qs_items_menu:onGotoPage(restore_page)
    end
end

-- Shared hold options for ordered items — persistent ↑/↓ arrows.
-- No title, shrinks to fit. Tap outside to dismiss (calls dismiss_fn).
-- reshow_fn(item_id): refreshes parent menu in-place and re-shows this dialog.
-- dismiss_fn: called when user taps outside to close (e.g. unbold item).
-- extra: a manager's own rows under the arrows ({ { text, callback } }; a
-- tap closes this dialog, then runs the row), e.g. the Anki columns' Rename.
function PromptsManager:showOrderItemOptions(item_id, index, total, move_fn, reshow_fn, dismiss_fn, extra)
    if total <= 1 then return end

    local at_top = index <= 1
    local at_bottom = index >= total
    local buttons = { {
        {
            text = "\u{2191}",
            enabled = not at_top,
            callback = function()
                move_fn(item_id, "up")
                UIManager:close(self.order_options_dialog)
                reshow_fn(item_id)
            end,
        },
        {
            text = "\u{2193}",
            enabled = not at_bottom,
            callback = function()
                move_fn(item_id, "down")
                UIManager:close(self.order_options_dialog)
                reshow_fn(item_id)
            end,
        },
    } }
    for _idx, row in ipairs(extra or {}) do
        buttons[#buttons + 1] = { {
            text = row.text,
            callback = function()
                UIManager:close(self.order_options_dialog)
                row.callback()
            end,
        } }
    end
    self.order_options_dialog = ButtonDialog:new{
        buttons = buttons,
        shrink_unneeded_width = true,
        tap_close_callback = dismiss_fn,
    }
    UIManager:show(self.order_options_dialog)
end

-- ============================================================
-- Anki Columns Manager (B789)
-- ============================================================

-- The columns of the file for Anki (koassistant/chat/anki_export.lua): which
-- ones are in the file, in which order and under which names, one setup for
-- all books. A list like the panels' own: a tap ticks, a hold moves, and here
-- also names. Not one of the action menus, so its ☰ has no carousel.
function PromptsManager:_ankiColumns()
    local features = self.plugin.settings:readSetting("features") or {}
    return require("koassistant.chat.anki_export").columns(features)
end

function PromptsManager:_saveAnkiColumns(columns)
    local f = self.plugin.settings:readSetting("features") or {}
    f.anki_columns = require("koassistant.chat.anki_export").storedColumns(columns)
    -- the three names of the setting before the list are in the list now
    f.anki_column_names = nil
    self.plugin.settings:saveSetting("features", f)
    self.plugin.settings:flush()
    if self.plugin.updateConfigFromSettings then self.plugin:updateConfigFromSettings() end
end

function PromptsManager:_buildAnkiColumnItems(bold_id)
    local AnkiExport = require("koassistant.chat.anki_export")
    local columns = self:_ankiColumns()
    local in_file = 0
    local menu_items = { {
        text = _("✓ = in the file | Tap = toggle | Hold = move, rename"),
        dim = true,
        callback = function() end,
    } }
    for pos, column in ipairs(columns) do
        local position = ""
        if column.on then
            in_file = in_file + 1
            position = string.format("[%d] ", in_file)
        end
        table.insert(menu_items, {
            text = (column.on and "✓ " or "  ") .. position .. column.name,
            -- what the column holds, whatever it is called
            mandatory = AnkiExport.holds(column.id),
            mandatory_dim = true,
            column_id = column.id,
            position = pos,
            bold = (column.id == bold_id),
            callback = function()
                local changed, why = AnkiExport.toggled(self:_ankiColumns(), column.id)
                if not changed then
                    if why == "last" then
                        UIManager:show(InfoMessage:new{ text = _("The file needs at least one column."), timeout = 3 })
                    end
                    return
                end
                self:_saveAnkiColumns(changed)
                -- Defer: switchItemTable from within a MenuItem tap handler
                -- destroys the MenuItem while it's still processing the event.
                UIManager:nextTick(function() self:_refreshAnkiColumnsMenu() end)
            end,
        })
    end
    return menu_items, in_file, #columns
end

function PromptsManager:_refreshAnkiColumnsMenu(bold_id)
    if not self.anki_columns_menu then return end
    local menu_items, in_file = self:_buildAnkiColumnItems(bold_id)
    self.anki_columns_menu:switchItemTable(T(_("Anki Columns (%1 in the file)"), in_file), menu_items, -1)
end

-- A column's name: the box, with the name refused in it when the file cannot carry it
function PromptsManager:_renameAnkiColumn(column_id)
    local AnkiExport = require("koassistant.chat.anki_export")
    local self_ref = self
    local current, own
    for i, id in ipairs(AnkiExport.IDS) do
        if id == column_id then own = AnkiExport.COLUMNS[i] end
    end
    for _idx, column in ipairs(self:_ankiColumns()) do
        if column.id == column_id then current = column.name end
    end
    if not (current and own) then return end
    local function save(name)
        local changed, why = AnkiExport.renamed(self_ref:_ankiColumns(), column_id, name)
        if not changed then
            UIManager:show(InfoMessage:new{
                text = why == "twice" and _("Another column has this name. Each column needs a name of its own.")
                    or _("A name cannot be empty or hold a quotation mark."),
                timeout = 4,
            })
            return false
        end
        self_ref:_saveAnkiColumns(changed)
        return true
    end
    local dialog
    dialog = InputDialog:new{
        title = T(_("Column Name: %1"), own),
        description = T(_("This column holds %1. Give it the name of your note type's field and Anki fills that field with no mapping."), AnkiExport.holds(column_id)),
        input = current,
        buttons = { {
            {
                text = _("Cancel"),
                id = "close",
                callback = function()
                    UIManager:close(dialog)
                    self_ref:_refreshAnkiColumnsMenu()
                end,
            },
            {
                text = _("Default"),
                callback = function()
                    if save(own) then
                        UIManager:close(dialog)
                        self_ref:_refreshAnkiColumnsMenu()
                    end
                end,
            },
            {
                text = _("Save"),
                is_enter_default = true,
                callback = function()
                    if save(dialog:getInputText()) then
                        UIManager:close(dialog)
                        self_ref:_refreshAnkiColumnsMenu()
                    end
                end,
            },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function PromptsManager:showAnkiColumnsManager(on_close_callback)
    local menu_items, in_file = self:_buildAnkiColumnItems()
    local self_ref = self
    self.anki_columns_menu = Menu:new{
        title = T(_("Anki Columns (%1 in the file)"), in_file),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            self_ref:_showAnchoredMenu(self_ref.anki_columns_menu, {
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset the Anki columns to defaults?\n\nThis restores the columns' own names, their order, and which ones are in the file."),
                        function() self_ref:_saveAnkiColumns(require("koassistant.chat.anki_export").columns({})) end,
                        "anki_columns_menu", function() self_ref:showAnkiColumnsManager(on_close_callback) end)
                end }},
            })
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            if not (menu_item and menu_item.column_id) then return end
            local AnkiExport = require("koassistant.chat.anki_export")
            self_ref:_refreshAnkiColumnsMenu(menu_item.column_id)
            local move_fn = function(id, direction)
                self_ref:_saveAnkiColumns(AnkiExport.moved(self_ref:_ankiColumns(), id, direction))
            end
            local dismiss_fn = function() self_ref:_refreshAnkiColumnsMenu() end
            local function options(id)
                local columns = self_ref:_ankiColumns()
                for i, column in ipairs(columns) do
                    if column.id == id then
                        self_ref:showOrderItemOptions(id, i, #columns, move_fn, function(moved_id)
                            self_ref:_refreshAnkiColumnsMenu(moved_id)
                            options(moved_id)
                        end, dismiss_fn, {
                            { text = _("Rename…"), callback = function() self_ref:_renameAnkiColumn(id) end },
                        })
                        break
                    end
                end
            end
            options(menu_item.column_id)
        end,
        close_callback = on_close_callback,
    }
    self.anki_columns_menu.onMenuSelect = _sortingMenuOnSelect
    UIManager:show(self.anki_columns_menu)
end

-- ============================================================
-- Button List Managers (B943, B744)
-- ============================================================

-- A list that picks which of a surface's buttons stand on it and in which
-- order, one setup for all books. A list like the Anki columns': a tap
-- ticks, a hold moves. What is not ticked is a row of that surface's More….
-- ONE manager for every such list (an X-Ray entry's page, a window's row),
-- each a spec:
--   field        where the open list is kept on this manager (self[field])
--   title(n)     the list's title with n buttons ticked
--   help, foot   the grey first and last line (a string, or a function for
--                words that follow one of the list's own dials)
--   all()        every id the list can hold: the order of the unticked ones
--   ids()        the ticked ids in their order
--   save(ids)    stores them
--   words(id)    a button's name, and what it is for
--   locked       { [id] = why }: a tap on that row says why and changes nothing
--   tail         { [id] = true }: the buttons that close the list as shipped
--                (More…, Close); a newly ticked button goes before them
--   reset_text   the question before Reset to defaults
--   reset()      stores the list as shipped
--   dials()      the list's own settings, as rows under the buttons:
--                { { text = ..., hint = ..., callback = function() end } };
--                a tap runs the callback, then the list is drawn again
--   carousel     true = its ☰ has the rows that lead to the other lists of
--                what stands where (_managerNavButtons)
--   list         for that menu: which of several lists on one field this is

-- The ticked ids after a tap on one button's row: a ticked button leaves
-- the list, any other becomes its last, or the last before the buttons that
-- close the list (`tail`), one of those excepted
local function buttonListToggled(ids, id, tail)
    local out, was_on = {}, false
    for _idx, v in ipairs(ids) do
        if v == id then was_on = true else out[#out + 1] = v end
    end
    if not was_on then
        local at = #out + 1
        if tail and not tail[id] then
            while at > 1 and tail[out[at - 1]] do at = at - 1 end
        end
        table.insert(out, at, id)
    end
    return out
end

-- Those ids with one moved a place up or down
local function buttonListMoved(ids, id, direction)
    local out = {}
    for i, v in ipairs(ids) do out[i] = v end
    for i, v in ipairs(out) do
        if v == id then
            local j = direction == "up" and i - 1 or i + 1
            if out[j] then out[i], out[j] = out[j], out[i] end
            break
        end
    end
    return out
end

-- A spec's words: its own string, or what its function says now
local function buttonListWords(value)
    if type(value) == "function" then return value() end
    return value
end

function PromptsManager:_buildButtonListItems(spec, bold_id)
    local ids = spec.ids()
    local place = {}
    for pos, id in ipairs(ids) do place[id] = pos end
    local menu_items = { {
        text = buttonListWords(spec.help),
        dim = true,
        callback = function() end,
    } }
    local function line(id)
        local name, holds = spec.words(id)
        table.insert(menu_items, {
            text = (place[id] and string.format("✓ [%d] ", place[id]) or "  ") .. name,
            mandatory = holds,
            mandatory_dim = true,
            button_id = id,
            bold = (id == bold_id),
            callback = function()
                local why = spec.locked and spec.locked[id]
                if why then
                    UIManager:show(InfoMessage:new{ text = why, timeout = 4 })
                    return
                end
                spec.save(buttonListToggled(spec.ids(), id, spec.tail))
                -- Defer: switchItemTable from within a MenuItem tap handler
                -- destroys the MenuItem while it's still processing the event.
                UIManager:nextTick(function() self:_refreshButtonList(spec) end)
            end,
        })
    end
    -- the ticked buttons in their order, then the others
    for _idx, id in ipairs(ids) do line(id) end
    for _idx, id in ipairs(spec.all()) do
        if not place[id] then line(id) end
    end
    for _idx, dial in ipairs(spec.dials and spec.dials() or {}) do
        table.insert(menu_items, {
            text = dial.text,
            mandatory = dial.hint,
            mandatory_dim = true,
            callback = function()
                dial.callback()
                UIManager:nextTick(function() self:_refreshButtonList(spec) end)
            end,
        })
    end
    table.insert(menu_items, {
        text = buttonListWords(spec.foot),
        dim = true,
        callback = function() end,
    })
    return menu_items, #ids
end

function PromptsManager:_refreshButtonList(spec, bold_id)
    if not self[spec.field] then return end
    local menu_items, ticked = self:_buildButtonListItems(spec, bold_id)
    self[spec.field]:switchItemTable(spec.title(ticked), menu_items, -1)
end

function PromptsManager:showButtonListManager(spec, on_close_callback)
    local menu_items, ticked = self:_buildButtonListItems(spec)
    local self_ref = self
    self[spec.field] = Menu:new{
        title = spec.title(ticked),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local rows = spec.carousel and self_ref:_managerNavButtons(spec.field) or {}
            table.insert(rows, {{ text = _("Reset to defaults"), align = "left", callback = function()
                self_ref:_confirmAndReset(spec.reset_text, spec.reset, spec.field,
                    function() self_ref:showButtonListManager(spec, on_close_callback) end)
            end }})
            self_ref:_showAnchoredMenu(self_ref[spec.field], rows)
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            if not (menu_item and menu_item.button_id) then return end
            local function options(id)
                local ids = spec.ids()
                for i, v in ipairs(ids) do
                    if v == id then
                        self_ref:showOrderItemOptions(id, i, #ids, function(moved, direction)
                            spec.save(buttonListMoved(spec.ids(), moved, direction))
                        end, function(moved_id)
                            self_ref:_refreshButtonList(spec, moved_id)
                            options(moved_id)
                        end, function() self_ref:_refreshButtonList(spec) end)
                        break
                    end
                end
            end
            -- (a button that is not ticked has no place to move from, and
            -- one alone has nowhere to move)
            local ids = spec.ids()
            local ticked_now = false
            for _idx, v in ipairs(ids) do
                if v == menu_item.button_id then ticked_now = true end
            end
            if not ticked_now or #ids < 2 then return end
            self_ref:_refreshButtonList(spec, menu_item.button_id)
            options(menu_item.button_id)
        end,
        close_callback = on_close_callback,
        koa_leave = on_close_callback,
        koa_list = spec.list,
    }
    self[spec.field].onMenuSelect = _sortingMenuOnSelect
    UIManager:show(self[spec.field])
end

-- Stores some of the reader's settings ({ [key] = value }) and hands them to
-- the running plugin. A cleared one is `false`: a key that is taken out of the
-- settings stays in the running plugin
function PromptsManager:_saveFeatures(values)
    local f = self.plugin.settings:readSetting("features") or {}
    for key, value in pairs(values) do f[key] = value end
    self.plugin.settings:saveSetting("features", f)
    self.plugin.settings:flush()
    if self.plugin.updateConfigFromSettings then self.plugin:updateConfigFromSettings() end
end

function PromptsManager:_saveFeature(key, value)
    self:_saveFeatures({ [key] = value })
end

-- A button's name on an X-Ray entry's page, and what it is for
local function entryButtonWords(id)
    if id == "connections" then return _("Connections"), _("who and what it is tied to") end
    if id == "appearances" then return _("Appearances"), _("chapter by chapter") end
    if id == "history" then return _("History"), _("the entry at each checkpoint") end
    if id == "chat" then return _("Chat about this"), _("ask about the entry") end
    if id == "wiki" then return _("AI Wiki"), _("a longer article") end
    if id == "illustrate" then return _("Illustrate"), _("a picture of the entry") end
    if id == "pictures" then return _("Pictures"), _("the pictures that show it") end
    if id == "highlights" then return _("Your highlights"), _("where you marked the name") end
    if id == "group" then return "→ " .. _("Group"), _("in the group's other books") end
    return tostring(id), ""
end

-- The buttons on an X-Ray entry's page (B943; Constants.xrayEntryButtons)
function PromptsManager:showEntryButtonsManager(on_close_callback)
    local self_ref = self
    self:showButtonListManager({
        field = "entry_buttons_menu",
        carousel = true,
        title = function(n) return T(_("Entry Page Buttons (%1 on the page)"), n) end,
        help = _("✓ = on the page | Tap = toggle | Hold = move | ☰ = navigate"),
        foot = _("What is not ticked is under More… on the page"),
        all = function() return Constants.XRAY_ENTRY_BUTTON_IDS end,
        ids = function()
            return Constants.xrayEntryButtons(self_ref.plugin.settings:readSetting("features") or {})
        end,
        save = function(ids) self_ref:_saveFeature("xray_entry_buttons", ids) end,
        words = entryButtonWords,
        reset_text = _("Reset the entry page's buttons to defaults?\n\nThis restores which buttons are on the page and their order."),
        reset = function() self_ref:_saveFeature("xray_entry_buttons", Constants.xrayEntryButtons({})) end,
    }, on_close_callback)
end

-- The buttons on a window's row (B744; koassistant/ui/window_buttons.lua):
-- the reader's picks stand on the row, as many as fit, and the rest are rows
-- of the window's More…. The list's own dials: Button Rows, one setting for
-- every window that knows a second row, Button Icons, one for all of them, and
-- for a window that goes without a row as shipped (the Minimal Popup) the
-- switch that gives it one.
-- @param list_name string a key of WindowButtons.LISTS
function PromptsManager:showWindowButtonsManager(list_name, on_close_callback)
    local WindowButtons = require("koassistant.ui.window_buttons")
    local list = WindowButtons.LISTS[list_name]
    local self_ref = self
    local function features() return self_ref.plugin.settings:readSetting("features") or {} end
    local function two() return WindowButtons.rowCount(features(), list_name) == 2 end
    local function icons() return WindowButtons.icons(features()) end
    -- The ticked buttons, and which of them a window shows on its row now:
    -- measured on the last such window (nil before one was built), so that a
    -- pick with no room says so on its line. `had` = the buttons that window
    -- has: a ticked one it lacks (Edit, seen from a recap) is not short of room
    local ticked, shown, had = {}, nil, nil
    local function read()
        local f = features()
        local ids = WindowButtons.picked(list_name, f)
        ticked = {}
        for _idx, id in ipairs(ids) do ticked[id] = true end
        shown, had = WindowButtons.onRow(list_name, f)
        return ids
    end
    self:showButtonListManager({
        field = "window_buttons_menu",
        list = list_name,
        carousel = true,
        title = function(n)
            if not shown then return T(_("%1 (%2 ticked)"), WindowButtons.listName(list_name), n) end
            local on_row = 0
            for id in pairs(ticked) do
                if shown[id] then on_row = on_row + 1 end
            end
            return T(two() and _("%1 (%2 on the rows)") or _("%1 (%2 on the row)"),
                WindowButtons.listName(list_name), on_row)
        end,
        help = function()
            return two() and _("✓ = on the rows | Tap = toggle | Hold = move | ☰ = navigate")
                or _("✓ = on the row | Tap = toggle | Hold = move | ☰ = navigate")
        end,
        foot = _("What is not ticked, or does not fit, is under More…"),
        all = function() return WindowButtons.listIds(list_name) end,
        ids = read,
        save = function(ids) self_ref:_saveFeature(list.key, ids) end,
        words = function(id)
            local name, what = WindowButtons.words(id)
            if shown and ticked[id] and had[id] and not shown[id] then
                what = WindowButtons.IN_GEAR[id] and _("no room: in the gear") or _("no room: under More…")
            end
            return WindowButtons.withIcon(id, name, icons()), what
        end,
        locked = { [WindowButtons.MORE] = _("More… stays: it holds every button that is not on the row.") },
        tail = { [WindowButtons.MORE] = true, close = true },
        reset_text = T(_("Reset %1 to defaults?\n\nThis restores which buttons are on the row and their order."),
            WindowButtons.listName(list_name)),
        -- (false, not the shipped list: as shipped follows Button Rows)
        reset = function() self_ref:_saveFeature(list.key, false) end,
        dials = function()
            local out = {}
            if list.shipped_two then
                out[1] = {
                    text = T(_("Button Rows: %1"), two() and _("Two") or _("One")),
                    hint = _("tap to change"),
                    callback = function() self_ref:_saveFeature("window_button_rows", two() and 1 or 2) end,
                }
            end
            if list.switch then
                local on = features()[list.switch] == true
                out[#out + 1] = {
                    text = T(_("Buttons in the Popup: %1"), on and _("On") or _("Off")),
                    hint = _("tap to change"),
                    callback = function() self_ref:_saveFeature(list.switch, not on) end,
                }
            end
            out[#out + 1] = {
                text = T(_("Button Icons: %1"), icons() and _("On") or _("Off")),
                hint = _("tap to change"),
                callback = function() self_ref:_saveFeature("window_button_icons", not icons()) end,
            }
            return out
        end,
    }, on_close_callback)
end

-- Which window's buttons, for the carousel: the lists above, and the X-Ray
-- entry page's. A submenu of the list it was opened from, whose own row is
-- greyed.
-- @param opts table { anchor_field = the list that is open }
function PromptsManager:showWindowButtonsChooser(opts)
    local WindowButtons = require("koassistant.ui.window_buttons")
    local self_ref = self
    local from = opts.anchor_field
    local host = self[from]
    local open_now = from == "entry_buttons_menu" and "entry" or from == "window_buttons_menu" and host.koa_list
    if self._anchored_menu then
        UIManager:close(self._anchored_menu)
        self._anchored_menu = nil
    end
    local chooser
    local rows = {}
    local function row(name, label, show)
        rows[#rows + 1] = { {
            text = label,
            align = "left",
            enabled = name ~= open_now,
            callback = function()
                UIManager:close(chooser)
                self_ref:_navigateToManager(from, show, true)
            end,
        } }
    end
    for _idx, name in ipairs(WindowButtons.ORDER) do
        row(name, WindowButtons.listName(name), function(leave) self_ref:showWindowButtonsManager(name, leave) end)
    end
    row("entry", _("Entry Page Buttons"), function(leave) self_ref:showEntryButtonsManager(leave) end)
    chooser = ButtonDialog:new{
        title = _("Window buttons for..."),
        buttons = rows,
        shrink_unneeded_width = true,
        anchor = function() return host.title_bar.left_button.image.dimen, true end,
    }
    UIManager:show(chooser)
end

-- A toolbar button's name, and what it is for
local function toolbarButtonWords(id)
    if id == "domain" then return _("Domain"), _("a field of knowledge") end
    if id == "web_search" then return _("Web search"), _("look things up online") end
    if id == "book_tools" then return _("Text search"), _("look things up in the text") end
    if id == "quick" then return _("Quick controls"), _("short and fast answers") end
    if id == "scope" then return _("Scope & context"), _("the text that goes along") end
    if id == "attach" then return _("Attach"), _("a notebook, a chat, a file…") end
    if id == "spoiler" then return _("Spoiler protection"), _("nothing past your page") end
    if id == Constants.TOOLBAR_SEND then return _("Send"), _("sends what you typed") end
    return tostring(id), ""
end

-- The toolbar's buttons (B744): the row under the box where the reader types,
-- the session chips and Send (Constants.resolveSessionChips). A list of its own
-- kind: a toolbar has no More…, so what is not ticked is not shown. The box a
-- reply is typed in has the same order (ChatGPTViewer.replyRows).
-- @param not_here table|nil { [id] = true }: the chips the window this list was
--   opened from has no use for, which their lines say
function PromptsManager:showToolbarButtonsManager(on_close_callback, not_here)
    local self_ref = self
    local function features() return self_ref.plugin.settings:readSetting("features") or {} end
    self:showButtonListManager({
        field = "toolbar_buttons_menu",
        carousel = true,
        title = function(n) return T(_("Toolbar Buttons (%1 shown)"), n) end,
        help = _("✓ = shown | Tap = toggle | Hold = move | ☰ = navigate"),
        foot = _("The Reply box has the same order, Send on the same side"),
        all = Constants.toolbarIds,
        ids = function()
            local f = features()
            return Constants.resolveSessionChips(f.session_chips, f._dismissed_session_chips)
        end,
        -- (the chips that are off are kept too: one that is in neither list is new
        -- to the reader and is shown)
        save = function(ids)
            local shown, off = {}, {}
            for _idx, id in ipairs(ids) do shown[id] = true end
            for _idx, id in ipairs(Constants.SESSION_CHIP_IDS) do
                if not shown[id] then off[#off + 1] = id end
            end
            self_ref:_saveFeatures({ session_chips = ids, _dismissed_session_chips = off })
        end,
        words = function(id)
            local name, what = toolbarButtonWords(id)
            local sign = Constants.SESSION_CHIP_SIGNS[id]
            if sign then name = Constants.getEmojiText(sign, name, features().enable_emoji_icons == true) end
            if not_here and not_here[id] then what = _("not in this window") end
            return name, what
        end,
        locked = { [Constants.TOOLBAR_SEND] = _("Send stays: it sends what you typed. Hold it to move it.") },
        tail = { [Constants.TOOLBAR_SEND] = true },
        reset_text = _("Reset the toolbar's buttons to defaults?\n\nThis restores which buttons are shown and their order."),
        reset = function() self_ref:_saveFeatures({ session_chips = false, _dismissed_session_chips = {} }) end,
    }, on_close_callback)
end

-- ============================================================
-- File Browser Actions Manager
-- ============================================================

-- The long-press popup's utility buttons (File Browser Items round,
-- 2026-08-13), in POPUP ORDER — the manager mirrors what the reader sees.
-- Each row toggles its features.* boolean (default true, read `~= false`) —
-- the SAME keys the Menus & Buttons ▸ File browser toggles write, so both
-- surfaces stay in sync by construction. `dynamic` = the button also has a
-- content condition (chats/artifacts exist), marked "(dynamic)" in the row;
-- Notebook is dynamic only while its require-existing modifier is on.
local FB_UTILITY_ITEMS = {
    { key = "show_chat_action_in_file_browser", label = function() return _("Chat/Action") end },
    { key = "show_notebook_in_file_browser", label = function() return _("Notebook") end,
      dynamic = function(f) return f.notebook_button_require_existing ~= false end },
    { key = "show_chat_history_in_file_browser", label = function() return _("Chat History") end,
      dynamic = function() return true end },
    { key = "show_artifacts_in_file_browser", label = function() return _("View Artifacts") end,
      dynamic = function() return true end },
    { key = "show_book_hub_in_file_browser",
      label = function() return require("koassistant.books.book_page").pageName() end },
    { key = "show_book_settings_in_file_browser", label = function() return _("Book Settings") end },
    -- (its popup is a folder's, not a book's)
    { key = "show_folder_buttons_in_file_browser", label = function() return _("Buttons for folders") end },
}

function PromptsManager:_buildFileBrowserItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local marks = ActionService.listIndicatorOpts(self.plugin, features)
    local all_actions = self.plugin.action_service:getAllBookActionsWithFileBrowserState()
    local fb_count = 0
    local menu_items = {}

    table.insert(menu_items, {
        text = _("✓ = shown | Tap = toggle | Hold = move (actions) | ☰ = navigate"),
        dim = true,
        callback = function() end,
    })

    -- Utility buttons first — popup order (they precede the actions there too)
    for _idx, u in ipairs(FB_UTILITY_ITEMS) do
        local enabled_now = features[u.key] ~= false
        local text = (enabled_now and "✓ " or "  ") .. u.label()
        if u.dynamic and u.dynamic(features) then
            text = text .. " " .. _("(dynamic)")
        end
        table.insert(menu_items, {
            text = text,
            callback = function()
                local f = self.plugin.settings:readSetting("features") or {}
                -- off = explicit false; on = key absent (default true) — the
                -- schema toggles read the same path either way
                if f[u.key] == false then f[u.key] = nil else f[u.key] = false end
                self.plugin.settings:saveSetting("features", f)
                self.plugin.settings:flush()
                if self.plugin.updateConfigFromSettings then self.plugin:updateConfigFromSettings() end
                UIManager:nextTick(function() self:_refreshFileBrowserMenu() end)
            end,
        })
    end

    table.insert(menu_items, {
        text = _("Actions:"),
        dim = true,
        callback = function() end,
    })

    for _idx, item in ipairs(all_actions) do
        local action = item.action
        if item.in_file_browser then fb_count = fb_count + 1 end
        local prefix = item.in_file_browser and "✓ " or "  "
        local position = item.in_file_browser and string.format("[%d] ", item.file_browser_position) or ""
        local source_indicator = ""
        if action.source == "ui" then source_indicator = " ★"
        elseif action.source == "config" then source_indicator = " ◆" end

        table.insert(menu_items, {
            text = prefix .. position .. ActionService.getActionDisplayText(action, features, marks) .. source_indicator .. dynamicSuffix(action),
            action = action,
            in_file_browser = item.in_file_browser,
            file_browser_position = item.file_browser_position,
            bold = (item.in_file_browser and action.id == bold_id),
            callback = function()
                self.plugin.action_service:toggleFileBrowserAction(action.id)
                UIManager:nextTick(function() self:_refreshFileBrowserMenu() end)
            end,
        })
    end
    return menu_items, fb_count
end

function PromptsManager:_refreshFileBrowserMenu(bold_id)
    if not self.file_browser_menu then return end
    local menu_items, fb_count = self:_buildFileBrowserItems(bold_id)
    self.file_browser_menu:switchItemTable(
        T(_("File Browser Items (%1 actions pinned)"), fb_count), menu_items, -1)
end

function PromptsManager:showFileBrowserActionsManager()
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{ text = _("Action service not available.") })
        return
    end

    local all_actions = self.plugin.action_service:getAllBookActionsWithFileBrowserState()
    if #all_actions == 0 then
        UIManager:show(InfoMessage:new{ text = _("No eligible book actions available.") })
        return
    end

    local menu_items, fb_count = self:_buildFileBrowserItems()
    local self_ref = self
    self.file_browser_menu = Menu:new{
        title = T(_("File Browser Items (%1 actions pinned)"), fb_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "file_browser_menu"
            local buttons = self_ref:_managerNavButtons(from)
            table.insert(buttons,
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset file browser actions to defaults?\n\nThis restores the default actions pinned to the file browser.\n\nYour actions (custom and built-in) are preserved."),
                        function() self_ref.plugin:resetFileBrowserActions() end,
                        from, function() self_ref:showFileBrowserActionsManager() end)
                end }})
            self_ref:_showAnchoredMenu(self_ref.file_browser_menu, buttons)
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            if menu_item and menu_item.action then
                if menu_item.in_file_browser then
                    self_ref:_refreshFileBrowserMenu(menu_item.action.id)
                    local move_fn = function(id, dir) self_ref.plugin.action_service:moveFileBrowserAction(id, dir) end
                    local function find_pos(target_id)
                        local all = self_ref.plugin.action_service:getAllBookActionsWithFileBrowserState()
                        local total, pos = 0, nil
                        for _i, a in ipairs(all) do
                            if a.in_file_browser then
                                total = total + 1
                                if a.action.id == target_id then pos = a.file_browser_position end
                            end
                        end
                        return pos, total
                    end
                    local function reshow(moved_id)
                        self_ref:_refreshFileBrowserMenu(moved_id)
                        local pos, total = find_pos(moved_id)
                        if pos then
                            self_ref:showOrderItemOptions(moved_id, pos, total,
                                move_fn, reshow, function() self_ref:_refreshFileBrowserMenu() end)
                        end
                    end
                    local pos, total = find_pos(menu_item.action.id)
                    if pos then
                        self_ref:showOrderItemOptions(menu_item.action.id, pos, total,
                            move_fn, reshow, function() self_ref:_refreshFileBrowserMenu() end)
                    end
                else
                    UIManager:show(InfoMessage:new{
                        text = string.format("%s\n\nSource: %s\n\nTap to pin to file browser.",
                            menu_item.action.text or menu_item.action.id,
                            menu_item.action.source or "builtin"),
                        timeout = 3,
                    })
                end
            end
        end,
    }
    UIManager:show(self.file_browser_menu)
end

-- ============================================================
-- Dictionary Popup Actions Manager
-- ============================================================

function PromptsManager:_buildDictionaryPopupItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local marks = ActionService.listIndicatorOpts(self.plugin, features)
    local all_actions = self.plugin.action_service:getAllHighlightActionsWithPopupState()
    local popup_count = 0
    local menu_items = {}

    table.insert(menu_items, {
        text = _("✓ = in popup | Tap = toggle | Hold = move | ☰ = navigate"),
        dim = true,
        callback = function() end,
    })

    for _idx, item in ipairs(all_actions) do
        local action = item.action
        if item.in_popup then popup_count = popup_count + 1 end
        local prefix = item.in_popup and "✓ " or "  "
        local position = item.in_popup and string.format("[%d] ", item.popup_position) or ""
        local source_indicator = ""
        if action.source == "ui" then source_indicator = " ★"
        elseif action.source == "config" then source_indicator = " ◆" end

        table.insert(menu_items, {
            text = prefix .. position .. ActionService.getActionDisplayText(action, features, marks) .. source_indicator .. dynamicSuffix(action),
            action = action,
            in_popup = item.in_popup,
            popup_position = item.popup_position,
            bold = (item.in_popup and action.id == bold_id),
            callback = function()
                self.plugin.action_service:toggleDictionaryPopupAction(action.id)
                UIManager:nextTick(function() self:_refreshDictionaryPopupMenu() end)
            end,
        })
    end
    return menu_items, popup_count
end

function PromptsManager:_refreshDictionaryPopupMenu(bold_id)
    if not self.dictionary_popup_menu then return end
    local menu_items, popup_count = self:_buildDictionaryPopupItems(bold_id)
    self.dictionary_popup_menu:switchItemTable(
        T(_("Dictionary Popup (%1 enabled)"), popup_count), menu_items, -1)
end

function PromptsManager:showDictionaryPopupManager()
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{ text = _("Action service not available.") })
        return
    end

    local all_actions = self.plugin.action_service:getAllHighlightActionsWithPopupState()
    if #all_actions == 0 then
        UIManager:show(InfoMessage:new{ text = _("No highlight actions available.") })
        return
    end

    local menu_items, popup_count = self:_buildDictionaryPopupItems()
    local self_ref = self
    self.dictionary_popup_menu = Menu:new{
        title = T(_("Dictionary Popup (%1 enabled)"), popup_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "dictionary_popup_menu"
            local buttons = self_ref:_managerNavButtons(from)
            table.insert(buttons,
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset dictionary popup actions to defaults?\n\nThis restores the default ordering and selection.\n\nYour actions (custom and built-in) are preserved."),
                        function() self_ref.plugin:resetDictionaryPopupActions() end,
                        from, function() self_ref:showDictionaryPopupManager() end)
                end }})
            self_ref:_showAnchoredMenu(self_ref.dictionary_popup_menu, buttons)
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            if menu_item and menu_item.action then
                if menu_item.in_popup then
                    self_ref:_refreshDictionaryPopupMenu(menu_item.action.id)
                    local move_fn = function(id, dir) self_ref.plugin.action_service:moveDictionaryPopupAction(id, dir) end
                    local function find_pos(target_id)
                        local all = self_ref.plugin.action_service:getAllHighlightActionsWithPopupState()
                        local total, pos = 0, nil
                        for _i, a in ipairs(all) do
                            if a.in_popup then
                                total = total + 1
                                if a.action.id == target_id then pos = a.popup_position end
                            end
                        end
                        return pos, total
                    end
                    local function reshow(moved_id)
                        self_ref:_refreshDictionaryPopupMenu(moved_id)
                        local pos, total = find_pos(moved_id)
                        if pos then
                            self_ref:showOrderItemOptions(moved_id, pos, total,
                                move_fn, reshow, function() self_ref:_refreshDictionaryPopupMenu() end)
                        end
                    end
                    local pos, total = find_pos(menu_item.action.id)
                    if pos then
                        self_ref:showOrderItemOptions(menu_item.action.id, pos, total,
                            move_fn, reshow, function() self_ref:_refreshDictionaryPopupMenu() end)
                    end
                else
                    UIManager:show(InfoMessage:new{
                        text = string.format("%s\n\nSource: %s\n\nTap to add to dictionary popup.",
                            menu_item.action.text or menu_item.action.id,
                            menu_item.action.source or "builtin"),
                        timeout = 3,
                    })
                end
            end
        end,
    }
    UIManager:show(self.dictionary_popup_menu)
end

-- ============================================================
-- Input Dialog Actions Manager (Generic for all 4 input contexts)
-- ============================================================

local INPUT_CONTEXT_TITLES = {
    general = _("General Input Actions"),
    book = _("Book Input Actions"),
    -- "Closed Book" over "File Browser" (round 4 2026-08-17): names the
    -- SITUATION (book not open) rather than the surface, and stops colliding
    -- with the File Browser Items manager (the long-press menu)
    book_filebrowser = _("Closed Book Input Actions"),
    highlight = _("Highlight Input Actions"),
    xray_chat = _("X-Ray Chat Actions"),
    library = _("Library Input Actions"),
}

-- Display order for the context chooser. Keep in sync with action_service's
-- INPUT_CONTEXTS (+ the special-cased general): the library context has now
-- been forgotten TWICE by hand-listed context enumerations (see the
-- forEachInputContext comment there) — when adding a context, this list and
-- the titles table above are the only two spots here.
local INPUT_CONTEXT_ORDER = { "book", "book_filebrowser", "highlight", "xray_chat", "library", "general" }

-- Context chooser for the manager carousel (A9 follow-up 2026-08-17): the
-- input managers need a context argument, so the carousel row lands here
-- first. The gear inside each input dialog still jumps straight to its own
-- context's manager. With opts.anchor_field (rounds 2+3: EVERY carousel
-- caller passes its own manager field) it behaves as a submenu of that
-- manager: anchored at its hamburger, host left open until a pick, current
-- context greyed when the host IS an input manager, and the pick swaps
-- managers via _navigateToManager. Without opts (the Settings action row)
-- it shows centered — there is no manager to anchor to there.
function PromptsManager:showInputActionsChooser(opts)
    opts = opts or {}
    local self_ref = self
    local anchor_field = opts.anchor_field
    local host_menu = anchor_field and self[anchor_field] or nil
    local current_ctx = anchor_field == "input_actions_menu" and self._input_actions_ctx or nil
    if self._anchored_menu then
        UIManager:close(self._anchored_menu)
        self._anchored_menu = nil
    end
    local rows = {}
    for _idx, ctx_name in ipairs(INPUT_CONTEXT_ORDER) do
        if ctx_name == current_ctx then
            table.insert(rows, {{
                text = INPUT_CONTEXT_TITLES[ctx_name],
                align = "left", enabled = false,
                callback = function() end,
            }})
        else
            table.insert(rows, {{
                text = INPUT_CONTEXT_TITLES[ctx_name],
                align = "left",
                callback = function()
                    UIManager:close(self_ref._input_ctx_chooser)
                    self_ref._input_ctx_chooser = nil
                    if anchor_field then
                        self_ref:_navigateToManager(anchor_field, function()
                            self_ref:showInputActionsManager(ctx_name)
                        end)
                    else
                        self_ref:showInputActionsManager(ctx_name)
                    end
                end,
            }})
        end
    end
    local dialog_spec = {
        title = _("Input dialog actions for..."),
        buttons = rows,
    }
    if host_menu and host_menu.title_bar and host_menu.title_bar.left_button then
        dialog_spec.shrink_unneeded_width = true
        dialog_spec.anchor = function()
            return host_menu.title_bar.left_button.image.dimen, true
        end
    end
    self._input_ctx_chooser = ButtonDialog:new(dialog_spec)
    UIManager:show(self._input_ctx_chooser)
end

function PromptsManager:_buildInputActionsItems(ctx_name, bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local marks = ActionService.listIndicatorOpts(self.plugin, features)
    local as = self.plugin.action_service
    local is_general = ctx_name == "general"
    local all_actions
    if is_general then
        -- General context uses dedicated general menu API
        local raw = as:getAllGeneralActionsWithMenuState()
        all_actions = {}
        for _idx, item in ipairs(raw) do
            table.insert(all_actions, {
                action = item.action,
                in_input = item.in_menu,
                input_position = item.menu_position,
            })
        end
    else
        all_actions = as:getAllActionsWithInputState(ctx_name)
    end
    local input_count = 0
    local menu_items = {}

    table.insert(menu_items, {
        text = _("✓ = shown | Tap = toggle | Hold = move | ☰ = menu"),
        dim = true,
        callback = function() end,
    })

    for _idx, item in ipairs(all_actions) do
        local action = item.action
        if item.in_input then input_count = input_count + 1 end
        local prefix = item.in_input and "✓ " or "  "
        local position = item.in_input and string.format("[%d] ", item.input_position) or ""
        local source_indicator = ""
        if action.source == "ui" then source_indicator = " ★"
        elseif action.source == "config" then source_indicator = " ◆" end

        table.insert(menu_items, {
            text = prefix .. position .. ActionService.getActionDisplayText(action, features, marks) .. source_indicator .. dynamicSuffix(action),
            action = action,
            in_input = item.in_input,
            input_position = item.input_position,
            bold = (item.in_input and action.id == bold_id),
            callback = function()
                if is_general then
                    as:toggleGeneralMenuAction(action.id)
                else
                    as:toggleInputAction(ctx_name, action.id)
                end
                UIManager:nextTick(function() self:_refreshInputActionsMenu(ctx_name) end)
            end,
        })
    end
    return menu_items, input_count
end

function PromptsManager:_refreshInputActionsMenu(ctx_name, bold_id)
    if not self.input_actions_menu then return end
    local menu_items, input_count = self:_buildInputActionsItems(ctx_name, bold_id)
    local title = INPUT_CONTEXT_TITLES[ctx_name] or _("Input Actions")
    self.input_actions_menu:switchItemTable(
        T(_("%1 (%2 shown)"), title, input_count), menu_items, -1)
end

function PromptsManager:showInputActionsManager(ctx_name, on_close_callback)
    if not self.plugin or not self.plugin.action_service then
        UIManager:show(InfoMessage:new{
            text = _("Action service not available."),
            timeout = 2,
        })
        return
    end

    local is_general = ctx_name == "general"
    -- Which context this manager instance is showing — the carousel's
    -- submenu chooser reads it to dot the current row (round 2 2026-08-17)
    self._input_actions_ctx = ctx_name
    local menu_items, input_count = self:_buildInputActionsItems(ctx_name)
    local self_ref = self
    local title = INPUT_CONTEXT_TITLES[ctx_name] or _("Input Actions")
    local as = self.plugin.action_service

    -- Reset handler differs for general (clears dismissed list) vs other (resetInputActions)
    local reset_callback = function()
        if is_general then
            self_ref.plugin.settings:delSetting("general_menu_actions")
            self_ref.plugin.settings:delSetting("_dismissed_general_menu_actions")
            self_ref.plugin.settings:flush()
        else
            as:resetInputActions(ctx_name)
        end
        self_ref:_refreshInputActionsMenu(ctx_name)
    end

    self.input_actions_menu = Menu:new{
        title = T(_("%1 (%2 shown)"), title, input_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local buttons = self_ref:_managerNavButtons("input_actions_menu")
            table.insert(buttons,
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    if self_ref._anchored_menu then UIManager:close(self_ref._anchored_menu) end
                    UIManager:show(ConfirmBox:new{
                        text = _("Reset input actions to defaults?\n\nThis restores the default ordering and selection."),
                        ok_callback = reset_callback,
                    })
                end }})
            self_ref:_showAnchoredMenu(self_ref.input_actions_menu, buttons)
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        close_callback = on_close_callback,
        onMenuHold = function(_menu_widget, menu_item)
            if menu_item and menu_item.action then
                if not menu_item.in_input or is_general then
                    -- Not in input list, or general context (no reordering) — show info
                    UIManager:show(InfoMessage:new{
                        text = string.format("%s\n\nSource: %s\n\nTap to toggle.",
                            menu_item.action.text or menu_item.action.id,
                            menu_item.action.source or "builtin"),
                        timeout = 3,
                    })
                else
                    -- Non-general: hold to reorder
                    self_ref:_refreshInputActionsMenu(ctx_name, menu_item.action.id)
                    local move_fn = function(id, dir) as:moveInputAction(ctx_name, id, dir) end
                    local function find_pos(target_id)
                        local all = as:getAllActionsWithInputState(ctx_name)
                        local total, pos = 0, nil
                        for _i, a in ipairs(all) do
                            if a.in_input then
                                total = total + 1
                                if a.action.id == target_id then pos = a.input_position end
                            end
                        end
                        return pos, total
                    end
                    local function reshow(moved_id)
                        self_ref:_refreshInputActionsMenu(ctx_name, moved_id)
                        local pos, total = find_pos(moved_id)
                        if pos then
                            self_ref:showOrderItemOptions(moved_id, pos, total,
                                move_fn, reshow, function() self_ref:_refreshInputActionsMenu(ctx_name) end)
                        end
                    end
                    local pos, total = find_pos(menu_item.action.id)
                    if pos then
                        self_ref:showOrderItemOptions(menu_item.action.id, pos, total,
                            move_fn, reshow, function() self_ref:_refreshInputActionsMenu(ctx_name) end)
                    end
                end
            end
        end,
    }
    self.input_actions_menu.onMenuSelect = _sortingMenuOnSelect
    UIManager:show(self.input_actions_menu)
end

return PromptsManager