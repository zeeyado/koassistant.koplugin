-- Centralized system prompts for KOAssistant
-- This module provides behavior prompts for AI interactions
--
-- Structure:
--   Behaviors are loaded from koassistant/prompts/behaviors/ (built-in) and behaviors/ (user)
--   context  = Context-specific instructions (DEPRECATED - kept for reference)
--
-- System Array (Anthropic):
--   [1] Behavior (from variant, override, or none) + Domain [CACHED]
--
-- User Message:
--   [Context data] + [Action prompt] + [Runtime input]
--
-- Actions can control behavior via:
--   behavior_variant = "mini" | "standard" | "full" | "none" | a behavior id
--   behavior_override = "custom text..."            (replace entirely)

local _ = require("koassistant.core.gettext")
local Languages = require("koassistant.core.languages")
local Templates = require("koassistant.prompts.templates")

local SystemPrompts = {}

-- Fallback behavior text (used if no behaviors can be loaded)
local FALLBACK_BEHAVIOR = "You are a helpful assistant."

-- Built-in behaviors that are specialized (designed for specific actions, not general use)
-- These are sorted at the end of the built-in section in the UI
local SPECIALIZED_BEHAVIORS = {
    dictionary_direct = true,
    dictionary_detailed = true,
    translator_direct = true,
}

-- Cache for loaded behaviors (cleared on reload)
local _builtin_cache = nil
local _all_cache = nil

-- Get built-in behaviors (cached)
local function getBuiltinBehaviors()
    if _builtin_cache then
        return _builtin_cache
    end
    local BehaviorLoader = require("koassistant.prompts.behavior_loader")
    _builtin_cache = BehaviorLoader.loadBuiltin()
    return _builtin_cache
end

-- Get all behaviors from builtin + user folders (cached)
local function getAllFileBehaviors()
    if _all_cache then
        return _all_cache
    end
    local BehaviorLoader = require("koassistant.prompts.behavior_loader")
    _all_cache = BehaviorLoader.loadAll()
    return _all_cache
end

-- Clear behavior cache (call when behaviors might have changed)
function SystemPrompts.clearBehaviorCache()
    _builtin_cache = nil
    _all_cache = nil
end

-- Helper function to get behavior prompt by variant name
-- Falls back to first available built-in if variant not found
-- @param variant: behavior ID (e.g., "mini", "standard", "full"), "custom", or nil
-- @param custom_text: Custom behavior text (used when variant is "custom")
-- @return string: Behavior prompt text
function SystemPrompts.getBehavior(variant, custom_text)
    local builtin = getBuiltinBehaviors()
    -- Default to mini if no variant specified
    if not variant then
        return (builtin.mini and builtin.mini.text) or FALLBACK_BEHAVIOR
    end
    if variant == "custom" then
        return custom_text or (builtin.mini and builtin.mini.text) or FALLBACK_BEHAVIOR
    end
    if builtin[variant] then
        return builtin[variant].text
    end
    return (builtin.mini and builtin.mini.text) or FALLBACK_BEHAVIOR
end

-- Resolve behavior for an action
-- Handles priority: override > variant > global setting
-- @param config: {
--   behavior_override: custom behavior text (highest priority),
--   behavior_variant: "mini", "standard", "full", "custom", "none", or any behavior ID,
--   global_variant: global setting fallback (features.selected_behavior),
--   custom_ai_behavior: user's custom behavior text (used when variant is "custom") - DEPRECATED
--   custom_behaviors: array of UI-created behaviors from settings (NEW)
-- }
-- @return behavior_text (string or nil), source (string)
--   behavior_text: The resolved behavior text, or nil if disabled
--   source: "override", "variant", "none", or "global"
function SystemPrompts.resolveBehavior(config)
    config = config or {}
    local builtin = getBuiltinBehaviors()

    -- Priority 1: Custom override text (per-action)
    if config.behavior_override and config.behavior_override ~= "" then
        return config.behavior_override, "override"
    end

    -- Priority 2: Named variant (including "none", "custom", or any behavior ID)
    if config.behavior_variant then
        -- "minimal" was the sample's word for the mini behavior until 2026-10 (B422)
        local variant = config.behavior_variant == "minimal" and "mini" or config.behavior_variant
        if variant == "none" then
            return nil, "none"  -- Behavior disabled
        end
        -- Legacy "custom" variant support
        if variant == "custom" then
            return config.custom_ai_behavior or (builtin.mini and builtin.mini.text) or FALLBACK_BEHAVIOR, "variant"
        end
        -- Merged lookup — user behaviors/ folder overrides builtin with the same id
        -- (the documented loader contract), then UI-created behaviors. Builtin was
        -- previously consulted FIRST here, which made a user override of a
        -- variant-pinned behavior (e.g. behaviors/translator_direct.md for the
        -- translate action — issue #100) a silent no-op on the wire while
        -- getBehaviorById-based previews showed the user's text.
        local behavior = SystemPrompts.getBehaviorById(variant, config.custom_behaviors)
        if behavior then
            return behavior.text, "variant"
        end
        -- Unknown variant, fall through to global
    end

    -- Priority 3: Global setting (supports behavior ID or legacy values)
    local global_variant = config.global_variant or "standard"
    if global_variant == "none" then
        return nil, "none"
    end
    -- Legacy "custom" support
    if global_variant == "custom" then
        return config.custom_ai_behavior or (builtin.mini and builtin.mini.text) or FALLBACK_BEHAVIOR, "global"
    end
    -- Merged lookup (same contract as the variant branch above: user folder
    -- overrides builtin, then UI-created behaviors)
    local behavior = SystemPrompts.getBehaviorById(global_variant, config.custom_behaviors)
    if behavior then
        return behavior.text, "global"
    end
    -- Final fallback: the documented default ("standard"), so a dangling/renamed behavior
    -- id degrades to the intended default rather than the heavy "full" behavior. Same
    -- merged lookup, so a user standard.md stays authoritative here too.
    local fallback = SystemPrompts.getBehaviorById("standard", config.custom_behaviors)
    return (fallback and fallback.text) or (builtin.full and builtin.full.text) or FALLBACK_BEHAVIOR, "global"
end

-- Get combined cacheable content (behavior + domain)
-- This is what should be cached in Anthropic requests
-- @param behavior_text: Resolved behavior text (or nil if disabled)
-- @param domain_context: Optional domain context string
-- @return string or nil: Combined content for caching
function SystemPrompts.getCacheableContent(behavior_text, domain_context)
    local has_behavior = behavior_text and behavior_text ~= ""
    local has_domain = domain_context and domain_context ~= ""

    if has_behavior and has_domain then
        return behavior_text .. "\n\n---\n\n" .. domain_context
    elseif has_behavior then
        return behavior_text
    elseif has_domain then
        return domain_context
    end

    return nil  -- Nothing to cache
end

-- Build complete system prompt array for Anthropic
-- Returns array of content blocks suitable for Anthropic's system parameter
--
-- NEW ARCHITECTURE (v0.5):
--   System array contains only: behavior (or none) + domain [CACHED] + language instruction
--   Context instructions and action prompts go in user message
--
-- @param config: {
--   behavior_variant: "mini", "standard", "full", "none", a behavior ID, or nil (use global),
--   behavior_override: custom behavior text (overrides variant),
--   global_variant: global setting fallback (features.selected_behavior),
--   domain_context: optional domain context string,
--   enable_caching: boolean (default true for Anthropic),
--   user_languages: comma-separated languages (first is primary), empty = no instruction
-- }
-- @return table: Array of content blocks for Anthropic system parameter
-- Each block includes a `label` field for debug display (stripped before API call)
function SystemPrompts.buildAnthropicSystemArray(config)
    config = config or {}
    local blocks = {}

    -- Resolve behavior using priority: override > variant > global
    local behavior_text, behavior_source = SystemPrompts.resolveBehavior({
        behavior_override = config.behavior_override,
        behavior_variant = config.behavior_variant,
        global_variant = config.global_variant,
        custom_ai_behavior = config.custom_ai_behavior,
        custom_behaviors = config.custom_behaviors,  -- NEW: array of UI-created behaviors
    })

    -- Build language instruction (auto-detects from KOReader when no languages configured)
    local langs = config.interaction_languages or config.user_languages
    local language_instruction = SystemPrompts.buildLanguageInstruction(langs, config.primary_language)

    -- Get cacheable content (behavior + domain, or just domain if behavior disabled)
    local cacheable = SystemPrompts.getCacheableContent(behavior_text, config.domain_context)

    -- Append language instruction to cacheable content if present
    if language_instruction then
        if cacheable then
            cacheable = cacheable .. "\n\n" .. language_instruction
        else
            cacheable = language_instruction
        end
    end

    -- If nothing to put in system array, return empty
    if not cacheable then
        return blocks
    end

    -- Determine label based on what's included
    local label
    local has_domain = config.domain_context and config.domain_context ~= ""
    local has_language = language_instruction ~= nil
    if behavior_source == "none" then
        if has_domain and has_language then
            label = "domain+language"
        elseif has_domain then
            label = "domain"
        elseif has_language then
            label = "language"
        end
    elseif has_domain and has_language then
        label = "behavior+domain+language"
    elseif has_domain then
        label = "behavior+domain"
    elseif has_language then
        label = "behavior+language"
    else
        label = "behavior"
    end

    local block = {
        type = "text",
        text = cacheable,
        label = label,  -- For debug display (stripped before API call)
    }

    -- Store individual components for debug display (stripped before API call)
    block.debug_components = {}
    if behavior_text and behavior_source ~= "none" then
        table.insert(block.debug_components, { name = "behavior", text = behavior_text })
    end
    if config.domain_context and config.domain_context ~= "" then
        table.insert(block.debug_components, { name = "domain", text = config.domain_context })
    end
    if language_instruction then
        table.insert(block.debug_components, { name = "language", text = language_instruction })
    end

    -- Add cache_control if caching is enabled (default true)
    if config.enable_caching ~= false then
        block.cache_control = { type = "ephemeral" }
    end

    table.insert(blocks, block)

    return blocks
end

-- Build flattened system prompt for non-Anthropic providers
-- Combines behavior + domain + language instruction into a single string
--
-- NEW ARCHITECTURE (v0.5):
--   Only includes behavior (or none) + domain + language instruction
--   Context instructions and action prompts go in user message
--
-- @param config: Same as buildAnthropicSystemArray
-- @return string: Combined system prompt (may be empty string)
function SystemPrompts.buildFlattenedPrompt(config)
    config = config or {}

    -- Resolve behavior using priority: override > variant > global
    local behavior_text, _ = SystemPrompts.resolveBehavior({
        behavior_override = config.behavior_override,
        behavior_variant = config.behavior_variant,
        global_variant = config.global_variant,
        custom_ai_behavior = config.custom_ai_behavior,
        custom_behaviors = config.custom_behaviors,  -- NEW: array of UI-created behaviors
    })

    -- Get combined content
    local content = SystemPrompts.getCacheableContent(behavior_text, config.domain_context)

    -- Append language instruction (auto-detects from KOReader when no languages configured)
    local langs = config.interaction_languages or config.user_languages
    local language_instruction = SystemPrompts.buildLanguageInstruction(langs, config.primary_language)
    if content then
        content = content .. "\n\n" .. language_instruction
    else
        content = language_instruction
    end

    return content or ""
end

-- Build unified system prompt configuration for ALL providers
-- Returns a unified format that each provider handler can adapt to its native API
--
-- This is the NEW unified approach (v0.5.2+):
--   All providers receive the same config.system structure
--   Each handler transforms to its native format:
--     - Anthropic: array with cache_control
--     - OpenAI/DeepSeek: first message with role="system"
--     - Gemini: system_instruction field
--     - Ollama: included in messages
--
-- @param config: {
--   behavior_variant: "mini", "standard", "full", "custom", "none", a behavior ID, or nil,
--   behavior_override: custom behavior text (overrides variant),
--   global_variant: global setting fallback,
--   custom_ai_behavior: user's custom behavior text,
--   domain_context: optional domain context string,
--   book_background: optional per-book Background text (the reader's standing note about
--     this book; already trimmed/capped by BookSettings.getBackground, and handed over
--     only for an action that sends it: skip_background is the caller's),
--   enable_caching: boolean (only used by Anthropic),
--   user_languages: comma-separated languages,
--   primary_language: explicit primary language override,
--   skip_language_instruction: boolean, don't include language instruction (e.g., for translate)
-- }
-- @return table: {
--   text: Combined system prompt string (may be empty),
--   enable_caching: Whether to enable caching (Anthropic only),
--   components: { behavior, domain, language } for debugging,
--   behavior_id: the name of the behavior in use ("own text" for an action's
--     own, "none"), for the debug view,
--   response_language: the language the instruction names (nil without one),
-- }
function SystemPrompts.buildUnifiedSystem(config)
    config = config or {}

    -- Resolve behavior using priority: override > variant > global
    local behavior_text, behavior_source = SystemPrompts.resolveBehavior({
        behavior_override = config.behavior_override,
        behavior_variant = config.behavior_variant,
        global_variant = config.global_variant,
        custom_ai_behavior = config.custom_ai_behavior,
        custom_behaviors = config.custom_behaviors,  -- NEW: array of UI-created behaviors
    })

    -- Build language instruction (auto-detects from KOReader when no languages configured)
    -- Skip if action has opted out (e.g., translate action already specifies target language)
    local language_instruction = nil
    -- The language that instruction names (the line at an action's end names
    -- the same one, B891: SystemPrompts.answerLanguageLine)
    local response_language = nil
    if not config.skip_language_instruction then
        local langs = config.interaction_languages or config.user_languages
        language_instruction = SystemPrompts.buildLanguageInstruction(
            langs, config.primary_language
        )
        response_language = SystemPrompts.parseUserLanguages(langs, config.primary_language)
    end

    -- Get combined content (behavior + domain)
    local content = SystemPrompts.getCacheableContent(behavior_text, config.domain_context)

    -- Per-book Background (book_background_plan.md): the reader's standing note about
    -- this book, framed as context rather than instruction. Sits with behavior+domain
    -- (inside the Anthropic cached block) and BEFORE the language instruction, so the
    -- response-language rule stays the last word. Whether an action sends it is the
    -- caller's (skip_background, buildUnifiedRequestConfig).
    local book_background = nil
    if config.book_background and config.book_background ~= ""
            and Templates and Templates.BOOK_BACKGROUND_FRAME then
        book_background = string.format(Templates.BOOK_BACKGROUND_FRAME, config.book_background)
        if content then
            content = content .. "\n\n" .. book_background
        else
            content = book_background
        end
    end

    -- Append language instruction if present
    if language_instruction then
        if content then
            content = content .. "\n\n" .. language_instruction
        else
            content = language_instruction
        end
    end

    -- Append research nudge when the run is handled as research (ActionService.runsInResearch)
    -- The nudge text is self-conditional ("if web search is available")
    local research_nudge = nil
    if config.research_mode
            and Templates and Templates.RESEARCH_NUDGE then
        research_nudge = Templates.RESEARCH_NUDGE
        if content then
            content = content .. "\n\n" .. research_nudge
        else
            content = research_nudge
        end
    end

    -- Append web-search prose nudge when web search is active for this request:
    -- pre-search text stays visible in the assembled answer (segments + inline
    -- marker, report 3(b)) — steer the model away from third-person planning
    -- narration and post-search restating.
    local web_search_nudge = nil
    if config.web_search
            and Templates and Templates.WEB_SEARCH_PROSE_NUDGE then
        web_search_nudge = Templates.WEB_SEARCH_PROSE_NUDGE
        if content then
            content = content .. "\n\n" .. web_search_nudge
        else
            content = web_search_nudge
        end
    end

    -- Append Quick Answer posture nudge (controls parity — session ⚡ chip; also
    -- reaches predefined actions that opt in via accept_quick_answer).
    -- quick_answer arrives as true (standard nudge) or "strict"
    -- (quick_preset_nudge_strict — the opt-in ultra-brief ceiling replaces the
    -- standard text).
    local quick_answer_nudge = nil
    if config.quick_answer
            and Templates and Templates.QUICK_ANSWER_NUDGE then
        quick_answer_nudge = (config.quick_answer == "strict"
                and Templates.QUICK_ANSWER_NUDGE_STRICT)
            or Templates.QUICK_ANSWER_NUDGE
        if content then
            content = content .. "\n\n" .. quick_answer_nudge
        else
            content = quick_answer_nudge
        end
    end

    -- Spoiler protection is deliberately NOT a system-prompt layer (C4 revised
    -- 2026-08-11): the nudge rides each protected send turn-level with the live
    -- reading position (BookToolRunner.queryWith). A system copy would freeze the
    -- percent for the life of the chat and bust provider prefix caches as it moved.

    -- The behavior this text was built with, by name, for the debug view of a
    -- chat (it named the reader's setting, whatever the request carried: an
    -- action's own behavior, the Quick preset's, none)
    local behavior_id
    if behavior_source == "override" then
        behavior_id = "own text"
    elseif behavior_source == "none" then
        behavior_id = "none"
    elseif behavior_source == "variant" then
        behavior_id = config.behavior_variant == "minimal" and "mini" or config.behavior_variant
    else
        behavior_id = config.global_variant or "standard"
    end

    return {
        text = content or "",
        enable_caching = config.enable_caching ~= false,
        behavior_id = behavior_id,
        response_language = response_language,
        components = {
            behavior = (behavior_source ~= "none") and behavior_text or nil,
            domain = config.domain_context,
            book_background = book_background,
            language = language_instruction,
            research = research_nudge,
            web_search = web_search_nudge,
            quick_answer = quick_answer_nudge,
        },
    }
end

-- Get list of available behavior variant names (built-in only)
-- @return table: Array of variant names
function SystemPrompts.getVariantNames()
    local builtin = getBuiltinBehaviors()
    local names = {}
    for name, _ in pairs(builtin) do
        table.insert(names, name)
    end
    table.sort(names)
    return names
end

-- Get all behaviors from all sources: built-in, folder, and UI-created
-- @param custom_behaviors: Array of UI-created behaviors from settings (optional)
-- @return table: { id = { id, name, text, source, display_name } }
function SystemPrompts.getAllBehaviors(custom_behaviors)
    local all_behaviors = {}

    -- Load all file-based behaviors (builtin + user folder)
    local file_behaviors = getAllFileBehaviors()
    for id, behavior in pairs(file_behaviors) do
        local display_suffix = behavior.source == "builtin" and "" or " (file)"
        all_behaviors[id] = {
            id = id,
            name = behavior.name,
            text = behavior.text,
            source = behavior.source,
            display_name = behavior.name .. display_suffix,
            external = behavior.source ~= "builtin",
            metadata = behavior.metadata,  -- Source, Notes, Date from file comments
            specialized = behavior.source == "builtin" and SPECIALIZED_BEHAVIORS[id] or nil,
        }
    end

    -- Add UI-created behaviors
    if custom_behaviors and type(custom_behaviors) == "table" then
        for _idx, behavior in ipairs(custom_behaviors) do
            if behavior.id and behavior.text then
                all_behaviors[behavior.id] = {
                    id = behavior.id,
                    name = behavior.name or behavior.id,
                    text = behavior.text,
                    source = "ui",
                    display_name = (behavior.name or behavior.id) .. " (custom)",
                }
            end
        end
    end

    return all_behaviors
end

-- Get sorted list of behavior entries for UI display
-- @param custom_behaviors: Array of UI-created behaviors from settings (optional)
-- @return table: Array of behavior entries sorted by display_name
function SystemPrompts.getSortedBehaviors(custom_behaviors)
    local all = SystemPrompts.getAllBehaviors(custom_behaviors)
    local sorted = {}

    for _key, behavior in pairs(all) do
        table.insert(sorted, behavior)
    end

    table.sort(sorted, function(a, b)
        -- Regular built-ins first, then folders, then UI, then specialized at the end
        local function get_order(item)
            if item.specialized then
                return 4  -- Specialized always at the end
            elseif item.source == "builtin" then
                return 1
            elseif item.source == "folder" then
                return 2
            else  -- ui
                return 3
            end
        end
        local order_a, order_b = get_order(a), get_order(b)
        if order_a ~= order_b then
            return order_a < order_b
        end
        return (a.display_name or a.name) < (b.display_name or b.name)
    end)

    return sorted
end

-- Get a specific behavior by ID
-- @param id: Behavior ID to look up
-- @param custom_behaviors: Array of UI-created behaviors from settings (optional)
-- @return table or nil: Behavior entry or nil if not found
function SystemPrompts.getBehaviorById(id, custom_behaviors)
    if not id then return nil end

    -- Check all file-based behaviors (builtin + user folder)
    local file_behaviors = getAllFileBehaviors()
    if file_behaviors[id] then
        local behavior = file_behaviors[id]
        local display_suffix = behavior.source == "builtin" and "" or " (file)"
        return {
            id = id,
            name = behavior.name,
            text = behavior.text,
            source = behavior.source,
            display_name = behavior.name .. display_suffix,
            external = behavior.source ~= "builtin",
            metadata = behavior.metadata,  -- Source, Notes, Date from file comments
            specialized = behavior.source == "builtin" and SPECIALIZED_BEHAVIORS[id] or nil,
        }
    end

    -- Check UI-created behaviors
    if custom_behaviors and type(custom_behaviors) == "table" then
        for _idx, behavior in ipairs(custom_behaviors) do
            if behavior.id == id then
                return {
                    id = behavior.id,
                    name = behavior.name or behavior.id,
                    text = behavior.text,
                    source = "ui",
                    display_name = (behavior.name or behavior.id) .. " (custom)",
                }
            end
        end
    end

    return nil
end

-- Parse user languages into primary and full list
-- Supports both new array format (interaction_languages) and old string format (user_languages)
-- @param user_languages: Comma-separated string of languages (old format) OR array of languages (new format)
-- @param primary_override: Optional explicit primary language override
-- @return primary: Primary language ID (override if valid, else first in list)
-- @return primary_display: Primary language in native script
-- @return languages_list: Full comma-separated string of all languages in native script
function SystemPrompts.parseUserLanguages(user_languages, primary_override)
    local languages = {}

    -- Handle array format (new)
    if type(user_languages) == "table" then
        for _idx, lang in ipairs(user_languages) do
            if lang and lang ~= "" then
                table.insert(languages, lang)
            end
        end
    -- Handle string format (old)
    elseif type(user_languages) == "string" and user_languages ~= "" then
        local trimmed = user_languages:match("^%s*(.-)%s*$")
        if trimmed ~= "" then
            for lang in trimmed:gmatch("([^,]+)") do
                local lang_trimmed = lang:match("^%s*(.-)%s*$")
                if lang_trimmed ~= "" then
                    table.insert(languages, lang_trimmed)
                end
            end
        end
    end

    -- Auto-detect from KOReader UI language when no languages configured
    if #languages == 0 then
        local detected = Languages.detectFromKOReader()
        if detected then
            local display = Languages.getDisplay(detected)
            return detected, display, display
        end
        return "English", "English", "English"  -- ultimate fallback
    end

    -- Determine primary: override if valid, else first
    local primary = languages[1]
    if primary_override and primary_override ~= "" then
        for _idx, lang in ipairs(languages) do
            if lang == primary_override then
                primary = primary_override
                break
            end
        end
    end

    -- Convert to native script display
    local display_languages = {}
    for _idx, lang in ipairs(languages) do
        table.insert(display_languages, Languages.getDisplay(lang))
    end

    return primary, Languages.getDisplay(primary), table.concat(display_languages, ", ")
end

-- Build language instruction for system prompt
-- Two or more languages (B893): the switch to the language the reader writes
-- in comes first, the primary language second, for a message that holds no
-- words of the reader's own (a tapped action). Measured on eight models with
-- the maintainer's own requests (docs/research/2026-12-09/language_framing/):
-- 138 of 152 answers in the right language, against 75 of 139 with the
-- sentence one language keeps below, whose "IMPORTANT ... Always" beat its own
-- exception (typed English on a book answered in Arabic stayed Arabic). The
-- switch stays best effort: the app does not tell which language words are in.
-- One language keeps that sentence: there is nothing to switch between, and
-- it holds the language hardest against a book's text in another one.
-- @param user_languages: Comma-separated string or array of languages
-- @param primary_override: Optional explicit primary language override
-- @return string: Language instruction text (uses English names in prompts)
function SystemPrompts.buildLanguageInstruction(user_languages, primary_override)
    -- Parse to get primary (English name) - we ignore native display values
    local primary, _, _ = SystemPrompts.parseUserLanguages(user_languages, primary_override)

    -- Build English language list (parseUserLanguages returns native, so rebuild)
    local languages = {}
    if type(user_languages) == "table" then
        for _idx, lang in ipairs(user_languages) do
            table.insert(languages, lang)
        end
    elseif type(user_languages) == "string" and user_languages ~= "" then
        for lang in user_languages:gmatch("([^,]+)") do
            local trimmed = lang:match("^%s*(.-)%s*$")
            if trimmed ~= "" then
                table.insert(languages, trimmed)
            end
        end
    end
    local languages_list = #languages > 0 and table.concat(languages, ", ") or primary

    if #languages >= 2 then
        return string.format(
            "Response language: when the user writes words of their own (a question, a comment, a reply) " ..
            "in one of these languages, respond in that language: %s. " ..
            "When the user's message holds no words of their own, respond in %s. " ..
            "If the user asks for a language, use it. " ..
            "The language of any quoted text, excerpts, or source material you are asked to analyze " ..
            "never decides the response language.",
            languages_list,
            primary
        )
    end

    return string.format(
        "IMPORTANT - Response language: Always respond in %s. " ..
        "The language of any quoted text, excerpts, or source material you are asked to analyze does NOT affect your response language. " ..
        "The user understands: %s. " ..
        -- "asks you to answer in another language" (B698): without it a reader
        -- who wrote "answer in Arabic" in their own language met no clause, and
        -- a model that follows the instruction stayed in the primary language
        "Only switch languages if the user explicitly asks you to answer in another language, " ..
        "or writes their own question or comment in another language from this list.",
        primary,
        languages_list
    )
end

-- A language the reader picked for one chat (B893: the AI response language
-- row of the chat's gear, or of the input window it was sent from). It takes
-- the place of the sentence above, and the line below ends the requests. The
-- pick beats the language the reader writes in; words that ask for a language
-- beat the pick. Measured with the maintainer's own requests: English picked
-- on a book answered in Arabic, 23 of 24 answers in English where they had to
-- be (51 of 56 overall; most of the rest followed the language the reader
-- wrote in), Norwegian picked, 40 of 40.
-- @param language string the picked language (an English name, as above)
-- @return string
function SystemPrompts.pickedLanguageInstruction(language)
    return string.format(
        "Response language: %s. If the user asks for a particular language, use it. " ..
        "The language of any quoted text, excerpts, or source material you are asked to analyze " ..
        "never decides the response language.",
        language
    )
end

-- The line at the end of a request of a chat whose language was picked (B893).
-- The reader's own ask first: the order that kept "explain this in Norwegian"
-- working on every model it was tried on.
-- @param language string the picked language
-- @return string
function SystemPrompts.pickedLanguageLine(language)
    return string.format(
        "If my words ask for an answer in a particular language, respond in that language. " ..
        "Otherwise respond in %s. Do not mention this choice.",
        language
    )
end

-- The language picked for a chat, as one of its requests takes it: a result
-- the book keeps (an X-Ray, a summary, the quiz: RunOptions.isModelOnly) is
-- written in the book's language, never in one picked for a chat. Pure.
-- @param action table|nil the request's action (nil: a typed question)
-- @param picked string|nil features._session_language
-- @return string|nil
function SystemPrompts.chatLanguage(action, picked)
    if type(picked) ~= "string" or not picked:find("%S") then return nil end
    if type(action) == "table" and require("koassistant.request.run_options").isModelOnly(action._action or action) then
        return nil
    end
    return picked
end

-- The system text a request of such a chat goes out with: its language
-- sentence swapped for the picked one, on a copy. The chat keeps the text it
-- was built with (what it saves, what Follow goes back to). A text without
-- the sentence (an action that names its own language: Translate, the
-- dictionary) is left as it is. Pure.
-- @param system table|nil a request's config.system (buildUnifiedSystem's return)
-- @param language string|nil the picked language
-- @return table|nil the copy, or `system` itself when there is nothing to swap
function SystemPrompts.withPickedLanguage(system, language)
    if type(system) ~= "table" or type(system.text) ~= "string" then return system end
    if type(language) ~= "string" or not language:find("%S") then return system end
    local components = type(system.components) == "table" and system.components or nil
    local current = components and components.language
    if type(current) ~= "string" or current == "" then return system end
    local at = system.text:find(current, 1, true)
    if not at then return system end
    local sentence = SystemPrompts.pickedLanguageInstruction(language)
    local copy = {}
    for k, v in pairs(system) do copy[k] = v end
    copy.components = {}
    for k, v in pairs(components) do copy.components[k] = v end
    copy.text = system.text:sub(1, at - 1) .. sentence .. system.text:sub(at + #current)
    copy.components.language = sentence
    copy.response_language = language
    return copy
end

-- What in an action's prompt names the language of its answer itself: the
-- X-Ray's JSON rules, Translate, the dictionary family, and the quiz, whose
-- instructions (koassistant/quiz/quiz_prompt.lua) name {response_language}
SystemPrompts.OWN_LANGUAGE_PLACEHOLDERS = {
    "{response_language}", "{translation_language}", "{dictionary_language}", "{quiz_instructions}",
}
local PROMPT_TEXT_FIELDS = { "prompt", "update_prompt", "complete_prompt" }

-- Whether an action's request names its answer's language itself: no
-- instruction in its system text (Translate, the dictionary family), a prompt
-- that says it in words (skip_language_line) or names it through a
-- placeholder above (its prompt, update or complete prompt, or template).
-- @param action table|nil
-- @return boolean
function SystemPrompts.namesOwnLanguage(action)
    if type(action) ~= "table" then return false end
    if action.skip_language_instruction or action.skip_language_line then return true end
    local texts = {}
    for _idx, field in ipairs(PROMPT_TEXT_FIELDS) do
        if type(action[field]) == "string" then texts[#texts + 1] = action[field] end
    end
    if type(action.template) == "string" and Templates and Templates.get then
        local template_text = Templates.get(action.template)
        if type(template_text) == "string" then texts[#texts + 1] = template_text end
    end
    for _idx, text in ipairs(texts) do
        for _i, placeholder in ipairs(SystemPrompts.OWN_LANGUAGE_PLACEHOLDERS) do
            if text:find(placeholder, 1, true) then return true end
        end
    end
    return false
end

-- The line that ends the request of a built-in action tapped with nothing
-- typed (B891): the language the system text's instruction names, said once
-- more where a small model reads it last. Anthropic's fast model took an
-- answer's language from the request itself: Quick Explain on an Arabic book
-- came back in English under "Always respond in Arabic" (0 of 4), a German
-- reader of an English novel got German 1 time of 4; with this line at the end
-- it answered in the reader's language every time it was tried (11 of 11),
-- and four other providers' fast models were not changed by it
-- (docs/research/2026-12-07/prs_131_136/language_test/). Nothing when:
-- - the reader typed words (with the action, a question, a reply): the
--   instruction's own rule decides there (the language they write in, when it
--   is one of theirs);
-- - the request carries no instruction (skip_language_instruction: Translate,
--   the dictionary family);
-- - the prompt names a language itself (a placeholder above, or
--   skip_language_line for a prompt that says it in words: the duplicates'
--   merge keeps the entries' own language);
-- - the action is the reader's own (its words may ask for a language the line
--   would contradict).
-- A chat whose language was picked (B893, `picked`): the same line names the
-- pick; where it would be nil, the picked language's own line
-- (pickedLanguageLine: the reader's ask first) goes instead, except on an
-- action that names its own language, which gets false: nothing on this
-- request, the pick's line neither (its placeholders name the pick).
-- BookToolRunner.queryWith puts it on the wire as the first request's last
-- message: never into the chat, never on a reply.
-- @param action table|nil the action as the request runs it
-- @param language string|nil the instruction's language (buildUnifiedSystem's
--   response_language; nil = no instruction), or the pick
-- @param typed string|nil what the reader typed with the action
-- @param picked string|nil the language picked for the chat, nil = none
-- @return string|false|nil
function SystemPrompts.answerLanguageLine(action, language, typed, picked)
    local has_pick = type(picked) == "string" and picked:find("%S") ~= nil
    if type(action) == "table" and SystemPrompts.namesOwnLanguage(action) then
        if has_pick then return false end
        return nil
    end
    if type(action) == "table" and action.builtin == true
            and type(language) == "string" and language:find("%S")
            and not (type(typed) == "string" and typed:find("%S")) then
        return string.format("Respond in %s.", language)
    end
    if has_pick then return SystemPrompts.pickedLanguageLine(picked) end
    return nil
end

-- Whether translations go into the primary language: THE rule, read by the
-- resolver below, the Settings row that names the language and the list that
-- picks it (they each spelled it, and the row and the list disagreed with the
-- resolver for a stored language whose switch was never written).
-- `translation_use_primary` is written by that list alone since its own
-- Settings switch was removed: true or unset = follow, false = the picked one.
-- @param config table with translation_use_primary, translation_language
-- @return boolean
function SystemPrompts.translationFollowsPrimary(config)
    config = config or {}
    local lang = config.translation_language
    return config.translation_use_primary ~= false
        or lang == "__PRIMARY__" or lang == nil or lang == ""
end

-- Get effective translation language
-- @param config: {
--   translation_use_primary: boolean,
--   interaction_languages: array (new format) OR user_languages: string (old format),
--   primary_language: string (optional explicit override),
--   translation_language: string (fallback when not using primary)
-- }
-- @return string: Effective translation target language
function SystemPrompts.getEffectiveTranslationLanguage(config)
    config = config or {}

    -- Use interaction_languages (new) or user_languages (old) for primary lookup
    local langs = config.interaction_languages or config.user_languages
    local primary, _ = SystemPrompts.parseUserLanguages(langs, config.primary_language)

    if SystemPrompts.translationFollowsPrimary(config) then
        return primary
    end

    return config.translation_language
end

-- Get effective dictionary language (for Dictionary action responses)
-- @param config: {
--   dictionary_language: string (optional, default follows translation_language),
--   translation_use_primary: boolean,
--   interaction_languages: array (new format) OR user_languages: string (old format),
--   primary_language: string (optional explicit override),
--   translation_language: string (fallback when not using primary)
-- }
-- @return string: Effective dictionary response language
function SystemPrompts.getEffectiveDictionaryLanguage(config)
    config = config or {}

    local dict_lang = config.dictionary_language

    -- If __FOLLOW_TRANSLATION__ or not set, use translation language
    if dict_lang == "__FOLLOW_TRANSLATION__" or dict_lang == nil or dict_lang == "" then
        return SystemPrompts.getEffectiveTranslationLanguage(config)
    end

    -- If __FOLLOW_PRIMARY__, use primary language directly
    if dict_lang == "__FOLLOW_PRIMARY__" then
        -- Use interaction_languages (new) or user_languages (old)
        local langs = config.interaction_languages or config.user_languages
        local primary, _ = SystemPrompts.parseUserLanguages(langs, config.primary_language)
        return primary
    end

    return dict_lang
end

-- (getEffectiveDictionarySourceLanguage deleted 2026-08-17, A8 sweep: zero
-- callers since its Track-14 feature never shipped; revive with Book language.)

return SystemPrompts
